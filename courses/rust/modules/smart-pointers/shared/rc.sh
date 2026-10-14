# the rc lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/interner/src/lib.rs ]; then
  lib /home/learner/lab/crates/interner
  cat > /home/learner/lab/crates/interner/src/lib.rs <<'RS'
//! Hands out shared strings: every copy of the same text is one allocation.

use std::collections::HashSet;
use std::rc::Rc;

/// The strings handed out so far, one allocation each.
#[derive(Debug, Default)]
pub struct Interner {
    strings: HashSet<Rc<str>>,
}

impl Interner {
    /// An interner with no strings yet.
    pub fn new() -> Interner {
        Interner::default()
    }

    /// The shared copy of `text`: the one handed out before, if there is one, or a new one,
    /// which the interner keeps.
    pub fn intern(&mut self, text: &str) -> Rc<str> {
        todo!("return the copy of {text:?} the interner holds, or make one and keep it")
    }

    /// How many different strings the interner holds.
    pub fn len(&self) -> usize {
        self.strings.len()
    }

    /// Whether the interner holds no strings.
    pub fn is_empty(&self) -> bool {
        self.strings.is_empty()
    }

    /// How many `Rc`s outside the interner hold `text`'s copy, or `None` if the interner has no
    /// copy of `text`.
    pub fn users(&self, text: &str) -> Option<usize> {
        todo!("the strong count of {text:?}'s copy, less the interner's own")
    }

    /// Drops every string that no one outside the interner holds, and returns how many it
    /// dropped.
    pub fn purge(&mut self) -> usize {
        todo!("keep the strings someone else still holds")
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/snapshots/src/lib.rs ]; then
  lib /home/learner/lab/crates/snapshots
  cat > /home/learner/lab/crates/snapshots/src/lib.rs <<'RS'
//! A text document whose snapshots share its lines until one side changes them.

use std::rc::Rc;

/// Lines of text. Snapshots of a document share its lines.
#[derive(Debug, Default)]
pub struct Document {
    lines: Rc<Vec<String>>,
}

impl Document {
    /// An empty document.
    pub fn new() -> Document {
        Document::default()
    }

    /// The document's lines.
    pub fn lines(&self) -> &[String] {
        &self.lines
    }

    /// The document as it is now. Changes to either side later leave the other as it was.
    pub fn snapshot(&self) -> Document {
        Document {
            lines: Rc::new(self.lines.to_vec()),
        }
    }

    /// Whether this document and `other` share their lines: one was made from the other, and
    /// neither has changed since.
    pub fn shares_with(&self, other: &Document) -> bool {
        todo!("is {:p} the same as {:p}?", self.lines, other.lines)
    }

    /// Adds `line` at the end.
    pub fn push(&mut self, line: &str) {
        let lines = Rc::get_mut(&mut self.lines).expect("the lines are shared");
        lines.push(line.to_string());
    }

    /// Replaces line `index` with `line`.
    ///
    /// Panics if there is no line `index`.
    pub fn set(&mut self, index: usize, line: &str) {
        let lines = Rc::get_mut(&mut self.lines).expect("the lines are shared");
        lines[index] = line.to_string();
    }

    /// Removes line `index` and returns it.
    ///
    /// Panics if there is no line `index`.
    pub fn remove(&mut self, index: usize) -> String {
        let lines = Rc::get_mut(&mut self.lines).expect("the lines are shared");
        lines.remove(index)
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/persistent/src/lib.rs ]; then
  lib /home/learner/lab/crates/persistent
  cat > /home/learner/lab/crates/persistent/src/lib.rs <<'RS'
//! An immutable list whose versions share their nodes.

use std::rc::Rc;

/// A list that never changes. `prepend` and `tail` make new lists, which share the nodes they
/// have in common with this one.
pub struct List<T> {
    head: Link<T>,
}

type Link<T> = Option<Rc<Node<T>>>;

struct Node<T> {
    value: T,
    next: Link<T>,
}

impl<T> List<T> {
    /// An empty list.
    pub fn new() -> List<T> {
        List { head: None }
    }

    /// A list of `value` followed by this list's values, sharing this list's nodes.
    pub fn prepend(&self, value: T) -> List<T> {
        let _ = value;
        todo!("a new node in front of this list's first node")
    }

    /// This list without its first value, sharing the rest of its nodes. The tail of an empty
    /// list is empty.
    pub fn tail(&self) -> List<T> {
        todo!("a list that starts at this list's second node")
    }

    /// The first value, if the list has one.
    pub fn head(&self) -> Option<&T> {
        self.head.as_ref().map(|node| &node.value)
    }

    /// The values, first to last.
    pub fn iter(&self) -> Iter<'_, T> {
        Iter {
            next: self.head.as_deref(),
        }
    }
}

impl<T> Default for List<T> {
    fn default() -> Self {
        List::new()
    }
}

/// The values of a `List`, first to last.
pub struct Iter<'a, T> {
    next: Option<&'a Node<T>>,
}

impl<'a, T> Iterator for Iter<'a, T> {
    type Item = &'a T;

    fn next(&mut self) -> Option<&'a T> {
        self.next.map(|node| {
            self.next = node.next.as_deref();
            &node.value
        })
    }
}
RS
fi
