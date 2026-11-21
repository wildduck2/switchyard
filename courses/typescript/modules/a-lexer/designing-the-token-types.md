---
id: designing-the-token-types
title: "Designing the token types"
summary: "A token is data that the rest of the compiler reads all the time, so the type that you give it is one of the decisions that carry the most weight in the project. Model it as a discriminated union keyed on a token type, and every later `switch` narrows for free, with the compiler telling you when you missed a case. Model it loosely as a bag of strings, and every later stage pays for it. This lesson designs the `TokenType` union and the `Token` interface, shows the exhaustive narrowing that they unlock and proves that the compiler catches a missing case."
minutes: 24
objectives:
  - "Model the token kinds as a closed union of string literals"
  - "Define a `Token` interface that carries the type, the text and the position"
  - "Narrow on the type in a `switch` without casts"
  - "Use a `never` default to force exhaustiveness"
  - "Watch the compiler reject a switch that forgets a token kind"
sources:
  - title: "TypeScript Handbook: Discriminated Unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
  - title: "TypeScript Handbook: the never type and exhaustiveness"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
resources:
  - title: "TypeScript Handbook: Interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: reference
    note: "The reference for the object type syntax that the `Token` interface uses, including the optional and `readonly` members that you might add later."
  - title: "TypeScript Handbook: keyof and union exhaustiveness patterns"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: reference
    note: "Background for why a closed union of string literals is what makes the exhaustiveness check with a `never` default work at all."
---

## The type carries the design

Everything after the lexer reads tokens. The parser branches on them, and error messages quote them. The evaluator never sees them, but it inherits whatever shape they imposed. So the token type is not bookkeeping. It is the interface between the first stage and all the others. Get it right, and later code is a series of clean `switch` statements that the compiler checks for you. Get it loose, with `{ type: string, value: string }`, and every branch after it is a guess about strings that the compiler cannot help with.

The right shape here is a *discriminated union*, a set of object types that share one field, the discriminant, whose literal value tells them apart. You met the pattern in [[unions-and-literals]] and [[narrowing]]. A lexer is one of its most natural homes, because "a token is exactly one of a fixed list of kinds" is exactly what a union of literals says.

Start with the kinds. Our subset of SQL has a closed list of token types, known in advance, so model it as a union of string literals. Do not use `string`, which would allow any value and check nothing.

```console runnable
$ mkdir -p ~/lab/a-lexer/types

$ cd ~/lab/a-lexer/types

$ cat > tokentype.ts <<'EOF'
export type TokenType =
  | "Select" | "From" | "Where" | "And" | "Or"
  | "Ident" | "Number" | "String"
  | "Star" | "Comma" | "LParen" | "RParen"
  | "Eq" | "NotEq" | "Lt" | "Gt" | "LtEq" | "GtEq"
  | "EOF"
EOF

$ tsc --noEmit tokentype.ts && echo "type-checks"
type-checks
```

`tsc --noEmit` checks the file and writes nothing, and `&& echo` prints `type-checks` only when the check passes. The union has nineteen kinds, grouped by role.

- Five keywords, `Select`, `From`, `Where`, `And` and `Or`
- Three kinds of value, `Ident` for identifiers, `Number` and `String`
- Four pieces of punctuation, `Star`, `Comma`, `LParen` and `RParen`
- Six comparison operators, from `Eq` to `GtEq`
- The `EOF` that the lexer adds at the end

Because the type is a union of literals, `TokenType` has exactly nineteen values, and the compiler knows every one of them by name. That is what makes the exhaustiveness check later in this lesson possible.

## The Token interface

A token is more than its kind. It carries the text that it was cut from, and where in the source it started. You do not need the position yet, but you will want it the moment that you report an error, which is the subject of a later lesson. Bundle all of it into one interface.

```console runnable
$ cat > token.ts <<'EOF'
import type { TokenType } from "./tokentype.ts"

export interface Token {
  type: TokenType
  text: string
  start: number
  line: number
  column: number
}
EOF

$ tsc --noEmit token.ts && echo "type-checks"
type-checks
```

Four fields ride along with `type`.

- `text` is the exact slice of the source, such as `"SELECT"`, `"name"` or `">="`, kept as written, so that a keyword remembers its original casing and an identifier its spelling.
- `start` is the offset of the character where the token began, counted from `0`.
- `line` and `column` are the same position in human terms, both counted from `1`, which is what an error message needs to point at the problem.

The next lessons fill these in. The point now is that the shape is fixed here, once, and travels on every token.

The import names a file that ends in `.ts`, and a bare `tsc` accepts it, because `import type` brings in only types and disappears from the output. A value import from a `.ts` path, such as `import { tokenize } from "./lexer.ts"`, is different. A bare `tsc` stops it with TS5097 unless you pass `--allowImportingTsExtensions`. `tsx` and `node` run both kinds of import as written.

## Narrowing comes for free

This is the payoff. Because `type` is a literal discriminant, a `switch` on it narrows each `case` to that exact kind, with no casts and no `as`, and the compiler can tell when every kind is handled. Write a function that sorts each token type into a category, then run it over the types that the finished lexer produces for `SELECT age FROM users WHERE age >= 18`.

```console runnable
$ cat > describe.ts <<'EOF'
import type { TokenType } from "./tokentype.ts"

function category(type: TokenType): string {
  switch (type) {
    case "Select":
    case "From":
    case "Where":
    case "And":
    case "Or":
      return "keyword"
    case "Ident":
      return "identifier"
    case "Number":
    case "String":
      return "literal"
    case "Star":
    case "Comma":
    case "LParen":
    case "RParen":
    case "Eq":
    case "NotEq":
    case "Lt":
    case "Gt":
    case "LtEq":
    case "GtEq":
      return "operator"
    case "EOF":
      return "end of input"
    default: {
      const unreachable: never = type
      return unreachable
    }
  }
}

const types: TokenType[] = ["Select", "Ident", "From", "Ident", "Where", "Ident", "GtEq", "Number", "EOF"]
for (const type of types) {
  console.log(type.padEnd(7) + " -> " + category(type))
}
EOF

$ tsc --noEmit describe.ts && echo "type-checks"
type-checks

$ tsx describe.ts
Select  -> keyword
Ident   -> identifier
From    -> keyword
Ident   -> identifier
Where   -> keyword
Ident   -> identifier
GtEq    -> operator
Number  -> literal
EOF     -> end of input
```

Each line is one type from the `types` array, padded to seven characters by `padEnd(7)`, then the category that `category` returned for it.

The `default` branch is the interesting part. By the time control reaches it, every named `case` has been handled, so TypeScript has narrowed `type` down to `never`, the empty type with no values left. Assigning `type` to a variable annotated `never` is therefore fine, as long as nothing is left over. It is a tripwire.

## The tripwire fires

Take one case out by deleting `case "EOF"` and its `return`, and watch what the compiler does. Now `"EOF"` is a value that can still reach the `default`, so `type` there is `"EOF"`, not `never`, and the assignment is a type error.

```console runnable
$ cat > describe-broken.ts <<'EOF'
import type { TokenType } from "./tokentype.ts"

function category(type: TokenType): string {
  switch (type) {
    case "Select":
    case "From":
    case "Where":
    case "And":
    case "Or":
      return "keyword"
    case "Ident":
      return "identifier"
    case "Number":
    case "String":
      return "literal"
    case "Star":
    case "Comma":
    case "LParen":
    case "RParen":
    case "Eq":
    case "NotEq":
    case "Lt":
    case "Gt":
    case "LtEq":
    case "GtEq":
      return "operator"
    default: {
      const unreachable: never = type
      return unreachable
    }
  }
}

console.log(category("Select"))
EOF

$ tsc --noEmit describe-broken.ts
describe-broken.ts(28,13): error TS2322: Type '"EOF"' is not assignable to type 'never'.

$ tsx describe-broken.ts
keyword
```

The error is at line 28, column 13, which is `unreachable` in `const unreachable: never = type`. `Type '"EOF"' is not assignable to type 'never'` is the compiler telling you by name which kind you forgot. Add a token type to the union a year from now, and every exhaustive switch in the project fails to compile until you handle it.

The last command shows the other half of the story. `tsx` strips the types and runs the file without checking them, so it prints `keyword` as if nothing were wrong. Only `tsc` catches the missing case, which is why a project runs `tsc --noEmit` in its checks and does not rely on `tsx` alone.

That is the reason to spend a union of literals and a `never` default here, instead of a loose `string` and a hopeful `default: return "unknown"`. The loose version compiles without complaint and ships the bug.

```quiz
id: dtt-why-literal-union
question: "Why model `TokenType` as `\"Select\" | \"From\" | ... | \"EOF\"` instead of `string`?"
options:
  - text: "A closed union of literals lets the compiler narrow each case of a switch and prove that a switch handles every kind, because it knows the whole set, and `string` allows any value and checks nothing"
    correct: true
  - "A union of literals is faster at runtime than a string, because it compiles to numbers"
  - "`string` cannot be the type of an object field, because fields need literal types"
  - "Unions of literals take less memory in the compiled output, because they compile to an enum"
explain: "The kinds are a fixed, known list, so a union of literals captures exactly that and unlocks narrowing on a discriminated union and exhaustiveness checking. `string` would accept `\"Banana\"` as a token type and give the compiler nothing to check."
```

```quiz
id: dtt-never-default
question: "In the exhaustive switch, what makes `const unreachable: never = type` in the `default` branch useful?"
options:
  - text: "Once every case is handled, `type` narrows to `never`, because no value is left, and if a case is missing, `type` is still that leftover literal, so the assignment fails to compile"
    correct: true
  - "It throws an error at runtime for unknown token types, because `never` values cannot exist"
  - "It converts the token type to a string, because `never` is a kind of string"
  - "It is required syntax for any switch over a union, because the compiler rejects a switch without it"
explain: "The assignment compiles only when nothing is left to handle, so that the narrowed type is `never`. A forgotten case leaves a real literal in `type`, which cannot be assigned to `never`, so the compiler reports exactly the missing kind. It is an exhaustiveness check done at compile time."
```

## Mistakes

```mistakes
- **Typing `type` as `string`.** It compiles, and it throws away every guarantee that the union buys, with no narrowing in the `case` branches, no exhaustiveness and a free pass for `"Banana"`. The whole design rests on the type being a closed union.
- **Using a TypeScript `enum` for the kinds.** An `enum` looks tempting, but it emits code, and Node refuses to run a `.ts` file that declares one, because it only strips types. A union of string literals is information about types only, erases to nothing and runs everywhere. Prefer it here.
- **Writing `default: return "unknown"` instead of the `never` assignment.** The hopeful default swallows exactly the mistakes that the exhaustiveness check is meant to catch, and turns a compile error into a wrong category at runtime that nobody notices.
- **Trusting `tsx` to catch a type error.** `tsx` runs a file without checking its types, so a switch that misses a case still runs. Run `tsc --noEmit` to see the error.
- **Leaving the position fields off the token, to add them later.** `line`, `column` and `start` are cheap to carry from the first character and painful to rebuild afterwards. Put them on the interface now, even though the lesson on errors is what finally uses them.
```

## Practice

```task
id: dtt-model-and-narrow
title: Model the token kinds and narrow exhaustively
goal: |
  Work in `~/lab/a-lexer/types`. In a single file, `kinds.ts`, declare a `TokenType` union with at least `"Select"`, `"Ident"`, `"Number"` and `"EOF"`. Then write `label(type: TokenType): string` as a `switch` that returns `"keyword"` for `"Select"`, `"name"` for `"Ident"`, `"value"` for `"Number"` and `"end"` for `"EOF"`, with a `default` branch that assigns `type` to a `const` annotated `never`. End the file with `console.log(label("Select"))`.

  One check runs a bare `tsc --noEmit kinds.ts` and prints `ok` when it passes, which proves that the switch is exhaustive. The other runs `tsx kinds.ts` and prints `ok` when the output is exactly `keyword`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/types
hints:
  - "Keep everything in one file, so that `tsc --noEmit kinds.ts` needs no flags for imports."
  - "The `never` default type-checks only when every member of the union has a case."
  - 'The discriminant is the value itself here, so write `switch (type)` and then `case "Select":`.'
checks:
  - name: The exhaustive switch type-checks
    run: 'cd /home/learner/lab/a-lexer/types && tsc --noEmit kinds.ts && echo ok'
    expect: ok
  - name: label maps the keyword correctly
    run: 'cd /home/learner/lab/a-lexer/types && tsx kinds.ts | grep -qx "keyword" && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-lexer/types
  cat > kinds.ts <<'EOF'
  type TokenType = "Select" | "Ident" | "Number" | "EOF"

  function label(type: TokenType): string {
    switch (type) {
      case "Select":
        return "keyword"
      case "Ident":
        return "name"
      case "Number":
        return "value"
      case "EOF":
        return "end"
      default: {
        const unreachable: never = type
        return unreachable
      }
    }
  }

  console.log(label("Select"))
  EOF
  tsc --noEmit kinds.ts && tsx kinds.ts
```
