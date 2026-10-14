# the generic-types lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/minmax/src/lib.rs ]; then
  lib /home/learner/lab/crates/minmax
  cat > /home/learner/lab/crates/minmax/src/lib.rs <<'RS'
/// The smallest and the largest of `values`, or `None` if there are none.
pub fn min_max_i32(values: &[i32]) -> Option<(i32, i32)> {
    if values.is_empty() {
        return None;
    }
    let mut min = values[0];
    let mut max = values[0];
    for &value in values {
        if value < min {
            min = value;
        }
        if value > max {
            max = value;
        }
    }
    Some((min, max))
}

/// The smallest and the largest of `values`, or `None` if there are none.
pub fn min_max_f64(values: &[f64]) -> Option<(f64, f64)> {
    if values.is_empty() {
        return None;
    }
    let mut min = values[0];
    let mut max = values[0];
    for &value in values {
        if value < min {
            min = value;
        }
        if value > max {
            max = value;
        }
    }
    Some((min, max))
}

/// The smallest and the largest of `values`, or `None` if there are none.
pub fn min_max_char(values: &[char]) -> Option<(char, char)> {
    if values.is_empty() {
        return None;
    }
    let mut min = values[0];
    let mut max = values[0];
    for &value in values {
        if value < min {
            min = value;
        }
        if value > max {
            max = value;
        }
    }
    Some((min, max))
}
RS
fi
if [ ! -e /home/learner/lab/crates/grid/src/lib.rs ]; then
  lib /home/learner/lab/crates/grid
  cat > /home/learner/lab/crates/grid/src/lib.rs <<'RS'
/// A grid of characters, `width` columns by `height` rows, stored row by row.
pub struct CharGrid {
    width: usize,
    height: usize,
    cells: Vec<char>,
}

impl CharGrid {
    /// A grid with every cell set to `fill`.
    pub fn new(width: usize, height: usize, fill: char) -> CharGrid {
        CharGrid {
            width,
            height,
            cells: vec![fill; width * height],
        }
    }

    /// The cell at column `x`, row `y`, or `None` outside the grid.
    pub fn get(&self, x: usize, y: usize) -> Option<&char> {
        if x < self.width && y < self.height {
            Some(&self.cells[y * self.width + x])
        } else {
            None
        }
    }

    /// Sets the cell at column `x`, row `y`. Outside the grid, does nothing.
    pub fn set(&mut self, x: usize, y: usize, value: char) {
        if x < self.width && y < self.height {
            self.cells[y * self.width + x] = value;
        }
    }

    /// The grid as text, one line per row.
    pub fn render(&self) -> String {
        let mut text = String::new();
        for (i, cell) in self.cells.iter().enumerate() {
            text.push(*cell);
            if (i + 1) % self.width == 0 {
                text.push('\n');
            }
        }
        text
    }
}

/// A grid of heights, `width` columns by `height` rows, stored row by row.
pub struct HeightGrid {
    width: usize,
    height: usize,
    cells: Vec<u8>,
}

impl HeightGrid {
    /// A grid with every cell set to `fill`.
    pub fn new(width: usize, height: usize, fill: u8) -> HeightGrid {
        HeightGrid {
            width,
            height,
            cells: vec![fill; width * height],
        }
    }

    /// The cell at column `x`, row `y`, or `None` outside the grid.
    pub fn get(&self, x: usize, y: usize) -> Option<&u8> {
        if x < self.width && y < self.height {
            Some(&self.cells[y * self.width + x])
        } else {
            None
        }
    }

    /// Sets the cell at column `x`, row `y`. Outside the grid, does nothing.
    pub fn set(&mut self, x: usize, y: usize, value: u8) {
        if x < self.width && y < self.height {
            self.cells[y * self.width + x] = value;
        }
    }

    /// The highest cell, or 0 for a grid with no cells.
    pub fn highest(&self) -> u8 {
        let mut highest = 0;
        for &cell in &self.cells {
            if cell > highest {
                highest = cell;
            }
        }
        highest
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/cells/src/lib.rs ]; then
  lib /home/learner/lab/crates/cells
  cat > /home/learner/lab/crates/cells/src/lib.rs <<'RS'
/// A spreadsheet cell that holds a number.
#[derive(Debug, PartialEq)]
pub enum NumberCell {
    Empty,
    Value(f64),
    Error(String),
}

impl NumberCell {
    /// The value, if the cell has one.
    pub fn value(&self) -> Option<&f64> {
        match self {
            NumberCell::Value(value) => Some(value),
            _ => None,
        }
    }

    /// Whether the cell holds an error.
    pub fn is_error(&self) -> bool {
        matches!(self, NumberCell::Error(_))
    }

    /// The value, or `default` for an empty cell or an error.
    pub fn value_or(self, default: f64) -> f64 {
        match self {
            NumberCell::Value(value) => value,
            _ => default,
        }
    }
}

/// A spreadsheet cell that holds text.
#[derive(Debug, PartialEq)]
pub enum TextCell {
    Empty,
    Value(String),
    Error(String),
}

impl TextCell {
    /// The value, if the cell has one.
    pub fn value(&self) -> Option<&String> {
        match self {
            TextCell::Value(value) => Some(value),
            _ => None,
        }
    }

    /// Whether the cell holds an error.
    pub fn is_error(&self) -> bool {
        matches!(self, TextCell::Error(_))
    }

    /// The value, or `default` for an empty cell or an error.
    pub fn value_or(self, default: String) -> String {
        match self {
            TextCell::Value(value) => value,
            _ => default,
        }
    }
}
RS
fi
