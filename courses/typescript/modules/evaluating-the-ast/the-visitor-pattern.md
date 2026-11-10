---
id: the-visitor-pattern
title: "The visitor pattern"
summary: "An abstract syntax tree is useless until something walks it, and the classic object-oriented way to walk one — the visitor pattern, with its double dispatch and its accept methods — turns into a single `switch` once the tree is a discriminated union. This lesson takes the `Expr` AST a parser hands over, writes a recursive walker that renders it back to text, and wires the `never`-based exhaustiveness check that turns every node type you forget to handle into a compile error that names the node."
minutes: 24
objectives:
  - "Walk a discriminated-union AST with a `switch` on the `kind` tag"
  - "Recurse into child nodes to handle a tree of arbitrary depth"
  - "See why a union plus `switch` is the visitor pattern without the ceremony"
  - "Add a `never` exhaustiveness check so a missing node type fails to compile"
  - "Read the compiler error that names the exact node you forgot"
sources:
  - title: "Crafting Interpreters: Representing Code — the expression problem"
    url: https://craftinginterpreters.com/representing-code.html#the-expression-problem
  - title: "TypeScript Handbook: Narrowing — discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: Narrowing — exhaustiveness checking"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
resources:
  - title: "Crafting Interpreters: A Tree-Walk Interpreter"
    url: https://craftinginterpreters.com/a-tree-walk-interpreter.html
    kind: docs
    note: "The book this module follows in spirit — it builds the same kind of walker in Java, where the visitor pattern needs the full class ceremony this lesson replaces with a switch."
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
    kind: reference
    note: "The type with no values, which is what an exhaustive switch has left over in its default branch — the mechanism behind the compile-time check here."
---

## A tree you have to walk

By the time a parser is done, a query like `age > 30 AND city = 'Oslo'` is no longer text — it is a tree of typed nodes, an **abstract syntax tree**. `[[a-parser]]` built that tree; this module turns it into answers. But every single thing you do with an AST — print it, evaluate it, type-check it, optimise it — starts the same way: you **walk** it, visiting each node and doing something based on what kind of node it is.

Here is the expression AST, the same discriminated union a parser produces. A learner starting here can take it as given:

```console runnable
$ mkdir -p ~/lab/evaluating-the-ast/visitor

$ cd ~/lab/evaluating-the-ast/visitor

$ cat > show.ts <<'EOF'
type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
type Expr =
  | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
  | { kind: "Column"; name: string }
  | { kind: "Number"; value: number }
  | { kind: "String"; value: string }

function show(e: Expr): string {
  switch (e.kind) {
    case "Binary":
      return `(${show(e.left)} ${e.op} ${show(e.right)})`
    case "Column":
      return e.name
    case "Number":
      return String(e.value)
    case "String":
      return `'${e.value}'`
    default: {
      const _exhaustive: never = e
      return _exhaustive
    }
  }
}

const tree: Expr = {
  kind: "Binary",
  op: "AND",
  left: { kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 30 } },
  right: { kind: "Binary", op: "=", left: { kind: "Column", name: "city" }, right: { kind: "String", value: "Oslo" } },
}
console.log(show(tree))
EOF
```

```console
$ tsx show.ts
((age > 30) AND (city = 'Oslo'))
```

`show` is a **visitor**: a function that takes a node, decides what to do by looking at its `kind`, and returns a result. `Expr` is **recursive** — a `Binary` node holds two more `Expr` nodes — so `show` is recursive too: the `Binary` case calls `show` on `e.left` and `e.right`, and those calls bottom out at the leaf nodes (`Column`, `Number`, `String`) that do not recurse. One function walks a tree of any depth.

## The switch is the narrowing

Each `case` is more than a branch — it is a **narrowing**. The moment you are inside `case "Binary":`, TypeScript knows `e` is the `{ kind: "Binary"; op; left; right }` member and nothing else, so `e.left`, `e.right` and `e.op` are all available and typed. Inside `case "Column":` it knows `e` is the column member, so `e.name` is a `string` — and `e.value` would be an error there, because a column node has no `value`. The `kind` tag is what makes this work: because it is a different string literal in every member, testing it singles out exactly one shape. `[[narrowing]]` and `[[modeling-with-types]]` cover the machinery; here it is the whole engine of the walk.

This is the "visitor pattern" you may have met in an object-oriented language — but without the ceremony. There, because a plain `switch` on a runtime type tag is awkward and unchecked, you add an `accept` method to every node class and a `visitXyz` method to a visitor interface, and lean on **double dispatch** to land in the right method. A discriminated union collapses all of that into one `switch` the compiler understands. The data is the union; the visitor is a function over it.

## Exhaustiveness for free

The payoff is the `default` branch. It assigns the narrowed node to `const _exhaustive: never`. If the `switch` has handled every member of the union, then control can never reach `default`, so `e` there has type `never` — and assigning `never` to `never` is fine. But leave a case out, and the forgotten member flows into `default`, where it will not fit `never`:

```console
$ cat > missing-case.ts <<'EOF'
type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
type Expr =
  | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
  | { kind: "Column"; name: string }
  | { kind: "Number"; value: number }
  | { kind: "String"; value: string }

function show(e: Expr): string {
  switch (e.kind) {
    case "Binary":
      return `(${show(e.left)} ${e.op} ${show(e.right)})`
    case "Column":
      return e.name
    case "Number":
      return String(e.value)
    default: {
      const _exhaustive: never = e
      return _exhaustive
    }
  }
}
EOF

$ tsc --noEmit missing-case.ts
missing-case.ts(17,13): error TS2322: Type '{ kind: "String"; value: string; }' is not assignable to type 'never'.
```

**TS2322**, and the message *names the node you forgot*: `{ kind: "String"; value: string }`. Without this branch, a missing case is silent — `show` would fall off the end and return `undefined` for a string node, a bug no test might catch. With it, "did I handle every kind of node?" stops being a question you must remember to ask and becomes one the compiler answers. That matters more with every node type the AST grows, which is exactly what the last lesson of this module leans on. `[[the-top-and-bottom]]` explains why only `never` is assignable to `never`.

```quiz
id: vp-why-never
question: "In an exhaustive `switch (e.kind)`, why does assigning `e` to `const _exhaustive: never` in the `default` branch catch a forgotten case?"
options:
  - text: "If every member is handled, `e` in `default` is narrowed to `never`; a forgotten member reaches `default` with its own type, which is not assignable to `never`, so it fails to compile"
    correct: true
  - "`never` runs the default branch at runtime and throws if any case is missing"
  - "`never` is a special keyword that counts the cases in the switch"
  - "The compiler reruns the switch with every possible value to check coverage"
explain: "Exhaustiveness is a purely static effect of narrowing. Each handled `case` removes a member from what `e` could still be; if all are removed, `default` sees `never`. A missing member survives to `default` with a real type, and only `never` is assignable to `never`, so the assignment is rejected at compile time — no runtime check involved."
```

## Mistakes

```mistakes
- **Walking the AST with `if (e.kind === "Binary")` chains and no final `else`.** A chain works but has no exhaustiveness safety net — add a node type and nothing complains. Prefer a `switch` with a `never` default so new nodes are flagged.
- **Forgetting to recurse.** The `Binary` case must call the walker on `e.left` and `e.right`. Handling the node but not its children silently ignores whole branches of the tree.
- **Returning `undefined` from a missing case instead of failing to compile.** Omitting the `never` default means a forgotten node type returns `undefined` at runtime. Keep the default so the gap is a compile error.
- **Reaching for a field before narrowing.** `e.value` is only available once a `case` has proven `e` is a `Number` or `String` node. Reading it on the bare `Expr` is an error, because `Binary` and `Column` nodes have no `value`.
- **Using a non-literal `kind`.** The tag must be a string literal that differs per member. A `kind: string` cannot narrow the union, so the whole visitor falls apart.
```

## Practice

```task
id: vp-show-tree
title: Render an AST back to text
goal: |
  Work in `~/lab/evaluating-the-ast/task-show`. Paste the `Expr`/`BinaryOp`
  types from the lesson, then write `function show(e: Expr): string` that
  renders a node back to text: a `Binary` as `` `(${show(left)} ${op} ${show(right)})` ``,
  a `Column` as its `name`, a `Number` as its digits, and a `String` as the
  value wrapped in single quotes. Include the `never` default so the walk is
  exhaustive.

  Put it in `show.ts`, and log `show` of the tree for `age >= 18 OR name = 'root'`
  — a `Binary` `OR` whose left is `age >= 18` and whose right is `name = 'root'`.
  It must print exactly `((age >= 18) OR (name = 'root'))`.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-show
hints:
  - 'The `Binary` case is recursive: `` `(${show(e.left)} ${e.op} ${show(e.right)})` ``.'
  - 'A `String` node renders with quotes: `` `''${e.value}''` ``. A `Column` renders as just `e.name`.'
  - 'The `default` branch is `const _exhaustive: never = e; return _exhaustive`.'
checks:
  - name: It renders the tree with correct parenthesisation
    run: 'cd /home/learner/lab/evaluating-the-ast/task-show && tsx show.ts'
    expect: "((age >= 18) OR (name = 'root'))"
  - name: show type-checks with the exhaustive default
    run: 'cd /home/learner/lab/evaluating-the-ast/task-show && tsc --noEmit show.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
solution: |
  cd ~/lab/evaluating-the-ast/task-show
  cat > show.ts <<'EOF'
  type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
  type Expr =
    | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
    | { kind: "Column"; name: string }
    | { kind: "Number"; value: number }
    | { kind: "String"; value: string }

  function show(e: Expr): string {
    switch (e.kind) {
      case "Binary":
        return `(${show(e.left)} ${e.op} ${show(e.right)})`
      case "Column":
        return e.name
      case "Number":
        return String(e.value)
      case "String":
        return `'${e.value}'`
      default: {
        const _exhaustive: never = e
        return _exhaustive
      }
    }
  }

  const tree: Expr = {
    kind: "Binary",
    op: "OR",
    left: { kind: "Binary", op: ">=", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 18 } },
    right: { kind: "Binary", op: "=", left: { kind: "Column", name: "name" }, right: { kind: "String", value: "root" } },
  }
  console.log(show(tree))
  EOF
  tsx show.ts
```

```task
id: vp-count-nodes
title: Count the nodes in a tree
goal: |
  Work in `~/lab/evaluating-the-ast/task-count`. Using the same `Expr` type,
  write `function size(e: Expr): number` that returns how many nodes the tree
  contains: a leaf (`Column`, `Number`, `String`) is `1`, and a `Binary` is
  `1` plus the sizes of its two children. Use a `switch` with a `never`
  default.

  Put it in `size.ts` and log `size` of the tree for `age > 30 AND city = 'Oslo'`,
  which has five nodes: the `AND`, two inner `Binary` nodes, and — wait, count
  them by running it. It must print `7`.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-count
hints:
  - 'The `Binary` case returns `1 + size(e.left) + size(e.right)`.'
  - 'Every leaf case returns `1`.'
  - 'The tree `age > 30 AND city = ''Oslo''` is `AND(> (age, 30), = (city, ''Oslo''))`: three `Binary` nodes and four leaves.'
checks:
  - name: It counts every node in the tree
    run: 'cd /home/learner/lab/evaluating-the-ast/task-count && tsx size.ts'
    expect: "7"
  - name: size type-checks
    run: 'cd /home/learner/lab/evaluating-the-ast/task-count && tsc --noEmit size.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
solution: |
  cd ~/lab/evaluating-the-ast/task-count
  cat > size.ts <<'EOF'
  type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
  type Expr =
    | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
    | { kind: "Column"; name: string }
    | { kind: "Number"; value: number }
    | { kind: "String"; value: string }

  function size(e: Expr): number {
    switch (e.kind) {
      case "Binary":
        return 1 + size(e.left) + size(e.right)
      case "Column":
        return 1
      case "Number":
        return 1
      case "String":
        return 1
      default: {
        const _exhaustive: never = e
        return _exhaustive
      }
    }
  }

  const tree: Expr = {
    kind: "Binary",
    op: "AND",
    left: { kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 30 } },
    right: { kind: "Binary", op: "=", left: { kind: "Column", name: "city" }, right: { kind: "String", value: "Oslo" } },
  }
  console.log(size(tree))
  EOF
  tsx size.ts
```
