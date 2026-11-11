---
id: declaration-merging-intro
title: Declaration merging
summary: "Two interfaces with the same name in the same scope do not collide — they merge into one interface that has every member of both. A type alias does the opposite: a second declaration of the same name is a duplicate-identifier error. This lesson shows the merge happening, confirms that an object must satisfy the combined shape, and then meets the footgun in the mirror — declaring an interface whose name already belongs to a global type silently merges with that global, demanding hundreds of members you never wrote."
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
    note: "The short, official list of where interfaces and aliases diverge. Merging is the headline difference, and this lesson is the hands-on version of that paragraph."
  - title: "TypeScript Handbook: Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
    kind: reference
    note: "The intended use of the merge behaviour: deliberately adding members to a library's or the global's types. The full story, including module augmentation, is the module [[declaration-merging-and-augmentation]]."
---

## Same name, one merged interface

Declare two interfaces with the same name and TypeScript does not complain about a collision. It **merges** them: the result is a single interface carrying every member from both declarations.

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

There are two `Box` declarations, but by the time the code uses `Box` it is one interface requiring **both** `width` and `height`. The object supplies both and the program prints `5`. The two declarations were combined, not left as rivals.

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

`TS2741` names `height` — a member that came from the *second* `Box` declaration — as required on `Box`. Proof the two merged into one shape the object has to satisfy in full.

```quiz
id: dm-merge
question: "Two interfaces named `Box`, one declaring `width: number` and the other `height: number`, are in the same file. What does `Box` require?"
options:
  - text: "Both `width` and `height` — the two declarations merge into one interface"
    correct: true
  - "Only `width` — the first declaration wins"
  - "Only `height` — the last declaration wins"
  - "Nothing; it is a duplicate-identifier error"
explain: "Interfaces with the same name merge. The combined `Box` has every member from both declarations, so an object must provide `width` and `height`."
```

## An alias does the opposite

This is the single behaviour that most sharply separates interfaces from aliases. Where two same-name interfaces merge, two same-name aliases are an error — you saw it in the type-aliases lesson, and it is worth putting side by side here:

```console runnable
$ cat > alias-clash.ts <<'EOF'
type Box = { width: number }
type Box = { height: number }
EOF

$ tsc --noEmit alias-clash.ts
alias-clash.ts(1,6): error TS2300: Duplicate identifier 'Box'.
alias-clash.ts(2,6): error TS2300: Duplicate identifier 'Box'.
```

Same two shapes, written as aliases: `TS2300`, both lines flagged. An alias is closed and complete at its single declaration; an interface is open and accumulates. Whether that openness is a gift or a trap depends entirely on whether you meant it.

## The footgun: merging with a global

Interface merging applies to *every* interface of a given name in scope — including the hundreds of interfaces the standard library already declares as globals. If you name an interface after one of them, your declaration silently merges into the built-in, and now your objects must satisfy the built-in's entire shape:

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

`Element` is a DOM type the standard library already defines. Your `interface Element { sku: string }` did not replace it or shadow it — it *merged* with it, so `Element` now means "the entire DOM element plus `sku`." The object with just `sku` is missing `attributes`, `classList`, and **183 more** inherited members. The fix is simply to pick a name that is not already a global — `Product`, `CatalogItem`, anything of your own. An alias would have caught this instantly with a duplicate-identifier error instead; the interface quietly absorbed the global.

This is the same machinery that, used on purpose, lets you add members to a library's types or the global scope — a real and useful technique. The full treatment, including module augmentation and `declare global`, is the module [[declaration-merging-and-augmentation]]. For now the lesson is the trade-off: interfaces are open, which you want for public, extensible API surfaces and must guard against for everyday local shapes.

```mistakes
- **Assuming same-name interfaces collide.** They merge silently. If you did not mean to, you now have one shape requiring both sets of members, and the error points at a member you thought lived elsewhere.
- **Naming a local interface after a global.** `interface Element`, `interface Event`, `interface Document` merge with the built-ins and demand their whole shape (`TS2740`, "183 more"). Use a name of your own.
- **Expecting an alias to merge like an interface.** It will not — a second `type X` is `TS2300`. If you need accumulation, that is exactly what interfaces are for; if you need a closed definition, that is exactly what aliases are for.
- **Thinking merging is rare or exotic.** It is how the standard library and many packages are typed. You benefit from it constantly; you only have to avoid triggering it by accident.
```

## Practice

```task
id: dm-watch-merge
title: Merge two interfaces and satisfy the whole shape
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/merging`. Write `profile.ts` with two separate interfaces both named `Profile` — the first declaring `name: string`, the second declaring `age: number`. Then declare a `const p: Profile` that provides both members, and print `name + ":" + age`.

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
  Still in `~/lab/type-aliases-vs-interfaces/merging`, write `clash.ts` with two type aliases of the same name `Config` — the first `type Config = { host: string }`, the second `type Config = { port: number }`.

  Run `tsc --noEmit clash.ts` and confirm it reports `TS2300` (Duplicate identifier) — aliases do not merge the way interfaces do.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/merging
hints:
  - 'Two `type Config = ...` lines with different object shapes.'
  - 'The error is `TS2300`, reported on both declarations.'
  - 'Grep for it: `tsc --noEmit clash.ts 2>&1 | grep -q TS2300`.'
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
