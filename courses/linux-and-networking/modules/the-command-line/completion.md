---
id: completion
title: Completion
summary: "Press Tab and Bash finishes the word you are typing: a file name, a command, a variable or a user. See why one Tab completes and another lists, change how Tab behaves with Readline's settings, and look behind it: the completion each command gets from bash-completion the first time you press Tab, compgen, which prints what Tab would offer, and complete, with which you give a command of your own a list of words or a function that works them out."
minutes: 35
objectives:
  - Complete file names, commands, variables and user names with Tab, and list or insert every choice with Tab, Alt-? and Alt-*
  - Change how Tab behaves with `completion-ignore-case`, `show-all-if-ambiguous` and `menu-complete`
  - Read a command's completion with `complete -p`, and see how bash-completion loads it at the first Tab
  - Print what Tab would offer with `compgen`, from a list of words or by kind of name
  - Give a command completions of its own with `complete -W`, `-X` and `-F`, and keep them in `~/.local/share/bash-completion/completions`
sources:
  - title: "Bash Reference Manual: Commands For Completion"
    url: https://www.gnu.org/software/bash/manual/html_node/Commands-For-Completion.html
  - title: "Bash Reference Manual: Programmable Completion"
    url: https://www.gnu.org/software/bash/manual/html_node/Programmable-Completion.html
  - title: "Bash Reference Manual: Programmable Completion Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Programmable-Completion-Builtins.html
  - title: "Bash Reference Manual: Readline Init File Syntax"
    url: https://www.gnu.org/software/bash/manual/html_node/Readline-Init-File-Syntax.html
resources:
  - title: "bash-completion"
    url: https://github.com/scop/bash-completion
    kind: tool
    note: "The project behind the 1146 completion files: how it finds and loads them, and how to write one in its style."
  - title: "Bash Reference Manual: A Programmable Completion Example"
    url: https://www.gnu.org/software/bash/manual/html_node/A-Programmable-Completion-Example.html
    kind: guide
    note: "A completion function for cd built up a step at a time, with compopt and the -o options."
---

## Tab

Type the start of a name and press **Tab**, and Bash writes the rest. It saves typing, and it saves mistakes: a name Tab wrote is a name that exists. Make the lesson's folder and a few files to complete:

```console runnable
$ mkdir -p ~/lab/the-command-line/completion/recipes

$ cd ~/lab/the-command-line/completion

$ touch recipes/pancakes.txt recipes/porridge.txt recipes/soup.txt todo.md

$ echo 'Sales rose in October.' > summary.txt

$ echo '2025: 41 orders' > report-2025.txt

$ echo '2026: 57 orders' > report-2026.txt

$ ls -F
recipes/  report-2025.txt  report-2026.txt  summary.txt  todo.md
```

`ls -F` puts a `/` after each directory. The examples below show the line after the keys on their left, with a `^` under the cursor, as in the last lesson. Type `cat su`, without Enter, and press Tab:

```text
typed         $ cat su
                      ^
Tab           $ cat summary.txt
                                ^
```

One name starts with `su`, so Tab wrote the rest of it, `mmary.txt`, and a space after it, which is why the `^` stands one place past the name. The space says the word is finished, and the next one can start. Press Enter and `cat` prints `Sales rose in October.`

### When more than one name fits

Two names start with `rep`. Type `cat rep` and press Tab three times:

```text
Tab           $ cat report-202
                              ^
Tab           $ cat report-202
                              ^
Tab           report-2025.txt  report-2026.txt
              $ cat report-202
                              ^
6 Tab         $ cat report-2026.txt
                                    ^
```

- The **first Tab** wrote as far as the two names agree, `report-202`, with no space after it, because the word is not finished.
- The **second Tab** had nothing to add, and did nothing.
- The **third Tab** listed the names that fit, and gave the line back as it was.
- Typing `6` made the name certain, and one more Tab finished it.

Readline lists the choices only when the Tab before changed nothing. When the first Tab cannot add anything, the second one lists. Here `ls rec` finds the one directory, and `p` leaves two names that agree on nothing after it:

```text
Tab           $ ls recipes/
                           ^
p Tab         $ ls recipes/p
                            ^
Tab           pancakes.txt  porridge.txt
              $ ls recipes/p
                            ^
o Tab         $ ls recipes/porridge.txt
                                        ^
```

A directory gets a `/` and no space, so you can go on into it with the next Tab. So the habit is: press Tab, and when the word stops short, press it again until the list comes.

## What Tab completes

The word decides what Tab looks for:

- The **first word** on the line is a command: an alias, a function, a builtin or a program in the directories of `PATH`.
- A word that starts with **`$`** is a variable name.
- A word that starts with **`~`** is a user name, for that user's home directory.
- **Anything else** is a file name, as above.

```text
whoa Tab          $ whoami
                           ^
echo $HISTF Tab   $ echo $HISTFILE
                                  ^
ls ~lea Tab       $ ls ~learner/
                                ^
```

`whoami` is the one command that starts with `whoa`. `$HISTFILE` has no space after it, because `$HISTFILESIZE` starts the same way. `~lea` became `~learner/`, the home of the user `learner`. A command's own completion, which comes after the next section, can change what its later words offer.

### Many choices, and two more keys

When 100 names or more fit, Readline asks before it fills the screen. Type `ls /usr/share/bash-completion/completions/` and press Tab twice:

```text
$ ls /usr/share/bash-completion/completions/
Display all 1146 possibilities? (y or n)
```

`n` gives the line back. `y` shows the names a screenful at a time, with `--More--` at the foot of each:

```text
2to3                       ciptool                    munin-node-configure
7z                         civclient                  munin-run
7za                        civserver                  munin-update
…
_chfn                      declare                    pdftotext
--More--
```

Space shows the next screenful, and `q` stops and gives the line back. The 100 is a Readline setting, `completion-query-items`.

Two keys work on the whole list. **Alt-?** lists the choices, as the second or third Tab does. **Alt-\*** puts every choice on the line, with spaces between them. On a Mac, press Escape and then `?` or `*`, as with every Alt key in the last lesson. After `ls recipes/`:

```text
Alt-?         pancakes.txt  porridge.txt  soup.txt
              $ ls recipes/
                           ^
Alt-*         $ ls recipes/pancakes.txt recipes/porridge.txt recipes/soup.txt
                                                                              ^
```

Enter runs the line Alt-\* wrote:

```console
$ ls recipes/pancakes.txt recipes/porridge.txt recipes/soup.txt
recipes/pancakes.txt  recipes/porridge.txt  recipes/soup.txt
```

```quiz
id: completion-tab
question: "A folder holds notes-may.txt and notes-june.txt. You type  cat no  and press Tab once. What is on the line?"
options:
  - text: "cat notes-"
    correct: true
  - "cat notes-may.txt, with a space after it"
  - "cat no, with the two names listed under it"
  - "cat notes-june.txt notes-may.txt"
explanation: "Tab writes as far as the names agree, notes-, and adds no space, because the word is not finished. The next Tab has nothing to add; the one after lists both names. Alt-* would write both names on the line."
```

## Tab's settings

How Tab behaves is set by Readline variables, the settings `bind -v` lists. Three of them:

```console runnable
$ bind -v | grep -E 'completion-ignore-case|show-all-if-ambiguous|completion-query-items'
set completion-ignore-case off
set show-all-if-ambiguous off
set completion-query-items 100
```

`bind 'set NAME VALUE'` changes one in this shell. Turn two of them on:

```console runnable
$ bind 'set completion-ignore-case on'

$ bind 'set show-all-if-ambiguous on'
```

```text
cat SU Tab    $ cat summary.txt
                                ^
cat rep Tab   report-2025.txt  report-2026.txt
              $ cat report-202
                              ^
```

- **`completion-ignore-case on`** lets `SU` match `summary.txt`. Tab writes the name with the case the file has.
- **`show-all-if-ambiguous on`** lists the choices at the first Tab, as it writes the part the names share. There is no second or third Tab to press.

Tab itself is a key bound to a Readline command, `complete`. Bound to **`menu-complete`** instead, each Tab puts the next whole name on the line:

```console runnable
$ bind '"\t": menu-complete'
```

```text
cat rep Tab   $ cat report-2025.txt
                                    ^
Tab           $ cat report-2026.txt
                                    ^
Tab           $ cat report-202
                              ^
```

After the last name, the next Tab goes back to the part they share, and the one after starts again at the first name. Put Tab and the two settings back as they were:

```console runnable
$ bind '"\t": complete'

$ bind 'set completion-ignore-case off'

$ bind 'set show-all-if-ambiguous off'
```

`bind` changes only the shell it runs in. To keep a setting, write it in `~/.inputrc`, as a line such as `set completion-ignore-case on` under `$include /etc/inputrc`, the way the last lesson kept its keys.

## A command's own completion

For many commands, Tab knows more than file names. After `apt`, it knows `apt`'s subcommands:

```text
apt ins Tab   $ apt install
                            ^
```

That comes from a **completion specification**, a *compspec*: a rule, set with the `complete` builtin, for what the words after one command can be. `complete -p` prints a command's rule. It did not have one before that Tab:

```console
$ complete -p apt
bash: complete: apt: no completion specification
```

and has one after it:

```console runnable
$ complete -p apt
complete -o nosort -F _apt apt
```

The line is the `complete` command that would set the rule again. `-F _apt` makes Bash call the shell function `_apt` to work out the words, and `-o nosort` shows them in the function's order instead of sorting them.

### bash-completion, a file per command

Those rules come from **bash-completion**, a package of them for over a thousand commands. A new account's `~/.bashrc` reads it, unless Bash is running in POSIX mode:

```console runnable
$ sed -n 111,117p ~/.bashrc
if ! shopt -oq posix; then
  if [ -f /usr/share/bash-completion/bash_completion ]; then
    . /usr/share/bash-completion/bash_completion
  elif [ -f /etc/bash_completion ]; then
    . /etc/bash_completion
  fi
fi
```

Each command's rule is in a file of its own, named after the command, and bash-completion reads a file only when you first press Tab after that command:

```console runnable
$ complete -p -D
complete -F _comp_complete_load -D

$ complete -p | wc -l
133

$ ls /usr/share/bash-completion/completions | wc -l
1146

$ ls /usr/share/bash-completion/completions | grep '^apt'
apt
apt-build
apt-cache
apt-get
apt-mark
aptitude
aptitude-curses
```

- **`-D`** is the default rule, for a command that has none yet. Its function, `_comp_complete_load`, looks for a file named after the command, first in `~/.local/share/bash-completion/completions` and then in `/usr/share/bash-completion/completions`. It reads the file, and returns 124, which tells Bash to start the completion again with the rule the file set.
- This shell has 133 rules, and 1146 files are waiting. Reading every file at the start would slow down every terminal you open.

Your own rules go in the first of those directories, which is where this lesson's last part puts one.

## compgen: what Tab would offer

`compgen` takes the options `complete` takes, and prints the words they would offer, one a line. It is how you try a rule before you set it, and how a completion function makes its list. `-W` gives the words; the word after `--` is what has been typed so far, and only the words that start with it are printed:

```console runnable
$ compgen -W 'start stop status restart' -- st
start
stop
status

$ compgen -W 'start stop status restart' -- sta
start
status
```

The `--` ends the options, so a typed word that starts with `-` is not taken for one. Instead of a list, an option can name a kind of word:

```console runnable
$ compgen -f report
report-2025.txt
report-2026.txt

$ compgen -d
recipes

$ compgen -v HIST
HISTCMD
HISTCONTROL
HISTFILE
HISTFILESIZE
HISTSIZE

$ compgen -u l
lp
list
learner

$ compgen -a
alert
egrep
fgrep
grep
l
la
ll
ls

$ compgen -b | wc -l
61
```

| Option | Offers |
| --- | --- |
| `-f` | file and directory names |
| `-d` | directory names |
| `-c` | command names: aliases, functions, builtins and programs |
| `-v` | variable names |
| `-u` | user names, from the user database |
| `-a` | aliases, here the ones `~/.bashrc` sets |
| `-b` | Bash's builtins, 61 of them |
| `-k` | reserved words, such as `if` and `while` |
| `-A function` | function names; `-A` takes a long name for every kind |

`-c` prints some commands twice:

```console runnable
$ compgen -c who
who
whoami
who
whoami

$ echo $PATH
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

$ ls -ld /bin
lrwxrwxrwx 1 root root 7 Apr 20  2026 /bin -> usr/bin

$ compgen -c who | sort -u
who
whoami
```

`compgen -c` looks in each directory of `PATH`, and on Ubuntu `/bin` is a link to `/usr/bin`, so it finds the same programs twice. Readline drops the copies before it lists anything, so Tab shows `who` and `whoami` once. `sort -u` does the same for compgen's output.

Bash 5.3 added `-V`, which keeps the words in an array instead of printing them:

```console runnable
$ compgen -V found -W 'start stop status restart' -- sta

$ echo "${#found[@]}: ${found[@]}"
2: start status
```

`${#found[@]}` is the number of words, and `${found[@]}` the words. A Bash older than 5.3, such as Ubuntu 24.04's, does not have `-V`.

## Completions of your own

`complete -W` gives a command a list of words. The command does not have to exist: the rule is for the name. Give one called `pack` three sizes:

```console runnable
$ complete -W 'small medium large' pack
```

```text
pack Tab Tab  large   medium  small
              $ pack
                     ^
m Tab         $ pack medium
                            ^
```

The list is sorted, whatever the order in the rule. The words are expanded at each Tab, as the shell expands a command's words, so in single quotes a command substitution runs afresh every time: after `complete -W '$(ls recipes)' rr`, Tab after `rr` offers the files in `recipes` as they are at that moment. `complete -p` prints the rule back:

```console runnable
$ complete -p pack
complete -W 'small medium large' pack
```

`-X` takes words away. Its argument is a pattern, as in a glob: the names that match are removed, and with a `!` in front, the names that do **not** match are. With `-f`, that makes a command that offers only `.txt` files:

```console runnable
$ complete -f -X '!*.txt' show
```

```text
show Tab Tab  report-2025.txt  report-2026.txt  summary.txt
              $ show
                     ^
```

`todo.md` is not offered, and neither is `recipes`, a directory whose name does not end in `.txt`. The single quotes matter: unquoted, the shell would read `!*` as history's "the last command's words" before `complete` saw it. `complete -r` removes rules:

```console runnable
$ complete -r pack show

$ complete -p pack
bash: complete: pack: no completion specification
```

### A function: complete -F

A list is the same for every word. For words that depend on their place on the line, or that are only known when Tab is pressed, `-F` names a function, and Bash calls it at each Tab with:

- **`$1`**, the command's name; **`$2`**, the word being completed; **`$3`**, the word before it;
- **`COMP_WORDS`**, an array of the words on the line, and **`COMP_CWORD`**, the index in it of the word being completed: 1 for the first word after the command.

The function puts the choices in the array **`COMPREPLY`**. Bash does not check them against what has been typed, so the function does, with `compgen` and `-- "$2"`. This one offers sizes for `pack`'s first word and colours for its second, and is written to a file named `pack` in your own completions directory, which bash-completion reads at the first Tab:

```sh runnable
mkdir -p ~/.local/share/bash-completion/completions
cat > ~/.local/share/bash-completion/completions/pack <<'EOF'
_pack() {
  case $COMP_CWORD in
    1) COMPREPLY=($(compgen -W 'small medium large' -- "$2")) ;;
    2) COMPREPLY=($(compgen -W 'red green blue' -- "$2")) ;;
  esac
}
complete -F _pack pack
EOF
```

The `'EOF'` in quotes writes the lines as they are, `$COMP_CWORD` and `$2` included, instead of expanding them now. `pack` has no rule yet, so the next Tab after it reads the file:

```text
pack Tab Tab  large   medium  small
              $ pack
                     ^
s Tab         $ pack small
                           ^
Tab Tab       blue   green  red
              $ pack small
                           ^
g Tab         $ pack small green
                                 ^
Tab           $ pack small green
                                 ^
```

For the third word, `COMP_CWORD` is 3, which neither line of the `case` matches, so `COMPREPLY` is empty and Tab offers nothing. The rule is the one the file set:

```console runnable
$ complete -p pack
complete -F _pack pack
```

To test a function, call it the way Bash does: set the two variables, pass the three arguments, and print `COMPREPLY`:

```console runnable
$ COMP_WORDS=(pack small g); COMP_CWORD=2

$ _pack pack g small

$ echo "${COMPREPLY[@]}"
green

$ COMP_WORDS=(pack ''); COMP_CWORD=1

$ _pack pack '' pack

$ echo "${COMPREPLY[@]}"
small medium large
```

For the first word after the command, `$3`, the word before it, is the command's name. Because the file is in `~/.local/share/bash-completion/completions`, every terminal you open finds it the same way.

`COMPREPLY=($(compgen …))` splits compgen's output at spaces, and would expand a `*` in it as a glob. That is fine for words like these, and it is what most completion files you will read do. For names with spaces in them, `compgen -V COMPREPLY …` puts the words in `COMPREPLY` whole.

```quiz
id: completion-arguments
question: "Bash calls a -F function to complete the line  pack small gr . What are $2 and $3?"
options:
  - text: "gr and small"
    correct: true
  - "small and gr"
  - "pack and gr"
  - "gr and pack"
explanation: "$2 is the word being completed, gr, and $3 is the word before it, small. $1 is the command's name, pack. COMP_CWORD is 2, and COMP_WORDS is (pack small gr)."
```

```quiz
id: completion-filter
question: "Which line makes Tab after  view  offer only the .pdf files?"
options:
  - text: "complete -f -X '!*.pdf' view"
    correct: true
  - "complete -f -X '*.pdf' view"
  - "complete -W '*.pdf' view"
  - "compgen -f -X '!*.pdf' view"
explanation: "-X removes the names that match its pattern, and the ! in front turns it round: it removes the ones that do not match. Without the !, it removes the PDFs. -W does not expand globs, so it offers the text *.pdf itself, and compgen prints matches once instead of setting a rule."
```

```mistakes
- **Waiting for the second Tab to list.** When the first Tab wrote part of a name, the second has nothing to add, and the third lists. Or set `show-all-if-ambiguous on`, and the first one lists.
- **Typing `complete` in a terminal and expecting the next one to have it.** A rule lasts as long as the shell. Keep it in a file named after the command in `~/.local/share/bash-completion/completions`.
- **Leaving an error in a completion file.** bash-completion prints the error at the first Tab, gives the command a rule that completes file names, `complete -F _comp_complete_minimal`, and does not read the file again in that shell. Fix the file, then `complete -r` the command, or open a new terminal.
- **Setting `COMPREPLY` to every word, without `compgen -- "$2"`.** Bash does not filter what a function returns, so after `pack m` Tab completes nothing and lists all three words.
- **Leaving a `-X` or `-W` argument unquoted.** The shell expands it once, as it reads the `complete` line: `!*` becomes the last command's words, `*.txt` the names in the current folder, and `$(ls)` the files there now. In single quotes, `complete` gets the text, and expands `-W`'s words afresh at each Tab.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/the-command-line/completion`, and in files a new shell reads: `~/.inputrc`, and your own completions directory, `~/.local/share/bash-completion/completions`.

```task
id: completion-words
title: Words for a command of your own
goal: |
  Make Tab offer `staging` and `production` after a command called `deploy`, in every terminal from now on. Write the `complete -W` line into a file named `deploy` in `~/.local/share/bash-completion/completions`.
setup: mkdir -p /home/learner/lab/the-command-line/completion
hints:
  - 'The directory may not exist yet: `mkdir -p ~/.local/share/bash-completion/completions`.'
  - '`echo "complete -W ''staging production'' deploy"` prints the line; `>` writes it into the file.'
  - 'Press Tab after `deploy` in a new terminal to see it work.'
checks:
  - name: the file gives deploy the two words
    run: bash --norc -c '. /home/learner/.local/share/bash-completion/completions/deploy && complete -p deploy'
    match: "complete .*-W '(staging production|production staging)'.* deploy"
solution: |
  mkdir -p ~/.local/share/bash-completion/completions
  echo "complete -W 'staging production' deploy" > ~/.local/share/bash-completion/completions/deploy
  cat ~/.local/share/bash-completion/completions/deploy
```

```task
id: completion-settings
title: Tab that ignores case and lists at once
goal: |
  Make Tab match names whatever their case, so `cat SU` completes to `cat summary.txt`, and list the choices at the first Tab when more than one name fits. Set both in `~/.inputrc`, and keep the system's `/etc/inputrc`.
setup: mkdir -p /home/learner/lab/the-command-line/completion
hints:
  - 'The settings are `completion-ignore-case` and `show-all-if-ambiguous`; in `~/.inputrc` each is a line such as `set completion-ignore-case on`.'
  - 'The first line is `$include /etc/inputrc`. `bind -f ~/.inputrc` reads the file into this shell.'
checks:
  - name: both settings are on
    run: bash --norc -i -c 'bind -v' </dev/null 2>/dev/null | grep -E '^set (completion-ignore-case|show-all-if-ambiguous) '
    expect: |
      set completion-ignore-case on
      set show-all-if-ambiguous on
  - name: ~/.inputrc keeps /etc/inputrc's bindings
    run: test -f /home/learner/.inputrc && bash --norc -i -c 'bind -q beginning-of-line' </dev/null 2>/dev/null
    match: '.*"\\e\[1~".*'
solution: |
  printf '%s\n' '$include /etc/inputrc' 'set completion-ignore-case on' 'set show-all-if-ambiguous on' > ~/.inputrc
  bind -f ~/.inputrc
```

```task
id: completion-function
title: Complete from a directory
goal: |
  `~/lab/the-command-line/completion/recipes` holds a `.txt` file for each recipe. Make Tab after a command called `recipe` offer the recipe names without `.txt`, read from that directory each time Tab is pressed, so that a recipe added later is offered too. Write the function and its `complete -F` line in a file named `recipe` in `~/.local/share/bash-completion/completions`.
setup: |
  mkdir -p /home/learner/lab/the-command-line/completion/recipes
  cd /home/learner/lab/the-command-line/completion/recipes && touch pancakes.txt porridge.txt soup.txt
hints:
  - '`basename -s .txt` takes `.txt` off every name it is given: `basename -s .txt ~/lab/the-command-line/completion/recipes/*.txt`.'
  - 'Work the names out inside the function, so they are read at each Tab, and keep the ones that start with the typed word with `compgen -W "$names" -- "$2"`.'
  - 'Test it by hand: `COMP_WORDS=(recipe p); COMP_CWORD=1`, then `_recipe recipe p recipe` and `echo "${COMPREPLY[@]}"`.'
checks:
  - name: recipe p offers the recipes that start with p
    run: |
      bash --norc -c '
      . /home/learner/.local/share/bash-completion/completions/recipe || exit
      f=$(complete -p recipe | sed -n "s/.* -F \([^ ]*\) .*/\1/p")
      [ -n "$f" ] || { echo "no -F function: $(complete -p recipe 2>&1)"; exit; }
      COMP_WORDS=(recipe p); COMP_CWORD=1; COMP_LINE="recipe p"; COMP_POINT=8
      "$f" recipe p recipe
      got=$(printf "%s\n" "${COMPREPLY[@]}" | sort | paste -sd " " -)
      want=$(cd /home/learner/lab/the-command-line/completion/recipes && ls p*.txt | sed "s/\.txt\$//" | sort | paste -sd " " -)
      if [ "$got" = "$want" ]; then echo "offered: every recipe starting with p"; else echo "offered: $got; the folder has: $want"; fi'
    expect: "offered: every recipe starting with p"
  - name: a recipe added after the file was read is offered
    run: |
      bash --norc -c '
      . /home/learner/.local/share/bash-completion/completions/recipe || exit
      f=$(complete -p recipe | sed -n "s/.* -F \([^ ]*\) .*/\1/p")
      [ -n "$f" ] || { echo "no -F function: $(complete -p recipe 2>&1)"; exit; }
      new=/home/learner/lab/the-command-line/completion/recipes/waffles.txt
      [ -e "$new" ] || { touch "$new"; made=1; }
      COMP_WORDS=(recipe w); COMP_CWORD=1; COMP_LINE="recipe w"; COMP_POINT=8
      "$f" recipe w recipe
      [ -n "$made" ] && rm -f "$new"
      printf "%s\n" "${COMPREPLY[@]}"'
    expect: waffles
solution: |
  mkdir -p ~/.local/share/bash-completion/completions
  cat > ~/.local/share/bash-completion/completions/recipe <<'EOF'
  _recipe() {
    local names
    names=$(basename -s .txt ~/lab/the-command-line/completion/recipes/*.txt)
    COMPREPLY=($(compgen -W "$names" -- "$2"))
  }
  complete -F _recipe recipe
  EOF
  . ~/.local/share/bash-completion/completions/recipe
  COMP_WORDS=(recipe p); COMP_CWORD=1
  _recipe recipe p recipe
  echo "${COMPREPLY[@]}"
```
