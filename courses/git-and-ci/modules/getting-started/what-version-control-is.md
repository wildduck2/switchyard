---
id: what-version-control-is
title: What version control is
summary: "Three copies of a folder cannot say which one is current, what differs, or why anyone changed it. Turn the same folder into a Git repository, watch the first commit fail because Git does not know who you are, then read the history back: what changed, who changed it, when and why. Clone it, move the original away, and see which operations still work."
minutes: 25
objectives:
  - Say what a version control system records, and why copies of a folder are not one
  - Tell local, centralized and distributed version control apart, and name what each one cannot do
  - Turn a folder into a repository with git init, git add and git commit
  - Read a project's history with git log, git show and git diff
  - Say what a clone holds, and which operations need the other repository
sources:
  - title: "Pro Git, 1.1 About Version Control"
    url: https://git-scm.com/book/en/v2/Getting-Started-About-Version-Control
  - title: "git-init"
    url: https://git-scm.com/docs/git-init
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
  - title: "git-clone"
    url: https://git-scm.com/docs/git-clone
  - title: "gittutorial"
    url: https://git-scm.com/docs/gittutorial
resources:
  - title: "Version Control with Subversion, chapter 1"
    url: https://svnbook.red-bean.com/en/1.7/svn.basic.html
    kind: book
    note: "The centralized model described by its own documentation: one server, working copies, revision numbers. Worth reading once to see what Git changed."
  - title: "A Visual Git Reference"
    url: https://marklodato.github.io/visual-git-guide/index-en.html
    kind: reference
    note: "Mark Lodato draws what each command does to commits, the index and the working tree. One page, and it covers most of this course."
  - title: "Oh My Git!"
    url: https://ohmygit.org/
    kind: tool
    note: "An open source game about Git: every level is a real repository, and it draws the graph as you change it."
  - title: "git(1)"
    url: https://git-scm.com/docs/git
    kind: reference
    note: "The manual page for the git command itself: the options that come before the subcommand, and the list of everything it ships."
---

## Three copies of a folder

Everyone invents version control the first time they are afraid of losing work. The usual invention is a copy of the folder. Build one and see how far it goes. The project is a two-file website:

```console runnable
$ mkdir -p ~/lab/getting-started/what-version-control-is
$ cd ~/lab/getting-started/what-version-control-is
$ mkdir site
```

```console runnable
$ cat > site/index.html <<'HTML'
<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Hillside Bakery</title>
    <link rel="stylesheet" href="style.css" />
  </head>
  <body>
    <h1>Hillside Bakery</h1>
  </body>
</html>
HTML
```

```console runnable
$ cat > site/style.css <<'CSS'
body {
  font-family: system-ui, sans-serif;
  margin: 2rem;
}
CSS
```

`cat > FILE <<'WORD'` writes everything up to the next line that is only `WORD` into `FILE`. The quotes around `'HTML'` stop the shell from touching what is between them, so the text arrives exactly as written. It is the shortest way to put a known file on a machine, and this course uses it in every lesson.

```console runnable
$ ls -l --time-style=+%H:%M:%S site
total 8
-rw-r--r-- 1 learner learner 219 19:10:06 index.html
-rw-r--r-- 1 learner learner  63 19:10:06 style.css
```

Two files, 219 and 63 bytes, both written at 19:10:06. `--time-style=+%H:%M:%S` asks `ls` for hours, minutes and seconds instead of its usual date, because everything in this lesson happens inside a minute.

Now the invention. Copy the folder before changing it:

```console runnable
$ cp -r site site-backup
```

Add a line to the page, and take another copy, the one you are sure is the good one:

```console runnable
$ sed -i 's|<h1>Hillside Bakery</h1>|<h1>Hillside Bakery</h1>\n    <p>Sourdough, every morning from seven.</p>|' site/index.html
$ cp -r site site-final
```

`sed -i 's|OLD|NEW|' FILE` replaces the first match of `OLD` with `NEW` inside the file, in place. Here it puts a paragraph after the heading; `\n` in the replacement is a newline, and `|` is the separator instead of the usual `/` so the slashes in `</h1>` need no escaping.

Then keep working, as people do:

```console runnable
$ sed -i 's|margin: 2rem;|margin: 2rem;\n  line-height: 1.5;|' site/style.css
```

Three folders now:

```console runnable
$ ls -l --time-style=+%H:%M:%S
total 12
drwxr-xr-x 2 learner learner 4096 19:10:10 site
drwxr-xr-x 2 learner learner 4096 19:10:06 site-backup
drwxr-xr-x 2 learner learner 4096 19:10:08 site-final
```

That listing is everything the folder-copy system knows: three names, three sizes that are the size of a directory entry and not of anything you wrote, and three times. Ask it the three questions a project actually raises.

**Which one is current?** The times say `site` was touched last, at 19:10:10. They say nothing about `site-final`, whose name claims to be the finished one. A name is a promise nobody kept.

**What is different?** The listing cannot tell you; `diff` has to look:

```console runnable
$ diff -rq site-backup site
Files site-backup/index.html and site/index.html differ
Files site-backup/style.css and site/style.css differ
```

```console runnable
$ diff -rq site-final site
Files site-final/style.css and site/style.css differ
```

`diff -r` compares two folders by walking into them, and `-q` only reports which files differ instead of printing the differences. So `site-backup` is two files behind, `site-final` one. To see the difference itself, drop `-q` and name the two files:

```console runnable
$ diff -u site-final/style.css site/style.css
--- site-final/style.css	2026-10-19 19:10:08.393914009 +0000
+++ site/style.css	2026-10-19 19:10:10.402914010 +0000
@@ -1,4 +1,5 @@
 body {
   font-family: system-ui, sans-serif;
   margin: 2rem;
+  line-height: 1.5;
 }
```

`-u` prints the unified format you will see for the rest of this course: the two files with their times, `@@ -1,4 +1,5 @@` saying the piece shown starts at line 1 and grew from 4 lines to 5, and one `+` line for what was added. Git's own output is this format, and [[everyday-git]] reads it line by line.

**Why was it changed?** Nothing in the folder can answer that, ever. The reason a line was added lived in the head of whoever added it, and the copies did not record it.

A fourth question is worse than all of them: it is now 19:10, three folders exist, and deleting the wrong one is one keystroke away.

## What a version control system records

"Version control is a system that records changes to a file or set of files over time so that you can recall specific versions later" (Pro Git, *About Version Control*). Recording the changes, rather than keeping copies of the result, is what answers the questions above: a change has an author, a time, a reason and a before.

Pro Git tells the story in three steps, and each step is still in use somewhere today.

### Local version control

"One of the more popular VCS tools was a system called RCS … RCS works by keeping patch sets (that is, the differences between files) in a special format on disk; it can then re-create what any file looked like at any point in time by adding up all the patches" (Pro Git). This is the folder copy, made honest: one machine, one project, a real record of each change, and a way back to any version of a file.

What it cannot do is let two people work on the same project.

### Centralized version control

"To deal with this problem, Centralized Version Control Systems (CVCSs) were developed. These systems (such as CVS, Subversion, and Perforce) have a single server that contains all the versioned files, and a number of clients that check out files from that central place" (Pro Git). Everyone sees everyone else's work, and an administrator controls who may change what.

The cost is in the word *single*: "the most obvious is the single point of failure that the centralized server represents. If that server goes down for an hour, then during that hour nobody can collaborate at all or save versioned changes to anything they're working on" (Pro Git). In the centralized model the history lives on the server, not in your checkout, so a lost server with no backup takes the project's past with it.

Subversion is still a reasonable choice for some projects, and its own book (in this lesson's resources) describes the model well. This course is about the other kind.

### Distributed version control

"This is where Distributed Version Control Systems (DVCSs) step in. In a DVCS (such as Git, Mercurial or Darcs), clients don't just check out the latest snapshot of the files; rather, they fully mirror the repository, including its full history" (Pro Git). Every copy is a repository: it can answer every question about the past on its own, and it can take new commits with nothing else running anywhere.

"Thus, if any server dies, and these systems were collaborating via that server, any of the client repositories can be copied back up to the server to restore it. Every clone is really a full backup of all the data" (Pro Git). The last section of this lesson does exactly that on your sandbox: it moves the original repository away and the clone keeps working.

```quiz
id: what-vcs-records
question: What does a version control system record that a folder of copies does not?
options:
  - The size of each file
  - text: Each change, with its author, its time and the reason for it
    correct: true
  - A faster way to copy folders
  - The file permissions
explain: "`diff` can recover what differs between two copies at any time. Who changed it and why is gone forever unless something recorded it."
```

```quiz
id: centralized-weakness
question: In a centralized system such as Subversion, what happens to your ability to see the project's history when the server is unreachable?
options:
  - text: It goes with the server; the history lives there, not in your checkout
    correct: true
  - Nothing, every checkout holds the full history
  - Only the newest revision is unavailable
  - The history is rebuilt from your working copy
explain: A centralized checkout holds one snapshot plus the bookkeeping to talk to the server. Pro Git calls the server a single point of failure for exactly this reason. A clone of a distributed repository holds the history itself.
```

## The same folder, as a repository

Keep the files; change what is around them. `git init` makes the folder a repository:

```console runnable
$ cd site
$ git init -b main
Initialized empty Git repository in /home/learner/lab/getting-started/what-version-control-is/site/.git/
```

- **`git init`** creates a repository for the folder you are in. It does not touch your files.
- **`-b main`** names the first branch `main`. Without it, Git uses the value of the `init.defaultBranch` setting, and prints a long hint when that setting is missing; [[configuration-and-credentials]] sets it once and for all.
- **Initialized empty Git repository in …/site/.git/** names what was created: one folder, `.git`, holding the whole repository. *Empty* means no commits yet, not no files.

```console runnable
$ ls -a
.
..
.git
index.html
style.css
```

`ls -a` shows names beginning with a dot too. Your two files are untouched and `.git` is new. Everything Git knows about this project is in there, which is why deleting `.git` turns the project back into a folder, and why copying the folder copies the repository with it. [[git-internals]] opens `.git` file by file.

```console runnable
$ git status --short --branch
## No commits yet on main
?? index.html
?? style.css
```

`git status` is the command you will run more than any other: it says where you are and what is not yet recorded.

- **`--short`** prints one line per file instead of paragraphs of advice.
- **`--branch`** adds the first line, `## No commits yet on main`: you are on branch `main`, which has nothing in it.
- **`??`** means Git has never heard of this file. It is not in the last commit, and it is not waiting to go into the next one.

Nothing is recorded by accident. You choose what goes into a commit:

```console runnable
$ git add .
```

`git add` puts a file's current content where the next commit will pick it up, a place Git calls the **index** (also called the staging area). `.` is the folder you are in, so this adds both files. No output means it worked. The lesson *The working tree, the index and HEAD* in this module follows one change through that place, and [[everyday-git]] uses it to build commits a line at a time.

Then the commit, which is where a first-time Git stops you:

```console runnable
$ git commit -m "The first version of the site"; echo "exit $?"
Author identity unknown

*** Please tell me who you are.

Run

  git config --global user.email "you@example.com"
  git config --global user.name "Your Name"

to set your account's default identity.
Omit --global to set the identity only in this repository.

fatal: unable to auto-detect email address (got 'learner@node1.(none)')
exit 128
```

Read this error; it is the one every Git user meets once. A commit records **who** made it, so Git refuses to write one until it knows. The last line shows what it tried: it guessed `learner@node1.(none)` from your user name and the machine's host name, and `(none)` is the machine having no domain, which makes the address unusable. `echo "exit $?"` prints the exit status of the command before it, `128`: Git's status for "I will not do this", and a number [[debugging-and-automation]] puts to work in scripts.

The commands in the message are Git's older spelling, which still works. The modern one is a subcommand:

```console runnable
$ git config set --global user.name "John Doe"
$ git config set --global user.email "john@example.com"
```

Use your own name and an address you read; the examples in this lesson show `John Doe <john@example.com>` where your own will appear. `--global` means *for this user on this machine*, not *for every machine*, and *Setting up Git* later in this module explains the three places settings live and how to see which one won.

Now the commit:

```console runnable
$ git commit -m "The first version of the site"
[main (root-commit) 4756b0d] The first version of the site
 2 files changed, 17 insertions(+)
 create mode 100644 index.html
 create mode 100644 style.css
```

- **`-m`** gives the commit message on the command line. Without it, Git opens an editor; *Setting up Git* chooses which one.
- **`[main (root-commit) 4756b0d]`**: the commit landed on branch `main`; it is a **root commit**, one with no parent, which happens exactly once in a repository's life; and `4756b0d` is the first seven characters of its name. That name is a hash of the commit's content, which is why your own output shows different characters: your name, your address and your clock went into it. *Git history and design*, the next lesson, takes that name apart.
- **`2 files changed, 17 insertions(+)`**: both files are new, so all 17 lines count as added.
- **`create mode 100644 index.html`**: the file is new in this commit, with mode `100644`, a regular non-executable file. [[attributes-and-portability]] covers the one other mode Git stores, and why it stores so few.

```console runnable
$ git log --oneline
4756b0d The first version of the site
```

One commit, one line: its abbreviated name and its subject. A history has started.

Make a second change, and this time watch `git status` before adding anything:

```console runnable
$ sed -i 's|from seven.|from seven, and a long table to sit at.|' index.html
$ git status --short
 M index.html
```

`M` in the second column means **modified in the working tree, and not added to the index**: the file on disk differs from the last commit, and the next commit would not include the change. The first column, blank here, is the index's side of the same question, and the lesson *The working tree, the index and HEAD* reads both columns properly.

```console runnable
$ git add index.html
$ git commit -m "Say that there is somewhere to sit"
[main 2297114] Say that there is somewhere to sit
 1 file changed, 1 insertion(+), 1 deletion(-)
```

No `(root-commit)` this time: `2297114` has `4756b0d` as its parent, which is how a history becomes a chain. `1 insertion(+), 1 deletion(-)` is one line rewritten: Git compares content, and a changed line is the old one gone and a new one in its place.

## Reading the history back

```console runnable
$ git log --oneline
2297114 Say that there is somewhere to sit
4756b0d The first version of the site
```

Newest first, which is how every Git command that walks history prints it. `--oneline` is a summary; the full form is what Git actually stored:

```console runnable
$ git log
commit 2297114a858f05e5fc2afae19f7176a97b247e4e
Author: John Doe <john@example.com>
Date:   Mon Oct 19 19:10:10 2026 +0000

    Say that there is somewhere to sit

commit 4756b0d23814f44849659a49873c2ab58d8daed5
Author: John Doe <john@example.com>
Date:   Mon Oct 19 19:10:10 2026 +0000

    The first version of the site
```

Per commit: its full 40-character name, the author's name and address from the settings you just wrote, the time with its offset from UTC, and the message, indented. Two of the three questions from the start of the lesson are answered here by Git and cannot be answered by any folder: **who**, and **why**.

The third question, what changed, is one command away:

```console runnable
$ git show --stat
commit 2297114a858f05e5fc2afae19f7176a97b247e4e
Author: John Doe <john@example.com>
Date:   Mon Oct 19 19:10:10 2026 +0000

    Say that there is somewhere to sit

 index.html | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
```

`git show` prints one commit, `HEAD` by default, which is Git's name for where you are. `--stat` asks for a summary of the change instead of the change itself: `index.html | 2 +-` is the file, the number of lines touched, and `+-` as one line added and one removed.

History also answers questions about a single file:

```console runnable
$ git log --oneline -- style.css
4756b0d The first version of the site
```

`-- style.css` limits the log to commits that changed that file. The stylesheet has been touched once, in the first commit, even though you edited it in the working tree earlier — that edit was never committed, which is a fact about your project that `ls` could never show you. [[inspecting-history]] is built on this kind of question.

And the change itself, between any two commits:

```console runnable
$ git diff HEAD~1 HEAD
diff --git a/index.html b/index.html
index d716a5b..ebe2c5f 100644
--- a/index.html
+++ b/index.html
@@ -7,6 +7,6 @@
   </head>
   <body>
     <h1>Hillside Bakery</h1>
-    <p>Sourdough, every morning from seven.</p>
+    <p>Sourdough, every morning from seven, and a long table to sit at.</p>
   </body>
 </html>
```

The same unified format `diff -u` printed, with Git's own header. `HEAD~1` is "one commit before HEAD", so this is the second commit's change. `a/` and `b/` are the before and after sides; `index d716a5b..ebe2c5f 100644` names the file's content before and after, by hash, with its mode. Those two names are not commits — they are the file's content itself, and the next lesson shows that Git stores content under names like these.

One last look, at what a commit really holds:

```console runnable
$ git ls-tree -r HEAD
100644 blob ebe2c5fceda55d6d186a4a31b1ad1efacfb0c109	index.html
100644 blob e13e6cfc52438373e9c4eb9192ab155c513795c3	style.css
```

`git ls-tree -r HEAD` lists every file the newest commit contains, not the files it changed. Both are there, including the stylesheet the commit never touched. **A commit is a complete snapshot of the project**, recorded as a list of files and the content each one had, not as a patch against the commit before it. Git computes patches like the one above when you ask for them; it does not store them. That difference explains much of what the rest of this course does, and the next lesson, *Git history and design*, shows where those names come from.

```console runnable
$ git status
On branch main
nothing to commit, working tree clean
```

**nothing to commit, working tree clean**: every file on disk matches the newest commit. This is the state to be in before you move around in history, and the state most of this course's lessons start from.

```quiz
id: snapshot-not-patch
question: "`git ls-tree -r HEAD` lists `style.css`, but `git show --stat` says the newest commit changed only `index.html`. Why does the stylesheet appear?"
options:
  - "`git ls-tree` is showing the working tree, not the commit"
  - text: A commit holds the whole project, so it lists every file, not only the ones that changed
    correct: true
  - The stylesheet was changed and the stat output is wrong
  - Untracked files are listed too
explain: Git stores each commit as a complete snapshot. The stat line is Git comparing this commit with its parent on request, which is a different question from what the commit contains.
```

```quiz
id: identity-refusal
question: Why did the first `git commit` fail with `Author identity unknown`?
options:
  - The files were not added
  - The branch did not exist yet
  - text: A commit records who made it, and Git had no name and no usable email address for you
    correct: true
  - The repository was empty
explain: "Git guessed `learner@node1.(none)` from the user and the host name and refused to use it. `git config set --global user.name` and `user.email` give it something real; without them no commit can be written."
```

## What a clone is

A clone is the whole repository, not a view of it. Make one with no server involved, by giving `git clone` a path:

```console runnable
$ cd ~/lab/getting-started/what-version-control-is
$ git clone site site-clone
Cloning into 'site-clone'...
done.
```

```console runnable
$ cd site-clone
$ git log --oneline
2297114 Say that there is somewhere to sit
4756b0d The first version of the site
```

The same two commits, with the same names. The names are the same because they are hashes of the content: copying a repository cannot change what a commit is. [[remotes-and-collaboration]] uses this to work with other people, and [[hosting-and-transports]] replaces the path here with `ssh://`, `git://` and HTTP, all on this one machine.

```console runnable
$ git remote -v
origin	/home/learner/lab/getting-started/what-version-control-is/site (fetch)
origin	/home/learner/lab/getting-started/what-version-control-is/site (push)
```

The clone remembers where it came from, under the name **origin**, for fetching and for pushing. `origin` is a default, not a rule.

```console runnable
$ du -sh .git ../site/.git
228K	.git
176K	../site/.git
```

`du -sh` is the size of a folder on disk. The clone's repository is about the size of the original's: there is no small, partial copy here, nothing left behind on a server. (It is slightly larger because a fresh clone stores its objects in one packed file plus the bookkeeping for `origin`, while the original still has each object in a file of its own; [[packs-and-performance]] is about that difference and `git gc`.)

Now the test the centralized model cannot pass. Move the original away, as if the server it lived on had gone:

```console runnable
$ mv ../site ../site-gone-for-now
$ git log --oneline
2297114 Say that there is somewhere to sit
4756b0d The first version of the site
```

```console runnable
$ git show --stat HEAD
commit 2297114a858f05e5fc2afae19f7176a97b247e4e
Author: John Doe <john@example.com>
Date:   Mon Oct 19 19:10:10 2026 +0000

    Say that there is somewhere to sit

 index.html | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
```

```console runnable
$ git status
On branch main
Your branch is up to date with 'origin/main'.

nothing to commit, working tree clean
```

History, the content of any commit, and the state of the working tree: all answered with the other repository gone. You could commit here too. **Your branch is up to date with 'origin/main'** is the clone's own record of where `origin` was the last time it looked, which is why `git status` can say it without asking anyone.

What does need the other side is syncing:

```console runnable
$ git fetch; echo "exit $?"
fatal: '/home/learner/lab/getting-started/what-version-control-is/site' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
exit 128
```

`git fetch` is one of the few commands that must reach another repository, and it fails plainly when it cannot: the path is no longer a repository, so there is nothing to read. Exit status `128` again. Put it back and the same command has nothing to say, because there is nothing new:

```console runnable
$ mv ../site-gone-for-now ../site
$ git fetch; echo "exit $?"
exit 0
```

That is what "distributed" buys. "Nearly every operation is local" (Pro Git, *What is Git?*): commits, logs, diffs, branches, searches and moving through history happen in `.git`, at the speed of your disk and with no network at all. `fetch`, `push`, `pull` and `clone` are the exceptions, and [[protocols-and-negotiation]] shows exactly what they say to each other.

```quiz
id: clone-holds-history
question: You clone a repository, then the machine you cloned from is switched off. Which of these still works in your clone?
options:
  - text: "`git log`, `git show`, `git diff` and `git commit`"
    correct: true
  - Only `git status`
  - Nothing, until the other machine is back
  - "Only commands that do not write, such as `git log`"
explain: A clone holds the full history and can take new commits. Only commands that must talk to the other repository — fetch, push, pull — need it to be reachable.
```

```mistakes
- **"`git init` uploaded my project somewhere."** It creates one folder, `.git`, next to your files. Nothing leaves the machine, and there is no account to make.
- **Reading `Author identity unknown` as a problem with the files.** It is Git refusing to invent an author. Set `user.name` and `user.email` and run the same commit again.
- **Expecting `git add` to save your work.** `add` only says what the *next* commit should contain. Until `git commit` runs, nothing is recorded, and `git status` says so.
- **Thinking a commit stores a patch.** It stores the whole project as a snapshot. `git ls-tree -r HEAD` lists every file in it; the patches you read are computed on request.
- **Believing a clone is a shortcut to a server.** It is a full repository. Everything except fetching and pushing works with the other side unreachable, and a clone is a complete backup of the history.
- **Trusting a folder name such as `site-final`.** Names are promises nobody keeps. A commit's message is a record; a folder's name is a guess from the past.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**.

```task
id: first-repository
title: Record two versions of a file
goal: |
  In `~/lab/getting-started/what-version-control-is/menu`, create a file called `menu.txt` with the single line `sourdough`, record it as the first commit on a branch called `main`, then add a second line `rye` and record that as a second commit.

  If you have not set a name and an email yet, set them first, or Git will refuse to write the commit.
hints:
  - "`git init -b main` names the first branch while creating the repository."
  - "`git config set --global user.name \"Your Name\"` and the same for `user.email`."
  - "Each commit is `git add FILE` and then `git commit -m \"a message\"`."
checks:
  - name: The folder is a repository on main
    run: git -C /home/learner/lab/getting-started/what-version-control-is/menu rev-parse --abbrev-ref HEAD
    expect: main
  - name: It has two commits
    run: git -C /home/learner/lab/getting-started/what-version-control-is/menu rev-list --count HEAD
    expect: "2"
  - name: Both lines are committed, and nothing is left uncommitted
    run: git -C /home/learner/lab/getting-started/what-version-control-is/menu show HEAD:menu.txt; git -C /home/learner/lab/getting-started/what-version-control-is/menu status --porcelain | wc -l
    match: 'sourdough\nrye\n0'
solution: |
  mkdir -p /home/learner/lab/getting-started/what-version-control-is/menu
  cd /home/learner/lab/getting-started/what-version-control-is/menu
  git config set --global user.name "John Doe"
  git config set --global user.email "john@example.com"
  git init -b main
  echo sourdough > menu.txt
  git add menu.txt
  git commit -m "Start the menu"
  echo rye >> menu.txt
  git add menu.txt
  git commit -m "Add rye"
```

```task
id: ask-the-history
title: Ask the history a question a folder cannot answer
goal: |
  The button below makes a repository in `~/lab/getting-started/what-version-control-is/opening` with three commits.

  Find out which commit last changed `hours.txt`, and write that commit's message, and nothing else, into `~/lab/getting-started/what-version-control-is/opening/answer.txt`.
setup: |
  @include shared/opening-repo.sh
hints:
  - "`git log -- FILE` limits the history to commits that touched that file."
  - "`git log -1 --format=%s -- FILE` prints just the subject line of the newest one."
checks:
  - name: The answer names the right commit
    run: cat /home/learner/lab/getting-started/what-version-control-is/opening/answer.txt
    expect: Publish the opening hours
solution: |
  cd /home/learner/lab/getting-started/what-version-control-is/opening
  git log --oneline -- hours.txt
  git log -1 --format=%s -- hours.txt > answer.txt
```

```task
id: a-clone-is-a-backup
title: Prove a clone is a full copy
goal: |
  Clone the `opening` repository from the previous task into `~/lab/getting-started/what-version-control-is/opening-clone`, using the folder's path as the address.

  Then, in the clone, write the number of commits it holds into `count.txt` inside the clone.
setup: |
  @include shared/opening-repo.sh
  rm -rf /home/learner/lab/getting-started/what-version-control-is/opening-clone
hints:
  - "`git clone SOURCE DESTINATION` takes a plain path as SOURCE."
  - "`git rev-list --count HEAD` counts the commits that lead to HEAD."
checks:
  - name: The clone exists and came from the opening repository
    run: git -C /home/learner/lab/getting-started/what-version-control-is/opening-clone config get --local remote.origin.url
    expect: /home/learner/lab/getting-started/what-version-control-is/opening
  - name: It holds the same history as the original, down to the commit name
    run: test "$(git -C /home/learner/lab/getting-started/what-version-control-is/opening-clone rev-parse HEAD)" = "$(git -C /home/learner/lab/getting-started/what-version-control-is/opening rev-parse HEAD)" && echo same
    expect: same
  - name: count.txt holds the number of commits
    run: cat /home/learner/lab/getting-started/what-version-control-is/opening-clone/count.txt
    expect: "3"
solution: |
  cd /home/learner/lab/getting-started/what-version-control-is
  git clone opening opening-clone
  cd opening-clone
  git rev-list --count HEAD > count.txt
```
