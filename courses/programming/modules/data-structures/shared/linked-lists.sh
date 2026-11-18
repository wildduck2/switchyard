# the linked-lists lesson's packages, in /home/learner/lab/data-structures
@include mk.sh
@include lib.sh
mk /home/learner/lab/data-structures/train <<'RS'
// each carriage is coupled to the one behind it, and the last one to nothing
struct Carriage {
    name: String,
    next: Option<Carriage>,
}

fn main() {
    let guard = Carriage { name: String::from("guard's van"), next: None };
    let coach = Carriage { name: String::from("coach"), next: Some(guard) };
    let engine = Carriage { name: String::from("engine"), next: Some(coach) };
    let train = Some(engine);

    let mut count = 0;
    let mut current = &train;
    while let Some(carriage) = current {
        println!("{}", carriage.name);
        count += 1;
        current = &carriage.next;
    }
    println!("{count} carriages");
}
RS
if [ ! -e /home/learner/lab/data-structures/songs/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/songs
  cat > /home/learner/lab/data-structures/songs/src/lib.rs <<'RS'
struct Node {
    song: String,
    next: Option<Box<Node>>,
}

// A playlist kept as a linked list: the head is the first song, and each song links to the next.
pub struct Playlist {
    head: Option<Box<Node>>,
}

impl Playlist {
    pub fn new() -> Playlist {
        Playlist { head: None }
    }

    // Adds a song in front of the others.
    pub fn push_front(&mut self, song: &str) {
        let old_head = self.head.take();
        self.head = Some(Box::new(Node { song: song.to_string(), next: old_head }));
    }

    // How many songs the playlist has.
    pub fn len(&self) -> usize {
        todo!("count the songs")
    }

    // Whether the playlist has this song in it.
    pub fn contains(&self, song: &str) -> bool {
        todo!("look for {song}")
    }
}
RS
fi
if [ ! -e /home/learner/lab/data-structures/turn_around/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/turn_around
  cat > /home/learner/lab/data-structures/turn_around/src/lib.rs <<'RS'
struct Node {
    song: String,
    next: Option<Box<Node>>,
}

// A playlist kept as a linked list: the head is the first song, and each song links to the next.
pub struct Playlist {
    head: Option<Box<Node>>,
}

impl Playlist {
    pub fn new() -> Playlist {
        Playlist { head: None }
    }

    // Adds a song in front of the others.
    pub fn push_front(&mut self, song: &str) {
        let old_head = self.head.take();
        self.head = Some(Box::new(Node { song: song.to_string(), next: old_head }));
    }

    // The songs from the first to the last.
    pub fn songs(&self) -> Vec<String> {
        let mut all = Vec::new();
        let mut current = &self.head;
        while let Some(node) = current {
            all.push(node.song.clone());
            current = &node.next;
        }
        all
    }

    // Turns the playlist around, so the last song becomes the first, by changing the links:
    // no song is copied and no new node is made.
    pub fn reverse(&mut self) {
        todo!("turn the links around")
    }
}
RS
fi
