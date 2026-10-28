---
id: options-and-arguments
title: Options and arguments
summary: "A script that takes options should take them the way every other command does: -u and -n 3, run together as -un3, ended by --, with a usage message for the wrong ones. Walk through arguments with shift, and see the one way shift fails. Parse short options with the getopts builtin, OPTARG and OPTIND, and long ones as well with util-linux's getopt and eval set --. Then give the script a usage message on the right stream with the right exit status."
minutes: 45
objectives:
  - Walk through a script's arguments with `shift` and `shift N`, and handle `--`
  - Parse short options with `getopts`, `OPTARG` and `OPTIND`, and report bad ones in a usage message
  - Parse long options with `getopt` and `eval set --`, and choose the exit status for a usage error
sources:
  - title: "Bash Reference Manual: Bourne Shell Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
  - title: "POSIX: Utility Syntax Guidelines"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html
  - title: "getopt(1)"
    url: https://man7.org/linux/man-pages/man1/getopt.1.html
resources:
  - title: "BashFAQ 035: handling command-line options"
    url: https://mywiki.wooledge.org/BashFAQ/035
    kind: article
    note: "A loop by hand, getopts, and getopt, with what each one can and cannot do."
  - title: "util-linux getopt examples"
    url: https://github.com/util-linux/util-linux/blob/master/misc-utils/getopt-example.bash
    kind: reference
    note: "The example script that ships with getopt, for short and long options with and without values."
---

## How commands take options

Every command in this course takes its options the same way, and a script should too. The rules, which POSIX writes down for its utilities, are these:

- An option is a `-` and one letter: `-u`. Options with no value can go together, so `-u -v` is `-uv`.
- An option that takes a value gets it as the next word, `-n 3`, or joined on, `-n3`, so `-un3` is `-u -n 3`.
- Options come before the other arguments, the operands. `--` ends the options, and every word after it is an operand, even one that starts with `-`.
- GNU commands add long options, a word after `--`: `--count 3` or `--count=3`.
- A wrong option gets a short message on standard error, and an exit status of 2:

```console runnable
$ mkdir -p ~/lab/scripting-in-depth/options-and-arguments; cd ~/lab/scripting-in-depth/options-and-arguments

$ ls --nope; echo "status $?"
ls: unrecognized option '--nope'
Try 'ls --help' for more information.
status 2
```

Status 2 for a command used the wrong way is what Bash's builtins, `ls`, `grep` and most of the GNU tools return. 1 means the command ran and the answer is no, or it failed. Some BSD programs use 64, `EX_USAGE` in the C header `sysexits.h`.

## Walking through the arguments: shift

**`shift`** drops `$1`, and every other argument moves down one: `$2` becomes `$1`, and `$#` goes down by one. **`shift N`** drops N. A loop that looks at `$1` and shifts it off walks through every argument, as [[scripting-basics]] showed. `shift N` with fewer than N arguments left does nothing at all, and returns 1:

```console runnable
$ set -- a "b c" d; shift; echo "$# left: $*"
2 left: b c d

$ set -- a; shift 2; echo "status $?, $# left: $*"
status 1, 1 left: a
```

`set -- WORDS` sets the shell's own arguments, to try `shift` at the prompt. A loop that takes two at a time with `shift 2` never ends on an odd one out, since nothing is shifted, so test `$#` first.

A loop by hand with `case` handles simple options, long ones too. Here `-n` takes the next word as its value, and `--count=N` is cut apart with `${1#*=}`:

```sh runnable
cat > hand.sh <<'EOF'
#!/bin/bash
# hand.sh [-u] [-n COUNT] NAME...: options read by hand, then the names that are left
upper=no count=1
while [ $# -gt 0 ]; do
  case $1 in
    -u | --upper) upper=yes ;;
    -n | --count) count=$2; shift ;;
    --count=*) count=${1#*=} ;;
    --) shift; break ;;
    -*) echo "hand.sh: no option $1" >&2; exit 2 ;;
    *) break ;;
  esac
  shift
done
echo "upper=$upper count=$count names: $*"
EOF
chmod +x hand.sh
```

```console runnable
$ ./hand.sh --count=2 -u ana bo
upper=yes count=2 names: ana bo

$ ./hand.sh -n 3 -- -u; ./hand.sh -un3 ana
upper=no count=3 names: -u
hand.sh: no option -un3
```

`-un3` is a fair way to write `-u -n 3`, and the loop does not know it. That, and `-n` at the very end with no value after it, is what `getopts` handles for you.

## getopts

**`getopts OPTSTRING NAME`** is a Bash builtin, and a POSIX one, so dash has it too. Each time it runs, it reads the next option from the arguments, puts its letter in NAME, and returns 0; at the end of the options it returns 1. That makes it the test of a `while` loop:

- OPTSTRING lists the letters. A letter followed by `:` takes a value, which getopts puts in **`OPTARG`**.
- **`OPTIND`** is the index of the next argument to read, 1 to start with. After the loop, `shift $(( OPTIND - 1 ))` drops the options, and the operands are left in `"$@"`.
- getopts stops at the first word that is not an option, or at `--`.

A function shows it at work, at the prompt:

```console runnable
$ g() { while getopts "un:" opt; do echo "[$opt] [$OPTARG]"; done; echo "OPTIND is $OPTIND"; }

$ g -u -n 3 file
[u] []
[n] [3]
OPTIND is 4

$ g -u
OPTIND is 2
```

The first call read `-u`, then `-n` and its value `3`, and stopped at `file`, the fourth argument. The second call found nothing: `OPTIND` was still 4 from the first, and that is past `-u`. `OPTIND` belongs to the whole shell, so a function that uses getopts starts with `local OPTIND`, or sets `OPTIND=1`.

With a wrong option, getopts prints a message of its own and sets NAME to `?`. With a value missing, it does the same. The message starts with `$0`, which in a script is the script's name, and at the prompt is the shell's, `/usr/bin/bash` in this terminal:

```console runnable
$ OPTIND=1; g -x -n
/usr/bin/bash: illegal option -- x
[?] []
/usr/bin/bash: option requires an argument -- n
[?] []
OPTIND is 3
```

A `:` at the start of OPTSTRING turns those messages off, so the script can write its own. Then a wrong option sets NAME to `?` and `OPTARG` to the letter, and a missing value sets NAME to `:` and `OPTARG` to the option's letter. This script uses that, and a `usage` function, for a message that names the script with `${0##*/}`, its name without the folders:

```sh runnable
cat > greet.sh <<'EOF'
#!/bin/bash
# greet.sh [-u] [-n COUNT] NAME...: says hello to each NAME, COUNT times; -u in capitals
usage() {
  echo "usage: ${0##*/} [-u] [-n COUNT] NAME..."
}
upper='' count=1
while getopts ":un:h" opt; do
  case $opt in
    u) upper=1 ;;
    n) count=$OPTARG ;;
    h) usage; exit 0 ;;
    :) echo "${0##*/}: -$OPTARG needs a value" >&2; usage >&2; exit 2 ;;
    \?) echo "${0##*/}: no option -$OPTARG" >&2; usage >&2; exit 2 ;;
  esac
done
shift $(( OPTIND - 1 ))
[[ $count =~ ^[0-9]+$ ]] || { echo "${0##*/}: -n takes a number, not $count" >&2; exit 2; }
[ $# -gt 0 ] || { usage >&2; exit 2; }
for name in "$@"; do
  for (( i = 0; i < count; i++ )); do
    line="Hello, $name"
    [ -n "$upper" ] && line=${line^^}
    echo "$line"
  done
done
EOF
chmod +x greet.sh
```

```console runnable
$ ./greet.sh ana bo
Hello, ana
Hello, bo

$ ./greet.sh -u -n 2 ana
HELLO, ANA
HELLO, ANA

$ ./greet.sh -un2 "bo cy"
HELLO, BO CY
HELLO, BO CY
```

`-un2` came apart into `-u`, then `-n` with `2` joined on. The wrong ways to call it get a message and the usage line on standard error, and status 2. `-h` asks for the usage, so it goes to standard output with status 0:

```console runnable
$ ./greet.sh -x ana; echo "status $?"
greet.sh: no option -x
usage: greet.sh [-u] [-n COUNT] NAME...
status 2

$ ./greet.sh -n; echo "status $?"
greet.sh: -n needs a value
usage: greet.sh [-u] [-n COUNT] NAME...
status 2

$ ./greet.sh -n two ana; ./greet.sh; echo "status $?"
greet.sh: -n takes a number, not two
usage: greet.sh [-u] [-n COUNT] NAME...
status 2

$ ./greet.sh -h; echo "status $?"
usage: greet.sh [-u] [-n COUNT] NAME...
status 0
```

getopts stops at the first operand, so an option after a name is a name, and `--` makes `-u` one too:

```console runnable
$ ./greet.sh ana -u
Hello, ana
Hello, -u

$ ./greet.sh -- -u
Hello, -u
```

`\?` in the `case` has its backslash because `?` alone is a pattern for any one character, and would match every option. getopts knows no long options. It reads `--upper` as `-` and then the letters `-`, `u`, `p`, …, and the first of them, `-`, is not an option:

```console runnable
$ ./greet.sh --upper ana; echo "status $?"
greet.sh: no option --
usage: greet.sh [-u] [-n COUNT] NAME...
status 2
```

## getopt, for long options

**`getopt`**, from the util-linux package, is a program, not a builtin. It reads the options the way GNU commands do, and prints them back in order, each one as a word of its own, quoted for the shell to read again:

- **`-o LETTERS`** lists the short options, with `:` after those that take a value, as getopts does.
- **`--long NAMES`** lists the long ones, with commas between, and `:` after those that take a value.
- **`-n NAME`** is the name for its error messages. The script's arguments come last, after `--`.

```console runnable
$ getopt -o un: --long upper,count: -- -un2 --count=3 ana "b c"
 -u -n '2' --count '3' -- 'ana' 'b c'

$ getopt -o u --long upper -- ana --up
 --upper -- 'ana'

$ getopt -o u -- -x ana; echo "status $?"
getopt: invalid option -- 'x'
 -- 'ana'
status 1
```

- `-un2` became `-u -n '2'`, and `--count=3` became `--count '3'`: every value is a word of its own after its option.
- `--` comes after the options, and the operands after it. getopt moves an option that came after an operand, `--up` after `ana`, to the front, as GNU commands accept options anywhere.
- `--up` is short for `--upper`: a long option can be cut short as long as only one name starts that way.
- A wrong option gets a message on standard error, and status 1.

`getopt -T` returns 4 for this version, and something else for the old getopt that some other systems still have, which cannot handle spaces or long options. The script reads getopt's output back into its arguments with **`eval set -- "$args"`**: `eval` reads the quoted text as shell words, so `'b c'` is one word again, and `set --` makes those words the arguments. Then a loop with `shift` walks through them, and `--` marks the end:

```sh runnable
cat > greet2.sh <<'EOF'
#!/bin/bash
# greet2.sh [-u|--upper] [-n|--count COUNT] NAME...: greet.sh, with long options too
usage() {
  echo "usage: ${0##*/} [-u|--upper] [-n|--count COUNT] NAME..."
}
args=$(getopt -o un:h --long upper,count:,help -n "${0##*/}" -- "$@") || { usage >&2; exit 2; }
eval set -- "$args"
upper='' count=1
while true; do
  case $1 in
    -u | --upper) upper=1; shift ;;
    -n | --count) count=$2; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    --) shift; break ;;
  esac
done
[ $# -gt 0 ] || { usage >&2; exit 2; }
for name in "$@"; do
  for (( i = 0; i < count; i++ )); do
    line="Hello, $name"
    [ -n "$upper" ] && line=${line^^}
    echo "$line"
  done
done
EOF
chmod +x greet2.sh
```

```console runnable
$ ./greet2.sh --count=2 ana --upper
HELLO, ANA
HELLO, ANA

$ ./greet2.sh --colour ana; echo "status $?"
greet2.sh: unrecognized option '--colour'
usage: greet2.sh [-u|--upper] [-n|--count COUNT] NAME...
status 2

$ ./greet2.sh --count; echo "status $?"
greet2.sh: option '--count' requires an argument
usage: greet2.sh [-u|--upper] [-n|--count COUNT] NAME...
status 2
```

The `case` needs no branch for wrong options: getopt has already refused them, and the `|| { usage >&2; exit 2; }` after it ended the script. A `+` at the start of `-o`'s letters, or `POSIXLY_CORRECT` in the environment, makes getopt stop at the first operand, the way getopts does.

## Which one

- **getopts** is in every shell, `sh` too, and handles short options with all their forms. It is the one for a portable script.
- **getopt** handles long options as well, and options after the operands, but it is Linux's util-linux program: macOS and the BSDs have an older getopt with neither.
- **A loop by hand** is enough for a script with one or two options, and the only way to long options in plain `sh`.

## The commands

| Command | Does |
|---|---|
| `shift`, `shift N` | drops the first argument, or N of them; fails and drops none if fewer are left |
| `set -- WORDS` | sets the shell's arguments |
| `getopts "ab:" opt` | the next option's letter into `opt`, a value into `OPTARG`; 1 at the end |
| `getopts ":ab:" opt` | the same, silent: `?` for a wrong option, `:` for a missing value |
| `shift $(( OPTIND - 1 ))` | drops the options getopts read |
| `local OPTIND` | getopts in a function, starting over each call |
| `getopt -o ab: --long all,base: -n NAME -- "$@"` | the options, each one a word, quoted, then `--` and the operands |
| `eval set -- "$args"` | makes getopt's output the arguments |
| `getopt -T` | 4 for util-linux's getopt |
| `${0##*/}` | the script's name, without its folders |

```quiz
id: oa-optstring
question: "Which getopts OPTSTRING takes -v, and -o with a value, and lets the script write its own error messages?"
options:
  - "\"vo:\""
  - text: "\":vo:\""
    correct: true
  - "\"v:o\""
  - "\":v:o\""
explanation: "A : after a letter means it takes a value, and a : at the start turns getopts' own messages off. \"v:o\" would make -v take the value instead."
```

```quiz
id: oa-optind
question: "After  while getopts \"un:\" opt; do …; done  read  -u -n 5 a.txt b.txt , what is OPTIND, and what does shift $(( OPTIND - 1 )) leave?"
options:
  - "3, and -n 5 a.txt b.txt"
  - "2, and a.txt b.txt"
  - text: "4, and a.txt b.txt"
    correct: true
  - "5, and b.txt"
explanation: "OPTIND is the index of the next argument to read: a.txt is the fourth. shift 3 drops -u, -n and 5."
```

```quiz
id: oa-shift2
question: "A loop runs  while [ $# -gt 0 ]; do echo \"$1=$2\"; shift 2; done  with the arguments a 1 b . What happens?"
options:
  - "It prints a=1 and b=, then ends"
  - "It prints a=1 and stops with an error"
  - text: "It prints a=1, then b= for ever"
    correct: true
  - "It prints nothing"
explanation: "With one argument left, shift 2 fails and shifts nothing, so $# stays 1 and the loop never ends. Test [ $# -ge 2 ] first."
```

```quiz
id: oa-getopt-eval
question: "Why does a script write  eval set -- \"$args\"  after  args=$(getopt …) , and not  set -- $args ?"
options:
  - "set cannot take more than nine words"
  - text: "getopt quotes each word, and only eval reads the quotes, so a value with a space stays one argument"
    correct: true
  - "eval checks the options for errors"
  - "set -- would run the options as commands"
explanation: "getopt prints 'b c' with its quotes. Unquoted $args is split at the space and keeps the quote characters; eval reads the text as shell words."
```

```quiz
id: oa-usage
question: "A script is called with an option it does not know. What should it do?"
options:
  - "Print the usage on standard output and exit 0"
  - "Ignore the option and go on"
  - text: "Print a message and the usage on standard error, and exit with status 2"
    correct: true
  - "Print the usage on standard error and exit 0"
explanation: "A usage error is an error: standard error, and status 2, as Bash's builtins and the GNU tools use. Only -h, where the usage was asked for, prints it on standard output with status 0."
```

```mistakes
- **`shift 2` with one argument left.** It fails and shifts nothing, and a loop runs for ever. Test `$#` first.
- **Forgetting `shift $(( OPTIND - 1 ))`.** `"$@"` still starts with the options.
- **getopts in a function without `local OPTIND`.** The second call starts where the first stopped, and finds nothing.
- **`?)` in the `case` without its backslash.** `?` matches any one letter, so every option lands there. Write `\?)`.
- **`set -- $(getopt …)` without `eval`.** Values with spaces split, and keep their quotes. Write `args=$(getopt …) || exit 2` and `eval set -- "$args"`.
- **Not checking getopt's status.** With a wrong option it prints a message, and the script goes on. End the line with `|| { usage >&2; exit 2; }`.
- **The usage on standard output for a wrong option, or status 0.** Errors go to standard error, with status 2.
- **getopt in a script for macOS or the BSDs.** Their getopt has no long options. Use getopts there.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-in-depth/options-and-arguments`.

```task
id: oa-rep
title: Short options with getopts
goal: |
  Write `~/lab/scripting-in-depth/options-and-arguments/rep.sh`, an executable Bash script. `rep.sh [-n COUNT] [-s SEP] WORD` prints WORD COUNT times on one line, with SEP between them. COUNT is 2 and SEP is a space unless they are given.

  - The options take every form: `-n 3`, `-n3`, `-s, -n3`, and `--` before a WORD that starts with `-`.
  - `-h` prints `usage: rep.sh [-n COUNT] [-s SEP] WORD` on standard output, and ends with status 0.
  - A wrong option, a missing value, a COUNT that is not a whole number, no WORD, or more than one: it prints that same usage line on standard error, and ends with status 2.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/options-and-arguments
  cd /home/learner/lab/scripting-in-depth/options-and-arguments && rm -f rep.sh
hints:
  - '`while getopts ":n:s:h" opt; do case $opt in n) count=$OPTARG ;; … esac; done`, then `shift $(( OPTIND - 1 ))`.'
  - 'With the `:` in front, a wrong option is `\?)` and a missing value `:)`; both print the usage with `>&2` and `exit 2`.'
  - 'After the shift, `[ $# -eq 1 ]` checks for exactly one WORD; build the line in a loop with `${line:+$sep}`.'
checks:
  - name: the defaults, and the options in every form
    run: |-
      cd /home/learner/lab/scripting-in-depth/options-and-arguments && ./rep.sh ab && ./rep.sh -n 3 ab && ./rep.sh -n4 -s, x && ./rep.sh -s ' - ' -n1 "a b" && ./rep.sh -s: -n 2 -- -n && echo "[$(./rep.sh -n 0 x)]"
    expect: |
      ab ab
      ab ab ab
      x,x,x,x
      a b
      -n:-n
      []
  - name: -h prints the usage on standard output, with status 0
    run: cd /home/learner/lab/scripting-in-depth/options-and-arguments && ./rep.sh -h 2>/dev/null; echo "status $?"
    expect: |
      usage: rep.sh [-n COUNT] [-s SEP] WORD
      status 0
  - name: every wrong call gets the usage on standard error, and status 2
    run: |-
      cd /home/learner/lab/scripting-in-depth/options-and-arguments && for args in "-x ab" "-n" "-n two ab" "" "ab cd" "ab -n 3"; do ./rep.sh $args 2>&1 >/dev/null; echo "[$args] status $?"; done
    expect: |
      usage: rep.sh [-n COUNT] [-s SEP] WORD
      [-x ab] status 2
      usage: rep.sh [-n COUNT] [-s SEP] WORD
      [-n] status 2
      usage: rep.sh [-n COUNT] [-s SEP] WORD
      [-n two ab] status 2
      usage: rep.sh [-n COUNT] [-s SEP] WORD
      [] status 2
      usage: rep.sh [-n COUNT] [-s SEP] WORD
      [ab cd] status 2
      usage: rep.sh [-n COUNT] [-s SEP] WORD
      [ab -n 3] status 2
solution: |
  cd ~/lab/scripting-in-depth/options-and-arguments
  cat > rep.sh <<'EOF'
  #!/bin/bash
  # rep.sh [-n COUNT] [-s SEP] WORD: WORD, COUNT times, with SEP between
  usage() {
    echo "usage: rep.sh [-n COUNT] [-s SEP] WORD"
  }
  count=2 sep=" "
  while getopts ":n:s:h" opt; do
    case $opt in
      n) count=$OPTARG ;;
      s) sep=$OPTARG ;;
      h) usage; exit 0 ;;
      *) usage >&2; exit 2 ;;
    esac
  done
  shift $(( OPTIND - 1 ))
  if ! [[ $count =~ ^[0-9]+$ ]] || [ $# -ne 1 ]; then
    usage >&2
    exit 2
  fi
  line=""
  for (( i = 0; i < count; i++ )); do
    line+="${line:+$sep}$1"
  done
  printf '%s\n' "$line"
  EOF
  chmod +x rep.sh
  ./rep.sh -n 3 -s , hi
```

```task
id: oa-tag
title: Long options with getopt
goal: |
  Write `~/lab/scripting-in-depth/options-and-arguments/tag.sh`, an executable Bash script that reads its options with `getopt`. `tag.sh [-u|--upper] [-p|--prefix TEXT] WORD...` prints each WORD on a line of its own, with TEXT in front of it, and in capitals with `-u`. TEXT is empty unless it is given.

  - Long options take both forms, `--prefix TEXT` and `--prefix=TEXT`, and options may come after the words.
  - A WORD or a TEXT may have spaces in it.
  - A wrong option, a missing value, or no WORD at all: it prints `usage: tag.sh [-u] [-p TEXT] WORD...` as the last line on standard error, and ends with status 2.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/options-and-arguments
  cd /home/learner/lab/scripting-in-depth/options-and-arguments && rm -f tag.sh
hints:
  - '`args=$(getopt -o up: --long upper,prefix: -n tag.sh -- "$@") || { usage >&2; exit 2; }` and then `eval set -- "$args"`.'
  - 'A `while true; do case $1 in … --) shift; break ;; esac; done` loop, with `shift 2` after an option that takes a value.'
  - 'Build each line as `line=$prefix$word`, and `${line^^}` for `-u`.'
checks:
  - name: short and long options, in every form and place
    run: |-
      cd /home/learner/lab/scripting-in-depth/options-and-arguments && ./tag.sh ana && ./tag.sh -p "# " ana "bo cy" && ./tag.sh --prefix=x- ana --upper && ./tag.sh -up "> " bo && ./tag.sh cy --prefix "a b " -- --upper
    expect: |
      ana
      # ana
      # bo cy
      X-ANA
      > BO
      a b cy
      a b --upper
  - name: wrong calls end with the usage line on standard error, and status 2
    run: |-
      cd /home/learner/lab/scripting-in-depth/options-and-arguments && for args in "--colour ana" "-x ana" "--prefix" "" "-u"; do ./tag.sh $args 2>&1 >/dev/null | tail -n 1; ./tag.sh $args > /dev/null 2>&1; echo "[$args] status $?"; done
    expect: |
      usage: tag.sh [-u] [-p TEXT] WORD...
      [--colour ana] status 2
      usage: tag.sh [-u] [-p TEXT] WORD...
      [-x ana] status 2
      usage: tag.sh [-u] [-p TEXT] WORD...
      [--prefix] status 2
      usage: tag.sh [-u] [-p TEXT] WORD...
      [] status 2
      usage: tag.sh [-u] [-p TEXT] WORD...
      [-u] status 2
  - name: tag.sh uses getopt
    run: grep -c 'getopt ' /home/learner/lab/scripting-in-depth/options-and-arguments/tag.sh | sed 's/^[1-9][0-9]*$/uses getopt/'
    expect: uses getopt
solution: |
  cd ~/lab/scripting-in-depth/options-and-arguments
  cat > tag.sh <<'EOF'
  #!/bin/bash
  # tag.sh [-u|--upper] [-p|--prefix TEXT] WORD...: each WORD on a line, with TEXT in front
  usage() {
    echo "usage: tag.sh [-u] [-p TEXT] WORD..."
  }
  args=$(getopt -o up: --long upper,prefix: -n tag.sh -- "$@") || { usage >&2; exit 2; }
  eval set -- "$args"
  upper='' prefix=''
  while true; do
    case $1 in
      -u | --upper) upper=1; shift ;;
      -p | --prefix) prefix=$2; shift 2 ;;
      --) shift; break ;;
    esac
  done
  [ $# -gt 0 ] || { usage >&2; exit 2; }
  for word in "$@"; do
    line=$prefix$word
    [ -n "$upper" ] && line=${line^^}
    printf '%s\n' "$line"
  done
  EOF
  chmod +x tag.sh
  ./tag.sh --prefix "* " one two
```

```task
id: oa-pairs
title: Two at a time with shift
goal: |
  Write `~/lab/scripting-in-depth/options-and-arguments/pairs.sh`, an executable Bash script. `pairs.sh KEY VALUE [KEY VALUE]...` prints `KEY=VALUE` for each pair, in order. A VALUE may be empty or have spaces in it. When the last KEY has no VALUE after it, it prints the pairs before it, then `no value for KEY` on standard error, and ends with status 2. With no arguments, it prints nothing, with status 0.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/options-and-arguments
  cd /home/learner/lab/scripting-in-depth/options-and-arguments && rm -f pairs.sh
hints:
  - '`while [ $# -gt 0 ]; do … shift 2; done` walks two at a time.'
  - '`shift 2` with one argument left shifts nothing, so check `[ $# -ge 2 ]` before it.'
  - '`printf ''%s=%s\n'' "$1" "$2"` prints a pair, even an empty VALUE.'
checks:
  - name: pairs in order, with spaces and an empty value
    run: |-
      cd /tmp && timeout 5 /home/learner/lab/scripting-in-depth/options-and-arguments/pairs.sh name "ana maria" city "" age 31 2>&1 | head -n 5; echo "[$(timeout 5 /home/learner/lab/scripting-in-depth/options-and-arguments/pairs.sh)]"
    expect: |
      name=ana maria
      city=
      age=31
      []
  - name: a key with no value ends it, after the pairs before it
    run: |-
      cd /tmp && echo "out:"; timeout 5 /home/learner/lab/scripting-in-depth/options-and-arguments/pairs.sh a 1 b 2>/dev/null | head -n 3; echo "err:"; timeout 5 /home/learner/lab/scripting-in-depth/options-and-arguments/pairs.sh a 1 b 2>&1 >/dev/null | head -n 3; timeout 5 /home/learner/lab/scripting-in-depth/options-and-arguments/pairs.sh a 1 b > /dev/null 2>&1; echo "status $?"
    expect: |
      out:
      a=1
      err:
      no value for b
      status 2
solution: |
  cd ~/lab/scripting-in-depth/options-and-arguments
  cat > pairs.sh <<'EOF'
  #!/bin/bash
  # pairs.sh KEY VALUE...: KEY=VALUE for each pair
  while [ $# -gt 0 ]; do
    if [ $# -lt 2 ]; then
      echo "no value for $1" >&2
      exit 2
    fi
    printf '%s=%s\n' "$1" "$2"
    shift 2
  done
  EOF
  chmod +x pairs.sh
  ./pairs.sh colour blue size 10
```
