---
id: the-editor
title: The editor
summary: "The sandbox ships VS Code with clangd, a language server that compiles your C as you type. Use it for inline diagnostics, go to definition, rename across a file, and one-keystroke formatting."
minutes: 12
objectives:
  - Say what clangd does and why its diagnostics match the compiler's
  - Use go to definition, rename and format in the sandbox editor
  - Read the same clangd engine from the command line with clang and clang-format
sources:
  - title: "Clang: ClangFormat"
    url: https://clang.llvm.org/docs/ClangFormat.html
  - title: "Clang: JSON Compilation Database Format Specification"
    url: https://clang.llvm.org/docs/JSONCompilationDatabase.html
resources:
  - title: "clangd"
    url: https://clangd.llvm.org/
    kind: tool
    note: "The language server itself: what it indexes, and the editor features it drives."
  - title: "GCC: Options to Request or Suppress Warnings"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
    kind: docs
    note: The warnings clangd surfaces inline are the compiler's; this is the list it draws from.
---

So far you have read the compiler at a prompt. Most of the time you will read it inside
an editor, which runs the same analysis as you type and shows it where you are
looking. The sandbox has **VS Code** with **clangd**, a **language server**: a program
that parses and compiles your C in the background and answers the editor's questions
about it, such as where a name is defined or what is wrong on this line. This lesson is
about using it well, and about seeing that it is the same compiler underneath, not a
separate opinion.

This is a reading lesson. VS Code cannot be captured the way a terminal can, so the
work is a checklist you tick off in the editor, and the command-line captures below
show you the engine that drives each feature.

## clangd is the compiler, watching

clangd is built from the same Clang you ran in the last lesson. When it underlines a
line in red, it is because Clang would report an error there. You can see exactly what
it surfaces by asking Clang for diagnostics without building anything, with
`-fsyntax-only`:

```console
$ clang -fsyntax-only -Wall diag.c
diag.c:5:21: error: use of undeclared identifier 'notdeclared'
    5 |     total = total + notdeclared;
      |                     ^~~~~~~~~~~
1 error generated.
```

That is the red squiggle under `notdeclared` in the editor, with the same message in
the hover. Because clangd and the build use the same compiler, the editor rarely lies:
if it is clean in clangd, it almost always compiles. The one thing clangd has to guess
is your build flags. For a single file it assumes sensible defaults; for a real project
you give it a `compile_commands.json` so it uses each file's exact flags, which a later
module sets up.

The editor turns the same engine into four everyday moves:

- **Diagnostics**: errors and warnings underlined as you type, before you build.
- **Go to definition**: jump from a name to where it is defined, even across files.
- **Rename**: change a name everywhere it is used, by meaning rather than by text.
- **Format**: lay the code out to a consistent style on command.

Rename is worth a word, because it is not search-and-replace. clangd knows which `count`
is which, so renaming the `count` in one function leaves a `count` in another function
alone. It changes the symbol, not the letters.

## Formatting is clang-format

The editor's "Format Document" runs **clang-format**, which rewrites spacing, indentation
and braces to one style without changing what the code does. Here is a cramped file and
what clang-format makes of it:

```console
$ cat messy.c
#include <stdio.h>
int main(void){int sum=0;for(int i=0;i<5;i++){sum=sum+i;}printf("sum %d\n",sum);return 0;}
$ clang-format messy.c
#include <stdio.h>
int main(void) {
  int sum = 0;
  for (int i = 0; i < 5; i++) {
    sum = sum + i;
  }
  printf("sum %d\n", sum);
  return 0;
}
```

Same program, laid out so a human can read it. In the editor this happens on a
keystroke, and you can set it to run every time you save, so you never think about
spacing again. The captured output is from the command-line tool, but the editor calls
the very same one.

## Go to definition, in the sandbox

The sandbox editor opens on a task's folder through the **Open in the editor** button
that appears on any task with a `folder`. Open the project from the previous lesson, put
the cursor on a call to `printf`, and go to definition: the editor opens `stdio.h` at
the line that declares it. That is clangd following the same include the compiler
follows, from your call to the header that gives `printf` meaning. The next lesson,
where a program spans several files, is where go to definition and rename start to save
real time.

```quiz
id: clangd-is-clang
question: Why do clangd's inline errors usually match what the compiler reports?
options:
  - text: clangd is built from the same Clang, so it runs the same analysis as a build.
    correct: true
    why: The language server and the compiler share a front end, so their diagnostics agree.
  - text: clangd downloads the errors from a server as you type.
    why: It analyzes locally with Clang; nothing is fetched.
  - text: clangd only checks style, and the compiler checks correctness.
    why: clangd reports the compiler's own errors and warnings, not just style.
  - text: The editor guesses errors from patterns in the text.
    why: It compiles the code with Clang rather than pattern-matching the text.
explain: "clangd is Clang watching your file. The one thing it guesses is the build flags, which a `compile_commands.json` makes exact."
```

```quiz
id: rename-not-replace
question: "You rename one function's `count` with the editor's rename. Why is it safer than find-and-replace on the text `count`?"
options:
  - text: Rename changes only that symbol; a `count` in another scope is a different symbol and is left alone.
    correct: true
    why: clangd resolves which declaration each use refers to, so it renames by meaning, not by spelling.
  - text: Rename also reformats the file.
    why: Renaming changes a name; formatting is a separate command.
  - text: Find-and-replace cannot match whole words.
    why: Even whole-word replace would hit an unrelated `count` elsewhere; rename understands scope.
  - text: Rename edits are faster to type.
    why: "The real difference is correctness: rename understands which `count` is which."
explain: "A language server works on symbols. That is why rename, go to definition and find-all-references are reliable where text search is not."
```

```quiz
id: format-meaning
question: What does running clang-format on a file change?
options:
  - text: Its layout only, spacing, indentation and braces, never what the program does.
    correct: true
    why: Formatting is a pure rewrite of whitespace and brace placement; behavior is untouched.
  - text: It fixes warnings by editing the logic.
    why: It does not change logic; warnings are a separate matter for the compiler.
  - text: It renames variables to a standard scheme.
    why: It does not touch names, only layout.
  - text: It removes unused code.
    why: It reformats; it does not add or delete statements.
explain: "clang-format gives a project one consistent style so diffs show real changes, not spacing arguments."
```

## Set yourself up in the editor

```checklist
id: editor-tour
title: Try each feature once
intro: |
  Open the sandbox editor on a project you already have, such as
  `~/lab/getting-started/receipt` from the last lesson, and do each of these once. They
  are the moves you will use every day in the rest of the course.
items:
  - id: open
    text: Open a project folder in the editor (the **Open in the editor** button on any task opens its folder).
  - id: diagnostic
    text: Type a deliberate error, such as using a name you never declared, and watch clangd underline it and show the message on hover.
  - id: goto
    text: Put the cursor on a `printf` call and use **Go to Definition** to jump into `<stdio.h>`.
  - id: rename
    text: Rename a variable with the editor's **Rename Symbol**, and see every use in the file change at once.
  - id: format
    text: Run **Format Document** on a cramped file and watch clang-format lay it out.
```
