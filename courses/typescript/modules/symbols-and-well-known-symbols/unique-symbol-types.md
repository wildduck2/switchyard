---
id: unique-symbol-types
title: "unique symbol types"
summary: "Most symbols have the wide type `symbol`, but TypeScript has a narrower type for a single, specific symbol: `unique symbol`, the type of one `const`-bound symbol and no other. This lesson declares a `unique symbol`, shows why it must be `const` (a `let` is `TS1332`), reads its type elsewhere with `typeof`, sees `TS2345` reject a plain `symbol` where a specific one is required, learns that a class member typed `unique symbol` must be `static` and `readonly` (`TS1331`), and reads the declaration the compiler emits for one."
minutes: 25
objectives:
  - "Declare a `unique symbol` and explain how it differs from `symbol`"
  - "See why a `unique symbol` binding must be `const` (`TS1332`)"
  - "Refer to a `unique symbol`'s type with `typeof`"
  - "Watch `TS2345` reject a plain `symbol` where a specific symbol is required"
  - "Know the `static` and `readonly` rule for a class member of `unique symbol` type (`TS1331`)"
sources:
  - title: "TypeScript Handbook: unique symbol"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html#unique-symbol
  - title: "TypeScript Handbook: typeof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
  - title: "MDN: Symbol"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol
resources:
  - title: "TypeScript Handbook: Symbols chapter"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html
    kind: reference
    note: "The full chapter, including the rules that `unique symbol` must be `const` or `static readonly` and can only be produced by `Symbol()` or `Symbol.for`. The reference behind every error code in this lesson."
  - title: "TypeScript 2.7 release notes: unique symbol"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-7.html#unique-symbol-types
    kind: reference
    note: "Where `unique symbol` was introduced, with the design rationale: a subtype of `symbol` that lets a specific symbol be used as a type-level identity, for example as a branded key. You saw the branded-key use in [[branded-and-nominal-types]]."
---

## A type for one specific symbol

By default, a symbol has the type `symbol` — the type of *every* symbol. That is wide: it tells the compiler "some symbol," not "this one." For the cases where identity matters at the type level — a fixed key, a brand, a well-known marker — TypeScript has a narrower type, **`unique symbol`**: the type of exactly one symbol, the one you bound to a particular `const`. No other symbol has that type, not even another `unique symbol`.

Because the type is tied to a single immutable binding, a `unique symbol` **must be `const`**. Try it with `let` and the compiler stops you:

```console runnable
$ mkdir -p ~/lab/symbols-and-well-known-symbols/unique

$ cd ~/lab/symbols-and-well-known-symbols/unique

$ cat > uniqlet.ts <<'EOF'
let wrong: unique symbol = Symbol()
EOF

$ tsc --noEmit uniqlet.ts
uniqlet.ts(1,5): error TS1332: A variable whose type is a 'unique symbol' type must be 'const'.
```

`TS1332` says it plainly: a `unique symbol` binding has to be `const`. A `let` could be reassigned to a different symbol, which would make "the type of this one symbol" a contradiction, so the language forbids it. Switch `let` to `const` and it compiles.

## Referring to its type with typeof

Once you have a `const` of `unique symbol` type, you refer to *that symbol's type* elsewhere with the `typeof` type operator. This is how a function says "I accept this exact symbol, not just any symbol":

```console runnable
$ cat > typeoftag.ts <<'EOF'
const tag: unique symbol = Symbol("tag")

function label(t: typeof tag): string {
  return "tagged"
}

label(tag)

const other: symbol = Symbol()
label(other)
EOF

$ tsc --noEmit typeoftag.ts
typeoftag.ts(10,7): error TS2345: Argument of type 'symbol' is not assignable to parameter of type 'unique symbol'.
```

`label(tag)` is fine — `tag` is the exact symbol the parameter type `typeof tag` names. But `label(other)` is **`TS2345`**: `other` is typed `symbol`, the wide type, and a plain `symbol` is not assignable to a `unique symbol`. The compiler is enforcing that only *this* symbol reaches `label`, which is precisely the guarantee that made a `unique symbol` the right key for the unforgeable brand back in [[branded-and-nominal-types]].

```quiz
id: ust-typeof
question: "Given `const tag: unique symbol = Symbol()`, what type names that exact symbol?"
options:
  - text: "`typeof tag`"
    correct: true
  - "`unique symbol` on its own"
  - "`symbol`"
  - "`tag` used directly as a type"
explain: "`typeof tag` is the type operator that reads the type of the value `tag`, which is the `unique symbol` tied to that binding. Writing `unique symbol` on its own would declare a *new* unique symbol type, not refer to this one, and `symbol` is the wide type that accepts any symbol."
```

## The class-member rule

The same "must be immutable" logic applies inside a class, more strictly: a class property whose type is `unique symbol` must be both **`static`** and **`readonly`**. An ordinary instance field would be a different symbol per instance, which cannot have a single fixed type, so the compiler rejects it:

```console runnable
$ cat > instmember.ts <<'EOF'
class Bad {
  readonly key: unique symbol = Symbol()
}
EOF

$ tsc --noEmit instmember.ts
instmember.ts(2,12): error TS1331: A property of a class whose type is a 'unique symbol' type must be both 'static' and 'readonly'.
```

`TS1331`. The fix is `static readonly key: unique symbol = Symbol()` — one symbol shared by the class itself, fixed for the program's life, which is the only shape a `unique symbol` member can take.

## What the compiler writes down

A `unique symbol` carries its identity into the emitted declaration file, so consumers of your types see the same specific symbol. Emit one and read it:

```console runnable
$ cat > uniqreveal.ts <<'EOF'
export const tag: unique symbol = Symbol("tag")

export type Tagged = { [tag]: boolean }

export const item: Tagged = { [tag]: true }
EOF

$ tsc --declaration --emitDeclarationOnly uniqreveal.ts

$ cat uniqreveal.d.ts
export declare const tag: unique symbol;
export type Tagged = {
    [tag]: boolean;
};
export declare const item: Tagged;
```

The declaration keeps `tag` typed `unique symbol` and uses the computed key `[tag]` in the `Tagged` type verbatim. Anyone importing this `.d.ts` gets the same `tag` identity, so the `[tag]` key in their code and yours are the *same* key. That is what lets a `unique symbol` act as a stable, cross-module marker — the identity is part of the published type, not a private runtime detail.

```quiz
id: ust-class
question: "What does TypeScript require of a class property typed `unique symbol`?"
options:
  - text: "It must be both `static` and `readonly`"
    correct: true
  - "It must be `private`"
  - "It must have an initializer but no modifiers"
  - "It must be an instance field"
explain: "A `unique symbol` is the type of one fixed symbol, so a per-instance field cannot have it. The property must be `static readonly` — one symbol, owned by the class and never reassigned — or the compiler reports `TS1331`."
```

```mistakes
- **Binding a `unique symbol` with `let`.** It must be `const` (`TS1332`). A reassignable binding cannot have a single-symbol type.
- **Writing `unique symbol` to refer to an existing one.** That declares a *new* unique symbol type. To name an existing symbol's type, use `typeof theSymbol`.
- **Giving a class an instance field of `unique symbol` type.** It must be `static readonly` (`TS1331`).
- **Expecting a plain `symbol` to satisfy a `unique symbol` parameter.** It will not — that is `TS2345`. Only the exact symbol, passed by its binding, is assignable.
```

## Practice

```task
id: ust-const
title: Fix a unique symbol binding
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/unique`. Write `brandkey.ts` that declares `const brandKey: unique symbol = Symbol("brand")` (note: `const`, not `let`), and prints `typeof brandKey` at runtime.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  symbol
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/unique
hints:
  - 'A `unique symbol` binding must be `const`, never `let`.'
  - 'At runtime, `typeof` a symbol is still `"symbol"`.'
  - 'Type-check with `tsc --noEmit brandkey.ts`.'
checks:
  - name: The unique symbol file type-checks
    run: cd /home/learner/lab/symbols-and-well-known-symbols/unique && tsc --noEmit brandkey.ts && echo clean
    expect: clean
  - name: It runs and reports the symbol type
    run: cd /home/learner/lab/symbols-and-well-known-symbols/unique && node brandkey.ts
    expect: 'symbol'
solution: |
  cd ~/lab/symbols-and-well-known-symbols/unique
  cat > brandkey.ts <<'EOF'
  const brandKey: unique symbol = Symbol("brand")
  console.log(typeof brandKey)
  EOF
  tsc --noEmit brandkey.ts
  node brandkey.ts
```

```task
id: ust-reject
title: Reject a plain symbol where a specific one is required
goal: |
  Still in `~/lab/symbols-and-well-known-symbols/unique`, write `strict.ts` with `const key: unique symbol = Symbol("k")`, a function `use(k: typeof key): string` returning `"ok"`, a passing call `use(key)`, and a failing call `use(Symbol())`. Confirm the compiler rejects the second call with `TS2345`.

  Capture the error by running `tsc --noEmit strict.ts` — it must mention `TS2345`.
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/unique
hints:
  - 'The parameter type is `typeof key`, the type of that one symbol.'
  - 'A plain `Symbol()` is typed `symbol`, which is too wide.'
  - 'A rejected argument is `TS2345`.'
checks:
  - name: The plain symbol is rejected as TS2345
    run: cd /home/learner/lab/symbols-and-well-known-symbols/unique && tsc --noEmit strict.ts 2>&1 | grep -q 'TS2345' && echo found
    expect: found
solution: |
  cd ~/lab/symbols-and-well-known-symbols/unique
  cat > strict.ts <<'EOF'
  const key: unique symbol = Symbol("k")
  function use(k: typeof key): string {
    return "ok"
  }
  use(key)
  use(Symbol())
  EOF
  tsc --noEmit strict.ts
```
