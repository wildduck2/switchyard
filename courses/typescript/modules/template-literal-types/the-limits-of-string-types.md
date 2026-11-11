---
id: the-limits-of-string-types
title: "The limits of string types"
summary: "Template literal types are built at compile time, and that work has a budget. Interpolating a union of ten digits four times builds a union of ten thousand names and the compiler is fine; a fifth repeat asks for a hundred thousand and it stops with `TS2590`, a union too complex to represent. Recursing a pattern over a string works for a word but hits a depth ceiling around fifty characters with `TS2589`. This lesson pushes both limits until the compiler refuses, reads the exact errors, and shows why an unbounded `${string}` placeholder stays a cheap pattern instead of exploding — so you know which template designs scale and which blow up."
minutes: 22
objectives:
  - "See a bounded union of template names explode as placeholders multiply"
  - "Read the `TS2590` error for a union type too complex to represent"
  - "Hit the recursion depth ceiling with `TS2589`"
  - "Understand why `${string}` and `${number}` stay patterns and do not explode"
  - "Choose a bounded union or an open pattern deliberately"
sources:
  - title: "TypeScript Handbook: Template Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html
  - title: "TypeScript Handbook: Recursive Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#recursive-conditional-types
resources:
  - title: "TypeScript 4.5: Tail-Recursion Elimination on Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-5.html
    kind: reference
    note: "The release that lets some recursive conditional types recurse far deeper before hitting the ceiling, by evaluating tail calls iteratively. It raises where `TS2589` bites but does not remove the limit."
  - title: "MDN: String"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String
    kind: docs
    note: "At runtime a string has no length limit like these. The ceilings in this lesson are purely compile-time budgets on how large a type the checker will build; the values themselves are unbounded."
---

## A union that multiplies

Every `${...}` placeholder that holds a union multiplies the size of the result — the cross product from the first lesson, applied again and again. A union of the ten digits, interpolated four times, builds every four-digit code: ten thousand members. The compiler handles it without complaint:

```console runnable
$ cd ~/lab/template-literal-types

$ cat > four.ts <<'EOF'
type Digit = "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9"
type FourDigits = `${Digit}${Digit}${Digit}${Digit}`
const code: FourDigits = "0000"
EOF

$ tsc --noEmit four.ts
```

No errors — `FourDigits` is a real union of all ten thousand codes from `"0000"` to `"9999"`, and `"0000"` is one of them. Ten digits to the fourth power is a size the checker will build. Add one more placeholder, though, and the count jumps to a hundred thousand:

```console runnable
$ cat > five.ts <<'EOF'
type Digit = "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9"
type FiveDigits = `${Digit}${Digit}${Digit}${Digit}${Digit}`
const code: FiveDigits = "00000"
EOF

$ tsc --noEmit five.ts
five.ts(2,19): error TS2590: Expression produces a union type that is too complex to represent.
```

`TS2590` — the union is too complex to represent. The compiler caps a union at about a hundred thousand members, and the fifth digit crosses it. The error points at the type definition on line 2, not at any use: building the type is what failed. A five-digit code is simply not something to model as an enumerated union of every value.

```quiz
id: tlt-limit-explode
question: "Why does `` `${Digit}${Digit}${Digit}${Digit}${Digit}` `` (ten-member `Digit`) raise `TS2590` while four repeats do not?"
options:
  - text: "Each placeholder multiplies the union size; five repeats of ten is 100,000 members, past the compiler's cap"
    correct: true
  - "Five is an odd number of placeholders, which the compiler rejects"
  - "`Digit` is too large a union to interpolate even once"
  - "Template literals allow at most four placeholders"
explain: "A union placeholder produces the cross product. Ten digits repeated four times is 10,000 members; a fifth repeat makes 100,000, which exceeds the roughly 100,000-member limit on how large a union the checker will represent, so it raises `TS2590`."
```

## Recursion has a depth ceiling

A template pattern can recurse — match one character, then feed the rest back through the same type — which is how you walk a whole string. Splitting `"hello"` into its characters works fine:

```console runnable
$ cat > chars.ts <<'EOF'
type Chars<S extends string> = S extends `${infer H}${infer T}` ? [H, ...Chars<T>] : []
type Short = Chars<"hello">
const probe: Short = 0
EOF

$ tsc --noEmit chars.ts
chars.ts(3,7): error TS2322: Type 'number' is not assignable to type '["h", "e", "l", "l", "o"]'.
```

The reveal shows `Chars<"hello">` is `["h", "e", "l", "l", "o"]` — the type recursed five times, peeling one character per step, until the empty string hit the false branch and returned `[]`. Five levels is nothing. But recursion is budgeted too: push the same type over a hundred-character string and it stops.

```console runnable
$ cat > deep.ts <<'EOF'
type Chars<S extends string> = S extends `${infer H}${infer T}` ? [H, ...Chars<T>] : []
type Long = Chars<"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">
const probe: Long = []
EOF

$ tsc --noEmit deep.ts
deep.ts(2,13): error TS2589: Type instantiation is excessively deep and possibly infinite.
deep.ts(3,7): error TS2322: Type '[]' is not assignable to type '["a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", "a", ... 17 more ..., any]'.
  Source has 0 element(s) but target requires 50.
```

`TS2589` — the instantiation is excessively deep. The second error is the tell: the compiler got fifty levels in (`target requires 50`) before giving up, and the tail of the tuple became `any` because it could not finish. The recursion ceiling for conditional types is around fifty by default. A string longer than that cannot be walked character by character this way — you would restructure the type, or accept that this is a job for a runtime loop, not the type system.

```quiz
id: tlt-limit-depth
question: "A recursive template type over a 100-character string raises `TS2589`. What does that mean?"
options:
  - text: "The recursion exceeded the compiler's depth ceiling (around 50), so it stopped rather than recurse forever"
    correct: true
  - "The string contained an illegal character"
  - "The type is correct but the string is too long to store at runtime"
  - "Recursive template types are not allowed at all"
explain: "`TS2589` — 'excessively deep and possibly infinite' — means the type recursed past the compiler's depth limit (about 50 levels) without terminating. It is a guard against infinite instantiation, and a long string walked one character per level trips it."
```

## An open placeholder does not explode

Given all that, you might expect `` `id-${string}` `` to be the worst case of all — infinitely many strings. It is the opposite. An unbounded `${string}` or `${number}` is not a union; it is a *pattern*, stored as itself, and it costs nothing to build:

```console runnable
$ cat > id.ts <<'EOF'
type Id = `id-${string}`
const a: Id = "id-anything-at-all"
const b: Id = "nope"
EOF

$ tsc --noEmit id.ts
id.ts(3,7): error TS2322: Type '"nope"' is not assignable to type '`id-${string}`'.
```

The error prints the type as the pattern `` `id-${string}` `` — not an enumeration, because there is nothing to enumerate. `"id-anything-at-all"` matches the pattern and passes; `"nope"` does not start with `id-` and fails. The compiler checks membership by matching the shape, the way a regular expression does, so an open placeholder stays cheap no matter how many strings satisfy it. The expensive case is the *finite but huge* union, like five digits — not the infinite but patterned one.

This is the design lever. When the valid strings are a short, closed set — a handful of event names, a few route prefixes — interpolate the small unions and let the compiler enumerate them; it will catch every typo. When the variable part is open — an id, a user-supplied slug, a freeform segment — leave it as `${string}` and match the fixed frame around it. Reaching for an enumerated union where a pattern belongs is what trips `TS2590`.

```mistakes
- **Interpolating a large union several times.** Each repeat multiplies the member count. A few placeholders over ten digits is fine; five is 100,000 and raises `TS2590`. Model wide value spaces as patterns, not enumerations.
- **Walking a long string with recursion.** A recursive character-splitter stops around fifty levels with `TS2589`. Keep type-level string recursion to short, bounded inputs; use a runtime loop for arbitrary length.
- **Fearing `${string}` as 'infinite'.** An open placeholder is a cheap pattern, not a union, and never explodes. The costly type is the finite-but-huge enumeration.
- **Treating `TS2590`/`TS2589` as bugs to work around.** They are signals that the type is the wrong shape for the job. Redesign toward a pattern or move the work to runtime rather than fighting the limit.
```

## Practice

```task
id: tlt-explode
title: Push a union past the complexity limit
goal: |
  Work in `~/lab/template-literal-types`. Write `explode.ts` with `type Pair = "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" | "j"` and a type that interpolates `Pair` five times: `type Big = ` `` `${Pair}${Pair}${Pair}${Pair}${Pair}` ``. Add `const x: Big = "aaaaa"`.

  Run `tsc --noEmit explode.ts` and confirm it raises `TS2590` — the union is too complex to represent.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'Ten members interpolated five times is 100,000 — past the cap.'
  - 'The error code is `TS2590`.'
  - 'The error points at the type definition line, not the `const`.'
checks:
  - name: The union is too complex
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit explode.ts 2>&1 | grep -q 'TS2590' && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > explode.ts <<'EOF'
  type Pair = "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" | "j"
  type Big = `${Pair}${Pair}${Pair}${Pair}${Pair}`
  const x: Big = "aaaaa"
  EOF
  tsc --noEmit explode.ts
```

```task
id: tlt-open-pattern
title: Match an open pattern without exploding
goal: |
  Still in `~/lab/template-literal-types`, write `slug.ts` with `type Slug = ` `` `post-${string}` `` `` — an open pattern. Add `const good: Slug = "post-hello-world"` and `const bad: Slug = "page-1"`.

  Run `tsc --noEmit slug.ts`. The file must raise exactly one error, on `bad`, showing the type printed as the pattern `` `post-${string}` `` — proof the open placeholder did not explode into a union.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The pattern is the literal `post-` followed by `${string}`.'
  - '`good` starts with `post-` and matches; `bad` does not.'
  - 'The error prints the type as the pattern, not an enumeration.'
checks:
  - name: Only the non-matching string fails, against the pattern
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit slug.ts 2>&1 | grep -qF 'post-${string}' && echo ok
    expect: ok
  - name: Exactly one error is raised
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit slug.ts 2>&1 | grep -c 'error TS'
    expect: "1"
solution: |
  cd ~/lab/template-literal-types
  cat > slug.ts <<'EOF'
  type Slug = `post-${string}`
  const good: Slug = "post-hello-world"
  const bad: Slug = "page-1"
  EOF
  tsc --noEmit slug.ts
```
