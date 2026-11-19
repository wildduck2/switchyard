---
id: recommended-rule-sets
title: "Recommended rule sets"
summary: "You do not pick lint rules one at a time. You start from a curated set and adjust it. `typescript-eslint` ships three, `recommended` for the likely bugs, `strict` for a more opinionated layer with more false positives and `stylistic` for consistency rather than correctness, and each has a type-checked variant. This lesson shows the same file passing `recommended` and failing `strict`, composes several sets into one config and tunes the severity of a single rule up or down, because a shared set is a starting point that you own, not a law."
minutes: 24
objectives:
  - "Name the three config sets and what each is for"
  - "See a file pass `recommended` but fail `strict`"
  - "Compose several configs into one flat config"
  - "Change the severity of a single rule or turn it off"
  - "Choose a baseline set deliberately for a project"
sources:
  - title: "typescript-eslint: Shared Configs"
    url: https://typescript-eslint.io/users/configs/
  - title: "typescript-eslint: no-non-null-assertion"
    url: https://typescript-eslint.io/rules/no-non-null-assertion/
  - title: "ESLint: Configure Rules"
    url: https://eslint.org/docs/latest/use/configure/rules
resources:
  - title: "typescript-eslint: recommended vs strict"
    url: https://typescript-eslint.io/users/configs/#recommended-configurations
    kind: docs
    note: "Guidance from the maintainers on who should reach for `strict` and who should stay on `recommended`, and why strict trades more caught bugs for more noise."
  - title: "ESLint: Severity levels"
    url: https://eslint.org/docs/latest/use/configure/rules#rule-severities
    kind: reference
    note: "The three severities, `off`, `warn` and `error`, and what each does to the exit status, which decides whether a rule blocks a build."
---

## You start from a set

typescript-eslint has well over a hundred rules, 137 in version 8.73.0. Choosing them one by one would be a full-time job, so you start from a *shared config*, a named bundle that the maintainers keep current, and adjust from there. There are three, and each has a type-checked twin, the `...TypeChecked` version, which adds the type-aware rules from the previous lesson.

- `recommended` holds rules for code that is almost certainly a bug, such as an unused variable, an explicit `any` or a `@ts-ignore` comment. It reports few false positives, and it is the sane default for any project.
- `strict` is everything in `recommended` plus a stricter, more opinionated layer. It catches subtler problems at the cost of more findings that you will disagree with, so it suits teams that want the tightest net and will tune out the noise.
- `stylistic` holds consistency rules, not correctness rules, such as preferring `interface` over `type` for object shapes or `for-of` over an index loop. They make a codebase read as one voice, and they work beside a formatter rather than replace it. The next lesson covers formatters.

The sets are small. In version 8.73.0, `recommended` turns on 24 rules and `strict` turns on 32, the same 24 and 8 more. The type-checked twins are larger, with 47 and 75. The exact numbers move with each release, but the shape stays the same.

```quiz
id: lf-sets-which
question: "What does `strict` add over `recommended`?"
options:
  - text: "A stricter, more opinionated layer of rules, because it catches subtler issues at the cost of more false positives"
    correct: true
  - "Faster linting, because it removes the slow rules"
  - "Formatting rules such as indentation and quote style, because strict means strict layout"
  - "Nothing, because they are two names for the same set"
explain: "`strict` contains every rule in `recommended` and adds opinionated ones. It catches more, but you will consider some of what it catches fine, so it needs more tuning. `recommended` is the low-noise baseline, and `stylistic` is the separate set for consistency."
```

## The same file, two baselines

This function reaches into an optional property with a non-null assertion, `user.label!`. The `!` promises that the value is not null or undefined, and the compiler takes your word for it. The file type-checks.

```console
$ cd ~/lab/linting-and-formatting/sets

$ cat find.ts
type User = { id: number; label?: string }

function labelOf(user: User): string {
  return user.label!.toUpperCase()
}

console.log(labelOf({ id: 1, label: "ada" }))
```

The folder holds one config file for each set, so the runs below can compare them side by side. Each one is the one-line config from the first lesson with a different set in it.

```console
$ cat strict.config.mjs
import tseslint from "typescript-eslint"

export default tseslint.config(tseslint.configs.strict)
```

The `--config` flag names the config file to use. ESLint normally finds `eslint.config.mjs` on its own, and the flag replaces that search. Under `recommended`, the file passes.

```console
$ npx eslint --config recommended.config.mjs find.ts
$ echo $?
0
```

The run prints nothing and exits with `0`, because `recommended` has no opinion on the non-null assertion. Switch the baseline to `strict`, and the same file fails, because `strict` includes `no-non-null-assertion`, which treats every `!` as a risk worth flagging.

```console
$ npx eslint --config strict.config.mjs find.ts

/home/learner/lab/linting-and-formatting/sets/find.ts
  4:10  error  Forbidden non-null assertion  @typescript-eslint/no-non-null-assertion

✖ 1 problem (1 error, 0 warnings)

$ echo $?
1
```

`4:10` is the start of `user.label!` on line 4. The rule reports the whole assertion, so the position points at the expression that the `!` ends, not at the `!` itself. Same code, same file, different baseline. Neither is right, because the choice is about how much the linter should second-guess you.

The `stylistic` set finds something else in the same file.

```console
$ npx eslint --config stylistic.config.mjs find.ts

/home/learner/lab/linting-and-formatting/sets/find.ts
  1:6  error  Use an `interface` instead of a `type`  @typescript-eslint/consistent-type-definitions

✖ 1 problem (1 error, 0 warnings)
  1 error and 0 warnings potentially fixable with the `--fix` option.

$ echo $?
1
```

`consistent-type-definitions` wants object shapes written as `interface`, and `1:6` points at the name `User`. The last line is new. Some rules know how to rewrite the code themselves, and ESLint counts those findings and tells you that `npx eslint --fix` would apply them. A style finding is still an `error` here, because the shared sets report everything at that severity.

## Composing and tuning

A flat config is an array, so you layer configs by listing them, and you override single rules with a plain config object after the sets. Later objects win, so a `rules` block at the end has the final say. Here the project takes `strict` as its baseline but makes the non-null assertion a warning instead of an error, because it is worth noticing but not worth blocking a build.

```console
$ cat tuned.config.mjs
import tseslint from "typescript-eslint"

export default tseslint.config(
  tseslint.configs.strict,
  {
    rules: {
      "@typescript-eslint/no-non-null-assertion": "warn",
    },
  },
)
```

```console
$ npx eslint --config tuned.config.mjs find.ts

/home/learner/lab/linting-and-formatting/sets/find.ts
  4:10  warning  Forbidden non-null assertion  @typescript-eslint/no-non-null-assertion

✖ 1 problem (0 errors, 1 warning)

$ echo $?
0
```

The same finding now carries the severity `warning`, the count says `0 errors, 1 warning`, and the run exits with `0`. Warnings report but do not fail. ESLint has three severities, and each has a number that means the same thing.

- `"off"` or `0` removes the rule.
- `"warn"` or `1` reports the finding without failing the run.
- `"error"` or `2` reports the finding and makes the run exit with `1`.

That exit status is what a CI gate reads, so the choice between `error` and `warn` is really a choice about what blocks a merge. To combine `strict` with `stylistic`, list both sets, then switch off the few stylistic rules that your team disagrees with in the same trailing `rules` block.

## Choosing a baseline

The honest default is `recommended`, or `recommendedTypeChecked` if you want the type-aware rules, and you usually do. It catches the real bugs with little argument. Reach for `strict` when the team has the appetite to tune a noisier set and wants the extra coverage, and be ready to downgrade or disable a few of its rules on day one. Add `stylistic` if you want the linter to enforce a consistency that a formatter cannot, but keep layout itself in the formatter, for the reasons that the next lesson lays out. Whatever you pick, the set is a starting point that you then own, and no real project keeps an untouched baseline for long.

```mistakes
- **Treating a shared set as untouchable.** The sets are starting points. Overriding a rule that you disagree with in a trailing `rules` block is the intended workflow, not a hack.
- **Putting the override before the set.** Flat config applies the objects in order, and the last one wins. A `rules` override has to come after the set that it changes, or the set turns the rule back on and your change is lost.
- **Confusing `warn` with `off`.** A warning still prints and still clutters the output. It just does not fail the run. If you never want to see a rule, set it to `off`.
- **Reaching for `strict` and then disabling half of it in frustration.** If you find yourself turning off a dozen rules, you wanted `recommended`. Start from the set whose opinions you mostly share.
```

## Practice

```task
id: lf-sets-tune
title: Downgrade a strict rule to a warning
goal: |
  Work in `~/lab/linting-and-formatting/sets`. The setup installs the linter and TypeScript 6 and writes `find.ts`, a function that uses a `!` non-null assertion. Write an `eslint.config.mjs` that uses `tseslint.configs.strict` as the baseline but sets `@typescript-eslint/no-non-null-assertion` to `"warn"`. Run `npx eslint find.ts`, and confirm that the non-null assertion is reported as a warning, not an error.

  The check runs `npx eslint find.ts`, looks for `0 errors, 1 warning` in the summary, and must print exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/sets
  cd /home/learner/lab/linting-and-formatting/sets
  npm init -y >/dev/null 2>&1
  npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6 >/dev/null 2>&1
  printf 'type User = { id: number; label?: string }\n\nfunction labelOf(user: User): string {\n  return user.label!.toUpperCase()\n}\n\nconsole.log(labelOf({ id: 1, label: "ada" }))\n' > find.ts
hints:
  - 'List `tseslint.configs.strict` first, then a config object with a `rules` block.'
  - 'Set `"@typescript-eslint/no-non-null-assertion": "warn"`.'
  - 'A run with only the warning prints `0 errors, 1 warning` and exits with 0.'
checks:
  - name: The rule is reported as a warning, not an error
    run: 'cd /home/learner/lab/linting-and-formatting/sets && npx eslint find.ts 2>/dev/null | grep -q "0 errors, 1 warning" && echo ok'
    expect: ok
solution: |
  cd ~/lab/linting-and-formatting/sets
  cat > eslint.config.mjs <<'EOF'
  import tseslint from "typescript-eslint"

  export default tseslint.config(
    tseslint.configs.strict,
    { rules: { "@typescript-eslint/no-non-null-assertion": "warn" } },
  )
  EOF
  npx eslint find.ts
```
