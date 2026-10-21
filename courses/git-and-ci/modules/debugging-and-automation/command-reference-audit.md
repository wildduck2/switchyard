---
id: command-reference-audit
title: "Finding the right command"
summary: "Git ships about two hundred commands, a thousand configuration variables, thirteen guides and two lists of documented interfaces, and `git help` can print all of them. This lesson reads the catalogue: the porcelain and plumbing sections of `git help -a`, the guide and interface lists, `git help -c` for configuration names, external commands on `$PATH` and the aliases the listing does not show, `git column` for turning any of it into columns, and a short troubleshooting brief answered entirely from the help system."
minutes: 100
objectives:
  - "Read `git help -a` as a classification, and place a command in its section"
  - "Explain what the porcelain and plumbing split promises about interface stability"
  - "Find a concept guide with `git help -g` and an interface document with `git help --user-interfaces`"
  - "Search the configuration namespace with `git help -c` without opening the manual"
  - "Explain how an external `git-*` command on `$PATH` becomes a subcommand, and write one"
  - "Say which aliases `git help -a` lists and which it silently omits"
  - "Format a list into columns with `git column`, and name the configuration that controls it"
sources:
  - title: "git-help(1)"
    url: https://git-scm.com/docs/git-help
  - title: "git(1)"
    url: https://git-scm.com/docs/git
  - title: "git-column(1)"
    url: https://git-scm.com/docs/git-column
resources:
  - title: "giteveryday(7)"
    url: https://git-scm.com/docs/giteveryday
    kind: reference
    note: "The guide `git help -g` points at when you want the short list rather than the long one."
  - title: "git-config(1)"
    url: https://git-scm.com/docs/git-config
    kind: reference
    note: "What `git help -c` is a summary of; the full text for any name it prints."
---

## The catalogue

```console runnable
$ ls
bin
yard

$ cd yard; git --version
git version 2.53.0

$ git log --oneline
b41890b the first load

$ git help | sed -n "8,16p"
These are common Git commands used in various situations:

start a working area (see also: git help tutorial)
   clone      Clone a repository into a new directory
   init       Create an empty Git repository or reinitialize an existing one

work on the current change (see also: git help everyday)
   add        Add file contents to the index
   mv         Move or rename a file, a directory, or a symlink
```

A one-commit repository and a `bin` directory, which the external-commands section uses later.

`git help` with no arguments prints the usage line and then about twenty commands grouped by what you are trying to do — start a working area, work on the current change, examine the history. It is the right list for a person learning Git and the wrong one for everything in this lesson, because it is deliberately short. Each group also names the guide that goes with it, which is the first hint that there is more documentation than manual pages.

## Everything, in sections

```console runnable
$ git help -a | wc -l
195

$ git help -a | grep -n "^[A-Z]"
1:See 'git help <command>' to read about a specific subcommand
3:Main Porcelain Commands
50:Ancillary Commands / Manipulators
64:Ancillary Commands / Interrogators
83:Interacting with Others
95:Low-level Commands / Manipulators
117:Low-level Commands / Interrogators
143:Low-level Commands / Syncing Repositories
150:Low-level Commands / Internal Helpers
170:User-facing repository, command and file interfaces
180:Developer-facing file formats, protocols and other interfaces
193:External commands

$ git help -a | sed -n "3,8p"
Main Porcelain Commands
   add                     Add file contents to the index
   am                      Apply a series of patches from a mailbox
   archive                 Create an archive of files from a named tree
   backfill                Download missing objects in a partial clone
   bisect                  Use binary search to find the commit that introduced a bug

$ git help -a | sed -n "95,100p"
Low-level Commands / Manipulators
   apply                   Apply a patch to files and/or to the index
   checkout-index          Copy files from the index to the working tree
   commit-graph            Write and verify Git commit-graph files
   commit-tree             Create a new commit object
   hash-object             Compute object ID and optionally create an object from a file
```

`git help -a` is the full list, and the thing to notice is not its length but its structure. Eleven headings, and they are a taxonomy rather than a formatting choice.

Main Porcelain Commands are what you type: `add`, `commit`, `status`, `log`. Ancillary Commands are split into manipulators and interrogators — the ones that change something and the ones that only look. Interacting with Others holds the commands for other systems, the import and export tools. Then four low-level sections, also split by what they do: manipulators, interrogators, syncing repositories, and internal helpers. Then two documentation lists, and then external commands.

That is the answer to "is this command one I should be scripting against", and it is one grep away. The porcelain sections hold commands whose output is for people; the low-level sections hold commands whose output is for programs.

## Porcelain and plumbing

```console runnable
$ git help -a | grep -n -E "^   (status|describe|rev-list|cat-file|update-index|send-pack) "
17:   describe                Give an object a human readable name based on an available ref
44:   status                  Show the working tree status
113:   update-index            Register file contents in the working tree to the index
118:   cat-file                Provide contents or details of repository objects
135:   rev-list                Lists commit objects in reverse chronological order
147:   send-pack               Push objects over Git protocol to another repository

$ git help -a | sed -n "117,121p"
Low-level Commands / Interrogators
   cat-file                Provide contents or details of repository objects
   cherry                  Find commits yet to be applied to upstream
   diff-files              Compares files in the working tree and the index
   diff-index              Compare a tree to the working tree or index

$ git help -a | sed -n "143,149p"
Low-level Commands / Syncing Repositories
   daemon                  A really simple server for Git repositories
   fetch-pack              Receive missing objects from another repository
   http-backend            Server side implementation of Git over HTTP
   send-pack               Push objects over Git protocol to another repository
   update-server-info      Update auxiliary info file to help dumb servers
```

Six familiar commands, and the line numbers place each one. `describe` at 17 and `status` at 44 are in Main Porcelain. `update-index` at 113 is a low-level manipulator; `cat-file` at 118 and `rev-list` at 135 are low-level interrogators; `send-pack` at 147 is in syncing.

That is not trivia. The manual states the contract in so many words: the interface to the low-level commands — input, output, options and semantics — is meant to be a lot more stable than the porcelain layer, because those commands are primarily for scripted use, while the porcelain interface is subject to change to improve the end-user experience. A script built on `git status --short` is built on a surface Git reserves the right to improve; a script built on `git status --porcelain=v2` or on `git diff-index` is not.

The interrogators are where most scripting lives: `cat-file`, `diff-files`, `diff-index`, `rev-list`, `for-each-ref`, `ls-files`. [[index-and-tree-plumbing]] uses the manipulators in the same section, and [[git-internals]] takes the object-level ones apart.

The syncing section is the smallest and the most revealing: `daemon`, `fetch-pack`, `http-backend`, `send-pack`, `update-server-info`. Those five are what a fetch is made of.

## Guides and interfaces

```console runnable
$ git help -g
The Git concept guides are:
   core-tutorial    A Git core tutorial for developers
   credentials      Providing usernames and passwords to Git
   cvs-migration    Git for CVS users
   diffcore         Tweaking diff output
   everyday         A useful minimum set of commands for Everyday Git
   faq              Frequently asked questions about using Git
   glossary         A Git Glossary
   namespaces       Git namespaces
   remote-helpers   Helper programs to interact with remote repositories
   submodules       Mounting one repository inside another
   tutorial         A tutorial introduction to Git
   tutorial-2       A tutorial introduction to Git: part two
   workflows        An overview of recommended workflows with Git

'git help -a' and 'git help -g' list available subcommands and some
concept guides. See 'git help <command>' or 'git help <concept>'
to read about a specific subcommand or concept.
See 'git help git' for an overview of the system.

$ git help --user-interfaces
User-facing repository, command and file interfaces:
   attributes          Defining attributes per path
   cli                 Git command-line interface and conventions
   hooks               Hooks used by Git
   ignore              Specifies intentionally untracked files to ignore
   mailmap             Map author/committer names and/or E-Mail addresses
   modules             Defining submodule properties
   repository-layout   Git Repository Layout
   revisions           Specifying revisions and ranges for Git


$ git help --developer-interfaces | head -6
File formats, protocols and other developer interfaces:
   format-bundle           The bundle file format
   format-chunk            Chunk-based file formats
   format-commit-graph     Git commit-graph format
   format-index            Git index format
   format-pack             Git pack format

$ MANWIDTH=78 git help everyday 2>/dev/null | col -bx | sed -n "4,8p"
       giteveryday - A useful minimum set of commands for Everyday Git

SYNOPSIS
       Everyday Git With 20 Commands Or So
```

Thirteen concept guides, printed by `git help -g`, each readable with `git help <name>`. They are not command manuals; `everyday` is a curated short list of commands, `glossary` defines the vocabulary, `revisions` is the syntax reference that this module has leaned on repeatedly, and `faq` is exactly what it says.

`git help --user-interfaces` is the list people most often do not know exists: the file formats you are expected to write by hand. Attributes, the command-line conventions, hooks, ignore files, mailmap, submodule definitions, the repository layout and the revision syntax. When the question is "what is the syntax of this file", this list has the answer and `git help -a` buries it.

`git help --developer-interfaces` is the other half: the on-disk and on-the-wire formats — the bundle format, chunk-based formats, the commit-graph, the index, the pack format. You need those when you are writing something that reads Git's files without Git.

And `git help everyday` opens the guide itself, which is a manual page like any other, with `giteveryday(7)` as its real name.

## The configuration namespace

```console runnable
$ git help -c | wc -l
979

$ git help -c | grep -i untracked
color.status.untracked
core.untrackedCache
gui.displayUntracked
stash.showIncludeUntracked
status.showUntrackedFiles

$ git help -c | grep -c "^status\."
10

$ git help -c | grep "^column\."
column.branch
column.clean
column.status
column.tag
column.ui

$ git help -c | grep "^gitcvs" | head -3
gitcvs.allBinary
gitcvs.commitMsgAnnotation
gitcvs.dbDriver
```

Nearly a thousand configuration variable names, one per line, with no descriptions — `git help -c` exists to be searched and to feed shell completion, not to be read.

Searched, it is the fastest documentation in Git. A grep for `untracked` finds five variables across four namespaces, and the one you probably wanted is `status.showUntrackedFiles`. A count of the `status.` prefix says ten. A grep for `column.` finds five, which is the next section of this lesson arriving early.

The point is the shape of the namespace. Variables are grouped by the subsystem that reads them, so the way to find a setting is to guess the prefix and grep, then read the full description in `git-config(1)` for the name you found. [[configuration-and-credentials]] covers the file layout and the scopes; this is just the index.

## Commands that are not Git's

```console runnable
$ git help -a | tail -4

External commands
   filter-repo
   lfs

$ command -v git-filter-repo; command -v git-lfs
/usr/bin/git-filter-repo
/usr/bin/git-lfs

$ git --exec-path
/usr/lib/git-core

$ ls $(git --exec-path) | wc -l
173

$ cat ../bin/git-yard
#!/bin/sh
# A tiny external command, run as: git yard [count|where]
case "${1:-count}" in
  count) printf "tracked files: %s\n" "$(git ls-files | wc -l)" ;;
  where) printf "exec path: %s\n" "$(git --exec-path)" ;;
  *) echo "usage: git yard [count|where]" >&2; exit 2 ;;
esac

$ export PATH=/home/learner/lab/debugging-and-automation/help/bin:$PATH

$ git yard
tracked files: 2

$ git yard where
exec path: /usr/lib/git-core

$ git yard nonsense
usage: git yard [count|where]

$ git help -a | tail -5

External commands
   filter-repo
   lfs
   yard

$ git help -a | wc -l; git help -a --no-external-commands | wc -l
196
191
```

The last section of `git help -a` lists external commands, and this installation has two before we add anything: `filter-repo` and `lfs`. Both are ordinary executables on `$PATH` named `git-filter-repo` and `git-lfs`, which is the entire mechanism — `git foo` looks for a built-in called `foo`, then for `git-foo` in the exec path, then for `git-foo` on `$PATH`.

`git --exec-path` prints the directory Git keeps its own helpers in, and that directory has 173 entries here. Most of them are the same binary under different names.

Writing one is a handful of lines of shell. `git-yard` takes a subcommand, counts tracked files or prints the exec path, and complains with a usage message and exit 2 for anything else. Put its directory on `$PATH` and `git yard` works like any other subcommand — Git finds it, runs it, and passes the arguments along. It also appears in `git help -a` from then on, and the count goes up by one; `--no-external-commands` drops the whole section, which is five lines rather than one, because the heading and the blank line go too.

Note that `git help -a` counts 173 indented entries as well, as the brief near the end of this lesson shows. The two numbers matching is a coincidence: one is files in a directory, the other is commands, guides, interface documents and externals in a printed list.

## The aliases it does not show

```console runnable
$ H=/home/learner/lab/debugging-and-automation/help

$ git config set alias.loc "log --oneline"

$ git loc
b41890b the first load

$ git help -a | tail -3
   filter-repo
   lfs
   yard

$ printf "[alias]\n\tfiles = ls-files\n" > $H/gitconfig; cat $H/gitconfig
[alias]
	files = ls-files

$ GIT_CONFIG_GLOBAL=$H/gitconfig git files
README.md
inventory.txt

$ GIT_CONFIG_GLOBAL=$H/gitconfig git help -a | tail -4
   yard

Command aliases
   files                   ls-files

$ GIT_CONFIG_GLOBAL=$H/gitconfig git help -a --no-aliases | tail -3
   filter-repo
   lfs
   yard

$ git config unset alias.loc
```

Here is a sharp edge worth knowing before you rely on the listing.

A repository-local alias works perfectly: set `alias.loc` in this repository's config, run `git loc`, and the log appears. But `git help -a` does not mention it. The listing ends at the external commands with no aliases section at all.

Put the same kind of alias in a global config file — here through `GIT_CONFIG_GLOBAL`, which points Git at a file of your choosing — and the alias both runs and appears, under a `Command aliases` heading, with its expansion beside it. `--no-aliases` removes that section again.

So `git help -a` is a catalogue of what is installed, not an inventory of what your next `git <word>` will do. When you are debugging someone's "unknown command" or, worse, their "that command did something unexpected", check `git config get --all --show-origin --regexp "^alias\."` rather than the help listing.

## Columns

```console runnable
$ git help -g | sed -n "2,14p" | sed "s/^   //; s/ .*//" > ../guides.txt; cat ../guides.txt | tr "\n" " "; print
core-tutorial credentials cvs-migration diffcore everyday faq glossary namespaces remote-helpers submodules tutorial tutorial-2 workflows

$ git column --mode=column --padding=2 < ../guides.txt
core-tutorial   everyday        remote-helpers  workflows
credentials     faq             submodules
cvs-migration   glossary        tutorial
diffcore        namespaces      tutorial-2

$ git column --mode=row --padding=2 < ../guides.txt
core-tutorial   credentials     cvs-migration   diffcore
everyday        faq             glossary        namespaces
remote-helpers  submodules      tutorial        tutorial-2
workflows

$ git column --mode=dense --width=40 < ../guides.txt
core-tutorial faq            tutorial
credentials   glossary       tutorial-2
cvs-migration namespaces     workflows
diffcore      remote-helpers
everyday      submodules

$ git help -c | grep "^column\." | sed -n "1,3p"
column.branch
column.clean
column.status
```

`git column` is the layout helper Git uses for its own lists, exposed as a command. Feed it one item per line and it fills the terminal width for you.

The modes differ in how they fill. `column` goes down the first column and then across — alphabetical order reads vertically. `row` goes across and then down — alphabetical order reads horizontally. `dense` packs variable-width columns to fit more in, which is why its columns are narrower and its rows uneven. With `--width` you can choose a width rather than inheriting the terminal's.

It is a small thing that makes shell output look like Git's output, and `column.ui` plus the per-command variables — `column.branch`, `column.clean`, `column.status`, `column.tag` — are where Git's own lists get the same treatment.

## A brief, answered from the help system

```console runnable
$ git help -c | grep -i untracked | grep "^status"
status.showUntrackedFiles

$ git help --user-interfaces | grep -i -E "attributes|ignore"
   attributes          Defining attributes per path
   ignore              Specifies intentionally untracked files to ignore

$ git help -a | grep -n -E "^   (archive|bundle) "
6:   archive                 Create an archive of files from a named tree
10:   bundle                  Move objects and refs by archive

$ git help -g | grep -E "everyday|glossary"
   everyday         A useful minimum set of commands for Everyday Git
   glossary         A Git Glossary

$ git help -a | grep -c "^   "
173
```

Four questions of the kind that arrive in a message with no context, and the help system answers all of them without opening a browser.

*Which setting stops `git status` from listing untracked files?* Grep the configuration namespace for the word and keep the `status.` prefix: `status.showUntrackedFiles`.

*Where is the syntax of the file that sets per-path behaviour documented?* The user-interfaces list: `attributes`, and `ignore` beside it for the other file people confuse it with.

*Is there a command for packaging up a repository to carry on a disk?* Grep the command list: `archive` creates an archive of files from a named tree, and `bundle` moves objects and refs by archive. Both exist, they do different things, and the one-line descriptions are enough to choose.

*Which guide should I send someone who is new?* `everyday` for the short command set, `glossary` for the vocabulary.

Then the count, which is the useful summary of the whole lesson: 173 indented entries in `git help -a`. That is the catalogue, it is on the machine you are already logged into, and it is searchable with the tools in this module.

## What the manual says

```console runnable
$ MANWIDTH=78 git help git 2>/dev/null | col -bx | sed -n "/^HIGH-LEVEL COMMANDS (PORCELAIN)$/,+2p"
HIGH-LEVEL COMMANDS (PORCELAIN)
       We separate the porcelain commands into the main commands and some
       ancillary user utilities.

$ MANWIDTH=78 git help git 2>/dev/null | col -bx | sed -n "/^LOW-LEVEL COMMANDS (PLUMBING)$/,+10p"
LOW-LEVEL COMMANDS (PLUMBING)
       Although Git includes its own porcelain layer, its low-level commands
       are sufficient to support development of alternative porcelains.
       Developers of such porcelains might start by reading about git-update-
       index(1) and git-read-tree(1).

       The interface (input, output, set of options and the semantics) to
       these low-level commands are meant to be a lot more stable than
       Porcelain level commands, because these commands are primarily for
       scripted use. The interface to Porcelain commands on the other hand
       are subject to change in order to improve the end user experience.

$ MANWIDTH=78 git help help 2>/dev/null | col -bx | sed -n "/^       -a, --all$/,+8p"
       -a, --all
           Print all the available commands on the standard output.

       --no-external-commands
           When used with --all, exclude the listing of external "git-*"
           commands found in the $PATH.

       --no-aliases
           When used with --all, exclude the listing of configured aliases.

$ MANWIDTH=78 git help help 2>/dev/null | col -bx | sed -n "/^       -c, --config$/,+6p"
       -c, --config
           List all available configuration variables. This is a short
           summary of the list in git-config(1).

       -g, --guides
           Print a list of the Git concept guides on the standard output.


$ MANWIDTH=78 git help column 2>/dev/null | col -bx | sed -n "/^       --mode=<mode>$/,+2p"
       --mode=<mode>
           Specify layout mode. See configuration variable column.ui for
           option syntax in git-config(1).
```

Five passages.

`git(1)` separates the porcelain commands into the main commands and some ancillary user utilities — the division the listing's first three sections follow.

`git(1)` on plumbing, which is the paragraph to quote at anyone writing a script against a porcelain command: the low-level commands are sufficient to support development of alternative porcelains, and their interface is meant to be a lot more stable than the porcelain level, because they are primarily for scripted use, while the porcelain interface is subject to change in order to improve the end user experience.

`git-help(1)` on `-a` and its two negatives: `--no-external-commands` excludes external `git-*` commands found in `$PATH`, and `--no-aliases` excludes configured aliases. Note that both are phrased as exclusions, which tells you the default.

`git-help(1)` on `-c`, which lists all available configuration variables and is explicitly a short summary of the list in `git-config(1)` — the names, not the meanings.

And `git-column(1)` on `--mode`, which points at `column.ui` for the syntax, because the command and the configuration variable share one grammar.

That closes this module. The next one steps outside the terminal: Git in shells and editors, and what the integrations are doing underneath.

```task
id: cra-place-each-command
title: Put four commands in their sections
goal: |
  `~/lab/debugging-and-automation/catalog` holds `yard`, a one-commit repository, and a `bin` directory you will not need for this task.

  `git help -a` prints every command under a heading that says what kind of command it is. Find the heading above each of three commands, without counting lines by hand. Write four files in the lab directory:

  - `porcelain.txt`: the heading `status` appears under;
  - `interrogator.txt`: the heading `cat-file` appears under;
  - `syncing.txt`: the heading `send-pack` appears under;
  - `count.txt`: how many entries the whole listing has, counting every indented line.
hints:
  - 'Headings start at the left margin and entries are indented by three spaces.'
  - '`awk` can remember the last heading it saw in a variable and print it when it reaches the line you want.'
  - 'Match the command name with its trailing space so that `status` does not also match a longer name.'
  - 'Do not put the lab `bin` directory on your `PATH` for this one; it would add an entry to the listing.'
checks:
  - name: A command you type
    run: "cd /home/learner/lab/debugging-and-automation/catalog && cat porcelain.txt"
    expect: "Main Porcelain Commands"
  - name: A command you script against
    run: "cd /home/learner/lab/debugging-and-automation/catalog && cat interrogator.txt"
    expect: "Low-level Commands / Interrogators"
  - name: And one that a fetch is made of
    run: "cd /home/learner/lab/debugging-and-automation/catalog && cat syncing.txt"
    expect: "Low-level Commands / Syncing Repositories"
  - name: The whole catalogue
    run: "cd /home/learner/lab/debugging-and-automation/catalog && cat count.txt"
    expect: "172"
setup: |
  HELP_DIR=/home/learner/lab/debugging-and-automation/catalog
  @include shared/help-start.sh
solution: |
  cd ~/lab/debugging-and-automation/catalog
  git help -a | awk '/^[A-Z]/{h=$0} /^   status /{print h; exit}' > porcelain.txt
  git help -a | awk '/^[A-Z]/{h=$0} /^   cat-file /{print h; exit}' > interrogator.txt
  git help -a | awk '/^[A-Z]/{h=$0} /^   send-pack /{print h; exit}' > syncing.txt
  git help -a | grep -c "^   " > count.txt
```

```task
id: cra-search-the-namespaces
title: Search the configuration and the guides
goal: |
  `~/lab/debugging-and-automation/search` holds the same lab.

  Answer four reference questions using only `git help`, with no manual pages opened. Write four files in the lab directory:

  - `untracked.txt`: the one configuration variable beginning with `status.` whose name mentions untracked files;
  - `prune.txt`: every configuration variable whose name contains `prune`, in the order Git prints them, on one line;
  - `guides.txt`: how many concept guides there are;
  - `mailmap.txt`: the `mailmap` entry from the user-facing interfaces list, with runs of spaces collapsed to one.
hints:
  - '`git help -c` prints configuration names and nothing else, which makes it a grep target.'
  - 'Match case-insensitively; some of these names have a capital letter in the middle.'
  - 'The guides and the interface lists both indent their entries by three spaces, and both print a heading line that you do not want to count.'
  - '`xargs` with no command joins lines into one; `sed` can squeeze the runs of spaces inside a line.'
checks:
  - name: The setting people look for most
    run: "cd /home/learner/lab/debugging-and-automation/search && cat untracked.txt"
    expect: "status.showUntrackedFiles"
  - name: Eight of them, across five namespaces
    run: "cd /home/learner/lab/debugging-and-automation/search && cat prune.txt"
    expect: "fetch.prune fetch.pruneTags gc.pruneExpire gc.worktreePruneExpire gui.pruneDuringFetch maintenance.worktree-prune.auto remote.<name>.prune remote.<name>.pruneTags"
  - name: Thirteen guides
    run: "cd /home/learner/lab/debugging-and-automation/search && cat guides.txt"
    expect: "13"
  - name: And the interface list knows about mailmap
    run: "cd /home/learner/lab/debugging-and-automation/search && cat mailmap.txt"
    expect: "mailmap Map author/committer names and/or E-Mail addresses"
setup: |
  HELP_DIR=/home/learner/lab/debugging-and-automation/search
  @include shared/help-start.sh
solution: |
  cd ~/lab/debugging-and-automation/search
  git help -c | grep -i untracked | grep "^status" > untracked.txt
  git help -c | grep -i prune | xargs > prune.txt
  git help -g | grep -c "^   " > guides.txt
  git help --user-interfaces | grep mailmap | sed "s/  */ /g; s/^ //" > mailmap.txt
```

```task
id: cra-write-a-subcommand
title: Add a command of your own
goal: |
  `~/lab/debugging-and-automation/extern` holds the same lab, with `bin/git-yard` already in it.

  Add a second external command and record how Git sees it. Write one script and three files:

  - `bin/git-tally`: an executable shell script that prints `commits: ` followed by the number of commits reachable from `HEAD`, with no space before the number;
  - `externals.txt`: the external command names Git lists when the lab `bin` is on your `PATH`, on one line;
  - `unknown.txt`: the first line Git prints for the command `nosuchcmd`;
  - `exec.txt`: the directory Git keeps its own helper programs in.
hints:
  - '`git rev-list --count HEAD` is the number you need; the script runs in whatever repository the caller is in.'
  - 'Make the script executable, and remember the first line that says which interpreter runs it.'
  - 'The external commands are the last section of `git help -a`, after a blank line.'
  - 'The unknown-command message goes to standard error.'
checks:
  - name: The new command runs like any other
    run: "cd /home/learner/lab/debugging-and-automation/extern/yard && PATH=/home/learner/lab/debugging-and-automation/extern/bin:$PATH git tally"
    expect: "commits: 1"
  - name: And Git lists it beside the others
    run: "cd /home/learner/lab/debugging-and-automation/extern && cat externals.txt"
    expect: "filter-repo lfs tally yard"
  - name: A name that matches nothing is reported, not guessed at
    run: "cd /home/learner/lab/debugging-and-automation/extern && cat unknown.txt"
    expect: "git: 'nosuchcmd' is not a git command. See 'git --help'."
  - name: Git's own helpers live together
    run: "cd /home/learner/lab/debugging-and-automation/extern && cat exec.txt"
    expect: "/usr/lib/git-core"
setup: |
  HELP_DIR=/home/learner/lab/debugging-and-automation/extern
  @include shared/help-start.sh
solution: |
  cd ~/lab/debugging-and-automation/extern
  printf '#!/bin/sh\nprintf "commits: %%s\\n" "$(git rev-list --count HEAD)"\n' > bin/git-tally
  chmod 755 bin/git-tally
  export PATH=/home/learner/lab/debugging-and-automation/extern/bin:$PATH
  git help -a | sed -n "/^External commands/,\$p" | grep "^   " | xargs > externals.txt
  git nosuchcmd 2>&1 | head -1 > unknown.txt
  git --exec-path > exec.txt
```

```task
id: cra-columns-and-aliases
title: Lay a list out, and find the alias that is missing
goal: |
  `~/lab/debugging-and-automation/layout` holds the same lab.

  Format the guide list two ways and then test what the command listing says about aliases. Write four files in the lab directory:

  - `col1.txt`: the first line of the guide names laid out with `git column` in column mode at a width of 40 and a padding of 2, with runs of spaces collapsed to one;
  - `row1.txt`: the first line of the same list in row mode, same width and padding, same collapsing;
  - `localalias.txt`: how many times the heading `Command aliases` appears in `git help -a` while an alias is set in the repository's own config;
  - `globalalias.txt`: the alias entry `git help -a` prints when the same alias is set in a global config file, with runs of spaces collapsed to one.
hints:
  - 'Strip each guide line down to its first word before feeding it to `git column`.'
  - 'Column mode fills downwards and row mode fills across, so the two first lines differ.'
  - 'Set the local alias with `git config set`, and point `GIT_CONFIG_GLOBAL` at a file of your own for the global one.'
  - 'A `grep -c` that finds nothing prints zero and exits nonzero, which is the answer you want here.'
checks:
  - name: Column mode fills the first column first
    run: "cd /home/learner/lab/debugging-and-automation/layout && cat col1.txt"
    expect: "core-tutorial namespaces"
  - name: Row mode fills the first row first
    run: "cd /home/learner/lab/debugging-and-automation/layout && cat row1.txt"
    expect: "core-tutorial credentials"
  - name: A repository alias is never listed
    run: "cd /home/learner/lab/debugging-and-automation/layout && cat localalias.txt"
    expect: "0"
  - name: A global one is
    run: "cd /home/learner/lab/debugging-and-automation/layout && cat globalalias.txt"
    expect: "files ls-files"
setup: |
  HELP_DIR=/home/learner/lab/debugging-and-automation/layout
  @include shared/help-start.sh
solution: |
  L=/home/learner/lab/debugging-and-automation/layout
  cd $L
  git help -g | grep "^   " | sed "s/^   //; s/ .*//" > names.txt
  git column --mode=column --width=40 --padding=2 < names.txt | head -1 | sed "s/  */ /g" > col1.txt
  git column --mode=row --width=40 --padding=2 < names.txt | head -1 | sed "s/  */ /g" > row1.txt
  printf '[alias]\n\tfiles = ls-files\n' > gitconfig
  cd $L/yard
  git config set alias.loc "log --oneline"
  git help -a | grep -c "Command aliases" > ../localalias.txt || true
  GIT_CONFIG_GLOBAL=$L/gitconfig git help -a | grep "^   files" | sed "s/  */ /g; s/^ //" > ../globalalias.txt
```

```quiz
id: cra-why-the-split-matters
question: "A script parses the output of `git status --short`. A colleague says it should use `git status --porcelain=v2` instead. What does the porcelain and plumbing split actually promise?"
options:
  - id: a
    text: "The interface of the low-level commands is meant to be far more stable than the porcelain layer, whose output may change to improve the experience of people reading it"
    correct: true
  - id: b
    text: "Plumbing commands are faster, because they skip the formatting the porcelain layer does"
  - id: c
    text: "Porcelain commands require a working tree and plumbing commands do not"
  - id: d
    text: "Plumbing output is guaranteed never to change, while porcelain output changes with every release"
explanation: |
  The manual puts it plainly: the low-level commands are sufficient to support development of alternative porcelains, and their interface — input, output, options and semantics — is meant to be a lot more stable, because they are primarily for scripted use, while the porcelain interface is subject to change in order to improve the end user experience. Nothing is frozen forever, and plumbing output does occasionally gain fields, but the direction of the promise is clear. The named porcelain formats such as `--porcelain=v2` are the third category: stable output from a porcelain command, versioned so that a new format can be added without breaking the old one. `git help -a` tells you which category a command is in, under a heading.
```

```quiz
id: cra-how-externals-work
question: "You write an executable called `git-tally`, put its directory on `$PATH`, and `git tally` works. What did Git do?"
options:
  - id: a
    text: "It looked for a built-in called `tally`, then for `git-tally` in its exec path, then for `git-tally` on `$PATH`, and ran the one it found with the remaining arguments"
    correct: true
  - id: b
    text: "It read a registry of installed extensions written by the package manager"
  - id: c
    text: "It matched the name against `alias.tally` in your configuration"
  - id: d
    text: "It copied the script into the exec path the first time it ran"
explanation: |
  The whole extension mechanism is a naming convention plus a search. Any executable called `git-<something>` that Git can find becomes `git <something>`, which is how `git-lfs` and `git-filter-repo` appear as subcommands without Git knowing anything about them. `git --exec-path` prints the directory Git searches first, which holds its own helpers. External commands found this way are listed in the last section of `git help -a`, and `--no-external-commands` leaves that section out. A name that matches nothing at all is reported rather than guessed at: `git: 'nosuchcmd' is not a git command`.
```

```quiz
id: cra-the-missing-aliases
question: "`git help -a` shows no `Command aliases` section, yet `git loc` runs and prints a log. How?"
options:
  - id: a
    text: "The alias is set in the repository's own config, and the listing only reports aliases from the global and system files"
    correct: true
  - id: b
    text: "The alias section is only printed when `--verbose` is given"
  - id: c
    text: "`git loc` is finding an external `git-loc` on `$PATH` rather than an alias"
  - id: d
    text: "Aliases whose expansion is another Git command are run but not listed"
explanation: |
  Aliases work from any config scope, but the listing does not show the repository's. Move the same alias into a global file — `GIT_CONFIG_GLOBAL` will point Git at one for a single command — and it appears under `Command aliases` with its expansion beside it, and `--no-aliases` takes it away again. The lesson for debugging is that `git help -a` is a catalogue of what is installed, not an inventory of what the next command will do. When a command behaves unexpectedly, `git config get --all --show-origin --regexp "^alias\."` is the question you actually wanted to ask.
```

```quiz
id: cra-which-help-surface
question: "Someone asks for the syntax of the file that sets per-path behaviour, such as end-of-line handling. Which part of the help system lists it?"
options:
  - id: a
    text: "`git help --user-interfaces`, which lists the file and command interfaces — attributes, hooks, ignore, mailmap, modules, the repository layout and the revision syntax"
    correct: true
  - id: b
    text: "`git help -a`, under Ancillary Commands, since the file is read by a command"
  - id: c
    text: "`git help -c`, which lists every configuration variable including the ones read from that file"
  - id: d
    text: "`git help -g`, which lists the concept guides and includes every file format"
explanation: |
  Git's documentation has four lists and they hold different things. `git help -a` is commands. `git help -g` is the concept guides — tutorials, the glossary, the FAQ, everyday Git. `git help -c` is configuration variable names and nothing else, an index to `git-config(1)` rather than documentation in itself. And `git help --user-interfaces` is the one people miss: the formats you are expected to write by hand, with `attributes` among them. There is a fifth for the formats you are not — `git help --developer-interfaces` has the index, pack and bundle formats.
```
