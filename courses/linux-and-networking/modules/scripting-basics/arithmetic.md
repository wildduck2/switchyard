---
id: arithmetic
title: Arithmetic
summary: "Bash calculates with whole numbers, 64 bits wide. Change a variable with the (( )) command and let, see the status (( )) gives and why count++ can fail, read numbers in other bases, put the division last, and keep the leading zeros of a date from turning a number into octal. For decimals, use bc and printf; read old scripts' expr; break a number into its factors with factor; and count with seq and two forms of for."
minutes: 45
objectives:
  - Calculate and change variables with `$(( ))`, `(( ))`, `let` and `declare -i`, and read the exit status `(( ))` gives
  - Work within whole numbers, minding the order of a division, the 64-bit limit, other bases, and `10#` for leading zeros
  - Calculate with decimals in `bc`, and format them with `printf`
  - Read `expr`, use `factor`, and count with `seq`, `for … in` and `for (( ))`
sources:
  - title: "Bash Reference Manual: Shell Arithmetic"
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Arithmetic.html
  - title: "bc(1)"
    url: https://manpages.debian.org/unstable/bc/bc.1.en.html
  - title: "seq(1)"
    url: https://manpages.debian.org/unstable/coreutils/seq.1.en.html
  - title: "LPIC-1 objective 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "expr(1)"
    url: https://manpages.debian.org/unstable/coreutils/expr.1.en.html
    kind: reference
    note: "Every operator expr takes, its exit statuses, and the regular-expression match with :."
  - title: "BashFAQ/022: How can I calculate with floating point numbers instead of just integers?"
    url: https://mywiki.wooledge.org/BashFAQ/022
    kind: article
    note: "bc, awk and printf for decimals, and how to round."
---

## The (( )) command

[[the-command-line]] showed `$((...))`, which works out a sum and is replaced by the answer. Without the `$`, **`(( … ))`** is a command: it works out the same kind of sum, prints nothing, and is how a script changes a number in a variable:

```console runnable
$ mkdir -p ~/lab/scripting-basics/arithmetic; cd ~/lab/scripting-basics/arithmetic

$ count=0; (( count++ )); (( count++ )); (( total = count * 10 )); echo "$count $total"
2 20

$ (( total -= 5, count += 3 )); echo "$count $total"
5 15
```

`count++` adds 1, `total -= 5` takes 5 away, and a comma separates two sums in one command. As in `$((...))`, a variable needs no `$` inside.

Its exit status is how it answers: **0 when the result is not zero, and 1 when it is**. So a comparison works as a test:

```console runnable
$ (( 5 > 3 )); echo $?
0

$ (( 2 == 3 )); echo $?
1

$ echo $(( 5 > 3 )) $(( 2 == 3 ))
1 0
```

Inside `$((...))`, a comparison is the number 1 for true and 0 for false. In `(( ))`, the status is the other way round, because status 0 means success. `if` and the tests in the next two lessons use it.

The same rule makes one innocent line fail:

```console runnable
$ n=0; (( n++ )); echo "status $?, n is $n"
status 1, n is 1

$ n=0; (( ++n )); echo "status $?, n is $n"
status 0, n is 1
```

`n++` gives the old value, 0, and then adds 1, so the command's result was 0, and its status 1. `++n` adds first and gives 1. A script that stops at the first failure, with `set -e` from [[scripting-in-depth]], stops at `(( n++ ))` when `n` is 0. `(( ++n ))` or `n=$(( n + 1 ))` do not.

## The operators

From the highest precedence to the lowest, with brackets to change the order:

| Operators | Are |
|---|---|
| `n++`, `n--`, `++n`, `--n` | add or take 1, after or before giving the value |
| `-`, `+`, `!`, `~` | minus, plus, logical not, bitwise not, before one number |
| `**` | power |
| `*`, `/`, `%` | times, whole-number divide, remainder |
| `+`, `-` | add, take away |
| `<<`, `>>` | shift bits left, right |
| `<`, `<=`, `>`, `>=`, `==`, `!=` | compare: 1 for true, 0 for false |
| `&`, `^`, `\|` | bitwise and, exclusive or, or |
| `&&`, `\|\|` | logical and, or |
| `a ? b : c` | `b` if `a` is not 0, else `c` |
| `=`, `+=`, `-=`, `*=`, `/=`, `%=`, `**=` and the rest | set the variable, and give the new value |
| `,` | work out both, give the second |

```console runnable
$ a=7 b=3; echo $(( a > b ? a : b )) $(( (a + b) * 2 )) $(( a + b * 2 ))
7 20 13

$ echo $(( a && 0 )) $(( a || 0 )) $(( ! a ))
0 1 0

$ echo $(( 6 & 3 )) $(( 6 | 3 )) $(( 1 << 4 ))
2 7 16
```

`a > b ? a : b` is the larger of the two. Without the brackets, `b * 2` came before the `+`.

## let and declare -i

**`let`** works out each argument as a sum, and gives the same status as `(( ))`. Each argument is one word, so a sum with spaces needs quotes, and so does one with a `*`, which could match file names:

```console runnable
$ let "x = 5 * 3" y=x+1; echo $x $y
15 16
```

`(( ))` does the same without quotes, and is what scripts use. **`declare -i`** makes a variable that works out every value it is given as a sum:

```console runnable
$ declare -i total=0; total=4*5; total+=1; echo $total
21

$ declare -i n; n=hello; echo $n
0
```

`total+=1` added, where on an ordinary variable it would have put `1` on the end of the text. `hello` was read as the name of a variable, which is not set, so `n` became 0.

## Bases

A number can be written in any base from 2 to 64 as **`BASE#DIGITS`**, and in hex with `0x` and octal with a leading `0`. **`printf`** turns a number back into hex with `%x` and octal with `%o`:

```console runnable
$ echo $(( 16#ff )) $(( 2#1010 )) $(( 0x1f )) $(( 017 ))
255 10 31 15

$ printf '%x %o %d\n' 255 8 0x1f
ff 10 31
```

Since a leading `0` means octal, a number with leading zeros, such as a month or a time of day, is read wrongly or is an error, as [[the-command-line]] showed with `08`. **`10#`** reads it in base 10. A time split with the trims of the last lesson shows both:

```console runnable
$ t=09:08; h=${t%:*} m=${t#*:}; echo $(( h * 60 + m ))
bash: 09: value too great for base (error token is "09")

$ echo "$(( 10#$h * 60 + 10#$m )) minutes after midnight"
548 minutes after midnight

$ printf '%02d\n' $(( 10#08 + 1 ))
09
```

`printf '%02d'` puts the leading zero back, two digits wide.

## Whole numbers, 64 bits

Every number is a whole one. A division gives the whole part, cut off toward zero, so the order of a calculation matters. To work out a percentage, multiply first:

```console runnable
$ part=37 total=120; echo $(( part / total * 100 ))% $(( part * 100 / total ))%
0% 30%

$ echo $(( -7 / 2 )) $(( -7 % 2 )) $(( (7 + 2 - 1) / 2 ))
-3 -1 4
```

`37 / 120` was 0, and 0 times 100 stayed 0. `(7 + 2 - 1) / 2` is 7 divided by 2 rounded up: adding one less than the divisor before dividing rounds up.

A number is 64 bits: from −9223372036854775808 to 9223372036854775807. One past the top wraps round to the bottom, with no error. A decimal point, or a division by 0, is an error:

```console runnable
$ echo $(( 2**63 - 1 )) $(( 2**63 ))
9223372036854775807 -9223372036854775808

$ echo $(( 3.5 + 1 ))
bash: 3.5 + 1 : arithmetic syntax error: invalid arithmetic operator (error token is ".5 + 1 ")

$ echo $(( 1 / 0 ))
bash: 1 / 0 : division by 0 (error token is "0 ")
```

## Decimals: bc

**`bc`** is a calculator that reads sums from its standard input and prints the answers, with as many decimal places as its variable **`scale`** says. `scale` starts at 0, so a division in plain `bc` is still a whole number:

```console runnable
$ echo '7 / 2' | bc
3

$ echo 'scale=2; 7 / 2' | bc
3.50

$ bc <<< 'scale=3; 10 / 3; 2 ^ 10'
3.333
1024
```

`;` separates two sums, and each answer is a line. The here-string, `<<<` from [[text-processing]], is a shorter way to give it the text. `^` is a power, to a whole number only. **`bc -l`** loads its maths library, with `sqrt`, `s` for sine, `c`, `a`, `l` for the natural log and `e`, and sets `scale` to 20:

```console runnable
$ echo 'sqrt(2); l(10)' | bc -l
1.41421356237309504880
2.30258509299404568401

$ echo '1.5 > 1.25; 1.5 == 1.50' | bc
1
1
```

A comparison in `bc` prints 1 or 0, which compares two decimals where Bash cannot. In a script, a variable goes into the text and the answer comes back with `$(…)`:

```console runnable
$ total=11 n=3; avg=$(echo "scale=2; $total / $n" | bc); echo "$avg"
3.66

$ echo 'scale=2; 1 / 4' | bc
.25
```

`bc` cuts the answer at `scale` places rather than rounding it: eleven thirds is 3.666…, and it printed 3.66. A number under 1 comes without a 0 before the point. **`printf`** fixes both: `%.2f` rounds to two places and writes the 0. Bash's `printf` handles decimals, even though its arithmetic cannot:

```console runnable
$ printf '%.2f %.2f %.1f\n' "$(echo 'scale=4; 11 / 3' | bc)" .25 3.14159
3.67 0.25 3.1

$ awk 'BEGIN { printf "%.2f\n", 11 / 3 }'
3.67
```

`awk`, from [[patterns-and-structured-text]], calculates in decimals too, and is another way.

## expr

Before `$((...))`, scripts called **`expr`**, a program that works out the expression in its arguments and prints the answer. Each number and operator is a separate argument, and a `*` needs quoting, or the shell would take it as a glob:

```console runnable
$ expr 7 + 2
9

$ expr 7 \* 2
14

$ expr 7+2
7+2

$ expr 5 - 5; echo "status $?"
0
status 1
```

`7+2` was one argument, so `expr` printed it as text. Its status is 1 when the answer is 0 or empty, like `(( ))`, and 2 for an error. It also works on text:

```console runnable
$ expr length 'hello world'
11

$ expr substr hello 2 3
ell

$ expr report.tar.gz : '.*\.\(.*\)'
gz
```

`STRING : REGEX` matches a basic regular expression, from [[patterns-and-structured-text]], at the start of the string and prints what the `\(…\)` group matched. `$((...))` and parameter expansion do all of this without starting a program; `expr` is for reading old scripts.

## factor

**`factor`** prints the prime factors of each number it is given:

```console runnable
$ factor 360 97 1001
360: 2 2 2 3 3 5
97: 97
1001: 7 11 13
```

97 was its only factor: it is prime.

## Counting: seq

[[the-command-line]] used `seq N`, the numbers from 1 to N, and `seq -f`. **`seq FIRST LAST`** starts somewhere else, **`seq FIRST STEP LAST`** counts in steps, down too, and decimal steps work:

```console runnable
$ seq 3 5; seq 0 5 15 | paste -sd ' ' -; seq 3 -1 1 | paste -sd ' ' -
3
4
5
0 5 10 15
3 2 1

$ seq -w 8 11 | paste -sd ' ' -; seq -s , 5; seq 0 0.25 1 | paste -sd ' ' -
08 09 10 11
1,2,3,4,5
0.00 0.25 0.50 0.75 1.00
```

`paste -sd ' '` put each list on one line. **`-w`** pads the numbers to the same width with zeros, and **`-s`** sets what goes between them in place of a newline. Brace expansion makes the same lists, `{8..11}`, `{0..15..5}` and `{08..11}`, but only from numbers typed out, since braces are expanded before variables.

## Counting in a loop: for

**`for NAME in WORDS; do COMMANDS; done`** runs the commands once for each word, with the variable set to it. The last lesson of this module covers every kind of loop; here it is for counting:

```console runnable
$ for i in $(seq 3); do echo "try $i of 3"; done
try 1 of 3
try 2 of 3
try 3 of 3

$ for (( i = 10; i > 0; i -= 4 )); do echo "$i left"; done
10 left
6 left
2 left
```

The second is the **arithmetic `for`**, with three sums in `(( ))`: the first runs once, before the loop; the loop goes on while the second is not 0; the third runs after each time round. It counts from a variable without starting `seq`. With a loop and `(( ))`, a script adds up its arguments:

```sh runnable
cat > sum.sh <<'EOF'
#!/bin/bash
# sum.sh N...: prints the sum of its arguments, and how many there were
sum=0
for n in "$@"; do
  (( sum += n ))
done
echo "sum $sum of $# numbers"
EOF
chmod +x sum.sh
```

```console runnable
$ ./sum.sh 4 8 15 16 23 42
sum 108 of 6 numbers
```

## The commands

| Command | Does |
|---|---|
| `$(( sum ))` | is replaced by the answer |
| `(( sum ))` | works it out; status 0 if the answer is not 0, 1 if it is |
| `let 'sum' …` | the same as `(( ))`, one argument a sum |
| `declare -i x` | every value given to `x` is worked out |
| `BASE#DIGITS`, `0x…`, `0…` | a number in another base; `10#08` for leading zeros |
| `printf '%x %o %02d %.2f'` | hex, octal, padded and rounded |
| `bc`, `bc -l` | decimals, to `scale` places; `-l` with the maths library |
| `expr A + B` | the old calculator, one argument each |
| `factor N` | prime factors |
| `seq [FIRST [STEP]] LAST` | count; `-w` pads, `-s` separates, `-f` formats |
| `for (( a; b; c ))` | a loop that counts |

```quiz
id: ar-status
question: "n is 0. What is the exit status of  (( n++ )) ?"
options:
  - "0, since it added 1"
  - text: "1, since n++ gives the old value, 0"
    correct: true
  - "2, an error"
  - "It depends on set -e"
explanation: "(( )) gives status 1 when the result is 0. n++ gives the value before adding, which was 0. (( ++n )) gives 1, and status 0."
```

```quiz
id: ar-order
question: "part=37 total=120 . Which prints 30?"
options:
  - "echo $(( part / total * 100 ))"
  - text: "echo $(( part * 100 / total ))"
    correct: true
  - "echo $(( part / (total * 100) ))"
  - "echo $(( (part / total) * 100 ))"
explanation: "Division keeps only the whole part, so 37 / 120 is 0. Multiplying by 100 first keeps the digits: 3700 / 120 is 30."
```

```quiz
id: ar-scale
question: "What does  echo '7 / 2' | bc  print?"
options:
  - "3.5"
  - text: "3"
    correct: true
  - "3.50"
  - "An error, since bc needs -l"
explanation: "scale starts at 0, so bc keeps no decimal places. scale=2 or bc -l gives 3.50."
```

```quiz
id: ar-octal
question: "m=09 . Which gives 10?"
options:
  - "echo $(( m + 1 ))"
  - "echo $(( 0$m + 1 ))"
  - text: "echo $(( 10#$m + 1 ))"
    correct: true
  - "echo $(( m ))1"
explanation: "A leading 0 means octal, and 9 is not an octal digit, so the first is an error. 10# reads 09 in base 10."
```

```quiz
id: ar-seq
question: "What does  seq -w 9 11  print?"
options:
  - text: "09, 10 and 11, one a line"
    correct: true
  - "9, 10 and 11 on one line"
  - "9 and 11"
  - "Only 9, since -w is the width"
explanation: "-w pads every number with zeros to the width of the widest, here two digits."
```

```mistakes
- **Dividing before multiplying.** `$(( a / b * 100 ))` is 0 whenever `a` is less than `b`. Multiply first.
- **`(( n++ ))` with `n` at 0.** Its status is 1, which stops a script under `set -e`. Write `(( ++n ))`.
- **Leading zeros.** `08`, `09` and a month from `date` are octal or an error. Write `10#$m`.
- **A decimal in `$(( ))`.** Bash's arithmetic is whole numbers only. Use `bc` or `awk`.
- **Plain `bc` for a division.** `scale` is 0, so `7 / 2` is 3. Set `scale`, or use `bc -l`.
- **Trusting `bc`'s last digit.** It cuts at `scale` places, and drops the 0 before the point. `printf '%.2f'` rounds and adds it.
- **`expr 3 * 4`.** The `*` is a glob. Write `expr 3 \* 4`, or `$(( 3 * 4 ))`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/scripting-basics/arithmetic`.

```task
id: ar-percent
title: A percentage
goal: |
  Write `~/lab/scripting-basics/arithmetic/percent.sh`, an executable Bash script that takes two whole numbers, PART and TOTAL, and prints PART as a percentage of TOTAL, the whole part only, with a `%` after it. `./percent.sh 37 120` prints `30%`. The numbers may have leading zeros, as in `./percent.sh 08 010`, which prints `80%`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/arithmetic
  cd /home/learner/lab/scripting-basics/arithmetic && rm -f percent.sh
hints:
  - '`$(( $1 * 100 / $2 ))` multiplies before it divides, so the digits are kept.'
  - 'A leading zero makes a number octal. `10#$1` reads it in base 10.'
checks:
  - name: 37 of 120
    run: cd /home/learner/lab/scripting-basics/arithmetic && ./percent.sh 37 120 2>&1
    expect: 30%
  - name: 1 of 3, and all of them
    run: cd /home/learner/lab/scripting-basics/arithmetic && ./percent.sh 1 3 2>&1 && ./percent.sh 120 120 2>&1 && ./percent.sh 0 5 2>&1
    expect: |
      33%
      100%
      0%
  - name: leading zeros are base 10
    run: cd /home/learner/lab/scripting-basics/arithmetic && ./percent.sh 08 010 2>&1 && ./percent.sh 009 090 2>&1
    expect: |
      80%
      10%
solution: |
  cd ~/lab/scripting-basics/arithmetic
  printf '%s\n' '#!/bin/bash' 'echo "$(( 10#$1 * 100 / 10#$2 ))%"' > percent.sh
  chmod +x percent.sh
  ./percent.sh 37 120
  ./percent.sh 08 010
```

```task
id: ar-avg
title: An average to two places
goal: |
  Write `~/lab/scripting-basics/arithmetic/avg.sh`, an executable Bash script that prints the average of the whole numbers it is given, rounded to two decimal places, with a digit before the point. `./avg.sh 3 4 4` prints `3.67`, and `./avg.sh 0 1` prints `0.50`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/arithmetic
  cd /home/learner/lab/scripting-basics/arithmetic && rm -f avg.sh
hints:
  - 'Add them up with `for n in "$@"; do (( sum += n )); done`. `$#` is how many there were.'
  - '`bc` divides with decimals when `scale` is set; give it more places than you need.'
  - '`printf ''%.2f\n''` rounds to two places and puts a 0 before the point.'
checks:
  - name: 3 4 4
    run: cd /home/learner/lab/scripting-basics/arithmetic && ./avg.sh 3 4 4 2>&1
    expect: "3.67"
  - name: rounded, not cut
    run: cd /home/learner/lab/scripting-basics/arithmetic && ./avg.sh 1 2 2 2>&1 && ./avg.sh 2 2 3 3 3 3 2>&1
    expect: |
      1.67
      2.67
  - name: under one, and a whole number
    run: cd /home/learner/lab/scripting-basics/arithmetic && ./avg.sh 0 1 2>&1 && ./avg.sh 5 2>&1 && ./avg.sh 10 20 30 40 2>&1
    expect: |
      0.50
      5.00
      25.00
solution: |
  cd ~/lab/scripting-basics/arithmetic
  cat > avg.sh <<'EOF'
  #!/bin/bash
  sum=0
  for n in "$@"; do
    (( sum += n ))
  done
  printf '%.2f\n' "$(echo "scale=4; $sum / $#" | bc)"
  EOF
  chmod +x avg.sh
  ./avg.sh 3 4 4
```

```task
id: ar-table
title: A times table
goal: |
  Write `~/lab/scripting-basics/arithmetic/table.sh`, an executable Bash script that prints the times table of the number it is given, from 1 to 10, one line each, in the form `3 x 7 = 21`. `./table.sh 7` prints ten lines, from `1 x 7 = 7` to `10 x 7 = 70`.
setup: |
  mkdir -p /home/learner/lab/scripting-basics/arithmetic
  cd /home/learner/lab/scripting-basics/arithmetic && rm -f table.sh
hints:
  - '`for (( i = 1; i <= 10; i++ ))` counts from 1 to 10; so does `for i in $(seq 10)`.'
  - 'In the loop, `echo "$i x $1 = $(( i * $1 ))"`.'
checks:
  - name: the table of 7
    run: cd /home/learner/lab/scripting-basics/arithmetic && ./table.sh 7 2>&1
    expect: |
      1 x 7 = 7
      2 x 7 = 14
      3 x 7 = 21
      4 x 7 = 28
      5 x 7 = 35
      6 x 7 = 42
      7 x 7 = 49
      8 x 7 = 56
      9 x 7 = 63
      10 x 7 = 70
  - name: the table of 12, first and last lines
    run: cd /home/learner/lab/scripting-basics/arithmetic && ./table.sh 12 2>&1 | sed -n '1p;$p'
    expect: |
      1 x 12 = 12
      10 x 12 = 120
solution: |
  cd ~/lab/scripting-basics/arithmetic
  printf '%s\n' '#!/bin/bash' 'for (( i = 1; i <= 10; i++ )); do' '  echo "$i x $1 = $(( i * $1 ))"' 'done' > table.sh
  chmod +x table.sh
  ./table.sh 7
```
