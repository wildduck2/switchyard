---
id: unique-symbol-brands
title: "unique symbol brands"
summary: "A string-literal brand key like `__brand` is reproducible — any code that writes that property, even by accident, produces a value the compiler accepts as branded. Keying the brand on a `unique symbol` instead closes that hole: the symbol is a one-of-a-kind type that only the declaring code can name, so no other module can write the key and no object literal can forge the shape. This lesson shows a string-key brand being forged with no assertion, then the same forge failing against a `unique symbol` brand with `TS2345`, and reads the declaration the compiler emits for a symbol-keyed brand."
minutes: 24
objectives:
  - "Explain why a string-literal brand key is forgeable"
  - "Declare a brand keyed on a `unique symbol`"
  - "Watch an `Object.assign` forge pass a string-key brand but fail a symbol-key brand"
  - "Read the `TS2345` that reports the missing `[brand]` key"
  - "Recognize the emitted declaration of a `unique symbol`-keyed type"
sources:
  - title: "TypeScript Handbook: unique symbol"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html#unique-symbol
  - title: "TypeScript Handbook: Object Types (intersection types)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
resources:
  - title: "MDN: Symbol"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol
    kind: docs
    note: "The runtime symbol primitive that `unique symbol` types describe. A symbol is guaranteed unique at runtime; `unique symbol` is the type-level counterpart that makes a brand key unforgeable at compile time."
  - title: "TypeScript Handbook: Symbols"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html
    kind: reference
    note: "The full symbols chapter, including how `unique symbol` is special-cased in the type system and why it must be `const` or `readonly`. The module on [[symbols-and-well-known-symbols]] goes deeper on the runtime side."
---

## A string key can be forged

The intersection brand from the last lesson used a string-literal key, `__brand: "UserId"`. That works, but it has a weakness: `__brand` is an ordinary property name that any code can write. If some unrelated code produces a value with that exact property — deliberately or by accident — the compiler will accept it as branded, because structurally it matches. Watch a plain string get the brand with no `as UserId` in sight:

```console runnable
$ mkdir -p ~/lab/branded-and-nominal-types/symbol

$ cd ~/lab/branded-and-nominal-types/symbol

$ cat > forge.ts <<'EOF'
type UserId = string & { readonly __brand: "UserId" }

function lookupUser(id: UserId): string {
  return "user record for " + id
}

const forged = Object.assign("u1", { __brand: "UserId" as const })
console.log(lookupUser(forged))
EOF

$ tsc --noEmit forge.ts

$ echo "exit $?"
exit 0
```

No assertion, no error. `Object.assign("u1", { __brand: "UserId" as const })` produces a value typed `string & { __brand: "UserId" }` — structurally a `UserId` — so `lookupUser(forged)` type-checks. The brand was supposed to be a gate only your constructor could open, and here arbitrary code walked through it. The tag is guessable because its key is a public string.

## A unique symbol only you can name

A `unique symbol` fixes this. Declared with `declare const` (or a `const`/`readonly` binding), it is a symbol whose *type* is a one-of-a-kind — not `symbol`, but this exact symbol and no other. Key the brand on it, and the property name becomes something no other code can even write, because naming the key requires naming the symbol, which lives only where you declared it:

```console runnable
$ cat > sym.ts <<'EOF'
declare const brand: unique symbol
type UserId = string & { [brand]: "UserId" }

function lookupUser(id: UserId): string {
  return "user record for " + id
}

const u = "u1" as UserId
console.log(lookupUser(u))
EOF

$ tsc --noEmit sym.ts

$ node sym.ts
user record for u1
```

Minting still works the same way — one deliberate `"u1" as UserId` — and the value is still a plain string at runtime, so `node` prints `user record for u1`. The `declare const brand: unique symbol` has no runtime existence at all; `declare` means "trust that this exists," and the computed key `[brand]` is purely a type-level marker. What changed is who can reproduce it.

## The forge now fails

Point the same `Object.assign` forge at the symbol-keyed brand. The forged object can set a `__brand` string property, but it cannot set the `[brand]` symbol key — that key is unnameable outside this type's declaration — so the shape no longer matches:

```console runnable
$ cat > symforge.ts <<'EOF'
declare const brand: unique symbol
type UserId = string & { [brand]: "UserId" }

function lookupUser(id: UserId): string {
  return "user record for " + id
}

const forged = Object.assign("u1", { __brand: "UserId" as const })
console.log(lookupUser(forged))
EOF

$ tsc --noEmit symforge.ts
symforge.ts(9,24): error TS2345: Argument of type '"u1" & { __brand: "UserId"; }' is not assignable to parameter of type 'UserId'.
  Type '"u1" & { __brand: "UserId"; }' is not assignable to type '{ [brand]: "UserId"; }'.
    Property '[brand]' is missing in type 'String & { __brand: "UserId"; }' but required in type '{ [brand]: "UserId"; }'.
```

`TS2345`, and the final line says exactly why: the forged value is missing the `[brand]` key. A string property named `__brand` is not the symbol key, and since the symbol cannot be referenced from outside, there is no way to supply it by accident. The brand is now forgeable only through your own code — which is the guarantee branding was supposed to give.

```quiz
id: usb-why-symbol
question: "Why is a `unique symbol` brand key harder to forge than a string-literal one?"
options:
  - text: "The symbol can only be named where it is declared, so no other code can write the key"
    correct: true
  - "Symbols are checked at runtime, unlike strings"
  - "A `unique symbol` key is automatically `readonly`"
  - "String keys are not allowed in intersection brands"
explain: "A `unique symbol` has a one-of-a-kind type tied to its declaration. Writing the computed key `[brand]` requires referencing that symbol, which outside code cannot do — so the branded shape cannot be reproduced by accident. A string key like `__brand` is a public name anyone can write."
```

## What the compiler emits for it

A symbol-keyed brand looks unusual in a declaration file. Emit one and see how the compiler writes it down:

```console runnable
$ cat > reveal.ts <<'EOF'
declare const brand: unique symbol
export type UserId = string & { [brand]: "UserId" }
export const first = "u1" as UserId
EOF

$ tsc --declaration --emitDeclarationOnly reveal.ts

$ cat reveal.d.ts
declare const brand: unique symbol;
export type UserId = string & {
    [brand]: "UserId";
};
export declare const first: UserId;
export {};
```

The declaration preserves `declare const brand: unique symbol` and the computed `[brand]` key verbatim — the symbol identity is part of the exported type, so consumers of this `.d.ts` see the same unforgeable `UserId`. That is why the symbol is usually declared in the module that owns the brand and not exported as a value: the *type* carries the identity, and nothing else needs the symbol. The module on [[declaration-files]] covers emitting and shipping types like this.

```quiz
id: usb-declare
question: "What does `declare const brand: unique symbol` contribute at runtime?"
options:
  - text: "Nothing — `declare` is type-only, and the symbol exists purely as a compile-time brand key"
    correct: true
  - "It creates a real symbol that is attached to each branded value"
  - "It adds a `brand` property to every `UserId`"
  - "It registers the symbol in the global symbol registry"
explain: "`declare` introduces a type-level binding with no emitted code. The `unique symbol` is only ever used as a computed key in the type, so no runtime symbol is created and no value carries it. The branded value stays a plain primitive."
```

```mistakes
- **Keying a brand on a plain `string` when forgery matters.** `{ __brand: \"X\" }` is reproducible by any code that writes that property. For a hard guarantee, key on a `unique symbol`.
- **Exporting the brand symbol as a value.** You rarely need to. Export the *type*; keep the symbol private to the module so the key stays unnameable elsewhere.
- **Writing `symbol` instead of `unique symbol`.** A plain `symbol`-typed key is not unique — two different symbols both have type `symbol` and the brands collide. `unique symbol` is what ties the key to one declaration.
- **Expecting a runtime symbol on the value.** There is none. The symbol is a type-level key; the branded value is still a bare string or number with no extra property.
```

## Practice

```task
id: usb-symbol-brand
title: Build a unique-symbol brand
goal: |
  Work in `~/lab/branded-and-nominal-types/symbol`. Write `token.ts` with `declare const brand: unique symbol`, `type Token = string & { [brand]: "Token" }`, a function `use(t: Token): string` returning `"using " + t`, a minted `const t = "tok-1" as Token`, and `console.log(use(t))`.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  using tok-1
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/symbol
hints:
  - 'Declare the symbol with `declare const brand: unique symbol`.'
  - 'Use the computed key `[brand]` in the intersection.'
  - 'Mint with `"tok-1" as Token` and pass it to `use`.'
checks:
  - name: The symbol-branded file type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/symbol && tsc --noEmit token.ts && echo clean
    expect: clean
  - name: It is keyed on a unique symbol
    run: cd /home/learner/lab/branded-and-nominal-types/symbol && grep -q 'unique symbol' token.ts && echo ok
    expect: ok
  - name: Running it prints the branded token
    run: cd /home/learner/lab/branded-and-nominal-types/symbol && node token.ts
    expect: 'using tok-1'
solution: |
  cd ~/lab/branded-and-nominal-types/symbol
  cat > token.ts <<'EOF'
  declare const brand: unique symbol
  type Token = string & { [brand]: "Token" }

  function use(t: Token): string {
    return "using " + t
  }

  const t = "tok-1" as Token
  console.log(use(t))
  EOF
  node token.ts
```

```task
id: usb-forge-fails
title: Prove the symbol brand resists a forge
goal: |
  Still in `~/lab/branded-and-nominal-types/symbol`, write `nope.ts` with `declare const brand: unique symbol`, `type Token = string & { [brand]: "Token" }`, a function `use(t: Token): string`, and a forged value `const forged = Object.assign("tok-1", { __brand: "Token" as const })` passed as `use(forged)`. Confirm the compiler rejects the forge with `TS2345`.

  Capture the error by running `tsc --noEmit nope.ts` — it must mention `TS2345`.
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/symbol
hints:
  - 'The forge sets a string `__brand` property, not the `[brand]` symbol key.'
  - 'A rejected function argument is `TS2345`.'
  - 'The error says the `[brand]` property is missing.'
checks:
  - name: The forge is rejected as TS2345
    run: cd /home/learner/lab/branded-and-nominal-types/symbol && tsc --noEmit nope.ts 2>&1 | grep -q 'TS2345' && echo found
    expect: found
solution: |
  cd ~/lab/branded-and-nominal-types/symbol
  cat > nope.ts <<'EOF'
  declare const brand: unique symbol
  type Token = string & { [brand]: "Token" }

  function use(t: Token): string {
    return "using " + t
  }

  const forged = Object.assign("tok-1", { __brand: "Token" as const })
  use(forged)
  EOF
  tsc --noEmit nope.ts
```
