//! Minolta's DiMAGE Scan Elite 5400 and Konica Minolta's 5400 II.
//!
//! Carried over from the Python driver dimage5400 0.1.1 by verysimples (<https://github.com/verysimples/dimage5400>, GPL-3.0-or-later), whose author
//! tried it on one of each. Every command goes out as there, in the same order and byte for byte: `minolta/commands` holds what the original sends.
//! Please change nothing here without a real scanner. A command that the scanner does not expect can lock it up until it is switched off.
//!
//! The slots of the film holder lie one below the other on the long film area. All values are light compared with no film, whatever the exposure was.

use crate::{BAR, Failure, Film, Request, go_on, other, write_tiff};
use std::{fs, io, path::{Path, PathBuf}, time::Duration};

const DPI: usize = 5400;
const UNIT: f64 = 5400.0 / 25.4; // the scanner's units in a mm
const RESOLUTIONS: [u16; 4] = [675, 1350, 2700, 5400];
const SLOTS: usize = 6; // of the strip holder; the slide holder has fewer
const NO_FILM: f64 = 57000.0; // the value for light without film, which Stillworks expects when none is in view
const NOMINAL: u16 = 100; // exposure
const LONGEST: u16 = 300; // exposure; the 5400 can do more, but some changed lamps fail there. The 5400 II has a lower limit of its own
const BRIGHTEST: f64 = 60000.0; // what the thinnest film may reach
const CALIBRATION_LINES: usize = 30;

pub struct Model {
    pub product: u16,
    vendor: u16,
    pixels: usize, // across the film
    lines: usize,  // along the film
    focus_probe: u8,
    focus_sweep: u8,
    focus_kind: u8,
    flags: u8,
    /// Exposure above which the light does not grow any more, and how much brighter than at 100 it is there.
    ceiling: u16,
    ceiling_gain: f64,
    /// The first model: it asks for the ramps of its motor, reads from right to left, and measures itself in its own way.
    first: bool,
}

/// All colours of the 5400 II get the lowest of the three exposures. It can lock up well above 200.
pub const MODELS: [Model; 2] = [
    Model { product: 0x0012, vendor: 0x132b, pixels: 5328, lines: 7920, focus_probe: 0x90, focus_sweep: 0x14, focus_kind: 3, flags: 0, ceiling: 200, ceiling_gain: 1.975, first: false },
    Model { product: 0x400e, vendor: 0x0686, pixels: 5232, lines: 7800, focus_probe: 0x00, focus_sweep: 0x08, focus_kind: 1, flags: 0x10, ceiling: 511, ceiling_gain: 5.36, first: true },
];

impl Model {
    fn gain(&self, exposure: u16) -> f64 {
        let v = exposure.clamp(1, self.ceiling);
        if v <= 100 { f64::from(v) / 100.0 } else { 1.0 + f64::from(v - 100) / f64::from(self.ceiling - 100) * (self.ceiling_gain - 1.0) }
    }

    /// The exposure that each colour really gets.
    fn applied(&self, e: [u16; 3]) -> [u16; 3] { if self.first { e } else { [e[0].min(e[1]).min(e[2]); 3] } }

    fn exposure_for(&self, gain: f64) -> u16 {
        let (mut low, mut high) = (1, self.ceiling);
        while low < high {
            let middle = (low + high).div_ceil(2);
            if self.gain(middle) <= gain { low = middle } else { high = middle - 1 }
        }
        low
    }

    fn slot_height(&self) -> f64 { self.lines as f64 / UNIT }
    fn step(&self) -> f64 { self.slot_height() + BAR }
}

/// What the driver needs of USB, and of the time. The tests have their own.
pub trait Bus {
    fn write(&mut self, data: &[u8], timeout: Duration) -> Result<(), Failure>;
    /// At most `most` bytes: what one transfer brings.
    fn read(&mut self, most: usize, timeout: Duration) -> Result<Vec<u8>, Failure>;
    fn sleep(&mut self, time: Duration);
    fn now(&self) -> Duration;
}

enum Error {
    /// The scanner refused a command; the two numbers say why.
    Refused(String, Option<(u8, u8)>),
    Busy,
    Stopped,
    Other(Failure),
}

impl From<Failure> for Error { fn from(f: Failure) -> Self { Self::Other(f) } }
impl From<io::Error> for Error { fn from(e: io::Error) -> Self { Self::Other(e.into()) } }

impl From<Error> for Failure {
    fn from(e: Error) -> Self {
        match e {
            Error::Refused(text, _) => other(text),
            Error::Busy => other("the scanner is busy"),
            Error::Stopped => Failure("cancelled", "stopped".into()),
            Error::Other(f) => f,
        }
    }
}

fn refused(text: impl Into<String>) -> Error { Error::Refused(text.into(), None) }

type Done<T = ()> = Result<T, Error>;

const fn seconds(s: u64) -> Duration { Duration::from_secs(s) }
const USUAL: Duration = seconds(30);

mod kind { // of data, for reading and sending
    pub const IMAGE: u8 = 0x00;
    pub const CALIBRATION_FORMAT: u8 = 0x60;
    pub const WHITE: u8 = 0x62;
    pub const DARK: u8 = 0x66;
    pub const SCAN_INFO: u8 = 0x6c;
    pub const GAMMA: u8 = 0x81;
    pub const SHADING: u8 = 0x82;
    pub const MATRIX: u8 = 0x83;
    pub const HOLDER: u8 = 0x87;
    pub const FOCUS: u8 = 0x88;
    pub const FIRMWARE: u8 = 0x90;
    pub const LAMP: u8 = 0xa0;
}

/// Places and sizes in the scanner's units, `pixels` and `lines` at `dpi`.
#[derive(Clone)]
struct Window {
    dpi: usize,
    x: usize,
    y: usize,
    width: usize,
    length: usize,
    pixels: usize,
    lines: usize,
    bits: u8,
    exposure: [u16; 3],
    infrared: Option<u8>, // its exposure
    mode: u8,
    set1: u8,
    set2: u8,
    autofocus: u8,
    flags: u8,
}

impl Window {
    fn encode(&self) -> Vec<u8> {
        let line = self.pixels * 3 * if self.bits > 8 { 2 } else { 1 };
        let mut b = vec![0, 0, 0, 0, 0, 0, 0x0b, 0x33, 0, 0];
        b.extend((self.dpi as u16).to_be_bytes());
        b.extend((self.dpi as u16).to_be_bytes());
        for v in [self.x, self.y, self.width, self.length] { b.extend((v as u32).to_be_bytes()); }
        b.extend([0x80, 0x80, 0x80, 0x05, self.bits, 0, 0x7f, 0x03]);
        b.extend([0; 10]);
        b.extend([0xff, 0x14, self.set1, 0xff, 0]);
        b.extend((line as u16).to_be_bytes());
        b.extend((self.lines as u16).to_be_bytes());
        b.extend([self.set2, self.infrared.unwrap_or(0)]);
        for e in self.exposure { b.extend(e.min(511).to_be_bytes()); }
        b.extend([self.mode, self.autofocus, (line >> 16) as u8, (self.lines >> 16) as u8, 0, self.flags, 0]);
        b
    }
}

struct Holder { raw: Vec<u8> }

impl Holder {
    fn loaded(&self) -> bool { self.raw[0] != 0xff }
    fn frame(&self) -> u8 { self.raw[1] }
    fn frames(&self) -> usize { self.raw[2].into() }
}

/// The scanner's own light without film, per dot of the sensor and colour, read while no holder is in.
struct Calibration { white: Vec<f32>, dark: Vec<f32>, infrared_white: Vec<f32>, infrared_dark: Vec<f32>, dark_at_200: Vec<f32> }

impl Calibration {
    fn save(&self, path: &Path) -> io::Result<()> {
        let all = [&self.white, &self.dark, &self.infrared_white, &self.infrared_dark, &self.dark_at_200];
        fs::write(path, all.into_iter().flatten().flat_map(|v| v.to_le_bytes()).collect::<Vec<u8>>())
    }

    fn load(path: &Path, model: &Model) -> Option<Self> {
        let all: Vec<f32> = fs::read(path).ok()?.chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect();
        let n = model.pixels * 3;
        if all.len() != n * if model.first { 4 } else { 5 } { return None; }
        let part = |i: usize| all[(i * n).min(all.len())..((i + 1) * n).min(all.len())].to_vec();
        Some(Self { white: part(0), dark: part(1), infrared_white: part(2), infrared_dark: part(3), dark_at_200: part(4) })
    }

    /// The dark level grows with the exposure.
    fn dark_for(&self, exposure: [u16; 3]) -> Vec<f32> {
        if self.dark_at_200.is_empty() { return self.dark.clone(); }
        self.dark.iter().zip(&self.dark_at_200).enumerate().map(|(i, (a, b))| {
            let t = ((f32::from(exposure[i % 3]) - 100.0) / 100.0).clamp(0.0, 1.0);
            a * (1.0 - t) + b * t
        }).collect()
    }
}

/// The mean of the lines, for each dot and colour.
fn mean(data: &[u16], skip: usize, stride: usize, n: usize) -> Vec<f32> {
    let lines = data.len() / stride;
    (0..n).map(|i| ((0..lines).map(|l| f64::from(data[l * stride + skip + i])).sum::<f64>() / lines as f64) as f32).collect()
}

fn words(b: &[u8]) -> Vec<u16> { b.chunks_exact(2).map(|b| u16::from_le_bytes([b[0], b[1]])).collect() }

pub struct Scanner<B: Bus> {
    bus: B,
    model: &'static Model,
    state: PathBuf,
    calibration: Option<Calibration>,
    /// Until the scanner has measured itself, "not ready" is no reason to wait.
    tolerant: bool,
}

impl<B: Bus> Scanner<B> {
    /// `state` is the file for what the scanner measured without film.
    pub fn open(bus: B, model: &'static Model, state: &Path) -> Result<Self, Failure> {
        let mut s = Self { bus, model, state: state.into(), calibration: None, tolerant: false };
        s.start()?;
        // Without a measurement the scanner cannot be used. That needs the holder out, so it is pushed out.
        if s.calibration.is_none() { s.start_over()?; }
        Ok(s)
    }

    fn command(&mut self, command: &[u8], out: &[u8], wanted: usize, timeout: Duration) -> Done<Vec<u8>> {
        let mut cdb = command.to_vec();
        cdb.resize(10, 0);
        self.bus.write(&cdb, timeout)?;
        if !out.is_empty() { self.bus.write(out, timeout)?; }
        let mut data = Vec::with_capacity(wanted);
        let mut early = None;
        while data.len() < wanted {
            let left = wanted - data.len();
            let part = self.bus.read(left.min(1 << 20), timeout)?;
            if part.is_empty() { return Err(refused("the scanner sent nothing")); }
            if part.len() == 1 && left > 1 { early = Some(part[0]); break; } // it gave up and says why
            data.extend(part);
        }
        let status = match early { Some(s) => s, None => self.status(timeout)? };
        let name = format!("command {:#04x} ({:#04x})", cdb[0], cdb[2]);
        match status {
            0 if data.len() == wanted => Ok(data),
            0 => Err(refused(format!("{name}: only {} of {wanted} bytes", data.len()))),
            2 => {
                let sense = self.sense()?;
                let hex: String = sense.iter().map(|b| format!("{b:02x} ")).collect();
                Err(Error::Refused(format!("{name}: {}", hex.trim_end()), (sense.len() > 13).then(|| (sense[12], sense[13]))))
            }
            8 => Err(Error::Busy),
            s => Err(refused(format!("{name}: status {s:#04x}"))),
        }
    }

    fn status(&mut self, timeout: Duration) -> Done<u8> {
        let b = self.bus.read(512, timeout)?;
        if b.len() == 1 { Ok(b[0]) } else { Err(refused(format!("{} bytes instead of a status", b.len()))) }
    }

    fn sense(&mut self) -> Done<Vec<u8>> {
        self.bus.write(&[3, 0, 0, 0, 22, 0, 0, 0, 0, 0], seconds(5))?;
        let sense = self.bus.read(22, seconds(5))?;
        let _ = self.status(seconds(5));
        Ok(sense)
    }

    fn tell(&mut self, command: &[u8], timeout: Duration) -> Done { self.command(command, &[], 0, timeout).map(|_| ()) }

    fn read(&mut self, kind: u8, length: usize, timeout: Duration) -> Done<Vec<u8>> {
        let n = (length as u32).to_be_bytes();
        self.command(&[0x28, 0, kind, 0, 0x0a, 0x0d, n[1], n[2], n[3]], &[], length, timeout)
    }

    fn send(&mut self, kind: u8, data: &[u8], which: u8) -> Done {
        let n = (data.len() as u32).to_be_bytes();
        self.command(&[0x2a, 0, kind, 0, 0, which, n[1], n[2], n[3]], data, 0, USUAL).map(|_| ())
    }

    fn ready(&mut self) -> Done {
        let end = self.bus.now() + seconds(60);
        loop {
            match self.tell(&[0], seconds(15)) {
                Err(Error::Busy) if self.bus.now() <= end => {}
                Err(Error::Refused(_, Some((0x80, 2)))) if self.bus.now() <= end => if self.tolerant { return Ok(()) },
                done => return done,
            }
            self.bus.sleep(seconds(1));
        }
    }

    fn wait_ready(&mut self, most: Duration) -> Done {
        let end = self.bus.now() + most;
        loop {
            match self.ready() {
                Err(Error::Refused(..) | Error::Busy) if self.bus.now() <= end => self.bus.sleep(Duration::from_millis(500)),
                done => return done,
            }
        }
    }

    fn holder_within(&mut self, timeout: Duration) -> Done<Holder> {
        let raw = match self.read(kind::HOLDER, 8, timeout) {
            Err(Error::Refused(_, Some((0x80, 5)))) => self.read(kind::HOLDER, 8, timeout), // said once: the holder was changed
            r => r,
        }?;
        Ok(Holder { raw })
    }

    fn holder(&mut self) -> Done<Holder> { self.holder_within(USUAL) }

    fn move_to(&mut self, holder: &Holder, frame: u8) -> Done {
        let mut raw = holder.raw.clone();
        raw[1] = frame;
        self.send(kind::HOLDER, &raw, 0)
    }

    fn focus(&mut self, place: i32) -> Done {
        self.send(kind::FOCUS, &[if place < 0 { 0x80 } else { 0 }, place.unsigned_abs().min(255) as u8, 0, 0, 0, 0, 0, 0], 0)
    }

    fn lamp(&mut self) -> Done { self.read(kind::LAMP, 1, USUAL).map(|_| ()) }
    fn format(&mut self) -> Done { self.read(kind::CALIBRATION_FORMAT, 32, USUAL).map(|_| ()) }
    fn window(&mut self, w: &Window) -> Done { self.command(&[0x24, 0, 0, 0, 0, 0, 0, 0, 72, 0], &w.encode(), 0, USUAL).map(|_| ()) }
    fn reserve(&mut self) -> Done { self.tell(&[0x16], USUAL) }
    fn release(&mut self) -> Done { self.tell(&[0x17], USUAL) }
    fn begin(&mut self) -> Done { self.tell(&[0x1b, 0, 0, 0, 1, 0x80], seconds(60)) }
    fn home(&mut self) -> Done { self.tell(&[0x31, 2], seconds(60)) }
    fn image(&mut self, length: usize) -> Done<Vec<u8>> { self.read(kind::IMAGE, length, seconds(60)) }

    /// Sends the carriage home, which also switches the lamp off.
    fn park(&mut self) -> Done {
        self.ready()?;
        self.home()?;
        self.ready()
    }

    /// Waits until the scanner has started, and lets it measure itself if no holder is in.
    fn start(&mut self) -> Done {
        let end = self.bus.now() + seconds(60);
        while self.read(kind::FIRMWARE, 8, USUAL)?[0] != 0 {
            if self.bus.now() > end { return Err(Failure("not-found", "the scanner did not finish starting".into()).into()); }
            self.bus.sleep(Duration::from_millis(500));
        }
        self.command(&[0x12, 0, 0, 0, 0x60, 0], &[], 0x60, seconds(3))?;
        if self.holder()?.loaded() {
            self.wait_ready(seconds(60))?;
            self.calibration = Calibration::load(&self.state, self.model);
            return Ok(());
        }
        self.tolerant = true;
        let done = self.calibrate();
        self.tolerant = false;
        done
    }

    /// Pushes the holder out and measures again. The scanner takes a holder only after that.
    fn start_over(&mut self) -> Done {
        self.tolerant = true;
        let done = self.start_over_now();
        self.tolerant = false;
        done
    }

    fn start_over_now(&mut self) -> Done {
        if self.holder()?.loaded() {
            self.ready()?;
            let holder = self.holder()?;
            if holder.loaded() { self.move_to(&holder, 0xff)?; }
        }
        let end = self.bus.now() + seconds(60);
        while self.holder()?.loaded() {
            if self.bus.now() > end { return Err(refused("the holder did not come out")); }
            self.bus.sleep(seconds(1));
        }
        self.calibrate()
    }

    fn lamp_on(&mut self) -> Done {
        self.focus(0)?;
        self.ready()?;
        self.send(0x92, &[0; 8], 0)?;
        self.ready()?;
        if self.model.first {
            self.lamp()?;
            self.ready()?;
            self.read(0x70, 16, USUAL)?;
            self.ready()?;
            self.read(0x71, 0xad2, USUAL)?;
            self.send(0x92, &[0; 8], 0)?;
            self.ready()?;
        }
        Ok(())
    }

    /// `flags` only for the first model, which always reads infrared too.
    fn calibration_lines(&mut self, kind: u8, exposure: u16, infrared: bool, flags: Option<u8>) -> Done<Vec<u16>> {
        let n = self.model.pixels;
        let mode = match (flags, infrared) { (Some(_), _) => 0x01, (_, true) => 0x11, _ => 0x10 };
        self.window(&Window {
            dpi: DPI, x: 0, y: 0, width: n, length: 1, pixels: n, lines: 1, bits: 12, exposure: [exposure; 3],
            infrared: infrared.then_some(exposure as u8), mode, set1: 0x60, set2: 0, autofocus: 0, flags: flags.unwrap_or(0),
        })?;
        self.ready()?;
        if flags.is_some() {
            self.format()?;
            self.ready()?;
        }
        Ok(words(&self.read(kind, CALIBRATION_LINES * n * 6 * if infrared { 2 } else { 1 }, seconds(120))?))
    }

    fn calibrate(&mut self) -> Done {
        if self.holder()?.loaded() { return Err(refused("the holder is still in")); }
        self.lamp_on()?;
        let n = self.model.pixels * 3;
        // with infrared, its line comes before that of the colours
        let found = if self.model.first {
            let mut lines = Vec::new();
            for (i, (kind, flags)) in [(kind::DARK, 0x11), (kind::DARK, 0x10), (kind::WHITE, 0x05), (kind::WHITE, 0x00)].into_iter().enumerate() {
                if i > 0 { self.ready()?; }
                lines.push(self.calibration_lines(kind, NOMINAL, true, Some(flags))?);
            }
            self.park()?;
            let (dark, white) = (&lines[1], &lines[3]); // the others are for the Grain Dissolver, which is not used
            Calibration { white: mean(white, n, 2 * n, n), dark: mean(dark, n, 2 * n, n), infrared_white: mean(white, 0, 2 * n, n), infrared_dark: mean(dark, 0, 2 * n, n), dark_at_200: Vec::new() }
        } else {
            let white = self.calibration_lines(kind::WHITE, NOMINAL, false, None)?;
            self.ready()?;
            let infrared_white = self.calibration_lines(kind::WHITE, NOMINAL, true, None)?;
            self.park()?;
            let dark = self.calibration_lines(kind::DARK, NOMINAL, false, None)?;
            self.ready()?;
            let infrared_dark = self.calibration_lines(kind::DARK, NOMINAL, true, None)?;
            self.ready()?;
            let dark_at_200 = self.calibration_lines(kind::DARK, 200, false, None)?;
            self.park()?;
            self.home()?;
            self.ready()?;
            Calibration { white: mean(&white, 0, n, n), dark: mean(&dark, 0, n, n), infrared_white: mean(&infrared_white, 0, 2 * n, n), infrared_dark: mean(&infrared_dark, 0, 2 * n, n), dark_at_200: mean(&dark_at_200, 0, n, n) }
        };
        found.save(&self.state)?;
        self.calibration = Some(found);
        Ok(())
    }

    /// Keeps asking, because the first model pulls the holder in only while it is asked.
    fn wait_for_holder(&mut self, say: &mut dyn FnMut(f64)) -> Done {
        let end = self.bus.now() + seconds(60);
        loop {
            let holder = self.holder_within(seconds(300))?; // giving up while the holder moves would block the scanner
            if holder.loaded() && ![0, 0x80].contains(&holder.frame()) { return self.wait_ready(seconds(120)); }
            if go_on().is_break() { return Err(Error::Other(Error::Stopped.into())); } // nothing has moved
            if self.bus.now() > end { return Err(Failure("no-film", "no film holder came in".into()).into()); }
            say(0.0);
            self.bus.sleep(Duration::from_millis(500));
        }
    }

    fn select(&mut self, frame: u8) -> Done {
        let holder = self.holder()?;
        if !holder.loaded() { return Err(Failure("no-film", "the holder is out".into()).into()); }
        self.ready()?;
        self.move_to(&holder, frame)?;
        let end = self.bus.now() + seconds(60);
        while self.bus.now() < end {
            match self.ready().and_then(|()| self.holder()) {
                Ok(h) if h.frame() == frame => return self.holder().map(|_| ()),
                Ok(_) | Err(Error::Refused(..) | Error::Busy) => self.bus.sleep(Duration::from_millis(250)),
                Err(e) => return Err(e),
            }
        }
        Err(refused(format!("the holder did not reach picture {frame}")))
    }

    /// Tells the scanner to change nothing about its values.
    fn prepare(&mut self, w: &Window) -> Done {
        self.ready()?;
        self.window(w)?;
        self.lamp()?;
        self.format()?;
        let (dark, gain) = (vec![0; w.pixels * 2], [0, 0x40].repeat(w.pixels));
        for which in 3..6 { self.send(kind::SHADING, &dark, which)?; }
        for which in 0..3 { self.send(kind::SHADING, &gain, which)?; }
        let matrix = [4, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 4, 0];
        self.send(kind::MATRIX, &matrix, 0)?;
        let gamma: Vec<u8> = (0..1024).map(|i| (i / 4) as u8).collect();
        for which in 0..3 { self.send(kind::GAMMA, &gamma, which)?; }
        self.send(kind::MATRIX, &matrix, 0)
    }

    fn after_begin(&mut self) -> Done {
        if !self.model.first { return self.read(kind::SCAN_INFO, 24, USUAL).map(|_| ()); }
        self.ready()?;
        for which in 0..2 {
            let info = self.read(kind::SCAN_INFO, 24, USUAL)?;
            self.send(kind::SCAN_INFO, &ramp(&info), which)?;
        }
        Ok(())
    }

    /// One pass over the film: for each line first infrared, then the colours, three values per dot each.
    fn pass(&mut self, w: &Window, focus: Option<i32>, say: &mut dyn FnMut(f64)) -> Done<Vec<u16>> {
        if let Some(place) = focus {
            self.ready()?;
            self.focus(if place == 0 { 1 } else { place })?;
        }
        self.prepare(w)?;
        self.reserve()?;
        let done = self.pass_lines(w, say);
        self.release()?;
        self.park()?;
        done
    }

    fn pass_lines(&mut self, w: &Window, say: &mut dyn FnMut(f64)) -> Done<Vec<u16>> {
        self.begin()?;
        self.after_begin()?;
        let line = w.pixels * 12;
        let (mut out, mut stopped, mut done) = (Vec::with_capacity(w.lines * w.pixels * 6), false, 0);
        while done < w.lines {
            // A pass is always read to its end. Letting go of the scanner with lines still waiting locks it up.
            stopped |= go_on().is_break();
            let n = ((1 << 16) / line).max(1).min(w.lines - done);
            let part = self.image(n * line)?;
            if !stopped { out.extend(part.chunks_exact(2).map(|b| u16::from_le_bytes([b[0], b[1]]))); }
            done += n;
            say(done as f64 / w.lines as f64);
        }
        if stopped { Err(Error::Stopped) } else { Ok(out) }
    }

    /// Finds the sharpest place of the lens: the film stands still while the lens goes through its range. Returns the place.
    fn autofocus(&mut self, x: usize, y: usize, exposure: [u16; 3], say: &mut dyn FnMut(f64)) -> Done<i32> {
        const WIDTH: usize = 1072;
        let left = (x as i64 - WIDTH as i64 / 2).min((self.model.pixels - WIDTH) as i64).max(0) as usize;
        let base = Window {
            dpi: DPI, x: left / 16 * 16, y: y / 16 * 16, width: WIDTH, length: 1, pixels: WIDTH, lines: 0, bits: 16, exposure,
            infrared: None, mode: self.model.focus_probe, set1: 0x61, set2: 0, autofocus: 0, flags: self.model.flags,
        };
        let sweep = |w: &Window, m: &Model| Window { mode: m.focus_sweep, set2: 2, autofocus: m.focus_kind, ..w.clone() };
        let (places, sharpness): (Vec<i32>, Vec<f64>) = if self.model.first {
            let places: Vec<i32> = (0..344).map(|i| 170 - i).collect();
            let base = Window { length: 0, lines: places.len(), bits: 8, exposure: [100, 250, 350], ..base };
            self.ready()?;
            self.focus(170)?;
            self.ready()?;
            self.prepare(&base)?;
            self.reserve()?;
            let done = self.first_sweep(&base, &sweep(&base, self.model), say);
            self.end_of_sweep()?;
            (places, done?)
        } else {
            let places: Vec<i32> = (-170..=165).collect();
            let base = Window { lines: places.len(), flags: 0, ..base };
            self.ready()?;
            self.focus(places[0])?;
            self.prepare(&base)?;
            self.reserve()?;
            let probe = self.begin().and_then(|()| self.image(WIDTH * 6));
            self.release()?;
            probe?;
            self.ready()?;
            self.window(&sweep(&base, self.model))?;
            self.lamp()?;
            self.reserve()?;
            let done = self.second_sweep(&places, WIDTH, say);
            self.end_of_sweep()?;
            (places, done?)
        };
        Ok(peak(&places, &sharpness))
    }

    /// The lens goes back to 0 before the carriage goes home; the other way round the holder would come out.
    fn end_of_sweep(&mut self) -> Done {
        self.release()?;
        self.ready()?;
        self.focus(0)?;
        self.home()?;
        self.ready()
    }

    fn second_sweep(&mut self, places: &[i32], width: usize, say: &mut dyn FnMut(f64)) -> Done<Vec<f64>> {
        self.begin()?;
        self.read(kind::SCAN_INFO, 24, USUAL)?;
        let (mut out, mut stopped) = (Vec::new(), false);
        for (i, &place) in places.iter().enumerate() {
            stopped |= go_on().is_break();
            if i > 0 {
                self.ready()?;
                self.focus(place)?;
            }
            let line = words(&self.image(width * 6)?);
            out.push(sharpness(line.iter().skip(1).step_by(3).map(|&v| f64::from(v))));
            say((i + 1) as f64 / places.len() as f64);
        }
        if stopped { Err(Error::Stopped) } else { Ok(out) }
    }

    fn first_sweep(&mut self, base: &Window, sweep: &Window, say: &mut dyn FnMut(f64)) -> Done<Vec<f64>> {
        self.begin()?;
        self.read(0x10, 0x100, USUAL)?;
        self.window(sweep)?;
        self.begin()?;
        self.after_begin()?;
        let line = base.width * 3;
        let (mut out, mut stopped) = (Vec::new(), false);
        while out.len() < base.lines {
            stopped |= go_on().is_break();
            let n = ((1 << 16) / line).min(base.lines - out.len());
            for l in self.image(n * line)?.chunks_exact(line) { out.push(sharpness(l.iter().skip(1).step_by(3).map(|&v| f64::from(v)))); }
            say(out.len() as f64 / base.lines as f64);
        }
        if stopped { Err(Error::Stopped) } else { Ok(out) }
    }

    pub fn info(&self) -> String {
        let list: Vec<String> = RESOLUTIONS.iter().map(u16::to_string).collect();
        format!("resolutions {}\nwidth {:.2}\nheight {:.2}\n", list.join(","), self.model.pixels as f64 / UNIT, SLOTS as f64 * self.model.step() - BAR)
    }

    pub fn scan(&mut self, request: &Request, mut say: impl FnMut(f64)) -> Result<(), Failure> {
        match self.scan_slots(request, &mut say) {
            Err(Error::Stopped) => {
                self.start_over()?; // only then does the scanner take the holder again
                Err(Error::Stopped.into())
            }
            done => Ok(done?),
        }
    }

    fn strip_file(&self) -> PathBuf { self.state.with_extension("strip") }

    /// The exposure for negatives, from the preview, the same for the whole strip.
    fn exposure(&self, request: &Request) -> [u16; 3] {
        let usual = [NOMINAL; 3];
        if request.area.is_none() || matches!(request.film, Film::Positive) { return usual; }
        let Ok(text) = fs::read_to_string(self.strip_file()) else { return usual };
        let v: Vec<u16> = text.split_whitespace().filter_map(|v| v.parse().ok()).collect();
        v.try_into().map_or(usual, |e: [u16; 3]| e.map(|v| v.clamp(NOMINAL, LONGEST.min(self.model.ceiling))))
    }

    fn scan_slots(&mut self, request: &Request, say: &mut dyn FnMut(f64)) -> Done {
        let (m, whole) = (self.model, request.area.is_none());
        if !RESOLUTIONS.contains(&request.dpi) { return Err(other(format!("{} dpi is not offered", request.dpi)).into()); }
        let (pitch, scale, step) = (DPI / usize::from(request.dpi), f64::from(request.dpi) / 25.4, m.step());
        let [x, y, width, height] = request.area.unwrap_or([0.0, 0.0, m.pixels as f64 / UNIT, SLOTS as f64 * step - BAR]);
        let [left, top, columns, rows] = [x, y, width, height].map(|v| (v * scale).round_ties_even() as i64);
        if columns < 1 || rows < 1 || columns * rows * 6 > (1 << 32) - 4096 { return Err(other("this size cannot be scanned").into()); }

        if whole { let _ = fs::remove_file(self.strip_file()); }
        if !self.holder()?.loaded() { self.wait_for_holder(say)?; }
        let slots = self.holder()?.frames().min(SLOTS);
        let wanted: Vec<usize> = (0..slots).filter(|&n| { let at = n as f64 * step; at < y + height && at + m.slot_height() > y }).collect();
        if wanted.is_empty() { return Err(other("there is no picture at this place").into()); }

        let exposure = self.exposure(request);
        let mut colour = vec![0u16; (columns * rows * 3) as usize];
        let mut infrared = vec![0u16; if request.infrared.is_some() { (columns * rows) as usize } else { 0 }];
        let mut brightest = [0f64; 3];
        for (i, &n) in wanted.iter().enumerate() {
            let mut part = |from: f64, share: f64| say((i as f64 + from + (1.0 - from) * share) / wanted.len() as f64);
            if go_on().is_break() { return Err(Error::Stopped); }
            let at = n as f64 * step;
            let from_y = (y - at).max(0.0) * UNIT;
            let to_y = ((y + height - at) * UNIT).min(m.lines as f64);
            let (wy, length) = span(from_y, to_y - from_y, m.lines, 16 * pitch);
            let from_x = if m.first { m.pixels as f64 - (x + width) * UNIT } else { x * UNIT };
            let (wx, across) = span(from_x, width * UNIT, m.pixels, 16 * pitch);

            self.select(n as u8 + 1)?;
            // a preview need not be sharp
            let focus = if whole { None } else { Some(self.autofocus(wx + across / 2, wy + length / 2, exposure, &mut |f| part(0.0, 0.2 * f))?) };
            let w = Window {
                dpi: request.dpi.into(), x: wx, y: wy, width: across, length, pixels: across / pitch, lines: length / pitch, bits: 16, exposure,
                infrared: Some(NOMINAL as u8), mode: 1, set1: 0x61, set2: 0, autofocus: 0, flags: m.flags,
            };
            let raw = self.pass(&w, focus, &mut |f| part(if whole { 0.0 } else { 0.2 }, f))?;
            let calibration = self.calibration.as_ref().expect("measured when opened");
            let light = Light::new(calibration, m, &w, pitch);
            if whole { light.brightest(&raw, &mut brightest); }

            // where the window lies in the picture
            let at_x = if m.first { m.pixels - w.x - w.width } else { w.x } as f64;
            let at_x = (at_x / pitch as f64).round_ties_even() as i64 - left;
            let at_y = (w.y as f64 / pitch as f64 + at * scale).round_ties_even() as i64 - top;
            for (r, line) in raw.chunks_exact(w.pixels * 6).enumerate() {
                let to_y = at_y + r as i64;
                if !(0..rows).contains(&to_y) { continue; }
                for p in 0..w.pixels {
                    let to_x = at_x + if m.first { w.pixels - 1 - p } else { p } as i64;
                    if !(0..columns).contains(&to_x) { continue; }
                    let to = (to_y * columns + to_x) as usize;
                    for c in 0..3 { colour[3 * to + c] = value(light.colour(line, p, c)); }
                    if !infrared.is_empty() { infrared[to] = value(light.infrared(line, p)); }
                }
            }
        }
        if whole && brightest[1] > 0.0 {
            let white = &self.calibration.as_ref().expect("measured when opened").white;
            let e: Vec<String> = (0..3).map(|c| {
                let most = white.iter().skip(c).step_by(3).fold(0f32, |a, &b| a.max(b));
                m.exposure_for(BRIGHTEST / (brightest[c] * f64::from(most)).max(1.0)).clamp(NOMINAL, LONGEST).to_string()
            }).collect();
            fs::write(self.strip_file(), e.join(" "))?;
        }
        // the infrared picture first: a colour picture that is there is complete
        if let Some(path) = &request.infrared { write_tiff(path, &infrared, columns as usize, rows as usize, request.dpi)?; }
        write_tiff(&request.output, &colour, columns as usize, rows as usize, request.dpi)?;
        Ok(())
    }
}

fn value(light: f64) -> u16 { (light * NO_FILM).round_ties_even().clamp(0.0, 65535.0) as u16 }

/// The part of 0..most that holds this one and that the scanner accepts: it starts at a multiple of 16 and has whole grains.
fn span(start: f64, length: f64, most: usize, grain: usize) -> (usize, usize) {
    let start = start.max(0.0) as usize / 16 * 16;
    let length = (((length + 16.0) as usize).div_ceil(grain) * grain).min(most / grain * grain);
    (start.min((most - length) / 16 * 16), length)
}

/// Turns the values of one window into light compared with no film.
struct Light { dark: Vec<f64>, range: Vec<f64>, infrared_dark: Vec<f64>, infrared_range: Vec<f64>, weights: [f64; 3], pixels: usize }

impl Light {
    fn new(c: &Calibration, m: &Model, w: &Window, pitch: usize) -> Self {
        let given = m.applied(w.exposure);
        // the mean of the sensor's dots that make one dot of the picture
        let bin = |all: &[f32]| -> Vec<f64> {
            (0..w.pixels * 3).map(|i| (0..pitch).map(|s| f64::from(all[(w.x + i / 3 * pitch + s).min(m.pixels - 1) * 3 + i % 3])).sum::<f64>() / pitch as f64).collect()
        };
        let range = |white: Vec<f64>, dark: &[f64]| -> Vec<f64> { white.iter().zip(dark).map(|(w, d)| (w - d).max(1.0)).collect() };
        let (dark, infrared_dark) = (bin(&c.dark_for(given)), bin(&c.infrared_dark));
        let mut all = range(bin(&c.white), &dark);
        for (i, v) in all.iter_mut().enumerate() { *v *= m.gain(given[i % 3]); }
        let infrared_range = range(bin(&c.infrared_white), &infrared_dark);
        // The same infrared line is read through the three colour rows; the brighter ones count more.
        let mut weights = [0, 1, 2].map(|c| (infrared_range.iter().skip(c).step_by(3).sum::<f64>() / w.pixels as f64).powi(2));
        let sum: f64 = weights.iter().sum();
        weights = weights.map(|v| v / sum);
        Self { dark, range: all, infrared_dark, infrared_range, weights, pixels: w.pixels }
    }

    fn colour(&self, line: &[u16], p: usize, c: usize) -> f64 {
        let i = 3 * p + c;
        (f64::from(line[3 * self.pixels + i]) - self.dark[i]) / self.range[i]
    }

    fn infrared(&self, line: &[u16], p: usize) -> f64 {
        (0..3).map(|c| { let i = 3 * p + c; (f64::from(line[i]) - self.infrared_dark[i]) / self.infrared_range[i] * self.weights[c] }).sum()
    }

    /// The brightest film, without the outermost dots and the rows in which there is none. In pieces, so that a small bright place counts.
    fn brightest(&self, raw: &[u16], most: &mut [f64; 3]) {
        let inner = self.pixels / 20..self.pixels - self.pixels.div_ceil(20);
        for piece in raw.chunks(256 * self.pixels * 6) {
            let film: Vec<&[u16]> = piece.chunks_exact(self.pixels * 6).filter(|l| quantile(inner.clone().map(|p| self.colour(l, p, 1)).collect(), 0.5) < 0.85).collect();
            if film.is_empty() { continue; }
            for c in 0..3 { most[c] = most[c].max(quantile(film.iter().flat_map(|l| inner.clone().map(|p| self.colour(l, p, c))).collect(), 0.995)); }
        }
    }
}

fn quantile(mut v: Vec<f64>, q: f64) -> f64 {
    let at = q * (v.len() - 1) as f64;
    let (_, &mut low, above) = v.select_nth_unstable_by(at as usize, f64::total_cmp);
    let high = above.iter().copied().fold(f64::INFINITY, f64::min);
    if high.is_finite() { low + (high - low) * at.fract() } else { low }
}

/// How much detail a line shows: independent of how bright it is, and without the noise of single dots.
fn sharpness(line: impl Iterator<Item = f64>) -> f64 {
    let g: Vec<f64> = line.map(|v| v.max(1.0).ln()).collect();
    let mean: Vec<f64> = g.windows(3).map(|w| w.iter().sum::<f64>() / 3.0).collect();
    mean.windows(4).map(|w| (w[3] - w[0]).powi(2)).sum::<f64>() / (mean.len() - 3) as f64
}

/// The place where a parabola through the best three has its top.
fn peak(places: &[i32], sharpness: &[f64]) -> i32 {
    let last = sharpness.len() - 1;
    let smooth: Vec<f64> = (0..=last).map(|i| (0..9).map(|k| sharpness[(i + k).saturating_sub(4).min(last)]).sum::<f64>() / 9.0).collect();
    let i = (0..=last).fold(0, |best, i| if smooth[i] > smooth[best] { i } else { best });
    if i == 0 || i == last { return places[i]; }
    let ([x0, x1, x2], [y0, y1, y2]) = ([i - 1, i, i + 1].map(|i| f64::from(places[i])), [i - 1, i, i + 1].map(|i| smooth[i]));
    let d = (x0 - x1) * (x0 - x2) * (x1 - x2);
    let a = (x2 * (y1 - y0) + x1 * (y0 - y2) + x0 * (y2 - y1)) / d;
    let b = (x2 * x2 * (y0 - y1) + x1 * x1 * (y2 - y0) + x0 * x0 * (y1 - y2)) / d;
    if a < 0.0 { (-b / (2.0 * a)).round_ties_even() as i32 } else { places[i] }
}

/// How the feed motor of the first model speeds up: steps above its final pace and how often each comes, by (span, length of the table).
type Ramp = ((i32, usize), &'static [(i32, usize)]);
#[rustfmt::skip]
const RAMPS: [Ramp; 5] = [
    ((16, 220), &[(16, 1), (15, 1), (14, 5), (13, 4), (12, 5), (11, 5), (10, 6), (9, 6), (8, 7), (7, 8), (6, 9), (5, 11), (4, 12), (3, 16), (2, 21), (1, 33), (0, 69), (-1, 1)]),
    ((16, 252), &[(16, 1), (15, 2), (14, 5), (13, 5), (12, 5), (11, 6), (10, 7), (9, 7), (8, 8), (7, 9), (6, 11), (5, 12), (4, 14), (3, 18), (2, 25), (1, 37), (0, 79), (-1, 1)]),
    ((64, 220), &[(64, 1), (62, 1), (60, 1), (59, 1), (58, 1), (56, 1), (55, 1), (54, 1), (53, 1), (51, 1), (50, 1), (49, 1), (48, 1), (47, 1), (46, 1), (45, 1), (44, 1), (43, 1), (42, 1), (41, 1), (40, 1), (39, 1), (38, 1), (37, 2), (36, 1), (35, 1), (34, 1), (33, 2), (32, 1), (31, 1), (30, 2), (29, 1), (28, 2), (27, 2), (26, 1), (25, 2), (24, 2), (23, 2), (22, 2), (21, 2), (20, 2), (19, 2), (18, 2), (17, 3), (16, 3), (15, 2), (14, 3), (13, 4), (12, 3), (11, 4), (10, 4), (9, 4), (8, 5), (7, 6), (6, 6), (5, 8), (4, 9), (3, 11), (2, 15), (1, 23), (0, 50), (-1, 1)]),
    ((64, 236), &[(64, 1), (62, 1), (60, 1), (59, 1), (58, 1), (57, 1), (56, 1), (54, 1), (53, 1), (52, 1), (51, 1), (50, 1), (49, 1), (48, 1), (47, 1), (46, 1), (45, 1), (44, 1), (43, 1), (42, 1), (41, 1), (40, 2), (39, 1), (38, 1), (37, 1), (36, 2), (35, 1), (34, 1), (33, 2), (32, 1), (31, 2), (30, 1), (29, 2), (28, 2), (27, 1), (26, 2), (25, 2), (24, 2), (23, 2), (22, 2), (21, 2), (20, 2), (19, 3), (18, 2), (17, 3), (16, 3), (15, 3), (14, 3), (13, 4), (12, 3), (11, 4), (10, 5), (9, 5), (8, 5), (7, 6), (6, 7), (5, 8), (4, 10), (3, 12), (2, 16), (1, 25), (0, 53), (-1, 1)]),
    ((64, 252), &[(64, 1), (62, 1), (61, 1), (59, 1), (58, 1), (57, 1), (56, 1), (55, 1), (54, 1), (53, 1), (52, 1), (51, 1), (50, 1), (49, 1), (48, 1), (47, 1), (46, 1), (45, 1), (44, 1), (43, 1), (42, 2), (41, 1), (40, 1), (39, 1), (38, 2), (37, 1), (36, 2), (35, 1), (34, 1), (33, 2), (32, 2), (31, 1), (30, 2), (29, 2), (28, 1), (27, 2), (26, 2), (25, 2), (24, 2), (23, 2), (22, 3), (21, 2), (20, 2), (19, 3), (18, 3), (17, 2), (16, 4), (15, 3), (14, 3), (13, 4), (12, 4), (11, 4), (10, 5), (9, 5), (8, 6), (7, 6), (6, 8), (5, 8), (4, 11), (3, 13), (2, 17), (1, 26), (0, 57), (-1, 1)]),
];

fn ramp_steps(span: i32, length: usize) -> Vec<i32> {
    let all = |r: &Ramp| -> Vec<i32> { r.1.iter().flat_map(|&(v, n)| std::iter::repeat_n(v, n)).collect() };
    if let Some(r) = RAMPS.iter().find(|r| r.0 == (span, length)) { return all(r); }
    // a table that was never recorded: the nearest one, stretched
    let near = RAMPS.iter().min_by_key(|r| ((r.0.0 - span).abs(), r.0.1.abs_diff(length))).expect("there are some");
    let mut steps = all(near);
    steps.pop();
    (0..length.saturating_sub(1)).map(|i| (f64::from(steps[i * steps.len() / (length - 1)] * span) / f64::from(near.0.0)) as i32).chain([-1]).collect()
}

/// The table that the scanner asks for.
fn ramp(info: &[u8]) -> Vec<u8> {
    let word = |i: usize| i32::from(u16::from_be_bytes([info[i], info[i + 1]]));
    let (length, start, pace) = (word(0) as usize, word(12), word(14));
    ramp_steps(start - pace, length).into_iter().map(|v| (pace + v).clamp(0, 0xfe) as u8).collect()
}

/// The scanner on USB.
pub struct Usb { input: nusb::Endpoint<nusb::transfer::Bulk, nusb::transfer::In>, output: nusb::Endpoint<nusb::transfer::Bulk, nusb::transfer::Out>, began: std::time::Instant }


fn lost(e: impl std::fmt::Display) -> Failure { Failure("connection", e.to_string()) }

impl Usb {
    /// The scanner with this product number, if it is there and free.
    pub fn open(product: u16) -> Result<(Self, &'static Model), Failure> {
        use nusb::MaybeFuture;
        let model = MODELS.iter().find(|m| m.product == product).ok_or_else(|| other("no such model"))?;
        let found = nusb::list_devices().wait().map_err(lost)?.find(|d| (d.vendor_id(), d.product_id()) == (model.vendor, model.product));
        let device = found.ok_or_else(|| Failure("not-found", "no such scanner".into()))?.open().wait().map_err(taken)?;
        if device.active_configuration().is_err() { // macOS leaves it so when it was just plugged in
            let first = device.configurations().next().map_or(1, |c| c.configuration_value());
            device.set_configuration(first).wait().map_err(lost)?;
        }
        let interface = device.claim_interface(0).wait().map_err(taken)?;
        let mut usb = Self { input: interface.endpoint(0x83).map_err(lost)?, output: interface.endpoint(0x01).map_err(lost)?, began: std::time::Instant::now() };
        for _ in 0..16 { // what is left from a program that ended early
            if usb.read(1 << 20, Duration::from_millis(100)).is_err() { break; }
        }
        Ok((usb, model))
    }
}

fn taken(e: nusb::Error) -> Failure {
    if matches!(e.kind(), nusb::ErrorKind::Busy | nusb::ErrorKind::PermissionDenied) { Failure("busy", e.to_string()) } else { lost(e) }
}

impl Bus for Usb {
    fn write(&mut self, data: &[u8], timeout: Duration) -> Result<(), Failure> {
        let done = self.output.transfer_blocking(data.to_vec().into(), timeout);
        done.status.map_err(lost)?;
        if done.actual_len == data.len() { Ok(()) } else { Err(lost("the scanner did not take everything")) }
    }

    fn read(&mut self, most: usize, timeout: Duration) -> Result<Vec<u8>, Failure> {
        let packet = self.input.max_packet_size().max(1); // only whole packets can be asked for
        let done = self.input.transfer_blocking(nusb::transfer::Buffer::new(most.next_multiple_of(packet)), timeout);
        done.status.map_err(lost)?;
        if done.actual_len > most { return Err(lost("the scanner sent too much")); }
        Ok(done.buffer[..done.actual_len].to_vec())
    }

    fn sleep(&mut self, time: Duration) { std::thread::sleep(time); }
    fn now(&self) -> Duration { self.began.elapsed() }
}

#[cfg(test)]
#[path = "minolta/tests.rs"]
mod tests;
