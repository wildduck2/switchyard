---
id: reading-diagnostics
title: Reading a diagnostic
summary: "A compiler error has a fixed shape: place, severity, message, and a caret under the token. Learn to read it part by part, then fix five of the most common errors from the message alone."
minutes: 15
objectives:
  - Read a diagnostic's place, severity, message and caret as separate parts
  - Fix five common errors from the message, including one the compiler can report a line late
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
read the compiler, before the program runs at all. A diagnostic looks dense the first
time, but it has a fixed shape, and once you can take it apart you will fix most
mistakes from the message without guessing. This lesson reads that shape on a missing
semicolon, then walks through four more errors you will meet in your first week.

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

- `semi.c: In function 'main':` is the context, the file and the function the message
  is about.
- `semi.c:5:26` is the place: the file, line 5, column 26.
- `error` is the severity. An error stops the build, and a warning does not. This is
  an error, so no program was written.
- `expected ';' before 'return'` is the message.
- The lines with the `^` caret and the `~` underline show the spot. The caret marks
  where the `;` belongs, GCC prints the `;` it wanted on the line below, and the
  underline marks `return` on line 6, the token it found instead.

Look at where the error is reported. The semicolon is missing from the end of line 5,
and GCC reports line 5, column 26, the gap itself, even though it only noticed the
problem when it reached `return` on the next line. GCC and Clang usually point at the
gap like this. Some cases still point at the next token instead. A missing `;` after a
declaration, such as `int qty = 3`, is reported where the next statement starts, on the
next line, as the exercise in this lesson shows. So when a message makes no sense on
the line it names, look at the line above.

## Four more to recognize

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
so a misspelled variable is an unknown name, not a new variable. The compiler even
guesses the name you meant, `score`, from the names in scope. The note under the error
says that GCC reports each undeclared name only once per function, so a name you
misspelled five times gives one error.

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
included it. Since C99 the language has not allowed a call to an undeclared function,
and Clang reports one as an error. Clang knows that `printf` is a library function, so
it names the function's type, and the note gives the fix, which is to include the
header. When a message says a standard function is undeclared, you forgot its
`#include`.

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
str.c: In function 'main':
str.c:4:12: warning: missing terminating " character
    4 |     printf("hello\n);
      |            ^
str.c:4:12: error: missing terminating " character
    4 |     printf("hello\n);
      |            ^~~~~~~~~~
str.c:5:5: error: expected expression before 'return'
    5 |     return 0;
      |     ^~~~~~
str.c:5:14: error: expected ';' before '}' token
    5 |     return 0;
      |              ^
      |              ;
    6 | }
      | ~
```

One missing `"` produced four messages, a warning and three errors. That is the lesson
inside the lesson: fix the first error and rebuild, instead of trying to fix them all.
The later messages are the compiler losing its place after the real problem, the
unterminated string on line 4. The last one even asks for a `;` that is not missing.
The first error is the true one.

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

There is no caret and no source line, because this message does not come from the
compiler. `checksum` was declared, so the compiler was satisfied and produced an
object file. The linker, `ld`, is the one that could not find a definition, as the
previous lesson showed. `undefined reference` always means a name with no body: a
function you forgot to write, or an object file or library you forgot to link.

```quiz
id: semicolon-line
question: "`int qty = 3` on line 5 has no semicolon, and GCC reports `6:5: error: expected ',' or ';' before 'printf'`. Why does it point at line 6?"
options:
  - text: After a declaration, GCC notices the gap only at the next token, `printf` on line 6.
    correct: true
    why: A declaration could go on with a comma, so GCC reads the next token before it reports, and the real fix is a line earlier.
  - text: The semicolon belongs on line 6.
    why: It belongs at the end of line 5. The compiler reports where it tripped, at the next token.
  - text: Line numbers in C errors are always off by one.
    why: They are exact. Here the message points at the token where the missing `;` was detected.
  - text: "`printf` is itself the error."
    why: "`printf` is fine. It is the first thing the compiler saw after the missing semicolon."
explain: "GCC and Clang usually point at the gap itself, but after a declaration GCC reports the next token. When a message makes no sense on the line it names, read the line above."
```

```quiz
id: first-error
question: "One unterminated string produced `missing terminating \" character` and then `expected expression before 'return'`. What should you do?"
options:
  - text: Fix the first error, the unterminated string, and rebuild. The second was a knock-on effect.
    correct: true
    why: After a real error the compiler loses its place, so later messages are often noise that clears once the first is fixed.
  - text: Fix all the errors at once before rebuilding.
    why: The later errors are usually caused by the first. Fixing it often removes them, and fixing them blindly wastes effort.
  - text: Start from the last error, since it is closest to the end.
    why: The first error is the real one here. The last is the compiler recovering badly from it.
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
  - "After a declaration, GCC reports a missing `;` at the next token, on the next line, so look one line up."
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
built, so it reports the failure in its own words:

```console
$ cy-run .
build failed: -Wunused-variable
```

That line says the build did not finish, and it lists the warning flags that fired,
here `-Wunused-variable`. It does not show the error that stopped the build. To see
what the compiler said, build the file yourself and read it:

```console
$ gcc main.c -o receipt
main.c: In function 'main':
main.c:6:5: error: expected ',' or ';' before 'printf'
    6 |     printf("%d\n", price * quantity);
      |     ^~~~~~
```

So when a grader says a build failed, run `gcc` on the file and read the real
diagnostic, with its line and caret. The grader checks your result, and the compiler
tells you what is wrong.
````
