---
id: string-apis
title: String APIs
summary: "The methods that do the everyday work on text: search it with `contains` and `find`, cut it up with `split`, `split_whitespace`, `lines` and `split_once`, clean it with `trim` and `strip_prefix`, change it with `replace`, `insert` and `retain`, change its case, walk its chars with their byte positions, and read values out of it with `parse`. Most of them hand back slices of the original string, and the borrow checker holds you to that. Then `join` and `repeat`, and the conversions between `String`, `&str`, bytes and `char`s, in one table."
minutes: 40
objectives:
  - Search a string with `contains`, `starts_with`, `find` and `rfind`, with a `char`, a `&str`, an array of chars or a closure as the pattern
  - Cut a string up with `split`, `split_whitespace`, `lines`, `splitn` and `split_once`, and keep the pieces past a change to the string by copying them into `String`s
  - Clean and change text with `trim`, `strip_prefix`, `replace`, `insert`, `remove`, `truncate` and `retain`
  - Change case with `to_uppercase`, `to_lowercase` and their ASCII versions, and walk chars with their byte positions with `char_indices`
  - Parse numbers, booleans and chars with `parse`, and read the errors for text that doesn't parse
  - Join strings with `join`, `concat` and `repeat`, and convert between `String`, `&str`, `&[u8]`, `Vec<u8>` and `char`
sources:
  - title: The standard library, the str type
    url: https://doc.rust-lang.org/std/primitive.str.html
  - title: The standard library, String
    url: https://doc.rust-lang.org/std/string/struct.String.html
  - title: The standard library, FromStr
    url: https://doc.rust-lang.org/std/str/trait.FromStr.html
resources:
  - title: The standard library, the Pattern trait
    url: https://doc.rust-lang.org/std/str/pattern/trait.Pattern.html
    kind: reference
    note: "Every type that can be a pattern for `find`, `split`, `trim_matches` and the rest, and what each one matches."
  - title: Rust by Example, Strings
    url: https://doc.rust-lang.org/rust-by-example/std/str.html
    kind: guide
    note: "`String` and `&str` in one commented program, then escapes, raw strings and byte strings."
---

## Searching

Back in `~/lab/text`, the package from the last lesson. A string can be searched for a piece of text, a char, or chars that pass a test:

```console runnable
$ cat src/main.rs
fn main() {
    let line = "GET /index.html HTTP/1.1";
    println!("{}", line.contains("index"));
    println!("{} {}", line.starts_with("GET"), line.ends_with("1.0"));
    println!("{:?} {:?}", line.find('/'), line.rfind('/'));
    println!("{:?} {:?}", line.find("HTTP"), line.find("POST"));
    println!("{:?}", line.find(|c: char| c.is_ascii_digit()));
    println!("{:?}", line.find(['.', ' ']));
}
$ cargo run -q
true
true false
Some(4) Some(20)
Some(16) None
Some(21)
Some(3)
```

- `contains`, `starts_with` and `ends_with` answer yes or no. The request line contains `index`, starts with `GET` and ends with `1.1`, not `1.0`.
- `find` returns the byte index where the first match starts, `Some(4)` for the first `/`, and `rfind` where the last match starts, `Some(20)`. `None` means no match, as for `POST`. The option lesson met `find`.
- What to look for is a pattern. The std docs: "The pattern can be a &str, char, a slice of chars, or a function or closure that determines if a character matches." `'/'` is a char and `"HTTP"` a `&str`.
- `|c: char| c.is_ascii_digit()` is a closure, called with each char in turn: the first char it returns `true` for is the `1` at 21.
- `['.', ' ']` is an array of chars, and matches any of them: the space at 3 comes before the `.` at 10.
- The same patterns work for `split`, `trim_matches`, `strip_prefix` and `replace`, below.

## Splitting

```console runnable
$ cat src/main.rs
fn main() {
    let row = "ana,32,,lyon";
    let fields: Vec<&str> = row.split(',').collect();
    println!("{fields:?}");
    let empty: Vec<&str> = "".split(',').collect();
    println!("{empty:?}");
    let spaced = " one  two\tthree\n";
    let by_space: Vec<&str> = spaced.split(' ').collect();
    println!("{by_space:?}");
    let words: Vec<&str> = spaced.split_whitespace().collect();
    println!("{words:?}");
    for line in "first\nsecond\r\nthird\n".lines() {
        println!("{line:?}");
    }
}
$ cargo run -q
["ana", "32", "", "lyon"]
[""]
["", "one", "", "two\tthree\n"]
["one", "two", "three"]
"first"
"second"
"third"
```

- `split(',')` hands out the pieces between the commas, and `collect` gathers them into a `Vec<&str>`. Two commas in a row have an empty piece between them, `""`: `split` keeps every piece, empty or not.
- An empty string gives one empty piece, `[""]`, not an empty list. The std docs: "If there are no matches the full string slice is returned as the only item in the iterator." Code that splits a line has to expect a blank one.
- Split at `' '`, the leading space and the double space give empty pieces too. The tab and the newline stay inside the last piece: only a space matches `' '`.
- `split_whitespace` splits at any run of whitespace, spaces, tabs and newlines alike, and hands out no empty pieces. The std docs: "separated by any amount of whitespace."
- `lines` splits at the ends of lines, `\n` or `\r\n`, and leaves them out. The text ends in `\n`, and there's no empty fourth line: "A string that ends with a final line ending will return the same lines as an otherwise identical string without a final line ending."

## Splitting in two

```console runnable
$ cat src/main.rs
fn main() {
    let header = "Host: example.com:8080";
    let all: Vec<&str> = header.split(':').collect();
    println!("{all:?}");
    let two: Vec<&str> = header.splitn(2, ':').collect();
    println!("{two:?}");
    println!("{:?}", header.split_once(": "));
    println!("{:?}", "example.com:8080".rsplit_once(':'));
    println!("{:?}", "localhost".split_once(':'));
}
$ cargo run -q
["Host", " example.com", "8080"]
["Host", " example.com:8080"]
Some(("Host", "example.com:8080"))
Some(("example.com", "8080"))
None
```

- `split(':')` splits at every colon, and the port comes off the host. `splitn(2, ':')` hands out at most 2 pieces: it splits at the first colon and leaves the rest together.
- `split_once(": ")`, from the `if let` lesson, splits at the first match into a pair, inside `Some`. Its pattern is the two chars `": "`, so the second part has no leading space.
- `rsplit_once(':')` splits at the last match instead: the host and the port.
- Both return `None` when nothing matches, as in `localhost`.

## The pieces borrow the string

`split` copies nothing. Each piece is a `&str` that points into the string it came from, and keeps that string borrowed:

```console runnable
$ cat src/main.rs
fn main() {
    let mut buffer = String::from("red green");
    let words: Vec<&str> = buffer.split(' ').collect();
    buffer.clear();
    println!("{words:?}");
}
$ cargo build -q
error[E0502]: cannot borrow `buffer` as mutable because it is also borrowed as immutable
 --> src/main.rs:4:5
  |
3 |     let words: Vec<&str> = buffer.split(' ').collect();
  |                            ------ immutable borrow occurs here
4 |     buffer.clear();
  |     ^^^^^^^^^^^^^^ mutable borrow occurs here
5 |     println!("{words:?}");
  |                ----- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `text` (bin "text") due to 1 previous error
```

- [E0502](https://doc.rust-lang.org/error_codes/E0502.html): `cannot borrow buffer as mutable because it is also borrowed as immutable`. `buffer.split(' ')` borrows `buffer`, and the `&str`s in `words` keep the borrow alive until `words` is printed. `clear` needs `&mut buffer` in between.
- If `clear` ran, `words` would point at text that is gone. It is the rule that stopped a vector's `push` while a reference into it was alive, in the vectors lesson.

To keep the pieces while the string changes, copy each one into its own `String`:

```console runnable
$ cat src/main.rs
fn main() {
    let mut buffer = String::from("red green");
    let mut words: Vec<String> = Vec::new();
    for word in buffer.split(' ') {
        words.push(word.to_string());
    }
    buffer.clear();
    println!("{words:?} {buffer:?}");
}
$ cargo run -q
["red", "green"] ""
```

- `word.to_string()` copies a piece, so `words` is a `Vec<String>` that owns its text and borrows nothing. `buffer` is cleared, `""`, and the words are still there.

## Trimming

```console runnable
$ cat src/main.rs
fn main() {
    let input = " \t hello world \n";
    println!("{:?}", input.trim());
    println!("{:?}", input.trim_start());
    println!("{:?}", input.trim_end());
    println!(
        "{:?} {:?}",
        "xxhixx".trim_matches('x'),
        "007".trim_start_matches('0')
    );
    println!(
        "{:?} {:?}",
        "v1.2".strip_prefix('v'),
        "1.2".strip_prefix('v')
    );
    println!("{:?}", "report.txt".strip_suffix(".txt"));
}
$ cargo run -q
"hello world"
"hello world \n"
" \t hello world"
"hi" "7"
Some("1.2") None
Some("report")
```

- `trim` removes the whitespace at both ends, the spaces, the tab and the newline, and keeps the space inside. `trim_start` and `trim_end` remove one end each. `{:?}` shows what is left, with the tab and the newline as `\t` and `\n`.
- `trim_matches('x')` removes a pattern from both ends, as many times as it repeats, and `trim_start_matches('0')` from the start only: `007` becomes `7`.
- `strip_prefix('v')` removes the prefix once and returns `Some` with the rest, or `None` when the string doesn't start with it. The std docs: "Unlike trim_start_matches, this method removes the prefix exactly once." `strip_suffix` does the same at the end: `report`.
- They all return a `&str`, a slice of the original. Nothing is copied, and the original doesn't change.

## Replacing

```console runnable
$ cat src/main.rs
fn main() {
    let s = "one fish two fish";
    println!("{}", s.replace("fish", "cat"));
    println!("{}", s.replacen("fish", "cat", 1));
    println!("{}", s.replace(' ', "_"));
    println!("{s}");
}
$ cargo run -q
one cat two cat
one cat two fish
one_fish_two_fish
one fish two fish
```

- `replace` changes every match: both `fish` become `cat`. The std docs: "replace creates a new String, and copies the data from this string slice into it." It returns that `String`, and `s` is unchanged, as the last line shows.
- `replacen` with `1` changes only the first match. The pattern can be a char too: `replace(' ', "_")`.

## Changing a String in place

A `String` has methods that change it where it is:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("ello world");
    s.insert(0, 'h');
    s.insert_str(5, ",");
    println!("{s}");
    let last = s.pop();
    let first = s.remove(0);
    println!("{s} {last:?} {first:?}");
    s.truncate(4);
    println!("{s}");
    s.retain(|c| c != 'l');
    println!("{s}");
}
$ cargo run -q
hello, world
ello, worl Some('d') 'h'
ello
eo
```

- `insert(0, 'h')` puts a char at byte index 0, and `insert_str(5, ",")` a `&str` at byte index 5: `hello, world`.
- `pop` removes the last char and returns it, `Some('d')`, or `None` when the string is empty. `remove(0)` removes the char at byte index 0 and returns it, `'h'`.
- `truncate(4)` keeps the first 4 bytes: `ello`. `retain` keeps the chars for which a closure returns `true`, like a vector's `retain`; `c != 'l'` removes both `l`s, and leaves `eo`.
- `insert`, `insert_str` and `remove` move every byte after the index to make room or close the gap. The std docs warn: "Note that calling this in a loop can result in quadratic behavior."

The indexes are byte indexes, and each one must be a char boundary:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("Зд");
    s.insert(1, '!');
    println!("{s}");
}
$ cargo run -q

thread 'main' (1589) panicked at src/main.rs:3:7:
assertion failed: self.is_char_boundary(idx)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `assertion failed: self.is_char_boundary(idx)`: byte 1 is inside `З`. The std docs for `insert`: "Panics if idx is larger than the String’s length, or if it does not lie on a char boundary." `insert_str`, `remove` and `truncate` check the same.

## Upper and lower case

```console runnable
$ cat src/main.rs
fn main() {
    println!("{} {}", "Hello".to_uppercase(), "Hello".to_lowercase());
    println!("{}", "straße".to_uppercase());
    println!("{}", "ὈΔΥΣΣΕΎΣ".to_lowercase());
    println!("{}", "straße".to_ascii_uppercase());
    let mut word = String::from("rust");
    word.make_ascii_uppercase();
    println!("{word} {}", "Rust".eq_ignore_ascii_case("RUST"));
    let upper: Vec<char> = 'ß'.to_uppercase().collect();
    println!("{upper:?} {}", 'ß'.to_uppercase());
}
$ cargo run -q
HELLO hello
STRASSE
ὀδυσσεύς
STRAßE
RUST true
['S', 'S'] SS
```

- `to_uppercase` and `to_lowercase` return a new `String` with every letter changed, by Unicode's rules, so not only English letters.
- By Unicode's rules, `ß` becomes two letters in upper case: `SS`. The std docs: "Since some characters can expand into multiple characters when changing the case, this function returns a String instead of modifying the parameter in-place."
- The Greek word is the std docs' example. A lower case `Σ` is `σ` inside a word and `ς` at its end, and `to_lowercase` picks by position: `ὀδυσσεύς`.
- `to_ascii_uppercase` changes `a` to `z` only: "non-ASCII letters are unchanged", so `ß` stays. `make_ascii_uppercase` does the same to a `String` in place, and `eq_ignore_ascii_case` compares two strings as if both were in one case.
- A `char`'s `to_uppercase` returns an iterator, since one char can become several, and `collect` gathers `['S', 'S']`. The iterator prints with `{}` too: `SS`.

## Chars with their positions

`char_indices` hands out each char with the byte index where it starts:

```console runnable
$ cat src/main.rs
fn main() {
    for (i, c) in "aé€🦀".char_indices() {
        println!("{i} {c}");
    }
    let s = "héllo wörld";
    let end = match s.char_indices().nth(3) {
        Some((i, _)) => i,
        None => s.len(),
    };
    println!("{end} {}", &s[..end]);
}
$ cargo run -q
0 a
1 é
3 €
6 🦀
4 hél
```

- The std docs: "The iterator yields tuples. The position is first, the char is second." The `for` takes each tuple apart into `i` and `c`. 0, 1, 3 and 6 are the char boundaries of the utf8-bytes diagram in the last lesson.
- So it can cut a string after a number of chars. `nth(3)` is the fourth char's tuple, the second `l`, which starts at byte 4, and `&s[..4]` is the first three chars, `hél`. A position from `char_indices` is always a boundary, so the cut can't panic.
- When the string has fewer chars, `nth` is `None`, and `s.len()` keeps the whole string.

## Parsing

`parse` turns text into a value of another type, as the guessing game and the numeric conversions lesson did for numbers. The std docs: "parse can parse into any type that implements the FromStr trait", and floats, `bool` and `char` do:

```console runnable
$ cat src/main.rs
fn main() {
    let n: i32 = "-42".parse().unwrap();
    let x = "3.5".parse::<f64>().unwrap();
    let yes: bool = "true".parse().unwrap();
    let c: char = "é".parse().unwrap();
    println!("{n} {x} {yes} {c}");
    println!("{:?}", "3,5".parse::<f64>());
    println!("{:?}", "yes".parse::<bool>());
    println!("{:?}", "ab".parse::<char>());
    println!("{:?}", "1e3".parse::<f64>());
}
$ cargo run -q
-42 3.5 true é
Err(ParseFloatError { kind: Invalid })
Err(ParseBoolError)
Err(ParseCharError { kind: TooManyChars })
Ok(1000.0)
```

- The target type comes from the annotation, `let n: i32`, or from the turbofish, `parse::<f64>()`. The std docs: "Because parse is so general, it can cause problems with type inference." With neither, the build fails with E0284, as in the scalar types lesson.
- `-42`, `3.5`, `true` and `é` become an `i32`, an `f64`, a `bool` and a `char`. `1e3` is a float as well, written with an exponent: 1000.
- Each type has its own error. `3,5` isn't a float, since the decimal separator is a `.`: `ParseFloatError`. A `bool` parses only from `true` and `false`, so `yes` is a `ParseBoolError`. A `char` takes exactly one char, and `ab` is `TooManyChars`.

`split`, `trim` and `parse` together read the fields of a line:

```console runnable
$ cat src/main.rs
fn main() {
    let line = "3, 14, 15, x, 92";
    let mut numbers = Vec::new();
    for part in line.split(',') {
        match part.trim().parse::<i32>() {
            Ok(n) => numbers.push(n),
            Err(e) => println!("skipping {part:?}: {e}"),
        }
    }
    println!("{numbers:?}");
}
$ cargo run -q
skipping " x": invalid digit found in string
[3, 14, 15, 92]
```

- `split(',')` hands out ` 14` with its space, and `parse` rejects spaces, as the numeric conversions lesson showed, so each piece is trimmed first.
- `x` doesn't parse, and `{e}` prints the error with `Display`: `invalid digit found in string`. `{part:?}` prints the piece as `split` handed it out, `" x"`, space included.

## Joining and repeating

```console runnable
$ cat src/main.rs
fn main() {
    let colors = ["red", "green", "blue"];
    println!("{}", colors.join(", "));
    println!("{}", colors.concat());
    let owned = vec![String::from("a"), String::from("b")];
    println!("{}", owned.join("-"));
    println!("{}", "ab".repeat(3));
}
$ cargo run -q
red, green, blue
redgreenblue
a-b
ababab
```

- `join(", ")` joins a list of strings with a separator between them, and `concat` with nothing between. They work on arrays, vectors and slices, of `&str` or of `String`, and return a new `String`.
- `repeat(3)` is the string three times over.

## Converting

From `&str` to `String`, and back:

```console runnable
$ cat src/main.rs
fn main() {
    let literal: &str = "crab";
    let a: String = literal.to_string();
    let b: String = String::from(literal);
    let c: String = literal.to_owned();
    let d: String = literal.into();
    println!("{a} {b} {c} {d}");
    let borrowed: &str = &a;
    let also: &str = a.as_str();
    println!("{borrowed} {also} {}", a == literal);
}
$ cargo run -q
crab crab crab crab
crab crab true
```

- `to_string`, `String::from`, `to_owned` and `into` all copy a `&str` into a new `String`. `into` takes its target from the annotation `: String`: the `From` and `Into` pair of the numeric conversions lesson.
- `&a` borrows the `String` as a `&str`, through the deref coercion, and `as_str()` does it by name. Neither copies.
- `a == literal` compares a `String` with a `&str`: `true`.

Bytes:

```console runnable
$ cat src/main.rs
fn main() {
    let text = "hé";
    let bytes: &[u8] = text.as_bytes();
    let back: &str = std::str::from_utf8(bytes).unwrap();
    println!("{bytes:?} {back}");
    let owned: Vec<u8> = String::from(text).into_bytes();
    let string: String = String::from_utf8(owned).unwrap();
    println!("{string}");
    let b: u8 = b'a';
    let raw: &[u8; 2] = b"hi";
    println!("{b} {raw:?} {}", b as char);
}
$ cargo run -q
[104, 195, 169] hé
hé
97 [104, 105] a
```

- `as_bytes` views a `&str` as a `&[u8]`: `h` is 104, and `é` is 195 and 169. `std::str::from_utf8` goes back, checking that the bytes are UTF-8, and returns a `Result<&str, Utf8Error>`. Neither copies.
- `into_bytes` and `String::from_utf8` are the owned versions, from the last lesson.
- `b'a'` is a byte literal, the `u8` 97, the ASCII code of `a`. `b"hi"` is a byte string literal, a `&[u8; 2]`: a reference to an array of bytes. `b as char` turns a `u8` into a `char`, as in the numeric conversions lesson.

And `char`s:

```console runnable
$ cat src/main.rs
fn main() {
    let c = 'é';
    let one: String = c.to_string();
    let first: Option<char> = "crab".chars().next();
    let chars: Vec<char> = "crab".chars().collect();
    let back: String = chars.iter().collect();
    let reversed: String = "crab".chars().rev().collect();
    println!("{one} {first:?} {chars:?} {back} {reversed}");
    let mut s = String::new();
    s.push(c);
    s.push_str(&one);
    println!("{s} {}", s.len());
}
$ cargo run -q
é Some('c') ['c', 'r', 'a', 'b'] crab barc
éé 4
```

- `c.to_string()` makes a `String` of one char. `chars().next()` is the first char, an `Option<char>`, `None` for an empty string.
- `collect` gathers the chars into a `Vec<char>`, and `chars.iter().collect()` gathers them back into a `String`: `collect` builds the type the annotation names. `rev()` turns the chars around on the way: `barc`.
- `push` appends a `char` and `push_str` a `&str`. `éé` is 2 chars in 4 bytes.

The conversions in one table:

| From | To | With |
| --- | --- | --- |
| `&str` | `String` | `s.to_string()`, `String::from(s)`, `s.to_owned()`, `s.into()` |
| `String` | `&str` | `&s`, `s.as_str()` |
| `&str` | `&[u8]` | `s.as_bytes()` |
| `&[u8]` | `&str` | `std::str::from_utf8(b)`, a `Result` |
| `String` | `Vec<u8>` | `s.into_bytes()` |
| `Vec<u8>` | `String` | `String::from_utf8(v)`, a `Result` |
| `char` | `String` | `c.to_string()` |
| `&str` | `char`s | `s.chars()`, then `next()`, `nth(i)` or `collect()` |
| `char`s | `String` | `collect()` |
| `u8` | `char` | `b as char` |

## Check yourself

```quiz
id: split-empty
question: "What does `\"\".split(',').count()` return?"
options:
  - text: "1"
    correct: true
  - text: "0"
    why: "With no match, `split` hands out the whole string as its one piece, here an empty one."
  - text: "It panics"
    why: "Splitting an empty string is fine; it gives one empty piece."
explain: "Check for a blank line before splitting it, or use `split_whitespace`, which hands out no empty pieces."
```

```quiz
id: split-on-space
question: "What does `\"a  b\".split(' ')` hand out? There are two spaces between `a` and `b`."
options:
  - text: "`\"a\"`, `\"\"` and `\"b\"`"
    correct: true
  - text: "`\"a\"` and `\"b\"`"
    why: "That is `split_whitespace`. `split` keeps the empty piece between the two spaces."
  - text: "`\"a\"`, `\" \"` and `\"b\"`"
    why: "The spaces are what `split` cuts at, so neither is part of a piece."
explain: "`split` keeps every piece, empty ones included."
```

```quiz
id: find-byte-index
question: "What does `\"héllo\".find('l')` return?"
options:
  - text: "`Some(3)`"
    correct: true
  - text: "`Some(2)`"
    why: "`find` returns a byte index, and `é` takes two bytes."
  - text: "`3`"
    why: "`find` returns an `Option`: `None` when there's no match."
explain: "The index is a char boundary, so it can slice: `&s[..3]` is `hé`."
```

```quiz
id: pieces-borrow
question: "Why doesn't `let w: Vec<&str> = s.split(' ').collect(); s.clear(); println!(\"{w:?}\");` compile?"
options:
  - text: "The `&str`s in `w` borrow `s`, and `clear` needs `s` mutably while they are still in use"
    correct: true
  - text: "`split` moves `s`, so `s.clear()` uses a moved value"
    why: "`split` takes `&self`. It borrows `s`; it doesn't take it."
  - text: "`collect` can't build a `Vec<&str>`"
    why: "It can. The error is E0502, at `clear`."
explain: "Copy the pieces into `String`s with `to_string()` to keep them while `s` changes."
```

```quiz
id: strip-once
question: "What does `\"vvv1\".strip_prefix('v')` return?"
options:
  - text: "`Some(\"vv1\")`"
    correct: true
  - text: "`Some(\"1\")`"
    why: "That is what `trim_start_matches('v')` returns. `strip_prefix` removes the prefix exactly once."
  - text: "`\"vv1\"`"
    why: "`strip_prefix` returns an `Option`: `None` when the string doesn't start with the prefix."
explain: "`strip_prefix` tells you whether the prefix was there; `trim_start_matches` never fails."
```

```quiz
id: uppercase-new-string
question: "Why does `str::to_uppercase` return a new `String` instead of changing the text in place?"
options:
  - text: "Some chars become several when their case changes, like `ß` into `SS`, so the result may not fit where the original was"
    correct: true
  - text: "A `String` can never be changed in place"
    why: "`make_ascii_uppercase` changes a `String` in place: an ASCII letter is one byte in either case."
  - text: "To make it faster than changing the text in place"
    why: "The std docs give the reason: some characters expand into multiple characters."
explain: "`\"ß\".to_uppercase()` is `\"SS\"`: one char became two."
```

```quiz
id: parse-bool
question: "What does `\"True\".parse::<bool>()` return?"
options:
  - text: "`Err(ParseBoolError)`"
    correct: true
  - text: "`Ok(true)`"
    why: "Only `true` and `false`, in lower case, parse as a `bool`."
  - text: "It doesn't compile"
    why: "The turbofish names the type, so it compiles; the text is checked when it runs."
explain: "`parse` returns a `Result`, with an error type of its own for each target type."
```

```command
id: explain-e0284
question: Print rustc's full explanation of E0284, the error for a `parse` whose target type is never named.
accept: [rustc --explain E0284]
pattern: '^rustc --explain E0284$'
placeholder: rustc …
```

## Practice

```task
id: title-case
title: Title case
goal: |
  `~/lab/crates/titles` is a library with one function left as `todo!()`: `title_case` returns each word of a text with its first letter in upper case and the rest in lower case, the words separated by single spaces. `"hello WORLD"` gives `"Hello World"`, and `"élan VITAL"` gives `"Élan Vital"`.
hints:
  - "`text.split_whitespace()` hands out the words without the whitespace, however much of it there is."
  - "`word.chars().next()` is the first letter, which may take more than one byte: `&word[first.len_utf8()..]` is the rest of the word."
  - "`format!(\"{}{}\", first.to_uppercase(), rest.to_lowercase())` is one word. Push the words into a `Vec` and `join(\" \")` it."
folder: /home/learner/lab/crates/titles
setup: |
  @include shared/string-apis.sh
checks:
  - name: title_case passes the tests
    run: |
      sy-test /home/learner/lab/crates/titles <<'RS'
      use titles::title_case;

      #[test]
      fn ascii_words() {
          assert_eq!(title_case("hello WORLD"), "Hello World");
          assert_eq!(title_case("  rust  is\tfun "), "Rust Is Fun");
          assert_eq!(title_case(""), "");
      }

      #[test]
      fn letters_of_more_than_one_byte() {
          assert_eq!(title_case("élan VITAL"), "Élan Vital");
          assert_eq!(title_case("зоя ПЕТРОВА"), "Зоя Петрова");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/titles
    expect: ok
solution: |
  cd /home/learner/lab/crates/titles
  cat > src/lib.rs <<'RS'
  /// Each word of `text` with its first letter in upper case and the rest in lower case, the words
  /// separated by single spaces: "hello WORLD" gives "Hello World".
  pub fn title_case(text: &str) -> String {
      let mut words = Vec::new();
      for word in text.split_whitespace() {
          if let Some(first) = word.chars().next() {
              let rest = &word[first.len_utf8()..];
              words.push(format!("{}{}", first.to_uppercase(), rest.to_lowercase()));
          }
      }
      words.join(" ")
  }
  RS
  cargo build
```

```task
id: parse-marks
title: Read the marks
goal: |
  `~/lab/crates/marks` is a library with one function left as `todo!()`: `parse_marks` reads marks, whole numbers separated by commas, with or without spaces, so `"70, 85,90"` gives `Ok(vec![70, 85, 90])`. A piece that isn't a whole number makes it return `Err` with that piece, trimmed: `"70, x"` gives `Err` with `"x"`. A blank line has no marks: `Ok(vec![])`.
hints:
  - "Loop over `line.split(',')`, and `trim` each piece before you `parse` it."
  - "`match piece.trim().parse() { Ok(mark) => marks.push(mark), Err(_) => return Err(piece.trim().to_string()) }`"
  - "`\"\".split(',')` hands out one empty piece, which doesn't parse. When `line.trim().is_empty()`, return `Ok` with no marks before splitting."
folder: /home/learner/lab/crates/marks
setup: |
  @include shared/string-apis.sh
checks:
  - name: parse_marks passes the tests
    run: |
      sy-test /home/learner/lab/crates/marks <<'RS'
      use marks::parse_marks;

      #[test]
      fn numbers_with_spaces() {
          assert_eq!(parse_marks("70, 85,90"), Ok(vec![70, 85, 90]));
          assert_eq!(parse_marks(" 7 "), Ok(vec![7]));
      }

      #[test]
      fn a_blank_line_has_no_marks() {
          assert_eq!(parse_marks(""), Ok(vec![]));
          assert_eq!(parse_marks("   "), Ok(vec![]));
      }

      #[test]
      fn the_first_bad_piece_is_the_error() {
          assert_eq!(parse_marks("70, x, y"), Err(String::from("x")));
          assert_eq!(parse_marks("70,,85"), Err(String::new()));
          assert_eq!(parse_marks("70, -5"), Err(String::from("-5")));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/marks
    expect: ok
solution: |
  cd /home/learner/lab/crates/marks
  cat > src/lib.rs <<'RS'
  /// The marks in `line`, whole numbers separated by commas, as in "70, 85,90": Ok with the
  /// numbers, or Err with the first piece, trimmed, that isn't one. A blank line has no marks.
  pub fn parse_marks(line: &str) -> Result<Vec<u32>, String> {
      let mut marks = Vec::new();
      if line.trim().is_empty() {
          return Ok(marks);
      }
      for piece in line.split(',') {
          match piece.trim().parse() {
              Ok(mark) => marks.push(mark),
              Err(_) => return Err(piece.trim().to_string()),
          }
      }
      Ok(marks)
  }
  RS
  cargo build
```

```task
id: keep-the-tags
title: Keep the tags
goal: |
  `~/lab/crates/tags` reads two lines into one `String`, `buffer`, which it clears and reuses for each line, as a program reading a file line by line would. It collects the tags of each line, separated by commas, and doesn't compile. Make it print `["rust", "cargo", "clippy", "rustfmt"]`, with every line still read into `buffer`.
hints:
  - "Build it: each tag is a `&str` pointing into `buffer`, so `tags` keeps `buffer` borrowed, and `clear` and `push_str` can't change it."
  - "Keep copies instead: make `tags` a `Vec<String>`, and push `tag.trim().to_string()`."
folder: /home/learner/lab/crates/tags
setup: |
  @include shared/string-apis.sh
checks:
  - name: cargo run prints the tags
    run: sy-run /home/learner/lab/crates/tags
    expect: '["rust", "cargo", "clippy", "rustfmt"]'
  - name: every line still goes through the buffer
    run: grep -c -E 'buffer\.(clear|push_str)\(' /home/learner/lab/crates/tags/src/main.rs
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/tags
    expect: ok
solution: |
  cd /home/learner/lab/crates/tags
  sed -i 's/let mut tags: Vec<&str> = Vec::new();/let mut tags: Vec<String> = Vec::new();/; s/tags.push(tag.trim());/tags.push(tag.trim().to_string());/' src/main.rs
  cargo build
```
