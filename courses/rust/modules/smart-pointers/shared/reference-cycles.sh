# the reference-cycles lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/clubs/src/lib.rs ]; then
  lib /home/learner/lab/crates/clubs
  cat > /home/learner/lab/crates/clubs/src/lib.rs <<'RS'
//! Clubs and the people in them.

use std::cell::RefCell;
use std::rc::Rc;

/// A club, and its members in the order they joined.
pub struct Club {
    pub name: String,
    members: RefCell<Vec<Rc<Member>>>,
}

/// A person, and the club they are in.
pub struct Member {
    pub name: String,
    club: RefCell<Option<Rc<Club>>>,
}

/// A new club named `name`, with no members.
pub fn club(name: &str) -> Rc<Club> {
    Rc::new(Club {
        name: name.to_string(),
        members: RefCell::new(Vec::new()),
    })
}

/// A new person named `name`, in no club.
pub fn member(name: &str) -> Rc<Member> {
    Rc::new(Member {
        name: name.to_string(),
        club: RefCell::new(None),
    })
}

/// Puts `member` in `club`, and takes them out of the club they were in before. Joining the
/// club they are in already changes nothing.
pub fn join(club: &Rc<Club>, member: &Rc<Member>) {
    if let Some(old) = member.club.borrow().as_ref() {
        if Rc::ptr_eq(old, club) {
            return;
        }
        old.members.borrow_mut().retain(|m| !Rc::ptr_eq(m, member));
    }
    club.members.borrow_mut().push(Rc::clone(member));
    *member.club.borrow_mut() = Some(Rc::clone(club));
}

impl Club {
    /// The members' names, in the order they joined.
    pub fn roster(&self) -> Vec<String> {
        self.members
            .borrow()
            .iter()
            .map(|m| m.name.clone())
            .collect()
    }
}

impl Member {
    /// The name of the member's club, or `None` when they are in no club.
    pub fn club_name(&self) -> Option<String> {
        self.club.borrow().as_ref().map(|c| c.name.clone())
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/folders/src/lib.rs ]; then
  lib /home/learner/lab/crates/folders
  cat > /home/learner/lab/crates/folders/src/lib.rs <<'RS'
//! A tree of folders, each of which knows the folder it is in.

use std::cell::RefCell;
use std::rc::{Rc, Weak};

/// A folder: its name, the folder it is in, and the folders in it.
pub struct Folder {
    pub name: String,
    parent: RefCell<Weak<Folder>>,
    children: RefCell<Vec<Rc<Folder>>>,
}

impl Folder {
    /// A new folder named `name`, in no folder, with nothing in it.
    pub fn new(name: &str) -> Rc<Folder> {
        Rc::new(Folder {
            name: name.to_string(),
            parent: RefCell::new(Weak::new()),
            children: RefCell::new(Vec::new()),
        })
    }

    /// Makes a folder named `name` inside `parent`, and returns it.
    pub fn make(parent: &Rc<Folder>, name: &str) -> Rc<Folder> {
        todo!()
    }

    /// The folder's path: the name of every folder from the top one down to this one, each
    /// after a `/`. A folder in no folder is `/{name}`.
    pub fn path(&self) -> String {
        todo!()
    }

    /// How many folders this one is inside.
    pub fn depth(&self) -> usize {
        todo!()
    }

    /// The names of the folders in this one, in the order they were made.
    pub fn list(&self) -> Vec<String> {
        todo!()
    }

    /// Takes the folder named `name` out of this one and returns it, in no folder now, or
    /// returns `None` when there is no such folder.
    pub fn remove(&self, name: &str) -> Option<Rc<Folder>> {
        todo!()
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/newsletter/src/lib.rs ]; then
  lib /home/learner/lab/crates/newsletter
  cat > /home/learner/lab/crates/newsletter/src/lib.rs <<'RS'
//! A newsletter that delivers to its readers' inboxes without keeping them alive.

use std::cell::RefCell;
use std::rc::{Rc, Weak};

/// A reader's inbox, shared by the reader and the newsletters they read.
pub type Inbox = Rc<RefCell<Vec<String>>>;

/// A new, empty inbox.
pub fn inbox() -> Inbox {
    Rc::new(RefCell::new(Vec::new()))
}

/// A newsletter, and the inboxes it delivers to.
pub struct Newsletter {
    title: String,
    readers: Vec<Weak<RefCell<Vec<String>>>>,
}

impl Newsletter {
    /// A newsletter named `title`, with no readers.
    pub fn new(title: &str) -> Newsletter {
        Newsletter {
            title: title.to_string(),
            readers: Vec::new(),
        }
    }

    /// Adds `inbox` to the readers, unless it is one already. The newsletter doesn't keep the
    /// inbox alive: once its reader drops it, it is no longer a reader.
    pub fn subscribe(&mut self, inbox: &Inbox) {
        todo!()
    }

    /// Takes `inbox` off the readers, and says whether it was one.
    pub fn unsubscribe(&mut self, inbox: &Inbox) -> bool {
        todo!()
    }

    /// Delivers `{title}: {text}` to every reader whose inbox still exists, forgets the ones
    /// that are gone, and returns how many it delivered to.
    pub fn publish(&mut self, text: &str) -> usize {
        todo!()
    }

    /// How many readers' inboxes still exist.
    pub fn readers(&self) -> usize {
        todo!()
    }
}
RS
fi
