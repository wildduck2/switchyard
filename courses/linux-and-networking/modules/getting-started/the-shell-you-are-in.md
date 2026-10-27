---
id: the-shell-you-are-in
title: The shell you are in
summary: "Find out which shell is reading your commands with echo $0 and ps -p $$, and why $SHELL can name a different one. Start sh, zsh and a second Bash inside your Bash, follow the chain of processes with ps, try a restricted shell, and read every part of the prompt, including the # a root shell shows."
minutes: 30
objectives:
  - Tell which shell is running with `echo $0` and `ps -p $$`, and what `$SHELL` names instead
  - List the login shells a machine allows from `/etc/shells`
  - Start one shell inside another, follow the chain with `ps -o pid,ppid,tty,comm`, and leave it with `exit`
  - Tell a login shell from one you started, and read `$SHLVL`
  - Say what a restricted shell such as `rbash` refuses
  - Read the user, host, directory and `$` or `#` in the prompt, and the `PS1` template behind them
sources:
  - title: "LPIC-1 objective 103.1: Work on the command line"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "GNU Bash manual: Bash Variables"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html
  - title: "GNU Bash manual: Special Parameters"
    url: https://www.gnu.org/software/bash/manual/html_node/Special-Parameters.html
  - title: "GNU Bash manual: The Restricted Shell"
    url: https://www.gnu.org/software/bash/manual/html_node/The-Restricted-Shell.html
  - title: "GNU Bash manual: Controlling the Prompt"
    url: https://www.gnu.org/software/bash/manual/html_node/Controlling-the-Prompt.html
  - title: "shells(5)"
    url: https://man7.org/linux/man-pages/man5/shells.5.html
  - title: "dash(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/dash.1.html
resources:
  - title: "Zsh manual: Invocation"
    url: https://zsh.sourceforge.io/Doc/Release/Invocation.html
    kind: reference
    note: "How zsh starts, which files it reads, and its restricted mode, rzsh."
  - title: "Ubuntu wiki: DashAsBinSh"
    url: https://wiki.ubuntu.com/DashAsBinSh
    kind: article
    note: "Why /bin/sh is dash on Ubuntu and Debian, and the Bash habits that break in it."
  - title: "Bash Prompt HOWTO"
    url: https://tldp.org/HOWTO/Bash-Prompt-HOWTO/
    kind: guide
    note: "An old but thorough tour of PS1, its escapes and its colours."
---

## Which shell is reading this?

A Linux machine usually has several shells, and the one reading your commands is not always the one you expect. Three questions tell them apart. Make this lesson's directory and ask them:

```console runnable
$ mkdir -p ~/lab/getting-started/the-shell-you-are-in

$ cd ~/lab/getting-started/the-shell-you-are-in

$ echo $0
/usr/bin/bash

$ echo $SHELL
/usr/bin/zsh

$ echo $$
15560

$ ps -p $$
    PID TTY          TIME CMD
  15560 pts/0    00:00:00 bash
```

`echo` prints its arguments. Before it runs, the shell replaces each word that starts with `$` by a value, so `echo` receives the value, not the name:

- **`$0`** is the name the running shell was started with, **`/usr/bin/bash`**. This is the most direct answer to *which shell is this?*
- **`$SHELL`** is **`/usr/bin/zsh`**, which is not the shell you are in. The [Bash manual](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html) says what it is: "the full pathname to the shell is kept in this environment variable", and if it "is not set when the shell starts, Bash assigns to it the full pathname of the current user's login shell". It names the shell your account logs in with, not the one running now.
- **`$$`** is the process ID of the running shell, **`15560`** here. Every running program has one, and yours will differ.

`ps -p $$` describes that one process. The shell turns `$$` into `15560` first, so `ps` is asked about process 15560. Its columns are **`PID`**, the process ID; **`TTY`**, the terminal, `pts/0` as in the last lesson; **`TIME`**, how much processor time it has used, **`00:00:00`** because a shell waiting for you uses almost none; and **`CMD`**, the program, **`bash`**.

So you are in Bash, though your account's shell is zsh. Where the account's shell comes from:

```console runnable
$ getent passwd learner
learner:x:1000:1000::/home/learner:/usr/bin/zsh
```

`getent passwd learner` prints your account's line from the system's user database, seven fields separated by colons: the name **`learner`**, an **`x`** where a password once was, the user ID **`1000`**, the group ID **`1000`**, an empty description, the home directory **`/home/learner`** and the login shell **`/usr/bin/zsh`**. The last field is what `$SHELL` reports. [[users-and-permissions]] reads this file in full.

This sandbox serves other courses too, which use zsh, so that is the account's shell. This course's terminal starts Bash instead, because Bash is the shell LPI's objectives assume and the one you will meet on servers. Whenever `$SHELL` and `$0` disagree, `$0` and `ps` tell you what is running.

```quiz
id: shell-which-one
question: echo $0 prints /usr/bin/bash and echo $SHELL prints /usr/bin/zsh. Which shell is reading your commands?
options:
  - text: Bash
    correct: true
  - zsh
  - Both, one inside the other
  - Neither; the terminal reads them
explain: $0 names the running shell. $SHELL names the account's login shell, which Bash fills in from the user database when the variable is not set.
```

## The shells this machine has

```console runnable
$ cat /etc/shells
# /etc/shells: valid login shells
/bin/sh
/usr/bin/sh
/bin/bash
/usr/bin/bash
/bin/rbash
/usr/bin/rbash
/usr/bin/dash
/bin/zsh
/usr/bin/zsh
/usr/bin/screen
/usr/bin/tmux

$ ls -l /usr/bin/bash /usr/bin/rbash /usr/bin/sh /usr/bin/dash /usr/bin/zsh /usr/bin/zsh5 /usr/bin/rzsh
-rwxr-xr-x 1 root root 1609176 Feb 13  2026 /usr/bin/bash
-rwxr-xr-x 1 root root  133864 Feb  2  2026 /usr/bin/dash
lrwxrwxrwx 1 root root       4 Feb 13  2026 /usr/bin/rbash -> bash
lrwxrwxrwx 1 root root       3 Feb  2  2026 /usr/bin/rzsh -> zsh
lrwxrwxrwx 1 root root       4 Feb  2  2026 /usr/bin/sh -> dash
-rwxr-xr-x 1 root root  944104 Feb  2  2026 /usr/bin/zsh
-rwxr-xr-x 1 root root     852 May 16  2025 /usr/bin/zsh5
```

**`/etc/shells`** lists the programs an account may have as its login shell. The first line is a comment, which starts with `#`; each other line is a full path. Most shells appear twice, under `/bin` and `/usr/bin`, because `/bin` is a link to `/usr/bin` and the file lists both spellings. **`screen`** and **`tmux`** are not shells but terminal multiplexers; they are listed so an account can log straight into one. [[editors-and-terminals]] uses both. Tools that change an account's shell refuse a program not on this list, which [shells(5)](https://man7.org/linux/man-pages/man5/shells.5.html) describes.

`ls -l` lists the shells' files, sorted by name. The first letter, `-` or `l`, is an ordinary file or a link, and the number before the date is the size in bytes:

- **`bash`** is a program of 1,609,176 bytes, about 1.6 MB.
- **`dash`** is a much smaller shell, 133,864 bytes. It does what the POSIX standard requires of a shell and little more, which makes it quick to start.
- **`rbash -> bash`** is a link: the same program, which behaves as a *restricted* shell when started under that name. This lesson tries it below.
- **`rzsh -> zsh`** is zsh's restricted mode in the same way.
- **`sh -> dash`**: on Ubuntu and Debian, `sh`, the name scripts ask for, is dash, not Bash. On some other distributions it is Bash.
- **`zsh`** is the Z shell, 944,104 bytes.
- **`zsh5`** is only 852 bytes: a short script Debian keeps so an account whose shell still says `zsh5`, an old name, keeps working, while it prints a warning to switch to `/bin/zsh`.

```console runnable
$ echo $BASH_VERSION
5.3.9(1)-release

$ shopt login_shell
login_shell         	on

$ echo $SHLVL
1
```

Bash sets a few variables only it has. **`$BASH_VERSION`** is **`5.3.9(1)-release`**, the version `bash --version` printed in the last lesson; in another shell the variable is empty.

`shopt` shows and sets Bash's options. **`login_shell`** is a read-only one, and **`on`** says this Bash was started as a *login shell*, the first shell of a session, which reads the system's and your account's login files before its first prompt. The terminal starts it that way. [[the-command-line]] reads those files.

**`$SHLVL`**, the shell level, is **`1`**: this is the first Bash in the chain. Each Bash started inside another adds one.

## A shell inside a shell

A shell is a program like any other, so you can start one from another. Start `sh`:

```console runnable
$ sh

$ echo $0
sh

$ echo $$
15707

$ echo $SHLVL
1

$ ps -o pid,ppid,tty,comm
    PID    PPID TT       COMMAND
  15560       0 pts/0    bash
  15707   15560 pts/0    sh
  15719   15707 pts/0    ps

$ exit

$ echo $0
/usr/bin/bash
```

After `sh` the prompt is a bare **`$ `**. Bash is still running, waiting, and dash, the program `sh` names, now reads what you type. Its prompt is simpler because dash does not read Bash's prompt settings.

- **`echo $0`** prints **`sh`**, the name it was started with.
- **`echo $$`** prints **`15707`**, a new process with its own ID.
- **`echo $SHLVL`** still prints **`1`**. dash does not count levels; it only passes on the value it was given.

`ps -o pid,ppid,tty,comm` adds the **`PPID`** column, the *parent's* process ID: the process that started this one. Read the three rows from the bottom up. **`ps`**, process 15719, was started by 15707, which is **`sh`**; `sh` was started by 15560, which is your **`bash`**; and Bash's parent is **`0`**. The sandbox started your terminal's Bash from outside the node, through Docker, and a process whose parent the node cannot see shows 0. Every other process has a parent you can find, and [[processes]] follows the whole tree.

`exit` ends the shell you are in. Dash ends, the Bash that waited for it reads the next line, and its prompt comes back. **`echo $0`** proves it: **`/usr/bin/bash`** again.

Zsh is installed too:

```console runnable
$ zsh

$ echo $0
zsh

$ echo $ZSH_VERSION
5.9

$ exit
```

Zsh draws its own prompt from its own settings: here **`➜ learner@node1:~/lab/getting-started/the-shell-you-are-in$`**, made to look like Bash's with an arrow in front, so the arrow is how you tell them apart. **`$0`** is **`zsh`**, and **`$ZSH_VERSION`**, zsh's own variable, is **`5.9`**. `exit` takes you back to Bash.

A Bash inside your Bash is harder to notice:

```console runnable
$ bash

$ echo $SHLVL
2

$ shopt login_shell
login_shell         	off

$ ps -o pid,ppid,tty,comm
    PID    PPID TT       COMMAND
  15560       0 pts/0    bash
  15790   15560 pts/0    bash
  15798   15790 pts/0    ps

$ exit
exit

$ echo $SHLVL
1
```

The prompt after `bash` is exactly the one before it. Only the details show the second shell:

- **`$SHLVL`** is **`2`**: a Bash inside a Bash.
- **`login_shell`** is **`off`**: you started this one by typing `bash`, so it is not the first shell of a session and did not read the login files. It still read your `~/.bashrc`, which is where the prompt comes from.
- `ps` lists two **`bash`** processes. The new one, **`15790`**, has your first Bash, **`15560`**, as its parent.

`exit` leaves it; Bash prints **`exit`** as it goes, and **`$SHLVL`** is **`1`** again. When you lose track of how deep you are, `echo $SHLVL` and `ps` tell you.

`exit` in the first shell, the one the terminal started, ends the session itself. The terminal then says the shell exited and waits for **Enter** to start a new one, which begins in your home directory with nothing of the old shell's state.

```quiz
id: shell-level-two
question: Your prompt looks as usual, but echo $SHLVL prints 2. What has happened?
options:
  - The terminal opened a second window
  - text: You are in a Bash started from another Bash, so exit returns to the first one
    correct: true
  - You are root
  - The shell is restricted
explain: Each Bash started inside a Bash adds one to SHLVL. The prompt comes from the same ~/.bashrc, so it does not change.
```

## A restricted shell

`rbash` is Bash with a set of rules applied:

```console runnable
$ rbash

$ cd /
rbash: cd: restricted

$ /usr/bin/ls
rbash: /usr/bin/ls: restricted: cannot specify `/' in command names

$ echo $0
rbash

$ exit
exit
```

Started under the name `rbash`, Bash refuses things an ordinary shell allows. **`rbash: cd: restricted`** means it will not change directory at all. **``restricted: cannot specify `/' in command names``** means it runs only programs it finds through `PATH`, never one named by a path. The [manual's list](https://www.gnu.org/software/bash/manual/html_node/The-Restricted-Shell.html) has more: it will not change `PATH` or `SHELL`, or redirect output into a file with `>`, among others.

A restricted shell is meant for an account that should run only a few chosen programs. It is not much of a wall by itself: if any program it may run can start an ordinary shell, the rules are gone. The Bash manual says so and points to *containers* and similar tools for real isolation, which [[isolation-from-scratch]] builds. `rzsh` is zsh's version of the same idea. `exit` leaves it as it leaves any shell.

## Read the prompt

```console runnable
$ pwd
/home/learner/lab/getting-started/the-shell-you-are-in

$ echo "$PS1"
\[\e]0;\u@\h: \w\a\]${debian_chroot:+($debian_chroot)}\[\033[01;32m\]\u@\h\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ 
```

Your prompt reads `learner@node1:~/lab/getting-started/the-shell-you-are-in$`. It has four parts:

- **`learner`**, your user name, then `@`.
- **`node1`**, the machine's host name, the same as `uname -n`, then `:`.
- **`~/lab/getting-started/the-shell-you-are-in`**, the current directory, with your home directory shortened to `~`. `pwd` prints the same directory in full, **`/home/learner/lab/getting-started/the-shell-you-are-in`**.
- **`$`**, meaning you are an ordinary user. A shell running as root shows `#` there.

Bash builds it before each command from the template in **`PS1`**. The double quotes around `$PS1` make `echo` print it whole and unchanged. Read it from left to right:

- **`\[\e]0;\u@\h: \w\a\]`** sets your terminal window's title to *user@host: directory*. `\[` and `\]` mark text that takes no room on the screen, so Bash can still count the prompt's width.
- **`${debian_chroot:+($debian_chroot)}`** adds a name in brackets when you work inside a *chroot*, a separate root directory. Here it adds nothing.
- **`\[\033[01;32m\]`** turns on bold green; **`\u`** is the user name, **`@`** itself, and **`\h`** the host name up to its first dot; **`\[\033[00m\]`** turns colours off again.
- **`:`** is itself, and **`\[\033[01;34m\]\w\[\033[00m\]`** is the working directory, `\w`, in bold blue.
- **`\$`** is `$` for an ordinary user and `#` for root, followed by a space.

This template is in your `~/.bashrc`, the file Ubuntu gives every new account. [[the-command-line]] writes your own. Watch the `$` change to `#`:

```console runnable
$ sudo bash

$ echo $0
bash

$ whoami
root

$ exit
exit
```

`sudo` runs a command as another user, root unless you name one, and here the command is a new Bash. Its prompt is **`root@node1:/home/learner/lab/getting-started/the-shell-you-are-in#`**: the user is **`root`**; the directory is shown in full, because `~` now means root's home, `/root`, and you are not in it; and the prompt ends in **`#`**. `whoami` confirms the user, **`root`**. A `#` prompt is a warning: this shell may change anything on the machine. Do what you opened it for, then `exit`. [[users-and-permissions]] covers `sudo`.

## Reporting a Bash bug

```console runnable
$ bashbug --help
GNU bashbug, version 5.3.9-release
Usage: /usr/bin/bashbug [--help] [--version] [bug-report-email-address]

Bashbug is used to send mail to the Bash maintainers
for when Bash doesn't behave like you'd like, or expect.

Bashbug will start up your editor (as defined by the shell's
EDITOR environment variable) with a preformatted bug report
template for you to fill in. The report will be mailed to the
bug-bash mailing list by default. See the manual for details.

If you invoke bashbug by accident, just quit your editor without
saving any changes to the template, and no bug report will be sent.
```

`bashbug` comes with Bash. **`GNU bashbug, version 5.3.9-release`** matches the shell's version, and its usage line takes `--help`, `--version` or an address to send to. Run without options, it opens an editor on a report form filled in with your Bash's version and machine, and mails it to the **`bug-bash`** list when you save. The last paragraph is the part to remember: quit the editor without saving and nothing is sent. Most problems that look like a Bash bug are a quoting question, which [[the-command-line]] answers.

```mistakes
- **Reading `$SHELL` to find the running shell.** It names the account's login shell. `echo $0` and `ps -p $$` name the one running.
- **Assuming `sh` is Bash.** On Ubuntu and Debian it is dash, a smaller shell without Bash's extras.
- **Losing track of nested shells.** A Bash inside a Bash has the same prompt. `echo $SHLVL` and `ps -o pid,ppid,comm` show the chain, and `exit` leaves one level.
- **Typing `exit` once too often.** In the terminal's first shell it ends the session; press Enter for a new one, which starts in your home directory.
- **Treating a restricted shell as a sandbox.** Any program it may run that can start a shell undoes it.
- **Staying in a `#` prompt.** A root shell can change anything. Leave it with `exit` when the job is done.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one writes a file in `~/lab/getting-started/the-shell-you-are-in`.

```task
id: shell-name-both
title: Name the shell two ways
goal: |
  In `~/lab/getting-started/the-shell-you-are-in`, write `shells.txt` with two lines: first the name your terminal's shell was started with, then the login shell your account has. Make each line with `echo` and a variable, from the terminal's first shell.
setup: mkdir -p /home/learner/lab/getting-started/the-shell-you-are-in
hints:
  - 'The variables are `$0` and `$SHELL`.'
  - '`>` makes the file and `>>` adds a line to it.'
checks:
  - name: The first line names a Bash
    run: head -n 1 /home/learner/lab/getting-started/the-shell-you-are-in/shells.txt
    match: '(/usr)?(/bin/)?-?bash'
  - name: The second line is the account's login shell, and there are only two lines
    run: |
      cd /home/learner/lab/getting-started/the-shell-you-are-in
      test "$(wc -l < shells.txt)" -eq 2 && test "$(sed -n 2p shells.txt)" = "$(getent passwd learner | cut -d: -f7)" && echo same
    expect: same
solution: |
  cd ~/lab/getting-started/the-shell-you-are-in
  echo $0 > shells.txt
  echo $SHELL >> shells.txt
  cat shells.txt
```

```task
id: shell-chain
title: Record a chain of shells
goal: |
  From your Bash, start `sh`, and from that `sh` start `bash` again. In that innermost Bash, save the output of `ps -o pid,ppid,comm` to `tree.txt` in `~/lab/getting-started/the-shell-you-are-in`. Then leave both shells with `exit`, so you are back where you began.
setup: mkdir -p /home/learner/lab/getting-started/the-shell-you-are-in
hints:
  - 'Type `sh`, then `bash`: each waits for the one inside it to end.'
  - 'The file must be written from the innermost shell, so its `ps` is a child of the second Bash.'
  - 'Run `exit` twice to come back to the first Bash; `echo $SHLVL` then prints 1.'
checks:
  - name: ps was started by a Bash, started by sh, started by a Bash
    run: "awk 'NR > 1 { c[$1] = $3; p[$1] = $2; if ($3 == \"ps\") x = $1 } END { a = p[x]; b = p[a]; print c[a], c[b], c[p[b]] }' /home/learner/lab/getting-started/the-shell-you-are-in/tree.txt"
    expect: bash sh bash
solution: |
  cd ~/lab/getting-started/the-shell-you-are-in
  sh
  bash
  ps -o pid,ppid,comm > tree.txt
  exit
  exit
  cat tree.txt
```

```task
id: shell-read-prompt
title: Read your prompt
goal: |
  Go to `~/lab/getting-started/the-shell-you-are-in`. Then write `prompt.txt` there with three lines: the user name, the host name and the directory your prompt shows, each exactly as the prompt shows it, with no `@`, `:` or `$`.
setup: mkdir -p /home/learner/lab/getting-started/the-shell-you-are-in
hints:
  - 'The prompt reads user@host:directory$.'
  - "Quote the directory line, as in `echo '~/lab'`: unquoted, the shell turns `~` into `/home/learner` before echo sees it."
checks:
  - name: prompt.txt has the user, the host and the directory as the prompt shows them
    run: cat /home/learner/lab/getting-started/the-shell-you-are-in/prompt.txt
    expect: |
      learner
      node1
      ~/lab/getting-started/the-shell-you-are-in
solution: |
  cd ~/lab/getting-started/the-shell-you-are-in
  echo learner > prompt.txt
  echo node1 >> prompt.txt
  echo '~/lab/getting-started/the-shell-you-are-in' >> prompt.txt
  cat prompt.txt
```
