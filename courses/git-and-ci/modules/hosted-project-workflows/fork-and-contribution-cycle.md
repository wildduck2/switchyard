---
id: fork-and-contribution-cycle
title: Forks and contributions
summary: "A fork is a bare clone somebody else cannot push to, a proposal is a row pointing at a commit, and the contribution cycle is four Git commands around them. This lesson builds the whole thing on one machine — it forks a project with git clone --bare, compares that with --mirror, wires origin and upstream into one clone, pushes a topic branch, writes the proposal into a JSON file, lets the project move on underneath it, rebases, force-pushes with a lease, and watches the recorded approval go stale."
minutes: 55
objectives:
  - "Say what a fork is in Git terms, and how git clone --bare differs from git clone --mirror"
  - "Wire origin and upstream into one clone and read git remote -v and git branch -avv"
  - "Push a topic branch to a fork and set its upstream in one command"
  - "Record a proposal as a branch, a base and a commit, and say what the service keeps and what it does not"
  - "Measure divergence with git rev-list --left-right --count and git merge-base --is-ancestor"
  - "Rebase a topic onto a moved base and prove with git range-diff that the patches survived"
  - "Explain why the rebased branch needs --force-with-lease and why a recorded approval does not survive it"
  - "Bring a fork's main branch level with the project's with a fast-forward merge"
sources:
  - title: "Pro Git, Contributing to a Project"
    url: https://git-scm.com/book/en/v2/GitHub-Contributing-to-a-Project
  - title: "git-clone(1), --bare and --mirror"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---mirror
  - title: "git-range-diff(1)"
    url: https://git-scm.com/docs/git-range-diff
resources:
  - title: "git-rev-list(1), --left-right"
    url: https://git-scm.com/docs/git-rev-list#Documentation/git-rev-list.txt---left-right
    kind: reference
    note: "With --count and a three-dot range, the two numbers are how far each side has gone alone."
  - title: "git-merge-base(1), --is-ancestor"
    url: https://git-scm.com/docs/git-merge-base#Documentation/git-merge-base.txt---is-ancestor
    kind: reference
    note: "Prints nothing and answers with its exit status, which is what makes it useful in a script."
---

## What a fork actually is

A fork, on a hosting service, is a copy of a repository under your own account. The service makes it with the same command you would: a bare clone. What makes it a fork rather than a backup is who may push to it — you may push to yours, you may not push to the project's — and the fact that the service remembers which repository it was copied from, so it can offer to carry a branch from one to the other.

Everything else about the arrangement is ordinary Git. Your clone has two remotes, because there are two repositories you care about: your fork, which you push to, and the project, which you follow. The proposal — a pull request, a merge request, whatever the service calls it — is a row in the service's database holding a branch name, a base branch and a commit hash. It is not a copy of your work. The work is in the repositories; the proposal points at it.

This lesson does all of it on one machine, with a JSON file where the service's database would be, because the parts that matter are the Git parts and they are the same either way.

## The project, before anybody forks it

```console runnable
$ pwd
/home/learner/lab/hosted-project-workflows/fork

$ ls -A
reviews.json

$ ls /srv/git/fork
yard.git

$ git -C /srv/git/fork/yard.git log --format="%h  %an  %s" main
1204651  Day Baker  Note the gate hour
962cf6a  Day Baker  Add the oven list
415fcad  Day Baker  Start the yard book

$ cat reviews.json
{
  "project": "yard",
  "requests": []
}
```

One bare repository, three commits, and an empty list of proposals. Nothing has been forked yet.

## Forking it

```console runnable
$ git clone --bare /srv/git/fork/yard.git /srv/git/fork/yard-fork.git
Cloning into bare repository '/srv/git/fork/yard-fork.git'...
done.

$ git -C /srv/git/fork/yard-fork.git for-each-ref --format="%(refname)  %(objectname:short)"
refs/heads/main  1204651

$ git -C /srv/git/fork/yard-fork.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
remote.origin.url=/srv/git/fork/yard.git

$ git clone --mirror /srv/git/fork/yard.git /srv/git/fork/yard-mirror.git
Cloning into bare repository '/srv/git/fork/yard-mirror.git'...
done.

$ git -C /srv/git/fork/yard-mirror.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
remote.origin.url=/srv/git/fork/yard.git
remote.origin.tagopt=--no-tags
remote.origin.fetch=+refs/*:refs/*
remote.origin.mirror=true

$ rm -rf /srv/git/fork/yard-mirror.git
```

`git clone --bare` is the fork. The copy has the project's branch at the same commit, and its configuration records where it came from in `remote.origin.url` — which is as much as the service needs to know to say *forked from the yard*.

The comparison with `--mirror` is worth making once, because the two are easy to confuse and they behave differently. A mirror adds three settings: a fetch refspec of `+refs/*:refs/*`, which is *every* ref including the ones Git does not normally copy, `mirror = true`, and `tagopt = --no-tags`. A `git remote update` in a mirror therefore overwrites its refs with whatever the other end now has. That is right for a backup or a replica and wrong for a fork: a fork is supposed to diverge, and anything that overwrote your branches every time the project moved would throw your work away. Forks get `--bare`; replicas get `--mirror`.

## Two remotes in one clone

```console runnable
$ git clone /srv/git/fork/yard-fork.git work
Cloning into 'work'...
done.

$ git -C work remote add upstream /srv/git/fork/yard.git

$ git -C work remote -v
origin	/srv/git/fork/yard-fork.git (fetch)
origin	/srv/git/fork/yard-fork.git (push)
upstream	/srv/git/fork/yard.git (fetch)
upstream	/srv/git/fork/yard.git (push)

$ git -C work fetch upstream
From /srv/git/fork/yard
 * [new branch]      main       -> upstream/main

$ git -C work branch -avv
* main                  1204651 [origin/main] Note the gate hour
  remotes/origin/HEAD   -> origin/main
  remotes/origin/main   1204651 Note the gate hour
  remotes/upstream/HEAD -> upstream/main
  remotes/upstream/main 1204651 Note the gate hour

$ git -C work config set --local user.name 'Night Baker'

$ git -C work config set --local user.email night@yard.example
```

The clone is made from the fork, so `origin` is the fork — the repository you can push to. The project is added by hand under the name `upstream`, which is a convention and nothing more; Git attaches no meaning to either name.

After the fetch, `git branch -avv` shows the whole picture in one screen: a local `main` tracking `origin/main`, the fork's branches under `remotes/origin/`, and the project's under `remotes/upstream/`. All three are at the same commit, because nothing has happened yet. Setting the identity per repository is the last piece of housekeeping: the commits in a contribution carry the address the project will see, and a fork is exactly the place where a machine-local default address slips into somebody else's history.

## The contribution

```console runnable
$ git -C work switch -c specials
Switched to a new branch 'specials'

$ printf 'Monday: rye\n' > work/specials.md

$ git -C work add specials.md

$ git -C work commit -q -m 'Start the specials board'

$ printf 'Monday: rye\nTuesday: olive\n' > work/specials.md

$ git -C work commit -q -a -m 'Add the Tuesday loaf'

$ git -C work push -u origin specials
To /srv/git/fork/yard-fork.git
 * [new branch]      specials -> specials
branch 'specials' set up to track 'origin/specials'.

$ git -C /srv/git/fork/yard-fork.git for-each-ref --format="%(refname)  %(objectname:short)"
refs/heads/main  1204651
refs/heads/specials  d947dcc
```

A branch, two commits, one push. `git push -u origin specials` creates the branch in the fork and records `origin/specials` as its upstream, which is what makes later `git push` and `git status` work without arguments.

Note where the branch went: into the fork, which is the repository you own. The project's repository has not been touched and does not know any of this happened yet.

## Writing the proposal down

```console runnable
$ git -C work log --oneline upstream/main..specials
d947dcc Add the Tuesday loaf
2d3c139 Start the specials board

$ git -C work diff --stat upstream/main...specials
 specials.md | 2 ++
 1 file changed, 2 insertions(+)

$ H=$(git -C work rev-parse specials); jq --arg sha "$H" '.requests += [{number: 7, title: "A specials board", branch: "specials", base: "main", head: $sha, approved: $sha, state: "open"}]' reviews.json > reviews.next && mv reviews.next reviews.json

$ jq '.requests[0]' reviews.json
{
  "number": 7,
  "title": "A specials board",
  "branch": "specials",
  "base": "main",
  "head": "d947dcc0e87e7049b9f120518835ba61f54730ad",
  "approved": "d947dcc0e87e7049b9f120518835ba61f54730ad",
  "state": "open"
}
```

Two commands describe the contribution before anything is recorded. `git log upstream/main..specials` lists the commits that are on the branch and not on the project's main — the commits being proposed. `git diff upstream/main...specials`, with three dots, is the diff a reviewer reads: not *branch against the project's tip*, which would include everything the project did meanwhile, but *branch against the commit they parted at*.

Then the proposal itself: a number, a title, the branch, the base, the commit at the head of the branch, and the state. The `approved` field is the one to watch for the rest of this lesson. A real service keeps the same things — and, crucially, keeps them *beside* the repository, which is why none of this comes with a clone.

## The project moves on

```console runnable
$ git clone -q /srv/git/fork/yard.git maintainer

$ printf 'Thursday: delivery at six\n' > maintainer/delivery.md

$ git -C maintainer add delivery.md

$ git -C maintainer -c user.name='Day Baker' -c user.email=day@yard.example commit -q -m 'Add the delivery list'

$ printf 'The yard opens at five.\nThe gate is locked at nine.\nCompost goes out on Thursday.\n' > maintainer/yard.md

$ git -C maintainer -c user.name='Day Baker' -c user.email=day@yard.example commit -q -a -m 'Note the compost day'

$ git -C maintainer push origin main
To /srv/git/fork/yard.git
   1204651..8b006b8  main -> main

$ rm -rf maintainer

$ git -C work fetch upstream
From /srv/git/fork/yard
   1204651..8b006b8  main       -> upstream/main

$ git -C work log --oneline --graph --all
* d947dcc Add the Tuesday loaf
* 2d3c139 Start the specials board
| * 8b006b8 Note the compost day
| * b209464 Add the delivery list
|/  
* 1204651 Note the gate hour
* 962cf6a Add the oven list
* 415fcad Start the yard book

$ git -C work rev-list --left-right --count upstream/main...specials
2	2

$ git -C work merge-base --is-ancestor upstream/main specials; echo "ancestor: $?"
ancestor: 1
```

While the proposal sat there, the project gained two commits. The graph shows the shape that follows: a shared trunk, the project's two commits on one side, the contribution's two on the other.

Two ways to measure it, both worth keeping. `git rev-list --left-right --count upstream/main...specials` prints two counts, `2` and `2` — two commits only the project has, two only the branch has. And `git merge-base --is-ancestor upstream/main specials` prints nothing at all and answers with its exit status, which is `1` here: the project's tip is *not* an ancestor of the branch, so the branch cannot be fast-forwarded in. That exit status is the question every service is asking when it tells you a proposal is out of date.

## Rebasing onto the new base

```console runnable
$ git -C work switch specials
Already on 'specials'
Your branch is up to date with 'origin/specials'.

$ git -C work rebase --quiet upstream/main

$ git -C work log --oneline --graph --all
* 660d2d5 Add the Tuesday loaf
* e85c8cb Start the specials board
* 8b006b8 Note the compost day
* b209464 Add the delivery list
| * d947dcc Add the Tuesday loaf
| * 2d3c139 Start the specials board
|/  
* 1204651 Note the gate hour
* 962cf6a Add the oven list
* 415fcad Start the yard book

$ git -C work range-diff 'specials@{1}...specials'
-:  ------- > 1:  b209464 Add the delivery list
-:  ------- > 2:  8b006b8 Note the compost day
1:  2d3c139 = 3:  e85c8cb Start the specials board
2:  d947dcc = 4:  660d2d5 Add the Tuesday loaf

$ git -C work rev-list --left-right --count upstream/main...specials
0	2
```

`git rebase upstream/main` takes the commits that are only on the branch and applies them again on top of the project's current tip. With `--quiet` it says nothing; without it, Git prints its progress and a line saying it rebased the branch.

The graph afterwards tells the story in two halves: the branch now sits on top of the project's two commits, and the commits it had before are still there, off to one side, held by nothing but the reflog. **They are different commits.** Same changes, same authors, new parents, new hashes — your hashes will not be the ones printed here, because a rebase writes the committer date as *now*.

`git range-diff` is how you prove the changes survived. Reading its output: `=` means the commit on the left and the commit on the right make the same change, so the two entries that matter are unchanged; the two `-: ------- >` lines are the project's commits, which are new to this range and were not in the old one. Nothing says `!`, so nothing was altered in the move.

And the counts are now `0` and `2`: nothing the project has is missing from the branch, and the branch is two commits ahead. The proposal can be fast-forwarded in.

## Pushing a rewritten branch

```console runnable
$ git -C work push --force-with-lease
To /srv/git/fork/yard-fork.git
 + d947dcc...660d2d5 specials -> specials (forced update)

$ git -C /srv/git/fork/yard-fork.git for-each-ref --format="%(refname)  %(objectname:short)"
refs/heads/main  1204651
refs/heads/specials  660d2d5

$ jq -r '.requests[0] | .head, .approved' reviews.json
d947dcc0e87e7049b9f120518835ba61f54730ad
d947dcc0e87e7049b9f120518835ba61f54730ad

$ jq -r '.requests[0] | if .head == .approved then "the approval is for the commit being proposed" else "the approval is for a commit that is no longer proposed" end' reviews.json
the approval is for the commit being proposed

$ H=$(git -C work rev-parse specials); jq --arg sha "$H" '.requests[0].head = $sha' reviews.json > reviews.next && mv reviews.next reviews.json

$ jq -r '.requests[0] | .head, .approved' reviews.json
660d2d50a13d60d1affcab099ba9c2b429c6a4d7
d947dcc0e87e7049b9f120518835ba61f54730ad

$ jq -r '.requests[0] | if .head == .approved then "the approval is for the commit being proposed" else "the approval is for a commit that is no longer proposed" end' reviews.json
the approval is for a commit that is no longer proposed
```

The branch in the fork is now behind a history that no longer matches, so an ordinary push is refused and `--force-with-lease` is the right tool: it overwrites the fork's branch only if the fork's branch is still where this clone last saw it. The `+` and `(forced update)` on the output line are the rewrite landing.

Then the part people learn the hard way. The proposal's recorded `head` still names the commit that existed before the rebase, so the first comparison says the approval is for the commit being proposed. Update `head` to the new tip — which is what a service does for you, by watching the branch — and the same comparison now says the approval is for a commit that is no longer proposed.

That is not a bookkeeping detail; it is the whole reason a rebase during review is a real cost. **An approval is an approval of a commit.** Rewrite the commit and the approval refers to something nobody is proposing any more, which is why a service either drops its approvals on a force push or makes a point of showing you that they are stale — and why a rule that *this* commit must be approved before it may be pushed has to compare hashes, which is what [[hooks-and-policy]] does with a `pre-receive` hook.

## Bringing the fork level

```console runnable
$ git -C work switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ git -C work merge --ff-only upstream/main
Updating 1204651..8b006b8
Fast-forward
 delivery.md | 1 +
 yard.md     | 1 +
 2 files changed, 2 insertions(+)
 create mode 100644 delivery.md

$ git -C work push origin main
To /srv/git/fork/yard-fork.git
   1204651..8b006b8  main -> main

$ git -C /srv/git/fork/yard-fork.git log --format="%h  %s" -1 main
8b006b8  Note the compost day

$ git -C /srv/git/fork/yard.git log --format="%h  %s" -1 main
8b006b8  Note the compost day
```

The fork's `main` was left behind when the project moved. `git merge --ff-only upstream/main` moves the local branch forward and refuses to do anything else — no merge commit, no surprise — and pushing it to `origin` leaves the fork's main exactly level with the project's. Both repositories now have the same commit at `main`.

Doing this before starting the next branch is the whole maintenance burden of a fork. Skip it and every topic branch starts from a stale base, and every one of them needs the rebase this lesson just did.

## The cycle, in full

```console runnable
$ git -C work branch -avv
* main                    8b006b8 [origin/main] Note the compost day
  specials                660d2d5 [origin/specials] Add the Tuesday loaf
  remotes/origin/HEAD     -> origin/main
  remotes/origin/main     8b006b8 Note the compost day
  remotes/origin/specials 660d2d5 Add the Tuesday loaf
  remotes/upstream/HEAD   -> upstream/main
  remotes/upstream/main   8b006b8 Note the compost day

$ git -C work log --oneline specials
660d2d5 Add the Tuesday loaf
e85c8cb Start the specials board
8b006b8 Note the compost day
b209464 Add the delivery list
1204651 Note the gate hour
962cf6a Add the oven list
415fcad Start the yard book

$ jq -c '.requests[0] | {number, branch, head, approved, state}' reviews.json
{"number":7,"branch":"specials","head":"660d2d50a13d60d1affcab099ba9c2b429c6a4d7","approved":"d947dcc0e87e7049b9f120518835ba61f54730ad","state":"open"}

$ ls -A
reviews.json
work
```

What the finished contribution looks like: `main` level with the project in both the clone and the fork, `specials` two commits ahead of it in both, and a proposal naming the current head with an approval that no longer matches it.

The cycle, with no service involved: fork with `clone --bare`, clone the fork, add `upstream`, branch, commit, `push -u origin`, open the proposal; when the project moves, `fetch upstream`, `rebase upstream/main`, `push --force-with-lease`; when the proposal lands, `merge --ff-only upstream/main` and push the fork's main. Every one of those is a Git command. The service adds a button, a web page and a database row — and [[remotes-and-collaboration]] is where the refspecs under `push -u` and `fetch upstream` come from, while [[rewriting-history]] is where the rebase itself is taken apart.

```quiz
id: fork-bare-or-mirror
question: "You are making a fork of a project to work in. Which clone, and why?"
options:
  - text: "git clone --bare: a copy that records where it came from, and that will not overwrite your branches when the project moves"
    correct: true
  - "git clone --mirror, because a fork has to carry every ref the project has"
  - "git clone --mirror, because only a mirror can be pushed to"
  - "An ordinary git clone, because a fork needs a working tree to build in"
explain: "--mirror adds fetch = +refs/*:refs/*, mirror = true and tagopt = --no-tags, so a remote update overwrites its refs. That is a replica. A fork is meant to diverge."
```

```quiz
id: fork-three-dot-diff
question: "Your branch has two commits; the project has gained two since you branched. Which diff is the one a reviewer wants?"
options:
  - text: "git diff upstream/main...specials, which compares the branch against the commit the two parted at"
    correct: true
  - "git diff upstream/main..specials, which compares the two tips"
  - "git diff specials..upstream/main, which shows the project's new work"
  - "git diff upstream/main, which compares the branch against the project's tip"
explain: "With three dots the left side becomes the merge base, so the diff holds only the contribution. Two dots drags the project's two commits into it, reversed."
```

```quiz
id: fork-is-ancestor
question: "`git merge-base --is-ancestor upstream/main specials` prints nothing and exits 1. What does that mean?"
options:
  - text: "The project's tip is not an ancestor of the branch, so the branch cannot be fast-forwarded in and needs a rebase or a merge"
    correct: true
  - "The command failed, because one of the two names does not exist"
  - "The branch is not an ancestor of the project's tip, so the branch has already been merged"
  - "There is no merge base, so the two histories are unrelated"
explain: "It answers with its exit status: 0 for yes, 1 for no. 1 here means the project has commits the branch does not."
```

```quiz
id: fork-rebase-approval
question: "A proposal recorded `approved` at the commit a reviewer approved. You then rebase the branch and force-push. What is true?"
options:
  - text: "The branch now holds different commits with the same changes, so the approval names a commit that is no longer being proposed"
    correct: true
  - "The approval moves with the branch, because the changes are identical"
  - "Nothing changes, because the commits keep their hashes through a rebase"
  - "The force push is refused, because the commit is approved"
explain: "A rebase writes new commits: same patches, new parents, new hashes. An approval is of a commit, which is why services drop or flag approvals after a force push."
```

```task
id: fork-make-the-fork
title: Fork the project and wire up both remotes
goal: |
  `/srv/git/fork-make/yard.git` is the project. There is no fork yet, and no clone.

  Make the fork at `/srv/git/fork-make/yard-fork.git` — a bare copy of the project, the kind a service makes — then clone the fork into `work` inside the lab folder and add the project to it as `upstream`.
hints:
  - 'A bare clone is a fork; a mirror clone is something else, and the difference is in its config.'
  - 'Clone the fork, not the project, so that origin is the repository you can push to.'
  - 'git remote add takes a name and a URL, and a filesystem path is a URL.'
setup: |
  FORK_DIR=/home/learner/lab/hosted-project-workflows/fork-make
  FORK_SHAPE=fresh
  @include shared/fork-start.sh
checks:
  - name: The fork holds what the project holds
    run: cd /home/learner/lab/hosted-project-workflows/fork-make && git ls-remote /srv/git/fork-make/yard.git > check-project-refs.txt && git ls-remote /srv/git/fork-make/yard-fork.git | diff - check-project-refs.txt && echo same
    expect: |
      same
  - name: The clone has the fork as origin and the project as upstream
    run: cd /home/learner/lab/hosted-project-workflows/fork-make/work && git remote get-url origin && git remote get-url upstream
    expect: |
      /srv/git/fork-make/yard-fork.git
      /srv/git/fork-make/yard.git
  - name: The clone is checked out at the project's tip
    run: cd /home/learner/lab/hosted-project-workflows/fork-make/work && git rev-parse --abbrev-ref HEAD && git log --format=%s -1
    expect: |
      main
      Note the gate hour
solution: |
  cd ~/lab/hosted-project-workflows/fork-make
  git clone --bare /srv/git/fork-make/yard.git /srv/git/fork-make/yard-fork.git
  git clone /srv/git/fork-make/yard-fork.git work
  git -C work remote add upstream /srv/git/fork-make/yard.git
  git -C work remote -v
  git -C work fetch upstream
  git -C work branch -avv
```

```task
id: fork-send-the-change
title: Send a change and open the proposal
goal: |
  The fork and the clone are ready in `/home/learner/lab/hosted-project-workflows/fork-send`, with `origin` as the fork and `upstream` as the project.

  Add a file `delivery.md` holding the single line `Thursday: delivery at six` on a new branch called `delivery`, in one commit on top of `main`. Push the branch to the fork, and add a proposal to `reviews.json`: number `11`, branch `delivery`, base `main`, `head` set to the commit you pushed, and state `open`.
hints:
  - 'git push -u origin delivery creates the branch in the fork and records its upstream.'
  - 'git rev-parse delivery prints the commit the branch points at.'
  - 'jq cannot edit a file in place: write the result beside it and move it over, and jq --arg passes a shell value in.'
setup: |
  FORK_DIR=/home/learner/lab/hosted-project-workflows/fork-send
  FORK_SHAPE=forked
  @include shared/fork-start.sh
checks:
  - name: The fork has the branch, one commit on top of main, with the file in it
    run: cd /home/learner/lab/hosted-project-workflows/fork-send && test "$(git -C work rev-parse delivery)" = "$(git ls-remote /srv/git/fork-send/yard-fork.git refs/heads/delivery | cut -f1)" && echo pushed && git -C work rev-list --count main..delivery && git -C work show delivery:delivery.md
    expect: |
      pushed
      1
      Thursday: delivery at six
  - name: The proposal says what is being proposed
    run: cd /home/learner/lab/hosted-project-workflows/fork-send && jq -r '.requests[] | select(.branch == "delivery") | .number, .base, .state' reviews.json
    expect: |
      11
      main
      open
  - name: The proposal names the commit that was pushed
    run: cd /home/learner/lab/hosted-project-workflows/fork-send && test "$(jq -r '.requests[] | select(.branch == "delivery") | .head' reviews.json)" = "$(git -C work rev-parse delivery)" && echo names the tip
    expect: |
      names the tip
solution: |
  cd ~/lab/hosted-project-workflows/fork-send/work
  git switch -c delivery
  printf 'Thursday: delivery at six\n' > delivery.md
  git add delivery.md
  git commit -q -m 'Add the delivery list'
  git push -u origin delivery
  cd ..
  H=$(git -C work rev-parse delivery)
  jq --arg sha "$H" '.requests += [{number: 11, title: "A delivery list", branch: "delivery", base: "main", head: $sha, state: "open"}]' reviews.json > reviews.next
  mv reviews.next reviews.json
  jq '.requests[0]' reviews.json
```

```task
id: fork-rebase-the-topic
title: Rebase the proposal onto the moved base
goal: |
  In `/home/learner/lab/hosted-project-workflows/fork-rebase`, the proposal `specials` was opened and then the project gained two commits, so the branch can no longer be fast-forwarded in.

  Put the branch's two commits on top of the project's current tip, update the fork so it holds the rebased branch, and set the proposal's `head` to the new tip. Leave `approved` exactly as it is.
hints:
  - 'git fetch upstream first, or you will rebase onto a stale idea of the project.'
  - 'The fork holds the old commits, so the push has to be forced — with a lease, not a hammer.'
  - 'jq --arg sha "$H" with .requests[0].head = $sha writes the new tip into the record.'
setup: |
  FORK_DIR=/home/learner/lab/hosted-project-workflows/fork-rebase
  FORK_SHAPE=behind
  @include shared/fork-start.sh
checks:
  - name: The branch sits on the project's tip with both of its commits
    run: cd /home/learner/lab/hosted-project-workflows/fork-rebase/work && git fetch -q upstream && git merge-base --is-ancestor upstream/main specials && echo on top && git log --format=%s upstream/main..specials
    expect: |
      on top
      Add the Tuesday loaf
      Start the specials board
  - name: The fork holds the rebased branch, on top of the project's commits
    run: cd /home/learner/lab/hosted-project-workflows/fork-rebase && test "$(git -C work rev-parse specials)" = "$(git ls-remote /srv/git/fork-rebase/yard-fork.git refs/heads/specials | cut -f1)" && echo same && git -C /srv/git/fork-rebase/yard-fork.git log --format=%s refs/heads/specials
    expect: |
      same
      Add the Tuesday loaf
      Start the specials board
      Note the compost day
      Add the delivery list
      Note the gate hour
      Add the oven list
      Start the yard book
  - name: The proposal names the new tip, and the approval no longer matches it
    run: cd /home/learner/lab/hosted-project-workflows/fork-rebase && test "$(jq -r '.requests[0].head' reviews.json)" = "$(git -C work rev-parse specials)" && echo updated && jq -r '.requests[0] | if .head == .approved then "matching" else "stale" end' reviews.json
    expect: |
      updated
      stale
solution: |
  cd ~/lab/hosted-project-workflows/fork-rebase/work
  git fetch upstream
  git switch specials
  git rebase upstream/main
  git range-diff 'specials@{1}...specials'
  git push --force-with-lease
  cd ..
  H=$(git -C work rev-parse specials)
  jq --arg sha "$H" '.requests[0].head = $sha' reviews.json > reviews.next
  mv reviews.next reviews.json
  jq -r '.requests[0] | .head, .approved' reviews.json
```

```task
id: fork-sync-the-fork
title: Bring the fork level with the project
goal: |
  The fork in `/srv/git/fork-sync/yard-fork.git` still has the `main` it was forked with, while the project has moved two commits ahead.

  Bring the fork's `main` up to the project's `main`, without creating a merge commit, and without touching the `specials` branch the fork is carrying.
hints:
  - 'git merge --ff-only refuses anything that is not a fast-forward, which is what you want here.'
  - 'The clone in work has both remotes already; fetch the project before merging.'
  - 'Pushing main to origin is what moves the fork.'
setup: |
  FORK_DIR=/home/learner/lab/hosted-project-workflows/fork-sync
  FORK_SHAPE=behind
  @include shared/fork-start.sh
checks:
  - name: The fork's main is the project's main, and specials is where it was
    run: cd /home/learner/lab/hosted-project-workflows/fork-sync && test "$(git ls-remote /srv/git/fork-sync/yard-fork.git refs/heads/main | cut -f1)" = "$(git ls-remote /srv/git/fork-sync/yard.git refs/heads/main | cut -f1)" && echo level && git -C /srv/git/fork-sync/yard-fork.git log --format=%s -1 specials
    expect: |
      level
      Add the Tuesday loaf
  - name: It arrived as a fast-forward, with no merge commit
    run: git -C /srv/git/fork-sync/yard-fork.git log --format=%s main
    expect: |
      Note the compost day
      Add the delivery list
      Note the gate hour
      Add the oven list
      Start the yard book
solution: |
  cd ~/lab/hosted-project-workflows/fork-sync/work
  git fetch upstream
  git switch main
  git merge --ff-only upstream/main
  git push origin main
  git ls-remote /srv/git/fork-sync/yard-fork.git
```
