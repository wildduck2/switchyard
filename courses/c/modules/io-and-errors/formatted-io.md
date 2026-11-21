---
id: formatted-io
title: Formatted I/O
summary: "printf turns values into text through conversion specifiers, and scanf turns text back into values, but scanf's return value, leftover input and silent type mismatches make it the trap-laden half of the pair."
minutes: 16
objectives:
  - Write printf conversions with width, precision and the right length for the type
  - Read scanf's return value as the count of fields it converted, not success or failure
  - Avoid the leftover-newline and wrong-type traps, and know when to read a whole line instead
sources:
  - title: "cppreference: printf, fprintf"
    url: https://en.cppreference.com/w/c/io/fprintf
  - title: "cppreference: scanf, fscanf, sscanf"
    url: https://en.cppreference.com/w/c/io/fscanf
  - title: "Effective C, 2nd edition: Formatted I/O"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "N3220: the fprintf and fscanf clauses (7.23.6)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
    kind: spec
    note: The exact meaning of every conversion specifier, flag, and length modifier, straight from the standard.
---

The last lesson was about buffers. This one moves values. `printf` takes an `int`, a
`double` or a `size_t` and turns each into text according to a *conversion specifier*, the
`%d`, `%f` or `%zu` in the format string, and `scanf` does the reverse, reading text and
filling variables. `printf` is well behaved. `scanf` is where beginners lose a day, because
it fails quietly. It reports how it did through a return value most people ignore, and it
leaves input behind for the next read to trip over. The safe half comes first.

## printf: specifier, width, precision, length

A conversion specifier is `%`, optional flags, an optional width and precision, an
optional length modifier and the conversion letter. In `printf.c`, a packed IP address and a
transfer rate show the common ones:

```c
#include <stdio.h>
#include <stdint.h>

int main(void) {
    uint32_t addr = 0xC0A80001u;         /* 192.168.0.1 packed into 32 bits */
    double   rate = 42.19875;
    size_t   len  = 1500;

    printf("hex:       %08x\n", addr);
    printf("octet 1:   %u\n", (addr >> 24) & 0xFF);
    printf("rate:      %.2f MB/s\n", rate);
    printf("padded:    |%8zu|\n", len);
    printf("left:      |%-8zu|\n", len);
    printf("plus sign: %+d\n", 7);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra printf.c -o printf
$ ./printf
hex:       c0a80001
octet 1:   192
rate:      42.20 MB/s
padded:    |    1500|
left:      |1500    |
plus sign: +7
```

`%08x` prints hex padded to eight digits with zeros, `%.2f` rounds to two decimals, `%8zu`
right-aligns in a field of eight, and `%-8zu` left-aligns. The `z` in `%zu` is a *length
modifier*, which says the argument is a `size_t`, not an `int`. Matching the length to the
type matters. `%d` for a `size_t` is undefined behaviour, and the compiler says so, here for
`zufmt.c`:

```c
#include <stdio.h>

int main(void) {
    size_t len = sizeof "GET /index.html";
    printf("length is %d\n", len);   /* %d for a size_t */
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra zufmt.c -o zufmt
zufmt.c: In function 'main':
zufmt.c:5:24: warning: format '%d' expects argument of type 'int', but argument 2 has type 'size_t' {aka 'long unsigned int'} [-Wformat=]
    5 |     printf("length is %d\n", len);   /* %d for a size_t */
      |                       ~^     ~~~
      |                        |     |
      |                        int   size_t {aka long unsigned int}
      |                       %ld
```

The last line is GCC's suggested fix. It offers `%ld` because `size_t` is `unsigned long`
on 64-bit Linux, but `%zu` is the portable choice. Use `%zu` for `size_t`, `%ld` for `long`
and `%u` for `unsigned`, and leave `-Wformat`, part of `-Wall`, on, so that a mismatch is a
warning and not a mystery at run time.

## scanf: the return value is a count

`scanf` returns the number of input items it converted and stored, or `EOF` if input ended
first. It does not return the value, and it does not return a boolean. A program that reads
a port must compare that count against the number of fields it asked for, as `count.c`
does:

```c
#include <stdio.h>

int main(void) {
    int port;
    int n = scanf("%d", &port);
    if (n == 1)
        printf("parsed port %d\n", port);
    else
        printf("scanf returned %d: not a number\n", n);
    return 0;
}
```

Feed it a number and the count is 1. Feed it a word, and `%d` matches nothing, the count is
0, and `port` is never assigned:

```console
$ gcc -std=c23 -Wall -Wextra count.c -o count
$ printf '8080\n' | ./count
parsed port 8080
$ printf 'https\n' | ./count
scanf returned 0: not a number
```

That `0` is what matters. Had the code printed `port` without checking, it would have
printed an uninitialized variable, and reading an indeterminate value is undefined behaviour,
not a harmless zero. Always check `scanf`'s return against the field count.

A literal character in the format must match the input exactly. `%dx%d` reads two integers
separated by a literal `x`, and the count tells you how far it got, as in `robust.c`:

```c
#include <stdio.h>

int main(void) {
    int w, h;
    int n = scanf("%dx%d", &w, &h);       /* a dimensions string like 1920x1080 */
    if (n != 2) {
        printf("bad dimensions: scanf matched %d of 2 fields\n", n);
        return 1;
    }
    printf("%d by %d = %d pixels\n", w, h, w * h);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra robust.c -o robust
$ printf '1920x1080\n' | ./robust
1920 by 1080 = 2073600 pixels
$ printf '1920 by 1080\n' | ./robust
bad dimensions: scanf matched 1 of 2 fields
```

The second run read `1920`, then needed an `x` but found a space, so conversion stopped
at one field and the rest of the line was left unread.

## The leftover newline

Most `scanf` conversions skip leading whitespace, but `%d` stops as soon as the number ends
and leaves everything after it, including the newline you typed, in the stream. The next read
picks that newline up. In `leftover.c`, a count is read with `scanf`, then a label is read
with `fgets`:

```c
#include <stdio.h>

int main(void) {
    int count;
    char line[64];
    printf("enter a count, then a label\n");
    scanf("%d", &count);                 /* leaves the newline in the stream */
    fgets(line, sizeof line, stdin);     /* reads that leftover newline, not the label */
    printf("count=%d label=[%s]\n", count, line);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra leftover.c -o leftover
$ printf '3\nGET\n' | ./leftover
enter a count, then a label
count=3 label=[
]
```

The label came out empty with a stray newline, because `fgets` read the `\n` that `%d` left
behind and stopped. The fix is to make the next conversion skip leading whitespace. A space
in a `scanf` format matches any run of whitespace, so `" %63s"` jumps over the leftover
newline before reading, as in `fixed.c`:

```c
#include <stdio.h>

int main(void) {
    int count;
    char label[64];
    scanf("%d", &count);
    scanf(" %63s", label);               /* leading space skips the leftover newline */
    printf("count=%d label=[%s]\n", count, label);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra fixed.c -o fixed
$ printf '3\nGET\n' | ./fixed
count=3 label=[GET]
```

Note the `63` in `%63s`, which leaves room for the terminating `\0` in a 64-byte buffer.
Without a width, `%s` will write past the end of a fixed buffer, the same overflow you met
with `strcpy` in [[arrays-and-strings]]. A bare `%s` in `scanf` is never safe.

```tip
When input comes in lines, skip `scanf` and read a whole line with `fgets`, then parse it
with `sscanf` or the `strtol` family. `sscanf` has the same conversions as `scanf` but reads
from a string you already hold, so a bad line cannot derail the next read. You discard the
line and move on.
```

## Check yourself

```quiz
id: scanf-return
question: "`int n = scanf(\"%d %d\", &a, &b);` is given the input `42 hello`. What is `n`, and which variables are set?"
options:
  - text: "`n` is 1, `a` is 42 and `b` is untouched."
    correct: true
    why: scanf converts 42 into a, then %d fails on 'hello', so it stops having stored one item and returns 1.
  - text: "`n` is 2, `a` is 42 and `b` is 0."
    why: The second conversion never succeeds, so b is not stored and the count is 1, not 2.
  - text: "`n` is 0, and neither is set."
    why: The first %d does match 42 and stores it, so the count is at least 1.
  - text: "`n` is `EOF`, because the input is malformed."
    why: EOF is returned only when input ends before any conversion, and here one conversion succeeded, so n is 1.
explain: "`scanf` returns the count of items stored. It stores 42 into `a`, fails to convert `hello` as an integer, and returns 1, leaving `b` unset."
```

```quiz
id: length-modifier
question: Which `printf` call correctly prints a `size_t` value `len`?
options:
  - text: "`printf(\"%zu\\n\", len);`"
    correct: true
    why: The z length modifier matches size_t, and u prints it as an unsigned decimal.
  - text: "`printf(\"%d\\n\", len);`"
    why: "`%d` expects an int, and passing a size_t is a -Wformat warning and undefined behaviour."
  - text: "`printf(\"%lu\\n\", len);`"
    why: That happens to work where size_t is unsigned long, but it is not guaranteed, and %zu is the portable specifier.
  - text: "`printf(\"%s\\n\", len);`"
    why: "`%s` expects a char pointer and would treat the number as an address, reading wild memory."
explain: "`size_t` has its own length modifier, `z`. `%zu` is correct on every platform, and `%lu` only coincides with it where the types happen to match."
```

## Build it yourself

```task
id: parse-dims
title: Parse a dimensions line robustly
goal: |
  In `~/lab/io-and-errors/dims`, write `main.c` that reads one line like `1920x1080`
  from standard input and prints the pixel count, `width * height`, on its own line. If
  the line is not two numbers separated by `x`, print exactly `bad input` instead. Use
  the return value of a `scanf`-family call to decide. The two checks pipe a good line
  and a bad line in:

  ```
  1920x1080  ->  2073600
  1920*1080  ->  bad input
  ```
hints:
  - "`scanf(\"%d x %d\", &w, &h)` returns the number of fields it converted, so require 2."
  - "The product of two values up to a few thousand fits in a plain `int`."
  - "Print `bad input` when the count is not 2, and return from main either way."
folder: /home/learner/lab/io-and-errors/dims
setup: |
  mkdir -p /home/learner/lab/io-and-errors/dims
  cd /home/learner/lab/io-and-errors/dims
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int w, h;
      /* TODO: read "WxH", print w*h, or print "bad input" */
      (void)w; (void)h;
      return 0;
  }
  C
checks:
  - name: a good line prints the pixel count
    run: printf '1920x1080\n' | cy-run /home/learner/lab/io-and-errors/dims
    expect: "2073600"
  - name: a line without x prints bad input
    run: printf '1920*1080\n' | cy-run /home/learner/lab/io-and-errors/dims
    expect: bad input
  - name: a line with one number prints bad input
    run: printf '1920\n' | cy-run /home/learner/lab/io-and-errors/dims
    expect: bad input
solution: |
  cd /home/learner/lab/io-and-errors/dims
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int w, h;
      if (scanf("%dx%d", &w, &h) == 2)
          printf("%d\n", w * h);
      else
          printf("bad input\n");
      return 0;
  }
  C
  cy-build .
```

````mistakes
The single most common `scanf` bug is forgetting the `&`. A conversion stores through a
pointer, so `scanf("%d", port)` passes the value of `port` where its address was needed, and
the library writes to whatever address that value happens to be. Here is `noamp.c`:

```c
#include <stdio.h>
int main(void) {
    int port;
    scanf("%d", port);     /* should be &port */
    printf("%d\n", port);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra noamp.c -o noamp
noamp.c: In function 'main':
noamp.c:4:13: warning: format '%d' expects argument of type 'int *', but argument 2 has type 'int' [-Wformat=]
    4 |     scanf("%d", port);     /* should be &port */
      |            ~^   ~~~~
      |             |   |
      |             |   int
      |             int *
noamp.c:4:5: warning: 'port' is used uninitialized [-Wuninitialized]
    4 |     scanf("%d", port);     /* should be &port */
      |     ^~~~~~~~~~~~~~~~~
noamp.c:3:9: note: 'port' was declared here
    3 |     int port;
      |         ^~~~
```

Two warnings name the whole bug. The `%d` wanted an `int *` and got an `int`, and `port` was
read, to produce that bogus address, before it was ever set. Build with `-Wall` and this
never reaches run time, where it would be a crash or silent corruption. Arrays are the
exception worth remembering. An array name like `label` in `scanf("%63s", label)` already
converts to an address, so it takes no `&`.
````
