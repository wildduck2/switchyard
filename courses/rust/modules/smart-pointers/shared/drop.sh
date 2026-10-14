# the drop lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/comments/src/lib.rs ]; then
  lib /home/learner/lab/crates/comments
  cat > /home/learner/lab/crates/comments/src/lib.rs <<'RS'
//! A forum's comments: each comment owns its replies.

/// A comment and the replies to it, which are comments too.
pub struct Comment {
    pub text: String,
    pub replies: Vec<Comment>,
}

impl Comment {
    /// A comment with no replies yet.
    pub fn new(text: &str) -> Comment {
        Comment {
            text: text.to_string(),
            replies: Vec::new(),
        }
    }

    /// Adds `reply` after the replies this comment already has.
    pub fn reply(&mut self, reply: Comment) {
        self.replies.push(reply);
    }

    /// How many comments the thread holds, this one included.
    pub fn count(&self) -> usize {
        1 + self.replies.iter().map(Comment::count).sum::<usize>()
    }

    /// How many levels the thread goes down: 1 for a comment with no replies.
    pub fn depth(&self) -> usize {
        1 + self.replies.iter().map(Comment::depth).max().unwrap_or(0)
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/store/src/lib.rs ]; then
  lib /home/learner/lab/crates/store
  cat > /home/learner/lab/crates/store/src/lib.rs <<'RS'
//! A key-value store whose changes can be grouped into transactions.

use std::collections::HashMap;

/// Whole numbers by name.
#[derive(Debug, Default)]
pub struct Store {
    values: HashMap<String, i64>,
}

impl Store {
    /// An empty store.
    pub fn new() -> Store {
        Store::default()
    }

    /// The value of `key`, if it has one.
    pub fn get(&self, key: &str) -> Option<i64> {
        self.values.get(key).copied()
    }

    /// Sets `key` to `value`, outside any transaction.
    pub fn set(&mut self, key: &str, value: i64) {
        self.values.insert(key.to_string(), value);
    }

    /// Starts a transaction. Its changes are kept only if it is committed.
    pub fn begin(&mut self) -> Transaction<'_> {
        Transaction {
            store: self,
            undo: Vec::new(),
        }
    }
}

/// Changes to a store, made at once and undone when the transaction is dropped without a
/// `commit`.
pub struct Transaction<'a> {
    store: &'a mut Store,
    /// Each change's key and the value it had before, `None` if it had none, oldest first.
    undo: Vec<(String, Option<i64>)>,
}

impl Transaction<'_> {
    /// The value of `key`, with this transaction's changes.
    pub fn get(&self, key: &str) -> Option<i64> {
        self.store.get(key)
    }

    /// Sets `key` to `value` in the store now, and remembers what it was.
    pub fn set(&mut self, key: &str, value: i64) {
        todo!()
    }

    /// Removes `key` from the store now, and remembers what it was.
    pub fn remove(&mut self, key: &str) {
        todo!()
    }

    /// Keeps the changes.
    pub fn commit(self) {
        todo!()
    }
}

/// Why a transfer failed.
#[derive(Debug, PartialEq)]
pub enum TransferError {
    NoAccount(String),
    Insufficient { needed: i64, available: i64 },
}

/// Moves `amount` from account `from` to account `to`. On failure the store is unchanged.
pub fn transfer(store: &mut Store, from: &str, to: &str, amount: i64) -> Result<(), TransferError> {
    let mut tx = store.begin();
    let available = tx
        .get(from)
        .ok_or_else(|| TransferError::NoAccount(from.to_string()))?;
    tx.set(from, available - amount);
    let balance = tx
        .get(to)
        .ok_or_else(|| TransferError::NoAccount(to.to_string()))?;
    tx.set(to, balance + amount);
    if available < amount {
        return Err(TransferError::Insufficient {
            needed: amount,
            available,
        });
    }
    tx.commit();
    Ok(())
}
RS
fi
if [ ! -e /home/learner/lab/crates/lockfile/src/lib.rs ]; then
  lib /home/learner/lab/crates/lockfile
  cat > /home/learner/lab/crates/lockfile/src/lib.rs <<'RS'
//! A lock file: while a `Lock` lives, `.lock` exists in its folder, and nobody else can take the
//! lock.

use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

/// The lock on a folder, held for as long as this value lives.
pub struct Lock {
    path: PathBuf,
}

impl Lock {
    /// Takes the lock on `dir` by creating `dir/.lock`. Fails with `ErrorKind::AlreadyExists`
    /// while someone holds it.
    pub fn acquire(dir: &Path) -> io::Result<Lock> {
        let path = dir.join(".lock");
        OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&path)?;
        Ok(Lock { path })
    }
}

/// Runs `f` while holding the lock on `dir`, and returns what `f` returns.
pub fn with_lock<T>(dir: &Path, f: impl FnOnce() -> T) -> io::Result<T> {
    let _ = Lock::acquire(dir)?;
    Ok(f())
}

/// Adds `line` to the end of `dir/log.txt`, under the lock.
pub fn append(dir: &Path, line: &str) -> io::Result<()> {
    with_lock(dir, || {
        let mut log = OpenOptions::new()
            .create(true)
            .append(true)
            .open(dir.join("log.txt"))?;
        writeln!(log, "{line}")
    })?
}

/// Keeps only the last `keep` lines of `dir/log.txt`, under the lock, then appends a line saying
/// how many it removed.
pub fn compact(dir: &Path, keep: usize) -> io::Result<()> {
    let lock = Lock::acquire(dir)?;
    let path = dir.join("log.txt");
    let text = fs::read_to_string(&path)?;
    let lines: Vec<&str> = text.lines().collect();
    let removed = lines.len().saturating_sub(keep);
    let mut rest = String::new();
    for line in &lines[removed..] {
        rest.push_str(line);
        rest.push('\n');
    }
    fs::write(&path, rest)?;
    append(dir, &format!("compacted: removed {removed} lines"))
}
RS
fi
