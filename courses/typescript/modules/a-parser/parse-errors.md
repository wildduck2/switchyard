---
id: parse-errors
title: "Parse errors"
summary: "A parser that throws `Expected FROM` with no idea where is almost useless, and a parser that says `Expected FROM but found \"users\"` at line 1, column 11 points you straight at the mistake. This lesson gives the parser a real `ParseError` type that carries the token where parsing failed, routes the failures through `expect` so that the position comes for free, adds the guard that rejects trailing tokens after a valid statement and is honest about what recovery means for a parser this size."
minutes: 26
objectives:
  - "Define a `ParseError` that carries the token where parsing failed"
  - "Report the line and column by attaching that token"
  - "Throw a precise message from `expect` for every required token"
  - "Reject trailing tokens after an otherwise complete statement"
  - "Explain failing fast and recovering from errors, and which one this parser does"
sources:
  - title: "Crafting Interpreters: Parsing Expressions (Syntax Errors)"
    url: https://craftinginterpreters.com/parsing-expressions.html#syntax-errors
  - title: "MDN: Error"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error
  - title: "TypeScript Handbook: Classes (extends clauses)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#extends-clauses
resources:
  - title: "MDN: instanceof"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/instanceof
    kind: reference
    note: "How a caller tells a `ParseError` from any other thrown value before reading its token. The basis for the `catch` block in this lesson."
  - title: "Crafting Interpreters: Synchronizing a recursive descent parser"
    url: https://craftinginterpreters.com/parsing-expressions.html#synchronizing-a-recursive-descent-parser
    kind: docs
    note: "What a larger parser does to report several errors in one pass, skipping ahead to a known token and continuing. Context for why this parser stops at the first error instead."
---

## An error needs a place

Up to now, every failure was a bare `throw new Error("Expected ...")`. That tells you what went wrong but not where, and in a query of any length, `Expected a value` with no location is a riddle. The fix is to attach the token that the parser was looking at when it gave up. Every token already carries its position, because the lexer recorded `line` and `column` on each one.

A small subclass of `Error` holds that token.

```ts
export class ParseError extends Error {
  token: Token

  constructor(message: string, token: Token) {
    super(message)
    this.name = "ParseError"
    this.token = token
  }
}
```

`ParseError` extends `Error`, so it is a normal exception. It can be thrown and caught, and it has a `message` and a stack trace. What it adds is the `token` field, the exact token where parsing failed, with its `line`, its `column` and its `text`. Setting `this.name = "ParseError"` makes the class show up by that name in a stack trace. A caller that catches one can read `err.token.line` and `err.token.column` and point at the source.

This is the same idea as the `LexError` of [[a-lexer]], with one difference. `LexError` kept a line and a column. `ParseError` keeps the whole token, so the text that broke the parse comes along too.

## Every failure flows through `expect`

The parser already funnels its checks for required tokens through one method, so there is exactly one place to build that error.

```ts
  expect(type: TokenType, what: string): Token {
    if (this.check(type)) return this.advance()
    const t = this.peek()
    throw new ParseError(`Expected ${what} but found "${t.text || "end of input"}"`, t)
  }
```

When the next token does not have the demanded type, `expect` reads it with `peek` and throws a `ParseError`. The message names what it wanted, the phrase `what`, such as `"a table name"`, and what it actually found, `t.text`, or `"end of input"` when the token is `EOF` and its text is empty. The second argument is `t`, so the position travels with the error. `parsePrimary` throws a `ParseError` the same way when a value cannot start at the next token. Every required token goes through `expect`, so giving those errors a position was a change to one method.

```quiz
id: pe-why-carry-token
question: "Why does `ParseError` carry the whole `Token` instead of only a line number and a column number?"
options:
  - text: "The caller gets the position and the text that broke the parse together, because the token already holds its line, its column and its text"
    correct: true
  - "Every subclass of `Error` needs a `token` field, because `Error` requires one"
  - "A larger error is easier to find in logs, because the token makes it longer"
  - "A line and a column cannot be stored on an object, because numbers are not fields"
explain: "The token is the single source of truth for where and what. `token.line`, `token.column` and `token.text` are all on it. Passing the token means that the code that reports the error can show the position and quote the exact text that broke the parse, without the parser formatting anything in advance."
```

## Rejecting trailing tokens

The last lesson left a gap. `parseSelect` stops once it has the clauses, so `SELECT * FROM users garbage` parses the valid start and silently ignores `garbage`. A complete parse should consume all the input, and anything left over is an error. The lexer put an `EOF` token at the end, so the check is short. After the statement, the next token must be `EOF`.

```ts
  parseSelect(): SelectStatement {
    this.expect("Select", "SELECT")
    const columns = this.parseColumns()
    this.expect("From", "FROM")
    const from = this.expect("Ident", "a table name").text
    let where: Expr | undefined
    if (this.match("Where")) {
      where = this.parseExpr()
    }
    if (!this.check("EOF")) {
      const t = this.peek()
      throw new ParseError(`Unexpected trailing token "${t.text}"`, t)
    }
    return where === undefined
      ? { kind: "Select", columns, from }
      : { kind: "Select", columns, from, where }
  }
```

If the cursor is not on `EOF` after the clauses, the input holds something that the grammar did not account for, and `parseSelect` throws instead of returning a tree that quietly dropped part of the query.

## The errors in practice

Rewrite `parser.ts` with `ParseError`, the new `expect`, the `ParseError` in `parsePrimary` and the guard in `parseSelect`. Then write `errors.ts`, which parses four broken queries and prints each message with its position.

```console runnable
$ mkdir -p ~/lab/a-parser

$ cd ~/lab/a-parser

$ cat > parser.ts <<'EOF'
import type { Token, TokenType } from "./tokens.ts"
import type { SelectStatement, Column, Expr, BinaryOp } from "./ast.ts"

export class ParseError extends Error {
  token: Token

  constructor(message: string, token: Token) {
    super(message)
    this.name = "ParseError"
    this.token = token
  }
}

const COMPARE_OPS: Partial<Record<TokenType, BinaryOp>> = {
  Eq: "=", NotEq: "!=", Lt: "<", Gt: ">", LtEq: "<=", GtEq: ">=",
}

class Parser {
  tokens: Token[]
  pos: number

  constructor(tokens: Token[]) {
    this.tokens = tokens
    this.pos = 0
  }

  peek(): Token {
    return this.tokens[this.pos]
  }

  advance(): Token {
    const t = this.tokens[this.pos]
    if (t.type !== "EOF") this.pos++
    return t
  }

  check(type: TokenType): boolean {
    return this.peek().type === type
  }

  match(type: TokenType): boolean {
    if (this.check(type)) {
      this.advance()
      return true
    }
    return false
  }

  expect(type: TokenType, what: string): Token {
    if (this.check(type)) return this.advance()
    const t = this.peek()
    throw new ParseError(`Expected ${what} but found "${t.text || "end of input"}"`, t)
  }

  parseColumns(): Column[] {
    if (this.match("Star")) return [{ kind: "Star" }]
    const columns: Column[] = [{ kind: "Named", name: this.expect("Ident", "a column name").text }]
    while (this.match("Comma")) {
      columns.push({ kind: "Named", name: this.expect("Ident", "a column name").text })
    }
    return columns
  }

  parseExpr(): Expr {
    return this.parseOr()
  }

  parseOr(): Expr {
    let left = this.parseAnd()
    while (this.match("Or")) {
      const right = this.parseAnd()
      left = { kind: "Binary", op: "OR", left, right }
    }
    return left
  }

  parseAnd(): Expr {
    let left = this.parseCompare()
    while (this.match("And")) {
      const right = this.parseCompare()
      left = { kind: "Binary", op: "AND", left, right }
    }
    return left
  }

  parseCompare(): Expr {
    const left = this.parsePrimary()
    const op = COMPARE_OPS[this.peek().type]
    if (op !== undefined) {
      this.advance()
      const right = this.parsePrimary()
      return { kind: "Binary", op, left, right }
    }
    return left
  }

  parsePrimary(): Expr {
    const t = this.peek()
    if (t.type === "Ident") { this.advance(); return { kind: "Column", name: t.text } }
    if (t.type === "Number") { this.advance(); return { kind: "Number", value: Number(t.text) } }
    if (t.type === "String") { this.advance(); return { kind: "String", value: t.text } }
    if (t.type === "LParen") {
      this.advance()
      const inner = this.parseExpr()
      this.expect("RParen", "a closing )")
      return inner
    }
    throw new ParseError(`Expected a value but found "${t.text || "end of input"}"`, t)
  }

  parseSelect(): SelectStatement {
    this.expect("Select", "SELECT")
    const columns = this.parseColumns()
    this.expect("From", "FROM")
    const from = this.expect("Ident", "a table name").text
    let where: Expr | undefined
    if (this.match("Where")) {
      where = this.parseExpr()
    }
    if (!this.check("EOF")) {
      const t = this.peek()
      throw new ParseError(`Unexpected trailing token "${t.text}"`, t)
    }
    return where === undefined
      ? { kind: "Select", columns, from }
      : { kind: "Select", columns, from, where }
  }
}

export function parse(tokens: Token[]): SelectStatement {
  return new Parser(tokens).parseSelect()
}

export function parseExpression(tokens: Token[]): Expr {
  return new Parser(tokens).parseExpr()
}
EOF

$ cat > errors.ts <<'EOF'
import { lex } from "./lex.ts"
import { parse, ParseError } from "./parser.ts"

const queries = [
  "SELECT id users",
  "SELECT FROM users",
  "SELECT * FROM users WHERE (age > 18",
  "SELECT * FROM users extra",
]

for (const sql of queries) {
  try {
    parse(lex(sql))
    console.log(sql + "  ->  ok")
  } catch (err) {
    if (err instanceof ParseError) {
      console.log(`${sql}  ->  ${err.message} (line ${err.token.line}, column ${err.token.column})`)
    } else {
      throw err
    }
  }
}
EOF

$ tsx errors.ts
SELECT id users  ->  Expected FROM but found "users" (line 1, column 11)
SELECT FROM users  ->  Expected a column name but found "FROM" (line 1, column 8)
SELECT * FROM users WHERE (age > 18  ->  Expected a closing ) but found "end of input" (line 1, column 36)
SELECT * FROM users extra  ->  Unexpected trailing token "extra" (line 1, column 21)
```

Each line is the query, an arrow, the message and the position from the token. Each message names what was expected, what was found and exactly where.

- `SELECT id users` is missing its `FROM`, which is caught at column 11, where `users` sits.
- `SELECT FROM users` has no column before `FROM`, so `parseColumns` demanded a name and found the `FROM` keyword at column 8.
- The unclosed `(age > 18` runs to the end. The parser wanted a `)` and hit the end of the input, so the token is the `EOF` at column 36, one past the last character.
- `SELECT * FROM users extra` is a complete statement with a stray `extra`, caught by the guard for trailing tokens at column 21.

The `catch` block in `errors.ts` is what reads the token. Under strict settings, `err` has the type `unknown`, because anything can be thrown. Inside `if (err instanceof ParseError)`, the type narrows to `ParseError`, so `err.token` is known to exist. Anything that is not a `ParseError` is thrown again unchanged, because a real bug should not be swallowed by the code that reports parse errors.

## Fail fast, or recover?

Recovering from errors is the other half of error handling, so be precise about what this parser does. It *fails fast*. The first `ParseError` stops the parse and propagates out. It does not try to skip past the bad token and keep going to report a second error in the same run.

That is the right call for a parser this size. *Error recovery* means skipping ahead to a known boundary, such as the next statement, and continuing, so that one run can report several errors. It earns its keep in a compiler that parses thousands of lines, where running again after each fix is slow. It also risks a cascade of nonsense, because a parser that guesses how to recover often invents errors that are not really there. For a single SQL statement, one precise error in the right place is more useful than three speculative ones. The improvement that you have already made is precision, with the exact token and the exact column, not quantity.

```quiz
id: pe-trailing-guard
question: "Without the guard `if (!this.check(\"EOF\")) throw ...`, what happens to `SELECT * FROM users garbage`?"
options:
  - text: "It returns a tree as if the query were `SELECT * FROM users`, because `parseSelect` returns once it has the clauses and leaves `garbage` unread"
    correct: true
  - "It throws a `ParseError` at `garbage` anyway, because `expect` checks the rest of the input"
  - "It fails to compile, because the parser has no rule for `garbage`"
  - "It loops forever on the trailing token, because `advance` never reaches `EOF`"
explain: "`parseSelect` consumes the clauses and returns as soon as it has them, leaving `garbage` unread. Without the check for the end of the input, the extra token is dropped silently, and the caller gets a tree that does not reflect the whole input. The guard turns that silent truncation into a clear error."
```

## Mistakes

```mistakes
- **Throwing a string or a plain `Error`.** `throw "bad token"` loses the position and cannot be caught by type. A `ParseError` with the token lets callers narrow with `instanceof` and read `token.line` and `token.column`.
- **Keeping only the formatted text.** A message such as `Expected FROM (line 1, column 11)` reads well, but a caller that wants to underline the spot in an editor has to parse the numbers back out of the string. Carry the token as data, whatever the message says.
- **Catching every throw and swallowing it.** A bare `catch {}` around `parse` hides real bugs as if they were parse errors. Check `instanceof ParseError` and throw anything else again.
- **Forgetting the guard for trailing tokens.** Without the check for `EOF`, a query that is only partly valid parses its start and drops the rest silently. That is the worst kind of bug, because it looks like it worked.
- **Reporting the position of the previous token.** Build the error from `peek()`, the token that failed the check, not from the last token that `advance` returned. The failure is where the cursor is now, not where it was.
```

## Practice

```task
id: pe-trailing-guard-task
title: Reject trailing tokens
goal: |
  Work in `~/lab/a-parser`. The setup writes a parser that already has the `ParseError` type and positions, but its `parseSelect` has no guard for the end of the input, so a stray token after a valid statement is ignored. Add the guard. After the optional `WHERE`, if the next token is not `EOF`, throw a `ParseError` that carries that token, with a message that contains `Unexpected trailing token`.

  `run.ts` parses `SELECT * FROM t` and `SELECT * FROM t extra` and prints `ok` or the error message for each. The first check runs `tsx run.ts` and expects `ok` and then `Unexpected trailing token "extra"`. The second prints `ok` when `parser.ts` contains `check("EOF")`.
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
      // TODO: reject trailing tokens here
      return where === undefined ? { kind: "Select", columns, from } : { kind: "Select", columns, from, where }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
  cat > run.ts <<'EOF'
  import { lex } from "./lex.ts"
  import { parse, ParseError } from "./parser.ts"
  function tryParse(sql: string): string {
    try { parse(lex(sql)); return "ok" }
    catch (e) { return e instanceof ParseError ? e.message : "other" }
  }
  console.log(tryParse("SELECT * FROM t"))
  console.log(tryParse("SELECT * FROM t extra"))
  EOF
hints:
  - 'Put the guard right before the `return`, after the optional `WHERE`.'
  - 'Guard: `if (!this.check("EOF")) { const t = this.peek(); throw new ParseError(`Unexpected trailing token "${t.text}"`, t) }`.'
  - 'The valid query still prints `ok`, and the one with `extra` prints the message for the trailing token.'
checks:
  - name: Valid parses stay ok and trailing junk is rejected
    run: 'cd /home/learner/lab/a-parser && tsx run.ts'
    expect: |
      ok
      Unexpected trailing token "extra"
  - name: parseSelect checks for EOF before returning
    run: 'cd /home/learner/lab/a-parser && grep -q ''check("EOF")'' parser.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-parser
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
      if (!this.check("EOF")) {
        const t = this.peek()
        throw new ParseError(`Unexpected trailing token "${t.text}"`, t)
      }
      return where === undefined ? { kind: "Select", columns, from } : { kind: "Select", columns, from, where }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
  tsx run.ts
```
