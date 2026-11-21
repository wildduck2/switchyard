---
id: executing-a-select
title: "Executing a SELECT"
summary: "A `WHERE` clause is one expression, but a whole `SELECT` is a small pipeline. Find the table, keep the rows that the `WHERE` accepts, sort them by `ORDER BY` and hand back only the columns that the query asks for. This lesson grows the evaluator into an `execute` function that runs that pipeline over an in-memory `Database`. It moves the engine into a module of its own, so that a second file can import it, and pins the behavior down with two Vitest tests."
minutes: 30
objectives:
  - "Model a `SelectStatement` with its `columns`, its `from`, an optional `where` and an optional `orderBy`"
  - "Write `execute` as a pipeline that resolves the table, filters, sorts and projects"
  - "Project `*` and a list of named columns with a `project` helper"
  - "Sort rows by a column with the same `order` comparator that the operators use"
  - "Move the engine into a module and import it from a query file and a test"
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
    note: "The runner that pins down the behavior of the engine. `vitest run` runs the tests once and exits, with an exit code that a script can read."
  - title: "MDN: Array.prototype.filter()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/filter
    kind: reference
    note: "The array method that the `WHERE` step is built on. It keeps each element for which the callback returns a truthy value, which is why the callback compares the result with `true`."
---

## A statement is a pipeline

The last two lessons evaluated a single expression, one `WHERE` condition, down to `true` or `false`. A full `SELECT` wraps that in more structure. It names a table to read, an optional condition to filter by, an optional column to sort on and the list of columns to return. Run in order, those are four steps over a list of rows.

1. Find the table.
2. Keep the rows that the `WHERE` accepts.
3. Sort them by the `ORDER BY` column.
4. Project each row down to the selected columns.

Each step takes a list of rows and returns a list of rows, so the whole statement is a pipeline. First the statement needs types. A column selection is either every column, `SELECT *`, or a named one. An order is a column name and a direction. A `Database` is a set of named tables, and each table is a list of rows.

```ts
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

`where` and `orderBy` are optional, so a statement may have neither. `columns` is a list, because a real `SELECT` can name several, and each entry is a `Star` or a `Named` column. This is the shape that the parser in [[a-parser]] builds from text, with `orderBy` added, and this engine consumes it.

## The engine in one module

`engine.ts` holds the whole engine. It is the core from the last lesson, `order`, `evalBinary` and `evalExpr`, joined by `project` and `execute`. Every type and function that other files need is marked `export`.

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

These commands print nothing.

## Reading execute one step at a time

`execute` is the pipeline, written out plainly. Take it one step at a time.

### Resolve the table

`db[stmt.from]` looks the table up by name. A `Record<string, Table>` says that every key maps to a `Table`, but the type system cannot keep that promise, because nothing stops a statement from naming a table that is not there. So the lookup is checked, and when it comes back `undefined`, the engine throws `no such table`. That throw is the first of several failures at runtime that a typed engine still has to handle itself. [[errors-and-result-types]] covers the technique, and the lesson on errors at runtime rewrites every one of these throws as a value.

### Filter by WHERE

`table.filter(...)` keeps a row when the callback returns a truthy value. The callback is `stmt.where ? evalExpr(stmt.where, row) === true : true`. With no `WHERE`, every row is kept, and with one, the row survives only when the condition evaluates to exactly `true`. The `=== true` is deliberate. `evalExpr` returns a `Value`, which can be a string or a number, and a `WHERE` whose result is only truthy should not pass a filter that promises booleans. Comparing with `true` turns any result that is not a boolean into a rejection instead of a surprise.

### Sort by ORDER BY

When `orderBy` is present, the rows are sorted with the same `order` comparator that the `<` and `>` operators use. `order(a[column], b[column])` returns a negative number, zero or a positive number, which is exactly the contract that `Array.prototype.sort` wants from its comparator. `direction === "ASC" ? d : -d` flips the sign for a descending sort, because negating a comparator reverses the order.

The sort runs on a copy, `[...rows]`, because `sort` changes the array that it is given. Here `filter` has already made a new array, so the copy is a safety habit. It keeps the step correct even if a later change hands it the stored table itself, which must never be reordered.

### Project the columns

`rows.map((row) => project(stmt.columns, row))` reshapes each surviving row. `project` returns the row untouched when any selected column is `Star`. Otherwise it builds a new object that holds only the named columns. That is the difference between `SELECT *` and `SELECT name`. The first keeps every field, and the second narrows each row down to the chosen keys.

## Running real queries

`query.ts` imports the engine and runs two statements against a small database.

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

$ tsx query.ts
q1:
{"name":"Grace"}
{"name":"Linus"}
{"name":"Dennis"}
q2:
{"name":"Ada","age":36}
```

The import names a value, `execute`, and two types, `Database` and `SelectStatement`, in one line. The `type` before each type name marks it as a name that disappears at runtime, so a build can drop it. The path is `"./engine"`, with no `.ts` at the end. The engine file sits next to this one, and both `tsx` and `tsc` resolve the bare name to `engine.ts`.

`q1` is `SELECT name FROM users WHERE age > 40 ORDER BY age DESC`. Three of the four users are over 40, Linus at 54, Grace at 85 and Dennis at 41, and Ada at 36 is filtered out. The three are sorted by age, oldest first, and projection drops `age`, which leaves the names Grace, Linus and Dennis, one JSON object on each line. `q2` is `SELECT * FROM users WHERE name = 'Ada'`. One row matches, there is no `ORDER BY`, and `*` keeps every field, so the whole row comes back, `{"name":"Ada","age":36}`.

## Pinning it down with tests

The engine is a module, so a test file can import `execute` the same way that `query.ts` does and assert on what it returns. Two tests cover the two moving parts, filtering and projection.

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

These commands print nothing. Run the suite.

```console
$ vitest run

 RUN  v4.1.12 /home/learner/lab/evaluating-the-ast/engine

 ✓ engine.test.ts (2 tests) 1ms
   ✓ WHERE filters rows 1ms
   ✓ projection keeps only named columns 0ms

 Test Files  1 passed (1)
      Tests  2 passed (2)
   Start at  19:47:29
   Duration  91ms (transform 22ms, setup 0ms, import 28ms, tests 1ms, environment 0ms)
```

Read it from the top.

- `RUN  v4.1.12` names the version of Vitest, and the path after it is the folder where it looks for test files.
- `✓ engine.test.ts (2 tests) 1ms` is the result for the file. The two indented lines below it name each test by the first argument of its `test` call.
- `Test Files  1 passed (1)` counts files, and `Tests  2 passed (2)` counts tests. Both tests ran, and both passed.
- `Start at` and `Duration` change on every run, so never assert on them.

The matcher is `toEqual`, not `toBe`. `execute` returns a new array, so `toBe`, which checks that two values are the same object, would fail even when every row matches. `toEqual` compares structure instead. The first test proves that `WHERE age > 40` keeps only Grace, and the second proves that `SELECT name` narrows each row to its `name`. [[testing]] covers Vitest in full.

```quiz
id: es-order-contract
question: "Why can the same `order` helper that the `<` and `>` operators use also sort the rows for `ORDER BY`?"
options:
  - text: "It returns a negative number, zero or a positive number, because that sign is exactly the contract that `Array.prototype.sort` expects from a comparator"
    correct: true
  - "`sort` calls the comparison operators on each pair of rows directly, because it ignores the comparator"
  - "`order` returns a boolean, because `sort` orders rows by truthiness"
  - "It cannot, because `ORDER BY` needs a separate comparator that returns `true` or `false`"
explain: "`order` returns a number whose sign says which argument comes first, negative, zero or positive. That is the contract that `Array.prototype.sort` wants from its comparator callback, so the one helper serves both the relational operators and the sort. Negating its result, `direction === \"ASC\" ? d : -d`, turns ascending into descending."
```

## Mistakes

```mistakes
- **Sorting the table in place.** `Array.prototype.sort` changes and returns the same array. Sorting `db[stmt.from]` directly would reorder the stored table for every later query. Sort a copy, such as `[...rows]`.
- **Filtering on truthiness instead of `=== true`.** `evalExpr` returns a `Value`, which can be a number or a string. `filter((row) => evalExpr(where, row))` would keep a row whose `WHERE` evaluated to the string `"false"` or the number `1`. Comparing with `true` keeps the filter honest about wanting a boolean.
- **Trusting `db[stmt.from]` to be a table.** `Record<string, Table>` types every key as present, but the object does not hold every name. Check for `undefined` before using the result, or an unknown table name reads as `undefined`, and the next line crashes with a worse message.
- **Returning the row object for a named projection.** `SELECT name` must build a new object with only `name`. Returning the original row leaks every other column. Only `SELECT *` returns the row unchanged.
- **Adding `.ts` to the import path and then type-checking.** `import ... from "./engine.ts"` runs fine under `tsx`, but `tsc` rejects it with TS5097 unless `allowImportingTsExtensions` is on. Import the bare `"./engine"`, and the runtime and the type-checker agree.
```

## Practice

```task
id: es-select-order
title: Run a SELECT with WHERE and ORDER BY
goal: |
  Work in `~/lab/evaluating-the-ast/task-select`. Write the engine module
  `engine.ts`, the full engine from the lesson with its `export`s. Then write
  `run.ts` beside it, which imports `execute`, `Database` and
  `SelectStatement` from `"./engine"` and runs this statement against the
  `people` table below.

      SELECT city FROM people WHERE age >= 18 ORDER BY age ASC

  Use this database.

      people:
        { city: "Oslo",    age: 30 }
        { city: "Bergen",  age: 17 }
        { city: "Troms",   age: 22 }
        { city: "Lofoten", age: 15 }

  Log each returned row with `console.log(JSON.stringify(r))`. Two rows pass
  the filter, Oslo and Troms. Sorted by age, youngest first, they come out as
  Troms at 22 and then Oslo at 30, each projected down to its `city`.

  The first check runs `tsx run.ts` and expects `{"city":"Troms"}` and then
  `{"city":"Oslo"}`. The second runs `tsc --noEmit engine.ts run.ts` and
  prints `clean` when the output has no `error TS` line.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-select
hints:
  - 'Copy the whole engine from the lesson into `engine.ts`, keeping every `export`.'
  - 'The import is `import { execute, type Database, type SelectStatement } from "./engine"`, with no `.ts` on the path.'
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
