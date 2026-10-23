---
id: maintainer-review-and-merge
title: "Maintainer review and merge choices"
summary: "The maintainer's half of a proposal: fetch the contributor's branch into a ref of your own, read it against the base, follow it when the contributor rewrites it, and then choose how it lands. This lesson fetches a topic into refs/review/7/head, reads it with a three-dot diff, watches a plain fetch be refused after a force-push and fixes it with a forcing refspec, reads git range-diff between the two versions, clears an approval that no longer applies, builds the merge, squash and rebase landings of the same change side by side, lands one of them, and writes the result into the proposal record."
minutes: 55
objectives:
  - "Fetch a proposed branch into a ref namespace of your own with an explicit refspec, and say what else that fetch updates"
  - "Explain why a review ref needs a forcing refspec once the contributor has force-pushed, and read the rejection message"
  - "Read a contribution with a three-dot git diff against the base and with git show for one commit"
  - "Read git range-diff between two versions of a proposal and say which commits it paired and which it did not"
  - "Say what a recorded approval means once the proposed commit has changed, and update the record to match"
  - "Build the merge, squash and rebase landings of one proposal and compare their commit counts and their trees"
  - "Land an approved proposal by fast-forwarding main onto a prepared branch, and push it"
  - "Record the landing in the proposal fixture and prove the proposed commit is in the project's history"
sources:
  - title: "Pro Git, Maintaining a Project"
    url: https://git-scm.com/book/en/v2/GitHub-Maintaining-a-Project
  - title: "git-range-diff(1)"
    url: https://git-scm.com/docs/git-range-diff
  - title: "git-merge(1), --squash"
    url: https://git-scm.com/docs/git-merge#Documentation/git-merge.txt---squash
resources:
  - title: "git-fetch(1), the refspec"
    url: https://git-scm.com/docs/git-fetch#Documentation/git-fetch.txt-ltrefspecgt
    kind: reference
    note: "A leading plus marks the update forced, which is the only way a review ref can follow a branch that was rewritten."
  - title: "git-for-each-ref(1)"
    url: https://git-scm.com/docs/git-for-each-ref
    kind: reference
    note: "Lists every ref in the repository, including the ones that live outside refs/heads and refs/remotes."
  - title: "git-merge-base(1), --is-ancestor"
    url: https://git-scm.com/docs/git-merge-base#Documentation/git-merge-base.txt---is-ancestor
    kind: reference
    note: "Answers with its exit status, so it is the cheap way to ask whether a landed commit really is in a branch."
---

## The other side of the proposal

The previous lesson was the contributor's half of the cycle: fork, branch, push, rebase, force-push. This lesson is the maintainer's half, and it starts the moment a proposal exists.

A hosting service shows you a diff in a browser and a green button. Underneath, it has done something you can do yourself: it fetched the contributor's branch out of their fork and wrote it into a ref inside the project's repository. Once that ref exists, every Git command you already know works on the proposal — `git diff`, `git show`, `git log`, `git range-diff`, `git merge`, `git rebase` — because it is no longer somebody else's branch, it is a commit in your object store with a name.

Where that name lives matters. A review ref is deliberately kept out of `refs/heads`, so it is not a branch you can wander onto and commit to by accident, and out of `refs/remotes`, so an ordinary `git fetch` does not quietly move it. Services use something like `refs/pull/7/head` or `refs/merge-requests/7/head`; this lesson uses `refs/review/7/head`. The namespace is yours to choose — see [[refs-and-storage]] for what Git does and does not care about in a ref name.

## What the maintainer starts with

```console runnable
$ pwd
/home/learner/lab/hosted-project-workflows/review

$ ls -A
maintainer
reviews.json

$ git -C maintainer remote -v
fork	/srv/git/review/yard-fork.git (fetch)
fork	/srv/git/review/yard-fork.git (push)
origin	/srv/git/review/yard.git (fetch)
origin	/srv/git/review/yard.git (push)

$ git -C maintainer log --format="%h  %s" main
1204651  Note the gate hour
962cf6a  Add the oven list
415fcad  Start the yard book

$ git ls-remote /srv/git/review/yard-fork.git refs/heads/specials
1698ef71212d69ff644b34721da935aeac23dfa2	refs/heads/specials

$ jq '.requests[0]' reviews.json
{
  "number": 7,
  "title": "A specials board",
  "branch": "specials",
  "base": "main",
  "head": "1698ef71212d69ff644b34721da935aeac23dfa2",
  "approved": "1698ef71212d69ff644b34721da935aeac23dfa2",
  "state": "open"
}
```

Two remotes, two different relationships. `origin` is the project: the maintainer can push to it. `fork` is the contributor's fork: the maintainer only reads from it. The project's `main` has three commits and knows nothing of the proposal. `reviews.json` stands in for the service's database, and proposal 7 names a branch, a base, a `head` commit and an `approved` commit — both of them the same hash, which is the normal state of an approved proposal: somebody looked at exactly that commit and said yes.

Note that the proposal's `head` matches what `git ls-remote` reports for the fork's `specials`, and that nothing of it is in the maintainer's clone yet.

## Fetching the proposal into a ref of your own

```console runnable
$ git -C maintainer fetch fork 'refs/heads/specials:refs/review/7/head'
From /srv/git/review/yard-fork
 * [new branch]      specials   -> refs/review/7/head
 * [new branch]      specials   -> fork/specials

$ git -C maintainer for-each-ref --format="%(refname)  %(objectname:short)  %(contents:subject)"
refs/heads/main  1204651  Note the gate hour
refs/remotes/fork/specials  1698ef7  Add the Tuesday loaf
refs/remotes/origin/HEAD  1204651  Note the gate hour
refs/remotes/origin/main  1204651  Note the gate hour
refs/review/7/head  1698ef7  Add the Tuesday loaf

$ git -C maintainer log --oneline main..refs/review/7/head
1698ef7 Add the Tuesday loaf
5611aaf Start the specials board

$ git -C maintainer rev-list --count main..refs/review/7/head
2

$ test "$(git -C maintainer rev-parse refs/review/7/head)" = "$(jq -r '.requests[0].head' reviews.json)" && echo 'the ref is at the commit the record names'
the ref is at the commit the record names
```

The refspec is the whole trick. On the left, the ref to fetch as it is named in the other repository, `refs/heads/specials`. On the right, where to write it here, `refs/review/7/head`. Git does not care that the destination is not a branch.

`git for-each-ref` shows the result, and it shows one more ref than was asked for. `refs/review/7/head` is the one from the refspec. `refs/remotes/fork/specials` appeared because `git remote add` wrote a default fetch refspec into the configuration, and a fetch with an explicit refspec also updates the configured ones opportunistically — the same behaviour described in [[remotes-and-collaboration]]. That extra ref is a convenience here, and in a moment it is the thing that makes a failure legible.

With the ref in place, `main..refs/review/7/head` is a range like any other: two commits, and the count agrees. The last command compares the ref against the hash the record names, which is the check worth making before reading anything — a record and a repository can disagree, and when they do, the repository is the one telling the truth about what the commits are.

## Reading the change

```console runnable
$ git -C maintainer diff --stat main...refs/review/7/head
 specials.md | 2 ++
 1 file changed, 2 insertions(+)

$ git -C maintainer diff main...refs/review/7/head
diff --git a/specials.md b/specials.md
new file mode 100644
index 0000000..2836909
--- /dev/null
+++ b/specials.md
@@ -0,0 +1,2 @@
+Monday: rye
+Tuesday: olive

$ git -C maintainer log --format="%h  %an <%ae>  %ad  %s" --date=short main..refs/review/7/head
1698ef7  Night Baker <night@yard.example>  2026-09-24  Add the Tuesday loaf
5611aaf  Night Baker <night@yard.example>  2026-09-23  Start the specials board

$ git -C maintainer show --format="%h  %an <%ae>  %s" --stat refs/review/7/head
1698ef7  Night Baker <night@yard.example>  Add the Tuesday loaf

 specials.md | 1 +
 1 file changed, 1 insertion(+)
```

Three dots, not two. `main...refs/review/7/head` compares the proposal against the commit the two histories parted at, so what comes out is only the contribution. Two dots would compare the two tips and drag the project's own commits into the diff, reversed, which is almost never what a reviewer wants to read.

Here the whole contribution is one new file with two lines, so the stat and the diff say the same thing twice. On a real proposal the stat is the thing you read first and the diff is the thing you read next.

The per-commit `git log` gives the author, the address and the date of each commit in the range, which is how the proposal's authorship is actually checked. And `git show --stat` is the per-commit view: it is the tip commit alone, one line added, not the two the proposal adds in total. A proposal is a range; a commit is a commit.

## When the contributor rerolls

```console runnable
$ PREV=$(git -C maintainer rev-parse refs/review/7/head); echo $PREV
1698ef71212d69ff644b34721da935aeac23dfa2

$ git clone -q /srv/git/review/yard-fork.git contributor

$ git -C contributor switch -q specials

$ printf 'Monday: rye\nTuesday: olive\nFriday: seeded\n' > contributor/specials.md

$ git -C contributor -c user.name='Night Baker' -c user.email=night@yard.example commit -q -a --amend -m 'Add the Tuesday and Friday loaves'

$ git -C contributor push --force origin specials
To /srv/git/review/yard-fork.git
 + 1698ef7...e403d08 specials -> specials (forced update)

$ rm -rf contributor

$ git -C maintainer fetch fork 'refs/heads/specials:refs/review/7/head'
From /srv/git/review/yard-fork
 ! [rejected]        specials   -> refs/review/7/head  (non-fast-forward)
 + 1698ef7...e403d08 specials   -> fork/specials  (forced update)

$ git -C maintainer fetch fork '+refs/heads/specials:refs/review/7/head'
From /srv/git/review/yard-fork
 + 1698ef7...e403d08 specials   -> refs/review/7/head  (forced update)

$ git -C maintainer log --oneline main..refs/review/7/head
e403d08 Add the Tuesday and Friday loaves
5611aaf Start the specials board

$ git -C maintainer range-diff main $PREV refs/review/7/head
1:  5611aaf = 1:  5611aaf Start the specials board
2:  1698ef7 < -:  ------- Add the Tuesday loaf
-:  ------- > 2:  e403d08 Add the Tuesday and Friday loaves

$ git -C maintainer diff --stat $PREV refs/review/7/head
 specials.md | 1 +
 1 file changed, 1 insertion(+)
```

Read this block in two halves.

The first half is the contributor's side, done here with a temporary clone: they amend the tip, so the content becomes three lines, the subject becomes a different sentence, and the hash changes. Then they force-push, and the fork's branch moves sideways — `+ 1698ef7...e403d08 specials -> specials (forced update)`.

The second half is the maintainer's side, and the first attempt fails. The same refspec that worked a moment ago is now refused: `! [rejected] specials -> refs/review/7/head (non-fast-forward)`. A refspec without a leading plus is a promise that the destination ref only ever moves forward, and the new commit is not a descendant of the old one, so Git declines and exits non-zero. Look at the second line of the same output, though: `refs/remotes/fork/specials` *was* updated, forced, because the refspec `git remote add` wrote into the configuration has the plus in it.

So the fix is to say so explicitly: `+refs/heads/specials:refs/review/7/head`. A review ref has to be allowed to move sideways, because the thing it is tracking is allowed to be rewritten. That is the difference between a review ref and a branch, and it is the reason a service's own review refs are force-updated too.

Then `git range-diff main $PREV refs/review/7/head` compares the two versions of the proposal. It paired the first commit and found it identical, so it printed `1: 5611aaf = 1: 5611aaf`. It did not pair the second, because both the message and the content changed, so it printed the old one as gone, `2: 1698ef7 < -: -------`, and the new one as added, `-: ------- > 2: e403d08`. A proposal where only the content had changed would have shown one `!` line instead, with the patch difference under it; see [[rewriting-history]] for reading range-diff on larger rewrites. And `git diff --stat` between the two heads is the short answer to what actually changed between the versions: one more line.

## The approval the record was holding

```console runnable
$ jq -r '.requests[0] | .head, .approved' reviews.json
1698ef71212d69ff644b34721da935aeac23dfa2
1698ef71212d69ff644b34721da935aeac23dfa2

$ H=$(git -C maintainer rev-parse refs/review/7/head); jq --arg sha "$H" --arg prev "$PREV" '.requests[0].head = $sha | .requests[0].previous_head = $prev | .requests[0].approved = null' reviews.json > reviews.next && mv reviews.next reviews.json

$ jq '.requests[0]' reviews.json
{
  "number": 7,
  "title": "A specials board",
  "branch": "specials",
  "base": "main",
  "head": "e403d08b27b8e22b5f3e4dbc813b854dd03b043b",
  "approved": null,
  "state": "open",
  "previous_head": "1698ef71212d69ff644b34721da935aeac23dfa2"
}
```

The record still named the first version twice over — `head` and `approved` both at `1698ef7`. After the reroll, `head` has to move, and `approved` has to go, because the approval was given for a commit that is no longer being proposed. Nobody has looked at the new one yet.

`previous_head` is written down for a reason. The ref has moved, so in this clone the first version is now unreachable: it is still an object, and it will stay one until housekeeping removes unreachable objects, but no name points at it any more. The hash in the record is what lets anybody ask for it while it lasts.

## Three ways to land the same change

```console runnable
$ git -C maintainer switch -c land-merge main
Switched to a new branch 'land-merge'

$ git -C maintainer merge --no-ff -m 'Merge proposal 7, a specials board' refs/review/7/head
Merge made by the 'ort' strategy.
 specials.md | 3 +++
 1 file changed, 3 insertions(+)
 create mode 100644 specials.md

$ git -C maintainer log --oneline --graph -5
*   c9e4869 Merge proposal 7, a specials board
|\  
| * e403d08 Add the Tuesday and Friday loaves
| * 5611aaf Start the specials board
|/  
* 1204651 Note the gate hour
* 962cf6a Add the oven list

$ git -C maintainer rev-list --parents -1 land-merge | awk '{print NF-1}'
2

$ git -C maintainer switch -c land-squash main
Switched to a new branch 'land-squash'

$ git -C maintainer merge --squash refs/review/7/head
Updating 1204651..e403d08
Fast-forward
Squash commit -- not updating HEAD
 specials.md | 3 +++
 1 file changed, 3 insertions(+)
 create mode 100644 specials.md

$ git -C maintainer commit -q -m 'Add the specials board (#7)'

$ git -C maintainer log --oneline -4
51c5c6a Add the specials board (#7)
1204651 Note the gate hour
962cf6a Add the oven list
415fcad Start the yard book

$ git -C maintainer switch -c land-rebase refs/review/7/head
Switched to a new branch 'land-rebase'

$ git -C maintainer rebase --quiet main

$ git -C maintainer log --oneline -5
e403d08 Add the Tuesday and Friday loaves
5611aaf Start the specials board
1204651 Note the gate hour
962cf6a Add the oven list
415fcad Start the yard book

$ for b in land-merge land-squash land-rebase; do printf '%s  %s commits  tree %s\n' $b "$(git -C maintainer rev-list --count main..$b)" "$(git -C maintainer rev-parse --short "$b^{tree}")"; done
land-merge  3 commits  tree 0cf8479
land-squash  1 commits  tree 0cf8479
land-rebase  2 commits  tree 0cf8479
```

Three branches off `main`, three policies, one contribution.

`git merge --no-ff` makes a merge commit even though a fast-forward was available. The graph shows the result: the merge on top, the proposal's two commits on a branch of their own, and `git rev-list --parents -1` counts two parents. The project's history keeps the shape of the contribution and records when it was taken.

`git merge --squash` is not a merge at all. It computed the fast-forward, updated the index and the working tree, and then said so plainly: `Squash commit -- not updating HEAD`. Nothing was committed; the changes were left staged for you. The commit you then make has one parent and one message, and the contributor's two commits are nowhere in the project's history.

`git switch -c land-rebase refs/review/7/head` followed by `git rebase main` replays the two commits onto `main`, which gives two new commits, no merge commit, and a straight line. Note what `--quiet` buys here: without it, `git rebase` writes a progress line that is useless in a transcript.

The last command is the point of the whole block. All three branches have the same tree. The content that lands is identical; the three policies differ only in how much of the contributor's history the project keeps — three commits, one commit, two commits. That is a project policy decision, not a technical one, and [[merge-engine]] covers what the merge machinery is doing underneath all three.

## Landing it

```console runnable
$ git -C maintainer switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ git -C maintainer merge --ff-only land-merge
Updating 1204651..c9e4869
Fast-forward
 specials.md | 3 +++
 1 file changed, 3 insertions(+)
 create mode 100644 specials.md

$ git -C maintainer push origin main
To /srv/git/review/yard.git
   1204651..c9e4869  main -> main

$ git -C /srv/git/review/yard.git log --oneline --graph -5 main
*   c9e4869 Merge proposal 7, a specials board
|\  
| * e403d08 Add the Tuesday and Friday loaves
| * 5611aaf Start the specials board
|/  
* 1204651 Note the gate hour
* 962cf6a Add the oven list

$ git -C /srv/git/review/yard.git rev-list --parents -1 main | awk '{print NF-1}'
2
```

Only one of the three can be `main`, and the merge is the one this project chose. Switching back to `main` and merging `land-merge` with `--ff-only` moves `main` to the already-built merge commit without making a second one: the work of deciding the shape was done on the throwaway branch, and landing it is a pointer move.

The push updates the project. Reading the graph out of the bare repository afterwards shows the merge arrived whole, and the two-parent count confirms it from the server's side — which is the only side that matters to the next person who clones.

## Recording what happened

```console runnable
$ M=$(git -C maintainer rev-parse main); jq --arg sha "$M" '.requests[0].state = "merged" | .requests[0].policy = "merge" | .requests[0].merged_as = $sha' reviews.json > reviews.next && mv reviews.next reviews.json

$ jq -c '.requests[0] | {number, head, previous_head, approved, state, policy, merged_as}' reviews.json
{"number":7,"head":"e403d08b27b8e22b5f3e4dbc813b854dd03b043b","previous_head":"1698ef71212d69ff644b34721da935aeac23dfa2","approved":null,"state":"merged","policy":"merge","merged_as":"c9e486948269129b294a96c73633b952d08852e2"}

$ git -C maintainer merge-base --is-ancestor refs/review/7/head main; echo "the proposed commit is in main: $?"
the proposed commit is in main: 0
```

The record gets three things: the state, the policy that was used, and the commit the change landed as. `merged_as` is the useful one — a proposal's `head` is the commit that was proposed, which under the squash and rebase policies is not a commit that exists in the project at all. Without `merged_as`, a squashed proposal leaves no way to find what it became.

The last command is the honest test, and it only passes under this policy: `git merge-base --is-ancestor` exits 0, so the exact commit that was proposed is in the project's history. Under a squash or a rebase it would exit 1, with the change landed and the commit absent, and the record would be the only link between the two.

## What is left behind

```console runnable
$ git -C maintainer branch -D land-squash land-rebase
Deleted branch land-squash (was 51c5c6a).
Deleted branch land-rebase (was e403d08).

$ git -C maintainer branch -a
  land-merge
* main
  remotes/fork/specials
  remotes/origin/HEAD -> origin/main
  remotes/origin/main

$ git -C maintainer log --format="%h  %s" -4 main
c9e4869  Merge proposal 7, a specials board
e403d08  Add the Tuesday and Friday loaves
5611aaf  Start the specials board
1204651  Note the gate hour

$ ls -A
maintainer
reviews.json
```

The two branches that were not used are deleted; they held no commits anybody needs now. `land-merge` stays because `main` is sitting on it. The remote-tracking ref `fork/specials` stays too, as a reminder of where the contribution came from.

One thing is quietly gone from this listing: `refs/review/7/head` is not shown by `git branch -a`, because it never was a branch. It is still there, and it still answers to `git log` and `git show`, which is exactly what a review ref is for.

## The review cycle, in full

1. A proposal names a branch in a fork, a base branch, and a commit.
2. The maintainer fetches that branch into a ref of their own: `git fetch fork 'refs/heads/specials:refs/review/7/head'`.
3. The change is read against the base with a three-dot diff, and commit by commit with `git log` and `git show`.
4. If the contributor rerolls, the review ref follows with a forcing refspec, `git range-diff` says what changed between the versions, and the recorded approval is cleared.
5. The landing policy is chosen, and can be built and compared before anything touches `main`: merge, squash, rebase.
6. `main` fast-forwards onto the prepared branch and is pushed.
7. The record keeps the state, the policy and `merged_as`, because under two of the three policies the proposed commit never reaches the project.

```quiz
id: review-force-refspec
question: "A contributor force-pushes a new version of their branch. Your usual fetch now prints `! [rejected] specials -> refs/review/7/head (non-fast-forward)`. What is wrong?"
options:
  - text: "The refspec has no leading plus, so Git refuses to move the destination ref to a commit that is not a descendant of the one it holds"
    correct: true
  - "The fork rejected the fetch, because the maintainer has no push rights on it"
  - "The review ref is corrupt and has to be deleted before it can be fetched again"
  - "The contributor's force-push failed, so the new commit is not in the fork yet"
explain: "A refspec without a plus promises the destination only moves forward. `+refs/heads/specials:refs/review/7/head` marks the update forced, which is what a review ref needs: the thing it follows is allowed to be rewritten."
```

```quiz
id: review-opportunistic-ref
question: "You fetch with one explicit refspec, and the output shows two refs updated: `refs/review/7/head` and `refs/remotes/fork/specials`. Why the second one?"
options:
  - text: "git remote add wrote a default fetch refspec into the configuration, and a fetch with an explicit refspec also updates the configured ones"
    correct: true
  - "Git always writes a remote-tracking ref for whatever it fetches, regardless of configuration"
  - "The explicit refspec was expanded to a wildcard, because the branch name matched one"
  - "The fork pushed the second ref during the fetch"
explain: "The configured refspec is `+refs/heads/*:refs/remotes/fork/*`. It is updated opportunistically alongside the explicit one, and it has a plus, which is why it tracked the force-push while the review ref was refused."
```

```quiz
id: review-three-trees
question: "The merge, squash and rebase landings of one proposal are built side by side. They hold three commits, one commit and two commits above main. What do their trees hold?"
options:
  - text: "The same tree in all three, because the content that lands is identical and only the shape of the history differs"
    correct: true
  - "Three different trees, because the commits differ"
  - "The same tree in the merge and the rebase, and a different one in the squash"
  - "The same tree in the squash and the rebase, and a different one in the merge, which adds a merge commit"
explain: "A landing policy decides how much of the contributor's history the project keeps. It does not change the result: all three branches have the proposal's tree."
```

```quiz
id: review-squash-head
question: "`git merge --squash` prints `Squash commit -- not updating HEAD`. What state are you in?"
options:
  - text: "The changes are in the index and the working tree, and nothing has been committed, so the next commit is yours to write"
    correct: true
  - "The merge is committed, with one parent instead of two"
  - "Nothing happened, because the merge was refused"
  - "The merge is in progress and has to be finished with git merge --continue"
explain: "`--squash` deliberately stops short of committing. It is the one merge form that leaves the commit to you, which is why the squash landing has one message and one parent."
```

```task
id: review-fetch-the-proposal
title: Fetch the proposal into a review ref
goal: |
  The clone in `maintainer` has two remotes, `origin` for the project and `fork` for the contributor's fork, and `reviews.json` holds proposal 7. Nothing of the proposal is in the clone yet.

  Fetch the branch the proposal names out of the fork and into `refs/review/7/head`, without creating a branch for it.
hints:
  - 'A refspec has two halves separated by a colon: the ref in the other repository, and where to write it here.'
  - 'Quote the refspec, so the shell leaves it alone.'
  - 'git for-each-ref refs/review is how you look at a ref that git branch will not show you.'
setup: |
  REVIEW_DIR=/home/learner/lab/hosted-project-workflows/review-fetch
  REVIEW_SHAPE=open
  @include shared/review-start.sh
checks:
  - name: The review ref holds the commit the fork's branch is at
    run: cd /home/learner/lab/hosted-project-workflows/review-fetch/maintainer && test "$(git rev-parse refs/review/7/head)" = "$(git ls-remote /srv/git/review-fetch/yard-fork.git refs/heads/specials | cut -f1)" && echo same && git log --format=%s main..refs/review/7/head
    expect: |
      same
      Add the Tuesday loaf
      Start the specials board
  - name: It went into a ref of its own, and no branch was made for it
    run: cd /home/learner/lab/hosted-project-workflows/review-fetch/maintainer && git for-each-ref --format='%(refname)' refs/review && git branch --format='%(refname:short)'
    expect: |
      refs/review/7/head
      main
  - name: The ref agrees with the commit the record names
    run: cd /home/learner/lab/hosted-project-workflows/review-fetch && test "$(git -C maintainer rev-parse refs/review/7/head)" = "$(jq -r '.requests[0].head' reviews.json)" && echo the ref is at the proposed commit
    expect: |
      the ref is at the proposed commit
solution: |
  cd ~/lab/hosted-project-workflows/review-fetch
  jq -r '.requests[0] | .branch, .head' reviews.json
  cd maintainer
  git fetch fork 'refs/heads/specials:refs/review/7/head'
  git for-each-ref --format='%(refname)  %(objectname:short)' refs/review
  git log --oneline main..refs/review/7/head
```

```task
id: review-read-the-reroll
title: Follow a rerolled proposal
goal: |
  The first version of proposal 7 was fetched into `refs/review/7/head` already, and `reviews.json` records it as both the `head` and the `approved` commit. The contributor has since force-pushed a second version, so the fork's branch and the review ref no longer agree.

  Bring `refs/review/7/head` to the version the fork now holds. Then update the record: `head` is the new commit, `previous_head` keeps the hash of the version it replaced, and `approved` becomes `null`, because nobody has reviewed the new commit.
hints:
  - 'Read the old hash out of the ref before you move it, or you will have nothing to write into previous_head.'
  - 'A plain refspec will be refused here. Read the message, then mark the update forced.'
  - 'jq --arg takes a value in, and null in a filter is a literal null rather than a string.'
setup: |
  REVIEW_DIR=/home/learner/lab/hosted-project-workflows/review-reroll
  REVIEW_SHAPE=rerolled
  @include shared/review-start.sh
checks:
  - name: The review ref followed the rewritten branch
    run: cd /home/learner/lab/hosted-project-workflows/review-reroll/maintainer && test "$(git rev-parse refs/review/7/head)" = "$(git ls-remote /srv/git/review-reroll/yard-fork.git refs/heads/specials | cut -f1)" && echo same && git log --format=%s main..refs/review/7/head
    expect: |
      same
      Add the Tuesday and Friday loaves
      Start the specials board
  - name: The record names the new commit and holds no approval
    run: cd /home/learner/lab/hosted-project-workflows/review-reroll && test "$(jq -r '.requests[0].head' reviews.json)" = "$(git -C maintainer rev-parse refs/review/7/head)" && echo head matches the ref && jq -r '.requests[0].approved | tostring' reviews.json
    expect: |
      head matches the ref
      null
  - name: The version that was replaced is written down, and is not in the new one
    run: cd /home/learner/lab/hosted-project-workflows/review-reroll && P=$(jq -r '.requests[0].previous_head' reviews.json) && git -C maintainer log --format=%s -1 "$P" && git -C maintainer merge-base --is-ancestor "$P" refs/review/7/head; echo "ancestor $?"
    expect: |
      Add the Tuesday loaf
      ancestor 1
solution: |
  cd ~/lab/hosted-project-workflows/review-reroll
  PREV=$(git -C maintainer rev-parse refs/review/7/head)
  git -C maintainer fetch fork 'refs/heads/specials:refs/review/7/head'
  git -C maintainer fetch fork '+refs/heads/specials:refs/review/7/head'
  git -C maintainer range-diff main $PREV refs/review/7/head
  H=$(git -C maintainer rev-parse refs/review/7/head)
  jq --arg sha "$H" --arg prev "$PREV" '.requests[0].head = $sha | .requests[0].previous_head = $prev | .requests[0].approved = null' reviews.json > reviews.next
  mv reviews.next reviews.json
  jq '.requests[0]' reviews.json
```

```task
id: review-land-the-three-ways
title: Build all three landings of one proposal
goal: |
  Fetch proposal 7 into `refs/review/7/head`, then build each of the three landing policies on a branch of its own, all starting from `main`:

  - `land-merge`, a merge commit that keeps the contributor's commits
  - `land-squash`, one commit holding the whole contribution
  - `land-rebase`, the contributor's commits replayed on top of `main`

  Leave `main` where it is. The point of the exercise is to compare the three before choosing one.
hints:
  - 'A fast-forward is available here, so the merge needs to be told not to take it.'
  - 'git merge --squash leaves the changes staged and does not commit; the commit is yours to make.'
  - 'For the rebase, start the branch at the review ref and replay it onto main.'
setup: |
  REVIEW_DIR=/home/learner/lab/hosted-project-workflows/review-land
  REVIEW_SHAPE=open
  @include shared/review-start.sh
checks:
  - name: Three branches, with three commit counts above main
    run: cd /home/learner/lab/hosted-project-workflows/review-land/maintainer && for b in land-merge land-squash land-rebase; do printf '%s %s\n' "$b" "$(git rev-list --count main..$b)"; done
    expect: |
      land-merge 3
      land-squash 1
      land-rebase 2
  - name: All three hold the proposal's tree, and so there is one tree between them
    run: cd /home/learner/lab/hosted-project-workflows/review-land && git -C maintainer rev-parse 'land-merge^{tree}' 'land-squash^{tree}' 'land-rebase^{tree}' 'refs/review/7/head^{tree}' > check-trees.txt && wc -l < check-trees.txt && sort -u check-trees.txt | wc -l
    expect: |
      4
      1
  - name: The merge branch's tip has two parents, and main has not moved
    run: cd /home/learner/lab/hosted-project-workflows/review-land/maintainer && git rev-list --parents -1 land-merge | awk '{print NF-1}' && git log --format=%s -1 main
    expect: |
      2
      Note the gate hour
solution: |
  cd ~/lab/hosted-project-workflows/review-land/maintainer
  git fetch fork 'refs/heads/specials:refs/review/7/head'
  git switch -c land-merge main
  git merge --no-ff -m 'Merge proposal 7, a specials board' refs/review/7/head
  git switch -c land-squash main
  git merge --squash refs/review/7/head
  git commit -m 'Add the specials board'
  git switch -c land-rebase refs/review/7/head
  git rebase main
  git switch main
  for b in land-merge land-squash land-rebase; do printf '%s  %s commits\n' $b "$(git rev-list --count main..$b)"; done
  git rev-parse 'land-merge^{tree}' 'land-squash^{tree}' 'land-rebase^{tree}'
```

```task
id: review-record-the-landing
title: Land a proposal and record it
goal: |
  Proposal 7 has been approved: `head` and `approved` in `reviews.json` name the same commit. Land it on the project under the merge policy, so that the project's `main` ends with a merge commit whose second parent is the commit that was proposed, and push it to `origin`.

  Then write the outcome into `reviews.json`: `state` becomes `merged`, `policy` becomes `merge`, and `merged_as` is the commit the project's `main` now points at.
hints:
  - 'Build the merge on a branch first, then fast-forward main onto it, so main never grows a second merge commit.'
  - 'A merge that could fast-forward has to be told not to.'
  - 'The hash to record is the project tip after the push, which is the same commit your main is on.'
setup: |
  REVIEW_DIR=/home/learner/lab/hosted-project-workflows/review-record
  REVIEW_SHAPE=open
  @include shared/review-start.sh
checks:
  - name: The project's main is a merge, and carries the contribution
    run: cd /home/learner/lab/hosted-project-workflows/review-record && git -C /srv/git/review-record/yard.git rev-list --parents -1 main | awk '{print NF-1}' && git -C /srv/git/review-record/yard.git log --format=%s main | tail -n +2
    expect: |
      2
      Add the Tuesday loaf
      Start the specials board
      Note the gate hour
      Add the oven list
      Start the yard book
  - name: The merge's second parent is the commit that was proposed
    run: cd /home/learner/lab/hosted-project-workflows/review-record && test "$(git -C maintainer rev-parse refs/review/7/head)" = "$(git -C /srv/git/review-record/yard.git rev-parse 'main^2')" && echo the proposed commit is the second parent
    expect: |
      the proposed commit is the second parent
  - name: The record says merged, with the policy and the commit it landed as
    run: cd /home/learner/lab/hosted-project-workflows/review-record && test "$(jq -r '.requests[0].merged_as' reviews.json)" = "$(git -C /srv/git/review-record/yard.git rev-parse main)" && echo merged_as is the project tip && jq -r '.requests[0] | .state, .policy' reviews.json
    expect: |
      merged_as is the project tip
      merged
      merge
solution: |
  cd ~/lab/hosted-project-workflows/review-record
  git -C maintainer fetch fork 'refs/heads/specials:refs/review/7/head'
  git -C maintainer switch -c land-merge main
  git -C maintainer merge --no-ff -m 'Merge proposal 7, a specials board' refs/review/7/head
  git -C maintainer switch main
  git -C maintainer merge --ff-only land-merge
  git -C maintainer push origin main
  M=$(git -C maintainer rev-parse main)
  jq --arg sha "$M" '.requests[0].state = "merged" | .requests[0].policy = "merge" | .requests[0].merged_as = $sha' reviews.json > reviews.next
  mv reviews.next reviews.json
  jq -c '.requests[0]' reviews.json
```
