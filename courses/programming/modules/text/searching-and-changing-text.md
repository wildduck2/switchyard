---
id: searching-and-changing-text
title: Searching and changing text
summary: Ask whether text contains, starts with or ends with something, find where it is, replace it, and change its case. Search without caring about case by lowering both sides, change text one character at a time, and see why upper case can make text longer.
minutes: 30
objectives:
  - Test text with `contains`, `starts_with` and `ends_with`, and find a position with `find`
  - Replace text with `replace`, and keep the new `String` it returns
  - Change case with `to_uppercase` and `to_lowercase`, and search without caring about case
  - Build changed text one character at a time with a loop over `chars`
sources:
  - title: Primitive Type str, method contains
    url: https://doc.rust-lang.org/std/primitive.str.html#method.contains
  - title: Primitive Type str, method replace
    url: https://doc.rust-lang.org/std/primitive.str.html#method.replace
  - title: Primitive Type str, method to_lowercase
    url: https://doc.rust-lang.org/std/primitive.str.html#method.to_lowercase
  - title: Primitive Type char, method to_uppercase
    url: https://doc.rust-lang.org/std/primitive.char.html#method.to_uppercase
resources:
  - title: The Rust Programming Language, An I/O Project, Working with Environment Variables
    url: https://doc.rust-lang.org/book/ch12-05-working-with-environment-variables.html
    kind: book
    note: The Book's search tool gets a case-insensitive search the same way, with `to_lowercase`.
  - title: Unicode FAQ, Case Mappings
    url: https://www.unicode.org/faq/casemap_charprop.html
    kind: reference
    note: Why upper and lower case are harder than they look in some languages.
---

## A search box

A library's website has a search box. Someone types `peace`, and they expect to see "War and Peace", even though they typed a small p. Another page of the site was written with British spellings, and the person who looks after the site wants every "colour" changed to "color". Both jobs come up in nearly every program that handles text: look for a piece of text inside another, and make a changed copy.

## Is it in there?

Three methods answer with `true` or `false`:

- **`contains`**: does the text have this piece anywhere in it?
- **`starts_with`**: does it begin with this piece?
- **`ends_with`**: does it end with this piece?

The piece you look for, the **pattern**, can be a `&str` such as `"and"` or a `char` such as `' '`. Make this lesson's project:

```console runnable
$ cd ~/lab/text
$ cargo new searching
    Creating binary (application) `searching` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd searching
```

Put each program below in `src/main.rs` and run it in `~/lab/text/searching`:

```rust
fn main() {
    let title = "War and Peace";

    println!("{}", title.contains("and"));
    println!("{}", title.contains("peace"));
    println!("{}", title.starts_with("War"));
    println!("{}", title.ends_with('e'));
    println!("{}", title.contains(' '));
}
```

```console runnable
$ cargo run
   Compiling searching v0.1.0 (/home/learner/lab/text/searching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/searching`
true
false
true
true
true
```

- "and" is in the middle of the title: `true`.
- "peace" is not: the title has "Peace", with a capital P, and the search compares characters exactly.
- `starts_with("War")` and `ends_with('e')` look only at the two ends.
- `contains(' ')` looks for a `char`, the space.

## Upper and lower case

**`to_lowercase`** and **`to_uppercase`** give back a new `String` with every letter changed. A search that does not care about case is **case-insensitive**: lower both the text and the pattern, then search:

```rust
fn matches(title: &str, query: &str) -> bool {
    title.to_lowercase().contains(&query.to_lowercase())
}

fn main() {
    println!("{}", "War and Peace".to_lowercase());
    println!("{}", "War and Peace".to_uppercase());
    println!("{}", matches("War and Peace", "peace"));
    println!("{}", matches("War and Peace", "PEACE"));
    println!("{}", matches("The Hobbit", "peace"));
}
```

```console runnable
$ cargo run
   Compiling searching v0.1.0 (/home/learner/lab/text/searching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/searching`
war and peace
WAR AND PEACE
true
true
false
```

- `title.to_lowercase()` makes "war and peace", a new `String`; `title` itself is unchanged.
- `query.to_lowercase()` makes a `String` too, and `contains` takes a `&str`, so `&` lends it, as in the String and &str lesson.
- Whatever case the person types, both sides are now in lower case, so the search matches.

Case is not only an English idea, and Rust follows Unicode's rules for every language:

```rust
fn main() {
    println!("{}", "Grüße aus Köln".to_uppercase());
    println!("{}", "ΟΔΥΣΣΕΥΣ".to_lowercase());

    let street = "straße";
    let loud = street.to_uppercase();
    println!("{street} has {} characters, {loud} has {}", street.chars().count(), loud.chars().count());
}
```

```console runnable
$ cargo run
   Compiling searching v0.1.0 (/home/learner/lab/text/searching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/searching`
GRÜSSE AUS KÖLN
οδυσσευς
straße has 6 characters, STRASSE has 7
```

- Unicode's rules write the German `ß` in upper case as two letters, `SS`, the way German writers usually do. Changing case can change how long text is.
- Greek has two small forms of sigma, `σ` inside a word and `ς` at its end, and `to_lowercase` picks the right one for each: the Greek name Odysseus ends in `ς`.

## Replacing

**`replace`** gives back a new `String` with every copy of one piece of text changed to another. **`replacen`** does the same for only the first few, as many as you say:

```rust
fn main() {
    let note = "My favourite colour is the colour of the sea.";

    let fixed = note.replace("colour", "color");
    println!("{fixed}");
    println!("{note}");
    println!("{}", note.replacen("colour", "color", 1));
    println!("{}", "2026-11-16".replace('-', "/"));
}
```

```console runnable
$ cargo run
   Compiling searching v0.1.0 (/home/learner/lab/text/searching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/searching`
My favourite color is the color of the sea.
My favourite colour is the colour of the sea.
My favourite color is the colour of the sea.
2026/11/16
```

- `fixed` has both "colour"s changed. "favourite" is untouched: `replace` changes only the text you name.
- `note` is printed unchanged on the second line. `replace` never changes the text it is called on; it makes a new `String`, which you have to keep.
- `replacen("colour", "color", 1)` changes only the first one.
- The pattern can be a `char`: every `-` in the date becomes a `/`.

## Where is it?

**`find`** tells you where a piece of text starts: its byte index, as in the Bytes and characters lesson. The text might not be there at all, so, like `parse`, `find` does not give back a plain number. It gives `Some` with the index when it finds the pattern, or `None` when it does not. A `match` handles both, the same way as `Ok` and `Err`; [[enums-and-options]] explains `Some` and `None` in full.

```rust
fn main() {
    let email = "ada@example.org";

    match email.find('@') {
        Some(at) => println!("user {}, domain {}", &email[..at], &email[at + 1..]),
        None => println!("{email} has no @"),
    }

    match "no-at-sign.org".find('@') {
        Some(at) => println!("found @ at byte {at}"),
        None => println!("no @ found"),
    }
}
```

```console runnable
$ cargo run
   Compiling searching v0.1.0 (/home/learner/lab/text/searching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/searching`
user ada, domain example.org
no @ found
```

- `email.find('@')` is `Some(3)`: the `@` is byte 3.
- A range with no start, `..at`, runs from the start of the text; a range with no end, `at + 1..`, runs to its end. So `&email[..at]` is "ada" and `&email[at + 1..]` is "example.org". The `+ 1` skips the `@` itself, which is one byte.
- These slices are safe: `find` returns a position where a character starts, and the `@` is one byte, so one byte after it is a boundary too.
- The second address has no `@`, so `find` gives `None`.

## Changing one character at a time

When no method does the change you want, walk the characters and build a new `String`, with the `push` from the Building text lesson. This one hides the digits of a PIN on a receipt:

```rust
fn hide_digits(text: &str) -> String {
    let mut hidden = String::new();
    for c in text.chars() {
        if c.is_ascii_digit() {
            hidden.push('*');
        } else {
            hidden.push(c);
        }
    }
    hidden
}

fn main() {
    println!("{}", hide_digits("PIN 4921, room 12B"));
}
```

```console runnable
$ cargo run
   Compiling searching v0.1.0 (/home/learner/lab/text/searching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/searching`
PIN ****, room **B
```

Changing the case of one `char` has a catch, the `ß` from before: its upper case is two characters, and a `char` holds one. So `c.to_uppercase()` does not give a `char`. It gives the characters of the answer one at a time, and `.to_string()` collects them into a `String`. For letters you know are plain English ones, **`to_ascii_uppercase`** gives a `char`, and leaves every other character as it was:

```rust
fn main() {
    let big = 'ß'.to_uppercase().to_string();
    println!("{big} has {} characters", big.chars().count());

    println!("{}", 'a'.to_ascii_uppercase());
    println!("{}", 'é'.to_ascii_uppercase());
}
```

```console runnable
$ cargo run
   Compiling searching v0.1.0 (/home/learner/lab/text/searching)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/searching`
SS has 2 characters
A
é
```

`'é'.to_ascii_uppercase()` is still `é`: it is not an ASCII letter, so the ASCII version leaves it alone. To capitalize any letter, use `to_uppercase().to_string()` and `push_str` the result.

## Check yourself

```rust
fn main() {
    let title = "The Lord of the Rings";
    println!("{} {}", title.contains("the"), title.starts_with("the"));
}
```

```quiz
id: predict-contains-case
question: What does this program print?
options:
  - text: "`true false`"
    correct: true
  - text: "`false false`"
    why: "\"of the Rings\" has \"the\" in small letters, so `contains` finds it."
  - text: "`true true`"
    why: "The title starts with \"The\", with a capital T, which is not \"the\"."
explain: "`contains` looks everywhere and finds the small \"the\" in the middle; `starts_with` looks only at the start, where it is \"The\"."
```

```rust
fn main() {
    let date = String::from("16.11.2026");
    let iso = date.replace('.', "-");
    println!("{date} {iso}");
}
```

```quiz
id: predict-replace
question: What does this program print?
options:
  - text: "`16.11.2026 16-11-2026`"
    correct: true
  - text: "`16-11-2026 16-11-2026`"
    why: "`replace` makes a new `String` and leaves `date` as it was."
  - text: "`16-11.2026 16-11.2026`"
    why: "`replace` changes every match; `replacen` is the one that stops after a count."
explain: "`iso` is the new text with every `.` changed; `date` keeps the original."
```

```rust
fn main() {
    let street = "straße";
    let loud = street.to_uppercase();
    println!("{} {}", street.chars().count(), loud.chars().count());
}
```

```quiz
id: predict-sharp-s
question: What does this program print?
options:
  - text: "`6 7`"
    correct: true
  - text: "`6 6`"
    why: "Unicode's case rules, which Rust follows, make `ß` two capital letters, `SS`."
  - text: "`7 7`"
    why: "`chars().count()` counts characters, and \"straße\" has 6. (It is 7 bytes.)"
explain: "\"STRASSE\" has one more character than \"straße\". Changing case can change the length."
```

```rust
fn main() {
    match "banana".find("an") {
        Some(at) => println!("found at {at}"),
        None => println!("not found"),
    }
}
```

```quiz
id: predict-find
question: What does this program print?
options:
  - text: "`found at 1`"
    correct: true
  - text: "`found at 2`"
    why: "Positions count from 0: `b` is 0 and the first `a` is 1."
  - text: "`found at 1` and then `found at 3`"
    why: "`find` gives only the first place the pattern starts."
explain: "\"an\" first starts at byte 1 of \"banana\"."
```

```quiz
id: replace-keeps
question: "A program has the line `note.replace(\"colour\", \"color\");` on its own, and then prints `note`. What does it print?"
options:
  - text: "The original text, with \"colour\" in it"
    correct: true
  - text: "The text with \"color\""
    why: "`replace` returns the changed text as a new `String`. Nothing keeps it, so it is thrown away."
explain: "Keep the answer, for example by shadowing: `let note = note.replace(\"colour\", \"color\");`. The compiler warns that the result must be used."
```

## Practice

The **Prepare the sandbox for this task** button makes `~/lab/text/catalog_search`, a library, and `~/lab/text/spelling`, a program, if they are not there yet.

```task
id: catalog-search
title: A search box that forgives
goal: |
  `matches_search` in `~/lab/text/catalog_search/src/lib.rs` decides whether a book's title matches what someone typed in the search box. It only finds a query typed in exactly the right case, with no spaces around it. Fix it so that:

  - case does not matter: `matches_search("War and Peace", "PEACE")` is `true`, and so is `matches_search("Les Misérables", "MISÉRABLES")`
  - the spaces around the query do not matter: `matches_search("War and Peace", "  peace ")` is `true`
  - a query with nothing in it but spaces matches no title: `matches_search("Dune", "   ")` and `matches_search("Dune", "")` are `false`
  - a query that is not in the title still gives `false`: `matches_search("Dune", "dunes")`

  The build must have no warnings.
hints:
  - "Trim the query first, and keep the trimmed one: `let query = query.trim();`."
  - "Return `false` early when `query.is_empty()`. Then lower both sides: `title.to_lowercase().contains(&query.to_lowercase())`."
folder: /home/learner/lab/text/catalog_search
setup: |
  @include shared/searching.sh
checks:
  - name: A query in the title's own case matches
    run: |
      sy-test /home/learner/lab/text/catalog_search <<'RS'
      use catalog_search::matches_search;
      #[test]
      fn exact() { assert!(matches_search("The Hobbit", "Hobbit")); assert!(!matches_search("Dune", "dunes")); }
      RS
    expect: ok
  - name: Case does not matter, in any language
    run: |
      sy-test /home/learner/lab/text/catalog_search <<'RS'
      use catalog_search::matches_search;
      #[test]
      fn any_case() { assert!(matches_search("The Hobbit", "hobbit")); assert!(matches_search("War and Peace", "PEACE")); assert!(matches_search("Les Misérables", "MISÉRABLES")); }
      RS
    expect: ok
  - name: Spaces around the query do not matter
    run: |
      sy-test /home/learner/lab/text/catalog_search <<'RS'
      use catalog_search::matches_search;
      #[test]
      fn spaces() { assert!(matches_search("War and Peace", "  peace ")); }
      RS
    expect: ok
  - name: An empty query matches nothing
    run: |
      sy-test /home/learner/lab/text/catalog_search <<'RS'
      use catalog_search::matches_search;
      #[test]
      fn empty() { assert!(!matches_search("Dune", "   ")); assert!(!matches_search("Dune", "")); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/catalog_search
    expect: no warnings
solution: |
  cd /home/learner/lab/text/catalog_search
  cat > src/lib.rs <<'RS'
  // Whether a title matches what someone typed in the search box: the query
  // is in the title, ignoring upper and lower case and the spaces around the
  // query. A query with nothing but spaces matches no title.
  pub fn matches_search(title: &str, query: &str) -> bool {
      let query = query.trim();
      if query.is_empty() {
          return false;
      }
      title.to_lowercase().contains(&query.to_lowercase())
  }
  RS
  cargo build
```

```task
id: fix-spelling
title: American spelling
goal: |
  `~/lab/text/spelling` should change three British spellings to American ones and print the result, but it prints the note unchanged, and the build has warnings. Fix it so that it prints exactly this line, with no warnings:

  ```text
  The color of the harbor at dusk is my favorite color.
  ```

  Keep the three `replace` calls.
hints:
  - "Read the warnings: what does `replace` do with the text it is called on?"
  - "Keep each answer by shadowing the name: `let note = note.replace(\"colour\", \"color\");`."
folder: /home/learner/lab/text/spelling
setup: |
  @include shared/searching.sh
checks:
  - name: The program prints the American spellings
    run: sy-run /home/learner/lab/text/spelling
    expect: The color of the harbor at dusk is my favorite color.
  - name: src/main.rs still has three replace calls
    run: grep -c 'replace(' /home/learner/lab/text/spelling/src/main.rs
    expect: "3"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/spelling
    expect: no warnings
solution: |
  cd /home/learner/lab/text/spelling
  cat > src/main.rs <<'RS'
  fn main() {
      let note = String::from("The colour of the harbour at dusk is my favourite colour.");

      let note = note.replace("colour", "color");
      let note = note.replace("harbour", "harbor");
      let note = note.replace("favourite", "favorite");

      println!("{note}");
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **Calling `replace` and not keeping the answer.** `replace` makes a new `String` and leaves the old text alone. The compiler warns:

  ```text
  warning: unused return value of `str::<impl str>::replace` that must be used
  3 |     note.replace("colour", "color");
    |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
    = note: this returns the replaced string as a new allocation, without modifying the original
  ```

  The same goes for `to_uppercase`, `to_lowercase` and `trim`.
- **Searching for a `String` without lending it.** `contains` takes a `&str` or a `char`, called a pattern, and a `String` is not one:

  ```text
  error[E0277]: the trait bound `String: Pattern` is not satisfied
     4 |     println!("{}", title.contains(query));
       |                          -------- ^^^^^ the trait `Pattern` is not implemented for `String`
  help: consider borrowing here
     4 |     println!("{}", title.contains(&query));
  ```

  `Pattern` is Rust's name for the kinds of things a search can look for, and "the trait is not implemented" means `String` is not one of them. The help is right: lend it with `&`.
- **Expecting `to_uppercase` on a `char` to give a `char`.** It can give more than one character:

  ```text
  error[E0308]: mismatched types
  3 |     let big: char = letter.to_uppercase();
    |              ----   ^^^^^^^^^^^^^^^^^^^^^ expected `char`, found `ToUppercase`
  help: try removing the method call
  ```

  This help is wrong for what you meant: removing the call would keep the small letter. Use `letter.to_uppercase().to_string()` for a `String`, or `letter.to_ascii_uppercase()` for a `char` when the letter is ASCII. Not every help is the fix.
- **Searching with the case the person typed.** `"War and Peace".contains("peace")` is `false`. Lower both sides first.
- **Treating what `find` gives as a character count.** It is a byte index. It is the right number for slicing, and the wrong one for "the 5th letter" in text with characters outside ASCII.
````

## Words from this lesson

- **pattern**: what a search looks for, such as a `&str` like `"and"` or a `char` like `' '`.
- **`contains`**, **`starts_with`**, **`ends_with`**: `true` when the pattern is anywhere in the text, at its start, or at its end.
- **`find`**: the byte index where a pattern first starts, as `Some(index)`, or `None` when it is not there.
- **`replace`**: a new `String` with every copy of one text changed to another; `replacen` changes only the first few.
- **`to_lowercase`** and **`to_uppercase`**: a new `String` with the case of every letter changed.
- **case-insensitive**: not caring whether letters are upper or lower case, done by lowering both sides.
- **`to_ascii_uppercase`**: the capital of an ASCII letter as a `char`, leaving any other character as it is.
