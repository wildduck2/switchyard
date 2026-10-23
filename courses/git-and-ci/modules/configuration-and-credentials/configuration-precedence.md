---
id: configuration-precedence
title: "Configuration scopes and conditional includes"
summary: "Git has no single configuration file. Every setting arrives from one of five places — the system file, your home file, the repository, one worktree, or the command line — and the last one to speak wins. This lesson reads settings back with their origin and scope attached, overrides them one command at a time, pulls one file into another with include and includeIf, and gives a single worktree a setting of its own."
minutes: 75
objectives:
  - "Read every setting with the file and scope it came from using git config list --show-origin --show-scope"
  - "Order the five scopes and prove which one a value is taken from"
  - "Override a setting for one command with git -c, and see it reported in the command scope"
  - "Read values as booleans, integers, paths and expiry dates, and supply a default for a missing one"
  - "Query by regular expression, by value, by name only and by URL"
  - "Pull one file into another with include.path, and make it conditional with includeIf gitdir and hasconfig"
  - "Give one worktree its own settings with extensions.worktreeConfig"
  - "Append, comment and remove values, including every value of a multi-valued setting"
sources:
  - title: "git-config(1)"
    url: https://git-scm.com/docs/git-config
  - title: "git-config(1), conditional includes"
    url: https://git-scm.com/docs/git-config#_conditional_includes
  - title: "Pro Git, Customizing Git: Git Configuration"
    url: https://git-scm.com/book/en/v2/Customizing-Git-Git-Configuration
resources:
  - title: "git-worktree(1), configuration"
    url: https://git-scm.com/docs/git-worktree#_configuration_file
    kind: reference
    note: "Why per-worktree settings need an extension turned on, and what else that extension changes."
  - title: "git-var(1)"
    url: https://git-scm.com/docs/git-var
    kind: reference
    note: "The other half of the answer: values Git computes rather than reads, such as the editor and the committer identity."
  - title: "gitglossary(7)"
    url: https://git-scm.com/docs/gitglossary
    kind: reference
    note: "The vocabulary the configuration manual assumes, including worktree, gitdir and pathspec."
---

## No single file

There is no `gitconfig`. There are up to five places a setting can come from, and Git reads all of them in a fixed order, letting each one overwrite what the one before it said. Most of the time this is invisible and convenient. When it is not — when a commit goes out under the wrong address, or a setting you are sure you changed has no effect — the only way out is to ask Git where it is reading from.

```console runnable
$ pwd
/home/learner/lab/configuration-and-credentials/scopes/work

$ ls -1 ..
clients
work

$ cat .git/config
[core]
	repositoryformatversion = 0
	filemode = true
	bare = false
	logallrefupdates = true
	autocrlf = false
[user]
	name = Day Baker
	email = day@yard.example
[pull]
	rebase = true
[gc]
	pruneExpire = 3.weeks.ago
	reflogExpire = 2026-12-01 00:00:00 +0000

$ git config list --show-scope --show-origin
local	file:.git/config	core.repositoryformatversion=0
local	file:.git/config	core.filemode=true
local	file:.git/config	core.bare=false
local	file:.git/config	core.logallrefupdates=true
local	file:.git/config	core.autocrlf=false
local	file:.git/config	user.name=Day Baker
local	file:.git/config	user.email=day@yard.example
local	file:.git/config	pull.rebase=true
local	file:.git/config	gc.pruneexpire=3.weeks.ago
local	file:.git/config	gc.reflogexpire=2026-12-01 00:00:00 +0000

$ git config list --global
fatal: unable to read config file '/home/learner/.gitconfig': No such file or directory

$ git config list --system
fatal: unable to read config file '/etc/gitconfig': No such file or directory
```

Two repositories and a repository-local configuration file to read. `git config list` prints every setting Git can see; `--show-scope` adds which of the five scopes it came from, and `--show-origin` adds the file. Here they all say `local`, because the only file that exists is the one in `.git`.

The last two commands are not errors in the useful sense. They say what is true: this machine has no `/etc/gitconfig` and this account has no `~/.gitconfig`. Every lesson in this course starts that way, which is why the two repositories carry their identities in their own `.git/config`.

## The five scopes

In the order Git reads them, each one able to overwrite the last:

| Scope | File | Who it is for |
| --- | --- | --- |
| `system` | `/etc/gitconfig` | everyone on the machine; needs root to write |
| `global` | `~/.gitconfig` or `~/.config/git/config` | one account, every repository |
| `local` | `.git/config` | one repository |
| `worktree` | `.git/worktrees/<name>/config.worktree` | one worktree of one repository, when turned on |
| `command` | `-c key=value` on the command line | one command |

```console runnable
$ git config get user.email
day@yard.example

$ git config get --show-origin --show-scope user.email
local	file:.git/config	day@yard.example

$ git config set --global user.email keeper@yard.example

$ git config set --global core.pager cat

$ git config list --global --show-origin
file:/home/learner/.gitconfig	user.email=keeper@yard.example
file:/home/learner/.gitconfig	core.pager=cat

$ git config get --show-scope --all user.email
global	keeper@yard.example
local	day@yard.example

$ git config get user.email
day@yard.example
```

`--global` writes `~/.gitconfig`, and the file appears the moment something is written to it. After that there are two answers for `user.email`, and `--all` prints them both, in scope order, with the winner last. A plain `git config get` prints only that winner.

Nothing was removed to make the local value win. Both values are still there, and moving to a repository without a local identity would make the global one visible again. Precedence is resolved on every read, not stored.

## The system file

```console runnable
$ sudo git config set --system init.defaultBranch main

$ git config get --show-scope --show-origin init.defaultBranch
system	file:/etc/gitconfig	main

$ git config list --show-scope | grep -v "^local"
system	init.defaultbranch=main
global	user.email=keeper@yard.example
global	core.pager=cat
```

`--system` writes `/etc/gitconfig`, which belongs to root, so writing it needs `sudo`. Reading it does not. This is where a machine-wide default such as `init.defaultBranch` belongs when every account on the machine should get it.

It is also the scope most likely to surprise you on a machine you did not set up, because nothing in your home directory mentions it. `git config list --show-scope` is the command that shows it, and dropping the `local` lines — which are the bulk of any repository's output — leaves exactly the settings that came from outside.

## One command, one override

```console runnable
$ git -c user.email=stand-in@yard.example config get --show-scope --show-origin user.email
command	command line:	stand-in@yard.example

$ git -c user.email=stand-in@yard.example config list --show-scope | grep user.email
global	user.email=keeper@yard.example
local	user.email=day@yard.example
command	user.email=stand-in@yard.example

$ git -c pull.rebase config get --show-scope --type=bool pull.rebase
command	true

$ git -c user.email=stand-in@yard.example log -1 --format="%ae  %s"
day@yard.example  Start the yard book
```

`git -c key=value` puts a setting in the `command` scope, above every file, for that one command and nothing else. `--show-origin` reports it as coming from the command line rather than from a path.

A key given with no value is read as true, which is why `git -c pull.rebase` works. That is a shorthand for booleans only; a setting that wants a string needs an explicit one.

The last command is a reminder that configuration is not history. Overriding `user.email` changes who a *new* commit is attributed to, and changes nothing at all about a commit that already exists.

## Reading a value as something other than text

Everything in a configuration file is text. `--type` asks Git to read that text the way the setting itself would be read, which is the difference between knowing what the file says and knowing what Git will do.

```console runnable
$ git config get --type=bool pull.rebase
true

$ git config get --type=bool core.autocrlf
false

$ git config get --type=int gc.pruneExpire
fatal: bad numeric config value '3.weeks.ago' for 'gc.pruneexpire' in file .git/config: invalid unit

$ git config get --type=expiry-date gc.reflogExpire
1796083200

$ git config get --type=expiry-date gc.pruneExpire
1790673477

$ git config get --default 30 --type=int gc.auto
30
```

`--type=bool` normalises `yes`, `on`, `1` and an empty value to `true` or `false`, so a script never has to guess which spelling is in the file. `--type=int` understands the `k`, `m` and `g` suffixes — and fails loudly on a value that is not a number, which is the point: the same complaint would come out of whatever command next tried to use it.

`--type=expiry-date` turns both an absolute date and a relative one such as `3.weeks.ago` into seconds since the epoch. The absolute one gives the same number every time. The relative one is three weeks before the moment you ask, so it moves whenever you run it.

`--default` supplies a value for a setting nobody has set, so a script can read `gc.auto` without first asking whether it exists. Git's own built-in default for `gc.auto` is also 30, but `--default` does not know that: it returns what you typed.

## Asking narrower questions

```console runnable
$ git config get --regexp --show-names "^user\."
user.email day@yard.example

$ git config get --all --show-names --show-scope --regexp "^core\."
global	core.pager cat
local	core.repositoryformatversion 0
local	core.filemode true
local	core.bare false
local	core.logallrefupdates true
local	core.autocrlf false

$ git config get --all --show-names --value=true --regexp "."
core.filemode true
core.logallrefupdates true
pull.rebase true

$ git config list --name-only --local
core.repositoryformatversion
core.filemode
core.bare
core.logallrefupdates
core.autocrlf
user.name
user.email
pull.rebase
gc.pruneexpire
gc.reflogexpire

$ git config get --url https://example.com/x http.sslVerify

$ git config set --global "http.https://example.com.sslVerify" false

$ git config get --url https://example.com/x http.sslVerify
false

$ git config unset --global "http.https://example.com.sslVerify"
```

`--regexp` treats the name as a pattern instead of a key, `--show-names` puts the name back in front of each value, `--all` returns every match rather than the last, and `--value` keeps only the settings whose value matches. `list --name-only` answers "what is set here" without printing the values, which is the form to reach for when the values are long or private.

`--url` is the odd one. Several of Git's settings can be written per-URL — `http.<url>.sslVerify` is the usual example — and `--url` asks which value applies to a given address. The first attempt finds nothing because nothing is set; after one per-URL setting is written, the same question answers `false`. The match is on the longest prefix, so a value under `https://example.com` applies to every path beneath it.

## Pulling in another file

```console runnable
$ git config set --global --type=path include.path "~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf"

$ cat ~/.gitconfig
[user]
	email = keeper@yard.example
[core]
	pager = cat
[include]
	path = ~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf

$ git config get --show-origin --show-scope core.whitespace
global	file:/home/learner/lab/configuration-and-credentials/scopes/clients/acme/identity.conf	trailing-space,tab-in-indent

$ git config get --type=path commit.template
/home/learner/lab/configuration-and-credentials/scopes/clients/acme/message.txt

$ git config list --global
user.email=keeper@yard.example
core.pager=cat
include.path=~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf

$ git config list --global --includes
user.email=keeper@yard.example
core.pager=cat
include.path=~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf
user.email=day@acme.example
core.whitespace=trailing-space,tab-in-indent
commit.template=/home/learner/lab/configuration-and-credentials/scopes/clients/acme/message.txt

$ git config unset --global include.path
```

`include.path` makes Git read another file at that point, as if its contents had been pasted in. The included file lands in the scope of the file that pulled it in: these settings are reported as `global` even though they live in a directory under `lab`.

`git config list --global` does not expand it. Naming a file — and `--global` names one — turns include processing off, so what you see is the file itself. `--includes` turns it back on, and the included settings appear after the `include.path` line that brought them in, which is also where they take effect in the precedence order.

## Conditional includes

```console runnable
$ git config set --global --type=path "includeIf.gitdir:~/lab/configuration-and-credentials/scopes/clients/acme/.path" "~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf"

$ cat ~/.gitconfig
[user]
	email = keeper@yard.example
[core]
	pager = cat
[includeIf "gitdir:~/lab/configuration-and-credentials/scopes/clients/acme/"]
	path = ~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf

$ git config get --show-origin --show-scope user.email
local	file:.git/config	day@yard.example

$ git config get core.whitespace

$ cd ~/lab/configuration-and-credentials/scopes/clients/acme/site

$ git config get --show-origin --show-scope user.email
global	file:/home/learner/lab/configuration-and-credentials/scopes/clients/acme/identity.conf	day@acme.example

$ git config get --type=path commit.template
/home/learner/lab/configuration-and-credentials/scopes/clients/acme/message.txt

$ git config list --global --includes --show-origin
file:/home/learner/.gitconfig	user.email=keeper@yard.example
file:/home/learner/.gitconfig	core.pager=cat
file:/home/learner/.gitconfig	includeif.gitdir:~/lab/configuration-and-credentials/scopes/clients/acme/.path=~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf
file:/home/learner/lab/configuration-and-credentials/scopes/clients/acme/identity.conf	user.email=day@acme.example
file:/home/learner/lab/configuration-and-credentials/scopes/clients/acme/identity.conf	core.whitespace=trailing-space,tab-in-indent
file:/home/learner/lab/configuration-and-credentials/scopes/clients/acme/identity.conf	commit.template=/home/learner/lab/configuration-and-credentials/scopes/clients/acme/message.txt

$ cd ~/lab/configuration-and-credentials/scopes/work

$ git config get --show-origin --show-scope user.email
local	file:.git/config	day@yard.example
```

`includeIf` is `include` with a condition on the section name. `gitdir:` matches the location of the repository Git is working in: a pattern ending in `/` matches everything beneath it, `~` is expanded, and `gitdir/i:` is the same test without case sensitivity.

The two repositories show both halves of the result. In `work`, nothing changes: the condition does not match, and in any case the local file already answers for `user.email`. In `clients/acme/site`, the condition matches and the local file is silent, so the included address is the one Git reports — with the included file named as its origin, in the `global` scope.

That second detail is the one that catches people. A conditional include lives in a global file, so everything it brings in is global, and a repository with a local `user.email` keeps the local one no matter what the include says. If a per-client identity is not taking effect, the first thing to check is whether the repository is answering for itself.

`onbranch:` is the other common condition, matching the checked-out branch rather than the path, with the same glob rules.

## Matching on a remote

```console runnable
$ git config set --global --type=path "includeIf.hasconfig:remote.*.url:https://acme.example/**.path" "~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf"

$ git config get core.whitespace

$ git remote add origin https://acme.example/yard.git

$ git config get --show-origin --show-scope core.whitespace
global	file:/home/learner/lab/configuration-and-credentials/scopes/clients/acme/identity.conf	trailing-space,tab-in-indent

$ git remote set-url origin https://other.example/yard.git

$ git config get core.whitespace

$ git remote remove origin

$ git config unset --global "includeIf.hasconfig:remote.*.url:https://acme.example/**.path"
```

`hasconfig:remote.*.url:` asks a different kind of question: not where this repository sits, but where it points. The include takes effect when any remote's URL matches the pattern, which is the condition to use when work is organised by server rather than by directory.

The sequence shows it switching on and off. With no remote, nothing. With a remote at `acme.example`, the file is pulled in. Change that remote's URL to somewhere else, and it stops matching again — the condition is evaluated on every read, against the configuration as it stands at that moment.

One warning from the manual worth repeating: this condition makes Git read remotes while it is still working out its configuration, so it is deliberately limited. It only looks at `remote.*.url`, and it does not see URLs that are themselves set by an included file.

## A setting for one worktree

```console runnable
$ git worktree add -q ../wt-release -b release/autumn

$ git config get extensions.worktreeConfig

$ git config set --local extensions.worktreeConfig true

$ cd ~/lab/configuration-and-credentials/scopes/wt-release

$ git config set --worktree user.email autumn@yard.example

$ git config get --show-origin --show-scope user.email
worktree	file:/home/learner/lab/configuration-and-credentials/scopes/work/.git/worktrees/wt-release/config.worktree	autumn@yard.example

$ git config list --show-scope | grep user.email
global	user.email=keeper@yard.example
local	user.email=day@yard.example
worktree	user.email=autumn@yard.example

$ cd ~/lab/configuration-and-credentials/scopes/work

$ cat .git/worktrees/wt-release/config.worktree
[user]
	email = autumn@yard.example

$ git config get --show-scope user.email
local	day@yard.example
```

Worktrees of one repository share `.git/config`, so by default they share every local setting. `extensions.worktreeConfig` turns on a sixth file, `config.worktree`, kept beside each worktree's administrative files, and `git config set --worktree` writes it.

Inside the release worktree, `user.email` now has three answers and the worktree one wins. In the main worktree it has two, and the local one wins — `config.worktree` belongs to one worktree only, and nothing outside it reads the file.

The extension itself is a local setting, and it changes how the whole repository is read, so turn it on deliberately. [[advanced-git]] covers the worktrees themselves; this is only where their settings live.

## Writing, appending and removing

```console runnable
$ git config set --comment "the yard book keeps LF on disk" --local core.eol lf

$ sed -n "1,8p" .git/config
[core]
	repositoryformatversion = 0
	filemode = true
	bare = false
	logallrefupdates = true
	autocrlf = false
	eol = lf # the yard book keeps LF on disk
[user]

$ git config set --local --append safe.bareRepository explicit

$ git config set --local --append safe.bareRepository all

$ git config get --all --show-names safe.bareRepository
safe.barerepository explicit
safe.barerepository all

$ git config unset --all --local safe.bareRepository

$ git config get --all safe.bareRepository

$ git config unset --local core.eol
```

`git config set` replaces a value; `--append` adds another one beside it, which is what multi-valued settings such as `safe.bareRepository` and `remote.<name>.fetch` are for. Once a setting has two values, `unset` alone refuses to guess and `unset --all` removes them both.

`--comment` writes a note after the value. Git puts the `#` in for you, and it survives in the file where the next person will read it. A line of explanation beside an unusual setting costs nothing and saves the argument about whether it is still needed.

## Where things ended up

```console runnable
$ git config list --show-scope | grep -v "^local"
system	init.defaultbranch=main
global	user.email=keeper@yard.example
global	core.pager=cat
global	includeif.gitdir:~/lab/configuration-and-credentials/scopes/clients/acme/.path=~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf

$ sudo git config unset --system init.defaultBranch

$ git worktree remove ../wt-release

$ git config get --show-scope --all user.email
global	keeper@yard.example
local	day@yard.example

$ cat ~/.gitconfig
[user]
	email = keeper@yard.example
[core]
	pager = cat
[includeIf "gitdir:~/lab/configuration-and-credentials/scopes/clients/acme/"]
	path = ~/lab/configuration-and-credentials/scopes/clients/acme/identity.conf
```

The machine-wide setting is gone, the worktree is gone with its configuration file, and what remains outside the repository is one global identity and one conditional include. The local file has been written to and read from throughout, and the repository's own identity is exactly what the fixture set.

Two habits are worth taking from this. When a setting does not behave, ask `git config get --show-origin --show-scope` before changing anything — the answer is usually a file you had forgotten writes that key. And when an override is for one command, make it one command: `git -c` leaves nothing behind to forget. [[getting-started]] set an identity once and moved on; this is how that identity is found again.

```quiz
id: config-precedence-order
question: "The same key is set in `/etc/gitconfig`, `~/.gitconfig` and `.git/config`, and nothing is given on the command line. Which value does `git config get` print?"
options:
  - text: "The one in `.git/config`, because local is read after system and global"
    correct: true
  - "The one in /etc/gitconfig, because the system scope is the most authoritative"
  - "The one in ~/.gitconfig, because a user's own setting wins over both"
  - "It is an error; the key must be set in only one scope"
explain: "Git reads system, then global, then local, then worktree, then the command line, and each one may overwrite the last."
```

```quiz
id: config-command-scope
question: "What does `git -c core.pager config get --show-scope core.pager` print?"
options:
  - text: "`command` and `true`, because a key given with no value is read as true"
    correct: true
  - "`command` and an empty value"
  - "An error: -c requires key=value"
  - "`global` and whatever ~/.gitconfig says"
explain: "The valueless form is shorthand for a boolean true, and -c settings are reported in the command scope."
```

```quiz
id: config-includeif-scope
question: "A conditional include in `~/.gitconfig` sets `user.email`, its condition matches, and the repository's own `.git/config` also sets `user.email`. Which address does a new commit use?"
options:
  - text: "The one in .git/config, because an include lands in the scope of the file that pulled it in"
    correct: true
  - "The one from the include, because a matching condition is more specific"
  - "Neither; Git refuses to commit until the conflict is resolved"
  - "The one from the include, but only for commits on the matching branch"
explain: "Everything an includeIf brings into the global file is global, and local beats global."
```

```quiz
id: config-global-includes
question: "`git config list --global` shows the `include.path` line but not the settings in the included file. Why?"
options:
  - text: "Naming a file turns include processing off; `--includes` turns it back on"
    correct: true
  - "The included file could not be read"
  - "Included settings are only shown with --show-origin"
  - "The include only applies to repositories, not to listing"
explain: "Include processing defaults to on when Git is reading all the scopes and to off when a single file is named."
```

```quiz
id: config-worktree-scope
question: "`git config set --worktree user.email a@b.example` in a secondary worktree, with no other preparation, does what?"
options:
  - text: "Fails, until extensions.worktreeConfig is set to true in the repository"
    correct: true
  - "Writes the value into .git/config, affecting every worktree"
  - "Writes config.worktree, which every worktree then reads"
  - "Writes the value into the global file"
explain: "The per-worktree file is an extension; without it there is no worktree scope to write to."
```

```task
id: config-set-a-global-identity
title: Give the account an identity of its own
goal: |
  The lab's `work` repository has its own `user.email`, and the account has none at all. Give the account a global `user.email` of `keeper@yard.example` and a global `core.pager` of `cat`, without touching the repository's own configuration file.

  Then, from inside `work`, write two files beside it:

  `../known.txt` — every value of `user.email` Git can see from there, one per line, in the order Git reads them.

  `../winner.txt` — the single value a new commit made there would use.
hints:
  - '`git config set --global` writes `~/.gitconfig`, creating it if it is not there.'
  - 'One flag turns `git config get` from the winning value into every value.'
  - 'Order matters: Git prints them in the order it read them, so you do not have to sort anything.'
setup: |
  SCOPES_DIR=/home/learner/lab/configuration-and-credentials/set-identity
  @include shared/scopes-start.sh
checks:
  - name: The account has a global identity, and the repository was left alone
    run: "git config get --global user.email && git config get --global core.pager && git -C /home/learner/lab/configuration-and-credentials/set-identity/work config get --local user.email"
    expect: |
      keeper@yard.example
      cat
      day@yard.example
  - name: Both values, in reading order
    run: "cat /home/learner/lab/configuration-and-credentials/set-identity/known.txt"
    expect: |
      keeper@yard.example
      day@yard.example
  - name: And the one that wins
    run: "cat /home/learner/lab/configuration-and-credentials/set-identity/winner.txt"
    expect: |
      day@yard.example
solution: |
  cd ~/lab/configuration-and-credentials/set-identity/work
  git config set --global user.email keeper@yard.example
  git config set --global core.pager cat
  git config get --all user.email > ../known.txt
  git config get user.email > ../winner.txt
  cat ../known.txt ../winner.txt
```

```task
id: config-conditional-identity
title: Give one client its own identity
goal: |
  The lab holds a second repository, `clients/acme/site`, which has no identity of its own, and a file `clients/acme/identity.conf` holding the one it should use.

  Arrange for Git to read that file whenever it is working anywhere under `clients/acme`, by adding a conditional include to the account's global configuration. Do not edit `identity.conf`, do not edit either repository's own configuration file, and leave `work` reporting the address it reports now.

  So that there is a global identity for the condition to override, set `user.email` to `keeper@yard.example` globally as well.
hints:
  - 'The section name is `includeIf "gitdir:<path>"` and the key inside it is `path`.'
  - 'A `gitdir:` pattern that ends in a slash matches everything beneath that directory.'
  - '`--type=path` lets the value start with `~`, and keeps it readable in the file.'
setup: |
  SCOPES_DIR=/home/learner/lab/configuration-and-credentials/conditional
  @include shared/scopes-start.sh
checks:
  - name: The client repository took the client address
    run: "git -C /home/learner/lab/configuration-and-credentials/conditional/clients/acme/site config get user.email"
    expect: |
      day@acme.example
  - name: And the template that came with it
    run: "git -C /home/learner/lab/configuration-and-credentials/conditional/clients/acme/site config get --type=path commit.template"
    expect: |
      /home/learner/lab/configuration-and-credentials/conditional/clients/acme/message.txt
  - name: Its own file is still empty of identity
    run: "git -C /home/learner/lab/configuration-and-credentials/conditional/clients/acme/site config get user.email && git -C /home/learner/lab/configuration-and-credentials/conditional/clients/acme/site config list --local --name-only | grep -c user.email"
    expect: |
      day@acme.example
      0
  - name: The yard repository is unchanged
    run: "git -C /home/learner/lab/configuration-and-credentials/conditional/clients/acme/site config get user.email && git -C /home/learner/lab/configuration-and-credentials/conditional/work config get user.email && git -C /home/learner/lab/configuration-and-credentials/conditional/work config get --default none core.whitespace"
    expect: |
      day@acme.example
      day@yard.example
      none
solution: |
  cd ~/lab/configuration-and-credentials/conditional
  git config set --global user.email keeper@yard.example
  git config set --global --type=path "includeIf.gitdir:~/lab/configuration-and-credentials/conditional/clients/acme/.path" "~/lab/configuration-and-credentials/conditional/clients/acme/identity.conf"
  cat ~/.gitconfig
  git -C clients/acme/site config get --show-origin --show-scope user.email
```

```task
id: config-worktree-only-setting
title: A setting for one worktree only
goal: |
  In the lab's `work`, add a second worktree at `../wt-release` on a new branch called `release/autumn`. Give that worktree — and only that worktree — the address `autumn@yard.example`, turning on whatever the repository needs first.

  The main worktree must still report `day@yard.example`, and the address must be written in the worktree's own configuration file rather than in `.git/config`.
hints:
  - 'Per-worktree configuration is an extension, and it is a local setting.'
  - '`git config set --worktree` writes the file; it only works from inside the worktree it is for.'
  - 'The file is under `.git/worktrees/<name>/`, and `git config get --worktree` reads it back.'
setup: |
  SCOPES_DIR=/home/learner/lab/configuration-and-credentials/per-worktree
  @include shared/scopes-start.sh
checks:
  - name: The extension is on, in the local scope
    run: "git -C /home/learner/lab/configuration-and-credentials/per-worktree/work config get --local --type=bool extensions.worktreeConfig"
    expect: |
      true
  - name: The worktree is on its own branch
    run: "git -C /home/learner/lab/configuration-and-credentials/per-worktree/wt-release branch --show-current"
    expect: |
      release/autumn
  - name: The address lives in the worktree file
    run: "git -C /home/learner/lab/configuration-and-credentials/per-worktree/wt-release config get --worktree user.email"
    expect: |
      autumn@yard.example
  - name: Each worktree reports its own
    run: "git -C /home/learner/lab/configuration-and-credentials/per-worktree/wt-release config get user.email && git -C /home/learner/lab/configuration-and-credentials/per-worktree/work config get user.email"
    expect: |
      autumn@yard.example
      day@yard.example
solution: |
  cd ~/lab/configuration-and-credentials/per-worktree/work
  git worktree add ../wt-release -b release/autumn
  git config set --local extensions.worktreeConfig true
  cd ../wt-release
  git config set --worktree user.email autumn@yard.example
  git config get --show-origin --show-scope user.email
```

```task
id: config-read-it-back
title: Read the settings back as values
goal: |
  From inside the lab's `work`, and without changing any configuration, write `../facts.txt` with four lines, each the output of one `git config get`:

  1. `pull.rebase`, read as a boolean.
  2. `gc.reflogExpire`, read as an expiry date.
  3. `gc.auto`, read as an integer, with `30` supplied for the case where nothing has set it.
  4. `commit.template`, read as a path, with `none` supplied for the case where nothing has set it.

  Then write `../multivalued.txt`: the names and values of every setting Git can see from there whose value is `true`, names included, one per line.
hints:
  - '`--type` takes bool, int, path and expiry-date among others.'
  - '`--default` is the value to use when the key is missing, and it combines with `--type`.'
  - 'For the last file: `--regexp` with a pattern that matches anything, `--value` to filter, `--all` to get them all and `--show-names` to put the names back.'
setup: |
  SCOPES_DIR=/home/learner/lab/configuration-and-credentials/read-back
  @include shared/scopes-start.sh
checks:
  - name: The four values
    run: "cat /home/learner/lab/configuration-and-credentials/read-back/facts.txt"
    expect: |
      true
      1796083200
      30
      none
  - name: Everything that is true, by name
    run: "cat /home/learner/lab/configuration-and-credentials/read-back/multivalued.txt"
    expect: |
      core.filemode true
      core.logallrefupdates true
      pull.rebase true
  - name: Nothing was written to the repository
    run: "head -1 /home/learner/lab/configuration-and-credentials/read-back/facts.txt && git -C /home/learner/lab/configuration-and-credentials/read-back/work config list --local --name-only | wc -l"
    expect: |
      true
      10
solution: |
  cd ~/lab/configuration-and-credentials/read-back/work
  git config get --type=bool pull.rebase > ../facts.txt
  git config get --type=expiry-date gc.reflogExpire >> ../facts.txt
  git config get --default 30 --type=int gc.auto >> ../facts.txt
  git config get --default none --type=path commit.template >> ../facts.txt
  git config get --all --show-names --value=true --regexp "." > ../multivalued.txt
  cat ../facts.txt ../multivalued.txt
```
