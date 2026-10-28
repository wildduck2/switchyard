---
id: vim-search-and-replace
title: "Search and replace in vim"
summary: "Find text in Vim with / and ?, step through the matches with n and N, and jump to the word under the cursor with * and #. Replace with :s, on one line or a range of lines, with the flags that make it global, ask first or ignore case; run a command on every line that matches with :g, or does not with :v. Then go beyond one file and one copy: keep text in named registers and see them with :reg, hold several files open as buffers, show them side by side in windows, and compare and merge two files with vimdiff."
minutes: 55
objectives:
  - Search forwards and backwards with `/`, `?`, `n`, `N`, `*` and `#`, with case and without
  - Replace text with `:s` over a line, a range or the whole file, with the `g`, `c`, `i` and `e` flags, and act on matching lines with `:g` and `:v`
  - Yank into and put from named registers, and read the numbered, unnamed and special registers with `:reg`
  - Work with several files as buffers and windows, and compare and merge two files with `vimdiff`
sources:
  - title: "Vim help: pattern.txt, search commands"
    url: https://vimhelp.org/pattern.txt.html#search-commands
  - title: "Vim help: change.txt, :substitute"
    url: https://vimhelp.org/change.txt.html#%3Asubstitute
  - title: "Vim help: change.txt, registers"
    url: https://vimhelp.org/change.txt.html#registers
  - title: "Vim help: repeat.txt, :global"
    url: https://vimhelp.org/repeat.txt.html#%3Aglobal
  - title: "Vim help: windows.txt, the buffer list"
    url: https://vimhelp.org/windows.txt.html#buffer-list
  - title: "Vim help: windows.txt, opening a window"
    url: https://vimhelp.org/windows.txt.html#opening-window
  - title: "Vim help: diff.txt, vimdiff"
    url: https://vimhelp.org/diff.txt.html#vimdiff
  - title: "LPIC-1 objective 103.8"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Vim's user manual, chapter 10: making big changes"
    url: https://vimhelp.org/usr_10.txt.html
    kind: docs
    note: "Substitution, command ranges, :global, visual blocks and filters, in the manual's own words, with more examples than this lesson has room for."
  - title: "Vim's user manual, chapter 8: splitting windows"
    url: https://vimhelp.org/usr_08.txt.html
    kind: docs
    note: "Windows in depth: sizes, moving between them, vimdiff, and tab pages."
---

## Searching

A list of servers to search in:

```console runnable
$ mkdir -p ~/lab/editors-and-terminals/vim-search-and-replace

$ cd ~/lab/editors-and-terminals/vim-search-and-replace

$ printf 'web1 192.168.1.11 nginx\nweb2 192.168.1.12 nginx\ndb1 192.168.1.21 postgres\ncache1 192.168.1.31 redis\nweb3 192.168.1.13 Nginx\n# retired\nweb0 192.168.1.10 apache\n' > servers.txt

$ vim servers.txt
```

Type **`/nginx`** and press Enter. **`/`** searches forwards from the cursor, and the cursor goes to the start of the first match. As in the editing lesson, the `^` shows where the cursor is:

```text
web1 192.168.1.11 nginx
                  ^  /nginx Enter
web2 192.168.1.12 nginx
db1 192.168.1.21 postgres
cache1 192.168.1.31 redis
web3 192.168.1.13 Nginx
# retired
web0 192.168.1.10 apache
```

On Ubuntu `incsearch` is on, so the cursor already moves to the match while you type, before Enter. Now press **`n`**, the next match, twice, and then **`N`**, the next match the other way. The last line of each screen shows what Vim said, and the line and column the cursor is on:

```text
web2 192.168.1.12 nginx
                  ^  n
/nginx                                                        2,19          All
web1 192.168.1.11 nginx
                  ^  n
search hit BOTTOM, continuing at TOP                          1,19          All
web2 192.168.1.12 nginx
                  ^  N
search hit TOP, continuing at BOTTOM                          2,19          All
```

The second `n` found nothing below line 2, so the search wrapped round to the top, and said so; `N` wrapped round the other way. `wrapscan` is on unless you turn it off. The second `n` also passed `Nginx` on line 5: a search **matches case**, because `ignorecase` is off. **`?`** searches backwards: type **`?web`** and Enter:

```text
web2 192.168.1.12 nginx
^  ?web Enter
?web                                                          2,1           All
```

The cursor was on line 2, after the `web` at its start, so the backward search found that one. After a `?` search, `n` goes on backwards and `N` forwards.

### The word under the cursor

**`*`** searches forwards for the word under the cursor, and **`#`** backwards. Press **`gg`**, then **`$`**, which puts the cursor on `nginx`, then **`*`**, and then **`#`**:

```text
web2 192.168.1.12 nginx
                  ^  gg$*
/\<nginx\>                                                    2,19          All
web1 192.168.1.11 nginx
                  ^  #
?\<nginx\>                                                    1,19          All
```

The last line shows the pattern Vim built: `\<nginx\>`. **`\<`** and **`\>`** match the start and the end of a word, so `*` on `nginx` would not stop at `nginxlog`. The pattern is kept, so `n` and `N` go on from there.

### Patterns and case

What you type after `/` is a **pattern**, the regular expressions of the patterns module with Vim's own spelling: `.` is any character, `*` repeats, `^` and `$` are the start and end of the line, `[0-9]` is a class, and `\.` a real dot. **`\c`** anywhere in a pattern makes that search ignore case. Type **`/nginx\c`** and Enter, then **`n`**:

```text
web2 192.168.1.12 nginx
                  ^  /nginx\c Enter
/nginx\c                                                      2,19          All
web3 192.168.1.13 Nginx
                  ^  n
/nginx\c                                                      5,19          All
```

This time line 5 matched. A pattern that matches nothing is an error:

```text
web3 192.168.1.13 Nginx
                  ^  /xyz Enter
E486: Pattern not found: xyz                                  5,19          All
```

**E486** names the pattern it could not find, and the cursor stays where it was. Two options change how matches show: **`:set hlsearch`** highlights every match, until **`:nohlsearch`** (`:noh`) turns the highlight off; **`:set ignorecase smartcase`** ignores case unless the pattern has a capital. The configuring lesson puts them in `~/.vimrc`.

## Replacing

**`:s/old/new/`**, substitute, replaces the first `old` on the cursor's line with `new`. Press **`gg`**, to line 1, then type **`:s/nginx/caddy/`** and Enter:

```text
web1 192.168.1.11 caddy
^  :s/nginx/caddy/
web2 192.168.1.12 nginx
db1 192.168.1.21 postgres
cache1 192.168.1.31 redis
web3 192.168.1.13 Nginx
# retired
web0 192.168.1.10 apache
```

Press **`u`**. A **range** before the `s` says which lines: **`%`** is every line, **`2,4`** lines 2 to 4, **`.`** the cursor's line, **`$`** the last, and **`.,$`** from here to the end. A **flag** after the last `/` changes how: **`g`** replaces every match on each line, not just the first. Type **`:%s/nginx/caddy/g`** and Enter:

```text
web1 192.168.1.11 caddy
web2 192.168.1.12 caddy
^  :%s/nginx/caddy/g
db1 192.168.1.21 postgres
cache1 192.168.1.31 redis
web3 192.168.1.13 Nginx
# retired
web0 192.168.1.10 apache
:%s/nginx/caddy/g                                             2,1           All
```

`Nginx` on line 5 is left: patterns match case. Press **`u`**, and add the flag **`i`**, ignore case:

```text
web1 192.168.1.11 caddy
web2 192.168.1.12 caddy
db1 192.168.1.21 postgres
cache1 192.168.1.31 redis
web3 192.168.1.13 caddy
^  :%s/nginx/caddy/gi
# retired
web0 192.168.1.10 apache
3 substitutions on 3 lines                                    5,1           All
```

This time Vim reported what it did, because more lines changed than `report`, which is 2: **`3 substitutions on 3 lines`**. Press **`u`**.

The flag **`c`** confirms each one. Type **`:%s/nginx/caddy/gc`** and Enter:

```text
web1 192.168.1.11 nginx
web2 192.168.1.12 nginx
db1 192.168.1.21 postgres
cache1 192.168.1.31 redis
web3 192.168.1.13 Nginx
# retired
web0 192.168.1.10 apache
~
~
~
~
replace with caddy (y/n/a/q/l/^E/^Y)?                         1,19          All
```

The cursor is on the first match, and Vim asks. **`y`** replaces this one, **`n`** skips it, **`a`** replaces this and all the rest, **`q`** stops, **`l`** replaces this one and stops, and Ctrl+E and Ctrl+Y scroll. Press **`y`**, then **`n`**:

```text
web1 192.168.1.11 caddy
web2 192.168.1.12 nginx
                  ^  y n
db1 192.168.1.21 postgres
cache1 192.168.1.31 redis
web3 192.168.1.13 Nginx
# retired
web0 192.168.1.10 apache
```

Line 1 changed and line 2 did not. Two matches, two answers, and Vim stopped asking. Press **`u`**.

A substitute that matches nothing is an error, like a search: `E486: Pattern not found`. The flag **`e`** keeps it quiet, which matters in a macro, where an error stops the rest, and in `vim -es`, where an error makes the exit status 1. A pattern can hold `\.` for a dot. Replace the `192.168.1.` network on lines 2 to 4:

```text
web1 192.168.1.11 nginx
web2 10.0.0.12 nginx
db1 10.0.0.21 postgres
cache1 10.0.0.31 redis
^  :2,4s/192\.168\.1\./10.0.0./
web3 192.168.1.13 Nginx
# retired
web0 192.168.1.10 apache
3 substitutions on 3 lines                                    4,1           All
```

Without the backslashes, each `.` would match any character, and the pattern would still match here, by luck. In the new text, **`&`** puts back the whole match, **`\1`** the first `\(`…`\)` group, and **`\r`** a line break. Type **`:1s/ /\r/g`**, every space on line 1 becomes a new line:

```text
web1
192.168.1.11
nginx
^  :1s/ /\r/g
web2 10.0.0.12 nginx
db1 10.0.0.21 postgres
cache1 10.0.0.31 redis
web3 192.168.1.13 Nginx
# retired
web0 192.168.1.10 apache
```

Press **`u`**. Any punctuation can stand in for the `/`, which helps when the text has slashes: `:s#/usr/local#/opt#`.

### Every line that matches: :g and :v

**`:g/pattern/command`** runs an Ex command on every line that matches, and **`:v/pattern/command`**, also `:g!`, on every line that does not. The command can be `d`, `s`, `normal` and more; with none, it is **`p`**, print. Type **`:g/nginx/p`**:

```text
cache1 10.0.0.31 redis
web3 192.168.1.13 Nginx
# retired
web0 192.168.1.10 apache
~
~
~
~
:g/nginx/p
web1 192.168.1.11 nginx
web2 10.0.0.12 nginx
Press ENTER or type command to continue
```

Vim printed the two matching lines below the text and waits for Enter. This is where `grep` got its name: `g/re/p`, global, regular expression, print, in `ed`, the editor `vi` grew from. Press Enter. Delete the comment line with **`:g/^#/d`**:

```text
web1 192.168.1.11 nginx
web2 10.0.0.12 nginx
db1 10.0.0.21 postgres
cache1 10.0.0.31 redis
web3 192.168.1.13 Nginx
web0 192.168.1.10 apache
^  :g/^#/d
```

Now **`:v/nginx/d`**, delete every line without `nginx`:

```text
web1 192.168.1.11 nginx
web2 10.0.0.12 nginx
^  :v/nginx/d
4 fewer lines                                                 2,1           All
```

Four lines went, and Vim said so. Press **`u`** to get them back, and save with **`:wq`**. The two changes left are in the file: the `10.0.0.` addresses and the missing comment:

```console runnable
$ cat servers.txt
web1 192.168.1.11 nginx
web2 10.0.0.12 nginx
db1 10.0.0.21 postgres
cache1 10.0.0.31 redis
web3 192.168.1.13 Nginx
web0 192.168.1.10 apache
```

## Registers

Every yank and delete goes into a **register**, and `p` puts from one. Name one with **`"`** and a letter before the command: **`"ayy`** yanks the line into register `a`, and **`"ap`** puts it. A capital letter, **`"Ayy`**, adds to `a` instead of replacing it. Open the file again:

```console runnable
$ vim servers.txt
```

Vim opens a file it has seen before where you left it, so press **`gg`** first. Then **`"ayy`**, **`j`** and **`"Ayy`**, and type **`:reg a`** and Enter:

```text
cache1 10.0.0.31 redis
web3 192.168.1.13 Nginx
web0 192.168.1.10 apache
~
~
~
~
~
:reg a
Type Name Content
  l  "a   web1 192.168.1.11 nginx^Jweb2 10.0.0.12 nginx^J
Press ENTER or type command to continue
```

`:reg`, `:registers`, lists registers: their **type**, `l` for whole lines (`c` is characters, `b` a block), their **name**, and their content, with `^J` for each line break. `a` holds both lines. Press Enter, then **`G`** and **`"ap`**:

```text
web1 192.168.1.11 nginx
web2 10.0.0.12 nginx
db1 10.0.0.21 postgres
cache1 10.0.0.31 redis
web3 192.168.1.13 Nginx
web0 192.168.1.10 apache
web1 192.168.1.11 nginx
^  G"ap
web2 10.0.0.12 nginx
```

Press **`u`**. Vim fills other registers by itself. Press **`gg`** and **`yy`**, to yank line 1, then **`j`** and **`dd`**, to delete line 2, and type **`:reg 0 1 "`**:

```text
~
~
~
~
~
~
:reg 0 1 "
Type Name Content
  l  ""   web2 10.0.0.12 nginx^J
  l  "0   web1 192.168.1.11 nginx^J
  l  "1   web2 10.0.0.12 nginx^J
Press ENTER or type command to continue
```

**`"0`** holds the last yank, and **`"1`** the last delete of whole lines; each new delete moves the older ones to `"2` and on to `"9`. **`""`**, the unnamed register, is whatever came last, and it is what a plain `p` puts. So after a `dd`, `p` puts the deleted line, and **`"0p`** still puts what you yanked. Press Enter and **`"0p`**:

```text
web1 192.168.1.11 nginx
db1 10.0.0.21 postgres
web1 192.168.1.11 nginx
^  "0p
cache1 10.0.0.31 redis
web3 192.168.1.13 Nginx
web0 192.168.1.10 apache
```

Press **`u`**. Register **`_`**, the black hole, takes a delete and keeps nothing, so `""` and the numbered registers stay as they were: **`"_dd`**, then **`p`**:

```text
web1 192.168.1.11 nginx
cache1 10.0.0.31 redis
web2 10.0.0.12 nginx
^  "_dd p
web3 192.168.1.13 Nginx
web0 192.168.1.10 apache
```

`p` put `web2`, the line deleted before, not `db1`, which went into the black hole. Vim keeps more registers for you: **`".`** is the last text you inserted, **`":`** the last command line, **`"/`** the last search, and **`"%`** the file's name. In insert mode, **Ctrl+R** and a register's name types its content. Press **`o`**, type `file: `, then Ctrl+R and **`%`**, then Esc:

```text
file: servers.txt
                ^  o file: Ctrl+R %
```

**`"+`** and **`"*`** are the system clipboard, in a Vim built with it. Ubuntu's `vim` is not. Try **`"+yy`**:

```text
file: servers.txt
                ^  "+yy
W24: Clipboard register not available. See :h W24             4,17          All
```

**W24**: Vim warns and yanks into the unnamed register instead. The `vim-gtk3` package has a Vim with the clipboard; in a terminal, paste with the terminal's own keys instead. Quit without saving with **`:q!`**. `vim --version` lists what this Vim was built with, a `+` before each feature it has and a `-` before each it lacks:

```console runnable
$ vim --version | grep -ow -- '[-+]clipboard'
-clipboard
```

## Buffers

A **buffer** is a file loaded into Vim. Vim can hold many, and shows one at a time:

```console runnable
$ printf 'first file\n' > a.txt

$ printf 'second file\n' > b.txt

$ vim a.txt b.txt
2 files to edit
```

Vim says `2 files to edit` as it starts. Two files named, two buffers, and the first one shows. Type **`:ls`**, the buffer list:

```text
~
~
~
~
~
~
~
~
:ls
  1 %a   "a.txt"                        line 1
  2      "b.txt"                        line 0
Press ENTER or type command to continue
```

Each buffer has a number, its name and the cursor's line in it, `line 0` for one not shown yet. The flags: **`%`** is the buffer in the current window, **`a`** active, shown in a window, **`#`** the alternate, the one you were in before, **`h`** hidden, loaded but not shown, and **`+`** modified. Press Enter, and go to the next buffer with **`:bn`**:

```text
second file
^  :bn
"b.txt" 1L, 12B                                               1,1           All
```

**`:bn`** and **`:bp`** go to the next and the previous buffer, **`:b 2`** or **`:b b.txt`** to one by number or name, and **`:e file`** opens another file in a new buffer. Change this one: press **`A`**, type ` (edited)` and Esc. Then **`:bp`**:

```text
second file (edited)
                   ^  A (edited) Esc :bp
E37: No write since last change (add ! to override)           1,20          All
```

**E37**: Vim will not leave a changed buffer it would have to hide. Save it with **`:w`**, or say **`:bp!`** to keep the change unsaved in a hidden buffer; `:set hidden` makes that the rule. Type **`:w`** and Enter, then press **Ctrl+^**, the alternate buffer:

```text
first file
^  :w Ctrl+^
"a.txt" 1L, 11B                                               1,1           All
```

Ctrl+^ goes back and forth between the two buffers you used last. **`:e c.txt`** opens a third file, new, and `:ls` shows all three:

```text
~
~
~
~
~
~
~
:ls
  1 #    "a.txt"                        line 1
  2      "b.txt"                        line 1
  3 %a   "c.txt"                        line 1
Press ENTER or type command to continue
```

`c.txt` is `%a`, current; `a.txt` is `#`, the alternate. **`:bd`** removes a buffer from the list. Press Enter.

## Windows

A **window** is a view on a buffer, and the screen can hold many. Type **`:split b.txt`**: the screen splits in two, and the new window, on top, shows `b.txt`:

```text
second file (edited)
~
~
~
~
b.txt                                                         1,20           All

~
~
~
c.txt                                                         0,0-1          All
"b.txt" 1L, 21B
```

Each window has a **status line** with its file and ruler. **`:split`** with no file shows the same buffer twice, and **`:vsplit`** splits side by side. **Ctrl+W** starts every window command: **Ctrl+W `w`** goes to the next window, **Ctrl+W `h`**, `j`, `k` or `l` to the one left, below, above or right, **Ctrl+W `s`** and **Ctrl+W `v`** split, **Ctrl+W `q`** closes a window, and **Ctrl+W `o`**, `:only`, closes all but this one. Type **`:vsplit a.txt`**:

```text
first file                              |second file (edited)
~                                       |~
~                                       |~
~                                       |~
~                                       |~
a.txt                 1,1            All b.txt                1,20           All

~
~
~
c.txt                                                         0,0-1          All
"a.txt" 1L, 11B
```

Three windows: `a.txt` and `b.txt` side by side, `c.txt` below. Press **Ctrl+W `j`**, to the window below:

```text

^  Ctrl+W j
```

The cursor is in `c.txt`'s window, on its empty first line. **Ctrl+W `q`** closes it:

```text
first file                              |second file (edited)
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
a.txt                 1,1            All b.txt                1,20           All
"a.txt" 1L, 11B
```

A window closed, and its buffer stays in `:ls`. **`vim -o a.txt b.txt`** opens files in windows one above the other from the start, and **`vim -O`** side by side. Vim also has **tab pages**, each a screen of windows: `:tabnew file`, `gt` and `gT` to move, `vim -p` to open files in tabs. Quit them all with **`:qa`**, which refuses while a buffer has unsaved changes; **`:wqa`** saves all first, and **`:qa!`** throws all changes away:

```console runnable
$ cat b.txt
second file (edited)
```

## Comparing files: vimdiff

**`vimdiff`**, or **`vim -d`**, opens two to eight files in windows side by side and marks where they differ. Two versions of a config file:

```console runnable
$ printf 'port = 80\nhost = 0.0.0.0\nworkers = 2\nlog = info\n' > old.conf

$ printf 'port = 8080\nhost = 0.0.0.0\nworkers = 4\nlog = info\ntimeout = 30\n' > new.conf

$ vimdiff old.conf new.conf
2 files to edit
```

```text
  port = 80                             |  port = 8080
  host = 0.0.0.0                        |  host = 0.0.0.0
  workers = 2                           |  workers = 4
  log = info                            |  log = info
  --------------------------------------|  timeout = 30
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
old.conf              1,1            All new.conf             1,1            All
"new.conf" 5L, 63B
```

On the screen, colour marks the lines that differ, and inside them the characters that do. Where one file has a line the other has not, the other shows **`-`** filler, as `old.conf` does across from `timeout = 30`. The windows scroll together, and long runs of equal lines fold away, shown as one line to open with `zo`. The cursor starts in the first window, `old.conf`, on line 1, which is also the first change.

**`]c`** goes to the next change and **`[c`** to the previous. **`do`**, diff obtain, takes the other file's version of this change into this one, and **`dp`**, diff put, gives this one's to the other. Take the new port: press **`do`**:

```text
  port = 8080                           |  port = 8080
  host = 0.0.0.0                        |  host = 0.0.0.0
  workers = 2                           |  workers = 4
  log = info                            |  log = info
  --------------------------------------|  timeout = 30
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
old.conf [+]          1,1            All new.conf             1,1            All
"new.conf" 5L, 63B
```

Both files say `port = 8080` now, and `old.conf [+]` is changed. Press **`]c`**, to `workers`, and **`dp`**, to give `new.conf` the `2` from this side. Then **`]c`**, to the filler, and **`do`**, to get `timeout = 30`:

```text
+ +--  5 lines: port = 8080-------------|+ +--  5 lines: port = 8080------------
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
~                                       |~
old.conf [+]          4,1            All new.conf [+]         4,1            All
"new.conf" 5L, 63B
```

No differences are left, so the whole file is equal, and folds into one line: `+--  5 lines: …`.

The last `do` worked by a rule worth knowing. Filler is not text, and the cursor cannot stand on it, so `]c` put it on line 4, the last line. `do` and `dp` act on the change at the cursor or just above it, and only on the last line, with no change left above, on the one below. Had `workers` still differed, `do` on line 4 would have taken `workers = 4` instead. Lines that exist on one side only are easier to move from the side that has them: go to that window with Ctrl+W `w`, put the cursor on the line, and give it with `dp`. `:diffupdate` redraws the marks after edits that confuse them. Save both with **`:wqa`**:

```console runnable
$ cat old.conf new.conf
port = 8080
host = 0.0.0.0
workers = 2
log = info
timeout = 30
port = 8080
host = 0.0.0.0
workers = 2
log = info
timeout = 30
```

## The commands

| Keys | Do |
|---|---|
| `/pattern`, `?pattern` | search forwards, backwards |
| `n`, `N` | the next match, the same way, the other way |
| `*`, `#` | the word under the cursor, forwards, backwards |
| `\c` in a pattern | ignore case in this search |
| `:set hlsearch`, `:noh` | highlight all matches; clear the highlight |
| `:s/old/new/` | replace the first `old` on the line |
| `%`, `N,M`, `.`, `$` before `s` | every line, lines `N` to `M`, this line, the last |
| `g`, `c`, `i`, `e` after the last `/` | every match, confirm, ignore case, no error |
| `&`, `\1`, `\r` in the new text | the match, a group, a line break |
| `:g/pattern/cmd`, `:v/pattern/cmd` | run `cmd` on lines that match, that do not |
| `"ayy`, `"Ayy`, `"ap` | yank into `a`, add to `a`, put from `a` |
| `:reg`, `:reg a 0` | list registers, or some |
| `""`, `"0`, `"1`…`"9`, `"_` | the last one, the last yank, the deletes, the black hole |
| `".`, `":`, `"/`, `"%` | the last insert, command, search; the file name |
| Ctrl+R `x` in insert mode | type register `x`'s content |
| `:ls`, `:bn`, `:bp`, `:b N`, `:bd` | list buffers; next, previous, number `N`; remove |
| `:e file`, Ctrl+^ | open a file; the alternate buffer |
| `:split`, `:vsplit`, Ctrl+W `s`, Ctrl+W `v` | split the window |
| Ctrl+W `w`, Ctrl+W `h` `j` `k` `l` | the next window; the one in that direction |
| Ctrl+W `q`, `:only` | close the window; close all others |
| `:qa`, `:wqa`, `:qa!` | quit all; save all and quit; quit and lose changes |
| `vimdiff a b`, `vim -d a b` | compare files side by side |
| `]c`, `[c`, `do`, `dp` | next change, previous; take the other's, give this one's |

```quiz
id: vs-percent-g
question: "Which command replaces every  http  with  https  in the whole file, several on a line included?"
options:
  - ":s/http/https/g"
  - ":%s/http/https/"
  - text: ":%s/http/https/g"
    correct: true
  - ":g/http/https/"
explanation: "% is every line, and the g flag every match on each line. Without % only the cursor's line changes; without g only the first match on each line."
```

```quiz
id: vs-n-after-question
question: "You searched with  ?error  and pressed  n . Which way did the cursor go?"
options:
  - "Forwards, as n always does"
  - text: "Backwards, the same way as the search"
    correct: true
  - "To the next line"
  - "Back to where the search began"
explanation: "n repeats the search in its own direction, so after ? it goes on backwards. N goes the other way."
```

```quiz
id: vs-yank-register
question: "You yanked a line with yy, then deleted another with dd. Which register still has the yanked line?"
options:
  - "\"\""
  - text: "\"0"
    correct: true
  - "\"1"
  - "\"_"
explanation: "\"0 holds the last yank, and a delete does not touch it. \"\" and \"1 now hold the deleted line, and \"_ never holds anything."
```

```quiz
id: vs-v-delete
question: "What does  :v/ERROR/d  do?"
options:
  - "Deletes every line with ERROR"
  - text: "Deletes every line without ERROR"
    correct: true
  - "Deletes the word ERROR on every line"
  - "Opens a visual selection of the ERROR lines"
explanation: ":v runs the command on every line that does not match, so only the ERROR lines are left. :g/ERROR/d would delete the ERROR lines."
```

```mistakes
- **Replacing only the cursor's line.** `:s` without a range touches one line. `:%s` is the whole file.
- **Getting one match a line.** Without the `g` flag, `:s` replaces only the first match on each line.
- **A dot in the pattern.** `.` matches any character. Write `\.` for a real dot, as in `192\.168\.`.
- **Slashes in the text.** Escape them as `\/`, or pick another delimiter: `:s#/etc#/opt/etc#`.
- **Losing a yank to a delete.** `p` puts the last delete. `"0p` puts the last yank, and `"_d` deletes without touching either.
- **E37 when changing buffer.** Save with `:w` first, or add `!`, which keeps the change in a hidden buffer.
- **Expecting `"+` to reach your desktop.** Ubuntu's `vim` has no clipboard, and over SSH or in a container there is no desktop to reach.
```

## Practice

These tasks run in your sandbox. Do them in Vim, then press **Check my work**. Each one works in `~/lab/editors-and-terminals/vim-search-and-replace`.

```task
id: vs-ranges
title: Replace in one section
goal: |
  `~/lab/editors-and-terminals/vim-search-and-replace/app.ini` has a `[web]`, a `[database]` and a `[cache]` section, and each has `host = localhost`. Make two changes, and save:
  - in the `[database]` section only, change `localhost` to `db.internal`,
  - in the whole file, change every `localhost` that is left to `127.0.0.1`.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-search-and-replace
  cd /home/learner/lab/editors-and-terminals/vim-search-and-replace && printf '[web]\nhost = localhost\nport = 8080\n\n[database]\nhost = localhost\nport = 5432\nuser = app\n\n[cache]\nhost = localhost\nport = 6379\n' > app.ini
hints:
  - '`:set number` shows line numbers, so you can see which lines the `[database]` section has.'
  - 'A range of two line numbers, such as `:5,8s/localhost/db.internal/`, changes only those lines.'
  - '`:%s/localhost/127.0.0.1/` then changes the rest. The dots in the new text need no backslash.'
checks:
  - name: app.ini has both changes
    run: cat /home/learner/lab/editors-and-terminals/vim-search-and-replace/app.ini
    expect: |
      [web]
      host = 127.0.0.1
      port = 8080

      [database]
      host = db.internal
      port = 5432
      user = app

      [cache]
      host = 127.0.0.1
      port = 6379
solution: |
  cd ~/lab/editors-and-terminals/vim-search-and-replace
  vim -es -c '5,8s/localhost/db.internal/' -c '%s/localhost/127.0.0.1/' -c 'wq' app.ini
  cat app.ini
```

```task
id: vs-global
title: Clean up a log
goal: |
  `~/lab/editors-and-terminals/vim-search-and-replace/app.log` is twelve lines of `INFO`, `DEBUG`, `WARN` and `ERROR` messages. With `:g` and `:s`:
  - delete every `DEBUG` line,
  - put `>> ` at the start of every `ERROR` line.
  Leave every other line as it is, and save.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-search-and-replace
  cd /home/learner/lab/editors-and-terminals/vim-search-and-replace && printf '09:00:01 INFO start\n09:00:02 DEBUG config read\n09:00:02 DEBUG 4 workers\n09:00:03 INFO listening on 8080\n09:01:10 WARN slow request\n09:01:11 DEBUG request took 2.1s\n09:02:00 ERROR database timeout\n09:02:01 INFO retrying\n09:02:03 DEBUG retry 1\n09:02:05 ERROR database timeout\n09:02:06 WARN giving up\n09:03:00 INFO stop\n' > app.log
hints:
  - '`:g/DEBUG/d` runs `d` on every line that matches `DEBUG`.'
  - '`:g/ERROR/s/^/>> /` runs a substitute on the `ERROR` lines: `^` matches the start of the line.'
  - '`:wq` saves. `cat app.log` shows the result.'
checks:
  - name: app.log has no DEBUG lines and marked ERROR lines
    run: cat /home/learner/lab/editors-and-terminals/vim-search-and-replace/app.log
    expect: |
      09:00:01 INFO start
      09:00:03 INFO listening on 8080
      09:01:10 WARN slow request
      >> 09:02:00 ERROR database timeout
      09:02:01 INFO retrying
      >> 09:02:05 ERROR database timeout
      09:02:06 WARN giving up
      09:03:00 INFO stop
solution: |
  cd ~/lab/editors-and-terminals/vim-search-and-replace
  vim -es -c 'g/DEBUG/d' -c 'g/ERROR/s/^/>> /' -c 'wq' app.log
  cat app.log
```

```task
id: vs-merge
title: Merge two versions
goal: |
  `~/lab/editors-and-terminals/vim-search-and-replace/current.conf` is a running service's config, and `proposed.conf` a colleague's new version with three changes. Open both with `vimdiff`, and bring two of the changes into `current.conf`: the new `port` and the `timeout` line. Keep `current.conf`'s own `workers`. Save `current.conf`, and leave `proposed.conf` as it is.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-search-and-replace
  cd /home/learner/lab/editors-and-terminals/vim-search-and-replace && printf 'port = 80\nhost = 0.0.0.0\nworkers = 2\nlog = info\n' > current.conf && printf 'port = 8080\nhost = 0.0.0.0\nworkers = 16\nlog = info\ntimeout = 30\n' > proposed.conf
hints:
  - '`vimdiff current.conf proposed.conf` opens them side by side, the cursor in `current.conf`.'
  - 'On line 1, `do` takes `proposed.conf`''s `port` into `current.conf`.'
  - '`timeout` is a line only `proposed.conf` has, and `do` on `current.conf`''s last line would take the `workers` change above it. Go to `proposed.conf` with Ctrl+W `w`, then `G` to its last line, and `dp` gives that line to `current.conf`.'
  - '`:wqa` saves `current.conf` and quits. `proposed.conf` is unchanged, so it is not written.'
checks:
  - name: current.conf has the new port and the timeout, and its own workers
    run: cat /home/learner/lab/editors-and-terminals/vim-search-and-replace/current.conf
    expect: |
      port = 8080
      host = 0.0.0.0
      workers = 2
      log = info
      timeout = 30
  - name: proposed.conf is unchanged
    run: cat /home/learner/lab/editors-and-terminals/vim-search-and-replace/proposed.conf
    expect: |
      port = 8080
      host = 0.0.0.0
      workers = 16
      log = info
      timeout = 30
solution: |
  cd ~/lab/editors-and-terminals/vim-search-and-replace
  vim -es -c '1s/80$/8080/' -c 'call append("$", "timeout = 30")' -c 'wq' current.conf
  cat current.conf
```
