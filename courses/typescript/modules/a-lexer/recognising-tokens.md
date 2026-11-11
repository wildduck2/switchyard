---
id: recognising-tokens
title: "Recognising tokens"
summary: "With a cursor in hand, a lexer becomes a loop that looks at the current character and dispatches: a letter starts an identifier or keyword, a digit starts a number, a quote starts a string, and a symbol starts an operator that might be one or two characters long. This lesson writes the `tokenize` function at the centre of the module — the keyword table, the identifier, number, and single-quoted string readers, the maximal-munch rule that reads `<=` before `<`, and the appended `EOF` — and runs it on real queries."
minutes: 27
objectives:
  - "Dispatch on the current character to the right token reader"
  - "Separate keywords from identifiers with a case-insensitive lookup"
  - "Read multi-digit numbers and single-quoted strings with a doubled-quote escape"
  - "Apply maximal munch so `<=` beats `<`"
  - "Return the token array terminated by a single `EOF`"
sources:
  - title: "Crafting Interpreters: Scanning — recognising lexemes"
    url: https://craftinginterpreters.com/scanning.html#recognizing-lexemes
  - title: "Wikipedia: Maximal munch"
    url: https://en.wikipedia.org/wiki/Maximal_munch
  - title: "MDN: String comparison with relational operators"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Less_than
resources:
  - title: "Crafting Interpreters: Reserved words and identifiers"
    url: https://craftinginterpreters.com/scanning.html#reserved-words-and-identifiers
    kind: reference
    note: "The read-the-whole-word-then-look-it-up technique this lesson uses to tell a keyword from an identifier, rather than trying to match keywords character by character."
  - title: "PostgreSQL: String Constants and the doubled-quote escape"
    url: https://www.postgresql.org/docs/current/sql-syntax-lexical.html#SQL-SYNTAX-STRINGS
    kind: reference
    note: "Where the `''`-means-one-quote rule for single-quoted strings comes from in real SQL, which this lexer mirrors."
---

## The dispatch loop

The cursor from the last lesson gives you `peek`, `advance`, and a running position. Recognising tokens is the loop that sits on top: while there is input left, look at the current character and decide what kind of token is starting. Whitespace is skipped; a letter or underscore starts an identifier (which might turn out to be a keyword); a digit starts a number; a single quote starts a string; a symbol starts an operator. When the input runs out, append one `EOF` token so the parser has a definite end.

Here is the whole `tokenize` function. It is long, but it is only the dispatch described above with one reader per kind. Write it, then we will walk the readers one at a time:

```console runnable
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

const KEYWORDS: Record<string, TokenType> = {
  select: "Select",
  from: "From",
  where: "Where",
  and: "And",
  or: "Or",
}

function isDigit(c: string): boolean {
  return c >= "0" && c <= "9"
}

function isAlpha(c: string): boolean {
  return (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c === "_"
}

function isAlphaNumeric(c: string): boolean {
  return isAlpha(c) || isDigit(c)
}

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

    if (c === "*") { advance(); tokens.push({ type: "Star", text: "*", start, line: tokLine, column: tokColumn }); continue }
    if (c === ",") { advance(); tokens.push({ type: "Comma", text: ",", start, line: tokLine, column: tokColumn }); continue }
    if (c === "(") { advance(); tokens.push({ type: "LParen", text: "(", start, line: tokLine, column: tokColumn }); continue }
    if (c === ")") { advance(); tokens.push({ type: "RParen", text: ")", start, line: tokLine, column: tokColumn }); continue }
    if (c === "=") { advance(); tokens.push({ type: "Eq", text: "=", start, line: tokLine, column: tokColumn }); continue }

    if (c === "<") {
      advance()
      if (peek() === "=") { advance(); tokens.push({ type: "LtEq", text: "<=", start, line: tokLine, column: tokColumn }); continue }
      tokens.push({ type: "Lt", text: "<", start, line: tokLine, column: tokColumn }); continue
    }
    if (c === ">") {
      advance()
      if (peek() === "=") { advance(); tokens.push({ type: "GtEq", text: ">=", start, line: tokLine, column: tokColumn }); continue }
      tokens.push({ type: "Gt", text: ">", start, line: tokLine, column: tokColumn }); continue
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
      tokens.push({ type: "String", text: value, start, line: tokLine, column: tokColumn })
      continue
    }

    if (isDigit(c)) {
      while (isDigit(peek())) advance()
      tokens.push({ type: "Number", text: src.slice(start, pos), start, line: tokLine, column: tokColumn })
      continue
    }

    if (isAlpha(c)) {
      while (isAlphaNumeric(peek())) advance()
      const text = src.slice(start, pos)
      const kw = KEYWORDS[text.toLowerCase()]
      tokens.push({ type: kw ?? "Ident", text, start, line: tokLine, column: tokColumn })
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

(This version skips an unexpected character with a bare `advance()` at the bottom of the loop so the demo always runs; the next lesson replaces that line with a real error.)

## Identifiers and keywords: read, then look up

The neat trick for keywords is *not* to match them letter by letter. Instead, read the whole word as if it were an identifier — a letter or underscore followed by any run of letters, digits, and underscores — and then look the finished word up in a table. If it is there, it is that keyword; if not, it is a plain identifier.

```console
    if (isAlpha(c)) {
      while (isAlphaNumeric(peek())) advance()
      const text = src.slice(start, pos)
      const kw = KEYWORDS[text.toLowerCase()]
      tokens.push({ type: kw ?? "Ident", text, start, line: tokLine, column: tokColumn })
      continue
    }
```

Two details matter. The lookup is on `text.toLowerCase()`, so `SELECT`, `select`, and `Select` all find the same `"Select"` keyword — SQL keywords are case-insensitive. But the token's `text` keeps the **original** casing, because that is what the user wrote and what an error message should echo. And `kw ?? "Ident"` is the keyword-or-not decision: if the lowercased word is a key in the table, `kw` is its token type; if not, the lookup is `undefined` and `??` falls back to `"Ident"`. An identifier is anything spelled like a name that is not a reserved word.

## Numbers and strings

A number is the simplest reader: while the next character is a digit, consume it, then cut the run out of the source with `src.slice(start, pos)`. This lexer keeps numbers to integers — a run of digits — which is all the SQL subset needs.

A string is the one reader that suspends the normal rules. A single quote opens it, and from there every character is literal — spaces included, which is why `split` failed back in the first lesson — until the closing quote. The wrinkle is the escape: in SQL a doubled single quote `''` inside a string means one literal quote, so `'O''Brien'` is the seven characters `O'Brien`. The reader handles it by looking one character ahead when it hits a quote: if the next character is also a quote, it consumes both and appends a single `'` to the value; otherwise the quote closes the string.

```console
    if (c === "'") {
      advance()                       // consume the opening quote
      let value = ""
      while (pos < src.length) {
        const ch = advance()
        if (ch === "'") {
          if (peek() === "'") { advance(); value += "'"; continue }  // '' -> '
          break                        // lone quote closes the string
        }
        value += ch
      }
      tokens.push({ type: "String", text: value, start, line: tokLine, column: tokColumn })
      continue
    }
```

Notice the token's `text` is the *unquoted, unescaped* value — `O'Brien`, not `'O''Brien'`. The lexer does the un-escaping once, here, so no later stage has to know the quoting rules.

## Maximal munch: longest match wins

The operators `<`, `>`, and `!` each begin a token that might be one character or two: `<` or `<=`, `>` or `>=`, `!=`. The rule every lexer follows is **maximal munch** — take the longest token that matches. So when the cursor is on `<`, consume it, then peek: if the next character is `=`, consume that too and emit `LtEq`; otherwise emit `Lt`. Checking the two-character form first is what makes `age<=18` three tokens (`Ident`, `LtEq`, `Number`) rather than four (`Ident`, `Lt`, `Eq`, `Number`).

Run the lexer on a query that exercises the string escape and a two-character operator:

```console runnable
$ cat > recognise-demo.ts <<'EOF'
import { tokenize } from "./lexer.ts"

const sql = "SELECT * FROM t WHERE name = 'O''Brien' AND age <= 30"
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
EOF     ""
```

The `*` is its own `Star` token; the string came out as `O'Brien` with the doubled quote collapsed to one; `<=` is a single `LtEq`. Every token also carries a `start`, `line`, and `column` you cannot see in this view — the next lesson puts them to work.

```quiz
id: rt-keyword-lookup
question: "How does the lexer decide that `select` is a keyword but `users` is an identifier?"
options:
  - text: "It reads the whole word, then looks it up (lowercased) in a keyword table; a hit is that keyword, a miss is `Ident`"
    correct: true
  - "It matches each keyword's letters one at a time as it scans"
  - "Keywords must be uppercase; lowercase words are always identifiers"
  - "It asks the parser whether the word is a keyword"
explain: "The reader consumes a full identifier-shaped word and then consults `KEYWORDS[text.toLowerCase()]`. `select`/`SELECT`/`Select` all resolve to the `Select` keyword; `users` is absent from the table, so `?? \"Ident\"` makes it an identifier. The original casing is kept in `text`."
```

```quiz
id: rt-maximal-munch
question: "On the input `>=`, why does the lexer emit one `GtEq` token rather than a `Gt` followed by an `Eq`?"
options:
  - text: "Maximal munch: after consuming `>` it peeks, sees `=`, and takes the longer two-character operator"
    correct: true
  - "`>` and `=` are the same token type internally"
  - "The parser later merges adjacent `Gt` and `Eq` tokens"
  - "It emits `Gt` and `Eq`; `GtEq` does not exist"
explain: "The recogniser checks the two-character form first: having consumed `>`, it peeks for `=` and, finding it, consumes it and emits `GtEq`. Taking the longest valid token at each point is the maximal-munch rule."
```

## Mistakes

```mistakes
- **Checking the one-character operator before the two-character one.** Emit `Lt` the instant you see `<` and you can never form `<=`. Always peek for the longer form first, then fall back to the short one.
- **Lower-casing the token's `text` to match a keyword.** Match case-insensitively, yes — but on a *copy* (`text.toLowerCase()`), and store the original `text`. Overwriting `text` with the lowercased form loses what the user actually wrote, which error messages and round-tripping need.
- **Treating `''` inside a string as the end.** A doubled quote is an escaped single quote, not a close-then-reopen. Peek after a quote: another quote means "append one `'` and keep going"; anything else means the string is done.
- **Forgetting to append `EOF`.** Return the tokens without it and the parser has no end marker; the first thing the next module does is read `EOF`, so a lexer that omits it breaks the stage downstream, not itself.
- **Letting `isAlpha` include digits so identifiers can start with a number.** An identifier starts with a letter or underscore; digits are allowed only after the first character (`isAlphaNumeric`). Start the number reader on a leading digit instead, or `1name` becomes a strange identifier.
```

## Practice

```task
id: rt-tokenise-a-query
title: Tokenise a query and collapse a quoted escape
goal: |
  Work in `~/lab/a-lexer/recognise`. Create `lexer.ts` with the full `tokenize`
  from this lesson (the `TokenType` union, the `Token` interface, the keyword
  table, and the readers), then write `probe.ts` that imports `tokenize` and
  prints two lines: first, the token *types* for
  `SELECT * FROM t WHERE a <= 1` joined by spaces; second, the literal string
  `escape-ok` if tokenising `'O''Brien'` yields a single `String` token whose
  text is `O'Brien`, or `escape-bad` otherwise.

  The first line must read
  `Select Star From Ident Where Ident LtEq Number EOF` and the second must read
  `escape-ok`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/recognise
hints:
  - "The type stream is `tokenize(sql).map((t) => t.type).join(\" \")`."
  - "Maximal munch gives `a <= 1` the single `LtEq`, so the stream has nine entries including `EOF`."
  - 'Check the escape with `tok.type === "String" && tok.text === "O\x27Brien"` on the first token.'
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

  const KEYWORDS: Record<string, TokenType> = {
    select: "Select", from: "From", where: "Where", and: "And", or: "Or",
  }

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
        push(KEYWORDS[text.toLowerCase()] ?? "Ident", text); continue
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
