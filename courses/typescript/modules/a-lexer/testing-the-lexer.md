---
id: testing-the-lexer
title: "Testing the lexer"
summary: "A lexer is the most testable stage of a compiler — it is a pure function from a string to an array, with no state, no I/O, and no dependencies — so it earns a thorough test suite cheaply, and that suite is what lets you change the scanner later without fear. This lesson writes Vitest tests over the finished `tokenize`: the token-type stream for a query, that keywords are case-insensitive but keep their text, that line and column are tracked across a newline, that a doubled quote collapses, and that an unterminated string throws a `LexError`."
minutes: 23
objectives:
  - "Test a pure tokeniser by comparing its output array to an expected one"
  - "Assert a token-type stream with `toEqual`"
  - "Check a specific token's fields found by type"
  - "Assert that bad input throws `LexError` with `toThrow`"
  - "Read the Vitest pass summary and a per-test verbose run"
sources:
  - title: "Vitest: Getting Started"
    url: https://vitest.dev/guide/
  - title: "Vitest: expect — toEqual and toThrow"
    url: https://vitest.dev/api/expect.html#toequal
  - title: "Crafting Interpreters: Scanning"
    url: https://craftinginterpreters.com/scanning.html#the-scanner-class
resources:
  - title: "Vitest: expect().toThrow"
    url: https://vitest.dev/api/expect.html#tothrow
    kind: reference
    note: "The matcher for asserting a function throws, and how to narrow the assertion to a specific error class or message — used here for the `LexError` case."
  - title: "Vitest: Command Line Interface"
    url: https://vitest.dev/guide/cli.html
    kind: reference
    note: "The flags behind `vitest run` and `--reporter=verbose`, the two forms this lesson reads."
---

## Why the lexer is easy to test

Good tests need a function with a clear input and a clear output and nothing hidden in between. `tokenize` is exactly that: hand it a string, get back an array of tokens; same string, same array, every time. There is no file to read, no clock, no network, no global to reset — so there is nothing to mock and nothing to arrange. That makes the lexer the cheapest stage of the whole pipeline to cover well, and the test suite you write here is what later lets you rewrite a reader or speed up the scanner and know in seconds whether you broke anything. (The [[testing]] module is the general treatment of Vitest; this lesson applies it to the artifact.)

The one design choice worth making is *what* to assert. Comparing whole token objects — `start`, `line`, `column`, and all — makes a test that breaks every time you touch spacing, testing the fixture more than the lexer. So assert the thing each test is actually about: for structure, the stream of `type`s; for the escape, one token's `text`; for positions, one token's `line` and `column`; for errors, that it throws. Each test names one behaviour.

## The suite

Write the tests beside the lexer. Each `test` states a behaviour and checks it with one focused assertion:

```console runnable
$ cd ~/lab/a-lexer/test

$ cat > lexer.test.ts <<'EOF'
import { test, expect } from "vitest"
import { tokenize, LexError } from "./lexer.ts"

test("tokenises a simple select", () => {
  const types = tokenize("SELECT name FROM users").map((t) => t.type)
  expect(types).toEqual(["Select", "Ident", "From", "Ident", "EOF"])
})

test("keywords are case-insensitive but keep their original text", () => {
  const [kw] = tokenize("select")
  expect(kw.type).toBe("Select")
  expect(kw.text).toBe("select")
})

test("tracks line and column across a newline", () => {
  const toks = tokenize("SELECT name\nFROM users")
  const from = toks.find((t) => t.type === "From")!
  expect(from.line).toBe(2)
  expect(from.column).toBe(1)
})

test("collapses a doubled quote inside a string", () => {
  const [str] = tokenize("'O''Brien'")
  expect(str.type).toBe("String")
  expect(str.text).toBe("O'Brien")
})

test("throws a LexError on an unterminated string", () => {
  expect(() => tokenize("'oops")).toThrow(LexError)
})
EOF

$ vitest run

 RUN  v4.1.12 /home/learner/lab/a-lexer/test

 Test Files  1 passed (1)
      Tests  5 passed (5)
   Start at  15:40:14
   Duration  487ms (transform 42ms, setup 0ms, import 63ms, tests 7ms, environment 0ms)
```

Five tests, five behaviours. `Tests  5 passed (5)` is the line that matters — five ran, five passed. (`Start at` and `Duration` change every run and are never anything to assert on.)

## Reading the assertions

Each matcher is chosen for the shape it checks:

- **`toEqual`** compares arrays and objects by value, element by element — the right matcher for the token-type stream, where `["Select", "Ident", ...]` must match deeply. (`toBe`, by contrast, is reference identity; two equal-looking arrays fail it.)
- **`toBe`** is strict equality for primitives — the right matcher for a single `type` string or a `line` number.
- **`.find((t) => t.type === "From")!`** pulls out the one token a position test cares about. The `!` tells the compiler the result is not `undefined`; if that assumption were wrong the test would throw, which is itself a failure — acceptable in a test.
- **`toThrow(LexError)`** asserts the function throws, *and* that what it throws is a `LexError`. Note the argument is a function, `() => tokenize("'oops")` — you pass the *call wrapped in a closure* so Vitest can invoke it inside a `try`/`catch`; writing `expect(tokenize("'oops"))` would throw before `expect` ever ran.

## Seeing each test

The default reporter collapses to a summary when it runs in a pipe. To see every test by name — useful while developing, and the form that shows precisely which behaviour broke — ask for the verbose reporter:

```console runnable
$ vitest run --reporter=verbose

 RUN  v4.1.12 /home/learner/lab/a-lexer/test

 ✓ lexer.test.ts > tokenises a simple select 2ms
 ✓ lexer.test.ts > keywords are case-insensitive but keep their original text 0ms
 ✓ lexer.test.ts > tracks line and column across a newline 0ms
 ✓ lexer.test.ts > collapses a doubled quote inside a string 0ms
 ✓ lexer.test.ts > throws a LexError on an unterminated string 0ms

 Test Files  1 passed (1)
      Tests  5 passed (5)
   Start at  15:40:33
   Duration  488ms (transform 95ms, setup 0ms, import 110ms, tests 5ms, environment 0ms)
```

Each line is one `test`, named by its first argument, with a green check. When a test fails this is where you see which one, before the diff that says why. These five behaviours — a stream, case-insensitive keywords, positions, the string escape, and a thrown error — are the ones most likely to break if you change a reader, which is exactly why they are the ones worth pinning.

```quiz
id: ttl-why-stream-not-objects
question: "Why do these tests assert the stream of token *types* rather than comparing whole token objects?"
options:
  - text: "Asserting the types checks the behaviour the test is about; comparing whole objects (with positions) breaks on incidental spacing and tests the fixture, not the lexer"
    correct: true
  - "Token objects cannot be compared with `toEqual`"
  - "The type field is the only field that exists at test time"
  - "Comparing objects is slower than comparing strings"
explain: "Each test should pin one behaviour. The structure test cares about the sequence of kinds, so it asserts `.map(t => t.type)`. Dragging `start`/`line`/`column` into every assertion makes tests fail when you reformat the input, which is noise, not signal. The position test checks positions, separately and deliberately."
```

```quiz
id: ttl-tothrow-closure
question: "Why is the argument to `expect(...).toThrow(LexError)` written as `() => tokenize(\"'oops\")` rather than `tokenize(\"'oops\")`?"
options:
  - text: "`toThrow` needs a function it can call inside a try/catch; passing the call directly would throw before `expect` runs"
    correct: true
  - "`toThrow` only accepts arrow functions by syntax rule"
  - "The closure makes the test run faster"
  - "`tokenize` cannot be called with a string argument"
explain: "To observe a throw, Vitest must invoke the code itself. You hand it a thunk — a zero-argument function wrapping the call — so it controls when the call happens. `expect(tokenize(\"'oops\"))` would evaluate the throwing call immediately, before `expect` is even entered."
```

## Mistakes

```mistakes
- **Passing the result of the call to `toThrow` instead of a function.** `expect(tokenize(bad)).toThrow()` throws during argument evaluation and the assertion never runs. Wrap it: `expect(() => tokenize(bad)).toThrow(LexError)`.
- **Using `toBe` to compare the token-type array.** `toBe` is reference identity; two separate arrays with the same contents are not the same reference and fail it. Use `toEqual` for arrays and objects.
- **Asserting on the whole token, positions included, in a structure test.** It couples the test to incidental spacing. Map to `.type` for structure, and test positions in their own test with their own fixture.
- **Running plain `vitest` in a check or CI job.** It starts watch mode and never exits. The one-shot `vitest run` is the form whose exit code reports pass or fail.
- **Naming the file without `.test`.** Vitest discovers `*.test.ts`; a file called `lexer-tests.ts` is never picked up and the suite silently does not run.
```

## Practice

```task
id: ttl-pin-the-stream
title: Pin the token stream and the error with Vitest
goal: |
  Work in `~/lab/a-lexer/test`. Create `lexer.ts` with the full `tokenize`
  (including `LexError`), then write `lexer.test.ts` with at least two tests:
  one asserting that `tokenize("SELECT * FROM t")` maps to the type stream
  `["Select", "Star", "From", "Ident", "EOF"]` with `toEqual`, and one
  asserting that `tokenize("'oops")` throws a `LexError` with `toThrow`.

  Running `vitest run` must report every test passing.
setup: |
  mkdir -p /home/learner/lab/a-lexer/test
hints:
  - "Map to types before comparing: `tokenize(sql).map((t) => t.type)`."
  - "Wrap the throwing call in a closure: `expect(() => tokenize(\"'oops\")).toThrow(LexError)`."
  - "Name the file `lexer.test.ts` so Vitest discovers it, and use `vitest run`, not plain `vitest`."
checks:
  - name: The Vitest suite runs and every test passes
    run: 'cd /home/learner/lab/a-lexer/test && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +[0-9]+ passed" && echo ok'
    expect: ok
  - name: No test failed
    run: 'cd /home/learner/lab/a-lexer/test && NO_COLOR=1 vitest run 2>&1 | grep -q "failed" && echo bad || echo ok'
    expect: ok
solution: |
  cd ~/lab/a-lexer/test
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
  cat > lexer.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { tokenize, LexError } from "./lexer.ts"

  test("maps a star select to its type stream", () => {
    const types = tokenize("SELECT * FROM t").map((t) => t.type)
    expect(types).toEqual(["Select", "Star", "From", "Ident", "EOF"])
  })

  test("throws a LexError on an unterminated string", () => {
    expect(() => tokenize("'oops")).toThrow(LexError)
  })
  EOF
  vitest run
```
