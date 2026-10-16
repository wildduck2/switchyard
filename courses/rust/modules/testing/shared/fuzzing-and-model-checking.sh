# the fuzzing-and-model-checking lesson's packages, each in /home/learner/lab/crates, made only
# when missing, so a second run leaves an answer alone. The code each one starts with is written to
# /var/cache/sy-grade first, where the checks read it to plant the bug again
@include lib.sh

o=/var/cache/sy-grade/testing-header
mkdir -p $o
cat > $o/orig-lib.rs <<'RS'
//! A header line reader: a name, a colon and a space, the value, and a carriage return and a line
//! feed at the end.

/// The name and the value in `line`, or `None` if `line` isn't a header line.
pub fn header(line: &[u8]) -> Option<(&[u8], &[u8])> {
    let colon = line.iter().position(|&b| b == b':')?;
    let end = line.len() - 2;
    if &line[end..] != b"\r\n" {
        return None;
    }
    Some((&line[..colon], &line[colon + 2..end]))
}
RS
cat > $o/orig-fuzz.rs <<'RS'
//! A fuzz harness for `header`: it mutates bytes, watches for a panic, and shrinks the input that
//! found one. Leave it as it is; the check runs its own copy.

use header::header;
use std::panic::{self, AssertUnwindSafe};

/// A pseudo-random generator with a seed, so every run makes the same inputs.
struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
}

/// `seed` with one byte changed, removed or added.
fn mutate(rng: &mut Rng, seed: &[u8]) -> Vec<u8> {
    let mut out = seed.to_vec();
    match rng.below(3) {
        0 if !out.is_empty() => {
            let i = rng.below(out.len());
            out[i] = rng.below(256) as u8;
        }
        1 if !out.is_empty() => {
            let i = rng.below(out.len());
            out.remove(i);
        }
        _ => {
            let i = rng.below(out.len() + 1);
            out.insert(i, rng.below(256) as u8);
        }
    }
    out
}

/// Whether `input` makes `header` panic.
fn panics(input: &[u8]) -> bool {
    panic::catch_unwind(AssertUnwindSafe(|| header(input))).is_err()
}

/// The smallest input this can reach from `input` that still panics: whole prefixes first, then
/// one byte at a time.
fn shrink(input: &[u8]) -> Vec<u8> {
    let mut best = input.to_vec();
    for cut in 1..best.len() {
        if panics(&best[cut..]) {
            best = best[cut..].to_vec();
            break;
        }
    }
    let mut i = 0;
    while i < best.len() {
        let mut shorter = best.clone();
        shorter.remove(i);
        if panics(&shorter) {
            best = shorter;
        } else {
            i += 1;
        }
    }
    best
}

fn main() {
    panic::set_hook(Box::new(|_| {}));
    let mut rng = Rng(20261016);
    let mut corpus: Vec<Vec<u8>> = vec![b"Host: a\r\n".to_vec()];
    for case in 1..=100_000u32 {
        let seed = &corpus[rng.below(corpus.len())];
        let input = mutate(&mut rng, seed);
        if panics(&input) {
            let small = shrink(&input);
            let _ = panic::take_hook();
            println!("case {case} panicked: {input:?}");
            println!("shrunk to: {small:?}");
            return;
        }
        if input.len() < 32 {
            corpus.push(input);
        }
    }
    let _ = panic::take_hook();
    println!("100000 cases, no panic");
}
RS

if [ ! -e /home/learner/lab/crates/header/Cargo.toml ]; then
  lib /home/learner/lab/crates/header
  cd /home/learner/lab/crates/header
  mkdir -p tests src/bin
  cp $o/orig-lib.rs src/lib.rs
  cp $o/orig-fuzz.rs src/bin/fuzz.rs
  cat > tests/header.rs <<'RS'
use header::header;

#[test]
fn a_name_and_a_value() {
    assert_eq!(
        header(b"Host: example\r\n"),
        Some((&b"Host"[..], &b"example"[..]))
    );
}

#[test]
fn no_colon() {
    assert_eq!(header(b"Host example\r\n"), None);
}

#[test]
fn no_carriage_return() {
    assert_eq!(header(b"Host: example\n"), None);
}
RS
fi

h=/var/cache/sy-grade/testing-highwater
mkdir -p $h
cat > $h/orig-lib.rs <<'RS'
//! A high-water mark: the highest value any thread has offered so far.

mod sync;

use crate::sync::AtomicUsize;
use std::sync::atomic::Ordering::SeqCst;

/// The highest value offered so far.
pub struct HighWater {
    n: AtomicUsize,
}

impl Default for HighWater {
    fn default() -> Self {
        Self::new()
    }
}

impl HighWater {
    /// A mark of 0.
    pub fn new() -> Self {
        Self {
            n: AtomicUsize::new(0),
        }
    }

    /// Offers `v`: the mark becomes `v` if `v` is higher than the mark.
    pub fn offer(&self, v: usize) {
        let n = self.n.load(SeqCst);
        if v > n {
            self.n.store(v, SeqCst);
        }
    }

    /// The mark now.
    pub fn get(&self) -> usize {
        self.n.load(SeqCst)
    }
}
RS

if [ ! -e /home/learner/lab/crates/highwater/Cargo.toml ]; then
  lib /home/learner/lab/crates/highwater
  cd /home/learner/lab/crates/highwater
  mkdir -p tests
  cat >> Cargo.toml <<'TOML'

[target.'cfg(loom)'.dependencies]
loom = "0.7.2"

[lints.rust]
unexpected_cfgs = { level = "warn", check-cfg = ['cfg(loom)'] }
TOML
  cp $h/orig-lib.rs src/lib.rs
  cat > src/sync.rs <<'RS'
//! The concurrency types the library uses: loom's under `--cfg loom`, the standard library's
//! otherwise.

#[cfg(loom)]
pub(crate) use loom::sync::atomic::AtomicUsize;

#[cfg(not(loom))]
pub(crate) use std::sync::atomic::AtomicUsize;
RS
  cat > tests/threads.rs <<'RS'
use highwater::HighWater;
use std::sync::Arc;
use std::thread;

/// Two threads offer 1 and 2, a thousand times over. The mark must end at 2 every time.
#[test]
fn the_higher_offer_wins() {
    for _ in 0..1000 {
        let h = Arc::new(HighWater::new());
        let a = {
            let h = h.clone();
            thread::spawn(move || h.offer(1))
        };
        let b = {
            let h = h.clone();
            thread::spawn(move || h.offer(2))
        };
        a.join().unwrap();
        b.join().unwrap();
        assert_eq!(h.get(), 2, "the higher offer was lost");
    }
}
RS
fi
