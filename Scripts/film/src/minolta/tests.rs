//! Runs the driver against a pretend scanner and compares every transfer with `commands/*.txt`: that is what dimage5400, the original in Python,
//! did with the same pretend scanner. The scanner is not friendly: it is busy or not ready now and then, and answers with whole numbers only,
//! so that both programs got exactly the same data.

use super::*;
use crate::STOP;
use std::sync::atomic::Ordering;

#[derive(Default)]
struct Pretend {
    first: bool,
    pixels: i64,
    log: Vec<String>, // one line for each command
    clock: Duration,
    queue: std::collections::VecDeque<Vec<u8>>,
    pending: Option<Vec<u8>>, // a command that waits for its data
    sense: (u8, u8),
    asked: usize,
    starting: usize,
    calibrated: bool,
    loaded: bool,
    arriving: usize, // times the scanner is asked before the holder is in; 0: none comes
    slot: u8,
    moving: usize,
    lens: i32,
    line: i64,
    ramps: usize,
    window: Vec<u8>,
    windows: usize,
    writes: usize,
    stop_at: usize, // write that is the last before the user stops
    lose_at: usize,
    refuse: usize, // window that is not accepted
}

fn number(b: &[u8]) -> i64 { b.iter().fold(0, |n, &x| n << 8 | i64::from(x)) }
fn pack(v: impl Iterator<Item = i64>) -> Vec<u8> { v.flat_map(|v| (v as u16).to_le_bytes()).collect() }
fn short(b: &[u8]) -> String {
    if b.len() <= 72 { return b.iter().map(|b| format!("{b:02x}")).collect(); }
    let hash = b.iter().fold(0xcbf2_9ce4_8422_2325u64, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3));
    format!("{}:{hash:016x}", b.len())
}

impl Pretend {
    fn new(m: &Model, loaded: bool) -> Self {
        Self { first: m.first, pixels: m.pixels as i64, loaded, slot: 1, starting: 2, ..Self::default() }
    }

    fn white(&self, at: i64, c: i64) -> i64 { 50000 + (at * 7 + c * 1000) % 9000 }
    fn dark(&self, at: i64, c: i64) -> i64 { 300 + (at * 3 + c) % 50 }
    fn infrared_white(&self, at: i64, c: i64) -> i64 { if self.first && c > 0 { 3000 + at % 100 } else { 40000 + (at * 5 + c * 300) % 5000 } }

    fn answer(&mut self, cdb: &[u8], out: &[u8]) {
        let (wanted, kind) = (number(&cdb[6..9]) as usize, cdb[2]);
        let mut data = Vec::new();
        let mut refused = None;
        match cdb[0] {
            0x00 => {
                self.asked += 1;
                if self.asked % 23 == 0 { self.queue.push_back(vec![8]); return; }
                if !self.calibrated && !self.loaded || self.asked % 31 == 0 { refused = Some((0x80, 2)); }
            }
            0x03 => { data = vec![0; 22]; data[2] = 2; (data[12], data[13]) = self.sense; }
            0x12 => data = vec![0x20; 0x60],
            0x24 => {
                self.windows += 1;
                if self.windows == self.refuse { refused = Some((0x24, 0)); } else { self.window = out.to_vec(); }
            }
            0x1b => self.line = 0,
            0x2a if kind == 0x88 => self.lens = i32::from(out[1]) * if out[0] > 0 { -1 } else { 1 },
            0x2a if kind == 0x87 && out[1] == 0xff => (self.loaded, self.moving) = (false, 3),
            0x2a if kind == 0x87 => (self.slot, self.moving) = (out[1], 3),
            0x28 => match kind {
                0x87 => {
                    if !self.loaded && self.arriving > 0 && self.calibrated {
                        self.arriving -= 1;
                        if self.arriving == 0 { (self.loaded, self.moving) = (true, 2); refused = Some((0x80, 5)); }
                    }
                    let there = self.loaded || self.moving > 0;
                    data = if there { vec![2, if self.moving > 0 { 0x80 } else { self.slot }, 6, 9, 0, 0, 0, 0] } else { vec![0xff, 0, 0, 0, 0, 0, 0, 0] };
                    if refused.is_none() { self.moving = self.moving.saturating_sub(1); }
                }
                0x90 => {
                    data = vec![u8::from(self.starting > 0), 0, 0, 0, 0, 0, 0, 0];
                    self.starting = self.starting.saturating_sub(1);
                }
                0x62 | 0x66 => data = self.calibration(kind == 0x62),
                0x6c => {
                    // three tables that the motor may ask for, the last one was never recorded
                    let length = [252u8, 236, 240][self.ramps % 3];
                    self.ramps += 1;
                    data = vec![0, length, 0, 1, 0, 0, 0x85, 0x56, 0, 0x32, 0x52, 0xd0, 0, 0x58, 0, 0x18, 0, 2, 0, 0, 0, 0, 0, 0];
                }
                0 => data = self.image(wanted),
                _ => data = vec![0; wanted],
            },
            _ => {}
        }
        if let Some(sense) = refused {
            self.sense = sense;
            self.queue.push_back(vec![2]);
            return;
        }
        if cdb[0] == 0x28 { assert_eq!(data.len(), wanted, "{kind:x}"); }
        for part in data.chunks(1 << 20) { self.queue.push_back(part.to_vec()); }
        self.queue.push_back(vec![0]);
    }

    fn calibration(&mut self, white: bool) -> Vec<u8> {
        assert!(!self.loaded);
        self.calibrated = true;
        let (infrared, exposure) = (self.window[58] > 0, number(&self.window[59..61]));
        let mut v = Vec::new();
        for line in 0..30 {
            if infrared { for at in 0..self.pixels { for c in 0..3 { v.push(if white { self.infrared_white(at, c) } else { 200 + at % 20 } + line % 4); } } }
            for at in 0..self.pixels { for c in 0..3 { v.push(if white { self.white(at, c) } else { self.dark(at, c) * exposure / 100 } + line % 4); } }
        }
        pack(v.into_iter())
    }

    /// Slots 1 to 5 hold film with clear film at its end and a bright mark, slot 6 is empty.
    fn light(&self, x: i64, y: i64, c: i64) -> i64 {
        if self.slot == 6 { return 1000; }
        let film = if y > 7200 { 150 } else if (y - 4000).abs() < 200 && (x - 2000).abs() < 200 { 140 } else { 40 + (x / 200 * 13 + y / 300 * 17 + i64::from(self.slot) * 5) % 60 };
        [film, film * 2 / 5, film / 5][c as usize]
    }

    fn image(&mut self, wanted: usize) -> Vec<u8> {
        let w = self.window.clone();
        let (x, y, pitch) = (number(&w[14..18]), number(&w[18..22]), 5400 / number(&w[10..12]));
        let across = number(&w[22..26]) / pitch;
        if number(&w[26..30]) <= 1 { // the lens is moved, not the film
            let n = across * 3 * if w[34] == 8 { 1 } else { 2 };
            return (0..wanted as i64 / n).flat_map(|_| {
                let place = if w[34] == 8 { 170 - self.line } else { self.lens.into() };
                self.line += 1;
                let sharp = (100 - (place - 37).abs()).max(0);
                let values: Vec<i64> = (0..across * 3).map(|i| ((x + i / 3) * 7919 % 97 - 48) * sharp).collect();
                if w[34] == 8 { values.iter().map(|v| (100 + v.div_euclid(100)) as u8).collect() } else { pack(values.into_iter().map(|v| 10000 + v)) }
            }).collect();
        }
        assert!(self.loaded && w[58] > 0);
        let e = [59, 61, 63].map(|i| number(&w[i..i + 2]));
        let (most, gain) = if self.first { (511, 5360) } else { (200, 1975) };
        let given = if self.first { e } else { [*e.iter().min().unwrap(); 3] };
        assert!(e.iter().all(|&e| e <= most));
        let gains = given.map(|e| if e <= 100 { e * 10 } else { 1000 + (e - 100) * (gain - 1000) / (most - 100) });
        let mut v = Vec::with_capacity(wanted / 2);
        for _ in 0..wanted as i64 / (across * 12) {
            for p in 0..across { for c in 0..3 { let at = x + p * pitch; v.push(200 + at % 20 + (self.infrared_white(at, c) - 200 - at % 20) * 800 / 1000); } }
            for p in 0..across { for c in 0..3 {
                let at = x + p * pitch;
                let dark = self.dark(at, c);
                v.push((dark + (self.white(at, c) - dark) * self.light(at, y + self.line * pitch, c) * gains[c as usize] / 1_000_000).min(65535));
            } }
            self.line += 1;
        }
        pack(v.into_iter())
    }
}

impl Bus for &mut Pretend {
    fn write(&mut self, data: &[u8], timeout: Duration) -> Result<(), Failure> {
        self.writes += 1;
        if self.writes == self.stop_at { STOP.store(true, Ordering::Relaxed); }
        if self.writes == self.lose_at { return Err(lost("gone")); }
        let text = format!("{}@{}", short(data), timeout.as_millis());
        if let Some(cdb) = self.pending.take() {
            self.log.last_mut().unwrap().push_str(&format!(" {text}"));
            self.answer(&cdb, data);
            return Ok(());
        }
        assert!(self.queue.is_empty() && data.len() == 10, "a command while the scanner still has something to say");
        self.log.push(text);
        if matches!(data[0], 0x24 | 0x2a) { self.pending = Some(data.to_vec()); } else { self.answer(data, &[]); }
        Ok(())
    }

    fn read(&mut self, most: usize, timeout: Duration) -> Result<Vec<u8>, Failure> {
        let part = self.queue.pop_front().expect("nothing to read");
        assert!(part.len() <= most);
        self.log.last_mut().unwrap().push_str(&format!(" <{most}@{}", timeout.as_millis()));
        Ok(part)
    }

    fn sleep(&mut self, time: Duration) { self.clock += time; self.log.push(format!("wait {}", time.as_millis())); }
    fn now(&self) -> Duration { self.clock }
}

/// The same line several times in a row is written once.
fn folded(log: &[String]) -> String {
    log.chunk_by(|a, b| a == b).map(|same| if same.len() > 1 { format!("{} x{}\n", same[0], same.len()) } else { format!("{}\n", same[0]) }).collect()
}

struct Run { m: &'static Model, folder: PathBuf }

impl Run {
    /// One start of the program. Returns the word of a failure.
    fn go(&self, name: &str, unit: &mut Pretend, request: Option<(Film, u16, Option<[f64; 4]>, bool)>) -> &'static str {
        STOP.store(false, Ordering::Relaxed);
        let request = request.map(|(film, dpi, area, infrared)| Request {
            film, dpi, area, output: self.folder.join(format!("{name}.tif")), infrared: infrared.then(|| self.folder.join(format!("{name}-ir.tif"))),
        });
        let done = Scanner::open(&mut *unit, self.m, &self.folder.join("state")).and_then(|mut s| request.map_or(Ok(()), |r| s.scan(&r, |_| {})));
        let kept = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("src/minolta/commands/{:04x}-{name}.txt", self.m.product));
        let (now, then) = (folded(&unit.log), fs::read_to_string(&kept).unwrap_or_default());
        if let Some((n, (a, b))) = now.lines().zip(then.lines()).enumerate().find(|(_, (a, b))| a != b) { panic!("{name}, line {}:\n  now  {a}\n  then {b}", n + 1); }
        assert_eq!(now.lines().count(), then.lines().count(), "{name}");
        done.err().map_or("", |f| f.0)
    }

    fn picture(&self, name: &str) -> (usize, Vec<u16>) {
        let b = fs::read(self.folder.join(format!("{name}.tif"))).unwrap();
        let width = u32::from_le_bytes(b[18..22].try_into().unwrap()) as usize; // the first entry of our own files
        (width, words(&b[10 + 144 + 4 + 16..]))
    }
}

#[test]
fn every_command_is_that_of_the_original() {
    let _alone = crate::ALONE.lock();
    for m in &MODELS {
        // STILLWORKS_KEEP=<folder> keeps the pictures, to compare them with those of the original
        let kept = std::env::var_os("STILLWORKS_KEEP").map(PathBuf::from);
        let folder = kept.clone().unwrap_or(std::env::temp_dir().join(format!("stillworks-minolta-{}", std::process::id()))).join(format!("{:04x}", m.product));
        fs::create_dir_all(&folder).unwrap();
        let run = Run { m, folder };
        let step = m.step();
        let third = [5.0, 2.0 * step + 12.0, 12.0, 14.0];
        let new = |loaded| Pretend::new(m, loaded);

        // the holder is in, but nothing was measured yet: it comes out
        let mut unit = new(true);
        assert_eq!(run.go("never-measured", &mut unit, None), "");
        assert!(!unit.loaded && unit.calibrated);
        assert_eq!(run.go("info", &mut new(true), None), "");
        assert_eq!(run.go("no-holder", &mut new(false), Some((Film::Negative, 675, None, false))), "no-film");
        let mut unit = Pretend { arriving: 4, ..new(false) };
        assert_eq!(run.go("preview", &mut unit, Some((Film::Negative, 675, None, false))), "");
        assert_eq!(run.go("negative", &mut new(true), Some((Film::Negative, 2700, Some(third), true))), "");
        assert_eq!(run.go("slide", &mut new(true), Some((Film::Positive, 1350, Some([0.0, 0.0, 24.0, 36.0]), false))), "");
        assert_eq!(run.go("finest", &mut new(true), Some((Film::Negative, 5400, Some([3.0, 3.0, 3.0, 2.0]), true))), "");
        assert_eq!(run.go("two-slots", &mut new(true), Some((Film::MonochromeNegative, 675, Some([1.0, 30.0, 20.0, 40.0]), true))), "");
        assert_eq!(run.go("stopped", &mut Pretend { stop_at: 200, ..new(true) }, Some((Film::Negative, 675, None, false))), "cancelled");
        assert_eq!(run.go("stopped-focus", &mut Pretend { stop_at: 90, ..new(true) }, Some((Film::Negative, 2700, Some(third), true))), "cancelled");
        assert_eq!(run.go("lost", &mut Pretend { lose_at: 150, ..new(true) }, Some((Film::Negative, 675, None, false))), "connection");
        assert_eq!(run.go("refused", &mut Pretend { refuse: 2, ..new(true) }, Some((Film::Negative, 675, None, false))), "other");
        for name in ["no-holder", "stopped", "stopped-focus", "lost", "refused"] { assert!(!run.folder.join(format!("{name}.tif")).exists(), "{name}"); }

        // the values are light: clear film at the end of the first slot, no film in the last, and the bar between two
        let (width, preview) = run.picture("preview");
        let at = |x: f64, y: f64| { let i = (y * 675.0 / 25.4) as usize * width + (x * 675.0 / 25.4) as usize; [0, 1, 2].map(|c| f64::from(preview[3 * i + c]) / NO_FILM) };
        for (found, light) in at(12.0, 35.0).into_iter().zip([0.15, 0.06, 0.03]) { assert!((found - light).abs() < 0.002, "{found} {light}"); }
        assert!(at(12.0, 5.0 * step + 20.0).iter().all(|v| (v - 1.0).abs() < 0.002) && at(12.0, step - 2.5) == [0.0; 3]);
        let (width, dark) = run.picture("negative-ir");
        assert_eq!((width, dark.len() / width), (1276, 1488));
        assert!(dark.iter().all(|&v| (f64::from(v) / NO_FILM - 0.8).abs() < 0.005));
        if kept.is_none() { fs::remove_dir_all(&run.folder).unwrap(); }
    }
}
