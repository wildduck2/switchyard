# the trait-objects lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/shapes/src/lib.rs ]; then
  lib /home/learner/lab/crates/shapes
  cat > /home/learner/lab/crates/shapes/src/lib.rs <<'RS'
//! Shapes of different types, in one list of trait objects.

use std::f64::consts::PI;

/// A shape with a name and an area.
pub trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
}

pub struct Circle {
    pub radius: f64,
}

impl Shape for Circle {
    fn name(&self) -> String {
        String::from("circle")
    }

    fn area(&self) -> f64 {
        PI * self.radius * self.radius
    }
}

pub struct Rect {
    pub width: f64,
    pub height: f64,
}

impl Shape for Rect {
    fn name(&self) -> String {
        String::from("rect")
    }

    fn area(&self) -> f64 {
        self.width * self.height
    }
}

pub struct Square {
    pub side: f64,
}

/// The sum of the shapes' areas.
pub fn total_area(shapes: &[Box<dyn Shape>]) -> f64 {
    todo!()
}

/// The shape with the largest area, or `None` when there are none.
pub fn largest(shapes: &[Box<dyn Shape>]) -> Option<&dyn Shape> {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/filters/src/lib.rs ]; then
  lib /home/learner/lab/crates/filters
  cat > /home/learner/lab/crates/filters/src/lib.rs <<'RS'
//! A pipeline of text filters, each a trait object.

/// Something that turns a text into another.
pub trait Filter {
    fn apply(&self, text: &str) -> String;
}

/// Removes the whitespace at both ends.
pub struct Trim;

/// Replaces every `from` with `to`.
pub struct Replace {
    pub from: String,
    pub to: String,
}

/// Filters, run one after the other in the order they were added.
#[derive(Default)]
pub struct Pipeline {
    filters: Vec<Box<dyn Filter>>,
}

impl Pipeline {
    /// A pipeline with no filters.
    pub fn new() -> Pipeline {
        Pipeline::default()
    }

    /// Adds `filter` at the end, and returns the pipeline.
    pub fn then(self, filter: impl Filter) -> Pipeline {
        todo!()
    }

    /// Passes `text` through each filter, and returns what comes out of the last.
    pub fn run(&self, text: &str) -> String {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/tee/src/lib.rs ]; then
  lib /home/learner/lab/crates/tee
  cat > /home/learner/lab/crates/tee/src/lib.rs <<'RS'
//! A writer that copies what is written to it to several others.

use std::fmt;

/// Writes everything written to it to each of its sinks.
#[derive(Default)]
pub struct Tee {
    sinks: Vec<Box<dyn fmt::Write>>,
}

impl Tee {
    /// A tee with no sinks.
    pub fn new() -> Tee {
        Tee::default()
    }

    /// Adds a sink, after the others.
    pub fn add(&mut self, sink: Box<dyn fmt::Write>) {
        self.sinks.push(sink);
    }

    /// How many sinks there are.
    pub fn sinks(&self) -> usize {
        self.sinks.len()
    }
}

impl fmt::Write for Tee {
    fn write_str(&mut self, s: &str) -> fmt::Result {
        todo!()
    }
}
RS
fi
