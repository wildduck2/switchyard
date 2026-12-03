---
id: typeahead
title: "Typeahead"
summary: "A search typeahead takes a prefix and returns the most popular completions, on every keystroke, in a few milliseconds. The same job can be built two ways, and they trade the two resources that matter against each other. A trie shares prefixes, so it is small, and finds the prefix in time proportional to its length. An n-gram prefix index stores every term under every one of its prefixes, so a lookup is a single hash probe, but it pays for that speed in memory that grows with the sum of term lengths. This lesson builds both in Rust over the same dictionary, proves they return identical completions, and measures the two numbers an interview actually asks for -- query latency and index size -- instead of asserting which is faster."
minutes: 32
objectives:
  - "State what a typeahead must do: top-k popular completions of a prefix, per keystroke, in milliseconds"
  - "Build a trie that shares prefixes and completes a prefix by walking its subtree"
  - "Build an n-gram prefix index that answers a lookup with a single hash probe"
  - "Prove the two structures return identical completions over a dictionary"
  - "Measure and contrast the two that decide the design: query latency and index memory"
sources:
  - title: "System Design Interview, vol 1 -- Design a Search Autocomplete System (Chapter 13)"
    url: https://bytebytego.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Full-text search and fuzzy indexes (Chapter 4)"
    url: https://dataintensive.net/
resources:
  - title: "Trie (prefix tree)"
    url: https://en.wikipedia.org/wiki/Trie
    kind: reference
  - title: "n-gram"
    url: https://en.wikipedia.org/wiki/N-gram
    kind: reference
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

Type `ne` into a search box and a list drops down: `news`, `new york`, `netflix`. Type `t` more and
it narrows. That is a typeahead, and its job statement is tight. Given a prefix, return the **top-k
most popular completions** -- the terms that start with the prefix, ranked by how often people search
them -- and do it fast enough to redraw the dropdown on every keystroke, which means a few
milliseconds including the network. It is a read-only lookup against a mostly static dictionary of
terms and weights, and because it runs on every keystroke of every user, it is run far more often than
almost anything else in a product. That frequency is why the two numbers that define it are query
latency and the memory the index costs, and why this lesson is about measuring them.

There are two classic ways to build the index, and they are a clean illustration of a space-time
trade. A **trie** stores the dictionary as a tree of characters, so terms that share a prefix share
the path to it; `news` and `newsletter` walk the same five nodes before they diverge. Finding the node
for a prefix is a walk of one node per character, and the completions are the terms in the subtree
below it. An **n-gram prefix index** does the opposite: it precomputes, for every term, every one of
its prefixes, and stores the term under each. `news` goes into the lists for `n`, `ne`, `new`, and
`news`. A lookup is then a single hash-map probe -- no walk, no tree -- but the index holds a copy of
each term once per character of its length.

```mermaid
flowchart TB
  subgraph Trie["Trie -- shares prefixes"]
    T0(("root")) --> T1(("n"))
    T1 --> T2(("e"))
    T2 --> T3(("w"))
    T3 --> T4(("s = news"))
    T4 --> T5(("...letter"))
  end
  subgraph Ngram["n-gram index -- stores every prefix"]
    N1["'n' -> news, netflix, ..."]
    N2["'ne' -> news, netflix, ..."]
    N3["'new' -> news, new york, ..."]
    N4["'news' -> news, newsletter"]
  end
```

## The two structures, in Rust

Here is the whole library. The `Trie` holds a root node whose children are keyed by character; a node
carries an optional weight, which is `Some` exactly when a term ends there. `complete` walks the
prefix, then does a depth-first walk of the subtree to gather every term under it, sorts by weight
(descending, breaking ties lexically so the result is deterministic), and takes the top k. The
`NgramIndex` is a hash map from a prefix string to the list of `(term, weight)` pairs that start with
it; `complete` is one `get` and the same sort-and-take. Read it, then we build and measure it.

```rust
use std::collections::HashMap;

/// A node in the trie. `weight` is Some(w) when a term ends at this node.
#[derive(Default)]
pub struct TrieNode {
    children: HashMap<char, TrieNode>,
    weight: Option<u64>,
}

/// A prefix tree. Terms that share a prefix share the path to it.
#[derive(Default)]
pub struct Trie {
    root: TrieNode,
}

impl Trie {
    pub fn new() -> Trie { Trie::default() }

    /// Insert a term with a popularity weight, one node per character.
    pub fn insert(&mut self, term: &str, weight: u64) {
        let mut node = &mut self.root;
        for c in term.chars() {
            node = node.children.entry(c).or_default();
        }
        node.weight = Some(weight);
    }

    /// Total number of nodes, including the root -- a proxy for memory.
    pub fn node_count(&self) -> usize {
        fn count(n: &TrieNode) -> usize {
            1 + n.children.values().map(count).sum::<usize>()
        }
        count(&self.root)
    }

    /// Top-k completions of `prefix`, by weight descending then term ascending.
    pub fn complete(&self, prefix: &str, k: usize) -> Vec<String> {
        let mut node = &self.root;
        for c in prefix.chars() {
            match node.children.get(&c) {
                Some(n) => node = n,
                None => return Vec::new(),
            }
        }
        let mut hits: Vec<(String, u64)> = Vec::new();
        fn dfs(n: &TrieNode, acc: &mut String, hits: &mut Vec<(String, u64)>) {
            if let Some(w) = n.weight {
                hits.push((acc.clone(), w));
            }
            for (c, child) in n.children.iter() {
                acc.push(*c);
                dfs(child, acc, hits);
                acc.pop();
            }
        }
        let mut acc = prefix.to_string();
        dfs(node, &mut acc, &mut hits);
        hits.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        hits.into_iter().take(k).map(|(t, _)| t).collect()
    }
}

/// A prefix index: every term is stored under each of its prefixes.
#[derive(Default)]
pub struct NgramIndex {
    map: HashMap<String, Vec<(String, u64)>>,
}

impl NgramIndex {
    pub fn new() -> NgramIndex { NgramIndex::default() }

    /// Insert a term under every one of its prefixes.
    pub fn insert(&mut self, term: &str, weight: u64) {
        let chars: Vec<char> = term.chars().collect();
        for len in 1..=chars.len() {
            let prefix: String = chars[..len].iter().collect();
            self.map.entry(prefix).or_default().push((term.to_string(), weight));
        }
    }

    /// Total stored (prefix, term) pairs -- a proxy for memory.
    pub fn entry_count(&self) -> usize {
        self.map.values().map(|v| v.len()).sum()
    }

    /// Top-k completions of `prefix`: one hash probe, then sort and take.
    pub fn complete(&self, prefix: &str, k: usize) -> Vec<String> {
        let mut hits = match self.map.get(prefix) {
            Some(v) => v.clone(),
            None => return Vec::new(),
        };
        hits.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        hits.into_iter().take(k).map(|(t, _)| t).collect()
    }
}

/// A small dictionary of terms and popularity weights, with shared prefixes.
pub fn sample_terms() -> Vec<(&'static str, u64)> {
    vec![
        ("news", 950), ("news feed", 870), ("news today", 640), ("newsletter", 600),
        ("newspaper", 540), ("newport", 120), ("network", 900), ("networking", 500),
        ("netflix", 990), ("netflix login", 720), ("net worth", 410), ("new york", 930),
        ("new york times", 610), ("new movies", 480), ("new music", 300), ("neural network", 450),
        ("nest", 260), ("nike", 880), ("nintendo", 700), ("node js", 560),
        ("system design", 820), ("system design interview", 770), ("systemd", 340), ("symbol", 220),
        ("syntax", 310), ("synthesizer", 180), ("sydney", 520), ("search", 860),
        ("search engine", 540), ("seattle", 470),
    ]
}
```

Two decisions are worth naming. The trie's `complete` walks the whole subtree at query time to gather
candidates, which is fine for a teaching dictionary and wrong at scale -- a production trie **caches
the top-k at each node** when the dictionary is built, so a query is a walk to the prefix node and a
read of a precomputed list, with no subtree traversal at all. The n-gram index pays its memory up
front and in exchange needs no traversal ever, which is its entire appeal: the lookup is a hash probe
whose cost does not depend on how deep the prefix is. The trade is memory for traversal, and the only
honest way to choose is to measure both.

## Build it and measure

The binary builds both structures over the same dictionary, checks that they return identical
completions for a set of prefixes (they must -- same candidates, same ordering), prints the two memory
proxies, and times a batch of queries against each. Scaffold the crate and run it in release mode, so
the latency numbers are the ones you would actually ship:

```console runnable
$ mkdir -p ~/lab/typeahead/src && cd ~/lab/typeahead
$ cat > Cargo.toml <<'EOF'
[package]
name = "typeahead"
version = "0.1.0"
edition = "2021"

[dependencies]

[profile.release]
opt-level = 3
EOF
$ cat > src/lib.rs <<'EOF'
use std::collections::HashMap;

#[derive(Default)]
pub struct TrieNode {
    children: HashMap<char, TrieNode>,
    weight: Option<u64>,
}

#[derive(Default)]
pub struct Trie {
    root: TrieNode,
}

impl Trie {
    pub fn new() -> Trie { Trie::default() }

    pub fn insert(&mut self, term: &str, weight: u64) {
        let mut node = &mut self.root;
        for c in term.chars() {
            node = node.children.entry(c).or_default();
        }
        node.weight = Some(weight);
    }

    pub fn node_count(&self) -> usize {
        fn count(n: &TrieNode) -> usize {
            1 + n.children.values().map(count).sum::<usize>()
        }
        count(&self.root)
    }

    pub fn complete(&self, prefix: &str, k: usize) -> Vec<String> {
        let mut node = &self.root;
        for c in prefix.chars() {
            match node.children.get(&c) {
                Some(n) => node = n,
                None => return Vec::new(),
            }
        }
        let mut hits: Vec<(String, u64)> = Vec::new();
        fn dfs(n: &TrieNode, acc: &mut String, hits: &mut Vec<(String, u64)>) {
            if let Some(w) = n.weight {
                hits.push((acc.clone(), w));
            }
            for (c, child) in n.children.iter() {
                acc.push(*c);
                dfs(child, acc, hits);
                acc.pop();
            }
        }
        let mut acc = prefix.to_string();
        dfs(node, &mut acc, &mut hits);
        hits.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        hits.into_iter().take(k).map(|(t, _)| t).collect()
    }
}

#[derive(Default)]
pub struct NgramIndex {
    map: HashMap<String, Vec<(String, u64)>>,
}

impl NgramIndex {
    pub fn new() -> NgramIndex { NgramIndex::default() }

    pub fn insert(&mut self, term: &str, weight: u64) {
        let chars: Vec<char> = term.chars().collect();
        for len in 1..=chars.len() {
            let prefix: String = chars[..len].iter().collect();
            self.map.entry(prefix).or_default().push((term.to_string(), weight));
        }
    }

    pub fn entry_count(&self) -> usize {
        self.map.values().map(|v| v.len()).sum()
    }

    pub fn complete(&self, prefix: &str, k: usize) -> Vec<String> {
        let mut hits = match self.map.get(prefix) {
            Some(v) => v.clone(),
            None => return Vec::new(),
        };
        hits.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        hits.into_iter().take(k).map(|(t, _)| t).collect()
    }
}

pub fn sample_terms() -> Vec<(&'static str, u64)> {
    vec![
        ("news", 950), ("news feed", 870), ("news today", 640), ("newsletter", 600),
        ("newspaper", 540), ("newport", 120), ("network", 900), ("networking", 500),
        ("netflix", 990), ("netflix login", 720), ("net worth", 410), ("new york", 930),
        ("new york times", 610), ("new movies", 480), ("new music", 300), ("neural network", 450),
        ("nest", 260), ("nike", 880), ("nintendo", 700), ("node js", 560),
        ("system design", 820), ("system design interview", 770), ("systemd", 340), ("symbol", 220),
        ("syntax", 310), ("synthesizer", 180), ("sydney", 520), ("search", 860),
        ("search engine", 540), ("seattle", 470),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn two_structures_agree() {
        let terms = sample_terms();
        let mut trie = Trie::new();
        let mut ngram = NgramIndex::new();
        for (t, w) in &terms {
            trie.insert(t, *w);
            ngram.insert(t, *w);
        }
        for q in ["ne", "new", "news", "net", "s", "sy", "sys", "se"] {
            assert_eq!(trie.complete(q, 5), ngram.complete(q, 5), "mismatch on {q}");
        }
        // "new" ranks by weight: news 950, new york 930, news feed 870, news today 640, new york times 610
        assert_eq!(
            trie.complete("new", 5),
            vec!["news", "new york", "news feed", "news today", "new york times"]
        );
    }

    #[test]
    fn ngram_costs_more_memory_than_the_trie() {
        let terms = sample_terms();
        let mut trie = Trie::new();
        let mut ngram = NgramIndex::new();
        for (t, w) in &terms {
            trie.insert(t, *w);
            ngram.insert(t, *w);
        }
        assert!(ngram.entry_count() > trie.node_count());
    }
}
EOF
$ cat > src/main.rs <<'EOF'
use std::time::Instant;
use typeahead::{NgramIndex, Trie, sample_terms};

fn main() {
    let terms = sample_terms();
    let mut trie = Trie::new();
    let mut ngram = NgramIndex::new();
    for (t, w) in &terms {
        trie.insert(t, *w);
        ngram.insert(t, *w);
    }

    let queries = ["ne", "new", "news", "net", "s", "sy", "sys", "se"];
    let mut agree = true;
    for q in queries {
        if trie.complete(q, 5) != ngram.complete(q, 5) {
            agree = false;
        }
    }

    println!("terms={}", terms.len());
    println!("trie_nodes={}", trie.node_count());
    println!("ngram_entries={}", ngram.entry_count());
    println!("results_match={}", agree);

    let iters: usize = 100_000;
    let mut sink = 0usize;

    let start = Instant::now();
    for i in 0..iters {
        sink += trie.complete(queries[i % queries.len()], 5).len();
    }
    println!("trie_ns_per_query={}", start.elapsed().as_nanos() / iters as u128);

    let start = Instant::now();
    for i in 0..iters {
        sink += ngram.complete(queries[i % queries.len()], 5).len();
    }
    println!("ngram_ns_per_query={}", start.elapsed().as_nanos() / iters as u128);

    println!("checksum={}", sink);
}
EOF
$ cargo run -q --release
terms=30
trie_nodes=163
ngram_entries=271
results_match=true
trie_ns_per_query=697
ngram_ns_per_query=230
checksum=900000
```

The run prints four facts and two latencies. `results_match=true` is the one that makes the comparison
fair: the two indexes return the identical top-5 for every prefix, so any difference in their numbers
is a difference in cost for the same behaviour, not a different answer. `trie_nodes` and
`ngram_entries` are the memory proxies, and the n-gram count is larger -- it stores each term once per
character of its length, while the trie stores each distinct prefix once and shares it across every
term that has it. The two `ns_per_query` lines are the latency, and on this tiny dictionary they are
both tiny; the point is not the absolute number but the shape of how each grows, which the next lesson
drives under load.

The test binary makes the agreement a checked fact rather than a printed one:

```console runnable
$ cd ~/lab/typeahead && cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

## Which one, and when

Neither structure is the answer; the measured numbers are. On this dictionary the n-gram index is
larger in memory and its lookup is a flat hash probe, while the trie is smaller and its lookup grows
with prefix length and subtree size. Scale the dictionary to tens of millions of terms and the n-gram
index's memory -- the sum of all term lengths, copied -- becomes the thing that decides it, because it
can outgrow a node's RAM while the trie, sharing every common prefix, stays compact. That is why the
production design is usually a trie with the top-k cached at each node: it keeps the trie's small
memory and buys back the n-gram's flat lookup by precomputing the answer at build time, so a query is
a short walk and a list read. You reach that design not by preferring tries in the abstract but by
measuring both and watching which number breaks first as the dictionary grows.

```mermaid
stateDiagram-v2
  [*] --> Trie: small memory, lookup O(prefix)
  [*] --> Ngram: flat O(1) lookup, memory = sum of term lengths
  Trie --> Cached: cache top-k at each node
  Cached --> [*]: small memory AND flat lookup
  note right of Cached
    The production choice:
    the trie's memory with
    the n-gram's lookup speed.
  end note
```

## The practice: complete a prefix and prove the two agree

```task
id: xth-complete-the-trie
title: "Implement the trie's completion and prove it matches the n-gram index"
goal: |
  The crate at `/home/learner/lab/typeahead/kit` has a working `NgramIndex` and a `Trie` whose
  `insert`, `new` and `node_count` are written. The `Trie::complete` method is stubbed with `todo!()`.

  Implement `Trie::complete(prefix, k)` so it returns the top-k completions of `prefix`, ranked by
  weight descending with ties broken by the term ascending -- exactly the order `NgramIndex::complete`
  already uses. The method must:

  1. Walk the trie one node per character of the prefix; if any character has no child, return an empty
     vector (no term has that prefix).
  2. From the prefix node, gather every term in the subtree below it -- each node whose `weight` is
     `Some(w)` is a term, and the term string is the path from the root to that node.
  3. Sort the gathered `(term, weight)` pairs by weight descending, then term ascending, and return the
     first `k` term strings.

  The invariant is that your trie returns the identical completion list as the n-gram index for every
  prefix, because they index the same dictionary with the same ranking. When you are done, `cargo test`
  must pass.
folder: /home/learner/lab/typeahead/kit
setup: |
  if [ ! -e /home/learner/lab/typeahead/kit/Cargo.toml ]; then
    mkdir -p /home/learner/lab/typeahead/kit/src
    cd /home/learner/lab/typeahead/kit
    printf '[package]\nname = "typeahead"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  #[derive(Default)]
  pub struct TrieNode {
      children: HashMap<char, TrieNode>,
      weight: Option<u64>,
  }

  #[derive(Default)]
  pub struct Trie {
      root: TrieNode,
  }

  impl Trie {
      pub fn new() -> Trie { Trie::default() }

      pub fn insert(&mut self, term: &str, weight: u64) {
          let mut node = &mut self.root;
          for c in term.chars() {
              node = node.children.entry(c).or_default();
          }
          node.weight = Some(weight);
      }

      pub fn node_count(&self) -> usize {
          fn count(n: &TrieNode) -> usize {
              1 + n.children.values().map(count).sum::<usize>()
          }
          count(&self.root)
      }

      pub fn complete(&self, _prefix: &str, _k: usize) -> Vec<String> {
          todo!("walk the prefix, gather the subtree's terms, sort by weight desc then term asc, take k")
      }
  }

  #[derive(Default)]
  pub struct NgramIndex {
      map: HashMap<String, Vec<(String, u64)>>,
  }

  impl NgramIndex {
      pub fn new() -> NgramIndex { NgramIndex::default() }

      pub fn insert(&mut self, term: &str, weight: u64) {
          let chars: Vec<char> = term.chars().collect();
          for len in 1..=chars.len() {
              let prefix: String = chars[..len].iter().collect();
              self.map.entry(prefix).or_default().push((term.to_string(), weight));
          }
      }

      pub fn entry_count(&self) -> usize {
          self.map.values().map(|v| v.len()).sum()
      }

      pub fn complete(&self, prefix: &str, k: usize) -> Vec<String> {
          let mut hits = match self.map.get(prefix) {
              Some(v) => v.clone(),
              None => return Vec::new(),
          };
          hits.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
          hits.into_iter().take(k).map(|(t, _)| t).collect()
      }
  }

  pub fn sample_terms() -> Vec<(&'static str, u64)> {
      vec![
          ("news", 950), ("news feed", 870), ("news today", 640), ("newsletter", 600),
          ("newspaper", 540), ("newport", 120), ("network", 900), ("networking", 500),
          ("netflix", 990), ("netflix login", 720), ("net worth", 410), ("new york", 930),
          ("new york times", 610), ("new movies", 480), ("new music", 300), ("neural network", 450),
          ("nest", 260), ("nike", 880), ("nintendo", 700), ("node js", 560),
          ("system design", 820), ("system design interview", 770), ("systemd", 340), ("symbol", 220),
          ("syntax", 310), ("synthesizer", 180), ("sydney", 520), ("search", 860),
          ("search engine", 540), ("seattle", 470),
      ]
  }
  RS
  fi
hints:
  - "Descend like insert, but read-only: let mut node = &self.root; for c in prefix.chars() { node = node.children.get(&c)? -- return Vec::new() on a miss."
  - "Gather with a recursive dfs(node, acc, hits): push (acc.clone(), w) when weight is Some, then for each (c, child) push c onto acc, recurse, pop."
  - "Start acc as prefix.to_string() so the gathered term strings are complete, not just the suffix below the prefix node."
  - "hits.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0))) then .into_iter().take(k).map(|(t, _)| t).collect() -- the exact ranking the n-gram index uses."
checks:
  - name: "the trie returns the correct top-k and matches the n-gram index"
    run: |
      sy-test /home/learner/lab/typeahead/kit <<'RS'
      use typeahead::{NgramIndex, Trie, sample_terms};

      fn build() -> (Trie, NgramIndex) {
          let terms = sample_terms();
          let mut trie = Trie::new();
          let mut ngram = NgramIndex::new();
          for (t, w) in &terms {
              trie.insert(t, *w);
              ngram.insert(t, *w);
          }
          (trie, ngram)
      }

      #[test]
      fn new_ranks_by_weight() {
          let (trie, _) = build();
          assert_eq!(
              trie.complete("new", 5),
              vec!["news", "new york", "news feed", "news today", "new york times"]
          );
      }

      #[test]
      fn missing_prefix_is_empty() {
          let (trie, _) = build();
          assert!(trie.complete("zzz", 5).is_empty());
      }

      #[test]
      fn agrees_with_ngram_everywhere() {
          let (trie, ngram) = build();
          for q in ["ne", "new", "news", "net", "s", "sy", "sys", "se", "ni", "no"] {
              assert_eq!(trie.complete(q, 5), ngram.complete(q, 5), "mismatch on {q}");
          }
      }
      RS
    expect: ok
    timeout: 180
  - name: "the complete stub is implemented"
    run: |
      cd /home/learner/lab/typeahead/kit
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo DONE; fi
    expect: DONE
solution: |
  cd /home/learner/lab/typeahead/kit
  python3 - <<'PY'
  import re
  p = "src/lib.rs"
  s = open(p).read()
  impl = '''    pub fn complete(&self, prefix: &str, k: usize) -> Vec<String> {
          let mut node = &self.root;
          for c in prefix.chars() {
              match node.children.get(&c) {
                  Some(n) => node = n,
                  None => return Vec::new(),
              }
          }
          let mut hits: Vec<(String, u64)> = Vec::new();
          fn dfs(n: &TrieNode, acc: &mut String, hits: &mut Vec<(String, u64)>) {
              if let Some(w) = n.weight {
                  hits.push((acc.clone(), w));
              }
              for (c, child) in n.children.iter() {
                  acc.push(*c);
                  dfs(child, acc, hits);
                  acc.pop();
              }
          }
          let mut acc = prefix.to_string();
          dfs(node, &mut acc, &mut hits);
          hits.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
          hits.into_iter().take(k).map(|(t, _)| t).collect()
      }'''
  s = re.sub(r'    pub fn complete\(&self, _prefix: &str, _k: usize\) -> Vec<String> \{\n        todo!\([^\n]*\)\n    \}', impl, s)
  open(p, "w").write(s)
  PY
  cargo test -q
```

You built the two indexes, proved they do the same thing, and measured the two things that actually
decide between them -- lookup latency and memory -- rather than asserting that one is faster. That is
the move the whole module is about: the structures are a means, the measurement is the answer. The
last lesson takes the feed and this typeahead and drives them under load, so the design claim you make
about each is a number someone can check, not a box on a whiteboard.

```quiz
id: th-trie-vs-ngram
question: "A trie and an n-gram prefix index both answer top-k completions of a prefix. What is the core trade between them?"
options:
  - text: "The trie shares prefixes so it is compact but its lookup walks the tree; the n-gram index stores each term under every one of its prefixes so its lookup is a single hash probe but its memory grows with the sum of term lengths"
    correct: true
  - text: "The trie is always faster and smaller, so the n-gram index is never worth using"
    correct: false
  - text: "They return different completions, so the choice depends on which answer you want"
    correct: false
  - text: "The n-gram index is exact and the trie is approximate, trading accuracy for speed"
    correct: false
explain: "Both return the identical completions -- this lesson proves it -- so the choice is purely about cost. The trie shares the path to a common prefix across every term that has it, which keeps memory small, and pays at query time with a walk proportional to the prefix length and subtree. The n-gram index precomputes every prefix of every term, so a lookup is one hash probe regardless of depth, bought with memory equal to the sum of all term lengths. It is a space-for-traversal trade, and which side wins is a measured property of your dictionary, not a fixed fact."
```

```quiz
id: th-cached-topk
question: "Why does a production typeahead usually use a trie with the top-k cached at each node, rather than a plain trie or an n-gram index?"
options:
  - text: "It keeps the trie's small, prefix-sharing memory while buying back the n-gram index's flat lookup -- a query becomes a walk to the prefix node and a read of a precomputed list, with no subtree traversal"
    correct: true
  - text: "Caching makes the completions more accurate than either structure alone"
    correct: false
  - text: "It is the only structure that can be sharded across nodes"
    correct: false
  - text: "The cache removes the need to store the dictionary at all"
    correct: false
explain: "A plain trie is compact but traverses the subtree on every query; the n-gram index avoids traversal but costs memory that grows with the sum of term lengths and can outgrow a node's RAM at scale. Caching the top-k at each trie node takes the good half of each: the memory stays the trie's, because prefixes are still shared, and the lookup becomes flat, because the answer is precomputed and read directly after the short walk to the prefix node. The cost moves to build time, which is acceptable for a dictionary that changes far less often than it is queried."
```

```quiz
id: th-measure-not-assert
question: "The lesson prints `results_match=true` before reporting the memory and latency numbers. Why does that flag matter for the comparison?"
options:
  - text: "It confirms both indexes return the identical completions, so any difference in their memory or latency is a difference in the cost of the same behaviour, not a different answer"
    correct: true
  - text: "It proves the latency measurement is accurate to the nanosecond"
    correct: false
  - text: "It shows the dictionary loaded without errors, which is required before timing"
    correct: false
  - text: "It means the two structures used the same amount of memory"
    correct: false
explain: "Comparing the cost of two things only means something if they do the same thing. results_match=true asserts that the trie and the n-gram index return the same top-5 for every prefix, so when you then report that one uses more memory or answers faster, you are comparing two implementations of one identical behaviour. Without that check, a faster or smaller structure might simply be returning a worse answer, and the numbers would be measuring different things. Establish equal behaviour first, then compare cost."
```

```mistakes
- mistake: "Choosing a trie or an n-gram index on reputation instead of measuring both"
  fix: "They return the same completions, so the choice is entirely about cost on your dictionary. Build both, confirm they agree, then measure lookup latency and index memory. The n-gram index's memory is the sum of all term lengths copied, which can break first at scale, while the trie's walk grows with prefix depth -- let the numbers decide."
- mistake: "Walking the trie's whole subtree on every query in production"
  fix: "A query that gathers and sorts the subtree each time is fine for a small dictionary and too slow at scale. Cache the top-k at each node when the dictionary is built, so a query is a walk to the prefix node and a read of a precomputed list. The dictionary changes far less often than it is queried, so paying at build time is the right trade."
- mistake: "Comparing two structures' speed without checking they return the same answer"
  fix: "A faster structure that returns a different or worse completion is not faster at the same job. Assert that both indexes produce the identical top-k for every prefix first; only then does a latency or memory difference mean one is a cheaper way to do the same thing. Equal behaviour is the precondition for a fair cost comparison."
- mistake: "Reporting a typeahead's latency from a debug build"
  fix: "A debug build leaves bounds checks and no inlining in, so its timings can be many times slower than what you would ship. Measure in release mode -- the numbers you quote should be the ones the service actually runs, not an artifact of how you compiled the benchmark."
```
