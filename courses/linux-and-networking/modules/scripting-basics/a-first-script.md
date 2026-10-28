---
id: a-first-script
title: A first script
summary: "A script is a file of commands that a shell reads and runs, one line after another. Write one, give it a shebang line so the kernel knows which program reads it, make it executable and run it by its path, then put it in ~/bin and run it by name. Tell bash script, ./script, source script and exec apart by the process that runs the lines, print with echo and printf, send everything a script prints to a log with exec, and end a script with the exit status you choose."
minutes: 45
objectives:
  - Write a script, make it executable with `chmod +x`, run it by its path, and run it by its name from `~/bin`
  - Choose a shebang, `#!/bin/bash`, `#!/bin/sh` or `#!/usr/bin/env bash`, and read the errors a wrong or missing one gives
  - Tell `bash script`, `./script`, `source script` and `exec ./script` apart by the process that runs the lines
  - Print with `echo` and with `printf` and its formats, and send all of a script's output to a file with `exec >`
  - End a script with the exit status you choose, with `exit`
sources:
  - title: "Bash Reference Manual: Shell Scripts"
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Scripts.html
  - title: "Bash Reference Manual: Bourne Shell Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
  - title: "execve(2): interpreter scripts"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
  - title: "LPIC-1 objective 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "printf(1)"
    url: https://manpages.debian.org/unstable/coreutils/printf.1.en.html
    kind: reference
    note: "The formats and escapes of the printf program, which Bash's printf builtin shares and adds to."
  - title: "Bash Reference Manual: Bash Builtin Commands"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html
    kind: docs
    note: "Bash's own printf, with -v, %q and %(...)T, and the other builtins Bash adds to the Bourne shell's."
---

## A file of commands

So far every command was typed at a prompt. A **script** is the same commands kept in a file: a shell reads the file and runs each line as if you had typed it. This block makes a folder for the lesson and writes a first script into it, with a here-document from [[text-processing]]. In your own work you would open the file in an editor from [[editors-and-terminals]] and type the lines; the Run button types the whole block for you.

```sh runnable
mkdir -p ~/lab/scripting-basics/a-first-script
cd ~/lab/scripting-basics/a-first-script
cat > hello.sh <<'EOF'
#!/bin/bash
# hello.sh: says who is running it, and where
echo "Hello, $USER"
echo "This machine is $(hostname)"
echo "You are in $PWD"
EOF
```

The quotes around `'EOF'` keep `$USER` and the others in the file as they are, for the script to expand when it runs. Read the file back, then have Bash run it:

```console runnable
$ cat hello.sh
#!/bin/bash
# hello.sh: says who is running it, and where
echo "Hello, $USER"
echo "This machine is $(hostname)"
echo "You are in $PWD"

$ bash hello.sh
Hello, learner
This machine is node1
You are in /home/learner/lab/scripting-basics/a-first-script
```

`bash hello.sh` started a new Bash, which read the file and ran its lines in order. The first two lines start with `#`, so Bash skipped them: a `#` at the start of a word begins a **comment**, which runs to the end of the line. `$USER`, `$(hostname)` and `$PWD` expanded as each line ran, as they would at the prompt. When the last line was done, that Bash ended, and your prompt came back.

## Running the file itself

`bash hello.sh` names the program that reads the file. To run the file as a program of its own, give its path. `./hello.sh` is the file `hello.sh` in `.`, this folder:

```console runnable
$ ./hello.sh
bash: ./hello.sh: Permission denied

$ echo $?
126

$ ls -l hello.sh
-rw-r--r-- 1 learner learner 136 Oct 28 14:58 hello.sh
```

The kernel runs a file only if its mode has an `x` for you, and `hello.sh` has none, as a new file never does. **126** is the status the shell gives a command it found but could not run. [[users-and-permissions]] showed the mode bits; **`chmod +x`** adds execute for everyone the umask allows, which with the usual `022` is the owner, the group and others:

```console runnable
$ chmod +x hello.sh

$ ls -l hello.sh
-rwxr-xr-x 1 learner learner 136 Oct 28 14:58 hello.sh

$ ./hello.sh
Hello, learner
This machine is node1
You are in /home/learner/lab/scripting-basics/a-first-script
```

The `./` matters. A command name with no `/` in it is looked up in the folders of `PATH`, as [[the-command-line]] showed, and the current folder is not one of them:

```console runnable
$ hello.sh
bash: hello.sh: command not found

$ echo $?
127
```

**127** is the status for a command the shell could not find. A path with a `/` in it, `./hello.sh` or `/home/learner/lab/scripting-basics/a-first-script/hello.sh`, is used as it is, with no lookup.

## The shebang line

The script's first line, `#!/bin/bash`, is its **shebang**, from the two characters it starts with, hash and bang. When a program asks the kernel to run a file, the kernel reads the file's first bytes. If they are `#!`, the kernel runs the program named on the rest of the line instead, and gives it the script's path as an argument. So `./hello.sh` runs `/bin/bash ./hello.sh`, and Bash reads the file; to Bash, the shebang is a comment. These are the bytes the kernel looks at:

```console runnable
$ head -n 1 hello.sh | od -c
0000000   #   !   /   b   i   n   /   b   a   s   h  \n
0000014

$ file hello.sh
hello.sh: Bourne-Again shell script, ASCII text executable
```

`file`, from [[getting-started]], read the shebang too. A script can show the command line it was started with: `$$` is the number of the process running it, and `ps -o args=` prints that process's arguments:

```sh runnable
cat > args.sh <<'EOF'
#!/bin/bash
ps -o pid=,args= -p $$
EOF
chmod +x args.sh
```

```console runnable
$ ./args.sh
 194791 /bin/bash ./args.sh

$ bash args.sh
 194793 bash args.sh
```

Run by its path, the script became `/bin/bash ./args.sh`, the shebang's program with the path after it. Run with `bash`, it was simply the command you typed. The number is a different process each time.

`#!` must be the file's first two bytes. A blank line or a space before it makes the line an ordinary comment, and the kernel finds no shebang at all.

### Which program to name

Three shebangs cover nearly every shell script:

| Shebang | Runs | Use it for |
|---|---|---|
| `#!/bin/bash` | Bash, where Ubuntu and most Linux systems keep it | scripts that use Bash's features, as this course's do |
| `#!/usr/bin/env bash` | whatever `bash` comes first in `PATH`, found by `env` | scripts for systems that keep Bash elsewhere, such as `/usr/local/bin` on the BSDs or from Homebrew |
| `#!/bin/sh` | the system's POSIX shell | scripts that use only what POSIX promises |

On Ubuntu, `/bin/sh` is not Bash. It is **dash**, a smaller and faster shell that has POSIX's features and few more. A script with a Bash feature and an `sh` shebang fails there. `[[ ... ]]`, a Bash test this module comes to in Tests and conditions, is one such feature:

```sh runnable
cat > which.sh <<'EOF'
#!/bin/sh
if [[ $USER == learner ]]; then echo "hello, learner"; fi
echo "done"
EOF
chmod +x which.sh
```

```console runnable
$ ./which.sh
./which.sh: 2: [[: not found
done

$ ls -l /bin/sh
lrwxrwxrwx 1 root root 4 Feb  2  2026 /bin/sh -> dash

$ bash which.sh
hello, learner
done
```

dash read `[[` as the name of a command, found none, and went on to the next line, with the line number, `2`, in its error. `bash which.sh` ran the same file in Bash, which ignores the shebang, and the test worked. A script that should run anywhere `sh` does is the subject of the last lesson of [[scripting-in-depth]]. Until then, give every script `#!/bin/bash`.

### When the shebang is wrong

A shebang that names a program that is not there fails before a line of the script runs:

```console runnable
$ printf '#!/bin/bsh\necho hi\n' > typo.sh; chmod +x typo.sh

$ ./typo.sh
bash: ./typo.sh: /bin/bsh: bad interpreter: No such file or directory
```

The **interpreter**, the program a shebang names, does not exist. The same error comes, with a puzzling name, from a script saved with Windows line endings, which [[text-processing]] showed: each line ends in a carriage return, `\r`, which the kernel reads as part of the program's name:

```console runnable
$ printf '#!/bin/bash\r\necho hi\r\n' > dos.sh; chmod +x dos.sh

$ ./dos.sh
bash: ./dos.sh: /bin/bash^M: bad interpreter: No such file or directory

$ sed -i 's/\r$//' dos.sh; ./dos.sh
hi
```

`^M` is how Bash shows the carriage return. `sed` removed it from the end of every line, and the script ran.

### A script with no shebang

A file with no shebang is not a program the kernel can run. What happens then depends on who asked. This script reports whether Bash is running it, by printing `BASH_VERSION`, a variable only Bash sets; `${BASH_VERSION:-unset}` prints `unset` when there is no such variable, a form the lesson Parameter expansion explains:

```console runnable
$ printf 'echo "BASH_VERSION=${BASH_VERSION:-unset}"\n' > plain.sh; chmod +x plain.sh

$ ./plain.sh
BASH_VERSION=5.3.9(1)-release

$ env ./plain.sh
BASH_VERSION=unset

$ python3 -c 'import os; os.execv("./plain.sh", ["plain.sh"])' 2>&1 | tail -n 1
OSError: [Errno 8] Exec format error
```

- From your prompt, the kernel refused the file, and **Bash ran it itself**, in a copy of the shell, so it is Bash.
- `env COMMAND` starts a program with the C library's `execvp`, which on the same refusal runs the file with **`/bin/sh`**, here dash, so `BASH_VERSION` is not set.
- Python's `os.execv` asks the kernel and nothing more, and gets its answer: **Exec format error**, for a file that is neither a compiled program nor a script with a shebang. systemd starts services the same way, and fails a service whose script has no shebang with this error.

The same file ran in two shells and failed in a third program. A shebang makes it the same everywhere: give every script one.

## Four ways to run a script

What runs a script's lines decides what the script can change. This one changes directory, sets a variable and prints the number of the process it runs in:

```sh runnable
cat > visit.sh <<'EOF'
#!/bin/bash
cd /tmp
place=tmp
echo "pid $$, in $PWD"
EOF
chmod +x visit.sh
```

First the shell you are typing in, for comparison, then the script run as a program, and then the same two things again:

```console runnable
$ echo "pid $$, in $PWD"
pid 194746, in /home/learner/lab/scripting-basics/a-first-script

$ ./visit.sh
pid 194820, in /tmp

$ echo "pid $$, in $PWD, place=$place"
pid 194746, in /home/learner/lab/scripting-basics/a-first-script, place=

$ bash visit.sh
pid 194821, in /tmp
```

`./visit.sh` and `bash visit.sh` each started a new process, a **child** of your shell, with a number of its own. The child changed its own directory and set its own variable, then ended, and those went with it. Your shell, the **parent**, never moved, and has no `place`. A script you run cannot change the shell that ran it.

**`source FILE`**, or its short form **`. FILE`**, is the way to have it do so. It runs the file's lines in the shell you are in, as if you had typed them there:

```console runnable
$ source visit.sh
pid 194746, in /tmp

$ echo "pid $$, in $PWD, place=$place"
pid 194746, in /tmp, place=tmp

$ cd -
/home/learner/lab/scripting-basics/a-first-script

$ unset place
```

The process number is your shell's own, and the change of directory and the variable stayed. `cd -` went back to the folder before, and printed it, and `unset place` removed the variable. `source` needs no execute bit, and to it the shebang is a comment again. It is how Bash reads `~/.bashrc` at startup, as [[the-command-line]] showed, and how a script loads settings or functions from another file, which [[scripting-in-depth]] does.

The last way is **`exec COMMAND`**. It runs the command in place of the shell: the same process, with a new program in it. Nothing after `exec` in that shell runs, because that shell is gone. Typed at your prompt, it would replace your terminal's shell, and the terminal would end with the script. Here a `bash -c` runs it, a Bash that runs one line, from [[getting-started]]:

```console runnable
$ bash -c 'echo "pid $$, before"; exec ./visit.sh; echo "never printed"'
pid 194822, before
pid 194822, in /tmp
```

One process number for both lines: the `bash -c` became the script, and its third command was never reached.

| You run | Who runs the lines | Needs `x` | Shebang | What the lines change |
|---|---|---|---|---|
| `bash script` | a new Bash, a child | no | a comment | the child's, gone when it ends |
| `./script`, or `script` from `PATH` | the shebang's program, a child | yes | used | the child's, gone when it ends |
| `source script`, `. script` | the shell you are in | no | a comment | your shell's, and they stay |
| `exec ./script` | the shebang's program, in place of the shell | yes | used | the shell is gone |

## Running it by name

To run a script by its name, as you run `ls`, put it in a folder that is in `PATH`. Commands of your own go in **`~/bin`**. Ubuntu's `~/.profile` puts that folder at the front of `PATH` when you log in, if it exists:

```console runnable
$ grep -A 2 'HOME/bin"' ~/.profile
if [ -d "$HOME/bin" ] ; then
    PATH="$HOME/bin:$PATH"
fi

$ mkdir -p ~/bin

$ cp hello.sh ~/bin/hello

$ hello
bash: hello: command not found
```

The copy dropped the `.sh`: a command's name needs no suffix, and `ls` has none. But this terminal logged in before `~/bin` existed, so its `PATH` does not have the folder yet. A new terminal would. In this one, read `~/.profile` again with `source`:

```console runnable
$ echo "$PATH"
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

$ source ~/.profile

$ echo "$PATH"
/home/learner/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

$ cd /tmp

$ hello
Hello, learner
This machine is node1
You are in /tmp

$ type hello
hello is hashed (/home/learner/bin/hello)

$ cd ~/lab/scripting-basics/a-first-script
```

`hello` ran from `/tmp`, found in `/home/learner/bin`, the first folder of `PATH`; `type` says so, and that Bash has kept the path in its hash table, from [[the-command-line]]. `$PWD` in the script is the folder the script was run from, not the folder it lives in. `cp -p` would have kept the execute bit too; plain `cp` kept it here because the new file takes the old one's mode, less the umask.

## Ending with a status

A script ends with an exit status, as every command does. Without anything said, it is the status of the last command the script ran. **`exit N`** ends the script there with status `N`, a number from 0 to 255; plain `exit` uses the last command's status. This script needs a file, and fails with 3 without it:

```sh runnable
cat > status.sh <<'EOF'
#!/bin/bash
# status.sh: needs notes.txt, and ends with 3 without it
ls notes.txt > /dev/null || exit 3
echo "notes.txt is here"
EOF
chmod +x status.sh
```

```console runnable
$ ./status.sh; echo "status $?"
ls: cannot access 'notes.txt': No such file or directory
status 3

$ touch notes.txt

$ ./status.sh; echo "status $?"
notes.txt is here
status 0
```

`||` from [[getting-started]] ran `exit 3` only when `ls` failed. The second time, `ls` found the file, the script went on, and its last command, `echo`, succeeded, so the script ended with 0. Choose statuses that tell the caller what went wrong; 126 and 127 mean "could not run" and "not found", and above 128 means killed by a signal, so leave those to the shell. Typed at a prompt, `exit` ends that shell, and with it the terminal.

## Sending all output to a file: exec with redirections

`exec` with redirections and no command does not replace the shell. It changes where the shell's own output goes, from that line to the end of the script. This script keeps a log of everything it prints, errors too:

```sh runnable
cat > nightly.sh <<'EOF'
#!/bin/bash
exec > nightly.log 2>&1
echo "nightly run started"
ls /nowhere
echo "nightly run finished"
EOF
chmod +x nightly.sh
```

```console runnable
$ ./nightly.sh

$ cat nightly.log
nightly run started
ls: cannot access '/nowhere': No such file or directory
nightly run finished
```

Nothing came to the terminal. `exec > nightly.log` pointed the script's standard output, file descriptor 1, at the file, for every command after it, and `2>&1` pointed standard error at the same place, as [[text-processing]] showed for one command. `>` empties the log each run; `exec >> nightly.log 2>&1` would add to it instead. `nightly.log` is a path from the folder the script runs in, so it is written in `/tmp` if you start the script from there.

## Printing: echo and printf

**`echo`** prints its arguments with a space between them and a newline after. It is the simple choice for fixed text, but it reads options of its own, `-n` for no newline and `-e` to read escapes such as `\t`, and that makes it unsafe for text you did not write:

```console runnable
$ word=-n

$ echo "$word"

$ echo 'a\tb'; echo -e 'a\tb'
a\tb
a	b

$ sh -c "echo 'a\tb'"
a	b
```

`echo "$word"` printed nothing at all: `-n` was read as the option, not printed. Bash's `echo` printed `\t` as it is until `-e`; dash's `echo` reads escapes without being asked. The same line prints different things in different shells.

**`printf FORMAT ARGUMENT...`** prints its arguments as the format says, and the format is always the first argument, so the text after it is never read as an option. In the format, `%s` stands for the next argument as text and `\n` is a newline. When there are more arguments than `%` in the format, the format is used again:

```console runnable
$ printf '%s\n' "$word"
-n

$ printf '%s\n' one 'two words' three
one
two words
three

$ printf '%s and %s\n' salt pepper oil
salt and pepper
oil and
```

`printf '%s\n' "$word"` is the safe way to print a variable. The second line printed three lines, one per argument. The last ran the format twice; the second time had only `oil`, and the missing `%s` printed as nothing. `printf` adds no newline of its own: you write each `\n`.

The other formats put numbers and text in columns. A number after `%` is a width, and `-` aligns to the left:

```console runnable
$ printf '%-6s|%6s|\n' left right
left  | right|

$ printf '%d files, %.2f MB, %5.1f%%\n' 3 2.5 12.345
3 files, 2.50 MB,  12.3%

$ printf '%05d %x %o %c\n' 42 255 8 hello
00042 ff 10 h

$ printf '%d\n' 12abc
bash: printf: 12abc: invalid number
12
```

| Format | Prints |
|---|---|
| `%s`, `%-10s`, `%10s` | the argument as text; padded to 10 on the right, or on the left |
| `%d`, `%5d`, `%05d` | a whole number; at least 5 wide, padded with spaces or zeros |
| `%f`, `%.2f`, `%5.1f` | a decimal number, by default with 6 places; 2 places; 5 wide with 1 place |
| `%x`, `%o`, `%e` | the number in hexadecimal, in octal, in scientific notation |
| `%c` | the first character of the argument |
| `%%` | a `%` |
| `\n`, `\t`, `\\` | a newline, a tab, a backslash |

`%.1f` rounds `12.345` to `12.3`. `12abc` is not a number, so `printf` printed what it could read, `12`, and said so on standard error. Bash's own `printf` adds three things the program does not have:

```console runnable
$ printf '%q\n' "it's here"
it\'s\ here

$ printf -v stamp '%s-%02d' 2026 7; echo "$stamp"
2026-07

$ printf '%(%Y-%m-%d)T\n' 0
1970-01-01

$ type -a printf
printf is a shell builtin
printf is /usr/bin/printf
printf is /bin/printf
```

- **`%q`** quotes the argument so the shell would read it back as one word.
- **`-v NAME`** puts the result in a variable instead of printing it.
- **`%(FORMAT)T`** prints a time, here second 0 of the Unix clock, with the same codes as `date +FORMAT`; `-1` is now.

`type -a` shows that both exist. Bash runs its builtin, and `/usr/bin/printf` is the program that other programs can run; `/bin` is a link to `/usr/bin` on Ubuntu, so the same program shows twice.

## The commands

| Write | Does |
|---|---|
| `#!/bin/bash` | the first line: which program reads the script |
| `chmod +x script` | let the script run as a program |
| `bash script` | run it in a new Bash, execute bit or not |
| `./script`, `~/bin/script` by name | run it by its shebang, in a new process |
| `source script`, `. script` | run its lines in this shell, so its changes stay |
| `exec command` | replace this shell with the command |
| `exec > file 2>&1` | send the rest of the script's output and errors to a file |
| `exit N` | end the script with status N |
| `printf 'FORMAT' ARGS…` | print by a format, the format reused for extra arguments |
| `printf -v var …`, `%q`, `%(…)T` | Bash's printf: into a variable, quoted, a time |

```quiz
id: fs-shebang
question: "You run  ./hello.sh , and its first line is  #!/bin/bash . What reads that line and starts /bin/bash?"
options:
  - "Bash, the shell you typed the command into"
  - text: "The kernel: it sees #! at the start of the file and runs /bin/bash with the script's path"
    correct: true
  - "The terminal"
  - "Nothing: it is a comment, and the script runs in the current shell"
explanation: "Your shell asks the kernel to run the file, and the kernel reads its first bytes. #! names the interpreter, which gets the script's path as its argument. To that interpreter the line is a comment."
```

```quiz
id: fs-no-x
question: "hello.sh has mode -rw-r--r--. Which of these run its lines?"
options:
  - text: "bash hello.sh"
    correct: true
  - "./hello.sh"
  - text: "source hello.sh"
    correct: true
  - "exec ./hello.sh"
explanation: "bash hello.sh and source hello.sh read the file, which needs only read permission. ./hello.sh and exec ./hello.sh ask the kernel to run it, and without x it says Permission denied."
```

```quiz
id: fs-source
question: "setup.sh is a script whose lines are  cd /srv  and  export STAGE=test . After which command is your shell in /srv with STAGE set?"
options:
  - "./setup.sh"
  - "bash setup.sh"
  - text: ". setup.sh"
    correct: true
  - "sh setup.sh"
explanation: "Only . (source) runs the lines in your own shell. The others start a child process, whose directory and variables end with it."
```

```quiz
id: fs-dash
question: "A script starts with  #!/bin/sh  and uses  [[ ... ]] . On Ubuntu,  ./script  prints  [[: not found . Why?"
options:
  - "[[ needs root"
  - text: "/bin/sh is dash, which has no [[; Bash does"
    correct: true
  - "The script has Windows line endings"
  - "The script is not executable"
explanation: "Ubuntu's /bin/sh is a link to dash, a POSIX shell without Bash's extras. Give a Bash script #!/bin/bash."
```

```quiz
id: fs-status
question: "Typing  backup  prints  backup: command not found . What is  $?  right after?"
options:
  - "1"
  - "126"
  - text: "127"
    correct: true
  - "255"
explanation: "127 is not found. 126 is found but not runnable, such as a script without its execute bit."
```

```mistakes
- **`./script` on a new file.** A new file is not executable: `Permission denied`. Run `chmod +x script` once.
- **A Bash script with `#!/bin/sh`.** On Ubuntu that is dash, and Bash's features fail in it. Use `#!/bin/bash`.
- **`bad interpreter: … ^M`.** The script has Windows line endings. `sed -i 's/\r$//' script` removes them.
- **Leaving out the shebang.** The script runs in Bash from Bash's prompt, in `sh` from `env`, and fails with `Exec format error` from systemd.
- **Expecting `./script` to change your shell.** Its `cd` and its variables end with it. Use `source script` for that.
- **`exec` at the prompt.** The command replaces your shell, and the terminal closes when it ends.
- **`echo "$var"` for any text.** A value such as `-n` or `-e` is read as an option. Use `printf '%s\n' "$var"`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-basics/a-first-script`.

```task
id: fs-by-name
title: A command of your own
goal: |
  `~/lab/scripting-basics/a-first-script/report` is a script with no shebang that is not executable. Make it a command: give it `#!/bin/bash` as its first line, make it executable, and move it into `~/bin`, so that a new terminal runs it by its name, `report`, from any folder.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/a-first-script
  cd /home/learner/lab/scripting-basics/a-first-script && rm -f report && printf 'echo "Report for $USER"\necho "Run from $PWD"\n' > report && chmod 644 report
hints:
  - '`sed -i ''1i #!/bin/bash'' report` puts a line before the first one; an editor does the same.'
  - '`chmod +x report`, then `mkdir -p ~/bin` and `mv report ~/bin/`.'
  - 'This terminal logged in before `~/bin` existed. `source ~/.profile` adds it to `PATH` here, and a new terminal has it anyway.'
checks:
  - name: a new terminal finds report in ~/bin
    run: cd /tmp && . /home/learner/.profile && command -v report
    expect: /home/learner/bin/report
  - name: its first line is a Bash shebang
    run: |-
      head -n 1 /home/learner/bin/report 2>&1 | grep -qxE '#! ?(/usr)?/bin/bash|#! ?/usr/bin/env bash' && echo "a Bash shebang" || echo "first line: $(head -n 1 /home/learner/bin/report 2>&1)"
    expect: a Bash shebang
  - name: report runs as a program
    run: cd /tmp && env PATH=/home/learner/bin:/usr/bin:/bin report 2>&1
    expect: |
      Report for learner
      Run from /tmp
  - name: the lab folder no longer has a copy
    run: test -e /home/learner/lab/scripting-basics/a-first-script/report && echo "report is still in the lab folder" || echo moved
    expect: moved
solution: |
  cd ~/lab/scripting-basics/a-first-script
  sed -i '1i #!/bin/bash' report
  chmod +x report
  mkdir -p ~/bin
  mv report ~/bin/
  ~/bin/report
```

```task
id: fs-exec-log
title: A script that keeps its own log
goal: |
  Write `~/lab/scripting-basics/a-first-script/tidy.sh`, an executable Bash script that prints nothing on the terminal. One `exec` line near its top sends everything it prints, errors too, to `tidy.log` in the folder it runs in, replacing the log of the run before. After that line it runs `ls keep`, then `ls gone`, a folder that does not exist.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/a-first-script
  cd /home/learner/lab/scripting-basics/a-first-script && rm -rf tidy.sh tidy.log keep && mkdir keep && touch keep/a.txt keep/b.txt
hints:
  - '`exec > FILE` sends the standard output of every later command to FILE, and `2>&1` after it sends errors there too.'
  - 'Write the file with an editor or a here-document, `cat > tidy.sh <<''EOF''` … `EOF`, then `chmod +x tidy.sh`.'
  - '`>` replaces the file each run; `>>` would keep every run.'
checks:
  - name: tidy.sh prints nothing on the terminal
    run: cd /home/learner/lab/scripting-basics/a-first-script && out=$(./tidy.sh 2>&1); echo "printed [$out]"
    expect: printed []
  - name: tidy.log holds the last run's listing and its error, once
    run: cd /home/learner/lab/scripting-basics/a-first-script && ./tidy.sh >/dev/null 2>&1; ./tidy.sh >/dev/null 2>&1; cat tidy.log
    expect: |
      a.txt
      b.txt
      ls: cannot access 'gone': No such file or directory
  - name: tidy.sh redirects with exec
    run: grep -qE '^[[:space:]]*exec[[:space:]].*>' /home/learner/lab/scripting-basics/a-first-script/tidy.sh && echo "exec redirects" || echo "no exec line with a > in tidy.sh"
    expect: exec redirects
solution: |
  cd ~/lab/scripting-basics/a-first-script
  cat > tidy.sh <<'EOF'
  #!/bin/bash
  exec > tidy.log 2>&1
  ls keep
  ls gone
  EOF
  chmod +x tidy.sh
  ./tidy.sh
  cat tidy.log
```

```task
id: fs-fix-shebang
title: The wrong shell
goal: |
  `~/lab/scripting-basics/a-first-script/greet` is executable, but `./greet` prints an error before its greeting, and the greeting is the wrong one. Make `./greet` print `Hello, World`, and `./greet ana` print `Hi, ana`, by changing only the first line of the file.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/a-first-script
  cd /home/learner/lab/scripting-basics/a-first-script && printf '%s\n' '#!/bin/sh' 'name=${1:-world}' 'if [[ $name == w* ]]; then echo "Hello, ${name^}"; else echo "Hi, $name"; fi' > greet && chmod 755 greet
hints:
  - 'Run `./greet` and read the error: which shell printed it?'
  - '`ls -l /bin/sh` shows what `#!/bin/sh` runs on Ubuntu. `[[` and `${name^}` are Bash.'
  - '`sed -i ''1s|.*|#!/bin/bash|'' greet` replaces the first line.'
checks:
  - name: ./greet prints Hello, World
    run: cd /home/learner/lab/scripting-basics/a-first-script && ./greet 2>&1
    expect: Hello, World
  - name: ./greet ana prints Hi, ana
    run: cd /home/learner/lab/scripting-basics/a-first-script && ./greet ana 2>&1
    expect: Hi, ana
  - name: every line after the first is as it was
    run: tail -n +2 /home/learner/lab/scripting-basics/a-first-script/greet
    expect: |
      name=${1:-world}
      if [[ $name == w* ]]; then echo "Hello, ${name^}"; else echo "Hi, $name"; fi
solution: |
  cd ~/lab/scripting-basics/a-first-script
  ./greet
  sed -i '1s|.*|#!/bin/bash|' greet
  ./greet
  ./greet ana
```
