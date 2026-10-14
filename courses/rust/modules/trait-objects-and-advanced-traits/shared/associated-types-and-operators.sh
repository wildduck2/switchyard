# the associated-types-and-operators lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/vec2/src/lib.rs ]; then
  lib /home/learner/lab/crates/vec2
  cat > /home/learner/lab/crates/vec2/src/lib.rs <<'RS'
//! A vector in the plane, with `f64` coordinates.

#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct Vec2 {
    pub x: f64,
    pub y: f64,
}

impl Vec2 {
    pub fn new(x: f64, y: f64) -> Vec2 {
        Vec2 { x, y }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/poly/src/lib.rs ]; then
  lib /home/learner/lab/crates/poly
  cat > /home/learner/lab/crates/poly/src/lib.rs <<'RS'
//! Polynomials with integer coefficients.

use std::ops::Add;

/// A polynomial, as its coefficients from the constant term up: `[1, 0, 3]` is 1 + 3x².
#[derive(Debug, Clone, PartialEq)]
pub struct Poly {
    coeffs: Vec<i64>,
}

impl Poly {
    /// The polynomial with these coefficients, constant term first. Zeros at the end are dropped,
    /// so that equal polynomials are equal values: `Poly::new(vec![1, 2, 0])` is 1 + 2x.
    pub fn new(mut coeffs: Vec<i64>) -> Poly {
        while coeffs.last() == Some(&0) {
            coeffs.pop();
        }
        Poly { coeffs }
    }
}

impl Add for Poly {
    type Output = Poly;

    fn add(self, other: Poly) -> Poly {
        let mut sum = vec![0; self.coeffs.len().max(other.coeffs.len())];
        for (i, c) in self.coeffs.iter().enumerate() {
            sum[i] += c;
        }
        for (i, c) in other.coeffs.iter().enumerate() {
            sum[i] += c;
        }
        Poly::new(sum)
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/container/src/lib.rs ]; then
  lib /home/learner/lab/crates/container
  cat > /home/learner/lab/crates/container/src/lib.rs <<'RS'
//! Collections that start empty and take one item at a time, as in the Reference's `Container`.

/// A collection that starts empty and takes one item at a time.
pub trait Container {
    /// The type of the items it holds.
    type Item;

    /// A container with no items.
    fn empty() -> Self;

    /// Adds one item.
    fn insert(&mut self, item: Self::Item);
}

impl<T> Container for Vec<T> {
    type Item = T;

    fn empty() -> Vec<T> {
        Vec::new()
    }

    fn insert(&mut self, item: T) {
        self.push(item);
    }
}
RS
fi
