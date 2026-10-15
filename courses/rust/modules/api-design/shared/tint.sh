# tint N: makes /home/learner/lab/tint as the module has left it at step N, unless it's already
# there. 1: lesson 1's renames, with the palette's names still to do; 2: the palette's names too
tint() {
  [ -e /home/learner/lab/tint/Cargo.toml ] && return 0
  mkdir -p /home/learner/lab && cd /home/learner/lab && cargo new -q --lib --name tint tint && cd tint || return 1
  mkdir -p examples
  cat > Cargo.toml <<'T'
[package]
name = "tint"
version = "0.1.0"
edition = "2024"

[features]
names = []

[dependencies]

[[example]]
name = "names"
required-features = ["names"]
T
  cat > clippy.toml <<'T'
avoid-breaking-exported-api = false
T
  cat > src/lib.rs <<'RS'
//! Tint: colors as red, green and blue levels, and named palettes of them.

pub mod palette;

pub use palette::Palette;

/// A color, as red, green and blue levels from 0 to 255.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rgb {
    pub r: u8,
    pub g: u8,
    pub b: u8,
}

/// Black: every level 0.
pub const BLACK: Rgb = Rgb { r: 0, g: 0, b: 0 };
/// White: every level 255.
pub const WHITE: Rgb = Rgb {
    r: 255,
    g: 255,
    b: 255,
};

/// Why a string isn't a color.
#[derive(Debug, PartialEq)]
pub enum ParseColorError {
    /// It isn't 7 characters long, `#` and six hex digits; holds its length.
    BadLength(usize),
    /// It has a character that isn't a hex digit.
    BadDigit(char),
}

impl Rgb {
    /// Parses a color written as `#rrggbb`, like `#ff8800`.
    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {
        let digits = s.strip_prefix('#').filter(|d| d.len() == 6);
        let digits = digits.ok_or(ParseColorError::BadLength(s.len()))?;
        if let Some(c) = digits.chars().find(|c| !c.is_ascii_hexdigit()) {
            return Err(ParseColorError::BadDigit(c));
        }
        let level = |i: usize| u8::from_str_radix(&digits[i..i + 2], 16).unwrap();
        Ok(Rgb {
            r: level(0),
            g: level(2),
            b: level(4),
        })
    }

    /// The color written as `#rrggbb`.
    pub fn to_hex(self) -> String {
        format!("#{:02x}{:02x}{:02x}", self.r, self.g, self.b)
    }

    /// How bright the color looks, from 0 to 255: its luma, from ITU-R BT.601's weights.
    pub fn luma(&self) -> u8 {
        let luma = 299 * u32::from(self.r) + 587 * u32::from(self.g) + 114 * u32::from(self.b);
        (luma / 1000) as u8
    }

    /// The grey that looks as bright as the color.
    pub fn to_grey(self) -> Rgb {
        let l = self.luma();
        Rgb { r: l, g: l, b: l }
    }

    /// The color with this CSS name, like `rebeccapurple`.
    #[cfg(feature = "names")]
    pub fn from_name(name: &str) -> Option<Rgb> {
        let hex = match name {
            "black" => "#000000",
            "orange" => "#ffa500",
            "rebeccapurple" => "#663399",
            "teal" => "#008080",
            "white" => "#ffffff",
            _ => return None,
        };
        Rgb::from_hex(hex).ok()
    }
}
RS
  cat > src/palette.rs <<'RS'
//! Palettes: named lists of colors.

use crate::Rgb;

/// A named list of colors.
#[derive(Clone, Debug, PartialEq)]
pub struct Palette {
    name: String,
    colors: Vec<Rgb>,
}

impl Palette {
    /// An empty palette called `name`.
    pub fn new(name: &str) -> Palette {
        Palette {
            name: name.to_string(),
            colors: Vec::new(),
        }
    }

    /// The palette's name.
    pub fn get_name(&self) -> &str {
        &self.name
    }

    /// Adds a color at the end.
    pub fn push(&mut self, color: Rgb) {
        self.colors.push(color);
    }

    /// The color at `index`, if there is one.
    pub fn get(&self, index: usize) -> Option<Rgb> {
        self.colors.get(index).copied()
    }

    /// The colors, in order.
    pub fn colors(&self) -> PaletteIter<'_> {
        PaletteIter(self.colors.iter())
    }

    /// The colors, in order, to change in place.
    pub fn colors_mut(&mut self) -> PaletteIterMut<'_> {
        PaletteIterMut(self.colors.iter_mut())
    }

    /// The colors as a slice, to change in place.
    pub fn slice_mut(&mut self) -> &mut [Rgb] {
        &mut self.colors
    }

    /// The palette's colors, without its name.
    pub fn as_vec(self) -> Vec<Rgb> {
        self.colors
    }
}

/// An iterator over a palette's colors.
pub struct PaletteIter<'a>(std::slice::Iter<'a, Rgb>);

impl<'a> Iterator for PaletteIter<'a> {
    type Item = &'a Rgb;
    fn next(&mut self) -> Option<&'a Rgb> {
        self.0.next()
    }
}

/// An iterator over a palette's colors, to change them in place.
pub struct PaletteIterMut<'a>(std::slice::IterMut<'a, Rgb>);

impl<'a> Iterator for PaletteIterMut<'a> {
    type Item = &'a mut Rgb;
    fn next(&mut self) -> Option<&'a mut Rgb> {
        self.0.next()
    }
}
RS
  cat > examples/show.rs <<'RS'
use tint::{Palette, Rgb};

fn main() {
    let mut warm = Palette::new("warm");
    for hex in ["#ff8800", "#cc3300", "#ffd700"] {
        warm.push(Rgb::from_hex(hex).unwrap());
    }
    for c in warm.colors() {
        println!(
            "{} luma {:3} grey {}",
            c.to_hex(),
            c.luma(),
            c.to_grey().to_hex()
        );
    }
    println!("{:?}", Rgb::from_hex("#ff88"));
    println!("{:?}", Rgb::from_hex("#ff88zz"));
    println!("{} has {} colors", warm.get_name(), warm.colors().count());
    let colors = warm.as_vec();
    println!("the first is {:?}", colors[0]);
}
RS
  cat > examples/names.rs <<'RS'
fn main() {
    println!("{:?}", tint::Rgb::from_name("rebeccapurple"));
}
RS
  [ "$1" -ge 2 ] || return 0
  sed -i 's/fn get_name/fn name/; s/fn colors(/fn iter(/; s/fn colors_mut(/fn iter_mut(/; s/fn slice_mut/fn as_mut_slice/; s/fn as_vec/fn into_vec/; s/PaletteIterMut/IterMut/g; s/PaletteIter/Iter/g' src/palette.rs
  sed -i 's/\.colors()/.iter()/g; s/get_name()/name()/; s/as_vec()/into_vec()/' examples/show.rs
}
