---
id: the-editor
title: Neovim and rust-analyzer
summary: "The course's editor is Neovim, with rust-analyzer as its language server. On a small package with one error in it, learn Neovim's modes and keys, open files with the explorer and the picker, read diagnostics, inlay hints and hover, then jump to a definition, list references, rename a function across files, complete a method call, format a file with `:w` and fix the error with a code action."
minutes: 45
objectives:
  - Switch between normal and insert mode, move around and edit, undo, save and quit
  - Open files with the explorer and the picker, and jump to a definition and back
  - Read diagnostics, inlay hints and hover, and fix an error with a code action
  - Rename a function across files, complete a method call, and format a file with `:w`
sources:
  - title: rust-analyzer, Introduction
    url: https://rust-analyzer.github.io/book/
  - title: Neovim docs, LSP
    url: https://neovim.io/doc/user/lsp/
  - title: Neovim docs, Diagnostic
    url: https://neovim.io/doc/user/diagnostic/
  - title: mini.nvim
    url: https://github.com/nvim-mini/mini.nvim
resources:
  - title: Neovim docs, Quick reference
    url: https://neovim.io/doc/user/quickref/
    kind: reference
    note: Every key and command, one line each; `:help quickref` opens the same page in the editor.
  - title: rust-analyzer, Configuration
    url: https://rust-analyzer.github.io/book/configuration.html
    kind: reference
    note: Every setting, such as `check.command`, which the course sets to `clippy`.
  - title: Language Server Protocol
    url: https://microsoft.github.io/language-server-protocol/
    kind: spec
    note: The protocol Neovim and rust-analyzer speak to each other.
---

## An editor that knows Rust

The lessons so far used the terminal and `nano`. From here on, you write most code in Neovim, and rust-analyzer tells it about your code as you type.

rust-analyzer "is a language server that provides IDE functionality for writing Rust programs" (from the rust-analyzer manual's introduction). A **language server** is a program that runs beside the editor and answers its questions: what type is this, where is that defined, what is wrong on this line, what may come next. The editor and the server speak the Language Server Protocol, so one server works with every editor that has a client for it, and Neovim has one built in. rust-analyzer is a rustup component of the toolchain, built from the same commit as the compiler (lesson 1's `rustc -vV` showed `b940084d7`):

```console runnable
$ rust-analyzer --version
rust-analyzer 1.99.0 (b940084 2026-09-28)
$ nvim --version | head -n 1
NVIM v0.12.6
```

Neovim runs in a terminal. The sandbox panel has two tabs, **Terminal** and **Editor**, and the Editor tab is a second terminal that runs `nvim` for you. A task whose work is in a project has an **Open in the editor** button, which opens Neovim on the task's folder. Neovim's whole setup is one commented file, `~/.config/nvim/init.lua`: read it once you know your way around.

## The project for this lesson

Make a small package to work on, with one mistake in `main.rs` and a `shapes.rs` laid out badly on purpose:

```sh runnable
cd /home/learner/lab
cargo new editor_tour
cd editor_tour
cat > src/main.rs <<'EOF'
mod shapes;

fn main() {
    let width = 30;
    let height = 50;
    let total = shapes::calc(width, height);
    println!("The area is {total} square pixels.");

    let visits = 0;
    visits += 1;
    println!("Visits: {visits}");
}
EOF
cat > src/shapes.rs <<'EOF'
/// The area of a rectangle `w` wide and `h` high.
pub fn calc(w:u32,h:u32)->u32{
w*h }
EOF
cargo generate-lockfile
```

`mod shapes;` makes the code in `src/shapes.rs` a module of the program, and `shapes::calc` calls the function in it; [[modules-and-crates]] covers modules. A line that starts with `///` is a doc comment, the documentation of the item after it. `cargo generate-lockfile` writes `Cargo.lock` without building anything. If the project is ever gone, the **Prepare the sandbox for this task** button on any practice task at the end of the lesson makes it again.

## The explorer

Open the **Editor** tab. Neovim starts in `~/lab` and, given no file to open, shows the folder in its file explorer:

```text
╭ ~/lab ───────────────────────────────────────────╮
│D editor_tour                                     │
╰──────────────────────────────────────────────────╯
…
 N  minifiles://2//home/learner/lab                                  minifiles  1|1│ 7|17
```

The explorer lists one folder per column: the top border names it (`~` is your home folder, `/home/learner`), and each line is an entry with a letter for its kind. `D` is a folder. Yours lists the packages from the earlier lessons too. The bottom line is the **status line**, which the next section reads in full.

Press **Open in the editor** on any of the practice tasks at the end of this lesson, and Neovim starts again in `~/lab/editor_tour`:

```text
╭ ~/lab/editor_tour ───────────────────────────────╮
│. .git                                            │
│S src                                             │
│G .gitignore                                      │
│T Cargo.lock                                      │
│T Cargo.toml                                      │
╰──────────────────────────────────────────────────╯
…
 N  minifiles://2//home/learner/lab/editor_tour                      minifiles  1|5│ 7|10
```

The letters say what each entry is: `R` a Rust file, `T` a TOML file (`Cargo.lock` is TOML too), and a few names have their own, such as `S` for `src`, `.` for `.git` and `G` for `.gitignore`. Press `j` to go down to `src`, and `l` to go into it:

```text
╭…b/editor_tour ╮╭ src ─────────────────────────────────────────────╮
│. .git         ││R main.rs                                         │
│S src          ││R shapes.rs                                       │
│G .gitignore   │╰──────────────────────────────────────────────────╯
│T Cargo.lock   │
│T Cargo.toml   │
╰───────────────╯
…
 N  minifiles://4//home/learner/lab/editor_tour/src                  minifiles  1|2│ 7|13
```

`src` opens in a second column, and the first shrinks to make room. These keys work in the explorer:

| Key | What it does |
|---|---|
| `j`, `k` | Down, up |
| `l` | Into the folder, or open the file and keep the explorer open |
| `Enter` | The same, and close the explorer when it opens a file |
| `h` | Back out to the folder above |
| `q` | Close the explorer |
| `g?` | Show every explorer key |
| `<Space>e` | Open the explorer from a file, at that file |

`<Space>e` means the space bar, then `e`. Press `Enter` on `main.rs`.

## Reading the screen

A few seconds after the file opens, rust-analyzer has read the project and the screen fills in:

```text
    1 mod shapes;
    2
    3 fn main() {
    4     let width: u32 = 30;
    5     let height: u32 = 50;
    6     let total: u32 = shapes::calc(w: width, h: height);
    7     println!("The area is {total} square pixels.");
    8
H   9     let visits: i32 = 0;     ■■ consider making this binding mutable: `mut `
E  10     visits += 1;     ■ cannot assign twice to immutable variable `visits`  c
   11     println!("Visits: {visits}");
   12 }
…
 N  Diag E1 H2 LSP +  src/main.rs                                rust  1|12│ 1|11
```

From left to right:

- **The sign column.** `E` marks an error on line 10, and `H` hints on line 9. A warning would be `W`, and information `I`.
- **The line numbers.**
- **The diagnostics.** After a line with a problem come a `■` for each message about that line and the text of one of them, cut off at the window's edge. Line 10 is the error: `visits` is assigned twice, but it is not mutable. Line 9 has two hints that belong to it: where `visits` got its first value, and the fix.
- **Gray text inside the lines**, such as `: u32` and `w:`. These are inlay hints, explained below.
- **The status line** at the bottom: `N` is the mode, normal, which the next section explains. `Diag E1 H2` counts the diagnostics in this file, one error and two hints. `LSP +` has one `+` for each language server working on the file, here rust-analyzer. Then the file, with `[+]` after it while it has changes not yet saved, its type, `rust`, and where the cursor is: `1|12│ 1|11` is line 1 of 12, column 1, in a line 11 columns wide. A window 120 columns wide or more spells out more, such as `Normal` for `N`.

The diagnostics come from the compiler. rust-analyzer runs `cargo clippy` on the project when it starts and each time a file is saved, and turns what rustc and Clippy print into diagnostics: Clippy is rustc plus extra lints, [[tooling]] has it in full. rust-analyzer's own default is `cargo check`; the course's setup asks for Clippy. Some mistakes rust-analyzer also finds by itself as you type, as the completion section shows.

**Inlay hints** are rust-analyzer's notes drawn inside the lines, not text in the file. The file says `let width = 30;`, and `: u32` is the type rustc inferred for `width`: it is passed to `calc`, whose `w` is a `u32`. Nothing says what kind of integer `visits` is, so it gets Rust's default, `i32`; [[common-concepts]] covers the integer types. `w:` and `h:` name the parameter each argument goes to. The status line counts hints as columns too: line 6 is 44 characters long in the file and 55 on screen, 11 of them hints.

## Modes and keys

Neovim is a **modal** editor. In **normal mode**, the mode it starts in, keys are commands: `j` moves down a line and `x` deletes a character. In **insert mode**, keys type text. The status line's first letter is the mode: `N` normal, `I` insert, `V` visual, `S` select, `C` while you type a command after `:`. Insert mode also shows `-- INSERT --` on the last line. `i` switches to insert mode and `Esc` goes back.

| Keys in normal mode | What they do |
|---|---|
| `h` `j` `k` `l` | Left, down, up, right; the arrow keys work too |
| `w`, `b` | Next word, back a word |
| `0`, `$` | Start, end of the line |
| `gg`, `G`, `12G` | First line, last line, line 12 |
| `Ctrl-D`, `Ctrl-U` | Half a screen down, up |
| `/text` then `Enter`, `n`, `N` | Search for `text`, next match, the match before |
| `i`, `a` | Insert before, after the cursor |
| `o`, `O` | Open a new line below, above, in insert mode |
| `x`, `dd` | Delete a character, the line |
| `yy`, `p` | Copy (yank) the line, paste it below |
| `u`, `Ctrl-R` | Undo, redo |
| `.` | Repeat the last change |
| `v` | Visual mode: select text with the moving keys, then `d` deletes it or `y` copies it |

A colon starts a command, which `Enter` runs:

| Command | What it does |
|---|---|
| `:w` | Save; the course's setup formats a Rust file first |
| `:q` | Close the window; closing the last one quits Neovim |
| `:e src/main.rs` | Open a file |
| `:help gra` | Neovim's documentation of a key, a command or a topic |
| `:Tutor` | Neovim's interactive tutorial |

`:Tutor` is the quickest way to learn the keys properly. It opens a text you edit as you read, and "It is IMPORTANT to remember that this tutorial is set up to teach by use", as it says itself: each exercise has a `✗` beside it until you have done it, then a `✓`. The mouse works as well: click to move the cursor, scroll, drag to select.

## Hover

Put the cursor on `calc` in line 6 and press `K`:

```text
    1 mod shapes;
    2
    3 fn main() {
    4     let width: u32 = 30;
    5     let height: u32 = 50;
    6     let total: u32 = shapes::calc(w: width, h: height);
╭──────────────────────────────────────────────╮ixels.");
│editor_tour::shapes                           │
│                                              │aking this binding mutable: `mut `
│pub fn calc(w: u32, h: u32) -> u32            │ to immutable variable `visits`  c
│──────────────────────────────────────────────│
│The area of a rectangle w wide and h high.    │
╰──────────────────────────────────────────────╯
…
 N  Diag E1 H2 LSP +  src/main.rs                                rust  6|12│31|55
```

The float shows what `calc` is: its module, `editor_tour::shapes`, its signature, and the doc comment from `shapes.rs` below the line. Moving the cursor closes it. `K` works on anything with a name: a variable shows its type, a method of the standard library shows its documentation.

## A diagnostic in full

The text after a line is cut off at the window's edge. Put the cursor on line 10 and press `<Space>w d` (space, `w`, `d`):

```text
    1 mod shapes;
    2
    3 fn main() {
    4     let width: u32 = 30;
    5     let height: u32 = 50;
    6     let total: u32 = shapes::calc(w: width, h: height);
    7     println!("The area is {total} square pixels.");
    8
H   9     let visits: i32 = 0;     ■■ consider making this binding mutable: `mut `
E  10     visits += 1;     ■ cannot assign twice to immutable variable `visits`  c
   11     ╭────────────────────────────────────────────────────────────╮
   12 }   │Diagnostics:                                                │
~         │1. rustc: cannot assign twice to immutable variable `visits`│
~         │   cannot assign twice to immutable variable [E0384]        │
~         │   main.rs:9:9: first assignment to `visits`                │
~         │   main.rs:9:9: consider making this binding mutable: `mut `│
~         ╰────────────────────────────────────────────────────────────╯
…
 N  Diag E1 H2 LSP +  src/main.rs                               rust  10|12│ 5|16
```

The float has the whole message: rustc's message, its error code, `E0384`, and the two places in line 9 it points to, `main.rs:9:9` being line 9, column 9. This is the same error `cargo build` prints, laid out differently; the next lesson reads such messages in full. `]d` jumps to the next diagnostic in the file and `[d` to the one before, and moving the cursor closes the float.

## Go to definition and back

Put the cursor on `calc` again and press `gd`:

```text
    1 /// The area of a rectangle `w` wide and `h` high.
    2 pub fn calc(w:u32,h:u32)->u32{
    3 w*h }
…
 N  LSP +  ~/lab/editor_tour/src/shapes.rs                        rust  2|3│ 8|30
```

Neovim opened `shapes.rs` at the function, line 2, column 8. `Ctrl-O` jumps back to where you were: `main.rs`, with the status line at `6|12│31|55` again. `Ctrl-O` steps back through every jump you made, across files.

## Every use of a name

`grr` lists the references to the name under the cursor. On `calc`:

```text
    2
    3 fn main() {
    4     let width: u32 = 30;
    5     let height: u32 = 50;
    6     let total: u32 = shapes::calc(w: width, h: height);
    7     println!("The area is {total} square pixels.");
    8
H   9     let visits: i32 = 0;     ■■ consider making this binding mutable: `mut `
E  10     visits += 1;     ■ cannot assign twice to immutable variable `visits`  c
   11     println!("Visits: {visits}");
   12 }
──────────────────────────────────────────────────────────────────────────────────
    1 src/main.rs|6 col 25-29| let total = shapes::calc(width, height);
    2 src/shapes.rs|2 col 8-12| pub fn calc(w:u32,h:u32)->u32{
…
 N  [Quickfix List][-]                                              qf  1|2│ 1|65
```

The list opens in a window below the code, and the cursor is in it: the status line names it `[Quickfix List]`. Each line is a file, a line, the columns and the text there: the call in `main.rs` and the definition itself in `shapes.rs`. `Enter` on a line jumps to it, in the window above. `:cclose` closes the list.

## Rename

Searching for `calc` and replacing it would also change any other `calc`, in other words or other modules, and only in the file you are in. rust-analyzer's rename changes the one function and every use of it, in every file. Put the cursor on `calc` and press `grn`; Neovim asks for the new name, filled in with the old one:

```text
…
 C  Diag E1 H2 LSP +  src/main.rs                                rust  6|12│31|55
New Name: calc
```

`C` is the mode: you are typing on the command line. `Ctrl-U` clears the name, then type `area` and press `Enter`. The call in line 6 now reads `shapes::area(w: width, h: height)`, and `shapes.rs` changed too. The editor saved both files a second later, so the terminal sees them:

```console runnable
$ grep -n -w -e area -e calc src/*.rs
src/main.rs:6:    let total = shapes::area(width, height);
src/main.rs:7:    println!("The area is {total} square pixels.");
src/shapes.rs:1:/// The area of a rectangle `w` wide and `h` high.
src/shapes.rs:2:pub fn area(w:u32,h:u32)->u32{
```

`grep -w` finds the word `area` in the text of line 7 and the doc comment as well; the rename touched neither, only the function and its call.

## Completion

Completion offers what may come next as you type. Press `G` to go to the last line, `O` to open a line above it, and type `total.che`:

```text
…
   11     println!("Visits: {visits}");
   12     total.che
   13 }         checked_add(…)              Method S const fn(self, u32) -> Opti>
~               checked_sub(…)              Method S const fn(self, u32) -> Opti>
~               checked_mul(…)              Method S const fn(self, u32) -> Opti>
~               checked_div(…)              Method S const fn(self, u32) -> Opti>
~               checked_rem(…)              Method S const fn(self, u32) -> Opti>
~               checked_neg()               Method S const fn(self) -> Option<u3>
~               checked_shl(…)              Method S const fn(self, u32) -> Opti>
~               checked_shr(…)              Method S const fn(self, u32) -> Opti>
~               checked_pow(…)              Method S const fn(self, u32) -> Opti>
~               checked_ilog(…)             Method S const fn(self, u32) -> Opti>
 I  Diag E1 H2  checked_ilog2()             Method S const fn(self) -> Option<u3>
-- INSERT --
```

After a moment, a menu offers what can follow `total.`: the methods of `u32` whose names match `che`. It covers the rows below the end of the file, which start with `~`, and the status line. Each item has its name, with `(…)` when it takes arguments, its kind, `Method`, and its signature, cut off at the window's edge where a `>` ends it. `S` marks an item that inserts a snippet, a template with places for you to fill in.

`Tab` moves down the menu and `Shift-Tab` up. Press `Tab` once:

```text
╭ Info ───────╮s;
│const        │
│fn(self,     │ {
│u32) ->      │idth: u32 = 30;
│Option<u32>  │eight: u32 = 50;
│             │otal: u32 = shapes::area(w: width, h: height);
│ Checked     │ln!("The area is {total} square pixels.");
│integer      │
│addition.    │isits: i32 = 0;     ■■ consider making this binding mutable: `mut `
│Computes     │s += 1;     ■ cannot assign twice to immutable variable `visits`  c
│self +       │ln!("Visits: {visits}");
│rhs,         │.checked_add
│returning    │ checked_add(…)              Method S const fn(self, u32) -> Opti>
│None         │ checked_sub(…)              Method S const fn(self, u32) -> Opti>
│ if overflow │ checked_mul(…)              Method S const fn(self, u32) -> Opti>
│occurred.    │ checked_div(…)              Method S const fn(self, u32) -> Opti>
│             │ checked_rem(…)              Method S const fn(self, u32) -> Opti>
│ # Examples  │ checked_neg()               Method S const fn(self) -> Option<u3>
│             │ checked_shl(…)              Method S const fn(self, u32) -> Opti>
│assert_eq!   │ checked_shr(…)              Method S const fn(self, u32) -> Opti>
│((u32::MAX - │ checked_pow(…)              Method S const fn(self, u32) -> Opti>
│2).       @@@│ checked_ilog(…)             Method S const fn(self, u32) -> Opti>
╰─────────────╯ checked_ilog2()             Method S const fn(self) -> Option<u3>
-- INSERT --
```

The first item is selected and its name is in the line, and an Info window beside the menu shows its documentation: `checked_add` adds and returns an `Option<u32>`, `None` if the sum would not fit in a `u32` ([[common-concepts]] covers overflow, [[enums-and-patterns]] `Option`). `@@@` marks the last line of a window when it does not fit. `Enter` accepts the item:

```text
    1 mod shapes;
    2
H   3 fn main() {     ■ expected `()` because of default return type
    4     let width: u32 = 30;
    5     let height: u32 = 50;
    6     let total: u32 = shapes::area(w: width, h: height);
    7     println!("The area is {total} square pixels.");
    8
    9     let visits: i32 = 0;
   10     visits += 1;
   11     println!("Visits: {visits}");
E  12     total.checked_add(rhs)     ■ expected (), found Option<u32>     ■■■ mism
   13 }
…
 S  Diag E3 H2 LSP +  src/main.rs                               rust  12|13│23|26
-- SELECT --                                                           3
```

The method call is in, with its argument's name, `rhs`, in its place and selected: the mode is `S`, select, and `-- SELECT --` shows at the bottom, with `3`, the size of the selection, at the right. Typing replaces the selection. rust-analyzer already marks the line: `checked_add` gives back a value, an `Option<u32>`, and the last expression in `main` must not have one, as the hint on line 3 says.

Type `1`, then `)`. A small menu with `1` in it may open below; type `)` all the same. A `)` is already there, and typing one steps over it instead of adding a second. Type `;` to end the line, which now reads `total.checked_add(1);`. That was only practice: press `Esc`, then `u` until the line is gone.

## Hints and pickers

Many of the course's keys start with the space bar, the **leader** key. Press `<Space>` and wait:

```text
…
   12 }
~                                                 ╭ <Space> ─────────────────────╮
~                                                 │ b │ Open buffers             │
~                                                 │ d │ Diagnostics              │
~                                                 │ e │ Explorer, at this file   │
~                                                 │ f │ Find a file              │
~                                                 │ h │ Help                     │
~                                                 │ s │ Symbols in this file     │
~                                                 │ w │ Windows (Ctrl-W)         │
~                                                 │ / │ Search the text          │
~                                                 ╰──────────────────────────────╯
 N  Diag E1 H2 LSP +  src/main.rs                               rust  12|12│ 1|1
1 line less; before #2  6 seconds ago
```

After a pause, a window lists the keys that can follow, with what each does. The last line is still the message from the undo: the file has one line less, back to how it was before change number 2, which was made 6 seconds earlier. `<Space>f` opens a **picker** of the project's files:

```text
    1 mod shapes;
    2
    3 fn main() {
    4     let width: u32 = 30;
    5     let height: u32 = 50;
    6     let total: u32 = shapes::area(w: width, h: height);
    7     println!("The area is {total} square pixels.");
╭> ▏───────────────────────────────────────────────╮
│T Cargo.lock                                      │g this binding mutable: `mut `
│R src/main.rs                                     │immutable variable `visits`  c
│R src/shapes.rs                                   │
│T Cargo.toml                                      │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
╰ Files (rg) ─────────────────────────────── 1|4|4 ╯
 N  minipick://16/main                                        minipick  1|4│ 1|12
1 line less; before #2  6 seconds ago
```

The picker lists the files that `rg` finds, which leaves out hidden files such as `.gitignore`, and anything `.gitignore` names, such as `target/`. Type a part of a name to narrow the list, move with `Down` and `Up`, and press `Enter` to open the file or `Esc` to close the picker. The numbers at the bottom right are the item you are on, the items that match, and all the items: `1|4|4`. `<Space>d` lists the diagnostics of every open file, and `Enter` jumps to one:

```text
…
╭> ▏───────────────────────────────────────────────╮
│E │ src/main.rs │ cannot assign twice to immutabl…│g this binding mutable: `mut `
│H │ src/main.rs │ first assignment to `visits`    │immutable variable `visits`  c
│H │ src/main.rs │ consider making this binding mu…│
…
╰ Diagnostic (all) ───────────────────────── 1|3|3 ╯
 N  minipick://17/main                                       minipick  1|3│ 1|110
```

`<Space>/` searches the text of every file as you type, `<Space>s` lists the functions and other items in this file, `<Space>b` the open files and `<Space>h` Neovim's help. Typing `g` and waiting lists the keys that can follow it, the same way.

## Format on save

`:w` formats a Rust file before it saves it, with rustfmt, Rust's standard formatter, through rust-analyzer. Open `shapes.rs` with `:e src/shapes.rs`:

```text
    1 /// The area of a rectangle `w` wide and `h` high.
    2 pub fn area(w:u32,h:u32)->u32{
    3 w*h }
…
 N  LSP +  src/shapes.rs                                          rust  2|3│ 8|30
:e src/shapes.rs
```

Type `:w` and press `Enter`:

```text
    1 /// The area of a rectangle `w` wide and `h` high.
    2 pub fn area(w: u32, h: u32) -> u32 {
    3     w * h
    4 }
…
 N  LSP +  src/shapes.rs                                          rust  2|4│ 8|36
"src/shapes.rs" 4L, 100B written
```

The spaces, the braces and the indent are rustfmt's, and the last line says the file was written: 4 lines, 100 bytes. `cargo fmt` in the terminal formats every file in the package the same way, and [[tooling]] shows rustfmt's settings.

## Code actions

A **code action** is a change rust-analyzer offers to make for you: a fix for an error, or a rewrite. `gra` lists the actions for the place the cursor is in. Go back to `main.rs` with `:e src/main.rs`, put the cursor on `visits` in line 10 and press `gra`:

```text
…
╭> ▏───────────────────────────────────────────────╮
│Inline variable                                   │g this binding mutable: `mut `
│                                                  │immutable variable `visits`  c
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
╰ Code actions: ──────────────────────────── 1|1|1 ╯
 N  minipick://8/main                                         minipick  1|1│ 1|15
```

One action, Inline variable, and no fix: the fix changes line 9, where `visits` is declared, and rustc attached it there. `Esc` closes the list. Press `[d` to jump back to line 9's hint, and `gra` again:

```text
…
╭> ▏───────────────────────────────────────────────╮
│Insert explicit type `i32`                        │g this binding mutable: `mut `
│Inline variable                                   │immutable variable `visits`  c
│Promote local to constant                         │
│consider making this binding mutable: `mut `      │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
│                                                  │
╰ Code actions: ──────────────────────────── 1|4|4 ╯
 N  minipick://9/main                                         minipick  1|4│ 1|26
```

Four actions now. Insert explicit type writes the inferred `: i32` into the code, Inline variable replaces each use of `visits` with its value, and Promote local to constant turns it into a constant. The last is rustc's own suggestion, the one the hint showed. The list is a picker: typing narrows it. Type `mut`:

```text
…
╭> mut▏────────────────────────────────────────────╮
│consider making this binding mutable: `mut `      │g this binding mutable: `mut `
…
╰ Code actions: ──────────────────────────── 1|1|4 ╯
 N  minipick://18/main                                        minipick  1|1│ 1|44
```

One action of the four is left, `1|1|4`. Press `Enter`:

```text
    1 mod shapes;
    2
    3 fn main() {
    4     let width: u32 = 30;
    5     let height: u32 = 50;
    6     let total: u32 = shapes::area(w: width, h: height);
    7     println!("The area is {total} square pixels.");
    8
    9     let mut visits: i32 = 0;
   10     visits += 1;
   11     println!("Visits: {visits}");
   12 }
…
 N  LSP +  src/main.rs                                           rust  9|12│13|28
:e src/main.rs
```

Line 9 now declares `let mut visits = 0;`, the `: i32` being a hint as before. The diagnostics are gone: the status line has no `Diag` part. The editor saved the file a second later, and the program builds and runs:

```console runnable
$ cargo run -q
The area is 1500 square pixels.
Visits: 1
```

## Saving and quitting

You rarely need `:w` for saving: a changed file saves itself a second after an edit made outside insert mode, when you switch to another file, and when Neovim loses focus, such as when you click a task's **Check** button. Checks and the terminal read the files on disk, so this matters. Text typed in insert mode is saved a second after you press `Esc`. These saves do not format, so the text never moves under your cursor; `:w` does.

`:q` closes a window, and in the last one quits Neovim:

```text
[the editor closed, press Enter to open it again]
```

`Enter` in the tab starts Neovim again, and so does **Open in the editor**. That button also restarts Neovim on another folder when the task's project is somewhere else.

## Keys the browser keeps

On Windows and Linux, the browser takes a few `Ctrl` keys before the page sees them: `Ctrl-W` closes the browser tab, `Ctrl-T` opens one and `Ctrl-N` opens a window. Neovim uses all three, so the course's setup gives you other ways in:

- `<Space>w` stands for `Ctrl-W`, the start of Neovim's window commands: `<Space>w d` shows a diagnostic, `<Space>w w` moves to the next window, `<Space>w s` splits the window in two, one above the other, and `<Space>w v` side by side.
- `Tab` and `Shift-Tab` move in the completion menu, where Neovim's own keys are `Ctrl-N` and `Ctrl-P`.
- `Down` and `Up` move in a picker.

On a Mac the browser's shortcuts use `Cmd`, so `Ctrl-W` and `Ctrl-N` reach Neovim too.

```quiz
id: inlay-hint
question: "The editor shows `let width: u32 = 30;` with `: u32` in gray. What does that line say in the file?"
options:
  - text: "`let width = 30;`"
    correct: true
  - text: "`let width: u32 = 30;`"
    why: "The gray `: u32` is an inlay hint, rust-analyzer's note on the type rustc inferred; `grep` shows the file has no type there."
  - text: Nothing yet, the line has not been saved
    why: Hints have nothing to do with saving; a line with unsaved changes would show `[+]` in the status line.
explain: Inlay hints are drawn by the editor and never written to the file.
```

```quiz
id: why-u32
question: "Why is `width` a `u32` while `visits` is an `i32`?"
options:
  - text: "`width` is passed to `calc`, whose parameter is a `u32`; nothing says what `visits` is, so it gets the default integer type, `i32`"
    correct: true
  - text: The editor picks a type for each variable
    why: rust-analyzer shows the type rustc infers; it picks nothing.
  - text: "`30` is too big for an `i32`"
    why: An `i32` holds numbers up to 2,147,483,647.
explain: rustc infers a type from how a value is used, and falls back to `i32` for an integer nothing constrains.
```

```quiz
id: fix-where
question: "With the cursor on line 10, `gra` offers only Inline variable, not the `mut` fix. Why?"
options:
  - text: The fix changes line 9, where `visits` is declared, and `gra` lists the actions for the place the cursor is in
    correct: true
  - text: rust-analyzer cannot fix error E0384
    why: It can; on line 9 the fix is in the list.
  - text: The file has to be saved first
    why: The file was saved; the actions depend on where the cursor is.
explain: "`[d` jumps from the error to the hint on line 9, where the fix is."
```

```command
id: save-and-format
question: In normal mode, type the command that formats the current Rust file and saves it.
accept: [":w"]
pattern: '^:w(rite)?$'
placeholder: ":…"
```

```mistakes Common mistakes
- **Typing in normal mode.** Letters are commands there: `dd` deletes the line and `x` a character. Press `Esc`, then `u` until the text is back, and `i` before you type. The status line's first letter is the mode.
- **Pressing `Ctrl-W` on Windows or Linux.** The browser closes the tab. Use `<Space>w`.
- **Waiting for a diagnostic to change while still in insert mode.** rustc's messages come after a save, a second after you leave insert mode: press `Esc`.
- **Renaming with search and replace.** It changes the name inside other words and leaves the other files alone. `grn` renames the one item, everywhere.
- **Looking for the fix on the error's line.** rustc attaches a fix to the place it changes, often another line: `[d` and `]d` move between the diagnostics, then `gra`.
- **Leaving Neovim to save.** Everything saves itself; `:q` only closes the editor, and `:w` is for formatting.
```

## Practice

Each task has an **Open in the editor** button, which opens Neovim on `~/lab/editor_tour`.

```task
id: rename-calc
title: Rename a function
goal: |
  In `~/lab/editor_tour`, rename the function `calc` in `src/shapes.rs` to `area` with rust-analyzer's rename, so that its call in `src/main.rs` changes with it.
hints:
  - "Put the cursor on `calc` and press `grn`."
  - "`Ctrl-U` clears the old name in the prompt; type `area` and press `Enter`."
folder: /home/learner/lab/editor_tour
setup: |
  @include shared/editor-tour.sh
checks:
  - name: No calc is left in the code
    run: grep -rlw calc /home/learner/lab/editor_tour/src 2>&1 || echo none
    expect: none
  - name: shapes.rs defines area
    run: grep -c 'pub fn area' /home/learner/lab/editor_tour/src/shapes.rs
    expect: "1"
  - name: main.rs calls shapes::area
    run: grep -c 'shapes::area(' /home/learner/lab/editor_tour/src/main.rs
    expect: "1"
solution: |
  # In the editor: the cursor on calc, grn, Ctrl-U, area, Enter.
  # The same change from the terminal:
  cd /home/learner/lab/editor_tour
  sed -i 's/\bcalc\b/area/' src/shapes.rs src/main.rs
```

```task
id: make-visits-mutable
title: Fix the error with a code action
goal: |
  `~/lab/editor_tour` does not build: `visits` is assigned twice but is not mutable. Fix it with the code action rust-analyzer offers, so that the program prints both of its lines.
hints:
  - "The fix is offered on line 9, where `visits` is declared: put the cursor on it and press `gra`."
  - "Type `mut` to narrow the list, then press `Enter`."
folder: /home/learner/lab/editor_tour
setup: |
  @include shared/editor-tour.sh
checks:
  - name: visits is declared mutable
    run: grep -c 'let mut visits' /home/learner/lab/editor_tour/src/main.rs
    expect: "1"
  - name: The program builds and prints both lines
    run: sy-run /home/learner/lab/editor_tour
    expect: |
      The area is 1500 square pixels.
      Visits: 1
solution: |
  # In the editor: the cursor on visits in line 9, gra, mut, Enter.
  # The same change from the terminal:
  cd /home/learner/lab/editor_tour
  sed -i 's/let visits/let mut visits/' src/main.rs
  cargo run
```

```task
id: format-shapes
title: Format on save
goal: |
  Format the code in `~/lab/editor_tour` the way rustfmt does: open `src/shapes.rs` in the editor and save it with `:w`.
hints:
  - "`<Space>f`, then type `shapes` and press `Enter`, opens the file."
  - "`:w` and `Enter` formats and saves; the file's last line becomes a lone `}`."
folder: /home/learner/lab/editor_tour
setup: |
  @include shared/editor-tour.sh
checks:
  - name: The function in shapes.rs is laid out as rustfmt does it
    run: |
      grep -c -E '^pub fn (calc|area)\(w: u32, h: u32\) -> u32 \{$' /home/learner/lab/editor_tour/src/shapes.rs
    expect: "1"
  - name: cargo fmt --check finds nothing to change in the package
    run: |
      cd /home/learner/lab/editor_tour 2>/dev/null || { echo "no /home/learner/lab/editor_tour"; exit 0; }
      export RUSTUP_AUTO_INSTALL=0
      cargo fmt --check >/dev/null 2>&1 && echo formatted || cargo fmt --check 2>&1 | head -n 8
    expect: formatted
solution: |
  # In the editor: open src/shapes.rs, then :w and Enter.
  # The same from the terminal, for every file in the package:
  cd /home/learner/lab/editor_tour
  cargo fmt
```
