//! The whole way through nkscan with a pretend LS-50. Its pages are recordings that come with nkscan, only its film has no perforation to look for:
//! nkscan then takes the frames from the pages, eight in a row. Each dot says where on the film it lies.

use super::*;
use crate::STOP;
use nkscan::transport::{self, BoxFuture, Completion, Data, Sense, Status, Transport};
use std::{path::PathBuf, sync::atomic::Ordering, collections::HashMap, sync::{Arc, Mutex}, time::Duration};

#[derive(Default)]
struct Seen {
    exposures: Vec<u32>,
    operations: Vec<u8>, // what the mechanics were told to do
    aborted: bool,
    passes: usize,
}

struct Pretend {
    pages: HashMap<String, Vec<u8>>,
    windows: HashMap<u8, Vec<u8>>,
    stream: Vec<u8>,
    at: usize,
    film: bool,
    stop_after: Option<usize>,
    seen: Arc<Mutex<Seen>>,
}

fn number(b: &[u8]) -> u32 { b.iter().fold(0, |n, &x| n << 8 | u32::from(x)) }

fn refuse(key: u8, asc: u8, ascq: u8) -> Completion {
    let sense = Sense { key, asc, ascq, tsc: None, ili: false, information: None, raw: Vec::new() };
    Completion { status: Status::CheckCondition, sense: Some(sense), transferred: 0 }
}

impl Pretend {
    fn new(seen: Arc<Mutex<Seen>>) -> Self {
        let folder = Path::new(env!("CARGO_MANIFEST_DIR")).join("../nkscan/tests/fixtures/thumbnail_window/ls50");
        let mut pages = HashMap::new();
        for e in fs::read_dir(folder).unwrap().map(Result::unwrap) {
            let name = e.file_name().into_string().unwrap();
            if let Some(code) = name.strip_prefix("page_").and_then(|n| n.strip_suffix(".bin")) { pages.insert(code.to_string(), fs::read(e.path()).unwrap()); }
        }
        pages.get_mut("e1").unwrap()[9] &= !0x40; // cannot read the perforation
        Self { pages, windows: HashMap::new(), stream: Vec::new(), at: 0, film: true, stop_after: None, seen }
    }

    /// The light on the film: red counts the dots across, green those along the whole film, blue is always the same.
    fn expose(&mut self, ids: &[u8]) {
        let w = &self.windows[&ids[0]];
        let pitch = 4000 / number(&w[2..4]);
        let (left, top, width, height) = (number(&w[6..10]), number(&w[10..14]), number(&w[14..18]), number(&w[18..22]));
        self.stream.clear();
        for y in 0..height / pitch {
            for id in [1, 2, 3, 9].into_iter().filter(|id| ids.contains(id)) { // infrared comes after the colours
                for x in 0..width / pitch {
                    let across = left / pitch + x;
                    let value = match id { 1 => across + 5, 2 => top / pitch + y + 5, 3 => 77, _ => across + 3000 };
                    self.stream.extend((value as u16).to_be_bytes());
                }
            }
        }
        self.at = 0;
    }

    fn answer(&mut self, cdb: &[u8], data: Data) -> Completion {
        let mut reply = Vec::new();
        let mut out: &[u8] = &[];
        let mut buffer: &mut [u8] = &mut [];
        match data {
            Data::Out(b) => out = b,
            Data::In(b) => buffer = b,
            Data::None => {}
        }
        match cdb[0] {
            0x00 if !self.film => return refuse(2, 0x3a, 0),
            0x12 => match self.pages.get(&if cdb[1] & 1 == 0 { "std".to_string() } else { format!("{:02x}", cdb[2]) }) {
                Some(page) => reply = page.clone(),
                None => return refuse(5, 0x24, 0),
            },
            0x24 => {
                self.seen.lock().unwrap().exposures.push(number(&out[8 + 46..8 + 50]));
                self.windows.insert(out[8], out[8..].to_vec());
            }
            0x25 => reply = vec![0, 6, 0, 0, 0, 0, 0, 58],
            0x1b => {
                self.expose(out);
                self.seen.lock().unwrap().passes += 1;
            }
            0x28 if cdb[2] == 0 => {
                if self.at >= self.stream.len() { return refuse(5, 0x2c, 0); }
                let end = (self.at + buffer.len()).min(self.stream.len());
                reply = self.stream[self.at..end].to_vec();
                self.at = end;
                if self.stop_after.is_some_and(|n| end >= n) { STOP.store(true, Ordering::Relaxed); }
            }
            0x28 if cdb[2] == 0x8c => {
                reply = vec![0x8c, 32, 0, 0, 0, 4];
                reply.extend(59248u32.to_be_bytes());
            }
            0x28 => return refuse(5, 0x24, 0),
            0xe0 => self.seen.lock().unwrap().operations.push(cdb[2]),
            0xe1 => reply = vec![0; buffer.len()],
            0xc0 => self.seen.lock().unwrap().aborted = true,
            _ => {}
        }
        let n = reply.len().min(buffer.len());
        buffer[..n].copy_from_slice(&reply[..n]);
        Completion { status: Status::Good, sense: None, transferred: n }
    }
}

impl Transport for Pretend {
    fn max_transfer(&self) -> usize { 65536 }
    fn execute<'a>(&'a mut self, cdb: &'a [u8], data: Data<'a>, _: Duration) -> BoxFuture<'a, Result<Completion, transport::Error>> {
        Box::pin(std::future::ready(Ok(self.answer(cdb, data))))
    }
}

struct Run {
    folder: PathBuf,
    seen: Arc<Mutex<Seen>>,
}

impl Run {
    fn new(name: &str) -> Self {
        let folder = std::env::temp_dir().join(format!("stillworks-film-{name}-{}", std::process::id()));
        fs::create_dir_all(&folder).unwrap();
        Self { folder, seen: Arc::default() }
    }

    fn session(&self, change: impl FnOnce(&mut Pretend)) -> Session {
        let mut unit = Pretend::new(self.seen.clone());
        change(&mut unit);
        pollster::block_on(Session::open(Box::new(unit))).unwrap()
    }

    fn scan(&self, dpi: u16, area: Option<[f64; 4]>, infrared: bool, name: &str, change: impl FnOnce(&mut Pretend)) -> Result<Vec<f64>, Failure> {
        let mut session = self.session(change);
        let mut said = Vec::new();
        let request = Request {
            film: Film::Negative, dpi, area,
            output: self.folder.join(format!("{name}.tiff")),
            infrared: infrared.then(|| self.folder.join(format!("{name}-ir.tiff"))),
        };
        let done = pollster::block_on(scan(&mut session, &request, &self.folder.join("state"), |p| said.push(p)));
        pollster::block_on(session.close()).unwrap();
        done.map(|()| said)
    }

    /// Width, height and the values, by the fixed places in our own files.
    fn read(&self, name: &str) -> (usize, usize, Vec<u16>) {
        let b = fs::read(self.folder.join(format!("{name}.tiff"))).unwrap();
        let entry = |tag: u16| {
            let e = (0..12).map(|i| &b[10 + 12 * i..22 + 12 * i]).find(|e| e[..2] == tag.to_le_bytes()).unwrap();
            u32::from_le_bytes(e[8..12].try_into().unwrap()) as usize
        };
        let data = &b[entry(273)..];
        assert_eq!(data.len(), entry(279));
        (entry(256), entry(257), data.chunks(2).map(|v| u16::from_le_bytes([v[0], v[1]])).collect())
    }
}

impl Drop for Run {
    fn drop(&mut self) { let _ = fs::remove_dir_all(&self.folder); }
}

/// Back from the full 16 bits to the 14 of the scanner.
fn sent(v: u16) -> usize { (f64::from(v) * 16383.0 / 65535.0).round() as usize }

#[test]
fn a_strip_becomes_one_long_film() {
    let _alone = crate::ALONE.lock();
    let run = Run::new("strip");
    let text = pollster::block_on(async { info(&mut run.session(|_| {}), &run.folder.join("state")).await }).unwrap();
    assert!(text.starts_with("resolutions 100,") && text.contains(",400,") && text.contains(",2000,4000\nwidth 25.06\nheight 1708"), "{text}");

    // a picture needs a preview first, and the film must be there
    assert_eq!(run.scan(400, Some([0.0, 0.0, 10.0, 10.0]), false, "early", |_| {}).unwrap_err().0, "film-moved");
    assert_eq!(run.scan(400, None, false, "empty", |u| u.film = false).unwrap_err().0, "no-film");

    // the preview: eight frames of 37.84 mm with bars of 5 mm
    let said = run.scan(400, None, false, "preview", |_| {}).unwrap();
    assert!(said.windows(2).all(|w| w[0] <= w[1]) && said.last().is_some_and(|&p| p > 0.99 && p <= 1.0));
    let (width, height, v) = run.read("preview");
    let step = (5959.0 / 4000.0 * 25.4 + 5.0) / 25.4 * 400.0;
    assert_eq!((width, height), (395, (8.0 * step - 5.0 / 25.4 * 400.0f64).round() as usize));
    for n in 0..8 {
        let y = (n as f64 * step).round() as usize;
        for (dx, dy) in [(0, 0), (390, 20), (17, 590)] {
            let i = 3 * ((y + dy) * width + dx);
            assert_eq!((sent(v[i]), sent(v[i + 2])), (dx + 5, 77), "frame {n}");
            assert!(sent(v[i + 1]).abs_diff(5959 * n / 10 + dy + 5) <= 1, "frame {n}");
        }
        if n < 7 { assert_eq!(v[3 * ((y + 630) * width + 100)], 0); } // the bar
    }
    {
        let mut seen = run.seen.lock().unwrap();
        assert_eq!((seen.passes, seen.aborted), (8, false));
        assert!(seen.exposures.ends_with(&[53323; 3]), "{:?}", seen.exposures);
        assert!(seen.operations.iter().all(|&o| o == 0xc1), "{:x?}", seen.operations); // only the lens, and where it was
        *seen = Seen::default();
    }

    // a part of the third frame, finer and with infrared
    let top = 2.0 * (step / 400.0 * 25.4) + 3.0;
    run.scan(1000, Some([2.54, top, 12.7, 25.4]), true, "third", |_| {}).unwrap();
    let ((width, height, v), (w, h, dark)) = (run.read("third"), run.read("third-ir"));
    assert_eq!((width, height, w, h, dark.len()), (500, 1000, 500, 1000, 500_000));
    assert_eq!(sent(v[3 * (10 * 500 + 7)]), 100 + 7 + 5);
    assert!(sent(v[3 * (10 * 500 + 7) + 1]).abs_diff(5959 * 2 / 4 + 118 + 10 + 5) <= 2);
    assert_eq!(sent(dark[10 * 500 + 7]), 100 + 7 + 3000);
    {
        let seen = run.seen.lock().unwrap();
        assert_eq!(seen.passes, 1);
        assert!(!seen.operations.contains(&0xd0), "the film was put out");
    }
    assert_eq!(run.scan(1000, Some([0.0, 1000.0, 10.0, 10.0]), false, "nowhere", |_| {}).unwrap_err().1, "there is no picture at this place");

    // stopping in the middle of a pass ends the scan in the scanner too, and leaves no file
    let stopped = run.scan(1000, Some([0.0, 0.0, 20.0, 30.0]), false, "stopped", |u| u.stop_after = Some(1_000_000));
    STOP.store(false, Ordering::Relaxed);
    assert_eq!(stopped.unwrap_err().0, "cancelled");
    assert!(run.seen.lock().unwrap().aborted && !run.folder.join("stopped.tiff").exists());
}
