---
id: library-compatibility-and-credentials
title: "Library compatibility and credentials"
summary: "The repository format contract catches the repositories a library cannot read. It says nothing about the repositories a library reads differently, and that is the dangerous half. Six ordinary version 0 repositories open in Dulwich without a murmur, and then diverge: a policy hook placed by `core.hooksPath` is enforced against `git commit` and ignored by the library, a CRLF file is normalised by one and stored verbatim by the other, an ignored path produces exit 1 and a hint from Git and silence from the library, and a commit carrying a `gpgsig` header is reported as having a signature by the library while `git verify-commit` exits 1. The same lesson covers credentials as what they are — a line protocol spoken by ordinary programs — and ends with the four oracles worth borrowing instead of reimplementing."
minutes: 100
objectives:
  - "Separate a compatibility refusal from a silent behavioural difference"
  - "Show that `core.hooksPath` is enforced by `git commit` and ignored by a library that still runs `.git/hooks`"
  - "Compare the blobs Git and a library write for the same CRLF file under `* text=auto`"
  - "Distinguish a loud refusal with exit 1 from a successful call that quietly did nothing"
  - "Tell a `gpgsig` header apart from a verified signature, and name the command whose exit status is the authority"
  - "Run the credential helper protocol by hand with `git credential fill`, and see what `credential.useHttpPath` changes"
  - "Borrow `git check-ignore`, `git check-attr`, `git verify-commit` and `git credential fill` rather than reimplementing them"
sources:
  - title: "gitcredentials(7)"
    url: https://git-scm.com/docs/gitcredentials
  - title: "gitattributes(5)"
    url: https://git-scm.com/docs/gitattributes
  - title: "git-verify-commit(1)"
    url: https://git-scm.com/docs/git-verify-commit
resources:
  - title: "git-credential(1)"
    url: https://git-scm.com/docs/git-credential
    kind: reference
    note: "The client side of the helper protocol, and the exact input and output format."
  - title: "git-check-ignore(1)"
    url: https://git-scm.com/docs/git-check-ignore
    kind: reference
    note: "Which rule, in which file, on which line, decided that a path is ignored."
  - title: "git-check-attr(1)"
    url: https://git-scm.com/docs/git-check-attr
    kind: reference
    note: "What attributes apply to a path, after every `.gitattributes` has had its say."
---

## Nothing here is refused

```console runnable
$ ls
bin
client
eol
filters
gnupghome
hooks
ignored
signed
tools

$ for d in client eol filters hooks ignored signed; do printf "%-10s version %s\n" $d $(git config get --file $d/.git/config core.repositoryformatversion); done
client     version 0
eol        version 0
filters    version 0
hooks      version 0
ignored    version 0
signed     version 0

$ python3 tools/open-each.py client eol filters hooks ignored signed
client     opened, head 63efad589bb4
eol        opened, head dbe879b70f1a
filters    opened, head a9ff8f414e54
hooks      opened, head 63efad589bb4
ignored    opened, head 9b14ec65eaec
signed     opened, head dbae41cf2fab
```

Six repositories, and every one of them has `core.repositoryformatversion` 0. No extensions, no SHA-256, no reftable. The gate built in the previous lesson clears all six for the library without hesitation, and the library opens all six and reads a head out of each.

That is the whole setup, and it is the point. The format contract is good at one job: stopping a library from reading a repository it does not understand. It has nothing to say about a library that understands the repository perfectly and then behaves differently from Git while writing to it. Those differences do not raise, do not warn, and do not appear in `git status`. They appear in review, weeks later, as a file nobody meant to change.

What follows is five of them, measured. Four are divergences and one is not, which is the part worth keeping — you cannot predict these from a feature list, only from a test.

## The hook that only Git runs

```console runnable
$ git -C hooks config get core.hooksPath
policy

$ ls hooks/.git/hooks | grep -c sample
14

$ cat hooks/policy/pre-commit
#!/bin/sh
echo "policy: every commit must be reviewed first" >&2
exit 1

$ printf "beta\n" >> hooks/a.txt; git -C hooks add a.txt

$ git -C hooks commit -m "a change git should refuse"; print "git commit exit $?"
policy: every commit must be reviewed first
git commit exit 1

$ git -C hooks log --oneline
63efad5 the first import

$ python3 tools/commit-with-library.py hooks "a change the library allowed"
the library committed 0522e8ea34de

$ git -C hooks log --oneline
0522e8e a change the library allowed
63efad5 the first import
```

`core.hooksPath` moves the hook directory. It is how an organisation ships one reviewed set of hooks to every clone instead of asking everybody to copy files into `.git/hooks`, and this repository uses it: the hooks live in `policy/`, while the fourteen untouched `.sample` files sit in `.git/hooks` doing nothing, as they do in every repository.

The hook refuses every commit, as a stand-in for a real policy. `git commit` runs it, prints its message, and exits 1. The log still shows one commit.

Then the same staged change is committed through the library, and it works. The log shows two commits.

Be precise about what happened, because the obvious reading is wrong. The library is not ignoring hooks — Dulwich does run `pre-commit`, from `.git/hooks`. What it ignores is `core.hooksPath`, so it looked in the empty standard directory, found nothing to run, and proceeded. A policy deployed the way organisations actually deploy policy is invisible to it, while a policy nobody uses any more would have been honoured.

This is also the moment to be clear that client-side hooks were never a security boundary: `git commit --no-verify` skips them, and so does any program that writes a commit object directly. [[hooks-and-policy]] covers where enforcement actually belongs, which is the server. What the hook gives you locally is early feedback, and that is exactly what the library silently removed.

## Two files, one setting, different bytes

```console runnable
$ cat eol/.gitattributes
* text=auto

$ od -c eol/windows.txt
0000000   a   l   p   h   a  \r  \n   b   e   t   a  \r  \n
0000015

$ git -C eol cat-file -p HEAD:windows.txt | od -c
0000000   a   l   p   h   a  \n   b   e   t   a  \n
0000013

$ printf "gamma\r\ndelta\r\n" > eol/library.txt

$ python3 tools/add-with-library.py eol library.txt
add returned without raising
the index holds: .gitattributes library.txt windows.txt

$ python3 tools/commit-with-library.py eol "added by the library"
the library committed 6057d279e3aa

$ git -C eol cat-file -p HEAD:library.txt | od -c
0000000   g   a   m   m   a  \r  \n   d   e   l   t   a  \r  \n
0000016

$ git -C eol status --short
```

`* text=auto` asks Git to store text with line feeds whatever the working tree uses. `windows.txt` is CRLF on disk — `od -c` shows the `\r` before each `\n` — and the blob Git stored for it has none: the conversion happened on the way in.

Now the same operation through the library. `library.txt` is written with the same CRLF bytes, staged by the library, committed by the library, and the blob that came out still has its carriage returns.

Two files in one repository, with one attributes file that applies to both, stored in two different encodings of the same text. And `git status --short` prints nothing at all, because as far as the working tree is concerned everything matches.

The damage shows up later and somewhere else. The next person to touch `library.txt` with Git has their editor save LF, Git normalises on checkin, and the diff is the entire file. [[attributes-and-portability]] is the module for the conversion rules themselves; the lesson here is narrower — the rules live in `.gitattributes`, but applying them is the implementation's job, and an implementation may simply not.

## Not everything diverges

```console runnable
$ cat filters/.gitattributes; git -C filters config get filter.upper.clean
*.txt filter=upper
tr a-z A-Z

$ git -C filters cat-file -p HEAD:shouted.txt
ALPHA BETA

$ printf "gamma delta\n" > filters/quiet.txt

$ python3 tools/add-with-library.py filters quiet.txt > /dev/null; python3 tools/commit-with-library.py filters "added by the library"
the library committed 89250f7fd903

$ git -C filters cat-file -p HEAD:quiet.txt
GAMMA DELTA
```

The opposite result, on purpose.

`filters/.gitattributes` applies a clean filter to every `.txt` file, and the filter is `tr a-z A-Z` — crude, but it makes the conversion impossible to miss. The file committed by Git is stored shouting.

Stage and commit a second file with the library, and it is stored shouting too. Dulwich ran the clean filter: it read the attributes, found `filter=upper`, looked up `filter.upper.clean` in the configuration, and ran the program.

So the rule is not "libraries ignore attributes". This library implements clean filters and does not implement `text=auto` normalisation, and the version after this one may implement both. There is no principle to reason from, which is why the only honest statement about a library's compatibility is a test you ran against the version you have, on a fixture that looks like your repositories. That is what this lab is.

## A refusal and a silence

```console runnable
$ cat ignored/.gitignore
local.env

$ git -C ignored add local.env; print "git add exit $?"
The following paths are ignored by one of your .gitignore files:
local.env
hint: Use -f if you really want to add them.
hint: Disable this message with "git config set advice.addIgnoredFile false"
git add exit 1

$ git -C ignored status --short

$ python3 tools/add-with-library.py ignored local.env; print "the script exit $?"
add returned without raising
the index holds: .gitignore a.txt
the script exit 0
```

`local.env` is listed in `.gitignore`. Ask Git to stage it and you get a refusal you cannot miss: the paths it will not add, a hint telling you `-f` exists, a second hint telling you how to turn the first one off, and exit 1. Short status stays empty.

Ask the library to stage it and the call returns normally. No exception, no return value to inspect, and the index afterwards holds exactly what it held before — the ignore rule was honoured. The script exits 0.

Both implementations did the same correct thing with the file. They gave completely different accounts of it. A caller written as "try to add, catch the exception, report failure" concludes the file was added, because nothing was raised, and goes on to commit a change that is not there. That class of bug survives testing for a long time, because the happy path is genuinely happy.

The habit worth forming: after a library call that was supposed to change something, assert that it changed. Read the index back. Compare the id. The exception is a signal, not the signal.

## A header is not a signature

```console runnable
$ cat signed/object.txt
tree 42d4c5245460645340a0b5b189f055b93cca0f7e
parent 63efad589bb417a87645d80a4255ef80bc6f971c
author J Lerner <jl@example.invalid> 1789117200 +0000
committer J Lerner <jl@example.invalid> 1789117200 +0000
gpgsig -----BEGIN PGP SIGNATURE-----

 this is not a real signature
 -----END PGP SIGNATURE-----

a commit that only looks signed

$ git -C signed cat-file -p HEAD | sed -n "5,8p"
gpgsig -----BEGIN PGP SIGNATURE-----

 this is not a real signature
 -----END PGP SIGNATURE-----

$ git -C signed log --show-signature -1 2>&1 | sed -n "1,6p"
commit dbae41cf2fab6a7723fa292ee9f6fc979ff7ef2a
gpg: Packet type 13 not allowed in detached signature
gpg: no valid OpenPGP data found.
gpg: verify signatures failed: Unexpected error
Author: J Lerner <jl@example.invalid>
Date:   Fri Sep 11 09:00:00 2026 +0000

$ git -C signed verify-commit HEAD > /dev/null 2>&1; print "git verify-commit exit $?"
git verify-commit exit 1

$ git -C signed log -1 --format="signature status: %G?"
signature status: N

$ python3 tools/read-signature.py signed
subject:         a commit that only looks signed
gpgsig present:  True
gpgsig first line: -----BEGIN PGP SIGNATURE-----
verified:        the library has no answer to give
```

This commit object was written by hand, with `git hash-object -t commit -w --stdin`, and the whole of its `gpgsig` header is the sentence *this is not a real signature*. No key was involved anywhere, which is the point: anyone who can write an object can write that header.

`git cat-file -p` shows it sitting in the commit exactly where a real signature would be. `git log --show-signature` hands it to gpg, which says it cannot find valid OpenPGP data. `git verify-commit` exits 1. `%G?` — the format placeholder for signature status — prints `N`, meaning no signature, not "a signature that failed".

And the library reports `gpgsig present: True`.

That is not a Dulwich defect; it is an accurate statement about the object. The defect would be in a tool that turns that boolean into a padlock in a user interface, and tools have done exactly that. Verifying a signature means parsing OpenPGP or SSH signature packets, finding the key, checking the trust path, checking expiry and revocation — none of which a repository library is in the business of doing, and none of which the presence of a header tells you anything about.

So the authority is an exit status, from a program built for the job: `git verify-commit` for commits, `git verify-tag` for tags. Zero or non-zero, and nothing else is evidence. [[signing-and-releases]] is where the signing side of this lives.

## Credentials are a protocol, not a file

```console runnable
$ cat bin/git-credential-lab
#!/bin/sh
case "$1" in
    get)
        while read -r line; do
            [ -z "$line" ] && break
            echo "the helper was asked about: $line" >&2
        done
        echo "username=learner"
        echo "password=labpass"
        ;;
    store)
        echo "the helper was asked to store a credential" >&2
        ;;
    erase)
        echo "the helper was asked to erase a credential" >&2
        ;;
esac

$ git -C client config get credential.helper
lab

$ PATH=$L/bin:$PATH; printf "protocol=https\nhost=example.invalid\npath=team/project.git\n\n" | git -C client credential fill
the helper was asked about: protocol=https
the helper was asked about: host=example.invalid
protocol=https
host=example.invalid
username=learner
password=labpass

$ git -C client config set credential.useHttpPath true

$ PATH=$L/bin:$PATH; printf "protocol=https\nhost=example.invalid\npath=team/project.git\n\n" | git -C client credential fill
the helper was asked about: protocol=https
the helper was asked about: host=example.invalid
the helper was asked about: path=team/project.git
protocol=https
host=example.invalid
path=team/project.git
username=learner
password=labpass

$ python3 -c "import dulwich.client as c; print([n for n in dir(c) if \"cred\" in n.lower()])"
['DEFAULT_GIT_CREDENTIALS_PATHS', 'get_credentials_from_store']
```

A credential helper is not a plugin and not a library interface. It is an ordinary program on `PATH`, named `git-credential-<something>`, that gets `get`, `store` or `erase` as its first argument and speaks a plain line protocol on its standard input and output. The one here fits in twenty lines of shell and prints what it was asked, so you can watch the conversation.

`git credential fill` is the client side, and it is a command you can run by hand: feed it the attributes you know, get back the attributes plus a username and password. The first run tells the helper the protocol and the host — and nothing else.

Then `credential.useHttpPath` is turned on and the same request is made again, and this time the helper is told the path as well. That one setting is the difference between one credential for a whole host and a different credential for each repository on it, and Git's default is the former.

Which brings the lesson back to libraries. Dulwich's HTTP client has `get_credentials_from_store` and `DEFAULT_GIT_CREDENTIALS_PATHS`, and that pair of names is the complete story: it can read the file that the `credential-store` helper writes — a plain-text file, which is why most people do not use that helper — and it does not speak the protocol. A credential in a system keychain, or minted on demand by a helper that calls an API, does not exist as far as it is concerned, and neither does the `useHttpPath` rule.

None of which needs reimplementing, because `git credential fill` is right there and will answer for whatever helper is configured. [[configuration-and-credentials]] covers the helpers themselves.

## Borrow the answers

```console runnable
$ git -C ignored check-ignore -v local.env; print "check-ignore exit $?"
.gitignore:1:local.env	local.env
check-ignore exit 0

$ git -C ignored check-ignore -v a.txt; print "check-ignore exit $?"
check-ignore exit 1

$ git -C eol check-attr text -- windows.txt
windows.txt: text: auto

$ git -C filters check-attr -a -- shouted.txt
shouted.txt: filter: upper

$ git -C signed verify-commit HEAD > /dev/null 2>&1; print "verify-commit exit $?"
verify-commit exit 1
```

Four questions came up in this lesson that a library answered differently from Git, and all four have a Git command that answers them cheaply and exactly.

`git check-ignore -v` says whether a path is ignored, and when it is, names the file, the line number and the rule that decided it — exit 0 when it matched, exit 1 when nothing did. That is more than an ignored-or-not boolean: it is the explanation a user needs when the answer surprises them.

`git check-attr` says what attributes apply to a path after every `.gitattributes` in the hierarchy has had its say, and `-a` lists all of them rather than the ones you named.

`git verify-commit` gives the only trustworthy answer about a signature, in its exit status.

`git credential fill` resolves a credential through whatever helper is configured, without your program knowing what that helper is.

Every one of them is a small program with a stable, parseable output and a meaningful exit status, and the batch reasoning from the previous lesson applies: ask many questions of one process where the command supports it, and gate the library behind the answers. Use the library for the work it is good at — walking objects in memory, in your own language, without a process per question — and ask Git the questions where being wrong is expensive.

## What the manual says

```console runnable
$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       core.hooksPath$/,+5p"
       core.hooksPath
           By default Git will look for your hooks in the $GIT_DIR/hooks
           directory. Set this to different path, e.g.  /etc/git/hooks, and
           Git will try to find your hooks in that directory, e.g.
           /etc/git/hooks/pre-receive instead of in
           $GIT_DIR/hooks/pre-receive.

$ MANWIDTH=78 git help attributes 2>/dev/null | col -bx | sed -n "/^           Set to string value .auto.$/,+6p"
           Set to string value "auto"
               When text is set to "auto", Git decides by itself whether the
               file is text or binary. If it is text and the file was not
               already in Git with CRLF endings, line endings are converted
               on checkin and checkout as described above. Otherwise, no
               conversion is done on checkin or checkout.


$ MANWIDTH=78 git help credentials 2>/dev/null | col -bx | sed -n "/^       Credential helpers, on the other hand, are external programs/,+5p"
       Credential helpers, on the other hand, are external programs from
       which Git can request both usernames and passwords; they typically
       interface with secure storage provided by the OS or other programs.
       Alternatively, a credential-generating helper might generate
       credentials for certain servers via some API.


$ MANWIDTH=78 git help config 2>/dev/null | col -bx | sed -n "/^       credential.useHttpPath$/,+4p"
       credential.useHttpPath
           When acquiring credentials, consider the "path" component of an
           http or https URL to be important. Defaults to false. See
           gitcredentials(7) for more information.


$ MANWIDTH=78 git help verify-commit 2>/dev/null | col -bx | sed -n "/^DESCRIPTION/,+3p"
DESCRIPTION
       Validates the GPG signature created by git commit -S on the commit
       objects given on the command line.
```

Five passages.

`git-config(1)` on `core.hooksPath`: by default Git looks in `$GIT_DIR/hooks`, and this points it somewhere else, with `/etc/git/hooks` as the example — which tells you what it is for, a hook directory managed outside the clone.

`gitattributes(5)` on `text=auto`: Git decides by itself whether the file is text or binary, and if it is text **and the file was not already in Git with CRLF endings**, line endings are converted on checkin and checkout. The clause in the middle is the one that catches people, and it is why the file the library committed with its carriage returns will keep them.

`gitcredentials(7)` on helpers: external programs from which Git can request both usernames and passwords, typically interfacing with secure storage provided by the operating system, or generating credentials for certain servers through an API. External programs — not plugins, not a library.

`git-config(1)` on `credential.useHttpPath`: when acquiring credentials, consider the path component of an HTTP or HTTPS URL to be important. Defaults to false.

And `git-verify-commit(1)`: validates the GPG signature created by `git commit -S` on the commit objects given on the command line. Validates, singular and specific — that is the sentence to point at when somebody suggests checking for the header instead.

The next lesson puts all of this into one small service: a repository-inspection endpoint built on the subprocess harness, with the paths and revisions it is given treated as input from a stranger.

```task
id: compat-hooks-path
title: Watch a policy hook stop one implementation and not the other
goal: |
  `~/lab/embedding-git/hookspath` holds a repository whose hooks live where `core.hooksPath` points, and a `tools/commit-with-library.py` that commits the staged index with the library.

  Stage a change, try to commit it with Git, then commit the same staged change with the library, and record what each one did. Write four files in the lab directory, not inside the repository:

  - `hooksdir.txt`: the value of `core.hooksPath` in that repository;
  - `gitexit.txt`: the exit status of the `git commit` that the hook saw;
  - `aftergit.txt`: how many commits the branch has after Git's attempt;
  - `afterlib.txt`: how many commits it has after the library's commit.
hints:
  - '`git config get` reads one variable; you do not need to be inside the repository if you use `git -C`.'
  - 'An exit status has to be read from `$?` on the line after the command, before anything else overwrites it.'
  - 'Send the failing commit output to `/dev/null` so the status is the only thing you keep.'
  - '`tools/commit-with-library.py <repo> <message>` commits whatever is already staged.'
checks:
  - name: The hooks are not in .git/hooks
    run: "cd /home/learner/lab/embedding-git/hookspath && cat hooksdir.txt"
    expect: "policy"
  - name: Git was refused
    run: "cd /home/learner/lab/embedding-git/hookspath && cat gitexit.txt"
    expect: "1"
  - name: And wrote nothing
    run: "cd /home/learner/lab/embedding-git/hookspath && cat aftergit.txt"
    expect: "1"
  - name: The library was not refused
    run: "cd /home/learner/lab/embedding-git/hookspath && cat afterlib.txt"
    expect: "2"
setup: |
  COMPAT_DIR=/home/learner/lab/embedding-git/hookspath
  @include shared/compat-start.sh
solution: |
  L=/home/learner/lab/embedding-git/hookspath
  cd $L
  git -C hooks config get core.hooksPath > $L/hooksdir.txt
  printf 'beta\n' >> hooks/a.txt
  git -C hooks add a.txt
  git -C hooks commit -m "a change the policy should stop" > /dev/null 2>&1
  echo $? > $L/gitexit.txt
  git -C hooks log --oneline | wc -l > $L/aftergit.txt
  python3 tools/commit-with-library.py hooks "a change the library allowed" > /dev/null
  git -C hooks log --oneline | wc -l > $L/afterlib.txt
```

```task
id: compat-line-endings
title: Store the same bytes twice and compare the blobs
goal: |
  `~/lab/embedding-git/lineendings` holds the `eol` repository, whose `.gitattributes` asks for `* text=auto`. `windows.txt` was written with CRLF line endings and committed by Git.

  Write `copy.txt` in that repository with exactly the same bytes as `windows.txt` was written with — `alpha`, carriage return, line feed, `beta`, carriage return, line feed — then stage and commit it with the library, and compare what the two implementations stored. Write four files in the lab directory:

  - `gitsize.txt`: the size in bytes of the blob Git stored for `windows.txt`;
  - `libsize.txt`: the size in bytes of the blob the library stored for `copy.txt`;
  - `same.txt`: the single word `same` if the two blobs have the same object id, or `different` if they do not;
  - `cr.txt`: how many carriage return bytes are in the blob the library stored.
hints:
  - '`printf` interprets a backslash escape, and the one for a carriage return is the letter r.'
  - '`git cat-file -s <rev>:<path>` prints a blob size without printing the blob.'
  - '`git rev-parse HEAD:<path>` gives you the object id of a path in a commit, which is what you compare.'
  - '`tr -cd` deletes every character except the ones you name, so piping a blob through it and counting what is left counts one byte value.'
checks:
  - name: What Git stored
    run: "cd /home/learner/lab/embedding-git/lineendings && cat gitsize.txt"
    expect: "11"
  - name: What the library stored
    run: "cd /home/learner/lab/embedding-git/lineendings && cat libsize.txt"
    expect: "13"
  - name: Same text, two objects
    run: "cd /home/learner/lab/embedding-git/lineendings && cat same.txt"
    expect: "different"
  - name: The carriage returns survived
    run: "cd /home/learner/lab/embedding-git/lineendings && cat cr.txt"
    expect: "2"
setup: |
  COMPAT_DIR=/home/learner/lab/embedding-git/lineendings
  @include shared/compat-start.sh
solution: |
  L=/home/learner/lab/embedding-git/lineendings
  cd $L
  printf 'alpha\r\nbeta\r\n' > eol/copy.txt
  python3 tools/add-with-library.py eol copy.txt > /dev/null
  python3 tools/commit-with-library.py eol "a copy added by the library" > /dev/null
  git -C eol cat-file -s HEAD:windows.txt > $L/gitsize.txt
  git -C eol cat-file -s HEAD:copy.txt > $L/libsize.txt
  A=$(git -C eol rev-parse HEAD:windows.txt)
  B=$(git -C eol rev-parse HEAD:copy.txt)
  if [ "$A" = "$B" ]; then echo same > $L/same.txt; else echo different > $L/same.txt; fi
  git -C eol cat-file -p HEAD:copy.txt | tr -cd '\r' | wc -c > $L/cr.txt
```

```task
id: compat-signature-authority
title: Decide whether a commit is signed
goal: |
  `~/lab/embedding-git/signature` holds the `signed` repository, whose tip carries a `gpgsig` header, and `tools/read-signature.py`, which reports what the library can see.

  Work out whether that commit is signed, and record both the appearance and the verdict. Write four files in the lab directory:

  - `header.txt`: how many lines of the raw commit object begin with `gpgsig`;
  - `libsays.txt`: the value the library reports for `gpgsig present`, exactly as it prints it;
  - `verify.txt`: the exit status of `git verify-commit HEAD`;
  - `status.txt`: what `%G?` expands to for that commit.

  Point `GNUPGHOME` at the `gnupghome` directory in the lab before running anything that reaches for a key, so nothing is written to your home directory.
hints:
  - '`git cat-file -p HEAD` prints the object as stored, headers and all, and `grep -c` counts matching lines.'
  - '`tools/read-signature.py <repo>` prints one labelled line per fact; the value you want is the last field of one of them.'
  - 'Discard the output of `git verify-commit` and keep only `$?`.'
  - '`git log -1 --format=%G?` prints the signature status on its own, and a single letter is the whole answer.'
checks:
  - name: It certainly looks signed
    run: "cd /home/learner/lab/embedding-git/signature && cat header.txt"
    expect: "1"
  - name: And the library agrees that the header is there
    run: "cd /home/learner/lab/embedding-git/signature && cat libsays.txt"
    expect: "True"
  - name: The command that actually checks disagrees
    run: "cd /home/learner/lab/embedding-git/signature && cat verify.txt"
    expect: "1"
  - name: No signature, not a bad one
    run: "cd /home/learner/lab/embedding-git/signature && cat status.txt"
    expect: "N"
setup: |
  COMPAT_DIR=/home/learner/lab/embedding-git/signature
  @include shared/compat-start.sh
solution: |
  L=/home/learner/lab/embedding-git/signature
  cd $L
  GNUPGHOME=$L/gnupghome
  export GNUPGHOME
  git -C signed cat-file -p HEAD | grep -c '^gpgsig' > $L/header.txt
  python3 tools/read-signature.py signed | grep '^gpgsig present' | sed 's/.*  *//' > $L/libsays.txt
  git -C signed verify-commit HEAD > /dev/null 2>&1
  echo $? > $L/verify.txt
  git -C signed log -1 --format='%G?' > $L/status.txt
```

```task
id: compat-borrow-the-oracles
title: Ask Git the four questions instead
goal: |
  `~/lab/embedding-git/oracles` holds all six repositories, the credential helper in `bin`, and the `client` repository configured to use it.

  Answer four questions by asking Git rather than reimplementing anything. Write four files in the lab directory:

  - `rule.txt`: the part of `git check-ignore -v local.env` before the tab, run in the `ignored` repository — the file, line and pattern that decided it;
  - `attr.txt`: the whole line `git check-attr text` prints for `windows.txt` in the `eol` repository;
  - `told.txt`: two lines, how many attributes the helper was told about on a `git credential fill` for `https://example.invalid/team/project.git` before `credential.useHttpPath` is turned on, and then after;
  - `cred.txt`: the password line that `git credential fill` returned.

  The helper writes each attribute it was asked about to standard error, prefixed with `the helper was asked about:`.
hints:
  - 'The helper is a program on `PATH`, so put `bin` in front of `PATH` before any credential command.'
  - '`git credential fill` reads attributes from standard input, one `key=value` per line, ending with a blank line.'
  - 'To count what the helper said, keep standard error and throw standard output away: `2>&1 >/dev/null` in that order.'
  - '`git config set credential.useHttpPath true` is the change between the two counts.'
checks:
  - name: Which rule, in which file, on which line
    run: "cd /home/learner/lab/embedding-git/oracles && cat rule.txt"
    expect: ".gitignore:1:local.env"
  - name: What the attributes say
    run: "cd /home/learner/lab/embedding-git/oracles && cat attr.txt"
    expect: "windows.txt: text: auto"
  - name: Two attributes, then three
    run: "cd /home/learner/lab/embedding-git/oracles && cat told.txt"
    expect: |
      2
      3
  - name: And the credential came back
    run: "cd /home/learner/lab/embedding-git/oracles && cat cred.txt"
    expect: "password=labpass"
setup: |
  COMPAT_DIR=/home/learner/lab/embedding-git/oracles
  @include shared/compat-start.sh
solution: |
  L=/home/learner/lab/embedding-git/oracles
  cd $L
  PATH=$L/bin:$PATH
  git -C ignored check-ignore -v local.env | cut -f1 > $L/rule.txt
  git -C eol check-attr text -- windows.txt > $L/attr.txt
  ASK='protocol=https\nhost=example.invalid\npath=team/project.git\n\n'
  printf "$ASK" | git -C client credential fill 2>&1 >/dev/null | grep -c 'asked about' > $L/told.txt
  git -C client config set credential.useHttpPath true
  printf "$ASK" | git -C client credential fill 2>&1 >/dev/null | grep -c 'asked about' >> $L/told.txt
  printf "$ASK" | git -C client credential fill 2>/dev/null | grep '^password=' > $L/cred.txt
```

```quiz
id: compat-why-the-library-committed
question: "A repository sets `core.hooksPath` to a directory holding a `pre-commit` hook that refuses everything. `git commit` is refused; a commit made through Dulwich succeeds. What is the explanation?"
options:
  - id: a
    text: "The library runs hooks, but only the ones in `.git/hooks`; it does not honour `core.hooksPath`, and that directory is empty"
    correct: true
  - id: b
    text: "Libraries never run hooks, because hooks are a feature of the `git` command rather than of the repository"
  - id: c
    text: "The hook was not executable, and Git reported the failure while the library ignored it"
  - id: d
    text: "`core.hooksPath` applies only to server-side hooks, so neither implementation should have run it"
explanation: |
  The distinction matters because the obvious answer is the wrong one. Dulwich does run `pre-commit`, `commit-msg` and `post-commit` — from the standard location. What it does not implement is the one variable that moves that location, which is precisely the mechanism an organisation uses to ship a reviewed hook directory to every clone. So the policy that is actually deployed is invisible, and a policy nobody uses any more would have been honoured. Worth remembering alongside the larger point: client-side hooks are feedback, not enforcement, since `git commit --no-verify` skips them too. Enforcement lives on the server.
```

```quiz
id: compat-crlf-blob
question: "Under `* text=auto`, Git stored a CRLF file as 11 bytes with line feeds only. A library staged a file with identical bytes and stored 13, carriage returns included. `git status` is clean. What has gone wrong, and when will it show?"
options:
  - id: a
    text: "The repository now holds two encodings of the same kind of text; it shows the next time Git touches the second file, as a diff of every line"
    correct: true
  - id: b
    text: "Nothing — `text=auto` only affects checkout, so both blobs are correct and will be converted on the way out"
  - id: c
    text: "The second file is corrupt and Git will refuse to check it out"
  - id: d
    text: "`git status` is wrong; it should be reporting the second file as modified immediately"
explanation: |
  Both blobs are valid objects and `git status` is telling the truth: the working tree matches what was stored, because what was stored is what was on disk. The inconsistency is between the two files, not between the index and the tree. When somebody next edits the library's file with an editor that saves line feeds and stages it with Git, normalisation finally happens and the whole file appears to change. Note the clause in the manual that makes this sticky: conversion on checkin happens if the file was *not already in Git with CRLF endings* — so having stored it once wrong, Git will politely leave it wrong.
```

```quiz
id: compat-header-vs-signature
question: "A commit object contains a `gpgsig` header. Which statement is true?"
options:
  - id: a
    text: "Nothing yet — anyone who can write an object can write that header; only the exit status of `git verify-commit` is evidence"
    correct: true
  - id: b
    text: "The commit is signed, though the key may be unknown locally"
  - id: c
    text: "The commit is signed and valid, since Git refuses to store a commit whose signature does not verify"
  - id: d
    text: "The header proves the committer had a key, even if the signature has since expired"
explanation: |
  The commit in this lesson was written with `git hash-object -t commit -w --stdin` and its entire signature is an English sentence; Git stored it without complaint, because object writing does not validate headers. The library accurately reports that the header is present, which is a statement about bytes and not about trust. Verification means parsing the signature packets, finding the key, and checking the trust path, expiry and revocation — `git verify-commit` for commits and `git verify-tag` for tags, with the exit status as the answer. A padlock drawn from `commit.gpgsig is not None` is a lie told confidently.
```

```quiz
id: compat-silence-is-not-success
question: "`git add` on an ignored path prints a refusal and exits 1. The library's `add` on the same path returns normally and stages nothing. Which habit does this argue for?"
options:
  - id: a
    text: "After a library call that was supposed to change something, assert that it changed — read the index or the id back rather than treating the absence of an exception as success"
    correct: true
  - id: b
    text: "Wrap every library call in a try block, since the exception is the only reliable signal"
  - id: c
    text: "Call `git add` through a subprocess for every staging operation, because library staging cannot be trusted"
  - id: d
    text: "Disable `.gitignore` handling in the library so that both implementations behave identically"
explanation: |
  Both implementations honoured the ignore rule, so neither is wrong about the file; they disagree about how much to say. A caller written as "call it, catch the exception, otherwise report success" concludes the file was staged and goes on to commit a change that is not in the commit — a bug that survives testing for a long time, because the happy path really is happy. The fix is cheap and general: after staging, read the index; after committing, compare the id; after writing a ref, read it back. The exception is a signal, not the signal.
```
