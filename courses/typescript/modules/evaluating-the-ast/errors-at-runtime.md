---
id: errors-at-runtime
title: "Errors at runtime"
summary: "So far the engine fails by throwing. An unknown table, a missing column and a comparison across types all raise exceptions that the `Row[]` return type of `execute` never mentions. This lesson turns every one of those failures into a value, a `QueryError` union wrapped in a `Result<T>`. The result is threaded through `order`, `evalExpr` and `execute` with an early return on failure, so the caller gets back either rows or a typed error, and the compiler makes it check which one."
minutes: 28
objectives:
  - "Explain why a thrown exception does not show in the type of a function"
  - "Model the failures of the engine as a `QueryError` discriminated union"
  - "Wrap results in a generic `Result<T>` with `ok` and `err` constructors"
  - "Thread `Result` through `order`, `evalExpr` and `execute` with early returns"
  - "Make the caller check `ok` before it can reach the rows"
sources:
  - title: "Rust By Example: Result"
    url: https://doc.rust-lang.org/rust-by-example/error/result.html
  - title: "TypeScript Handbook: Narrowing (discriminated unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "MDN: throw statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/throw
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "Why `Result<T>` is generic. It wraps a success value of any type, such as a `Value`, a `number` or a `Row[]`, while the error side stays the same `QueryError`."
  - title: "MDN: in operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/in
    kind: reference
    note: "The check behind `UnknownColumn`. `e.name in row` asks whether the row has that key at all, which tells a missing column apart from one whose value is falsy."
---

## A throw does not show in the type

`execute` has the signature `(stmt: SelectStatement, db: Database): Row[]`. Read it, and you would think that the only outcome is a list of rows. But the engine throws. It throws `no such table` for an unknown table, and `order` throws `cannot compare` for a comparison across types. A missing column is worse. It reads as `undefined`, so `salary = 10` quietly matches no rows, and `salary > 10` throws `cannot compare undefined with number`, which does not mention the column at all.

None of that is in the type. A caller that writes `const rows = execute(stmt, db)` gets a `Row[]` according to the compiler and an exception according to reality, and nothing told them to wrap the call in a `try`.

That is the problem with exceptions as the channel for failure. They travel outside the type system. The fix is to make failure a value that the type has to mention. Instead of returning `Row[]` and sometimes throwing, `execute` returns a `Result<Row[]>`, which is either rows or an error, and the caller cannot read the rows without first checking which one it got. This is the pattern from [[errors-and-result-types]], applied to the engine from end to end.

## An error is a value

First, name the ways in which a query can fail. There are three, and they become a `QueryError` discriminated union. Each member is tagged with a `kind` and carries only the data that its failure needs.

```ts
type QueryError =
  | { kind: "UnknownTable"; table: string }
  | { kind: "UnknownColumn"; column: string }
  | { kind: "TypeMismatch"; detail: string }
```

Then the wrapper. `Result<T>` is a union of two members, a success that carries a value of the type `T`, or a failure that carries a `QueryError`. It is generic, because the success type varies. `order` succeeds with a `number`, `evalExpr` with a `Value` and `execute` with a `Row[]`, while the failure side is always the same.

```ts
type Result<T> = { ok: true; value: T } | { ok: false; error: QueryError }

function ok<T>(value: T): Result<T> {
  return { ok: true, value }
}
function err(error: QueryError): Result<never> {
  return { ok: false, error }
}
```

`ok` and `err` are small constructors that save writing the object literal every time. `err` returns `Result<never>`. It never carries a success value, and `never` is assignable to every `T`, so an `err(...)` fits wherever a `Result<T>` is expected. That is why one `err` helper works for every return type in the engine. [[the-top-and-bottom]] covers `never` as the bottom type.

## Threading the Result through

Now every function that can fail returns a `Result`, and every caller checks it before using the value. `result.ts` is the whole engine rewritten that way, followed by four queries. The `ORDER BY` step from the earlier engine is left out here, to keep the focus on how errors travel, and it would thread a `Result` the same way.

```console runnable
$ mkdir -p ~/lab/evaluating-the-ast/result

$ cd ~/lab/evaluating-the-ast/result

$ cat > result.ts <<'EOF'
type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
type Expr =
  | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
  | { kind: "Column"; name: string }
  | { kind: "Number"; value: number }
  | { kind: "String"; value: string }

type Row = Record<string, string | number>
type Value = string | number | boolean

type QueryError =
  | { kind: "UnknownTable"; table: string }
  | { kind: "UnknownColumn"; column: string }
  | { kind: "TypeMismatch"; detail: string }

type Result<T> = { ok: true; value: T } | { ok: false; error: QueryError }

function ok<T>(value: T): Result<T> {
  return { ok: true, value }
}
function err(error: QueryError): Result<never> {
  return { ok: false, error }
}

function order(l: Value, r: Value): Result<number> {
  if (typeof l === "number" && typeof r === "number") return ok(l - r)
  if (typeof l === "string" && typeof r === "string") return ok(l < r ? -1 : l > r ? 1 : 0)
  return err({ kind: "TypeMismatch", detail: `cannot compare ${typeof l} with ${typeof r}` })
}

function evalBinary(op: BinaryOp, l: Value, r: Value): Result<Value> {
  switch (op) {
    case "=": return ok(l === r)
    case "!=": return ok(l !== r)
    case "AND": return ok(Boolean(l) && Boolean(r))
    case "OR": return ok(Boolean(l) || Boolean(r))
    case "<": { const c = order(l, r); return c.ok ? ok(c.value < 0) : c }
    case ">": { const c = order(l, r); return c.ok ? ok(c.value > 0) : c }
    case "<=": { const c = order(l, r); return c.ok ? ok(c.value <= 0) : c }
    case ">=": { const c = order(l, r); return c.ok ? ok(c.value >= 0) : c }
    default: { const _exhaustive: never = op; return _exhaustive }
  }
}

function evalExpr(e: Expr, row: Row): Result<Value> {
  switch (e.kind) {
    case "Number": return ok(e.value)
    case "String": return ok(e.value)
    case "Column":
      if (!(e.name in row)) return err({ kind: "UnknownColumn", column: e.name })
      return ok(row[e.name])
    case "Binary": {
      const l = evalExpr(e.left, row)
      if (!l.ok) return l
      const r = evalExpr(e.right, row)
      if (!r.ok) return r
      return evalBinary(e.op, l.value, r.value)
    }
    default: { const _exhaustive: never = e; return _exhaustive }
  }
}

type Column = { kind: "Star" } | { kind: "Named"; name: string }
interface SelectStatement {
  kind: "Select"
  columns: Column[]
  from: string
  where?: Expr
}
type Table = Row[]
type Database = Record<string, Table>

function project(columns: Column[], row: Row): Row {
  if (columns.some((c) => c.kind === "Star")) return row
  const out: Row = {}
  for (const c of columns) {
    if (c.kind === "Named") out[c.name] = row[c.name]
  }
  return out
}

function execute(stmt: SelectStatement, db: Database): Result<Row[]> {
  const table = db[stmt.from]
  if (table === undefined) return err({ kind: "UnknownTable", table: stmt.from })
  const out: Row[] = []
  for (const row of table) {
    if (stmt.where) {
      const w = evalExpr(stmt.where, row)
      if (!w.ok) return w
      if (w.value !== true) continue
    }
    out.push(project(stmt.columns, row))
  }
  return ok(out)
}

const db: Database = {
  users: [
    { name: "Ada", age: 36 },
    { name: "Grace", age: 85 },
  ],
}

const star: Column[] = [{ kind: "Star" }]

console.log(JSON.stringify(execute({ kind: "Select", columns: star, from: "orders" }, db)))
console.log(
  JSON.stringify(
    execute(
      { kind: "Select", columns: star, from: "users",
        where: { kind: "Binary", op: ">", left: { kind: "Column", name: "salary" }, right: { kind: "Number", value: 10 } } },
      db,
    ),
  ),
)
console.log(
  JSON.stringify(
    execute(
      { kind: "Select", columns: star, from: "users",
        where: { kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "String", value: "old" } } },
      db,
    ),
  ),
)
const good = execute(
  { kind: "Select", columns: [{ kind: "Named", name: "name" }], from: "users",
    where: { kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 40 } } },
  db,
)
if (good.ok) {
  console.log("rows: " + JSON.stringify(good.value))
} else {
  console.log("error: " + good.error.kind)
}
EOF

$ tsx result.ts
{"ok":false,"error":{"kind":"UnknownTable","table":"orders"}}
{"ok":false,"error":{"kind":"UnknownColumn","column":"salary"}}
{"ok":false,"error":{"kind":"TypeMismatch","detail":"cannot compare number with string"}}
rows: [{"name":"Grace"}]
```

The first three queries each hit one failure, and each line is the whole `Result` printed with `JSON.stringify`, so you see `ok` and then `error`. The last query succeeds.

- `SELECT * FROM orders` names a table that does not exist, so `execute` returns `UnknownTable` with the name `orders` before it reads a single row.
- `WHERE salary > 10` names a column that the rows do not have. `evalExpr` checks `e.name in row` and returns `UnknownColumn` with the name `salary`, instead of reading `undefined`.
- `WHERE age > 'old'` compares a number with a string. `order` returns `TypeMismatch`, and its `detail` is the same text that the old `throw` used.
- `SELECT name FROM users WHERE age > 40` succeeds, and the program prints its rows inside `if (good.ok)`.

Every error is a plain object now, a `kind` and its data, not a stack trace. Three patterns carry the whole rewrite.

- `order` reports instead of throwing. Its last line was a `throw`, and now it is `return err(...)` with a `TypeMismatch`.
- Every caller unwraps before using the value. The `Binary` case of `evalExpr` evaluates the left child, and `if (!l.ok) return l` stops the moment that it failed. It passes the same error straight up, because `l` is already a `Result`. Only once both children are known to be good does it reach `l.value` and `r.value`. The `<` case in `evalBinary` does the same in one line, `const c = order(l, r); return c.ok ? ok(c.value < 0) : c`.
- `execute` adds the failure that only it can see, `UnknownTable` when `db[stmt.from]` is missing, and passes any error from `evalExpr` out of the `WHERE` loop with `if (!w.ok) return w`.

The shape `if (!x.ok) return x` is the heart of it. It is how you carry an error up a chain of calls by hand. `throw` did that automatically, but now the error is visible in every signature, and the compiler checks that you handled it. Outside `if (good.ok)`, the compiler does not let you touch `good.value`, because the union might still be the error side. That is the guarantee that the `Row[]` return type never gave. The failure is in the type, and the type makes you handle it. [[unions-and-literals]] is where discriminating on a tag first appeared, and here it does real work at the boundary of the engine.

```quiz
id: er-early-return
question: "In the `Binary` case of `evalExpr`, what does `if (!l.ok) return l` accomplish?"
options:
  - text: "It stops as soon as the left child fails and passes that same error up, because `l` is already a `Result` that holds it"
    correct: true
  - "It throws the error for a `try` and a `catch` higher up, because returning a failure throws it again"
  - "It turns the error into a default `Value`, because evaluation has to continue"
  - "It evaluates the left child again until it succeeds, because a failed `Result` is retried"
explain: "`l` is a `Result<Value>`. When `l.ok` is false, `l` is the failure side, which carries a `QueryError`, so returning `l` passes that exact error upward without wrapping it again. It is the manual version of letting a `throw` travel up, but typed and explicit. Only after both children are confirmed `ok` does the code reach `l.value` and `r.value`."
```

## Mistakes

```mistakes
- **Reading `.value` before checking `.ok`.** On a `Result<T>`, the `value` field exists only on the success side. The compiler blocks `r.value` until you narrow with `if (r.ok)`, so do the check first, every time.
- **Wrapping an error again when you could pass it through.** When a child returns a failure, `return l` forwards it unchanged. Writing `return err(l.error)` works but adds noise, because the existing `Result` already holds the error.
- **Giving `err` a concrete success type.** `err` returns `Result<never>`, so one helper fits every `Result<T>`. Typing it `Result<Value>` or `Result<Row[]>` would force a separate constructor for each return type.
- **Mixing throws back in.** The point is one channel for failure. If `order` throws but `evalExpr` returns a `Result`, callers have to handle both, and the type still lies. Once you choose `Result`, every function that can fail returns one.
- **Testing `w.value` without the `=== true`.** The result of a `WHERE` is a `Value`. Keep `if (w.value !== true) continue`, so that only a literal `true` keeps a row, exactly as in the engine that threw.
```

## Practice

```task
id: er-report-results
title: Report each query as ok or error
goal: |
  Work in `~/lab/evaluating-the-ast/task-result`. Write `run.ts`, which holds
  the whole engine from the lesson that returns a `Result`, with the
  `QueryError` union, `Result<T>`, `ok`, `err`, `order`, `evalBinary`,
  `evalExpr`, `project` and `execute`. Add the `users` table
  `[{ name: "Ada", age: 36 }, { name: "Grace", age: 85 }]` and a helper
  `report(r: Result<Row[]>)`, which prints `ok: ` and the rows as JSON when
  `r.ok` is true, and `error: ` and the `kind` of the error otherwise.

  Call `report` on two queries, first `SELECT * FROM orders`, which names a
  table that does not exist, and then `SELECT name FROM users WHERE age > 40`.

  The first check runs `tsx run.ts` and expects `error: UnknownTable` and then
  `ok: [{"name":"Grace"}]`. The second runs `tsc --noEmit run.ts` and prints
  `clean` when the output has no `error TS` line.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-result
hints:
  - 'Copy the whole engine from the lesson, including `ok`, `err` and the `QueryError` union.'
  - '`report` narrows first, with `if (r.ok) console.log("ok: " + JSON.stringify(r.value)) else console.log("error: " + r.error.kind)`.'
  - 'The first query names a table that is not in the database, so `execute` returns `err({ kind: "UnknownTable", ... })` before evaluating any row.'
checks:
  - name: It reports both queries
    run: 'cd /home/learner/lab/evaluating-the-ast/task-result && tsx run.ts'
    expect: |
      error: UnknownTable
      ok: [{"name":"Grace"}]
  - name: The engine type-checks
    run: 'cd /home/learner/lab/evaluating-the-ast/task-result && tsc --noEmit run.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
solution: |
  cd ~/lab/evaluating-the-ast/task-result
  cat > run.ts <<'EOF'
  type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
  type Expr =
    | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
    | { kind: "Column"; name: string }
    | { kind: "Number"; value: number }
    | { kind: "String"; value: string }

  type Row = Record<string, string | number>
  type Value = string | number | boolean

  type QueryError =
    | { kind: "UnknownTable"; table: string }
    | { kind: "UnknownColumn"; column: string }
    | { kind: "TypeMismatch"; detail: string }

  type Result<T> = { ok: true; value: T } | { ok: false; error: QueryError }

  function ok<T>(value: T): Result<T> {
    return { ok: true, value }
  }
  function err(error: QueryError): Result<never> {
    return { ok: false, error }
  }

  function order(l: Value, r: Value): Result<number> {
    if (typeof l === "number" && typeof r === "number") return ok(l - r)
    if (typeof l === "string" && typeof r === "string") return ok(l < r ? -1 : l > r ? 1 : 0)
    return err({ kind: "TypeMismatch", detail: `cannot compare ${typeof l} with ${typeof r}` })
  }

  function evalBinary(op: BinaryOp, l: Value, r: Value): Result<Value> {
    switch (op) {
      case "=": return ok(l === r)
      case "!=": return ok(l !== r)
      case "AND": return ok(Boolean(l) && Boolean(r))
      case "OR": return ok(Boolean(l) || Boolean(r))
      case "<": { const c = order(l, r); return c.ok ? ok(c.value < 0) : c }
      case ">": { const c = order(l, r); return c.ok ? ok(c.value > 0) : c }
      case "<=": { const c = order(l, r); return c.ok ? ok(c.value <= 0) : c }
      case ">=": { const c = order(l, r); return c.ok ? ok(c.value >= 0) : c }
      default: { const _exhaustive: never = op; return _exhaustive }
    }
  }

  function evalExpr(e: Expr, row: Row): Result<Value> {
    switch (e.kind) {
      case "Number": return ok(e.value)
      case "String": return ok(e.value)
      case "Column":
        if (!(e.name in row)) return err({ kind: "UnknownColumn", column: e.name })
        return ok(row[e.name])
      case "Binary": {
        const l = evalExpr(e.left, row)
        if (!l.ok) return l
        const r = evalExpr(e.right, row)
        if (!r.ok) return r
        return evalBinary(e.op, l.value, r.value)
      }
      default: { const _exhaustive: never = e; return _exhaustive }
    }
  }

  type Column = { kind: "Star" } | { kind: "Named"; name: string }
  interface SelectStatement {
    kind: "Select"
    columns: Column[]
    from: string
    where?: Expr
  }
  type Table = Row[]
  type Database = Record<string, Table>

  function project(columns: Column[], row: Row): Row {
    if (columns.some((c) => c.kind === "Star")) return row
    const out: Row = {}
    for (const c of columns) {
      if (c.kind === "Named") out[c.name] = row[c.name]
    }
    return out
  }

  function execute(stmt: SelectStatement, db: Database): Result<Row[]> {
    const table = db[stmt.from]
    if (table === undefined) return err({ kind: "UnknownTable", table: stmt.from })
    const out: Row[] = []
    for (const row of table) {
      if (stmt.where) {
        const w = evalExpr(stmt.where, row)
        if (!w.ok) return w
        if (w.value !== true) continue
      }
      out.push(project(stmt.columns, row))
    }
    return ok(out)
  }

  const db: Database = {
    users: [
      { name: "Ada", age: 36 },
      { name: "Grace", age: 85 },
    ],
  }

  function report(r: Result<Row[]>): void {
    if (r.ok) {
      console.log("ok: " + JSON.stringify(r.value))
    } else {
      console.log("error: " + r.error.kind)
    }
  }

  report(execute({ kind: "Select", columns: [{ kind: "Star" }], from: "orders" }, db))
  report(
    execute(
      { kind: "Select", columns: [{ kind: "Named", name: "name" }], from: "users",
        where: { kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 40 } } },
      db,
    ),
  )
  EOF
  tsx run.ts
```
