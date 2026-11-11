---
id: custom-rules-and-overrides
title: "Custom rules and overrides"
summary: "A real codebase does not want the same rules everywhere — test files relax what source files enforce, a generated directory is exempt, one stubborn line needs a rule silenced — and sometimes it wants a rule that ships with nobody, enforcing a team convention of your own. This lesson uses flat config's `files` globs to apply different rules per path, suppresses a single line with an inline `eslint-disable` comment, and writes a small custom rule as a flat-config plugin that walks the syntax tree and reports what it finds."
minutes: 25
objectives:
  - "Scope rules to paths with a `files` glob"
  - "Override a rule for one directory, like tests or scripts"
  - "Suppress a single line with `eslint-disable-next-line`"
  - "Write a custom rule as a flat-config plugin"
  - "Report a violation from a rule's AST visitor"
sources:
  - title: "ESLint: Configuration Files — files and ignores"
    url: https://eslint.org/docs/latest/use/configure/configuration-files#specifying-files-and-ignores
  - title: "ESLint: Disabling Rules with inline comments"
    url: https://eslint.org/docs/latest/use/configure/rules#disabling-rules
  - title: "ESLint: Custom Rules"
    url: https://eslint.org/docs/latest/extend/custom-rules
resources:
  - title: "ESLint: Plugins"
    url: https://eslint.org/docs/latest/extend/plugins
    kind: docs
    note: "How a plugin packages rules under a namespace so you can share them across projects, and how the flat config references a plugin's rules by `namespace/rule-name`."
  - title: "ESLint: Selectors"
    url: https://eslint.org/docs/latest/extend/selectors
    kind: reference
    note: "The query language a custom rule uses to match nodes — like `MemberExpression[property.name='only']` — so a visitor fires only on the exact shape you care about."
---

## Different rules for different paths

A flat config is an array of objects, and each object can carry a `files` glob that limits it to matching paths. Objects apply in order and later ones win, so you set a baseline for everything and then relax or tighten it for specific directories. A common case: `console.log` is a mistake in application code but entirely normal in a one-off script. Turn the rule on for all TypeScript, then off again for `scripts/`:

```console
$ cat eslint.config.mjs
import tseslint from "typescript-eslint"

export default tseslint.config(
  {
    files: ["**/*.ts"],
    languageOptions: { parser: tseslint.parser },
    rules: { "no-console": "error" },
  },
  {
    files: ["scripts/**/*.ts"],
    rules: { "no-console": "off" },
  },
)
```

With a `console.log` in both `src/app.ts` and `scripts/seed.ts`, only the one in `src` is flagged — the second config object turned the rule off for everything under `scripts/`:

```console
$ npx eslint src scripts
/home/learner/lab/linting-and-formatting/paths/src/app.ts
  2:3  error  Unexpected console statement  no-console

✖ 1 problem (1 error, 0 warnings)
```

This is the mechanism behind every "stricter in `src`, looser in tests" setup you will see. Give test files their own block that relaxes `no-explicit-any` or `no-non-null-assertion`, exempt `dist/` or a generated folder with an `ignores` entry, and the baseline stays strict where it matters.

```quiz
id: lf-custom-files-order
question: "In a flat config, you put a `files: [\"scripts/**\"]` block that turns a rule off BEFORE the block that turns it on for all files. What happens in `scripts/`?"
options:
  - text: "The rule is on — later objects win, so the broad \"all files\" block that comes after re-enables it"
    correct: true
  - "The rule is off — the scripts-specific block always takes priority"
  - "ESLint errors because two blocks set the same rule"
  - "The rule is on everywhere except the config file"
explain: "Flat config applies objects in array order, last match wins. A path-specific override must come AFTER the broad block it is narrowing, or the broad block re-sets the rule and the override is lost. Order is everything."
```

## Silencing one line

Sometimes a rule is right in general but wrong for one specific line, and you want to say so in the code rather than weaken the whole config. The inline comment `// eslint-disable-next-line <rule>` suppresses exactly the next line, and naming the rule keeps the exception narrow. Here a placeholder constant is kept on purpose while an API is wired up, and the unused-variable rule is told to allow this one:

```console
$ cat seed.ts
// A placeholder kept on purpose while the API is wired up.
// eslint-disable-next-line @typescript-eslint/no-unused-vars
const seed = 42

export function ready(): boolean {
  return true
}
```

```console
$ npx eslint seed.ts

$ echo "exit $?"
exit 0
```

Without the comment, `seed` would be reported as an unused variable; with it, the run is clean. The discipline is to name the specific rule (not a bare `// eslint-disable-next-line`, which silences everything on that line) and ideally to leave a comment saying why — a silenced rule with no reason is a mystery to the next reader. Reach for this sparingly; a config that is disabled inline in fifty places is a config that wants tuning instead.

## Writing a custom rule

When a team convention is not covered by any existing rule, you can write your own. A rule is an object with a `create` function that returns **visitors** — handlers keyed by the kind of syntax node they match. ESLint walks the tree and calls your visitor on each matching node; you call `context.report` to flag one.

A classic real example: forbid `.only` in test files, so a focused test (`test.only`, `describe.only`) can never be committed and accidentally skip the rest of the suite. The visitor matches any member access whose property is named `only` and reports it. You register the rule under a local plugin namespace and turn it on like any other:

```console
$ cat eslint.config.mjs
import tseslint from "typescript-eslint"

const noOnly = {
  meta: {
    type: "problem",
    messages: { noOnly: "Remove `.only` before committing a test." },
  },
  create(context) {
    return {
      "MemberExpression[property.name='only']"(node) {
        context.report({ node: node.property, messageId: "noOnly" })
      },
    }
  },
}

export default tseslint.config({
  files: ["**/*.ts"],
  languageOptions: { parser: tseslint.parser },
  plugins: { local: { rules: { "no-only": noOnly } } },
  rules: { "local/no-only": "error" },
})
```

The `"MemberExpression[property.name='only']"` key is an AST **selector** — the query language from the resources — matching `something.only`. The `messages` map in `meta` holds the text, referenced by `messageId`. The `plugins` block names the plugin `local` and the rule `no-only`, so the config enables it as `local/no-only`. Point it at a test with a focused case:

```console
$ cat user.test.ts
import { test, expect } from "vitest"

test.only("adds", () => {
  expect(1 + 1).toBe(2)
})
```

```console
$ npx eslint user.test.ts
/home/learner/lab/linting-and-formatting/custom/user.test.ts
  3:6  error  Remove `.only` before committing a test  local/no-only

✖ 1 problem (1 error, 0 warnings)
```

The rule fires at `3:6`, exactly on the `only`, with your message and your rule id. That is the whole shape of a custom rule: match a node, report it. Real rules add an optional `fix` function to auto-correct, and bundle themselves as a published plugin so other projects can install them, but the core is this visitor. The convention it guards here ties straight into [[testing]], where `.only` is the thing you never want to ship.

```mistakes
- **Putting a path override before the block it narrows.** Last match wins. A `files`-scoped override must come after the broad config, or the broad config re-applies and your override does nothing.
- **Using a bare `// eslint-disable-next-line` with no rule name.** That silences every rule on the line, hiding real problems. Always name the one rule you mean to suppress.
- **Disabling a rule inline instead of fixing the cause.** A handful of justified exceptions is fine; dozens means the rule is miscalibrated — tune it in the config rather than scattering disable comments.
- **Forgetting the parser in a custom-rule config.** To lint `.ts` files the config object still needs `languageOptions: { parser: tseslint.parser }`; without it ESLint cannot parse the TypeScript and your visitor never runs.
```

## Practice

```task
id: lf-custom-override
title: Relax a rule for a scripts directory
goal: |
  Work in `~/lab/linting-and-formatting/paths`. The setup installs the linter and TypeScript 6 and writes `src/app.ts` and `scripts/seed.ts`, each containing a `console.log`. Write `eslint.config.mjs` that turns `no-console` on for all `**/*.ts`, then off again for `scripts/**/*.ts`. Run `npx eslint src scripts` and confirm only the file under `src` is reported.

  A passing run flags `src/app.ts` for `no-console` and leaves `scripts/seed.ts` alone — exactly `1 problem`.
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/paths/src /home/learner/lab/linting-and-formatting/paths/scripts
  cd /home/learner/lab/linting-and-formatting/paths
  npm init -y >/dev/null 2>&1
  npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6 >/dev/null 2>&1
  printf 'export function start(): void {\n  console.log("starting")\n}\n' > src/app.ts
  printf 'console.log("seeding")\n' > scripts/seed.ts
hints:
  - 'First config object: `files: ["**/*.ts"]`, `languageOptions: { parser: tseslint.parser }`, `rules: { "no-console": "error" }`.'
  - 'Second object AFTER it: `files: ["scripts/**/*.ts"]`, `rules: { "no-console": "off" }`.'
  - 'Order matters — the override must come second.'
checks:
  - name: Only the src file is flagged for no-console
    run: 'cd /home/learner/lab/linting-and-formatting/paths && npx eslint src scripts 2>/dev/null | grep -q "1 problem" && echo ok'
    expect: ok
  - name: The scripts file is not reported
    run: 'cd /home/learner/lab/linting-and-formatting/paths && npx eslint src scripts 2>/dev/null | grep -c "seed.ts" | grep -q "^0$" && echo clean'
    expect: clean
solution: |
  cd ~/lab/linting-and-formatting/paths
  cat > eslint.config.mjs <<'EOF'
  import tseslint from "typescript-eslint"

  export default tseslint.config(
    {
      files: ["**/*.ts"],
      languageOptions: { parser: tseslint.parser },
      rules: { "no-console": "error" },
    },
    {
      files: ["scripts/**/*.ts"],
      rules: { "no-console": "off" },
    },
  )
  EOF
  npx eslint src scripts
```
