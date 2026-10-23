---
id: advanced-hook-contracts
title: "Specialized hook contracts"
summary: "Most hooks are shell scripts that read arguments and print complaints. Three are not. `proc-receive` holds a packet conversation with `receive-pack` and takes over the writing of a reference entirely. `post-index-change` is told, after the fact, that the index moved. `pre-auto-gc` is asked whether housekeeping may run at all. This lesson drives all three, and then uses `git hook run` to exercise the Perforce hooks and reads the contract out of the `fsmonitor-watchman` sample Git ships."
minutes: 90
objectives:
  - "Read and write the packet format `proc-receive` speaks with `receive-pack`"
  - "Point `receive.procReceiveRefs` at a namespace and store a push under a different name"
  - "Report `ok`, `ng` and the `option` lines, and say which side actually writes the reference"
  - "Read the two arguments `post-index-change` is given and name what sets each"
  - "Let `pre-auto-gc` refuse housekeeping, and show that the command that asked carries on"
  - "Run a hook by hand with `git hook run`, arguments and all"
  - "State the invocation contract of the four Perforce hooks and of `fsmonitor-watchman`"
sources:
  - title: "githooks(5), proc-receive"
    url: https://git-scm.com/docs/githooks#proc-receive
  - title: "githooks(5), post-index-change"
    url: https://git-scm.com/docs/githooks#_post_index_change
  - title: "git-hook(1)"
    url: https://git-scm.com/docs/git-hook
resources:
  - title: "gitprotocol-common(5), pkt-line"
    url: https://git-scm.com/docs/protocol-common#_pkt_line_format
    kind: reference
    note: "The four-hexadecimal-digit length prefix the proc-receive conversation is built out of."
  - title: "git-config(1), receive.procReceiveRefs"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receiveprocReceiveRefs
    kind: reference
    note: "How a server says which references are handed to the hook instead of being written."
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
    kind: reference
    note: "What `--auto` weighs up before deciding the repository needs packing."
---

## Three hooks that break the pattern

Every hook so far has had the same shape. Git runs a program, hands it arguments or lines on standard input, and reads its exit status. The program's job is to look and to complain.

Three hooks do not fit that shape, and they are the three in this lesson.

`proc-receive` does not read a line and answer with an exit status. It holds a conversation in Git's packet format, and when it takes a reference, `receive-pack` writes nothing at all: storing the commit under some name is now the hook's job.

`post-index-change` is told after the fact. It cannot refuse anything. Its two arguments say what kind of change just happened to the index.

`pre-auto-gc` is asked a question nothing else asks: may the repository tidy itself up now?

Then there are the hooks this machine can never trigger, because the thing that triggers them is not installed: the four Perforce hooks, and `fsmonitor-watchman`. Those still have contracts, and `git hook run` is enough to prove what they are handed.

The lab holds a repository, a bare one to push to, and the scripts.

```console runnable
$ cd ~/lab/hooks-and-policy/advanced

$ ls
book
policy
server.git

$ ls policy
busy-auto-gc
changelist.txt
proc-receive
proc-receive-closed
strict-p4-pre-submit
trace-auto-gc
trace-index
trace-p4-changelist
trace-p4-post-changelist
trace-p4-prepare-changelist

$ cd book

$ git log --oneline --decorate --all
df77c08 (side) yard: note the side gate
04e96c9 (HEAD -> main) yard: start the book

$ git remote -v
origin	../server.git (fetch)
origin	../server.git (push)
```

`server.git` is empty. `book` has the one commit on `main` and a `side` branch that adds a file of its own, which will matter when the index hook wants something that changes the working tree.

## Handing a namespace to a hook

Normally `receive-pack` writes every reference a push asks it to write. `receive.procReceiveRefs` carves out an exception: any reference under the namespace it names is not written, but handed to the `proc-receive` hook instead.

Set it to `refs/for` and the server will keep every push aimed at `refs/for/...` for the hook.

```console runnable
$ cp ../policy/proc-receive ../server.git/hooks/proc-receive

$ git -C ../server.git config set receive.procReceiveRefs refs/for

$ git -C ../server.git config get receive.procReceiveRefs
refs/for
```

The hook itself is a Python script. It is worth reading before it runs, because its three parts are the three parts of the conversation.

The first part agrees a version. `receive-pack` opens with `version=1`, possibly followed by the names of extras it is willing to use, and the hook answers with the version and the extras it understands.

The second part is the list of references. Each arrives as one packet holding the old name, the new name and the reference, exactly the three fields a `pre-receive` hook would read from standard input.

The third part is the answer. `ok <ref>` takes the reference, `ng <ref> <reason>` refuses it, and `option` lines afterwards tell the pushing side what really happened: `option refname` gives the name the commit was actually stored under, `option old-oid` and `option new-oid` say what moved.

Each packet is prefixed with its own length in four hexadecimal digits, counting those four digits. A length of `0000` is the flush packet that ends a list. That is the whole format.

## An ordinary push is untouched

`main` is not under `refs/for`, so pushing it goes the ordinary way and the hook is never started.

```console runnable
$ git push -u origin main
To ../server.git
 * [new branch]      main -> main
branch 'main' set up to track 'origin/main'.
```

## A push into the namespace

Now push the same commit somewhere under `refs/for`. Nothing by that name will exist afterwards, because the hook stores it elsewhere.

```console runnable
$ echo "The jam stall opens at six." >> yard.md

$ git commit -q -a -m "yard: note the jam stall"

$ git push origin HEAD:refs/for/main/stalls
remote: proc-receive: the server opened with version=1        
remote: proc-receive: asked to take 0000000000000000000000000000000000000000 60de12b675f01855373f769d16acb1e53501647c refs/for/main/stalls        
remote: proc-receive: storing it as refs/changes/main/stalls        
To ../server.git
 * [new reference]   HEAD -> refs/changes/main/stalls

$ git ls-remote origin | cut -f2
HEAD
refs/changes/main/stalls
refs/heads/main
```

Three things in that output are worth separating.

`remote: proc-receive: the server opened with version=1` is the hook reporting the first packet it was handed. No extras were offered, because push options have not been turned on yet.

`asked to take 0000... <new> refs/for/main/stalls` is the reference itself. The old name is forty zeros, as it always is for something that does not exist — and it will stay forty zeros for every push into this namespace, because `refs/for/main/stalls` is never created. It is a request, not a reference.

The last line of the push, `[new reference] HEAD -> refs/changes/main/stalls`, is the client printing what the hook said in its `option refname` line. Git did not decide that name. The hook did, and the hook also ran the `git update-ref` that made it exist, which is why `git ls-remote` can see it.

## Push options reach the hook too

Turn push options on at the server and the opening packet changes: the hook is now told that push options are available, and any the client sends arrive as their own list between the references and the answer.

```console runnable
$ git -C ../server.git config set receive.advertisePushOptions true

$ echo "The cheese stall opens at seven." >> yard.md

$ git commit -q -a -m "yard: note the cheese stall"

$ git push --push-option=reviewer=sam origin HEAD:refs/for/main/stalls
remote: proc-receive: the server opened with version=1 push-options        
remote: proc-receive: asked to take 0000000000000000000000000000000000000000 ec38c1171a70d57305c46b792cb5accf1e8fc473 refs/for/main/stalls        
remote: proc-receive: push option reviewer=sam        
remote: proc-receive: storing it as refs/changes/main/stalls        
To ../server.git
   60de12b..ec38c11  HEAD -> refs/changes/main/stalls
```

The opening line now reads `version=1 push-options`. In the packet itself those two are separated by a zero byte, not a space; the hook turns it into a space so it can be printed.

The push report has changed shape too. The first push said `[new reference]`; this one says `551d442..a9ef682`, because the hook looked up what `refs/changes/main/stalls` held before and reported that as `option old-oid`. The pushing side only knows what the hook tells it.

## Refusing from inside the conversation

A `proc-receive` hook refuses by answering `ng` instead of `ok`, with a reason. There is no exit status involved: the refusal is a packet.

```console runnable
$ cp ../policy/proc-receive-closed ../server.git/hooks/proc-receive

$ echo "The bread stall opens at eight." >> yard.md

$ git commit -q -a -m "yard: note the bread stall"

$ git push origin HEAD:refs/for/main/stalls
To ../server.git
 ! [remote rejected] HEAD -> refs/for/main/stalls (the review queue is closed until Monday)
error: failed to push some refs to '../server.git'

$ git push origin main
To ../server.git
   04e96c9..7e4ba23  main -> main
```

`! [remote rejected] HEAD -> refs/for/main/stalls (the review queue is closed until Monday)` is the client printing the hook's reason. The ordinary push of `main` straight afterwards is unaffected, because `main` was never the hook's business.

That is the whole of `proc-receive`. The protocol itself is the same packet format the fetch and push transports are built from, which is a subject of its own in [[protocols-and-negotiation]].

## Being told the index moved

`post-index-change` runs after the index has been written. It can refuse nothing, and its exit status is ignored. It gets two arguments: the first is `1` if the working tree was updated along with the index, the second is `1` if the write involved the skip-worktree bits.

Install the tracer and switch branches, which is the clearest way to move both the index and the working tree at once.

```console runnable
$ rm ../server.git/hooks/proc-receive

$ cp ../policy/trace-index .git/hooks/post-index-change

$ git switch side
post-index-change: worktree=1 skip-worktree=0
Switched to branch 'side'

$ git switch main
post-index-change: worktree=1 skip-worktree=0
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ echo "The pie stall opens at nine." >> yard.md

$ git add yard.md
post-index-change: worktree=0 skip-worktree=0

$ git status --short
post-index-change: worktree=0 skip-worktree=0
M  yard.md

$ git update-index --refresh
post-index-change: worktree=0 skip-worktree=1

$ echo "A line to throw away." >> yard.md

$ git restore yard.md
post-index-change: worktree=0 skip-worktree=0
```

`git switch` reports `worktree=1`: the files on disk changed with the index. `git add` reports `worktree=0`, because only the index moved. So does `git status`, which is a reminder that `status` writes the index whenever it has refreshed a stat entry, quietly, as a side effect of looking.

`git update-index --refresh` reports `skip-worktree=1` even though no skip-worktree bit moved. The second argument means the write came through the code path that can change those bits, not that one of them did.

`git restore` of a single path reports `worktree=0`. Restoring one file does not go through the tree-unpacking machinery that sets the first flag; switching branches, `git reset --hard`, a merge and `git read-tree -u` all do.

## The skip-worktree bit

Setting the bit and clearing it again both go through the same path, so both report the second argument as `1`. `git ls-files -v` shows the bit as the letter `S` in front of the name.

```console runnable
$ git update-index --skip-worktree yard.md
post-index-change: worktree=0 skip-worktree=1

$ git ls-files -v yard.md
S yard.md

$ git update-index --no-skip-worktree yard.md
post-index-change: worktree=0 skip-worktree=1

$ git commit -q -m "yard: note the pie stall"
post-index-change: worktree=0 skip-worktree=0
```

The commit at the end reports `0 0`: the index was written, nothing on disk moved, and no bit changed. Which operations really move those bits, and what the index looks like underneath, is the subject of [[index-and-tree-plumbing]].

## Asking before housekeeping

`pre-auto-gc` is the only hook Git asks for permission before doing something to itself. It takes no arguments and reads nothing. A non-zero exit means no housekeeping this time.

Getting it to fire takes a little arranging. `git gc --auto` does nothing unless the repository looks untidy, and it decides that by sampling one of the two hundred and fifty-six object directories and multiplying. A repository with four objects in it will never look untidy, whatever `gc.auto` is set to. The lab sets `gc.auto` to `1` so that the smallest mess counts, and `gc.autoDetach` to `false` so that the packing happens in this terminal rather than in the background where its words would be lost.

```console runnable
$ rm .git/hooks/post-index-change

$ cp ../policy/trace-auto-gc .git/hooks/pre-auto-gc

$ git config get gc.auto
1

$ git config get gc.autoDetach
false

$ git count-objects
18 objects, 72 kilobytes

$ mkdir crates

$ i=1; while [ $i -le 1200 ]; do echo "crate $i" > crates/$i.txt; i=$((i+1)); done

$ git add crates

$ git commit -q -m "yard: list the crates"

$ git count-objects
1221 objects, 4912 kilobytes

$ git gc --auto
pre-auto-gc: housekeeping is about to run
Auto packing the repository for optimum performance.
See "git help gc" for manual housekeeping.

$ git count-objects
0 objects, 0 kilobytes
```

Twelve hundred files became twelve hundred and eighteen loose objects, the hook was asked, it said yes, and `git gc --auto` packed the lot: `0 objects` loose afterwards.

## Refusing housekeeping

Swap in a hook that refuses and make the same mess again.

```console runnable
$ cp ../policy/busy-auto-gc .git/hooks/pre-auto-gc

$ mkdir boxes

$ i=1; while [ $i -le 1200 ]; do echo "box $i" > boxes/$i.txt; i=$((i+1)); done

$ git add boxes

$ git commit -q -m "yard: list the boxes"

$ git count-objects
1203 objects, 4840 kilobytes

$ git gc --auto
pre-auto-gc: not now, the yard is loading

$ git count-objects
1203 objects, 4840 kilobytes
```

`git gc --auto` printed the hook's reason, packed nothing, and exited without complaint. That is the contract: a refusal is not an error. The command that triggered the housekeeping — a commit, a fetch, a merge — must not fail because the repository declined to tidy itself. What `gc` actually does when it is allowed to run belongs to [[packs-and-performance]].

## Running a hook by hand

Some hooks cannot be triggered on this machine at all. The four Perforce hooks are run by `git p4 submit`, and there is no Perforce server here. `git hook run` runs a hook directly, with whatever arguments are given after `--`, which is enough to prove what each one is handed.

```console runnable
$ cp ../policy/trace-p4-prepare-changelist .git/hooks/p4-prepare-changelist

$ cp ../policy/trace-p4-changelist .git/hooks/p4-changelist

$ cp ../policy/trace-p4-post-changelist .git/hooks/p4-post-changelist

$ cp ../policy/strict-p4-pre-submit .git/hooks/p4-pre-submit

$ ls .git/hooks | grep -v sample
p4-changelist
p4-post-changelist
p4-pre-submit
p4-prepare-changelist
pre-auto-gc

$ git hook run p4-prepare-changelist -- ../policy/changelist.txt
p4-prepare-changelist: about to edit ../policy/changelist.txt

$ git hook run p4-changelist -- ../policy/changelist.txt
p4-changelist: the description is in ../policy/changelist.txt
p4-changelist: it reads: yard: add the jam stall to the list

$ git hook run p4-post-changelist
p4-post-changelist: the changelist went in

$ git hook run p4-pre-submit
p4-pre-submit: the oven tests have not been run

$ git hook run fsmonitor-watchman
error: cannot find a hook named fsmonitor-watchman
```

`p4-prepare-changelist` and `p4-changelist` both take one argument, the file holding the changelist description. `p4-post-changelist` and `p4-pre-submit` take none. The refusal from `p4-pre-submit` comes straight back as the exit status of `git hook run`, which is how `git p4 submit` would see it.

The last line is the useful failure: `git hook run fsmonitor-watchman` says there is no hook by that name. A `.sample` file is not a hook.

## What Git ships, and what it is for

Fourteen sample hooks come with every new repository. None of them run; the `.sample` suffix sees to that.

```console runnable
$ ls .git/hooks | grep sample
applypatch-msg.sample
commit-msg.sample
fsmonitor-watchman.sample
post-update.sample
pre-applypatch.sample
pre-commit.sample
pre-merge-commit.sample
pre-push.sample
pre-rebase.sample
pre-receive.sample
prepare-commit-msg.sample
push-to-checkout.sample
sendemail-validate.sample
update.sample

$ sed -n "7,19p" .git/hooks/fsmonitor-watchman.sample
# An example hook script to integrate Watchman
# (https://facebook.github.io/watchman/) with git to speed up detecting
# new and modified files.
#
# The hook is passed a version (currently 2) and last update token
# formatted as a string and outputs to stdout a new update token and
# all files that have been modified since the update token. Paths must
# be relative to the root of the working tree and separated by a single NUL.
#
# To enable this hook, rename this file to "query-watchman" and set
# 'git config core.fsmonitor .git/hooks/query-watchman'
#
my ($version, $last_update_token) = @ARGV;
```

`fsmonitor-watchman.sample` is the one worth reading. It is not a policy hook at all. It is a way to let an external file-watching service answer the question `git status` is slowest at: which files have changed since last time?

The header states the whole contract. The hook is given a version — currently `2` — and the token from the previous query. It prints a new token, and then every path that has changed since the old one, relative to the top of the working tree and separated by single zero bytes. It is wired up not by its file name but by `core.fsmonitor` pointing at it.

## The Perforce contracts

The two changelist hooks are easy to confuse, and the difference matters. Git's own manual states it plainly.

```console runnable
$ git help hooks | sed -n "/^   p4-changelist/,/^   p4-post-changelist/p" | head -n -2
   p4-changelist
       This hook is invoked by git-p4 submit.

       The p4-changelist hook is executed after the changelist message has been
       edited by the user. It can be bypassed with the --no-verify option. It
       takes a single parameter, the name of the file that holds the proposed
       changelist text. Exiting with a non-zero status causes the command to
       abort.

       The hook is allowed to edit the changelist file and can be used to
       normalize the text into some project standard format. It can also be
       used to refuse the Submit after inspect the message file.

       Run git-p4 submit --help for details.

   p4-prepare-changelist
       This hook is invoked by git-p4 submit.

       The p4-prepare-changelist hook is executed right after preparing the
       default changelist message and before the editor is started. It takes
       one parameter, the name of the file that contains the changelist text.
       Exiting with a non-zero status from the script will abort the process.

       The purpose of the hook is to edit the message file in place, and it is
       not suppressed by the --no-verify option. This hook is called even if
       --prepare-p4-only is set.

       Run git-p4 submit --help for details.
```

`p4-prepare-changelist` runs before the editor, and `--no-verify` does not suppress it. `p4-changelist` runs after the editor, and `--no-verify` does. Both take the description file and both may rewrite it; only the second can be skipped.

`p4-post-changelist` runs after the submit has already happened and cannot affect it. `p4-pre-submit` runs before anything starts and a refusal stops it.

## Where everything ended up

```console runnable
$ git ls-remote origin | cut -f2
HEAD
refs/changes/main/stalls
refs/heads/main

$ ls .git/hooks | grep -v sample
p4-changelist
p4-post-changelist
p4-pre-submit
p4-prepare-changelist
pre-auto-gc

$ git log --oneline
9f1e991 yard: list the boxes
300c9ce yard: list the crates
0ac379c yard: note the pie stall
7e4ba23 yard: note the bread stall
ec38c11 yard: note the cheese stall
60de12b yard: note the jam stall
04e96c9 yard: start the book

$ git count-objects
1203 objects, 4840 kilobytes
```

`refs/changes/main/stalls` exists on the server and `refs/for/main/stalls` never did. Twelve hundred objects are still loose because the hook that was asked about them said no.

## Practice

```task
id: adv-store-a-push-elsewhere
title: Take a reference and store it under another name
goal: |
  In the lab's `book`, install the `proc-receive` script from the `policy` folder on the bare `server.git`, tell that server to hand it everything under `refs/for`, and push `main` once the ordinary way so the server has the commit.

  Then add the line `The jam stall opens at six.` to `yard.md`, commit it with the message `yard: note the jam stall`, and push that commit to `refs/for/main/stalls`.

  Capture everything the push printed, on both streams, into `../push.txt`, and afterwards write every reference the server holds, one per line, into `../refs.txt`.
hints:
  - 'The hook goes in the bare repository: `cp ../policy/proc-receive ../server.git/hooks/proc-receive`.'
  - 'The setting is `git -C ../server.git config set receive.procReceiveRefs refs/for`.'
  - 'Push with `git push origin HEAD:refs/for/main/stalls > ../push.txt 2>&1`.'
  - '`git ls-remote origin | cut -f2 > ../refs.txt` lists what the server ended up with.'
setup: |
  AHOOKS_DIR=/home/learner/lab/hooks-and-policy/converting
  @include shared/advanced-hooks-start.sh
checks:
  - name: The hook was asked to take the reference, with no old name
    run: "grep -o 'asked to take 0000000000000000000000000000000000000000' /home/learner/lab/hooks-and-policy/converting/push.txt"
    expect: "asked to take 0000000000000000000000000000000000000000"
  - name: And said where it put it
    run: "grep -o 'storing it as refs/changes/main/stalls' /home/learner/lab/hooks-and-policy/converting/push.txt"
    expect: "storing it as refs/changes/main/stalls"
  - name: The server holds the new name and not the requested one
    run: "cat /home/learner/lab/hooks-and-policy/converting/refs.txt"
    expect: |
      HEAD
      refs/changes/main/stalls
      refs/heads/main
  - name: The commit was made
    run: "cd /home/learner/lab/hooks-and-policy/converting/book && git log -1 --format=%s"
    expect: "yard: note the jam stall"
solution: |
  cd ~/lab/hooks-and-policy/converting/book
  cp ../policy/proc-receive ../server.git/hooks/proc-receive
  git -C ../server.git config set receive.procReceiveRefs refs/for
  git push -q origin main
  printf '%s\n' 'The jam stall opens at six.' >> yard.md
  git commit -q -a -m 'yard: note the jam stall'
  git push origin HEAD:refs/for/main/stalls > ../push.txt 2>&1
  git ls-remote origin | cut -f2 > ../refs.txt
  cat ../push.txt ../refs.txt
```

```task
id: adv-watch-the-index
title: Catch both arguments of the index hook
goal: |
  In the lab's `book`, install the `trace-index` script from the `policy` folder as the hook that is told the index changed.

  Switch to the `side` branch and back to `main`, capturing both commands into `../switch.txt`. Then add the line `The pie stall opens at nine.` to `yard.md`, stage it with `git add`, and capture that into `../add.txt`.
hints:
  - 'The hook is installed as `.git/hooks/post-index-change`; the script is executable already.'
  - 'Send both streams to the file and append the second switch: `git switch side > ../switch.txt 2>&1` then `git switch main >> ../switch.txt 2>&1`.'
  - '`git add yard.md > ../add.txt 2>&1` catches the second one.'
setup: |
  AHOOKS_DIR=/home/learner/lab/hooks-and-policy/watching
  @include shared/advanced-hooks-start.sh
checks:
  - name: Switching branches moved the working tree, twice
    run: "grep -c 'post-index-change: worktree=1 skip-worktree=0' /home/learner/lab/hooks-and-policy/watching/switch.txt"
    expect: "2"
  - name: Staging a file did not
    run: "cat /home/learner/lab/hooks-and-policy/watching/add.txt"
    expect: "post-index-change: worktree=0 skip-worktree=0"
  - name: The line really was staged
    run: "cd /home/learner/lab/hooks-and-policy/watching/book && git diff --cached --name-only"
    expect: "yard.md"
solution: |
  cd ~/lab/hooks-and-policy/watching/book
  cp ../policy/trace-index .git/hooks/post-index-change
  git switch side > ../switch.txt 2>&1
  git switch main >> ../switch.txt 2>&1
  printf '%s\n' 'The pie stall opens at nine.' >> yard.md
  git add yard.md > ../add.txt 2>&1
  cat ../switch.txt ../add.txt
```

```task
id: adv-hold-off-housekeeping
title: Turn housekeeping away
goal: |
  In the lab's `book`, install the `busy-auto-gc` script from the `policy` folder as the hook Git asks before tidying up.

  Make a mess it would want to tidy: create a folder called `crates` holding twelve hundred files, each named for its number with a `.txt` suffix and holding one line, stage them and commit them with the message `yard: list the crates`.

  Record what `git count-objects` reports into `../before.txt`, then run `git gc --auto`, capturing both streams into `../gc.txt` and its exit status into `../status.txt`, and afterwards record `git count-objects` again into `../after.txt`.
hints:
  - 'The hook is installed as `.git/hooks/pre-auto-gc`.'
  - 'Twelve hundred files in one line, after `mkdir crates`: `i=1; while [ $i -le 1200 ]; do echo "crate $i" > crates/$i.txt; i=$((i+1)); done`.'
  - '`git count-objects > ../before.txt` on either side of the collection gives something to compare.'
  - '`git gc --auto > ../gc.txt 2>&1` then `echo $? > ../status.txt` records both.'
  - 'The lab has already set `gc.auto` to 1 and `gc.autoDetach` to false, so nothing else needs configuring.'
setup: |
  AHOOKS_DIR=/home/learner/lab/hooks-and-policy/sweeping
  @include shared/advanced-hooks-start.sh
checks:
  - name: The hook refused
    run: "grep -o 'not now, the yard is loading' /home/learner/lab/hooks-and-policy/sweeping/gc.txt"
    expect: "not now, the yard is loading"
  - name: And the command did not fail
    run: "cat /home/learner/lab/hooks-and-policy/sweeping/status.txt"
    expect: "0"
  - name: Nothing was packed
    run: "cd /home/learner/lab/hooks-and-policy/sweeping && cmp -s before.txt after.txt && echo unchanged"
    expect: "unchanged"
  - name: The objects really are still loose
    run: "grep -c '^0 objects' /home/learner/lab/hooks-and-policy/sweeping/after.txt"
    expect: "0"
  - name: The commit was made
    run: "cd /home/learner/lab/hooks-and-policy/sweeping/book && git log -1 --format=%s"
    expect: "yard: list the crates"
solution: |
  cd ~/lab/hooks-and-policy/sweeping/book
  cp ../policy/busy-auto-gc .git/hooks/pre-auto-gc
  mkdir crates
  i=1; while [ $i -le 1200 ]; do echo "crate $i" > crates/$i.txt; i=$((i+1)); done
  git add crates
  git commit -q -m 'yard: list the crates'
  git count-objects > ../before.txt
  git gc --auto > ../gc.txt 2>&1
  echo $? > ../status.txt
  git count-objects > ../after.txt
  cat ../before.txt ../gc.txt ../status.txt ../after.txt
```

```task
id: adv-run-a-hook-by-hand
title: Run a Perforce hook without Perforce
goal: |
  In the lab's `book`, install the `trace-p4-changelist` script from the `policy` folder as the `p4-changelist` hook and the `strict-p4-pre-submit` script as the `p4-pre-submit` hook.

  Run each of them with `git hook run`, handing `../policy/changelist.txt` to the first one. Capture the first into `../changelist.txt` and the second into `../submit.txt`, and record the second one's exit status in `../status.txt`.
hints:
  - 'Arguments for the hook come after a bare `--`: `git hook run p4-changelist -- ../policy/changelist.txt`.'
  - 'Both streams again: `> ../changelist.txt 2>&1`.'
  - 'A hook that refuses makes `git hook run` exit non-zero, so record it with `echo $? > ../status.txt` on the line after.'
setup: |
  AHOOKS_DIR=/home/learner/lab/hooks-and-policy/invoking
  @include shared/advanced-hooks-start.sh
checks:
  - name: The changelist hook was handed the file
    run: "grep -o 'the description is in ../policy/changelist.txt' /home/learner/lab/hooks-and-policy/invoking/changelist.txt"
    expect: "the description is in ../policy/changelist.txt"
  - name: And read it
    run: "grep -o 'yard: add the jam stall to the list' /home/learner/lab/hooks-and-policy/invoking/changelist.txt"
    expect: "yard: add the jam stall to the list"
  - name: The submit hook refused
    run: "cat /home/learner/lab/hooks-and-policy/invoking/submit.txt"
    expect: "p4-pre-submit: the oven tests have not been run"
  - name: And the refusal came back as the exit status
    run: "cat /home/learner/lab/hooks-and-policy/invoking/status.txt"
    expect: "1"
solution: |
  cd ~/lab/hooks-and-policy/invoking/book
  cp ../policy/trace-p4-changelist .git/hooks/p4-changelist
  cp ../policy/strict-p4-pre-submit .git/hooks/p4-pre-submit
  git hook run p4-changelist -- ../policy/changelist.txt > ../changelist.txt 2>&1
  git hook run p4-pre-submit > ../submit.txt 2>&1
  echo $? > ../status.txt
  cat ../changelist.txt ../submit.txt ../status.txt
```

```quiz
id: adv-who-writes-the-ref
question: "A push lands on `refs/for/main/topic`, the server has `receive.procReceiveRefs` set to `refs/for`, and the hook answers `ok` with an `option refname` line. Which reference does `receive-pack` write?"
options:
  - id: a
    text: "`refs/for/main/topic`, as asked"
  - id: b
    text: "The one named in the `option refname` line"
  - id: c
    text: "None of them: writing any reference is now the hook's job"
    correct: true
  - id: d
    text: "Both, so the request and the result can be told apart"
explanation: "Handing a namespace to `proc-receive` hands over the writing as well. `receive-pack` stores nothing under that namespace; the `option refname` line only tells the pushing side what name to print, and the reference exists because the hook created it."
```

```quiz
id: adv-index-arguments
question: "`post-index-change` is run with `0` as its first argument and `1` as its second. What happened?"
options:
  - id: a
    text: "The working tree was updated, and no skip-worktree bit moved"
  - id: b
    text: "The index was written through the path that can change skip-worktree bits, and nothing on disk changed"
    correct: true
  - id: c
    text: "The index write failed and was rolled back"
  - id: d
    text: "A file was deleted from the working tree"
explanation: "The first argument is `1` only when the working tree moved with the index, which happens for a branch switch, a hard reset, a merge or `git read-tree -u`. The second is `1` for any `git update-index` write, whether or not a bit really changed."
```

```quiz
id: adv-gc-refusal
question: "A `pre-auto-gc` hook exits with status 1 during a `git commit`. What happens?"
options:
  - id: a
    text: "The commit fails, and the message is kept in `.git/COMMIT_EDITMSG`"
  - id: b
    text: "Housekeeping is skipped and the commit goes ahead"
    correct: true
  - id: c
    text: "Housekeeping runs anyway, because the hook is only advisory"
  - id: d
    text: "Git retries the hook once before giving up"
explanation: "A refusal from `pre-auto-gc` cancels the housekeeping only. The command that triggered it carries on and reports success, which is why `git gc --auto` itself exits zero after the refusal."
```

```quiz
id: adv-sample-hooks
question: "A new repository contains `.git/hooks/fsmonitor-watchman.sample`. What does Git do with it?"
options:
  - id: a
    text: "Runs it whenever `git status` needs to know what changed"
  - id: b
    text: "Nothing: the `.sample` suffix means no hook by that name exists"
    correct: true
  - id: c
    text: "Runs it only if Watchman is installed"
  - id: d
    text: "Runs it once, when the repository is created"
explanation: "Samples are documentation that happens to be executable. Git looks for a hook by its exact name, so `git hook run fsmonitor-watchman` reports that it cannot find one. This hook is also unusual in being wired up by `core.fsmonitor` rather than by its file name."
```

```quiz
id: adv-p4-no-verify
question: "`git p4 submit --no-verify` is run with both `p4-prepare-changelist` and `p4-changelist` installed. Which of them runs?"
options:
  - id: a
    text: "Neither"
  - id: b
    text: "Both"
  - id: c
    text: "`p4-prepare-changelist` only"
    correct: true
  - id: d
    text: "`p4-changelist` only"
explanation: "`p4-prepare-changelist` runs before the editor and is explicitly not suppressed by `--no-verify`, because its purpose is to prepare the message rather than to check it. `p4-changelist` runs after the editor and is suppressed."
```
