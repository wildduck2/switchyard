---
id: extending-the-engine
title: "Extending the engine"
summary: "Adding one SQL feature — the `LIKE` operator — touches every layer: the lexer must recognise the keyword, the parser must build a node for it, and the engine must evaluate it. This lesson walks that change end to end, leaning on the `never` exhaustiveness check to point out exactly which code the new operator breaks, then writing `likeMatch` to translate SQL's `%` and `_` wildcards into a regular expression — a worked example of how a typed pipeline makes a feature addition a guided edit rather than a hunt."
minutes: 26
objectives:
  - "Name the three layers a new operator touches: lexer, parser, engine"
  - "Add `LIKE` to `BinaryOp` and let the `never` check find every unhandled switch"
  - "Translate SQL `%` and `_` wildcards into an anchored regular expression"
  - "Guard `LIKE` so it rejects non-text operands with a `TypeMismatch`"
  - "Run a `WHERE name LIKE 'A%'` query through the extended engine"
sources:
  - title: "SQLite: The LIKE operator"
    url: https://www.sqlite.org/lang_expr.html#like
  - title: "Crafting Interpreters: A Map of the Territory"
    url: https://craftinginterpreters.com/a-map-of-the-territory.html
  - title: "MDN: RegExp"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/RegExp
resources:
  - title: "TypeScript Handbook: Narrowing — exhaustiveness checking"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
    kind: docs
    note: "The `never` default that turns a new union member into a compile error in every switch that forgot it — the mechanism that makes this extension a guided edit."
  - title: "MDN: String.prototype.replace()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/replace
    kind: reference
    note: "How `likeMatch` rewrites the pattern: one `replace` escapes regex metacharacters, two more turn `%` and `_` into `.*` and `.`."
---

## A feature crosses every layer

An engine built in layers — text to tokens to a tree to a result — has the property that a new feature usually touches each one. Take SQL's `LIKE`, the pattern-match operator: `WHERE name LIKE 'A%'` keeps every row whose `name` starts with `A`. Adding it means three edits, one per layer:

```text
lexer    recognise LIKE as a keyword token, not an identifier
parser   build a Binary node with op "LIKE" at comparison level
engine   evaluate the operator: match the value against the pattern
```

The first two are small and belong to the modules that built those stages. In the **lexer**, `LIKE` joins the keyword set, so the scanner emits a keyword token instead of treating the letters as a column name. In the **parser**, `LIKE` is just another comparison operator: it sits at the same precedence as `=` and `>`, and it builds the very same `Binary` node this engine already evaluates — `{ kind: "Binary", op: "LIKE", left, right }`. Because the parser produces a node shape the engine already understands, the real work is the third edit, and that is where this lesson lives. `[[a-lexer]]` and `[[a-parser]]` are where the first two land.

## The compiler finds the work

Start the engine edit with the type, not the logic. Add `"LIKE"` to the operator union and nothing else:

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
```

```console
$ tsc --noEmit missing.ts
missing.ts(46,13): error TS2322: Type '"LIKE"' is not assignable to type 'never'.
```

That is the `never` default from the module's first lesson earning its keep. Every operator the `switch` handles is stripped from `op`'s type by the time control reaches `default`; handle all of them and `op` is `never` there, and the assignment is fine. Leave `"LIKE"` unhandled and `op` is still `"LIKE"` at the default, which is not assignable to `never` — so the compiler points at line 46 and says, in effect, *you added an operator and forgot this switch*. The error is the to-do list. There is only one switch over `BinaryOp` here, so there is one error; in a larger engine the compiler would flag every place that needs the new case.

## Evaluating LIKE

Now fill in the case. `LIKE` compares a text value against a pattern, so it needs both operands to be strings — if either is not, that is a `TypeMismatch`, the same error channel the other operators use. The match itself is `likeMatch`, which turns the SQL pattern into a regular expression:

```text
function likeMatch(value: string, pattern: string): boolean {
  const escaped = pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
  const re = new RegExp("^" + escaped.replace(/%/g, ".*").replace(/_/g, ".") + "$")
  return re.test(value)
}
```

It runs three replacements in order. The first escapes every regular-expression metacharacter in the pattern, so a literal `.` or `(` in the data stays literal and cannot act as a regex operator. The next two translate SQL's two wildcards — `%` becomes `.*` (any run of characters, including none) and `_` becomes `.` (exactly one character). `%` and `_` are not regex metacharacters, so they sail through the escape step untouched and are still there for the wildcard step to convert. Finally the pattern is wrapped in `^...$` so it must match the *whole* string, which is what SQL's `LIKE` means — `'A%'` is "starts with A," not "contains A." The `LIKE` case wires that in:

```text
case "LIKE": {
  if (typeof l !== "string" || typeof r !== "string")
    return err({ kind: "TypeMismatch", detail: "LIKE needs text on both sides" })
  return ok(likeMatch(l, r))
}
```

## Running it

Here is the whole engine with `LIKE` added — the operator in the union, the `likeMatch` helper, and the case in `evalBinary` — running a pattern query:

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
```

```console
$ tsx like.ts
{"ok":true,"value":[{"name":"Ada"},{"name":"Alan"}]}
```

`'A%'` becomes the regex `^A.*$`, which matches `Ada` and `Alan` but not `Grace`, so two rows survive the `WHERE`, each projected to its `name`. Everything else — the `Result` threading, the error arms, projection — is exactly as the last lesson left it. That is the payoff of a typed pipeline: the addition was a contained edit the compiler scoped for you, and a feature that crosses three layers still lands one node, one case, one helper at a time. That is the loop you repeat for `IN`, for `BETWEEN`, for every operator the engine does not yet have.

```quiz
id: ete-never-guides
question: "After adding `\"LIKE\"` to `BinaryOp`, why does the compiler report an error on the `default` branch's `const _exhaustive: never = op`?"
options:
  - text: "Until a `case \"LIKE\"` is added, `op` can still be `\"LIKE\"` at the default, and `\"LIKE\"` is not assignable to `never` — so the error points at exactly the switch that needs updating"
    correct: true
  - "Because `never` is not a real type and any assignment to it fails"
  - "Because adding a union member always breaks every `switch`, handled or not"
  - "Because `LIKE` must be listed before the `default` case alphabetically"
explain: "Each handled `case` narrows `op` by removing that literal. Reach `default` with every operator handled and `op` is `never`, so `const _exhaustive: never = op` is fine. Leave `\"LIKE\"` unhandled and `op` is still `\"LIKE\"` there, which is not assignable to `never`, producing TS2322. Add the `case \"LIKE\"` and the error disappears — the check turns a forgotten branch into a compile error at the precise spot."
```

## Mistakes

```mistakes
- **Translating the wildcards before escaping metacharacters.** If you turn `%` into `.*` first and then run the escape pass, the escape step escapes the `.` and `*` you just inserted, and the wildcard stops working. Escape the pattern first, then convert `%` and `_`.
- **Forgetting to anchor the regex.** Without `^` and `$`, `RegExp.test` matches a substring, so `'A%'` would wrongly accept `Grace` (it contains an `a`). SQL `LIKE` matches the whole value; the anchors enforce that.
- **Letting `LIKE` run on non-text operands.** `likeMatch` is typed for strings. Guard with `typeof l !== "string" || typeof r !== "string"` and return a `TypeMismatch`, or a numeric column silently coerces and the pattern match is meaningless.
- **Adding the operator only to the engine.** A new operator the lexer does not tokenise or the parser does not accept never reaches `evalBinary`. The feature is only done when all three layers — lexer, parser, engine — know about it.
- **Skipping the type edit and jumping to the logic.** Add `"LIKE"` to `BinaryOp` first and let the `never` check list the switches to update. Writing the case before the type means nothing guides you to the other places that need it.
```

## Practice

```task
id: ete-add-like
title: Add the LIKE operator to the engine
goal: |
  Work in `~/lab/evaluating-the-ast/task-extend`. Start from the
  `Result`-based engine of the previous lesson and extend it with `LIKE`:

  1. Add `"LIKE"` to the `BinaryOp` union.
  2. Add the `likeMatch(value: string, pattern: string): boolean` helper
     from the lesson.
  3. Add a `case "LIKE"` to `evalBinary` that returns a `TypeMismatch` when
     either operand is not a string, and otherwise `ok(likeMatch(l, r))`.

  Put it all in `run.ts`, with the `users` table
  `[{ name: "Ada", age: 36 }, { name: "Grace", age: 85 },
  { name: "Alan", age: 41 }, { name: "Brian", age: 29 }]`, and run

      SELECT name FROM users WHERE name LIKE '%n'

  logging `JSON.stringify(result)`. Two names end in `n` — Alan and Brian —
  so the output must be exactly:

      {"ok":true,"value":[{"name":"Alan"},{"name":"Brian"}]}
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-extend
hints:
  - 'The union line becomes `type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR" | "LIKE"`.'
  - 'If you add `"LIKE"` to the union but forget the `case`, `tsc` flags the `never` default — that is the reminder to add it.'
  - '`%n` becomes the regex `^.*n$`, which matches any string ending in `n`.'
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
