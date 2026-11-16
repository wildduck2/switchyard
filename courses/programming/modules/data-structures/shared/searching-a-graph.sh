# the searching-a-graph lesson's packages, in /home/learner/lab/data-structures
@include mk.sh
@include lib.sh
mk /home/learner/lab/data-structures/stops <<'RS'
use std::collections::{BTreeMap, VecDeque};

fn main() {
    let lines = [
        ("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Dale"), ("Cedar", "Elm"),
        ("Elm", "Fir"), ("Dale", "Fir"), ("Dale", "Gorse"),
    ];
    let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (a, b) in lines {
        graph.entry(a).or_insert(Vec::new()).push(b);
        graph.entry(b).or_insert(Vec::new()).push(a);
    }

    // how many stops each station is from Ash, found with a breadth-first search
    let mut stops: BTreeMap<&str, u32> = BTreeMap::new();
    let mut waiting = VecDeque::new();
    stops.insert("Ash", 0);
    waiting.push_back("Ash");

    while let Some(station) = waiting.pop_back() {
        for next in &graph[station] {
            if !stops.contains_key(next) {
                stops.insert(*next, stops[station] + 1);
                waiting.push_back(*next);
            }
        }
    }

    for (station, count) in &stops {
        println!("{station}: {count}");
    }
}
RS
if [ ! -e /home/learner/lab/data-structures/visit_order/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/visit_order
  cat > /home/learner/lab/data-structures/visit_order/src/lib.rs <<'RS'
use std::collections::BTreeMap;

// A graph maps every station to its neighbours. Both searches take a station's neighbours in
// the order of its list, and give an empty list when `start` is not in the graph.

// The stations in the order a breadth-first search from `start` visits them.
pub fn breadth_first(graph: &BTreeMap<&str, Vec<&str>>, start: &str) -> Vec<String> {
    todo!("search {graph:?} breadth-first from {start}")
}

// The stations in the order a depth-first search from `start` visits them.
pub fn depth_first(graph: &BTreeMap<&str, Vec<&str>>, start: &str) -> Vec<String> {
    todo!("search {graph:?} depth-first from {start}")
}
RS
fi
if [ ! -e /home/learner/lab/data-structures/fewest_stops/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/fewest_stops
  cat > /home/learner/lab/data-structures/fewest_stops/src/lib.rs <<'RS'
use std::collections::BTreeMap;

// A graph maps every station to its neighbours. Gives a route with the fewest stops from
// `from` to `to`, both ends included: just `[from]` when they are the same station, and None
// when either is not in the graph or `to` cannot be reached from `from`.
pub fn route(graph: &BTreeMap<&str, Vec<&str>>, from: &str, to: &str) -> Option<Vec<String>> {
    todo!("find the way from {from} to {to} in {graph:?}")
}
RS
fi
