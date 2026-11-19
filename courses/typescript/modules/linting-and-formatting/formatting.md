---
id: formatting
title: "Formatting"
summary: "Formatting is the mechanical rewriting of whitespace, quotes and semicolons into one canonical shape, and it is a different job from linting. A formatter never asks whether your code is correct, only whether it is laid out the agreed way, and it fixes the layout without discussion. This lesson formats TypeScript with Biome, a fast formatter and linter that needs almost no configuration. It reads the diff that Biome reports, applies it with `--write` and runs `biome check` for formatting and lint together. It also draws the line that this module keeps drawing. The formatter owns layout, the linter owns correctness, and no rule belongs to both."
minutes: 23
objectives:
  - "Separate formatting from linting as two distinct jobs"
  - "Format a file with Biome and read its diff output"
  - "Apply fixes with `biome format --write`"
  - "Run `biome check` for formatting and lint together, and tell safe fixes from unsafe ones"
  - "Explain why a formatter ends style arguments"
sources:
  - title: "Biome: Formatter"
    url: https://biomejs.dev/formatter/
  - title: "Biome: Getting Started"
    url: https://biomejs.dev/guides/getting-started/
  - title: "Prettier: What is Prettier?"
    url: https://prettier.io/docs/en/index.html
resources:
  - title: "Biome: biome check"
    url: https://biomejs.dev/reference/cli/#biome-check
    kind: docs
    note: "The command that runs the formatter and the linter together and can apply both sets of fixes, with the flags that control what it writes."
  - title: "Biome vs Prettier differences"
    url: https://biomejs.dev/formatter/differences-with-prettier/
    kind: reference
    note: "Where the output of Biome differs from Prettier on purpose, which matters if you move a codebase from one to the other and want to understand the churn."
---

## Formatting is not linting

A linter asks whether your code is *right*. Is this promise handled, is this variable used, is this comparison meaningful? A formatter asks something far narrower, whether the code is laid out the canonical way, and if it is not, the formatter rewrites it. Tabs or spaces, single or double quotes, trailing commas, where a long call wraps, a formatter has one answer for each and applies it mechanically. Nothing in layout is right or wrong, so the only goal is consistency.

Keeping the two jobs apart is the whole lesson. If you make the linter enforce indentation, every reformat becomes a lint failure, and you fight two tools that disagree. The rule that has held up across the ecosystem is simple. The formatter owns layout, the linter owns correctness, and they never police the same thing. The recommended rule sets earlier in this module are where the correctness rules live, and layout lives here.

The two common formatters are Prettier, the long-established standard, and Biome, a newer toolchain written in Rust that formats and lints, fast and with almost no configuration. This sandbox has Biome 2.6.6 installed as the `biome` command. The ideas are the same whichever you use, and the resources compare the two.

```quiz
id: lf-format-vs-lint
question: "Why keep formatting rules out of the linter?"
options:
  - text: "Formatting is mechanical layout with one canonical answer, because mixing it into lint makes the two tools fight and turns every reformat into a lint failure"
    correct: true
  - "Linters are too slow to check formatting, because layout rules run on every character"
  - "Formatting cannot be automated, because a person has to choose the layout"
  - "ESLint has no rules about whitespace, because it reads only the syntax tree"
explain: "A formatter rewrites layout the same way every time, and a linter judges correctness. If both touch whitespace, they disagree, and you fix the same thing twice. Let the formatter own layout and the linter own correctness."
```

## Formatting a file

This file was formatted by hand, badly. The indentation is inconsistent, a double space sits after `return`, the string uses single quotes, no statement ends in a semicolon and the operators have no spaces around them.

```console
$ cd ~/lab/linting-and-formatting/fmt

$ cat money.ts
export function format(cents:number){
    const dollars = cents/100
        return  '$'+dollars.toFixed(2)
}

console.log(format(1999))
```

Run `biome format` on it. By default, Biome does not change the file. It prints what the formatted version would be, as a diff.

```console
$ biome format money.ts
money.ts format ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  × Formatter would have printed the following content:

    1   │ - export·function·format(cents:number){
    2   │ - ····const·dollars·=·cents/100
    3   │ - ········return··'$'+dollars.toFixed(2)
      1 │ + export·function·format(cents:·number)·{
      2 │ + → const·dollars·=·cents·/·100;
      3 │ + → return·"$"·+·dollars.toFixed(2);
    4 4 │   }
    5 5 │
    6   │ - console.log(format(1999))
      6 │ + console.log(format(1999));
    7 7 │


Checked 1 file in 537µs. No fixes applied.
Found 1 error.
format ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  × Some errors were emitted while running checks.

$ echo $?
1
```

The header names the file and the kind of finding, `format`. The `×` marks an error, and the diff under it has two number columns. The left column is the line number in your file, and the right column is the line number in the formatted version. A `-` line exists only in your file, a `+` line only in the formatted one, and a line with both numbers is the same in both. In the diff text, a `·` marks a space and a `→` marks a tab, so you can see exactly what happens to the whitespace.

Read what it decided. It adds a space after the `:` of the parameter type and spaces around `/` and `+`, indents with a tab, switches to double quotes and ends every statement with a semicolon. Those are the defaults of Biome. Lines 4, 5 and 7, the closing brace and the two blank lines, already match.

The summary says that Biome checked one file, in a time that varies from run to run, and applied nothing, because plain `format` only reports. `Found 1 error` counts the unformatted file as an error, the closing block repeats that the run failed, and the exit status is `1`. That makes plain `biome format` usable as a CI check that fails when someone forgot to format.

## Applying the fix

Add `--write`, and Biome rewrites the file in place.

```console
$ biome format --write money.ts
Formatted 1 file in 628µs. Fixed 1 file.
$ echo $?
0
```

`Fixed 1 file` counts the files that changed, and the exit status is `0`. The file is now in the canonical shape.

```console
$ cat money.ts
export function format(cents: number) {
	const dollars = cents / 100;
	return "$" + dollars.toFixed(2);
}

console.log(format(1999));
```

Run the formatter again, and it has nothing to do.

```console
$ biome format money.ts
Checked 1 file in 504µs. No fixes applied.
$ echo $?
0
```

No diff and no error count, just the summary, and the exit status is `0`. The workflow is to run `--write` on save in your editor, which the last lesson of this module sets up, or before a commit, so the file is always in the one agreed shape. Nobody reviews whitespace in a pull request again, because there is never any whitespace to review.

The defaults are a starting point. A `biome.json` file at the root of the project changes them once for every file. This one asks for spaces, single quotes and semicolons only where JavaScript needs them.

```text
{
  "formatter": { "indentStyle": "space" },
  "javascript": { "formatter": { "quoteStyle": "single", "semicolons": "asNeeded" } }
}
```

With it in place, `biome format --write money.ts` indents with two spaces and writes `return '$' + dollars.toFixed(2)` with no semicolon.

## check: formatting and lint together

Biome is also a linter, and `biome check` runs both at once, the formatter and the lint rules of Biome. On the messy file, it reports a lint finding next to the formatting diff.

```console
$ biome check money.ts
money.ts:3:17 lint/style/useTemplate  FIXABLE  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  i Template literals are preferred over string concatenation.

    1 │ export function format(cents:number){
    2 │     const dollars = cents/100
  > 3 │         return  '$'+dollars.toFixed(2)
      │                 ^^^^^^^^^^^^^^^^^^^^^^
    4 │ }
    5 │

  i Template literals are easier to read than a chain of + operators and quotes, and they avoid mistakes with spaces and escaped quotes.

  i Unsafe fix: Use a template literal.

    1 1 │   export function format(cents:number){
    2 2 │       const dollars = cents/100
    3   │ - ········return··'$'+dollars.toFixed(2)
      3 │ + ········return··`$${dollars.toFixed(2)}`
    4 4 │   }
    5 5 │


money.ts format ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
…
Checked 1 file in 3ms. No fixes applied.
Found 1 error.
Found 1 info.
check ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  × Some errors were emitted while running checks.

$ echo $?
1
```

The first block is the lint finding. Its header gives the file, line and column, `3:17`, and the rule, `lint/style/useTemplate`, which lives in the `style` group of Biome. `FIXABLE` means that the rule knows how to rewrite the code. The `i` marks the severity *info*, which is lower than an error, so this finding alone would not fail the run. The code frame shows the line with a `>` and underlines the concatenation with `^`. The second `i` line explains the rule, and the third offers the fix as a diff, labeled *unsafe*. Biome calls a fix unsafe when it could change what the code does, so it never applies one without being told.

The second block is the same formatting diff that `biome format` printed, trimmed here. The summary then counts both kinds of finding, one error from the formatter and one info from the linter. The formatting error is what makes the exit status `1`.

`useTemplate` is a judgment about style, not about layout, so it belongs to the linter of Biome, not to its formatter. Add `--write` to `check`, and Biome applies the formatting and every safe fix, but it skips the unsafe one and says so.

```console
$ biome check --write money.ts
money.ts:3:9 lint/style/useTemplate  FIXABLE  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
…
Skipped 1 suggested fixes.
If you wish to apply the suggested (unsafe) fixes, use the command biome check --write --unsafe

Checked 1 file in 1649µs. Fixed 1 file.
Found 1 info.
$ echo $?
0
```

The file is formatted now, so the finding moved to `3:9`, the position of the string in the new layout, and the trimmed block is the same finding again. `Skipped 1 suggested fixes` counts the unsafe fix that it left alone, and the next line names the flag that would apply it. `Fixed 1 file` is the formatting, and the run exits with `0`, because an info finding does not fail it. Run `biome check --write --unsafe money.ts`, and line 3 becomes ``return `$${dollars.toFixed(2)}`;``.

You can run Biome for formatting and still use `typescript-eslint` for the type-aware rules that Biome does not have, or lean on Biome for both, and teams do both. What you do not do is let ESLint and Biome both rewrite layout. Pick one formatter.

```mistakes
- **Letting two tools format the same files.** If ESLint with a formatting plugin and Biome both rewrite layout, they disagree and undo each other. Choose one formatter, and keep the linter out of whitespace.
- **Running `biome format` and expecting the file to change.** Plain `format` only reports the diff and exits with `1`. You need `--write` to rewrite the file, and without it, nothing is saved.
- **Arguing about the defaults of Biome in review.** A formatter exists to end the argument. If the team wants spaces instead of tabs, set it once in `biome.json` and move on rather than argue it file by file.
- **Confusing `biome check` with `biome format`.** `check` runs the linter and the formatter, and `format` handles only layout. If you want the lint findings of Biome too, run `check`.
- **Expecting `biome check --write` to apply every fix.** It applies only safe fixes and prints `Skipped 1 suggested fixes` for the rest. Read the unsafe ones, then add `--unsafe` if you want them.
```

## Practice

```task
id: lf-format-write
title: Format a messy file with Biome
goal: |
  Work in `~/lab/linting-and-formatting/fmt`. The setup writes a deliberately messy `rate.ts`. Run `biome format --write rate.ts` to reformat it in place, then confirm that a second `biome format rate.ts` reports nothing left to fix.

  One check formats the file, runs `biome format rate.ts` again, looks for `No fixes applied`, and prints `clean`. The last looks for `console.log(rate(100));` with its semicolon in the file, and must print exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/fmt
  cd /home/learner/lab/linting-and-formatting/fmt
  printf 'export function rate(n:number){\n    return  n*0.2\n}\n\nconsole.log(rate(100))\n' > rate.ts
hints:
  - 'Run `biome format --write rate.ts` to apply the formatting.'
  - 'Then `biome format rate.ts` should find nothing to change.'
  - 'Biome uses tabs, double quotes and semicolons by default.'
checks:
  - name: After writing, the file is already formatted
    run: 'cd /home/learner/lab/linting-and-formatting/fmt && biome format --write rate.ts >/dev/null 2>&1 && biome format rate.ts 2>&1 | grep -q "No fixes applied" && echo clean'
    expect: clean
  - name: The formatted file uses double quotes and a semicolon
    run: 'cd /home/learner/lab/linting-and-formatting/fmt && grep -q "console.log(rate(100));" rate.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/linting-and-formatting/fmt
  biome format --write rate.ts
  cat rate.ts
  biome format rate.ts
```
