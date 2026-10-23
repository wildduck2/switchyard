---
id: set-up-the-repository
title: "Set up the repository"
summary: "The capstone needs somewhere to push, and a place that accepts anything is not a project. This lesson builds a bare origin whose `pre-receive` hook decides what the project takes: contributions in their owner's namespace, each carrying a valid proposal, and a `main` that moves only by merging something the origin has already accepted. Then it tries to break every rule, watches a refused push leave nothing behind — not even a line in the log — and finds the one shape of change the policy lets through."
minutes: 120
objectives:
  - "Create a bare repository and say exactly what it has instead of a work tree"
  - "Read a `pre-receive` hook's input: one line per ref, the old and new values, and what the all-zero value means"
  - "Put four project rules on the receiving side, so a rule is a property of the repository rather than an agreement between people"
  - "Read a file out of a pushed commit in a repository that has nowhere to check it out"
  - "Watch a refused push leave nothing behind, and make the log tell the truth about it"
  - "See why `git push --dry-run` cannot tell you whether a push will be accepted"
  - "Refuse every shape of change to `main` except the one this project wants"
  - "Integrate an accepted contribution and watch the same policy let it through"
sources:
  - title: "git init"
    url: https://git-scm.com/docs/git-init
  - title: "githooks"
    url: https://git-scm.com/docs/githooks
  - title: "git receive-pack"
    url: https://git-scm.com/docs/git-receive-pack
  - title: "git push"
    url: https://git-scm.com/docs/git-push
resources:
  - title: "Pro Git: an example Git-enforced policy"
    url: https://git-scm.com/book/en/v2/Customizing-Git-An-Example-Git-Enforced-Policy
    kind: docs
    note: "The chapter this lab's hook is descended from. Its policy is written in Ruby and checks different things; the shape — read stdin, decide, exit non-zero — is the same one."
  - title: "Pro Git: setting up the server"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-Setting-Up-the-Server
    kind: docs
    note: "What turns the bare repository in this lab into one people can reach over SSH, and where the identity this lab's hook cannot see would come from."
  - title: "GitHub: about protected branches"
    url: https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches
    kind: reference
    note: "The hosted name for most of the rules this lesson writes by hand. Worth reading beside the hook to see which of its settings are the same idea and which have no local equivalent."
---

Seven lessons from here the capstone will have a signed release of this project, deployed from a digest, audited back to the commit it came from, destroyed and recovered. All of that needs a place the project lives — not a working copy on somebody's laptop, but the repository everyone pushes at and nobody works in.

That place is going to accept pushes from more than one person, and the first thing to decide about it is what it will refuse. A repository that accepts anything is not a project; it is a shared directory with history. The rules you want are familiar: work goes on branches named for the person doing it, every change arrives with something describing it, and the main line never loses a commit. On a hosting service those are checkboxes in a settings page. Here they are a shell script, and writing them that way is the point of this lesson: you find out what a rule actually has to check, in what order, with what information, and what happens to a push that breaks one.

The lab is three directories. `origin.git` is the project, bare and policed. `day` and `ash` are clones of it — the maintainer and a contributor — which is how a project with two people looks when both of them are on one machine.

## A repository with no working copy

```console runnable
$ /bin/ls
ash
day
origin.git

$ /bin/ls origin.git
HEAD
config
description
hooks
info
objects
policy.log
refs

$ cat origin.git/HEAD; git -C origin.git config list --local; git -C origin.git rev-parse --is-bare-repository
ref: refs/heads/main
core.repositoryformatversion=0
core.filemode=true
core.bare=true
true

$ git -C origin.git status
fatal: this operation must be run in a work tree

$ git -C origin.git log --oneline main; git -C origin.git ls-tree -r --name-only main
1b65a11 feat: the app, its Dockerfile and the rules for contributing to it
Dockerfile
docs/CONTRIBUTING.md
proposals/day-project.json
src/health.html
src/index.html.in
tools/proposals.sh
tools/propose.sh

$ wc -l origin.git/hooks/*; wc -l < origin.git/policy.log
  16 origin.git/hooks/post-receive
  67 origin.git/hooks/pre-receive
  25 origin.git/hooks/validate-proposal.py
 108 total
0
```

Everything about `origin.git` follows from the one thing it does not have.

The top level holds what a normal repository keeps inside `.git`: `HEAD`, `config`, `objects`, `refs`, `hooks`, `info`, `description`. There is no `.git` directory because there is nothing for it to hide from — nothing else is here. `git init --bare` is exactly this: the administrative half of a repository and none of the other half.

`HEAD` says `ref: refs/heads/main`. In a clone that line tells you which branch is checked out; here nothing is checked out, so it means something else — it is the branch a fresh clone of this repository will land on, and the branch `git` reports as the default. `git init -q --bare -b main` is what set it; without `-b`, the value comes from `init.defaultBranch`.

`config` has three entries and the third is the one that matters. `core.bare=true` is not a label; it is the switch every command consults. It is why `git -C origin.git status` fails with *this operation must be run in a work tree* rather than printing something unhelpful, and `git -C origin.git rev-parse --is-bare-repository` answers the same question in one word for scripts. Set `core.bare` to false in a repository with no work tree and commands start trying to find one.

What a bare repository does have is all of the history, which `git log` and `git ls-tree` read happily — reading objects never needed a work tree. The seven paths listed by `git ls-tree -r --name-only main` are this project: an HTML template with two placeholders, a health page, a `Dockerfile` that fills the placeholders in at build time, two tools, and `docs/CONTRIBUTING.md`. A later lesson builds that `Dockerfile`; this one is about the last file.

And it has hooks. The three in `origin.git/hooks` total 108 lines and they are the whole policy. Note what is not there: the `.sample` files `git init` normally leaves behind, removed when the lab was built so the directory listing is only the hooks that run. A hook runs because it is executable and named exactly right; a file named `pre-receive.sample` is inert no matter what is in it.

`policy.log` is zero lines long. By the end of this lesson it will have twelve.

## The rules, written down for people

```console runnable
$ cat ash/docs/CONTRIBUTING.md
# Contributing

Four rules, enforced by the origin's `pre-receive` hook rather than by trust:

1. Work lives under `contrib/<your name>/<topic>`, and `<your name>` is the local part of the
   email on the branch tip. Nothing else under `refs/heads` is accepted.
2. Every contribution branch carries its proposal: `proposals/<name>-<topic>.json`, valid JSON,
   with `id`, `title`, `author`, `base` and `branch` filled in, naming the branch it is pushed to
   and a base of `main`.
3. `main` moves forward only, is never deleted, and advances only by merging a branch this origin
   has already accepted.
4. A rejected push changes nothing. The whole push is accepted or none of it is.

`tools/propose.sh <topic> "<title>"` starts a contribution that satisfies rules 1 and 2.
`tools/proposals.sh` reads every contribution offered to the origin.
```

Four rules in English, for the person about to contribute. The fourth is a promise about the other three: breaking a rule costs you nothing but a refusal, because a refused push does not half-happen.

A `CONTRIBUTING.md` on its own is a convention — it works exactly as far as people read it and remember it. What makes these four rules different is that the same repository that serves the file also enforces it, and the next two sections are that enforcement.

## The policy, written down for the computer

```console runnable
$ cat origin.git/hooks/pre-receive
#!/bin/sh
# pre-receive — one decision for the whole push: all of these refs, or none of them
set -u
zero=0000000000000000000000000000000000000000
ref=?
nl='
'
# Accepted refs are logged only once the whole push has been accepted, because a log that
# records an accept for a ref the push never created is a log that lies.
accepted=""

stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }

reject() {
	printf 'policy: %s\n' "$1" >&2
	printf '%s reject %s %s\n' "$(stamp)" "$ref" "$1" >> policy.log
	exit 1
}

note() { accepted="$accepted$(stamp) accept $1$nl"; }

while read -r old new ref; do
	case "$ref" in
	refs/heads/main)
		if [ "$new" = "$zero" ]; then
			reject "main is not deletable"
		fi
		if [ "$old" != "$zero" ] && ! git merge-base --is-ancestor "$old" "$new"; then
			reject "main moves forward only; this push would discard $(git rev-parse --short=12 "$old")"
		fi
		p2=$(git rev-parse --verify --quiet "$new^2" || true)
		if [ -z "$p2" ]; then
			reject "main advances by merging a contribution, and $(git rev-parse --short=12 "$new") is not a merge"
		fi
		short=$(git rev-parse --short=12 "$p2")
		if ! grep -q "accept refs/heads/contrib/.* $short " policy.log 2> /dev/null; then
			reject "the branch merged into main was never accepted here: $short"
		fi
		note "$ref $(git rev-parse --short=12 "$new") integrated"
		;;
	refs/heads/contrib/*/*)
		if [ "$new" = "$zero" ]; then
			note "$ref deleted"
			continue
		fi
		rest=${ref#refs/heads/contrib/}
		name=$(echo "$rest" | cut -d/ -f1)
		topic=$(echo "$rest" | cut -d/ -f2- | tr / -)
		who=$(git log -1 --format=%ae "$new")
		if [ "${who%@*}" != "$name" ]; then
			reject "contrib/$name is $name's namespace and the tip commit is by $who"
		fi
		f="proposals/$name-$topic.json"
		if ! git cat-file -e "$new:$f" 2> /dev/null; then
			reject "there is no $f on this branch; see docs/CONTRIBUTING.md"
		fi
		id=$(git cat-file -p "$new:$f" | python3 -I hooks/validate-proposal.py "${ref#refs/heads/}" 2>&1) || reject "$f $id"
		note "$ref $(git rev-parse --short=12 "$new") $id"
		printf 'policy: %s accepted as %s\n' "$ref" "$id" >&2
		;;
	*)
		reject "$ref is not a ref this project accepts; contributions live under refs/heads/contrib/<name>/<topic>"
		;;
	esac
done

printf '%s' "$accepted" >> policy.log
```

Sixty-seven lines, and the shape is worth naming before the details. `git push` does not write to the origin's refs itself; it hands the pack and a list of ref updates to `git receive-pack` running on the other side, and `receive-pack` runs this hook before it touches anything. Three facts follow from that, and they are the whole mechanism:

- **The hook reads the push on stdin**, one line per ref, each line `<old> <new> <ref>` — which is why the body is a `while read -r old new ref` loop and why one invocation sees the entire push rather than one ref at a time. (There is a per-ref hook too, `update`, which cannot see the rest of the push, and [[hooks-and-policy]] has the full set. The choice between them is the choice between judging refs individually and judging a push as a whole.)
- **The hook's working directory is the repository.** That is why `policy.log` and `hooks/validate-proposal.py` are written as bare relative paths and find themselves, and why `git` commands inside the hook operate on the origin without being told where it is.
- **Exit non-zero and the push is refused** — all of it. That is rule 4, and it is not something this hook arranges; it is what `receive-pack` does with a failing `pre-receive`.

Then there is how a refusal gets back to the person who typed `git push`. Anything the hook writes to stderr is sent to the client and printed there with a `remote: ` prefix. That is the only channel: a refusal the hook does not print is a refusal nobody can act on, so every path through `reject` prints a sentence naming the rule and the thing that broke it.

The two values at the start of each line are what tell the rules apart. `$old` is where the ref is now and `$new` is where the push wants it; the all-zero value in `$old` means the ref does not exist yet, so this is a create, and in `$new` it means the push is a delete. The hook compares `$new` against `$zero` to catch `git push origin :main` and compares `$old` against it before testing fast-forwardness, because a brand-new branch has no old commit to be an ancestor of.

The `main` arm is three refusals and an accept:

- Deleting it is refused on the zero value alone.
- `git merge-base --is-ancestor "$old" "$new"` is the fast-forward test, and it is a test about ancestry rather than about dates or counts: it succeeds when the old tip is somewhere in the new tip's history, which is exactly the condition for *no commit currently on main stops being on main*. When it fails the message names the commit that would have been dropped, because that is the fact the pusher needs and the one `git` itself will not tell them.
- `git rev-parse --verify --quiet "$new^2"` asks whether the new tip has a second parent — whether it is a merge. The `--quiet` keeps the failure silent and the `|| true` keeps `set -u` from inheriting a failing status, so an empty `$p2` is simply the answer *no*.
- And the last test is the interesting one: the second parent's short name must appear in an `accept` line for a `contrib/` ref already in `policy.log`. That rule says *main advances only by merging something this repository has already agreed to take*, and it is enforceable only because the hook keeps its own record. A policy with no memory can check the shape of a change; it cannot check the history of one.

The `contrib/*/*` arm checks three things in order, and the order is chosen so each message can be specific. Who the branch belongs to, then whether the proposal exists, then whether the proposal is any good:

- `git log -1 --format=%ae "$new"` reads the author email of the tip commit, and `${who%@*}` strips the domain. Compare that local part against the namespace in the ref and you have the ownership rule. **Be honest about what this is worth.** The author email is a field the pusher types; a contributor who wants to push into somebody else's namespace can set `user.email` and nothing in this hook will notice. On a real server the namespace is checked against the authenticated connection — the SSH key that opened it, or the account the HTTPS request carried — and the commit's own fields are never the identity. This lab has no authentication at all, because a push to a path on the same machine is a program running as you. The rule is here to show where the check goes and what shape it has; the thing it compares against is the part a real deployment replaces.
- `git cat-file -e "$new:$f"` is existence without checkout. The syntax `<commit>:<path>` names a blob inside a tree; `-e` exits zero if the object is there and non-zero if it is not, printing nothing either way. In a bare repository this is not a convenience, it is the only option — there is no work tree to check `$new` out into, and a hook that wanted one would have to make a temporary directory and pay for a checkout on every push.
- `git cat-file -p "$new:$f"` then prints that blob to stdout, piped into the validator. The hook captures the validator's output into `$id` and uses it two ways: as the proposal's id when the validator succeeds, and as the explanation when it fails. That is the `|| reject "$f $id"` line, and it is why the validator prints its complaint on stdout rather than stderr.

Anything that is neither `main` nor `contrib/<name>/<topic>` falls to the `*)` arm and is refused with a sentence that says where contributions do go. A default of *refuse and explain* is the only safe one: every ref name nobody thought about arrives here, including tags, including `refs/notes/*`, including whatever a tool invents next year.

One line near the top of the hook is there for a bug this lab had before you saw it. `accepted=""` collects the accept lines in a variable, and the single `printf` after the loop is the only thing that writes them. The first version appended each accept to `policy.log` as it was decided — and then a push whose second ref broke a rule left behind an `accept` line for a ref that was never created, because `reject` exits the whole script. The log claimed something had been accepted that did not exist. A log that can say that is worse than no log, since the policy reads its own log to decide what `main` may merge. Accepts are decided inside the loop and recorded after it, once nothing can still fail. Rejections are written immediately, which is safe for the opposite reason: the push is over.

(The `ref=?` assignment above the functions is defensive. Under `set -u` a `reject` called before the loop ever ran would fail on an unset `$ref` and report a shell error instead of a policy refusal, so the variable is given a value that could never be a real ref name.)

## The validator, and what the origin says afterwards

```console runnable
$ cat origin.git/hooks/validate-proposal.py
# validate-proposal.py — read a proposal on stdin, print its id or say what is wrong with it
import json
import sys

ref = sys.argv[1]
raw = sys.stdin.read()
try:
    p = json.loads(raw)
except json.JSONDecodeError as e:
    print("is not valid JSON (%s at line %d column %d)" % (e.msg, e.lineno, e.colno))
    sys.exit(1)
if not isinstance(p, dict):
    print("is valid JSON but not an object")
    sys.exit(1)
missing = [k for k in ("id", "title", "author", "base", "branch") if not p.get(k)]
if missing:
    print("is missing " + ", ".join(missing))
    sys.exit(1)
if p["branch"] != ref:
    print("names the branch %s and arrived on %s" % (p["branch"], ref))
    sys.exit(1)
if p["base"] != "main":
    print("proposes a base of %s; this project integrates into main" % p["base"])
    sys.exit(1)
print(p["id"])

$ cat origin.git/hooks/post-receive
#!/bin/sh
# post-receive — the push has happened; say what the maintainer can do about it
set -u
while read -r old new ref; do
	case "$ref" in
	refs/heads/contrib/*)
		if [ "$new" != "0000000000000000000000000000000000000000" ]; then
			printf 'origin: %s is offered; the maintainer sees it with tools/proposals.sh\n' \
				"${ref#refs/heads/}" >&2
		fi
		;;
	refs/heads/main)
		printf 'origin: main is now %s\n' "$(git rev-parse --short=12 "$new")" >&2
		;;
	esac
done
```

The validator is twenty-five lines of Python and it exists because validating JSON in shell is a bad idea. It reads the proposal on stdin, and every exit path prints exactly one line: either the proposal's id, or a sentence that finishes the phrase *this file …*. The hook pastes the filename on the front, which is why none of these sentences starts with a subject.

The checks in order: `json.loads` with `JSONDecodeError` caught, so a typo gets a message with the parser's own line and column rather than a traceback; a type check, because `[1, 2]` is valid JSON and not a proposal; the five required fields, collected with `not p.get(k)` so a key that is present but empty counts as missing, and all of them reported at once rather than one per push; the branch the proposal names against the branch it arrived on; and the base. The last two are the ones that catch copied files — a proposal duplicated from another branch is valid JSON with every field filled in, and it is still wrong.

`post-receive` runs after the refs have moved and cannot refuse anything; its exit status is ignored. That makes it the place for everything that follows from a successful push rather than everything that gates one — in this project, telling the contributor the maintainer has a way to see their work, and telling anyone watching where `main` now points. On a hosting service this is the hook that would notify a chat channel or start a build. Here it is two `printf` lines, and like `pre-receive` it talks to the pusher through stderr.

## A contribution in the shape the project accepts

```console runnable
$ cd ash; cat tools/propose.sh
#!/bin/sh
# propose.sh — start a contribution in the shape this project accepts
set -e
topic=${1:?propose.sh needs a topic}
title=${2:?propose.sh needs a title}
who=$(git config get user.email)
name=${who%@*}
b="contrib/$name/$topic"
if ! git switch -q "$b" 2> /dev/null; then
	git switch -q -c "$b"
fi
mkdir -p proposals
f="proposals/$name-$(echo "$topic" | tr / -).json"
cat > "$f" <<JSON
{
  "id": "p-$name-$topic",
  "title": "$title",
  "author": "$who",
  "base": "main",
  "branch": "$b",
  "risk": "low"
}
JSON
printf 'wrote %s on %s\n' "$f" "$b"

$ sh tools/propose.sh health-endpoint "Serve a health endpoint the deployment can probe"
wrote proposals/ash-health-endpoint.json on contrib/ash/health-endpoint

$ cat proposals/ash-health-endpoint.json; git status --short --branch
{
  "id": "p-ash-health-endpoint",
  "title": "Serve a health endpoint the deployment can probe",
  "author": "ash@yard.example",
  "base": "main",
  "branch": "contrib/ash/health-endpoint",
  "risk": "low"
}
## contrib/ash/health-endpoint
?? proposals/ash-health-endpoint.json
```

`propose.sh` is twenty-four lines of defaults. It reads the contributor's own `user.email` with `git config get` — the modern spelling of `git config --get`, which in a clone of this project comes from the local config — takes the part before the `@` as the namespace, and switches to `contrib/<name>/<topic>`, creating the branch if it is not there and reusing it if it is. Then it writes the proposal, with the id derived from the same two pieces, and prints the file and the branch.

Three things are deliberate about it. The id is derived rather than chosen, so the same contribution has the same id every time anyone regenerates the file — later lessons attach pipeline results and review records to that id, and an id that changed on every run would attach them to nothing. The filename replaces `/` with `-`, because a topic may have a slash in it and a path may not have a directory that nobody created. And the file is written and nothing is committed: `git status --short --branch` shows the new branch and the proposal as untracked, because deciding what goes into the commit is not a script's business.

Note what `propose.sh` gives the contributor: a branch and a file that satisfy rules 1 and 2 *by construction*. That is the shape to copy when you write policy for other people. The rules live on the server where they cannot be skipped, and a tool in the repository makes the compliant thing the easy thing — not because the tool is trusted, but because nobody should have to read a hook to know what to name a branch.

## The push the origin accepts

```console runnable
$ printf "ok\n" > src/health.html; git add -A; git commit -q -m "feat: a health endpoint the deployment can probe"; git push origin HEAD
remote: policy: refs/heads/contrib/ash/health-endpoint accepted as p-ash-health-endpoint        
remote: origin: contrib/ash/health-endpoint is offered; the maintainer sees it with tools/proposals.sh        
To /home/learner/lab/capstone/receiving/origin.git
 * [new branch]      HEAD -> contrib/ash/health-endpoint

$ git ls-remote origin "refs/heads/*"
88b11d3126dd0ead32802601d4d356f60cd1e081	refs/heads/contrib/ash/health-endpoint
1b65a11c88ac90d6d0018181cbe9febc194d5fef	refs/heads/main

$ cat ../origin.git/policy.log
2026-10-21T16:51:04Z accept refs/heads/contrib/ash/health-endpoint 88b11d3126dd p-ash-health-endpoint
```

The contribution is the health page the deployment will probe, the proposal, and one commit. The push prints four lines and all four are worth reading.

The first two are the hooks talking, prefixed with `remote: ` and padded with trailing spaces — the padding is `git` overwriting its own progress output on that line, not something the hook sent. `policy:` is `pre-receive` saying what it accepted the ref as; `origin:` is `post-receive`, after the ref has moved. Then `git`'s own two lines: where it pushed, and `* [new branch]`, which is how a create is reported.

`git ls-remote origin "refs/heads/*"` asks the origin what refs it actually has — a question that goes over the wire to the other side and reads nothing local. That distinction matters once pushes start being refused: a rejected push leaves your local branches and your `refs/remotes/origin/*` exactly as they were, so the only honest way to find out what the origin holds is to ask it. Two refs: the contribution, and `main` where it was.

And `policy.log` has its first line: a timestamp, the word `accept`, the ref, the tip in twelve characters, and the id. That is the record the `main` rule will read later, which is why the short name is in it.

## The dry run that cannot tell you anything

```console runnable
$ git switch -q -c feature/whatever; git push --dry-run origin HEAD
To /home/learner/lab/capstone/receiving/origin.git
 * [new branch]      HEAD -> feature/whatever

$ git ls-remote origin "refs/heads/feature/*"; echo "[no refs above]"
[no refs above]
```

This is the most useful surprise in the lesson. `feature/whatever` is a branch name the policy refuses outright — the next block proves it — and `git push --dry-run` reports `* [new branch] HEAD -> feature/whatever` and exits zero.

`--dry-run` answers *what would git ask the other side to do*, and nothing more. The hook never ran; `ls-remote` confirms no `refs/heads/feature/*` exists. For the things a dry run was built for — which refs match your refspec, which updates are creates, which are fast-forwards, what your push would send — it is accurate and worth using. For *will this be accepted*, it is worthless, and the only way to find out is to push and read the refusal.

That is not a defect in `--dry-run`; it is a consequence of where the policy lives. Any check that runs on the receiving side is invisible to a client that has not contacted the receiving side. Hosted services hit the same wall from the other direction: a branch protection rule you cannot see from the command line is the reason a push you were sure about comes back refused. The local answer is the same as the hosted one — put the rules where contributors can read them, as `docs/CONTRIBUTING.md` does, and make the refusals say which rule and why.

## Six ways to be refused

Each of these pushes breaks exactly one rule, and the refusal names it.

A ref outside the two namespaces:

```console runnable
$ git push origin HEAD
remote: policy: refs/heads/feature/whatever is not a ref this project accepts; contributions live under refs/heads/contrib/<name>/<topic>        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] HEAD -> feature/whatever (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'
```

The ref name itself is the whole reason. Nothing in the commit was looked at.

Somebody else's namespace, by renaming the branch and renaming the file to match:

```console runnable
$ git switch -q -c contrib/ash/sneaky main; sh tools/propose.sh sneaky "A contribution in another namespace"; git add -A; git commit -q -m "feat: a contribution in another namespace"
wrote proposals/ash-sneaky.json on contrib/ash/sneaky

$ git branch -q -m contrib/ash/sneaky contrib/day/sneaky; git mv proposals/ash-sneaky.json proposals/day-sneaky.json; sed -i "s|contrib/ash/sneaky|contrib/day/sneaky|" proposals/day-sneaky.json; git commit -q -am "chore: name the branch the proposal is on"

$ cat proposals/day-sneaky.json
{
  "id": "p-ash-sneaky",
  "title": "A contribution in another namespace",
  "author": "ash@yard.example",
  "base": "main",
  "branch": "contrib/day/sneaky",
  "risk": "low"
}

$ git push origin HEAD
remote: policy: contrib/day is day's namespace and the tip commit is by ash@yard.example        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] HEAD -> contrib/day/sneaky (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'
```

This one is constructed carefully, because getting the *wrong* refusal would have proved nothing. The branch is renamed to `contrib/day/sneaky`, the proposal is renamed to `proposals/day-sneaky.json`, the `branch` field inside it is rewritten to match, and all of that is committed — so rules 2's existence check and the validator's branch check both pass, and the only rule left to break is ownership. The refusal is the ownership one: `contrib/day is day's namespace and the tip commit is by ash@yard.example`. Note that `"id": "p-ash-sneaky"` in the file is not what gave it away; the hook never compares the id to anything.

A proposal that is not valid JSON:

```console runnable
$ git switch -q -c contrib/ash/broken-json main; sh tools/propose.sh broken-json "A proposal with a typo in it" > /dev/null; sed -i "s|\"risk\": \"low\"|\"risk\" \"low\"|" proposals/ash-broken-json.json; git add -A; git commit -q -m "feat: a proposal with a typo in it"

$ sed -n "6,8p" proposals/ash-broken-json.json
  "branch": "contrib/ash/broken-json",
  "risk" "low"
}

$ git push origin HEAD
remote: policy: proposals/ash-broken-json.json is not valid JSON (Expecting ':' delimiter at line 7 column 10)        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] HEAD -> contrib/ash/broken-json (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'
```

A missing colon, three lines from the end. The message is the Python parser's own: *Expecting ':' delimiter at line 7 column 10*. A policy that caught the exception and said *invalid JSON* would be technically correct and would cost the contributor a few minutes every time.

A proposal missing a field:

```console runnable
$ git switch -q -c contrib/ash/missing-field main; sh tools/propose.sh missing-field "A proposal with no title" > /dev/null; sed -i "/\"title\"/d" proposals/ash-missing-field.json; git add -A; git commit -q -m "feat: a proposal with no title"; git push origin HEAD
remote: policy: proposals/ash-missing-field.json is missing title        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] HEAD -> contrib/ash/missing-field (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'
```

The `sed` deleted the `title` line, and `is missing title` is the whole complaint. Delete two fields and the message names both — the validator collects them before reporting, so this costs one push to fix rather than one push per field.

A proposal that names a different branch:

```console runnable
$ git switch -q -c contrib/ash/wrong-branch main; sh tools/propose.sh wrong-branch "A proposal that names another branch" > /dev/null; sed -i "s|contrib/ash/wrong-branch|contrib/ash/health-endpoint|" proposals/ash-wrong-branch.json; git add -A; git commit -q -m "feat: a proposal that names another branch"; git push origin HEAD
remote: policy: proposals/ash-wrong-branch.json names the branch contrib/ash/health-endpoint and arrived on contrib/ash/wrong-branch        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] HEAD -> contrib/ash/wrong-branch (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'
```

Valid JSON, all five fields present, and still refused: the file says `contrib/ash/health-endpoint` and arrived on `contrib/ash/wrong-branch`. This is the copied-file case, and it is the check that makes the proposal mean something — without it, any branch could carry any other branch's paperwork.

A branch with no proposal at all:

```console runnable
$ git switch -q -c contrib/ash/no-proposal main; printf "nothing\n" > src/nothing.txt; git add -A; git commit -q -m "feat: a branch with no proposal"; git push origin HEAD
remote: policy: there is no proposals/ash-no-proposal.json on this branch; see docs/CONTRIBUTING.md        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] HEAD -> contrib/ash/no-proposal (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'
```

The message names the file the hook looked for and points at the document that explains it. There is no guessing involved on either side: the path is derived from the ref name by the same rule `propose.sh` uses.

## All of it or none of it

```console runnable
$ git switch -q -c contrib/ash/second main; sh tools/propose.sh second "A second contribution" > /dev/null; git add -A; git commit -q -m "feat: a second contribution"

$ git push origin contrib/ash/second feature/whatever
remote: policy: refs/heads/contrib/ash/second accepted as p-ash-second        
remote: policy: refs/heads/feature/whatever is not a ref this project accepts; contributions live under refs/heads/contrib/<name>/<topic>        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] contrib/ash/second -> contrib/ash/second (pre-receive hook declined)
 ! [remote rejected] feature/whatever -> feature/whatever (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'

$ git ls-remote origin "refs/heads/contrib/*"
88b11d3126dd0ead32802601d4d356f60cd1e081	refs/heads/contrib/ash/health-endpoint

$ grep -c "contrib/ash/second" ../origin.git/policy.log
0
```

One `git push` with two refspecs. The first ref is a perfectly good contribution; the second is the branch the policy refuses. The hook prints an accept for one and a refusal for the other, and then **both** refs come back `! [remote rejected]` — including the one it had just accepted.

That is rule 4, and it is `receive-pack`'s behaviour rather than this hook's: a `pre-receive` that exits non-zero stops the entire push, whatever it had decided about the other refs. (`git push --atomic` is a different, narrower promise about the ref-update stage after the hooks have run; here nothing reaches that stage at all.) `ls-remote` shows one `contrib/` ref on the origin — the one from earlier — so `contrib/ash/second` is genuinely not there.

And `grep -c` finds zero mentions of it in `policy.log`. That zero is the fix described earlier, measured: the accept was decided, the push then failed, and because accepts are only written after the loop, nothing was recorded. The log and the origin agree. Had they disagreed, the `main` rule would later have been willing to merge a branch that does not exist.

## `main` is not a branch you push to

```console runnable
$ git switch -q main; printf "\nThe app answers on / and on /health.\n" >> docs/CONTRIBUTING.md; git commit -q -am "docs: say what the app answers on"; git push origin main
remote: policy: main advances by merging a contribution, and 9536a393546d is not a merge        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'

$ git switch -q -c rewritten main; git commit -q --amend -m "docs: say what the app answers on, reworded"; git push --force origin HEAD:main
remote: policy: main advances by merging a contribution, and 702dfcd04eb7 is not a merge        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] HEAD -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'

$ git push origin :main
remote: policy: main is not deletable        
To /home/learner/lab/capstone/receiving/origin.git
 ! [remote rejected] main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/receiving/origin.git'
```

Three attempts, three refusals, and together they close off every shape of change except one.

The first is an ordinary commit on `main`, pushed as a fast-forward. This is the normal, polite, correct-looking thing to do in a repository with no policy, and it is refused: `main advances by merging a contribution, and 9536a393546d is not a merge`. The commit was fine. Where it was going was not.

The second rewrites that commit — `git commit --amend` on a branch pointing at it, then `git push --force` at `main` — and gets refused for the same reason, which is the interesting part. The fast-forward rule was never reached; the merge rule caught it first. A force push that *was* a merge would have been stopped by the ancestry test instead, with the message naming the commit it would have discarded. Either way `--force` buys nothing here. Force is a client-side word, and the client is not the one deciding.

The third deletes `main`, and the zero value in `$new` is caught before anything else. `! [remote rejected] main` with no arrow, because a delete has no source.

What survives all three is the one case the policy wants: a merge commit, whose second parent is a `contrib/` branch already accepted here, applied on top of the current tip. That is not three arbitrary conditions — it is one requirement stated three ways, which is what a branch protection rule on a hosting service is too.

## What the maintainer sees

```console runnable
$ cd ../day; cat tools/proposals.sh
#!/bin/sh
# proposals.sh — every contribution offered to the origin, read without checking any of them out
set -e
git fetch -q --prune origin
git for-each-ref --format='%(refname)' refs/remotes/origin/contrib | while read -r r; do
	b=${r#refs/remotes/origin/}
	name=$(echo "$b" | cut -d/ -f2)
	topic=$(echo "$b" | cut -d/ -f3- | tr / -)
	f="proposals/$name-$topic.json"
	printf '%s  %s\n' "$(git rev-parse --short=12 "$r")" "$b"
	if git cat-file -e "$r:$f" 2> /dev/null; then
		git cat-file -p "$r:$f" | python3 -I -c 'import json, sys
p = json.load(sys.stdin)
print("  %s  %s  by %s" % (p["id"], p["title"], p["author"]))'
	else
		printf '  no %s on this branch\n' "$f"
	fi
done

$ sh tools/proposals.sh
88b11d3126dd  contrib/ash/health-endpoint
  p-ash-health-endpoint  Serve a health endpoint the deployment can probe  by ash@yard.example

$ git show origin/contrib/ash/health-endpoint:proposals/ash-health-endpoint.json
{
  "id": "p-ash-health-endpoint",
  "title": "Serve a health endpoint the deployment can probe",
  "author": "ash@yard.example",
  "base": "main",
  "branch": "contrib/ash/health-endpoint",
  "risk": "low"
}

$ git -C ../origin.git for-each-ref --format="%(objectname:short=12)  %(refname)"
88b11d3126dd  refs/heads/contrib/ash/health-endpoint
1b65a11c88ac  refs/heads/main
```

`proposals.sh` is the maintainer's inbox and it checks nothing out. One `git fetch --prune` brings the contribution refs into `refs/remotes/origin/contrib/*`, `git for-each-ref` walks them, and for each one the same `<ref>:<path>` syntax the hook used reads the proposal straight out of the object store and pipes it into three lines of Python. The output is one line of identity per contribution and one line of description, and the maintainer's work tree was never touched.

That is the pattern worth taking away from this lesson about reading other people's work: fetch, then read refs. A `git fetch` moves objects and remote-tracking refs and nothing else, as [[remotes-and-collaboration]] showed — no branch of yours changes, nothing is checked out, and `git status` is as clean after it as before. Checking out a contribution is a separate decision, made after reading it. `git show origin/contrib/ash/health-endpoint:proposals/ash-health-endpoint.json` is the same idea for one file.

The last command is the only one in the lesson that reads `origin.git` directly, and it is the maintainer's privilege of being on the same machine. `for-each-ref` with a format showing twelve characters of each object name says what the origin holds: the contribution, and `main` still where it started. In the remaining lessons this view is what the pipeline, the release and the audit all work from.

## The integration the policy allows

```console runnable
$ git switch -q main; git merge --no-ff -q -m "merge: p-ash-health-endpoint, a health endpoint for the deployment" origin/contrib/ash/health-endpoint; git log --oneline --graph -3
*   6edc180 merge: p-ash-health-endpoint, a health endpoint for the deployment
|\  
| * 88b11d3 feat: a health endpoint the deployment can probe
|/  
* 1b65a11 feat: the app, its Dockerfile and the rules for contributing to it

$ git rev-parse --short=12 HEAD^2; grep "contrib/ash/health-endpoint" ../origin.git/policy.log
88b11d3126dd
2026-10-21T16:51:04Z accept refs/heads/contrib/ash/health-endpoint 88b11d3126dd p-ash-health-endpoint
2026-10-21T16:51:04Z reject refs/heads/contrib/ash/wrong-branch proposals/ash-wrong-branch.json names the branch contrib/ash/health-endpoint and arrived on contrib/ash/wrong-branch

$ git push origin main
remote: origin: main is now 6edc180bf7de        
To /home/learner/lab/capstone/receiving/origin.git
   1b65a11..6edc180  main -> main

$ git -C ../origin.git log --oneline main
6edc180 merge: p-ash-health-endpoint, a health endpoint for the deployment
88b11d3 feat: a health endpoint the deployment can probe
1b65a11 feat: the app, its Dockerfile and the rules for contributing to it
```

`git merge --no-ff` is doing one specific job here. The contribution branches off the current `main` with nothing in between, so git's default would be a fast-forward — moving the branch pointer and creating no commit at all. That would produce a `main` tip with one parent, which rule 3 refuses. `--no-ff` forces the merge commit, and the graph shows it: a tip with two parents, the contribution on one side, the old tip underneath.

`git rev-parse --short=12 HEAD^2` reads the second parent — the contribution's tip — and the `grep` finds exactly that twelve-character string in an `accept` line for a `contrib/` ref. The merge satisfies the rule before it is pushed, and the pusher can check that themselves with two commands rather than discovering it in a refusal.

(The `grep` finds a second line too, the refusal of `contrib/ash/wrong-branch`, because that proposal named `contrib/ash/health-endpoint` and the branch name is in the message. The hook's own test is narrower — it matches `accept refs/heads/contrib/` followed by the short name followed by a space — so a refusal mentioning a branch cannot stand in for the acceptance of one.)

The push succeeds. `post-receive` says where `main` is now, `git` reports `1b65a11..6edc180  main -> main` — the two-dot form it uses for a fast-forward of a remote ref — and the origin's log holds three commits: the project, the contribution, and the merge that took it.

## The log at the end

```console runnable
$ cat ../origin.git/policy.log
2026-10-21T16:51:04Z accept refs/heads/contrib/ash/health-endpoint 88b11d3126dd p-ash-health-endpoint
2026-10-21T16:51:04Z reject refs/heads/feature/whatever refs/heads/feature/whatever is not a ref this project accepts; contributions live under refs/heads/contrib/<name>/<topic>
2026-10-21T16:51:04Z reject refs/heads/contrib/day/sneaky contrib/day is day's namespace and the tip commit is by ash@yard.example
2026-10-21T16:51:04Z reject refs/heads/contrib/ash/broken-json proposals/ash-broken-json.json is not valid JSON (Expecting ':' delimiter at line 7 column 10)
2026-10-21T16:51:04Z reject refs/heads/contrib/ash/missing-field proposals/ash-missing-field.json is missing title
2026-10-21T16:51:04Z reject refs/heads/contrib/ash/wrong-branch proposals/ash-wrong-branch.json names the branch contrib/ash/health-endpoint and arrived on contrib/ash/wrong-branch
2026-10-21T16:51:04Z reject refs/heads/contrib/ash/no-proposal there is no proposals/ash-no-proposal.json on this branch; see docs/CONTRIBUTING.md
2026-10-21T16:51:04Z reject refs/heads/feature/whatever refs/heads/feature/whatever is not a ref this project accepts; contributions live under refs/heads/contrib/<name>/<topic>
2026-10-21T16:51:04Z reject refs/heads/main main advances by merging a contribution, and 9536a393546d is not a merge
2026-10-21T16:51:04Z reject refs/heads/main main advances by merging a contribution, and 702dfcd04eb7 is not a merge
2026-10-21T16:51:04Z reject refs/heads/main main is not deletable
2026-10-21T16:51:05Z accept refs/heads/main 6edc180bf7de integrated

$ grep -c " accept " ../origin.git/policy.log; grep -c " reject " ../origin.git/policy.log
2
10
```

Twelve lines: two accepts and ten rejections, which is the lesson in one file. Every refusal says which rule and what broke it, every acceptance names the ref and the id it was accepted as, and nothing in here describes something that did not happen — `contrib/ash/second` appears nowhere, `feature/whatever` appears twice as a refusal and never as an accept, and the final line is `main` being integrated.

Two things about this file are worth being clear on, because later lessons depend on both. It is **append-only and local**: the hook writes to it and nothing else does, it lives inside `origin.git`, and it is not in any commit — which means it is not in any clone, and a lost origin loses it. A later lesson recovers an origin from a bundle and finds exactly that gap. And it is **load-bearing**, not decorative: the `main` rule reads it. A policy whose own records can be lost or edited is a policy with a hole in it, and the honest thing to do is know where the hole is rather than pretend the file is evidence. What makes a record evidence — a signature over it, a checksum of it, a copy somewhere else — is what [[signing-and-releases]] and the archiving lesson of [[delivery]] are about, and the capstone's last lesson audits this project with those tools.

For now the project exists, it accepts work in one shape, and it refuses everything else with a sentence. The next lesson gives it a pipeline: the same contribution, run through lint, test, build and scan with `act` and the workflow syntax of [[github-actions]], with the results bound to the commit they were produced from — so that the rule *main merges only what was accepted* can grow into *main merges only what was accepted and passed*.

## What to remember

- `git init --bare` makes a repository with the administrative half and no work tree. `core.bare=true` is the switch; `git status` fails, `git log` works, and `<commit>:<path>` is how you read a file.
- `pre-receive` gets the whole push on stdin as `<old> <new> <ref>` lines, runs with the repository as its working directory, talks to the pusher through stderr, and refuses everything in the push by exiting non-zero.
- The all-zero object name means *does not exist*: in the old position it is a create, in the new position it is a delete.
- `git merge-base --is-ancestor <old> <new>` is the fast-forward test. `git rev-parse --verify --quiet <new>^2` is the is-it-a-merge test.
- `git push --dry-run` never contacts the hook. It tells you what git would ask for, not what the far side would allow.
- A refused push changes nothing — and that has to include your log. Decide inside the loop, record after it.
- Identity on a real server comes from the authenticated connection, never from a commit's own author or committer field. A policy that checks the commit field is checking something the pusher typed.
- Put the rules where they cannot be skipped, and ship a tool that makes the compliant thing the easy thing.
## Tasks

```task
id: repo-offer-a-contribution
title: Offer a contribution the origin accepts
goal: |
  `~/lab/capstone/contributing` holds the same three directories as the lesson: a bare, policed `origin.git` and two clones. Nothing has been contributed to it yet.

  Working in `ash`, offer a contribution on the topic `readme`, titled `A README that says what the app is`. It is one commit: a `README.md` at the top of the tree, plus whatever the policy requires alongside it. Push it so the origin accepts it, and save both streams of that push to `push.txt` in the lab directory.

  `main` must be exactly where it started when you are done, and nothing may be refused along the way.
hints:
  - '`docs/CONTRIBUTING.md` is in the clone, and so is the tool it mentions.'
  - '`propose.sh` takes the topic and the title, and writes a file. It does not commit anything.'
  - 'The hook talks on stderr, so `> push.txt 2>&1` is what captures all four lines.'
checks:
  - name: The origin has the contribution branch
    run: 'cd /home/learner/lab/capstone/contributing && git -C origin.git for-each-ref --format="%(refname)" refs/heads/contrib/ash/readme'
    expect: "refs/heads/contrib/ash/readme"
  - name: The policy said what it accepted it as
    run: 'cd /home/learner/lab/capstone/contributing && grep -c "policy: refs/heads/contrib/ash/readme accepted as p-ash-readme" push.txt'
    expect: "1"
  - name: And the origin told the contributor the maintainer can see it
    run: 'cd /home/learner/lab/capstone/contributing && grep -c "origin: contrib/ash/readme is offered" push.txt'
    expect: "1"
  - name: The README is on the branch the origin holds
    run: 'cd /home/learner/lab/capstone/contributing && git -C origin.git cat-file -e refs/heads/contrib/ash/readme:README.md && echo there'
    expect: "there"
  - name: The proposal travelled with it, under the derived id
    run: 'cd /home/learner/lab/capstone/contributing && git -C origin.git cat-file -p refs/heads/contrib/ash/readme:proposals/ash-readme.json | grep -c "\"id\": \"p-ash-readme\""'
    expect: "1"
  - name: It names the branch it arrived on
    run: 'cd /home/learner/lab/capstone/contributing && git -C origin.git cat-file -p refs/heads/contrib/ash/readme:proposals/ash-readme.json | grep -c "\"branch\": \"contrib/ash/readme\""'
    expect: "1"
  - name: And a base of main
    run: 'cd /home/learner/lab/capstone/contributing && git -C origin.git cat-file -p refs/heads/contrib/ash/readme:proposals/ash-readme.json | grep -c "\"base\": \"main\""'
    expect: "1"
  - name: The whole contribution is one commit on top of main
    run: 'cd /home/learner/lab/capstone/contributing && git -C origin.git rev-list --count main..refs/heads/contrib/ash/readme'
    expect: "1"
  - name: main is where it started
    run: 'cd /home/learner/lab/capstone/contributing && git -C origin.git cat-file -e refs/heads/contrib/ash/readme:README.md && git -C origin.git rev-list --count main'
    expect: "1"
  - name: The policy log holds one acceptance
    run: 'cd /home/learner/lab/capstone/contributing && grep -c " accept " origin.git/policy.log'
    expect: "1"
  - name: Naming the ref, the tip and the id
    run: 'cd /home/learner/lab/capstone/contributing && grep -cE "accept refs/heads/contrib/ash/readme [0-9a-f]{12} p-ash-readme$" origin.git/policy.log'
    expect: "1"
  - name: And nothing was refused on the way
    run: 'cd /home/learner/lab/capstone/contributing && grep -q " accept " origin.git/policy.log && grep -c " reject " origin.git/policy.log'
    expect: "0"
setup: |
  ORIGIN_DIR=/home/learner/lab/capstone/contributing
  @include shared/origin-start.sh
solution: |
  D=/home/learner/lab/capstone/contributing
  cd $D/ash
  sh tools/propose.sh readme "A README that says what the app is"
  printf 'The app serves one page and a health endpoint.\n' > README.md
  git add -A
  git commit -q -m "docs: a README that says what the app is"
  git push origin HEAD > $D/push.txt 2>&1
```
```task
id: repo-read-the-refusal
title: Read a refusal and satisfy the rule it names
goal: |
  `~/lab/capstone/refusing` has the same lab, and in `ash` there is a finished contribution on `contrib/ash/metrics` that has never been pushed.

  Push it. It will be refused; save both streams to `refused.txt` in the lab directory and read what the policy says.

  Then make the smallest change that satisfies the rule it named, commit it, and push again, saving both streams to `accepted.txt`. The branch keeps its name, the proposal keeps its filename, and the proposal's `id` stays exactly as it is.
hints:
  - 'The refusal names a field and the value it found in it.'
  - 'Every rule the hook enforces is in `docs/CONTRIBUTING.md`, in English.'
  - 'The second push sends a new tip, so the proposal on it is checked again — fix the file, do not work around it.'
checks:
  - name: The first push was refused, and the policy said why
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "proposes a base of develop" refused.txt'
    expect: "1"
  - name: Git reported the ref rejected by the hook
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "pre-receive hook declined" refused.txt'
    expect: "1"
  - name: The second push was accepted
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "accepted as p-ash-metrics" accepted.txt'
    expect: "1"
  - name: The origin has the branch, under the name it started with
    run: 'cd /home/learner/lab/capstone/refusing && git -C origin.git for-each-ref --format="%(refname)" refs/heads/contrib/ash/metrics'
    expect: "refs/heads/contrib/ash/metrics"
  - name: The proposal on it now proposes main
    run: 'cd /home/learner/lab/capstone/refusing && git -C origin.git cat-file -p refs/heads/contrib/ash/metrics:proposals/ash-metrics.json | grep -c "\"base\": \"main\""'
    expect: "1"
  - name: With the id it always had
    run: 'cd /home/learner/lab/capstone/refusing && git -C origin.git cat-file -p refs/heads/contrib/ash/metrics:proposals/ash-metrics.json | grep -c "\"id\": \"p-ash-metrics\""'
    expect: "1"
  - name: And the branch field untouched
    run: 'cd /home/learner/lab/capstone/refusing && git -C origin.git cat-file -p refs/heads/contrib/ash/metrics:proposals/ash-metrics.json | grep -c "\"branch\": \"contrib/ash/metrics\""'
    expect: "1"
  - name: The work itself came with it
    run: 'cd /home/learner/lab/capstone/refusing && git -C origin.git cat-file -e refs/heads/contrib/ash/metrics:src/metrics.txt && echo there'
    expect: "there"
  - name: The log records the refusal before the acceptance
    run: 'cd /home/learner/lab/capstone/refusing && r=$(grep -n " reject refs/heads/contrib/ash/metrics" origin.git/policy.log | head -n 1 | cut -d: -f1) && a=$(grep -n " accept refs/heads/contrib/ash/metrics" origin.git/policy.log | head -n 1 | cut -d: -f1) && [ -n "$r" ] && [ -n "$a" ] && [ "$r" -lt "$a" ] && echo refused-first'
    expect: "refused-first"
  - name: Nothing but that branch was ever accepted
    run: 'cd /home/learner/lab/capstone/refusing && grep -q " accept refs/heads/contrib/ash/metrics" origin.git/policy.log && grep " accept " origin.git/policy.log | grep -cv "refs/heads/contrib/ash/metrics"'
    expect: "0"
  - name: And the base was the only rule it ever broke
    run: 'cd /home/learner/lab/capstone/refusing && grep -q " reject " origin.git/policy.log && grep " reject " origin.git/policy.log | grep -cv "proposes a base of develop"'
    expect: "0"
  - name: main never moved through any of it
    run: 'cd /home/learner/lab/capstone/refusing && grep -q "accepted as p-ash-metrics" accepted.txt && git -C origin.git rev-list --count main'
    expect: "1"
setup: |
  ORIGIN_DIR=/home/learner/lab/capstone/refusing
  @include shared/origin-start.sh
  cd "$ORIGIN_DIR/ash"
  git switch -q -c contrib/ash/metrics
  mkdir -p proposals
  printf '{\n  "id": "p-ash-metrics",\n  "title": "Count the requests the app serves",\n  "author": "ash@yard.example",\n  "base": "develop",\n  "branch": "contrib/ash/metrics",\n  "risk": "low"\n}\n' > proposals/ash-metrics.json
  printf 'requests 0\n' > src/metrics.txt
  git add -A
  git commit -q -m "feat: count the requests the app serves"
solution: |
  D=/home/learner/lab/capstone/refusing
  cd $D/ash
  git push origin HEAD > $D/refused.txt 2>&1
  sed -i 's|"base": "develop"|"base": "main"|' proposals/ash-metrics.json
  git commit -q -am "chore: propose the base this project integrates into"
  git push origin HEAD > $D/accepted.txt 2>&1
```
```task
id: repo-all-or-nothing
title: Prove a refused push changes nothing
goal: |
  `~/lab/capstone/all-or-nothing` has the lab, and `ash` holds two finished branches, neither pushed: `contrib/ash/banner`, a proper contribution, and `feature/extra`, which the policy will not take.

  Send both refs in a single `git push`, and save both streams to `both.txt` in the lab directory.

  Then find out what the origin actually holds — by asking the origin, not by reading your own clone — and save the output of `git ls-remote origin "refs/heads/*"` to `remote.txt`.

  Finally get the good branch in on its own, saving both streams of that push to `alone.txt`.
hints:
  - '`git push origin <ref> <ref>` sends both in one push.'
  - 'A rejected push leaves your local branches and your remote-tracking refs untouched, which is why `ls-remote` is the question to ask.'
  - 'Look at `origin.git/policy.log` after the mixed push as well. What it does *not* say is the point of this task.'
checks:
  - name: The policy judged the good ref in the mixed push
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -c "accepted as p-ash-banner" both.txt'
    expect: "1"
  - name: And refused the other one by name
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -c "refs/heads/feature/extra is not a ref this project accepts" both.txt'
    expect: "1"
  - name: Both refs came back rejected, including the accepted one
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -c "remote rejected" both.txt'
    expect: "2"
  - name: At that moment the origin still had main
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -c "refs/heads/main$" remote.txt'
    expect: "1"
  - name: And nothing else at all
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -q "refs/heads/main$" remote.txt && grep -c -E "refs/heads/(contrib|feature)/" remote.txt'
    expect: "0"
  - name: One acceptance for that branch, from the push that worked
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -q " reject refs/heads/feature/extra " origin.git/policy.log && grep -c " accept refs/heads/contrib/ash/banner" origin.git/policy.log'
    expect: "1"
  - name: The log holds that one acceptance and no other
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -c " accept " origin.git/policy.log'
    expect: "1"
  - name: The second push was accepted as a new branch
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -c "new branch" alone.txt'
    expect: "1"
  - name: The origin has the contribution now
    run: 'cd /home/learner/lab/capstone/all-or-nothing && git -C origin.git for-each-ref --format="%(refname)" refs/heads/contrib/ash/banner'
    expect: "refs/heads/contrib/ash/banner"
  - name: Exactly one contribution branch is on the origin
    run: 'cd /home/learner/lab/capstone/all-or-nothing && git -C origin.git for-each-ref --format="%(refname)" refs/heads/contrib | wc -l'
    expect: "1"
  - name: The origin never took the other ref
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -q "new branch" alone.txt && git -C origin.git for-each-ref --format="%(refname)" refs/heads/feature | wc -l'
    expect: "0"
  - name: And main is where it started
    run: 'cd /home/learner/lab/capstone/all-or-nothing && grep -q "new branch" alone.txt && git -C origin.git rev-list --count main'
    expect: "1"
setup: |
  ORIGIN_DIR=/home/learner/lab/capstone/all-or-nothing
  @include shared/origin-start.sh
  cd "$ORIGIN_DIR/ash"
  sh tools/propose.sh banner "A banner the page can show" > /dev/null
  printf 'switchyard\n' > src/banner.txt
  git add -A
  git commit -q -m "feat: a banner the page can show"
  git switch -q -c feature/extra main
  printf 'extra\n' > src/extra.txt
  git add -A
  git commit -q -m "feat: something on a branch of its own"
  git switch -q main
solution: |
  D=/home/learner/lab/capstone/all-or-nothing
  cd $D/ash
  git push origin contrib/ash/banner feature/extra > $D/both.txt 2>&1
  git ls-remote origin "refs/heads/*" > $D/remote.txt
  git push origin contrib/ash/banner > $D/alone.txt 2>&1
```
```task
id: repo-advance-main
title: Advance main the only way the policy allows
goal: |
  `~/lab/capstone/integrating` has the lab with one accepted contribution already on the origin: `contrib/ash/logo`.

  Working in `day`, the maintainer's clone, get the origin's `main` to include it, losing nothing that is on `main` now.

  Save both streams of two pushes to the lab directory: `refused.txt`, a push of a `main` the policy turns down — make one yourself, an ordinary commit is enough — and `accepted.txt`, the push it allows.
hints:
  - 'Rule 3 in `docs/CONTRIBUTING.md` says all three things `main` has to be.'
  - 'The contribution branches off the current `main`, so the default merge would not create a commit at all.'
  - '`git rev-parse HEAD^2` and `origin.git/policy.log` let you check the rule yourself before pushing.'
checks:
  - name: A push of main was refused, with the rule it broke
    run: 'cd /home/learner/lab/capstone/integrating && grep -c "main advances by merging a contribution" refused.txt'
    expect: "1"
  - name: And nothing moved for it
    run: 'cd /home/learner/lab/capstone/integrating && grep -c "remote rejected" refused.txt'
    expect: "1"
  - name: The main the origin holds is a merge
    run: 'cd /home/learner/lab/capstone/integrating && git -C origin.git show -s --format=%p main | wc -w'
    expect: "2"
  - name: Its second parent is the accepted contribution
    run: 'cd /home/learner/lab/capstone/integrating && a=$(git -C origin.git rev-parse main^2) && b=$(git -C origin.git rev-parse refs/heads/contrib/ash/logo) && echo "$a" | grep -qE "^[0-9a-f]{40}$" && [ "$a" = "$b" ] && echo the-same'
    expect: "the-same"
  - name: Its first parent is the commit main was on
    run: 'cd /home/learner/lab/capstone/integrating && a=$(git -C origin.git rev-parse main^1) && b=$(git -C origin.git rev-list --max-parents=0 main) && echo "$a" | grep -qE "^[0-9a-f]{40}$" && [ "$a" = "$b" ] && echo the-same'
    expect: "the-same"
  - name: main holds three commits
    run: 'cd /home/learner/lab/capstone/integrating && git -C origin.git rev-list --count main'
    expect: "3"
  - name: The contribution is on main
    run: 'cd /home/learner/lab/capstone/integrating && git -C origin.git cat-file -e main:src/logo.txt && echo there'
    expect: "there"
  - name: The accepted push said where main is now
    run: 'cd /home/learner/lab/capstone/integrating && grep -cE "origin: main is now [0-9a-f]{12}" accepted.txt'
    expect: "1"
  - name: The log ends with main being integrated
    run: 'cd /home/learner/lab/capstone/integrating && tail -n 1 origin.git/policy.log | grep -cE "accept refs/heads/main [0-9a-f]{12} integrated$"'
    expect: "1"
  - name: Two acceptances in all, the contribution and the merge
    run: 'cd /home/learner/lab/capstone/integrating && grep -c " accept " origin.git/policy.log'
    expect: "2"
  - name: With the refusal of main recorded between them
    run: 'cd /home/learner/lab/capstone/integrating && grep -q " reject refs/heads/main " origin.git/policy.log && echo recorded'
    expect: "recorded"
  - name: And the origin holds two refs, no more
    run: 'cd /home/learner/lab/capstone/integrating && grep -q "origin: main is now" accepted.txt && git -C origin.git for-each-ref --format="%(refname)" | wc -l'
    expect: "2"
setup: |
  ORIGIN_DIR=/home/learner/lab/capstone/integrating
  @include shared/origin-start.sh
  cd "$ORIGIN_DIR/ash"
  sh tools/propose.sh logo "A logo the page can show" > /dev/null
  printf 'switchyard\n' > src/logo.txt
  git add -A
  git commit -q -m "feat: a logo the page can show"
  git push -q origin HEAD 2> /dev/null
  git switch -q main
solution: |
  D=/home/learner/lab/capstone/integrating
  cd $D/day
  git fetch -q --prune origin
  printf '\nThe app answers on / and on /health.\n' >> docs/CONTRIBUTING.md
  git commit -q -am "docs: say what the app answers on"
  git push origin main > $D/refused.txt 2>&1
  git reset -q --hard origin/main
  git merge --no-ff -q -m "merge: p-ash-logo, a logo the page can show" origin/contrib/ash/logo
  git push origin main > $D/accepted.txt 2>&1
```
## Check yourself

```quiz
id: repo-what-a-dry-run-knows
question: "`git push --dry-run origin HEAD` reported `* [new branch]      HEAD -> feature/whatever` and exited zero, and the very next command — the same push without `--dry-run` — was refused by the hook. What does that tell you about `--dry-run`?"
options:
  - id: a
    text: "It answers what git would ask the far side to do, and nothing about what the far side would allow — the hook never ran, so no server-side rule could have been consulted"
    correct: true
  - id: b
    text: "It is broken for pushes to a local path, and against a real server over SSH the dry run would have run the hook and reported the refusal"
  - id: c
    text: "The dry run succeeded because `pre-receive` only rejects pushes that actually transfer objects, and a dry run transfers nothing"
  - id: d
    text: "It reported the refs it would create from your local branches, which is why it was wrong — asking it to push `main` instead would have given the accurate answer"
explanation: |
  A dry run is a client-side rehearsal. Git works out which refs your refspec matches, which of those updates are creates, which are fast-forwards and what it would need to send, prints that, and stops. Being refused is a decision made by `receive-pack` on the other side after it has the push in hand, so a command that deliberately avoids getting that far cannot know about it. That is not a defect, it is where the information lives: any check that runs on the receiving side is invisible to a client that has not contacted the receiving side. It also generalises past this lab — a branch protection rule on a hosting service is the same wall from the other direction, which is why the project writes its rules into `docs/CONTRIBUTING.md` where a contributor can read them and makes every refusal name the rule it broke. Answer **b** blames the transport; the same thing happens over SSH and HTTPS, because the dry run stops before the hook on any transport. Answer **c** invents a rule about object transfer — `pre-receive` rejects by exiting non-zero whatever the push contains, and it was not run at all here. Answer **d** misreads the output as a mistake: `HEAD -> feature/whatever` is exactly the ref that push would have created, and it would have been refused too.
```
```quiz
id: repo-why-both-refs-were-rejected
question: "One `git push` sent `contrib/ash/second` and `feature/whatever`. The hook printed an acceptance for the first and a refusal for the second, and then git reported `! [remote rejected]` for **both**. Why did the accepted ref not land?"
options:
  - id: a
    text: "Because `pre-receive` runs once for the whole push and its non-zero exit stops the entire push — `receive-pack` updates no refs at all, whatever the hook had decided about the others"
    correct: true
  - id: b
    text: "Because the second refspec corrupted the pack, so the objects for the first ref never arrived and git had to reject it as incomplete"
  - id: c
    text: "Because the push was missing `--atomic`; with that flag the good ref would have been created and only the bad one rejected"
  - id: d
    text: "Because the hook printed its acceptance to stderr rather than writing the ref itself, and a hook that does not update the ref leaves git with nothing to do"
explanation: |
  `pre-receive` gets the whole push on its standard input, one `<old> <new> <ref>` line per ref, and returns one verdict for all of it. A non-zero exit means none of the refs are updated — that is `receive-pack`'s documented behaviour, not something this hook arranged, and it is why the project can promise that a refused push changes nothing. The lab then proves it twice over: `git ls-remote` shows the branch is absent from the origin, and `grep` finds no acceptance for it in the policy log, because this hook deliberately collects its accept lines and writes them only after the loop has survived. Answer **b** invents a corruption; the pack was fine and the refusal was a policy decision. Answer **c** gets `--atomic` backwards in two ways: it is a promise about the ref-update stage after the hooks have run, it makes failures more all-or-nothing rather than less, and here nothing reached that stage. Answer **d** confuses the channels — stderr is how a hook talks to the person pushing, and moving refs was never the hook's job.
```
```quiz
id: repo-why-accepts-are-written-last
question: "The hook collects acceptances in a shell variable and appends them to `policy.log` in a single `printf` after the `while` loop, while refusals are written the moment they happen. Why is that asymmetry the correct design here?"
options:
  - id: a
    text: "Because a refusal is final the instant it is made, while an acceptance is only provisional until the whole push survives — and the `main` rule reads this log to decide what may be merged, so an accept line for a ref that was never created would let the policy approve a merge of something that does not exist"
    correct: true
  - id: b
    text: "Because appending once is faster than appending per ref, and a hook that runs on every push should keep its file writes to a minimum"
  - id: c
    text: "Because `reject` calls `exit 1`, and a shell variable set before an `exit` is lost, so collecting refusals in a variable would be impossible"
  - id: d
    text: "Because the log must be in chronological order, and writing both kinds as they happen would interleave them in a way that breaks the timestamps"
explanation: |
  The log is not a diary, it is load-bearing: the rule that governs `main` requires the merged branch's tip to appear in an `accept` line for a `contrib/` ref, so this file is the only memory the policy has. That makes a false accept line a hole in the policy rather than a cosmetic error, and that is precisely what the first version of this hook produced — an accept written for one ref, then `reject` exiting on a later ref, leaving the log describing a branch the origin had refused to create. Decide inside the loop, record after it, and the log can only describe pushes that happened. Refusals are safe to write immediately for the mirror-image reason: by the time one is written the push is over and the refusal is true. Answer **b** is a real but trivial effect; one write per push is nice and it is not the reason. Answer **c** has the mechanism right and the conclusion wrong — the `exit` is exactly why a collected refusal would be lost, which is why refusals are written straight to the file instead. Answer **d** worries about ordering the hook already gets right, since every line carries its own timestamp and the accepts are appended at the end of the same push.
```
```quiz
id: repo-what-the-namespace-check-is-worth
question: "The namespace rule compares the local part of `git log -1 --format=%ae` on the branch tip against the name in `contrib/<name>/<topic>`, and refused a push with `contrib/day is day's namespace and the tip commit is by ash@yard.example`. How much security does that check provide?"
options:
  - id: a
    text: "None — the author email is a field the pusher chooses, so anyone can satisfy the check by setting `user.email`; the rule shows where an ownership check belongs, and a real server compares the namespace against the authenticated connection instead"
    correct: true
  - id: b
    text: "Full ownership enforcement, because git records the author email from the system account and a contributor cannot change what their commits say about them"
  - id: c
    text: "Enough, because the commit is signed and the hook verifies the signature over the author field before comparing it"
  - id: d
    text: "None, and nothing can be done about it — identity is unknowable on the receiving side, so namespace ownership is not an enforceable rule anywhere"
explanation: |
  `user.email` is configuration. A contributor who wants to commit as somebody else sets it and git writes down what it was told; author and committer fields are claims by the person making the commit, not facts established by anyone. So this check stops an accident and nothing more. What makes it worth writing anyway is the shape: it is the place in the hook where ownership is decided, and on a server that place is filled with something real — the SSH key that authenticated the connection, or the account behind the HTTPS request, exposed to the hook as the environment of the authenticated session. This lab has no authentication at all, because a push to a path on the same machine is just a program running as you; there is no connection to authenticate. Answer **b** is a common and costly misunderstanding: nothing in git's data model makes the author field trustworthy. Answer **c** would help a little if it were true — a signature at least binds the commit to a key — but the hook verifies nothing, the clones in this lab have signing switched off, and even a verified signature answers who made the commit rather than who pushed it. Answer **d** gives up too early: the identity is unknowable from the commit, which is exactly why real servers take it from the connection.
```
