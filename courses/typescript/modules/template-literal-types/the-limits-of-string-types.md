---
id: the-limits-of-string-types
title: "The limits of string types"
summary: "Template literal types are built at compile time, and that work has a budget. Interpolating a union of ten digits four times builds a union of ten thousand names, and the compiler accepts it. A fifth repeat asks for a hundred thousand, and the compiler stops with `TS2590`, a union too complex to represent. A recursive pattern over a string works for a word but stops near fifty characters with `TS2589`. This lesson pushes both limits until the compiler refuses, reads the exact errors and shows why an unbounded `${string}` placeholder stays a cheap pattern, so that you know which template designs scale and which do not."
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
    note: "The release that lets tail-recursive conditional types recurse much deeper before they reach the limit, because the compiler evaluates tail calls in a loop. It moves the point where `TS2589` appears but does not remove the limit."
  - title: "MDN: String"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String
    kind: docs
    note: "Runtime strings have none of these limits. The limits in this lesson apply only at compile time, to how large a type the checker will build."
---

## A union that multiplies

Every `${...}` placeholder that holds a union multiplies the size of the result. This is the cross product from the template-literal-type-syntax lesson, applied once for each placeholder. A union of the ten digits, interpolated four times, builds every four-digit code, which makes ten thousand members. The compiler accepts it:

```console runnable
$ cd ~/lab/template-literal-types

$ cat > four.ts <<'EOF'
type Digit = "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9"
type FourDigits = `${Digit}${Digit}${Digit}${Digit}`
const code: FourDigits = "0000"
EOF

$ tsc --noEmit four.ts
```

There are no errors. `FourDigits` is a real union of all ten thousand codes from `"0000"` to `"9999"`, and `"0000"` is one of them. Ten to the fourth power is a size that the checker will build. One more placeholder makes the count a hundred thousand:

```console runnable
$ cat > five.ts <<'EOF'
type Digit = "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9"
type FiveDigits = `${Digit}${Digit}${Digit}${Digit}${Digit}`
const code: FiveDigits = "00000"
EOF

$ tsc --noEmit five.ts
five.ts(2,19): error TS2590: Expression produces a union type that is too complex to represent.
```

`TS2590` means that the union is too complex to represent. The compiler refuses to build a template literal type with a hundred thousand or more members, and the fifth digit reaches that limit. Ninety thousand members still compile. The error points at the type definition on line 2, not at a use, because building the type is what failed. A five-digit code is not something to model as a union of every value.

```quiz
id: tlt-limit-explode
question: "`Digit` is a union of ten members. Why does `` `${Digit}${Digit}${Digit}${Digit}${Digit}` `` raise `TS2590` when four repeats do not?"
options:
  - text: "Each placeholder multiplies the union size, and five repeats of ten make 100,000 members, which reaches the compiler's limit"
    correct: true
  - "Five is an odd number of placeholders, which the compiler rejects"
  - "`Digit` is too large a union to interpolate even once"
  - "Template literals allow at most four placeholders"
explain: "A union placeholder produces the cross product. Ten digits repeated four times make 10,000 members. A fifth repeat makes 100,000, and the checker refuses to build a template literal union of 100,000 or more members, so it raises `TS2590`."
```

## Recursion has a depth ceiling

A template pattern can recurse. It matches one character and feeds the rest back through the same type, which is how you walk a whole string. When two `infer` placeholders sit next to each other, as in `` `${infer H}${infer T}` ``, the first one captures exactly one character and the second takes the rest. Splitting `"hello"` into its characters works:

```console runnable
$ cat > chars.ts <<'EOF'
type Chars<S extends string> = S extends `${infer H}${infer T}` ? [H, ...Chars<T>] : []
type Short = Chars<"hello">
const probe: Short = 0
EOF

$ tsc --noEmit chars.ts
chars.ts(3,7): error TS2322: Type 'number' is not assignable to type '["h", "e", "l", "l", "o"]'.
```

The reveal shows that `Chars<"hello">` is `["h", "e", "l", "l", "o"]`. The type recursed five times, taking one character per step, until the empty string reached the false branch and returned `[]`. Five levels are well within the limit. Recursion has a budget too, though, and the same type stops on a string of about a hundred characters:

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

`TS2589` means that the instantiation is excessively deep. The second error shows how far the compiler got before it gave up. The target tuple requires 50 elements, and its tail became `any` because the compiler could not finish. The compiler limits how deeply it instantiates nested types, and a type such as `Chars`, which wraps each recursive call in a tuple, uses up that budget near fifty levels. A longer string cannot be walked one character at a time this way. You can restructure the type into a tail-recursive form, which goes much deeper and which [[recursive-and-variadic-types]] covers, or you can do the job with a runtime loop.

```quiz
id: tlt-limit-depth
question: "A recursive template type over a 100-character string raises `TS2589`. What does that mean?"
options:
  - text: "The recursion went past the compiler's depth limit, so the compiler stopped instead of recursing forever"
    correct: true
  - "The string contained an illegal character"
  - "The type is correct, but the string is too long to store at runtime"
  - "Recursive template types are not allowed at all"
explain: "`TS2589`, 'excessively deep and possibly infinite', means the type recursed past the compiler's depth limit without terminating, which happens near fifty levels for a type that wraps each call in a tuple. The limit guards against infinite instantiation, and a long string walked one character per level reaches it."
```

## An open placeholder does not explode

After all that, you might expect `` `id-${string}` `` to be the worst case of all, because infinitely many strings match it. It is the opposite. An unbounded `${string}` or `${number}` is not a union. It is a pattern that the compiler stores as written, and it costs almost nothing to build:

```console runnable
$ cat > id.ts <<'EOF'
type Id = `id-${string}`
const a: Id = "id-anything-at-all"
const b: Id = "nope"
EOF

$ tsc --noEmit id.ts
id.ts(3,7): error TS2322: Type '"nope"' is not assignable to type '`id-${string}`'.
```

The error prints the type as the pattern `` `id-${string}` ``, not as a list, because there is nothing to list. `"id-anything-at-all"` matches the pattern and passes. `"nope"` does not start with `id-` and fails. The compiler checks a string against the shape, much as a regular expression does, so an open placeholder stays cheap no matter how many strings satisfy it. The expensive case is a finite union with a huge number of members, such as the five-digit codes, not an infinite pattern.

That gives you a design choice. When the valid strings are a short, closed set, such as a handful of event names or a few route prefixes, interpolate the small unions and let the compiler list them, so that it catches every typo. When the variable part is open, such as an id, a slug that a user typed or any free-form segment, leave it as `${string}` and match the fixed text around it. An enumerated union where a pattern belongs is what trips `TS2590`.

```mistakes
- **Interpolating a large union several times.** Each repeat multiplies the member count. Four placeholders over ten digits are fine, and five make 100,000 members and raise `TS2590`. Model a wide set of values as a pattern, not as a union of every value.
- **Walking a long string with recursion.** A recursive character splitter such as `Chars` stops near fifty levels with `TS2589`. Keep type-level string recursion to short, bounded inputs, and use a runtime loop for strings of any length.
- **Avoiding `${string}` because it matches infinitely many strings.** An open placeholder is a cheap pattern, not a union, and it never explodes. The costly type is a finite union with a huge number of members.
- **Treating `TS2590` and `TS2589` as bugs to work around.** They are signs that the type is the wrong shape for the job. Redesign it as a pattern, or move the work to runtime, instead of fighting the limit.
```

## Practice

```task
id: tlt-explode
title: Push a union past the complexity limit
goal: |
  Work in `~/lab/template-literal-types`. Write `explode.ts` with `type Letter = "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" | "j"` and a type that interpolates `Letter` five times, `` type Big = `${Letter}${Letter}${Letter}${Letter}${Letter}` ``. Add `const x: Big = "aaaaa"`.

  Run `tsc --noEmit explode.ts` and confirm that it raises `TS2590`, because the union is too complex to represent:

  ```
  explode.ts(2,12): error TS2590: Expression produces a union type that is too complex to represent.
  ```
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'Ten members interpolated five times make 100,000, which reaches the limit.'
  - 'The error code is `TS2590`.'
  - 'The error points at the type definition line, not the `const`.'
checks:
  - name: The union is too complex
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit explode.ts 2>&1 | grep -q 'TS2590' && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > explode.ts <<'EOF'
  type Letter = "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" | "j"
  type Big = `${Letter}${Letter}${Letter}${Letter}${Letter}`
  const x: Big = "aaaaa"
  EOF
  tsc --noEmit explode.ts
```

```task
id: tlt-open-pattern
title: Match an open pattern without exploding
goal: |
  Still in `~/lab/template-literal-types`, write `slug.ts` with `` type Slug = `post-${string}` ``, an open pattern. Add `const good: Slug = "post-hello-world"` and `const bad: Slug = "page-1"`.

  Run `tsc --noEmit slug.ts`. The file must raise exactly one error, on `bad`, and the error must print the type as the pattern `` `post-${string}` ``. That shows that the open placeholder did not expand into a union:

  ```
  slug.ts(3,7): error TS2322: Type '"page-1"' is not assignable to type '`post-${string}`'.
  ```
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The pattern is the literal `post-` followed by `${string}`.'
  - '`good` starts with `post-` and matches, and `bad` does not.'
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
