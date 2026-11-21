---
id: unique-symbol-types
title: "unique symbol types"
summary: "Most symbols have the wide type `symbol`, but TypeScript has a narrower type for one specific symbol. A `unique symbol` is the type of the symbol bound to one `const`, and of no other. This lesson declares a `unique symbol` and shows why it must be `const`, because a `let` is `TS1332`. It names the type elsewhere with `typeof` and sees `TS2345` reject a plain `symbol` where a specific one is required. It also shows that a class member typed `unique symbol` must be `static` and `readonly`, or it is `TS1331`, and reads the declaration that the compiler emits for one."
minutes: 25
objectives:
  - "Declare a `unique symbol` and explain how it differs from `symbol`"
  - "See why a `unique symbol` binding must be `const` (`TS1332`)"
  - "Refer to the type of a `unique symbol` with `typeof`"
  - "See `TS2345` reject a plain `symbol` where a specific symbol is required"
  - "Know the `static` and `readonly` rule for a class member of `unique symbol` type (`TS1331`)"
sources:
  - title: "TypeScript Handbook: Symbols (unique symbol)"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html#unique-symbol
  - title: "TypeScript Handbook: Typeof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
  - title: "MDN: Symbol"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol
resources:
  - title: "TypeScript Handbook: Symbols"
    url: https://www.typescriptlang.org/docs/handbook/symbols.html
    kind: reference
    note: "The whole chapter. It says that `unique symbol` is a subtype of `symbol`, produced only by `Symbol()`, `Symbol.for()` or an explicit annotation, and allowed only on `const` declarations and `readonly static` properties. It also lists the well-known symbols that the next lessons use."
  - title: "TypeScript Release Notes: TypeScript 2.7 (unique symbol)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-7.html#unique-symbol
    kind: reference
    note: "The release that introduced `unique symbol`. Its examples show a `let` that is rejected, `typeof` used to refer to a specific symbol, a `static readonly` class property, and an error for comparing two different unique symbols."
---

## A type for one specific symbol

The type `symbol` is the type of every symbol. It is wide, because it tells the compiler that a value is some symbol, not which one. For the cases where identity matters in the types, such as a fixed key, a brand or a marker, TypeScript has a narrower type. A *`unique symbol`* is the type of exactly one symbol, the one bound to a particular `const`. No other symbol has that type, not even another `unique symbol`. A `const` set with `Symbol()` gets this type without an annotation, which is why the creating-symbols lesson saw `TS2367` for `a === b`.

Because the type is tied to one binding that never changes, a `unique symbol` must be `const`. Try it with `let` and the compiler stops you:

```console runnable
$ mkdir -p ~/lab/symbols-and-well-known-symbols/unique

$ cd ~/lab/symbols-and-well-known-symbols/unique

$ cat > uniqlet.ts <<'EOF'
let wrong: unique symbol = Symbol()
EOF

$ tsc --noEmit uniqlet.ts
uniqlet.ts(1,5): error TS1332: A variable whose type is a 'unique symbol' type must be 'const'.
```

The position `(1,5)` points at the name `wrong`. `TS1332` says that a variable of `unique symbol` type has to be `const`. A `let` could be reassigned to a different symbol, so its type could not stand for one fixed symbol, and the compiler forbids it. Change `let` to `const` and the file compiles.

## Referring to its type with `typeof`

Once you have a `const` of `unique symbol` type, you refer to the type of that symbol elsewhere with the `typeof` type operator. This is how a function says that it accepts this exact symbol and no other:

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

`label(tag)` compiles, because `tag` is the exact symbol that the parameter type `typeof tag` names. `label(other)` is `TS2345` at `(10,7)`, the argument `other`. `other` is typed `symbol`, the wide type, and a plain `symbol` is not assignable to a `unique symbol`. The compiler makes sure that only this one symbol reaches `label`. [[branded-and-nominal-types]] uses the same guarantee to make a brand key that no other code can forge.

```quiz
id: ust-typeof
question: "Given `const tag: unique symbol = Symbol()`, what type names that exact symbol?"
options:
  - text: "`typeof tag`, because the `typeof` type operator reads the type of the value `tag`"
    correct: true
  - "`unique symbol` on its own, because there is only one unique symbol type"
  - "`symbol`, because it is the type of every symbol"
  - "`tag` used directly as a type, because a `const` name is also a type name"
explain: "`typeof tag` reads the type of the value `tag`, which is the `unique symbol` tied to that binding. `unique symbol` on its own is allowed only on a `const` or a `static readonly` property, and in a parameter it is `TS1335`. `symbol` is the wide type that accepts any symbol, and `tag` alone is a value, not a type."
```

## The class-member rule

The same rule applies inside a class, and it is stricter there. A class property whose type is `unique symbol` must be both `static` and `readonly`. An instance field would hold a different symbol for each instance, which cannot have one fixed type, so the compiler rejects it:

```console runnable
$ cat > instmember.ts <<'EOF'
class Bad {
  readonly key: unique symbol = Symbol()
}
EOF

$ tsc --noEmit instmember.ts
instmember.ts(2,12): error TS1331: A property of a class whose type is a 'unique symbol' type must be both 'static' and 'readonly'.
```

The position `(2,12)` points at `key`, and the error is `TS1331`. The fix is `static readonly key: unique symbol = Symbol()`, a single symbol that belongs to the class itself and never changes while the program runs. That is the only form a `unique symbol` member can take.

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

The declaration keeps `tag` typed `unique symbol` and copies the computed key `[tag]` into the `Tagged` type unchanged. Anyone who imports this `.d.ts` gets the same `tag`, so the `[tag]` key in their code and in yours is the same key. That is what lets a `unique symbol` act as a fixed marker across modules, because its identity is part of the published type and not only a runtime detail.

```quiz
id: ust-class
question: "What does TypeScript require of a class property typed `unique symbol`?"
options:
  - text: "It must be both `static` and `readonly`, because only then is it one symbol that never changes"
    correct: true
  - "It must be `private`, because a unique symbol has to stay hidden"
  - "It must have an initializer and no modifiers, because modifiers would change its type"
  - "It must be an instance field, because each object needs its own symbol"
explain: "A `unique symbol` is the type of one fixed symbol, so a field with a value for each instance cannot have it. The property must be `static readonly`, one symbol that belongs to the class and is never reassigned, or the compiler reports `TS1331`."
```

```mistakes
- **Binding a `unique symbol` with `let`.** It must be `const`, or the compiler reports `TS1332`. A variable that can be reassigned cannot have the type of one symbol.
- **Writing `unique symbol` to refer to an existing symbol.** In a parameter or other type position, `unique symbol` is `TS1335`, not allowed here. To name the type of an existing symbol, use `typeof theSymbol`.
- **Giving a class an instance field of `unique symbol` type.** It must be `static readonly`, or the compiler reports `TS1331`.
- **Expecting a plain `symbol` to satisfy a `unique symbol` parameter.** It does not, and the call is `TS2345`. Only the exact symbol, passed through its binding, is assignable.
- **Comparing two `const` symbols.** `a === b` is `TS2367`, because the compiler treats two unique symbols as never equal. That also happens for two constants set with the same `Symbol.for` key, which are equal at runtime, so annotate such constants as `symbol`.
```

## Practice

```task
id: ust-const
title: Fix a unique symbol binding
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/unique`. Write `brandkey.ts` with two parts:

  - A declaration `const brandKey: unique symbol = Symbol("brand")`, with `const` and not `let`.
  - A `console.log` that prints `typeof brandKey`.

  The file must type-check with `tsc --noEmit brandkey.ts`, and the output of `node brandkey.ts` must be exactly:

  ```
  symbol
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/unique
hints:
  - 'A `unique symbol` binding must be `const`, never `let`.'
  - 'At runtime, `typeof` of a symbol is still `"symbol"`.'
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
  Work in `~/lab/symbols-and-well-known-symbols/unique`. Write `strict.ts` with three parts:

  - A declaration `const key: unique symbol = Symbol("k")`.
  - A function `use(k: typeof key): string` that returns `"ok"`.
  - A call `use(key)` that compiles, and a call `use(Symbol())` that the compiler rejects.

  The check runs `tsc --noEmit strict.ts`, and its output must contain `TS2345`.
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/unique
hints:
  - 'The parameter type is `typeof key`, the type of that one symbol.'
  - 'A plain `Symbol()` passed directly is typed `symbol`, which is too wide.'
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
