---
id: organization-teams-and-permissions
title: "Organizations, teams and permissions"
summary: "Git has no users and no permissions: the server has them. This lesson takes an organization's manifest — members, teams, per-repository grants, protected branches, tag rules — and turns it into a pre-receive hook that judges every push. It reads the manifest with jq, shows that a repository with no rules accepts anything from anybody, installs the rules, then watches a write member push a topic branch, be refused on a protected branch and on a tag, sees a reader and a member of no team refused, learns why one bad ref sinks a whole push, and grants somebody access by editing the data."
minutes: 60
objectives:
  - "Say where permissions live in a hosting service, and why nothing in a bare repository enforces them by default"
  - "Read an organization manifest with jq: teams, their grants, the members in no team, and each member's strongest grant"
  - "Explain what receive.advertisePushOptions does, and which hooks can read push options"
  - "Install a pre-receive hook that derives the required permission for each ref from a manifest"
  - "Read the refusal a pre-receive hook produces, and distinguish it from a non-fast-forward refusal"
  - "Explain why a push that updates several refs lands completely or not at all"
  - "Say why a claimed actor is a simulation and what a real server authenticates instead"
  - "Change somebody's access by editing the manifest, and say why no restart is needed"
sources:
  - title: "Pro Git, An Example Git-Enforced Policy"
    url: https://git-scm.com/book/en/v2/Customizing-Git-An-Example-Git-Enforced-Policy
  - title: "githooks(5), pre-receive"
    url: https://git-scm.com/docs/githooks#pre-receive
  - title: "git-push(1), --push-option"
    url: https://git-scm.com/docs/git-push#Documentation/git-push.txt---push-optionltoptiongt
resources:
  - title: "git-config(1), receive.advertisePushOptions"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receiveadvertisePushOptions
    kind: reference
    note: "Off by default, and a push that carries options to a server without it fails before any ref is considered."
  - title: "githooks(5), the receive hooks"
    url: https://git-scm.com/docs/githooks#_hooks
    kind: reference
    note: "pre-receive is called once with every ref on standard input; update is called once per ref and cannot read push options."
  - title: "jq manual"
    url: https://jqlang.github.io/jq/manual/
    kind: reference
    note: "The manifest in this lesson is read with jq throughout, including from inside the hook."
---

## Permissions are not a Git feature

Git has no users. A commit carries an author line, which is a string you choose, and a push carries no identity at all. Everything a hosting service calls a permission — organizations, teams, repository roles, protected branches, who may push a tag — is the service's own layer, enforced on the server, before Git is allowed to update a ref.

That layer is usually two things: an account system that answers *who is this*, and a policy that answers *may they do this to that ref*. This lesson builds the second half for real, because the second half is ordinary Git: a `pre-receive` hook in the bare repository, reading a manifest, deciding. The first half is simulated, with the pusher claiming a login through a push option, because this machine has one account. The lesson says so again where it matters: a claimed actor is not authentication.

## The organization, the repository and the manifest

```console runnable
$ pwd
/home/learner/lab/hosted-project-workflows/org

$ ls -A
work

$ ls -A /srv/git/org
org.json
rules
yard.git

$ git -C work log --format="%h  %s" main
1204651  Note the gate hour
962cf6a  Add the oven list
415fcad  Start the yard book

$ git -C /srv/git/org/yard.git config get org.manifest
/srv/git/org/org.json

$ ls /srv/git/org/yard.git/hooks/pre-receive
ls: cannot access '/srv/git/org/yard.git/hooks/pre-receive': No such file or directory
```

The organization's side of the machine is `/srv/git/org`: the bare repository, `org.json` as the record of members and teams, and a `rules` folder holding the hook that has not been installed yet. The repository knows where the manifest is, because a custom configuration key was set in it — `git config get org.manifest` — which is how the hook will find it without having the path written into it.

The last command is the state this lesson starts from. There is no `pre-receive` hook. Nothing here enforces anything.

## What the manifest says

```console runnable
$ cat /srv/git/org/org.json
{
  "organization": "yard-collective",
  "members": [
    { "login": "day-baker", "name": "Day Baker" },
    { "login": "night-baker", "name": "Night Baker" },
    { "login": "market-helper", "name": "Market Helper" },
    { "login": "oven-fitter", "name": "Oven Fitter" }
  ],
  "teams": [
    { "slug": "keepers", "members": ["day-baker"], "permissions": { "yard": "admin" } },
    { "slug": "bakers", "members": ["day-baker", "night-baker"], "permissions": { "yard": "write" } },
    { "slug": "market", "members": ["market-helper"], "permissions": { "yard": "read" } }
  ],
  "repositories": [
    {
      "name": "yard",
      "protected_branches": ["main"],
      "tags_require": "admin"
    }
  ]
}
```

Four members, three teams, one repository. The shape is the one a hosting service uses: people belong to teams, and *teams* carry the grants — nobody is given a permission on a repository directly. The repository entry holds the rules that are about refs rather than about people: `main` is protected, and a tag needs `admin`.

Note that `market-helper` is in a team with `read`, and `oven-fitter` is in no team at all. Those are two different situations, and the difference matters when the hook computes what somebody may do.

## Reading it: teams, grants, and the strongest one

```console runnable
$ jq -r '.teams[] | .slug + "  " + (.permissions | to_entries | map(.key + "=" + .value) | join(" ")) + "  " + (.members | join(" "))' /srv/git/org/org.json
keepers  yard=admin  day-baker
bakers  yard=write  day-baker night-baker
market  yard=read  market-helper

$ jq -r '.members[].login' /srv/git/org/org.json | sort > all-logins.txt

$ jq -r '.teams[].members[]' /srv/git/org/org.json | sort -u > team-logins.txt

$ comm -23 all-logins.txt team-logins.txt
oven-fitter

$ cat /srv/git/org/rules/effective.jq
# Every member, with the strongest permission any of their teams gives them on the yard repository.
# A member no team lists has no permission at all, which is not the same as read.
["read", "triage", "write", "maintain", "admin"] as $rank
| .teams as $teams
| .members[]
| .login as $login
| [ $teams[] | select(.members | index($login)) | .permissions.yard | select(. != null) ]
| (map(. as $p | $rank | index($p)) | max) as $i
| $login + "  " + (if $i == null then "none" else $rank[$i] end)

$ jq -rf /srv/git/org/rules/effective.jq /srv/git/org/org.json
day-baker  admin
night-baker  write
market-helper  read
oven-fitter  none

$ jq -r '.repositories[] | .name + "  protected: " + (.protected_branches | join(",")) + "  tags need: " + .tags_require' /srv/git/org/org.json
yard  protected: main  tags need: admin
```

The first command lists the teams with their grants and their members. The second and third write two sorted lists — every login, and every login any team mentions — and `comm -23` prints the lines that are only in the first: the members no team lists. One name comes out, and that name has no permission at all.

Then the program that does the real work. It is in a file because the hook uses it too, and because it is the one piece of the manifest-reading that is not obvious: a member can be in several teams, each with a grant on the same repository, so the answer is the strongest of them. The ranks are an ordered array, each grant is turned into its index, `max` picks the strongest, and a member with no grants at all gets `none` rather than the first rank. Run it and all four members are accounted for: `admin`, `write`, `read`, `none`.

The last command reads the repository's own rules: `main` is protected, and tags need `admin`.

## What a repository with no rules allows

```console runnable
$ git -C work push origin main:refs/heads/unguarded
To /srv/git/org/yard.git
 * [new branch]      main -> unguarded

$ git -C /srv/git/org/yard.git for-each-ref --format="%(refname)"
refs/heads/main
refs/heads/unguarded

$ git -C work push origin --delete unguarded
To /srv/git/org/yard.git
 - [deleted]         unguarded

$ git -C work push -o actor=day-baker origin main:refs/heads/unguarded
fatal: the receiving end does not support push options
fatal: the remote end hung up unexpectedly

$ git -C /srv/git/org/yard.git config set receive.advertisePushOptions true

$ git -C /srv/git/org/yard.git config get receive.advertisePushOptions
true
```

The first push creates a branch on the server. There was no identity, no manifest, no check: a bare repository accepts whatever the transport delivers. That is the default, and it is why every hosting service has a layer in front of it.

Then the branch is deleted again, and the same push is tried with a push option. It fails before anything is sent: `fatal: the receiving end does not support push options`. Push options are a protocol capability the receiving side has to advertise, and `receive.advertisePushOptions` is off by default — see [[protocols-and-negotiation]] for how capabilities are agreed. Turning it on is a configuration change in the bare repository, and from then on a client may attach options to a push.

## The rules, as a hook

```console runnable
$ cat /srv/git/org/rules/pre-receive
#!/bin/sh
# Decide whether a push is allowed, from the organization's manifest.
#
# The actor is the login the pusher claims with --push-option=actor=<login>. On a hosting service the
# actor is the authenticated account and nobody can claim to be somebody else; on this machine there
# is one account, so the push option stands in for the account.
set -u

MANIFEST=$(git config get org.manifest)
REPO=$(basename "$(pwd)" .git)

rank() {
  case "$1" in
    read) echo 1 ;;
    triage) echo 2 ;;
    write) echo 3 ;;
    maintain) echo 4 ;;
    admin) echo 5 ;;
    *) echo 0 ;;
  esac
}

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

perm=$(jq -r --arg login "$actor" --arg repo "$REPO" '
  ["read", "triage", "write", "maintain", "admin"] as $rank
  | [ .teams[] | select(.members | index($login)) | .permissions[$repo] | select(. != null) ]
  | (map(. as $p | $rank | index($p)) | max) as $i
  | if $i == null then "none" else $rank[$i] end
' "$MANIFEST")

while read -r old new ref; do
  case "$ref" in
    refs/tags/*)
      need=$(jq -r --arg repo "$REPO" '.repositories[] | select(.name == $repo) | .tags_require' "$MANIFEST")
      why="a tag"
      ;;
    refs/heads/*)
      branch=${ref#refs/heads/}
      if jq -e --arg repo "$REPO" --arg branch "$branch" \
        '.repositories[] | select(.name == $repo) | .protected_branches | index($branch)' \
        "$MANIFEST" > /dev/null; then
        need=admin
        why="a protected branch"
      else
        need=write
        why="a branch"
      fi
      ;;
    *)
      need=admin
      why="a ref outside refs/heads and refs/tags"
      ;;
  esac
  if [ "$(rank "$perm")" -lt "$(rank "$need")" ]; then
    echo "$actor has $perm on $REPO, and $ref is $why, which needs $need" >&2
    exit 1
  fi
  echo "$actor has $perm on $REPO, enough for $ref" >&2
done

$ cp /srv/git/org/rules/pre-receive /srv/git/org/yard.git/hooks/pre-receive

$ chmod +x /srv/git/org/yard.git/hooks/pre-receive

$ test -x /srv/git/org/yard.git/hooks/pre-receive && echo the hook is in place and executable
the hook is in place and executable
```

Read the hook top to bottom, because it is the whole policy.

It finds the manifest from the repository's own configuration, and the repository name from the directory it is running in — a `pre-receive` hook runs with the bare repository as its working directory.

It collects the actor from the push options. `GIT_PUSH_OPTION_COUNT` says how many there are, and each one arrives as `GIT_PUSH_OPTION_0`, `GIT_PUSH_OPTION_1` and so on. Options the hook does not recognise are simply ignored. Two things are worth knowing here: only `pre-receive`, `post-receive` and `proc-receive` get these variables — an `update` hook, which runs once per ref, cannot read push options at all — and a push with no actor is refused outright, which is the hook's way of saying that an unidentified push is not a push it can judge.

Then the permission, with the same jq program as before, narrowed to one login. Then the loop: `pre-receive` is handed every ref the push wants to change, one line per ref on standard input, as an old hash, a new hash and a ref name. For each ref the hook decides what the ref *needs* — `admin` for a tag or a protected branch, `write` for an ordinary branch, `admin` for anything stranger — and compares it with what the actor *has*. Too little, and it prints why and exits non-zero. The hook family and what each member of it can and cannot do is the subject of [[hooks-and-policy]].

Installing it is a copy and a `chmod`. That is the entire deployment.

## A push that is allowed

```console runnable
$ git -C work switch -c specials
Switched to a new branch 'specials'

$ printf 'Monday: rye\n' > work/specials.md

$ git -C work add specials.md

$ git -C work commit -q -m 'Start the specials board'

$ git -C work push -o actor=night-baker origin specials
remote: night-baker has write on yard, enough for refs/heads/specials        
To /srv/git/org/yard.git
 * [new branch]      specials -> specials
```

A member of the `bakers` team pushes a topic branch, and the hook says so: `night-baker has write on yard, enough for refs/heads/specials`. The branch is created.

Look closely at what the identity here is and is not. The commit was made with the `work` clone's configured identity, Day Baker, because that is what this clone is set up with. The push claims to be `night-baker`. The hook judged the push option, not the commit — the author of a commit and the account that pushes it are two unrelated things, and a service that cares about the first does it with a separate check.

## A protected branch

```console runnable
$ git -C work switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ printf 'The yard opens at five.\nThe gate is locked at eight.\n' > work/yard.md

$ git -C work commit -q -a -m 'Lock the gate at eight'

$ git -C work push -o actor=night-baker origin main
remote: night-baker has write on yard, and refs/heads/main is a protected branch, which needs admin        
To /srv/git/org/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/org/yard.git'

$ git -C work push -o actor=day-baker origin main
remote: day-baker has admin on yard, enough for refs/heads/main        
To /srv/git/org/yard.git
   1204651..cb10194  main -> main

$ git -C /srv/git/org/yard.git log --format="%s" -2 main
Lock the gate at eight
Note the gate hour
```

The same member, the same repository, a different ref, and now the answer is no: `refs/heads/main is a protected branch, which needs admin`. Git reports it as `! [remote rejected] main -> main (pre-receive hook declined)`, which is a different refusal from the non-fast-forward one — nothing about this push was out of date, it was simply not allowed.

Then a member of `keepers`, who has `admin`, pushes the identical commit and it lands. The commit did not change. The claimed account did.

## Tags, and why a push is all or nothing

```console runnable
$ git -C work tag -a v1 -m 'The first release' main

$ git -C work switch specials
Switched to branch 'specials'

$ printf 'Monday: rye\nTuesday: olive\n' > work/specials.md

$ git -C work commit -q -a -m 'Add the Tuesday loaf'

$ git -C work push -o actor=night-baker origin specials v1
remote: night-baker has write on yard, enough for refs/heads/specials        
remote: night-baker has write on yard, and refs/tags/v1 is a tag, which needs admin        
To /srv/git/org/yard.git
 ! [remote rejected] specials -> specials (pre-receive hook declined)
 ! [remote rejected] v1 -> v1 (pre-receive hook declined)
error: failed to push some refs to '/srv/git/org/yard.git'

$ git -C /srv/git/org/yard.git log --format="%s" -1 specials
Start the specials board

$ git -C work push -o actor=day-baker origin specials v1
remote: day-baker has admin on yard, enough for refs/heads/specials        
remote: day-baker has admin on yard, enough for refs/tags/v1        
To /srv/git/org/yard.git
   313b13d..0bfe1a0  specials -> specials
 * [new tag]         v1 -> v1

$ git -C /srv/git/org/yard.git for-each-ref --format="%(refname)  %(objecttype)"
refs/heads/main  commit
refs/heads/specials  commit
refs/tags/v1  tag
```

The tag is made locally, and a second commit is added to the topic branch, so that one push now wants to change two refs: a branch the actor may write, and a tag that needs `admin`.

The hook's two lines show it judging both, in order: the branch is fine, the tag is not. And then *neither* ref is updated. `pre-receive` runs once for the whole push, and a non-zero exit refuses everything in it — the server's `specials` is still at the first commit afterwards. This is what people mean when they say a push is atomic: not that Git retries, but that one refusal sinks the lot.

The same push as the `admin` member updates both refs at once, and `for-each-ref` shows the tag arriving as a tag object rather than a commit, because it was made with `-a`.

## Readers, strangers, and nobody at all

```console runnable
$ git -C work push -o actor=market-helper origin main:refs/heads/market
remote: market-helper has read on yard, and refs/heads/market is a branch, which needs write        
To /srv/git/org/yard.git
 ! [remote rejected] main -> market (pre-receive hook declined)
error: failed to push some refs to '/srv/git/org/yard.git'

$ git -C work push -o actor=oven-fitter origin main:refs/heads/fitting
remote: oven-fitter has none on yard, and refs/heads/fitting is a branch, which needs write        
To /srv/git/org/yard.git
 ! [remote rejected] main -> fitting (pre-receive hook declined)
error: failed to push some refs to '/srv/git/org/yard.git'

$ git -C work push origin main:refs/heads/anon
remote: no actor was given: push with --push-option=actor=<login>        
To /srv/git/org/yard.git
 ! [remote rejected] main -> anon (pre-receive hook declined)
error: failed to push some refs to '/srv/git/org/yard.git'

$ git -C work push -o actor=day-baker -o reason=rotation origin main:refs/heads/rotation
remote: day-baker has admin on yard, enough for refs/heads/rotation        
To /srv/git/org/yard.git
 * [new branch]      main -> rotation
```

Four pushes, four different answers from the same hook.

`market-helper` has `read`, which is a grant, and it is not enough to write a branch. `oven-fitter` has `none`, because no team lists them: not a lower level of access, no access. A push with no option at all cannot be judged and is refused with the hint that tells the pusher what to do. And the last push carries two options, one of which the hook has never heard of: the actor is read, `reason=rotation` is ignored, and the push lands.

## Changing the manifest changes the answer

```console runnable
$ jq '(.teams[] | select(.slug == "bakers") | .members) += ["market-helper"]' /srv/git/org/org.json > org.next && mv org.next /srv/git/org/org.json

$ jq -rf /srv/git/org/rules/effective.jq /srv/git/org/org.json
day-baker  admin
night-baker  write
market-helper  write
oven-fitter  none

$ git -C work push -o actor=market-helper origin main:refs/heads/market
remote: market-helper has write on yard, enough for refs/heads/market        
To /srv/git/org/yard.git
 * [new branch]      main -> market

$ git -C work switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ printf 'The yard opens at five.\nThe gate is locked at eight.\nCompost goes out on Thursday.\n' > work/yard.md

$ git -C work commit -q -a -m 'Note the compost day'

$ git -C work push -o actor=market-helper origin main
remote: market-helper has write on yard, and refs/heads/main is a protected branch, which needs admin        
To /srv/git/org/yard.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/srv/git/org/yard.git'
```

Adding `market-helper` to the `bakers` team is a change to a JSON file. No hook was touched, no service was restarted, and the next push is judged differently: `market-helper has write on yard, enough for refs/heads/market`. The hook reads the manifest on every push, so the manifest is the live policy.

What did not change is the protected branch. A `write` grant and a protected `main` is exactly the arrangement most projects run: everybody on the team can push topic branches, and `main` moves only through somebody with `admin` — or, in the next lesson, only through a proposal that has been approved.

## What the server ended up with

```console runnable
$ git -C /srv/git/org/yard.git for-each-ref --format="%(refname)  %(objecttype)"
refs/heads/main  commit
refs/heads/market  commit
refs/heads/rotation  commit
refs/heads/specials  commit
refs/tags/v1  tag

$ git -C /srv/git/org/yard.git config list --local | grep -E "receive|org"
org.manifest=/srv/git/org/org.json
receive.advertisepushoptions=true

$ ls -A
all-logins.txt
team-logins.txt
work
```

Four branches and a tag, each of which got there because the hook agreed, plus the two configuration keys that make the whole arrangement work: where the manifest is, and that push options are allowed.

## Permissions, in full

1. A bare repository has no permissions. Anything the transport can reach, it can change.
2. A hosting service adds an account layer that answers who is pushing, and a policy layer that answers whether they may.
3. The policy is data: members, teams, per-repository grants, and per-ref rules such as protected branches and tag requirements.
4. A member's permission on a repository is the strongest grant any of their teams gives them. A member in no team has `none`, which is not `read`.
5. The policy is enforced by a `pre-receive` hook, which sees every ref in the push and refuses the whole push if any ref is not allowed.
6. Push options carry the claimed actor, and need `receive.advertisePushOptions` on the receiving side. Only the receive hooks can read them.
7. A claimed actor is a simulation of an account. On a real server the identity is authenticated — an SSH key or a token — and the hook is handed a name it can trust.

```quiz
id: org-push-option-hooks
question: "You add an `update` hook that reads `GIT_PUSH_OPTION_0`, push with `--push-option=actor=day`, and the variable is empty. Why?"
options:
  - text: "An update hook cannot read push options: they are given to pre-receive, post-receive and proc-receive only"
    correct: true
  - "The push option was not advertised, so it never reached the server"
  - "Push options are only readable in a hook that runs after the refs are updated"
  - "The option needs the long form, which an update hook requires"
explain: "`update` runs once per ref and is deliberately narrow. Policy that needs the push options, or needs to see the whole push at once, belongs in `pre-receive`."
```

```quiz
id: org-strongest-grant
question: "A member is in two teams: one gives `read` on the repository, the other gives `write`. What may they do?"
options:
  - text: "Write: the strongest grant any of their teams gives them is the one that applies"
    correct: true
  - "Read, because the most restrictive grant wins"
  - "Nothing, because the two grants conflict and cancel out"
  - "Write on the branches the second team owns, and read elsewhere"
explain: "Grants add up rather than subtracting. That is why removing somebody's access means taking them out of every team that grants it, not adding a team with less."
```

```quiz
id: org-atomic-push
question: "One `git push` updates a branch the actor may write and a tag they may not. The pre-receive hook refuses the tag. What happens to the branch?"
options:
  - text: "Nothing: pre-receive runs once for the whole push, and a non-zero exit refuses every ref in it"
    correct: true
  - "The branch is updated, and only the tag is refused"
  - "The branch is updated, then rolled back by the next push"
  - "The branch is updated only if it was listed before the tag on the command line"
explain: "The hook is handed every ref on standard input and answers once. Splitting the push into two commands is what gets the allowed half through."
```

```quiz
id: org-claimed-actor
question: "The hook trusts `--push-option=actor=<login>` to say who is pushing. What does that mean for the arrangement in this lesson?"
options:
  - text: "It is a simulation: anybody may claim any login, so it demonstrates the policy but authenticates nothing"
    correct: true
  - "It is secure, because push options are signed by the client"
  - "It is secure, because only members of the organization can send push options"
  - "It is the same mechanism a hosting service uses, which is why services need no accounts"
explain: "A real server knows who is pushing from the authenticated connection — a key or a token — and hands the hook a name the pusher cannot choose. The policy code is the same; the identity is not."
```

```task
id: org-read-the-manifest
title: Read the manifest
goal: |
  The organization's manifest is at `/srv/git/org-read/org.json`, and the program that works out each member's strongest grant is at `/srv/git/org-read/rules/effective.jq`.

  Write three files in `~/lab/hosted-project-workflows/org-read`:

  - `effective.txt`: one line per member, sorted by login, holding the login and the member's permission on `yard` separated by a single space. A member no team lists has the permission `none`.
  - `no-team.txt`: the logins no team lists, one per line.
  - `tag-pushers.txt`: the logins that may push a tag to `yard`, one per line, according to the manifest's own rule for tags.
hints:
  - 'jq -rf runs a program from a file; the one in rules prints two spaces between the login and the permission.'
  - 'comm needs both of its inputs sorted, and -23 keeps the lines that are only in the first file.'
  - 'The manifest says what a tag needs in the repositories entry, so the list of tag pushers is whoever has that permission.'
setup: |
  ORG_DIR=/home/learner/lab/hosted-project-workflows/org-read
  ORG_SHAPE=bare
  @include shared/org-start.sh
checks:
  - name: Every member is listed with the right permission
    run: cat /home/learner/lab/hosted-project-workflows/org-read/effective.txt
    expect: |
      day-baker admin
      market-helper read
      night-baker write
      oven-fitter none
  - name: The member no team lists is named
    run: cat /home/learner/lab/hosted-project-workflows/org-read/no-team.txt
    expect: |
      oven-fitter
  - name: Only the admin may push a tag
    run: cat /home/learner/lab/hosted-project-workflows/org-read/tag-pushers.txt
    expect: |
      day-baker
solution: |
  cd ~/lab/hosted-project-workflows/org-read
  M=/srv/git/org-read/org.json
  R=/srv/git/org-read/rules
  jq -r '.repositories[] | .name + " tags need " + .tags_require' $M
  jq -rf $R/effective.jq $M | sed 's/  / /' | sort > effective.txt
  cat effective.txt
  jq -r '.members[].login' $M | sort > all-logins.txt
  jq -r '.teams[].members[]' $M | sort -u > team-logins.txt
  comm -23 all-logins.txt team-logins.txt > no-team.txt
  cat no-team.txt
  grep ' admin$' effective.txt | cut -d' ' -f1 > tag-pushers.txt
  cat tag-pushers.txt
```

```task
id: org-install-the-rules
title: Install the organization's rules
goal: |
  The repository at `/srv/git/org-rules/yard.git` accepts anything from anybody: there is no hook, and it does not accept push options yet. The rules are written and waiting at `/srv/git/org-rules/rules/pre-receive`.

  Make the repository enforce them: let it accept push options, and install the rules file as its `pre-receive` hook, executable.
hints:
  - 'receive.advertisePushOptions has to be true on the repository being pushed to.'
  - 'A hook is a file named after the hook, in the repository hooks folder, with the executable bit set.'
  - 'Try a push with no actor afterwards: the hook should refuse it.'
setup: |
  ORG_DIR=/home/learner/lab/hosted-project-workflows/org-rules
  ORG_SHAPE=bare
  @include shared/org-start.sh
checks:
  - name: A push that claims nobody is refused
    run: cd /home/learner/lab/hosted-project-workflows/org-rules/work && git push origin main:refs/heads/probe-anon 2>&1 | grep -c 'pre-receive hook declined'; git -C /srv/git/org-rules/yard.git update-ref -d refs/heads/probe-anon
    expect: |
      1
  - name: A push from the bakers team is allowed on a topic branch
    run: cd /home/learner/lab/hosted-project-workflows/org-rules/work && git push -o actor=night-baker origin main:refs/heads/probe-write 2>&1 | grep -c 'enough for refs/heads/probe-write'; git -C /srv/git/org-rules/yard.git update-ref -d refs/heads/probe-write
    expect: |
      1
  - name: The repository accepts push options
    run: git -C /srv/git/org-rules/yard.git config get receive.advertisePushOptions
    expect: |
      true
solution: |
  cd ~/lab/hosted-project-workflows/org-rules
  git -C /srv/git/org-rules/yard.git config set receive.advertisePushOptions true
  cp /srv/git/org-rules/rules/pre-receive /srv/git/org-rules/yard.git/hooks/pre-receive
  chmod +x /srv/git/org-rules/yard.git/hooks/pre-receive
  git -C work push origin main:refs/heads/probe-anon
  git -C work push -o actor=night-baker origin main:refs/heads/probe-write
  git -C /srv/git/org-rules/yard.git update-ref -d refs/heads/probe-write
```

```task
id: org-protect-the-main-branch
title: Get a change onto a protected branch
goal: |
  The rules are installed in `/srv/git/org-main/yard.git`, and `main` is protected.

  In `work`, change the second line of `yard.md` to `The gate is locked at eight.`, commit it with the message `Lock the gate at eight`, and get that commit onto the project's `main`. The manifest says who may push a protected branch, and the `bakers` team is not it.
hints:
  - 'Leave the first line of yard.md alone; only the gate hour changes.'
  - 'The hook names the permission the ref needs, so read its refusal before deciding who to push as.'
  - 'The commit is the same either way: it is the claimed account that decides whether the push lands.'
setup: |
  ORG_DIR=/home/learner/lab/hosted-project-workflows/org-main
  ORG_SHAPE=guarded
  @include shared/org-start.sh
checks:
  - name: The project's main holds the change
    run: git -C /srv/git/org-main/yard.git log --format=%s -1 main && git -C /srv/git/org-main/yard.git show main:yard.md
    expect: |
      Lock the gate at eight
      The yard opens at five.
      The gate is locked at eight.
  - name: It arrived as one commit on top of the three that were there
    run: git -C /srv/git/org-main/yard.git rev-list --count main
    expect: |
      4
  - name: A bakers member still cannot push the branch
    run: cd /home/learner/lab/hosted-project-workflows/org-main/work && N=$(git commit-tree 'HEAD^{tree}' -p HEAD -m probe) && git push -o actor=night-baker origin "$N:refs/heads/main" 2>&1 | grep -c 'is a protected branch' && git -C /srv/git/org-main/yard.git log --format=%s -1 main
    expect: |
      1
      Lock the gate at eight
solution: |
  cd ~/lab/hosted-project-workflows/org-main/work
  printf 'The yard opens at five.\nThe gate is locked at eight.\n' > yard.md
  git commit -q -a -m 'Lock the gate at eight'
  git push -o actor=night-baker origin main
  git push -o actor=day-baker origin main
  git -C /srv/git/org-main/yard.git log --format="%h  %s" -2 main
```

```task
id: org-release-the-tag
title: Push a release tag
goal: |
  The rules are installed in `/srv/git/org-tag/yard.git`, and the manifest says what a tag push needs.

  Make an annotated tag named `v1`, with the message `The first release`, on the commit the project's `main` points at, and get it onto the project.
hints:
  - 'An annotated tag is a tag object, which is what git tag -a -m makes.'
  - 'The manifest reads tags_require for the repository; that is the permission the push needs.'
  - 'Pushing a tag by name sends refs/tags/<name>.'
setup: |
  ORG_DIR=/home/learner/lab/hosted-project-workflows/org-tag
  ORG_SHAPE=guarded
  @include shared/org-start.sh
checks:
  - name: The project has v1 as a tag object, on main
    run: cd /home/learner/lab/hosted-project-workflows/org-tag && git -C /srv/git/org-tag/yard.git cat-file -t refs/tags/v1 && test "$(git -C /srv/git/org-tag/yard.git rev-parse 'refs/tags/v1^{commit}')" = "$(git -C /srv/git/org-tag/yard.git rev-parse main)" && echo it points at main
    expect: |
      tag
      it points at main
  - name: The tag carries the release message
    run: git -C /srv/git/org-tag/yard.git tag -l --format='%(contents:subject)' v1
    expect: |
      The first release
  - name: A bakers member cannot push a tag
    run: cd /home/learner/lab/hosted-project-workflows/org-tag/work && git push -o actor=night-baker origin 'refs/tags/v1:refs/tags/v1-probe' 2>&1 | grep -c 'which needs admin'; git -C /srv/git/org-tag/yard.git update-ref -d refs/tags/v1-probe
    expect: |
      1
solution: |
  cd ~/lab/hosted-project-workflows/org-tag/work
  git fetch origin
  git tag -a v1 -m 'The first release' origin/main
  git push -o actor=night-baker origin v1
  git push -o actor=day-baker origin v1
  git -C /srv/git/org-tag/yard.git for-each-ref --format='%(refname)  %(objecttype)'
```
