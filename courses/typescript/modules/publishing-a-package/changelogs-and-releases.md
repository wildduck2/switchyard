---
id: changelogs-and-releases
title: "Changelogs and releases"
summary: "Hand-maintained versions and changelogs drift the moment more than one person is committing, so the ecosystem's answer is Changesets: each pull request drops a small file declaring its own bump and a human-readable note, and a release step adds them up — bumping the version by the largest bump, writing the CHANGELOG, and leaving the package ready to publish. This lesson walks a real Changesets flow from `init` to a generated `CHANGELOG.md`, then has you author changesets and reproduce what the release step would write."
minutes: 24
objectives:
  - "Explain the problem Changesets solves: per-change intent instead of a manual version bump"
  - "Write a changeset file that declares a package's bump and a note"
  - "Read `changeset status` to see the pending release"
  - "Run `changeset version` to apply changesets into a version bump and CHANGELOG"
  - "Describe how the release runs in CI via a version PR"
sources:
  - title: "Changesets (repository and docs)"
    url: https://github.com/changesets/changesets
  - title: "Changesets: adding a changeset"
    url: https://github.com/changesets/changesets/blob/main/docs/adding-a-changeset.md
  - title: "Changesets: automating with the GitHub Action"
    url: https://github.com/changesets/action
resources:
  - title: "Keep a Changelog"
    url: https://keepachangelog.com/en/1.1.0/
    kind: reference
    note: "The conventions a good changelog follows — grouped by change type, written for humans — which Changesets' generated `CHANGELOG.md` broadly mirrors."
  - title: "Changesets: common questions"
    url: https://github.com/changesets/changesets/blob/main/docs/common-questions.md
    kind: docs
    note: "Answers to the questions that come up on a real project: prereleases, ignoring packages, fixed/linked versioning, and the snapshot release flow."
---

## The problem: versions drift

On a one-person project you can bump the version and write the changelog by hand. The moment a second person is merging pull requests, that breaks down: two PRs both want to bump the version, the changelog becomes a merge-conflict magnet, and someone always forgets. The release turns into archaeology — reading the git log to reconstruct what changed and how big a bump it deserves.

**Changesets** moves the decision to where the knowledge is. When you make a change, you add a small file that says, in your own words, what changed and whether it is a patch, minor or major. The file rides along in the same PR. At release time a single command reads every pending changeset, works out the new version (the largest bump wins), writes the `CHANGELOG.md`, and deletes the changesets it consumed. No one reconstructs anything.

## A changeset is a file

Install the tool and initialise it. `changeset init` creates a `.changeset/` folder with a config and a README:

```console
$ npm install --save-dev @changesets/cli

$ npx changeset init
🦋  Thanks for choosing changesets to help manage your versioning and publishing.
🦋
🦋  You should be set up to start using changesets now!
🦋
🦋  info We have added a `.changeset` folder, and a couple of files to help you out:
🦋  info - .changeset/README.md contains information about using changesets
🦋  info - .changeset/config.json is our default config
```

Normally you run `npx changeset` and answer prompts — which packages changed, at what bump, with what summary — and it writes the file. The file itself is plain Markdown with a small frontmatter: the packages and their bump levels, then the note. Here is one for a minor change to `@acme/widget`:

```text
---
"@acme/widget": minor
---

Add a `format` option to `render()` for compact output.
```

That is the whole format. The frontmatter maps each changed package to `patch`, `minor` or `major`; the body is the changelog line consumers will read. You commit this file with the code change it describes.

## See the pending release

Before releasing, `changeset status` reports what the accumulated changesets would do — which packages bump and by how much:

```console
$ npx changeset status
🦋  info Packages to be bumped at patch:
🦋  info
🦋  - @acme/widget
🦋  ---
🦋  info NO packages to be bumped at minor
🦋  ---
🦋  info NO packages to be bumped at major
```

This is the command a CI check runs on a pull request to confirm a changeset is present (or deliberately absent). It answers "what will the next release be?" without changing anything.

```quiz
id: car-why-changesets
question: "What is the main thing Changesets changes about how a release is cut?"
options:
  - text: "Each change declares its own bump and note at the time it is made; a release step adds them up, instead of someone bumping the version and writing the changelog by hand later"
    correct: true
  - "It publishes to npm without needing authentication"
  - "It replaces semver with its own versioning scheme"
  - "It prevents breaking changes from being merged"
explain: "Changesets records intent per change — the bump and the note travel with the PR in a small file. The release step aggregates those files into a version bump and a generated changelog, removing the manual, conflict-prone step of editing the version and changelog at release time. It still uses semver, still needs auth to publish, and does not block breaking changes — it documents them."
```

## changeset version applies them

The release step is two commands. `changeset version` consumes the pending changesets: it bumps `package.json`, writes (or prepends to) `CHANGELOG.md`, and deletes the changeset files. Starting from `@acme/widget` at `1.2.0` with the minor changeset above:

```console
$ npx changeset version
🦋  All files have been updated. Review them and commit at your leisure

$ cat package.json | grep version
  "version": "1.3.0",

$ cat CHANGELOG.md
# @acme/widget

## 1.3.0

### Minor Changes

- Add a `format` option to `render()` for compact output.
```

The minor changeset moved `1.2.0` to `1.3.0` and became a changelog entry under a `Minor Changes` heading. The changeset file is gone — consumed into the release. If several changesets were pending, the version would move by the largest bump among them, and each note would be listed. After `changeset version`, the second command, `changeset publish`, builds and runs `npm publish` for each package whose version is newer than the registry's, and pushes the git tags.

## In CI: the version PR

On a real project you do not run these locally. The Changesets GitHub Action watches your default branch: when changesets are pending, it opens (and keeps updated) a **"Version Packages" pull request** that runs `changeset version` for you. The PR's diff *is* the proposed release — the version bumps and the changelog entries, there to review. Merging it triggers `changeset publish`, so the act of merging that PR is the act of releasing. Contributors only ever write changeset files; the version bump, the changelog, and the publish are automated from there.

```mistakes
- **Merging a change with no changeset.** Nothing records the bump, so the release misses it. A `changeset status` CI check catches a missing changeset before merge.
- **Choosing the bump by diff size instead of by impact.** A one-line change that narrows a type is a major; a thousand-line internal refactor is a patch. The bump reflects the effect on consumers.
- **Editing `CHANGELOG.md` or the version by hand.** `changeset version` owns both. Hand edits collide with the next generated release; put the prose in the changeset instead.
- **Committing the generated version bump as part of a feature PR.** Keep feature PRs to code plus a changeset; let the release (the version PR) own the bump and changelog.
- **Writing a terse changeset note.** The body is what consumers read in the changelog. Write it for them — what changed and what to do — not `fix stuff`.
```

## Practice

```task
id: car-write-changeset
title: Write a valid changeset
goal: |
  Work in `~/lab/publishing-a-package/changes`, a project with a `.changeset/` folder already initialised. You just added a feature to `@acme/widget`: a new optional `locale` argument on `format()`. Adding an optional argument is a **minor** change. Write a changeset file at `.changeset/add-locale.md` whose frontmatter maps `"@acme/widget"` to `minor`, with a one-line note describing the change.

  The check parses the file's frontmatter and body.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/changes/.changeset
  printf '{\n  "$schema": "https://unpkg.com/@changesets/config/schema.json",\n  "changelog": "@changesets/cli/changelog",\n  "commit": false,\n  "access": "restricted",\n  "baseBranch": "main"\n}\n' > /home/learner/lab/publishing-a-package/changes/.changeset/config.json
hints:
  - 'The file is Markdown: a `---` frontmatter block, then the note.'
  - 'Frontmatter line: `"@acme/widget": minor` (the package name quoted).'
  - 'The body after the closing `---` is the changelog line; make it a real sentence.'
checks:
  - name: The changeset declares a minor bump for the package with a note
    run: cd /home/learner/lab/publishing-a-package/changes && node -e "const fs=require('fs');const t=fs.readFileSync('.changeset/add-locale.md','utf8');const m=t.match(/^---\s*([\s\S]*?)\s*---\s*([\s\S]*)$/);if(!m){console.log('no-frontmatter');process.exit(0)}const fm=m[1],body=m[2].trim();console.log(/\"@acme\/widget\"\s*:\s*minor/.test(fm) && body.length>10 ? 'ok':'wrong')"
    expect: ok
solution: |
  cd ~/lab/publishing-a-package/changes
  cat > .changeset/add-locale.md <<'EOF'
  ---
  "@acme/widget": minor
  ---

  Add an optional `locale` argument to `format()` for locale-aware output.
  EOF
```

```task
id: car-apply-release
title: Reproduce what changeset version writes
goal: |
  In `~/lab/publishing-a-package/release-sim`, `@acme/widget` is at `1.4.0` and you have decided the pending changesets add up to a **minor** release. Without running the tool, reproduce what `changeset version` would do: bump `package.json` to `1.5.0`, and write a `CHANGELOG.md` whose top entry is a `## 1.5.0` section under the package heading with a `### Minor Changes` list.

  The checks read the bumped version and the changelog's top section.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/release-sim
  printf '{\n  "name": "@acme/widget",\n  "version": "1.4.0",\n  "license": "MIT"\n}\n' > /home/learner/lab/publishing-a-package/release-sim/package.json
hints:
  - 'A minor bump from `1.4.0` is `1.5.0`; set it in `package.json`.'
  - 'The changelog starts `# @acme/widget`, then `## 1.5.0`, then `### Minor Changes`, then a `- ` bullet.'
  - 'You can edit `package.json` by hand or with `npm version minor --no-git-tag-version`.'
checks:
  - name: The version is bumped to 1.5.0
    run: cd /home/learner/lab/publishing-a-package/release-sim && node -e "console.log(require('./package.json').version)"
    expect: 1.5.0
  - name: The changelog's top section records the minor release
    run: cd /home/learner/lab/publishing-a-package/release-sim && node -e "const fs=require('fs');const c=fs.readFileSync('CHANGELOG.md','utf8');console.log(/##\s*1\.5\.0/.test(c) && /###\s*Minor Changes/.test(c) && /\n\s*-\s+\S/.test(c) ? 'ok':'wrong')"
    expect: ok
solution: |
  cd ~/lab/publishing-a-package/release-sim
  npm version minor --no-git-tag-version
  cat > CHANGELOG.md <<'EOF'
  # @acme/widget

  ## 1.5.0

  ### Minor Changes

  - Add a `locale` option to `format()` for locale-aware output.
  EOF
```
