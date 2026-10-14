---
id: elision-rules
title: "Elision rules"
summary: "Most signatures with references have no lifetimes written, because the compiler fills them in by three rules. Every elided input lifetime gets a parameter of its own. If there's exactly one input lifetime, every output gets it. In a method with `&self` or `&mut self`, every output gets `self`'s. This lesson applies them by hand, reads the errors that name the lifetimes `'1` and `'2`, finds the one parameter that carries two lifetimes, and writes `'_` where a type's lifetime would otherwise be hidden."
minutes: 40
objectives:
  - "Tell input lifetimes from output lifetimes, counting each `&` and each lifetime parameter of a type"
  - "Apply rule 1 and read the `'1` and `'2` it names in errors, as in a `&mut Vec<&str>` parameter"
  - "Apply rule 2, including the parameter with two lifetimes, `&[&str]`, and tie the output to the right one"
  - "Apply rule 3 to methods, and write the lifetimes out when the result comes from a parameter other than `self`"
  - "Write `'_` for a type's lifetime, as `mismatched_lifetime_syntaxes` asks, and predict any signature's expanded form"
sources:
  - title: The Rust Programming Language, Lifetime Elision
    url: https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html#lifetime-elision
  - title: The Rust Reference, Lifetime elision
    url: https://doc.rust-lang.org/reference/lifetime-elision.html
  - title: The Rustonomicon, Lifetime Elision
    url: https://doc.rust-lang.org/nomicon/lifetime-elision.html
resources:
  - title: Rust by Example, Elision
    url: https://doc.rust-lang.org/rust-by-example/scope/lifetime/elision.html
    kind: guide
    note: "Two functions written both ways, elided and expanded, side by side."
  - title: The Rustonomicon, Subtyping and Variance
    url: https://doc.rust-lang.org/nomicon/subtyping.html
    kind: reference
    note: "Why a `&mut Vec<&'2 str>` can't take a `&'1 str`: the note in rule 1's error links here. [[advanced-lifetimes]] covers it."
---

## Lifetimes the compiler fills in

[[ownership]] wrote `first_word` without any lifetime, and it compiled. It still does, in a new package, `elision`:

```console runnable
$ cargo new elision
    Creating binary (application) `elision` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn first_word(s: &str) -> &str {
    let bytes = s.as_bytes();

    for (i, &item) in bytes.iter().enumerate() {
        if item == b' ' {
            return &s[0..i];
        }
    }

    &s[..]
}

fn main() {
    let sentence = String::from("hello world");
    println!("{}", first_word(&sentence));
}
$ cargo run -q
hello
```

- `first_word` takes a `&str` and returns a slice of it, `&s[0..i]` or the whole of it, `&s[..]`. No lifetime is written, and none is asked for.

The Book: "The reason this function compiles without lifetime annotations is historical: In early versions (pre-1.0) of Rust, this code wouldn't have compiled, because every reference needed an explicit lifetime." It would have read `fn first_word<'a>(s: &'a str) -> &'a str`. "After writing a lot of Rust code, the Rust team found that Rust programmers were entering the same lifetime annotations over and over in particular situations. These situations were predictable and followed a few deterministic patterns."

"The patterns programmed into Rust's analysis of references are called the *lifetime elision rules*. These aren't rules for programmers to follow; they're a set of particular cases that the compiler will consider, and if your code fits these cases, you don't need to write the lifetimes explicitly." They read the signature only, never the body.

## Input and output lifetimes

"Lifetimes on function or method parameters are called *input lifetimes*, and lifetimes on return values are called *output lifetimes*."

Count every lifetime, not every parameter. Each `&` has one, written or not, and so does each lifetime parameter of a type: `Word<'a>`, from [[structs-and-methods]], has one, and `&[&str]` has two, the slice's and the elements'. A parameter without a reference, like `n: usize`, has none.

There are three rules. "The first rule applies to input lifetimes, and the second and third rules apply to output lifetimes. If the compiler gets to the end of the three rules and there are still references for which it can't figure out lifetimes, the compiler will stop with an error."

## Rule 1: a lifetime for each input

The Reference: "Each elided lifetime in the parameters becomes a distinct lifetime parameter." Distinct: no two elided input lifetimes are the same. `add_words` pushes the words of `text` into a vector of string slices:

```console runnable
$ cat src/main.rs
fn add_words(bag: &mut Vec<&str>, text: &str) {
    for word in text.split_whitespace() {
        bag.push(word);
    }
}

fn main() {
    let text = String::from("one two three");
    let mut bag = Vec::new();
    add_words(&mut bag, &text);
    println!("{bag:?}");
}
$ cargo build
   Compiling elision v0.1.0 (/home/learner/lab/elision)
error: lifetime may not live long enough
 --> src/main.rs:3:9
  |
1 | fn add_words(bag: &mut Vec<&str>, text: &str) {
  |                            -            - let's call the lifetime of this reference `'1`
  |                            |
  |                            let's call the lifetime of this reference `'2`
2 |     for word in text.split_whitespace() {
3 |         bag.push(word);
  |         ^^^^^^^^^^^^^^ argument requires that `'1` must outlive `'2`
  |
  = note: requirement occurs because of a mutable reference to `Vec<&str>`
  = note: mutable references are invariant over their type parameter
  = help: see <https://doc.rust-lang.org/nomicon/subtyping.html> for more information about variance
help: consider introducing a named lifetime parameter
  |
1 | fn add_words<'a>(bag: &mut Vec<&'a str>, text: &'a str) {
  |             ++++                ++              ++

error: could not compile `elision` (bin "elision") due to 1 previous error
```

- "lifetime may not live long enough", without a code. The two input lifetimes have no names, so the error gives them some: "let's call the lifetime of this reference `'1`" for `text`'s `&str`, and `'2` for the `&str` inside the `Vec`.
- "argument requires that `'1` must outlive `'2`": `bag.push(word)` puts a slice of `text` into a vector of `&'2 str`s, so it must last at least as long as `'2`. Rule 1 made them unrelated, so nothing says it does.
- "mutable references are invariant over their type parameter": through a `&mut Vec<&'2 str>`, the element type is fixed at `&'2 str` and can't be adjusted to fit. The Nomicon link explains variance; [[advanced-lifetimes]] covers it.
- The help names one lifetime for both. The `&mut` keeps its own elided lifetime: the vector is only borrowed for the call.

```console runnable
$ cat src/main.rs
fn add_words<'a>(bag: &mut Vec<&'a str>, text: &'a str) {
    for word in text.split_whitespace() {
        bag.push(word);
    }
}

fn main() {
    let text = String::from("one two three");
    let mut bag = Vec::new();
    add_words(&mut bag, &text);
    println!("{bag:?}");
}
$ cargo run -q
["one", "two", "three"]
```

Rule 1 doesn't touch lifetimes that are written: `'a` is now the same for the words in `bag` and for `text`, so `bag` can't outlive `text`.

## Rule 2: one input lifetime goes to every output

The Reference: "If there is exactly one lifetime used in the parameters (elided or not), that lifetime is assigned to all elided output lifetimes." `first_word` and the last lesson's `trimmed` are the simple case. A parameter without a lifetime doesn't count:

```console runnable
$ cat src/main.rs
fn word_at(text: &str, n: usize) -> &str {
    match text.split_whitespace().nth(n) {
        Some(word) => word,
        None => "",
    }
}

fn main() {
    let text = String::from("one two three");
    println!("[{}] [{}]", word_at(&text, 1), word_at(&text, 5));
}
$ cargo run -q
[two] []
```

- `n: usize` has no lifetime, so `text`'s is the only input lifetime, and the returned `&str` gets it: `fn word_at<'a>(text: &'a str, n: usize) -> &'a str`.
- `nth(5)` finds no sixth word, so the match returns `""`, a literal, which is valid for any lifetime.

One parameter can also carry two lifetimes:

```console runnable
$ cat src/main.rs
fn longest_word(words: &[&str]) -> &str {
    let mut best = "";
    for &word in words {
        if word.len() > best.len() {
            best = word;
        }
    }
    best
}

fn main() {
    let words = vec!["fig", "banana", "kiwi"];
    println!("{}", longest_word(&words));
}
$ cargo build
   Compiling elision v0.1.0 (/home/learner/lab/elision)
error[E0106]: missing lifetime specifier
 --> src/main.rs:1:36
  |
1 | fn longest_word(words: &[&str]) -> &str {
  |                        -------     ^ expected named lifetime parameter
  |
  = help: this function's return type contains a borrowed value, but the signature does not say which one of `words`'s 2 lifetimes it is borrowed from
help: consider introducing a named lifetime parameter
  |
1 | fn longest_word<'a>(words: &'a [&'a str]) -> &'a str {
  |                ++++         ++   ++           ++

For more information about this error, try `rustc --explain E0106`.
error: could not compile `elision` (bin "elision") due to 1 previous error
```

- E0106 again, with a new help line: "the signature does not say which one of `words`'s 2 lifetimes it is borrowed from". `&[&str]` is a borrowed slice of borrowed strings: one lifetime for the slice, one for the strings in it.
- The suggestion ties both to `'a`, which compiles. It isn't the best answer, though: the result is one of the words, so it borrows from the strings, not from the slice that lists them.

Tie the output to the elements only:

```console runnable
$ cat src/main.rs
fn longest_word<'a>(words: &[&'a str]) -> &'a str {
    let mut best = "";
    for &word in words {
        if word.len() > best.len() {
            best = word;
        }
    }
    best
}

fn main() {
    let text = String::from("fig banana kiwi");
    let best;
    {
        let words: Vec<&str> = text.split_whitespace().collect();
        best = longest_word(&words);
    }
    println!("{best}");
}
$ cargo run -q
banana
```

- `words: &[&'a str]`: the slice keeps an elided lifetime of its own, by rule 1, and the words have `'a`, like the result.
- `words` is a `Vec` made in the inner block and dropped at its end, and `best` is printed after it. That's fine: `best` borrows from `text`, which lives on. With `&'a [&'a str]`, as suggested, this `main` would be E0597, for `words`.

## Rule 3: methods return from self

The Book: "if there are multiple input lifetime parameters, but one of them is `&self` or `&mut self` because this is a method, the lifetime of `self` is assigned to all output lifetime parameters. This third rule makes methods much nicer to read and write because fewer symbols are necessary." A `Doc` owns its text, and two methods return parts of it:

```console runnable
$ cat src/main.rs
struct Doc {
    text: String,
}

impl Doc {
    fn title(&self) -> &str {
        match self.text.lines().next() {
            Some(line) => line,
            None => "",
        }
    }

    fn line_with(&self, word: &str) -> Option<&str> {
        for line in self.text.lines() {
            if line.contains(word) {
                return Some(line);
            }
        }
        None
    }
}

fn main() {
    let doc = Doc {
        text: String::from("Release notes\nfaster builds\nfewer bugs"),
    };
    let found;
    {
        let word = String::from("bugs");
        found = doc.line_with(&word);
    }
    println!("{} / {found:?}", doc.title());
}
$ cargo run -q
Release notes / Some("fewer bugs")
```

- `title(&self) -> &str` has one input lifetime, `self`'s, so rule 2 already gives it to the output.
- `line_with(&self, word: &str) -> Option<&str>` has two, `self`'s and `word`'s, so rule 2 can't decide. Rule 3 does: the output gets `self`'s. Expanded: `fn line_with<'a, 'b>(&'a self, word: &'b str) -> Option<&'a str>`.
- `main` drops `word` before printing `found`, and that's fine: `found` borrows `doc`, not `word`.

Rule 3 assumes the result comes from `self`. Here it doesn't always:

```console runnable
$ cat src/main.rs
struct Doc {
    text: String,
}

impl Doc {
    fn title_or(&self, fallback: &str) -> &str {
        match self.text.lines().next() {
            Some(line) => line,
            None => fallback,
        }
    }
}

fn main() {
    let doc = Doc {
        text: String::new(),
    };
    println!("{}", doc.title_or("untitled"));
}
$ cargo build
   Compiling elision v0.1.0 (/home/learner/lab/elision)
error: lifetime may not live long enough
  --> src/main.rs:7:9
   |
 6 |       fn title_or(&self, fallback: &str) -> &str {
   |                   -                - let's call the lifetime of this reference `'1`
   |                   |
   |                   let's call the lifetime of this reference `'2`
 7 | /         match self.text.lines().next() {
 8 | |             Some(line) => line,
 9 | |             None => fallback,
10 | |         }
   | |_________^ method was supposed to return data with lifetime `'2` but it is returning data with lifetime `'1`
   |
help: consider introducing a named lifetime parameter and update trait if needed
   |
 6 |     fn title_or<'a>(&self, fallback: &'a str) -> &'a str {
   |                ++++                   ++          ++

error: could not compile `elision` (bin "elision") due to 1 previous error
```

- The same `'1` and `'2` labels: `'2` for `&self`, `'1` for `fallback`.
- "method was supposed to return data with lifetime `'2` but it is returning data with lifetime `'1`": rule 3 gave the output `self`'s lifetime, `'2`, and the `match` can return `fallback`, with `'1`.
- The help ties only `fallback` to the output. Take it:

```console runnable
$ cat src/main.rs
struct Doc {
    text: String,
}

impl Doc {
    fn title_or<'a>(&self, fallback: &'a str) -> &'a str {
        match self.text.lines().next() {
            Some(line) => line,
            None => fallback,
        }
    }
}

fn main() {
    let doc = Doc {
        text: String::new(),
    };
    println!("{}", doc.title_or("untitled"));
}
$ cargo build
   Compiling elision v0.1.0 (/home/learner/lab/elision)
error: lifetime may not live long enough
 --> src/main.rs:8:27
  |
6 |     fn title_or<'a>(&self, fallback: &'a str) -> &'a str {
  |                 --  - let's call the lifetime of this reference `'1`
  |                 |
  |                 lifetime `'a` defined here
7 |         match self.text.lines().next() {
8 |             Some(line) => line,
  |                           ^^^^ method was supposed to return data with lifetime `'a` but it is returning data with lifetime `'1`
  |
help: consider reusing a named lifetime parameter and update trait if needed
  |
6 |     fn title_or<'a>(&'a self, fallback: &'a str) -> &'a str {
  |                      ++

error: could not compile `elision` (bin "elision") due to 1 previous error
```

- Now the other arm fails: `line` comes from `self.text`, with `self`'s lifetime, `'1` this time, and the output has `'a`.
- The second help adds `'a` to `&self` as well: "consider reusing a named lifetime parameter".

```console runnable
$ cat src/main.rs
struct Doc {
    text: String,
}

impl Doc {
    fn title_or<'a>(&'a self, fallback: &'a str) -> &'a str {
        match self.text.lines().next() {
            Some(line) => line,
            None => fallback,
        }
    }
}

fn main() {
    let doc = Doc {
        text: String::new(),
    };
    println!("{}", doc.title_or("untitled"));
}
$ cargo run -q
untitled
```

When the result can come from `self` or from another parameter, every source is tied, as with `longest`. The elision rules only cover the case where `self` is the one source.

## When the rules run out

The Book walks `longest` through the rules: rule 1 gives `x` and `y` a lifetime each, "the second rule doesn't apply, because there is more than one input lifetime. The third rule doesn't apply either, because `longest` is a function rather than a method". An output lifetime is left without a value, and that's E0106. A function with no input lifetime at all, like [[ownership]]'s `dangle`, ends the same way.

## Write `'_` for a type's lifetime

An elided lifetime can hide entirely, in a type with a lifetime parameter:

```console runnable
$ cat src/main.rs
struct Word<'a> {
    text: &'a str,
    start: usize,
}

fn first_word(line: &str) -> Word {
    let text = line.split_whitespace().next().unwrap_or("");
    let start = line.find(text).unwrap_or(0);
    Word { text, start }
}

fn main() {
    let line = String::from("  borrowed words");
    let word = first_word(&line);
    println!("{} at byte {}", word.text, word.start);
}
$ cargo build
   Compiling elision v0.1.0 (/home/learner/lab/elision)
warning: hiding a lifetime that's elided elsewhere is confusing
 --> src/main.rs:6:21
  |
6 | fn first_word(line: &str) -> Word {
  |                     ^^^^     ^^^^ the same lifetime is hidden here
  |                     |
  |                     the lifetime is elided here
  |
  = help: the same lifetime is referred to in inconsistent ways, making the signature confusing
  = note: `#[warn(mismatched_lifetime_syntaxes)]` on by default
help: use `'_` for type paths
  |
6 | fn first_word(line: &str) -> Word<'_> {
  |                                  ++++

warning: `elision` (bin "elision") generated 1 warning (run `cargo fix --bin "elision" -p elision` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
```

- It compiles: `Word` in the return type has an elided lifetime, and rule 2 gives it `line`'s.
- "hiding a lifetime that's elided elsewhere is confusing": the warning `mismatched_lifetime_syntaxes`, on by default. The return type has a lifetime that nothing shows: `Word` looks like a type that owns its data.
- "the lifetime is elided here" points at `&str`, and "the same lifetime is hidden here" at `Word`: one lifetime, written two different ways.
- The help: "use `'_` for type paths". `'_` is the **placeholder lifetime**. The Reference: "The placeholder lifetime, `'_`, can also be used to have a lifetime inferred in the same way. For lifetimes in paths, using `'_` is preferred."

```console runnable
$ cat src/main.rs
struct Word<'a> {
    text: &'a str,
    start: usize,
}

fn first_word(line: &str) -> Word<'_> {
    let text = line.split_whitespace().next().unwrap_or("");
    let start = line.find(text).unwrap_or(0);
    Word { text, start }
}

fn main() {
    let line = String::from("  borrowed words");
    let word = first_word(&line);
    println!("{} at byte {}", word.text, word.start);
}
$ cargo run -q
borrowed at byte 2
```

`Word<'_>` reads "a `Word` that borrows something", and the elision rules decide what. Two lints watch for hidden lifetimes:

```console runnable
$ rustc -W help | grep -E "elided-lifetimes-in-paths|mismatched-lifetime-syntaxes"
                                  elided-lifetimes-in-paths  allow    hidden lifetime parameters in types are deprecated
                               mismatched-lifetime-syntaxes  warn     detects when a lifetime uses different syntax between arguments and return values
                              rust-2018-idioms  bare-trait-objects, unused-extern-crates, ellipsis-inclusive-range-patterns, elided-lifetimes-in-paths, explicit-outlives-requirements
```

- `mismatched-lifetime-syntaxes` is `warn`: it fires when the same lifetime is shown in one place and hidden in another, as in `first_word`.
- `elided-lifetimes-in-paths` is `allow`: off unless asked for, it would flag every hidden lifetime in a type, inputs included. "hidden lifetime parameters in types are deprecated".
- The last line is the `rust-2018-idioms` group, which includes it. `#![warn(rust_2018_idioms)]` at the top of a crate turns them all on.

## Predicting any signature

The Reference lists signatures with their lifetimes elided, and the same signatures expanded, the way the compiler reads them. A selection:

| Elided | Expanded |
| --- | --- |
| `fn print1(s: &str);` | `fn print3<'a>(s: &'a str);` |
| `fn debug1(lvl: usize, s: &str);` | `fn debug2<'a>(lvl: usize, s: &'a str);` |
| `fn substr1(s: &str, until: usize) -> &str;` | `fn substr2<'a>(s: &'a str, until: usize) -> &'a str;` |
| `fn get_mut1(&mut self) -> &mut dyn T;` | `fn get_mut2<'a>(&'a mut self) -> &'a mut dyn T;` |
| `fn args1<T: ToCStr>(&mut self, args: &[T]) -> &mut Command;` | `fn args2<'a, 'b, T: ToCStr>(&'a mut self, args: &'b [T]) -> &'a mut Command;` |
| `fn new1(buf: &mut [u8]) -> Thing<'_>;` | `fn new3<'a>(buf: &'a mut [u8]) -> Thing<'a>;` |
| `fn get_str() -> &str;` | an error: "there are no parameters to infer from" |
| `fn frob(s: &str, t: &str) -> &str;` | an error: "ambiguous if it is borrowed from the first or second parameter" |

- `print` and `debug` have no output: rule 1 is all there is.
- `substr` is rule 2: `until` has no lifetime. `get_mut` is rule 2 as well: `&mut self` is the only input lifetime.
- `args` is rule 3: two input lifetimes, `self`'s and the slice's, and the output gets `self`'s.
- `new` is rule 2, with `'_` in a type: "elided - preferred", over `Thing` alone.
- `dyn T` is a trait object, which [[trait-objects-and-advanced-traits]] covers. Its own elided lifetime follows other rules.

## Check yourself

```quiz
id: count-input-lifetimes
question: "How many input lifetimes does `fn add(bag: &mut Vec<&str>, text: &str, limit: usize)` have, and how does rule 1 relate them?"
options:
  - text: "Three, all distinct: the `&mut`, the `&str` inside the `Vec`, and `text`'s `&str`"
    correct: true
  - text: "Two, one per reference parameter"
    why: "`bag` carries two: the `&mut` and the `&str` elements. Count lifetimes, not parameters."
  - text: "Three, all the same"
    why: "Rule 1 makes each elided input lifetime \"a distinct lifetime parameter\"."
explain: "`limit` has none. And because they're distinct, pushing `text`'s words into `bag` fails until they share a name."
```

```quiz
id: rule-two-usize
question: "Why does `fn word_at(text: &str, n: usize) -> &str` compile without lifetimes, when `longest(x: &str, y: &str) -> &str` doesn't?"
options:
  - text: "`n` has no lifetime, so `text`'s is the only input lifetime, and rule 2 gives it to the output"
    correct: true
  - text: "The compiler reads the body and sees that the result comes from `text`"
    why: "The elision rules read only the signature."
  - text: "Functions with a `usize` parameter skip lifetime checks"
    why: "Lifetimes are checked the same way: rule 2 just has exactly one lifetime to work with."
explain: "Rule 2: \"If there is exactly one lifetime used in the parameters (elided or not), that lifetime is assigned to all elided output lifetimes.\""
```

```quiz
id: slice-of-slices
question: "`fn longest_word(words: &[&str]) -> &str` is E0106, with the help \"which one of `words`'s 2 lifetimes\". Which signature lets a caller drop the `Vec` of words and keep the result?"
options:
  - text: "`fn longest_word<'a>(words: &[&'a str]) -> &'a str`"
    correct: true
  - text: "`fn longest_word<'a>(words: &'a [&'a str]) -> &'a str`"
    why: "It compiles, as the help suggests, but ties the result to the slice too, so the `Vec` must outlive it."
  - text: "`fn longest_word<'a>(words: &'a [&str]) -> &'a str`"
    why: "The result is one of the words, with the words' lifetime, not the slice's: this body doesn't compile."
explain: "The result is a word, so it borrows what the words borrow."
```

```quiz
id: rule-three-source
question: "In `fn line_with(&self, word: &str) -> Option<&str>`, what does the returned `&str` borrow, by the elision rules?"
options:
  - text: "`self`: rule 3 gives the output `self`'s lifetime"
    correct: true
  - text: "`word`, the last parameter"
    why: "Order doesn't matter. In a method with `&self`, rule 3 picks `self`."
  - text: "Nothing: it's E0106"
    why: "Two input lifetimes would be E0106 in a function. In a method with `&self`, rule 3 settles it."
explain: "So a caller can drop `word` while it still uses the result, as `main` did."
```

```quiz
id: rule-three-wrong
question: "`fn title_or(&self, fallback: &str) -> &str` can return `fallback`, and fails. What's the fix?"
options:
  - text: "Name one lifetime for `&self`, `fallback` and the output, since the result can come from either"
    correct: true
  - text: "Tie only `fallback` to the output, as the first help suggests"
    why: "Then the arm that returns a line of `self.text` fails: the result can come from both."
  - text: "Return `&'static str`"
    why: "Neither `self`'s text nor `fallback` lives for the whole program."
explain: "Rule 3 assumes the result comes from `self`. When it doesn't always, write the lifetimes out."
```

```quiz
id: placeholder-lifetime
question: "Why write `fn first_word(line: &str) -> Word<'_>` rather than `-> Word`, when both compile the same?"
options:
  - text: "`'_` shows that `Word` borrows: without it, the lifetime is hidden, and `mismatched_lifetime_syntaxes` warns"
    correct: true
  - text: "`'_` makes the result live longer"
    why: "It's the same elided lifetime, filled in by the same rules: rule 2 gives it `line`'s."
  - text: "`-> Word` is an error"
    why: "It compiles, with a warning: \"hiding a lifetime that's elided elsewhere is confusing\"."
explain: "The Reference: \"For lifetimes in paths, using `'_` is preferred.\""
```

```quiz
id: expanded-args
question: "What's the expanded form of `fn args<T: ToCStr>(&mut self, args: &[T]) -> &mut Command`?"
options:
  - text: "`fn args<'a, 'b, T: ToCStr>(&'a mut self, args: &'b [T]) -> &'a mut Command`"
    correct: true
  - text: "`fn args<'a, T: ToCStr>(&'a mut self, args: &'a [T]) -> &'a mut Command`"
    why: "Rule 1 makes the two input lifetimes distinct."
  - text: "It's E0106: there are two input lifetimes"
    why: "It's a method with `&mut self`, so rule 3 gives the output `self`'s lifetime."
explain: "Rule 1 for the inputs, rule 3 for the output."
```

```command
id: lint-mismatched
question: "List rustc's lints, and keep only the line for `mismatched-lifetime-syntaxes`, with its default level."
accept: [rustc -W help | grep mismatched-lifetime-syntaxes]
pattern: '^rustc -W help \| grep .*mismatched'
placeholder: rustc -W help | …
```

## Practice

```task
id: rule-one
title: Rule 1 in a vector
goal: |
  `~/lab/crates/tagbag` gathers the tags of posts into a vector of string slices, and neither function compiles: each pushes slices with one elided lifetime into a vector of slices with another, "lifetime may not live long enough". Name the lifetimes that must match:

  - `collect_tags(tags, post)` adds each word of `post` that starts with `#` to `tags`, without the `#`, in order
  - `merge(tags, more)` adds the tags in `more` to the end of `tags`
  - after a `merge`, the list `more` can be dropped while `tags` is still in use: only the tags themselves must live on
hints:
  - "The error names the lifetimes `'1` and `'2`. Give the slices in the vector and the slices pushed into it one name, `'a`: `pub fn collect_tags<'a>(tags: &mut Vec<&'a str>, post: &'a str)`."
  - "`more: &[&str]` has two lifetimes: the slice's and the tags'. Only the tags go into `tags`, so only they get `'a`: `more: &[&'a str]`."
folder: /home/learner/lab/crates/tagbag
setup: |
  @include shared/elision-rules.sh
checks:
  - name: tagbag passes the tests
    run: |
      sy-test /home/learner/lab/crates/tagbag <<'RS'
      use tagbag::{collect_tags, merge};

      #[test]
      fn tags_from_posts() {
          let post = String::from("#rust again");
          let mut tags = Vec::new();
          collect_tags(&mut tags, "shipping #rust 1.99 #release");
          collect_tags(&mut tags, "no tags");
          collect_tags(&mut tags, &post);
          assert_eq!(tags, ["rust", "release", "rust"]);
      }

      #[test]
      fn merged_tags_outlive_the_list() {
          let post = String::from("#a #b");
          let mut all = vec!["first"];
          {
              let more = vec![&post[..2], &post[3..]];
              merge(&mut all, &more);
          }
          assert_eq!(all, ["first", "#a", "#b"]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/tagbag
    expect: ok
solution: |
  cd /home/learner/lab/crates/tagbag
  cat > src/lib.rs <<'RS'
  /// Adds the tags of `post` to `tags`, in order: each word that starts with `#`, without the `#`.
  pub fn collect_tags<'a>(tags: &mut Vec<&'a str>, post: &'a str) {
      for word in post.split_whitespace() {
          if let Some(tag) = word.strip_prefix('#') {
              tags.push(tag);
          }
      }
  }

  /// Adds the tags in `more` to the end of `tags`.
  pub fn merge<'a>(tags: &mut Vec<&'a str>, more: &[&'a str]) {
      for &tag in more {
          tags.push(tag);
      }
  }
  RS
  cargo build
```

```task
id: rule-three
title: When rule 3 is wrong
goal: |
  `~/lab/crates/shelf` keeps book titles. `find` compiles: rule 3 ties its result to `self`, which is right. `find_or` doesn't: it can return `default`, which rule 3 knows nothing about. Fix `find_or` by naming its lifetimes, and leave `find` as it is:

  - `find(word)` returns the first title that contains `word`, or `None`
  - `find_or(word, default)` returns the first title that contains `word`, or `default`
  - a caller can drop `word` before it uses either result, and `default` can be a `String`
hints:
  - "The result of `find_or` comes from `self` or from `default`, never from `word`."
  - "`pub fn find_or<'a>(&'a self, word: &str, default: &'a str) -> &'a str`: `word` keeps its own elided lifetime."
folder: /home/learner/lab/crates/shelf
setup: |
  @include shared/elision-rules.sh
checks:
  - name: shelf passes the tests
    run: |
      sy-test /home/learner/lab/crates/shelf <<'RS'
      use shelf::Shelf;

      fn shelf() -> Shelf {
          Shelf::new(&["The Rust Programming Language", "Programming Rust", "Rust in Action"])
      }

      #[test]
      fn find_a_title() {
          let s = shelf();
          assert_eq!(s.find("Action"), Some("Rust in Action"));
          assert_eq!(s.find("Programming"), Some("The Rust Programming Language"));
          assert_eq!(s.find("Go"), None);
      }

      #[test]
      fn find_or_a_default() {
          let s = shelf();
          assert_eq!(s.find_or("Action", "none"), "Rust in Action");
          assert_eq!(s.find_or("Go", "none"), "none");
      }

      #[test]
      fn the_word_is_dropped_first() {
          let s = shelf();
          let default = String::from("nothing found");
          let (a, b);
          {
              let word = String::from("Rust");
              a = s.find(&word);
              b = s.find_or(&word, &default);
          }
          assert_eq!(a, Some("The Rust Programming Language"));
          assert_eq!(b, "The Rust Programming Language");
      }

      #[test]
      fn the_default_is_a_string() {
          let s = shelf();
          let default = String::from("nothing found");
          assert_eq!(s.find_or("Haskell", &default), "nothing found");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shelf
    expect: ok
solution: |
  cd /home/learner/lab/crates/shelf
  cat > src/lib.rs <<'RS'
  /// Books on a shelf, by title.
  pub struct Shelf {
      books: Vec<String>,
  }

  impl Shelf {
      pub fn new(titles: &[&str]) -> Shelf {
          let mut books = Vec::new();
          for title in titles {
              books.push(title.to_string());
          }
          Shelf { books }
      }

      /// The first title that contains `word`.
      pub fn find(&self, word: &str) -> Option<&str> {
          for book in &self.books {
              if book.contains(word) {
                  return Some(book.as_str());
              }
          }
          None
      }

      /// The first title that contains `word`, or `default` if none does.
      pub fn find_or<'a>(&'a self, word: &str, default: &'a str) -> &'a str {
          match self.find(word) {
              Some(title) => title,
              None => default,
          }
      }
  }
  RS
  cargo build
```

```task
id: hidden-lifetimes
title: Show the hidden lifetimes
goal: |
  `~/lab/crates/spans` splits a line into `Span`s, words that borrow from the line, with the byte where each starts. `spans` and `first_capital` hide the lifetime of the `Span`s they return, and `longest_word` doesn't compile: E0106, for its parameter's two lifetimes. Fix the signatures; the bodies are right:

  - `spans(line)` returns the words of `line`, in order, each with the byte it starts at
  - `first_capital(line)` returns the first word that starts with an uppercase letter, or `None`
  - `longest_word(spans)` returns the text of the longest span, the first on a tie, or `""` for none, and the result can outlive the list of spans
  - no lifetime is hidden, and none is written where elision would do: Clippy and `mismatched_lifetime_syntaxes` are clean
hints:
  - "Rule 2 already ties the returned `Span`s to `line`. Show it with the placeholder: `-> Vec<Span<'_>>` and `-> Option<Span<'_>>`."
  - "`&[Span]` has two lifetimes, the slice's and the spans'. The result is a span's text, so it borrows what the spans borrow: `pub fn longest_word<'a>(spans: &[Span<'a>]) -> &'a str`."
folder: /home/learner/lab/crates/spans
setup: |
  @include shared/elision-rules.sh
checks:
  - name: spans passes the tests
    run: |
      sy-test /home/learner/lab/crates/spans <<'RS'
      use spans::{Span, first_capital, longest_word, spans};

      #[test]
      fn words_and_where_they_start() {
          let expected = [
              Span { text: "to", start: 2 },
              Span { text: "be", start: 5 },
              Span { text: "or", start: 9 },
          ];
          assert_eq!(spans("  to be  or"), expected);
          assert!(spans("   ").is_empty());
      }

      #[test]
      fn the_first_capital() {
          let expected = Span { text: "Ferris", start: 5 };
          assert_eq!(first_capital("meet Ferris and Corro"), Some(expected));
          assert_eq!(first_capital("no capitals"), None);
      }

      #[test]
      fn the_longest_outlives_the_list() {
          let line = String::from("a few longer words");
          let best;
          {
              let list = spans(&line);
              best = longest_word(&list);
          }
          assert_eq!(best, "longer");
          assert_eq!(longest_word(&[]), "");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/spans
    expect: ok
solution: |
  cd /home/learner/lab/crates/spans
  cat > src/lib.rs <<'RS'
  /// A word of a line, and the byte it starts at.
  #[derive(Debug, PartialEq)]
  pub struct Span<'a> {
      pub text: &'a str,
      pub start: usize,
  }

  /// The words of `line`, in order, each with the byte it starts at.
  pub fn spans(line: &str) -> Vec<Span<'_>> {
      let mut out = Vec::new();
      let mut start = None;
      for (i, c) in line.char_indices() {
          match (c.is_whitespace(), start) {
              (false, None) => start = Some(i),
              (true, Some(s)) => {
                  out.push(Span {
                      text: &line[s..i],
                      start: s,
                  });
                  start = None;
              }
              _ => {}
          }
      }
      if let Some(s) = start {
          out.push(Span {
              text: &line[s..],
              start: s,
          });
      }
      out
  }

  /// The first word of `line` that starts with an uppercase letter.
  pub fn first_capital(line: &str) -> Option<Span<'_>> {
      for span in spans(line) {
          let first = span.text.chars().next().unwrap_or(' ');
          if first.is_uppercase() {
              return Some(span);
          }
      }
      None
  }

  /// The text of the longest span, the first of them on a tie, or "" if there are none.
  pub fn longest_word<'a>(spans: &[Span<'a>]) -> &'a str {
      let mut best = "";
      for span in spans {
          if span.text.len() > best.len() {
              best = span.text;
          }
      }
      best
  }
  RS
  cargo build
```
