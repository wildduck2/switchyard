---
id: asts
title: "ASTs in an arena"
summary: "Parse into a tree of tagged unions allocated from an arena, then walk it to print and evaluate, so the whole tree is freed in one call and a syntax error costs no cleanup."
minutes: 20
objectives:
  - Represent an expression tree as a tagged union whose tag says which member is live
  - Allocate every node from an arena so the tree has one lifetime and one free
  - Walk the tree with a switch on the tag, and let the compiler warn when a case is missing
sources:
  - title: "Crafting Interpreters: Representing Code"
    url: https://craftinginterpreters.com/representing-code.html
  - title: "cppreference: union declaration"
    url: https://en.cppreference.com/w/c/language/union
  - title: "GCC: Warning options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
resources:
  - title: "Memory allocation strategies: arenas"
    url: https://www.gingerbill.org/article/2019/02/08/memory-allocation-strategies-001/
    kind: article
    note: "Why a region allocator suits a structure built in one pass and dropped in one pass."
---

The calculators so far computed the answer while they parsed, and threw the structure away. That
works for arithmetic and fails the moment you want to do anything else with the input: print it
back, check it before running it, run it twice with different values, optimise it. For those you
keep the structure, as a tree. `2 + 3 * 4` becomes a `+` node whose children are `2` and a `*`
node. That tree is the **abstract syntax tree**, the **AST**: abstract because it drops what
does not matter (spaces, parentheses, the exact spelling) and keeps what does.

```text
        +
       / \
      2   *
         / \
        3   4
```

The parsing logic does not change. The Pratt parser from the last lesson still folds an
operator and its two operands together; instead of computing `lhs + rhs` it allocates a node and
links the two. What is new is what a node is, where it lives, and how you walk it.

## A node is a tagged union

An expression is one of a few shapes: a number, a unary operation, a binary operation. Each
shape holds different data, but a tree needs one node type so a child pointer can point at any
of them. C's answer is a **tagged union**: a struct that holds a **tag** (an enum saying which
shape this is) and a `union` of the per-shape data. A union overlays its members in the same
bytes, so the node is as large as its biggest member, not the sum.

```c
typedef enum { NODE_NUM, NODE_UNARY, NODE_BINARY } node_kind;

typedef struct node node;
struct node {
    node_kind kind;     /* the tag: says which union member is live */
    int       line;
    int       col;
    union {
        double num;                                      /* NODE_NUM */
        struct { tok_kind op; node *operand; } unary;    /* NODE_UNARY */
        struct { tok_kind op; node *lhs, *rhs; } binary; /* NODE_BINARY */
    };
};
```

The union has no name, so its members are reached directly: `n->num`, `n->binary.lhs`. That is
an **anonymous union**, standard since C11. The tag is what makes the union safe. C will let you
read any member at any time, and what you get is the bytes reinterpreted, so the discipline is
yours: only read the member the tag says is live. Every node also keeps the `line` and `col` of
its token, so a later check can say where an error is.

The union is why the node is small. A capture on this machine:

```console
$ ./sz
sizeof(node) = 40, alignof(node) = 8
sizeof(double) = 8, sizeof(tok_kind) = 4, sizeof(void *) = 8
```

Forty bytes: 4 for the tag, 4 and 4 for the position, 4 of padding to align what follows to 8,
then a 24-byte union, sized by the largest member, the binary node (an operator and two
pointers, with padding). A number node wastes most of it, a price paid for one node type.

## Allocating from an arena

A tree is made of many small nodes that are created together and die together: you build the
tree for one expression, use it, and are done with all of it at once. That is the arena's job.
The arena from [[project-containers]] hands out memory by bumping a pointer through a block and
frees every block in one call; here it also zeroes what it hands out, so a fresh node starts with
every field `0` or `nullptr`.

```c
arena a = arena_new(4096);
node *n = ARENA_NEW(&a, node);   /* sizeof(node) bytes, aligned for node, zeroed */
```

The macro expands to `arena_alloc(&a, sizeof(node), alignof(node))`, so the type is written once
and the size and alignment cannot disagree with it. Three properties follow, and each removes a
whole class of work.

- **Building a node costs a pointer bump**, not a `malloc`. A parse that makes ten thousand
  nodes makes ten thousand bumps and, at most, a couple of real allocations.
- **Nothing is freed node by node.** There is no recursive `free_tree`, no order to get right,
  no double free. `arena_free(&a)` releases the lot.
- **A syntax error needs no cleanup.** When the parser finds an error halfway through a tree it
  just returns `nullptr` and lets the caller drop the arena. With individual `malloc`s every
  half-built subtree would need its own cleanup path.

Here is how the Pratt parser makes a binary node. It differs from the last lesson in two lines:
it allocates and links, instead of computing.

```c
node *n = new_node(p, NODE_BINARY, &op);
if (!n) return nullptr;
n->binary.op = op.kind;
n->binary.lhs = lhs;
n->binary.rhs = rhs;
lhs = n;
```

The tree's nodes live in the arena and point at each other. They never point *out* of it, which
is the rule to keep: if a node needed a name, you would copy the name in with
`arena_strndup(a, tok.start, tok.len)`, so the tree does not depend on the source buffer that
the tokens pointed into.

## Walking the tree

Everything you do with an AST is a function that switches on the tag and recurses on the
children. Evaluating is one such walk and printing is another:

```c
double ast_eval(const node *n) {
    switch (n->kind) {
    case NODE_NUM:
        return n->num;
    case NODE_UNARY:
        return -ast_eval(n->unary.operand);
    case NODE_BINARY: {
        double l = ast_eval(n->binary.lhs);
        double r = ast_eval(n->binary.rhs);
        switch (n->binary.op) {
        case TOK_PLUS:  return l + r;
        case TOK_MINUS: return l - r;
        case TOK_STAR:  return l * r;
        case TOK_SLASH: return l / r;
        case TOK_CARET: return pow(l, r);
        default:        return 0;
        }
    }
    }
    return 0;
}
```

Printing as an **s-expression** (an operator followed by its operands, in parentheses) shows
the tree's shape unambiguously, which makes it the standard way to test a parser:

```c
void ast_print(const node *n, FILE *out) {
    switch (n->kind) {
    case NODE_NUM:
        fprintf(out, "%g", n->num);
        break;
    case NODE_UNARY:
        fputs("(neg ", out);
        ast_print(n->unary.operand, out);
        fputc(')', out);
        break;
    case NODE_BINARY:
        fprintf(out, "(%s ", op_symbol(n->binary.op));
        ast_print(n->binary.lhs, out);
        fputc(' ', out);
        ast_print(n->binary.rhs, out);
        fputc(')', out);
        break;
    }
}
```

Now a `main` that parses, prints, evaluates and frees:

```console
$ gcc -std=c23 -Wall -Wextra arena.c lexer.c parser.c ast.c main.c -lm -o prog
$ ./prog "2 + 3 * 4"
(+ 2 (* 3 4)) = 14
$ ./prog "-(1 + 2) ^ 2"
(neg (^ (+ 1 2) 2)) = -9
$ ./prog "2 ^ 3 ^ 2"
(^ 2 (^ 3 2)) = 512
$ ./prog "1 + * 2"
error: expected an expression
```

Look at the second line. The parentheses in the input are gone: the grouping is carried by the
tree, so `(1 + 2)` is a `+` node that sits under the `^`. And `-(1 + 2) ^ 2` is `-9`, not `9`,
because the unary minus binds looser than `^`: the tree makes that visible. The third line
confirms the right-associative grouping with no arithmetic involved: `(^ 2 (^ 3 2))` is read
straight off the structure.

```quiz
id: arena-tree-free
question: "A parse builds 1,000 nodes from an arena, then hits a syntax error and returns `nullptr` from the top. What must the caller do to avoid leaking the nodes?"
options:
  - text: "Call `arena_free` once on the arena."
    correct: true
    why: "Every node is a slice of the arena's blocks, so freeing the blocks frees them all, built or half-built."
  - text: "Walk the partial tree and `free` each node."
    why: "The nodes were never allocated with malloc, so calling free on them is undefined behaviour."
  - text: "Nothing: nodes are freed when the parse function returns."
    why: "Arena memory lives until `arena_free`, not until a function returns; skipping it leaks the blocks."
  - text: "Call `free` on the arena's `head` pointer only."
    why: "That frees one block and leaks the rest of the chain; `arena_free` walks them all."
explain: "The arena owns the memory, not the nodes. One `arena_free` returns every block, whether the tree was finished or abandoned halfway."
```

```quiz
id: union-trace
question: "`node *root = parse(&a, \"2 + 3 * 4\", &err);` then `printf(\"%g\", root->num);`. The root is a `NODE_BINARY`. What happens?"
options:
  - text: "It is not an error the compiler or runtime stops, but it prints garbage: the bytes of the binary node's `op` and `lhs` reinterpreted as a double."
    correct: true
    why: "Reading a union member the tag does not say is live gives the stored bytes read as that type, with no check."
  - text: "It prints 2, the value of the first number in the expression."
    why: "Nothing in a union links the members; `num` overlays the start of the binary node's fields, not its first operand."
  - text: "It is a compile error: `num` is not a member of a `NODE_BINARY`."
    why: "The union has all three members, and the compiler cannot know the tag's value; it compiles."
  - text: "It prints 0, because the arena zeroes memory."
    why: "The node's fields were set after the arena zeroed it, so those bytes hold an operator and a pointer."
explain: "A union overlays its members. The tag is a convention the program keeps, not something C checks, so reading the wrong member reads real bytes as the wrong type."
```

## Write the walks

```task
id: write-ast-walks
title: Write ast_eval and ast_print
goal: |
  In `~/lab/parsing/tree`, the lexer, the arena and a Pratt parser that builds the tree are
  finished, and `main.c` parses, prints and evaluates. `ast.c` has `op_symbol` written but
  `ast_eval` returns 0 and `ast_print` prints nothing. Write both:

  - `ast_eval` computes the value; use `pow` for `TOK_CARET`;
  - `ast_print` writes the s-expression: a number with `%g`, a binary node as `(OP lhs rhs)`
    using `op_symbol`, and a unary node as `(neg operand)`.

  `switch` on `n->kind` with no `default` on the outer switch, so the compiler can warn about a
  missing kind. Check it with
  `gcc -std=c23 -Wall -Wextra arena.c lexer.c parser.c ast.c main.c -lm -o prog && ./prog "2 + 3 * 4"`.
hints:
  - "For a binary node, evaluate `n->binary.lhs` and `n->binary.rhs` first, then switch on `n->binary.op`."
  - "`ast_print` for a binary node prints `(`, the symbol, a space, the left tree, a space, the right tree, `)`."
  - "A unary node's child is `n->unary.operand`."
folder: /home/learner/lab/parsing/tree
setup: |
  @include shared/asts.sh
  prepare_asts
checks:
  - name: the tree prints as an s-expression
    run: |
      cy-test /home/learner/lab/parsing/tree <<'T'
      #include <cy/assert.h>
      #include <stdio.h>
      #include "ast.h"
      static const char *shown(const node *n) {
          static char buf[256];
          FILE *f = tmpfile();
          ast_print(n, f);
          rewind(f);
          size_t k = fread(buf, 1, sizeof buf - 1, f);
          buf[k] = '\0';
          fclose(f);
          return buf;
      }
      CY_TEST(print) {
          arena a = arena_new(256);
          const char *err;
          node *n = parse(&a, "2 + 3 * 4", &err);
          CY_ASSERT(n);
          CY_ASSERT_STR(shown(n), "(+ 2 (* 3 4))");
          n = parse(&a, "-(1 + 2) ^ 2", &err);
          CY_ASSERT_STR(shown(n), "(neg (^ (+ 1 2) 2))");
          n = parse(&a, "10 - 4 - 3", &err);
          CY_ASSERT_STR(shown(n), "(- (- 10 4) 3)");
          n = parse(&a, "2.5", &err);
          CY_ASSERT_STR(shown(n), "2.5");
          arena_free(&a);
      }
      T
    expect: ok
  - name: the tree evaluates
    run: |
      cy-test /home/learner/lab/parsing/tree <<'T'
      #include <cy/assert.h>
      #include "ast.h"
      CY_TEST(eval) {
          arena a = arena_new(256);
          const char *err;
          CY_ASSERT(ast_eval(parse(&a, "2 + 3 * 4", &err)) == 14);
          CY_ASSERT(ast_eval(parse(&a, "2 ^ 3 ^ 2", &err)) == 512);
          CY_ASSERT(ast_eval(parse(&a, "-(1 + 2) * 3", &err)) == -9);
          CY_ASSERT(ast_eval(parse(&a, "10 - 4 - 3", &err)) == 3);
          CY_ASSERT(ast_eval(parse(&a, "7 / 2", &err)) == 3.5);
          arena_free(&a);
      }
      T
    expect: ok
  - name: the program prints the tree and the value
    run: cy-run /home/learner/lab/parsing/tree "2 ^ 3 ^ 2"
    expect: (^ 2 (^ 3 2)) = 512
  - name: no leaks, and the output is right
    run: |
      [ "$(cy-mem /home/learner/lab/parsing/tree '1 + 2 * 3')" = ok ] &&
      [ "$(cy-run /home/learner/lab/parsing/tree '1 + 2 * 3')" = '(+ 1 (* 2 3)) = 7' ] && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/parsing/tree
  cat > ast.c <<'C'
  #include <math.h>
  #include "ast.h"

  const char *op_symbol(tok_kind k) {
      switch (k) {
      case TOK_PLUS:  return "+";
      case TOK_MINUS: return "-";
      case TOK_STAR:  return "*";
      case TOK_SLASH: return "/";
      case TOK_CARET: return "^";
      default:        return "?";
      }
  }

  double ast_eval(const node *n) {
      switch (n->kind) {
      case NODE_NUM:
          return n->num;
      case NODE_UNARY:
          return -ast_eval(n->unary.operand);
      case NODE_BINARY: {
          double l = ast_eval(n->binary.lhs);
          double r = ast_eval(n->binary.rhs);
          switch (n->binary.op) {
          case TOK_PLUS:  return l + r;
          case TOK_MINUS: return l - r;
          case TOK_STAR:  return l * r;
          case TOK_SLASH: return l / r;
          case TOK_CARET: return pow(l, r);
          default:        return 0;
          }
      }
      }
      return 0;
  }

  void ast_print(const node *n, FILE *out) {
      switch (n->kind) {
      case NODE_NUM:
          fprintf(out, "%g", n->num);
          break;
      case NODE_UNARY:
          fputs("(neg ", out);
          ast_print(n->unary.operand, out);
          fputc(')', out);
          break;
      case NODE_BINARY:
          fprintf(out, "(%s ", op_symbol(n->binary.op));
          ast_print(n->binary.lhs, out);
          fputc(' ', out);
          ast_print(n->binary.rhs, out);
          fputc(')', out);
          break;
      }
  }
  C
  gcc -std=c23 -Wall -Wextra arena.c lexer.c parser.c ast.c main.c -lm -o prog
  ./prog "2 + 3 * 4"
```

````mistakes
**Using the tree after the arena is gone.** Every node is a slice of the arena's blocks, so
`arena_free` invalidates the root and everything under it. Evaluating after the free is a
use-after-free, and the sanitizer names the block:

```console
$ gcc -std=c23 -g -fsanitize=address arena.c lexer.c parser.c ast.c main.c -lm -o prog
$ ./prog
=================================================================
==82864==ERROR: AddressSanitizer: heap-use-after-free on address 0x7d970ffe01b8 at pc 0x56405f22b8ef bp 0x7fffbb824000 sp 0x7fffbb823ff0
READ of size 4 at 0x7d970ffe01b8 thread T0
    #0 0x56405f22b8ee in ast_eval /home/learner/cap/l4a/ast.c:16
    #1 0x56405f22be71 in main /home/learner/cap/l4a/main.c:9
```

`READ of size 4` in `ast_eval` is the read of `n->kind`. The rule: the arena has one lifetime,
so anything computed from the tree and wanted later (a number, a printed string) must be copied
out before the free.

**Reading the wrong union member.** Nothing stops `root->num` on a binary node. It compiles
without a warning and prints bytes of a pointer as if they were a double:

```console
$ ./wrong
kind = 2 (NODE_BINARY)
num  = 1.4822e-323
```

The value is the node's own `lhs` pointer, seen as a floating-point number so small it is a
denormal. Always check the tag before the member, and let the compiler help you do it: a
`switch` on the tag with no `default` warns when a kind is missing. Delete the `NODE_UNARY` case
from `ast_eval` and GCC says:

```console
$ gcc -std=c23 -Wall -Wextra -c ast.c -o /dev/null
ast.c: In function 'ast_eval':
ast.c:16:5: warning: enumeration value 'NODE_UNARY' not handled in switch [-Wswitch]
   16 |     switch (n->kind) {
      |     ^~~~~~
```

Clang flags the same line, underlining the expression being switched on:

```console
$ clang -std=c23 -Wall -Wextra -c ast.c -o /dev/null
ast.c:16:13: warning: enumeration value 'NODE_UNARY' not handled in switch [-Wswitch]
   16 |     switch (n->kind) {
      |             ^~~~~~~
1 warning generated.
```

Every time you add a node kind, this warning lists every walk that now needs a case, which is
the biggest reason to keep the `switch` free of a `default`.
````
