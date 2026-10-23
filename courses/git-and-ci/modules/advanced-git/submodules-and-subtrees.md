---
id: submodules-and-subtrees
title: Submodules and subtrees
summary: "Two ways to put somebody else's repository inside yours. A submodule records a pointer: one line in the index saying which commit of which repository belongs at this path, with the files kept in a repository of their own. A subtree merges the dependency's history into yours and writes its files into your tree as ordinary files. This lesson does both with a local dependency, follows each one through an update, a clone and a change sent back, and then says which to reach for."
minutes: 60
objectives:
  - "Add a local repository as a submodule with git submodule add and a command-scoped protocol.file.allow"
  - "Read a gitlink in git ls-files -s and the prefix characters of git submodule status"
  - "Move a submodule forward with git submodule update --remote and record the new pointer as a commit"
  - "Fill in the submodules of a fresh clone with git submodule update --init, or clone with --recurse-submodules"
  - "Graft a dependency into your own tree with git subtree add --prefix, and move it forward with git subtree pull"
  - "Send a change back upstream with git subtree split and git subtree push"
  - "Take a submodule out with git submodule deinit and git rm, and say what is left behind"
sources:
  - title: "git-submodule"
    url: https://git-scm.com/docs/git-submodule
  - title: "gitsubmodules"
    url: https://git-scm.com/docs/gitsubmodules
  - title: "git-subtree"
    url: https://git-scm.com/docs/git-subtree
resources:
  - title: "git-config, protocol.*.allow"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-protocolallow
    kind: reference
    note: "Which transports Git will use for which kind of operation, and why the file transport is restricted for submodules."
---

## A dependency you do not own

Sooner or later a project needs something that is maintained somewhere else: a shared set of templates, a library, a pile of configuration that two projects both use. Copying the files in works until the other side changes them and nobody can say which version you copied.

Git has two answers, and they are genuinely different. A **submodule** records a pointer — one entry in your index saying "the repository at this URL, at this commit, belongs in this folder" — and keeps the files in a repository of their own. A **subtree** merges the other repository's history into yours and writes its files into your tree as ordinary files.

This lesson sets up two dependencies and the project that will use them, then does one each way.

```console runnable
$ mkdir -p ~/lab/advanced-git/vendor/deps

$ cd ~/lab/advanced-git/vendor

$ git init -q -b main labels-src

$ cd labels-src

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Sourdough: bake at six, sell by two.\n' > labels.md

$ git add labels.md

$ GIT_AUTHOR_DATE='2026-09-18T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T07:00:00+00:00' git commit -q -m 'Write the sourdough label'

$ printf 'Rye: bake at seven, sell by three.\n' >> labels.md

$ GIT_AUTHOR_DATE='2026-09-19T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T07:00:00+00:00' git commit -q -a -m 'Add the rye label'

$ cd ..

$ git clone -q --bare labels-src deps/labels.git

$ git init -q -b main recipes-src

$ cd recipes-src

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Sourdough: 1000g flour, 700g water, 20g salt.\n' > recipes.md

$ git add recipes.md

$ GIT_AUTHOR_DATE='2026-09-18T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T08:00:00+00:00' git commit -q -m 'Write the sourdough recipe'

$ cd ..

$ git clone -q --bare recipes-src deps/recipes.git

$ git init -q -b main yard

$ cd yard

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git log --oneline
f49d96f Start the yard book

$ git -C ../deps/labels.git log --oneline
38a119c Add the rye label
07fba76 Write the sourdough label

$ git -C ../deps/recipes.git log --oneline
5e87886 Write the sourdough recipe
```

Three repositories and two copies of them. `labels-src` and `recipes-src` are where the two dependencies are written; `deps/labels.git` and `deps/recipes.git` are bare clones standing in for the shared copies everybody else fetches from, which in real life would be on a server; `yard` is our own project, one commit old.

## Adding a submodule

```console runnable
$ git submodule add ../deps/labels.git vendor/labels
Cloning into '/home/learner/lab/advanced-git/vendor/yard/vendor/labels'...
fatal: transport 'file' not allowed
fatal: clone of '/home/learner/lab/advanced-git/vendor/deps/labels.git' into submodule path '/home/learner/lab/advanced-git/vendor/yard/vendor/labels' failed

$ git -c protocol.file.allow=always submodule add ../deps/labels.git vendor/labels
Cloning into '/home/learner/lab/advanced-git/vendor/yard/vendor/labels'...
done.

$ git status --short
A  .gitmodules
A  vendor/labels

$ cat .gitmodules
[submodule "vendor/labels"]
	path = vendor/labels
	url = ../deps/labels.git

$ git ls-files -s
100644 b6e42305d065ea0e2e8e147bf4a0b2ef2f346646 0	.gitmodules
160000 38a119c02f3ae9d6f97bba4df10a472e6dca443f 0	vendor/labels
100644 a73183460a2c58182234890e77c181ef946c474f 0	yard.md

$ git submodule status
 38a119c02f3ae9d6f97bba4df10a472e6dca443f vendor/labels (heads/main)

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Bring in the label templates'

$ git show --stat --oneline HEAD
8b4d7df Bring in the label templates
 .gitmodules   | 3 +++
 vendor/labels | 1 +
 2 files changed, 4 insertions(+)

$ git status --short
```

The first attempt fails with status 128, and the reason is worth understanding rather than working around.

Since Git 2.38 the `file` transport is not used for submodule work by default. `protocol.file.allow` defaults to `user`, which means "fine for a command the user typed, not for something a repository asked for" — and a submodule URL is something a repository asked for, because it comes out of a `.gitmodules` file that arrived with somebody else's clone. The restriction exists so that cloning a repository cannot, by itself, make Git start reading repositories elsewhere on your machine. Ordinary remotes over `https` or `ssh` are unaffected; only local paths need the opt-in.

The second attempt grants it with `-c protocol.file.allow=always`, which applies to that one command and nothing else. That is the right shape for this: turn it on for the command you are typing, in a directory you trust, rather than setting it in your configuration where it would apply to every clone you ever make.

With the clone done, three things have appeared.

`.gitmodules` is a tracked file in the top of the working tree, in Git's configuration format. `submodule.vendor/labels.path` is where the submodule goes and `submodule.vendor/labels.url` is where it comes from. Because this URL is relative, it is resolved against the superproject's own remote — so a clone of `yard` from anywhere looks for the dependency in the same place relative to itself, which is why relative URLs are worth preferring.

The index entry is the interesting one. `git ls-files -s` shows `160000` where a file would show `100644`. That mode is a **gitlink**: not a blob, not a tree, but a commit hash recorded inside a tree. The superproject stores the dependency's commit hash and nothing else — none of the dependency's objects are in the superproject's object store.

`git submodule status` prints one line per submodule: a prefix character, the recorded commit, the path, and what that commit is called inside the submodule. The prefix is a space when the checked-out commit is the one recorded, `+` when it is something else, `-` when the submodule is not checked out at all, and `U` when it has unmerged conflicts. All of those turn up below.

Committing writes both halves: the new `.gitmodules` and the gitlink. Note what `--stat` says about `vendor/labels` — one line changed, because as far as the superproject's history is concerned, a submodule *is* one line.

## What a submodule looks like from inside

```console runnable
$ cat vendor/labels/.git
gitdir: ../../.git/modules/vendor/labels

$ ls .git/modules/vendor
labels

$ ls .git/modules/vendor/labels
HEAD
config
description
hooks
index
info
logs
objects
packed-refs
refs

$ git -C vendor/labels log --oneline
38a119c Add the rye label
07fba76 Write the sourdough label

$ git -C vendor/labels status -sb
## main...origin/main

$ git -C vendor/labels remote -v
origin	/home/learner/lab/advanced-git/vendor/deps/labels.git (fetch)
origin	/home/learner/lab/advanced-git/vendor/deps/labels.git (push)
```

The same `.git`-as-a-file trick as a linked worktree: the folder holds a pointer, and the real repository lives at `.git/modules/vendor/labels` inside the superproject. It is a complete repository directory — HEAD, config, objects, refs — so the dependency's objects are stored under the superproject's `.git` without being part of the superproject's own object store.

Inside it, Git behaves normally: the log is the dependency's log, and `origin` is the resolved absolute path of the place it was cloned from. You can commit there, branch there, and push from there, which is exactly how a submodule is worked on when you maintain both sides.

## Moving the pointer

The dependency now moves on. Nothing about that reaches us by itself — that is the point of a pointer.

```console runnable
$ printf 'Pasty: bake at eight, sell by four.\n' >> ../labels-src/labels.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git -C ../labels-src commit -q -a -m 'Add the pasty label'

$ git -C ../labels-src push -q ../deps/labels.git main

$ git -C ../deps/labels.git log --oneline
195263d Add the pasty label
38a119c Add the rye label
07fba76 Write the sourdough label

$ git submodule status
 38a119c02f3ae9d6f97bba4df10a472e6dca443f vendor/labels (heads/main)

$ git status --short

$ git -c protocol.file.allow=always submodule update --remote
From /home/learner/lab/advanced-git/vendor/deps/labels
   38a119c..195263d  main       -> origin/main
Submodule path 'vendor/labels': checked out '195263d4ba9fe784d96cfedff50aaff327d10e3a'

$ git submodule status
+195263d4ba9fe784d96cfedff50aaff327d10e3a vendor/labels (remotes/origin/HEAD)

$ git status --short
 M vendor/labels

$ git diff
diff --git a/vendor/labels b/vendor/labels
index 38a119c..195263d 160000
--- a/vendor/labels
+++ b/vendor/labels
@@ -1 +1 @@
-Subproject commit 38a119c02f3ae9d6f97bba4df10a472e6dca443f
+Subproject commit 195263d4ba9fe784d96cfedff50aaff327d10e3a

$ git diff --submodule=log
Submodule vendor/labels 38a119c..195263d:
  > Add the pasty label

$ git diff --submodule=diff
Submodule vendor/labels 38a119c..195263d:
diff --git a/vendor/labels/labels.md b/vendor/labels/labels.md
index 8c214df..34cd0b3 100644
--- a/vendor/labels/labels.md
+++ b/vendor/labels/labels.md
@@ -1,2 +1,3 @@
 Sourdough: bake at six, sell by two.
 Rye: bake at seven, sell by three.
+Pasty: bake at eight, sell by four.

$ git add vendor/labels

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Take the pasty label'

$ git log --oneline
17e1dcd Take the pasty label
8b4d7df Bring in the label templates
f49d96f Start the yard book
```

After the upstream commit, `git submodule status` still shows the old hash and the superproject is clean. We are pinned, and a pin that drifts on its own would not be a pin.

`git submodule update --remote` is the command that moves us: it fetches the submodule's remote and checks out the tip of its branch — the branch in `submodule.<name>.branch` if one is set, and the remote's default branch otherwise. Compare it with plain `git submodule update`, which does the opposite job: it checks out *the commit the superproject recorded*, which is what you run after pulling somebody else's change to the pointer.

Now `git submodule status` shows `+`, because the checked-out commit is no longer the recorded one, and `git status` shows `vendor/labels` as modified. The diff is the gitlink changing: one line out, one line in, each naming a commit. `--submodule=log` turns that into the list of commits that arrived, and `--submodule=diff` into the actual changes inside the dependency. Setting `diff.submodule` picks one of those as your default, which is worth doing — the raw form tells you almost nothing.

Staging and committing records the new pointer. That commit is the audit trail: it says who took the dependency's new version, and when.

## Cloning a project that has one

```console runnable
$ cd ..

$ git clone -q yard yard-copy

$ cd yard-copy

$ cat .gitmodules
[submodule "vendor/labels"]
	path = vendor/labels
	url = ../deps/labels.git

$ git submodule status
-195263d4ba9fe784d96cfedff50aaff327d10e3a vendor/labels

$ ls vendor/labels | wc -l
0

$ git -c protocol.file.allow=always submodule update --init
Submodule 'vendor/labels' (/home/learner/lab/advanced-git/vendor/deps/labels.git) registered for path 'vendor/labels'
Cloning into '/home/learner/lab/advanced-git/vendor/yard-copy/vendor/labels'...
done.
Submodule path 'vendor/labels': checked out '195263d4ba9fe784d96cfedff50aaff327d10e3a'

$ git submodule status
 195263d4ba9fe784d96cfedff50aaff327d10e3a vendor/labels (heads/main)

$ cat vendor/labels/labels.md
Sourdough: bake at six, sell by two.
Rye: bake at seven, sell by three.
Pasty: bake at eight, sell by four.

$ git config get submodule.vendor/labels.url
/home/learner/lab/advanced-git/vendor/deps/labels.git

$ cd ..

$ git -c protocol.file.allow=always clone -q --recurse-submodules yard yard-full

$ cat yard-full/vendor/labels/labels.md
Sourdough: bake at six, sell by two.
Rye: bake at seven, sell by three.
Pasty: bake at eight, sell by four.

$ cd yard

$ git submodule foreach 'git log --oneline -1'
Entering 'vendor/labels'
195263d Add the pasty label
```

A plain clone brings the gitlink and `.gitmodules`, but `vendor/labels` is an empty folder: nothing fetched the dependency. `git submodule status` marks that with `-`.

`git submodule update --init` does the two steps the message describes: *register* copies the URL from `.gitmodules` into `.git/config`, and *update* clones it and checks out the recorded commit. Add `--recursive` when the dependency has submodules of its own. `git clone --recurse-submodules` does the whole thing at clone time.

That extra step is the real cost of submodules: everybody who clones your project has to know about it, and everybody needs access to the dependency's URL. `git config set --local submodule.recurse true` makes most commands recurse by default and takes some of the sting out of it.

`git submodule foreach` runs a command in each submodule, which is how you ask a question of all of them at once.

## The other way: a subtree

Same problem, other answer. The recipe book goes in as a subtree.

```console runnable
$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git subtree add --prefix vendor/recipes ../deps/recipes.git main
git fetch ../deps/recipes.git main
From ../deps/recipes
 * branch            main       -> FETCH_HEAD
Added dir 'vendor/recipes'

$ git log --oneline --graph
*   e97ad06 Add 'vendor/recipes/' from commit '5e8788682afe83ae2dc0b0232f23576dbd8a2c0b'
|\  
| * 5e87886 Write the sourdough recipe
* 17e1dcd Take the pasty label
* 8b4d7df Bring in the label templates
* f49d96f Start the yard book

$ git ls-files -s
100644 b6e42305d065ea0e2e8e147bf4a0b2ef2f346646 0	.gitmodules
160000 195263d4ba9fe784d96cfedff50aaff327d10e3a 0	vendor/labels
100644 0c92f5600d1927fab59bf8cc978c51990fa7b649 0	vendor/recipes/recipes.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	yard.md

$ cat vendor/recipes/recipes.md
Sourdough: 1000g flour, 700g water, 20g salt.

$ git status --short

$ git log --oneline -1 --format=%s
Add 'vendor/recipes/' from commit '5e8788682afe83ae2dc0b0232f23576dbd8a2c0b'
```

No allowance was needed this time: `git subtree` fetches with an ordinary `git fetch` that you typed, which the default `protocol.file.allow=user` permits.

What it did: fetched the dependency, then made a merge commit joining its history to ours, with its files written under `vendor/recipes`. The log shows that merge with its second parent being the dependency's own commit, and the subject records exactly which commit came in.

The files are the difference. `git ls-files -s` shows `100644` for `vendor/recipes/recipes.md` — an ordinary blob in our tree, next to the `160000` gitlink of the submodule. Anyone who clones this project gets the recipes with no extra command, because there is nothing extra to get.

## Pulling the subtree forward

```console runnable
$ printf 'Rye: 800g rye flour, 200g wheat, 750g water, 20g salt.\n' >> ../recipes-src/recipes.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git -C ../recipes-src commit -q -a -m 'Add the rye recipe'

$ git -C ../recipes-src push -q ../deps/recipes.git main

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git subtree pull -m 'Take the rye recipe from the recipe book' --prefix vendor/recipes ../deps/recipes.git main
From ../deps/recipes
 * branch            main       -> FETCH_HEAD
Merge made by the 'ort' strategy.
 vendor/recipes/recipes.md | 1 +
 1 file changed, 1 insertion(+)

$ cat vendor/recipes/recipes.md
Sourdough: 1000g flour, 700g water, 20g salt.
Rye: 800g rye flour, 200g wheat, 750g water, 20g salt.

$ git log --oneline --graph
*   292ecb0 Take the rye recipe from the recipe book
|\  
| * c6a39d5 Add the rye recipe
* | e97ad06 Add 'vendor/recipes/' from commit '5e8788682afe83ae2dc0b0232f23576dbd8a2c0b'
|\| 
| * 5e87886 Write the sourdough recipe
* 17e1dcd Take the pasty label
* 8b4d7df Bring in the label templates
* f49d96f Start the yard book
```

`git subtree pull` fetches the dependency again and merges the new commits into the same prefix. `-m` names the merge commit; without it Git opens an editor as any merge would. The graph shows what happened: our line and the dependency's line, joined a second time.

This is also where subtrees get their reputation. The merges are real merges, so a conflicting local change to vendored files conflicts here, and the dependency's commits are interleaved with yours in `git log` forever.

## Sending work back

```console runnable
$ printf 'Pasty: short pastry, swede, beef.\n' >> vendor/recipes/recipes.md

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -a -m 'Add our pasty recipe'

$ git log --oneline -- vendor/recipes
72669c5 Add our pasty recipe
292ecb0 Take the rye recipe from the recipe book
e97ad06 Add 'vendor/recipes/' from commit '5e8788682afe83ae2dc0b0232f23576dbd8a2c0b'

$ git subtree split -q --prefix vendor/recipes -b recipes-out
4823ee2018ff1c563c9ddfc6b67d2fce84b9d920

$ git log --oneline recipes-out
4823ee2 Add our pasty recipe
c6a39d5 Add the rye recipe
5e87886 Write the sourdough recipe

$ git subtree push -q --prefix vendor/recipes ../deps/recipes.git main
git push using:  ../deps/recipes.git main
To ../deps/recipes.git
   c6a39d5..4823ee2  4823ee2018ff1c563c9ddfc6b67d2fce84b9d920 -> main

$ git -C ../deps/recipes.git log --oneline
4823ee2 Add our pasty recipe
c6a39d5 Add the rye recipe
5e87886 Write the sourdough recipe

$ git branch -D recipes-out
Deleted branch recipes-out (was 4823ee2).
```

We changed a vendored file — which with a subtree is just a commit, no different from any other.

`git subtree split --prefix vendor/recipes -b recipes-out` rebuilds the history of that prefix as a branch whose commits contain only the prefix's contents, with the paths stripped back. The dependency's own commits come through unchanged, because they already had that shape; our commit is rewritten into one that touches `recipes.md` at the top level, which is why it has a new hash. That branch is in the shape the dependency expects, so it can be pushed to it.

`git subtree push` does the split and the push in one, printing the rebuilt commit it sent. After it, the dependency's bare repository has our commit at the top of `main`.

The submodule equivalent is easier to describe and harder to forget: `cd` into the submodule, commit, and push, because it is a repository.

## Taking a submodule out

Removing one is three steps, and people usually find out the hard way that it is not one.

```console runnable
$ git submodule deinit vendor/labels
Cleared directory 'vendor/labels'
Submodule 'vendor/labels' (../deps/labels.git) unregistered for path 'vendor/labels'

$ git submodule status
-195263d4ba9fe784d96cfedff50aaff327d10e3a vendor/labels

$ ls vendor/labels | wc -l
0

$ git rm -q vendor/labels

$ git status --short
M  .gitmodules
D  vendor/labels

$ wc -c < .gitmodules
0

$ git rm -f .gitmodules
rm '.gitmodules'

$ GIT_AUTHOR_DATE='2026-09-28T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-28T07:00:00+00:00' git commit -q -m 'Drop the label templates'

$ ls vendor
recipes

$ ls .git/modules/vendor
labels

$ rm -rf .git/modules/vendor

$ ls .git/modules | wc -l
0
```

`git submodule deinit` clears the working-tree copy and removes the submodule's section from `.git/config`, so Git stops treating it as checked out — `git submodule status` goes back to `-`.

`git rm` removes the gitlink from the index and the section from `.gitmodules`. Here that was the only section, so the file is left at zero bytes and may as well go too; `-f` is needed because the file already has a staged change.

What is *not* removed is `.git/modules/vendor/labels`. Git keeps the submodule's repository so that re-adding it does not have to clone again — and because throwing away a repository that might hold unpushed commits is not something it will do behind your back. Deleting it by hand is the last step, once you are sure.

```console runnable
$ git log --oneline --graph
* 1e86923 Drop the label templates
* 72669c5 Add our pasty recipe
*   292ecb0 Take the rye recipe from the recipe book
|\  
| * c6a39d5 Add the rye recipe
* | e97ad06 Add 'vendor/recipes/' from commit '5e8788682afe83ae2dc0b0232f23576dbd8a2c0b'
|\| 
| * 5e87886 Write the sourdough recipe
* 17e1dcd Take the pasty label
* 8b4d7df Bring in the label templates
* f49d96f Start the yard book

$ git ls-files -s
100644 4024aaafd9ca2fd4674ae61ae718a75b4dcf1873 0	vendor/recipes/recipes.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	yard.md

$ cat vendor/recipes/recipes.md
Sourdough: 1000g flour, 700g water, 20g salt.
Rye: 800g rye flour, 200g wheat, 750g water, 20g salt.
Pasty: short pastry, swede, beef.

$ git status --short

$ ls ~/lab/advanced-git/vendor
deps
labels-src
recipes-src
yard
yard-copy
yard-full
```

The history keeps everything: the submodule's arrival and departure are both commits, and the recipes are still there as files, with the dependency's own commits in the graph.

## Which one to use

A submodule keeps the two histories apart. Your repository stays small, the dependency's version is a one-line pointer that reviews beautifully, and the dependency can be worked on in place. In exchange, every clone needs the extra step and access to the URL, and a pointer that nobody updates quietly rots.

A subtree keeps everything in one place. There is nothing to initialise, no second URL to be able to reach, and a clone of your project is complete by definition. In exchange your history carries the dependency's history, updates are merges that can conflict, and sending a change back needs `split` or `push`.

Reach for a submodule when the dependency is genuinely a separate project with its own release rhythm and your people can be expected to run one extra command. Reach for a subtree when the people cloning your project must not have to think about it at all — build servers, distributors, anyone running `git clone` and expecting to be finished.

## What to remember

`git submodule add <url> <path>` records a gitlink, mode `160000`, plus a `.gitmodules` entry; the files live in `.git/modules/<path>`. `git submodule status` prefixes a line with a space, `+`, `-` or `U`. `git submodule update` checks out the recorded commit, `--remote` moves to the branch tip, and `--init` does the registration a fresh clone needs — or clone with `--recurse-submodules` and skip it.

`git subtree add --prefix <dir> <repo> <branch>` merges the dependency's history in and writes real files; `git subtree pull` repeats it later; `git subtree split` and `git subtree push` send work back.

A local path as a submodule URL needs `-c protocol.file.allow=always` on that one command. In the wild you will be using `https` or `ssh`, where it does not arise.

Removing a submodule is `deinit`, then `git rm`, then deleting `.git/modules/<path>` by hand. The deeper mechanics, including how `.gitmodules` interacts with `git config` and what nested submodules do to a clone, are in [[submodules-and-vendoring]]; the fetch and push behind all of this is [[remotes-and-collaboration]]; and when the answer is neither of these but one big repository, that is [[monorepo-operations]].

```quiz
id: vendor-gitlink
question: "git ls-files -s shows mode 160000 for vendor/labels. What is stored there?"
options:
  - text: "A commit hash — the gitlink recording which commit of the submodule belongs at that path"
    correct: true
  - "A tree hash pointing at the submodule's files inside this repository's object store"
  - "A blob holding the submodule's URL"
  - "Nothing; 160000 means the path is ignored"
explain: "The superproject records one commit hash per submodule and none of the submodule's objects. That is why its history shows a submodule change as a single line."
```

```quiz
id: vendor-update-remote
question: "What is the difference between git submodule update and git submodule update --remote?"
options:
  - text: "Plain update checks out the commit the superproject recorded; --remote fetches and moves to the tip of the submodule's branch"
    correct: true
  - "Plain update is read-only; --remote is the same thing with a fetch first"
  - "Plain update works on all submodules; --remote only on one"
  - "They are the same; --remote only changes the output"
explain: "Plain update is what you run after pulling somebody else's pointer change. --remote is how the pointer gets moved forward in the first place, and leaves a change to commit."
```

```quiz
id: vendor-fresh-clone
question: "You clone a project that has a submodule, with a plain git clone. What is in the submodule's folder?"
options:
  - text: "Nothing — the folder is empty until git submodule update --init, and git submodule status marks it with -"
    correct: true
  - "The submodule's files, because .gitmodules was cloned with the rest"
  - "A .git file and nothing else"
  - "The clone fails until the submodule URL can be reached"
explain: "A plain clone brings the gitlink and .gitmodules only. --init registers the URL and clones the submodule; git clone --recurse-submodules does both at once."
```

```quiz
id: vendor-choose
question: "The people who clone your project must not have to run any extra command to get the dependency. Which fits?"
options:
  - text: "A subtree — its files are ordinary blobs in your tree, so a clone is complete"
    correct: true
  - "A submodule, because .gitmodules is cloned with the project"
  - "Either; both check out the dependency's files on clone"
  - "Neither; only a package manager can do that"
explain: "A submodule's files are fetched by a second step. A subtree's files are in your tree, at the cost of carrying the dependency's history in yours."
```

```task
id: vendor-add-a-submodule
title: Record a dependency as a pointer
goal: |
  `~/lab/advanced-git/add/` holds the label templates published as a bare repository at `deps/labels.git`, and our own project at `yard/`.

  Take the templates into `yard` as a submodule at `vendor/labels`, using the relative URL `../deps/labels.git` so that a clone of `yard` can find them in the same place. The file transport has to be allowed for the command that does it, and only for that command.

  Commit the result with the message `Bring in the label templates`.
setup: |
  VENDOR_DIR=/home/learner/lab/advanced-git/add
  @include shared/vendor-start.sh
hints:
  - 'git -c <key>=<value> <command> sets a configuration value for that one command.'
  - 'The key is protocol.file.allow and the value that permits this is always.'
  - 'git submodule add <url> <path> clones the dependency and stages both the gitlink and .gitmodules.'
checks:
  - name: The pointer is recorded as a gitlink
    run: cd /home/learner/lab/advanced-git/add/yard && git submodule status && git ls-files -s vendor/labels | awk '{print $1}'
    expect: |
      38a119c02f3ae9d6f97bba4df10a472e6dca443f vendor/labels (heads/main)
      160000
  - name: The relative URL is in .gitmodules
    run: cd /home/learner/lab/advanced-git/add/yard && git config -f .gitmodules --list
    expect: |
      submodule.vendor/labels.path=vendor/labels
      submodule.vendor/labels.url=../deps/labels.git
  - name: It is committed and the templates are checked out
    run: cd /home/learner/lab/advanced-git/add/yard && git log --format=%s -1 && cat vendor/labels/labels.md && git status --short
    expect: |
      Bring in the label templates
      Sourdough: bake at six, sell by two.
      Rye: bake at seven, sell by three.
solution: |
  cd /home/learner/lab/advanced-git/add/yard
  git -c protocol.file.allow=always submodule add ../deps/labels.git vendor/labels
  git status --short
  git commit -q -m 'Bring in the label templates'
  git submodule status
```

```task
id: vendor-move-the-pointer
title: Take the dependency's new version
goal: |
  In `~/lab/advanced-git/move/`, `yard` already has the label templates as a submodule at `vendor/labels`, and the templates have had a commit added since — `deps/labels.git` is one ahead of what `yard` records.

  Move the submodule to the tip of the dependency's branch and record the new pointer in `yard` with the message `Take the pasty label`.

  Leave the working tree clean when you are done.
setup: |
  VENDOR_DIR=/home/learner/lab/advanced-git/move
  VENDOR_SHAPE=linked
  @include shared/vendor-start.sh
hints:
  - 'git submodule update --remote fetches the submodule and checks out the tip of its branch.'
  - 'It needs the same command-scoped file transport allowance as the clone did.'
  - 'Moving the submodule is not a commit in the superproject until you stage vendor/labels and commit it.'
checks:
  - name: The recorded pointer is the newest commit
    run: cd /home/learner/lab/advanced-git/move/yard && git ls-files -s vendor/labels | awk '{print $2}' && git -C vendor/labels rev-parse HEAD
    expect: |
      195263d4ba9fe784d96cfedff50aaff327d10e3a
      195263d4ba9fe784d96cfedff50aaff327d10e3a
  - name: The new label is in the working tree
    run: cd /home/learner/lab/advanced-git/move/yard && cat vendor/labels/labels.md
    expect: |
      Sourdough: bake at six, sell by two.
      Rye: bake at seven, sell by three.
      Pasty: bake at eight, sell by four.
  - name: One commit records it, and nothing is left uncommitted
    run: cd /home/learner/lab/advanced-git/move/yard && git log --format=%s -3 && git status --short
    expect: |
      Take the pasty label
      Bring in the label templates
      Start the yard book
solution: |
  cd /home/learner/lab/advanced-git/move/yard
  git submodule status
  git -c protocol.file.allow=always submodule update --remote
  git diff --submodule=log
  git add vendor/labels
  git commit -q -m 'Take the pasty label'
  git submodule status
```

```task
id: vendor-clone-and-fill
title: Fill in a fresh clone
goal: |
  In `~/lab/advanced-git/copy/`, `yard` has the label templates as a submodule.

  Clone `yard` to `yard-copy` beside it with a plain `git clone` — no recursion — and then, without cloning the project again, fill in the submodule so that `yard-copy/vendor/labels/labels.md` holds the templates at the commit `yard` records.
setup: |
  VENDOR_DIR=/home/learner/lab/advanced-git/copy
  VENDOR_SHAPE=linked
  @include shared/vendor-start.sh
hints:
  - 'A plain clone leaves the submodule folder empty; git submodule status marks it with a minus.'
  - 'git submodule update --init registers the URL from .gitmodules and clones the submodule.'
  - 'It needs the command-scoped file transport allowance, because the URL came from a cloned file.'
checks:
  - name: The clone exists and its submodule is checked out at the recorded commit
    run: cd /home/learner/lab/advanced-git/copy/yard-copy && git ls-files -s vendor/labels | awk '{print $2}' && git -C vendor/labels rev-parse HEAD
    expect: |
      38a119c02f3ae9d6f97bba4df10a472e6dca443f
      38a119c02f3ae9d6f97bba4df10a472e6dca443f
  - name: The templates are in the clone
    run: cd /home/learner/lab/advanced-git/copy/yard-copy && cat vendor/labels/labels.md
    expect: |
      Sourdough: bake at six, sell by two.
      Rye: bake at seven, sell by three.
  - name: The URL was registered from .gitmodules and resolved against the clone's own remote
    run: cd /home/learner/lab/advanced-git/copy/yard-copy && git config get submodule.vendor/labels.url && git -C vendor/labels log --format=%s
    expect: |
      /home/learner/lab/advanced-git/copy/deps/labels.git
      Add the rye label
      Write the sourdough label
solution: |
  cd /home/learner/lab/advanced-git/copy
  git clone -q yard yard-copy
  cd yard-copy
  git submodule status
  git -c protocol.file.allow=always submodule update --init
  git submodule status
  cat vendor/labels/labels.md
```

```task
id: vendor-graft-a-subtree
title: Graft a dependency into your own tree
goal: |
  `~/lab/advanced-git/graft/` holds the recipe book published as a bare repository at `deps/recipes.git`, and our project at `yard/`.

  Bring the recipe book into `yard` at `vendor/recipes` as a subtree, so that its files are ordinary files in our tree and its history is merged into ours. Use the relative path `../deps/recipes.git` and its `main` branch, and let the command write its own commit message.
setup: |
  VENDOR_DIR=/home/learner/lab/advanced-git/graft
  @include shared/vendor-start.sh
hints:
  - 'git subtree add --prefix <dir> <repo> <branch> is the whole command.'
  - 'No protocol allowance is needed: subtree fetches with an ordinary fetch that you typed.'
  - 'It commits by itself, so there is nothing to commit afterwards.'
checks:
  - name: The dependency's history is now part of ours
    run: cd /home/learner/lab/advanced-git/graft/yard && git log --format=%s
    expect: |
      Add 'vendor/recipes/' from commit '5e8788682afe83ae2dc0b0232f23576dbd8a2c0b'
      Start the yard book
      Write the sourdough recipe
  - name: The recipes are ordinary files, not a gitlink
    run: cd /home/learner/lab/advanced-git/graft/yard && git ls-files -s vendor/recipes/recipes.md | awk '{print $1}' && cat vendor/recipes/recipes.md
    expect: |
      100644
      Sourdough: 1000g flour, 700g water, 20g salt.
  - name: The merge has two parents and left nothing uncommitted
    run: cd /home/learner/lab/advanced-git/graft/yard && git rev-parse --short HEAD^2 && git rev-list --count HEAD && git status --short
    expect: |
      5e87886
      3
solution: |
  cd /home/learner/lab/advanced-git/graft/yard
  git subtree add --prefix vendor/recipes ../deps/recipes.git main
  git log --oneline --graph
  git ls-files -s
```

```task
id: vendor-pull-the-subtree
title: Pull the subtree forward
goal: |
  In `~/lab/advanced-git/pull/`, `yard` already has the recipe book as a subtree at `vendor/recipes`, and the recipe book has had a commit added since.

  Bring that commit into `yard`, naming the merge commit `Take the rye recipe from the recipe book` rather than letting Git open an editor for it.
setup: |
  VENDOR_DIR=/home/learner/lab/advanced-git/pull
  VENDOR_SHAPE=grafted
  @include shared/vendor-start.sh
hints:
  - 'git subtree pull takes the same --prefix, repository and branch as git subtree add did.'
  - '-m <message> gives the merge commit its message.'
  - 'The repository is at ../deps/recipes.git and the branch is main.'
checks:
  - name: The new recipe arrived
    run: cd /home/learner/lab/advanced-git/pull/yard && cat vendor/recipes/recipes.md
    expect: |
      Sourdough: 1000g flour, 700g water, 20g salt.
      Rye: 800g rye flour, 200g wheat, 750g water, 20g salt.
  - name: It came in as a named merge of the dependency's commit
    run: cd /home/learner/lab/advanced-git/pull/yard && git log --format=%s -1 && git rev-parse --short HEAD^2 && git rev-list --count HEAD
    expect: |
      Take the rye recipe from the recipe book
      c6a39d5
      5
  - name: Nothing is left uncommitted
    run: cd /home/learner/lab/advanced-git/pull/yard && git log --format=%s -1 && git status --short
    expect: |
      Take the rye recipe from the recipe book
solution: |
  cd /home/learner/lab/advanced-git/pull/yard
  git subtree pull -m 'Take the rye recipe from the recipe book' --prefix vendor/recipes ../deps/recipes.git main
  cat vendor/recipes/recipes.md
  git log --oneline --graph
```
