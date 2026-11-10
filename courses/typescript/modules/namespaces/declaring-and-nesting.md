---
id: declaring-and-nesting
title: "Declaring and nesting"
summary: "Namespaces nest: a namespace can hold another, and you reach the inner members through the full dotted path — `App.Http.url`. You can write the nesting the long way with blocks inside blocks, or use the dotted shorthand `namespace Shapes.TwoD` that creates the chain in one line, and you can shorten a long path at the point of use with the `import X = A.B.C` alias, which is namespace aliasing and has nothing to do with loading a module. This lesson builds nested namespaces both ways and aliases a deep path."
minutes: 24
objectives:
  - "Nest a namespace inside another and reach members through the full path"
  - "Write a nested namespace with the dotted shorthand `namespace A.B`"
  - "Reopen a namespace across declarations to add members to it"
  - "Alias a deep namespace path with `import Short = A.B.C`"
  - "Distinguish namespace-aliasing `import =` from module-loading `import`"
sources:
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "TypeScript Handbook: Namespaces — Aliases"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html#aliases
  - title: "TypeScript Handbook: Namespaces and Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "Reopening a namespace to add members is one case of declaration merging. The broader rules — which declarations merge with which — are in the declaration-merging-and-augmentation module."
  - title: "TypeScript Handbook: Modules — Import"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html#additional-import-syntax
    kind: reference
    note: "Where the module `import` forms live. The `import X = A.B.C` in this lesson looks similar but is a namespace alias, resolved at compile time, that loads nothing."
---

## Nesting the long way

A namespace is a scope, and like any scope it can contain another. Nest one namespace inside another, `export` the inner one so it is visible from outside, and you reach its members through the full dotted path:

```console runnable
$ mkdir -p ~/lab/namespaces/nesting

$ cd ~/lab/namespaces/nesting

$ cat > nested.ts <<'EOF'
namespace App {
  export namespace Http {
    export const defaultPort = 8080
    export function url(host: string): string {
      return `http://${host}:${defaultPort}`
    }
  }
  export namespace Log {
    export function line(msg: string): string {
      return `[app] ${msg}`
    }
  }
}

import Http = App.Http
console.log(App.Http.url("localhost"))
console.log(Http.url("example.com"))
console.log(App.Log.line("ready"))
EOF

$ tsx nested.ts
http://localhost:8080
http://example.com:8080
[app] ready
```

`App` holds two inner namespaces, `Http` and `Log`, each `export`ed so they escape the outer block. You reach the leaf through every level: `App.Http.url`. Note the `export` on the inner namespaces — drop it and `App.Http` would not exist outside `App`, exactly as an unexported `const` would not. The `import Http = App.Http` line is an alias; the next section returns to it.

## The dotted shorthand

Writing a block for every level is noisy. TypeScript lets you declare a nested namespace with a **dotted name**, which creates the whole chain at once. These two namespaces each sit two levels deep without a single nested block:

```console runnable
$ cat > dotted.ts <<'EOF'
namespace Shapes.TwoD {
  export function area(w: number, h: number): number {
    return w * h
  }
}
namespace Shapes.ThreeD {
  export function volume(w: number, h: number, d: number): number {
    return w * h * d
  }
}
console.log(Shapes.TwoD.area(2, 3))
console.log(Shapes.ThreeD.volume(2, 3, 4))
EOF

$ tsx dotted.ts
6
24
```

`namespace Shapes.TwoD` is shorthand for `namespace Shapes { export namespace TwoD { ... } }` — the outer `Shapes` is created and the inner one is exported into it automatically. Both blocks name `Shapes` as their first segment, so they contribute to the **same** `Shapes` object: this is a namespace being reopened. That is why one file can declare `Shapes.TwoD` and `Shapes.ThreeD` separately and both end up reachable from the one `Shapes` — each block adds to what the previous one built, the same merging you saw in the emitted `|| ( = {})` pattern.

```quiz
id: dn-dotted
question: "What does `namespace Shapes.TwoD { export function area() {} }` create?"
options:
  - text: "A `Shapes` namespace containing an exported `TwoD` namespace that holds `area` — the nesting written in one line"
    correct: true
  - "A single namespace literally named `Shapes.TwoD` with a dot in its name"
  - "Two unrelated namespaces, `Shapes` and `TwoD`"
  - "A module imported from a file called `Shapes/TwoD`"
explain: "The dotted form is shorthand for nested blocks: it creates `Shapes`, exports a `TwoD` namespace into it, and puts `area` inside `TwoD`. A second `Shapes.ThreeD` block reopens the same `Shapes`."
```

## Aliasing a deep path

A path like `App.Services.Payments.Stripe.charge` is a lot to type and read. The `import Name = Path` form binds a short local name to any namespace or namespace member, so you can abbreviate the path at the point of use:

```console runnable
$ cat > alias.ts <<'EOF'
namespace App {
  export namespace Services {
    export namespace Payments {
      export function charge(cents: number): string {
        return `charged ${cents}`
      }
    }
  }
}

import Pay = App.Services.Payments
console.log(Pay.charge(500))
EOF

$ tsx alias.ts
charged 500
```

`import Pay = App.Services.Payments` makes `Pay` a local alias for that inner namespace, so `Pay.charge(500)` means `App.Services.Payments.charge(500)`. The alias is resolved entirely at compile time — it is a second name for something already in the program, not a request to load anything. Despite the `import` keyword, this has nothing to do with ES-module `import`: there is no file, no path string, no runtime fetch. It is the one place the `import =` form still earns its keep, aliasing a namespace path. (You met a different `import x = require()` in [[typing-an-untyped-library]]; that one is about CommonJS interop, and modern code avoids it.)

```quiz
id: dn-alias
question: "What is `import Pay = App.Services.Payments`?"
options:
  - text: "A compile-time alias binding the local name `Pay` to that namespace — it loads nothing"
    correct: true
  - "An ES-module import that fetches a file named `App/Services/Payments`"
  - "A runtime assignment copying the namespace into a new object"
  - "A type-only import that is erased and unusable as a value"
explain: "`import Name = Path` is namespace aliasing. It binds a short name to an existing namespace or member, resolved when the compiler runs. No module is loaded; despite the keyword, it is unrelated to ES-module `import`."
```

```mistakes
- **Forgetting `export` on an inner namespace.** An unexported nested namespace is private to its parent, so `App.Http` would not exist outside `App`. Export every level you need to reach from outside.
- **Reading `namespace A.B` as one dotted name.** It is nested namespaces — `A` containing `B` — not a namespace whose name contains a dot. You reach `B` as `A.B`.
- **Thinking `import X = A.B` loads something.** It is a compile-time alias for a path already in your program. It fetches no file and emits (at most) a trivial variable assignment.
- **Expecting two `namespace Shapes` blocks to clash.** They merge into one `Shapes`. Reopening is deliberate; collisions only happen when two blocks export the *same member name*.
```

## Practice

```task
id: dn-nest-and-reach
title: Nest and reach a member
goal: |
  Work in `~/lab/namespaces/geo`. Write `geo.ts` with a namespace `Geo` that contains an exported inner namespace `Metric`, which exports `function km(meters: number): number` returning `meters / 1000`. Call it as `Geo.Metric.km(2500)` and print:

  ```
  2.5
  ```

  Run it with `tsx`.
setup: |
  mkdir -p /home/learner/lab/namespaces/geo
hints:
  - 'Nest `export namespace Metric { ... }` inside `namespace Geo { ... }`.'
  - 'Export `km` inside `Metric`.'
  - 'Print `Geo.Metric.km(2500)` and run with `tsx geo.ts`.'
checks:
  - name: The nested member computes through the full path
    run: cd /home/learner/lab/namespaces/geo && tsx geo.ts
    expect: "2.5"
  - name: Metric is nested inside Geo
    run: cd /home/learner/lab/namespaces/geo && grep -q 'namespace Metric' geo.ts && grep -q 'namespace Geo' geo.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/geo
  cat > geo.ts <<'EOF'
  namespace Geo {
    export namespace Metric {
      export function km(meters: number): number {
        return meters / 1000
      }
    }
  }
  console.log(Geo.Metric.km(2500))
  EOF
  tsx geo.ts
```

```task
id: dn-alias-a-path
title: Shorten a path with an alias
goal: |
  Still in `~/lab/namespaces/geo`, write `alias.ts` with a namespace `Geo` holding an exported inner `Imperial` that exports `function miles(km: number): number` returning `km * 0.621`. Use `import Imp = Geo.Imperial` to alias the inner namespace, then call `Imp.miles(10)` and print:

  ```
  6.21
  ```

  Use the alias — the file must contain `import Imp = Geo.Imperial`.
setup: |
  mkdir -p /home/learner/lab/namespaces/geo
hints:
  - 'Build `namespace Geo { export namespace Imperial { export function miles(km: number): number { return km * 0.621 } } }`.'
  - 'Alias with `import Imp = Geo.Imperial`.'
  - 'Call `Imp.miles(10)` and run with `tsx alias.ts`.'
checks:
  - name: The alias reaches the nested function
    run: cd /home/learner/lab/namespaces/geo && tsx alias.ts
    expect: "6.21"
  - name: It uses the import-equals alias
    run: cd /home/learner/lab/namespaces/geo && grep -q 'import Imp = Geo.Imperial' alias.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/geo
  cat > alias.ts <<'EOF'
  namespace Geo {
    export namespace Imperial {
      export function miles(km: number): number {
        return km * 0.621
      }
    }
  }
  import Imp = Geo.Imperial
  console.log(Imp.miles(10))
  EOF
  tsx alias.ts
```
