# the const-generics lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/matrix/src/lib.rs ]; then
  lib /home/learner/lab/crates/matrix
  cat > /home/learner/lab/crates/matrix/src/lib.rs <<'RS'
/// The transpose of a 2 by 3 matrix: row `r`, column `c` becomes row `c`, column `r`.
pub fn transpose_2x3(m: [[i32; 3]; 2]) -> [[i32; 2]; 3] {
    let mut out = [[0; 2]; 3];
    for (r, row) in m.iter().enumerate() {
        for (c, value) in row.iter().enumerate() {
            out[c][r] = *value;
        }
    }
    out
}

/// The transpose of a 3 by 2 matrix: row `r`, column `c` becomes row `c`, column `r`.
pub fn transpose_3x2(m: [[i32; 2]; 3]) -> [[i32; 3]; 2] {
    let mut out = [[0; 3]; 2];
    for (r, row) in m.iter().enumerate() {
        for (c, value) in row.iter().enumerate() {
            out[c][r] = *value;
        }
    }
    out
}
RS
fi
if [ ! -e /home/learner/lab/crates/bounded/src/lib.rs ]; then
  lib /home/learner/lab/crates/bounded
  cat > /home/learner/lab/crates/bounded/src/lib.rs <<'RS'
/// A stack that holds at most `capacity` items.
pub struct Stack<T> {
    items: Vec<T>,
    capacity: usize,
}

impl<T> Stack<T> {
    /// An empty stack that holds at most `capacity` items.
    pub fn new(capacity: usize) -> Stack<T> {
        Stack {
            items: Vec::new(),
            capacity,
        }
    }

    /// Puts `item` on top, or gives it back when the stack is full.
    pub fn push(&mut self, item: T) -> Result<(), T> {
        if self.items.len() == self.capacity {
            return Err(item);
        }
        self.items.push(item);
        Ok(())
    }

    /// Takes the top item off, or `None` when the stack is empty.
    pub fn pop(&mut self) -> Option<T> {
        self.items.pop()
    }

    pub fn len(&self) -> usize {
        self.items.len()
    }

    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }

    pub fn capacity(&self) -> usize {
        self.capacity
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/header/src/lib.rs ]; then
  lib /home/learner/lab/crates/header
  cat > /home/learner/lab/crates/header/src/lib.rs <<'RS'
/// The first 4 bytes of a file: its magic number, which says what kind of file it is.
pub fn magic(bytes: &[u8]) -> Option<[u8; 4]> {
    if bytes.len() < 4 {
        return None;
    }
    Some([bytes[0], bytes[1], bytes[2], bytes[3]])
}

/// The format's version: 2 bytes at offset 4, most significant first.
pub fn version(bytes: &[u8]) -> Option<u16> {
    if bytes.len() < 6 {
        return None;
    }
    Some(u16::from_be_bytes([bytes[4], bytes[5]]))
}

/// The length of the data: 4 bytes at offset 6, most significant first.
pub fn length(bytes: &[u8]) -> Option<u32> {
    if bytes.len() < 10 {
        return None;
    }
    Some(u32::from_be_bytes([bytes[6], bytes[7], bytes[8], bytes[9]]))
}
RS
fi
