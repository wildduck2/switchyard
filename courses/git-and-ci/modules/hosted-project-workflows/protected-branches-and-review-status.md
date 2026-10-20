---
id: protected-branches-and-review-status
title: "Protected branches and review status"
summary: "A protected branch is a rule a server applies to a push. This lesson installs a pre-receive hook that reads a service's review and check records, runs it by hand to see its verdict, then pushes against it: no actor, no approval, a self-approval, no checks, a failed check, and finally a clean landing — followed by one more commit, which the earlier approval does not authorize, and by a deletion and a rewrite the branch refuses outright while an ordinary branch moves freely."
minutes: 70
objectives:
  - "Install a pre-receive hook in a bare repository and advertise push options"
  - "Run a hook by hand, with a ref line on standard input, to see its verdict without pushing"
  - "Read a service's review and check records, and write new ones for an exact commit"
  - "Explain why an approval names a commit rather than a branch or a proposal"
  - "Prove that a new commit on top of an approved one carries no approval of its own"
  - "Refuse a self-approval, a missing check, a failed check, a deletion and a rewrite"
  - "Keep ordinary branches free while one branch is protected"
sources:
  - title: "githooks(5)"
    url: https://git-scm.com/docs/githooks
  - title: "git-config(1), receive.* options"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyDeletes
  - title: "GitHub documentation, about protected branches"
    url: https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches
resources:
  - title: "githooks(5), pre-receive"
    url: https://git-scm.com/docs/githooks#pre-receive
    kind: reference
    note: "One line per ref on standard input, and a non-zero exit refuses the whole push."
  - title: "git-config(1), receive.advertisePushOptions"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receiveadvertisePushOptions
    kind: reference
    note: "Without it the server refuses a push that carries options, before any hook runs."
  - title: "git-merge-base(1), --is-ancestor"
    url: https://git-scm.com/docs/git-merge-base#Documentation/git-merge-base.txt---is-ancestor
    kind: reference
    note: "The exit status is the whole answer: 0 when the first commit is contained in the second."
---

## A protected branch is a rule about a push

Everything a hosting service calls branch protection happens at one moment: a push arrives, and the server decides whether to let the ref move. Approvals, required checks, "dismiss stale reviews", "include administrators", no force pushes, no deletions — each of those is a condition the server tests against the push in front of it, and the whole decision is yes or no.

That makes it something you can hold in one hand. The server's side of this lab is a bare repository, a JSON file holding what the service knows, and one `pre-receive` hook that reads both and exits zero or non-zero. Nothing else is involved.

The important part is not the hook. It is what the records can and cannot say. A review names a commit. A check run names a commit. Neither names a branch, and neither names a proposal — so the question the server can answer precisely is "has *this* commit been approved and checked", and every other question is a guess. That is why a push of one more commit, however small, lands you back at the start: the thing in front of the server has never been reviewed by anybody.

## What the lab holds

```console runnable
$ pwd
/home/learner/lab/hosted-project-workflows/gate

$ ls -A
work

$ ls -A /srv/git/gate
records.json
rules
yard.git

$ git -C work log --oneline main
1204651 Note the gate hour
962cf6a Add the oven list
415fcad Start the yard book

$ cat /srv/git/gate/records.json
{
  "repository": "yard",
  "protected_branches": ["main"],
  "reviews": [],
  "checks": []
}

$ ls /srv/git/gate/rules
pre-receive
record.sh

$ git -C /srv/git/gate/yard.git config get gate.records
/srv/git/gate/records.json

$ ls /srv/git/gate/yard.git/hooks/pre-receive
ls: cannot access '/srv/git/gate/yard.git/hooks/pre-receive': No such file or directory
```

The records are a smaller version of the store from the previous lesson: the protected branches, the reviews and the check runs, all empty to begin with. `gate.records` in the repository's own configuration is how the hook finds the file, so the hook has no path baked into it. And there is no hook yet — the `ls` of the hooks directory fails on purpose.

## The rules

```console runnable
$ cat /srv/git/gate/rules/pre-receive
#!/bin/sh
# Decide whether a push is allowed, from the service's review and check records.
#
# A protected branch only moves forward, cannot be deleted, and only arrives at a commit that
# somebody other than the pusher has approved and that every recorded check run passed for. The
# records name commits by their full hash, so an approval given for one commit says nothing at all
# about any other commit.
#
# The actor is the login the pusher claims with --push-option=actor=<login>. On a hosting service
# the actor is the authenticated account; on this machine there is one account, so the push option
# stands in for it.
set -u

RECORDS=$(git config get gate.records)
ZERO=0000000000000000000000000000000000000000

actor=
i=0
while [ "$i" -lt "${GIT_PUSH_OPTION_COUNT:-0}" ]; do
  eval "opt=\${GIT_PUSH_OPTION_$i}"
  case "$opt" in
    actor=*) actor=${opt#actor=} ;;
  esac
  i=$((i + 1))
done

if [ -z "$actor" ]; then
  echo "no actor was given: push with --push-option=actor=<login>" >&2
  exit 1
fi

while read -r old new ref; do
  branch=${ref#refs/heads/}

  if ! jq -e --arg branch "$branch" '.protected_branches | index($branch)' "$RECORDS" > /dev/null; then
    echo "$ref is not protected, so it is yours to move" >&2
    continue
  fi

  if [ "$new" = "$ZERO" ]; then
    echo "$branch is protected and cannot be deleted" >&2
    exit 1
  fi

  if [ "$old" != "$ZERO" ] && ! git merge-base --is-ancestor "$old" "$new"; then
    echo "$branch is protected and only moves forward, and $(git rev-parse --short "$old") is not an ancestor of $(git rev-parse --short "$new")" >&2
    exit 1
  fi

  short=$(git rev-parse --short "$new")

  approvers=$(jq -r --arg sha "$new" --arg actor "$actor" \
    '[.reviews[] | select(.state == "approved" and .commit_id == $sha and .user != $actor) | .user] | unique | join(" ")' \
    "$RECORDS")
  if [ -z "$approvers" ]; then
    echo "$short has no approval from anybody other than $actor" >&2
    jq -r '.reviews[] | select(.state == "approved") | "  there is an approval by " + .user + " for " + .commit_id[0:7]' "$RECORDS" >&2
    exit 1
  fi

  total=$(jq --arg sha "$new" '[.checks[] | select(.sha == $sha)] | length' "$RECORDS")
  failed=$(jq -r --arg sha "$new" '[.checks[] | select(.sha == $sha and .conclusion != "success") | .name] | join(" ")' "$RECORDS")
  if [ "$total" -eq 0 ]; then
    echo "no check has run for $short" >&2
    exit 1
  fi
  if [ -n "$failed" ]; then
    echo "a check failed for $short: $failed" >&2
    exit 1
  fi

  echo "$short is approved by $approvers, and $total checks passed" >&2
done
```

Read it once from the top, because every refusal in this lesson comes from one of these tests, in this order.

- The actor is read from the push options. There is one account on this machine, so `--push-option=actor=<login>` stands in for the authenticated account a service would have. No actor, no push.
- Then, per ref: a branch the records do not list as protected is let through with a note.
- A protected branch cannot be deleted. A deletion arrives as an all-zeroes new value, which is how a hook recognizes it.
- A protected branch only moves forward. `git merge-base --is-ancestor` on the old and new values is the whole test; its exit status is the answer.
- The new commit needs an approval from somebody other than the pusher. The lookup is `.commit_id == $sha` against the full hash, which is the point of the whole lesson.
- Every check run recorded for that commit must have concluded `success`, and there has to be at least one.

The informational lines go to standard error, which is where a hook's output has to go to reach the person pushing; `remote:` in front of each line is Git marking it as having come from the other end.

## Installing it

```console runnable
$ cp /srv/git/gate/rules/pre-receive /srv/git/gate/yard.git/hooks/pre-receive

$ chmod +x /srv/git/gate/yard.git/hooks/pre-receive

$ git -C /srv/git/gate/yard.git config set receive.advertisePushOptions true

$ test -x /srv/git/gate/yard.git/hooks/pre-receive && echo the hook is in place and executable
the hook is in place and executable
```

A hook is a file in `hooks/` with a name Git looks for and a mode that lets it run. Copying a file and `chmod +x` is the entire installation.

`receive.advertisePushOptions` is separate and easy to forget: without it the server rejects a push that carries options before any hook runs, so the actor could never arrive. Turning it on is what makes `-o actor=…` possible at all.

## Running the hook by hand

```console runnable
$ M=$(git -C /srv/git/gate/yard.git rev-parse main); echo $M
12046512a7427441fb44c932b3392f8731f9ea5c

$ (cd /srv/git/gate/yard.git && printf '%s %s refs/heads/main\n' $M $M | ./hooks/pre-receive)
no actor was given: push with --push-option=actor=<login>

$ (cd /srv/git/gate/yard.git && printf '%s %s refs/heads/main\n' $M $M | GIT_PUSH_OPTION_COUNT=1 GIT_PUSH_OPTION_0=actor=day-baker ./hooks/pre-receive)
1204651 has no approval from anybody other than day-baker
```

This is worth doing before any push, and worth remembering whenever a hook misbehaves. A hook is a program that reads lines of `<old> <new> <ref>` on standard input and exits; nothing stops you from feeding it a line yourself. Here the same commit is given as both the old and the new value — a push that moves nothing — so the ancestor test passes and the verdict comes from the records.

Both verdicts are refusals: the first because no actor was given, the second because nothing has been approved. No push was involved, nothing was written, and the hook has already told us what it thinks.

## A push with nothing behind it

```console runnable
$ printf 'The yard opens at five.\nThe gate is locked at nine.\nThe compost goes out on Thursday.\n' > work/yard.md

$ git -C work commit -q -a -m 'Note the compost day'

$ A=$(git -C work rev-parse main); echo $A
c7129038eabdd586f8cac24db9dbaed62fb3cd6e

$ git -C work push origin main
remote: no actor was given: push with --push-option=actor=<login>        
To /srv/git/gate/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/gate/yard.git'

$ git -C work push -o actor=night-baker origin main
remote: c712903 has no approval from anybody other than night-baker        
To /srv/git/gate/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/gate/yard.git'
```

Two refusals, both from the hook rather than from Git. `! [remote rejected] main -> main (pre-receive hook declined)` is Git reporting that the other end said no; the line above it, with `remote:` in front, is why.

Nothing moved. The commit is in the clone and nowhere else, which is exactly the state a contributor is in while they wait for a review.

## Approving your own work

```console runnable
$ cat /srv/git/gate/rules/record.sh
#!/bin/sh
# Write one record into the service's database, the way a hosting service would.
#   record.sh approve <login> <sha>                  an approval, for that exact commit
#   record.sh check <name> <sha> <success|failure>   the result of one check run
# A second result for the same check and the same commit replaces the first, which is what happens
# when a check is run again.
set -eu
RECORDS=$(cd "$(dirname "$0")/.." && pwd)/records.json

case "${1:-}" in
  approve)
    jq --arg user "$2" --arg sha "$3" \
      '.reviews += [{ user: $user, state: "approved", commit_id: $sha }]' \
      "$RECORDS" > "$RECORDS.next"
    ;;
  check)
    jq --arg name "$2" --arg sha "$3" --arg conclusion "$4" \
      '.checks |= (map(select(.name != $name or .sha != $sha)) + [{ name: $name, sha: $sha, conclusion: $conclusion }])' \
      "$RECORDS" > "$RECORDS.next"
    ;;
  *)
    echo "usage: record.sh approve <login> <sha> | record.sh check <name> <sha> <success|failure>" >&2
    exit 2
    ;;
esac
mv "$RECORDS.next" "$RECORDS"

$ /srv/git/gate/rules/record.sh approve night-baker $A

$ jq -c '.reviews' /srv/git/gate/records.json
[{"user":"night-baker","state":"approved","commit_id":"c7129038eabdd586f8cac24db9dbaed62fb3cd6e"}]

$ git -C work push -o actor=night-baker origin main
remote: c712903 has no approval from anybody other than night-baker        
remote:   there is an approval by night-baker for c712903        
To /srv/git/gate/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/gate/yard.git'
```

`record.sh` is what a service writes when somebody presses the approve button: a row naming a person, a verdict and a commit. The check branch replaces an earlier result for the same check and the same commit, which is what happens when a check is run again.

The approval is there, for the right commit, and the push is still refused — because the approver and the pusher are the same person. That rule is the reason review exists, and it is a rule about people, not about commits: the record is perfectly valid, it just cannot authorize its author's own push.

The hook prints what it did find, as every refusal should. A message that says only no is a message somebody will have to debug.

## An approval from somebody else

```console runnable
$ /srv/git/gate/rules/record.sh approve day-baker $A

$ git -C work push -o actor=night-baker origin main
remote: no check has run for c712903        
To /srv/git/gate/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/gate/yard.git'
```

Now the refusal has moved on to the next test, which is the sign that the previous one passed. No check has run for this commit, so there is no evidence that it works, so it does not land.

A required check that has never run and a required check that failed are different states, and a server that reports them with one word teaches people to ignore it.

## The checks

```console runnable
$ /srv/git/gate/rules/record.sh check lint $A success

$ /srv/git/gate/rules/record.sh check tests $A failure

$ git -C work push -o actor=night-baker origin main
remote: a check failed for c712903: tests        
To /srv/git/gate/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/gate/yard.git'

$ /srv/git/gate/rules/record.sh check tests $A success

$ jq -c '.checks' /srv/git/gate/records.json
[{"name":"lint","sha":"c7129038eabdd586f8cac24db9dbaed62fb3cd6e","conclusion":"success"},{"name":"tests","sha":"c7129038eabdd586f8cac24db9dbaed62fb3cd6e","conclusion":"success"}]

$ git -C work push -o actor=night-baker origin main
remote: c712903 is approved by day-baker, and 2 checks passed        
To /srv/git/gate/yard.git
   1204651..c712903  main -> main

$ git -C /srv/git/gate/yard.git log --oneline -1 main
c712903 Note the compost day
```

A failing check names itself in the refusal. Recording `tests` again, with `success`, replaces that result rather than adding a second one — the records hold one result per check per commit.

With an approval from somebody else and two passing runs, the push lands, and the hook says so on its way out: the commit, who approved it, how many checks passed. The bare repository's `main` is now the commit that was reviewed, which is the only thing branch protection was ever for.

## One more commit

```console runnable
$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > work/oven.md

$ git -C work commit -q -a -m 'Add the rack oven'

$ B=$(git -C work rev-parse main); echo $B
495bdc2110d75fc2f95d2ba9ef9286957af1187b

$ git -C work push -o actor=night-baker origin main
remote: 495bdc2 has no approval from anybody other than night-baker        
remote:   there is an approval by night-baker for c712903        
remote:   there is an approval by day-baker for c712903        
To /srv/git/gate/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/gate/yard.git'

$ git -C /srv/git/gate/yard.git rev-parse --short main
c712903
```

This is the lesson. The new commit is small, the previous one is approved, the branch is the same branch, the person is the same person — and the push is refused, because the records hold approvals for `c712903` and the thing being pushed is `495bdc2`.

A hosting service with "dismiss stale reviews" turned off will show you a green check mark here. It is not lying: somebody did approve something. It is answering a question about the proposal, while the server is answering a question about the commit. The two answers come apart the moment anybody pushes again, and the second one is the one that decides whether your code runs in production.

Notice too that the protected branch did not move, not even to a commit by the same author with two approvals behind it in history. The hook's answer is about one object, every time.

## Landing it properly

```console runnable
$ /srv/git/gate/rules/record.sh approve day-baker $B

$ /srv/git/gate/rules/record.sh check lint $B success

$ /srv/git/gate/rules/record.sh check tests $B success

$ git -C work push -o actor=night-baker origin main
remote: 495bdc2 is approved by day-baker, and 2 checks passed        
To /srv/git/gate/yard.git
   c712903..495bdc2  main -> main
```

An approval and two check runs for the exact commit, and it goes in. Nothing was retried, nothing was overridden; the records caught up with what was being pushed.

## What the branch refuses outright

```console runnable
$ git -C work push -o actor=night-baker --delete origin main
remote: main is protected and cannot be deleted        
To /srv/git/gate/yard.git
 ! [remote rejected] main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/gate/yard.git'

$ git -C work reset -q --hard HEAD~1

$ git -C work log --oneline -1
c712903 Note the compost day

$ git -C work push -o actor=night-baker --force origin main
remote: main is protected and only moves forward, and 495bdc2 is not an ancestor of c712903        
To /srv/git/gate/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/gate/yard.git'

$ git -C /srv/git/gate/yard.git log --oneline -1 main
495bdc2 Add the rack oven

$ git -C work reset -q --hard origin/main
```

Two refusals that have nothing to do with reviews.

A deletion arrives with an all-zeroes new value, and a protected branch refuses it before looking at any record. A rewrite — the local branch moved back a commit and the push forced — is refused by the ancestor test, with both short hashes in the message so the person pushing can see which way the branch was being dragged.

Git has switches of its own for these two, `receive.denyDeletes` and `receive.denyNonFastForwards`, and they apply to every ref in the repository. The hook tests the branches the records name instead, which is why the next block can push freely.

## The branches nobody protected

```console runnable
$ git -C work switch -q -c oven

$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\nSteam: 3 seconds\n' > work/oven.md

$ git -C work commit -q -a -m 'Note the steam'

$ git -C work push -o actor=night-baker origin oven
remote: refs/heads/oven is not protected, so it is yours to move        
To /srv/git/gate/yard.git
 * [new branch]      oven -> oven
```

A branch the records do not list is let through with a note and no conditions. That is the shape of every real protected-branch setup: one or two branches with rules, and everything else open, so that work can be shared, reviewed and discussed before it ever tries to become `main`.

## Where things ended up

```console runnable
$ git -C /srv/git/gate/yard.git for-each-ref --format='%(refname)  %(objectname:short)'
refs/heads/main  495bdc2
refs/heads/oven  127f0b9

$ jq -r '.reviews[] | .user + "  " + .state + "  " + .commit_id[0:7]' /srv/git/gate/records.json
night-baker  approved  c712903
day-baker  approved  c712903
day-baker  approved  495bdc2

$ jq -r '.checks[] | .name + "  " + .conclusion + "  " + .sha[0:7]' /srv/git/gate/records.json
lint  success  c712903
tests  success  c712903
lint  success  495bdc2
tests  success  495bdc2

$ git -C /srv/git/gate/yard.git config list --local | grep -E 'gate|receive'
gate.records=/srv/git/gate/records.json
receive.advertisepushoptions=true
```

Two refs in the repository, three approvals and four check runs in the records, and two settings in the repository's configuration. Everything the server decided this whole lesson came out of those three places, and nothing came from anywhere else. The records were written by a service in the previous lesson and by hand in this one; the pipelines that produce the check runs are [[ci-fundamentals]], and hooks as a subject of their own are [[hooks-and-policy]].

## The whole loop

1. Branch protection is one decision, made when a push arrives, by a program the server runs.
2. `pre-receive` reads `<old> <new> <ref>` lines on standard input; a non-zero exit refuses the whole push, and output on standard error reaches the person pushing.
3. You can run a hook by hand with a ref line on standard input, which is how to see its verdict without pushing anything.
4. Reviews and check runs name a commit by its full hash. An approval authorizes that commit and nothing else.
5. Therefore one more commit on top of an approved one needs its own approval and its own checks, and a proposal that looks approved can contain a commit that is not.
6. An approval by the pusher is not an approval, a check that never ran is not a pass, and a failed check names itself.
7. A protected branch refuses deletions and rewrites before it looks at any record; `receive.denyDeletes` and `receive.denyNonFastForwards` do the same for every ref in a repository.
8. Branches the rules do not name stay free, which is where the work happens.

```quiz
id: gate-approval-names-a-commit
question: "A proposal has one approval and passing checks. The contributor pushes one more commit, fixing a typo in a comment. What does a server that enforces review on the exact commit do with the next push to the protected branch?"
options:
  - text: "Refuse it: the records name the previous commit, and the new one has no approval and no checks of its own"
    correct: true
  - "Accept it: the proposal is approved and the branch has not been rewritten"
  - "Accept it if the change is only in comments"
  - "Refuse it only if the approver asked for stale reviews to be dismissed"
explain: "A review names a commit. The typo fix is a different commit, so nothing in the records says anything about it."
```

```quiz
id: gate-hook-stdin
question: "You want to know what a `pre-receive` hook would say about the current tip of `main` without pushing anything. What do you do?"
options:
  - text: "Run the hook in the bare repository, feeding it one line of old, new and ref on standard input"
    correct: true
  - "Push to a second branch and read the output"
  - "Run the hook with the ref as an argument"
  - "Nothing: a pre-receive hook can only run during a push"
explain: "The hook is an ordinary program with a documented input format. The same commit as both old and new value asks it about a push that moves nothing."
```

```quiz
id: gate-push-options
question: "A push with `--push-option=actor=day-baker` fails with `the receiving end does not support push options`, and the hook never runs. What is missing?"
options:
  - text: "receive.advertisePushOptions is not set to true on the receiving repository"
    correct: true
  - "The hook is not executable"
  - "The actor is not a member of any team"
  - "Push options need an HTTP remote"
explain: "Option support is advertised during the connection, before any hook runs. Without it the push is rejected outright."
```

```quiz
id: gate-deletion-shape
question: "How does a `pre-receive` hook recognize that a push is deleting a branch?"
options:
  - text: "The new value on the ref's line is all zeroes"
    correct: true
  - "The ref name arrives with a minus sign in front of it"
  - "The old and new values are equal"
  - "Nothing is written on standard input"
explain: "An all-zeroes value means no object: as the new value it is a deletion, and as the old value it means the ref is being created."
```

```task
id: gate-install-the-rules
title: Install the rules
goal: |
  The repository under `/srv/git/gate-install` has no hook, and does not accept push options yet.

  Install `rules/pre-receive` as the repository's `pre-receive` hook, make it executable, and turn on `receive.advertisePushOptions`.

  Then, without pushing anything, run the hook by hand in the bare repository: feed it one line holding the current tip of `main` as both the old and the new value, with the ref `refs/heads/main`, as `day-baker`. Keep everything it says in `refusal.txt` in the lab folder.
hints:
  - 'A hook is a file in hooks/ with the right name and the execute bit set.'
  - 'The actor arrives in GIT_PUSH_OPTION_0, and GIT_PUSH_OPTION_COUNT says how many there are.'
  - 'printf with two %s and the ref name writes the line the hook expects on standard input.'
setup: |
  GATE_DIR=/home/learner/lab/hosted-project-workflows/gate-install
  GATE_SHAPE=bare
  @include shared/gate-start.sh
checks:
  - name: The hook is installed and push options are advertised
    run: test -x /srv/git/gate-install/yard.git/hooks/pre-receive && git -C /srv/git/gate-install/yard.git config get receive.advertisePushOptions
    expect: |
      true
  - name: The installed hook refuses the unapproved tip
    run: cd /srv/git/gate-install/yard.git && M=$(git rev-parse main) && printf '%s %s refs/heads/main\n' "$M" "$M" | GIT_PUSH_OPTION_COUNT=1 GIT_PUSH_OPTION_0=actor=day-baker ./hooks/pre-receive 2>&1 | grep -c 'no approval'
    expect: |
      1
  - name: The refusal was kept, and it names the tip
    run: cd /home/learner/lab/hosted-project-workflows/gate-install && M=$(git -C /srv/git/gate-install/yard.git rev-parse main | cut -c1-7) && grep -c "$M has no approval" refusal.txt
    expect: |
      1
solution: |
  cd ~/lab/hosted-project-workflows/gate-install
  cp /srv/git/gate-install/rules/pre-receive /srv/git/gate-install/yard.git/hooks/pre-receive
  chmod +x /srv/git/gate-install/yard.git/hooks/pre-receive
  git -C /srv/git/gate-install/yard.git config set receive.advertisePushOptions true
  M=$(git -C /srv/git/gate-install/yard.git rev-parse main)
  (cd /srv/git/gate-install/yard.git && printf '%s %s refs/heads/main\n' $M $M | GIT_PUSH_OPTION_COUNT=1 GIT_PUSH_OPTION_0=actor=day-baker ./hooks/pre-receive) > refusal.txt 2>&1 || true
  cat refusal.txt
```

```task
id: gate-land-a-reviewed-commit
title: Land a reviewed commit
goal: |
  The hook is installed on `/srv/git/gate-land/yard.git` and nothing has been approved.

  In `work`, append the line `The compost goes out on Thursday.` to `yard.md` and commit it with the message `Note the compost day`.

  Then land it on `main`, as `night-baker`, by recording what the rules require with `/srv/git/gate-land/rules/record.sh`: an approval by `day-baker` for that exact commit, and two check runs named `lint` and `tests`, both `success`.
hints:
  - 'git rev-parse main gives you the full hash the records have to name.'
  - 'record.sh approve takes a login and a sha; record.sh check takes a name, a sha and a conclusion.'
  - 'The push needs -o actor=night-baker, or the hook will not know who is pushing.'
checks:
  - name: The line is in the file the repository serves, at the commit from the clone
    run: cd /home/learner/lab/hosted-project-workflows/gate-land && git -C /srv/git/gate-land/yard.git show main:yard.md | tail -1 && test "$(git -C /srv/git/gate-land/yard.git rev-parse main)" = "$(git -C work rev-parse main)" && echo landed
    expect: |
      The compost goes out on Thursday.
      landed
  - name: The commit that landed is approved by day-baker and has two passing runs
    run: M=$(git -C /srv/git/gate-land/yard.git rev-parse main) && jq -r --arg sha "$M" '[.reviews[] | select(.state == "approved" and .commit_id == $sha) | .user] | join(" ")' /srv/git/gate-land/records.json && jq --arg sha "$M" '[.checks[] | select(.sha == $sha and .conclusion == "success")] | length' /srv/git/gate-land/records.json
    expect: |
      day-baker
      2
setup: |
  GATE_DIR=/home/learner/lab/hosted-project-workflows/gate-land
  GATE_SHAPE=guarded
  @include shared/gate-start.sh
solution: |
  cd ~/lab/hosted-project-workflows/gate-land
  printf 'The compost goes out on Thursday.\n' >> work/yard.md
  git -C work commit -q -a -m 'Note the compost day'
  A=$(git -C work rev-parse main)
  /srv/git/gate-land/rules/record.sh approve day-baker $A
  /srv/git/gate-land/rules/record.sh check lint $A success
  /srv/git/gate-land/rules/record.sh check tests $A success
  git -C work push -o actor=night-baker origin main
```

```task
id: gate-prove-the-approval-is-stale
title: Prove the approval is stale
goal: |
  On `/srv/git/gate-stale/yard.git` the commit `main` points at is already approved by `day-baker`, with two passing checks.

  In `work`, append the line `Rack oven: 25 minutes` to `oven.md`, commit it with the message `Add the rack oven`, and try to push `main` as `night-baker`. Keep everything the push printed in `refused.txt` in the lab folder.

  Approve nothing. The point of the task is the refusal.
hints:
  - 'A push that is refused still prints why; collect both its output streams.'
  - 'The hook prints the approvals it did find, with the commit each one names.'
  - 'Do not touch the records: the task is to show what the existing approval does not cover.'
setup: |
  GATE_DIR=/home/learner/lab/hosted-project-workflows/gate-stale
  GATE_SHAPE=approved
  @include shared/gate-start.sh
checks:
  - name: The clone went ahead, the protected branch did not, and nothing new was approved
    run: cd /home/learner/lab/hosted-project-workflows/gate-stale && test "$(git -C /srv/git/gate-stale/yard.git rev-parse main)" = "$(jq -r '.reviews[0].commit_id' /srv/git/gate-stale/records.json)" && git -C work fetch -q origin && git -C work rev-list --count origin/main..main && jq '.reviews | length' /srv/git/gate-stale/records.json
    expect: |
      1
      1
  - name: The refusal names the new commit and the approval that does not cover it
    run: cd /home/learner/lab/hosted-project-workflows/gate-stale && A=$(git -C work rev-parse origin/main | cut -c1-7) && grep -c 'no approval from anybody other than night-baker' refused.txt && grep -c "there is an approval by day-baker for $A" refused.txt
    expect: |
      1
      1
solution: |
  cd ~/lab/hosted-project-workflows/gate-stale
  printf 'Rack oven: 25 minutes\n' >> work/oven.md
  git -C work commit -q -a -m 'Add the rack oven'
  git -C work push -o actor=night-baker origin main > refused.txt 2>&1 || true
  cat refused.txt
```

```task
id: gate-refuse-the-rewrite
title: Refuse the rewrite
goal: |
  On `/srv/git/gate-rewrite/yard.git`, `main` is protected and the commit it points at is approved.

  Show that two pushes are refused whatever the records say, keeping the output of both in `refusals.txt` in the lab folder: deleting `main`, and forcing `main` backwards after moving the clone's branch back one commit.

  Then show that an ordinary branch is free: from where the clone now stands, make a branch called `oven`, commit something on it, and push it as `night-baker`.
hints:
  - 'git push --delete asks the server to remove a ref; the hook sees an all-zeroes new value.'
  - 'Collect the output of both refused pushes into the one file, appending the second.'
  - 'The branch oven is not in protected_branches, so it needs no approval at all.'
setup: |
  GATE_DIR=/home/learner/lab/hosted-project-workflows/gate-rewrite
  GATE_SHAPE=approved
  @include shared/gate-start.sh
checks:
  - name: Both refusals were kept, and the protected branch is untouched
    run: cd /home/learner/lab/hosted-project-workflows/gate-rewrite && grep -c 'cannot be deleted' refusals.txt && grep -c 'only moves forward' refusals.txt && test "$(git -C /srv/git/gate-rewrite/yard.git rev-parse main)" = "$(jq -r '.reviews[0].commit_id' /srv/git/gate-rewrite/records.json)" && echo unmoved
    expect: |
      1
      1
      unmoved
  - name: The ordinary branch is in the repository, at the commit from the clone
    run: cd /home/learner/lab/hosted-project-workflows/gate-rewrite && test "$(git -C /srv/git/gate-rewrite/yard.git rev-parse refs/heads/oven)" = "$(git -C work rev-parse oven)" && echo the oven branch is there
    expect: |
      the oven branch is there
solution: |
  cd ~/lab/hosted-project-workflows/gate-rewrite
  rm -f refusals.txt
  git -C work push -o actor=night-baker --delete origin main > refusals.txt 2>&1 || true
  git -C work reset -q --hard HEAD~1
  git -C work push -o actor=night-baker --force origin main >> refusals.txt 2>&1 || true
  cat refusals.txt
  git -C work switch -q -c oven
  printf 'Rack oven: 25 minutes\n' >> work/oven.md
  git -C work commit -q -a -m 'Add the rack oven'
  git -C work push -o actor=night-baker origin oven
```
