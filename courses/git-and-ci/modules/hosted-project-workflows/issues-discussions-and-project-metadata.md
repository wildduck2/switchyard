---
id: issues-discussions-and-project-metadata
title: "Issues, discussions and project metadata"
summary: "Issues, discussions, labels and release bodies live in the service, not in the repository, and a clone copies none of them. This lesson reads them beside the repository they describe, links commits to issues through their trailers with git log --format and jq, finds a trailer naming an issue that does not exist, attaches notes to commits in two namespaces, pushes and fetches the notes refs a clone leaves behind, and builds release notes out of both halves."
minutes: 65
objectives:
  - "Say precisely what git clone copies and what it leaves on the service"
  - "Read trailers with git log --format=%(trailers) and git interpret-trailers --parse"
  - "Link closed issues to the commits whose Fixes trailers name them, and find trailers that name nothing"
  - "Attach a note to a commit, read it with git log --notes, and find the blob the note is stored in"
  - "Keep notes in a second namespace with git notes --ref and git log --notes=<ref>"
  - "Push and fetch refs/notes/* explicitly, and show that a fresh clone has none of them"
  - "Distinguish a tag, which travels, from a release, which does not"
sources:
  - title: "git-notes(1)"
    url: https://git-scm.com/docs/git-notes
  - title: "git-interpret-trailers(1)"
    url: https://git-scm.com/docs/git-interpret-trailers
  - title: "git-log(1), pretty formats"
    url: https://git-scm.com/docs/git-log#_pretty_formats
resources:
  - title: "git-log(1), the trailers placeholder"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt-emtrailersoptionsem
    kind: reference
    note: "key, valueonly and separator are the three options worth remembering."
  - title: "git-notes(1), the notes ref"
    url: https://git-scm.com/docs/git-notes#Documentation/git-notes.txt---refltrefgt
    kind: reference
    note: "Notes are a tree of blobs named after the commits they annotate, under a ref of their own."
  - title: "gitglossary(7), refspec"
    url: https://git-scm.com/docs/gitglossary#Documentation/gitglossary.txt-aiddefrefspecarefspec
    kind: reference
    note: "A clone's default refspec covers branches and tags, which is why notes have to be asked for."
---

## A clone copies objects, not a project

Clone a repository and you get its commits, trees, blobs and tags. You do not get the issue somebody opened about the oven, the discussion about whether the book belongs in Git at all, the labels, the release notes, the comment where the reviewer explained what they wanted, or the fact that any of these exist.

That is not an oversight. Those things are rows in a service's database, and the repository has no place to put them. It does have two places where a project can attach its own facts to commits — the trailers in a commit message, and notes — and both are worth knowing exactly, because they are the only part of a project's metadata that a clone can carry.

This lesson has both halves of the same project in front of it: the repository, and the four JSON files the service would hold. Everything below is about which questions each half can answer, and how to join them when a question needs both.

## What the lab holds

```console runnable
$ pwd
/home/learner/lab/hosted-project-workflows/meta

$ ls -A
work

$ ls -A /srv/git/meta
discussions.json
issues.json
labels.json
releases.json
yard.git

$ git -C work log --format='%h  %an  %ad  %s' --date=short
5447dee  Day Baker  2026-09-25  Note the steam setting
8aabc81  Night Baker  2026-09-24  Tidy the oven list
e428b92  Day Baker  2026-09-23  Correct the compost day
4dfe7f6  Night Baker  2026-09-22  Note the gate hour
54a49f1  Day Baker  2026-09-21  Add the oven list
415fcad  Day Baker  2026-09-20  Start the yard book

$ git -C /srv/git/meta/yard.git for-each-ref
5447dee80c4ceb359c636c92a6389e3bbb714bc7 commit	refs/heads/main
cb80b32c0eccc830f404119a099e88ed0ca97807 tag	refs/tags/v1
```

Six commits, one tag, and four files that are not in the repository at all. The commits were written by two people over six days; the tag `v1` is somewhere in the middle of them.

## The service's half

```console runnable
$ jq -r '.issues[] | (.number | tostring) + "  " + .state + "  " + (.labels | join(",")) + "  " + .title' /srv/git/meta/issues.json
4  closed  book  The oven times are not written down
7  closed  book,question  When is the gate locked?
9  closed  book  Compost day is wrong on the board
11  open  question  Nobody knows who holds the spare key

$ jq -r '.labels[] | .name + "  " + .description' /srv/git/meta/labels.json
book  the printed yard book
question  somebody needs an answer
chore  work nobody will notice

$ jq -r '.discussions[] | (.number | tostring) + "  " + .category + "  " + (.replies | tostring) + " replies  " + .title' /srv/git/meta/discussions.json
2  ideas  6 replies  Should the yard book live in the repository at all?
5  questions  2 replies  Who prints the board on Mondays?

$ jq -r '.releases[] | .tag + "  " + .name' /srv/git/meta/releases.json
v1  The first printed book

$ git -C work grep -n discussion HEAD

$ git -C work log --all --oneline --grep='spare key'
```

Four issues, three labels, two discussions, one release. Nothing here is a Git object: there is no commit, tree or blob anywhere in the repository that holds an issue title, and the two searches at the end find nothing because there is nothing to find. A clone of this repository on another machine gets the commits and the tag and knows none of this.

Keep issue 11 in mind — it is open, and no commit mentions it.

## Trailers

```console runnable
$ git -C work log --format='%h  %s  %(trailers:key=Fixes,valueonly,separator=%x20)'
5447dee  Note the steam setting  #12
8aabc81  Tidy the oven list  
e428b92  Correct the compost day  #9
4dfe7f6  Note the gate hour  #7
54a49f1  Add the oven list  #4
415fcad  Start the yard book  

$ git -C work log -1 --format='%(trailers)' e428b92
Fixes: #9
Co-authored-by: Market Helper <market@yard.example>


$ git -C work log -1 --format='%(trailers:key=Co-authored-by,valueonly)' e428b92
Market Helper <market@yard.example>


$ git -C work log -1 --format='%B' e428b92 | git interpret-trailers --parse
Fixes: #9
Co-authored-by: Market Helper <market@yard.example>
```

A trailer is a `Key: value` line in the last paragraph of a commit message. Git does not give them meaning; projects do. `Signed-off-by` is the oldest and most common, `Co-authored-by` is understood by several hosting services, and `Fixes` here is this project's convention for naming the issue a commit closes.

`%(trailers)` in a format string prints them all. The options are worth learning as a set:

- `key=Fixes` keeps only that trailer,
- `valueonly` drops the `Fixes: ` part,
- `separator=%x20` joins several values with a space instead of a newline, which is what keeps one commit on one line.

`git interpret-trailers --parse` does the same job for a message on standard input, and is the tool to reach for when the message is not in a commit yet — it is also what adds a trailer, which `git commit --trailer` uses.

The important property is that a trailer is part of the commit message. It is covered by the commit's hash, it travels with every clone, and it is still there when the service it refers to no longer exists.

## Joining the two halves

```console runnable
$ git -C work log --format='%(trailers:key=Fixes,valueonly,separator=%x20) %h' | grep '^#'
#12 5447dee
#9 e428b92
#7 4dfe7f6
#4 54a49f1

$ for n in $(jq -r '.issues[] | select(.state == "closed") | .number' /srv/git/meta/issues.json); do c=$(git -C work log --format='%h %(trailers:key=Fixes,valueonly)' | grep "#$n$" | cut -d' ' -f1); printf '%s  %s\n' "$n" "${c:-no commit names it}"; done
4  54a49f1
7  4dfe7f6
9  e428b92

$ git -C work log --format='%(trailers:key=Fixes,valueonly)' | grep '^#' | tr -d '#' | sort -n | while read n; do jq -e --argjson n "$n" '.issues | map(select(.number == $n)) | length > 0' /srv/git/meta/issues.json > /dev/null || echo "the trailers name issue $n, which the service has never heard of"; done
the trailers name issue 12, which the service has never heard of

$ jq -r '.issues[] | select(.state == "open") | "issue " + (.number | tostring) + " is open: " + .title' /srv/git/meta/issues.json
issue 11 is open: Nobody knows who holds the spare key
```

The first command is the join key: an issue number and the commit that claims to close it.

The loop asks the service's side — which issues are closed — and then asks the repository for the commit naming each one. Three closed issues, three commits. If a closed issue had no commit, the loop would say so, which is a question worth asking of a real project: who closed this, and with what?

The third command asks the same question from the other end, and this is the one that finds something. A commit's trailer names issue 12, and the service has no issue 12. Nothing in Git prevented that: a trailer is text. The number may be a typo, or it may refer to a tracker the project left behind years ago — but a report that joins the two halves is how anybody finds out.

And issue 11 is still open, with no commit anywhere naming it. The repository cannot tell you that; only the join can.

## Notes

```console runnable
$ git -C work notes add -m 'Printed on the Monday board.' 54a49f1

$ git -C work log --notes --format='%h %s%n%N' -1 54a49f1
54a49f1 Add the oven list
Printed on the Monday board.


$ git -C work for-each-ref refs/notes
19b3efaf5b3b3450e24658da6bf4b8bcadb9b513 commit	refs/notes/commits

$ git -C work log --format='%h  %an  %s' refs/notes/commits
19b3efa  Day Baker  Notes added by 'git notes add'

$ git -C work cat-file -p refs/notes/commits^{tree}
100644 blob b917926e2a1207232b3c079d860beab4f55f0d44	54a49f1629d10f7bc9522bb7661a909337c6035d

$ git -C work cat-file -p refs/notes/commits^{tree}:54a49f1629d10f7bc9522bb7661a909337c6035d
Printed on the Monday board.
```

A note attaches text to an existing object without changing it. The commit keeps its hash — this is the whole reason notes exist, because anything written into the commit message would be a different commit.

What `git notes add` actually does is visible underneath. It makes a commit on `refs/notes/commits` whose tree holds one blob per annotated object, named after that object's full hash. The last two commands walk straight to the note: the tree lists a blob called `54a49f1629d1…`, and reading that blob prints the note. Notes are objects like everything else, and a notes ref has a history you can read with `git log`.

`git log --notes` shows them, `%N` prints the note body in a format string.

## A second namespace

```console runnable
$ git -C work notes --ref=review add -m 'Read line by line in the Tuesday meeting.' e428b92

$ git -C work log --notes=review --format='%h %s%n%N' -1 e428b92
e428b92 Correct the compost day
Read line by line in the Tuesday meeting.


$ git -C work for-each-ref refs/notes
19b3efaf5b3b3450e24658da6bf4b8bcadb9b513 commit	refs/notes/commits
b5fd8f469fcb61085dbe49a224acddebf0e8d389 commit	refs/notes/review

$ git -C work log --notes --format='%h %s%n%N' -1 e428b92
e428b92 Correct the compost day
```

`--ref=review` puts the note on `refs/notes/review` instead, and the two live side by side. That is how a project keeps different kinds of annotation apart — review remarks, build results, the ticket a commit belongs to — without one overwriting another.

The last command is the catch worth knowing: `git log --notes` with no argument shows only `refs/notes/commits`, so the review note is invisible until it is asked for by name, with `--notes=review`, or by `--notes=*` for all of them, or by setting `notes.displayRef`.

One more thing about notes: they annotate a specific object, so a rebase or an amend leaves the note behind on the old commit. `notes.rewriteRef` tells Git which notes to copy when a command rewrites commits.

## Notes do not travel on their own

```console runnable
$ git -C work push origin 'refs/notes/*:refs/notes/*'
To /srv/git/meta/yard.git
 * [new reference]   refs/notes/commits -> refs/notes/commits
 * [new reference]   refs/notes/review -> refs/notes/review

$ git -C /srv/git/meta/yard.git for-each-ref
5447dee80c4ceb359c636c92a6389e3bbb714bc7 commit	refs/heads/main
19b3efaf5b3b3450e24658da6bf4b8bcadb9b513 commit	refs/notes/commits
b5fd8f469fcb61085dbe49a224acddebf0e8d389 commit	refs/notes/review
cb80b32c0eccc830f404119a099e88ed0ca97807 tag	refs/tags/v1
```

A clone's default refspec, `+refs/heads/*:refs/remotes/origin/*`, covers branches, and tags come along by their own rule. `refs/notes/*` is in neither, so notes have to be pushed by an explicit refspec. Once pushed, they are ordinary refs in the repository, listed beside the branch and the tag.

## What a fresh clone gets

```console runnable
$ git clone -q /srv/git/meta/yard.git fresh

$ git -C fresh for-each-ref
5447dee80c4ceb359c636c92a6389e3bbb714bc7 commit	refs/heads/main
5447dee80c4ceb359c636c92a6389e3bbb714bc7 commit	refs/remotes/origin/HEAD
5447dee80c4ceb359c636c92a6389e3bbb714bc7 commit	refs/remotes/origin/main
cb80b32c0eccc830f404119a099e88ed0ca97807 tag	refs/tags/v1

$ git -C fresh log --notes --format='%h %s%n%N' -1 54a49f1
54a49f1 Add the oven list


$ git -C fresh fetch origin 'refs/notes/*:refs/notes/*'
From /srv/git/meta/yard
 * [new ref]         refs/notes/commits -> refs/notes/commits
 * [new ref]         refs/notes/review  -> refs/notes/review

$ git -C fresh for-each-ref refs/notes
19b3efaf5b3b3450e24658da6bf4b8bcadb9b513 commit	refs/notes/commits
b5fd8f469fcb61085dbe49a224acddebf0e8d389 commit	refs/notes/review

$ git -C fresh log --notes --format='%h %s%n%N' -1 54a49f1
54a49f1 Add the oven list
Printed on the Monday board.
```

This is the demonstration. The fresh clone has the branch, the remote-tracking branch, the remote's `HEAD` and the tag — and no notes, so `git log --notes` prints the commit and nothing else.

One fetch with an explicit refspec later, the notes are there and the same command prints the note. Nothing about the clone was wrong; notes are opt-in in both directions. A project that relies on them usually adds the refspec to `remote.origin.fetch` so that `git fetch` keeps them up to date without anybody remembering.

## A tag is not a release

```console runnable
$ git -C fresh tag -l --format='%(refname:short)  %(objecttype)  %(contents:subject)'
v1  tag  The first printed book

$ git -C fresh cat-file -p v1
object e428b92db687a70c1c444432699cce0544013144
type commit
tag v1
tagger Day Baker <day@yard.example> 1790150400 +0000

The first printed book

$ jq -r '.releases[] | .tag + "  " + .name + "\n" + .body' /srv/git/meta/releases.json
v1  The first printed book
The yard book, the oven list and the compost day, printed and pinned by the door.

$ jq -r '.releases[] | .assets[] | .name + "  " + (.size | tostring) + " bytes"' /srv/git/meta/releases.json
yard-book-v1.pdf  18422 bytes

$ ls fresh
compost.md
oven.md
yard.md
```

The tag came with the clone: an annotated tag object, with a tagger, a date and a message, reachable from `refs/tags/v1` on any machine that cloned the repository.

The release is a different thing with the same name. It has a title, a body somebody wrote in a web form, a publication date and a file attached to it, and none of that is in the repository. Delete the service and the tag still points at the commit; delete the tag and the release has nothing to stand on.

## Release notes out of both halves

```console runnable
$ jq -r '.releases[] | "# " + .name + "\n\n" + .body + "\n" + "\nCloses:\n"' /srv/git/meta/releases.json > release-notes.md

$ for n in $(git -C work log --format='%(trailers:key=Fixes,valueonly)' v1 | grep '^#' | tr -d '#' | sort -n); do jq -r --argjson n "$n" '.issues[] | select(.number == $n) | "- #" + (.number | tostring) + " " + .title' /srv/git/meta/issues.json; done >> release-notes.md

$ cat release-notes.md
# The first printed book

The yard book, the oven list and the compost day, printed and pinned by the door.

Closes:

- #4 The oven times are not written down
- #7 When is the gate locked?
- #9 Compost day is wrong on the board

$ git -C work log --oneline v1..main
5447dee Note the steam setting
8aabc81 Tidy the oven list
```

The file is built from the service's release record and the repository's trailers: the title and body come from the JSON, and the list of closed issues comes from the commits reachable from the tag, joined back to the issue titles.

`v1..main` says what has happened since: two commits, one of which names issue 12, which does not exist. That is the next release's problem, and now it is visible before anybody writes the notes.

## Where things ended up

```console runnable
$ ls -A
fresh
release-notes.md
work

$ ls -A /srv/git/meta
discussions.json
issues.json
labels.json
releases.json
yard.git

$ git -C work for-each-ref
5447dee80c4ceb359c636c92a6389e3bbb714bc7 commit	refs/heads/main
19b3efaf5b3b3450e24658da6bf4b8bcadb9b513 commit	refs/notes/commits
b5fd8f469fcb61085dbe49a224acddebf0e8d389 commit	refs/notes/review
5447dee80c4ceb359c636c92a6389e3bbb714bc7 commit	refs/remotes/origin/HEAD
5447dee80c4ceb359c636c92a6389e3bbb714bc7 commit	refs/remotes/origin/main
cb80b32c0eccc830f404119a099e88ed0ca97807 tag	refs/tags/v1

$ rm -rf fresh
```

The lab folder holds the clone, the fresh clone and the file that was built; the service's folder holds the four JSON files, unchanged, because nothing in this lesson wrote to them. The clone now has a branch, two notes refs, two remote-tracking refs and a tag.

Hosting services differ in what they call these records and which of them they let you export, but the division is always the same: objects in the repository, everything else in the service. [[hooks-and-policy]] is where trailers get enforced rather than merely written, and the pipelines that produce the check runs beside them are [[ci-fundamentals]].

## The whole loop

1. A clone copies objects reachable from the refs it fetches: branches and tags. Issues, discussions, labels, release bodies and review comments stay on the service.
2. Trailers are `Key: value` lines in the last paragraph of a commit message. They are part of the commit, so they travel with it and are covered by its hash.
3. `git log --format='%(trailers:key=Fixes,valueonly,separator=%x20)'` extracts one trailer per commit on one line; `git interpret-trailers --parse` does it for a message.
4. Joining trailers to the service's records answers questions neither half can: which commit closed an issue, which closed issue has no commit, and which trailer names an issue that does not exist.
5. `git notes add` attaches text to a commit without changing it, by writing a blob named after the commit under `refs/notes/commits`.
6. `git notes --ref=<name>` keeps a second namespace; `git log --notes` shows only the default one, and `--notes=<ref>`, `--notes=*` or `notes.displayRef` show the others.
7. Notes are not in a clone's default refspec: push and fetch `refs/notes/*:refs/notes/*` explicitly, or add it to `remote.origin.fetch`.
8. A tag is an object in the repository; a release is a record on the service that points at one.

```quiz
id: meta-what-clone-brings
question: "You clone a repository that has notes, tags, issues and a release. Immediately after the clone, which of these can you read offline?"
options:
  - text: "The tags only — notes need their own refspec, and issues and releases are not in the repository at all"
    correct: true
  - "Tags and notes, because both are refs"
  - "Everything except the release assets"
  - "The commits only; tags also need an explicit refspec"
explain: "A clone fetches branches and tags. `refs/notes/*` is in neither default refspec, and the service's records are not Git objects."
```

```quiz
id: meta-trailer-is-text
question: "A commit's message ends with `Fixes: #12`, and the tracker has no issue 12. What does Git do about it?"
options:
  - text: "Nothing: a trailer is text in the message, and only a report that joins both halves can notice"
    correct: true
  - "The commit is rejected when it is pushed"
  - "git log --format=%(trailers) leaves the trailer out because it cannot be resolved"
  - "Git rewrites the trailer to point at the nearest existing issue"
explain: "Git gives trailers no meaning. Conventions are enforced by hooks and reports, never by the object store."
```

```quiz
id: meta-note-storage
question: "Where does `git notes add -m 'text' <commit>` put the text?"
options:
  - text: "In a blob named after the commit's full hash, in the tree of a new commit on refs/notes/commits"
    correct: true
  - "In the commit object, which is rewritten to include it"
  - "In .git/notes, outside the object database"
  - "In the commit's header, after the committer line"
explain: "The commit is untouched, which is the point. The note is an ordinary blob in a tree under a ref of its own."
```

```quiz
id: meta-notes-display
question: "You added a note with `git notes --ref=review add`, and `git log --notes` does not show it. Why?"
options:
  - text: "git log --notes shows refs/notes/commits only; the review namespace needs --notes=review, --notes=* or notes.displayRef"
    correct: true
  - "The note was not committed yet"
  - "Notes in a second namespace are only visible to the author"
  - "The note has to be pushed before git log can read it"
explain: "Each namespace is a separate ref, and only the default one is displayed unless you ask for more."
```

```task
id: meta-link-the-trailers
title: Join the issues to the commits
goal: |
  Write two files in the lab folder, using the repository's trailers and `/srv/git/meta-link/issues.json`.

  `closed-by.txt`: one line per closed issue, in increasing issue order, holding the issue number and the short hash of the commit whose `Fixes` trailer names it, separated by two spaces.

  `unknown.txt`: the number, without a `#`, of every issue a `Fixes` trailer names that the service does not have — one per line.
hints:
  - 'git log --format can print a trailer value and the short hash on one line.'
  - 'jq -r over .issues[] gives you the service side; select(.state == "closed") narrows it.'
  - 'Comparing the two lists in either direction answers a different question.'
setup: |
  META_DIR=/home/learner/lab/hosted-project-workflows/meta-link
  META_SHAPE=plain
  @include shared/meta-start.sh
checks:
  - name: Every closed issue is matched with the commit that closed it
    run: cat /home/learner/lab/hosted-project-workflows/meta-link/closed-by.txt
    expect: |
      4  54a49f1
      7  4dfe7f6
      9  e428b92
  - name: The trailer that names nothing is found
    run: cat /home/learner/lab/hosted-project-workflows/meta-link/unknown.txt
    expect: |
      12
solution: |
  cd ~/lab/hosted-project-workflows/meta-link
  rm -f closed-by.txt unknown.txt
  for n in $(jq -r '.issues[] | select(.state == "closed") | .number' /srv/git/meta-link/issues.json | sort -n); do
    c=$(git -C work log --format='%h %(trailers:key=Fixes,valueonly)' | grep "#$n$" | cut -d' ' -f1)
    printf '%s  %s\n' "$n" "$c" >> closed-by.txt
  done
  git -C work log --format='%(trailers:key=Fixes,valueonly)' | grep '^#' | tr -d '#' | sort -n | while read n; do
    jq -e --argjson n "$n" '.issues | map(select(.number == $n)) | length > 0' /srv/git/meta-link/issues.json > /dev/null || echo "$n" >> unknown.txt
  done
  cat closed-by.txt unknown.txt
```

```task
id: meta-attach-the-review-note
title: Attach a review note and push it
goal: |
  Attach a note to the commit the tag `v1` names, in the namespace `review`, holding exactly:

  `Read line by line in the Tuesday meeting.`

  Then put the notes on the server: push every `refs/notes/*` ref to `origin`.
hints:
  - 'v1 is an annotated tag, so the commit it names is v1^{commit}.'
  - 'git notes --ref=review add -m writes into refs/notes/review.'
  - 'A refspec with a star on both sides pushes a whole namespace.'
setup: |
  META_DIR=/home/learner/lab/hosted-project-workflows/meta-note
  META_SHAPE=plain
  @include shared/meta-start.sh
checks:
  - name: The note is on the commit the tag names, in the review namespace
    run: cd /home/learner/lab/hosted-project-workflows/meta-note && git -C work notes --ref=review show "$(git -C work rev-parse 'v1^{commit}')"
    expect: |
      Read line by line in the Tuesday meeting.
  - name: The server has the same notes ref
    run: cd /home/learner/lab/hosted-project-workflows/meta-note && R=$(git -C /srv/git/meta-note/yard.git rev-parse --verify refs/notes/review) && test "$R" = "$(git -C work rev-parse --verify refs/notes/review)" && echo the notes are on the server
    expect: |
      the notes are on the server
solution: |
  cd ~/lab/hosted-project-workflows/meta-note
  C=$(git -C work rev-parse 'v1^{commit}')
  git -C work notes --ref=review add -m 'Read line by line in the Tuesday meeting.' $C
  git -C work log --notes=review --format='%h %s%n%N' -1 $C
  git -C work push origin 'refs/notes/*:refs/notes/*'
```

```task
id: meta-fetch-the-notes
title: Fetch the notes a clone left behind
goal: |
  The repository under `/srv/git/meta-fetch` carries notes on `refs/notes/commits`, and the clone in `work` does not have them, because a clone does not fetch that namespace.

  Bring them into the clone under the same ref name, and write the note on the commit the tag `v1` names into `note.txt` in the lab folder, with nothing else in the file.
hints:
  - 'git fetch takes the same kind of refspec as git push.'
  - 'git notes show prints a note on its own.'
  - 'The tag is annotated, so ask for the commit it points at.'
setup: |
  META_DIR=/home/learner/lab/hosted-project-workflows/meta-fetch
  META_SHAPE=noted
  @include shared/meta-start.sh
checks:
  - name: The notes ref arrived, at the same value as the server's
    run: cd /home/learner/lab/hosted-project-workflows/meta-fetch && test "$(git -C work rev-parse refs/notes/commits)" = "$(git -C /srv/git/meta-fetch/yard.git rev-parse refs/notes/commits)" && echo fetched
    expect: |
      fetched
  - name: The note on the tagged commit was written down
    run: cat /home/learner/lab/hosted-project-workflows/meta-fetch/note.txt
    expect: |
      Checked against the market helper notebook in the Tuesday meeting.
solution: |
  cd ~/lab/hosted-project-workflows/meta-fetch
  git -C work fetch origin 'refs/notes/*:refs/notes/*'
  git -C work for-each-ref refs/notes
  git -C work notes show "$(git -C work rev-parse 'v1^{commit}')" > note.txt
  cat note.txt
```

```task
id: meta-write-the-release-notes
title: Write the release notes
goal: |
  Build `release-notes.md` in the lab folder for the release recorded in `/srv/git/meta-notes/releases.json`, with exactly this shape:

  the release name as a level one heading, a blank line, the release body, a blank line, the line `Closes:`, a blank line, and then one line per issue closed by a commit reachable from the tag the release names, in increasing issue order, written as `- #<number> <title>`.
hints:
  - 'git log <tag> walks only the commits the tag can reach.'
  - 'The issue titles are on the service side; the numbers come from the trailers.'
  - 'jq -r can print a heading and a body in one go, and a loop can append the list.'
setup: |
  META_DIR=/home/learner/lab/hosted-project-workflows/meta-notes
  META_SHAPE=plain
  @include shared/meta-start.sh
checks:
  - name: The file holds the release and the issues it closed
    run: cat /home/learner/lab/hosted-project-workflows/meta-notes/release-notes.md
    expect: |
      # The first printed book

      The yard book, the oven list and the compost day, printed and pinned by the door.

      Closes:

      - #4 The oven times are not written down
      - #7 When is the gate locked?
      - #9 Compost day is wrong on the board
solution: |
  cd ~/lab/hosted-project-workflows/meta-notes
  jq -r '.releases[] | "# " + .name + "\n\n" + .body + "\n" + "\nCloses:\n"' /srv/git/meta-notes/releases.json > release-notes.md
  for n in $(git -C work log --format='%(trailers:key=Fixes,valueonly)' v1 | grep '^#' | tr -d '#' | sort -n); do
    jq -r --argjson n "$n" '.issues[] | select(.number == $n) | "- #" + (.number | tostring) + " " + .title' /srv/git/meta-notes/issues.json
  done >> release-notes.md
  cat release-notes.md
```
