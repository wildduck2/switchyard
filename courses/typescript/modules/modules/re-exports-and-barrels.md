---
id: re-exports-and-barrels
title: "Re-exports and barrels"
summary: "A re-export forwards another module's exports without importing them for local use, as in `export { x } from \"./x\"`. An index file that only re-exports a folder's modules is called a barrel, and it gives consumers a single entry point. This lesson writes the re-export forms, builds a barrel over a small folder and shows its cost. Importing one name through a barrel runs the top-level code of every module the barrel touches."
minutes: 25
objectives:
  - "Forward another module's export with `export { name } from \"./file\"`"
  - "Re-export everything from a file with `export * from \"./file\"`"
  - "Rename an export as you forward it with `export { name as alias } from`"
  - "Build a barrel, an index file that re-exports a folder"
  - "Explain the cost of a barrel: every re-exported module's top-level code runs"
sources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "MDN: export (re-exporting and aggregating)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/export
resources:
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "The aggregating-modules section shows the same `export ... from` forms at runtime. The guide also explains that a module runs only once, however many files import it."
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The reference for export and re-export syntax, including the type-only re-exports covered in the type-only-imports lesson."
---

## Forwarding an export

Sometimes a module's job is to pass another module's exports along instead of using them. That is a *re-export*. It reads like an import with `export` in front, and it creates no local binding:

```console runnable
$ mkdir -p ~/lab/modules/reexport

$ cd ~/lab/modules/reexport

$ cat > celsius.ts <<'EOF'
export function toFahrenheit(c: number): number {
  return c * 9 / 5 + 32
}
EOF

$ cat > units.ts <<'EOF'
export { toFahrenheit } from "./celsius"
EOF
```

`units.ts` now exports `toFahrenheit` without importing it for its own use. The binding is forwarded straight through, and a consumer imports it from `units.ts` as if it were defined there:

```console runnable
$ cat > main.ts <<'EOF'
import { toFahrenheit } from "./units"
console.log(toFahrenheit(100))
EOF

$ tsx main.ts
212
```

The caller does not know that the function lives in `celsius.ts`. That indirection is what a re-export is for. `units.ts` stays the stable public face, and the real implementation can move around behind it.

## The other forms

You have seen the first form, which names each export it forwards. The second forwards everything a file exports with a star:

```console runnable
$ cat > kelvin.ts <<'EOF'
export function toKelvin(c: number): number {
  return c + 273.15
}
EOF

$ cat > units2.ts <<'EOF'
export { toFahrenheit } from "./celsius"
export * from "./kelvin"
EOF

$ cat > main2.ts <<'EOF'
import { toFahrenheit, toKelvin } from "./units2"
console.log(toFahrenheit(0))
console.log(toKelvin(0))
EOF

$ tsx main2.ts
32
273.15
```

`export * from "./kelvin"` forwards every named export of `kelvin.ts` without listing them. It is convenient, but it hands on whatever that file exports, including names added later. The third form renames as it forwards, with `as`:

```console runnable
$ cat > units3.ts <<'EOF'
export { toFahrenheit as cToF } from "./celsius"
EOF

$ cat > main3.ts <<'EOF'
import { cToF } from "./units3"
console.log(cToF(37))
EOF

$ tsx main3.ts
98.6
```

The fourth form, `export * as`, forwards a whole module as one namespace object. It is the re-export version of `import * as`:

```console runnable
$ cat > units4.ts <<'EOF'
export * as kelvin from "./kelvin"
EOF

$ cat > main4.ts <<'EOF'
import { kelvin } from "./units4"
console.log(kelvin.toKelvin(100))
EOF

$ tsx main4.ts
373.15
```

`export *` forwards only named exports and leaves the default out. A default has to be forwarded by name, as `export { default } from "./file"` or `export { default as something } from "./file"`.

```quiz
id: rb-reexport-star
question: "What does `export * from \"./shapes\"` forward?"
options:
  - text: "Every named export of `./shapes`, but not its default export"
    correct: true
  - "Every export of `./shapes`, the default included"
  - "Only the default export of `./shapes`"
  - "Nothing until a consumer imports a name from it"
explain: "`export *` re-exports all named bindings and skips the default. To pass a default along, you name it, as in `export { default as Name } from \"./shapes\"`."
```

## A barrel

A *barrel* is a module whose only job is re-exporting, usually an `index.ts` that gathers a folder's modules into one import point. Build one over a small `shapes` folder:

```console runnable
$ mkdir -p ~/lab/modules/barrel/shapes

$ cd ~/lab/modules/barrel

$ cat > shapes/circle.ts <<'EOF'
export function circleArea(r: number): number {
  return 3.14159 * r * r
}
EOF

$ cat > shapes/square.ts <<'EOF'
export function squareArea(side: number): number {
  return side * side
}
EOF

$ cat > shapes/index.ts <<'EOF'
export * from "./circle"
export { squareArea } from "./square"
EOF
```

Now a consumer imports both functions from the folder's `index.ts` in a single line, without knowing which file each one lives in:

```console runnable
$ cat > app.ts <<'EOF'
import { circleArea, squareArea } from "./shapes/index"
console.log(circleArea(2))
console.log(squareArea(3))
EOF

$ tsx app.ts
12.56636
9
```

That single import is why barrels are so common. A package exposes `import { ... } from "my-lib"` instead of making you reach into its internal file layout. The barrel is the public API, and the files behind it are free to change.

## The cost of a barrel

A barrel has a cost. A module's top-level code runs once, the first time the module is loaded, and loading a barrel loads everything it re-exports, whether you use it or not. To watch it happen, write two modules that announce themselves when loaded, a barrel over both and a consumer that imports only one:

```console runnable
$ mkdir -p ~/lab/modules/cost

$ cd ~/lab/modules/cost

$ cat > a.ts <<'EOF'
console.log("module a loaded")
export const a = 1
EOF

$ cat > b.ts <<'EOF'
console.log("module b loaded")
export const b = 2
EOF

$ cat > index.ts <<'EOF'
export * from "./a"
export * from "./b"
EOF

$ cat > only-a.ts <<'EOF'
import { a } from "./index"
console.log("I only wanted a:", a)
EOF

$ tsx only-a.ts
module a loaded
module b loaded
I only wanted a: 1
```

`only-a.ts` asked for `a` and used it, yet both `module a loaded` and `module b loaded` printed. Importing through the barrel ran `b.ts` too, because the barrel re-exports it and a module's dependencies all run before the module itself. In a real project, a barrel over a large folder can load dozens of modules, and everything they import, to satisfy one small import. That slows startup. A bundler can leave the unused modules out only when it can tell they have no side effects, and `b.ts` has one, its `console.log`. When this hurts in your own code, import from the specific file (`./a`) instead of the barrel, and keep barrels shallow. A barrel gives you a clean public surface, and the price is eager loading.

`only-a.ts` logs `a` for a reason. Import `a` and never use it, and nothing loads at all:

```console runnable
$ cat > unused.ts <<'EOF'
import { a } from "./index"
console.log("a is never read")
EOF

$ tsx unused.ts
a is never read
```

Neither module announced itself. TypeScript drops an import whose names are never used as values, because those names might be types, and `tsx` does the same. An import you never use therefore loads nothing, side effects included. The type-only-imports lesson covers this rule and the `verbatimModuleSyntax` setting, which keeps every import that is not marked `type`.

```quiz
id: rb-barrel-cost
question: "A consumer imports one function from a barrel that re-exports twenty modules. What runs?"
options:
  - text: "Every one of the twenty modules' top-level code, because loading the barrel loads all it re-exports"
    correct: true
  - "Only the module that defines the imported function, because the rest go unused"
  - "Nothing, until the function is first called"
  - "The barrel's own code, but none of the re-exported modules"
explain: "Loading the barrel runs the top-level code of all twenty modules once, used or not. That eager loading is the hidden cost of a barrel, and importing from the specific file avoids it."
```

```mistakes
- **Assuming a barrel import is free.** Importing one name from a barrel can load its whole re-exported tree. When startup is slow or a bundle is too large, look for a deep barrel.
- **Expecting `export *` to carry the default.** It forwards named exports only. A default needs `export { default as Name } from "./file"`.
- **Re-exporting a name two files both define.** `export *` from two modules that each export `area` makes the name ambiguous, and `tsc` reports `TS2308` at the barrel. Add an explicit `export { area } from "./circle"` to pick one, or rename one with `as`.
- **Reaching past a package's barrel into its private files.** If a package offers a barrel, import from it. Its internal paths can move in any release and break your import without notice.
```

## Practice

```task
id: rb-build-barrel
title: Build a barrel over a folder
goal: |
  Work in `~/lab/modules/mathkit`. Create an `ops` folder with two files:

  - `ops/add.ts` exporting `add(a: number, b: number): number`
  - `ops/mul.ts` exporting `mul(a: number, b: number): number`

  Then write an `ops/index.ts` barrel that re-exports both with `export * from`. Finally, write `use.ts`, which imports both from the barrel (`"./ops/index"`) and prints:

  ```
  7
  12
  ```

  by calling `add(3, 4)` and then `mul(3, 4)`.
setup: |
  mkdir -p /home/learner/lab/modules/mathkit/ops
hints:
  - 'Each op file is one `export function`.'
  - 'The barrel is two lines: `export * from "./add"` and `export * from "./mul"`.'
  - 'Import from `"./ops/index"`, not from the individual files.'
checks:
  - name: It prints both results through the barrel
    run: cd /home/learner/lab/modules/mathkit && tsx use.ts
    expect: |
      7
      12
  - name: The barrel re-exports both op files
    run: cd /home/learner/lab/modules/mathkit && grep -q 'export \* from "./add"' ops/index.ts && grep -q 'export \* from "./mul"' ops/index.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/mathkit
  cat > ops/add.ts <<'EOF'
  export function add(a: number, b: number): number {
    return a + b
  }
  EOF
  cat > ops/mul.ts <<'EOF'
  export function mul(a: number, b: number): number {
    return a * b
  }
  EOF
  cat > ops/index.ts <<'EOF'
  export * from "./add"
  export * from "./mul"
  EOF
  cat > use.ts <<'EOF'
  import { add, mul } from "./ops/index"
  console.log(add(3, 4))
  console.log(mul(3, 4))
  EOF
  tsx use.ts
```

```task
id: rb-see-the-cost
title: Watch a barrel load an unused module
goal: |
  Work in `~/lab/modules/eager`. Create four files:

  - `x.ts`, which logs `x ready` and exports `const x = 1`
  - `y.ts`, which logs `y ready` and exports `const y = 2`
  - `index.ts`, a barrel that re-exports both
  - `pick.ts`, which imports only `x` from the barrel and prints `got x: 1`

  Running `pick.ts` must print all three lines in this order, which shows that `y.ts` loaded even though you only used `x`:

  ```
  x ready
  y ready
  got x: 1
  ```
setup: |
  mkdir -p /home/learner/lab/modules/eager
hints:
  - 'Put a `console.log("x ready")` at the top level of `x.ts`, before the export.'
  - 'The barrel re-exports both with `export * from`.'
  - '`pick.ts` imports `{ x }` from `"./index"` and logs `"got x:", x`. Use the value, because an import you never use is dropped.'
checks:
  - name: Importing only x still loads y through the barrel
    run: cd /home/learner/lab/modules/eager && tsx pick.ts
    expect: |
      x ready
      y ready
      got x: 1
solution: |
  cd ~/lab/modules/eager
  cat > x.ts <<'EOF'
  console.log("x ready")
  export const x = 1
  EOF
  cat > y.ts <<'EOF'
  console.log("y ready")
  export const y = 2
  EOF
  cat > index.ts <<'EOF'
  export * from "./x"
  export * from "./y"
  EOF
  cat > pick.ts <<'EOF'
  import { x } from "./index"
  console.log("got x:", x)
  EOF
  tsx pick.ts
```
