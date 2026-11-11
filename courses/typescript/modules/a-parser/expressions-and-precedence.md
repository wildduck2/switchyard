---
id: expressions-and-precedence
title: "Expressions and precedence"
summary: "`a = 1 AND b = 2 OR c = 3` has exactly one correct tree, because `AND` binds tighter than `OR` — and a recursive-descent parser gets that right not with a precedence table but with the shape of its functions: one function per precedence level, each calling the next-tighter one. This lesson writes the four expression rules as nested functions, shows how a `while` loop folds a run of the same operator into a left-leaning tree, lets parentheses reset precedence by looping back to the top, and proves the grouping with real parsed trees."
minutes: 28
objectives:
  - "Explain how one-function-per-level encodes operator precedence"
  - "Write `parseOr`, `parseAnd`, `parseCompare`, and `parsePrimary`"
  - "Fold a run of one operator into a left-associative tree with a `while` loop"
  - "Handle parentheses by looping back to the top of the expression grammar"
  - "Confirm precedence and grouping by reading the parsed tree"
sources:
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
  - title: "Operator precedence"
    url: https://en.wikipedia.org/wiki/Order_of_operations
  - title: "MDN: Operator precedence"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Operator_precedence
resources:
  - title: "Associativity of operators"
    url: https://en.wikipedia.org/wiki/Operator_associativity
    kind: reference
    note: "Why the `while`-loop fold produces a left-associative tree, and what right-associative would look like instead. Background for the grouping this lesson builds."
  - title: "Crafting Interpreters: a (small) grammar for expressions"
    url: https://craftinginterpreters.com/representing-code.html#a-grammar-for-lox-expressions
    kind: docs
    note: "The layered-grammar idea applied to a fuller expression language, with more precedence levels than this SQL subset has."
---

## Precedence is a shape, not a table

`a = 1 AND b = 2 OR c = 3` can be read two ways. Either the `AND` groups first — `(a = 1 AND b = 2) OR (c = 3)` — or the `OR` does. SQL, like most languages, says `AND` binds tighter than `OR`, so the first reading is the right one, and a parser must build the tree that matches it. The condition's meaning depends on getting this right: grouped as `AND`-first it is true when `a=1 AND b=2`, or when `c=3`; grouped the other way it would mean something else entirely.

A recursive-descent parser encodes precedence in the **structure of its functions**, not in a lookup table. The grammar already has the levels:

```text
expr    := orExpr
orExpr  := andExpr ( "OR" andExpr )*
andExpr := compare ( "AND" compare )*
compare := primary ( ( "=" | "!=" | "<" | ">" | "<=" | ">=" ) primary )?
primary := Ident | Number | String | "(" expr ")"
```

Each rule is built from the next one down. `orExpr` is made of `andExpr`s; `andExpr` of `compare`s; `compare` of `primary`s. The looser an operator binds, the higher up it sits. Turn each rule into a function and that ordering becomes the call order: `parseOr` calls `parseAnd`, which calls `parseCompare`, which calls `parsePrimary`. Because `parseOr` hands off to `parseAnd` **before** it looks for an `OR`, every `AND` in reach is already folded into a single node by the time `OR` gets to combine anything. Precedence falls out of which function calls which.

## The four functions

An expression starts at the top:

```ts
parseExpr(): Expr {
  return this.parseOr()
}
```

`parseOr` parses one `andExpr`, then folds any `OR`s that follow:

```ts
parseOr(): Expr {
  let left = this.parseAnd()
  while (this.match("Or")) {
    const right = this.parseAnd()
    left = { kind: "Binary", op: "OR", left, right }
  }
  return left
}
```

`parseAnd` is the same shape, one level tighter — `compare`s joined by `AND`:

```ts
parseAnd(): Expr {
  let left = this.parseCompare()
  while (this.match("And")) {
    const right = this.parseCompare()
    left = { kind: "Binary", op: "AND", left, right }
  }
  return left
}
```

`parseCompare` parses a `primary`, then **optionally** one comparison operator and a second `primary` — comparisons do not chain in this grammar, so it is an `if`, not a `while`:

```ts
const COMPARE_OPS: Partial<Record<TokenType, BinaryOp>> = {
  Eq: "=", NotEq: "!=", Lt: "<", Gt: ">", LtEq: "<=", GtEq: ">=",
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
```

The `COMPARE_OPS` table maps the six comparison token types to their `BinaryOp` symbol, so one lookup covers all six operators. If the next token is not a comparison, `parseCompare` just returns the bare `primary` — a `WHERE` clause can be a single column with no comparison at all.

`parsePrimary` is the bottom: a leaf, or a parenthesised expression that climbs back to the top.

```ts
parsePrimary(): Expr {
  const t = this.peek()
  if (t.type === "Ident")  { this.advance(); return { kind: "Column", name: t.text } }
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
```

## How the fold builds the tree

The `while` loop in `parseOr` and `parseAnd` is what makes a run of one operator **left-associative** — grouping from the left. Walk `a AND b AND c`. `left` starts as `a`. First iteration: match `AND`, parse `b`, and `left` becomes `Binary(AND, a, b)`. Second iteration: match `AND`, parse `c`, and `left` becomes `Binary(AND, Binary(AND, a, b), c)`. The earlier operands sink deeper into the tree; the whole run leans left. Each turn of the loop wraps the entire result so far as the `left` of a new node, which is precisely left-associativity.

```quiz
id: eap-call-order
question: "Why does `AND` end up binding tighter than `OR`, given the function bodies above?"
options:
  - text: "`parseOr` calls `parseAnd` for each operand before it looks for an `OR`, so every `AND` is already folded into a node before `OR` combines anything"
    correct: true
  - "Because `AND` is checked with `while` and `OR` with `if`"
  - "Because the `COMPARE_OPS` table lists `AND` first"
  - "Because `parseAnd` is defined earlier in the file than `parseOr`"
explain: "Precedence comes from the call order. `parseOr` delegates each of its operands to `parseAnd`, which greedily consumes a whole run of `AND`s and returns a single node. Only then does `parseOr` see the `OR` and join those already-built nodes. The tighter level runs first, so it binds tighter."
```

## Reading the grouping

The proof is in the tree. This helper renders an `Expr` as a parenthesised prefix form — `(op left right)` — so the grouping is visible at a glance:

```ts
export function show(e: Expr): string {
  switch (e.kind) {
    case "Binary": return `(${e.op} ${show(e.left)} ${show(e.right)})`
    case "Column": return e.name
    case "Number": return String(e.value)
    case "String": return `'${e.value}'`
  }
}
```

Parse three conditions and show each one's tree:

```console runnable
$ cd ~/lab/a-parser

$ tsx prec.ts
a = 1 AND b = 2 OR c = 3  =>  (OR (AND (= a 1) (= b 2)) (= c 3))
a = 1 OR b = 2 AND c = 3  =>  (OR (= a 1) (AND (= b 2) (= c 3)))
(a = 1 OR b = 2) AND c = 3  =>  (AND (OR (= a 1) (= b 2)) (= c 3))
```

Read all three. In the first, `OR` is at the root with the `AND` tucked under its left — `AND` bound first, exactly as precedence demands. The second puts the `AND` under `OR`'s right instead, because the `AND` is on the right-hand side of the input, but `OR` is still the root. The third shows parentheses overriding the default: wrapping `a = 1 OR b = 2` forces the `OR` to the bottom, so now `AND` is the root. The parentheses did their work by sending `parsePrimary` back up to `parseExpr`, which parsed the whole `OR` before the surrounding `AND` ever saw it.

```quiz
id: eap-paren-mechanism
question: "In `parsePrimary`, a `(` leads to `const inner = this.parseExpr()`. Why call `parseExpr` — the very top rule — from the very bottom rule?"
options:
  - text: "Inside parentheses, precedence resets: a fully general expression may appear, so the parser climbs back to the top and parses it, then `expect`s the closing `)`"
    correct: true
  - "To make the parser recursive enough to compile"
  - "Because `parsePrimary` cannot return a `Binary` node otherwise, and this is a workaround"
  - "To skip the comparison level, which parentheses are not allowed to contain"
explain: "Parentheses mean 'parse a whole expression in here, regardless of the surrounding precedence'. So `parsePrimary` loops back to `parseExpr`, the top of the grammar, parses the inner expression at full generality, and consumes the closing `)`. That upward call is what lets parentheses override the default grouping."
```

## Mistakes

```mistakes
- **Ordering the levels the wrong way.** If `parseAnd` calls `parseOr` instead of the reverse, `OR` binds tighter than `AND` — the opposite of SQL. The looser operator's function must be higher up and call the tighter one.
- **Using `if` where you need `while`.** An `if` instead of a `while` in `parseOr` parses only a single `OR` and leaves the rest of the input unconsumed. A run of the same operator needs the loop to fold them all.
- **Folding into the wrong side.** Writing `left = { ..., left: right, right: left }` or reassigning `right` instead of `left` produces a right-leaning or scrambled tree. The accumulated result is always the new node's `left`.
- **Forgetting the closing paren.** Opening a parenthesis with `match("LParen")` but never calling `expect("RParen", ...)` lets `(a = 1` parse as if it were closed, swallowing the rest of the input. The `expect` is what catches the unbalanced case.
- **Chaining comparisons by accident.** `a < b < c` is not valid in this grammar; `parseCompare` uses an `if`, not a `while`, so it takes at most one operator. A `while` there would wrongly accept `a < b < c`.
```

## Practice

```task
id: eap-parentheses
title: Make parentheses reset precedence
goal: |
  Work in `~/lab/a-parser`. The setup provides the parser with the full expression hierarchy except that `parsePrimary` does not handle `(` — it throws on a parenthesis. Add the parenthesis case to `parsePrimary`: on a `LParen`, consume it, parse a full expression with `parseExpr`, and `expect` the closing `RParen`, returning the inner expression.

  Then `tsx run.ts` (provided) parses `SELECT * FROM t WHERE (a = 1 OR b = 2) AND c = 3` and prints the root operator, which must be `AND`.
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
      throw new Error(`Expected a value but found "${t.text || "end of input"}"`)
    }
    parseSelect(): SelectStatement {
      this.expect("Select", "SELECT")
      const columns = this.parseColumns()
      this.expect("From", "FROM")
      const from = this.expect("Ident", "a table name").text
      let where: Expr | undefined
      if (this.match("Where")) where = this.parseExpr()
      return where === undefined ? { kind: "Select", columns, from } : { kind: "Select", columns, from, where }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
  cat > run.ts <<'EOF'
  import { lex } from "./lex.ts"
  import { parse } from "./parser.ts"
  const stmt = parse(lex("SELECT * FROM t WHERE (a = 1 OR b = 2) AND c = 3"))
  console.log(stmt.where && stmt.where.kind === "Binary" ? stmt.where.op : "none")
  EOF
hints:
  - 'Add a branch to `parsePrimary`: `if (t.type === "LParen") { ... }`.'
  - 'Inside it: `this.advance()`, then `const inner = this.parseExpr()`, then `this.expect("RParen", "a closing )")`, then `return inner`.'
  - 'Because the parentheses wrap the `OR`, the root operator the program prints should be `AND`.'
checks:
  - name: The parenthesised query has AND at the root
    run: 'cd /home/learner/lab/a-parser && tsx run.ts'
    expect: AND
  - name: parsePrimary now handles LParen
    run: 'cd /home/learner/lab/a-parser && grep -q "LParen" parser.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-parser
  # replace parsePrimary with a version that handles parentheses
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
      if (this.match("Where")) where = this.parseExpr()
      return where === undefined ? { kind: "Select", columns, from } : { kind: "Select", columns, from, where }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
  tsx run.ts
```
