---
id: opaque-types
title: "Opaque types"
summary: "An opaque type is a brand whose symbol stays inside one module. The module declares the brand symbol and never exports it, so other modules can name the branded type but cannot build a value of it without an assertion. The only way in is a constructor that the module exports. This lesson builds a `Cents` money type across two files and runs it with `tsx`. It shows that another file cannot pass a plain number where the opaque type is required, and it shows the two things that the pattern does not stop, an explicit `as Cents` and arithmetic on the underlying number."
minutes: 24
objectives:
  - "Declare a brand symbol in a module and deliberately not export it"
  - "Export the opaque type and its constructor, and keep the brand symbol private"
  - "Run a module and the file that imports it with `tsx`"
  - "Confirm that another file cannot pass a plain primitive where the opaque type is required"
  - "Explain what the private symbol guarantees across files, and what it does not"
sources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "TypeScript Handbook: unique symbol"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html#unique-symbol
resources:
  - title: "TypeScript Handbook: Modules (Reference)"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: docs
    note: "The handbook reference for modules, including how imports are resolved and what a module exports. An opaque type depends on that boundary, because the brand symbol is a binding that the module does not export."
  - title: "Microsoft/TypeScript issue 202: Support some non-structural (nominal) type matching"
    url: https://github.com/microsoft/TypeScript/issues/202
    kind: reference
    note: "The open issue, from 2014, that asks for nominal types in TypeScript. Its long thread discusses the design questions and the brand patterns that people use in the meantime."
---

## A brand that only one module can create

A brand makes a type distinct. An *opaque type* goes one step further, so that only the module that defines the type can create its values. Other code can hold a `Cents`, pass it around and give it back to the module's functions, but it cannot make one from a number without an assertion. The only way in is a constructor that the module chooses to export. Some languages have a keyword for this, such as `opaque type` in Flow, which hides the underlying type outside its file. TypeScript has none, and in TypeScript the name usually means a brand whose symbol is private to one module.

The mechanism is the `unique symbol` brand from the unique-symbol-brands lesson, with one deliberate choice. The brand symbol is declared in the module, and the module does not export it. Writing the brand key requires the symbol, and the symbol never leaves the module, so no other file can build a value with that key. Here is the module:

```console runnable
$ mkdir -p ~/lab/branded-and-nominal-types/opaque

$ cd ~/lab/branded-and-nominal-types/opaque

$ cat > money.ts <<'EOF'
// the brand symbol is declared here and never exported
declare const cents: unique symbol
export type Cents = number & { [cents]: true }

export function centsOf(dollars: number): Cents {
  return Math.round(dollars * 100) as Cents
}

export function format(amount: Cents): string {
  return "$" + (amount / 100).toFixed(2)
}
EOF

$ tsc --noEmit money.ts

$ echo "exit $?"
exit 0
```

`tsc` type-checks the module, prints nothing and exits with `0`. `money.ts` exports the type `Cents` and two functions, `centsOf` to make a `Cents` and `format` to use one, but it keeps the brand symbol, `cents`, to itself. The one `as Cents` is inside `centsOf`, after the rounding. `Math.round` matters here, because `19.99 * 100` is `1998.9999999999998` in floating point, and the rounding turns it into `1999`.

## Using it from another file

Another file imports the constructor and `format`, builds a value with `centsOf` and formats it. Run the two files with `tsx`, which resolves the relative import and runs the TypeScript without a separate compile step:

```console runnable
$ cat > main.ts <<'EOF'
import { centsOf, format } from "./money"

const price = centsOf(19.99)
console.log(format(price))
EOF

$ tsc --noEmit main.ts

$ tsx main.ts
$19.99
```

`tsc --noEmit main.ts` follows the import, type-checks both files and prints nothing. `tsx main.ts` runs them and prints `$19.99`, which is `1999` cents divided by 100 and written with two decimals. `main.ts` never passes a plain `number` where a `Cents` is required. It gets its `Cents` from `centsOf` and passes it to `format`. The underlying type is not hidden, though. `Cents` is `number & { [cents]: true }`, so `main.ts` can still use it as a number, and an expression such as `price * 2` gives a plain `number`.

```quiz
id: ot-what-opaque
question: "What makes `Cents` opaque to `main.ts`, not only branded?"
options:
  - text: "The brand symbol is declared in `money.ts` and not exported, so `main.ts` cannot build a `Cents` without an assertion"
    correct: true
  - "`Cents` is declared with an `opaque` keyword, which hides the type outside its module"
  - "`main.ts` imports `Cents` with `import type`, which hides its members"
  - "Numbers never cross a module boundary, because modules export only types and functions"
explain: "The private symbol makes the type opaque. Because `cents` never leaves `money.ts`, no other file can name the brand key, so no other file can build a `Cents` by matching its members. Without an assertion, the only way to get one is through the functions that `money.ts` exports. TypeScript has no `opaque` keyword."
```

## A plain number is rejected

What the pattern does guarantee is that a plain number cannot reach a function that expects the opaque type. Call `format` with a plain `number` from another file:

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

The position `(4,20)` points at `price` in the call on line 4. `sneaky.ts` has a `number` and no symbol to build a `Cents` from it, so the constructor it can use is `centsOf`, where the conversion from dollars to cents happens. A caller cannot pass a `Cents` that skipped the conversion by accident.

An assertion still gets through. Another file can import the type and write `1999 as Cents`:

```console runnable
$ cat > forged.ts <<'EOF'
import { format, type Cents } from "./money"

const price = 1999 as Cents
console.log(format(price))
EOF

$ tsc --noEmit forged.ts

$ tsx forged.ts
$19.99
```

`tsc` accepts the assertion and prints nothing, and `tsx` prints `$19.99`. `type Cents` in the import list imports only the type, which is all that an assertion needs. No TypeScript pattern stops a deliberate `as`. What the opaque type gives you is that every `as Cents` outside `money.ts` is a visible line that a reviewer or a search can find.

This is the strongest form of the pattern in TypeScript. A brand keeps two types apart. An opaque type also makes one module the only place that creates the type, apart from explicit assertions.

```quiz
id: ot-seal
question: "Why can `sneaky.ts` not build a `Cents` without an assertion?"
options:
  - text: "Building one requires the brand symbol, which `money.ts` never exports"
    correct: true
  - "`format` checks the value at runtime, so a plain number throws"
  - "`sneaky.ts` did not import `Cents`, and importing it would allow a plain number"
  - "A `number` cannot cross a module boundary, because only types can be imported"
explain: "The brand key is the private `cents` symbol. It is not exported, so no code outside `money.ts` can name it or produce a value with that key. Apart from an explicit `as Cents`, every `Cents` in the program comes from `centsOf`."
```

```mistakes
- **Exporting the brand symbol.** Once `cents` is exported, any module can name the key and build a `Cents` without an assertion, and the type is no longer opaque. Keep the symbol private to the module.
- **Forgetting to export a constructor.** If the module exports the opaque type but no function that makes one, other modules cannot get a value of the type without an assertion. Export at least one constructor.
- **Expecting the opaque type to hide the number.** `Cents` is `number & { [cents]: true }`, so other modules can still do arithmetic on it and get a plain `number` back. The pattern controls who creates a `Cents`, not who reads it.
- **Running these files with `node main.ts`.** Node resolves a relative import only with its file extension, so `import ... from "./money"` fails with `ERR_MODULE_NOT_FOUND`. `tsx` resolves the import without the extension.
- **Thinking that opacity adds runtime protection.** It does not. At runtime, a `Cents` is a `number`, and any code that has one can use it as a number. Opacity is a compile-time boundary that the module's exports draw.
```

## Practice

```task
id: ot-opaque-module
title: Seal a type behind a module
goal: |
  Work in `~/lab/branded-and-nominal-types/opaque`. Write `celsius.ts` with a declaration `declare const deg: unique symbol` that it does not export, an exported type `type Temp = number & { [deg]: true }`, an exported function `fromC(c: number): Temp` that returns `c as Temp` and an exported function `show(t: Temp): string` that returns `t + "C"`. Then write `app.ts`, which imports `fromC` and `show`, declares `const t = fromC(21)` and calls `console.log(show(t))`.

  Both files must type-check with `tsc --noEmit app.ts`, and the output of `tsx app.ts` must be exactly:

  ```
  21C
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/opaque
hints:
  - 'Declare `deg` with `declare const deg: unique symbol` and do not export it.'
  - 'The only `as Temp` is inside `fromC`.'
  - 'Run the two files with `tsx app.ts`, not `node`.'
checks:
  - name: The module and the file that uses it type-check
    run: cd /home/learner/lab/branded-and-nominal-types/opaque && tsc --noEmit app.ts && echo clean
    expect: clean
  - name: Running it formats the value through the module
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
  Work in `~/lab/branded-and-nominal-types/opaque`, where `celsius.ts` from the previous task must still be in place. Write `break.ts`, which imports only `show` from `./celsius`, declares `const raw = 21` and calls `show(raw)` with the plain number.

  The check runs `tsc --noEmit break.ts`, and its output must mention `TS2345`.
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/opaque
hints:
  - 'Import `show` but not `fromC`, so that nothing in the file makes a `Temp`.'
  - 'Pass the plain `number` to `show` directly.'
  - 'A rejected argument is `TS2345`.'
checks:
  - name: The plain number is rejected with TS2345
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
