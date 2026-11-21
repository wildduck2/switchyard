---
id: environment
title: The environment
summary: Every process carries a set of name=value strings, the environment, which you read with getenv, change with setenv, walk through environ, and pass on to the children you exec.
minutes: 15
objectives:
  - Read an environment variable with getenv and handle its absence
  - Change the environment with setenv and unsetenv behind a feature-test macro
  - Explain how a child inherits the environment across fork and exec
sources:
  - title: "environ(7) manual page"
    url: https://man7.org/linux/man-pages/man7/environ.7.html
  - title: "cppreference: getenv"
    url: https://en.cppreference.com/w/c/program/getenv
  - title: "setenv(3) manual page"
    url: https://man7.org/linux/man-pages/man3/setenv.3.html
resources:
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: The Program Execution chapter covers arguments and the environment together.
---

Alongside its arguments, every process is handed a second, larger set of strings, the
*environment*, a list of `NAME=value` pairs the process inherits from whoever started it.
`PATH`, `HOME` and `LANG` are environment variables, and they are how a program is configured
without touching its command line. A service reads `PORT` from the environment, and a build
tool reads `CC`. This lesson covers the four ways C touches that list, and the one fact that
ties this module together. A child inherits the environment, so changing it before you
`exec` is how you configure the program you are about to run.

## Reading a variable with getenv

`getenv(name)` looks up one variable and returns a pointer to its value, or a null pointer if
it is not set. It is standard C, in `<stdlib.h>`, so it needs no feature macro. The null case
is not an error to handle with `errno`. It means the variable is absent, and a well-written
program has a fallback ready:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    const char *home = getenv("HOME");
    const char *missing = getenv("NO_SUCH_VAR");
    printf("HOME=%s\n", home ? home : "(unset)");
    printf("NO_SUCH_VAR=%s\n", missing ? missing : "(unset)");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
HOME=/home/learner
NO_SUCH_VAR=(unset)
```

`HOME` was set by the shell, so `getenv` returned its value. `NO_SUCH_VAR` was not, so
`getenv` returned null and the `missing ? missing : "(unset)"` guard caught it. Never pass
`getenv`'s result straight to `printf("%s", ...)` without that check. A null pointer there is
undefined behaviour, and the variable being unset is the normal case, not a rare one. The
pointer `getenv` hands back also belongs to the environment, not to you. Read it, but do not
free it or hold it across a `setenv` that might move it.

## Changing the environment

Reading is standard C, and changing is POSIX. `setenv(name, value, overwrite)` adds or
updates a variable, and `unsetenv(name)` removes one. Because they are POSIX and not ISO C,
strict `-std=c23` hides their declarations unless you ask for the POSIX definitions with a
*feature-test macro*, by defining `_POSIX_C_SOURCE` before any include:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    setenv("SERVICE", "cache", 1);          // 1 = overwrite if present
    printf("SERVICE=%s\n", getenv("SERVICE"));
    setenv("SERVICE", "db", 0);             // 0 = keep existing value
    printf("SERVICE=%s\n", getenv("SERVICE"));
    unsetenv("SERVICE");
    printf("SERVICE=%s\n", getenv("SERVICE") ? getenv("SERVICE") : "(unset)");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
SERVICE=cache
SERVICE=cache
SERVICE=(unset)
```

The first `setenv` with `overwrite` of 1 set `SERVICE` to `cache`. The second, with
`overwrite` of 0, found `SERVICE` already set and left it alone, which is why the second line
is still `cache`, not `db`. The overwrite flag is exactly that choice, replace or keep. Then
`unsetenv` removed it, so the last `getenv` returned null. The `_POSIX_C_SOURCE` line is not
decoration. Leave it off, and the compiler rejects the program, because under the C standard
these functions do not exist. You are asking for the POSIX layer on top.

## environ: the whole list

The environment is stored as a null-terminated array of `char *` strings, and you can reach
the array itself through the global `environ`, declared `extern char **environ;`. Each entry
is one `"NAME=value"` string, and the array ends with a null pointer, the same shape as
`argv`:

```c
#include <stdio.h>

extern char **environ;

int main(void) {
    int shown = 0;
    for (char **e = environ; *e; e++) {
        puts(*e);
        if (++shown == 3) break;      // first three only, to keep output short
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
HOSTNAME=node3
HOME=/home/learner
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
```

Your first three will differ, because the order and the values come from whatever started
the shell. Walking `environ` is how a program lists or copies the whole environment, for
example to pass a filtered version to a child. The loop stops at the null pointer that ends
the array, just as a string loop stops at `'\0'`.

## A child inherits the environment

This is the payoff. When you `fork`, the child gets a copy of the environment, and when you
`exec`, the new program keeps whatever environment the process had, because the `exec` forms
without an `e` pass the current `environ` through. So setting a variable in the parent before
exec configures the child:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    setenv("GREETING", "hello-from-parent", 1);
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }
    if (pid == 0) {
        char *argv[] = { "printenv", "GREETING", nullptr };
        execvp("printenv", argv);
        perror("execvp");
        _exit(127);
    }
    waitpid(pid, nullptr, 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
hello-from-parent
```

The parent set `GREETING`, then forked and exec'd `printenv`, a program the parent did not
write. `printenv` read `GREETING` from its own environment and printed it, because it
inherited the variable the parent set. That inheritance is the model. A process configures
its children through the environment it hands them, and `setenv` before `exec` is how it
writes that configuration.

```quiz
id: getenv-null
question: "`getenv(\"PORT\")` is called when `PORT` is not set. What does it return, and what must you do?"
options:
  - text: A null pointer, so you must check for null before using it, typically with a fallback value.
    correct: true
    why: An unset variable is the normal case. getenv returns null, and you supply a default instead of dereferencing it.
  - text: An empty string, which is safe to print directly.
    why: It returns a null pointer, not an empty string, and printing that with %s is undefined.
  - text: It sets errno to ENOENT and returns null.
    why: getenv does not report through errno. A null return means the variable is unset.
  - text: It aborts the program if the variable is missing.
    why: It returns null quietly, and handling the absence is the caller's job.
explain: "`getenv` returns null for an unset variable. That is the expected case, so check the result and fall back rather than passing null to `printf`."
```

```quiz
id: setenv-feature-macro
question: "Under `gcc -std=c23`, a program calls `setenv` but gets `implicit declaration of function 'setenv'`. What is missing?"
options:
  - text: A feature-test macro such as `#define _POSIX_C_SOURCE 200809L` before the includes.
    correct: true
    why: setenv is POSIX, not ISO C, and strict -std=c23 hides it until you request the POSIX definitions.
  - text: "`#include <string.h>`, where setenv is declared."
    why: setenv is declared in `<stdlib.h>`, but only when the POSIX feature macro is defined.
  - text: The `-lenv` linker flag.
    why: There is no such library, and the symbol is in the C library. The declaration is what is hidden.
  - text: Nothing, because setenv does not exist in C23.
    why: It exists as a POSIX function, and you enable its declaration with a feature-test macro.
explain: "`setenv` and `unsetenv` are POSIX. Strict `-std=c23` defines `__STRICT_ANSI__`, which hides them until you define `_POSIX_C_SOURCE` before the headers."
```

## Read config with a fallback

```task
id: config-or
title: Write config_or, a getenv with a default
goal: |
  In `~/lab/processes/config`, implement `const char *config_or(const char *name,
  const char *fallback)` in `config.c`, declared in `config.h`. It returns the value
  of the environment variable `name` if it is set, and `fallback` otherwise. Use
  `getenv` and return the fallback when it yields null.
hints:
  - "`const char *v = getenv(name); return v ? v : fallback;`"
  - "`getenv` is standard C, so this file needs no feature-test macro."
  - Return the pointer straight from getenv, and do not copy or free it.
folder: /home/learner/lab/processes/config
setup: |
  mkdir -p /home/learner/lab/processes/config
  cd /home/learner/lab/processes/config
  [ -f config.h ] || cat > config.h <<'H'
  #ifndef CONFIG_H
  #define CONFIG_H
  const char *config_or(const char *name, const char *fallback);
  #endif
  H
  [ -f config.c ] || cat > config.c <<'C'
  #include <stdlib.h>
  #include "config.h"

  const char *config_or(const char *name, const char *fallback) {
      (void)name;
      return fallback;   /* TODO: return getenv(name) if set, else fallback */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "config.h"

  int main(void) {
      printf("%s\n", config_or("WIDGET_PORT", "8080"));
      return 0;
  }
  C
checks:
  - name: it returns the value when set and the fallback when not
    run: |
      cy-test /home/learner/lab/processes/config <<'T'
      #define _POSIX_C_SOURCE 200809L
      #include <cy/assert.h>
      #include <stdlib.h>
      #include "config.h"
      CY_TEST(fallback) {
          unsetenv("WIDGET_PORT");
          CY_ASSERT_STR(config_or("WIDGET_PORT", "8080"), "8080");
      }
      CY_TEST(set) {
          setenv("WIDGET_PORT", "9000", 1);
          CY_ASSERT_STR(config_or("WIDGET_PORT", "8080"), "9000");
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/processes/config
  cat > config.c <<'C'
  #include <stdlib.h>
  #include "config.h"

  const char *config_or(const char *name, const char *fallback) {
      const char *v = getenv(name);
      return v ? v : fallback;
  }
  C
  cy-build .
```

````mistakes
The `const` on the variable that holds `getenv`'s result is a promise worth keeping. The value
points into the environment's own storage, and the C standard says a program shall not modify
the string `getenv` returns. `readonly.c` tries to edit it in place:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    const char *home = getenv("HOME");
    home[0] = 'x';                /* try to edit the value in place */
    printf("%s\n", home);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra readonly.c -o readonly
readonly.c: In function 'main':
readonly.c:6:13: error: assignment of read-only location '*home'
    6 |     home[0] = 'x';                /* try to edit the value in place */
      |             ^
```

`getenv` returns a plain `char *` in C, not a `const` one, so without the `const` on `home` the
compiler would let the write through. The string is still not yours to modify. To change a
variable you call `setenv` with a new value, which manages that storage for you. Store
`getenv`'s result in a `const char *`, as this program does, and the compiler holds you to
it.
````
