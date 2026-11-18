# the graphs lesson's packages, in /home/learner/lab/data-structures
@include mk.sh
@include lib.sh
mk /home/learner/lab/data-structures/friends <<'RS'
use std::collections::BTreeMap;

fn main() {
    // pairs of people who are friends; a friendship goes both ways
    let friendships = [("Ana", "Bo"), ("Ana", "Cy"), ("Bo", "Dee"), ("Cy", "Dee"), ("Dee", "Eve")];

    let mut friends: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (a, b) in friendships {
        friends.entry(a).or_insert(Vec::new()).push(b);
    }

    for (person, theirs) in &friends {
        println!("{person}: {theirs:?}");
    }
}
RS
if [ ! -e /home/learner/lab/data-structures/grid_to_list/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/grid_to_list
  cat > /home/learner/lab/data-structures/grid_to_list/src/lib.rs <<'RS'
use std::collections::BTreeMap;

// `names[i]` is the name of vertex i, and `matrix[i][j]` is true when there is an edge from
// vertex i to vertex j. Gives the same graph as an adjacency list: every vertex's name, with
// the names of the vertices its edges lead to, in the order of `names`.
pub fn to_list(names: &[&str], matrix: &[Vec<bool>]) -> BTreeMap<String, Vec<String>> {
    todo!("turn the matrix {matrix:?} for {names:?} into a list")
}
RS
fi
if [ ! -e /home/learner/lab/data-structures/route_length/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/route_length
  cat > /home/learner/lab/data-structures/route_length/src/lib.rs <<'RS'
use std::collections::BTreeMap;

// `roads` maps each town to the towns its roads lead to, with each road's length in km.
// Gives the length of the route that goes through `towns` in order, or None when two towns
// next to each other in the route have no road from the first to the second. A route of one
// town, or none, is 0 km.
pub fn route_length(roads: &BTreeMap<&str, Vec<(&str, u32)>>, towns: &[&str]) -> Option<u32> {
    todo!("measure {towns:?} on {roads:?}")
}
RS
fi
