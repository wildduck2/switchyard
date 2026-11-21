---
id: statements-and-clauses
title: "Statements and clauses"
summary: "With the expression parser in place, the `SELECT` rule becomes short. Parse the columns, demand `FROM` and a table and, only if the keyword is there, parse a `WHERE` expression. This lesson assembles the whole `parseSelect`, handles the optional clause so that an absent `WHERE` leaves no `where` key on the node at all, proves the difference between an absent key and a key that holds `undefined` and reads back the complete tree for a real query."
minutes: 25
objectives:
  - "Assemble `parseSelect` from the columns, the table and the optional `WHERE`"
  - "Handle the optional `WHERE` clause with `match` and a guarded build"
  - "Keep the `where` key absent, not `undefined`, when there is no clause"
  - "Keep the `Parser` class private behind the exported functions"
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
    note: "The compiler option that makes `where?: Expr` and `where: undefined` truly different, and the background for why this lesson keeps the key absent instead of setting it to `undefined`."
  - title: "MDN: Conditional (ternary) operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Conditional_operator
    kind: reference
    note: "The ternary that builds the node with or without the `where` key. A refresher on its two branches and when each one is evaluated."
---

## The whole statement

The `select` rule drives everything else, `"SELECT" columns "FROM" Ident ( "WHERE" expr )?`. All the pieces are built now. `parseColumns` comes from the lesson on recursive descent, and the functions for expressions come from the lesson on precedence. So `parseSelect` calls them in order and adds the one new piece, the optional `WHERE`.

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

The required parts read as a direct transcription of the rule. `expect` the `SELECT` keyword, call `parseColumns` for the list of columns, `expect` the `FROM` keyword and `expect` an identifier for the table, taking its `.text`. The only judgment is the optional clause, and `match` is exactly the tool for an optional token. `this.match("Where")` consumes the `WHERE` keyword and returns `true` if it was there, and `false` if it was not. Only on `true` does the parser go on to `parseExpr`, which consumes the whole condition and returns its tree.

Rewrite `parser.ts` with this `parseSelect`. Everything else in the file is the same as in the last lesson.

```console runnable
$ mkdir -p ~/lab/a-parser

$ cd ~/lab/a-parser

$ cat > parser.ts <<'EOF'
import type { Token, TokenType } from "./tokens.ts"
import type { SelectStatement, Column, Expr, BinaryOp } from "./ast.ts"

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
    throw new Error(`Expected ${what} but found "${t.text || "end of input"}"`)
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
    throw new Error(`Expected a value but found "${t.text || "end of input"}"`)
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
```

These commands print nothing.

## Reading the full tree

With every clause wired up, a complete query parses from end to end. `SELECT id, name FROM users WHERE age >= 18` has named columns, a table and a condition.

```console runnable
$ cat > demo.ts <<'EOF'
import { lex } from "./lex.ts"
import { parse } from "./parser.ts"

console.log(JSON.stringify(parse(lex("SELECT id, name FROM users WHERE age >= 18")), null, 2))
EOF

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

Every grammar rule left its mark. `columns` is the array of two `Named` nodes, `from` is the table as a string, and `where` is the tree of the comparison that the functions for expressions built, a `Binary` node with the op `>=`, the column `age` on the left and the number `18` on the right.

## Absent, not undefined

The return of `parseSelect` is a ternary, and it is deliberate. The AST types `where` as optional, `where?: Expr`, which means that a `SelectStatement` may leave the key out entirely. A node with no `where` key and a node whose `where` key holds `undefined` are different values, and the clean way to say that there is no clause is the missing key.

Writing `return { kind: "Select", columns, from, where }` without the ternary would give a query with no `WHERE` a node with `where: undefined`, a key that is present but empty. The ternary builds the node one way or the other, so a query with no condition produces a tree with no `where`.

Printing the tree as JSON cannot show the difference, because `JSON.stringify` leaves out every key whose value is `undefined`. The `in` operator can, because it asks whether the key exists at all. This program parses `SELECT * FROM users`, prints the tree and then asks.

```console runnable
$ cat > small.ts <<'EOF'
import { lex } from "./lex.ts"
import { parse } from "./parser.ts"

const stmt = parse(lex("SELECT * FROM users"))
console.log(JSON.stringify(stmt, null, 2))
console.log("where" in stmt)
EOF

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
false
```

The tree has a single `Star` column, the table and no `where`, and `"where" in stmt` prints `false`, because `parseSelect` never put the key on the node. Now build the other form by hand, a node whose `where` key holds `undefined`.

```console runnable
$ cat > loose.ts <<'EOF'
import type { SelectStatement } from "./ast.ts"

const stmt: SelectStatement = { kind: "Select", columns: [{ kind: "Star" }], from: "users", where: undefined }
console.log("where" in stmt)
console.log(stmt)
EOF

$ tsc --noEmit loose.ts && echo "type-checks"
type-checks

$ tsx loose.ts
true
{
  kind: 'Select',
  columns: [ { kind: 'Star' } ],
  from: 'users',
  where: undefined
}
```

By default, `tsc` accepts it, because an optional key also accepts `undefined`. At runtime the key is there. `"where" in stmt` is `true`, and `console.log`, which prints objects in its own format instead of JSON, shows `where: undefined`. Code that walks the tree with `in`, or with `Object.keys`, sees a clause that is not there.

The compiler option `exactOptionalPropertyTypes` closes that gap. With it, `where?: Expr` means that the key is either absent or a real `Expr`, never `undefined`.

```console runnable
$ tsc --noEmit --exactOptionalPropertyTypes loose.ts
loose.ts(3,7): error TS2375: Type '{ kind: "Select"; columns: { kind: "Star"; }[]; from: string; where: undefined; }' is not assignable to type 'SelectStatement' with 'exactOptionalPropertyTypes: true'. Consider adding 'undefined' to the types of the target's properties.
  Types of property 'where' are incompatible.
    Type 'undefined' is not assignable to type 'Expr'.
```

TS2375 points at line 3, column 7, the name `stmt`. The two indented lines narrow it down to the property `where`, whose `undefined` is not an `Expr`. The ternary in `parseSelect` type-checks under this option too, because neither of its branches ever writes `where: undefined`.

```quiz
id: sac-optional-clause
question: "Why is the `WHERE` clause parsed with `if (this.match(\"Where\"))` instead of `this.expect(\"Where\", ...)`?"
options:
  - text: "The parser consumes `WHERE` only when it is there, because the clause is optional in the grammar and `expect` would throw on every query that has no condition"
    correct: true
  - "`match` is faster than `expect`, because it does not build an error message"
  - "`expect` cannot consume keyword tokens, because it only accepts identifiers"
  - "`match` also parses the expression after `WHERE`, because it calls `parseExpr` itself"
explain: "The grammar marks `( \"WHERE\" expr )?` as optional. `match` tests and consumes, and returns whether the keyword was there, which is exactly how you parse an optional clause. `expect` demands the token and throws when it is missing, so it would reject `SELECT * FROM users`."
```

## The public surface

The `Parser` class is a detail of the implementation. Callers should hand over tokens and get a tree back, and never touch `pos` or `peek`. The class is not exported. The module exports two thin functions instead, `parse` for a whole statement, which has been the entry point since the lesson on recursive descent, and `parseExpression` for a condition on its own, from the last lesson.

```ts
export function parse(tokens: Token[]): SelectStatement {
  return new Parser(tokens).parseSelect()
}
```

This is the idea of a boundary from [[design-and-composition]]. The exported functions are the contract, and the cursor, the helpers and the methods for each rule stay private behind them. A caller writes `parse(lex(sql))` and depends only on the `SelectStatement` that comes back. That is what the next module, [[evaluating-the-ast]], needs when it walks this tree to run the query.

```quiz
id: sac-why-export-parse
question: "The module exports `parse` but not the `Parser` class. What does that boundary buy you?"
options:
  - text: "The cursor and the methods for each rule can change freely without breaking anyone, because callers depend only on `parse(tokens): SelectStatement`"
    correct: true
  - "Parsing runs faster, because a private class is optimized at runtime"
  - "Nothing else is possible, because classes cannot be exported in TypeScript"
  - "The parser cannot recurse, because a private class has no access to itself"
explain: "Exporting only the functions keeps the public surface to a function and its return type. The insides of `Parser`, such as its field names, its helper methods and how `pos` advances, are free to change, because nothing outside the module can refer to them. That is the principle of a module boundary applied to the parser."
```

## Mistakes

```mistakes
- **Setting `where` without the ternary.** `{ ..., where }` when `where` is `undefined` puts an empty key on the node. `"where" in stmt` is `true`, `console.log` shows `where: undefined` and `exactOptionalPropertyTypes` rejects it with TS2375. Build the node without the key when there is no clause.
- **Trusting JSON to show a missing key.** `JSON.stringify` drops keys whose value is `undefined`, so a node with `where: undefined` and a node with no `where` print the same JSON. Check with `in` when the difference matters.
- **Using `expect` for the optional `WHERE`.** That throws on every query without a condition. Optional clauses use `match`, and required tokens use `expect`.
- **Exporting the `Parser` class.** Once callers reach into `pos` or call `parseColumns` directly, you can never refactor the cursor. Keep the class private and export only the entry points.
- **Parsing the condition before checking for `WHERE`.** Call `parseExpr` only inside `if (this.match("Where"))`. Calling it every time tries to parse an expression out of `EOF`, and `parsePrimary` throws `Expected a value but found "end of input"` on a valid query with no clause.
- **Forgetting that a complete parse should consume all the input.** `parseSelect` as written stops after the clauses, so it does not yet reject trailing tokens, as in `SELECT * FROM users garbage`. The next lesson adds that guard, along with real error reporting.
```

## Practice

```task
id: sac-optional-where
title: Wire up the optional WHERE clause
goal: |
  Work in `~/lab/a-parser`. The setup writes a parser whose `parseSelect` parses the columns, `FROM` and the table, but ignores any `WHERE` and never sets `where`. Fix `parseSelect`, so that when a `WHERE` keyword follows the table, it parses the condition with `parseExpr` and puts it on the node. When there is no `WHERE`, the node must have no `where` key.

  `run.ts` parses `SELECT * FROM t WHERE a = 1` and `SELECT * FROM t` and prints the `kind` of each `where`, or `none` when there is none. The first check runs `tsx run.ts` and expects `Binary` and then `none`. The second prints `ok` when `parser.ts` contains `match("Where")`.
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
  - 'Return the node with the key only when `where` is set, with a ternary on `where === undefined`.'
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
