---
id: expressions-and-precedence
title: "Expressions and precedence"
summary: "`a = 1 AND b = 2 OR c = 3` has exactly one correct tree, because `AND` binds tighter than `OR`. A parser built by recursive descent gets that right with the shape of its functions instead of a table of precedence, with one function for each level, and each one calling the next tighter one. This lesson writes the four rules for expressions as functions that call each other, shows how a `while` loop folds a run of the same operator into a tree that leans left, lets parentheses reset precedence by looping back to the top and proves the grouping with trees that the parser really builds."
minutes: 28
objectives:
  - "Explain how one function for each level encodes the precedence of operators"
  - "Write `parseOr`, `parseAnd`, `parseCompare` and `parsePrimary`"
  - "Fold a run of one operator into a left-associative tree with a `while` loop"
  - "Handle parentheses by looping back to the top of the grammar for expressions"
  - "Confirm precedence and grouping by reading the parsed tree"
sources:
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
  - title: "Order of operations"
    url: https://en.wikipedia.org/wiki/Order_of_operations
  - title: "MDN: Operator precedence"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Operator_precedence
resources:
  - title: "Operator associativity"
    url: https://en.wikipedia.org/wiki/Operator_associativity
    kind: reference
    note: "Why the fold with a `while` loop produces a left-associative tree, and what a right-associative tree would look like instead. Background for the grouping that this lesson builds."
  - title: "Crafting Interpreters: A Grammar for Lox expressions"
    url: https://craftinginterpreters.com/representing-code.html#a-grammar-for-lox-expressions
    kind: docs
    note: "The idea of a layered grammar applied to a fuller language of expressions, with more levels of precedence than this subset of SQL has."
---

## Precedence is a shape, not a table

`a = 1 AND b = 2 OR c = 3` can be read in two ways. Either the `AND` groups first, as `(a = 1 AND b = 2) OR c = 3`, or the `OR` does, as `a = 1 AND (b = 2 OR c = 3)`. SQL, like most languages, says that `AND` binds tighter than `OR`, so the first reading is the right one, and a parser must build the tree that matches it. The meaning of the condition depends on it. Grouped with `AND` first, the condition is true when both `a = 1` and `b = 2` hold, or when `c = 3` holds. Grouped the other way, a row with `c = 3` and `a = 2` would fail it.

A parser built by recursive descent encodes precedence in the structure of its functions, not in a lookup table. The grammar already has the levels.

```text
expr    := orExpr
orExpr  := andExpr ( "OR" andExpr )*
andExpr := compare ( "AND" compare )*
compare := primary ( ( "=" | "!=" | "<" | ">" | "<=" | ">=" ) primary )?
primary := Ident | Number | String | "(" expr ")"
```

Each rule is built from the next one down. `orExpr` is made of `andExpr` pieces, `andExpr` of `compare` pieces and `compare` of `primary` pieces. The looser an operator binds, the higher up it sits. Turn each rule into a function, and that ordering becomes the order of calls. `parseOr` calls `parseAnd`, which calls `parseCompare`, which calls `parsePrimary`. `parseOr` hands off to `parseAnd` before it looks for an `OR`, so every `AND` within reach is already folded into a single node by the time that `OR` gets to combine anything. Precedence falls out of which function calls which.

## The four functions

An expression starts at the top.

```ts
  parseExpr(): Expr {
    return this.parseOr()
  }
```

`parseOr` parses one `andExpr`, then folds any `OR` that follows.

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

`parseAnd` has the same shape, one level tighter, with `compare` pieces joined by `AND`.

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

`parseCompare` parses a `primary`, then optionally one comparison operator and a second `primary`. Comparisons do not chain in this grammar, so it is an `if`, not a `while`.

```ts
const COMPARE_OPS: Partial<Record<TokenType, BinaryOp>> = {
  Eq: "=", NotEq: "!=", Lt: "<", Gt: ">", LtEq: "<=", GtEq: ">=",
}
```

```ts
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

The `COMPARE_OPS` table maps the six types of comparison token to their `BinaryOp` symbol, so one lookup covers all six operators. `Partial` makes every key optional, so a token type that is not a comparison, such as `And`, looks up as `undefined`. When the next token is not a comparison, `parseCompare` returns the bare `primary`, because a condition in a `WHERE` clause can be a single column with no comparison at all.

`parsePrimary` is the bottom. It reads a leaf, or an expression in parentheses that climbs back to the top.

```ts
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
```

An identifier becomes a `Column` node, and a number becomes a `Number` node, with `Number(t.text)` turning the text `"18"` into the number `18`. A string becomes a `String` node with the text between the quotes. Anything else is not a value, so it throws.

## Writing the expression parser

Rewrite `parser.ts` in full. It keeps everything from the last lesson and adds `COMPARE_OPS` and the five methods above. It also exports `parseExpression`, a second entry point that parses an expression on its own, because `parseSelect` does not read a `WHERE` clause until the next lesson. It uses the `ast.ts`, `tokens.ts` and `lex.ts` from the last two lessons.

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
    return { kind: "Select", columns, from }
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

These commands print nothing. The second import now brings in `Expr` and `BinaryOp` as well, because the new methods build `Expr` nodes and `COMPARE_OPS` holds `BinaryOp` values.

## How the fold builds the tree

The `while` loop in `parseOr` and `parseAnd` is what makes a run of one operator *left-associative*, which means that it groups from the left. Walk through `a AND b AND c`.

1. `left` starts as `a`.
2. The first pass matches `AND` and parses `b`, and `left` becomes `Binary(AND, a, b)`.
3. The second pass matches `AND` and parses `c`, and `left` becomes `Binary(AND, Binary(AND, a, b), c)`.

The earlier operands sink deeper into the tree, and the whole run leans left. Each pass of the loop wraps the entire result so far as the `left` of a new node, which is exactly left-associativity.

```quiz
id: eap-call-order
question: "Why does `AND` end up binding tighter than `OR`, given the bodies of the functions above?"
options:
  - text: "Every `AND` is folded into a node before `OR` combines anything, because `parseOr` calls `parseAnd` for each operand before it looks for an `OR`"
    correct: true
  - "`AND` is checked with `while` and `OR` with `if`, because tighter operators need a loop"
  - "The `COMPARE_OPS` table lists `AND` first, because the order of the table sets precedence"
  - "`parseAnd` is defined earlier in the file than `parseOr`, because methods run in the order they are written"
explain: "Precedence comes from the order of calls. `parseOr` delegates each of its operands to `parseAnd`, which greedily consumes a whole run of `AND` and returns a single node. Only then does `parseOr` see the `OR` and join the nodes that are already built. The tighter level runs first, so it binds tighter. Both `parseOr` and `parseAnd` use `while`, and `COMPARE_OPS` holds only comparisons."
```

## Reading the grouping

The proof is in the tree. This helper renders an `Expr` in a prefix form with parentheses, `(op left right)`, so that the grouping is visible at a glance. Write it, and a program that parses four conditions and shows the tree of each.

```console runnable
$ cat > show.ts <<'EOF'
import type { Expr } from "./ast.ts"

export function show(e: Expr): string {
  switch (e.kind) {
    case "Binary": return `(${e.op} ${show(e.left)} ${show(e.right)})`
    case "Column": return e.name
    case "Number": return String(e.value)
    case "String": return `'${e.value}'`
  }
}
EOF

$ cat > prec.ts <<'EOF'
import { lex } from "./lex.ts"
import { parseExpression } from "./parser.ts"
import { show } from "./show.ts"

const conditions = [
  "a = 1 AND b = 2 OR c = 3",
  "a = 1 OR b = 2 AND c = 3",
  "(a = 1 OR b = 2) AND c = 3",
  "a AND b AND c",
]

for (const c of conditions) {
  console.log(c + "  =>  " + show(parseExpression(lex(c))))
}
EOF

$ tsx prec.ts
a = 1 AND b = 2 OR c = 3  =>  (OR (AND (= a 1) (= b 2)) (= c 3))
a = 1 OR b = 2 AND c = 3  =>  (OR (= a 1) (AND (= b 2) (= c 3)))
(a = 1 OR b = 2) AND c = 3  =>  (AND (OR (= a 1) (= b 2)) (= c 3))
a AND b AND c  =>  (AND (AND a b) c)
```

`show` switches on `kind`. A `Binary` node prints its operator and both sides, and a leaf prints its name or value, with a string in single quotes. Read the four lines.

- In the first, `OR` is at the root, with the `AND` under its left side. `AND` bound first, exactly as precedence demands.
- The second puts the `AND` under the right side of the `OR` instead, because the `AND` is on the right of the input, but `OR` is still the root.
- The third shows parentheses overriding the default. Wrapping `a = 1 OR b = 2` pushes the `OR` down into the tree, so now `AND` is the root. The parentheses did that by sending `parsePrimary` back up to `parseExpr`, which parsed the whole `OR` before the `AND` around it ever saw it.
- The fourth is the fold from the last section. The first `AND` sits inside the left side of the second, and the bare columns are conditions on their own, because `parseCompare` returned each `primary` unchanged.

```quiz
id: eap-paren-mechanism
question: "In `parsePrimary`, a `(` leads to `const inner = this.parseExpr()`. Why call `parseExpr`, the top rule, from the bottom rule?"
options:
  - text: "The parser climbs back to the top, parses a whole expression and then expects the closing `)`, because precedence resets inside parentheses and any expression may appear there"
    correct: true
  - "To make the parser recursive enough to compile, because TypeScript requires a cycle"
  - "As a workaround, because `parsePrimary` cannot return a `Binary` node otherwise"
  - "To skip the level of comparisons, because parentheses may not contain them"
explain: "Parentheses mean parse a whole expression in here, whatever the precedence around it. So `parsePrimary` loops back to `parseExpr`, the top of the grammar, parses the inner expression in full and consumes the closing `)`. That call upward is what lets parentheses override the default grouping."
```

## Mistakes

```mistakes
- **Ordering the levels the wrong way.** If `parseAnd` calls `parseOr` instead of the reverse, `OR` binds tighter than `AND`, which is the opposite of SQL. The function for the looser operator must be higher up and call the one for the tighter operator.
- **Using `if` where you need `while`.** An `if` instead of a `while` in `parseOr` parses only one `OR` and leaves the rest of the input unconsumed. A run of the same operator needs the loop to fold them all.
- **Folding into the wrong side.** Writing `left = { ..., left: right, right: left }`, or reassigning `right` instead of `left`, produces a tree that leans right or is scrambled. The result so far is always the `left` of the new node.
- **Forgetting the closing parenthesis.** Without the `expect("RParen", ...)`, `(a = 1` parses as if it were closed. In `(a = 1) AND b = 2`, the `)` is never consumed, so the expression stops in front of it and `AND b = 2` is left behind.
- **Chaining comparisons by accident.** `parseCompare` takes at most one operator, so `a < b < c` parses as `(< a b)` and leaves `< c` behind. The guard for trailing tokens in the lesson on parse errors then rejects the query. A `while` in `parseCompare` would accept it, and SQL does not.
```

## Practice

```task
id: eap-parentheses
title: Make parentheses reset precedence
goal: |
  Work in `~/lab/a-parser`. The setup writes the parser with every level of expressions, and a `parseSelect` that reads `WHERE`, but its `parsePrimary` does not handle `(` and throws on a parenthesis. Add the case for parentheses to `parsePrimary`. On an `LParen`, consume it, parse a full expression with `parseExpr`, `expect` the closing `RParen` and return the inner expression.

  `run.ts` parses `SELECT * FROM t WHERE (a = 1 OR b = 2) AND c = 3` and prints the operator at the root. The first check runs `tsx run.ts` and expects `AND`. The second prints `ok` when `parser.ts` contains `LParen`.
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
