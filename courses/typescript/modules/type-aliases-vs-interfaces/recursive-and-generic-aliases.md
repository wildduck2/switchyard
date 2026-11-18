---
id: recursive-and-generic-aliases
title: Recursive and generic aliases
summary: "A type alias can refer to itself and can take type parameters, two features that make aliases more than a convenience. A recursive alias names tree-shaped data such as JSON or a nested comment thread, and a generic alias such as `Box<T>` or `Pair<A, B>` is a shape parameterised over the types it holds. This lesson writes both, reads the generic ones back in a declaration file, and shows the one hard limit. An alias may reference itself inside a structure such as an object or an array, but never directly, or the compiler reports a circular reference."
minutes: 24
objectives:
  - "Write a recursive alias that names tree-shaped data such as JSON"
  - "Write a generic alias with one or more type parameters"
  - "Read generic aliases back in an emitted `.d.ts`"
  - "See that a directly self-referential alias is a `TS2456` circular reference"
  - "Know that recursion must pass through a structure such as an object or array to be legal"
sources:
  - title: "TypeScript Handbook: Generic Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#generic-object-types
  - title: "TypeScript 3.7 release notes: Recursive Type Aliases"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html#more-recursive-type-aliases
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "The generics chapter in full. This lesson uses only type parameters on an alias, and [[generics]] covers generic functions, classes, inference and constraints."
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
    kind: reference
    note: "The handbook chapter on building types from other types, with generics, keyof, typeof, indexed access, conditional, mapped and template literal types. Several of them get their own modules later in the course."
---

## An alias that refers to itself

A type alias may use its own name in its definition, as long as the reference sits inside a structure, such as an array, a tuple, an object type or a function type. That lets a single alias describe data nested to any depth. The standard example is the type of any value `JSON.parse` can return:

```console runnable
$ mkdir -p ~/lab/type-aliases-vs-interfaces/recursive

$ cd ~/lab/type-aliases-vs-interfaces/recursive

$ cat > json.ts <<'EOF'
type Json =
  | string
  | number
  | boolean
  | null
  | Json[]
  | { [key: string]: Json }

const data: Json = {
  name: "Ada",
  tags: ["x", 1, true],
  nested: { ok: null },
}
console.log(JSON.stringify(data))
EOF

$ node json.ts
{"name":"Ada","tags":["x",1,true],"nested":{"ok":null}}
```

`Json` names itself twice, once as `Json[]`, an array of JSON, and once as `{ [key: string]: Json }`, an object whose values are JSON. Both references sit inside a structure, so each level of nesting is a concrete step and the type is well founded. The `data` value holds an array and a nested object inside the top object, and `Json` checks all of it with one name. Recursive aliases are how you type trees, linked structures and nested documents.

## The limit: recursion must go through a structure

The rule has a limit. An alias may not reference itself directly, as a bare member of a union or on its own, because such a definition never reaches a real type. The compiler rejects it:

```console runnable
$ cat > loop.ts <<'EOF'
type Loop = Loop | string
const x: Loop = "a"
EOF

$ tsc --noEmit loop.ts
loop.ts(1,6): error TS2456: Type alias 'Loop' circularly references itself.
```

`type Loop = Loop | string` has `Loop` as a bare union member, with no object or array to make each level concrete. The compiler cannot work out what `Loop` is, because expanding it only produces `Loop` again, so it reports `TS2456`, a circular reference. The fix is to put the self-reference behind a structure, such as `Loop[]`, `{ next: Loop }` or `{ value: string; rest: Loop | null }`. The `Json` type above is legal because every `Json` reference is wrapped that way.

```quiz
id: rga-circular
question: "Why is `type Loop = Loop | string` rejected with `TS2456`?"
options:
  - text: "Because the alias references itself directly, with no object or array to make each level concrete, so it never resolves"
    correct: true
  - "Because a union cannot contain an alias"
  - "Because `string` has to come first in a union"
  - "Because an alias can never refer to itself"
explain: "An alias may be recursive only through a structure, such as `Loop[]` or `{ next: Loop }`. A bare self-reference in a union expands forever, because expanding `Loop` only yields `Loop` again, and that is the circular reference `TS2456` reports."
```

## A generic alias: a shape over a parameter

An alias can take *type parameters* in angle brackets, which turns it into a shape parameterised over the types it contains. `Box<T>` is a box of some `T`, and `Pair<A, B>` is a two-element tuple of an `A` and a `B`:

```console runnable
$ cat > generic.ts <<'EOF'
type Box<T> = { value: T }
type Pair<A, B> = [A, B]

const b: Box<string> = { value: "hi" }
const p: Pair<number, boolean> = [1, true]
EOF

$ tsc --declaration --emitDeclarationOnly generic.ts

$ cat generic.d.ts
type Box<T> = {
    value: T;
};
type Pair<A, B> = [A, B];
declare const b: Box<string>;
declare const p: Pair<number, boolean>;
```

The declaration file keeps the parameters. `Box<T>` and `Pair<A, B>` are generic, and `b` and `p` are the specific instances `Box<string>` and `Pair<number, boolean>`. You supply the type arguments where you use the alias, the same way you pass values to a function, except that here you pass types to a type. This lesson only shows the alias syntax. [[generics]] and the modules after it cover the rest of generics, including inference, constraints, defaults and generic functions and classes.

## Recursive and generic together

The two features combine. A generic alias can be recursive, which is how you type a tree of any element type with a single definition:

```console runnable
$ cat > tree.ts <<'EOF'
type Tree<T> = {
  value: T
  children: Tree<T>[]
}

const t: Tree<number> = {
  value: 1,
  children: [
    { value: 2, children: [] },
    { value: 3, children: [{ value: 4, children: [] }] },
  ],
}
console.log(t.children[1].children[0].value)
EOF

$ node tree.ts
4
```

`Tree<T>` is generic over its element type and recursive through `children: Tree<T>[]`. The self-reference is inside an array, so it is legal. `Tree<number>` is a tree of numbers, and `Tree<string>` would be a tree of strings from the same definition. `t.children[1].children[0].value` walks two levels down and reads `4`. One alias, generic and recursive, types the whole structure at any depth and for any element type.

```mistakes
- **Referencing an alias directly in its own union.** `type T = T | X` is `TS2456`. Wrap the self-reference in an object or array so each level is concrete.
- **Expecting an interface to be a recursive union.** An interface is always an object shape. It can refer to itself through its members, but it cannot be a recursive union the way an alias can, so recursive unions like `Json` need an alias.
- **Forgetting to pass a generic alias its argument.** `const b: Box = ...` without `<string>` is a `TS2314` error, because `Box` needs its type argument. Write `Box<string>`.
- **Making an alias generic before you need to.** A generic alias pays off when the same shape is reused with several element types. For a single concrete shape, a plain alias or interface is simpler.
- **Recursing through `Record`.** `type J = string | Record<string, J>` is also `TS2456`, because `Record` is itself an alias that the compiler has to expand first. Write the index signature `{ [key: string]: J }` instead, as `Json` does.
```

## Practice

```task
id: rga-comment-tree
title: Type a recursive comment thread
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/recursive`. Write `thread.ts` with a recursive alias `type Post = { text: string; replies: Post[] }`. Avoid the name `Comment`, because it is a built-in DOM global and would clash. Build a value `root` with text `"top"` and two replies. The first reply, `"a"`, has its own reply `"a1"`. Print the nested text with `root.replies[0].replies[0].text`.

  It must type-check and print:

  ```
  a1
  ```
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/recursive
hints:
  - 'The self-reference is inside an array: `replies: Post[]`.'
  - 'A leaf post has `replies: []`.'
  - 'Reach the nested text with `root.replies[0].replies[0].text`.'
checks:
  - name: The recursive type nests and the deep text prints
    run: cd /home/learner/lab/type-aliases-vs-interfaces/recursive && node thread.ts
    expect: "a1"
  - name: It type-checks cleanly
    run: cd /home/learner/lab/type-aliases-vs-interfaces/recursive && tsc --noEmit thread.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/type-aliases-vs-interfaces/recursive
  cat > thread.ts <<'EOF'
  type Post = {
    text: string
    replies: Post[]
  }

  const root: Post = {
    text: "top",
    replies: [
      { text: "a", replies: [{ text: "a1", replies: [] }] },
      { text: "b", replies: [] },
    ],
  }
  console.log(root.replies[0].replies[0].text)
  EOF
  node thread.ts
```

```task
id: rga-generic-box
title: Write a generic alias and catch the circular one
goal: |
  Still in `~/lab/type-aliases-vs-interfaces/recursive`, write two files.

  In `box.ts`, write a generic alias `type Box<T> = { value: T }`, a `const s: Box<string>` and a `const n: Box<number>` with real values, and print `s.value + ":" + n.value`. It must type-check and print `hi:7`.

  In `bad.ts`, write the illegal `type Loop = Loop | string` and `const x: Loop = "a"`. Confirm that `tsc --noEmit bad.ts` reports `TS2456`, a directly circular alias.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/recursive
hints:
  - 'Instantiate the generic two ways: `Box<string>` and `Box<number>`.'
  - 'The circular alias error is `TS2456`.'
  - 'Grep for it with `tsc --noEmit bad.ts 2>&1 | grep -q TS2456`.'
checks:
  - name: The generic alias instantiates both ways and prints
    run: cd /home/learner/lab/type-aliases-vs-interfaces/recursive && node box.ts
    expect: "hi:7"
  - name: The directly circular alias is rejected with TS2456
    run: cd /home/learner/lab/type-aliases-vs-interfaces/recursive && tsc --noEmit bad.ts 2>&1 | grep -q "TS2456" && echo caught
    expect: caught
solution: |
  cd ~/lab/type-aliases-vs-interfaces/recursive
  cat > box.ts <<'EOF'
  type Box<T> = { value: T }

  const s: Box<string> = { value: "hi" }
  const n: Box<number> = { value: 7 }
  console.log(s.value + ":" + n.value)
  EOF
  node box.ts

  cat > bad.ts <<'EOF'
  type Loop = Loop | string
  const x: Loop = "a"
  EOF
  tsc --noEmit bad.ts
```
