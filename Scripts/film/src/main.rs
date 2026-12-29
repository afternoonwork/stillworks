// SPDX-License-Identifier: GPL-3.0-or-later
//! Scans film for Stillworks with scanners that SANE does not drive, or not fully: Nikon's LS-40, LS-50 and LS-5000, Minolta's Elite 5400 and 5400 II.
//!
//! stillworks-film info --usb 4001 --state FILE
//! stillworks-film scan --usb 4001 --state FILE --film negative --dpi 4000 [--area x,y,width,height] --output FILE [--infrared FILE]
//!
//! The pictures of a strip or holder lie one below the other on one long film area, with a dark bar between them, so that Stillworks treats them
//! as it would on a flatbed. Without an area everything is scanned: that is the preview, and what the scans after it need to know goes into the state file.

mod minolta;
mod nikon;

use nkscan::scan::profile::Film;
use std::{
    fs::File,
    io::{self, BufWriter, Write},
    ops::ControlFlow,
    path::{Path, PathBuf},
    process::ExitCode,
    sync::atomic::{AtomicBool, Ordering},
};

const BAR: f64 = 5.0; // mm between two pictures: more than Stillworks takes for a hole in one picture

static STOP: AtomicBool = AtomicBool::new(false);
#[cfg(test)]
static ALONE: std::sync::Mutex<()> = std::sync::Mutex::new(()); // the tests share the flag

fn go_on() -> ControlFlow<()> {
    if STOP.load(Ordering::Relaxed) { ControlFlow::Break(()) } else { ControlFlow::Continue(()) }
}

/// What went wrong: a word for Stillworks, and a sentence.
#[derive(Debug)]
struct Failure(&'static str, String);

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
    let mut last = -1;
    let say = |part: f64| {
        let now = (part * 1000.0) as i32;
        if now != last { eprintln!("{:.1}%", f64::from(now) / 10.0); }
        last = now;
    };
    if minolta::MODELS.iter().any(|m| m.product == product) {
        let (usb, model) = minolta::Usb::open(product)?;
        let mut scanner = minolta::Scanner::open(usb, model, &state)?;
        return match &request {
            None => { print!("{}", scanner.info()); Ok(()) }
            Some(request) => scanner.scan(request, say),
        };
    }
    pollster::block_on(async {
        let mut session = nikon::open(product).await?;
        let done = match &request {
            None => nikon::info(&mut session, &state).await.map(|text| print!("{text}")),
            Some(request) => nikon::scan(&mut session, request, &state, say).await,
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

