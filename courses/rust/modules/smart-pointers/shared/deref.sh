# the deref lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/sorted/src/lib.rs ]; then
  lib /home/learner/lab/crates/sorted
  cat > /home/learner/lab/crates/sorted/src/lib.rs <<'RS'
//! A vector that keeps its values in order.

/// A `Vec<T>` whose values are always sorted, smallest first.
#[derive(Debug, Clone, PartialEq)]
pub struct SortedVec<T>(Vec<T>);

impl<T: Ord> Default for SortedVec<T> {
    fn default() -> Self {
        Self::new()
    }
}

impl<T: Ord> SortedVec<T> {
    /// An empty vector.
    pub fn new() -> Self {
        SortedVec(Vec::new())
    }

    /// Puts `value` where it belongs, after any values equal to it, and returns its index.
    pub fn insert(&mut self, value: T) -> usize {
        todo!()
    }

    /// Takes out the value at `index` and returns it.
    pub fn remove(&mut self, index: usize) -> T {
        todo!()
    }
}

/// Sorts the values.
impl<T: Ord> From<Vec<T>> for SortedVec<T> {
    fn from(values: Vec<T>) -> Self {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/tracked/src/lib.rs ]; then
  lib /home/learner/lab/crates/tracked
  cat > /home/learner/lab/crates/tracked/src/lib.rs <<'RS'
//! A value that counts how often it is borrowed mutably.

/// A `T` that counts its mutable borrows.
#[derive(Debug)]
pub struct Tracked<T> {
    value: T,
    changes: usize,
}

impl<T> Tracked<T> {
    /// A tracked `value`, with no changes yet.
    pub fn new(value: T) -> Self {
        Tracked { value, changes: 0 }
    }

    /// How many times `this` has been borrowed mutably. It's called as `Tracked::changes(&t)`, so
    /// it can't hide a `changes` method of `T`.
    pub fn changes(this: &Self) -> usize {
        todo!()
    }

    /// The value, unwrapped.
    pub fn into_inner(this: Self) -> T {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/jobs/src/lib.rs ]; then
  lib /home/learner/lab/crates/jobs
  cat > /home/learner/lab/crates/jobs/src/lib.rs <<'RS'
//! Jobs that wait on other jobs.

use std::ops::Deref;

/// A job's name. It reads as a `str`.
#[derive(Debug, Clone, PartialEq)]
pub struct Name(String);

impl Name {
    /// The name `name`.
    pub fn new(name: &str) -> Name {
        Name(name.to_string())
    }
}

impl Deref for Name {
    type Target = str;

    fn deref(&self) -> &str {
        &self.0
    }
}

/// A job, its level, and the job it waits on, if any.
pub struct Job {
    pub name: Name,
    pub level: String,
    pub after: Option<Box<Job>>,
}

/// 3 for a "high" job, 1 for a "low" one, 2 for any other level.
pub fn priority(job: &Job) -> u8 {
    match job.level {
        "high" => 3,
        "low" => 1,
        _ => 2,
    }
}

/// How many jobs the chain from `job` holds, `job` included.
pub fn chain_len(job: &Job) -> usize {
    match job.after {
        Some(next) => 1 + chain_len(next),
        None => 1,
    }
}

/// Whether the job that `job` waits on is called `name`.
pub fn waits_on(job: &Job, name: &str) -> bool {
    match &job.after {
        Some(next) => next.name == name,
        None => false,
    }
}

/// `text` in capitals.
pub fn shout(text: impl AsRef<str>) -> String {
    text.as_ref().to_uppercase()
}

/// The job's name in capitals.
pub fn loud_name(job: &Job) -> String {
    shout(&job.name)
}
RS
fi
