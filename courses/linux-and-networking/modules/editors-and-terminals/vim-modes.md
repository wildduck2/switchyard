---
id: vim-modes
title: "vim's modes"
summary: "Vim, started as vi on every Linux machine, is an editor with modes: the same key moves the cursor in one mode and types a letter in another. Read the screen to tell normal, insert, visual, replace and command-line mode apart, and move between them. Enter insert mode six ways, save and quit every way from ZZ to :q!, and read E37, E45 and E212. Get out of Ex mode, use Vim's help, open files read-only and restricted, recover the changes a crashed Vim left in its swap file, and drive Vim from a script."
minutes: 45
objectives:
  - Say which program `vi`, `vim`, `view`, `ex` and `rvim` run on Ubuntu, and what Neovim is
  - Tell normal, insert, visual, replace and command-line mode apart by the screen, and move between them
  - Enter insert mode with `i`, `a`, `I`, `A`, `o` and `O`, and save and quit with `:w`, `:q`, `:wq`, `:x`, `ZZ`, `:q!` and `ZQ`
  - Recover the changes a crashed Vim left in its swap file, and delete the swap file
sources:
  - title: "Vim help: intro.txt, Vim's modes"
    url: https://vimhelp.org/intro.txt.html#vim-modes
  - title: "Vim help: editing.txt, writing and quitting"
    url: https://vimhelp.org/editing.txt.html#write-quit
  - title: "Vim help: insert.txt"
    url: https://vimhelp.org/insert.txt.html
  - title: "Vim help: recover.txt"
    url: https://vimhelp.org/recover.txt.html
  - title: "Vim help: starting.txt"
    url: https://vimhelp.org/starting.txt.html
  - title: "LPIC-1 objective 103.8"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Vim's user manual, chapter 2: the first steps"
    url: https://vimhelp.org/usr_02.txt.html
    kind: docs
    note: "The same text as  :help usr_02.txt  in Vim: inserting, moving, deleting, undo and getting out, with the reasons behind each key."
---

## vi on Ubuntu is Vim

**vi** is the editor POSIX names, so every Unix-like system has a program by that name. The first one was written for BSD Unix in 1976. **Vim**, "Vi IMproved", began in 1991 as a clone and has long been what Linux distributions run as `vi`.

```console runnable
$ mkdir -p ~/lab/editors-and-terminals/vim-modes

$ cd ~/lab/editors-and-terminals/vim-modes

$ vim --version | head -n 2
VIM - Vi IMproved 9.1 (2024 Jan 02, compiled Aug 24 2026 22:11:12)
Included patches: 1-948, 950-2141
```

Vim 9.1, with Debian's selection of the fixes released since, its **patches**. Ubuntu installs Vim under one file name and points the others at it:

```console runnable
$ readlink -f /usr/bin/vi /usr/bin/vim /usr/bin/view /usr/bin/ex /usr/bin/rvim
/usr/bin/vim.basic
/usr/bin/vim.basic
/usr/bin/vim.basic
/usr/bin/vim.basic
/usr/bin/vim.basic

$ update-alternatives --display vi | head -n 3
vi - manual mode
  link best version is /usr/bin/vim.basic
  link currently points to /usr/bin/vim.basic
```

**`readlink -f`** follows every link to the real file: all five names end at **`vim.basic`**. Each name is a link to `/etc/alternatives`, which you met with `editor` in the nano lesson, and from there to the program. Vim reads the name it was started by and behaves to match: `view` opens files read-only, `ex` starts in Ex mode, `rvim` is restricted. All of them are below. Small installations have `vim.tiny` instead, a Vim built with fewer features. This machine has the full one.

```console runnable
$ nvim --version | head -n 1
NVIM v0.11.6
```

**Neovim**, `nvim`, is a fork of Vim from 2014, with the same modes and keys, its own configuration in `~/.config/nvim`, and Lua for plugins. What this lesson and the next three teach works in it too. The course uses Vim, the editor you find on every machine.

## Normal mode and insert mode

Open a file that does not exist yet:

```console runnable
$ vim todo.txt
```

In a terminal 12 lines tall it looks like this:

```text

~
~
~
~
~
~
~
~
~
~
"todo.txt" [New]                                              0,0-1         All
```

- **The `~` lines** are past the end of the text. The file is empty, so all of them are.
- **The last line** is Vim's message line. `"todo.txt" [New]` says the file does not exist yet. Vim writes it only when you save. Until then you edit a copy in memory, the **buffer**.
- **`0,0-1`** is the **ruler**: the cursor's line, then its column. An empty buffer has no lines, so line 0. When a column shows two numbers, the first counts bytes and the second screen cells.
- **`All`** says the whole text fits on the screen. A longer file shows `Top`, `Bot` or how far down you are, such as `45%`.

Vim starts in **normal mode**. In normal mode every key is a command: `x` deletes a character, `j` moves down a line, `u` undoes. Nothing you type goes into the text. That is the first thing to learn about Vim, and the reason a new user's typing seems to do strange things.

To type text, press **`i`**, for insert:

```text

~
~
~
~
~
~
~
~
~
~
-- INSERT --                                                  0,1           All
```

**`-- INSERT --`** at the bottom left says you are in **insert mode**. Now keys type, as in any editor. Type two lines, pressing Enter after the first: `call the bank` and `pay the rent`. Then press **Esc**:

```text
call the bank
pay the rent
~
~
~
~
~
~
~
~
~
                                                              2,12          All
```

The `-- INSERT --` is gone: you are back in normal mode, with the cursor on the last character typed, line 2, column 12. **Esc** leaves every mode for normal mode. When you are not sure which mode you are in, press it: in normal mode it does nothing. Ctrl+[ sends the same key, for keyboards where Esc is far away.

To save, type **`:w`**. The `:` moves the cursor to the last line, where the command appears as you type it:

```text
call the bank
pay the rent
~
~
~
~
~
~
~
~
~
:w
```

That is **command-line mode**: a line for one command, run when you press Enter. Press **Enter**:

```text
call the bank
pay the rent
~
~
~
~
~
~
~
~
~
"todo.txt" [New] 2L, 27B written                              2,12          All
```

`2L, 27B written`: two lines and 27 bytes, the 25 characters and one newline for each line. Now press **`o`**, which opens a new line below the cursor and enters insert mode, type `buy milk`, press **Esc**, and try to quit with **`:q`** and Enter:

```text
call the bank
pay the rent
buy milk
~
~
~
~
~
~
~
~
E37: No write since last change (add ! to override)           3,8           All
```

Vim refuses. **E37** is the error's number. Every Vim error has one, and `:help E37` explains it, as you see further on. The buffer has a change that is not in the file, and `:q` never throws work away. **`!`** after a command says "do it anyway", so `:q!` would quit. Before that, look at the other modes.

```figure vim-modes
Vim's modes as boxes around normal mode in the middle. From normal mode, i, a, I, A, o and O lead to insert mode; v, V and Ctrl+V to visual mode; R to replace mode; and :, / and ? to command-line mode, the one line at the bottom where a command is typed. Esc leads back from each of them to normal mode, and Enter runs a command line and also goes back. gQ leads from normal mode to Ex mode, a prompt of colon commands one after another, and the command visual leads back.
```

Press **`v`**:

```text
call the bank
pay the rent
buy milk
~
~
~
~
~
~
~
~
-- VISUAL --                                        1         3,8           All
```

**`-- VISUAL --`** is **visual mode**: moving the cursor now selects text from where you pressed `v`, and the next command, such as `d` to delete or `y` to copy, acts on the selection. The `1` near the ruler counts what is selected, one character. Press **Esc**, then **`V`**, a capital:

```text
call the bank
pay the rent
buy milk
~
~
~
~
~
~
~
~
-- VISUAL LINE --                                   1         3,8           All
```

**`-- VISUAL LINE --`** selects whole lines, and the `1` is one line now. Press **Esc**, then **Ctrl+V**:

```text
call the bank
pay the rent
buy milk
~
~
~
~
~
~
~
~
-- VISUAL BLOCK --                                  1x1       3,8           All
```

**`-- VISUAL BLOCK --`** selects a rectangle, `1x1`: one line by one column. It edits columns, such as the start of ten lines at once. The editing lesson uses all three. Press **Esc**, then **`R`**:

```text
call the bank
pay the rent
buy milk
~
~
~
~
~
~
~
~
-- REPLACE --                                                 3,8           All
```

**`-- REPLACE --`** is **replace mode**: what you type takes the place of the characters under the cursor, instead of pushing them along, until you press Esc. Press **Esc**, and quit without saving with **`:q!`** and Enter. The file has what the `:w` wrote, and not `buy milk`:

```console runnable
$ cat todo.txt
call the bank
pay the rent
```

## Six ways into insert mode

Each key that enters insert mode starts typing somewhere else:

| Key | Starts typing |
|---|---|
| `i` | before the cursor |
| `a` | after the cursor, to append |
| `I` | at the start of the line, before its first character that is not a space |
| `A` | at the end of the line |
| `o` | on a new line below |
| `O` | on a new line above |

Try them on a file of two lines:

```console runnable
$ printf 'bc\nmiddle\n' > keys.txt

$ vim keys.txt
```

The cursor starts on the `b`. Type each of these, and press Esc after each:

1. **`i`**, then `a`: `a` goes before the `b`, so the line is `abc`.
2. **`A`**, then `d`: the end of the line, `abcd`.
3. **`j`** moves down a line, to `middle`. **`I`**, then `start ` and a space: `start middle`.
4. **`A`**, then a space and `end`: `start middle end`.
5. **`O`**, then `above`: a new line above `start middle end`.
6. **`G`** goes to the last line. **`o`**, then `below`: a new line under it.

```text
abcd
above
start middle end
below
~
~
~
~
~
~
~
                                                              4,5           All
```

Save and quit with **`:wq`**, write and quit, and Enter:

```console runnable
$ cat keys.txt
abcd
above
start middle end
below
```

## Saving and quitting

| Command | Does |
|---|---|
| `:w` | write the buffer to its file |
| `:w NAME` | write a copy to `NAME`; the buffer stays the old file's |
| `:q` | quit, unless there are changes not written |
| `:q!` | quit, and throw the changes away |
| `:wq` | write and quit |
| `:x` | write if there are changes, then quit |
| `ZZ` | the same as `:x`, from normal mode |
| `ZQ` | the same as `:q!`, from normal mode |
| `:e!` | throw the changes away and read the file again, staying in Vim |
| `:qa`, `:wqa`, `:qa!` | quit every window, write them all first, or throw everything away |

`:wq` and `:x` differ when nothing changed: `:wq` writes anyway, `:x` does not. See it in the file's time of change:

```console runnable
$ ls --full-time keys.txt
-rw-r--r-- 1 learner learner 34 2026-10-28 09:47:53.430854003 +0000 keys.txt
```

Open the file and quit with **`:x`** and Enter, changing nothing:

```console runnable
$ vim keys.txt

$ ls --full-time keys.txt
-rw-r--r-- 1 learner learner 34 2026-10-28 09:47:53.430854003 +0000 keys.txt
```

The same time: nothing was written. Now open it and quit with **`:wq`**:

```console runnable
$ vim keys.txt

$ ls --full-time keys.txt
-rw-r--r-- 1 learner learner 34 2026-10-28 09:47:58.549854005 +0000 keys.txt
```

A new time, though the text is the same. A program that watches the file, such as a service that reloads its configuration when it changes, sees a change after `:wq` and none after `:x`.

**`+N`** before the file name starts on line `N`:

```console runnable
$ vim +2 keys.txt
```

The cursor is on line 2. Press **`dd`**, which deletes the line, and the buffer has three lines. Then type **`:e!`** and Enter:

```text
abcd
above
start middle end
below
~
~
~
~
~
~
~
"keys.txt" 4L, 34B                                            2,1           All
```

The message counts 4 lines again: `:e!` read the file afresh and dropped the change. Quit with **`ZQ`**: Shift and Z, then Shift and Q.

## Files you may not write

Take away the write permission and open the file:

```console runnable
$ chmod a-w todo.txt

$ vim todo.txt
```

```text
call the bank
pay the rent
~
~
~
~
~
~
~
~
~
"todo.txt" [readonly] 2L, 27B                                 1,1           All
```

**`[readonly]`**: you may not write the file, so Vim sets its `readonly` option. Press **`A`** to add to the end of the line:

```text
call the bank
pay the rent
~
~
~
~
~
~
~
~
~
-- INSERT -- W10: Warning: Changing a readonly file
```

**W10** is a warning, not an error: Vim lets you change the buffer, and tells you once. Type a space and `today`, press **Esc**, and try **`:w`**:

```text
call the bank today
pay the rent
~
~
~
~
~
~
~
~
~
E45: 'readonly' option is set (add ! to override)             1,19          All
```

**E45**: `readonly` is set, and `:w` stops. `:w!` overrides it:

```text
call the bank today
pay the rent
~
~
~
~
~
~
~
~
~
"todo.txt" 2L, 33B written                                    1,19          All
```

The file is yours, so Vim can write it anyway, and it does. Quit with **`:q`**:

```console runnable
$ ls -l todo.txt
-r--r--r-- 1 learner learner 33 Oct 28 09:48 todo.txt

$ cat todo.txt
call the bank today
pay the rent
```

The new text is there, and the file is read-only as it was: Vim wrote it without changing its mode.

**`view`** is Vim with `readonly` set from the start, for reading a file you must not change by accident. `vim -R` is the same:

```console runnable
$ view keys.txt
```

```text
abcd
above
start middle end
below
~
~
~
~
~
~
~
"keys.txt" [readonly] 4L, 34B                                 2,1           All
```

`[readonly]`, though the file is writable. Quit with **`:q`**.

A file that is not yours is different. `/etc/hosts` belongs to root:

```console runnable
$ vim /etc/hosts
```

Press **`G`** for the last line, **`o`**, type `10.0.0.5 db`, press **Esc** and try **`:w`**. E45, as before. Then **`:w!`**:

```text
fe00::  ip6-localnet
ff00::  ip6-mcastprefix
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters
172.22.0.2      node1
10.0.0.5 db
~
~
~
"/etc/hosts"
"/etc/hosts" E212: Can't open file for writing
Press ENTER or type command to continue
```

**E212: Can't open file for writing**: `!` overrides Vim's `readonly`, but not the kernel's permissions. `Press ENTER or type command to continue` waits whenever the messages need more than the one line. Type **`:q!`** and Enter. To change a root file, quit and run `sudoedit /etc/hosts`, which the [[users-and-permissions]] module showed: it copies the file, opens your editor on the copy, and copies it back as root when you quit.

**`rvim`** and **`rview`** are restricted: no shell commands, so someone given only Vim cannot reach a shell from it. `:!ls` runs `ls` in normal Vim:

```console runnable
$ rvim keys.txt
```

Type **`:!ls`** and Enter:

```text
above
start middle end
below
~
~
~
~
~
~
~
E145: Shell commands and some functionality not allowed in rvim
Press ENTER or type command to continue
```

**E145**. Type **`:q`** and Enter. `rvim` takes away the shell, Ctrl+Z with it, and nothing else: unlike `rnano`, it still opens and writes other files with `:e` and `:w`.

## Command-line mode, Ex mode and help

Command-line mode runs Ex commands, the commands of `ex`, the line editor vi was built on. **`:set`** shows and changes Vim's options. A `?` after an option's name shows its value:

```console runnable
$ vim keys.txt
```

Type **`:set directory? updatecount? updatetime?`** and Enter:

```text
below
~
~
~
~
~
~
~
  directory=.,~/tmp,/var/tmp,/tmp
  updatecount=200
  updatetime=4000
Press ENTER or type command to continue
```

Three options, one a line, and `Press ENTER` because they need more than the message line. **`directory`** lists the folders for swap files, met further on: `.`, the file's own folder, first. **`updatecount`** and **`updatetime`** say when Vim writes the swap file: after 200 characters typed, or after 4000 milliseconds, four seconds, with no typing. Press Enter, then type **`:set showmode? ruler? compatible?`** and Enter:

```text
below
~
~
~
~
~
~
~
  showmode
  ruler
nocompatible
Press ENTER or type command to continue
```

An option that is on or off shows its name, or its name after `no` when off. **`showmode`** draws `-- INSERT --` and the others, **`ruler`** the cursor's position, and **`nocompatible`** says Vim behaves as Vim rather than as the old vi, which turns on Vim's own defaults, these two among them. Ubuntu's Vim loads `defaults.vim` when you have no `~/.vimrc` of your own, and it sets `nocompatible` and a few more. The configuring lesson goes through them. Press Enter.

In normal mode, press **`Q`**:

```text
abcd
above
start middle end
below
~
~
~
~
~
~
~
                                                    gq        2,1           All
```

`gq`, near the ruler, is a command waiting for the rest of its keys: `defaults.vim` makes `Q` format text, as `gq` does. In the original vi, `Q` entered Ex mode, and in a Vim without `defaults.vim` it still does. Press **Esc** to cancel, then **`gQ`**, which enters Ex mode in every Vim:

```text
above
start middle end
below
~
~
~
~
~
~
~
Entering Ex mode.  Type "visual" to go to Normal mode.
:
```

**Ex mode** is a prompt, `:`, for one Ex command after another, without the screen of text. Type **`2p`** and Enter, which prints line 2:

```text
below
~
~
~
~
~
~
~
Entering Ex mode.  Type "visual" to go to Normal mode.
:2p
above
:
```

Then type **`visual`** and Enter, as the message says, to go back to normal mode. If you ever find Vim showing `Entering Ex mode`, that is the way out.

Vim's manual is inside it. The terminal is 24 lines tall from here on, to fit more of it. Type **`:help`** and Enter:

```text
help.txt        For Vim version 9.1.  Last change: 2025 Nov 01

                        VIM - main help file
                                                                         k
      Move around:  Use the cursor keys, or "h" to go left,            h   l
                    "j" to go down, "k" to go up, "l" to go right.       j
Close this window:  Use ":q<Enter>".
   Get out of Vim:  Use ":qa!<Enter>" (careful, all changes are lost!).

Jump to a subject:  Position the cursor on a tag (e.g. bars) and hit CTRL-].
   With the mouse:  ":set mouse=a" to enable the mouse (in xterm or GUI).
                    Double-click the left mouse button on a tag, e.g. bars.
        Jump back:  Type CTRL-O.  Repeat to go further back.

Get specific help:  It is possible to go directly to whatever you want help
                    on, by giving an argument to the :help command.
                    Prepend something to specify the context:  help-context

                          WHAT                  PREPEND    EXAMPLE
                      Normal mode command                  :help x
help.txt [Help][RO]                                           1,1            Top
above
keys.txt                                                      2,1            33%
"help.txt" [readonly] 259L, 9700B
```

Help opens in a window of its own above the file, **`[Help][RO]`**, with each window's status line under it: `help.txt` above, `keys.txt` below. Its first lines say how to use it: **Ctrl+]** on a word between bars follows the link, **Ctrl+O** goes back, and **`:q`** closes the help window. `:help` with a word goes straight to it: `:help :w`, `:help i`, `:help 'ruler'` for an option, with quotes, and `:help E37` for an error. Type **`:help E37`** and Enter:

```text
":unmap!", etc.  A few hints:
- Check for trailing white space.
- If the mapping is buffer-local you need to use ":unmap <buffer>".
  :map-<buffer>

                                                        E37 E89
  No write since last change (add ! to override)
  No write since last change for buffer {N} (add ! to override)

You are trying to abandon a file that has changes.  Vim protects you from
losing your work.  You can either write the changed file with ":w", or, if you
are sure, abandon it anyway, and lose all the changes.  This can be done by
adding a '!' character just after the command you used.  Example:
        :e other_file
changes to:
        :e! other_file

                                                        E162
  No write since last change for buffer "{name}"

message.txt [Help][RO]                                        451,8-57       49%
above
keys.txt                                                      2,1            33%
"message.txt" [readonly] 916L, 33036B
```

Type **`:q`** and Enter to close the help, and **`:q`** and Enter again to quit Vim.

## Swap files and crashes

While you edit, Vim keeps the changes in a **swap file** next to the file, so a crash, a lost SSH connection or a killed process does not lose them. Make the file writable again and open it. In Vim, press **`G`**, **`o`**, type `buy milk`, press **Esc**, wait four seconds, so that Vim writes the swap file, and press **Ctrl+Z**:

```console runnable
$ chmod u+w todo.txt

$ vim todo.txt

[1]+  Stopped                    vim todo.txt
```

Ctrl+Z in normal mode suspends Vim: the shell prints `[1]+ Stopped`, and its job control holds Vim, with the change unsaved, until `fg` brings it back:

```console runnable
$ jobs -l
[1]+ 97611 Stopped                    vim todo.txt

$ ls -la
total 28
drwxr-xr-x 2 learner learner  4096 Oct 28 09:48 .
drwxr-xr-x 3 learner learner  4096 Oct 28 09:47 ..
-rw-r--r-- 1 learner learner 12288 Oct 28 09:48 .todo.txt.swp
-rw-r--r-- 1 learner learner    34 Oct 28 09:47 keys.txt
-rw-r--r-- 1 learner learner    33 Oct 28 09:48 todo.txt
```

**`.todo.txt.swp`**: the file's name after a dot, so `ls` hides it without `-a`, and **`.swp`**. 12288 bytes are three blocks of 4096, Vim's own format, not text. Open the file a second time:

```console runnable
$ vim todo.txt
```

```text



E325: ATTENTION
Found a swap file by the name ".todo.txt.swp"
          owned by: learner   dated: Wed Oct 28 09:48:42 2026
         file name: ~learner/lab/editors-and-terminals/vim-modes/todo.txt
          modified: YES
         user name: learner   host name: node1
        process ID: 97611 (STILL RUNNING)
While opening file "todo.txt"
             dated: Wed Oct 28 09:48:07 2026

(1) Another program may be editing the same file.  If this is the case,
    be careful not to end up with two different instances of the same
    file when making changes.  Quit, or continue with caution.
(2) An edit session for this file crashed.
    If this is the case, use ":recover" or "vim -r todo.txt"
    to recover the changes (see ":help recovery").
    If you did this already, delete the swap file ".todo.txt.swp"
    to avoid this message.

Swap file ".todo.txt.swp" already exists!
[O]pen Read-Only, (E)dit anyway, (R)ecover, (Q)uit, (A)bort:
```

**E325: ATTENTION** reads the swap file back to you: who made it and when, the file it belongs to, **`modified: YES`**, changes that are not in the file, and the process: **`(STILL RUNNING)`**, since that Vim is stopped, not gone. Then it offers: **O**pen the file read-only, **E**dit it anyway, **R**ecover the changes from the swap file, **Q**uit or **A**bort. With another Vim still running, quit: two Vims writing one file lose each other's changes. Press **`q`**.

Now make that Vim crash. `kill -9` ends a process at once, with no chance to clean up, as a crash would:

```console runnable
$ kill -9 %1

[1]+  Stopped                    vim todo.txt

$ jobs
[1]+  Stopped                    vim todo.txt

$ ls -la
total 28
drwxr-xr-x 2 learner learner  4096 Oct 28 09:48 .
drwxr-xr-x 3 learner learner  4096 Oct 28 09:47 ..
-rw-r--r-- 1 learner learner 12288 Oct 28 09:48 .todo.txt.swp
-rw-r--r-- 1 learner learner    34 Oct 28 09:47 keys.txt
-rw-r--r-- 1 learner learner    33 Oct 28 09:48 todo.txt
[1]+  Killed                     vim todo.txt
```

`kill` sends the signal and returns at once, so Bash may still list the job as `Stopped`, as it did here twice. Before a later prompt it sees that the process has ended, and reports **`[1]+ Killed`**. The swap file stays behind. **`vim -r`** lists the swap files it finds in the folders of `directory`:

```console runnable
$ vim -r
Swap files found:
   In current directory:
1.    .todo.txt.swp
          owned by: learner   dated: Wed Oct 28 09:48:42 2026
         file name: ~learner/lab/editors-and-terminals/vim-modes/todo.txt
          modified: YES
         user name: learner   host name: node1
        process ID: 97611
   In directory ~/tmp:
      -- none --
   In directory /var/tmp:
      -- none --
   In directory /tmp:
      -- none --
```

The same facts as E325, and no `STILL RUNNING` now. Open the file again:

```console runnable
$ vim todo.txt
```

```text



E325: ATTENTION
Found a swap file by the name ".todo.txt.swp"
          owned by: learner   dated: Wed Oct 28 09:48:42 2026
         file name: ~learner/lab/editors-and-terminals/vim-modes/todo.txt
          modified: YES
         user name: learner   host name: node1
        process ID: 97611
While opening file "todo.txt"
             dated: Wed Oct 28 09:48:07 2026

(1) Another program may be editing the same file.  If this is the case,
    be careful not to end up with two different instances of the same
    file when making changes.  Quit, or continue with caution.
(2) An edit session for this file crashed.
    If this is the case, use ":recover" or "vim -r todo.txt"
    to recover the changes (see ":help recovery").
    If you did this already, delete the swap file ".todo.txt.swp"
    to avoid this message.

Swap file ".todo.txt.swp" already exists!
[O]pen Read-Only, (E)dit anyway, (R)ecover, (D)elete it, (Q)uit, (A)bort:
```

The process is gone, so there is a new choice, **(D)elete it**. Delete would lose `buy milk`. Press **`r`** to recover:

```text
…
"todo.txt" 2L, 33B
Using swap file ".todo.txt.swp"
Original file "~/lab/editors-and-terminals/vim-modes/todo.txt"
Recovery completed. You should check if everything is OK.
(You might want to write out this file under another name
and run diff with the original file to check for changes)
You may want to delete the .swp file now.


Press ENTER or type command to continue
```

Vim read `todo.txt`, its two lines, and then the changes from the swap file. It suggests saving under another name and comparing, and reminds you the swap file is still there. Press **Enter**:

```text
call the bank today
pay the rent
buy milk
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
                                                              1,19          All
```

`buy milk` is back. Save and quit with **`:wq`**:

```console runnable
$ cat todo.txt
call the bank today
pay the rent
buy milk

$ vim todo.txt
```

```text


E325: ATTENTION
Found a swap file by the name ".todo.txt.swp"
          owned by: learner   dated: Wed Oct 28 09:48:42 2026
         file name: ~learner/lab/editors-and-terminals/vim-modes/todo.txt
          modified: YES
         user name: learner   host name: node1
        process ID: 97611
While opening file "todo.txt"
             dated: Wed Oct 28 09:48:51 2026
      NEWER than swap file!

(1) Another program may be editing the same file.  If this is the case,
    be careful not to end up with two different instances of the same
    file when making changes.  Quit, or continue with caution.
(2) An edit session for this file crashed.
    If this is the case, use ":recover" or "vim -r todo.txt"
    to recover the changes (see ":help recovery").
    If you did this already, delete the swap file ".todo.txt.swp"
    to avoid this message.

Swap file ".todo.txt.swp" already exists!
[O]pen Read-Only, (E)dit anyway, (R)ecover, (D)elete it, (Q)uit, (A)bort:
```

The swap file is still there, and the file is now **NEWER than swap file!**: the recovery is saved, and the swap file is no longer needed. Press **`d`** to delete it, and the file opens as usual:

```text
call the bank today
pay the rent
buy milk
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
"todo.txt" 3L, 42B                                            1,19          All
```

Quit with **`:q`**:

```console runnable
$ ls -la
total 16
drwxr-xr-x 2 learner learner 4096 Oct 28 09:48 .
drwxr-xr-x 3 learner learner 4096 Oct 28 09:47 ..
-rw-r--r-- 1 learner learner   34 Oct 28 09:47 keys.txt
-rw-r--r-- 1 learner learner   42 Oct 28 09:48 todo.txt
```

Gone. `vim -r todo.txt` recovers in one step, the same as `R`, and `:recover` does from inside Vim. Recovering does not remove the swap file: delete it afterwards, with `D` the next time Vim asks, or with `rm .todo.txt.swp`. A second swap file for the same file, made while the first was there, ends in `.swo`, and a third in `.swn`.

## vimtutor

**`vimtutor`** opens a copy of a tutorial about half an hour long, the text itself telling you which keys to press:

```console runnable
$ vimtutor
```

```text
===============================================================================
=    W e l c o m e   t o   t h e   V I M   T u t o r    -    Version 1.7      =
===============================================================================
=                              C H A P T E R   ONE                            =
===============================================================================

     Vim is a very powerful editor that has many commands, too many to
     explain in a tutor such as this.  This tutor is designed to describe
     enough of the commands that you will be able to easily use Vim as
     an all-purpose editor.
     The approximate time required to complete the tutor is 30 minutes,
     depending upon how much time is spent with experimentation.

     ATTENTION:
     The commands in the lessons will modify the text.  Make a copy of this
     file to practice on (if you started "vimtutor" this is already a copy).

     It is important to remember that this tutor is set up to teach by
     use.  That means that you need to execute the commands to learn them
     properly.  If you only read the text, you will forget the commands!
     Now, make sure that your Caps-Lock key is NOT depressed and press
     the   j   key enough times to move the cursor so that lesson 1.1.1
     completely fills the screen.
"/tmp/tutor2CSWKi" 974 lines, 33922 bytes                     1,1           Top
```

It is a copy in `/tmp`, so change it as you like. **`:q`** quits it, and the next `vimtutor` starts afresh. It covers what this lesson did and the start of the next one, with practice lines for each key.

## Vim without a screen

Every Ex command works without the screen too. **`vim -es`** reads Ex commands, **`-e`**, silently, **`-s`**: no screen and no messages, and no `~/.vimrc`. **`-c`** runs a command after the file is read, up to ten of them in order:

```console runnable
$ vim -es -c '%p' -c 'q!' keys.txt
abcd
above
start middle end
below
```

**`%p`** prints every line: `%` is the range "the whole file", which the search-and-replace lesson takes further. **`ex -s`** is the same as `vim -es`:

```console runnable
$ ex -s -c '1d' -c 'x' keys.txt

$ cat keys.txt
above
start middle end
below
```

**`1d`** deletes line 1, and **`x`** writes and quits as `:x` does. **`:normal`** runs normal-mode keys from a command, so anything you type in Vim can be scripted:

```console runnable
$ vim -es -c 'normal! GoEOF' -c 'wq' keys.txt

$ cat keys.txt
above
start middle end
below
EOF
```

**`G`** went to the last line and **`o`** opened a line below it for `EOF`. The `!` after `normal` ignores any mappings, so the keys mean what they mean in a Vim with no settings.

Two things differ from Vim on the screen. A command that fails prints nothing, and Vim goes on with the next one: the exit status, 1, is the only sign, so check it. And with no `~/.vimrc` or `defaults.vim` read, `compatible` is on, the old vi's ways. One of them is that `:w!` does not write a read-only file. **`-N`**, `vim -N -es`, turns `compatible` off.

## The commands

| Command | Does |
|---|---|
| `vi`, `vim`, `vim.basic` | Vim; on Ubuntu the names lead to the same program |
| `view`, `vim -R` | Vim with `readonly` set |
| `ex`, `gQ`, `visual` | start in Ex mode; enter it; leave it |
| `rvim`, `rview` | restricted: no shell commands |
| `nvim` | Neovim, a fork with the same modes |
| Esc | back to normal mode from any other |
| `i`, `a`, `I`, `A`, `o`, `O` | insert before, after, at the line's start, at its end, on a new line below, above |
| `v`, `V`, Ctrl+V | visual mode by characters, by lines, by block |
| `R` | replace mode |
| `:`, Enter | command-line mode; run the command |
| `:w`, `:q`, `:wq`, `:x` | write; quit; write and quit; write if changed and quit |
| `ZZ`, `ZQ`, `:q!`, `:e!` | as `:x`; as `:q!`; quit without saving; read the file again |
| `:w!` | write a file with `readonly` set, one you own |
| `:help WORD` | the manual on `WORD`; Ctrl+] follows a link, Ctrl+O goes back |
| `:set OPTION?` | show an option's value |
| `vim +N FILE` | start at line `N` |
| `vim -r`, `vim -r FILE`, `:recover` | list swap files; recover from one |
| `vimtutor` | the tutorial, on a copy of its own |
| `vim -es -c CMD`, `ex -s` | run Ex commands with no screen |

```quiz
id: vm-typing-commands
question: "You open a file in Vim and type  hello . No hello appears: a new empty line opens under the cursor, and -- INSERT -- shows at the bottom. Why?"
options:
  - "The file is read-only"
  - text: "Vim starts in normal mode, where keys are commands, and only the o did something you can see"
    correct: true
  - "The terminal sends the wrong keys"
  - "Vim needs Ctrl held to type text"
explanation: "In normal mode h moves left, e to the end of a word, l right, and o opens a line below in insert mode. Press Esc, u to undo, and i before typing."
```

```quiz
id: vm-x-wq
question: "Which quits Vim without writing the file when nothing has changed?"
options:
  - ":wq"
  - text: ":x"
    correct: true
  - ":w"
  - ":w!"
explanation: ":x and ZZ write only when the buffer has changes. :wq writes every time, which changes the file's time of change."
```

```quiz
id: vm-still-running
question: "Vim shows E325 for a file, with  process ID: 4242 (STILL RUNNING) . What should you do first?"
options:
  - "Press D to delete the swap file"
  - "Press R to recover"
  - text: "Press Q and find the other Vim, in another terminal or stopped with Ctrl+Z"
    correct: true
  - "Press E and edit anyway"
explanation: "STILL RUNNING means another Vim has the file open. Editing in both loses changes, and deleting its swap file loses its protection. When the process is gone, D appears among the choices."
```

```quiz
id: vm-e212
question: "As learner, you change /etc/hosts in Vim and :w! answers E212: Can't open file for writing. Why does the ! not help?"
options:
  - "Vim needs :wq! instead"
  - text: "! overrides Vim's readonly option, not the file's permissions, which only root can pass"
    correct: true
  - "The file is open in another Vim"
  - "The disk is full"
explanation: "/etc/hosts belongs to root. Quit with :q! and use sudoedit /etc/hosts."
```

```mistakes
- **Typing before pressing `i`.** In normal mode the letters run as commands. Press Esc, `u` until the text is back, then `i`.
- **Answering E325 with Delete.** `D` drops the changes the swap file holds. Recover first, save, and delete it after.
- **Recovering while the other Vim runs.** `STILL RUNNING` means two Vims on one file. Quit, and go back to the first one with `fg` or its terminal.
- **Leaving the swap file after recovering.** Vim asks again each time it opens the file. Delete it once the recovered text is saved.
- **Pressing `Q` and landing in Ex mode.** In a Vim without `defaults.vim`, `Q` enters Ex mode. Type `visual` to come back.
- **Trusting a `vim -es` script that printed nothing.** A failed command is silent there and the rest still run. Check the exit status.
- **`:w!` on a root file.** It cannot pass the permissions. `:q!`, then `sudoedit`.
```

## Practice

These tasks run in your sandbox. Do them in Vim, then press **Check my work**. Each one works in `~/lab/editors-and-terminals/vim-modes`.

```task
id: vm-insert
title: Finish the configuration
goal: |
  `~/lab/editors-and-terminals/vim-modes/web.conf` has two lines, `[web]` and `port = 80`. Edit it in Vim, and save it under the same name, so that it has four lines, in this order:
  - `# web server`, a new first line,
  - `[web]`,
  - `host = 0.0.0.0`, a new line under `[web]`,
  - `port = 8080`, which was `port = 80`.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-modes
  cd /home/learner/lab/editors-and-terminals/vim-modes && printf '[web]\nport = 80\n' > web.conf
hints:
  - '`O` on the first line opens a line above it. `o` opens one below.'
  - '`A` on the `port` line starts typing at its end, after the `80`.'
  - 'Esc after each, then `:wq` and Enter.'
checks:
  - name: web.conf has the four lines
    run: cat /home/learner/lab/editors-and-terminals/vim-modes/web.conf
    expect: |
      # web server
      [web]
      host = 0.0.0.0
      port = 8080
solution: |
  cd ~/lab/editors-and-terminals/vim-modes
  vim -es -c '1normal! O# web server' -c '2normal! ohost = 0.0.0.0' -c '$normal! A80' -c 'wq' web.conf
  cat web.conf
```

```task
id: vm-readonly
title: Change a read-only file
goal: |
  `~/lab/editors-and-terminals/vim-modes/motd.txt` is read-only for everyone, you too. In Vim, add a last line `maintenance on Friday`, and write it with Vim's way past `readonly`, so that the file stays read-only, mode `444`, afterwards.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-modes
  cd /home/learner/lab/editors-and-terminals/vim-modes && rm -f motd.txt && printf 'Welcome to node1.\n' > motd.txt && chmod 444 motd.txt
hints:
  - '`G` and `o` start a new last line. Esc when it is typed.'
  - '`:w` stops at E45. The `!` form writes a file you own anyway.'
  - '`ls -l motd.txt` afterwards should still show `-r--r--r--`.'
checks:
  - name: motd.txt has the new line
    run: cat /home/learner/lab/editors-and-terminals/vim-modes/motd.txt
    expect: |
      Welcome to node1.
      maintenance on Friday
  - name: motd.txt is still mode 444
    run: stat -c %a /home/learner/lab/editors-and-terminals/vim-modes/motd.txt
    expect: "444"
solution: |
  cd ~/lab/editors-and-terminals/vim-modes
  vim -N -es -c '$normal! omaintenance on Friday' -c 'w!' -c 'q' motd.txt
  ls -l motd.txt
  cat motd.txt
```

```task
id: vm-recover
title: Recover a crashed edit
goal: |
  A Vim editing `~/lab/editors-and-terminals/vim-modes/notes.txt` was killed before it saved, and its swap file is still there. Recover the line it added, save `notes.txt` with it, and delete the swap file, so that Vim opens the file without E325 again.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-modes
  cd /home/learner/lab/editors-and-terminals/vim-modes && rm -f .notes.txt.sw? && printf 'call the bank\npay the rent\n' > notes.txt
  cd /home/learner/lab/editors-and-terminals/vim-modes && { vim -es -c 'normal! Gobuy milk' -c 'preserve' -c 'call system("kill -9 " .. getpid())' notes.txt; } >/dev/null 2>&1 || true
hints:
  - '`ls -a` shows the swap file, and `vim -r` what it holds.'
  - 'Open `notes.txt` in Vim, press R at E325, then Enter and `:wq`.'
  - 'Open it once more and press D, or remove `.notes.txt.swp` with `rm`.'
checks:
  - name: notes.txt has the recovered line
    run: cat /home/learner/lab/editors-and-terminals/vim-modes/notes.txt
    expect: |
      call the bank
      pay the rent
      buy milk
  - name: no swap file is left for notes.txt
    run: ls -a /home/learner/lab/editors-and-terminals/vim-modes | grep -c '^\.notes\.txt\.sw.$'
    expect: "0"
solution: |
  cd ~/lab/editors-and-terminals/vim-modes
  vim -es -r notes.txt -c 'wq'
  rm .notes.txt.swp
  cat notes.txt
  ls -a
```
