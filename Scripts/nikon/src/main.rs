//! Scans film with Nikon's LS-40, LS-50 and LS-5000 for Stillworks, on top of the library nkscan.
//!
//! stillworks-nikon info --usb 4001 --state FILE
//! stillworks-nikon scan --usb 4001 --state FILE --film negative --dpi 4000 [--area x,y,width,height] --output FILE [--infrared FILE]
//!
//! These scanners take a strip one frame at a time. Here the frames lie one below the other on one long film area, with a dark bar between them,
//! so that Stillworks treats a strip as it would on a flatbed. Without an area everything is scanned: that preview looks for the frames and
//! writes them to the state file, and the scans that follow find them there. They fail if the film was moved since.
//! All pictures get the light that the scanner measured for itself when it was switched on, so a strip keeps one exposure and the film its own colour.

use nkscan::{
    device,
    error::Error,
    protocol::{caps::Capabilities, data::Rect, decode::{Samples, filled_columns}, sense::Intervention, window::Channel},
    scan::{
        autoexpose::Exposures,
        cache,
        focus::Focus,
        frame::{self, Options},
        framing,
        profile::Film,
        window::Recipe,
    },
    session::Session,
};
use std::{
    fs::{self, File},
    io::{self, BufWriter, Write},
    ops::ControlFlow,
    path::{Path, PathBuf},
    process::ExitCode,
    sync::atomic::{AtomicBool, Ordering},
};

const BAR: f64 = 5.0; // mm between two frames: more than Stillworks takes for a hole in one picture
const MOST: u32 = 40; // frames of the longest film any adapter takes
const LIGHT: f64 = 0.9; // of the scanner's own exposure, so that light without film stays below the brightest value

static STOP: AtomicBool = AtomicBool::new(false);

fn go_on() -> ControlFlow<()> {
    if STOP.load(Ordering::Relaxed) { ControlFlow::Break(()) } else { ControlFlow::Continue(()) }
}

/// What went wrong: a word for Stillworks, and a sentence.
#[derive(Debug)]
struct Failure(&'static str, String);

impl From<Error> for Failure {
    fn from(e: Error) -> Self {
        let word = match &e {
            Error::NotFound => "not-found",
            Error::Cancelled => "cancelled",
            Error::Busy(_) => "busy",
            Error::Media(Intervention::NoMedium | Intervention::NothingToLoad) => "no-film",
            Error::Transport(_) => "connection",
            _ => "other",
        };
        Failure(word, e.to_string())
    }
}

impl From<io::Error> for Failure {
    fn from(e: io::Error) -> Self { Failure("other", e.to_string()) }
}

fn other(text: impl Into<String>) -> Failure { Failure("other", text.into()) }

struct Request {
    film: Film,
    dpi: u16,
    area: Option<[f64; 4]>,
    output: PathBuf,
    infrared: Option<PathBuf>,
}

/// The long film area that is made of the frames.
struct Strip {
    width: f64, // mm
    step: f64,  // mm from one frame to the next
}

impl Strip {
    fn of(caps: &Capabilities) -> Self {
        let mm = |axis: &nkscan::protocol::caps::address::Axis| f64::from(axis.boundary) / f64::from(axis.optical_dpi) * 25.4;
        Self { width: mm(&caps.address.x_axis), step: mm(&caps.address.y_axis) + BAR }
    }
}

/// The finest resolution and its whole fractions that the scanner really has, the coarsest first.
fn resolutions(caps: &Capabilities) -> Vec<u16> {
    let finest = caps.address.x_axis.optical_dpi;
    let range = caps.address.x_axis.dpi_range;
    (1..=u32::from(finest / 100))
        .rev()
        .filter(|&p| u32::from(finest) % p == 0 && caps.address.pitch_rule.snap(p) == p)
        .map(|p| (u32::from(finest) / p) as u16)
        .filter(|d| range.contains(d))
        .collect()
}

/// A picture that is put together from parts, in the direction in which the film lies in the scanner.
struct Canvas {
    left: usize, // of the area, in dots of the whole film
    top: usize,
    width: usize,
    height: usize,
    colour: Vec<u16>,
    infrared: Vec<u16>, // empty if not wanted
}

impl Canvas {
    fn new(area: [f64; 4], dpi: u16, infrared: bool) -> Result<Self, Failure> {
        let dots = |mm: f64| (mm / 25.4 * f64::from(dpi)).round() as usize;
        let [left, top, width, height] = area.map(dots);
        let count = width * height;
        if count == 0 || count as u64 * 6 > u64::from(u32::MAX) - 4096 {
            return Err(other("this size cannot be scanned"));
        }
        Ok(Self { left, top, width, height, colour: vec![0; count * 3], infrared: vec![0; if infrared { count } else { 0 }] })
    }

    /// Whether any of these rows of the whole film is wanted.
    fn wants(&self, first: usize, rows: usize) -> bool { first < self.top + self.height && first + rows > self.top }

    /// Lays a scanned frame into the picture. Its first dot belongs `x` dots from the left and `y` from the top of the whole film.
    /// nkscan gives one line for each dot of the sensor, the last one first, so the frame is turned by a quarter.
    fn lay(&mut self, planes: [&[u16]; 3], infrared: Option<&[u16]>, (lines, columns, stride): (usize, usize, usize), x: usize, y: usize) {
        for dy in (y.max(self.top) - y)..columns.min((self.top + self.height).saturating_sub(y)) {
            for dx in (x.max(self.left) - x)..lines.min((self.left + self.width).saturating_sub(x)) {
                let from = (lines - 1 - dx) * stride + dy;
                let to = (y + dy - self.top) * self.width + x + dx - self.left;
                for c in 0..3 { self.colour[3 * to + c] = planes[c][from]; }
                if let Some(plane) = infrared { self.infrared[to] = plane[from]; }
            }
        }
    }
}

/// An uncompressed TIFF with 16 bits, one block for the whole picture.
fn write_tiff(path: &Path, values: &[u16], width: usize, height: usize, dpi: u16) -> io::Result<()> {
    let channels = values.len() / (width * height);
    let mut out = BufWriter::new(File::create_new(path)?);
    let extra = 8 + 2 + 12 * 12 + 4u32; // behind the directory: the bits of each channel, then the resolution
    let data = extra + 8 + 8;
    let bits = if channels == 1 { 16 } else { extra };
    let entries: [(u16, u16, u32, u32); 12] = [
        (256, 4, 1, width as u32),
        (257, 4, 1, height as u32),
        (258, 3, channels as u32, bits),
        (259, 3, 1, 1), // not compressed
        (262, 3, 1, if channels == 1 { 1 } else { 2 }),
        (273, 4, 1, data),
        (277, 3, 1, channels as u32),
        (278, 4, 1, height as u32),
        (279, 4, 1, (values.len() * 2) as u32),
        (282, 5, 1, extra + 8),
        (283, 5, 1, extra + 8),
        (296, 3, 1, 2), // inches
    ];
    out.write_all(b"II\x2a\0\x08\0\0\0")?;
    out.write_all(&(entries.len() as u16).to_le_bytes())?;
    for (tag, kind, count, value) in entries {
        out.write_all(&tag.to_le_bytes())?;
        out.write_all(&kind.to_le_bytes())?;
        out.write_all(&count.to_le_bytes())?;
        out.write_all(&value.to_le_bytes())?;
    }
    out.write_all(&[0; 4])?;
    for v in [16u16, 16, 16, 0] { out.write_all(&v.to_le_bytes())?; }
    for v in [u32::from(dpi), 1] { out.write_all(&v.to_le_bytes())?; }
    for v in values { out.write_all(&v.to_le_bytes())?; }
    out.flush()
}

/// The state file: the kind of film in the first line, then what nkscan knows about the frames.
fn read_state(path: &Path) -> Option<(Film, Vec<u8>)> {
    let all = fs::read(path).ok()?;
    let end = all.iter().position(|&b| b == b'\n')?;
    Some((std::str::from_utf8(&all[..end]).ok()?.parse().ok()?, all[end + 1..].to_vec()))
}

fn name(film: Film) -> &'static str {
    match film {
        Film::Positive => "positive",
        Film::Negative => "negative",
        Film::Kodachrome => "kodachrome",
        Film::MonochromeNegative => "mono",
    }
}

async fn info(session: &mut Session, state: &Path) -> Result<String, Failure> {
    // the scanner tells only the first program that asks that its film was changed
    if session.medium_changes() > 0 { let _ = fs::remove_file(state); }
    let caps = session.capabilities();
    let film = Strip::of(caps);
    let list: Vec<String> = resolutions(caps).iter().map(u16::to_string).collect();
    Ok(format!("resolutions {}\nwidth {:.2}\nheight {:.2}\n", list.join(","), film.width, f64::from(MOST) * film.step - BAR))
}

/// Finds the frames of the film, and keeps them for the next scans.
async fn frames(session: &mut Session, request: &Request, state: &Path, say: &mut impl FnMut(f64)) -> Result<Vec<Rect>, Failure> {
    let mut samples = Samples::default();
    if request.area.is_some() {
        let moved = || Failure("film-moved", "the film was moved since the preview".into());
        let (film, bytes) = read_state(state).ok_or_else(moved)?;
        let found = cache::resume(session, &bytes, film, None, &mut samples).await?;
        if found.is_none() { let _ = fs::remove_file(state); }
        return Ok(found.ok_or_else(moved)?.frames);
    }
    let _ = fs::remove_file(state);
    if !session.media_loaded().await? {
        if !session.load().await? { return Err(Error::Media(Intervention::NoMedium).into()); }
        session.refresh().await?;
        session.stage().await?;
    }
    let found = framing::discover_with(session, None, request.film, &mut samples, |p| {
        say(p.bytes as f64 / p.total.max(1) as f64);
        go_on()
    })
    .await?;
    let mut bytes = format!("{}\n", name(request.film)).into_bytes();
    bytes.extend(found.to_bytes(session.capabilities(), request.film, None, &samples)?);
    fs::write(state, bytes)?;
    Ok(found.frames)
}

/// The scanner's own exposure for each colour and for infrared, a little less.
async fn exposures(session: &mut Session, recipe: &Recipe, frame: Rect) -> Result<Exposures, Failure> {
    let windows = recipe.windows(session.capabilities(), frame)?;
    let mut out = Exposures::default();
    for w in session.seed_white_balance(&windows).await? {
        if w.exposure == 0 { return Err(other("the scanner does not say how bright its light is")); }
        out.set(w.channel(), (f64::from(w.exposure) * LIGHT) as u32);
    }
    Ok(out)
}

async fn scan(session: &mut Session, request: &Request, state: &Path, mut say: impl FnMut(f64)) -> Result<(), Failure> {
    if !resolutions(session.capabilities()).contains(&request.dpi) { return Err(other(format!("{} dpi is not offered", request.dpi))); }
    let recipe = Recipe::new(session.capabilities(), Some(request.dpi), 1, false, request.infrared.is_some());
    recipe.supported(session.capabilities())?;

    let start = if request.area.is_none() { 0.1 } else { 0.0 }; // the share of looking for the frames
    let frames = frames(session, request, state, &mut |part| say(part * start)).await?;
    if frames.is_empty() { return Err(other("no pictures were found on the film")); }

    let caps = session.capabilities();
    let film = Strip::of(caps);
    let optical = caps.address.x_axis.optical_dpi;
    let pitch = u32::from(optical / request.dpi);
    let left = caps.address.x_axis.address_range.start;
    let area = request.area.unwrap_or([0.0, 0.0, film.width, frames.len() as f64 * film.step - BAR]);
    let mut canvas = Canvas::new(area, request.dpi, request.infrared.is_some())?;
    let place = |n: usize| (n as f64 * film.step / 25.4 * f64::from(request.dpi)).round() as usize;
    let wanted: Vec<(usize, Rect)> =
        frames.into_iter().enumerate().filter(|(n, f)| canvas.wants(place(*n), ((f.bottom - f.top) / pitch) as usize)).collect();
    if wanted.is_empty() { return Err(other("there is no picture at this place")); }

    let exposures = exposures(session, &recipe, wanted[0].1).await?;
    // A preview need not be sharp. Each picture then gets a focus of its own.
    let focus = if request.area.is_none() { Focus::Hold } else { Focus::default() };
    let mut samples = Samples::default();
    for (i, (n, frame)) in wanted.iter().enumerate() {
        if go_on().is_break() { return Err(Error::Cancelled.into()); }
        // Always the whole frame: only for the frames it measured itself does nkscan need no measurement of the film from the same session.
        let options = Options { exposures: Some(&exposures), focus, ..Options::default() };
        let pass = frame::scan_frame_with(session, &recipe, *frame, options, &mut samples, |_, p| {
            say(start + (1.0 - start) * (i as f64 + p.bytes as f64 / p.total.max(1) as f64) / wanted.len() as f64);
            go_on()
        })
        .await?
        .pass;
        let ids: Vec<Channel> = pass.layout.colors().map(Channel::from).collect();
        let plane = |c: Channel| ids.iter().position(|&i| i == c).and_then(|i| samples.colors.get(i)).map(Vec::as_slice);
        let (Some(r), Some(g), Some(b)) = (plane(Channel::Red), plane(Channel::Green), plane(Channel::Blue)) else {
            return Err(other("the scanner did not send three colours"));
        };
        let there = filled_columns(&[r, g, b], pass.rows, pass.cols);
        if there * 100 < pass.cols * 99 { return Err(other(format!("only {there} of {} lines arrived", pass.cols))); }
        if request.infrared.is_some() && samples.ir.is_none() { return Err(other("the scanner sent no infrared")); }
        let x = (frame.left.saturating_sub(left) / pitch) as usize;
        // a pass may be a little longer than the frame, but must not reach into the next one
        let columns = there.min(place(n + 1) - place(*n));
        canvas.lay([r, g, b], samples.ir.as_deref(), (pass.rows, columns, pass.cols), x, place(*n));
    }
    // the infrared picture first: a colour picture that is there is complete
    if let Some(path) = &request.infrared { write_tiff(path, &canvas.infrared, canvas.width, canvas.height, request.dpi)?; }
    write_tiff(&request.output, &canvas.colour, canvas.width, canvas.height, request.dpi)?;
    Ok(())
}

async fn open(product: u16) -> Result<Session, Failure> {
    let found = device::list().await.into_iter().find(|d| d.model.and_then(|m| m.usb()) == Some(product)).ok_or(Error::NotFound)?;
    if !found.opened { return Err(Failure("busy", "another program is using the scanner".into())); }
    Ok(Session::open(found.open().await?).await?)
}

fn run(arguments: &[String]) -> Result<(), Failure> {
    let value = |name: &str| arguments.iter().position(|a| a == name).and_then(|i| arguments.get(i + 1)).cloned();
    let need = |name: &str| value(name).ok_or_else(|| other(format!("{name} is missing")));
    let wrong = |name: &str| other(format!("{name} is wrong"));
    let product = u16::from_str_radix(&need("--usb")?, 16).map_err(|_| wrong("--usb"))?;
    let state = PathBuf::from(need("--state")?);
    let request = match arguments.first().map(String::as_str) {
        Some("info") => None,
        Some("scan") => Some(Request {
            film: need("--film")?.parse().map_err(|_| wrong("--film"))?,
            dpi: need("--dpi")?.parse().map_err(|_| wrong("--dpi"))?,
            area: value("--area").map(|a| area(&a).ok_or_else(|| wrong("--area"))).transpose()?,
            output: need("--output")?.into(),
            infrared: value("--infrared").map(PathBuf::from),
        }),
        _ => return Err(other("info or scan?")),
    };
    pollster::block_on(async {
        let mut session = open(product).await?;
        let mut last = -1;
        let done = match &request {
            None => info(&mut session, &state).await.map(|text| print!("{text}")),
            Some(request) => {
                scan(&mut session, request, &state, |part| {
                    let now = (part * 1000.0) as i32;
                    if now != last { eprintln!("{:.1}%", f64::from(now) / 10.0); }
                    last = now;
                })
                .await
            }
        };
        // Stops a scan that was not read to its end, and lets go of the scanner. The film stays where it is.
        let closed = session.close().await;
        done?;
        Ok(closed?)
    })
}

fn area(text: &str) -> Option<[f64; 4]> {
    let v: Vec<f64> = text.split(',').map(|p| p.parse().ok()).collect::<Option<_>>()?;
    let v: [f64; 4] = v.try_into().ok()?;
    v.iter().all(|x| x.is_finite() && *x >= 0.0 && *x < 10_000.0).then_some(v)
}

extern "C" fn stop(_: i32) { STOP.store(true, Ordering::Relaxed); }

unsafe extern "C" { fn signal(number: i32, handler: extern "C" fn(i32)) -> usize; }

fn main() -> ExitCode {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    // only a scan looks at the flag
    if arguments.first().is_some_and(|a| a == "scan") { unsafe { signal(2, stop) }; } // SIGINT
    match run(&arguments) {
        Ok(()) => ExitCode::SUCCESS,
        Err(Failure(word, text)) => {
            eprintln!("{word}: {text}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests;
