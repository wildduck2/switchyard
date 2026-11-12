---
id: merging-with-namespaces
title: "Merging with namespaces"
summary: "A namespace shares its emit trick with the one genuinely useful thing namespaces still do: merging onto a value. Declare `namespace Vector` beside `class Vector` and its exported members become static-style members on the class — `Vector.zero`, `Vector.add` — and the same works on a function, giving `slug.maxLength` beside the callable `slug`. This lesson merges a namespace onto a class and a function, explains why the value and the namespace must emit code (so `tsx`, not `node file.ts`), and points to where the full merging rules live."
minutes: 25
objectives:
  - "Merge a namespace onto a class to add static-style members"
  - "Merge a namespace onto a function to hang properties off the callable"
  - "Explain that the function body can read its own merged members"
  - "State why only `export`ed namespace members join the merged value"
  - "Run a merged file with `tsx` and know why `node file.ts` refuses it"
sources:
  - title: "TypeScript Handbook: Declaration Merging — Merging Namespaces with Classes, Functions, and Enums"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-namespaces-with-classes-functions-and-enums
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "Node.js: Modules — TypeScript"
    url: https://nodejs.org/api/typescript.html
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The full table of what merges with what. Namespace-onto-value is one row; the declaration-merging-and-augmentation module works through the rest, including interface merging and module augmentation."
  - title: "MDN: static — class static members"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/static
    kind: reference
    note: "The `static` keyword is the modern way to put members on a class value. A namespace merge does the same job for members you would rather declare in a separate block; compare the two before reaching for the merge."
---

## A namespace onto a class

A namespace merges with a class of the same name, and its exported members attach to the class **value** as static-style members. Put constants and helpers that belong to the type as a whole in a `namespace` beside the `class`:

```console runnable
$ mkdir -p ~/lab/namespaces/merging

$ cd ~/lab/namespaces/merging

$ cat > vector.ts <<'EOF'
class Vector {
  x: number
  y: number
  constructor(x: number, y: number) {
    this.x = x
    this.y = y
  }
  length(): number {
    return Math.hypot(this.x, this.y)
  }
}
namespace Vector {
  export const zero = new Vector(0, 0)
  export function add(a: Vector, b: Vector): Vector {
    return new Vector(a.x + b.x, a.y + b.y)
  }
}
const v = Vector.add(new Vector(3, 0), new Vector(0, 4))
console.log(v.length())
console.log(Vector.zero.x, Vector.zero.y)
EOF

$ tsx vector.ts
5
0 0
```

`Vector` is now two things at once: a constructor you call with `new Vector(3, 0)`, and a container holding `Vector.zero` and `Vector.add`. The merged members sit on the class value exactly where `static` members would — `Vector.add` is reached the same way `Array.isArray` is. The distance from `(3, 0) + (0, 4) = (3, 4)` back through `length()` is `5`, and `Vector.zero` is the origin. One thing the namespace cannot do is reach into an instance: these are members of the *value*, not of each `new Vector`, so there is no `v.zero`.

Notice this merge could also be written with `static` members inside the class body. The merge earns its place when the extras are numerous, or when you want to keep a class's core small and its statics grouped separately — but for a handful of statics, `static` in the class body is plainer, and usually the better call.

```quiz
id: mwn-class-merge
question: "A `namespace Vector` is declared beside `class Vector`, exporting `zero` and `add`. Where do `zero` and `add` live?"
options:
  - text: "On the class value as static-style members — `Vector.zero`, `Vector.add`"
    correct: true
  - "On every instance, reachable as `v.zero` and `v.add`"
  - "In a separate object that shadows the class"
  - "Nowhere — a class and a namespace cannot share a name"
explain: "A namespace merges with a class of the same name, and its exported members attach to the class value, like `static` members. Instances are unaffected; `v.zero` does not exist. The class body is where per-instance members go."
```

## A namespace onto a function

The same merge works on a function, which is how a plain callable gains configuration or metadata without a wrapper object. Here `slug` is a function, and a merged `namespace slug` gives it a `maxLength` the function reads about itself:

```console runnable
$ cat > slugfn.ts <<'EOF'
function slug(text: string): string {
  return text
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "")
    .slice(0, slug.maxLength)
}
namespace slug {
  export const maxLength = 20
}
console.log(slug("Hello, TypeScript World!"))
console.log(slug.maxLength)
EOF

$ tsx slugfn.ts
hello-typescript-wor
20
```

`slug(...)` is callable, and it carries `slug.maxLength` — the function body even reads its own merged property to cap the result. `"Hello, TypeScript World!"` becomes `hello-typescript-world`, trimmed to 20 characters: `hello-typescript-wor`. This is the standard-library pattern again — `Array` is callable *and* holds `Array.isArray` — reproduced on a function of your own. As always, only `export`ed namespace members join the value; an unexported member stays private to the namespace and never appears on `slug`.

```quiz
id: mwn-function-merge
question: "In the `slug` example, how does the function read `slug.maxLength` from inside its own body?"
options:
  - text: "The merged namespace put `maxLength` on the `slug` value, so `slug.maxLength` is a real property the body can read"
    correct: true
  - "`maxLength` is a parameter passed to every call"
  - "The function cannot read its own properties; it is a compile error"
  - "`maxLength` is a global variable, not a property of `slug`"
explain: "Merging a namespace onto the function attaches `maxLength` to the `slug` value. Because `slug` is in scope inside its own body, `slug.maxLength` reads that merged property directly."
```

## Why these files need tsx

Both halves of a merge emit runtime code: the class builds a constructor, and the namespace builds its object and assigns the exported members onto the shared value. Node's type-stripping emits nothing, so a merged file with a namespace is rejected the same way any namespace is — `node file.ts` throws `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. Run merges with `tsx`, or compile with `tsc` and run the emitted `.js`. The merge mechanism here is one entry in a larger table; interface merging, module augmentation, and the rest are the subject of [[declaration-merging-and-augmentation]].

```mistakes
- **Expecting merged members on an instance.** They attach to the value (`Vector.zero`), not to instances (`v.zero`). Per-instance members come from the class body.
- **Forgetting `export` inside the namespace.** An unexported member is private to the namespace and never joins the merged value. Only exported members merge out.
- **Running a merged file with `node file.ts`.** The namespace half needs real emit, so stripping rejects it. Use `tsx`, or `tsc` then the `.js`.
- **Reaching for a merge where `static` would do.** For a few statics, declare them `static` in the class body — it is plainer. Merge a namespace only when the extras are many or genuinely belong in their own block.
```

## Practice

```task
id: mwn-class-statics
title: Add statics to a class by merging
goal: |
  Work in `~/lab/namespaces/merge-class`. Write `money.ts` with a `class Money` that stores `cents: number` (set in the constructor) and has a method `dollars(): number` returning `this.cents / 100`. Merge a `namespace Money` that exports `const free = new Money(0)` and `function fromDollars(d: number): Money` returning `new Money(d * 100)`. Print `Money.fromDollars(3).dollars()` and `Money.free.dollars()`:

  ```
  3
  0
  ```

  Run it with `tsx`.
setup: |
  mkdir -p /home/learner/lab/namespaces/merge-class
hints:
  - 'Use an explicit `this.cents = cents` in the constructor (parameter properties do not strip-run).'
  - 'The namespace exports `free` and `fromDollars`; both become `Money.free` and `Money.fromDollars`.'
  - 'Run with `tsx money.ts`.'
checks:
  - name: The merged statics build and read Money values
    run: cd /home/learner/lab/namespaces/merge-class && tsx money.ts
    expect: |
      3
      0
  - name: It merges a namespace onto the class
    run: cd /home/learner/lab/namespaces/merge-class && grep -q 'namespace Money' money.ts && grep -q 'class Money' money.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/merge-class
  cat > money.ts <<'EOF'
  class Money {
    cents: number
    constructor(cents: number) {
      this.cents = cents
    }
    dollars(): number {
      return this.cents / 100
    }
  }
  namespace Money {
    export const free = new Money(0)
    export function fromDollars(d: number): Money {
      return new Money(d * 100)
    }
  }
  console.log(Money.fromDollars(3).dollars())
  console.log(Money.free.dollars())
  EOF
  tsx money.ts
```

```task
id: mwn-function-config
title: Hang config off a function
goal: |
  Work in `~/lab/namespaces/merge-fn`. Write `retry.ts` with a function `retry(attempt: number): boolean` that returns `attempt < retry.limit`, merged with a `namespace retry` exporting `const limit = 3`. Print `retry(2)`, `retry(3)`, and `retry.limit`:

  ```
  true
  false
  3
  ```

  Run it with `tsx` (a namespace cannot run under `node file.ts`).
setup: |
  mkdir -p /home/learner/lab/namespaces/merge-fn
hints:
  - 'The function body reads `retry.limit`, which the merged namespace supplies.'
  - 'Declare `namespace retry { export const limit = 3 }`.'
  - 'Print `retry(2)`, `retry(3)`, then `retry.limit`.'
checks:
  - name: The function reads its own merged limit
    run: cd /home/learner/lab/namespaces/merge-fn && tsx retry.ts
    expect: |
      true
      false
      3
  - name: It merges a namespace onto the function
    run: cd /home/learner/lab/namespaces/merge-fn && grep -q 'namespace retry' retry.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/merge-fn
  cat > retry.ts <<'EOF'
  function retry(attempt: number): boolean {
    return attempt < retry.limit
  }
  namespace retry {
    export const limit = 3
  }
  console.log(retry(2))
  console.log(retry(3))
  console.log(retry.limit)
  EOF
  tsx retry.ts
```
