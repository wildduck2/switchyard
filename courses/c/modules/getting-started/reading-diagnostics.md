---
id: reading-diagnostics
title: Reading a diagnostic
summary: "A compiler error has a fixed shape: place, severity, message, and a caret under the token. Learn to read it part by part, then fix five of the most common errors from the message alone."
minutes: 15
objectives:
  - Read a diagnostic's place, severity, message and caret as separate parts
  - Fix five common errors from the message, including one the compiler reports a line late
  - Tell a compiler error from a linker error by how the message reads
sources:
  - title: "Clang: Expressive Diagnostics"
    url: https://clang.llvm.org/diagnostics.html
  - title: "GCC: Options to Control Diagnostic Messages Formatting"
    url: https://gcc.gnu.org/onlinedocs/gcc/Diagnostic-Message-Formatting-Options.html
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "cppreference: C language"
    url: https://en.cppreference.com/w/c/language
    kind: reference
    note: When a message names a rule you do not recognize, look the construct up here.
---

In a language with exceptions, you read a stack trace after the program runs. In C you
read the compiler, before it runs at all. A diagnostic looks dense the first time, but
it has a fixed shape, and once you can take it apart you will fix most mistakes from
the message without guessing. This lesson reads that shape, then walks five errors you
will hit in your first week.

## The shape of a message

Leave a semicolon off a statement:

```c
#include <stdio.h>

int main(void) {
    int items = 3;
    printf("%d\n", items)
    return 0;
}
```

```console
$ gcc semi.c -o semi
semi.c: In function 'main':
semi.c:5:26: error: expected ';' before 'return'
    5 |     printf("%d\n", items)
      |                          ^
      |                          ;
    6 |     return 0;
      |     ~~~~~~
```

Read it in order:

- `semi.c: In function 'main'` is the context: which file, and where inside it.
- `semi.c:5:26` is the place: file, line 5, column 26.
- `error` is the severity. An **error** stops the build; a **warning** does not. This
  is an error, so no program was written.
- `expected ';' before 'return'` is the message.
- The lines with the `^` caret and the `~` underline show the spot: the caret marks
  where the `;` belongs, and GCC even prints the `;` it wanted on the line below.

One thing to notice now and remember forever: the error is reported on line 5, but the
semicolon is missing from the *end* of line 5, and the compiler only noticed when it
reached `return` on the next line. A missing semicolon is almost always reported at
the token *after* the gap. When a message makes no sense on the line it names, look at
the line above.

## Five to recognize

### 1. A name you spelled wrong

```c
#include <stdio.h>

int main(void) {
    int score = 95;
    printf("%d\n", scoer);
    return 0;
}
```

```console
$ gcc typo.c -o typo
typo.c: In function 'main':
typo.c:5:20: error: 'scoer' undeclared (first use in this function); did you mean 'score'?
    5 |     printf("%d\n", scoer);
      |                    ^~~~~
      |                    score
typo.c:5:20: note: each undeclared identifier is reported only once for each function it appears in
```

`undeclared` means the compiler has never seen this name. C declares nothing for you,
so a misspelled variable is not a new variable, it is an unknown one. The compiler
even guesses the name you meant, `score`, from the ones in scope.

### 2. A function with no header

```c
int main(void) {
    printf("hello\n");
    return 0;
}
```

```console
$ clang noinc.c -o noinc
noinc.c:2:5: error: call to undeclared library function 'printf' with type 'int (const char *, ...)'; ISO C99 and later do not support implicit function declarations [-Wimplicit-function-declaration]
    2 |     printf("hello\n");
      |     ^
noinc.c:2:5: note: include the header <stdio.h> or explicitly provide a declaration for 'printf'
1 error generated.
```

`printf` is real, but its declaration lives in `<stdio.h>`, and this file never
included it. Modern C makes calling an **undeclared function** an error, and the note
tells you the fix outright: include the header. When a message says a standard
function is undeclared, you forgot its `#include`.

### 3. A string with no closing quote

```c
#include <stdio.h>

int main(void) {
    printf("hello\n);
    return 0;
}
```

```console
$ gcc str.c -o str
str.c:4:12: warning: missing terminating " character
    4 |     printf("hello\n);
      |            ^
str.c:4:12: error: missing terminating " character
    4 |     printf("hello\n);
      |            ^~~~~~~~~~
str.c:5:5: error: expected expression before 'return'
    5 |     return 0;
      |     ^~~~~~
```

One missing `"` produced three messages. This is the lesson inside the lesson: fix the
*first* error and rebuild, do not try to fix them all. The later messages
(`expected expression before 'return'`) are the compiler losing its place after the
real problem, the unterminated string on line 4. The first error is the true one.

### 4. A linker error reads differently

```c
#include <stdio.h>

int checksum(int value);

int main(void) {
    printf("%d\n", checksum(64));
    return 0;
}
```

```console
$ gcc link2.c -o link2
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccdZ4oyW.o: in function `main':
link2.c:(.text+0xe): undefined reference to `checksum'
collect2: error: ld returned 1 exit status
```

Notice what is missing: no line number you wrote, no caret, no source. That is because
this is not the compiler. `checksum` was declared, so the compiler was satisfied and
produced an object file; the **linker** (`ld`) is the one that could not find a
definition, as the previous lesson showed. `undefined reference` always means a name
with no body: a function you forgot to write, or an object file or library you forgot
to link.

```quiz
id: semicolon-line
question: "A missing semicolon at the end of line 5 is reported as `6:5: error: expected ';' before 'return'`. Why does it point at line 6?"
options:
  - text: The compiler only noticed the gap when it reached the next token, `return` on line 6.
    correct: true
    why: A missing `;` is reported at the token after the gap, so the real fix is often a line earlier.
  - text: The semicolon actually belongs on line 6.
    why: It belongs at the end of line 5; the compiler reports where it tripped, which is the next token.
  - text: Line numbers in C errors are always off by one.
    why: They are exact; this case points one token ahead because that is where the missing `;` was detected.
  - text: "`return` is itself the error."
    why: "`return` is fine; it is just the first thing the compiler saw after the missing semicolon."
explain: "When a message makes no sense on the line it names, read the line above. A missing separator is caught at the next token."
```

```quiz
id: first-error
question: "One unterminated string produced `missing terminating \" character` and then `expected expression before 'return'`. What should you do?"
options:
  - text: Fix the first error, the unterminated string, and rebuild; the second was a knock-on effect.
    correct: true
    why: After a real error the compiler loses its place, so later messages are often noise that clears once the first is fixed.
  - text: Fix all the errors at once before rebuilding.
    why: The later errors are usually caused by the first; fixing it often removes them, and fixing them blindly wastes effort.
  - text: Start from the last error, since it is closest to the end.
    why: The first error is the real one here; the last is the compiler recovering badly from it.
  - text: Add a semicolon before `return`, as the second message asks.
    why: That treats a symptom. The cause is the missing `\"` on the line above.
explain: "Fix the first error and rebuild. In C, cascading messages after a real error are common and usually vanish together."
```

## Fix it from the message

```task
id: fix-from-message
title: Read the errors and fix them
goal: |
  `~/lab/getting-started/receipt` has a `main.c` with two mistakes from this lesson: a
  missing semicolon and a name that does not match its declaration. Build it with
  `gcc main.c -o receipt` to read the messages, fix both, and make it print exactly:

  ```
  60
  ```

  Fix the first error the compiler reports, rebuild, then fix what remains. The check
  uses `cy-run`, which builds `main.c` and runs it.
hints:
  - "A missing `;` is reported at the token on the *next* line; look one line up."
  - "`undeclared` means the name does not match anything in scope. Compare it with the variable you declared."
folder: /home/learner/lab/getting-started/receipt
setup: |
  mkdir -p /home/learner/lab/getting-started/receipt
  if [ ! -f /home/learner/lab/getting-started/receipt/main.c ]; then
    cat > /home/learner/lab/getting-started/receipt/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int price = 20;
      int qty = 3
      printf("%d\n", price * quantity);
      return 0;
  }
  C
  fi
checks:
  - name: the program prints the total
    run: cy-run /home/learner/lab/getting-started/receipt
    expect: "60"
solution: |
  cd /home/learner/lab/getting-started/receipt
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int price = 20;
      int qty = 3;
      printf("%d\n", price * qty);
      return 0;
  }
  C
  gcc main.c -o receipt
  ./receipt
```

````mistakes
When a build fails, the course's `cy-run` grader cannot run a program that was not
built, so it reports the failure in its own words rather than the compiler's:

```console
$ cy-run .
build failed: -Wunused-variable
```

That line is the grader telling you the build did not finish; it is not the error you
need. To see what the compiler actually said, build the file yourself and read it:

```console
$ gcc main.c -o receipt
main.c: In function 'main':
main.c:6:5: error: expected ',' or ';' before 'printf'
    6 |     printf("%d\n", price * quantity);
      |     ^~~~~~
```

The habit to build is this: when a grader says a build failed, run `gcc` on the file
and read the real diagnostic, line and caret and all. The grader checks your result;
the compiler tells you why.
````
