# tint N: makes /home/learner/lab/tint as the module has left it at step N, unless it's already
# there. 1: lesson 1's renames, with the palette's names still to do; 2: the palette's names too;
# 3: lesson 2's traits, conversions, errors, serde and writer, with the palette's traits to do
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
  [ "$1" -ge 3 ] || return 0
  python3 - <<'PY'
def patch(path, old, new):
    t = open(path).read()
    assert t.count(old) == 1, path + ": " + old
    open(path, "w").write(t.replace(old, new))

patch("Cargo.toml", "names = []\n", 'names = []\nserde = ["dep:serde"]\n')
patch("Cargo.toml", "[dependencies]\n", '[dependencies]\nserde = { version = "1.0.229", features = ["derive"], optional = true }\n')
patch("src/lib.rs", "pub use palette::Palette;\n", "pub use palette::Palette;\n\nuse std::fmt;\nuse std::str::FromStr;\n")
patch("src/lib.rs", "#[derive(Clone, Copy, Debug, PartialEq)]\n", '#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord)]\n#[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]\n')
patch("src/lib.rs", '        format!("#{:02x}{:02x}{:02x}", self.r, self.g, self.b)\n', "        self.to_string()\n")
patch("src/palette.rs", "use crate::Rgb;\n", "use std::io::{self, Write};\n\nuse crate::Rgb;\n")
patch("src/palette.rs", "    /// The palette's colors, without its name.\n", '    /// Writes the palette as text: its name, then each color as `#rrggbb`, one per line.\n    ///\n    /// `writer` is taken by value. To use a writer again afterwards, pass `&mut writer`: a\n    /// mutable reference to a writer is a writer too.\n    pub fn write_to<W: Write>(&self, mut writer: W) -> io::Result<()> {\n        writeln!(writer, "{}", self.name)?;\n        for c in &self.colors {\n            writeln!(writer, "{c}")?;\n        }\n        Ok(())\n    }\n\n' + "    /// The palette's colors, without its name.\n")
PY
  cat >> Cargo.toml <<'T'

[dev-dependencies]
serde_json = "1.0.152"

[[example]]
name = "json"
required-features = ["serde"]
T
  cat >> src/lib.rs <<'RS'

impl fmt::Display for Rgb {
    /// Writes the color as `#rrggbb`.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "#{:02x}{:02x}{:02x}", self.r, self.g, self.b)
    }
}

impl FromStr for Rgb {
    type Err = ParseColorError;

    /// Parses `#rrggbb`, as [`Rgb::from_hex`] does.
    fn from_str(s: &str) -> Result<Rgb, ParseColorError> {
        Rgb::from_hex(s)
    }
}

impl From<[u8; 3]> for Rgb {
    /// The color with these red, green and blue levels.
    fn from([r, g, b]: [u8; 3]) -> Rgb {
        Rgb { r, g, b }
    }
}

impl From<Rgb> for [u8; 3] {
    /// The color's red, green and blue levels.
    fn from(c: Rgb) -> [u8; 3] {
        [c.r, c.g, c.b]
    }
}

impl From<Rgb> for u32 {
    /// The color's levels packed into one number, `0xRRGGBB`.
    fn from(c: Rgb) -> u32 {
        (u32::from(c.r) << 16) | (u32::from(c.g) << 8) | u32::from(c.b)
    }
}

impl fmt::Display for ParseColorError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ParseColorError::BadLength(n) => {
                write!(f, "expected 7 characters like #ff8800, found {n}")
            }
            ParseColorError::BadDigit(c) => write!(f, "{c:?} is not a hex digit"),
        }
    }
}

impl std::error::Error for ParseColorError {}

#[cfg(test)]
mod tests {
    use super::*;

    fn assert_send_sync<T: Send + Sync>() {}

    #[test]
    fn types_are_send_and_sync() {
        assert_send_sync::<Rgb>();
        assert_send_sync::<Palette>();
        assert_send_sync::<ParseColorError>();
    }
}
RS
  cat > examples/count.rs <<'RS'
use std::collections::HashSet;

use tint::Rgb;

fn main() {
    let pixels = ["#ff8800", "#000000", "#ff8800", "#ffffff", "#000000"];
    let mut colors: Vec<Rgb> = pixels
        .iter()
        .map(|hex| Rgb::from_hex(hex).unwrap())
        .collect();
    let distinct: HashSet<Rgb> = colors.iter().copied().collect();
    println!("{} pixels, {} colors", colors.len(), distinct.len());
    colors.sort();
    colors.dedup();
    println!("sorted: {colors:?}");
    println!("default: {:?}", Rgb::default());
}
RS
  cat > examples/convert.rs <<'RS'
use tint::Rgb;

fn main() {
    let orange: Rgb = "#ff8800".parse().unwrap();
    println!("{orange} {}", orange.to_hex());
    let purple = Rgb::from([102, 51, 153]);
    let levels: [u8; 3] = purple.into();
    let packed = u32::from(purple);
    println!("{purple} {levels:?} {packed:#08x}");
    let teal: Rgb = [0, 128, 128].into();
    println!("{teal}");
}
RS
  cat > examples/errors.rs <<'RS'
use std::error::Error;
use std::io;

use tint::Rgb;

/// The colors in `text`, one `#rrggbb` per line.
fn colors(text: &str) -> Result<Vec<Rgb>, Box<dyn Error>> {
    let mut colors = Vec::new();
    for line in text.lines() {
        colors.push(line.parse()?);
    }
    Ok(colors)
}

fn main() {
    for text in ["#663399\n#008080", "#663399\n#6633", "#66339g"] {
        match colors(text) {
            Ok(colors) => println!("{} colors", colors.len()),
            Err(e) => println!("error: {e}"),
        }
    }
    let e = io::Error::new(
        io::ErrorKind::InvalidData,
        "#6633".parse::<Rgb>().unwrap_err(),
    );
    println!("as an io::Error: {e}");
}
RS
  cat > examples/json.rs <<'RS'
use tint::Rgb;

fn main() {
    let orange: Rgb = "#ff8800".parse().unwrap();
    let json = serde_json::to_string(&orange).unwrap();
    println!("{json}");
    let back: Rgb = serde_json::from_str(&json).unwrap();
    println!("{back}");
}
RS
  cat > examples/write.rs <<'RS'
use std::io::{self, Write};

use tint::{Palette, Rgb};

fn main() -> io::Result<()> {
    let mut warm = Palette::new("warm");
    warm.push(Rgb::from([255, 136, 0]));
    warm.push(Rgb::from([204, 51, 0]));
    let mut out = io::stdout().lock();
    warm.write_to(&mut out)?;
    writeln!(out, "--")?;
    let mut bytes = Vec::new();
    warm.write_to(&mut bytes)?;
    writeln!(out, "{} bytes", bytes.len())
}
RS
}
