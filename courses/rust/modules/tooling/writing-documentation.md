---
id: writing-documentation
title: "Writing documentation"
summary: "`cargo doc` turns a crate's doc comments into a website, one page per public item. This lesson writes those comments for a small library: a summary line and the sections readers look for, `# Errors`, `# Panics` and `# Examples`, links to other items by their Rust path instead of by URL, rustdoc's own warnings and how to make them errors, crate docs and a README that are the same text, re-exports that put the public API at the crate root while the modules stay private, and the private items only you need to see."
minutes: 40
objectives:
  - "Write doc comments with a summary line and `# Errors`, `# Panics` and `# Examples` sections, and check them with Clippy's `missing_errors_doc` and `missing_panics_doc`"
  - "Link to items by path with intra-doc links, and pick the item with a disambiguator when a name is both a function and a module"
  - "Read rustdoc's lints, fix each kind of warning, and deny them with `RUSTDOCFLAGS` or the `[lints.rustdoc]` table"
  - "Shape a crate's documented API with `pub use` from private modules, and read the pages and redirects rustdoc writes for it"
  - "Document private items with `--document-private-items`, and make the README the crate's front page with `include_str!`"
sources:
  - title: "The rustdoc book: How to write documentation"
    url: https://doc.rust-lang.org/rustdoc/how-to-write-documentation.html
  - title: "The rustdoc book: Linking to items by name"
    url: https://doc.rust-lang.org/rustdoc/write-documentation/linking-to-items-by-name.html
  - title: "The rustdoc book: Lints"
    url: https://doc.rust-lang.org/rustdoc/lints.html
  - title: "The rustdoc book: Re-exports"
    url: https://doc.rust-lang.org/rustdoc/write-documentation/re-exports.html
  - title: "The rustdoc book: The #[doc] attribute"
    url: https://doc.rust-lang.org/rustdoc/write-documentation/the-doc-attribute.html
  - title: "The rustdoc book: What to include (and exclude)"
    url: https://doc.rust-lang.org/rustdoc/write-documentation/what-to-include.html
  - title: "The rustdoc book: Documentation tests"
    url: https://doc.rust-lang.org/rustdoc/write-documentation/documentation-tests.html
  - title: "The rustdoc book: Command-line arguments"
    url: https://doc.rust-lang.org/rustdoc/command-line-arguments.html
  - title: "Rust API Guidelines: Documentation"
    url: https://rust-lang.github.io/api-guidelines/documentation.html
  - title: "The Rust Programming Language: Making Useful Documentation Comments"
    url: https://doc.rust-lang.org/book/ch14-02-publishing-to-crates-io.html#making-useful-documentation-comments
  - title: "The Cargo Book: The [lints] section"
    url: https://doc.rust-lang.org/cargo/reference/manifest.html#the-lints-section
resources:
  - title: "docs.rs"
    url: https://docs.rs/
    kind: tool
    note: "Builds the documentation of every crate published on crates.io, for every version, with the same rustdoc you run here. Reading a few well-known crates' front pages is the fastest way to see what good crate docs look like."
  - title: "The std documentation"
    url: https://doc.rust-lang.org/std/
    kind: reference
    note: "The standard library's docs follow every convention in this lesson: summary lines, `# Panics` and `# Errors` sections, an example on almost every function, and links between items everywhere."
---

## Comments become pages

[[getting-started]] ran `cargo doc` and read the pages it made. [[common-concepts]] wrote the first `///` and `//!` comments, and [[testing]] ran the code in them. This lesson is about what to write in those comments.

For many users, a library's documentation is the library. They find a function with the search box, read its page and copy the example, and they never open the source. rustdoc builds those pages from the doc comments, so the work is in the comments. The rustdoc book's rule: "If an item is public then it should be documented."

The lesson builds one small library, `~/lab/geometry`: shapes with an area, and a function that reads a shape from a line of text such as `circle 2`.

rustdoc's pages are HTML, with a sidebar, a search box and buttons around the text. To read them in the terminal, `~/lab/doctext.py` prints only the documentation part of a page:

```console runnable
$ cat doctext.py
# doctext.py PAGE.html: the text of a rustdoc page, without the menus, links and buttons around it
import html.parser, re, sys

BLOCKS = {"h1", "h2", "h3", "h4", "p", "li", "pre", "dt", "dd"}
VOID = {"br", "hr", "img", "input", "link", "meta", "wbr"}
SKIP = {"rightside", "src", "anchor", "doc-anchor", "hideme"}

class Page(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.text, self.skip, self.pre = [], 0, 0

    def handle_starttag(self, tag, attrs):
        classes = set((dict(attrs).get("class") or "").split())
        if tag in VOID:
            return
        if self.skip or tag in ("script", "style", "button") or classes & SKIP:
            self.skip += 1
        elif tag in BLOCKS:
            self.text.append("\n" + {"h1": "# ", "h2": "## ", "h3": "### ", "h4": "#### ", "li": "- "}.get(tag, ""))
            self.pre += tag == "pre"
        elif "where" in classes:
            self.text.append(" ")
        elif tag == "code" and not self.pre:
            self.text.append("`")

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        if self.skip:
            self.skip -= 1
        elif tag in BLOCKS:
            self.pre -= tag == "pre"
            self.text.append("\n")
        elif tag == "code" and not self.pre:
            self.text.append("`")

    def handle_data(self, data):
        if not self.skip:
            self.text.append(data if self.pre else re.sub(r"\s+", " ", data))

page = open(sys.argv[1], encoding="utf-8").read()
main = page[page.index('<section id="main-content"'):page.index("</main>")]
p = Page()
p.feed(main)
for line in "".join(p.text).splitlines():
    if line.strip():
        print(line.rstrip())
```

- `page.index('<section id="main-content"')` up to `page.index("</main>")`: rustdoc puts an item's documentation in that one section. Everything before it is the sidebar and the search bar.
- `html.parser.HTMLParser`, from Python's standard library, reads the tags in order and calls `handle_starttag`, `handle_data` and `handle_endtag` for each.
- Headings come out as Markdown: `h1` as `# `, `h2` as `## `, and so on. A list item gets `- `. Inline `<code>` gets its backticks back, the way it was written in the comment. Text inside `<pre>`, a code block, keeps its lines and spaces.
- `SKIP` is the classes of the things around the text: `src` and `rightside` are the **Source** links, `anchor` and `doc-anchor` the `§` signs next to headings, and `hideme` the **Expand description** label of a block you can fold. Nothing inside them, or inside `script`, `style` or `button`, is printed.
- The output is for reading, not a copy of the page: links lose their targets, and colours and tables are gone. To see the real pages, serve `target/doc` with `python3 -m http.server`, as in [[getting-started]].

## The first pages

`cargo new --lib geometry` made the crate. It has one module so far, `shapes`, in its own file:

```console runnable
$ cat src/lib.rs
//! Shapes on a plane: their areas, and reading them from text.

pub mod shapes;
$ cat src/shapes.rs
//! Circles, rectangles, and the trait they share.

/// Something with an area.
pub trait Shape {
    /// The area, in square metres.
    fn area(&self) -> f64;
}

/// A circle, given by its radius.
///
/// The centre doesn't change the area, so a `Circle` doesn't store one.
pub struct Circle {
    /// The radius, in metres.
    pub radius: f64,
}

impl Shape for Circle {
    fn area(&self) -> f64 {
        std::f64::consts::PI * self.radius * self.radius
    }
}

/// A rectangle, given by its width and height.
pub struct Rect {
    width: f64,
    height: f64,
}

impl Rect {
    /// A rectangle `width` wide and `height` high, in metres.
    pub fn new(width: f64, height: f64) -> Rect {
        assert!(sides_valid(width, height), "a side can't be negative");
        Rect { width, height }
    }
}

impl Shape for Rect {
    fn area(&self) -> f64 {
        self.width * self.height
    }
}

/// Whether `width` and `height` can be a rectangle's sides.
fn sides_valid(width: f64, height: f64) -> bool {
    width >= 0.0 && height >= 0.0
}
$ cargo doc --no-deps
 Documenting geometry v0.1.0 (/home/learner/lab/geometry)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
$ ls target/doc/geometry target/doc/geometry/shapes
target/doc/geometry:
all.html
index.html
shapes
sidebar-items.js

target/doc/geometry/shapes:
index.html
sidebar-items.js
struct.Circle.html
struct.Rect.html
trait.Shape.html
$ python3 ~/lab/doctext.py target/doc/geometry/index.html
# Crate geometry
Shapes on a plane: their areas, and reading them from text.
## Modules
shapes
Circles, rectangles, and the trait they share.
$ python3 ~/lab/doctext.py target/doc/geometry/shapes/index.html
geometry
# Module shapes
Circles, rectangles, and the trait they share.
## Structs
Circle
A circle, given by its radius.
Rect
A rectangle, given by its width and height.
## Traits
Shape
Something with an area.
$ python3 ~/lab/doctext.py target/doc/geometry/shapes/struct.Circle.html | sed '/^## Auto Trait/q'
geometry::shapes
# Struct Circle
pub struct Circle {
    pub radius: f64,
}
A circle, given by its radius.
The centre doesn’t change the area, so a `Circle` doesn’t store one.
## Fields
`radius: f64`
The radius, in metres.
## Trait Implementations
### impl Shape for Circle
#### fn area(&self) -> f64
The area, in square metres.
## Auto Trait Implementations
```

- `//!` at the top of `lib.rs` documents the crate, and at the top of `shapes.rs` the module `shapes`. From the Book: "The style of doc comment //! adds documentation to the item that contains the comments rather than to the items following the comments." Every other comment here is `///`, for the item that follows it.
- `pub radius: f64` has its own `///`. Fields, enum variants and trait methods get one comment each, like any other item.
- `Rect`'s fields are private, so `Rect::new` is the only way to make one. It panics on a negative side, through `assert!`. `sides_valid` is private, and it has a doc comment anyway: private items can have docs, for the people who work on the crate.
- `cargo doc --no-deps` documents this crate and not its dependencies. `Generated …/index.html` is the crate's front page.
- `ls`: a folder per module, a page per item, named for its kind, `struct.Circle.html`, `trait.Shape.html`. `index.html` is the module's page. `all.html` lists every item in the crate, and `sidebar-items.js` is the sidebar's data. There's no page for `sides_valid`: rustdoc documents what a user of the crate can reach, and that's public items only.
- The crate's page: its `//!` text, then **Modules**, with `shapes` and the first line of its docs.
- The module's page lists the structs and the trait, each with the first line of its docs, and only that. "Everything before the first empty line will be reused to describe the component in searches and module overviews." For `Circle`, that's `A circle, given by its radius.` The paragraph after the empty line is on `Circle`'s own page only.
- `Circle`'s page: the module path `geometry::shapes`, the title, the definition as code, both paragraphs, **Fields** with the comment on `radius`, and **Trait Implementations** with `impl Shape for Circle`. `area` has no comment in the `impl`, so the page shows the trait's: `The area, in square metres.` `sed '/^## Auto Trait/q'` stops at the next list, which is the same on every struct's page.

The first line is the one most people read, in the module list and in the search results. The rustdoc book: "It is good practice to keep the summary to one line: concise writing is a goal of good documentation." For everything after it, the book recommends the same order for every item: a short sentence that says what it is, a longer explanation, at least one example to copy, and then anything more advanced.

The types don't need describing in words. The signature shows them, and rustdoc links each type in it to its page: "Because the type system does a good job of defining what types a function passes and returns, there is no benefit of explicitly writing it into the documentation".

## Errors, Panics and Examples

The crate gets a second module, `parse`, with an error type and a function that can fail. A user has two questions before calling it: when does it fail, and when does it panic?

```console runnable
$ cat src/parse.rs
//! Reading shapes from text.

use crate::shapes::{Circle, Rect, Shape};

/// Why a line isn't a shape.
#[derive(Debug, PartialEq)]
pub enum ParseError {
    /// The line is empty.
    Empty,
    /// The first word isn't a shape this crate knows.
    UnknownShape(String),
    /// A number is missing, or isn't a number.
    BadNumber,
}

/// Reads a shape from a line such as `circle 2` or `rect 3 4`.
pub fn parse(line: &str) -> Result<Box<dyn Shape>, ParseError> {
    let mut words = line.split_whitespace();
    let kind = words.next().ok_or(ParseError::Empty)?;
    let mut number = || {
        let word = words.next().ok_or(ParseError::BadNumber)?;
        word.parse::<f64>().map_err(|_| ParseError::BadNumber)
    };
    match kind {
        "circle" => Ok(Box::new(Circle { radius: number()? })),
        "rect" => Ok(Box::new(Rect::new(number()?, number()?))),
        other => Err(ParseError::UnknownShape(other.to_string())),
    }
}
$ cargo clippy -- -W clippy::missing_errors_doc -W clippy::missing_panics_doc
    Checking geometry v0.1.0 (/home/learner/lab/geometry)
warning: docs for function returning `Result` missing `# Errors` section
  --> src/parse.rs:17:1
   |
17 | pub fn parse(line: &str) -> Result<Box<dyn Shape>, ParseError> {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_errors_doc
   = note: requested on the command line with `-W clippy::missing-errors-doc`

warning: docs for function which may panic missing `# Panics` section
  --> src/shapes.rs:31:5
   |
31 |     pub fn new(width: f64, height: f64) -> Rect {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
note: first possible panic found here
  --> src/shapes.rs:32:9
   |
32 |         assert!(sides_valid(width, height), "a side can't be negative");
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_panics_doc
   = note: requested on the command line with `-W clippy::missing-panics-doc`

warning: `geometry` (lib) generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
$ sed -n '/^\/\/\/ Reads a shape/,/^pub fn/p' src/parse.rs
/// Reads a shape from a line such as `circle 2` or `rect 3 4`.
///
/// The first word is the kind of shape, and the numbers after it are its
/// sizes in metres: a circle's radius, or a rectangle's width and height.
///
/// # Errors
///
/// Returns [`ParseError::Empty`] for an empty line, [`ParseError::UnknownShape`]
/// when the first word isn't `circle` or `rect`, and [`ParseError::BadNumber`]
/// when a size is missing or isn't a number.
///
/// # Panics
///
/// Panics if a rectangle's width or height is negative, as [`Rect::new`] does.
///
/// # Examples
///
/// ```
/// use geometry::parse::parse;
///
/// let shape = parse("rect 3 4")?;
/// assert_eq!(shape.area(), 12.0);
/// # Ok::<(), geometry::parse::ParseError>(())
/// ```
pub fn parse(line: &str) -> Result<Box<dyn Shape>, ParseError> {
$ sed -n '/^impl Rect/,/^    pub fn/p' src/shapes.rs
impl Rect {
    /// A rectangle `width` wide and `height` high, in metres.
    ///
    /// # Panics
    ///
    /// Panics if `width` or `height` is negative.
    pub fn new(width: f64, height: f64) -> Rect {
$ cargo clippy -- -W clippy::missing_errors_doc -W clippy::missing_panics_doc
    Checking geometry v0.1.0 (/home/learner/lab/geometry)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ cargo test --doc
   Compiling geometry v0.1.0 (/home/learner/lab/geometry)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
   Doc-tests geometry

running 1 test
test src/parse.rs - parse::parse (line 33) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.12s; merged doctests compilation took 0.12s
$ cargo doc --no-deps 2>&1 | tail -n 1 && python3 ~/lab/doctext.py target/doc/geometry/parse/fn.parse.html
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
geometry::parse
# Function parse
pub fn parse(line: &str) -> Result<Box<dyn Shape>, ParseError>
Reads a shape from a line such as `circle 2` or `rect 3 4`.
The first word is the kind of shape, and the numbers after it are its sizes in metres: a circle’s radius, or a rectangle’s width and height.
## Errors
Returns `ParseError::Empty` for an empty line, `ParseError::UnknownShape` when the first word isn’t `circle` or `rect`, and `ParseError::BadNumber` when a size is missing or isn’t a number.
## Panics
Panics if a rectangle’s width or height is negative, as `Rect::new` does.
## Examples
use geometry::parse::parse;
let shape = parse("rect 3 4")?;
assert_eq!(shape.area(), 12.0);
```

- `ParseError` has a `///` on each variant, as `radius` had.
- `parse` returns `Result<Box<dyn Shape>, ParseError>`: a shape of either kind, behind a pointer ([[trait-objects-and-advanced-traits]]), or why the line isn't a shape. Its comment says what it reads, and nothing about how it fails.
- Clippy has a lint for each of those gaps. Both are in the `pedantic` group, off by default, and `-W` turns them on for this run, as in the Clippy lesson:
  - `missing_errors_doc`, on `parse`: ``docs for function returning `Result` missing `# Errors` section``.
  - `missing_panics_doc`, on `Rect::new`: ``docs for function which may panic missing `# Panics` section``, and `note: first possible panic found here` points at the `assert!`.
  - Clippy only sees the panics in the function's own body. `parse` panics too, through `Rect::new`, and no lint says so.
- The fix is Markdown headings in the comment: `# Errors`, `# Panics` and `# Examples`. The Book lists `Panics`, `Errors` and `Safety` as the sections crate authors commonly use, with this advice: "Most documentation comments don't need all of these sections, but this is a good checklist to remind you of the aspects of your code users will be interested in knowing about."
  - `# Errors` names each variant, and when it's returned, so the caller knows what to `match` on. ``[`ParseError::Empty`]`` is a link to the variant, the subject of the next section.
  - `# Panics` on `parse` says what Clippy couldn't see, and who really panics: ``as [`Rect::new`] does``.
  - `# Examples` holds a code block, which `cargo test` runs ([[testing]]). The rustdoc book's advice for it: "It is preferred that unwrap() not be used inside an example, and some of the error handling components be hidden if they make the example too difficult to follow."
- The example uses `?`, not `unwrap()`. The API Guidelines say why: "Like it or not, example code is often copied verbatim by users. Unwrapping an error should be a conscious decision that the user needs to make."
- `?` needs a function that returns a `Result`, and a doc test's code is put inside a `main`. The last line, `# Ok::<(), geometry::parse::ParseError>(())`, makes that `main` return a `Result`. The `# ` at the start hides the line on the page, and the doc test still compiles it. The `::<(), …>` names the error type, which nothing else in the example says: "As of version 1.34.0, one can also omit the fn main(), but you will have to disambiguate the error type".
- `Rect::new` gets its `# Panics` too: `` Panics if `width` or `height` is negative. ``
- Clippy runs again with both lints, and prints nothing but `Checking` and `Finished`.
- `cargo test --doc` runs the example: `test src/parse.rs - parse::parse (line 33) ... ok`. `parse("rect 3 4")` made a shape with an area of `12.0`.
- The page for `parse`: the signature, the summary, the paragraph, then a `## ` heading for each `# ` section. rustdoc moves the comment's headings down one level, under the page's own title. The example shows without its hidden `Ok` line.

The third section, `# Safety`, is the one [[unsafe-rust]] wrote for an `unsafe fn`: what the caller must make sure of. Its lint, `missing_safety_doc`, is on by default, so an `unsafe fn` without it gets ``unsafe function's docs are missing a `# Safety` section`` from every `cargo clippy`.

## Links by name

A link in a doc comment can point to an item by its Rust path, instead of by the URL of its page. The crate's front page gets a paragraph with five of them:

```console runnable
$ cat src/lib.rs
//! Shapes on a plane: their areas, and reading them from text.
//!
//! Every shape implements [`Shape`], and its [`area`](Shape::area) is in square
//! metres. [`parse`] reads one from a line of text, such as `circle 2`, or fails
//! with a [`ParseError`]. A [`Circle`]'s area uses [π](std::f64::consts::PI).
//!
//! [`Circle`]: crate::shapes::Circle

pub mod parse;
pub mod shapes;

pub use parse::{ParseError, parse};
pub use shapes::Shape;
$ cargo doc --no-deps
 Documenting geometry v0.1.0 (/home/learner/lab/geometry)
warning: `parse` is both a function and a module
 --> src/lib.rs:4:15
  |
4 | //! metres. [`parse`] reads one from a line of text, such as `circle 2`, or fails
  |               ^^^^^ ambiguous link
  |
  = note: `#[warn(rustdoc::broken_intra_doc_links)]` on by default
help: to link to the function, add parentheses
  |
4 | //! metres. [`parse()`] reads one from a line of text, such as `circle 2`, or fails
  |                    ++
help: to link to the module, prefix with `mod@`
  |
4 | //! metres. [`mod@parse`] reads one from a line of text, such as `circle 2`, or fails
  |               ++++

warning: `geometry` (lib doc) generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
$ grep -n 'parse()' src/lib.rs
4://! metres. [`parse()`] reads one from a line of text, such as `circle 2`, or fails
$ cargo doc --no-deps 2>&1 | grep -c warning; python3 ~/lab/doctext.py target/doc/geometry/index.html
0
# Crate geometry
Shapes on a plane: their areas, and reading them from text.
Every shape implements `Shape`, and its `area` is in square metres. `parse()` reads one from a line of text, such as `circle 2`, or fails with a `ParseError`. A `Circle`’s area uses π.
## Re-exports
`pub use parse::ParseError;`
`pub use parse::parse;`
`pub use shapes::Shape;`
## Modules
parse
Reading shapes from text.
shapes
Circles, rectangles, and the trait they share.
$ grep -o -E 'href="[^"]*"' target/doc/geometry/index.html | grep -E 'area|parse|Circle|ParseError|PI'
href="shapes/trait.Shape.html#tymethod.area"
href="parse/fn.parse.html"
href="parse/enum.ParseError.html"
href="shapes/struct.Circle.html"
href="https://doc.rust-lang.org/1.99.0/core/f64/consts/constant.PI.html"
href="parse/enum.ParseError.html"
href="parse/fn.parse.html"
href="parse/index.html"
```

- ``[`Shape`]`` is an **intra-doc link**. The rustdoc book: "Rustdoc is capable of directly linking to other rustdoc pages using the path of the item as a link." The name is resolved like a path in code, in the scope of `lib.rs`. `pub use shapes::Shape;` puts `Shape` in that scope. The backticks make the text code, and the link works with them or without.
- ``[`area`](Shape::area)`` is Markdown's `[text](target)`, with a path as the target: the text says `area`, and the link goes to the method on `Shape`'s page.
- ``[`Circle`]`` has its target at the end of the comment, ``[`Circle`]: crate::shapes::Circle``, a Markdown reference definition, for a path too long for the sentence. `Circle` isn't imported into `lib.rs`, so the path starts from `crate`.
- `[π](std::f64::consts::PI)` links to the standard library's page.
- `pub use parse::{ParseError, parse};` brings the function `parse` into the crate root, which already has the module `parse`. Rust allows both: "Paths in Rust have three namespaces: type, value, and macro." A module is in the type namespace, and a function in the value namespace.
- rustdoc can't pick, and says so: `` `parse` is both a function and a module ``. Each `help:` is a way to say which: `parse()` for the function, `mod@parse` for the module. The prefix is a **disambiguator**, and there's one for each kind of item, `struct@`, `enum@`, `trait@`, `fn@`, `mod@`, `macro@` and more. "You can also disambiguate for functions by adding () after the function name, or for macros by adding ! after the macro name."
- The note says which lint this is: `` `#[warn(rustdoc::broken_intra_doc_links)]` on by default ``.
- With `parse()` there are no warnings, `grep -c warning` counts `0`. A `fn@` prefix is left out of the page, while the parentheses show: the text reads `parse()`.
- **Re-exports** lists the three `pub use` lines. The modules are public, so rustdoc shows the re-exports as lines that link to the items' pages in their modules. The section on re-exports below changes that.
- The `href`s are relative paths to the items' pages, worked out by rustdoc:
  - `shapes/trait.Shape.html#tymethod.area` is the `area` entry on the trait's page. `tymethod` marks a required method, one each `impl` has to write.
  - `parse/fn.parse.html` is the function, not the module.
  - `PI` goes to doc.rust-lang.org, to the docs of the Rust version that built the page, `1.99.0`. The page is `core`'s, because `std`'s `PI` is a re-export of `core`'s.
  - The last three are the **Re-exports** and **Modules** lists.

A URL breaks without a sound when a page moves. A path is checked every time the docs are built, as the next section shows.

## rustdoc's warnings

`shapes.rs` gets one more function, `square`, with a comment that gets five things wrong:

```console runnable
$ tail -n 6 src/shapes.rs
/// A square: a [`Rectangle`] with equal sides, see [`sides_valid`] and [Rect](Rect).
///
/// Many squares make a Vec<Rect>. More at https://en.wikipedia.org/wiki/Square.
pub fn square(side: f64) -> Rect {
    Rect::new(side, side)
}
$ cargo doc --no-deps
 Documenting geometry v0.1.0 (/home/learner/lab/geometry)
warning: unresolved link to `Rectangle`
  --> src/shapes.rs:52:19
   |
52 | /// A square: a [`Rectangle`] with equal sides, see [`sides_valid`] and [Rect](Rect).
   |                   ^^^^^^^^^ no item named `Rectangle` in scope
   |
   = help: to escape `[` and `]` characters, add '\' before them like `\[` or `\]`
   = note: `#[warn(rustdoc::broken_intra_doc_links)]` on by default

warning: public documentation for `square` links to private item `sides_valid`
  --> src/shapes.rs:52:55
   |
52 | /// A square: a [`Rectangle`] with equal sides, see [`sides_valid`] and [Rect](Rect).
   |                                                       ^^^^^^^^^^^ this item is private
   |
   = note: this link will resolve properly if you pass `--document-private-items`
   = note: `#[warn(rustdoc::private_intra_doc_links)]` on by default

warning: this URL is not a hyperlink
  --> src/shapes.rs:54:44
   |
54 | /// Many squares make a Vec<Rect>. More at https://en.wikipedia.org/wiki/Square.
   |                                            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: bare URLs are not automatically turned into clickable links
   = note: `#[warn(rustdoc::bare_urls)]` on by default
help: use an automatic link instead
   |
54 | /// Many squares make a Vec<Rect>. More at <https://en.wikipedia.org/wiki/Square>.
   |                                            +                                    +

warning: redundant explicit link target
  --> src/shapes.rs:52:80
   |
52 | /// A square: a [`Rectangle`] with equal sides, see [`sides_valid`] and [Rect](Rect).
   |                                                                          ----  ^^^^ explicit target is redundant
   |                                                                          |
   |                                                                          because label contains path that resolves to same destination
   |
   = note: when a link's destination is not specified,
           the label is used to resolve intra-doc links
   = note: `#[warn(rustdoc::redundant_explicit_links)]` on by default
help: remove explicit link target
   |
52 - /// A square: a [`Rectangle`] with equal sides, see [`sides_valid`] and [Rect](Rect).
52 + /// A square: a [`Rectangle`] with equal sides, see [`sides_valid`] and [Rect].
   |

warning: unclosed HTML tag `Rect`
  --> src/shapes.rs:54:28
   |
54 | /// Many squares make a Vec<Rect>. More at https://en.wikipedia.org/wiki/Square.
   |                            ^^^^^^
   |
   = note: `#[warn(rustdoc::invalid_html_tags)]` on by default
help: try marking as source code
   |
54 | /// Many squares make a `Vec<Rect>`. More at https://en.wikipedia.org/wiki/Square.
   |                         +         +

warning: `geometry` (lib doc) generated 5 warnings (run `cargo fix --lib -p geometry` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
$ RUSTDOCFLAGS='-D warnings' cargo doc --no-deps 2>&1 | grep -E '^(warning|error)'
error: unresolved link to `Rectangle`
error: public documentation for `square` links to private item `sides_valid`
error: this URL is not a hyperlink
error: redundant explicit link target
error: unclosed HTML tag `Rect`
error: could not document `geometry`
$ sed -n '/^\/\/\/ A square/,$p' src/shapes.rs
/// A square: a [`Rect`] with equal sides.
///
/// # Panics
///
/// Panics if `side` is negative.
///
/// Many squares make a `Vec<Rect>`. More at <https://en.wikipedia.org/wiki/Square>.
pub fn square(side: f64) -> Rect {
    Rect::new(side, side)
}
$ RUSTDOCFLAGS='-D warnings' cargo doc --no-deps
 Documenting geometry v0.1.0 (/home/learner/lab/geometry)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
```

- `` unresolved link to `Rectangle` ``: no item has that name, the struct is `Rect`. The `help:` is for brackets that aren't meant as a link: write `\[` and `\]`.
- `` public documentation for `square` links to private item `sides_valid` ``: `square`'s page is public, and `sides_valid` has no page to link to. ``note: this link will resolve properly if you pass `--document-private-items` ``, a flag for later in this lesson.
- `this URL is not a hyperlink`: Markdown doesn't make a link of a bare URL. The `help:` puts it in `<…>`, which does.
- `redundant explicit link target`: `[Rect](Rect)` says `Rect` twice, and `[Rect]` alone resolves to the same item. "This usually means the explicit links are removable."
- `` unclosed HTML tag `Rect` ``: Markdown lets HTML through, so `Vec<Rect>` is the text `Vec` and an opening tag `<Rect>`, which a browser doesn't show. The `help:` puts it in backticks, as code, shown as written.
- Each warning names its lint, all five `on by default` at the warn level: `broken_intra_doc_links`, `private_intra_doc_links`, `bare_urls`, `redundant_explicit_links` and `invalid_html_tags`, each with `rustdoc::` in front. "Note that, except for missing_docs, these lints are only available when running rustdoc, not rustc." `cargo build` and `cargo clippy` don't show them. Only `cargo doc` does.
- ``run `cargo fix --lib -p geometry` to apply 1 suggestion`` doesn't help here. `cargo fix` runs the compiler, not rustdoc, and leaves the comment as it was. Each `help:` is a fix to make by hand.
- `RUSTDOCFLAGS='-D warnings'` is to `rustdoc` what `RUSTFLAGS` is to `rustc`, from the previous lesson. `-D warnings` makes the five warnings errors, and ``error: could not document `geometry` `` means no docs were built. This is the line for CI, so that a pull request that breaks a link fails. `CARGO_BUILD_WARNINGS=deny`, from the Clippy lesson, works for `cargo doc` too.
- The fixed comment: ``[`Rect`]``, no link to the private function, `` `Vec<Rect>` `` as code, and the URL in `<…>`. It also has a `# Panics`, because `square` calls `Rect::new`. With `-D warnings`, it builds.

The rustdoc book's lints chapter lists four lints that are off until you turn them on: `missing_crate_level_docs` (no `//!` docs on the crate), `private_doc_tests` (a doc test on a private item, which runs but nobody reads), `unescaped_backticks` (an odd number of backticks, usually broken code), and `missing_doc_code_examples`, which is nightly-only.

## Lints in Cargo.toml

Flags in `RUSTDOCFLAGS` have to be typed each time. The `[lints]` table from the Clippy lesson has a section for rustdoc's lints, next to the compiler's:

```console runnable
$ tail -n 7 Cargo.toml

[lints.rust]
missing_docs = "warn"

[lints.rustdoc]
broken_intra_doc_links = "deny"
private_intra_doc_links = "deny"
$ cargo doc --no-deps -v 2>&1 | grep -o -E -- '--(warn|deny)=[a-z_:]+'
--deny=rustdoc::private_intra_doc_links
--warn=missing_docs
--deny=rustdoc::broken_intra_doc_links
$ cargo doc --no-deps 2>&1 | grep -E '^(warning|error)|-->'
warning: missing documentation for a struct field
  --> src/shapes.rs:13:5
warning: `geometry` (lib doc) generated 1 warning
$ cargo build 2>&1 | grep -E '^(warning|error)|-->'
warning: missing documentation for a struct field
  --> src/shapes.rs:13:5
warning: `geometry` (lib) generated 1 warning
```

- `[lints.rust]`, `missing_docs = "warn"`: the compiler's lint from [[common-concepts]], off by default, here from `Cargo.toml` instead of an attribute.
- `[lints.rustdoc]` sets the two link lints to `deny`. A broken link is now an error for everyone who builds the docs, without a flag.
- `cargo doc -v` prints the commands Cargo runs. The `grep -o` picks out the lint flags it passes to `rustdoc`: `--deny=rustdoc::private_intra_doc_links`, `--warn=missing_docs` and `--deny=rustdoc::broken_intra_doc_links`. The table is turned into the same flags you'd type.
- `radius` loses its doc comment: `missing documentation for a struct field` at `src/shapes.rs:13:5`, from `cargo doc`, and from `cargo build` too. `missing_docs` is the one lint both tools have. The comment then goes back.

## Re-exports shape the API

The crate's pages follow its modules. A user of `geometry` sees `geometry::shapes::Circle` and `geometry::parse::parse`, two modules to learn before they can draw a circle. With `pub use`, the public names can be laid out differently from the files:

```console runnable
$ python3 ~/lab/doctext.py target/doc/geometry/index.html | sed -n '/^## Re-exports/,$p'
## Re-exports
`pub use parse::ParseError;`
`pub use parse::parse;`
`pub use shapes::Shape;`
## Modules
parse
Reading shapes from text.
shapes
Circles, rectangles, and the trait they share.
$ cat src/lib.rs
//! Shapes on a plane: their areas, and reading them from text.
//!
//! Every shape implements [`Shape`], and its [`area`](Shape::area) is in square
//! metres. [`parse()`] reads one from a line of text, such as `circle 2`, or fails
//! with a [`ParseError`]. A [`Circle`]'s area uses [π](std::f64::consts::PI).

mod parse;
mod shapes;

pub use parse::{ParseError, parse};
pub use shapes::{Circle, Rect, Shape, square};
$ grep -n 'geometry::' src/parse.rs
34:/// use geometry::parse;
38:/// # Ok::<(), geometry::ParseError>(())
$ cargo clean --doc && cargo doc --no-deps 2>&1 | grep -E '^(warning|error)|Generated'
     Removed 80 files, 1.9MiB total
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
$ ls target/doc/geometry target/doc/geometry/shapes
target/doc/geometry:
all.html
enum.ParseError.html
fn.parse.html
fn.square.html
index.html
parse
shapes
sidebar-items.js
struct.Circle.html
struct.Rect.html
trait.Shape.html

target/doc/geometry/shapes:
fn.square.html
struct.Circle.html
struct.Rect.html
trait.Shape.html
$ head -n 4 target/doc/geometry/shapes/struct.Circle.html
<!DOCTYPE html>
<html lang="en">
<head>
    <meta http-equiv="refresh" content="0;URL=../../geometry/struct.Circle.html">
$ python3 ~/lab/doctext.py target/doc/geometry/index.html
# Crate geometry
Shapes on a plane: their areas, and reading them from text.
Every shape implements `Shape`, and its `area` is in square metres. `parse()` reads one from a line of text, such as `circle 2`, or fails with a `ParseError`. A `Circle`’s area uses π.
## Structs
Circle
A circle, given by its radius.
Rect
A rectangle, given by its width and height.
## Enums
ParseError
Why a line isn’t a shape.
## Traits
Shape
Something with an area.
## Functions
parse
Reads a shape from a line such as `circle 2` or `rect 3 4`.
square
A square: a `Rect` with equal sides.
$ cargo test --doc 2>&1 | grep -E '^test |test result'
test src/parse.rs - parse::parse (line 33) ... ok
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- Before: the front page has **Re-exports**, three `pub use` lines, and **Modules**. `parse` can be reached two ways, `geometry::parse` and `geometry::parse::parse`, and the docs show both.
- After: `mod parse;` and `mod shapes;`, without `pub`. The modules are private, and `pub use` makes their public items public at the root. From the Book: "Re-exporting takes a public item in one location and makes it public in another location, as if it were defined in the other location instead." `square` and `Rect` are re-exported too, since nothing else would reach them now.
- The example in `parse`'s comment changes with the API: a doc test is compiled as a user's code, outside the crate, and `geometry::parse::parse` is no longer a path a user can write. It's now `use geometry::parse;`, and `# Ok::<(), geometry::ParseError>(())`.
- `cargo clean --doc` deletes `target/doc`, `Removed 80 files`, so the `ls` after the build shows only what this build wrote.
- `ls`: every item has its page at the crate root, `struct.Circle.html`, `fn.parse.html`. The rustdoc book's first inlining rule: "If a public item comes from a private module, it will be inlined". Inlined means documented in full where it's re-exported, as if it were written there.
- The `shapes` folder still exists, with no `index.html`: each file in it is a redirect. `head -n 4` shows one, a `<meta http-equiv="refresh">` to `../../geometry/struct.Circle.html`. A link to the old path still lands on the right page.
- The front page lists **Structs**, **Enums**, **Traits** and **Functions**, each with its summary line. It's the whole API on one page, with the names a user writes: `geometry::Circle`, `geometry::parse`.
- The doc test passes with the new paths.

Links in the docs keep working: "Links are resolved in the scope of the module where the item is defined, even when the item is re-exported." `parse`'s ``[`Rect::new`]`` is resolved in `parse.rs`, which imports `Rect`.

Three attributes change the rules for one item. `#[doc(inline)]` on a `pub use` inlines an item from a public module too, and `#[doc(no_inline)]` keeps a re-export as a `pub use` line. `#[doc(hidden)]` leaves an item out: "Any item annotated with #[doc(hidden)] will not appear in the documentation, unless the --document-hidden-items flag is used." It's for things that must be public for a technical reason, such as items that a crate's own macros use, but that users shouldn't call. A fourth, `#[doc(alias = "…")]`, adds a name to the search box: "This attribute adds an alias in the search index."

## Private items

The public pages are for the crate's users. The people who work on the crate want the private items too:

```console runnable
$ cargo doc --no-deps --document-private-items 2>&1 | tail -n 1 && ls target/doc/geometry/shapes
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
fn.sides_valid.html
fn.square.html
index.html
sidebar-items.js
struct.Circle.html
struct.Rect.html
trait.Shape.html
$ python3 ~/lab/doctext.py target/doc/geometry/shapes/fn.sides_valid.html
geometry::shapes
# Function sides_valid
fn sides_valid(width: f64, height: f64) -> bool
Whether `width` and `height` can be a rectangle’s sides.
$ cargo clean --doc && cargo doc --no-deps 2>&1 | tail -n 1
     Removed 85 files, 2.0MiB total
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
```

- `--document-private-items` documents everything: "--document-private-items includes all non-public items in the generated documentation except for #[doc(hidden)] items." `shapes` is a module with a real `index.html` again, and `sides_valid` has a page.
- The page has the signature without `pub`, and the comment from the start of the lesson. In this build, the link from `square` that was an error, ``[`sides_valid`]``, would have a page to go to. "Private items will be shown with a 🔒 icon."
- `cargo clean --doc` and `cargo doc` again, so `target/doc` has the public pages for the next section.

## The README is the front page

A crate's README and its front page say the same things: what the crate is for, and an example. Written twice, they drift apart. `include_str!` makes them one file:

```console runnable
$ cat README.md
# geometry

Shapes on a plane: their areas, and reading them from text.

Every shape implements [`Shape`], and its [`area`](Shape::area) is in square
metres. [`parse()`] reads one from a line of text, such as `circle 2`, or fails
with a [`ParseError`]. A [`Circle`]'s area uses [π](std::f64::consts::PI).
$ cat src/lib.rs
#![doc = include_str!("../README.md")]

mod parse;
mod shapes;

pub use parse::{ParseError, parse};
pub use shapes::{Circle, Rect, Shape, square};
$ cargo doc --no-deps 2>&1 | grep -E '^(warning|error)|Generated' && python3 ~/lab/doctext.py target/doc/geometry/index.html | sed '/^## Structs/q'
   Generated /home/learner/lab/geometry/target/doc/geometry/index.html
# Crate geometry
## geometry
Shapes on a plane: their areas, and reading them from text.
Every shape implements `Shape`, and its `area` is in square metres. `parse()` reads one from a line of text, such as `circle 2`, or fails with a `ParseError`. A `Circle`’s area uses π.
## Structs
```

- The README has a `# geometry` heading, then the crate's paragraphs, moved out of `lib.rs`.
- `#![doc = include_str!("../README.md")]` replaces the `//!` lines. A doc comment is an attribute: "/// is syntax sugar for #[doc] (as is //! for #![doc])". `include_str!` reads the file at compile time, from a path relative to `lib.rs`.
- The front page: `# Crate geometry`, then the README's heading as `## geometry`, one level down like the sections in `parse`'s comment, then its paragraphs, with their links.
- The README is now rustdoc's Markdown. The intra-doc links work on the docs, but on GitHub or crates.io, ``[`Shape`]`` shows as text in brackets. A README that will be read there too can link to the crate's docs on docs.rs with URLs instead.
- [[testing]] showed the other half: a README included this way has its code blocks run by `cargo test --doc`.

The rustdoc book's advice on a crate's front page: "After introducing the crate, it is important that the front-page gives an example of how to use the crate in a real world setting." `geometry`'s front page doesn't have one yet, and the first task below is to give a crate the docs it's missing.

## Check yourself

```quiz
id: summary-line
question: "A struct's doc comment is a one-line sentence, an empty line, and a paragraph of details. What does the module's page show next to the struct's name?"
options:
  - text: "The one-line sentence only"
    correct: true
  - text: "The whole comment, folded"
    why: "Module pages and search results show the summary, and nothing more. The paragraph is on the struct's own page."
  - text: "The first 100 characters of the comment"
    why: "rustdoc doesn't count characters. It cuts at the first empty line, so a summary written over three lines with no empty line between them shows whole."
explain: "\"Everything before the first empty line will be reused to describe the component in searches and module overviews.\" That's why the first line is worth the most care."
```

```quiz
id: ambiguous
question: "`lib.rs` has `pub mod parse;` and `pub use parse::parse;`, and the crate's docs say ``[`parse`]``. What does `cargo doc` do?"
options:
  - text: "It warns that `parse` is both a function and a module, and suggests `parse()` or `mod@parse`"
    correct: true
  - text: "It links to the function, since `pub use` came last"
    why: "Order doesn't decide. The module and the function are in different namespaces, and rustdoc can't know which one you meant."
  - text: "It links to the module, since a link to a function needs `()`"
    why: "A plain name links to a function when it's the only thing with that name. `()` is one way to pick the function when it isn't."
explain: "The warning is `rustdoc::broken_intra_doc_links`, on by default. A disambiguator such as `fn@` or `mod@` is left out of the page's text; `()` stays."
```

```quiz
id: clippy-blind
question: "A doc comment links to ``[`Rectangle`]``, and no item has that name. `cargo build` and `cargo clippy` both finish with no warnings. Why?"
options:
  - text: "Links are checked by rustdoc's lints, and only `cargo doc` runs rustdoc"
    correct: true
  - text: "Broken links are allowed by default"
    why: "`broken_intra_doc_links` warns by default. You just need the tool that has it."
  - text: "Doc comments aren't compiled, so nothing can check them"
    why: "rustdoc resolves every link in them, as a path, and `cargo test --doc` compiles their examples."
explain: "\"Note that, except for missing_docs, these lints are only available when running rustdoc, not rustc.\" A CI job that wants unbroken links runs `cargo doc` with `RUSTDOCFLAGS='-D warnings'`."
```

```quiz
id: hidden-ok
question: "An example in a doc comment uses `?`, and ends with the hidden line `# Ok::<(), geometry::ParseError>(())`. What is the `::<(), geometry::ParseError>` for?"
options:
  - text: "The test's `main` returns this `Result`, and nothing else in the example says what its error type is"
    correct: true
  - text: "It makes the error type show on the page"
    why: "The line starts with `# `, so it doesn't show on the page at all. It's there for the compiler."
  - text: "Nothing: `Ok(())` would work just as well"
    why: "Without it, the compiler has no way to infer the error type of `Ok(())`, and the doc test fails to compile."
explain: "\"As of version 1.34.0, one can also omit the fn main(), but you will have to disambiguate the error type\". The example reads like the user's code, `?` and all, and still runs as a test."
```

```quiz
id: inlined
question: "`lib.rs` has `mod shapes;` and `pub use shapes::Circle;`. Where is `Circle`'s documentation page?"
options:
  - text: "`target/doc/geometry/struct.Circle.html`, and `shapes/struct.Circle.html` redirects to it"
    correct: true
  - text: "`target/doc/geometry/shapes/struct.Circle.html`, with a `pub use` line on the front page"
    why: "That's what rustdoc does when the module is public. From a private module, the item is inlined at the re-export."
  - text: "There's no page: `shapes` is private"
    why: "The struct is public and reachable through the re-export, so it's documented, at the path a user writes."
explain: "\"If a public item comes from a private module, it will be inlined\". `#[doc(no_inline)]` on the `pub use` would keep it as a re-export line instead."
```

```quiz
id: private-link
question: "The public function `square` links to the private function ``[`sides_valid`]`` in its docs. What happens with a plain `cargo doc`?"
options:
  - text: "A `private_intra_doc_links` warning: `sides_valid` has no page to link to"
    correct: true
  - text: "The link works, since both functions are in the same module"
    why: "Being in the same module lets the path resolve, but rustdoc doesn't build pages for private items, so there's nothing to link to."
  - text: "An error: links to private items are denied by default"
    why: "It warns by default. It's an error with `-D warnings`, or with `private_intra_doc_links = \"deny\"` in `[lints.rustdoc]`."
explain: "With `--document-private-items`, `sides_valid` gets a page and the link works; the docs for users still shouldn't link to it."
```

## Practice

```task
id: pantry
title: Docs without a warning
goal: |
  `~/lab/pantry` is a small library that keeps track of a pantry's shelves and writes a shopping list. The code works, but `cargo doc` prints six warnings, and the team's CI is about to build the docs with `RUSTDOCFLAGS='-D warnings'`.

  Fix the doc comments so that the docs build with warnings denied:

  - Fix each warning in the comment. Don't allow or expect any lint, in the code or in `Cargo.toml`.
  - Every link goes where it was meant to. `Pantry`'s docs link to the function `report`, not the module. The shopping list's docs link to the struct that's really on the shelves. The crate's docs link to the Wikipedia page.
  - The text stays on the page: `restock`'s docs still show the words `Vec<Item>`.
  - `shortfall` stays private, with no page in the docs.
  - The code works as it does now.
hints:
  - "Run `cargo doc --no-deps` and read each warning's `help:` lines. Each warning names its lint, and the lesson has a fix for each one."
  - "A function and a module with the same name need a disambiguator: `()` after the name, or `fn@` before it."
  - "A link to a private item has nowhere to go. Name the function in backticks, without the brackets."
folder: /home/learner/lab/pantry
setup: |
  if [ ! -e /home/learner/lab/pantry/Cargo.toml ]; then
    mkdir -p /home/learner/lab/pantry/src
    cd /home/learner/lab/pantry
    printf '[package]\nname = "pantry"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! A pantry: what's on the shelves, and what to buy next.
  //!
  //! More about pantries at https://en.wikipedia.org/wiki/Pantry.

  pub mod report;

  /// One kind of thing on a shelf, and how many are left.
  #[derive(Debug, Clone, PartialEq)]
  pub struct Item {
      /// What it is, such as `rice`.
      pub name: String,
      /// How many are left.
      pub count: u32,
  }

  /// Everything on the shelves. [`report`] lists what's running low.
  #[derive(Debug, Default)]
  pub struct Pantry {
      items: Vec<Item>,
  }

  impl Pantry {
      /// An empty pantry.
      pub fn new() -> Pantry {
          Pantry::default()
      }

      /// Puts `count` more of `name` on the shelf. The shelf is a Vec<Item>, and a
      /// name it doesn't have yet goes at the end.
      pub fn restock(&mut self, name: &str, count: u32) {
          match self.items.iter_mut().find(|item| item.name == name) {
              Some(item) => item.count += count,
              None => self.items.push(Item { name: name.to_string(), count }),
          }
      }

      /// The items, in the order they were first stocked.
      pub fn items(&self) -> &[Item] {
          &self.items
      }
  }

  /// The shopping list: each [`Article`] in `pantry` with fewer than `low` left.
  ///
  /// How many to buy is worked out by [`shortfall`]. The [Pantry](Pantry) isn't changed.
  pub fn report(pantry: &Pantry, low: u32) -> Vec<report::Line> {
      pantry
          .items()
          .iter()
          .filter(|item| item.count < low)
          .map(|item| report::Line { name: item.name.clone(), missing: shortfall(item, low) })
          .collect()
  }

  /// How many of `item` it takes to get back to `low`.
  fn shortfall(item: &Item, low: u32) -> u32 {
      low.saturating_sub(item.count)
  }
  RS
    cat > src/report.rs <<'RS'
  //! The lines of a shopping list.

  /// One line of the shopping list: what to buy, and how many.
  #[derive(Debug, Clone, PartialEq)]
  pub struct Line {
      /// What to buy.
      pub name: String,
      /// How many to buy.
      pub missing: u32,
  }
  RS
  fi
checks:
  - name: The code works as before
    run: |
      sy-test /home/learner/lab/pantry <<'RS'
      use pantry::{Item, Pantry, report};

      #[test]
      fn shopping_list() {
          let mut p = Pantry::new();
          p.restock("rice", 2);
          p.restock("tea", 5);
          p.restock("rice", 1);
          assert_eq!(p.items()[0], Item { name: "rice".to_string(), count: 3 });
          let lines = report(&p, 4);
          assert_eq!(lines.len(), 1);
          assert_eq!(lines[0].name, "rice");
          assert_eq!(lines[0].missing, 1);
      }
      RS
    expect: ok
    timeout: 180
  - name: The docs build with warnings denied
    run: |
      rm -rf /var/tmp/pantry-probe && mkdir -p /var/tmp/pantry-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/pantry/ /var/tmp/pantry-probe/
      cd /var/tmp/pantry-probe
      if out=$(RUSTDOCFLAGS='-D warnings' cargo doc --offline --no-deps 2>&1); then echo clean
      else echo "$out" | grep -m 3 -E '^(warning|error)'; fi
    expect: clean
    timeout: 180
  - name: No lint is allowed or expected
    run: |
      cd /home/learner/lab/pantry
      s=$(grep -r -h -o -E '(allow|expect)\s*\(\s*(rustdoc|warnings)' src | wc -l)
      c=$(grep -c -E '"(allow|expect)"' Cargo.toml)
      echo "in src: $s; in Cargo.toml: $c"
    expect: "in src: 0; in Cargo.toml: 0"
    timeout: 60
  - name: The links go where they were meant to, and the text is all there
    run: |
      rm -rf /var/tmp/pantry-probe && mkdir -p /var/tmp/pantry-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/pantry/ /var/tmp/pantry-probe/
      cd /var/tmp/pantry-probe
      cargo doc --offline -q --no-deps 2>/dev/null
      d=target/doc/pantry
      has() { if grep -q -F "$2" "$d/$1" 2>/dev/null; then echo yes; else echo no; fi; }
      r=$(has struct.Pantry.html 'href="fn.report.html"')
      i=$(has fn.report.html 'href="struct.Item.html"')
      u=$(has index.html 'href="https://en.wikipedia.org/wiki/Pantry"')
      v=$(has struct.Pantry.html 'Vec&lt;Item&gt;')
      p=$(find target/doc -name '*shortfall*' | wc -l)
      echo "report: $r; Item: $i; Wikipedia: $u; Vec<Item> shown: $v; shortfall pages: $p"
    expect: "report: yes; Item: yes; Wikipedia: yes; Vec<Item> shown: yes; shortfall pages: 0"
    timeout: 180
solution: |
  cd /home/learner/lab/pantry
  cat > src/lib.rs <<'RS'
  //! A pantry: what's on the shelves, and what to buy next.
  //!
  //! More about pantries at <https://en.wikipedia.org/wiki/Pantry>.

  pub mod report;

  /// One kind of thing on a shelf, and how many are left.
  #[derive(Debug, Clone, PartialEq)]
  pub struct Item {
      /// What it is, such as `rice`.
      pub name: String,
      /// How many are left.
      pub count: u32,
  }

  /// Everything on the shelves. [`report()`] lists what's running low.
  #[derive(Debug, Default)]
  pub struct Pantry {
      items: Vec<Item>,
  }

  impl Pantry {
      /// An empty pantry.
      pub fn new() -> Pantry {
          Pantry::default()
      }

      /// Puts `count` more of `name` on the shelf. The shelf is a `Vec<Item>`, and a
      /// name it doesn't have yet goes at the end.
      pub fn restock(&mut self, name: &str, count: u32) {
          match self.items.iter_mut().find(|item| item.name == name) {
              Some(item) => item.count += count,
              None => self.items.push(Item { name: name.to_string(), count }),
          }
      }

      /// The items, in the order they were first stocked.
      pub fn items(&self) -> &[Item] {
          &self.items
      }
  }

  /// The shopping list: each [`Item`] in `pantry` with fewer than `low` left.
  ///
  /// How many to buy is worked out by `shortfall`. The [`Pantry`] isn't changed.
  pub fn report(pantry: &Pantry, low: u32) -> Vec<report::Line> {
      pantry
          .items()
          .iter()
          .filter(|item| item.count < low)
          .map(|item| report::Line { name: item.name.clone(), missing: shortfall(item, low) })
          .collect()
  }

  /// How many of `item` it takes to get back to `low`.
  fn shortfall(item: &Item, low: u32) -> u32 {
      low.saturating_sub(item.count)
  }
  RS
  RUSTDOCFLAGS='-D warnings' cargo doc --no-deps
```

```task
id: trip
title: Documented for its users
goal: |
  `~/lab/trip` is a library for trips made of legs: `parse_leg` reads a distance in kilometres from text, `Leg::new` makes a leg, and a `Route` adds legs up. Every item has a one-line summary, and that's all the docs it has. Its users need more:

  - The crate's front page says what the crate is for, with an example. Building the docs with `RUSTDOCFLAGS='-D warnings -D rustdoc::missing_crate_level_docs'` gives no warning.
  - `parse_leg` has an `# Errors` section, `Leg::new` a `# Panics` section, and `Route::leg_unchecked` a `# Safety` section. `cargo clippy -- -D clippy::missing_errors_doc -D clippy::missing_panics_doc -D clippy::missing_safety_doc -D missing_docs` passes.
  - `parse_leg`, `Leg::new`, `Route::total_km` and `Route::leg_unchecked` each have an example that `cargo test --doc` runs and passes. The examples use `?`, never `unwrap()` or `expect()`.
  - Users write `trip::Leg`, `trip::LegError`, `trip::Route` and `trip::parse_leg`. The modules `leg` and `route` become private, so the docs show every item on the front page, with its page at the root of the crate's docs.
  - The code works as it does now.
hints:
  - "The front page is `//!` at the top of `src/lib.rs`, before the `mod` lines. An example there runs as a doc test too."
  - "An example that uses `?` ends with a hidden line that names the error type: `# Ok::<(), trip::LegError>(())`."
  - "`mod leg;` without `pub`, and `pub use leg::{…};` for what users need. An example is compiled as a user's code, so it uses the new paths."
folder: /home/learner/lab/trip
setup: |
  if [ ! -e /home/learner/lab/trip/Cargo.toml ]; then
    mkdir -p /home/learner/lab/trip/src
    cd /home/learner/lab/trip
    printf '[package]\nname = "trip"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  pub mod leg;
  pub mod route;
  RS
    cat > src/leg.rs <<'RS'
  //! One leg of a trip.

  use std::fmt;

  /// One leg of a trip: a distance in kilometres.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Leg {
      km: f64,
  }

  impl Leg {
      /// A leg `km` kilometres long.
      pub fn new(km: f64) -> Leg {
          assert!(km.is_finite() && km >= 0.0, "a leg must be a finite distance, not below zero");
          Leg { km }
      }

      /// The length, in kilometres.
      pub fn km(&self) -> f64 {
          self.km
      }
  }

  /// Why a piece of text isn't a leg.
  #[derive(Debug, PartialEq)]
  pub enum LegError {
      /// The text isn't a finite number. It holds the text.
      NotANumber(String),
      /// The number is below zero.
      Negative,
  }

  impl fmt::Display for LegError {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          match self {
              LegError::NotANumber(text) => write!(f, "{text:?} isn't a distance"),
              LegError::Negative => write!(f, "a distance can't be below zero"),
          }
      }
  }

  impl std::error::Error for LegError {}

  /// Reads a leg from text such as `12.5`, in kilometres.
  pub fn parse_leg(text: &str) -> Result<Leg, LegError> {
      let km: f64 = text.trim().parse().map_err(|_| LegError::NotANumber(text.to_string()))?;
      if !km.is_finite() {
          return Err(LegError::NotANumber(text.to_string()));
      }
      if km < 0.0 {
          return Err(LegError::Negative);
      }
      Ok(Leg::new(km))
  }
  RS
    cat > src/route.rs <<'RS'
  //! A trip as a list of legs.

  use crate::leg::Leg;

  /// A trip: its legs, in the order they're travelled.
  #[derive(Debug, Default)]
  pub struct Route {
      legs: Vec<Leg>,
  }

  impl Route {
      /// A route with no legs.
      pub fn new() -> Route {
          Route::default()
      }

      /// Adds `leg` at the end.
      pub fn push(&mut self, leg: Leg) {
          self.legs.push(leg);
      }

      /// How many legs there are.
      pub fn len(&self) -> usize {
          self.legs.len()
      }

      /// Whether there are no legs.
      pub fn is_empty(&self) -> bool {
          self.legs.is_empty()
      }

      /// The length of the whole route, in kilometres.
      pub fn total_km(&self) -> f64 {
          self.legs.iter().map(Leg::km).sum()
      }

      /// The leg at `index`, without checking that there is one.
      pub unsafe fn leg_unchecked(&self, index: usize) -> Leg {
          // SAFETY: the caller promises that `index` is less than `self.len()`.
          unsafe { *self.legs.get_unchecked(index) }
      }
  }
  RS
  fi
checks:
  - name: The code works, from the crate root
    run: |
      sy-test /home/learner/lab/trip <<'RS'
      use trip::{Leg, LegError, Route, parse_leg};

      #[test]
      fn parsing() {
          assert_eq!(parse_leg(" 2.5 ").map(|leg| leg.km()), Ok(2.5));
          assert_eq!(parse_leg("far"), Err(LegError::NotANumber("far".to_string())));
          assert_eq!(parse_leg("inf"), Err(LegError::NotANumber("inf".to_string())));
          assert_eq!(parse_leg("-1"), Err(LegError::Negative));
      }

      #[test]
      fn routes() {
          let mut r = Route::new();
          assert!(r.is_empty());
          r.push(Leg::new(1.5));
          r.push(Leg::new(2.0));
          assert_eq!(r.len(), 2);
          assert_eq!(r.total_km(), 3.5);
          assert_eq!(unsafe { r.leg_unchecked(1) }.km(), 2.0);
      }

      #[test]
      #[should_panic]
      fn below_zero() {
          Leg::new(-1.0);
      }
      RS
    expect: ok
    timeout: 180
  - name: The modules are private, and every page is at the root
    run: |
      rm -rf /var/tmp/trip-probe && mkdir -p /var/tmp/trip-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/trip/ /var/tmp/trip-probe/
      cd /var/tmp/trip-probe
      m=$(grep -c -E '^\s*pub\s+mod\s' src/lib.rs)
      cargo doc --offline -q --no-deps 2>/dev/null
      i=$(find target/doc/trip -mindepth 2 -name index.html | wc -l)
      r=0
      for p in struct.Leg struct.Route enum.LegError fn.parse_leg; do
        if [ -e "target/doc/trip/$p.html" ]; then r=$((r + 1)); fi
      done
      echo "public modules: $m; module pages: $i; pages at the root: $r"
    expect: "public modules: 0; module pages: 0; pages at the root: 4"
    timeout: 180
  - name: Errors, Panics and Safety are documented, and so is everything public
    run: |
      rm -rf /var/tmp/trip-probe && mkdir -p /var/tmp/trip-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/trip/ /var/tmp/trip-probe/
      cd /var/tmp/trip-probe
      if out=$(cargo clippy --offline -- -D clippy::missing_errors_doc -D clippy::missing_panics_doc -D clippy::missing_safety_doc -D missing_docs 2>&1); then echo clean
      else echo "$out" | grep -m 3 -E '^(warning|error)'; fi
    expect: clean
    timeout: 180
  - name: The front page has docs, and the docs build with warnings denied
    run: |
      rm -rf /var/tmp/trip-probe && mkdir -p /var/tmp/trip-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/trip/ /var/tmp/trip-probe/
      cd /var/tmp/trip-probe
      if out=$(RUSTDOCFLAGS='-D warnings -D rustdoc::missing_crate_level_docs' cargo doc --offline --no-deps 2>&1); then echo clean
      else echo "$out" | grep -m 3 -E '^(warning|error)'; fi
    expect: clean
    timeout: 180
  - name: The examples run, and use ? instead of unwrap
    run: |
      rm -rf /var/tmp/trip-probe && mkdir -p /var/tmp/trip-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/trip/ /var/tmp/trip-probe/
      cd /var/tmp/trip-probe
      out=$(cargo test --offline --doc 2>&1)
      t() { if echo "$out" | grep -q -E "$1 \(line [0-9]+\) \.\.\. ok\$"; then echo ok; else echo missing; fi; }
      f=$(t '^test [^ ]+ -')
      p=$(t ' - ([a-z_]+::)*parse_leg')
      n=$(t ' - ([a-z_]+::)*Leg::new')
      k=$(t ' - ([a-z_]+::)*Route::total_km')
      l=$(t ' - ([a-z_]+::)*Route::leg_unchecked')
      u=$( { grep -r -h -E '^\s*(///|//!).*\.(unwrap|expect)\(' src; grep -h -E '\.(unwrap|expect)\(' README.md 2>/dev/null; } | wc -l)
      echo "front page: $f; parse_leg: $p; Leg::new: $n; total_km: $k; leg_unchecked: $l; unwrap or expect: $u"
    expect: "front page: ok; parse_leg: ok; Leg::new: ok; total_km: ok; leg_unchecked: ok; unwrap or expect: 0"
    timeout: 180
solution: |
  cd /home/learner/lab/trip
  cat > src/lib.rs <<'RS'
  //! Trips made of legs, and how long they are.
  //!
  //! A [`Route`] is a list of [`Leg`]s, each a distance in kilometres.
  //! [`parse_leg`] reads a leg from text, such as a line of a file.
  //!
  //! # Examples
  //!
  //! ```
  //! use trip::{Route, parse_leg};
  //!
  //! let mut route = Route::new();
  //! for line in ["12.5", "3", "0.5"] {
  //!     route.push(parse_leg(line)?);
  //! }
  //! assert_eq!(route.total_km(), 16.0);
  //! # Ok::<(), trip::LegError>(())
  //! ```

  mod leg;
  mod route;

  pub use leg::{Leg, LegError, parse_leg};
  pub use route::Route;
  RS
  python3 - <<'PY'
  p = "src/leg.rs"; t = open(p).read()
  t = t.replace("""    /// A leg `km` kilometres long.
      pub fn new""", """    /// A leg `km` kilometres long.
      ///
      /// # Panics
      ///
      /// Panics if `km` is below zero, infinite or NaN.
      ///
      /// # Examples
      ///
      /// ```
      /// let leg = trip::Leg::new(2.5);
      /// assert_eq!(leg.km(), 2.5);
      /// ```
      pub fn new""")
  t = t.replace("""/// Reads a leg from text such as `12.5`, in kilometres.
  pub fn""", """/// Reads a leg from text such as `12.5`, in kilometres.
  ///
  /// Spaces around the number are ignored.
  ///
  /// # Errors
  ///
  /// Returns [`LegError::NotANumber`] if the text isn't a finite number, and
  /// [`LegError::Negative`] if it's below zero.
  ///
  /// # Examples
  ///
  /// ```
  /// let leg = trip::parse_leg(" 12.5 ")?;
  /// assert_eq!(leg.km(), 12.5);
  /// # Ok::<(), trip::LegError>(())
  /// ```
  pub fn""")
  open(p, "w").write(t)
  p = "src/route.rs"; t = open(p).read()
  t = t.replace("""    /// The length of the whole route, in kilometres.
      pub fn""", """    /// The length of the whole route, in kilometres.
      ///
      /// # Examples
      ///
      /// ```
      /// use trip::{Leg, Route};
      ///
      /// let mut route = Route::new();
      /// route.push(Leg::new(2.0));
      /// route.push(Leg::new(0.5));
      /// assert_eq!(route.total_km(), 2.5);
      /// ```
      pub fn""")
  t = t.replace("""    /// The leg at `index`, without checking that there is one.
      pub unsafe fn""", """    /// The leg at `index`, without checking that there is one.
      ///
      /// # Safety
      ///
      /// `index` must be less than [`len`](Route::len). Any other index reads
      /// past the end of the route's legs, which is undefined behavior.
      ///
      /// # Examples
      ///
      /// ```
      /// use trip::{Leg, Route};
      ///
      /// let mut route = Route::new();
      /// route.push(Leg::new(4.0));
      /// // SAFETY: the route has one leg, so index 0 is in bounds.
      /// let leg = unsafe { route.leg_unchecked(0) };
      /// assert_eq!(leg.km(), 4.0);
      /// ```
      pub unsafe fn""")
  open(p, "w").write(t)
  PY
  cargo test --doc
```
