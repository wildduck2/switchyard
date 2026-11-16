# the binary-search-trees lesson's packages, in /home/learner/lab/data-structures
@include mk.sh
@include lib.sh
mk /home/learner/lab/data-structures/catalogue <<'RS'
struct Node {
    key: u32,
    left: Tree,
    right: Tree,
}

// a binary search tree: smaller keys to the left, larger to the right
type Tree = Option<Box<Node>>;

fn insert(tree: &mut Tree, key: u32) {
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

// whether the shelf has the book with this catalogue number
fn contains(tree: &Tree, key: u32) -> bool {
    match tree {
        None => false,
        Some(node) => {
            if key == node.key {
                true
            } else if key < node.key {
                contains(&node.right, key)
            } else {
                contains(&node.left, key)
            }
        }
    }
}

fn main() {
    let mut shelf: Tree = None;
    for book in [50, 30, 70, 20, 40, 60, 80] {
        insert(&mut shelf, book);
    }
    for book in [50, 20, 40, 60, 80, 45] {
        if contains(&shelf, book) {
            println!("{book}: on the shelf");
        } else {
            println!("{book}: not here");
        }
    }
}
RS
if [ ! -e /home/learner/lab/data-structures/tree_tools/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/tree_tools
  cat > /home/learner/lab/data-structures/tree_tools/src/lib.rs <<'RS'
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

// Every key in the tree, smallest first.
pub fn in_order(tree: &Tree) -> Vec<u32> {
    todo!("list the keys of {tree:?}")
}

// How many nodes the longest path from the root down to a leaf has: 0 for an empty tree.
pub fn height(tree: &Tree) -> usize {
    todo!("measure {tree:?}")
}
RS
fi
