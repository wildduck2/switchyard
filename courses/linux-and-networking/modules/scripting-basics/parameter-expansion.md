---
id: parameter-expansion
title: Parameter expansion
summary: "Between the braces of ${name}, Bash can do more than read a value. Give a default with ${x:-y} and ${x:=y}, stop a script that was not given what it needs with ${x:?msg}, trim the start and end with #, ##, % and %%, replace with / and //, take substrings with ${x:offset:length}, change case with ^ and ,, and see which of the forms a #!/bin/sh script can use."
minutes: 40
objectives:
  - Give a default with `${x:-y}`, `${x-y}` and `${x:=y}`, use another value with `${x:+y}`, and stop with a message with `${x:?msg}`
  - Trim the start of a value with `#` and `##` and the end with `%` and `%%`, and use them in place of `basename` and `dirname`
  - Replace with `${x/a/b}`, `${x//a/b}`, `${x/#a/b}` and `${x/%a/b}`, and write an `&` in a replacement
  - Take substrings with `${x:offset}` and `${x:offset:length}`, and change case with `^`, `^^`, `,` and `,,`
sources:
  - title: "Bash Reference Manual: Shell Parameter Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Parameter-Expansion.html
  - title: "POSIX Shell Command Language: Parameter Expansion"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html#tag_19_06_02
  - title: "LPIC-1 objective 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "BashFAQ/073: How can I use parameter expansion?"
    url: https://mywiki.wooledge.org/BashFAQ/073
    kind: article
    note: "Every form with worked examples, and how to pull a path or a version number apart with them."
  - title: "BashFAQ/100: How do I do string manipulations in bash?"
    url: https://mywiki.wooledge.org/BashFAQ/100
    kind: article
    note: "Parameter expansion next to the other tools for strings, and when each is the right one."
---

## Defaults

[[the-command-line]] showed `${missing:-text}`: the value, or `text` when the variable is unset or empty. Without the colon, **`${x-text}`** gives `text` only when the variable is unset; an empty value stays empty. **`${x:+text}`** works the other way round: `text` when the variable has a value, and nothing when it is unset or empty. One line shows all three for each state:

```console runnable
$ mkdir -p ~/lab/scripting-basics/parameter-expansion; cd ~/lab/scripting-basics/parameter-expansion

$ unset name; echo "[${name:-guest}] [${name-guest}] [${name:+has a name}]"
[guest] [guest] []

$ name=; echo "[${name:-guest}] [${name-guest}] [${name:+has a name}]"
[guest] [] []

$ name=ana; echo "[${name:-guest}] [${name-guest}] [${name:+has a name}]"
[ana] [ana] [has a name]
```

None of these change the variable. **`${x:=text}`** does: when `x` is unset or empty, it sets `x` to `text` and then expands to it. The **`:`** command does nothing and succeeds, but its arguments are still expanded, so `: "${x:=text}"` is the usual way to set a default and print nothing:

```console runnable
$ unset editor; echo "${editor:=nano}"; echo "editor is now $editor"
nano
editor is now nano

$ : "${retries:=3}"; declare -p retries
declare -- retries="3"

$ bash -c 'echo "${1:=x}"'
bash: line 1: $1: cannot assign in this way
```

The positional parameters cannot be set that way; `set --` sets them. In a script, `dir=${1:-.}` gives the first argument a default.

## Required values: ${x:?message}

**`${x:?message}`** expands to the value, or, when `x` is unset or empty, prints `message` to standard error and stops the script with status 1. A script that cannot work without its first argument says so on its first line:

```sh runnable
cat > copyto.sh <<'EOF'
#!/bin/bash
dest=${1:?give a destination folder}
echo "copying to $dest"
EOF
chmod +x copyto.sh
```

```console runnable
$ ./copyto.sh /srv/backup
copying to /srv/backup

$ ./copyto.sh; echo "status $?"
./copyto.sh: line 2: 1: give a destination folder
status 1

$ ./copyto.sh ''; echo "status $?"
./copyto.sh: line 2: 1: give a destination folder
status 1
```

Bash put the script's name, the line and the parameter's name before the message, and the `echo` on line 3 never ran. An empty argument counted as missing, because of the colon; `${1?message}` would accept it. At the prompt, `${x:?message}` prints the message and stops only the command line it was on, not your terminal.

## Trimming the start and the end

Four forms cut a pattern off a value. The pattern is a glob, with the `*`, `?` and `[…]` of [[the-command-line]]:

| Form | Removes |
|---|---|
| `${x#pattern}` | the shortest match from the start |
| `${x##pattern}` | the longest match from the start |
| `${x%pattern}` | the shortest match from the end |
| `${x%%pattern}` | the longest match from the end |

`#` comes before `$` on a keyboard, and trims the front; `%` comes after, and trims the back. On a path with folders and two dots:

```console runnable
$ path=/home/learner/lab/report.tar.gz

$ echo "${path#*/}"
home/learner/lab/report.tar.gz

$ echo "${path##*/}"
report.tar.gz

$ echo "${path%/*}"
/home/learner/lab

$ echo "${path%.*} | ${path%%.*} | ${path##*.}"
/home/learner/lab/report.tar | /home/learner/lab/report | gz
```

- `*/` matched as little as it could from the start, which was the first `/` alone. `##*/` matched up to the last `/`, leaving the file's name.
- `%/*` cut the last `/` and what followed, leaving the folder. `%.*` took off the last extension, `%%.*` everything from the first dot, and `##*.` left the last extension alone.

A pattern can be plain text. When it does not match, the value comes back as it was:

```console runnable
$ f=notes.txt; echo "${f%.txt}.md"; echo "$f"
notes.md
notes.txt

$ f=notes.md; echo "${f%.txt}.md"
notes.md.md
```

`$f` itself kept `.txt`: trimming makes a new value and leaves the variable alone. With `mv`, it renames a file to a new extension:

```console runnable
$ touch 'holiday photo.jpeg'

$ f='holiday photo.jpeg'; mv -- "$f" "${f%.jpeg}.jpg"; ls *.jpg
'holiday photo.jpg'
```

`${p##*/}` and `${p%/*}` do the jobs of `basename` and `dirname` without starting a program, but not in every case:

```console runnable
$ p=report.txt; echo "[${p%/*}] [$(dirname "$p")]"
[report.txt] [.]

$ d=/home/learner/; echo "[${d##*/}] [$(basename "$d")]"
[] [learner]
```

With no `/` in the value, `%/*` matched nothing and left the name, where `dirname` said `.`, the current folder. With a `/` at the end, `##*/` left nothing, where `basename` ignored the trailing slash. Where a path may be like that, `dirname` and `basename` are the safe choice.

## Replacing

**`${x/pattern/text}`** replaces the first match of the pattern with `text`, and **`${x//pattern/text}`** every match. `/#` matches only at the start and `/%` only at the end. With no `text`, the matches are deleted:

```console runnable
$ s='one two two three'

$ echo "${s/two/2} | ${s//two/2}"
one 2 two three | one 2 2 three

$ echo "[${s//two}]"
[one   three]

$ echo "${s/#one/1} | ${s/%three/3}"
1 two two three | one two two 3

$ echo "${s// /_} | ${s//t??/X}"
one_two_two_three | one X X Xee
```

Deleting both `two`s left their spaces. `t??` is a glob, a `t` and any two characters, so it matched `two` twice and the `thr` of `three`.

An **`&`** in the text stands for what was matched, since Bash 5.2, through the `patsub_replacement` option, which is on. A backslash makes it a plain `&`:

```console runnable
$ t='salt and pepper'; echo "${t/ and / & }"
salt  and  pepper

$ echo "${t/ and / \& } | ${t//[aeiou]/<&>}"
salt & pepper | s<a>lt <a>nd p<e>pp<e>r

$ shopt -p patsub_replacement
shopt -s patsub_replacement
```

`shopt -p` prints an option as the command that sets it: `-s` means it is on, and `-u` would mean off. The first line put the match, ` and ` with its spaces, back between two more spaces. A script written for an older Bash, with a literal `&` in a replacement, behaves this way on a new one.

## Substrings

**`${x:offset}`** is the value from character `offset` on, counting from 0, and **`${x:offset:length}`** takes `length` characters from there. A negative offset counts from the end, and needs a space or parentheses after the colon, since `:-` is the default form:

```console runnable
$ d=20261028

$ echo "${d:0:4}-${d:4:2}-${d:6:2}"
2026-10-28

$ echo "${d:4} | ${d: -2} | ${d:(-4):2}"
1028 | 28 | 10

$ echo "${d:-2}"
20261028

$ echo "${d:0:-2} | ${#d}"
202610 | 8
```

`${d:-2}` was the default form: `d` had a value, so it gave the value. A negative length, as in `${d:0:-2}`, stops that many characters before the end. `${#d}` is the length, from [[the-command-line]].

## Changing case

**`^`** makes the first character upper case and **`^^`** all of them; **`,`** and **`,,`** make them lower case. A pattern after them limits which characters change:

```console runnable
$ name='ana maria'; echo "${name^} | ${name^^} | ${name^^[am]}"
Ana maria | ANA MARIA | AnA MAriA

$ shout=HELLO; echo "${shout,} | ${shout,,}"
hELLO | hello

$ answer=YeS; echo "${answer,,}"
yes
```

`${answer,,}` is how a script takes `yes`, `YES` or `Yes` as the same answer; the tests that compare it come two lessons on. **`declare -u`** and **`declare -l`** make a variable that changes case each time it is set:

```console runnable
$ declare -u code=abc123; echo "$code"; code=xyz; echo "$code"
ABC123
XYZ
```

## Names and quoting

Two forms work on the name rather than the value. **`${!name}`** is **indirection**: the value of the variable whose name is in `name`. **`${!prefix*}`** lists the names of the variables that start with `prefix`. **`${x@Q}`** gives the value quoted the way you would type it, which shows its spaces:

```console runnable
$ var=HOME; echo "${!var}"
/home/learner

$ echo ${!BASH_VERS*}
BASH_VERSINFO BASH_VERSION

$ f='my file.txt'; echo "${f@Q}"
'my file.txt'
```

Every form works on the positional parameters too, and on `"$@"` each argument is changed in its own word:

```console runnable
$ set -- a.txt b.txt 'c d.txt'; printf '[%s]\n' "${@%.txt}"
[a]
[b]
[c d]
```

## In a #!/bin/sh script

POSIX shells such as dash have the defaults, `?`, the four trims and `${#x}`. Replacing, substrings, case and `@` are Bash's:

```console runnable
$ dash -c 'f=a.tar.gz; echo "${f%%.*} ${f##*.} ${f:-none}"'
a gz a.tar.gz

$ dash -c 's=ab; echo "${s/a/x}"'
dash: 1: Bad substitution
```

A script that uses them names Bash on its shebang line, as the first lesson of this module showed.

## The forms

| Form | Gives |
|---|---|
| `${x:-y}` | the value, or `y` if unset or empty; `${x-y}` only if unset |
| `${x:=y}` | the same, and sets `x` to `y` |
| `${x:+y}` | `y` if `x` has a value, else nothing |
| `${x:?msg}` | the value, or prints `msg` and stops the script |
| `${x#p}`, `${x##p}` | the value with the shortest or longest match of `p` cut from the start |
| `${x%p}`, `${x%%p}` | the same from the end |
| `${x/p/y}`, `${x//p/y}` | the first, or every, match of `p` replaced with `y`; `&` is the match |
| `${x/#p/y}`, `${x/%p/y}` | a match at the start, or the end, replaced |
| `${x:o}`, `${x:o:n}` | from character `o` on, or `n` characters from it; `${x: -n}` counts from the end |
| `${#x}` | the length |
| `${x^}`, `${x^^}`, `${x,}`, `${x,,}` | the first or every character in upper or lower case |
| `${!x}`, `${!p*}` | the variable named in `x`; the names starting with `p` |
| `${x@Q}` | the value, quoted |

```quiz
id: pe-trim
question: "f=backup.tar.gz . Which prints backup?"
options:
  - "echo \"${f%.*}\""
  - text: "echo \"${f%%.*}\""
    correct: true
  - "echo \"${f#*.}\""
  - "echo \"${f##*.}\""
explanation: "%% cuts the longest match of .* from the end, which starts at the first dot. %.* gives backup.tar, #*. gives tar.gz and ##*. gives gz."
```

```quiz
id: pe-name
question: "p=/var/log/nginx/access.log . Which prints access.log?"
options:
  - text: "echo \"${p##*/}\""
    correct: true
  - "echo \"${p#*/}\""
  - "echo \"${p%/*}\""
  - "echo \"${p%%/*}\""
explanation: "##*/ cuts the longest match from the start, up to the last /. #*/ cuts only the first /, %/* leaves /var/log/nginx, and %%/* leaves nothing."
```

```quiz
id: pe-colon
question: "name is set, to an empty value. What does  echo \"[${name-guest}]\"  print?"
options:
  - "[guest]"
  - text: "[]"
    correct: true
  - "An error"
  - "[name]"
explanation: "Without the colon, the default is used only when the variable is unset. ${name:-guest} would give guest for an empty value too."
```

```quiz
id: pe-required
question: "A script's second line is  dest=${1:?give a folder} . What happens when it is run with no arguments?"
options:
  - "dest is set to give a folder, and the script goes on"
  - text: "It prints an error with give a folder in it and stops, with status 1"
    correct: true
  - "It prints the error and goes on with dest empty"
  - "It waits for the folder to be typed"
explanation: "${x:?msg} prints the message to standard error and ends a script that is not interactive."
```

```quiz
id: pe-tail
question: "d=20261028 . What does  echo \"${d:-2}\"  print?"
options:
  - "28"
  - text: "20261028"
    correct: true
  - "202610"
  - "2"
explanation: ":- is the default form, and d has a value. The last two characters are ${d: -2}, with a space, or ${d:(-2)}."
```

```mistakes
- **One `#` for a file's name.** `${p#*/}` cuts only up to the first `/`. The name after the last one is `${p##*/}`.
- **`${d:-2}` for the end of a value.** That is the default form. Write `${d: -2}`.
- **An `&` in a replacement.** Bash 5.2 and later put the matched text there. Write `\&` for the character.
- **`${1:=x}`.** The positional parameters cannot be set that way. Write `x=${1:-x}`.
- **Bash's forms in a `#!/bin/sh` script.** dash stops at `${x/…}`, `${x:1:2}` and `${x^^}` with `Bad substitution`.
- **No quotes.** `mv $f ${f%.jpeg}.jpg` splits a name with a space into two. Write `"$f"` and `"${f%.jpeg}.jpg"`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-basics/parameter-expansion`.

```task
id: pe-bak
title: A copy before the extension
goal: |
  Write `~/lab/scripting-basics/parameter-expansion/bak.sh`, an executable Bash script that copies the file it is given to a file beside it, named with `.bak` before its last extension. `./bak.sh conf/app.yaml` makes `conf/app.bak.yaml`, and `./bak.sh 'conf.d/my site.conf'` makes `conf.d/my site.bak.conf`. The file it is given stays as it was.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/parameter-expansion
  cd /home/learner/lab/scripting-basics/parameter-expansion && rm -rf bak.sh conf conf.d logs && mkdir conf conf.d logs && echo 'port: 80' > conf/app.yaml && echo 'listen 443' > 'conf.d/my site.conf' && echo 'archive' > logs/2026.10.28.tar.gz
hints:
  - '`${1%.*}` is the path without its last extension, and `${1##*.}` the last extension alone.'
  - '`cp -- "$1" "NEW NAME"` copies it. Build the new name from the two parts and `.bak.`, in double quotes.'
checks:
  - name: conf/app.yaml gets conf/app.bak.yaml
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && rm -f conf/app.bak.yaml && ./bak.sh conf/app.yaml 2>&1 && cat conf/app.bak.yaml conf/app.yaml
    expect: |
      port: 80
      port: 80
  - name: a folder with a dot, and a name with a space
    run: |-
      cd /home/learner/lab/scripting-basics/parameter-expansion && rm -f 'conf.d/my site.bak.conf' && ./bak.sh 'conf.d/my site.conf' 2>&1 && cat 'conf.d/my site.bak.conf'
    expect: listen 443
  - name: only the last extension moves
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && rm -f logs/2026.10.28.tar.bak.gz && ./bak.sh logs/2026.10.28.tar.gz 2>&1 && cat logs/2026.10.28.tar.bak.gz
    expect: archive
solution: |
  cd ~/lab/scripting-basics/parameter-expansion
  printf '%s\n' '#!/bin/bash' 'cp -- "$1" "${1%.*}.bak.${1##*.}"' > bak.sh
  chmod +x bak.sh
  ./bak.sh conf/app.yaml
  ls conf
```

```task
id: pe-serve
title: A folder it needs, a port it can default
goal: |
  Write `~/lab/scripting-basics/parameter-expansion/serve.sh`, an executable Bash script that prints `serving DIR on port PORT`. DIR is its first argument: run without one, or with an empty one, it prints an error that says `give a folder` and stops, with a status that is not 0, before printing anything else. PORT is the environment variable `PORT`, or `8000` when `PORT` is unset or empty.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/parameter-expansion
  cd /home/learner/lab/scripting-basics/parameter-expansion && rm -f serve.sh
hints:
  - '`${1:?give a folder}` gives the first argument, or stops the script with that message.'
  - '`${PORT:-8000}` gives the port, or 8000.'
checks:
  - name: with no PORT, the port is 8000
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && env -u PORT ./serve.sh site 2>&1
    expect: serving site on port 8000
  - name: PORT=9000, and a folder with a space
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && PORT=9000 ./serve.sh 'my site' 2>&1
    expect: serving my site on port 9000
  - name: an empty PORT is 8000 too
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && PORT= ./serve.sh site 2>&1
    expect: serving site on port 8000
  - name: no folder, or an empty one, stops it before it prints
    run: |-
      cd /home/learner/lab/scripting-basics/parameter-expansion && for a in none ''; do if [ "$a" = none ]; then out=$(./serve.sh 2>/dev/null); else out=$(./serve.sh '' 2>/dev/null); fi; s=$?; if [ "$s" -ne 0 ]; then echo "stopped, printed [$out]"; else echo "status 0, printed [$out]"; fi; done
    expect: |
      stopped, printed []
      stopped, printed []
  - name: the error says give a folder
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && ./serve.sh 2>&1 >/dev/null | grep -c 'give a folder'
    expect: "1"
solution: |
  cd ~/lab/scripting-basics/parameter-expansion
  printf '%s\n' '#!/bin/bash' 'dir=${1:?give a folder}' 'echo "serving $dir on port ${PORT:-8000}"' > serve.sh
  chmod +x serve.sh
  ./serve.sh site
  PORT=9000 ./serve.sh site
  ./serve.sh
```

```task
id: pe-slug
title: A title into a slug
goal: |
  Write `~/lab/scripting-basics/parameter-expansion/slug.sh`, an executable Bash script that prints its first argument in lower case, with every space turned into a `-`. `./slug.sh 'My First Post'` prints `my-first-post`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/parameter-expansion
  cd /home/learner/lab/scripting-basics/parameter-expansion && rm -f slug.sh
hints:
  - '`${1,,}` is the first argument in lower case. Keep it in a variable.'
  - '`${s// /-}` replaces every space in `s`.'
checks:
  - name: My First Post
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && ./slug.sh 'My First Post' 2>&1
    expect: my-first-post
  - name: every space, even two together
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && ./slug.sh 'HELLO  World Again' 2>&1
    expect: hello--world-again
  - name: a title with no spaces
    run: cd /home/learner/lab/scripting-basics/parameter-expansion && ./slug.sh 'ALREADY-Fine' 2>&1
    expect: already-fine
solution: |
  cd ~/lab/scripting-basics/parameter-expansion
  printf '%s\n' '#!/bin/bash' 's=${1,,}' 'echo "${s// /-}"' > slug.sh
  chmod +x slug.sh
  ./slug.sh 'My First Post'
```
