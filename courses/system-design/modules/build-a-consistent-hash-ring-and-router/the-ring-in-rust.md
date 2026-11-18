---
id: the-ring-in-rust
title: "The ring in Rust"
summary: "The sharding part built a hash ring in Python to see the idea; this module builds the real thing in Rust, the way a store or a router would carry it, and this first lesson is the ring itself. You implement a deterministic hash, place nodes on a wrapping space, and answer the one question every read and every write asks -- who owns this key -- with a binary search that is correct, total and O(log N). The invariant you prove is not any particular assignment but that the fast lookup always agrees with the clockwise definition and that every key lands on a real node."
minutes: 32
objectives:
  - "Fold a key or a node name into a wrapping ring space with a deterministic, process-stable hash"
  - "Place nodes on the ring as a sorted vector and define ownership as the first node clockwise"
  - "Implement the owner lookup as a binary search with partition_point, and wrap it past the top of the ring"
  - "Prove the invariant: the fast lookup agrees with the clockwise definition for every key, and ownership is total"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning"
    url: https://dataintensive.net/
  - title: "Karger et al., Consistent Hashing and Random Trees (STOC 1997)"
    url: https://dl.acm.org/doi/10.1145/258533.258660
resources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://dl.acm.org/doi/10.1145/1294261.1294281
    kind: reference
    note: "Where consistent hashing met production, and the source of the virtual-node scheme the next lesson builds."
  - title: "Rust std -- slice::partition_point"
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.partition_point
    kind: reference
---

The sharding part built a hash ring once already, in a few lines of Python, to make the idea concrete:
hash nodes and keys into one circular space, and give each key to the first node clockwise. That was
the right way to meet the concept. It is not the thing a real system ships. A store that owns a billion
keys, or a router that decides where every request goes, carries the ring in the language the hot path
is written in, computes the owner millions of times a second, and cannot afford a per-process hash that
disagrees with the next machine's. This module rebuilds the ring in Rust, adds the virtual nodes that
make the load even, wraps it in a router that drives real containers, and finishes by adding a node to a
running cluster and proving only its share of keys moved. This lesson is the foundation: the ring and
the owner lookup, done properly.

Nothing about the shape of the answer changes from the Python version. A key is owned by the first node
you meet going clockwise from the key's position, the node count is nowhere in that rule, and adding a
node disturbs only the one arc next to it. What changes is that we now care about the two things a toy
can be sloppy about and a real ring cannot: the hash has to be *deterministic* across processes and
machines, and the lookup has to be *fast* and *provably correct*, because every request pays for it.

## A hash that two machines agree on

Consistent hashing only works if a client and a server independently compute the same position for the
same name without talking to each other. That makes the choice of hash function a correctness decision,
not a performance one. Rust's default hasher, the one behind `HashMap`, is seeded from a random value at
startup (`RandomState`) precisely so that an attacker cannot predict bucket collisions -- which means
the same string hashes to a different value in every process. Feed that into a ring and the client and
the server place `nodeA` at two different points and disagree about who owns a key. Fatal.

So we pick a fixed, unseeded hash and fold it into the ring space ourselves. FNV-1a is a good fit: it is
a handful of lines, needs no dependency, and is fully determined by its input, so it gives the same
answer in every process on every machine, forever. We take its 64-bit output modulo `2^32` to land in
the same `0 .. 2^32 - 1` space the Python ring used.

```mermaid
flowchart TB
  N["name or key<br/>(bytes)"] --> F["FNV-1a 64-bit<br/>(fixed, unseeded)"]
  F --> M["mod 2^32"]
  M --> P["position on the ring<br/>0 .. 2^32-1, wrapping"]
```

## Ownership as adjacency, found by binary search

Place each node's position in a vector and sort it. The owner of a key is the first node whose position
is greater than or equal to the key's position; if the key sits past the last node, it wraps around the
top of the ring to the first node. `partition_point` is exactly the primitive for this: it returns the
index of the first element for which a predicate stops holding, in `O(log N)`, over a sorted slice. Ask
for the first position that is *not* less than the key, and `% len` folds the past-the-end case back to
the first node.

We also write the owner the slow, literal way -- the node with the smallest clockwise distance -- and
keep it only to check the fast version against. That brute-force method *is* the definition; the binary
search is the optimisation, and the whole point of the lesson's proof is that the two never disagree.

```rust
//! A consistent-hash ring: nodes and keys in one wrapping space.

const RING: u64 = 1 << 32; // positions 0 .. 2^32-1, wrapping

/// FNV-1a over the bytes, folded into the ring space. Fully determined by the
/// input -- unlike the default hasher, which is seeded from RandomState -- so a
/// client and a server compute the same position for the same name, which is
/// what makes independent agreement on an owner possible.
pub fn hash(s: &str) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325; // FNV offset basis
    for b in s.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x00000100000001b3); // FNV prime
    }
    h % RING
}

/// The ring: one point per node, sorted by position.
pub struct Ring {
    points: Vec<(u64, String)>,
}

impl Ring {
    /// Build a ring from node names. Each node is hashed to one position.
    pub fn new<I, S>(nodes: I) -> Ring
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        let mut points: Vec<(u64, String)> = nodes
            .into_iter()
            .map(|n| {
                let n = n.into();
                (hash(&n), n)
            })
            .collect();
        points.sort();
        Ring { points }
    }

    /// The owner of `key`: first node clockwise from the key's position,
    /// wrapping past the top of the ring. O(log N).
    pub fn owner(&self, key: &str) -> &str {
        let p = hash(key);
        let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
        &self.points[i].1
    }

    /// The same answer the slow, literal way: the node with the smallest
    /// clockwise distance from the key. This is the definition; `owner` is the
    /// optimisation we check against it.
    pub fn owner_bruteforce(&self, key: &str) -> &str {
        let p = hash(key);
        let mut best = &self.points[0].1;
        let mut bestd = RING + 1;
        for (pos, node) in &self.points {
            let d = (pos + RING - p) % RING; // clockwise distance key -> node
            if d < bestd {
                bestd = d;
                best = node;
            }
        }
        best
    }

    pub fn len(&self) -> usize {
        self.points.len()
    }

    pub fn is_empty(&self) -> bool {
        self.points.is_empty()
    }
}
```

Two small correctness points worth slowing down on. The clockwise distance is `(pos + RING - p) % RING`:
both `pos` and `p` are below `RING`, so the sum stays well inside `u64` with no overflow, and a key that
lands exactly on a node gives distance zero, so that node owns it -- which is the behaviour the binary
search also produces, because `partition_point(|pos| pos < p)` puts the key *at* that node's index, not
past it. The second point is the wrap: when the key's position is above every node, `partition_point`
returns `len`, and `% len` sends it to index `0`, the smallest position -- the node that owns the arc
running off the top of the circle and back through zero. Those two edges are where a hand-rolled ring
usually goes wrong, and they are exactly what the brute-force cross-check catches.

## Build it and prove the invariant

Scaffold a library crate -- no dependencies, like every Rust lab in this course -- and let a test do the
proving. The property worth asserting is not that `key:42` lives on some particular node (that is just a
hash output) but that the fast `owner` agrees with `owner_bruteforce` for every key, and that every
owner it returns is one of the real nodes.

```console runnable
$ mkdir -p ~/lab/ring-rs/src && cd ~/lab/ring-rs
$ cat > Cargo.toml <<'EOF'
[package]
name = "hashring"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
const RING: u64 = 1 << 32;

pub fn hash(s: &str) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for b in s.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x00000100000001b3);
    }
    h % RING
}

pub struct Ring {
    points: Vec<(u64, String)>,
}

impl Ring {
    pub fn new<I, S>(nodes: I) -> Ring
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        let mut points: Vec<(u64, String)> =
            nodes.into_iter().map(|n| { let n = n.into(); (hash(&n), n) }).collect();
        points.sort();
        Ring { points }
    }

    pub fn owner(&self, key: &str) -> &str {
        let p = hash(key);
        let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
        &self.points[i].1
    }

    pub fn owner_bruteforce(&self, key: &str) -> &str {
        let p = hash(key);
        let mut best = &self.points[0].1;
        let mut bestd = RING + 1;
        for (pos, node) in &self.points {
            let d = (pos + RING - p) % RING;
            if d < bestd { bestd = d; best = node; }
        }
        best
    }

    pub fn len(&self) -> usize { self.points.len() }
    pub fn is_empty(&self) -> bool { self.points.is_empty() }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn fast_matches_definition_and_is_total() {
        let nodes = ["nodeA", "nodeB", "nodeC"];
        let r = Ring::new(nodes);
        let set: HashSet<&str> = nodes.iter().copied().collect();
        for i in 0..5000 {
            let k = format!("key:{i}");
            assert_eq!(r.owner(&k), r.owner_bruteforce(&k), "mismatch at {k}");
            assert!(set.contains(r.owner(&k)), "owner off the ring at {k}");
        }
    }

    #[test]
    fn hash_is_deterministic() {
        // Two independently built rings must agree -- the client/server property.
        let a = Ring::new(["nodeA", "nodeB", "nodeC"]);
        let b = Ring::new(["nodeC", "nodeA", "nodeB"]); // different order
        for i in 0..1000 {
            let k = format!("key:{i}");
            assert_eq!(a.owner(&k), b.owner(&k));
        }
    }
}
EOF
$ cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Read a few owners to see the placement is arbitrary but stable:

```console runnable
$ cd ~/lab/ring-rs
$ cat > src/main.rs <<'EOF'
use hashring::Ring;

fn main() {
    let r = Ring::new(["nodeA", "nodeB", "nodeC"]);
    for k in ["user:42", "user:1001", "cart:7", "session:xyz"] {
        println!("{k} -> {}", r.owner(k));
    }
}
EOF
$ cargo run -q
user:42 -> nodeA
user:1001 -> nodeA
cart:7 -> nodeA
session:xyz -> nodeA
```

Run it again and every key maps to the same node, because the hash is fixed and the node positions are
fixed. That reproducibility, which the deterministic-hash test pins down, is the property the next three
lessons lean on: a router and a client can compute the same owner without exchanging a message.

```quiz
id: rir-default-hasher
question: "Why does the ring use a fixed FNV-1a hash rather than Rust's default hasher (the one behind HashMap)?"
options:
  - text: "The default hasher is seeded from a random value per process, so the same name would hash to different positions in different processes, and a client and server would disagree about who owns a key"
    correct: true
  - text: "The default hasher is slower than FNV-1a, which matters on the per-request lookup path"
    correct: false
  - text: "The default hasher cannot hash strings, only integers"
    correct: false
  - text: "FNV-1a returns values already in the range 0 to 2^32, so no modulo is needed"
    correct: false
explain: "Consistent hashing depends on everyone computing the same positions without coordinating, so the hash must be fully determined by its input. Rust seeds the default hasher from RandomState at startup to defend against collision attacks, which means the same string lands in a different place in every process -- fatal for a ring, where a client and a server must independently agree on an owner. FNV-1a is unseeded and deterministic; we still take it modulo RING to fold it into the space, so range is not the reason, and speed is a distant secondary concern."
```

```quiz
id: rir-partition-point
question: "owner uses self.points.partition_point(|(pos, _)| *pos < p) % self.points.len(). What does the % len handle?"
options:
  - text: "The wrap: when the key's position is past every node, partition_point returns len, and % len sends it to index 0 -- the first node, which owns the arc running off the top of the ring back through zero"
    correct: true
  - text: "A hash collision between two nodes at the same position"
    correct: false
  - text: "Keys whose hash is negative, mapping them back into range"
    correct: false
  - text: "The case of an empty ring with no nodes"
    correct: false
explain: "partition_point returns the index of the first position not less than the key, which is the clockwise owner. When the key sits above the largest node position, there is no such index and partition_point returns len; % len folds that to 0, the smallest position, which is the node that owns the wrap-around arc. Without it the index would be out of bounds for exactly the keys past the last node. Hashes are unsigned and an empty ring is a separate precondition, so neither of those is what the modulo is for."
```

```quiz
id: rir-invariant
question: "The test asserts owner equals owner_bruteforce for 5000 keys and that each owner is a real node. Why assert that rather than that specific keys map to specific nodes?"
options:
  - text: "A specific assignment is just a hash output and tells you nothing about correctness; the invariants are that the fast lookup always computes the clockwise owner and that ownership is total -- every key resolves to exactly one real node"
    correct: true
  - text: "Specific assignments change every run, because the hash is randomly seeded"
    correct: false
  - text: "Checking specific keys would be too slow for a test"
    correct: false
  - text: "The brute-force method is the fast one, so comparing to it proves performance"
    correct: false
explain: "Which node a key lands on is an accident of the hash and asserting it would pin a meaningless value. The properties that must hold for any ring are that the O(log N) binary search agrees with the clockwise definition for every key, and that every key resolves to one of the nodes actually on the ring. The hash is deterministic, not random -- a separate test relies on that -- and owner_bruteforce is the slow definition kept only as an oracle, not the fast path."
```

## Practice

```task
id: xr-ring-owner
title: "Implement the owner lookup"
goal: |
  The crate at `/home/learner/lab/ring/hashring` is a consistent-hash ring. The deterministic `hash`
  function, the `new` constructor (which places one point per node and sorts them), `owner_bruteforce`
  (the clockwise definition, the slow way), `len` and `is_empty` are all written. One method is stubbed
  with `todo!()`: `owner`.

  Implement `owner(&self, key: &str) -> &str` as an O(log N) binary search:

  - Hash the key with `hash(key)` to get its position `p`.
  - Use `self.points.partition_point(|(pos, _)| *pos < p)` to find the index of the first node whose
    position is not less than `p`.
  - Take that index `% self.points.len()` so a key past the last node wraps to the first node, and
    return the name at that index.

  When you are done, `cargo test` must pass, including the test that checks `owner` agrees with
  `owner_bruteforce` for 5000 keys and that every owner is a real node.
folder: /home/learner/lab/ring/hashring
setup: |
  if [ ! -e /home/learner/lab/ring/hashring/Cargo.toml ]; then
    mkdir -p /home/learner/lab/ring/hashring/src
    cd /home/learner/lab/ring/hashring
    printf '[package]\nname = "hashring"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  const RING: u64 = 1 << 32;

  pub fn hash(s: &str) -> u64 {
      let mut h: u64 = 0xcbf29ce484222325;
      for b in s.bytes() {
          h ^= b as u64;
          h = h.wrapping_mul(0x00000100000001b3);
      }
      h % RING
  }

  pub struct Ring {
      points: Vec<(u64, String)>,
  }

  impl Ring {
      pub fn new<I, S>(nodes: I) -> Ring
      where
          I: IntoIterator<Item = S>,
          S: Into<String>,
      {
          let mut points: Vec<(u64, String)> =
              nodes.into_iter().map(|n| { let n = n.into(); (hash(&n), n) }).collect();
          points.sort();
          Ring { points }
      }

      pub fn owner(&self, key: &str) -> &str {
          todo!("binary search: partition_point for first pos >= hash(key), % len to wrap")
      }

      pub fn owner_bruteforce(&self, key: &str) -> &str {
          let p = hash(key);
          let mut best = &self.points[0].1;
          let mut bestd = RING + 1;
          for (pos, node) in &self.points {
              let d = (pos + RING - p) % RING;
              if d < bestd { bestd = d; best = node; }
          }
          best
      }

      pub fn len(&self) -> usize { self.points.len() }
      pub fn is_empty(&self) -> bool { self.points.is_empty() }
  }
  RS
  fi
hints:
  - "let p = hash(key); gets the position; partition_point takes a closure |(pos, _)| *pos < p and returns the index of the first point that is NOT less than p."
  - "Wrap with % self.points.len() so an index of len (key past the last node) becomes 0."
  - "Return &self.points[i].1 -- the name is the second field of the (position, name) tuple."
checks:
  - name: "owner agrees with the clockwise definition and ownership is total"
    run: |
      sy-test /home/learner/lab/ring/hashring <<'RS'
      use hashring::Ring;
      use std::collections::HashSet;

      #[test]
      fn fast_matches_definition() {
          let nodes = ["nodeA", "nodeB", "nodeC", "nodeD"];
          let r = Ring::new(nodes);
          let set: HashSet<&str> = nodes.iter().copied().collect();
          for i in 0..5000 {
              let k = format!("key:{i}");
              assert_eq!(r.owner(&k), r.owner_bruteforce(&k), "mismatch at {k}");
              assert!(set.contains(r.owner(&k)), "owner off the ring at {k}");
          }
      }

      #[test]
      fn wrap_and_exact_position() {
          // A ring of one node owns every key, including the wrap-around case.
          let r = Ring::new(["solo"]);
          assert_eq!(r.owner("anything"), "solo");
          assert_eq!(r.owner("else"), "solo");
      }
      RS
    expect: ok
    timeout: 180
  - name: "owner is implemented with a binary search, not a linear scan"
    run: |
      cd /home/learner/lab/ring/hashring
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q 'partition_point' src/lib.rs; then echo WIRED
      else echo NO_BINSEARCH; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/ring/hashring
  python3 - <<'PY'
  src = open("src/lib.rs").read()
  src = src.replace(
      '    pub fn owner(&self, key: &str) -> &str {\n'
      '        todo!("binary search: partition_point for first pos >= hash(key), % len to wrap")\n'
      '    }',
      '    pub fn owner(&self, key: &str) -> &str {\n'
      '        let p = hash(key);\n'
      '        let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();\n'
      '        &self.points[i].1\n'
      '    }')
  open("src/lib.rs", "w").write(src)
  PY
  cargo test -q
```

You have the ring and the owner lookup, deterministic and O(log N), which is enough to place a key but
not enough to place it *evenly*. Three node names drop onto three arbitrary points, and three arbitrary
points cut the circle into three arcs of wildly different sizes, so one node can own half the keys while
another owns a tenth. The next lesson fixes that with virtual nodes and proves the load spreads within a
bound you can state.

```mistakes
- mistake: "Hashing ring positions with the default hasher or Python's built-in hash()"
  fix: "Both are seeded per process, so the same name lands in a different place in every process and the client and server disagree about owners. Use a fixed, unseeded hash like FNV-1a that is fully determined by its input, folded into the ring space with a modulo."
- mistake: "Computing the clockwise distance as pos - p and letting it go negative or wrap wrong"
  fix: "Positions are unsigned and the space wraps, so write (pos + RING - p) % RING. Both values are below RING, so the sum does not overflow, a key exactly on a node gives distance zero, and the arithmetic matches what the binary search returns."
- mistake: "Forgetting the wrap and indexing out of bounds for keys past the last node"
  fix: "partition_point returns len when the key is above every position; take the result % len so it folds to index 0, the node that owns the arc over the top of the ring. The one-node ring and a key above the top are the cases that catch this."
```
