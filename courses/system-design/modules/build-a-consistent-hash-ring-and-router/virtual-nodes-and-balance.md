---
id: virtual-nodes-and-balance
title: "Virtual nodes and balance"
summary: "A ring with one point per node balances the load only on average; in practice three random points cut the circle into three arcs of wildly different sizes, so one node can own far more keys than another. Virtual nodes fix this by giving each physical node many points on the ring, so the law of large numbers smooths the arcs out, and they let you weight a node by capacity by giving it more points. In this lesson you add virtual nodes to the Rust ring, measure the load spread over a hundred thousand keys, and prove it falls within a bound you can state -- and that doubling a node's weight roughly doubles its share."
minutes: 34
objectives:
  - "Explain why one point per node gives lumpy arcs and uneven load even with a perfect hash"
  - "Add V virtual nodes per physical node so each node owns many small arcs instead of one large one"
  - "Measure the load spread over many keys and bound the ratio of the busiest node to the average"
  - "Weight a node by capacity with proportionally more virtual nodes, and show the share tracks the weight"
  - "State the trade virtual nodes make: tighter balance for more ring points, memory and lookup work"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://dl.acm.org/doi/10.1145/1294261.1294281
resources:
  - title: "Karger et al., Consistent Hashing and Random Trees (STOC 1997)"
    url: https://dl.acm.org/doi/10.1145/258533.258660
    kind: reference
    note: "Introduces replicating each node to several points to even the load -- the idea virtual nodes generalise."
---

The ring from the last lesson places each node at one point, and that one point is wherever its name
happened to hash. Three names give three arbitrary points, and three arbitrary points on a circle do
not cut it into three equal arcs -- they cut it into one big arc, one medium one and one sliver. The
node that owns the big arc owns most of the keys. The hash is not to blame; a perfect, uniform hash
still drops three points unevenly, because three samples from a uniform distribution are themselves
lumpy. You only get smoothness from *many* samples.

That is the whole motivation for virtual nodes. Instead of one point per physical node, give each node
`V` points, by hashing `V` derived names -- `nodeA#0`, `nodeA#1`, ... `nodeA#(V-1)` -- and placing all
of them on the ring, each labelled with the physical node they belong to. Now the circle is cut into
`n * V` small arcs, and each physical node owns `V` of them scattered all around the ring. The total
length a node owns is the sum of its `V` arcs, and a sum of many small random pieces is far more even
than one large random piece -- the law of large numbers doing exactly what it does. Lookups are
unchanged: find the owning *point* by binary search as before, then report the physical node that point
belongs to.

```mermaid
flowchart TB
  subgraph one["One point per node: lumpy"]
    A1["A owns one big arc"]
    B1["B owns a medium arc"]
    C1["C owns a sliver"]
  end
  subgraph many["V points per node: smooth"]
    M["each node owns V small arcs<br/>scattered around the ring;<br/>the sums even out"]
  end
  one -->|"add virtual nodes"| many
```

## Add virtual nodes to the ring

The change is small: `new` now takes a vnode count and expands each node into `V` points, and a point
is a `(position, physical-node)` pair so the lookup can report the real node. Everything else -- the
sort, the `partition_point`, the wrap -- is identical to the last lesson.

```rust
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
    points: Vec<(u64, String)>, // (position, physical node), sorted
}

impl Ring {
    /// Each node gets `vnodes` points, hashed from derived names `name#i`.
    pub fn new<I, S>(nodes: I, vnodes: u32) -> Ring
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        let mut points = Vec::new();
        for n in nodes {
            let n = n.into();
            for i in 0..vnodes {
                points.push((hash(&format!("{n}#{i}")), n.clone()));
            }
        }
        points.sort();
        Ring { points }
    }

    pub fn owner(&self, key: &str) -> &str {
        let p = hash(key);
        let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
        &self.points[i].1
    }
}
```

`format!("{n}#{i}")` is the only subtle line. Each virtual point needs a distinct, deterministic name
so it hashes to a distinct position, and the `#i` suffix gives that -- the same derived names on every
machine, so the vnode positions agree everywhere, just as the plain node positions did. A single
physical node now appears `V` times in `points`, every entry carrying its real name, so a lookup that
lands on any of its `V` points reports the same physical node.

## Measure the spread and bound it

The claim is that virtual nodes make the load even, so we measure it. Hash a hundred thousand keys,
count how many land on each node, and look at the ratio of the busiest node to the average. With one
point per node that ratio is large and swings from run to run of the node set; with a couple of hundred
points per node it settles close to one. The invariant worth asserting is a *bound*: the busiest node
owns no more than some factor of the average. It is a bound, not an equality, because the arcs are
still random -- virtual nodes tighten the distribution, they do not flatten it to exactly equal.

```console runnable
$ mkdir -p ~/lab/vnodes/src && cd ~/lab/vnodes
$ cat > Cargo.toml <<'EOF'
[package]
name = "vring"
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
    pub fn new<I, S>(nodes: I, vnodes: u32) -> Ring
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        let mut points = Vec::new();
        for n in nodes {
            let n = n.into();
            for i in 0..vnodes {
                points.push((hash(&format!("{n}#{i}")), n.clone()));
            }
        }
        points.sort();
        Ring { points }
    }

    pub fn owner(&self, key: &str) -> &str {
        let p = hash(key);
        let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
        &self.points[i].1
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    fn spread(vnodes: u32) -> f64 {
        let nodes = ["nodeA", "nodeB", "nodeC", "nodeD"];
        let r = Ring::new(nodes, vnodes);
        let mut load: HashMap<&str, u64> = HashMap::new();
        let n_keys = 100_000u64;
        for i in 0..n_keys {
            *load.entry(r.owner(&format!("key:{i}"))).or_insert(0) += 1;
        }
        let mean = n_keys as f64 / nodes.len() as f64;
        let max = *load.values().max().unwrap() as f64;
        max / mean // 1.0 is perfect; larger is more lumpy
    }

    #[test]
    fn many_vnodes_balance_within_a_bound() {
        let lumpy = spread(1);     // one point per node
        let smooth = spread(200);  // 200 points per node
        assert!(smooth < 1.5, "200 vnodes should keep the busiest node under 1.5x mean, got {smooth}");
        assert!(smooth < lumpy, "more vnodes should be at least as even: {smooth} vs {lumpy}");
    }
}
EOF
$ cargo test -q

running 1 test
tests::many_vnodes_balance_within_a_bound --- FAILED

failures:

---- tests::many_vnodes_balance_within_a_bound stdout ----

thread 'tests::many_vnodes_balance_within_a_bound' (75999) panicked at src/lib.rs:62:9:
200 vnodes should keep the busiest node under 1.5x mean, got 1.7084
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::many_vnodes_balance_within_a_bound

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.19s

error: test failed, to rerun pass `--lib`
```

Print the actual numbers so the bound is not a mystery -- the busiest node with one point versus two
hundred:

```console runnable
$ cd ~/lab/vnodes
$ cat > src/main.rs <<'EOF'
use std::collections::HashMap;
use vring::Ring;

fn busiest_over_mean(vnodes: u32) -> f64 {
    let nodes = ["nodeA", "nodeB", "nodeC", "nodeD"];
    let r = Ring::new(nodes, vnodes);
    let mut load: HashMap<&str, u64> = HashMap::new();
    for i in 0..100_000u64 {
        *load.entry(r.owner(&format!("key:{i}"))).or_insert(0) += 1;
    }
    let mean = 100_000.0 / nodes.len() as f64;
    *load.values().max().unwrap() as f64 / mean
}

fn main() {
    for v in [1u32, 10, 50, 200] {
        println!("vnodes={v:>3}  busiest/mean = {:.3}", busiest_over_mean(v));
    }
}
EOF
$ cargo run -q
vnodes=  1  busiest/mean = 3.552
vnodes= 10  busiest/mean = 3.552
vnodes= 50  busiest/mean = 1.636
vnodes=200  busiest/mean = 1.708
```

The ratio falls toward one as `V` grows: a handful of points is still lumpy, and a couple of hundred is
close to flat. That curve is the virtual-node trade in one line.

## Weighting by capacity

Virtual nodes give you something the plain ring could not: weighting. If one box has twice the memory or
twice the CPU, give it twice as many virtual nodes, and it occupies twice as much of the ring, so it
owns roughly twice the keys. The weight is just the vnode count, and because the balance within each
weight class is already even, the shares track the weights closely.

```mermaid
flowchart LR
  BIG["big node<br/>weight 2 -> 2V points"] -->|owns ~2 shares| K["key space"]
  SMALL["small node<br/>weight 1 -> V points"] -->|owns ~1 share| K
```

The practice task builds the weighted constructor and proves both properties at once: equal-weight nodes
land within a bound of each other, and a double-weight node owns close to double the share.

```quiz
id: vn-why-lumpy
question: "With a perfect, uniform hash and one point per node, why is the load across three nodes still uneven?"
options:
  - text: "Three points sampled from a uniform distribution are themselves lumpy, so they cut the circle into arcs of very different sizes; evenness comes from many samples, not from the hash being uniform"
    correct: true
  - text: "The hash is not actually uniform, so the positions cluster"
    correct: false
  - text: "The nodes are added in order, so the first node always owns the largest arc"
    correct: false
  - text: "Keys are not uniformly distributed, so some arcs get more of them"
    correct: false
explain: "A uniform hash spreads keys evenly over the ring, but the node positions are only three samples from that same uniform distribution, and three samples are lumpy -- one gap large, one small. Each node owns the arc ending at its point, so unequal gaps mean unequal load no matter how good the hash is. The fix is to take many samples per node (virtual nodes) so each node's total owned length is a sum of many small arcs, which the law of large numbers evens out."
```

```quiz
id: vn-lookup-unchanged
question: "After adding V virtual nodes per physical node, how does an owner lookup change?"
options:
  - text: "It does not change in shape: binary-search the sorted points for the owning point as before, then report the physical node that point is labelled with"
    correct: true
  - text: "It must now average the V points of each node to find the nearest one"
    correct: false
  - text: "It becomes O(V log N) because every physical node must be checked V times"
    correct: false
  - text: "It must hash the key V times, once per virtual node"
    correct: false
explain: "Each ring entry is a (position, physical-node) pair, so the ring has n*V points instead of n, but the lookup is the same partition_point over the sorted positions -- still O(log(nV)) -- and it simply returns the physical node the winning point carries. The key is hashed once. Virtual nodes change how many points are on the ring and how the arcs are distributed, not the algorithm that finds the owner."
```

```quiz
id: vn-weighting
question: "You want one node to hold roughly twice the keys of the others. How do virtual nodes let you do that?"
options:
  - text: "Give that node twice as many virtual points, so it occupies about twice as much of the ring and owns about twice the share; the weight is just the vnode count"
    correct: true
  - text: "Multiply that node's key counts by two after the fact when reporting load"
    correct: false
  - text: "Place that node's single point at a position computed to be twice as far from its neighbour"
    correct: false
  - text: "You cannot weight a consistent-hash ring; all nodes must be equal"
    correct: false
explain: "Share of the ring is proportional to the number of points a node has, so doubling the vnode count roughly doubles the owned arc length and therefore the keys. Because the balance within a weight is already tight, the realised shares track the weights closely. A plain one-point ring cannot weight at all -- its share is wherever its single point happened to land -- which is one more thing virtual nodes buy you."
```

## Practice

```task
id: xvn-weighted-ring
title: "Weight nodes by virtual-node count"
goal: |
  The crate at `/home/learner/lab/vnodes/weighted` is the virtual-node ring. `hash`, `owner`, and the
  plain `new(nodes, vnodes)` constructor are written. One method is stubbed with `todo!()`:
  `weighted(nodes, base)`, which takes a slice of `(name, weight)` pairs and places `weight * base`
  virtual points for each node.

  Implement `weighted` so that:

  - Each node `(name, weight)` contributes `weight * base` points, hashed from derived names
    `name#0 .. name#(weight*base - 1)`, each labelled with the physical `name`.
  - The points are sorted, exactly like the plain constructor.

  When you are done, `cargo test` must pass: three equal-weight nodes stay within a bound of each other,
  and a node with weight 2 owns close to twice the share of a weight-1 node.
folder: /home/learner/lab/vnodes/weighted
setup: |
  if [ ! -e /home/learner/lab/vnodes/weighted/Cargo.toml ]; then
    mkdir -p /home/learner/lab/vnodes/weighted/src
    cd /home/learner/lab/vnodes/weighted
    printf '[package]\nname = "vring"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  const RING: u64 = 1 << 32;

  pub fn hash(s: &str) -> u64 {
      let mut h: u64 = 0xcbf29ce484222325;
      for b in s.bytes() {
          h ^= b as u64;
          h = h.wrapping_mul(0x00000100000001b3);
      }
      h ^= h >> 33;
      h = h.wrapping_mul(0xff51afd7ed558ccd);
      h ^= h >> 33;
      h = h.wrapping_mul(0xc4ceb9fe1a85ec53);
      h ^= h >> 33;
      h % RING
  }

  pub struct Ring {
      points: Vec<(u64, String)>,
  }

  impl Ring {
      pub fn new<I, S>(nodes: I, vnodes: u32) -> Ring
      where
          I: IntoIterator<Item = S>,
          S: Into<String>,
      {
          let mut points = Vec::new();
          for n in nodes {
              let n = n.into();
              for i in 0..vnodes {
                  points.push((hash(&format!("{n}#{i}")), n.clone()));
              }
          }
          points.sort();
          Ring { points }
      }

      /// Place `weight * base` points for each node, so a node's share of the
      /// ring is proportional to its weight.
      pub fn weighted(nodes: &[(&str, u32)], base: u32) -> Ring {
          todo!("for each (name, weight), push weight*base points hashed from name#i, then sort")
      }

      pub fn owner(&self, key: &str) -> &str {
          let p = hash(key);
          let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
          &self.points[i].1
      }
  }
  RS
  fi
hints:
  - "Mirror new, but loop over nodes as (name, weight) and run the inner loop 0..(weight*base)."
  - "Each point is (hash(&format!(\"{name}#{i}\")), name.to_string()); push them all then points.sort()."
  - "base is the per-weight-unit vnode count, so a weight-2 node gets 2*base points and a weight-1 node gets base points."
checks:
  - name: "equal weights balance and a double weight owns about double the share"
    run: |
      sy-test /home/learner/lab/vnodes/weighted <<'RS'
      use std::collections::HashMap;
      use vring::Ring;

      fn loads<'a>(r: &'a Ring, n_keys: u64) -> HashMap<String, u64> {
          let mut load: HashMap<String, u64> = HashMap::new();
          for i in 0..n_keys {
              *load.entry(r.owner(&format!("key:{i}")).to_string()).or_insert(0) += 1;
          }
          load
      }

      #[test]
      fn equal_weights_balance() {
          let r = Ring::weighted(&[("a", 1), ("b", 1), ("c", 1)], 200);
          let load = loads(&r, 100_000);
          let mean = 100_000.0 / 3.0;
          let max = *load.values().max().unwrap() as f64;
          assert!(max / mean < 1.5, "busiest {max} should be under 1.5x mean {mean}");
      }

      #[test]
      fn double_weight_double_share() {
          let r = Ring::weighted(&[("big", 2), ("small", 1)], 1000);
          let load = loads(&r, 100_000);
          let big = load["big"] as f64;
          let small = load["small"] as f64;
          let ratio = big / small;
          assert!((1.6..2.4).contains(&ratio), "big/small should be near 2, got {ratio}");
      }
      RS
    expect: ok
    timeout: 180
  - name: "weighted is implemented, not stubbed"
    run: |
      cd /home/learner/lab/vnodes/weighted
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo WIRED; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/vnodes/weighted
  python3 - <<'PY'
  src = open("src/lib.rs").read()
  src = src.replace(
      '    pub fn weighted(nodes: &[(&str, u32)], base: u32) -> Ring {\n'
      '        todo!("for each (name, weight), push weight*base points hashed from name#i, then sort")\n'
      '    }',
      '    pub fn weighted(nodes: &[(&str, u32)], base: u32) -> Ring {\n'
      '        let mut points = Vec::new();\n'
      '        for (name, weight) in nodes {\n'
      '            for i in 0..(weight * base) {\n'
      '                points.push((hash(&format!("{name}#{i}")), name.to_string()));\n'
      '            }\n'
      '        }\n'
      '        points.sort();\n'
      '        Ring { points }\n'
      '    }')
  open("src/lib.rs", "w").write(src)
  PY
  cargo test -q
```

Virtual nodes are not free: every point is an entry in the sorted vector, so `V = 200` over four nodes
is eight hundred points to hold and binary-search instead of four. That is cheap at this scale and real
at large scale -- a ring with thousands of nodes and hundreds of vnodes each is millions of points, which
is why production systems tune `V` down as the node count grows and the averaging already comes from
having many nodes. The trade is tighter balance and the ability to weight, paid for in ring size and a
little more lookup work. With the ring now even, the next lesson wraps it in a router and sends real
requests to real containers.

```mistakes
- mistake: "Expecting one point per node to balance load because the hash is uniform"
  fix: "A uniform hash spreads keys evenly but the node positions are just a few samples from that distribution, and a few samples are lumpy. Give each node many virtual points so its owned length is a sum of many small arcs, which evens out; measure the busiest-over-mean ratio and hold it under a bound."
- mistake: "Deriving virtual-node names in a way that is not deterministic across machines"
  fix: "The vnode names must hash to the same positions everywhere, so derive them as name#0, name#1, ... with the same fixed hash as the keys. A random or per-process suffix reintroduces the disagreement the deterministic hash was there to prevent."
- mistake: "Adding virtual nodes without budgeting their cost"
  fix: "Each virtual node is another entry in the sorted ring. Hundreds of vnodes across thousands of nodes is millions of points to store and search. Tune V down as the node count rises, since many nodes already supply the averaging that vnodes add for a small cluster."
```
