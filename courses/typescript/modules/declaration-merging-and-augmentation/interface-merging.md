---
id: interface-merging
title: "Interface merging"
summary: "You can declare the same interface name twice in TypeScript. Instead of a conflict, the two declarations merge into one type that has every member of both. The standard library uses the same mechanism to build `Array` from a lib file for each ECMAScript version. This lesson merges two interfaces and reads the emitted declaration file to see both blocks. It changes the `lib` option to show the `Array` merge at work, shows that a missing member fails, which proves that the merge is real, and shows that a type alias cannot merge, with a duplicate identifier error."
minutes: 24
objectives:
  - "Declare an interface twice and get one merged type with every member"
  - "Read the emitted `.d.ts` file and see that both declaration blocks are kept"
  - "Explain how the standard library builds `Array` with interface merging"
  - "Show that the merge is real with the `TS2741` error for a missing member"
  - "Recognize the `TS2300` error for a repeated type alias, and explain why an alias cannot merge"
sources:
  - title: "TypeScript Handbook: Declaration Merging (Merging Interfaces)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-interfaces
  - title: "TypeScript Handbook: Interfaces vs Type Aliases (Differences)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
  - title: "TSConfig Reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The handbook chapter that this module follows. This lesson covers the simplest kind of merge, and the later lessons build namespace, module and global merges on top of it."
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: reference
    note: "The handbook page on object types. Its comparison of interface extension and intersections explains that interfaces with the same name merge when their properties are compatible, and that a property with two different types is an error."
---

## Two declarations, one type

Declare a `type` alias twice, and you get an error, because a name can mean only one type. An interface is different. Write the same interface name twice, and TypeScript does not complain. It *merges* the two declarations into a single interface that has every member of both. Here `Box` is declared once with `width` and once with `height`, and the result is one type with both:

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

`b` is typed `Box`, and it needs both `width` and `height`, because the two declarations have become one. `tsx` runs the file and prints `12`, which is `3 * 4`. Nothing special marks the second declaration. Both declarations are interfaces with the same name, so the compiler combines them.

## The standard library merges `Array`

You will not write a merge like this every day, but the standard library is built from them. The type of an array comes from `interface Array<T>`, which is declared in `lib.es5.d.ts` and again in later lib files, such as `lib.es2015.core.d.ts` and `lib.es2016.array.include.d.ts`. Each later file adds the methods of its ECMAScript version, and the `lib` option chooses which files take part in the merge:

```console runnable
$ cat > arr.ts <<'EOF'
const nums = [1, 2, 3]
const found = nums.includes(2)
EOF

$ tsc --noEmit --lib es2015 arr.ts
arr.ts(2,20): error TS2550: Property 'includes' does not exist on type 'number[]'. Do you need to change your target library? Try changing the 'lib' compiler option to 'es2016' or later.

$ tsc --noEmit --lib es2016 arr.ts

$ echo "exit $?"
exit 0
```

With `--lib es2015`, the merge stops before `lib.es2016.array.include.d.ts`, so `number[]` has no `includes` method. The position `(2,20)` points at `includes` on line 2, and `TS2550` suggests a newer `lib`. With `--lib es2016`, that file joins the merge, the same code type-checks, and `tsc` exits with `0`. `--lib` replaces the default library, which is why this file does not call `console.log`, because `console` comes from the `dom` library.

## The declaration file keeps both blocks

A declaration file shows what the compiler recorded. `--declaration` writes a `.d.ts` file, and `--emitDeclarationOnly` skips the JavaScript:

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

`tsc` prints nothing and writes `shapes.d.ts`. The emitter adds semicolons and indents with four spaces, but it does not combine the two declarations into one block. It keeps them separate, as the source had them. Merging happens in the type, not in the text. Wherever `Box` is used, the compiler reads every declaration of `Box` in scope and gives the type the members of all of them. The two blocks in the file are one type with two members.

```quiz
id: im-what-merges
question: "You declare `interface Box { width: number }` and, later in the same file, `interface Box { height: number }`. What is the type `Box`?"
options:
  - text: "One interface with both `width` and `height`, because the declarations merge"
    correct: true
  - "An error, because `Box` is declared twice"
  - "`{ width: number }`, because the first declaration wins"
  - "`{ height: number }`, because the later declaration replaces the earlier one"
explain: "Two interface declarations with the same name merge into a single type that has every member of both. Neither declaration wins, and they do not conflict. The members combine."
```

## A missing member proves the merge

If only one block counted, you could build a `Box` from `width` alone. You cannot. Leave out `height`, and the compiler rejects the object, because the merged `Box` requires it:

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
missing.ts(8,7): error TS2741: Property 'height' is missing in type '{ width: number; }' but required in type 'Box'.
```

The position `(8,7)` points at `b` on line 8. `TS2741` names `height` as missing, a member that came from the second declaration, and that only happens if the second declaration is part of the type. Both blocks add required members, and an object must have all of them.

## A type alias will not merge

Interface merging is a property of `interface`, not of object types in general. Declare the same `type` alias twice, and the compiler reports a name that is defined twice:

```console runnable
$ cat > dup.ts <<'EOF'
type Box = { width: number }
type Box = { height: number }
EOF

$ tsc --noEmit dup.ts
dup.ts(1,6): error TS2300: Duplicate identifier 'Box'.
dup.ts(2,6): error TS2300: Duplicate identifier 'Box'.
```

`TS2300` flags both declarations, at column 6 of lines 1 and 2, where the name `Box` starts. A type alias is a closed definition, so a second one with the same name is a collision, never a merge. This is the main practical difference between the two forms. An interface is open, so a later declaration can add to it, and a type alias is closed. It is also why a public API that other code may need to extend is usually an interface, because only an interface can be reopened. The later lessons in this module build on that openness, and [[declaration-files]] and [[ambient-and-global-types]] use it to describe code that the compiler never sees.

```quiz
id: im-alias-no-merge
question: "Why does declaring `type Box` twice fail with `TS2300` while declaring `interface Box` twice succeeds?"
options:
  - text: "An interface is open and merges when it is declared again, and a type alias is a closed definition, so a repeat is a duplicate identifier"
    correct: true
  - "Type aliases cannot describe objects, so the second alias is invalid"
  - "The error is a compiler bug, because both forms should merge"
  - "Type aliases merge only inside a `namespace`, so a top-level alias is a duplicate"
explain: "Interfaces are designed to be reopened and merged. A type alias binds a name to one definition, so a second definition with the same name is a collision, and the compiler reports it as a duplicate identifier."
```

```mistakes
- **Expecting a conflict from two interface declarations.** Interfaces with the same name do not conflict. They merge. If you did not intend the merge, the silent combination is a real hazard, and the merging-pitfalls lesson covers it.
- **Thinking that a type alias merges like an interface.** It does not, and a repeated alias is `TS2300`. Use an interface when you need a type that can be reopened.
- **Assuming that the later declaration overrides the earlier one.** Neither overrides. Every member of every declaration is required, and a missing one is `TS2741`.
- **Giving the same property two different types across declarations.** That is a conflict, `TS2717`, not a merge, as the merging-pitfalls lesson shows. A property may repeat only with the same type. A method with the same name becomes an overload instead.
```

## Practice

```task
id: im-merge-two
title: Merge an interface across two declarations
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/user`. Write `user.ts` with two separate `interface User` declarations, the first with `id: number` and the second with `name: string`. Add a constant `const u: User` that supplies both members and a call that prints `` `${u.id}:${u.name}` ``.

  The check counts two `interface User` declarations, and the output of `tsx user.ts` must be exactly:

  ```
  1:Ada
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/user
hints:
  - 'Write `interface User { id: number }` and then, separately, `interface User { name: string }`.'
  - 'The merged `User` requires both members, so write `const u: User = { id: 1, name: "Ada" }`.'
  - 'Run it with `tsx user.ts`.'
checks:
  - name: Running it prints both members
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
  Work in `~/lab/declaration-merging-and-augmentation/user`. Write `partial.ts` with two `interface Point` declarations, one with `x: number` and one with `y: number`, and a constant `const p: Point = { x: 1 }` that leaves out `y` on purpose.

  The check runs `tsc --noEmit partial.ts`, and its output must mention `TS2741` and `Property 'y' is missing`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/user
hints:
  - 'Declare `interface Point { x: number }` and separately `interface Point { y: number }`.'
  - 'Assign only `{ x: 1 }`, so that `y` is missing.'
  - '`tsc --noEmit partial.ts` reports `TS2741` and names the missing member.'
checks:
  - name: The missing member is reported with TS2741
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
