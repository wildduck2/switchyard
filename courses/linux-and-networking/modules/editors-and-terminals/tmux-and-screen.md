---
id: tmux-and-screen
title: "tmux and screen"
summary: "Keep programs running when the terminal goes away, with a terminal multiplexer. Start a tmux session, detach from it and attach again, and see in ps why its programs never get the hang-up. Build sessions, windows and panes from the command line, aim commands at them with targets, read them with formats, send them keys and read their screens back. Drive them with the prefix key, copy from the history, and set tmux up in ~/.tmux.conf. Then do the same with GNU screen: sessions, windows, regions, logging, commands from outside, and the dead sessions screen -wipe clears."
minutes: 55
objectives:
  - Start, detach, list, attach and end `tmux` sessions, and explain from `ps` why a detached session's programs keep running
  - Make windows and panes with the prefix key and with `new-window` and `split-window`, aim at them with targets such as `build:logs.1`, and read them with `list-panes -F`
  - Send keys into a pane and read its screen and history back with `send-keys`, `capture-pane` and copy mode, and configure tmux in `~/.tmux.conf`
  - "Do the same with GNU `screen`: `-S`, `-ls`, `-r`, `-x`, `-dm`, `-X`, logging with `-L`, and `-wipe`"
sources:
  - title: "tmux(1)"
    url: https://man7.org/linux/man-pages/man1/tmux.1.html
  - title: "tmux: Getting Started"
    url: https://github.com/tmux/tmux/wiki/Getting-Started
  - title: "tmux: Formats"
    url: https://github.com/tmux/tmux/wiki/Formats
  - title: "screen(1)"
    url: https://man7.org/linux/man-pages/man1/screen.1.html
  - title: "GNU Screen manual"
    url: https://www.gnu.org/software/screen/manual/screen.html
resources:
  - title: "The Tao of tmux"
    url: https://tao-of-tmux.readthedocs.io/en/latest/
    kind: book
    note: "A free book on tmux's server, sessions, windows and panes, its configuration and scripting it."
  - title: "tmux FAQ"
    url: https://github.com/tmux/tmux/wiki/FAQ
    kind: docs
    note: "The tmux maintainers' answers about TERM, colours, keys that do not arrive and other surprises."
  - title: "GNU Screen: Default Key Bindings"
    url: https://www.gnu.org/software/screen/manual/screen.html#Default-Key-Bindings
    kind: reference
    note: "Every key screen binds after its command character, Ctrl-A, in one table."
---

Everything you start in a terminal belongs to it. Close the terminal, or lose the network under an `ssh` session, and the kernel hangs up on the shell, which passes the hang-up on to its jobs: an hour of a build is gone. [[processes]] shows the signal, `SIGHUP`, and `nohup`, which makes one command ignore it.

A **terminal multiplexer** solves it for the whole session. It runs a server of its own, which opens terminals for your programs, and you look at them through a client in your terminal. When the terminal goes, only the client goes: the server and everything in its terminals keep running, and you **attach** to them again from any terminal, even from another machine over `ssh`. The same server shows many terminals in one: windows you switch between, and panes side by side. Two multiplexers are on most systems: **tmux**, the newer one, and **GNU screen**, which LPI's objectives name as well. This lesson does each.

## Which shell a multiplexer starts

```console runnable
$ mkdir -p ~/lab/editors-and-terminals/tmux-and-screen

$ cd ~/lab/editors-and-terminals/tmux-and-screen

$ tmux -V
tmux 3.6
```

Every window tmux opens starts a shell, the one in its `default-shell` option. `tmux` with a command such as `start-server` runs that command, and `\;` passes a `;` to tmux, which runs the next command in the same go. `show -g` prints a global option:

```console runnable
$ tmux start-server \; show -g default-shell
default-shell /usr/bin/zsh
```

When it starts, tmux takes `default-shell` from the environment variable `SHELL`, and if that is not set, from your account's entry in the password file. This terminal has no `SHELL` in its environment, as the lesson on terminals found, and [[getting-started]] showed that the account's shell is zsh, which other courses use. Your windows would open zsh. tmux reads its settings from `~/.tmux.conf` when its server starts, so one line there gives them Bash:

```console runnable
$ echo 'set -g default-shell /usr/bin/bash' > ~/.tmux.conf

$ tmux start-server \; show -g default-shell
default-shell /usr/bin/bash
```

`set -g` sets a global option, and the server started for the `show` read the file first. On your own machine, where `SHELL` is your login shell, you would not need the line. Screen has the same question, and its answer comes later in this lesson.

## A first session

`tmux new` makes a new **session** and attaches your terminal to it. `-s` names it:

```console runnable
$ tmux new -s work
[detached (from session work)]
```

The screen clears, and the shell in it is a new one, in a terminal of tmux's:

```text
learner@node1:~/lab/editors-and-terminals/tmux-and-screen$












[work] 0:tmux*                                           "node1" 14:06 28-Oct-26
```

The line at the bottom is tmux's **status line**. `[work]` is the session's name. `0:tmux*` is the list of windows: window 0, named `tmux` for now, and the `*` marks the window you are looking at. On the right, between quotes, is the pane's title, which tmux sets to the host name, then the time and the date.

Start something that runs a while: type `for i in $(seq 600); do echo "tick $i"; sleep 1; done`, a counter that prints a line a second.

```text
learner@node1:~/lab/editors-and-terminals/tmux-and-screen$ for i in $(seq 600);
do echo "tick $i"; sleep 1; done
tick 1
tick 2
tick 3
tick 4







[work] 0:bash*                                           "node1" 14:06 28-Oct-26
```

The window's name is now `bash`: tmux renames a window after the program running in it, and when you run `vim` or `top` there, the name follows. Now press **Ctrl-B**, let go, and press **d**. Ctrl-B is tmux's **prefix**: it tells tmux that the next key is for tmux, not for the program. `d` **detaches**. You are back at the shell you started tmux from, and tmux printed `[detached (from session work)]`, the line under the `tmux new` command above. The counter did not stop:

```console runnable
$ tmux ls
work: 1 windows (created Wed Oct 28 14:06:52 2026)

$ tmux capture-pane -p -t work | grep tick | tail -n 2
tick 3
tick 4
```

`tmux ls`, short for `list-sessions`, lists the sessions on the server: `work`, with one window, and when it was made. `capture-pane -p` prints what a pane shows, and `-t work` names the session, whose current pane it reads. The counter is past where you left it. `ps` shows why it survives:

```console runnable
$ ps -o pid,ppid,sid,tty,stat,comm -u learner
    PID    PPID     SID TT       STAT COMMAND
 152682       0  152682 pts/0    Ss   bash
 152713       1  152713 ?        Ss   tmux: server
 152714  152713  152714 pts/1    Ss   bash
 152739  152714  152714 pts/1    S+   sleep
 152746  152682  152682 pts/0    R+   ps
```

`-u learner` lists every process of yours, and `SID` is each one's **session ID**: the kernel's sessions, which [[processes]] explains, not tmux's. Your terminal's shell is on `pts/0` and leads session 152682. The **tmux server** has no terminal at all, `?`, and leads a session of its own. Its parent is process 1, because the first `tmux` started it in the background and left it. The shell in the window is a child of the server, on a terminal of its own, `pts/1`, and the counter's `sleep` is its job. When `pts/0` goes, the kernel hangs up on its session, 152682, and nothing of tmux's is in it.

`tmux attach`, with `-t` for the session, attaches again:

```console runnable
$ tmux attach -t work
[exited]
```

```text
learner@node1:~/lab/editors-and-terminals/tmux-and-screen$ for i in $(seq 600);
do echo "tick $i"; sleep 1; done
tick 1
tick 2
tick 3
tick 4
tick 5
tick 6





[work] 0:bash*                                           "node1" 14:06 28-Oct-26
```

The window is as you left it, with the lines the counter printed while you were away. Ctrl-C stops it, and `exit` ends the shell. A window closes when its last program ends, a session when its last window does, and the client printed `[exited]`. The server ends with its last session:

```console runnable
$ tmux ls
no server running on /tmp/tmux-1000/default
```

`/tmp/tmux-1000/default` is the **socket** a client finds the server by: a file in a directory named after your user ID, 1000, and `default` is the server's name. With no server there, `tmux ls` has nothing to ask.

## Sessions, windows and panes

```figure tmux-sessions
```

One tmux **server** holds any number of **sessions**. A session has **windows**, each the size of the terminal, of which you see one at a time, as tabs in a browser. A window has one or more **panes**, which split it, each a terminal of its own with a program in it. A **client** is a `tmux` attached to a session in some terminal, and a session can have many clients, or none.

Every tmux command works from outside a session too, so you can build a session without attaching. `-d` makes it detached, and `-n` names its first window:

```console runnable
$ tmux new -d -s build -n editor

$ tmux new-window -t build -n logs

$ tmux split-window -h -t build:logs

$ tmux ls
build: 2 windows (created Wed Oct 28 14:07:01 2026)
```

`new-window` adds a window to the session `-t` names. `split-window` splits the window `build:logs` in two: `-h` puts the new pane beside the old, and with `-v`, the default, it goes underneath. The window list:

```console runnable
$ tmux list-windows -t build
0: editor- (1 panes) [80x24] [layout b25d,80x24,0,0,0] @0
1: logs* (2 panes) [80x24] [layout 020a,80x24,0,0{40x24,0,0,1,39x24,41,0,2}] @1 (active)
```

Each line is a window: its **index**, its name, `*` on the current window and `-` on the last one you were in, the number of panes and the size. A detached session is 80 columns by 24 lines, until a client attaches and it takes the client's size. The **layout** is how the panes divide the window, `@0` and `@1` are the windows' IDs, which never change while they live, and `(active)` marks the current window again. The panes of `logs`:

```console runnable
$ tmux list-panes -t build:logs
0: [40x24] [history 1/2000, 1500 bytes] %1
1: [39x24] [history 0/2000, 1350 bytes] %2 (active)
```

Pane 0 has 40 columns and pane 1 39, with a column between them for the border. `history` is how many lines are kept above the screen, out of the 2000 tmux keeps, and the bytes are the memory the pane's lines take. Pane 0 already has one: the split made it 40 columns wide, its prompt no longer fits on a line and wraps onto two, and tmux keeps the cursor where it was, so the top line went up into the history. `%1` and `%2` are the panes' IDs.

### Targets

`-t` takes a **target**: `session:window.pane`, each part by name, index or ID. `build:logs.1` is pane 1 of window `logs` in session `build`; `build:1.1` is the same pane by indexes, and `%2` by its ID alone. A part you leave out is the current one: `build` is the current pane of the current window of `build`, and `build:logs` the current pane of `logs`.

`send-keys` types into a pane, as if you pressed the keys. Each argument is a string or the name of a key, such as `Enter`:

```console runnable
$ tmux send-keys -t build:logs.1 'echo "pane 1 runs on $(tty)"' Enter

$ tmux capture-pane -p -t build:logs.1 | grep '^pane'
pane 1 runs on /dev/pts/3
```

The shell in pane 1 ran the command on its own terminal, `/dev/pts/3`, and `capture-pane` read its screen back. Together they let a script drive a program that wants a terminal, and see what it shows.

### Formats

`-F` gives a list a **format** of your own: text, with **variables** between `#{` and `}`. `-s` lists every pane of the session:

```console runnable
$ tmux list-panes -s -t build -F '#{window_index}.#{pane_index} #{window_name} #{pane_width}x#{pane_height} #{pane_current_command} #{pane_tty}'
0.0 editor 80x24 bash /dev/pts/1
1.0 logs 40x24 bash /dev/pts/2
1.1 logs 39x24 bash /dev/pts/3
```

Each pane on a line: window and pane index, the window's name, the pane's size, the program in its foreground and its terminal. `-a` would list every pane on the server. `display -p` prints one format for one target, and the variables are in the man page under FORMATS:

```console runnable
$ tmux display -p -t build:logs.1 'pane #{pane_id}, shell PID #{pane_pid}, in #{pane_current_path}'
pane %2, shell PID 152785, in /home/learner/lab/editors-and-terminals/tmux-and-screen
```

The panes started in the directory you ran `tmux new` in.

### tmux in tmux

The shell in a pane has `TMUX` in its environment, set to the server's socket, and that is how a `tmux` run in a pane knows it is in one:

```console runnable
$ tmux send-keys -t build:editor 'tmux new -s inner' Enter

$ tmux capture-pane -p -t build:editor | grep nested
sessions should be nested with care, unset $TMUX to force
```

A session inside a session works, but both take Ctrl-B: the outer one gets it first, and Ctrl-B Ctrl-B sends one on to the inner. The usual answer is not to nest, and to switch sessions instead.

## The prefix key

Attached, you drive tmux with the prefix and one key. Attach to `build`:

```console runnable
$ tmux attach -t build
[detached (from session build)]
```

```text
learner@node1:~/lab/editors-and-terminal│learner@node1:~/lab/editors-and-termina
s/tmux-and-screen$                      │ls/tmux-and-screen$ echo "pane 1 runs o
                                        │n $(tty)"
                                        │pane 1 runs on /dev/pts/3
                                        │learner@node1:~/lab/editors-and-termina
                                        │ls/tmux-and-screen$
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
[build] 0:editor- 1:logs*                                "node1" 14:07 28-Oct-26
```

The session is now the terminal's size, and the `logs` window shows both panes, with the `echo` in pane 1. A line between them is the border, and the current pane's border is green on the screen. The status line lists both windows: `0:editor-` and `1:logs*`.

**Ctrl-B o** moves to the next pane, and Ctrl-B with an arrow key to the pane that way. **Ctrl-B z** **zooms** the current pane to the whole window, and the window's name gets a `Z`:

```text
learner@node1:~/lab/editors-and-terminals/tmux-and-screen$












[build] 0:editor- 1:logs*Z                               "node1" 14:07 28-Oct-26
```

Ctrl-B z again puts it back. **Ctrl-B "** splits the current pane top and bottom, as `split-window -v` does, and **Ctrl-B %** side by side:

```text
learner@node1:~/lab/editors-and-terminal│learner@node1:~/lab/editors-and-termina
s/tmux-and-screen$                      │ls/tmux-and-screen$ echo "pane 1 runs o
                                        │n $(tty)"
                                        │pane 1 runs on /dev/pts/3
                                        │learner@node1:~/lab/editors-and-termina
                                        │ls/tmux-and-screen$
────────────────────────────────────────┤
learner@node1:~/lab/editors-and-terminal│
s/tmux-and-screen$                      │
                                        │
                                        │
                                        │
                                        │
[build] 0:editor- 1:logs*                                "node1" 14:07 28-Oct-26
```

**Ctrl-B x** closes the current pane, after asking on the status line:

```text
kill-pane 1? (y/n)
```

`y` closes it. **Ctrl-B c** makes a window, and **Ctrl-B ,** renames the current one, with its name to edit on the status line. Here Ctrl-U cleared it, and the new name is typed in:

```text
(rename-window) notes
```

Enter, and the status line lists the new window, window 2, as `notes`:

```text
[build] 0:editor  1:logs- 2:notes*                       "node1" 14:07 28-Oct-26
```

**Ctrl-B n** and **Ctrl-B p** go to the next and the previous window, Ctrl-B with a digit to that window, and **Ctrl-B l** to the last one. **Ctrl-B w** shows every session and window in a tree:

```text
(0) - build: 3 windows (attached)
(1) ├─> + 0: editor
(2) ├─> + 1: logs-
(3) └─> + 2: notes*









[build] 0:editor  1:logs- 2:notes*                       "node1" 14:07 28-Oct-26
```

`(0)` to `(3)` are keys that pick a line at once, and `+` marks a line with more under it, which the right arrow opens: here, each window's panes. The up and down arrows move, Enter goes to the line highlighted, and `q` leaves. **Ctrl-B ?** lists every key bound after the prefix, with what it does, a screen at a time:

```text
C-b Space   Select next layout                                      14:07 [74/0]
C-b !       Break pane to a new window
C-b "       Split window vertically
C-b #       List all paste buffers
C-b $       Rename current session
C-b %       Split window horizontally
C-b &       Kill current window
C-b '       Prompt for window index to select
C-b (       Switch to previous client
C-b )       Switch to next client
C-b ,       Rename current window
C-b -       Delete the most recent paste buffer
C-b .       Move the current window
[build] 0:editor  1:logs- 2:notes*                       "node1" 14:07 28-Oct-26
```

`q` leaves the list too. **Ctrl-B :** opens tmux's **command prompt** on the status line, where you type any tmux command without the `tmux` in front, as in `~/.tmux.conf`:

```text
:new-window -n manual 'man tmux'
```

Enter runs it: a new window named `manual`, running `man tmux`:

```text
 Manual page tmux(1) line 1 (press h for help or q to quit)
[build] 0:editor  1:logs  2:notes- 3:manual*             "node1" 14:07 28-Oct-26
```

A window that runs a command, not a shell, closes when the command ends, so `q` in `man` takes the window with it. Ctrl-B d detaches again.

| Keys | Does |
|---|---|
| Ctrl-B d | detach |
| Ctrl-B c, Ctrl-B , | a new window; rename the current one |
| Ctrl-B n, Ctrl-B p, Ctrl-B 0 to 9, Ctrl-B l | next, previous, that number, last window |
| Ctrl-B %, Ctrl-B " | split side by side; top and bottom |
| Ctrl-B o, Ctrl-B arrow, Ctrl-B ; | next pane; the pane that way; the last pane |
| Ctrl-B z, Ctrl-B x, Ctrl-B & | zoom the pane; close the pane; close the window |
| Ctrl-B Space, Ctrl-B Alt-1 to 5 | the next layout; a layout by number |
| Ctrl-B w, Ctrl-B s | choose a window; choose a session |
| Ctrl-B [, Ctrl-B ] | copy mode; paste |
| Ctrl-B :, Ctrl-B ? | command prompt; list the keys |
| Ctrl-B Ctrl-B | send a Ctrl-B to the program |

## Copy mode and the history

A pane keeps the lines that scroll off its top, 2000 by default. Print 100 lines in a pane, and count the numbers on its screen and in its history too:

```console runnable
$ tmux send-keys -t build:logs.0 'seq 1 100' Enter

$ tmux capture-pane -p -t build:logs.0 | grep -cx '[0-9]*'
11

$ tmux capture-pane -p -S - -t build:logs.0 | grep -cx '[0-9]*'
100
```

`capture-pane` alone reads the lines on the screen, and only 11 numbers are on it: since a client attached, the pane is 13 lines tall, and in its 40 columns the prompt under the numbers takes two. `-S` is the line to start from, and `-` is the oldest in the history, so the second count has every line the pane printed. `capture-pane -p -S - -t TARGET > file.txt` saves a pane's whole history.

Attached, **Ctrl-B [** enters **copy mode**, where you move through the history and copy from it. `select-window` and `select-pane` change the current window and pane, as Ctrl-B 1 and Ctrl-B o would, so that attaching shows that pane:

```console runnable
$ tmux select-window -t build:logs \; select-pane -t build:logs.0
```

tmux's copy mode keys are like Emacs's unless `EDITOR` or `VISUAL` has `vi` in its name, as `vim` and `nvim` do, and this terminal sets neither. Here Ctrl-B [ enters it, Ctrl-R searches up for `42`, Ctrl-Space starts a selection at the match, Ctrl-E moves to the end of its line, and Alt-W copies the selection and leaves copy mode:

```console runnable
$ tmux attach -t build
[detached (from session build)]
```

```text
32             14:07 [58/92] (1 results)│learner@node1:~/lab/editors-and-termina
33                                      │ls/tmux-and-screen$ echo "pane 1 runs o
34                                      │n $(tty)"
35                                      │pane 1 runs on /dev/pts/3
36                                      │learner@node1:~/lab/editors-and-termina
37                                      │ls/tmux-and-screen$
38                                      │
39                                      │
40                                      │
41                                      │
42                                      │
43                                      │
44                                      │
[build] 0:editor  1:logs* 2:notes-                       "node1" 14:07 28-Oct-26
```

In copy mode, the top right corner shows when the top line was printed, then where you are: `[58/92]` is 58 lines up of the 92 in the history, and `(1 results)` counts the lines the search matched. The view moved up to the match, with the cursor on `42`, and the selection runs to the end of its line. The copy went into a **paste buffer**, which **Ctrl-B ]** types into the current pane. From outside:

```console runnable
$ tmux show-buffer; echo
42

$ tmux list-buffers
buffer0: 2 bytes: "42"
```

`show-buffer` prints the newest buffer as it is: `42` and no newline, since the selection stopped at the end of the line, so `echo` ends the line before the prompt. `list-buffers` lists them all, with their sizes. `set-buffer TEXT` makes one from the command line, and `paste-buffer -t TARGET` types one into a pane. In copy mode the arrow keys and Page Up and Page Down move, `q` leaves, and with Vi keys, Space starts a selection, Enter copies it, and `/` and `?` search.

## Configuring tmux

tmux reads `~/.tmux.conf`, or `~/.config/tmux/tmux.conf`, when its server starts, after the system's `/etc/tmux.conf`, if there is one. Each line is a tmux command, as you would type it at the command prompt. A common one:

```console runnable
$ cat > ~/.tmux.conf <<'EOF'
> set -g default-shell /usr/bin/bash
> set -g prefix C-a
> unbind C-b
> bind C-a send-prefix
> set -g base-index 1
> setw -g pane-base-index 1
> set -g history-limit 10000
> setw -g mode-keys vi
> set -g mouse on
> bind | split-window -h -c "#{pane_current_path}"
> bind - split-window -v -c "#{pane_current_path}"
> bind r source-file ~/.tmux.conf \; display "reloaded"
> EOF
```

- **`set -g prefix C-a`**: the prefix is Ctrl-A, which screen uses and many find easier to reach. **`unbind C-b`** takes Ctrl-B out of the keys after the prefix, and **`bind C-a send-prefix`** makes Ctrl-A Ctrl-A send a Ctrl-A to the program, which in Bash goes to the start of the line.
- **`set -g base-index 1`** and **`setw -g pane-base-index 1`**: windows and panes are numbered from 1, so the first window's key is next to the second's. `setw` is `set-window-option`, for options each window has.
- **`set -g history-limit 10000`**: each new pane keeps 10000 lines.
- **`setw -g mode-keys vi`**: Vi keys in copy mode.
- **`set -g mouse on`**: a click picks a pane or a window, dragging a border resizes, and the wheel scrolls into copy mode.
- **`bind |`** and **`bind -`**: the prefix and `|` splits side by side, `-` top and bottom, each in the current pane's directory, with `-c`, where the default keys open the new pane in the directory the session started in. `-` was `delete-buffer`, which this replaces.
- **`bind r`**: the prefix and `r` reads the file again and says so on the status line.

The server that is running read the file before it changed, and keeps its settings:

```console runnable
$ tmux show -g prefix
prefix C-b

$ tmux source-file ~/.tmux.conf

$ tmux show -g prefix
prefix C-a

$ tmux list-keys -T prefix C-a
bind-key -T prefix C-a send-prefix
```

`source-file` runs the file's commands in the running server. `list-keys -T prefix` lists the keys after the prefix, here only Ctrl-A's. A setting that applies when something is made takes effect only for what is made next: the windows already there keep their numbers, and a new session starts at 1:

```console runnable
$ tmux new -d -s fresh

$ tmux list-windows -t fresh -F '#{window_index} #{window_name}'
1 tmux
```

The name is `tmux` for the window's first moment, as it was for `work`'s: tmux names a window after the program in it, and looks again only now and then. A second later, `list-windows` says `bash`.

Attached, the prefix is now Ctrl-A. Ctrl-A 2 goes to window 2, `notes`, and Ctrl-A | splits it side by side:

```console runnable
$ tmux attach -t build
[detached (from session build)]
```

```text
learner@node1:~/lab/editors-and-terminal│learner@node1:~/lab/editors-and-termina
s/tmux-and-screen$                      │ls/tmux-and-screen$
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
[build] 0:editor  1:logs- 2:notes*                       "node1" 14:07 28-Oct-26
```

Ctrl-B now goes to the program, like any other key, and Ctrl-A d detached. `tmux -f FILE` starts a server with another file, and `tmux -L NAME` talks to another server, with its socket next to `default`. Together they try a file without touching your sessions:

```console runnable
$ tmux -L try -f ~/.tmux.conf start-server \; show -gv history-limit
10000

$ ls /tmp/tmux-$(id -u)/
default  try
```

`-v` prints an option's value alone. The `try` server ended with its command, as a server with no sessions does, and left its socket file.

## Ending sessions

`kill-pane`, `kill-window` and `kill-session` close what `-t` names, and end its programs with a hang-up. `kill-server` ends every session:

```console runnable
$ tmux kill-session -t build

$ tmux ls
fresh: 1 windows (created Wed Oct 28 14:07:30 2026)

$ tmux kill-server

$ tmux ls
no server running on /tmp/tmux-1000/default
```

## Sharing a session

A second terminal can attach to the same session, with `tmux attach -t work` in an `ssh` session from another machine, say, and both clients show the same windows and take keys: two people working in one shell. Each window takes the size of the client that used it last. `tmux list-clients` lists the clients, `tmux attach -r` attaches read-only, to watch, and `tmux attach -d` detaches every other client first, which is what you want when you left a session attached at work and reach it from home.

The socket decides who can reach a server: its directory is yours alone, so another user cannot. `tmux -S PATH` puts a server's socket where you say, and since tmux 3.3, the owner must also let another user in with `server-access -a USER`.

## GNU screen

Screen is older than tmux, from 1987, and does the same with other keys:

```console runnable
$ screen -v
Screen version 4.09.01 (GNU) 20-Aug-23
```

Screen starts the shell in `SHELL`, or `/bin/sh` when that is not in its environment, so here a plain `screen` opens `sh`. It starts with two pages about itself: Space shows the next, and Return ends them:

```console runnable
$ screen
[screen is terminating]
```

```text

GNU Screen version 4.09.01 (GNU) 20-Aug-23

Copyright (c) 2018-2023 Alexander Naumov, Amadeusz Slawinski
Copyright (c) 2015-2017 Juergen Weigert, Alexander Naumov, Amadeusz Slawinski
Copyright (c) 2010-2014 Juergen Weigert, Sadrul Habib Chowdhury
Copyright (c) 2008-2009 Juergen Weigert, Michael Schroeder, Micah Cowan,
Sadrul Habib Chowdhury
Copyright (c) 1993-2007 Juergen Weigert, Michael Schroeder
Copyright (c) 1987 Oliver Laumann


                  [Press Space for next page; Return to end.]
```

```text
$ ps -o pid,tty,comm
    PID TT       COMMAND
 152964 pts/1    sh
 152971 pts/1    ps
$
```

The `$` prompt is `sh`'s, and `ps` shows it. `exit` ended the shell, the only window, and screen with it. Screen reads `~/.screenrc` when it starts, after `/etc/screenrc`:

```console runnable
$ cat > ~/.screenrc <<'EOF'
> startup_message off
> shell -/usr/bin/bash
> defscrollback 10000
> hardstatus alwayslastline "%H | %-w%n*%t%+w"
> EOF
```

- **`startup_message off`**: no page at the start.
- **`shell -/usr/bin/bash`**: the shell each window starts, and the `-` in front starts it as a login shell, which reads `~/.profile`, as your terminal's does.
- **`defscrollback 10000`**: each window keeps 10000 lines, where `/etc/screenrc` sets 1024.
- **`hardstatus alwayslastline`**: a status line at the bottom, which screen does not show by default. In its string, `%H` is the host name, `%-w` the windows before the current one, `%n` and `%t` the current window's number and title, and `%+w` the windows after it.

`screen -S` names a session:

```console runnable
$ screen -S work
[detached from 152980.work]
```

```text
learner@node1:~/lab/editors-and-terminals/tmux-and-screen$












node1 | 0 bash  1*notes
```

Screen's prefix is **Ctrl-A**, which it calls the **command character**. Here the counter runs in window 0, Ctrl-A c made window 1, and Ctrl-A : opened screen's command line, where `title notes` named it. **Ctrl-A "** lists the windows:

```text
 Num Name                                                                  Flags

   0 bash
   1 notes









node1 | -*  0 bash  1 notes
```

While the list is open, the status line shows it as the current window, `-`. Enter picks one. **Ctrl-A S** splits the screen into two **regions**, top and bottom, and **Ctrl-A |** side by side. A new region is empty: **Ctrl-A Tab** moves into it, and Ctrl-A with a window's number shows that window there:

```text
learner@node1:~/lab/editors-and-terminals/tmux-and-screen$




   1 notes
tick 6
tick 7
tick 8



   0 bash
node1 | 0*bash  1 notes
```

Each region has a caption under it, with its window's number and title: the top region shows window 1, `notes`, and the bottom one window 0, where the counter runs. **Ctrl-A X** removes the current region, and **Ctrl-A Q** every other one. **Ctrl-A d** detached, and screen printed `[detached from 152980.work]`: the session's full name is its PID, a dot, and the name you gave.

```console runnable
$ screen -ls
There is a screen on:
	152980.work	(10/28/26 14:07:40)	(Detached)
1 Socket in /run/screen/S-learner.
```

`-ls` lists your sessions, when each started and whether a terminal has it attached. Screen's sockets are in `/run/screen/S-learner`, one for each session. `screen -r work` attaches again, `screen -r` alone when there is one session, and `screen -d -r work` detaches it from wherever it is attached first. `screen -x work` attaches while it is attached elsewhere too, to share it.

| Keys | Does |
|---|---|
| Ctrl-A d | detach |
| Ctrl-A c, Ctrl-A A | a new window; title the current one |
| Ctrl-A n, Ctrl-A p, Ctrl-A 0 to 9, Ctrl-A Ctrl-A | next, previous, that number, last window |
| Ctrl-A " , Ctrl-A w | choose from a list of windows; the list on the status line |
| Ctrl-A S, Ctrl-A \| | split top and bottom; side by side |
| Ctrl-A Tab, Ctrl-A X, Ctrl-A Q | next region; remove this region; remove every other |
| Ctrl-A k | kill the current window |
| Ctrl-A [, Ctrl-A ] | copy mode; paste |
| Ctrl-A H, Ctrl-A h | log the window to a file, on and off; write its screen to a file |
| Ctrl-A :, Ctrl-A ? | command line; list the keys |
| Ctrl-A a | send a Ctrl-A to the program |

In copy mode, Ctrl-A [, the keys are Vi's: the arrows or `h`, `j`, `k` and `l` move, Space marks the start and then the end of what to copy, and Ctrl-A ] pastes it.

### Commands from outside

`-X` sends a command to a session, the same commands as at Ctrl-A :, and `-p` picks the window. `hardcopy` writes a window's screen to a file:

```console runnable
$ screen -S work -p 0 -X hardcopy "$PWD/work0.txt"

$ grep tick work0.txt | tail -n 1
tick 10
```

`stuff` types into a window, as `tmux send-keys` does, with `\n` for Enter:

```console runnable
$ screen -S work -p 1 -X stuff 'date +%Y > year.txt\n'

$ sleep 0.5; cat year.txt
2026
```

Screen expands `$NAME` in a command from its own environment before the window sees it, so a `$` for the shell goes as `\$`.

`-d -m` starts a session detached, running the command you give in its window, and `-L` logs the window to a file, `screenlog.0` for window 0 unless `-Logfile` names one:

```console runnable
$ screen -d -m -S count -L -Logfile count.log seq 1 3

$ sleep 1; cat count.log
1
2
3
```

`seq` ended at once, and the session with it, leaving the log. Screen writes a log to its file every 10 seconds, not as the lines come: for a log to follow with `tail -f`, `logfile flush 1` in `~/.screenrc` writes it every second. In a session that runs, `screen -S NAME -X logfile flush 1` does the same once the 10 seconds already counting are up.

### Dead sessions

A session whose screen process died without cleaning up, killed or lost in a crash, leaves its socket behind. Kill one on purpose:

```console runnable
$ screen -d -m -S dead sleep 60

$ pkill -KILL -fx 'SCREEN -d -m -S dead sleep 60'

$ screen -ls
There are screens on:
	152980.work	(10/28/26 14:07:41)	(Detached)
	153056.dead	(10/27/26 09:35:00)	(Dead ???)
Remove dead screens with 'screen -wipe'.
2 Sockets in /run/screen/S-learner.

$ uptime -s
2026-10-27 09:34:59
```

The detached session runs as `SCREEN`, in capitals, with your command, which is what `pkill -f` matched, and `-x` makes it match the whole command line. `(Dead ???)` is a socket with no process behind it. Its time is not when it started but when the machine booted, as `uptime -s` prints it, give or take a second: screen counts a session's time from the boot, plus how long after it the session's process started, and this one has no process. The rounding moves a time by a second now and then, as it moves `work`'s between these listings.

```console runnable
$ screen -wipe
There are screens on:
	152980.work	(10/28/26 14:07:40)	(Detached)
	153056.dead	(10/27/26 09:34:59)	(Removed)
1 socket wiped out.
1 Socket in /run/screen/S-learner.

$ screen -S work -X quit

$ screen -ls
No Sockets found in /run/screen/S-learner.
```

`quit` ends the session and every window in it.

Screen is also a terminal for a serial line. `screen /dev/ttyUSB0 115200` opens a USB serial adapter at 115200 bits a second, to reach a router's or a board's console, and Ctrl-A k ends it:

```sh
screen /dev/ttyUSB0 115200
```

## tmux and screen side by side

| | tmux | screen |
|---|---|---|
| Start a named session | `tmux new -s NAME` | `screen -S NAME` |
| Start it detached, running CMD | `tmux new -d -s NAME CMD` | `screen -d -m -S NAME CMD` |
| List sessions | `tmux ls` | `screen -ls` |
| Attach | `tmux attach -t NAME` | `screen -r NAME` |
| Attach, detaching others | `tmux attach -d -t NAME` | `screen -d -r NAME` |
| Attach as well | `tmux attach -t NAME` | `screen -x NAME` |
| Prefix | Ctrl-B | Ctrl-A |
| Detach | prefix d | prefix d |
| New window | prefix c | prefix c |
| Split | prefix % and " | prefix \| and S |
| Send a command | `tmux COMMAND -t TARGET` | `screen -S NAME -X COMMAND` |
| Type into a window | `tmux send-keys -t TARGET` | `screen -S NAME -X stuff` |
| Read its screen | `tmux capture-pane -p -t TARGET` | `screen -S NAME -X hardcopy FILE` |
| Config | `~/.tmux.conf` | `~/.screenrc` |
| End a session | `tmux kill-session -t NAME` | `screen -S NAME -X quit` |

## The commands

| Command | Does |
|---|---|
| `tmux new -s NAME`, `-d`, `-n WINDOW` | a new session and attach; detached; its first window's name |
| `tmux ls`, `tmux attach -t NAME` | list the sessions; attach to one |
| `tmux new-window -t S -n NAME`, `split-window -h`, `-v` | a window; a pane beside, or under |
| `tmux list-windows`, `list-panes -s`, `-a`, `-F FORMAT` | windows; panes of a session, of the server; in your format |
| `tmux display -p -t TARGET FORMAT` | one format for one target |
| `tmux send-keys -t TARGET 'TEXT' Enter` | type into a pane |
| `tmux capture-pane -p`, `-S -` | a pane's screen; with its history |
| `tmux show-buffer`, `list-buffers`, `set-buffer`, `paste-buffer` | the paste buffers |
| `tmux show -g`, `-gv`, `set -g`, `setw -g` | read and set options |
| `tmux bind`, `unbind`, `list-keys -T prefix` | key bindings |
| `tmux source-file FILE`, `-f FILE`, `-L NAME`, `-S PATH` | read a config; start with one; another server; its socket |
| `tmux kill-pane`, `kill-window`, `kill-session`, `kill-server` | close them |
| `screen -S NAME`, `-ls`, `-r`, `-d -r`, `-x` | a session; list; attach; take over; share |
| `screen -d -m -S NAME CMD`, `-L -Logfile FILE` | start detached; log the window |
| `screen -S NAME -p N -X COMMAND` | a command for a session's window: `stuff`, `hardcopy`, `quit` |
| `screen -wipe` | remove dead sessions |
| `screen DEVICE SPEED` | a terminal on a serial line |

```quiz
id: tm-detach
question: "You start a build in a tmux session over ssh, and the connection drops. What happened to the build?"
options:
  - "It got the hang-up with the ssh session and stopped"
  - text: "It is still running: its terminal belongs to the tmux server, which the hang-up does not reach"
    correct: true
  - "It is paused until you attach again"
  - "tmux restarts it when you attach"
explanation: "The kernel hangs up on the session of the terminal that went, and the tmux server is in a session of its own, with no terminal. Log in again and tmux attach."
```

```quiz
id: tm-target
question: "Which pane is  -t build:logs.1 ?"
options:
  - "Window 1 of session logs"
  - text: "Pane 1 of the window named logs, in session build"
    correct: true
  - "The pane with the ID %1"
  - "Line 1 of the history of the pane logs"
explanation: "A target is session:window.pane. Each part is a name or an index, and a pane's ID, such as %1, is a target on its own."
```

```quiz
id: tm-source
question: "You add  set -g prefix C-a  to ~/.tmux.conf, and a session you attach to still takes Ctrl-B. Why?"
options:
  - "The line needs setw, not set"
  - "tmux only reads the file after a reboot"
  - text: "The server was already running and read the file when it started; tmux source-file ~/.tmux.conf runs it again"
    correct: true
  - "Ctrl-A is screen's, so tmux cannot use it"
explanation: "tmux reads its config once, when its server starts. source-file runs the file in the running server, and a new server reads it anyway."
```

```quiz
id: sc-dead
question: "screen -ls  lists  12345.build  as  (Dead ???) . What is it?"
options:
  - "A session that is still running, but whose terminal closed"
  - "A session that another user attached to"
  - text: "A socket left by a screen process that died without cleaning up; screen -wipe removes it"
    correct: true
  - "A session waiting for its first window"
explanation: "Each session has a socket in /run/screen/S-USER. When the process behind one is gone, the socket stays, and screen -wipe clears it. A detached session that runs is (Detached)."
```

```mistakes
- **Closing the terminal to leave a session.** It works, the session lives on, but the habit is the prefix and `d`. `exit` in the last window ends the session and its programs.
- **Changing `~/.tmux.conf` and expecting it to apply.** The running server read it when it started. Run `tmux source-file ~/.tmux.conf`, or bind a key to it.
- **Nesting sessions by accident.** `tmux` in a pane says `sessions should be nested with care`. Switch sessions with Ctrl-B s, or detach first.
- **`send-keys` without `Enter`.** The text sits at the prompt. `Enter` is a key name, an argument of its own, not `\n`.
- **A `$` in `screen -X stuff`.** Screen expands it from its own environment first. Write `\$` for the shell's.
- **Reading a screen log as it is written.** Screen writes a log to its file every 10 seconds. Set `logfile flush 1` for every second.
- **Leaving dead sessions.** A crash leaves `(Dead ???)` sockets in `screen -ls`. `screen -wipe` clears them.
```

## Practice

These tasks run in your sandbox. Each one works in `~/lab/editors-and-terminals/tmux-and-screen`. Then press **Check my work**.

```task
id: tm-conf
title: A tmux of your own
goal: |
  Write `~/.tmux.conf` so that every tmux server you start has:

  - Ctrl-A as its prefix, and Ctrl-B no longer bound after it
  - the prefix pressed twice, Ctrl-A Ctrl-A, going to the last window, and Ctrl-A a sending a Ctrl-A to the program
  - windows numbered from 1, and numbered again when one closes, so that they never skip a number
  - 10000 lines of history in each pane
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/tmux-and-screen
  rm -f /home/learner/.tmux.conf
hints:
  - '`set -g prefix C-a` and `unbind C-b`, as in the lesson. `last-window` is the command Ctrl-B l runs by default, and `send-prefix` sends the prefix on.'
  - 'Windows are numbered from `base-index`, and the option `renumber-windows` numbers them again when one closes.'
  - 'Try the file without touching your sessions: `tmux -L try -f ~/.tmux.conf start-server \; show -gv prefix`.'
checks:
  - name: The prefix is Ctrl-A
    run: |-
      tmux -L chk kill-server 2>/dev/null; tmux -L chk -f /home/learner/.tmux.conf start-server \; show -gv prefix
    expect: |
      C-a
  - name: Ctrl-B is not bound after the prefix
    run: |-
      tmux -L chk kill-server 2>/dev/null; tmux -L chk -f /home/learner/.tmux.conf start-server \; list-keys -T prefix | grep -cw 'C-b'
    expect: |
      0
  - name: Ctrl-A Ctrl-A goes to the last window, and Ctrl-A a sends the prefix
    run: |-
      tmux -L chk kill-server 2>/dev/null; tmux -L chk -f /home/learner/.tmux.conf start-server \; list-keys -T prefix C-a \; list-keys -T prefix a
    expect: |
      bind-key -T prefix C-a last-window
      bind-key -T prefix a send-prefix
  - name: Windows start at 1 and close up when one closes
    run: |-
      tmux -L chk kill-server 2>/dev/null; tmux -L chk -f /home/learner/.tmux.conf new-session -d -s chk \; new-window -t chk \; new-window -t chk \; kill-window -t chk:2 \; list-windows -t chk -F '#{window_index}' \; kill-server
    expect: |
      1
      2
  - name: Each pane keeps 10000 lines
    run: |-
      tmux -L chk kill-server 2>/dev/null; tmux -L chk -f /home/learner/.tmux.conf start-server \; show -gv history-limit
    expect: |
      10000
solution: |
  cat > ~/.tmux.conf <<'EOF'
  set -g prefix C-a
  unbind C-b
  bind C-a last-window
  bind a send-prefix
  set -g base-index 1
  set -g renumber-windows on
  set -g history-limit 10000
  EOF
  tmux -L try -f ~/.tmux.conf start-server \; show -gv prefix
```

```task
id: tm-layout
title: A session to come back to
goal: |
  Leave a tmux session named `lab` running, detached, with two windows: the first named `edit`, and the second named `watch`, split into two panes side by side, with `top` running in the right one.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/tmux-and-screen
  tmux kill-session -t lab 2>/dev/null || :
hints:
  - '`tmux new -d -s lab -n edit` makes the session and its first window without attaching, and `tmux new-window -t lab -n watch` the second.'
  - '`tmux split-window -h -t lab:watch` splits it side by side. A command after it runs in the new pane, or type `top` into the pane with `send-keys`.'
  - 'Attached, Ctrl-B c, Ctrl-B , and Ctrl-B % do the same. Detach with Ctrl-B d before you press Check, and see it with `tmux list-panes -t lab:watch`.'
checks:
  - name: lab has the windows edit, with one pane, and watch, with two
    run: |-
      tmux list-windows -t lab -F '#{window_name} #{window_panes}'
    expect: |
      edit 1
      watch 2
  - name: watch's panes are side by side
    run: |-
      tmux list-panes -t lab:watch -F '#{pane_top}' | sort -u | wc -l
    expect: |
      1
  - name: top runs in the right pane
    run: |-
      tmux list-panes -t lab:watch -F '#{pane_left} #{pane_current_command}' | sort -n | tail -n 1 | cut -d' ' -f2
    expect: |
      top
  - name: lab is detached
    run: |-
      tmux list-sessions -F '#{session_name} #{session_attached}' | grep '^lab '
    expect: |
      lab 0
solution: |
  cd ~/lab/editors-and-terminals/tmux-and-screen
  tmux new -d -s lab -n edit
  tmux new-window -t lab -n watch
  tmux split-window -h -t lab:watch top
  tmux list-windows -t lab
```

```task
id: sc-job
title: A job screen logs
goal: |
  Start a GNU screen session named `job`, detached, that runs `vmstat 1`, which prints the system's figures every second. Log its window to `job.log` in `~/lab/editors-and-terminals/tmux-and-screen`, written to the file every second, so that `tail -f job.log` follows it.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/tmux-and-screen
  for s in $(screen -ls | sed -nE 's/^[[:space:]]+([0-9]+\.job)[[:space:]].*/\1/p'); do screen -S "$s" -X quit; done
  screen -wipe >/dev/null 2>&1 || :
  rm -f /home/learner/lab/editors-and-terminals/tmux-and-screen/job.log
hints:
  - '`screen -d -m -S job COMMAND` starts it detached, and `-L -Logfile job.log` logs window 0 to that file. Start it in the lab directory.'
  - 'Screen writes a log every 10 seconds unless `logfile flush 1` in `~/.screenrc` says every second. `screen -S job -X logfile flush 1` sets it in a running session too, and the log goes to every second after the 10 seconds already counting.'
  - '`screen -ls` shows the session as `(Detached)`, and `screen -S job -X quit` ends it, to start again.'
checks:
  - name: job is a detached screen session
    run: |-
      screen -ls | grep -cE '^[[:space:]]+[0-9]+\.job[[:space:]].*\(Detached\)'
    expect: |
      1
  - name: job.log holds vmstat's output
    run: |-
      f=/home/learner/lab/editors-and-terminals/tmux-and-screen/job.log; v='^procs|^ *[0-9]+( +[0-9]+){14}'; i=0; until grep -qE "$v" "$f" 2>/dev/null || [ $i -ge 150 ]; do sleep 0.1; i=$((i + 1)); done; if grep -qE "$v" "$f" 2>/dev/null; then echo "vmstat's figures"; else echo "no vmstat line in $f after 15 s: $(wc -c < "$f" 2>&1)"; fi
    expect: |
      vmstat's figures
  - name: job.log grows every second
    run: |-
      f=/home/learner/lab/editors-and-terminals/tmux-and-screen/job.log; a=$(wc -c < "$f"); i=0; while [ "$(wc -c < "$f")" -le "$a" ] && [ $i -lt 120 ]; do sleep 0.1; i=$((i + 1)); done; b=$(wc -c < "$f"); i=0; while [ "$(wc -c < "$f")" -le "$b" ] && [ $i -lt 25 ]; do sleep 0.1; i=$((i + 1)); done; if [ "$(wc -c < "$f")" -gt "$b" ]; then echo every second; else echo "no new line in 2.5 s after the log last grew, at $b bytes"; fi
    expect: |
      every second
solution: |
  cd ~/lab/editors-and-terminals/tmux-and-screen
  echo 'logfile flush 1' >> ~/.screenrc
  screen -d -m -S job -L -Logfile job.log vmstat 1
  screen -ls
```
