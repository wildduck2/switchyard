---
id: recognising-tokens
title: "Recognizing tokens"
summary: "With a cursor in hand, a lexer becomes a loop that looks at the current character and dispatches. A letter starts an identifier or a keyword, a digit starts a number, a quote starts a string, and a symbol starts an operator of one or two characters. This lesson writes the `tokenize` function at the center of the module, with the table of keywords, the readers for identifiers, numbers and strings in single quotes, the maximal munch rule that reads `<=` before `<` and the `EOF` at the end, and runs it on real queries."
minutes: 27
objectives:
  - "Dispatch on the current character to the right token reader"
  - "Tell keywords from identifiers with a lookup that ignores case"
  - "Read numbers of several digits, and strings in single quotes with a doubled quote as the escape"
  - "Apply maximal munch, so that `<=` beats `<` and `!=` is one token"
  - "Return the array of tokens, ended by a single `EOF`"
sources:
  - title: "Crafting Interpreters: Recognizing lexemes"
    url: https://craftinginterpreters.com/scanning.html#recognizing-lexemes
  - title: "Wikipedia: Maximal munch"
    url: https://en.wikipedia.org/wiki/Maximal_munch
  - title: "MDN: String comparison with relational operators"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Less_than
resources:
  - title: "Crafting Interpreters: Reserved words and identifiers"
    url: https://craftinginterpreters.com/scanning.html#reserved-words-and-identifiers
    kind: reference
    note: "The technique that this lesson uses to tell a keyword from an identifier, which reads the whole word and then looks it up, instead of matching keywords one character at a time."
  - title: "PostgreSQL: String Constants and the doubled-quote escape"
    url: https://www.postgresql.org/docs/current/sql-syntax-lexical.html#SQL-SYNTAX-STRINGS
    kind: reference
    note: "Where the rule that `''` means one quote inside a string comes from in real SQL. This lexer follows it."
  - title: "MDN: Map"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Map
    kind: reference
    note: "The collection that holds the keywords. `get` returns `undefined` for any key that you did not `set`, with nothing inherited."
  - title: "MDN: Objects and the prototype chain"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Inheritance_and_the_prototype_chain
    kind: reference
    note: "Why a plain object finds keys such as `constructor` that you never put in it, which is the reason that the table of keywords is a `Map`."
---

## The dispatch loop

The cursor from the last lesson gives you `peek`, `advance` and a running position. Recognizing tokens is the loop on top of it. While there is input left, it looks at the current character and decides what kind of token is starting.

- Whitespace is skipped.
- A letter or an underscore starts an identifier, which might turn out to be a keyword.
- A digit starts a number.
- A single quote starts a string.
- A symbol starts an operator or a piece of punctuation.

When the input runs out, the loop appends one `EOF` token, so that the parser has a definite end. This is the whole `tokenize` function. It is long, but it is only that dispatch, with one reader for each kind. Write it, and the sections below walk through the readers one at a time.

```console runnable
$ mkdir -p ~/lab/a-lexer/recognise

$ cd ~/lab/a-lexer/recognise

$ cat > lexer.ts <<'EOF'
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

const KEYWORDS = new Map<string, TokenType>([
  ["select", "Select"],
  ["from", "From"],
  ["where", "Where"],
  ["and", "And"],
  ["or", "Or"],
])

const isDigit = (c: string): boolean => c >= "0" && c <= "9"
const isAlpha = (c: string): boolean =>
  (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c === "_"
const isAlphaNumeric = (c: string): boolean => isAlpha(c) || isDigit(c)

export function tokenize(src: string): Token[] {
  const tokens: Token[] = []
  let pos = 0
  let line = 1
  let column = 1

  const peek = (): string => (pos < src.length ? src[pos] : "")
  const advance = (): string => {
    const c = src[pos]
    pos++
    if (c === "\n") {
      line++
      column = 1
    } else {
      column++
    }
    return c
  }

  while (pos < src.length) {
    const c = peek()

    if (c === " " || c === "\t" || c === "\r" || c === "\n") {
      advance()
      continue
    }

    const start = pos
    const tokLine = line
    const tokColumn = column
    const push = (type: TokenType, text: string): void => {
      tokens.push({ type, text, start, line: tokLine, column: tokColumn })
    }

    if (c === "*") { advance(); push("Star", "*"); continue }
    if (c === ",") { advance(); push("Comma", ","); continue }
    if (c === "(") { advance(); push("LParen", "("); continue }
    if (c === ")") { advance(); push("RParen", ")"); continue }
    if (c === "=") { advance(); push("Eq", "="); continue }

    if (c === "!") {
      advance()
      if (peek() === "=") { advance(); push("NotEq", "!="); continue }
      continue
    }
    if (c === "<") {
      advance()
      if (peek() === "=") { advance(); push("LtEq", "<="); continue }
      push("Lt", "<")
      continue
    }
    if (c === ">") {
      advance()
      if (peek() === "=") { advance(); push("GtEq", ">="); continue }
      push("Gt", ">")
      continue
    }

    if (c === "'") {
      advance()
      let value = ""
      while (pos < src.length) {
        const ch = advance()
        if (ch === "'") {
          if (peek() === "'") { advance(); value += "'"; continue }
          break
        }
        value += ch
      }
      push("String", value)
      continue
    }

    if (isDigit(c)) {
      while (isDigit(peek())) advance()
      push("Number", src.slice(start, pos))
      continue
    }

    if (isAlpha(c)) {
      while (isAlphaNumeric(peek())) advance()
      const text = src.slice(start, pos)
      push(KEYWORDS.get(text.toLowerCase()) ?? "Ident", text)
      continue
    }

    advance()
  }

  tokens.push({ type: "EOF", text: "", start: pos, line, column })
  return tokens
}
EOF

$ cat > demo.ts <<'EOF'
import { tokenize } from "./lexer.ts"

for (const t of tokenize("SELECT name, age FROM users WHERE age >= 18")) {
  console.log(t.type.padEnd(7) + " " + JSON.stringify(t.text))
}
EOF

$ tsx demo.ts
Select  "SELECT"
Ident   "name"
Comma   ","
Ident   "age"
From    "FROM"
Ident   "users"
Where   "WHERE"
Ident   "age"
GtEq    ">="
Number  "18"
EOF     ""
```

`demo.ts` prints one line for each token, with its type padded to seven characters and its text as JSON, so that the empty text of `EOF` shows as `""`.

Look at the shape of the loop before the readers. At the top of each pass, it skips whitespace. Then it records `start`, `tokLine` and `tokColumn`, the position where the token begins, and defines `push`, which builds a token from a type and a text and stamps that position on it. Every reader ends with `push` and `continue`, which starts the next pass. The helpers `isDigit` and `isAlpha` compare strings of one character with `>=` and `<=`, which JavaScript does by character code, so `c >= "0" && c <= "9"` is true for exactly the ten digits. A character that no reader claims falls through to the bare `advance()` at the bottom of the loop, which skips it, so that this version always runs. The next lesson replaces that line with a real error.

## Identifiers and keywords: read, then look up

The neat trick for keywords is not to match them letter by letter. Instead, read the whole word as if it were an identifier, which is a letter or an underscore followed by any run of letters, digits and underscores. Then look the finished word up in a table. If it is there, it is that keyword. If not, it is a plain identifier.

```ts
    if (isAlpha(c)) {
      while (isAlphaNumeric(peek())) advance()
      const text = src.slice(start, pos)
      push(KEYWORDS.get(text.toLowerCase()) ?? "Ident", text)
      continue
    }
```

Two details matter.

- The lookup uses `text.toLowerCase()`, so `SELECT`, `select` and `Select` all find the same `"Select"`, because SQL keywords ignore case. The `text` of the token keeps the original casing, because that is what the user wrote and what an error message should repeat.
- `KEYWORDS.get(...) ?? "Ident"` is the decision between a keyword and a name. If the lowercased word is a key in the table, `get` returns its token type. If not, `get` returns `undefined`, and `??` falls back to `"Ident"`. An identifier is anything spelled like a name that is not a reserved word.

The table is a `Map`, not a plain object, and the difference is a real bug. A plain object inherits keys from `Object.prototype`, so it answers for words that you never put in it. See it with a small table.

```console runnable
$ cat > record.ts <<'EOF'
const KEYWORDS: Record<string, string> = { select: "Select", from: "From" }

console.log(KEYWORDS["select"])
console.log(KEYWORDS["users"])
console.log(KEYWORDS["constructor"])
EOF

$ tsc --noEmit record.ts && echo "type-checks"
type-checks

$ tsx record.ts
Select
undefined
[Function: Object]
```

`tsc` accepts the file, because the type `Record<string, string>` promises a string for any key. At runtime, `"select"` finds `Select`, and `"users"` finds nothing, so it prints `undefined`. But `"constructor"` finds the `Object` function that every plain object inherits, which Node prints as `[Function: Object]`. In a lexer built on such a table, a column named `constructor` gets a function as its token type, and the first `t.type.padEnd(7)` throws a `TypeError`. A `Map` only knows the keys that you put in it, so `get("constructor")` returns `undefined`, and the word is an identifier, as it should be.

## Numbers and strings

A number is the simplest reader. While the next character is a digit, it consumes it, then cuts the run out of the source with `src.slice(start, pos)`. This lexer keeps numbers to integers, a run of digits, which is all that the subset of SQL needs.

A string is the one reader that suspends the normal rules. A single quote opens it, and from there every character is taken as it is, spaces included, until the closing quote. That is the case that defeated `split` in the first lesson. The wrinkle is the escape. In SQL, a doubled single quote `''` inside a string means one quote, so `'O''Brien'` is the seven characters `O'Brien`.

```ts
    if (c === "'") {
      advance()
      let value = ""
      while (pos < src.length) {
        const ch = advance()
        if (ch === "'") {
          if (peek() === "'") { advance(); value += "'"; continue }
          break
        }
        value += ch
      }
      push("String", value)
      continue
    }
```

The first `advance()` consumes the opening quote. The loop then consumes one character at a time. When it meets a quote, it peeks at the next character. If that is also a quote, it consumes it and appends one `'` to the value. Otherwise, the quote closes the string, and `break` leaves the loop. Every other character is appended as it is.

The `text` of the token is the value without its quotes and with the escape undone, `O'Brien`, not `'O''Brien'`. The lexer undoes the escape once, here, so that no later stage has to know the rules for quoting.

## Maximal munch: the longest match wins

The operators `<`, `>` and `!` each begin a token that might be one character or two, `<` or `<=`, `>` or `>=`, and `!=`. The rule that every lexer follows is *maximal munch*, which takes the longest token that matches.

```ts
    if (c === "!") {
      advance()
      if (peek() === "=") { advance(); push("NotEq", "!="); continue }
      continue
    }
    if (c === "<") {
      advance()
      if (peek() === "=") { advance(); push("LtEq", "<="); continue }
      push("Lt", "<")
      continue
    }
```

When the cursor is on `<`, the reader consumes it, then peeks. If the next character is `=`, it consumes that too and emits `LtEq`. Otherwise, it emits `Lt`. Checking for the form of two characters first is what makes `age<=18` three tokens, `Ident`, `LtEq` and `Number`, instead of four, `Ident`, `Lt`, `Eq` and `Number`. `!` has no form of one character in this dialect, so a `!` without `=` after it is skipped for now, like any other character that starts no token. The next lesson turns it into an error.

Run the lexer on a query with the string escape, both comparisons of two characters and `OR`.

```console runnable
$ cat > recognise-demo.ts <<'EOF'
import { tokenize } from "./lexer.ts"

const sql = "SELECT * FROM t WHERE name = 'O''Brien' AND age <= 30 OR id != 7"
for (const t of tokenize(sql)) {
  console.log(t.type.padEnd(7) + " " + JSON.stringify(t.text))
}
EOF

$ tsx recognise-demo.ts
Select  "SELECT"
Star    "*"
From    "FROM"
Ident   "t"
Where   "WHERE"
Ident   "name"
Eq      "="
String  "O'Brien"
And     "AND"
Ident   "age"
LtEq    "<="
Number  "30"
Or      "OR"
Ident   "id"
NotEq   "!="
Number  "7"
EOF     ""
```

The `*` is its own `Star` token. The string came out as `O'Brien`, with the doubled quote collapsed to one. `<=` is a single `LtEq`, and `!=` is a single `NotEq`. Every token also carries a `start`, a `line` and a `column` that this view does not print. The next lesson puts them to work.

```quiz
id: rt-keyword-lookup
question: "How does the lexer decide that `select` is a keyword but `users` is an identifier?"
options:
  - text: "It reads the whole word, then looks it up lowercased in a table of keywords, because a hit is that keyword and a miss is `Ident`"
    correct: true
  - "It matches the letters of each keyword one at a time while it scans, because keywords are fixed strings"
  - "Keywords must be in capitals, because a word in lowercase is always an identifier"
  - "It asks the parser whether the word is a keyword, because only the parser knows the grammar"
explain: "The reader consumes a whole word shaped like an identifier and then calls `KEYWORDS.get(text.toLowerCase())`. `select`, `SELECT` and `Select` all resolve to the `Select` keyword. `users` is missing from the table, so `?? \"Ident\"` makes it an identifier. The original casing stays in `text`."
```

```quiz
id: rt-maximal-munch
question: "On the input `>=`, why does the lexer emit one `GtEq` token instead of a `Gt` followed by an `Eq`?"
options:
  - text: "Maximal munch, because after consuming `>` it peeks, sees `=` and takes the longer operator of two characters"
    correct: true
  - "`>` and `=` are the same token type inside the lexer, because both are comparisons"
  - "The parser later merges a `Gt` and an `Eq` that sit next to each other, because the lexer emits them separately"
  - "It emits `Gt` and `Eq`, because `GtEq` does not exist"
explain: "The reader checks for the form of two characters first. Having consumed `>`, it peeks for `=`, and finding it, consumes it and emits `GtEq`. Taking the longest valid token at each point is the maximal munch rule."
```

## Mistakes

```mistakes
- **Checking the operator of one character before the one of two.** Emit `Lt` the instant that you see `<`, and you can never form `<=`. Always peek for the longer form first, then fall back to the short one.
- **Lowercasing the `text` of the token to match a keyword.** Match without regard to case, yes, but on a copy, `text.toLowerCase()`, and store the original `text`. Overwriting `text` with the lowercased form loses what the user actually wrote, which error messages need.
- **Keeping the keywords in a plain object typed `Record<string, TokenType>`.** The object inherits `constructor` and `__proto__` from `Object.prototype`, so those words come back as a function and an object instead of `undefined`, and the type checker cannot see it. Use a `Map` and `get`.
- **Treating `''` inside a string as the end.** A doubled quote is an escaped quote, not a close followed by an open. Peek after a quote. Another quote means "append one `'` and keep going", and anything else means that the string is done.
- **Forgetting to append `EOF`.** Return the tokens without it, and the parser has no end marker. The parser of the next module reads `EOF` to know when to stop, so a lexer that leaves it out breaks the next stage, not itself.
- **Letting an identifier start with a digit.** An identifier starts with a letter or an underscore, and digits are allowed only after the first character, through `isAlphaNumeric`. A leading digit starts the number reader instead, so `1name` lexes as the number `1` followed by the identifier `name`.
```

## Practice

```task
id: rt-tokenise-a-query
title: Tokenize a query and collapse a quoted escape
goal: |
  Work in `~/lab/a-lexer/recognise`. Create `lexer.ts` with the full `tokenize` from this lesson, with the `TokenType` union, the `Token` interface, the table of keywords and the readers. Then write `probe.ts`, which imports `tokenize` and prints two lines. The first line is the token types of `SELECT * FROM t WHERE a <= 1`, joined by spaces. The second line is `escape-ok` when tokenizing `'O''Brien'` gives a first token of type `String` whose text is `O'Brien`, and `escape-bad` otherwise.

  Both checks run `tsx probe.ts`. One prints `ok` when a line is exactly `Select Star From Ident Where Ident LtEq Number EOF`. The other prints `ok` when a line is exactly `escape-ok`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/recognise
hints:
  - "The type stream is `tokenize(sql).map((t) => t.type).join(\" \")`."
  - "Maximal munch turns the `<=` of `a <= 1` into a single `LtEq`, so the stream has nine entries, counting `EOF`."
  - 'Check the escape on the first token with `tok.type === "String" && tok.text === "O''Brien"`.'
checks:
  - name: The token-type stream is exact
    run: 'cd /home/learner/lab/a-lexer/recognise && tsx probe.ts | grep -qx "Select Star From Ident Where Ident LtEq Number EOF" && echo ok'
    expect: ok
  - name: The doubled-quote escape collapses to one quote
    run: 'cd /home/learner/lab/a-lexer/recognise && tsx probe.ts | grep -qx "escape-ok" && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-lexer/recognise
  cat > lexer.ts <<'EOF'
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

  const KEYWORDS = new Map<string, TokenType>([
    ["select", "Select"], ["from", "From"], ["where", "Where"], ["and", "And"], ["or", "Or"],
  ])

  const isDigit = (c: string): boolean => c >= "0" && c <= "9"
  const isAlpha = (c: string): boolean =>
    (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c === "_"
  const isAlphaNumeric = (c: string): boolean => isAlpha(c) || isDigit(c)

  export function tokenize(src: string): Token[] {
    const tokens: Token[] = []
    let pos = 0
    let line = 1
    let column = 1

    const peek = (): string => (pos < src.length ? src[pos] : "")
    const advance = (): string => {
      const c = src[pos]
      pos++
      if (c === "\n") { line++; column = 1 } else { column++ }
      return c
    }

    while (pos < src.length) {
      const c = peek()
      if (c === " " || c === "\t" || c === "\r" || c === "\n") { advance(); continue }

      const start = pos
      const tokLine = line
      const tokColumn = column
      const push = (type: TokenType, text: string): void => {
        tokens.push({ type, text, start, line: tokLine, column: tokColumn })
      }

      if (c === "*") { advance(); push("Star", "*"); continue }
      if (c === ",") { advance(); push("Comma", ","); continue }
      if (c === "(") { advance(); push("LParen", "("); continue }
      if (c === ")") { advance(); push("RParen", ")"); continue }
      if (c === "=") { advance(); push("Eq", "="); continue }
      if (c === "!") {
        advance()
        if (peek() === "=") { advance(); push("NotEq", "!="); continue }
        continue
      }
      if (c === "<") {
        advance()
        if (peek() === "=") { advance(); push("LtEq", "<="); continue }
        push("Lt", "<"); continue
      }
      if (c === ">") {
        advance()
        if (peek() === "=") { advance(); push("GtEq", ">="); continue }
        push("Gt", ">"); continue
      }
      if (c === "'") {
        advance()
        let value = ""
        while (pos < src.length) {
          const ch = advance()
          if (ch === "'") {
            if (peek() === "'") { advance(); value += "'"; continue }
            break
          }
          value += ch
        }
        push("String", value); continue
      }
      if (isDigit(c)) {
        while (isDigit(peek())) advance()
        push("Number", src.slice(start, pos)); continue
      }
      if (isAlpha(c)) {
        while (isAlphaNumeric(peek())) advance()
        const text = src.slice(start, pos)
        push(KEYWORDS.get(text.toLowerCase()) ?? "Ident", text); continue
      }
      advance()
    }

    tokens.push({ type: "EOF", text: "", start: pos, line, column })
    return tokens
  }
  EOF
  cat > probe.ts <<'EOF'
  import { tokenize } from "./lexer.ts"

  console.log(tokenize("SELECT * FROM t WHERE a <= 1").map((t) => t.type).join(" "))
  const str = tokenize("'O''Brien'")[0]
  console.log(str.type === "String" && str.text === "O'Brien" ? "escape-ok" : "escape-bad")
  EOF
  tsx probe.ts
```
