---
id: the-types-packages
title: "The @types packages"
summary: "A JavaScript dependency that ships no declarations compiles to `TS7016` the moment you import it, because the compiler has no `.d.ts` to read. The community answer is DefinitelyTyped: thousands of hand-written type packages published under the `@types` scope, so `npm i -D @types/lodash` drops a declaration file next to the library and the import type-checks. This lesson triggers the real `TS7016`, reads the hint the compiler prints, fixes a local module with a colocated declaration file, and explains where `@types` packages come from and when one exists."
minutes: 24
objectives:
  - "Recognize the `TS7016` an untyped import raises and read its hint"
  - "Know that `@types/*` packages come from the DefinitelyTyped repository"
  - "Install a community declaration package with `npm i -D @types/<name>`"
  - "Resolve a local untyped module with a colocated `.d.ts` file"
  - "Decide whether a package needs `@types` at all by checking for bundled types"
sources:
  - title: "TypeScript Handbook: Type Declarations"
    url: https://www.typescriptlang.org/docs/handbook/2/type-declarations.html
  - title: "TypeScript Handbook: Consumption of declaration files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/consumption.html
  - title: "DefinitelyTyped repository"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped
resources:
  - title: "TypeScript: Type Search"
    url: https://www.typescriptlang.org/dt/search
    kind: docs
    note: "Search box for the `@types` registry. Type a package name and it tells you whether a community declaration package exists and the exact install command."
  - title: "TypeScript Handbook: Modules — Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "How the compiler resolves a module specifier to a file, and where it looks for a declaration — the mechanism behind `TS7016` and behind `@types` resolution."
---

## The error an untyped import raises

Most of the npm registry is plain JavaScript. When you import a package that ships no declaration file, the compiler has nothing to read for its shape — so under the default `noImplicitAny`, it refuses rather than silently typing the import as `any`.

Set up a tiny local example of exactly that shape: a `.js` module with no types, imported from a `.ts` file.

```console runnable
$ mkdir -p ~/lab/typing-an-untyped-library/types-packages

$ cd ~/lab/typing-an-untyped-library/types-packages

$ cat > money.js <<'EOF'
module.exports = {
  format: function (cents) {
    return "$" + (cents / 100).toFixed(2)
  }
}
EOF

$ cat > app.ts <<'EOF'
import money from "./money"

console.log(money.format(1999))
EOF
```

`money.js` is ordinary JavaScript — a `module.exports` object with one function, no type information anywhere. Now compile `app.ts`:

```console
$ tsc --noEmit app.ts
app.ts(1,19): error TS7016: Could not find a declaration file for module './money'. '/home/learner/lab/typing-an-untyped-library/types-packages/money.js' implicitly has an 'any' type.
```

`TS7016` is the untyped-dependency error. The compiler found `money.js` at runtime-resolution time, but it has no `.d.ts` beside it, so the compiler cannot know what `money.format` is. The import would be `any`, and `noImplicitAny` makes that a hard error instead of a quiet one. Every untyped dependency you ever add produces this same error.

## The fix: a declaration beside the file

The error names the cure: give the module a declaration file. For a local module, that means a `.d.ts` with the *same base name*, sitting right next to the `.js`. The compiler resolves `money.d.ts` as the types for `money.js` automatically:

```console runnable
$ cat > money.d.ts <<'EOF'
declare namespace money {
  function format(cents: number): string
}

export = money
EOF

$ tsc --noEmit app.ts

$ echo "exit $?"
exit 0
```

`tsc` is silent and exits 0. The `.d.ts` describes `money`'s shape — a `format` that takes a `number` and returns a `string` — and `export =` matches the CommonJS `module.exports` the `.js` uses (the full `export =` story comes in a later lesson of this module). With the declaration in place, `money.format(1999)` type-checks, and the file runs:

```console runnable
$ tsx app.ts
$19.99
```

The declaration changed nothing at runtime — `money.js` is byte-for-byte the same JavaScript. All the `.d.ts` did was tell the compiler the shape it could not otherwise see. That is the whole job of a declaration file, and the rest of this module is about writing them well.

```quiz
id: tp-ts7016
question: "You `import` a plain-JavaScript package that ships no types, and the compiler reports `TS7016`. What is it telling you?"
options:
  - text: "It found the module's code but no declaration file, so under `noImplicitAny` it will not silently type the import as `any`"
    correct: true
  - "The package is not installed — run `npm install` again"
  - "The module has a syntax error in its JavaScript"
  - "The import path is spelled wrong"
explain: "`TS7016` means resolution succeeded but there is no `.d.ts` describing the module. The default `noImplicitAny` turns the would-be `any` import into an error. The fix is to supply types — a community `@types` package or a local declaration file."
```

## Where @types packages come from

For a published package, you rarely write the declaration yourself. The community maintains **DefinitelyTyped** — a single enormous GitHub repository of hand-written `.d.ts` files for thousands of untyped libraries. Everything in it is published to npm under the `@types` scope, so the types for `lodash` live in the package `@types/lodash`, the types for `express` in `@types/express`, and so on.

When `TS7016` names a *bare* package rather than a relative path, the compiler even prints the install command to try. Import an untyped package `leftpad` and you get:

```text
app.ts(1,19): error TS7016: Could not find a declaration file for module 'leftpad'. '/home/learner/lab/.../node_modules/leftpad/index.js' implicitly has an 'any' type.
  Try `npm i --save-dev @types/leftpad` if it exists or add a new declaration (.d.ts) file containing `declare module 'leftpad';`
```

So the workflow for an untyped dependency is almost always one line:

```text
$ npm i --save-dev @types/leftpad
```

The `@types` package installs into `node_modules/@types/leftpad`, and the compiler finds it there with no further configuration — `@types` is a resolution root it checks by default. The types are a *dev* dependency (`-D` / `--save-dev`): they are erased at build time and never ship in your output, so they do not belong in regular `dependencies`.

Before writing a declaration by hand, always check whether one already exists. The Type Search box on the TypeScript site queries the `@types` registry directly, and your editor will often suggest the install for you.

```quiz
id: tp-definitelytyped
question: "What is the relationship between DefinitelyTyped and the `@types` scope on npm?"
options:
  - text: "DefinitelyTyped is the GitHub repo of community declaration files; its contents are published to npm under `@types/*`"
    correct: true
  - "`@types` packages are written by each library's own author and published from their repo"
  - "They are unrelated; `@types` is a TypeScript-internal registry"
  - "DefinitelyTyped is a paid service for generating types"
explain: "DefinitelyTyped is one large open-source repository of hand-maintained `.d.ts` files. A bot publishes each package in it to npm under `@types/<name>`, which is why `npm i -D @types/lodash` works and the compiler finds the result automatically."
```

## When you do not need @types at all

Many modern packages ship their own declarations, and then `@types` is not just unnecessary — installing it would be wrong. A package bundles its types when its `package.json` has a `"types"` (or `"typings"`) field pointing at a `.d.ts`, or when a `.d.ts` sits beside its entry file. TypeScript libraries almost always do this; so do many newer JavaScript ones.

The order to check, before reaching for a hand-written declaration:

1. **Does the package ship types?** If importing it type-checks with no error, it does — you are done.
2. **Does `@types/<name>` exist?** If the import raises `TS7016`, try the install the error suggests.
3. **Neither?** Write a local declaration yourself — the next lesson — or, for a package you control, ship the types upstream, both covered later in this module.

Installing `@types/<name>` for a package that *already* bundles its own types gives you two competing declarations and confusing errors. Check first; most of the time the type search tells you in seconds which of the three cases you are in.

```mistakes
- **Adding `@types/<name>` to `dependencies` instead of `devDependencies`.** Declarations are compile-time only and erased from your build. In `dependencies` they bloat what consumers install for no runtime benefit. Use `-D` / `--save-dev`.
- **Installing `@types/<name>` for a package that already ships types.** You end up with two declarations fighting. Check the package's `package.json` `"types"` field, or just see whether the import type-checks, before installing anything.
- **Assuming the `@types` version must equal the library version.** `@types` packages are versioned independently and often lag. Match the major version when you can, but a minor mismatch is normal and usually fine.
- **Writing a hand declaration before searching.** Someone has very likely already typed a popular library. The Type Search box and the `TS7016` hint both point you at the existing `@types` package first.
```

## Practice

```task
id: tp-local-dts
title: Type a local untyped module
goal: |
  Work in `~/lab/typing-an-untyped-library/types-packages`. Create `greet.js` as plain JavaScript exporting `module.exports = { hi: function (name) { return "Hi, " + name } }`. Then `main.ts` that does `import greet from "./greet"` and prints `greet.hi("Ada")`. Confirm `tsc --noEmit main.ts` first reports `TS7016`, then write a colocated `greet.d.ts` so it type-checks, and run it.

  The output must be:

  ```
  Hi, Ada
  ```
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/types-packages
hints:
  - 'The declaration file must be named `greet.d.ts` and sit beside `greet.js`.'
  - 'Use `declare namespace greet { function hi(name: string): string }` then `export = greet`.'
  - 'Run with `tsx main.ts`.'
checks:
  - name: The typed import runs
    run: cd /home/learner/lab/typing-an-untyped-library/types-packages && tsx main.ts
    expect: 'Hi, Ada'
  - name: It type-checks with the declaration in place
    run: cd /home/learner/lab/typing-an-untyped-library/types-packages && tsc --noEmit main.ts && echo clean
    expect: clean
  - name: A colocated declaration file exists
    run: cd /home/learner/lab/typing-an-untyped-library/types-packages && test -f greet.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typing-an-untyped-library/types-packages
  cat > greet.js <<'EOF'
  module.exports = {
    hi: function (name) {
      return "Hi, " + name
    }
  }
  EOF
  cat > main.ts <<'EOF'
  import greet from "./greet"

  console.log(greet.hi("Ada"))
  EOF
  cat > greet.d.ts <<'EOF'
  declare namespace greet {
    function hi(name: string): string
  }

  export = greet
  EOF
  tsc --noEmit main.ts
  tsx main.ts
```

```task
id: tp-see-ts7016
title: Trigger and read TS7016
goal: |
  Still in `~/lab/typing-an-untyped-library/types-packages`, write `nums.js` exporting `module.exports = { sum: function (a, b) { return a + b } }` and `use.ts` that imports it with `import nums from "./nums"` and calls `nums.sum(1, 2)`. **Do not** write a declaration file. Confirm `tsc --noEmit use.ts` reports `TS7016` naming `./nums`.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/types-packages
hints:
  - 'Leave out any `nums.d.ts` — the point is to see the error.'
  - 'Redirect stderr so the grep sees the message: `tsc --noEmit use.ts 2>&1`.'
  - 'The error code is `TS7016` and it names the module `./nums`.'
checks:
  - name: The untyped import is TS7016
    run: cd /home/learner/lab/typing-an-untyped-library/types-packages && tsc --noEmit use.ts 2>&1 | grep -q "TS7016" && echo caught
    expect: caught
  - name: The error names the module
    run: cd /home/learner/lab/typing-an-untyped-library/types-packages && tsc --noEmit use.ts 2>&1 | grep -q "module './nums'" && echo yes
    expect: yes
solution: |
  cd ~/lab/typing-an-untyped-library/types-packages
  cat > nums.js <<'EOF'
  module.exports = {
    sum: function (a, b) {
      return a + b
    }
  }
  EOF
  cat > use.ts <<'EOF'
  import nums from "./nums"

  console.log(nums.sum(1, 2))
  EOF
  tsc --noEmit use.ts
```
