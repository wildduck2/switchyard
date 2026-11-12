---
id: module-augmentation
title: "Module augmentation"
summary: "Interface merging only reaches declarations in the same scope, but `declare module \"./path\"` reopens another module's types from the outside, so you can add a method to a class a different file exports — the pattern a plugin uses to bolt `.fire()` onto an event emitter it does not own. This lesson writes a real three-file augmentation, type-checks it, runs it, and shows the `TS2339` you get the moment the augmenting file is missing."
minutes: 27
objectives:
  - "Reopen another module's types with `declare module \"./path\"`"
  - "Add a method to a class exported by a different module"
  - "Pair the type augmentation with a matching `prototype` assignment at runtime"
  - "Import the augmenting module for its side effect so the method exists"
  - "Recognize the `TS2339` that appears when the augmentation is absent"
sources:
  - title: "TypeScript Handbook: Declaration Merging — Module Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#module-augmentation
  - title: "TypeScript Handbook: Modules — Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#augmentations
  - title: "MDN: Object.prototype"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/prototype
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The module-augmentation section shows the canonical `Observable.prototype.map` example. This lesson builds the same shape with an event emitter."
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: reference
    note: "How import and export define a module's boundary — the boundary `declare module` reaches across to add members. The full modules module is [[modules]]."
---

## Reaching into another module's types

Interface merging works only when both declarations sit in the same scope. But often the type you want to extend lives in *another* module — a library's class, a module you import. `declare module "./path"` is the tool: it reopens that module's declarations from outside, and any interface you declare inside the block merges into the module's matching interface.

The classic case is adding a method to a class you import. Start with an emitter module that has `on` but no way to fire an event:

```console runnable
$ mkdir -p ~/lab/declaration-merging-and-augmentation/aug

$ cd ~/lab/declaration-merging-and-augmentation/aug

$ cat > emitter.ts <<'EOF'
export class Emitter {
  handlers: Record<string, () => void> = {}
  on(event: string, fn: () => void): void {
    this.handlers[event] = fn
  }
}
EOF
```

Now a second module adds a `fire` method — both to the *type* (so callers type-check) and to the *runtime* (so the method actually exists). The `declare module "./emitter"` block reopens `Emitter` and, because a class declaration also creates an interface, the `interface Emitter` inside merges a new member in:

```console runnable
$ cat > fire.ts <<'EOF'
import { Emitter } from "./emitter"

declare module "./emitter" {
  interface Emitter {
    fire(event: string): void
  }
}

Emitter.prototype.fire = function (this: Emitter, event: string): void {
  this.handlers[event]?.()
}
EOF
```

Two halves, and you need both. The `declare module` block is the *type* side — it tells the compiler `Emitter` now has `fire`. The `Emitter.prototype.fire = ...` line is the *runtime* side — it puts a real function on the prototype so the method runs. A type augmentation with no prototype assignment type-checks but crashes at runtime; a prototype assignment with no augmentation runs but does not type-check.

## Importing for the side effect

The app imports `Emitter` as usual, and also imports `./fire` — not for a binding, but so the augmentation and the prototype assignment actually load:

```console runnable
$ cat > app.ts <<'EOF'
import { Emitter } from "./emitter"
import "./fire"

const e = new Emitter()
e.on("ping", () => console.log("pong"))
e.fire("ping")
EOF

$ tsc --noEmit app.ts

$ echo "exit $?"
exit 0
```

`tsc` is silent and exits 0 — the augmentation reached `app.ts`, so `e.fire(...)` is a known method. Run it and the wiring pays off:

```console runnable
$ tsx app.ts
pong
```

`e.fire("ping")` calls the handler registered under `"ping"`, which prints `pong`. The side-effect import `import "./fire"` is what made it work at runtime: it loaded the module whose top level runs `Emitter.prototype.fire = ...`. Drop that import and the method is undefined at runtime even though the types still claim it exists — which is why an augmentation and its implementation belong in the same module, imported together.

```quiz
id: ma-two-halves
question: "A module augmentation adds a method to an imported class. What are the two halves you must write?"
options:
  - text: "The `declare module` block (the type) and a `prototype` assignment (the runtime implementation)"
    correct: true
  - "A `declare module` block and a second `import` — nothing else"
  - "Two `declare module` blocks, one per file"
  - "Just the `prototype` assignment; the types update automatically"
explain: "The `declare module` block tells the compiler the method exists; the `prototype` assignment makes it exist at runtime. Omit the first and it will not type-check; omit the second and it crashes when called."
```

## Without the augmentation: TS2339

To see what the augmentation buys, call `fire` with `./fire` never involved — no `declare module`, no import of it:

```console runnable
$ cat > nofire.ts <<'EOF'
import { Emitter } from "./emitter"

const e = new Emitter()
e.fire("ping")
EOF

$ tsc --noEmit nofire.ts
nofire.ts(4,3): error TS2339: Property 'fire' does not exist on type 'Emitter'.
```

`TS2339` — `fire` is not part of `Emitter` as the emitter module defined it. Without the augmentation in scope, the method simply is not there. That is the whole point of `declare module`: it is how a consumer adds to a type it does not own, and the type system respects the addition exactly as if the original author had written it. The related tools for describing code you do not control are [[declaration-files]] and [[ambient-and-global-types]]; `declare module` is the one that *extends* a module rather than describing it from scratch.

```quiz
id: ma-ts2339
question: "You write `Emitter.prototype.fire = ...` but no `declare module` block, then call `e.fire()`. What does the compiler say?"
options:
  - text: "`TS2339: Property 'fire' does not exist on type 'Emitter'` — the runtime has it but the type does not"
    correct: true
  - "Nothing — assigning to the prototype updates the type"
  - "`TS2300: Duplicate identifier`"
  - "`TS2741: Property 'fire' is missing`"
explain: "A prototype assignment changes runtime behavior but not the static type. Without a `declare module` augmentation telling the compiler `Emitter` has `fire`, the call is `TS2339`."
```

```mistakes
- **Augmenting the type but forgetting the `prototype` assignment.** It type-checks and then throws `e.fire is not a function` at runtime. The runtime half is not optional.
- **Forgetting the side-effect import `import \"./fire\"`.** The augmentation's module never loads, so the prototype is never patched; the call type-checks but crashes. Import the augmenting module somewhere that runs first.
- **Using the wrong module specifier.** `declare module \"./emitter\"` must match the path you import. A mismatched string declares a *new* ambient module instead of augmenting the existing one.
- **Augmenting from a non-module file.** The augmenting file needs its own `import`/`export` to be a module. A plain script file cannot host a `declare module` augmentation.
```

## Practice

```task
id: ma-add-method
title: Add a method to an imported class
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/store`. Write `store.ts` exporting `class Store { items: string[] = []; add(s: string): void { this.items.push(s) } }`. Then `size.ts` that augments `./store` with a `size(): number` method and assigns `Store.prototype.size` to return `this.items.length`. Then `main.ts` that imports `Store`, imports `./size` for its side effect, adds two items, and prints `size()`.

  The output must be:

  ```
  2
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/store
hints:
  - 'In `size.ts`: `declare module "./store" { interface Store { size(): number } }` plus `Store.prototype.size = function (this: Store) { return this.items.length }`.'
  - 'In `main.ts`, write `import "./size"` so the augmentation and prototype patch load.'
  - 'Run with `tsx main.ts`.'
checks:
  - name: The augmented method returns the count
    run: cd /home/learner/lab/declaration-merging-and-augmentation/store && tsx main.ts
    expect: '2'
  - name: It type-checks with the augmentation in scope
    run: cd /home/learner/lab/declaration-merging-and-augmentation/store && tsc --noEmit main.ts && echo clean
    expect: clean
  - name: size is added via a module augmentation
    run: cd /home/learner/lab/declaration-merging-and-augmentation/store && grep -q 'declare module "./store"' size.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/declaration-merging-and-augmentation/store
  cat > store.ts <<'EOF'
  export class Store {
    items: string[] = []
    add(s: string): void {
      this.items.push(s)
    }
  }
  EOF
  cat > size.ts <<'EOF'
  import { Store } from "./store"

  declare module "./store" {
    interface Store {
      size(): number
    }
  }

  Store.prototype.size = function (this: Store): number {
    return this.items.length
  }
  EOF
  cat > main.ts <<'EOF'
  import { Store } from "./store"
  import "./size"

  const s = new Store()
  s.add("a")
  s.add("b")
  console.log(s.size())
  EOF
  tsx main.ts
```

```task
id: ma-missing-augmentation
title: See the error when the augmentation is gone
goal: |
  Still in `~/lab/declaration-merging-and-augmentation/store`, write `broken.ts` that imports `Store` from `./store`, makes one, and calls `s.size()` — **without** importing `./size` and with no `declare module` block in the file. Confirm `tsc --noEmit broken.ts` reports `TS2339` for `size`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/store
hints:
  - 'Do not import `./size` here, and do not add a `declare module` block.'
  - 'Call `s.size()` so the missing method is referenced.'
  - '`tsc --noEmit broken.ts` reports `TS2339` naming `size`.'
checks:
  - name: The missing method is TS2339
    run: cd /home/learner/lab/declaration-merging-and-augmentation/store && tsc --noEmit broken.ts 2>&1 | grep -q "TS2339" && echo caught
    expect: caught
  - name: The error names size
    run: cd /home/learner/lab/declaration-merging-and-augmentation/store && tsc --noEmit broken.ts 2>&1 | grep -q "Property 'size' does not exist" && echo yes
    expect: yes
solution: |
  cd ~/lab/declaration-merging-and-augmentation/store
  cat > broken.ts <<'EOF'
  import { Store } from "./store"

  const s = new Store()
  console.log(s.size())
  EOF
  tsc --noEmit broken.ts
```
