---
id: evaluating-expressions
title: "Evaluating expressions"
summary: "Rendering an AST back to text was a warm-up; evaluating it is the real job — turning `age > 30 AND city = 'Oslo'` plus a row of data into a single `true` or `false`. This lesson writes `evalExpr`, a visitor that returns a `string | number | boolean` instead of a string, looks columns up in a row, dispatches the eight operators, and meets the first place the type system cannot help: comparing two values whose types it only knows as a union."
minutes: 26
objectives:
  - "Write `evalExpr` that returns a runtime value, not text"
  - "Resolve a `Column` node by looking its name up in a row"
  - "Dispatch the comparison and boolean operators from a `Binary` node"
  - "Give the engine a `Value = string | number | boolean` result type"
  - "See why comparing two `Value`s needs a runtime `typeof` guard the compiler will not write for you"
sources:
  - title: "Crafting Interpreters: Evaluating Expressions"
    url: https://craftinginterpreters.com/evaluating-expressions.html
  - title: "TypeScript Handbook: Everyday Types — union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
resources:
  - title: "MDN: Equality comparisons and sameness"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Equality_comparisons_and_sameness
    kind: reference
    note: "What `===` and the relational operators actually do in JavaScript — the runtime behaviour the evaluator is wiring the AST operators to."
  - title: "TypeScript Handbook: Narrowing — typeof type guards"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#typeof-type-guards
    kind: reference
    note: "How `typeof x === \"number\"` narrows a union at runtime — the guard the comparison helper uses to recover a concrete type the compiler lost."
---

## From text to a value

The walker in the last lesson returned a `string`. To *evaluate* the tree, the walker returns a **value** — and a value here can be a number (`42`), a string (`"Oslo"`), or a boolean (the result of a comparison). That is one type:

```text
type Value = string | number | boolean
```

Evaluation also needs data. A **row** is a record of columns to their values, which in this engine are text or numbers:

```text
type Row = Record<string, string | number>
```

Now the visitor. It has the same shape as `show` — a `switch` on `e.kind` — but each case produces a `Value`. Leaf nodes are easy: a `Number` or `String` node returns its literal, and a `Column` node looks its name up in the row. A `Binary` node evaluates its two children and combines them:

```console runnable
$ mkdir -p ~/lab/evaluating-the-ast/eval

$ cd ~/lab/evaluating-the-ast/eval

$ cat > eval.ts <<'EOF'
type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
type Expr =
  | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
  | { kind: "Column"; name: string }
  | { kind: "Number"; value: number }
  | { kind: "String"; value: string }

type Row = Record<string, string | number>
type Value = string | number | boolean

function order(l: Value, r: Value): number {
  if (typeof l === "number" && typeof r === "number") return l - r
  if (typeof l === "string" && typeof r === "string") return l < r ? -1 : l > r ? 1 : 0
  throw new Error(`cannot compare ${typeof l} with ${typeof r}`)
}

function evalBinary(op: BinaryOp, l: Value, r: Value): Value {
  switch (op) {
    case "=":
      return l === r
    case "!=":
      return l !== r
    case "<":
      return order(l, r) < 0
    case ">":
      return order(l, r) > 0
    case "<=":
      return order(l, r) <= 0
    case ">=":
      return order(l, r) >= 0
    case "AND":
      return Boolean(l) && Boolean(r)
    case "OR":
      return Boolean(l) || Boolean(r)
    default: {
      const _exhaustive: never = op
      return _exhaustive
    }
  }
}

function evalExpr(e: Expr, row: Row): Value {
  switch (e.kind) {
    case "Number":
      return e.value
    case "String":
      return e.value
    case "Column":
      return row[e.name]
    case "Binary":
      return evalBinary(e.op, evalExpr(e.left, row), evalExpr(e.right, row))
    default: {
      const _exhaustive: never = e
      return _exhaustive
    }
  }
}

const row: Row = { age: 42, city: "Oslo" }

const condition: Expr = {
  kind: "Binary",
  op: "AND",
  left: { kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 30 } },
  right: { kind: "Binary", op: "=", left: { kind: "Column", name: "city" }, right: { kind: "String", value: "Oslo" } },
}

console.log(evalExpr(condition, row))
console.log(evalExpr({ kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 50 } }, row))
EOF
```

```console
$ tsx eval.ts
true
false
```

The first query, `age > 30 AND city = 'Oslo'`, is `true` for the row `{ age: 42, city: "Oslo" }`: `42 > 30` is true, `"Oslo" = "Oslo"` is true, and `AND` combines them. The second, `age > 50`, is `false`. Two things are worth pulling apart: how `Binary` dispatches, and why comparison needed that `order` helper.

## Two levels of dispatch

`evalExpr` dispatches on the **node kind** — is this a column, a literal, a binary operation? A `Binary` node then needs a second decision, on the **operator**, and that is `evalBinary`'s job. Splitting it in two keeps each `switch` about one thing: `evalExpr` walks the tree, `evalBinary` knows the eight operators. The equality operators (`=`, `!=`) map straight onto JavaScript's `===` and `!==`. The boolean operators (`AND`, `OR`) coerce each side to a boolean with `Boolean(...)` and combine them. Both `switch`es keep the `never` default from the last lesson, so adding an operator or a node kind is a guided edit — the subject of this module's final lesson.

## Where the types stop helping

The four relational operators (`<`, `>`, `<=`, `>=`) all route through `order`, which returns a negative number, zero, or a positive number — the same contract as a sort comparator. Why not just write `l < r`? Because `l` and `r` are each a `Value`, which is `string | number | boolean`, and comparing across those types is meaningless: what is `"Oslo" < 42`? The `order` helper uses `typeof` guards to handle the two cases that make sense — number against number, string against string — and treats anything else as an error. Right now that error is a thrown exception; `[[errors-and-result-types]]` is a better home for it, and this module's errors lesson moves it there.

The important part is *why the guard is necessary at all*: the type system knows the sides only as `Value`, so it cannot prove they are the same kind of value, and it will not write the check for you. The next lessons return to exactly this seam — it is where a typed engine still needs runtime decisions. `[[narrowing]]` is the tool that recovers the concrete type at runtime; `typeof l === "number"` narrows `l` from `Value` down to `number` inside the branch.

```quiz
id: ee-column-lookup
question: "In `evalExpr`, how is a `{ kind: \"Column\", name: \"age\" }` node evaluated against a row?"
options:
  - text: "It returns `row[e.name]` — the value stored under that column name in the row"
    correct: true
  - "It returns the string `\"age\"`, the column's name"
  - "It returns the whole row object"
  - "It recursively evaluates the column as another expression"
explain: "A column node names a cell; evaluating it means reading that cell from the current row, `row[e.name]`. The literal nodes carry their own value, but a column's value comes from the data being queried, which is why `evalExpr` takes the `row` as a second argument."
```

## Mistakes

```mistakes
- **Returning the column name instead of its value.** A `Column` node evaluates to `row[e.name]`, the data in that cell — not to `e.name`, which is just the identifier. Confusing the two makes every comparison compare against a column name.
- **Writing `l < r` directly on two `Value`s.** It is meaningless across types and, when both sides share the union type, the compiler allows it anyway. Route relational operators through a helper that checks `typeof` first.
- **Forgetting that `AND`/`OR` take truthiness, not booleans.** The operands of `AND` may themselves be comparisons (already booleans) or raw values. `Boolean(l) && Boolean(r)` is explicit about coercing; relying on `l && r` returning a `Value` leaks a non-boolean out of a condition.
- **Evaluating a `Binary` node without recursing on its children first.** `evalBinary` works on values, not nodes. You must evaluate `e.left` and `e.right` to values before combining them.
- **Giving `evalExpr` a return type of `boolean`.** A sub-expression like the `Number` node `30` evaluates to a number, not a boolean. The result type is the whole `Value` union; only a top-level `WHERE` is expected to be boolean.
```

## Practice

```task
id: ee-eval-condition
title: Evaluate a condition against a row
goal: |
  Work in `~/lab/evaluating-the-ast/task-eval`. Paste the `Expr`, `Row`,
  `Value`, `order`, `evalBinary` and `evalExpr` definitions from the lesson
  into `run.ts`. Then build the AST for `price < 100 AND stock > 0` and
  evaluate it against the row `{ price: 80, stock: 5 }`, logging the result;
  then evaluate the same condition against `{ price: 120, stock: 5 }` and log
  that too.

  The first must print `true` (80 < 100 and 5 > 0) and the second `false`
  (120 is not < 100).
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-eval
hints:
  - 'The condition is a `Binary` `AND` of two `Binary` comparisons.'
  - '`price < 100` is `{ kind: "Binary", op: "<", left: { kind: "Column", name: "price" }, right: { kind: "Number", value: 100 } }`.'
  - 'Call `evalExpr(condition, row)` once per row and log each result.'
checks:
  - name: It evaluates both rows correctly
    run: 'cd /home/learner/lab/evaluating-the-ast/task-eval && tsx run.ts'
    expect: |
      true
      false
  - name: The evaluator type-checks
    run: 'cd /home/learner/lab/evaluating-the-ast/task-eval && tsc --noEmit run.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
solution: |
  cd ~/lab/evaluating-the-ast/task-eval
  cat > run.ts <<'EOF'
  type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
  type Expr =
    | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
    | { kind: "Column"; name: string }
    | { kind: "Number"; value: number }
    | { kind: "String"; value: string }

  type Row = Record<string, string | number>
  type Value = string | number | boolean

  function order(l: Value, r: Value): number {
    if (typeof l === "number" && typeof r === "number") return l - r
    if (typeof l === "string" && typeof r === "string") return l < r ? -1 : l > r ? 1 : 0
    throw new Error(`cannot compare ${typeof l} with ${typeof r}`)
  }

  function evalBinary(op: BinaryOp, l: Value, r: Value): Value {
    switch (op) {
      case "=": return l === r
      case "!=": return l !== r
      case "<": return order(l, r) < 0
      case ">": return order(l, r) > 0
      case "<=": return order(l, r) <= 0
      case ">=": return order(l, r) >= 0
      case "AND": return Boolean(l) && Boolean(r)
      case "OR": return Boolean(l) || Boolean(r)
      default: { const _exhaustive: never = op; return _exhaustive }
    }
  }

  function evalExpr(e: Expr, row: Row): Value {
    switch (e.kind) {
      case "Number": return e.value
      case "String": return e.value
      case "Column": return row[e.name]
      case "Binary": return evalBinary(e.op, evalExpr(e.left, row), evalExpr(e.right, row))
      default: { const _exhaustive: never = e; return _exhaustive }
    }
  }

  const condition: Expr = {
    kind: "Binary", op: "AND",
    left: { kind: "Binary", op: "<", left: { kind: "Column", name: "price" }, right: { kind: "Number", value: 100 } },
    right: { kind: "Binary", op: ">", left: { kind: "Column", name: "stock" }, right: { kind: "Number", value: 0 } },
  }
  console.log(evalExpr(condition, { price: 80, stock: 5 }))
  console.log(evalExpr(condition, { price: 120, stock: 5 }))
  EOF
  tsx run.ts
```
