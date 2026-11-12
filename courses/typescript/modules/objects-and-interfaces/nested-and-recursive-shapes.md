---
id: nested-and-recursive-shapes
title: Nested and recursive shapes
summary: "Real data is rarely flat. An object type can hold another object type as a member, so you compose big shapes out of small named ones, and a shape can even refer to itself to describe something recursive like a tree or a JSON value. This lesson nests one interface inside another, then writes a self-referential interface and walks it with a recursive function."
minutes: 20
objectives:
  - "Compose an object type from other named object types"
  - "Reach a nested member through a chain of keys"
  - "Declare a self-referential interface for a recursive shape"
  - "Walk a recursive shape with a recursive function"
  - "Terminate recursion with an array or an optional member"
sources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
  - title: "TypeScript 3.7: Recursive type aliases"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html#more-recursive-type-aliases
  - title: "MDN: Working with objects"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Working_with_objects
resources:
  - title: "MDN: Array.prototype.reduce"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/reduce
    kind: reference
    note: "The fold used to sum a tree's children in this lesson. Worth knowing well — it is the workhorse for turning a collection into a single value."
  - title: "MDN: JSON"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON
    kind: docs
    note: "JSON is the canonical recursive shape — an object of values that are themselves objects, arrays or primitives. A recursive type is how you describe it precisely; the recursive-and-variadic-types module does exactly that."
---

## Nesting one shape in another

A member's type can be another object type. Name the small shapes, then use them as the member types of a larger one, and the structure reads like an outline:

```console runnable
$ mkdir -p ~/lab/objects-and-interfaces/nested

$ cd ~/lab/objects-and-interfaces/nested

$ cat > nested.ts <<'EOF'
interface Address {
  city: string
  zip: string
}
interface User {
  name: string
  address: Address
}
const u: User = {
  name: "Ada",
  address: { city: "London", zip: "N1" },
}
console.log(u.name, u.address.city)
EOF

$ node nested.ts
Ada London
```

`User` has an `address` whose type is the `Address` interface. You reach a nested member by chaining keys: `u.address.city`. Composing from named pieces beats one giant inline type — `Address` can be reused on an `Order` or a `Company`, and each piece stays small enough to understand on its own.

## A shape that refers to itself

A shape can name itself in its own definition. That is how you describe something recursive — a value whose parts are the same kind of value. A tree node holds a value and a list of child nodes, each of which is another tree node:

```console runnable
$ cat > tree.ts <<'EOF'
interface TreeNode {
  value: number
  children: TreeNode[]
}
const root: TreeNode = {
  value: 1,
  children: [
    { value: 2, children: [] },
    { value: 3, children: [{ value: 4, children: [] }] },
  ],
}
function sum(n: TreeNode): number {
  return n.value + n.children.reduce((acc, c) => acc + sum(c), 0)
}
console.log(sum(root))
EOF

$ node tree.ts
10
```

`children: TreeNode[]` is the self-reference — a `TreeNode` contains an array of `TreeNode`. The compiler is happy to let a type mention itself. The recursion *terminates* because a leaf has `children: []`, an empty array, so there is nothing more to descend into. The `sum` function mirrors the shape: it adds the node's own `value` to the sum of its children, calling itself on each child. The total is `1 + 2 + 3 + 4`, which is `10`.

The thing that makes a recursive shape safe is a way to *stop*: an array that can be empty, or an optional member that can be absent (`parent?: TreeNode`). Without a base case the data would have to be infinite. The deep end of self-referential types — JSON values, linked lists, type-level recursion — is the [[recursive-and-variadic-types]] module; here the point is simply that a shape may name itself.

```quiz
id: nrs-recursion-terminates
question: "In `interface TreeNode { value: number; children: TreeNode[] }`, what lets the recursion end?"
options:
  - text: "A leaf has `children: []`, an empty array, so there are no more nodes to descend into"
    correct: true
  - "The compiler limits recursion to three levels"
  - "`TreeNode` cannot really reference itself"
  - "Numbers stop recursion automatically"
explain: "A recursive shape needs a base case. Here it is the empty `children` array: a leaf node has no children, so a walk of the tree reaches the bottom and stops. An optional self-member works the same way."
```

```mistakes
- **Writing one giant inline type.** Deeply nested inline braces are unreadable and unreusable. Name each level as its own interface and compose them.
- **A recursive shape with no base case.** If every node must have a child, the data is infinite. Allow an empty array or an optional member so recursion can stop.
- **Confusing a recursive type with infinite recursion at runtime.** The *type* references itself; a *walk* of the data still needs a base case in the data, or your function loops forever.
- **Forgetting that nesting reaches deep.** `u.address.city` is three levels; if `address` were optional you would need `u.address?.city`. Optional members and chains interact — mind the `undefined`.
```

## Practice

```task
id: nrs-compose
title: Compose nested shapes
goal: |
  Work in `~/lab/objects-and-interfaces/nested`. Write `order.ts` with `interface Item { name: string; price: number }` and `interface Order { id: number; item: Item }`. Build an `Order` with id `7` and an item `{ name: "Mug", price: 9 }`, and print the id, the item name, and the price on one line separated by spaces:

  ```
  7 Mug 9
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/nested
hints:
  - '`Order` has an `item` whose type is `Item`.'
  - 'Reach the name with `o.item.name`.'
  - 'Print `o.id, o.item.name, o.item.price`.'
checks:
  - name: The nested order prints its fields
    run: cd /home/learner/lab/objects-and-interfaces/nested && node order.ts
    expect: '7 Mug 9'
solution: |
  cd ~/lab/objects-and-interfaces/nested
  cat > order.ts <<'EOF'
  interface Item { name: string; price: number }
  interface Order { id: number; item: Item }
  const o: Order = { id: 7, item: { name: "Mug", price: 9 } }
  console.log(o.id, o.item.name, o.item.price)
  EOF
  node order.ts
```

```task
id: nrs-tree-depth
title: Measure a recursive shape
goal: |
  Still in `~/lab/objects-and-interfaces/nested`, write `depth.ts` with `interface Node { value: number; children: Node[] }` and a function `depth(n: Node): number` that returns `1` for a leaf and `1 + the deepest child's depth` otherwise. Build a tree whose deepest path is three nodes and print its depth:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/nested
hints:
  - 'A leaf has `children: []`; for it, the deepest child depth is `0`.'
  - '`Math.max(0, ...n.children.map(depth))` gives the deepest child, or 0 for a leaf.'
  - 'Return `1 + that`.'
checks:
  - name: The depth of the tree is three
    run: cd /home/learner/lab/objects-and-interfaces/nested && node depth.ts
    expect: '3'
solution: |
  cd ~/lab/objects-and-interfaces/nested
  cat > depth.ts <<'EOF'
  interface Node { value: number; children: Node[] }
  function depth(n: Node): number {
    return 1 + Math.max(0, ...n.children.map(depth))
  }
  const tree: Node = {
    value: 1,
    children: [{ value: 2, children: [{ value: 3, children: [] }] }],
  }
  console.log(depth(tree))
  EOF
  node depth.ts
```
