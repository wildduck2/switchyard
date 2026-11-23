---
id: taming-the-optimizer
title: volatile, restrict and the flags
summary: "Four tools for working with the optimizer instead of against it: volatile to force an access to really happen, restrict to promise two pointers never alias, and the flags that switch off the two assumptions this module warned about."
minutes: 16
objectives:
  - Use volatile to keep an access the optimizer would otherwise fold away
  - Use restrict to let the optimizer assume two pointers never alias
  - Know what -fwrapv and -fno-strict-aliasing turn off, and their cost
sources:
  - title: "cppreference: volatile type qualifier"
    url: https://en.cppreference.com/w/c/language/volatile
  - title: "GCC: optimize options (-fwrapv, -fno-strict-aliasing)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
  - title: "Modern C, 3rd edition: pointers, restrict and optimization"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "cppreference: restrict type qualifier"
    url: https://en.cppreference.com/w/c/language/restrict
    kind: reference
    note: The promise that an object is reached only through one pointer, and what it buys.
---

The last four lessons were about the optimizer doing things you did not want. This one is
about telling it what you do want, in the two directions that matter. One makes an access
the optimizer would remove happen after all, and the other gives it a promise that permits
an optimization it would otherwise be too cautious to make. Then come the two
escape-hatch flags that switch off the assumptions behind the signed-overflow and
strict-aliasing lessons, for code you cannot rewrite. Each is a precise tool, and using the wrong one, or reaching for a
flag when a code change is right, is its own mistake.

## volatile: this access is real

Recall the delay loop from the first lesson that the compiler deleted because it produced
nothing observable. `volatile` is the qualifier that makes an access observable. Every
read and write of a `volatile` object must happen, exactly as written, in order, because
the standard lists volatile accesses as observable behavior. It is how you talk to a
hardware register, a flag another thread or a signal handler changes, or a memory-mapped
device, where the act of reading has an effect the compiler cannot see.

`novol.c` reads a sensor twice and subtracts:

```c
int sensor;
int sample_delta(void) {
    int a = sensor;
    int b = sensor;
    return b - a;
}
```

Without `volatile`, the optimizer knows nothing changes `sensor` between the two reads, so
`b - a` is zero, and it never reads memory at all:

```console
$ cy-asm novol.c
sample_delta:                           # @sample_delta
# %bb.0:
	xor	eax, eax
	ret
	.bss
sensor:
	.long	0                               # 0x0
```

`xor eax, eax` then `ret` returns `0` with no load. The last three lines define `sensor`
itself, four zero bytes in `.bss`. For an ordinary variable that is correct. But if
`sensor` is a device that changes on its own, you needed both reads. `yesvol.c` is the
same file with `sensor` qualified `volatile`:

```c
volatile int sensor;
int sample_delta(void) {
    int a = sensor;
    int b = sensor;
    return b - a;
}
```

Now each read must happen:

```console
$ cy-asm yesvol.c
sample_delta:                           # @sample_delta
# %bb.0:
	mov	ecx, dword ptr [rip + sensor]
	mov	eax, dword ptr [rip + sensor]
	sub	eax, ecx
	ret
	.bss
sensor:
	.long	0                               # 0x0
```

Two real loads from `sensor` and a `sub`. `volatile` does not make an access atomic or
ordered against other variables, which is what [[atomics-and-lock-free]] is for, and it is
not a threading tool. It means exactly one thing: do not optimize this access away, and do
not assume the value is unchanged between accesses.

## restrict: these pointers do not alias

`volatile` restrains the optimizer. `restrict` does the opposite. It is a promise you make,
that for the lifetime of the pointer the object it points to is reached only through that
pointer. With the promise, the optimizer can assume no store through another pointer
touches the same bytes, and keep values in registers across writes. `noR.c` is a
scale-and-add over three arrays:

```c
void add_scaled(int *dst, const int *src, const int *factor, long n) {
    for (long i = 0; i < n; i++)
        dst[i] += src[i] * (*factor);
}
```

Without a promise, the compiler must allow for `dst` aliasing `factor`, because a write to
`dst[i]` could change `*factor`. Clang handles that by emitting two versions of the loop
and a run-time test that picks one. If the arrays do not overlap, a vectorized loop loads
`*factor` once. If they might, a plain loop reloads `*factor` from `[rdx]` on every pass,
twice per pass since it handles two elements at a time. Count the loads of the factor with
`grep -c` on the assembly:

```console
$ cy-asm noR.c | grep -c 'dword ptr \[rdx\]'
4
```

Four places load `*factor`, and `cy-asm noR.c` is 89 lines with two loops and the overlap
test. Add `restrict` in `yesR.c` to promise the three pointers never overlap:

```c
void add_scaled(int *restrict dst, const int *restrict src,
                const int *restrict factor, long n) {
    for (long i = 0; i < n; i++)
        dst[i] += src[i] * (*factor);
}
```

Now there is one version of the loop and no run-time test, and the factor is loaded
once, before the loop, and kept in a register across every store:

```console
$ cy-asm yesR.c | grep -c 'dword ptr \[rdx\]'
1
```

One load, and the assembly shrinks to 55 lines. With the promise the optimizer hoisted the
load out and dropped the overlap test and the slow copy of the loop.

The promise is unchecked: if you pass `restrict` pointers that *do* alias, you have
undefined behavior, and the optimizer will miscompile exactly as the aliasing lesson
showed. Use it only where you know the arguments are distinct, and the speedup is real.

## The two flags

For code you cannot rewrite, GCC and Clang expose the assumptions behind this module as
flags you can switch off whole-program:

- `-fwrapv` makes signed integer overflow defined to wrap, like unsigned. The
  `x + 100 < x` check from the overflow lesson works again. The cost is the loop and range
  analyses that relied on "signed never overflows".
- `-fno-strict-aliasing` tells the compiler that pointers of different types may alias, so
  it stops reordering across incompatible-type accesses. The stale-register bug from the
  aliasing lesson disappears. The cost is the reordering and register-keeping that strict
  aliasing permitted. The Linux kernel builds with this flag.

Both are blunt. They weaken optimization across every function, to paper over UB in a
few. Prefer the targeted fix, phrase the overflow check safely, use `memcpy` for type
punning, and keep the flags for a codebase you do not own. A flag that hides UB is a
tourniquet, not a cure. The undefined behavior is still there, and a future build without
the flag will expose it again.

```quiz
id: what-volatile-does
question: What does qualifying a variable `volatile` guarantee?
options:
  - text: Every read and write of it happens as written and is not optimized away, and its value is not assumed unchanged between accesses.
    correct: true
    why: volatile accesses are observable behavior, so the compiler must perform each one and may not fold them.
  - text: Access to it is atomic and safe to share between threads.
    why: volatile is not atomic and provides no thread synchronization, which is what C11 atomics are for.
  - text: It is stored in a CPU register for speed.
    why: If anything, volatile forces memory access, the opposite of keeping a value in a register.
  - text: Its value is initialized to zero automatically.
    why: volatile says nothing about initialization, and an uninitialized volatile is still indeterminate.
explain: volatile means each access is observable and must occur exactly as written, with no assumption that the value is stable between accesses. It is not atomicity and not a threading primitive.
```

```quiz
id: trace-restrict-risk
question: "You add `restrict` to two pointer parameters, then call the function with two pointers into the same array. What happens?"
options:
  - text: Undefined behavior. restrict is an unchecked promise, and breaking it can miscompile the function.
    correct: true
    why: restrict asserts the objects are reached only through that pointer, and passing aliasing pointers violates it, which is UB.
  - text: The compiler detects the overlap and falls back to safe code.
    why: With restrict the compiler drops exactly that check. It trusts the promise and optimizes as if there is no overlap.
  - text: Nothing changes, because restrict is only a hint the compiler may ignore.
    why: The optimizer relies on it to drop reloads and reorder, so a false promise changes the generated code and its result.
  - text: You get a link error.
    why: restrict has no effect on linking, and the consequence is a silent miscompile at runtime.
explain: restrict is a promise the optimizer trusts without checking. If the arguments actually alias, the program has undefined behavior, the same class of bug as the strict-aliasing lesson.
```

## Force the access yourself

```task
id: volatile-keeps-access
title: Make the optimizer keep both reads
goal: |
  In `~/lab/undefined-behavior-and-the-optimizer/sensor`, `sensor.c` reads the
  global `sensor` twice and returns the difference. Because the optimizer assumes
  nothing changes `sensor` between the reads, at `-O2` it folds the function to
  `return 0` and never touches memory, so `cy-asm` shows `xor eax, eax` with no
  `sub`. Qualify `sensor` so both reads happen and a real subtraction appears in the
  assembly.
hints:
  - "A device register can change on its own, so tell the compiler by making `sensor` `volatile`."
  - "After the fix, `cy-asm sensor.c` shows two loads of `sensor` and a `sub`."
folder: /home/learner/lab/undefined-behavior-and-the-optimizer/sensor
setup: |
  @include shared/mkproject.sh
  mkproject sensor 'int sample_delta(void);' \
    'int sensor;
  int sample_delta(void){ int a = sensor; int b = sensor; return b - a; }'
checks:
  - name: both reads survive at -O2
    run: cy-asm /home/learner/lab/undefined-behavior-and-the-optimizer/sensor/sensor.c | grep -qE '\bsub\b' && echo kept || echo folded
    expect: kept
solution: |
  cd /home/learner/lab/undefined-behavior-and-the-optimizer/sensor
  cat > sensor.c <<'C'
  #include "sensor.h"

  volatile int sensor;
  int sample_delta(void){ int a = sensor; int b = sensor; return b - a; }
  C
  cy-asm sensor.c
```

````mistakes
`volatile` is reached for far too often as a threading fix, and it is not one. Two threads
sharing a `volatile int` counter still race. `volatile` orders accesses to that one object
against each other, but it provides no atomicity and no ordering against other objects, so
`count++` is still a read-modify-write that can be lost. The reads above happen, but nothing
stops two threads from reading the same old value and both writing back. The atomics module
covers the real tool, `_Atomic` and the memory orders. Keep `volatile` for what it means,
memory whose value can change outside the program's own control, and use atomics for sharing
between threads.
````
