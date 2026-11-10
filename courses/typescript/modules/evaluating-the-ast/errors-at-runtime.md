---
id: errors-at-runtime
title: "Errors at runtime"
summary: "The engine so far fails by throwing — an unknown table, a missing column and a cross-type comparison all raise exceptions that `execute`'s `Row[]` return type never mentions. This lesson turns every one of those failures into a value: a `QueryError` union wrapped in a `Result<T>`, threaded through `order`, `evalExpr` and `execute` with an early-return on failure, so the caller gets back either rows or a typed error it is forced to handle."
minutes: 28
objectives:
  - "See why a thrown exception is invisible in a function's type"
  - "Model the engine's failures as a `QueryError` discriminated union"
  - "Wrap results in a generic `Result<T>` with `ok` and `err` constructors"
  - "Thread `Result` through `order`, `evalExpr` and `execute` with early returns"
  - "Force the caller to discriminate `ok` before reaching the rows"
sources:
  - title: "Rust By Example: Result"
    url: https://doc.rust-lang.org/rust-by-example/error/result.html
  - title: "TypeScript Handbook: Narrowing — discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "MDN: throw statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/throw
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "Why `Result<T>` is generic: it wraps a success value of any type — a `Value`, a `number`, a `Row[]` — while the error arm stays the same `QueryError`."
  - title: "MDN: in operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/in
    kind: reference
    note: "The check behind `UnknownColumn`: `e.name in row` asks whether the row actually has that key, distinguishing a missing column from one whose value is falsy."
---

## A throw is invisible

`execute` has the signature `(stmt: SelectStatement, db: Database): Row[]`. Read it and you would think the only outcome is a list of rows. But the engine throws — on an unknown table, inside `order` on a cross-type comparison, and it would crash on a missing column too. None of that is in the type. A caller that writes `const rows = execute(stmt, db)` gets a `Row[]` according to the compiler and a thrown exception according to reality, and nothing warned them to wrap it in a `try`.

That is the problem with exceptions as the failure channel: they travel outside the type system. The fix is to make failure a value the type has to mention. Instead of returning `Row[]` and sometimes throwing, `execute` will return a `Result<Row[]>` — *either* rows *or* an error — and the caller cannot read the rows without first checking which one it got. This is the `[[errors-and-result-types]]` pattern applied to the engine end to end.

## An error is a value

First, name the ways a query can fail. There are three, and they become a `QueryError` discriminated union — each arm tagged with a `kind` and carrying just the data that failure needs:

```text
type QueryError =
  | { kind: "UnknownTable"; table: string }
  | { kind: "UnknownColumn"; column: string }
  | { kind: "TypeMismatch"; detail: string }
```

Then the wrapper. `Result<T>` is a two-arm union: a success carrying a value of type `T`, or a failure carrying a `QueryError`. It is generic because the success type varies — `order` succeeds with a `number`, `evalExpr` with a `Value`, `execute` with a `Row[]` — while the failure arm is always the same:

```text
type Result<T> = { ok: true; value: T } | { ok: false; error: QueryError }

function ok<T>(value: T): Result<T> {
  return { ok: true, value }
}
function err(error: QueryError): Result<never> {
  return { ok: false, error }
}
```

`ok` and `err` are tiny constructors that save writing the object literal every time. `err` returns `Result<never>`: it never carries a success value, and `never` is assignable to every `T`, so an `err(...)` fits wherever a `Result<T>` is expected — the reason one `err` helper works for every return type in the engine. `[[the-top-and-bottom]]` is where `never` as the bottom type comes from.

## Threading the Result through

Now every function that could fail returns a `Result`, and every caller checks before using the value. Here is the whole engine rewritten that way:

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
```

Three patterns carry the whole rewrite. **`order` reports instead of throwing**: its last line was a `throw`, and now it is `return err(...)` with a `TypeMismatch`. **Every caller unwraps before using the value**: `evalExpr`'s `Binary` case evaluates the left child, and `if (!l.ok) return l` bails out the moment it failed — passing the *same* error straight up, because `l` is already a `Result`. Only once both children are known good does it reach `l.value` and `r.value`. The `<` case in `evalBinary` does the same in one line: `const c = order(l, r); return c.ok ? ok(c.value < 0) : c`. **`execute` adds the two failures only it can see**: `UnknownTable` when `db[stmt.from]` is missing, and it propagates any `evalExpr` error out of the `WHERE` loop with `if (!w.ok) return w`. The `ORDER BY` step from the earlier engine threads a `Result` the same way and is left out here to keep the focus on propagation.

The shape `if (!x.ok) return x` is the heart of it: it is how you carry an error up a call chain by hand, the manual version of what `throw` did automatically — except now it is visible in every signature, and the compiler checks that you did it.

## Every failure, as data

Run it. The first three queries each hit one failure; the last succeeds:

```console
$ tsx result.ts
{"ok":false,"error":{"kind":"UnknownTable","table":"orders"}}
{"ok":false,"error":{"kind":"UnknownColumn","column":"salary"}}
{"ok":false,"error":{"kind":"TypeMismatch","detail":"cannot compare number with string"}}
rows: [{"name":"Grace"}]
```

Every error is a plain object now — a `kind` and its data — not a stack trace. `UnknownTable` names the table it could not find; `UnknownColumn` names the column; `TypeMismatch` carries the same text the old `throw` did, but as a field. And the success at the end only prints its rows inside `if (good.ok)`: outside that branch the compiler will not let you touch `good.value`, because the union still might be the error arm. That is the guarantee the `Row[]` return type never gave — the failure is in the type, and the type makes you handle it. `[[unions-and-literals]]` is where discriminating on a `kind` tag first appeared; here it is doing real work at the engine's boundary.

```quiz
id: er-early-return
question: "In `evalExpr`'s `Binary` case, what does `if (!l.ok) return l` accomplish?"
options:
  - text: "It stops as soon as the left child fails and passes that same error up, since `l` is already a `Result` holding it"
    correct: true
  - "It throws the error so a `try`/`catch` higher up can handle it"
  - "It converts the error into a default `Value` so evaluation can continue"
  - "It retries evaluating the left child until it succeeds"
explain: "`l` is a `Result<Value>`. When `l.ok` is false, `l` is the failure arm, carrying a `QueryError`, so returning `l` propagates that exact error upward without re-wrapping it — the manual equivalent of letting a `throw` bubble, but typed and explicit. Only after both children are confirmed `ok` does the code reach `l.value` and `r.value`."
```

## Mistakes

```mistakes
- **Reaching for `.value` before checking `.ok`.** On a `Result<T>` the `value` field exists only on the success arm. The compiler blocks `r.value` until you have narrowed with `if (r.ok)` — do the check first, always, or you are reading a field the error arm does not have.
- **Re-wrapping an error you could pass through.** When a child returns a failure, `return l` forwards it unchanged. Writing `return err(l.error)` works but is noise; the existing `Result` already holds the error.
- **Giving `err` a concrete success type.** `err` returns `Result<never>` so one helper fits every `Result<T>`. Typing it `Result<Value>` or `Result<Row[]>` would force a different constructor per return type.
- **Mixing throws back in.** The point is one failure channel. If `order` throws but `evalExpr` returns a `Result`, callers have to handle both, and the type still lies. Once you choose `Result`, every fallible function returns one.
- **Testing `w.value` without the `=== true`.** A `WHERE` result is a `Value`; keep the `if (w.value !== true) continue` so only a literal `true` keeps a row, exactly as the throwing engine did.
```

## Practice

```task
id: er-report-results
title: Report each query as ok or error
goal: |
  Work in `~/lab/evaluating-the-ast/task-result`. Write `run.ts` containing
  the whole `Result`-based engine from the lesson (the `QueryError`,
  `Result<T>`, `ok`, `err`, `order`, `evalBinary`, `evalExpr`, `project` and
  `execute` definitions), the `users` table `[{ name: "Ada", age: 36 },
  { name: "Grace", age: 85 }]`, and a `report(r: Result<Row[]>)` helper that
  prints `ok: <json of the rows>` when `r.ok` and `error: <kind>` otherwise.

  Call `report` on two queries: first `SELECT * FROM orders` (no such table),
  then `SELECT name FROM users WHERE age > 40`. The output must be exactly:

      error: UnknownTable
      ok: [{"name":"Grace"}]
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-result
hints:
  - 'Copy the whole engine from the lesson, including `ok`, `err` and the `QueryError` union.'
  - '`report` narrows first: `if (r.ok) console.log("ok: " + JSON.stringify(r.value)) else console.log("error: " + r.error.kind)`.'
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
