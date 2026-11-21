---
id: merging-pitfalls
title: "Merging pitfalls"
summary: "Declaration merging gives no warning. Two interfaces with the same name combine, and that is a problem when you did not mean it, because a declaration far away can add a required member that you only notice when a use site fails. This lesson covers four traps: the accidental merge, the `TS2717` error for members that disagree on type, the `TS2300` collision between an interface and a type alias, and a global augmentation that reaches further than you intended. It ends with the habits that keep merging local and deliberate."
minutes: 25
objectives:
  - "Recognize an accidental merge, where a declaration far away adds a required member"
  - "Read the `TS2717` error raised when merged members disagree on type"
  - "Explain why an interface and a type alias with the same name collide with `TS2300`"
  - "Keep a global augmentation from reaching every file in a project"
  - "Adopt habits that make every merge deliberate and local"
sources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
  - title: "TypeScript Handbook: Declaration Merging (Disallowed Merges)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#disallowed-merges
  - title: "TypeScript Handbook: Declaration Merging (Merging Interfaces)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-interfaces
resources:
  - title: "TypeScript Handbook: Global-modifying module template"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/global-modifying-module-d-ts.html
    kind: docs
    note: "The handbook's declaration template for a module that changes the global scope when it is imported, such as a library that adds methods to `String.prototype`. The page calls the pattern somewhat dangerous because of possible runtime conflicts, and its template adds the types with a `declare global` block."
  - title: "TypeScript Handbook: Differences Between Type Aliases and Interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
    kind: reference
    note: "The handbook's side-by-side comparison. It shows that an interface can be reopened to add fields, while a second `type Window` declaration is the error `Duplicate identifier 'Window'`."
---

## The accidental merge

Interface merging gives no warning. Two interfaces with the same name in one scope combine silently. That is useful when the standard library adds `includes` to `Array` from a separate file for ES2016, and it is a trap when two parts of your own code pick the same name. The second declaration can add a required member, and nothing tells you until a value fails somewhere else:

```console runnable
$ mkdir -p ~/lab/declaration-merging-and-augmentation/pitfalls

$ cd ~/lab/declaration-merging-and-augmentation/pitfalls

$ cat > accidental.ts <<'EOF'
interface Settings {
  timeout: number
}

// ... much later, or in another file compiled together ...

interface Settings {
  retries: number
}

const s: Settings = { timeout: 30 }
console.log(s.timeout)
EOF

$ tsc --noEmit accidental.ts
accidental.ts(11,7): error TS2741: Property 'retries' is missing in type '{ timeout: number; }' but required in type 'Settings'.
```

The two `interface Settings` blocks merged without an error. The error is at `(11,7)`, the variable `s` on line 11, which is the use site. It names a `retries` member that you may not know exists, because a declaration elsewhere added it. This kind of merge needs both declarations in one scope. It happens within one file, or across script files, which share the global scope. Two modules that each declare `interface Settings` get two separate types. When an interface requires a member that its declaration does not show, suspect an accidental merge, and search the project for every declaration of that name. Distinct names for global interfaces are the cheapest defense, so avoid short names such as `Options` or `Config`.

```quiz
id: mp-accidental
question: "An interface requires a member that you never added where you defined it. What is the likely cause?"
options:
  - text: "Another declaration with the same name in the same scope added a required member, because interfaces with one name merge silently"
    correct: true
  - "A compiler bug, because no declaration contains the member"
  - "The member was always there but hidden, because an interface shows only some of its members"
  - "`strict` mode added it, because strict mode makes optional members required"
explain: "Interfaces with the same name in one scope merge silently. A second declaration, in the same file or in another script file of the program, can add a required member, and the error appears at a use site, not at either declaration."
```

## Members that disagree on type

Merging combines members, but it does not reconcile two members that disagree. If the merged declarations give the same property two different types, the compiler rejects it:

```console runnable
$ cat > conflict.ts <<'EOF'
interface Box {
  size: number
}
interface Box {
  size: string
}
export {}
EOF

$ tsc --noEmit conflict.ts
conflict.ts(5,3): error TS2717: Subsequent property declarations must have the same type.  Property 'size' must be of type 'number', but here has type 'string'.
```

The position `(5,3)` points at `size` in the second declaration. `TS2717` states the rule: a property that appears in several merged declarations must have the same type in each of them. Methods are different. Methods with the same name and different signatures merge into an overload set, but a property such as `size` must agree. You are most likely to see `TS2717` when you augment a library type and give a property that it already declares a different type.

## An interface and a type alias with one name

Only some kinds of declarations merge. Two interfaces merge, but an interface and a `type` alias with the same name do not. They collide, because a type alias is closed and cannot be reopened:

```console runnable
$ cat > mixedkind.ts <<'EOF'
interface Config {
  debug: boolean
}
type Config = {
  verbose: boolean
}
export {}
EOF

$ tsc --noEmit mixedkind.ts
mixedkind.ts(1,11): error TS2300: Duplicate identifier 'Config'.
mixedkind.ts(4,6): error TS2300: Duplicate identifier 'Config'.
```

`TS2300` marks both declarations. The position `(1,11)` is the name `Config` after `interface`, and `(4,6)` is the name after `type`. If you want a type that others can merge into or augment, it must be an `interface` from the start. Changing a public `interface` to a `type` alias later is a breaking change, because every augmentation that users wrote for it then fails with `TS2300`. Pick the interface when the type must stay open, and the alias when you want it closed.

```quiz
id: mp-kinds
question: "Why do `interface Config` and `type Config` in the same scope produce `TS2300`?"
options:
  - text: "An interface and a type alias do not merge, so two type declarations with one name are a duplicate identifier"
    correct: true
  - "A type alias cannot describe an object, because aliases are only for unions"
  - "`Config` is a reserved name, because the compiler uses it for `tsconfig.json`"
  - "They would merge under `strict`, because strict mode allows more merges"
explain: "Two interfaces merge, and a namespace merges with a class, function or enum. A type alias is closed, so an interface with the same name is a duplicate identifier instead of a merge."
```

## Keeping a global augmentation local

A `declare global` block reaches every file in the program, and that reach is the last trap. An augmentation that you add for one module is visible everywhere, so a method meant for internal use appears on every array. A script that never imports the augmenting file still type-checks against it:

```console runnable
$ cat > helpers.ts <<'EOF'
export {}

declare global {
  interface Array<T> {
    last(): T | undefined
  }
}

Array.prototype.last = function <T>(this: T[]): T | undefined {
  return this[this.length - 1]
}
EOF

$ cat > other.ts <<'EOF'
const names = ["ada", "grace"]
console.log(names.last())
EOF

$ tsc --noEmit helpers.ts other.ts

$ echo "exit $?"
exit 0

$ tsx other.ts
```
```text
TypeError: names.last is not a function
```

`tsc` exits with `0`, because `helpers.ts` is in the program, so its augmentation applies to `other.ts` too. `tsx other.ts` runs only `other.ts`. Nothing loads `helpers.ts`, so the call fails at runtime. `tsx` prints the file name with line 2, the failing line with a caret under `last`, the error line shown here and a stack trace. A global variable declared with `var` in `declare global` has the same gap. Its type says that it always exists, but it is `undefined` in any code that runs before the assignment.

Two habits keep the reach under control. Keep the global augmentations of a project in one file with a clear name, such as `globals.ts`, so that there is one place to find them and one import that loads their implementations. Prefer a plain function or a value passed as an argument over a global, unless the convenience is worth the reach.

```mistakes
- **Reusing a short interface name such as `Options` or `Config`.** Two declarations with that name in one scope merge silently. Give global interfaces distinct names, and suspect a merge when a required member appears that the declaration does not show.
- **Guessing a property's type when augmenting.** A property whose type disagrees with the original declaration does not merge, and the compiler reports `TS2717`. Match the existing type exactly.
- **Expecting an interface and a type alias to merge.** They collide with `TS2300`. Choose `interface` from the start when a type must stay open to augmentation.
- **Scattering `declare global` blocks across many files.** Every block reaches the whole program, so keep them in one named file, and prefer alternatives that are not global.
```

## Practice

```task
id: mp-conflict
title: Trigger a conflicting merge
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/trap`. Write `clash.ts` with two `interface Row` declarations that both declare a property `id`, the first as `number` and the second as `string`.

  The check runs `tsc --noEmit clash.ts`, and its output must mention `TS2717` and `Property 'id'`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/trap
hints:
  - 'Declare `interface Row { id: number }`, and then a second `interface Row { id: string }`.'
  - 'Add `export {}`, so that the file is a module.'
  - '`tsc --noEmit clash.ts` reports `TS2717` on the second `id`.'
checks:
  - name: The conflicting merge is reported
    run: cd /home/learner/lab/declaration-merging-and-augmentation/trap && tsc --noEmit clash.ts 2>&1 | grep -q "TS2717" && echo caught
    expect: caught
  - name: The error is about the id property
    run: cd /home/learner/lab/declaration-merging-and-augmentation/trap && tsc --noEmit clash.ts 2>&1 | grep -q "Property 'id'" && echo yes
    expect: yes
solution: |
  cd ~/lab/declaration-merging-and-augmentation/trap
  cat > clash.ts <<'EOF'
  interface Row {
    id: number
  }
  interface Row {
    id: string
  }
  export {}
  EOF
  tsc --noEmit clash.ts
```

```task
id: mp-kind-collision
title: Watch an interface and an alias collide
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/trap`. Write `collide.ts` with `interface Shape { sides: number }` and `type Shape = { color: string }`.

  The check runs `tsc --noEmit collide.ts`, and its output must mention `TS2300` and `Duplicate identifier 'Shape'`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/trap
hints:
  - 'Declare both an `interface Shape` and a `type Shape` in the same file.'
  - 'Add `export {}`, so that the file is a module.'
  - '`tsc --noEmit collide.ts` reports `TS2300` twice, once for each declaration.'
checks:
  - name: The collision is a duplicate identifier
    run: cd /home/learner/lab/declaration-merging-and-augmentation/trap && tsc --noEmit collide.ts 2>&1 | grep -q "TS2300" && echo caught
    expect: caught
  - name: The duplicate identifier is Shape
    run: cd /home/learner/lab/declaration-merging-and-augmentation/trap && tsc --noEmit collide.ts 2>&1 | grep -q "Duplicate identifier 'Shape'" && echo yes
    expect: yes
solution: |
  cd ~/lab/declaration-merging-and-augmentation/trap
  cat > collide.ts <<'EOF'
  interface Shape {
    sides: number
  }
  type Shape = {
    color: string
  }
  export {}
  EOF
  tsc --noEmit collide.ts
```
