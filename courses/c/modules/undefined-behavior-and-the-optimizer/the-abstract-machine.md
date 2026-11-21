---
id: the-abstract-machine
title: The abstract machine
summary: "C does not promise to run your instructions in order. It promises the observable behavior of an abstract machine. The as-if rule is what lets the optimizer rewrite your loop into arithmetic."
minutes: 14
objectives:
  - Define the abstract machine and what counts as observable behavior
  - Explain the as-if rule and the freedom it gives the optimizer
  - Read -O0 and -O2 output for one function and see the loop vanish while the result stays
sources:
  - title: "N3220: the abstract machine and program execution (5.1.2.3)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "Modern C, 3rd edition: performance and the optimizer"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "GCC: optimize options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
resources:
  - title: "cppreference: the as-if rule"
    url: https://en.cppreference.com/w/c/language/as_if
    kind: reference
    note: The one-page statement of what a conforming compiler must preserve.
---

You have been reading assembly for two modules, so you have already seen the compiler
do things your source never said: keep a counter in a register, delete a store, turn a
switch into a table. None of that is cheating. The C standard never promised to run your
instructions. It describes an *abstract machine*, an idealized computer that executes
your program step by step, and it promises only that the real program behaves as if the
abstract machine ran it. Everything the optimizer does, and everything undefined
behavior allows it to do, follows from that one idea. This module is about living with
it, and this lesson is the rule itself.

## What the standard promises

The abstract machine reads your program and performs each operation in order. But the
compiler does not have to. The *as-if rule* says a compiler may transform the program any
way it likes, as long as the *observable behavior* of the real program matches what the
abstract machine would produce. N3220 defines observable behavior narrowly. It is:

- accesses to `volatile` objects, done exactly as written, in order,
- data written to files at the moment the program ends, and
- the input and output of interactive devices, prompts appearing before their input is read.

That is the whole list. Your local variables, the order you compute them in, whether a
loop runs a billion times or not at all, none of it is observable. If the compiler can
reach the same output, files and volatile accesses by a shorter road, it is free to, and
at `-O2` it will.

```text
   your source
       |
       v
  abstract machine  ---->  observable behavior
       |                   (output, files at exit, volatile accesses)
       |                           ^
       v                           |
  the optimizer  --- any path that reaches the same ---+
```

## The loop that is not a loop

Here is a function in `tri.c` that sums `0 + 1 + ... + (n-1)`, a real loop in the
source:

```c
long running_total(long n) {
    long total = 0;
    for (long i = 0; i < n; i++)
        total += i;
    return total;
}
```

At `-O0` the compiler translates it literally, with the loop's variables on the stack,
the way [[c-and-assembly]] showed:

```console
$ cy-asm tri.c -O0
running_total:                          # @running_total
# %bb.0:
	push	rbp
	mov	rbp, rsp
	mov	qword ptr [rbp - 8], rdi
	mov	qword ptr [rbp - 16], 0
	mov	qword ptr [rbp - 24], 0
.LBB0_1:                                # =>This Inner Loop Header: Depth=1
	mov	rax, qword ptr [rbp - 24]
	cmp	rax, qword ptr [rbp - 8]
	jge	.LBB0_4
# %bb.2:                                #   in Loop: Header=BB0_1 Depth=1
	mov	rax, qword ptr [rbp - 24]
	add	rax, qword ptr [rbp - 16]
	mov	qword ptr [rbp - 16], rax
# %bb.3:                                #   in Loop: Header=BB0_1 Depth=1
	mov	rax, qword ptr [rbp - 24]
	add	rax, 1
	mov	qword ptr [rbp - 24], rax
	jmp	.LBB0_1
.LBB0_4:
	mov	rax, qword ptr [rbp - 16]
	pop	rbp
	ret
```

There is the loop, a label, a compare, and a backward `jmp`. Now the same source at
`-O2`, which is what `cy-asm` shows by default:

```console
$ cy-asm tri.c
running_total:                          # @running_total
# %bb.0:
	test	rdi, rdi
	jle	.LBB0_1
# %bb.2:
	lea	rax, [rdi - 1]
	lea	rcx, [rdi - 2]
	mul	rcx
	shld	rdx, rax, 63
	lea	rax, [rdi + rdx]
	dec	rax
	ret
.LBB0_1:
	xor	eax, eax
	ret
```

The loop is gone. Nothing jumps backward, and there is no counter and no running sum.
`.LBB0_1` only returns 0 when `n <= 0`. The compiler recognized that summing `0..n-1` has
a closed form and emitted it. It multiplies `n-1` by `n-2` with `mul`, halves the 128-bit
product with `shld`, and adds `n-1` back with an `lea` and a `dec`, which comes to
`n*(n-1)/2`. For `n` a billion, the `-O0` version runs its loop a billion times and the
`-O2` version runs nine instructions. Both return the same number. The as-if rule is what
makes this legal. The return value is observable and the loop is not, so any code that
computes the same value is a correct translation.

This is the lens for the whole module. The compiler does not optimize your code. It
optimizes toward your observable behavior, discarding everything the standard does not
force it to keep. When that discarded work includes a safety check you wrote, and the
reason it could be discarded is undefined behavior, you get the bugs the next five lessons
are about.

```quiz
id: what-is-observable
question: Under the as-if rule, which of these must a conforming C compiler preserve?
options:
  - text: The program's output, its writes to files at exit, and its accesses to volatile objects.
    correct: true
    why: That is exactly the standard's list of observable behavior, and everything else may be transformed.
  - text: The exact sequence of machine instructions the source implies.
    why: The compiler is free to emit any instructions, and only the observable behavior must match.
  - text: The number of times each loop body runs.
    why: Loop iteration counts are not observable, so the optimizer may unroll, vectorize or delete a loop.
  - text: The stack address of every local variable.
    why: Locals need not even exist in memory. They can live in registers or be eliminated entirely.
explain: Observable behavior is volatile accesses, file output at termination and interactive I/O. The as-if rule allows the compiler to do anything else, which is why a loop can become a single multiply.
```

```quiz
id: trace-fold
question: "`running_total(1000000000)` returns the same value at -O0 and -O2, but the -O2 code runs nine instructions instead of a billion-pass loop. Why is that allowed?"
options:
  - text: The return value is the only observable effect here, and both versions compute the same value.
    correct: true
    why: With equal observable behavior, the closed-form arithmetic is a legal substitute for the loop.
  - text: It is not allowed, and -O2 is only valid when the loop body has no side effects it can see.
    why: The loop has no observable side effects, so the as-if rule permits replacing it. This is the standard working, not a bug.
  - text: Because long arithmetic is always folded to a constant, regardless of the inputs.
    why: "`n` is a runtime argument, and the compiler emitted the formula n*(n-1)/2, which still depends on it."
  - text: Because the loop counter is signed, which forces constant folding.
    why: Signedness does not force folding. The as-if rule permits it because the result is unchanged.
explain: The loop produces no observable behavior except its return value. Any code that returns the same value is a correct translation, so the optimizer emits the closed form.
```

## Compute it yourself

```task
id: build-running-total
title: Fill in a loop the optimizer will fold
goal: |
  In `~/lab/undefined-behavior-and-the-optimizer/total`, `total.c` stubs
  `running_total` to return `0`. Write the loop that returns the sum of
  `0 + 1 + ... + (n-1)`.

  The check tests the result with `cy-test`. Once it is right, run `cy-asm total.c` and
  notice the loop became a `mul`, the as-if rule in action.
hints:
  - "A `for` loop over `0..n-1` adding `i` into a running total, returning the total."
  - "Check the result with `cy-test`, and `cy-asm total.c` shows the optimized form."
folder: /home/learner/lab/undefined-behavior-and-the-optimizer/total
setup: |
  @include shared/mkproject.sh
  mkproject total 'long running_total(long n);' \
    'long running_total(long n){ (void)n; return 0; }'
checks:
  - name: the sum is right
    run: |
      cy-test /home/learner/lab/undefined-behavior-and-the-optimizer/total <<'C'
      #include <cy/assert.h>
      #include "total.h"
      CY_TEST(sums){ CY_ASSERT_EQ(running_total(0),0); CY_ASSERT_EQ(running_total(5),10); CY_ASSERT_EQ(running_total(100),4950); }
      C
    expect: ok
solution: |
  cd /home/learner/lab/undefined-behavior-and-the-optimizer/total
  cat > total.c <<'C'
  #include "total.h"

  long running_total(long n) {
      long total = 0;
      for (long i = 0; i < n; i++)
          total += i;
      return total;
  }
  C
  cy-asm total.c
```

````mistakes
A classic way to meet the as-if rule the hard way is a hand-written delay loop, written
to "waste a little time" before polling a device. In `delay.c`:

```c
void delay(void) {
    for (long i = 0; i < 1000000000L; i++)
        ;
}
```

At `-O2` the loop has no observable behavior at all, so the compiler deletes the whole
thing:

```console
$ cy-asm delay.c
delay:                                  # @delay
# %bb.0:
	ret
```

The function returns immediately. A busy loop is not a timer, and the compiler has no
obligation to keep work that produces nothing observable. When you need an access to
happen, you must make it observable, which is what `volatile` is for, and the last lesson
of this module returns to it.
````
