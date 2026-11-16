# the data-structures exam's packages, in /home/learner/lab/data-structures/exam
@include lib.sh
if [ ! -e /home/learner/lab/data-structures/exam/browser/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/exam/browser
  cat > /home/learner/lab/data-structures/exam/browser/src/lib.rs <<'RS'
// A web browser's history, kept on two stacks: the pages you can go back to, and the pages you
// can go forward to again after going back.
pub struct Browser {
    back: Vec<String>,
    forward: Vec<String>,
    current: String,
}

impl Browser {
    // A browser showing its home page, with nothing to go back or forward to.
    pub fn new(home: &str) -> Browser {
        Browser { back: Vec::new(), forward: Vec::new(), current: home.to_string() }
    }

    // The page on the screen.
    pub fn current(&self) -> &str {
        &self.current
    }

    // Opens a new page. The page that was on the screen can be gone back to, and the pages that
    // could be gone forward to are forgotten.
    pub fn visit(&mut self, page: &str) {
        todo!("open {page}")
    }

    // Goes back one page and gives true, or gives false and stays put when there is nothing to
    // go back to.
    pub fn back(&mut self) -> bool {
        todo!("go back")
    }

    // Goes forward one page and gives true, or gives false and stays put when there is nothing
    // to go forward to.
    pub fn forward(&mut self) -> bool {
        todo!("go forward")
    }
}
RS
fi
if [ ! -e /home/learner/lab/data-structures/exam/shelf_range/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/exam/shelf_range
  cat > /home/learner/lab/data-structures/exam/shelf_range/src/lib.rs <<'RS'
#[derive(Debug)]
pub struct Node {
    key: u32,
    left: Tree,
    right: Tree,
}

// A binary search tree: smaller keys to the left, larger to the right.
pub type Tree = Option<Box<Node>>;

// Puts `key` in its place in the tree; a key that is already there is left alone.
pub fn insert(tree: &mut Tree, key: u32) {
    match tree {
        None => *tree = Some(Box::new(Node { key, left: None, right: None })),
        Some(node) => {
            if key < node.key {
                insert(&mut node.left, key);
            } else if key > node.key {
                insert(&mut node.right, key);
            }
        }
    }
}

// The smallest key in the tree, or None for an empty tree.
pub fn smallest(tree: &Tree) -> Option<u32> {
    todo!("find the smallest key in {tree:?}")
}

// The keys from `low` to `high`, both included, smallest first.
pub fn keys_between(tree: &Tree, low: u32, high: u32) -> Vec<u32> {
    todo!("the keys from {low} to {high} in {tree:?}")
}
RS
fi
if [ ! -e /home/learner/lab/data-structures/exam/nearby/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/exam/nearby
  cat > /home/learner/lab/data-structures/exam/nearby/src/lib.rs <<'RS'
use std::collections::BTreeMap;

// A graph maps every place to its neighbours. Gives every place that can be reached from
// `start` in at most `hops` steps, `start` included, in alphabetical order; an empty list when
// `start` is not in the graph.
pub fn within(graph: &BTreeMap<&str, Vec<&str>>, start: &str, hops: u32) -> Vec<String> {
    todo!("the places within {hops} steps of {start} in {graph:?}")
}
RS
fi
