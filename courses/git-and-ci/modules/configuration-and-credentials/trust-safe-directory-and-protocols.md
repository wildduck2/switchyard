---
id: trust-safe-directory-and-protocols
title: "Trust and transport restrictions"
summary: "Two of Git's defaults exist because someone found a way to turn a repository on disk into a command somebody else ran. One refuses to work in a repository you do not own; the other refuses to fetch over a transport that can run a program. Both announce themselves with a short fatal message that looks like a bug and is not. This lesson triggers each of them on a disposable fixture, lifts them for exactly one command, and says what the permanent forms cost."
minutes: 70
objectives:
  - "Recognise the dubious ownership message and say what Git compared to produce it"
  - "Lift the ownership check for one command with git -c safe.directory"
  - "Add a lasting exception in the global configuration, and remove it again"
  - "Explain why a repository's own configuration cannot vouch for it"
  - "Name the transports protocol.allow and protocol.<name>.allow control, and the three values they take"
  - "Reproduce the submodule clone that the file transport restriction stops"
  - "Allow a transport for one command without loosening anything permanently"
  - "Say why the ext transport is refused by default and should stay that way"
sources:
  - title: "git-config(1), safe.directory"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-safedirectory
  - title: "git-config(1), protocol.allow"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-protocolallow
  - title: "gitfaq(7), the dubious ownership message"
    url: https://git-scm.com/docs/gitfaq
resources:
  - title: "git-remote-ext(1)"
    url: https://git-scm.com/docs/git-remote-ext
    kind: reference
    note: "The transport that runs a command of the URL's choosing, which is why it is refused unless you say otherwise."
  - title: "gitsubmodules(7)"
    url: https://git-scm.com/docs/gitsubmodules
    kind: reference
    note: "Where submodule URLs come from, which is the reason the file transport was restricted for them."
  - title: "git(1), GIT_ALLOW_PROTOCOL"
    url: https://git-scm.com/docs/git#Documentation/git.txt-codeGITALLOWPROTOCOLcode
    kind: reference
    note: "The environment form of the same restriction, read before the configuration."
---

## Two refusals that look like bugs

Git will sometimes stop before doing anything and print a `fatal:` line about ownership or about a transport. Both messages arrive out of nowhere on a command that worked yesterday, and both are deliberate: each one closes a way of turning a repository into a command somebody else chose.

The first is about who owns the directory. The second is about which transports a URL may use. They are unrelated mechanisms with the same shape — a default that says no, a setting that says yes for one path or one protocol, and a blunt instrument that says yes to everything and should stay in its box.

The lab has three repositories to try them on.

```console runnable
$ pwd
/home/learner/lab/configuration-and-credentials/trust/mine

$ ls -l ..
total 12
drwxr-xr-x 3 learner learner 4096 Oct 20 10:09 mine
drwxr-xr-x 4 learner learner 4096 Oct 20 10:09 super
drwxr-xr-x 3 root    root    4096 Oct 20 10:09 theirs

$ git log --oneline
37873ef Start the yard book

$ git status --short
```

`mine` is an ordinary repository. `super` is a small superproject whose one submodule is a path on this machine. `theirs` is a copy of `mine` that belongs to root, which is what an untrusted repository looks like from Git's side.

## Dubious ownership

```console runnable
$ git -C ../theirs log --oneline
fatal: detected dubious ownership in repository at '/home/learner/lab/configuration-and-credentials/trust/theirs'
To add an exception for this directory, call:

	git config --global --add safe.directory /home/learner/lab/configuration-and-credentials/trust/theirs

$ git -C ../theirs status --short
fatal: detected dubious ownership in repository at '/home/learner/lab/configuration-and-credentials/trust/theirs'
To add an exception for this directory, call:

	git config --global --add safe.directory /home/learner/lab/configuration-and-credentials/trust/theirs

$ ls -ld ../theirs ../theirs/.git
drwxr-xr-x 3 root root 4096 Oct 20 10:09 ../theirs
drwxr-xr-x 7 root root 4096 Oct 20 10:09 ../theirs/.git

$ id -un
learner
```

Git compared the owner of the repository directory with the user running the command — `root` against `learner` — found they differ, and stopped. Not a permission error: the directory is `drwxr-xr-x`, so every one of those files is readable. Git refused on purpose.

The reason is that a repository is executable. `.git/config` can name a pager, an editor, an external diff driver, a `core.fsmonitor` program; `.git/hooks` holds scripts. Running `git log` in a directory somebody else controls can therefore run their program as you. On a shared machine, in a world-writable temporary directory, or in a container where the files came in as root, that is a real way in — and so Git decided in 2.35.2 that a repository you do not own is one it will not touch until you say otherwise.

The message tells you exactly which command fixes it, which is a kindness and also a trap: it is global, it is permanent, and it is the right answer only when the ownership is something you understand.

```quiz
id: trust-why-ownership
question: "Why does Git refuse to run in a repository owned by another user, even when every file is readable?"
options:
  - text: "Because the repository can name programs Git will run, so reading it is not a passive act"
    correct: true
  - "Because the index cannot be written by a different user"
  - "Because object files would be created with the wrong owner"
  - "Because a repository records the user who created it and checks it on every command"
explain: "config can point at a pager, an editor or a diff driver, and hooks are scripts; a repository is executable, not just readable."
```

## A repository cannot vouch for itself

The setting that lifts the check is `safe.directory`, and this fixture has one sitting in the untrusted repository's own configuration file.

```console runnable
$ git config get --file ../theirs/.git/config safe.directory
/home/learner/lab/configuration-and-credentials/trust/theirs

$ git -C ../theirs rev-parse --git-dir
fatal: detected dubious ownership in repository at '/home/learner/lab/configuration-and-credentials/trust/theirs'
To add an exception for this directory, call:

	git config --global --add safe.directory /home/learner/lab/configuration-and-credentials/trust/theirs
```

The value is there, Git can read it, and Git ignores it. `safe.directory` is only honoured from the system configuration, from the global configuration and from the command line — never from the repository's own config, never from a worktree config, never from a `.gitmodules`.

Once you see why, the rest of the design follows. If a repository could declare itself trustworthy, the check would protect nothing: anyone handing you a malicious repository would simply include the exception in it. The same rule applies to everything else that would be dangerous to take from the repository being inspected, which is why `core.fsmonitor`, `core.hooksPath` and the `*.<name>.command` settings are all refused from an untrusted source as well.

## Lifting it for one command

```console runnable
$ git -c safe.directory=/home/learner/lab/configuration-and-credentials/trust/theirs -C ../theirs log --oneline
37873ef Start the yard book

$ git -c safe.directory=/home/learner/lab/configuration-and-credentials/trust/mine -C ../theirs log --oneline
fatal: detected dubious ownership in repository at '/home/learner/lab/configuration-and-credentials/trust/theirs'
To add an exception for this directory, call:

	git config --global --add safe.directory /home/learner/lab/configuration-and-credentials/trust/theirs

$ git -c safe.directory="*" -C ../theirs log --oneline
37873ef Start the yard book
```

`git -c safe.directory=<path>` is the version to reach for first. It applies to one command, it names the one path, and it leaves nothing behind.

The second run shows the matching is exact: a `safe.directory` naming a different repository does nothing for this one. The path must be the repository's own directory, written in full, with no trailing slash.

The third is `*`, which switches the check off entirely for that command. It is there for scripts that legitimately walk many repositories, and as a one-command `-c` override it is a reasonable tool. Written into a configuration file it is a different thing: it turns the protection off for every repository you will ever open, on a machine where the next one might not be yours.

## A lasting exception

When a repository really is yours and the ownership is just an artefact — a volume mounted from elsewhere, a checkout made by a build agent, a container running as root — the exception belongs in the global configuration.

```console runnable
$ git config --global --add safe.directory /home/learner/lab/configuration-and-credentials/trust/theirs

$ git config get --global --all safe.directory
/home/learner/lab/configuration-and-credentials/trust/theirs

$ git -C ../theirs log --oneline
37873ef Start the yard book

$ git config set --global --append safe.directory /home/learner/lab/configuration-and-credentials/trust/mine

$ git config get --global --all safe.directory
/home/learner/lab/configuration-and-credentials/trust/theirs
/home/learner/lab/configuration-and-credentials/trust/mine

$ cat ~/.gitconfig
[safe]
	directory = /home/learner/lab/configuration-and-credentials/trust/theirs
	directory = /home/learner/lab/configuration-and-credentials/trust/mine

$ git config unset --global --all safe.directory

$ git config get --global --default none safe.directory
none

$ git -C ../theirs log --oneline
fatal: detected dubious ownership in repository at '/home/learner/lab/configuration-and-credentials/trust/theirs'
To add an exception for this directory, call:

	git config --global --add safe.directory /home/learner/lab/configuration-and-credentials/trust/theirs
```

The command the hint printed works as printed: `git config --global --add safe.directory <path>` is the old syntax, and the modern `git config set --global --append` does the same thing. The key is multi-valued, so a second path adds rather than replaces, and `~/.gitconfig` ends up with one `directory =` line per repository.

`git config unset --global --all safe.directory` takes them all away again, and the refusal comes straight back. Two details are worth knowing before you write one of these.

The value may begin with `%(prefix)/`, which expands to Git's installation prefix — useful in a system configuration shipped with a package.

A value of `*` matches everything, and a leading `*` is the only wildcard; there is no partial globbing, so `/home/*/repo` is not a pattern, it is a literal path that will never match.

```quiz
id: trust-where-safe
question: "Which configuration sources is `safe.directory` read from?"
options:
  - text: "System, global and the command line only"
    correct: true
  - "All of them, like any other setting"
  - "Only the global configuration"
  - "Only the command line, because it is a security setting"
explain: "A repository that could vouch for itself would make the check pointless, so the repository's own config is ignored for this key."
```

## Which transports are allowed

The second refusal is about URLs. Every remote URL names a transport — `file`, `git`, `ssh`, `http`, `https`, `ext` and a few more — and each one has a policy.

```console runnable
$ git clone -q ../mine ../copy

$ git -C ../copy log --oneline
37873ef Start the yard book

$ git -c protocol.file.allow=never clone ../mine ../refused
Cloning into '../refused'...
fatal: transport 'file' not allowed

$ git -c protocol.allow=never clone ../mine ../refused
Cloning into '../refused'...
fatal: transport 'file' not allowed

$ GIT_PROTOCOL_FROM_USER=0 git clone ../mine ../refused
Cloning into '../refused'...
fatal: transport 'file' not allowed
```

A clone from a path on this machine works, because `file` is allowed when the URL came from you. Then three ways of stopping it.

`protocol.file.allow=never` refuses that one transport. `protocol.allow=never` sets the default for every transport that has no policy of its own. And `GIT_PROTOCOL_FROM_USER=0` says that the URL did not come from a person typing it — which is the whole mechanism, because the three values a policy can take are:

`always` — allowed however the URL arrived.

`never` — refused however it arrived.

`user` — allowed only when the URL came from the user directly, and refused when Git found it somewhere else.

`user` is the default for `file`, and that is why the clone above worked while the next section fails. A URL you typed is from the user; a URL Git read out of a `.gitmodules` file, or followed from an HTTP redirect, is not.

## The submodule that will not clone

```console runnable
$ cat ../super/.gitmodules
[submodule "yard"]
	path = yard
	url = /home/learner/lab/configuration-and-credentials/trust/mine

$ git clone -q ../super ../market

$ git -C ../market submodule update --init
Submodule 'yard' (/home/learner/lab/configuration-and-credentials/trust/mine) registered for path 'yard'
Cloning into '/home/learner/lab/configuration-and-credentials/trust/market/yard'...
fatal: transport 'file' not allowed
fatal: clone of '/home/learner/lab/configuration-and-credentials/trust/mine' into submodule path '/home/learner/lab/configuration-and-credentials/trust/market/yard' failed
Failed to clone 'yard'. Retry scheduled
Cloning into '/home/learner/lab/configuration-and-credentials/trust/market/yard'...
fatal: transport 'file' not allowed
fatal: clone of '/home/learner/lab/configuration-and-credentials/trust/mine' into submodule path '/home/learner/lab/configuration-and-credentials/trust/market/yard' failed
Failed to clone 'yard' a second time, aborting

$ git -C ../market -c protocol.file.allow=always submodule update --init
Cloning into '/home/learner/lab/configuration-and-credentials/trust/market/yard'...
done.
Submodule path 'yard': checked out '37873efc9b70893d6495aaf4963b1ec47faf022a'

$ ls ../market/yard
yard.md
```

The superproject's `.gitmodules` names a plain path. Cloning the superproject is fine; initialising the submodule is not, because that URL came from a file in the repository rather than from you, and the `user` policy refuses it. Git retries once and gives up, and the message is the same `transport 'file' not allowed`.

This default arrived in 2.38.1, and the reason is worth knowing. A submodule URL of `../../x` is resolved against the superproject's own URL, and with enough `..` it reaches a path on your machine — one the superproject's author can arrange to contain a repository with hooks in it. Cloning a project, which feels like reading, would then run their script. Closing it cost everybody who legitimately keeps submodules as local paths, which is why the override exists and is used so often.

`git -c protocol.file.allow=always submodule update --init` is that override, scoped to one command, and the submodule checks out. The habit worth forming is the `-c`: a `protocol.file.allow=always` in your global configuration restores the hole for every repository you clone from then on.

```quiz
id: trust-submodule-file
question: "`git clone` of a superproject succeeds, but `git submodule update --init` fails with `transport 'file' not allowed`. Why?"
options:
  - text: "The submodule URL came from .gitmodules, not from you, and file is allowed only for user-supplied URLs"
    correct: true
  - "Submodules may never use the file transport"
  - "The superproject was cloned over a different transport"
  - "The submodule repository is owned by another user"
explain: "The policy value user draws exactly this line, and a URL read out of a file falls on the wrong side of it."
```

## The transport that runs a command

```console runnable
$ git ls-remote "ext::git-upload-pack /home/learner/lab/configuration-and-credentials/trust/mine"
fatal: transport 'ext' not allowed

$ git -c protocol.ext.allow=never ls-remote "ext::git-upload-pack /home/learner/lab/configuration-and-credentials/trust/mine"
fatal: transport 'ext' not allowed

$ git config get --default unset protocol.allow
unset

$ git config get --default unset protocol.ext.allow
unset
```

`ext::` is a transport whose URL *is* a command line: Git runs the program named in it and speaks the pack protocol over its standard input and output. It exists for tunnelling through something unusual, and it is refused by default — `never`, not `user` — because a URL that runs a program is a URL that must never arrive from anywhere but a deliberate decision.

Both runs give the same `transport 'ext' not allowed`, and the explicit `protocol.ext.allow=never` only restates the default. Neither `protocol.allow` nor `protocol.ext.allow` is set here, which is the point: the policy that refuses `ext` is built in, and nothing in a repository can change it.

If you ever genuinely need it, the form is the same `-c` for one command, and the thing to check first is where the URL came from. A `ext::` URL in somebody else's `.gitmodules` is not a configuration problem.

## Where that leaves the lab

```console runnable
$ ls -1 ..
copy
market
mine
super
theirs

$ git config get --global --default none safe.directory
none

$ git status --short
```

Five directories, an empty global configuration and a clean working tree: everything in this lesson was either a one-command override or an exception that was taken away again.

What to take away. `fatal: detected dubious ownership` means the directory's owner is not you, and Git stopped before reading anything it could be made to run; lift it with `git -c safe.directory=<path>` for one command, or add the path to the global configuration when you understand why the owner differs. `fatal: transport 'x' not allowed` means a policy refused the URL, and the policy that matters most is `file`, set to `user`, which is why submodules that point at local paths need `-c protocol.file.allow=always`. In both cases the one-command form is the answer and the permanent form is the thing to think twice about.

Submodules and what else their URLs can do are [[submodules-and-vendoring]]; the transports themselves, and what each of them is actually for, are [[hosting-and-transports]].

```quiz
id: trust-ext-default
question: "What is the default policy for the `ext` transport?"
options:
  - text: "never, because an ext URL is a command line Git would run"
    correct: true
  - "user, like file"
  - "always, since it is rarely used"
  - "There is no default; it follows protocol.allow"
explain: "It is the one transport whose URL names a program, so nothing short of a deliberate override enables it."
```

## Practice

```task
id: trust-record-the-refusal
title: Record the refusal, then make the exception
goal: |
  The lab holds `theirs`, a repository owned by another user.

  From the lab's `mine`, write `../refused.txt` with the first line of what Git says when asked for the one-line log of `theirs`.

  Then add a lasting exception for exactly that repository in your account's configuration, write `../allowed.txt` with the one-line log it now produces, and take the exception away again so nothing is left behind.
hints:
  - 'The complaint goes to standard error, so redirect both streams.'
  - 'The message itself prints the command that adds the exception.'
  - '`git config unset --global --all <key>` removes every value of a multi-valued key.'
setup: |
  TRUST_DIR=/home/learner/lab/configuration-and-credentials/refusal
  @include shared/trust-start.sh
checks:
  - name: The refusal was recorded
    run: "cat /home/learner/lab/configuration-and-credentials/refusal/refused.txt"
    expect: |
      fatal: detected dubious ownership in repository at '/home/learner/lab/configuration-and-credentials/refusal/theirs'
  - name: The exception worked, and nothing was left behind
    run: "cat /home/learner/lab/configuration-and-credentials/refusal/allowed.txt && git config get --global --default none safe.directory"
    expect: |
      37873ef Start the yard book
      none
solution: |
  cd ~/lab/configuration-and-credentials/refusal/mine
  git -C ../theirs log --oneline > ../refused.txt 2>&1
  sed -i '2,$d' ../refused.txt
  git config set --global --append safe.directory /home/learner/lab/configuration-and-credentials/refusal/theirs
  git -C ../theirs log --oneline > ../allowed.txt
  git config unset --global --all safe.directory
  cat ../refused.txt ../allowed.txt
```

```task
id: trust-just-this-once
title: Trust it for one command only
goal: |
  From the lab's `mine`, read the one-line log of the lab's `theirs` without writing anything to any configuration file at all, and put the result in `../once.txt`.

  Then show that the exception really was momentary: write `../still.txt` with the first line of what the same command says afterwards, with no override.
hints:
  - '`git -c <key>=<value>` sets a value for one command.'
  - 'The key takes the full path of the repository directory itself.'
  - 'Both files hold one line; the second one is a complaint, so redirect both streams.'
setup: |
  TRUST_DIR=/home/learner/lab/configuration-and-credentials/once
  @include shared/trust-start.sh
checks:
  - name: The one-command override worked
    run: "cat /home/learner/lab/configuration-and-credentials/once/once.txt"
    expect: |
      37873ef Start the yard book
  - name: It left nothing behind, in the file or in the account
    run: "cat /home/learner/lab/configuration-and-credentials/once/still.txt && git config get --global --default none safe.directory"
    expect: |
      fatal: detected dubious ownership in repository at '/home/learner/lab/configuration-and-credentials/once/theirs'
      none
solution: |
  cd ~/lab/configuration-and-credentials/once/mine
  git -c safe.directory=/home/learner/lab/configuration-and-credentials/once/theirs \
    -C ../theirs log --oneline > ../once.txt
  git -C ../theirs log --oneline > ../still.txt 2>&1
  sed -i '2,$d' ../still.txt
  cat ../once.txt ../still.txt
```

```task
id: trust-stop-the-transport
title: Stop a clone that would otherwise work
goal: |
  From the lab's `mine`, clone it to `../copy` the ordinary way, so there is something to compare against.

  Then attempt the same clone to `../blocked`, with the file transport refused for that one command, and write everything it says — ordinary output and complaints alike — to `../blocked.txt`.
hints:
  - 'The setting is `protocol.file.allow`, and one of its three values refuses the transport outright.'
  - 'Set it for the single command rather than in any file.'
  - 'A failed clone leaves no directory behind, which is why there is nothing to tidy up.'
setup: |
  TRUST_DIR=/home/learner/lab/configuration-and-credentials/transport
  @include shared/trust-start.sh
checks:
  - name: The ordinary clone has the history
    run: "git -C /home/learner/lab/configuration-and-credentials/transport/copy log --oneline"
    expect: |
      37873ef Start the yard book
  - name: The restricted one was refused, and left nothing
    run: "grep '^fatal:' /home/learner/lab/configuration-and-credentials/transport/blocked.txt && ls /home/learner/lab/configuration-and-credentials/transport | grep -c '^blocked$'"
    expect: |
      fatal: transport 'file' not allowed
      0
solution: |
  cd ~/lab/configuration-and-credentials/transport/mine
  git clone -q ../mine ../copy
  git -c protocol.file.allow=never clone ../mine ../blocked > ../blocked.txt 2>&1
  cat ../blocked.txt
```

```task
id: trust-submodule-override
title: Get the submodule in anyway
goal: |
  Clone the lab's `super` to `../market`, then try to initialise its submodule and write everything that attempt says — ordinary output and complaints alike — to `../tried.txt`.

  Then initialise it for real, allowing the transport for that one command only, so that `../market/yard` ends up checked out.

  Leave no `protocol.*` setting in any configuration file.
hints:
  - 'The URL recorded for the submodule is a path on this machine, which Git found in a file rather than from you.'
  - 'The value that allows a transport however the URL arrived is `always`.'
  - '`git -c <key>=<value>` goes before the subcommand, not after it.'
setup: |
  TRUST_DIR=/home/learner/lab/configuration-and-credentials/submodule
  @include shared/trust-start.sh
checks:
  - name: The first attempt was refused
    run: "sed -n \"s/.*\\(fatal: transport 'file' not allowed\\)/\\1/p\" /home/learner/lab/configuration-and-credentials/submodule/tried.txt | sort -u"
    expect: |
      fatal: transport 'file' not allowed
  - name: The submodule is checked out with its history
    run: "cat /home/learner/lab/configuration-and-credentials/submodule/market/yard/yard.md && git -C /home/learner/lab/configuration-and-credentials/submodule/market/yard log --oneline"
    expect: |
      The yard opens at five.
      The gate is locked at nine.
      37873ef Start the yard book
  - name: No transport policy was written down
    run: "git -C /home/learner/lab/configuration-and-credentials/submodule/market config get --default none protocol.file.allow"
    expect: |
      none
solution: |
  cd ~/lab/configuration-and-credentials/submodule/mine
  git clone -q ../super ../market
  git -C ../market submodule update --init > ../tried.txt 2>&1
  git -C ../market -c protocol.file.allow=always submodule update --init
  cat ../tried.txt
```
