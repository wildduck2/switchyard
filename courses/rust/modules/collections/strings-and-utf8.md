---
id: strings-and-utf8
title: Strings and UTF-8
summary: "A `String` is a vector of bytes that always holds valid UTF-8, the encoding that stores each character in one to four bytes. Make and grow strings, join them with `+` and `format!` and read the three errors `+` can give, then see why `s[0]` doesn't compile: a string has bytes, chars and grapheme clusters, and a single number can't say which one it means. Walk a string's bytes and chars, take the nth char, slice by byte ranges with `get`, and turn bytes back into a `String` with `String::from_utf8`."
minutes: 40
objectives:
  - Make a `String` with `String::new`, `String::from` and `to_string`, and grow it with `push_str`, `push` and `+=`
  - Join strings with `+` and `format!`, and read the E0382, E0308 and E0369 errors that `+` gives
  - Explain why a string can't be indexed with a number, from how UTF-8 stores each char in one to four bytes
  - Walk a string's bytes with `bytes` and its chars with `chars`, and tell a char from a grapheme cluster
  - Take a char by position with `chars().nth`, and slice by byte ranges with `get`
  - Turn bytes into a `String` with `String::from_utf8` and `from_utf8_lossy`, and read the error for bytes that aren't UTF-8
sources:
  - title: The Rust Programming Language, 8.2 Storing UTF-8 Encoded Text with Strings
    url: https://doc.rust-lang.org/book/ch08-02-strings.html
  - title: The standard library, String
    url: https://doc.rust-lang.org/std/string/struct.String.html
  - title: The standard library, the str type
    url: https://doc.rust-lang.org/std/primitive.str.html
  - title: The standard library, Utf8Error
    url: https://doc.rust-lang.org/std/str/struct.Utf8Error.html
resources:
  - title: The standard library, String, UTF-8
    url: https://doc.rust-lang.org/std/string/struct.String.html#utf-8
    kind: reference
    note: "The std docs' own case against `s[i]`: what the index would count, what it would return, and why only byte indexes could take constant time."
  - title: RFC 3629, UTF-8
    url: https://www.rfc-editor.org/rfc/rfc3629
    kind: spec
    note: "The definition of UTF-8: the table of one- to four-byte patterns this lesson prints, and the byte values that never appear in it."
  - title: unicode-segmentation
    url: https://docs.rs/unicode-segmentation/latest/unicode_segmentation/
    kind: reference
    note: "A crate that splits strings into grapheme clusters, words and sentences by the Unicode rules, for when a string's chars aren't the letters you need."
---

## Two kinds of string

The Book: "Rust has only one string type in the core language, which is the string slice `str` that is usually seen in its borrowed form, `&str`." That is the `&str` of the slices lesson, which borrows text kept somewhere else: in the program's binary for a literal, or in a `String`. And: "The `String` type, which is provided by Rust’s standard library rather than coded into the core language, is a growable, mutable, owned, UTF-8 encoded string type."

Both hold their text as UTF-8, the encoding this lesson opens up. In `~/lab/text`, a new binary package:

```console runnable
$ cargo new text
    Creating binary (application) `text` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let mut empty = String::new();
    let from = String::from("initial contents");
    let literal = "initial contents".to_string();
    let number = 42.to_string();
    println!("{empty:?} {from:?} {literal:?} {number:?}");
    empty.push_str("now filled");
    println!("{empty}");
}
$ cargo run -q
"" "initial contents" "initial contents" "42"
now filled
```

- `String::new()` makes an empty string. Like `Vec::new()`, it has no heap block yet; the std docs: "Given that the String is empty, this will not allocate any initial buffer."
- `String::from("initial contents")` and `"initial contents".to_string()` make the same `String`, a copy of the literal's text on the heap. The Book: "`String::from` and `to_string` do the same thing, so which one you choose is a matter of style and readability."
- `to_string` comes with `Display`, from the formatting lesson, so anything that prints with `{}` has it: `42.to_string()` is the text `"42"`.
- `{:?}` prints a string between quotes, `""` for the empty one, which tells the text `"42"` from the number `42`.
- `push_str` adds text to the end. `empty` is declared `mut`, since it changes.

## Any language

The Book's greetings, each with its length and its number of chars:

```console runnable
$ cat src/main.rs
fn main() {
    let greetings = [
        "Hello",
        "Hola",
        "Dobrý den",
        "Здравствуйте",
        "नमस्ते",
        "こんにちは",
        "안녕하세요",
        "你好",
        "🦀",
    ];
    for hello in greetings {
        println!(
            "{hello}: {} bytes, {} chars",
            hello.len(),
            hello.chars().count()
        );
    }
}
$ cargo run -q
Hello: 5 bytes, 5 chars
Hola: 4 bytes, 4 chars
Dobrý den: 10 bytes, 9 chars
Здравствуйте: 24 bytes, 12 chars
नमस्ते: 18 bytes, 6 chars
こんにちは: 15 bytes, 5 chars
안녕하세요: 15 bytes, 5 chars
你好: 6 bytes, 2 chars
🦀: 4 bytes, 1 chars
```

- `len()` counts bytes, and `chars().count()` counts `char`s, Rust's Unicode scalar values from the scalar types lesson. For `Hello` and `Hola` they agree: each of their letters is one byte.
- `Dobrý den` is 9 chars in 10 bytes: the `ý` takes two. Every letter of `Здравствуйте` takes two, so its 12 chars are 24 bytes. The Hindi, Japanese, Korean and Chinese chars take three bytes each, and the crab takes four.
- The Book, on `Здравствуйте`: "If you were asked how long the string is, you might say 12. In fact, Rust’s answer is 24". `len` is the size of the text in memory, not the number of letters a reader sees.

## Growing a String

```console runnable
$ cat src/main.rs
fn main() {
    let mut s1 = String::from("foo");
    let s2 = "bar";
    s1.push_str(s2);
    println!("s1 is {s1}, s2 is {s2}");
    let mut s = String::from("lo");
    s.push('l');
    println!("{s}");
}
$ cargo run -q
s1 is foobar, s2 is bar
lol
```

- `push_str` appends a `&str`. The Book: "The `push_str` method takes a string slice because we don’t necessarily want to take ownership of the parameter." So `s2` is still there to print after its text was copied into `s1`.
- `push` appends one `char`, written in single quotes: `'l'`. Text in double quotes is a `&str`, for `push_str`.

## Joining with `+`

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("Hello, ");
    let s2 = String::from("world!");
    let s3 = s1 + &s2;
    println!("{s3} {s2}");
}
$ cargo run -q
Hello, world! world!
```

- `s1 + &s2` is `Hello, world!`, and `s2` is still usable afterwards.
- `+` calls a method named `add`, and the Book writes its signature with the types filled in for strings: `fn add(self, s: &str) -> String`. The left side is taken by value, `self`, and the right side is borrowed, as a `&str`.
- `&s2` is a `&String`, not a `&str`. It is accepted because Rust turns a `&String` into a `&str` where one is expected, the deref coercion from the slices lesson.

The Book on the left side: "`add` takes ownership of `self` because `self` does not have an `&`. This means `s1` … will be moved into the `add` call and will no longer be valid after that." Print `s1` afterwards:

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("Hello, ");
    let s2 = String::from("world!");
    let s3 = s1 + &s2;
    println!("{s3} {s1}");
}
$ cargo build -q
error[E0382]: borrow of moved value: `s1`
 --> src/main.rs:5:21
  |
2 |     let s1 = String::from("Hello, ");
  |         -- move occurs because `s1` has type `String`, which does not implement the `Copy` trait
3 |     let s2 = String::from("world!");
4 |     let s3 = s1 + &s2;
  |              -- value moved here
5 |     println!("{s3} {s1}");
  |                     ^^ value borrowed here after move
  |
help: consider cloning the value if the performance cost is acceptable
  |
4 |     let s3 = s1.clone() + &s2;
  |                ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `text` (bin "text") due to 1 previous error
```

- [E0382](https://doc.rust-lang.org/error_codes/E0382.html): `borrow of moved value: s1`. The label `value moved here` points at `s1` in `s1 + &s2`, and `value borrowed here after move` at the `{s1}` in `println!`.
- The help's `s1.clone() + &s2` compiles, by adding a copy of `s1` and keeping the original. `format!`, below, borrows both strings instead.
- Taking `s1` is how `+` avoids copying. The std docs on `+` for `String`: "This consumes the String on the left-hand side and re-uses its buffer (growing it if necessary)." The Book: "it looks like it’s making a lot of copies, but it isn’t".

Two `String`s, without the `&`:

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("Hello, ");
    let s2 = String::from("world!");
    let s3 = s1 + s2;
    println!("{s3}");
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:4:19
  |
4 |     let s3 = s1 + s2;
  |                   ^^ expected `&str`, found `String`
  |
help: consider borrowing here
  |
4 |     let s3 = s1 + &s2;
  |                   +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `text` (bin "text") due to 1 previous error
```

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html): `expected &str, found String`. The right side of `+` is a `&str`. The Book: "We can only add a string slice to a `String`; we can’t add two `String` values together." The help adds the `&`.

Two literals:

```console runnable
$ cat src/main.rs
fn main() {
    let s = "Hello, " + "world!";
    println!("{s}");
}
$ cargo build -q
error[E0369]: cannot add `&str` to `&str`
 --> src/main.rs:2:23
  |
2 |     let s = "Hello, " + "world!";
  |             --------- ^ -------- &str
  |             |         |
  |             |         `+` cannot be used to concatenate two `&str` strings
  |             &str
  |
  = note: string concatenation requires an owned `String` on the left
help: create an owned `String` from a string reference
  |
2 |     let s = "Hello, ".to_owned() + "world!";
  |                      +++++++++++

For more information about this error, try `rustc --explain E0369`.
error: could not compile `text` (bin "text") due to 1 previous error
```

- [E0369](https://doc.rust-lang.org/error_codes/E0369.html): `cannot add &str to &str`. Both literals are `&str`, and `+` isn't defined for two `&str`s. The note says what it needs: "string concatenation requires an owned `String` on the left".
- The help turns the left side into a `String` with `to_owned()`, which makes an owned copy of a borrow, as in the ownership lessons. `"Hello, ".to_string()` would do the same.

## `format!`

With more pieces, the `+`s pile up. `format!`, from the formatting lesson, builds the same text:

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("tic");
    let s2 = String::from("tac");
    let s3 = String::from("toe");
    let plus = s1.clone() + "-" + &s2 + "-" + &s3;
    let formatted = format!("{s1}-{s2}-{s3}");
    println!("{plus} {formatted} {s1}");
    let mut s = String::from("tic");
    s += "-tac";
    println!("{s}");
}
$ cargo run -q
tic-tac-toe tic-tac-toe tic
tic-tac
```

- `s1.clone() + "-" + &s2 + "-" + &s3` is `tic-tac-toe`. Each `+` takes the `String` built so far and appends one more piece. The `clone` keeps `s1` for the last `println!`; without it, the first `+` would take `s1`.
- `format!("{s1}-{s2}-{s3}")` makes the same `String`. The Book: "the code generated by the `format!` macro uses references so that this call doesn’t take ownership of any of its parameters." `{s1}` prints afterwards with no `clone`.
- `s += "-tac"` appends in place. The std docs: "This has the same behavior as the push_str method." `s` must be `mut`.

## Why `s[0]` doesn't compile

In many languages, `s[0]` is a string's first character. In Rust:

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("hi");
    let h = s1[0];
    println!("{h}");
}
$ cargo build -q
error[E0277]: the type `str` cannot be indexed by `{integer}`
   --> src/main.rs:3:16
    |
  3 |     let h = s1[0];
    |                ^ string indices are ranges of `usize`
    |
    = help: the trait `SliceIndex<str>` is not implemented for `{integer}`
    = note: you can use `.chars().nth()` or `.bytes().nth()`
            for more information, see chapter 8 in The Book: <https://doc.rust-lang.org/book/ch08-02-strings.html#indexing-into-strings>
help: `usize` implements trait `SliceIndex<T>`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/index.rs:179:1
    |
179 | const unsafe impl<T> SliceIndex<[T]> for usize {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SliceIndex<[T]>`
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/bstr/traits.rs:197:1
    |
197 | unsafe impl SliceIndex<ByteStr> for usize {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SliceIndex<ByteStr>`
    = note: required for `String` to implement `Index<{integer}>`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `text` (bin "text") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html): `the type str cannot be indexed by {integer}`, and the label: `string indices are ranges of usize`. A string takes a range, `&s1[0..1]` as in the slices lesson, and never a single number.
- The first note names what to use instead, `.chars().nth()` or `.bytes().nth()`, and links the Book section this lesson follows.
- The help lists types that a `usize` does index, slices `[T]` among them, at their place in std's source, which rustup installed with the toolchain.
- The last note ties it to `String`: `s1[0]` needs `String` to implement `Index<{integer}>`, the trait behind `[]`. `String` implements it only for index types that work on a `str`, which ranges do and integers don't. `str` in the message is the text inside the `String`.

## A String is bytes

The Book: "A `String` is a wrapper over a `Vec<u8>`." Here are its bytes:

```console runnable
$ cat src/main.rs
fn main() {
    let hola = String::from("Hola");
    let hello = String::from("Здравствуйте");
    println!("{} {}", hola.len(), hello.len());
    println!("{:?}", &hello.as_bytes()[..4]);
    println!("{:?}", "hi".as_bytes());
}
$ cargo run -q
4 24
[208, 151, 208, 180]
[104, 105]
```

- `Hola` is 4 bytes and `Здравствуйте` is 24.
- `as_bytes()` shows the bytes. `Здравствуйте` starts with 208, 151, 208, 180: `З` is the two bytes 208 and 151, and `д` is 208 and 180. So byte 0 is 208, which is half of `З` and no character on its own.
- Even for `hi`, a byte index would give a number: the Book, "If `&"hi"[0]` were valid code that returned the byte value, it would return 104, not `h`." Rust doesn't guess which one you meant: it "doesn’t compile this code at all and prevents misunderstandings early in the development process."
- And the Book's last reason: indexing is "expected to always take constant time (O(1))", and finding the nth char takes a walk from the start of the string, which the `nth` section below does.

## Bytes and chars

`chars` walks a string by `char`, and `bytes` by byte:

```console runnable
$ cat src/main.rs
fn main() {
    for c in "Зд".chars() {
        println!("{c}");
    }
    for b in "Зд".bytes() {
        println!("{b}");
    }
}
$ cargo run -q
З
д
208
151
208
180
```

- `chars()` decodes the bytes and hands out two chars, `З` and `д`. `bytes()` hands out the four bytes as they are, the ones `as_bytes()` printed.
- The std docs on `chars`: "It’s important to remember that char represents a Unicode Scalar Value, and might not match your idea of what a ‘character’ is." A section below shows how they differ.

## How UTF-8 stores a char

Each char takes one to four bytes. Print a few with their code points and their bytes in binary:

```console runnable
$ cat src/main.rs
fn main() {
    println!("a char is {} bytes", size_of::<char>());
    for c in "aéЗ€🦀".chars() {
        let mut buf = [0; 4];
        let encoded = c.encode_utf8(&mut buf);
        print!("{c} U+{:04X} {} byte(s):", c as u32, c.len_utf8());
        for b in encoded.bytes() {
            print!(" {b:08b}");
        }
        println!();
    }
}
$ cargo run -q
a char is 4 bytes
a U+0061 1 byte(s): 01100001
é U+00E9 2 byte(s): 11000011 10101001
З U+0417 2 byte(s): 11010000 10010111
€ U+20AC 3 byte(s): 11100010 10000010 10101100
🦀 U+1F980 4 byte(s): 11110000 10011111 10100110 10000000
```

- `size_of::<char>()` is 4: a `char` on its own always takes 4 bytes, as in the scalar types lesson. In a string, each char takes only the bytes it needs.
- `c as u32` is the char's number, its code point, and `{:04X}` prints it in hex with at least four digits, the way Unicode writes it: `U+0061` for `a`. `len_utf8()` is how many bytes the char takes in UTF-8.
- `encode_utf8(&mut buf)` writes the char's bytes into `buf`, a 4-byte array, and returns them as a string slice; `bytes()` walks them and `{b:08b}` prints each one as 8 binary digits.

The patterns are UTF-8's, from RFC 3629, which defines it:

| Code points | Bytes |
| --- | --- |
| U+0000 to U+007F | `0xxxxxxx` |
| U+0080 to U+07FF | `110xxxxx 10xxxxxx` |
| U+0800 to U+FFFF | `1110xxxx 10xxxxxx 10xxxxxx` |
| U+10000 to U+10FFFF | `11110xxx 10xxxxxx 10xxxxxx 10xxxxxx` |

- The `x`s hold the code point's bits. `a`, U+0061, fits in the seven bits of a one-byte char. These first 128 code points are ASCII, so ASCII text is UTF-8 as it is.
- `é`, U+00E9, is `11101001` in binary, eight bits, one more than a one-byte char holds. It takes two: `110` and the top bits `00011`, then `10` and the low six bits `101001`. That is `11000011 10101001`, the bytes 195 and 169 of `héllo` in the slices lesson.
- A char's first byte starts with `0`, `110`, `1110` or `11110`, and says how many bytes the char has. Every other byte starts with `10`. So any byte tells whether a char starts there: an index that lands on a byte starting with `10` is inside a char, and a slice can't start or end there.

```diagram utf8-bytes
`aé€🦀` in memory: four chars in ten bytes. Each char's first byte says how many bytes it has, and a slice can only start or end at the boundaries between chars, 0, 1, 3, 6 and 10.
```

## Chars and grapheme clusters

The Book: "there are actually three relevant ways to look at strings from Rust’s perspective: as bytes, scalar values, and grapheme clusters (the closest thing to what we would call letters)." Scalar values are the chars:

```console runnable
$ cat src/main.rs
fn main() {
    let word: Vec<char> = "नमस्ते".chars().collect();
    println!("{word:?}");
    let composed = "é";
    let decomposed = "e\u{301}";
    println!("{composed} {decomposed} equal: {}", composed == decomposed);
    println!(
        "{} and {} chars",
        composed.chars().count(),
        decomposed.chars().count()
    );
    let reversed: String = decomposed.chars().rev().collect();
    println!("{reversed:?}");
}
$ cargo run -q
['न', 'म', 'स', '\u{94d}', 'त', '\u{947}']
é é equal: false
1 and 2 chars
"\u{301}e"
```

- `collect()` gathers the chars of `नमस्ते` into a `Vec<char>`: six of them. The Book: "There are six char values here, but the fourth and sixth are not letters: They’re diacritics that don’t make sense on their own." A reader sees four letters, four grapheme clusters, two of them a letter with its mark.
- `{:?}` writes the fourth and sixth chars as their code points, `'\u{94d}'` and `'\u{947}'`. They are marks drawn on the letter before them, and between quotes on their own there's no letter for them.
- `é` can be one char, U+00E9, or two: `e` and U+0301, a combining acute accent, written in the literal as the escape `\u{301}`. Both print as `é`. `==` compares the bytes, so they aren't equal, and they are 1 and 2 chars.
- Reversing the chars of `e\u{301}` puts the accent first, with no letter before it, so `{:?}` writes it as `\u{301}`. Reversed by chars, the text breaks; reversed by grapheme clusters, it would stay `é`.
- The Book: "Getting grapheme clusters from strings, as with the Devanagari script, is complex, so this functionality is not provided by the standard library. Crates are available on crates.io if this is the functionality you need."

## Taking the nth char

```console runnable
$ cat src/main.rs
fn main() {
    let hello = "Здравствуйте";
    println!("{:?} {:?}", hello.chars().nth(0), hello.bytes().nth(0));
    println!("{:?} {:?}", hello.chars().nth(11), hello.chars().nth(12));
}
$ cargo run -q
Some('З') Some(208)
Some('е') None
```

- `chars().nth(0)` is `Some('З')`, the first char, and `bytes().nth(0)` is `Some(208)`, the first byte: the two ways the E0277 note named.
- `nth(11)` is the twelfth char, the last `е`, and `nth(12)` is `None`: there is no thirteenth. `nth` returns an `Option`, like `get`, and never panics.
- To reach char `n`, `nth` decodes every char before it, starting from the first byte. That walk is the cost a `s[n]` would hide.

## Slicing by bytes

A range counts bytes too:

```console runnable
$ cat src/main.rs
fn main() {
    let hello = "Здравствуйте";
    let s = &hello[0..4];
    println!("{s}");
    println!("{:?} {:?}", hello.get(0..1), hello.get(0..2));
    let first = &hello[0..1];
    println!("{first}");
}
$ cargo run -q
Зд
None Some("З")

thread 'main' (1532) panicked at src/main.rs:6:23:
end byte index 1 is not a char boundary; it is inside 'З' (bytes 0..2 of string)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `&hello[0..4]` is the first four bytes, the two chars `Зд`.
- `get(0..1)` is `None`, because byte 1 is inside `З`, and `get(0..2)` is `Some("З")`. This is the slices lesson's `get`, which returns `None` where a range would cut a char.
- `&hello[0..1]` compiled, and panicked when it ran: `end byte index 1 is not a char boundary; it is inside 'З' (bytes 0..2 of string)`, the panic the slices lesson showed for `héllo`. A range is checked when the program runs, the way a vector's index is.

## From bytes to a String

Bytes from a file or a network may not be UTF-8. `String::from_utf8` checks them:

```console runnable
$ cat src/main.rs
fn main() {
    let good = String::from_utf8(vec![208, 151, 208, 180]);
    println!("{good:?}");
    let cut = String::from_utf8(vec![208, 151, 208]);
    println!("{cut:?}");
    let lossy = String::from_utf8_lossy(&[72, 105, 255, 33]);
    println!("{lossy}");
}
$ cargo run -q
Ok("Зд")
Err(FromUtf8Error { bytes: [208, 151, 208], error: Utf8Error { valid_up_to: 2, error_len: None } })
Hi�!
```

- `String::from_utf8` takes a `Vec<u8>` and returns a `Result`: `Ok("Зд")` when the bytes are valid UTF-8. The std docs: "This method will take care to not copy the vector, for efficiency’s sake." The vector becomes the string's buffer.
- `[208, 151, 208]` is `З` and then only the first byte of `д`, so the result is `Err`, with a `FromUtf8Error`. It keeps the bytes, "The vector you moved in is also included", and a `Utf8Error` with the details.
- `valid_up_to: 2` is how many bytes at the start are valid, the two of `З`. `error_len: None` means the bytes ran out in the middle of a char. The std docs: "this could be a valid char whose UTF-8 byte sequence is spanning multiple chunks", as when a file is read in pieces.
- `String::from_utf8_lossy` never fails. It "will replace any invalid UTF-8 sequences with U+FFFD REPLACEMENT CHARACTER, which looks like this: �". 255 is never part of UTF-8; RFC 3629: "The octet values C0, C1, F5 to FF never appear." So 72, 105, 255, 33 is `Hi�!`.
- `from_utf8_lossy` takes a slice, `&[u8]`, and returns a `Cow<str>`: the text borrowed from the bytes when they were valid, or a new `String` when characters had to be replaced. It prints like either. `Cow` is in [[smart-pointers]].

And back to bytes:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::with_capacity(8);
    s.push_str("Зд");
    println!("len {} capacity {}", s.len(), s.capacity());
    let bytes: Vec<u8> = s.into_bytes();
    println!("{bytes:?}");
}
$ cargo run -q
len 4 capacity 8
[208, 151, 208, 180]
```

- `String::with_capacity(8)`, from the stack and heap lesson, makes room for 8 bytes, and `Зд` fills 4 of them. A `String`'s length and capacity both count bytes; the std docs: "the capacity is the size of the buffer in bytes".
- `into_bytes` turns the `String` into its `Vec<u8>` without a copy, as in the ownership in APIs lesson: "This consumes the String, so we do not need to copy its contents."
- That `Vec<u8>` is all a `String` holds, along with a promise: "Strings are always valid UTF-8." Every way in keeps it. `push` takes only whole `char`s, `from_utf8` returns an `Err` for invalid bytes, and a range that would cut a char panics.

## Check yourself

```quiz
id: len-counts-bytes
question: "What does `\"Здравствуйте\".len()` return? The word has 12 letters, each one 2 bytes in UTF-8."
options:
  - text: "24"
    correct: true
  - text: "12"
    why: "That is `chars().count()`. `len` counts bytes."
  - text: "48"
    why: "That would be 4 bytes per letter, the size of a `char` on its own. In a string, each char takes only the bytes UTF-8 needs."
explain: "`len` is the number of bytes the text takes in memory."
```

```quiz
id: plus-takes-the-left
question: "`s1` and `s2` are `String`s. After `let s3 = s1 + &s2;`, which of them can you still use?"
options:
  - text: "`s2` and `s3`"
    correct: true
  - text: "`s1`, `s2` and `s3`"
    why: "`+` calls `add(self, s: &str)`, which takes `s1` by value and reuses its buffer for `s3`."
  - text: "Only `s3`"
    why: "`s2` was only borrowed, as `&s2`."
explain: "The left side of `+` is moved into the result; the right side is borrowed and copied from."
```

```quiz
id: two-literals
question: "Why doesn't `let s = \"Hello, \" + \"world!\";` compile?"
options:
  - text: "`+` needs an owned `String` on the left, and both sides are `&str`"
    correct: true
  - text: "Strings can't be joined with `+` in Rust"
    why: "`String + &str` works. It is two `&str`s that can't be added."
  - text: "`+` needs a `String` on both sides"
    why: "The right side must be a `&str`; `String + String` is E0308."
explain: "E0369. `\"Hello, \".to_owned() + \"world!\"` compiles, and `format!` reads better for more pieces."
```

```quiz
id: why-no-index
question: "Why does `s[0]` not compile when `s` is a `String`?"
options:
  - text: "A char takes 1 to 4 bytes, so a number could mean a byte, a char or a letter, and finding the nth char isn't constant time"
    correct: true
  - text: "Strings are immutable, so they can't be indexed"
    why: "A `String` can change, and indexing would only read it. The problem is what a single number would mean in UTF-8."
  - text: "Index 0 could be past the end of an empty string"
    why: "It is refused for every string, empty or not, at compile time; a vector's out-of-range index panics instead."
explain: "Ranges are allowed, and count bytes. For chars, use `s.chars().nth(i)`."
```

```quiz
id: char-in-a-string
question: "How many bytes does `é`, U+00E9, take inside a `&str`, and as a `char` on its own?"
options:
  - text: "2 in the string, 4 as a `char`"
    correct: true
  - text: "1 and 1"
    why: "Only the 128 code points up to U+007F fit in one UTF-8 byte, and a `char` is always 4 bytes."
  - text: "4 and 4"
    why: "In a string, UTF-8 uses only as many bytes as the code point needs."
explain: "U+00E9 needs 8 bits, more than one byte's 7, so UTF-8 writes it as `110xxxxx 10xxxxxx`."
```

```quiz
id: combining-mark
question: "What is `\"e\\u{301}\".chars().count()`? It prints as `é`."
options:
  - text: "2"
    correct: true
  - text: "1"
    why: "It is one grapheme cluster, but two chars: `e` and the combining accent U+0301."
  - text: "3"
    why: "The escape `\\u{301}` writes a single char."
explain: "A char is a Unicode scalar value; a letter on screen can be several of them."
```

```quiz
id: get-inside-a-char
question: "`let s = \"Зд\";` What does `s.get(0..1)` return?"
options:
  - text: "`None`"
    correct: true
  - text: "`Some(\"З\")`"
    why: "`З` takes two bytes, so that is `s.get(0..2)`."
  - text: "It panics"
    why: "`&s[0..1]` would panic. `get` returns `None` instead."
explain: "Byte 1 is inside `З`, so no slice can end there."
```

```command
id: explain-e0369
question: Print rustc's full explanation of E0369, a binary operator used on a type that doesn't support it.
accept: [rustc --explain E0369]
pattern: '^rustc --explain E0369$'
placeholder: rustc …
```

## Practice

```task
id: build-a-greeting
title: Build a greeting
goal: |
  `~/lab/crates/greeting` builds a greeting with `+` and doesn't compile. Build it with `format!` instead, so that the program prints `Hello, Ana from Lyon!` and then `Ana lives in Lyon`.
hints:
  - "Build it to see the error: `+` needs a `String` on the left and a `&str` on the right, and it takes the `String` on the left."
  - "`format!` borrows its arguments, so `name` and `city` can still be printed afterwards."
  - "`let greeting = format!(\"Hello, {name} from {city}!\");`"
folder: /home/learner/lab/crates/greeting
setup: |
  @include shared/strings.sh
checks:
  - name: cargo run prints the greeting
    run: sy-run /home/learner/lab/crates/greeting
    expect: |
      Hello, Ana from Lyon!
      Ana lives in Lyon
  - name: the greeting is built with format!
    run: grep -c 'format!(' /home/learner/lab/crates/greeting/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/greeting
    expect: ok
solution: |
  cd /home/learner/lab/crates/greeting
  sed -i 's/let greeting = .*/let greeting = format!("Hello, {name} from {city}!");/' src/main.rs
  cargo build
```

```task
id: first-letters
title: First letters
goal: |
  `~/lab/crates/initials` is a library whose `initials` returns the first letter of each word of a name: `"Ana Maria"` gives `"AM"`. It panics on `"Élodie Ünal"`. Make it work for every name, so that `"Élodie Ünal"` gives `"ÉÜ"` and `"🦀 crab"` gives `"🦀c"`.
hints:
  - "`&word[..1]` is the first byte, and `É` takes two: the range ends inside it."
  - "`word.chars().next()` is the first char, as an `Option<char>`, `None` for an empty word."
  - "`if let Some(first) = word.chars().next() { found.push(first); }`"
folder: /home/learner/lab/crates/initials
setup: |
  @include shared/strings.sh
checks:
  - name: initials passes the tests
    run: |
      sy-test /home/learner/lab/crates/initials <<'RS'
      use initials::initials;

      #[test]
      fn ascii_names() {
          assert_eq!(initials("Ana Maria"), "AM");
          assert_eq!(initials("  bo  "), "b");
          assert_eq!(initials(""), "");
      }

      #[test]
      fn letters_of_more_than_one_byte() {
          assert_eq!(initials("Élodie Ünal"), "ÉÜ");
          assert_eq!(initials("Зоя Петрова"), "ЗП");
          assert_eq!(initials("🦀 crab"), "🦀c");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/initials
    expect: ok
solution: |
  cd /home/learner/lab/crates/initials
  cat > src/lib.rs <<'RS'
  /// The first letter of each word of `name`: "Ana Maria" gives "AM".
  pub fn initials(name: &str) -> String {
      let mut found = String::new();
      for word in name.split_whitespace() {
          if let Some(first) = word.chars().next() {
              found.push(first);
          }
      }
      found
  }
  RS
  cargo build
```

```task
id: decode-bytes
title: Decode the bytes
goal: |
  `~/lab/crates/decode` is a library with one function left as `todo!()`: `describe` takes some bytes and returns `"text: "` followed by the text when they are valid UTF-8, and `"not UTF-8 after N bytes"` when they aren't, where N is how many bytes at the start are valid. Write it with `String::from_utf8`.
hints:
  - "`String::from_utf8(bytes)` returns `Ok(text)` or `Err(e)`; `match` on it."
  - "`e.utf8_error().valid_up_to()` is how many bytes at the start are valid."
  - "`Err(e) => format!(\"not UTF-8 after {} bytes\", e.utf8_error().valid_up_to()),`"
folder: /home/learner/lab/crates/decode
setup: |
  @include shared/strings.sh
checks:
  - name: describe passes the tests
    run: |
      sy-test /home/learner/lab/crates/decode <<'RS'
      use decode::describe;

      #[test]
      fn valid_text() {
          assert_eq!(describe(vec![72, 105]), "text: Hi");
          assert_eq!(describe(vec![208, 151, 208, 180]), "text: Зд");
          assert_eq!(describe(Vec::new()), "text: ");
      }

      #[test]
      fn invalid_bytes() {
          assert_eq!(describe(vec![208, 151, 208]), "not UTF-8 after 2 bytes");
          assert_eq!(describe(vec![255, 72]), "not UTF-8 after 0 bytes");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/decode
    expect: ok
solution: |
  cd /home/learner/lab/crates/decode
  cat > src/lib.rs <<'RS'
  /// "text: " and the text, when `bytes` are valid UTF-8; otherwise "not UTF-8 after N bytes", where
  /// N is how many bytes at the start are valid.
  pub fn describe(bytes: Vec<u8>) -> String {
      match String::from_utf8(bytes) {
          Ok(text) => format!("text: {text}"),
          Err(e) => format!("not UTF-8 after {} bytes", e.utf8_error().valid_up_to()),
      }
  }
  RS
  cargo build
```
