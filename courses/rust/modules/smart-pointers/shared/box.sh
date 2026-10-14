# the box lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/expr/src/lib.rs ]; then
  lib /home/learner/lab/crates/expr
  cat > /home/learner/lab/crates/expr/src/lib.rs <<'RS'
//! Arithmetic on whole numbers as a tree: numbers at the leaves, operations above them.

use std::fmt;

/// An expression: a number, the sum or product of two expressions, or an expression negated.
#[derive(Debug, Clone, PartialEq)]
pub enum Expr {
    Num(i64),
    Add(Expr, Expr),
    Mul(Expr, Expr),
    Neg(Expr),
}

/// The number `n`.
pub fn num(n: i64) -> Expr {
    Expr::Num(n)
}

/// `a + b`.
pub fn add(a: Expr, b: Expr) -> Expr {
    Expr::Add(a, b)
}

/// `a * b`.
pub fn mul(a: Expr, b: Expr) -> Expr {
    Expr::Mul(a, b)
}

/// `-a`.
pub fn neg(a: Expr) -> Expr {
    Expr::Neg(a)
}

impl Expr {
    /// The expression's value.
    pub fn eval(&self) -> i64 {
        todo!()
    }

    /// How many numbers the expression holds.
    pub fn numbers(&self) -> usize {
        todo!()
    }
}

/// Every operation in brackets: `add(num(1), mul(num(2), neg(num(3))))` is `(1 + (2 * -3))`.
impl fmt::Display for Expr {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/stack/src/lib.rs ]; then
  lib /home/learner/lab/crates/stack
  cat > /home/learner/lab/crates/stack/src/lib.rs <<'RS'
//! A stack as a linked list: each node owns the one below it.

/// One value on the stack, and the rest of the stack below it.
struct Node<T> {
    value: T,
    below: Option<Box<Node<T>>>,
}

/// A last-in, first-out stack.
pub struct Stack<T> {
    top: Option<Box<Node<T>>>,
    len: usize,
}

impl<T> Default for Stack<T> {
    fn default() -> Self {
        Self::new()
    }
}

impl<T> Stack<T> {
    /// An empty stack.
    pub fn new() -> Self {
        Stack { top: None, len: 0 }
    }

    /// How many values the stack holds.
    pub fn len(&self) -> usize {
        self.len
    }

    /// Whether the stack is empty.
    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    /// Puts `value` on top.
    pub fn push(&mut self, value: T) {
        todo!()
    }

    /// Takes the top value off, or returns `None` if the stack is empty.
    pub fn pop(&mut self) -> Option<T> {
        todo!()
    }

    /// The top value, left where it is.
    pub fn peek(&self) -> Option<&T> {
        todo!()
    }

    /// The top value, to change in place.
    pub fn peek_mut(&mut self) -> Option<&mut T> {
        todo!()
    }

    /// Turns the stack upside down, moving its nodes rather than making new ones.
    pub fn reverse(&mut self) {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/tree/src/lib.rs ]; then
  lib /home/learner/lab/crates/tree
  cat > /home/learner/lab/crates/tree/src/lib.rs <<'RS'
//! A set of numbers kept as a binary search tree.

/// A number, with the smaller numbers below it on the left and the larger ones on the right.
#[derive(Debug)]
struct Node {
    value: i32,
    left: Option<Box<Node>>,
    right: Option<Box<Node>>,
}

/// A set of `i32`s, kept as a binary search tree.
#[derive(Debug, Default)]
pub struct Tree {
    root: Option<Box<Node>>,
}

impl Tree {
    /// An empty tree.
    pub fn new() -> Self {
        Self::default()
    }

    /// Adds `value`, or returns `false` if it is there already.
    pub fn insert(&mut self, value: i32) -> bool {
        todo!()
    }

    /// Whether `value` is in the tree.
    pub fn contains(&self, value: i32) -> bool {
        todo!()
    }

    /// The values, smallest first.
    pub fn values(&self) -> Vec<i32> {
        todo!()
    }

    /// The number of nodes on the longest path down from the root: 0 for an empty tree.
    pub fn height(&self) -> usize {
        todo!()
    }
}
RS
fi
