---
id: editor-integration-boundaries
title: "Editor integration boundaries"
summary: "Every editor integration ends at the same place: Git writes a file, runs a command, waits for it to exit, and reads the file back. Everything an editor can get wrong about Git is a variation on that sentence — an editor that returns before it saves, an editor whose path has a space in it, an editor that fails after you typed, a sequence editor that is a different setting from the message editor, and a crashed editor that left `.git/index.lock` behind. This lesson sets each one off deliberately against fake editors you can read, and recovers from each."
minutes: 100
objectives:
  - "Read the editor Git will run with `git var GIT_EDITOR` and `git var GIT_SEQUENCE_EDITOR`"
  - "Put `GIT_EDITOR`, `core.editor`, `VISUAL`, `EDITOR` and the compiled default in order, including what a dumb terminal changes"
  - "Explain why a windowed editor needs `--wait`, and recognise what Git commits when it does not"
  - "Quote an editor path that contains a space, because the value is handed to a shell"
  - "Recover a message from `.git/COMMIT_EDITMSG` after the editor exits unsuccessfully"
  - "Separate `sequence.editor` from `core.editor` in an interactive rebase, and use `git rebase --edit-todo`"
  - "Recognise `assume-unchanged` and `skip-worktree` with `git ls-files -v`, and clear a stale `index.lock`"
sources:
  - title: "git-var(1)"
    url: https://git-scm.com/docs/git-var
  - title: "git-config(1): core.editor and sequence.editor"
    url: https://git-scm.com/docs/git-config
  - title: "git-rebase(1): --edit-todo"
    url: https://git-scm.com/docs/git-rebase
resources:
  - title: "git-commit(1): --cleanup"
    url: https://git-scm.com/docs/git-commit
    kind: reference
    note: "What Git does to the buffer after the editor exits, and how to stop it."
  - title: "git-update-index(1)"
    url: https://git-scm.com/docs/git-update-index
    kind: reference
    note: "assume-unchanged and skip-worktree, the two bits an editor plugin can set behind your back."
---

## No editor to integrate with

```console runnable
$ command -v code codium subl; print "exit $?"
exit 1

$ /opt/openvscode-server/bin/remote-cli/openvscode-server --help
Command is only available in WSL or inside a Visual Studio Code terminal.

$ ls -l /usr/bin/editor; readlink -f /usr/bin/editor
lrwxrwxrwx 1 root root 24 Jun  3 22:46 /usr/bin/editor -> /etc/alternatives/editor
/usr/bin/nano
```

This sandbox has no `code` command, and the `openvscode-server` command that does exist refuses to do anything: it is the client half of the browser IDE, and it only works from a terminal the IDE itself opened, because that terminal is where the socket it talks to is named.

That refusal is the whole subject of this lesson, stated by the tool itself. An editor integration is not a feature of Git. It is an agreement between two programs, and every part of the agreement can fail independently of Git working perfectly.

What the sandbox does have is `/usr/bin/editor`, which is a symbolic link to a symbolic link to `nano`. That chain is a Debian convention rather than a Git one, and it is what Git was compiled to fall back on here.

The rest of the lesson uses fake editors: short shell scripts that behave the way real editors behave, including the ways they misbehave. You can read all of them, which is not true of the real ones.

## Which editor, exactly

```console runnable
$ TERM=xterm git var GIT_EDITOR
editor

$ TERM=xterm git var GIT_SEQUENCE_EDITOR
editor

$ git config get core.editor; print "core.editor $?"
core.editor 1

$ git config get sequence.editor; print "sequence.editor $?"
sequence.editor 1
```

`git var GIT_EDITOR` answers the only question that matters: what will Git actually run. It is not the same question as `git config get core.editor`, which asks what one of the five possible sources holds and here answers nothing, with an exit status of 1.

`git var GIT_SEQUENCE_EDITOR` is the second editor. An interactive rebase opens two different files with two different settings, and confusing them is the most common editor problem in Git that is not about waiting.

Both of them are `editor` here, because nothing is configured and `editor` is the default this build was compiled with.

## The order of preference

```console runnable
$ EDITOR=nano git var GIT_EDITOR
nano

$ TERM=xterm VISUAL=vim EDITOR=nano git var GIT_EDITOR
vim

$ TERM=xterm VISUAL=vim EDITOR=nano git -c core.editor="vim -f" var GIT_EDITOR
vim -f

$ TERM=xterm GIT_EDITOR=true VISUAL=vim EDITOR=nano git -c core.editor="vim -f" var GIT_EDITOR
true

$ env -u EDITOR TERM=dumb VISUAL=vim git var GIT_EDITOR; print "dumb with VISUAL $?"
dumb with VISUAL 1

$ env -u EDITOR -u VISUAL TERM=dumb git commit --allow-empty; print "dumb with nothing $?"
error: Terminal is dumb, but EDITOR unset
Please supply the message using either -m or -F option.
dumb with nothing 1
```

Five sources, in this order: `GIT_EDITOR`, then `core.editor`, then `VISUAL`, then `EDITOR`, then the compiled default. The four commands above walk up that list, each one adding the source that beats the previous answer.

Then the exception, and it is a real one. If the terminal is dumb — `TERM` unset or set to `dumb` — Git skips `VISUAL` entirely. The reasoning is that `VISUAL` means a full-screen editor and a dumb terminal cannot run one. With `VISUAL=vim` and nothing else, a dumb terminal leaves Git with no editor at all, and `git var` exits 1 having printed nothing.

Try to commit in that state and Git says so: `error: Terminal is dumb, but EDITOR unset`, followed by the advice to use `-m` or `-F`. This is what a cron job, a CI step or a Git hook hits, because none of them has a terminal. It is not a broken installation; it is the rule above, applied to an environment with no `TERM`.

## Waiting, and not waiting

```console runnable
$ export GIT_AUTHOR_DATE="2026-09-13T12:00:00 +0000" GIT_COMMITTER_DATE="2026-09-13T12:00:00 +0000"

$ cat ../bin/wait-ed
#!/bin/sh
# An editor that waits: it writes the file it was given, and only then
# returns. Git reads the file after the editor exits, so the message lands.
printf 'a message from the editor\n' > "$1"

$ printf "alpha\nbeta changed\ngamma\ndelta\nepsilon\n" > core.txt; git add core.txt

$ GIT_EDITOR=../bin/wait-ed git commit -q; print "wait $?"
wait 0

$ git log -1 --format="%s"
a message from the editor

$ cat ../bin/fork-ed
#!/bin/sh
# An editor that does not wait: it hands the file to a background job and
# returns at once, the way a windowed editor does without its --wait flag.
( sleep 2; printf 'a late message\n' > "$1" ) &
exit 0

$ printf "alpha\nbeta changed twice\ngamma\ndelta\nepsilon\n" > core.txt; git add core.txt

$ GIT_EDITOR=../bin/fork-ed git commit; print "fork $?"
Aborting commit due to empty commit message.
fork 1

$ git log -1 --format="%s"
a message from the editor

$ sleep 3; head -1 .git/COMMIT_EDITMSG
a late message
```

Pinning the dates first means every object id below is the one you will see too.

Here is the agreement in full. Git writes the message template to `.git/COMMIT_EDITMSG`, runs the editor with that path as its argument, waits for the editor process to exit, and then reads the file. `wait-ed` honours it: it writes the file, then returns, and the commit gets the message.

`fork-ed` is every windowed editor you have ever configured wrongly. It hands the file to a background job and returns immediately — which is what `code`, `gvim`, `subl` and the rest do by default, because their point is to open a window in an application that is already running. Git's wait is over before anything has been typed, so Git reads an unchanged template, finds no message in it, and refuses: `Aborting commit due to empty commit message.`

The last command is the proof. Three seconds later the background job finishes and the message is in the file — the right message, in the right place, two seconds after the only moment anyone was reading it. This is why `code --wait`, `subl -w` and `gvim -f` exist. The flag does not change the editor; it changes whether the command returns before or after the window closes.

## The value is a shell command

```console runnable
$ GIT_EDITOR='sed -i "1s/.*/a message from a one-liner/"' git commit -q; print "one-liner $?"
one-liner 0

$ git log -1 --format="%s"
a message from a one-liner

$ printf "alpha\nbeta changed again\ngamma\ndelta\nepsilon\n" > core.txt; git add core.txt

$ GIT_EDITOR="../my editors/wait ed" git commit -q; print "unquoted $?"
../my editors/wait ed: 1: ../my: not found
error: there was a problem with the editor '../my editors/wait ed'
Please supply the message using either -m or -F option.
unquoted 1

$ GIT_EDITOR='"../my editors/wait ed"' git commit -q; print "quoted $?"
quoted 0

$ git log -1 --format="%s"
a message from the editor
```

The editor setting is not a path. It is a fragment of shell, and Git appends the file name to it, so anything a shell can do is available: `sed -i` with a script in it is a perfectly good `GIT_EDITOR`, and it commits without opening anything.

That flexibility is also the trap. An editor whose path contains a space — which is every editor installed into `Program Files`, and the `my editors` directory here — is split into words by the shell, and `../my` is not a program. The error has two halves worth reading separately: the shell's `not found`, and then Git's `error: there was a problem with the editor`, which is what Git says whenever the editor exits with a non-zero status.

The fix is to quote inside the value. The quotes are part of the string Git hands to the shell, so the value contains its own quoting. On Windows this is the single most common reason a correctly installed editor does not open.

## When the editor fails after you typed

```console runnable
$ cat ../bin/half-ed
#!/bin/sh
# An editor that writes the message and then fails, the way a real editor
# does when it cannot save, or when it is killed with the window still open.
printf 'the message I was typing\n' > "$1"
exit 1

$ printf "alpha\nbeta changed once more\ngamma\ndelta\nepsilon\n" > core.txt; git add core.txt

$ GIT_EDITOR=../bin/half-ed git commit; print "half $?"
error: there was a problem with the editor '../bin/half-ed'
Please supply the message using either -m or -F option.
half 1

$ head -1 .git/COMMIT_EDITMSG
the message I was typing

$ git commit -q -F .git/COMMIT_EDITMSG; print "recovered $?"
recovered 0

$ git log -1 --format="%s"
the message I was typing
```

`half-ed` writes the message and then exits 1, which is what a real editor does when the disk is full, when its window is closed by the window manager, or when you quit it in a way it treats as a cancellation.

Git refuses the commit, and the refusal is the right behaviour: a failed editor is not a confirmed message. What matters is the next line. `.git/COMMIT_EDITMSG` still holds what was written, because Git never deletes it — the file is reused by the next commit in the same repository, and overwritten only then.

So the recovery is one command: commit with `-F` pointing at that file. You lose nothing. The same file is where to look after any failed commit, including one you aborted on purpose and then regretted, and [[undo-and-recovery]] has the rest of the places Git leaves things lying around.

## What the editor is handed

```console runnable
$ printf "alpha\nbeta and once more\ngamma\ndelta\nepsilon\n" > core.txt; git add core.txt

$ GIT_EDITOR='grep -c ""' git commit; print "plain $?"
8
Aborting commit due to empty commit message.
plain 1

$ GIT_EDITOR='grep -c ""' git commit -v; print "verbose $?"
22
Aborting commit due to empty commit message.
verbose 1

$ GIT_EDITOR="head -4" git commit; print "head $?"

# Please enter the commit message for your changes. Lines starting
# with '#' will be ignored, and an empty message aborts the commit.
#
Aborting commit due to empty commit message.
head 1

$ GIT_EDITOR="head -4" git -c core.commentChar=";" commit; print "semicolon $?"

; Please enter the commit message for your changes. Lines starting
; with ';' will be ignored, and an empty message aborts the commit.
;
Aborting commit due to empty commit message.
semicolon 1

$ GIT_EDITOR=: git commit -q --cleanup=verbatim; print "verbatim $?"
verbatim 0

$ git log -1 --format="%B" | head -4

# Please enter the commit message for your changes. Lines starting
# with '#' will be kept; you may remove them yourself if you want to.
# An empty message aborts the commit.

$ git reset -q --hard HEAD~1; git log -1 --format="%s"
the message I was typing
```

Counting the lines of the buffer, with `grep -c` standing in for an editor, is a quick way to see what Git prepared. Eight lines plainly: a blank first line and the comment block. With `-v`, twenty-two, because `-v` appends the staged diff below a cut line so you can read what you are committing while you describe it.

`head -4` shows the top of that buffer. `core.commentChar` changes the character those lines start with, which matters when your message itself begins with a hash — the setting exists so that Git can tell your text from its own.

What happens after the editor exits is `--cleanup`, and the default strips the comment lines and trailing whitespace. `--cleanup=verbatim` turns that off, and the commit message then contains Git's own instructions, which is almost never what you want but is exactly what you get when a tool sets the mode and forgets the editor.

## Two editors in one rebase

```console runnable
$ GIT_SEQUENCE_EDITOR="head -2" git rebase -i HEAD~2
pick 351e7a6 # a message from the editor
pick f948c34 # the message I was typing
Successfully rebased and updated refs/heads/main.

$ cat ../bin/to-reword
#!/bin/sh
# A sequence editor: turn the first pick into a reword and save.
sed -i '1s/^pick/reword/' "$1"

$ cat ../bin/new-message
#!/bin/sh
# A message editor, for the reword the sequence editor asked for.
printf 'the first change, reworded\n' > "$1"

$ GIT_SEQUENCE_EDITOR=../bin/to-reword GIT_EDITOR=../bin/new-message git rebase -i HEAD~2
[detached HEAD e16ecd7] the first change, reworded
 Date: Sun Sep 13 12:00:00 2026 +0000
 1 file changed, 1 insertion(+), 1 deletion(-)
Successfully rebased and updated refs/heads/main.

$ git log --oneline -3
0b83d75 the message I was typing
e16ecd7 the first change, reworded
0e814af a message from a one-liner

$ GIT_SEQUENCE_EDITOR=false git rebase -i HEAD~2; print "failed sequence $?"
error: there was a problem with the editor 'false'
failed sequence 1

$ git log --oneline -1; git status --short --branch
0b83d75 the message I was typing
## main

$ git -c sequence.editor="head -2" rebase -i HEAD~2
pick e16ecd7 # the first change, reworded
pick 0b83d75 # the message I was typing
Successfully rebased and updated refs/heads/main.
```

An interactive rebase opens the todo list with `GIT_SEQUENCE_EDITOR` or `sequence.editor`, falling back to the message editor only when neither is set. Using `head -2` as the sequence editor prints the todo and changes nothing, so the rebase replays both commits exactly as they were.

Then both editors at once, doing different jobs: `to-reword` edits the todo, changing the first `pick` to `reword`, and `new-message` supplies the message that the reword then asks for. Two files, two settings, one command. If you have ever set `core.editor` to something that works and found the rebase todo opening in something else, this is why.

A sequence editor that fails stops the rebase before it starts. Note what is not damaged: the log is unchanged, short status reports a plain branch with no rebase in progress, and there is nothing to abort. Git read the todo, could not get a confirmed one back, and stopped.

The last command sets the same thing as configuration rather than as an environment variable, with `-c` so it applies to one command only. [[rewriting-history]] is where the rebase itself is taught; this is only where its editor comes from.

## Editing the todo again, in the middle

```console runnable
$ cat ../bin/add-break
#!/bin/sh
# A sequence editor: stop before the first commit is replayed.
printf 'break\n' > "$1.new"
cat "$1" >> "$1.new"
mv "$1.new" "$1"

$ GIT_SEQUENCE_EDITOR=../bin/add-break git rebase -i HEAD~2
Stopped at 0e814af (a message from a one-liner)

$ cat .git/rebase-merge/git-rebase-todo
pick e16ecd782682717bad24fbe0f17eebe75892ac66 # the first change, reworded
pick 0b83d758f645dd8f673c1e2bc5ccf854fd45c976 # the message I was typing

$ GIT_SEQUENCE_EDITOR="head -4" git rebase --edit-todo
pick e16ecd7 # the first change, reworded
pick 0b83d75 # the message I was typing
#
# Commands:

$ git rebase --continue
Successfully rebased and updated refs/heads/main.
```

`add-break` inserts a `break` line at the top of the todo, so the rebase stops before replaying anything and hands the shell back to you.

While it is stopped, the todo is an ordinary file at `.git/rebase-merge/git-rebase-todo`, and it holds the commands that have not run yet — in full object id form, which is the form Git wrote for itself rather than the abbreviated one it showed the editor.

`git rebase --edit-todo` opens that file properly, with the abbreviated ids and the comment block back, and this is the supported way to change your mind halfway through: drop a commit you no longer want, reorder what is left, turn a `pick` into an `edit`. The comment block is slightly different from the first one — it ends by telling you to run `git rebase --continue` when you are done, because that is where you are.

## Two bits that make an editor invisible

```console runnable
$ git status --short | wc -l
0

$ git update-index --assume-unchanged core.txt

$ printf "a line the editor added\n" >> core.txt

$ git status --short | wc -l; git diff --stat | wc -l
0
0

$ git ls-files -v core.txt
h core.txt

$ git update-index --no-assume-unchanged core.txt; git status --short
 M core.txt

$ git ls-files -v core.txt
H core.txt

$ git update-index --skip-worktree core.txt; git ls-files -v core.txt
S core.txt

$ git update-index --no-skip-worktree core.txt; git checkout -q -- core.txt; git status --short | wc -l
0
```

This is the other direction of the same boundary: not Git failing to run an editor, but an editor telling Git to stop looking at a file.

`git update-index --assume-unchanged` sets a bit that promises the file will not change, and Git takes the promise at its word — short status is empty, `git diff` is empty, and the line that was appended is really in the file. `git ls-files -v` is how you see it: the tag drops from `H` to lower-case `h`.

Clear the bit and the modification is there, where it has been all along. `skip-worktree` is the neighbouring bit, shown by `S`, and means something subtly different: not "this will not change" but "do not take this file from the worktree at all", which is how sparse checkouts hide files. [[sparse-and-partial]] uses it deliberately.

Both bits are set by editor plugins and build tools that want a configuration file to stay out of the way, and both produce the same support question: Git says the file is clean and it plainly is not. `git ls-files -v` is the first command to run, every time.

## The lock a crashed editor leaves

```console runnable
$ : > .git/index.lock

$ git add -A; print "locked $?"
fatal: Unable to create '/home/learner/lab/environments-and-editors/editors/work/.git/index.lock': File exists.

Another git process seems to be running in this repository, e.g.
an editor opened by 'git commit'. Please make sure all processes
are terminated then try again. If it still fails, a git process
may have crashed in this repository earlier:
remove the file manually to continue.
locked 128

$ rm -f .git/index.lock; git add -A; print "unlocked $?"
unlocked 0
```

The last boundary is the oldest one. Git takes `.git/index.lock` before touching the index and removes it afterwards, so two Git processes cannot write the index at once. An editor that was killed with a commit open — or a Git process inside an IDE that died — leaves the file behind, and every later command refuses.

Read the message: it names the editor case explicitly, because that is where it usually comes from. The advice is also correct and in the right order: make sure nothing is actually running first, then remove the file by hand. Removing a lock that a live process is holding is how two writers corrupt an index.

Deleting it is all the recovery there is. The next command works.

## What the manual says

```console runnable
$ MANWIDTH=78 git help var 2>/dev/null | col -bx | sed -n "/^       GIT_EDITOR$/,+7p"
       GIT_EDITOR
           Text editor for use by Git commands. The value is meant to be
           interpreted by the shell when it is used. Examples: ~/bin/vi,
           $SOME_ENVIRONMENT_VARIABLE, "C:\Program Files\Vim\gvim.exe"
           --nofork. The order of preference is $GIT_EDITOR, then core.editor
           configuration value, then $VISUAL, then $EDITOR, and then the
           default chosen at compile time, which is usually vi. The build you
           are using chose editor as the default.

$ MANWIDTH=78 git help var 2>/dev/null | col -bx | sed -n "/^       GIT_SEQUENCE_EDITOR$/,+5p"
       GIT_SEQUENCE_EDITOR
           Text editor used to edit the todo file while running git rebase
           -i. Like GIT_EDITOR, the value is meant to be interpreted by the
           shell when it is used. The order of preference is
           $GIT_SEQUENCE_EDITOR, then sequence.editor configuration value,
           and then the value of git var GIT_EDITOR.

$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       core.editor$/,+4p"
       core.editor
           Commands such as commit and tag that let you edit messages by
           launching an editor use the value of this variable when it is set,
           and the environment variable GIT_EDITOR is not set. See git-
           var(1).

$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       sequence.editor$/,+5p"
       sequence.editor
           Text editor used by git rebase -i for editing the rebase
           instruction file. The value is meant to be interpreted by the
           shell when it is used. It can be overridden by the
           GIT_SEQUENCE_EDITOR environment variable. When not configured, the
           default commit message editor is used instead.
```

Four passages, and they say the same thing from four angles.

`git-var(1)` on `GIT_EDITOR` gives the order of preference in one sentence, with the examples deliberately chosen to show that the value is shell text rather than a path — including a Windows path with a space and a flag after it. The last line of that entry is generated: the manual tells you what this particular build chose as its default.

`git-var(1)` on `GIT_SEQUENCE_EDITOR` gives the second chain, and the last clause is the one people miss — when nothing is configured, the sequence editor is whatever `git var GIT_EDITOR` answers.

`git-config(1)` on `core.editor` is careful about the precedence from the other end: the variable is used when it is set *and* `GIT_EDITOR` is not.

And `git-config(1)` on `sequence.editor` confirms that the value is interpreted by the shell too, which means every quoting rule from earlier applies to it as well.

That is the last lesson in this module. The next one leaves the editors behind entirely and goes to the other side of the boundary: calling Git from a program, where there is no terminal, no editor and no prompt, and every one of these rules has to be handled by the code instead.

```task
id: ed-which-editor
title: Ask Git which editor it will run
goal: |
  `~/lab/environments-and-editors/which` holds `bin`, `my editors` and `work`, a repository with three commits.

  Nothing is configured, so every answer below comes from the environment. Record four of them. Write four files in the lab directory, not in the repository:

  - `default.txt`: what Git reports as its editor in a normal terminal with nothing set;
  - `beats-editor.txt`: the same answer when `VISUAL` is `vim` and `EDITOR` is `nano`;
  - `beats-visual.txt`: the same answer again when `core.editor` is also `vim -f`, for that one command only;
  - `dumb.txt`: the exit status of the same question when the terminal is `dumb`, `VISUAL` is `vim` and `EDITOR` is not set at all.
hints:
  - 'One command answers "which editor will you run", and it is not `git config`.'
  - 'A variable set in front of a command applies to that command only, and `git -c` does the same for configuration.'
  - '`env -u` removes a variable for one command, which is how you make sure `EDITOR` is really unset.'
  - 'Set `TERM` explicitly in each command so the answer does not depend on the terminal you happen to be in.'
checks:
  - name: The compiled-in default
    run: "cd /home/learner/lab/environments-and-editors/which && cat default.txt"
    expect: "editor"
  - name: VISUAL beats EDITOR
    run: "cd /home/learner/lab/environments-and-editors/which && cat beats-editor.txt"
    expect: "vim"
  - name: And core.editor beats VISUAL
    run: "cd /home/learner/lab/environments-and-editors/which && cat beats-visual.txt"
    expect: "vim -f"
  - name: A dumb terminal is left with nothing
    run: "cd /home/learner/lab/environments-and-editors/which && cat dumb.txt"
    expect: "1"
setup: |
  EDITOR_DIR=/home/learner/lab/environments-and-editors/which
  @include shared/editor-start.sh
solution: |
  W=/home/learner/lab/environments-and-editors/which
  cd $W/work
  env -u EDITOR -u VISUAL TERM=xterm git var GIT_EDITOR > $W/default.txt
  TERM=xterm VISUAL=vim EDITOR=nano git var GIT_EDITOR > $W/beats-editor.txt
  TERM=xterm VISUAL=vim EDITOR=nano git -c core.editor="vim -f" var GIT_EDITOR > $W/beats-visual.txt
  env -u EDITOR TERM=dumb VISUAL=vim git var GIT_EDITOR > /dev/null
  echo $? > $W/dumb.txt
```

```task
id: ed-waiting
title: Watch a commit lose its message
goal: |
  `~/lab/environments-and-editors/waiting` holds the same lab. `bin/fork-ed` is an editor that returns before it writes; `bin/wait-ed` is one that writes before it returns.

  Change the second line of `work/core.txt` to `beta changed`, stage it, and try to commit it with each of them in turn. Write four files in the lab directory:

  - `aborted.txt`: the single line Git prints when the commit with the forking editor fails;
  - `status.txt`: that command's exit status;
  - `late.txt`: the first line of the message file once the forking editor has finally got around to writing it;
  - `subject.txt`: the subject of the commit that the waiting editor produces.
hints:
  - 'Git prints the refusal on standard error, so redirect it before you capture it.'
  - 'The message file a commit uses is `.git/COMMIT_EDITMSG`, and Git leaves it there after a failure.'
  - 'The background job needs a couple of seconds; wait for the line to appear rather than reading the file straight away.'
  - 'The second commit attempt needs no new change: the first one failed, so everything is still staged.'
checks:
  - name: No message, no commit
    run: "cd /home/learner/lab/environments-and-editors/waiting && cat aborted.txt"
    expect: "Aborting commit due to empty commit message."
  - name: And a failure to go with it
    run: "cd /home/learner/lab/environments-and-editors/waiting && cat status.txt"
    expect: "1"
  - name: The message arrives, too late
    run: "cd /home/learner/lab/environments-and-editors/waiting && cat late.txt"
    expect: "a late message"
  - name: An editor that waits
    run: "cd /home/learner/lab/environments-and-editors/waiting && cat subject.txt"
    expect: "a message from the editor"
setup: |
  EDITOR_DIR=/home/learner/lab/environments-and-editors/waiting
  @include shared/editor-start.sh
solution: |
  G=/home/learner/lab/environments-and-editors/waiting
  cd $G/work
  printf 'alpha\nbeta changed\ngamma\ndelta\nepsilon\n' > core.txt
  git add core.txt
  GIT_EDITOR=../bin/fork-ed git commit > $G/out.txt 2>&1
  echo $? > $G/status.txt
  cat $G/out.txt > $G/aborted.txt
  i=0
  while [ $i -lt 60 ] && ! grep -q "a late message" .git/COMMIT_EDITMSG; do
    sleep 0.2
    i=$((i + 1))
  done
  head -1 .git/COMMIT_EDITMSG > $G/late.txt
  GIT_EDITOR=../bin/wait-ed git commit -q
  git log -1 --format="%s" > $G/subject.txt
  rm -f $G/out.txt
```

```task
id: ed-recover
title: Rescue a message from a failed editor
goal: |
  `~/lab/environments-and-editors/recover` holds the same lab. `bin/half-ed` writes the message and then exits unsuccessfully, the way an editor does when it cannot save.

  Change the second line of `work/core.txt` to `beta changed`, stage it, try to commit with that editor, then recover the message without typing it again. Write four files in the lab directory:

  - `error.txt`: the line of the failure that names the editor;
  - `kept.txt`: the first line of the file Git left behind;
  - `subject.txt`: the subject of the commit once you have recovered it;
  - `total.txt`: how many commits the branch has in the end.
hints:
  - 'The failure goes to standard error, and only one of its two lines mentions the editor.'
  - 'Git does not delete the message file after a failed commit.'
  - 'One option on `git commit` takes the message from a file instead of an editor.'
  - 'The repository starts with three commits.'
checks:
  - name: Git blames the editor
    run: "cd /home/learner/lab/environments-and-editors/recover && cat error.txt"
    expect: "error: there was a problem with the editor '../bin/half-ed'"
  - name: The typing survived
    run: "cd /home/learner/lab/environments-and-editors/recover && cat kept.txt"
    expect: "the message I was typing"
  - name: Committed without retyping it
    run: "cd /home/learner/lab/environments-and-editors/recover && cat subject.txt"
    expect: "the message I was typing"
  - name: One commit more than before
    run: "cd /home/learner/lab/environments-and-editors/recover && cat total.txt"
    expect: "4"
setup: |
  EDITOR_DIR=/home/learner/lab/environments-and-editors/recover
  @include shared/editor-start.sh
solution: |
  R=/home/learner/lab/environments-and-editors/recover
  cd $R/work
  printf 'alpha\nbeta changed\ngamma\ndelta\nepsilon\n' > core.txt
  git add core.txt
  GIT_EDITOR=../bin/half-ed git commit 2>&1 | grep "problem with the editor" > $R/error.txt
  head -1 .git/COMMIT_EDITMSG > $R/kept.txt
  git commit -q -F .git/COMMIT_EDITMSG
  git log -1 --format="%s" > $R/subject.txt
  git log --oneline | wc -l > $R/total.txt
```

```task
id: ed-two-editors
title: Drive a rebase with two editors
goal: |
  `~/lab/environments-and-editors/rebase` holds the same lab. `bin/to-reword` is a sequence editor that turns the first `pick` into a `reword`; `bin/new-message` is a message editor that writes `the first change, reworded`.

  Work on the last two commits. Write four files in the lab directory:

  - `todo.txt`: the two instruction lines as the sequence editor is given them, with each object id removed so that only `pick # <subject>` is left on each line;
  - `reworded.txt`: the subject of the middle commit once both editors have run;
  - `status.txt`: the exit status of a rebase of the same two commits whose sequence editor is `false`;
  - `intact.txt`: the subject of the newest commit after that failure.
hints:
  - 'A sequence editor that only prints the file leaves it unchanged, and the rebase then replays the commits as they were.'
  - '`sed` can delete an abbreviated object id: it is the word between `pick` and the `#`.'
  - 'The two editors are two separate variables, and one command can set both.'
  - 'A rebase that cannot read its todo list stops before it starts, so nothing needs aborting.'
checks:
  - name: The instructions, without the ids
    run: "cd /home/learner/lab/environments-and-editors/rebase && cat todo.txt"
    expect: |
      pick # the first change
      pick # the second change
  - name: One of them reworded
    run: "cd /home/learner/lab/environments-and-editors/rebase && cat reworded.txt"
    expect: "the first change, reworded"
  - name: A sequence editor that fails
    run: "cd /home/learner/lab/environments-and-editors/rebase && cat status.txt"
    expect: "1"
  - name: And nothing was touched
    run: "cd /home/learner/lab/environments-and-editors/rebase && cat intact.txt"
    expect: "the second change"
setup: |
  EDITOR_DIR=/home/learner/lab/environments-and-editors/rebase
  @include shared/editor-start.sh
solution: |
  B=/home/learner/lab/environments-and-editors/rebase
  cd $B/work
  GIT_SEQUENCE_EDITOR="head -2" git rebase -i HEAD~2 2>/dev/null | sed "s/^pick [0-9a-f]* /pick /" > $B/todo.txt
  GIT_SEQUENCE_EDITOR=../bin/to-reword GIT_EDITOR=../bin/new-message git rebase -i HEAD~2 > /dev/null 2>&1
  git log -1 --skip=1 --format="%s" > $B/reworded.txt
  GIT_SEQUENCE_EDITOR=false git rebase -i HEAD~2 > /dev/null 2>&1
  echo $? > $B/status.txt
  git log -1 --format="%s" > $B/intact.txt
```

```quiz
id: ed-why-wait
question: "You set `core.editor` to a windowed editor's command without its waiting flag. You run `git commit`, the window opens, you type a message and save. What does Git commit?"
options:
  - id: a
    text: "Nothing — Git read the unchanged template the moment the command returned, found no message in it, and aborted before you finished typing"
    correct: true
  - id: b
    text: "The message you typed, because Git re-reads the file when it changes on disk"
  - id: c
    text: "An empty commit with no message, since the file was empty when Git read it"
  - id: d
    text: "The message you typed, but only if the editor saves before Git's internal timeout expires"
explanation: |
  There is no watching and no timeout. Git writes the template, runs the editor command, waits for that command to exit, reads the file, and decides. A windowed editor's command exists to pass the file to an application that is already running, so it exits in milliseconds and Git reads a file nobody has touched. The template is comments only, the stripped message is empty, and Git prints `Aborting commit due to empty commit message.` and exits 1. Your text arrives in `.git/COMMIT_EDITMSG` seconds later, correct and useless. The flag that fixes it — `--wait`, `-w`, `-f` depending on the editor — makes the command stay alive until the window closes.
```

```quiz
id: ed-dumb-terminal
question: "A CI job runs `git commit` with no `-m`, and fails with `error: Terminal is dumb, but EDITOR unset`. `VISUAL` is set to `vim` in the job's environment. Why did Git not use it?"
options:
  - id: a
    text: "`VISUAL` means a full-screen editor, and Git skips it entirely when `TERM` is unset or `dumb`; with `EDITOR` also unset there was nothing left"
    correct: true
  - id: b
    text: "`VISUAL` is read only by `git rebase -i`, never by `git commit`"
  - id: c
    text: "CI environments strip `VISUAL` from the environment before running the job"
  - id: d
    text: "`vim` is not installed on the runner, so Git fell through to the next source"
explanation: |
  The order of preference is `GIT_EDITOR`, `core.editor`, `VISUAL`, `EDITOR`, then the compiled-in default — with one exception written into Git: on a dumb terminal the `VISUAL` step is skipped, because the whole point of `VISUAL` is that it names an editor that needs a real screen. A CI runner, a cron job and a Git hook all have no `TERM`, so all three hit this. Note what Git does *not* do: it does not fall through to the compiled default either, because that would also be a terminal editor. The fix is never to rely on an editor in automation — pass `-m` or `-F`, or set `GIT_EDITOR`, which is checked before the dumb-terminal rule applies.
```

```quiz
id: ed-sequence-editor
question: "Your `core.editor` is set and works everywhere, but `git rebase -i` opens the todo list in something else entirely. What is happening?"
options:
  - id: a
    text: "The todo list uses `GIT_SEQUENCE_EDITOR` or `sequence.editor`, which fall back to `core.editor` only when neither is set — so one of them is set"
    correct: true
  - id: b
    text: "`core.editor` applies to commit messages only; rebase always uses the compiled-in default"
  - id: c
    text: "The todo list is opened by the rebase backend, which reads `EDITOR` and ignores Git configuration"
  - id: d
    text: "`git rebase -i` opens the todo in the pager, not in an editor, so `core.pager` is what you are seeing"
explanation: |
  An interactive rebase opens two different files with two different settings. The instruction list goes to `GIT_SEQUENCE_EDITOR`, then `sequence.editor`, and only then to whatever `git var GIT_EDITOR` answers; any message a `reword` or `squash` asks for goes to the message editor as usual. Both values are shell text, so both obey the same quoting rules. This separation is useful on purpose — `GIT_SEQUENCE_EDITOR=:` runs a rebase with no todo editing at all, which is how `--autosquash` is scripted — and confusing by accident, which is how a tool that set `sequence.editor` once leaves you editing todo lists in an editor you do not remember choosing.
```

```quiz
id: ed-invisible-file
question: "A colleague edits a tracked configuration file, saves it, and `git status` reports a clean tree. The change is really in the file. What should they run first?"
options:
  - id: a
    text: "`git ls-files -v` on the file, to see whether a lower-case tag says `assume-unchanged` or `skip-worktree` is set"
    correct: true
  - id: b
    text: "`git status --ignored`, because the file has been added to a `.gitignore` somewhere up the tree"
  - id: c
    text: "`git update-index --refresh`, because the index has a stale timestamp for the file"
  - id: d
    text: "`git fsck`, because an index that misreports a tracked file is corrupt"
explanation: |
  A tracked file that Git insists is unmodified almost always has a bit set on its index entry. `assume-unchanged` is a promise that the file will not change, which Git believes without checking; `skip-worktree` says not to take the file from the worktree at all. `git ls-files -v` shows both: `H` is a normal entry, lower-case `h` is assume-unchanged, `S` is skip-worktree. Editor plugins, build tools and old advice about keeping local configuration out of the way all set these, and the effect looks exactly like a Git bug. Clearing the bit with `--no-assume-unchanged` brings the change back, unchanged and still there. Ignoring is a different mechanism and cannot apply here, because an ignore rule has no effect on a file that is already tracked.
```
