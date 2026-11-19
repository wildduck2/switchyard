---
id: evaluating-expressions
title: "Evaluating expressions"
summary: "Rendering an AST back to text was a warm-up. Evaluating it is the real job, turning `age > 30 AND city = 'Oslo'` and a row of data into a single `true` or `false`. This lesson writes `evalExpr`, a visitor that returns a `string | number | boolean` instead of a string. It looks columns up in a row, dispatches the eight operators and meets the first place where the type system cannot help, comparing two values whose types it only knows as a union."
minutes: 26
objectives:
  - "Write `evalExpr`, which returns a value at runtime instead of text"
  - "Resolve a `Column` node by looking its name up in a row"
  - "Dispatch the comparison and boolean operators from a `Binary` node"
  - "Give the engine the result type `Value = string | number | boolean`"
  - "Explain why comparing two `Value`s needs a `typeof` guard that the compiler does not write for you"
sources:
  - title: "Crafting Interpreters: Evaluating Expressions"
    url: https://craftinginterpreters.com/evaluating-expressions.html
  - title: "TypeScript Handbook: Everyday Types (union types)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
resources:
  - title: "MDN: Equality comparisons and sameness"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Equality_comparisons_and_sameness
    kind: reference
    note: "What `===` and the relational operators do in JavaScript, which is the behavior at runtime that the evaluator wires the operators of the AST to."
  - title: "TypeScript Handbook: Narrowing (typeof type guards)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#typeof-type-guards
    kind: reference
    note: "How `typeof x === \"number\"` narrows a union at runtime. The comparison helper uses this guard to recover a concrete type that the compiler lost."
---

## From text to a value

The walker in the last lesson returned a `string`. To *evaluate* the tree, the walker returns a value instead, and a value here is a number such as `42`, a string such as `"Oslo"` or a boolean, the result of a comparison. That is one type.

```ts
type Value = string | number | boolean
```

Evaluation also needs data. A *row* maps the names of columns to their values, which in this engine are text or numbers.

```ts
type Row = Record<string, string | number>
```

The visitor has the same shape as `show`, a `switch` on `e.kind`, but each case produces a `Value`. The leaf nodes are easy. A `Number` or a `String` node returns its literal, and a `Column` node looks its name up in the row. A `Binary` node evaluates its two children and combines them. `eval.ts` holds the evaluator, a row and two conditions to evaluate against it.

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

$ tsx eval.ts
true
false
```

The first condition, `age > 30 AND city = 'Oslo'`, is `true` for the row `{ age: 42, city: "Oslo" }`. `42 > 30` is true, `"Oslo" = "Oslo"` is true, and `AND` combines them. The second condition, `age > 50`, prints `false`, because 42 is not greater than 50. Two things are worth pulling apart, how a `Binary` node dispatches, and why the comparisons need the `order` helper.

## Two levels of dispatch

`evalExpr` dispatches on the kind of node, whether it is a column, a literal or a binary operation. A `Binary` node then needs a second decision, on the operator, and that is the job of `evalBinary`. Splitting it in two keeps each `switch` about one thing. `evalExpr` walks the tree, and `evalBinary` knows the eight operators.

- The equality operators `=` and `!=` map straight onto `===` and `!==` in JavaScript.
- The boolean operators `AND` and `OR` turn each side into a boolean with `Boolean(...)` and combine the two.
- The relational operators `<`, `>`, `<=` and `>=` all call `order`, which the next section explains.

Both `switch` statements keep the `never` default from the last lesson, so adding an operator or a kind of node is a guided edit. That is the subject of the last lesson in this module.

## Where the types stop helping

`order` returns a negative number, zero or a positive number, the same contract as a comparator for sorting. Why not write `l < r`? Because `l` and `r` are each a `Value`, and comparing across those types means nothing. What is `"Oslo" < 42`? The `order` helper uses `typeof` guards to handle the two cases that make sense, a number against a number and a string against a string, and treats anything else as an error. For now that error is a thrown exception. [[errors-and-result-types]] covers a better home for it, and the lesson on errors at runtime in this module moves it there.

The important part is why the guard is needed at all. The type system knows both sides only as `Value`, so it cannot prove that they are the same kind of value, and it does not write the check for you. In fact, `l < r` on two `Value`s compiles without a word, which the lesson on types through the engine shows. This seam is where a typed engine still needs decisions at runtime. [[narrowing]] covers the tool that recovers the concrete type. Inside the branch of `typeof l === "number"`, the type of `l` narrows from `Value` down to `number`.

```quiz
id: ee-column-lookup
question: "In `evalExpr`, how is a `{ kind: \"Column\", name: \"age\" }` node evaluated against a row?"
options:
  - text: "It returns `row[e.name]`, because a column names a cell, and its value is whatever the current row stores under that name"
    correct: true
  - "It returns the string `\"age\"`, because the name of the column is its value"
  - "It returns the whole row object, because a column stands for the row"
  - "It evaluates the column as another expression, because every node is evaluated recursively"
explain: "A column node names a cell, and evaluating it reads that cell from the current row, `row[e.name]`. The literal nodes carry their own value, but the value of a column comes from the data that is being queried, which is why `evalExpr` takes the `row` as its second argument."
```

## Mistakes

```mistakes
- **Returning the name of the column instead of its value.** A `Column` node evaluates to `row[e.name]`, the data in that cell, not to `e.name`, which is only the identifier. Mixing them up makes every comparison compare against a column name.
- **Writing `l < r` directly on two `Value`s.** Across types it means nothing, and the compiler allows it anyway, because both sides have the same union type. Send the relational operators through a helper that checks `typeof` first.
- **Forgetting that `AND` and `OR` work on truthiness.** The operands of `AND` may be comparisons, which are already booleans, or raw values. `Boolean(l) && Boolean(r)` makes the conversion explicit. A bare `l && r` returns one of its operands, so a value that is not a boolean leaks out of a condition.
- **Combining a `Binary` node without evaluating its children first.** `evalBinary` works on values, not nodes. Evaluate `e.left` and `e.right` to values before combining them.
- **Giving `evalExpr` the return type `boolean`.** A sub-expression such as the `Number` node `30` evaluates to a number, not a boolean. The result type is the whole `Value` union, and only a top-level `WHERE` is expected to be a boolean.
```

## Practice

```task
id: ee-eval-condition
title: Evaluate a condition against a row
goal: |
  Work in `~/lab/evaluating-the-ast/task-eval`. Copy the `BinaryOp`, `Expr`,
  `Row` and `Value` types and the `order`, `evalBinary` and `evalExpr`
  functions from the lesson into `run.ts`. Then build the AST for
  `price < 100 AND stock > 0`, evaluate it against the row
  `{ price: 80, stock: 5 }` and log the result. Evaluate the same condition
  against `{ price: 120, stock: 5 }` and log that result too.

  The first check runs `tsx run.ts` and expects `true` and then `false`,
  because 80 is below 100 and 120 is not. The second runs
  `tsc --noEmit run.ts` and prints `clean` when the output has no `error TS`
  line.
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
