---
id: sorting-with-the-standard-library
title: Sorting with the standard library
summary: "In real programs you call Rust's own sorts and searches, which are faster and better tested than anything written in an afternoon. Sort with `sort` and `sort_unstable`, by a field with `sort_by_key`, in any order with `sort_by`, find and insert with `binary_search`, and know when stable matters."
minutes: 35
objectives:
  - Sort a list with `sort` and `sort_unstable`, and say what each does with equal items and why `sort` is the safe default
  - Sort records by a field with `sort_by_key`, and in any order, text and decimals included, with `sort_by` and a comparison
  - Use `binary_search` on a sorted list, read its `Ok` and `Err` answers, and insert an item where it keeps the list in order
sources:
  - title: Primitive type slice, method sort
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.sort
  - title: Primitive type slice, method sort_by_key
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.sort_by_key
  - title: Primitive type slice, method sort_unstable
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.sort_unstable
  - title: Primitive type slice, method binary_search
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.binary_search
  - title: Primitive f64, method total_cmp
    url: https://doc.rust-lang.org/std/primitive.f64.html#method.total_cmp
resources:
  - title: Rust Cookbook, Sorting Vectors
    url: https://rust-lang-nursery.github.io/rust-cookbook/algorithms/sorting.html
    kind: guide
    note: Short recipes for sorting numbers, decimals and structs, the three cases this lesson covers.
  - title: Primitive type slice
    url: https://doc.rust-lang.org/std/primitive.slice.html
    kind: reference
    note: "Every sort and search a list has, such as `sort_by_cached_key`, `partition_point` and `select_nth_unstable`."
---

You now know how sorting works inside, and why some ways are much faster than others. In a real program, though, you almost never write a sort. Every list in Rust already has sorts and a binary search, written and tested by experts, and quicker than the ones in this module. Using them well is a matter of knowing which one to call, what to hand it, and what it promises.

## sort and sort_unstable

The **standard library**, the code that comes with every Rust installation, as in [[enums-and-options]], gives every slice, array and vector two plain sorts. Both sort in place, smallest first, and both need the list to be `mut`:

```rust
fn main() {
    let mut marks = vec![29, 10, 14, 37, 13];
    marks.sort();
    println!("{:?}", marks);

    let mut readings = [18, 21, 26, 31, 33, 29, 32, 27, 22];
    readings.sort_unstable();
    println!("{:?}", readings);

    let mut shopping = vec!["pears", "Bread", "apples", "milk", "Eggs"];
    shopping.sort();
    println!("{:?}", shopping);

    marks.reverse();
    println!("{:?}", marks);

    // the rooms visited in a museum today, one entry per visit
    let mut rooms = vec![4, 1, 4, 2, 1, 4, 3];
    rooms.sort();
    rooms.dedup();
    println!("{:?}", rooms);
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/searching-and-sorting/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/library`
[10, 13, 14, 29, 37]
[18, 21, 22, 26, 27, 29, 31, 32, 33]
["Bread", "Eggs", "apples", "milk", "pears"]
[37, 29, 14, 13, 10]
[1, 2, 3, 4]
```

- `sort()` is a stable sort, like insertion and merge sort. Inside, it is a cousin of merge sort called driftsort, which needs about n × log₂ n comparisons even in its worst case, notices stretches of the list that are already in order, and uses an insertion sort for short lists.
- `sort_unstable()` is not stable: items that compare equal may end up in any order. Inside, it is called ipnsort, a cousin of quicksort, another divide-and-conquer sort: it picks one item, moves the smaller items to its left and the bigger ones to its right, then sorts each side the same way. It is usually faster than `sort` and needs no extra memory.
- Text sorts by its bytes, from [[how-computers-store-data]]: every capital letter comes before every small one, so `"Bread"` and `"Eggs"` come before `"apples"`. A list a person will read may need sorting that ignores case, by a key, as below.
- `reverse()` turns a list around in place, the swap-to-the-middle of [[lists]]. After a `sort`, it gives largest first.
- Sorting puts equal items next to each other, so `dedup()`, which removes each item that equals the one just before it, then leaves one of each. That is the visited rooms, each once.

For a list of plain numbers, equal items are identical, so nobody can see which way round they went: `sort_unstable` is a fine choice there. When the items are records sorted by one field, the difference shows, as the next section does.

## Sorting by a key

A list of records is usually sorted by one of its fields, the key from the insertion sort lesson. `sort_by_key` takes a closure, from [[functions-as-values]], that gives the key of one item, and sorts the items by their keys. `sort_by` takes a closure that compares two items and answers with an `Ordering`, the `Less`, `Equal` or `Greater` from the binary search lesson, so it can sort in any order you can describe:

```rust
struct Book {
    title: String,
    year: u32,
}

fn show(label: &str, books: &[Book]) {
    println!("{}", label);
    for b in books {
        println!("  {} {}", b.year, b.title);
    }
}

fn main() {
    // a shelf in alphabetical order by title
    let mut shelf = vec![
        Book { title: String::from("Dune"), year: 1965 },
        Book { title: String::from("Emma"), year: 1815 },
        Book { title: String::from("Frankenstein"), year: 1818 },
        Book { title: String::from("Ivanhoe"), year: 1819 },
        Book { title: String::from("Persuasion"), year: 1817 },
        Book { title: String::from("Rob Roy"), year: 1817 },
        Book { title: String::from("Solaris"), year: 1961 },
    ];

    shelf.sort_by_key(|b| b.year);
    show("oldest first:", &shelf);

    shelf.sort_by(|a, b| b.year.cmp(&a.year));
    show("newest first:", &shelf);
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/searching-and-sorting/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/library`
oldest first:
  1815 Emma
  1817 Persuasion
  1817 Rob Roy
  1818 Frankenstein
  1819 Ivanhoe
  1961 Solaris
  1965 Dune
newest first:
  1965 Dune
  1961 Solaris
  1819 Ivanhoe
  1818 Frankenstein
  1817 Persuasion
  1817 Rob Roy
  1815 Emma
```

- `sort_by_key(|b| b.year)`: for each book `b`, the key is its year. The books are sorted by year, and moved whole, titles and all.
- `sort_by(|a, b| b.year.cmp(&a.year))`: the closure gets two books and says which comes first. `a.year.cmp(&b.year)` would be oldest first; swapping `a` and `b` turns it around, newest first.
- *Persuasion* and *Rob Roy* both came out in 1817. Both sorts are stable, so they stay in the order they had, which was alphabetical: the shelf is sorted by year, and by title within a year.

That last point is a common trick. To sort by two keys, a main one and a second one for ties, sort by the second key first, then by the main key with a stable sort. The stable sort keeps the earlier order among ties.

## Stable or unstable

With records, the difference between the two kinds of sort is easy to see. Here are 30 tickets, numbered in the order they were sold, each for one of three days, sorted by day both ways:

```rust
// the numbers of the tickets for day 0, in the order the list has them
fn day_zero(list: &[(u32, u32)]) -> Vec<u32> {
    let mut numbers = Vec::new();
    for t in list {
        if t.0 == 0 {
            numbers.push(t.1);
        }
    }
    numbers
}

fn main() {
    // 30 tickets as (day, number), numbered 1 to 30 in the order they were sold
    let mut tickets = Vec::new();
    for number in 1..=30 {
        tickets.push((number % 3, number));
    }

    let mut stable = tickets.clone();
    stable.sort_by_key(|t| t.0);
    let mut unstable = tickets.clone();
    unstable.sort_unstable_by_key(|t| t.0);

    println!("sort_by_key:          {:?}", day_zero(&stable));
    println!("sort_unstable_by_key: {:?}", day_zero(&unstable));
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/searching-and-sorting/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/library`
sort_by_key:          [3, 6, 9, 12, 15, 18, 21, 24, 27, 30]
sort_unstable_by_key: [12, 9, 3, 6, 15, 27, 24, 18, 21, 30]
```

- `number % 3` puts ticket 1 on day 1, ticket 2 on day 2, ticket 3 on day 0, ticket 4 on day 1 again, and so on, so each day has 10 tickets.
- `sort_unstable_by_key` is the unstable version of `sort_by_key`: the same closure, without the promise about ties.
- `day_zero` picks out the ticket numbers of day 0, in the order the sorted list has them, to keep the lines short.

Both lists are correctly sorted by day. The stable sort kept each day's tickets in the order they were sold; the unstable one mixed them up. Which order it picks is not promised, and may differ in another version of Rust. So: use `sort` and `sort_by_key` by default, and the `_unstable` versions when equal items are truly the same, or when you have measured that speed matters. Many languages differ here: Python's sort is stable, like Rust's `sort`, while C++'s `std::sort` is not.

## Text keys and decimals

Two kinds of key need a little more care.

A text key such as a title is a `String` inside the book, and `sort_by_key(|b| &b.title)` does not build (see the mistakes below). Compare the titles in `sort_by` instead, with `cmp` as for the years. And decimals cannot be sorted with `sort` at all. `sort` needs a type that keeps the **`Ord`** promise, the trait that says any two values can be put in order, and an `f64` does not keep it, because of `NaN` from [[expressions-and-operators]]: `NaN` is not smaller, equal or bigger than anything, so there is no right place to put it. `total_cmp` compares two `f64`s in a fixed order that gives `NaN` a place too:

```rust
struct Book {
    title: String,
    year: u32,
}

fn main() {
    let mut shelf = vec![
        Book { title: String::from("Solaris"), year: 1961 },
        Book { title: String::from("Dune"), year: 1965 },
        Book { title: String::from("Emma"), year: 1815 },
    ];
    shelf.sort_by(|a, b| a.title.cmp(&b.title));
    for b in &shelf {
        println!("{} {}", b.title, b.year);
    }

    let mut temps: Vec<f64> = vec![21.5, -3.0, 18.25, 7.0];
    temps.sort_by(|a, b| a.total_cmp(b));
    println!("{:?}", temps);
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/searching-and-sorting/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/library`
Dune 1965
Emma 1815
Solaris 1961
[-3.0, 7.0, 18.25, 21.5]
```

- `a.title.cmp(&b.title)` compares the two titles in dictionary order and answers an `Ordering`, so the books come out alphabetical.
- `a.total_cmp(b)` does the same for two decimals. `a` and `b` are already references here, so it takes `b` with no `&`.
- `Vec<f64>` is written out because `total_cmp` belongs to the `f64` type, and without it Rust cannot tell which kind of decimal the list holds.

## binary_search

Every slice also has the binary search of this module's second lesson, with one improvement. `binary_search(&x)` answers with a `Result` from [[errors-as-values]]: `Ok(i)` when `x` is at index `i`, and when it is missing, `Err(i)`, where `i` is the place `x` would go to keep the list sorted:

```rust
fn main() {
    // a gym's members' card numbers, kept in order
    let mut cards = vec![3, 8, 12, 15, 21, 26, 30, 34, 41, 47, 52];

    println!("{:?}", cards.binary_search(&34));
    println!("{:?}", cards.binary_search(&20));
    println!("{:?}", cards.binary_search(&1));
    println!("{:?}", cards.binary_search(&99));

    // a new member joins with card 20: put it where it keeps the list in order
    let new_card = 20;
    match cards.binary_search(&new_card) {
        Ok(i) => println!("card {} is taken, at position {}", new_card, i),
        Err(i) => {
            cards.insert(i, new_card);
            println!("added card {} at position {}", new_card, i);
        }
    }
    println!("{:?}", cards);
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/searching-and-sorting/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/library`
Ok(7)
Err(4)
Err(0)
Err(11)
added card 20 at position 4
[3, 8, 12, 15, 20, 21, 26, 30, 34, 41, 47, 52]
```

- `Ok(7)`: card 34 is at index 7, as in the binary search lesson.
- `Err(4)`: card 20 is missing, and would go at index 4, between 15 and 21. `Err(0)` means before everything, and `Err(11)`, the length, means after everything.
- The `match` uses that answer: a card that is taken is reported, and a new one is put in its place with `insert`, from [[lists]], so the list stays sorted and the next search still works.
- When the list holds the same item more than once, `Ok` may point at any one of them.

Like yours, it trusts the list to be sorted: on an unsorted list its answers mean nothing, with no error. Other languages report a missing item in other ways (Java, for example, returns a negative number); Rust's `Err` holds the insertion place as a plain index.

## Which one to use

| You want to | Use |
| --- | --- |
| sort numbers or text | `sort()` |
| sort plain numbers as fast as possible | `sort_unstable()` |
| sort records by one field | `sort_by_key`, with a closure that gives the field |
| sort largest first, by text, by decimals, or in any other order | `sort_by`, with a closure that compares with `cmp` or `total_cmp` |
| find out whether an unsorted list has an item, once or twice | `contains`, or `iter().position(...)` |
| look items up in a sorted list, again and again | `binary_search` |
| keep a list sorted as items arrive | `binary_search`, then `insert` at the `Err` place |

Sorting costs about n × log₂ n steps, and one linear search costs n. So sorting first only pays when you search many times; for one search, a linear search is quicker. [[efficiency]] puts numbers on choices like this one.

## Check yourself

```rust
fn main() {
    let mut fruit = vec!["pear", "Apple", "banana", "Cherry"];
    fruit.sort();
    println!("{:?}", fruit);
}
```

```quiz
id: predict-sort-text
question: What does this program print?
options:
  - text: "`[\"Apple\", \"Cherry\", \"banana\", \"pear\"]`"
    correct: true
  - text: "`[\"Apple\", \"banana\", \"Cherry\", \"pear\"]`"
    why: "That is the order a dictionary uses. `sort` compares bytes, and every capital letter comes before every small one."
  - text: "`[\"banana\", \"pear\", \"Apple\", \"Cherry\"]`"
    why: "Capital letters have the smaller numbers, so they come first, not last."
  - text: "`[\"pear\", \"Apple\", \"banana\", \"Cherry\"]`"
    why: "`sort` changes the vector in place; the `println!` sees it sorted."
explain: "Text sorts by its bytes: the capital `A` and `C` come before the small `b` and `p`."
```

```rust
fn main() {
    let prices = [10, 20, 30, 40];
    println!("{:?} {:?} {:?}", prices.binary_search(&30), prices.binary_search(&25), prices.binary_search(&50));
}
```

```quiz
id: predict-binary-search-result
question: What does this program print?
options:
  - text: "`Ok(2) Err(2) Err(4)`"
    correct: true
  - text: "`Ok(2) Err(1) Err(3)`"
    why: "`Err` gives the place the item would be inserted: 25 goes before the 30 at index 2, and 50 after the last item, at index 4."
  - text: "`Some(2) None None`"
    why: "The standard library's `binary_search` answers a `Result`, so a missing item still carries a position."
  - text: "`Ok(30) Err(25) Err(50)`"
    why: "Both `Ok` and `Err` hold an index, not the item."
explain: "`Ok(i)` is where the item is; `Err(i)` is where it would go to keep the list sorted."
```

```rust
fn main() {
    // players and the level they reached, in the order they signed up
    let mut players = vec![("Ana", 3), ("Ben", 1), ("Cy", 3), ("Dee", 1)];
    players.sort_by_key(|p| p.1);
    println!("{:?}", players);
}
```

```quiz
id: predict-sort-by-key
question: What does this program print?
options:
  - text: "`[(\"Ben\", 1), (\"Dee\", 1), (\"Ana\", 3), (\"Cy\", 3)]`"
    correct: true
  - text: "`[(\"Dee\", 1), (\"Ben\", 1), (\"Cy\", 3), (\"Ana\", 3)]`"
    why: "`sort_by_key` is stable: players on the same level keep the order they signed up in."
  - text: "`[(\"Ana\", 3), (\"Ben\", 1), (\"Cy\", 3), (\"Dee\", 1)]`"
    why: "The key is `p.1`, the level, and the players are sorted by it."
  - text: "`[(\"Ana\", 3), (\"Cy\", 3), (\"Ben\", 1), (\"Dee\", 1)]`"
    why: "`sort_by_key` sorts smallest key first, so level 1 comes before level 3."
explain: "Level 1 first, then level 3, and within each level the sign-up order."
```

```rust
fn main() {
    let mut scores = vec![40, 75, 10, 75, 60];
    scores.sort_by(|a, b| b.cmp(a));
    println!("{:?}", scores);
    scores.dedup();
    println!("{:?}", scores);
}
```

```quiz
id: predict-sort-by-desc
question: What does this program print? (Two lines.)
options:
  - text: "`[75, 75, 60, 40, 10]` and `[75, 60, 40, 10]`"
    correct: true
  - text: "`[10, 40, 60, 75, 75]` and `[10, 40, 60, 75]`"
    why: "`b.cmp(a)`, with `b` first, turns the order around: largest first."
  - text: "`[75, 75, 60, 40, 10]` and `[75, 75, 60, 40, 10]`"
    why: "`dedup` removes an item equal to the one right before it, and the two 75s are now neighbours."
  - text: "`[75, 60, 40, 10]` and `[75, 60, 40, 10]`"
    why: "Sorting never removes items; only `dedup` does, on the second line."
explain: "Largest first, then the repeated 75 is removed."
```

## Practice

The tasks' **Prepare** buttons make their packages in `~/lab/searching-and-sorting`, if they are not there: `bookshelf`, `scores` and `fridge_log`.

```task
id: sort-the-bookshelf
title: Shelve the returns
goal: |
  `~/lab/searching-and-sorting/bookshelf` prints the books handed back today, in the order they came in. Sort them with the standard library's sorts, where the comment is, so that they print by year, oldest first, and books of the same year by title: the first lines are `1815 Emma`, `1817 Northanger Abbey`, `1817 Persuasion`, `1817 Rob Roy`, and the last is `1965 Dune`. No warnings.
hints:
  - "Sort by the second key, the title, first: `returned.sort_by(|a, b| a.title.cmp(&b.title));`"
  - "Then sort by the main key, the year, with a stable sort: `sort_by_key(|b| b.year)`. The books of 1817 keep the title order from the first sort."
folder: /home/learner/lab/searching-and-sorting/bookshelf
setup: |
  @include shared/stdlib.sh
checks:
  - name: The books print by year, and by title within a year
    run: sy-run /home/learner/lab/searching-and-sorting/bookshelf
    expect: |-
      1815 Emma
      1817 Northanger Abbey
      1817 Persuasion
      1817 Rob Roy
      1818 Frankenstein
      1819 Ivanhoe
      1925 Mrs Dalloway
      1926 Lolly Willowes
      1928 Orlando
      1961 Solaris
      1965 Dune
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/bookshelf
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/bookshelf
  cat > src/main.rs <<'RS'
  struct Book {
      title: String,
      year: u32,
  }

  fn main() {
      // the books handed back today, in the order they came in
      let mut returned = vec![
          Book { title: String::from("Solaris"), year: 1961 },
          Book { title: String::from("Persuasion"), year: 1817 },
          Book { title: String::from("Dune"), year: 1965 },
          Book { title: String::from("Rob Roy"), year: 1817 },
          Book { title: String::from("Emma"), year: 1815 },
          Book { title: String::from("Frankenstein"), year: 1818 },
          Book { title: String::from("Ivanhoe"), year: 1819 },
          Book { title: String::from("Lolly Willowes"), year: 1926 },
          Book { title: String::from("Mrs Dalloway"), year: 1925 },
          Book { title: String::from("Orlando"), year: 1928 },
          Book { title: String::from("Northanger Abbey"), year: 1817 },
      ];

      // by title first, then by year with a stable sort, which keeps the title order within a year
      returned.sort_by(|a, b| a.title.cmp(&b.title));
      returned.sort_by_key(|b| b.year);

      for b in &returned {
          println!("{} {}", b.year, b.title);
      }
  }
  RS
  cargo run
```

```task
id: keep-scores-sorted
title: Keep the scores in order
goal: |
  `~/lab/searching-and-sorting/scores` is a library. `add_score(board, score)` adds a new score to a board of scores kept from the lowest to the highest, but it pushes the score on the end, so the board stops being in order. Make it put the score where it belongs, with `binary_search` to find the place and `insert` to put it there, so that adding 50 to `[10, 40, 60]` gives `[10, 40, 50, 60]`. A score already on the board is added again next to it. No warnings.
hints:
  - "`board.binary_search(&score)` answers `Ok(i)` when the score is there and `Err(i)` with the place it would go."
  - "Either way, `i` is a place where inserting keeps the board in order: `match` on the answer and take `i` from both arms."
  - "`board.insert(i, score)` puts the score at index `i` and moves the rest along."
folder: /home/learner/lab/searching-and-sorting/scores
setup: |
  @include shared/stdlib.sh
checks:
  - name: add_score keeps the board in order
    run: |
      sy-test /home/learner/lab/searching-and-sorting/scores <<'RS'
      use scores::add_score;

      #[test]
      fn in_the_middle_and_at_the_ends() {
          let mut b = vec![10, 40, 60];
          add_score(&mut b, 50);
          assert_eq!(b, vec![10, 40, 50, 60]);
          add_score(&mut b, 5);
          assert_eq!(b, vec![5, 10, 40, 50, 60]);
          add_score(&mut b, 99);
          assert_eq!(b, vec![5, 10, 40, 50, 60, 99]);
      }

      #[test]
      fn repeats_and_an_empty_board() {
          let mut b = Vec::new();
          for s in [30, 10, 30, 20, 10] {
              add_score(&mut b, s);
          }
          assert_eq!(b, vec![10, 10, 20, 30, 30]);
      }
      RS
    expect: ok
  - name: src/lib.rs uses binary_search
    run: grep -c -F 'binary_search(' /home/learner/lab/searching-and-sorting/scores/src/lib.rs
    match: "[1-9][0-9]*"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/scores
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/scores
  cat > src/lib.rs <<'RS'
  // Adds a new score to `board`, a list of scores kept from the lowest to the
  // highest, at a place that keeps it in order.
  pub fn add_score(board: &mut Vec<u32>, score: u32) {
      let place = match board.binary_search(&score) {
          Ok(i) => i,
          Err(i) => i,
      };
      board.insert(place, score);
  }
  RS
  cargo build
```

```task
id: fix-fridge-log
title: Sort the fridge's temperatures
goal: |
  `~/lab/searching-and-sorting/fridge_log` sorts a night of fridge temperatures, but it does not build: E0277, the trait `Ord` is not implemented for `f64`. Sort the decimals with `sort_by` and `total_cmp` instead, so that it prints `sorted: [3.5, 3.75, 4.0, 4.25, 4.5, 5.0, 6.5]` and `coldest 3.5, warmest 6.5, middle 4.25`, with no warnings.
hints:
  - "`sort` needs a type that is `Ord`, and `f64` is not, because of `NaN`."
  - "`temps.sort_by(|a, b| a.total_cmp(b));`"
folder: /home/learner/lab/searching-and-sorting/fridge_log
setup: |
  @include shared/stdlib.sh
checks:
  - name: The program prints the temperatures sorted, coldest, warmest and middle
    run: sy-run /home/learner/lab/searching-and-sorting/fridge_log
    expect: |-
      sorted: [3.5, 3.75, 4.0, 4.25, 4.5, 5.0, 6.5]
      coldest 3.5, warmest 6.5, middle 4.25
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/fridge_log
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/fridge_log
  sed -i 's/temps.sort();/temps.sort_by(|a, b| a.total_cmp(b));/' src/main.rs
  cargo run
```

````mistakes Common mistakes with the standard library's sorts
- **Sorting decimals with `sort`.** `f64` can be `NaN`, which has no place in an order, so it does not keep the `Ord` promise that `sort` needs:

  ```text
  error[E0277]: the trait bound `f64: Ord` is not satisfied
     --> src/main.rs:3:11
      |
    3 |     temps.sort();
      |           ^^^^ the trait `Ord` is not implemented for `f64`
  ```

  Use `temps.sort_by(|a, b| a.total_cmp(b))`.
- **A key that borrows from the item.** `shelf.sort_by_key(|b| &b.title)` hands back a reference into a book that the sort is about to move:

  ```text
  error: lifetime may not live long enough
    --> src/main.rs:12:27
     |
  12 |     shelf.sort_by_key(|b| &b.title);
     |                        -- ^^^^^^^^ returning this value requires that `'1` must outlive `'2`
     |                        ||
     |                        |return type of closure is &'2 String
     |                        has type `&'1 Book`
  ```

  The `'1` and `'2` are lifetimes, which [the Rust course's Lifetimes module](#/learn/rust/lifetimes/why-lifetimes) covers. The fix needs none of that: compare in `sort_by(|a, b| a.title.cmp(&b.title))`.
- **Decimals with no type.** `let mut temps = vec![21.5, -3.0];` then `temps.sort_by(|a, b| a.total_cmp(b))` is `E0599: no method named total_cmp found for reference &{float}`: Rust cannot tell whether these are `f32` or `f64`. Write `Vec<f64>`.
- **Searching before sorting.** `binary_search` on an unsorted list builds and runs, and gives wrong answers. Sort first, and keep the list sorted with `insert` at the `Err` place.
- **Expecting `sort_unstable` to keep ties in order.** It promises nothing about equal items. Use `sort` or `sort_by_key` when ties must stay in their order.
````

## Words from this lesson

- **standard library**: the code that comes with every Rust installation, including the sorts and searches every list has.
- **`sort`** and **`sort_unstable`**: the standard library's in-place sorts; the first is stable, the second may reorder equal items and is usually faster.
- **`sort_by_key`**: sorts by the key a closure gives for each item, keeping ties in order.
- **`sort_by`**: sorts by a closure that compares two items and answers an `Ordering`, for any order.
- **`Ord`**: the trait that promises any two values of a type can be put in order; `sort` needs it, and `f64` does not keep it.
- **`total_cmp`**: compares two decimals in a fixed order, so lists of `f64` can be sorted.
- **`dedup`**: removes each item that equals the one just before it; after a sort, it leaves one of each.
- **`binary_search`**: the standard library's binary search: `Ok(index)` when found, `Err(place)` with where it would go when not.
