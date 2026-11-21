---
id: compiling-control-flow
title: How control flow compiles
summary: "Watch if become a compare and a conditional move or jump, a loop become a backward branch, and a dense switch become a table lookup in .rodata."
minutes: 17
objectives:
  - Read an if as cmp/test plus a conditional jump or cmov
  - Recognize a loop by its backward jump to a label
  - Recognize a dense switch compiled to a bounds check and a table lookup
sources:
  - title: "Modern C, 3rd edition: control flow"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: the switch statement"
    url: https://en.cppreference.com/w/c/language/switch
  - title: "GCC: optimize options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
resources:
  - title: "jcc instruction reference"
    url: https://www.felixcloutier.com/x86/jcc
    kind: reference
    note: Every conditional jump and the flag it tests, in one table.
---

A branch in C is a question about a value, and the machine answers it in two steps: an
instruction that compares, and an instruction that acts on the result. There is no
`if` in the instruction set. Once you see the pattern (compare, then jump or move) you
can read any conditional, and you can tell when the optimizer decided a branch was not
worth taking at all.

## if, without a jump

The obvious compilation of an `if` is a conditional jump. But jumps that the CPU
guesses wrong are expensive, so when both sides are cheap the optimizer avoids the
branch entirely. Here is a clamp to zero, in `branch.c`:

```c
int clamp(int x) {
    if (x < 0)
        return 0;
    return x;
}
```

```console
$ cy-asm branch.c
clamp:                                  # @clamp
# %bb.0:
	xor	eax, eax
	test	edi, edi
	cmovg	eax, edi
	ret
```

There is no jump. `xor eax, eax` sets the result to `0`, because xoring a register with
itself is the shortest way to zero it. `test edi, edi` sets the flags from the sign of
`x`. Then `cmovg`, "conditional move if greater", copies `x` into the result only when
`x` was greater than zero, and otherwise the `0` stays. The branch became a
*conditional move*, a single instruction with no jump to mispredict. Not every `if` can be a
`cmov`, but a small one that chooses between two values often is.

To see the jump the source implied, compile the same function unoptimized:

```console
$ cy-asm branch.c -O0
clamp:                                  # @clamp
# %bb.0:
	push	rbp
	mov	rbp, rsp
	mov	dword ptr [rbp - 8], edi
	cmp	dword ptr [rbp - 8], 0
	jge	.LBB0_2
# %bb.1:
	mov	dword ptr [rbp - 4], 0
	jmp	.LBB0_3
.LBB0_2:
	mov	eax, dword ptr [rbp - 8]
	mov	dword ptr [rbp - 4], eax
.LBB0_3:
	mov	eax, dword ptr [rbp - 4]
	pop	rbp
	ret
```

Now the shape is literal. `cmp ... 0` compares `x` with zero, then `jge`, "jump if
greater or equal", jumps over the `return 0` block to `.LBB0_2`, which returns `x`.
When `x` is negative the jump is not taken, and execution falls into `# %bb.1`, which
stores `0` and jumps to `.LBB0_3`. Both paths meet there, where the result is loaded
from `[rbp - 4]`. A *label* like `.LBB0_2` is a named address a jump can target.

## A loop is a backward jump

A loop is a branch that goes up instead of down. Here is a sum, in `loop.c`, compiled
at `-O0` so the structure is plain:

```c
int sum_to(int n) {
    int total = 0;
    for (int i = 0; i < n; i++)
        total += i;
    return total;
}
```

```console
$ cy-asm loop.c -O0
sum_to:                                 # @sum_to
# %bb.0:
	push	rbp
	mov	rbp, rsp
	mov	dword ptr [rbp - 4], edi
	mov	dword ptr [rbp - 8], 0
	mov	dword ptr [rbp - 12], 0
.LBB0_1:                                # =>This Inner Loop Header: Depth=1
	mov	eax, dword ptr [rbp - 12]
	cmp	eax, dword ptr [rbp - 4]
	jge	.LBB0_4
# %bb.2:                                #   in Loop: Header=BB0_1 Depth=1
	mov	eax, dword ptr [rbp - 12]
	add	eax, dword ptr [rbp - 8]
	mov	dword ptr [rbp - 8], eax
# %bb.3:                                #   in Loop: Header=BB0_1 Depth=1
	mov	eax, dword ptr [rbp - 12]
	add	eax, 1
	mov	dword ptr [rbp - 12], eax
	jmp	.LBB0_1
.LBB0_4:
	mov	eax, dword ptr [rbp - 8]
	pop	rbp
	ret
```

Read it as a cycle. `.LBB0_1` is the top, and clang's comments mark it as the loop
header and the two blocks after it as inside the loop. Each pass loads `i`, compares it
with `n`, and `jge .LBB0_4` leaves the loop when `i >= n`. Otherwise it runs the body,
`total += i`, increments `i`, and `jmp .LBB0_1` jumps backward to the top. The backward
jump is the loop. At `-O0` the counters live on the stack, `[rbp - 12]` is `i` and
`[rbp - 8]` is `total`. The optimization lesson shows how `-O2` keeps them in registers
and often removes the loop.

## A dense switch becomes a table

A chain of `if`s compiles to a chain of compares. But a `switch` over a dense range of
small integers compiles to something better: a bounds check and one indexed lookup.
Here each case returns a different constant, in `switch.c`:

```c
int opcode_cost(int op) {
    switch (op) {
        case 0: return 7;
        case 1: return 19;
        case 2: return 4;
        case 3: return 42;
        case 4: return 13;
        case 5: return 99;
        default: return -1;
    }
}
```

```console
$ cy-asm switch.c
opcode_cost:                            # @opcode_cost
# %bb.0:
	mov	eax, -1
	cmp	edi, 5
	ja	.LBB0_2
# %bb.1:
	mov	eax, edi
	lea	rcx, [rip + .Lswitch.table.opcode_cost]
	mov	eax, dword ptr [rcx + 4*rax]
.LBB0_2:
	ret
	.section	.rodata,"a",@progbits
.Lswitch.table.opcode_cost:
	.long	7                               # 0x7
	.long	19                              # 0x13
	.long	4                               # 0x4
	.long	42                              # 0x2a
	.long	13                              # 0xd
	.long	99                              # 0x63
```

The six cases did not become six compares. First `mov eax, -1` sets the default. Then
`cmp edi, 5` and `ja`, "jump if above", an unsigned comparison, catch any `op` outside
`0..5` and jump straight to `ret` with the default still in place. The unsigned test is
a trick. A negative `op` becomes a huge unsigned number, so one comparison rules out
both `op < 0` and `op > 5`. For an in-range `op`, the code loads the base of the table
with `lea rcx, [rip + .Lswitch.table.opcode_cost]` and reads the `op`-th 4-byte entry
with `mov eax, dword ptr [rcx + 4*rax]`. The `.section .rodata` line moves to the
read-only data section, where the table holds the six return values in order, each
`.long` a 4-byte value with its hex in the comment. One load replaces the whole chain.
This is a lookup table, and it costs a bounds check and an indexed read, no matter how
many cases there are. When the cases run code instead of returning constants, the
compiler builds a *jump table* instead, a table of addresses to jump to, behind the same
kind of bounds check.

```quiz
id: cmov-why
question: Why did the optimizer compile `clamp`'s `if` to `cmovg` instead of a conditional jump?
options:
  - text: Both results are cheap to compute, so a branchless conditional move avoids a jump the CPU might mispredict.
    correct: true
    why: cmov removes the branch, trading a possible misprediction stall for one always-run instruction.
  - text: cmov is required whenever an if returns a constant.
    why: Nothing requires cmov. The optimizer chooses it when it judges branchless to be faster.
  - text: The function has no else branch.
    why: The presence of an else is not what decides it. The cost of the branch against a cmov is.
  - text: Conditional jumps are not available on x86-64.
    why: They are available, je, jge, ja and the rest, and the optimizer preferred cmov here.
explain: When both sides are cheap, a conditional move is often faster than a branch because there is no jump to predict. The optimizer picked cmovg for exactly that reason.
```

```quiz
id: trace-ja
question: "In the switch, `op` is `-1` as a signed int. After `cmp edi, 5` the code runs `ja .LBB0_2`. Does it take the jump, and what is returned?"
options:
  - text: "It jumps, and the function returns -1, the default."
    correct: true
    why: ja is unsigned, so -1 is read as 4294967295, which is above 5, and the jump skips the table and returns the default already in eax.
  - text: "It does not jump, and it reads table entry -1."
    why: ja is an unsigned comparison, and -1 as unsigned is huge, so the jump is taken and the table is never indexed.
  - text: "It jumps, and the function returns 7."
    why: 7 is case 0's value, and the default -1 is what stays in eax when the bounds check fails.
  - text: "The behavior is undefined."
    why: "It is fully defined, because the unsigned bounds check catches the out-of-range value and returns the default."
explain: "`ja` treats the operands as unsigned, so `-1` compares as about four billion, which is above 5. The jump is taken and `eax`, still holding the default `-1`, is returned."
```

## Make a switch into a table

```task
id: build-table
title: Compile a switch to a lookup
goal: |
  In `~/lab/c-and-assembly/dispatch`, `table.c` stubs `opcode_cost` to return
  `-1` for everything. Fill in the switch so it returns, for `op` 0 through 5:
  7, 19, 4, 42, 13, 99, and `-1` for anything else.

  Because the cases cover a dense range, the compiler builds a lookup table in
  `.rodata`. The assembly check confirms the table is there, and the stub has none.
hints:
  - "One `case` per value `0..5`, each with its own `return`, plus a `default: return -1;`."
  - "Run `cy-asm table.c` and look for a `.Lswitch.table` label."
folder: /home/learner/lab/c-and-assembly/dispatch
setup: |
  mkdir -p /home/learner/lab/c-and-assembly/dispatch
  cd /home/learner/lab/c-and-assembly/dispatch
  [ -f table.h ] || printf 'int opcode_cost(int op);\n' > table.h
  [ -f main.c ] || printf '#include "table.h"\nint main(void){return 0;}\n' > main.c
  [ -f table.c ] || printf '#include "table.h"\nint opcode_cost(int op){ (void)op; return -1; }\n' > table.c
checks:
  - name: the costs are right
    run: |
      cy-test /home/learner/lab/c-and-assembly/dispatch <<'C'
      #include <cy/assert.h>
      #include "table.h"
      CY_TEST(costs){ CY_ASSERT_EQ(opcode_cost(0),7); CY_ASSERT_EQ(opcode_cost(3),42); CY_ASSERT_EQ(opcode_cost(5),99); CY_ASSERT_EQ(opcode_cost(9),-1); }
      C
    expect: ok
  - name: the switch became a table
    run: cy-asm /home/learner/lab/c-and-assembly/dispatch/table.c | grep -qE 'switch.table' && echo yes || echo no
    expect: yes
solution: |
  cd /home/learner/lab/c-and-assembly/dispatch
  cat > table.c <<'C'
  #include "table.h"

  int opcode_cost(int op) {
      switch (op) {
          case 0: return 7;
          case 1: return 19;
          case 2: return 4;
          case 3: return 42;
          case 4: return 13;
          case 5: return 99;
          default: return -1;
      }
  }
  C
  cy-asm table.c
```

````mistakes
A `switch` falls through from one case into the next unless you write `break` or
`return`. Leave a `break` out and `-Wextra` warns, because the machine will run both
bodies. `m3.c` is one line, with no `break` after `case 1`:

```c
int f(int x){ int r=0; switch(x){ case 1: r=1; case 2: r=2; break; default: r=9; } return r; }
```

```console
$ gcc -std=c23 -Wall -Wextra -Wimplicit-fallthrough m3.c -c -o /dev/null
m3.c: In function 'f':
m3.c:1:44: warning: this statement may fall through [-Wimplicit-fallthrough=]
    1 | int f(int x){ int r=0; switch(x){ case 1: r=1; case 2: r=2; break; default: r=9; } return r; }
      |                                           ~^~
m3.c:1:48: note: here
    1 | int f(int x){ int r=0; switch(x){ case 1: r=1; case 2: r=2; break; default: r=9; } return r; }
      |                                                ^~~~
```

The first caret marks `r=1;`, the statement that falls through, and the note points at
`case 2`, where it lands. `-Wextra` already turns `-Wimplicit-fallthrough` on, and the
command names it only to make the point.

In the table above, every case ends in `return`, so there is no fallthrough and the
compiler is free to build the lookup table. When a case really is meant to fall into the
next, say so with the C23 `[[fallthrough]];` attribute statement just before the next
`case`, and the warning goes quiet.
````
