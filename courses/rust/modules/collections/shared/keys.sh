# the keys-hashing-and-ordering lesson's packages, one each in /home/learner/lab/crates
@include lib.sh
if [ ! -e /home/learner/lab/crates/contacts/src/lib.rs ]; then
  lib /home/learner/lab/crates/contacts
  cat > /home/learner/lab/crates/contacts/src/lib.rs <<'RS'
/// A contact in an address book. Two contacts are the same person when their emails match,
/// ignoring ASCII case: the name is only what the book shows.
#[derive(Debug, Clone, Hash)]
pub struct Contact {
    pub name: String,
    pub email: String,
}

impl PartialEq for Contact {
    fn eq(&self, other: &Contact) -> bool {
        self.email.eq_ignore_ascii_case(&other.email)
    }
}

impl Eq for Contact {}
RS
fi
if [ ! -e /home/learner/lab/crates/players/src/lib.rs ]; then
  lib /home/learner/lab/crates/players
  cat > /home/learner/lab/crates/players/src/lib.rs <<'RS'
/// A player on the leaderboard. Players should order the way the board lists them: the
/// highest score first, and players with the same score by name, A to Z.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Player {
    pub name: String,
    pub score: u32,
}
RS
fi
if [ ! -e /home/learner/lab/crates/samples/src/lib.rs ]; then
  lib /home/learner/lab/crates/samples
  cat > /home/learner/lab/crates/samples/src/lib.rs <<'RS'
/// An `f64` that should work as a key in any map or set: it should compare, order and hash
/// the way `f64::total_cmp` orders, so -0.0 and 0.0 are two keys and a NaN equals itself.
#[derive(Debug, Clone, Copy, PartialEq, PartialOrd)]
pub struct Total(pub f64);
RS
fi
