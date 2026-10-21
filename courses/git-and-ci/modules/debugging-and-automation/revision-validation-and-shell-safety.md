---
id: revision-validation-and-shell-safety
title: "Revision validation and shell safety"
summary: "A repository with a branch and a file both called report, a branch and a tag both called dup, and a tracked file whose name begins with a dash. This lesson takes an argument from somewhere you do not control and turns it into something safe to hand Git: `--` for the path boundary, `--end-of-options` for the option boundary, `git rev-parse --verify` with a type peel for the revision itself, and a reading of `git diff --quiet` that tells one from zero from a hundred and twenty-eight."
minutes: 110
objectives:
  - "Explain why Git has to reject an argument that is both a revision and a filename, and fix it with `--` on either side"
  - "Pass a pathname that begins with a dash without it being parsed as an option"
  - "Predict which ref a name resolves to when a branch and a tag share it, and name the ref in full to avoid it"
  - "Validate a revision with `git rev-parse --verify`, and say what `--quiet` suppresses besides the error"
  - "Use a `^{commit}` peel to require a type rather than merely an existing object"
  - "Use `--end-of-options` so an argument from an untrusted source cannot become an option"
  - "Distinguish `git diff --quiet` exit 1 from exit 128, and write the `case` that does it"
sources:
  - title: "gitcli(7)"
    url: https://git-scm.com/docs/gitcli
  - title: "git-rev-parse(1)"
    url: https://git-scm.com/docs/git-rev-parse
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
resources:
  - title: "git-diff(1), exit codes"
    url: https://git-scm.com/docs/git-diff#Documentation/git-diff.txt---exit-code
    kind: reference
    note: "What `--exit-code` promises and what `--quiet` adds to it."
  - title: "git-check-ref-format(1)"
    url: https://git-scm.com/docs/git-check-ref-format
    kind: reference
    note: "The refname rules, for validating a name before you create a ref with it."
---

## A repository that argues back

```console runnable
$ ls
changed.sh
naive.sh
need.sh
yard

$ cd yard; ls
-v.txt
README.md
report

$ git log --oneline
1557738 a busier day
139e595 a file named like an option
82d7196 the daily report
b997019 a readme

$ git branch
  dup
* main
  report

$ git tag
dup
v1

$ git status --short
 M README.md
```

Three traps, built on purpose, and every one of them exists in real repositories.

There is a file called `report` and a branch called `report`. There is a branch called `dup` and a tag called `dup`. And there is a tracked file called `-v.txt`, whose name begins with a dash, because nothing in a filesystem forbids that.

One file is modified and uncommitted, so the exit-code commands later in the lesson have something to report.

## Both a revision and a filename

```console runnable
$ git log --oneline report
fatal: ambiguous argument 'report': both revision and filename
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'

$ git log --oneline report --
82d7196 the daily report
b997019 a readme

$ git log --oneline -- report
1557738 a busier day
82d7196 the daily report

$ git rev-parse --verify report
82d7196a47c4ad72ec0e4756ad2f1937593fcc72
```

`git log report` cannot be answered. The argument could be the branch, in which case you are asking for its history, or it could be the file, in which case you are asking for the commits that touched it. Git refuses rather than guessing, and the message tells you the fix in the abstract: put `--` between revisions and paths.

Which side you put it on is the whole question. `git log report --` means "revisions up to here, no paths" — the branch, two commits. `git log -- report` means "no revisions, paths from here" — the file, two different commits. Same four characters, two different answers, and Git will not pick one for you.

Note that `git rev-parse --verify report` answers without complaint. It takes revisions and not paths, so there is nothing to be ambiguous about; the ambiguity lives in the commands that accept both. That is worth remembering when a script resolves a name with one command and then passes it to another.

## A path that looks like an option

```console runnable
$ git log --oneline -- -v.txt
139e595 a file named like an option

$ git log --oneline -v.txt
fatal: unrecognized argument: -v.txt

$ git add -v.txt 2>&1 | head -2
error: unknown switch `.'
usage: git add [<options>] [--] <pathspec>...

$ git rev-parse --verify --quiet -v.txt; print "status $?"
status 1
```

`-v.txt` is a pathname, but every Git command sees a leading dash and tries to parse it. With `--` in front of it, `git log` finds the one commit that added it. Without, it stops at an unrecognized argument.

`git add` does something more interesting, because `-v` really is one of its options: it parses the `-v`, then tries to parse `.txt` as another short option in the same cluster, and complains about a switch nobody typed. A script that builds `git add $file` from a directory listing produces exactly this, and the error names a character the user never saw.

`git rev-parse --verify --quiet -v.txt` just exits 1, silently, because `-v.txt` is not a revision. That is the right answer here — but notice that the same silence is what you get for a name that is simply wrong, which the validation section comes back to.

## One name, two refs

```console runnable
$ git rev-parse dup
warning: refname 'dup' is ambiguous.
06feddc2010bf20821c4a03f64c6bcc9fab244a2

$ git show-ref dup
82d7196a47c4ad72ec0e4756ad2f1937593fcc72 refs/heads/dup
06feddc2010bf20821c4a03f64c6bcc9fab244a2 refs/tags/dup

$ git rev-parse refs/tags/dup refs/heads/dup
06feddc2010bf20821c4a03f64c6bcc9fab244a2
82d7196a47c4ad72ec0e4756ad2f1937593fcc72

$ git rev-parse --symbolic-full-name dup; print "status $?"
warning: refname 'dup' is ambiguous.
error: refname 'dup' is ambiguous
status 0

$ git rev-parse --verify --quiet dup
06feddc2010bf20821c4a03f64c6bcc9fab244a2
```

`dup` is a branch and a tag. `git rev-parse dup` warns that the name is ambiguous and then answers anyway, and the answer is the tag — `git show-ref` lists both and the one it picked is `refs/tags/dup`.

That is not a coin toss. The lookup order is fixed and documented: the special files in the git directory first, then `refs/<name>`, then `refs/tags/<name>`, then `refs/heads/<name>`, then the two remote forms. Tags beat branches, always. If you want the branch you say `refs/heads/dup`, and if you want the tag you say `refs/tags/dup`; both work and neither warns.

`git rev-parse --symbolic-full-name dup` is the honest one: asked which ref this is, it declines, prints an error, and — this is the part to catch — still exits 0 with no output on standard output. A script that captures that output gets an empty string and a success status.

And then the trap. Add `--quiet` and the ambiguity warning disappears along with everything else. The validator becomes quieter and loses the only signal that the name it resolved was not unique. [[refs-and-storage]] has the full lookup order and the refname grammar that keeps most names out of trouble.

## What `--verify` verifies

```console runnable
$ git rev-parse --verify main
15577383b883a1e100b49beddd77cffe9eed140c

$ git rev-parse --verify nosuchrev; print "status $?"
fatal: Needed a single revision
status 128

$ git rev-parse --verify --quiet nosuchrev; print "status $?"
status 1

$ git rev-parse --verify v1
61e9e1b25fd805a460699c6ef9ddf6aa7ddb13a5

$ git cat-file -t v1
tag

$ git rev-parse --verify "v1^{commit}"
15577383b883a1e100b49beddd77cffe9eed140c

$ git rev-parse --verify main:README.md
684f146bb5b92564e113f7b8033c2213f07b5d42

$ git cat-file -t "main:README.md"
blob

$ git rev-parse --verify "main:README.md^{commit}"; print "status $?"
fatal: Needed a single revision
status 128
```

`git rev-parse --verify` is the right tool for turning one argument into one object id. It checks that exactly one parameter was given and that it names something in the object database, prints the id, and errors out otherwise. Unknown name, no `--quiet`: `fatal: Needed a single revision` and exit 128. With `--quiet`: nothing at all and exit 1, which is the form a script wants.

Then the part people skip. `--verify` guarantees an object, not a kind of object. `v1` is an annotated tag, so `--verify` hands back the tag object's id — `git cat-file -t` confirms it is a tag, not a commit. Feed that to something expecting a commit and the failure happens later, somewhere else.

Worse, `main:README.md` verifies perfectly and returns a blob. The syntax is legitimate; the object exists; it is simply not a commit, and no amount of checking the exit status will tell you so.

The fix is a peel. `v1^{commit}` resolves the tag to the commit it points at, and `main:README.md^{commit}` fails outright, because a blob cannot be peeled to a commit. Peeling turns "does this name something" into "does this name the kind of thing I am about to use", which is the question you actually had. [[git-internals]] covers the four object types and what peels to what.

## Where the options stop

```console runnable
$ git rev-parse --verify --all
fatal: Needed a single revision
82d7196a47c4ad72ec0e4756ad2f1937593fcc72
15577383b883a1e100b49beddd77cffe9eed140c
82d7196a47c4ad72ec0e4756ad2f1937593fcc72
06feddc2010bf20821c4a03f64c6bcc9fab244a2
61e9e1b25fd805a460699c6ef9ddf6aa7ddb13a5

$ git rev-parse --verify --end-of-options --all; print "status $?"
fatal: Needed a single revision
status 128

$ git rev-parse --verify --quiet --help; print "status $?"
status 1

$ git diff --quiet; print "status $?"
status 1

$ git diff --quiet --cached; print "status $?"
status 0

$ git diff --quiet --end-of-options --cached; print "status $?"
fatal: option '--cached' must come before non-option arguments
status 128
```

Here is the attack, and it is not theoretical.

`git rev-parse --verify --all` does not reject `--all`; it parses it as the option it looks like, prints every ref in the repository, and then errors because that is more than one revision. The `fatal:` line appears above the ids because errors go to standard error and are not buffered the same way — but the ids are on standard output, which is where a script's `$(...)` is listening. A validator written as `oid=$(git rev-parse --verify "$input")` returns five object ids and a nonzero status; if the script checks the status it is saved, and if it checks whether the output is empty it is not.

`--end-of-options` is the fix. Everything after it is an argument, never an option, so `--all` is read as a revision name, found not to exist, and rejected with nothing on standard output. The manual says so directly: when you are verifying a name from an untrusted source, it is wise to use `--end-of-options` so the name is not mistaken for another option.

The same thing happens outside `rev-parse`. `git diff --quiet` reports a change in the working tree with exit 1; `git diff --quiet --cached` reports no staged change with exit 0. An input that smuggles in `--cached` has not corrupted anything — it has quietly answered a different question, and the script believes the answer. Here `--end-of-options` makes `git diff` reject `--cached` as a non-option argument instead, which is the failure you want.

The `--` of the previous sections and the `--end-of-options` of this one are not the same tool. `--` separates revisions from paths, which is why it cannot also separate options from revisions in the commands that distinguish the two. `--end-of-options` does that job, and in commands with no path arguments it is simply an alias for `--`.

## One, zero, or a hundred and twenty-eight

```console runnable
$ git diff --quiet -- README.md; print "status $?"
status 1

$ git diff --quiet -- report; print "status $?"
status 0

$ git diff --quiet nosuchrev; print "status $?"
fatal: ambiguous argument 'nosuchrev': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'
status 128

$ cat ../naive.sh
#!/bin/sh
set -e
git diff --quiet
echo "clean"

$ sh ../naive.sh; print "status $?"
status 1

$ cat ../changed.sh
#!/bin/sh
# Is there anything different between the index and the working tree?
git diff --quiet --end-of-options --
st=$?
case $st in
  0) echo "clean" ;;
  1) echo "changed" ;;
  *) echo "git diff failed with $st" >&2; exit $st ;;
esac

$ sh ../changed.sh; print "status $?"
changed
status 0
```

`git diff --quiet` has three outcomes and most scripts handle two of them.

Zero means no difference. One means a difference — not an error, the answer to the question. Anything else is the command failing: `git diff --quiet nosuchrev` exits 128 because the revision does not exist, and the only thing distinguishing that from "there were changes" is the number.

`set -e` turns this into a bug immediately. The naive script runs `git diff --quiet`, the shell sees a nonzero status from a command that is not in a condition, and the script exits — silently, before reaching the line that was supposed to interpret the result. It prints nothing and exits 1, which looks exactly like a tool that was never installed.

The version worth copying captures the status into a variable on the very next line and dispatches on it with a `case`. Zero and one get an answer; everything else is reported as a failure and passed outwards with the same status. The command itself carries both boundaries — `--end-of-options` so nothing becomes an option, `--` so nothing becomes a revision — and the trailing `--` with no paths after it is a perfectly ordinary way to say "no paths at all".

Capturing the status on the next line matters more than it looks. Any command between the diff and the `st=$?` overwrites it, including an `echo` you add while debugging.

## Putting it together

```console runnable
$ cat ../need.sh
#!/bin/sh
# Turn one argument from an untrusted source into a commit object id, or fail.
rev=$1
if [ -z "$rev" ]; then
  echo "need a revision" >&2
  exit 2
fi
oid=$(git rev-parse --verify --quiet --end-of-options "$rev^{commit}") || {
  echo "not a commit: $rev" >&2
  exit 2
}
echo "$oid"

$ sh ../need.sh main
15577383b883a1e100b49beddd77cffe9eed140c

$ sh ../need.sh v1
15577383b883a1e100b49beddd77cffe9eed140c

$ sh ../need.sh dup
15577383b883a1e100b49beddd77cffe9eed140c

$ sh ../need.sh --all; print "status $?"
not a commit: --all
status 2

$ sh ../need.sh "main:README.md"; print "status $?"
not a commit: main:README.md
status 2

$ sh ../need.sh; print "status $?"
need a revision
status 2
```

Eleven lines, and every one of them is a boundary from the sections above.

An empty argument is rejected first, because `git rev-parse --verify ""` would otherwise produce an error whose cause is invisible in a log. `--quiet` turns a bad name into a status instead of a message, so the script can report in its own words. `--end-of-options` keeps an argument that starts with a dash from becoming an option. `^{commit}` requires the kind of object the caller is going to use. And the failure branch exits with a status of its own rather than letting the pipeline carry on.

The results line up: `main` resolves, `v1` peels through the tag to the commit it points at, `--all` is rejected as a name rather than parsed as an option, `main:README.md` is rejected for being a blob, and an empty argument never reaches Git at all.

The one blemish is `dup`, which resolves silently to the tag. The script is doing what it was asked; the repository is ambiguous and `--quiet` has swallowed the warning. If that matters where you work — and it does in a deployment script, where a tag and a branch with one name can mean two different releases — require the full refname, or run `git show-ref` first and refuse when it returns more than one line. That kind of policy question is the subject of [[hooks-and-policy]]; here the point is only that validation can succeed and still be the wrong answer.

## What the manual says

```console runnable
$ MANWIDTH=78 git help cli 2>/dev/null | col -bx | sed -n "/^       o   Without disambiguating/,+5p"
       o   Without disambiguating --, Git makes a reasonable guess, but
           errors out and asks you to disambiguate when ambiguous. E.g. if
           you have a file called HEAD in your work tree, git diff HEAD is
           ambiguous, and you have to say either git diff HEAD -- or git diff
           -- HEAD to disambiguate.


$ MANWIDTH=78 git help cli 2>/dev/null | col -bx | sed -n "/^       o   Because -- disambiguates/,+5p"
       o   Because -- disambiguates revisions and paths in some commands, it
           cannot be used for those commands to separate options and
           revisions. You can use --end-of-options for this (it also works
           for commands that do not distinguish between revisions in paths,
           in which case it is simply an alias for --).


$ MANWIDTH=78 git help revisions 2>/dev/null | col -bx | sed -n "/^           disambiguated by taking the first match/,+15p"
           disambiguated by taking the first match in the following rules:

            1. If $GIT_DIR/<refname> exists, that is what you mean (this is
               usually useful only for HEAD, FETCH_HEAD, ORIG_HEAD,
               MERGE_HEAD, REBASE_HEAD, REVERT_HEAD, CHERRY_PICK_HEAD,
               BISECT_HEAD and AUTO_MERGE);

            2. otherwise, refs/<refname> if it exists;

            3. otherwise, refs/tags/<refname> if it exists;

            4. otherwise, refs/heads/<refname> if it exists;

            5. otherwise, refs/remotes/<refname> if it exists;

            6. otherwise, refs/remotes/<refname>/HEAD if it exists.

$ MANWIDTH=78 git help rev-parse 2>/dev/null | col -bx | sed -n "/^           Note that if you are verifying a name/,+2p"
           Note that if you are verifying a name from an untrusted source, it
           is wise to use --end-of-options so that the name argument is not
           mistaken for another option.

$ MANWIDTH=78 git help rev-parse 2>/dev/null | col -bx | sed -n "/^       -q, --quiet$/,+5p"
       -q, --quiet
           Only meaningful in --verify mode. Do not output an error message
           if the first argument is not a valid object name; instead exit
           with non-zero status silently. SHA-1s for valid object names are
           printed to stdout on success.


$ MANWIDTH=78 git help diff 2>/dev/null | col -bx | sed -n "/^       --exit-code$/,+7p"
       --exit-code
           Make the program exit with codes similar to diff(1). That is, it
           exits with 1 if there were differences and 0 means no differences.

       --quiet
           Disable all output of the program. Implies --exit-code. Disables
           execution of external diff helpers whose exit code is not trusted,
           i.e. their respective configuration option diff.trustExitCode or
```

Six passages, and between them they are the whole of this lesson.

`gitcli(7)` on the guess: without a disambiguating `--`, Git makes a reasonable guess, but errors out and asks you to disambiguate when ambiguous. Its example is the one worth remembering, because it is the same shape as `report` — a file called `HEAD` in the working tree makes `git diff HEAD` ambiguous, and you have to say which you meant.

`gitcli(7)` on the two separators, stated as plainly as it can be: because `--` disambiguates revisions and paths in some commands, it cannot be used for those commands to separate options and revisions, and `--end-of-options` is what you use instead.

`gitrevisions(7)` on the lookup order, all six rules, with tags at number three and branches at number four. That ordering is why `dup` resolved to the tag, and it is stable enough to rely on — though naming the ref in full is better than relying on it.

`git rev-parse` on untrusted input: if you are verifying a name from an untrusted source, it is wise to use `--end-of-options`. One sentence, and it is the reason the validator in this lesson has that option in it.

`git rev-parse` on `--quiet`: only meaningful in `--verify` mode, do not output an error message if the first argument is not a valid object name, exit with non-zero status silently instead. Note the precision of "the first argument" — this is about one name at a time, which is what `--verify` is for.

And `git diff` on its exit codes: `--exit-code` makes the program exit with codes similar to diff, 1 if there were differences and 0 if there were none, and `--quiet` disables all output and implies `--exit-code`. Neither sentence mentions 128, because 128 is not a diff result; it is the command failing to run, and telling the two apart is the script's job.

The next lesson turns from what Git is told to what Git does with it: the trace machinery, and what it shows about where the time goes.

```task
id: rvs-which-side-of-the-dashes
title: Put the dashes on the right side
goal: |
  `~/lab/debugging-and-automation/sides` holds `yard`, a repository with a branch and a file both called `report`, and a tracked file called `-v.txt`.

  Ask four questions that the argument alone cannot answer. Write four files in the lab directory:

  - `rev.txt`: the subject line of the newest commit on the branch `report`;
  - `path.txt`: the subject line of the newest commit that touched the file `report`;
  - `err.txt`: the first line Git prints when you ask for `git log` on `report` with no separator at all;
  - `dash.txt`: the subject line of the commit that added `-v.txt`.
hints:
  - '`--format=%s` prints just the subject, and `-1` stops after one commit.'
  - 'Revisions go before the separator and paths go after it; one of the first two needs it on each side.'
  - 'The error goes to standard error, so redirect it before taking the first line.'
  - 'A pathname beginning with a dash needs the separator too, or it is parsed as an option.'
checks:
  - name: The branch, whose tip is two commits back
    run: "cd /home/learner/lab/debugging-and-automation/sides && cat rev.txt"
    expect: "the daily report"
  - name: The file, last changed at the tip
    run: "cd /home/learner/lab/debugging-and-automation/sides && cat path.txt"
    expect: "a busier day"
  - name: And without a separator Git refuses to choose
    run: "cd /home/learner/lab/debugging-and-automation/sides && cat err.txt"
    expect: "fatal: ambiguous argument 'report': both revision and filename"
  - name: The option-shaped pathname needs the same treatment
    run: "cd /home/learner/lab/debugging-and-automation/sides && cat dash.txt"
    expect: "a file named like an option"
setup: |
  AMBIG_DIR=/home/learner/lab/debugging-and-automation/sides
  @include shared/ambig-start.sh
solution: |
  cd ~/lab/debugging-and-automation/sides/yard
  git log -1 --format=%s report -- > ../rev.txt
  git log -1 --format=%s -- report > ../path.txt
  git log --oneline report 2>&1 | head -1 > ../err.txt
  git log -1 --format=%s -- -v.txt > ../dash.txt
```

```task
id: rvs-peel-to-the-type
title: Make sure a name is the kind of thing you need
goal: |
  `~/lab/debugging-and-automation/peel` holds the same repository, with an annotated tag `v1`.

  `git rev-parse --verify` promises an object, not a kind of object. Show what that means in four files in the lab directory:

  - `tagobj.txt`: the object type that the name `v1` resolves to;
  - `commit.txt`: the first seven characters of the commit id that `v1` peels to;
  - `blob.txt`: the object type that the name `main:README.md` resolves to;
  - `peelfail.txt`: the exit status of `git rev-parse --verify` when you ask it to peel `main:README.md` to a commit.
hints:
  - '`git cat-file -t` prints the type of whatever a name resolves to.'
  - 'The peeling operator is a caret followed by the type in braces; quote the whole argument so the shell leaves the braces alone.'
  - 'A blob cannot be peeled to a commit, and the failure is the point.'
  - 'Send both output streams somewhere else before recording the status, so only the number lands in the file.'
checks:
  - name: An annotated tag is its own object
    run: "cd /home/learner/lab/debugging-and-automation/peel && cat tagobj.txt"
    expect: "tag"
  - name: Which peels to the commit it points at
    run: "cd /home/learner/lab/debugging-and-automation/peel && cat commit.txt"
    expect: "1557738"
  - name: And a path expression verifies happily as a blob
    run: "cd /home/learner/lab/debugging-and-automation/peel && cat blob.txt"
    expect: "blob"
  - name: That one cannot be peeled to a commit
    run: "cd /home/learner/lab/debugging-and-automation/peel && cat peelfail.txt"
    expect: "128"
setup: |
  AMBIG_DIR=/home/learner/lab/debugging-and-automation/peel
  @include shared/ambig-start.sh
solution: |
  cd ~/lab/debugging-and-automation/peel/yard
  git cat-file -t v1 > ../tagobj.txt
  git rev-parse --verify "v1^{commit}" | cut -c1-7 > ../commit.txt
  git cat-file -t "main:README.md" > ../blob.txt
  git rev-parse --verify "main:README.md^{commit}" > /dev/null 2>&1; echo $? > ../peelfail.txt
```

```task
id: rvs-close-the-option-gap
title: Stop an argument from becoming an option
goal: |
  `~/lab/debugging-and-automation/fence` holds the same repository, with one uncommitted change and nothing staged.

  Measure what an option-shaped argument does to two commands, with and without the boundary that stops it. Write four files in the lab directory:

  - `leak.txt`: how many object ids `git rev-parse --verify --all` writes to standard output;
  - `fenced.txt`: how many it writes when the same argument is placed after the end-of-options marker;
  - `cached.txt`: the exit status of `git diff --quiet` and then of `git diff --quiet --cached`, the two numbers on one line;
  - `fencederr.txt`: the first line Git prints when `--cached` is placed after the end-of-options marker instead.
hints:
  - 'Count the ids on standard output only — send standard error somewhere else first, or the error line joins the count.'
  - 'Record each status in a variable on the line after the command that produced it; anything in between overwrites it.'
  - 'The marker is a long option whose name says what it does, and everything after it is an argument.'
  - 'For the last file the message is on standard error, so redirect before taking the first line.'
checks:
  - name: Every ref in the repository, on standard output
    run: "cd /home/learner/lab/debugging-and-automation/fence && cat leak.txt"
    expect: "5"
  - name: And nothing at all once it cannot be an option
    run: "cd /home/learner/lab/debugging-and-automation/fence && cat fenced.txt"
    expect: "0"
  - name: One says changed, the other says clean
    run: "cd /home/learner/lab/debugging-and-automation/fence && cat cached.txt"
    expect: "1 0"
  - name: Fenced off, it is rejected rather than obeyed
    run: "cd /home/learner/lab/debugging-and-automation/fence && cat fencederr.txt"
    expect: "fatal: option '--cached' must come before non-option arguments"
setup: |
  AMBIG_DIR=/home/learner/lab/debugging-and-automation/fence
  @include shared/ambig-start.sh
solution: |
  cd ~/lab/debugging-and-automation/fence/yard
  git rev-parse --verify --all 2>/dev/null | wc -l > ../leak.txt
  git rev-parse --verify --end-of-options --all 2>/dev/null | wc -l > ../fenced.txt
  git diff --quiet; a=$?; git diff --quiet --cached; b=$?; echo "$a $b" > ../cached.txt
  git diff --quiet --end-of-options --cached 2>&1 | head -1 > ../fencederr.txt
```

```task
id: rvs-tell-the-codes-apart
title: Read a diff status three ways
goal: |
  `~/lab/debugging-and-automation/statuses` holds the same repository, with `README.md` modified and `report` unchanged.

  `git diff --quiet` answers with its exit status, and one of its three answers is not an answer at all. Write two files and one script in the lab directory:

  - `dirty.txt`: the exit status of `git diff --quiet` with no arguments;
  - `broken.txt`: the exit status of `git diff --quiet nosuchrev`;
  - `check.sh`: a shell script, run from the repository, that passes its own arguments to `git diff --quiet` and prints `clean` for status 0, `changed` for status 1, and `failed with` followed by the status for anything else.
hints:
  - 'Capture the status into a variable on the line immediately after the command, then dispatch on it with `case`.'
  - 'A script that runs `git diff --quiet` under `set -e` exits before it can interpret anything, so leave `set -e` out of this one.'
  - 'Pass the script own arguments through with the usual all-arguments variable, quoted.'
  - 'Write the script in the lab directory but let the checks run it from inside `yard`, so plain `git` commands find the repository.'
checks:
  - name: A modified working tree is a difference, not a failure
    run: "cd /home/learner/lab/debugging-and-automation/statuses && cat dirty.txt"
    expect: "1"
  - name: A revision that does not exist is a failure
    run: "cd /home/learner/lab/debugging-and-automation/statuses && cat broken.txt"
    expect: "128"
  - name: The script reads the ordinary case
    run: "cd /home/learner/lab/debugging-and-automation/statuses/yard && sh ../check.sh"
    expect: "changed"
  - name: And does not mistake a broken command for a change
    run: "cd /home/learner/lab/debugging-and-automation/statuses/yard && sh ../check.sh nosuchrev"
    expect: "failed with 128"
setup: |
  AMBIG_DIR=/home/learner/lab/debugging-and-automation/statuses
  @include shared/ambig-start.sh
solution: |
  cd ~/lab/debugging-and-automation/statuses/yard
  git diff --quiet; echo $? > ../dirty.txt
  git diff --quiet nosuchrev 2>/dev/null; echo $? > ../broken.txt
  printf "%s\n" "git diff --quiet \"\$@\"" "st=\$?" "case \$st in" "  0) echo clean ;;" "  1) echo changed ;;" "  *) echo \"failed with \$st\" ;;" "esac" > ../check.sh
  sh ../check.sh
```

```quiz
id: rvs-which-side-means-what
question: "A repository has a branch called `report` and a tracked file called `report`. What is the difference between `git log report --` and `git log -- report`?"
options:
  - id: a
    text: "The first asks for the history of the branch; the second asks for the commits that touched the file"
    correct: true
  - id: b
    text: "They are the same; the separator only tells Git that the argument list has ended"
  - id: c
    text: "The first is the file and the second is the branch, since paths come first in Git's argument order"
  - id: d
    text: "The first is valid and the second is an error, because a path cannot be given without a revision"
explanation: |
  Everything before the separator is a revision and everything after it is a path, so moving it moves the meaning of the argument. Without it the command cannot be answered at all: Git will guess when only one reading is possible, but when both are, it errors out and tells you to disambiguate. The two answers really are different — in this lesson's repository the branch is two commits behind the tip, so the branch reading and the file reading return different commits — and nothing in the output of either would tell you that you got the one you did not want.
```

```quiz
id: rvs-tags-beat-branches
question: "A repository has both a branch `dup` and a tag `dup`. A script runs `git rev-parse --verify --quiet dup` and uses the id it prints. What does it get?"
options:
  - id: a
    text: "The tag's object id, with no warning, because `refs/tags/` is searched before `refs/heads/` and `--quiet` suppresses the ambiguity warning along with the error message"
    correct: true
  - id: b
    text: "The branch's object id, because a branch is the more specific kind of ref"
  - id: c
    text: "Nothing, and a nonzero status, because `--verify` refuses an ambiguous name"
  - id: d
    text: "Both ids, one per line, leaving the script to choose"
explanation: |
  The resolution order is fixed and documented in six rules: the special files in the git directory, then `refs/<name>`, then `refs/tags/<name>`, then `refs/heads/<name>`, then the two remote forms. Tags are rule three and branches are rule four, so the tag wins. Run without `--quiet`, `git rev-parse` prints a warning that the refname is ambiguous before printing the id — and that warning is the only sign anything was decided for you. Adding `--quiet` to make the script tidy removes it. The way out is not to rely on the order: say `refs/heads/dup` or `refs/tags/dup`, or run `git show-ref dup` first and refuse when it returns more than one line.
```

```quiz
id: rvs-verify-is-not-enough
question: "A deployment script does `oid=$(git rev-parse --verify \"$input\")` and checks the exit status. Which input gets through and still breaks something downstream?"
options:
  - id: a
    text: "`main:README.md`, which verifies as a blob — `--verify` guarantees that one object exists, not that it is a commit"
    correct: true
  - id: b
    text: "An empty string, which verifies as `HEAD`"
  - id: c
    text: "A branch name containing a slash, which `--verify` accepts but cannot resolve"
  - id: d
    text: "A short object id, which `--verify` expands to the wrong object when it is ambiguous"
explanation: |
  `--verify` checks that exactly one parameter was given and that it names something in the object database. A path expression such as `main:README.md` satisfies both: the blob exists, the id is printed, the status is zero. So does an annotated tag, which returns the tag object rather than the commit it points at — something later in the script then asks for a commit and gets a type error far from the cause. The fix is in the same manual paragraph: add the peeling operator and ask for what you need, `"$input^{commit}"`. A tag peels through to its commit, a blob fails immediately, and the check now matches the use.
```

```quiz
id: rvs-one-is-not-a-failure
question: "A script under `set -e` runs `git diff --quiet` and then interprets the result. It exits silently, printing nothing. Why?"
options:
  - id: a
    text: "`git diff --quiet` exits 1 when there are differences, and under `set -e` a nonzero status outside a condition ends the script before the interpreting line runs"
    correct: true
  - id: b
    text: "`--quiet` suppresses output, so the script ran to the end and simply printed nothing"
  - id: c
    text: "`git diff` exits 1 only when it fails, so the repository must be corrupt"
  - id: d
    text: "`set -e` does not apply to Git commands, so something else in the script exited"
explanation: |
  Exit 1 from `git diff --quiet` is the answer to the question, not a failure: 0 means no differences and 1 means there were some. `set -e` cannot tell the two apart, so it treats the answer as an error and ends the script — which looks exactly like a missing tool, since nothing is printed. Exit 128 is the one that really is a failure, and it is what you get for a revision that does not exist. Capture the status into a variable on the line immediately after the command, before anything else can overwrite it, and dispatch with a `case`: zero and one are answers, and everything else is reported and passed outwards.
```
