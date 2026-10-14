# the dyn-compatibility lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/layers/src/lib.rs ]; then
  lib /home/learner/lab/crates/layers
  cat > /home/learner/lab/crates/layers/src/lib.rs <<'RS'
//! The layers of a drawing, kept as trait objects.

/// A layer of a drawing: something drawn at a position, that can be moved.
pub trait Layer {
    /// What the layer draws, and where.
    fn describe(&self) -> String;

    /// Moves the layer `dx` across and `dy` down.
    fn shift(&mut self, dx: i32, dy: i32);
}

#[derive(Clone)]
pub struct Dot {
    pub x: i32,
    pub y: i32,
}

impl Layer for Dot {
    fn describe(&self) -> String {
        format!("dot at ({}, {})", self.x, self.y)
    }

    fn shift(&mut self, dx: i32, dy: i32) {
        self.x += dx;
        self.y += dy;
    }
}

#[derive(Clone)]
pub struct Label {
    pub x: i32,
    pub y: i32,
    pub text: String,
}

impl Layer for Label {
    fn describe(&self) -> String {
        format!("{:?} at ({}, {})", self.text, self.x, self.y)
    }

    fn shift(&mut self, dx: i32, dy: i32) {
        self.x += dx;
        self.y += dy;
    }
}

/// A drawing: its layers, the bottom one first.
#[derive(Default)]
pub struct Drawing {
    layers: Vec<Box<dyn Layer>>,
}

impl Drawing {
    pub fn new() -> Drawing {
        Drawing::default()
    }

    /// Adds a layer on top of the others.
    pub fn add(&mut self, layer: impl Layer + 'static) {
        self.layers.push(Box::new(layer));
    }

    /// What each layer draws, the bottom one first.
    pub fn describe(&self) -> Vec<String> {
        self.layers.iter().map(|layer| layer.describe()).collect()
    }

    /// Moves every layer.
    pub fn shift(&mut self, dx: i32, dy: i32) {
        for layer in &mut self.layers {
            layer.shift(dx, dy);
        }
    }

    /// Puts a copy of the top layer on top, moved 1 across and 1 down.
    pub fn duplicate_top(&mut self) {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/plugins/src/lib.rs ]; then
  lib /home/learner/lab/crates/plugins
  cat > /home/learner/lab/crates/plugins/src/lib.rs <<'RS'
//! Text plugins, kept in a registry as trait objects and run one after the other.

use std::fmt;

/// A plugin: it reads a text and writes what it makes of it.
pub trait Plugin {
    /// The plugin's name.
    const NAME: &'static str;

    /// A plugin with its default settings.
    fn new() -> Self;

    /// Writes what the plugin makes of `input` to `out`.
    fn run<W: fmt::Write>(&self, input: &str, out: &mut W) -> fmt::Result;
}

/// Writes the text in capitals.
pub struct Upper;

impl Plugin for Upper {
    const NAME: &'static str = "upper";

    fn new() -> Self {
        Upper
    }

    fn run<W: fmt::Write>(&self, input: &str, out: &mut W) -> fmt::Result {
        write!(out, "{}", input.to_uppercase())
    }
}

/// Writes how many words the text has.
pub struct Words;

impl Plugin for Words {
    const NAME: &'static str = "words";

    fn new() -> Self {
        Words
    }

    fn run<W: fmt::Write>(&self, input: &str, out: &mut W) -> fmt::Result {
        write!(out, "{} words", input.split_whitespace().count())
    }
}

/// The plugins, in the order they were added.
#[derive(Default)]
pub struct Registry {
    plugins: Vec<Box<dyn Plugin>>,
}

impl Registry {
    pub fn new() -> Registry {
        Registry::default()
    }

    /// Adds a plugin after the others.
    pub fn add(&mut self, plugin: impl Plugin + 'static) {
        self.plugins.push(Box::new(plugin));
    }

    /// The plugins' names, in the order they were added.
    pub fn names(&self) -> Vec<&'static str> {
        todo!()
    }

    /// Runs each plugin on `input`, in the order they were added, and returns a line for
    /// each: its name, a colon and a space, and what it wrote.
    pub fn run_all(&self, input: &str) -> Result<String, fmt::Error> {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/chores/src/lib.rs ]; then
  lib /home/learner/lab/crates/chores
  cat > /home/learner/lab/crates/chores/src/lib.rs <<'RS'
//! Chores waiting in a queue as trait objects, each finished once.

use std::collections::VecDeque;

/// A chore: something to do, once.
pub trait Chore {
    /// What the chore is.
    fn title(&self) -> String;

    /// Does the chore, and returns a line that says what was done. The chore is used up.
    fn finish(self) -> String;
}

/// An email to send.
pub struct Email {
    pub to: String,
    pub subject: String,
}

impl Chore for Email {
    fn title(&self) -> String {
        format!("email to {}", self.to)
    }

    fn finish(self) -> String {
        format!("sent {:?} to {}", self.subject, self.to)
    }
}

/// An amount to pay, in cents.
pub struct Payment {
    pub to: String,
    pub cents: u64,
}

impl Chore for Payment {
    fn title(&self) -> String {
        format!("payment to {}", self.to)
    }

    fn finish(self) -> String {
        format!(
            "paid {} {}.{:02}",
            self.to,
            self.cents / 100,
            self.cents % 100
        )
    }
}

/// The chores waiting, the first one in front.
#[derive(Default)]
pub struct Queue {
    chores: VecDeque<Box<dyn Chore>>,
}

impl Queue {
    pub fn new() -> Queue {
        Queue::default()
    }

    /// Adds a chore at the back of the queue.
    pub fn push(&mut self, chore: impl Chore + 'static) {
        self.chores.push_back(Box::new(chore));
    }

    /// The titles of the chores waiting, the front one first.
    pub fn titles(&self) -> Vec<String> {
        self.chores.iter().map(|chore| chore.title()).collect()
    }

    /// Finishes the chore at the front of the queue and returns its line, or `None` when
    /// there are no chores.
    pub fn finish_next(&mut self) -> Option<String> {
        todo!()
    }

    /// Finishes every chore, the front one first, and returns their lines.
    pub fn finish_all(self) -> Vec<String> {
        todo!()
    }
}
RS
fi
