---
id: worktree-configuration-and-concurrency
title: "Worktree configuration and concurrency"
summary: "Configuration is shared between worktrees until you turn on an extension that lets each one keep its own. This lesson enables `extensions.worktreeConfig`, gives two working trees different identities and different sparse checkouts, finds the refs and lock files that are per-worktree, and then forces two trees onto one branch to see exactly what goes wrong."
minutes: 85
objectives:
  - "Read the refusal `git config --worktree` gives before the extension is on"
  - "Enable `extensions.worktreeConfig` and set per-worktree values"
  - "Find a value's scope and file with `git config get --show-origin --show-scope`"
  - "Narrow one worktree with sparse-checkout and leave the others whole"
  - "Tell per-worktree refs under `refs/worktree/` from the shared branches"
  - "Explain why each worktree has its own index and its own `index.lock`"
  - "Force two worktrees onto one branch and repair the damage"
  - "Read `detached` and `locked` in `git worktree list --porcelain`"
sources:
  - title: "git-worktree(1), CONFIGURATION FILE"
    url: https://git-scm.com/docs/git-worktree#_configuration_file
  - title: "git-config(1), --worktree"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt---worktree
  - title: "gitrepository-layout(5), per-worktree refs"
    url: https://git-scm.com/docs/gitrepository-layout
resources:
  - title: "git-sparse-checkout(1)"
    url: https://git-scm.com/docs/git-sparse-checkout
    kind: reference
    note: "The setting that is per-worktree once the extension is on."
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
    kind: reference
    note: "How the per-worktree refs in this lesson are written."
---

## One configuration, several working trees

The previous lesson took a worktree apart and found that very little belongs to it: HEAD, the index, a reflog. Everything else — objects, branches, hooks and **configuration** — comes from the one repository.

Shared configuration is usually what you want. Sometimes it is not: one working tree is for release work and should sign with a different address; one is narrowed to a corner of the repository and the others are not.

The lab is the same book, and it starts with a second working tree on `nightwork`.

```console runnable
$ cd ~/lab/monorepo-operations/config/book

$ git worktree add ../night nightwork
Preparing worktree (checking out 'nightwork')
HEAD is now at f6df6ce night: the bread timings

$ git worktree list
/home/learner/lab/monorepo-operations/config/book  a51ee71 [main]
/home/learner/lab/monorepo-operations/config/night f6df6ce [nightwork]
```

## The refusal

`git config` takes a scope: `--system`, `--global`, `--local`, and `--worktree`. The last one is not available until the repository says it is.

```console runnable
$ git config set --worktree user.email night@yard.example
fatal: --worktree cannot be used with multiple working trees unless the config
extension worktreeConfig is enabled. Please read "CONFIGURATION FILE"
section in "git help worktree" for details
```

Three lines, and the middle one is the instruction: a repository extension has to be enabled first. Git refuses rather than guessing, because the alternative — writing a value that only some of the working trees can see — is the kind of surprise that takes an afternoon to find.

The refusal is specific about *multiple* working trees. In a repository with only one, `git config set --worktree` quietly writes to the ordinary local configuration, because there is nothing to distinguish it from.

## Turning it on

```console runnable
$ git config set extensions.worktreeConfig true

$ git config get extensions.worktreeConfig
true

$ git config list --show-scope | grep -i worktree
local	extensions.worktreeconfig=true
```

`extensions.worktreeConfig` is an ordinary local setting, which is why it shows up in the listing with the scope `local`. Note the key came back lowercased: Git treats configuration names case-insensitively and prints them in lower case, while preserving the case you typed in the file itself.

Turning the extension on changes nothing yet. It gives each worktree the *option* of a file of its own.

## A worktree of its own

```console runnable
$ cd ../night

$ git config set --worktree user.email night@yard.example

$ git config get user.email
night@yard.example

$ git config get --show-origin --show-scope user.email
worktree	file:/home/learner/lab/monorepo-operations/config/book/.git/worktrees/night/config.worktree	night@yard.example

$ ls ../book/.git/worktrees/night
HEAD
ORIG_HEAD
commondir
config.worktree
gitdir
index
logs
refs

$ cat ../book/.git/worktrees/night/config.worktree
[user]
	email = night@yard.example
```

The value only exists in the `night` worktree, and `--show-origin --show-scope` says where it came from: scope `worktree`, in a `config.worktree` file inside that worktree's administrative directory, beside the HEAD and the index from the previous lesson.

That file did not exist a moment ago. The first `git config set --worktree` creates it.

## And the main worktree

The main worktree can have one too. It lives in the common directory rather than under `worktrees/`, because the main worktree has no administrative directory of its own.

```console runnable
$ cd ../book

$ git config get user.email
day@yard.example

$ ls .git/config.worktree
ls: cannot access '.git/config.worktree': No such file or directory

$ git config set --worktree user.email day@yard.example

$ cat .git/config.worktree
[user]
	email = day@yard.example

$ git config list --show-scope | grep user.email
local	user.email=day@yard.example
worktree	user.email=day@yard.example
```

Before the set, `book` was reading `user.email` from the repository's ordinary local configuration and had no `config.worktree` at all. After it, the listing shows both: the local value, and the worktree value that wins over it.

The order is the usual one, with the most specific last: system, global, local, worktree. A per-worktree value beats the repository's, and a repository value beats your global one.

## What gets inherited, and when

Adding a new worktree copies the configuration file of the worktree you are standing in.

```console runnable
$ git worktree add ../third release
Preparing worktree (checking out 'release')
HEAD is now at c2a8df4 bakery: light the ovens

$ cat .git/worktrees/third/config.worktree
[user]
	email = day@yard.example

$ git config set --worktree user.email gate@yard.example

$ git -C ../third config get user.email
day@yard.example

$ git config get user.email
gate@yard.example
```

`third` was created while `book` had `day@yard.example` in its `config.worktree`, so it starts with a copy of it. Changing `book` afterwards does not reach into `third`: these are separate files, copied once at creation, not a chain of references.

That is worth remembering in both directions. A worktree created before you set anything — `night`, in this lab — starts with no file at all; one created afterwards starts with whatever the parent had at that moment.

## The setting this was built for

Per-worktree configuration exists mainly for one thing: a sparse checkout that is narrow in one working tree and not in another.

```console runnable
$ cd ../third

$ git sparse-checkout set yard

$ ls
README.md
yard

$ cat ../book/.git/worktrees/third/config.worktree
[user]
	email = day@yard.example
[core]
	sparseCheckout = true
	sparseCheckoutCone = true

$ cd ../book

$ git config get core.sparseCheckout

$ ls
README.md
bakery
yard
```

`git sparse-checkout` wrote `core.sparseCheckout` and `core.sparseCheckoutCone` into `third`'s own file, under the identity it inherited. The main worktree is unaffected and does not even have the setting — `git config get` exits non-zero and prints nothing, which is Git's way of saying the name is not set anywhere.

Without the extension, `core.sparseCheckout` would be a repository-wide setting and every working tree would be narrowed at once. With it, the sparse-checkout file in `info/sparse-checkout` is per-worktree as well, so each tree gets its own cone.

## Refs that belong to one tree

Branches and tags are shared — that is the whole point of a worktree. A handful of ref namespaces are not: `refs/bisect/`, `refs/rewritten/` and `refs/worktree/`. The last one is yours to use.

```console runnable
$ cd ../night

$ git update-ref refs/worktree/pinned HEAD

$ git for-each-ref --format="%(refname) %(objectname:short)" refs/worktree
refs/worktree/pinned f6df6ce

$ git rev-parse --git-path refs/worktree/pinned
/home/learner/lab/monorepo-operations/config/book/.git/worktrees/night/refs/worktree/pinned

$ cd ../book

$ git for-each-ref --format="%(refname) %(objectname:short)" refs/worktree

$ git rev-parse --git-path refs/worktree/pinned
.git/refs/worktree/pinned

$ git update-ref refs/worktree/pinned HEAD

$ git rev-parse --short refs/worktree/pinned
a51ee71

$ git -C ../night rev-parse --short refs/worktree/pinned
f6df6ce
```

The same ref name resolves to a different commit in each working tree, and `git rev-parse --git-path` shows why: in `night` it resolves into that worktree's administrative directory, and in `book` into the common one. A bisect running in one worktree, or a rebase being replayed in another, uses the same mechanism to keep its state to itself.

## Each tree locks its own index

Because the index is per-worktree, so is the lock Git takes on it. Two working trees can stage files at the same moment without seeing each other at all.

Here is what one of those locks looks like when something has gone wrong and a stale one has been left behind.

```console runnable
$ touch .git/worktrees/night/index.lock

$ cd ../night

$ echo "The hose is coiled by the gate." >> yard/open.md

$ git add yard/open.md
fatal: Unable to create '/home/learner/lab/monorepo-operations/config/book/.git/worktrees/night/index.lock': File exists.

Another git process seems to be running in this repository, e.g.
an editor opened by 'git commit'. Please make sure all processes
are terminated then try again. If it still fails, a git process
may have crashed in this repository earlier:
remove the file manually to continue.

$ cd ../book

$ echo "The yard book, kept by the day baker." > README.md

$ git add README.md

$ git restore --staged README.md

$ git restore README.md

$ rm .git/worktrees/night/index.lock

$ git -C ../night restore yard/open.md
```

The lock Git failed to take is inside `worktrees/night`, and the message names the exact file to delete when you are certain nothing is running. Meanwhile the main worktree staged a file without noticing anything, because its lock is elsewhere.

What is *not* per-worktree is the lock on a ref. Committing takes a lock on the branch in the shared repository, which is why two worktrees committing to the same branch at the same instant are serialised rather than interleaved — and why the next section is a bad idea.

## Two trees, one branch

Git refuses to check a branch out twice, but it offers an override: `--force` on `git worktree add`, and `--ignore-other-worktrees` on `git switch`. Both exist for the rare case where you know what you are doing. Here is the ordinary case.

```console runnable
$ git worktree add --force ../second nightwork
Preparing worktree (checking out 'nightwork')
HEAD is now at f6df6ce night: the bread timings

$ git worktree list
/home/learner/lab/monorepo-operations/config/book   a51ee71 [main]
/home/learner/lab/monorepo-operations/config/night  f6df6ce [nightwork]
/home/learner/lab/monorepo-operations/config/second f6df6ce [nightwork]
/home/learner/lab/monorepo-operations/config/third  c2a8df4 [release]

$ cd ../second

$ echo "The second shift starts at three." >> bakery/night.md

$ git commit -q -a -m "night: the second shift"

$ git log --oneline -1
10585da night: the second shift
```

Two working trees on `nightwork`, and a commit made in one of them. Now look at the other one, which has not been touched since.

```console runnable
$ cd ../night

$ git log --oneline -1
10585da night: the second shift

$ git status --short --branch
## nightwork
M  bakery/night.md

$ git diff --stat HEAD
 bakery/night.md | 1 -
 1 file changed, 1 deletion(-)
```

Nothing failed, and that is the problem. The branch moved under `night`, so its HEAD is the new commit while its index still holds the old content — and `git status` describes the difference in the only way it can, as a staged modification. Committing from here would produce a commit that undoes the second shift, with no conflict and no warning.

## Putting it back

The content is safe: it is in the commit `second` made. The repair is to bring `night` back in line with the branch.

```console runnable
$ git reset --hard
HEAD is now at 10585da night: the second shift

$ git status --short --branch
## nightwork

$ cd ../book

$ git worktree remove ../second

$ git worktree list
/home/learner/lab/monorepo-operations/config/book  a51ee71 [main]
/home/learner/lab/monorepo-operations/config/night 10585da [nightwork]
/home/learner/lab/monorepo-operations/config/third c2a8df4 [release]
```

`git reset --hard` with no arguments resets to HEAD, which is already the new commit, so the index and working tree are rewritten from it and nothing is lost. Then the duplicate working tree goes away, and the branch is back to one tree.

Use `--force` and `--ignore-other-worktrees` when you want the files of a branch in two places and intend to commit from neither, or from exactly one. Otherwise take the detached worktree instead: `git worktree add --detach` gives the same files with no claim on the branch.

## Reading the listing properly

Scripts should read `--porcelain`, which has a line per fact and will grow new ones without moving the old.

```console runnable
$ git worktree add --detach ../old HEAD~2
Preparing worktree (detached HEAD c2a8df4)
HEAD is now at c2a8df4 bakery: light the ovens

$ git worktree lock --reason "the usb disk" ../old

$ git worktree list --porcelain
worktree /home/learner/lab/monorepo-operations/config/book
HEAD a51ee710aeecdc18d0c8919e8b3ec9d3344823ee
branch refs/heads/main

worktree /home/learner/lab/monorepo-operations/config/night
HEAD 10585da090f6a353ddfa62d74dd1b9e1e3ab0f80
branch refs/heads/nightwork

worktree /home/learner/lab/monorepo-operations/config/old
HEAD c2a8df42f9f021c1ae7a33128ea86429577b3bba
detached
locked the usb disk

worktree /home/learner/lab/monorepo-operations/config/third
HEAD c2a8df42f9f021c1ae7a33128ea86429577b3bba
branch refs/heads/release


$ git worktree unlock ../old
```

Four stanzas: a path and a HEAD for each, then `branch` for the three on a branch and `detached` for the one that is not, and a `locked` line carrying the reason from the previous lesson. A stanza can also carry `bare` for a bare main worktree and `prunable` with its reason. With `-z` the records are separated by NUL bytes instead of blank lines, for the scripts that need it.

## Where that leaves the book

```console runnable
$ git worktree list
/home/learner/lab/monorepo-operations/config/book  a51ee71 [main]
/home/learner/lab/monorepo-operations/config/night 10585da [nightwork]
/home/learner/lab/monorepo-operations/config/old   c2a8df4 (detached HEAD)
/home/learner/lab/monorepo-operations/config/third c2a8df4 [release]

$ git config list --show-scope | grep user.email
local	user.email=day@yard.example
worktree	user.email=gate@yard.example

$ git -C ../night config list --show-scope | grep user.email
local	user.email=day@yard.example
worktree	user.email=night@yard.example
```

Four working trees, three configurations, one repository. The two listings at the end are the whole lesson in six lines: the same local value underneath, a different worktree value on top of it in each tree.

Per-worktree configuration is a small extension with one real job — letting sparse checkouts differ — and a few pleasant side uses. The hazard is not the configuration, it is the branch: shared refs mean a branch has one tip, and a working tree that is not looking at it will not be told. For the sparse checkouts themselves see [[sparse-and-partial]], and for what else lives under `refs/` see [[refs-and-storage]].

## Practice

```task
id: worktree-config-two-identities
title: Give one working tree its own address
goal: |
  Work in `~/lab/monorepo-operations/cfg-set`, which holds `book` and a second working tree, `night`, on the `nightwork` branch. Both use `day@yard.example`.

  Turn per-worktree configuration on, and give `night` — and only `night` — the address `night@yard.example`.
hints:
  - 'The extension is an ordinary local setting: `git config set extensions.worktreeConfig true`.'
  - '`git config set --worktree <name> <value>` writes the per-worktree value, and it has to be run in the worktree it is for.'
  - '`git config get --show-scope user.email` tells you which file answered.'
checks:
  - name: The extension is on
    run: "cd /home/learner/lab/monorepo-operations/cfg-set/book && git config get extensions.worktreeConfig"
    expect: "true"
  - name: The night worktree has its own address
    run: "cd /home/learner/lab/monorepo-operations/cfg-set/night && git config get user.email"
    expect: "night@yard.example"
  - name: And it comes from the worktree scope
    run: "cd /home/learner/lab/monorepo-operations/cfg-set/night && git config get --show-scope user.email | cut -f1"
    expect: "worktree"
  - name: The book is still the day baker
    run: "cd /home/learner/lab/monorepo-operations/cfg-set/night && test -f ../book/.git/worktrees/night/config.worktree && git -C ../book config get user.email"
    expect: "day@yard.example"
setup: |
  WT_DIR=/home/learner/lab/monorepo-operations/cfg-set
  @include shared/wt-start.sh
  cd /home/learner/lab/monorepo-operations/cfg-set/book
  git worktree add -q ../night nightwork
solution: |
  cd ~/lab/monorepo-operations/cfg-set/book
  git config set extensions.worktreeConfig true
  cd ../night
  git config set --worktree user.email night@yard.example
  git config get --show-origin --show-scope user.email
```

```task
id: worktree-config-narrow-one-tree
title: Narrow one working tree only
goal: |
  Work in `~/lab/monorepo-operations/cfg-sparse`, which holds `book` and a second working tree, `night`. Per-worktree configuration is already enabled.

  Narrow `night` to the `yard` directory, and leave `book` with every file on disk and no sparse setting of its own.
hints:
  - '`git sparse-checkout set yard`, run in the worktree you want narrowed.'
  - 'With the extension on, the setting is written to that worktree file rather than the repository one.'
  - 'Check `book` afterwards with `git config get --default none core.sparseCheckout`.'
checks:
  - name: The night tree is down to the yard
    run: "ls /home/learner/lab/monorepo-operations/cfg-sparse/night"
    expect: |
      README.md
      yard
  - name: Its settings went into its own file
    run: "cd /home/learner/lab/monorepo-operations/cfg-sparse/book && grep -c -i sparsecheckout .git/worktrees/night/config.worktree"
    expect: "2"
  - name: The book still has everything
    run: "test -f /home/learner/lab/monorepo-operations/cfg-sparse/book/.git/worktrees/night/config.worktree && ls /home/learner/lab/monorepo-operations/cfg-sparse/book"
    expect: |
      README.md
      bakery
      yard
  - name: And the book has no sparse setting at all
    run: "cd /home/learner/lab/monorepo-operations/cfg-sparse/book && test -f .git/worktrees/night/config.worktree && git config get --default none core.sparseCheckout"
    expect: "none"
setup: |
  WT_DIR=/home/learner/lab/monorepo-operations/cfg-sparse
  @include shared/wt-start.sh
  cd /home/learner/lab/monorepo-operations/cfg-sparse/book
  git config set extensions.worktreeConfig true
  git worktree add -q ../night nightwork
solution: |
  cd ~/lab/monorepo-operations/cfg-sparse/night
  git sparse-checkout set yard
  ls
  cat ../book/.git/worktrees/night/config.worktree
```

```task
id: worktree-config-pin-a-commit
title: Pin a commit in each tree
goal: |
  Work in `~/lab/monorepo-operations/cfg-refs`, which holds `book` on `main` and a second working tree, `night`, on `nightwork`.

  In each of them, pin the commit that tree has checked out as `refs/worktree/pinned`. Because that namespace is per-worktree, the two pins should hold different commits and neither should see the other.
hints:
  - '`git update-ref <refname> <commit>` writes a ref; `HEAD` is a perfectly good commit to give it.'
  - 'Run it once in each working tree — the same command, the same name.'
  - '`git for-each-ref refs/worktree` lists what the tree you are standing in can see.'
checks:
  - name: The night tree pinned its own commit
    run: "cd /home/learner/lab/monorepo-operations/cfg-refs/night && test \"$(git rev-parse refs/worktree/pinned)\" = \"$(git rev-parse HEAD)\" && echo 'pinned here'"
    expect: "pinned here"
  - name: The book pinned its own
    run: "cd /home/learner/lab/monorepo-operations/cfg-refs/book && test \"$(git rev-parse refs/worktree/pinned)\" = \"$(git rev-parse HEAD)\" && echo 'pinned here'"
    expect: "pinned here"
  - name: The two names hold different commits
    run: "cd /home/learner/lab/monorepo-operations/cfg-refs/book && test \"$(git rev-parse refs/worktree/pinned)\" != \"$(git -C ../night rev-parse refs/worktree/pinned)\" && echo 'one name, two refs'"
    expect: "one name, two refs"
  - name: And each tree sees exactly one of them
    run: "cd /home/learner/lab/monorepo-operations/cfg-refs/book && git for-each-ref --format='%(refname)' refs/worktree | wc -l"
    expect: "1"
setup: |
  WT_DIR=/home/learner/lab/monorepo-operations/cfg-refs
  @include shared/wt-start.sh
  cd /home/learner/lab/monorepo-operations/cfg-refs/book
  git worktree add -q ../night nightwork
solution: |
  cd ~/lab/monorepo-operations/cfg-refs/night
  git update-ref refs/worktree/pinned HEAD
  cd ../book
  git update-ref refs/worktree/pinned HEAD
  git rev-parse --short refs/worktree/pinned
  git -C ../night rev-parse --short refs/worktree/pinned
```

```task
id: worktree-config-one-branch-twice
title: Repair two trees on one branch
goal: |
  Work in `~/lab/monorepo-operations/cfg-force`. Somebody added a second working tree with `--force`, so `night` and `second` both have `nightwork` checked out, and then committed in `second`. `git status` in `night` now reports a staged change that would undo that commit.

  Bring `night` back in line with the branch without losing the commit, and then leave one working tree on `nightwork` by removing `second`.
hints:
  - 'Nothing in `night` is worth keeping: the content it is holding is the version before the commit.'
  - '`git reset --hard` with no arguments resets the index and the working tree to HEAD.'
  - '`git worktree remove` takes the path of the tree to get rid of.'
checks:
  - name: The night tree is clean
    run: "cd /home/learner/lab/monorepo-operations/cfg-force/night && git status --porcelain | wc -l"
    expect: "0"
  - name: And the commit is still on the branch
    run: "cd /home/learner/lab/monorepo-operations/cfg-force/night && test -z \"$(git status --porcelain)\" && git rev-list --count nightwork"
    expect: "5"
  - name: One working tree on nightwork
    run: "cd /home/learner/lab/monorepo-operations/cfg-force/book && git worktree list | grep -c nightwork"
    expect: "1"
  - name: The duplicate is gone, bookkeeping and all
    run: "cd /home/learner/lab/monorepo-operations/cfg-force/book && test ! -e ../second && git worktree list | wc -l"
    expect: "2"
setup: |
  WT_DIR=/home/learner/lab/monorepo-operations/cfg-force
  @include shared/wt-start.sh
  cd /home/learner/lab/monorepo-operations/cfg-force/book
  git worktree add -q ../night nightwork
  git worktree add -q --force ../second nightwork
  cd /home/learner/lab/monorepo-operations/cfg-force/second
  echo "The second shift starts at three." >> bakery/night.md
  git commit -q -a -m "night: the second shift"
solution: |
  cd ~/lab/monorepo-operations/cfg-force/night
  git reset --hard
  cd ../book
  git worktree remove ../second
  git worktree list
```

## Check yourself

```quiz
id: worktree-config-why-refused
question: "`git config set --worktree user.email a@b.example` fails in a repository with two working trees, but the same command succeeds in a repository with one. Why?"
options:
  - id: a
    text: "With one working tree there is nothing to distinguish, so Git writes the value to the local configuration"
    correct: true
  - id: b
    text: "The second working tree holds a lock on the configuration file"
  - id: c
    text: "`--worktree` only works in the main working tree"
  - id: d
    text: "The repository with one tree had the extension enabled by `git init`"
explanation: |
  `--worktree` needs `extensions.worktreeConfig` before it can write a file that only one of several working trees will read; without it, Git refuses rather than create a value some trees would silently miss. A repository with a single working tree has no such ambiguity, so the write lands in the ordinary local configuration and nothing is created under `worktrees/`.
```

```quiz
id: worktree-config-inheritance
question: "`book` has `user.email` set in its `config.worktree`. You add a worktree, then change the value in `book`. What does the new worktree report?"
options:
  - id: a
    text: "The value `book` had at the moment it was created"
    correct: true
  - id: b
    text: "The new value, because it reads `book`'s file"
  - id: c
    text: "The repository's local value, because new worktrees start empty"
  - id: d
    text: "Nothing; `user.email` is unset until you set it"
explanation: |
  `git worktree add` copies the current worktree's `config.worktree` into the new one. From then on they are two files: changing one does not change the other. A worktree added before any per-worktree value existed starts with no file at all and falls back to the repository's local configuration.
```

```quiz
id: worktree-config-per-worktree-refs
question: "Two worktrees each run `git update-ref refs/worktree/pinned HEAD` with different commits checked out. What happens?"
options:
  - id: a
    text: "Each tree keeps its own ref under its administrative directory, and neither sees the other's"
    correct: true
  - id: b
    text: "The second write overwrites the first, as with any shared ref"
  - id: c
    text: "The second write is refused because the name is taken"
  - id: d
    text: "Both writes go to the shared refs and the ref ends up ambiguous"
explanation: |
  `refs/worktree/` is one of the per-worktree namespaces, along with `refs/bisect/` and `refs/rewritten/`. `git rev-parse --git-path` shows the difference: in a linked worktree the path resolves inside `worktrees/<name>/`, in the main one into the common directory. That is how a bisect in one working tree stays out of the way of a rebase in another.
```

```quiz
id: worktree-config-shared-branch
question: "Two working trees have `nightwork` checked out. You commit in one. What does `git status` say in the other?"
options:
  - id: a
    text: "A staged modification, because HEAD moved while that tree's index did not"
    correct: true
  - id: b
    text: "Nothing is different; the working tree is clean"
  - id: c
    text: "An error saying the branch is checked out elsewhere"
  - id: d
    text: "The tree is behind the branch and needs a pull"
explanation: |
  HEAD in that tree is the branch, and the branch moved, so HEAD now names a commit whose content the index has never seen. Git describes the difference the only way it can — as changes staged for commit — and committing from there would produce a commit that undoes the other tree's work. `git reset --hard` brings the index and files back in line with the branch, and nothing is lost because the content is already committed.
```
