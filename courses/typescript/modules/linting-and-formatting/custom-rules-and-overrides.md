---
id: custom-rules-and-overrides
title: "Custom rules and overrides"
summary: "A real codebase does not want the same rules everywhere. Test files relax what source files enforce, a generated folder is exempt, one stubborn line needs a rule silenced, and sometimes the team wants a rule that nobody ships, one that enforces a convention of its own. This lesson uses the `files` globs of flat config to apply different rules to different paths, suppresses a single line with an inline `eslint-disable` comment and writes a small custom rule as a local plugin that walks the syntax tree and reports what it finds."
minutes: 25
objectives:
  - "Scope rules to paths with a `files` glob"
  - "Override a rule for one folder, such as tests or scripts"
  - "Suppress a single line with `eslint-disable-next-line`"
  - "Write a custom rule as a local plugin in the flat config"
  - "Report a violation from the AST visitor of a rule"
sources:
  - title: "ESLint: Configuration Files (files and ignores)"
    url: https://eslint.org/docs/latest/use/configure/configuration-files#specifying-files-and-ignores
  - title: "ESLint: Disabling Rules with inline comments"
    url: https://eslint.org/docs/latest/use/configure/rules#disabling-rules
  - title: "ESLint: Custom Rules"
    url: https://eslint.org/docs/latest/extend/custom-rules
resources:
  - title: "ESLint: Plugins"
    url: https://eslint.org/docs/latest/extend/plugins
    kind: docs
    note: "How a plugin packages rules under a namespace so that you can share them across projects, and how the flat config refers to the rules of a plugin as `namespace/rule-name`."
  - title: "ESLint: Selectors"
    url: https://eslint.org/docs/latest/extend/selectors
    kind: reference
    note: "The query language that a custom rule uses to match nodes, such as `MemberExpression[property.name='only']`, so that a visitor fires only on the exact shape you care about."
---

## Different rules for different paths

A flat config is an array of objects, and each object can carry a `files` glob that limits it to the matching paths. Objects apply in order, and later ones win, so you set a baseline for everything and then relax or tighten it for specific folders. A common case is `console.log`, which is a mistake in application code but entirely normal in a one-off script. Turn the rule on for all TypeScript, then off again for `scripts/`.

```console
$ cd ~/lab/linting-and-formatting/paths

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

The first object applies to every `.ts` file. It sets the parser, `tseslint.parser`, so that ESLint can read TypeScript, and it turns on `no-console`, a rule that ships with ESLint itself, which is why its name has no `@typescript-eslint/` prefix. No shared set is listed, so these are the only rules. The second object matches only the files under `scripts/` and turns the same rule off.

Both `src/app.ts` and `scripts/seed.ts` call `console.log`, and only the one in `src` is flagged.

```console
$ npx eslint src scripts

/home/learner/lab/linting-and-formatting/paths/src/app.ts
  2:3  error  Unexpected console statement  no-console

✖ 1 problem (1 error, 0 warnings)
```

`npx eslint src scripts` lints both folders. `2:3` is the `console` on line 2 of `src/app.ts`, which is indented by two spaces. `scripts/seed.ts` does not appear at all, because ESLint lists only files with problems.

Swap the two objects, and the order decides against you. The broad object now comes last, turns the rule back on for every file, and the run reports both.

```console
$ npx eslint src scripts

/home/learner/lab/linting-and-formatting/paths/scripts/seed.ts
  1:1  error  Unexpected console statement  no-console

/home/learner/lab/linting-and-formatting/paths/src/app.ts
  2:3  error  Unexpected console statement  no-console

✖ 2 problems (2 errors, 0 warnings)
```

This is the mechanism behind every setup that is stricter in `src` and looser in tests. Give test files their own block that relaxes `no-explicit-any` or `no-non-null-assertion`, and the baseline stays strict where it matters. To skip a folder entirely, such as `dist/` or a generated folder, add an object that holds nothing but `ignores`.

```text
  { ignores: ["dist/"] },
```

An object with only an `ignores` key applies to the whole config, so ESLint never even opens the files under `dist/`.

```quiz
id: lf-custom-files-order
question: "In a flat config, you put a `files: [\"scripts/**\"]` block that turns a rule off BEFORE the block that turns it on for all files. What happens in `scripts/`?"
options:
  - text: "The rule is on, because later objects win, and the broad block that comes after turns it back on"
    correct: true
  - "The rule is off, because a block for a specific path always takes priority"
  - "ESLint stops with an error, because two blocks set the same rule"
  - "The rule is on everywhere except the config file, because the config file is always exempt"
explain: "Flat config applies objects in array order, and the last match wins. An override for a path must come after the broad block that it narrows, or the broad block sets the rule again and the override is lost. Order decides everything here."
```

## Silencing one line

Sometimes a rule is right in general but wrong for one specific line, and you want to say so in the code rather than weaken the whole config. The comment `// eslint-disable-next-line <rule>` suppresses the named rule on exactly the next line. Here a placeholder constant is kept on purpose while an API is wired up, and the unused-variable rule is told to allow this one. The folder uses the config from the first lesson, `tseslint.configs.recommended`.

```console
$ cd ~/lab/linting-and-formatting/disable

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
$ echo $?
0
```

The run prints nothing and exits with `0`. Delete the disable comment, and the same line is reported.

```console
$ npx eslint seed.ts

/home/learner/lab/linting-and-formatting/disable/seed.ts
  2:7  error  'seed' is assigned a value but never used  @typescript-eslint/no-unused-vars

✖ 1 problem (1 error, 0 warnings)
```

`2:7` is the name `seed`, on line 2 now that the disable comment is gone. The discipline is to name the specific rule. A bare `// eslint-disable-next-line` silences every rule on that line. Leave a comment that says why, too, because a silenced rule with no reason is a mystery to the next reader.

ESLint also notices when a disable comment stops doing anything. This version of `seed.ts` exports `seed`, so it counts as used, and keeps the comment above it.

```console
$ cat seed.ts
// eslint-disable-next-line @typescript-eslint/no-unused-vars
export const seed = 42

$ npx eslint seed.ts

/home/learner/lab/linting-and-formatting/disable/seed.ts
  1:1  warning  Unused eslint-disable directive (no problems were reported from '@typescript-eslint/no-unused-vars')

✖ 1 problem (0 errors, 1 warning)
  0 errors and 1 warning potentially fixable with the `--fix` option.

$ echo $?
0
```

The warning points at the comment on line 1 and names the rule that no longer reports anything there. It has no rule name in the right-hand column, because ESLint itself reports it. It is a warning, so the run still exits with `0`, and `--fix` would delete the stale comment. Reach for disable comments sparingly. A config that is disabled inline in fifty places wants tuning instead.

## Writing a custom rule

When no existing rule covers a team convention, you can write your own. A rule is an object with a `create` function that returns *visitors*, handlers keyed by the kind of syntax node that they match. ESLint walks the tree and calls your visitor on each matching node, and you call `context.report` to flag one.

A classic real example is a ban on `.only` in test files. A focused test, such as `test.only` or `describe.only`, makes the runner skip the rest of the suite, so it must never be committed. The visitor matches any member access whose property is named `only` and reports it. You register the rule under a local plugin name and turn it on like any other rule.

```console
$ cd ~/lab/linting-and-formatting/custom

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

`meta.type: "problem"` marks the rule as one that finds likely bugs rather than style. The `messages` map in `meta` holds the text, and `context.report` refers to it by `messageId`. The key `"MemberExpression[property.name='only']"` is an AST *selector*, the query language from the resources, and it matches `something.only`. `node.property` is the `only` part of that expression, so the report points at it. The `plugins` block names the plugin `local` and the rule `no-only`, so the config turns it on as `local/no-only`. Point it at a test with a focused case.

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

The rule fires at `3:6`, exactly on the `only`, with your message and your rule name. The report drops the period at the end of the message, which ESLint does for every message. That is the whole shape of a custom rule. It matches a node and reports it. Real rules add a `fix` function to correct the code automatically and ship as a published plugin so that other projects can install them, but the core is this visitor. [[testing]] covers why `.only` is the thing that you never want to ship.

```mistakes
- **Putting a path override before the block that it narrows.** The last match wins. An override scoped with `files` must come after the broad config, or the broad config applies again and your override does nothing.
- **Using a bare `// eslint-disable-next-line` with no rule name.** That silences every rule on the line and hides real problems. Always name the one rule that you mean to suppress.
- **Disabling a rule inline instead of fixing the cause.** A handful of justified exceptions is fine, but dozens mean that the rule is set wrong for the project. Tune it in the config rather than scatter disable comments.
- **Forgetting the parser in a config without a shared set.** Without `languageOptions: { parser: tseslint.parser }`, ESLint parses `.ts` files as JavaScript. A file with no type syntax, such as `user.test.ts`, still lints, which hides the mistake, but the first annotation turns the run into `Parsing error: Unexpected token`, and no rule runs on that file.
```

## Practice

```task
id: lf-custom-override
title: Relax a rule for a scripts directory
goal: |
  Work in `~/lab/linting-and-formatting/paths`. The setup installs the linter and TypeScript 6 and writes `src/app.ts` and `scripts/seed.ts`, each with a `console.log`. Write an `eslint.config.mjs` that turns `no-console` on for all `**/*.ts`, then off again for `scripts/**/*.ts`. Run `npx eslint src scripts`, and confirm that only the file under `src` is reported.

  One check runs `npx eslint src scripts`, looks for `1 problem` in the summary, and prints `ok`. The last confirms that `seed.ts` appears nowhere in the report, and must print exactly:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/paths/src /home/learner/lab/linting-and-formatting/paths/scripts
  cd /home/learner/lab/linting-and-formatting/paths
  npm init -y >/dev/null 2>&1
  npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6 >/dev/null 2>&1
  printf 'export function start(): void {\n  console.log("starting")\n}\n' > src/app.ts
  printf 'console.log("seeding")\n' > scripts/seed.ts
hints:
  - 'First config object: `files: ["**/*.ts"]`, `languageOptions: { parser: tseslint.parser }`, `rules: { "no-console": "error" }`.'
  - 'Second object, after the first: `files: ["scripts/**/*.ts"]`, `rules: { "no-console": "off" }`.'
  - 'Order matters, so the override must come second.'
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
