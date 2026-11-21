---
id: typeof-import
title: "typeof import"
summary: "`typeof import(\"./module\")` is the type of a whole module's value exports, read without importing the module at runtime. Index it, as in `typeof import(\"./m\")[\"name\"]`, to get the type of one export, and use the plain `import(\"./m\").SomeType` form to reach an exported type. It lets you depend on a module's shape without a runtime dependency on the module itself. This lesson reads a module's exported value, function and type through import types, all at the type level, with nothing loaded."
minutes: 23
objectives:
  - "Get a module's export types with `typeof import(\"./module\")`"
  - "Read one export's type by indexing the import type"
  - "Reach an exported type with the `import(\"./module\").Name` form"
  - "Explain that an import type adds no runtime import"
  - "Know that the type-level import type accepts a `.ts` path a runtime import would not"
sources:
  - title: "TypeScript 2.9 release notes: import types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-9.html#import-types
  - title: "TypeScript Handbook: The typeof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
resources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: docs
    note: "Named and default exports, which are what an import type reads. [[modules]] covers them in full, and this lesson only queries an existing module's types."
  - title: "TypeScript Handbook: Modules reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The resolution rules behind an import path, including when a `.ts` extension is accepted. The import type is more lenient than a runtime import here."
---

## A module's type, without importing it

An import type is written `import("./path")` in a type position, and it has two forms. `import("./path").Name` reaches a type that the module exports. `typeof import("./path")` is the type of the module's value exports, the ones that exist at runtime. A bare `import("./path")` is not a type on its own, and the compiler rejects it with `TS1340`. Neither form adds a runtime import. The module is not loaded, and you only use its types.

Set up a small module and read one of its exports' types:

```console runnable
$ mkdir -p ~/lab/typeof-and-type-queries

$ cd ~/lab/typeof-and-type-queries

$ cat > settings.ts <<'EOF'
export const VERSION = "1.4.0"
export const MAX_RETRIES = 3
export function retry(times: number): string {
  return "retrying " + times
}
export type Level = "info" | "warn" | "error"
EOF

$ cat > read.ts <<'EOF'
type Settings = typeof import("./settings.ts")
const badVersion: Settings["VERSION"] = 42
EOF

$ tsc --noEmit read.ts
read.ts(2,7): error TS2322: Type '42' is not assignable to type '"1.4.0"'.
```

`Settings` is `typeof import("./settings.ts")`, the type of everything `settings.ts` exports as a value. `Settings["VERSION"]` is the type of the `VERSION` export, the literal `"1.4.0"`, because an exported `const` keeps its literal type. Assigning `42` fails, and the error prints the member type. Nothing from `settings.ts` ran, because `read.ts` never imported it at runtime.

Notice also the path, `"./settings.ts"`, with the extension. A runtime `import ... from "./settings.ts"` fails with `TS5097` unless the project enables `allowImportingTsExtensions`, but the import type accepts it. That is one practical difference between the two.

```quiz
id: ti-no-runtime
question: "What does `typeof import(\"./m\")` do at runtime?"
options:
  - text: "Nothing, because it is a type and the module is not loaded"
    correct: true
  - "Loads the module and returns its exports object"
  - "Runs the module's top-level code once"
  - "Throws unless the module is also imported normally"
explain: "An import type is erased like any other type. It lets you refer to a module's shape with no runtime dependency on it, so the import type alone never loads the module."
```

## Reaching any export

Index the import type by any export name to get that export's type. A number constant and a function each come back as their own type:

```console runnable
$ cat > members.ts <<'EOF'
type Settings = typeof import("./settings.ts")
const r: Settings["MAX_RETRIES"] = "x"
const fn: Settings["retry"] = "x"
EOF

$ tsc --noEmit members.ts
members.ts(2,7): error TS2322: Type '"x"' is not assignable to type '3'.
members.ts(3,7): error TS2322: Type 'string' is not assignable to type '(times: number) => string'.
```

`Settings["MAX_RETRIES"]` is the literal `3`, and `Settings["retry"]` is the function type `(times: number) => string`. Each error prints the member's exact type. This is the same indexed access you saw on ordinary object types, because `typeof import(...)` is an object type keyed by export name.

## Reaching an exported type

`typeof import(...)` gives the value side of a module. An exported type is not a value, so it is not a member there. To reach an exported type, drop the `typeof` and use the import type with a dotted name:

```console runnable
$ cat > level.ts <<'EOF'
const lvl: import("./settings.ts").Level = "debug"
EOF

$ tsc --noEmit level.ts
level.ts(1,7): error TS2322: Type '"debug"' is not assignable to type 'Level'.
```

`import("./settings.ts").Level` is the exported `Level` type, `"info" | "warn" | "error"`. The value `"debug"` is not one of those, so it is rejected. Use `import("./m").SomeType` for a type export and `typeof import("./m")["someValue"]` for a value export. The `typeof` switches between the two sides of the module.

```quiz
id: ti-type-vs-value
question: "How do you reach an exported type `Level` from module `m` as an import type?"
options:
  - text: "`import(\"./m\").Level`, without `typeof`"
    correct: true
  - "`typeof import(\"./m\")[\"Level\"]`, because indexing reaches every export"
  - "`typeof import(\"./m\").Level`, because `typeof` reaches every export"
  - "`keyof import(\"./m\")`, which lists the module's exports"
explain: "A type export is not part of the module's value side, so `typeof import(...)` does not include it, and indexing it for `Level` is `TS2339`. The plain `import(\"./m\").Level` form reads the type side. `typeof` with indexing is for value exports."
```

```mistakes
- **Expecting an import type to load the module.** It does not. If you also need the module's values at runtime, write a normal `import` as well.
- **Indexing `typeof import(...)` for a type export.** Type exports live on the plain `import("./m").Name` form, not on the `typeof` value side.
- **Assuming a runtime import accepts the same `.ts` path.** The import type is more lenient, and a runtime `import ... from "./m.ts"` fails with `TS5097` unless `allowImportingTsExtensions` is on. [[modules]] covers the runtime rules.
- **Using an import type when a normal import would do.** If the module is already imported, use `typeof` on the imported binding directly. Import types are for when you want the shape without the runtime dependency.
```

## Practice

```task
id: ti-read-export
title: Type a value against a module export
goal: |
  Work in `~/lab/typeof-and-type-queries`. Create two files. First write `limits.ts` with `export const TIMEOUT = 5000` and `export const RETRIES = 3`. Then write `use.ts` with a line that types a value against the module export: `const t: typeof import("./limits.ts")["TIMEOUT"] = 5000`.

  `tsc --noEmit use.ts` must be clean, because the value `5000` matches the literal type of `TIMEOUT`.
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Let the exports infer their literal types: `const TIMEOUT = 5000` is typed `5000`.'
  - 'Index the import type: `typeof import("./limits.ts")["TIMEOUT"]`.'
  - 'Assign the matching literal `5000`, so the file type-checks.'
checks:
  - name: The file type-checks against the module export type
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit use.ts && echo clean
    expect: clean
  - name: It reads the export through an import type
    run: cd /home/learner/lab/typeof-and-type-queries && grep -qF 'typeof import("./limits.ts")["TIMEOUT"]' use.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > limits.ts <<'EOF'
  export const TIMEOUT = 5000
  export const RETRIES = 3
  EOF
  cat > use.ts <<'EOF'
  const t: typeof import("./limits.ts")["TIMEOUT"] = 5000
  EOF
  tsc --noEmit use.ts
```

```task
id: ti-reveal-member
title: Reveal a function export's type
goal: |
  Still in `~/lab/typeof-and-type-queries`, create `api.ts` with `export function send(body: string): boolean { return body.length > 0 }`. Then create `probe.ts` with `const bad: typeof import("./api.ts")["send"] = 5`, a line that misuses the function's type.

  Run `tsc --noEmit probe.ts` and confirm that the error prints the function type:

  ```
  probe.ts(1,7): error TS2322: Type 'number' is not assignable to type '(body: string) => boolean'.
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Export a named function from `api.ts`.'
  - 'Index the import type by `"send"` to get the function type.'
  - 'Assigning `5` to a function type is the error you want to see.'
checks:
  - name: The import-type member prints the function type
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit probe.ts 2>&1 | grep -q 'string) => boolean' && echo ok
    expect: ok
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > api.ts <<'EOF'
  export function send(body: string): boolean {
    return body.length > 0
  }
  EOF
  cat > probe.ts <<'EOF'
  const bad: typeof import("./api.ts")["send"] = 5
  EOF
  tsc --noEmit probe.ts
```
