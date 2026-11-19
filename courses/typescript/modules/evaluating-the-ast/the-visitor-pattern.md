---
id: the-visitor-pattern
title: "The visitor pattern"
summary: "An abstract syntax tree does nothing until something walks it. The classic object-oriented way to walk one is the visitor pattern, with double dispatch and an `accept` method on every node, and once the tree is a discriminated union, all of that becomes a single `switch`. This lesson takes the `Expr` tree that a parser hands over, writes a recursive walker that renders it back to text and adds the check with `never` that turns every forgotten kind of node into a compile error that names the node."
minutes: 24
objectives:
  - "Walk a discriminated-union AST with a `switch` on the `kind` tag"
  - "Recurse into the child nodes to handle a tree of any depth"
  - "Explain why a union and a `switch` are the visitor pattern without the ceremony"
  - "Add a `never` check, so that a missing kind of node fails to compile"
  - "Read the compiler error that names the node you forgot"
sources:
  - title: "Crafting Interpreters: Representing Code (the expression problem)"
    url: https://craftinginterpreters.com/representing-code.html#the-expression-problem
  - title: "TypeScript Handbook: Narrowing (discriminated unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: Narrowing (exhaustiveness checking)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
resources:
  - title: "Crafting Interpreters: A Tree-Walk Interpreter"
    url: https://craftinginterpreters.com/a-tree-walk-interpreter.html
    kind: docs
    note: "The book that this module follows in spirit. It builds the same kind of walker in Java, where the visitor pattern needs the full ceremony of classes that this lesson replaces with a `switch`."
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
    kind: reference
    note: "The type with no values, which is what an exhaustive `switch` has left over in its `default` branch. It is the mechanism behind the check at compile time in this lesson."
---

## A tree you have to walk

By the time a parser is done, a query such as `age > 30 AND city = 'Oslo'` is no longer text. It is a tree of typed nodes, an *abstract syntax tree*, or AST. [[a-parser]] builds that tree, and this module turns it into answers. Everything you do with an AST starts the same way, whether you print it, evaluate it, check its types or optimize it. You *walk* it, visiting each node and acting on the kind of node it is.

The expression AST here is the same discriminated union that a parser produces, so a learner who starts with this module can take it as given. `show.ts` declares the types, builds the tree for `age > 30 AND city = 'Oslo'` by hand and walks it.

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

$ tsx show.ts
((age > 30) AND (city = 'Oslo'))
```

The output is the tree written back as text, with parentheses around every `Binary` node. The outer pair is the `AND`, and the two inner pairs are the `>` and the `=` below it.

`show` is a *visitor*, a function that takes a node, decides what to do by looking at its `kind` and returns a result. `Expr` is recursive, because a `Binary` node holds two more `Expr` nodes, so `show` is recursive too. The `Binary` case calls `show` on `e.left` and `e.right`, and those calls stop at the leaf nodes, `Column`, `Number` and `String`, which do not recurse. One function walks a tree of any depth.

## The switch is the narrowing

Each `case` is more than a branch. It is a narrowing. Inside `case "Binary":`, TypeScript knows that `e` is the `Binary` member and nothing else, so `e.left`, `e.right` and `e.op` are all available and typed. Inside `case "Column":`, it knows that `e` is the column member, so `e.name` is a `string`, and `e.value` would be an error there, because a column node has no `value`. The `kind` tag makes this work. It is a different string literal in every member, so testing it singles out exactly one shape. [[narrowing]] and [[unions-and-literals]] cover the machinery, and here it drives the whole walk.

This is the visitor pattern that you may have met in an object-oriented language, without the ceremony. There, a `switch` on a tag at runtime is awkward and unchecked, so you add an `accept` method to every class of node and a `visit` method for each class to a visitor interface. *Double dispatch*, two method calls in a row, then lands in the right method. A discriminated union collapses all of that into one `switch` that the compiler understands. The data is the union, and the visitor is a function over it.

## Exhaustiveness for free

The payoff is the `default` branch. It assigns the narrowed node to `const _exhaustive: never`. When the `switch` handles every member of the union, control can never reach `default`, so `e` has the type `never` there, and assigning `never` to `never` is fine. Leave a case out, and the forgotten member flows into `default`, where it does not fit `never`. `missing-case.ts` is the same walker without the `String` case.

```console runnable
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

The error is TS2322 at line 17, column 13, the name `_exhaustive`. The message names the node you forgot, `{ kind: "String"; value: string; }`, which is the member that is still left when control reaches `default`.

Now take the `default` branch away as well. `no-default.ts` is `missing-case.ts` without it.

```console runnable
$ cat > no-default.ts <<'EOF'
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
  }
}
EOF

$ tsc --noEmit no-default.ts
no-default.ts(8,25): error TS2366: Function lacks ending return statement and return type does not include 'undefined'.
```

The compiler still notices something, because `show` promises a `string` and the `switch` can fall off its end. TS2366 points at line 8, column 25, the return type `string`. It says that the function can end without a `return`, but not which node causes it, so you have to work that out yourself. And this safety net only exists because every case returns and the function declares its return type. A `switch` whose cases assign a variable instead of returning gets no error at all, and the forgotten node is skipped in silence.

The `never` default works in both shapes, and it names the node. With it, the compiler answers whether every kind of node is handled, so you do not have to remember to ask. That matters more with every kind of node that the AST gains, which is what the last lesson of this module relies on. [[the-top-and-bottom]] explains why only `never` is assignable to `never`.

```quiz
id: vp-why-never
question: "In an exhaustive `switch (e.kind)`, why does assigning `e` to `const _exhaustive: never` in the `default` branch catch a forgotten case?"
options:
  - text: "A forgotten member reaches `default` with its own type, which is not assignable to `never`, because each handled `case` removes its member and only the unhandled ones are left"
    correct: true
  - "`never` runs the `default` branch at runtime and throws when a case is missing, because `never` is a check at runtime"
  - "`never` is a keyword that counts the cases in the `switch`, because the compiler compares that count with the size of the union"
  - "The compiler runs the `switch` with every possible value, because exhaustiveness is tested by running the code"
explain: "Exhaustiveness is a static effect of narrowing. Each handled `case` removes a member from what `e` could still be, and when all of them are removed, `default` sees `never`. A missing member survives to `default` with a real type, and only `never` is assignable to `never`, so the assignment fails at compile time, with no check at runtime."
```

## Mistakes

```mistakes
- **Walking the AST with a chain of `if (e.kind === "Binary")` tests and no final `else`.** A chain works, but nothing checks it. Add a kind of node, and nothing complains. Prefer a `switch` with a `never` default, so that new nodes are flagged.
- **Forgetting to recurse.** The `Binary` case must call the walker on `e.left` and `e.right`. Handling the node but not its children ignores whole branches of the tree without a sound.
- **Leaving out the `never` default.** A function that returns from every case then gets only TS2366, which does not name the node, and a `switch` whose cases do not return gets no error at all. Keep the default, so that the gap is a compile error that names the missing node.
- **Reading a field before narrowing.** `e.value` is only available once a `case` has proven that `e` is a `Number` or a `String` node. Reading it on the bare `Expr` is an error, because `Binary` and `Column` nodes have no `value`.
- **Using a `kind` that is not a literal.** The tag must be a string literal that differs in every member. A `kind: string` cannot narrow the union, and the whole visitor falls apart.
```

## Practice

```task
id: vp-show-tree
title: Render an AST back to text
goal: |
  Work in `~/lab/evaluating-the-ast/task-show`. Copy the `BinaryOp` and `Expr` types from the lesson into `show.ts`, then write `function show(e: Expr): string`, which renders a node back to text.

  - A `Binary` renders as `` `(${show(left)} ${op} ${show(right)})` ``.
  - A `Column` renders as its `name`.
  - A `Number` renders as its digits.
  - A `String` renders as its value in single quotes.

  Keep the `never` default, so that the walk is exhaustive. Then log `show` of the tree for `age >= 18 OR name = 'root'`. That tree is a `Binary` node with the op `OR`, whose left side is `age >= 18` and whose right side is `name = 'root'`.

  The first check runs `tsx show.ts` and expects `((age >= 18) OR (name = 'root'))`. The second runs `tsc --noEmit show.ts` and prints `clean` when the output has no `error TS` line.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-show
hints:
  - 'The `Binary` case is recursive, `` `(${show(e.left)} ${e.op} ${show(e.right)})` ``.'
  - 'A `String` node renders with quotes, `` `''${e.value}''` ``. A `Column` renders as `e.name`.'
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
  Work in `~/lab/evaluating-the-ast/task-count`. With the same `Expr` type,
  write `function size(e: Expr): number`, which returns how many nodes the
  tree contains. A leaf, which is a `Column`, a `Number` or a `String`, counts
  `1`, and a `Binary` counts `1` plus the sizes of its two children. Use a
  `switch` with a `never` default.

  Put it in `size.ts` and log `size` of the tree for
  `age > 30 AND city = 'Oslo'`. That tree has three `Binary` nodes, the `AND`
  and the two comparisons below it, and four leaves.

  The first check runs `tsx size.ts` and expects `7`. The second runs
  `tsc --noEmit size.ts` and prints `clean` when the output has no `error TS`
  line.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-count
hints:
  - 'The `Binary` case returns `1 + size(e.left) + size(e.right)`.'
  - 'Every leaf case returns `1`.'
  - 'The tree for `age > 30 AND city = ''Oslo''` is an `AND` over a `>` and an `=`, and each comparison has a column and a literal below it.'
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
