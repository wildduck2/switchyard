---
id: positions-and-errors
title: "Positions and errors"
summary: "A lexer that only says \"something is wrong\" is almost useless. The value is in saying exactly where, which is why every token has carried a line and a column since the first lesson, and why a failure in the lexer should be a typed error that names its position. This lesson puts the position fields to work, adds a `LexError` that extends `Error` with a line and a column and throws it in the two ways that a scanner can fail, an unterminated string and a character that starts no token. Then it catches the error and reads it."
minutes: 24
objectives:
  - "Record the start offset, line and column of each token at the point where it begins"
  - "Define a `LexError` subclass that carries a line and a column"
  - "Throw on an unterminated string and on an unexpected character"
  - "Report the exact position of a failure in the lexer"
  - "Catch a `LexError` by narrowing with `instanceof`"
sources:
  - title: "MDN: Error and custom error subclasses"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error
  - title: "MDN: extends"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/extends
  - title: "TypeScript Handbook: instanceof narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#instanceof-narrowing
resources:
  - title: "MDN: throw"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/throw
    kind: reference
    note: "The statement that the lexer uses to stop and report a `LexError`, and why throwing a subclass of `Error` beats returning a magic value or a bare string."
  - title: "TypeScript: error handling and the unknown catch variable"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-4.html#defaulting-to-the-unknown-type-in-catch-variables---useunknownincatchvariables
    kind: reference
    note: "Why the caught value has the type `unknown` under strict settings and must be narrowed with `instanceof` before you can read its fields, which is the pattern at the end of this lesson."
---

## Positions were there all along

Every token that this module has produced carries three position fields, `start`, `line` and `column`, set at the moment that the token begins. That timing is the whole point. You capture the position before you consume the characters of the token, because by the time the reader finishes, the cursor has moved to the end of it. The pattern in the loop is three lines, run once for each token.

```ts
    const start = pos
    const tokLine = line
    const tokColumn = column
```

`start` is the offset of the character where the token begins. `tokLine` and `tokColumn` are its line and column, captured before the reader advances. `push` then stamps those three values on whatever token the reader emits.

This lesson works on the finished lexer. It is the lexer of the last lesson with three changes, a `LexError` class and two kinds of throw, which the sections below walk through. Write it in a new folder, then print the positions of a query of two lines. Every token gets a coordinate, including the `EOF` that the lexer adds, which sits just past the last character.

```console runnable
$ mkdir -p ~/lab/a-lexer/errors

$ cd ~/lab/a-lexer/errors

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

export class LexError extends Error {
  line: number
  column: number
  constructor(message: string, line: number, column: number) {
    super(`${message} (line ${line}, column ${column})`)
    this.name = "LexError"
    this.line = line
    this.column = column
  }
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
      throw new LexError("Unexpected character '!'", tokLine, tokColumn)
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
      while (true) {
        if (pos >= src.length) {
          throw new LexError("Unterminated string literal", tokLine, tokColumn)
        }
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

    throw new LexError("Unexpected character '" + c + "'", tokLine, tokColumn)
  }

  tokens.push({ type: "EOF", text: "", start: pos, line, column })
  return tokens
}
EOF

$ cat > positions-demo.ts <<'EOF'
import { tokenize } from "./lexer.ts"

const sql = "SELECT name\nFROM users"
for (const t of tokenize(sql)) {
  const text = JSON.stringify(t.text).padEnd(8)
  console.log(`${t.type.padEnd(7)} ${text} line ${t.line}, col ${t.column}`)
}
EOF

$ tsx positions-demo.ts
Select  "SELECT" line 1, col 1
Ident   "name"   line 1, col 8
From    "FROM"   line 2, col 1
Ident   "users"  line 2, col 6
EOF     ""       line 2, col 11
```

Read the coordinates against the query.

- `SELECT` opens at line 1, column 1.
- `name` is at column 8, after the six characters of `SELECT` and one space.
- The newline sends `FROM` to line 2, column 1, and `users` to column 6.
- `EOF` lands at line 2, column 11, one past the `s` of `users`.

These are the numbers that an error message quotes, so they have to be right, which is why `advance` has owned the arithmetic for the line and column since the lesson on scanning characters.

## A typed error with a position

When the scanner cannot form a token, it should fail loudly and precisely. The right shape for that is a class of its own, not a bare `throw "bad input"` and not a special value returned in place of tokens. Subclass `Error`, so that it works with `try` and `catch`, `instanceof` and stack traces like any other error, and add the two fields that a failure in the lexer needs.

```ts
export class LexError extends Error {
  line: number
  column: number
  constructor(message: string, line: number, column: number) {
    super(`${message} (line ${line}, column ${column})`)
    this.name = "LexError"
    this.line = line
    this.column = column
  }
}
```

The constructor folds the position into the readable `message`, so that a caught error prints usefully even when nobody inspects the fields. It also keeps `line` and `column` as structured data, for code that wants them, such as an editor that underlines the problem. Setting `this.name = "LexError"` is what makes the error print as `LexError: ...` instead of the inherited `Error: ...`.

You met subclasses of `Error` that carry structured fields in [[errors-and-result-types]]. A lexer is a textbook case for one, because the failure happens deep in a loop, and the only useful things to say about it are what went wrong and where.

## The two ways a scanner fails

A lexer of this size can fail in exactly two ways, and both become a `LexError`.

The first is an *unterminated string*, where a `'` opens a string and the input ends before a closing quote. The string reader loops until it finds the closing quote or runs out of input. Running out is the error, and the position that it reports is the opening quote, where the problem started, which is what a person wants to see.

```ts
    if (c === "'") {
      advance()
      let value = ""
      while (true) {
        if (pos >= src.length) {
          throw new LexError("Unterminated string literal", tokLine, tokColumn)
        }
        const ch = advance()
```

The loop of the last lesson ran `while (pos < src.length)` and quietly ended the string at the end of the input. Now it runs `while (true)` and throws when the input is gone before the closing quote.

The second is an *unexpected character*, one that starts no token at all, such as a `@`, a `#` or a `!` that is not part of `!=`. In the last lesson, the loop quietly skipped these, so that the demo always ran. The finished lexer refuses them. After every reader has had its chance, a character that is still there is an error, so the bare `advance()` at the bottom of the loop becomes a throw.

```ts
    throw new LexError("Unexpected character '" + c + "'", tokLine, tokColumn)
```

The `!` reader changes the same way. A `!` with `=` after it is still `NotEq`, and a `!` on its own now throws instead of being skipped.

```ts
      if (peek() === "=") { advance(); push("NotEq", "!="); continue }
      throw new LexError("Unexpected character '!'", tokLine, tokColumn)
```

Run all of them. This program tokenizes three bad inputs and one good one, catches each failure and prints it.

```console runnable
$ cat > error-demo.ts <<'EOF'
import { tokenize, LexError } from "./lexer.ts"

function show(src: string): void {
  try {
    tokenize(src)
    console.log("ok: " + JSON.stringify(src))
  } catch (e) {
    if (e instanceof LexError) {
      console.log("LexError: " + e.message)
    } else {
      throw e
    }
  }
}

show("SELECT name FROM 'users")
show("SELECT @ FROM t")
show("SELECT a FROM t WHERE a ! 1")
show("SELECT a FROM t WHERE a != 1")
EOF

$ tsx error-demo.ts
LexError: Unterminated string literal (line 1, column 18)
LexError: Unexpected character '@' (line 1, column 8)
LexError: Unexpected character '!' (line 1, column 25)
ok: "SELECT a FROM t WHERE a != 1"
```

- The first failure points at column 18, the opening quote of `'users`, after seventeen characters.
- The second points at column 8, the `@`.
- The third points at column 25, the lone `!` in `a ! 1`.
- The last query has `!=`, which is a real operator, so `tokenize` returns normally and `show` prints `ok:` with the query.

None of the messages makes you hunt, because the position is in the text.

## Catching it

The `catch` block shows the one TypeScript wrinkle. Under strict settings, the caught value `e` has the type `unknown`, not `Error`, because JavaScript lets you throw anything, so a `catch` cannot assume that it got an `Error`. You narrow with `instanceof` before you touch `e.message`. Inside `if (e instanceof LexError)`, the compiler knows that `e` is a `LexError` and lets you read `e.message`, `e.line` and `e.column`. Anything that is not a `LexError` is thrown again, because it is a bug that this code has no business swallowing. This is the narrowing with `instanceof` from [[type-guards-and-assertions]], doing real work at the boundary between your lexer and its caller.

```quiz
id: pe-position-timing
question: "Why does the loop capture `start`, `tokLine` and `tokColumn` before a reader consumes the characters of the token?"
options:
  - text: "Once the reader advances to the end of the token, the live position has moved, because consuming moves it, so the captured values keep where the token began"
    correct: true
  - "The compiler requires position variables to be declared first, because of the rules for `const`"
  - "It makes the reader run faster, because it reads the position once"
  - "`peek` resets the position, because looking rewinds the cursor, so it must be saved"
explain: "The coordinate of a token is where it starts, but the reader moves the cursor to the end of the token as it consumes. Capturing the position at the top of the pass freezes the start, and stamping it on the emitted token records the right spot."
```

```quiz
id: pe-catch-unknown
question: "In `catch (e) { ... }` under strict TypeScript, why must you write `if (e instanceof LexError)` before reading `e.message`?"
options:
  - text: "`e` has the type `unknown`, because anything can be thrown, and `instanceof` narrows it to `LexError`, so that its fields can be read"
    correct: true
  - "`instanceof` is required to catch the error at all, because `catch` ignores other values"
  - "`e.message` does not exist until the error is thrown again, because the message is built lazily"
  - "It converts the error into a string, because `instanceof` calls `toString`"
explain: "Strict mode gives a catch variable the type `unknown`, since a `throw` can carry any value. You narrow with `instanceof`, or another guard, to tell the compiler that it really is a `LexError` before you read `message`, `line` or `column`. Values that do not match are thrown again."
```

## Mistakes

```mistakes
- **Reporting the error at the current position of the cursor instead of the start of the token.** When an unterminated string fails, the cursor is at the end of the input. Pointing there says "column 40" when the unclosed quote that the user needs to find is at column 18. Report the captured start, not the live position.
- **Throwing a string or a plain object.** `throw "bad"` gives the caller no type to narrow on, no stack trace and no fields. Subclass `Error`, so that the failure behaves like every other error and carries its position as data.
- **Assuming that `catch (e)` gives you an `Error`.** It gives you `unknown`. Read `e.message` without narrowing, and the compiler stops you with TS18046, `'e' is of type 'unknown'`, correctly, because the thrown value might be a number. Guard with `instanceof` first.
- **Swallowing every error in the `catch`.** Catching a `LexError` is deliberate. Catching everything and logging it hides real bugs, such as a `TypeError` in your own reader. Throw again anything that is not the error you meant to handle.
- **Forgetting `this.name`.** Without `this.name = "LexError"`, the error prints as `Error: ...`, which misleads in a log that mixes kinds of errors. Set it in the constructor.
```

## Practice

```task
id: pe-throw-and-locate
title: Throw a LexError with a position and read the line of a token
goal: |
  Work in `~/lab/a-lexer/errors`. Create `lexer.ts` with the full `tokenize`, including the `LexError` class, which extends `Error` and carries `line` and `column`, a throw on an unterminated string and a throw on an unexpected character. Then write `probe.ts`, which prints two lines. The first is the position of the `From` token in `SELECT *\nFROM t`, written as `From@<line>:<column>`. The second is `lexerror` when tokenizing `name = 'oops` throws a `LexError`, and `other` when it throws anything else.

  Both checks run `tsx probe.ts`. One prints `ok` when a line is exactly `From@2:1`. The other prints `ok` when a line is exactly `lexerror`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/errors
hints:
  - 'Find the token with `tokenize(sql).find((t) => t.type === "From")!`.'
  - "Wrap the failing `tokenize` in `try` and `catch`, and test `e instanceof LexError`."
  - "The string in `name = 'oops` has no closing quote, so the reader reaches the end of the input and throws."
checks:
  - name: The From token reports line 2, column 1
    run: 'cd /home/learner/lab/a-lexer/errors && tsx probe.ts | grep -qx "From@2:1" && echo ok'
    expect: ok
  - name: An unterminated string throws a LexError
    run: 'cd /home/learner/lab/a-lexer/errors && tsx probe.ts | grep -qx "lexerror" && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-lexer/errors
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

  export class LexError extends Error {
    line: number
    column: number
    constructor(message: string, line: number, column: number) {
      super(`${message} (line ${line}, column ${column})`)
      this.name = "LexError"
      this.line = line
      this.column = column
    }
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
        throw new LexError("Unexpected character '!'", tokLine, tokColumn)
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
        while (true) {
          if (pos >= src.length) {
            throw new LexError("Unterminated string literal", tokLine, tokColumn)
          }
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

      throw new LexError("Unexpected character '" + c + "'", tokLine, tokColumn)
    }

    tokens.push({ type: "EOF", text: "", start: pos, line, column })
    return tokens
  }
  EOF
  cat > probe.ts <<'EOF'
  import { tokenize, LexError } from "./lexer.ts"

  const from = tokenize("SELECT *\nFROM t").find((t) => t.type === "From")!
  console.log(`From@${from.line}:${from.column}`)

  try {
    tokenize("name = 'oops")
    console.log("no-error")
  } catch (e) {
    console.log(e instanceof LexError ? "lexerror" : "other")
  }
  EOF
  tsx probe.ts
```
