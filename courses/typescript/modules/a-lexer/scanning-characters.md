---
id: scanning-characters
title: "Scanning characters"
summary: "Every lexer is built on one small, plain engine, a cursor that walks the source one character at a time. It can look at the current character without consuming it, consume it to move on and keep a running line and column as it goes. This lesson builds that cursor, with `peek`, `advance`, a check for the end and the skipping of whitespace, and proves the position tracking by printing where each character that is not blank sits. Once the walk is right, recognizing tokens is only a matter of deciding what to do at each step."
minutes: 23
objectives:
  - "Hold the state of a scanner, which is the source, an index, a line and a column"
  - "Implement `peek` to look without consuming and `advance` to consume"
  - "Move the line and column correctly, and reset the column after a newline"
  - "Skip the whitespace between tokens without emitting anything"
  - "Confirm the position tracking against a known input of two lines"
sources:
  - title: "Crafting Interpreters: The scanner class"
    url: https://craftinginterpreters.com/scanning.html#the-scanner-class
  - title: "MDN: String length"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/length
  - title: "MDN: String indexing with bracket notation"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String#character_access
resources:
  - title: "MDN: String.prototype.slice"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/slice
    kind: reference
    note: "How the scanner later cuts the text of a token out of the source with `src.slice(start, pos)`, once it knows where the token starts and ends."
  - title: "Crafting Interpreters: lookahead"
    url: https://craftinginterpreters.com/scanning.html#reserved-words-and-identifiers
    kind: reference
    note: "Why one character of lookahead, which is `peek`, is enough for most lexers, and when a second one, `peekNext`, earns its place."
---

## The engine under every lexer

Strip a lexer of its rules, and what remains is a cursor over a string. It has a position that starts at the beginning, a way to look at the character there and a way to step past it. The rules, such as "a digit starts a number" or "a quote starts a string", are decisions made at the cursor. The cursor itself is simple and never changes. Build it well once, and the rest of the module is deciding what to do at each stop.

The state is four values.

- The source string, `src`, which never changes
- An index, `pos`, which is how far in the cursor is, starting at `0`
- A `line` and a `column`, which track the same spot in human terms, both starting at `1`

The line and column are there so that a later lesson can say "line 2, column 7" when something goes wrong, instead of "character 19". This is the cursor, as a set of closures over that state.

```console runnable
$ mkdir -p ~/lab/a-lexer/scan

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

Three operations carry the whole lexer.

- `peek` returns the character at the cursor without moving. It answers "what is here?", so that a rule can decide before it commits. When the index is past the end, it returns `""`, the empty string, which no real character equals, so a caller can test for the end of the input by comparing against it.
- `advance` consumes. It reads the current character, moves the index forward by one and returns what it read.
- `isAtEnd` is the condition that stops the loop.

`at` returns the current line and column as an object, so that code outside the closure can read them.

## Why advance owns the position

The one subtle part is that `advance`, and only `advance`, updates `line` and `column`, because the position changes exactly when a character is consumed, never when it is only looked at. The rule inside is short. If the character just consumed was a newline, the cursor has moved to the start of a new line, so `line` goes up by one and `column` goes back to `1`. Otherwise, the cursor has moved one column to the right on the same line. Keeping this in `advance` means that no caller ever has to remember to move the column. Step the cursor, and the bookkeeping follows.

`peek` must never touch the position. The moment that a look quietly consumes is the moment that operators of two characters and numbers of several digits break, because the code that decided "a number starts here" has already lost the first digit. Looks are free, and only `advance` costs a character.

## Skipping the gaps

Between tokens, there is usually whitespace, such as spaces, tabs, carriage returns and newlines, and the lexer emits nothing for it. It only steps past. Skipping is a loop of `peek` and `advance`, which consumes the current character while it is whitespace. Because `advance` keeps the position current, skipping a newline moves the line counter correctly, even though no token comes out of it.

Prove the walk and the counting with a run. This scanner steps through an input of two lines, skips the blanks and prints every character that is not blank, with the line and column where it sits.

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

Trace it against the input `ab\n c`.

1. `a` is the first character, at line 1, column 1.
2. `b` is at column 2.
3. The newline is whitespace. It is consumed, `line` becomes 2 and `column` goes back to 1, but nothing prints, because a newline is not a token.
4. The space at the start of the second line is consumed too, which moves the column to 2.
5. `c` prints at line 2, column 2, not column 1, because the space before it counts.

The counter survived a newline and a leading space without a single token, which is exactly what the recognizer in the next lesson relies on.

```quiz
id: sc-peek-vs-advance
question: "What is the difference between `peek` and `advance`?"
options:
  - text: "`peek` returns the current character without moving the cursor, and `advance` returns it and moves the cursor forward, because only consuming a character changes the position"
    correct: true
  - "`peek` moves forward by one and `advance` by two, because `advance` skips the character after"
  - "`peek` reads from the end of the string and `advance` from the start, because they walk in opposite directions"
  - "They are the same function under two names, because both return the current character"
explain: "`peek` is a look that consumes nothing, used to decide what to do. `advance` consumes. It returns the character and moves the index, and with it the line and column. Keeping looks free is what lets operators of two characters and numbers of several digits work."
```

```quiz
id: sc-newline-column
question: "When `advance` consumes a `\\n`, what happens to `line` and `column`?"
options:
  - text: "`line` goes up by one and `column` goes back to 1, because the next character starts a new line"
    correct: true
  - "Both `line` and `column` go up by one, because a newline is a character like any other"
  - "`column` goes up by one and `line` stays the same, because lines are counted elsewhere"
  - "Nothing changes, because newlines are ignored"
explain: "A newline ends the current line, so the next character begins a new line at column 1. `advance` encodes exactly that, with `line++` and `column = 1` on `\\n` and `column++` on anything else."
```

## Mistakes

```mistakes
- **Letting `peek` change the position.** If looking consumes, the rule that decided "a number starts here" has already eaten the first digit by the time that it reads the digits. Only `advance` moves the cursor, and `peek` only reads.
- **Moving the column inside the token readers instead of in `advance`.** Spread the update across callers, and one of them will forget, so your error messages drift by a character. Keep it in one place. Every consumed character goes through `advance`, and `advance` alone updates the line and column.
- **Resetting `column` to 0 after a newline.** Columns here count from 1, like those of an editor, so the first character of a line is column 1. Resetting to 0 puts every column in every error message off by one.
- **Indexing past the end without a guard.** `src[pos]` past the end is `undefined` at runtime, even though its type is `string`. Compare `peek()` against `""`, or check `isAtEnd`, before you act on it, or a stray `undefined` slips into the text of a token.
```

## Practice

```task
id: sc-line-col-at
title: Compute a line and column from an offset
goal: |
  Work in `~/lab/a-lexer/scan`. Write `linecol.ts`, which exports nothing and runs a demo. Define `lineColAt(src: string, index: number): string`, which walks `src` from the start up to `index`, not including it. A newline moves to the next line with the column back at 1, and any other character moves one column to the right. Both count from 1. Return `"line:column"`, and end the file with `console.log(lineColAt("ab\ncd", 3))`.

  Offset 3 in `"ab\ncd"` is the `c`, the first character of the second line. The check runs `tsx linecol.ts` and prints `ok` when the output is exactly `2:1`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/scan
hints:
  - "Start `line` and `column` at 1, and loop with `for (let i = 0; i < index; i++)`."
  - 'When `src[i] === "\n"`, run `line++` and `column = 1`, and otherwise run `column++`.'
  - 'Return a template string, `` return `${line}:${column}` ``.'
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
