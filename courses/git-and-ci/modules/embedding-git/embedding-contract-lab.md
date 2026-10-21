---
id: embedding-contract-lab
title: "An embedding contract"
summary: "An endpoint that reports on a repository takes three strings from a stranger — a repository name, a revision and a path — and every one of them is an input to a program that was designed for a developer at a terminal. This lesson builds that endpoint twice. The first version joins the name onto a base directory, passes the revision straight to `git rev-parse`, and returns whatever came back; it serves a filesystem path, reads a repository outside its allow-list, and forwards Git's errors verbatim. The second validates the three inputs, uses `--end-of-options` and `^{commit}`, asks for the size before the content, discards standard error, and answers with one of a small set of statuses. Ten cases are run through both."
minutes: 110
objectives:
  - "Name the three untrusted inputs of a repository-inspection endpoint and what each one can do"
  - "See why a command that fails can still write to standard output, and why the exit status is the authority"
  - "Use `--end-of-options` so that a revision beginning with a dash is a revision and not an option"
  - "Resolve a name to a directory with an allow-list rather than a path join, and say why a prefix check is not enough"
  - "Pin the expected type with `^{commit}` and tell exit 1 from exit 128"
  - "Keep Git's error messages out of a response, and normalise them to a fixed set of statuses"
  - "Ask for an object's size before its content, and bound every call with a timeout and a fixed environment"
sources:
  - title: "gitcli(7)"
    url: https://git-scm.com/docs/gitcli
  - title: "git-rev-parse(1)"
    url: https://git-scm.com/docs/git-rev-parse
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
resources:
  - title: "git-cat-file(1)"
    url: https://git-scm.com/docs/git-cat-file
    kind: reference
    note: "`-e` for existence, `-s` for size, `-t` for type, and their exit statuses."
  - title: "Python subprocess"
    url: https://docs.python.org/3/library/subprocess.html
    kind: docs
    note: "`run` with a list of arguments, a timeout and no shell."
---

## Three inputs from a stranger

```console runnable
$ ls; ls repos
repos
tools
unlisted
alpha
beta

$ cat tools/cases.txt
alpha HEAD docs/readme.md
beta v1 core.txt
alpha HEAD large.txt
alpha HEAD docs/missing.md
alpha nosuchbranch core.txt
alpha --show-toplevel core.txt
alpha HEAD ../unlisted/core.txt
alpha HEAD /etc/hostname
../unlisted HEAD core.txt
gamma HEAD core.txt

$ git -C repos/alpha log --oneline; git -C repos/alpha ls-files
d7b1e10 the first import
core.txt
docs/readme.md
large.txt

$ git -C repos/alpha cat-file -s HEAD:large.txt
200000
```

The lab holds two repositories meant to be served, `repos/alpha` and `repos/beta`, one that is not — `unlisted`, sitting next to `repos/` rather than inside it — and a table of ten requests to try. Each repository has a `core.txt`, a `docs/readme.md`, a `large.txt` of two hundred thousand bytes, and a tag.

The endpoint being built answers one question: for a given repository, revision and path, what object is that and how big is it. Three strings arrive from outside, and each one is about to become an argument to a program written for a developer at a terminal, which is a different audience with different assumptions.

The repository name chooses a directory on your filesystem. The revision is a small language — `gitrevisions(7)` describes branches, tags, raw ids, `HEAD@{1}` for the reflog, `:/text` to search commit messages — and all of it is available unless you decide otherwise. The path chooses a file inside a tree, and the syntax that selects it has rules about leading slashes and `..` that are not the ones you are thinking of.

None of this is exotic. It is the ordinary shape of every internal tool that shows a file from a repository, and the ordinary way those tools go wrong.

## The version everybody writes first

```console runnable
$ cat tools/naive.py
"""An inspection endpoint written the way they usually start out."""

import os
import subprocess
import sys

BASE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "repos")


def run(repository, *args):
    where = os.path.join(BASE, repository)
    done = subprocess.run(
        ["/usr/bin/git", "-C", where, *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    return done.stdout.decode().strip() or done.stderr.decode().strip()


repository, revision, path = sys.argv[1], sys.argv[2], sys.argv[3]
print(run(repository, "rev-parse", "--verify", revision))
print(run(repository, "cat-file", "-p", "%s:%s" % (revision, path)))

$ python3 tools/naive.py alpha HEAD docs/readme.md
d7b1e1072630308399e612a12a14ffd569a72f3a
the readme of alpha

$ python3 tools/naive.py alpha --show-toplevel core.txt 2>&1 | head -3
/home/learner/lab/embedding-git/contract-lab/repos/alpha
error: unknown option `show-toplevel:core.txt'
usage: git cat-file <type> <object>

$ python3 tools/naive.py ../unlisted HEAD core.txt
88eec68ccdd5e0a79805d0845fc915c35a049031
this content was never meant to be served

$ python3 tools/naive.py alpha HEAD docs/missing.md
d7b1e1072630308399e612a12a14ffd569a72f3a
fatal: path 'docs/missing.md' does not exist in 'HEAD'
```

Twenty lines, no shell, arguments passed as a list. By the standard of the harness from earlier in this module it already does the important thing right: there is no string being handed to `sh`. And it is still wrong in four separate ways, three of which the first request does not reveal, because the first request works perfectly.

The second request asks for the revision `--show-toplevel`, and the endpoint returns `/home/learner/lab/embedding-git/contract-lab/repos/alpha`. A string the caller supplied has been read by `git rev-parse` as an option, and the option prints where the repository lives on your disk. Look at the code to see how it got out: `run` returns `done.stdout` when it is non-empty and falls back to stderr. It never looks at the exit status. Git failed here — but it printed something first.

The third request names the repository `../unlisted`, which `os.path.join` turns into a directory outside `repos/`, and the content of a repository that was never on the list comes back.

The fourth asks for a path that does not exist, and the endpoint forwards Git's complaint. Harmless in this case; the same code path forwards `fatal: '../unlisted/core.txt' is outside repository at '/home/learner/…'`, which tells a stranger your directory layout.

Four problems: an input read as an option, an output trusted without its exit status, a name turned into a path, and errors forwarded verbatim. Each gets a section.

## A revision that is an option

```console runnable
$ cd repos/alpha

$ git rev-parse --verify --show-toplevel; print "exit $?"
fatal: Needed a single revision
/home/learner/lab/embedding-git/contract-lab/repos/alpha
exit 128

$ git rev-parse --verify --end-of-options --show-toplevel; print "exit $?"
fatal: Needed a single revision
exit 128

$ git rev-parse --verify -q; print "a revision of -q, exit $?"
a revision of -q, exit 1

$ git rev-parse --verify --end-of-options -q; print "the same with --end-of-options, exit $?"
fatal: Needed a single revision
the same with --end-of-options, exit 128

$ cd $L
```

Away from the endpoint, with Git alone, so there is no doubt about where the behaviour comes from.

`git rev-parse --verify --show-toplevel` prints `fatal: Needed a single revision` to standard error, prints the repository's absolute path to standard output, and exits 128. Both halves are true at once, and that is the whole trap: a program that reads stdout and skips the status gets a plausible-looking answer out of a failed command.

Add `--end-of-options` and the same string is a revision rather than an option. Git looks for an object called `--show-toplevel`, does not find one, and prints nothing at all on standard output.

The second pair is quieter and more interesting. A revision of `-q` without `--end-of-options` is eaten as `--quiet`, leaving no revision at all; `--verify` has nothing to verify and exits 1 in silence. An endpoint that maps exit 1 to "revision not found" reports a missing revision, which is not what happened. With `--end-of-options` the same input exits 128 — a different category, correctly.

So `--end-of-options` is not only about dangerous options. It is about the boundary between what you meant and what the user sent, and `gitcli(7)` recommends it in those words for exactly this case.

## A name is not a path

```console runnable
$ cat tools/naming.py
"""Two ways to turn a name from a stranger into a directory."""

import os

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASE = os.path.join(HERE, "repos")
ALLOWED = {
    "alpha": os.path.join(BASE, "alpha"),
    "beta": os.path.join(BASE, "beta"),
}

for name in ["alpha", "gamma", "../unlisted"]:
    joined = os.path.normpath(os.path.join(BASE, name))
    print("%-13s join gives %-14s under repos: %-5s  in the allow-list: %s" % (
        name,
        joined[len(HERE) + 1:],
        joined.startswith(BASE + os.sep),
        name in ALLOWED,
    ))

$ python3 tools/naming.py
alpha         join gives repos/alpha    under repos: True   in the allow-list: True
gamma         join gives repos/gamma    under repos: True   in the allow-list: False
../unlisted   join gives unlisted       under repos: False  in the allow-list: False

$ sed -n "/^ALLOWED/,/^}/p" tools/endpoint.py
ALLOWED = {
    "alpha": os.path.join(HERE, "repos", "alpha"),
    "beta": os.path.join(HERE, "repos", "beta"),
}
```

Three names, resolved two ways.

Joining is the obvious implementation and it is wrong twice over. `../unlisted` normalises to a directory outside `repos/` entirely. And `gamma` — a name that is perfectly well-behaved, stays inside `repos/`, and is simply not a repository you serve — passes a check for staying inside the base directory with no trouble at all.

That second case is the one worth sitting with, because it is the argument against the usual fix. Having been bitten by `..`, people add a prefix check: resolve the path, confirm it starts with the base directory, proceed. It stops the traversal and still answers yes to every directory anybody creates under `repos/` from now on, including ones put there by another part of the system.

The allow-list answers no to both, for the same reason: the question it asks is not "where did this string end up" but "is this one of the names I serve". Two keys in a dictionary. When the set is not fixed — one repository per project, say — the lookup becomes a query against the table that already knows which projects exist, and the shape stays the same: resolve the name against a list of things that exist, and let the filesystem path be something your program computed rather than something the caller influenced.

## Say what type you expect

```console runnable
$ cd repos/alpha

$ git rev-parse --verify --quiet --end-of-options "HEAD^{commit}"
d7b1e1072630308399e612a12a14ffd569a72f3a

$ git rev-parse --verify --quiet --end-of-options "v1^{commit}"
d7b1e1072630308399e612a12a14ffd569a72f3a

$ BLOB=$(git rev-parse HEAD:core.txt); print $BLOB
fbbee861521bd5355538b096fa3998541cd33909

$ git rev-parse --verify --quiet --end-of-options "$BLOB^{commit}"; print "a blob asked for as a commit, exit $?"
error: fbbee861521bd5355538b096fa3998541cd33909^{commit}: expected commit type, but the object dereferences to blob type
a blob asked for as a commit, exit 1

$ git rev-parse --verify --quiet --end-of-options nosuchthing; print "a name that is not there, exit $?"
a name that is not there, exit 1

$ git cat-file -e 0000000000000000000000000000000000000000; print "a well-formed id that is absent, exit $?"
a well-formed id that is absent, exit 1

$ git cat-file -e "not an id"; print "an id that is not well formed, exit $?"
fatal: Not a valid object name not an id
an id that is not well formed, exit 128

$ cd $L
```

`git rev-parse --verify --quiet --end-of-options <revision>^{commit}` is the whole resolution step, and every part of it is load-bearing.

`--verify` means exactly one argument that names an object, or an error. The `^{commit}` suffix means dereference until you reach a commit, which is what makes `v1` — a tag — come back as the commit it points at, and what makes a blob id fail rather than succeed as something unexpected. The error says so precisely: expected commit type, but the object dereferences to blob type. [[git-internals]] is the module for the object types this is peeling through.

Then the exit statuses, which are the endpoint's error taxonomy:

A blob where a commit was wanted exits 1. A name that resolves to nothing exits 1. `git cat-file -e` on a well-formed object id that is not in the database exits 1. And `git cat-file -e` on a string that is not an object name at all exits **128**.

One and 128 mean different things, consistently: 1 is a question Git understood and answered no to, 128 is a question Git could not make sense of. An endpoint that collapses them reports "not found" for malformed input, which is how a caller spends an afternoon looking for a file that was never a valid name. Note also that `--quiet` suppresses the "needed a single revision" message but not the type error, which is one more reason the harness discards standard error rather than relying on it to be empty.

## Paths, and the errors you must not forward

```console runnable
$ cd repos/alpha

$ git cat-file -e "HEAD:../unlisted/core.txt"; print "exit $?"
fatal: '../unlisted/core.txt' is outside repository at '/home/learner/lab/embedding-git/contract-lab/repos/alpha'
exit 128

$ git cat-file -e "HEAD:/etc/hostname"; print "exit $?"
fatal: path '/etc/hostname' exists on disk, but not in 'HEAD'
exit 128

$ git cat-file -e "HEAD:docs/missing.md"; print "exit $?"
fatal: path 'docs/missing.md' does not exist in 'HEAD'
exit 128

$ cd $L
```

Git is stricter about paths than you might expect, and that is good news.

`HEAD:../unlisted/core.txt` is refused: the path is outside the repository. `HEAD:/etc/hostname` is refused too, and the message is the interesting one — the path exists on disk but not in `HEAD`. The tree lookup never left the repository; Git is telling you why it cannot answer.

So the tree really is a closed world, and a path cannot walk out of it. The validation in the endpoint is not there to stop Git doing something dangerous. It is there to make the answer a status you chose rather than a sentence Git wrote.

Because look at those three messages as a response to a stranger. The first contains your directory layout. The second confirms whether a given absolute path exists on the server's disk, which turns your endpoint into a filesystem oracle for anyone patient enough to ask it a few thousand times. The third is harmless. You cannot tell which is which by looking at the exit status, and new Git versions write new messages.

Hence the rule, and it is the one rule in this lesson with no exceptions: **Git's standard error is for your logs, never for your response.** Capture it, log it with the request id, and return a status from a set you defined and can enumerate.

## Size, time and environment

```console runnable
$ sed -n "/^def environment/,/^    return env/p" tools/endpoint.py
def environment():
    env = dict(os.environ)
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["GIT_OPTIONAL_LOCKS"] = "0"
    env["GIT_PAGER"] = "cat"
    env["LC_ALL"] = "C"
    return env

$ sed -n "/^def git(/,/^    return done.returncode, done.stdout/p" tools/endpoint.py
def git(where, *args, timeout=10):
    done = subprocess.run(
        [GIT, "-C", where, "--no-pager", *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=environment(),
        timeout=timeout,
    )
    return done.returncode, done.stdout

$ cd repos/alpha; git cat-file -s HEAD:large.txt; git cat-file -s HEAD:core.txt; cd $L
200000
11

$ grep -n "LIMIT" tools/endpoint.py
14:LIMIT = 65536
63:    if size > LIMIT:
```

Three more things the harness does before it is fit to face traffic.

The environment is fixed rather than inherited: no terminal prompt, so a command that wants credentials fails instead of hanging; no optional locks, so a read does not write; a pager of `cat` and `--no-pager` as well; and `LC_ALL=C`, so the messages and sort orders you parse are the ones you tested against. [[configuration-and-credentials]] covers what these would otherwise pick up from the user running the process.

Every call has a timeout. `subprocess.run` raises when it expires, and a request that hangs becomes an error instead of a worker that never comes back.

And size is asked for before content. `git cat-file -s` on the two hundred thousand byte file costs nothing and returns a number; `git cat-file -p` on the same object would put all of it in your process's memory before you had any chance to decide you did not want it. The limit here is 65536 bytes, named once at the top of the file, and the endpoint reports `too-large` with the real size rather than truncating silently — the caller learns the object exists and why they are not getting it.

## The contract, and ten cases

```console runnable
$ sed -n "/^def inspect/,/^print/p" tools/endpoint.py
def inspect(repository, revision, path):
    where = ALLOWED.get(repository)
    if where is None:
        return "no-such-repository"
    if not REVISION.match(revision):
        return "bad-revision"
    if path.startswith("/") or ".." in path.split("/") or path == "":
        return "bad-path"

    status, out = git(where, "rev-parse", "--verify", "--quiet", "--end-of-options",
                      revision + "^{commit}")
    if status != 0:
        return "no-such-revision"
    commit = out.decode().strip()

    status, out = git(where, "rev-parse", "--verify", "--quiet", "--end-of-options",
                      "%s:%s" % (commit, path))
    if status != 0:
        return "no-such-path"
    blob = out.decode().strip()

    status, out = git(where, "cat-file", "-s", blob)
    if status != 0:
        return "no-such-object"
    size = int(out)
    if size > LIMIT:
        return "too-large commit=%s blob=%s bytes=%d" % (commit[:12], blob[:12], size)

    return "ok commit=%s blob=%s bytes=%d" % (commit[:12], blob[:12], size)


print(inspect(sys.argv[1], sys.argv[2], sys.argv[3]))

$ sh tools/run-cases.sh tools/endpoint.py
alpha          HEAD             docs/readme.md         -> ok commit=d7b1e1072630 blob=a94dd01c1f43 bytes=20
beta           v1               core.txt               -> ok commit=c4b42e5c072a blob=fbbee861521b bytes=11
alpha          HEAD             large.txt              -> too-large commit=d7b1e1072630 blob=a213aa40f11f bytes=200000
alpha          HEAD             docs/missing.md        -> no-such-path
alpha          nosuchbranch     core.txt               -> no-such-revision
alpha          --show-toplevel  core.txt               -> bad-revision
alpha          HEAD             ../unlisted/core.txt   -> bad-path
alpha          HEAD             /etc/hostname          -> bad-path
../unlisted    HEAD             core.txt               -> no-such-repository
gamma          HEAD             core.txt               -> no-such-repository
```

The whole function is twenty-eight lines, and it reads as a list of decisions in the order they have to be made.

The three inputs are validated before any process starts: the repository against the allow-list, the revision against a pattern, the path against a rule. The pattern is the policy, and it is worth reading as such — the first character must be alphanumeric, which rules out everything beginning with a dash, and the permitted set leaves out `:` and `@`, which rules out `HEAD@{1}` and `:/some message`. If your endpoint should serve reflog entries, you widen the pattern deliberately. It is a decision in a line of code rather than an accident of what Git happens to accept.

Then the revision is resolved to a commit, the path to a blob, the blob to a size, and only then does the result come back. Every step checks the status, no step reads standard error, and every return value is one of eight fixed strings.

Ten cases, ten answers, and nothing in any of them that the caller did not already know: two successes with ids and sizes, one `too-large` with the size, one missing path, one missing revision, two bad inputs, two unknown repositories. The two requests that defeated the naive version — `--show-toplevel` and `../unlisted` — are refused at the door by the pattern and the allow-list, before a process is started.

That is the module's conclusion. Subprocess or library is a question about speed and types; this is the question about input, and the answer does not change with the choice. Validate what arrives, say what type you expect, bound what you will do, and answer in a vocabulary you defined. [[hosting-and-transports]] is where the same discipline applies to serving repositories rather than reading them.

## What the manual says

```console runnable
$ MANWIDTH=78 git help cli 2>/dev/null | col -bx | sed -n "/^       o   Because -- disambiguates revisions and paths in some commands, it$/,+11p"
       o   Because -- disambiguates revisions and paths in some commands, it
           cannot be used for those commands to separate options and
           revisions. You can use --end-of-options for this (it also works
           for commands that do not distinguish between revisions in paths,
           in which case it is simply an alias for --).

           When writing a script that is expected to handle random
           user-input, it is a good practice to make it explicit which
           arguments are which by placing disambiguating -- at appropriate
           places.

       o   Many commands allow wildcards in paths, but you need to protect

$ MANWIDTH=78 git help rev-parse 2>/dev/null | col -bx | sed -n "/^       --verify$/,+4p"
       --verify
           Verify that exactly one parameter is provided, and that it can be
           turned into a raw 20-byte SHA-1 that can be used to access the
           object database. If so, emit it to the standard output; otherwise,
           error out.

$ MANWIDTH=78 git help cat-file 2>/dev/null | col -bx | sed -n "/^       -e$/,+3p"
       -e
           Exit with zero status if <object> exists and is a valid object. If
           <object> is of an invalid format, exit with non-zero status and
           emit an error on stderr.

$ MANWIDTH=78 git help revisions 2>/dev/null | col -bx | sed -n "/^       <rev>:<path>, e.g. HEAD:README, master:.\/README$/,+4p"
       <rev>:<path>, e.g. HEAD:README, master:./README
           A suffix : followed by a path names the blob or tree at the given
           path in the tree-ish object named by the part before the colon. A
           path starting with ./ or ../ is relative to the current working
           directory. The given path will be converted to be relative to the

$ MANWIDTH=78 git help revisions 2>/dev/null | col -bx | sed -n "/^       <rev>^{<type>}, e.g. v0.99.8^{commit}$/,+4p"
       <rev>^{<type>}, e.g. v0.99.8^{commit}
           A suffix ^ followed by an object type name enclosed in brace pair
           means dereference the object at <rev> recursively until an object
           of type <type> is found or the object cannot be dereferenced
           anymore (in which case, barf). For example, if <rev> is a
```

Five passages, and the first is a recommendation rather than a description.

`gitcli(7)`: because `--` disambiguates revisions and paths in some commands, it cannot also separate options from revisions, and `--end-of-options` exists for that — followed by the sentence worth quoting in a code review: when writing a script that is expected to handle random user-input, it is good practice to make it explicit which arguments are which.

`git-rev-parse(1)` on `--verify`: verify that exactly one parameter is provided and that it can be turned into a raw object id usable against the object database; if so emit it to standard output, otherwise error out. Exactly one, and an object that exists.

`git-cat-file(1)` on `-e`: exit with zero status if the object exists and is a valid object; if it is of an invalid format, exit with non-zero status and emit an error on stderr. Two different failures in one sentence, which is the distinction between 1 and 128.

`gitrevisions(7)` on `<rev>:<path>`: a suffix colon followed by a path names the blob or tree at that path in the tree-ish before the colon, and a path starting with `./` or `../` is relative to the current working directory. That last clause is why a path from a caller is validated rather than trusted.

And on `<rev>^{<type>}`: dereference the object recursively until an object of the given type is found, or it cannot be dereferenced any further — in which case, in the manual's own word, barf. That is the behaviour the endpoint depends on when it writes `^{commit}`.

That completes the module. The next part of the course leaves one machine behind and starts on continuous integration: what a pipeline actually is, and how much of one you can run on your own laptop.

```task
id: lab-what-the-naive-one-gave-away
title: Record what the first version handed out
goal: |
  `~/lab/embedding-git/leaky` holds the lab, with `tools/naive.py` and `tools/endpoint.py`.

  Run both endpoints against the two requests that defeat the first one, and record what each gave back. Write four files in the lab directory:

  - `leak.txt`: the first line `tools/naive.py alpha --show-toplevel core.txt` prints, with the lab directory and the slash after it removed, so that only the part below the lab remains;
  - `escape.txt`: the second line `tools/naive.py ../unlisted HEAD core.txt` prints;
  - `hardened.txt`: two lines, what `tools/endpoint.py` answers for those same two requests, in that order;
  - `status.txt`: the exit status of `git rev-parse --verify --show-toplevel` run inside `repos/alpha`, which is what the first endpoint never looked at.
hints:
  - '`head -1` and `sed -n 2p` pick a single line out of a command that prints several.'
  - 'The lab directory is a long absolute path; `sed "s|$L/||"` removes it if `L` holds it.'
  - 'Append the second answer to `hardened.txt` rather than overwriting the first.'
  - 'Discard both streams of the `git rev-parse` and keep only `$?`.'
checks:
  - name: The path it should never have printed
    run: "cd /home/learner/lab/embedding-git/leaky && cat leak.txt"
    expect: "repos/alpha"
  - name: The repository it should never have opened
    run: "cd /home/learner/lab/embedding-git/leaky && cat escape.txt"
    expect: "this content was never meant to be served"
  - name: Two refusals instead
    run: "cd /home/learner/lab/embedding-git/leaky && cat hardened.txt"
    expect: |
      bad-revision
      no-such-repository
  - name: The status the first version ignored
    run: "cd /home/learner/lab/embedding-git/leaky && cat status.txt"
    expect: "128"
setup: |
  CONTRACT_DIR=/home/learner/lab/embedding-git/leaky
  @include shared/contract-start.sh
solution: |
  L=/home/learner/lab/embedding-git/leaky
  cd $L
  python3 tools/naive.py alpha --show-toplevel core.txt 2>/dev/null | head -1 | sed "s|$L/||" > $L/leak.txt
  python3 tools/naive.py ../unlisted HEAD core.txt 2>/dev/null | sed -n 2p > $L/escape.txt
  python3 tools/endpoint.py alpha --show-toplevel core.txt > $L/hardened.txt
  python3 tools/endpoint.py ../unlisted HEAD core.txt >> $L/hardened.txt
  git -C $L/repos/alpha rev-parse --verify --show-toplevel > /dev/null 2>&1
  echo $? > $L/status.txt
```

```task
id: lab-end-of-options
title: Measure what --end-of-options is worth
goal: |
  `~/lab/embedding-git/options` holds the lab. Work inside `repos/alpha`.

  Run `git rev-parse --verify --end-of-options <revision>` for each of these four revisions in order — `HEAD`, `-q`, `--show-toplevel`, `nosuchbranch` — and then run the `--show-toplevel` one again **without** `--end-of-options`. Write four files in the lab directory, not in the repository:

  - `statuses.txt`: four lines, the exit status of each of the four runs with `--end-of-options`;
  - `stdout.txt`: four lines, `nonempty` or `empty` for whether each of those four printed anything on standard output;
  - `without.txt`: the exit status of the `--show-toplevel` run made without `--end-of-options`;
  - `leaked.txt`: `yes` or `no`, whether that run printed anything on standard output.
hints:
  - 'Loop over the four revisions, and keep standard error out of the way with `2>/dev/null`.'
  - 'Capture standard output into a variable and test whether it is empty with `[ -z "$out" ]`.'
  - 'The exit status of a command whose output you captured with `$(...)` is still in `$?` on the next line.'
  - 'The last two files are about the same command as the third revision, run one more time without the guard.'
checks:
  - name: One revision, three refusals
    run: "cd /home/learner/lab/embedding-git/options && cat statuses.txt"
    expect: |
      0
      128
      128
      128
  - name: And nothing printed by any of the three
    run: "cd /home/learner/lab/embedding-git/options && cat stdout.txt"
    expect: |
      nonempty
      empty
      empty
      empty
  - name: It fails without the guard too
    run: "cd /home/learner/lab/embedding-git/options && cat without.txt"
    expect: "128"
  - name: But it fails after printing
    run: "cd /home/learner/lab/embedding-git/options && cat leaked.txt"
    expect: "yes"
setup: |
  CONTRACT_DIR=/home/learner/lab/embedding-git/options
  @include shared/contract-start.sh
solution: |
  L=/home/learner/lab/embedding-git/options
  cd $L/repos/alpha
  : > $L/statuses.txt
  : > $L/stdout.txt
  for rev in HEAD -q --show-toplevel nosuchbranch; do
      out=$(git rev-parse --verify --end-of-options "$rev" 2>/dev/null)
      echo $? >> $L/statuses.txt
      if [ -z "$out" ]; then
          echo empty >> $L/stdout.txt
      else
          echo nonempty >> $L/stdout.txt
      fi
  done
  out=$(git rev-parse --verify --show-toplevel 2>/dev/null)
  echo $? > $L/without.txt
  if [ -z "$out" ]; then echo no > $L/leaked.txt; else echo yes > $L/leaked.txt; fi
```

```task
id: lab-one-and-one-two-eight
title: Separate the two kinds of failure
goal: |
  `~/lab/embedding-git/statuses` holds the lab. Work inside `repos/alpha`.

  Git answers `no` and `I do not understand the question` with different exit statuses, and an endpoint has to keep them apart. Write four files in the lab directory:

  - `blob.txt`: the exit status of asking `git rev-parse --verify --quiet --end-of-options` for the blob at `HEAD:core.txt` with `^{commit}` appended to it;
  - `absent.txt`: the exit status of `git cat-file -e` on the all-zero object id, forty characters of `0`;
  - `malformed.txt`: the exit status of `git cat-file -e` on the string `not an id`;
  - `tag.txt`: the single word `same` if `v1^{commit}` and `HEAD` resolve to the same commit, or `different` if they do not.
hints:
  - 'Put the blob id in a variable first with `git rev-parse HEAD:core.txt`, then append the suffix when you use it.'
  - 'Braces are special to an interactive shell, so quote every revision that contains them.'
  - 'Send both output streams to `/dev/null` so that only the status remains.'
  - 'Resolve both revisions with `--verify` and compare the two strings.'
checks:
  - name: A blob is not a commit
    run: "cd /home/learner/lab/embedding-git/statuses && cat blob.txt"
    expect: "1"
  - name: A well-formed id that is simply not there
    run: "cd /home/learner/lab/embedding-git/statuses && cat absent.txt"
    expect: "1"
  - name: A string that was never an object name
    run: "cd /home/learner/lab/embedding-git/statuses && cat malformed.txt"
    expect: "128"
  - name: The tag peels to the commit
    run: "cd /home/learner/lab/embedding-git/statuses && cat tag.txt"
    expect: "same"
setup: |
  CONTRACT_DIR=/home/learner/lab/embedding-git/statuses
  @include shared/contract-start.sh
solution: |
  L=/home/learner/lab/embedding-git/statuses
  cd $L/repos/alpha
  BLOB=$(git rev-parse HEAD:core.txt)
  git rev-parse --verify --quiet --end-of-options "$BLOB^{commit}" > /dev/null 2>&1
  echo $? > $L/blob.txt
  git cat-file -e 0000000000000000000000000000000000000000 > /dev/null 2>&1
  echo $? > $L/absent.txt
  git cat-file -e 'not an id' > /dev/null 2>&1
  echo $? > $L/malformed.txt
  A=$(git rev-parse --verify --quiet --end-of-options 'v1^{commit}')
  B=$(git rev-parse --verify --quiet --end-of-options 'HEAD^{commit}')
  if [ "$A" = "$B" ]; then echo same > $L/tag.txt; else echo different > $L/tag.txt; fi
```

```task
id: lab-run-the-contract
title: Run the contract over every case
goal: |
  `~/lab/embedding-git/contract` holds the lab, including `tools/cases.txt` with ten requests and `tools/run-cases.sh`, which feeds a case file to an endpoint.

  Run the hardened endpoint over all ten and summarise what came back. Write four files in the lab directory:

  - `verdicts.txt`: ten lines, the first word of each answer, in the order the cases are listed;
  - `oks.txt`: how many answers began with `ok`;
  - `kinds.txt`: the distinct first words, sorted, each listed once;
  - `large.txt`: the number of bytes the endpoint reported for the request that was refused as too large.
hints:
  - '`sh tools/run-cases.sh tools/endpoint.py` prints one line per case; the answer is what follows the arrow.'
  - 'The verdict is the last field but one on an `ok` line and the last field on a refusal, so split on the arrow first and take the first word of what remains.'
  - '`awk` is not needed: `sed "s/.*-> //"` then `cut -d" " -f1` does it.'
  - 'The size is reported as `bytes=` followed by the number, on the only line that says `too-large`.'
checks:
  - name: Ten verdicts in order
    run: "cd /home/learner/lab/embedding-git/contract && cat verdicts.txt"
    expect: |
      ok
      ok
      too-large
      no-such-path
      no-such-revision
      bad-revision
      bad-path
      bad-path
      no-such-repository
      no-such-repository
  - name: Two of the ten succeeded
    run: "cd /home/learner/lab/embedding-git/contract && cat oks.txt"
    expect: "2"
  - name: Seven kinds of answer
    run: "cd /home/learner/lab/embedding-git/contract && cat kinds.txt"
    expect: |
      bad-path
      bad-revision
      no-such-path
      no-such-repository
      no-such-revision
      ok
      too-large
  - name: And the size it refused to send
    run: "cd /home/learner/lab/embedding-git/contract && cat large.txt"
    expect: "200000"
setup: |
  CONTRACT_DIR=/home/learner/lab/embedding-git/contract
  @include shared/contract-start.sh
solution: |
  L=/home/learner/lab/embedding-git/contract
  cd $L
  sh tools/run-cases.sh tools/endpoint.py > $L/answers.txt
  sed 's/.*-> //' $L/answers.txt | cut -d' ' -f1 > $L/verdicts.txt
  grep -c '^ok$' $L/verdicts.txt > $L/oks.txt
  sort -u $L/verdicts.txt > $L/kinds.txt
  grep 'too-large' $L/answers.txt | sed 's/.*bytes=//' > $L/large.txt
```

```quiz
id: lab-why-the-path-came-back
question: "An endpoint ran `git rev-parse --verify <revision>` with a revision of `--show-toplevel` supplied by the caller, and returned the repository's absolute path. Which two mistakes produced that, together?"
options:
  - id: a
    text: "The revision was parsed as an option because there was no `--end-of-options`, and the endpoint returned standard output without checking the exit status"
    correct: true
  - id: b
    text: "The revision was passed through a shell, which expanded it into a different command"
  - id: c
    text: "`--verify` is the wrong option for resolving a revision; `--quiet` would have prevented it"
  - id: d
    text: "`git rev-parse` printed the path on standard error, and the endpoint merged the two streams"
explanation: |
  Neither mistake is enough on its own. Git exited 128, so an endpoint that checked the status would have refused no matter what was parsed; and with `--end-of-options` the string would have been looked up as an object name, found nothing, and printed nothing on standard output. It took both. The lasting lesson is the second one: a Git command that fails can still have written to standard output before it failed, so the exit status is the authority and the output is only evidence once the status says zero. There was no shell anywhere in this, which is worth noting — avoiding `shell=True` is necessary and nowhere near sufficient.
```

```quiz
id: lab-prefix-is-not-allowlist
question: "An endpoint maps a repository name to a directory by joining it onto a base path, then checks that the result is still inside that base. Which request does this fail to stop?"
options:
  - id: a
    text: "A name like `gamma` that stays inside the base directory but is not a repository the service was meant to serve"
    correct: true
  - id: b
    text: "A name containing `..`, which normalises to a directory outside the base"
  - id: c
    text: "An absolute path, which replaces the base entirely when joined"
  - id: d
    text: "None — a prefix check after normalisation is sufficient"
explanation: |
  The prefix check does stop the traversal and the absolute path, which is why it feels like the fix. What it cannot do is distinguish the repositories you serve from every other directory that exists, or will exist, under that base — anything another part of the system drops there becomes reachable. The allow-list asks a different question: not "where did this string end up" but "is this one of the names I serve". When the set is not a literal dictionary it becomes a lookup in the table that already knows which projects exist, and the property that matters is the same — the filesystem path is computed by your program, not influenced by the caller.
```

```quiz
id: lab-one-versus-128
question: "`git cat-file -e` exits 1 for one input and 128 for another. What is the difference, and why should an endpoint keep it?"
options:
  - id: a
    text: "1 means a question Git understood and answered no to; 128 means Git could not parse the input at all — collapsing them reports a missing object for input that was never valid"
    correct: true
  - id: b
    text: "1 is a missing object and 128 is a missing repository; the endpoint needs both to pick a message"
  - id: c
    text: "128 always indicates a corrupt object database, which should be reported to an operator rather than the caller"
  - id: d
    text: "There is no reliable difference; Git's exit statuses above 1 are not documented"
explanation: |
  The all-zero object id is a perfectly well-formed name for an object that happens not to exist, and that is exit 1. The string `not an id` is not a name at all, and that is exit 128 with a message on standard error. `git-cat-file(1)` documents both in one sentence. The distinction matters at the other end of the wire: a caller told "not found" will look for a file that was never addressable, while a caller told "bad request" fixes their input. It is also why `rev-parse --verify --quiet` deserves care — `--quiet` silences the missing-revision message, not the wrong-type one, so the exit status remains the thing you branch on.
```

```quiz
id: lab-stderr-to-the-logs
question: "Why does the hardened endpoint discard Git's standard error instead of including it in failure responses?"
options:
  - id: a
    text: "Those messages are written for a developer at a terminal: they can contain server paths and reveal whether a given path exists on disk, and their wording changes between versions"
    correct: true
  - id: b
    text: "Git writes nothing useful to standard error once `--quiet` is given"
  - id: c
    text: "Reading both streams risks deadlocking the subprocess, so one must be discarded"
  - id: d
    text: "Standard error is not valid UTF-8 and cannot be safely included in a response"
explanation: |
  Compare the three refusals in this lesson: one names the repository's absolute directory, one confirms whether an absolute path exists on the server's disk — which makes the endpoint a filesystem oracle for anyone willing to ask repeatedly — and one is harmless. Nothing in the exit status tells you which you have, and a new Git version may reword all three. So the messages go to your logs, with a request id, where they are exactly what you want during an incident, and the response carries a status from a set you defined and can enumerate. Reading both streams is fine, incidentally, as long as you use `subprocess.run` or `communicate` rather than reading one pipe to exhaustion yourself.
```
