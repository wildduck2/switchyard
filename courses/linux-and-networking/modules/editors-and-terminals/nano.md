---
id: nano
title: "nano"
summary: "Edit files with nano, the editor that shows its own keys. Read its screen, save with Ctrl+O and quit with Ctrl+X, move, cut and paste lines, undo, and search and replace. Start it at a line, read-only or restricted, see what Ubuntu's /etc/nanorc turns on, and set your own options in ~/.nanorc. Then choose the editor that crontab -e, git commit, less and Bash open for you, with VISUAL, EDITOR and select-editor, and see what Debian's sensible-editor and the editor command fall back to."
minutes: 40
objectives:
  - Open a file in `nano`, read its title bar, status line and help lines, save with Ctrl+O and quit with Ctrl+X
  - Move, cut, paste and undo, and search and replace with nano's keys
  - Start `nano` at a line, read-only or restricted, and set options in `~/.nanorc`
  - Choose the editor other programs open for you with `VISUAL`, `EDITOR` and `select-editor`, and know what `sensible-editor` and `editor` fall back to
sources:
  - title: "The GNU nano manual"
    url: https://www.nano-editor.org/dist/latest/nano.html
  - title: "nanorc(5)"
    url: https://www.nano-editor.org/dist/latest/nanorc.5.html
  - title: "sensible-editor(1)"
    url: https://manpages.debian.org/unstable/sensible-utils/sensible-editor.1.en.html
  - title: "select-editor(1)"
    url: https://manpages.debian.org/unstable/sensible-utils/select-editor.1.en.html
  - title: "LPIC-1 objective 103.8"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "The nano cheatsheet"
    url: https://www.nano-editor.org/dist/latest/cheatsheet.html
    kind: docs
    note: "Every default key binding of the current nano on one page, grouped by what it does."
---

## Two editors on every machine

Configuration on Linux lives in text files, and you often have nothing but a terminal to change them: over SSH, in a container, on a server with no desktop. So every distribution ships at least one editor that runs in the terminal. Ubuntu ships two. **nano** is small and shows its keys on the screen. **Vim**, started as `vi`, is everywhere and fast once learned, and the next four lessons are about it. This lesson is nano.

```console runnable
$ mkdir -p ~/lab/editors-and-terminals/nano

$ cd ~/lab/editors-and-terminals/nano

$ nano --version
 GNU nano, version 8.7.1
 (C) 2026 the Free Software Foundation and various contributors
 Compiled options: --disable-libmagic --enable-utf8

$ readlink -f /usr/bin/editor /usr/bin/pico /usr/bin/rnano
/usr/bin/nano
/usr/bin/nano
/usr/bin/nano
```

The first line is the version, 8.7.1. **Compiled options** lists the features this build has. **`readlink -f`** follows each name to the file it ends at, and all three end at nano. **`editor`** is Debian's name for "the system's editor", and it points at nano here; the end of this lesson shows how it is chosen. **`pico`** is the editor of the Pine mail program, which nano was written to replace, and the name is kept so old habits work. **`rnano`** is nano in restricted mode, shown below.

## The screen

Open a file that does not exist yet:

```console runnable
$ nano notes.txt
```

nano takes over the whole terminal. In a terminal 12 lines tall it looks like this:

```text
  GNU nano 8.7.1                       notes.txt








                                  [ New File ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

- **The title bar**, at the top, shows the version and the file's name.
- **The edit area** is the rest, empty for a new file.
- **The status line**, third from the bottom, shows messages. `[ New File ]` says there is no `notes.txt` yet. nano writes it only when you save.
- **The help lines**, the last two, list the most used keys. **`^`** means Ctrl, so `^X Exit` is Ctrl+X. Further on you meet **`M-`**, for Meta: hold Alt, or press Esc and then the key.

Type three lines, pressing Enter after the first two:

```text
  GNU nano 8.7.1                       notes.txt *
milk
bread
eggs





                                  [ New File ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

The **`*`** after the name says the text has changed since it was read or saved. Ubuntu's `/etc/nanorc` turns that mark on, as shown later. Press **Ctrl+O**, Write Out:

```text
  GNU nano 8.7.1                       notes.txt *
milk
bread
eggs





Write to File: notes.txt
^G Help         M-D DOS Format  M-A Append      M-B Backup File ^T Browse
^C Cancel       M-M Mac Format  M-P Prepend     ^Q Discard buffer
```

The prompt offers the name the file has. Press **Enter** to write to it, or type another name first to write a copy. The help lines changed for the prompt: **M-D** writes DOS line endings, CR and LF, **M-A** and **M-P** add the text to the end or the start of the file instead of replacing it, **M-B** keeps the old file as a backup, **^T** browses for a name, and **^C** cancels. Press Enter:

```text
  GNU nano 8.7.1                       notes.txt
milk
bread
eggs





                               [ Wrote 3 lines ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

The `*` is gone, and the status line counts the lines written. Now type ` and cheese` at the end of the last line and press **Ctrl+X** to exit. The text has changed since the save, so nano asks:

```text
  GNU nano 8.7.1                       notes.txt *
milk
bread
eggs and cheese





Save modified buffer?
 Y Yes
 N No           ^C Cancel
```

**Y** saves first, asking for the name as Ctrl+O does, **N** quits and throws the change away, and **^C** goes back to the text. Press **N**, and the terminal is the shell's again, as it was before:

```console runnable
$ cat -A notes.txt
milk$
bread$
eggs$
```

` and cheese` was never written. **`cat -A`** shows the end of each line as `$`, so you can see nano ended the last line with a newline, as text tools expect.

## Moving, cutting and undoing

The arrow keys, Home, End, Page Up and Page Down move as anywhere else. The help lines show nano's own keys for the rest:

| Key | Does |
|---|---|
| Ctrl+A, Ctrl+E | the start, the end of the line |
| Ctrl+Y, Ctrl+V | a screen up, a screen down |
| M-\\, M-/ | the first line, the last line |
| Ctrl+/ or Ctrl+_ | go to a line, and a column after a comma |
| Ctrl+C | show where the cursor is |
| Ctrl+K | cut the line, or the marked text; Ctrl+K again adds the next line |
| Ctrl+U | paste what was cut |
| M-6 | copy the line, or the marked text |
| M-A or Ctrl+6 | start marking text from the cursor |
| M-U, M-E | undo, redo |
| Ctrl+G | the help text, all keys; Ctrl+X closes it |

Move `milk` to the end of the list. Open the file again:

```console runnable
$ nano notes.txt
```

The cursor starts on line 1. Press **Ctrl+C** to see where it is:

```text
  GNU nano 8.7.1                       notes.txt
milk
bread
eggs





            [ line  1/4 (25%), col  1/ 5 ( 20%), char  0/16 ( 0%) ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

The cursor is on **line** 1 of 4, in **column** 1 of the 5 places on the line, its four letters and the place after them, and before **character** 0 of the 16 in the file: nano counts characters from 0, and the newlines too. Line 4 is the empty line after the last newline, where a new line would go. Press **Ctrl+K**: `milk` is cut, and `bread` moves up. Press **M-/** for the last line, the empty one, and **Ctrl+U** to paste:

```text
  GNU nano 8.7.1                       notes.txt *
bread
eggs
milk






^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

Press **Ctrl+O**, **Enter** and **Ctrl+X** to save and quit:

```console runnable
$ cat notes.txt
bread
eggs
milk
```

## Searching and replacing

Make a longer file:

```console runnable
$ printf 'web1 http://10.0.0.11 active\nweb2 http://10.0.0.12 active\ndb1 tcp://10.0.0.21 retired\ncache1 http://10.0.0.31 active\n' > servers.txt

$ nano servers.txt
```

Press **Ctrl+F**, Where Is, and nano asks what to find:

```text
  GNU nano 8.7.1                      servers.txt
web1 http://10.0.0.11 active
web2 http://10.0.0.12 active
db1 tcp://10.0.0.21 retired
cache1 http://10.0.0.31 active




Search:
^G Help         M-C Case Sens   M-B Backwards   ^P Older        ^T Go To Line
^C Cancel       M-R Reg.exp.    ^R Replace      ^N Newer
```

Type `active` and press **Enter**. The cursor jumps to the first `active` after it, on line 1. **M-F** finds the next one, on line 2, and **M-B** goes back. **Ctrl+B** starts a search backwards. Before version 8.0, nano searched with **Ctrl+W**, and that key still works.

A replacement starts at the cursor, so press **M-\\** for the first line. Then, to change every `http://` to `https://`, press **Ctrl+\\**, Replace. nano asks for the text to find:

```text
  GNU nano 8.7.1                      servers.txt
web1 http://10.0.0.11 active
web2 http://10.0.0.12 active
db1 tcp://10.0.0.21 retired
cache1 http://10.0.0.31 active




Search (to replace) [active]:
^G Help             M-C Case Sens       M-B Backwards       ^P Older
^C Cancel           M-R Reg.exp.        ^R No Replace       ^N Newer
```

The brackets hold the last search, which Enter alone would use again. Type `http://` and press Enter, then type `https://` at the next prompt, `Replace with:`, and press Enter. nano stops at the first match and asks:

```text
  GNU nano 8.7.1                      servers.txt
web1 http://10.0.0.11 active
web2 http://10.0.0.12 active
db1 tcp://10.0.0.21 retired
cache1 http://10.0.0.31 active




Replace this instance?
 Y Yes           A All
 N No           ^C Cancel
```

**Y** replaces this one and goes on to the next, **N** skips it, **A** replaces it and all the rest without asking, and **^C** stops. Press **A**:

```text
  GNU nano 8.7.1                      servers.txt *
web1 https://10.0.0.11 active
web2 https://10.0.0.12 active
db1 tcp://10.0.0.21 retired
cache1 https://10.0.0.31 active




                           [ Replaced 3 occurrences ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

Three of the four lines had `http://`. **M-U** would undo the replacements one at a time. Save and quit with **Ctrl+O**, **Enter**, **Ctrl+X**:

```console runnable
$ cat servers.txt
web1 https://10.0.0.11 active
web2 https://10.0.0.12 active
db1 tcp://10.0.0.21 retired
cache1 https://10.0.0.31 active
```

## Other ways to start nano

**`+N`** opens a file at line `N`. **`-l`**, or `--linenumbers`, numbers the lines:

```console runnable
$ nano -l +3 servers.txt
```

```text
  GNU nano 8.7.1                      servers.txt
 1 web1 https://10.0.0.11 active
 2 web2 https://10.0.0.12 active
 3 db1 tcp://10.0.0.21 retired
 4 cache1 https://10.0.0.31 active
 5



                                [ Read 4 lines ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

The cursor is on line 3. Ubuntu also turns on **colon parsing**, so `nano servers.txt:3` opens at line 3 too. Press Ctrl+X. **`-v`**, or `--view`, opens the file read-only:

```console runnable
$ nano -v servers.txt
```

Type any letter:

```text
  GNU nano 8.7.1                       servers.txt                        View
web1 https://10.0.0.11 active
web2 https://10.0.0.12 active
db1 tcp://10.0.0.21 retired
cache1 https://10.0.0.31 active




                        [ Key is invalid in view mode ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

Nothing can change. Press Ctrl+X. **`rnano`**, or `nano -R`, is **restricted**: it edits only the files named on its command line, and cannot open, write to or run anything else, for a program that hands a user an editor and nothing more. Press **Ctrl+R**, Read File, which in nano inserts another file:

```console runnable
$ rnano servers.txt
```

```text
  GNU nano 8.7.1                      servers.txt
web1 https://10.0.0.11 active
web2 https://10.0.0.12 active
db1 tcp://10.0.0.21 retired
cache1 https://10.0.0.31 active




                [ This function is disabled in restricted mode ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^C Location  M-U Undo
^X Exit      ^J Justify   ^\ Replace   ^U Paste     ^/ Go To LineM-E Redo
```

The help lines have no ^R Read File and no ^T Execute, and show undo and redo in their place. Press Ctrl+X. One more key belongs here: **Ctrl+T Ctrl+Z** suspends nano and gives you the shell, and **`fg`** brings nano back. Older versions suspended with a plain Ctrl+Z. Try it, and look at the folder while nano waits:

```console runnable
$ nano servers.txt


Use "fg" to return to nano.

[1]+  Stopped                    nano servers.txt

$ ls -a
.  ..  .servers.txt.swp  notes.txt  servers.txt

$ nano servers.txt
```

`.servers.txt.swp` is nano's **lock file**. While one nano has a file open, it keeps this file beside it, with its user name and process ID, and a second nano warns before you edit the same file twice:

```text









File ...t is being edited by learner (with nano 8.7.1, PID 88029); open anyway?
 Y Yes
 N No           ^C Cancel
```

The name is cut with `...` to fit the terminal's width. Press **^C**: the second nano gives up, and the first one is still waiting. Bring it back with `fg`, then quit with Ctrl+X:

```console runnable
$ fg
nano servers.txt

$ ls -a
.  ..  notes.txt  servers.txt
```

The lock file went with the nano that made it.

## Settings: /etc/nanorc and ~/.nanorc

nano reads **`/etc/nanorc`** for every user, then **`~/.nanorc`**, or `~/.config/nano/nanorc`, for you. Most lines in Ubuntu's are comments. These are the ones it turns on:

```console runnable
$ grep -n '^set\|^include' /etc/nanorc
55:set colonparsing
76:set historylog
90:set locking
181:set stateflags
252:include "/usr/share/nano/*.nanorc"
```

- **`colonparsing`**: `name:3` opens at line 3, as above.
- **`historylog`**: nano remembers your searches and replacements, in `~/.local/share/nano/search_history`, and the up arrow at a search prompt brings them back.
- **`locking`**: the lock files above.
- **`stateflags`**: the `*` after a changed file's name, and letters at the right of the title bar for modes that are on, such as `I` for auto-indent.
- **`include`**: the `.nanorc` files in `/usr/share/nano` color the text of each kind of file, shell scripts, YAML and so on, by its name or its first line.

Most `set` options in `nanorc(5)` are also options on the command line, under the same long name: `set linenumbers` is `--linenumbers`, or `-l`. Put the ones you always want in `~/.nanorc`:

```console runnable
$ printf 'set linenumbers\nset tabsize 4\nset tabstospaces\nset autoindent\n' > ~/.nanorc

$ nano servers.txt
```

```text
  GNU nano 8.7.1                      servers.txt                        I
 1 web1 https://10.0.0.11 active
 2 web2 https://10.0.0.12 active
 3 db1 tcp://10.0.0.21 retired
 4 cache1 https://10.0.0.31 active
 5



                                [ Read 4 lines ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

- **`linenumbers`** numbers the lines, as `-l` did.
- **`tabsize 4`** shows a tab four columns wide instead of eight.
- **`tabstospaces`** types spaces when you press Tab, so files that must not have tabs get none.
- **`autoindent`** starts a new line with the spaces at the start of the one above, which is what the `I` at the top right says.

Press Ctrl+X. **`-f FILE`**, `--rcfile`, reads only `FILE`, which tries out a setting without touching your own. Try one with a typo:

```console runnable
$ echo 'set linenumber' > try.nanorc

$ nano -f try.nanorc servers.txt
Error in /home/learner/lab/editors-and-terminals/nano/try.nanorc on line 1: Unknown option: linenumber
```

```text
  GNU nano 8.7.1                     servers.txt
web1 https://10.0.0.11 active
web2 https://10.0.0.12 active
db1 tcp://10.0.0.21 retired
cache1 https://10.0.0.31 active




   [ Mistakes in '/home/learner/lab/editors-and-terminals/nano/try.nanorc' ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

A mistake does not stop nano: it opens the file without that setting, and the status line says the rc file has mistakes. Press Ctrl+X, and nano prints each one with its file and line as it exits, which is the `Error in …` line in the block above. **`nano -I`**, `--ignorercfiles`, reads no nanorc at all, to tell whether a setting or nano is the problem.

## The editor other programs open

Many programs open an editor for you: `crontab -e` for your scheduled jobs, `git commit` for its message, `visudo` and `sudoedit` for files only root may change, `systemctl edit`, **`v`** in `less`, and Bash's **`fc`**, which edits the last command. They ask two environment variables, in this order:

- **`VISUAL`**, the full-screen editor you want.
- **`EDITOR`**, the editor for when no full-screen one can run. Programs from the days of printing terminals asked for a line editor such as `ed` here. Today the two are usually set to the same program.

Neither is set here yet:

```console runnable
$ echo "VISUAL=$VISUAL EDITOR=$EDITOR"
VISUAL= EDITOR=

$ git var GIT_EDITOR
editor

$ VISUAL=vim git var GIT_EDITOR
vim
```

**`git var GIT_EDITOR`** prints the editor `git commit` would open. With neither set, it is `editor`, Debian's command, which is nano. Set for one command, `VISUAL` wins. Bash's **Ctrl+X Ctrl+E** asks the same variables. Type `echo hello`, but instead of Enter press Ctrl+X and then Ctrl+E:

```text
  GNU nano 8.7.1                  /tmp/bash-fc.yQskrl
echo hello







                                [ Read 1 line ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

Bash wrote the line to a temporary file in `/tmp` and opened it in nano, because neither variable is set. Change it if you like, then save and quit with Ctrl+O, Enter, Ctrl+X: Bash shows the command the file holds now and runs it. Left as it was, that is:

```console
$ echo hello
echo hello
hello
```

**`sensible-editor`** is Debian's answer for scripts that need an editor: `VISUAL`, then `EDITOR`, then the choice in `~/.selected_editor`, then `editor`, `nano` and `vi`. When you have chosen nothing at all, it asks you first:

```console runnable
$ sensible-editor notes.txt
Select an editor.  To change later, run select-editor again.
  1. /bin/nano        <---- easiest
  2. /usr/bin/vim.basic
  3. /usr/bin/nvim

Choose 1-3 [1]:
```

**`select-editor`** made that menu. It lists the editors installed, marks nano as the easiest, and writes your answer to **`~/.selected_editor`**. The number in brackets is the default, and Enter took it: nano opened. Ctrl+X quits it. Choose Vim instead, by running `select-editor` itself and typing 2:

```console runnable
$ select-editor
Select an editor.  To change later, run select-editor again.
* 1. /bin/nano        <---- easiest
  2. /usr/bin/vim.basic
  3. /usr/bin/nvim

Choose 1-3 [1]: 2

$ cat ~/.selected_editor
# Generated by /usr/bin/select-editor
SELECTED_EDITOR="/usr/bin/vim.basic"
```

The **`*`** marked the choice saved before. The file is shell code, one variable that `sensible-editor` reads. The variables still come first:

```console runnable
$ VISUAL=nano sensible-editor notes.txt
```

That opened nano, though the file says Vim. Ctrl+X quits. To keep `VISUAL` and `EDITOR` for every program, export them in **`~/.profile`**, which a login reads once and which every program started from that login inherits:

```console runnable
$ printf 'export VISUAL=vim\nexport EDITOR=vim\n' >> ~/.profile

$ bash -l -c 'echo "VISUAL=$VISUAL EDITOR=$EDITOR"'
VISUAL=vim EDITOR=vim
```

**`bash -l -c`** starts a new login shell that reads `~/.profile`, which is what your next login does. This terminal read `~/.profile` before the change and has neither, until you log in again or run `. ~/.profile`.

The last fallback, the **`editor`** command, is set for the whole machine with `update-alternatives`, the same tool that made `vi` mean Vim here:

```console runnable
$ update-alternatives --display editor | head -n 3
editor - auto mode
  link best version is /bin/nano
  link currently points to /bin/nano

$ update-alternatives --display editor | grep priority
/bin/nano - priority 40
/usr/bin/nvim - priority 30
/usr/bin/vim.basic - priority 30
```

**auto mode** means the program with the highest **priority** wins: nano's is 40, Neovim's and Vim's 30. `/bin/nano` is the same file as `/usr/bin/nano`, since `/bin` is a link to `/usr/bin`. `sudo update-alternatives --config editor` would choose by hand, for every user, and changes `/etc/alternatives`; this course keeps the machine's files as they are, so that runs only in a lab machine. For your own account, the variables are the way.

## The commands

| Command | Does |
|---|---|
| `nano FILE` | edit `FILE`, creating it when you save |
| Ctrl+O, Ctrl+X | write out; exit, asking to save a changed file |
| Ctrl+K, Ctrl+U, M-6 | cut the line; paste; copy the line |
| M-U, M-E | undo, redo |
| Ctrl+F, Ctrl+B, M-F, M-B | search forward, backward; the next, the previous match |
| Ctrl+\\ | search and replace, with Y, N, A and ^C at each match |
| Ctrl+/, Ctrl+C, Ctrl+G | go to a line; where the cursor is; help |
| Ctrl+T Ctrl+Z | suspend nano; `fg` resumes it |
| `nano +N`, `-l`, `-v`, `-I` | start at line `N`; number lines; read-only; ignore the nanorc files |
| `rnano`, `nano -R` | restricted: only the files named, no shell |
| `/etc/nanorc`, `~/.nanorc` | everyone's settings, then yours: `set linenumbers`, `set tabsize 4` |
| `VISUAL`, `EDITOR` | the editor programs open for you, `VISUAL` first |
| `select-editor`, `~/.selected_editor` | choose the editor `sensible-editor` opens |
| `sensible-editor FILE` | open the editor the variables, your choice or the machine name |
| `editor`, `update-alternatives --display editor` | the machine's default editor, and how it was chosen |

```quiz
id: na-meta
question: "nano's help lines show  M-U Undo. How do you press it?"
options:
  - "Ctrl and U together"
  - "Shift and U together"
  - text: "Alt and U together, or Esc and then U"
    correct: true
  - "U, then Enter"
explanation: "^ stands for Ctrl and M- for Meta, which is Alt on a PC keyboard. Pressing Esc first and then the key sends the same thing, which helps where a terminal or a browser takes Alt for itself."
```

```quiz
id: na-quit-changed
question: "You changed a file in nano and press Ctrl+X. nano asks  Save modified buffer?  What does N do?"
options:
  - "Goes back to the text"
  - "Saves to a new name"
  - text: "Quits without writing the changes since the last save"
    correct: true
  - "Saves and quits"
explanation: "Y writes first, asking for the name, N quits and drops the unsaved changes, and ^C cancels the exit."
```

```quiz
id: na-visual-order
question: "VISUAL=nano and EDITOR=vim are both set, and ~/.selected_editor chooses /bin/ed. Which editor does sensible-editor open?"
options:
  - text: "nano"
    correct: true
  - "vim"
  - "ed"
  - "The editor command's choice"
explanation: "sensible-editor tries VISUAL, then EDITOR, then the choice select-editor wrote, then editor, nano and vi. The first one set wins."
```

```quiz
id: na-profile
question: "You add  export VISUAL=vim  to ~/.profile, and git commit in the same terminal still opens nano. Why?"
options:
  - "git reads only GIT_EDITOR"
  - text: "This shell read ~/.profile when it started, before the line was there"
    correct: true
  - "~/.profile is read only by graphical logins"
  - "export does not work in ~/.profile"
explanation: "~/.profile is read once, at login. A new login has VISUAL, and so does this shell after  . ~/.profile ."
```

```mistakes
- **Pressing Ctrl+Z to suspend.** Since nano 8 it is Ctrl+T Ctrl+Z, and `fg` comes back. A plain Ctrl+Z only says so on the status line.
- **Saving a configuration file with DOS line endings.** M-D at the Write Out prompt writes CR and LF, which many programs read as part of the value. Leave it off for Linux files.
- **Two editors on one file.** The second save wins and the first is lost. nano's lock file warns you; answer No and find the other one.
- **Setting `EDITOR` but not `VISUAL`.** Programs ask `VISUAL` first, so an old `VISUAL` from somewhere else wins. Set both.
- **An exported variable typed at the prompt.** It lasts until the terminal closes. Put it in `~/.profile` to keep it.
- **Changing `editor` for one user with `update-alternatives`.** It changes every user's default and needs root. Your own choice is `VISUAL`, `EDITOR` or `select-editor`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/editors-and-terminals/nano`.

```task
id: na-fix-servers
title: Fix the server list
goal: |
  `~/lab/editors-and-terminals/nano/sites.txt` lists web servers, one a line. Edit it in nano, and save it under the same name, so that:
  - the line of the server that is `retired` is gone,
  - every `http://` is `https://`,
  - a last line `cache2 https://10.0.0.32 active` follows the others.
  Change nothing else.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/nano
  cd /home/learner/lab/editors-and-terminals/nano && printf 'web1 http://10.0.0.11 active\nweb2 http://10.0.0.12 retired\ndb1 tcp://10.0.0.21 active\ncache1 http://10.0.0.31 active\n' > sites.txt
hints:
  - 'In nano, Ctrl+K cuts the line the cursor is on.'
  - 'Ctrl+\\ replaces: type `http://`, Enter, `https://`, Enter, then A for all.'
  - 'M-/ goes to the empty last line, where you can type the new one. Ctrl+O and Enter save.'
checks:
  - name: sites.txt has the new list
    run: cat /home/learner/lab/editors-and-terminals/nano/sites.txt
    expect: |
      web1 https://10.0.0.11 active
      db1 tcp://10.0.0.21 active
      cache1 https://10.0.0.31 active
      cache2 https://10.0.0.32 active
solution: |
  cd ~/lab/editors-and-terminals/nano
  sed -i -e '/ retired$/d' -e 's|http://|https://|' sites.txt
  echo 'cache2 https://10.0.0.32 active' >> sites.txt
  cat sites.txt
```

```task
id: na-nanorc
title: Your own nanorc
goal: |
  Write `~/.nanorc` so that nano always numbers the lines, always shows the cursor's position on the status line, shows a line too long for the screen on several rows instead of cutting it off, and keeps the old file as a backup when it saves. Use one `set` line for each of the four.
setup: |
  rm -f /home/learner/.nanorc
hints:
  - 'nanorc(5) lists every option: `man -P cat nanorc`.'
  - '`nano -h` shows the same options as command-line flags, with their long names: `--constantshow` is `set constantshow`.'
  - 'The other three are `linenumbers`, `softwrap` and `backup`. Open nano on a file afterwards to see them work.'
checks:
  - name: ~/.nanorc sets the four options
    run: sed 's/[[:space:]]\{1,\}/ /g; s/^ //; s/ $//' /home/learner/.nanorc | grep -E '^set (linenumbers|constantshow|softwrap|backup)$' | sort
    expect: |
      set backup
      set constantshow
      set linenumbers
      set softwrap
solution: |
  printf 'set linenumbers\nset constantshow\nset softwrap\nset backup\n' > ~/.nanorc
  cat ~/.nanorc
```

```task
id: na-choose-vim
title: Make Vim your editor
goal: |
  Make Vim the editor programs open for you, in both of the ways this lesson showed:
  - `VISUAL` and `EDITOR` both `vim` in every new login, from `~/.profile`,
  - and `vim.basic`, Vim, as your choice in `~/.selected_editor`, for `sensible-editor`.
setup: |
  cp /etc/skel/.profile /home/learner/.profile && rm -f /home/learner/.selected_editor
hints:
  - 'Append two `export` lines to `~/.profile`, with `>>` so the rest of the file stays.'
  - '`bash -l -c ''printenv VISUAL EDITOR''` shows what a new login hands to the programs it starts: only exported variables.'
  - '`select-editor` lists the editors with a number each, and reads the number you type.'
checks:
  - name: a new login exports VISUAL and EDITOR as vim
    run: SWITCHYARD_MOTD=1 bash -l -c 'printenv VISUAL EDITOR' 2>/dev/null
    expect: |
      vim
      vim
  - name: ~/.selected_editor chooses Vim
    run: sh -c '. /home/learner/.selected_editor && echo "$SELECTED_EDITOR"'
    expect: /usr/bin/vim.basic
solution: |
  printf 'export VISUAL=vim\nexport EDITOR=vim\n' >> ~/.profile
  echo 2 | select-editor > /dev/null
  bash -l -c 'printenv VISUAL EDITOR'
  cat ~/.selected_editor
```
