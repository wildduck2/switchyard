---
id: costs-and-trade-offs
title: "Costs and trade-offs"
summary: "Branding has costs. The brand is erased at runtime, so it gives no protection there. Every place where data enters the program, such as JSON, a database row or a network reply, hands you primitives without a brand, and they must be validated again. The constructors and `| null` returns add work that a plain primitive does not need. This lesson shows the brand disappearing from the emitted JavaScript and the `TS2345` error that a freshly parsed value causes. It then lists where branding is worth it, for ids, units, validated strings and money, and where it is extra code that you should skip."
minutes: 22
objectives:
  - "Confirm that a brand is erased from the emitted JavaScript and from the runtime `typeof`"
  - "See why a value from `JSON.parse` must be branded again where it enters the program"
  - "Weigh the work of constructors and `| null` returns against the safety that they add"
  - "Decide where branding pays off and where it is extra code with no benefit"
  - "Know that a brand cannot be checked with `typeof` or `instanceof` at runtime"
sources:
  - title: "TypeScript Handbook: The Basics (type erasure)"
    url: https://www.typescriptlang.org/docs/handbook/2/basic-types.html
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
resources:
  - title: "TypeScript Handbook: The Basics (erased types)"
    url: https://www.typescriptlang.org/docs/handbook/2/basic-types.html#erased-types
    kind: docs
    note: "The handbook section on erased types. It shows the compiler removing type annotations from its output, which is why a brand leaves nothing behind at runtime."
  - title: "Parse, don't validate"
    url: https://lexi-lambda.github.io/blog/2019/11/05/parse-don-t-validate/
    kind: article
    note: "Alexis King's essay on turning a check at the boundary into a type. A value that was checked once carries the proof in its type, which is the reason to pay the costs that this lesson lists."
---

## The brand is not there at runtime

The first cost comes from the same fact as the benefit. A brand is a type, and types are erased. At runtime, a branded value is its underlying primitive, with no tag, no wrapper and nothing to inspect. Check `typeof`:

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

`typeof u` is `"string"`, and there is no `UserId` at runtime to find. Emit the JavaScript, and the brand is gone:

```console runnable
$ tsc --target es2022 erase.ts

$ cat erase.js
"use strict";
const u = "u1";
console.log(typeof u);
```

`--target es2022` sets the JavaScript version of the output, and `tsc` writes `erase.js` and prints nothing. The compiler adds `"use strict";` at the top, because strict mode is on by default. The `as UserId`, the `type` declaration and the `declare const brand` are all gone, and the emitted code is `const u = "u1"`. This has an important consequence. You cannot check a brand at runtime. There is no `if (typeof x === "UserId")`, and `x instanceof UserId` does not compile, because `UserId` is only a type. The compiler enforces a brand while it compiles and then forgets it. If you need a check at runtime, you need a real function that tests the value, and the brand does not provide one.

```quiz
id: ct-erased
question: "What is `typeof` of a branded string at runtime?"
options:
  - text: "`\"string\"`, because the brand is erased and only the primitive is left"
    correct: true
  - "`\"UserId\"`, because the brand name is kept at runtime"
  - "`\"object\"`, because a brand wraps the value in an object"
  - "`\"symbol\"`, because the brand uses a symbol"
explain: "A brand exists only in the type system, and compiling erases it. At runtime, the value is its plain primitive, so `typeof` reports `\"string\"`, and nothing of the brand is left to inspect."
```

## Data from outside has no brand

The second cost shows up wherever data enters the program. `JSON.parse`, a database driver, a form submission and a `fetch` response all hand you plain primitives, never branded ones. A value that was branded when it left the program comes back without the brand, and the compiler stops you from using it until you validate it again:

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

The position `(9,12)` points at `parsed.id` on line 9. `parsed.id` is a plain `string`, so it cannot go to `lookupUser` directly. `JSON.parse` returns `any`, and the annotation `{ id: string }` is a claim that nothing checks, so even the plain `string` is trusted, not proven. The error is the brand working, but it is also a cost that comes back at every boundary, where incoming data must go through a smart constructor to get the brand again. For one id, that is one line of code. For a large payload with many branded fields, it is a lot of code. That code is where validation belongs anyway, and the brand turns a skipped validation into a compile error instead of a silent bug. [[runtime-validation]] covers validation at these boundaries.

## Where branding is worth the cost

Weigh the extra work against what it buys. Each brand needs a constructor, callers must handle the `| null` returns, and data must be branded again wherever it enters the program. Branding pays off when a mix-up is both easy to make and costly:

- Identifiers that share a primitive type, such as `UserId`, `OrderId` and `AccountId`, where swapping two of them is a likely bug with real consequences.
- Units, such as meters and feet, cents and dollars or milliseconds and seconds, where both values are stored as `number` and a mix-up gives no error.
- Validated strings, such as `Email`, `Url` and `NonEmptyString`, where the brand shows that a check ran, so later code does not need to check again.
- Values with a rule that must hold, such as a positive integer or a normalized path, where the constructor is the one place that enforces the rule.

It is not worth it for scripts that you will throw away, for a value used once near where it is created or where a small class with real methods models the thing better. Branding is for primitive values that are dangerous because nothing tells them apart. Use it at the boundaries of a system and for the values that are easiest to confuse, not everywhere.

```quiz
id: ct-worth-it
question: "Which situation most justifies a branded type?"
options:
  - text: "Two kinds of id that are both `string` and must never be passed in place of each other"
    correct: true
  - "A value used once, three lines after it is created, because a brand documents every value"
  - "A one-off script that you will delete tomorrow, because a brand costs nothing at runtime"
  - "An object that already has its own properties and methods, because a brand adds a name to its type"
explain: "Branding is worth its cost when values are stored the same way but mean different things, and confusing them is both easy and harmful. Two id types that are both strings are the usual example. For local, short-lived or already distinct values, the extra code costs more than it protects."
```

```mistakes
- **Expecting runtime protection from a brand.** The brand is erased. `typeof` and `instanceof` cannot see it, and it protects only at compile time. For safety at runtime, validate the value with a real check.
- **Forgetting to brand data where it enters the program.** Data from `JSON.parse`, a database or the network arrives without a brand. Pass it through a constructor. The `TS2345` error is the compiler's reminder.
- **Branding everything.** On every primitive, the constructors and `| null` returns add work without a matching risk. Brand the values that are easy to confuse, that cross boundaries or that carry a rule, not every primitive.
- **Using a brand where a class fits better.** If the value has behavior and several fields, a class gives the logic a home. Classes are structural too, so two classes with the same public members are interchangeable, but a `#private` field makes them incompatible. A brand is for plain primitives.
```

## Practice

```task
id: ct-erasure
title: Show the brand is erased
goal: |
  Work in `~/lab/branded-and-nominal-types/costs`. Write `gone.ts` with a declaration `declare const brand: unique symbol`, a type `type Sku = string & { [brand]: "Sku" }`, a constant `const s = "sku-9" as Sku` and a call `console.log(typeof s)`. Compile it with `tsc --target es2022 gone.ts`, which writes `gone.js`.

  The check looks for `const s = "sku-9"` in `gone.js`, with no trace of the brand, and the output of `node gone.ts` must be exactly:

  ```
  string
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/costs
hints:
  - 'Compile with `tsc --target es2022 gone.ts`, which writes `gone.js`.'
  - 'The emitted `gone.js` contains `const s = "sku-9"` and no brand.'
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
  Work in `~/lab/branded-and-nominal-types/costs`. Write `boundary.ts` with a declaration `declare const brand: unique symbol`, a type `type Sku = string & { [brand]: "Sku" }`, a constructor `function toSku(raw: string): Sku` that returns `raw as Sku` and a function `label(s: Sku): string` that returns `"SKU " + s`. The constructor skips validation to keep the task short, and a real one would check the value first. Add a constant `const data: { sku: string } = JSON.parse('{"sku":"sku-9"}')` and a call `console.log(label(toSku(data.sku)))`, which brands the parsed field again.

  Passing `data.sku` to `label` directly would be a `TS2345` error, and the call through `toSku` fixes it. The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  SKU sku-9
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/costs
hints:
  - 'The parsed `data.sku` is a plain `string`, and `label` wants a `Sku`.'
  - 'Pass it through `toSku(data.sku)` to brand it again.'
  - 'Then pass the result to `label`.'
checks:
  - name: The file that brands the parsed value type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/costs && tsc --noEmit boundary.ts && echo clean
    expect: clean
  - name: Running it labels the branded value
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
