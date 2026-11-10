---
id: opaque-types
title: "Opaque types"
summary: "An opaque type hides its representation behind a module boundary: the module declares the brand symbol but never exports it, so the branded type can be named by consumers but never constructed by them — the only way in is a constructor the module exports. This lesson builds a `Cents` money type across two files, runs it with tsx, and shows a consumer unable to pass a bare number where the opaque type is required, giving a value whose underlying `number` is sealed off except through the module's own functions."
minutes: 24
objectives:
  - "Declare a brand symbol in a module and deliberately not export it"
  - "Export the opaque type and its constructor while keeping the representation sealed"
  - "Run a multi-file opaque module with tsx"
  - "Confirm a consumer cannot forge the opaque type from a bare primitive"
  - "Explain why the private symbol is what makes the type opaque across files"
sources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "TypeScript Handbook: unique symbol"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html#unique-symbol
resources:
  - title: "TypeScript Handbook: Modules — Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: docs
    note: "The reference for how exports draw the boundary this lesson relies on. An opaque type works precisely because the brand symbol is a non-exported binding — the module controls what crosses out, which the module on [[modules]] covers in full."
  - title: "Microsoft/TypeScript issue 15807: nominal typing"
    url: https://github.com/microsoft/TypeScript/issues/15807
    kind: reference
    note: "The long-running discussion of nominal and opaque types in TypeScript, where the private-symbol-in-a-module pattern is the community's standard answer. Useful context for why there is no built-in `opaque` keyword."
---

## Hiding the representation

A brand makes a type distinct. An **opaque** type goes one step further: it makes the underlying representation *unreachable* to anyone outside the module that defines it. Consumers can hold a `Cents`, pass it around, and feed it back to the module's functions — but they cannot see that it is "really" a `number`, and more importantly they cannot *make* one from a number on their own. The only doorway is a constructor the module chooses to export.

The mechanism is the `unique symbol` brand from the last lesson, with one deliberate choice: the brand symbol is declared in the module and **not exported**. Because naming the brand key requires the symbol, and the symbol never leaves the module, no outside file can construct the branded shape. Here is the module:

```console runnable
$ mkdir -p ~/lab/branded-and-nominal-types/opaque

$ cd ~/lab/branded-and-nominal-types/opaque

$ cat > money.ts <<'EOF'
// the brand symbol is declared here and never exported
declare const cents: unique symbol
export type Cents = number & { [cents]: true }

export function cents_of(dollars: number): Cents {
  return Math.round(dollars * 100) as Cents
}

export function format(amount: Cents): string {
  return "$" + (amount / 100).toFixed(2)
}
EOF

$ echo "wrote money.ts"
wrote money.ts
```

`money.ts` exports the *type* `Cents` and two functions — `cents_of` to make one and `format` to use one — but it keeps `cents`, the brand symbol, to itself. The lone `as Cents` lives inside `cents_of`, after the rounding. Everything a consumer is allowed to do with money goes through this module's surface.

## Using it from another file

A consumer imports the type and the constructor, builds a value through `cents_of`, and formats it. Run the two files together with `tsx`, which resolves the relative import and executes without a separate compile step:

```console runnable
$ cat > main.ts <<'EOF'
import { cents_of, format } from "./money"

const price = cents_of(19.99)
console.log(format(price))
EOF

$ tsc --noEmit main.ts

$ tsx main.ts
$19.99
```

`tsc --noEmit main.ts` type-checks both files and is silent; `tsx main.ts` runs it and prints `$19.99`. The consumer never names a `number` where `Cents` is wanted — it gets its `Cents` from `cents_of` and hands it straight to `format`. From `main.ts`'s point of view, `Cents` is an abstract token: it knows the type exists and which functions accept it, but not that it is a number underneath.

```quiz
id: ot-what-opaque
question: "What makes `Cents` opaque to `main.ts` rather than merely branded?"
options:
  - text: "The brand symbol is declared in `money.ts` and not exported, so `main.ts` cannot construct a `Cents` at all — only `money.ts`'s functions can"
    correct: true
  - "`Cents` is declared with the `opaque` keyword"
  - "`main.ts` imports `Cents` as a type-only import"
  - "`number` values are always hidden from other modules"
explain: "Opacity comes from the private symbol. Because `cents` never leaves `money.ts`, no other file can name the brand key, so no other file can forge a `Cents`. The representation is sealed behind the module's exported constructors."
```

## The seal holds

The guarantee is that a consumer cannot slip a raw number past a function expecting the opaque type. Try to call `format` with a bare `number` from the consumer side:

```console runnable
$ cat > sneaky.ts <<'EOF'
import { format } from "./money"

const price = 1999
console.log(format(price))
EOF

$ tsc --noEmit sneaky.ts
sneaky.ts(4,20): error TS2345: Argument of type 'number' is not assignable to parameter of type 'Cents'.
  Type 'number' is not assignable to type '{ [cents]: true; }'.
```

`TS2345`. The consumer has a `number` and no way to turn it into a `Cents`, because the only constructor is `cents_of` and the brand symbol is out of reach. The representation is genuinely sealed: money enters the type system exactly once, through `cents_of`, where the dollars-to-cents conversion is guaranteed to happen. No caller can fabricate a `Cents` that skipped the conversion — which is the invariant an opaque money type exists to protect.

This is the strongest form of the pattern. A plain brand keeps types distinct within a file; an opaque type enforces, across a whole codebase, that a value of this type can only have come from one trusted place.

```quiz
id: ot-seal
question: "Why can't `sneaky.ts` construct a `Cents` to pass to `format`?"
options:
  - text: "Constructing one requires the brand symbol, which `money.ts` never exports"
    correct: true
  - "`format` checks the value at runtime and throws"
  - "`sneaky.ts` did not import `Cents`"
  - "`number` cannot be imported between modules"
explain: "The brand key is the private `cents` symbol. Since it is not exported, no code outside `money.ts` can name it, so no outside code can produce the branded shape. The only `Cents` values in the program come from `cents_of`."
```

```mistakes
- **Exporting the brand symbol.** The moment `cents` is exported, any consumer can name the key and forge the type, and opacity is lost. Keep the symbol private to the module.
- **Forgetting to export a constructor.** If the module exports the opaque type but no way to make one, the type is unusable from outside — sealed shut rather than opaque. Export at least one constructor.
- **Running a multi-file module with `node file.ts`.** Strip-only mode stumbles on relative imports without extensions. Use `tsx`, which resolves and runs them.
- **Thinking opacity adds runtime protection.** It does not — at runtime a `Cents` is a `number` and any code could misuse it if it had one. Opacity is a compile-time boundary enforced by the module's exports.
```

## Practice

```task
id: ot-opaque-module
title: Seal a type behind a module
goal: |
  Work in `~/lab/branded-and-nominal-types/opaque`. Write `celsius.ts` that declares `declare const deg: unique symbol`, exports `type Temp = number & { [deg]: true }`, exports `function fromC(c: number): Temp` returning `c as Temp`, and exports `function show(t: Temp): string` returning `t + "C"`. Then write `app.ts` that imports `fromC` and `show`, builds `const t = fromC(21)`, and prints `console.log(show(t))`.

  Both files must type-check with `tsc --noEmit app.ts`, and running `tsx app.ts` must print exactly:

  ```
  21C
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/opaque
hints:
  - 'Declare `deg` with `declare const deg: unique symbol` and do not export it.'
  - 'The only `as Temp` lives inside `fromC`.'
  - 'Run the two files with `tsx app.ts`, not `node`.'
checks:
  - name: The opaque module and consumer type-check
    run: cd /home/learner/lab/branded-and-nominal-types/opaque && tsc --noEmit app.ts && echo clean
    expect: clean
  - name: Running it formats through the module
    run: cd /home/learner/lab/branded-and-nominal-types/opaque && tsx app.ts
    expect: '21C'
solution: |
  cd ~/lab/branded-and-nominal-types/opaque
  cat > celsius.ts <<'EOF'
  declare const deg: unique symbol
  export type Temp = number & { [deg]: true }

  export function fromC(c: number): Temp {
    return c as Temp
  }

  export function show(t: Temp): string {
    return t + "C"
  }
  EOF
  cat > app.ts <<'EOF'
  import { fromC, show } from "./celsius"

  const t = fromC(21)
  console.log(show(t))
  EOF
  tsx app.ts
```

```task
id: ot-seal-holds
title: Prove the seal rejects a raw value
goal: |
  Still in `~/lab/branded-and-nominal-types/opaque` (with `celsius.ts` from the previous task in place), write `break.ts` that imports only `show` from `./celsius`, declares `const raw = 21`, and calls `show(raw)` with the bare number. Confirm the compiler rejects it with `TS2345`.

  Capture the error by running `tsc --noEmit break.ts` — it must mention `TS2345`.
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/opaque
hints:
  - 'Import `show` but not `fromC`, so there is no way to make a `Temp`.'
  - 'Pass the bare `number` straight into `show`.'
  - 'A rejected argument is `TS2345`.'
checks:
  - name: The raw value is rejected as TS2345
    run: cd /home/learner/lab/branded-and-nominal-types/opaque && tsc --noEmit break.ts 2>&1 | grep -q 'TS2345' && echo found
    expect: found
solution: |
  cd ~/lab/branded-and-nominal-types/opaque
  cat > break.ts <<'EOF'
  import { show } from "./celsius"

  const raw = 21
  show(raw)
  EOF
  tsc --noEmit break.ts
```
