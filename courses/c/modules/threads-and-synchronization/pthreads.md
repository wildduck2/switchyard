---
id: pthreads
title: pthreads
summary: "Start threads with pthread_create, wait for them with pthread_join, and pass data in and out without sharing a variable by accident."
minutes: 18
objectives:
  - Create and join threads with pthread_create and pthread_join
  - Give each thread its own argument instead of a shared, changing one
  - Carry a result back out, through a per-thread slot or the thread's return value
sources:
  - title: "man 3 pthread_create"
    url: https://man7.org/linux/man-pages/man3/pthread_create.3.html
  - title: "man 3 pthread_join"
    url: https://man7.org/linux/man-pages/man3/pthread_join.3.html
  - title: "cppreference: Concurrency support <threads.h>"
    url: https://en.cppreference.com/w/c/thread
resources:
  - title: "pthreads(7): overview of POSIX threads"
    url: https://man7.org/linux/man-pages/man7/pthreads.7.html
    kind: reference
    note: The whole POSIX threads interface in one page, with the compile and link notes.
---

A packet arrives split across four buffers, and you want all four summed at once, on four
cores, not one after another. That is a job for threads, more than one flow of execution
inside the same process, sharing its memory. C has no thread keyword. On Linux the threads
come from *POSIX threads*, or pthreads, declared in `<pthread.h>`. They used to need
`-lpthread` on the link line, and since glibc 2.34 they live in the C library itself, though
`-lpthread` is still accepted and this module keeps it for portability. This module uses
pthreads throughout, and [[the-standard-library]] showed the smaller C11 `<threads.h>`
interface, which is the same ideas with different names. The hard part is never starting a
thread. It is handing data to it, and getting an answer back, without two threads treading on
the same memory.

## Start one, wait for it

A thread runs a function you name. The function has a fixed shape, taking one `void *` and
returning one `void *`. You start it with `pthread_create`, and you wait for it to finish with
`pthread_join`. Joining is not optional. It is how you know the thread is done, and it
reclaims the thread's resources. A thread you never join or detach is a leak, and returning
from `main` while threads are still working ends the whole process, killing them mid-task.

In `sum.c`, four threads each sum a slice of one array. Each thread writes its partial into
its own slot, so no two threads ever touch the same memory, and no lock is needed.

```c
#include <stdio.h>
#include <pthread.h>

#define NT 4
#define N  20

struct slice { const long *data; int from, to; long sum; };

static void *add_slice(void *arg) {
    struct slice *s = arg;              /* this thread's own argument */
    s->sum = 0;
    for (int i = s->from; i < s->to; i++) s->sum += s->data[i];
    return NULL;                        /* result left in s->sum */
}

int main(void) {
    long packet[N];
    for (int i = 0; i < N; i++) packet[i] = i + 1;   /* 1..20, sum 210 */

    pthread_t th[NT];
    struct slice sl[NT];
    int span = N / NT;
    for (int t = 0; t < NT; t++) {
        sl[t] = (struct slice){ packet, t * span, (t + 1) * span, 0 };
        pthread_create(&th[t], NULL, add_slice, &sl[t]);
    }

    long total = 0;
    for (int t = 0; t < NT; t++) {
        pthread_join(th[t], NULL);     /* wait, then read the slot it filled */
        total += sl[t].sum;
    }
    printf("total = %ld (expected 210)\n", total);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra sum.c -o sum -lpthread
$ ./sum
total = 210 (expected 210)
```

`pthread_create(&th[t], NULL, add_slice, &sl[t])` fills `th[t]` with a `pthread_t`, a handle
to the new thread. The `NULL` asks for default attributes, `add_slice` is the function it runs,
and `&sl[t]` is the one argument passed to it. The threads run while `main` keeps going.
`pthread_join(th[t], NULL)` blocks until thread `t` has returned, so by the time the loop reads
`sl[t].sum` that thread has finished writing it. The answer is exactly 210 on every run,
because the slices do not overlap. Disjoint memory needs no synchronization at all, and that
is the cheapest kind of correct.

## Each thread needs its own argument

The argument is a single `void *`, so you pass a pointer to the data you want the thread to
see. The trap is passing a pointer to something that keeps changing. `badarg.c` makes the most
common first mistake in C threading, passing the address of the loop counter:

```c
#include <pthread.h>
#include <stdio.h>

static void *say(void *arg) {
    int id = *(int *)arg;              /* reads through a shared, changing pointer */
    printf("thread sees id %d\n", id);
    return NULL;
}

int main(void) {
    pthread_t th[4];
    for (int i = 0; i < 4; i++)
        pthread_create(&th[i], NULL, say, &i);   /* BUG: every thread shares &i */
    for (int i = 0; i < 4; i++)
        pthread_join(th[i], NULL);
    return 0;
}
```

Every thread got `&i`, the same address, and `i` races ahead in the creating loop while the
threads start up. So each thread reads whatever `i` happens to hold when it runs, not the value
it was "given". The output is wrong and different every run:

```console
$ gcc -std=c23 -Wall -Wextra badarg.c -o badarg -lpthread
$ ./badarg
thread sees id 2
thread sees id 2
thread sees id 2
thread sees id 4
$ ./badarg
thread sees id 1
thread sees id 4
thread sees id 4
thread sees id 4
```

IDs repeat, IDs go missing, and `4` appears although the loop only counts to 3, because by the
time a thread reads `i`, the loop has already incremented it past the end. Strictly, the
threads also read `i` after its loop has ended and its lifetime is over, which is undefined
behaviour. The fix is what the first program did. Give each thread a pointer to its own
element of an array, `&sl[t]`, whose value no one else changes. A pointer into a per-thread
slot is safe, and a pointer to a shared, moving variable is not.

## Getting a value back out

There are two ways to return a result. The first is the one above, where the thread writes into
a slot the caller reads after joining. The second is the thread's return value, which
`pthread_join` hands back through its second argument, a `void **`. For a small result you can
carry an integer through the pointer with `intptr_t`, as `retval.c` does:

```c
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>

static void *square(void *arg) {
    intptr_t n = (intptr_t)arg;        /* the argument carried as an integer */
    return (void *)(intptr_t)(n * n);  /* and the result carried back the same way */
}

int main(void) {
    pthread_t t;
    pthread_create(&t, NULL, square, (void *)(intptr_t)9);
    void *ret;
    pthread_join(t, &ret);             /* join writes the thread's return value here */
    printf("9 squared is %ld\n", (long)(intptr_t)ret);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra retval.c -o retval -lpthread
$ ./retval
9 squared is 81
```

`intptr_t` from `<stdint.h>` is an integer type wide enough to hold a pointer, so casting an
integer through `void *` and back gives the same value, for values that fit. For anything
bigger than a scalar, do not return a pointer to a local variable of the thread function,
because that memory is gone the moment the thread returns. Return a pointer to `malloc`ed
memory, which the joiner frees, or write into a caller-provided slot, as `add_slice` did.

## When the signature is wrong

The thread function must be exactly `void *(*)(void *)`. Give `pthread_create` a function of
another shape, such as one returning `int` as in `sig.c`, and both compilers reject it, but
they name the category differently:

```c
#include <pthread.h>
#include <stdio.h>

static int worker(void *arg) {         /* wrong: returns int, not void * */
    (void)arg;
    return 0;
}

int main(void) {
    pthread_t t;
    pthread_create(&t, NULL, worker, NULL);
    pthread_join(t, NULL);
    return 0;
}
```

GCC:

```console
$ gcc -std=c23 -Wall -Wextra sig.c -o sig -lpthread
sig.c: In function 'main':
sig.c:11:30: error: passing argument 3 of 'pthread_create' from incompatible pointer type [-Wincompatible-pointer-types]
   11 |     pthread_create(&t, NULL, worker, NULL);
      |                              ^~~~~~
      |                              |
      |                              int (*)(void *)
In file included from sig.c:1:
/usr/include/pthread.h:204:36: note: expected 'void * (*)(void *)' but argument is of type 'int (*)(void *)'
  204 |                            void *(*__start_routine) (void *),
      |                            ~~~~~~~~^~~~~~~~~~~~~~~~~~~~~~~~~
sig.c:4:12: note: 'worker' declared here
    4 | static int worker(void *arg) {         /* wrong: returns int, not void * */
      |            ^~~~~~
```

Clang:

```console
$ clang -std=c23 -Wall -Wextra sig.c -o sig -lpthread
sig.c:11:30: error: incompatible function pointer types passing 'int (void *)' to parameter of type 'void *(*)(void *)' [-Wincompatible-function-pointer-types]
   11 |     pthread_create(&t, NULL, worker, NULL);
      |                              ^~~~~~
/usr/include/pthread.h:204:15: note: passing argument to parameter '__start_routine' here
  204 |                            void *(*__start_routine) (void *),
      |                                    ^
1 error generated.
```

Both point at the third argument and show the type they expected. GCC calls it
`-Wincompatible-pointer-types`, and Clang has a flag for function pointers,
`-Wincompatible-function-pointer-types`. The C standard requires a diagnostic for this
mismatch, and GCC 14 and current Clang make it an error by default, so write the function to
return `void *`.

```quiz
id: why-join
question: Why must you join (or detach) every thread you create?
options:
  - text: Joining waits until the thread has finished and reclaims its resources, and a thread never joined nor detached is a leak.
    correct: true
    why: pthread_join blocks until the thread returns and frees its bookkeeping, and reading its result is only safe afterward.
  - text: Joining is what starts the thread running.
    why: pthread_create starts it, and the thread runs before you join.
  - text: Without a join the thread never gets any CPU time.
    why: The thread runs as soon as it is created, and join only waits for it to end.
  - text: Joining is only needed when the thread returns a value.
    why: Even a thread returning NULL must be joined or detached, or its resources leak.
explain: "pthread_join blocks until the thread ends and reclaims it. It is also the point after which reading what the thread wrote is safe."
```

```quiz
id: trace-shared-arg
question: "A loop runs `for (int i=0;i<4;i++) pthread_create(&th[i], NULL, say, &i);` where `say` prints `*(int*)arg`. What does the program print?"
options:
  - text: Four numbers that vary from run to run, with repeats and values up to 4, not reliably 0 1 2 3.
    correct: true
    why: Every thread shares &i, and i keeps changing in the loop, so each thread reads whatever i holds when it runs.
  - text: Always 0 1 2 3, one per thread.
    why: That would need each thread to capture its own value, and they all share one address whose contents change.
  - text: Always 0 0 0 0, because threads start before the loop advances.
    why: The threads start at unpredictable moments, so they read different, changing values, not all zero.
  - text: It fails to compile, because &i is not a void pointer.
    why: "&i converts to void * fine. The bug is a data race on i at run time."
explain: "All four threads hold the same &i while the loop mutates i. Give each thread a pointer to its own slot, &sl[t], whose value nobody else changes."
```

## Build it yourself

```task
id: parallel-sum
title: Sum an array in parallel
goal: |
  In `~/lab/threads-and-synchronization/parsum`, finish `parallel_sum()` in `parsum.c`. It
  takes an array `data` of `n` longs and a thread count `threads` (1 to 64), splits the
  array into that many contiguous slices, sums each slice on its own thread, joins them all,
  and returns the total. The total must equal the plain sum of the array every time, for any
  `n` and `threads`. The starter gives every thread the whole array, so it returns the sum
  once per thread, far too much.
hints:
  - "Give thread `t` the slice from `t * n / threads` to `(t + 1) * n / threads`. Those bounds tile the array exactly with no overlap and no gap."
  - "Put each thread's bounds and result in its own `struct` slot in an array, and pass `&slot[t]`, never a pointer to the loop variable."
  - "Join every thread with `pthread_join(th[t], NULL)` before you add up the slots."
folder: /home/learner/lab/threads-and-synchronization/parsum
setup: |
  mkdir -p /home/learner/lab/threads-and-synchronization/parsum
  cd /home/learner/lab/threads-and-synchronization/parsum
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags   # link the pthreads library
  [ -f parsum.h ] || cat > parsum.h <<'H'
  long parallel_sum(const long *data, int n, int threads);
  H
  [ -f parsum.c ] || cat > parsum.c <<'C'
  #include <pthread.h>
  #include "parsum.h"

  struct slice { const long *data; int from, to; long sum; };

  static void *add_slice(void *arg) {
      struct slice *s = arg;
      s->sum = 0;
      for (int i = s->from; i < s->to; i++) s->sum += s->data[i];
      return NULL;
  }

  /* BUG: every thread sums the whole array, so the total is counted once per thread. */
  long parallel_sum(const long *data, int n, int threads) {
      pthread_t th[64];
      struct slice sl[64];
      for (int t = 0; t < threads; t++) {
          sl[t] = (struct slice){ data, 0, n, 0 };
          pthread_create(&th[t], NULL, add_slice, &sl[t]);
      }
      long total = 0;
      for (int t = 0; t < threads; t++) {
          pthread_join(th[t], NULL);
          total += sl[t].sum;
      }
      return total;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "parsum.h"
  int main(void) {
      long a[20];
      for (int i = 0; i < 20; i++) a[i] = i + 1;
      printf("%ld\n", parallel_sum(a, 20, 4));
      return 0;
  }
  M
checks:
  - name: the parallel total equals the real sum, for several thread counts
    run: |
      cy-test /home/learner/lab/threads-and-synchronization/parsum <<'T'
      #include <cy/assert.h>
      #include "parsum.h"
      CY_TEST(exact_sum) {
          long a[100];
          long want = 0;
          for (int i = 0; i < 100; i++) { a[i] = i + 1; want += a[i]; }
          CY_ASSERT_EQ(parallel_sum(a, 100, 4), want);
          CY_ASSERT_EQ(parallel_sum(a, 100, 8), want);   /* 100 not divisible by 8 */
          CY_ASSERT_EQ(parallel_sum(a, 100, 1), want);
          CY_ASSERT_EQ(parallel_sum(a, 100, 64), want);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/threads-and-synchronization/parsum
  cat > parsum.c <<'C'
  #include <pthread.h>
  #include "parsum.h"

  struct slice { const long *data; int from, to; long sum; };

  static void *add_slice(void *arg) {
      struct slice *s = arg;
      s->sum = 0;
      for (int i = s->from; i < s->to; i++) s->sum += s->data[i];
      return NULL;
  }

  long parallel_sum(const long *data, int n, int threads) {
      pthread_t th[64];
      struct slice sl[64];
      for (int t = 0; t < threads; t++) {
          sl[t] = (struct slice){ data, t * n / threads, (t + 1) * n / threads, 0 };
          pthread_create(&th[t], NULL, add_slice, &sl[t]);
      }
      long total = 0;
      for (int t = 0; t < threads; t++) {
          pthread_join(th[t], NULL);
          total += sl[t].sum;
      }
      return total;
  }
  C
  cy-build .
```

````mistakes
Returning a pointer to a local variable of the thread function looks like it carries a result
out, but the memory is gone the moment the thread returns. `dangle.c` tries it:

```c
#include <pthread.h>
#include <stdio.h>

static void *worker(void *arg) {
    (void)arg;
    long result = 42;
    return &result;        /* dangling: result dies when worker returns */
}

int main(void) {
    pthread_t t;
    pthread_create(&t, NULL, worker, NULL);
    void *ret;
    pthread_join(t, &ret);
    printf("ret = %p\n", ret);
    return 0;
}
```

Here the compiler sees it directly and warns:

```console
$ gcc -std=c23 -Wall -Wextra dangle.c -o dangle -lpthread
dangle.c: In function 'worker':
dangle.c:7:12: warning: function returns address of local variable [-Wreturn-local-addr]
    7 |     return &result;        /* dangling: result dies when worker returns */
      |            ^~~~~~~
$ ./dangle
ret = (nil)
```

GCC goes further than warning. Because the pointer could never be used safely, it returns a
null pointer instead, so the joiner gets `(nil)`, and dereferencing it would crash at once
instead of reading a dead stack slot. Carry a small value back by casting it through the
pointer with `intptr_t`, write into a slot the caller owns, or return `malloc`ed memory the
joiner frees. The other half of the same lesson is the argument side. Never pass `&i` where
`i` is a loop counter that keeps moving. Give each thread a pointer to storage that only it
uses.
````
