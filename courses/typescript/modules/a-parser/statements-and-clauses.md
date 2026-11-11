---
id: statements-and-clauses
title: "Statements and clauses"
summary: "With the expression parser in place, the `SELECT` rule becomes short: parse the columns, demand `FROM` and a table, and — only if the keyword is there — parse a `WHERE` expression. This lesson assembles the whole `parseSelect`, handles the optional clause so an absent `WHERE` leaves no `where` key on the node at all, exposes a clean top-level `parse(tokens)` as the module's public surface, and reads back the complete tree for a real query."
minutes: 25
objectives:
  - "Assemble `parseSelect` from the column, table, and optional `WHERE` pieces"
  - "Handle the optional `WHERE` clause with `match` and a guarded build"
  - "Keep the `where` key absent, not `undefined`, when there is no clause"
  - "Expose a top-level `parse(tokens): SelectStatement` that hides the cursor"
  - "Read the full AST for a `SELECT` with every clause present"
sources:
  - title: "PostgreSQL: SELECT syntax"
    url: https://www.postgresql.org/docs/current/sql-select.html
  - title: "TypeScript Handbook: Optional Properties"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#optional-properties
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
resources:
  - title: "TypeScript: exactOptionalPropertyTypes"
    url: https://www.typescriptlang.org/tsconfig/#exactOptionalPropertyTypes
    kind: reference
    note: "The compiler option that makes `where?: Expr` and `where: undefined` genuinely different. Background for why this lesson keeps the key absent rather than setting it to undefined."
  - title: "MDN: Conditional (ternary) operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Conditional_operator
    kind: reference
    note: "The ternary used to build the node with or without the `where` key. A refresher on its two branches and when each is evaluated."
---

## The whole statement

The `select` rule drives everything else: `"SELECT" columns "FROM" Ident ( "WHERE" expr )?`. The pieces are all built now — `parseColumns` from the recursive-descent lesson, the expression functions from the precedence lesson — so `parseSelect` just calls them in order and adds the one new piece, the optional `WHERE`:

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
  return where === undefined
    ? { kind: "Select", columns, from }
    : { kind: "Select", columns, from, where }
}
```

The required parts read as a direct transcription of the rule: `expect` the `SELECT` keyword, `parseColumns` for the column list, `expect` the `FROM` keyword, `expect` an identifier for the table and take its `.text`. The only judgement is the optional clause, and `match` is exactly the tool for an optional token: `match("Where")` consumes the `WHERE` keyword and returns `true` if it was there, `false` if not. Only on `true` does the parser go on to `parseExpr`, which consumes the whole condition tree.

## Absent, not undefined

The return is a ternary, and it is deliberate. The AST types the `where` as optional — `where?: Expr` — which means a `SelectStatement` may **omit** the key entirely. There is a real difference between a node with no `where` key and a node whose `where` key holds `undefined`, and the clean representation of "no clause" is the missing key.

```ts
let where: Expr | undefined
if (this.match("Where")) {
  where = this.parseExpr()
}
return where === undefined
  ? { kind: "Select", columns, from }       // no where key at all
  : { kind: "Select", columns, from, where } // where key present
```

If instead you wrote `return { kind: "Select", columns, from, where }` unconditionally, a `WHERE`-less query would carry `where: undefined` — a key that is present but empty. Under the `exactOptionalPropertyTypes` compiler option that is even a type error, because `where?: Expr` promises the key is either absent or a real `Expr`, never literally `undefined`. The ternary builds the node both ways and keeps the output honest: a query with no condition produces a tree with no `where`. You can see the difference when the tree is printed — the key simply is not there.

```quiz
id: sac-optional-clause
question: "Why is the `WHERE` clause parsed with `if (this.match(\"Where\"))` rather than `this.expect(\"Where\", ...)`?"
options:
  - text: "`WHERE` is optional in the grammar, so the parser consumes it only if present; `expect` would throw on every query that has no condition"
    correct: true
  - "`match` is faster than `expect`"
  - "`expect` cannot consume keyword tokens"
  - "`match` also parses the expression after `WHERE` automatically"
explain: "The grammar marks `( \"WHERE\" expr )?` optional. `match` tests-and-consumes, returning whether the keyword was there, which is exactly how you parse an optional clause. `expect` demands the token and throws if it is missing, so it would reject `SELECT * FROM users`."
```

## A public parse function

The `Parser` class is an implementation detail — callers should hand over tokens and get a tree, never touch `pos` or `peek`. A thin top-level function is the module's whole public surface:

```ts
export function parse(tokens: Token[]): SelectStatement {
  return new Parser(tokens).parseSelect()
}
```

`Parser` is not exported; `parse` is. This is the boundary idea from [[design-and-composition]]: the one function is the contract, and the cursor, the helpers, and the per-rule methods stay private behind it. A caller writes `parse(lex(sql))` and depends only on `SelectStatement` coming back.

## Reading the full tree

With every clause wired up, a complete query parses end to end. `SELECT id, name FROM users WHERE age >= 18` has named columns, a table, and a condition:

```console runnable
$ cd ~/lab/a-parser

$ tsx demo.ts
{
  "kind": "Select",
  "columns": [
    {
      "kind": "Named",
      "name": "id"
    },
    {
      "kind": "Named",
      "name": "name"
    }
  ],
  "from": "users",
  "where": {
    "kind": "Binary",
    "op": ">=",
    "left": {
      "kind": "Column",
      "name": "age"
    },
    "right": {
      "kind": "Number",
      "value": 18
    }
  }
}
```

Every grammar rule left its mark: `columns` is the two-element array, `from` is the table string, and `where` is the comparison tree the expression functions built. Now drop the condition — `SELECT * FROM users` — and the `where` key vanishes rather than showing up as `undefined`:

```console runnable
$ tsx small.ts
{
  "kind": "Select",
  "columns": [
    {
      "kind": "Star"
    }
  ],
  "from": "users"
}
```

A single `Star` column, the table, and no `where` at all. The tree says exactly what the query said and nothing more — which is what the next module, [[evaluating-the-ast]], needs when it walks this tree to run the query.

```quiz
id: sac-why-export-parse
question: "The module exports `parse` but not the `Parser` class. What does that boundary buy you?"
options:
  - text: "Callers depend only on `parse(tokens): SelectStatement`, so the cursor and per-rule methods can change freely without breaking anyone"
    correct: true
  - "It makes parsing faster at runtime"
  - "It is required; classes cannot be exported in TypeScript"
  - "It prevents the parser from being recursive"
explain: "Exporting only `parse` keeps the public surface to one function and one return type. The `Parser` internals — field names, helper methods, how `pos` advances — are free to change because nothing outside the module can reference them. That is the module-boundary principle applied to the parser."
```

## Mistakes

```mistakes
- **Setting `where` to `undefined` unconditionally.** `{ ..., where }` when `where` is `undefined` puts an empty key on the node, which prints as `"where": undefined`-shaped noise and is a type error under `exactOptionalPropertyTypes`. Build the node without the key when there is no clause.
- **Using `expect` for the optional `WHERE`.** That throws on every query without a condition. Optional clauses use `match`; required tokens use `expect`.
- **Exporting the `Parser` class.** Once callers reach into `pos` or call `parseColumns` directly, you can never refactor the cursor. Keep the class private and export only `parse`.
- **Parsing the condition before checking for `WHERE`.** Call `parseExpr` only inside the `if (match("Where"))`. Calling it unconditionally tries to parse an expression out of `EOF` and throws on a perfectly valid clause-less query.
- **Forgetting that a complete parse should consume all input.** `parseSelect` as written stops after the clauses; it does not yet reject trailing tokens like `SELECT * FROM users garbage`. The next lesson adds that guard along with real error reporting.
```

## Practice

```task
id: sac-optional-where
title: Wire up the optional WHERE clause
goal: |
  Work in `~/lab/a-parser`. The setup provides a parser whose `parseSelect` parses the columns, `FROM`, and table but **ignores** any `WHERE` — it never sets `where`. Fix `parseSelect` so that when a `WHERE` keyword follows the table, it parses the condition with `parseExpr` and includes it on the node; when there is no `WHERE`, the node must have no `where` key.

  `tsx run.ts` (provided) parses two queries and prints one line each: the `where` kind for `SELECT * FROM t WHERE a = 1` (must be `Binary`) and the word `none` for `SELECT * FROM t`.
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
      throw new Error(`Expected ${what} but found "${this.peek().text || "end of input"}"`)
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
      throw new Error(`Expected a value but found "${t.text || "end of input"}"`)
    }
    parseSelect(): SelectStatement {
      this.expect("Select", "SELECT")
      const columns = this.parseColumns()
      this.expect("From", "FROM")
      const from = this.expect("Ident", "a table name").text
      // BUG: the WHERE clause is never parsed
      return { kind: "Select", columns, from }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
  cat > run.ts <<'EOF'
  import { lex } from "./lex.ts"
  import { parse } from "./parser.ts"
  const a = parse(lex("SELECT * FROM t WHERE a = 1"))
  console.log(a.where ? a.where.kind : "none")
  const b = parse(lex("SELECT * FROM t"))
  console.log(b.where ? b.where.kind : "none")
  EOF
hints:
  - 'Declare `let where: Expr | undefined` before the return.'
  - 'Guard with `if (this.match("Where")) { where = this.parseExpr() }`.'
  - 'Return the node with the key only when `where` is set: a ternary on `where === undefined`.'
checks:
  - name: WHERE is parsed and absent-WHERE stays none
    run: 'cd /home/learner/lab/a-parser && tsx run.ts'
    expect: |
      Binary
      none
  - name: parseSelect now consults the Where keyword
    run: 'cd /home/learner/lab/a-parser && grep -q ''match("Where")'' parser.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-parser
  cat > parser.ts <<'EOF'
  import type { Token, TokenType } from "./tokens.ts"
  import type { SelectStatement, Column, Expr, BinaryOp } from "./ast.ts"
  const COMPARE_OPS: Partial<Record<TokenType, BinaryOp>> = { Eq: "=", NotEq: "!=", Lt: "<", Gt: ">", LtEq: "<=", GtEq: ">=" }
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
      throw new Error(`Expected ${what} but found "${this.peek().text || "end of input"}"`)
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
      throw new Error(`Expected a value but found "${t.text || "end of input"}"`)
    }
    parseSelect(): SelectStatement {
      this.expect("Select", "SELECT")
      const columns = this.parseColumns()
      this.expect("From", "FROM")
      const from = this.expect("Ident", "a table name").text
      let where: Expr | undefined
      if (this.match("Where")) { where = this.parseExpr() }
      return where === undefined
        ? { kind: "Select", columns, from }
        : { kind: "Select", columns, from, where }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
  tsx run.ts
```
