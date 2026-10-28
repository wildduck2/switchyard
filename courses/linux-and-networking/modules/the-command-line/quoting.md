---
id: quoting
title: Quoting
summary: "Spaces, `;`, `$`, `*`, `#` and a dozen other characters mean something to the shell. Quoting is how you tell it to take them as plain text: a backslash for one character, single quotes for everything, double quotes for everything but `$`, `` ` `` and `\\`, and `$'...'` for escapes such as `\\n` and `\\t`. Learn what each one stops, how to put a quote inside a quote, and how to write, list and remove file names with spaces, quotes and newlines in them."
minutes: 30
objectives:
  - Name the characters the shell treats specially, and see what each does unquoted
  - Tell a backslash, single quotes and double quotes apart by what each leaves the shell to expand
  - Write tabs, newlines and other characters with `$'...'`, and read a string in the form `printf %q` prints
  - Write, list and remove file names with spaces, quotes and newlines in them
  - Remove a file whose name starts with `-`, which no quoting can do
sources:
  - title: "Bash Reference Manual: Quoting"
    url: https://www.gnu.org/software/bash/manual/html_node/Quoting.html
  - title: "Bash Reference Manual: ANSI-C Quoting"
    url: https://www.gnu.org/software/bash/manual/html_node/ANSI_002dC-Quoting.html
  - title: "Bash Reference Manual: Definitions"
    url: https://www.gnu.org/software/bash/manual/html_node/Definitions.html
  - title: "GNU Coreutils: Formatting the file names"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Formatting-the-file-names.html
resources:
  - title: "Greg's Wiki: Quotes"
    url: https://mywiki.wooledge.org/Quotes
    kind: article
    note: "Each kind of quote, when to use which, and the cases where leaving a quote out goes wrong."
  - title: "David A. Wheeler: Fixing Unix/Linux/POSIX Filenames"
    url: https://dwheeler.com/essays/fixing-unix-linux-filenames.html
    kind: article
    note: "Why names with newlines, leading dashes and control characters break scripts, and how to write code that survives them."
---

## Characters the shell reads

Most characters on a command line are just text, but some tell the shell to do something:

| Characters | Unquoted, they |
|---|---|
| space, tab | separate words |
| newline | ends the command |
| `;` `&` `\|` | end a command, run it in the background, connect it to the next with a pipe |
| `(` `)` `<` `>` | group commands, redirect input and output |
| `$` `` ` `` | start an expansion: a variable, a sum, a command's output |
| `*` `?` `[` | make a glob |
| `~` `{` `}` | tilde and brace expansion |
| `#` | at the start of a word, start a comment to the end of the line |
| `!` | start a history expansion, in an interactive shell |
| `'` `"` `\` | quote |

Meet three of them, in a folder of this lesson's own:

```console runnable
$ mkdir -p ~/lab/the-command-line/quoting

$ cd ~/lab/the-command-line/quoting

$ echo one;two
one
bash: two: command not found

$ echo hello #world
hello

$ echo hello#world
hello#world
```

The `;` ended `echo one`, and the shell ran `two` as a second command, which does not exist. The `#` after a space started a comment, so `echo` got `hello` alone; inside a word, `#` is a plain character. The `>` is the one that bites:

```console runnable
$ echo 5 > 3

$ ls
3

$ cat 3
5

$ rm 3
```

`echo 5 > 3` reads to a person as "5 is more than 3". To the shell, `> 3` sends `echo`'s output into a file named `3`, and the line printed nothing. **Quoting** takes away a character's meaning, so the shell passes it on as text. There are four ways to quote.

## The backslash

A `\` takes the next character as it is, whatever it is, and is removed itself:

```console runnable
$ echo one\;two
one;two

$ echo \$HOME \~ \*
$HOME ~ *

$ echo a\ \ \ b
a   b

$ echo back\\slash
back\slash
```

`\ ` is a space that does not separate words, so the three made `a   b` one word, spaces kept. `\\` is a backslash. A backslash at the very end of a line quotes the newline, and the command goes on in the next line; Bash shows `>`, its second prompt, `PS2`, while it waits:

```console
$ echo one \
> two
one two
```

The newline and the backslash were both removed, so `echo` got `one` and `two`.

## Single quotes

Between single quotes, no character is special. Everything up to the next `'` is text, `$`, `\` and `"` included:

```console runnable
$ echo '$HOME ~ * {a,b} \ "'
$HOME ~ * {a,b} \ "
```

So a single quote cannot go between single quotes: the second `'` would end the quoting, since not even a backslash is special there. End the quoting, write the `'` with a backslash, and start again; the three pieces touch, so they are one word:

```console runnable
$ echo 'it'\''s'
it's
```

`'it'`, `\'` and `'s'` make `it's`.

## Double quotes

Between double quotes, most characters are text, spaces, `*`, `~`, `{` and `'` included, but three keep their meaning: `$`, for variables, `$((...))` and `$(...)`, the backquote, and the backslash, only before `$`, `` ` ``, `"`, `\` or a newline:

```console runnable
$ echo "$HOME ~ * {a,b}"
/home/learner ~ * {a,b}

$ echo "cost: \$5, a \"quote\", a \\ and \n"
cost: $5, a "quote", a \ and \n

$ echo "today: $(date +%A), $((2 + 2)) days"
today: Wednesday, 4 days
```

`$HOME` was expanded, and nothing else was. `\$`, `\"` and `\\` gave a `$`, a `"` and a `\`, but `\n` stayed two characters: in double quotes a backslash is only special before those five. And the result of an expansion between double quotes is not split or globbed, as the last lessons showed: that is why `"$v"` is the safe way to write a variable.

Each kind of quote can hold the other:

```console runnable
$ echo "It's $USER's turn"
It's learner's turn

$ echo 'He said "hi"'
He said "hi"
```

One more character stays special in double quotes in a terminal: `!`, which starts a history expansion, as in the History lesson:

```console runnable
$ echo "Hi!there"
bash: !there: event not found

$ echo 'Hi!there'
Hi!there
```

Bash looked for the last command that started with `there`, found none, and ran nothing. Single quotes, or a backslash, `\!`, keep a `!` from it. `set +H` turns history expansion off for the shell.

## `$'...'`: escapes

The fourth kind, `$'...'`, called ANSI-C quoting, is like single quotes, except that a backslash starts an **escape**, as in the C language: a way to write a character that is awkward to type.

```console runnable
$ echo $'tab:\there'
tab:	here

$ echo $'line one\nline two'
line one
line two

$ echo $'it\'s'
it's

$ echo $'\x41\x42 é'
AB é
```

| Escape | Character |
|---|---|
| `\t` | a tab |
| `\n` | a newline |
| `\'` and `\\` | a single quote, a backslash |
| `\e` | the escape character, which starts a terminal's colour codes |
| `\xHH` | the byte with hexadecimal value `HH`: `\x41` is `A` |
| `\uHHHH` | the Unicode character `HHHH`: `é` is `é` |

`printf %q` goes the other way: it prints each argument in a form the shell would read back as the same word, with `$'...'` when the word has a character such as a tab in it, and backslashes otherwise:

```console runnable
$ printf '%q\n' $'a\tb' "it's" 'two words'
$'a\tb'
it\'s
two\ words
```

## Names that need quotes

A file name can hold any character except `/` and the null byte: spaces, quotes and even a newline. Make four such names, each quoted a different way:

```console runnable
$ touch "my file.txt" 'say "hi".txt' "it's.txt" $'two\nlines.txt'

$ ls
"it's.txt"  'my file.txt'  'say "hi".txt'  'two'$'\n''lines.txt'
```

Writing to a terminal, `ls` quotes each name that needs it, in a form you could paste back into a command: `"it's.txt"` in double quotes because it holds a `'`, `'my file.txt'` and `'say "hi".txt'` in single quotes, and the newline as `$'\n'` between two single-quoted pieces. Writing to a pipe, it prints the names as they are, one a line:

```console runnable
$ ls | cat
it's.txt
my file.txt
say "hi".txt
two
lines.txt
```

Four files, five lines: the name with a newline in it looks like two files, `two` and `lines.txt`. That is why a script that reads file names a line at a time from `ls` goes wrong, and a glob does not: `*` gives each name as one word, newline and all. `ls --quoting-style=c` quotes every name as a C string, and `printf %q` with `*` prints each name the shell's way:

```console runnable
$ ls --quoting-style=c
"it's.txt"  "my file.txt"  "say \"hi\".txt"  "two\nlines.txt"

$ printf '%q\n' *
it\'s.txt
my\ file.txt
say\ \"hi\".txt
$'two\nlines.txt'
```

Tab completion writes the quoting for you. Type `ls my` and press Tab:

```text
$ ls my\ file.txt
```

and `ls two`, then Tab, gives the name in single quotes, with the newline in it, across two lines:

```text
$ ls 'two
lines.txt'
```

Remove two of them, quoted any of the ways that work:

```console runnable
$ rm 'my file.txt'

$ rm $'two\nlines.txt'

$ ls
"it's.txt"  'say "hi".txt'
```

## Quotes do not stop options

A name that starts with `-` is a problem quoting cannot solve. Quotes stop the shell from reading characters, but a command reads its own options, and the quotes are gone by the time it runs. `--` makes `touch` take what follows as names:

```console runnable
$ touch -- -n

$ ls
 -n  "it's.txt"  'say "hi".txt'

$ rm '-n'
rm: invalid option -- 'n'
Try 'rm ./-n' to remove the file '-n'.
Try 'rm --help' for more information.

$ rm -- -n

$ ls
"it's.txt"  'say "hi".txt'
```

`ls` put a space before `-n` so that it lines up with the quoted names, whose quotes stand out to the left. `rm '-n'` gave `rm` the word `-n`, the same as `rm -n`, an option it does not have. `rm -- -n` ends the options first, as the Running commands lesson in [[getting-started]] showed, and `rm ./-n`, `rm`'s own suggestion, is a path that does not start with `-`.

```quiz
id: quoting-which
question: "Which command prints  $HOME is /home/learner ?"
options:
  - text: "echo '$HOME is' $HOME"
    correct: true
  - "echo \"$HOME is $HOME\""
  - "echo '$HOME is $HOME'"
  - "echo \\$HOME is \\$HOME"
explanation: "The single quotes keep the first $HOME and is as text, and the unquoted $HOME after them is expanded. In double quotes both are expanded; in single quotes neither is; and a backslash keeps each $ as text."
```

```quiz
id: quoting-double
question: "What does  echo \"a\\tb $((1 + 1)) *\"  print?"
options:
  - text: "a\\tb 2 *"
    correct: true
  - "a, a tab, b 2 *"
  - "a\\tb $((1 + 1)) *"
  - "a\\tb 2, and the names of the files in the folder"
explanation: "In double quotes $((...)) is expanded, so it becomes 2, but * is not globbed, and a backslash is special only before $, `, \", \\ and a newline, so \\t stays a backslash and a t. $'a\\tb' would give a tab."
```

```quiz
id: quoting-apostrophe
question: "Which command prints  don't ?"
options:
  - text: "echo don\\'t"
    correct: true
  - "echo 'don\\'t'"
  - "echo \"don\\'t\""
  - "echo 'don''t'"
explanation: "Outside quotes, \\' is a plain '. In single quotes the backslash is text, so the second ' ends the quoting and t' opens another: the shell waits with > for it to close. In double quotes, a backslash before ' is kept, so it prints don\\'t. 'don''t' is two quoted pieces with nothing between, dont."
```

```mistakes
- **Putting a variable in single quotes.** `echo 'Hello $USER'` prints `$USER`. Use double quotes, which expand it and keep the spaces.
- **Putting a single quote between single quotes.** The second `'` ends the quoting, and the shell shows `>` and waits for one more. Press Ctrl-C, and write `'it'\''s'`, `"it's"` or `$'it\'s'`.
- **Expecting `\n` to be a newline in double quotes.** It stays a backslash and an `n`. Write `$'\n'`, or let `printf` read the escape: `printf 'a\nb\n'`.
- **Using `!` in double quotes in a terminal.** `"Hi!there"` is a history expansion, and fails with `event not found`. Put it in single quotes.
- **Quoting a name that starts with `-` to stop it being an option.** The command never sees the quotes. Write `rm -- -n` or `rm ./-n`.
- **Reading file names a line at a time from `ls`.** A newline in a name makes it two lines. Use a glob, `for f in *`, which gives each name as one word.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/the-command-line/quoting`.

```task
id: quoting-name
title: A name with everything in it
goal: |
  In `~/lab/the-command-line/quoting/names`, make an empty file whose name is `Tom's "best"`, a newline, and `notes.txt`: two lines, the first with a single quote, two double quotes and a space in it.
setup: |
  mkdir -p /home/learner/lab/the-command-line/quoting/names
  cd /home/learner/lab/the-command-line/quoting/names && rm -rf ./* ./.[!.]*
hints:
  - 'In `$''...''`, `\n` is a newline and `\''` a single quote; double quotes need nothing there.'
  - '`ls --quoting-style=c` shows the name with its newline as `\n`.'
checks:
  - name: names holds the file, newline and quotes in its name
    run: cd /home/learner/lab/the-command-line/quoting/names && ls --quoting-style=c
    expect: |
      "Tom's \"best\"\nnotes.txt"
solution: |
  cd ~/lab/the-command-line/quoting/names
  touch $'Tom\'s "best"\nnotes.txt'
  ls --quoting-style=c
```

```task
id: quoting-cleanup
title: Remove the awkward files
goal: |
  `~/lab/the-command-line/quoting/cleanup` holds `keep.txt` and four files with awkward names: `*`, `-rf`, `my file.txt` and `$HOME.txt`, a dollar sign and all. Remove the four, and keep `keep.txt`.
setup: |
  mkdir -p /home/learner/lab/the-command-line/quoting/cleanup
  cd /home/learner/lab/the-command-line/quoting/cleanup && rm -rf ./* ./.[!.]* && touch -- '*' -rf 'my file.txt' '$HOME.txt' keep.txt
hints:
  - '`rm *` would remove every file, `keep.txt` too: the star must be quoted to mean the file named `*`.'
  - '`-rf` looks like options to `rm`; `--` before the names ends the options.'
  - 'In double quotes `$HOME` is expanded; single quotes keep it as text.'
checks:
  - name: only keep.txt is left
    run: cd /home/learner/lab/the-command-line/quoting/cleanup && ls -A
    expect: keep.txt
solution: |
  cd ~/lab/the-command-line/quoting/cleanup
  rm -- '*' -rf 'my file.txt' '$HOME.txt'
  ls -A
```

```task
id: quoting-line
title: A line with a tab and a price
goal: |
  Write `~/lab/the-command-line/quoting/price.txt` holding one line: `Price:`, a tab, and `$5 (that's "cheap")`, with the dollar sign, the single quote and the double quotes as they are.
setup: |
  mkdir -p /home/learner/lab/the-command-line/quoting
  rm -f /home/learner/lab/the-command-line/quoting/price.txt
hints:
  - '`$''...''` writes the tab as `\t`, keeps `$` as text, and takes `\''` for the single quote.'
  - '`cat -A price.txt` shows a tab as `^I` and the end of each line as `$`.'
checks:
  - name: price.txt holds the line, with a tab after the colon
    run: cat -A /home/learner/lab/the-command-line/quoting/price.txt
    expect: |
      Price:^I$5 (that's "cheap")$
solution: |
  cd ~/lab/the-command-line/quoting
  echo $'Price:\t$5 (that\'s "cheap")' > price.txt
  cat -A price.txt
```
