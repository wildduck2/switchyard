---
id: vim-editing
title: "Editing in vim"
summary: "Edit in Vim the way it was made for: by motions and operators. Move by characters with h, j, k and l, by words with w, b and e, along the line with 0, ^, $, f and t, and through the file with gg, G and %. Delete, change and copy with d, c and y, combined with any motion and a count, and put the text back with p. Work on text objects such as a word, the inside of quotes or brackets, or a tag; select with visual mode, by characters, lines or a block; undo and redo; and repeat a change with . and a whole sequence with a macro."
minutes: 50
objectives:
  - Move by characters, words, lines and the whole file with `h`, `j`, `k`, `l`, `w`, `b`, `e`, `0`, `^`, `$`, `f`, `t`, `gg`, `G` and `%`
  - Delete, change, copy and paste with `x`, `d`, `c`, `y` and `p`, combined with counts and motions, and undo and redo with `u` and Ctrl+R
  - Act on text objects such as `iw`, `i"`, `i(` and `it`, and on a selection made in visual mode
  - Repeat the last change with `.`, and record and play back a macro
sources:
  - title: "Vim help: motion.txt"
    url: https://vimhelp.org/motion.txt.html
  - title: "Vim help: change.txt"
    url: https://vimhelp.org/change.txt.html
  - title: "Vim help: text objects"
    url: https://vimhelp.org/motion.txt.html#text-objects
  - title: "Vim help: visual.txt"
    url: https://vimhelp.org/visual.txt.html
  - title: "Vim help: repeat.txt, complex repeats"
    url: https://vimhelp.org/repeat.txt.html#complex-repeat
  - title: "LPIC-1 objective 103.8"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Vim's user manual, chapter 4: making small changes"
    url: https://vimhelp.org/usr_04.txt.html
    kind: docs
    note: "Operators and motions, text objects, visual mode and replace mode, with an example for each: the same ground as this lesson, in Vim's own words."
---

## Keys that move

Every edit in Vim is a key that moves, or a key that acts on what a movement covers. So movements come first. Make a file to move around in:

```console runnable
$ mkdir -p ~/lab/editors-and-terminals/vim-editing

$ cd ~/lab/editors-and-terminals/vim-editing

$ printf 'The quick brown fox jumps over the lazy dog.\nserver.example.com:8080 is up (since 09:00)\n  indented line\nlast line\n' > motions.txt

$ vim motions.txt
```

Each pair of lines below is the line the cursor is on, and a `^` under the cursor after you press the keys named on the right. Press them in this order, in normal mode. Vim starts on the first character:

```text
The quick brown fox jumps over the lazy dog.
^  start
The quick brown fox jumps over the lazy dog.
 ^  l
The quick brown fox jumps over the lazy dog.
    ^  3l
server.example.com:8080 is up (since 09:00)
    ^  j
The quick brown fox jumps over the lazy dog.
    ^  k
```

**`h`**, **`j`**, **`k`** and **`l`** move left, down, up and right, one place each. They sit under the right hand's resting fingers, so the hand never leaves the letters: `j` has a hook going down, `k` is up. The arrow keys work too. A **count** before a key repeats it: **`3l`** moved three places. `j` and `k` keep the column, so `j` went to column 5 of the line below.

### Words

```text
The quick brown fox jumps over the lazy dog.
          ^  w
The quick brown fox jumps over the lazy dog.
              ^  e
The quick brown fox jumps over the lazy dog.
          ^  b
The quick brown fox jumps over the lazy dog.
                          ^  3w
```

**`w`** goes to the start of the next word, **`e`** to the end of this one, or the next one, and **`b`** back to the start of a word. **`3w`** is three words ahead. A **word** is letters, digits and underscores, or a run of other characters such as punctuation; a **WORD** is everything between spaces. The capital keys **`W`**, **`E`** and **`B`** move by WORDs. The difference shows on the second line, where the punctuation makes many words:

```text
server.example.com:8080 is up (since 09:00)
^  j0
server.example.com:8080 is up (since 09:00)
      ^  w
server.example.com:8080 is up (since 09:00)
                        ^  W
```

From `server`, `w` stopped at the `.`, a word of its own. `W` went past the whole `server.example.com:8080` to `is`.

### Along the line

```text
server.example.com:8080 is up (since 09:00)
                                          ^  $
server.example.com:8080 is up (since 09:00)
^  0
server.example.com:8080 is up (since 09:00)
           ^  fp
server.example.com:8080 is up (since 09:00)
                            ^  ;
server.example.com:8080 is up (since 09:00)
           ^  ,
server.example.com:8080 is up (since 09:00)
                           ^  tp
```

That was the second line. **`$`** goes to the end of the line, and **`0`** to its first column. **`f`** and a character finds that character to the right: **`fp`** went to the first `p`, in `example`. **`;`** repeats the find, to the next `p`, in `up`, and **`,`** repeats it the other way, back to `example`. **`t`** stops *till* the character, one place before it: **`tp`** stopped on the `u` of `up`. **`F`** and **`T`** search to the left.

```text
server.example.com:8080 is up (since 09:00)
                              ^  f(
server.example.com:8080 is up (since 09:00)
                                          ^  %
  indented line
^  j0
  indented line
  ^  ^
```

**`%`** jumps from a bracket, `(`, `[` or `{`, to the one that matches it: a long way in code. On the third line, `0` would go to the first column, the spaces; **`^`** goes to the first character that is not a space.

### Through the file

```text
last line
^  G
The quick brown fox jumps over the lazy dog.
^  gg
  indented line
  ^  3G
```

**`G`** goes to the last line, **`gg`** to the first, and a count before `G` to that line: **`3G`** to line 3, as **`:3`** and Enter does. Further keys move by screens, which shows in a longer file: **Ctrl+F** and **Ctrl+B** a screen forward and back, **Ctrl+D** and **Ctrl+U** half a screen down and up, and **`H`**, **`M`** and **`L`** to the top, the middle and the bottom line on the screen. Quit with **`:q`**.

## Deleting, changing and copying

A second file, for changes:

```console runnable
$ printf 'alpha beta gamma delta\none two three four five\nred green blue\nfirst\nsecond\nthird\nteh end\n' > edit.txt

$ vim edit.txt
```

**`x`** deletes the character under the cursor. Press it, and then **`u`**, undo:

```text
lpha beta gamma delta
^  x
alpha beta gamma delta
^  u
```

### Operators and motions

**`d`** deletes, but alone it does nothing: it is an **operator**, and waits for a motion that says how far. **`dw`** deletes from the cursor to where `w` would go, the start of the next word:

```text
beta gamma delta
^  dw
alpha beta gamma delta
^  u
beta gamma delta
^  Ctrl+R
alpha beta gamma delta
^  u
```

**Ctrl+R** redoes what `u` undid, and `u` undoes it again. Vim keeps every change, so `u` can go back as far as the file was when you opened it, and Ctrl+R forward again.

Any motion works after an operator: `d$` deletes to the end of the line, `d0` to its start, `dfa` through the next `a`, `dG` to the end of the file. **`c`**, change, deletes the same way and then enters insert mode. Press **`w`** to go to `beta`, then **`cw`**, type `BETA` and press Esc:

```text
alpha BETA gamma delta
         ^  cwBETA
```

`cw` is a special case: on a word it changes to the end of the word, as `ce`, and leaves the space after it. Now **`w`**, to `gamma`, and **`D`**, which is `d$`:

```text
alpha BETA
          ^  D
```

`gamma delta` is gone, up to the end of the line. The space before it is still there, and the cursor is on it. Press **`u`**, then **`j0`** to go to the start of the second line, and **`d3w`**: the operator, then a count and a motion:

```text
four five
^  d3w
```

Three words. **`3dw`** is the same thing said the other way, `dw` three times. Press **`u`**.

A doubled operator works on whole lines: **`dd`** deletes the line, **`cc`** changes it, **`yy`** copies it, and `3dd` takes three. Press **`j`**, to `red green blue`, then **`cc`**, type `colors` and press Esc:

```text
colors
     ^  cc
```

### Copy and put

**`y`**, yank, copies what a motion covers, and **`p`** puts it back after the cursor, or below the line for whole lines. **`P`** puts before, or above. Delete keeps what it took for `p` as well, so `d` and `p` are cut and paste. Press **`j`**, to `first`, and **`yy`** and **`p`**:

```text
alpha BETA gamma delta
one two three four five
colors
first
first
^  yyp
second
third
teh end
```

A copy of the line went below it. Press **`u`**. Then **`j`**, to `second`, and **`ddp`**: delete the line, and put it below the next one:

```text
alpha BETA gamma delta
one two three four five
colors
first
third
second
^  ddp
teh end
```

`second` and `third` swapped. In the same way, **`xp`** swaps two characters. Press **`G`** for the last line, **`l`** to go to the `e` of `teh`, then **`xp`**:

```text
the end
  ^  xp
```

`x` took the `e`, and `p` put it after the `h`.

### More operators

```text
alpha BETA gamma delta
^  gg
alpha BETA gamma delta one two three four five
                      ^  J
alpha BETA gamma delta one two three four five
                       ^  w
alpha BETA gamma delta One two three four five
                        ^  ~
alpha BETA gamma delta ONE two three four five
                        ^  gUw
        alpha BETA gamma delta ONE two three four five
        ^  >>
```

**`J`** joins the next line to this one, with one space between, and leaves the cursor on that space. **`~`** switches the case of the character under the cursor and moves on. **`gU`** is the operator for upper case and **`gu`** for lower case: `gUw` made the rest of the word capitals. **`>`** shifts lines to the right, and **`>>`** is this line: by `shiftwidth`, 8 columns unless you set it, written as one tab. **`<<`** shifts back. **`r`** and a character replaces the one under the cursor, without entering insert mode.

Save and quit with **`:wq`**:

```console runnable
$ cat -A edit.txt
^Ialpha BETA gamma delta ONE two three four five$
colors$
first$
third$
second$
the end$
```

`^I` is the tab `>>` put in. Every other change is there, and the undone ones are not.

## Text objects

A motion goes from the cursor to somewhere. A **text object** is a piece of text around the cursor, wherever the cursor is in it. It works only after an operator, or in visual mode. **`i`** is the inside of it, and **`a`** is all of it:

| Object | `i`: inside | `a`: all |
|---|---|---|
| `iw`, `aw` | the word | the word and the space after it |
| `i"`, `a"` | between the quotes | with the quotes |
| `i(`, `a(`, also `ib`, `ab` | between the brackets | with the brackets |
| `i{`, `i[`, `i<` | the same for `{}`, `[]` and `<>` | |
| `it`, `at` | between an HTML or XML tag pair | with the tags |
| `ip`, `ap` | the paragraph, up to an empty line | and the empty lines after it |

```console runnable
$ printf 'name = "web server"\nprint(len(items), max(items))\nthe very old house\n<b>bold</b> text\n' > objects.txt

$ vim objects.txt
```

Press **`fw`** to go to the `w` of `web`, then **`ci"`**, type `db` and press Esc:

```text
name = "db"
         ^  ci"db
```

Everything between the quotes went, wherever the cursor was in it. Press **`j0`**, then **`fl`**, to the `l` of `len`, then **`ci(`**, type `total` and Esc:

```text
print(total)
          ^  ci(total
```

The cursor was inside `print(`…`)`, not inside the brackets of `len(items)`, so `i(` was everything `print` was given. Press **`j0`**, **`fv`**, to `very`, and compare **`diw`** with **`daw`**:

```text
the  old house
    ^  diw
the very old house
    ^  u
the old house
    ^  daw
```

`diw` left both spaces; `daw` took the word with one space, so the sentence still reads. Press **`j0`** and **`fo`**, to the `o` of `bold`:

```text
<b></b> text
   ^  dit
<b>bold</b> text
   ^  u
 text
^  dat
```

Quit with **`:wq`**:

```console runnable
$ cat objects.txt
name = "db"
print(total)
the old house
 text
```

## Visual mode

In visual mode you select first and choose the operator after. **`v`** selects by characters, **`V`** by lines and **Ctrl+V** a block; a motion or a text object grows the selection; and `d`, `c`, `y`, `>`, `<`, `~`, `gU` or `J` acts on it.

```console runnable
$ printf 'apple\nbanana\ncherry\ndate\n' > list.txt

$ vim list.txt
```

Press **`V`** and **`j`**:

```text
apple
banana
cherry
date
~
~
~
~
~
~
~
-- VISUAL LINE --                                   2         2,1           All
```

Two lines are selected, and the `2` on the last line, before the ruler, counts them. Then **`d`**:

```text
cherry
^  d
date
```

Press **`u`**. A **block** makes a change on many lines at once. Press **Ctrl+V** and **`jj`**:

```text
apple
banana
cherry
date
~
~
~
~
~
~
~
-- VISUAL BLOCK --                                  3x1       3,1           All
```

`3x1`: three lines, one column. Now **`I`**, type `# ` and press Esc. Vim shows the text on the first line while you type, and puts it on every line of the block at Esc:

```text
# apple
^  I#
# banana
# cherry
date
```

The same way, **`A`** adds after a block, and `$` in a block reaches the end of every line, however long. **`gv`** selects again what was last selected. Quit with **`:wq`**:

```console runnable
$ cat list.txt
# apple
# banana
# cherry
date
```

## Repeating: . and macros

**`.`** repeats the last change, whatever it was: the operator, its motion and anything typed. One more file:

```console runnable
$ printf 'web1 10.0.0.11\nweb2 10.0.0.12\ndb1 10.0.0.21\ncache1 10.0.0.31\n' > hosts.txt

$ vim hosts.txt
```

Press **`A`**, type `;` and press Esc. Then **`j`** and **`.`**:

```text
web1 10.0.0.11;
web2 10.0.0.12;
              ^  j.
db1 10.0.0.21
cache1 10.0.0.31
```

The second line got its `;` from one key. Press **`u`** twice, to take both away.

A change that is several keys, such as "go to the start, find the space, replace it", is a job for a **macro**: **`q`** and a letter records your keys into that register until the next **`q`**, and **`@`** and the letter plays them back. Press **`qa`**:

```text
web1 10.0.0.11
web2 10.0.0.12
db1 10.0.0.21
cache1 10.0.0.31
~
~
~
~
~
~
~
recording @a                                                  1,14          All
```

**`recording @a`** on the last line: every key goes into register `a` until `q`. Now press **`0`**, **`f`** and a space, **`r`** and `=`, then **`j`**, and **`q`** to stop. The first line has `=` for its space, and the cursor is on the second. Press **`@a`** to play the macro once, and **`2@a`** for the next two:

```text
web1=10.0.0.11
web2=10.0.0.12
db1=10.0.0.21
cache1=10.0.0.31
      ^  @a 2@a
```

**`@@`** plays the last macro again. The `j` at the end of the macro moved to the next line, ready for the next run, and on the last line it had nowhere to go. A key that fails ends a macro early, so a count larger than the lines left stops at the end. Quit with **`:wq`**:

```console runnable
$ cat hosts.txt
web1=10.0.0.11
web2=10.0.0.12
db1=10.0.0.21
cache1=10.0.0.31
```

## The commands

| Keys | Do |
|---|---|
| `h`, `j`, `k`, `l` | left, down, up, right |
| `w`, `b`, `e`; `W`, `B`, `E` | next word, back, end of word; the same by WORDs |
| `0`, `^`, `$` | first column, first character, end of the line |
| `fX`, `tX`, `FX`, `TX`, `;`, `,` | to the next `X`, till it, back to it; repeat, repeat backwards |
| `gg`, `G`, `NG`, `:N` | first line, last line, line `N` |
| `%` | the matching bracket |
| Ctrl+F, Ctrl+B, Ctrl+D, Ctrl+U, `H`, `M`, `L` | a screen, half a screen; the screen's top, middle, bottom |
| `x`, `r`, `~`, `J` | delete a character, replace it, switch its case; join lines |
| `d`, `c`, `y` + motion | delete, change, yank what the motion covers |
| `dd`, `cc`, `yy`, `D`, `C` | the same on lines; to the end of the line |
| `p`, `P` | put after or below, before or above |
| `>`, `<`, `gU`, `gu` + motion | shift right or left; upper case, lower case |
| `iw`, `aw`, `i"`, `i(`, `it`, `ip` | text objects: a word, quotes, brackets, a tag, a paragraph |
| `v`, `V`, Ctrl+V, `gv` | select by characters, lines, a block; select again |
| `I`, `A` in a block | insert before, append after, on every line |
| `u`, Ctrl+R | undo, redo |
| `.` | repeat the last change |
| `qX` … `q`, `@X`, `@@` | record a macro into `X`; play it; play the last one again |

```quiz
id: ve-dw-d3w
question: "The line is  one two three four five  and the cursor is on the o of one. What does d3w leave?"
options:
  - "one two four five"
  - text: "four five"
    correct: true
  - "five"
  - "three four five"
explanation: "d is the operator and 3w the motion: three words ahead, to the f of four. Everything from the cursor to there is deleted. 3dw does the same."
```

```quiz
id: ve-ci-quote
question: "The cursor is on the s of  \"web server\"  in  name = \"web server\" . Which keys replace the text between the quotes, leaving the quotes?"
options:
  - "cw"
  - "C"
  - text: "ci\""
    correct: true
  - "ca\""
explanation: "i\" is the inside of the quotes, wherever the cursor is in them; c deletes it and enters insert mode. a\" would take the quotes as well, and cw only the rest of one word."
```

```quiz
id: ve-dot
question: "You pressed A, typed ; and pressed Esc. What does . do on the next line?"
options:
  - "Moves the cursor one character"
  - text: "Adds a ; at the end of that line too"
    correct: true
  - "Repeats the last motion"
  - "Undoes the change"
explanation: ". repeats the last change: entering insert mode with A, the text typed, and leaving it."
```

```quiz
id: ve-yy-p
question: "Which keys copy the line the cursor is on and put the copy above it?"
options:
  - "yyp"
  - text: "yyP"
    correct: true
  - "ddP"
  - "Yp"
explanation: "yy yanks the line. p puts a line below the cursor's line, P above. ddP would move the line, not copy it."
```

```mistakes
- **Pressing `d` and waiting for something to happen.** An operator waits for its motion. `dd` deletes the line, `dw` a word, and Esc cancels.
- **Expecting `dd` and `p` to copy.** `dd` removes the line. Use `yy` to copy and keep it.
- **Undoing with Ctrl+Z.** That suspends Vim. Undo is `u`, and `fg` brings Vim back.
- **`.` after a motion.** `.` repeats changes, not movements. Repeat a motion with a count, or `;` for `f` and `t`.
- **A macro that ends on the wrong line.** End each recording where the next run should start, as `j` did, so `@a` and a count can follow on.
- **Indenting with `>>` and getting tabs.** `shiftwidth` and `expandtab` decide; the configuring lesson sets them.
```

## Practice

These tasks run in your sandbox. Do them in Vim, then press **Check my work**. Each one works in `~/lab/editors-and-terminals/vim-editing`.

```task
id: ve-packages
title: Tidy a package list
goal: |
  `~/lab/editors-and-terminals/vim-editing/packages.txt` lists six packages, one a line. In Vim, without retyping any line that stays:
  - delete the second `nginx`, which is a copy of the first,
  - change `redis` to `valkey`,
  - move `git` from the end to just above `curl`.
  Save it under the same name.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-editing
  cd /home/learner/lab/editors-and-terminals/vim-editing && printf 'nginx\nnginx\npostgresql\nredis\ncurl\ngit\n' > packages.txt
hints:
  - '`dd` deletes the line the cursor is on.'
  - '`cw` on the `r` of `redis` changes the word: type the new one and press Esc.'
  - '`dd` on `git`, then `P` on `curl` puts it above.'
checks:
  - name: packages.txt has the tidy list
    run: cat /home/learner/lab/editors-and-terminals/vim-editing/packages.txt
    expect: |
      nginx
      postgresql
      valkey
      git
      curl
solution: |
  cd ~/lab/editors-and-terminals/vim-editing
  vim -es -c '2normal! dd' -c '3normal! cwvalkey' -c '$normal! ddP' -c 'wq' packages.txt
  cat packages.txt
```

```task
id: ve-comment-out
title: Comment out a block
goal: |
  `~/lab/editors-and-terminals/vim-editing/app.conf` has seven lines. Turn lines 3 to 5 into comments, each starting with `# ` before its text, and change nothing else. A visual block does all three at once.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-editing
  cd /home/learner/lab/editors-and-terminals/vim-editing && printf '[server]\nport = 8080\ndebug = true\ntrace = true\nprofile = true\nworkers = 4\nlog = /var/log/app.log\n' > app.conf
hints:
  - '`3G` goes to line 3. Ctrl+V starts a block, and `jj` makes it three lines tall.'
  - '`I`, then `# ` and Esc, puts the text before the block on every line.'
  - '`:wq` saves. `cat app.conf` shows the result.'
checks:
  - name: lines 3 to 5 are comments
    run: cat /home/learner/lab/editors-and-terminals/vim-editing/app.conf
    expect: |
      [server]
      port = 8080
      # debug = true
      # trace = true
      # profile = true
      workers = 4
      log = /var/log/app.log
solution: |
  cd ~/lab/editors-and-terminals/vim-editing
  vim -es -c '3,5normal! I# ' -c 'wq' app.conf
  cat app.conf
```

```task
id: ve-macro
title: Home folders by macro
goal: |
  `~/lab/editors-and-terminals/vim-editing/users.txt` has eight lines of a user name and a user ID, such as `alice 1001`. Make every line the name, the ID and the user's home folder, separated by colons: `alice:1001:/home/alice`. Record the change on the first line as a macro, and play it on the other seven.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/vim-editing
  cd /home/learner/lab/editors-and-terminals/vim-editing && printf 'alice 1001\nbob 1002\ncarol 1003\ndave 1004\nerin 1005\nfrank 1006\ngrace 1007\nheidi 1008\n' > users.txt
hints:
  - '`0yiw` copies the name. `f`, a space, then `r:` replaces the space with a colon.'
  - '`A:/home/` and Esc adds the start of the folder; `p` then puts the name after it. `j` moves to the next line.'
  - 'Record those keys between `qa` and `q`, then `7@a` plays them on the other lines.'
checks:
  - name: every line is name:id:/home/name
    run: cat /home/learner/lab/editors-and-terminals/vim-editing/users.txt
    expect: |
      alice:1001:/home/alice
      bob:1002:/home/bob
      carol:1003:/home/carol
      dave:1004:/home/dave
      erin:1005:/home/erin
      frank:1006:/home/frank
      grace:1007:/home/grace
      heidi:1008:/home/heidi
solution: |
  cd ~/lab/editors-and-terminals/vim-editing
  vim -es -c 'let @a = "0yiwf r:A:/home/\<Esc>pj"' -c '1normal! 8@a' -c 'wq' users.txt
  cat users.txt
```
