---
id: costs-and-trade-offs
title: "Costs and trade-offs"
summary: "Branding is not free: the brand is erased at runtime so it offers no runtime protection, every boundary where data enters the program — JSON, a database row, a network reply — hands you unbranded primitives that must be re-validated, and the constructors and `| null` returns add friction a plain primitive does not. This lesson shows the brand vanishing from the emitted JavaScript, the `TS2345` a freshly-parsed value triggers, and lays out where branding earns its keep (ids, units, validated strings, money) versus where it is ceremony you should skip."
minutes: 22
objectives:
  - "Confirm a brand is erased from the emitted JavaScript and the runtime `typeof`"
  - "See why a value from `JSON.parse` must be re-branded at the boundary"
  - "Weigh the friction of constructors and `| null` returns against the safety gained"
  - "Decide where branding pays off and where it is unnecessary ceremony"
  - "Know that a brand cannot be checked with `typeof` or `instanceof` at runtime"
sources:
  - title: "TypeScript Handbook: The Basics (type erasure)"
    url: https://www.typescriptlang.org/docs/handbook/2/basic-types.html
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The baseline on how TypeScript types are erased to produce JavaScript. A brand is a type, so it follows the same rule — nothing survives to runtime, which is the first cost this lesson weighs."
  - title: "TypeScript Handbook: Modules — verbatimModuleSyntax and emit"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: reference
    note: "Background on what the compiler emits. Relevant because a brand's whole cost-benefit rests on it being compile-time only; the module on [[runtime-validation]] covers re-establishing invariants at runtime boundaries."
---

## The brand is not there at runtime

The first cost is the flip side of the benefit: a brand is a type, and types are erased. At runtime a branded value is exactly its underlying primitive, with no tag, no wrapper, nothing to inspect. Check `typeof`:

```console runnable
$ mkdir -p ~/lab/branded-and-nominal-types/costs

$ cd ~/lab/branded-and-nominal-types/costs

$ cat > erase.ts <<'EOF'
declare const brand: unique symbol
type UserId = string & { [brand]: "UserId" }

const u = "u1" as UserId
console.log(typeof u)
EOF

$ node erase.ts
string
```

`typeof u` is `"string"` — there is no "UserId" at runtime to find. Emit the JavaScript and the brand is simply gone:

```console runnable
$ tsc --target es2022 erase.ts

$ cat erase.js
"use strict";
const u = "u1";
console.log(typeof u);
```

The `as UserId`, the `type` declaration, and the `declare const brand` all vanished; the emitted code is `const u = "u1"`. This has a sharp consequence: **you cannot check a brand at runtime.** There is no `if (typeof x === "UserId")` and no `x instanceof UserId`. A brand is a promise the compiler enforces while compiling and then forgets. If you need a runtime check, you need an actual runtime predicate — the brand does not provide one.

```quiz
id: ct-erased
question: "What is `typeof` of a branded string at runtime?"
options:
  - text: "`\"string\"` — the brand is erased, leaving the underlying primitive"
    correct: true
  - "`\"UserId\"` — the brand name is preserved"
  - "`\"object\"` — brands wrap the value"
  - "`\"symbol\"` — because the brand uses a symbol"
explain: "A brand exists only in the type system and is erased on compile. At runtime the value is its bare primitive, so `typeof` reports `\"string\"`. There is no runtime trace of the brand to inspect."
```

## Every boundary un-brands your data

The second cost shows up wherever data enters the program. `JSON.parse`, a database driver, a form submission, a `fetch` response — each hands you plain primitives, never branded ones. So a value that was carefully branded on the way out comes back unbranded on the way in, and the compiler will stop you from using it until you re-validate:

```console runnable
$ cat > parse.ts <<'EOF'
declare const brand: unique symbol
type UserId = string & { [brand]: "UserId" }

function lookupUser(id: UserId): string {
  return "user record for " + id
}

const parsed: { id: string } = JSON.parse('{"id":"u1"}')
lookupUser(parsed.id)
EOF

$ tsc --noEmit parse.ts
parse.ts(9,12): error TS2345: Argument of type 'string' is not assignable to parameter of type 'UserId'.
  Type 'string' is not assignable to type '{ [brand]: "UserId"; }'.
```

`TS2345` — `parsed.id` is a plain `string`, so it cannot go straight into `lookupUser`. This is the brand *working*, but it is also the brand's recurring tax: at every boundary you must route incoming data through a smart constructor to re-establish the brand. For one id that is a line of code; for a large payload of branded fields it is real plumbing. The honest trade is that this plumbing is where validation *should* happen anyway — the brand just makes skipping it a compile error rather than a silent bug.

## Where branding earns its keep

Weigh the friction — a constructor per brand, `| null` returns to thread, re-branding at boundaries — against what it buys. It pays off when a mix-up is both *easy* and *costly*:

- **Identifiers** that share a primitive — `UserId`, `OrderId`, `AccountId` — where swapping two is a plausible bug with real consequences.
- **Units** — meters versus feet, cents versus dollars, milliseconds versus seconds — where the representation is shared and the error is silent.
- **Validated strings** — `Email`, `Url`, `NonEmptyString` — where the brand certifies a check ran, so downstream code need not re-check.
- **Values with an invariant** — a positive integer, a normalized path — where the constructor is the one place the invariant is established.

It is *not* worth it for throwaway scripts, for a value used once near where it is created, or where a small class with real methods models the thing better. Branding is a targeted tool for primitives that are dangerous precisely because they are indistinguishable. Reach for it at the boundaries of a system and for its most confusable values, not everywhere.

```quiz
id: ct-worth-it
question: "Which situation most justifies a branded type?"
options:
  - text: "Two kinds of id that are both `string` and must never be passed in place of each other"
    correct: true
  - "A value used once, three lines after it is created"
  - "A one-off script you will delete tomorrow"
  - "An object that already has distinct named properties and methods"
explain: "Branding earns its cost when values share a representation but not a meaning and confusing them is both easy and harmful — classically, two id types that are both strings. For local, short-lived, or already-distinct values the ceremony outweighs the benefit."
```

```mistakes
- **Expecting runtime protection from a brand.** It is erased. `typeof` and `instanceof` cannot see it; a brand guards compile time only. For runtime safety, validate with a real predicate.
- **Forgetting to re-brand at boundaries.** Data from `JSON.parse`, a DB, or the network arrives unbranded. Route it through a constructor; the `TS2345` is the compiler reminding you to.
- **Branding everything.** Applied indiscriminately, the constructors and `| null` returns add friction without matching risk. Brand confusable, boundary-crossing, invariant-bearing values — not every primitive.
- **Using a brand where a class fits better.** If the value has behavior and several fields, a class with methods gives you nominal identity *and* a place for the logic. A brand is for lightweight primitives.
```

## Practice

```task
id: ct-erasure
title: Show the brand is erased
goal: |
  Work in `~/lab/branded-and-nominal-types/costs`. Write `gone.ts` with `declare const brand: unique symbol`, `type Sku = string & { [brand]: "Sku" }`, `const s = "sku-9" as Sku`, and `console.log(typeof s)`. Compile it to JavaScript and confirm the brand left no trace, then run it.

  Running the compiled JavaScript must print exactly:

  ```
  string
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/costs
hints:
  - 'Emit JS with `tsc --target es2022 gone.ts`, producing `gone.js`.'
  - 'The emitted `gone.js` should contain `const s = "sku-9"` with no brand.'
  - '`typeof s` is `string` at runtime.'
checks:
  - name: The emitted JavaScript dropped the brand
    run: cd /home/learner/lab/branded-and-nominal-types/costs && tsc --target es2022 gone.ts && grep -q 'const s = "sku-9"' gone.js && echo ok
    expect: ok
  - name: Running it reports the underlying primitive
    run: cd /home/learner/lab/branded-and-nominal-types/costs && node gone.ts
    expect: 'string'
solution: |
  cd ~/lab/branded-and-nominal-types/costs
  cat > gone.ts <<'EOF'
  declare const brand: unique symbol
  type Sku = string & { [brand]: "Sku" }

  const s = "sku-9" as Sku
  console.log(typeof s)
  EOF
  tsc --target es2022 gone.ts
  node gone.ts
```

```task
id: ct-rebrand
title: Re-brand a parsed value at the boundary
goal: |
  Still in `~/lab/branded-and-nominal-types/costs`, write `boundary.ts` with `declare const brand: unique symbol` and `type Sku = string & { [brand]: "Sku" }`, a smart constructor `function toSku(raw: string): Sku` returning `raw as Sku`, a function `label(s: Sku): string` returning `"SKU " + s`, a parsed `const data: { sku: string } = JSON.parse('{"sku":"sku-9"}')`, and a call that re-brands the parsed field: `console.log(label(toSku(data.sku)))`.

  The file must type-check (passing `data.sku` directly to `label` would be `TS2345`; routing it through `toSku` fixes it), and running it must print exactly:

  ```
  SKU sku-9
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/costs
hints:
  - 'A value from `JSON.parse` is a plain `string`; `label` wants a `Sku`.'
  - 'Route it through `toSku(data.sku)` to re-establish the brand.'
  - 'Then pass the result into `label`.'
checks:
  - name: The re-branding file type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/costs && tsc --noEmit boundary.ts && echo clean
    expect: clean
  - name: Running it labels the re-branded value
    run: cd /home/learner/lab/branded-and-nominal-types/costs && node boundary.ts
    expect: 'SKU sku-9'
solution: |
  cd ~/lab/branded-and-nominal-types/costs
  cat > boundary.ts <<'EOF'
  declare const brand: unique symbol
  type Sku = string & { [brand]: "Sku" }

  function toSku(raw: string): Sku {
    return raw as Sku
  }

  function label(s: Sku): string {
    return "SKU " + s
  }

  const data: { sku: string } = JSON.parse('{"sku":"sku-9"}')
  console.log(label(toSku(data.sku)))
  EOF
  node boundary.ts
```
