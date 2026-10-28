---
id: functions
title: Functions
summary: "A function gives a group of commands a name. It runs in the shell that calls it, with its own $1, $2 and $#. Define one and call it, see it with type and declare -f, and keep its variables to itself with local. End it with return and a status, and hand data back on standard output to $( ), or to Bash 5.3's ${ }, which keeps what the function changed. Then keep functions in a library that scripts read with source or ., found beside the script."
minutes: 45
objectives:
  - Define a function with `name() { …; }`, call it with arguments, and list, show and remove functions with `declare -F`, `type` and `unset -f`
  - Keep a function's variables to itself with `local`, and end it with `return` and a status
  - Hand data back on standard output, read it with `$( )`, and keep a library of functions for scripts to read with `source` or `.`
sources:
  - title: "Bash Reference Manual: Shell Functions"
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Functions.html
  - title: "Bash Reference Manual: Bourne Shell Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
  - title: "Bash Reference Manual: Command Substitution"
    url: https://www.gnu.org/software/bash/manual/html_node/Command-Substitution.html
  - title: "LPIC-1 objective 105.1"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "BashGuide: Functions"
    url: https://mywiki.wooledge.org/BashGuide/CompoundCommands#Functions
    kind: article
    note: "Functions, their arguments and local variables, and how scope works in Bash."
  - title: "ShellCheck SC2155"
    url: https://www.shellcheck.net/wiki/SC2155
    kind: reference
    note: "Why local x=$(command) hides the command's exit status, and how to keep it."
---

## A name for commands

**`NAME() { COMMANDS; }`** defines a function. From then on `NAME` runs like a command, and the words after it are its arguments, in `$1`, `$2`, … and `$#`, the same as a script's:

```console runnable
$ mkdir -p ~/lab/scripting-in-depth/functions; cd ~/lab/scripting-in-depth/functions

$ greet() { echo "Hello, $1"; }

$ greet ana
Hello, ana

$ greet "ana maria" bo
Hello, ana maria
```

The defining line printed nothing and ran nothing: it stored the commands under the name. `{` and `}` are reserved words, so they need a space after `{`, and a `;` or a newline before `}`. `function greet { …; }`, with the keyword and without `()`, is Bash's other way to write the same thing. POSIX `sh` knows only the first, so that is the one to use.

**`type NAME`** says that a name is a function and prints it, as Bash stored it. **`declare -f NAME`** prints only the body, and **`declare -F`** lists the names of every function in the shell:

```console runnable
$ type greet
greet is a function
greet ()
{
    echo "Hello, $1"
}

$ declare -F | wc -l
171

$ declare -F | grep -v ' _'
declare -f dequote
declare -f gawklibpath_append
declare -f gawklibpath_default
declare -f gawklibpath_prepend
declare -f gawkpath_append
declare -f gawkpath_default
declare -f gawkpath_prepend
declare -f greet
declare -f quote
declare -f quote_readline
```

The shell had 170 functions before `greet`. Ubuntu's `~/.bashrc` reads bash-completion, from [[the-command-line]], and its functions are what Tab runs. Most of their names start with `_`, and the `grep -v` left out those, but not `dequote`, `quote` and `quote_readline`. The six `gawk` ones come from `/etc/profile.d/gawk.sh`, which the gawk package installs: a login shell reads `/etc/profile`, which reads every `.sh` file in `/etc/profile.d`, and these functions change the folders gawk searches for its own libraries.

### In a script

A script defines its functions before it calls them, since Bash reads and runs a script a line at a time. A name it has not reached yet is a command it cannot find:

```sh runnable
cat > early.sh <<'EOF'
#!/bin/bash
say_hi
say_hi() { echo "hi"; }
say_hi
EOF
chmod +x early.sh
```

```console runnable
$ ./early.sh
./early.sh: line 2: say_hi: command not found
hi
```

The usual layout puts every function first and the commands that use them at the end, often in a function called `main` that is called last with the script's arguments, `main "$@"`.

## Arguments

Inside a function, `$1`, `$2`, …, `$#`, `"$@"` and `$*` are the function's own arguments. `$0` is still the script's name, and **`FUNCNAME`** is an array with the function's name in its first element. When the function returns, the script's own arguments are back:

```sh runnable
cat > args.sh <<'EOF'
#!/bin/bash
show() {
  echo "${FUNCNAME[0]} got $# arguments: $*"
  echo "  and \$0 is $0"
}
show one "two words"
show
echo "the script got $#: $*"
EOF
chmod +x args.sh
```

```console runnable
$ ./args.sh a b c
show got 2 arguments: one two words
  and $0 is ./args.sh
show got 0 arguments:
  and $0 is ./args.sh
the script got 3: a b c
```

`show` got only what the call gave it, and with no arguments `$#` was 0, whatever the script was given. `"$@"` hands every argument on unchanged, which is how a function wraps a command:

```console runnable
$ lsd() { ls -ld "$@"; }

$ lsd /etc/skel /bin/bash
-rwxr-xr-x 1 root root 1609176 Feb 13  2026 /bin/bash
drwxr-xr-x 2 root root    4096 Sep 27 10:29 /etc/skel
```

`ls` got both names as separate arguments and, as it does, sorted them, so `/bin/bash` came first.

## It runs in this shell

A function runs in the shell that calls it, not in a child, so it can do what a script cannot do for the shell that started it: change the current folder, and set variables there:

```console runnable
$ up() { cd ..; }; pwd; up; pwd
/home/learner/lab/scripting-in-depth/functions
/home/learner/lab/scripting-in-depth

$ cd functions
```

A function whose body is in `( )` in place of `{ }` runs in a subshell, and then nothing it changes outlasts it. A child process gets no functions, the same as it gets no unexported variables. **`export -f NAME`** puts a function in the environment, for a child Bash to read:

```console runnable
$ bash -c 'greet bo'
bash: line 1: greet: command not found

$ export -f greet; bash -c 'greet bo'
Hello, bo
```

### A function before a command

Bash looks a name up in order: aliases first, then functions, then builtins, then the folders in `PATH`, as the command lookup in [[the-command-line]] showed. A function with a command's name runs in its place. **`command NAME`** skips functions and aliases, to reach the real one:

```console runnable
$ mkdir() { command mkdir -pv "$@"; }

$ mkdir a/b
mkdir: created directory 'a'
mkdir: created directory 'a/b'

$ type -a mkdir
mkdir is a function
mkdir ()
{
    command mkdir -pv "$@"
}
mkdir is /usr/bin/mkdir
mkdir is /bin/mkdir

$ unset -f mkdir; type mkdir
mkdir is hashed (/usr/bin/mkdir)
```

Without `command`, the `mkdir` inside would have called the function again, and again, until Bash ran out of room. **`unset -f NAME`** removes a function, and the name means the program once more. An alias is expanded before a function is even defined, so a function cannot take the name of one:

```console runnable
$ ls() { command ls -F "$@"; }
bash: syntax error near unexpected token `('
```

`ls` is an alias in Ubuntu's `~/.bashrc`, and the line became `ls --color=auto() {`. `unalias ls` first, or name the function something else.

## Local variables

A variable set in a function is the shell's variable, the same one the rest of the script sees. **`local NAME=VALUE`** makes a variable that belongs to the function: it starts with the call and is gone when the function returns, and a variable of the same name outside is left as it was:

```console runnable
$ x=outer; set_x() { x=inner; }; set_x; echo "$x"
inner

$ x=outer; keep_x() { local x=inner; echo "inside: $x"; }; keep_x; echo "after: $x"
inside: inner
after: outer
```

A local variable is seen by the functions the function calls, too, while it runs. Bash's scope follows the calls, not the text:

```console runnable
$ show_x() { echo "show_x sees $x"; }; wrap() { local x=wrap; show_x; }

$ wrap; show_x
show_x sees wrap
show_x sees outer

$ local y=1
bash: local: can only be used in a function
```

`declare` and `typeset` inside a function make locals too, and `declare -g` sets the shell's variable from inside one. Every variable a function uses for its own work, loop variables and counters with them, belongs in a `local` line at its top: a function that sets `i` changes the `i` of the script that called it.

### local and a command's status

`local` is a command, and it has a status of its own. On the same line as `$( )`, its status is what `$?` gives afterwards, and the command's is lost:

```console runnable
$ f() { local out=$(false); echo "status $?"; }; f
status 0

$ f() { local out; out=$(false); echo "status $?"; }; f
status 1
```

Declaring first and assigning on a line of its own keeps the status. ShellCheck reports the first form as SC2155.

## The exit status, and return

A function's exit status is the status of the last command it ran, so a function can be a test of its own and go straight into `if`, `&&` and `||`:

```console runnable
$ is_even() { (( $1 % 2 == 0 )); }

$ is_even 4; echo "status $?"; is_even 7; echo "status $?"
status 0
status 1

$ for n in 1 2 3 4; do if is_even "$n"; then echo "$n is even"; fi; done
2 is even
4 is even
```

**`return N`** ends the function at once, with status N, and **`return`** alone ends it with the status of the last command. The status is a number from 0 to 255, and a larger one is taken modulo 256:

```console runnable
$ check() { [ -e "$1" ] || return 3; echo "$1 is there"; }

$ check /etc; echo "status $?"; check /nowhere; echo "status $?"
/etc is there
status 0
status 3

$ r() { return "$1"; }; r 256; echo "$?"; r 300; echo "$?"
0
44

$ r abc; echo "$?"
bash: return: abc: numeric argument required
2
```

`return` ends the function, and **`exit`** ends the whole shell, from wherever it is. In a script that is what a function for fatal errors wants. At the prompt it closes the terminal, so try it in a script:

```sh runnable
cat > bye.sh <<'EOF'
#!/bin/bash
stop() {
  echo "stopping"
  exit 4
}
stop
echo "never printed"
EOF
chmod +x bye.sh
```

```console runnable
$ ./bye.sh; echo "status $?"
stopping
status 4
```

## Handing data back

`return` carries only a status. A function hands back data the way a command does: it prints it, on standard output, and the caller reads it with `$( )`:

```console runnable
$ upper() { echo "${1^^}"; }; name=$(upper ana); echo "name is $name"
name is ANA
```

`$( )` runs the function in a subshell, so whatever it changes there is lost. Bash 5.3 added **`${ COMMANDS; }`**, the same as `$( )` but run in the current shell, and **`${| COMMANDS; }`**, which expands to the value the commands leave in `REPLY`:

```console runnable
$ count=0; bump() { count=$(( count + 1 )); echo "$count"; }

$ got=$(bump); echo "got $got, count is $count"
got 1, count is 0

$ got=${ bump; }; echo "got $got, count is $count"
got 1, count is 1

$ half() { REPLY=$(( $1 / 2 )); }; echo "half of 9 is ${| half 9; }"
half of 9 is 4
```

`$(bump)` printed 1, and `count` stayed 0 in the shell. `${ bump; }` printed 1 and kept the change. `${| … }` gives `REPLY` its own value while the commands run and puts the old one back after, so nothing is printed and nothing outside changes. Both forms are new in Bash 5.3, which Ubuntu 26.04 has; older Bash and `sh` know only `$( )`.

Since the output is the data, anything else the function prints ends up in it too. Messages go to standard error, which `$( )` does not read:

```console runnable
$ size() { echo "checking $1"; wc -c < "$1"; }; n=$(size /etc/skel/.bash_logout); echo "[$n]"
[checking /etc/skel/.bash_logout
220]

$ size() { echo "checking $1" >&2; wc -c < "$1"; }; n=$(size /etc/skel/.bash_logout); echo "[$n]"
checking /etc/skel/.bash_logout
[220]
```

The figure shows the three ways a function and its caller meet: arguments going in, the output and the status coming out, and the variables they share unless one is local:

```figure function-scope
A script, on the left, calls f a b. Into the function go its arguments: inside f, $1 is a, $2 is b and $# is 2, while $0 is still the script's name. Inside, local x=inner makes a new x that lives only while f runs and is seen by the functions f calls; the script's own x keeps the value outer. A variable set without local, count=1 in the figure, is the script's own variable, and the change stays after f returns. Out of the function come two things: what it prints on standard output, which $(f a b) turns into a value such as v=$(f a b), and its exit status, set by return N or by its last command, which the caller reads as $? or with if f a b; then.
```

## A library: source and .

Functions that several scripts use go in a file of their own, a library. **`source FILE`**, or **`. FILE`**, which is the same command under its POSIX name, reads a file and runs its lines in the current shell, so the functions it defines are there afterwards. A library defines functions and runs nothing else, and has no shebang and no execute bit, since it is never run on its own:

```sh runnable
cat > lib.sh <<'EOF'
# lib.sh: functions for the scripts beside it; source it, do not run it
log() {
  echo "[${FUNCNAME[1]}] $*" >&2
}
die() {
  echo "error: $*" >&2
  exit 1
}
EOF
cat > tidy.sh <<'EOF'
#!/bin/bash
# tidy.sh FOLDER: removes the .tmp files in FOLDER
. "$(dirname "$0")/lib.sh"

remove_tmp() {
  local f n=0
  for f in "$1"/*.tmp; do
    [ -e "$f" ] || continue
    rm -- "$f"
    n=$(( n + 1 ))
  done
  log "removed $n files from $1"
}

[ -d "$1" ] || die "not a folder: $1"
remove_tmp "$1"
EOF
chmod +x tidy.sh
mkdir -p junk
touch junk/a.tmp junk/b.tmp junk/keep.txt
```

```console runnable
$ ./tidy.sh junk; ls junk
[remove_tmp] removed 2 files from junk
keep.txt

$ cd /; ~/lab/scripting-in-depth/functions/tidy.sh nowhere; echo "status $?"; cd - > /dev/null
error: not a folder: nowhere
status 1
```

- `"$(dirname "$0")/lib.sh"` is the library's path beside the script, from the special parameters in [[scripting-basics]], so the script finds it from any folder. `. lib.sh` alone would look in the current folder, which was `/` the second time.
- `FUNCNAME[1]` is the function that called `log`. At the top of a script it is `main`, and in a sourced file outside any function it is `source`.
- `die` uses `exit`, so it ends the script that called it. `remove_tmp` used `local` for `f` and `n`, so the script's variables of those names, had it any, were left alone.

`source` with a name that has no `/` in it looks for the file in the folders in `PATH` first, then, in Bash, in the current folder. dash, which runs `#!/bin/sh` scripts, looks only in `PATH`, and says `not found`:

```console runnable
$ source lib.sh; type -t log die
function
function

$ dash -c '. lib.sh'
dash: 1: .: lib.sh: not found

$ dash -c '. ./lib.sh; type log'
log is a shell function

$ dash -c '. ./lib.sh; log hi'; echo "status $?"
dash: 3: Bad substitution
status 2
```

`./lib.sh` names the file itself, which works in both. dash read the library and defined `log`, but running it failed on line 3 of `lib.sh`: `FUNCNAME` and the `[1]` after it are Bash's, and dash stopped with status 2. This library is for Bash scripts. `source` reads the file in the shell that runs it: at the prompt, `log` and `die` are now in this shell, as `~/.bashrc` puts its functions and aliases in every new one. The words after the file name become `$1`, `$2`, … while it is read, and **`return`** outside any function stops the reading early:

```console runnable
$ unset -f log die greet; type -t greet || echo "greet is gone"
greet is gone
```

## The commands

| Command | Does |
|---|---|
| `name() { …; }` | defines a function; `function name { …; }` is Bash's other form |
| `name ARGS…` | calls it: `$1`… `$#`, `"$@"` are its own, `$0` is the script's |
| `FUNCNAME[0]`, `FUNCNAME[1]` | the function's name, and its caller's |
| `type name`, `declare -f name` | prints the function |
| `declare -F` | lists every function's name |
| `unset -f name` | removes a function |
| `export -f name` | gives it to child Bash processes |
| `command name` | runs the real command, past a function of that name |
| `local x=…` | a variable of the function's own, seen by what it calls |
| `return N`, `return` | ends the function with a status, 0 to 255 |
| `v=$(name)` | the function's standard output, from a subshell |
| `${ name; }`, `${| name; }` | Bash 5.3: its output, or its `REPLY`, from this shell |
| `source FILE`, `. FILE` | reads FILE in this shell |

```quiz
id: fn-local
question: "x=1; f() { x=2; local y=3; }; f; echo \"$x $y\" . What does it print?"
options:
  - "1 3"
  - text: "2 and an empty y"
    correct: true
  - "2 3"
  - "1 and an empty y"
explanation: "x=2 set the shell's x, since there was no local for it. y was local to f, and was gone when f returned, so $y is empty. The line prints 2 and a space."
```

```quiz
id: fn-status
question: "f() { grep -q root /etc/passwd; echo checked; } . What is f's exit status when grep finds nothing?"
options:
  - "1, grep's status"
  - text: "0, the status of echo, the last command"
    correct: true
  - "2"
  - "It has none"
explanation: "A function's status is the last command's, and echo succeeded. To hand on grep's status, end with grep, or write grep -q root /etc/passwd || return."
```

```quiz
id: fn-return-data
question: "A function has to give its caller a file name. How does it?"
options:
  - "return \"$name\""
  - "exit \"$name\""
  - text: "echo \"$name\", and the caller writes file=$(f)"
    correct: true
  - "local name, which the caller can read"
explanation: "return carries only a status from 0 to 255. Data goes on standard output, which $( ) reads; a local variable is gone when the function returns."
```

```quiz
id: fn-mask
question: "Inside a function, local out=$(make 2>&1) is followed by echo $? . Why does it print 0 even when make failed?"
options:
  - "make's status is always 0 inside a function"
  - "2>&1 hides the status"
  - text: "$? is the status of local, which succeeded; declare local out first and assign on its own line"
    correct: true
  - "$( ) never gives a status"
explanation: "local is a command with its own status. local out; out=$(make 2>&1) keeps make's status in $?. ShellCheck calls it SC2155."
```

```quiz
id: fn-source
question: "run.sh, in ~/tools, starts with  source lib.sh , and lib.sh is beside it. Run from ~ as ~/tools/run.sh, it says  lib.sh: No such file or directory . What fixes it?"
options:
  - "chmod +x lib.sh"
  - text: "source \"$(dirname \"$0\")/lib.sh\""
    correct: true
  - "Adding a shebang to lib.sh"
  - "exec lib.sh"
explanation: "source lib.sh looks in PATH and the current folder, which is ~. The path beside the script finds it from anywhere. A library needs no execute bit, since it is read, not run."
```

```mistakes
- **No space after `{`, or no `;` before `}`.** `f() {echo hi}` is a syntax error. Write `f() { echo hi; }`.
- **Calling a function before its definition.** A script runs a line at a time, and the name is not found yet. Define every function first.
- **Variables without `local`.** A loop's `i` in a function changes the caller's `i`. Declare every working variable `local`.
- **`local x=$(command)`.** It hides the command's status. Write `local x` and `x=$(command)` on separate lines.
- **`return` for data.** It carries a status from 0 to 255. Print the data and read it with `$( )`.
- **Messages on standard output.** They end up in the caller's `$( )`. Send them to standard error with `>&2`.
- **`exit` where `return` was meant.** `exit` ends the whole script, or closes the terminal at the prompt.
- **A function named like a command, calling it inside.** It calls itself forever. Write `command NAME` inside.
- **`source lib.sh` in a script.** It looks in PATH and the current folder, not beside the script. Write `. "$(dirname "$0")/lib.sh"`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-in-depth/functions`.

```task
id: fn-text
title: A library of text functions
goal: |
  Write `~/lab/scripting-in-depth/functions/text.sh`, a file of Bash functions for other scripts to source. It defines three:

  - `upper WORDS…` prints its arguments in upper case, with a space between them, as `echo` would.
  - `repeat WORD N` prints WORD N times on one line, with a space between them. With N of 0, it prints an empty line.
  - `is_number TEXT` prints nothing. It returns 0 when TEXT is a whole number, digits and nothing else, and 1 when it is not.

  Sourcing the file prints nothing and runs nothing else, and the functions create and change no variable of the shell that sources them.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/functions
  cd /home/learner/lab/scripting-in-depth/functions && rm -f text.sh
hints:
  - '`upper() { local s="$*"; echo "${s^^}"; }` joins the words first, then changes their case.'
  - '`repeat` can build its line in a `local` variable over a `for (( … ))` loop, then print it.'
  - '`is_number` can end with a test such as `[[ $1 =~ ^[0-9]+$ ]]`, so its status is the answer.'
checks:
  - name: upper and repeat print the right lines
    run: |-
      cd / && bash -c 'source /home/learner/lab/scripting-in-depth/functions/text.sh && upper "ana maria" bo && echo "[$(repeat ab 3)]" && repeat x 1 && echo "[$(repeat x 0)] $(repeat x 0 | wc -l)"' 2>&1
    expect: |
      ANA MARIA BO
      [ab ab ab]
      x
      [] 1
  - name: is_number returns 0 for whole numbers only, and prints nothing
    run: |-
      cd / && bash -c 'source /home/learner/lab/scripting-in-depth/functions/text.sh && out=$(for t in 42 0 007 -1 4.5 abc "" "1 2" 12x; do is_number "$t"; printf "%s " "$?" >&2; done 2>&1 1>/dev/null); echo "$out"; echo "[$(is_number 5; is_number x)]"' 2>&1
    expect: |
      0 0 0 1 1 1 1 1 1
      []
  - name: sourcing prints nothing, and the functions leave the shell's variables alone
    run: |-
      cd / && bash -c 'i=I n=N s=S word=W out=O line=L result=R count=C; before=$(compgen -v | sort); src=$(source /home/learner/lab/scripting-in-depth/functions/text.sh 2>&1); source /home/learner/lab/scripting-in-depth/functions/text.sh; upper a b > /dev/null; repeat b 3 > /dev/null; is_number 5; is_number z; after=$(compgen -v | sort); echo "[$src]"; echo "$i $n $s $word $out $line $result $count"; comm -13 <(echo "$before") <(echo "$after") | grep -vx -e "BASH_.*" -e before -e src -e after; echo "[end]"' 2>&1
    expect: |
      []
      I N S W O L R C
      [end]
solution: |
  cd ~/lab/scripting-in-depth/functions
  cat > text.sh <<'EOF'
  # text.sh: text functions; source it
  upper() {
    local s="$*"
    echo "${s^^}"
  }
  repeat() {
    local line="" i
    for (( i = 0; i < $2; i++ )); do
      line+="${line:+ }$1"
    done
    echo "$line"
  }
  is_number() {
    [[ $1 =~ ^[0-9]+$ ]]
  }
  EOF
  source ./text.sh
  upper hello; repeat ha 3; is_number 12 && echo "12 is a number"
```

```task
id: fn-need
title: A function that returns, never exits
goal: |
  Write `~/lab/scripting-in-depth/functions/need.sh`, a file for scripts to source, that defines one function, `need COMMAND…`. For each name it is given that this shell cannot run as a command, it prints `missing: NAME` to standard error. A name counts as found when it is a program in `PATH`, a builtin or a function. `need` prints nothing on standard output, and returns the number of names that were missing: 0 when every one was found. It must return, not exit: the script that called it goes on.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/functions
  cd /home/learner/lab/scripting-in-depth/functions && rm -f need.sh
hints:
  - '`command -v NAME > /dev/null` succeeds for a program, a builtin and a function alike.'
  - 'Count the missing names in a `local` variable over `for name in "$@"`.'
  - 'End with `return "$missing"`; `exit` would end the caller too.'
checks:
  - name: every name found gives status 0
    run: |-
      cd / && bash -c 'source /home/learner/lab/scripting-in-depth/functions/need.sh; need ls cd true; echo "status $?"; need; echo "status $?"' 2>&1
    expect: |
      status 0
      status 0
  - name: each missing name is reported, the count is the status, and the caller goes on
    run: |-
      cd / && bash -c 'source /home/learner/lab/scripting-in-depth/functions/need.sh; need ls no-such-a cat no-such-b 2>&1; echo "status $?"; echo "still here"' 2>&1
    expect: |
      missing: no-such-a
      missing: no-such-b
      status 2
      still here
  - name: the messages are on standard error, and nothing is on standard output
    run: |-
      cd / && bash -c 'source /home/learner/lab/scripting-in-depth/functions/need.sh; out=$(need no-such-c 2>/dev/null); echo "status $? [$out]"; need no-such-d 2>&1 >/dev/null' 2>&1
    expect: |
      status 1 []
      missing: no-such-d
  - name: a function counts as a command
    run: |-
      cd / && bash -c 'source /home/learner/lab/scripting-in-depth/functions/need.sh; my_tool() { :; }; need my_tool; echo "status $?"' 2>&1
    expect: status 0
solution: |
  cd ~/lab/scripting-in-depth/functions
  cat > need.sh <<'EOF'
  # need.sh: need COMMAND... reports the commands this shell cannot run; source it
  need() {
    local name missing=0
    for name in "$@"; do
      if ! command -v "$name" > /dev/null; then
        echo "missing: $name" >&2
        missing=$(( missing + 1 ))
      fi
    done
    return "$missing"
  }
  EOF
  source ./need.sh
  need ls nothing-by-this-name; echo "status $?"
```

```task
id: fn-tool
title: A script and its library
goal: |
  In `~/lab/scripting-in-depth/functions/tool/`, write two files.

  - `common.sh` is a library. It defines `say WORDS…`, which prints `tool: ` followed by its words, and `die WORDS…`, which prints `tool: error: ` followed by its words to standard error and ends the script with status 1.
  - `run.sh` is an executable Bash script. It sources `common.sh` from the folder `run.sh` itself is in, whatever the current folder is. For each argument in turn, it prints `tool: NAME is a folder` with `say` when it is a folder, and calls `die` with `NAME is not a folder` at the first that is not.
setup: |
  mkdir -p /home/learner/lab/scripting-in-depth/functions/tool
  cd /home/learner/lab/scripting-in-depth/functions/tool && rm -f common.sh run.sh
  rm -rf /tmp/fn-tool
hints:
  - '`. "$(dirname "$0")/common.sh"` near the top of `run.sh` finds the library beside it.'
  - '`die() { echo "tool: error: $*" >&2; exit 1; }` ends the script, since it runs in the script''s shell.'
  - 'In `run.sh`, `for d in "$@"; do [ -d "$d" ] || die "$d is not a folder"; say "$d is a folder"; done`.'
checks:
  - name: from its own folder
    run: cd /home/learner/lab/scripting-in-depth/functions/tool && ./run.sh /etc /tmp 2>&1
    expect: |
      tool: /etc is a folder
      tool: /tmp is a folder
  - name: from other folders, by other paths
    run: |-
      cd / && /home/learner/lab/scripting-in-depth/functions/tool/run.sh /etc 2>&1; cd /home/learner/lab && scripting-in-depth/functions/tool/run.sh /usr 2>&1
    expect: |
      tool: /etc is a folder
      tool: /usr is a folder
  - name: the first argument that is not a folder ends it with status 1, on standard error
    run: |-
      cd /tmp && /home/learner/lab/scripting-in-depth/functions/tool/run.sh /etc /nowhere /usr 2>&1; echo "status $?"; /home/learner/lab/scripting-in-depth/functions/tool/run.sh /nowhere 2>/dev/null; echo "status $?"
    expect: |
      tool: /etc is a folder
      tool: error: /nowhere is not a folder
      status 1
      status 1
  - name: say and die come from common.sh, the one beside run.sh
    run: |-
      cd / && bash -c 'source /home/learner/lab/scripting-in-depth/functions/tool/common.sh; say hi there; (die bad thing) 2>&1; echo "status $?"' 2>&1; rm -rf /tmp/fn-tool && cp -r /home/learner/lab/scripting-in-depth/functions/tool /tmp/fn-tool && printf '%s\n' 'say() { echo "copy: $*"; }' > /tmp/fn-tool/common.sh && /tmp/fn-tool/run.sh /etc 2>&1; rm -rf /tmp/fn-tool
    expect: |
      tool: hi there
      tool: error: bad thing
      status 1
      copy: /etc is a folder
solution: |
  cd ~/lab/scripting-in-depth/functions/tool
  cat > common.sh <<'EOF'
  # common.sh: say and die, for the scripts beside it; source it
  say() {
    echo "tool: $*"
  }
  die() {
    echo "tool: error: $*" >&2
    exit 1
  }
  EOF
  cat > run.sh <<'EOF'
  #!/bin/bash
  . "$(dirname "$0")/common.sh"
  for d in "$@"; do
    [ -d "$d" ] || die "$d is not a folder"
    say "$d is a folder"
  done
  EOF
  chmod +x run.sh
  ./run.sh /etc
```
