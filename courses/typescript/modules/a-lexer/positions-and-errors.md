---
id: positions-and-errors
title: "Positions and errors"
summary: "A lexer that only says \"something is wrong\" is almost useless; the value is in saying exactly where, which is why every token has carried a line and column since the first lesson and why a lexing failure should be a typed error that names its position. This lesson puts the position fields to work, adds a `LexError` that extends `Error` with a line and column, and throws it the two ways a scanner can fail — an unterminated string and a character that starts no token — then catches and reads the result."
minutes: 24
objectives:
  - "Record each token's start offset, line, and column at the point it begins"
  - "Define a `LexError` subclass carrying a line and column"
  - "Throw on an unterminated string and on an unexpected character"
  - "Report the exact position of a lexing failure"
  - "Catch a `LexError` with an `instanceof` narrowing"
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
    note: "The statement the lexer uses to stop and surface a `LexError`, and why throwing an `Error` subclass beats returning a magic value or a bare string."
  - title: "TypeScript: error handling and the unknown catch variable"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-4.html#defaulting-to-the-unknown-type-in-catch-variables---useunknownincatchvariables
    kind: reference
    note: "Why the caught value is typed `unknown` under strict settings and must be narrowed with `instanceof` before you can read its fields — the pattern used at the end of this lesson."
---

## Positions were there all along

Every token this module has produced carries three position fields — `start`, `line`, and `column` — set at the moment the token begins. That timing is the whole point: you capture the position *before* consuming the token's characters, because by the time the reader finishes, the cursor has moved to the end. The pattern in the loop is three lines, run once per token:

```console
    const start = pos          // character offset where this token begins
    const tokLine = line       // its line, captured before the reader advances
    const tokColumn = column    // its column, likewise
```

Those locals are then stamped onto whatever token the readers emit. Print them and the stream gains a coordinate for every piece — including the synthetic `EOF`, which sits at the position just past the last character:

```console runnable
$ cd ~/lab/a-lexer/errors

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

Read the coordinates against the two-line query. `SELECT` opens at line 1, column 1. `name` is at column 8 — after `SELECT` (six characters) and one space. The newline sends `FROM` to line 2, column 1, and `users` to column 6. `EOF` lands at line 2, column 11, one past the `s` of `users`. These are the numbers an error message quotes, so they have to be right; this is why `advance` has owned the line and column arithmetic since the scanning lesson.

## A typed error with a position

When the scanner cannot form a token, it should fail loudly and precisely. The right shape for that is a dedicated error class, not a bare `throw "bad input"` and not a returned sentinel. Subclass `Error` so it works with `try`/`catch`, `instanceof`, and stack traces like any other error, and add the two fields a lexing failure needs:

```console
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

The constructor folds the position into the human-readable `message` — so a caught error prints usefully even if nobody inspects the fields — while also keeping `line` and `column` as structured data for code that wants to, say, underline the offending span in an editor. Setting `this.name = "LexError"` is what makes the message read `LexError: ...` rather than the inherited `Error: ...`.

(You met subclassing `Error` and carrying structured fields in [[errors-and-result-types]]. A lexer is a textbook case for it: the failure is deep in a loop, and the only useful thing to say about it is *what* went wrong and *where*.)

## The two ways a scanner fails

There are exactly two failures a lexer this size can hit, and both become a `LexError`.

The first is an **unterminated string**: a `'` opens a string and the input ends before a closing quote. The string reader loops until it finds the closing quote or runs out of input; if it runs out, that is the error, and the position it reports is the *opening* quote — where the problem started, which is what a human wants to see:

```console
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
      ...
```

The second is an **unexpected character**: something that starts no token at all — a `@`, a `#`, a stray `!` that is not part of `!=`. In the recognising lesson the loop quietly skipped these to keep the demo running; the real lexer refuses them. After every reader has had its chance, a character still sitting there is an error:

```console
    throw new LexError("Unexpected character '" + c + "'", tokLine, tokColumn)
```

Run both. This program tokenises two bad inputs, catches each failure, and prints it:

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
EOF

$ tsx error-demo.ts
LexError: Unterminated string literal (line 1, column 18)
LexError: Unexpected character '@' (line 1, column 8)
```

The first failure points at column 18 — the opening quote of `'users`, seventeen characters in. The second points at column 8 — the `@`. Neither message makes you hunt; the position is in the text.

## Catching it

The `catch` block shows the one TypeScript wrinkle. Under strict settings the caught value `e` is typed `unknown`, not `Error` — because in JavaScript you can throw anything, a `catch` cannot assume it got an `Error`. So you narrow with `instanceof` before touching `e.message`: inside `if (e instanceof LexError)`, the compiler knows `e` is a `LexError` and lets you read `e.message`, `e.line`, and `e.column`. Anything that is *not* a `LexError` is re-thrown, because it is a bug this code has no business swallowing. This is the same `instanceof` narrowing from [[type-guards-and-assertions]], doing real work at the boundary between your lexer and its caller.

```quiz
id: pe-position-timing
question: "Why does the loop capture `start`, `tokLine`, and `tokColumn` *before* a reader consumes the token's characters?"
options:
  - text: "Once the reader advances to the end of the token, the live position has moved; the captured values preserve where the token began"
    correct: true
  - "The compiler requires position variables to be declared first"
  - "It makes the reader run faster"
  - "`peek` resets the position, so it must be saved"
explain: "A token's coordinate is where it starts, but the reader moves the cursor to the token's end as it consumes. Capturing the position at the top of the iteration freezes the start; stamping it onto the emitted token records the right spot."
```

```quiz
id: pe-catch-unknown
question: "In `catch (e) { ... }` under strict TypeScript, why must you write `if (e instanceof LexError)` before reading `e.message`?"
options:
  - text: "`e` is typed `unknown` because anything can be thrown; `instanceof` narrows it to `LexError` so its fields are accessible"
    correct: true
  - "`instanceof` is required to catch the error at all"
  - "`e.message` does not exist until the error is re-thrown"
  - "It converts the error into a string"
explain: "Strict mode types a catch variable as `unknown`, since a `throw` can carry any value. You narrow with `instanceof` (or another guard) to tell the compiler it really is a `LexError` before accessing `message`/`line`/`column`; non-matching values are re-thrown."
```

## Mistakes

```mistakes
- **Reporting the error at the cursor's current position instead of the token's start.** When an unterminated string fails, the cursor is at end-of-input; pointing there says \"column 40\" when the unclosed quote the user needs to find is at column 18. Report the captured start position, not the live one.
- **Throwing a string or a plain object.** `throw \"bad\"` gives the caller no type to narrow on, no stack trace, and no fields. Subclass `Error` so the failure behaves like every other error and carries its position as data.
- **Assuming `catch (e)` gives you an `Error`.** It gives you `unknown`. Read `e.message` without narrowing and the compiler stops you — correctly, because the thrown value might be a number. Guard with `instanceof` first.
- **Swallowing every error in the `catch`.** Catching a `LexError` is deliberate; catching *everything* and logging it hides real bugs (a `TypeError` in your own reader). Re-throw anything that is not the error you meant to handle.
- **Forgetting `this.name`.** Without `this.name = \"LexError\"` the message prints as `Error: ...`, which is misleading in a log that mixes error kinds. Set it in the constructor.
```

## Practice

```task
id: pe-throw-and-locate
title: Throw a positioned LexError and read a token's line
goal: |
  Work in `~/lab/a-lexer/errors`. Create `lexer.ts` with the full `tokenize`
  including the `LexError` class (extending `Error`, carrying `line` and
  `column`), a throw on an unterminated string, and a throw on an unexpected
  character. Then write `probe.ts` that prints two lines: first, the `From`
  token's position in `SELECT *\nFROM t` as `From@<line>:<column>`; second, the
  literal `lexerror` if tokenising `name = 'oops` throws a `LexError`, or
  `other` if it throws anything else.

  The first line must read `From@2:1` and the second `lexerror`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/errors
hints:
  - 'Find the token with `tokenize(sql).find((t) => t.type === "From")!`.'
  - "Wrap the failing `tokenize` in `try`/`catch` and test `e instanceof LexError`."
  - 'The unterminated string in `name = \x27oops` has no closing quote, so the reader hits end-of-input and throws.'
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
        push(KEYWORDS[text.toLowerCase()] ?? "Ident", text); continue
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
