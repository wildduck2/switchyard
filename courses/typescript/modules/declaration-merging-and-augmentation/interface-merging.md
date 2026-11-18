---
id: interface-merging
title: "Interface merging"
summary: "TypeScript lets you declare the same interface name twice, and instead of a conflict the two declarations merge into one type that has every member of both, which is the mechanism the standard library itself uses to assemble `Window` and `Array` from many separate blocks. This lesson merges two interfaces, reads the emitted declaration to confirm both halves survive, proves the merge is real by watching a missing member fail, and shows that a type alias refuses the same trick with a duplicate-identifier error."
minutes: 24
objectives:
  - "Declare an interface twice and get one merged type with every member"
  - "Read the emitted `.d.ts` and see both declaration blocks preserved"
  - "Prove the merge is real by watching a missing member raise `TS2741`"
  - "Explain why the standard library relies on interface merging"
  - "Recognize that a type alias cannot merge, and why (`TS2300`)"
sources:
  - title: "TypeScript Handbook: Declaration Merging (Merging Interfaces)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-interfaces
  - title: "TypeScript Handbook: Interfaces vs Type Aliases (Differences)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
  - title: "MDN: Window interface"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The chapter this whole module works through. This lesson is the first and simplest kind of merge; the later lessons build namespace, module, and global merges on top of it."
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: reference
    note: "Background on interfaces as the extensible, open form of an object type (the openness that makes merging possible, where a type alias is closed)."
---

## Two declarations, one type

Declare a `type` alias twice and you get an error: a name can mean only one type. An **interface** is different. Write the same interface name twice and TypeScript does not complain; it **merges** the two declarations into a single interface that has every member of both. Here `Box` is declared once with `width` and once with `height`, and the result is one type with both:

```console runnable
$ mkdir -p ~/lab/declaration-merging-and-augmentation/merge

$ cd ~/lab/declaration-merging-and-augmentation/merge

$ cat > shapes.ts <<'EOF'
export interface Box {
  width: number
}
export interface Box {
  height: number
}

const b: Box = { width: 3, height: 4 }
console.log(b.width * b.height)
EOF

$ tsx shapes.ts
12
```

`b` is typed `Box`, and it needs both `width` and `height`. The the two declarations have become one. Nothing special marks the second declaration; same name, same kind, and the compiler folds them together. This is not a feature you reach for every day, but it is the one the standard library is built from: `lib.dom.d.ts` declares `interface Window` in dozens of separate blocks, and `interface Array<T>` likewise, so each feature area can contribute its own members to the same global type.

## The declaration keeps both blocks

Emit a declaration file and you can see exactly what the compiler recorded (both halves, preserved as written):

```console runnable
$ tsc --declaration --emitDeclarationOnly shapes.ts

$ cat shapes.d.ts
export interface Box {
    width: number;
}
export interface Box {
    height: number;
}
```

The `.d.ts` does not flatten the two declarations into one block. It keeps them separate, just as the source had them. That is fine: *merging is about the type, not the text*. Anywhere `Box` is used, the compiler consults every declaration of `Box` in scope and treats the type as the union of all their members. The two blocks you see are one type with two members.

```quiz
id: im-what-merges
question: "You declare `interface Box { width: number }` and, later in the same file, `interface Box { height: number }`. What is the type `Box`?"
options:
  - text: "One interface with both `width` and `height`: the declarations merge"
    correct: true
  - "An error: `Box` is declared twice"
  - "`{ width: number }`: the first declaration wins"
  - "`{ height: number }`: the second declaration wins"
explain: "Two interface declarations of the same name merge into a single type holding every member of both. Neither wins and neither conflicts; the members combine."
```

## Proving the merge is real

If the merge were cosmetic, if only one block counted, you could build a `Box` from just `width`. You cannot. Leave out `height` and the compiler rejects the object because the merged `Box` requires it:

```console runnable
$ cat > missing.ts <<'EOF'
interface Box {
  width: number
}
interface Box {
  height: number
}

const b: Box = { width: 3 }
EOF

$ tsc --noEmit missing.ts
missing.ts(7,7): error TS2741: Property 'height' is missing in type '{ width: number; }' but required in type 'Box'.
```

`TS2741` names `height` as missing (a member that came from the *second* declaration), which only happens if the second declaration is part of the type. The merge is real: both blocks contribute required members, and an object must satisfy all of them.

## A type alias will not merge

Interface merging is a property of `interface`, not of object types in general. Declare the same `type` alias twice and the compiler treats it as what it looks like (a name defined twice) and errors:

```console runnable
$ cat > dup.ts <<'EOF'
type Box = { width: number }
type Box = { height: number }
EOF

$ tsc --noEmit dup.ts
dup.ts(1,6): error TS2300: Duplicate identifier 'Box'.
dup.ts(2,6): error TS2300: Duplicate identifier 'Box'.
```

`TS2300` flags both lines: a type alias is a closed definition, so a second one of the same name is a collision, never a merge. This is the central practical difference between the two forms: an interface is *open* and can be extended by re-declaration, a type alias is *closed*. It is also why a public API that others may need to augment is usually an interface: only an interface can be reopened. The later lessons in this module all build on that openness: [[declaration-files]] and [[ambient-and-global-types]] lean on it to describe code the compiler never sees.

```quiz
id: im-alias-no-merge
question: "Why does declaring `type Box` twice fail with `TS2300` while declaring `interface Box` twice succeeds?"
options:
  - text: "An interface is open and merges on re-declaration; a type alias is a closed definition, so a repeat is a duplicate identifier"
    correct: true
  - "Type aliases cannot describe objects"
  - "The error is a bug; both should merge"
  - "Type aliases merge only under `strict`"
explain: "Interfaces are designed to be reopened and merged. A type alias binds a name to one definition, so a second definition of the same name is a collision the compiler reports as a duplicate identifier."
```

```mistakes
- **Expecting a conflict from two interface declarations.** Same-name interfaces do not conflict. They they merge. If you did not intend it, the silent combination is a real hazard, covered in this module's pitfalls lesson.
- **Thinking a type alias merges like an interface.** It does not; a repeated alias is `TS2300`. Use an interface when you need a type that can be reopened.
- **Assuming the later declaration overrides the earlier.** Neither overrides. Every member of every declaration is required; a missing one is `TS2741`.
- **Giving the same member two different types across declarations.** That is not a merge but a conflict (`TS2717`), shown in the pitfalls lesson. Members combine only when their types agree.
```

## Practice

```task
id: im-merge-two
title: Merge an interface across two declarations
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/user`. Write `user.ts` with **two separate** `interface User` declarations (the first giving `id: number`, the second giving `name: string`), then a `const u: User` that supplies both, and print `` `${u.id}:${u.name}` ``.

  The output must be exactly:

  ```
  1:Ada
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/user
hints:
  - 'Write `interface User { id: number }` and then, separately, `interface User { name: string }`.'
  - 'The merged `User` requires both members, so `const u: User = { id: 1, name: "Ada" }`.'
  - 'Run it with `tsx user.ts`.'
checks:
  - name: The merged interface prints both members
    run: cd /home/learner/lab/declaration-merging-and-augmentation/user && tsx user.ts
    expect: '1:Ada'
  - name: User is declared as two separate interfaces
    run: cd /home/learner/lab/declaration-merging-and-augmentation/user && grep -c 'interface User' user.ts
    expect: '2'
solution: |
  cd ~/lab/declaration-merging-and-augmentation/user
  cat > user.ts <<'EOF'
  interface User {
    id: number
  }
  interface User {
    name: string
  }

  const u: User = { id: 1, name: "Ada" }
  console.log(`${u.id}:${u.name}`)
  EOF
  tsx user.ts
```

```task
id: im-missing-member
title: Watch the merge require every member
goal: |
  Still in `~/lab/declaration-merging-and-augmentation/user`, write `partial.ts` with two `interface Point` declarations (one adding `x: number`, one adding `y: number`) and a `const p: Point = { x: 1 }` that deliberately leaves out `y`. Confirm the compiler rejects it with `TS2741`, naming `y` as the missing property.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/user
hints:
  - 'Declare `interface Point { x: number }` and separately `interface Point { y: number }`.'
  - 'Assign only `{ x: 1 }` so `y` is missing.'
  - '`tsc --noEmit partial.ts` reports `TS2741` and names the missing member.'
checks:
  - name: The missing merged member is reported
    run: cd /home/learner/lab/declaration-merging-and-augmentation/user && tsc --noEmit partial.ts 2>&1 | grep -q "TS2741" && echo caught
    expect: caught
  - name: The missing member is y
    run: cd /home/learner/lab/declaration-merging-and-augmentation/user && tsc --noEmit partial.ts 2>&1 | grep -q "Property 'y' is missing" && echo yes
    expect: yes
solution: |
  cd ~/lab/declaration-merging-and-augmentation/user
  cat > partial.ts <<'EOF'
  interface Point {
    x: number
  }
  interface Point {
    y: number
  }

  const p: Point = { x: 1 }
  EOF
  tsc --noEmit partial.ts
```
