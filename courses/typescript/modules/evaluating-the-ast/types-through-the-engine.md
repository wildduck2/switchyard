---
id: types-through-the-engine
title: "Types through the engine"
summary: "The engine is typed from end to end. `execute` takes a `SelectStatement` and returns a `Row[]`, and every node in between is an `Expr`. Yet the `Value` union leaves one gap that the compiler cannot close, because comparing two `Value`s type-checks even when one is a number and the other is a string. This lesson finds that gap, shows the compiler closing it only for concrete narrowed types and explains why the `order` guard at runtime keeps the result type honest from the AST all the way out."
minutes: 27
objectives:
  - "Trace the types of the engine from `Expr` to `Row[]`, and name where each step is checked"
  - "Show that comparing two `Value`s type-checks even across `number` and `string`"
  - "Contrast that with concrete narrowed values, where the compiler does reject the comparison"
  - "Explain why the `order` guard at runtime keeps the engine sound"
  - "Recognize that a well-typed query tree can still be wrong for the data"
sources:
  - title: "TypeScript Design Goals (soundness is an explicit non-goal)"
    url: https://github.com/microsoft/TypeScript/wiki/TypeScript-Design-Goals
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "MDN: Less than (<) operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Less_than
resources:
  - title: "TypeScript Handbook: Everyday Types (union types)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
    kind: reference
    note: "What a union type is and which operations the compiler allows on one. Background for why two `Value`s can be compared without an error."
  - title: "MDN: Equality comparisons and sameness"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Equality_comparisons_and_sameness
    kind: reference
    note: "What the relational and equality operators in JavaScript do when the operands have different types. The guard in the engine exists to refuse that silent coercion."
---

## Typed from tree to result

Nothing in this engine is `any`. Follow a query through it, and every step has a type. A parser hands `execute` a `SelectStatement`. `execute` reads rows from a `Database`, which is a `Record<string, Row[]>`, and for each row calls `evalExpr(e: Expr, row: Row): Value`. `evalExpr` walks the `Expr` tree and returns a `Value`. `execute` filters, sorts and projects, and returns a `Row[]`. The signature tells the whole story.

```text
execute(stmt: SelectStatement, db: Database): Row[]
```

The discriminated unions do real work here. `Expr` and `Column` each carry a `kind`, and the `never` default in every `switch` turns a kind of node that the engine forgot to handle into a compile error, caught before `execute` ever runs. The type of each node also rejects a malformed node, such as a `Binary` without a `right`, at the place where it is built. So most of the engine is sound in the strict sense. If it type-checks, those parts cannot go wrong at runtime. Most of it, but not all of it, because there is one seam.

## The one comparison the compiler lets through

`compare.ts` is the smallest possible comparison over the value type of the engine.

```console runnable
$ mkdir -p ~/lab/evaluating-the-ast/types

$ cd ~/lab/evaluating-the-ast/types

$ cat > compare.ts <<'EOF'
type Value = string | number | boolean

function less(l: Value, r: Value): boolean {
  return l < r
}
EOF

$ tsc --noEmit compare.ts && echo "type-checks"
type-checks
```

`tsc` prints nothing, so `type-checks` appears. `l < r` compiles, even though `l` could be a string and `r` a number. That is not a bug in the checker. For `<`, the checker accepts two operands that are both numbers, or two operands that are not numbers and whose types overlap. Two `Value`s are the same type, so they overlap, and the checker does not ask which members meet at runtime. TypeScript does not promise a *sound* type system, one where every program that type-checks is free of type errors at runtime, and its own design goals say so. This is one of the places where it trades a guarantee for everyday convenience.

The compiler does catch the mistake when it can see concrete types. `naive.ts` declares two variables of the type `string | number`, but assigns a number to one and a string to the other.

```console runnable
$ cat > naive.ts <<'EOF'
const a: string | number = 42
const b: string | number = "old"
console.log(a < b)
console.log(b < a)
console.log(a === b)
EOF

$ tsc --noEmit naive.ts
naive.ts(3,13): error TS2365: Operator '<' cannot be applied to types 'number' and 'string'.
naive.ts(4,13): error TS2365: Operator '<' cannot be applied to types 'string' and 'number'.
naive.ts(5,13): error TS2367: This comparison appears to be unintentional because the types 'number' and 'string' have no overlap.
```

Both `a` and `b` are declared `string | number`, but the compiler narrows each one to the type of the value that was assigned to it, `a` to `number` and `b` to `string`. Now it can prove that each line compares across types.

- Lines 3 and 4 fail with TS2365, once with the number on the left and once with the string on the left. Column 13 is the first operand, right after `console.log(`.
- Line 5 fails with TS2367, because `===` between a `number` and a `string` can never be true, so the compiler calls the comparison unintentional.

The engine never gets this help. Inside `evalExpr`, every value is a `Value` and is never narrowed to one member, so the engine always lives in the first case, where the comparison compiles.

## A wrong answer or an error

Why does the gap matter? Because the answer of JavaScript to a comparison across types is not an error. It is a coerced value that means nothing. `sound.ts` compares the same two values with a plain `<` and then with the `order` guard. `as Value` gives each constant the type `Value` with nothing narrower, which is the position that the engine is in.

```console runnable
$ cat > sound.ts <<'EOF'
type Value = string | number | boolean

const a = 42 as Value
const b = "old" as Value

// Both sides are a Value, so the compiler allows the comparison.
// At runtime JavaScript turns "old" into NaN and answers false.
console.log("plain <:", a < b)

function order(l: Value, r: Value): number {
  if (typeof l === "number" && typeof r === "number") return l - r
  if (typeof l === "string" && typeof r === "string") return l < r ? -1 : l > r ? 1 : 0
  throw new Error(`cannot compare ${typeof l} with ${typeof r}`)
}

// The guard refuses the same two values instead of answering.
try {
  order(a, b)
} catch (e) {
  console.log("guarded:", (e as Error).message)
}
EOF

$ tsx sound.ts
plain <: false
guarded: cannot compare number with string
```

`plain <: false` is the answer of the plain `<`. JavaScript turns the string `"old"` into a number, gets `NaN`, and every comparison with `NaN` is `false`. There is no error and no warning, only a wrong answer that looks like a real one. `guarded:` is the line from the `catch`, because `order`, given the same two values, throws `cannot compare number with string`.

That is the reason why the four relational operators go through `order` instead of writing `l < r`. The guard turns an impossible comparison into a loud failure instead of a silent wrong answer. `order` uses `typeof` to handle the two comparisons that mean something and rejects the rest, which is the check at runtime that the compiler did not write.

## Soundness from AST to result

The gap is not only about values written by hand. A whole query can be well-typed and still wrong for the data, because the AST types describe the shape of a tree, not what the columns hold. `bad-query.ts` imports the engine from the last lesson, in the folder `../engine`, and runs `SELECT * FROM users WHERE age > 'old'`.

```console runnable
$ cat > bad-query.ts <<'EOF'
import { execute, type Database, type Expr, type SelectStatement } from "../engine/engine"

const db: Database = {
  users: [{ name: "Ada", age: 36 }],
}

// SELECT * FROM users WHERE age > 'old'
// A well-typed Expr, a Binary of a Column and a String.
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

$ tsc --noEmit bad-query.ts && echo "type-checks"
type-checks

$ tsx bad-query.ts
execute threw: cannot compare number with string
```

`WHERE age > 'old'` builds a flawless `Expr`, a `Binary` whose left side is a `Column` and whose right side is a `String`. `tsc` follows the import into `../engine/engine.ts`, checks both files and prints nothing, so `type-checks` appears. Nothing in the `Expr` type could have stopped the query, because the type knows only that `age` is a column name, not that the column holds numbers. Then `tsx` runs it. The guard fires deep inside `evalExpr`, and the error travels up through `execute` to the `catch`, which prints `execute threw:` and the message.

This is what keeping the types sound from the AST to the result means in practice. The static types carry every guarantee that they can. A malformed tree, a kind of node that the engine does not handle and a `Row[]` that is secretly something else are all impossible. The one guarantee that the `Value` union cannot give, the `order` guard supplies at runtime, so a bad comparison becomes a thrown error, not a bogus row in the result. The return type `Row[]` stays honest, because the single gap in the static picture is backed by a check.

The guard still throws, which is abrupt. The next lesson turns that throw into a value that the caller can inspect, so a bad query returns an error instead of crashing the program.

```quiz
id: tte-union-comparison
question: "Why does `l < r` type-check when `l` and `r` are both typed `string | number | boolean`, but not when they are a concrete `number` and a concrete `string`?"
options:
  - text: "Two `Value`s are the same type, so they overlap, and the checker accepts `<` between overlapping types that are not numbers, because it does not ask which members meet at runtime"
    correct: true
  - "The compiler never checks comparisons on union types, because a union turns the checks off"
  - "`<` is only defined for numbers, because the version for unions is a special case that the compiler ignores"
  - "Both type-check the same way, because the difference only shows at runtime"
explain: "For `<`, the checker accepts two operands that are both numbers, or two operands that are not numbers and whose types overlap. Two `Value`s overlap, because they are the same type, so `l < r` passes. Once the operands narrow to a concrete `number` and a concrete `string`, one is a number and the other is not, so the compiler reports TS2365, and `===` between them reports TS2367. The engine always holds a `Value`, so it lives in the permissive case and needs the guard at runtime."
```

## Mistakes

```mistakes
- **Reading "it type-checks" as "it cannot go wrong".** TypeScript is deliberately not a sound type system. A comparison of two `Value`s and a well-typed `WHERE age > 'old'` both compile, and both misbehave at runtime. Soundness at the edges is something that the engine adds with checks at runtime, not something that the compiler hands you.
- **Dropping the `order` guard and writing `l < r`.** It compiles, so nothing warns you, and then JavaScript coerces across types and returns a `false` that is not an answer. The guard is the only thing between a comparison across types and a silent wrong result.
- **Expecting the `Expr` type to check columns against the data.** The AST types describe the shape of the tree. They cannot know that `age` holds numbers, so `age > 'old'` is as well-typed as `age > 30`. Whether a column fits a value is a question for runtime.
- **Assuming that narrowing protects the engine.** Narrowing works on concrete control flow, but every value that `evalExpr` produces is a `Value`, never one narrowed member, so the compiler never gets to report a comparison across types there.
```

## Practice

```task
id: tte-well-typed-but-wrong
title: A query that type-checks and still throws
goal: |
  Work in `~/lab/evaluating-the-ast/task-sound`. Write the engine module
  `engine.ts`, the full engine from the lesson on executing a `SELECT`, with
  its `export`s. Then write `run.ts` beside it, which imports `execute`,
  `Database`, `Expr` and `SelectStatement` from `"./engine"` and builds this
  statement against the `users` table `[{ name: "Ada", age: 36 }]`.

      SELECT * FROM users WHERE name > 10

  Comparing the text column `name` with the number `10` is a well-typed
  `Expr`, so the files type-check cleanly, but running the query reaches the
  `order` guard, which throws. Wrap the `execute` call in a `try` and a
  `catch`, and log the `.message` of the caught error.

  The first check runs `tsx run.ts` and expects
  `cannot compare string with number`. The second runs
  `tsc --noEmit engine.ts run.ts` and prints `clean` when the output has no
  `error TS` line.
setup: |
  mkdir -p /home/learner/lab/evaluating-the-ast/task-sound
hints:
  - 'Copy the whole engine from the previous lesson into `engine.ts`, keeping every `export`.'
  - '`name > 10` is `{ kind: "Binary", op: ">", left: { kind: "Column", name: "name" }, right: { kind: "Number", value: 10 } }`.'
  - 'In the `catch`, print `(e as Error).message`. `order` builds the message as `cannot compare ${typeof l} with ${typeof r}`, and here `l` is the string `"Ada"` and `r` is the number `10`.'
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
