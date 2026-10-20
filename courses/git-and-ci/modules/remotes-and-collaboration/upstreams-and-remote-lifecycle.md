---
id: upstreams-and-remote-lifecycle
title: Upstreams and remote lifecycle
summary: "A remote is nothing but a name, a URL and a refspec in the repository's config, and every git remote subcommand is an edit to those lines. This lesson adds a second remote and fetches it, renames it, repoints a remote after the project moves, sets and clears a branch's upstream, prunes remote-tracking branches whose server branches are gone, and removes a remote completely."
minutes: 50
objectives:
  - "Read git remote -v and git remote show origin field by field"
  - "Add a second remote and fetch it into its own remote-tracking namespace"
  - "Rename a remote and say what else Git rewrites when you do"
  - "Change a remote's URL after a repository moves, and set a push URL that differs from the fetch URL"
  - "Give a branch an upstream with git branch --set-upstream-to and take it away with --unset-upstream"
  - "Find remote-tracking branches whose server branch is gone and remove them with git remote prune"
  - "Remove a remote and say which refs and settings go with it"
sources:
  - title: "git-remote"
    url: https://git-scm.com/docs/git-remote
  - title: "git-branch, the --set-upstream-to option"
    url: https://git-scm.com/docs/git-branch#Documentation/git-branch.txt---set-upstream-toltupstreamgt
  - title: "Pro Git, Working with Remotes"
    url: https://git-scm.com/book/en/v2/Git-Basics-Working-with-Remotes
resources:
  - title: "git-config, the remote.<name>.* settings"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-remoteltnamegturl
    kind: reference
    note: "The three or four lines every git remote subcommand writes."
  - title: "git-fetch, the --prune option"
    url: https://git-scm.com/docs/git-fetch#Documentation/git-fetch.txt---prune
    kind: reference
    note: "Pruning as part of every fetch instead of as a separate command."
---

## A remote is three lines of config

A remote is a short name for an address, plus a rule for where the branches found at that address are filed locally. Nothing more. The name is yours to choose, the address can change under it, and the whole arrangement lives in the repository's own config file.

The lab is one project in several places: `yard.git` is the shared bare repository, `mirror.git` is another bare copy of it, `attic/yard.git` is a third copy standing in for the address the project will move to later, and `day` is the clone to work in. Start by asking the clone what it knows.

```console runnable
$ git remote
origin

$ git remote -v
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (push)

$ git remote get-url origin
file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git

$ git remote show origin
* remote origin
  Fetch URL: file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git
  Push  URL: file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git
  HEAD branch: main
  Remote branches:
    cooling    tracked
    deliveries tracked
    main       tracked
    specials   tracked
  Local branch configured for 'git pull':
    main merges with remote main
  Local refs configured for 'git push':
    main     pushes to main     (up to date)
    specials pushes to specials (up to date)
```

`git remote` with no arguments prints the names only, one per line: this clone knows exactly one remote, `origin`, which is the name `git clone` gives the place it cloned from.

`git remote -v` adds the addresses, and prints each remote twice because fetching and pushing can use different addresses. Here they are the same, so `origin` appears once marked `(fetch)` and once marked `(push)`. `git remote get-url origin` prints one of those addresses on its own, which is the form to use in a script.

`git remote show origin` is the long version, and it is the only one of the four that talks to the server. Field by field:

- **Fetch URL** and **Push URL** are the same two addresses `-v` printed.
- **HEAD branch** is the branch the server says is its default — what a fresh clone would check out. It is `main` here.
- **Remote branches** lists the branches that exist on the server right now, each marked `tracked`, meaning this clone has a remote-tracking ref for it. All four are there: `cooling`, `deliveries`, `main` and `specials`.
- **Local branch configured for 'git pull'** names the branches that have an upstream on this remote and what they merge with. Only `main` does so far.
- **Local refs configured for 'git push'** shows where each local branch would go on a push, and whether it is `up to date`. Both `main` and `specials` match a branch of the same name on the server.

That last pair of sections is the useful part: it is Git telling you what a bare `git pull` and a bare `git push` would do in this repository, before you run either.

## Adding a second remote

A clone is not limited to one remote. Add the mirror as a second one.

```console runnable
$ git remote add mirror file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git

$ git remote -v
mirror	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (fetch)
mirror	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (push)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (push)

$ git fetch mirror
From file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror
 * [new branch]      cooling    -> mirror/cooling
 * [new branch]      deliveries -> mirror/deliveries
 * [new branch]      main       -> mirror/main
 * [new branch]      specials   -> mirror/specials

$ git branch -r
  mirror/HEAD -> mirror/main
  mirror/cooling
  mirror/deliveries
  mirror/main
  mirror/specials
  origin/HEAD -> origin/main
  origin/cooling
  origin/deliveries
  origin/main
  origin/specials
```

`git remote add mirror <url>` says nothing when it works, which is the house style for the whole command family. `git remote -v` now lists two remotes, sorted by name, each with its fetch and push address.

Adding a remote does not contact it. The first `git fetch mirror` is the moment the address is used, and it brings all four branches at once, each line reading `* [new branch]` followed by the branch name on the server, an arrow, and the remote-tracking ref it was written to. Nothing landed on a local branch: `git branch -r`, which lists remote-tracking branches only, now has two namespaces side by side — `mirror/…` and `origin/…`.

They hold the same commits, because `mirror.git` is a copy of `yard.git`, but they are separate refs that can drift apart the moment one of the two servers takes a push. The `mirror/HEAD -> mirror/main` line is the mirror's own idea of its default branch, recorded at fetch time.

## Renaming a remote

Names are not permanent. `backup` describes this second remote better than `mirror` does.

```console runnable
$ git remote rename mirror backup

$ git remote -v
backup	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (fetch)
backup	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (push)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (push)

$ git branch -r
  backup/HEAD -> backup/main
  backup/cooling
  backup/deliveries
  backup/main
  backup/specials
  origin/HEAD -> origin/main
  origin/cooling
  origin/deliveries
  origin/main
  origin/specials

$ git config get --all --show-names --regexp 'remote\.backup\.'
remote.backup.url file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git
remote.backup.fetch +refs/heads/*:refs/remotes/backup/*
```

`git remote rename mirror backup` is again silent, and it does three things at once: it renames the config section, it rewrites the fetch refspec so new fetches land under the new name, and it **renames the existing remote-tracking refs** — `git branch -r` shows `backup/cooling`, `backup/main` and the rest, with no `mirror/` left behind. Any local branch whose upstream was on `mirror` is repointed at `backup` as well.

The config read at the end shows what a remote actually is. `git config get --all --show-names --regexp 'remote\.backup\.'` asks for every setting whose name matches that pattern and prints the name alongside the value:

- `remote.backup.url` is the address.
- `remote.backup.fetch` is the refspec `+refs/heads/*:refs/remotes/backup/*`, which reads as: take every branch on the server, write it under `refs/remotes/backup/` with the same name, and the leading plus means allow the update even when it is not a fast-forward.

Those two lines are the entire remote. `git remote add` writes them, `git remote rename` rewrites them, and `git remote remove` deletes them.

## Reading a remote without the network

`git remote show` queries the server, which is slow over a real network and impossible on a plane. The `-n` flag answers from what the clone already knows.

```console runnable
$ git remote show -n backup
* remote backup
  Fetch URL: file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git
  Push  URL: file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git
  HEAD branch: (not queried)
  Remote branches: (status not queried)
    cooling
    deliveries
    main
    specials
  Local ref configured for 'git push' (status not queried):
    (matching) pushes to (matching)
```

The shape is the same, with the queried fields replaced by honest placeholders: **HEAD branch: (not queried)**, **Remote branches: (status not queried)** followed by the remote-tracking branches this clone happens to have, and a push line that says `(matching) pushes to (matching)` because without asking the server Git cannot say which branches exist there.

Read `-n` output as a record of the last fetch, not as the state of the server. When the two disagree, the one without `-n` is right.

## Pushing somewhere other than where you fetch

Fetch and push addresses are separate settings, and a remote can have a push address of its own.

```console runnable
$ git remote set-url --push origin file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git

$ git remote -v
backup	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (fetch)
backup	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (push)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (push)

$ git remote get-url --push origin
file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git

$ git remote set-url --delete --push origin file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git

$ git remote -v
backup	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (fetch)
backup	file:///home/learner/lab/remotes-and-collaboration/lifecycle/mirror.git (push)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (push)

$ git config get --all --show-names --regexp 'remote\.origin\.'
remote.origin.url file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git
remote.origin.fetch +refs/heads/*:refs/remotes/origin/*
```

`git remote set-url --push origin <url>` writes a `remote.origin.pushurl` setting. `git remote -v` immediately shows the split: `origin` fetches from `yard.git` and pushes to `mirror.git`. `git remote get-url --push origin` prints the push side alone.

This is how a read-only mirror is used for fetching while writes go somewhere else, and it is also an easy way to confuse yourself, so undo it here. `git remote set-url --delete --push origin <url>` deletes the push address matching that value; with it gone, `git remote -v` shows one address again, and the config read confirms that `remote.origin.pushurl` is no longer there at all. A remote with no push address pushes to its fetch address.

Note what the delete form takes: a URL, not just a flag. It removes the push addresses that match, which is why `set-url --add` and `set-url --delete` can maintain a remote with several push addresses — a push then goes to each of them in turn.

## When the address changes

Projects move. The clone in `lifecycle-moved` was made when the bare repository was at `lifecycle-moved/yard.git`, and it has since been moved into `attic/`.

```console runnable
$ git remote -v
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle-moved/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle-moved/yard.git (push)

$ git fetch
fatal: '/home/learner/lab/remotes-and-collaboration/lifecycle-moved/yard.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.

$ git remote set-url origin file:///home/learner/lab/remotes-and-collaboration/lifecycle-moved/attic/yard.git

$ git remote -v
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle-moved/attic/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle-moved/attic/yard.git (push)

$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/lifecycle-moved/attic/yard
   e709e20..f9e8a6c  main       -> origin/main

$ git status -sb
## main...origin/main [behind 1]

$ git log --oneline -1 origin/main
f9e8a6c Add the winter hours

$ git pull --ff-only
Updating e709e20..f9e8a6c
Fast-forward
 yard.md | 1 +
 1 file changed, 1 insertion(+)
```

`git fetch` fails with the transport's complaint — the path does not appear to be a git repository — followed by the generic advice about access rights, and exits 128. Nothing is wrong with the clone; one line of its config is out of date.

`git remote set-url origin <url>` replaces the fetch address, and because no separate push address is set, the push address follows it: `git remote -v` shows both pointing into `attic/`. The next `git fetch` works and brings back a commit the clone had never seen, printing the range `e709e20..f9e8a6c` and the ref it updated. `git status -sb` reports `## main...origin/main [behind 1]`, and `git pull --ff-only` fast-forwards the local branch onto it.

The commits themselves never needed repairing. A URL is a lookup, not an identity: the same history at a new address is still the same history, and the only thing the clone had to learn was where to look.

## Giving a branch an upstream

An upstream is a per-branch setting that names the remote-tracking branch a bare `git pull` and a bare `git push` should use. The `specials` branch here was pushed once without `-u`, so the branch exists on the server but the local branch has no upstream.

```console runnable
$ git switch specials
Switched to branch 'specials'

$ git status -sb
## specials

$ git branch -vv
  main     e709e20 [origin/main] Note the gate hour
* specials b029d7c Start the specials board

$ git push
fatal: The current branch specials has no upstream branch.
To push the current branch and set the remote as upstream, use

    git push --set-upstream origin specials

To have this happen automatically for branches without a tracking
upstream, see 'push.autoSetupRemote' in 'git help config'.


$ git branch --set-upstream-to=origin/specials
branch 'specials' set up to track 'origin/specials'.

$ git status -sb
## specials...origin/specials

$ git branch -vv
  main     e709e20 [origin/main] Note the gate hour
* specials b029d7c [origin/specials] Start the specials board
```

`git status -sb` prints `## specials` with nothing after it — no remote-tracking branch, so no ahead or behind count. `git branch -vv` shows the same thing in a different shape: `main` has `[origin/main]` in brackets before its subject line, `specials` has nothing.

A bare `git push` from such a branch fails with exit 128 and explains itself: the current branch has no upstream, here is the command that would push it and set one, and here is the setting, `push.autoSetupRemote`, that would make it happen without being asked. That is Git refusing to guess which branch on which remote you meant.

`git branch --set-upstream-to=origin/specials` sets it for the current branch and confirms in one line that `specials` is set up to track `origin/specials`. Now `git status -sb` reads `## specials...origin/specials` — the three dots separate the branch from its upstream, and no counts follow because the two are level. `git branch -vv` shows `[origin/specials]` in brackets.

Nothing was fetched or pushed. Setting an upstream writes two config lines, `branch.specials.remote` and `branch.specials.merge`, and that is all.

## Clearing it, and setting it from elsewhere

```console runnable
$ git branch --unset-upstream

$ git status -sb
## specials

$ git switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ git branch --set-upstream-to=origin/specials specials
branch 'specials' set up to track 'origin/specials'.

$ git branch -vv
* main     e709e20 [origin/main] Note the gate hour
  specials b029d7c [origin/specials] Start the specials board
```

`git branch --unset-upstream` removes those two lines, silently, and `git status -sb` goes back to the bare `## specials`.

The command also takes a branch name, so you do not have to be standing on the branch you are configuring. From `main`, `git branch --set-upstream-to=origin/specials specials` sets the upstream of `specials` and prints the same confirmation. `git branch -vv` lists both branches with their upstreams in brackets, the asterisk marking the one checked out.

Two spellings do the same job: `--set-upstream-to=<upstream> [branch]` here, and `git push -u` at the moment of a push, which the earlier lessons of this module used. The first configures without touching the network; the second configures as a side effect of publishing. Which addresses can be on the other end of either one, and what each transport costs, is the subject of [[hosting-and-transports]].

## Branches that are gone from the server

Remote-tracking branches are not removed just because the branch vanished on the server. Two branches have been deleted in `lifecycle-stale` since this clone last fetched.

```console runnable
$ git branch -r
  origin/HEAD -> origin/main
  origin/cooling
  origin/deliveries
  origin/main
  origin/specials

$ git fetch

$ git branch -r
  origin/HEAD -> origin/main
  origin/cooling
  origin/deliveries
  origin/main
  origin/specials

$ git remote show origin
* remote origin
  Fetch URL: file:///home/learner/lab/remotes-and-collaboration/lifecycle-stale/yard.git
  Push  URL: file:///home/learner/lab/remotes-and-collaboration/lifecycle-stale/yard.git
  HEAD branch: main
  Remote branches:
    main                           tracked
    refs/remotes/origin/cooling    stale (use 'git remote prune' to remove)
    refs/remotes/origin/deliveries stale (use 'git remote prune' to remove)
    specials                       tracked
  Local branch configured for 'git pull':
    main merges with remote main
  Local refs configured for 'git push':
    main     pushes to main     (up to date)
    specials pushes to specials (up to date)

$ git remote prune --dry-run origin
Pruning origin
URL: file:///home/learner/lab/remotes-and-collaboration/lifecycle-stale/yard.git
 * [would prune] origin/cooling
 * [would prune] origin/deliveries

$ git branch -r
  origin/HEAD -> origin/main
  origin/cooling
  origin/deliveries
  origin/main
  origin/specials

$ git remote prune origin
Pruning origin
URL: file:///home/learner/lab/remotes-and-collaboration/lifecycle-stale/yard.git
 * [pruned] origin/cooling
 * [pruned] origin/deliveries

$ git branch -r
  origin/HEAD -> origin/main
  origin/main
  origin/specials

$ git remote prune --dry-run origin
```

`git branch -r` still lists `origin/cooling` and `origin/deliveries`, and a plain `git fetch` prints nothing and changes nothing: a fetch adds and updates refs, it does not delete them.

`git remote show origin` is what spots it. The **Remote branches** section now lists `main` and `specials` as `tracked`, and the two that no longer exist on the server appear by their full ref name, `refs/remotes/origin/cooling` and `refs/remotes/origin/deliveries`, each marked `stale (use 'git remote prune' to remove)`. Stale here has a precise meaning: this clone has a remote-tracking ref for a branch the server does not have.

`git remote prune --dry-run origin` prints what it would do and does nothing — a header naming the remote, the URL it asked, and one `* [would prune]` line per ref. `git branch -r` afterwards proves it: both refs are still there. Dropping `--dry-run` runs the same work for real, the lines change to `* [pruned]`, and `git branch -r` is down to `origin/HEAD`, `origin/main` and `origin/specials`.

Running it a second time prints nothing at all. Nothing to prune is not an error — the command succeeds and stays quiet, which is what makes it safe in a script.

The same work can ride along with a fetch: `git fetch --prune` fetches and then removes the refs for branches that have gone, and `fetch.prune = true` makes that the default for every fetch in the repository. Refspecs decide which refs are in scope for that deletion, and are the subject of the next two lessons.

## Removing a remote

```console runnable
$ git remote remove backup

$ git remote -v
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (push)

$ git branch -r
  origin/HEAD -> origin/main
  origin/cooling
  origin/deliveries
  origin/main
  origin/specials

$ git config get --all --show-names --regexp 'remote\.'
remote.origin.url file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git
remote.origin.fetch +refs/heads/*:refs/remotes/origin/*
```

`git remote remove backup` is silent, and takes three things with it: the config section, so `git remote -v` lists only `origin`; every remote-tracking ref under `refs/remotes/backup/`, so `git branch -r` shows only the `origin/…` refs again; and the upstream setting of any local branch that tracked it.

The config read confirms the clean-up. `remote.origin.url` and `remote.origin.fetch` are all that is left, with no trace of `backup` and no leftover `pushurl` from earlier.

What survives is the objects. Commits fetched from the removed remote are still in the object store, and they stay there until they are unreachable and a garbage collection decides to drop them, which is why removing a remote cannot lose work that any local branch or tag still points at.

## What these commands refuse

```console runnable
$ git remote rename nope other
error: No such remote: 'nope'

$ git remote add origin file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git
error: remote origin already exists.

$ git remote remove nope
error: No such remote: 'nope'

$ git remote show nope
fatal: 'nope' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
```

Four refusals worth recognising:

- `git remote rename nope other` reports that there is no such remote and exits 2. So does `git remote remove nope` — the same message, the same exit status.
- `git remote add origin <url>` reports that the remote already exists and exits 3. `add` never overwrites; to change an address, use `set-url`.
- `git remote show nope` behaves differently from the rest, because `show` accepts a URL as well as a name. Given a word that is neither, it treats it as an address, fails to find a repository there and exits 128 with the transport's error rather than a remote-not-found one.

The exit statuses matter in scripts: 2 means the name is unknown, 3 means the name is taken, and 128 is the transport failing underneath.

## Where this leaves the clone

```console runnable
$ git remote -v
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (fetch)
origin	file:///home/learner/lab/remotes-and-collaboration/lifecycle/yard.git (push)

$ git branch -vv
* main     e709e20 [origin/main] Note the gate hour
  specials b029d7c [origin/specials] Start the specials board

$ git log --oneline -1
e709e20 Note the gate hour
```

One remote, `origin`, pointing where it started. Two local branches, both with upstreams, one of which was set by hand after the fact. And the same commit at the tip of `main` as at the start — nothing in this lesson changed a single commit.

That is the thing to take away about remotes. They are bookkeeping: names for addresses, rules for filing refs, and per-branch defaults for pull and push. They can all be rewritten at any time without risk to history, which is why fixing a wrong one is a one-line edit rather than a repair job. The place those settings are stored, and how they combine with the rest of the configuration, is the subject of [[configuration-and-credentials]].

```quiz
id: lifecycle-what-is-a-remote
question: "What does git remote add write?"
options:
  - text: "A URL and a fetch refspec in the repository's own config, and nothing else"
    correct: true
  - "A connection to the server, verified at the moment you add it"
  - "A copy of the remote's branches under refs/heads/"
  - "An entry in the global config, shared by every repository"
explain: "The address is not contacted until the first fetch or push. The remote is remote.<name>.url plus remote.<name>.fetch in .git/config."
```

```quiz
id: lifecycle-rename
question: "A local branch tracks mirror/main. You run git remote rename mirror backup. What happens to the branch's upstream?"
options:
  - text: "It is rewritten to backup/main along with the remote-tracking refs"
    correct: true
  - "It is cleared, and the branch has no upstream afterwards"
  - "It still says mirror/main, which now refers to nothing"
  - "Nothing changes until the next fetch"
explain: "rename rewrites the config section, the refspec, the refs under refs/remotes/, and the upstreams that pointed at the old name."
```

```quiz
id: lifecycle-stale
question: "git remote show origin marks refs/remotes/origin/cooling as stale. What does that mean?"
options:
  - text: "This clone has a remote-tracking ref for a branch that no longer exists on the server"
    correct: true
  - "The ref is behind the server's branch and needs fetching"
  - "The branch was force-pushed, so the ref is no longer an ancestor"
  - "The ref has not been fetched for a long time"
explain: "A fetch adds and updates refs but never deletes them, so a branch deleted on the server leaves its remote-tracking ref behind until a prune."
```

```quiz
id: lifecycle-upstream
question: "Which of these sets an upstream without contacting the server?"
options:
  - text: "git branch --set-upstream-to=origin/specials specials"
    correct: true
  - "git push -u origin specials"
  - "git fetch origin specials"
  - "git switch specials"
explain: "--set-upstream-to writes branch.<name>.remote and branch.<name>.merge and stops there. git push -u sets the same two settings, but only as a side effect of a successful push."
```

```task
id: lifecycle-point-it-at-the-new-address
title: Follow the project to its new address
goal: |
  In `~/lab/remotes-and-collaboration/relocated/day` the clone can no longer reach its remote: the bare repository has been moved into the `attic` folder beside it, and `git fetch` fails.

  Point `origin` at the new address and bring the clone up to date, so that `main` holds the commit that was made while the clone could not reach the server.
hints:
  - 'git remote -v shows the address the clone is still using.'
  - 'The new address is file:///home/learner/lab/remotes-and-collaboration/relocated/attic/yard.git.'
  - 'set-url replaces the address; add refuses, because origin already exists.'
setup: |
  LIFECYCLE_DIR=/home/learner/lab/remotes-and-collaboration/relocated
  LIFECYCLE_SHAPE=moved
  @include shared/lifecycle-start.sh
checks:
  - name: origin points into the attic
    run: cd /home/learner/lab/remotes-and-collaboration/relocated/day && git remote get-url origin
    expect: |
      file:///home/learner/lab/remotes-and-collaboration/relocated/attic/yard.git
  - name: The missing commit is on main
    run: cd /home/learner/lab/remotes-and-collaboration/relocated/day && git log --format=%s -1 main && git status -sb
    expect: |
      Add the winter hours
      ## main...origin/main
solution: |
  cd /home/learner/lab/remotes-and-collaboration/relocated/day
  git remote -v
  git remote set-url origin file:///home/learner/lab/remotes-and-collaboration/relocated/attic/yard.git
  git fetch
  git pull --ff-only
  git remote -v
```

```task
id: lifecycle-add-the-second-remote
title: Add the mirror as a second remote
goal: |
  In `~/lab/remotes-and-collaboration/second/day` there is one remote, `origin`. Beside the clone there is another bare copy of the project, `mirror.git`.

  Add it as a remote named `backup` and fetch it, so that the clone has remote-tracking branches for it.
hints:
  - 'The address is file:///home/learner/lab/remotes-and-collaboration/second/mirror.git.'
  - 'Adding a remote does not contact it; the fetch is a separate step.'
  - 'git branch -r afterwards should list a backup/ namespace beside origin/.'
setup: |
  LIFECYCLE_DIR=/home/learner/lab/remotes-and-collaboration/second
  LIFECYCLE_SHAPE=plain
  @include shared/lifecycle-start.sh
checks:
  - name: Two remotes, named origin and backup
    run: cd /home/learner/lab/remotes-and-collaboration/second/day && git remote && git remote get-url backup
    expect: |
      backup
      origin
      file:///home/learner/lab/remotes-and-collaboration/second/mirror.git
  - name: The mirror's branches were fetched
    run: cd /home/learner/lab/remotes-and-collaboration/second/day && git rev-parse --abbrev-ref backup/main && git branch -r | grep -c '^  backup/'
    expect: |
      backup/main
      5
solution: |
  cd /home/learner/lab/remotes-and-collaboration/second/day
  git remote add backup file:///home/learner/lab/remotes-and-collaboration/second/mirror.git
  git fetch backup
  git remote -v
  git branch -r
```

```task
id: lifecycle-give-the-branch-an-upstream
title: Give the branch an upstream
goal: |
  In `~/lab/remotes-and-collaboration/tracking/day` the branch `specials` exists both locally and on the server, but the local branch has no upstream, so a bare `git push` from it fails.

  Set its upstream to `origin/specials` without pushing anything.
hints:
  - 'git status -sb on the branch shows no upstream after the branch name.'
  - 'The setting can be made from another branch by naming the branch last.'
  - 'A push would also set it, but the task asks for no push.'
setup: |
  LIFECYCLE_DIR=/home/learner/lab/remotes-and-collaboration/tracking
  LIFECYCLE_SHAPE=plain
  @include shared/lifecycle-start.sh
checks:
  - name: The upstream is origin/specials
    run: cd /home/learner/lab/remotes-and-collaboration/tracking/day && git rev-parse --abbrev-ref "specials@{upstream}" && git config get branch.specials.merge
    expect: |
      origin/specials
      refs/heads/specials
  - name: Set by configuration, not by pushing
    run: cd /home/learner/lab/remotes-and-collaboration/tracking/day && git config get branch.specials.remote && git rev-list --count origin/specials..specials && git log --format=%s -1 specials
    expect: |
      origin
      0
      Start the specials board
solution: |
  cd /home/learner/lab/remotes-and-collaboration/tracking/day
  git switch specials
  git status -sb
  git branch --set-upstream-to=origin/specials
  git status -sb
  git branch -vv
```

```task
id: lifecycle-prune-the-gone-branches
title: Clear out the branches that are gone
goal: |
  In `~/lab/remotes-and-collaboration/gone/day` two branches, `cooling` and `deliveries`, have been deleted on the server since the clone last fetched. The clone still lists them.

  Remove the remote-tracking refs for the branches that no longer exist, leaving everything else alone. Look at what the removal will do before you do it.
hints:
  - 'git remote show origin names them, and says which command removes them.'
  - 'The command has a --dry-run that prints what it would prune.'
  - 'Do not delete refs by hand; let the command compare with the server.'
setup: |
  LIFECYCLE_DIR=/home/learner/lab/remotes-and-collaboration/gone
  LIFECYCLE_SHAPE=stale
  @include shared/lifecycle-start.sh
checks:
  - name: Only the branches that exist are left
    run: cd /home/learner/lab/remotes-and-collaboration/gone/day && git for-each-ref --format='%(refname)' refs/remotes/origin
    expect: |
      refs/remotes/origin/HEAD
      refs/remotes/origin/main
      refs/remotes/origin/specials
  - name: Nothing else was removed
    run: cd /home/learner/lab/remotes-and-collaboration/gone/day && git rev-parse --abbrev-ref origin/specials && git remote prune --dry-run origin && git remote
    expect: |
      origin/specials
      origin
solution: |
  cd /home/learner/lab/remotes-and-collaboration/gone/day
  git remote show origin
  git remote prune --dry-run origin
  git remote prune origin
  git branch -r
```
