---
id: recursive-type-aliases
title: "Recursive type aliases"
summary: "A type alias may refer to itself, and that is enough to describe data of any depth, such as a JSON value that nests objects inside arrays inside objects or a tree whose children are trees. This lesson writes a recursive `Json` alias and a generic `Tree<T>`, checks a real value against each and reads the error that the compiler gives when a value breaks the recursive shape. The error shows that the recursion is checked at every level, not only at the top."
minutes: 24
objectives:
  - "Write a type alias that references itself to describe nested data"
  - "Model a JSON value with a recursive union alias"
  - "Model a tree with a generic recursive alias `Tree<T>`"
  - "Read the error when a value violates the recursive shape at any depth"
  - "Know that a recursive alias describes data, and a function walks it"
sources:
  - title: "TypeScript 3.7 release notes: Recursive type aliases"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html#recursive-type-aliases
  - title: "MDN: JSON"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON
resources:
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
    kind: docs
    note: "The handbook chapter that introduces the type-level tools: generics, `keyof`, `typeof`, indexed access types, conditional types, mapped types and template literal types. The recursive types in this module build on them."
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: reference
    note: "The reference for index signatures such as `{ [key: string]: Json }`, which let a recursive object alias accept any key."
---

## A type that mentions itself

Most of the types you have written describe data of a fixed shape. A `User` has a `name` and an `age`, and nothing more. Some data has no fixed depth. A JSON value can be an object whose properties are arrays whose elements are objects, nested as deep as the data goes. You cannot write that shape out by hand, because you do not know how deep it is.

A *recursive type alias* solves this. A `type` alias may refer to its own name inside its definition, and that is enough to describe nesting of any depth. Here is the type of any JSON value:

```console runnable
$ mkdir -p ~/lab/recursive-and-variadic-types

$ cd ~/lab/recursive-and-variadic-types

$ cat > json.ts <<'EOF'
type Json =
  | string
  | number
  | boolean
  | null
  | Json[]
  | { [key: string]: Json }

const config: Json = {
  name: "switchyard",
  version: 2,
  active: true,
  tags: ["ts", "course"],
  meta: { nested: { deep: [1, 2, null] } },
}
console.log(JSON.stringify(config))
EOF

$ tsc --noEmit json.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing and exits 0, so the value fits the type. Two branches make the type recursive. `Json[]` says that a JSON value may be an array of JSON values, and `{ [key: string]: Json }` says that it may be an object whose every property is a JSON value. Both mention `Json` again, so the type unfolds as far as the data does. In `config`, the `meta` property holds an object that holds another object, which holds an array of numbers and `null`, and every layer is checked against `Json`.

Run it to confirm that the value is real:

```console runnable
$ node json.ts
```
```text
{"name":"switchyard","version":2,"active":true,"tags":["ts","course"],"meta":{"nested":{"deep":[1,2,null]}}}
```

`config` is an ordinary object. The recursion exists only in the type, which describes every JSON value, and `config` is one of them.

## The recursion is checked all the way down

A recursive type is checked at every level, so a value that breaks the shape deep inside is still caught. Functions are not in the `Json` union, so a function two levels down, inside an array, fails:

```console runnable
$ cat > badjson.ts <<'EOF'
type Json =
  | string
  | number
  | boolean
  | null
  | Json[]
  | { [key: string]: Json }

const bad: Json = { meta: { steps: [1, () => 2] } }
EOF

$ tsc --noEmit badjson.ts
badjson.ts(9,7): error TS2322: Type '{ meta: { steps: (number | (() => number))[]; }; }' is not assignable to type 'Json'.
  The types of 'meta.steps' are incompatible between these types.
    Type '(number | (() => number))[]' is not assignable to type 'Json | undefined'.
      Type '(number | (() => number))[]' is not assignable to type 'Json[]'.
        Type 'number | (() => number)' is not assignable to type 'Json'.
          Type '() => number' is not assignable to type 'Json'.
```

`TS2322` rejects the whole object, and the indented lines trace the path down to the problem. The second line names the path, `meta.steps`, two levels below the top. The third and fourth lines compare the array at that path with `Json`, first with the whole union and then with its array branch, `Json[]`. The last two lines reach the elements. The array holds `number | (() => number)`, and the function type `() => number` is not a `Json`. The `| undefined` on the third line does not mean that `undefined` is allowed there, because a value such as `{ a: undefined }` is rejected too. The compiler walked through two objects and an array to find one function, so the shape is enforced at every depth, not only at the surface.

```quiz
id: rta-why-recursive
question: "Why can a recursive `Json` alias describe nesting of any depth?"
options:
  - text: "Its definition refers to `Json` again inside `Json[]` and the index signature, so it unfolds as far as the data goes"
    correct: true
  - "The compiler special-cases a type named `Json`"
  - "`as const` freezes the depth at compile time"
  - "It uses a loop to expand the type a fixed number of times"
explain: "The alias mentions its own name in two branches, an array of `Json` and an object whose values are `Json`, so the type matches nesting of any depth. There is nothing special about the name."
```

## A generic recursive alias: a tree

The same self-reference works through a type parameter. A tree is a node with a value and a list of child trees, and "child trees" is the recursion. Make it generic so that the node value can be any type:

```console runnable
$ cat > tree.ts <<'EOF'
type Tree<T> = {
  value: T
  children: Tree<T>[]
}

const root: Tree<string> = {
  value: "root",
  children: [
    { value: "a", children: [] },
    { value: "b", children: [{ value: "b1", children: [] }] },
  ],
}

function countNodes<T>(tree: Tree<T>): number {
  let total = 1
  for (const child of tree.children) {
    total += countNodes(child)
  }
  return total
}

console.log(countNodes(root))
EOF

$ node tree.ts
4
```

`Tree<T>` refers to itself in `children: Tree<T>[]`, so a `Tree<string>` is a node with a string value whose children are trees of the same kind, at every level. The program prints `4`, which counts the root plus `a`, `b` and `b1`. The type recurses to describe the shape, and the function `countNodes` recurses to walk it, so the two mirror each other. A recursive type usually comes with a recursive function that processes values of that type.

```quiz
id: rta-type-vs-function
question: "In the tree example, what does the recursion in the type `Tree<T>` do, compared with the recursion in the function `countNodes`?"
options:
  - text: "The type's recursion describes the nested shape, and the function's recursion walks a real value of that shape"
    correct: true
  - "Both run at runtime"
  - "Both are erased before the program runs"
  - "The type's recursion counts the nodes"
explain: "`Tree<T>` is a compile-time description of a nested shape and is erased before runtime. `countNodes` is real code that visits each node of a concrete tree. A recursive type and a recursive function over it are a common pair."
```

```mistakes
- **Expecting a recursive alias to enforce a depth limit.** `Json` and `Tree<T>` describe any depth, so they cannot enforce a maximum. The recursion-limits lesson covers the compiler's own recursion limit, which is a different thing.
- **Forgetting the base case in the data.** A `Tree<T>` node needs `children: []` at the leaves. The type requires the `children` property on every node, so a leaf is a node with an empty array, not a node that leaves out `children`.
- **Thinking the recursion only checks the top level.** It checks every level. A function buried deep in a `Json` value is still rejected, as `badjson.ts` showed.
- **Putting a function or a `Date` in a `Json` type.** `Json` is a closed union of values that JSON can represent. `JSON.stringify` drops functions and `undefined`, turns a `Date` into a string and turns a class instance into a plain object, so the type leaves them out on purpose. A `Date` fails with `Index signature for type 'string' is missing in type 'Date'`.
```

## Practice

```task
id: rta-build-json
title: Check a nested value against a recursive Json type
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `menu.ts` that declares the recursive `Json` type, the union of `string`, `number`, `boolean`, `null`, `Json[]` and `{ [key: string]: Json }`, and then this exact `const menu: Json`:

  ```
  {
    title: "Lunch",
    items: [
      { name: "Soup", price: 6, tags: ["warm", null] },
      { name: "Salad", price: 8, tags: [] },
    ],
  }
  ```

  It nests an object inside an array inside an object, three levels deep, so the recursion is checked below the surface. Print it with `console.log(JSON.stringify(menu))`. The output must be exactly:

  ```
  {"title":"Lunch","items":[{"name":"Soup","price":6,"tags":["warm",null]},{"name":"Salad","price":8,"tags":[]}]}
  ```
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'The two recursive branches are `Json[]` and `{ [key: string]: Json }`.'
  - 'The nested object inside the `items` array is what exercises the recursion.'
  - 'A clean `tsc --noEmit` prints nothing, so check it with `echo "exit $?"`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit menu.ts && echo clean
    expect: clean
  - name: The type is recursive
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q 'Json\[\]' menu.ts && grep -Eq 'key.*string.*Json' menu.ts && echo ok
    expect: ok
  - name: The value round-trips as JSON
    run: cd /home/learner/lab/recursive-and-variadic-types && node menu.ts
    expect: '{"title":"Lunch","items":[{"name":"Soup","price":6,"tags":["warm",null]},{"name":"Salad","price":8,"tags":[]}]}'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > menu.ts <<'EOF'
  type Json =
    | string
    | number
    | boolean
    | null
    | Json[]
    | { [key: string]: Json }

  const menu: Json = {
    title: "Lunch",
    items: [
      { name: "Soup", price: 6, tags: ["warm", null] },
      { name: "Salad", price: 8, tags: [] },
    ],
  }
  console.log(JSON.stringify(menu))
  EOF
  tsc --noEmit menu.ts
  node menu.ts
```

```task
id: rta-tree-depth
title: Measure the depth of a recursive tree
goal: |
  Still in `~/lab/recursive-and-variadic-types`, write `depth.ts` with the generic `type Tree<T> = { value: T; children: Tree<T>[] }`, a `const root: Tree<number>` and a recursive function `depth(tree: Tree<number>): number` that returns the number of levels. A leaf has depth 1, and a node's depth is 1 plus the depth of its deepest child.

  Build the tree so that its depth is exactly `3`, and print the depth:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - '`Tree<T>` refers to itself in `children: Tree<T>[]`.'
  - 'A leaf has `children: []`, so return 1 for it.'
  - 'For a node, return `1 + Math.max(...tree.children.map(depth))`. `Math.max()` with no arguments is `-Infinity`, so handle the leaf first.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit depth.ts && echo clean
    expect: clean
  - name: It prints the depth
    run: cd /home/learner/lab/recursive-and-variadic-types && node depth.ts
    expect: '3'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > depth.ts <<'EOF'
  type Tree<T> = {
    value: T
    children: Tree<T>[]
  }

  const root: Tree<number> = {
    value: 1,
    children: [
      { value: 2, children: [{ value: 3, children: [] }] },
      { value: 4, children: [] },
    ],
  }

  function depth(tree: Tree<number>): number {
    if (tree.children.length === 0) return 1
    return 1 + Math.max(...tree.children.map(depth))
  }

  console.log(depth(root))
  EOF
  tsc --noEmit depth.ts
  node depth.ts
```
