---
id: terminals-and-ttys
title: "Terminals and TTYs"
summary: "Find the terminal your shell runs on with tty, and the pseudo-terminal behind it in /dev/pts. Watch the kernel's line discipline collect a line, echo it and turn Ctrl-C into a signal, and change what it does with stty. Read TERM and the terminfo entry it names with tput and infocmp, compile an entry of your own with tic, rescue a garbled terminal with reset, and record a session with script, to play it back with scriptreplay."
minutes: 50
objectives:
  - Say what `tty` prints, what `/dev/pts/0`, `/dev/ptmx`, `/dev/tty` and `/dev/tty1` are, and test whether a program's input or output is a terminal
  - Read `stty -a`, turn line editing, echo and flow control off and back on, and save and restore the settings with `stty -g`
  - Find the terminfo entry `TERM` names, read its capabilities with `infocmp` and `tput`, and compile an entry of your own with `tic`
  - Rescue a garbled terminal with `reset`, and record, replay and run again a session with `script`, `scriptreplay` and `scriptlive`
sources:
  - title: "tty(1)"
    url: https://man7.org/linux/man-pages/man1/tty.1.html
  - title: "pty(7): pseudo-terminal interfaces"
    url: https://man7.org/linux/man-pages/man7/pty.7.html
  - title: "termios(3): the terminal settings"
    url: https://man7.org/linux/man-pages/man3/termios.3.html
  - title: "stty(1)"
    url: https://man7.org/linux/man-pages/man1/stty.1.html
  - title: "terminfo(5): the terminal capability database"
    url: https://man7.org/linux/man-pages/man5/terminfo.5.html
  - title: "tput(1)"
    url: https://man7.org/linux/man-pages/man1/tput.1.html
  - title: "tic(1)"
    url: https://man7.org/linux/man-pages/man1/tic.1m.html
  - title: "tset(1) and reset"
    url: https://man7.org/linux/man-pages/man1/tset.1.html
  - title: "script(1)"
    url: https://man7.org/linux/man-pages/man1/script.1.html
  - title: "scriptreplay(1)"
    url: https://man7.org/linux/man-pages/man1/scriptreplay.1.html
  - title: "scriptlive(1)"
    url: https://man7.org/linux/man-pages/man1/scriptlive.1.html
resources:
  - title: "The TTY demystified"
    url: https://www.linusakesson.net/programming/tty/
    kind: article
    note: "From teletypes to pseudo-terminals: how the line discipline, sessions and job control fit together, with diagrams."
  - title: "XTerm control sequences"
    url: https://invisible-island.net/xterm/ctlseqs/ctlseqs.html
    kind: reference
    note: "Every escape sequence xterm understands, which most terminals follow: the place to look up a sequence you find in a log."
  - title: "The ncurses FAQ"
    url: https://invisible-island.net/ncurses/ncurses.faq.html
    kind: docs
    note: "The ncurses maintainer's answers about TERM, terminfo entries, and why a terminal misbehaves."
---

## The terminal you type in

A **terminal** is what you type into and read from. It used to be a machine on a wire: a teletype, which is where the name **TTY** comes from, and later a screen with a keyboard, such as DEC's VT100. Today it is a program: the terminal on this page, xterm, GNOME Terminal, or the Terminal app on a Mac. A program has no wire into the kernel, so the kernel gives it a **pseudo-terminal**, or **pty**: a pair of devices joined to each other. The terminal program holds one end. The shell gets the other end, a device file in `/dev/pts` that behaves like a real terminal. `tty` prints the name of the terminal on your standard input:

```console runnable
$ mkdir -p ~/lab/editors-and-terminals/terminals-and-ttys

$ cd ~/lab/editors-and-terminals/terminals-and-ttys

$ tty
/dev/pts/0
```

`/dev/pts/0` is pseudo-terminal number 0. Your number may be higher: each terminal open on this machine has its own. Here the other end is held outside the machine, by the program that carries the bytes between it and the terminal in your browser.

`ps` shows which terminal each process belongs to:

```console runnable
$ ps -o pid,tty,stat,comm
    PID TT       STAT COMMAND
 140671 pts/0    Ss   bash
 140693 pts/0    R+   ps
```

`TT` is each process's **controlling terminal**: the one terminal it belongs to, the one Ctrl-C and Ctrl-Z act on. `ps` with no options lists only the processes on yours. In `STAT`, `S` is sleeping, here waiting for you to type, and the `s` after it marks the **session leader**, the shell the terminal was opened for. `R` is running, and `+` means it is in the terminal's **foreground** group, the job your keys go to. [[processes]] comes back to sessions and jobs.

The device files:

```console runnable
$ ls -l /dev/pts/
total 0
crw--w---- 1 learner tty  136, 0 Oct 28 13:36 0
crw-rw-rw- 1 root    root   5, 2 Oct 28 13:36 ptmx
```

The `c` in front is a **character device**: a stream of bytes in order, which you cannot seek in. Where a file has its size, a device has two numbers. The **major** number, 136, picks the driver in the kernel, here the pseudo-terminals, and the **minor** number, 0, picks which of its devices. You own your terminal, and the group `tty` may write to it: that is how a message from `wall` reaches your screen. `ptmx` is the **pty multiplexer**. A program that wants a new terminal opens it, and the kernel makes a new pair: the program keeps the end it opened, and the other end appears as the next number in `/dev/pts`.

A few more terminals have names of their own:

```console runnable
$ ls -l /dev/tty /dev/ptmx /dev/tty0 /dev/tty1 /dev/ttyS0
lrwxrwxrwx 1 root root     8 Oct 28 05:44 /dev/ptmx -> pts/ptmx
crw-rw-rw- 1 root root 5,  0 Oct 28 11:24 /dev/tty
crw-rw-rw- 1 root root 4,  0 Oct 28 05:44 /dev/tty0
crw-rw-rw- 1 root root 4,  1 Oct 28 05:44 /dev/tty1
crw-rw-rw- 1 root root 4, 64 Oct 28 05:44 /dev/ttyS0
```

- `/dev/ptmx` is a link to the `ptmx` above.
- `/dev/tty` always means the controlling terminal of the process that opens it, whatever its name is. A program that has to talk to you even when its input and output go to files opens it: `ssh` and `sudo` read your password from `/dev/tty`.
- `/dev/tty1` is the first **virtual console**: the full-screen text terminals a PC's own screen and keyboard give you, Ctrl-Alt-F1 to F6 on many systems. `/dev/tty0` is whichever virtual console is showing. This machine has no screen, so nothing is behind them here.
- `/dev/ttyS0` is the first serial port, the kind of wire terminals were once plugged into, and still how you reach a server or a board that has no screen. [[boot-and-recovery]] puts a login prompt on a console like these.

## Is it a terminal?

`tty` answers for its standard input. With a file there instead:

```console runnable
$ tty < /dev/null; echo "status $?"
not a tty
status 1

$ tty -s; echo "status $?"
status 0
```

`-s` prints nothing and only sets the status: 0 when standard input is a terminal. The shell's own test is `[ -t FD ]`, true when file descriptor `FD` is a terminal: 0 is standard input, 1 standard output.

```console runnable
$ [ -t 0 ] && echo "stdin is a terminal"
stdin is a terminal

$ ( [ -t 1 ] && echo yes || echo no ) | cat
no
```

In the second line, standard output is the pipe to `cat`, so `[ -t 1 ]` is false. Programs ask the same question, and do something different when the answer is no. `ls` lists in columns as wide as the terminal, but one name a line into a pipe:

```console runnable
$ ls /usr/share/terminfo/x
xterm           xterm-color   xterm-mono  xterm-r6     xterm-xfree86
xterm-256color  xterm-debian  xterm-r5    xterm-vt220

$ ls /usr/share/terminfo/x | cat
xterm
xterm-256color
xterm-color
xterm-debian
xterm-mono
xterm-r5
xterm-r6
xterm-vt220
xterm-xfree86
```

The columns here fit a terminal 80 columns wide, and yours may be wider. Colors go the same way: `ls --color=auto` and `grep --color=auto` color their output only for a terminal, so a file or a pipe gets no escape codes in it.

## The line discipline

The bytes you type do not go straight to the program. Between the two ends of the terminal sits the kernel's **line discipline**. It **echoes** each key back, so you see what you type. It collects a line, which you can still correct, and hands it to the program only when you press Enter. This is **canonical mode**. Run `cat` and type into it:

```console runnable
$ cat
hello world
hello world
second
second
```

Type `hello wrold`, press Ctrl-W to erase the last word, type `world`, and press Enter. The first `hello world` is the echo, and the second is what `cat` wrote back after it got the line. Then type `a line I do not want`, press Ctrl-U to erase the whole line, type `second`, and press Enter. Ctrl-D on an empty line ends the input, and `cat` exits. `cat` never saw `wrold` or the line you erased: the kernel did the editing. At the shell's own prompt, bash's line editor takes the terminal out of canonical mode and does its own editing, which is why Ctrl-R there searches your history ([[the-command-line]]).

`stty` shows and changes the line discipline's settings for the terminal on its standard input. `-a` shows all of them:

```console runnable
$ stty -a
speed 38400 baud; rows 12; columns 80; line = 0;
intr = ^C; quit = ^\; erase = ^?; kill = ^U; eof = ^D; eol = <undef>;
eol2 = <undef>; swtch = <undef>; start = ^Q; stop = ^S; susp = ^Z; rprnt = ^R;
werase = ^W; lnext = ^V; discard = ^O; min = 1; time = 0;
-parenb -parodd -cmspar cs8 -hupcl -cstopb cread -clocal -crtscts
-ignbrk -brkint -ignpar -parmrk -inpck -istrip -inlcr -igncr icrnl ixon -ixoff
-iuclc -ixany -imaxbel -iutf8
opost -olcuc -ocrnl onlcr -onocr -onlret -ofill -ofdel nl0 cr0 tab0 bs0 vt0 ff0
isig icanon iexten echo echoe echok -echonl -noflsh -xcase -tostop -echoprt
echoctl echoke -flusho -extproc
```

The first line: a pseudo-terminal has no wire, so its `speed` is a number nobody uses. `rows` and `columns` are the terminal's size, which the terminal program tells the kernel; yours shows your own. `line = 0` is the line discipline in use, number 0, the usual one for terminals.

The next three lines are the special keys, written `^C` for Ctrl-C and `^?` for the Delete character that Backspace sends:

- `intr` ^C sends the foreground job the signal SIGINT, which stops most programs. `quit` ^\ sends SIGQUIT, which also makes some programs dump core. `susp` ^Z sends SIGTSTP, which pauses the job, so that `fg` or `bg` can go on with it later.
- `erase` deletes a character, `werase` ^W a word, and `kill` ^U the whole line. `rprnt` ^R prints the line again, and `lnext` ^V takes the next key as it is, so Ctrl-V Ctrl-C types a real Ctrl-C character instead of sending the signal.
- `eof` ^D ends the input: the program reads nothing, which it takes for the end of a file. `stop` ^S and `start` ^Q stop and start the output.
- `<undef>` is a key that is not set. `discard` is not used on Linux. `min = 1; time = 0` matter when line editing is off: a read then returns as soon as there is 1 byte, with no time limit.

The rest are settings that are on, or off with a `-` in front. The first of their lines is for serial wires, whose parity bits, character size `cs8` and hardware flow control mean nothing on a pseudo-terminal. Then come the input settings: `icrnl` turns the carriage return that Enter sends into the newline a program expects, and `ixon` makes ^S and ^Q stop and start the output. The output settings come next: `opost` processes the output, and its `onlcr` turns each newline a program writes into a carriage return and a newline, back to the start of the next line. The last two lines are the local settings: `isig` makes ^C, ^\ and ^Z send signals, `icanon` is canonical mode, `iexten` turns on ^V, ^R and ^W, `echo` echoes, and `echoe`, `echok`, `echoctl` and `echoke` decide how an erase is drawn and show a control key as `^C`.

### Turning settings off

`stty -icanon` turns canonical mode off. Each key now goes to the program at once. Run `cat` again, and type `a` and then `b`:

```console runnable
$ stty -icanon; cat
aabb^C

$ stty icanon
```

Each key shows twice: the echo, then `cat` writing back the byte it got at once. Ctrl-C still works, because signals are `isig`, a setting of their own. `stty icanon` puts canonical mode back.

`stty -echo` turns the echo off, which is how a program asks for a password. Type `swordfish` and press Enter:

```console runnable
$ stty -echo; read -r word; stty echo; echo "you typed $word"
you typed swordfish
```

Nothing showed while you typed, but `read` got the line. bash's `read -s` turns the echo off for you, and `passwd` and `sudo` do the same.

Ctrl-S stops the output and Ctrl-Q starts it again: that is **flow control**, the `ixon` setting, from the days when a slow terminal had to tell the computer to wait. Pressed by accident, Ctrl-S looks like a frozen terminal; Ctrl-Q brings it back. With `ixon` off, Ctrl-S and Ctrl-Q reach the programs instead: bash's search forward through history is Ctrl-S, and many editors save with it.

```console runnable
$ stty -ixon; stty -a | grep -oE -- '-?ixon'
-ixon

$ stty ixon; stty -a | grep -oE -- '-?ixon'
ixon
```

### Size, saving and restoring

```console runnable
$ stty size
12 80
```

That is rows, then columns. When you resize the window, the terminal program tells the kernel, and the kernel sends the foreground job the signal SIGWINCH, so that a full-screen program draws itself again at the new size. `stty cols` and `stty rows` change the size the kernel holds, and programs believe it:

```console runnable
$ c=$(tput cols); stty cols 40; ls /usr/share/terminfo/x; stty cols "$c"; tput cols
xterm           xterm-r5
xterm-256color  xterm-r6
xterm-color     xterm-vt220
xterm-debian    xterm-xfree86
xterm-mono
80
```

`ls` laid its names out for 40 columns, and the last `stty cols` put your width back.

`stty -g` prints every setting in one line that `stty` can read back:

```console runnable
$ stty -g
500:5:f00bf:8a3b:3:1c:7f:15:4:0:1:0:11:13:1a:0:12:f:17:16:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0

$ saved=$(stty -g); stty -echo -icanon; stty -a | grep -oE -- '-?(echo|icanon) '; stty "$saved"; stty -a | grep -oE -- '-?(echo|icanon) '
-icanon
-echo
icanon
echo
```

The numbers are the four groups of settings and the special keys, in hexadecimal; they do not hold the size. A script that changes the settings saves them first and puts them back on its way out, even when it is stopped with Ctrl-C:

```sh
saved=$(stty -g)
trap 'stty "$saved"' EXIT
stty -echo
```

`stty sane` sets every setting back to a usable default, for when nothing was saved.

## TERM and terminfo

Programs that draw on the screen, such as `less`, `vim`, `top` and `clear`, send the terminal **escape sequences**: bytes that start with the Escape character and move the cursor, clear the screen or change the color. Terminals do not all understand the same ones, so a program looks them up. `TERM` names the terminal's type:

```console runnable
$ echo "$TERM"
xterm-256color
```

The terminal program sets `TERM`, or whatever made the pseudo-terminal, here the sandbox. `ssh` passes it on to the other machine, and `tmux` and `screen` set their own inside.

The type is looked up in **terminfo**, a database with one compiled file for each type. `tput` prints one **capability** of the current type:

```console runnable
$ tput cols; tput lines; tput colors; tput longname; echo
80
12
256
xterm with 256 colors
```

The terminal has 256 colors, and `longname` is the type's description. `cols` and `lines` come from the size the kernel holds, and from the entry only when there is none. `longname` prints no newline, which is what the `echo` is for.

`infocmp` prints the whole entry, as the source it was compiled from:

```console runnable
$ infocmp | head -n 12
#	Reconstructed via infocmp from file: /usr/share/terminfo/x/xterm-256color
xterm-256color|xterm with 256 colors,
	am, bce, ccc, km, mc5i, mir, msgr, npc, xenl,
	colors#0x100, cols#80, it#8, lines#24, pairs#0x10000,
	acsc=``aaffggiijjkkllmmnnooppqqrrssttuuvvwwxxyyzz{{||}}~~,
	bel=^G, blink=\E[5m, bold=\E[1m, cbt=\E[Z, civis=\E[?25l,
	clear=\E[H\E[2J, cnorm=\E[?12l\E[?25h, cr=\r,
	csr=\E[%i%p1%d;%p2%dr, cub=\E[%p1%dD, cub1=^H,
	cud=\E[%p1%dB, cud1=\n, cuf=\E[%p1%dC, cuf1=\E[C,
	cup=\E[%i%p1%d;%p2%dH, cuu=\E[%p1%dA, cuu1=\E[A,
	cvvis=\E[?12;25h, dch=\E[%p1%dP, dch1=\E[P, dim=\E[2m,
	dl=\E[%p1%dM, dl1=\E[M, ech=\E[%p1%dX, ed=\E[J, el=\E[K,

$ infocmp | wc -l
57
```

The first line says which file it read. The second has the type's names, separated by `|`, and the description last. Then come the capabilities, separated by commas, of three kinds:

- **Booleans**, present or not: `am` is automatic margins, the terminal wrapping at the right edge on its own; `bce` clears with the current background color.
- **Numbers**, written with `#`: `colors#0x100` is 256 in hexadecimal, `it#8` puts a tab stop every 8 columns, and `cols#80` and `lines#24` are the size to use when the kernel has none.
- **Strings**, written with `=`: the sequence the terminal understands. `\E` is Escape and `^G` is Ctrl-G, so `bold=\E[1m` is Escape, `[`, `1`, `m`. The `%` codes in `cup`, which moves the cursor, are where the row and the column go.

`-1` prints one capability a line, for `grep`:

```console runnable
$ infocmp -1 xterm-256color | grep -E '^\s(colors|cols|lines|bold|clear|setaf|sgr0|cup|kbs|smcup)[#=,]'
	colors#0x100,
	cols#80,
	lines#24,
	bold=\E[1m,
	clear=\E[H\E[2J,
	cup=\E[%i%p1%d;%p2%dH,
	kbs=^?,
	setaf=\E[%?%p1%{8}%<%t3%p1%d%e%p1%{16}%<%t9%p1%{8}%-%d%e38;5;%p1%d%;m,
	sgr0=\E(B\E[m,
	smcup=\E[?1049h\E[22;0;0t,
```

`setaf` sets the text color, and its `%` codes are a small program: colors 0 to 7 become `\E[30m` to `\E[37m`, 8 to 15 `\E[90m` to `\E[97m`, and the rest `\E[38;5;Nm`. `sgr0` turns bold and colors off again. A name that starts with `k` is what a key sends: `kbs`, Backspace, sends `^?`, the Delete character. `smcup` switches to the terminal's other screen, which full-screen programs draw on, so that the shell's lines come back when they quit.

`tput` with a string capability prints the sequence itself, which a terminal acts on and does not show. `od -An -c` shows its bytes, with `033` for Escape in octal:

```console runnable
$ tput clear | od -An -c
 033   [   H 033   [   2   J 033   [   3   J

$ tput bold | od -An -c; tput sgr0 | od -An -c; tput setaf 1 | od -An -c
 033   [   1   m
 033   (   B 033   [   m
 033   [   3   1   m

$ tput cup 4 10 | od -An -c
 033   [   5   ;   1   1   H
```

`clear` is the entry's `\E[H\E[2J`, the cursor home and the screen erased, and `tput` adds `\E[3J`, which erases the lines scrolled off the top too. `setaf 1` ran the little program with color 1, red. `cup` counts rows and columns from 0 and the terminal from 1, which is what `%i` in the entry does: row 4, column 10 is `\E[5;11H`.

In a script, `tput` gets you the sequences for the terminal you are on, without writing them out:

```console runnable
$ echo "$(tput setaf 2)ready$(tput sgr0) and back to normal"
ready and back to normal
```

On your screen, `ready` is green.

### Types it does not know

```console runnable
$ TERM=vt100 tput colors; TERM=dumb tput colors; echo "status $?"
-1
-1
status 0

$ TERM=nosuch tput colors; echo "status $?"
tput: unknown terminal "nosuch"
status 3

$ TERM=nosuch clear; echo "status $?"
'nosuch': unknown terminal type.
status 1

$ TERM=nosuch vim -c q; echo "status $?"
E558: Terminal entry not found in terminfo
'nosuch' not known. Available builtin terminals are:
    builtin_ansi
    builtin_vt320
    builtin_vt52
    builtin_xterm
…
defaulting to 'ansi'
…
status 0
```

A VT100 had no colors, and the `dumb` type is for a terminal that can do nothing but print. `tput` prints `-1` for a number the entry lacks, with status 0. A type with no entry at all is status 3 for `tput`. `clear` gives up, and `vim` falls back on a list of types it has built in.

You meet `unknown terminal type` after `ssh` from a terminal whose type the other machine has no entry for, such as kitty, Ghostty or Alacritty, which set `TERM` to types of their own. Copy your entry over:

```sh
infocmp -x | ssh server -- tic -x -
```

`infocmp` prints your entry, `-x` with the extra capabilities that are not in the standard list, and `tic` on the server compiles it from its standard input, `-`, into your `~/.terminfo` there. For one session, `TERM=xterm-256color ssh server` also works, since most terminals understand most of xterm's sequences. [[ssh]] has more.

### Where the entries are

```console runnable
$ infocmp -D
/etc/terminfo
/usr/share/terminfo

$ cat /etc/terminfo/README
This directory is for system-local terminfo descriptions. By default,
ncurses will search ${HOME}/.terminfo first, then /etc/terminfo (this
directory), then /lib/terminfo, and last not least /usr/share/terminfo.

$ ls /usr/share/terminfo
E  a  c  d  h  l  m  p  r  s  t  v  w  x

$ dpkg -S /usr/share/terminfo/x/xterm-256color
ncurses-base: /usr/share/terminfo/x/xterm-256color
```

`infocmp -D` lists the system's directories, in the order they are searched, and the README in the first one names `~/.terminfo`, which is searched before them all. `/lib/terminfo` is not on this machine. In a directory, each entry is in a subdirectory named after its first character: `xterm-256color` is `x/xterm-256color`. They come from the package `ncurses-base`, which holds the common types only; the package `ncurses-term` has many more.

`toe` lists the entries in a directory, with their descriptions. On its own it reads only the first directory, `-a` all of them:

```console runnable
$ toe | wc -l; toe -a | wc -l
0
41

$ toe -a | grep -E '^(tmux|screen)'
tmux-256color	tmux with 256 colors
tmux      	tmux terminal multiplexer
screen-w  	VT 100/ANSI X3.64 virtual terminal with 132 cols
screen-bce	VT 100/ANSI X3.64 virtual terminal with bce
screen    	VT 100/ANSI X3.64 virtual terminal
screen-256color	GNU Screen with 256 colors
screen.xterm-256color	GNU Screen with xterm using 256 colors
screen-256color-bce	GNU Screen with 256 colors and BCE
screen-s  	VT 100/ANSI X3.64 virtual terminal with hardstatus line
```

`/etc/terminfo` holds only its README, so `toe` alone counts 0. The `tmux` and `screen` types are for programs running inside those two, which the next lesson is about.

`infocmp` with two types prints what differs between them:

```console runnable
$ infocmp vt100 vt102
comparing vt100 to vt102.
    comparing booleans.
    comparing numbers.
    comparing strings.
	dch1: NULL, '\E[P'.
	dl1: NULL, '\E[M'.
	il1: NULL, '\E[L'.
	rmir: NULL, '\E[4l'.
	smir: NULL, '\E[4h'.
```

`NULL` is a capability the first type does not have. The VT102 added deleting a character (`dch1`), deleting and inserting a line (`dl1`, `il1`), and an insert mode (`smir`, `rmir`). A program that finds no `il1` draws the lines again instead.

### An entry of your own

An entry's source is its names, a comma, and its capabilities. `use=` takes every capability of another entry that this one does not set itself:

```console runnable
$ printf 'xterm-lab|lab terminal,\n\tcolors#8, use=xterm-256color,\n' > lab.ti

$ cat lab.ti
xterm-lab|lab terminal,
	colors#8, use=xterm-256color,

$ tic lab.ti; echo "status $?"
status 0

$ ls -R ~/.terminfo
/home/learner/.terminfo:
x

/home/learner/.terminfo/x:
xterm-lab
```

`tic` compiles the source. Run by you, it writes to `~/.terminfo`, in the same one-letter layout. Every program now finds the new type there:

```console runnable
$ TERM=xterm-lab tput longname; echo; TERM=xterm-lab tput colors; TERM=xterm-lab tput bold | od -An -c
lab terminal
8
 033   [   1   m

$ toe ~/.terminfo
xterm-lab 	lab terminal

$ infocmp xterm-lab xterm-256color
comparing xterm-lab to xterm-256color.
    comparing booleans.
    comparing numbers.
	colors: 8, 256.
    comparing strings.
```

It has 8 colors and xterm's `bold`, and the 8 colors are the only difference. A name with `@` after it takes a capability away:

```console runnable
$ printf 'xterm-plain|xterm without bold,\n\tbold@, use=xterm-256color,\n' > plain.ti

$ tic plain.ti; TERM=xterm-plain tput bold; echo "status $?"
status 1
```

`tput` prints nothing, with status 1, for a string the entry does not have, and a program that asks for bold draws plain text.

The older format of the same database is **termcap**, one long line for each type with two-letter names, which a few old programs still read. `infotocap` turns terminfo source into termcap, and `captoinfo` turns it back:

```console runnable
$ infocmp vt100 > vt100.ti; infotocap vt100.ti | head -n 4
#	Reconstructed via infocmp from file: /usr/share/terminfo/v/vt100
vt100|vt100-am|DEC VT100 (w/advanced video):\
	:5i:am:ms:xn:xo:\
	:co#80:it#8:li#24:vt#3:\

$ infotocap vt100.ti > vt100.tc; captoinfo vt100.tc | head -n 5
#	Reconstructed via infocmp from file: /usr/share/terminfo/v/vt100
vt100|vt100-am|DEC VT100 (w/advanced video),
	am, mc5i, msgr, xenl, xon,
	cols#80, it#8, lines#24, vt#3,
	acsc=``aaffggjjkkllmmnnooppqqrrssttuuvvwwxxyyzz{{||}}~~,
```

In termcap, `co#80` is `cols#80` and `li#24` is `lines#24`, and the fields are separated by colons.

### setterm and tabs

`setterm`, from util-linux, writes the same sequences by option name instead of capability name:

```console runnable
$ setterm --bold on | od -An -c
 033   [   1   m

$ setterm --foreground green --bold on | od -An -c; setterm --default | od -An -c
 033   [   3   2   m 033   [   1   m
 033   (   B 033   [   m

$ setterm --cursor off | od -An -c
 033   [   ?   2   5   l

$ setterm --blank 1; echo "status $?"
setterm: terminal xterm-256color does not support --blank
status 0
```

`--cursor off` hides the cursor, and `--cursor on` shows it again. Some options, such as `--blank`, which blanks the screen after some minutes, work only on the Linux console, the virtual consoles of a PC.

`tabs` sets the terminal's tab stops. After `tabs 4`, a tab moves to the next multiple of 4 columns, which suits a file indented with tabs that you print with `cat`. `tabs` with no number goes back to every 8:

```sh
tabs 4
printf 'a\tb\tc\n'
tabs
```

## A garbled terminal

Sooner or later a terminal stops making sense. Two ways it happens, and what brings it back.

The first is a **character set**. `Escape ( 0` tells the terminal to draw letters as the DEC line-drawing characters that full-screen programs make boxes with, and `Escape ( B` switches back. A program that dies while it is drawing a box, or a binary file shown with `cat` that happens to hold those bytes, leaves the terminal drawing everything as lines:

```console runnable
$ printf '\033(0'; echo hello world
␤␊┌┌⎺ ┬⎺⎼┌␍
┌␊▒⎼┼␊⎼@┼⎺␍␊1:·/┌▒␉/␊␍␋├⎺⎼⎽-▒┼␍-├␊⎼└␋┼▒┌⎽/├␊⎼└␋┼▒┌⎽-▒┼␍-├├≤⎽$ ⎼␊⎽␊├
```

`hello world` came out as symbols, and so did the prompt after it: in that set, `l` is `┌`, `o` is `⎺`, and `q` would be a line. Only the drawing is wrong, and the keys still work. Type `reset` and press Enter, as the second line shows, even though it comes out as `⎼␊⎽␊├`. The screen clears, and the next prompt is drawn as letters again.

The second is the line settings. A program that turns the echo and the line discipline off and dies without turning them back on leaves you with **raw** mode, `stty raw`: no line editing, no signals, no output processing. Try it, then type `ls /usr/share/terminfo/x` and press Enter:

```console runnable
$ stty raw -echo
```

```text
learner@node1:~/lab/editors-and-terminals/terminals-and-ttys$ stty raw -echo
learner@node1:~/lab/editors-and-terminals/terminals-and-ttys$
xterm           xterm-color   xterm-mono  xterm-r6     xterm-xfree86
                                                                    xterm-256col
or  xterm-debian  xterm-r5    xterm-vt220
                                         learner@node1:~/lab/editors-and-termina
ls/terminals-and-ttys$
```

What you typed did not show. Without `onlcr`, each newline `ls` writes moves down a line but not back to the left edge, so each line starts where the last one ended, and the last ones wrap at the edge of this 80-column terminal. Type `reset` and press Enter, though you cannot see it. When Enter does nothing, which happens when `icrnl` is off too, press Ctrl-J, then `stty sane`, then Ctrl-J: Ctrl-J is the newline character itself.

`reset` sets the line settings back as `stty sane` does, and sends the terminal its reset sequences. It writes them to the terminal itself, not to its standard output, so `script`, which you meet below, gives it a terminal of its own here, whose output goes to `od`. `</dev/null` keeps `script` off your terminal: given one, it puts it in raw mode while it runs, to pass your keys straight through, and `od` would print a staircase too.

```console runnable
$ script -qc reset /dev/null </dev/null | od -An -c
 033   c 033   ]   1   0   4  \a 033   [   !   p 033   [   ?   3
   ;   4   l 033   [   4   l 033   > 033   [   ?   6   9   l  \r

$ infocmp -1 | grep -E '^\s(rs1|rs2)='
	rs1=\Ec\E]104\007,
	rs2=\E[!p\E[?3;4l\E[4l\E>,
```

The sequences are the entry's `rs1` and `rs2`. `\Ec` is a full reset of the terminal, which also switches the character set back. `\E]104\007` resets the color palette. `\E[!p` is a soft reset, `\E[?3;4l` sets 80 columns and smooth scrolling off, `\E[4l` turns insert mode off, and `\E>` puts the keypad back to typing digits. `\E[?69l` turns off left and right margins, and `\r` moves to the start of the line.

`reset` is another name for `tset`, the older program, which sets the line settings and the special keys and starts the terminal for its type:

```console runnable
$ ls -l /usr/bin/reset
lrwxrwxrwx 1 root root 4 Jan  3  2026 /usr/bin/reset -> tset

$ tset -q
xterm-256color
```

`tset -q` only prints the type it would use. Called as `reset`, `tset` sends the reset sequences as well as the ones that start the terminal.

When only the screen is a mess, `clear` is enough:

```console runnable
$ clear | od -An -c; clear -x | od -An -c
 033   [   H 033   [   2   J 033   [   3   J
 033   [   H 033   [   2   J
```

`clear` erases the screen and the lines scrolled off its top; with `-x` it keeps those. Ubuntu clears for you when a login shell ends, in `~/.bash_logout`:

```console runnable
$ tail -3 ~/.bash_logout
if [ "$SHLVL" = 1 ]; then
    [ -x /usr/bin/clear_console ] && /usr/bin/clear_console -q
fi

$ clear_console | od -An -c
 033   [   3   J 033   [   H 033   [   2   J
```

`SHLVL` is how deep this shell is: 1 for the shell the terminal opened, 2 for a shell started from it. When the first one ends, `clear_console` clears the screen and its scrolled lines, so the next person at a console does not read what you did.

## Recording a session

`script` runs a command on a new pseudo-terminal of its own, passes everything between it and your terminal, and keeps a copy of what the command printed in a file, the **typescript**:

```console runnable
$ script -q -c 'echo hello; tty' demo.log; echo "status $?"
hello
/dev/pts/1
status 0

$ cat -A demo.log
Script started on 2026-10-28 13:37:15+00:00 [COMMAND="echo hello; tty" TERM="xterm-256color" TTY="/dev/pts/0" COLUMNS="80" LINES="12"]$
hello^M$
/dev/pts/1^M$
$
Script done on 2026-10-28 13:37:15+00:00 [COMMAND_EXIT_CODE="0"]$
```

`-c` gives the command, and `-q` leaves out the messages when it starts and ends. `tty` printed `/dev/pts/1`: inside `script`, the command is on a new terminal, while yours is still `/dev/pts/0`. `cat -A` shows the ends of lines as `$` and the carriage returns as `^M`: those are the `onlcr` setting at work, a carriage return before each newline, as the terminal got them. The first line records when, what, and the terminal it ran from, and the last line the command's exit status.

With `-c bash`, `script` records a whole bash session, until you type `exit`:

```console runnable
$ script -q -c bash session.log

$ echo "SHLVL $SHLVL"; tty
SHLVL 2
/dev/pts/1

$ exit
exit

$ cat -v session.log | head -n 4
Script started on 2026-10-28 13:37:15+00:00 [COMMAND="bash" TERM="xterm-256color" TTY="/dev/pts/0" COLUMNS="80" LINES="12"]
^[[?2004h^[]0;learner@node1: ~/lab/editors-and-terminals/terminals-and-ttys^G^[[01;32mlearner@node1^[[00m:^[[01;34m~/lab/editors-and-terminals/terminals-and-ttys^[[00m$ echo "SHLVL $SHLVL"; tty^M
^[[?2004l^MSHLVL 2^M
/dev/pts/1^M
```

The prompt in it looks like yours, but `SHLVL` is 2 and the terminal `/dev/pts/1`: you were in the new bash until `exit`. `cat -v` shows the log as the bytes the terminal got, with Escape as `^[`. `^[[?2004h` turns on the terminal's paste mode, `^[]0;…^G` sets the window title, `^[[01;32m` is bold green for `learner@node1`, `^[[00m` is back to normal, and `^[[?2004l` turns the paste mode off before the command runs. A log is a recording of a screen, not a text file, so `grep` on it has to allow for these.

`-c bash` is there because of what `script` starts with no `-c`: the shell in the environment variable `SHELL`, or else `/bin/sh`. This terminal has no `SHELL` in its environment:

```console runnable
$ printenv SHELL; echo "status $?"
status 1
```

`echo $SHELL` still prints `/usr/bin/zsh`, as it did in [[getting-started]], because Bash fills in a `SHELL` of its own when it starts without one. `declare -p` shows how it keeps it:

```console runnable
$ declare -p SHELL
declare -- SHELL="/usr/bin/zsh"
```

`--` means the variable has no attributes. An exported one would show `-x`, and only exported variables go to the programs a shell starts, so `script` finds no `SHELL`.

### Timing and replay

`-T` writes a **timing file** as well, with when each piece of output came. Without `-q`, `script` says what it writes:

```console runnable
$ script -T timed.tm -c 'echo one; sleep 0.5; echo two' timed.log
Script started, output log file is 'timed.log', timing file is 'timed.tm'.
one
two
Script done.

$ cat timed.tm
0.000385 5
0.503102 5
```

Each line is the seconds since the last piece and the bytes in this one: `one`, a carriage return and a newline are 5 bytes. `scriptreplay` plays the log back at the same speed:

```console runnable
$ scriptreplay -T timed.tm timed.log
one
two

$ scriptreplay -d 4 timed.tm timed.log
one
two

$ scriptreplay -m 0.1 --log-timing timed.tm --log-out timed.log
one
two
```

`two` comes half a second after `one`, as it did. `-d 4` divides the delays by 4, and `-m 0.1` waits no longer than 0.1 seconds anywhere, for a session with long pauses in it. The timing file and the log can also be given as the first two arguments, as `-d` shows, or named with `--log-timing` and `--log-out`.

`-I` records what you type as well, and `-O` names the output log. Record a command that reads a name, and type `Ada` when it waits:

```console runnable
$ script -q -I in.log -O out.log -T io.tm -c 'read -r name; echo "hello, $name"'
Ada
hello, Ada

$ cat io.tm
H 0.000000 START_TIME 2026-10-28 13:37:17+00:00
H 0.000000 TERM xterm-256color
H 0.000000 TTY /dev/pts/0
H 0.000000 COLUMNS 80
H 0.000000 LINES 12
H 0.000000 SHELL /bin/sh
H 0.000000 COMMAND read -r name; echo "hello, $name"
H 0.000000 TIMING_LOG io.tm
H 0.000000 OUTPUT_LOG out.log
H 0.000000 INPUT_LOG in.log
I 1.336971 3
O 0.000108 3
I 0.011881 1
O 0.000095 2
O 0.000187 12
H 0.000000 DURATION 1.361143
H 0.000000 EXIT_CODE 0

$ cat -A in.log
Script started on 2026-10-28 13:37:17+00:00 [COMMAND="read -r name; echo "hello, $name"" TERM="xterm-256color" TTY="/dev/pts/0" COLUMNS="80" LINES="12"]$
Ada^M$
Script done on 2026-10-28 13:37:18+00:00 [COMMAND_EXIT_CODE="0"]$
```

With both logs, the timing file is in the newer format: `H` lines about the session, then an `I` line for each piece of input and an `O` line for each piece of output, each with its delay and its bytes. `SHELL /bin/sh` is the shell that ran the command. `I 1.336971 3` is `Ada`, typed after 1.3 seconds, and the `O` line after it is its echo. Then Enter went in, 1 byte, and came out as a new line, 2 bytes, and last came `hello, Ada` and its line end, 12 bytes. The input log holds the keys as you pressed them, Enter as `^M`. It holds everything you type, passwords included, even where the screen showed nothing, so keep it private.

`scriptlive` types the recorded input into the command again, with the same timing:

```console runnable
$ scriptlive -T io.tm -I in.log -c 'read -r name; echo "hello, $name"'
>>> scriptlive: Starting your typescript execution by read -r name; echo "hello, $name".
Ada
hello, Ada

>>> scriptlive: done.
```

The command really runs again, and with no `-c`, `scriptlive` types the input into a new shell, which runs every command in it again. It is for a session whose commands are safe to repeat, such as a demonstration.

## The user's own programs

A program that needs a pager, a web browser or a terminal starts whichever one you chose, through Debian's **sensible** scripts. `sensible-editor` is in the nano lesson; these are the others. Each tries a list in order:

```console runnable
$ grep -n 'for __sensible' /usr/bin/sensible-pager
19:for __sensible_candidate in "$PAGER" "$SENSIBLE_PAGER" pager more; do

$ PAGER=cat sensible-pager /etc/hostname
node1

$ readlink -f /usr/bin/pager
/usr/bin/less
```

`sensible-pager` runs `$PAGER`, then `$SENSIBLE_PAGER`, then `pager`, then `more`, and stops at the first that runs. `pager` is a link the system keeps to the pager installed, here `less`; [[software-and-packages]] explains these links.

```console runnable
$ BROWSER=echo sensible-browser https://example.com
https://example.com

$ sensible-browser https://example.com; echo "status $?"
/usr/bin/sensible-browser: 1: eval: www-browser: not found
Couldn't find a suitable web browser!
Set the $BROWSER environment variable to your desired browser.
status 1

$ sensible-terminal; echo "status $?"
/usr/bin/sensible-terminal: 1: eval: x-terminal-emulator: not found
Couldn't find a terminal emulator!
Set the $TERMINAL_EMULATOR environment variable to your desired terminal emulator.
status 1
```

`sensible-browser` runs `$BROWSER` with the address: with `echo` as the browser, it printed the address. Without it, on a machine with no desktop, it tries `www-browser`, a browser that runs in the terminal, and there is none here. `sensible-terminal` tries `$TERMINAL_EMULATOR`, then a terminal for your desktop, then `x-terminal-emulator`. On a desktop, these open your own browser and terminal.

## The commands

| Command | Does |
|---|---|
| `tty`, `tty -s` | the terminal on standard input; only the status |
| `[ -t FD ]` | true when file descriptor FD is a terminal |
| `ps -o pid,tty,stat,comm` | each process's controlling terminal |
| `/dev/pts/N`, `/dev/ptmx` | a pseudo-terminal; the device that makes new ones |
| `/dev/tty`, `/dev/tty1`, `/dev/ttyS0` | your controlling terminal; the first virtual console; the first serial port |
| `stty -a`, `stty size` | every line setting; rows and columns |
| `stty -icanon`, `-echo`, `-ixon`, `raw` | line editing, echo, Ctrl-S and Ctrl-Q, or all of it, off |
| `stty cols N`, `stty rows N` | change the size the kernel holds |
| `stty -g`, `stty "$saved"`, `stty sane` | save the settings; restore them; usable defaults |
| `TERM` | the terminal's type, looked up in terminfo |
| `tput CAP`, `tput longname` | one capability of the current type; its description |
| `infocmp`, `infocmp -1`, `infocmp A B` | an entry as source; one capability a line; what differs |
| `infocmp -D`, `toe -a` | the system's terminfo directories; the entries in them |
| `tic FILE`, `~/.terminfo` | compile an entry; where yours go |
| `infocmp -x`, `tic -x -` | your entry, for another machine; compile it there from standard input |
| `infotocap`, `captoinfo` | terminfo source to termcap, and back |
| `setterm --bold on`, `--foreground COLOR`, `--cursor off`, `--default` | sequences by option name |
| `tabs N`, `tabs` | tab stops every N columns; every 8 |
| `reset`, `tset -q` | the terminal and its settings back to normal; the type it would use |
| `clear`, `clear -x`, `clear_console` | clear the screen and the scrolled lines; the screen only; what `~/.bash_logout` runs |
| `script -q -c CMD LOG` | run CMD on a new terminal and keep what it prints |
| `script -T TIMING`, `-I IN`, `-O OUT` | the timing; your input; the output |
| `scriptreplay -T TIMING LOG`, `-d N`, `-m S` | play a log back; N times as fast; no pause over S seconds |
| `scriptlive -T TIMING -I IN` | type a recorded input into a new shell again |
| `sensible-pager`, `sensible-browser`, `sensible-terminal` | start the user's pager, browser or terminal |

```quiz
id: tt-pts
question: "tty  prints  /dev/pts/3 . What is that?"
options:
  - "The third serial port"
  - text: "One end of a pseudo-terminal, which a terminal program or ssh asked the kernel for"
    correct: true
  - "The third virtual console, Ctrl-Alt-F3"
  - "A pipe between two shells"
explanation: "Opening /dev/ptmx makes a new pair. The program that opened it keeps one end, and the other appears as the next number in /dev/pts, where the shell runs. Virtual consoles are /dev/ttyN and serial ports /dev/ttySN."
```

```quiz
id: tt-canonical
question: "In  cat , you type  helo , press Backspace, type  lo  and press Enter.  cat  prints  hello . Who handled the Backspace?"
options:
  - "cat, which keeps the line until Enter"
  - text: "The kernel's line discipline, which in canonical mode collects the line and hands it over at Enter"
    correct: true
  - "bash, which edits every line typed in its terminal"
  - "The terminal program in the browser"
explanation: "With icanon on, the line discipline does the erasing and hands cat the finished line. With stty -icanon, cat would get each key as you typed it, the Backspace too."
```

```quiz
id: tt-term-unknown
question: "After  ssh  to a server,  clear  says  'xterm-kitty': unknown terminal type. . What is wrong?"
options:
  - "The ssh connection is broken"
  - "clear is not installed on the server"
  - text: "The server has no terminfo entry for the type in TERM"
    correct: true
  - "The terminal has too few columns"
explanation: "ssh passes TERM on, and the server looks it up in its own terminfo. Copy the entry with  infocmp -x | ssh server -- tic -x - , or set TERM to a type it has, such as xterm-256color."
```

```quiz
id: tt-reset
question: "After you  cat  a binary file, your prompt is drawn in line-drawing symbols. What do you do?"
options:
  - "Close the terminal: nothing else brings it back"
  - text: "Type  reset  and press Enter, even though it is drawn as symbols too"
    correct: true
  - "Run  stty sane , which switches the character set back"
  - "Press Ctrl-C until the letters come back"
explanation: "The file switched the terminal to the DEC line-drawing set. The keys still work, and reset sends the terminal a full reset, which switches the set back. stty sane changes the line settings only, not what the terminal draws."
```

```mistakes
- **Ctrl-S by accident.** The terminal looks frozen because the output is stopped. Press Ctrl-Q, or turn flow control off with `stty -ixon`.
- **`stty` in `~/.bashrc` with no test.** In a `bash -i` with no terminal it prints `stty: 'standard input': Inappropriate ioctl for device`. Write `[ -t 0 ] && stty -ixon`.
- **Changing the settings without putting them back.** A script that turns the echo off and is stopped with Ctrl-C leaves you typing blind. Save with `saved=$(stty -g)` and restore it in `trap 'stty "$saved"' EXIT`.
- **Setting `TERM` in `~/.bashrc`.** It replaces the type your terminal, `tmux` or `screen` set, and programs send the wrong sequences. Leave `TERM` to the terminal, and copy a missing entry with `tic`.
- **Closing a garbled terminal.** The keys still work: type `reset` and Enter, or Ctrl-J, `stty sane`, Ctrl-J when Enter does nothing.
- **`grep` on a typescript as if it were text.** Its lines end in `^M` and are full of escape sequences. Remove them first, or play the log with `scriptreplay`.
- **Sharing a `script -I` log.** It has every key you pressed, passwords included, even where the screen showed nothing.
```

## Practice

These tasks run in your sandbox. Each one works in `~/lab/editors-and-terminals/terminals-and-ttys`. Then press **Check my work**.

```task
id: tt-ixon
title: Ctrl-S for your programs
goal: |
  Make every interactive bash that starts on a terminal turn flow control off, so that Ctrl-S and Ctrl-Q reach your programs instead of stopping and starting the output. Put it in `~/.bashrc`, and keep bash quiet where there is no terminal: a `bash -i` whose input is a file or a pipe prints no `stty` error. Keep the rest of `~/.bashrc` as it is.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/terminals-and-ttys
hints:
  - '`stty -ixon` turns flow control off on the terminal it runs on, and `stty -a | grep -o -- -ixon` shows that it did.'
  - 'With no terminal, `stty` fails with `stty: ''standard input'': Inappropriate ioctl for device`. Run it only when `[ -t 0 ]` is true.'
  - 'Add the line to the end of `~/.bashrc` with `>>`, never `>`, which would replace the whole file. Type `bash` to start a new shell and try it.'
checks:
  - name: An interactive bash on a terminal has ixon off
    run: |-
      script -qec "bash -ic 'stty -a'" /dev/null | grep -ow -- '-\?ixon' | head -1
    expect: |
      -ixon
  - name: With no terminal, bash prints no stty error
    run: bash -ic 'echo ok' </dev/null 2>&1 | grep -c stty
    expect: |
      0
  - name: The rest of ~/.bashrc still runs
    run: bash -ic 'alias ll' </dev/null 2>/dev/null
    expect: |
      alias ll='ls -alF'
solution: |
  printf '[ -t 0 ] && stty -ixon\n' >> ~/.bashrc
  tail -1 ~/.bashrc
```

```task
id: tt-terminfo
title: A terminfo entry of your own
goal: |
  Write the source of a terminfo entry in `lab.ti` in `~/lab/editors-and-terminals/terminals-and-ttys`: its name is `xterm-lab`, its description `lab terminal`, and it is `xterm-256color` in every capability but one, the colors, of which it has 8. Compile it with `tic` into `~/.terminfo`, where every program you run finds it.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/terminals-and-ttys
  rm -rf /home/learner/.terminfo
hints:
  - 'An entry starts with its names, separated by `|`, with the description last, and a comma: `xterm-lab|lab terminal,`. The capabilities follow on lines that start with a tab, each ending in a comma.'
  - '`colors#8` is a number capability, and `use=xterm-256color` takes every capability the entry does not set itself.'
  - '`tic lab.ti` compiles it into `~/.terminfo`. Then `TERM=xterm-lab tput colors` prints 8, and `infocmp xterm-lab xterm-256color` shows the colors as the only difference.'
checks:
  - name: xterm-lab is the lab terminal, with 8 colors
    run: TERM=xterm-lab tput longname && echo && TERM=xterm-lab tput colors
    expect: |
      lab terminal
      8
  - name: Every other capability is xterm-256color's
    run: |-
      infocmp xterm-lab xterm-256color | sed -n 's/^\t//p'
    expect: |
      colors: 8, 256.
  - name: The entry is compiled into ~/.terminfo
    run: find /home/learner/.terminfo -type f -name xterm-lab | wc -l
    expect: |
      1
  - name: lab.ti is its source
    run: |-
      d=$(mktemp -d) && cd /home/learner/lab/editors-and-terminals/terminals-and-ttys && tic -o "$d" lab.ti && TERMINFO="$d" tput -T xterm-lab colors; rm -rf "$d"
    expect: |
      8
solution: |
  cd ~/lab/editors-and-terminals/terminals-and-ttys
  printf 'xterm-lab|lab terminal,\n\tcolors#8, use=xterm-256color,\n' > lab.ti
  tic lab.ti
  TERM=xterm-lab tput colors
```

```task
id: tt-record
title: A session on record
goal: |
  In `~/lab/editors-and-terminals/terminals-and-ttys`, record a session with `script`, with the output in `session.log` and its timing in `session.tm`. In the session, run `uname -s` and `id -un`, then end it, so that the log gets its last line.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/terminals-and-ttys
  rm -f /home/learner/lab/editors-and-terminals/terminals-and-ttys/session.log /home/learner/lab/editors-and-terminals/terminals-and-ttys/session.tm
hints:
  - '`script -T session.tm -c bash session.log` records a bash until you type `exit`, and `-T` writes the timing.'
  - 'Or give the commands with `-c`, and `script` ends when they do: `script -T session.tm -c ''uname -s; id -un'' session.log`.'
  - '`scriptreplay -T session.tm session.log` plays it back. If it does, the two files belong together.'
checks:
  - name: session.log has its first and last lines
    run: |-
      sed -n '1s/ on .*//p;$s/ on .*//p' /home/learner/lab/editors-and-terminals/terminals-and-ttys/session.log
    expect: |
      Script started
      Script done
  - name: The log holds both commands' output
    run: |-
      tr -d '\r' < /home/learner/lab/editors-and-terminals/terminals-and-ttys/session.log | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/^[$#] //' | grep -xE 'Linux|learner'
    expect: |
      Linux
      learner
  - name: session.tm is the timing of session.log
    run: |-
      cd /home/learner/lab/editors-and-terminals/terminals-and-ttys && scriptreplay -m 0.01 -T session.tm session.log | tr -d '\r' | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/^[$#] //' | grep -xE 'Linux|learner'
    expect: |
      Linux
      learner
solution: |
  cd ~/lab/editors-and-terminals/terminals-and-ttys
  script -q -T session.tm -c 'uname -s; id -un' session.log
```
