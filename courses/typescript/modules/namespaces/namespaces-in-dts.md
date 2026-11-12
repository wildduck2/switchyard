---
id: namespaces-in-dts
title: "Namespaces in .d.ts"
summary: "You will rarely write a namespace, but you will read them constantly in declaration files — `declare namespace` groups the types a library exposes, and the compiler even emits that form when it writes a `.d.ts` for a namespace of your own. This lesson generates a declaration file from a namespace to see the shape, then reads an ambient `declare namespace` that types a global API, confirming that the `.d.ts` must be part of the compilation for its names to resolve. The goal is fluent reading: recognising the construct and knowing what it promises."
minutes: 25
objectives:
  - "Emit a `.d.ts` from a namespace and read the `declare namespace` it produces"
  - "Explain that a declaration file carries types only, with no runtime code"
  - "Read an ambient `declare namespace` that types a global API"
  - "Include an ambient `.d.ts` in a compilation so its names resolve"
  - "Recognise why a missing declaration file raises `TS2304`"
sources:
  - title: "TypeScript Handbook: Declaration Files — Library Structures"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/library-structures.html
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "TypeScript Handbook: Declaration Files — Deep Dive"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/deep-dive.html
resources:
  - title: "TypeScript Handbook: Declaration File Templates — Global .d.ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/global-d-ts.html
    kind: docs
    note: "The template for a library that exposes a global. It uses `declare namespace` to group the global's members — the exact shape this lesson reads. Writing these in full is the subject of the declaration-files module."
  - title: "DefinitelyTyped repository"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped
    kind: reference
    note: "The `@types/*` packages. Open almost any older entry and you will find `declare namespace`; this is the single biggest reason to read the construct fluently."
---

## The compiler writes namespaces too

When TypeScript emits a declaration file for a namespace, it uses `declare namespace` — the same form you read in library typings. Write a small namespace and ask the compiler for its `.d.ts`:

```console runnable
$ mkdir -p ~/lab/namespaces/dts

$ cd ~/lab/namespaces/dts

$ cat > money.ts <<'EOF'
namespace Money {
  export interface Amount {
    cents: number
    currency: string
  }
  export function format(a: Amount): string {
    return `${(a.cents / 100).toFixed(2)} ${a.currency}`
  }
  export const zero: Amount = { cents: 0, currency: "USD" }
}
console.log(Money.format({ cents: 1299, currency: "USD" }))
EOF

$ tsx money.ts
12.99 USD
```

That is the implementation. Now emit only its types:

```console runnable
$ tsc --declaration --emitDeclarationOnly money.ts

$ cat money.d.ts
declare namespace Money {
    interface Amount {
        cents: number;
        currency: string;
    }
    function format(a: Amount): string;
    const zero: Amount;
}
```

Read the `.d.ts` closely, because this is the form you meet in the wild. `declare namespace Money` says "a value called `Money` exists; here is its shape." The `declare` keyword marks it as **ambient** — a description of something that exists elsewhere, with no body and no runtime code. Inside, `function format(a: Amount): string;` has a signature and a semicolon but no implementation, and `const zero: Amount;` names a constant with no value. A declaration file is types only: it tells the compiler what is there, and promises nothing runs. The members are not marked `export` here because, inside an ambient `declare namespace`, everything declared is visible on the namespace — the generated form drops the keyword.

```quiz
id: nid-what-is-declare
question: "In a `.d.ts`, what does `declare namespace Money { function format(a: Amount): string; }` provide?"
options:
  - text: "A type-only description of a `Money` value and its `format` member — no implementation, no runtime code"
    correct: true
  - "A runnable namespace that builds a `Money` object when imported"
  - "A class named `Money` with a static `format` method"
  - "An instruction to download the `Money` package at runtime"
explain: "A declaration file carries types only. `declare namespace` describes the shape of a value that exists elsewhere; the function has a signature but no body. It tells the compiler what is available and emits nothing."
```

## Reading an ambient namespace that types a global

The most common reason a library ships `declare namespace` is to type a **global** — an object that exists at runtime (loaded by a script tag, injected by a host, polyfilled) but has no `import`. The declaration file describes that global's API. Here is a stand-in: a `.d.ts` that says a global `Legacy` exists with a `connect` function and an `Options` type.

```console runnable
$ cat > legacy.d.ts <<'EOF'
declare namespace Legacy {
  interface Options {
    retries: number
  }
  function connect(url: string, opts: Options): string
}
EOF

$ cat > consumer.ts <<'EOF'
const dsn = Legacy.connect("db://localhost", { retries: 3 })
const line: string = dsn
console.log(line.length)
EOF
```

`consumer.ts` uses `Legacy` as if it were a global in scope — no import, just `Legacy.connect(...)`. The types come entirely from the declaration file. Type-check the two together and the compiler is satisfied, because the ambient namespace tells it `Legacy.connect` takes a URL and an `Options` and returns a `string`:

```console runnable
$ tsc --noEmit legacy.d.ts consumer.ts

$ echo "exit $?"
exit 0
```

Clean, exit 0. The `.d.ts` supplied the shape; `{ retries: 3 }` matched `Options`, and `dsn` was typed `string`, so assigning it to `line: string` was fine. No code ran — this is a pure type-check, which is exactly how you consume a global API that something else provides at runtime.

## The declaration must be in the compilation

The names in an ambient namespace resolve only if the `.d.ts` is part of what the compiler reads. Type-check `consumer.ts` on its own, without `legacy.d.ts`, and `Legacy` is unknown:

```console runnable
$ tsc --noEmit consumer.ts
consumer.ts(1,13): error TS2304: Cannot find name 'Legacy'.
```

`TS2304: Cannot find name 'Legacy'` is the compiler saying the name is nowhere in scope. A real project pulls the declaration in through its `tsconfig` — the `include` globs, the `types`/`typeRoots` settings, or a package's bundled typings — so you do not pass files by hand. But the principle is the one shown here: an ambient `declare namespace` is only as present as the compilation that includes it. When a global type is "missing" despite the `.d.ts` existing, the fix is almost always to get that file into the program, not to change the declaration. (The mechanics of including declaration files belong to [[tsconfig-in-depth]] and [[module-resolution]].)

```quiz
id: nid-2304
question: "`consumer.ts` uses a global `Legacy` typed by `legacy.d.ts`, but `tsc --noEmit consumer.ts` reports `TS2304: Cannot find name 'Legacy'`. Why?"
options:
  - text: "The declaration file was not part of the compilation, so the ambient `Legacy` was never in scope"
    correct: true
  - "Ambient namespaces cannot type globals at all"
  - "`Legacy` needs an `import` statement in `consumer.ts`"
  - "The `.d.ts` has a syntax error"
explain: "An ambient `declare namespace` resolves only when its `.d.ts` is in the compilation. Passing `consumer.ts` alone leaves `Legacy` undefined. In a real project the `tsconfig` includes the declaration; here, naming the file fixes it."
```

```mistakes
- **Expecting a `.d.ts` to run.** A declaration file is types only — signatures and `declare`d shapes, no bodies. The runtime value it describes comes from somewhere else.
- **Adding an `import` for an ambient global.** A global typed by `declare namespace` is already in scope once its `.d.ts` is in the compilation. Importing it is wrong; include the declaration instead.
- **Reading `declare` as an error.** `declare` is correct and required in ambient contexts; it marks "this exists elsewhere". Its absence inside a generated `declare namespace` is also correct — members there are visible without the `export` keyword.
- **Assuming a missing global type means the typings are broken.** Usually the `.d.ts` is fine but not included. Check the compilation (`include`, `types`) before suspecting the declaration.
```

## Practice

```task
id: nid-emit-dts
title: Emit a declaration from a namespace
goal: |
  Work in `~/lab/namespaces/emit`. Write `units.ts` with a `namespace Units` that exports `interface Length { meters: number }` and `function toFeet(l: Length): number` (returns `l.meters * 3.281`). Also print `Units.toFeet({ meters: 10 })`:

  ```
  32.81
  ```

  Then emit a declaration file with `tsc --declaration --emitDeclarationOnly units.ts` and confirm it contains `declare namespace Units`.
setup: |
  mkdir -p /home/learner/lab/namespaces/emit
hints:
  - 'Put `export interface Length` and `export function toFeet` inside `namespace Units`.'
  - 'Run `tsx units.ts` to see the printed value, then `tsc --declaration --emitDeclarationOnly units.ts`.'
  - 'Grep `units.d.ts` for `declare namespace Units`.'
checks:
  - name: The namespace runs
    run: cd /home/learner/lab/namespaces/emit && tsx units.ts
    expect: "32.81"
  - name: The emitted declaration uses declare namespace
    run: cd /home/learner/lab/namespaces/emit && tsc --declaration --emitDeclarationOnly units.ts && grep -q 'declare namespace Units' units.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/emit
  cat > units.ts <<'EOF'
  namespace Units {
    export interface Length {
      meters: number
    }
    export function toFeet(l: Length): number {
      return l.meters * 3.281
    }
  }
  console.log(Units.toFeet({ meters: 10 }))
  EOF
  tsx units.ts
  tsc --declaration --emitDeclarationOnly units.ts
  cat units.d.ts
```

```task
id: nid-read-ambient
title: Type-check against an ambient namespace
goal: |
  Work in `~/lab/namespaces/ambient`. Write `sdk.d.ts` declaring a global namespace: `declare namespace Sdk { function version(): string }`. Then write `use.ts` that calls `const v: string = Sdk.version()` and logs `v.length` (no import). Type-check both together with `tsc --noEmit sdk.d.ts use.ts` and confirm it is clean (exits 0). Then confirm that type-checking `use.ts` alone fails because the declaration is missing.
setup: |
  mkdir -p /home/learner/lab/namespaces/ambient
hints:
  - 'The `.d.ts` holds `declare namespace Sdk { function version(): string }` — a signature, no body.'
  - '`use.ts` uses `Sdk.version()` with no import; the type comes from the `.d.ts`.'
  - 'Checking `use.ts` alone raises `TS2304: Cannot find name ''Sdk''`.'
checks:
  - name: With the declaration included, the type-check is clean
    run: cd /home/learner/lab/namespaces/ambient && tsc --noEmit sdk.d.ts use.ts && echo clean
    expect: clean
  - name: Without the declaration, the name is unresolved
    run: cd /home/learner/lab/namespaces/ambient && tsc --noEmit use.ts 2>&1 | grep -q 'TS2304' && echo missing
    expect: missing
solution: |
  cd ~/lab/namespaces/ambient
  cat > sdk.d.ts <<'EOF'
  declare namespace Sdk {
    function version(): string
  }
  EOF
  cat > use.ts <<'EOF'
  const v: string = Sdk.version()
  console.log(v.length)
  EOF
  tsc --noEmit sdk.d.ts use.ts && echo clean
  tsc --noEmit use.ts 2>&1 | grep -q 'TS2304' && echo missing
```
