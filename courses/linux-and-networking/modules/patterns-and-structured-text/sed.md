---
id: sed
title: Editing streams with sed
summary: "Change text as it flows past with sed, the stream editor. Substitute with s, once or on every match, with groups and & in the replacement, and with any delimiter. Print only the lines you want with -n and p, choose lines by number, last line, pattern, range and step, and delete, insert, append and change lines. Put several commands together, in a file of their own if they grow, and edit a file in place with -i, safely, with a backup, knowing what -i does to links."
minutes: 45
objectives:
  - Substitute with `s/old/new/` and its flags `g`, a number, `I` and `p`, and use `&`, `\1` and another delimiter in a substitution
  - Choose lines by number, `$`, pattern, range, step and `!`, and print, delete, insert, append and change them with `p`, `d`, `i`, `a` and `c`
  - Run several commands with `-e`, `;`, braces and `-f`, and stop early with `q`
  - Edit a file in place with `-i` and `-i.bak`, and say what `-i` does to the file's inode and to a symbolic link
  - Read `sed`'s error messages and follow a script line by line with `--debug`
sources:
  - title: "GNU sed manual"
    url: https://www.gnu.org/software/sed/manual/sed.html
  - title: "GNU sed manual: The s Command"
    url: https://www.gnu.org/software/sed/manual/html_node/The-_0022s_0022-Command.html
  - title: "GNU sed manual: Addresses overview"
    url: https://www.gnu.org/software/sed/manual/html_node/Addresses-overview.html
  - title: "GNU sed manual: Command-Line Options"
    url: https://www.gnu.org/software/sed/manual/html_node/Command_002dLine-Options.html
  - title: "sed(1)"
    url: https://man7.org/linux/man-pages/man1/sed.1.html
  - title: "LPIC-1 objectives 103.2 and 103.7"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU sed manual: Reporting Bugs"
    url: https://www.gnu.org/software/sed/manual/html_node/Reporting-Bugs.html
    kind: docs
    note: "Despite its name, the sed maintainers' list of behaviour people mistake for bugs: -i and links, N on the last line, regex syntax clashes and more."
---

## How sed works

**`sed`**, the *stream editor*, reads its input a line at a time. It puts each line into a buffer called the **pattern space**, runs its script on it, prints the pattern space, and goes on to the next line. That round is called a **cycle**. The file itself does not change; the edited text goes to standard output:

```console runnable
$ mkdir -p ~/lab/patterns-and-structured-text/sed

$ cd ~/lab/patterns-and-structured-text/sed

$ printf 'server alpha\nserver beta\n# old: server gamma\nport 80\nport 8080\n\nserver delta\n' > servers.txt

$ sed 's/server/host/' servers.txt
host alpha
host beta
# old: host gamma
port 80
port 8080

host delta

$ head -n 2 servers.txt
server alpha
server beta
```

The script `s/server/host/` ran once on every line. Lines without `server` went through unchanged, the comment line too, and the file still says `server`. Put the script in single quotes, for the same reason as a `grep` pattern: it is full of characters the shell would otherwise change.

## Substituting: s

**`s/PATTERN/REPLACEMENT/FLAGS`** replaces a match of the pattern, a basic regular expression, with the replacement. Without flags it replaces only the **first** match on each line. **`g`** replaces every match, a number **N** replaces only the Nth, and **`Ng`** the Nth and every one after it:

```console runnable
$ echo 'a-b-c-d' | sed 's/-/+/'
a+b-c-d

$ echo 'a-b-c-d' | sed 's/-/+/g'
a+b+c+d

$ echo 'a-b-c-d' | sed 's/-/+/2'
a-b+c-d

$ echo 'a-b-c-d' | sed 's/-/+/2g'
a-b+c+d
```

**`I`** (a GNU extension) ignores case:

```console runnable
$ echo 'Server SERVER server' | sed 's/server/host/Ig'
host host host
```

A pattern matches text anywhere in the line, so a substitution can hit more than you meant. Here `port 80` also matched the start of `port 8080`:

```console runnable
$ sed 's/port 80/port 443/' servers.txt
server alpha
server beta
# old: server gamma
port 443
port 44380

server delta

$ sed 's/^port 80$/port 443/' servers.txt
server alpha
server beta
# old: server gamma
port 443
port 8080

server delta
```

Anchors from the regular expressions lesson fix it: `^port 80$` must be the whole line.

### Another delimiter

The character after `s` is the **delimiter**, and it does not have to be `/`. A path full of slashes is much easier to read with another one, such as `|` or `#`, because then the slashes need no backslashes:

```console runnable
$ echo '/usr/local/bin' | sed 's/\/usr\/local/\/opt/'
/opt/bin

$ echo '/usr/local/bin' | sed 's|/usr/local|/opt|'
/opt/bin
```

### The replacement: &, groups and case

In the replacement, **`&`** stands for the whole match, and **`\1`** to **`\9`** for what each group matched. Groups are `\(...\)` in a basic expression and `(...)` with **`-E`**:

```console runnable
$ echo 'port 8080' | sed 's/[0-9][0-9]*/<&>/'
port <8080>

$ echo 'Smith, Ana' | sed 's/\(.*\), \(.*\)/\2 \1/'
Ana Smith

$ echo 'Smith, Ana' | sed -E 's/(.*), (.*)/\2 \1/'
Ana Smith
```

`\2 \1` put the second group, `Ana`, before the first, `Smith`. To put a real `&` in the replacement, write **`\&`**:

```console runnable
$ echo 'price 5' | sed 's/5/& \& more/'
price 5 & more
```

GNU `sed` can change case in the replacement: **`\U`** turns what follows into capitals and **`\L`** into small letters, until **`\E`**; **`\u`** and **`\l`** change only the next character:

```console runnable
$ echo 'hello world' | sed 's/.*/\U&/'
HELLO WORLD

$ echo 'hello world' | sed 's/\w\+/\u&/g'
Hello World

$ echo 'Hello World' | sed -E 's/(\w+) (\w+)/\L\1\E \2/'
hello World
```

## Printing only some lines: -n and p

`sed` prints the pattern space at the end of every cycle. **`-n`** turns that off, and then only the **`p`** command prints. Together they are how `sed` picks lines out, like `grep`, but by line number as well as by pattern:

```console runnable
$ sed -n '3p' servers.txt
# old: server gamma

$ sed -n '/^port/p' servers.txt
port 80
port 8080
```

`p` is also a flag of `s`: **`s/.../.../p`** prints the line only if the substitution happened. With `-n`, that prints just the changed lines:

```console runnable
$ sed -n 's/^port //p' servers.txt
80
8080
```

Without `-n`, `p` prints a line a second time, because the end of the cycle prints it too. A `sed` that shows every line twice has a `p` and no `-n`.

## Choosing lines: addresses

A command can have an **address** in front of it, and then it runs only on the lines the address selects. Without one it runs on every line. The kinds of address are:

| Address | Selects |
|---|---|
| `3` | line 3 |
| `$` | the last line |
| `/PATTERN/` | lines that match the pattern |
| `2,4`, `/beta/,/port/`, `3,$` | a range: from the first address to the second |
| `/beta/,+1` | a matching line and the one after it (GNU) |
| `1~2`, `0~3` | every second line from 1; every third line (GNU) |
| `ADDRESS!` | every line the address does not select |

```console runnable
$ sed -n '2,4p' servers.txt
server beta
# old: server gamma
port 80

$ sed -n '$p' servers.txt
server delta

$ sed -n '/beta/,/port 80/p' servers.txt
server beta
# old: server gamma
port 80

$ sed -n '/beta/,+1p' servers.txt
server beta
# old: server gamma

$ sed -n '1~2p' servers.txt
server alpha
# old: server gamma
port 8080
server delta
```

A range works like a switch. It turns on at a line the first address selects, and from the *next* line on, `sed` looks for the second address and turns it off at the first line that matches, including that line. Two things follow. A range whose end never matches runs to the end of the input, and a range whose end is a line number already past selects only its first line:

```console runnable
$ sed -n '/delta/,/nothing/p' servers.txt
server delta

$ sed -n '5,2p' servers.txt
port 8080
```

A range can also turn on again. With two blocks that each start with `BEGIN` and end with `END`, one range prints both:

```console runnable
$ printf 'BEGIN\nx\nEND\ny\nBEGIN\nz\nEND\n' | sed -n '/BEGIN/,/END/p'
BEGIN
x
END
BEGIN
z
END
```

## Deleting, quitting and numbering

**`d`** deletes the pattern space and starts the next cycle, so the line is not printed. With an address, it removes the lines you name, the way `grep -v` would:

```console runnable
$ sed '/^#/d' servers.txt
server alpha
server beta
port 80
port 8080

server delta

$ sed '/^$/d' servers.txt
server alpha
server beta
# old: server gamma
port 80
port 8080
server delta

$ sed '1d' servers.txt
server beta
# old: server gamma
port 80
port 8080

server delta

$ sed '/server/!d' servers.txt
server alpha
server beta
# old: server gamma
server delta
```

`1d` drops a header line, and `/server/!d` deletes every line that does *not* match, which leaves the same lines `grep server` would print.

**`q`** prints the pattern space and quits, so `sed 3q` is `head -n 3`, and it stops reading a big file early. **`=`** prints the line number on a line of its own; **`$=`** with `-n` is a line count:

```console runnable
$ sed 3q servers.txt
server alpha
server beta
# old: server gamma

$ sed -n '/port/=' servers.txt
4
5

$ sed -n '$=' servers.txt
7
```

## Adding and changing lines

**`i TEXT`** inserts a line before the selected line, **`a TEXT`** appends one after it, and **`c TEXT`** changes the line into the text:

```console runnable
$ sed '1i # servers list' servers.txt | head -n 3
# servers list
server alpha
server beta

$ sed '$a # end' servers.txt | tail -n 2
server delta
# end

$ sed '/^port 80$/c port 443' servers.txt
server alpha
server beta
# old: server gamma
port 443
port 8080

server delta
```

`sed` drops the spaces between the command and the text. To keep leading spaces, write a backslash first, as in `a\  weight 10`:

```console runnable
$ sed '/alpha/a\  weight 10' servers.txt | head -n 3
server alpha
  weight 10
server beta
```

These one-line forms are GNU `sed`'s. POSIX `sed` wants a backslash and a newline after `i`, `a` and `c`, with the text on the next line, which also works here.

**`y/abc/xyz/`** is `sed`'s `tr`: it changes each character of the first list into the character at the same place in the second:

```console runnable
$ echo 'hello' | sed 'y/abcdefghijklmnopqrstuvwxyz/ABCDEFGHIJKLMNOPQRSTUVWXYZ/'
HELLO
```

## Several commands

A script can have several commands, which run in order on each line. Give each one its own **`-e`**, or separate them with **`;`**:

```console runnable
$ sed -e '/^#/d' -e '/^$/d' servers.txt
server alpha
server beta
port 80
port 8080
server delta

$ sed '/^#/d; /^$/d; s/server/host/' servers.txt
host alpha
host beta
port 80
port 8080
host delta
```

**Braces** group commands under one address. `/port/{p;q}` prints the first `port` line and quits, without reading the rest:

```console runnable
$ sed -n '/port/{p;q}' servers.txt
port 80
```

A longer script goes into a file, one command a line, and **`-f FILE`** runs it. A file needs no quotes, so it is easier to read than a long command line:

```console runnable
$ printf '/^#/d\n/^$/d\ns/server/host/\n' > clean.sed

$ cat clean.sed
/^#/d
/^$/d
s/server/host/

$ sed -f clean.sed servers.txt
host alpha
host beta
port 80
port 8080
host delta
```

The commands run on the pattern space as it is after the ones before them, so the order matters. Here the second `s` changed the `one` the first had just written:

```console runnable
$ sed 's/server/& one/; s/one/two/' servers.txt | head -n 2
server two alpha
server two beta
```

## Editing a file in place: -i

`sed file > file` empties the file before `sed` reads it, as [[text-processing]] showed for every command. GNU `sed` has **`-i`** (in place) instead: it writes the output to a new file and then renames it over the old one. **`-i.bak`** first keeps the original under the name with `.bak` added:

```console runnable
$ printf 'host=old.example.org\nport=80\n' > app.ini

$ sed -i.bak 's/old/new/' app.ini

$ cat app.ini
host=new.example.org
port=80

$ cat app.ini.bak
host=old.example.org
port=80
```

Because `-i` writes a new file, the file has a new inode afterwards, the number [[files-and-directories]] showed with `ls -i`:

```console runnable
$ ls -i app.ini | cut -d ' ' -f 1 > before.txt

$ sed -i 's/80/8080/' app.ini

$ ls -i app.ini | cut -d ' ' -f 1 > after.txt

$ cmp -s before.txt after.txt && echo 'same inode' || echo 'new inode'
new inode
```

Most of the time that does not matter, but two cases do. A hard link to the old file still shows the old text, and a **symbolic link** is replaced by an ordinary file, while the file it pointed at stays as it was:

```console runnable
$ ln -s app.ini link.ini

$ sed -i 's/new/newer/' link.ini

$ ls -l link.ini | cut -c 1
-

$ cat app.ini
host=new.example.org
port=8080
```

`link.ini` is now a plain file, its type letter `-`, with the edited text in it, and `app.ini` did not change. **`--follow-symlinks`** edits the file the link points at instead:

```console runnable
$ rm link.ini

$ ln -s app.ini link.ini

$ sed -i --follow-symlinks 's/new/newer/' link.ini

$ ls -l link.ini | cut -c 1
l

$ cat app.ini
host=newer.example.org
port=8080
```

`-i` writes whatever `sed` would have printed, so **`-n` with `-i`** keeps only the lines the script prints, and the rest of the file is gone:

```console runnable
$ printf 'a\nb\nc\n' > three.txt

$ cp three.txt copy.txt

$ sed -n -i '/b/p' copy.txt

$ cat copy.txt
b
```

The safe habit is to run the script without `-i` first, read the output, and then run it again with `-i.bak`. The `.bak` file costs nothing and undoes a mistake with one `mv`. On macOS and the BSDs, `sed -i` needs the suffix as its own word, and `-i ''` for none, so `sed -i.bak` is the form that works on both.

## When a script goes wrong

`sed` reports a broken script with the expression's number, the character it stopped at, and the problem, and exits with status 1:

```console runnable
$ sed 's/x' three.txt
sed: -e expression #1, char 3: unterminated `s' command

$ sed 's/a/b/z' three.txt
sed: -e expression #1, char 7: unknown option to `s'
```

The second message is the one to know, because it also appears when a slash you did not write ends up in the script. In double quotes the shell puts a variable's value into the script, and a value with a `/` in it adds a delimiter:

```console runnable
$ name='ana'; echo 'user=USER' | sed "s/USER/$name/"
user=ana

$ name='a/b'; echo 'user=USER' | sed "s/USER/$name/"
sed: -e expression #1, char 10: unknown option to `s'
```

The script became `s/USER/a/b/`, three parts and a flag `b`. Choose a delimiter that cannot be in the value, such as `s|USER|$name|` for a path.

**`--debug`** (GNU `sed` 4.6 and later) prints the script and then, for every line, the pattern space before and after each command:

```console runnable
$ sed --debug 's/b/B/' three.txt | head -n 12
SED PROGRAM:
  s/b/B/
INPUT:   'three.txt' line 1
PATTERN: a
COMMAND: s/b/B/
PATTERN: a
END-OF-CYCLE:
a
INPUT:   'three.txt' line 2
PATTERN: b
COMMAND: s/b/B/
MATCHED REGEX REGISTERS
```

**`l`** prints the pattern space with invisible characters written out, `\t` for a tab, `\r` for a carriage return, and a `$` at the end, which shows why a pattern with `$` fails on a Windows line:

```console runnable
$ printf 'one\ttwo\r\n' | sed -n l
one\ttwo\r$
```

## The commands

| Command | Does |
|---|---|
| `sed 's/old/new/' file` | the first match on each line; the file does not change |
| `s/.../.../g`, `N`, `Ng`, `I`, `p` | every match; the Nth; the Nth and after; ignore case; print if changed |
| `s\|...\|...\|`, `&`, `\1`, `\&` | another delimiter; the whole match; group 1; a literal `&` |
| `\U`, `\L`, `\u`, `\l`, `\E` | capitals or small letters from here, or for one character; stop (GNU) |
| `sed -n '3p'`, `'/re/p'`, `'$p'` | print only line 3; the matching lines; the last line |
| `2,4`, `/a/,/b/`, `/a/,+1`, `1~2`, `addr!` | a range; a range by pattern; a line and the next; every second; the others |
| `d`, `q`, `=`, `$=` | delete; quit after this line; print the line number; count lines |
| `i TEXT`, `a TEXT`, `c TEXT`, `y/abc/xyz/` | insert before; append after; change into; change characters |
| `-e CMD`, `;`, `{ }`, `-f FILE` | several commands; on one line; under one address; from a file |
| `-E`, `-n` | extended patterns; print only on `p` |
| `-i`, `-i.bak`, `--follow-symlinks` | edit in place; keep a backup; edit through a link |
| `--debug`, `l` | trace the script; show invisible characters |

```quiz
id: se-first-only
question: "What does  echo 'a.b.c' | sed 's/\\./-/'  print?"
options:
  - "a-b-c"
  - text: "a-b.c"
    correct: true
  - "a.b-c"
  - "-.b.c"
explanation: "Without g, s replaces only the first match on each line. \\. is a literal dot; s/\\./-/g would print a-b-c."
```

```quiz
id: se-double-print
question: "sed '/ERROR/p' app.log  prints every line of the log, and the ERROR lines twice. Why?"
options:
  - "/ERROR/ matched each line twice"
  - text: "sed prints every line at the end of each cycle, and p printed the ERROR lines once more; -n turns the automatic printing off"
    correct: true
  - "p always prints two copies"
  - "The log has each ERROR line twice"
explanation: "With -n, only p prints, so sed -n '/ERROR/p' prints each ERROR line once, like grep ERROR."
```

```quiz
id: se-inplace-link
question: "config.yml is a symbolic link to /srv/app/config.yml. What does  sed -i 's/debug/info/' config.yml  do?"
options:
  - text: "It replaces the link with an ordinary file holding the edited text, and /srv/app/config.yml stays as it was"
    correct: true
  - "It edits /srv/app/config.yml through the link"
  - "It refuses to edit a link"
  - "It edits both the link and the file"
explanation: "-i writes a new file and renames it over the name it was given, which is the link. --follow-symlinks edits the file the link points at."
```

```quiz
id: se-range-end
question: "What does  sed -n '/start/,/end/p' notes.txt  print when notes.txt has a start line and no end line after it?"
options:
  - "Only the start line"
  - "Nothing, because the range never closes"
  - "An error"
  - text: "Everything from the start line to the end of the file"
    correct: true
explanation: "A range stays on until a line matches its second address. If none does, it runs to the last line."
```

```mistakes
- **Forgetting `g`.** `s` changes only the first match on each line.
- **`p` without `-n`.** Every selected line comes out twice.
- **A pattern that is a prefix of another value.** `s/port 80/.../` also hits `port 8080`. Anchor it, or match the end with `$`.
- **`sed ... file > file`.** The shell empties the file first. Use `sed -i`.
- **`-n` with `-i`.** The file keeps only the lines the script prints.
- **`-i` on a symbolic link.** The link becomes a plain file. Add `--follow-symlinks`, or edit the target.
- **A variable with a `/` in a `s/.../.../` script.** It adds a delimiter: `unknown option to 's'`. Use another delimiter, such as `|`.
- **`+`, `?` or `(` in a pattern without `-E`.** They are ordinary in a basic expression.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/patterns-and-structured-text/sed`.

```task
id: se-move-host
title: Move a host, keep a backup
goal: |
  `~/lab/patterns-and-structured-text/sed/app.ini` names the host `old.example.org` in several places. Change every `old.example.org` in `app.ini` itself into `new.example.org`, and keep the file as it was before your change as `app.ini.bak` in the same folder.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/sed
  cd /home/learner/lab/patterns-and-structured-text/sed && rm -f app.ini.bak && printf '[server]\nhost=old.example.org\nport=8080\nmirror=http://old.example.org/files?from=old.example.org\n' > app.ini
hints:
  - '`sed -i.bak` edits the file and keeps the original with `.bak` added to its name.'
  - 'One line has the host twice, so the substitution needs `g`.'
  - '`\.` matches only a dot.'
checks:
  - name: app.ini names new.example.org everywhere
    run: cat /home/learner/lab/patterns-and-structured-text/sed/app.ini
    expect: |
      [server]
      host=new.example.org
      port=8080
      mirror=http://new.example.org/files?from=new.example.org
  - name: app.ini.bak holds the file as it was
    run: cat /home/learner/lab/patterns-and-structured-text/sed/app.ini.bak
    expect: |
      [server]
      host=old.example.org
      port=8080
      mirror=http://old.example.org/files?from=old.example.org
solution: |
  cd ~/lab/patterns-and-structured-text/sed
  sed -i.bak 's/old\.example\.org/new.example.org/g' app.ini
  cat app.ini
```

```task
id: se-certs
title: Cut the certificates out
goal: |
  `~/lab/patterns-and-structured-text/sed/bundle.txt` is a support ticket with two certificates pasted into it, among other lines. Each certificate starts with a line that is exactly `-----BEGIN CERTIFICATE-----` and ends with a line that is exactly `-----END CERTIFICATE-----`. Write `certs.pem` in that folder with only the certificates: every line from each BEGIN line to its END line, both included, in the file's order.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/sed
  cd /home/learner/lab/patterns-and-structured-text/sed && rm -f certs.pem && printf 'Ticket 4411: TLS fails on the web server\n# copy everything from BEGIN to END into the server\n-----BEGIN CERTIFICATE-----\nMIIBszCCAVmgAwIBAgIUQwX\nbm9kZTEuZXhhbXBsZS5vcmcw\n-----END CERTIFICATE-----\nThe chain certificate:\n-----BEGIN CERTIFICATE-----\nMIIBrjCCAVSgAwIBAgIUJ8Y\nZXhhbXBsZSBDQTAeFw0yNjEw\nMDI4MDAwMDAwWhcNMjcxMDI4\n-----END CERTIFICATE-----\nThanks, Ana\n' > bundle.txt
hints:
  - 'An address range `/first/,/second/` selects a block of lines, and turns on again for the next block.'
  - '`-n` with `p` prints only the selected lines.'
  - 'The comment line has `BEGIN` in it too. Anchor both patterns so they match the whole marker lines.'
checks:
  - name: certs.pem has the two certificates and nothing else
    run: cat /home/learner/lab/patterns-and-structured-text/sed/certs.pem
    expect: |
      -----BEGIN CERTIFICATE-----
      MIIBszCCAVmgAwIBAgIUQwX
      bm9kZTEuZXhhbXBsZS5vcmcw
      -----END CERTIFICATE-----
      -----BEGIN CERTIFICATE-----
      MIIBrjCCAVSgAwIBAgIUJ8Y
      ZXhhbXBsZSBDQTAeFw0yNjEw
      MDI4MDAwMDAwWhcNMjcxMDI4
      -----END CERTIFICATE-----
solution: |
  cd ~/lab/patterns-and-structured-text/sed
  sed -n '/^-----BEGIN CERTIFICATE-----$/,/^-----END CERTIFICATE-----$/p' bundle.txt > certs.pem
  cat certs.pem
```

```task
id: se-swap-names
title: First names first
goal: |
  `~/lab/patterns-and-structured-text/sed/names.txt` lists people as the family name, a comma and a space, and the given names, such as `Smith, Ana`. Some family names and given names have several words. Write `names-fixed.txt` in that folder with each person as the given names, a space and the family name, such as `Ana Smith`, in the same order.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/sed
  cd /home/learner/lab/patterns-and-structured-text/sed && rm -f names-fixed.txt && printf 'Smith, Ana\nGarc\303\255a Lopez, Mar\303\255a Jos\303\251\nNakamura, Ken\nvan der Berg, Jan Willem\n' > names.txt
hints:
  - 'Two groups catch the parts: everything before the comma, and everything after the comma and the space.'
  - '`[^,]*` is everything up to the first comma.'
  - 'In the replacement, `\2 \1` puts the second group first. With `-E`, groups are plain parentheses.'
checks:
  - name: names-fixed.txt has the given names first
    run: cat /home/learner/lab/patterns-and-structured-text/sed/names-fixed.txt
    expect: |
      Ana Smith
      María José García Lopez
      Ken Nakamura
      Jan Willem van der Berg
solution: |
  cd ~/lab/patterns-and-structured-text/sed
  sed -E 's/^([^,]*), (.*)$/\2 \1/' names.txt > names-fixed.txt
  cat names-fixed.txt
```
