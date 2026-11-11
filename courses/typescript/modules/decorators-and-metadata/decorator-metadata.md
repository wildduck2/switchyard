---
id: decorator-metadata
title: "Decorator metadata"
summary: "Decorators can leave notes for later: each decorator's `context.metadata` is one shared object per class, and whatever decorators write there can be read back from the class through the well-known symbol `Symbol.metadata`. That is how a validation library marks which fields are required, or a serializer records a column name, without the class declaring any of it. There is one sharp edge: `Symbol.metadata` is so new that current Node does not define it, so you add a one-line polyfill — `(Symbol as { metadata: symbol }).metadata ??= Symbol(\"Symbol.metadata\")` — and you compile with the `esnext` library so the types exist. This lesson shows the runtime gap, the polyfill that closes it, a tag written by one decorator and read off the class, and a `required`-fields list that three field decorators build into the same shared bag."
minutes: 27
objectives:
  - "Write to `context.metadata` from a decorator"
  - "Read a class's metadata through `Symbol.metadata`"
  - "Add the `Symbol.metadata` polyfill current runtimes still need"
  - "Compile metadata code with `--target esnext` so the types exist"
  - "Build one shared metadata bag from several decorators"
sources:
  - title: "TypeScript 5.2 release notes: Decorator Metadata"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#decorator-metadata
  - title: "TC39: Decorator Metadata proposal"
    url: https://github.com/tc39/proposal-decorator-metadata
resources:
  - title: "TypeScript tsconfig reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
    kind: docs
    note: "The `lib` option controls which built-in type declarations are in scope. Decorator metadata's types live in the `esnext` (decorators) library, which `--target esnext` pulls in — the reason the metadata examples use that target."
  - title: "MDN: Symbol"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol
    kind: reference
    note: "`Symbol.metadata` is a well-known symbol, like `Symbol.iterator`. MDN's Symbol page explains well-known symbols and why creating one with `Symbol(\"...\")` as a polyfill is a stand-in until the engine ships its own."
---

## The runtime gap

Decorator metadata is addressed by a **well-known symbol**, `Symbol.metadata`, the same way iteration is addressed by `Symbol.iterator`. The catch is that it is very new, and the Node you are running has not shipped it yet. Check:

```console runnable
$ mkdir -p ~/lab/decorators-and-metadata/decorator-metadata

$ cd ~/lab/decorators-and-metadata/decorator-metadata

$ cat > gap.ts <<'EOF'
console.log(typeof Symbol.metadata)
EOF

$ tsc --target esnext --noEmit gap.ts

$ tsx gap.ts
undefined
```

The type-check passes — `--target esnext` brings the `Symbol.metadata` *type* into scope — but at runtime `typeof Symbol.metadata` is `undefined`, because the engine has no such symbol. Read metadata off a class with `Class[Symbol.metadata]` as things stand and you are really writing `Class[undefined]`, which is `undefined`. The metadata the decorators carefully wrote is unreachable until you supply the symbol yourself.

## The one-line polyfill

The fix, recommended in the TypeScript release notes, is to define the symbol if the runtime has not:

```text
(Symbol as { metadata: symbol }).metadata ??= Symbol("Symbol.metadata")
```

Put that line once, at the top of your entry file. `??=` assigns only if the left side is `undefined`, so on a future engine that ships `Symbol.metadata` the line does nothing. The cast `(Symbol as { metadata: symbol })` is there because the library types `Symbol.metadata` as a read-only `unique symbol`; without the cast, assigning to it is a "cannot assign to read-only property" error. The cast steps around that so the polyfill can run.

With the symbol defined, the metadata machinery has somewhere to put the bag, and reads start working:

```console runnable
$ cd ~/lab/decorators-and-metadata/decorator-metadata

$ cat > tag.ts <<'EOF'
(Symbol as { metadata: symbol }).metadata ??= Symbol("Symbol.metadata")

function tagged(tag: string) {
  return function (value: unknown, context: ClassDecoratorContext) {
    context.metadata.tag = tag
  }
}

@tagged("widget")
class Button {}

const md = Button[Symbol.metadata]
console.log(md)
EOF

$ tsc --target esnext --noEmit tag.ts

$ tsx tag.ts
[Object: null prototype] { tag: 'widget' }
```

The factory `tagged("widget")` returns a class decorator that writes `context.metadata.tag = "widget"`. After the class is built, `Button[Symbol.metadata]` returns that metadata object, and it holds `{ tag: 'widget' }`. The `[Object: null prototype]` prefix is the runtime telling you this object has **no prototype** — the metadata bag is created with `Object.create(null)` so stray inherited keys like `toString` can never collide with your metadata. It is a plain bag of exactly what the decorators put there.

```quiz
id: dm-symbol-undefined
question: "You read `Class[Symbol.metadata]` and get `undefined`, even though a decorator wrote to `context.metadata`. What is the most likely cause?"
options:
  - text: "The runtime does not define `Symbol.metadata`, so the subscript is `Class[undefined]`; add the polyfill `Symbol.metadata ??= Symbol(\"Symbol.metadata\")`"
    correct: true
  - "Metadata can only be read inside a decorator, never off the class"
  - "`context.metadata` is read-only and the write was ignored"
  - "You must call `Class.getMetadata()` instead of using the symbol"
explain: "Current Node does not ship `Symbol.metadata`, so the well-known symbol is `undefined` and `Class[Symbol.metadata]` indexes with `undefined`. Defining the symbol with the one-line polyfill gives the machinery a stable key and makes reads work."
```

## One bag, many decorators

The power of metadata is that `context.metadata` is the **same object** for every decorator on a class. Several decorators can contribute to one shared record — the classic use is marking which fields a validator must check:

```console runnable
$ cd ~/lab/decorators-and-metadata/decorator-metadata

$ cat > required.ts <<'EOF'
(Symbol as { metadata: symbol }).metadata ??= Symbol("Symbol.metadata")

function required(value: undefined, context: ClassFieldDecoratorContext) {
  const list = (context.metadata.required ??= []) as string[]
  list.push(String(context.name))
}

class Form {
  @required name = ""
  email = ""
  @required age = 0
}

const meta = Form[Symbol.metadata]
console.log(meta?.required)
EOF

$ tsc --target esnext --noEmit required.ts

$ tsx required.ts
[ 'name', 'age' ]
```

Two fields carry `@required`; `email` does not. Each `@required` application runs the same decorator, which finds the shared `context.metadata`, makes a `required` array on it the first time (`??= []`), and pushes its own field name. The result, read off the class, is `[ 'name', 'age' ]` — exactly the fields marked, in the order their decorators ran. A validator can now read `Form[Symbol.metadata].required` and know what to check, with no hand-maintained list anywhere. The `meta?.required` uses optional chaining because the metadata type is still "possibly absent" to the compiler; in practice the polyfill guarantees it is there.

```quiz
id: dm-shared-bag
question: "Three field decorators on one class each write to `context.metadata`. How many metadata objects are there?"
options:
  - text: "One — `context.metadata` is the same shared object for every decorator on the class, so they all contribute to it"
    correct: true
  - "Three — each decorator gets its own private metadata object"
  - "One per field, so three, merged at the end"
  - "None until you call a merge function"
explain: "All decorators on a class share a single metadata object, reachable later as `Class[Symbol.metadata]`. That is what lets separate decorators cooperate — building one list of required fields, say — without coordinating directly."
```

```mistakes
- **Forgetting the polyfill.** Without `Symbol.metadata ??= Symbol("Symbol.metadata")`, current Node leaves the symbol `undefined` and `Class[Symbol.metadata]` reads as `undefined`. Add it once at the entry point.
- **Compiling metadata code without `esnext`.** The `Symbol.metadata` and `context.metadata` *types* live in the esnext library. Type-check with `--target esnext` (or set `lib`), or you get `TS2550` and friends.
- **Dropping the cast in the polyfill.** `Symbol.metadata` is typed as a read-only `unique symbol`. Assigning to it needs `(Symbol as { metadata: symbol })`, or the compiler rejects the write.
- **Expecting a normal prototype on the bag.** The metadata object is `Object.create(null)` — hence `[Object: null prototype]`. It has no `hasOwnProperty`, `toString`, and so on; treat it as a plain key/value store.
```

## Practice

```task
id: dm-column
title: Record a column name per field and read it back
goal: |
  Work in `~/lab/decorators-and-metadata/decorator-metadata`. Write
  `columns.ts` that starts with the `Symbol.metadata` polyfill, then defines
  a field-decorator factory `column(name: string)` that records a mapping
  from the field's name to the given column name into a shared
  `context.metadata.columns` object (create it with `??= {}` the first
  time).

  Apply `@column("full_name")` to a `name` field and `@column("years")` to
  an `age` field on a class `Row`. After the class, read
  `Row[Symbol.metadata]` and print its `columns` value.

  Type-check with `tsc --target esnext --noEmit columns.ts`, and running it
  with `tsx` must print exactly:

  ```
  [Object: null prototype] { name: 'full_name', age: 'years' }
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/decorator-metadata
hints:
  - 'First line: `(Symbol as { metadata: symbol }).metadata ??= Symbol("Symbol.metadata")`.'
  - 'The factory returns `function (value: undefined, context: ClassFieldDecoratorContext) { ... }`; inside, do `const cols = (context.metadata.columns ??= {}) as Record<string, string>` then `cols[String(context.name)] = name`.'
  - 'Because the shared `columns` object is itself a null-prototype metadata entry, printing it shows the `[Object: null prototype]` prefix — assign into the metadata bag directly rather than a fresh `{}` to match the expected output.'
checks:
  - name: The file type-checks under esnext
    run: cd /home/learner/lab/decorators-and-metadata/decorator-metadata && tsc --target esnext --noEmit columns.ts && echo ok
    expect: ok
  - name: It includes the Symbol.metadata polyfill
    run: cd /home/learner/lab/decorators-and-metadata/decorator-metadata && grep -qE 'metadata \?\?= Symbol' columns.ts && echo ok
    expect: ok
  - name: Running it prints the column mapping read off the class
    run: cd /home/learner/lab/decorators-and-metadata/decorator-metadata && tsx columns.ts
    expect: "[Object: null prototype] { name: 'full_name', age: 'years' }"
solution: |
  cd ~/lab/decorators-and-metadata/decorator-metadata
  cat > columns.ts <<'EOF'
  (Symbol as { metadata: symbol }).metadata ??= Symbol("Symbol.metadata")

  function column(name: string) {
    return function (value: undefined, context: ClassFieldDecoratorContext) {
      const cols = (context.metadata.columns ??= Object.create(null)) as Record<string, string>
      cols[String(context.name)] = name
    }
  }

  class Row {
    @column("full_name") name = ""
    @column("years") age = 0
  }

  const meta = Row[Symbol.metadata]
  console.log(meta?.columns)
  EOF
  tsx columns.ts
```
