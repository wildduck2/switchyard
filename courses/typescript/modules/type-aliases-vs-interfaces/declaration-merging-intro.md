---
id: declaration-merging-intro
title: Declaration merging
summary: "Two interfaces with the same name in the same scope do not collide. They merge into one interface that has every member of both. A type alias does the opposite, and a second declaration of the same name is a duplicate-identifier error. This lesson shows the merge happening, confirms that an object must satisfy the combined shape, and then shows the trap on the other side. An interface in a script file whose name already belongs to a global type merges with that global and demands hundreds of members you never wrote."
minutes: 22
objectives:
  - "See two same-name interfaces merge into one combined shape"
  - "Confirm an object must satisfy every merged member"
  - "Contrast with an alias, where a second declaration is a `TS2300` error"
  - "Recognize an accidental merge with a built-in global type"
  - "Know where open merging is a feature and where it is a hazard"
sources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
  - title: "TypeScript Handbook: Merging Interfaces"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-interfaces
resources:
  - title: "TypeScript Handbook: Differences Between Type Aliases and Interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
    kind: docs
    note: "The handbook's short list of where interfaces and aliases differ. Merging is the main difference, and this lesson works through that paragraph by hand."
  - title: "TypeScript Handbook: Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
    kind: reference
    note: "The intended use of merging, adding members to a library's types or the global ones on purpose. [[declaration-merging-and-augmentation]] covers the full story, including module augmentation."
---

## Same name, one merged interface

Declare two interfaces with the same name and TypeScript does not report a collision. It *merges* them into a single interface that carries every member from both declarations.

```console runnable
$ mkdir -p ~/lab/type-aliases-vs-interfaces/merging

$ cd ~/lab/type-aliases-vs-interfaces/merging

$ cat > box.ts <<'EOF'
interface Box {
  width: number
}

interface Box {
  height: number
}

const b: Box = { width: 2, height: 3 }
console.log(b.width + b.height)
EOF

$ node box.ts
5
```

There are two `Box` declarations, but by the time the code uses `Box` it is one interface that requires both `width` and `height`. The object supplies both, and the program prints `5`.

Because the merged interface requires every member, leaving one out is the ordinary missing-property error. Drop `height` and the compiler points at the merged shape:

```console runnable
$ cat > box-missing.ts <<'EOF'
interface Box {
  width: number
}

interface Box {
  height: number
}

const b: Box = { width: 2 }
EOF

$ tsc --noEmit box-missing.ts
box-missing.ts(9,7): error TS2741: Property 'height' is missing in type '{ width: number; }' but required in type 'Box'.
```

`TS2741` names `height`, a member from the second `Box` declaration, as required on `Box`. The two declarations merged into one shape, and the object has to satisfy all of it.

```quiz
id: dm-merge
question: "Two interfaces named `Box`, one declaring `width: number` and the other `height: number`, are in the same file. What does `Box` require?"
options:
  - text: "Both `width` and `height`, because the two declarations merge into one interface"
    correct: true
  - "Only `width`, because the first declaration wins"
  - "Only `height`, because the last declaration wins"
  - "Nothing, because two interfaces with one name are a duplicate-identifier error"
explain: "Interfaces with the same name merge. The combined `Box` has every member from both declarations, so an object must provide `width` and `height`."
```

## An alias does the opposite

Merging is the clearest difference between interfaces and aliases. Where two same-name interfaces merge, two same-name aliases are an error. You saw this in the type aliases lesson. Here it is with the same two shapes:

```console runnable
$ cat > alias-clash.ts <<'EOF'
type Box = { width: number }
type Box = { height: number }
EOF

$ tsc --noEmit alias-clash.ts
alias-clash.ts(1,6): error TS2300: Duplicate identifier 'Box'.
alias-clash.ts(2,6): error TS2300: Duplicate identifier 'Box'.
```

Written as aliases, the same two shapes give `TS2300` on both lines. An alias is closed and complete at its one declaration, while an interface is open and gathers members. Whether that openness helps or hurts depends on whether you meant it.

## The trap of merging with a global

Interface merging applies to every interface of a given name in scope, including the hundreds of interfaces the standard library declares as globals. If a script file names an interface after one of them, your declaration merges into the built-in with no warning, and your objects must now satisfy the built-in's entire shape:

```console runnable
$ cat > element.ts <<'EOF'
interface Element {
  sku: string
}

const el: Element = { sku: "A1" }
EOF

$ tsc --noEmit element.ts
element.ts(5,7): error TS2740: Type '{ sku: string; }' is missing the following properties from type 'Element': attributes, classList, className, clientHeight, and 183 more.
```

`Element` is a DOM type the standard library already defines. Your `interface Element { sku: string }` did not replace it or shadow it. It merged with it, so `Element` now means the entire DOM element plus `sku`. The error lists four missing members by name, starting with `attributes`, and then 183 more. In the same file, `type Element = { sku: string }` would have failed at once with `TS2300`, because an alias cannot share a name with the global interface.

The merge happens because `element.ts` has no `import` or `export`. As [[running-typescript]] explained, such a file is a script, and its top-level names share the global scope with the built-in declarations. Add an `export` and the file becomes a module, where your `Element` is a local interface that hides the global one instead of merging with it:

```console runnable
$ cat > element-module.ts <<'EOF'
interface Element {
  sku: string
}

const el: Element = { sku: "A1" }
export {}
EOF

$ tsc --noEmit element-module.ts
```

There is no error, because the module's `Element` stands alone. So the trap is mostly a problem in script files, and a name of your own, such as `Product` or `CatalogItem`, avoids it everywhere.

Used on purpose, the same merging adds members to a library's types or to the global scope, which is a real and useful technique. [[declaration-merging-and-augmentation]] covers it in full, including module augmentation and `declare global`. For now, remember the trade-off. Interfaces are open, which you want for public API that others extend and have to watch for in everyday local shapes.

```mistakes
- **Assuming same-name interfaces collide.** They merge with no warning. If you did not mean them to, you now have one shape that requires both sets of members, and the error points at a member you thought lived elsewhere.
- **Naming an interface in a script after a global.** `interface Element`, `interface Event` or `interface Document` in a file with no `import` or `export` merges with the built-in and demands its whole shape, with `TS2740`. Use a name of your own.
- **Expecting an alias to merge like an interface.** It will not, and a second `type X` is `TS2300`. Use an interface when you need declarations to add up, and an alias when you need a closed definition.
- **Thinking merging is rare or exotic.** It is how the standard library and many packages are typed, and you benefit from it all the time. You only have to avoid triggering it by accident.
```

## Practice

```task
id: dm-watch-merge
title: Merge two interfaces and satisfy the whole shape
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/merging`. Write `profile.ts` with two separate interfaces both named `Profile`, the first declaring `name: string` and the second declaring `age: number`. Then declare a `const p: Profile` that provides both members, and print `name + ":" + age`.

  It must type-check and print:

  ```
  Ada:40
  ```
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/merging
hints:
  - 'Write two `interface Profile { ... }` blocks with different members.'
  - 'The merged `Profile` requires both `name` and `age`.'
  - 'Print with `console.log(p.name + ":" + p.age)`.'
checks:
  - name: The merged interface is satisfied and runs
    run: cd /home/learner/lab/type-aliases-vs-interfaces/merging && node profile.ts
    expect: "Ada:40"
  - name: It type-checks cleanly
    run: cd /home/learner/lab/type-aliases-vs-interfaces/merging && tsc --noEmit profile.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/type-aliases-vs-interfaces/merging
  cat > profile.ts <<'EOF'
  interface Profile {
    name: string
  }

  interface Profile {
    age: number
  }

  const p: Profile = { name: "Ada", age: 40 }
  console.log(p.name + ":" + p.age)
  EOF
  node profile.ts
```

```task
id: dm-alias-no-merge
title: Prove an alias will not merge
goal: |
  Still in `~/lab/type-aliases-vs-interfaces/merging`, write `clash.ts` with two type aliases of the same name, `type Config = { host: string }` and then `type Config = { port: number }`.

  Run `tsc --noEmit clash.ts` and confirm it reports `TS2300`, Duplicate identifier. Aliases do not merge the way interfaces do.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/merging
hints:
  - 'Two `type Config = ...` lines with different object shapes.'
  - 'The error is `TS2300`, reported on both declarations.'
  - 'Grep for it with `tsc --noEmit clash.ts 2>&1 | grep -q TS2300`.'
checks:
  - name: Duplicate alias declarations are rejected with TS2300
    run: cd /home/learner/lab/type-aliases-vs-interfaces/merging && tsc --noEmit clash.ts 2>&1 | grep -q "TS2300" && echo caught
    expect: caught
solution: |
  cd ~/lab/type-aliases-vs-interfaces/merging
  cat > clash.ts <<'EOF'
  type Config = { host: string }
  type Config = { port: number }
  EOF
  tsc --noEmit clash.ts
```
