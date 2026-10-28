---
id: arrays
title: Arrays
summary: "A variable holds one string. An array holds a list of them, each kept whole, spaces and all. Make an indexed array with ( ), and read its elements, its count, its indices and slices of it. Grow it, change it and remove from it. Expand every element with \"${a[@]}\", loop over the values or the indices, and build a command's arguments in one. Then map names to values with declare -A, test for a key, and count with one. Fill an array from a file or a command with mapfile."
minutes: 45
objectives:
  - Make an indexed array, read its elements, count, indices and slices, and add, change and remove elements
  - Expand every element with `"${a[@]}"`, loop over values and indices, and build a command's arguments in an array
  - Map keys to values with `declare -A`, and fill an array from a file or a command with `mapfile`
sources:
  - title: "Bash Reference Manual: Arrays"
    url: https://www.gnu.org/software/bash/manual/html_node/Arrays.html
  - title: "Bash Reference Manual: Bash Builtin Commands"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html
  - title: "Bash Reference Manual: Shell Parameter Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Parameter-Expansion.html
resources:
  - title: "BashGuide: Arrays"
    url: https://mywiki.wooledge.org/BashGuide/Arrays
    kind: article
    note: "Why arrays are the only safe way to keep a list of file names in Bash, and how to fill and expand them."
  - title: "BashFAQ 050: putting a command in a variable"
    url: https://mywiki.wooledge.org/BashFAQ/050
    kind: article
    note: "Why a command and its arguments belong in an array, not a string."
  - title: "ShellCheck SC2206"
    url: https://www.shellcheck.net/wiki/SC2206
    kind: reference
    note: "Why a=($var) splits and globs, and what to use instead."
---

## One variable, many strings

A list of file names in one string has no way to say where one name ends and the next begins. Unquoted, the string is split at every space; quoted, it is one word:

```console runnable
$ mkdir -p ~/lab/scripting-in-depth/arrays; cd ~/lab/scripting-in-depth/arrays

$ touch "jan report.txt" feb.txt

$ files="jan report.txt feb.txt"; for f in $files; do echo "[$f]"; done
[jan]
[report.txt]
[feb.txt]

$ files=("jan report.txt" feb.txt); for f in "${files[@]}"; do echo "[$f]"; done
[jan report.txt]
[feb.txt]
```

The second `files` is an **array**: a variable that holds a list of strings, each kept whole. `( )` after the `=` makes it, and `"${files[@]}"` gives back every element as a word of its own, the way `"$@"` gives a script's arguments.

## Indexed arrays

**`NAME=(WORD…)`** makes an indexed array: its elements are numbered from 0. **`${NAME[N]}`** is element N, and a negative N counts from the end. **`${#NAME[@]}`** is the number of elements, and **`${#NAME[N]}`** the length of one:

```console runnable
$ fruits=(apple banana "star fruit")

$ echo "${fruits[0]}"; echo "${fruits[2]}"; echo "${fruits[-1]}"
apple
star fruit
star fruit

$ echo "${#fruits[@]} elements; the third has ${#fruits[2]} characters"
3 elements; the third has 10 characters

$ echo "$fruits"; echo $fruits[1]
apple
apple[1]

$ declare -p fruits
declare -a fruits=([0]="apple" [1]="banana" [2]="star fruit")
```

- The words in `( )` are split and quoted the same as a command's arguments, so `"star fruit"` is one element.
- `$fruits` with no index is element 0. `$fruits[1]` is `$fruits` followed by the text `[1]`: the braces are not optional.
- `declare -p`, from [[scripting-basics]], shows the array with every index, and `-a` marks an indexed array.

### Changing an array

**`NAME[N]=VALUE`** sets one element, and **`NAME+=(WORD…)`** appends. The indices do not have to follow on: an array can have gaps, and **`${!NAME[@]}`** lists the indices it has. **`unset 'NAME[N]'`** removes one element, and the others keep their indices:

```console runnable
$ fruits[1]=blueberry; fruits+=(cherry date)

$ declare -p fruits
declare -a fruits=([0]="apple" [1]="blueberry" [2]="star fruit" [3]="cherry" [4]="date")

$ fruits[9]=fig; echo "${#fruits[@]} elements, indices ${!fruits[*]}"
6 elements, indices 0 1 2 3 4 9

$ unset 'fruits[2]'; echo "${#fruits[@]} elements, indices ${!fruits[*]}"
5 elements, indices 0 1 3 4 9
```

`fig` went in at 9, and `+=( )` after that would append at 10, after the highest index. The quotes in `unset 'fruits[2]'` matter: `fruits[2]` is also a glob, `[2]` matching the one character `2`, and a file of the right name turns it into something else:

```console runnable
$ touch fruits2; echo fruits[2]; rm fruits2
fruits2

$ a=(one); a+=two; declare -p a
declare -a a=([0]="onetwo")
```

The second line is the other easy slip: `+=` without `( )` appends to the string in element 0. **`NAME=()`** empties an array, and **`unset NAME`** removes it.

## Every element: "${a[@]}"

`"${NAME[@]}"`, in double quotes, gives every element as one word, the same as `"$@"` for a script's arguments in [[scripting-basics]]. `"${NAME[*]}"` joins them into one word, with the first character of `IFS`, a space unless you change it, between them. Without the quotes, either one is split at spaces and globbed again:

```console runnable
$ fruits=(apple "star fruit" cherry)

$ printf '[%s]\n' "${fruits[@]}"
[apple]
[star fruit]
[cherry]

$ printf '[%s]\n' "${fruits[*]}"
[apple star fruit cherry]

$ printf '[%s]\n' ${fruits[@]}
[apple]
[star]
[fruit]
[cherry]

$ (IFS=,; echo "${fruits[*]}")
apple,star fruit,cherry
```

The `( )` around the last line ran it in a subshell, so `IFS` is back to normal after it. ShellCheck reports an unquoted `${fruits[@]}` as SC2068.

**`"${NAME[@]:START:COUNT}"`** is a slice: COUNT elements from START, or all of them to the end with no `:COUNT`. The parameter expansions from [[scripting-basics]] work on every element at once:

```console runnable
$ printf '[%s]\n' "${fruits[@]:1}"
[star fruit]
[cherry]

$ echo "${fruits[@]:0:2}"
apple star fruit

$ printf '%s\n' "${fruits[@]^}" "${files[@]%.txt}"
Apple
Star fruit
Cherry
jan report
feb
```

### Looping over an array

`for` over `"${NAME[@]}"` gives each value. `for` over `"${!NAME[@]}"` gives each index, which reaches the value too:

```console runnable
$ for f in "${fruits[@]}"; do echo "I like $f"; done
I like apple
I like star fruit
I like cherry

$ for i in "${!fruits[@]}"; do echo "$i: ${fruits[i]}"; done
0: apple
1: star fruit
2: cherry
```

The index of an indexed array is arithmetic, as in `$(( ))`, so `${fruits[i]}` needs no `$` before `i`, and `${fruits[i+1]}` is the next one. `for (( i = 0; i < ${#fruits[@]}; i++ ))` works too, but only for an array with no gaps; `"${!fruits[@]}"` works for any.

## Building a list

A glob in `( )` makes an array of the names it matches, sorted. A glob that matches nothing stays as it is, as the loops in [[scripting-basics]] showed, unless `nullglob` is on:

```console runnable
$ reports=(*.txt); echo "${#reports[@]}: ${reports[*]}"
2: feb.txt jan report.txt

$ logs=(*.log); echo "${#logs[@]}: ${logs[0]}"
1: *.log

$ shopt -s nullglob; logs=(*.log); echo "${#logs[@]}"; shopt -u nullglob
0
```

An array is also the way to build up a command's arguments, a few at a time, and then run it. A string will not do it: an argument with a space in it cannot be told apart from two. This script adds `-i` to `grep`'s options only when it is asked to:

```sh runnable
echo "Sales were up" > "jan report.txt"
echo "sales were flat" > feb.txt
cat > search.sh <<'EOF'
#!/bin/bash
# search.sh [-i] WORD: lists the .txt files here that contain WORD; -i ignores case
opts=(-l)
if [ "$1" = -i ]; then
  opts+=(-i)
  shift
fi
files=(*.txt)
echo "running: grep ${opts[*]} -- $1 ${files[*]}"
grep "${opts[@]}" -- "$1" "${files[@]}"
EOF
chmod +x search.sh
```

```console runnable
$ ./search.sh sales
running: grep -l -- sales feb.txt jan report.txt
feb.txt

$ ./search.sh -i sales
running: grep -l -i -- sales feb.txt jan report.txt
feb.txt
jan report.txt
```

`grep` got `jan report.txt` as one argument, as the second run shows. The `running:` line, made with `[*]`, is only for people to read: it cannot show where one name ends.

`array+=(…)` in a loop adds an element at a time, `big=(); for f in *.txt; do [ -s "$f" ] && big+=("$f"); done` for the files that are not empty. A function gets an array's elements as its arguments, `f "${files[@]}"`. To change the caller's array, **`local -n NAME=$1`** makes `NAME` a *nameref*, another name for the variable whose name is in `$1`:

```console runnable
$ push() { local -n list=$1; shift; list+=("$@"); }

$ todo=(); push todo "buy milk" "call bo"; declare -p todo
declare -a todo=([0]="buy milk" [1]="call bo")
```

## Associative arrays

An **associative array** maps strings to strings: its indices, called keys, are names, not numbers. **`declare -A NAME`** makes one, and it has to come first. `${NAME[KEY]}` reads a value, `${!NAME[@]}` lists the keys, and `"${NAME[@]}"` the values:

```console runnable
$ declare -A age=([ana]=31 [bo]=27)

$ age[cy]=40; age["dee dee"]=35

$ echo "${age[bo]} ${age[dee dee]}; ${#age[@]} keys"
27 35; 4 keys

$ for k in "${!age[@]}"; do echo "$k is ${age[$k]}"; done
ana is 31
dee dee is 35
cy is 40
bo is 27

$ for k in "${!age[@]}"; do echo "$k is ${age[$k]}"; done | sort
ana is 31
bo is 27
cy is 40
dee dee is 35
```

The keys come out in Bash's own order, which is not the order they went in. Pipe the loop into `sort` when the order matters. A key with a space in it is quoted when it is set, `age["dee dee"]=35`, since an assignment is one word.

**`[[ -v NAME[KEY] ]]`** tests whether a key is there, which an empty value cannot tell you. `${NAME[KEY]:-TEXT}` gives TEXT for a key that is missing or empty, and `unset 'NAME[KEY]'` removes one:

```console runnable
$ [[ -v age[bo] ]] && echo "bo is there"; [[ -v age[zed] ]] || echo "no zed"
bo is there
no zed

$ echo "zed is ${age[zed]:-unknown}"; unset 'age[bo]'; echo "${#age[@]} keys"
zed is unknown
3 keys
```

Without `declare -A`, the same lines make an indexed array, and say nothing. The index is arithmetic, a name in it is a variable, and an unset variable is 0, so every name is element 0:

```console runnable
$ colour[ana]=red; colour[bo]=blue; declare -p colour
declare -a colour=([0]="blue")

$ declare -A colour
bash: declare: colour: cannot convert indexed to associative array

$ unset colour; declare -A colour; colour[ana]=red; colour[bo]=blue; declare -p colour
declare -A colour=([ana]="red" [bo]="blue" )
```

Inside a function, `declare -A` makes a local array, the same as `local`. `declare -gA` makes one for the whole script.

### Counting with one

Counting things is the classic use: one key per thing, and the count as its value. This log has a name and a page on each line:

```sh runnable
cat > visits.txt <<'EOF'
ana /home
bo /shop
ana /shop
cy /home
ana /about
bo /home
EOF
cat > count.sh <<'EOF'
#!/bin/bash
# count.sh FILE: how many visits each name made, most first
declare -A n
while read -r name _; do
  n[$name]=$(( ${n[$name]:-0} + 1 ))
done < "$1"
for name in "${!n[@]}"; do
  echo "${n[$name]} $name"
done | sort -k1,1nr -k2,2
EOF
chmod +x count.sh
```

```console runnable
$ ./count.sh visits.txt
3 ana
2 bo
1 cy
```

- `read -r name _` puts the first word in `name` and the rest of the line in `_`, a name for what the script does not use.
- `${n[$name]:-0}` is 0 the first time a name is seen, so the sum always has a number.
- `sort -k1,1nr -k2,2`, from [[text-processing]], sorts by the count, biggest first, and by the name where the counts are the same.

## mapfile

**`mapfile -t NAME < FILE`** reads every line of a file into an indexed array, one line per element, and **`-t`** takes the newline off each. It keeps every line as it is, spaces at the start, backslashes and empty lines with them. **`readarray`** is another name for the same command:

```console runnable
$ printf '%s\n' "first line" "  indented" "" 'back\slash' > lines.txt

$ mapfile -t lines < lines.txt; echo "${#lines[@]} lines"; printf '[%s]\n' "${lines[@]}"
4 lines
[first line]
[  indented]
[]
[back\slash]

$ mapfile lines < lines.txt; declare -p lines
declare -a lines=([0]=$'first line\n' [1]=$'  indented\n' [2]=$'\n' [3]=$'back\\slash\n')
```

Without `-t`, each element ends in its newline, as `$'…\n'` in `declare -p` shows. **`-s N`** skips the first N lines, a header line for one, and **`-n N`** reads at most N:

```console runnable
$ mapfile -t -s 1 -n 2 some < visits.txt; printf '%s\n' "${some[@]}"
bo /shop
ana /shop
```

A command's output goes in with process substitution, `< <(COMMAND)`, from [[text-processing]]. A pipe into `mapfile` does not work: each part of a pipeline runs in a subshell of its own, and the array is filled there and lost:

```console runnable
$ mapfile -t found < <(find . -name '*.txt' | sort); printf '%s\n' "${found[@]}"
./feb.txt
./jan report.txt
./lines.txt
./visits.txt

$ printf '%s\n' a b c | mapfile -t got; echo "${#got[@]}"
0
```

A file name can hold any character but `/` and the zero byte, even a newline. `find -print0` ends each name with a zero byte, and **`mapfile -d ''`** splits on it, which is safe for every name:

```console runnable
$ mapfile -d '' -t found < <(find . -name '*.txt' -print0); echo "${#found[@]} files"
4 files
```

`words=($line)` looks like a way to split a string into an array, and it is not one: the words are split and then globbed, so a `*` in the string turns into the folder's file names. ShellCheck reports it as SC2206. `read -a`, in the next lesson, splits a string with no globbing:

```console runnable
$ line="a * b"; words=($line); echo "${#words[@]} words"; printf '[%s]\n' "${words[@]}"
8 words
[a]
[count.sh]
[feb.txt]
[jan report.txt]
[lines.txt]
[search.sh]
[visits.txt]
[b]
```

## Arrays are Bash's

POSIX `sh` has no arrays, and dash, which runs `#!/bin/sh` scripts, will not read the syntax. The one list `sh` has is the script's arguments, which **`set --`** replaces:

```console runnable
$ dash -c 'a=(1 2); echo ok'
dash: 1: Syntax error: "(" unexpected

$ dash -c 'set -- "jan report.txt" feb.txt; for f in "$@"; do echo "[$f]"; done'
[jan report.txt]
[feb.txt]
```

## The commands

| Command | Does |
|---|---|
| `a=(x "y z")`, `a=()` | makes an indexed array, or empties one |
| `${a[N]}`, `${a[-1]}` | element N, the last element |
| `${#a[@]}`, `${#a[N]}` | the number of elements, the length of one |
| `${!a[@]}` | the indices, or an associative array's keys |
| `a[N]=v`, `a+=(x y)` | sets one element, appends |
| `unset 'a[N]'`, `unset a` | removes an element, the whole array |
| `"${a[@]}"`, `"${a[*]}"` | every element as its own word; all of them joined in one |
| `"${a[@]:S:N}"` | N elements from S |
| `declare -p a` | shows an array with its indices |
| `declare -A m`, `m[k]=v` | makes an associative array, sets a key |
| `[[ -v m[k] ]]` | is key k there |
| `local -n ref=$1` | another name for the caller's variable |
| `mapfile -t a < FILE` | the file's lines into `a`; `-s N` skips, `-n N` limits, `-d ''` splits on zero bytes |
| `mapfile -t a < <(CMD)` | a command's lines into `a`, in this shell |

```quiz
id: ar-at-star
question: "a=(\"x y\" z). How many arguments does printf get from  printf '%s\\n' \"${a[*]}\" ?"
options:
  - "3"
  - "2"
  - text: "1"
    correct: true
  - "0"
explanation: "\"${a[*]}\" joins every element, with a space between, into one word: x y z. \"${a[@]}\" would give 2, and ${a[@]} unquoted would give 3."
```

```quiz
id: ar-gaps
question: "a=(p q r); unset 'a[1]'; a+=(s). What are a's indices?"
options:
  - "0 1 2"
  - text: "0 2 3"
    correct: true
  - "0 1 3"
  - "0 2"
explanation: "unset removes element 1 and leaves the others where they are. += appends after the highest index, 2, so s is at 3."
```

```quiz
id: ar-declare
question: "Without any declare first, a script runs  ip[web]=10.0.0.5; ip[db]=10.0.0.6; echo \"${ip[web]}\" . What does it print?"
options:
  - "10.0.0.5"
  - "Nothing, and an error"
  - text: "10.0.0.6"
    correct: true
  - "web"
explanation: "Without declare -A, ip is an indexed array. web and db are unset variable names in an arithmetic index, so both are 0, and the second assignment replaced the first."
```

```quiz
id: ar-pipe
question: "ls | mapfile -t names; echo \"${#names[@]}\" prints 0 in a folder with files in it. Why?"
options:
  - "mapfile needs -d ''"
  - text: "mapfile ran in the pipeline's subshell, and the array went with it"
    correct: true
  - "ls prints nothing into a pipe"
  - "-t removed every line"
explanation: "Every part of a pipeline runs in a subshell. mapfile -t names < <(ls) runs mapfile in this shell, so the array is still there after it."
```

```quiz
id: ar-key
question: "In an associative array, a key's value can be empty. Which tells you whether the key is there?"
options:
  - "[ -n \"${m[k]}\" ]"
  - "${m[k]:-missing}"
  - text: "[[ -v m[k] ]]"
    correct: true
  - "(( ${#m[k]} ))"
explanation: "-v tests whether the variable, here one key of the array, is set at all. The other three treat an empty value the same as a missing key."
```

```mistakes
- **`$a[1]` without braces.** It is `$a`, element 0, followed by the text `[1]`. Write `${a[1]}`.
- **`${a[@]}` without quotes.** Every element is split at spaces and globbed again. Write `"${a[@]}"`.
- **`a+=x` to append.** It adds to the string in element 0. Write `a+=(x)`.
- **`unset a[1]` without quotes.** It is a glob, and a file named `a1` changes what is unset. Write `unset 'a[1]'`.
- **A name as an index without `declare -A`.** Every name is 0 in an indexed array. Declare associative arrays first.
- **Expecting keys in the order they went in.** Bash keeps its own order. Sort the output when order matters.
- **`cmd | mapfile -t a`.** The array is filled in a subshell and lost. Write `mapfile -t a < <(cmd)`.
- **`a=($string)` to split.** It globs too. Use `read -ra a <<< "$string"`, or `mapfile` for lines.
- **Arrays in a `#!/bin/sh` script.** dash stops with a syntax error. Use Bash, or `set --` and `"$@"`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-in-depth/arrays`.

```task
id: ar-reverse
title: Lines, last first
goal: |
  Write `~/lab/scripting-in-depth/arrays/reverse.sh`, an executable Bash script. `reverse.sh FILE` prints FILE's lines with the last one first, each one exactly as it is in the file: spaces at its start, backslashes, empty lines, and a line such as `-n` too. After them it prints `N lines`, where N is the number of lines in FILE, counting a last line that has no newline at its end. An empty file prints only `0 lines`.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/arrays
  cd /home/learner/lab/scripting-in-depth/arrays && rm -f reverse.sh
hints:
  - '`mapfile -t lines < "$1"` reads every line, a last one with no newline included.'
  - '`for (( i = ${#lines[@]} - 1; i >= 0; i-- ))` walks the indices down from the last.'
  - '`printf ''%s\n'' "${lines[i]}"` prints a line exactly; `echo` would take a line `-n` for its option.'
checks:
  - name: every kind of line comes back as it was, last first
    run: |-
      cd /tmp && printf '%s\n' one "  two" "" 'th\ree' -n "last line" > /tmp/ar-rev.txt && /home/learner/lab/scripting-in-depth/arrays/reverse.sh /tmp/ar-rev.txt | sed 's/^/|/'; rm -f /tmp/ar-rev.txt
    expect: |
      |last line
      |-n
      |th\ree
      |
      |  two
      |one
      |6 lines
  - name: a last line with no newline is a line
    run: |-
      cd /tmp && printf 'a\nb' > /tmp/ar-rev.txt && /home/learner/lab/scripting-in-depth/arrays/reverse.sh /tmp/ar-rev.txt; rm -f /tmp/ar-rev.txt
    expect: |
      b
      a
      2 lines
  - name: an empty file, with a space in its name
    run: |-
      cd /tmp && : > "/tmp/ar rev.txt" && /home/learner/lab/scripting-in-depth/arrays/reverse.sh "/tmp/ar rev.txt" 2>&1; rm -f "/tmp/ar rev.txt"
    expect: 0 lines
solution: |
  cd ~/lab/scripting-in-depth/arrays
  cat > reverse.sh <<'EOF'
  #!/bin/bash
  # reverse.sh FILE: FILE's lines, last first, then how many there were
  mapfile -t lines < "$1"
  for (( i = ${#lines[@]} - 1; i >= 0; i-- )); do
    printf '%s\n' "${lines[i]}"
  done
  echo "${#lines[@]} lines"
  EOF
  chmod +x reverse.sh
  printf '%s\n' one two three > three.txt
  ./reverse.sh three.txt
```

```task
id: ar-tally
title: A tally of votes
goal: |
  Write `~/lab/scripting-in-depth/arrays/tally.sh`, an executable Bash script. `tally.sh FILE` reads a file with one vote on each line: a name, then, after a space, anything at all, or nothing. Names have no spaces in them. It prints each name once, as `NAME N`, where N is the number of lines with that name. The name with the most votes comes first, and names with the same number of votes come in alphabetical order.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/arrays
  cd /home/learner/lab/scripting-in-depth/arrays && rm -f tally.sh
hints:
  - '`declare -A votes` first; without it, every name is element 0.'
  - '`while read -r name _; do votes[$name]=$(( ${votes[$name]:-0} + 1 )); done < "$1"` counts them.'
  - 'Print `"$name ${votes[$name]}"` for each key and pipe the loop into `sort -k2,2nr -k1,1`.'
checks:
  - name: each name and its votes, most first
    run: |-
      cd /tmp && printf '%s\n' "bo yes" "ana yes" "cy no" "bo no" "ana maybe" "ana yes" > /tmp/ar-votes.txt && /home/learner/lab/scripting-in-depth/arrays/tally.sh /tmp/ar-votes.txt 2>&1; rm -f /tmp/ar-votes.txt
    expect: |
      ana 3
      bo 2
      cy 1
  - name: counts past 9 sort as numbers, and ties as names
    run: |-
      cd /tmp && { for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "dee x"; done; for i in 1 2 3 4 5 6 7 8 9; do echo "zed x"; echo "al x"; done; echo "ed x"; } > /tmp/ar-votes.txt && /home/learner/lab/scripting-in-depth/arrays/tally.sh /tmp/ar-votes.txt 2>&1; rm -f /tmp/ar-votes.txt
    expect: |
      dee 12
      al 9
      zed 9
      ed 1
  - name: a line that is only a name, and a file name with a space
    run: |-
      cd /tmp && printf '%s\n' solo "solo again" "x.y z" > "/tmp/ar votes.txt" && /home/learner/lab/scripting-in-depth/arrays/tally.sh "/tmp/ar votes.txt" 2>&1; rm -f "/tmp/ar votes.txt"
    expect: |
      solo 2
      x.y 1
solution: |
  cd ~/lab/scripting-in-depth/arrays
  cat > tally.sh <<'EOF'
  #!/bin/bash
  # tally.sh FILE: each name in FILE and its number of votes, most first
  declare -A votes
  while read -r name _; do
    votes[$name]=$(( ${votes[$name]:-0} + 1 ))
  done < "$1"
  for name in "${!votes[@]}"; do
    echo "$name ${votes[$name]}"
  done | sort -k2,2nr -k1,1
  EOF
  chmod +x tally.sh
  printf '%s\n' "ana yes" "bo no" "ana no" > votes.txt
  ./tally.sh votes.txt
```

```task
id: ar-dups
title: Find the copies
goal: |
  Write `~/lab/scripting-in-depth/arrays/dups.sh`, an executable Bash script. `dups.sh FILE…` looks at the files in the order they are given. For each file whose contents are the same as an earlier file's, it prints `FILE is a copy of FIRST`, where FIRST is the first file given with those contents. It prints nothing for a file that is the first with its contents. File names may have spaces in them, and two files of the same size are not copies unless their contents match.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/arrays
  cd /home/learner/lab/scripting-in-depth/arrays && rm -f dups.sh
  rm -rf /tmp/ar-dups
hints:
  - '`sum=$(sha256sum < "$f")` gives a checksum of the contents alone: reading standard input, `sha256sum` has no file name to print.'
  - '`declare -A first` maps each checksum to the first file that had it.'
  - '`if [[ -v first[$sum] ]]; then echo "$f is a copy of ${first[$sum]}"; else first[$sum]=$f; fi`.'
checks:
  - name: each copy names the first file with its contents
    run: |-
      rm -rf /tmp/ar-dups && mkdir /tmp/ar-dups && cd /tmp/ar-dups && echo x > a.txt && echo x > "b copy.txt" && echo y > c.txt && echo x > d.txt && echo y > e.txt && /home/learner/lab/scripting-in-depth/arrays/dups.sh a.txt "b copy.txt" c.txt d.txt e.txt 2>&1
    expect: |
      b copy.txt is a copy of a.txt
      d.txt is a copy of a.txt
      e.txt is a copy of c.txt
  - name: files that are all different print nothing
    run: |-
      cd /tmp/ar-dups && echo "[$(/home/learner/lab/scripting-in-depth/arrays/dups.sh a.txt c.txt 2>&1)]"
    expect: "[]"
  - name: the first on the command line is the original, and empty files are copies of each other
    run: |-
      cd /tmp/ar-dups && : > e1 && : > "e 2" && /home/learner/lab/scripting-in-depth/arrays/dups.sh d.txt "b copy.txt" a.txt e1 "e 2" 2>&1; cd / && rm -rf /tmp/ar-dups
    expect: |
      b copy.txt is a copy of d.txt
      a.txt is a copy of d.txt
      e 2 is a copy of e1
solution: |
  cd ~/lab/scripting-in-depth/arrays
  cat > dups.sh <<'EOF'
  #!/bin/bash
  # dups.sh FILE...: names each file that is a copy of an earlier one
  declare -A first
  for f in "$@"; do
    sum=$(sha256sum < "$f")
    if [[ -v first[$sum] ]]; then
      echo "$f is a copy of ${first[$sum]}"
    else
      first[$sum]=$f
    fi
  done
  EOF
  chmod +x dups.sh
  echo hi > one.txt; echo hi > two.txt
  ./dups.sh one.txt two.txt
```
