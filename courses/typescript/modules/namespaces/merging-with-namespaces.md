---
id: merging-with-namespaces
title: "Merging with namespaces"
summary: "The one job that namespaces still do well is merging onto a value. Declare `namespace Vector` after `class Vector`, and its exported members become members of the class itself, such as `Vector.zero` and `Vector.add`. The same works on a function, which gives `slug.maxLength` next to the callable `slug`. This lesson merges a namespace onto a class and onto a function, explains why the namespace half needs emitted code, so you run the file with `tsx` instead of `node file.ts`, and points to where the full merging rules live."
minutes: 25
objectives:
  - "Merge a namespace onto a class to add members to the class itself"
  - "Merge a namespace onto a function to add properties to the callable"
  - "Explain that the function body can read its own merged members"
  - "State why only exported namespace members join the merged value"
  - "Run a merged file with `tsx` and know why `node file.ts` refuses it"
sources:
  - title: "TypeScript Handbook: Merging Namespaces with Classes, Functions and Enums"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-namespaces-with-classes-functions-and-enums
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "Node.js: TypeScript"
    url: https://nodejs.org/api/typescript.html
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The full table of what merges with what. A namespace merged onto a value is one row of it, and [[declaration-merging-and-augmentation]] works through the rest, including interface merging and module augmentation."
  - title: "MDN: static"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/static
    kind: reference
    note: "The `static` keyword is the modern way to put members on a class. A namespace merge does the same job for members that you would rather declare in a separate block. Compare the two before you reach for the merge."
---

## A namespace onto a class

A namespace merges with a class of the same name, and its exported members become properties of the class itself, where `static` members live. Put constants and helpers that belong to the type as a whole in a `namespace` after the `class`:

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

`Vector` is now two things at once. It is a constructor that you call with `new Vector(3, 0)`, and it is a container that holds `Vector.zero` and `Vector.add`. The merged members sit on the class where `static` members would, and you reach `Vector.add` the same way as `Array.isArray`. Adding `(3, 0)` and `(0, 4)` gives `(3, 4)`, and its `length()` is `5`, which is the first line. `Vector.zero` is the origin, so the second line is `0 0`. The namespace cannot reach into an instance. These are members of the class, not of each `new Vector`, so `v.zero` is `TS2339: Property 'zero' does not exist on type 'Vector'`.

You could also write this merge as `static` members inside the class body. The merge is worth it when there are many extras, or when you want to keep the core of a class small and group its statics separately. For a few statics, `static` in the class body is plainer and usually the better choice.

```quiz
id: mwn-class-merge
question: "A `namespace Vector` is declared beside `class Vector`, exporting `zero` and `add`. Where do `zero` and `add` live?"
options:
  - text: "On the class itself as `Vector.zero` and `Vector.add`, because the namespace merges onto the class value"
    correct: true
  - "On every instance as `v.zero` and `v.add`, because the namespace adds to the class body"
  - "In a separate object that shadows the class, because a namespace always builds its own object"
  - "Nowhere, because a class and a namespace cannot share a name"
explain: "A namespace merges with a class of the same name, and its exported members become properties of the class, like `static` members. Instances are unaffected, so `v.zero` does not exist. The class body is where members for each instance go."
```

## A namespace onto a function

The same merge works on a function, which is how a plain callable gets settings or metadata without a wrapper object. Here `slug` is a function, and a merged `namespace slug` gives it a `maxLength` that the function reads from itself:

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

`slug(...)` is callable, and it carries `slug.maxLength`. The function body even reads its own merged property to limit the result. `"Hello, TypeScript World!"` is lowercased, every run of other characters becomes one `-`, and the trailing `-` is removed, which gives `hello-typescript-world`. Cutting that to 20 characters gives `hello-typescript-wor`. This is the pattern of the standard library again, where `Array` is callable and also holds `Array.isArray`, on a function of your own. As always, only exported namespace members join the value. An unexported member stays private to the namespace and never appears on `slug`.

```quiz
id: mwn-function-merge
question: "In the `slug` example, how does the function read `slug.maxLength` from inside its own body?"
options:
  - text: "The merged namespace put `maxLength` on the `slug` value, so `slug.maxLength` is a real property that the body can read"
    correct: true
  - "`maxLength` is a parameter passed to every call, because merged members become parameters"
  - "It cannot, because a function that reads its own properties is a compile error"
  - "`maxLength` is a global variable, because a namespace declares its members globally"
explain: "Merging a namespace onto the function adds `maxLength` to the `slug` value. Because `slug` is in scope inside its own body, `slug.maxLength` reads that merged property."
```

## Why these files need tsx

The class is plain JavaScript, but the namespace half needs emitted code that assigns the exported members to the shared value. Type stripping in Node emits nothing, so Node rejects a merged file the same way as any namespace, and `node file.ts` throws `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. Run merges with `tsx`, or compile with `tsc` and run the emitted `.js`. This merge is one entry in a larger table. [[declaration-merging-and-augmentation]] covers interface merging, module augmentation and the rest.

```mistakes
- **Expecting merged members on an instance.** They become properties of the class, such as `Vector.zero`, not of instances. `v.zero` fails with `TS2339`, and members for each instance come from the class body.
- **Declaring the namespace before the class or function.** The namespace adds to a value that must already exist, so it has to come after. A namespace first fails with `TS2434: A namespace declaration cannot be located prior to a class or function with which it is merged.`
- **Forgetting `export` inside the namespace.** An unexported member is private to the namespace and never joins the merged value. Only exported members merge out.
- **Running a merged file with `node file.ts`.** The namespace half needs emitted code, so type stripping rejects it. Use `tsx`, or run `tsc` and then the `.js`.
- **Reaching for a merge where `static` would do.** For a few statics, declare them `static` in the class body, which is plainer. Merge a namespace only when there are many extras or when they belong in their own block.
```

## Practice

```task
id: mwn-class-statics
title: Add statics to a class by merging
goal: |
  Work in `~/lab/namespaces/merge-class`. Write `money.ts` with a `class Money` that stores `cents: number`, set in the constructor, and has a method `dollars(): number` that returns `this.cents / 100`. Merge a `namespace Money` that exports `const free = new Money(0)` and `function fromDollars(d: number): Money`, which returns `new Money(d * 100)`. Print `Money.fromDollars(3).dollars()` and then `Money.free.dollars()`.

  One check looks for `class Money` and `namespace Money` in `money.ts`. The output of `tsx money.ts` must be exactly:

  ```
  3
  0
  ```
setup: |
  mkdir -p /home/learner/lab/namespaces/merge-class
hints:
  - 'Declare `cents: number` in the class and assign `this.cents = cents` in the constructor, as `Vector` does.'
  - 'The namespace exports `free` and `fromDollars`, which become `Money.free` and `Money.fromDollars`.'
  - 'Run it with `tsx money.ts`.'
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
title: Add a setting to a function
goal: |
  Work in `~/lab/namespaces/merge-fn`. Write `retry.ts` with a function `retry(attempt: number): boolean` that returns `attempt < retry.limit`, merged with a `namespace retry` that exports `const limit = 3`. Print `retry(2)`, `retry(3)` and `retry.limit`. Run it with `tsx`, because a namespace cannot run under `node file.ts`.

  One check looks for `namespace retry` in `retry.ts`. The output of `tsx retry.ts` must be exactly:

  ```
  true
  false
  3
  ```
setup: |
  mkdir -p /home/learner/lab/namespaces/merge-fn
hints:
  - 'The function body reads `retry.limit`, which the merged namespace supplies.'
  - 'Declare `namespace retry { export const limit = 3 }`.'
  - 'Print `retry(2)`, `retry(3)` and then `retry.limit`.'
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
