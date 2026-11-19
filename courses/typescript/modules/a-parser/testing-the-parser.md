---
id: testing-the-parser
title: "Testing the parser"
summary: "A parser is the perfect thing to test, because its output is plain data. You feed it a string and assert on the tree that comes back, with no mocks and no setup. This lesson writes a Vitest suite over the parser, with `toEqual` for a whole node, `toMatchObject` for the part of the shape that matters and `toThrow` for the errors. It runs the suite green, then reads a real failure where the asserted tree and the actual tree disagree, which is also how you catch a bug in precedence."
minutes: 26
objectives:
  - "Assert on a parsed node with `toEqual`, and on part of one with `toMatchObject`"
  - "Test with `toThrow` that bad input throws a `ParseError`"
  - "Check the message and the position of an error inside a `catch`"
  - "Cover a case of precedence by asserting the operator at the root of the tree"
  - "Read the diff of a failure on the shape of a tree and locate the disagreement"
sources:
  - title: "Vitest: Test API Reference"
    url: https://vitest.dev/api/
  - title: "Vitest: expect"
    url: https://vitest.dev/api/expect.html
  - title: "Vitest: Getting Started"
    url: https://vitest.dev/guide/
resources:
  - title: "Vitest: toThrowError"
    url: https://vitest.dev/api/expect.html#tothrowerror
    kind: reference
    note: "The matcher that asserts that a function throws, and how to match the error by class or by message. Used here for the tests of parse errors."
  - title: "Vitest: toMatchObject"
    url: https://vitest.dev/api/expect.html#tomatchobject
    kind: reference
    note: "Asserts that an object contains some of the properties, which is the right matcher for checking the shape of a node without spelling out every leaf of a deep tree."
---

## Why a parser is easy to test

Most code is awkward to test, because it reaches outside itself, to a database, a clock or the network, and you have to fake those. A parser reaches outside itself for nothing. It is a pure function, with tokens in and a tree out, and the same tree every time for the same input. So a test is only "parse this string and assert on that tree", with no mocks and no fixtures. Modeling the AST as plain data pays off here, because the output is a value that you can compare directly.

The runner is Vitest, set up in [[testing]]. Here the subject of the tests is the `parse` function, and the assertions are about the shape of what it returns.

## Asserting on the tree

Three matchers do the work.

- `toEqual` compares a value with an expected one by structure. It is deep equality, the right matcher for a whole node.
- `toMatchObject` is looser. It checks that the actual object contains the properties that you list and ignores the rest, which is what you want for a deep tree where only part of the shape matters.
- `toThrow` asserts that a function throws.

The suite uses all three. Write it next to the parser from the last lesson.

```console runnable
$ mkdir -p ~/lab/a-parser

$ cd ~/lab/a-parser

$ cat > parser.test.ts <<'EOF'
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
EOF
```

These commands print nothing. There are four tests, each a different kind of check.

- The first asserts the full tree with `toEqual` on each part, with the exact shapes of the nodes for the columns and for the condition.
- The second pins the case of `*` and uses `toBeUndefined` to assert that `where` is `undefined`. That matcher passes for a missing key and for a key that holds `undefined`, so it does not tell the two apart. The check with `in` from the lesson on statements and clauses does.
- The third is the test of precedence. Instead of writing out the whole nested tree, `toMatchObject` says only what matters, that the root is `OR`, its left side is an `AND` and its right side is a comparison, which is exactly the claim that `AND` binds tighter. The line before it, `expect(stmt.where?.kind).toBe("Binary")`, checks that there is a condition at all. `?.` reads `kind` only when `where` exists, and gives `undefined` otherwise.
- The fourth checks the path of an error in two ways. `toThrow(ParseError)` confirms the class, and the `try` and `catch` read the `message` and the `token.column` of the thrown error to confirm the position, column 11, where `users` sits. The cast `err as ParseError` is safe, because the line above already proved that the throw is a `ParseError`.

## Running it green

```console
$ vitest run

 RUN  v4.1.12 /home/learner/lab/a-parser

 ✓ parser.test.ts (4 tests) 2ms
   ✓ parses columns, table and a WHERE comparison 1ms
   ✓ SELECT * yields a single Star column 0ms
   ✓ AND binds tighter than OR 0ms
   ✓ a missing FROM throws a ParseError at the offending token 0ms

 Test Files  1 passed (1)
      Tests  4 passed (4)
   Start at  19:37:33
   Duration  107ms (transform 30ms, setup 0ms, import 37ms, tests 2ms, environment 0ms)
```

Read it from the top.

- `RUN  v4.1.12` names the version of Vitest, and the path after it is the folder where it looks for test files.
- `✓ parser.test.ts (4 tests) 2ms` is the result for the file, four tests that took 2 milliseconds in all. The four indented lines below it name each test by the first argument of its `test` call. Vitest lists every test like this when the run has one test file.
- `Test Files  1 passed (1)` counts files, and `Tests  4 passed (4)` counts tests. All four ran, and all four passed.
- `Start at` and `Duration` change on every run, so never assert on them.

Four green checks mean that the shapes of the tree, the precedence and the error are all what the parser promised.

```quiz
id: ttp-matchobject-why
question: "The test of precedence uses `toMatchObject({ op: \"OR\", left: { op: \"AND\" }, right: { op: \"=\" } })` instead of `toEqual` with the full tree. Why?"
options:
  - text: "It asserts only the operators at each level without spelling out every leaf, because `toMatchObject` ignores the properties that the test does not list"
    correct: true
  - "`toEqual` cannot compare nested objects, because it checks only the top level"
  - "`toMatchObject` is required for trees more than two levels deep, because `toEqual` stops at depth two"
  - "`toEqual` ignores the `op` field, because it compares only `kind`"
explain: "The claim about precedence is about which operator sits where, `OR` at the root, `AND` on the left and a comparison on the right. `toMatchObject` checks exactly that subset and ignores the leaves, so the test reads as the claim. `toEqual` would force you to write out every `Column` and `Number` node, which buries the point."
```

## Reading a failure on the shape of a tree

A failing assertion on a tree is where the diff of Vitest earns its keep. Take the test of precedence and get it wrong on purpose, by claiming that the root operator is `AND` when the parser correctly makes it `OR`. Put the failing test in a folder of its own, next to the parser, so that it never joins the real suite. Its imports reach into `../a-parser` for the lexer and the parser.

```console runnable
$ mkdir -p ~/lab/a-parser-fail

$ cd ~/lab/a-parser-fail

$ cat > fail.test.ts <<'EOF'
import { test, expect } from "vitest"
import { lex } from "../a-parser/lex.ts"
import { parse } from "../a-parser/parser.ts"

test("wrong expectation: OR at the root, not AND", () => {
  const stmt = parse(lex("SELECT * FROM t WHERE a = 1 AND b = 2 OR c = 3"))
  expect(stmt.where).toMatchObject({ op: "AND" })
})
EOF
```

These commands print nothing. Run it.

```console
$ vitest run

 RUN  v4.1.12 /home/learner/lab/a-parser-fail

 ❯ fail.test.ts (1 test | 1 failed) 4ms
   × wrong expectation: OR at the root, not AND 4ms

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
      6|   const stmt = parse(lex("SELECT * FROM t WHERE a = 1 AND b = 2 OR c =…
      7|   expect(stmt.where).toMatchObject({ op: "AND" })
       |                      ^
      8| })
      9|

⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯[1/1]⎯


 Test Files  1 failed (1)
      Tests  1 failed (1)
   Start at  19:37:33
   Duration  81ms (transform 12ms, setup 0ms, import 17ms, tests 4ms, environment 0ms)
```

Read it from the top.

- `❯ fail.test.ts (1 test | 1 failed)` is the result for the file, and the `×` line under it names the test that failed.
- The `Failed Tests 1` banner opens the details. `FAIL` names the file and the test, joined by `>`.
- The `AssertionError` line previews the real node, `{ kind: 'Binary', op: 'OR', …(2) }`, where `…(2)` stands for the two properties that it did not print, `left` and `right`. The line in parentheses after it says how many properties Vitest left out of the diff, because the test did not ask about them.
- In the diff, `- Expected` marks what the test wanted, and `+ Received` marks what the parser produced. `-   "op": "AND"` is the expectation, and `+   "op": "OR"` is the real value.
- `❯ fail.test.ts:7:22` is the place of the failure, line 7, column 22, and the frame below shows lines 5 to 9 with a caret under column 22, the start of `toMatchObject`. Line 6 is longer than the terminal is wide, so Vitest cut it off with `…`.
- `[1/1]` closes the first of one failures, and the summary counts one failed file and one failed test.

The diff is small, because `toMatchObject` compared only the `op`. The diff tells you the truth here. The root really is `OR`, because `OR` binds loosest, so the expectation of the test was wrong, not the parser. A real bug in precedence would show up the same way, with the asserted `op` and the actual `op` disagreeing, which is exactly why asserting on the tree catches it.

```quiz
id: ttp-diff-read
question: "The failure shows `- \"AND\"` and `+ \"OR\"` for the `op` at the root. What does that tell you?"
options:
  - text: "The parser put `OR` at the root and the test expected `AND`, and the parser is right, because `+` marks the received value and `OR` binds loosest"
    correct: true
  - "The parser has a bug in precedence and produced `AND`, because `-` marks the value that the parser removed"
  - "Both operators sit at the root of the tree, because the diff prints two lines"
  - "Vitest could not find the root operator, because the diff omitted properties"
explain: "`+ Received` is what the code produced, `OR` at the root, and `- Expected` is what the assertion wanted, `AND`. `OR` binds loosest, so it belongs at the root. The parser is correct, and the expectation of the test is the error. A real regression in precedence would announce itself with the same shape of diff."
```

## Mistakes

```mistakes
- **Asserting on a tree turned into a string.** Comparing `JSON.stringify(tree)` with a string is brittle, because the order of keys and the whitespace break it for no reason. Assert on the object with `toEqual` or `toMatchObject`, so that the comparison is structural.
- **Using `toBe` on a node.** `toBe` checks whether two values are the same object, so two trees with the same structure fail it. Use `toEqual` for deep equality and `toMatchObject` for part of a shape.
- **Forgetting the function around the call in `toThrow`.** `expect(parse(lex(bad))).toThrow()` calls `parse` at once, so it throws before `expect` can catch it. Pass a function, as in `expect(() => parse(lex(bad))).toThrow()`.
- **Spelling out a deep tree with `toEqual` to check one operator.** Writing every leaf makes the test fragile and hides its point. `toMatchObject` with only the nodes that matter says what you mean.
- **Leaving a failing experiment in the folder of the suite.** `vitest run` with no file name runs every test file under the folder, so a forgotten `fail.test.ts` there turns the whole suite red. Keep experiments in a folder of their own, or delete them.
- **Never testing the path of an error.** The errors of a parser are part of its contract. Assert that malformed input throws a `ParseError`, and check the message or the position, not only that something threw.
```

## Practice

```task
id: ttp-write-suite
title: Write a parser test suite
goal: |
  Work in `~/lab/a-parser`. The setup writes the finished parser, `tokens.ts`, `ast.ts`, `lex.ts` and a `parser.ts` with `ParseError`. Write `parser.test.ts` with two tests.

  - One parses `SELECT name FROM users` and asserts that `from` is `"users"` and that `columns` equals `[{ kind: "Named", name: "name" }]`.
  - One asserts that `parse(lex("SELECT FROM users"))` throws a `ParseError`, because the list of columns is missing.

  The check runs `vitest run` in the folder and prints `ok` when the summary says `Tests  2 passed`.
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
