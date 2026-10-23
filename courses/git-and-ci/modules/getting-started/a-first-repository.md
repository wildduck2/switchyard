---
id: a-first-repository
title: A first repository
summary: "Turn two ordinary files into a repository, choose what enters the first commit, and read the result back with status and log. Record a second version of the opening hours, clone the repository by its local path, and distinguish files Git tracks from a new file it only notices."
minutes: 30
objectives:
  - Initialize an existing project on main without changing its files
  - Distinguish untracked, staged, modified and clean files in git status
  - Select files with git add and record their staged content with git commit -m
  - Read the branch, identity, date and message in a commit and its log entry
  - Clone a local repository and verify its history and source
sources:
  - title: "Pro Git, 1.8 Summary"
    url: https://git-scm.com/book/en/v2/Getting-Started-Summary
  - title: "Pro Git, 2.1 Getting a Git Repository"
    url: https://git-scm.com/book/en/v2/Git-Basics-Getting-a-Git-Repository
  - title: "Pro Git, 2.2 Recording Changes to the Repository"
    url: https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository
  - title: "git-init"
    url: https://git-scm.com/docs/git-init
  - title: "git-commit"
    url: https://git-scm.com/docs/git-commit
resources:
  - title: "A tutorial introduction to Git"
    url: https://git-scm.com/docs/gittutorial
    kind: reference
    note: "Git's own first-session tutorial, also available offline as git help tutorial, with a small project and changes you can inspect."
  - title: "Software Carpentry: Tracking Changes"
    url: https://swcarpentry.github.io/git-novice/04-changes.html
    kind: guide
    note: "Another careful walk through add, commit and status, with exercises about what each step records."
  - title: "git-status: output"
    url: https://git-scm.com/docs/git-status#_output
    kind: reference
    note: "The full meaning of each status letter and both columns; useful when a new combination appears."
  - title: "git-clone"
    url: https://git-scm.com/docs/git-clone
    kind: reference
    note: "What clone creates, how it chooses a destination and branch, and the special behavior of clones made from local paths."
---

## Start with the files

Pro Git ends its opening chapter with Git installed and an identity configured. Its next chapter begins with two ways to get a repository: initialize a directory of your own, or clone one that already has a history. This lesson does both, on the same machine, so you can see what each creates. The distinction is described in [Getting a Git Repository](https://git-scm.com/book/en/v2/Git-Basics-Getting-a-Git-Repository).

Each lesson resets the sandbox's user configuration. Set a name and address here even if you set them in *Setting up Git*, then make a small project:

```console runnable
$ mkdir -p ~/lab/getting-started/a-first-repository

$ cd ~/lab/getting-started/a-first-repository

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir bakery

$ cd bakery

$ printf 'Hillside Bakery\n' > README.md

$ printf 'seven until two\n' > hours.txt

$ ls
README.md
hours.txt
```

The first two commands create and enter this lesson's directory. `mkdir bakery` gives the project its own folder inside it, and `cd bakery` puts the shell there. The two `git config set --global` commands supply the identity needed for a commit; they make no repository and print nothing on success.

`printf` writes text, and `\n` ends the line. `>` sends the output into a file, creating it or replacing its contents. The two files are ordinary files: `README.md` says whose project this is, and `hours.txt` says when the shop opens. `ls` prints their names. Nothing has recorded a version yet.

A repository does not require an empty directory. Most projects have files before they have history; initialization is what gives those files somewhere to acquire a past.

## Initialization is not a snapshot

```console runnable
$ git init -b main
Initialized empty Git repository in /home/learner/lab/getting-started/a-first-repository/bakery/.git/

$ ls -a
.
..
.git
README.md
hours.txt

$ git status
On branch main

No commits yet

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	README.md
	hours.txt

nothing added to commit but untracked files present (use "git add" to track)
```

`git init -b main` creates the repository and chooses `main` for its initial branch. The explicit `-b` makes this work the same way whether or not an initial branch default has been configured. Its one output line names the new `.git` directory; **empty** means there are no commits.

The `ls -a` listing shows what changed. `.` is the current directory, `..` is its parent, and `.git` is new. `README.md` and `hours.txt` are still there. `-a` includes names beginning with a dot, which ordinary `ls` omits. The working files are beside the repository's metadata; they have not been moved into `.git`.

Read the longer `git status` output before learning to abbreviate it:

- **`On branch main`** names the branch this work belongs to.
- **`No commits yet`** says there is no recorded snapshot to compare against.
- **`Untracked files:`** lists files present on disk but not yet entered in the index. Git can see them; it is not recording them.
- **The `git add <file>...` hint** tells you how to choose files for the next commit. The angle-bracketed text is a placeholder, and the dots mean you can name more than one file.
- **`README.md` and `hours.txt`** are the two untracked paths.
- **`nothing added to commit but untracked files present`** says why a commit at this point would have no selected content.

Git has not contacted a server. There is no hosting account, remote address or upload in this operation. The directory now has its own repository, but a repository with no commits has no history of these files.

```quiz
id: first-init-does-not-record
question: You run git init -b main in a folder containing two files. What has Git recorded about their contents?
options:
  - Both files are in the first commit
  - Both files are staged automatically
  - text: No snapshot yet; initialization creates the repository, and you still choose and commit files
    correct: true
  - Only files whose names do not begin with a dot
explain: Initialization creates the metadata directory. The status listing still calls both files untracked, and there are no commits.
```

## Choose what the first commit will contain

Add just one file, then ask the same question again:

```console runnable
$ git add README.md

$ git status
On branch main

No commits yet

Changes to be committed:
  (use "git rm --cached <file>..." to unstage)
	new file:   README.md

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	hours.txt

```

`git add README.md` is silent on success. It puts the file's current content in the **index**, also called the **staging area**, where the next ordinary commit will get its snapshot. It also makes this new file tracked.

The branch and **`No commits yet`** lines are unchanged. What changed is the grouping:

- **`Changes to be committed:`** now contains **`new file: README.md`**. That path is staged for inclusion in the first snapshot.
- **`git rm --cached <file>...`** is Git's hint for removing a newly added path from the index before the first commit, while retaining the working file. This lesson is keeping the file. The next lesson covers unstaging after a commit exists.
- **`Untracked files:`** still contains **`hours.txt`**, with the same `git add` hint. Choosing the README did not choose its neighbor.

A commit here would contain only the README. That is not a failure or an accident: it is the selection you made. Bring in the hours too, and review the selection:

```console runnable
$ git add hours.txt

$ git status --short
A  README.md
A  hours.txt

$ git diff --cached --stat
 README.md | 1 +
 hours.txt | 1 +
 2 files changed, 2 insertions(+)
```

`git status --short` condenses the groups into two columns and a path. In **`A  README.md`**, the **A** in the first column means added in the index, and the blank second column means there is no further change to that file in the working tree. The same is true for `hours.txt`. The extra space before each path separates the status columns from the name.

`git diff --cached --stat` summarizes the difference between the proposed snapshot and the last commit. There is no last commit here, so the comparison treats every staged file as new:

- **`README.md | 1 +`** names the path, counts one changed line, and draws one `+` for an insertion.
- **`hours.txt | 1 +`** says the same for the hours.
- **`2 files changed, 2 insertions(+)`** totals the selected change. There are no deletions because neither file existed in an earlier snapshot.

The word `cached` is an older name for the index. You will also see `--staged`, a synonym for this option. *The working tree, the index and HEAD* compares both sides of the index in full; here it is enough to review the staged content before recording it.

## Write the first commit and read it back

```console runnable
$ git commit -m "Open the bakery"
[main (root-commit) 1851beb] Open the bakery
 2 files changed, 2 insertions(+)
 create mode 100644 README.md
 create mode 100644 hours.txt

$ git status
On branch main
nothing to commit, working tree clean

$ git log
commit 1851beb4b1f6a9ddc886fbf08aad040fde1ed442
Author: John Doe <john@example.com>
Date:   Mon Oct 19 19:34:18 2026 +0000

    Open the bakery
```

`git commit -m "Open the bakery"` makes a commit from the index. `-m` supplies the message directly, so an editor does not open. A useful message tells a reader what this change accomplishes. The first commit establishes the bakery's files; a later message will say why its hours changed.

The commit summary is compact, but none of its fields is decorative:

- **`main`** is the branch updated by the commit.
- **`(root-commit)`** means this commit has no parent. It starts this history.
- **`1851beb`** is the abbreviated object name of the commit captured here. Yours can differ because identity and time contribute to a commit's name.
- **`Open the bakery`** is the subject you supplied with `-m`.
- **`2 files changed, 2 insertions(+)`** counts the two one-line files in the new snapshot.
- **`create mode 100644`**, once per path, says a new regular non-executable file was recorded. This is Git's stored mode, not a listing of ownership or modification time.

The next `git status` has lost both the untracked and staged sections. **`nothing to commit, working tree clean`** means the tracked working files and index agree with the new commit, with no untracked files reported here. A clean working tree does not mean an empty directory. The project is still there; there is simply no outstanding difference for status to report.

`git log` supplies the durable record behind that summary:

- **`commit 1851beb4b1f6a9ddc886fbf08aad040fde1ed442`** is the full name of the same commit.
- **`Author: John Doe <john@example.com>`** is the configured author identity recorded in it.
- **`Date: Mon Oct 19 19:34:18 2026 +0000`** is its author date, with the offset from UTC. Your own clock will produce your own date.
- **The indented `Open the bakery`** is the message, separated from the metadata by a blank line.

These are records of the commit, not a fresh reading of the current configuration. If you change your configured email tomorrow, this entry will still describe the commit made today. [[inspecting-history]] uses log options to choose and format those records.

```quiz
id: first-commit-selection
question: You stage README.md but leave hours.txt untracked, then make an ordinary commit with -m. Which file enters that first snapshot?
options:
  - Both files, because they share a directory
  - text: Only README.md, because it is the file you put in the index
    correct: true
  - Neither, because a commit needs at least two files
  - Only hours.txt, because untracked means new
explain: An ordinary commit records the index. A file appearing in the untracked section is visible to status but has not been selected for the snapshot.
```

## Change a tracked file

The bakery opens an hour earlier. Replace the hours, then inspect the difference before recording it:

```console runnable
$ printf 'six until two\n' > hours.txt

$ git status --short
 M hours.txt

$ git diff -- hours.txt
diff --git a/hours.txt b/hours.txt
index 5566595..8725465 100644
--- a/hours.txt
+++ b/hours.txt
@@ -1 +1 @@
-seven until two
+six until two
```

The `printf` command uses `>` again, so it replaces the old line; `>>` would append another line. Status now says **` M hours.txt`**. The first column is blank: there is no staged change. **M** in the second column means the working file differs from the index. A tracked file stays tracked when you edit it, but its new content is not automatically staged.

The diff is short enough to read all of it:

- **`diff --git a/hours.txt b/hours.txt`** identifies the two sides of the comparison. `a/` and `b/` are labels for before and after, not directories you created.
- **`index 5566595..8725465 100644`** gives abbreviated names for the file content on those two sides and its unchanged mode. Those names identify blobs, not commits.
- **`--- a/hours.txt`** labels the old side; **`+++ b/hours.txt`** labels the new side. The three signs introduce filenames; they are not three lines of changes.
- **`@@ -1 +1 @@`** says the displayed hunk begins at line 1 on each side and contains one line on each side. A count of one is omitted in this notation.
- **`-seven until two`** is the old line removed; **`+six until two`** is the new line inserted.

`-- hours.txt` limits this comparison to the named path. The separator makes it explicit that the following word is a path; *The command line and paths* shows why that matters for names that Git could also read as revisions or options.

The edit is still only on disk. Stage this version and record the reason:

```console runnable
$ git add hours.txt

$ git commit -m "Open an hour earlier"
[main ce43db7] Open an hour earlier
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git log --oneline
ce43db7 Open an hour earlier
1851beb Open the bakery

$ git status
On branch main
nothing to commit, working tree clean
```

`git add` is the same command you used for a new file. This time it updates the index's content for a path already tracked. `git commit` makes **`ce43db7`**, and the summary has no `(root-commit)` because this commit has the first one as its parent.

**`1 file changed, 1 insertion(+), 1 deletion(-)`** is the old hours line replaced by the new one. Git counts inserted and deleted lines; it does not print a separate category for a line edited in place. The new snapshot also retains the unchanged README, even though that path does not appear in the change summary.

`git log --oneline` shows the new commit first, then its parent. Each row contains an abbreviated name and the first line of the message. Two rows now tell the story: the bakery opened, then its opening time moved earlier. The final clean status confirms that this edit has made it all the way into history.

## Start from someone else's history

The other route to a repository is cloning. Use a local path here; this needs neither a network connection nor an account:

```console runnable
$ cd ~/lab/getting-started/a-first-repository

$ git clone bakery bakery-copy
Cloning into 'bakery-copy'...
done.

$ cd bakery-copy

$ git log --oneline
ce43db7 Open an hour earlier
1851beb Open the bakery

$ git status
On branch main
Your branch is up to date with 'origin/main'.

nothing to commit, working tree clean

$ git remote -v
origin	/home/learner/lab/getting-started/a-first-repository/bakery (fetch)
origin	/home/learner/lab/getting-started/a-first-repository/bakery (push)
```

`git clone bakery bakery-copy` takes a source repository and a destination directory. **`Cloning into 'bakery-copy'...`** reports that destination; **`done.`** completes the local copy operation. Clone creates the destination's repository and checks out its working files. There is no reason to run `git init` in the clone afterward.

The two log rows contain exactly the same commit names as the source. Clone copied the recorded history; it did not replay the file creation as new commits with new authors and dates. The destination has its own index and working tree, ready for its own next change.

Status has one extra sentence: **`Your branch is up to date with 'origin/main'.`** `origin` is the default name clone gives the source, and `origin/main` is the clone's local record of that source branch. Status compares against this local record; it has not asked the source whether something changed since cloning. [[remotes-and-collaboration]] covers updating that record with fetch.

`git remote -v` makes the remembered source visible. Both rows start with **`origin`**, both give the absolute sandbox path of `bakery`, and their final labels distinguish **`(fetch)`**, where new history is read from, and **`(push)`**, where local history would be sent. A remembered destination does not mean a push has happened. This lesson only clones and reads.

## A file can be visible without being tracked

Add a note in the clone and compare two listings:

```console runnable
$ printf 'Try Sunday opening\n' > ideas.txt

$ git status --short
?? ideas.txt

$ git ls-files
README.md
hours.txt
```

Status prints **`?? ideas.txt`**, the two-question-mark spelling for an untracked path. `git ls-files`, without extra options, lists paths in the index: **`README.md`** and **`hours.txt`**. The idea is visible to status but absent from that list.

This is a useful boundary. A directory can contain tracked project files and untracked notes or generated files at the same time. Ordinary commits take their snapshot from the index, so this note is not included unless you add it. Choosing named files makes that decision visible. `git add .` can include new files under the current directory too; use it after checking what is there, not as an automatic response to every status message.

Ignoring selected untracked files is a separate choice. [[everyday-git]] introduces `.gitignore`, along with moving files, removing them from tracking and staging parts of a change. An ignored file is still not made into a commit merely by existing on disk.

```quiz
id: first-clone-and-notes
question: You clone a repository and create ideas.txt without adding it. What does the clone contain?
options:
  - Only the latest files, with no earlier commits
  - A new commit that includes ideas.txt
  - text: The copied history and tracked files, plus an untracked local note
    correct: true
  - A link to the source that stops working as soon as the source moves
explain: Clone brings the repository's history and checks out its files. Creating another working file afterward does not put it in the index or in a commit.
```

```mistakes
- **Expecting init to record the existing files.** It creates the repository. Status still calls the files untracked until you add them.
- **Treating add as a one-time registration.** It also stages the current content of an already tracked file. Later edits need a later add if they belong in the next commit.
- **Reading clean as empty.** It means no outstanding changes are reported, not that your files have disappeared.
- **Expecting commit to include every working file.** The ordinary commit shown here records the index. Untracked files and unstaged edits stay outside it.
- **Using a displayed commit hash as a required answer.** Your identity and time can produce a different commit name. Compare the commits in your own repositories when checking a clone.
- **Running init after clone.** Clone already created a repository and checked out a snapshot. Inspect it with status and log.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: first-build-a-project
title: Record a two-file project
goal: |
  Create `~/lab/getting-started/a-first-repository/first` as a repository on `main`. Make `menu.txt` contain the single line `sourdough`, and `hours.txt` the single line `seven until two`.

  Configure a name and email, then record both files in one first commit with the message `Publish the opening menu`. Leave the working tree clean.
hints:
  - '`mkdir -p` makes the directory; enter it before running `git init -b main`.'
  - 'Set `user.name` and `user.email` locally after initialization so committing works even on a fresh lesson machine.'
  - 'Add both named files, then use `git commit -m` and check `git status`.'
checks:
  - name: The repository is on main
    run: git -C /home/learner/lab/getting-started/a-first-repository/first rev-parse --abbrev-ref HEAD
    expect: main
  - name: The snapshot contains exactly the two requested paths
    run: git -C /home/learner/lab/getting-started/a-first-repository/first ls-tree --name-only HEAD
    expect: |
      hours.txt
      menu.txt
  - name: The committed contents are correct and the working tree is clean
    run: cd /home/learner/lab/getting-started/a-first-repository/first && test -z "$(git status --porcelain)" && git show HEAD:menu.txt && git show HEAD:hours.txt
    expect: |
      sourdough
      seven until two
  - name: One commit records the requested message
    run: cd /home/learner/lab/getting-started/a-first-repository/first && git rev-list --count HEAD && git log -1 --format=%s
    expect: |
      1
      Publish the opening menu
solution: |
  mkdir -p /home/learner/lab/getting-started/a-first-repository/first
  cd /home/learner/lab/getting-started/a-first-repository/first
  git init -b main
  git config set --local user.name 'John Doe'
  git config set --local user.email john@example.com
  printf 'sourdough\n' > menu.txt
  printf 'seven until two\n' > hours.txt
  git add menu.txt hours.txt
  git commit -m 'Publish the opening menu'
  git status
```

```task
id: first-clone-a-project
title: Copy a recorded history
goal: |
  The button below creates a repository in `~/lab/getting-started/a-first-repository/source`.

  Clone it to `~/lab/getting-started/a-first-repository/copy`. Keep its source as `origin` and its current commit unchanged. Inside the clone, write the number of commits reachable from HEAD into `count.txt`, with nothing else in the file.
setup: |
  @include shared/bakery-start.sh
hints:
  - '`git clone SOURCE DESTINATION` can use an ordinary local path as the source.'
  - '`git rev-list --count HEAD` counts the history; redirect its output into count.txt.'
checks:
  - name: The clone remembers the prepared source
    run: git -C /home/learner/lab/getting-started/a-first-repository/copy config get --local remote.origin.url
    expect: /home/learner/lab/getting-started/a-first-repository/source
  - name: The clone has the same current commit as the source
    run: cd /home/learner/lab/getting-started/a-first-repository/copy && git cat-file -e 'HEAD^{commit}' && test "$(git rev-parse HEAD)" = "$(git -C ../source rev-parse --verify HEAD)" && echo same
    expect: same
  - name: The report matches the history actually in the clone
    run: cd /home/learner/lab/getting-started/a-first-repository/copy && test -s count.txt && test "$(cat count.txt)" = "$(git rev-list --count HEAD)" && echo same
    expect: same
solution: |
  cd /home/learner/lab/getting-started/a-first-repository
  git clone source copy
  cd copy
  git log --oneline
  git rev-list --count HEAD > count.txt
```

```task
id: first-choose-one-change
title: Commit the hours and leave the menu for later
goal: |
  The button below creates `~/lab/getting-started/a-first-repository/changes` with a committed menu and opening hours, and configures a local identity.

  Change the hours to the single line `six until two`. Add `rye` as a second line in `menu.txt`. Commit only the changed hours, with the message `Open earlier`, leaving the menu edit unstaged and present on disk.
setup: |
  BAKERY_START=/home/learner/lab/getting-started/a-first-repository/changes
  @include shared/bakery-start.sh
hints:
  - 'Use `>` to replace hours.txt and `>>` to append to menu.txt.'
  - 'Name only hours.txt when you run git add; review the selection with `git diff --cached --stat`.'
  - 'After committing, status should still show a working-tree modification to menu.txt.'
checks:
  - name: The new hours are committed
    run: git -C /home/learner/lab/getting-started/a-first-repository/changes show HEAD:hours.txt
    expect: six until two
  - name: The menu is unchanged in the commit and has the new line only in the working tree
    run: cd /home/learner/lab/getting-started/a-first-repository/changes && git show HEAD:menu.txt && cat menu.txt && git status --short | sed 's/^/|/'
    expect: |
      sourdough
      sourdough
      rye
      | M menu.txt
  - name: A second commit records the hours change with nothing left staged
    run: cd /home/learner/lab/getting-started/a-first-repository/changes && git diff --cached --quiet && git rev-list --count HEAD && git log -1 --format=%s
    expect: |
      2
      Open earlier
solution: |
  cd /home/learner/lab/getting-started/a-first-repository/changes
  printf 'six until two\n' > hours.txt
  printf 'rye\n' >> menu.txt
  git add hours.txt
  git diff --cached --stat
  git commit -m 'Open earlier'
  git status --short
```
