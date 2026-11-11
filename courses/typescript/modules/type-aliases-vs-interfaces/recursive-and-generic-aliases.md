---
id: recursive-and-generic-aliases
title: Recursive and generic aliases
summary: "A type alias can refer to itself and can take type parameters — the two features that make aliases more than a convenience. A recursive alias names tree-shaped data like JSON or a nested comment thread; a generic alias like `Box<T>` or `Pair<A, B>` is a shape parameterised over the types it holds. This lesson writes both, reads them back in a declaration file, and names the one hard limit: an alias may reference itself only through an object or array, never directly, or the compiler reports a circular reference."
minutes: 24
objectives:
  - "Write a recursive alias that names tree-shaped data such as JSON"
  - "Write a generic alias with one or more type parameters"
  - "Read generic and recursive aliases back in an emitted `.d.ts`"
  - "Hit the limit: a directly self-referential alias is a `TS2456` circular reference"
  - "Know that recursion must pass through an object or array to be legal"
sources:
  - title: "TypeScript Handbook: Generic Type Aliases"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-classes
  - title: "TypeScript 3.7 release notes: Recursive Type Aliases"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html#more-recursive-type-aliases
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "The generics chapter in full. This lesson uses only type parameters on an alias; the module [[generics]] covers generic functions, classes, inference and constraints."
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
    kind: reference
    note: "The family of type operators generic aliases parameterise over — unions, keyof, indexed access, conditional and mapped types, several of which have their own modules later in the course."
---

## An alias that refers to itself

A type alias may use its own name in its definition, as long as the reference sits inside an object or an array. This is what lets a single alias describe data of unbounded depth — the canonical example is the type of any value `JSON.parse` can return:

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

`Json` names itself twice — once as `Json[]` (an array of JSON) and once as `{ [key: string]: Json }` (an object whose values are JSON). Both references are *inside* a structure, so each level of nesting is a concrete step and the type is well-founded. The `data` value nests an object inside an object inside the top object, and `Json` validates all of it with one name. Recursive aliases are how you type trees, linked structures, and nested documents.

## The limit: recursion must go through a structure

The rule has an edge. An alias may not reference itself *directly* — as a bare member of a union or on its own — because such a definition never bottoms out into a real type. The compiler rejects it:

```console runnable
$ cat > loop.ts <<'EOF'
type Loop = Loop | string
const x: Loop = "a"
EOF

$ tsc --noEmit loop.ts
loop.ts(1,6): error TS2456: Type alias 'Loop' circularly references itself.
```

`Loop = Loop | string` has `Loop` as a naked union member, with no object or array to make each level concrete. The compiler cannot resolve what `Loop` *is* — expanding it just produces `Loop` again — so it reports `TS2456`, a circular reference. The fix is always to put the self-reference behind a structure: `Loop[]`, `{ next: Loop }`, `{ value: string; rest: Loop | null }`. The `Json` type above is legal precisely because every `Json` reference is wrapped that way.

```quiz
id: rga-circular
question: "Why is `type Loop = Loop | string` rejected with `TS2456`?"
options:
  - text: "The alias references itself directly, with no object or array to make each level concrete, so it never resolves"
    correct: true
  - "Unions cannot contain aliases"
  - "`string` must come first in a union"
  - "Recursive aliases are not allowed at all"
explain: "An alias may be recursive only through a structure — `Loop[]` or `{ next: Loop }`. A bare self-reference in a union has no base case and expands forever, which is the circular reference `TS2456` reports."
```

## A generic alias: a shape over a parameter

An alias can take **type parameters** in angle brackets, turning it into a shape parameterised over the types it contains. `Box<T>` is a box of some `T`; `Pair<A, B>` is a two-element tuple of an `A` and a `B`:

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

The declaration file keeps the parameters: `Box<T>` and `Pair<A, B>` are generic, and `b` and `p` are the specific instances `Box<string>` and `Pair<number, boolean>`. You supply the type arguments at the use site, exactly as you pass values to a function — these are types passed to a type. This lesson only shows the alias syntax; the full machinery of generics — inference, constraints, defaults, generic functions and classes — is the module [[generics]] and the ones after it.

## Recursive and generic together

The two features compose. A generic alias can be recursive, which is how you type a tree of *any* element type with a single definition:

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

`Tree<T>` is generic over its element type and recursive through `children: Tree<T>[]` — the self-reference is inside an array, so it is legal. `Tree<number>` is a tree of numbers; `Tree<string>` would be a tree of strings, from the same definition. Reaching `t.children[1].children[0].value` walks two levels down and reads `4`. One parameterised, self-referential alias types the whole structure at any depth and any element type.

```mistakes
- **Referencing an alias directly in its own union.** `type T = T | X` is `TS2456`. Wrap the self-reference in an object or array so each level is concrete.
- **Expecting an interface to be a bare non-object recursive type.** An interface is always an object shape, so it recurses naturally through members, but it cannot be a recursive *union* the way an alias can. Recursive unions like `Json` are alias territory.
- **Forgetting to pass a generic alias its argument.** `const b: Box = ...` without `<string>` is an error — `Box` needs its parameter. Write `Box<string>`.
- **Reaching for generics before you need them.** A generic alias earns its place when the same shape is reused over several element types. For a single concrete shape, a plain alias or interface is simpler.
```

## Practice

```task
id: rga-comment-tree
title: Type a recursive comment thread
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/recursive`. Write `thread.ts` with a recursive alias `type Post = { text: string; replies: Post[] }`. (Avoid the name `Comment` — it is a built-in global that would clash.) Build a value `root` with text `"top"` and two replies, one of which (`"a"`) has its own reply `"a1"`. Print the deeply nested text with `root.replies[0].replies[0].text`.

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

  In `box.ts`: a generic alias `type Box<T> = { value: T }`, a `const s: Box<string>` and a `const n: Box<number>` with real values, printing `s.value + ":" + n.value`. It must type-check and print `hi:7`.

  In `bad.ts`: the illegal `type Loop = Loop | string` and `const x: Loop = "a"`. Confirm `tsc --noEmit bad.ts` reports `TS2456` — a directly circular alias.
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/recursive
hints:
  - 'Instantiate the generic two ways: `Box<string>` and `Box<number>`.'
  - 'The circular alias error is `TS2456`.'
  - 'Grep for it: `tsc --noEmit bad.ts 2>&1 | grep -q TS2456`.'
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
