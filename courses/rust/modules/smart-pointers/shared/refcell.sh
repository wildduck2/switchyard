# the refcell lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/budget/src/lib.rs ]; then
  lib /home/learner/lab/crates/budget
  cat > /home/learner/lab/crates/budget/src/lib.rs <<'RS'
//! A budget of calls to a paid API, shared by every part of a program that holds a `&Budget`.

/// How many calls a period allows, and how many it has used and refused so far.
pub struct Budget {
    limit: u32,
    used: u32,
    refused: u32,
}

impl Budget {
    /// A budget of `limit` calls, none used.
    pub fn new(limit: u32) -> Budget {
        Budget {
            limit,
            used: 0,
            refused: 0,
        }
    }

    /// Spends `cost` calls if that many are left, and says whether it did. A refused request
    /// spends nothing, and is counted.
    pub fn try_spend(&mut self, cost: u32) -> bool {
        if cost > self.remaining() {
            self.refused += 1;
            return false;
        }
        self.used += cost;
        true
    }

    /// How many calls are left in this period.
    pub fn remaining(&self) -> u32 {
        self.limit - self.used
    }

    /// How many requests this period refused.
    pub fn refused(&self) -> u32 {
        self.refused
    }

    /// Starts a new period, with nothing used and nothing refused, and returns how many calls the
    /// old period used.
    pub fn reset(&mut self) -> u32 {
        let used = self.used;
        self.used = 0;
        self.refused = 0;
        used
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/inventory/src/lib.rs ]; then
  lib /home/learner/lab/crates/inventory
  cat > /home/learner/lab/crates/inventory/src/lib.rs <<'RS'
//! Stock levels for a shop, shared by every till that holds a `&Inventory`.

use std::cell::RefCell;
use std::collections::HashMap;

/// Items and how many of each are in stock, with a log of every change.
#[derive(Default)]
pub struct Inventory {
    stock: RefCell<HashMap<String, u32>>,
    log: RefCell<Vec<String>>,
}

impl Inventory {
    /// An empty inventory.
    pub fn new() -> Inventory {
        Inventory::default()
    }

    /// How many of `item` are in stock: 0 for an item never added.
    pub fn count(&self, item: &str) -> u32 {
        self.stock.borrow().get(item).copied().unwrap_or(0)
    }

    /// Adds `count` of `item`, and logs `added {count} {item}, now {total}`.
    pub fn add(&self, item: &str, count: u32) {
        let mut stock = self.stock.borrow_mut();
        *stock.entry(item.to_string()).or_insert(0) += count;
        let now = self.count(item);
        self.log
            .borrow_mut()
            .push(format!("added {count} {item}, now {now}"));
    }

    /// Sells `count` of `item`, logs `sold {count} {item}, now {left}`, and returns how many are
    /// left. With fewer than `count` in stock it sells nothing, and returns an error.
    pub fn sell(&self, item: &str, count: u32) -> Result<u32, String> {
        match self.stock.borrow().get(item) {
            Some(&have) if have >= count => {
                self.stock
                    .borrow_mut()
                    .insert(item.to_string(), have - count);
            }
            Some(&have) => return Err(format!("only {have} {item} in stock")),
            None => return Err(format!("only 0 {item} in stock")),
        }
        let now = self.count(item);
        self.log
            .borrow_mut()
            .push(format!("sold {count} {item}, now {now}"));
        Ok(now)
    }

    /// Brings every item with fewer than `below` in stock up to `up_to`, which is at least
    /// `below`, adding them in the order of their names, and returns their names in that order.
    pub fn restock(&self, below: u32, up_to: u32) -> Vec<String> {
        let mut restocked = Vec::new();
        for (item, &n) in self.stock.borrow().iter() {
            if n < below {
                self.add(item, up_to - n);
                restocked.push(item.clone());
            }
        }
        restocked.sort();
        restocked
    }

    /// The log, oldest first.
    pub fn log(&self) -> Vec<String> {
        self.log.borrow().clone()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/rooms/src/lib.rs ]; then
  lib /home/learner/lab/crates/rooms
  cat > /home/learner/lab/crates/rooms/src/lib.rs <<'RS'
//! Chat rooms whose members are users shared between rooms.

use std::cell::RefCell;
use std::rc::Rc;

/// A user, shared by every room they are in.
pub type Member = Rc<RefCell<User>>;

/// A user's name, and the messages delivered to them.
pub struct User {
    pub name: String,
    pub inbox: Vec<String>,
}

/// A new user named `name`, with an empty inbox.
pub fn user(name: &str) -> Member {
    Rc::new(RefCell::new(User {
        name: name.to_string(),
        inbox: Vec::new(),
    }))
}

/// A room, and its members in the order they joined.
pub struct Room {
    name: String,
    members: Vec<Member>,
}

impl Room {
    /// An empty room named `name`.
    pub fn new(name: &str) -> Room {
        Room {
            name: name.to_string(),
            members: Vec::new(),
        }
    }

    /// Adds `member` to the room, unless that user is in it already.
    pub fn join(&mut self, member: &Member) {
        todo!()
    }

    /// Takes `member` out of the room, and says whether they were in it.
    pub fn leave(&mut self, member: &Member) -> bool {
        todo!()
    }

    /// Delivers `{room}: {sender}: {text}` to every member but the sender, and returns how many
    /// got it. A post from a user who isn't a member delivers nothing.
    pub fn post(&self, from: &Member, text: &str) -> usize {
        todo!()
    }

    /// The members' names, in the order they joined.
    pub fn members(&self) -> Vec<String> {
        todo!()
    }
}
RS
fi
