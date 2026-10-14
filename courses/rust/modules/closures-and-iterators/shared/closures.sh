# the closures lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/totals/src/lib.rs ]; then
  lib /home/learner/lab/crates/totals
  cat > /home/learner/lab/crates/totals/src/lib.rs <<'RS'
/// The running total after each of `points`: `[3, 4, 5]` gives `[3, 7, 12]`.
pub fn running_totals(points: &[u32]) -> Vec<u32> {
    let mut total = 0;
    let mut totals = Vec::new();
    let add = |p: u32| {
        total += p;
        totals.push(total);
    };
    for &p in points {
        add(p);
    }
    totals
}

/// Adds to `seen` each of `words` that it doesn't hold yet, in order, and returns how many it
/// added.
pub fn add_new<'a>(seen: &mut Vec<&'a str>, words: &[&'a str]) -> usize {
    let mut added = 0;
    let mut add = |word| {
        seen.push(word);
        added += 1;
    };
    for &word in words {
        if !seen.contains(&word) {
            add(word);
        }
    }
    added
}
RS
fi
if [ ! -e /home/learner/lab/crates/shelf/src/lib.rs ]; then
  lib /home/learner/lab/crates/shelf
  cat > /home/learner/lab/crates/shelf/src/lib.rs <<'RS'
/// The books on a shelf, and the ones taken off it.
pub struct Shelf {
    pub books: Vec<String>,
    pub removed: Vec<String>,
}

impl Shelf {
    /// A shelf holding `books`, in order, with nothing removed yet.
    pub fn new(books: &[&str]) -> Shelf {
        let mut shelf = Shelf {
            books: Vec::new(),
            removed: Vec::new(),
        };
        for book in books {
            shelf.books.push(book.to_string());
        }
        shelf
    }

    /// Takes off the books whose titles start with `prefix`, adds each to `removed`, in shelf
    /// order, and returns how many it took off.
    pub fn remove_starting_with(&mut self, prefix: &str) -> usize {
        let before = self.books.len();
        self.books.retain(|book| {
            let keep = !book.starts_with(prefix);
            if !keep {
                self.note(book);
            }
            keep
        });
        before - self.books.len()
    }

    fn note(&mut self, book: &str) {
        self.removed.push(book.to_string());
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/labels/src/lib.rs ]; then
  lib /home/learner/lab/crates/labels
  cat > /home/learner/lab/crates/labels/src/lib.rs <<'RS'
/// Labels each of `words` with a number, counting up from `start`: `"1. ferris"`. Returns the
/// labels and the next number, the first one not used.
pub fn number(words: &[&str], start: u32) -> (Vec<String>, u32) {
    let mut next = start;
    let mut label = move |word: &str| {
        let text = format!("{next}. {word}");
        next += 1;
        text
    };
    let mut labels = Vec::new();
    for &word in words {
        labels.push(label(word));
    }
    (labels, next)
}

/// The words of `text` that are in `allowed`, in order, and `allowed` itself, unchanged, for the
/// caller to use again.
pub fn keep_allowed(text: &str, allowed: Vec<String>) -> (Vec<String>, Vec<String>) {
    let is_allowed = move |word: &str| allowed.contains(&word.to_string());
    let mut kept = Vec::new();
    for word in text.split_whitespace() {
        if is_allowed(word) {
            kept.push(word.to_string());
        }
    }
    (kept, allowed)
}
RS
fi
