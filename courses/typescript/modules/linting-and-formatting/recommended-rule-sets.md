---
id: recommended-rule-sets
title: "Recommended rule sets"
summary: "You do not pick lint rules one at a time — you start from a curated set and adjust, and `typescript-eslint` ships three: `recommended` (the likely bugs), `strict` (more opinionated, more false positives), and `stylistic` (consistency, not correctness), each with a type-checked variant. This lesson shows the same file passing `recommended` and failing `strict`, composes several sets into one config, and tunes an individual rule's severity up or down — because a shared set is a starting point you own, not a law."
minutes: 24
objectives:
  - "Name the three config sets and what each is for"
  - "See a file pass `recommended` but fail `strict`"
  - "Compose several configs into one flat config"
  - "Change a single rule's severity or turn it off"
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
    note: "The maintainers' own guidance on who should reach for `strict` and who should stay on `recommended`, and why strict trades more caught bugs for more noise."
  - title: "ESLint: Severity levels"
    url: https://eslint.org/docs/latest/use/configure/rules#rule-severities
    kind: reference
    note: "The three severities — `off`, `warn`, `error` — and what each does to the exit code, which is what decides whether a rule blocks a build."
---

## You start from a set

typescript-eslint has hundreds of rules. Choosing them individually would be a full-time job, so you start from a **shared config** — a named bundle the maintainers keep current — and adjust from there. There are three, and a type-checked twin of each (the `...TypeChecked` versions, which add the type-aware rules covered in the previous lesson):

- **`recommended`** — rules for code that is almost certainly a bug: an unused variable, a `no-explicit-any`, a misused promise. Low false-positive rate. The sane default for any project.
- **`strict`** — everything in `recommended` plus a stricter, more opinionated layer that catches subtler problems at the cost of more findings you will disagree with. For teams that want the tightest net and will tune out the noise.
- **`stylistic`** — consistency rules, not correctness ones: prefer `interface` over `type` for object shapes, use `for-of` instead of an index loop. These are about a codebase reading as one voice, and they pair with, not replace, a formatter (the subject of the next lesson).

```quiz
id: lf-sets-which
question: "What does `strict` add over `recommended`?"
options:
  - text: "A stricter, more opinionated layer that catches subtler issues but reports more false positives"
    correct: true
  - "Faster linting by removing the slow rules"
  - "Only formatting rules, like indentation and quote style"
  - "Nothing — they are two names for the same set"
explain: "`strict` is a superset of `recommended` with extra opinionated rules. It catches more, but some of what it catches you will consider fine, so it needs more tuning. `recommended` is the low-noise baseline; `stylistic` is the separate consistency set."
```

## The same file, two baselines

Here is a function that reaches into an optional property with a non-null assertion, `user.label!` — the `!` that promises "this is not null, trust me." It type-checks. Under `recommended` it is accepted without comment:

```console
$ cd ~/lab/linting-and-formatting/sets

$ cat find.ts
type User = { id: number; label?: string }

function labelOf(user: User): string {
  return user.label!.toUpperCase()
}

console.log(labelOf({ id: 1, label: "ada" }))
```

```console
$ cd ~/lab/linting-and-formatting/sets

$ npx eslint --config recommended.config.mjs find.ts

$ echo "exit $?"
exit 0
```

Silent, exit `0` — `recommended` has no opinion on the non-null assertion. Switch the baseline to `strict` and the same file fails, because `strict` includes `no-non-null-assertion`, which treats that `!` as a risk worth flagging:

```console
$ cd ~/lab/linting-and-formatting/sets

$ npx eslint --config strict.config.mjs find.ts
/home/learner/lab/linting-and-formatting/sets/find.ts
  4:10  error  Forbidden non-null assertion  @typescript-eslint/no-non-null-assertion

✖ 1 problem (1 error, 0 warnings)
```

Same code, same file, different baseline. Neither is "right" — it is a choice about how much the linter should second-guess you. (The `--config` flag names a config file explicitly; normally ESLint finds `eslint.config.mjs` on its own, but it lets a lesson keep two baselines side by side.)

## Composing and tuning

A flat config is an array, so you layer configs by listing them, and you override individual rules by adding a plain config object after the sets. Later objects win, so a `rules` block at the end has the final say. Here the project takes `strict` as its baseline but decides the non-null assertion is a warning, not an error — worth noticing, not worth blocking a build:

```console
$ cd ~/lab/linting-and-formatting/sets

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
$ cd ~/lab/linting-and-formatting/sets

$ npx eslint --config tuned.config.mjs find.ts
/home/learner/lab/linting-and-formatting/sets/find.ts
  4:10  warning  Forbidden non-null assertion  @typescript-eslint/no-non-null-assertion

✖ 1 problem (0 errors, 1 warning)

$ echo "exit $?"
exit 0
```

Now it is a `warning`, and the run exits `0` — warnings report but do not fail. The three severities are the whole vocabulary: `"off"` (or `0`) removes the rule, `"warn"` (`1`) reports without failing, `"error"` (`2`) reports and fails the run. That exit code is the lever a CI gate pulls on, so the error/warn choice is really a choice about what blocks a merge. You would compose the same way to combine `strict` with `stylistic`, then turn off the handful of stylistic rules your team disagrees with.

## Choosing a baseline

The honest default is `recommended` (or `recommendedTypeChecked` if you want the type-aware rules, and you usually do). It catches the real bugs with little argument. Reach for `strict` when the team has the appetite to tune a noisier set and wants the extra coverage; be ready to downgrade or disable a few of its rules on day one. Add `stylistic` if you want the linter enforcing consistency a formatter cannot — but keep formatting itself in the formatter, not in lint rules, for the reasons the next lesson lays out. Whatever you pick, the set is a starting point you then own; nobody ships a real project on an untouched baseline for long.

```mistakes
- **Treating a shared set as untouchable.** The sets are starting points. Overriding a rule you disagree with in a trailing `rules` block is the intended workflow, not a hack.
- **Putting the override before the set.** Flat config applies in order, last wins. A `rules` override has to come *after* the config it overrides, or the set re-enables the rule and your change is lost.
- **Confusing `warn` with `off`.** A warning still prints and still clutters output; it just does not fail the build. If you never want to see a rule, set it to `off`, not `warn`.
- **Reaching for `strict` and then disabling half of it in frustration.** If you find yourself turning off a dozen rules, you wanted `recommended`. Start from the set whose opinions you mostly share.
```

## Practice

```task
id: lf-sets-tune
title: Downgrade a strict rule to a warning
goal: |
  Work in `~/lab/linting-and-formatting/sets`. The setup installs the linter and TypeScript 6 and writes `find.ts` (a function using a `!` non-null assertion). Write `eslint.config.mjs` that uses `tseslint.configs.strict` as the baseline but overrides `@typescript-eslint/no-non-null-assertion` to `"warn"`. Run `npx eslint find.ts` and confirm the non-null-assertion issue is reported as a warning, not an error.

  A passing run reports `0 errors, 1 warning` and exits `0`.
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/sets
  cd /home/learner/lab/linting-and-formatting/sets
  npm init -y >/dev/null 2>&1
  npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6 >/dev/null 2>&1
  printf 'type User = { id: number; label?: string }\n\nfunction labelOf(user: User): string {\n  return user.label!.toUpperCase()\n}\n\nconsole.log(labelOf({ id: 1, label: "ada" }))\n' > find.ts
hints:
  - 'List `tseslint.configs.strict` first, then a config object with a `rules` block.'
  - 'Set `"@typescript-eslint/no-non-null-assertion": "warn"`.'
  - 'A warning run prints `0 errors, 1 warning` and exits 0.'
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
