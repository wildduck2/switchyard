---
id: subtyping-and-variance
title: "Subtyping and variance"
summary: "A `&'static str` can be passed where a `&'a str` is wanted because a longer lifetime is a subtype of a shorter one. Whether that carries through a generic type is its variance: `&T`, `Box<T>` and `Vec<T>` are covariant and pass it on, `&mut T` and `Cell<T>` are invariant and don't, and a function pointer is contravariant in what it takes. This lesson sees invariance reject an assignment through `&mut`, reads the compiler's notes about it, works out a struct's variance from its fields, and fixes the `&'a mut self` that borrows a value for the rest of its life."
minutes: 45
objectives:
  - "Explain why a `&'static str` can be used as a `&'a str`, in terms of subtyping"
  - "Say whether a type is covariant, contravariant or invariant in a parameter, from the variance table and its fields"
  - "See invariance reject an assignment through `&mut T`, and read the compiler's variance notes"
  - "Fix a method that takes `&'a mut self` and borrows its value for its whole life"
sources:
  - title: "The Rustonomicon, Subtyping and Variance"
    url: https://doc.rust-lang.org/nomicon/subtyping.html
  - title: "The Rust Reference, Subtyping and Variance"
    url: https://doc.rust-lang.org/reference/subtyping.html
resources:
  - title: "Rust Compiler Development Guide, Variance"
    url: https://rustc-dev-guide.rust-lang.org/variance.html
    kind: guide
    note: "How rustc works out the variance of every type's parameters: each use of a parameter adds a constraint, and the constraints are solved by iterating to a fixed point, on a lattice whose bottom is invariant."
---

## Lifetimes have subtypes

Module 10 wrote functions whose parameters share one lifetime, `fn longest<'a>(x: &'a str, y: &'a str)`, and called them with references that lived for different lengths of time. That works because of **subtyping**. The Rustonomicon: "Subtyping is the idea that one type can be used in place of another." For lifetimes, "'long <: 'short if and only if 'long defines a region of code that completely contains 'short": a longer lifetime is a subtype of a shorter one, `<:` meaning "is a subtype of". `~/lab/variance` is a binary for trying it:

```console runnable
$ cargo new variance
    Creating binary (application) `variance` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn debug<'a>(a: &'a str, b: &'a str) {
    println!("a = {a:?} b = {b:?}");
}

fn main() {
    let hello: &'static str = "hello";
    {
        let world = String::from("world");
        let world = &world;
        debug(hello, world);
    }
}
$ cargo run -q
a = "hello" b = "world"
```

- `debug` takes two `&'a str` with the same `'a`. `hello` is a `&'static str`, and `world` borrows a `String` that lives only inside the block.
- The compiler picks `'a` as `world`'s lifetime, and passes `hello` as a `&'a str`: `&'static str` is a subtype of `&'a str`, since `'static` contains every other lifetime. The Reference: "Since 'static outlives the lifetime parameter 'a, &'static str is a subtype of &'a str."
- Using a subtype where its supertype is expected is safe: a reference that's valid for longer is certainly valid for the shorter time asked of it.

Without subtyping, `hello` and `world` would be different types, and nothing could take both. "Subtyping is restricted to two cases: variance with respect to lifetimes and between types with higher ranked lifetimes." Lesson 2 is about the second. Types without lifetimes have no subtypes at all.

## Not through every type

`&'static str` is a subtype of `&'a str`. Is `&mut &'static str` a subtype of `&mut &'a str`? The Rustonomicon's example says it can't be:

```console runnable
$ cat src/main.rs
fn assign<T>(input: &mut T, val: T) {
    *input = val;
}

fn main() {
    let mut hello: &'static str = "hello";
    {
        let world = String::from("world");
        assign(&mut hello, &world);
    }
    println!("{hello}");
}
$ cargo build -q
error[E0597]: `world` does not live long enough
  --> src/main.rs:9:28
   |
 6 |     let mut hello: &'static str = "hello";
   |                    ------------ type annotation requires that `world` is borrowed for `'static`
 7 |     {
 8 |         let world = String::from("world");
   |             ----- binding `world` declared here
 9 |         assign(&mut hello, &world);
   |                            ^^^^^^ borrowed value does not live long enough
10 |     }
   |     - `world` dropped here while still borrowed

For more information about this error, try `rustc --explain E0597`.
error: could not compile `variance` (bin "variance") due to 1 previous error
```

- `assign` takes a `&mut T` and a `T` of the same type, and writes one through the other.
- `&mut hello` is a `&mut &'static str`. If it could be passed as a `&mut &'a str`, with `'a` the block's lifetime, `assign` could store `&world` in `hello`. After the block, `world` is dropped, and `println!` would read freed memory.
- So it can't: `T` must be exactly `&'static str`, and then `&world` must be a `&'static str` too. E0597: "type annotation requires that `world` is borrowed for `'static`", and `world` is "dropped here while still borrowed".

Whether a subtype relation passes through a generic type is the type's **variance**. The Reference names three kinds:

- "F<T> is covariant over T if T being a subtype of U implies that F<T> is a subtype of F<U> (subtyping \"passes through\")";
- "F<T> is contravariant over T if T being a subtype of U implies that F<U> is a subtype of F<T>";
- "F<T> is invariant over T otherwise (no subtyping relation can be derived)".

`&'a T` is covariant over `T`: a `&&'static str` is a `&&'a str`, since nothing can be written through it. `&'a mut T` is invariant over `T`, because something can.

## The variance table

```diagram variance-table
The variance of the standard types in a lifetime `'a` and a type parameter `T`.
```

- A type that can only be read through, `&T`, `Box<T>`, `Vec<T>`, an array, `*const T`, is covariant.
- A type that can be written through, `&mut T`, `*mut T`, and `Cell<T>`, `RefCell<T>` and `UnsafeCell<T>`, which can be written through a `&`, is invariant. The Rustonomicon: "UnsafeCell<T> having interior mutability gives it the same variance properties as &mut T".
- Every reference is covariant in its own lifetime `'a`: `&'static mut T` can be used as a shorter `&'a mut T`. It's the `T` behind a `&mut` that can't change.
- A function pointer is covariant in what it returns and contravariant in what it takes, which comes later in this lesson.

Each line can be tried by returning a value with a longer lifetime as one with a shorter:

```console runnable
$ cat src/main.rs
use std::cell::Cell;

fn shrink_ref<'a>(r: &'a &'static str) -> &'a &'a str {
    r
}

fn shrink_vec<'a>(v: Vec<&'static str>) -> Vec<&'a str> {
    v
}

fn shrink_mut<'a>(r: &'a mut &'static str) -> &'a mut &'a str {
    r
}

fn shrink_cell<'a>(c: Cell<&'static str>) -> Cell<&'a str> {
    c
}

fn main() {}
$ cargo build -q
error: lifetime may not live long enough
  --> src/main.rs:12:5
   |
11 | fn shrink_mut<'a>(r: &'a mut &'static str) -> &'a mut &'a str {
   |               -- lifetime `'a` defined here
12 |     r
   |     ^ returning this value requires that `'a` must outlive `'static`
   |
   = note: requirement occurs because of a mutable reference to `&str`
   = note: mutable references are invariant over their type parameter
   = help: see <https://doc.rust-lang.org/nomicon/subtyping.html> for more information about variance

error: lifetime may not live long enough
  --> src/main.rs:16:5
   |
15 | fn shrink_cell<'a>(c: Cell<&'static str>) -> Cell<&'a str> {
   |                -- lifetime `'a` defined here
16 |     c
   |     ^ returning this value requires that `'a` must outlive `'static`
   |
   = note: requirement occurs because of the type `Cell<&str>`, which makes the generic argument `&str` invariant
   = note: the struct `Cell<T>` is invariant over the parameter `T`
   = help: see <https://doc.rust-lang.org/nomicon/subtyping.html> for more information about variance

error: could not compile `variance` (bin "variance") due to 2 previous errors
```

- `shrink_ref` and `shrink_vec` compile: `&T` and `Vec<T>` are covariant, so `&&'static str` is a `&&'a str`, and `Vec<&'static str>` a `Vec<&'a str>`. A `Vec` owns its elements, so once the `Vec<&'a str>` is all that's left, nothing remembers they were `'static`. The Rustonomicon says it of a `Box<&'static str>` moved into a `Box<&'b str>`: "as soon as we moved hello to a variable that only knew it was alive for 'b, we destroyed the only thing in the universe that remembered it lived for longer!"
- `shrink_mut` doesn't: "lifetime may not live long enough", "returning this value requires that `'a` must outlive `'static`". The notes say why, "requirement occurs because of a mutable reference to `&str`", and "mutable references are invariant over their type parameter".
- `shrink_cell` gets the same error, with the notes naming the type: "the struct `Cell<T>` is invariant over the parameter `T`".
- Both point to the Rustonomicon's chapter, this lesson's first source, with "for more information about variance".

## Function pointers

A function pointer `fn(&'a str)` is called with a `&'a str`. A function that takes any `&str` can stand in for one that only takes `&'static str`, but not the other way round:

```console runnable
$ cat src/main.rs
fn any_str(s: &str) {
    println!("any: {s}");
}

fn static_str(s: &'static str) {
    println!("static: {s}");
}

fn call<'a>(input: &'a str, f: fn(&'a str)) {
    f(input);
}

fn main() {
    let wide: fn(&'static str) = any_str;
    wide("hello");

    let owned = String::from("world");
    call(&owned, any_str);
    call(&owned, static_str);
}
$ cargo build -q
error[E0597]: `owned` does not live long enough
  --> src/main.rs:19:10
   |
17 |     let owned = String::from("world");
   |         ----- binding `owned` declared here
18 |     call(&owned, any_str);
19 |     call(&owned, static_str);
   |          ^^^^^^  ---------- coercion requires that `owned` is borrowed for `'static`
   |          |
   |          borrowed value does not live long enough
20 | }
   | - `owned` dropped here while still borrowed

For more information about this error, try `rustc --explain E0597`.
error: could not compile `variance` (bin "variance") due to 1 previous error
```

- `let wide: fn(&'static str) = any_str;` compiles. `any_str` accepts a reference of any lifetime, so it certainly accepts a `'static` one: `fn(&'a str)` is a subtype of `fn(&'static str)`, the inverse of `&'static str <: &'a str`. That's **contravariance**.
- `call(&owned, any_str)` compiles too: `any_str` fits `fn(&'a str)` for any `'a`.
- `call(&owned, static_str)` doesn't. `static_str` only takes `&'static str`, so `'a` must be `'static`, and `&owned` must then live forever: "coercion requires that `owned` is borrowed for `'static`".
- The Rustonomicon: "the only source of contravariance in the language is the arguments to a function, which is why it really doesn't come up much in practice."

## A struct's variance

A struct, enum or union gets its variance from its fields. "The variance of other struct, enum, and union types is decided by looking at the variance of the types of their fields. If the parameter is used in positions with different variances then the parameter is invariant."

```console runnable
$ cat src/main.rs
use std::cell::Cell;

struct Plain<'a> {
    name: &'a str,
}

struct Shared<'a> {
    name: Cell<&'a str>,
}

fn plain<'a>(p: Plain<'static>) -> Plain<'a> {
    p
}

fn shared<'a>(s: Shared<'static>) -> Shared<'a> {
    s
}

fn main() {
    let p = plain(Plain { name: "p" });
    let s = shared(Shared {
        name: Cell::new("s"),
    });
    println!("{} {}", p.name, s.name.get());
}
$ cargo build -q
error: lifetime may not live long enough
  --> src/main.rs:16:5
   |
15 | fn shared<'a>(s: Shared<'static>) -> Shared<'a> {
   |           -- lifetime `'a` defined here
16 |     s
   |     ^ returning this value requires that `'a` must outlive `'static`
   |
   = note: requirement occurs because of the type `Shared<'_>`, which makes the generic argument `'_` invariant
   = note: the struct `Shared<'a>` is invariant over the parameter `'a`
   = help: see <https://doc.rust-lang.org/nomicon/subtyping.html> for more information about variance

error: could not compile `variance` (bin "variance") due to 1 previous error
```

- `Plain<'a>` holds a `&'a str`, which is covariant in `'a`, so `Plain` is too: `plain` returns a `Plain<'static>` as a `Plain<'a>`, and compiles.
- `Shared<'a>` holds a `Cell<&'a str>`, invariant, so `Shared` is invariant in `'a`: "the struct `Shared<'a>` is invariant over the parameter `'a`".
- Variance isn't written anywhere. It follows from the fields, and changes when they do: adding a `Cell` to a public struct can break code that used it.

The second task of this lesson is a struct made invariant by a `RefCell`, and made covariant again.

## Borrowed for its whole life

Invariance turns up most often in a signature like this one, which compiles on its own:

```console runnable
$ cat src/main.rs
struct Parser<'a> {
    input: &'a str,
    pos: usize,
}

impl<'a> Parser<'a> {
    fn next_word(&'a mut self) -> Option<&'a str> {
        let rest = self.input[self.pos..].trim_start();
        let start = self.input.len() - rest.len();
        let len = rest.find(' ').unwrap_or(rest.len());
        self.pos = start + len;
        (len > 0).then(|| &self.input[start..start + len])
    }
}

fn main() {
    let mut parser = Parser {
        input: "one two",
        pos: 0,
    };
    parser.next_word();
    parser.next_word();
    println!("{}", parser.pos);
}
$ cargo build -q
error[E0499]: cannot borrow `parser` as mutable more than once at a time
  --> src/main.rs:22:5
   |
21 |     parser.next_word();
   |     ------ first mutable borrow occurs here
22 |     parser.next_word();
   |     ^^^^^^
   |     |
   |     second mutable borrow occurs here
   |     first borrow later used here

error[E0502]: cannot borrow `parser.pos` as immutable because it is also borrowed as mutable
  --> src/main.rs:23:20
   |
21 |     parser.next_word();
   |     ------ mutable borrow occurs here
22 |     parser.next_word();
23 |     println!("{}", parser.pos);
   |                    ^^^^^^^^^^
   |                    |
   |                    immutable borrow occurs here
   |                    mutable borrow later used here

Some errors have detailed explanations: E0499, E0502.
For more information about an error, try `rustc --explain E0499`.
error: could not compile `variance` (bin "variance") due to 2 previous errors
```

- `next_word` takes `&'a mut self`: a mutable borrow of a `Parser<'a>` for `'a`, the same lifetime as the text it parses.
- `&mut Parser<'a>` is invariant in `Parser<'a>`, so `'a` can't be shortened to fit the borrow. The borrow must last for `'a`, and `'a` lasts as long as `parser` is used.
- So the first call borrows `parser` mutably until its last use: E0499 at the second call, and E0502 at `parser.pos`, though neither call's result was kept. A value borrowed by `&'a mut self` can't be used again.

The fix is to let the borrow have a lifetime of its own:

```console runnable
$ cat src/main.rs
struct Parser<'a> {
    input: &'a str,
    pos: usize,
}

impl<'a> Parser<'a> {
    fn next_word(&mut self) -> Option<&'a str> {
        let rest = self.input[self.pos..].trim_start();
        let start = self.input.len() - rest.len();
        let len = rest.find(' ').unwrap_or(rest.len());
        self.pos = start + len;
        (len > 0).then(|| &self.input[start..start + len])
    }
}

fn main() {
    let mut parser = Parser {
        input: "one two",
        pos: 0,
    };
    let first = parser.next_word();
    let second = parser.next_word();
    let third = parser.next_word();
    println!("{first:?} {second:?} {third:?}");
}
$ cargo run -q
Some("one") Some("two") None
```

- `fn next_word(&mut self) -> Option<&'a str>`: the `&mut self` gets a new, short lifetime from elision, and ends when the call does.
- The result still has `'a`, the text's lifetime: the words borrow from the text, not from the parser, so all three can be kept while `parser` is called again.
- The third call finds nothing left: `None`.

The first task of this lesson is a lexer with this mistake.

## Check yourself

```quiz
id: subtype
question: "Why can a `&'static str` be passed to a parameter of type `&'a str`?"
options:
  - text: "`'static` contains every lifetime, so `&'static str` is a subtype of `&'a str`"
    correct: true
  - text: "The compiler converts it with a coercion, as it does `&String` to `&str`"
    why: "No conversion happens: the types differ only in a lifetime, and subtyping relates them."
  - text: "`'a` is always inferred as `'static`"
    why: "In `debug(hello, world)`, `'a` was `world`'s short lifetime, and `hello` was used as a `&'a str`."
explain: "\"'long <: 'short if and only if 'long defines a region of code that completely contains 'short.\""
```

```quiz
id: mut-invariant
question: "Why is `&mut &'static str` not a subtype of `&mut &'a str`?"
options:
  - text: "A `&'a str` could then be written through it into a place that must hold a `&'static str`"
    correct: true
  - text: "Mutable references have no subtypes at all"
    why: "`&'a mut T` is covariant in `'a`. It's the `T` it points to that can't change."
  - text: "`&'static str` can't be borrowed mutably"
    why: "`&mut hello` borrowed one. `assign` would then have stored `&world` in it."
explain: "`&'a mut T` is invariant over `T`."
```

```quiz
id: which-covariant
question: "Which function compiles?"
options:
  - text: "`fn f<'a>(v: Vec<&'static str>) -> Vec<&'a str> { v }`"
    correct: true
  - text: "`fn f<'a>(c: Cell<&'static str>) -> Cell<&'a str> { c }`"
    why: "\"the struct `Cell<T>` is invariant over the parameter `T`\"."
  - text: "`fn f<'a>(r: &'a mut &'static str) -> &'a mut &'a str { r }`"
    why: "\"mutable references are invariant over their type parameter\"."
explain: "`Vec<T>` is covariant: once the `Vec` is moved, nothing remembers its elements were `'static`."
```

```quiz
id: refcell
question: "What's the variance of `struct Log<'a> { lines: RefCell<Vec<&'a str>> }` in `'a`?"
options:
  - text: "Invariant"
    correct: true
  - text: "Covariant, like `Vec<&'a str>`"
    why: "The `Vec` is inside a `RefCell`, which is invariant over what it holds."
  - text: "Contravariant"
    why: "Only a function's argument types are contravariant."
explain: "A struct takes its variance from its fields, and `RefCell<T>` can be written through a `&`."
```

```quiz
id: fn-pointer
question: "Which assignment compiles, with `fn any_str(s: &str)` and `fn static_str(s: &'static str)`?"
options:
  - text: "`let f: fn(&'static str) = any_str;`"
    correct: true
  - text: "`let f: for<'a> fn(&'a str) = static_str;`"
    why: "`static_str` can't take a reference that lives less than `'static`, so it can't be a function of any lifetime."
  - text: "Both"
    why: "Function pointers are contravariant in their arguments: only the function that accepts more can stand in for one that accepts less."
explain: "A function that takes any `&str` certainly takes a `&'static str`."
```

```quiz
id: mixed
question: "A struct uses `T` in a field `a: T` and in a field `b: fn(T)`. What's its variance in `T`?"
options:
  - text: "Invariant"
    correct: true
  - text: "Covariant, from the first field"
    why: "\"If the parameter is used in positions with different variances then the parameter is invariant.\""
  - text: "Contravariant, from the second field"
    why: "The first field is covariant, and the two disagree."
explain: "Invariance wins every conflict."
```

```quiz
id: forever
question: "`fn next_word(&'a mut self) -> Option<&'a str>` on a `Parser<'a>`. What happens at a second call?"
options:
  - text: "E0499: the first call borrowed the parser mutably for `'a`, as long as the parser is used"
    correct: true
  - text: "It compiles, if the first result isn't kept"
    why: "It didn't: the second call was E0499, and reading `parser.pos` was E0502, with neither result kept."
  - text: "It compiles: each call borrows the parser for the call"
    why: "That's `&mut self` with its own lifetime. `&'a mut self` ties the borrow to `'a`."
explain: "`&mut Parser<'a>` is invariant in `Parser<'a>`, so `'a` can't shrink to fit the borrow."
```

```quiz
id: fix
question: "What signature lets `next_word` be called again and again, with each word borrowing the text?"
options:
  - text: "`fn next_word(&mut self) -> Option<&'a str>`"
    correct: true
  - text: "`fn next_word(&mut self) -> Option<&str>`"
    why: "Elision ties the result to the borrow of `self`, so a word can't be kept while the parser is borrowed again."
  - text: "`fn next_word(&'a self) -> Option<&'a str>`"
    why: "It can't move `pos` through a `&`, and it still borrows the parser for `'a`."
explain: "The borrow of the parser and the borrow of the text are different lifetimes."
```

```command
id: explain
question: "Read the compiler's explanation of the error that the second call to `next_word` got."
accept: [rustc --explain E0499]
pattern: '^rustc --explain[ =]E0499$'
placeholder: rustc …
```

## Practice

```task
id: lexer
title: A lexer that lends itself out
goal: |
  `~/lab/lexer` is a library that splits source text into tokens: words, numbers and punctuation. It doesn't compile: `next_token` takes `&'a mut self`, the same `'a` as the text's, so the first call borrows the lexer for as long as the text lives, and `tokens`, which calls it in a loop, is rejected.

  Fix `next_token`'s signature, so that it borrows the lexer only for the call and still returns tokens that borrow from the text, which outlive the lexer. Leave its body as it is.
hints:
  - "`Token<'a>` borrows from `src`, which is `&'a str`. The lexer itself only needs to be borrowed while `next_token` runs."
  - "`&mut self` with no lifetime gives the borrow a lifetime of its own. Keep `'a` in the return type: `Option<Token<'a>>`."
  - "`Option<Token<'_>>` would tie the tokens to the borrow of the lexer, and they couldn't outlive it."
folder: /home/learner/lab/lexer
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lexer/Cargo.toml ]; then
    pkg /home/learner/lab/lexer
    cat > /home/learner/lab/lexer/src/lib.rs <<'RS'
  /// A token: a word, a number, or one punctuation character.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub enum Token<'a> {
      Word(&'a str),
      Number(u64),
      Punct(char),
  }

  /// Splits source text into tokens, skipping whitespace.
  pub struct Lexer<'a> {
      src: &'a str,
      pos: usize,
  }

  impl<'a> Lexer<'a> {
      pub fn new(src: &'a str) -> Lexer<'a> {
          Lexer { src, pos: 0 }
      }

      /// The next token, or `None` at the end of the text.
      pub fn next_token(&'a mut self) -> Option<Token<'a>> {
          let rest = &self.src[self.pos..];
          let text = rest.trim_start();
          self.pos += rest.len() - text.len();
          let first = text.chars().next()?;
          let len = if first.is_alphabetic() {
              text.find(|c: char| !c.is_alphanumeric()).unwrap_or(text.len())
          } else if first.is_ascii_digit() {
              text.find(|c: char| !c.is_ascii_digit()).unwrap_or(text.len())
          } else {
              first.len_utf8()
          };
          self.pos += len;
          let word = &text[..len];
          Some(if first.is_alphabetic() {
              Token::Word(word)
          } else if first.is_ascii_digit() {
              Token::Number(word.parse().unwrap_or(u64::MAX))
          } else {
              Token::Punct(first)
          })
      }
  }

  /// All the tokens of `src`, in order.
  pub fn tokens(src: &str) -> Vec<Token<'_>> {
      let mut lexer = Lexer::new(src);
      let mut out = Vec::new();
      while let Some(token) = lexer.next_token() {
          out.push(token);
      }
      out
  }
  RS
  fi
checks:
  - name: Tokens outlive the lexer, and tokens() splits text
    run: |
      sy-test /home/learner/lab/lexer <<'RS'
      use lexer::{Lexer, Token, tokens};

      #[test]
      fn splits_text() {
          assert_eq!(
              tokens("let x1 = 42;"),
              [
                  Token::Word("let"),
                  Token::Word("x1"),
                  Token::Punct('='),
                  Token::Number(42),
                  Token::Punct(';'),
              ]
          );
          assert_eq!(tokens("  "), []);
      }

      #[test]
      fn tokens_outlive_the_lexer() {
          let src = String::from("alpha 7 beta");
          let (first, last) = {
              let mut lexer = Lexer::new(&src);
              let first = lexer.next_token();
              lexer.next_token();
              let last = lexer.next_token();
              assert_eq!(lexer.next_token(), None);
              (first, last)
          };
          assert_eq!(first, Some(Token::Word("alpha")));
          assert_eq!(last, Some(Token::Word("beta")));
      }
      RS
    expect: ok
    timeout: 120
  - name: The body of next_token is unchanged
    run: grep -c -F -e 'let rest = &self.src[self.pos..];' -e 'self.pos += len;' -e 'Token::Number(word.parse().unwrap_or(u64::MAX))' /home/learner/lab/lexer/src/lib.rs
    expect: "3"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/lexer
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/lexer
  cat > src/lib.rs <<'RS'
  /// A token: a word, a number, or one punctuation character.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub enum Token<'a> {
      Word(&'a str),
      Number(u64),
      Punct(char),
  }

  /// Splits source text into tokens, skipping whitespace.
  pub struct Lexer<'a> {
      src: &'a str,
      pos: usize,
  }

  impl<'a> Lexer<'a> {
      pub fn new(src: &'a str) -> Lexer<'a> {
          Lexer { src, pos: 0 }
      }

      /// The next token, or `None` at the end of the text.
      pub fn next_token(&mut self) -> Option<Token<'a>> {
          let rest = &self.src[self.pos..];
          let text = rest.trim_start();
          self.pos += rest.len() - text.len();
          let first = text.chars().next()?;
          let len = if first.is_alphabetic() {
              text.find(|c: char| !c.is_alphanumeric())
                  .unwrap_or(text.len())
          } else if first.is_ascii_digit() {
              text.find(|c: char| !c.is_ascii_digit())
                  .unwrap_or(text.len())
          } else {
              first.len_utf8()
          };
          self.pos += len;
          let word = &text[..len];
          Some(if first.is_alphabetic() {
              Token::Word(word)
          } else if first.is_ascii_digit() {
              Token::Number(word.parse().unwrap_or(u64::MAX))
          } else {
              Token::Punct(first)
          })
      }
  }

  /// All the tokens of `src`, in order.
  pub fn tokens(src: &str) -> Vec<Token<'_>> {
      let mut lexer = Lexer::new(src);
      let mut out = Vec::new();
      while let Some(token) = lexer.next_token() {
          out.push(token);
      }
      out
  }
  RS
  cargo build
```

```task
id: labels
title: Labels that can be shortened
goal: |
  `~/lab/labels` is a library with `Labels<'a>`, a list of labels without repeats, which borrows each label. `defaults()` gives a `Labels<'static>` holding "todo" and "done".

  It keeps the labels in a `RefCell`, so that `add` can take `&self`, and that makes `Labels` invariant over `'a`: a `Labels<'static>` can never hold a label borrowed from a `String`, and can't be passed where a `Labels<'a>` is wanted. Make `Labels` covariant over `'a`, with `add` taking `&mut self`, so that both work.
hints:
  - "`RefCell<T>` is invariant over `T`, like `Cell<T>` and `UnsafeCell<T>`: anything that can be written through a `&`."
  - "A `Vec<&'a str>` is covariant over `'a`, and a struct inherits its fields' variance."
  - "With a plain `Vec`, `add` needs `&mut self` to push, and `all` can clone the `Vec`."
folder: /home/learner/lab/labels
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/labels/Cargo.toml ]; then
    pkg /home/learner/lab/labels
    cat > /home/learner/lab/labels/src/lib.rs <<'RS'
  use std::cell::RefCell;

  /// Labels, in the order they were added, without repeats.
  #[derive(Debug, Default)]
  pub struct Labels<'a> {
      items: RefCell<Vec<&'a str>>,
  }

  impl<'a> Labels<'a> {
      /// Adds `label`, unless it's there already.
      pub fn add(&self, label: &'a str) {
          let mut items = self.items.borrow_mut();
          if !items.contains(&label) {
              items.push(label);
          }
      }

      /// The labels, in the order they were added.
      pub fn all(&self) -> Vec<&'a str> {
          self.items.borrow().clone()
      }
  }

  /// The labels every list starts with.
  pub fn defaults() -> Labels<'static> {
      let labels = Labels::default();
      labels.add("todo");
      labels.add("done");
      labels
  }
  RS
  fi
checks:
  - name: A Labels<'static> takes a shorter label, and shortens
    run: |
      sy-test /home/learner/lab/labels <<'RS'
      use labels::{Labels, defaults};

      fn shorten<'a>(labels: Labels<'static>) -> Labels<'a> {
          labels
      }

      #[test]
      fn adds_without_repeats() {
          let mut labels = Labels::default();
          labels.add("b");
          labels.add("a");
          labels.add("b");
          assert_eq!(labels.all(), ["b", "a"]);
      }

      #[test]
      fn takes_a_shorter_label() {
          let mut labels = defaults();
          let urgent = String::from("urgent");
          labels.add(&urgent);
          labels.add("todo");
          assert_eq!(labels.all(), ["todo", "done", "urgent"]);
      }

      #[test]
      fn shortens() {
          let labels = shorten(defaults());
          assert_eq!(labels.all(), ["todo", "done"]);
      }
      RS
    expect: ok
    timeout: 120
  - name: Labels has no interior mutability
    run: grep -c -E 'RefCell|Cell<|Mutex|RwLock' /home/learner/lab/labels/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/labels
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/labels
  cat > src/lib.rs <<'RS'
  /// Labels, in the order they were added, without repeats.
  #[derive(Debug, Default)]
  pub struct Labels<'a> {
      items: Vec<&'a str>,
  }

  impl<'a> Labels<'a> {
      /// Adds `label`, unless it's there already.
      pub fn add(&mut self, label: &'a str) {
          if !self.items.contains(&label) {
              self.items.push(label);
          }
      }

      /// The labels, in the order they were added.
      pub fn all(&self) -> Vec<&'a str> {
          self.items.clone()
      }
  }

  /// The labels every list starts with.
  pub fn defaults() -> Labels<'static> {
      let mut labels = Labels::default();
      labels.add("todo");
      labels.add("done");
      labels
  }
  RS
  cargo build
```
