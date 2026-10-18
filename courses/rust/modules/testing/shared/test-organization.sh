# the test-organization lesson's packages, each in /home/learner/lab/crates, made only when missing,
# so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/slug/Cargo.toml ]; then
  lib /home/learner/lab/crates/slug
  cd /home/learner/lab/crates/slug
  cat > src/lib.rs <<'RS'
//! Slugs: titles made into the last part of a URL, `Hello, World!` into `hello-world`.

/// The longest slug `slugify` makes, in bytes.
pub const MAX_LEN: usize = 30;

/// `title` as a slug: its words, cleaned by `clean_word`, joined with `-`. The words that would
/// make it longer than `MAX_LEN` are left out, from the first that doesn't fit.
pub fn slugify(title: &str) -> String {
    let mut slug = String::new();
    for word in title.split_whitespace().filter_map(clean_word) {
        let extra = if slug.is_empty() {
            word.len()
        } else {
            word.len() + 1
        };
        if slug.len() + extra > MAX_LEN {
            break;
        }
        if !slug.is_empty() {
            slug.push('-');
        }
        slug.push_str(&word);
    }
    slug
}

/// `word` in lowercase, with only its ASCII letters and digits. `None` if it has none.
fn clean_word(word: &str) -> Option<String> {
    let clean: String = word
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .map(|c| c.to_ascii_lowercase())
        .collect();
    (!clean.is_empty()).then_some(clean)
}
RS
fi
if [ ! -e /home/learner/lab/crates/tally/Cargo.toml ]; then
  lib /home/learner/lab/crates/tally
  cd /home/learner/lab/crates/tally
  cat > src/main.rs <<'RS'
use std::collections::HashMap;
use std::io::{self, Read};

/// Each word of `text`, in lowercase, with the number of times it's in `text`: the most frequent
/// first, and words as frequent in alphabetical order.
fn count_words(text: &str) -> Vec<(String, usize)> {
    let mut counts: HashMap<String, usize> = HashMap::new();
    for word in text.split_whitespace() {
        *counts.entry(word.to_lowercase()).or_insert(0) += 1;
    }
    let mut counts: Vec<(String, usize)> = counts.into_iter().collect();
    counts.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    counts
}

fn main() {
    let mut text = String::new();
    io::stdin()
        .read_to_string(&mut text)
        .expect("can't read stdin");
    for (word, count) in count_words(&text) {
        println!("{count} {word}");
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/bank/Cargo.toml ]; then
  lib /home/learner/lab/crates/bank
  cd /home/learner/lab/crates/bank
  cat > src/lib.rs <<'RS'
//! A bank account that can't go below 0.

/// An account, with its balance in cents.
#[derive(Debug, Default)]
pub struct Account {
    balance: u64,
}

/// Why a withdrawal failed.
#[derive(Debug, PartialEq, Eq)]
pub enum BankError {
    /// The account has less than the amount.
    Insufficient { balance: u64, amount: u64 },
}

impl Account {
    /// A new account, with nothing in it.
    pub fn new() -> Account {
        Account::default()
    }

    /// The balance, in cents.
    pub fn balance(&self) -> u64 {
        self.balance
    }

    /// Adds `amount` to the balance.
    pub fn deposit(&mut self, amount: u64) {
        self.balance += amount;
    }

    /// Takes `amount` from the balance, unless the balance is less.
    pub fn withdraw(&mut self, amount: u64) -> Result<(), BankError> {
        if amount > self.balance {
            return Err(BankError::Insufficient {
                balance: self.balance,
                amount,
            });
        }
        self.balance -= amount;
        Ok(())
    }
}
RS
  mkdir -p tests
  cat > tests/deposit.rs <<'RS'
use bank::Account;

fn account_with(balance: u64) -> Account {
    let mut account = Account::new();
    account.deposit(balance);
    account
}

fn assert_balance(account: &Account, expected: u64) {
    assert_eq!(account.balance(), expected, "the balance");
}

#[test]
fn adds_to_the_balance() {
    let mut account = account_with(100);
    account.deposit(50);
    assert_balance(&account, 150);
}

#[test]
fn depositing_nothing_changes_nothing() {
    let mut account = account_with(100);
    account.deposit(0);
    assert_balance(&account, 100);
}
RS
  cat > tests/withdraw.rs <<'RS'
use bank::{Account, BankError};

fn account_with(balance: u64) -> Account {
    let mut account = Account::new();
    account.deposit(balance);
    account
}

#[test]
fn takes_from_the_balance() {
    let mut account = account_with(100);
    account.withdraw(30).unwrap();
    assert_eq!(account.balance(), 70);
}

#[test]
fn can_empty_the_account() {
    let mut account = account_with(100);
    account.withdraw(100).unwrap();
    assert_eq!(account.balance(), 0);
}

#[test]
fn refuses_more_than_the_balance() {
    let mut account = account_with(100);
    assert_eq!(
        account.withdraw(101),
        Err(BankError::Insufficient {
            balance: 100,
            amount: 101
        })
    );
    assert_eq!(account.balance(), 100);
}
RS
fi
