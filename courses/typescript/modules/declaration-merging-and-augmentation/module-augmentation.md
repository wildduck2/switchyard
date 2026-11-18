---
id: module-augmentation
title: "Module augmentation"
summary: "Interface merging only combines declarations in the same scope. `declare module \"./path\"` reopens the types of another module from the outside, so you can add a method to a class that a different file exports. A plugin uses this pattern to add a method such as `.fire()` to an event emitter that it does not own. This lesson writes an augmentation across three files, type-checks it and runs it. It shows the `TS2339` error that you get when the augmenting file is not part of the program, and the runtime crash when the types include it but nothing imports it."
minutes: 27
objectives:
  - "Reopen another module's types with `declare module \"./path\"`"
  - "Add a method to a class exported by a different module"
  - "Pair the type augmentation with a matching `prototype` assignment at runtime"
  - "Import the augmenting module for its side effect, so that the method exists at runtime"
  - "Recognize the `TS2339` error that appears when the augmentation is not in the program"
sources:
  - title: "TypeScript Handbook: Declaration Merging (Module Augmentation)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#module-augmentation
  - title: "TypeScript Handbook: Modules Reference (ambient modules)"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#ambient-modules
  - title: "MDN: Object.prototype"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/prototype
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The module augmentation section shows the handbook's `Observable.prototype.map` example. This lesson builds the same shape with an event emitter."
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: reference
    note: "The handbook page on modules, where `import` and `export` draw the boundary that `declare module` reaches across to add members."
---

## Reaching into another module's types

Interface merging works only when both declarations are in the same scope. Often the type that you want to extend lives in another module, such as a class from a library or from a module that you import. `declare module "./path"` reopens the declarations of that module from the outside, and an interface that you declare inside the block merges with the matching declaration in the module. [[modules]] covers modules in full.

A common case is adding a method to a class that you import. Start with an emitter module that has `on` but no way to fire an event:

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

`handlers` maps each event name to one handler function, and `on` stores a handler under its event name. Now a second module adds a `fire` method, both to the type, so that callers type-check, and to the runtime, so that the method exists. The `declare module "./emitter"` block reopens the module. A class can merge with an interface of the same name, so the `interface Emitter` inside the block adds a new member to the class type:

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

The `this: Emitter` parameter tells the compiler what `this` is inside the function, and `this.handlers[event]?.()` calls the handler only if one is registered. The file has two halves, and you need both. The `declare module` block is the type side, and it tells the compiler that `Emitter` now has `fire`. The `Emitter.prototype.fire = ...` line is the runtime side. It puts a real function on the prototype, so the method runs. A type augmentation without the prototype assignment type-checks but crashes at runtime, and a prototype assignment without the augmentation runs but does not type-check.

## Importing for the side effect

The app imports `Emitter` as usual. It also imports `./fire`, not for a binding, but so that the augmentation and the prototype assignment load:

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

`tsc` prints nothing and exits with `0`. The import brought `fire.ts` into the program, so the augmentation applies, and `e.fire(...)` is a known method. Run it:

```console runnable
$ tsx app.ts
pong
```

`e.fire("ping")` calls the handler registered under `"ping"`, which prints `pong`. The side-effect import, `import "./fire"`, made it work at runtime, because it loaded the module whose top level runs `Emitter.prototype.fire = ...`. That is why an augmentation and its implementation belong in the same module, so that one import brings in both.

```quiz
id: ma-two-halves
question: "A module augmentation adds a method to an imported class. What are the two halves you must write?"
options:
  - text: "The `declare module` block for the type and a `prototype` assignment for the runtime implementation"
    correct: true
  - "A `declare module` block and a second `import`, because the import creates the method"
  - "Two `declare module` blocks, one in each file, because each file needs its own copy"
  - "Only the `prototype` assignment, because the types update automatically"
explain: "The `declare module` block tells the compiler that the method exists, and the `prototype` assignment makes it exist at runtime. Without the first, the call does not type-check, and without the second, the call crashes."
```

## The error without the augmentation

To see what the augmentation gives you, call `fire` in a file that neither imports `./fire` nor has a `declare module` block:

```console runnable
$ cat > nofire.ts <<'EOF'
import { Emitter } from "./emitter"

const e = new Emitter()
e.fire("ping")
EOF

$ tsc --noEmit nofire.ts
nofire.ts(4,3): error TS2339: Property 'fire' does not exist on type 'Emitter'.
```

The position `(4,3)` points at `fire` on line 4. `fire` is not part of `Emitter` as the emitter module defined it, so `TS2339` reports a property that does not exist. `tsc --noEmit nofire.ts` builds its program from `nofire.ts` and the files that it imports, and `fire.ts` is not among them. This is what `declare module` is for. It is how other code adds to a type that it does not own, and the compiler treats the addition as if the original author had written it. [[declaration-files]] and [[ambient-and-global-types]] cover the related tools for describing code that you do not control, and `declare module` is the one that extends an existing module instead of describing one from scratch.

An augmentation applies to the whole program once its file is part of it. In a project whose `tsconfig.json` includes every file, `fire.ts` is always in the program, so `nofire.ts` type-checks there. Running it still fails with `TypeError: e.fire is not a function`, because nothing loaded `fire.ts` and ran the prototype assignment.

```quiz
id: ma-ts2339
question: "You write `Emitter.prototype.fire = ...` but no `declare module` block, then call `e.fire()`. What does the compiler say?"
options:
  - text: "`TS2339: Property 'fire' does not exist on type 'Emitter'`, because the runtime has the method but the type does not"
    correct: true
  - "Nothing, because assigning to the prototype updates the type"
  - "`TS2300: Duplicate identifier`, because `fire` is declared twice"
  - "`TS2741: Property 'fire' is missing`, because the class does not implement `fire`"
explain: "A prototype assignment changes the runtime behavior but not the static type. Without a `declare module` augmentation that tells the compiler that `Emitter` has `fire`, the call is `TS2339`, and so is the assignment itself."
```

```mistakes
- **Augmenting the type but forgetting the `prototype` assignment.** It type-checks and then throws `TypeError: e.fire is not a function` at runtime. The runtime half is required.
- **Forgetting the side-effect import, `import "./fire"`.** The module with the prototype assignment never loads, so the prototype never gets the method. With a `tsconfig.json` that includes `fire.ts`, the call still type-checks and then crashes. Import the augmenting module somewhere that runs before the first call.
- **Using the wrong module specifier.** The string in `declare module "./emitter"` must resolve to the module that you import. A misspelled path such as `"./emiter"` fails with `TS2664`, because the compiler finds no module to augment.
- **Augmenting from a file that is not a module.** The augmenting file needs its own `import` or `export` to be a module. In a script file, `declare module "./emitter"` is an ambient module declaration instead, and a relative name there is the error `TS2436`.
```

## Practice

```task
id: ma-add-method
title: Add a method to an imported class
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/store`. Write three files:

  - `store.ts`, which exports `class Store { items: string[] = []; add(s: string): void { this.items.push(s) } }`.
  - `size.ts`, which augments `./store` with a method `size(): number` and assigns `Store.prototype.size` a function that returns `this.items.length`.
  - `main.ts`, which imports `Store`, imports `./size` for its side effect, adds two items and prints `s.size()`.

  `main.ts` must type-check with `tsc --noEmit`, the check looks for `declare module "./store"` in `size.ts`, and the output of `tsx main.ts` must be exactly:

  ```
  2
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/store
hints:
  - 'In `size.ts`, write `declare module "./store" { interface Store { size(): number } }` and `Store.prototype.size = function (this: Store) { return this.items.length }`.'
  - 'In `main.ts`, write `import "./size"`, so that the augmentation and the prototype assignment load.'
  - 'Run it with `tsx main.ts`.'
checks:
  - name: The augmented method returns the count
    run: cd /home/learner/lab/declaration-merging-and-augmentation/store && tsx main.ts
    expect: '2'
  - name: It type-checks with the augmentation in scope
    run: cd /home/learner/lab/declaration-merging-and-augmentation/store && tsc --noEmit main.ts && echo clean
    expect: clean
  - name: size is added with a module augmentation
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
  Work in `~/lab/declaration-merging-and-augmentation/store`. Write `broken.ts`, which imports `Store` from `./store`, creates one as `s` and calls `s.size()`. Do not import `./size`, and do not add a `declare module` block.

  The check runs `tsc --noEmit broken.ts`, and its output must mention `TS2339` and `Property 'size' does not exist`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/store
hints:
  - 'Do not import `./size` here, and do not add a `declare module` block.'
  - 'Call `s.size()`, so that the file uses the missing method.'
  - '`tsc --noEmit broken.ts` reports `TS2339` and names `size`.'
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
