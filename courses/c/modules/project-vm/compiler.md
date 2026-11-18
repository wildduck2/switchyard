---
id: compiler
title: "The compiler"
summary: "Compile expressions and statements to bytecode in a single pass with a Pratt parser, and read the result with the disassembler."
minutes: 28
objectives:
  - "Explain why a stack machine wants operands first and the operator last"
  - "Drive a single-pass compiler from a table of prefix and infix parse rules"
  - "Emit instructions and constants into a chunk and read them back with the disassembler"
sources:
  - title: "Crafting Interpreters: Compiling Expressions"
    url: https://craftinginterpreters.com/compiling-expressions.html
  - title: "Crafting Interpreters: Chunks of Bytecode"
    url: https://craftinginterpreters.com/chunks-of-bytecode.html
  - title: "Crafting Interpreters: Pratt Parsing"
    url: https://craftinginterpreters.com/compiling-expressions.html#parsing-prefix-expressions
resources:
  - title: "Simple but Powerful Pratt Parsing"
    url: https://matklad.github.io/2020/04/13/simple-but-powerful-pratt-parsing.html
    kind: article
    note: "A short, clear derivation of the algorithm this lesson uses."
---

The parsing module built a tree and then walked it. This compiler skips the tree. As each
token goes by, it immediately writes the bytecode for it, so when the last token is consumed
the program is already compiled. That is a **single-pass compiler**, and it works because the
machine that will run the bytecode is a stack machine: it wants the operands of `1 + 2`
before the operator, and the order tokens are finished in a recursive descent parse is
exactly that order.

## Bytecode in a chunk

The output of the compiler is a **chunk**: a growing array of bytes (`code`), a parallel array
of line numbers (so a runtime error can name a line), and a **constant pool** of values.
An instruction is one byte, the **opcode**, sometimes followed by operand bytes. A number
literal does not fit in an opcode, so the number goes in the constant pool and the
instruction names its index.

```c
typedef struct {
  int count, capacity;
  uint8_t *code;
  int *lines;
  ValueArray constants;
} Chunk;
```

The chunk, its growable arrays and a disassembler are already written; they use the same
doubling trick as `source_read`. The opcodes come from an X-macro list in `chunk.h`, such as
`OP_CONSTANT`, `OP_ADD` and `OP_NOT`. What `1 + 2 * 3;` should compile to, with the stack
after each instruction:

```text
OP_CONSTANT 0   push 1            stack: 1
OP_CONSTANT 1   push 2            stack: 1 2
OP_CONSTANT 2   push 3            stack: 1 2 3
OP_MULTIPLY     pop 3, 2, push 6  stack: 1 6
OP_ADD          pop 6, 1, push 7  stack: 7
OP_POP          discard           stack:
```

The multiplication comes before the addition even though `+` is written first. That is
precedence, and no tree is needed to get it, only the right order of recursive calls.

## A table of parse rules

You met **Pratt parsing** in the parsing module: every token type gets a row saying what to do
when it appears at the **start** of an expression (its **prefix** rule), what to do when it
appears **after** an operand (its **infix** rule), and how tightly it binds (its
**precedence**). One function, `parse_precedence`, runs every expression.

```c
typedef void (*ParseFn)(bool can_assign);

typedef struct {
  ParseFn prefix;
  ParseFn infix;
  Precedence precedence;
} ParseRule;

static ParseRule rules[TOK_EOF + 1] = {
    [TOK_LEFT_PAREN] = {grouping, nullptr, PREC_NONE},
    [TOK_MINUS]      = {unary,    binary,  PREC_TERM},
    [TOK_PLUS]       = {nullptr,  binary,  PREC_TERM},
    [TOK_STAR]       = {nullptr,  binary,  PREC_FACTOR},
    [TOK_NUMBER]     = {number,   nullptr, PREC_NONE},
    /* ... */
};
```

The `[TOK_MINUS] =` syntax is a C **designated initializer**: it puts the row at the index
that is the token's enum value, so the table is indexed by token type and rows can be written
in any order. The array is sized `TOK_EOF + 1` so every token type has a row: a token you never
listed is zeroed, which means no prefix rule, no infix rule and `PREC_NONE`. Note `-` has both a prefix function (negation) and an infix one (subtraction).
`can_assign` is a flag for a later lesson: it lets `a * b = c` be rejected. For now every
function takes it and ignores it.

```c
static void parse_precedence(Precedence precedence) {
  advance();
  ParseFn prefix = get_rule(parser.previous.type)->prefix;
  if (prefix == nullptr) { error("Expect expression."); return; }
  bool can_assign = precedence <= PREC_ASSIGNMENT;
  prefix(can_assign);
  while (precedence <= get_rule(parser.current.type)->precedence) {
    advance();
    get_rule(parser.previous.type)->infix(can_assign);
  }
  if (can_assign && match(TOK_EQUAL)) error("Invalid assignment target.");
}
```

Read it as: consume a token, run its prefix rule (which compiles the left operand), then keep
folding in infix operators as long as they bind at least as tightly as the level we were
asked for. `binary` makes the right operand by calling `parse_precedence` one level **higher**
than its own operator, which is what makes `1 - 2 - 3` group to the left:

```c
static void binary(bool can_assign) {
  (void)can_assign;
  TokenType op = parser.previous.type;
  ParseRule *rule = get_rule(op);
  parse_precedence((Precedence)(rule->precedence + 1));
  switch (op) {
  case TOK_PLUS:          emit_byte(OP_ADD); break;
  case TOK_GREATER_EQUAL: emit_bytes(OP_LESS, OP_NOT); break;
  /* ... */
  default: return;
  }
}
```

The VM has no `>=` instruction. `a >= b` is `!(a < b)`, so the compiler emits `OP_LESS` and
`OP_NOT`. A smaller instruction set means a smaller machine; the compiler does the translating.

## Statements and errors

A statement leaves the stack as it found it. `print expr;` compiles the expression and emits
`OP_PRINT`, which pops the value. An expression statement `expr;` ends in `OP_POP`, because the
expression pushed a value nobody wants. The program ends with `OP_RETURN`.

When the compiler finds a syntax error it prints `[line N] Error at 'x': message` to standard
error, sets `had_error`, and enters **panic mode**, in which it stays silent until it reaches a
statement boundary. Reporting one error per mistake, not a cascade, is what the `panic_mode`
flag is for. `compile` returns whether it succeeded, so the caller never runs bad bytecode.

`main.c` has a `--dis` flag that compiles and prints the chunk. Here is a program, then a
chunk, then two errors:

```console
$ printf 'print 1 + 2 * 3;\n!(5 > 4);\n' | ./prog --dis
== script ==
0000    1 OP_CONSTANT         0 '1'
0002    | OP_CONSTANT         1 '2'
0004    | OP_CONSTANT         2 '3'
0006    | OP_MULTIPLY
0007    | OP_ADD
0008    | OP_PRINT
0009    2 OP_CONSTANT         3 '5'
0011    | OP_CONSTANT         4 '4'
0013    | OP_GREATER
0014    | OP_NOT
0015    | OP_POP
0016    3 OP_RETURN
$ printf 'print 1 +;\n(2;\n' | ./prog --dis
[line 1] Error at ';': Expect expression.
[line 2] Error at ';': Expect ')' after expression.
```

The first column is the byte offset, the second the source line (`|` meaning the same as the line
above), then the opcode and its operand. `OP_CONSTANT` is two bytes wide, so the next offset
is `+2`; that is why the offsets jump. The `OP_RETURN` is on line 3 because the compiler
stamps each byte with the line of the token it just consumed.

```quiz
id: compile-trace
question: "A chunk holds `OP_CONSTANT 5`, `OP_CONSTANT 2`, `OP_CONSTANT 1`, `OP_SUBTRACT`, `OP_MULTIPLY` (constants are the numbers 5, 2, 1). What is on the stack at the end?"
options:
  - text: "The single number 5"
    correct: true
    why: "SUBTRACT pops 1 then 2 and pushes 2 - 1 = 1. MULTIPLY pops 1 then 5 and pushes 5."
  - text: "The single number 4"
    why: "That would be (5 - 2) - 1 or similar. Here SUBTRACT only sees the top two values, 2 and 1."
  - text: "The numbers 3 and 1"
    why: "OP_MULTIPLY consumes two values; the stack does not keep both operands."
  - text: "The single number 10"
    why: "10 is 5 * 2. The multiplication takes the result of the subtraction, not the 2."
explain: "Stack: 5, then 5 2, then 5 2 1. OP_SUBTRACT pops two and pushes 1, leaving 5 1. OP_MULTIPLY pops two and pushes 5. This is `5 * (2 - 1)`."
```

```quiz
id: compile-ge
question: "Which instructions does `3 >= 2` compile to after both constants are pushed?"
options:
  - text: "`OP_LESS` then `OP_NOT`"
    correct: true
    why: "`a >= b` is `!(a < b)`, and the machine has no greater-or-equal instruction."
  - text: "`OP_GREATER_EQUAL`"
    why: "There is no such opcode: the list in chunk.h is deliberately small."
  - text: "`OP_GREATER` then `OP_NOT`"
    why: "That would be `a <= b`. Not-greater means less-or-equal."
  - text: "`OP_EQUAL` then `OP_GREATER`"
    why: "Equality and ordering are separate; they are not combined like this."
explain: "The compiler turns `a >= b` into `OP_LESS` followed by `OP_NOT`, so the VM needs only three comparison instructions."
```

```task
id: compile-expressions
title: Compile expressions and statements
goal: |
  In `~/lab/project-vm/vm`, the scanner, the chunk and its disassembler are done. `compiler.c` is a
  stub whose `compile(source, chunk)` returns success and emits nothing. Write the single-pass
  compiler:

  - numbers (into the constant pool), `true`, `false`, `nil`, grouping with parentheses;
  - unary `!` and `-`, and the binary operators `+ - * /`, `== != < <= > >=` with the right
    precedence and left associativity (`>=` is `OP_LESS OP_NOT`, `<=` is `OP_GREATER OP_NOT`,
    `!=` is `OP_EQUAL OP_NOT`);
  - `print expr;` (`OP_PRINT`) and `expr;` (`OP_POP`), and a final `OP_RETURN`;
  - `Expect expression.` and similar errors, with panic mode, returning `false` on any error.

  `main.c --dis` prints your chunk.
hints:
  - "Build the rule table first, then `parse_precedence`; `binary` parses its right side one level higher than its own precedence."
  - "Every byte you emit takes `parser.previous.line`, so errors at runtime can name a line."
  - "After `declaration`, if `parser.panic_mode` is set, skip tokens until just after a `;` or a statement keyword."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/compiler.sh
  prepare_compiler
checks:
  - name: Precedence and associativity come out in the right order
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "chunk.h"
      #include "compiler.h"
      CY_TEST(precedence) {
        Chunk c;
        chunk_init(&c);
        CY_ASSERT(compile("print 1 + 2 * 3;", &c));
        uint8_t want[] = {OP_CONSTANT, 0, OP_CONSTANT, 1, OP_CONSTANT, 2, OP_MULTIPLY, OP_ADD, OP_PRINT, OP_RETURN};
        CY_ASSERT_EQ(c.count, (int)sizeof want);
        CY_ASSERT(memcmp(c.code, want, sizeof want) == 0);
        CY_ASSERT_EQ(c.constants.count, 3);
        CY_ASSERT_EQ(AS_NUMBER(c.constants.values[2]), 3);
        chunk_free(&c);
      }
      CY_TEST(left_assoc) {
        Chunk c;
        chunk_init(&c);
        CY_ASSERT(compile("1 - 2 - 3;", &c));
        uint8_t want[] = {OP_CONSTANT, 0, OP_CONSTANT, 1, OP_SUBTRACT, OP_CONSTANT, 2, OP_SUBTRACT, OP_POP, OP_RETURN};
        CY_ASSERT_EQ(c.count, (int)sizeof want);
        CY_ASSERT(memcmp(c.code, want, sizeof want) == 0);
        chunk_free(&c);
      }
      C
    expect: ok
  - name: Comparisons, negation and literals use the small instruction set
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "chunk.h"
      #include "compiler.h"
      CY_TEST(compare) {
        Chunk c;
        chunk_init(&c);
        CY_ASSERT(compile("print nil != -1 >= true;", &c));
        uint8_t want[] = {OP_NIL, OP_CONSTANT, 0, OP_NEGATE, OP_TRUE, OP_LESS, OP_NOT, OP_EQUAL, OP_NOT, OP_PRINT, OP_RETURN};
        CY_ASSERT_EQ(c.count, (int)sizeof want);
        CY_ASSERT(memcmp(c.code, want, sizeof want) == 0);
        chunk_free(&c);
      }
      CY_TEST(lines) {
        Chunk c;
        chunk_init(&c);
        CY_ASSERT(compile("print 1;\nprint 2;", &c));
        CY_ASSERT_EQ(c.lines[0], 1);
        CY_ASSERT_EQ(c.lines[c.count - 2], 2);
        chunk_free(&c);
      }
      C
    expect: ok
  - name: Syntax errors are reported and compile returns false
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "chunk.h"
      #include "compiler.h"
      CY_TEST(errors) {
        const char *bad[] = {"1 +;", "(1;", "print 1", "1 = 2;", "print );"};
        for (int i = 0; i < 5; i++) {
          Chunk c;
          chunk_init(&c);
          CY_ASSERT(!compile(bad[i], &c));
          chunk_free(&c);
        }
      }
      C
    expect: ok
  - name: One error per mistake, then recovery at the next statement
    run: printf 'print 1 +;\n(2;\nprint 3;\n' | cy-run /home/learner/lab/project-vm/vm --dis 2>&1
    expect: |
      [line 1] Error at ';': Expect expression.
      [line 2] Error at ';': Expect ')' after expression.
solution: |
  @include shared/compiler-solve.sh
  solve_compiler
  cd /home/learner/lab/project-vm/vm && printf 'print 1 + 2 * 3;\n' | cy-run . --dis
```

````mistakes
`binary` ends in a `switch` that handles one operator per case. Drop one `break` and the case
runs on into the next one, quietly emitting two instructions where you meant one. `-Wextra`
includes `-Wimplicit-fallthrough`, so the compiler notices:

```console
$ gcc -std=c23 -Wall -Wextra *.c -o bad
compiler.c: In function 'binary':
compiler.c:135:18: warning: this statement may fall through [-Wimplicit-fallthrough=]
  135 |   case TOK_PLUS: emit_byte(OP_ADD);
      |                  ^~~~~~~~~~~~~~~~~
compiler.c:136:3: note: here
  136 |   case TOK_MINUS: emit_byte(OP_SUBTRACT); break;
      |   ^~~~
```

Here `1 + 2` would compile to `OP_ADD OP_SUBTRACT`, and the program would print a wrong number
or fail on an empty stack. A warning like this one is a bug report: read the `note: here` line,
it names the case the control falls into. The `cy-build` grader treats any warning as a failed
build for this reason.
````
