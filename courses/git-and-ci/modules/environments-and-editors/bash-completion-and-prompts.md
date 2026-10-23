---
id: bash-completion-and-prompts
title: "Git in Bash"
summary: "Git ships two shell libraries that most people meet second-hand, through a dotfiles repository they copied: `git-sh-prompt`, which defines `__git_ps1`, and the Bash completion script, which defines `__git_wrap__git_main`. This lesson sources both by hand in the sandbox, reads every marker the prompt can show — dirty, staged, untracked, stashed, ahead, behind, detached, mid-merge — drives the completion function non-interactively to see the candidate lists it would have offered, and ends on what the prompt leaves out that `git status --short --branch` says plainly."
minutes: 100
objectives:
  - "Find the prompt and completion scripts the distribution installs and know which one defines what"
  - "Source `git-sh-prompt` and read `__git_ps1` output in every state"
  - "Turn each marker on with `GIT_PS1_SHOWDIRTYSTATE`, `GIT_PS1_SHOWUNTRACKEDFILES`, `GIT_PS1_SHOWSTASHSTATE` and `GIT_PS1_SHOWUPSTREAM`"
  - "Describe a detached HEAD with `GIT_PS1_DESCRIBE_STYLE` and recognise the mid-operation suffix"
  - "Install the function in `PS1` in both its forms and expand the result with the prompt operator"
  - "Call `__git_wrap__git_main` directly to see what completion would offer"
  - "Compare the prompt's summary with `git status --short --branch`"
sources:
  - title: "git-sh-prompt"
    url: https://github.com/git/git/blob/master/contrib/completion/git-prompt.sh
  - title: "git-completion.bash"
    url: https://github.com/git/git/blob/master/contrib/completion/git-completion.bash
  - title: "git-status(1)"
    url: https://git-scm.com/docs/git-status
resources:
  - title: "Bash Reference Manual: Controlling the Prompt"
    url: https://www.gnu.org/software/bash/manual/html_node/Controlling-the-Prompt.html
    kind: reference
    note: "The backslash escapes PS1 understands, and the prompt expansion operator used here."
  - title: "Bash Reference Manual: Programmable Completion"
    url: https://www.gnu.org/software/bash/manual/html_node/Programmable-Completion.html
    kind: reference
    note: "What COMP_WORDS, COMP_CWORD and COMPREPLY mean, which is what the completion function reads and writes."
---

## What the distribution ships

```console runnable
$ bash --version | head -1
GNU bash, version 5.3.9(1)-release (aarch64-unknown-linux-gnu)

$ ls /usr/lib/git-core/git-sh-prompt /usr/share/bash-completion/completions/git /etc/bash_completion.d/git-prompt
/etc/bash_completion.d/git-prompt
/usr/lib/git-core/git-sh-prompt
/usr/share/bash-completion/completions/git

$ tail -5 /etc/bash_completion.d/git-prompt
# world order where the prompt function is requested separately.
#
if [[ -e /usr/lib/git-core/git-sh-prompt ]]; then
	. /usr/lib/git-core/git-sh-prompt
fi

$ cd shop; git log --oneline
3e1a02d a fourth line
1b99abc the first import

$ git branch -a
* main
  remotes/origin/HEAD -> origin/main
  remotes/origin/main
  remotes/origin/topic
```

Everything in this lesson runs in Bash. Start one with the command of that name from your usual shell and stay there until the end; nothing here works in Zsh without changes, and the next lesson is the Zsh version of the same story.

Three files, and knowing which is which saves an hour of confusion later.

`/usr/lib/git-core/git-sh-prompt` is the prompt library. It defines one function, `__git_ps1`, and nothing else. `/usr/share/bash-completion/completions/git` is the completion script: eighty-odd functions, none of which is the prompt. They were one file until Git 1.7.12 and are two now, which is why `/etc/bash_completion.d/git-prompt` exists — a five-line shim whose only job is to source the prompt library when the completion system loads, so that people whose dotfiles assumed the old arrangement keep working.

The repository is a clone of a bare origin. It has one branch locally, two on the remote, and an annotated tag. That is enough for both scripts to have something to say.

## The prompt function

```console runnable
$ . /usr/lib/git-core/git-sh-prompt

$ type -t __git_ps1
function

$ echo "[$(__git_ps1)]"
[ (main)]

$ echo "[$(__git_ps1 "(%s)")]"
[(main)]
```

Sourcing the file prints nothing and defines one function; `type -t` confirms it is a function rather than a file or an alias.

Called with no arguments, `__git_ps1` prints a leading space and the branch in parentheses. The space is deliberate — the function expects to be dropped into the middle of a prompt string, and the space keeps it off the preceding character. Called with one argument, that argument is a printf format and `%s` is where the branch description goes, so the leading space disappears and you choose the brackets.

Outside a repository `__git_ps1` prints nothing at all, which is the behaviour that makes it safe to put in a prompt you use everywhere.

## The markers

```console runnable
$ printf "alpha\nbeta changed\ngamma\ndelta\n" > core.txt; GIT_PS1_SHOWDIRTYSTATE=1; echo "[$(__git_ps1)]"
[ (main *)]

$ git add core.txt; echo "[$(__git_ps1)]"
[ (main +)]

$ printf "scratch\n" > scratch.txt; GIT_PS1_SHOWUNTRACKEDFILES=1; echo "[$(__git_ps1)]"
[ (main +%)]

$ git stash push -q -u -m "a shelf"; GIT_PS1_SHOWSTASHSTATE=1; echo "[$(__git_ps1)]"
[ (main $)]

$ git stash pop -q; echo "[$(__git_ps1)]"
[ (main *%)]

$ GIT_PS1_STATESEPARATOR=""; echo "[$(__git_ps1)]"; unset GIT_PS1_STATESEPARATOR
[ (main*%)]

$ git config set bash.showDirtyState false; echo "[$(__git_ps1)]"; git config unset bash.showDirtyState
[ (main %)]
```

The branch name is all you get by default. Everything else is opt-in through an environment variable, because every marker costs a Git command on every prompt.

`GIT_PS1_SHOWDIRTYSTATE` turns on two of them: an asterisk when the working tree differs from the index, and a plus when the index differs from HEAD. Modify a tracked file and you get the asterisk; stage it and the asterisk becomes a plus. Both appear together when you have staged part of your work and kept editing.

`GIT_PS1_SHOWUNTRACKEDFILES` adds a percent sign when there is at least one untracked file. `GIT_PS1_SHOWSTASHSTATE` adds a dollar sign when the stash is not empty — which is the marker worth having, because a forgotten stash is the one piece of state nothing else reminds you about. Push the work onto the stash and the tree markers vanish while the dollar appears; pop it and they come back.

Two refinements are worth knowing. `GIT_PS1_STATESEPARATOR` is the string printed between the branch name and the markers, a single space by default; setting it to the empty string packs them against the name. And `bash.showDirtyState`, set in a repository's own configuration, switches the dirty-state pair off for that repository alone — the escape hatch for the one enormous checkout where the diff is slow enough to notice. It is read with the ordinary configuration machinery from [[configuration-and-credentials]], and the stash and untracked markers are unaffected by it.

## Ahead, behind, and the upstream marker

```console runnable
$ GIT_PS1_SHOWUPSTREAM=auto; echo "[$(__git_ps1)]"
[ (main *%=)]

$ git add -A; git commit -q -m "a local commit"; echo "[$(__git_ps1)]"
[ (main >)]

$ GIT_PS1_SHOWUPSTREAM="auto verbose"; echo "[$(__git_ps1)]"
[ (main|u+1)]

$ git status --short --branch
## main...origin/main [ahead 1]

$ unset GIT_PS1_SHOWUPSTREAM; echo "[$(__git_ps1)]"
[ (main)]
```

`GIT_PS1_SHOWUPSTREAM` compares HEAD with its upstream branch and prints one character for the result: an equals sign when the two are level, a greater-than when you are ahead, a less-than when you are behind, and both when the histories have diverged. The value `auto` means take the upstream from the branch's configuration, which is what you want almost always.

Add the word `verbose` to the value and the summary becomes a count after a vertical bar: `u+1` is one commit ahead with none behind. That is the same pair of numbers `git status --short --branch` prints as `ahead 1`, computed the same way, and the two agree because they are the same question asked twice.

The comparison is against the remote-tracking branch in your own repository, not against the server. It is only as fresh as your last fetch — a prompt that says you are level is saying nothing about what the remote holds now. [[remotes-and-collaboration]] has the fetch half of that story.

## No branch to report

```console runnable
$ git checkout -q --detach main~1; echo "[$(__git_ps1)]"
[ ((3e1a02d...))]

$ GIT_PS1_DESCRIBE_STYLE=describe; echo "[$(__git_ps1)]"
[ ((v1-1-g3e1a02d))]

$ GIT_PS1_DESCRIBE_STYLE=branch; echo "[$(__git_ps1)]"
[ ((remotes/origin/HEAD))]

$ git checkout -q --detach v1; unset GIT_PS1_DESCRIBE_STYLE; echo "[$(__git_ps1)]"
[ ((v1))]

$ git status --short --branch
## HEAD (no branch)

$ git checkout -q main; echo "[$(__git_ps1)]"
[ (main)]
```

With no branch to name, `__git_ps1` describes the commit instead and wraps the result in a second pair of parentheses, so a detached HEAD always looks different from a branch at a glance.

The default is the abbreviated object id with three dots after it. `GIT_PS1_DESCRIBE_STYLE` picks something more useful. The value `describe` runs the equivalent of a plain `git describe`, giving the nearest annotated tag, the number of commits since it and the abbreviated id — `v1-1-g3e1a02d` reads as one commit after `v1`. The value `branch` asks instead which ref contains this commit, and the honest answer here is the remote's HEAD, because the first ref the search finds is not necessarily the one you were thinking of. A detached HEAD sitting exactly on a tag is reported as that tag under any style, because the default tries an exact tag match first.

`git status --short --branch` says the same thing in its own words: the branch line reads as HEAD with no branch. Detached HEADs, and why you end up on one, are [[branches-and-merging]].

## The middle of a merge

```console runnable
$ git switch -q -c side; printf "alpha\nbeta on the side\ngamma\ndelta\n" > core.txt; git commit -q -am "the side version of line two"

$ git switch -q main; printf "alpha\nbeta on main\ngamma\ndelta\n" > core.txt; git commit -q -am "the main version of line two"

$ git merge side
Auto-merging core.txt
CONFLICT (content): Merge conflict in core.txt
Automatic merge failed; fix conflicts and then commit the result.

$ echo "[$(__git_ps1)]"
[ (main *+|MERGING)]

$ git status --short --branch
## main...origin/main [ahead 2]
UU core.txt

$ git merge --abort; git branch -q -D side; echo "[$(__git_ps1)]"
[ (main)]
```

This is the marker that earns the whole arrangement. When a merge stops with conflicts, `__git_ps1` appends a vertical bar and the name of the operation in progress — here MERGING, and REBASE, AM/REBASE, BISECTING, CHERRY-PICKING and REVERTING for the others, a rebase additionally carrying its position in the todo list.

It is reading the same state files the commands themselves read, under the repository's own directory, so it cannot be out of date. If you have ever come back to a terminal after lunch and started working in a repository that was halfway through a rebase, this one marker is the reason to set up the prompt at all.

Note what is beside it: the asterisk and plus are on, because a conflicted merge leaves both unmerged paths and staged resolutions in the tree. The branch name is still `main`, because a merge does not move you off your branch — only the suffix tells you anything unusual is happening. Aborting puts the markers back where they were.

## Putting it in PS1

```console runnable
$ PS1='[\W$(__git_ps1 " (%s)")]\$ '

$ echo "${PS1@P}"
[shop (main)]$

$ PS1=; __git_ps1 "[\W" "]\\\$ "; echo "$PS1"
[\W (${__git_ps1_branch_name})]\$

$ echo "${PS1@P}"
[shop (main)]$
```

There are two ways to install the function, and the manual's own numbering calls them 3a and 3b.

The first is a command substitution inside `PS1`. Bash re-evaluates `PS1` before every prompt, so the substitution runs each time and the branch is current. The prompt expansion operator — a variable name followed by `@P` — expands a string exactly as Bash would expand it as a prompt, which is how you can see the result here without a terminal: `\W` becomes the basename of the current directory, the substitution becomes the branch, and `\$` becomes a dollar because this is not root.

The second form passes two arguments, a prefix and a suffix, and then `__git_ps1` assigns `PS1` itself. Look at what it assigned: the branch is not there, only a reference to a variable that will be expanded when the prompt is printed. That is the point of the two-argument form — it is meant to be run from `PROMPT_COMMAND`, so the Git work happens once per prompt in the shell itself rather than in a subshell, and because the result is assembled rather than substituted it can contain the colour escapes that `GIT_PS1_SHOWCOLORHINTS` adds. Both forms print the same prompt.

## The completion script

```console runnable
$ . /usr/share/bash-completion/completions/git

$ complete -p git
complete -o bashdefault -o default -o nospace -F __git_wrap__git_main git

$ comp() { COMP_WORDS=("$@"); COMP_CWORD=$(( $# - 1 )); COMPREPLY=(); __git_wrap__git_main; printf "%s\n" "${COMPREPLY[@]}"; }

$ comp git res
reset
restore

$ comp git checkout ""
HEAD
ORIG_HEAD
main
origin/HEAD
origin/main
origin/topic
v1
HEAD
main
topic

$ comp git checkout top
topic

$ GIT_COMPLETION_CHECKOUT_NO_GUESS=1 comp git checkout top


$ comp git log --no-w
--no-walk
--no-walk=

$ comp git remote "" | head -4
add
rename
remove
set-head

$ comp git show "HEAD:c"
core.txt

$ comp git "" | wc -l
67

$ GIT_COMPLETION_SHOW_ALL_COMMANDS=1 comp git "" | wc -l
208
```

The completion script registers one function for the `git` command, and `complete -p` prints the registration: `-F __git_wrap__git_main` names it, `-o nospace` stops Bash adding a space after a candidate, and `-o bashdefault -o default` say to fall back to filename completion when the function offers nothing.

Nothing stops you calling that function yourself. Bash hands a completion function the words of the command line in the array `COMP_WORDS` and the index of the word being completed in `COMP_CWORD`, and expects the candidates back in `COMPREPLY`. Set the first two, call the function, print the third, and you get exactly what pressing Tab would have offered — which is the honest way to find out what the completion knows, and a decent way to test a completion script you are writing.

The results repay reading. Subcommand prefixes complete against the command list. The argument to `checkout` completes against local branches, remote-tracking branches, tags and the special refs that happen to exist, and then a second group: `topic` is a branch that exists only on the remote, offered because `git checkout topic` would create it for you. Setting `GIT_COMPLETION_CHECKOUT_NO_GUESS` removes that second group, for people who would rather a typo not silently invent a branch. Long options complete per subcommand — both `--no-walk` and the form with the equals sign, since it takes an optional value. Subcommand names of subcommands complete too, as `git remote` shows. And after a colon in a revision, completion switches to paths inside that tree, which is how you can complete a filename that is not in your working directory.

The last pair of numbers is worth a note. The default candidate list for a bare `git` is sixty-seven commands, which is the porcelain plus whatever else is deemed commonly used; `GIT_COMPLETION_SHOW_ALL_COMMANDS` raises it to two hundred and eight, which is everything, including the plumbing from [[git-internals]] and the handful of helpers you would never type by hand.

## What the prompt will not tell you

```console runnable
$ printf "alpha\nbeta rewritten again\ngamma\ndelta\n" > core.txt; printf "a note\n" > note.txt; git add note.txt

$ echo "[$(__git_ps1)]"
[ (main *+)]

$ git status --short --branch
## main...origin/main [ahead 2]
 M core.txt
A  note.txt

$ git restore core.txt; git restore --staged note.txt; rm -f note.txt; echo "[$(__git_ps1)]"
[ (main)]
```

Two characters is not a lot of information. The prompt says there are unstaged changes and staged changes; it does not say in which files, or whether the staged change is an addition or a deletion, or that a file was renamed.

`git status --short --branch` is the same summary expanded to one line per path, and it is the command to reach for the moment the prompt tells you something is going on. The branch line carries the ahead and behind counts, and the two-character codes carry the index and working-tree state of each file. That division — a marker in the prompt to notice, a short status to find out — is the whole working arrangement, and it is why the prompt not being configurable to show more is not a limitation worth fixing.

## What the scripts say

```console runnable
$ sed -n "6,13p" /usr/lib/git-core/git-sh-prompt
# This script allows you to see repository status in your prompt.
#
# To enable:
#
#    1) Copy this file to somewhere (e.g. ~/.git-prompt.sh).
#    2) Add the following line to your .bashrc/.zshrc/.profile:
#        . ~/.git-prompt.sh   # dot path/to/this-file
#    3a) Change your PS1 to call __git_ps1 as

$ sed -n "/^# In addition, if you set GIT_PS1_SHOWDIRTYSTATE/,+5p" /usr/lib/git-core/git-sh-prompt
# In addition, if you set GIT_PS1_SHOWDIRTYSTATE to a nonempty value,
# unstaged (*) and staged (+) changes will be shown next to the branch
# name.  You can configure this per-repository with the
# bash.showDirtyState variable, which defaults to true once
# GIT_PS1_SHOWDIRTYSTATE is enabled.
#

$ sed -n "7,14p" /usr/share/bash-completion/completions/git
# The contained completion routines provide support for completing:
#
#    *) local and remote branch names
#    *) local and remote tag names
#    *) .git/remotes file names
#    *) git 'subcommands'
#    *) git email aliases for git-send-email
#    *) tree paths within 'ref:path/to/file' expressions

$ sed -n "/^#   GIT_COMPLETION_CHECKOUT_NO_GUESS/,+4p" /usr/share/bash-completion/completions/git
#   GIT_COMPLETION_CHECKOUT_NO_GUESS
#
#     When set to "1", do not include "DWIM" suggestions in git-checkout
#     and git-switch completion (e.g., completing "foo" when "origin/foo"
#     exists).
```

Neither of these is a manual page; the documentation for both is the comment block at the top of the file, which is worth reading once in full.

The prompt script's enabling instructions are the canonical ones: copy the file somewhere, source it from your shell's startup file, and then change `PS1` — and the numbered alternatives at step 3 are the two installation forms from earlier in this lesson, in the author's own ordering.

The dirty-state paragraph documents the asterisk and the plus, and the per-repository escape hatch, including the detail that the configuration variable defaults to true only once the environment variable is set — so the configuration cannot turn the feature on, only off.

The completion script's header lists what it completes, and the list is longer than most people realise: branch and tag names local and remote, subcommand names, the addresses in the send-email aliases file, and tree paths inside a revision expression.

And the entry for the no-guess variable states the rule precisely, with the example that makes it clear: completing `foo` when `origin/foo` exists is a suggestion, not a fact, and this is the switch that stops it.

The next lesson does all of this again in Zsh, where the completion comes from the shell rather than from Git and the prompt comes from a function called `vcs_info`.

```task
id: bsh-prompt-markers
title: Turn on the prompt's markers one at a time
goal: |
  `~/lab/environments-and-editors/prompt` holds `shop`, a clone of a bare origin with one tracked file.

  Working in Bash, source the prompt library and record what `__git_ps1` reports as the tree changes. Use `%s` as the format argument so that each file holds the branch description on its own, with no brackets around it. Write four files in the lab directory, not in the clone:

  - `clean.txt`: the description before you change anything;
  - `dirty.txt`: the description with `core.txt` modified and the dirty-state markers enabled;
  - `staged.txt`: the description once that modification is staged;
  - `untracked.txt`: the description once an untracked file exists as well and the untracked marker is enabled too.
hints:
  - 'The prompt library is one file under `/usr/lib/git-core`, and sourcing it defines one function.'
  - 'A plain `__git_ps1` prints a leading space; a format argument replaces the decoration with yours.'
  - 'Nothing but the branch name appears until an environment variable asks for more. The dirty-state variable covers both the asterisk and the plus.'
  - 'None of this works in Zsh, so run the whole thing under `bash -c`.'
checks:
  - name: Just the branch
    run: "cd /home/learner/lab/environments-and-editors/prompt && cat clean.txt"
    expect: "main"
  - name: Something changed
    run: "cd /home/learner/lab/environments-and-editors/prompt && cat dirty.txt"
    expect: "main *"
  - name: Something staged
    run: "cd /home/learner/lab/environments-and-editors/prompt && cat staged.txt"
    expect: "main +"
  - name: And something Git has never seen
    run: "cd /home/learner/lab/environments-and-editors/prompt && cat untracked.txt"
    expect: "main +%"
setup: |
  BASH_DIR=/home/learner/lab/environments-and-editors/prompt
  @include shared/bash-start.sh
solution: |
  bash -c '
  . /usr/lib/git-core/git-sh-prompt
  P=/home/learner/lab/environments-and-editors/prompt
  cd $P/shop
  echo "$(__git_ps1 "%s")" > $P/clean.txt
  printf "alpha\nbeta changed\ngamma\ndelta\n" > core.txt
  GIT_PS1_SHOWDIRTYSTATE=1
  echo "$(__git_ps1 "%s")" > $P/dirty.txt
  git add core.txt
  echo "$(__git_ps1 "%s")" > $P/staged.txt
  printf "scratch\n" > scratch.txt
  GIT_PS1_SHOWUNTRACKEDFILES=1
  echo "$(__git_ps1 "%s")" > $P/untracked.txt
  '
```

```task
id: bsh-upstream-agreement
title: Make the prompt and short status agree
goal: |
  `~/lab/environments-and-editors/updown` holds the same lab, and `shop` is level with its upstream.

  Record the upstream comparison in three forms and then the command that says the same thing in words. Use `%s` as the format argument again. Write four files in the lab directory:

  - `level.txt`: the description while the branch is level with its upstream;
  - `ahead.txt`: the description after one empty commit;
  - `verbose.txt`: the description of the same state with the counting form of the upstream setting;
  - `short.txt`: the branch line of short status at that point.
hints:
  - 'The upstream variable takes `auto`, which means read the upstream from the branch configuration.'
  - '`git commit --allow-empty` makes a commit without changing a file.'
  - 'Adding a second word to the same variable turns the single character into a count.'
  - 'Short status puts its branch line first, with the counts in brackets.'
checks:
  - name: Nothing to send, nothing to get
    run: "cd /home/learner/lab/environments-and-editors/updown && cat level.txt"
    expect: "main ="
  - name: One to send
    run: "cd /home/learner/lab/environments-and-editors/updown && cat ahead.txt"
    expect: "main >"
  - name: The same thing counted
    run: "cd /home/learner/lab/environments-and-editors/updown && cat verbose.txt"
    expect: "main|u+1"
  - name: And the same thing spelled out
    run: "cd /home/learner/lab/environments-and-editors/updown && cat short.txt"
    expect: "## main...origin/main [ahead 1]"
setup: |
  BASH_DIR=/home/learner/lab/environments-and-editors/updown
  @include shared/bash-start.sh
solution: |
  bash -c '
  . /usr/lib/git-core/git-sh-prompt
  U=/home/learner/lab/environments-and-editors/updown
  cd $U/shop
  GIT_PS1_SHOWUPSTREAM=auto
  echo "$(__git_ps1 "%s")" > $U/level.txt
  git commit -q --allow-empty -m "a local commit"
  echo "$(__git_ps1 "%s")" > $U/ahead.txt
  GIT_PS1_SHOWUPSTREAM="auto verbose"
  echo "$(__git_ps1 "%s")" > $U/verbose.txt
  git status --short --branch | head -1 > $U/short.txt
  '
```

```task
id: bsh-detached-description
title: Describe a HEAD with no branch
goal: |
  `~/lab/environments-and-editors/states` holds the same lab. The tag `v1` is an annotated tag on the first commit.

  Detach HEAD onto that tag and record how four different things describe where you are. Use `%s` as the format argument for the two prompt files. Write four files in the lab directory:

  - `prompt.txt`: the description the prompt gives with no style chosen;
  - `style.txt`: the description it gives when the style asks which ref contains the commit;
  - `status.txt`: the branch line of short status there;
  - `abbrev.txt`: what `git rev-parse --abbrev-ref HEAD` prints there.
hints:
  - 'Detaching onto a tag is `git checkout --detach` with the tag name.'
  - 'With no branch, the description is wrapped in its own parentheses, and those are part of what you record.'
  - 'The style variable is named for what it does to the description, and the value you want is the one named after a branch.'
  - 'Short status has a special branch line when there is no branch.'
checks:
  - name: The tag it is sitting on
    run: "cd /home/learner/lab/environments-and-editors/states && cat prompt.txt"
    expect: "(v1)"
  - name: The ref that contains it
    run: "cd /home/learner/lab/environments-and-editors/states && cat style.txt"
    expect: "(tags/v1^0)"
  - name: What status calls it
    run: "cd /home/learner/lab/environments-and-editors/states && cat status.txt"
    expect: "## HEAD (no branch)"
  - name: And what rev-parse calls it
    run: "cd /home/learner/lab/environments-and-editors/states && cat abbrev.txt"
    expect: "HEAD"
setup: |
  BASH_DIR=/home/learner/lab/environments-and-editors/states
  @include shared/bash-start.sh
solution: |
  bash -c '
  . /usr/lib/git-core/git-sh-prompt
  D=/home/learner/lab/environments-and-editors/states
  cd $D/shop
  git checkout -q --detach v1
  echo "$(__git_ps1 "%s")" > $D/prompt.txt
  GIT_PS1_DESCRIBE_STYLE=branch
  echo "$(__git_ps1 "%s")" > $D/style.txt
  git status --short --branch | head -1 > $D/status.txt
  git rev-parse --abbrev-ref HEAD > $D/abbrev.txt
  '
```

```task
id: bsh-ask-the-completion
title: Ask the completion what it would have offered
goal: |
  `~/lab/environments-and-editors/candidates` holds the same lab. The branch `topic` exists on the remote only.

  Source the completion script and call its function yourself, so that you can see the candidate lists without pressing Tab. Write four files in the lab directory:

  - `res.txt`: the candidates for a subcommand beginning `res`, one per line;
  - `dwim.txt`: the candidates for `git checkout top`;
  - `noguess.txt`: how many candidates the same completion offers when guessing is switched off;
  - `walk.txt`: the candidates for `git log --no-w`, one per line.
hints:
  - 'The completion script registers one function; `complete -p git` names it.'
  - 'The function reads the command line from the array `COMP_WORDS` and the index of the word being completed from `COMP_CWORD`, and leaves its answer in `COMPREPLY`.'
  - 'An array can be printed one element per line with `printf` and the `@` subscript, and counted with the length form.'
  - 'The variable that switches off guessing is named in the completion script header, near the top.'
checks:
  - name: Two commands begin that way
    run: "cd /home/learner/lab/environments-and-editors/candidates && cat res.txt"
    expect: |
      reset
      restore
  - name: A branch you do not have yet
    run: "cd /home/learner/lab/environments-and-editors/candidates && cat dwim.txt"
    expect: "topic"
  - name: Unless you ask it not to guess
    run: "cd /home/learner/lab/environments-and-editors/candidates && cat noguess.txt"
    expect: "0"
  - name: An option and its valued form
    run: "cd /home/learner/lab/environments-and-editors/candidates && cat walk.txt"
    expect: |
      --no-walk
      --no-walk=
setup: |
  BASH_DIR=/home/learner/lab/environments-and-editors/candidates
  @include shared/bash-start.sh
solution: |
  bash -c '
  . /usr/share/bash-completion/completions/git
  C=/home/learner/lab/environments-and-editors/candidates
  cd $C/shop
  comp() { COMP_WORDS=("$@"); COMP_CWORD=$(( $# - 1 )); COMPREPLY=(); __git_wrap__git_main; }
  comp git res
  printf "%s\n" "${COMPREPLY[@]}" > $C/res.txt
  comp git checkout top
  printf "%s\n" "${COMPREPLY[@]}" > $C/dwim.txt
  GIT_COMPLETION_CHECKOUT_NO_GUESS=1 comp git checkout top
  echo "${#COMPREPLY[@]}" > $C/noguess.txt
  comp git log --no-w
  printf "%s\n" "${COMPREPLY[@]}" > $C/walk.txt
  '
```

```quiz
id: bsh-two-files-two-jobs
question: "A colleague's dotfiles source only `/usr/share/bash-completion/completions/git`, and their prompt is bare. What is missing?"
options:
  - id: a
    text: "The prompt function lives in a separate file, `git-sh-prompt`, which has to be sourced as well"
    correct: true
  - id: b
    text: "Nothing is missing; `__git_ps1` needs `GIT_PS1_SHOWDIRTYSTATE` set before it prints anything"
  - id: c
    text: "The completion script defines the prompt function but only inside an interactive shell"
  - id: d
    text: "The prompt needs `PROMPT_COMMAND` set, and the completion script sets it for you"
explanation: |
  The two scripts were one file until Git 1.7.12 and are separate now: the completion script defines around eighty functions and not one of them is the prompt, while the prompt library defines exactly one. On this distribution there is a shim at `/etc/bash_completion.d/git-prompt` whose whole purpose is to source the prompt library when the completion system loads, precisely so that dotfiles written against the old arrangement keep working — but a setup that sources the completion file directly bypasses the shim. Sourcing both is the fix.
```

```quiz
id: bsh-what-dollar-means
question: "Your prompt reads `(main $)` and nothing else. What does that tell you?"
options:
  - id: a
    text: "The stash is not empty; the working tree and index are clean as far as the prompt was asked to look"
    correct: true
  - id: b
    text: "There are staged changes waiting to be committed"
  - id: c
    text: "The branch has diverged from its upstream"
  - id: d
    text: "A merge or rebase is in progress"
explanation: |
  The dollar is the stash marker, from `GIT_PS1_SHOWSTASHSTATE`. The absence of the others is weaker evidence than it looks: an asterisk or a plus only ever appears when `GIT_PS1_SHOWDIRTYSTATE` is set, and a percent only when `GIT_PS1_SHOWUNTRACKEDFILES` is, so a clean-looking prompt may just be an unconfigured one. An operation in progress would show as a vertical bar and a word after the branch name, and a divergence from upstream as a separate character again. The dollar is worth having set, because a forgotten stash is the one piece of state nothing else reminds you about.
```

```quiz
id: bsh-two-installation-forms
question: "Why does the two-argument form of `__git_ps1` assign a `PS1` that mentions a variable instead of the branch name?"
options:
  - id: a
    text: "Because that form is meant to run from `PROMPT_COMMAND`, so the branch is expanded when the prompt is printed rather than substituted once"
    correct: true
  - id: b
    text: "Because it caches the branch name, and the variable is only refreshed when you change directory"
  - id: c
    text: "Because assigning the branch directly would break the backslash escapes in the prefix and suffix"
  - id: d
    text: "Because the single-argument form is deprecated and the variable is a compatibility shim"
explanation: |
  Both forms produce the same prompt; they differ in where the work happens. The single-argument form goes inside `PS1` as a command substitution, so Bash runs it in a subshell before every prompt. The two-argument form is called from `PROMPT_COMMAND`, does its Git work in the shell itself, and then assembles a `PS1` whose branch is a variable reference — expanded a moment later when the prompt is printed. Assembling rather than substituting is also what lets it insert colour escapes, which is why `GIT_PS1_SHOWCOLORHINTS` only works in that form.
```

```quiz
id: bsh-dwim-candidate
question: "In a clone with no local branch called `topic` but a remote-tracking `origin/topic`, completion offers `topic` after `git checkout top`. What is it offering?"
options:
  - id: a
    text: "A guess: `git checkout topic` would create a local branch from the remote-tracking one, and `GIT_COMPLETION_CHECKOUT_NO_GUESS` removes such suggestions"
    correct: true
  - id: b
    text: "The remote-tracking ref under a shortened name, which checking out would detach HEAD"
  - id: c
    text: "A stale entry from the completion cache, refreshed by the next fetch"
  - id: d
    text: "Nothing special; `topic` is a local branch that `git branch` does not list"
explanation: |
  The candidate list for `checkout` has two groups: the refs that exist, and the names that would be created if you asked for them. The second group is the completion mirroring `git checkout`'s own guessing — give it a name that matches exactly one remote-tracking branch and it creates a local branch set up to track it. Useful until the day a typo matches something on the remote and you acquire a branch you did not mean to, which is what the no-guess variable exists for. The completion script's own header documents it with that example.
```
