---
id: the-editor
title: VS Code and rust-analyzer
summary: "The course's editor is VS Code, with rust-analyzer as its language server. Work on a small package with one error in it. Find your way around the window, and read diagnostics, hovers and inlay hints. Jump to a definition and back, format a file with rustfmt as you save it, list references, rename a function across files and complete a method call. Fix the error with a quick fix, then run and debug the program from the editor."
minutes: 45
objectives:
  - "Find your way around VS Code: the Explorer, Quick Open, the Command Palette, the status bar and the Problems panel"
  - Read diagnostics, hovers and inlay hints, and fix an error with a quick fix
  - Jump to a definition and back, list references, rename a function across files and complete a method call
  - Run and debug a program from the editor, and format a file with rustfmt when you save it
sources:
  - title: rust-analyzer, Introduction
    url: https://rust-analyzer.github.io/book/
  - title: VS Code docs, Rust in Visual Studio Code
    url: https://code.visualstudio.com/docs/languages/rust
  - title: VS Code docs, Basic Editing
    url: https://code.visualstudio.com/docs/editing/codebasics
  - title: VS Code docs, Code Navigation
    url: https://code.visualstudio.com/docs/editing/editingevolved
  - title: VS Code docs, Debugging
    url: https://code.visualstudio.com/docs/debugtest/debugging
  - title: VS Code docs, VS Code for the Web
    url: https://code.visualstudio.com/docs/remote/vscode-web
resources:
  - title: VS Code keyboard shortcuts for Windows
    url: https://code.visualstudio.com/shortcuts/keyboard-shortcuts-windows.pdf
    kind: reference
    note: Every default key on one page. The course's VS Code runs in a browser, which keeps a few keys for itself (this lesson's last section).
  - title: VS Code keyboard shortcuts for Linux
    url: https://code.visualstudio.com/shortcuts/keyboard-shortcuts-linux.pdf
    kind: reference
    note: The same page for Linux, where a few keys differ.
  - title: VS Code keyboard shortcuts for macOS
    url: https://code.visualstudio.com/shortcuts/keyboard-shortcuts-macos.pdf
    kind: reference
    note: The same page for a Mac.
  - title: rust-analyzer, Configuration
    url: https://rust-analyzer.github.io/book/configuration.html
    kind: reference
    note: Every setting, such as `check.command`, which the course sets to `clippy`.
  - title: CodeLLDB, User's Manual
    url: https://github.com/vadimcn/codelldb/blob/master/MANUAL.md
    kind: reference
    note: The debugger behind the Debug lens, its launch settings and its commands.
  - title: Language Server Protocol
    url: https://microsoft.github.io/language-server-protocol/
    kind: spec
    note: The protocol VS Code and rust-analyzer speak to each other.
---

## An editor that knows Rust

The lessons so far used the terminal and `nano`. From here on, you write most code in VS Code, and rust-analyzer tells it about your code as you type.

rust-analyzer "is a language server that provides IDE functionality for writing Rust programs" (from the rust-analyzer manual's introduction). A **language server** is a program that runs beside the editor and answers its questions: what type is this, where is that defined, what is wrong on this line, what may come next. The editor and the server speak the Language Server Protocol, so one server works with every editor that has a client for it. VS Code's client is the rust-analyzer extension, and the server it starts is the toolchain's own: rust-analyzer is a rustup component, built from the same commit as the compiler (`rustc --version` printed `b940084d7` in lesson 2):

```console runnable
$ rust-analyzer --version
rust-analyzer 1.99.0 (b940084 2026-09-28)
$ /opt/openvscode-server/bin/openvscode-server --version
1.109.5
072586267e68ece9a47aa43f8c108e0dcbf44622
arm64
```

The course's VS Code is OpenVSCode Server, VS Code built to run on a server and be used from a browser. It prints its version, 1.109.5, the commit it was built from, and the processor it runs on: `arm64` here, `x64` on most Windows and Linux PCs.

It runs in node 1, not on your machine: the browser only draws it. The files it opens are the sandbox's, and its terminal is a shell in node 1, like the sandbox's Terminal tab. It opens from:

- the **Editor** tab, beside **Terminal** in the sandbox panel, which opens VS Code on `~/lab`;
- the `</>` button at the top of the page, and **Open the editor** on the sandbox page, which open the same tab;
- **Open in the editor** on a task whose work is in a project, which opens VS Code on the task's folder.

While the Editor tab is open, the last icon in the panel's bar, **Open the editor in a new tab**, opens the same VS Code in a browser tab of its own, with more room.

Its extensions come with the sandbox:

```console runnable
$ /opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions --list-extensions --show-versions
lhacenmed.cursor-noir@1.0.1
redhat.vscode-yaml@1.25.0
rust-lang.rust-analyzer@0.3.3073
switchyard.rust-projects@1.0.0
tamasfe.even-better-toml@0.21.2
vadimcn.vscode-lldb@1.12.3
```

Each line is an extension's publisher and name, then its version. Four come with the sandbox's Rust add-on: `rust-lang.rust-analyzer` is rust-analyzer's client, version 0.3.3073, which starts the server above; `vadimcn.vscode-lldb` is CodeLLDB, the debugger; `tamasfe.even-better-toml` is Even Better TOML, for `Cargo.toml`; and `switchyard.rust-projects` is the course's own, which tells rust-analyzer about each Cargo project in the folder you open. Every sandbox has the other two: `redhat.vscode-yaml`, for YAML files, and `lhacenmed.cursor-noir`, the dark theme.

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

## The window

Press **Open in the editor** on any of the practice tasks at the end of this lesson. VS Code opens on `~/lab/editor_tour`, and the **Explorer**, on the left, lists the folder. Click `src` to open it:

```text
EDITOR_TOUR
src
  main.rs
  shapes.rs
.gitignore
Cargo.lock
Cargo.toml
```

The first line is the folder's name, in capitals. Folders come first, then files, each kind in alphabetical order, and a folder's contents are indented under it. The Explorer leaves out `.git`, where Git keeps the repository that `cargo new` made. A few seconds later a `target` folder appears in gray: rust-analyzer has started checking the project, which builds into `target/`, and gray marks what `.gitignore` names. The names also turn green, with a `U` at the right: Git's mark for an untracked file, one the repository has never stored. `main.rs` turns red instead, with `1, U`: one problem in it. `src`, the folder it is in, turns red too, with a dot.

Click `main.rs`. It opens in a **tab**, and above the code the **breadcrumbs** say where you are:

```text
main.rs
src
main.rs
main
```

The first line is the tab's label. The other three are the breadcrumbs, which VS Code draws on one line with `›` between them: the folder `src`, the file `main.rs`, and `main`, the function the cursor is in. Clicking one of them lists what else is at that level, such as the other files in `src`.

The **status bar** runs along the bottom of the window. Each item has an id, the text it shows, and a label that says what it is, which is what you read when you point at it:

```text
status.host |  | remote
status.scm.0 | master* | editor_tour (Git) - master*, Checkout Branch/Tag...
status.scm.1 |  | editor_tour (Git) - Publish to GitHub
status.problems | 1 0 | Errors: 1
rust-lang.rust-analyzer | rust-analyzer | rust-analyzer, [Extension Info](command:rust-analyzer.serverVersion "Show version and server binary info"): Version 0.3.3073, Server Version 1.99.0 (b940084 2026-09-28)
…
status.notifications |  | Notifications
status.workbench.keyboardLayout | Layout: us | Layout: us
status.editor.mode | Rust | Rust
status.languageStatus |  | Editor Language Status: $(copilot) No inline suggestion available, Inline suggestions
status.editor.eol | LF | LF
status.editor.encoding | UTF-8 | UTF-8
status.editor.indentation | Spaces: 4 | Spaces: 4
status.editor.selection | Ln 4, Col 11 | Ln 4, Col 11
```

From left to right, as VS Code draws them:

| Item | What it is |
|---|---|
| `><`, an icon | This window is connected to another machine: node 1, where VS Code runs |
| `master*` | The Git branch; the `*` says there are changes not committed. Clicking it offers to check out another branch |
| A cloud | Publishes the branch to GitHub; the course does not use it |
| `⊗ 1 ⚠ 0` | The errors and warnings in the open folder; clicking it opens the Problems panel |
| `rust-analyzer` | The language server. Pointing at it shows its versions and a menu: open its logs, stop the check on save, reload the project, or stop or restart the server. While it reads a project, a spinner turns beside it |
| `Ln 4, Col 11` | Where the cursor is: line 4, column 11. Clicking it asks for a line to go to |
| `Spaces: 4` | The indent: four spaces |
| `UTF-8` | The file's encoding |
| `LF` | The file's line endings, Linux's |
| `{ }`, an icon | The language status. Here it says only that no inline suggestions are available: they come from AI extensions, and the sandbox has none |
| `Rust` | The file's language; clicking it picks another |
| `Layout: us` | The keyboard layout VS Code assumes |
| A bell | Notifications |

A changed file has a dot on its tab, in place of the ×, until it is saved. `Ctrl+S` saves it (`Cmd+S` on a Mac), and so does leaving it: VS Code saves a changed file when the editor loses the focus, as when you open another file, click the Explorer or click the terminal. Checks and the terminal read the files on disk, so a task's **Check** sees your work once it is saved: press `Ctrl+S` before you press **Check**.

## Diagnostics

Line 10 has a red wavy underline: an error. The start of `visits` on line 9 has three gray dots under it, for the hints that belong to the error. Point at the underline with the mouse:

```text
cannot assign twice to immutable variable `visits`
cannot assign twice to immutable variablerustcClick for full compiler diagnostic
main.rs(9, 9): first assignment to `visits`
main.rs(9, 9): consider making this binding mutable: `mut `
let visits: i32
View Problem (Alt+F8)
No quick fixes available
```

This is rustc's message, as rust-analyzer passed it on. The first line is the message itself. The second is rustc's label for the place it underlines, then where the message comes from, `rustc`, and a link, Click for full compiler diagnostic, which opens the whole message laid out as `cargo build` prints it. The next two lines are the places in line 9 the message points to, `main.rs(9, 9)` being line 9, column 9: where `visits` got its first value, and rustc's suggestion. `let visits: i32` is what the cursor's name is, as the next section explains. View Problem opens the message under its line, as `F8` does below, and No quick fixes available says there is no fix offered here; the section on quick fixes says why.

The error count in the status bar opens the **Problems** panel at the bottom, and so does `Ctrl+Shift+M` (`Shift+Cmd+M` on a Mac):

```text
main.rssrc  1
cannot assign twice to immutable variable `visits`  rustc  Click for full compiler diagnostic  [Ln 10, Col 5]  cannot assign twice to immutable variable
main.rs  [Ln 9, Col 9]  :  first assignment to `visits`
main.rs  [Ln 9, Col 9]  :  consider making this binding mutable: `mut `
```

The panel lists the problems in every file, one row each, grouped by file. VS Code draws the first line as `main.rs`, its folder `src` in gray, and the count, `1`. Under it is the error: the message, its source and its link, where it is, `[Ln 10, Col 5]`, and the label. The two rows under the error are the places it points to, in line 9. Clicking a row jumps to it, and the same key closes the panel.

`F8` (`F8` on a Mac too) jumps to the next problem and opens it under its line. From line 4:

```text
cannot assign twice to immutable variable `visits`
cannot assign twice to immutable variablerustcClick for full compiler diagnostic
main.rs(9, 9): first assignment to `visits`
main.rs(9, 9): consider making this binding mutable: `mut `
```

The status bar's position is now `Ln 10, Col 5`, the start of `visits += 1`, and the box under the line has the same message as the hover. `Escape` closes it.

Some mistakes rust-analyzer finds by itself as you type. The rest come from the compiler: rust-analyzer runs `cargo clippy` on the project when it starts and each time a file is saved, and turns what rustc and Clippy print into diagnostics. Clippy is rustc plus extra lints, and [[tooling]] has it in full. rust-analyzer's own default is `cargo check`; the course's setup asks for Clippy, with the setting `rust-analyzer.check.command`. So an underline from rustc changes when you save the file, not as you type.

## Hover and inlay hints

Once rust-analyzer has read the project, `main.rs` shows more than the file holds:

```text
 1  mod shapes;
 2
 3  fn main() {
 4      let width: u32 = 30;
 5      let height: u32 = 50;
 6      let total: u32 = shapes::calc(w: width, h: height);
 7      println!("The area is {total} square pixels.");
 8
 9      let visits: i32 = 0;
10      visits += 1;
11      println!("Visits: {visits}");
12  }
```

The gray text inside the lines is rust-analyzer's, not the file's: **inlay hints**. The file says `let width = 30;`, and `: u32` is the type rustc inferred for `width`: it is passed to `calc`, whose `w` is a `u32`. Nothing says what kind of integer `visits` is, so it gets Rust's default, `i32`; [[common-concepts]] covers the integer types. `w:` and `h:` in the call name the parameter each argument goes to. Above line 3, rust-analyzer also draws **Run** and **Debug**, which the section on running uses.

Point at `calc` in line 6, and a **hover** opens:

```text
editor_tour::shapes
pub fn calc(w: u32, h: u32) -> u32

The area of a rectangle w wide and h high.
```

It says what `calc` is: its module, `editor_tour::shapes`, its signature, and below the line, the doc comment from `shapes.rs`. VS Code shows the doc comment as formatted text, so the backticks around `w` and `h` are gone. `Ctrl+K Ctrl+I` (`Cmd+K Cmd+I` on a Mac) opens the hover of the name the cursor is on, without the mouse. A hover works on anything with a name. On `total`:

```text
let total: u32

size = 4, align = 0x4, no Drop
```

A variable's hover is its type, and the memory a value of it takes: 4 bytes, at an address that is a multiple of 4 (`0x4` is 4 written in hexadecimal), and no `Drop`, which means nothing has to run to clean up when `total` goes away. [[types-and-layout]] covers sizes and alignment, and [[smart-pointers]] covers `Drop`.

```quiz
id: inlay-hint
question: "VS Code shows `let width: u32 = 30;` with `: u32` in gray. What does that line say in the file?"
options:
  - text: "`let width = 30;`"
    correct: true
  - text: "`let width: u32 = 30;`"
    why: "The gray `: u32` is an inlay hint, rust-analyzer's note of the type rustc inferred; `grep` shows the file has no type there."
  - text: Nothing yet, the line has not been saved
    why: "Hints have nothing to do with saving; a file with unsaved changes has a dot on its tab."
explain: The editor draws inlay hints, and they are never written to the file.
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
explain: rustc infers a type from how a value is used. An integer that nothing constrains falls back to `i32`.
```

## Go to definition and back

Click `calc` in line 6 and press `Ctrl+F12` (`Cmd+F12` on a Mac), Go to Definition. VS Code opens `shapes.rs` with the cursor on `calc` in its definition, and the status bar says `Ln 2, Col 8`. `Ctrl`+click on a name does the same (`Cmd`+click on a Mac). The shortcut sheets in this lesson's resources give `F12` for Go to Definition: that is the desktop app's key, and in a browser `F12` belongs to the browser's developer tools.

Go Back takes you back to where you were, on line 6 of `main.rs`: `Alt+Left` on Windows, `Ctrl+Alt+-` on Linux and `Ctrl+-` on a Mac, or the ← at the top of the window. It steps back through every place you jumped from, across files, and the → beside it steps forward again. On Windows, the browser may take `Alt+Left` for its own Back button; the last section says what to do.

## Format on save

Go to Definition left `shapes.rs` open in a tab of its own. Click the tab:

```text
 1  /// The area of a rectangle `w` wide and `h` high.
 2  pub fn calc(w:u32,h:u32)->u32{
 3  w*h }
```

The project wrote it this way on purpose. Press `Ctrl+S` (`Cmd+S` on a Mac):

```text
 1  /// The area of a rectangle `w` wide and `h` high.
 2  pub fn calc(w: u32, h: u32) -> u32 {
 3      w * h
 4  }
```

Before it saves a Rust file, VS Code has rustfmt, Rust's standard formatter, lay it out, through rust-analyzer: a space after each `:` and around `->` and `*`, the body on a line of its own, indented four spaces, and the closing brace on a line by itself. The file on disk is the formatted one:

```console runnable
$ cd ~/lab/editor_tour
$ cat src/shapes.rs
/// The area of a rectangle `w` wide and `h` high.
pub fn calc(w: u32, h: u32) -> u32 {
    w * h
}
```

Every save formats a Rust file: `Ctrl+S`, even on a file with no changes, as here, and the save VS Code makes when you leave a changed file. To format without saving, use Format Document: `Shift+Alt+F` on Windows, `Ctrl+Shift+I` on Linux and `Shift+Option+F` on a Mac. `cargo fmt` in the terminal formats every file in the package the same way, and [[tooling]] shows rustfmt's settings.

```quiz
id: format-on-save
question: "You typed a line in `shapes.rs`, then clicked the terminal without pressing `Ctrl+S`. What is in the file on disk?"
options:
  - text: "Your line, formatted: VS Code saved the file when you left it, and every save formats a Rust file"
    correct: true
  - text: "Your line, as you typed it: only `Ctrl+S` formats"
    why: "Every save formats a Rust file, the one VS Code makes when you leave the file as well as `Ctrl+S`."
  - text: "The file as it was before: nothing saves it until you press `Ctrl+S`"
    why: "VS Code saves a changed file when the editor loses the focus, as it does when you click the terminal."
explain: "The settings are `files.autoSave`, set to `onFocusChange`, and `editor.formatOnSave`. `Ctrl+S` (`Cmd+S` on a Mac) saves and formats too, and Format Document formats without saving."
```

## Every use of a name

Click the `main.rs` tab, click `calc` in line 6, and press `Shift+Alt+F12` (`Shift+Option+F12` on a Mac), Find All References. The **References** view takes the Explorer's place. Click the arrow beside `shapes.rs` to show its line too:

```text
REFERENCES
2 results in 2 files
main.rssrc
shapes::calc(width, height);
shapes.rssrc
pub fn calc(w: u32, h: u32) -> u32 {
```

`2 results in 2 files`: each file with its folder beside it (`main.rs` in `src`), and under it, each line where the name is. One is the call in `main.rs`, the other the definition in `shapes.rs`, formatted since the last section. Clicking a line opens it. The Explorer comes back with its icon, the top one in the bar on the far left.

`Shift+F12` (`Shift+F12` on a Mac too), Go to References, lists the uses in a **peek** view inside the editor instead. Click `visits` in line 9 and press it:

```text
main.rs
~/lab/editor_tour/src
References (3)
let visits = 0;
visits += 1;
Visits: {visits}");
```

The peek's title is the file and its folder, `~` standing for your home folder, `/home/learner`. Then come the three uses, each as the text that starts at it: the declaration, `visits += 1`, and the use inside the `println!` string; rust-analyzer reads format strings too. Clicking a use shows it in the peek, and `Escape` closes the peek.

## Rename

Searching for `calc` and replacing it would also change any other `calc`, inside other words or in other items with the same name, and only in the file you are in. rust-analyzer's rename changes the one function and every use of it, in every file. Click `calc` in line 6 and press `F2` (`F2` on a Mac too), Rename Symbol:

```text
calc
Enter to Rename, Ctrl+Enter to Preview
```

A box opens over the name, with the old name in it, selected. Type `area` over it and press `Enter`. `Ctrl+Enter` would show the changes to approve before making them. Both files change, and VS Code saves the files a rename changes, so the terminal sees them at once:

```console runnable
$ grep -rn -w -E 'calc|area' ~/lab/editor_tour/src
/home/learner/lab/editor_tour/src/shapes.rs:1:/// The area of a rectangle `w` wide and `h` high.
/home/learner/lab/editor_tour/src/shapes.rs:2:pub fn area(w: u32, h: u32) -> u32 {
/home/learner/lab/editor_tour/src/main.rs:6:    let total = shapes::area(width, height);
/home/learner/lab/editor_tour/src/main.rs:7:    println!("The area is {total} square pixels.");
```

`grep -r` looks in every file under `src`, and `-E 'calc|area'` for either word: `calc` is gone from both files. `-w` finds the word `area` in the text of line 7 and the doc comment as well; the rename touched neither, only the function and its call.

## Completion

Completion offers what may come next as you type. Click at the end of line 6, press `Enter` for a new line, and type `let big = total.`:

```text
clamp(…)  (as Ord)  fn(self, Self, Self) -> Self
clone()  (as Clone)  fn(&self) -> Self
into()  (as Into)  fn(self) -> T
max(…)  (as Ord)  fn(self, Self) -> Self
min(…)  (as Ord)  fn(self, Self) -> Self
abs_diff(…)  const fn(self, u32) -> u32
bit_width()  const fn(self) -> u32
count_ones()  (alias popcount, popcnt)  const fn(self) -> u32
count_zeros()  const fn(self) -> u32
div_ceil(…)  const fn(self, u32) -> u32
div_euclid(…)  const fn(self, u32) -> u32
ilog(…)  const fn(self, u32) -> u32
```

After a `.`, the list holds what can follow `total`, a `u32`: its methods, and the methods of the traits it implements. The list above is its first 12 rows; `u32` has many more. Each row is a name, with `(…)` when the method takes arguments and `()` when it takes none, then the trait it comes from, such as `(as Ord)`, and other names it is known by, such as `(alias popcount, popcnt)`, then its signature. `self` is the value before the dot. Type `pow`:

```text
pow(…)  const fn(self, u32) -> u32
is_power_of_two()  const fn(self) -> bool
next_power_of_two()  const fn(self) -> u32
strict_pow(…)  const fn(self, u32) -> u32
checked_pow(…)  const fn(self, u32) -> Option<u32>
wrapping_pow(…)  const fn(self, u32) -> u32
```

The list keeps the names that have the letters you typed, in order, the closest match first. `Ctrl+Space` (`Ctrl+Space` on a Mac too), Trigger Suggest, shows the documentation of the selected entry beside the list, when it is not there already:

```text
const fn(self, u32) -> u32

Raises self to the power of exp, using exponentiation by squaring.

Examples
assert_eq!(2u32.pow(5), 32);
assert_eq!(0_u32.pow(0), 1);
```

`pow` raises the value to a power: `exp` is the name of its `u32` parameter, and `2u32.pow(5)` is 2⁵, 32. The examples come from the standard library's documentation, as the hover's text does. `Tab` or `Enter` takes the selected entry, and `Escape` closes the list. This was only practice: press `Escape`, then `Ctrl+Z` (`Cmd+Z` on a Mac) until the line is gone and the tab has its × back.

## Quick fixes

A **quick fix** is a change rust-analyzer offers to make for you: a fix for an error, or a rewrite of the code. `Ctrl+.` (`Cmd+.` on a Mac) lists the ones for the place the cursor is on, and a light bulb at the start of the line says there are some. Click `visits` in line 10 and press `Ctrl+.`:

```text
Inline
Inline variable
```

One rewrite, Inline variable, under the name of its group, and no fix: the fix changes line 9, where `visits` is declared, and rustc attached it there. `Escape` closes the list. Click `visits` in line 9 and press `Ctrl+.` again:

```text
Quick Fix
consider making this binding mutable: `mut `
Inline
Inline variable
Rewrite
Insert explicit type `i32`
More Actions...
Promote local to constant
```

Four actions now, in groups. Quick Fix holds rustc's own suggestion, the one the hover showed. Inline variable replaces each use of `visits` with its value, Insert explicit type writes the inferred `: i32` into the code, and Promote local to constant turns `visits` into a constant. Choose the fix that adds `mut`, with the mouse, or with the arrow keys and `Enter`.

Line 9 now reads `let mut visits = 0;`, but its tab has a dot: the change is not saved, and the error is still counted in the status bar, as rustc has not seen the change. Press `Ctrl+S`. The error count drops to 0, and the file on disk has the fix:

```console runnable
$ cd ~/lab/editor_tour
$ grep -n visits src/main.rs
9:    let mut visits = 0;
10:    visits += 1;
11:    println!("Visits: {visits}");
```

The program builds and runs now:

```console runnable
$ cargo run -q
The area is 1500 square pixels.
Visits: 1
```

```quiz
id: fix-where
question: "With the cursor on `visits` in line 10, `Ctrl+.` offers no fix that adds `mut`. Why?"
options:
  - text: The fix changes line 9, where `visits` is declared, and `Ctrl+.` lists the actions for the place the cursor is on
    correct: true
  - text: rust-analyzer cannot fix error E0384
    why: It can; on line 9 the fix is in the list.
  - text: The file has to be saved first
    why: Saving changes nothing here. What the list offers depends on where the cursor is.
explain: "The hover over the underline on line 10 names the places rustc's message points to, line 9 among them, and the Problems panel lists them under the error."
```

```quiz
id: rename-not-find-and-replace
question: "A function named `calc` is used in two files. What does `F2` on its name do that Find and Replace does not?"
options:
  - text: "Renames that one item and every use of it, in every file, leaving the same word alone inside other words, in comments and in unrelated items — and saves the files it changed"
    correct: true
  - text: "Renames it in the open file only, which is why the other file still says `calc`"
    why: "Rename follows the item across the project; a search is what is limited to where you point it."
  - text: "Renames the item and leaves the uses for the compiler to flag"
    why: "The uses are changed too, which is the whole point of asking the language server rather than the text."
  - text: "The same thing, with a preview step"
    why: "A preview is available with `Ctrl+Enter`, but the difference is what gets changed, not whether you see it first."
explain: "Because the files are saved, a check in the terminal sees the rename at once — no `Ctrl+S` round trip before building."
```

```quiz
id: keys-the-browser-keeps
question: "In the course's VS Code, which key does the browser take before the editor sees it?"
options:
  - text: "`Ctrl+W`, which closes the browser's tab and VS Code with it — a file is closed with the × on its tab instead"
    correct: true
  - text: "`Ctrl+S`, which the browser uses to save the page"
    why: "Saving works as it does anywhere, and it is the thing to press before a check."
  - text: "`F2`, which the browser keeps for its own search"
    why: "Rename works in the browser."
  - text: "`Ctrl+.`, which the browser uses to zoom"
    why: "Quick fixes work; zoom is on `Ctrl+-` and `Ctrl++`."
explain: "`Ctrl+N` and, in one browser, `Ctrl+Shift+P` go the same way. `F1` opens the Command Palette in every browser, which is why it is the one worth remembering."
```

## Run and debug

Above `fn main()`, rust-analyzer draws two links, called **lenses**:

```text
▶︎ Run
 |
⚙︎ Debug
```

VS Code draws them on one line, `▶︎ Run | ⚙︎ Debug`. Click **Run**. VS Code runs the program as a **task**, in a terminal in the panel at the bottom:

```text
 *  Executing task: cargo run --package editor_tour --bin editor_tour

   Compiling editor_tour v0.1.0 (/home/learner/lab/editor_tour)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.68s
     Running `target/debug/editor_tour`
The area is 1500 square pixels.
Visits: 1
 *  Terminal will be reused by tasks, press any key to close it.
```

The first line is the command the lens runs: `cargo run`, with the package and the program to run named, which matters in a project with several of each. Then come Cargo's lines and the program's output. The last line says the terminal stays open, for the next task to use, and that a key closes it.

A **breakpoint** stops the program at a line, before the line runs. Click `visits` in line 10 and press `F9` (`F9` on a Mac too), or click to the left of the line number: a red dot marks the line. Then click **Debug**. rust-analyzer builds the program, and CodeLLDB starts it under the LLDB debugger and stops at line 10. The **Run and Debug** view opens on the left, and its **Variables** part shows the variables in scope:

```text
Local
width =
30
height =
50
total =
1500
visits =
0
Static
Global
Registers
```

VS Code draws each variable on one line, such as `width = 30`. Local holds `main`'s variables, and `visits` is still `0`, as line 10 has not run yet. Static, Global and Registers are CodeLLDB's other lists, closed: the program's statics, its globals, and the processor's registers. Below Variables is the **Call Stack**:

```text
CALL STACK
Paused on breakpoint
editor_tour::main
main.rs
10:5
<fn() as core::ops::function::FnOnce<()>>::call_once
function.rs
250:5
std::sys::backtrace::__rust_begin_short_backtrace::<fn(), ()>
backtrace.rs
166:18
std::rt::lang_start::<()>::{closure#0}
rt.rs
206:18
Show 9 More: disassembly
std::rt::lang_start::<()>
rt.rs
205:5
Show 4 More: disassembly
```

The program is paused at the breakpoint, and each function that is running has an entry: its name, its file, and the line and column it is at. The top one is `editor_tour::main`, at line 10, column 5 of `main.rs`. Under it are the standard library's functions that called `main`: `call_once` in `function.rs`, then `__rust_begin_short_backtrace` and `lang_start`, which Rust runs before `main`. Show 9 More and Show 4 More fold away the functions that have no source to show, only machine code. A toolbar with the debugger's commands appears at the top of the window. Point at each button for its name and key:

```text
Continue (F5)
Step Over (F10)
Step Into (F11)
Step Out (Shift+F11)
Restart (Ctrl+Shift+F5)
Stop (Shift+F5)
[Alt] Disconnect (Shift+F5)
More...
```

Continue runs on to the next breakpoint, or to the end. Step Over runs the current line, Step Into goes into the function the line calls, and Step Out runs to the end of the current function. Restart starts the session again, and Stop ends it; while you hold `Alt`, the Stop button shows Disconnect. `F5`, `F10`, `F11` and `Shift+F5` are the same on every system. Press `F10` to step over line 10:

```text
Local
width =
30
height =
50
total =
1500
visits =
1
Static
Global
Registers
```

`visits` is `1` now. Press `F5` to continue: the program runs to its end, and the session stops. The **Debug Console**, in the panel, has the debugger's own messages:

```text
Console is in 'commands' mode, prefix expressions with '?'.

Loading Rust formatters from /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/etc

Launching: /home/learner/lab/editor_tour/target/debug/editor_tour

Launched process 21896 from '/home/learner/lab/editor_tour/target/debug/editor_tour'

Process exited with code 0.
```

The first line is about typing in the console. As CodeLLDB's manual says, "Input is treated as LLDB commands by default. To evaluate an expression instead, prefix it with ?". Then LLDB loads the toolchain's formatters, which show Rust's values, such as a `String`, in a form you can read. The program it launched has a process ID, a different number each time, and it exited with code 0, success. The program's own two lines went to a terminal of its own, in the panel: CodeLLDB runs a program in VS Code's terminal unless told otherwise. `F9` on line 10 again removes the breakpoint. The Debugging lesson in [[tooling]] debugs from the terminal too, with rust-gdb and rust-lldb.

## Quick Open and the Command Palette

`Ctrl+P` (`Cmd+P` on a Mac), Quick Open, opens a file by a part of its name. Type `shapes`:

```text
shapes.rssrc  recently opened
```

`shapes.rs`, its folder `src` beside it, among the files you opened recently, and `Enter` opens it. The box at the top of the window, with the folder's name in it, opens Quick Open too. It lists the project's files, but not what `.gitignore` names. Type `editor_tour`, the name of the program the Run lens built in `target/debug/`:

```text
No matching results
```

The `.gitignore` that `cargo new` wrote names `/target`. In `main.rs`, `@` lists the items in the file:

```text
 shapes  symbols (2)
 main
```

The module `shapes` and the function `main`; `symbols (2)`, at the right of the first row, labels the group. Typing after `@` narrows the list, and `Enter` jumps to the item.

`>` turns Quick Open into the **Command Palette**, which runs any command by its name. `Ctrl+Shift+P` (`Shift+Cmd+P` on a Mac) opens it with the `>` typed, and so does `F1`. Type `>format`:

```text
File: Save without Formatting  Ctrl  +  K  S
Format Document  Ctrl  +  Shift  +  I
LLDB: Display Format...
```

Each command comes with its key, when it has one, as VS Code shows it on Linux: Save without Formatting saves the file as it is, and Format Document formats it without saving. LLDB: Display Format... is CodeLLDB's, for how the debugger shows numbers. Every command in the lesson is in the palette, so a key you forget is a name away. The keys:

| Command | Windows | Linux | Mac |
|---|---|---|---|
| Go to File... (Quick Open) | `Ctrl+P` | `Ctrl+P` | `Cmd+P` |
| Show All Commands (the Command Palette) | `Ctrl+Shift+P` | `Ctrl+Shift+P` | `Shift+Cmd+P` |
| Show or Focus Hover | `Ctrl+K Ctrl+I` | `Ctrl+K Ctrl+I` | `Cmd+K Cmd+I` |
| Go to Definition | `Ctrl+F12` | `Ctrl+F12` | `Cmd+F12` |
| Go Back | `Alt+Left` | `Ctrl+Alt+-` | `Ctrl+-` |
| Go to References | `Shift+F12` | `Shift+F12` | `Shift+F12` |
| References: Find All References | `Shift+Alt+F12` | `Shift+Alt+F12` | `Shift+Option+F12` |
| Rename Symbol | `F2` | `F2` | `F2` |
| Trigger Suggest | `Ctrl+Space` | `Ctrl+Space` | `Ctrl+Space` |
| Quick Fix... | `Ctrl+.` | `Ctrl+.` | `Cmd+.` |
| Go to Next Problem in Files | `F8` | `F8` | `F8` |
| View: Toggle Problems | `Ctrl+Shift+M` | `Ctrl+Shift+M` | `Shift+Cmd+M` |
| Format Document | `Shift+Alt+F` | `Ctrl+Shift+I` | `Shift+Option+F` |
| File: Save | `Ctrl+S` | `Ctrl+S` | `Cmd+S` |
| View: Toggle Terminal | ``Ctrl+` `` | ``Ctrl+` `` | ``Ctrl+` `` |
| Debug: Toggle Breakpoint | `F9` | `F9` | `F9` |
| Debug: Start Debugging, Debug: Continue | `F5` | `F5` | `F5` |
| Debug: Step Over | `F10` | `F10` | `F10` |
| Debug: Step Into | `F11` | `F11` | `F11` |
| Debug: Stop | `Shift+F5` | `Shift+F5` | `Shift+F5` |

On a Mac, VS Code writes these keys with symbols: `⌘` is Cmd, `⇧` Shift, `⌥` Option and `⌃` Ctrl.

## Keys the browser keeps

The course's VS Code runs in a browser, and "Certain keyboard shortcuts may also work differently in the web", as the VS Code for the Web page says. The browser acts on some keys before the page sees them:

- **Closing a file.** VS Code's key is `Ctrl+F4` on Windows, `Ctrl+W` on Linux and `Cmd+W` on a Mac, and all three close the browser's tab instead, VS Code with it. Close a file with the × on its tab, or with View: Close Editor in the Command Palette.
- **A new file.** `Ctrl+N` (`Cmd+N` on a Mac) opens a new browser window. VS Code's key for a new file is `Ctrl+K N` on Windows, `Ctrl+Alt+N` on Linux and `Option+Cmd+N` on a Mac.
- **Go Back on Windows.** The page says `Alt+Left` and `Alt+Right` "may incorrectly trigger tab history navigation": the browser goes back a page, here in the course. Use the ← and → at the top of VS Code's window.
- **The Command Palette in Firefox.** `Ctrl+Shift+P` "won't launch the Command Palette in Firefox", which keeps it for a private window. `F1` opens the palette in every browser.

```mistakes Common mistakes
- **Checking work you have not saved.** A check reads the files on disk. Press `Ctrl+S` (`Cmd+S` on a Mac) before **Check**: a dot on a tab marks a file with changes not yet saved.
- **Pressing `Ctrl+W` (`Cmd+W` on a Mac) to close a file.** The browser closes its own tab, and VS Code with it. Close a file with the × on its tab.
- **Renaming with Find and Replace.** It changes the name inside other words, and in other items with the same name. `F2` renames the one item, everywhere.
- **Looking for the fix on the error's line.** rustc attaches a fix to the place it changes, often another line. The hover and the Problems panel list those places, and `Ctrl+.` there offers the fix.
- **Waiting on an underline that is out of date.** rustc's and Clippy's diagnostics change after a save: press `Ctrl+S`, or leave the file.
- **Pressing `Alt+Left` on Windows to go back.** The browser may go back a page instead. Use the ← at the top of VS Code's window.
```

## Practice

Each task has an **Open in the editor** button, which opens VS Code on `~/lab/editor_tour`.

```task
id: rename-calc
title: Rename a function
goal: |
  In `~/lab/editor_tour`, rename the function `calc` in `src/shapes.rs` to `area` with rust-analyzer's rename, so that its call in `src/main.rs` changes with it.
hints:
  - "Click `calc`, in either file, and press `F2`."
  - "Type `area` over the selected name and press `Enter`: rust-analyzer changes both files, and VS Code saves them."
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
  # In the editor: click calc, F2, type area, Enter.
  # The same change from the terminal:
  cd /home/learner/lab/editor_tour
  sed -i 's/\bcalc\b/area/' src/shapes.rs src/main.rs
```

```task
id: make-visits-mutable
title: Fix the error with a quick fix
goal: |
  `~/lab/editor_tour` does not build: `visits` is assigned twice but is not mutable. Fix it with the quick fix rust-analyzer offers, so that the program prints both of its lines.
hints:
  - "The fix is offered on line 9, where `visits` is declared: click `visits` there and press `Ctrl+.` (`Cmd+.` on a Mac)."
  - "Pick the fix that adds `mut` to the declaration, with the mouse or with the arrow keys and `Enter`, then save the file with `Ctrl+S` (`Cmd+S` on a Mac)."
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
  # In the editor: click visits in line 9, Ctrl+., the fix that adds mut, Ctrl+S.
  # The same change from the terminal:
  cd /home/learner/lab/editor_tour
  sed -i 's/let visits/let mut visits/' src/main.rs
  cargo run
```

```task
id: format-shapes
title: Format on save
goal: |
  Format the code in `~/lab/editor_tour` the way rustfmt does: open `src/shapes.rs` in the editor and save it with `Ctrl+S` (`Cmd+S` on a Mac).
hints:
  - "`Ctrl+P` (`Cmd+P` on a Mac), then type `shapes` and press `Enter`, opens the file."
  - "`Ctrl+S` formats the file and saves it, even when it has no changes: the function's last line becomes a lone `}`."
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
  # In the editor: open src/shapes.rs, then Ctrl+S.
  # The same from the terminal, for every file in the package:
  cd /home/learner/lab/editor_tour
  cargo fmt
```
