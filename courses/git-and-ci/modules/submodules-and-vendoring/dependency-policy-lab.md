---
id: dependency-policy-lab
title: "Dependency policy and offline builds"
summary: "A build machine with no route to the dependency servers, a mirror that is one commit behind, and a superproject that pins exactly the commit the mirror does not have. This lab reads the pins, redirects every dependency URL at the mirror, finds the gap before the build hits it, and fills it from a bundle."
minutes: 95
objectives:
  - "Read a project's pins from the index with `git ls-tree` and from the checkouts with `git submodule status --recursive`"
  - "Redirect every dependency URL at a local mirror with `url.<base>.insteadOf`"
  - "See why that setting is ignored when it comes from the repository being cloned"
  - "Recognise the failure a mirror that is behind the pin produces"
  - "Detect the gap before the build with a policy script that reads the pins"
  - "Close it from a bundle rather than from the network"
  - "Finish a half-built tree that `git submodule status` already calls clean"
  - "Spot and correct a checkout that has drifted off its pin"
sources:
  - title: "git-config(1), url.<base>.insteadOf"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-urlltbasegtinsteadOf
  - title: "git-submodule(1), status"
    url: https://git-scm.com/docs/git-submodule#Documentation/git-submodule.txt-status--cached--recursive--ltpathgt82308203
  - title: "git-bundle(1)"
    url: https://git-scm.com/docs/git-bundle
resources:
  - title: "gitsubmodules(7)"
    url: https://git-scm.com/docs/gitsubmodules
    kind: reference
    note: "The three places a submodule's state lives, and which of them a given command reads."
  - title: "git-ls-tree(1)"
    url: https://git-scm.com/docs/git-ls-tree
    kind: reference
    note: "Reading recorded entries, including gitlinks, straight out of a commit."
---

## The machine with no route out

This is the build machine. It has the project, it has a mirror of the dependency servers, and it has no way to reach the servers themselves. Everything it needs is on the disk already — if the pins and the mirror agree.

They do not quite agree. That is the lab.

```console runnable
$ cd ~/lab/submodules-and-vendoring/policy-lab

$ ls
book
mirror
policy
updates
yard.git

$ ls mirror updates policy
mirror:
benchkit.git
tinylib.git
yardlib.git

policy:
check-mirror.sh

updates:
benchkit.bundle

$ cd book

$ git log --oneline
a3c49bb book: depend on yardlib and benchkit
fc9f690 book: start the yard book

$ cat .gitmodules
[submodule "deps/yardlib"]
	path = deps/yardlib
	url = file:///srv/yard/yardlib.git
[submodule "deps/benchkit"]
	path = deps/benchkit
	url = file:///srv/yard/benchkit.git
```

Three bare repositories in `mirror`, one bundle in `updates`, one script in `policy`, and a plain clone of the superproject with nothing initialised.

The URLs in `.gitmodules` name a server at `file:///srv/yard`. Nothing is mounted there. A build machine in a locked-down network is in exactly this position: the recorded URLs are the ones the developers use, and they are not reachable from here.

## What the project pins

```console runnable
$ git ls-tree HEAD deps/
160000 commit ceb54d535af692ade021debbcb8f1a86c7932cbd	deps/benchkit
160000 commit e0ba90d601a1931888a72f0cc20f38f3b25203ab	deps/yardlib

$ git submodule status --recursive
-ceb54d535af692ade021debbcb8f1a86c7932cbd deps/benchkit
-e0ba90d601a1931888a72f0cc20f38f3b25203ab deps/yardlib
```

Two readings of the same fact.

`git ls-tree HEAD deps/` reads the recorded commit out of the superproject's tree: mode `160000`, type `commit`, and the id of the commit each dependency is pinned to. This is the pin, and it is a property of the superproject's history — it is true whether or not anything has ever been cloned.

`git submodule status --recursive` reads the checkouts. The leading `-` on each line means there is no checkout at all yet, so what it prints is the pin again, for want of anything better. Once there are checkouts the two readings can disagree, and the rest of this lesson is largely about that disagreement.

Note what `--recursive` could not do here: there is a submodule inside `deps/benchkit`, and nothing knows about it yet, because finding it means reading benchkit's own `.gitmodules`, and benchkit has not been cloned. Recursion discovers nested dependencies one level at a time.

## The build, as the project describes it

```console runnable
$ git -c protocol.file.allow=always submodule update --init
Submodule 'deps/benchkit' (file:///srv/yard/benchkit.git) registered for path 'deps/benchkit'
Submodule 'deps/yardlib' (file:///srv/yard/yardlib.git) registered for path 'deps/yardlib'
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit'...
fatal: '/srv/yard/benchkit.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
fatal: clone of 'file:///srv/yard/benchkit.git' into submodule path '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit' failed
Failed to clone 'deps/benchkit'. Retry scheduled
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/yardlib'...
fatal: '/srv/yard/yardlib.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
fatal: clone of 'file:///srv/yard/yardlib.git' into submodule path '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/yardlib' failed
Failed to clone 'deps/yardlib'. Retry scheduled
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit'...
fatal: '/srv/yard/benchkit.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
fatal: clone of 'file:///srv/yard/benchkit.git' into submodule path '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit' failed
Failed to clone 'deps/benchkit' a second time, aborting
```

Two attempts each, in Git's own retry order, then it gives up. Read the first line of each pair: Git is doing exactly what the project told it to do, and `/srv/yard` is not there.

The job is to point those URLs somewhere that exists, **without editing `.gitmodules`** — that file belongs to the project, it is the same for every developer, and a build machine's local arrangements have no business in it.

## Redirecting the URLs

`url.<base>.insteadOf` rewrites any URL that starts with one prefix to start with another instead. One setting can redirect an entire server, which is why it is the normal way to put a mirror in front of a build.

The obvious place to put it is the repository's own config. That does not work:

```console runnable
$ git config set --local url."$HOME/lab/submodules-and-vendoring/policy-lab/mirror/".insteadOf file:///srv/yard/

$ git -c protocol.file.allow=always submodule update --init
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit'...
fatal: '/srv/yard/benchkit.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
fatal: clone of 'file:///srv/yard/benchkit.git' into submodule path '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit' failed
Failed to clone 'deps/benchkit'. Retry scheduled
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/yardlib'...
fatal: '/srv/yard/yardlib.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
fatal: clone of 'file:///srv/yard/yardlib.git' into submodule path '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/yardlib' failed
Failed to clone 'deps/yardlib'. Retry scheduled
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit'...
fatal: '/srv/yard/benchkit.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
fatal: clone of 'file:///srv/yard/benchkit.git' into submodule path '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit' failed
Failed to clone 'deps/benchkit' a second time, aborting

$ git config unset --local url."$HOME/lab/submodules-and-vendoring/policy-lab/mirror/".insteadOf
```

Nothing changed. Git read the setting — it is in `.git/config` and `git config get` would show it — and declined to apply it to the submodule clones.

This is the same rule as `protocol.file.allow`, and for the same reason: when Git clones a submodule it is acting on instructions from the repository, so settings taken from that repository cannot be allowed to redirect where the clone goes. A repository that could rewrite its own submodule URLs could send a clone anywhere. The setting is honoured from the user's global config, or from the command line, because both of those are the operator speaking rather than the project.

```console runnable
$ git -c protocol.file.allow=always -c url."$HOME/lab/submodules-and-vendoring/policy-lab/mirror/".insteadOf=file:///srv/yard/ submodule update --init
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit'...
done.
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/yardlib'...
done.
fatal: git upload-pack: not our ref ceb54d535af692ade021debbcb8f1a86c7932cbd
fatal: remote error: upload-pack: not our ref ceb54d535af692ade021debbcb8f1a86c7932cbd
fatal: Fetched in submodule path 'deps/benchkit', but it did not contain ceb54d535af692ade021debbcb8f1a86c7932cbd. Direct fetching of that commit failed.
```

Both clones ran. One of them still failed, and the failure is a different kind.

## A mirror behind the pin

Read the three lines again. The fetch succeeded — the mirror answered, the clone completed — and then Git asked for the pinned commit and the mirror said it had never heard of it. That is what the remote error means: upload-pack was asked for a commit that is not reachable from any ref it serves.

```console runnable
$ git submodule status
+644a9ffad0f7e5f2bebb2efa39ae59b625d7c3cb deps/benchkit (heads/main)
 e0ba90d601a1931888a72f0cc20f38f3b25203ab deps/yardlib (heads/main)

$ git status --short
 M deps/benchkit
 m deps/yardlib

$ ls -a deps/yardlib
.
..
.git

$ git -C deps/yardlib status --short
D  yardlib.md
```

The `+` is the signal. `deps/benchkit` has a checkout, and it is sitting on a commit that is **not** the pin: the mirror's own tip, which is as far as the clone could get. The project wants `ceb54d5`; the disk has `644a9ff`.

`git status` adds a second signal, in a column most people never read. Uppercase `M` against `deps/benchkit` means the gitlink is at a different commit from the one recorded. Lowercase `m` against `deps/yardlib` means that one **is** at the right commit, but its working tree is dirty — and dirty here turns out to mean empty.

That is the part worth remembering. `git submodule update` clones without a checkout and populates each directory afterwards, one submodule at a time. The abort came before yardlib's turn, so the clone is there, HEAD is on the pin, and not one file has been written. The submodule's own status says it plainly: the file is staged as deleted, because the index holds it and the directory does not.

A half-finished build leaves two different kinds of wrong behind, and only one of them is a `+`.

This is the failure that costs an afternoon, because it appears at the end of a long build on a machine nobody is watching. It is also entirely predictable before the build starts.

## Checking the mirror first

```console runnable
$ cat ../policy/check-mirror.sh
#!/bin/sh
# Reads every gitlink recorded in HEAD and asks the mirror whether it holds that commit.
# Usage, from inside a superproject: sh ../policy/check-mirror.sh <mirror directory>
mirror=$1
git ls-tree -r HEAD | while read -r mode type sha path; do
  [ "$type" = commit ] || continue
  repo="$mirror/$(basename "$path").git"
  if git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null; then
    echo "ok      $path $sha"
  else
    echo "MISSING $path $sha"
  fi
done

$ sh ../policy/check-mirror.sh ../mirror
MISSING deps/benchkit ceb54d535af692ade021debbcb8f1a86c7932cbd
ok      deps/yardlib e0ba90d601a1931888a72f0cc20f38f3b25203ab
```

Eleven lines of shell. It reads the pins out of HEAD exactly as `git ls-tree` did above, and for each one asks the matching mirror repository a single question: do you have this commit? `git cat-file -e <sha>^{commit}` answers with its exit status and prints nothing, which is all a check needs.

Run it before the build and the gap is a line of output rather than a failed job. Run it in a pre-push hook and a pin the mirror cannot serve never reaches the project at all — [[hooks-and-policy]] covers where that hook goes.

## Filling the gap from a bundle

The missing commits are not going to arrive over the network, because there is no network. They arrive the way everything else arrives on a machine like this: as a file.

```console runnable
$ git -C ../mirror/benchkit.git bundle verify "$HOME/lab/submodules-and-vendoring/policy-lab/updates/benchkit.bundle"
/home/learner/lab/submodules-and-vendoring/policy-lab/updates/benchkit.bundle is okay
The bundle contains this ref:
ceb54d535af692ade021debbcb8f1a86c7932cbd refs/heads/main
The bundle records a complete history.
The bundle uses this hash algorithm: sha1
```

A bundle is a single file holding real Git objects and the refs that point at them. `git bundle verify` says what is inside and whether this repository can use it: here it records a complete history, so it needs nothing already present to be useful.

[[bundles-and-backups]] is the module about making and moving them.

```console runnable
$ git -C ../mirror/benchkit.git fetch "$HOME/lab/submodules-and-vendoring/policy-lab/updates/benchkit.bundle" "refs/heads/*:refs/heads/*"
From /home/learner/lab/submodules-and-vendoring/policy-lab/updates/benchkit.bundle
   644a9ff..ceb54d5  main       -> main

$ sh ../policy/check-mirror.sh ../mirror
ok      deps/benchkit ceb54d535af692ade021debbcb8f1a86c7932cbd
ok      deps/yardlib e0ba90d601a1931888a72f0cc20f38f3b25203ab
```

A bundle is a valid source for `git fetch`, so the mirror is updated by fetching from a file. The refspec is written out in full because the bundle is not a configured remote and has no fetch refspec of its own.

One thing to watch: `git -C` changes directory before running, so a relative path in the rest of the command is relative to **that** directory, not to where you are standing. The bundle is named by an absolute path here for exactly that reason.

The policy script now has no complaints, which means the build can be expected to work.

```console runnable
$ git -c protocol.file.allow=always -c url."$HOME/lab/submodules-and-vendoring/policy-lab/mirror/".insteadOf=file:///srv/yard/ submodule update --init --recursive
From /home/learner/lab/submodules-and-vendoring/policy-lab/mirror/benchkit
   644a9ff..ceb54d5  main       -> origin/main
Submodule path 'deps/benchkit': checked out 'ceb54d535af692ade021debbcb8f1a86c7932cbd'
Submodule 'vendor/tinylib' (file:///srv/yard/tinylib.git) registered for path 'deps/benchkit/vendor/tinylib'
Cloning into '/home/learner/lab/submodules-and-vendoring/policy-lab/book/deps/benchkit/vendor/tinylib'...
done.
Submodule path 'deps/benchkit/vendor/tinylib': checked out '2fedc68f0542ed955638b33d3692bfe59daf0654'
```

It does. Note what the second run did and did not do: it fetched the new commits into the existing `deps/benchkit` clone rather than starting again, checked out the pin, and only then discovered benchkit's own `.gitmodules` and went one level deeper for `vendor/tinylib`. The same URL rewrite carried into the nested clone, because it is the operator's setting and applies to every transport in the process.

```console runnable
$ git status --short
 m deps/yardlib

$ ls -a deps/yardlib
.
..
.git

$ git submodule status
 ceb54d535af692ade021debbcb8f1a86c7932cbd deps/benchkit (remotes/origin/HEAD)
 e0ba90d601a1931888a72f0cc20f38f3b25203ab deps/yardlib (heads/main)
```

And there is the other half of the mess, untouched. `deps/yardlib` is still empty, and `git submodule status` still calls it clean.

That is the limit of the command, and it is worth being exact about. `git submodule status` compares commits: the one recorded in the superproject against the one the submodule's HEAD points at. Those two agree, so the line gets a space. Whether the files that commit describes are on the disk is a question it never asks — and `submodule update` did not write them, because HEAD was already where it wanted it.

```console runnable
$ git -c protocol.file.allow=always -c url."$HOME/lab/submodules-and-vendoring/policy-lab/mirror/".insteadOf=file:///srv/yard/ submodule update --force
Submodule path 'deps/benchkit': checked out 'ceb54d535af692ade021debbcb8f1a86c7932cbd'
Submodule path 'deps/yardlib': checked out 'e0ba90d601a1931888a72f0cc20f38f3b25203ab'

$ git status --short

$ cat deps/yardlib/yardlib.md
Opening times for the yard.
The gate is locked at nine.
```

`--force` stops asking and checks out regardless. On a build machine that is the setting you want: what is on the disk should be what the pin describes, not what Git thought it could skip.

Notice which command finally told the truth. `git status` in the superproject is clean only when the pins match **and** the trees are populated, which makes it the better gate of the two.

```console runnable
$ git submodule status --recursive
 ceb54d535af692ade021debbcb8f1a86c7932cbd deps/benchkit (remotes/origin/HEAD)
 2fedc68f0542ed955638b33d3692bfe59daf0654 deps/benchkit/vendor/tinylib (heads/main)
 e0ba90d601a1931888a72f0cc20f38f3b25203ab deps/yardlib (heads/main)

$ git ls-tree HEAD deps/
160000 commit ceb54d535af692ade021debbcb8f1a86c7932cbd	deps/benchkit
160000 commit e0ba90d601a1931888a72f0cc20f38f3b25203ab	deps/yardlib

$ git -C deps/benchkit rev-parse HEAD
ceb54d535af692ade021debbcb8f1a86c7932cbd

$ cat deps/benchkit/vendor/tinylib/tinylib.md
Weights and measures for the yard.
```

Three dependencies, three clean lines, and the pins in the tree match the commits on the disk. That is a reproducible build: another machine with the same mirror and the same bundle gets the same three commits.

## Drift

The last thing that goes wrong with pins is that somebody moves one by accident.

```console runnable
$ git -C deps/yardlib checkout -q HEAD~1

$ git submodule status
 ceb54d535af692ade021debbcb8f1a86c7932cbd deps/benchkit (remotes/origin/HEAD)
+cab2ecca937b73d291da57ec44b9d9ea3a8dba72 deps/yardlib (cab2ecc)

$ git status --short
 M deps/yardlib
```

A `+` again, and this time with no build involved at all: somebody checked something out inside the dependency. `git status` in the superproject reports the path as modified, with no hint of what actually changed, because from the superproject's point of view the only thing that changed is which commit that directory is at.

```console runnable
$ git -c protocol.file.allow=always -c url."$HOME/lab/submodules-and-vendoring/policy-lab/mirror/".insteadOf=file:///srv/yard/ submodule update
Submodule path 'deps/yardlib': checked out 'e0ba90d601a1931888a72f0cc20f38f3b25203ab'

$ git submodule status
 ceb54d535af692ade021debbcb8f1a86c7932cbd deps/benchkit (remotes/origin/HEAD)
 e0ba90d601a1931888a72f0cc20f38f3b25203ab deps/yardlib (heads/main)
```

`git submodule update` with no options is the fix: it puts every checkout back on its pin. The pin is the source of truth; the checkout is a copy that can wander.

```console runnable
$ git status --short

$ git submodule status --recursive
 ceb54d535af692ade021debbcb8f1a86c7932cbd deps/benchkit (remotes/origin/HEAD)
 2fedc68f0542ed955638b33d3692bfe59daf0654 deps/benchkit/vendor/tinylib (heads/main)
 e0ba90d601a1931888a72f0cc20f38f3b25203ab deps/yardlib (heads/main)
```

## Practice

```task
id: policy-record-the-pins
title: Record the pins and check them
goal: |
  In the lab, work in `book`. Without fetching anything, write the gitlink lines under `deps/` from HEAD into `../pins.txt`, run the supplied policy script against `../mirror` and save its report to `../report.txt`, then write just the paths the mirror cannot serve into `../missing.txt`.
hints:
  - '`git ls-tree HEAD deps/` prints the recorded entries without touching a remote.'
  - 'The script takes the mirror directory as its one argument: `sh ../policy/check-mirror.sh ../mirror`.'
  - 'The report marks each line with `ok` or `MISSING`; the second field is the path.'
setup: |
  POLL_DIR=/home/learner/lab/submodules-and-vendoring/pinning
  @include shared/policy-lab-start.sh
checks:
  - name: The pins are recorded, both of them
    run: "awk '{print $3, $4}' /home/learner/lab/submodules-and-vendoring/pinning/pins.txt"
    expect: |
      ceb54d535af692ade021debbcb8f1a86c7932cbd deps/benchkit
      e0ba90d601a1931888a72f0cc20f38f3b25203ab deps/yardlib
  - name: The report says which one the mirror cannot serve
    run: "awk '{print $1, $2}' /home/learner/lab/submodules-and-vendoring/pinning/report.txt"
    expect: |
      MISSING deps/benchkit
      ok deps/yardlib
  - name: The report is about the pins that were recorded
    run: "cd /home/learner/lab/submodules-and-vendoring/pinning && test -s pins.txt && test \"$(awk '{print $3}' pins.txt | sort)\" = \"$(awk '{print $3}' report.txt | sort)\" && echo agree"
    expect: "agree"
  - name: And the gap is written down on its own
    run: "cat /home/learner/lab/submodules-and-vendoring/pinning/missing.txt"
    expect: "deps/benchkit"
solution: |
  cd ~/lab/submodules-and-vendoring/pinning/book
  git ls-tree HEAD deps/ > ../pins.txt
  sh ../policy/check-mirror.sh ../mirror > ../report.txt
  grep "^MISSING" ../report.txt | awk '{print $2}' > ../missing.txt
  cat ../pins.txt
  cat ../report.txt
  cat ../missing.txt
```

```task
id: policy-build-from-the-mirror
title: Build what the mirror can serve
goal: |
  In the lab, work in `book`. Initialise the submodules from the mirror by rewriting `file:///srv/yard/` to the lab's own `mirror` directory on the command line, saving everything the command prints — including its errors — into `../build.log`.

  One dependency will come out at its pin and one will not. Do not repair anything yet.
hints:
  - 'The rewrite is `-c url.<replacement>.insteadOf=<prefix>`, and the replacement must end with a slash, as the prefix does.'
  - 'Local paths still need `-c protocol.file.allow=always`.'
  - 'Redirect both streams into the log: `> ../build.log 2>&1`.'
setup: |
  POLL_DIR=/home/learner/lab/submodules-and-vendoring/offline
  @include shared/policy-lab-start.sh
checks:
  - name: The dependency the mirror has is at its pin
    run: "git -C /home/learner/lab/submodules-and-vendoring/offline/book/deps/yardlib rev-parse HEAD"
    expect: "e0ba90d601a1931888a72f0cc20f38f3b25203ab"
  - name: The other one stopped at what the mirror had
    run: "git -C /home/learner/lab/submodules-and-vendoring/offline/book/deps/benchkit rev-parse HEAD"
    expect: "644a9ffad0f7e5f2bebb2efa39ae59b625d7c3cb"
  - name: And the other one is off its pin
    run: "cd /home/learner/lab/submodules-and-vendoring/offline/book && git submodule status | awk '{ print ($0 ~ /^\\+/ ? \"moved\" : \"clean\"), $2 }'"
    expect: |
      moved deps/benchkit
      clean deps/yardlib
  - name: The log holds the reason
    run: "grep -c 'Direct fetching of that commit failed' /home/learner/lab/submodules-and-vendoring/offline/build.log"
    expect: "1"
solution: |
  cd ~/lab/submodules-and-vendoring/offline/book
  git -c protocol.file.allow=always -c url."$HOME/lab/submodules-and-vendoring/offline/mirror/".insteadOf=file:///srv/yard/ submodule update --init > ../build.log 2>&1
  cat ../build.log
  git submodule status
```

```task
id: policy-repair-the-mirror
title: Repair the mirror and finish the build
goal: |
  In the lab, work in `book`. Bring the mirror up to the pin by fetching `updates/benchkit.bundle` into `mirror/benchkit.git` with the refspec `refs/heads/*:refs/heads/*`, confirm the policy script is satisfied, and then complete the build — every dependency, including the one nested inside `deps/benchkit`.
hints:
  - 'A bundle is a valid source for `git fetch`; name it with an absolute path, since `git -C` has already changed directory.'
  - 'Re-run `sh ../policy/check-mirror.sh ../mirror` before building and the answer should be two `ok` lines.'
  - '`--recursive` is what reaches the submodule inside the dependency.'
setup: |
  POLL_DIR=/home/learner/lab/submodules-and-vendoring/mirroring
  @include shared/policy-lab-start.sh
checks:
  - name: The mirror now holds the pinned commit
    run: "git -C /home/learner/lab/submodules-and-vendoring/mirroring/mirror/benchkit.git cat-file -e ceb54d535af692ade021debbcb8f1a86c7932cbd^{commit} && echo present"
    expect: "present"
  - name: The policy script is satisfied
    run: "cd /home/learner/lab/submodules-and-vendoring/mirroring/book && sh ../policy/check-mirror.sh ../mirror | awk '{print $1, $2}'"
    expect: |
      ok deps/benchkit
      ok deps/yardlib
  - name: All three checkouts sit on their pins
    run: "cd /home/learner/lab/submodules-and-vendoring/mirroring/book && git submodule status --recursive | awk '{print $1, $2}'"
    expect: |
      ceb54d535af692ade021debbcb8f1a86c7932cbd deps/benchkit
      2fedc68f0542ed955638b33d3692bfe59daf0654 deps/benchkit/vendor/tinylib
      e0ba90d601a1931888a72f0cc20f38f3b25203ab deps/yardlib
  - name: Including the nested one, with its content
    run: "cat /home/learner/lab/submodules-and-vendoring/mirroring/book/deps/benchkit/vendor/tinylib/tinylib.md"
    expect: "Weights and measures for the yard."
solution: |
  cd ~/lab/submodules-and-vendoring/mirroring/book
  git -C ../mirror/benchkit.git fetch "$HOME/lab/submodules-and-vendoring/mirroring/updates/benchkit.bundle" "refs/heads/*:refs/heads/*"
  sh ../policy/check-mirror.sh ../mirror
  git -c protocol.file.allow=always -c url."$HOME/lab/submodules-and-vendoring/mirroring/mirror/".insteadOf=file:///srv/yard/ submodule update --init --recursive
  git submodule status --recursive
```

```task
id: policy-gate-a-new-pin
title: Catch a pin the mirror cannot serve
goal: |
  In the lab, work in `book`. Repair the mirror from the bundle and complete the build as before. Then make a change upstream would not have: inside `deps/yardlib`, set the identity to Day Baker and day@yard.example, add the line `The side gate opens at six.` to `yardlib.md` and commit it with the message `yardlib: the side gate`.

  Record the new pin in the superproject with the message `book: move the yardlib pin`, then run the policy script again and save its report to `../gate.txt`.
hints:
  - 'The submodule is its own repository: `cd deps/yardlib` and commit there first.'
  - 'Back in the superproject, `git add deps/yardlib` stages the moved gitlink.'
  - 'The new commit exists only in your checkout, so the mirror cannot serve it — which is the point.'
setup: |
  POLL_DIR=/home/learner/lab/submodules-and-vendoring/checking
  @include shared/policy-lab-start.sh
checks:
  - name: The gate catches the new pin and nothing else
    run: "awk '{print $1, $2}' /home/learner/lab/submodules-and-vendoring/checking/gate.txt"
    expect: |
      ok deps/benchkit
      MISSING deps/yardlib
  - name: The superproject records the commit that was just made
    run: "cd /home/learner/lab/submodules-and-vendoring/checking/book && test \"$(git ls-tree HEAD deps/yardlib | awk '{print $3}')\" = \"$(git -C deps/yardlib rev-parse HEAD)\" && echo matched"
    expect: "matched"
  - name: Which is a third commit in the dependency
    run: "cd /home/learner/lab/submodules-and-vendoring/checking/book/deps/yardlib && git log --oneline | wc -l && git log -1 --format=%s"
    expect: |
      3
      yardlib: the side gate
  - name: And the mirror has never seen it
    run: "cd /home/learner/lab/submodules-and-vendoring/checking && sha=$(git -C book/deps/yardlib rev-parse HEAD) && { git -C mirror/yardlib.git cat-file -e \"$sha^{commit}\" 2>/dev/null && echo present || echo absent; } && git -C book/deps/yardlib log -1 --format=%s"
    expect: |
      absent
      yardlib: the side gate
solution: |
  cd ~/lab/submodules-and-vendoring/checking/book
  git -C ../mirror/benchkit.git fetch "$HOME/lab/submodules-and-vendoring/checking/updates/benchkit.bundle" "refs/heads/*:refs/heads/*"
  git -c protocol.file.allow=always -c url."$HOME/lab/submodules-and-vendoring/checking/mirror/".insteadOf=file:///srv/yard/ submodule update --init --recursive
  cd deps/yardlib
  git config set --local user.name "Day Baker"
  git config set --local user.email day@yard.example
  echo "The side gate opens at six." >> yardlib.md
  git commit -q -a -m "yardlib: the side gate"
  cd ../..
  git add deps/yardlib
  git commit -q -m "book: move the yardlib pin"
  sh ../policy/check-mirror.sh ../mirror > ../gate.txt
  cat ../gate.txt
```

## Check yourself

```quiz
id: policy-why-local-config-ignored
question: "`url.<base>.insteadOf` is set in a superproject's own `.git/config`. Why do its submodule clones still use the unrewritten URLs?"
options:
  - id: a
    text: "The setting only applies to `git clone`, not to `git submodule update`."
  - id: b
    text: "Git will not let the repository it is acting on redirect where its submodule clones go; the setting is honoured from the user's global config or the command line instead."
    correct: true
  - id: c
    text: "The replacement path must be absolute, and a local config cannot hold an absolute path."
  - id: d
    text: "Submodule URLs are read from `.gitmodules`, which rewriting never touches."
explanation: "Cloning a submodule means following instructions from the repository. If that repository could also rewrite the destination, it could send the clone anywhere. The same rule governs `protocol.file.allow`: the operator may set it, the project may not."
```

```quiz
id: policy-mirror-behind
question: "A build reports that it fetched in a submodule path but the result did not contain the pinned commit, and direct fetching of that commit failed. What is wrong?"
options:
  - id: a
    text: "The submodule URL is wrong, so the fetch reached the wrong repository."
  - id: b
    text: "The remote answered, but it does not have the pinned commit — typically a mirror that has not been refreshed since the pin moved."
    correct: true
  - id: c
    text: "The pinned commit was garbage collected in the superproject."
  - id: d
    text: "The working tree in the submodule has local modifications."
explanation: "The fetch worked; the commit is simply not reachable from anything the remote serves. Fixing it means getting those objects into the remote — from the real server, or from a bundle — not changing anything in the superproject."
```

```quiz
id: policy-plus-prefix
question: "`git submodule status` prints a line beginning with `+`. What does that mean?"
options:
  - id: a
    text: "The submodule is not initialised."
  - id: b
    text: "The submodule has uncommitted changes in its working tree."
  - id: c
    text: "The checkout is at a different commit from the one the superproject pins."
    correct: true
  - id: d
    text: "The submodule has commits that have not been pushed."
explanation: "A leading `-` means no checkout, a space means the checkout matches the pin, and `+` means it does not. `git submodule update` with no options puts it back, because the pin is the source of truth."
```

```quiz
id: policy-check-before-build
question: "Why read the pins and interrogate the mirror before starting a build, when the build would discover the same problem itself?"
options:
  - id: a
    text: "The build's error message does not say which commit is missing."
  - id: b
    text: "The check costs nothing, names the gap precisely, and can run anywhere the pins and the mirror are readable — including in a hook, before a bad pin is ever published."
    correct: true
  - id: c
    text: "`git submodule update` cannot be run twice on the same repository."
  - id: d
    text: "Reading the pins repairs the mirror as a side effect."
explanation: "The check is `git ls-tree` plus one `git cat-file -e` per dependency. It turns a failure at the end of a long build into a line of output at the start of one, and the same script run before a push stops a pin the mirror cannot serve from reaching anybody else."
```
