---
id: slices
title: Slices
summary: "A slice borrows part of a string, an array or a vector: a pointer to its first element and a length. Take string and array slices with ranges, write functions that take `&str` and `&[T]` so they accept every kind of string and list, and read the panics for a range out of bounds and a range that cuts a character in half."
minutes: 35
objectives:
  - Take string slices with every form of range, and say what a slice holds and how big it is
  - Write `&str` and `&[T]` parameters instead of `&String` and `&Vec<T>`, and read Clippy's `ptr_arg`
  - Borrow parts of arrays and vectors as `&[T]` and `&mut [T]`
  - Read the panics for an out-of-range slice and a slice inside a character, and slice safely with `is_char_boundary`, `get` and `floor_char_boundary`
sources:
  - title: The Rust Programming Language, The Slice Type
    url: https://doc.rust-lang.org/book/ch04-03-slices.html
  - title: The Rust Reference, Slice types
    url: https://doc.rust-lang.org/reference/types/slice.html
  - title: Primitive type str
    url: https://doc.rust-lang.org/std/primitive.str.html
  - title: Primitive type slice
    url: https://doc.rust-lang.org/std/primitive.slice.html
resources:
  - title: str::floor_char_boundary
    url: https://doc.rust-lang.org/std/primitive.str.html#method.floor_char_boundary
    kind: reference
    note: The largest character boundary at or before an index, stable since Rust 1.91.0, and its partner `ceil_char_boundary`.
  - title: Clippy lint ptr_arg
    url: https://rust-lang.github.io/rust-clippy/master/index.html#ptr_arg
    kind: reference
    note: Why `&String`, `&Vec<T>` and `&PathBuf` parameters are flagged, and the slice types to use instead.
---

## Part of a value

The Book: "Slices let you reference a contiguous sequence of elements in a collection. A slice is a kind of reference, so it does not have ownership." A string slice borrows some of a `String`'s bytes; an array slice borrows some of an array's or a vector's elements. Like every reference, a slice is checked by the borrow checker, and that is what makes it better than the alternative.

## An index is not tied to its string

The Book's problem: a function that returns the first word of a string. Without slices, the best it can return is where the word ends:

```console runnable
$ cat src/main.rs
fn first_word(s: &String) -> usize {
    let bytes = s.as_bytes();

    for (i, &item) in bytes.iter().enumerate() {
        if item == b' ' {
            return i;
        }
    }

    s.len()
}

fn main() {
    let mut s = String::from("hello world");

    let word = first_word(&s);

    s.clear();

    println!("word is {word}, s is {s:?}, {} bytes long", s.len());
}
$ cargo run -q
word is 5, s is "", 0 bytes long
```

The function, line by line:

- `s.as_bytes()` gives the string's bytes, to compare one at a time.
- `bytes.iter().enumerate()` gives each byte with its index, as a pair `(i, &item)`: `i` is the index, and `&item` takes the byte out of the reference the iterator hands over. Iterators get their own module, [[closures-and-iterators]].
- `b' '` is a byte literal, the byte of a space (32). The first space ends the word; if there is none, the whole string is one word, and its length is returned.

`main` then empties `s` with `clear`, and `word` still says 5. The Book: "Because `word` isn't connected to the state of `s` at all, `word` still contains the value 5." Nothing stops the program from using 5 on an empty string later, and nothing would warn about it. A slice ties the answer to the string.

## String slices

A **string slice** is a reference to some of a string's bytes, written `&s[start..end]`:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello world");

    let hello = &s[0..5];
    let world = &s[6..11];

    println!("s:     {:p}, len {}", s.as_ptr(), s.len());
    println!("hello: {:p}, len {}, {hello:?}", hello.as_ptr(), hello.len());
    println!("world: {:p}, len {}, {world:?}", world.as_ptr(), world.len());
}
$ cargo run -q
s:     0xaaaadea4cd50, len 11
hello: 0xaaaadea4cd50, len 5, "hello"
world: 0xaaaadea4cd56, len 5, "world"
```

`start` is the first byte in the slice and `end` is one past the last, so `6..11` is bytes 6 to 10. `hello` points at the same address as `s`'s buffer, and `world` points 6 bytes further on (`…d50` + 6 = `…d56`). No text was copied. The Book: "Internally, the slice data structure stores the starting position and the length of the slice, which corresponds to `ending_index` minus `starting_index`."

```diagram slice-layout
`let world = &s[6..11];` is a pointer to byte 6 of `s`'s buffer and a length, 5. It owns nothing; `s` still owns all 11 bytes.
```

The type of a string slice is `&str`, read "string slice". Holding a length as well as an address makes it twice the size of a plain reference:

```console runnable
$ cat src/main.rs
fn main() {
    println!("&String    {} bytes", size_of::<&String>());
    println!("&str       {} bytes", size_of::<&str>());
    println!("&[i32; 3]  {} bytes", size_of::<&[i32; 3]>());
    println!("&[i32]     {} bytes", size_of::<&[i32]>());
}
$ cargo run -q
&String    8 bytes
&str       16 bytes
&[i32; 3]  8 bytes
&[i32]     16 bytes
```

A `&String` is one address: the `String` it points to knows its own length. A `&str` is an address and a length, 16 bytes on this 64-bit machine; a reference that carries extra data like this is called a **fat pointer**. The same holds for arrays: `&[i32; 3]` has the length 3 in its type, so it needs only the address, and `&[i32]`, a slice of any length, carries the length.

## Ranges

A range can leave out either end:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello");
    let len = s.len();

    println!("[0..2]  {}", &s[0..2]);
    println!("[..2]   {}", &s[..2]);
    println!("[3..len] {}", &s[3..len]);
    println!("[3..]   {}", &s[3..]);
    println!("[..]    {}", &s[..]);
    println!("[1..=3] {}", &s[1..=3]);
}
$ cargo run -q
[0..2]  he
[..2]   he
[3..len] lo
[3..]   lo
[..]    hello
[1..=3] ell
```

| Range | Bytes it takes |
| --- | --- |
| `a..b` | from `a` up to, not including, `b` |
| `..b` | from 0 up to, not including, `b` |
| `a..` | from `a` to the end |
| `..` | all of them |
| `a..=b` | from `a` up to and including `b` |

These are the same ranges `for` loops use; `1..=3` takes 3 bytes, `ell`.

## A slice keeps its string borrowed

Now `first_word` can return the word itself:

```console runnable
$ cat src/main.rs
fn first_word(s: &String) -> &str {
    let bytes = s.as_bytes();

    for (i, &item) in bytes.iter().enumerate() {
        if item == b' ' {
            return &s[0..i];
        }
    }

    &s[..]
}

fn main() {
    let mut s = String::from("hello world");

    let word = first_word(&s);

    s.clear(); // error!

    println!("the first word is: {word}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `s` as mutable because it is also borrowed as immutable
  --> src/main.rs:18:5
   |
16 |     let word = first_word(&s);
   |                           -- immutable borrow occurs here
17 |
18 |     s.clear(); // error!
   |     ^^^^^^^^^ mutable borrow occurs here
19 |
20 |     println!("the first word is: {word}");
   |                                   ---- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The bug the index allowed is now [E0502](https://doc.rust-lang.org/error_codes/E0502.html), from the references lesson. `word` is a borrow of `s`, `clear` needs `&mut s`, and `word` is used after it. The Book: "Not only has Rust made our API easier to use, but it has also eliminated an entire class of errors at compile time!" This is the case the last lesson allowed: a returned reference that borrows from the argument, which the checker follows into the caller.

## String literals are slices

A string literal's type is `&str`. The Book: "It’s a slice pointing to that specific point of the binary. This is also why string literals are immutable; `&str` is an immutable reference." It is not a `&String`, because there is no `String` anywhere for it to point to:

```console runnable
$ cat src/main.rs
fn main() {
    let s: &String = "Hello, world!";
    println!("{s}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0308]: mismatched types
 --> src/main.rs:2:22
  |
2 |     let s: &String = "Hello, world!";
  |            -------   ^^^^^^^^^^^^^^^ expected `&String`, found `&str`
  |            |
  |            expected due to this
  |
  = note: expected reference `&String`
             found reference `&'static str`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html), mismatched types. The note gives the literal's full type, `&'static str`: the `'static` from the last lesson, valid for the whole run.

## Take `&str`, not `&String`

The same mismatch stops a `&String` parameter from taking a literal:

```console runnable
$ cat src/main.rs
fn first_word(s: &String) -> &str {
    let bytes = s.as_bytes();

    for (i, &item) in bytes.iter().enumerate() {
        if item == b' ' {
            return &s[0..i];
        }
    }

    &s[..]
}

fn main() {
    let word = first_word("hello world");
    println!("{word}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0308]: mismatched types
  --> src/main.rs:14:27
   |
14 |     let word = first_word("hello world");
   |                ---------- ^^^^^^^^^^^^^ expected `&String`, found `&str`
   |                |
   |                arguments to this function are incorrect
   |
   = note: expected reference `&String`
              found reference `&'static str`
note: function defined here
  --> src/main.rs:1:4
   |
 1 | fn first_word(s: &String) -> &str {
   |    ^^^^^^^^^^ ----------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

Written with `s: &str`, the function takes every kind of string:

```console runnable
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
    let my_string = String::from("hello world");
    let my_string_literal = "good morning";

    println!("{}", first_word(&my_string[0..6]));
    println!("{}", first_word(&my_string[..]));
    println!("{}", first_word(&my_string));
    println!("{}", first_word(&my_string_literal[0..6]));
    println!("{}", first_word(my_string_literal));
}
$ cargo run -q
hello
hello
hello
good
good
```

A slice of a `String`, a whole `String` as `&my_string[..]`, a slice of a literal and a literal itself all are `&str`. `first_word(&my_string)` passes a `&String`, and it works too: where a `&str` is expected, Rust converts a `&String` to one by itself. That conversion is a *deref coercion*, covered with `Deref` in [[smart-pointers]]. It only runs one way; nothing turns a `&str` into a `&String`, which is the error above.

So a function that only reads a string should take `&str`. Clippy says the same about `&String`, and about `&Vec<T>`:

```console runnable
$ cat src/main.rs
fn shout(s: &String) -> String {
    s.to_uppercase()
}

fn count(values: &Vec<i32>) -> usize {
    values.len()
}

fn main() {
    let name = String::from("ada");
    let scores = vec![3, 4, 5];
    println!("{} {}", shout(&name), count(&scores));
}
$ cargo clippy -q
warning: writing `&String` instead of `&str` involves a new object where a slice will do
 --> src/main.rs:1:13
  |
1 | fn shout(s: &String) -> String {
  |             ^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#ptr_arg
  = note: `#[warn(clippy::ptr_arg)]` on by default
help: change this to
  |
1 - fn shout(s: &String) -> String {
1 + fn shout(s: &str) -> String {
  |

warning: writing `&Vec` instead of `&[_]` involves a new object where a slice will do
 --> src/main.rs:5:18
  |
5 | fn count(values: &Vec<i32>) -> usize {
  |                  ^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#ptr_arg
help: change this to
  |
5 - fn count(values: &Vec<i32>) -> usize {
5 + fn count(values: &[i32]) -> usize {
  |

```

The lint is `clippy::ptr_arg`. "Involves a new object" means a caller who has only a `&str` would have to build a whole `String` to call `shout`. Clippy does not flag every case: a `total(values: &Vec<i32>)` that only loops over `values` with `for` got no warning in this sandbox, though `&[i32]` serves it just as well.

One more Clippy note on `first_word`: with `s: &str`, its last line `&s[..]` slices all of a `&str`, which is the `&str` itself.

```console runnable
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
    println!("{}", first_word("hello world"));
}
$ cargo clippy -q
warning: redundant slicing of the whole range
  --> src/main.rs:10:5
   |
10 |     &s[..]
   |     ^^^^^^ help: use the original value instead: `s`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#redundant_slicing
   = note: `#[warn(clippy::redundant_slicing)]` on by default

```

The fix is the help line: return `s`.

## Slices of arrays and vectors

The same syntax slices arrays and vectors, and the type is `&[T]`, a slice of `T`s:

```console runnable
$ cat src/main.rs
fn total(values: &[i32]) -> i32 {
    let mut sum = 0;
    for v in values {
        sum += v;
    }
    sum
}

fn main() {
    let a = [1, 2, 3, 4, 5];
    let v = vec![10, 20, 30];

    let slice = &a[1..3];
    assert_eq!(slice, &[2, 3]);

    println!("slice {slice:?}, len {}", slice.len());
    println!("total of a        {}", total(&a));
    println!("total of a[1..3]  {}", total(&a[1..3]));
    println!("total of v        {}", total(&v));
    println!("total of v[1..]   {}", total(&v[1..]));
}
$ cargo run -q
slice [2, 3], len 2
total of a        15
total of a[1..3]  5
total of v        60
total of v[1..]   50
```

`assert_eq!` stops the program if its two values differ; here they are equal and it prints nothing. `total(&a)` passes a `&[i32; 5]`, and `total(&v)` a `&Vec<i32>`, and both become `&[i32]` on the way in, the way `&String` became `&str`. One function takes a whole array, part of one, a whole vector or part of one.

A `&mut [T]` slice borrows part of a collection to change it:

```console runnable
$ cat src/main.rs
fn double(values: &mut [i32]) {
    for i in 0..values.len() {
        values[i] *= 2;
    }
}

fn main() {
    let mut v = vec![1, 2, 3, 4, 5];

    double(&mut v[1..3]);
    println!("{v:?}");

    v[3..].fill(0);
    println!("{v:?}");
}
$ cargo run -q
[1, 4, 6, 4, 5]
[1, 4, 6, 0, 0]
```

`double` sees a slice of two elements, indexes 0 and 1, which are `v[1]` and `v[2]`. It cannot touch the rest of `v`, and it cannot push: a slice has a fixed length, and only the `Vec` that owns the buffer can grow it. `fill` is one of the methods every slice has; it sets every element.

## Out of range

Slicing past the end is checked when the program runs:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3, 4, 5];
    let end = a.len() * 2;
    println!("{:?}", &a[1..end]);
}
$ cargo run -q; echo "exit status $?"

thread 'main' (1171) panicked at src/main.rs:4:24:
range end index 10 out of range for slice of length 5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status 101
```

A **panic** stops the program with a message: the thread (`main`, with its id), the line and column, and what went wrong. The process exits with status 101. Rust does not read past the end, which in C would read whatever memory comes next. Even a constant range is not checked at compile time: `&a[1..10]` on this array compiles without a word, and panics in the same way when it runs. A range that runs backwards panics too:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello");
    let start = 3;
    println!("{}", &s[start..1]);
}
$ cargo run -q

thread 'main' (1228) panicked at src/main.rs:4:22:
byte range starts at 3 but ends at 1
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

## Slicing inside a character

String indexes count bytes, not characters, and a character can take more than one byte. The Book: "String slice range indices must occur at valid UTF-8 character boundaries. If you attempt to create a string slice in the middle of a multibyte character, your program will exit with an error."

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("héllo");
    println!("{} bytes, {} chars", s.len(), s.chars().count());
    println!("{}", &s[0..2]);
}
$ cargo run -q
6 bytes, 5 chars

thread 'main' (1265) panicked at src/main.rs:4:22:
end byte index 2 is not a char boundary; it is inside 'é' (bytes 1..3 of string)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`héllo` is five characters in six bytes. The message says where it went wrong: index 2 is inside `é`, which takes bytes 1 and 2. A `&str` must always be valid UTF-8, so a slice that would end halfway through a character is never made. The bytes show it, and `is_char_boundary` says which indexes are safe to cut at:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("héllo");
    println!("{:?}", s.as_bytes());
    for i in 0..=s.len() {
        println!("{i}: boundary {}", s.is_char_boundary(i));
    }
}
$ cargo run -q
[104, 195, 169, 108, 108, 111]
0: boundary true
1: boundary true
2: boundary false
3: boundary true
4: boundary true
5: boundary true
6: boundary true
```

`é` is the two bytes 195 and 169. 0 and the length are always boundaries; an index past the length is not. How UTF-8 encodes characters, and how to walk a string by `char`, is in [[collections]].

Two ways to slice without a panic. `get` returns the slice if the range is valid and `None` if not, where `Some` and `None` are the `Option` type of [[enums-and-patterns]]:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("héllo");
    println!("{:?}", s.get(0..1));
    println!("{:?}", s.get(0..2));
    println!("{:?}", s.get(0..3));
    println!("{:?}", s.get(0..99));
}
$ cargo run -q
Some("h")
None
Some("hé")
None
```

And `floor_char_boundary(i)` moves an index back to the nearest boundary at or before it, `ceil_char_boundary(i)` forward to the nearest at or after it. Both are stable since Rust 1.91.0:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("héllo");
    println!("{}", s.floor_char_boundary(2));
    println!("{}", s.ceil_char_boundary(2));
    println!("{}", &s[..s.floor_char_boundary(2)]);
}
$ cargo run -q
1
3
h
```

For an index past the end, `floor_char_boundary` gives the length, so `&s[..s.floor_char_boundary(n)]` is at most `n` bytes and never panics.

## Check yourself

```quiz
id: slice-holds
question: "After `let s = String::from(\"hello world\"); let w = &s[6..11];`, what does `w` hold?"
options:
  - text: "The address of byte 6 of `s`'s buffer, and the length 5"
    correct: true
  - text: "A copy of the bytes `world`"
    why: "No text is copied. `w.as_ptr()` is `s.as_ptr()` plus 6."
  - text: "The address of `s`, and the range 6..11"
    why: "A `&str` points at the text itself, not at the `String`. It stores where the text starts and how long it is."
explain: "A `&str` is a fat pointer, 16 bytes: an address and a length. It borrows `s`, so `s` cannot change while `w` is in use."
```

```quiz
id: ranges
question: "With `let s = String::from(\"hello\");`, which slice is `\"ell\"`?"
options:
  - text: "`&s[1..=3]`"
    correct: true
  - text: "`&s[1..3]`"
    why: "`1..3` stops before 3: that is `el`."
  - text: "`&s[2..4]`"
    why: "Indexes start at 0. Bytes 2 and 3 are `ll`."
explain: "`a..b` leaves out `b`, `a..=b` includes it. `&s[1..4]` is `ell` too."
```

```quiz
id: str-param
question: "Why should a function that only reads a string take `&str` rather than `&String`?"
options:
  - text: "It accepts literals, slices and `&String`s alike, since a `&String` becomes a `&str` by itself"
    correct: true
  - text: "`&str` is faster to read than `&String`"
    why: "Both point at the same bytes. The difference is what callers can pass: a literal is a `&str` and cannot be passed as a `&String` (E0308)."
  - text: "`&String` parameters do not compile"
    why: "They compile. Clippy's `ptr_arg` warns about them, because they shut out callers who only have a `&str`."
explain: "The same goes for `&[T]` instead of `&Vec<T>`: arrays, vectors and parts of either all fit."
```

```quiz
id: slice-borrow
question: "`let word = first_word(&s);` returns a `&str` into `s`. Then `s.clear();`, then `println!(\"{word}\");`. What happens?"
options:
  - text: "E0502: `clear` needs `&mut s` while `word` still borrows `s`"
    correct: true
  - text: "It prints an empty line, since `s` is empty"
    why: "That is the index version's bug, which compiles. A slice is a borrow, and the checker sees it used after `clear`."
  - text: "It panics, since `word` points past the end of the empty string"
    why: "It never gets to run. The conflict is caught at compile time."
explain: "Move the `println!` before `clear`, and the borrow ends in time."
```

```quiz
id: char-boundary
question: "`let s = String::from(\"naïve\");` (`ï` is 2 bytes). What does `&s[0..3]` do?"
options:
  - text: "It panics: index 3 is inside `ï`, which takes bytes 2 and 3"
    correct: true
  - text: "It returns `naï`, the first three characters"
    why: "Slice indexes count bytes. `naï` is 4 bytes, `&s[0..4]`."
  - text: "It fails to compile"
    why: "Ranges are checked when the program runs, even constant ones."
explain: "`s.get(0..3)` returns `None` instead, and `&s[..s.floor_char_boundary(3)]` is `na`."
```

```quiz
id: an-index-goes-stale
question: "`first_word` returns a `usize` instead of a slice. The caller keeps it, then calls `s.clear()`. What is the problem?"
options:
  - text: "The number is not connected to the string at all: it still says 5 for an empty string, and nothing in the language warns about using it"
    correct: true
  - text: "The index is invalidated and reading it is undefined behaviour"
    correct: false
  - text: "`clear` is refused while the index is alive, so the program does not compile"
    correct: false
  - text: "Nothing: the index is updated when the string changes"
    correct: false
explain: "That is the whole argument for slices: a `&str` into the string borrows it, so the compiler refuses the `clear` instead of letting a stale number through."
```

```command
id: run-clippy
question: Run Clippy, Rust's linter, on the package in the current folder.
accept: [cargo clippy]
pattern: '^cargo clippy$'
placeholder: cargo …
```

## Practice

```task
id: take-a-str
title: Take a str
goal: |
  `~/lab/own/words` has the Book's `first_word` with an `s: &String` parameter, and `main` calls it with a literal, which fails with E0308. Make it take any string slice, so it prints `hello` and `good`, with Clippy clean.
hints:
  - "A literal is a `&str`. Which parameter type accepts a `&str` and a `&String` both?"
  - "Then Clippy's `redundant_slicing` will flag the last line: `&s[..]` of a `&str` is `s` itself."
folder: /home/learner/lab/own/words
setup: |
  @include shared/slices.sh
checks:
  - name: cargo run prints hello and good
    run: sy-run /home/learner/lab/own/words
    expect: |
      hello
      good
  - name: first_word takes a &str
    run: "grep -c -F 'fn first_word(s: &str) -> &str' /home/learner/lab/own/words/src/main.rs"
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/own/words
    expect: ok
solution: |
  cd /home/learner/lab/own/words
  sed -i 's/fn first_word(s: &String)/fn first_word(s: \&str)/; s/^    &s\[\.\.\]$/    s/' src/main.rs
  cargo clippy
  cargo run
```

```task
id: sum-any-slice
title: Sum any slice
goal: |
  `~/lab/own/totals` adds up a `&Vec<i32>`, and fails with E0308 when `main` passes part of the vector and an array. Change only the parameter's type so that `total` takes all three, and the program prints `all 12`, `last two 9` and `array 15`.
hints:
  - "`&scores[1..]` is a `&[i32]`, and `&[7, 8]` a `&[i32; 2]`. Neither is a `&Vec<i32>`."
  - "A `&[i32]` parameter takes a slice as it is, and a `&Vec<i32>` or a `&[i32; 2]` becomes one on the way in."
folder: /home/learner/lab/own/totals
setup: |
  @include shared/slices.sh
checks:
  - name: cargo run prints the three totals
    run: sy-run /home/learner/lab/own/totals
    expect: |
      all 12
      last two 9
      array 15
  - name: total takes a &[i32]
    run: "grep -c -F 'fn total(values: &[i32]) -> i32' /home/learner/lab/own/totals/src/main.rs"
    match: '^[1-9]'
solution: |
  cd /home/learner/lab/own/totals
  sed -i 's/values: &Vec<i32>/values: \&[i32]/' src/main.rs
  cargo run
```

```task
id: cut-on-a-boundary
title: Cut on a boundary
goal: |
  `~/lab/own/preview` cuts each title to at most `max` bytes with `&s[..max]`, and panics on `Café crème`. Make `preview` return the longest start of `s` that is at most `max` bytes and ends on a character boundary, so the program prints `[hello]`, `[Caf]`, `[na]` and `[hi]`.
hints:
  - "Index 4 of `Café crème` is inside `é`, bytes 3 and 4. The cut has to move back to 3."
  - "`s.floor_char_boundary(max)` is that index, and it is never past the end. Or start from `max.min(s.len())` and step back while `!s.is_char_boundary(end)`."
folder: /home/learner/lab/own/preview
setup: |
  @include shared/slices.sh
checks:
  - name: cargo run prints the four previews
    run: sy-run /home/learner/lab/own/preview
    expect: |
      [hello]
      [Caf]
      [na]
      [hi]
solution: |
  cd /home/learner/lab/own/preview
  sed -i 's/    &s\[\.\.max\]/    \&s[..s.floor_char_boundary(max)]/' src/main.rs
  cargo run
```
