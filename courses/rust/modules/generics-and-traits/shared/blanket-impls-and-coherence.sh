# the blanket-impls-and-coherence lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/labels/src/lib.rs ]; then
  lib /home/learner/lab/crates/labels
  cat > /home/learner/lab/crates/labels/src/lib.rs <<'RS'
/// A value written in square brackets, for a log line: `[42]`, `[disk full]`.
pub trait Tag {
    fn tag(&self) -> String;
}

impl Tag for i32 {
    fn tag(&self) -> String {
        format!("[{self}]")
    }
}

impl Tag for f64 {
    fn tag(&self) -> String {
        format!("[{self}]")
    }
}

impl Tag for &str {
    fn tag(&self) -> String {
        format!("[{self}]")
    }
}

/// A log line: the level, then each value's tag, separated by spaces.
pub fn line<T: Tag>(level: &str, values: &[T]) -> String {
    let mut line = String::from(level);
    for value in values {
        line.push(' ');
        line.push_str(&value.tag());
    }
    line
}
RS
fi
if [ ! -e /home/learner/lab/crates/playlist/src/lib.rs ]; then
  lib /home/learner/lab/crates/playlist
  cat > /home/learner/lab/crates/playlist/src/lib.rs <<'RS'
use std::fmt;

/// A song, which displays as its title and its length: `Intro (1:05)`.
pub struct Song {
    pub title: String,
    pub seconds: u32,
}

impl fmt::Display for Song {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(
            f,
            "{} ({}:{:02})",
            self.title,
            self.seconds / 60,
            self.seconds % 60
        )
    }
}

/// A playlist displays one song per line, numbered from 1.
impl fmt::Display for Vec<Song> {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        for (i, song) in self.iter().enumerate() {
            writeln!(f, "{}. {song}", i + 1)?;
        }
        Ok(())
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/sizes/src/lib.rs ]; then
  lib /home/learner/lab/crates/sizes
  cat > /home/learner/lab/crates/sizes/src/lib.rs <<'RS'
use std::fmt::Display;

/// How many bytes a value takes up when it's written out.
pub trait Size {
    fn size(&self) -> usize;
}

/// Anything that can be printed: the length of what it prints, in bytes.
impl<T: Display> Size for T {
    fn size(&self) -> usize {
        self.to_string().len()
    }
}

/// Raw bytes: one each.
impl Size for Vec<u8> {
    fn size(&self) -> usize {
        self.len()
    }
}
RS
fi
