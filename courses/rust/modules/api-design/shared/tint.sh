# tint N: makes /home/learner/lab/tint as the module has left it at step N, unless it's already
# there. 1: lesson 1's renames, with the palette's names still to do; 2: the palette's names too;
# 3: lesson 2's traits, conversions, errors, serde and writer, with the palette's traits to do;
# 4: the palette's traits too; 5: lesson 3's constructor, average, mix and gradient builder, with
# the palette's slices, search and split to do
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
  [ "$1" -ge 4 ] || return 0
  cat >> src/palette.rs <<'RS'

impl FromIterator<Rgb> for Palette {
    /// A palette of the colors, in order, with an empty name.
    fn from_iter<I: IntoIterator<Item = Rgb>>(iter: I) -> Palette {
        Palette {
            name: String::new(),
            colors: iter.into_iter().collect(),
        }
    }
}

impl Extend<Rgb> for Palette {
    /// Adds the colors at the end, in order.
    fn extend<I: IntoIterator<Item = Rgb>>(&mut self, iter: I) {
        self.colors.extend(iter);
    }
}

/// An iterator that moves the colors out of a palette.
pub struct IntoIter(std::vec::IntoIter<Rgb>);

impl Iterator for IntoIter {
    type Item = Rgb;
    fn next(&mut self) -> Option<Rgb> {
        self.0.next()
    }
}

impl IntoIterator for Palette {
    type Item = Rgb;
    type IntoIter = IntoIter;
    fn into_iter(self) -> IntoIter {
        IntoIter(self.colors.into_iter())
    }
}

impl<'a> IntoIterator for &'a Palette {
    type Item = &'a Rgb;
    type IntoIter = Iter<'a>;
    fn into_iter(self) -> Iter<'a> {
        self.iter()
    }
}

impl<'a> IntoIterator for &'a mut Palette {
    type Item = &'a mut Rgb;
    type IntoIter = IterMut<'a>;
    fn into_iter(self) -> IterMut<'a> {
        self.iter_mut()
    }
}
RS
  sed -i 's/^#\[derive(Clone, Debug, PartialEq)\]$/#[derive(Clone, Debug, Default, PartialEq, Eq, Hash)]/' src/palette.rs
  sed -i '/^pub struct Palette/i #[cfg_attr(feature = "serde", derive(serde::Serialize, serde::Deserialize))]' src/palette.rs
  [ "$1" -ge 5 ] || return 0
  python3 - <<'PY'
def patch(path, old, new):
    t = open(path).read()
    assert t.count(old) == 1, path + ": " + old
    open(path, "w").write(t.replace(old, new))

patch("src/palette.rs", "    pub fn new(name: &str) -> Palette {\n", "    pub fn new(name: impl Into<String>) -> Palette {\n")
patch("src/palette.rs", "            name: name.to_string(),\n", "            name: name.into(),\n")
patch("src/lib.rs", "pub mod palette;\n\npub use palette::Palette;\n", "pub mod gradient;\npub mod palette;\n\npub use gradient::Gradient;\npub use palette::Palette;\n")
patch("src/lib.rs", "use std::fmt;\n", "use std::borrow::Borrow;\nuse std::fmt;\n")
patch("src/lib.rs", "impl fmt::Display for Rgb {\n", '/// The average of the colors: each level the mean of theirs, rounded down. `None` if there are\n/// none.\npub fn average<I>(colors: I) -> Option<Rgb>\nwhere\n    I: IntoIterator,\n    I::Item: Borrow<Rgb>,\n{\n    let (mut r, mut g, mut b, mut n) = (0u64, 0u64, 0u64, 0u64);\n    for c in colors {\n        let c = c.borrow();\n        r += u64::from(c.r);\n        g += u64::from(c.g);\n        b += u64::from(c.b);\n        n += 1;\n    }\n    if n == 0 {\n        return None;\n    }\n    Some(Rgb {\n        r: (r / n) as u8,\n        g: (g / n) as u8,\n        b: (b / n) as u8,\n    })\n}\n\n' + "impl fmt::Display for Rgb {\n")
patch("src/lib.rs", "    /// The color with this CSS name", '    /// The color halfway between this one and `other`: each level the mean of the two, rounded\n    /// down.\n    pub fn mix(self, other: Rgb) -> Rgb {\n        let mid = |a: u8, b: u8| ((u16::from(a) + u16::from(b)) / 2) as u8;\n        Rgb {\n            r: mid(self.r, other.r),\n            g: mid(self.g, other.g),\n            b: mid(self.b, other.b),\n        }\n    }\n\n' + "    /// The color with this CSS name")
PY
  cat > src/gradient.rs <<'RS'
//! Gradients: palettes that step evenly from one color to another.

use crate::{Palette, Rgb};

/// A gradient from one color to another, set up a step at a time and then made into a [`Palette`]
/// with [`Gradient::palette`].
#[derive(Clone, Debug)]
pub struct Gradient {
    from: Rgb,
    to: Rgb,
    steps: usize,
    name: String,
}

impl Gradient {
    /// A gradient from `from` to `to`, of 5 colors, called `gradient`.
    pub fn new(from: Rgb, to: Rgb) -> Gradient {
        Gradient {
            from,
            to,
            steps: 5,
            name: "gradient".to_string(),
        }
    }

    /// Sets how many colors the palette has, both ends included.
    pub fn steps(&mut self, steps: usize) -> &mut Gradient {
        self.steps = steps;
        self
    }

    /// Sets the palette's name.
    pub fn name(&mut self, name: impl Into<String>) -> &mut Gradient {
        self.name = name.into();
        self
    }

    /// The palette: `steps` colors from `from` to `to`, evenly spaced, each level rounded down.
    pub fn palette(&self) -> Palette {
        let last = self.steps.saturating_sub(1).max(1) as i32;
        let level =
            |a: u8, b: u8, i: i32| (i32::from(a) + (i32::from(b) - i32::from(a)) * i / last) as u8;
        let mut palette = Palette::new(self.name.clone());
        for i in 0..self.steps as i32 {
            palette.push(Rgb {
                r: level(self.from.r, self.to.r, i),
                g: level(self.from.g, self.to.g, i),
                b: level(self.from.b, self.to.b, i),
            });
        }
        palette
    }
}
RS
  cat > examples/owned.rs <<'RS'
use tint::Palette;

fn main() {
    let name = String::from("sunset");
    let buffer = name.as_ptr();
    let p = Palette::new(&name);
    println!("borrowed: same buffer: {}", p.name().as_ptr() == buffer);

    let name = String::from("sunrise");
    let buffer = name.as_ptr();
    let p = Palette::new(name);
    println!("moved: same buffer: {}", p.name().as_ptr() == buffer);

    let p = Palette::new("warm");
    println!("{}", p.name());
}
RS
  cat > examples/average.rs <<'RS'
use tint::{BLACK, Palette, Rgb, WHITE, average};

fn show(c: Option<Rgb>) -> String {
    c.map_or("none".to_string(), |c| c.to_string())
}

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    let colors: Vec<Rgb> = warm.clone().into_vec();
    println!("a Vec: {}", show(average(&colors)));
    println!("an array: {}", show(average([BLACK, WHITE])));
    println!("a palette: {}", show(average(&warm)));
    println!(
        "bright ones: {}",
        show(average(warm.iter().filter(|c| c.luma() > 100)))
    );
}
RS
  cat > examples/mix.rs <<'RS'
use tint::{BLACK, Rgb, WHITE, average};

fn main() {
    let red = Rgb::from([255, 0, 0]);
    println!("(black mix white) mix red: {}", BLACK.mix(WHITE).mix(red));
    println!("black mix (white mix red): {}", BLACK.mix(WHITE.mix(red)));
    println!(
        "average of the three:      {}",
        average([BLACK, WHITE, red]).unwrap()
    );
}
RS
  cat > examples/search.rs <<'RS'
use std::collections::HashMap;

fn main() {
    let levels = [16u8, 64, 128, 200];
    println!("{:?}", levels.binary_search(&128));
    println!("{:?}", levels.binary_search(&100));
    let mut sizes = HashMap::new();
    println!("{:?}", sizes.insert("warm", 3));
    println!("{:?}", sizes.insert("warm", 5));
}
RS
  cat > examples/gradient.rs <<'RS'
use tint::{BLACK, Gradient, Palette, Rgb, WHITE};

fn show(p: &Palette) {
    let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
    println!("{}: {}", p.name(), hex.join(" "));
}

fn main() {
    show(&Gradient::new(BLACK, WHITE).steps(3).palette());

    let mut fade = Gradient::new(Rgb::from([255, 136, 0]), WHITE);
    fade.name("fade");
    if std::env::args().any(|a| a == "--fine") {
        fade.steps(9);
    }
    show(&fade.palette());
}
RS
}
