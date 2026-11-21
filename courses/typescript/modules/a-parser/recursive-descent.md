---
id: recursive-descent
title: "Recursive descent"
summary: "Recursive descent is the parsing technique where every rule in the grammar becomes one function, and a function calls the functions for the rules that it mentions, so the call stack mirrors the shape of the tree being built. This lesson writes a small lexer for the module, sets up the cursor that the parser reads tokens through, writes the helpers that every rule leans on, `peek`, `advance`, `check`, `match` and `expect`, and uses them to parse the head of a `SELECT`, its columns, the `FROM` and the table name, into a real typed node."
minutes: 27
objectives:
  - "Explain recursive descent, with one function for each grammar rule and the functions calling each other"
  - "Hold the state of the parser as an array of tokens and a position cursor"
  - "Write the cursor helpers `peek`, `advance`, `check`, `match` and `expect`"
  - "Parse the list of columns and the `FROM` clause into AST nodes"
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
    note: "The chapter whose parser structure this lesson mirrors, a cursor over tokens and a method for each rule. Useful for seeing the same technique applied to a different language."
  - title: "MDN: Array"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array
    kind: reference
    note: "The cursor is a position in an array. A refresher on indexing an array and on the methods that the parser uses to collect nodes."
---

## One function for each rule

The grammar from the last lesson has seven rules. *Recursive descent* turns each one into a function whose body follows the rule from left to right. Whenever the rule names another rule, the function calls the function for that rule. `select` mentions `columns`, so `parseSelect` calls `parseColumns`. `columns` mentions `Ident`, so `parseColumns` consumes identifier tokens. The functions call each other the way that the rules refer to each other. The grammar is also recursive, because `primary` can contain an `expr`, which eventually reaches `primary` again, so the functions recurse too. That is the whole idea, and it is why a grammar with one rule for each level turns into a parser that you can read from top to bottom.

The function for a rule has one job. It consumes the tokens that its rule describes and returns the AST node for that piece. `parseColumns` returns a `Column[]`, and `parseSelect` returns a `SelectStatement`. The return types are the AST types from the previous lesson, so the compiler checks that each function builds exactly the node that its rule is responsible for.

## The tokens the parser reads

A parser reads tokens, so the folder needs a lexer first. [[a-lexer]] built one in full. This module uses a smaller lexer with the same token types, split into two files. `tokens.ts` holds the types, and `lex.ts` holds a `lex` function that turns a string into an array of tokens. The folder may already exist from the last lesson, and `mkdir -p` leaves it alone if it does.

```console runnable
$ mkdir -p ~/lab/a-parser

$ cd ~/lab/a-parser

$ cat > tokens.ts <<'EOF'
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

$ cat > lex.ts <<'EOF'
import type { Token, TokenType } from "./tokens.ts"

const KEYWORDS = new Map<string, TokenType>([
  ["SELECT", "Select"],
  ["FROM", "From"],
  ["WHERE", "Where"],
  ["AND", "And"],
  ["OR", "Or"],
])

const TWO_CHAR = new Map<string, TokenType>([
  ["!=", "NotEq"],
  ["<=", "LtEq"],
  [">=", "GtEq"],
])

const ONE_CHAR = new Map<string, TokenType>([
  ["=", "Eq"],
  ["<", "Lt"],
  [">", "Gt"],
  ["*", "Star"],
  [",", "Comma"],
  ["(", "LParen"],
  [")", "RParen"],
])

export function lex(src: string): Token[] {
  const tokens: Token[] = []
  let i = 0
  let line = 1
  let col = 1

  function push(type: TokenType, text: string, length: number): void {
    tokens.push({ type, text, start: i, line, column: col })
    i += length
    col += length
  }

  while (i < src.length) {
    const c = src[i]
    if (c === "\n") { i++; line++; col = 1; continue }
    if (c === " " || c === "\t" || c === "\r") { i++; col++; continue }

    const two = src.slice(i, i + 2)
    const pair = TWO_CHAR.get(two)
    if (pair !== undefined) { push(pair, two, 2); continue }
    const single = ONE_CHAR.get(c)
    if (single !== undefined) { push(single, c, 1); continue }

    if (c === "'") {
      let j = i + 1
      while (j < src.length && src[j] !== "'") j++
      const end = j < src.length ? j + 1 : j
      push("String", src.slice(i + 1, j), end - i)
      continue
    }
    if (c >= "0" && c <= "9") {
      let j = i
      while (j < src.length && src[j] >= "0" && src[j] <= "9") j++
      push("Number", src.slice(i, j), j - i)
      continue
    }
    if (/[A-Za-z_]/.test(c)) {
      let j = i
      while (j < src.length && /[A-Za-z0-9_]/.test(src[j])) j++
      const text = src.slice(i, j)
      push(KEYWORDS.get(text.toUpperCase()) ?? "Ident", text, j - i)
      continue
    }
    throw new Error(`Unexpected character "${c}"`)
  }

  tokens.push({ type: "EOF", text: "", start: i, line, column: col })
  return tokens
}
EOF
```

These commands print nothing. `tokens.ts` is the nineteen kinds of token and the shape of a token, exactly as in [[a-lexer]]. `lex.ts` is the same scanner, written more compactly.

- Each pass of the `while` loop looks at one character. A newline moves to the next line and resets the column, and other whitespace only moves the column.
- `TWO_CHAR` is checked before `ONE_CHAR`, so that `<=` becomes one `LtEq` token instead of a `Lt` and an `Eq`.
- A quote starts a `String`, whose `text` is the characters between the quotes. A digit starts a `Number`, and a letter or an underscore starts a word.
- A word is looked up in `KEYWORDS` in upper case, so `select` and `SELECT` both become `Select`. A word that is not a keyword is an `Ident`.
- `push` records the position where the token starts and then moves past it, and a character that starts no token throws an `Error`.

It is smaller than the finished lexer. It has no `LexError`, a doubled quote is not an escape, and an unterminated string quietly ends at the end of the input. The parser needs none of that, and a short lexer keeps the focus on the parser.

Print the tokens for `SELECT id, name FROM users`.

```console runnable
$ cat > toks.ts <<'EOF'
import { lex } from "./lex.ts"

for (const t of lex("SELECT id, name FROM users")) {
  console.log(t.type.padEnd(7) + " " + JSON.stringify(t.text))
}
EOF

$ tsx toks.ts
Select  "SELECT"
Ident   "id"
Comma   ","
Ident   "name"
From    "FROM"
Ident   "users"
EOF     ""
```

Each line is the `type` of one token, padded to seven characters by `padEnd(7)`, and its `text`, quoted by `JSON.stringify`. There are seven tokens, and the last one is the `EOF` that `lex` adds at the end, with empty text. The job of the parser is to walk from left to right over exactly these and come back with a tree.

## The cursor

A parser reads the token list from front to back, once, never going backward. The state that it needs is tiny, the array of tokens and the index of the next one to look at. Everything else is helper methods over those two fields.

```ts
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

Every rule is written in terms of these five methods.

- `peek` returns the next token without consuming it. It is the lookahead of one token, and it is how a rule decides which alternative it is looking at.
- `advance` consumes the next token and returns it, stepping the cursor forward. It stops at `EOF`, so that a buggy rule cannot run off the end of the array.
- `check` asks whether the next token has a given type, without consuming it. It is `peek` plus a comparison of types.
- `match` consumes the next token only if it has the given type, and returns whether it did. This is the workhorse for optional and repeated parts. `while (this.match("Comma"))` eats commas for as long as they are there.
- `expect` consumes a token that must have a given type, and throws if it does not. This is how a rule enforces a required token, such as the `FROM` keyword or the closing `)`. The `what` argument names the token in the message, and `t.text || "end of input"` stands in for the empty text of `EOF`. The error is a plain `Error` for now, and a later lesson gives it a position and a class of its own.

The one token that makes this safe is `EOF`. `peek` always returns a token, never `undefined`, because `EOF` sits at the end, so a rule can always ask what comes next and get an answer. `advance` refuses to step past it. Together they let the parser be written without a single bounds check.

```quiz
id: rd-match-vs-expect
question: "What is the difference between `match(type)` and `expect(type, what)`?"
options:
  - text: "`match` consumes the token only if it matches and returns a boolean, and `expect` consumes it or throws, because the token is required"
    correct: true
  - "`match` throws on a mismatch and `expect` returns a boolean, because `expect` only predicts the next token"
  - "They are identical, because `expect` is an alias for `match`"
  - "`match` looks at the whole array and `expect` looks at one token, because `match` searches ahead"
explain: "`match` is for optional or repeated tokens. It peeks, consumes on a match and tells you whether it did, so that you can branch or loop. `expect` is for required tokens. It consumes a token of the demanded type or throws, because the grammar says that the token must be there."
```

## Parsing the columns

The `columns` rule is `"*" | Ident ( "," Ident )*`, either a single star or a list of names separated by commas. That maps straight onto the cursor helpers.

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

Read it against the rule.

- `this.match("Star")` tries the first alternative. If the next token is `*`, it consumes it and returns the single `Star` node.
- Otherwise it is the list. `this.expect("Ident", ...)` demands the first name, because the rule has one name before the repetition.
- `while (this.match("Comma"))` then loops, eating a comma and demanding the name after it, for as long as commas keep appearing. The repetition `( "," Ident )*` in the grammar is exactly that loop.

Each name becomes a `{ kind: "Named", name }` node, and `.text` reads the spelling of the identifier off the token that `expect` returned.

## Parsing the head of a SELECT

`parseSelect` follows its rule the same way, with the keyword, the columns, the keyword again and the table.

```ts
  parseSelect(): SelectStatement {
    this.expect("Select", "SELECT")
    const columns = this.parseColumns()
    this.expect("From", "FROM")
    const from = this.expect("Ident", "a table name").text
    return { kind: "Select", columns, from }
  }
```

- `this.expect("Select", ...)` demands the opening keyword.
- `this.parseColumns()` is a call to the function of the other rule. It consumes the list of columns and hands back the `Column[]`.
- `this.expect("From", ...)` demands `FROM`.
- `this.expect("Ident", ...)` demands the table name, and `.text` reads it.

The result is a `SelectStatement` node with no `where` yet. The optional `WHERE` clause and the expressions inside it are the next two lessons. A top-level `parse` function wraps the class, so that callers never touch it.

```ts
export function parse(tokens: Token[]): SelectStatement {
  return new Parser(tokens).parseSelect()
}
```

## Running the parser

Put the class, both rules and `parse` into `parser.ts`. Its second import brings in the AST types from the `ast.ts` of the last lesson. Then write `rd.ts`, which lexes the same query, parses it and prints the tree as indented JSON.

```console runnable
$ cat > parser.ts <<'EOF'
import type { Token, TokenType } from "./tokens.ts"
import type { SelectStatement, Column } from "./ast.ts"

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
EOF

$ cat > rd.ts <<'EOF'
import { lex } from "./lex.ts"
import { parse } from "./parser.ts"

console.log(JSON.stringify(parse(lex("SELECT id, name FROM users")), null, 2))
EOF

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

`JSON.stringify(tree, null, 2)` prints the tree with two spaces of indentation for each level. The root is the `Select` node, its `columns` hold two `Named` nodes, `id` and `name`, and `from` is `users`. Two functions, each doing the work of one rule, built that tree from a flat list of tokens. That is recursive descent, and the rest of the module is more rules, written the same way.

```quiz
id: rd-while-match-comma
question: "In `parseColumns`, why is the repeated part written as `while (this.match(\"Comma\"))` instead of `while (this.check(\"Comma\"))`?"
options:
  - text: "`match` consumes the comma when it is there, so the loop advances, because `check` only peeks and would leave the cursor on the comma forever"
    correct: true
  - "`check` is not allowed inside a loop, because it has no side effect"
  - "They behave identically here, because both return a boolean"
  - "`match` returns the comma token, which the loop needs, because the comma is stored in the tree"
explain: "`match` both tests and consumes. It eats the comma and returns `true`, so the next `expect(\"Ident\", ...)` reads the name after it and the cursor moves on. `check` only tests. The comma would still be next on every pass, and the loop would never end."
```

## Mistakes

```mistakes
- **Peeking where you mean to consume.** Using `check` or `peek` in the condition of a loop without an `advance` or a `match` leaves the cursor parked on the same token forever. A rule that consumes nothing cannot make progress, so every loop needs something that moves `pos`.
- **Reading `.text` off the wrong token.** `expect` returns the token that it consumed, so read its `.text` right there. Calling `peek().text` after an `advance` reads the next token instead of the one that you matched.
- **Letting `advance` run past the end.** Without the guard for `EOF`, a rule that keeps advancing walks off the array, and `peek` returns `undefined`. A clean parse error turns into a `TypeError` that says `Cannot read properties of undefined`. Keep the `if (t.type !== "EOF")` check.
- **Forgetting the first element of a list.** `Ident ( "," Ident )*` has one required name before the repetition. Starting with an empty array and pushing only inside the `while` drops the first column.
- **Making `parseSelect` do everything.** Each rule gets its own function. Inlining `parseColumns` into `parseSelect` works for two rules and collapses under four, and the point of recursive descent is that each rule stays small.
```

## Practice

```task
id: rd-complete-columns
title: Complete the columns rule
goal: |
  Work in `~/lab/a-parser`. The setup writes `tokens.ts`, `ast.ts`, `lex.ts`, `run.ts` and a `parser.ts` whose `parseColumns` handles only `*`. The branch for a list of names is missing, and it throws a `TODO` error instead. Finish `parseColumns`, so that it also parses a list of column names separated by commas into `{ kind: "Named", name }` nodes.

  `run.ts` parses `SELECT id, email, age FROM people` and prints the number of columns. The first check runs `tsx run.ts` and expects `3`. The second prints `done` when `parser.ts` no longer contains `TODO`.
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
  - 'Start the array with the first required name, `this.expect("Ident", "a column name").text`.'
  - 'Then loop with `while (this.match("Comma")) { ... }`, and push the next name inside it.'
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
