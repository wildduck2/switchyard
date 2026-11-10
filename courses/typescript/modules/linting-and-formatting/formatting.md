---
id: formatting
title: "Formatting"
summary: "Formatting is the mechanical rewriting of whitespace, quotes, and semicolons into one canonical shape, and it is a different job from linting: a formatter never asks whether your code is correct, only whether it is laid out the agreed way, and it fixes it without discussion. This lesson formats TypeScript with Biome — a fast, zero-config formatter and linter — watching it rewrite a messy file, report the diff with `check`, and apply it with `--write`, and it draws the line this module keeps insisting on: let the formatter own layout and the linter own correctness, never both the same rule."
minutes: 23
objectives:
  - "Separate formatting from linting as two distinct jobs"
  - "Format a file with Biome and read its diff output"
  - "Apply fixes with `biome format --write`"
  - "Run `biome check` for formatting and lint together"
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
    note: "The one command that runs the formatter and the linter together and can apply both sets of fixes, with the flags that control what it writes."
  - title: "Biome vs Prettier differences"
    url: https://biomejs.dev/formatter/differences-with-prettier/
    kind: reference
    note: "Where Biome's output intentionally diverges from Prettier's, which matters if you migrate a codebase between them and want to understand the churn."
---

## Formatting is not linting

A linter asks whether your code is *right*: is this promise handled, is this variable used, is this comparison meaningful. A formatter asks something far narrower — is the code laid out the canonical way — and if not, it rewrites it. Tabs or spaces, single or double quotes, trailing commas, where a long call wraps: a formatter has one answer for each and imposes it mechanically. There is nothing to be right or wrong about; there is only consistency.

Keeping the two jobs apart is the whole lesson. If you make the linter enforce indentation, every reformat becomes a lint failure and you fight two tools that disagree. The rule that has held up across the ecosystem: the formatter owns layout, the linter owns correctness, and they never police the same thing. The recommended rule sets earlier in this module are where the correctness rules live; formatting lives here.

The two common formatters are **Prettier**, the long-established standard, and **Biome**, a newer toolchain written in Rust that formats *and* lints, fast, with almost no configuration. This sandbox has Biome installed and ready as the `biome` command; the ideas are the same whichever you use, and the Prettier comparison is in the resources.

```quiz
id: lf-format-vs-lint
question: "Why keep formatting rules out of the linter?"
options:
  - text: "Formatting is mechanical layout with one canonical answer; mixing it into lint makes the two tools fight and turns every reformat into a lint failure"
    correct: true
  - "Linters are too slow to check formatting"
  - "Formatting cannot be automated, so a linter cannot do it"
  - "ESLint has no rules about whitespace at all"
explain: "A formatter rewrites layout deterministically; a linter judges correctness. If both touch whitespace they disagree and you fix the same thing twice. Let the formatter own layout and the linter own correctness."
```

## Formatting a file

Here is a file formatted by hand, badly — inconsistent indentation, a stray double space, single quotes, no semicolons, cramped operators:

```console
$ cd ~/lab/linting-and-formatting/fmt

$ cat money.ts
export function format(cents:number){
    const dollars = cents/100
        return  '$'+dollars.toFixed(2)
}

console.log(format(1999))
```

Run `biome format` on it. By default Biome does not change the file — it prints what the formatted version *would* be, as a diff. The `·` marks a space and the `→` marks a tab, so you can see exactly what it would do to the whitespace:

```console
$ cd ~/lab/linting-and-formatting/fmt

$ biome format money.ts
money.ts format ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  × Formatter would have printed the following content:

    1   │ - export·function·format(cents:number){
    2   │ - ····const·dollars·=·cents/100
    3   │ - ········return··'$'+dollars.toFixed(2)
      1 │ + export·function·format(cents:·number)·{
      2 │ + → const·dollars·=·cents·/·100;
      3 │ + → return·"$"·+·dollars.toFixed(2);
    4 4 │   }
    …
    6   │ - console.log(format(1999))
      6 │ + console.log(format(1999));

  Checked 1 file in 57ms. No fixes applied.
  Found 1 error.
```

Read what it decided: a space after the `:` in the parameter type, spaces around `/` and `+`, a tab for indentation, double quotes instead of single, and a semicolon on every statement. Those are Biome's defaults. It exits non-zero because the file is not yet formatted — "No fixes applied" because plain `format` only reports.

## Applying the fix

Add `--write` and Biome rewrites the file in place:

```console
$ cd ~/lab/linting-and-formatting/fmt

$ biome format --write money.ts
Formatted 1 file in 18ms. Fixed 1 file.
```

```console
$ cd ~/lab/linting-and-formatting/fmt

$ cat money.ts
export function format(cents: number) {
	const dollars = cents / 100;
	return "$" + dollars.toFixed(2);
}

console.log(format(1999));
```

Now it is canonical. Run the formatter again and it has nothing to do — a clean format is silent about changes:

```console
$ cd ~/lab/linting-and-formatting/fmt

$ biome format money.ts
Checked 1 file in 9ms. No fixes applied.
```

The workflow is: run `--write` on save in your editor (next lesson) or before a commit, and the file is always in the one agreed shape. Nobody reviews whitespace in a pull request again, because there is never any whitespace to review.

## check: formatting and lint together

Biome is also a linter, and `biome check` runs both at once — the formatter *and* Biome's own lint rules. On the messy file it reports a lint finding (prefer a template literal over `"$" + ...`) alongside the formatting diff:

```console
$ cd ~/lab/linting-and-formatting/fmt

$ biome check money.ts
money.ts:3:17 lint/style/useTemplate  FIXABLE  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  i Template literals are preferred over string concatenation.

    1 │ export function format(cents:number){
    2 │     const dollars = cents/100
  > 3 │         return  '$'+dollars.toFixed(2)
      │                 ^^^^^^^^^^^^^^^^^^^^^^
  …
```

That is a judgement call about correctness/style, not layout — Biome's linter, not its formatter. You can run Biome for formatting and still use `typescript-eslint` for the type-aware rules Biome does not have, or lean on Biome for both; teams do both. What you do not do is have ESLint *and* Biome both reformatting — pick one formatter. `biome check --write` applies the safe fixes from both halves at once.

```mistakes
- **Letting two tools format the same files.** If both ESLint (with a formatting plugin) and Biome rewrite layout, they will disagree and thrash. Choose one formatter and let the linter stay out of whitespace.
- **Running `biome format` and expecting the file to change.** Plain `format` only reports the diff. You need `--write` to actually rewrite the file; without it nothing is saved.
- **Arguing about Biome's defaults in review.** The point of a formatter is to end the argument. If the team wants spaces not tabs, set it once in `biome.json` and move on — do not relitigate per file.
- **Confusing `biome check` with `biome format`.** `check` runs the linter and the formatter; `format` is layout only. If you want Biome's lint findings too, run `check`.
```

## Practice

```task
id: lf-format-write
title: Format a messy file with Biome
goal: |
  Work in `~/lab/linting-and-formatting/fmt`. The setup writes a deliberately messy `rate.ts`. Run `biome format --write rate.ts` to reformat it in place, then confirm a second `biome format rate.ts` reports nothing left to fix.

  A passing run of `biome format` on the already-formatted file prints `No fixes applied` and leaves the file canonical.
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/fmt
  cd /home/learner/lab/linting-and-formatting/fmt
  printf 'export function rate(n:number){\n    return  n*0.2\n}\n\nconsole.log(rate(100))\n' > rate.ts
hints:
  - 'Run `biome format --write rate.ts` to apply the formatting.'
  - 'Then `biome format rate.ts` should find nothing to change.'
  - 'Biome uses tabs, double quotes, and semicolons by default.'
checks:
  - name: After writing, the file is already formatted
    run: 'cd /home/learner/lab/linting-and-formatting/fmt && biome format --write rate.ts >/dev/null 2>&1 && biome format rate.ts 2>/dev/null | grep -q "No fixes applied" && echo clean'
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
