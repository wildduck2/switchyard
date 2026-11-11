---
id: parse-errors
title: "Parse errors"
summary: "A parser that throws `Expected token` with no idea where is almost useless; a parser that says `Expected FROM but found \"users\" (line 1, column 11)` points you straight at the mistake. This lesson gives the parser a real `ParseError` type that carries the offending token, routes every failure through `expect` so the position comes for free, adds the guard that rejects trailing junk after a valid statement, and is honest about what 'recovery' means for a parser this size."
minutes: 26
objectives:
  - "Define a `ParseError` that carries the token where parsing failed"
  - "Report the line and column by attaching the offending token"
  - "Throw a precise message from `expect` for every required token"
  - "Reject trailing tokens after an otherwise complete statement"
  - "Explain fail-fast versus error recovery, and which this parser uses"
sources:
  - title: "Crafting Interpreters: Parsing Expressions — Syntax Errors"
    url: https://craftinginterpreters.com/parsing-expressions.html#syntax-errors
  - title: "MDN: Error and custom error types"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error
  - title: "TypeScript Handbook: Classes (extends)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#extends-clauses
resources:
  - title: "MDN: instanceof"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/instanceof
    kind: reference
    note: "How a caller tells a `ParseError` from any other thrown value before reading its token. The basis for the catch blocks in this lesson."
  - title: "Error recovery in parsing"
    url: https://craftinginterpreters.com/parsing-expressions.html#synchronizing-a-recursive-descent-parser
    kind: docs
    note: "What a larger parser does to report several errors in one pass — synchronising to a known token and continuing. Context for why this parser stops at the first error instead."
---

## An error needs a place

Up to now every failure was a bare `throw new Error("Expected ...")`. That tells you *what* went wrong but not *where*, and in a query of any length "expected a value" with no location is a riddle. The fix is to attach the token the parser was looking at when it gave up — and every token already carries its position, because the lexer recorded `line` and `column` on each one.

A small subclass of `Error` holds that token:

```ts
import type { Token } from "./tokens.ts"

export class ParseError extends Error {
  token: Token

  constructor(message: string, token: Token) {
    super(message)
    this.name = "ParseError"
    this.token = token
  }
}
```

`ParseError extends Error`, so it is a normal exception — it can be thrown, caught, and has a `message` and a stack. What it adds is the `token` field: the exact token where parsing failed, with its `line`, `column`, and `text`. Setting `this.name = "ParseError"` makes the class show up by that name in a stack trace. A caller that catches one can read `err.token.line` and `err.token.column` and point at the source.

## Every failure flows through `expect`

The parser already funnels its required-token checks through one method, so there is exactly one place to build the error:

```ts
expect(type: TokenType, what: string): Token {
  if (this.check(type)) return this.advance()
  const t = this.peek()
  throw new ParseError(`Expected ${what} but found "${t.text || "end of input"}"`, t)
}
```

When the next token is not the demanded type, `expect` grabs it with `peek` and throws a `ParseError` naming both what it wanted (the human phrase `what`, like `"a table name"`) and what it actually found (`t.text`, or `"end of input"` when the token is `EOF` and has empty text). Crucially it passes `t` as the token, so the position travels with the error. `parsePrimary` throws the same way for a value it cannot start. Because all the required-token logic is centralised, giving errors a position was a change in one method, not twenty.

```quiz
id: pe-why-carry-token
question: "Why does `ParseError` carry the whole `Token` rather than just a line and column number?"
options:
  - text: "The token already holds its line, column, and text, so carrying it gives the caller the position and the offending text together, with nothing to recompute"
    correct: true
  - "Because an `Error` subclass is required to have a `token` field"
  - "To make the error larger so it is easier to find in logs"
  - "Because line and column cannot be stored on an object"
explain: "The token is the single source of truth for where and what: `token.line`, `token.column`, and `token.text` are all on it. Passing the token means the error reporter can show the position and quote the exact text that broke the parse, without the parser pre-formatting anything."
```

## Rejecting trailing junk

There is a gap the clause-parsing left open: `parseSelect` stops once it has the clauses, so `SELECT * FROM users garbage` parses the valid prefix and silently ignores `garbage`. A complete parse should consume **all** the input — anything left over is an error. The check is one line, because the lexer put an `EOF` token at the end: after the statement, the next token must be `EOF`.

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

If the cursor is not sitting on `EOF` after the clauses, there is input the grammar did not account for, and `parseSelect` throws rather than returning a tree that quietly dropped part of the query.

## The errors in practice

Four broken queries, each caught and printed with its message and position:

```console runnable
$ cd ~/lab/a-parser

$ tsx errors.ts
SELECT id users  ->  Expected FROM but found "users" (line 1, column 11)
SELECT FROM users  ->  Expected a column name but found "FROM" (line 1, column 8)
SELECT * FROM users WHERE (age > 18  ->  Expected a closing ) but found "end of input" (line 1, column 36)
SELECT * FROM users extra  ->  Unexpected trailing token "extra" (line 1, column 21)
```

Each message names what was expected, what was found, and exactly where. `SELECT id users` is missing its `FROM`, caught at column 11 where `users` sits. `SELECT FROM users` has no column before `FROM`, so `parseColumns` demanded a name and found the `FROM` keyword at column 8. The unclosed `(age > 18` runs to the end: the parser wanted a `)` and hit `end of input`. And `SELECT * FROM users extra` is a complete statement with a stray `extra` — the trailing-token guard, pointing at column 21. The code that produced these just catches the `ParseError` and reads its token:

```ts
try {
  parse(lex(sql))
} catch (err) {
  if (err instanceof ParseError) {
    console.log(`${err.message} (line ${err.token.line}, column ${err.token.column})`)
  } else {
    throw err
  }
}
```

The `instanceof ParseError` check is what makes the position available: inside that branch the type is narrowed to `ParseError`, so `err.token` is known to exist. Anything that is not a `ParseError` is re-thrown unchanged — a real bug should not be swallowed by the error reporter.

## Fail fast, or recover?

The objective mentions recovering "where sensible," so be precise about what this parser does. It **fails fast**: the first `ParseError` stops the parse and propagates out. It does not try to skip past the bad token and keep going to report a second error in the same run.

That is the right call for a parser this size. Error **recovery** — synchronising to a known boundary like the next statement and continuing so one run can report several errors — earns its keep in a compiler parsing thousands of lines, where re-running after each fix is slow. It also risks cascading nonsense: a parser that guesses how to recover often invents errors that are not really there. For a single SQL statement, one precise, well-located error is more useful than three speculative ones, and "recover where sensible" sensibly means: here, do not. The lever you have already pulled toward good errors is precision — the exact token, the exact column — not quantity.

```quiz
id: pe-trailing-guard
question: "Without the `if (!this.check(\"EOF\")) throw ...` guard, what happens to `SELECT * FROM users garbage`?"
options:
  - text: "It parses the valid prefix and silently ignores `garbage`, returning a tree as if the query were `SELECT * FROM users`"
    correct: true
  - "It throws a `ParseError` at `garbage` anyway"
  - "It fails to compile"
  - "It loops forever on the trailing token"
explain: "`parseSelect` consumes the clauses and returns as soon as it has them, leaving `garbage` unread. Without the end-of-input check the extra token is silently dropped and the caller gets a tree that does not reflect the whole input. The guard turns that silent truncation into a clear error."
```

## Mistakes

```mistakes
- **Throwing a string or a plain `Error`.** `throw "bad token"` loses the position and cannot be caught by type. A `ParseError` subclass with the token lets callers narrow with `instanceof` and read `token.line`/`token.column`.
- **Formatting the position inside the parser.** Baking `(line 1, column 11)` into the message means every caller gets the parser's formatting. Carry the token and let the reporter decide how to show it — a terminal and an editor want different things.
- **Catching every throw and swallowing it.** A bare `catch {}` around `parse` hides real bugs as if they were parse errors. Check `instanceof ParseError` and re-throw anything else.
- **Forgetting the trailing-token guard.** Without the `EOF` check a half-valid query parses its prefix and drops the rest silently — the worst kind of bug, because it looks like it worked.
- **Reporting the previous token's position.** Build the error from `peek()`, the token that failed the check — not from the last token `advance` returned. The failure is where the cursor is now, not where it was.
```

## Practice

```task
id: pe-trailing-guard-task
title: Reject trailing tokens
goal: |
  Work in `~/lab/a-parser`. The setup provides a parser that already has a `ParseError` type and positions, but `parseSelect` has no end-of-input guard, so a stray token after a valid statement is ignored. Add the guard: after the optional `WHERE`, if the next token is not `EOF`, throw a `ParseError` whose message contains `Unexpected trailing token` and which carries that token.

  `tsx run.ts` (provided) parses two queries and prints one line each: `ok` for `SELECT * FROM t`, and the error message for `SELECT * FROM t extra`.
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
  - 'Put the guard just before the `return`, after the optional `WHERE`.'
  - 'Guard: `if (!this.check("EOF")) { const t = this.peek(); throw new ParseError(`Unexpected trailing token "${t.text}"`, t) }`.'
  - 'The valid query still prints `ok`; the one with `extra` prints the trailing-token message.'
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
