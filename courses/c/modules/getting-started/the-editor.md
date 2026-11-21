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
    note: The warnings clangd shows inline are the compiler's, and this is the list they come from.
---

So far you have read the compiler at a prompt. Most of the time you will read it inside
an editor, which runs the same analysis as you type and shows the result where you are
looking. The sandbox has VS Code with clangd, a *language server*. A language server is
a program that parses and compiles your C in the background and answers the editor's
questions about it, such as where a name is defined or what is wrong on a line. This
lesson is about using it well, and about seeing that it is the same compiler underneath.

This is a reading lesson. VS Code cannot be captured the way a terminal can, so the
work is a checklist you tick off in the editor, and the command-line output below shows
the engine behind each feature.

## clangd is the compiler, watching

clangd is built from the same Clang you ran in the last lesson, version 21.1.8 in the
sandbox. When it underlines a line in red, it is because Clang would report an error
there. You can see what it will show by asking Clang for diagnostics without building
anything, with `-fsyntax-only`:

```console
$ clang -fsyntax-only -Wall diag.c
diag.c:5:21: error: use of undeclared identifier 'notdeclared'
    5 |     total = total + notdeclared;
      |                     ^~~~~~~~~~~
1 error generated.
```

In the editor, that is the red squiggle under `notdeclared`, with the same message when
you hover over it. Because clangd and the build use the same compiler, the editor is
rarely wrong, and code that is clean in clangd almost always compiles. The one thing
clangd cannot know is your build flags. For a file with no build information, the
sandbox's editor settings give it the course's flags, `-std=c23 -Wall -Wextra`, so the
editor reads your code as C23 and shows the same warnings as the graders. For a real
project you give clangd a `compile_commands.json`, which lists each file's exact flags,
and a later module sets one up.

The editor turns the same engine into four everyday moves:

- Diagnostics: errors and warnings underlined as you type, before you build.
- Go to definition: a jump from a name to where it is defined, even across files.
- Rename: a change of a name everywhere it is used, by meaning rather than by text.
- Format: a consistent layout for the code, on command.

Rename needs a closer look, because it is not search-and-replace. clangd knows which
`count` is which, so renaming the `count` in one function leaves a `count` in another
function alone. It renames the variable you pointed at, wherever it is used.

## Formatting is clang-format

The editor's **Format Document** formats C through clangd, with the same engine and the
same default style as the `clang-format` command. It rewrites spacing, indentation and
braces to one style without changing what the code does. Here is a cramped file and
what `clang-format` makes of it:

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

It is the same program, laid out so that a person can read it. In the editor this
happens on a keystroke, and you can set it to run every time you save, so you never
think about spacing again.

## Go to definition, in the sandbox

The sandbox editor opens on a task's folder through the **Open in the editor** button,
which appears on every task that has a folder. Open the project from the previous
lesson, put the cursor on a call to `printf`, and go to its definition. The editor opens
`stdio.h` at the line that declares `printf`. That is clangd following the same include
the compiler follows, from your call to the header that declares the function. In the
next lesson a program spans several files, and that is where go to definition and
rename start to save real time.

```quiz
id: clangd-is-clang
question: Why do clangd's inline errors usually match what the compiler reports?
options:
  - text: clangd is built from the same Clang, so it runs the same analysis as a build.
    correct: true
    why: The language server and the compiler share a front end, so their diagnostics agree.
  - text: clangd downloads the errors from a server as you type.
    why: It analyzes the code locally with Clang, and nothing is fetched.
  - text: clangd only checks style, and the compiler checks correctness.
    why: clangd reports the compiler's own errors and warnings, not only style.
  - text: The editor guesses errors from patterns in the text.
    why: It compiles the code with Clang rather than pattern-matching the text.
explain: "clangd is Clang watching your file. The one thing it cannot know is the build flags, which the sandbox's settings or a `compile_commands.json` supply."
```

```quiz
id: rename-not-replace
question: "You rename one function's `count` with the editor's rename. Why is it safer than find-and-replace on the text `count`?"
options:
  - text: Rename changes only that symbol, and a `count` in another scope is a different symbol, so it is left alone.
    correct: true
    why: clangd works out which declaration each use refers to, so it renames by meaning, not by spelling.
  - text: Rename also reformats the file.
    why: Renaming changes a name, and formatting is a separate command.
  - text: Find-and-replace cannot match whole words.
    why: Even a whole-word replace would hit an unrelated `count` elsewhere. Rename understands scope.
  - text: Rename edits are faster to type.
    why: "The difference is correctness, because rename understands which `count` is which."
explain: "A language server works on symbols. That is why rename, go to definition and find-all-references are reliable where text search is not."
```

```quiz
id: format-meaning
question: What does running clang-format on a file change?
options:
  - text: Its layout only, meaning spacing, indentation and braces, never what the program does.
    correct: true
    why: Formatting rewrites only whitespace and brace placement, so the behavior is untouched.
  - text: It fixes warnings by editing the logic.
    why: It does not change logic, and warnings are a separate matter for the compiler.
  - text: It renames variables to a standard scheme.
    why: It does not touch names, only layout.
  - text: It removes unused code.
    why: It reformats, and it does not add or delete statements.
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
    text: Run **Format Document** on a cramped file and watch clangd lay it out.
```
