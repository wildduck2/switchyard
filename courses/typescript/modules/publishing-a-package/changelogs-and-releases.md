---
id: changelogs-and-releases
title: "Changelogs and releases"
summary: "Versions and changelogs kept by hand drift the moment more than one person is committing, and the usual answer in the ecosystem is Changesets. Each pull request adds a small file that declares its own bump and a note for humans, and a release step adds them up. It bumps the version by the largest bump, writes the CHANGELOG and leaves the package ready to publish. This lesson walks a real Changesets flow from `init` to a generated `CHANGELOG.md`, then has you write changesets and reproduce what the release step would write."
minutes: 24
objectives:
  - "Explain the problem that Changesets solves, which is recording the intent of each change instead of bumping the version by hand"
  - "Write a changeset file that declares the bump of a package and a note"
  - "Read `changeset status` to see the pending release"
  - "Run `changeset version` to turn changesets into a version bump and a CHANGELOG"
  - "Describe how the release runs in CI through a version pull request"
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
    note: "The conventions that a good changelog follows, grouped by type of change and written for humans, which the `CHANGELOG.md` that Changesets generates broadly mirrors."
  - title: "Changesets: common questions"
    url: https://github.com/changesets/changesets/blob/main/docs/common-questions.md
    kind: docs
    note: "Answers to the questions that come up on a real project, such as prereleases, ignoring packages, fixed and linked versioning and the snapshot release flow."
---

## The problem: versions drift

On a project with one person, you can bump the version and write the changelog by hand. The moment a second person is merging pull requests, that breaks down. Two pull requests both want to bump the version, the changelog attracts merge conflicts and someone always forgets. The release turns into digging through the git log to work out what changed and how big a bump it deserves.

*Changesets* moves the decision to where the knowledge is. When you make a change, you add a small file that says, in your own words, what changed and whether it is a patch, a minor or a major. The file travels in the same pull request. At release time, a single command reads every pending changeset and works out the new version, where the largest bump wins. It writes the `CHANGELOG.md` and deletes the changesets that it used. Nobody has to reconstruct anything.

## A changeset is a file

Install the tool and set it up.

```console
$ npm install --save-dev @changesets/cli

added 40 packages, and audited 41 packages in 542ms

6 packages are looking for funding
  run `npm fund` for details

found 0 vulnerabilities
```

npm reports how many packages it added and checked, the time it took and how many of them ask for funding, and the audit found no known vulnerabilities. The counts and the time vary. These lines are from version 3.0.3 of `@changesets/cli`, and the version moves.

`changeset init` creates a `.changeset/` folder with a config and a README. In version 3, it asks four questions first. Press Enter at each one to take the default.

```console
$ npx changeset init
🦋 changeset v3.0.3

A new Changeset configuration is being initialized...

◇  Should the GitHub integration be used for changelogs?
No
◇  Should changeset files and version bumps be automatically committed?
No
◇  Should packages be published publicly or privately by default?
Private
◇  Which base branch should be used?


Changesets initialization is complete.
The .changeset folder has been updated with:
- config.json (customized based on the provided preferences)
- README.md (a quick guide for using changesets)
```

Each question shows its answer on the line below it once you press Enter.

- The GitHub integration would add links to pull requests and authors in the changelog. The default leaves it out.
- Automatic commits would make the tool commit changeset files and version bumps itself. The default leaves committing to you.
- The default access is `Private`, which matches the default of npm for a scoped package. A public package sets `"access": "public"` here or in `publishConfig`.
- The base branch defaults to `main`, and the answer line stays empty when you take that default.

The answers land in `.changeset/config.json` as `"changelog"`, `"commit": false`, `"access": "restricted"` and `"baseBranch": "main"`. The command needs a real terminal for its questions, so it fails when a script runs it without one.

A changeset is plain Markdown with a small frontmatter, listing the packages and their bump levels, then the note. `npx changeset` with no arguments asks which packages changed, at what bump and with what summary, and then writes the file. In version 3, you can also give all of that as flags.

```console
$ npx changeset add --minor @acme/widget -m 'Add a `format` option to `render()` for compact output.'
🦋 changeset v3.0.3

Summary of changesets:
minor:  @acme/widget

Changeset added - you can now commit it!
If you want to modify or expand on the changeset summary, you can find it here:
.changeset/ten-chefs-enter.md
```

The summary repeats the bump and the package, and the last line names the new file. The tool picks a random name of three words, so yours differs. The file holds this.

```text
---
"@acme/widget": minor
---

Add a `format` option to `render()` for compact output.
```

That is the whole format. The frontmatter maps each changed package to `patch`, `minor` or `major`, and the body is the changelog line that consumers will read. You commit this file with the code change that it describes.

## See the pending release

Before releasing, `changeset status` reports what the pending changesets would do, which is which packages bump and by how much.

```console
$ npx changeset status
🦋 changeset v3.0.3

Packages to be bumped:
- minor
  - @acme/widget
```

The packages are grouped by bump, and here there is one, `@acme/widget`, at `minor`. With `--verbose`, each package also shows its next version, `@acme/widget -> 1.3.0`, and the changeset files behind it.

This is the command that a CI check runs on a pull request, because it fails when a package changed and no changeset says how. On a branch where the package changed without a changeset, it prints this.

```text
Some packages have been changed but no changesets were found. Run changeset add to resolve this error.
If this change doesn't need a release, run changeset add --empty.
🦋 Exited with code 1
```

The exit status is `1`, which fails the check. A change that needs no release, such as a fix to a test, gets an empty changeset from `changeset add --empty`. Either way, `status` answers what the next release will be without changing anything.

```quiz
id: car-why-changesets
question: "What is the main thing that Changesets changes about how a release is cut?"
options:
  - text: "Each change declares its own bump and note when it is made, and a release step adds them up, because nobody should have to bump the version and write the changelog by hand later"
    correct: true
  - "It publishes to npm without authentication, because it has its own token"
  - "It replaces semver with a versioning scheme of its own, because semver cannot count changes"
  - "It prevents breaking changes from being merged, because `status` rejects majors"
explain: "Changesets records the intent of each change, and the bump and the note travel with the pull request in a small file. The release step collects those files into a version bump and a generated changelog, which removes the manual step at release time that kept causing conflicts. It still uses semver, still needs authentication to publish and does not block breaking changes. It documents them."
```

## changeset version applies them

The release step is two commands. `changeset version` uses up the pending changesets. It bumps `package.json`, writes `CHANGELOG.md` or adds to its top and deletes the changeset files. Start from `@acme/widget` at `1.2.0`, with the minor changeset above committed.

```console
$ npx changeset version
🦋 changeset v3.0.3

All files have been updated. Review them and commit at your leisure

$ grep version package.json
  "version": "1.3.0",

$ cat CHANGELOG.md
# @acme/widget

## 1.3.0

### Minor Changes

- cec2129: Add a `format` option to `render()` for compact output.
```

The minor changeset moved `1.2.0` to `1.3.0` and became a changelog entry under a `Minor Changes` heading. The short hash in front of the note is the commit that added the changeset, so yours differs. A changeset that was never committed gives a line with no hash. The changeset file is gone, because the release used it up. If several changesets were pending, the version would move by the largest bump among them, and each note would be listed.

After `changeset version`, the second command, `changeset publish`, runs `npm publish` for each package whose new version is not on the registry yet. It does not build anything, so your build runs before it. It also creates a git tag for each package that it publishes, and you push those tags with `git push --follow-tags`. `changeset publish-plan` shows what `publish` would do, without publishing.

## In CI: the version pull request

On a real project, you do not run these commands locally. The Changesets GitHub Action watches your default branch. When changesets are pending, it opens a pull request titled "Version Packages" that runs `changeset version` for you, and it keeps that pull request updated. The diff of that pull request is the proposed release, with the version bumps and the changelog entries there to review. Merging it triggers `changeset publish`, so merging that pull request is the act of releasing. Contributors only ever write changeset files. The version bump, the changelog and the publish are automated from there.

```mistakes
- **Merging a change with no changeset.** Nothing records the bump, so the release misses it. A CI check that runs `changeset status` exits with `1` and catches the missing changeset before the merge.
- **Choosing the bump by the size of the diff instead of by its effect.** A one-line change that widens a return type is a major, and a thousand-line internal refactor is a patch. The bump reflects the effect on consumers.
- **Editing `CHANGELOG.md` or the version by hand.** `changeset version` owns both. Edits by hand collide with the next generated release, so put the prose in the changeset instead.
- **Committing the version bump as part of a feature pull request.** Keep feature pull requests to code plus a changeset, and let the version pull request own the bump and the changelog.
- **Writing a terse changeset note.** The body is what consumers read in the changelog. Write it for them, saying what changed and what to do, not `fix stuff`.
```

## Practice

```task
id: car-write-changeset
title: Write a valid changeset
goal: |
  Work in `~/lab/publishing-a-package/changes`, a project with a `.changeset/` folder already set up. You have added a feature to `@acme/widget`, a new optional `locale` argument on `format()`. Adding an optional argument is a minor change. Write a changeset file at `.changeset/add-locale.md` whose frontmatter maps `"@acme/widget"` to `minor`, with a one-line note describing the change.

  The check reads the frontmatter and the body of the file, and prints `ok` when the frontmatter has `"@acme/widget": minor` and the note is longer than 10 characters.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/changes/.changeset
  cat > /home/learner/lab/publishing-a-package/changes/.changeset/config.json <<'EOF'
  {
    "$schema": "https://unpkg.com/@changesets/config@4.0.1/schema.json",
    "baseBranch": "main",
    "access": "restricted",
    "format": "auto",
    "changelog": "@changesets/cli/changelog",
    "commit": false,
    "ignore": [],
    "fixed": [],
    "linked": [],
    "updateInternalDependencies": "patch"
  }
  EOF
hints:
  - 'The file is Markdown, with a frontmatter block between two `---` lines, then the note.'
  - 'The frontmatter line is `"@acme/widget": minor`, with the package name in quotes.'
  - 'The body after the closing `---` is the changelog line, so make it a real sentence.'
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
  In `~/lab/publishing-a-package/release-sim`, `@acme/widget` is at `1.4.0`, and the pending changesets add up to a minor release. Without running the tool, reproduce what `changeset version` would do.

  - Bump `package.json` to `1.5.0`.
  - Write a `CHANGELOG.md` whose top entry is a `## 1.5.0` section under the package heading, with a `### Minor Changes` list of at least one bullet.

  One check prints the version, and must print exactly:

  ```
  1.5.0
  ```

  The other reads `CHANGELOG.md`, and prints `ok` when it has the `## 1.5.0` heading, the `### Minor Changes` heading and a bullet.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/release-sim
  printf '{\n  "name": "@acme/widget",\n  "version": "1.4.0",\n  "license": "MIT"\n}\n' > /home/learner/lab/publishing-a-package/release-sim/package.json
hints:
  - 'A minor bump from `1.4.0` is `1.5.0`, so set that in `package.json`.'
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
