---
id: recursive-descent
title: "Recursive descent"
summary: "Recursive descent is the parsing technique where every rule in the grammar becomes one function, and a function calls the functions for the rules it mentions — so the call stack mirrors the shape of the tree being built. This lesson sets up the token cursor the parser reads through, writes the small vocabulary of helpers every rule leans on — `peek`, `advance`, `check`, `match`, `expect` — and uses them to parse the head of a `SELECT`: its columns, the `FROM`, and the table name, returning a real typed node."
minutes: 27
objectives:
  - "Explain recursive descent: one function per grammar rule, calling each other"
  - "Hold parser state as a token array and a position cursor"
  - "Write the cursor helpers `peek`, `advance`, `check`, `match`, and `expect`"
  - "Parse the columns list and the `FROM` clause into AST nodes"
  - "Return a typed `SelectStatement` from the token stream"
sources:
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
  - title: "Recursive descent parser"
    url: https://en.wikipedia.org/wiki/Recursive_descent_parser
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
resources:
  - title: "Crafting Interpreters: Statements and State"
    url: https://craftinginterpreters.com/statements-and-state.html
    kind: docs
    note: "The chapter whose parser structure this lesson mirrors: a cursor over tokens and a method per rule. Useful for seeing the same technique applied to a different language."
  - title: "MDN: Array.prototype indexing"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array
    kind: reference
    note: "The cursor is a position into an array. A refresher on array access and the methods the parser uses to collect nodes."
---

## One function per rule

The grammar from the last lesson has seven rules. **Recursive descent** turns each one into a function whose body follows the rule left to right, and whenever the rule names another rule, the function calls that rule's function. `select` mentions `columns`, so `parseSelect` calls `parseColumns`; `columns` mentions `Ident`, so `parseColumns` consumes identifier tokens. The functions call each other the way the rules refer to each other, and because the grammar is recursive — `primary` can contain an `expr`, which eventually reaches `primary` again — the functions recurse too. That is the whole idea, and it is why a grammar with a rule per level turns into a parser you can read top to bottom.

Each rule's function has one job: consume the tokens its rule describes, and return the AST node for that piece. `parseColumns` returns a `Column[]`; `parseSelect` returns a `SelectStatement`. The return types are the AST types from the previous lesson, so the compiler checks that each function builds exactly the node its rule is responsible for.

## The cursor

A parser reads the token list front to back, once, never going backward. The state it needs is tiny: the array of tokens, and the index of the next one to look at. Everything else is helper methods over those two fields.

```ts
import type { Token, TokenType } from "./tokens.ts"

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
}
```

Five methods, and every rule is written in terms of them:

- **`peek`** returns the next token without consuming it — the parser's one-token lookahead, how a rule decides which alternative it is looking at.
- **`advance`** consumes the next token and returns it, stepping the cursor forward. It stops at `EOF` so a buggy rule cannot run off the end of the array.
- **`check`** asks "is the next token this type?" without consuming — `peek` plus a type comparison.
- **`match`** consumes the next token **only if** it is the given type, returning whether it did. This is the workhorse for optional and repeated parts: `while (match("Comma"))` eats commas as long as they are there.
- **`expect`** consumes a token that **must** be a given type, and throws if it is not. This is how a rule enforces required tokens — the `FROM` keyword, the closing `)`. The error handling is stubbed with a plain `throw` for now; a later lesson gives it positions and a real error type.

The one token that makes this safe is `EOF`, the end-of-input marker the lexer appends. `peek` always returns a token — never `undefined` — because `EOF` sits at the end, so a rule can always ask "what's next?" and get an answer. `advance` refuses to step past it. Both are what let the parser be written without a single bounds check.

```quiz
id: rd-match-vs-expect
question: "What is the difference between `match(type)` and `expect(type, what)`?"
options:
  - text: "`match` consumes the token only if it matches and returns a boolean; `expect` consumes it or throws, because the token is required"
    correct: true
  - "`match` throws on a mismatch; `expect` returns a boolean"
  - "They are identical; `expect` is an alias for `match`"
  - "`match` looks at the whole array; `expect` looks at one token"
explain: "`match` is for optional or repeated tokens: it peeks, consumes on a match, and tells you whether it did, so you can branch or loop. `expect` is for required tokens: it consumes a token of the demanded type or throws, because the grammar says that token must be there."
```

## What the cursor walks over

The cursor reads the token list the lexer produced. For `SELECT id, name FROM users` that list is:

```console runnable
$ cd ~/lab/a-parser

$ tsx toks.ts
Select  "SELECT"
Ident   "id"
Comma   ","
Ident   "name"
From    "FROM"
Ident   "users"
EOF     ""
```

Seven tokens, ending in `EOF`. The parser's job is to walk left to right over exactly these and come back with a tree.

## Parsing the columns

The `columns` rule is `"*" | Ident ( "," Ident )*` — either a single star, or a comma-separated list of names. That maps straight onto the cursor helpers:

```ts
parseColumns(): Column[] {
  if (this.match("Star")) return [{ kind: "Star" }]
  const columns: Column[] = [{ kind: "Named", name: this.expect("Ident", "a column name").text }]
  while (this.match("Comma")) {
    columns.push({ kind: "Named", name: this.expect("Ident", "a column name").text })
  }
  return columns
}
```

Read it against the rule. `match("Star")` tries the first alternative: if the next token is `*`, consume it and return the single `Star` node — done. Otherwise it is the list: `expect("Ident", ...)` demands the first name (a comma-list must have at least one), and then `while (match("Comma"))` loops, eating a comma and demanding the name after it, for as long as commas keep appearing. The `( "," Ident )*` repetition in the grammar is exactly that `while (match("Comma"))`. Each name becomes a `{ kind: "Named", name }` node, and `.text` pulls the identifier's spelling off the token `expect` returned.

## Parsing the head of a SELECT

`parseSelect` follows its rule the same way — the keyword, the columns, the keyword, the table:

```ts
parseSelect(): SelectStatement {
  this.expect("Select", "SELECT")
  const columns = this.parseColumns()
  this.expect("From", "FROM")
  const from = this.expect("Ident", "a table name").text
  return { kind: "Select", columns, from }
}
```

`expect("Select", ...)` demands the opening keyword. `parseColumns()` — a call to the other rule's function — consumes the column list and hands back the `Column[]`. `expect("From", ...)` demands `FROM`. `expect("Ident", ...)` demands the table name and `.text` reads it. The result is a `SelectStatement` node with no `where` yet; the optional `WHERE` clause and the expressions inside it are the next two lessons. A top-level `parse` wraps the class so callers never touch it:

```ts
export function parse(tokens: Token[]): SelectStatement {
  return new Parser(tokens).parseSelect()
}
```

Run it on the token stream above and the tree comes back:

```console runnable
$ tsx rd.ts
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
  "from": "users"
}
```

Two named columns and the table, built from a flat list of tokens by two functions that each did one rule's worth of work. That is recursive descent — the rest of the module is more rules, written the same way.

```quiz
id: rd-while-match-comma
question: "In `parseColumns`, why is the repeated part written as `while (this.match(\"Comma\"))` rather than `while (this.check(\"Comma\"))`?"
options:
  - text: "`match` consumes the comma when it is there, so the loop advances; `check` only peeks, so the cursor would never move and the loop would spin forever"
    correct: true
  - "`check` is not allowed inside a loop"
  - "They behave identically here"
  - "`match` returns the comma token, which the loop needs"
explain: "`match` both tests and consumes: it eats the comma and returns true, so the next `expect(\"Ident\")` reads the name after it and the cursor moves on. `check` only tests without consuming — the comma would still be next on every iteration, and the loop would never terminate."
```

## Mistakes

```mistakes
- **Peeking where you mean to consume.** Using `check` or `peek` in a loop condition without an `advance`/`match` leaves the cursor parked on the same token forever. A rule that consumes nothing cannot make progress — every loop needs something that moves `pos`.
- **Reading `.text` off the wrong token.** `expect` returns the token it consumed; read its `.text` right there. Calling `peek().text` after an `advance` reads the *next* token instead of the one you just matched.
- **Letting `advance` run past the end.** Without the `EOF` guard, a rule that keeps advancing walks off the array and `peek` returns `undefined`, turning a clean parse error into a `Cannot read properties of undefined` crash. Keep the `if (t.type !== "EOF")` check.
- **Forgetting the first element of a comma list.** `Ident ( "," Ident )*` has one mandatory name before the repetition. Starting with an empty array and only pushing inside the `while` drops the first column.
- **Making `parseSelect` do everything.** Each rule gets its own function. Inlining `parseColumns` into `parseSelect` works for two rules and collapses under four; the point of recursive descent is that each rule stays small.
```

## Practice

```task
id: rd-complete-columns
title: Complete the columns rule
goal: |
  Work in `~/lab/a-parser`. The setup provides `tokens.ts`, `ast.ts`, `lex.ts`, and a `parser.ts` whose `parseColumns` only handles `*` — the named-list branch is missing (it throws). Finish `parseColumns` so it also parses a comma-separated list of column names into `{ kind: "Named", name }` nodes.

  Then `tsx run.ts` (provided) parses `SELECT id, email, age FROM people` and prints the number of columns, which must be `3`.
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

  export interface Token {
    type: TokenType
    text: string
    start: number
    line: number
    column: number
  }
  EOF
  cat > ast.ts <<'EOF'
  export interface SelectStatement {
    kind: "Select"
    columns: Column[]
    from: string
    where?: Expr
  }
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
  import type { SelectStatement, Column } from "./ast.ts"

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
      throw new Error("TODO: parse a comma-separated list of column names")
    }
    parseSelect(): SelectStatement {
      this.expect("Select", "SELECT")
      const columns = this.parseColumns()
      this.expect("From", "FROM")
      const from = this.expect("Ident", "a table name").text
      return { kind: "Select", columns, from }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
  cat > run.ts <<'EOF'
  import { lex } from "./lex.ts"
  import { parse } from "./parser.ts"
  console.log(parse(lex("SELECT id, email, age FROM people")).columns.length)
  EOF
hints:
  - 'Start the array with the first required name: `expect("Ident", "a column name").text`.'
  - 'Then loop: `while (this.match("Comma")) { ... push the next name ... }`.'
  - 'Each element is `{ kind: "Named", name: <the token text> }`.'
checks:
  - name: The three-column query reports three columns
    run: 'cd /home/learner/lab/a-parser && tsx run.ts'
    expect: "3"
  - name: parseColumns no longer throws the TODO
    run: 'cd /home/learner/lab/a-parser && grep -q "TODO" parser.ts && echo stillthere || echo done'
    expect: done
solution: |
  cd ~/lab/a-parser
  cat > parser.ts <<'EOF'
  import type { Token, TokenType } from "./tokens.ts"
  import type { SelectStatement, Column } from "./ast.ts"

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
      while (this.match("Comma")) {
        columns.push({ kind: "Named", name: this.expect("Ident", "a column name").text })
      }
      return columns
    }
    parseSelect(): SelectStatement {
      this.expect("Select", "SELECT")
      const columns = this.parseColumns()
      this.expect("From", "FROM")
      const from = this.expect("Ident", "a table name").text
      return { kind: "Select", columns, from }
    }
  }
  export function parse(tokens: Token[]): SelectStatement { return new Parser(tokens).parseSelect() }
  EOF
  tsx run.ts
```
