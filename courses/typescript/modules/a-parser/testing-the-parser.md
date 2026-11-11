---
id: testing-the-parser
title: "Testing the parser"
summary: "A parser is the perfect thing to test, because its output is a plain data structure: you feed it a string and assert on the tree that comes back, with no mocks and no setup. This lesson writes a Vitest suite over the parser — `toEqual` for a whole node, `toMatchObject` for the shape that matters, `toThrow` for the errors — runs it green, then reads a real failure where the asserted tree and the actual tree disagree, which is also how you catch a precedence bug."
minutes: 26
objectives:
  - "Assert on a parsed node with `toEqual` and on part of one with `toMatchObject`"
  - "Test that bad input throws a `ParseError` with `toThrow`"
  - "Check an error's message and position inside a `catch`"
  - "Cover a precedence case by asserting the tree's root operator"
  - "Read a tree-shape failure diff and locate the disagreement"
sources:
  - title: "Vitest: Test API reference"
    url: https://vitest.dev/api/
  - title: "Vitest: expect matchers"
    url: https://vitest.dev/api/expect.html
  - title: "Vitest: Getting Started"
    url: https://vitest.dev/guide/
resources:
  - title: "Vitest: toThrow / toThrowError"
    url: https://vitest.dev/api/expect.html#tothrowerror
    kind: reference
    note: "The matcher for asserting a function throws, and how to match the error by class or message. Used here for the parse-error tests."
  - title: "Vitest: toMatchObject"
    url: https://vitest.dev/api/expect.html#tomatchobject
    kind: reference
    note: "Assert that an object contains a subset of properties — the right matcher for checking a node's shape without spelling out every leaf of a deep tree."
---

## Why a parser is easy to test

Most code is awkward to test because it reaches outside itself — a database, a clock, the network — and you have to fake those. A parser reaches outside itself for nothing. It is a pure function: tokens in, tree out, the same tree every time for the same input. So a test is just "parse this string, assert on that tree," with no mocks and no fixtures. This is the payoff of the [[errors-and-result-types]] discipline and of modelling the AST as plain data — the output is a value you can compare directly.

The runner is Vitest, set up in [[testing]]. Here the subject under test is the `parse` function, and the assertions are about the shape of what it returns.

## Asserting on the tree

`toEqual` compares a value against an expected one by structure — deep equality, the right matcher for a whole node. `toMatchObject` is looser: it checks that the actual object **contains** the properties you list, ignoring the rest, which is what you want for a deep tree where only part of the shape matters. `toThrow` asserts a function throws. The suite uses all three:

```ts
import { test, expect } from "vitest"
import { lex } from "./lex.ts"
import { parse, ParseError } from "./parser.ts"

test("parses columns, table and a WHERE comparison", () => {
  const stmt = parse(lex("SELECT id, name FROM users WHERE age >= 18"))
  expect(stmt.from).toBe("users")
  expect(stmt.columns).toEqual([
    { kind: "Named", name: "id" },
    { kind: "Named", name: "name" },
  ])
  expect(stmt.where).toEqual({
    kind: "Binary",
    op: ">=",
    left: { kind: "Column", name: "age" },
    right: { kind: "Number", value: 18 },
  })
})

test("SELECT * yields a single Star column", () => {
  const stmt = parse(lex("SELECT * FROM t"))
  expect(stmt.columns).toEqual([{ kind: "Star" }])
  expect(stmt.where).toBeUndefined()
})

test("AND binds tighter than OR", () => {
  const stmt = parse(lex("SELECT * FROM t WHERE a = 1 AND b = 2 OR c = 3"))
  expect(stmt.where?.kind).toBe("Binary")
  expect(stmt.where).toMatchObject({ op: "OR", left: { op: "AND" }, right: { op: "=" } })
})

test("a missing FROM throws a ParseError at the offending token", () => {
  expect(() => parse(lex("SELECT id users"))).toThrow(ParseError)
  try {
    parse(lex("SELECT id users"))
  } catch (err) {
    const e = err as ParseError
    expect(e.message).toContain("Expected FROM")
    expect(e.token.column).toBe(11)
  }
})
```

Four tests, each a different kind of check. The first asserts the full tree with `toEqual` on each part — exact node shapes for the columns and the condition. The second pins the `*` case and uses `toBeUndefined` to assert there is no `where` key. The third is the precedence test: rather than write out the whole nested tree, `toMatchObject` says only what matters — the root is `OR`, its left is an `AND`, its right is a comparison — which is precisely the claim "AND binds tighter." The fourth checks the error path two ways: `toThrow(ParseError)` confirms the class, and the `try`/`catch` reads the thrown error's `message` and `token.column` to confirm the position. The `as ParseError` is safe because the line above already proved the throw is a `ParseError`.

```quiz
id: ttp-matchobject-why
question: "The precedence test uses `toMatchObject({ op: \"OR\", left: { op: \"AND\" }, right: { op: \"=\" } })` instead of `toEqual` with the full tree. Why?"
options:
  - text: "`toMatchObject` asserts only the shape that matters — the operators at each level — without respelling every leaf node, so the test states the precedence claim directly"
    correct: true
  - "`toEqual` cannot compare nested objects"
  - "`toMatchObject` is required whenever a tree is more than two levels deep"
  - "`toEqual` ignores the `op` field"
explain: "The precedence claim is about which operator sits where: `OR` at the root, `AND` on the left, a comparison on the right. `toMatchObject` checks exactly that subset and ignores the leaves, so the test reads as the claim. `toEqual` would force you to write out every `Column` and `Number` node, burying the point."
```

## Running it green

```console runnable
$ cd ~/lab/a-parser

$ vitest run parser.test.ts

 RUN  v4.1.12 ~/lab/a-parser

 Test Files  1 passed (1)
      Tests  4 passed (4)
   Start at  15:40:11
   Duration  464ms (transform 54ms, setup 0ms, import 93ms, tests 7ms, environment 0ms)
```

Read the summary from the bottom: `Tests  4 passed (4)` — all four ran and passed — and `Test Files  1 passed (1)` — the one file passed. The `Duration` and `Start at` lines change every run and are never anything to assert on. Four green checks mean the tree shapes, the precedence, and the error are all what the parser promised.

## Reading a tree-shape failure

A failing assertion on a tree is where Vitest's diff earns its keep. Take the precedence test and get it deliberately wrong — claim the root operator is `AND` when the parser (correctly) makes it `OR`:

```ts
import { test, expect } from "vitest"
import { lex } from "./lex.ts"
import { parse } from "./parser.ts"

test("wrong expectation: OR at the root, not AND", () => {
  const stmt = parse(lex("SELECT * FROM t WHERE a = 1 AND b = 2 OR c = 3"))
  expect(stmt.where).toMatchObject({ op: "AND" })
})
```

```console
$ vitest run fail.test.ts

 RUN  v4.1.12 ~/lab/a-parser

 ❯ fail.test.ts (1 test | 1 failed) 14ms
   × wrong expectation: OR at the root, not AND 12ms

⎯⎯⎯⎯⎯⎯⎯ Failed Tests 1 ⎯⎯⎯⎯⎯⎯⎯

 FAIL  fail.test.ts > wrong expectation: OR at the root, not AND
AssertionError: expected { kind: 'Binary', op: 'OR', …(2) } to match object { op: 'AND' }
(11 matching properties omitted from actual)

- Expected
+ Received

  {
-   "op": "AND",
+   "op": "OR",
  }

 ❯ fail.test.ts:7:22
      5| test("wrong expectation: OR at the root, not AND", () => {
      6|   const stmt = parse(lex("SELECT * FROM t WHERE a = 1 AND b = 2 OR …
      7|   expect(stmt.where).toMatchObject({ op: "AND" })
       |                      ^
      8| })

 Test Files  1 failed (1)
      Tests  1 failed (1)
```

The diff is small because `toMatchObject` only compared the `op`: `- "AND"` is what the test expected, `+ "OR"` is what the parser actually produced. The `AssertionError` line even previews the real node — `{ kind: 'Binary', op: 'OR', …(2) }` — and the caret under `expect(stmt.where)` points at the failing line. The diff tells you the truth here: the root really is `OR`, because `OR` binds loosest, so the test's expectation was wrong, not the parser. A real precedence **bug** would show up the same way — the asserted `op` and the actual `op` disagreeing — which is exactly why asserting on the tree catches it.

```quiz
id: ttp-diff-read
question: "The failure shows `- \"AND\"` and `+ \"OR\"` for the root `op`. What does that tell you?"
options:
  - text: "The parser produced `OR` at the root (the `+ Received` line); the test expected `AND` (the `- Expected` line) — and since `OR` binds loosest, the parser is right and the test is wrong"
    correct: true
  - "The parser has a precedence bug and produced `AND`"
  - "Both operators are present in the tree at the root"
  - "Vitest could not determine the root operator"
explain: "`+ Received` is what the code produced — `OR` at the root — and `- Expected` is what the assertion wanted — `AND`. `OR` binds loosest so it belongs at the root; the parser is correct and the test's expectation is the error. The same diff shape is how a genuine precedence regression would announce itself."
```

## Mistakes

```mistakes
- **Asserting on a stringified tree.** Comparing `JSON.stringify(tree)` to a string is brittle — key order and whitespace break it for no reason. Assert on the object with `toEqual`/`toMatchObject` so the comparison is structural.
- **Using `toBe` on a node.** `toBe` is reference identity; two structurally equal trees fail it. Use `toEqual` for deep equality and `toMatchObject` for a partial shape.
- **Forgetting the function wrapper in `toThrow`.** `expect(parse(lex(bad))).toThrow()` calls `parse` immediately, so it throws before `expect` can catch it. Pass a function: `expect(() => parse(lex(bad))).toThrow()`.
- **Over-specifying with `toEqual` on a deep tree.** Spelling out every leaf to check one operator makes the test fragile and hides its point. `toMatchObject` with just the nodes that matter says what you mean.
- **Never testing the error path.** A parser's errors are part of its contract. Assert that malformed input throws a `ParseError`, and check the message or position, not just that *something* threw.
```

## Practice

```task
id: ttp-write-suite
title: Write a parser test suite
goal: |
  Work in `~/lab/a-parser`. The setup provides the finished parser (`tokens.ts`, `ast.ts`, `lex.ts`, `parser.ts` with `ParseError`). Write `parser.test.ts` with two tests:

  - one that parses `SELECT name FROM users` and asserts `from` is `"users"` and `columns` equals `[{ kind: "Named", name: "name" }]`;
  - one that asserts `parse(lex("SELECT FROM users"))` throws a `ParseError` (the column list is missing).

  `vitest run` must report two passing tests.
setup: |
  mkdir -p /home/learner/lab/a-parser
  cd /home/learner/lab/a-parser
  cat > tokens.ts <<'EOF'
  export type TokenType =
    | "Select" | "From" | "Where" | "And" | "Or"
    | "Ident" | "Number" | "String"
    | "Star" | "Comma" | "LParen" | "RParen"
    | "Eq" | "NotEq" | "Lt" | "Gt" | "LtEq" | "GtEq"
    | "EOF"
  export interface Token { type: TokenType; text: string; start: number; line: number; column: number }
  EOF
  cat > ast.ts <<'EOF'
  export interface SelectStatement { kind: "Select"; columns: Column[]; from: string; where?: Expr }
  export type Column = { kind: "Star" } | { kind: "Named"; name: string }
  export type Expr =
    | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
    | { kind: "Column"; name: string }
    | { kind: "Number"; value: number }
    | { kind: "String"; value: string }
  export type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
  EOF
  cat > lex.ts <<'EOF'
  import type { Token, TokenType } from "./tokens.ts"
  const KEYWORDS: Record<string, TokenType> = { SELECT: "Select", FROM: "From", WHERE: "Where", AND: "And", OR: "Or" }
  const SYMBOLS: Record<string, TokenType> = { "*": "Star", ",": "Comma", "(": "LParen", ")": "RParen" }
  export function lex(src: string): Token[] {
    const tokens: Token[] = []
    let i = 0, line = 1, col = 1
    while (i < src.length) {
      const c = src[i], startCol = col
      if (c === "\n") { i++; line++; col = 1; continue }
      if (c === " " || c === "\t" || c === "\r") { i++; col++; continue }
      const two = src.slice(i, i + 2)
      if (two === "!=") { tokens.push({ type: "NotEq", text: two, start: i, line, column: startCol }); i += 2; col += 2; continue }
      if (two === "<=") { tokens.push({ type: "LtEq", text: two, start: i, line, column: startCol }); i += 2; col += 2; continue }
      if (two === ">=") { tokens.push({ type: "GtEq", text: two, start: i, line, column: startCol }); i += 2; col += 2; continue }
      if (c === "=") { tokens.push({ type: "Eq", text: c, start: i, line, column: startCol }); i++; col++; continue }
      if (c === "<") { tokens.push({ type: "Lt", text: c, start: i, line, column: startCol }); i++; col++; continue }
      if (c === ">") { tokens.push({ type: "Gt", text: c, start: i, line, column: startCol }); i++; col++; continue }
      const sym = SYMBOLS[c]
      if (sym !== undefined) { tokens.push({ type: sym, text: c, start: i, line, column: startCol }); i++; col++; continue }
      if (c === "'") { let j = i + 1; while (j < src.length && src[j] !== "'") j++; tokens.push({ type: "String", text: src.slice(i + 1, j), start: i, line, column: startCol }); const end = j < src.length ? j + 1 : j; col += end - i; i = end; continue }
      if (c >= "0" && c <= "9") { let j = i; while (j < src.length && src[j] >= "0" && src[j] <= "9") j++; tokens.push({ type: "Number", text: src.slice(i, j), start: i, line, column: startCol }); col += j - i; i = j; continue }
      if (/[A-Za-z_]/.test(c)) { let j = i; while (j < src.length && /[A-Za-z0-9_]/.test(src[j])) j++; const text = src.slice(i, j); tokens.push({ type: KEYWORDS[text.toUpperCase()] ?? "Ident", text, start: i, line, column: startCol }); col += j - i; i = j; continue }
      throw new Error(`Unexpected character "${c}"`)
    }
    tokens.push({ type: "EOF", text: "", start: i, line, column: col })
    return tokens
  }
  EOF
  cat > parser.ts <<'EOF'
  import type { Token, TokenType } from "./tokens.ts"
  import type { SelectStatement, Column, Expr, BinaryOp } from "./ast.ts"
  const COMPARE_OPS: Partial<Record<TokenType, BinaryOp>> = { Eq: "=", NotEq: "!=", Lt: "<", Gt: ">", LtEq: "<=", GtEq: ">=" }
  export class ParseError extends Error {
    token: Token
    constructor(message: string, token: Token) { super(message); this.name = "ParseError"; this.token = token }
  }
  class Parser {
    tokens: Token[]
    pos: number
    constructor(tokens: Token[]) { this.tokens = tokens; this.pos = 0 }
    peek(): Token { return this.tokens[this.pos] }
    advance(): Token { const t = this.tokens[this.pos]; if (t.type !== "EOF") this.pos++; return t }
    check(type: TokenType): boolean { return this.peek().type === type }
    match(type: TokenType): boolean { if (this.check(type)) { this.advance(); return true } return false }
    expect(type: TokenType, what: string): Token {
      if (this.check(type)) return this.advance()
      const t = this.peek()
      throw new ParseError(`Expected ${what} but found "${t.text || "end of input"}"`, t)
    }
    parseColumns(): Column[] {
      if (this.match("Star")) return [{ kind: "Star" }]
      const columns: Column[] = [{ kind: "Named", name: this.expect("Ident", "a column name").text }]
      while (this.match("Comma")) columns.push({ kind: "Named", name: this.expect("Ident", "a column name").text })
      return columns
    }
    parseExpr(): Expr { return this.parseOr() }
    parseOr(): Expr { let left = this.parseAnd(); while (this.match("Or")) { const right = this.parseAnd(); left = { kind: "Binary", op: "OR", left, right } } return left }
    parseAnd(): Expr { let left = this.parseCompare(); while (this.match("And")) { const right = this.parseCompare(); left = { kind: "Binary", op: "AND", left, right } } return left }
    parseCompare(): Expr {
      const left = this.parsePrimary()
      const op = COMPARE_OPS[this.peek().type]
      if (op !== undefined) { this.advance(); const right = this.parsePrimary(); return { kind: "Binary", op, left, right } }
      return left
    }
    parsePrimary(): Expr {
      const t = this.peek()
      if (t.type === "Ident") { this.advance(); return { kind: "Column", name: t.text } }
      if (t.type === "Number") { this.advance(); return { kind: "Number", value: Number(t.text) } }
      if (t.type === "String") { this.advance(); return { kind: "String", value: t.text } }
      if (t.type === "LParen") { this.advance(); const inner = this.parseExpr(); this.expect("RParen", "a closing )"); return inner }
      throw new ParseError(`Expected a value but found "${t.text || "end of input"}"`, t)
    }
    parseSelect(): SelectStatement {
      this.expect("Select", "SELECT")
      const columns = this.parseColumns()
      this.expect("From", "FROM")
      const from = this.expect("Ident", "a table name").text
      let where: Expr | undefined
      if (this.match("Where")) { where = this.parseExpr() }
      if (!this.check("EOF")) { const t = this.peek(); throw new ParseError(`Unexpected trailing token "${t.text}"`, t) }
      return where === undefined ? { kind: "Select", columns, from } : { kind: "Select", columns, from, where }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
hints:
  - 'Name the file `parser.test.ts` so Vitest discovers it, and `import { test, expect } from "vitest"`.'
  - 'Also `import { lex } from "./lex.ts"` and `import { parse, ParseError } from "./parser.ts"`.'
  - 'For the throwing test, wrap the call in a function: `expect(() => parse(lex("SELECT FROM users"))).toThrow(ParseError)`.'
checks:
  - name: The suite runs and reports two passing tests
    run: 'cd /home/learner/lab/a-parser && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +2 passed" && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-parser
  cat > parser.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { lex } from "./lex.ts"
  import { parse, ParseError } from "./parser.ts"

  test("parses a named column and the table", () => {
    const stmt = parse(lex("SELECT name FROM users"))
    expect(stmt.from).toBe("users")
    expect(stmt.columns).toEqual([{ kind: "Named", name: "name" }])
  })

  test("a missing column list throws a ParseError", () => {
    expect(() => parse(lex("SELECT FROM users"))).toThrow(ParseError)
  })
  EOF
  vitest run
```
