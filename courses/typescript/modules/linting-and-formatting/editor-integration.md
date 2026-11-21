---
id: editor-integration
title: "Editor integration"
summary: "A linter and a formatter that you have to remember to run are tools that you will forget, so the last step is to make them automatic. The editor formats on every save and underlines lint findings as you type, and a pre-commit hook refuses code that is not clean. This lesson connects Biome and ESLint to VS Code with a `settings.json`, sets up a Git pre-commit hook and watches it block a messy commit, and runs the same commands in the CI gate that the rest of your team relies on."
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
  - title: "Git: Customizing Git (Hooks)"
    url: https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks
resources:
  - title: "lint-staged"
    url: https://github.com/lint-staged/lint-staged
    kind: reference
    note: "Runs a linter or formatter only over the files staged for a commit, so a pre-commit check on a large repo stays fast instead of scanning everything."
  - title: "Husky"
    url: https://typicode.github.io/husky/
    kind: docs
    note: "The common way to keep Git hooks in the repository and install them for every contributor, instead of editing `.git/hooks` by hand on each machine."
---

## Make it automatic

Everything so far has been commands that you type. In practice, nobody types them. The tools disappear into the editor and the commit flow and run themselves. Three layers do this. The editor formats and lints while you work, a Git hook catches anything unclean before it is committed, and CI catches anything that slips past the hook. The first layer is for speed, the other two are the safety net, and all three run the same commands as the earlier lessons.

## In the editor

VS Code has first-party extensions for both Biome and ESLint. Once they are installed, a `settings.json` in the `.vscode` folder of the project turns on format-on-save and tells the editor which formatter to use for which language. This one formats with Biome every time you save and applies the automatic fixes of ESLint at the same moment.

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

`editor.formatOnSave` runs the default formatter on every save, and `editor.defaultFormatter` names Biome, by its extension id `biomejs.biome`, as that formatter. The `[typescript]` block repeats the choice for TypeScript files alone. In VS Code, a setting for one language beats a general setting, even one from a narrower scope, so without this block a `[typescript]` formatter in your user settings would win over the general line here. `codeActionsOnSave` with `source.fixAll.eslint` lets ESLint apply the fixes of its fixable rules when you save, and the value `"explicit"` limits that to a save that you trigger, not an automatic save after a delay.

The ESLint extension reads your `eslint.config.mjs` directly, so the squiggles under your code are the same findings that `npx eslint` reports on the command line. One source of truth shows up in two places. The result is that you never think about formatting. You save, and the file is canonical.

```quiz
id: lf-editor-save
question: "What does `\"editor.formatOnSave\": true` with Biome as the default formatter give you?"
options:
  - text: "Every save rewrites the file into the canonical format of Biome, because the editor runs the default formatter on each save"
    correct: true
  - "Type errors on save, because the formatter runs the type checker"
  - "A Git commit on each save, because format-on-save records the change"
  - "ESLint switched off, because Biome replaces it"
explain: "Format-on-save applies the configured formatter, here Biome, to the file each time you save it. It changes only the layout. It does not type-check, commit or replace the linter, which runs beside it."
```

## A pre-commit hook

The editor only helps the person who configured it. The gate that applies to everyone is a Git *pre-commit hook*, a script that Git runs before it records a commit. If the script exits with a status other than 0, Git refuses the commit. The simplest version runs `biome check` and blocks if anything is wrong. Git looks for it at `.git/hooks/pre-commit`, and it must be executable.

```console
$ mkdir -p ~/lab/linting-and-formatting/repo
$ cd ~/lab/linting-and-formatting/repo
$ git init -q -b main
$ git config user.name "Learner"
$ git config user.email learner@example.com
$ cat > .git/hooks/pre-commit <<'EOF'
#!/bin/sh
# Refuse the commit unless Biome is happy with every file.
if ! biome check .; then
  echo "commit blocked: run 'biome check --write' first" >&2
  exit 1
fi
EOF
$ chmod +x .git/hooks/pre-commit
```

These commands print nothing. `git init -q -b main` makes a quiet new repository whose first branch is `main`. Git needs a name and an email for each commit, and the two `git config` lines set them for this repository only. The hook runs `biome check .` on the whole folder, and if that fails, it prints a hint to standard error and exits with `1`.

Now stage a messy file and try to commit it.

```console
$ printf 'export const tax=(n:number)=>n*0.2\n' > messy.ts
$ git add messy.ts
$ git commit -m "Add tax"
messy.ts format ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  × Formatter would have printed the following content:

    1   │ - export·const·tax=(n:number)=>n*0.2
      1 │ + export·const·tax·=·(n:·number)·=>·n·*·0.2;
    2 2 │


Checked 1 file in 1159µs. No fixes applied.
Found 1 error.
check ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  × Some errors were emitted while running checks.


commit blocked: run 'biome check --write' first
$ echo $?
1
$ git log
fatal: your current branch 'main' does not have any commits yet
```

Everything above the last line of the commit output is `biome check` inside the hook, the same diff and summary as in the formatting lesson. The last line is the hint from the hook. Git adds nothing of its own. It sees the hook exit with `1`, refuses the commit and exits with `1` too. `git log` proves that nothing was recorded, because the branch still has no commits.

Fix the file, stage it again and commit.

```console
$ biome check --write .
Checked 1 file in 1372µs. Fixed 1 file.
$ git add messy.ts
$ git commit -m "Add tax"
Checked 1 file in 1144µs. No fixes applied.
[main (root-commit) b560629] Add tax
 1 file changed, 1 insertion(+)
 create mode 100644 messy.ts
```

The first line of the commit output is the hook again, now clean. The rest is Git. `[main (root-commit) b560629]` names the branch, marks this as the first commit and gives its short hash, which differs on every machine. The last two lines count the changes and show that `messy.ts` was added with the normal file mode `100644`.

Editing `.git/hooks` by hand on every machine does not scale, so teams keep hooks in the repository with Husky and run them over only the staged files with lint-staged. The resources link both. A typical `lint-staged` config, in `package.json`, formats and lints exactly what is about to be committed.

```text
{
  "lint-staged": {
    "*.ts": ["biome check --write", "eslint"]
  }
}
```

For each staged `.ts` file, lint-staged runs `biome check --write` to fix the formatting and then `eslint` to enforce correctness, adding the file names to each command. The two jobs that this module kept separate now sit side by side in one gate.

## And in CI

A hook can be skipped with `git commit --no-verify`, so the real backstop is CI, which no one can bypass. The same commands run as a workflow step, and because `eslint` and `biome check` exit with a status other than 0 on a problem, a problem fails the job. A minimal GitHub Actions step looks like this.

```text
# .github/workflows/ci.yml (excerpt)
- name: Lint and format check
  run: |
    npx biome check .
    npx eslint .
```

Biome also has `biome ci`, which runs the same checks as `check` but never writes a file, and that makes it the safer command for a pipeline. Either way, these are the commands from your editor and your hook, now enforced on every push and pull request. [[testing]] builds out the rest of that CI job, with the test suite and coverage. Together, the three layers catch unclean code early, for the convenience of the author, and block it at the gate for everyone else if it slips through.

```mistakes
- **Relying on the editor alone.** Format-on-save only helps the people who configured it. The pre-commit hook and CI make the standard apply to everyone, including the person who just cloned the repository.
- **Committing hooks and expecting them to travel.** Git does not copy `.git/hooks` when you clone. Use Husky or a configured `core.hooksPath` to share them, or every contributor starts with no hook.
- **Linting the whole repository on every commit.** On a large codebase that is slow enough that people switch the hook off. Scope it to the staged files with lint-staged, so the hook stays fast.
- **Skipping CI because the hook exists.** Anyone can bypass a hook with `--no-verify`. CI is the only check that nobody can skip, so the same commands belong there too.
```

## Practice

```task
id: lf-editor-hook
title: Write a pre-commit hook that blocks a messy file
goal: |
  Work in `~/lab/linting-and-formatting/hook`. The setup writes a messy `tax.ts` and an executable hook script, `pre-commit`, that runs `biome check` on it and exits with `1` when the check fails. Run `sh pre-commit`, and confirm that it blocks, which means that it prints `commit blocked` and exits with `1`. Then format the file with `biome check --write tax.ts`, and confirm that the hook now passes.

  One check writes a fresh messy file, confirms that `biome check` fails on it, and prints `blocked`. The last formats `tax.ts`, runs `biome check tax.ts` again, and must print exactly:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/hook
  cd /home/learner/lab/linting-and-formatting/hook
  printf 'export const tax=(n:number)=>n*0.2\n' > tax.ts
  printf '#!/bin/sh\nif ! biome check tax.ts; then\n  echo "commit blocked" >&2\n  exit 1\nfi\n' > pre-commit
  chmod +x pre-commit
hints:
  - 'Run `sh pre-commit` first and watch it block on the unformatted file.'
  - 'Fix the file with `biome check --write tax.ts`.'
  - 'After the fix, `biome check tax.ts` prints `No fixes applied` and exits with 0.'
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
