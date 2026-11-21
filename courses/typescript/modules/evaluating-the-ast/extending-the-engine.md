---
id: extending-the-engine
title: "Extending the engine"
summary: "Adding one feature to SQL, the `LIKE` operator, touches every layer. The lexer must recognize the keyword, the parser must build a node for it, and the engine must evaluate it. This lesson walks that change from end to end. It leans on the `never` check to point out exactly which code the new operator breaks, then writes `likeMatch`, which translates the `%` and `_` wildcards of SQL into a regular expression. It is a worked example of how a typed pipeline turns adding a feature into a guided edit instead of a hunt."
minutes: 26
objectives:
  - "Name the three layers that a new operator touches, the lexer, the parser and the engine"
  - "Add `LIKE` to `BinaryOp`, and let the `never` check find every `switch` that does not handle it"
  - "Translate the SQL wildcards `%` and `_` into an anchored regular expression"
  - "Guard `LIKE`, so that it rejects operands that are not text with a `TypeMismatch`"
  - "Run a `WHERE name LIKE 'A%'` query through the extended engine"
sources:
  - title: "SQLite: The LIKE operator"
    url: https://www.sqlite.org/lang_expr.html#like
  - title: "Crafting Interpreters: A Map of the Territory"
    url: https://craftinginterpreters.com/a-map-of-the-territory.html
  - title: "MDN: RegExp"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/RegExp
resources:
  - title: "TypeScript Handbook: Narrowing (exhaustiveness checking)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
    kind: docs
    note: "The `never` default that turns a new member of a union into a compile error in every `switch` that forgot it. It is the mechanism that makes this extension a guided edit."
  - title: "MDN: String.prototype.replace()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/replace
    kind: reference
    note: "How `likeMatch` rewrites the pattern. One `replace` escapes the metacharacters of regular expressions, and two more turn `%` and `_` into `.*` and `.`."
---

## A feature crosses every layer

An engine built in layers, from text to tokens to a tree to a result, has the property that a new feature usually touches each layer. Take `LIKE`, the operator of SQL that matches patterns. `WHERE name LIKE 'A%'` keeps every row whose `name` starts with `A`. Adding it means three edits, one in each layer.

- The lexer recognizes `LIKE` as a keyword token, not as an identifier.
- The parser builds a `Binary` node with the op `LIKE`, at the level of the comparisons.
- The engine evaluates the operator, matching the value against the pattern.

The first two edits are small, and they belong to the modules that built those stages. In the lexer, `LIKE` joins the set of keywords, so the scanner emits a keyword token instead of treating the letters as a column name. In the parser, `LIKE` is one more comparison operator. It sits at the same precedence as `=` and `>`, and it builds the same `Binary` node that this engine already evaluates, `{ kind: "Binary", op: "LIKE", left, right }`. The parser produces a shape of node that the engine already understands, so the real work is the third edit, and that is where this lesson lives. [[a-lexer]] and [[a-parser]] cover the stages where the first two edits land.

## The compiler finds the work

Start the edit of the engine with the type, not the logic. `missing.ts` adds `"LIKE"` to the operator union and nothing else.

```console runnable
$ mkdir -p ~/lab/evaluating-the-ast/extend

$ cd ~/lab/evaluating-the-ast/extend

$ cat > missing.ts <<'EOF'
type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR" | "LIKE"
type Value = string | number | boolean

type QueryError = { kind: "TypeMismatch"; detail: string }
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
EOF

$ tsc --noEmit missing.ts
missing.ts(29,22): error TS2322: Type '"LIKE"' is not assignable to type 'never'.
```

That is the `never` default from the first lesson of this module at work. Every operator that the `switch` handles is removed from the type of `op` by the time control reaches `default`. Handle all of them, and `op` is `never` there, so the assignment is fine. Leave `"LIKE"` unhandled, and `op` is still `"LIKE"` at the default, which is not assignable to `never`.

The compiler points at line 29, column 22, the name `_exhaustive` in the `default` branch of `evalBinary`, and says, in effect, that you added an operator and forgot this `switch`. The error is the to-do list. There is only one `switch` over `BinaryOp` here, so there is one error, and in a larger engine the compiler would flag every place that needs the new case.

## Evaluating LIKE

Now fill in the case. `LIKE` compares a text value against a pattern, so it needs both operands to be strings. When either one is not, that is a `TypeMismatch`, the same channel for errors that the other operators use. The match itself is `likeMatch`, which turns the SQL pattern into a regular expression.

```ts
function likeMatch(value: string, pattern: string): boolean {
  const escaped = pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
  const re = new RegExp("^" + escaped.replace(/%/g, ".*").replace(/_/g, ".") + "$")
  return re.test(value)
}
```

It runs three replacements in order.

1. The first escapes every metacharacter of regular expressions in the pattern, so a literal `.` or `(` in the pattern stays literal and cannot act as an operator of the regular expression.
2. The second turns `%` into `.*`, any run of characters, including none.
3. The third turns `_` into `.`, exactly one character.

`%` and `_` are not metacharacters, so they pass through the escape step untouched and are still there for the wildcard steps to convert. Finally the pattern is wrapped in `^` and `$`, so it must match the whole string, which is what `LIKE` means in SQL. `'A%'` means that the value starts with `A`, not that it contains an `A`. The `LIKE` case wires that in.

```ts
case "LIKE": {
  if (typeof l !== "string" || typeof r !== "string")
    return err({ kind: "TypeMismatch", detail: "LIKE needs text on both sides" })
  return ok(likeMatch(l, r))
}
```

The `typeof` test also narrows `l` and `r` from `Value` to `string` on the last line, which is what lets `likeMatch(l, r)` compile.

## Running it

`like.ts` is the whole engine with `LIKE` added, the operator in the union, the `likeMatch` helper and the case in `evalBinary`. It runs one query, `SELECT name FROM users WHERE name LIKE 'A%'`, over three users.

```console runnable
$ cat > like.ts <<'EOF'
type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR" | "LIKE"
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

function likeMatch(value: string, pattern: string): boolean {
  const escaped = pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
  const re = new RegExp("^" + escaped.replace(/%/g, ".*").replace(/_/g, ".") + "$")
  return re.test(value)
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
    case "LIKE": {
      if (typeof l !== "string" || typeof r !== "string")
        return err({ kind: "TypeMismatch", detail: "LIKE needs text on both sides" })
      return ok(likeMatch(l, r))
    }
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
    { name: "Alan", age: 41 },
  ],
}

// SELECT name FROM users WHERE name LIKE 'A%'
const result = execute(
  {
    kind: "Select",
    columns: [{ kind: "Named", name: "name" }],
    from: "users",
    where: { kind: "Binary", op: "LIKE", left: { kind: "Column", name: "name" }, right: { kind: "String", value: "A%" } },
  },
  db,
)
console.log(JSON.stringify(result))
EOF

$ tsx like.ts
{"ok":true,"value":[{"name":"Ada"},{"name":"Alan"}]}
```

`'A%'` becomes the regular expression `^A.*$`, which matches `Ada` and `Alan` but not `Grace`, so two rows survive the `WHERE`, each projected to its `name`. The line is the whole `Result` as JSON. `ok` is `true`, and `value` holds the rows. Everything else, the threading of `Result`, the kinds of error and the projection, is exactly as the last lesson left it.

That is the payoff of a typed pipeline. The addition was a contained edit that the compiler scoped for you, and a feature that crosses three layers still lands one node, one case and one helper at a time. That is the loop that you repeat for `IN`, for `BETWEEN` and for every other operator that the engine does not have yet.

```quiz
id: ete-never-guides
question: "After adding `\"LIKE\"` to `BinaryOp`, why does the compiler report an error on `const _exhaustive: never = op` in the `default` branch?"
options:
  - text: "Until a `case \"LIKE\"` exists, `op` can still be `\"LIKE\"` at the `default`, because each handled `case` removes only its own literal, and `\"LIKE\"` is not assignable to `never`"
    correct: true
  - "`never` is not a real type, because any assignment to it fails"
  - "Adding a member to a union breaks every `switch`, because the compiler cannot tell which ones handle it"
  - "`LIKE` must come before `default` in alphabetical order, because the cases are checked in order"
explain: "Each handled `case` narrows `op` by removing its literal. Reach `default` with every operator handled, and `op` is `never`, so `const _exhaustive: never = op` is fine. Leave `\"LIKE\"` unhandled, and `op` is still `\"LIKE\"` there, which is not assignable to `never`, so the compiler reports TS2322. Add the `case \"LIKE\"`, and the error disappears. The check turns a forgotten branch into a compile error at the exact spot."
```

## Mistakes

```mistakes
- **Translating the wildcards before escaping the metacharacters.** If you turn `%` into `.*` first and then run the escape step, it escapes the `.` and the `*` that you inserted, and the wildcard stops working. Escape the pattern first, then convert `%` and `_`.
- **Forgetting to anchor the regular expression.** Without `^` and `$`, `RegExp.test` matches anywhere in the string, so `'%n'` becomes `.*n` and accepts `Linus`, because `Linus` contains an `n`. `LIKE` in SQL matches the whole value, and the anchors enforce that.
- **Converting the operands instead of guarding them.** `likeMatch` takes strings, so `likeMatch(l, r)` on two `Value`s does not compile. `String(l)` would make it compile, but then `age LIKE '3%'` quietly matches numbers as text. Guard with `typeof l !== "string" || typeof r !== "string"` and return a `TypeMismatch`.
- **Adding the operator only to the engine.** A new operator that the lexer does not tokenize or the parser does not accept never reaches `evalBinary`. The feature is done only when all three layers know about it.
- **Skipping the type edit and jumping to the logic.** Add `"LIKE"` to `BinaryOp` first, and let the `never` check list the `switch` statements to update. Writing the case before the type means that nothing guides you to the other places that need it.
```

## Practice

```task
id: ete-add-like
title: Add the LIKE operator to the engine
goal: |
  Work in `~/lab/evaluating-the-ast/task-extend`. Start from the engine of the
  previous lesson, which returns a `Result`, and extend it with `LIKE`.

  1. Add `"LIKE"` to the `BinaryOp` union.
  2. Add the helper `likeMatch(value: string, pattern: string): boolean`
     from the lesson.
  3. Add a `case "LIKE"` to `evalBinary`, which returns a `TypeMismatch` when
     either operand is not a string, and `ok(likeMatch(l, r))` otherwise.

  Put it all in `run.ts`, with the `users` table
  `[{ name: "Ada", age: 36 }, { name: "Grace", age: 85 },
  { name: "Alan", age: 41 }, { name: "Brian", age: 29 }]`, run this query and
  log `JSON.stringify(result)`.

      SELECT name FROM users WHERE name LIKE '%n'

  Two names end in `n`, Alan and Brian. The first check runs `tsx run.ts` and
  expects `{"ok":true,"value":[{"name":"Alan"},{"name":"Brian"}]}`. The second
  runs `tsc --noEmit run.ts` and prints `clean` when the output has no
  `error TS` line.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-extend
hints:
  - 'The union line becomes `type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR" | "LIKE"`.'
  - 'If you add `"LIKE"` to the union but forget the `case`, `tsc` flags the `never` default, and that error is the reminder to add it.'
  - '`%n` becomes the regular expression `^.*n$`, which matches any string that ends in `n`.'
checks:
  - name: The LIKE query returns the matching names
    run: 'cd /home/learner/lab/evaluating-the-ast/task-extend && tsx run.ts'
    expect: |
      {"ok":true,"value":[{"name":"Alan"},{"name":"Brian"}]}
  - name: The extended engine type-checks
    run: 'cd /home/learner/lab/evaluating-the-ast/task-extend && tsc --noEmit run.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
solution: |
  cd ~/lab/evaluating-the-ast/task-extend
  cat > run.ts <<'EOF'
  type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR" | "LIKE"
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

  function likeMatch(value: string, pattern: string): boolean {
    const escaped = pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    const re = new RegExp("^" + escaped.replace(/%/g, ".*").replace(/_/g, ".") + "$")
    return re.test(value)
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
      case "LIKE": {
        if (typeof l !== "string" || typeof r !== "string")
          return err({ kind: "TypeMismatch", detail: "LIKE needs text on both sides" })
        return ok(likeMatch(l, r))
      }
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
      { name: "Alan", age: 41 },
      { name: "Brian", age: 29 },
    ],
  }

  const result = execute(
    {
      kind: "Select",
      columns: [{ kind: "Named", name: "name" }],
      from: "users",
      where: { kind: "Binary", op: "LIKE", left: { kind: "Column", name: "name" }, right: { kind: "String", value: "%n" } },
    },
    db,
  )
  console.log(JSON.stringify(result))
  EOF
  tsx run.ts
```
