---
id: designing-the-token-types
title: "Designing the token types"
summary: "A token is data the rest of the compiler reads constantly, so the type you give it is one of the most load-bearing decisions in the whole project — model it as a discriminated union keyed on a token type and every later `switch` narrows for free and the compiler tells you when you have missed a case; model it loosely as a bag of strings and every later stage pays for it. This lesson designs the `TokenType` union and the `Token` interface, shows the exhaustive narrowing they unlock, and proves the compiler catches a missing case."
minutes: 24
objectives:
  - "Model the token kinds as a closed string-literal union"
  - "Define a `Token` interface carrying type, text, and position"
  - "Narrow on the `type` field in a `switch` without casts"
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
    note: "The reference for the object-type syntax the `Token` interface uses, including optional and readonly members you might add later."
  - title: "TypeScript Handbook: keyof and union exhaustiveness patterns"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: reference
    note: "Background for why a closed union of string literals is what makes the never-default exhaustiveness check work at all."
---

## The type carries the design

Everything downstream of the lexer reads tokens: the parser branches on them, error messages quote them, the evaluator never sees them but inherits whatever shape they imposed. So the token type is not bookkeeping — it is the interface between the first stage and all the rest. Get it right and later code is a series of clean `switch`es the compiler checks for you. Get it loose — `{ type: string, value: string }` — and every branch downstream is a stringly-typed guess the compiler cannot help with.

The right shape here is a **discriminated union**: a set of object types that share one field (the *discriminant*) whose literal value tells them apart. You met the pattern in [[unions-and-literals]] and [[narrowing]]; a lexer is one of its most natural homes, because "a token is exactly one of a fixed list of kinds" is precisely what a union of literals says.

Start with the kinds. There is a closed, known-in-advance list of token types in our SQL subset, so model it as a union of string literals — not `string`, which would allow any value and check nothing:

```console runnable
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

Eighteen kinds, grouped by role: five keywords, three value kinds (identifier, number, string), four pieces of punctuation, six comparison operators, and the synthetic `EOF`. Because the type is a union of literals, `TokenType` has exactly nineteen inhabitants and the compiler knows every one of them by name — which is what makes the exhaustiveness check later in this lesson possible.

## The Token interface

A token is more than its kind. It carries the **text** it was cut from, and **where** in the source it started — information you do not need yet but will want the moment you report an error (the subject of a later lesson). Bundle all of it into one interface:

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

$ tsc --noEmit --allowImportingTsExtensions token.ts && echo "type-checks"
type-checks
```

Four fields ride alongside the `type`. `text` is the exact source slice — `"SELECT"`, `"name"`, `">="` — kept verbatim so a keyword can remember its original casing and an identifier its spelling. `start` is the character offset where the token began. `line` and `column` are the same position in human terms (both 1-based), which is what an error message needs to point a finger. The next lessons fill these in; the point now is that the *shape* is fixed here, once, and travels on every token.

(That import uses `--allowImportingTsExtensions` because the specifier ends in `.ts`. Under TypeScript 7's default resolution a bare `tsc` rejects a `.ts` import path without that flag; when you *run* the file with `tsx` or `node` the extension is required and there is no flag to think about. The distinction bites again in later lessons — note it now.)

## Narrowing comes for free

Here is the payoff. Because `type` is a literal discriminant, a `switch` on it narrows each `case` to that exact kind — no casts, no `as`, and the compiler can tell when every kind is handled. Write a function that sorts each token type into a category:

```console runnable
$ cat > describe.ts <<'EOF'
import { tokenize } from "./lexer.ts"
import type { TokenType } from "./lexer.ts"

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

for (const t of tokenize("SELECT age FROM users WHERE age >= 18")) {
  console.log(t.type.padEnd(7) + " -> " + category(t.type))
}
EOF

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

(This imports the finished `lexer.ts` you build over the next lessons; here it is only the source of some real tokens to run `category` over.) The `default` branch is the interesting part. By the time control reaches it, every named `case` has been handled, so TypeScript has narrowed `type` down to `never` — the empty type, the one with no values left. Assigning `type` to a variable annotated `never` is therefore fine *as long as nothing is left over*. It is a tripwire.

## The tripwire fires

Pull one case out — delete `case "EOF"` — and watch what the compiler does. Now `"EOF"` is a value that can still reach the `default`, so `type` there is `"EOF"`, not `never`, and the assignment is a type error:

```console runnable
$ cat > describe-broken.ts <<'EOF'
import type { TokenType } from "./lexer.ts"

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

$ tsc --noEmit --allowImportingTsExtensions describe-broken.ts
describe-broken.ts(30,13): error TS2322: Type '"EOF"' is not assignable to type 'never'.
```

`Type '"EOF"' is not assignable to type 'never'` is the compiler telling you, by name, which kind you forgot. Add a token type to the union a year from now and every exhaustive switch in the project lights up at compile time until you handle it. That is the entire reason to spend a union of literals and a `never` default here rather than a loose `string` and a hopeful `default: return "unknown"` — the loose version compiles happily and ships the bug.

```quiz
id: dtt-why-literal-union
question: "Why model `TokenType` as `\"Select\" | \"From\" | ... | \"EOF\"` instead of `string`?"
options:
  - text: "A closed literal union lets the compiler narrow each switch case and prove a switch handles every kind; `string` allows any value and checks nothing"
    correct: true
  - "A literal union is faster at runtime than a string"
  - "`string` cannot be used as an object field type"
  - "Literal unions take less memory in the compiled output"
explain: "The kinds are a fixed, known list, so a literal union captures exactly that and unlocks discriminated-union narrowing and exhaustiveness checking. `string` would admit `\"Banana\"` as a token type and give the compiler nothing to check."
```

```quiz
id: dtt-never-default
question: "In the exhaustive switch, what makes `const unreachable: never = type` in the `default` branch useful?"
options:
  - text: "Once every case is handled, `type` narrows to `never`; if a case is missing, `type` is still that leftover literal and the assignment fails to compile"
    correct: true
  - "It throws a runtime error for unknown token types"
  - "It converts the token type to a string"
  - "It is required syntax for any switch over a union"
explain: "The assignment compiles only when nothing is left to handle (the narrowed type is `never`). A forgotten case leaves a real literal in `type`, which is not assignable to `never`, so the compiler reports exactly the missing kind — an exhaustiveness check done at compile time."
```

## Mistakes

```mistakes
- **Typing `type` as `string`.** It compiles, and it throws away every guarantee the union buys: no narrowing in `case` branches, no exhaustiveness, a free pass for `\"Banana\"`. The whole design rests on the type being a closed union.
- **Using a TypeScript `enum` for the kinds.** An `enum` looks tempting, but it emits runtime code and TypeScript 7's node strip-only execution refuses to run a file that declares one. A union of string literals is pure type-level information, erases to nothing, and runs everywhere. Prefer it here.
- **Writing `default: return \"unknown\"` instead of the `never` assignment.** The hopeful default swallows exactly the mistakes the exhaustiveness check is meant to catch, turning a compile error into a silently wrong category at runtime.
- **Leaving position fields off the token to add them later.** `line`, `column`, and `start` are cheap to carry from the first character and painful to reconstruct afterwards. Put them on the interface now even though the error lessons are what finally use them.
```

## Practice

```task
id: dtt-model-and-narrow
title: Model the token kinds and narrow exhaustively
goal: |
  Work in `~/lab/a-lexer/types`. In a single file `kinds.ts`, declare a
  `TokenType` union with at least `"Select"`, `"Ident"`, `"Number"`, and
  `"EOF"`, then write `label(type: TokenType): string` as a `switch` that
  returns `"keyword"` for `"Select"`, `"name"` for `"Ident"`, `"value"` for
  `"Number"`, and `"end"` for `"EOF"`, with a `default` branch that assigns
  `type` to a `const` annotated `never`. Finish the file with
  `console.log(label("Select"))`.

  It must type-check with a bare `tsc --noEmit kinds.ts` (proof the switch is
  exhaustive) and print `keyword` when run.
setup: |
  mkdir -p /home/learner/lab/a-lexer/types
hints:
  - "Keep everything in one file so `tsc --noEmit kinds.ts` needs no import flags."
  - "The `never` default only type-checks if every member of the union has a case."
  - 'The discriminant is the value itself here: `switch (type)`, then `case "Select":`.'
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
