---
id: scanning-characters
title: "Scanning characters"
summary: "Every lexer is built on one small, boring engine: a cursor that walks the source one character at a time, can look at the current character without consuming it, consume it to move on, and keep a running line and column as it goes. This lesson builds that cursor — `peek`, `advance`, an end check, and whitespace skipping — and proves the position tracking by printing where each non-blank character sits, because once the walk is right, recognising tokens is just deciding what to do at each step."
minutes: 23
objectives:
  - "Hold scanner state: the source, an index, a line, and a column"
  - "Implement `peek` to inspect without consuming and `advance` to consume"
  - "Advance line and column correctly, resetting column on a newline"
  - "Skip whitespace between tokens without emitting anything"
  - "Confirm position tracking against a known multi-line input"
sources:
  - title: "Crafting Interpreters: Scanning — the scanner loop"
    url: https://craftinginterpreters.com/scanning.html#the-scanner-class
  - title: "MDN: String length"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/length
  - title: "MDN: String indexing with bracket notation"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String#character_access
resources:
  - title: "MDN: String.prototype.slice"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/slice
    kind: reference
    note: "How the scanner will later cut a token's text out of the source once it knows the start and end offsets — `src.slice(start, pos)`."
  - title: "Crafting Interpreters: lookahead"
    url: https://craftinginterpreters.com/scanning.html#reserved-words-and-identifiers
    kind: reference
    note: "Why one character of lookahead (`peek`) is enough for most lexers and when a second (`peekNext`) earns its place."
---

## The engine under every lexer

Strip a lexer of its rules and what remains is a cursor over a string: a position that starts at the beginning, a way to look at the character sitting there, and a way to step past it. The rules — "a digit starts a number", "a quote starts a string" — are decisions made *at* the cursor; the cursor itself is dumb and never changes. Build it well once and the rest of the module is deciding what to do at each stop.

The state is four values. The **source** string never changes. An **index** (`pos`) is how far in we are, starting at `0`. A **line** and a **column** track the same spot in human terms, both starting at `1`, so that when something goes wrong a later lesson can say "line 2, column 7" instead of "character 19". Here is the cursor as a set of closures over that state:

```console runnable
$ cd ~/lab/a-lexer/scan

$ cat > cursor.ts <<'EOF'
export function makeCursor(src: string) {
  let pos = 0
  let line = 1
  let column = 1

  const isAtEnd = (): boolean => pos >= src.length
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

  return { isAtEnd, peek, advance, at: () => ({ line, column }) }
}
EOF

$ tsc --noEmit cursor.ts && echo "type-checks"
type-checks
```

Three operations carry the whole lexer. **`peek`** returns the character at the cursor *without moving* — it answers "what is here?" so a rule can decide before committing. When the index is past the end it returns `""`, the empty string, which no real character equals, so callers can test for end-of-input by comparing against it. **`advance`** consumes: it reads the current character, steps the index forward by one, and returns what it read. **`isAtEnd`** is the loop's stop condition.

## Why advance owns the position

The one subtle part is that `advance` — and only `advance` — updates `line` and `column`, because the position changes exactly when a character is consumed, never when it is merely peeked. The rule inside is short: if the character we just consumed was a newline, we have moved to the start of a new line, so `line` goes up by one and `column` resets to `1`; otherwise we have moved one column to the right on the same line. Keeping this in `advance` means no caller ever has to remember to bump the column — step the cursor and the bookkeeping follows.

`peek` must never touch the position. The moment a "look" quietly consumes is the moment two-character operators and multi-digit numbers break, because the code that decided "this is the start of a number" has already lost the first digit. Looks are free; only `advance` costs a character.

## Skipping the gaps

Between tokens there is usually whitespace — spaces, tabs, carriage returns, newlines — and the lexer emits nothing for it; it just steps past. Skipping is a loop of `peek` and `advance`: while the current character is whitespace, consume it. Because `advance` keeps the position current, skipping a newline correctly moves the line counter even though no token comes out of it.

Prove the walk and the counting with a run. This scanner steps through a two-line input, skips the blanks, and prints every non-blank character with the line and column it sits at:

```console runnable
$ cat > scan-demo.ts <<'EOF'
function scanPositions(src: string): void {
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
    console.log(`'${c}' at line ${line}, column ${column}`)
    advance()
  }
}

scanPositions("ab\n c")
EOF

$ tsx scan-demo.ts
'a' at line 1, column 1
'b' at line 1, column 2
'c' at line 2, column 2
```

Trace it against the input `ab\n c`. `a` is the first character of line 1, column 1. `b` is column 2. Then the newline is whitespace: it is consumed, `line` becomes 2 and `column` resets to 1 — but nothing prints, because a newline is not a token. The space on the second line is consumed too, moving column to 2. Then `c` prints at line 2, column 2 — not column 1, because the space ahead of it counts. The counter survived a newline and a leading space without a single token being emitted, which is exactly what the recogniser in the next lesson relies on.

```quiz
id: sc-peek-vs-advance
question: "What is the difference between `peek` and `advance`?"
options:
  - text: "`peek` returns the current character without moving the cursor; `advance` returns it and steps the cursor (and position) forward"
    correct: true
  - "`peek` moves forward by one; `advance` moves forward by two"
  - "`peek` reads from the end of the string; `advance` reads from the start"
  - "They are the same; `advance` is just an alias"
explain: "`peek` is a non-consuming look used to decide what to do; `advance` consumes, returning the character and moving the index (and, with it, the line/column). Keeping looks free is what lets two-character operators and multi-digit numbers work."
```

```quiz
id: sc-newline-column
question: "When `advance` consumes a `\\n`, what happens to `line` and `column`?"
options:
  - text: "`line` increases by one and `column` resets to 1"
    correct: true
  - "Both `line` and `column` increase by one"
  - "`column` increases by one; `line` is unchanged"
  - "Nothing; newlines are ignored entirely"
explain: "A newline ends the current line, so the next character begins a fresh line at column 1. `advance` encodes exactly that: on `\\n`, `line++` and `column = 1`; on anything else, `column++`."
```

## Mistakes

```mistakes
- **Letting `peek` change the position.** If looking consumes, the rule that decided \"a number starts here\" has already eaten the first digit by the time it starts reading digits. Only `advance` moves the cursor; `peek` is read-only.
- **Bumping the column inside the token recognisers instead of in `advance`.** Spread the position update across callers and one of them will forget, and your error messages drift by a character. Centralise it: every consumed character goes through `advance`, and `advance` alone updates line and column.
- **Resetting `column` to 0 on a newline.** Columns here are 1-based, like an editor's — the first character of a line is column 1. Resetting to 0 puts every column off by one in every error message.
- **Indexing past the end without a guard.** `src[pos]` past the end is `undefined` at runtime even though its type is `string`; compare `peek()` against `\"\"` (or check `isAtEnd`) before acting on it, or a stray `undefined` slips into a token's text.
```

## Practice

```task
id: sc-line-col-at
title: Compute a line and column from an offset
goal: |
  Work in `~/lab/a-lexer/scan`. Write `linecol.ts` exporting nothing but
  running a demo: define `lineColAt(src: string, index: number): string` that
  walks `src` from the start up to (not including) `index`, counting a newline
  as "move to the next line, column back to 1" and any other character as
  "one column right", both 1-based, and returns `"line:column"`. Finish with
  `console.log(lineColAt("ab\ncd", 3))`.

  Offset 3 in `"ab\ncd"` is the `c` — the first character of the second line —
  so the program must print `2:1`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/scan
hints:
  - "Start `line` and `column` at 1 and loop `for (let i = 0; i < index; i++)`."
  - 'On `src[i] === "\n"` do `line++; column = 1`, otherwise `column++`.'
  - 'Return a template string: `return `${line}:${column}``.'
checks:
  - name: Offset 3 lands at line 2, column 1
    run: 'cd /home/learner/lab/a-lexer/scan && tsx linecol.ts | grep -qx "2:1" && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-lexer/scan
  cat > linecol.ts <<'EOF'
  function lineColAt(src: string, index: number): string {
    let line = 1
    let column = 1
    for (let i = 0; i < index; i++) {
      if (src[i] === "\n") {
        line++
        column = 1
      } else {
        column++
      }
    }
    return `${line}:${column}`
  }

  console.log(lineColAt("ab\ncd", 3))
  EOF
  tsx linecol.ts
```
