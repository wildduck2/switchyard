---
id: executing-a-select
title: "Executing a SELECT"
summary: "A `WHERE` clause is one expression, but a whole `SELECT` is a small pipeline: find the table, keep the rows the `WHERE` accepts, sort them by `ORDER BY`, and hand back only the columns asked for. This lesson grows the evaluator into an `execute` function that runs that pipeline over an in-memory `Database`, splits the engine into its own module so a second file can `import` it, and pins the behaviour down with two Vitest tests."
minutes: 30
objectives:
  - "Model a `SelectStatement` with its `columns`, `from`, optional `where` and optional `orderBy`"
  - "Write `execute` as a pipeline: resolve the table, filter, sort, project"
  - "Project `*` versus a named column list with a `project` helper"
  - "Sort rows by a column with the same `order` comparator the operators use"
  - "Split the engine into a module and `import` it from a query file and a test"
sources:
  - title: "Crafting Interpreters: Statements and State"
    url: https://craftinginterpreters.com/statements-and-state.html
  - title: "MDN: Array.prototype.sort()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/sort
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
resources:
  - title: "Vitest: Getting Started"
    url: https://vitest.dev/guide/
    kind: docs
    note: "The runner used to lock the engine's behaviour down; `vitest run` is the single-pass form whose exit code a script reads."
  - title: "MDN: Array.prototype.filter()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/filter
    kind: reference
    note: "The array method the `WHERE` step is built on — it keeps each element for which the callback returns a truthy value, which is why the callback is compared against `true`."
---

## A statement is a pipeline

The last two lessons evaluated a single expression — one `WHERE` condition down to a `true` or a `false`. A full `SELECT` wraps that in more structure: it names a table to read, an optional condition to filter by, an optional column to sort on, and the list of columns to return. Run in order, those are four steps over a list of rows:

```text
find the table  →  keep rows WHERE accepts  →  sort by ORDER BY  →  project the columns
```

Each step takes a list of rows and returns a list of rows, so the whole statement is a pipeline. First it needs types for the statement itself. A **column selection** is either every column (`SELECT *`) or a named one; an **order** is a column name plus a direction; and a `Database` is a bag of named tables, each a list of rows:

```text
type Column = { kind: "Star" } | { kind: "Named"; name: string }
type OrderBy = { column: string; direction: "ASC" | "DESC" }
interface SelectStatement {
  kind: "Select"
  columns: Column[]
  from: string
  where?: Expr
  orderBy?: OrderBy
}
type Table = Row[]
type Database = Record<string, Table>
```

`where` and `orderBy` are optional — a statement may have neither. `columns` is a list because a real `SELECT` names several; here each entry is a `Star` or a `Named` column. This is the shape a parser would hand you: `[[a-parser]]` is the module that builds exactly this tree from text, and this engine is its consumer.

## The engine, in one module

Here is the whole engine in a file of its own. It is the `evalExpr`/`evalBinary`/`order` core from the last lesson, now joined by `project` and `execute`, and every type and function the outside world needs is marked `export`:

```console runnable
$ mkdir -p ~/lab/evaluating-the-ast/engine

$ cd ~/lab/evaluating-the-ast/engine

$ cat > engine.ts <<'EOF'
export type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
export type Expr =
  | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
  | { kind: "Column"; name: string }
  | { kind: "Number"; value: number }
  | { kind: "String"; value: string }

export type Row = Record<string, string | number>
export type Value = string | number | boolean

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

export function evalExpr(e: Expr, row: Row): Value {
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

export type Column = { kind: "Star" } | { kind: "Named"; name: string }
export type OrderBy = { column: string; direction: "ASC" | "DESC" }
export interface SelectStatement {
  kind: "Select"
  columns: Column[]
  from: string
  where?: Expr
  orderBy?: OrderBy
}
export type Table = Row[]
export type Database = Record<string, Table>

function project(columns: Column[], row: Row): Row {
  if (columns.some((c) => c.kind === "Star")) return row
  const out: Row = {}
  for (const c of columns) {
    if (c.kind === "Named") out[c.name] = row[c.name]
  }
  return out
}

export function execute(stmt: SelectStatement, db: Database): Row[] {
  const table = db[stmt.from]
  if (table === undefined) throw new Error(`no such table: ${stmt.from}`)
  let rows = table.filter((row) => (stmt.where ? evalExpr(stmt.where, row) === true : true))
  if (stmt.orderBy) {
    const { column, direction } = stmt.orderBy
    rows = [...rows].sort((a, b) => {
      const d = order(a[column], b[column])
      return direction === "ASC" ? d : -d
    })
  }
  return rows.map((row) => project(stmt.columns, row))
}
EOF
```

## Reading `execute` one step at a time

`execute` is the pipeline, written out plainly. Take it a line at a time.

**Resolve the table.** `db[stmt.from]` looks the table up by name. A `Record<string, Table>` says *every* key maps to a `Table`, but that is a promise the type system cannot keep — nothing stops a statement naming a table that is not there. So the lookup is checked: if it comes back `undefined`, the engine throws. That throw is the first of several runtime failures a typed engine still has to handle itself; `[[errors-and-result-types]]` is the technique, and this module's errors lesson rewrites every one of them as a value instead of an exception.

**Filter by `WHERE`.** `table.filter(...)` keeps a row when the callback returns true. The callback is `stmt.where ? evalExpr(stmt.where, row) === true : true`: with no `WHERE` every row is kept, and with one the row survives only when the condition evaluates to exactly `true`. The `=== true` is deliberate. `evalExpr` returns a `Value` — `string | number | boolean` — and a `WHERE` that is only truthy, not literally `true`, should not pass a filter that promises booleans. Comparing against `true` turns any non-boolean result into a rejection rather than a surprise.

**Sort by `ORDER BY`.** When `orderBy` is present, the rows are sorted with the *same* `order` comparator the `<` and `>` operators use. `order(a[column], b[column])` returns a negative number, zero, or a positive number — exactly the contract `Array.prototype.sort` wants from its comparator. `direction === "ASC" ? d : -d` flips the sign for a descending sort: negating a comparator reverses the order. The sort runs on a copy, `[...rows]`, because `sort` mutates the array it is given and the filtered list should not be disturbed in place.

**Project the columns.** `rows.map((row) => project(stmt.columns, row))` reshapes each surviving row. `project` returns the row untouched when any selected column is `Star`; otherwise it builds a fresh object holding only the named columns. That is the difference between `SELECT *` and `SELECT name` — the first keeps every field, the second narrows each row down to the chosen keys.

## Running real queries

A second file imports the engine and runs two statements against a small database:

```console runnable
$ cat > query.ts <<'EOF'
import { execute, type Database, type SelectStatement } from "./engine"

const db: Database = {
  users: [
    { name: "Ada", age: 36 },
    { name: "Linus", age: 54 },
    { name: "Grace", age: 85 },
    { name: "Dennis", age: 41 },
  ],
}

// SELECT name FROM users WHERE age > 40 ORDER BY age DESC
const q1: SelectStatement = {
  kind: "Select",
  columns: [{ kind: "Named", name: "name" }],
  from: "users",
  where: { kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 40 } },
  orderBy: { column: "age", direction: "DESC" },
}
console.log("q1:")
for (const r of execute(q1, db)) console.log(JSON.stringify(r))

// SELECT * FROM users WHERE name = 'Ada'
const q2: SelectStatement = {
  kind: "Select",
  columns: [{ kind: "Star" }],
  from: "users",
  where: { kind: "Binary", op: "=", left: { kind: "Column", name: "name" }, right: { kind: "String", value: "Ada" } },
}
console.log("q2:")
for (const r of execute(q2, db)) console.log(JSON.stringify(r))
EOF
```

The import names a value, `execute`, and two types, `Database` and `SelectStatement`, in one line — `import { execute, type Database, ... }` tags the type-only names with `type` so a build knows they vanish at runtime. The path is `"./engine"` with no `.ts` on the end; the engine file sits next to this one, and both `tsx` and the type-checker resolve the bare name to `engine.ts`.

```console
$ tsx query.ts
q1:
{"name":"Grace"}
{"name":"Linus"}
{"name":"Dennis"}
q2:
{"name":"Ada","age":36}
```

`q1` is `SELECT name FROM users WHERE age > 40 ORDER BY age DESC`. Three of the four users are over 40 — Linus (54), Grace (85), Dennis (41) — Ada (36) is filtered out, the three are sorted by age descending, and projection drops `age`, leaving just the names: Grace, Linus, Dennis. `q2` is `SELECT * FROM users WHERE name = 'Ada'`. One row matches, there is no `ORDER BY`, and `*` keeps every field, so the whole `{ name: "Ada", age: 36 }` comes back.

## Locking it down with tests

Because the engine is a module, a test file can import `execute` the same way `query.ts` did and assert on what it returns. Two tests cover the two moving parts — filtering and projection:

```console runnable
$ cat > engine.test.ts <<'EOF'
import { test, expect } from "vitest"
import { execute, type Database, type SelectStatement } from "./engine"

const db: Database = {
  users: [
    { name: "Ada", age: 36 },
    { name: "Grace", age: 85 },
  ],
}

test("WHERE filters rows", () => {
  const stmt: SelectStatement = {
    kind: "Select",
    columns: [{ kind: "Star" }],
    from: "users",
    where: { kind: "Binary", op: ">", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 40 } },
  }
  expect(execute(stmt, db)).toEqual([{ name: "Grace", age: 85 }])
})

test("projection keeps only named columns", () => {
  const stmt: SelectStatement = {
    kind: "Select",
    columns: [{ kind: "Named", name: "name" }],
    from: "users",
  }
  expect(execute(stmt, db)).toEqual([{ name: "Ada" }, { name: "Grace" }])
})
EOF
```

```console
$ vitest run
 RUN  v4.1.12 ~/lab/evaluating-the-ast/engine

 ✓ engine.test.ts (2 tests) 5ms

 Test Files  1 passed (1)
      Tests  2 passed (2)
   Start at  14:02:11
   Duration  241ms
```

The matcher is `.toEqual`, not `.toBe`: `execute` returns a fresh array of fresh objects, so `.toBe` (identity) would always fail, while `.toEqual` compares structure — the arrays match when their rows hold the same keys and values. The first test proves `WHERE age > 40` keeps only Grace; the second proves `SELECT name` narrows each row to its `name`. `[[testing]]` is the module that covers Vitest in full — watch mode, the matcher family, and wiring `vitest run` into a pipeline.

```quiz
id: es-order-contract
question: "Why can the same `order` helper used by the `<` and `>` operators also sort the rows for `ORDER BY`?"
options:
  - text: "It returns a negative number, zero, or a positive number — exactly the comparator contract `Array.prototype.sort` expects"
    correct: true
  - "Because `sort` calls the comparison operators on each pair of rows directly"
  - "Because `order` returns a boolean, and `sort` sorts by truthiness"
  - "It does not — `ORDER BY` needs a separate comparator that returns `true` or `false`"
explain: "`order` returns a number whose sign says which argument comes first: negative, zero, or positive. That is precisely the contract `Array.prototype.sort` wants from its comparator callback, so the one helper serves both the relational operators and the sort. Negating its result, `direction === \"ASC\" ? d : -d`, flips ascending to descending."
```

## Mistakes

```mistakes
- **Sorting the array in place.** `Array.prototype.sort` mutates and returns the same array. Call it on a copy, `[...rows].sort(...)`, or the filtered list is reordered under you — a bug that surfaces only when the same rows are read again later.
- **Filtering on truthiness instead of `=== true`.** `evalExpr` returns a `Value`, which can be a number or a string. `filter((row) => evalExpr(where, row))` would keep a row whose `WHERE` evaluated to the string `"false"` or the number `1`. Comparing against `true` keeps the filter honest about wanting a boolean.
- **Trusting `db[stmt.from]` to be a table.** `Record<string, Table>` types every key as present, but the object does not actually hold every name. Check for `undefined` before using the result, or an unknown table name reads as `undefined` and the next line crashes with a worse message.
- **Returning the row object for a named projection.** `SELECT name` must build a new object with only `name`; returning the original row leaks every other column. Only `SELECT *` returns the row unchanged.
- **Adding `.ts` to the import path and then type-checking.** `import ... from "./engine.ts"` runs fine under `tsx`, but `tsc` rejects the explicit extension unless a compiler flag allows it. Import the bare `"./engine"` and both the runtime and the type-checker agree.
```

## Practice

```task
id: es-select-order
title: Run a SELECT with WHERE and ORDER BY
goal: |
  Work in `~/lab/evaluating-the-ast/task-select`. Write the engine module
  `engine.ts` (the full engine from the lesson, with its `export`s), then a
  `run.ts` beside it that imports `execute`, `Database` and `SelectStatement`
  from `"./engine"` and runs this one statement against the `people` table
  below:

      SELECT city FROM people WHERE age >= 18 ORDER BY age ASC

  Use this database:

      people:
        { city: "Oslo",    age: 30 }
        { city: "Bergen",  age: 17 }
        { city: "Troms",   age: 22 }
        { city: "Lofoten", age: 15 }

  Log each returned row with `console.log(JSON.stringify(r))`. Two rows pass
  the filter (Oslo and Troms); sorted by age ascending they come out Troms
  (22) then Oslo (30), each projected down to just its `city`.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-select
hints:
  - 'Copy the whole engine from the lesson into `engine.ts`, keeping every `export`.'
  - 'The import is `import { execute, type Database, type SelectStatement } from "./engine"` — no `.ts` on the path.'
  - '`age >= 18` is `{ kind: "Binary", op: ">=", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 18 } }`, and `orderBy` is `{ column: "age", direction: "ASC" }`.'
checks:
  - name: It runs the query in order
    run: 'cd /home/learner/lab/evaluating-the-ast/task-select && tsx run.ts'
    expect: |
      {"city":"Troms"}
      {"city":"Oslo"}
  - name: The project type-checks
    run: 'cd /home/learner/lab/evaluating-the-ast/task-select && tsc --noEmit engine.ts run.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
solution: |
  cd ~/lab/evaluating-the-ast/task-select
  cat > engine.ts <<'EOF'
  export type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
  export type Expr =
    | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
    | { kind: "Column"; name: string }
    | { kind: "Number"; value: number }
    | { kind: "String"; value: string }

  export type Row = Record<string, string | number>
  export type Value = string | number | boolean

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

  export function evalExpr(e: Expr, row: Row): Value {
    switch (e.kind) {
      case "Number": return e.value
      case "String": return e.value
      case "Column": return row[e.name]
      case "Binary": return evalBinary(e.op, evalExpr(e.left, row), evalExpr(e.right, row))
      default: { const _exhaustive: never = e; return _exhaustive }
    }
  }

  export type Column = { kind: "Star" } | { kind: "Named"; name: string }
  export type OrderBy = { column: string; direction: "ASC" | "DESC" }
  export interface SelectStatement {
    kind: "Select"
    columns: Column[]
    from: string
    where?: Expr
    orderBy?: OrderBy
  }
  export type Table = Row[]
  export type Database = Record<string, Table>

  function project(columns: Column[], row: Row): Row {
    if (columns.some((c) => c.kind === "Star")) return row
    const out: Row = {}
    for (const c of columns) {
      if (c.kind === "Named") out[c.name] = row[c.name]
    }
    return out
  }

  export function execute(stmt: SelectStatement, db: Database): Row[] {
    const table = db[stmt.from]
    if (table === undefined) throw new Error(`no such table: ${stmt.from}`)
    let rows = table.filter((row) => (stmt.where ? evalExpr(stmt.where, row) === true : true))
    if (stmt.orderBy) {
      const { column, direction } = stmt.orderBy
      rows = [...rows].sort((a, b) => {
        const d = order(a[column], b[column])
        return direction === "ASC" ? d : -d
      })
    }
    return rows.map((row) => project(stmt.columns, row))
  }
  EOF
  cat > run.ts <<'EOF'
  import { execute, type Database, type SelectStatement } from "./engine"

  const db: Database = {
    people: [
      { city: "Oslo", age: 30 },
      { city: "Bergen", age: 17 },
      { city: "Troms", age: 22 },
      { city: "Lofoten", age: 15 },
    ],
  }

  const stmt: SelectStatement = {
    kind: "Select",
    columns: [{ kind: "Named", name: "city" }],
    from: "people",
    where: { kind: "Binary", op: ">=", left: { kind: "Column", name: "age" }, right: { kind: "Number", value: 18 } },
    orderBy: { column: "age", direction: "ASC" },
  }
  for (const r of execute(stmt, db)) console.log(JSON.stringify(r))
  EOF
  tsx run.ts
```
