---
id: repository-diagnostics
title: "Repository diagnostics"
summary: "Git can describe a repository for you: `git repo info` and `git repo structure` print facts, `git bugreport` fills in a form, and `git diagnose` packs an archive. Each one reveals more than the last, and the most useful one puts your config file — identity, remote URL and all — into a zip you were about to email. This lesson collects all four and then reads them the way the person receiving them would."
minutes: 85
objectives:
  - "Print machine-readable repository facts with `git repo info --all`"
  - "Read the reference and object tables `git repo structure` produces, in both formats"
  - "Write a `git bugreport` with a fixed filename and identify its two sections"
  - "Show that a bug report carries no identity, remote or path by default"
  - "Collect `git diagnose` in stats mode and list the three files it archives"
  - "Collect it in all mode and see which parts of `.git` are added — and which are not"
  - "Find a credential inside a diagnostics archive with a single scan"
  - "Redact at the source and prove the next archive is clean"
sources:
  - title: "git-diagnose(1)"
    url: https://git-scm.com/docs/git-diagnose
  - title: "git-bugreport(1)"
    url: https://git-scm.com/docs/git-bugreport
  - title: "git-repo(1)"
    url: https://git-scm.com/docs/git-repo
resources:
  - title: "git-credential(1)"
    url: https://git-scm.com/docs/git-credential
    kind: reference
    note: "Where a password belongs instead of in a remote URL."
  - title: "git-count-objects(1)"
    url: https://git-scm.com/docs/git-count-objects
    kind: reference
    note: "The older, narrower view of the same object statistics."
---

## Facts without a story

```console runnable
$ git repo info --all
layout.bare=false
layout.shallow=false
object.format=sha1
references.format=files

$ git repo structure
| Repository structure | Value    |
| -------------------- | -------- |
| * References         |          |
|   * Count            |    1     |
|     * Branches       |    1     |
|     * Tags           |    0     |
|     * Remotes        |    0     |
|     * Others         |    0     |
|                      |          |
| * Reachable objects  |          |
|   * Count            |   21     |
|     * Commits        |    6     |
|     * Trees          |    7     |
|     * Blobs          |    8     |
|     * Tags           |    0     |
|   * Inflated size    | 2.13 KiB |
|     * Commits        | 1.24 KiB |
|     * Trees          |  659 B   |
|     * Blobs          |  258 B   |
|     * Tags           |    0 B   |
|   * Disk size        | 1.94 KiB |
|     * Commits        |  924 B   |
|     * Trees          |  746 B   |
|     * Blobs          |  321 B   |
|     * Tags           |    0 B   |

$ git repo structure --format=keyvalue | head -8
references.branches.count=1
references.tags.count=0
references.remotes.count=0
references.others.count=0
objects.commits.count=6
objects.trees.count=7
objects.blobs.count=8
objects.tags.count=0
```

`git repo info` answers questions about how the repository is laid out: not bare, not shallow, SHA-1 objects, `files` reference backend. `git repo structure` counts what is in it — one branch, no tags, twenty-one reachable objects split into six commits, seven trees and eight blobs, with inflated and on-disk sizes for each kind.

The table is for reading. `--format=keyvalue` is for scripts, and it is the same numbers with names you can `grep` for. Neither command prints a path, an author, a remote or a file name, which makes them the two commands you can paste into a public issue without reading them first.

## The form Git fills in for you

```console runnable
$ GIT_EDITOR=true git bugreport -o ../out -s lesson
Created new report at '../out/git-bugreport-lesson.txt'.

$ ls ../out
git-bugreport-lesson.txt

$ sed -n "1,3p" ../out/git-bugreport-lesson.txt
Thank you for filling out a Git bug report!
Please answer the following questions to help us understand your issue.


$ grep -n "^\[" ../out/git-bugreport-lesson.txt
18:[System Info]
40:[Enabled Hooks]

$ sed -n "19,22p;33,37p" ../out/git-bugreport-lesson.txt
git version:
git version 2.53.0
cpu: aarch64
no commit associated with this build
default-hash: sha1
uname: Linux 6.12.76-linuxkit #1 SMP Sat Jul 11 11:18:11 UTC 2026 aarch64
compiler info: gnuc: 15.2
libc info: glibc: 2.43
$SHELL (typically, interactive shell): <unset>

$ grep -c "day@yard.example" ../out/git-bugreport-lesson.txt
0

$ grep -c "labpass" ../out/git-bugreport-lesson.txt
0
```

`git bugreport` writes a template with the questions a maintainer will ask anyway, then appends what it knows about the build. `-o` chooses the directory and `-s` the filename suffix, which is how this report is called `git-bugreport-lesson.txt` instead of carrying a timestamp. The command opens the file in an editor when it finishes, so a scripted run needs `GIT_EDITOR=true`, as here.

Two sections follow the questionnaire. `[System Info]` is the build: version, architecture, hash implementations, the kernel string, compiler and libc. `[Enabled Hooks]` lists the hooks that would actually run — `pre-commit` here, because this repository has one installed.

The last two commands are the ones worth remembering. The report contains no identity and no credential: the counts are zero. A bug report is the safe thing to attach, and Git says so in the file — *you can delete any lines you don't wish to share* — because the review is still yours to do.

## Diagnostics, the narrow version

```console runnable
$ git diagnose -o ../stats -s lesson 2>&1 | tail -5
Repository root: /home/learner/lab/maintenance-and-integrity/diag/yard
Available space on '/home/learner/lab/maintenance-and-integrity/diag/yard': 195.27 GiB (mount flags 0x1000)

Diagnostics complete.
All of the gathered info is captured in '../stats/git-diagnostics-lesson.zip'

$ unzip -Z1 ../stats/git-diagnostics-lesson.zip
diagnostics.log
packs-local.txt
objects-local.txt

$ unzip -p ../stats/git-diagnostics-lesson.zip diagnostics.log | grep -n "Repository root"
17:Repository root: /home/learner/lab/maintenance-and-integrity/diag/yard

$ unzip -p ../stats/git-diagnostics-lesson.zip objects-local.txt | head -4
Object directory stats for /home/learner/lab/maintenance-and-integrity/diag/yard/.git/objects:
56 :       1 files
94 :       1 files
84 :       1 files
```

`git diagnose` is the heavier tool. In its default `stats` mode it prints the same build information, adds the repository root and the free space on its filesystem, and writes a zip with three files: the log of what it just printed, a pack listing, and the fan-out of the loose object directories.

Notice what has already changed. The log holds an absolute path, so the archive says where you work and what the directory is called. That is not a secret, but it is more than the bug report gave away, and it is the first thing to look at when the recipient is a stranger.

## Diagnostics, everything mode

```console runnable
$ git diagnose -o ../all -s lesson --mode=all 2>&1 | tail -2
Diagnostics complete.
All of the gathered info is captured in '../all/git-diagnostics-lesson.zip'

$ unzip -Z1 ../all/git-diagnostics-lesson.zip | head -8
diagnostics.log
packs-local.txt
objects-local.txt
.git/COMMIT_EDITMSG
.git/description
.git/config
.git/index
.git/HEAD

$ unzip -Z1 ../all/git-diagnostics-lesson.zip | wc -l
26

$ unzip -Z1 ../all/git-diagnostics-lesson.zip | grep -c "^.git/objects/"
0
```

`--mode=all` adds the contents of `.git` itself: the config, the index, `HEAD`, the reflogs, and every file in `hooks` — twenty-six entries here against the three from stats mode.

One thing it does not add is `objects`. The last command counts zero entries under `.git/objects/`, which is why an archive of a large repository stays small and why none of your file contents travel in it. What travels instead is metadata: branch names, file names in the index, the hooks somebody wrote, and the config.

## Reading it the way the recipient will

```console runnable
$ unzip -p ../all/git-diagnostics-lesson.zip .git/config | grep -n "url ="
10:	url = https://day:labpass@git.example.com/yard.git

$ unzip -p ../all/git-diagnostics-lesson.zip .git/config | grep -n "email ="
8:	email = day@yard.example

$ unzip -p ../all/git-diagnostics-lesson.zip "*" 2>/dev/null | grep -c labpass
1
```

There it is. The config in the archive carries the author identity on line 8 and, on line 10, a remote URL with a password in it. One scan over every file in the archive finds it, and that scan — `unzip -p <archive> "*"` piped into a search for whatever you must not share — is the review step that turns `--mode=all` from a liability into a tool.

Remote URLs are the usual offender, because a URL with credentials in it works, so people keep them. Index entries and reflogs are the next: file names from a private tree and branch names like `fix-for-customer-acme` say a great deal about work nobody agreed to publish.

## Redacting at the source

```console runnable
$ git remote set-url origin https://git.example.com/yard.git

$ git config get remote.origin.url
https://git.example.com/yard.git

$ git diagnose -o ../all -s clean --mode=all 2>&1 | tail -2
Diagnostics complete.
All of the gathered info is captured in '../all/git-diagnostics-clean.zip'

$ unzip -p ../all/git-diagnostics-clean.zip .git/config | grep -n "url ="
10:	url = https://git.example.com/yard.git

$ unzip -p ../all/git-diagnostics-clean.zip "*" 2>/dev/null | grep -c labpass
0
```

The fix is not to edit the zip. It is to stop the repository from holding the secret: give the remote its clean URL and let a credential helper supply the password, as [[configuration-and-credentials]] sets up. The next archive has the same contents minus the credential, and the scan comes back empty.

Doing it this way fixes the actual problem. An edited archive still leaves the password in `.git/config`, where the next diagnose, the next backup and the next person with read access to your home directory will find it.

## Practice

```task
id: diag-describe-the-repository
title: Describe the repository
goal: |
  Work in `~/lab/maintenance-and-integrity/describe/yard`.

  Collect four facts in their `key=value` form, each on its own line, using the scriptable output of the two `git repo` subcommands. Write four files in the directory above the yard:

  - `../commits.txt`: the reachable commit count;
  - `../refs.txt`: the branch count;
  - `../format.txt`: the object format;
  - `../bare.txt`: whether the repository is bare.
hints:
  - '`git repo structure --format=keyvalue` and `git repo info --format=keyvalue --all`.'
  - 'Each line is already `key=value`; `grep` for the key you want.'
  - 'Keep the whole line, not only the value.'
checks:
  - name: Six commits
    run: "cd /home/learner/lab/maintenance-and-integrity/describe && cat commits.txt"
    expect: "objects.commits.count=6"
  - name: One branch
    run: "cd /home/learner/lab/maintenance-and-integrity/describe && cat refs.txt"
    expect: "references.branches.count=1"
  - name: SHA-1 objects
    run: "cd /home/learner/lab/maintenance-and-integrity/describe && cat format.txt"
    expect: "object.format=sha1"
  - name: Not bare
    run: "cd /home/learner/lab/maintenance-and-integrity/describe && cat bare.txt"
    expect: "layout.bare=false"
setup: |
  DIAG_DIR=/home/learner/lab/maintenance-and-integrity/describe
  @include shared/diag-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/describe/yard
  git repo structure --format=keyvalue | grep "^objects.commits.count=" > ../commits.txt
  git repo structure --format=keyvalue | grep "^references.branches.count=" > ../refs.txt
  git repo info --format=keyvalue --all | grep "^object.format=" > ../format.txt
  git repo info --format=keyvalue --all | grep "^layout.bare=" > ../bare.txt
  cat ../commits.txt ../refs.txt ../format.txt ../bare.txt
```

```task
id: diag-write-a-bugreport
title: Write a bug report
goal: |
  Work in `~/lab/maintenance-and-integrity/report/yard`.

  Write a bug report into `../out` with the filename suffix `check`, without an editor opening, then describe it. Write four files in the directory above the yard:

  - `../files.txt`: the number of files the command produced in `../out`;
  - `../sections.txt`: the number of `[section]` headings in the report;
  - `../hook.txt`: the single hook listed under `[Enabled Hooks]`;
  - `../identity.txt`: the number of lines in the report that mention `day@yard.example`.
hints:
  - '`GIT_EDITOR=true git bugreport -o ../out -s check`.'
  - 'A heading is a line that starts with `[`.'
  - 'The hooks section is the last one in the file.'
checks:
  - name: One report
    run: "cd /home/learner/lab/maintenance-and-integrity/report && cat files.txt"
    expect: "1"
  - name: Two sections
    run: "cd /home/learner/lab/maintenance-and-integrity/report && cat sections.txt"
    expect: "2"
  - name: The installed hook
    run: "cd /home/learner/lab/maintenance-and-integrity/report && cat hook.txt"
    expect: "pre-commit"
  - name: No identity in it
    run: "cd /home/learner/lab/maintenance-and-integrity/report && cat identity.txt"
    expect: "0"
setup: |
  DIAG_DIR=/home/learner/lab/maintenance-and-integrity/report
  @include shared/diag-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/report/yard
  GIT_EDITOR=true git bugreport -o ../out -s check > /dev/null
  ls ../out | wc -l > ../files.txt
  R=../out/git-bugreport-check.txt
  grep -c "^\[" "$R" > ../sections.txt
  sed -n '/^\[Enabled Hooks\]/,$p' "$R" | sed -n '2p' > ../hook.txt
  grep -c "day@yard.example" "$R" > ../identity.txt
  cat ../files.txt ../sections.txt ../hook.txt ../identity.txt
```

```task
id: diag-archive-contents
title: Look inside the archives
goal: |
  Work in `~/lab/maintenance-and-integrity/archive/yard`.

  Collect diagnostics twice — once in the default mode into `../stats` and once in all mode into `../all`, both with the filename suffix `check` — then describe the two archives. Write four files in the directory above the yard:

  - `../stats.txt`: the number of entries in the stats archive;
  - `../config.txt`: the number of entries in the all archive whose name is `.git/config`;
  - `../objects.txt`: the number of entries in the all archive under `.git/objects/`;
  - `../root.txt`: the number of lines in the archived `diagnostics.log` that start with `Repository root`.
hints:
  - '`git diagnose -o ../stats -s check` and `git diagnose -o ../all -s check --mode=all`.'
  - '`unzip -Z1 <archive>` lists entry names, one per line.'
  - '`unzip -p <archive> <entry>` writes one entry to standard output.'
checks:
  - name: Three files in stats mode
    run: "cd /home/learner/lab/maintenance-and-integrity/archive && cat stats.txt"
    expect: "3"
  - name: The config travels
    run: "cd /home/learner/lab/maintenance-and-integrity/archive && cat config.txt"
    expect: "1"
  - name: The objects do not
    run: "cd /home/learner/lab/maintenance-and-integrity/archive && cat objects.txt"
    expect: "0"
  - name: And the log says where you were
    run: "cd /home/learner/lab/maintenance-and-integrity/archive && cat root.txt"
    expect: "1"
setup: |
  DIAG_DIR=/home/learner/lab/maintenance-and-integrity/archive
  @include shared/diag-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/archive/yard
  git diagnose -o ../stats -s check > /dev/null 2>&1
  git diagnose -o ../all -s check --mode=all > /dev/null 2>&1
  unzip -Z1 ../stats/git-diagnostics-check.zip | wc -l > ../stats.txt
  unzip -Z1 ../all/git-diagnostics-check.zip | grep -c "^\.git/config$" > ../config.txt
  unzip -Z1 ../all/git-diagnostics-check.zip | grep -c "^\.git/objects/" > ../objects.txt
  unzip -p ../all/git-diagnostics-check.zip diagnostics.log | grep -c "^Repository root" > ../root.txt
  cat ../stats.txt ../config.txt ../objects.txt ../root.txt
```

```task
id: diag-redact-before-sharing
title: Redact before sharing
goal: |
  Work in `~/lab/maintenance-and-integrity/redact/yard`, whose remote URL has a password in it.

  Collect an all-mode archive into `../first` with suffix `one`, scan it, fix the repository so the credential is no longer stored, then collect a second archive into `../second` with suffix `two` and scan that. Write four files in the directory above the yard:

  - `../before.txt`: the number of lines in the first archive that mention `labpass`;
  - `../url.txt`: the remote URL after the fix;
  - `../after.txt`: the same count for the second archive;
  - `../identity.txt`: the number of `email =` lines in the second archive's config.
hints:
  - '`unzip -p <archive> "*" 2>/dev/null` writes every entry to standard output in one go.'
  - '`git remote set-url origin <clean url>` rewrites the stored URL.'
  - 'The identity is not the thing being redacted here; check that it survived.'
checks:
  - name: The password was in the first one
    run: "cd /home/learner/lab/maintenance-and-integrity/redact && cat before.txt"
    expect: "1"
  - name: A URL without a credential
    run: "cd /home/learner/lab/maintenance-and-integrity/redact && cat url.txt"
    expect: "https://git.example.com/yard.git"
  - name: And not in the second
    run: "cd /home/learner/lab/maintenance-and-integrity/redact && cat after.txt"
    expect: "0"
  - name: The rest of the config is unchanged
    run: "cd /home/learner/lab/maintenance-and-integrity/redact && cat identity.txt"
    expect: "1"
setup: |
  DIAG_DIR=/home/learner/lab/maintenance-and-integrity/redact
  @include shared/diag-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/redact/yard
  git diagnose -o ../first -s one --mode=all > /dev/null 2>&1
  unzip -p ../first/git-diagnostics-one.zip "*" 2>/dev/null | grep -c labpass > ../before.txt
  git remote set-url origin https://git.example.com/yard.git
  git config get remote.origin.url > ../url.txt
  git diagnose -o ../second -s two --mode=all > /dev/null 2>&1
  unzip -p ../second/git-diagnostics-two.zip "*" 2>/dev/null | grep -c labpass > ../after.txt
  unzip -p ../second/git-diagnostics-two.zip .git/config | grep -c "email =" > ../identity.txt
  cat ../before.txt ../url.txt ../after.txt ../identity.txt
```

## Check yourself

```quiz
id: diag-which-to-attach
question: "A maintainer asks for information about a repository you cannot share the contents of. Which collection is safe to attach without reading it first?"
options:
  - id: a
    text: "`git repo info` and `git repo structure` — counts, sizes and layout, with no paths, identities, remotes or file names"
    correct: true
  - id: b
    text: "`git diagnose --mode=stats`, because stats mode never copies files out of `.git`"
  - id: c
    text: "`git bugreport`, because it asks you to fill in the answers yourself"
  - id: d
    text: "Any of them — none of these commands reads repository configuration"
explanation: |
  The `git repo` subcommands print facts about shape and size and nothing else. A bug report is close behind and usually fine, but it still lists your enabled hooks and build details, so it deserves the read-through its own text asks for. Stats-mode diagnostics already carry the absolute path of the repository, and all-mode carries the config.
```

```quiz
id: diag-all-mode-objects
question: "An all-mode diagnostics archive of a repository with two gigabytes of history comes out at a few hundred kilobytes. Why?"
options:
  - id: a
    text: "`.git/objects` is not copied — the archive takes config, index, refs, logs and hooks, plus statistics about the objects"
    correct: true
  - id: b
    text: "The objects are included but deduplicated against the pack index"
  - id: c
    text: "All mode stores only objects changed in the last thirty days"
  - id: d
    text: "Zip compresses packs extremely well, since they are already delta-encoded"
explanation: |
  All mode is about the repository's configuration and state, not its content. That keeps the archive small and keeps your file contents out of it, but everything that describes the work — branch names, the index's file list, hooks, remotes — is in there.
```

```quiz
id: diag-redaction-place
question: "You find a password inside a diagnostics archive. What is the right fix?"
options:
  - id: a
    text: "Change the repository so it no longer stores the credential, then collect a new archive"
    correct: true
  - id: b
    text: "Unzip the archive, edit the config, zip it back up and send that"
  - id: c
    text: "Collect in stats mode instead, which never includes the config"
  - id: d
    text: "Send it anyway — the archive is only readable by the maintainer you send it to"
explanation: |
  Editing the archive leaves the password where it was, so the next archive, the next backup and anybody with read access to the directory still has it. Moving the credential out of the URL and into a helper fixes the archive as a side effect. Stats mode avoids this particular leak but also avoids the information the maintainer asked for.
```

```quiz
id: diag-scan-step
question: "Which command reviews a whole diagnostics archive for a string you must not share?"
options:
  - id: a
    text: "`unzip -p <archive> \"*\" | grep -c <string>` — every entry written to standard output and searched in one pass"
    correct: true
  - id: b
    text: "`unzip -Z1 <archive> | grep <string>` — the entry listing contains each file's contents"
  - id: c
    text: "`git diagnose --check <string>`, which refuses to write an archive that matches"
  - id: d
    text: "`zipgrep` only; `unzip` cannot read entries without extracting them to disk"
explanation: |
  `unzip -p` writes entries to standard output, and a wildcard selects all of them, so one pipeline reads the archive without unpacking it anywhere. `unzip -Z1` lists names only — useful for seeing *that* `.git/config` is in there, not for seeing what it says.
```
