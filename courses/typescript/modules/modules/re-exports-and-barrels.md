---
id: re-exports-and-barrels
title: "Re-exports and barrels"
summary: "A re-export lets one module forward another module's exports without importing them for its own use — `export { x } from \"./x\"` — and an index file that does nothing but re-export a folder's modules is called a barrel, the single entry point a consumer imports from. This lesson writes the three re-export forms, builds a barrel over a small folder, and then shows the cost that makes barrels a mixed blessing: importing one name through a barrel runs the top-level code of every module the barrel touches."
minutes: 25
objectives:
  - "Forward another module's export with `export { name } from \"./file\"`"
  - "Re-export everything from a file with `export * from \"./file\"`"
  - "Rename an export as you forward it with `export { name as alias } from`"
  - "Build a barrel: an index file that re-exports a folder"
  - "Explain the cost of a barrel — every re-exported module's top-level code runs"
sources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "MDN: export — re-exporting and aggregating"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/export
resources:
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "The aggregating-modules section shows the same `export ... from` forms at runtime, and explains why a module's top-level code runs once when it is first loaded — the fact behind a barrel's cost."
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The precise reference for export and re-export syntax, including the type-only re-export forms this lesson's type-only sibling returns to."
---

## Forwarding an export

Sometimes a module's job is not to *use* another module but to pass its exports along. That is a **re-export**, and it reads like an import with `export` in front and no local binding:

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

`units.ts` now exports `toFahrenheit` even though it never imported it for its own use — the binding is forwarded straight through. A consumer imports it from `units.ts` as if it had been defined there:

```console runnable
$ cat > main.ts <<'EOF'
import { toFahrenheit } from "./units"
console.log(toFahrenheit(100))
EOF

$ tsx main.ts
212
```

The caller has no idea the function really lives in `celsius.ts`. That indirection is the whole point: `units.ts` is a stable public face, free to move the real implementation around behind it.

## The three forms

Re-export comes in three shapes. You have seen the first. The second forwards *everything* a file exports with a star:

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

`export * from "./kelvin"` forwards every named export of `kelvin.ts` without listing them — convenient, but it hands on whatever that file exports, including names added later. The third form **renames** as it forwards, with `as`:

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

One caveat on the star form: `export *` forwards only *named* exports, never the default. A default has to be forwarded by name — `export { default } from "./file"`, or `export { default as something } from "./file"` — because `export *` deliberately leaves it out.

```quiz
id: rb-reexport-star
question: "What does `export * from \"./shapes\"` forward?"
options:
  - text: "Every named export of `./shapes`, but not its default export"
    correct: true
  - "Every export including the default"
  - "Only the default export"
  - "Nothing until a consumer imports a specific name"
explain: "`export *` re-exports all named bindings and skips the default. To pass a default along you name it: `export { default as Name } from \"./shapes\"`."
```

## A barrel

A **barrel** is a module whose only job is re-exporting — an `index.ts` that gathers a folder's modules into one import point. Build one over a small `shapes` folder:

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

Now a consumer imports both functions from the folder — really from its `index.ts` — in a single line, without knowing or caring which file each one lives in:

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

That one tidy import is why barrels are everywhere: a package exposes `import { ... } from "my-lib"` instead of making you reach into its internal file layout. The barrel is the public API; the files behind it are free to change.

## The cost of a barrel

A barrel is not free. A module's top-level code runs once, the first time the module is loaded — and loading a barrel loads *everything it re-exports*, whether or not you use it. Watch it happen. Two modules that announce themselves when loaded, a barrel over both, and a consumer that imports only one:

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

`only-a.ts` asked for `a` and *used* it, yet **both** `module a loaded` and `module b loaded` printed. Importing through the barrel ran `b.ts` too, because the barrel re-exports it and the runtime has to execute the barrel's whole chain to build it. In a real project a barrel over a large folder can pull dozens of modules — and their imports — into memory to satisfy one small import, slowing startup and defeating a bundler's attempt to drop unused code. The fix when it bites is to import from the specific file (`./a`) rather than the barrel, and to keep barrels shallow. Barrels buy a clean public surface; the bill is eager loading.

(One honest footnote: a bundler like the `tsx` runner can sometimes *tree-shake* — drop a re-exported module it can prove is unused and side-effect-free. That is why the example above uses `a` rather than importing it and ignoring it; an import you never touch may be optimized away entirely, side effects and all. Node's own module loader does no such thing, so the eager cost is the safe assumption.)

```quiz
id: rb-barrel-cost
question: "A consumer imports one function from a barrel that re-exports twenty modules. What runs?"
options:
  - text: "Every one of the twenty modules' top-level code, because loading the barrel loads all it re-exports"
    correct: true
  - "Only the module that defines the imported function"
  - "Nothing until the function is actually called"
  - "The barrel's own code, but none of the re-exported modules"
explain: "A barrel forwards all twenty, so building it executes all twenty modules' top-level code once, used or not. That eager loading is the barrel's hidden cost; importing from the specific file avoids it."
```

```mistakes
- **Assuming a barrel import is free.** Importing one name from a barrel can load its entire re-exported tree. When startup is slow or a bundle is fat, suspect a deep barrel first.
- **Expecting `export *` to carry the default.** It forwards named exports only. A default needs `export { default as Name } from \"./file\"`.
- **Re-exporting a name two files both define.** `export *` from two modules that each export `area` is an ambiguity error at the barrel. Re-export by name, or rename with `as`.
- **Reaching past the barrel into private files.** If a package offers a barrel, import from it, not from its internal paths — those are free to move and may break without notice.
```

## Practice

```task
id: rb-build-barrel
title: Build a barrel over a folder
goal: |
  Work in `~/lab/modules/mathkit`. Create a `ops` folder with two files:

  - `ops/add.ts` exporting `add(a: number, b: number): number`
  - `ops/mul.ts` exporting `mul(a: number, b: number): number`

  Then an `ops/index.ts` barrel that re-exports both with `export * from`. Finally `use.ts` that imports both **from the barrel** (`"./ops/index"`) and prints:

  ```
  7
  12
  ```

  by calling `add(3, 4)` then `mul(3, 4)`.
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
  Work in `~/lab/modules/eager`. Create two modules that each log when loaded — `x.ts` logging `x ready` and exporting `const x = 1`, and `y.ts` logging `y ready` and exporting `const y = 2` — a barrel `index.ts` re-exporting both, and `pick.ts` that imports only `x` from the barrel and prints `got x: 1`.

  Running `pick.ts` must print all three lines, in this order, proving `y.ts` loaded even though you only ever used `x`:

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
  - '`pick.ts` imports `{ x }` from `"./index"` and logs `"got x:", x` — use the value you import so it is not dropped.'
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
