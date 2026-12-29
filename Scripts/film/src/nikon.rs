//! Nikon's LS-40, LS-50 and LS-5000, on top of the library nkscan.
//!
//! The scanner takes a strip one frame at a time, so the frames lie one below the other on the long film area. The preview looks for the frames and
//! writes them to the state file, and the scans that follow find them there. They fail if the film was moved since.
//! All pictures get the light that the scanner measured for itself when it was switched on, so a strip keeps one exposure and the film its own colour.

use crate::{BAR, Failure, Film, Request, go_on, other, write_tiff};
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
        window::Recipe,
    },
    session::Session,
};
use std::{fs, path::Path};

const MOST: u32 = 40; // frames of the longest film any adapter takes
const LIGHT: f64 = 0.9; // of the scanner's own exposure, so that light without film stays below the brightest value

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

pub async fn info(session: &mut Session, state: &Path) -> Result<String, Failure> {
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

pub async fn scan(session: &mut Session, request: &Request, state: &Path, mut say: impl FnMut(f64)) -> Result<(), Failure> {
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

pub async fn open(product: u16) -> Result<Session, Failure> {
    let found = device::list().await.into_iter().find(|d| d.model.and_then(|m| m.usb()) == Some(product)).ok_or(Error::NotFound)?;
    if !found.opened { return Err(Failure("busy", "another program is using the scanner".into())); }
    Ok(Session::open(found.open().await?).await?)
}

#[cfg(test)]
mod tests;
