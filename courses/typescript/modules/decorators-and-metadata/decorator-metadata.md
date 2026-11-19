---
id: decorator-metadata
title: "Decorator metadata"
summary: "Decorators can leave notes for later. The `context.metadata` that each decorator receives is one shared object for each class, and whatever decorators write there can be read back from the class through the well-known symbol `Symbol.metadata`. That is how a validation library marks which fields are required, or a serializer records a column name, without the class declaring any of it. There is one catch. `Symbol.metadata` is so new that current Node does not define it, so you add a one-line polyfill, `(Symbol as { metadata: symbol }).metadata ??= Symbol(\"Symbol.metadata\")`, and you compile with the `esnext` library so that the types exist. This lesson shows the runtime gap, the polyfill that closes it, a tag that one decorator writes and the class gives back, and a list of required fields that two field decorators build in the same shared object."
minutes: 27
objectives:
  - "Write to `context.metadata` from a decorator"
  - "Read the metadata of a class through `Symbol.metadata`"
  - "Add the `Symbol.metadata` polyfill that current runtimes still need"
  - "Compile metadata code with `--target esnext` so that the types exist"
  - "Build one shared metadata object from several decorators"
sources:
  - title: "TypeScript 5.2 release notes: Decorator Metadata"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#decorator-metadata
  - title: "TC39: Decorator Metadata proposal"
    url: https://github.com/tc39/proposal-decorator-metadata
resources:
  - title: "TSConfig Reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
    kind: docs
    note: "The `lib` option controls which built-in type declarations are in scope. The types for decorator metadata live in the `esnext.decorators` library, which `--target esnext` includes. That is why the metadata examples use that target."
  - title: "MDN: Symbol"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol
    kind: reference
    note: "`Symbol.metadata` is a well-known symbol, like `Symbol.iterator`. The MDN page explains well-known symbols, which helps you see why a symbol made with `Symbol(\"...\")` can stand in until the engine ships its own."
---

## The runtime gap

Decorator metadata is reached through a *well-known symbol*, `Symbol.metadata`, the same way that iteration is reached through `Symbol.iterator`. The catch is that it is new, and the Node you are running does not have it yet. Check:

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

`tsc` prints nothing, so the type check passes, because `--target esnext` brings the type of `Symbol.metadata` into scope. At runtime, `typeof Symbol.metadata` is `undefined`, because the engine has no such symbol. If you read metadata from a class with `Class[Symbol.metadata]` now, you are in fact writing `Class[undefined]`, which is `undefined`. The metadata that the decorators wrote stays out of reach until you supply the symbol yourself.

## The one-line polyfill

The fix, which the TypeScript release notes recommend, is to define the symbol if the runtime has not:

```text
(Symbol as { metadata: symbol }).metadata ??= Symbol("Symbol.metadata")
```

Put that line once, at the top of your entry file. `??=` assigns only if the left side is `null` or `undefined`, so on a future engine that ships `Symbol.metadata`, the line does nothing. The cast `(Symbol as { metadata: symbol })` is there because the library types `Symbol.metadata` as a read-only `unique symbol`. Without the cast, the assignment fails with `TS2540: Cannot assign to 'metadata' because it is a read-only property.` The cast gets around that so that the polyfill can run.

With the symbol defined, the decorator runtime has a key to store the metadata under, and reads start working:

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

The factory `tagged("widget")` returns a class decorator that writes `context.metadata.tag = "widget"`. After the class is built, `Button[Symbol.metadata]` returns that metadata object, and it holds `{ tag: 'widget' }`. The `[Object: null prototype]` prefix is how Node says that this object has no prototype. The metadata object is created with `Object.create(null)`, so inherited keys such as `toString` can never collide with your metadata. It holds only what the decorators put there.

```quiz
id: dm-symbol-undefined
question: "You read `Class[Symbol.metadata]` and get `undefined`, even though a decorator wrote to `context.metadata`. What is the most likely cause?"
options:
  - text: "The missing polyfill, because the runtime does not define `Symbol.metadata`, so the read is `Class[undefined]`"
    correct: true
  - "Reading from the class, because metadata can only be read inside a decorator"
  - "A read-only `context.metadata`, because the runtime ignored the write"
  - "Using the symbol, because you must call `Class.getMetadata()` instead"
explain: "Current Node does not ship `Symbol.metadata`, so the well-known symbol is `undefined` and `Class[Symbol.metadata]` reads the key `undefined`. Defining the symbol with the one-line polyfill gives the runtime a stable key and makes reads work."
```

## One bag, many decorators

The strength of metadata is that `context.metadata` is the same object for every decorator on a class. Several decorators can add to one shared record. The classic use is marking which fields a validator must check:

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

Two fields carry `@required`, and `email` does not. Each `@required` runs the same decorator, which finds the shared `context.metadata`, makes a `required` array on it the first time with `??= []` and pushes its own field name. The result, read from the class, is `[ 'name', 'age' ]`, which are the marked fields in the order that their decorators ran. A validator can now read `Form[Symbol.metadata].required` and know what to check, with no list kept by hand anywhere. `meta?.required` uses optional chaining because the library types `Form[Symbol.metadata]` as `DecoratorMetadata | null`. Without the `?.`, the read fails with `TS18047: 'meta' is possibly 'null'.`, although the polyfill makes sure that the object is there.

```quiz
id: dm-shared-bag
question: "Three field decorators on one class each write to `context.metadata`. How many metadata objects are there?"
options:
  - text: "One, because `context.metadata` is the same object for every decorator on the class"
    correct: true
  - "Three, because each decorator gets its own private metadata object"
  - "Three, because there is one for each field and they merge at the end"
  - "None, because the object exists only after you call a merge function"
explain: "All decorators on a class share a single metadata object, which you can reach later as `Class[Symbol.metadata]`. That is what lets separate decorators work together, such as building one list of required fields, without knowing about each other."
```

```mistakes
- **Forgetting the polyfill.** Without `Symbol.metadata ??= Symbol("Symbol.metadata")`, current Node leaves the symbol `undefined`, and `Class[Symbol.metadata]` reads as `undefined`. Add it once at the entry point.
- **Compiling metadata code without `esnext`.** The types for `Symbol.metadata` live in the esnext library. Without `--target esnext` or a matching `lib`, the compiler reports `TS2550: Property 'metadata' does not exist on type 'SymbolConstructor'.`, along with `TS18048` because `context.metadata` may be `undefined` and `TS2352` on the cast in the polyfill.
- **Dropping the cast in the polyfill.** `Symbol.metadata` is typed as a read-only `unique symbol`. Assigning to it needs `(Symbol as { metadata: symbol })`, or the compiler stops with `TS2540`.
- **Expecting a normal prototype on the metadata object.** The metadata object is made with `Object.create(null)`, which is why it prints with `[Object: null prototype]`. It has no `hasOwnProperty`, `toString` or other inherited methods, so treat it as a plain store of keys and values.
```

## Practice

```task
id: dm-column
title: Record a column name for each field and read it back
goal: |
  Work in `~/lab/decorators-and-metadata/decorator-metadata`. Write
  `columns.ts` that starts with the `Symbol.metadata` polyfill. Then define
  a factory `column(name: string)` for field decorators. It records the
  name of the field, mapped to the given column name, in a shared
  `context.metadata.columns` object. Create that object the first time
  with `??= Object.create(null)`.

  On a class `Row`, apply `@column("full_name")` to a `name` field and
  `@column("years")` to an `age` field. After the class, read
  `Row[Symbol.metadata]` and print its `columns` value.

  One check runs `tsc --target esnext --noEmit columns.ts`, which must
  report no errors. Another looks for the polyfill in `columns.ts`. The
  output of `tsx columns.ts` must be exactly:

  ```
  [Object: null prototype] { name: 'full_name', age: 'years' }
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/decorator-metadata
hints:
  - 'The first line is `(Symbol as { metadata: symbol }).metadata ??= Symbol("Symbol.metadata")`.'
  - 'The factory returns `function (value: undefined, context: ClassFieldDecoratorContext) { ... }`. Inside it, write `const cols = (context.metadata.columns ??= Object.create(null)) as Record<string, string>` and then `cols[String(context.name)] = name`.'
  - 'The `[Object: null prototype]` prefix comes from `Object.create(null)`. A plain `??= {}` prints `{ name: ''full_name'', age: ''years'' }` with no prefix, which does not match.'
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
