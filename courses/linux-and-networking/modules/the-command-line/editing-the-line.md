---
id: editing-the-line
title: Editing the line
summary: "Readline is the part of Bash that reads what you type. Move along the line a character or a word at a time, jump to its ends, cut words and lines and paste them back, undo, swap two characters, and bring back the last command's last word. See which key runs what with bind, switch to vi's keys with set -o vi, edit a long command in an editor with fc and Ctrl-X Ctrl-E, and set keys of your own in ~/.inputrc."
minutes: 35
objectives:
  - Move by character, by word and to either end of the line with Readline's keys
  - Cut with Ctrl-W, Ctrl-U, Ctrl-K and Alt-D, paste with Ctrl-Y, and undo with Ctrl-_
  - Swap characters with Ctrl-T, insert the last command's last word with Alt-., and end a shell with Ctrl-D
  - Find the keys of a Readline command with `bind -q`, and list commands, macros and settings with `bind -l`, `bind -s` and `bind -v`
  - Switch to vi's keys with `set -o vi`, and back with `set -o emacs`
  - Edit the last command in `$EDITOR` with `fc`, and the line you are typing with Ctrl-X Ctrl-E
  - Set keys and settings in `~/.inputrc`, keeping `/etc/inputrc` with `$include`
sources:
  - title: "LPIC-1 objective 103.1: Work on the command line"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "Bash Reference Manual: Command Line Editing"
    url: https://www.gnu.org/software/bash/manual/html_node/Command-Line-Editing.html
  - title: "Bash Reference Manual: Readline Init File"
    url: https://www.gnu.org/software/bash/manual/html_node/Readline-Init-File.html
  - title: "Bash Reference Manual: Bash Builtin Commands (bind)"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html
resources:
  - title: "The GNU Readline Library"
    url: https://tiswww.case.edu/php/chet/readline/rltop.html
    kind: reference
    note: "Readline's home page, with its manual: every command, every setting and the inputrc syntax."
  - title: "The Linux Command Line, chapter 8: Advanced Keyboard Tricks"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "The editing keys as a table, with completion and history."
---

## Readline

The line you type at the prompt is not plain text until you press Enter. Bash reads it with **Readline**, a library many programs share, and Readline gives every key a command: the letters insert themselves, and Ctrl and Alt combinations move, cut and paste. Its keys come from the Emacs editor, so the same ones work in Emacs, in Python's prompt, in `psql` and in many other programs.

The notation is Readline's own:

- **Ctrl-A** means hold Ctrl and press A.
- **Alt-F** means hold Alt and press F, or press **Escape and then F**: Readline takes Escape followed by a key as Alt with that key. On a Mac, Option in the browser types a character instead, `ƒ` for Option-F, so press Escape and then the key.

This lesson's examples are typed in one terminal; each shows the line after the keys on its left, with a `^` under the cursor. Make the lesson's folder, then type `echo one two three four` without pressing Enter:

```console runnable
$ mkdir -p ~/lab/the-command-line/editing-the-line

$ cd ~/lab/the-command-line/editing-the-line
```

## Moving

```text
typed         $ echo one two three four
                                       ^
Ctrl-A        $ echo one two three four
                ^
Alt-F         $ echo one two three four
                    ^
Alt-F         $ echo one two three four
                        ^
Ctrl-E        $ echo one two three four
                                       ^
Alt-B         $ echo one two three four
                                   ^
Ctrl-B        $ echo one two three four
                                  ^
Ctrl-F        $ echo one two three four
                                   ^
```

- **Ctrl-A** goes to the start of the line, and **Ctrl-E** to its **e**nd. **Home** and **End** do the same.
- **Alt-F** goes **f**orward a word, to its end: after `echo`, then after `one`. **Alt-B** goes **b**ack a word, to its start: the `f` of `four`.
- **Ctrl-F** and **Ctrl-B** move one character, as the **Right** and **Left** arrows do.

Fixing a word at the start of a long line is Ctrl-A and Alt-F, not twenty presses of Left.

## Cutting and pasting

Readline calls cutting *killing*, and pasting *yanking*. What a key kills goes on the **kill ring**, from which Ctrl-Y yanks it back. With the cursor at the end of the line:

```text
Ctrl-E Ctrl-W $ echo one two three
                                   ^
Ctrl-W        $ echo one two
                             ^
Ctrl-Y        $ echo one two three four
                                       ^
```

- **Ctrl-W** kills the word before the cursor, back to the space before it: `four`, then `three `.
- **Ctrl-Y** yanked back `three four` at once. Kills made one after another join into one piece of the kill ring, so a few Ctrl-Ws come back with one Ctrl-Y.

From there:

```text
Alt-B Alt-B   $ echo one two three four
                             ^
Ctrl-U        $ three four
                ^
Ctrl-_        $ echo one two three four
                             ^
Ctrl-K        $ echo one two
                             ^
Ctrl-_        $ echo one two three four
                                       ^
Ctrl-A Alt-D  $  one two three four
                ^
```

- **Ctrl-U** kills everything **before** the cursor, here `echo one two `. **Ctrl-K** kills everything **from** the cursor to the end.
- **Ctrl-_**, Ctrl with the key that types `_`, **undoes** the last change, one change at a time, back to the empty line. **Ctrl-X Ctrl-U**, Ctrl-X and then Ctrl-U, is undo as well.
- **Alt-D** kills the word **after** the cursor: from the start of the line, `echo`, which leaves the space after it.

Ctrl-U is the quickest way to empty a line you have given up on, and the line is still in the kill ring if you change your mind. **Ctrl-C** gives up on it too: Bash prints `^C` and a new prompt, and the line is not kept anywhere.

### When the browser keeps the key

The terminal here is in a browser, and on Windows and Linux the browser keeps a few Ctrl keys for itself: **Ctrl-W** closes the tab and **Ctrl-T** opens one, and the terminal never sees them. On a Mac the browser uses Command, so every Ctrl key reaches Bash. Where Ctrl-W is lost, **Escape and then Backspace** kills the word before the cursor instead, with a difference you can see on a path:

```text
typed         $ ls -ld notes/2026/october
                                         ^
Esc Backspace $ ls -ld notes/2026/
                                  ^
Ctrl-W        $ ls -ld
                       ^
```

**Escape Backspace** stops at the `/`: to it, a word is letters and digits. **Ctrl-W** goes back to the space, so it took the whole of `notes/2026/`.

## Three more keys

**Ctrl-T** swaps the character before the cursor with the one under it, for the commonest typo there is. Type `ehco hi`, then Ctrl-A and Ctrl-F twice, so the cursor is on the `c`:

```text
moved         $ ehco hi
                  ^
Ctrl-T        $ echo hi
                   ^
```

**Alt-.** inserts the last word of the previous command, as `!$` does, but on the line, where you see it before you press Enter. After `mkdir -p notes/2026/october`, type `ls -ld ` and press Alt-.:

```text
ls -ld Alt-.  $ ls -ld notes/2026/october
                                         ^
```

```console runnable
$ mkdir -p notes/2026/october

$ ls -ld notes/2026/october
drwxr-xr-x 2 learner learner 4096 Oct 27 23:36 notes/2026/october
```

**Ctrl-D** deletes the character under the cursor. On an **empty** line it means *end of input*, and the shell exits. In a shell started inside this one, that is harmless:

```console runnable
$ bash

$
exit
```

**`bash`** started a second shell; **Ctrl-D** on its empty line ended it, and it printed **`exit`** as it went. In your terminal's own shell, Ctrl-D would close it, as `exit` would.

**Ctrl-L** clears the screen and puts the prompt and the line you are typing at the top, as `clear` does.

```quiz
id: editing-kill-keys
question: "The cursor is on the d of  cp report.txt drafts/report-old.txt  and you press Ctrl-K. What is left?"
options:
  - text: "cp report.txt "
    correct: true
  - "drafts/report-old.txt"
  - "cp report.txt drafts/"
  - "The whole line, unchanged"
explanation: "Ctrl-K kills from the cursor to the end of the line, so everything from the d on is gone. Ctrl-U would kill what is before the cursor, leaving drafts/report-old.txt, and Ctrl-Y would bring either back."
```

## Which key does what: bind

Readline's commands have names, and **`bind`**, a builtin, shows which keys run them. **`-q`**, *query*, names one command:

```console runnable
$ bind -q beginning-of-line
beginning-of-line can be invoked via "\C-a", "\eOH", "\e[1~", "\e[H".

$ bind -q end-of-line
end-of-line can be invoked via "\C-e", "\eOF", "\e[4~", "\e[F".

$ bind -q unix-word-rubout
unix-word-rubout can be invoked via "\C-w".

$ bind -q yank
yank can be invoked via "\C-y".

$ bind -q undo
undo can be invoked via "\C-x\C-u", "\C-_".

$ bind -q yank-last-arg
yank-last-arg can be invoked via "\e.", "\e_".

$ bind -q transpose-chars
transpose-chars can be invoked via "\C-t".

$ bind -l | wc -l
176
```

The keys are written as the terminal sends them:

- **`\C-a`** is Ctrl-A.
- **`\e`** is Escape, so **`\e.`** is Alt-. or Escape and then `.`.
- **`\eOH`**, **`\e[1~`** and **`\e[H`** are what different terminals send for the **Home** key: a key without a letter of its own arrives as Escape and a few characters. **`\e[4~`** and the others for `end-of-line` are the End key.
- **`\C-x\C-u`** is two keys, one after the other.

**`unix-word-rubout`** is Ctrl-W's command, *rubout* being the old word for deleting backwards; **`yank-last-arg`** is Alt-., with **`\e_`**, Alt-_, as a second key for it. **`bind -l`** lists every Readline command by name, **176** of them, most with no key at all.

## vi's keys

Readline has a second set of keys, vi's, for people who use that editor; [[editors-and-terminals]] teaches it. **`set -o vi`** switches to them:

```console runnable
$ set -o vi

$ set -o | grep -E '^(emacs|vi) '
emacs          	off
vi             	on
```

**`set -o`** with no name lists the shell's options as on or off; **`emacs`**, the keys so far, is off now, and **`vi`** on. In vi mode you type into the line as usual. **Escape** switches to vi's *command mode*, where letters are commands, as they are in vi. Type `echo one two three`, then:

```text
Escape 0      $ echo one two three
                ^
w             $ echo one two three
                     ^
cw ONE        $ echo ONE two three
                        ^
Escape A four $ echo ONE two three four
                                       ^
Escape k      $ echo ONE two three four
                ^
```

- **`0`** goes to the start of the line, and **`w`** forward a word.
- **`cw`**, *change word*, removes the word and lets you type: `ONE`.
- **Escape** and **`A`** go to the end and type there, *append*: ` four`. Enter ran the line.
- On the next empty line, **Escape** and **`k`**, up, brought back the previous command.

**`set -o emacs`** goes back to the keys this lesson started with. Either setting lasts until the shell exits.

```console runnable
$ set -o emacs
```

## Editing a command in an editor

A long command, or one over several lines, is easier to change in an editor. **`fc`**, *fix command*, opens the previous command in one. It uses the editor named in **`FCEDIT`**, or else **`EDITOR`**, and **vi** if neither is set; in this sandbox none is:

```console runnable
$ echo $EDITOR $FCEDIT $VISUAL


$ export EDITOR=nano

$ echo hello
hello
```

**`export EDITOR=nano`** names nano, the simpler editor, for this shell and every program it starts; `git`, `crontab` and others read `EDITOR` too. Now **`fc`**:

```text
  GNU nano 8.7.1                  /tmp/bash-fc.bpHuyl
echo hello







                                [ Read 1 line ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

nano has the command in a file of its own in `/tmp`. Press **End** and type ` world`; the `*` after the file name says it has changed. **Ctrl-S** saves and **Ctrl-X** leaves nano, and Bash prints the command and runs it:

```console runnable
$ fc
echo hello world
hello world

$ fc -l -3
3	 export EDITOR=nano
4	 echo hello
5	 echo hello world
```

**`fc -l -3`**, *list*, prints the last three entries of the history, as `history 3` would. The edited command took the place of `fc` in it: entry 5 is `echo hello world`.

**Ctrl-X Ctrl-E** does the same for the line you are typing, before it has run. It uses **`VISUAL`**, then **`EDITOR`**. Type `for f in one two three; do echo $f; done`, press Ctrl-X Ctrl-E, and in nano add a second line, `echo done`:

```text
  GNU nano 8.7.1                  /tmp/bash-fc.TwItDi *
for f in one two three; do echo $f; done
echo done






                                [ Read 1 line ]
^G Help      ^O Write Out ^F Where Is  ^K Cut       ^T Execute   ^C Location
^X Exit      ^R Read File ^\ Replace   ^U Paste     ^J Justify   ^/ Go To Line
```

Saving and leaving runs both lines, one after the other, each printed before it runs:

```console runnable
$ for f in one two three; do echo $f; done
for f in one two three; do echo $f; done
one
two
three
echo done
done
```

The `for` loop is [[scripting-basics]]'s; here it is a long line to edit.

## Your own keys: ~/.inputrc

Readline reads its settings from **`~/.inputrc`** when a program using it starts. If that file does not exist, it reads **`/etc/inputrc`**, the system's, and if it does, it reads **only** yours, so yours should begin by including the system's. Make one with `printf`, which writes each argument on a line of its own here:

```console runnable
$ printf '%s\n' '$include /etc/inputrc' '"\e[A": history-search-backward' '"\e[B": history-search-forward' 'set completion-ignore-case on' > ~/.inputrc

$ cat ~/.inputrc
$include /etc/inputrc
"\e[A": history-search-backward
"\e[B": history-search-forward
set completion-ignore-case on
```

- **`$include /etc/inputrc`** reads the system's file first. It binds the Home and End keys as some terminals send them, `\e[1~` and `\e[4~`; a `~/.inputrc` without this line loses them.
- **`"\e[A": history-search-backward`** binds a key, written as the terminal sends it between double quotes, to a command, after a colon. **`\e[A`** is the **Up** arrow, and `\e[B` Down.
- **`set completion-ignore-case on`** sets one of Readline's variables: Tab completion, the next lesson, ignores the difference between capitals and small letters.

To find what a key sends, press **Ctrl-V** and then the key: Ctrl-V inserts the next key as it arrives instead of running it. Ctrl-V and Up:

```text
Ctrl-V Up     $ ^[[A
                    ^
```

**`^[`** is how the terminal shows Escape, so Up sends Escape, `[` and `A`: `\e[A` in Readline's notation.

A new shell reads `~/.inputrc` as it starts. **`bind -f`** reads it into this one now:

```console runnable
$ bind -f ~/.inputrc

$ bind -q history-search-backward
history-search-backward can be invoked via "\e[5~", "\e[A".

$ bind -v | grep completion-ignore-case
set completion-ignore-case on
```

**`\e[A`**, Up, now runs `history-search-backward`. **`\e[5~`** is Page Up, which Readline binds to it already when it knows the terminal's type, as it does here. **`bind -v`** prints every Readline variable as an inputrc line. Now Up searches the history for lines that start with what you typed. Type `echo h` and press Up:

```text
echo h Up     $ echo hi
                      ^
```

The line became **`echo hi`**, the last command starting with `echo h`; every command since was skipped. The cursor stays after the `echo h` you typed, so the next Up looks for an older one with the same start. On an empty line, Up goes back one command, as before.

A key can also type text, a **macro**, written in quotes on the right. `bind` takes an inputrc line, so a binding can be tried before it goes in the file:

```console runnable
$ bind '"\C-xh": "head -n 3 "'

$ bind -s
"\C-xh": "head -n 3 "
```

**`\C-xh`** is Ctrl-X and then H. **`bind -s`** lists the macros. Press Ctrl-X H, type `/etc/services`, and Enter:

```text
Ctrl-X H      $ head -n 3 /etc/services
                                       ^
```

```console runnable
$ head -n 3 /etc/services
# Network services, Internet style
#
# Updated from https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.xhtml .
```

A binding made with `bind` at the prompt lasts until the shell exits; one in `~/.inputrc` is in every shell from then on. The sandbox gives you back a new account's files at the start of each lesson, so this lesson's `~/.inputrc` will be gone in the next.

```quiz
id: editing-inputrc
question: "A ~/.inputrc holds only the line  \"\\e[A\": history-search-backward. What else changes for the shell that reads it?"
options:
  - text: "Readline no longer reads /etc/inputrc, so the system's bindings in it are gone"
    correct: true
  - "Nothing: Readline reads /etc/inputrc and then ~/.inputrc"
  - "The Down arrow searches forward as well"
  - "Bash's history is no longer saved"
explanation: "Readline reads ~/.inputrc instead of /etc/inputrc, not after it, so a file of your own starts with $include /etc/inputrc to keep the system's. The Down arrow needs a binding of its own, \"\\e[B\": history-search-forward."
```

```mistakes
- **Pressing Ctrl-W in a browser on Windows or Linux.** The browser closes its tab. Use Escape and then Backspace.
- **Holding Option for Alt on a Mac.** It types a character such as `ƒ`. Press Escape, let go, and then the key.
- **Pressing Ctrl-D to delete on an empty line.** On an empty line it ends the shell.
- **Writing a `~/.inputrc` without `$include /etc/inputrc`.** Readline reads yours instead of the system's, not as well as it.
- **Editing `~/.inputrc` and expecting the shell to notice.** A shell reads it when it starts. Run `bind -f ~/.inputrc`, or open a new terminal.
- **Leaving `fc` without saving to cancel it.** Bash runs what is in the file when the editor exits, saved or not. To run nothing, delete every line, then save and leave.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/the-command-line/editing-the-line`, and two of them in `~/.inputrc`, which a new shell reads. `nano ~/.inputrc` edits it; `printf`, as in the lesson, writes it.

```task
id: editing-prefix-search
title: Search the history with the arrows
goal: |
  Write a `~/.inputrc` that makes Up search back through the history for commands starting with what is already on the line, and Down search forward, and that keeps the system's `/etc/inputrc`.
setup: mkdir -p /home/learner/lab/the-command-line/editing-the-line
hints:
  - 'Up sends `\e[A` and Down `\e[B`; the commands are `history-search-backward` and `history-search-forward`.'
  - 'The first line is `$include /etc/inputrc`.'
checks:
  - name: Up and Down run the history searches
    run: bash --norc -i -c 'bind -q history-search-backward; bind -q history-search-forward' </dev/null 2>/dev/null
    match: 'history-search-backward can be invoked via .*"\\e\[A".*\nhistory-search-forward can be invoked via .*"\\e\[B".*'
  - name: ~/.inputrc keeps /etc/inputrc's bindings
    run: test -f /home/learner/.inputrc && bash --norc -i -c 'bind -q beginning-of-line' </dev/null 2>/dev/null
    match: '.*"\\e\[1~".*'
solution: |
  printf '%s\n' '$include /etc/inputrc' '"\e[A": history-search-backward' '"\e[B": history-search-forward' > ~/.inputrc
  bind -f ~/.inputrc
```

```task
id: editing-macro
title: A key that types a command
goal: |
  In `~/.inputrc`, make Ctrl-X and then G type `grep -n ` on the line, with the space after it, ready for a pattern and a file. Keep the system's `/etc/inputrc`.
setup: mkdir -p /home/learner/lab/the-command-line/editing-the-line
hints:
  - 'Ctrl-X and then G is written `"\C-xg"`; a macro is the text in double quotes after the colon.'
  - '`bind -s` lists the macros a shell has; `bind -f ~/.inputrc` reads the file into this one.'
checks:
  - name: Ctrl-X G types grep -n and a space
    run: bash --norc -i -c 'bind -s' </dev/null 2>/dev/null | grep -F '"\C-xg"'
    expect: '"\C-xg": "grep -n "'
  - name: ~/.inputrc keeps /etc/inputrc's bindings
    run: bash --norc -i -c 'bind -s' </dev/null 2>/dev/null | grep -qF '"\C-xg"' && bash --norc -i -c 'bind -q beginning-of-line' </dev/null 2>/dev/null
    match: '.*"\\e\[1~".*'
solution: |
  printf '%s\n' '$include /etc/inputrc' '"\C-xg": "grep -n "' >> ~/.inputrc
  bind -f ~/.inputrc
  bind -s
```

```task
id: editing-find-a-key
title: Find a command's key
goal: |
  Readline has a command, `capitalize-word`, that makes the word at the cursor start with a capital. Find the key that runs it, and write the key into `~/lab/the-command-line/editing-the-line/key.txt` as `bind` writes it, such as `\C-a`.
setup: mkdir -p /home/learner/lab/the-command-line/editing-the-line
hints:
  - '`bind -q` takes a command''s name.'
  - '`echo` with the key in single quotes, so the backslash stays: `echo ''\C-a'' > key.txt`.'
checks:
  - name: key.txt holds capitalize-word's key
    run: cat /home/learner/lab/the-command-line/editing-the-line/key.txt
    match: '"?\\ec"?'
solution: |
  cd ~/lab/the-command-line/editing-the-line
  bind -q capitalize-word
  echo '\ec' > key.txt
```
