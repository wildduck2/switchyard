---
id: editor-integration
title: "Editor integration"
summary: "A linter and formatter you have to remember to run are a linter and formatter you will forget, so the last step is to make them automatic — formatting on every save in the editor, linting underlined as you type, and a pre-commit hook that refuses code that is not clean. This lesson wires Biome and ESLint into VS Code with a `settings.json`, sets up a Git pre-commit hook that blocks a messy commit, and connects the same commands to the CI gate that the rest of your team relies on."
minutes: 23
objectives:
  - "Configure format-on-save and inline lint in the editor"
  - "Set a default formatter per language in `settings.json`"
  - "Add a Git pre-commit hook that blocks unclean code"
  - "Watch the hook reject a badly formatted file"
  - "Connect the same checks to CI"
sources:
  - title: "Biome: First-party editor integration"
    url: https://biomejs.dev/guides/editors/first-party-extensions/
  - title: "ESLint: Editor Integrations"
    url: https://eslint.org/docs/latest/use/integrations
  - title: "Git: Customizing Git — Hooks"
    url: https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks
resources:
  - title: "lint-staged"
    url: https://github.com/lint-staged/lint-staged
    kind: reference
    note: "Runs a linter or formatter only over the files staged for a commit, so a pre-commit check on a large repo stays fast instead of scanning everything."
  - title: "Husky"
    url: https://typicode.github.io/husky/
    kind: docs
    note: "The common way to keep Git hooks in the repository and install them for every contributor, instead of hand-editing `.git/hooks` on each machine."
---

## Make it automatic

Everything so far has been commands you type. In practice nobody types them — the tools disappear into the editor and the commit flow, and run themselves. Three layers do this: the editor formats and lints while you work, a Git hook catches anything unclean before it is committed, and CI catches anything that slips past the hook. The first is for speed, the second and third are the safety net, and all three run the exact commands from the earlier lessons.

## In the editor

VS Code has first-party extensions for both Biome and ESLint. Once installed, a workspace `settings.json` turns on format-on-save and tells the editor which formatter to use for which language. This formats with Biome every time you save and applies ESLint's auto-fixes alongside it:

```text
{
  "editor.formatOnSave": true,
  "editor.defaultFormatter": "biomejs.biome",
  "editor.codeActionsOnSave": {
    "source.fixAll.eslint": "explicit"
  },
  "[typescript]": {
    "editor.defaultFormatter": "biomejs.biome"
  }
}
```

`editor.formatOnSave` runs the default formatter on every save; `editor.defaultFormatter` names Biome as that formatter; the `[typescript]` block pins the choice for TypeScript files specifically, so a different global default cannot override it. `codeActionsOnSave` with `source.fixAll.eslint` lets ESLint apply its fixable rules at the same moment. The ESLint extension reads your `eslint.config.mjs` directly, so the squiggles you see underlined in the editor are the same findings `npx eslint` reports on the command line — one source of truth, two surfaces. The result is that formatting is never a thing you think about: you save, and the file is canonical.

```quiz
id: lf-editor-save
question: "What does `\"editor.formatOnSave\": true` with Biome as the default formatter give you?"
options:
  - text: "Every save rewrites the file into Biome's canonical format automatically, so you never format by hand"
    correct: true
  - "It runs the type-checker on save and reports type errors"
  - "It commits the file to Git on each save"
  - "It disables ESLint in favour of Biome"
explain: "Format-on-save applies the configured formatter — here Biome — to the file each time you save it. It is layout only; it does not type-check, commit, or replace the linter, which runs alongside it."
```

## A pre-commit hook

The editor only helps the person who has it configured. The gate that applies to everyone is a Git **pre-commit hook** — a script Git runs before it records a commit, which can refuse the commit by exiting non-zero. The simplest version runs `biome check` and blocks if anything is wrong:

```text
#!/bin/sh
# .git/hooks/pre-commit — refuse the commit unless Biome is happy.
if ! biome check .; then
  echo "commit blocked: run 'biome check --write' first" >&2
  exit 1
fi
```

Watch it do its job. Given a messy file, running the hook script reports the problem and exits non-zero, which is what stops the commit:

```console
$ sh pre-commit messy.ts
messy.ts format ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  × Formatter would have printed the following content:

    1   │ - export·const·tax=(n:number)=>n*0.2
      1 │ + export·const·tax·=·(n:·number)·=>·n·*·0.2;
    …

  Checked 1 file in 175ms. No fixes applied.
  Found 1 error.

commit blocked: run 'biome check --write' first
```

The hook exits `1`, Git aborts the commit, and the message tells the author how to fix it. Hand-editing `.git/hooks` on every machine does not scale, so teams keep hooks in the repo with **Husky** and run them over only the staged files with **lint-staged** (both in the resources). A typical `lint-staged` config, in `package.json`, formats and lints exactly what is about to be committed:

```text
{
  "lint-staged": {
    "*.ts": ["biome check --write", "eslint"]
  }
}
```

That runs `biome check --write` to fix formatting and then `eslint` to enforce correctness on each staged `.ts` file — the two jobs this module kept separate, now side by side in one gate.

## And in CI

A hook can be skipped with `git commit --no-verify`, so the real backstop is CI, which no one can bypass. The same commands run as a workflow step; because `eslint` and `biome check` exit non-zero on a problem, a failure fails the job. A minimal GitHub Actions step:

```text
# .github/workflows/ci.yml (excerpt)
- name: Lint and format check
  run: |
    npx biome check .
    npx eslint .
```

This is the same pair of commands from your editor and your hook, now enforced on every push and pull request. The module [[testing]] builds out the rest of that CI job — running the test suite and measuring coverage — and the three layers together mean unclean code is caught early for the author's convenience and, if it slips through, blocked at the gate for everyone's.

```mistakes
- **Relying on the editor alone.** Format-on-save only helps contributors who configured it. The pre-commit hook and CI are what make the standard apply to everyone, including the person who just cloned the repo.
- **Committing `.git/hooks` and expecting them to travel.** Git does not clone hooks. Use Husky (or a configured `core.hooksPath`) to share them, or every contributor starts with no hook.
- **Linting the whole repo on every commit.** On a large codebase that is slow enough that people disable the hook. Scope it to staged files with lint-staged so the hook stays fast.
- **Skipping CI because the hook exists.** A hook is bypassable with `--no-verify`. CI is the only check nobody can skip, so the same commands belong there too.
```

## Practice

```task
id: lf-editor-hook
title: Write a pre-commit hook that blocks a messy file
goal: |
  Work in `~/lab/linting-and-formatting/hook`. The setup writes a messy `tax.ts` and an executable hook script `pre-commit` that runs `biome check` on it and exits non-zero on failure. Run `sh pre-commit` and confirm it blocks (prints the block message and exits 1); then format the file with `biome check --write tax.ts` and confirm the hook now passes.

  A passing solution leaves `tax.ts` formatted so that a final `biome check tax.ts` is clean.
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/hook
  cd /home/learner/lab/linting-and-formatting/hook
  printf 'export const tax=(n:number)=>n*0.2\n' > tax.ts
  printf '#!/bin/sh\nif ! biome check tax.ts; then\n  echo "commit blocked" >&2\n  exit 1\nfi\n' > pre-commit
  chmod +x pre-commit
hints:
  - 'Run `sh pre-commit` first and watch it block on the unformatted file.'
  - 'Fix the file with `biome check --write tax.ts`.'
  - 'After the fix, `biome check tax.ts` reports no fixes needed.'
checks:
  - name: The messy file is rejected by biome check
    run: 'cd /home/learner/lab/linting-and-formatting/hook && printf "export const probe=(n:number)=>n*0.2\n" > probe.ts && biome check probe.ts >/dev/null 2>&1; test $? -ne 0 && echo blocked'
    expect: blocked
  - name: After writing, biome check passes
    run: 'cd /home/learner/lab/linting-and-formatting/hook && biome check --write tax.ts >/dev/null 2>&1 && biome check tax.ts >/dev/null 2>&1 && echo clean'
    expect: clean
solution: |
  cd ~/lab/linting-and-formatting/hook
  sh pre-commit || echo "blocked as expected"
  biome check --write tax.ts
  biome check tax.ts && echo clean
```
