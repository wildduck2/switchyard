---
id: setting-up-git
title: Setting up Git
summary: "Set the name and email that go into commits, choose an editor and an initial branch, then trace each setting to the file that supplied it. Give one repository a different email, override it for a single command, and remove the override without changing the user's default."
minutes: 30
objectives:
  - Set a commit identity, editor and initial branch with git config set
  - Distinguish system, global and local settings by who and what they affect
  - Read the scope, source and value in git config list --show-origin --show-scope
  - Inspect the identity and editor Git will actually use with git var
  - Override a setting for one repository or one command, and remove a local override
sources:
  - title: "Pro Git, 1.6 First-Time Git Setup"
    url: https://git-scm.com/book/en/v2/Getting-Started-First-Time-Git-Setup
  - title: "git-config"
    url: https://git-scm.com/docs/git-config
  - title: "git-var"
    url: https://git-scm.com/docs/git-var
  - title: "git-init"
    url: https://git-scm.com/docs/git-init
resources:
  - title: "Pro Git, Git Configuration"
    url: https://git-scm.com/book/en/v2/Customizing-Git-Git-Configuration
    kind: book
    note: "The longer tour of settings: commit templates, whitespace, colors and the tools Git invokes. Read after the four settings here are familiar."
  - title: "Git FAQ: configuration"
    url: https://git-scm.com/docs/gitfaq#_configuration
    kind: reference
    note: "Git's own answers about names, email addresses and editors, including why an identity is different from a login."
  - title: "Vim user manual: The first steps in Vim"
    url: https://vimhelp.org/usr_02.txt.html
    kind: docs
    note: "Enough Vim to write a commit message, save it and leave; useful when Git opens a terminal editor for the first time."
---

## Four settings before the first commit

A fresh Git can read a repository without knowing anything about you. Writing a commit is different: the commit records a name and an email address. The first lesson met the refusal when neither was set; this lesson makes the settings deliberate, and shows how to find the answer when Git uses the wrong one.

Every lesson starts with Git installed and its user configuration cleared. The settings you made in *What version control is* do not carry over. Start in this lesson's directory and ask what is configured:

```console runnable
$ mkdir -p ~/lab/getting-started/setting-up-git

$ cd ~/lab/getting-started/setting-up-git

$ git config list --show-origin --show-scope
system	file:/etc/gitconfig	filter.lfs.clean=git-lfs clean -- %f
system	file:/etc/gitconfig	filter.lfs.smudge=git-lfs smudge -- %f
system	file:/etc/gitconfig	filter.lfs.process=git-lfs filter-process
system	file:/etc/gitconfig	filter.lfs.required=true
```

`mkdir -p` makes the directory and any missing parents; `cd` makes it the shell's current directory. Neither has anything to print on success. The last command prints four rows, even though you have configured nothing. They came with Git LFS, which the sandbox has installed.

Every row starts with **`system`**, meaning installation-wide configuration, then **`file:/etc/gitconfig`**, the file that supplied it. The last part is a key and its value:

- **`filter.lfs.clean=git-lfs clean -- %f`** selects the command that converts an LFS-managed file to its repository representation when adding it. `%f` stands for the path; `--` separates options from that path.
- **`filter.lfs.smudge=git-lfs smudge -- %f`** selects the reverse conversion when materializing a working file.
- **`filter.lfs.process=git-lfs filter-process`** selects the long-running filter interface, which can handle both directions without starting a new process for every file.
- **`filter.lfs.required=true`** makes a failed required LFS conversion an error instead of silently accepting unconverted content.

These entries make the filter available; a file must still be assigned to it through attributes. No file in this lesson uses LFS, and listing the settings runs no filter and contacts no server. [[monorepo-operations]] uses LFS, and [[attributes-and-portability]] explains filters. Here the four lines establish a simpler point: **unconfigured for this user does not mean unconfigured at every scope**.

`git config` has verbs, just as `git` does. `set` writes a value, `get` reads one, `list` reads all the entries, and `unset` removes one. Older examples, including Pro Git, use spellings such as `git config --global user.name NAME` and `git config --list`; those still work. This course uses the explicit verbs supported by the sandbox's Git.

## The identity is part of the commit

Set the two pieces together:

```console runnable
$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ git var GIT_AUTHOR_IDENT
John Doe <john@example.com> 1792438457 +0000
```

Both `set` commands are silent. `user.name` is a display name, and the quotes keep the two words in `John Doe` together as one value. `user.email` is the address recorded beside it. On your own machine, choose the identity you want attached to your work; the example identity makes the exercises easy to compare.

`--global` means **this user, on this machine, across repositories**. It does not mean everyone on the machine, and it does not synchronize to another computer. The settings survive closing the terminal and upgrading Git. They disappear between lessons here because the sandbox deliberately resets them.

The third command asks a different question. `git var GIT_AUTHOR_IDENT` prints the identity Git would use for an author now, after resolving its settings and environment. Read its one line as four fields:

- **`John Doe`** is the name, including the space.
- **`<john@example.com>`** is the email, enclosed in angle brackets.
- **The integer after the address** is the current time in seconds since 1970, ready to go into a commit.
- **The final signed four digits** are the time zone offset from UTC; `+0000` means UTC.

This is a preview of metadata, not a commit. Its time can change on the next invocation. *Git history and design* read the same fields back from an actual commit object.

The address is not a password, and this command has not logged into anything. Git can write that identity into a local commit without contacting an email provider or a hosting service. Authentication to a remote belongs to [[configuration-and-credentials]]; these settings label authorship. Changing them later affects future commits, not the names already recorded in old ones, as [Pro Git's setup section](https://git-scm.com/book/en/v2/Getting-Started-First-Time-Git-Setup) explains.

```quiz
id: setup-identity-is-metadata
question: What does setting user.email accomplish?
options:
  - It signs into the hosting service for future pushes
  - It changes the address on every existing commit
  - text: It supplies the email Git can record in new commits
    correct: true
  - It verifies that you own the address
explain: A commit stores its author and committer as metadata. A configured email neither authenticates a connection nor rewrites an existing commit.
```

## The editor and the first branch

The next two settings remove two surprises: which editor opens, and what a newly initialized branch is called.

```console runnable
$ git config set --global core.editor vim

$ git config set --global init.defaultBranch main

$ git var GIT_EDITOR
vim

$ git config list --show-origin --show-scope
system	file:/etc/gitconfig	filter.lfs.clean=git-lfs clean -- %f
system	file:/etc/gitconfig	filter.lfs.smudge=git-lfs smudge -- %f
system	file:/etc/gitconfig	filter.lfs.process=git-lfs filter-process
system	file:/etc/gitconfig	filter.lfs.required=true
global	file:/home/learner/.gitconfig	user.name=John Doe
global	file:/home/learner/.gitconfig	user.email=john@example.com
global	file:/home/learner/.gitconfig	core.editor=vim
global	file:/home/learner/.gitconfig	init.defaultbranch=main
```

`core.editor` is the command Git runs when it needs text, for example a commit message without `-m`. `vim` is installed in this sandbox. `git var GIT_EDITOR` prints the effective editor command, `vim`, without opening it. In Vim, press **i** to insert text, write the message, press **Esc**, then type **:wq** and press **Enter** to save and quit. The examples here use `git commit -m` when they need a commit, so their message is already supplied.

An editor that opens a separate window must keep its command running until editing is finished. That is why settings for some graphical editors include a wait option. The particular command depends on the editor; [[environments-and-editors]] covers that setup. Choose a command installed on the machine where Git runs, not merely an editor visible in a different computer's desktop.

`init.defaultBranch` chooses the initial branch name for future `git init` calls that do not pass `-b`. It does not rename an existing branch, and it does not change the branch a clone checks out.

The listing still has the four system rows, followed by four new global rows. Every new row has three parts, separated by whitespace:

- **`global`** is the scope: the setting belongs to this user.
- **`file:/home/learner/.gitconfig`** is the origin: a file supplied it, at this path in the sandbox.
- **`user.name=John Doe`**, **`user.email=john@example.com`**, **`core.editor=vim`** or **`init.defaultbranch=main`** is the key and its value. The listing normalizes the variable name's case; `init.defaultBranch` and `init.defaultbranch` name the same setting.

Scope answers *how broadly does this apply?* Origin answers *where would I look to change it?* Seeing both is more useful than seeing a value alone.

Read the file itself:

```console runnable
$ cat ~/.gitconfig
[user]
	name = John Doe
	email = john@example.com
[core]
	editor = vim
[init]
	defaultBranch = main
```

The file groups keys into sections. `[user]` contains `name` and `email`; `[core]` contains `editor`; `[init]` contains `defaultBranch`. The dot in `user.email` joins a section name to a key when you address it on the command line. Indentation makes the file readable; it is not part of the value. `git config set` wrote this format for you, so you did not have to edit the file by hand.

## A repository adds another scope

Make a repository without passing a branch name:

```console runnable
$ mkdir bakery

$ cd bakery

$ git init
Initialized empty Git repository in /home/learner/lab/getting-started/setting-up-git/bakery/.git/

$ git symbolic-ref --short HEAD
main

$ git config list --show-origin --show-scope
system	file:/etc/gitconfig	filter.lfs.clean=git-lfs clean -- %f
system	file:/etc/gitconfig	filter.lfs.smudge=git-lfs smudge -- %f
system	file:/etc/gitconfig	filter.lfs.process=git-lfs filter-process
system	file:/etc/gitconfig	filter.lfs.required=true
global	file:/home/learner/.gitconfig	user.name=John Doe
global	file:/home/learner/.gitconfig	user.email=john@example.com
global	file:/home/learner/.gitconfig	core.editor=vim
global	file:/home/learner/.gitconfig	init.defaultbranch=main
local	file:.git/config	core.repositoryformatversion=0
local	file:.git/config	core.filemode=true
local	file:.git/config	core.bare=false
local	file:.git/config	core.logallrefupdates=true
```

`git init` reports the new `.git` directory inside `bakery`. The word **empty** says there are no commits, not that no settings exist. `git symbolic-ref --short HEAD` prints `main`: HEAD names the branch you are on even before that branch has its first commit. `--short` removes the longer `refs/heads/` prefix.

The configuration listing still begins with the four system rows and four global rows. It also includes local rows from **`file:.git/config`**, the repository's configuration file:

- **`core.repositoryformatversion=0`** selects the basic repository format. It is not the installed Git version.
- **`core.filemode=true`** says Git pays attention to the executable bit on this filesystem.
- **`core.bare=false`** says this repository has an associated working tree, the ordinary files you edit.
- **`core.logallrefupdates=true`** enables reflog recording for the usual refs in this non-bare repository, so movements of branches can be recovered later.

Those are entries `git init` created, not preferences you supplied. [[attributes-and-portability]], [[git-internals]] and [[undo-and-recovery]] use them in detail. For now, the important observation is that the listing combines more than one file.

The three everyday configuration locations are:

| Scope | Usual location on this sandbox | Applies to |
| --- | --- | --- |
| system | `/etc/gitconfig` | All users and repositories on this installation |
| global | `~/.gitconfig`, also `~/.config/git/config` | This user across repositories |
| local | `.git/config` | This repository |

Git reads them in that order. For the single-valued settings in this lesson, a later value wins. The system file need not exist on every installation; here it supplies the LFS settings. Global configuration can come from either of the two user files; `--show-origin` tells you which. Local configuration is also the default destination when you run `git config set` without a scope inside a repository. Using `--local` makes that choice visible.

There are additional scopes, including per-worktree configuration and command overrides. [[configuration-and-credentials]] covers their full order and the settings that intentionally accept more than one value. The three files above explain the common case.

## Which email wins?

Suppose this project needs a different address. Set that address in the repository, then inspect all the candidates and the effective result:

```console runnable
$ git config set --local user.email bakery@example.com

$ git config get --all --show-origin --show-scope user.email
global	file:/home/learner/.gitconfig	john@example.com
local	file:.git/config	bakery@example.com

$ git config get user.email
bakery@example.com

$ git var GIT_AUTHOR_IDENT
John Doe <bakery@example.com> 1792438457 +0000
```

`get --all` prints both email entries instead of selecting just one. The `global` row names `~/.gitconfig` and `john@example.com`; the `local` row names `.git/config` and `bakery@example.com`. Neither entry was erased.

Without `--all`, `git config get user.email` prints just **`bakery@example.com`**, the value that wins here. `git var GIT_AUTHOR_IDENT` confirms the result in an author's identity: the name is still `John Doe`, while the email has become `bakery@example.com`. Configuration is resolved key by key. Setting a local email did not require copying the name or the editor into the local file.

This gives you a useful diagnostic sequence when a commit has the wrong identity: inspect the entries with their origins, read the effective key, then ask `git var` for the identity. If the configuration looks right but the identity is different, environment variables can also supply author information; that extra layer is covered in [[configuration-and-credentials]].

```quiz
id: setup-local-wins
question: The global email is john@example.com and this repository's local email is bakery@example.com. What happens when you change only the global email?
options:
  - This repository immediately uses the new global email
  - Both files are rewritten
  - text: This repository still uses bakery@example.com until its local override changes or is removed
    correct: true
  - Git refuses because the values disagree
explain: The two entries are allowed to coexist. For user.email the local value wins in this repository; changing the lower-priority global value does not remove it.
```

## An override that lasts one command

A one-off command does not need a permanent edit:

```console runnable
$ git -c user.email=review@example.com config get --show-origin --show-scope user.email
command	command line:	review@example.com

$ git -c user.email=review@example.com var GIT_AUTHOR_IDENT
John Doe <review@example.com> 1792438457 +0000

$ git config get user.email
bakery@example.com
```

`-c user.email=review@example.com` appears **before** the subcommand, because it is an option to `git` itself. The first result has scope **`command`**, origin **`command line:`**, and value **`review@example.com`**. There is no configuration file to find for that row.

The second command supplies the same override to `git var`, which prints an author with `review@example.com`. The third command has no `-c` and prints **`bakery@example.com`** again. A command override lasts for that Git invocation; it is not a new setting for the shell or the next command.

Remove the persistent local override too:

```console runnable
$ git config unset --local user.email

$ git config get --show-origin --show-scope user.email
global	file:/home/learner/.gitconfig	john@example.com

$ git var GIT_AUTHOR_IDENT
John Doe <john@example.com> 1792438457 +0000
```

`git config unset --local user.email` is silent on success. The next query now reports a **global** value from `~/.gitconfig`, and the identity uses `john@example.com`. Unsetting did not set an empty address. It removed an entry, allowing the next applicable source to supply the value. It also did not remove the global entry, because the command named `--local` explicitly.

This is why changing the global setting repeatedly is the wrong repair for a local override: you are editing a file Git is already reading, but its value keeps losing.

## A default is not a rename

The initial branch setting follows the same principle: an explicit command choice can beat a default.

```console runnable
$ git init -b preview ../preview
Initialized empty Git repository in /home/learner/lab/getting-started/setting-up-git/preview/.git/

$ git -C ../preview symbolic-ref --short HEAD
preview

$ git symbolic-ref --short HEAD
main

$ git config get --global init.defaultBranch
main
```

`git init -b preview ../preview` creates a second repository beside `bakery` and explicitly chooses `preview`. The initialization message names that second repository's `.git` directory. `git -C ../preview` runs its command there without changing the shell's current directory; *The command line and paths* works through that option.

The three short answers are deliberately different questions. **`preview`** is the new repository's branch. **`main`** is the branch in `bakery`, where the shell still is. The final **`main`** is the configured global default. Creating `preview` changed neither of the other two. Renaming an existing branch is a separate action in [[branches-and-merging]].

```quiz
id: setup-default-is-future
question: What changes when you set init.defaultBranch to main?
options:
  - Every branch in every repository is renamed main
  - A clone always checks out main
  - text: Future git init calls use main unless they choose another name explicitly
    correct: true
  - HEAD moves to a different commit
explain: The setting supplies an initial branch name when a repository is created. It does not rewrite existing repository state or override git init -b.
```

```mistakes
- **Treating user.email as a login.** It supplies commit metadata. It does not establish a connection, verify ownership of the address or provide a credential.
- **Reading global as machine-wide.** Global belongs to one user. System configuration is the installation-wide scope.
- **Changing a global value while a local one keeps winning.** Read the origins before editing another file; remove an unwanted local entry with `git config unset --local`.
- **Assuming a configuration listing shows only effective values.** The same key can appear more than once. For these single-valued keys, `git config get KEY` selects the winning value.
- **Expecting init.defaultBranch to rename a branch.** It is a default for future initialization. The repository you already have keeps its branch name.
- **Choosing an editor without checking that it can run here.** Git needs a command on this machine, and it needs that command to wait until editing is finished. `git var GIT_EDITOR` shows the selected command.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: setup-user-defaults
title: Set four user defaults
goal: |
  Set the global name to `John Doe`, email to `john@example.com`, editor to `vim`, and initial branch to `main`. These are user defaults, not settings in one repository.

  Use `git config list --show-origin --show-scope` to inspect where they were written.
hints:
  - 'Use `git config set --global KEY VALUE` for each setting.'
  - 'The keys are `user.name`, `user.email`, `core.editor` and `init.defaultBranch`; quote the name because it contains a space.'
checks:
  - name: The global name is set
    run: git config get --global user.name
    expect: John Doe
  - name: The global email is set
    run: git config get --global user.email
    expect: john@example.com
  - name: The global editor is set
    run: git config get --global core.editor
    expect: vim
  - name: The global initial branch is set
    run: git config get --global init.defaultBranch
    expect: main
solution: |
  git config set --global user.name 'John Doe'
  git config set --global user.email john@example.com
  git config set --global core.editor vim
  git config set --global init.defaultBranch main
  git config list --show-origin --show-scope
```

```task
id: setup-project-identity
title: Give one project its own identity
goal: |
  The button below creates an empty repository in `~/lab/getting-started/setting-up-git/work` with an old local email.

  Set its local name to `Hillside Bakery` and local email to `bakery@example.com`. Verify the effective author identity without making a commit. Keep these settings local to this project.
setup: |
  @include shared/config-practice.sh
hints:
  - 'Change into the repository before using `git config set --local`.'
  - 'Setting the same single-valued key replaces the old local value.'
  - '`git var GIT_AUTHOR_IDENT` previews the resolved name, email and current time.'
checks:
  - name: The repository has the requested local name and email
    run: cd /home/learner/lab/getting-started/setting-up-git/work && git config get --local user.name && git config get --local user.email
    expect: |
      Hillside Bakery
      bakery@example.com
  - name: Git resolves that identity for a new author
    run: git -C /home/learner/lab/getting-started/setting-up-git/work var GIT_AUTHOR_IDENT
    match: '^Hillside Bakery <bakery@example\.com> [0-9]+ [+-][0-9]{4}$'
solution: |
  cd /home/learner/lab/getting-started/setting-up-git/work
  git config set --local user.name 'Hillside Bakery'
  git config set --local user.email bakery@example.com
  git var GIT_AUTHOR_IDENT
```

```task
id: setup-repair-an-override
title: Remove the setting that keeps winning
goal: |
  The button below creates `~/lab/getting-started/setting-up-git/repair` with a local email of `old@example.com`.

  Set your global email to `john@example.com`, then remove this repository's local email so it inherits the global one. In that repository, save the output of `git config get --show-origin --show-scope user.email` to `email-source.txt`.
setup: |
  CONFIG_REPO=/home/learner/lab/getting-started/setting-up-git/repair
  @include shared/config-practice.sh
hints:
  - 'Use `get --all --show-origin --show-scope` to see both entries before deciding which file to change.'
  - '`git config unset --local user.email` removes the override; setting an empty value does not.'
checks:
  - name: The local override is gone and the effective email is the global one
    run: cd /home/learner/lab/getting-started/setting-up-git/repair && test -z "$(git config get --local user.email)" && test "$(git config get user.email)" = john@example.com && test "$(git config get --global user.email)" = john@example.com && echo inherited
    expect: inherited
  - name: The report preserves the scope, origin and effective value Git reports
    run: cd /home/learner/lab/getting-started/setting-up-git/repair && test -s email-source.txt && test "$(cat email-source.txt)" = "$(git config get --show-origin --show-scope user.email)" && echo same
    expect: same
solution: |
  cd /home/learner/lab/getting-started/setting-up-git/repair
  git config set --global user.email john@example.com
  git config get --all --show-origin --show-scope user.email
  git config unset --local user.email
  git config get --show-origin --show-scope user.email > email-source.txt
  cat email-source.txt
```
