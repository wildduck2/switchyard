---
id: unique-symbol-brands
title: "unique symbol brands"
summary: "A brand keyed on a string such as `__brand` can be reproduced. Any code that writes that property, even by accident, produces a value that the compiler accepts as branded. A brand keyed on a `unique symbol` closes that gap. The symbol has a type of its own that only code in its scope can name, so other modules cannot write the key, and an object they build cannot match the brand. This lesson forges a string-keyed brand with no assertion, then shows the same forge failing against a `unique symbol` brand with `TS2345`. It also reads the declaration file that the compiler emits for a brand keyed on a symbol."
minutes: 24
objectives:
  - "Explain why a brand keyed on a string can be forged"
  - "Declare a brand keyed on a `unique symbol`"
  - "Watch an `Object.assign` forge pass a string-keyed brand and fail a symbol-keyed brand"
  - "Read the `TS2345` error that reports the missing `[brand]` key"
  - "Read the emitted declaration of a type keyed on a `unique symbol`"
sources:
  - title: "TypeScript Handbook: unique symbol"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html#unique-symbol
  - title: "TypeScript Handbook: Object Types (intersection types)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
resources:
  - title: "MDN: Symbol"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol
    kind: docs
    note: "The reference for the symbol primitive that `unique symbol` types describe. Every symbol that `Symbol()` creates is unique at runtime, and `unique symbol` is the matching idea in the type system."
  - title: "TypeScript Handbook: Symbols"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html
    kind: reference
    note: "The handbook chapter on symbols. It explains that a `unique symbol` type is allowed only on a `const` declaration or a `readonly static` property, and that each one is a separate type."
---

## A string key can be forged

The brand in the branding-with-intersections lesson used a string key, `__brand`. That works, but it has a weakness. `__brand` is an ordinary property name that any code can write. If other code builds a value with that property and the same literal, on purpose or by accident, the compiler accepts the value as branded, because its members match. In the next file, a value gets the brand with no `as UserId`:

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

There is no assertion and no error. `Object.assign` returns the intersection of the types of its two arguments, here `"u1" & { __brand: "UserId" }`. The literal type `"u1"` is a string, and the object half has the right tag, so the value fits `UserId`, and `lookupUser(forged)` type-checks. Only your own code was supposed to create a `UserId`, and here other code created one. Any code can guess the tag, because its key is a plain string.

## A key that other code cannot name

A `unique symbol` fixes this. Its type is not `symbol` in general but this one symbol and no other. The type is allowed only on a `const` declaration or a `readonly static` property, and `declare const` declares one without creating a value. Key the brand on that symbol, and code that cannot name the symbol cannot write the key. In a module, that means every other file, unless you export the symbol. [[symbols-and-well-known-symbols]] covers symbols at runtime.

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

Minting works as before, with one deliberate `"u1" as UserId`. The value is still a plain string at runtime, so `node` prints `user record for u1`. `declare const brand: unique symbol` emits no code at all. `declare` tells the compiler to trust that the value exists, and the computed key `[brand]` is only a marker in the type. What changed is which code can reproduce the brand.

## The forged value now fails

Try the same `Object.assign` forge against the brand keyed on the symbol. The forged object sets a string property named `__brand`, and that is not the `[brand]` key, so the value no longer matches:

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

The position `(9,24)` points at `forged` in the call on line 9. The first line of the message shows the type that `Object.assign` returned, the intersection of the literal type `"u1"` and the type of the object. The last line gives the reason, which is that the `[brand]` key is missing. It writes `String` with a capital S, because to look up the properties of a string, the compiler uses the `String` interface that describes string methods. A property named `__brand` is not the symbol key, and code that cannot name the symbol cannot add the key by accident.

Code that can name the `UserId` type can still write `"u1" as UserId`. The symbol stops accidental brands, not deliberate assertions. The smart-constructors lesson moves that assertion into one function that checks the value first.

```quiz
id: usb-why-symbol
question: "Why is a `unique symbol` brand key harder to forge than a string-literal one?"
options:
  - text: "The symbol can be named only in the scope where it is declared, so code elsewhere cannot write the key"
    correct: true
  - "Symbols are checked at runtime, because a symbol key exists on the branded value"
  - "A `unique symbol` key is automatically `readonly`, so no code can set it"
  - "A string key appears in the emitted JavaScript, and a symbol key does not"
explain: "A `unique symbol` has a type of its own, tied to its declaration. Writing the computed key `[brand]` requires naming that symbol, which code outside its scope cannot do, so the branded type cannot be reproduced by accident. A string key such as `__brand` is a name that any code can write. Neither key appears in the emitted JavaScript."
```

## The declaration file for a symbol brand

A brand keyed on a symbol looks unusual in a declaration file. Emit one and read how the compiler writes it:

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

`--declaration` asks for a `.d.ts` file, and `--emitDeclarationOnly` skips the JavaScript output, so `tsc` writes only `reveal.d.ts` and prints nothing. The compiler writes the file in its own style, with semicolons and four-space indentation. It keeps `declare const brand: unique symbol` and the computed `[brand]` key as they were written, and `first` becomes `export declare const first: UserId`, a declaration with no value. The last line, `export {}`, keeps `brand` private. In a declaration file, every top-level declaration of a module counts as exported unless the file contains `export {}`, so the compiler adds the line to keep `brand` out of the exports.

The identity of the symbol is part of the exported type, so code that uses this `.d.ts` file sees the same `UserId` and cannot forge one by accident. That is why the symbol usually lives in the module that owns the brand and is not exported. The type carries the identity, and no other code needs the symbol. [[declaration-files]] covers emitting and publishing types such as this one.

```quiz
id: usb-declare
question: "What does `declare const brand: unique symbol` contribute at runtime?"
options:
  - text: "Nothing, because `declare` emits no code, and the symbol exists only as a brand key in the type"
    correct: true
  - "It creates a real symbol and attaches it to each branded value, because the brand needs a runtime key"
  - "It adds a `brand` property to every `UserId`, because the computed key is copied onto the value"
  - "It registers the symbol in the global symbol registry, because every `unique symbol` is shared through `Symbol.for`"
explain: "`declare` introduces a binding that emits no code. The `unique symbol` is used only as a computed key in the type, so no symbol is created at runtime, and no value carries one. The branded value stays a plain primitive."
```

```mistakes
- **Keying a brand on a string when forgery matters.** Any code that writes a `__brand` property with the right literal reproduces the brand, as the `Object.assign` example showed. When that matters, key the brand on a `unique symbol`.
- **Exporting the brand symbol.** You rarely need to. Export the type, and keep the symbol private to the module, so that no other module can name the key.
- **Writing `symbol` instead of `unique symbol`.** With a plain `symbol`, the compiler reads `[brand]` as an index signature, `[x: symbol]`, and any symbol key fits it. A value built with `Object.assign("u1", { [Symbol("other")]: "UserId" as const })` then passes as a `UserId`. Only `unique symbol` ties the key to one declaration.
- **Expecting a runtime symbol on the value.** There is none. The symbol is a key in the type only, and the branded value is still a plain string or number with no extra property.
```

## Practice

```task
id: usb-symbol-brand
title: Build a unique-symbol brand
goal: |
  Work in `~/lab/branded-and-nominal-types/symbol`. Write `token.ts` with a declaration `declare const brand: unique symbol`, a type `type Token = string & { [brand]: "Token" }`, a function `use(t: Token): string` that returns `"using " + t`, a constant `const t = "tok-1" as Token` and a call `console.log(use(t))`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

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
  Work in `~/lab/branded-and-nominal-types/symbol`. Write `nope.ts` with a declaration `declare const brand: unique symbol`, a type `type Token = string & { [brand]: "Token" }`, a function `use(t: Token): string` that returns `"using " + t`, a constant `const forged = Object.assign("tok-1", { __brand: "Token" as const })` and a call `use(forged)`.

  The check runs `tsc --noEmit nope.ts`, and its output must mention `TS2345`.
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/symbol
hints:
  - 'The forge sets a string `__brand` property, not the `[brand]` symbol key.'
  - 'A rejected function argument is `TS2345`.'
  - 'The error says the `[brand]` property is missing.'
checks:
  - name: The forged value is rejected with TS2345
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
