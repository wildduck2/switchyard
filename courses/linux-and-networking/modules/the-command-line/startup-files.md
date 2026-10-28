---
id: startup-files
title: Startup files
summary: "Every alias, prompt and `PATH` entry in your terminal was set by a file Bash read when it started. See which files a login shell and an interactive shell read, how Ubuntu's files hand on to each other, why a new `~/.bash_profile` can make your aliases vanish, and where your own settings belong: `PATH` in `~/.profile`, aliases and functions in `~/.bash_aliases`."
minutes: 35
objectives:
  - Tell a login shell from an interactive one with `shopt login_shell` and `$-`, and say which startup files each reads
  - Follow how Ubuntu's files hand on to each other, from `/etc/profile` and `~/.profile` to `/etc/bash.bashrc`, `/etc/profile.d`, `~/.bashrc` and `~/.bash_aliases`
  - Explain why a `~/.bash_profile` or `~/.bash_login` hides `~/.profile`, and when `~/.bash_logout` runs
  - Put each setting where it belongs, environment variables such as `PATH` in `~/.profile`, aliases and functions in `~/.bashrc` or `~/.bash_aliases`
  - Load a change into the running shell with `source`, and start a shell without the files with `--norc` and `--noprofile`
sources:
  - title: "Bash Reference Manual: Bash Startup Files"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html
  - title: "Bash Reference Manual: What is an Interactive Shell?"
    url: https://www.gnu.org/software/bash/manual/html_node/What-is-an-Interactive-Shell_003f.html
  - title: "Bash Reference Manual: Shell Functions"
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Functions.html
  - title: "Bash Reference Manual: Bourne Shell Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
resources:
  - title: "Greg's Wiki: DotFiles"
    url: https://mywiki.wooledge.org/DotFiles
    kind: article
    note: "Which file each shell reads, and a sound way to split your settings between them."
  - title: "ArchWiki: Bash, configuration files"
    url: https://wiki.archlinux.org/title/Bash#Configuration_files
    kind: guide
    note: "The same files on Arch Linux, with what each is for, and how its defaults differ from Ubuntu's."
---

## Two questions about every shell

The prompt, the colours of `ls`, the `ll` alias and the directories in `PATH` are not built into Bash. A file set each of them, and which files a shell reads when it starts depends on two things about it.

- A **login shell** is the first shell of a session: the one you get when you log in on a console or with `ssh`. This course's terminal starts Bash as `bash -l`, which asks for a login shell.
- An **interactive shell** reads the commands you type, and shows a prompt. A shell that runs a script, or one command given with `-c`, is not interactive.

`shopt login_shell` answers the first question. The second is in `$-`, which holds the shell's single-letter options: an `i` among them means interactive:

```console runnable
$ mkdir -p ~/lab/the-command-line/startup-files

$ cd ~/lab/the-command-line/startup-files

$ shopt login_shell
login_shell         	on

$ echo $-
himBHs
```

The terminal's shell is both. `bash -c` starts a shell that runs one command and is neither, and `-l` makes it a login shell that still is not interactive:

```console runnable
$ bash -c 'shopt login_shell; echo $-'
login_shell         	off
hBc

$ bash -lc 'shopt login_shell; echo $-'
login_shell         	on
hBc
```

A `bash` typed at the prompt is the fourth kind, interactive but not a login shell. On many systems a login shell's name starts with a dash, so `echo $0` prints `-bash`. That is a convention of the program that starts it, `login` or `sshd`, and here `$0` says only `/usr/bin/bash`. `shopt login_shell` is the test that always works.

## Which files each kind reads

| Shell | Reads when it starts | Reads when it exits |
| --- | --- | --- |
| Login, interactive or not | `/etc/profile`, then the first that exists of `~/.bash_profile`, `~/.bash_login` and `~/.profile` | `~/.bash_logout` |
| Interactive, not a login shell | `/etc/bash.bashrc`, then `~/.bashrc` | nothing |
| Neither: a script, `bash -c` | nothing, unless the variable `BASH_ENV` names a file | nothing |

Two things in the table surprise people. Bash itself never reads `~/.bashrc` for a login shell, and of the three files in the first row it reads one only: the first it finds. The files starting with `/etc` are the system's, for every user; the ones in `~` are yours.

You can watch Bash read them. `-x` traces every command a shell runs, as in the Expansions lesson, `PS4` is the text the trace puts before each line, and `$BASH_SOURCE` there is the file the command came from. This starts an interactive shell, `-i`, that traces and then runs `exit`, and keeps one line for each file Bash read itself:

```console runnable
$ PS4='+ $BASH_SOURCE: ' bash -ixc exit 2>&1 | grep -oE '^\+ /[^:]*' | uniq
+ /etc/bash.bashrc
+ /home/learner/.bashrc

$ PS4='+ $BASH_SOURCE: ' bash -lixc exit 2>&1 | grep -oE '^\+ /[^:]*' | uniq
+ /etc/profile
+ /home/learner/.profile
```

The second command added `-l`, and the login shell read `/etc/profile` and `~/.profile`, as the table says, and not the two `bashrc` files. Yet the terminal, a login shell, has the aliases that `~/.bashrc` sets. The files read each other. A file runs another with `.`, which Bash also calls `source`: it runs the other file's commands in the same shell, as if they were typed there. The trace shows each such line:

```console runnable
$ PS4='+ $BASH_SOURCE: ' bash -lixc exit 2>&1 | grep -E '^\+ [^:]*: \. '
+ /etc/profile: . /etc/bash.bashrc
+ /etc/profile: . /etc/profile.d/01-locale-fix.sh
+ /etc/profile: . /etc/profile.d/70-systemd-shell-extra.sh
+ /etc/profile: . /etc/profile.d/80-systemd-osc-context.sh
+ /etc/profile: . /etc/profile.d/bash_completion.sh
+ /etc/profile: . /etc/profile.d/gawk.sh
+ /etc/profile: . /etc/profile.d/switchyard.sh
+ /home/learner/.profile: . /home/learner/.bashrc
```

So on Ubuntu a login shell reads them all, in this order:

1. `/etc/profile`, which reads `/etc/bash.bashrc` when the shell is interactive, and then every `.sh` file in `/etc/profile.d`. Packages put their own scripts there: systemd, bash-completion, gawk, and the sandbox's `switchyard.sh`, which prints the line the terminal opens on.
2. `~/.profile`, which reads `~/.bashrc` when the shell is Bash.
3. `~/.bashrc`, which reads `~/.bash_aliases` when that file exists.

`~/.profile` is short enough to read whole. Lines starting with `#` are comments:

```console runnable
$ cat ~/.profile
# ~/.profile: executed by the command interpreter for login shells.
# This file is not read by bash(1), if ~/.bash_profile or ~/.bash_login
# exists.
# see /usr/share/doc/bash/examples/startup-files for examples.
# the files are located in the bash-doc package.

# the default umask is set in /etc/profile; for setting the umask
# for ssh logins, install and configure the libpam-umask package.
#umask 022

# if running bash
if [ -n "$BASH_VERSION" ]; then
    # include .bashrc if it exists
    if [ -f "$HOME/.bashrc" ]; then
	. "$HOME/.bashrc"
    fi
fi

# set PATH so it includes user's private bin if it exists
if [ -d "$HOME/bin" ] ; then
    PATH="$HOME/bin:$PATH"
fi

# set PATH so it includes user's private bin if it exists
if [ -d "$HOME/.local/bin" ] ; then
    PATH="$HOME/.local/bin:$PATH"
fi
```

`~/.profile` is read by other shells too, such as `sh`, which is why it checks `$BASH_VERSION` before reading a Bash file. Then it puts `~/bin` and `~/.local/bin` at the front of `PATH`, if you have made them. `~/.bashrc` is longer. These two parts of it matter here:

```console runnable
$ sed -n '5,9p;99,106p' ~/.bashrc
# If not running interactively, don't do anything
case $- in
    *i*) ;;
      *) return;;
esac
# Alias definitions.
# You may want to put all your additions into a separate file like
# ~/.bash_aliases, instead of adding them here directly.
# See /usr/share/doc/bash-doc/examples in the bash-doc package.

if [ -f ~/.bash_aliases ]; then
    . ~/.bash_aliases
fi
```

The first is a guard: when `$-` holds no `i`, `return` stops reading the file there, so a shell that is not interactive gets none of it. The second reads `~/.bash_aliases`, a file Ubuntu leaves for your own additions. The rest of `~/.bashrc` sets the history options from the History lesson, the prompt, and the colour aliases.

### Watching it happen

Put a line at the end of three of your files that says when the file runs. `>>` adds to the end of a file, where `>` would replace it:

```console runnable
$ echo 'echo "reading ~/.bashrc"' >> ~/.bashrc

$ echo 'echo "reading ~/.profile"' >> ~/.profile

$ echo 'echo "bye from ~/.bash_logout"' >> ~/.bash_logout

$ tail -n 2 ~/.bashrc ~/.profile ~/.bash_logout
==> /home/learner/.bashrc <==
fi
echo "reading ~/.bashrc"

==> /home/learner/.profile <==
fi
echo "reading ~/.profile"

==> /home/learner/.bash_logout <==
fi
echo "bye from ~/.bash_logout"
```

Now start shells of each kind inside this one. `bash -l` is a login shell, and `exit` leaves it:

```console runnable
$ bash -l
reading ~/.bashrc
reading ~/.profile

$ shopt login_shell
login_shell         	on

$ exit
logout
bye from ~/.bash_logout
```

`~/.bashrc` printed first: `~/.profile` reads it near its top, and its own line comes at its end. When the login shell exited it said `logout` and ran `~/.bash_logout`. A shell that is not a login shell reads `~/.bashrc` only, and nothing when it exits:

```console runnable
$ bash
reading ~/.bashrc

$ shopt login_shell
login_shell         	off

$ exit
exit
```

A shell that is not interactive reads no `bashrc` at all. With `-l` it reads `~/.profile`, which reads `~/.bashrc`, and the guard at its top returns before the line at its end:

```console runnable
$ bash -c 'echo hi'
hi

$ bash -lc 'echo hi'
reading ~/.profile
hi
```

### A `~/.bash_profile` hides `~/.profile`

A login shell reads only the first of `~/.bash_profile`, `~/.bash_login` and `~/.profile` that exists. Ubuntu ships only `~/.profile`, but guides written for other systems often say to create a `~/.bash_profile`. Make an empty one and log in again:

```console runnable
$ touch ~/.bash_profile

$ bash -l

$ type ll
ll is aliased to `ls -la'

$ exit
logout
bye from ~/.bash_logout

$ rm ~/.bash_profile
```

Neither line printed: `~/.profile` was not read, and so neither was `~/.bashrc`. `ll` still existed, but as `ls -la`, not the `ls -alF` you get in the terminal. That definition came from `/etc/profile.d/switchyard.sh`, which `/etc/profile` still read. A `~/.bash_profile` that should keep Ubuntu's setup has to read `~/.profile` itself, with a line such as `[ -f ~/.profile ] && . ~/.profile`.

`/etc/skel` holds the files a new account starts with. Copying them back undoes the lines added above, and any other change you made to the three files:

```console runnable
$ ls -A /etc/skel
.bash_logout  .bashrc  .profile

$ cp /etc/skel/.bashrc /etc/skel/.profile /etc/skel/.bash_logout ~

$ tail -n 1 ~/.bashrc
fi
```

### The last definition wins

The two `ll`s show that files can set the same thing more than once. Each definition replaces the one before it, so the file read last decides:

```console runnable
$ grep -n 'alias ll' /etc/profile.d/*.sh ~/.bashrc
/etc/profile.d/switchyard.sh:6:alias ll='ls -la'
/home/learner/.bashrc:91:alias ll='ls -alF'

$ type ll
ll is aliased to `ls -alF'
```

The system's files run first, so your own `~/.bashrc` can override anything they set.

## What goes where

What a shell sets is not all passed on. When a shell starts a program, including another shell, the program gets a copy of the **environment**: the variables that were exported with `export`. Aliases, functions and variables that were not exported stay in the shell that made them:

```console runnable
$ alias hi='echo hi there'

$ x=1

$ export y=2

$ bash -c 'echo "x=[$x] y=[$y]"'
x=[] y=[2]

$ bash

$ type hi
bash: type: hi: not found

$ echo "x=[$x] y=[$y]"
x=[] y=[2]

$ exit
exit

$ unalias hi
```

The new shell had `y`, which was exported, and neither `x` nor the alias. That decides where each setting belongs:

- **Environment variables**, such as `PATH`, go in `~/.profile`. It runs once, in the login shell, and every program and shell started after it inherits them. `PATH` is exported already, so a line that changes it needs no `export`; a new variable that programs should see does, such as `export EDITOR=nano`. The Variables and the environment lesson in [[scripting-basics]] goes further.
- **Aliases, functions, shell options and the prompt** go in `~/.bashrc`, which every interactive shell reads, since they are not inherited. On Ubuntu, put your own in `~/.bash_aliases`: `~/.bashrc` reads it, and the system's file stays as it was shipped, easy to compare with `/etc/skel` or to copy back.
- **Clean-up when you leave** goes in `~/.bash_logout`. Ubuntu's clears the screen when the session's first shell, the one where `$SHLVL` is 1, exits.
- **Settings for every user** go in a new file in `/etc/profile.d`, which needs `sudo`. `/etc/profile` and `/etc/bash.bashrc` belong to their packages, which may update them.

A `PATH` line in `~/.bashrc` runs in every interactive shell, and each one is started with the `PATH` of the one before, so the same directory goes in again each time:

```console runnable
$ echo 'PATH="$HOME/tools:$PATH"' >> ~/.bashrc

$ bash

$ bash

$ echo $PATH
/home/learner/tools:/home/learner/tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

$ exit
exit

$ exit
exit

$ echo $PATH
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

$ cp /etc/skel/.bashrc ~
```

Two shells deep, `/home/learner/tools` was in `PATH` twice. Back in the terminal's own shell, which read `~/.bashrc` before the line was there, `PATH` was as it started. The `cp` put the file back.

## Loading a change

Editing a startup file changes nothing in the shells already running: each read its files once, when it started. Add an alias to `~/.bash_aliases`, and the terminal does not know it:

```console runnable
$ echo "alias lt='ls -lt'" >> ~/.bash_aliases

$ lt
bash: lt: command not found

$ source ~/.bash_aliases

$ type lt
lt is aliased to `ls -lt'

$ lt
total 0
```

`source` runs the file's commands in this shell, so the alias is defined here now. `lt` lists the folder newest first, and the folder is empty. Every terminal you open from now on reads it by itself. `source ~/.bashrc` works too, and runs the whole file again, which is harmless for aliases and doubles a `PATH` line, as above. A new terminal is the clean test of a change.

A function goes in the same file. This one makes a folder, with any missing parents, and moves into it:

```console runnable
$ echo 'mkcd() { mkdir -p "$1" && cd "$1"; }' >> ~/.bash_aliases

$ cat ~/.bash_aliases
alias lt='ls -lt'
mkcd() { mkdir -p "$1" && cd "$1"; }

$ . ~/.bash_aliases

$ mkcd new/deep

$ pwd
/home/learner/lab/the-command-line/startup-files/new/deep

$ cd ~/lab/the-command-line/startup-files

$ type -t mkcd
function

$ declare -f mkcd
mkcd () 
{ 
    mkdir -p "$1" && cd "$1"
}
```

`.` is the short name for `source`. `$1` is the function's first argument, and `&&` runs `cd` only if `mkdir` worked. A function, not an alias, because an alias only replaces text at the start of a line, and `mkcd` needs its argument in two places. `mkcd` could change this shell's folder because a function runs in the shell itself; a script in `PATH` would run as a program of its own, and change only its own folder. `declare -f` prints a function's definition, and `declare -F` the names of them all.

### When a startup file is broken

A mistake in `~/.bashrc`, a command that hangs or an `exit`, breaks every terminal you open. Bash can start without the files: `--norc` skips `/etc/bash.bashrc` and `~/.bashrc`, and `--noprofile` skips `/etc/profile` and the user's login file:

```console runnable
$ bash --norc

$ type ll
bash: type: ll: not found

$ echo "$PS1"
\s-\v\$ 

$ exit
exit
```

With no file read, there was no alias, and the prompt was Bash's own, `\s-\v\$ `, shown as `bash-5.3$`: the shell's name, its version and a `$`. From a shell like that you can fix the file, or copy Ubuntu's back from `/etc/skel`.

### zsh's files

`ls -A ~` shows more dotfiles than these:

```console runnable
$ ls -A ~
.bash_aliases  .bash_logout  .cache      .lesshst  .oh-my-zsh          .profile                   .zcompdump-node1-5.9      .zprofile     .zshenv  lab
.bash_history  .bashrc       .hushlogin  .local    .openvscode-server  .sudo_as_admin_successful  .zcompdump-node1-5.9.zwc  .zsh_history  .zshrc

$ getent passwd learner
learner:x:1000:1000::/home/learner:/usr/bin/zsh
```

The last field of an account's line in `/etc/passwd` is its login shell, and this account's is `zsh`, another shell, with startup files of its own: `~/.zshenv`, `~/.zprofile` and `~/.zshrc`, and Oh My Zsh's folder. This course's terminal starts Bash instead, and Bash never reads them.

```quiz
id: startup-kinds
question: "In the terminal you type  bash  to start a second shell. Which startup files does it read?"
options:
  - text: "/etc/bash.bashrc and ~/.bashrc, which reads ~/.bash_aliases"
    correct: true
  - "/etc/profile and ~/.profile, which reads ~/.bashrc"
  - "None: only the first shell of a session reads startup files"
  - "All of them again, in the same order as the terminal's shell"
explanation: "A bash typed at a prompt is interactive but not a login shell, so Bash reads /etc/bash.bashrc and ~/.bashrc. The profile files are for login shells, such as the terminal's own bash -l."
```

```quiz
id: startup-profile
question: "Following a guide, you create ~/.bash_profile holding one line,  export EDITOR=nano . What changes in your next login shell?"
options:
  - text: "EDITOR is set, but ~/.profile is no longer read, and with it ~/.bashrc, so your aliases and prompt from ~/.bashrc are gone"
    correct: true
  - "EDITOR is set and nothing else changes, since Bash reads all three files"
  - "Nothing: Ubuntu's Bash reads only ~/.profile"
  - "EDITOR is set only in shells you start with bash, not in the login shell"
explanation: "A login shell reads only the first of ~/.bash_profile, ~/.bash_login and ~/.profile that exists. ~/.profile was what read ~/.bashrc; the new file has to read it itself, with [ -f ~/.profile ] && . ~/.profile."
```

```quiz
id: startup-where
question: "You want ~/tools in PATH, ahead of the system's directories, in every shell and every program. Where does  PATH=\"$HOME/tools:$PATH\"  go?"
options:
  - text: "~/.profile: the login shell runs it once, and everything started after inherits PATH"
    correct: true
  - "~/.bashrc: every interactive shell reads it, so it is never missed"
  - "~/.bash_logout, so it is ready for the next login"
  - "/etc/bash.bashrc, since PATH is a system setting"
explanation: "PATH is exported, so programs and shells inherit it from the login shell. In ~/.bashrc the line runs again in every shell started from another, and ~/tools goes into PATH once more each time."
```

```mistakes
- **Creating `~/.bash_profile` on Ubuntu.** It hides `~/.profile`, and with it `~/.bashrc`. Delete it, or make it read `~/.profile` with `[ -f ~/.profile ] && . ~/.profile`.
- **Changing `PATH` in `~/.bashrc`.** Every shell started from another adds the directory again. Change it in `~/.profile`.
- **Defining aliases and functions in `~/.profile`.** They exist in the login shell only, since they are not inherited; a `bash` started from it has none of them. Define them in `~/.bashrc` or `~/.bash_aliases`.
- **Expecting an edit to reach the open terminal.** A shell reads its files when it starts. Run `source` on the file, or open a new terminal.
- **Putting your settings in `/etc/profile` or `/etc/bash.bashrc`.** They apply to every user and belong to their packages. Use your own files, or a new file in `/etc/profile.d` for every user.
- **Leaving a broken `~/.bashrc` in place.** Start `bash --norc` and fix it, or copy Ubuntu's back from `/etc/skel`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. They change your own startup files, and the checks read those files.

```task
id: startup-today
title: An alias for today's date
goal: |
  Add an alias `today` to `~/.bash_aliases` that runs `date +%F`, which prints the date as year, month and day, such as `2026-10-28`. Load it into your terminal and try it.
setup: |
  mkdir -p /home/learner/lab/the-command-line/startup-files
hints:
  - '`>>` adds a line to the end of a file. Put the line in double quotes, since the alias needs single quotes inside it.'
  - '`source ~/.bash_aliases` loads it into the terminal.'
checks:
  - name: ~/.bash_aliases defines today, and it prints the date
    run: bash -c 'shopt -s expand_aliases; . ~/.bash_aliases >/dev/null 2>&1; type -t today; eval today' 2>&1
    match: 'alias\n\d{4}-\d{2}-\d{2}'
solution: |
  echo "alias today='date +%F'" >> ~/.bash_aliases
  source ~/.bash_aliases
  today
```

```task
id: startup-bak
title: A function that keeps a copy
goal: |
  Add a function `bak` to `~/.bash_aliases` that copies the file it is given to the same name with `.bak` added: `bak 'my notes.txt'` makes `my notes.txt.bak`. It must work for names with spaces. Load it, and try it on `my notes.txt` in `~/lab/the-command-line/startup-files`.
setup: |
  mkdir -p /home/learner/lab/the-command-line/startup-files
  printf 'first draft\n' > '/home/learner/lab/the-command-line/startup-files/my notes.txt'
hints:
  - 'A function: `bak() { ...; }`. Inside it, `$1` is the name it was given.'
  - 'Quote `"$1"`, or a name with a space reaches `cp` as two words. `"$1.bak"` adds the ending.'
checks:
  - name: bak copies a file, a name with a space included
    run: d=$(mktemp -d) && cd "$d" && printf 'first draft\n' > 'my notes.txt' && bash -c '. ~/.bash_aliases >/dev/null 2>&1; type -t bak; bak "my notes.txt"; ls; cat "my notes.txt.bak"' 2>&1; rm -rf "$d"
    expect: |
      function
      my notes.txt
      my notes.txt.bak
      first draft
solution: |
  echo 'bak() { cp -- "$1" "$1.bak"; }' >> ~/.bash_aliases
  source ~/.bash_aliases
  cd ~/lab/the-command-line/startup-files
  bak 'my notes.txt'
  ls
```

```task
id: startup-path
title: Your own directory in PATH
goal: |
  `~/lab/the-command-line/startup-files/bin` holds a program, `sayhi`. Change `~/.profile` so that every login puts that directory at the front of `PATH`, ahead of `/usr/bin`. Then start a login shell, with `bash -l` or `bash -lc sayhi`, and run `sayhi` by name.
setup: |
  mkdir -p /home/learner/lab/the-command-line/startup-files/bin
  printf '#!/bin/sh\necho "hi from startup-files/bin"\n' > /home/learner/lab/the-command-line/startup-files/bin/sayhi
  chmod +x /home/learner/lab/the-command-line/startup-files/bin/sayhi
hints:
  - 'Copy the shape of the `PATH` lines already at the end of `~/.profile`: the new directory, a `:`, then `$PATH`.'
  - 'Single quotes around the line keep `$HOME` and `$PATH` for `~/.profile` to expand when it runs.'
  - 'Not `~/.bashrc`: a shell that is not interactive stops at its guard, and every nested shell would add the directory again.'
checks:
  - name: ~/.profile puts the directory ahead of /usr/bin
    run: bash -c '. ~/.profile >/dev/null 2>&1; echo "$PATH" | tr ":" "\n" | grep -x -m 1 -e /home/learner/lab/the-command-line/startup-files/bin -e /usr/bin' 2>&1
    expect: /home/learner/lab/the-command-line/startup-files/bin
solution: |
  echo 'PATH="$HOME/lab/the-command-line/startup-files/bin:$PATH"' >> ~/.profile
  bash -lc sayhi
```
