---
id: zsh-completion-and-prompts
title: "Git in Zsh"
summary: "Zsh does not use Git's shell libraries. Its completion for `git` is an eight-thousand-line function maintained inside Zsh itself, and its prompt support is `vcs_info`, a generic version-control reporter with a Git backend among eleven others. This lesson loads both, compares the completion's hard-coded command catalogue with what `git help -a` reports on this machine, drives `vcs_info` through every field it can fill — branch, repository, subdirectory, revision, staged, unstaged, action — adds an untracked marker with a hook, and pins the branch down with `git symbolic-ref --short HEAD` on a branch and off one."
minutes: 100
objectives:
  - "Load Zsh's completion system with `compinit` and find which function handles `git`"
  - "Compare the completion's command catalogue with the output of `git help -a`"
  - "Load `vcs_info` and set its `formats` style for the Git backend"
  - "Report staged and unstaged changes with `check-for-changes`, `stagedstr` and `unstagedstr`"
  - "Add an untracked-files marker with a `set-message` hook"
  - "Report an operation in progress with `actionformats`"
  - "Read the current branch with `git symbolic-ref --short HEAD` and handle a detached HEAD"
  - "Install the result in `PROMPT` with `precmd_functions` and `prompt_subst`"
sources:
  - title: "zshcontrib(1): Gathering information from version control systems"
    url: https://zsh.sourceforge.io/Doc/Release/User-Contributions.html
  - title: "zshcompsys(1): Completion System"
    url: https://zsh.sourceforge.io/Doc/Release/Completion-System.html
  - title: "git-symbolic-ref(1)"
    url: https://git-scm.com/docs/git-symbolic-ref
resources:
  - title: "git-check-ignore(1) and git-ls-files(1)"
    url: https://git-scm.com/docs/git-ls-files
    kind: reference
    note: "The command the untracked hook runs, and the exclude handling behind it."
  - title: "zshexpn(1): Parameter Expansion Flags"
    url: https://zsh.sourceforge.io/Doc/Release/Expansion.html
    kind: reference
    note: "The expansion flag used here to show a prompt string without a terminal."
---

## Two implementations, neither of them Git's

```console runnable
$ print $ZSH_VERSION
5.9

$ wc -l /usr/share/zsh/functions/Completion/Unix/_git /home/learner/.oh-my-zsh/plugins/gitfast/_git
  8503 /usr/share/zsh/functions/Completion/Unix/_git
   274 /home/learner/.oh-my-zsh/plugins/gitfast/_git
  8777 total

$ head -1 /usr/share/zsh/functions/Completion/Unix/_git
#compdef git git-cvsserver git-receive-pack git-upload-archive git-upload-pack git-shell gitk tig

$ ls /usr/share/zsh/functions/VCS_Info/Backends
VCS_INFO_detect_bzr
VCS_INFO_detect_cdv
VCS_INFO_detect_cvs
VCS_INFO_detect_darcs
VCS_INFO_detect_fossil
VCS_INFO_detect_git
VCS_INFO_detect_hg
VCS_INFO_detect_mtn
VCS_INFO_detect_p4
VCS_INFO_detect_svk
VCS_INFO_detect_svn
VCS_INFO_detect_tla
VCS_INFO_get_data_bzr
VCS_INFO_get_data_cdv
VCS_INFO_get_data_cvs
VCS_INFO_get_data_darcs
VCS_INFO_get_data_fossil
VCS_INFO_get_data_git
VCS_INFO_get_data_hg
VCS_INFO_get_data_mtn
VCS_INFO_get_data_p4
VCS_INFO_get_data_svk
VCS_INFO_get_data_svn
VCS_INFO_get_data_tla

$ cd shop; git log --oneline; git branch -a
5cff944 a fourth line
9ef8bb7 the first import
* main
  remotes/origin/HEAD -> origin/main
  remotes/origin/main
```

Zsh is where the previous lesson's arrangement stops applying. Git ships a Bash completion script and a prompt library; Zsh ignores both and has its own.

The completion is `_git`, eight and a half thousand lines of it, maintained inside the Zsh distribution rather than by the Git project. The first line is the `#compdef` tag that tells the completion system which commands this file handles — `git` and seven others, including `tig`, which is not part of Git at all. The second file in that listing is the copy of Git's own Zsh completion that ships inside this machine's Oh My Zsh, two hundred and seventy-four lines, because it is a thin wrapper that loads the Bash script and translates. Both exist; which one you get depends on which directory comes first in `fpath`.

Prompt support is `vcs_info`, and its backend directory is the clue to what it is: twelve version-control systems, of which Git is one. It is not a Git feature that Zsh adopted, it is a Zsh feature that supports Git.

The repository is a clone with a subdirectory, an annotated tag and an upstream.

## Loading the completion system

```console runnable
$ autoload -Uz compinit; compinit -u -d /home/learner/.zcompdump-lesson

$ print $_comps[git]
_git

$ whence -v _git
_git is an autoload shell function

$ print -l ${^fpath}/_git(N)
/usr/share/zsh/functions/Completion/Unix/_git
```

`compinit` is the function that scans `fpath` for completion definitions and builds the table. The `-d` option names the cache file it writes, and `-u` tells it to use the definitions it found without the interactive security check that complains about group-writable directories — convenient here, and the reason most dotfiles that call `compinit -u` have never had their `fpath` audited.

Afterwards the association `_comps` maps a command to the function that completes it. For `git` that is `_git`, and `whence -v` says where that function will be loaded from. The glob at the end searches every `fpath` entry for a file of that name and finds exactly one, which answers the question the previous section raised: the Oh My Zsh copy is not on this shell's `fpath`, so Zsh's own implementation wins.

## What the completion knows

```console runnable
$ zc() { sed -n "/^_git_commands () {/,/^}/p" /usr/share/zsh/functions/Completion/Unix/_git | sed -n "s/^    \([a-z][a-z0-9-]*\):.*/\1/p" | sort -u }

$ hc() { git help -a | sed -n "/^Main Porcelain Commands/,/^User-facing repository/p" | sed -n "s/^   \([a-z][a-z0-9-]*\) .*/\1/p" | sort -u }

$ print "completion $(zc | wc -l), git $(hc | wc -l)"
completion 141, git 151

$ comm -13 =(zc) =(hc) | column -c 60
annotate		hook
backfill		last-modified
credential		p4
credential-cache	refs
credential-store	replay
diagnose		repo
diff-pairs		scalar
gitk			sh-i18n
gitweb			sh-setup

$ comm -23 =(zc) =(hc) | column -c 60
http-fetch	receive-pack	upload-archive
http-push	shell		upload-pack
parse-remote	subtree
```

The Bash completion asks Git for its command list at completion time. Zsh's does not — it carries one, written out by hand in a function called `_git_commands`, with a description beside each name. That is why the completion can describe a command in the candidate list and Bash's cannot, and it is also why the list can be wrong.

Pulling both lists out and comparing them takes two shell functions and `comm`. The first extracts every `name:description` entry from that function; the second extracts the command names from the sections of `git help -a` that list commands, stopping before the sections that list file formats and interfaces. The equals-sign form of process substitution is Zsh's: it writes each function's output to a temporary file and passes the filename, which is what `comm` wants.

A hundred and forty-one against a hundred and fifty-one. The eighteen the completion has never heard of are mostly commands added to Git after this version of Zsh was released — `scalar`, `replay`, `backfill`, `diagnose`, `last-modified`, `diff-pairs`, `repo` — together with the credential helpers and a couple of scripts. The eight it lists that this Git does not advertise are the other direction: transport helpers and `subtree`, which exist but are not in the sections we compared.

Neither list is wrong exactly; they are maintained by different people on different schedules. If a new Git command does not complete, that is the explanation, and [[debugging-and-automation]] has the command that always knows the truth.

## vcs_info

```console runnable
$ autoload -Uz vcs_info

$ vcs_info; print -r -- "[$vcs_info_msg_0_]"
[ (git)-[main]-]

$ zstyle ":vcs_info:*" enable git

$ zstyle ":vcs_info:git:*" formats "%b"

$ vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main]
```

`vcs_info` is a function you autoload and then call. Calling it sets a variable, `vcs_info_msg_0_`, and does nothing else — it does not print, and it does not touch your prompt. Everything after that is your business.

Called with no configuration it uses a default format that nobody keeps: the backend name, a dash, the branch in square brackets, another dash. Two styles fix that. The `enable` style limits the backends it will try, which matters because by default it probes for all twelve on every call and eleven of those probes are wasted. The `formats` style is the template, and `%b` is the branch.

Styles are set with `zstyle`, and the first argument is a context pattern. `:vcs_info:*` applies to every backend; `:vcs_info:git:*` applies to the Git one only. The convention in most configurations is to set the cheap, universal things on the wide pattern and the formats on the narrow one.

## The fields

```console runnable
$ zstyle ":vcs_info:git:*" formats "%s %r/%S on %b"

$ vcs_info; print -r -- "[$vcs_info_msg_0_]"
[git shop/. on main]

$ cd docs; vcs_info; print -r -- "[$vcs_info_msg_0_]"; cd ..
[git shop/docs on main]

$ zstyle ":vcs_info:git:*" get-revision true

$ zstyle ":vcs_info:git:*" formats "%b at %i"

$ vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main at 5cff944149c68d35627333ff6331258d5aacbf10]

$ zstyle ":vcs_info:git:*" get-revision false
```

`%s` is the backend name, `%r` the repository — the basename of its root — and `%S` the path from the root to where you are, which is a dot at the top. Those three are what let a prompt say which project you are in as well as which branch, and `%S` is the one people miss: it is the only piece that changes as you move around inside the repository.

`%i` is the revision, and it only works once `get-revision` is switched on, because filling it costs a `git rev-parse`. It is the full object id rather than an abbreviation; truncating it is your job.

That pattern — a field that is empty until you pay for it with a style — is the whole design. `vcs_info` runs before every prompt, so every field it fills is a cost paid several times a minute, and the defaults are set accordingly.

## Staged and unstaged

```console runnable
$ zstyle ":vcs_info:git:*" formats "%b%u%c"

$ zstyle ":vcs_info:*" check-for-changes true

$ zstyle ":vcs_info:*" unstagedstr " *"

$ zstyle ":vcs_info:*" stagedstr " +"

$ printf "alpha\nbeta changed\ngamma\ndelta\n" > core.txt; vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main *]

$ git add core.txt; vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main +]

$ printf "scratch\n" > scratch.txt; vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main +]

$ git status --short
M  core.txt
?? scratch.txt

$ git commit -q -m "a local change"; vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main]
```

`check-for-changes` is the expensive style, and it is the one everybody turns on. With it enabled, `%c` expands to `stagedstr` when the index differs from HEAD and `%u` to `unstagedstr` when the working tree differs from the index; both are empty otherwise. Setting the two strings to a space and a symbol gives the familiar marker pair.

Watch what the third command does, or rather does not do. Creating an untracked file changes nothing: the markers stay as they were. `git status --short` sees it — there is the question mark pair against `scratch.txt` — but `vcs_info` has no untracked field, because `check-for-changes` is defined in terms of the index and HEAD, and an untracked file is in neither. Committing clears both markers and leaves the untracked file exactly where it was.

This is the single most common complaint about `vcs_info`, and the manual's answer is the next section.

## Adding a field with a hook

```console runnable
$ zstyle ":vcs_info:git:*" formats "%b%u%c%m"

$ +vi-git-untracked() { if [[ -n $(git ls-files --others --exclude-standard) ]]; then hook_com[misc]=" ?"; fi }

$ zstyle ":vcs_info:git*+set-message:*" hooks git-untracked

$ vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main ?]

$ zstyle -L ":vcs_info:git*+set-message:*"
zstyle ':vcs_info:git*+set-message:*' hooks git-untracked

$ rm -f scratch.txt; vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main]
```

`%m` is the miscellaneous field, and it is empty unless something fills it. The thing that can fill it is a hook: a function `vcs_info` calls at a defined point, which here is `set-message`, just before the message variable is assigned.

The naming is strict and worth reading twice. The function must be called `+vi-` followed by the hook's own name; the style that registers it is set on a context that ends in `+set-message:*`, and its value is the hook name without the prefix. Inside the function, the association `hook_com` holds the pieces of the message, and assigning to its `misc` key is what `%m` picks up.

The body is one command: `git ls-files --others --exclude-standard` lists untracked files that are not ignored, and prints nothing when there are none. That is the same question `git status` asks, asked directly, which is the cheapest form of it.

`zstyle -L` prints the styles you have set in the form you would have typed them, which is the way to check a context pattern you are not sure about.

## An operation in progress

```console runnable
$ zstyle ":vcs_info:git:*" actionformats "%b|%a"

$ git switch -q -c side; printf "alpha\nbeta on the side\ngamma\ndelta\n" > core.txt; git commit -qam "the side version"

$ git switch -q main; printf "alpha\nbeta on main\ngamma\ndelta\n" > core.txt; git commit -qam "the main version"

$ git merge side
Auto-merging core.txt
CONFLICT (content): Merge conflict in core.txt
Automatic merge failed; fix conflicts and then commit the result.

$ vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main|merge]

$ git merge --abort; git branch -q -D side; vcs_info; print -r -- "[$vcs_info_msg_0_]"
[main]
```

When Git is in the middle of something, `vcs_info` switches from `formats` to `actionformats` — a second template, used only then, with one extra escape. `%a` is the name of the action, chosen by the backend from the state files it finds: `merge` here, and `rebase`, `rebase-i`, `rebase-m`, `am`, `am/rebase`, `bisect`, `cherry` and `cherry-or-revert` elsewhere.

Setting `formats` and leaving `actionformats` at its default is the mistake to avoid, because the default is the same unkeepable string the first section showed and your careful prompt will turn into something else at the worst moment. Set both or set neither.

Aborting the merge puts the branch name back. Conflicts themselves are [[merge-engine]]; what matters here is that the prompt knew.

## Which branch, exactly

```console runnable
$ git symbolic-ref --short HEAD; print "exit $?"
main
exit 0

$ git checkout -q --detach v1; vcs_info; print -r -- "[$vcs_info_msg_0_]"
[tags/v1]

$ git symbolic-ref --short HEAD; print "exit $?"
fatal: ref HEAD is not a symbolic ref
exit 128

$ git symbolic-ref -q --short HEAD; print "exit $?"
exit 1

$ git rev-parse --abbrev-ref HEAD; git status --short --branch | head -1
HEAD
## HEAD (no branch)

$ git checkout -q main; git symbolic-ref --short HEAD; print "exit $?"
main
exit 0
```

`git symbolic-ref --short HEAD` is the direct question: what branch does HEAD point at? On a branch it answers with the name and exits zero.

Detached, there is no answer, and the command says so in the strongest terms it has — a fatal error, exit status 128. That is correct and it is also inconvenient, which is what `-q` is for: with it the command prints nothing and exits 1, the ordinary way for a shell to say no. A prompt function that does not use `-q` writes a fatal error into your terminal every time you check out a tag.

The alternatives disagree politely. `git rev-parse --abbrev-ref HEAD` prints the word HEAD, which is a name rather than an error but is not a branch. Short status says there is no branch. And `vcs_info` names the tag, because its Git backend falls back to describing the commit — useful in a prompt, useless to a script that wanted a branch name. For a script, `symbolic-ref -q` is the one that answers the question asked; [[refs-and-storage]] is where symbolic refs themselves live.

## Putting it in PROMPT

```console runnable
$ setopt prompt_subst

$ precmd_functions+=(vcs_info); print -l $precmd_functions
vcs_info

$ zstyle ":vcs_info:git:*" formats " (%b%u%c%m)"

$ PROMPT='%1~${vcs_info_msg_0_} %# '

$ vcs_info; print -P -- "${(e)PROMPT}"
shop (main) %

$ printf "scratch\n" > scratch.txt; vcs_info; print -P -- "${(e)PROMPT}"
shop (main ?) %

$ rm -f scratch.txt
```

Three pieces. `prompt_subst` lets a prompt string contain parameter expansions that are evaluated each time the prompt is drawn. `precmd_functions` is the array of functions Zsh runs before each prompt, and appending `vcs_info` to it is what keeps the variable current. And `PROMPT` itself is written in single quotes so that the expansion survives into the prompt string instead of being resolved once at assignment.

The last two commands are a trick for this lesson rather than something you would type: `print -P` applies prompt escapes like `%1~`, and the `(e)` expansion flag performs the parameter expansion that `prompt_subst` would have done at prompt time. Together they print exactly what the prompt would look like, which is how a lesson can show you a prompt without a terminal.

Three lines of configuration and a hook, and the result is the same information the Bash prompt gave — branch, staged, unstaged, untracked — assembled by a different machine.

## What the manual says

```console runnable
$ MANWIDTH=78 man zshcontrib 2>/dev/null | col -bx | sed -n "/^       To load vcs_info:$/,+8p"
       To load vcs_info:

              autoload -Uz vcs_info

       It can be used in any existing prompt, because it does not require any
       specific $psvar entries to be available.

   Quickstart
       To get this feature working quickly (including colors), you can do the

$ MANWIDTH=78 man zshcontrib 2>/dev/null | col -bx | sed -n "/^       check-for-changes$/,+6p" | head -7
       check-for-changes
              If enabled, this style causes the %c and %u format  escapes  to
              show  when  the  working directory has uncommitted changes. The
              strings displayed by these escapes can be  controlled  via  the
              stagedstr  and  unstagedstr styles. The only backends that cur-
              rently support this option are git, hg, and bzr (the latter two
              only support unstaged).

$ MANWIDTH=78 man zshcontrib 2>/dev/null | col -bx | sed -n "/^       actionformats$/,+3p" | head -4
       actionformats
              A list of formats, used if there is a special action  going  on
              in  your  current  repository;  like an interactive rebase or a
              merge conflict.

$ MANWIDTH=78 man zshcontrib 2>/dev/null | col -bx | sed -n "/^       set-message$/,+6p" | head -7
       set-message
              Called each time before a `vcs_info_msg_N_' message is set.  It
              takes two arguments; the first being the  `N'  in  the  message
              variable  name,  the second is the currently configured formats
              or actionformats.

              There are a number of `hook_com' keys, that are used here: `ac-
```

`vcs_info` is documented in `zshcontrib`, the manual page for the functions shipped alongside Zsh rather than built into it, and the section is long enough to be worth an afternoon.

The loading instructions are two words, and the sentence after them is the design statement: it can be used in any existing prompt, because it does not require any specific prompt variables to be available. That is why it sets a plain parameter and leaves the rest to you.

The entry for `check-for-changes` names the two escapes it enables and the two styles that supply their text, and admits which backends implement it — Git, Mercurial and Bazaar, the last two unstaged only.

`actionformats` is defined as the list used when there is a special action going on, with an interactive rebase and a merge conflict as the examples.

And `set-message` is the hook used in this lesson: called each time before a message variable is set, taking the message number and the configured formats, with the `hook_com` keys listed after. The whole hook system is documented there, and the untracked marker is only the most popular of them.

The next lesson leaves Unix shells entirely for PowerShell, and for what happens when Git is driven from a shell that was designed around objects rather than text.

```task
id: zsh-vcs-info-fields
title: Fill in four vcs_info fields
goal: |
  `~/lab/environments-and-editors/vcs` holds `shop`, a clone with a `docs` subdirectory.

  Load `vcs_info` in a Zsh shell and record what it reports as you change the format and the tree. Write four files in the lab directory, not in the clone, each holding the message `vcs_info` set:

  - `branch.txt`: the branch alone;
  - `where.txt`: the backend name, then the repository and the subdirectory separated by a slash, then the word `on` and the branch — recorded from inside `docs`;
  - `markers.txt`: the branch followed by the unstaged and staged escapes, with `core.txt` modified;
  - `staged.txt`: the same format once that modification is staged.

  Use a space and an asterisk for the unstaged string and a space and a plus for the staged one.
hints:
  - '`vcs_info` is autoloaded like any Zsh function, and calling it sets `vcs_info_msg_0_` rather than printing.'
  - 'The format is a style, not a variable: `zstyle` with a context pattern, the style name `formats`, and the template.'
  - 'The escapes you need are the backend, the repository, the subdirectory, the branch, and the two change escapes.'
  - 'The two change escapes stay empty until `check-for-changes` is on.'
checks:
  - name: The branch
    run: "cd /home/learner/lab/environments-and-editors/vcs && cat branch.txt"
    expect: "main"
  - name: Which project, and where in it
    run: "cd /home/learner/lab/environments-and-editors/vcs && cat where.txt"
    expect: "git shop/docs on main"
  - name: Changed but not staged
    run: "cd /home/learner/lab/environments-and-editors/vcs && cat markers.txt"
    expect: "main *"
  - name: Staged
    run: "cd /home/learner/lab/environments-and-editors/vcs && cat staged.txt"
    expect: "main +"
setup: |
  ZSH_DIR=/home/learner/lab/environments-and-editors/vcs
  @include shared/zsh-start.sh
solution: |
  zsh -c '
  V=/home/learner/lab/environments-and-editors/vcs
  cd $V/shop
  autoload -Uz vcs_info
  zstyle ":vcs_info:*" enable git
  zstyle ":vcs_info:git:*" formats "%b"
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $V/branch.txt
  zstyle ":vcs_info:git:*" formats "%s %r/%S on %b"
  cd docs
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $V/where.txt
  cd ..
  zstyle ":vcs_info:git:*" formats "%b%u%c"
  zstyle ":vcs_info:*" check-for-changes true
  zstyle ":vcs_info:*" unstagedstr " *"
  zstyle ":vcs_info:*" stagedstr " +"
  printf "alpha\nbeta changed\ngamma\ndelta\n" > core.txt
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $V/markers.txt
  git add core.txt
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $V/staged.txt
  '
```

```task
id: zsh-untracked-hook
title: Add the field vcs_info does not have
goal: |
  `~/lab/environments-and-editors/hooked` holds the same lab.

  `vcs_info` has no untracked-files escape. Add one with a `set-message` hook that fills the miscellaneous field with a space and a question mark when there are untracked files that are not ignored. Use the format `%b%u%c%m` throughout, with the same two change strings as before and `check-for-changes` on. Write four files in the lab directory:

  - `before.txt`: the message with an untracked file present and no hook registered;
  - `after.txt`: the message once the hook is registered;
  - `styled.txt`: the single line `zstyle -L` prints for the hook context;
  - `clean.txt`: the message once the untracked file is gone.
hints:
  - 'A hook function is named with a fixed prefix of `+vi-` followed by the hook name you register.'
  - 'The style goes on a context ending in `+set-message:*`, the style name is `hooks`, and the value is the hook name without the prefix.'
  - 'Inside the function, the association `hook_com` carries the pieces of the message, and the key for the miscellaneous field is named after it.'
  - '`git ls-files --others --exclude-standard` prints nothing when there is nothing untracked.'
checks:
  - name: No field, no marker
    run: "cd /home/learner/lab/environments-and-editors/hooked && cat before.txt"
    expect: "main"
  - name: The hook fills it
    run: "cd /home/learner/lab/environments-and-editors/hooked && cat after.txt"
    expect: "main ?"
  - name: Registered where you think
    run: "cd /home/learner/lab/environments-and-editors/hooked && cat styled.txt"
    expect: "zstyle ':vcs_info:git*+set-message:*' hooks git-untracked"
  - name: And gone again
    run: "cd /home/learner/lab/environments-and-editors/hooked && cat clean.txt"
    expect: "main"
setup: |
  ZSH_DIR=/home/learner/lab/environments-and-editors/hooked
  @include shared/zsh-start.sh
solution: |
  zsh -c '
  H=/home/learner/lab/environments-and-editors/hooked
  cd $H/shop
  autoload -Uz vcs_info
  zstyle ":vcs_info:*" enable git
  zstyle ":vcs_info:*" check-for-changes true
  zstyle ":vcs_info:*" unstagedstr " *"
  zstyle ":vcs_info:*" stagedstr " +"
  zstyle ":vcs_info:git:*" formats "%b%u%c%m"
  printf "scratch\n" > scratch.txt
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $H/before.txt
  +vi-git-untracked() { if [[ -n $(git ls-files --others --exclude-standard) ]]; then hook_com[misc]=" ?"; fi }
  zstyle ":vcs_info:git*+set-message:*" hooks git-untracked
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $H/after.txt
  zstyle -L ":vcs_info:git*+set-message:*" > $H/styled.txt
  rm -f scratch.txt
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $H/clean.txt
  '
```

```task
id: zsh-action-and-head
title: Report an operation, and ask which branch
goal: |
  `~/lab/environments-and-editors/inflight` holds the same lab.

  Arrange a merge conflict in `core.txt`, then find out what `vcs_info` and `git symbolic-ref` each say about where HEAD is. Use `%b` for the ordinary format and the branch, a vertical bar and the action for the format used during an operation. Write four files in the lab directory:

  - `action.txt`: the message while the conflicted merge is in progress;
  - `aborted.txt`: the message once the merge is aborted;
  - `detached.txt`: the message with HEAD detached onto the tag `v1`;
  - `quiet.txt`: the word `exit` and the status `git symbolic-ref` returns there when told not to complain, separated by a space.
hints:
  - 'Two commits that change the same line of the same file, on two branches, is the shortest conflict there is.'
  - 'The format used during an operation has its own style name, and the escape for the operation is a single letter.'
  - 'Detaching onto a tag is `git checkout --detach` with the tag name, and the Git backend describes the commit when there is no branch.'
  - 'Without the quiet option the command reports a fatal error; with it, it prints nothing and returns an ordinary failure.'
checks:
  - name: The merge is showing
    run: "cd /home/learner/lab/environments-and-editors/inflight && cat action.txt"
    expect: "main|merge"
  - name: And gone
    run: "cd /home/learner/lab/environments-and-editors/inflight && cat aborted.txt"
    expect: "main"
  - name: No branch, so the tag
    run: "cd /home/learner/lab/environments-and-editors/inflight && cat detached.txt"
    expect: "tags/v1"
  - name: The quiet refusal
    run: "cd /home/learner/lab/environments-and-editors/inflight && cat quiet.txt"
    expect: "exit 1"
setup: |
  ZSH_DIR=/home/learner/lab/environments-and-editors/inflight
  @include shared/zsh-start.sh
solution: |
  zsh -c '
  I=/home/learner/lab/environments-and-editors/inflight
  cd $I/shop
  autoload -Uz vcs_info
  zstyle ":vcs_info:*" enable git
  zstyle ":vcs_info:git:*" formats "%b"
  zstyle ":vcs_info:git:*" actionformats "%b|%a"
  git switch -q -c side
  printf "alpha\nbeta on the side\ngamma\ndelta\n" > core.txt
  git commit -qam "the side version"
  git switch -q main
  printf "alpha\nbeta on main\ngamma\ndelta\n" > core.txt
  git commit -qam "the main version"
  git merge side > /dev/null 2>&1
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $I/action.txt
  git merge --abort
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $I/aborted.txt
  git checkout -q --detach v1
  vcs_info
  print -r -- "$vcs_info_msg_0_" > $I/detached.txt
  git symbolic-ref -q --short HEAD
  print "exit $?" > $I/quiet.txt
  '
```

```task
id: zsh-completion-catalogue
title: Find out what the completion knows
goal: |
  `~/lab/environments-and-editors/catalogue` holds the same lab.

  Load the completion system and compare its hard-coded command catalogue with what Git reports. Take the completion's list from the `_git_commands` function in the file `whence` points at, and Git's list from the sections of `git help -a` that run from the main porcelain heading up to the user-facing interfaces heading. Write four files in the lab directory:

  - `handler.txt`: the name of the function registered to complete `git`;
  - `source.txt`: the single line `whence -v` prints for that function;
  - `missing.txt`: how many command names Git lists that the completion's catalogue does not;
  - `scalar.txt`: the one name in that difference that begins with `s` and is a command for very large repositories.
hints:
  - '`compinit` builds the table; the association `_comps` maps a command to its completion function.'
  - 'Use `-u` and a `-d` cache file of your own so that the loader does not stop to ask about directory permissions.'
  - 'Each catalogue entry is a name, a colon and a quoted description, indented four spaces inside the function.'
  - '`comm` compares two sorted lists and can print just the lines unique to one of them; Zsh can hand it the output of a function as a file.'
checks:
  - name: The function that does it
    run: "cd /home/learner/lab/environments-and-editors/catalogue && cat handler.txt"
    expect: "_git"
  - name: And where it comes from
    run: "cd /home/learner/lab/environments-and-editors/catalogue && cat source.txt"
    expect: "_git is an autoload shell function from /usr/share/zsh/functions/Completion/Unix/_git"
  - name: How far behind the catalogue is
    run: "cd /home/learner/lab/environments-and-editors/catalogue && cat missing.txt"
    expect: "18"
  - name: One of the names it never heard of
    run: "cd /home/learner/lab/environments-and-editors/catalogue && cat scalar.txt"
    expect: "scalar"
setup: |
  ZSH_DIR=/home/learner/lab/environments-and-editors/catalogue
  @include shared/zsh-start.sh
solution: |
  zsh -c '
  C=/home/learner/lab/environments-and-editors/catalogue
  cd $C/shop
  autoload -Uz compinit
  compinit -u -d $C/zcompdump
  print -r -- "$_comps[git]" > $C/handler.txt
  whence -v _git > $C/source.txt
  G=/usr/share/zsh/functions/Completion/Unix/_git
  zc() { sed -n "/^_git_commands () {/,/^}/p" $G | sed -n "s/^    \([a-z][a-z0-9-]*\):.*/\1/p" | sort -u }
  hc() { git help -a | sed -n "/^Main Porcelain Commands/,/^User-facing repository/p" | sed -n "s/^   \([a-z][a-z0-9-]*\) .*/\1/p" | sort -u }
  comm -13 =(zc) =(hc) | wc -l > $C/missing.txt
  comm -13 =(zc) =(hc) | grep "^scalar$" > $C/scalar.txt
  '
```

```quiz
id: zsh-whose-completion
question: "A new Git command does not complete in Zsh, although `git help -a` lists it. Why?"
options:
  - id: a
    text: "Zsh's completion carries its own hard-coded catalogue of command names, maintained on Zsh's release schedule rather than Git's"
    correct: true
  - id: b
    text: "The completion cache is stale and `compinit` needs to be run with its cache file removed"
  - id: c
    text: "The command is not in `git --list-cmds=main`, which is what the completion asks for"
  - id: d
    text: "Zsh only completes commands that have a manual page installed"
explanation: |
  This is the structural difference between the two shells' completions. Git's own Bash script asks Git for its command list at completion time, so a new command completes the day you install it. Zsh's `_git` is maintained inside Zsh, carries the list in a function called `_git_commands` with a description beside every name, and therefore gains new commands when Zsh makes a release. The descriptions in the candidate list are what that design buys; lagging behind Git is what it costs. Rebuilding the `compinit` cache changes nothing, because the catalogue is in the source file.
```

```quiz
id: zsh-no-untracked-escape
question: "With `check-for-changes` on, you create an untracked file and the `vcs_info` message does not change. What is wrong?"
options:
  - id: a
    text: "Nothing: `%c` and `%u` compare index to HEAD and working tree to index, and an untracked file is in neither, so a hook is needed to report it"
    correct: true
  - id: b
    text: "`check-for-changes` only looks at tracked files once `get-revision` is also enabled"
  - id: c
    text: "The untracked file is ignored, and `%u` deliberately skips ignored files"
  - id: d
    text: "`vcs_info` caches its answer per directory and needs to be called twice"
explanation: |
  The two escapes are defined in terms of the two diffs Git itself distinguishes: staged is HEAD against the index, unstaged is the index against the working tree. A file Git has never been told about takes part in neither comparison, so there is nothing for either escape to report, and the manual does not claim otherwise. The supported answer is the `set-message` hook: a function named with the `+vi-` prefix that fills `hook_com[misc]`, picked up by `%m` in the format. One call to `git ls-files --others --exclude-standard` is the whole body.
```

```quiz
id: zsh-actionformats-default
question: "You set `formats` carefully and leave `actionformats` alone. What happens during a conflicted merge?"
options:
  - id: a
    text: "The prompt switches to the default action format, which looks nothing like the one you designed"
    correct: true
  - id: b
    text: "The prompt keeps your format and appends the action name to it"
  - id: c
    text: "The prompt keeps your format, because `actionformats` only applies to an interactive rebase"
  - id: d
    text: "The message becomes empty until the merge is finished"
explanation: |
  `formats` and `actionformats` are two separate templates and `vcs_info` picks between them: the second whenever the backend finds an operation in progress. Leaving the second at its default means your prompt changes shape at exactly the moment you most want it readable — and the default is the backend name, the branch, the action and the change escapes wrapped in brackets and dashes. Set both. The only extra escape the second one has is `%a`, the action name, which the Git backend fills from the state files it finds: merge, bisect, am, and several spellings of rebase and cherry-pick.
```

```quiz
id: zsh-symbolic-ref-quiet
question: "Why should a prompt function use `git symbolic-ref -q --short HEAD` rather than the same command without `-q`?"
options:
  - id: a
    text: "Detached, the command without `-q` prints a fatal error and exits 128; with `-q` it prints nothing and exits 1"
    correct: true
  - id: b
    text: "Without `-q` the command writes to standard output, which would land in the middle of the prompt"
  - id: c
    text: "`-q` makes the command read the ref file directly instead of starting a full Git process"
  - id: d
    text: "Without `-q` the command follows the symbolic ref recursively, which is slow on large repositories"
explanation: |
  Checking out a tag or a commit leaves HEAD holding an object id rather than a reference to a branch, and the question the command was asked then has no answer. Its default way of saying so is a fatal error on standard error and status 128 — correct, and unusable in something that runs before every prompt. The quiet option turns that into silence and status 1, which is the ordinary shell convention for a question answered no. The alternatives answer different questions: `git rev-parse --abbrev-ref HEAD` prints the word HEAD, and `vcs_info` describes the commit instead.
```
