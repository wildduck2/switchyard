---
id: testing-the-lexer
title: "Testing the lexer"
summary: "A lexer is the most testable stage of a compiler. It is a pure function from a string to an array, with no state, no I/O and no dependencies, so it earns a thorough suite of tests cheaply, and that suite is what lets you change the scanner later without fear. This lesson writes Vitest tests over the finished `tokenize`. They check the stream of token types for a query, that keywords ignore case but keep their text, that the line and column survive a newline, that a doubled quote collapses and that an unterminated string throws a `LexError`."
minutes: 23
objectives:
  - "Test a pure tokenizer by comparing its output with an expected array"
  - "Assert a stream of token types with `toEqual`"
  - "Check the fields of one token, found by its type"
  - "Assert with `toThrow` that bad input throws a `LexError`"
  - "Read the summary of a Vitest run and a verbose run that names every test"
sources:
  - title: "Vitest: Getting Started"
    url: https://vitest.dev/guide/
  - title: "Vitest: expect (toEqual and toThrow)"
    url: https://vitest.dev/api/expect.html#toequal
  - title: "Crafting Interpreters: Scanning"
    url: https://craftinginterpreters.com/scanning.html#the-scanner-class
resources:
  - title: "Vitest: expect().toThrow"
    url: https://vitest.dev/api/expect.html#tothrow
    kind: reference
    note: "The matcher that asserts that a function throws, and how to narrow the assertion to one class of error or one message, which this lesson uses for the `LexError` case."
  - title: "Vitest: Command Line Interface"
    url: https://vitest.dev/guide/cli.html
    kind: reference
    note: "The flags behind `vitest run` and `--reporter=verbose`, the two forms that this lesson reads."
---

## Why the lexer is easy to test

Good tests need a function with a clear input, a clear output and nothing hidden in between. `tokenize` is exactly that. Hand it a string, and you get back an array of tokens, the same array for the same string every time. There is no file to read, no clock, no network and no global to reset, so there is nothing to mock and nothing to arrange. That makes the lexer the cheapest stage of the whole pipeline to cover well. The suite that you write here is what later lets you rewrite a reader or speed up the scanner and know in seconds whether you broke anything. [[testing]] covers Vitest in general, and this lesson applies it to the lexer.

The one design choice that matters is what to assert. Comparing whole token objects, with `start`, `line` and `column` included, makes a test that breaks every time that you touch the spacing of the input, so it tests the fixture more than the lexer. Assert the thing that each test is actually about instead.

- For structure, assert the stream of `type` values.
- For the escape, assert the `text` of one token.
- For positions, assert the `line` and `column` of one token.
- For errors, assert that the call throws.

Each test names one behavior.

## The suite

The tests run against the finished lexer from the lesson on positions and errors, so copy it into a new folder, then write the tests beside it. Each `test` states a behavior and checks it with focused assertions.

```console runnable
$ mkdir -p ~/lab/a-lexer/test

$ cd ~/lab/a-lexer/test

$ cp ~/lab/a-lexer/errors/lexer.ts .

$ cat > lexer.test.ts <<'EOF'
import { test, expect } from "vitest"
import { tokenize, LexError } from "./lexer.ts"

test("tokenizes a simple select", () => {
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
```

These commands print nothing. Now run the suite.

```console
$ vitest run

 RUN  v4.1.12 /home/learner/lab/a-lexer/test

 ✓ lexer.test.ts (5 tests) 2ms
   ✓ tokenizes a simple select 1ms
   ✓ keywords are case-insensitive but keep their original text 0ms
   ✓ tracks line and column across a newline 0ms
   ✓ collapses a doubled quote inside a string 0ms
   ✓ throws a LexError on an unterminated string 0ms

 Test Files  1 passed (1)
      Tests  5 passed (5)
   Start at  19:23:52
   Duration  70ms (transform 10ms, setup 0ms, import 15ms, tests 2ms, environment 0ms)
```

Read it from the top.

- `RUN  v4.1.12` names the version of Vitest, and the path after it is the folder where it looks for test files.
- `✓ lexer.test.ts (5 tests) 2ms` is the result for the file, with five tests that took 2 milliseconds in all.
- The five indented lines name each test by the first argument of its `test` call, with the time that it took. Vitest lists every test like this when the run has a single test file.
- `Test Files  1 passed (1)` counts files, and `Tests  5 passed (5)` counts tests. Five ran, and five passed, which is the line that matters.
- `Start at` is the clock time when the run began, and `Duration` is the time of the whole run, split into its parts in the parentheses. Both change on every run, so never assert on them.

## Reading the assertions

Each matcher is chosen for the shape that it checks.

- `toEqual` compares arrays and objects by value, element by element. It is the right matcher for the stream of token types, where `["Select", "Ident", ...]` must match deeply.
- `toBe` is strict equality, the right matcher for a single `type` string or a `line` number. On two arrays, it checks whether they are the same array in memory, so two separate arrays with the same contents fail it.
- `.find((t) => t.type === "From")!` pulls out the one token that a position test cares about. The `!` tells the compiler that the result is not `undefined`. If that were wrong, the next line would throw a `TypeError`, and the test would fail, which is an acceptable way for a test to fail.
- `toThrow(LexError)` asserts that the function throws, and that what it throws is a `LexError`. The argument is a function, `() => tokenize("'oops")`, so that Vitest can call it inside its own `try` and `catch`. Writing `expect(tokenize("'oops"))` would throw while the argument is evaluated, before `expect` ever runs.

## Seeing each test

With one test file, the default report already names every test. With several files, it keeps one line for each file, such as `✓ lexer.test.ts (5 tests) 2ms`, and hides the tests inside. To see every test by name in every case, ask for the verbose reporter.

```console
$ vitest run --reporter=verbose

 RUN  v4.1.12 /home/learner/lab/a-lexer/test

 ✓ lexer.test.ts > tokenizes a simple select 1ms
 ✓ lexer.test.ts > keywords are case-insensitive but keep their original text 0ms
 ✓ lexer.test.ts > tracks line and column across a newline 0ms
 ✓ lexer.test.ts > collapses a doubled quote inside a string 0ms
 ✓ lexer.test.ts > throws a LexError on an unterminated string 0ms

 Test Files  1 passed (1)
      Tests  5 passed (5)
   Start at  19:23:52
   Duration  70ms (transform 10ms, setup 0ms, import 14ms, tests 2ms, environment 0ms)
```

Each line is one `test`, written as the file, a `>` and the name of the test, with a check mark and its time. When a test fails, this is where you see which one, before the diff that says why. These five behaviors are a stream of types, keywords that ignore case, positions, the string escape and a thrown error. They are the ones most likely to break when you change a reader, which is exactly why they are worth pinning.

```quiz
id: ttl-why-stream-not-objects
question: "Why do these tests assert the stream of token types instead of comparing whole token objects?"
options:
  - text: "Asserting the types checks the behavior that the test is about, because whole objects carry positions that break on incidental spacing and test the fixture, not the lexer"
    correct: true
  - "Token objects cannot be compared with `toEqual`, because `toEqual` only works on strings"
  - "The type field is the only field that exists at test time, because positions are added later"
  - "Comparing objects is slower than comparing strings, because Vitest copies every object"
explain: "Each test should pin one behavior. The structure test cares about the sequence of kinds, so it asserts `.map((t) => t.type)`. Dragging `start`, `line` and `column` into every assertion makes tests fail when you reformat the input, which is noise, not signal. The position test checks positions, separately and deliberately."
```

```quiz
id: ttl-tothrow-closure
question: "Why is the argument to `expect(...).toThrow(LexError)` written as `() => tokenize(\"'oops\")` instead of `tokenize(\"'oops\")`?"
options:
  - text: "`toThrow` needs a function that it can call inside a `try` and `catch`, because passing the call directly throws before `expect` runs"
    correct: true
  - "`toThrow` only accepts arrow functions, because of a rule of the syntax"
  - "The closure makes the test run faster, because Vitest caches it"
  - "`tokenize` cannot be called with a string argument, because it expects tokens"
explain: "To observe a throw, Vitest must call the code itself. You hand it a function with no arguments that wraps the call, so that it controls when the call happens. `expect(tokenize(\"'oops\"))` would run the throwing call at once, before `expect` is even entered."
```

## Mistakes

```mistakes
- **Passing the result of the call to `toThrow` instead of a function.** `expect(tokenize(bad)).toThrow()` throws while the argument is evaluated, and the assertion never runs. Wrap the call, as in `expect(() => tokenize(bad)).toThrow(LexError)`.
- **Using `toBe` to compare the array of token types.** `toBe` checks whether two values are the same object, and two separate arrays with the same contents are not. Use `toEqual` for arrays and objects.
- **Asserting on the whole token, positions included, in a structure test.** It couples the test to incidental spacing. Map to `.type` for structure, and test positions in their own test with their own fixture.
- **Running plain `vitest` in a script.** In a terminal, plain `vitest` starts watch mode and stays open. It runs once only when its input is not a terminal or the `CI` variable is set. `vitest run` runs once everywhere and sets its exit code from the result, so it is the form for checks and CI jobs.
- **Naming the file without `.test`.** Vitest only collects files such as `*.test.ts` and `*.spec.ts`. A file called `lexer-tests.ts` is never picked up. When it is the only file, `vitest run` prints `No test files found, exiting with code 1`. Next to other test files, it is skipped without a word.
```

## Practice

```task
id: ttl-pin-the-stream
title: Pin the token stream and the error with Vitest
goal: |
  Work in `~/lab/a-lexer/test`. Create `lexer.ts` with the full `tokenize`, including `LexError`, then write `lexer.test.ts` with at least two tests. One asserts with `toEqual` that `tokenize("SELECT * FROM t")` maps to the stream of types `["Select", "Star", "From", "Ident", "EOF"]`. The other asserts with `toThrow` that `tokenize("'oops")` throws a `LexError`.

  Both checks run `vitest run`. One prints `ok` when the summary has a `Tests` line with a count that passed. The other prints `ok` when the output never mentions `failed`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/test
hints:
  - "Map to types before comparing, with `tokenize(sql).map((t) => t.type)`."
  - "Wrap the throwing call in a function, as in `expect(() => tokenize(\"'oops\")).toThrow(LexError)`."
  - "Name the file `lexer.test.ts`, so that Vitest finds it, and use `vitest run`, not plain `vitest`."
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
