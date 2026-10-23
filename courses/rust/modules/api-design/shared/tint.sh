# tint N: makes /home/learner/lab/tint as the module has left it at step N, unless it's already
# there. 1: lesson 1's renames, with the palette's names still to do; 2: the palette's names too;
# 3: lesson 2's traits, conversions, errors, serde and writer, with the palette's traits to do;
# 4: the palette's traits too; 5: lesson 3's constructor, average, mix and gradient builder, with
# the palette's slices, search and split to do; 6: those too;
# 7: lesson 4's luma newtype, sort enums, channel flags and GIMP palette writer, with the gradient's
# steps and the channel methods to do; 8: those too; 9: lesson 5's lerp, luma search, error and
# panic docs and Debug impls, with the palette's swaps and the gradient's Debug to do; 10: those too;
# 11: lesson 6's non_exhaustive error and Nearest, sealed writer state and package metadata, at
# 0.2.1, with Nearest's private fields and the palette's lumas to do; 12: those too, at 0.3.0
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
  [ "$1" -ge 6 ] || return 0
  cat >> src/palette.rs <<'RS'

impl Palette {
    /// How many colors the palette has.
    pub fn len(&self) -> usize {
        self.colors.len()
    }

    /// Whether the palette has no colors.
    pub fn is_empty(&self) -> bool {
        self.colors.is_empty()
    }
}

impl AsRef<[Rgb]> for Palette {
    /// The palette's colors, as a slice.
    fn as_ref(&self) -> &[Rgb] {
        &self.colors
    }
}

impl AsMut<[Rgb]> for Palette {
    /// The palette's colors, as a slice that can be changed.
    fn as_mut(&mut self) -> &mut [Rgb] {
        &mut self.colors
    }
}
RS
  cat >> src/palette.rs <<'RS'

/// The color in a palette nearest another, as [`Palette::nearest`] finds it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Nearest {
    /// Where the color is in the palette.
    pub index: usize,
    /// The color.
    pub color: Rgb,
    /// How far it is from the target, squared: the sum of the squares of the three levels'
    /// differences.
    pub distance: u32,
}

impl Palette {
    /// The color nearest `target`, with where it is and how far, or `None` if the palette is
    /// empty. Of two colors as near, the first.
    pub fn nearest(&self, target: Rgb) -> Option<Nearest> {
        let square = |a: u8, b: u8| (i32::from(a) - i32::from(b)).pow(2) as u32;
        self.iter()
            .enumerate()
            .map(|(index, &color)| Nearest {
                index,
                color,
                distance: square(color.r, target.r)
                    + square(color.g, target.g)
                    + square(color.b, target.b),
            })
            .min_by_key(|n| n.distance)
    }

    /// The colors whose luma is below `threshold`, then the rest, each in order and each palette
    /// with this one's name.
    pub fn split_at_luma(&self, threshold: u8) -> (Palette, Palette) {
        let (dark, light): (Vec<Rgb>, Vec<Rgb>) =
            self.iter().copied().partition(|c| c.luma() < threshold);
        let named = |colors| Palette {
            name: self.name.clone(),
            colors,
        };
        (named(dark), named(light))
    }
}
RS
  [ "$1" -ge 7 ] || return 0
  python3 - <<'PY'
def patch(path, old, new):
    t = open(path).read()
    assert t.count(old) == 1, path + ": " + old
    open(path, "w").write(t.replace(old, new))

patch('Cargo.toml', '[dependencies]\n', '[dependencies]\nbitflags = "2.13.2"\n')
patch('src/lib.rs', 'pub mod gradient;\n', 'pub mod gpl;\npub mod gradient;\n')
patch('src/lib.rs', '/// Black: every level 0.\n', '/// How bright a color looks, from 0 to 255, as [`Rgb::luma`] measures it: a brightness, not a level\n/// of red, green or blue.\n#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]\npub struct Luma(pub u8);\n\nbitflags::bitflags! {\n    /// A set of channels, any of red, green and blue, as [`Rgb::invert`] takes them.\n    #[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]\n    pub struct Channels: u8 {\n        /// The red channel.\n        const RED = 1;\n        /// The green channel.\n        const GREEN = 1 << 1;\n        /// The blue channel.\n        const BLUE = 1 << 2;\n    }\n}\n\n/// Black: every level 0.\n')
patch('src/lib.rs', '    pub fn luma(&self) -> u8 {\n', '    pub fn luma(&self) -> Luma {\n')
patch('src/lib.rs', '        (luma / 1000) as u8\n', '        Luma((luma / 1000) as u8)\n')
patch('src/lib.rs', '        let l = self.luma();\n', '        let Luma(l) = self.luma();\n')
patch('src/lib.rs', '    /// The color halfway between', '    /// The color with the levels of `channels` inverted, each to `255 - level`, and the other\n    /// levels kept.\n    pub fn invert(self, channels: Channels) -> Rgb {\n        let flip = |on: bool, level: u8| if on { 255 - level } else { level };\n        Rgb {\n            r: flip(channels.contains(Channels::RED), self.r),\n            g: flip(channels.contains(Channels::GREEN), self.g),\n            b: flip(channels.contains(Channels::BLUE), self.b),\n        }\n    }\n\n    /// The color halfway between')
patch('src/lib.rs', 'impl FromStr for Rgb {\n', "impl fmt::Display for Luma {\n    /// Writes the brightness as a number, with the format's width and other options.\n    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {\n        fmt::Display::fmt(&self.0, f)\n    }\n}\n\nimpl FromStr for Rgb {\n")
patch('src/palette.rs', 'use crate::Rgb;\n', 'use crate::{Luma, Rgb};\n')
patch('src/palette.rs', 'pub fn split_at_luma(&self, threshold: u8)', 'pub fn split_at_luma(&self, threshold: Luma)')
patch('src/palette.rs', '/// A named list of colors.\n', "/// What [`Palette::sorted`] sorts colors by.\n#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]\npub enum SortKey {\n    /// Their levels: red, then green, then blue, as `Rgb`'s `Ord` compares them.\n    Levels,\n    /// How bright they look: their [`Rgb::luma`].\n    Brightness,\n}\n\n/// Which way [`Palette::sorted`] sorts.\n#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]\npub enum Order {\n    /// Lowest first.\n    Ascending,\n    /// Highest first.\n    Descending,\n}\n\n/// A named list of colors.\n")
patch('src/palette.rs', '    /// Writes the palette as text: its name', '    /// A copy of the palette, sorted by `key`, in `order`.\n    pub fn sorted(&self, key: SortKey, order: Order) -> Palette {\n        let mut colors = self.colors.clone();\n        match key {\n            SortKey::Levels => colors.sort(),\n            SortKey::Brightness => colors.sort_by_key(|c| c.luma()),\n        }\n        if order == Order::Descending {\n            colors.reverse();\n        }\n        Palette {\n            name: self.name.clone(),\n            colors,\n        }\n    }\n\n    /// Writes the palette as text: its name')
PY
  cat > src/gpl.rs <<'RS'
//! GIMP palettes: the `.gpl` text files that GIMP, Inkscape and Krita read, written a step at a time.

use std::io::{self, Write};
use std::marker::PhantomData;

use crate::Rgb;

/// The state of a [`GplWriter`] that hasn't written the header yet.
pub struct Header;

/// The state of a [`GplWriter`] that has written the header, and takes colors.
pub struct Colors;

/// Writes a GIMP palette to `W`: the header, with [`GplWriter::header`], and then the colors, with
/// [`GplWriter::color`]. `S` is the state, [`Header`] or [`Colors`], so a color can't be written
/// before the header: that doesn't compile.
pub struct GplWriter<W, S> {
    out: W,
    state: PhantomData<S>,
}

impl<W: Write> GplWriter<W, Header> {
    /// A writer to `out`, which writes the header first.
    pub fn new(out: W) -> GplWriter<W, Header> {
        GplWriter {
            out,
            state: PhantomData,
        }
    }

    /// Writes the header, with the palette's name, and returns the writer for the colors.
    pub fn header(mut self, name: &str) -> io::Result<GplWriter<W, Colors>> {
        writeln!(self.out, "GIMP Palette")?;
        writeln!(self.out, "Name: {name}")?;
        writeln!(self.out, "#")?;
        Ok(GplWriter {
            out: self.out,
            state: PhantomData,
        })
    }
}

impl<W: Write> GplWriter<W, Colors> {
    /// Writes a color: its levels, and its hex as its name.
    pub fn color(&mut self, c: Rgb) -> io::Result<()> {
        writeln!(self.out, "{:3} {:3} {:3}\t{c}", c.r, c.g, c.b)
    }

    /// Finishes the palette, and returns the writer it was written to.
    pub fn finish(self) -> W {
        self.out
    }
}
RS
  cat > examples/threshold.rs <<'RS'
use tint::{Palette, Rgb};

fn show(p: &Palette) -> String {
    let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
    format!("[{}]", hex.join(" "))
}

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    let orange = Rgb::from([255, 136, 0]);
    let (dark, light) = warm.split_at_luma(orange.luma());
    println!(
        "darker than orange: {}, the rest: {}",
        show(&dark),
        show(&light)
    );
}
RS
  cat > examples/average.rs <<'RS'
use tint::{BLACK, Luma, Palette, Rgb, WHITE, average};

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
        show(average(warm.iter().filter(|c| c.luma() > Luma(100))))
    );
}
RS
  cat > examples/sort.rs <<'RS'
use tint::palette::{Order, SortKey};
use tint::{Palette, Rgb};

fn show(p: &Palette) -> String {
    let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
    hex.join(" ")
}

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    println!(
        "{}",
        show(&warm.sorted(SortKey::Brightness, Order::Ascending))
    );
    println!("{}", show(&warm.sorted(SortKey::Levels, Order::Descending)));
}
RS
  cat > examples/flags.rs <<'RS'
use tint::{Channels, Rgb};

fn main() {
    let orange = Rgb::from([255, 136, 0]);
    let red_blue = Channels::RED | Channels::BLUE;
    println!(
        "{red_blue:?} has green: {}",
        red_blue.contains(Channels::GREEN)
    );
    println!("red and blue inverted: {}", orange.invert(red_blue));
    println!("all inverted: {}", orange.invert(Channels::all()));
    println!("none inverted: {}", orange.invert(Channels::empty()));
    println!("{:?} is {:#05b}", Channels::all(), Channels::all().bits());
    println!("{:?}", Channels::from_bits(0b1000));
}
RS
  cat > examples/gpl.rs <<'RS'
use std::io::{self, Write};

use tint::gpl::GplWriter;
use tint::{Palette, Rgb};

fn main() -> io::Result<()> {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    let mut gpl = GplWriter::new(io::stdout().lock()).header("warm")?;
    for &c in &warm {
        gpl.color(c)?;
    }
    gpl.finish().flush()
}
RS
  [ "$1" -ge 8 ] || return 0
  cat > src/gradient.rs <<'RS'
//! Gradients: palettes that step evenly from one color to another.

use crate::{Palette, Rgb};

/// How many colors a gradient has, both ends included: always 2 or more.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Steps(usize);

impl Steps {
    /// `n` steps, or `None` if `n` is below 2: a gradient has both its ends.
    pub fn new(n: usize) -> Option<Steps> {
        if n >= 2 { Some(Steps(n)) } else { None }
    }

    /// How many steps.
    pub fn get(self) -> usize {
        self.0
    }
}

/// A gradient from one color to another, set up a step at a time and then made into a [`Palette`]
/// with [`Gradient::palette`].
#[derive(Clone, Debug)]
pub struct Gradient {
    from: Rgb,
    to: Rgb,
    steps: Steps,
    name: String,
}

impl Gradient {
    /// A gradient from `from` to `to`, of 5 colors, called `gradient`.
    pub fn new(from: Rgb, to: Rgb) -> Gradient {
        Gradient {
            from,
            to,
            steps: Steps(5),
            name: "gradient".to_string(),
        }
    }

    /// Sets how many colors the palette has, both ends included.
    pub fn steps(&mut self, steps: Steps) -> &mut Gradient {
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
        let last = (self.steps.get() - 1) as i32;
        let level =
            |a: u8, b: u8, i: i32| (i32::from(a) + (i32::from(b) - i32::from(a)) * i / last) as u8;
        let mut palette = Palette::new(self.name.clone());
        for i in 0..=last {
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
  cat > examples/gradient.rs <<'RS'
use tint::gradient::Steps;
use tint::{BLACK, Gradient, Palette, Rgb, WHITE};

fn show(p: &Palette) {
    let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
    println!("{}: {}", p.name(), hex.join(" "));
}

fn main() {
    let three = Steps::new(3).expect("3 is at least 2");
    show(&Gradient::new(BLACK, WHITE).steps(three).palette());

    let mut fade = Gradient::new(Rgb::from([255, 136, 0]), WHITE);
    fade.name("fade");
    if std::env::args().any(|a| a == "--fine") {
        fade.steps(Steps::new(9).expect("9 is at least 2"));
    }
    show(&fade.palette());
}
RS
  python3 - <<'PY'
p = "src/lib.rs"
t = open(p).read()
mark = "    /// The color halfway between this one and `other`"
assert t.count(mark) == 1
methods = '''    /// The color with the levels of `channels` kept, and the other levels 0.
    pub fn only(self, channels: Channels) -> Rgb {
        let keep = |on: bool, level: u8| if on { level } else { 0 };
        Rgb {
            r: keep(channels.contains(Channels::RED), self.r),
            g: keep(channels.contains(Channels::GREEN), self.g),
            b: keep(channels.contains(Channels::BLUE), self.b),
        }
    }

    /// The channels whose levels aren't 0.
    pub fn channels(self) -> Channels {
        let mut lit = Channels::empty();
        lit.set(Channels::RED, self.r > 0);
        lit.set(Channels::GREEN, self.g > 0);
        lit.set(Channels::BLUE, self.b > 0);
        lit
    }

'''
open(p, "w").write(t.replace(mark, methods + mark))
PY
  [ "$1" -ge 9 ] || return 0
  python3 - <<'PY'
def patch(path, old, new):
    t = open(path).read()
    assert t.count(old) == 1, path + ": " + old
    open(path, "w").write(t.replace(old, new))

patch('src/lib.rs', '    /// The color halfway between this one and `other`: each level the mean of the two, rounded\n', '    /// The color `t` of the way from this one to `to`: this one at 0, `to` at 1, each level\n    /// rounded down.\n    ///\n    /// # Panics\n    ///\n    /// Panics if `t` is below 0, above 1, or NaN.\n    pub fn lerp(self, to: Rgb, t: f64) -> Rgb {\n        assert!((0.0..=1.0).contains(&t), "lerp: t is {t}, not from 0 to 1");\n        let level = |a: u8, b: u8| (f64::from(a) + (f64::from(b) - f64::from(a)) * t) as u8;\n        Rgb {\n            r: level(self.r, to.r),\n            g: level(self.g, to.g),\n            b: level(self.b, to.b),\n        }\n    }\n\n    /// The color halfway between this one and `other`: each level the mean of the two, rounded\n')
patch('src/lib.rs', "    /// Parses a color written as `#rrggbb`, like `#ff8800`.\n    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {\n        let digits = s.strip_prefix('#').filter(|d| d.len() == 6);\n        let digits = digits.ok_or(ParseColorError::BadLength(s.len()))?;\n        if let Some(c) = digits.chars().find(|c| !c.is_ascii_hexdigit()) {\n            return Err(ParseColorError::BadDigit(c));\n        }\n        let level = |i: usize| u8::from_str_radix(&digits[i..i + 2], 16).unwrap();\n        Ok(Rgb {\n            r: level(0),\n            g: level(2),\n            b: level(4),\n        })\n    }\n\n", "    /// Parses a color written as `#rrggbb`, like `#ff8800`.\n    ///\n    /// # Errors\n    ///\n    /// [`ParseColorError::BadLength`] if `s` doesn't start with `#` or isn't 7 bytes long, and\n    /// [`ParseColorError::BadDigit`] with the first character after the `#` that isn't a hex digit.\n    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {\n        let digits = s.strip_prefix('#').filter(|d| d.len() == 6);\n        let digits = digits.ok_or(ParseColorError::BadLength(s.len()))?;\n        let mut n = 0;\n        for c in digits.chars() {\n            let d = c.to_digit(16).ok_or(ParseColorError::BadDigit(c))?;\n            n = n * 16 + d;\n        }\n        let [_, r, g, b] = n.to_be_bytes();\n        Ok(Rgb { r, g, b })\n    }\n\n")
patch('src/palette.rs', '    /// Writes the palette as text: its name, then each color as `#rrggbb`, one per line.\n', '    /// Where a color of luma `l` is, or would go, in a palette sorted by luma, lowest first: `Ok`\n    /// with the index of a color of that luma, or `Err` with the index to insert one at.\n    ///\n    /// # Errors\n    ///\n    /// `Err` isn\'t a failure: it\'s the answer when no color has luma `l`, with the index where one\n    /// would go, as `binary_search` does.\n    ///\n    /// # Panics\n    ///\n    /// In debug builds, panics if the palette isn\'t sorted by luma. Release builds skip the check,\n    /// and an unsorted palette gets an index that means nothing.\n    pub fn search_luma(&self, l: Luma) -> Result<usize, usize> {\n        debug_assert!(\n            self.colors.is_sorted_by_key(|c| c.luma()),\n            "search_luma: the palette isn\'t sorted by luma"\n        );\n        self.colors.binary_search_by_key(&l, |c| c.luma())\n    }\n\n    /// Writes the palette as text: its name, then each color as `#rrggbb`, one per line.\n')
patch('src/palette.rs', '    /// mutable reference to a writer is a writer too.\n', '    /// mutable reference to a writer is a writer too.\n    ///\n    /// # Errors\n    ///\n    /// Any error from `writer`. Some of the palette may have been written by then.\n')
patch('src/palette.rs', "pub struct Iter<'a>(std::slice::Iter<'a, Rgb>);\n", "#[derive(Debug)]\npub struct Iter<'a>(std::slice::Iter<'a, Rgb>);\n")
patch('src/palette.rs', "pub struct IterMut<'a>(std::slice::IterMut<'a, Rgb>);\n", "#[derive(Debug)]\npub struct IterMut<'a>(std::slice::IterMut<'a, Rgb>);\n")
patch('src/palette.rs', 'pub struct IntoIter(std::vec::IntoIter<Rgb>);\n', '#[derive(Debug)]\npub struct IntoIter(std::vec::IntoIter<Rgb>);\n')
PY
  cat > src/gpl.rs <<'RS'
//! GIMP palettes: the `.gpl` text files that GIMP, Inkscape and Krita read, written a step at a time.

use std::fmt;
use std::io::{self, Write};
use std::marker::PhantomData;

use crate::Rgb;

/// The state of a [`GplWriter`] that hasn't written the header yet.
#[derive(Debug)]
pub struct Header;

/// The state of a [`GplWriter`] that has written the header, and takes colors.
#[derive(Debug)]
pub struct Colors;

/// Writes a GIMP palette to `W`: the header, with [`GplWriter::header`], and then the colors, with
/// [`GplWriter::color`]. `S` is the state, [`Header`] or [`Colors`], so a color can't be written
/// before the header: that doesn't compile.
pub struct GplWriter<W, S> {
    out: W,
    state: PhantomData<S>,
}

impl<W, S> fmt::Debug for GplWriter<W, S> {
    /// Shows the state, by its type's name, and not `out`, which needn't implement `Debug`.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("GplWriter")
            .field("state", &std::any::type_name::<S>())
            .finish_non_exhaustive()
    }
}

impl<W: Write> GplWriter<W, Header> {
    /// A writer to `out`, which writes the header first.
    pub fn new(out: W) -> GplWriter<W, Header> {
        GplWriter {
            out,
            state: PhantomData,
        }
    }

    /// Writes the header, with the palette's name, and returns the writer for the colors.
    ///
    /// # Errors
    ///
    /// Any error from writing to `out`. The writer is dropped with it.
    pub fn header(mut self, name: &str) -> io::Result<GplWriter<W, Colors>> {
        writeln!(self.out, "GIMP Palette")?;
        writeln!(self.out, "Name: {name}")?;
        writeln!(self.out, "#")?;
        Ok(GplWriter {
            out: self.out,
            state: PhantomData,
        })
    }
}

impl<W: Write> GplWriter<W, Colors> {
    /// Writes a color: its levels, and its hex as its name.
    ///
    /// # Errors
    ///
    /// Any error from writing to `out`.
    pub fn color(&mut self, c: Rgb) -> io::Result<()> {
        writeln!(self.out, "{:3} {:3} {:3}\t{c}", c.r, c.g, c.b)
    }

    /// Finishes the palette, and returns the writer it was written to.
    pub fn finish(self) -> W {
        self.out
    }
}
RS
  cat > examples/lerp.rs <<'RS'
use tint::{BLACK, WHITE};

fn main() {
    for t in [0.0, 0.25, 1.0] {
        println!("{t:>4}: {}", BLACK.lerp(WHITE, t));
    }
}
RS
  cat > examples/insert.rs <<'RS'
use tint::palette::{Order, SortKey};
use tint::{Luma, Palette, Rgb};

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    let bright = warm.sorted(SortKey::Brightness, Order::Ascending);
    println!("sorted: {:?}", bright.search_luma(Luma(100)));
    println!("as it was: {:?}", warm.search_luma(Luma(100)));
}
RS
  cat > examples/full.rs <<'RS'
use std::fs::File;
use std::io::{self, BufWriter, Write};

use tint::gpl::GplWriter;
use tint::{BLACK, WHITE};

// Writes a palette of two colors to /dev/full, where every write fails, and flushes it only if
// `flush` is true
fn write(flush: bool) -> io::Result<()> {
    let out = BufWriter::new(File::create("/dev/full")?);
    let mut gpl = GplWriter::new(out).header("grey")?;
    gpl.color(BLACK)?;
    gpl.color(WHITE)?;
    if flush {
        gpl.finish().flush()?;
    }
    Ok(())
}

fn main() {
    println!("dropped: {:?}", write(false));
    println!("flushed: {:?}", write(true));
}
RS
  cat > examples/debug.rs <<'RS'
use std::io;

use tint::gpl::GplWriter;
use tint::{Channels, Luma, Palette};

fn main() -> io::Result<()> {
    let empty = Palette::new("");
    println!("{empty:?}");
    println!("{:?}", empty.iter());
    println!("{:?} {:?}", Channels::empty(), Luma::default());
    println!("{:?}", GplWriter::new(Vec::new()));
    println!("{:#?}", GplWriter::new(Vec::new()).header("grey")?);
    Ok(())
}
RS
  [ "$1" -ge 10 ] || return 0
  cat >> src/palette.rs <<'RS'

/// An index past the end of a palette, from [`Palette::try_swap`].
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct OutOfRange {
    /// The index.
    pub index: usize,
    /// How many colors the palette has.
    pub len: usize,
}

impl std::fmt::Display for OutOfRange {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "index {} is out of range for a palette of {} colors",
            self.index, self.len
        )
    }
}

impl std::error::Error for OutOfRange {}

impl Palette {
    /// Swaps the colors at `a` and `b`.
    ///
    /// # Errors
    ///
    /// [`OutOfRange`] with the first of `a` and `b` that isn't below [`Palette::len`], `a` before
    /// `b`. The palette is left as it was.
    pub fn try_swap(&mut self, a: usize, b: usize) -> Result<(), OutOfRange> {
        let len = self.colors.len();
        if let Some(index) = [a, b].into_iter().find(|&i| i >= len) {
            return Err(OutOfRange { index, len });
        }
        self.colors.swap(a, b);
        Ok(())
    }

    /// Swaps the colors at `a` and `b`.
    ///
    /// # Panics
    ///
    /// Panics if `a` or `b` isn't below [`Palette::len`].
    pub fn swap(&mut self, a: usize, b: usize) {
        if let Err(e) = self.try_swap(a, b) {
            panic!("swap: {e}");
        }
    }
}
RS
  sed -i 's/^#\[derive(Clone, Debug)\]$/#[derive(Clone)]/' src/gradient.rs
  cat >> src/gradient.rs <<'RS'

impl std::fmt::Debug for Gradient {
    /// Shows the colors as `#rrggbb`, and the steps as a number.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Gradient")
            .field("from", &format_args!("{}", self.from))
            .field("to", &format_args!("{}", self.to))
            .field("steps", &self.steps.get())
            .field("name", &self.name)
            .finish()
    }
}
RS
  [ "$1" -ge 11 ] || return 0
  python3 - <<'PY'
def patch(path, old, new):
    t = open(path).read()
    assert t.count(old) == 1, path + ": " + old
    open(path, "w").write(t.replace(old, new))

patch('src/lib.rs', "pub enum ParseColorError {\n    /// It isn't 7 characters long, `#` and six hex digits; holds its length.\n", "pub enum ParseColorError {\n    /// It doesn't start with `#`.\n    MissingHash,\n    /// It isn't 7 characters long, `#` and six hex digits; holds its length.\n")
patch('src/lib.rs', "    /// [`ParseColorError::BadLength`] if `s` doesn't start with `#` or isn't 7 bytes long, and\n    /// [`ParseColorError::BadDigit`] with the first character after the `#` that isn't a hex digit.\n    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {\n        let digits = s.strip_prefix('#').filter(|d| d.len() == 6);\n        let digits = digits.ok_or(ParseColorError::BadLength(s.len()))?;\n", "    /// [`ParseColorError::MissingHash`] if `s` doesn't start with `#`,\n    /// [`ParseColorError::BadLength`] if it isn't 7 bytes long, and [`ParseColorError::BadDigit`]\n    /// with the first character after the `#` that isn't a hex digit.\n    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {\n        let digits = s.strip_prefix('#').ok_or(ParseColorError::MissingHash)?;\n        if digits.len() != 6 {\n            return Err(ParseColorError::BadLength(s.len()));\n        }\n")
patch('src/lib.rs', '        match self {\n            ParseColorError::BadLength(n) => {\n', '        match self {\n            ParseColorError::MissingHash => write!(f, "expected # first, like #ff8800"),\n            ParseColorError::BadLength(n) => {\n')
patch('src/palette.rs', '    pub distance: u32,\n}\n', '    pub distance: u32,\n    /// How bright the color looks.\n    pub luma: Luma,\n}\n')
patch('src/palette.rs', '                    + square(color.b, target.b),\n            })\n', '                    + square(color.b, target.b),\n                luma: color.luma(),\n            })\n')
patch('src/lib.rs', '#[derive(Debug, PartialEq)]\npub enum ParseColorError {\n', '#[derive(Debug, PartialEq)]\n#[non_exhaustive]\npub enum ParseColorError {\n')
patch('src/palette.rs', '#[derive(Clone, Copy, Debug, PartialEq, Eq)]\npub struct Nearest {\n', '#[derive(Clone, Copy, Debug, PartialEq, Eq)]\n#[non_exhaustive]\npub struct Nearest {\n')
patch('src/lib.rs', "pub enum ParseColorError {\n    /// It doesn't start with `#`.\n", "pub enum ParseColorError {\n    /// It's empty.\n    Empty,\n    /// It doesn't start with `#`.\n")
patch('src/lib.rs', "    /// [`ParseColorError::MissingHash`] if `s` doesn't start with `#`,\n    /// [`ParseColorError::BadLength`] if it isn't 7 bytes long, and [`ParseColorError::BadDigit`]\n    /// with the first character after the `#` that isn't a hex digit.\n    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {\n", "    /// [`ParseColorError::Empty`] if `s` is empty, [`ParseColorError::MissingHash`] if it doesn't\n    /// start with `#`, [`ParseColorError::BadLength`] if it isn't 7 bytes long, and\n    /// [`ParseColorError::BadDigit`] with the first character after the `#` that isn't a hex digit.\n    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {\n        if s.is_empty() {\n            return Err(ParseColorError::Empty);\n        }\n")
patch('src/lib.rs', '        match self {\n            ParseColorError::MissingHash => write!(f, "expected # first, like #ff8800"),\n', '        match self {\n            ParseColorError::Empty => write!(f, "expected a color like #ff8800, found nothing"),\n            ParseColorError::MissingHash => write!(f, "expected # first, like #ff8800"),\n')
patch('src/gpl.rs', '/// The state of a [`GplWriter`] that has written the header, and takes colors.\n#[derive(Debug)]\npub struct Colors;\n', '/// The state of a [`GplWriter`] that has written the header, and takes colors.\n#[derive(Debug)]\npub struct Colors;\n\nmod sealed {\n    pub trait Sealed {}\n}\n\n/// A state a [`GplWriter`] can be in: [`Header`] or [`Colors`]. Sealed: no other crate can\n/// implement it, so `tint` can add to it without breaking anyone.\npub trait State: sealed::Sealed {\n    /// The state\'s name, as the writer\'s `Debug` shows it.\n    const NAME: &\'static str;\n}\n\nimpl sealed::Sealed for Header {}\nimpl sealed::Sealed for Colors {}\n\nimpl State for Header {\n    const NAME: &\'static str = "Header";\n}\n\nimpl State for Colors {\n    const NAME: &\'static str = "Colors";\n}\n')
patch('src/gpl.rs', 'impl<W, S> fmt::Debug for GplWriter<W, S> {\n    /// Shows the state, by its type\'s name, and not `out`, which needn\'t implement `Debug`.\n    fn fmt(&self, f: &mut fmt::Formatter<\'_>) -> fmt::Result {\n        f.debug_struct("GplWriter")\n            .field("state", &std::any::type_name::<S>())\n', 'impl<W, S: State> fmt::Debug for GplWriter<W, S> {\n    /// Shows the state, by its name, and not `out`, which needn\'t implement `Debug`.\n    fn fmt(&self, f: &mut fmt::Formatter<\'_>) -> fmt::Result {\n        f.debug_struct("GplWriter")\n            .field("state", &S::NAME)\n')
patch('Cargo.toml', 'edition = "2024"\n', 'edition = "2024"\ndescription = "Colors as red, green and blue levels, and named palettes of them."\nlicense = "MIT OR Apache-2.0"\n')
patch('Cargo.toml', 'version = "0.1.0"\n', 'version = "0.2.1"\n')
PY
  [ "$1" -ge 12 ] || return 0
  sed -i '/^pub struct Nearest {$/,/^}$/s/^    pub /    /' src/palette.rs
  cat >> src/palette.rs <<'RS'

impl Nearest {
    /// Where the color is in the palette.
    pub fn index(&self) -> usize {
        self.index
    }

    /// The color.
    pub fn color(&self) -> Rgb {
        self.color
    }

    /// How far it is from the target, squared: the sum of the squares of the three levels'
    /// differences.
    pub fn distance(&self) -> u32 {
        self.distance
    }

    /// How bright the color looks.
    pub fn luma(&self) -> Luma {
        self.luma
    }
}
RS
  sed -i 's/^version = "0.2.1"$/version = "0.3.0"/' Cargo.toml
  cat >> src/palette.rs <<'RS'

/// An iterator over how bright a palette's colors look, from [`Palette::lumas`].
#[derive(Clone, Debug)]
pub struct Lumas<'a>(std::slice::Iter<'a, Rgb>);

impl Iterator for Lumas<'_> {
    type Item = Luma;
    fn next(&mut self) -> Option<Luma> {
        self.0.next().map(Rgb::luma)
    }
}

impl Palette {
    /// How bright each color looks, in order.
    pub fn lumas(&self) -> Lumas<'_> {
        Lumas(self.colors.iter())
    }
}
RS
}
