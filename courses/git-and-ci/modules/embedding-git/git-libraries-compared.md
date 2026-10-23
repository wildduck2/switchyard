---
id: git-libraries-compared
title: "libgit2, JGit and go-git"
summary: "libgit2 in C, JGit in Java and go-git in Go each reimplement Git rather than drive it, and none of the three is installed here — which is the right starting point, because what matters about them is not their API but the contract every reimplementation signs. This lesson measures the surface a library has to cover, builds six repositories whose only difference is a line of configuration, and watches `core.repositoryFormatVersion` and `extensions.*` decide which of them an implementation is allowed to open. Dulwich stands in as the live library: it reads SHA-256 and reftable, and refuses partial clone and an invented extension. Then three shapes of the same hundred questions are timed, and the process count is proved with a counting shim."
minutes: 100
objectives:
  - "Say what libgit2, JGit and go-git each are, and what reimplementing Git commits them to"
  - "Measure the surface of commands, configuration variables and on-disk formats a library has to cover"
  - "Read `core.repositoryFormatVersion` and `extensions.*` as the compatibility contract between a repository and an implementation"
  - "Build SHA-256 and reftable repositories and read what changes on disk, including the `refs/heads/.invalid` decoy"
  - "Predict which repositories a library will refuse, and check the prediction against its own allow-list"
  - "Gate a library call behind a configuration check and fall back to a subprocess"
  - "Compare one process per question, one batch process and one library process, and count the processes rather than trusting the clock"
sources:
  - title: "git-config(1), extensions.*"
    url: https://git-scm.com/docs/git-config
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
  - title: "Git repository format versions"
    url: https://git-scm.com/docs/repository-version
resources:
  - title: "libgit2"
    url: https://libgit2.org/
    kind: reference
    note: "The C reimplementation, and the bindings built on it."
  - title: "JGit"
    url: https://www.eclipse.org/jgit/
    kind: reference
    note: "The Java reimplementation behind Gerrit and EGit, and where reftable was designed."
  - title: "go-git"
    url: https://github.com/go-git/go-git
    kind: reference
    note: "The Go reimplementation, with a compatibility document listing what it supports."
  - title: "gitformat-pack(5)"
    url: https://git-scm.com/docs/gitformat-pack
    kind: spec
    note: "One of the on-disk formats a reimplementation has to read and write exactly."
---

## Three libraries that are not here

```console runnable
$ for t in cc gcc pkg-config java javac go cargo node; do command -v $t > /dev/null && echo "$t present" || echo "$t absent"; done
cc absent
gcc absent
pkg-config absent
java absent
javac absent
go absent
cargo absent
node absent

$ ls /usr/lib/*/libgit2* /usr/include/git2.h 2> /dev/null; print "ls exit $?"
ls exit 2

$ python3 -c "import pygit2" 2>&1 | tail -1
ModuleNotFoundError: No module named 'pygit2'

$ python3 -c "import dulwich; print(dulwich.__version__)"
(1, 1, 0)
```

No C compiler, no `pkg-config`, no libgit2 headers. No Java, so no JGit. No Go, so no go-git. `ls` exiting 2 is it failing to find a single one of the files it was asked about.

This is the honest state of the machine, and it is a better place to start than an API tour would be. The three libraries are not interchangeable with each other and none of them is interchangeable with Git, but what makes that true is not their function names. It is that each one **reimplements** Git rather than driving it, and every reimplementation signs the same contract with every repository it opens. That contract is installed here, and so is one library that signs it.

What the three are, from their own documentation:

**libgit2** is a C library, deliberately dependency-light and embeddable, and it is the one most other languages reach for: Rugged for Ruby, pygit2 for Python, git2-rs for Rust, NodeGit for JavaScript are bindings over the same C code. It is a library, not a program, which has a consequence worth remembering before you use it — it does not run your hooks. A commit made through libgit2 does not fire `pre-commit` unless the calling application fires it, because there is no `git commit` in the picture to do it.

**JGit** is a pure-Java reimplementation, maintained under Eclipse, and it is what Gerrit and EGit are built on. It is the most server-shaped of the three, and it is where reftable was designed — the format exists because Gerrit had repositories with millions of references and one-file-per-reference stopped working. Git grew its own reftable implementation later.

**go-git** is a pure-Go reimplementation with no cgo, which is why it is popular in tools that want a single static binary. It publishes a compatibility document listing which commands and features it supports, which is the honest shape for a project of its kind.

Three different languages, three different subsets of Git. The question this lesson answers is how a repository and an implementation agree on whether that subset is enough.

## The size of what they reimplement

```console runnable
$ git help -a | wc -l
195

$ ls /usr/lib/git-core | wc -l
173

$ MANWIDTH=78 git help config 2>/dev/null | col -bx | grep -c "^       [a-z][a-zA-Z0-9]*\."
705

$ ls /usr/share/man/man5 | grep "^gitformat"
gitformat-bundle.5.gz
gitformat-chunk.5.gz
gitformat-commit-graph.5.gz
gitformat-index.5.gz
gitformat-loose.5.gz
gitformat-pack.5.gz
gitformat-signature.5.gz
```

Before choosing a library, it is worth knowing what "a Git library" is promising to be a version of.

A hundred and ninety-five lines of command list. A hundred and seventy-three programs in the exec path, which is what `git` dispatches to. Seven hundred and five documented configuration variables, counted by matching the dotted names that begin an entry in `git help config`. And seven on-disk formats with manual pages of their own — pack files, the index, the commit-graph, the chunk framing those use, bundles, loose objects and signatures — each of which a library must read and write byte-for-byte correctly or produce a repository Git will reject.

No library implements all of that, and no library claims to. They implement the part their users need, and the honest ones publish which part. [[git-internals]] is the module that covers these formats from the other direction, as things Git itself writes.

So the interesting question is never "does this library support Git". It is "does this library support **this repository**", and that question has a mechanical answer.

## The contract that makes it safe

```console runnable
$ ls
invented
partial-clone
plain
reftable
sha256
tools
worktree-config

$ cat plain/.git/config
[core]
	repositoryformatversion = 0
	filemode = true
	bare = false
	logallrefupdates = true

$ git -C plain repo info --all
layout.bare=false
layout.shallow=false
object.format=sha1
references.format=files

$ cat worktree-config/.git/config
[core]
	repositoryformatversion = 1
	filemode = true
	bare = false
	logallrefupdates = true
[extensions]
	worktreeConfig = true

$ git -C worktree-config repo info --all
layout.bare=false
layout.shallow=false
object.format=sha1
references.format=files

$ cat invented/.git/config
[core]
	repositoryformatversion = 1
	filemode = true
	bare = false
	logallrefupdates = true
[extensions]
	inventedByUs = true

$ git -C invented repo info --all; print "git exit $?"
fatal: unknown repository extension found:
	inventedbyus
git exit 128
```

Six repositories, identical in content. Every one of them holds the same single commit of the same three-line file. What differs is one or two lines of configuration.

`plain` is an ordinary repository, and its `core.repositoryformatversion` is `0`. That number is the whole contract. Version 0 means: this repository uses nothing beyond what every Git implementation has always understood, and no `extensions.*` key in it may be consulted. An implementation that can read version 0 can read every version 0 repository there is.

`worktree-config` is version `1`, with `extensions.worktreeConfig = true`. Version 1 means: look at the `extensions.*` section, and if there is anything in it you do not recognise, do not touch this repository. `git repo info --all` reports it as an ordinary files-and-SHA-1 repository, because that extension changes where configuration is read from rather than how objects are stored.

`invented` is version 1 with `extensions.inventedByUs = true`, a key no implementation has ever heard of, and Git refuses the repository outright — `fatal: unknown repository extension found`, exit 128, printed by `git repo info`, which does nothing but describe the repository. The refusal happens before any work, because the point of the rule is that an implementation which does not understand an extension cannot know what reading the repository would even mean.

That is the mechanism in full. A one-line version number, an allow-list of extension names, and a hard failure when they do not match. It is the reason a reimplementation can be a subset of Git without being dangerous.

## Two formats that change the answer

```console runnable
$ cat sha256/.git/config
[extensions]
	objectformat = sha256
[core]
	repositoryformatversion = 1
	filemode = true
	bare = false
	logallrefupdates = true

$ git -C sha256 repo info --all
layout.bare=false
layout.shallow=false
object.format=sha256
references.format=files

$ git -C plain rev-parse HEAD; git -C sha256 rev-parse HEAD
48ae55a96786cb613b085c8719446f81f5fd772a
d1aee939f546f9f1842fe24cd3858a3355745ad7917ee2ed46877ac035cac16b

$ cat reftable/.git/config
[extensions]
	refstorage = reftable
[core]
	repositoryformatversion = 1
	filemode = true
	bare = false
	logallrefupdates = true

$ git -C reftable repo info --all
layout.bare=false
layout.shallow=false
object.format=sha1
references.format=reftable

$ git -C reftable rev-parse HEAD
48ae55a96786cb613b085c8719446f81f5fd772a

$ cat reftable/.git/HEAD
ref: refs/heads/.invalid

$ find reftable/.git/refs | sort
reftable/.git/refs
reftable/.git/refs/heads

$ cat plain/.git/refs/heads/main
48ae55a96786cb613b085c8719446f81f5fd772a

$ ls reftable/.git/refs/heads/; print "ls exit $?"
ls: cannot access 'reftable/.git/refs/heads/': Not a directory
ls exit 2

$ cat reftable/.git/refs/heads
this repository uses the reftable format

$ ls reftable/.git/reftable
0x000000000001-0x000000000002-447c0d8b.ref
tables.list

$ od -c reftable/.git/reftable/*.ref | head -3
0000000   R   E   F   T 001  \0 020  \0  \0  \0  \0  \0  \0  \0  \0 001
0000020  \0  \0  \0  \0  \0  \0  \0 002   r  \0  \0   a  \0   #   H   E
0000040   A   D  \0 017   r   e   f   s   /   h   e   a   d   s   /   m
```

Two extensions are worth building, because they change what is on disk rather than merely where configuration lives.

`extensions.objectFormat = sha256` makes a repository whose object names are SHA-256. The same three-line file, committed at the same second by the same author, is `48ae55a9…` in `plain` and `d1aee939…` in `sha256` — forty hexadecimal digits against sixty-four. A library that assumes a twenty-byte object id, anywhere, is not reading this repository; it is reading the first twenty bytes of each of its names. [[git-internals]] covers the hash transition itself.

`extensions.refStorage = reftable` keeps SHA-1 object names but replaces the entire reference store, and this is where a library that guesses gets hurt. In `plain`, the branch is where thirty years of scripts expect it: `.git/refs/heads/main`, a file containing the commit id and a newline. In `reftable`, `.git/refs` holds exactly one entry, named `heads` — and it is not a directory. Listing it as one fails with `Not a directory` and exit 2. It is a regular file, forty-one bytes, and reading it gives you a sentence in English: this repository uses the reftable format.

The branch itself is in `.git/reftable/`, in a binary table whose first four bytes are the letters `REFT`, listed by a `tables.list` the way a pack directory is indexed. The hex suffix in that table's filename is different in every repository, so never match on it.

And `.git/HEAD` reads `ref: refs/heads/.invalid`.

Both of those are deliberate, and they are the same idea twice. A reftable repository still needs a `.git/HEAD` and a `.git/refs`, because too much software would crash without them, but neither can hold the real answer any more. So Git fills them with things that cannot be mistaken for answers: a reference component `.invalid` that is not legal and can never resolve, and a file where a directory is required, which turns the first `opendir` into `ENOTDIR`. A tool that reads the loose paths directly gets an error at its very first step rather than a stale commit id ten steps later. Trading a wrong answer for a clean failure is the right trade every time, and it is the same instinct as the extensions allow-list. [[refs-and-storage]] is the module for the reference store itself.

## One library, six repositories

```console runnable
$ cat tools/open-it.py
"""Open each repository with Dulwich and report what happens."""

import sys

from dulwich.repo import Repo, UnsupportedExtension


def verdict(path):
    try:
        with Repo(path) as repo:
            refs = repo.refs
            head = repo.refs[b"HEAD"].decode()
            return "opened  refs=%-22s head=%s" % (type(refs).__name__, head)
    except UnsupportedExtension as unsupported:
        return "refused UnsupportedExtension: %s" % unsupported.extension
    except KeyError as missing:
        return "opened  but no HEAD: %s" % missing
    except Exception as other:
        return "refused %s: %s" % (type(other).__name__, other)


for path in sys.argv[1:]:
    print("%-16s %s" % (path, verdict(path)))

$ python3 tools/open-it.py plain sha256 reftable worktree-config partial-clone invented
plain            opened  refs=DiskRefsContainer      head=48ae55a96786cb613b085c8719446f81f5fd772a
sha256           opened  refs=DiskRefsContainer      head=d1aee939f546f9f1842fe24cd3858a3355745ad7917ee2ed46877ac035cac16b
reftable         opened  refs=ReftableRefsContainer  head=48ae55a96786cb613b085c8719446f81f5fd772a
worktree-config  opened  refs=DiskRefsContainer      head=48ae55a96786cb613b085c8719446f81f5fd772a
partial-clone    refused UnsupportedExtension: partialClone
invented         refused UnsupportedExtension: inventedByUs
```

Dulwich is the one Git reimplementation installed here, so it is the one that can answer for all of them. `open-it.py` opens each repository, reports which reference container it chose and what HEAD resolves to, and catches the refusal separately from everything else.

Four open, two are refused.

`sha256` opens and prints a sixty-four-digit head, so Dulwich implements the hash. `reftable` opens and reports a `ReftableRefsContainer` rather than the `DiskRefsContainer` the other four get, and resolves HEAD to the same `48ae55a9…` as `plain` — the objects were never the difference, only the reference store. `worktree-config` opens because Dulwich knows that extension too.

`partial-clone` and `invented` both raise `UnsupportedExtension`, naming the key that stopped them. Note what the first of those means: `extensions.partialClone` is a real Git feature, from [[sparse-and-partial]], and Git itself handles this repository without complaint. Dulwich refuses it anyway. A library is allowed to be stricter than Git, and when it is, this is exactly how it should say so — by name, at open time, before any object is read.

## Ten lines decide it

```console runnable
$ python3 -c "import dulwich.repo as m; print(m.__file__)"
/usr/lib/python3/dist-packages/dulwich/repo.py

$ sed -n "/# Track extensions we encounter/,/raise UnsupportedExtension(extension/p" /usr/lib/python3/dist-packages/dulwich/repo.py
        # Track extensions we encounter
        has_reftable_extension = False
        for extension, value in config.items((b"extensions",)):
            if extension.lower() == b"refstorage":
                if value == b"reftable":
                    has_reftable_extension = True
                else:
                    raise UnsupportedExtension(f"refStorage = {value.decode()}")
            elif extension.lower() not in (b"worktreeconfig", b"objectformat"):
                raise UnsupportedExtension(extension.decode("utf-8"))

$ git -C partial-clone status --short; print "git on the partial-clone repository, exit $?"
git on the partial-clone repository, exit 0
```

The whole of Dulwich's compatibility policy is ten lines in `repo.py`, and reading them explains every result above.

Walk the `extensions` section. `refStorage` is accepted only when its value is exactly `reftable`; any other value raises. Everything else must be `worktreeconfig` or `objectformat` by name, or it raises. Three names understood, one of them with a value check, and no fourth case — which is why `partialClone` fails, and why an extension nobody has invented yet will fail the same way the day it appears.

That shape is worth copying. It is an allow-list, not a block-list: unknown input is refused rather than ignored. Every library in this lesson has some version of these ten lines, and the version each one has is the real compatibility statement — more reliable than any feature table, because it is the code that runs.

Then the asymmetry, printed at the end of the block: `git status` on the same `partial-clone` repository succeeds, exit 0. A subprocess harness has no compatibility problem with this repository, because the thing doing the work is Git. That is the trade in one line — a library gives you in-process speed and typed objects, and takes on a compatibility surface that Git, by definition, does not have.

## Check before you open

```console runnable
$ sed -n "/^UNDERSTOOD/,/^}/p" tools/gate.py
UNDERSTOOD = {
    b"objectformat": {b"sha1", b"sha256"},
    b"refstorage": {b"reftable"},
    b"worktreeconfig": None,
}

$ sed -n "/^def inspect/,/every extension is understood/p" tools/gate.py
def inspect(path):
    config = ConfigFile.from_path(os.path.join(path, ".git", "config"))
    version = config.get((b"core",), b"repositoryformatversion")
    if version != b"1":
        return "library: version %s consults no extensions" % version.decode()
    for name, value in config.items((b"extensions",)):
        key = name.lower()
        if key not in UNDERSTOOD:
            return "subprocess: extensions.%s is not understood" % name.decode()
        allowed = UNDERSTOOD[key]
        if allowed is not None and value.lower() not in allowed:
            return "subprocess: extensions.%s = %s is not understood" % (
                name.decode(),
                value.decode(),
            )
    return "library: every extension is understood"

$ python3 tools/gate.py plain sha256 reftable worktree-config partial-clone invented
plain            library: version 0 consults no extensions
sha256           library: every extension is understood
reftable         library: every extension is understood
worktree-config  library: every extension is understood
partial-clone    subprocess: extensions.partialClone is not understood
invented         subprocess: extensions.inventedByUs is not understood
```

If a library can refuse, an application that uses one needs an answer for what to do when it does. Catching the exception at the point of use is the worst version of that answer, because by then you are deep inside a request with half a result.

`gate.py` makes the check deliberate and early. It declares what the caller understands — a dictionary of extension names, with a set of acceptable values where the value matters and `None` where any value is fine — then reads the repository's configuration directly, with Dulwich's config parser rather than its `Repo` class, so that reading never triggers the refusal it is trying to predict.

Version other than 1 means no extensions are consulted, so the library may be used. Version 1 means every key in the section must be in the allow-list, and its value acceptable, or the answer is a subprocess.

Six verdicts, and they match the six real outcomes exactly: the four that opened are cleared for the library, the two that raised are routed to Git. A twenty-line function that turns an exception you have to handle into a decision you make. The dictionary at the top is the honest statement of what your application supports, in a place a reader can find it.

## What each shape costs

```console runnable
$ cat tools/bench.sh
# Three shapes for the same hundred questions.
cd "$1"
N=100

S=$(date +%s%N)
i=0
while [ $i -lt $N ]; do git cat-file -e HEAD^{commit}; i=$((i+1)); done
E=$(date +%s%N)
echo "one process per question  $(( (E-S)/1000000 )) ms"

S=$(date +%s%N)
i=0
while [ $i -lt $N ]; do echo HEAD; i=$((i+1)); done | git cat-file --batch-check > /dev/null
E=$(date +%s%N)
echo "one batch process         $(( (E-S)/1000000 )) ms"

S=$(date +%s%N)
python3 -c "
from dulwich.repo import Repo
with Repo('.') as repo:
    head = repo.head()
    for _ in range($N):
        repo[head]
"
E=$(date +%s%N)
echo "one library process       $(( (E-S)/1000000 )) ms"

$ sh tools/bench.sh plain
one process per question  41 ms
one batch process         1 ms
one library process       32 ms

$ sh tools/bench.sh plain
one process per question  40 ms
one batch process         1 ms
one library process       32 ms

$ export GIT_CALL_COUNTER=$PWD/calls.txt; cd plain; PATH=$PWD/../tools/counting:$PATH

$ : > $GIT_CALL_COUNTER; i=0; while [ $i -lt 4 ]; do git cat-file -e HEAD^{commit}; i=$((i+1)); done; wc -l < $GIT_CALL_COUNTER
4

$ : > $GIT_CALL_COUNTER; printf "HEAD\nHEAD^{tree}\nHEAD:core.txt\nHEAD\n" | git cat-file --batch-check; wc -l < $GIT_CALL_COUNTER
48ae55a96786cb613b085c8719446f81f5fd772a commit 175
4052fbc2534698582950d7c03a6dd0f1fb4498de tree 36
85c30401ce288f253613cb07ee32e62128089caa blob 17
48ae55a96786cb613b085c8719446f81f5fd772a commit 175
1

$ cd ..; rm -f calls.txt; unset GIT_CALL_COUNTER
```

The other half of the choice is cost, and there are three shapes, not two.

A hundred questions, each asked by its own `git cat-file -e` process. A hundred questions written down the standard input of one `git cat-file --batch-check`. A hundred lookups in one Python process using the library. The numbers here are from this machine on this day and yours will differ, which is why the two runs are both shown — what survives the difference is the shape: one process per question costs tens of milliseconds, the batch costs about one, and the library's time is almost entirely the interpreter starting, not the lookups.

Then the measurement that does not depend on a clock at all. `tools/counting/git` is a four-line shim that appends a line to a file and then executes the real Git, and putting its directory first on `PATH` turns "how long did it take" into "how many processes were there". The loop makes four. The batch makes one, and answers all four questions in it — a commit, a tree, a blob and the commit again, each with its type and size.

Note the shape of those two commands: emptying the counter, the measured calls and the count are one command line each. A prompt that shows the branch and whether the tree is dirty runs Git to find out, and the shim is first on `PATH` for it too, so a prompt drawn between the emptying and the count puts its own calls in the measurement.

That is the finding to keep. The expensive thing about asking Git a question from a program is almost never Git's work; it is the process. A batch command and a library both fix the same problem, and only one of them signs the compatibility contract.

## What the manual says

```console runnable
$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       core.repositoryFormatVersion$/,+2p"
       core.repositoryFormatVersion
           Internal variable identifying the repository format and layout
           version. See gitrepository-layout(5).

$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       extensions.\*$/,+3p"
       extensions.*
           Unless otherwise stated, is an error to specify an extension if
           core.repositoryFormatVersion is not 1. See gitrepository-
           layout(5).

$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^           objectFormat$/,+5p"
           objectFormat
               Specify the hash algorithm to use. The acceptable values are
               sha1 and sha256. If not specified, sha1 is assumed.

               Note that this setting should only be set by git-init(1) or
               git-clone(1). Trying to change it after initialization will

$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^           refStorage$/,+10p"
           refStorage
               Specify the ref storage format to use. The acceptable values
               are:

               o   files for loose files with packed-refs. This is the
                   default.

               o   reftable for the reftable format. This format is
                   experimental and its internals are subject to change.

               Note that this setting should only be set by git-init(1) or

$ MANWIDTH=78 git help cat-file 2>/dev/null | col -bx | sed -n "/^       --batch-check, --batch-check=<format>$/,+3p"
       --batch-check, --batch-check=<format>
           Print object information for each object provided on stdin. May
           not be combined with any other options or arguments except
           --textconv, --filters or --use-mailmap.
```

Five passages, and the first is the shortest entry in this lesson.

`git-config(1)` on `core.repositoryFormatVersion`: an internal variable identifying the repository format and layout version. Two lines, for the number everything else here depends on.

On `extensions.*`: unless otherwise stated, it is an error to specify an extension if `core.repositoryFormatVersion` is not 1. That is the other half of the rule — not only must version 1 repositories be checked, version 0 repositories must not carry extensions at all, so a version 0 repository can never surprise an old implementation.

On `objectFormat`: the acceptable values are `sha1` and `sha256`, and the setting should only be set by `git init` or `git clone`, because changing it afterwards will not work.

On `refStorage`: `files` for loose files with packed-refs, which is the default, and `reftable` for the reftable format — described as experimental, with internals subject to change. Worth reading as written, because "subject to change" is precisely why the allow-list checks the value and not just the name.

And `git-cat-file(1)` on `--batch-check`: print object information for each object provided on standard input. One process, one line of output per line of input, which is the cheap shape measured above.

The next lesson takes the other kind of incompatibility: not the one a library announces by refusing, but the one it causes by quietly doing less than Git would.

```task
id: lib-read-the-contract
title: Read the contract off the disk
goal: |
  `~/lab/embedding-git/contract` holds six repositories with identical content and different configuration.

  Record four facts about them. Write four files in the lab directory, not inside any repository:

  - `version.txt`: the `core.repositoryformatversion` of the `reftable` repository;
  - `lengths.txt`: two lines, the number of characters in the HEAD object id of `plain` and then of `sha256`, with no newline counted;
  - `decoy.txt`: the whole contents of `reftable/.git/HEAD`;
  - `looserefs.txt`: how many regular files exist anywhere under `reftable/.git/refs`. The answer is not nought, and working out what that one file is doing there is the point of asking.
hints:
  - '`git config get --file <path>` reads one variable out of a configuration file without needing to be inside the repository.'
  - '`git rev-parse HEAD` prints the id and a newline; `tr -d` can remove the newline before you count.'
  - 'The decoy is one short line, and `cat` is the whole command.'
  - '`find` takes `-type f` to mean regular files only, and the count is a job for `wc -l`. If a path you assumed was a directory turns out not to be, read it.'
checks:
  - name: Version one, as every extension requires
    run: "cd /home/learner/lab/embedding-git/contract && cat version.txt"
    expect: "1"
  - name: Forty digits, then sixty-four
    run: "cd /home/learner/lab/embedding-git/contract && cat lengths.txt"
    expect: |
      40
      64
  - name: The branch that cannot exist
    run: "cd /home/learner/lab/embedding-git/contract && cat decoy.txt"
    expect: "ref: refs/heads/.invalid"
  - name: One file, where a directory was expected
    run: "cd /home/learner/lab/embedding-git/contract && cat looserefs.txt"
    expect: "1"
setup: |
  LIBS_DIR=/home/learner/lab/embedding-git/contract
  @include shared/libs-start.sh
solution: |
  L=/home/learner/lab/embedding-git/contract
  cd $L
  git config get --file reftable/.git/config core.repositoryformatversion > $L/version.txt
  git -C plain rev-parse HEAD | tr -d '\n' | wc -c > $L/lengths.txt
  git -C sha256 rev-parse HEAD | tr -d '\n' | wc -c >> $L/lengths.txt
  cat reftable/.git/HEAD > $L/decoy.txt
  find reftable/.git/refs -type f | wc -l > $L/looserefs.txt
```

```task
id: lib-who-refuses
title: Find out which repositories the library will not open
goal: |
  `~/lab/embedding-git/refusals` holds the same six repositories and the `tools/open-it.py` harness.

  Open all six with the library and record what happened. Write four files in the lab directory:

  - `refused.txt`: the names of the repositories the library refused, one per line, sorted;
  - `reason.txt`: the extension name the library gave as its reason for refusing `partial-clone`, exactly as it printed it;
  - `container.txt`: the reference container class the library chose for the `reftable` repository;
  - `gitexit.txt`: the exit status of `git -C invented repo info --all`.
hints:
  - '`python3 tools/open-it.py <repo> <repo> …` takes every repository in one run; save its output before you filter it.'
  - 'The harness pads each name to a fixed width, so `cut -d" " -f1` still gives you the name alone.'
  - 'Both the reason and the container name are the tail of a line; `sed` can delete everything up to the marker before each.'
  - 'An exit status is read from `$?` immediately after the command, and `git repo info` writes its complaint to standard error.'
checks:
  - name: Two refusals, in order
    run: "cd /home/learner/lab/embedding-git/refusals && cat refused.txt"
    expect: |
      invented
      partial-clone
  - name: Named, not guessed at
    run: "cd /home/learner/lab/embedding-git/refusals && cat reason.txt"
    expect: "partialClone"
  - name: A different store for a different format
    run: "cd /home/learner/lab/embedding-git/refusals && cat container.txt"
    expect: "ReftableRefsContainer"
  - name: Git refuses it too, and says so with 128
    run: "cd /home/learner/lab/embedding-git/refusals && cat gitexit.txt"
    expect: "128"
setup: |
  LIBS_DIR=/home/learner/lab/embedding-git/refusals
  @include shared/libs-start.sh
solution: |
  L=/home/learner/lab/embedding-git/refusals
  cd $L
  python3 tools/open-it.py plain sha256 reftable worktree-config partial-clone invented > $L/all.txt
  grep refused $L/all.txt | cut -d' ' -f1 | sort > $L/refused.txt
  grep '^partial-clone' $L/all.txt | sed 's/.*: //' > $L/reason.txt
  grep '^reftable' $L/all.txt | sed 's/.*refs=//; s/ .*//' > $L/container.txt
  git -C invented repo info --all > /dev/null 2>&1
  echo $? > $L/gitexit.txt
```

```task
id: lib-gate-a-stricter-caller
title: Gate a caller that understands less
goal: |
  `~/lab/embedding-git/gate` holds the same six repositories.

  Your application links a library that understands exactly one repository extension: `objectFormat`. Nothing else. Decide, from configuration alone and without opening any repository with the library, which of the six it may use the library on.

  Write three files in the lab directory:

  - `verdict.txt`: six lines, one per repository in alphabetical order, each the repository name, a space, and either `library` or `subprocess`;
  - `cleared.txt`: how many of the six were cleared for the library;
  - `withrefstorage.txt`: how many would be cleared if the application also understood `refStorage`.

  A repository whose `core.repositoryformatversion` is not 1 is cleared without looking at extensions at all.
hints:
  - 'Git lowercases configuration keys when it lists them, so `extensions.worktreeConfig` comes back as `extensions.worktreeconfig`.'
  - '`git config list --file <path> --name-only` gives you every key, and `grep` narrows it to the section you care about.'
  - 'Loop over the names, read the version first, and only look at the extensions when the version is 1.'
  - 'The second count differs from the first by exactly the repositories whose only unknown key was the reference storage one.'
checks:
  - name: Six verdicts
    run: "cd /home/learner/lab/embedding-git/gate && cat verdict.txt"
    expect: |
      invented subprocess
      partial-clone subprocess
      plain library
      reftable subprocess
      sha256 library
      worktree-config subprocess
  - name: Two of six
    run: "cd /home/learner/lab/embedding-git/gate && cat cleared.txt"
    expect: "2"
  - name: One more, with one more name understood
    run: "cd /home/learner/lab/embedding-git/gate && cat withrefstorage.txt"
    expect: "3"
  - name: Routed to Git although the library could have read it
    run: "cd /home/learner/lab/embedding-git/gate && grep '^reftable ' verdict.txt"
    expect: "reftable subprocess"
setup: |
  LIBS_DIR=/home/learner/lab/embedding-git/gate
  @include shared/libs-start.sh
solution: |
  L=/home/learner/lab/embedding-git/gate
  cd $L
  gate() {
      : > $L/out.txt
      for d in invented partial-clone plain reftable sha256 worktree-config; do
          v=$(git config get --file $d/.git/config core.repositoryformatversion)
          if [ "$v" != "1" ]; then
              echo "$d library" >> $L/out.txt
              continue
          fi
          bad=no
          for k in $(git config list --file $d/.git/config --name-only | grep '^extensions\.'); do
              case " $1 " in
                  *" $k "*) ;;
                  *) bad=yes ;;
              esac
          done
          if [ "$bad" = no ]; then
              echo "$d library" >> $L/out.txt
          else
              echo "$d subprocess" >> $L/out.txt
          fi
      done
  }
  gate "extensions.objectformat"
  cp $L/out.txt $L/verdict.txt
  grep -c ' library$' $L/verdict.txt > $L/cleared.txt
  gate "extensions.objectformat extensions.refstorage"
  grep -c ' library$' $L/out.txt > $L/withrefstorage.txt
```

```task
id: lib-count-the-processes
title: Count the processes instead of the milliseconds
goal: |
  `~/lab/embedding-git/processes` holds the same six repositories and `tools/counting/git`, a shim that records every call and then runs the real Git.

  Ask the `plain` repository the same six questions twice — once with one process per question, once with a single batch process — and count the processes rather than timing them. The six revisions, in order, are `HEAD`, `HEAD^{tree}`, `HEAD:core.txt`, and then those three again.

  Put the shim's directory first on `PATH` and point `GIT_CALL_COUNTER` at a file it can append to. Write four files in the lab directory:

  - `loop.txt`: how many Git processes the one-per-question form used;
  - `batch.txt`: how many the batch form used;
  - `lines.txt`: how many lines the batch form printed;
  - `types.txt`: the object types the batch reported, sorted, each listed once.
hints:
  - 'The existence check for a single object is `git cat-file -e <rev>`; the batch form that reports type and size without content is `git cat-file --batch-check`, which reads its revisions from standard input.'
  - 'Empty the counter file before each measurement, or the second count includes the first.'
  - 'Braces and carets are special to an interactive shell, so quote `HEAD^{tree}` wherever you write it.'
  - 'The type is the second field of each batch line, and `sort -u` collapses the repeats.'
  - 'Keep each measurement in one command line, the way the lesson does: a prompt drawn in between runs Git of its own and the shim counts it.'
checks:
  - name: One process per question
    run: "cd /home/learner/lab/embedding-git/processes && cat loop.txt"
    expect: "6"
  - name: One process for all of them
    run: "cd /home/learner/lab/embedding-git/processes && cat batch.txt"
    expect: "1"
  - name: And every question answered
    run: "cd /home/learner/lab/embedding-git/processes && cat lines.txt"
    expect: "6"
  - name: Three kinds of object
    run: "cd /home/learner/lab/embedding-git/processes && cat types.txt"
    expect: |
      blob
      commit
      tree
setup: |
  LIBS_DIR=/home/learner/lab/embedding-git/processes
  @include shared/libs-start.sh
solution: |
  L=/home/learner/lab/embedding-git/processes
  GIT_CALL_COUNTER=$L/calls.txt
  export GIT_CALL_COUNTER
  KEEP=$PATH
  PATH=$L/tools/counting:$PATH
  cd $L/plain
  : > $GIT_CALL_COUNTER; for r in HEAD 'HEAD^{tree}' HEAD:core.txt HEAD 'HEAD^{tree}' HEAD:core.txt; do git cat-file -e "$r"; done; wc -l < $GIT_CALL_COUNTER > $L/loop.txt
  : > $GIT_CALL_COUNTER; printf 'HEAD\nHEAD^{tree}\nHEAD:core.txt\nHEAD\nHEAD^{tree}\nHEAD:core.txt\n' | git cat-file --batch-check > $L/out.txt; wc -l < $GIT_CALL_COUNTER > $L/batch.txt
  PATH=$KEEP
  unset GIT_CALL_COUNTER
  wc -l < $L/out.txt > $L/lines.txt
  cut -d' ' -f2 $L/out.txt | sort -u > $L/types.txt
```

```quiz
id: lib-version-zero-promise
question: "A repository's `core.repositoryFormatVersion` is 0, and someone has added `extensions.partialClone = origin` to its configuration. What does Git do with that key?"
options:
  - id: a
    text: "Nothing — extensions are not consulted at version 0, so the key is inert and the repository stays readable by every implementation"
    correct: true
  - id: b
    text: "Honours it, because the key is present and its meaning does not depend on the version number"
  - id: c
    text: "Refuses the repository, because an extension at version 0 is a configuration error"
  - id: d
    text: "Raises the version to 1 automatically the next time it writes the configuration"
explanation: |
  Version 0 is a promise rather than a setting: this repository uses nothing an old implementation would not understand. Honouring an extension there would break that promise, so the whole section is ignored, and a key written into it by hand does nothing at all. The manual states the other half of the rule — it is an error to specify an extension when the version is not 1 — which is a statement about what tools should write, not a check that fires on every read. The practical consequence is that enabling a feature means two edits, the version and the key, and tools like `git init --object-format=sha256` make both.
```

```quiz
id: lib-invalid-decoy
question: "In a repository with `extensions.refStorage = reftable`, the file `.git/HEAD` contains `ref: refs/heads/.invalid`. Why?"
options:
  - id: a
    text: "So that a tool which reads `.git/HEAD` directly fails to resolve anything, rather than silently reading a stale or wrong commit"
    correct: true
  - id: b
    text: "Because the branch has not been created yet; it will be replaced by the real branch at the first commit"
  - id: c
    text: "Because reftable repositories are always detached, and `.invalid` is how Git spells a detached HEAD on disk"
  - id: d
    text: "It is a leftover from initialisation that Git removes when the repository is packed"
explanation: |
  The real HEAD lives in the reftable now, but too much software assumes `.git/HEAD` exists to simply delete it. So Git leaves a file whose content cannot possibly resolve: `.invalid` is not a legal component of a reference name, so a naive reader gets a clean failure instead of an answer. The repository in this lesson has a commit and a branch, and `git rev-parse HEAD` resolves it perfectly — only the loose-file path is poisoned. It is the same instinct as the allow-list on extensions: when an implementation cannot be sure it understands the storage, an error is the correct output and a plausible-looking commit id is the dangerous one.
```

```quiz
id: lib-stricter-than-git
question: "Git reads the `partial-clone` repository without complaint; Dulwich raises `UnsupportedExtension: partialClone` on the same directory. Which conclusion follows?"
options:
  - id: a
    text: "The library implements a smaller subset than Git and declares it by name at open time, which is correct behaviour rather than a defect"
    correct: true
  - id: b
    text: "The repository is corrupt, and Git is failing to notice"
  - id: c
    text: "Dulwich is out of date; any current version of any library would open it"
  - id: d
    text: "The extension only takes effect for libraries, so Git is ignoring a setting it should honour"
explanation: |
  Every reimplementation covers part of Git, and the extensions allow-list is where it states which part. Dulwich understands `objectFormat`, `worktreeConfig` and `refStorage = reftable`, so a repository carrying anything else is refused by name before a single object is read. That is the contract working: a wrong answer would be far worse than a refusal. It also shows the asymmetry that decides architecture — a subprocess harness cannot have a compatibility problem of this kind, because the program doing the work is Git itself, which is why a sound design gates the library call and falls back rather than treating the exception as unexpected.
```

```quiz
id: lib-what-costs
question: "Asking Git a hundred one-object questions with a hundred `git cat-file -e` processes takes tens of milliseconds; one `git cat-file --batch-check` fed the same hundred revisions takes about one. What is the difference made of?"
options:
  - id: a
    text: "Process creation and Git's per-start work — opening the repository, reading configuration, setting up the object store — paid a hundred times instead of once"
    correct: true
  - id: b
    text: "Object lookup itself, which the batch command performs with a faster algorithm"
  - id: c
    text: "Output buffering; the one-shot form flushes after every object and the batch form does not"
  - id: d
    text: "Disk reads, since the batch command keeps the pack files mapped and the one-shot form re-reads them from disk every time"
explanation: |
  The lookups are the same lookups. What changes is how often everything around them happens: fork and exec, dynamic linking, finding the repository, reading three levels of configuration, opening the object store. The counting shim makes this exact rather than inferred — six calls become six processes, or one. The same reasoning is why a library is fast: it pays that cost once per process too. Reach for the batch commands first, because they give you most of the saving with no compatibility surface at all, and reach for a library when you also need typed objects in memory rather than lines of text.
```
