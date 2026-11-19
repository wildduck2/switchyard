---
id: declaring-and-nesting
title: "Declaring and nesting"
summary: "A namespace can hold another namespace, and you reach the inner members through the full dotted path, such as `App.Http.url`. You can write the nesting the long way with blocks inside blocks, or use the dotted short form `namespace Shapes.TwoD`, which creates the chain in one line. You can also shorten a long path where you use it with an `import X = A.B.C` alias, which names a namespace and has nothing to do with loading a module. This lesson builds nested namespaces both ways and aliases a deep path."
minutes: 24
objectives:
  - "Nest a namespace inside another and reach members through the full path"
  - "Write a nested namespace with the dotted short form `namespace A.B`"
  - "Reopen a namespace in another declaration to add members to it"
  - "Alias a deep namespace path with `import Short = A.B.C`"
  - "Tell an `import =` alias apart from an `import` that loads a module"
sources:
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "TypeScript Handbook: Namespaces, Aliases"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html#aliases
  - title: "TypeScript Handbook: Namespaces and Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "Reopening a namespace to add members is one case of declaration merging. [[declaration-merging-and-augmentation]] covers which declarations merge with which."
  - title: "TypeScript Handbook: Modules, Additional Import Syntax"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html#additional-import-syntax
    kind: reference
    note: "The `import` forms that load modules. The `import X = A.B.C` in this lesson looks similar, but it is a namespace alias that the compiler resolves and that loads nothing."
---

## Nesting the long way

A namespace is a scope, and like any scope it can contain another. Nest one namespace inside another, export the inner one so that it is visible from outside, and you reach its members through the full dotted path:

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

`App` holds two inner namespaces, `Http` and `Log`, and each is exported so that it is visible outside the outer block. You reach the function through every level, as in `App.Http.url`. Note the `export` on the inner namespaces. Drop it, and `App.Http` would not exist outside `App`, in the same way that an unexported `const` would not. The `import Http = App.Http` line is an alias, so `Http.url("example.com")` calls the same function and prints the second line. A later section returns to aliases.

## The dotted shorthand

Writing a block for every level is noisy. TypeScript lets you declare a nested namespace with a dotted name, which creates the whole chain at once. These two namespaces each sit two levels deep without a single nested block:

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

`namespace Shapes.TwoD` is a short form of `namespace Shapes { export namespace TwoD { ... } }`. The compiler creates the outer `Shapes` and exports the inner one into it. Both blocks name `Shapes` as their first part, so they add to the same `Shapes` object, which means that the second block reopens the namespace. That is why one file can declare `Shapes.TwoD` and `Shapes.ThreeD` separately, and both are reachable from the one `Shapes`. Each block adds to what the block before it built, through the `Shapes || (Shapes = {})` pattern from the last lesson. `area(2, 3)` prints `6`, and `volume(2, 3, 4)` prints `24`.

```quiz
id: dn-dotted
question: "What does `namespace Shapes.TwoD { export function area() {} }` create?"
options:
  - text: "A `Shapes` namespace with an exported `TwoD` namespace that holds `area`, because the dotted name is nesting written in one line"
    correct: true
  - "One namespace named `Shapes.TwoD`, because the dot is part of the name"
  - "Two unrelated namespaces, `Shapes` and `TwoD`, because the dot separates two declarations"
  - "A module imported from a file called `Shapes/TwoD`, because the dot works like a path"
explain: "The dotted form is a short form of nested blocks. It creates `Shapes`, exports a `TwoD` namespace into it and puts `area` inside `TwoD`. A second `Shapes.ThreeD` block reopens the same `Shapes`."
```

## Aliasing a deep path

A path such as `App.Services.Payments.Stripe.charge` is a lot to type and read. The `import Name = Path` form binds a short local name to any namespace or namespace member, so you can shorten the path where you use it:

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

`import Pay = App.Services.Payments` makes `Pay` a local alias for that inner namespace, so `Pay.charge(500)` means `App.Services.Payments.charge(500)`. The alias is a second name for something already in the program, not a request to load anything. When you use it as a value, the emitted JavaScript holds only `var Pay = App.Services.Payments`. Despite the `import` keyword, this has nothing to do with an ES module `import`. There is no file, no path string and no runtime fetch. Aliasing a namespace path is the one place where the `import =` form is still useful. [[typing-an-untyped-library]] showed a different form, `import x = require()`, which is about CommonJS and fails with `TS1202` under the default ES module format.

```quiz
id: dn-alias
question: "What is `import Pay = App.Services.Payments`?"
options:
  - text: "An alias that binds the local name `Pay` to that namespace, because `import =` with a dotted path loads nothing"
    correct: true
  - "An ES module import that fetches a file named `App/Services/Payments`, because the dots work like a path"
  - "A runtime copy of the namespace into a new object, because `=` copies values"
  - "A type-only import that is erased and cannot be used as a value, because aliases hold only types"
explain: "`import Name = Path` is a namespace alias. It binds a short name to an existing namespace or member. No module is loaded, and despite the keyword, it is unrelated to an ES module `import`."
```

```mistakes
- **Forgetting `export` on an inner namespace.** An unexported nested namespace is private to its parent, so `App.Http` would not exist outside `App`. Export every level that you need to reach from outside.
- **Reading `namespace A.B` as one dotted name.** It is nested namespaces, `A` holding `B`, not a namespace whose name contains a dot. You reach `B` as `A.B`.
- **Thinking that `import X = A.B` loads something.** It is an alias for a path already in your program. It fetches no file and emits at most a plain variable assignment.
- **Expecting two `namespace Shapes` blocks to clash.** They merge into one `Shapes`. Reopening is deliberate, and a clash happens only when two blocks export the same member name.
```

## Practice

```task
id: dn-nest-and-reach
title: Nest and reach a member
goal: |
  Work in `~/lab/namespaces/geo`. Write `geo.ts` with a namespace `Geo` that contains an exported inner namespace `Metric`, which exports `function km(meters: number): number` that returns `meters / 1000`. Print `Geo.Metric.km(2500)`.

  One check looks for `namespace Geo` and `namespace Metric` in `geo.ts`. The output of `tsx geo.ts` must be exactly:

  ```
  2.5
  ```
setup: |
  mkdir -p /home/learner/lab/namespaces/geo
hints:
  - 'Nest `export namespace Metric { ... }` inside `namespace Geo { ... }`.'
  - 'Export `km` inside `Metric`.'
  - 'Print `Geo.Metric.km(2500)` and run it with `tsx geo.ts`.'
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
  Work in `~/lab/namespaces/geo`. Write `alias.ts` with a namespace `Geo` that holds an exported inner namespace `Imperial`, which exports `function miles(km: number): number` that returns `km * 0.621`. Use `import Imp = Geo.Imperial` to alias the inner namespace, and print `Imp.miles(10)`.

  One check looks for `import Imp = Geo.Imperial` in `alias.ts`. The output of `tsx alias.ts` must be exactly:

  ```
  6.21
  ```
setup: |
  mkdir -p /home/learner/lab/namespaces/geo
hints:
  - 'Build `namespace Geo { export namespace Imperial { export function miles(km: number): number { return km * 0.621 } } }`.'
  - 'Alias with `import Imp = Geo.Imperial`.'
  - 'Call `Imp.miles(10)` and run it with `tsx alias.ts`.'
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
