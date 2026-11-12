---
id: types-through-the-engine
title: "Types through the engine"
summary: "The engine is typed end to end — `execute` takes a `SelectStatement` and returns `Row[]`, and every node in between is an `Expr` — yet a `Value` union leaves one gap the compiler cannot close: comparing two `Value`s type-checks even when one is a number and the other a string. This lesson finds that gap, shows the compiler closing it only for concrete narrowed types, and explains why the runtime `order` guard is what keeps the result type honest from the AST all the way out."
minutes: 27
objectives:
  - "Trace the engine's types from `Expr` to `Row[]` and name where each arrow is checked"
  - "See that comparing two `Value`s type-checks even across `number` and `string`"
  - "Contrast that with concrete narrowed values, where the compiler does reject the comparison"
  - "Explain why the runtime `order` guard is what keeps the engine sound"
  - "Recognise that a well-typed query tree can still be wrong against the data"
sources:
  - title: "TypeScript Design Goals (soundness is an explicit non-goal)"
    url: https://github.com/microsoft/TypeScript/wiki/TypeScript-Design-Goals
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "MDN: Less than (<) operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Less_than
resources:
  - title: "TypeScript Handbook: Everyday Types — union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
    kind: reference
    note: "Why a `Value` union is treated conservatively: an operation is allowed on the union only when it is valid for every member, which is exactly what lets a cross-type comparison slip through."
  - title: "MDN: Equality comparisons and sameness"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Equality_comparisons_and_sameness
    kind: reference
    note: "What JavaScript's relational and equality operators do when the operands are different types — the silent coercion the engine's guard exists to refuse."
---

## Typed from tree to result

Nothing in this engine is `any`. Follow a query through it and every arrow has a type. A parser hands `execute` a `SelectStatement`. `execute` reads rows from a `Database` — a `Record<string, Row[]>` — and for each one calls `evalExpr(e: Expr, row: Row): Value`. `evalExpr` walks the `Expr` tree and returns a `Value`. `execute` filters, sorts and projects, and returns a `Row[]`. The signature says the whole story:

```text
execute(stmt: SelectStatement, db: Database): Row[]
```

The discriminated unions do real work here. `Expr` and `Column` each carry a `kind`, and the `never` default in every `switch` means a node kind the engine forgot to handle, or a malformed node, is a **compile** error — caught before `execute` ever runs, the way `[[narrowing]]` showed a bad branch surfacing at the type level. So most of the engine is sound in the strict sense: if it type-checks, those parts cannot go wrong at runtime. Most of it. There is one seam.

## The one comparison the compiler lets through

Write the smallest possible comparison over the engine's value type and type-check it:

```console runnable
$ mkdir -p ~/lab/evaluating-the-ast/types

$ cd ~/lab/evaluating-the-ast/types

$ cat > compare.ts <<'EOF'
type Value = string | number | boolean

function less(l: Value, r: Value): boolean {
  return l < r
}
EOF
```

```console
$ tsc --noEmit compare.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean
clean
```

`l < r` compiles, even though `l` could be a string and `r` a number. That is not a bug in the checker — it is how a union is treated. An operator is allowed on a union when it is defined for the members, and `<` is defined between numbers and between strings, so the compiler accepts it rather than reasoning about which pairing you will actually hit at runtime. TypeScript does not promise a *sound* type system — it says so in its own design goals — and this is one of the places it trades a guarantee for everyday ergonomics.

The compiler *does* catch the mistake when it can see concrete types. Give it two values it has narrowed to a `number` and a `string` and the same comparison is rejected:

```console runnable
$ cat > naive.ts <<'EOF'
const a: string | number = 42
const b: string | number = "old"
console.log(a < b)
console.log(b < a)
console.log(a === b)
EOF
```

```console
$ tsc --noEmit naive.ts
naive.ts(4,13): error TS2365: Operator '<' cannot be applied to types 'number' and 'string'.
naive.ts(5,13): error TS2365: Operator '<' cannot be applied to types 'string' and 'number'.
naive.ts(6,13): error TS2367: This comparison appears to be unintentional because the types 'number' and 'string' have no overlap.
```

Both `a` and `b` are declared `string | number`, but they are `const` bindings assigned a literal, so the compiler narrows each to exactly what it holds — `a` to `number`, `b` to `string` — and now it can prove the comparison compares across types. `TS2365` rejects `<`; `TS2367` rejects `===` because the two types do not overlap. The engine never gets this help: inside `evalExpr`, every value is a `Value`, never a narrowed literal, so it always lives in the first world, where the comparison compiles.

## A lie, or an error

Why does the gap matter? Because JavaScript's answer to a cross-type comparison is not an error — it is a quietly coerced, meaningless value:

```console runnable
$ cat > sound.ts <<'EOF'
type Value = string | number | boolean

const a = 42 as Value
const b = "old" as Value

// JavaScript's `<` coerces and never complains — both sides are `Value`,
// so the compiler allows it, and at runtime it returns a meaningless answer.
console.log("plain <:", a < b)

function order(l: Value, r: Value): number {
  if (typeof l === "number" && typeof r === "number") return l - r
  if (typeof l === "string" && typeof r === "string") return l < r ? -1 : l > r ? 1 : 0
  throw new Error(`cannot compare ${typeof l} with ${typeof r}`)
}

// The guard, given the same two values, refuses instead of lying.
try {
  order(a, b)
} catch (e) {
  console.log("guarded:", (e as Error).message)
}
EOF
```

```console
$ tsx sound.ts
plain <: false
guarded: cannot compare number with string
```

`42 < "old"` is `false` — JavaScript coerces the string to a number, gets `NaN`, and every comparison with `NaN` is `false`. No error, no warning, just a wrong answer that looks like a real one. The `order` guard, given the same two values, throws. That is the whole reason the four relational operators route through `order` instead of writing `l < r` directly: the guard turns an impossible comparison into a loud failure rather than a silent lie. `order` uses `typeof` to handle the two comparisons that mean something and rejects the rest — the runtime check the compiler declined to write.

## Soundness from AST to result

The gap is not just about hand-written `Value`s. A whole query can be well-typed and still wrong against the data, because the AST types describe the *shape* of a tree, not what the columns hold:

```console runnable
$ cat > bad-query.ts <<'EOF'
import { execute, type Database, type Expr, type SelectStatement } from "./engine"

const db: Database = {
  users: [{ name: "Ada", age: 36 }],
}

// SELECT * FROM users WHERE age > 'old'
// A perfectly well-typed Expr: a Binary of a Column and a String.
const where: Expr = {
  kind: "Binary",
  op: ">",
  left: { kind: "Column", name: "age" },
  right: { kind: "String", value: "old" },
}
const stmt: SelectStatement = { kind: "Select", columns: [{ kind: "Star" }], from: "users", where }

try {
  console.log(execute(stmt, db))
} catch (e) {
  console.log("execute threw:", (e as Error).message)
}
EOF
```

This imports the `engine.ts` from the last lesson. `WHERE age > 'old'` builds a flawless `Expr` — a `Binary` whose left is a `Column` and whose right is a `String` — so it type-checks, and nothing in the `Expr` type could have stopped it, because the type knows only that `age` is a column name, not that the column holds numbers. Run it and the guard fires deep inside `evalExpr`, and the error travels up through `execute`:

```console
$ tsc --noEmit engine.ts bad-query.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean
clean

$ tsx bad-query.ts
execute threw: cannot compare number with string
```

This is what "keep types sound from AST to result" means in practice. The static types carry every guarantee they can — a malformed tree, an unhandled node kind, a `Row[]` that is secretly something else are all impossible. The one guarantee the `Value` union cannot give, the runtime `order` guard supplies: a bad comparison becomes a thrown error, not a bogus row in the result set. The return type `Row[]` stays honest because the single gap in the static picture is backed by a check. The guard still throws, which is abrupt; the next lesson turns that throw into a value the caller can inspect, so a bad query returns an error instead of crashing the program.

```quiz
id: tte-union-comparison
question: "Why does `l < r` type-check when `l` and `r` are both typed `string | number | boolean`, but not when they are a concrete `number` and a concrete `string`?"
options:
  - text: "An operator is allowed on a union when it is valid for the members, so the compiler accepts `<` on two `Value`s; with concrete, non-overlapping types it can prove the comparison is cross-type and rejects it"
    correct: true
  - "The compiler never checks comparisons on union types at all"
  - "`<` is only defined for numbers, so the union version is a special case the compiler ignores"
  - "Both type-check identically; the difference is only visible at runtime"
explain: "On a union, the compiler asks whether the operation is valid for the member types rather than which pairing runs, and since `<` works between numbers and between strings it allows it. Once the operands narrow to a concrete `number` and `string`, it can see the comparison crosses types with no overlap and reports TS2365 / TS2367. The engine always holds `Value`, so it lives in the permissive first case and needs the runtime guard."
```

## Mistakes

```mistakes
- **Reading "it type-checks" as "it cannot go wrong."** TypeScript is deliberately not a sound type system. A `Value`-to-`Value` comparison and a well-typed `WHERE age > 'old'` both compile and both misbehave at runtime. Soundness at the edges is something the engine adds with runtime checks, not something the compiler hands you for free.
- **Dropping the `order` guard and writing `l < r`.** It compiles, so nothing warns you, and then JavaScript coerces across types and returns a `false` that is not an answer. The guard is the only thing standing between a cross-type comparison and a silent wrong result.
- **Expecting the `Expr` type to validate columns against the data.** The AST types describe tree shape. They cannot know that `age` holds numbers, so `age > 'old'` is as well-typed as `age > 30`. Column-versus-value soundness is a runtime concern.
- **Assuming narrowing will save you inside the engine.** Narrowing works on concrete control flow, but every value `evalExpr` produces is a `Value`, never a narrowed literal, so the compiler's cross-type comparison check never fires there.
```

## Practice

```task
id: tte-well-typed-but-wrong
title: A query that type-checks and still throws
goal: |
  Work in `~/lab/evaluating-the-ast/task-sound`. Write the engine module
  `engine.ts` (the full engine from the previous lesson, with its `export`s),
  then a `run.ts` beside it that imports `execute`, `Database`, `Expr` and
  `SelectStatement` from `"./engine"` and builds this statement against the
  `users` table `[{ name: "Ada", age: 36 }]`:

      SELECT * FROM users WHERE name > 10

  Comparing the text column `name` against the number `10` is a well-typed
  `Expr`, so the file must type-check cleanly — but running it reaches the
  `order` guard, which throws. Wrap the `execute` call in `try`/`catch` and
  `console.log` the caught error's `.message`, which must be exactly
  `cannot compare string with number`.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-sound
hints:
  - 'Copy the whole engine from the previous lesson into `engine.ts`, keeping every `export`.'
  - '`name > 10` is `{ kind: "Binary", op: ">", left: { kind: "Column", name: "name" }, right: { kind: "Number", value: 10 } }`.'
  - 'In the `catch`, print `(e as Error).message` — `order` builds the message as `cannot compare ${typeof l} with ${typeof r}`, and here `l` is the string `"Ada"` and `r` is the number `10`.'
checks:
  - name: It throws the cross-type message
    run: 'cd /home/learner/lab/evaluating-the-ast/task-sound && tsx run.ts'
    expect: |
      cannot compare string with number
  - name: The query still type-checks
    run: 'cd /home/learner/lab/evaluating-the-ast/task-sound && tsc --noEmit engine.ts run.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
solution: |
  cd ~/lab/evaluating-the-ast/task-sound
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
  import { execute, type Database, type Expr, type SelectStatement } from "./engine"

  const db: Database = {
    users: [{ name: "Ada", age: 36 }],
  }

  const where: Expr = {
    kind: "Binary",
    op: ">",
    left: { kind: "Column", name: "name" },
    right: { kind: "Number", value: 10 },
  }
  const stmt: SelectStatement = { kind: "Select", columns: [{ kind: "Star" }], from: "users", where }

  try {
    execute(stmt, db)
  } catch (e) {
    console.log((e as Error).message)
  }
  EOF
  tsx run.ts
```
