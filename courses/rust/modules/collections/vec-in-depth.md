---
id: vec-in-depth
title: Vec in depth
summary: "A `Vec` is three numbers on the stack, a pointer, a capacity and a length, and a block of memory on the heap. Watch the block grow as you push, sometimes moving and sometimes not, and size it yourself with `with_capacity`, `reserve` and `shrink_to_fit`. Then the methods that do the everyday work: `retain` and `dedup` to remove elements, `drain`, `split_off` and `append` to move them, `sort`, `sort_by_key` and `sort_by` to order them, `binary_search` to find them in a sorted vector, and `chunks` and `windows` to walk them in groups."
minutes: 40
objectives:
  - Read a vector's pointer, capacity and length, and watch it reallocate as it grows
  - Size a vector ahead with `with_capacity` and `reserve`, and give memory back with `shrink_to_fit`
  - Remove and move elements with `retain`, `dedup`, `drain`, `truncate`, `split_off` and `append`
  - Sort with `sort`, `sort_by_key` and `sort_by`, and sort floats with `total_cmp`
  - Search a sorted vector with `binary_search`, and use its `Err` to insert in order
  - Walk a vector in groups with `chunks` and in overlapping runs with `windows`
sources:
  - title: The standard library, Vec
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
  - title: The standard library, the slice type
    url: https://doc.rust-lang.org/std/primitive.slice.html
  - title: The standard library, f64::total_cmp
    url: https://doc.rust-lang.org/std/primitive.f64.html#method.total_cmp
resources:
  - title: The standard library, Vec's guarantees
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#guarantees
    kind: reference
    note: "What a `Vec` promises about its pointer, capacity and length, when it allocates, and what it leaves unspecified, such as how it grows."
  - title: The standard library, std::collections, Performance
    url: https://doc.rust-lang.org/std/collections/index.html#performance
    kind: reference
    note: "The cost of `push`, `insert`, `remove` and indexing for `Vec` and the other sequences, side by side."
---

## Three numbers and a block

A vector has two parts: a small value on the stack, and the elements in a block of memory on the heap.

```console runnable
$ cat src/main.rs
fn main() {
    println!("a Vec<i32> is {} bytes", size_of::<Vec<i32>>());
    println!("a Vec<String> is {} bytes", size_of::<Vec<String>>());
    let v = vec![1, 2, 3];
    println!(
        "ptr {:p} capacity {} len {}",
        v.as_ptr(),
        v.capacity(),
        v.len()
    );
}
$ cargo run -q
a Vec<i32> is 24 bytes
a Vec<String> is 24 bytes
ptr 0xaaaaf2597d50 capacity 3 len 3
```

- `size_of::<Vec<i32>>()` is the size of the part on the stack, 24 bytes: three numbers of 8 bytes on a 64-bit machine. A `Vec<String>` is 24 bytes too. The elements are on the heap, so the element type doesn't change it. `size_of` is in the prelude, from the preludes lesson.
- The std docs: "Most fundamentally, Vec is and always will be a (pointer, capacity, length) triplet. No more, no less." The pointer leads to the first element, the capacity is how many elements the block has room for, and the length is how many it holds.
- `{:p}` prints a pointer as an address, and `as_ptr()` returns the pointer to the first element. `0xaaab0f2ded50` is where the block is in this run; the address changes from run to run.
- These are the same three fields as a `String` in the ownership lessons. A `String` keeps its text in a `Vec<u8>`, which the next lesson opens up.

## Watching it grow

Push 17 numbers into an empty vector, and print a line whenever the capacity changes:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v: Vec<i32> = Vec::new();
    let mut cap = v.capacity();
    let mut ptr = v.as_ptr();
    println!("len  0 capacity {cap:2}");
    for i in 1..=17 {
        v.push(i);
        if v.capacity() != cap {
            let moved = v.as_ptr() != ptr;
            cap = v.capacity();
            ptr = v.as_ptr();
            println!("len {:2} capacity {cap:2} moved {moved}", v.len());
        }
    }
}
$ cargo run -q
len  0 capacity  0
len  1 capacity  4 moved true
len  5 capacity  8 moved false
len  9 capacity 16 moved false
len 17 capacity 32 moved false
```

- `cap` and `ptr` remember the capacity and the pointer, and after each push the `if` compares. `moved` is `true` when the pointer changed, that is, when the elements now live in a different block.
- `Vec::new()` has capacity 0 and no block. The first push allocated room for 4, and each time the block filled up, the capacity doubled: 8, 16, 32. 17 pushes, 4 allocations. The std docs don't promise this pattern: "Vec does not guarantee any particular growth strategy when reallocating when full", only that "Whatever strategy is used will of course guarantee O(1) amortized push". Doubling is what makes that true: most pushes find room, and the rare one that doesn't pays for copying the elements.
- `moved true` for the first block, then `false` three times. Growing doesn't always move the elements: when the memory right after the block is free, the allocator makes the block longer where it is. Nothing else in this program asked for memory, so there was always room.

The same program with a second vector that grows alongside, taking the memory after the first one's block:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v: Vec<i32> = Vec::new();
    let mut other: Vec<i32> = Vec::new();
    let mut cap = v.capacity();
    let mut ptr = v.as_ptr();
    for i in 1..=17 {
        v.push(i);
        other.push(i);
        if v.capacity() != cap {
            let moved = v.as_ptr() != ptr;
            cap = v.capacity();
            ptr = v.as_ptr();
            println!("len {:2} capacity {cap:2} moved {moved}", v.len());
        }
    }
    println!("other has {} too", other.len());
}
$ cargo run -q
len  1 capacity  4 moved true
len  5 capacity  8 moved true
len  9 capacity 16 moved true
len 17 capacity 32 moved false
other has 17 too
```

- Now three of the four growths moved: the memory after the block was taken by `other`, so the allocator gave out a new block, the elements were copied there, and the old block was freed. The fourth found room after all.
- You can't tell ahead of time which push moves the elements. This is why the borrow checker refuses every push while a reference into the vector is alive, from the last lesson.

```diagram vec-growth
`v.push(5)` on a full `Vec<i32>` of capacity 4: a block with room for 8, the four elements copied over, the old block freed, and `v`'s pointer, length and capacity updated. When the memory after the old block is free, it grows in place instead.
```

## Room ahead of time

When you know how many elements are coming, ask for the room once:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v: Vec<i32> = Vec::with_capacity(10);
    println!("len {} capacity {}", v.len(), v.capacity());
    for i in 0..10 {
        v.push(i);
    }
    println!("len {} capacity {}", v.len(), v.capacity());
    v.push(10);
    println!("len {} capacity {}", v.len(), v.capacity());
}
$ cargo run -q
len 0 capacity 10
len 10 capacity 10
len 11 capacity 20
```

- `Vec::with_capacity(10)` makes an empty vector, length 0, with a block for 10. The std docs: "The vector will be able to hold at least capacity elements without reallocating."
- Ten pushes fit, so nothing reallocates. The eleventh doesn't fit, and the capacity doubles to 20.
- The std docs advise it: "it is recommended to use Vec::with_capacity whenever possible to specify how big the vector is expected to get."

For a vector that already exists, `reserve` asks for room, and other methods give room back:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3];
    v.reserve(1);
    println!("reserve(1): len {} capacity {}", v.len(), v.capacity());
    let mut w = vec![1, 2, 3];
    w.reserve_exact(1);
    println!(
        "reserve_exact(1): len {} capacity {}",
        w.len(),
        w.capacity()
    );
    v.reserve(2);
    println!(
        "reserve(2) again: len {} capacity {}",
        v.len(),
        v.capacity()
    );
    v.truncate(1);
    println!("truncate(1): {v:?} capacity {}", v.capacity());
    v.shrink_to_fit();
    println!("shrink_to_fit: {v:?} capacity {}", v.capacity());
    w.clear();
    println!("clear: {w:?} capacity {}", w.capacity());
}
$ cargo run -q
reserve(1): len 3 capacity 6
reserve_exact(1): len 3 capacity 4
reserve(2) again: len 3 capacity 6
truncate(1): [1] capacity 6
shrink_to_fit: [1] capacity 1
clear: [] capacity 4
```

- `v.reserve(1)` on a full vector of 3 asks for room for at least 1 more. The std docs: "The collection may reserve more space to speculatively avoid frequent reallocations." It took 6, double.
- `w.reserve_exact(1)` took exactly 4: it "will not deliberately over-allocate".
- `v.reserve(2)` with capacity 6 and length 3 has room already, so it "Does nothing if capacity is already sufficient."
- `truncate(1)` keeps the first element and drops the rest. The capacity stays 6: removing elements never gives memory back by itself.
- `shrink_to_fit` does: the capacity goes down to the length, 1. Use it on a vector that was big once and will stay small.
- `clear` removes every element, and the docs: "Note that this method has no effect on the allocated capacity of the vector." `w` keeps its 4, ready to be filled again without allocating.

## Removing what you don't want

```console runnable
$ cat src/main.rs
fn main() {
    let mut scores = vec![72, 35, 88, 41, 95];
    scores.retain(|&s| s >= 50);
    println!("{scores:?}");
    let mut names = vec![String::from("ana"), String::new(), String::from("bo")];
    names.retain(|name| !name.is_empty());
    println!("{names:?}");
}
$ cargo run -q
[72, 88, 95]
["ana", "bo"]
```

- `retain` keeps the elements for which a test is true and removes the rest. The test is a closure, `|&s| s >= 50`: a small function written in place, with its parameter between the bars. [[closures-and-iterators]] covers closures; here it is enough that `retain` calls it once per element.
- `retain` passes each element by reference. `&s` as the parameter takes the number out of the reference, as `&item` did in the slices lesson's `first_word`, so `s` is an `i32`.
- 35 and 41 are gone, and the rest keep their order. The std docs: "This method operates in place, visiting each element exactly once in the original order, and preserves the order of the retained elements."
- On the `String`s, `name` is a `&String`, and the empty one is removed.

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![3, 1, 3, 3, 2, 1, 1];
    v.dedup();
    println!("dedup: {v:?}");
    v.sort();
    println!("sort: {v:?}");
    v.dedup();
    println!("dedup again: {v:?}");
}
$ cargo run -q
dedup: [3, 1, 3, 2, 1]
sort: [1, 1, 2, 3, 3]
dedup again: [1, 2, 3]
```

- `dedup` "Removes consecutive repeated elements": only equal neighbors. In `[3, 1, 3, 3, 2, 1, 1]`, the two `3, 3` become one `3`, and so do the two `1, 1`. The first `3` and the first `1` stay, since their neighbors differ.
- After `sort`, equal elements are next to each other, so `dedup` removes every repeat: "If the vector is sorted, this removes all duplicates."

## Moving elements out and in

```console runnable
$ cat src/main.rs
fn main() {
    let mut queue = vec!["a", "b", "c", "d", "e"];
    let first_two: Vec<&str> = queue.drain(..2).collect();
    println!("{first_two:?} {queue:?}");
    for item in queue.drain(..) {
        println!("took {item}");
    }
    println!("{queue:?} capacity {}", queue.capacity());
}
$ cargo run -q
["a", "b"] ["c", "d", "e"]
took c
took d
took e
[] capacity 5
```

- `drain(..2)` removes the elements in the range `..2`, indexes 0 and 1, and returns an iterator over them. `.collect()` gathers what an iterator hands out into a new collection, here the `Vec<&str>` that the annotation names. The vector keeps the rest, `["c", "d", "e"]`.
- `drain(..)` is every element, and the `for` loop takes them one by one, by value. The vector ends up empty, with its capacity of 5 kept.
- While the iterator exists, it borrows the vector mutably: "The returned iterator keeps a mutable borrow on the vector". And the removal happens even if you don't use every element: "If the iterator is dropped before being fully consumed, it drops the remaining removed elements."

```console runnable
$ cat src/main.rs
fn main() {
    let mut a = vec![1, 2, 3, 4, 5];
    let b = a.split_off(3);
    println!("{a:?} {b:?}");
    a.extend([8, 9]);
    println!("{a:?}");
    let mut c = vec![7, 7];
    a.append(&mut c);
    println!("{a:?} {c:?}");
}
$ cargo run -q
[1, 2, 3] [4, 5]
[1, 2, 3, 8, 9]
[1, 2, 3, 8, 9, 7, 7] []
```

- `a.split_off(3)` cuts the vector at index 3. The std docs: "Returns a newly allocated vector containing the elements in the range [at, len). After the call, the original vector will be left containing the elements [0, at) with its previous capacity unchanged." So `a` is `[1, 2, 3]` and `b` is `[4, 5]`.
- `extend([8, 9])` pushes every element of something you can loop over, here an array.
- `a.append(&mut c)` "Moves all the elements of other into self, leaving other empty". It takes `&mut c` because it changes `c` as well.

## Sorting

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![5, 3, 8, 1];
    v.sort();
    println!("{v:?}");
    v.reverse();
    println!("{v:?}");
    let mut words = vec!["pear", "fig", "banana", "kiwi"];
    words.sort();
    println!("{words:?}");
    words.sort_by_key(|w| w.len());
    println!("{words:?}");
    words.sort_by(|a, b| b.cmp(a));
    println!("{words:?}");
}
$ cargo run -q
[1, 3, 5, 8]
[8, 5, 3, 1]
["banana", "fig", "kiwi", "pear"]
["fig", "kiwi", "pear", "banana"]
["pear", "kiwi", "fig", "banana"]
```

- `sort` puts the elements in ascending order, in place. `reverse` turns the order around.
- On `&str`s, `sort` compares the text, so the words come out in alphabetical order.
- `sort_by_key(|w| w.len())` sorts by the key the closure returns, here the length: `fig` is 3, `kiwi` and `pear` are 4, `banana` is 6. `kiwi` stays before `pear` because `sort` and `sort_by_key` are stable: "This sort is stable (i.e., does not reorder equal elements)". The words were in alphabetical order before, so words of the same length still are.
- `sort_by(|a, b| b.cmp(a))` sorts with a closure that compares two elements and returns an `Ordering`, `Less`, `Equal` or `Greater`, the type from the guessing game. `a.cmp(b)` would be ascending; `b.cmp(a)` reverses it.
- Each has an unstable version, `sort_unstable`, `sort_unstable_by_key` and `sort_unstable_by`: it "may reorder equal elements", and the std docs prefer it when that doesn't matter, "because it is generally faster than stable sorting and it doesn't allocate auxiliary memory." For numbers, where equal elements can't be told apart, both give the same result.

Sort some temperatures:

```console runnable
$ cat src/main.rs
fn main() {
    let mut temps = vec![21.5, -3.0, 14.2];
    temps.sort();
    println!("{temps:?}");
}
$ cargo build -q
error[E0277]: the trait bound `{float}: Ord` is not satisfied
   --> src/main.rs:3:11
    |
  3 |     temps.sort();
    |           ^^^^ the trait `Ord` is not implemented for `{float}`
    |
    = help: the following other types implement trait `Ord`:
              i128
              i16
              i32
              i64
              i8
              isize
              u128
              u16
            and 4 others
note: required by a bound in `slice::<impl [T]>::sort`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/slice.rs:133:12
    |
131 |     pub fn sort(&mut self)
    |            ---- required by a bound in this associated function
132 |     where
133 |         T: Ord,
    |            ^^^ required by this bound in `slice::<impl [T]>::sort`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html): `the trait bound {float}: Ord is not satisfied`. The note shows why: `sort` is declared with `where T: Ord`, so it only sorts types that are `Ord`, where any two values can be put in order.
- Floats aren't `Ord`. `NaN`, not a number, is a float value that is neither less than, equal to, nor greater than anything, itself included, so floats only have the weaker `PartialOrd`. The help lists the integer types, which are `Ord`.
- `{float}` is a float literal whose type isn't settled yet, `f32` or `f64`.

Floats have `total_cmp`, a comparison that does order every value, but it needs the type settled:

```console runnable
$ cat src/main.rs
fn main() {
    let mut temps = vec![21.5, -3.0, 14.2];
    temps.sort_by(|a, b| a.total_cmp(b));
    println!("{temps:?}");
}
$ cargo build -q
error[E0599]: no method named `total_cmp` found for reference `&{float}` in the current scope
 --> src/main.rs:3:28
  |
3 |     temps.sort_by(|a, b| a.total_cmp(b));
  |                            ^^^^^^^^^
  |
help: there is a method `partial_cmp` with a similar name
  |
3 -     temps.sort_by(|a, b| a.total_cmp(b));
3 +     temps.sort_by(|a, b| a.partial_cmp(b));
  |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html): `no method named total_cmp found for reference &{float}`. `f32` and `f64` each have a `total_cmp`, and the compiler can't pick one before it knows the type.
- The help offers `partial_cmp`, a method with a similar name. It compiles with neither type:

```console runnable
$ cat src/main.rs
fn main() {
    let mut temps: Vec<f64> = vec![21.5, -3.0, 14.2];
    temps.sort_by(|a, b| a.partial_cmp(b));
    println!("{temps:?}");
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:3:26
  |
3 |     temps.sort_by(|a, b| a.partial_cmp(b));
  |                          ^^^^^^^^^^^^^^^^ expected `Ordering`, found `Option<Ordering>`
  |
  = note: expected enum `Ordering`
             found enum `Option<Ordering>`
help: consider using `Option::expect` to unwrap the `Option<std::cmp::Ordering>` value, panicking if the value is an `Option::None`
  |
3 |     temps.sort_by(|a, b| a.partial_cmp(b).expect("REASON"));
  |                                          +++++++++++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html): `expected Ordering, found Option<Ordering>`. `partial_cmp` returns `None` when it can't order the two, as with a NaN, and `sort_by` needs an answer every time. The help's `.expect("REASON")` would compile, and panic on the first NaN.

With the type written down, `total_cmp` works:

```console runnable
$ cat src/main.rs
fn main() {
    let mut temps: Vec<f64> = vec![21.5, -3.0, 14.2, f64::NAN, 0.0, -0.0];
    temps.sort_by(|a, b| a.total_cmp(b));
    println!("{temps:?}");
}
$ cargo run -q
[-3.0, -0.0, 0.0, 14.2, 21.5, NaN]
```

- `Vec<f64>` settles the type. `f64::NAN` is the NaN value, and `-0.0` is negative zero, which `==` treats as equal to `0.0`.
- `total_cmp` orders every `f64`, with negative zero before positive zero and NaN at the end, from the std docs' list: "negative numbers, negative subnormal numbers, negative zero, positive zero, positive subnormal numbers, positive numbers, positive infinity, positive signaling NaN, positive quiet NaN." And: "they consider negative and positive zero equal, while total_cmp doesn't."

## Searching a sorted vector

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![10, 20, 30, 40];
    println!("{:?}", v.binary_search(&30));
    println!("{:?}", v.binary_search(&25));
    println!("{:?}", v.binary_search(&99));
    let at = match v.binary_search(&25) {
        Ok(i) | Err(i) => i,
    };
    v.insert(at, 25);
    println!("{v:?}");
    println!("{} {:?}", v.contains(&40), v.iter().position(|&x| x == 40));
}
$ cargo run -q
Ok(2)
Err(2)
Err(4)
[10, 20, 25, 30, 40]
true Some(4)
```

- `binary_search(&30)` returns `Ok(2)`: 30 is at index 2. It looks at the middle element, then the half that can hold the value, and so on, so a million sorted elements take about 20 comparisons.
- `binary_search(&25)` returns `Err(2)`. The std docs: "If the value is not found then Result::Err is returned, containing the index where a matching element could be inserted while maintaining sorted order." 25 belongs between 20 and 30, at index 2. 99 belongs at the end, index 4.
- `Ok(i) | Err(i) => i` is an or-pattern from the patterns lessons, with `i` bound on both sides: either way, `i` is where 25 goes. `insert(at, 25)` puts it there, and the vector is still sorted.
- `contains` and `iter().position(…)` look at each element in turn, so they work on unsorted vectors too, at the cost of checking every element. `position` takes a closure, like `retain`, and returns `Some` with the index of the first element it accepts.

The catch is that the vector must be sorted:

```console runnable
$ cat src/main.rs
fn main() {
    let unsorted = vec![40, 10, 30, 20];
    println!("{:?}", unsorted.binary_search(&10));
    println!("{:?}", unsorted.binary_search(&40));
}
$ cargo run -q
Ok(1)
Err(4)
```

- The std docs: "If the slice is not sorted, the returned result is unspecified and meaningless." 10 was found, by luck. 40 is at index 0, and the search said it isn't there, `Err(4)`. No error and no panic, just a wrong answer.

## Chunks and windows

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2, 3, 4, 5, 6, 7];
    for chunk in v.chunks(3) {
        println!("chunk {chunk:?}");
    }
    let exact = v.chunks_exact(3);
    println!("left over {:?}", exact.remainder());
    for pair in v.windows(2) {
        print!("{pair:?} ");
    }
    println!();
}
$ cargo run -q
chunk [1, 2, 3]
chunk [4, 5, 6]
chunk [7]
left over [7]
[1, 2] [2, 3] [3, 4] [4, 5] [5, 6] [6, 7] 
```

- `chunks(3)` hands out slices of 3 elements that don't overlap: `[1, 2, 3]`, `[4, 5, 6]`, then `[7]`. The std docs: "If chunk_size does not divide the length of the slice, then the last chunk will not have length chunk_size."
- `chunks_exact(3)` hands out only full chunks, and keeps the leftover elements for `remainder()`: `[7]`.
- `windows(2)` hands out every run of 2 neighbors, overlapping: `[1, 2]`, `[2, 3]` and so on, 6 windows from 7 elements. "If the slice is shorter than size, the iterator returns no values."
- `print!` prints without a newline, so the windows share one line, and `println!()` ends it.

Windows of 2 compare each element with the one before it:

```console runnable
$ cat src/main.rs
fn main() {
    let readings = [12, 15, 15, 11, 18];
    for pair in readings.windows(2) {
        let change = pair[1] - pair[0];
        println!("{} -> {}: {change:+}", pair[0], pair[1]);
    }
}
$ cargo run -q
12 -> 15: +3
15 -> 15: +0
15 -> 11: -4
11 -> 18: +7
```

- `pair[1] - pair[0]` is the change from one reading to the next. `{change:+}` prints the sign of positive numbers too, `+3` and `+0`.
- `readings` is an array, not a vector: `windows` and `chunks` work on any slice.

## Slice methods

```console runnable
$ cat src/main.rs
fn total(values: &[i32]) -> i32 {
    let mut sum = 0;
    for value in values {
        sum += value;
    }
    sum
}

fn main() {
    let v = vec![1, 2, 3, 4];
    println!("{} {} {}", total(&v), total(&v[1..3]), total(&[10, 20]));
    println!("{:?} {:?}", v.first(), v.split_first());
}
$ cargo run -q
10 5 30
Some(1) Some((1, [2, 3, 4]))
```

- `total` takes a `&[i32]`, a slice, and gets a whole vector, part of a vector and an array, as in the slices lesson.
- `sort`, `binary_search`, `chunks`, `windows`, `contains`, `first` and `split_first` are all methods of slices. A `Vec` has them because it dereferences to a slice of its elements: its std page lists them under "Methods from Deref<Target = [T]>". `split_first` returns the first element and a slice of the rest, `Some((1, [2, 3, 4]))`, or `None` for an empty slice.
- The methods that change the length, `push`, `insert`, `retain`, `dedup`, `drain`, `truncate`, `split_off` and `append`, belong to `Vec` itself: a slice can change its elements but never its length.

## Check yourself

```quiz
id: capacity-and-len
question: "After `let mut v = Vec::with_capacity(10); v.push(1);`, what are `v.len()` and `v.capacity()`?"
options:
  - text: "1 and 10"
    correct: true
  - text: "10 and 10"
    why: "`with_capacity` makes room; it doesn't add elements. The length counts elements."
  - text: "1 and 1"
    why: "The block was made with room for 10, and a push that fits doesn't change it."
explain: "The length is how many elements there are, the capacity how many fit before the vector must reallocate."
```

```quiz
id: clear-keeps-memory
question: "A vector holds a million elements. What does `v.clear()` do to its heap block?"
options:
  - text: "Nothing: the length becomes 0 and the block stays, with room for a million"
    correct: true
  - text: "It frees the block, so the capacity is 0"
    why: "`clear` has no effect on the capacity. `shrink_to_fit` after it would give the memory back."
  - text: "It shrinks the block to the default capacity of 4"
    why: "No method shrinks the block unless asked, with `shrink_to_fit` or `shrink_to`."
explain: "Clearing and refilling a vector reuses its block, which saves allocations; `shrink_to_fit` gives the memory back."
```

```quiz
id: dedup-neighbors
question: "What is `v` after `let mut v = vec![2, 1, 2, 2]; v.dedup();`?"
options:
  - text: "`[2, 1, 2]`"
    correct: true
  - text: "`[2, 1]`"
    why: "`dedup` only removes repeats that are next to each other; the first `2` stays."
  - text: "`[1, 2]`"
    why: "`dedup` doesn't sort. Sort first, then `dedup`, to remove every repeat."
explain: "Only consecutive equal elements collapse into one."
```

```quiz
id: binary-search-err
question: "What does `vec![10, 20, 30].binary_search(&15)` return?"
options:
  - text: "`Err(1)`"
    correct: true
  - text: "`None`"
    why: "`binary_search` returns a `Result`: `Ok` with the index of a match, or `Err` with where the value would go."
  - text: "`Err(0)`"
    why: "15 would go after 10, at index 1."
explain: "`Err` holds the index where the value could be inserted with the vector still sorted."
```

```quiz
id: stable-sort
question: "`words` is `[\"bb\", \"a\", \"cc\"]`. What is it after `words.sort_by_key(|w| w.len())`?"
options:
  - text: "`[\"a\", \"bb\", \"cc\"]`"
    correct: true
  - text: "`[\"a\", \"cc\", \"bb\"]`"
    why: "`sort_by_key` is stable: `bb` and `cc` have the same key, so they keep their order."
  - text: "`[\"bb\", \"cc\", \"a\"]`"
    why: "Sorting is ascending: the shortest key comes first."
explain: "A stable sort never reorders elements whose keys are equal."
```

```quiz
id: float-sort
question: "Why does `let mut t: Vec<f64> = vec![1.5, 0.5]; t.sort();` fail to compile?"
options:
  - text: "`f64` isn't `Ord`, because NaN can't be put in order with other values"
    correct: true
  - text: "`sort` only sorts integers"
    why: "`sort` sorts any `Ord` type: integers, `char`s, strings, and more."
  - text: "The vector needs `with_capacity` before it can be sorted"
    why: "Capacity has nothing to do with sorting; the element type must be `Ord`."
explain: "Sort floats with `t.sort_by(|a, b| a.total_cmp(b))`."
```

```quiz
id: windows-count
question: "How many windows does `[1, 2, 3, 4].windows(3)` hand out?"
options:
  - text: "2: `[1, 2, 3]` and `[2, 3, 4]`"
    correct: true
  - text: "1: `[1, 2, 3]`, and the 4 is left over"
    why: "That is `chunks_exact(3)`. Windows overlap, so each one starts one element later."
  - text: "4, one per element"
    why: "A window needs 3 elements, so it can't start at the last two."
explain: "A slice of length n has n - size + 1 windows of size `size`, and none when it is shorter than `size`."
```

```command
id: explain-e0277
question: Print rustc's full explanation of E0277, a type that doesn't implement a trait a function needs.
accept: [rustc --explain E0277]
pattern: '^rustc --explain E0277$'
placeholder: rustc …
```

## Practice

```task
id: reserve-up-front
title: Make room up front
goal: |
  `~/lab/crates/buffer` pushes 1000 ids into a vector and counts how many times its capacity changed: it prints `1000 ids, 9 growths`. Give the vector room for 1000 ids when it is made, so that it never grows: the program must print `1000 ids, 0 growths`. Don't change the loop.
hints:
  - "`Vec::new()` starts with capacity 0, so the first push already grows it."
  - "`Vec::with_capacity(n)` makes an empty vector with room for `n` elements."
  - "`let mut ids = Vec::with_capacity(1000);`"
folder: /home/learner/lab/crates/buffer
setup: |
  @include shared/vec-depth.sh
checks:
  - name: cargo run counts no growths
    run: sy-run /home/learner/lab/crates/buffer
    expect: "1000 ids, 0 growths"
  - name: the vector is made with room, once
    run: grep -c -E 'with_capacity|reserve' /home/learner/lab/crates/buffer/src/main.rs
    expect: "1"
  - name: the loop still pushes every id
    run: grep -c 'ids.push(id);' /home/learner/lab/crates/buffer/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/buffer
    expect: ok
solution: |
  cd /home/learner/lab/crates/buffer
  sed -i 's/let mut ids = Vec::new();/let mut ids = Vec::with_capacity(1000);/' src/main.rs
  cargo build
```

```task
id: insert-in-order
title: Insert in order
goal: |
  `~/lab/crates/leaderboard` is a library with one function left as `todo!()`: `insert_sorted` puts a score into a board that is sorted from lowest to highest, so that the board stays sorted. Write it with `binary_search`, which finds where the score goes, and `insert`, without sorting the board again.
hints:
  - "`board.binary_search(&score)` returns `Ok(i)` when the score is already there and `Err(i)` when it isn't; either way, `i` is a place where it can go."
  - "`let at = match board.binary_search(&score) { Ok(i) | Err(i) => i };`"
  - "Then `board.insert(at, score);`"
folder: /home/learner/lab/crates/leaderboard
setup: |
  @include shared/vec-depth.sh
checks:
  - name: insert_sorted passes the tests
    run: |
      sy-test /home/learner/lab/crates/leaderboard <<'RS'
      use leaderboard::insert_sorted;

      #[test]
      fn keeps_the_board_sorted() {
          let mut board = vec![10, 20, 30];
          insert_sorted(&mut board, 25);
          assert_eq!(board, [10, 20, 25, 30]);
          insert_sorted(&mut board, 5);
          insert_sorted(&mut board, 40);
          insert_sorted(&mut board, 20);
          assert_eq!(board, [5, 10, 20, 20, 25, 30, 40]);
      }

      #[test]
      fn starts_from_empty() {
          let mut board = Vec::new();
          insert_sorted(&mut board, 7);
          assert_eq!(board, [7]);
      }
      RS
    expect: ok
  - name: the board is never sorted again
    run: grep -c -E '\.sort' /home/learner/lab/crates/leaderboard/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/leaderboard
    expect: ok
solution: |
  cd /home/learner/lab/crates/leaderboard
  cat > src/lib.rs <<'RS'
  /// Puts `score` into `board`, which is sorted from lowest to highest, so that it stays sorted.
  pub fn insert_sorted(board: &mut Vec<u32>, score: u32) {
      let at = match board.binary_search(&score) {
          Ok(i) | Err(i) => i,
      };
      board.insert(at, score);
  }
  RS
  cargo build
```

```task
id: clean-readings
title: Clean up the readings
goal: |
  `~/lab/crates/readings` is a library for a sensor's readings, with two functions left as `todo!()`. Write them. `clean` removes the error readings, the negative ones, and then every reading equal to the one before it, so `[5, -1, 5]` becomes `[5]`. `rises` counts the readings that are higher than the reading before them, so `[12, 15, 15, 11, 18]` has 2.
hints:
  - "`readings.retain(|&r| r >= 0);` keeps the readings that aren't errors."
  - "Then `readings.dedup();`. In the other order, `[5, -1, 5]` would end up `[5, 5]`."
  - "For `rises`, loop over `readings.windows(2)` and count the pairs where `pair[1] > pair[0]`."
folder: /home/learner/lab/crates/readings
setup: |
  @include shared/vec-depth.sh
checks:
  - name: clean and rises pass the tests
    run: |
      sy-test /home/learner/lab/crates/readings <<'RS'
      use readings::{clean, rises};

      #[test]
      fn drops_errors_then_repeats() {
          let mut r = vec![12, 12, -1, 15, 15, 15, -40, 11, 12];
          clean(&mut r);
          assert_eq!(r, [12, 15, 11, 12]);
          let mut r = vec![5, -1, 5];
          clean(&mut r);
          assert_eq!(r, [5]);
      }

      #[test]
      fn counts_rises() {
          assert_eq!(rises(&[12, 15, 15, 11, 18]), 2);
          assert_eq!(rises(&[3]), 0);
          assert_eq!(rises(&[]), 0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/readings
    expect: ok
solution: |
  cd /home/learner/lab/crates/readings
  cat > src/lib.rs <<'RS'
  /// Removes the error readings, the negative ones, and then every reading equal to the one before it.
  pub fn clean(readings: &mut Vec<i32>) {
      readings.retain(|&r| r >= 0);
      readings.dedup();
  }

  /// How many readings are higher than the reading before them.
  pub fn rises(readings: &[i32]) -> usize {
      let mut count = 0;
      for pair in readings.windows(2) {
          if pair[1] > pair[0] {
              count += 1;
          }
      }
      count
  }
  RS
  cargo build
```
