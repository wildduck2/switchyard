# the disambiguation-and-supertraits lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/shelter/src/lib.rs ]; then
  lib /home/learner/lab/crates/shelter
  cat > /home/learner/lab/crates/shelter/src/lib.rs <<'RS'
//! An animal shelter's names for its animals, and a robot dog that is an animal and a robot.

/// What every animal has.
pub trait Animal {
    /// What a young one of this kind is called.
    fn baby_name() -> String;

    /// The sound it makes.
    fn sound(&self) -> String;
}

/// What every robot has.
pub trait Robot {
    /// The sound it makes.
    fn sound(&self) -> String;
}

pub struct Dog;

impl Dog {
    /// The shelter calls every puppy Spot.
    pub fn baby_name() -> String {
        String::from("Spot")
    }
}

impl Animal for Dog {
    fn baby_name() -> String {
        String::from("puppy")
    }

    fn sound(&self) -> String {
        String::from("woof")
    }
}

pub struct Cat;

impl Animal for Cat {
    fn baby_name() -> String {
        String::from("kitten")
    }

    fn sound(&self) -> String {
        String::from("meow")
    }
}

pub struct RoboDog;

impl Animal for RoboDog {
    fn baby_name() -> String {
        String::from("pup")
    }

    fn sound(&self) -> String {
        String::from("woof")
    }
}

impl Robot for RoboDog {
    fn sound(&self) -> String {
        String::from("beep")
    }
}

/// What a young `A` is called, by its `Animal` impl.
pub fn baby_name_of<A: Animal>() -> String {
    todo!()
}

/// The `Animal` baby names of a dog and of a cat, in that order.
pub fn baby_names() -> Vec<String> {
    todo!()
}

/// A robot dog's two sounds, the animal's, then the robot's, with ", " between them.
pub fn both_sounds(dog: &RoboDog) -> String {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/outline/src/lib.rs ]; then
  lib /home/learner/lab/crates/outline
  cat > /home/learner/lab/crates/outline/src/lib.rs <<'RS'
//! Values framed in a box of stars.

use std::fmt;

/// Types that can frame themselves in stars.
pub trait OutlinePrint {}

pub struct Point {
    pub x: i32,
    pub y: i32,
}

impl fmt::Display for Point {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "({}, {})", self.x, self.y)
    }
}

impl OutlinePrint for Point {}

pub struct Label(pub String);

impl fmt::Display for Label {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}", self.0)
    }
}

impl OutlinePrint for Label {}

/// The items' frames, in order, each followed by a newline.
pub fn outline_all(items: &[&dyn OutlinePrint]) -> String {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/crates/wordlist/src/lib.rs ]; then
  lib /home/learner/lab/crates/wordlist
  cat > /home/learner/lab/crates/wordlist/src/lib.rs <<'RS'
//! A list of distinct words, in the order they were first seen.

/// Distinct words, in the order they were first added. The field is private, so the only ways
/// to add a word are the ones here, which skip a word already in the list.
#[derive(Default)]
pub struct Words(Vec<String>);

impl Words {
    /// Adds `word` at the end, unless it's in the list already.
    pub fn add(&mut self, word: &str) {
        todo!()
    }
}
RS
fi
