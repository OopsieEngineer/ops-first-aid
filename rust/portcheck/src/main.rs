//! portcheck — check whether TCP ports are reachable.
//!
//! Usage: portcheck [--timeout MS] HOST:PORT [HOST:PORT ...]
//! Exits 0 if every target is open, 1 if any is closed/unreachable, 2 on usage error.

use std::env;
use std::net::{TcpStream, ToSocketAddrs};
use std::process::ExitCode;
use std::thread;
use std::time::{Duration, Instant};

const DEFAULT_TIMEOUT_MS: u64 = 2000;

fn print_usage() {
    eprintln!("Usage: portcheck [--timeout MS] HOST:PORT [HOST:PORT ...]");
    eprintln!("Example: portcheck --timeout 500 example.com:443 localhost:5672");
}

/// Print usage and return the usage-error exit code.
fn usage() -> ExitCode {
    print_usage();
    ExitCode::from(2)
}

/// Try to open a TCP connection; returns the connect time on success.
fn check(target: &str, timeout: Duration) -> Result<Duration, String> {
    let addrs = target
        .to_socket_addrs()
        .map_err(|e| format!("resolve failed: {e}"))?;

    let mut last_err = String::from("no addresses resolved");
    for addr in addrs {
        let start = Instant::now();
        match TcpStream::connect_timeout(&addr, timeout) {
            Ok(_) => return Ok(start.elapsed()),
            Err(e) => last_err = format!("{addr}: {e}"),
        }
    }
    Err(last_err)
}

fn main() -> ExitCode {
    let mut args = env::args().skip(1);
    let mut timeout = Duration::from_millis(DEFAULT_TIMEOUT_MS);
    let mut targets = Vec::new();

    while let Some(arg) = args.next() {
        match arg.as_str() {
            "-h" | "--help" => {
                print_usage();
                return ExitCode::SUCCESS;
            }
            "-t" | "--timeout" => match args.next().and_then(|v| v.parse().ok()) {
                Some(ms) if ms > 0 => timeout = Duration::from_millis(ms),
                _ => {
                    eprintln!("error: --timeout needs a positive number of milliseconds");
                    return usage();
                }
            },
            t if t.rsplit_once(':').is_some_and(|(_, p)| p.parse::<u16>().is_ok()) => {
                targets.push(t.to_string())
            }
            other => {
                eprintln!("error: invalid target '{other}' (expected HOST:PORT)");
                return usage();
            }
        }
    }

    if targets.is_empty() {
        return usage();
    }

    // Check all targets in parallel, then print results in input order.
    let handles: Vec<_> = targets
        .into_iter()
        .map(|t| thread::spawn(move || (check(&t, timeout), t)))
        .collect();

    let mut all_open = true;
    for h in handles {
        let (result, target) = h.join().expect("worker thread panicked");
        match result {
            Ok(took) => println!("OPEN    {target:<30} {} ms", took.as_millis()),
            Err(e) => {
                all_open = false;
                println!("CLOSED  {target:<30} {e}");
            }
        }
    }

    if all_open {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}
