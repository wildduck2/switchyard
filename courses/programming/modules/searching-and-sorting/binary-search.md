---
id: binary-search
title: Binary search
summary: "When a list is in order, you can find an item without looking at most of it: look at the middle, throw away the half it cannot be in, and repeat. Trace the range as it halves, count why a million items need only 20 looks, and see what goes wrong when the list is not sorted or a bound is off by one."
minutes: 35
objectives:
  - Find an item in a sorted list with a binary search that keeps a range from `low` up to `high` and halves it each step
  - Trace a binary search by hand with a table of `low`, `high` and `mid`, and say how many looks it needs for a list of a given size
  - Compare two values with `cmp` and match on its `Ordering`, and explain why a binary search on an unsorted list gives wrong answers
sources:
  - title: Primitive type slice, method binary_search
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.binary_search
  - title: Enum std::cmp::Ordering
    url: https://doc.rust-lang.org/std/cmp/enum.Ordering.html
  - title: Binary search, Wikipedia
    url: https://en.wikipedia.org/wiki/Binary_search
resources:
  - title: Hello Algo, Binary search
    url: https://www.hello-algo.com/en/chapter_searching/binary_search/
    kind: book
    note: The same halving drawn step by step, with Rust code and the two ways of writing the range.
  - title: "Extra, Extra - Read All About It: Nearly All Binary Searches and Mergesorts are Broken"
    url: https://research.google/blog/extra-extra-read-all-about-it-nearly-all-binary-searches-and-mergesorts-are-broken/
    kind: article
    note: "The story of the `(low + high) / 2` bug that hid in Java's library for nine years."
---

Think of a number from 1 to 100, and I will find it in seven guesses at most, if you tell me "higher" or "lower" after each one. I guess 50. "Lower": now it is between 1 and 49, and half the numbers are gone with one question. I guess 25, then 12 or 37, and so on, and every answer halves what is left: 100, 50, 25, 12, 6, 3, 1. You do the same with a paper dictionary, opening it in the middle instead of reading from *aardvark*. Both work for one reason: the numbers and the words are in order.

## Halving the range

A **sorted** list is one whose items are in order, each no bigger than the next. In a sorted list, one look tells you more than whether you found the item: it tells you which side the item must be on.

The **binary search** keeps a range of the list where the wanted item must be, if it is there at all. At the start that is the whole list. Then, again and again:

1. Look at the item in the middle of the range.
2. If it is the wanted item, you are done.
3. If it is smaller than the wanted item, everything to its left is smaller too, because the list is sorted: the item can only be to the right. Keep the right half.
4. If it is bigger, keep the left half.
5. If the range is empty, the item is not in the list.

It is called binary, "of two", because each step splits the range in two and keeps one part. Here it looks for card number 34 in a gym's list of members' cards:

```text
index:   0   1   2   3   4   5   6   7   8   9  10
cards:   3   8  12  15  21  26  30  34  41  47  52

look 1: [3   8  12  15  21  26  30  34  41  47  52]   middle is index 5: 26 is smaller than 34
                                                       so 34 can only be right of it
look 2:                        [30  34  41  47  52]    middle is index 8: 41 is bigger
                                                       so 34 can only be left of it
look 3:                        [30  34]                middle is index 7: 34, found
```

Three looks, where the linear search of the last lesson would take eight. A method that solves a problem by making it smaller at each step and solving the smaller one is called **decrease and conquer**. Binary search makes the problem half as big each time.

## The range in numbers: low and high

A program cannot see brackets around part of the list, so it keeps the range as two numbers: **`low`**, the first index still in play, and **`high`**, one past the last. That is the same way a Rust range is written, `low..high`: it includes `low` and stops before `high`. The range is empty when `low` and `high` are equal, and its middle is halfway between them:

```text
low = 0, high = 11:   indexes 0 to 10 are in play       mid = 0 + (11 - 0) / 2 = 5
low = 6, high = 11:   indexes 6 to 10                   mid = 6 + (11 - 6) / 2 = 8
low = 6, high = 8:    indexes 6 and 7                   mid = 6 + (8 - 6) / 2 = 7
```

The division is the whole-number division of [[expressions-and-operators]], which drops what is left over, so `(11 - 0) / 2` is 5.

## Binary search in Rust

```rust
fn binary_search(list: &[u32], wanted: u32) -> Option<usize> {
    let mut low = 0;
    let mut high = list.len();
    while low < high {
        let mid = low + (high - low) / 2;
        if list[mid] == wanted {
            return Some(mid);
        } else if list[mid] < wanted {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    None
}

fn main() {
    // the gym's members' card numbers, kept in order
    let cards = [3, 8, 12, 15, 21, 26, 30, 34, 41, 47, 52];

    println!("34: {:?}", binary_search(&cards, 34));
    println!("3: {:?}", binary_search(&cards, 3));
    println!("52: {:?}", binary_search(&cards, 52));
    println!("20: {:?}", binary_search(&cards, 20));
}
```

```console
$ cargo run
   Compiling cards v0.1.0 (/home/learner/lab/searching-and-sorting/cards)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/cards`
34: Some(7)
3: Some(0)
52: Some(10)
20: None
```

- `low = 0` and `high = list.len()`: the whole list is in play.
- `while low < high` goes on while the range has at least one item.
- `let mid = low + (high - low) / 2;` is the middle. `(low + high) / 2` gives the same number, but when `low` and `high` are both big, their sum can be too big for its type and overflow, as in [[expressions-and-operators]], while `high - low` never is. A `usize` is so big that Rust would need an impossibly long list for that, but in languages whose indexes are smaller numbers it is a real bug: it sat in Java's own library for nine years.
- `list[mid] == wanted`: found, so return its index.
- `list[mid] < wanted`: the item is right of `mid`, so the new range starts just after it, `low = mid + 1`. `mid` itself is out: it was just checked.
- Otherwise the item is left of `mid`, so the range now stops before it: `high = mid`. Because `high` is one past the last index in play, setting it to `mid` already leaves `mid` out.
- When the range is empty, the loop ends and the answer is `None`.

The first card, the last card and a missing card all work. Here is the same search, printing its range at every step, so you can watch it shrink:

```rust
// the same binary search, printing the range it still has to look in at every step
fn binary_search(list: &[u32], wanted: u32) -> Option<usize> {
    let mut low = 0;
    let mut high = list.len();
    while low < high {
        let mid = low + (high - low) / 2;
        println!("  low {:2}  high {:2}  mid {:2}  list[mid] {}", low, high, mid, list[mid]);
        if list[mid] == wanted {
            return Some(mid);
        } else if list[mid] < wanted {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    println!("  low {:2}  high {:2}  nothing left", low, high);
    None
}

fn main() {
    let cards = [3, 8, 12, 15, 21, 26, 30, 34, 41, 47, 52];

    println!("looking for 34");
    println!("answer: {:?}", binary_search(&cards, 34));
    println!("looking for 20");
    println!("answer: {:?}", binary_search(&cards, 20));
}
```

```console
$ cargo run
   Compiling cards v0.1.0 (/home/learner/lab/searching-and-sorting/cards)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/cards`
looking for 34
  low  0  high 11  mid  5  list[mid] 26
  low  6  high 11  mid  8  list[mid] 41
  low  6  high  8  mid  7  list[mid] 34
answer: Some(7)
looking for 20
  low  0  high 11  mid  5  list[mid] 26
  low  0  high  5  mid  2  list[mid] 12
  low  3  high  5  mid  4  list[mid] 21
  low  3  high  4  mid  3  list[mid] 15
  low  4  high  4  nothing left
answer: None
```

`{:2}` pads each number to two characters, as in [[text]], so the columns line up. Each row is one turn of the loop, like the state tables of [[variables-and-state]]. For 20, the range closes in from both sides until `low` and `high` meet at 4: 20 would sit between 15 at index 3 and 21 at index 4, and nothing is there.

## Why it is so fast

Every look halves the range, so the question is how many times you can halve the list before one item is left. That number is the **logarithm** of the length, base 2, written log₂ n: log₂ 8 is 3, because 8, 4, 2, 1 is three halvings. It grows very slowly:

| Items in the list | Looks at most, linear search | Looks at most, binary search |
| --- | --- | --- |
| 10 | 10 | 4 |
| 1,000 | 1,000 | 10 |
| 1,000,000 | 1,000,000 | 20 |
| 1,000,000,000 | 1,000,000,000 | 30 |

A list a thousand times longer costs only about ten more looks. [[efficiency]] writes this as O(log n). Here are both searches on a million ticket numbers, each counting its comparisons:

```rust
// both searches, each counting its comparisons
fn linear_looks(list: &[u32], wanted: u32) -> u32 {
    let mut looks = 0;
    for i in 0..list.len() {
        looks += 1;
        if list[i] == wanted {
            break;
        }
    }
    looks
}

fn binary_looks(list: &[u32], wanted: u32) -> u32 {
    let mut looks = 0;
    let mut low = 0;
    let mut high = list.len();
    while low < high {
        let mid = low + (high - low) / 2;
        looks += 1;
        if list[mid] == wanted {
            break;
        } else if list[mid] < wanted {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    looks
}

fn main() {
    // a million ticket numbers in order: 0, 2, 4, ... 1999998
    let mut tickets = Vec::new();
    for i in 0..1_000_000 {
        tickets.push(i * 2);
    }

    println!("comparisons made by each search:");
    for wanted in [0, 1_000_000, 1_999_998, 7] {
        let linear = linear_looks(&tickets, wanted);
        let binary = binary_looks(&tickets, wanted);
        println!("{:>9}: linear {:>7}, binary {:>2}", wanted, linear, binary);
    }
}
```

```console
$ cargo run
   Compiling tickets v0.1.0 (/home/learner/lab/searching-and-sorting/tickets)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/tickets`
comparisons made by each search:
        0: linear       1, binary 20
  1000000: linear  500001, binary  1
  1999998: linear 1000000, binary 19
        7: linear 1000000, binary 20
```

- Ticket 0 is first, the linear search's best case, and one of the binary search's longest.
- Ticket 1000000 is at index 500000, exactly the first middle, so binary search finds it with one look.
- 7 is odd, so it is not there: the linear search checks all million tickets, and the binary search gives up after 20.

There is a price. Binary search needs the list sorted, and sorting costs work of its own, which the next four lessons are about. It pays off when you search the same list many times.

## Three answers: cmp and Ordering

Each turn asks one question with three answers: equal, smaller or bigger. Rust has a method that asks exactly that. `a.cmp(&b)` compares `a` with `b` and answers with an **`Ordering`**, an enum from the standard library, as in [[enums-and-options]], with three variants: `Less` (`a` comes first), `Equal`, and `Greater` (`a` comes after). A `match` on it then has one arm for each answer, and the compiler checks that none is forgotten:

```rust
use std::cmp::Ordering;

fn binary_search(list: &[u32], wanted: u32) -> Option<usize> {
    let mut low = 0;
    let mut high = list.len();
    while low < high {
        let mid = low + (high - low) / 2;
        match list[mid].cmp(&wanted) {
            Ordering::Equal => return Some(mid),
            Ordering::Less => low = mid + 1,
            Ordering::Greater => high = mid,
        }
    }
    None
}

fn main() {
    let cards = [3, 8, 12, 15, 21, 26, 30, 34, 41, 47, 52];
    println!("{:?}", 26.cmp(&34));
    println!("{:?}", 34.cmp(&34));
    println!("{:?}", "pear".cmp("apple"));
    println!("34: {:?}", binary_search(&cards, 34));
    println!("20: {:?}", binary_search(&cards, 20));
}
```

```console
$ cargo run
   Compiling cards v0.1.0 (/home/learner/lab/searching-and-sorting/cards)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/cards`
Less
Equal
Greater
34: Some(7)
20: None
```

- `use std::cmp::Ordering;` lets the program write `Ordering` without its full path, as `use` did for `HashMap` in [[maps-and-sets]].
- `26.cmp(&34)` is `Less`: 26 comes before 34. `"pear".cmp("apple")` is `Greater`: text compares in dictionary order, letter by letter.
- The search does the same as before. You will meet `cmp` again when you tell Rust's own sort how to order things.

## When the list is not sorted

Binary search trusts the order completely. Give it a list that is not sorted, and it throws away halves that hold the item, with no error at all:

```rust
fn binary_search(list: &[u32], wanted: u32) -> Option<usize> {
    let mut low = 0;
    let mut high = list.len();
    while low < high {
        let mid = low + (high - low) / 2;
        if list[mid] == wanted {
            return Some(mid);
        } else if list[mid] < wanted {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    None
}

fn main() {
    // the same cards, written down in the order the members joined
    let cards = [26, 3, 41, 8, 52, 12, 34];
    println!("3: {:?}", binary_search(&cards, 3));
    println!("52: {:?}", binary_search(&cards, 52));
}
```

```console
$ cargo run
   Compiling cards v0.1.0 (/home/learner/lab/searching-and-sorting/cards)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/cards`
3: Some(1)
52: None
```

Card 52 is at index 4, and the search says it is not there. It first looked at index 3, saw 8, decided 52 had to be to the right, then saw 12 and 34 and gave up. Card 3 was found only by luck. A list that might not be sorted gets a linear search, or gets sorted first.

## Check yourself

```rust
fn search(list: &[u32], wanted: u32) -> Option<usize> {
    let mut low = 0;
    let mut high = list.len();
    while low < high {
        let mid = low + (high - low) / 2;
        print!("{} ", mid);
        if list[mid] == wanted {
            return Some(mid);
        } else if list[mid] < wanted {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    None
}

fn main() {
    let pages = [2, 5, 8, 12, 16, 23, 38, 56, 72, 91];
    println!("{:?}", search(&pages, 72));
    println!("{:?}", search(&pages, 2));
}
```

```quiz
id: predict-mids
question: "This search prints each `mid` it looks at, then the answer. What does it print? (Two lines.)"
options:
  - text: "`5 8 Some(8)` and `5 2 1 0 Some(0)`"
    correct: true
  - text: "`5 7 8 Some(8)` and `5 2 1 0 Some(0)`"
    why: "After index 5, the range is 6 to 9 (`low` 6, `high` 10), and its middle is 6 + 4 / 2 = 8."
  - text: "`5 8 Some(8)` and `0 Some(0)`"
    why: "A binary search always starts in the middle, even when the item is first."
  - text: "`4 7 8 Some(8)` and `4 1 0 Some(0)`"
    why: "With `low` 0 and `high` 10, the middle is 0 + 10 / 2 = 5."
explain: "72 is found on the second look. 2, the first item, takes four looks: the range halves from 10 items to 5, 2 and 1."
```

```rust
fn search(list: &[u32], wanted: u32) -> Option<usize> {
    let mut low = 0;
    let mut high = list.len();
    let mut looks = 0;
    while low < high {
        let mid = low + (high - low) / 2;
        looks += 1;
        if list[mid] == wanted {
            return Some(mid);
        } else if list[mid] < wanted {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    println!("gave up after {} looks", looks);
    None
}

fn main() {
    let pages = [2, 5, 8, 12, 16, 23, 38, 56, 72, 91];
    println!("{:?}", search(&pages, 60));
}
```

```quiz
id: predict-give-up
question: "What does this program print? Trace `low`, `high` and `mid` on paper."
options:
  - text: "`gave up after 3 looks`, then `None`"
    correct: true
  - text: "`gave up after 10 looks`, then `None`"
    why: "That would be a linear search. This one looks at index 5 (23), 8 (72) and 7 (56), and then the range is empty."
  - text: "`gave up after 4 looks`, then `None`"
    why: "After index 7, `low` becomes 8, which equals `high`, 8. The range is empty, so there is no fourth look."
  - text: "`Some(7)`"
    why: "56 is the closest page, but the search only answers `Some` for an exact match."
explain: "60 would sit between 56 and 72; three halvings close the range on that gap."
```

```rust
fn search(list: &[u32], wanted: u32) -> Option<usize> {
    let mut low = 0;
    let mut high = list.len();
    while low < high {
        let mid = low + (high - low) / 2;
        if list[mid] == wanted {
            return Some(mid);
        } else if list[mid] < wanted {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    None
}

fn main() {
    let scores = [40, 90, 10, 70, 20];
    println!("{:?} {:?}", search(&scores, 10), search(&scores, 90));
}
```

```quiz
id: predict-unsorted
question: What does this program print?
options:
  - text: "`Some(2) None`"
    correct: true
  - text: "`Some(2) Some(1)`"
    why: "After seeing 10 in the middle, the search keeps only the right half, 70 and 20, and 90 is not there."
  - text: "`None None`"
    why: "10 happens to be the middle item, so the first look finds it."
  - text: "It panics, because the list is not sorted"
    why: "Nothing checks the order. The search just gives wrong answers."
explain: "On an unsorted list, binary search finds some items by luck and misses others, without any error."
```

```quiz
id: looks-for-a-thousand
question: "A sorted list has 1,000 items. About how many looks does a binary search need at most?"
options:
  - text: "10"
    correct: true
  - text: "500"
    why: "Binary search does not walk through half the list; it halves the range each look: 1000, 500, 250, 125, 62, 31, 15, 7, 3, 1."
  - text: "1,000"
    why: "That is the linear search's worst case."
  - text: "2"
    why: "Each look halves the range only once, so 1,000 needs about ten halvings to get down to one item."
explain: "2 to the power 10 is 1,024, so ten halvings bring a thousand items down to one."
```

## Practice

The tasks' **Prepare** buttons make their packages in `~/lab/searching-and-sorting`, if they are not there: `timetable` and `lookup`.

```task
id: fix-timetable
title: The last bus
goal: |
  `~/lab/searching-and-sorting/timetable` looks up times in a bus station's departures, which are in order, with a binary search. It finds 815 and 605, but says `no bus leaves at 1245`, though 1245 is the last departure of the day. Fix where the range starts, so that it prints `815 is departure number 5`, `1245 is departure number 10`, `605 is departure number 1` and `no bus leaves at 900`, with no warnings.
hints:
  - "Trace it with the table: what are `low` and `high` at the start? Is index 9 ever inside the range?"
  - "`high` is one past the last index still in play, so the whole list is `low = 0`, `high = times.len()`."
  - "Keep `while low < high` and `high = mid` as they are; changing those as well can make the loop never end."
folder: /home/learner/lab/searching-and-sorting/timetable
setup: |
  @include shared/binary.sh
checks:
  - name: The program finds 815, 1245 and 605, and not 900
    run: sy-run /home/learner/lab/searching-and-sorting/timetable
    expect: |-
      815 is departure number 5
      1245 is departure number 10
      605 is departure number 1
      no bus leaves at 900
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/timetable
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/timetable
  sed -i 's/let mut high = times.len() - 1;/let mut high = times.len();/' src/main.rs
  cargo run
```

```task
id: twenty-looks
title: Twenty looks for a million cards
goal: |
  `~/lab/searching-and-sorting/lookup` is a library. `find_card(cards, wanted)` finds a card number in a gym's list of cards, which are in order, and gives back two things: the position, or `None`, and how many card numbers it compared with `wanted`. It is a linear search, so a million cards can take a million looks. Make it a binary search, with `low`, `high` and the middle `low + (high - low) / 2` as in the lesson, counting one look for each middle it compares. Then on `[3, 8, 12, 15, 21, 26, 30, 34, 41, 47, 52]`, 34 is `(Some(7), 3)` and 20 is `(None, 4)`, and no search of a million cards takes more than 20 looks. No warnings.
hints:
  - "Start from the lesson's `binary_search` and add `let mut looks = 0;` before the loop."
  - "Add 1 to `looks` once in each turn of the loop, right after working out `mid`."
  - "Return `(Some(mid), looks)` when you find it, and `(None, looks)` after the loop."
folder: /home/learner/lab/searching-and-sorting/lookup
setup: |
  @include shared/binary.sh
checks:
  - name: find_card finds every card by halving the range, counting its looks as the lesson does
    run: |
      sy-test /home/learner/lab/searching-and-sorting/lookup <<'RS'
      use lookup::find_card;

      #[test]
      fn every_card() {
          let cards = [3, 8, 12, 15, 21, 26, 30, 34, 41, 47, 52];
          for i in 0..cards.len() {
              assert_eq!(find_card(&cards, cards[i]).0, Some(i), "card {}", cards[i]);
          }
      }

      #[test]
      fn missing_cards() {
          let cards = [3, 8, 12, 15, 21, 26, 30, 34, 41, 47, 52];
          assert_eq!(find_card(&cards, 1).0, None);
          assert_eq!(find_card(&cards, 20).0, None);
          assert_eq!(find_card(&cards, 99).0, None);
          assert_eq!(find_card(&[], 5), (None, 0));
      }

      #[test]
      fn the_lesson_s_cards() {
          let cards = [3, 8, 12, 15, 21, 26, 30, 34, 41, 47, 52];
          assert_eq!(find_card(&cards, 34), (Some(7), 3));
          assert_eq!(find_card(&cards, 26), (Some(5), 1));
          assert_eq!(find_card(&cards, 20), (None, 4));
      }

      #[test]
      fn a_million_cards() {
          let mut cards = Vec::new();
          for i in 0..1_000_000 {
              cards.push(i * 2);
          }
          for wanted in [0, 2, 999_998, 1_000_000, 1_999_998, 7, 2_000_001] {
              let (answer, looks) = find_card(&cards, wanted);
              let right = if wanted % 2 == 0 && wanted < 2_000_000 { Some(wanted as usize / 2) } else { None };
              assert_eq!(answer, right, "card {}", wanted);
              assert!(looks >= 1 && looks <= 20, "card {} took {} looks", wanted, looks);
          }
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/lookup
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/lookup
  cat > src/lib.rs <<'RS'
  // Finds `wanted` in `cards`, a list of card numbers in order. Gives back its
  // position, or None, and how many card numbers it compared with `wanted`.
  pub fn find_card(cards: &[u32], wanted: u32) -> (Option<usize>, u32) {
      let mut looks = 0;
      let mut low = 0;
      let mut high = cards.len();
      while low < high {
          let mid = low + (high - low) / 2;
          looks += 1;
          if cards[mid] == wanted {
              return (Some(mid), looks);
          } else if cards[mid] < wanted {
              low = mid + 1;
          } else {
              high = mid;
          }
      }
      (None, looks)
  }
  RS
  cargo build
```

````mistakes Common mistakes in a binary search
- **Searching a list that is not sorted.** No error and no panic, only wrong answers: `52: None` for a card that is there. Sort the list first, or search it with a linear search.
- **Starting `high` at the last index.** With `high = list.len() - 1`, the range `low..high` never includes the last item, so the last card is reported missing (`52: None`). On an empty list it is worse: `0 - 1` does not fit in a `usize`, and the program panics before it searches:

  ```text
  thread 'main' (566509) panicked at src/main.rs:3:20:
  attempt to subtract with overflow
  ```
- **Mixing the two ways of writing the range.** Some books keep `high` as the last index in play, with `while low <= high` and `high = mid - 1`. That works on its own, but when the wanted item is smaller than the first one, `mid` reaches 0 and `mid - 1` panics with the same `attempt to subtract with overflow`. Pick one way and keep all three lines in it: this course uses `high = list.len()`, `while low < high` and `high = mid`.
- **Keeping `mid` in the range.** `low = mid` instead of `low = mid + 1` can leave the range the same size forever: with `low` 6 and `high` 7, `mid` is 6, and when the item there is smaller than the wanted one, `low` becomes 6 again, and again, and the program never ends. Stop it with <kbd>Ctrl</kbd>+<kbd>C</kbd>, as in [[repetition]], and leave out the `mid` you just checked.
````

## Words from this lesson

- **sorted**: in order, each item no bigger than the next.
- **binary search**: finding an item in a sorted list by looking at the middle of a range and keeping the half it must be in, until it is found or the range is empty.
- **`low` and `high`**: the two indexes that mark the range still in play: from `low`, up to but not including `high`.
- **decrease and conquer**: solving a problem by making it smaller at each step and solving the smaller one.
- **logarithm (base 2)**: how many times a number can be halved before it reaches 1; log₂ 1,000,000 is about 20.
- **`cmp`**: the method that compares two values and answers with an `Ordering`.
- **`Ordering`**: the standard library's enum for the answer of a comparison: `Less`, `Equal` or `Greater`.
