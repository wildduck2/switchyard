---
id: the-types-packages
title: "The @types packages"
summary: "A JavaScript dependency that ships no declarations gives `TS7016` as soon as you import it, because the compiler has no `.d.ts` to read. The community answer is DefinitelyTyped, a collection of thousands of hand-written type packages published under the `@types` scope. `npm i -D @types/lodash` installs a declaration file for the library, and the import type-checks. This lesson triggers the real `TS7016` and fixes a local module with a declaration file beside it. It then reads the install hint that the compiler prints for a package and explains where `@types` packages come from and when you need one."
minutes: 24
objectives:
  - "Recognize the `TS7016` error that an untyped import raises and read its hint"
  - "Know that `@types/*` packages come from the DefinitelyTyped repository"
  - "Install a community declaration package with `npm i -D @types/<name>`"
  - "Type a local untyped module with a `.d.ts` file beside it"
  - "Decide whether a package needs `@types` at all by checking for bundled types"
sources:
  - title: "TypeScript Handbook: Type Declarations"
    url: https://www.typescriptlang.org/docs/handbook/2/type-declarations.html
  - title: "TypeScript Handbook: Consumption"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/consumption.html
  - title: "GitHub: DefinitelyTyped"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped
resources:
  - title: "TypeScript: Type Search"
    url: https://www.typescriptlang.org/dt/search/
    kind: docs
    note: "A search box for the `@types` packages. Type a package name, and it tells you whether a community declaration package exists and gives the install command."
  - title: "TypeScript Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "How the compiler resolves a module specifier to a file and where it looks for a declaration. It is the mechanism behind `TS7016` and behind the lookup of `@types` packages."
---

## The error an untyped import raises

Most of the npm registry is plain JavaScript. When you import a package that ships no declaration file, the compiler has nothing to read for its shape. `noImplicitAny`, which `strict` turns on by default, makes that an error instead of typing the import as `any` with no warning.

Set up a small local example of that shape, a `.js` module with no types that a `.ts` file imports:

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

`money.js` is ordinary JavaScript, a `module.exports` object with one function and no type information anywhere. Now compile `app.ts`:

```console runnable
$ tsc --noEmit app.ts
app.ts(1,19): error TS7016: Could not find a declaration file for module './money'. '/home/learner/lab/typing-an-untyped-library/types-packages/money.js' implicitly has an 'any' type.
```

`TS7016` is the error for an untyped dependency. The position `(1,19)` points at the opening quote of `"./money"`. The compiler resolved the specifier to `money.js`, the file that runs, but found no `.d.ts` beside it, so it cannot know what `money.format` is. The import would be `any`, and `noImplicitAny` turns that into an error. Every untyped dependency that you add gives the same error.

## A declaration beside the file

The error names the fix, which is to give the module a declaration file. For a local module, that means a `.d.ts` with the same base name, right next to the `.js`. The compiler picks up `money.d.ts` as the types for `money.js` on its own:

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

`tsc` prints nothing and exits with status 0. The `.d.ts` describes the shape of `money`, a `format` function that takes a `number` and returns a `string`. `export =` matches the CommonJS `module.exports` that the `.js` uses, and the typing-a-commonjs-module lesson of this module covers it in full. With the declaration in place, `money.format(1999)` type-checks, and the file runs:

```console runnable
$ tsx app.ts
$19.99
```

The declaration changed nothing at runtime, and `money.js` is the same JavaScript, byte for byte. The `.d.ts` only told the compiler the shape that it could not see. That is the whole job of a declaration file, and the rest of this module is about writing them well.

```quiz
id: tp-ts7016
question: "You `import` a plain-JavaScript package that ships no types, and the compiler reports `TS7016`. What is it telling you?"
options:
  - text: "That it found the code of the module but no declaration file, because `noImplicitAny` refuses to type the import as `any` without a word"
    correct: true
  - "That the package is not installed, because the compiler cannot see its files"
  - "That the module has a syntax error, because the compiler could not parse its JavaScript"
  - "That the import path is misspelled, because the specifier matches no file"
explain: "`TS7016` means that resolution succeeded but no `.d.ts` describes the module. `noImplicitAny`, on by default, turns the `any` import into an error. The fix is to supply types, with a community `@types` package or a local declaration file. A missing package or a misspelled path gives `TS2307` instead."
```

## Where @types packages come from

For a published package, you rarely write the declaration yourself. The community maintains *DefinitelyTyped*, one large GitHub repository of hand-written `.d.ts` files for thousands of untyped libraries. Everything in it is published to npm under the `@types` scope, so the types for `lodash` live in the package `@types/lodash` and the types for `express` in `@types/express`.

When `TS7016` names a package instead of a relative path, the compiler also prints the install command to try. Make a small untyped package `leftpad` in `node_modules`, with a `package.json` and an `index.js`, and import it:

```console runnable
$ mkdir -p node_modules/leftpad

$ cat > node_modules/leftpad/package.json <<'EOF'
{ "name": "leftpad", "version": "1.0.0", "main": "index.js" }
EOF

$ cat > node_modules/leftpad/index.js <<'EOF'
module.exports = function leftpad(s, n) {
  return String(s).padStart(n)
}
EOF

$ cat > pad.ts <<'EOF'
import leftpad from "leftpad"
console.log(leftpad("7", 3))
EOF

$ tsc --noEmit pad.ts
pad.ts(1,21): error TS7016: Could not find a declaration file for module 'leftpad'. '/home/learner/lab/typing-an-untyped-library/types-packages/node_modules/leftpad/index.js' implicitly has an 'any' type.
  Try `npm i --save-dev @types/leftpad` if it exists or add a new declaration (.d.ts) file containing `declare module 'leftpad';`
```

The first line is the same error as before, now at `(1,21)`, the opening quote of `"leftpad"`. The second line is new. The compiler prints it because it resolved a real package with a `package.json`, so it knows the package name and can name the `@types` package to try. Without the `package.json`, the second line does not appear. For a library that has an `@types` package, such as `lodash`, the fix is one command:

```text
$ npm i --save-dev @types/lodash
```

The package installs into `node_modules/@types/lodash`, and the compiler finds it there with no further configuration, because it looks in `node_modules/@types` for every package that it imports. In an application, the types are a dev dependency, installed with `-D` or `--save-dev`. They are erased at build time and never ship in your output, so they do not belong in `dependencies`.

Before you write a declaration by hand, check whether one already exists. The Type Search box on the TypeScript site searches the `@types` packages, and your editor often suggests the install for you.

```quiz
id: tp-definitelytyped
question: "What is the relationship between DefinitelyTyped and the `@types` scope on npm?"
options:
  - text: "DefinitelyTyped is the GitHub repository of community declaration files, and its contents are published to npm under `@types/*`"
    correct: true
  - "Each library author writes and publishes the `@types` package, because the scope belongs to the library"
  - "They are unrelated, because `@types` is a registry inside the TypeScript compiler"
  - "DefinitelyTyped is a paid service, because it generates types from the source of each library"
explain: "DefinitelyTyped is one large open source repository of hand-maintained `.d.ts` files. A bot publishes each package in it to npm under `@types/<name>`, which is why `npm i -D @types/lodash` works and the compiler finds the result on its own."
```

## When you do not need @types at all

Many modern packages ship their own declarations, and then `@types` is unnecessary. A package bundles its types when its `package.json` has a `"types"` field that points at a `.d.ts`, when its `exports` field has a `types` condition, or when a `.d.ts` sits beside its entry file. TypeScript libraries almost always do this, and so do many newer JavaScript ones.

Check in this order before you write a declaration by hand:

1. Does the package ship types? If importing it type-checks with no error, it does, and you are done.
2. Does `@types/<name>` exist? If the import raises `TS7016`, try the install that the error suggests.
3. If neither is true, write a local declaration yourself, which the next lesson covers. For a package that you control, ship the types upstream, which the shipping-types-upstream lesson covers.

When a package bundles its own types, the compiler uses them and ignores `@types/<name>` for that import, because it looks inside the package before it looks in `node_modules/@types`. An extra `@types` package then adds nothing but an outdated copy, and DefinitelyTyped deprecates such packages once the library ships its own types. The type search tells you in seconds which of the three cases you are in.

```mistakes
- **Adding `@types/<name>` to `dependencies` in an application.** Declarations exist only at compile time and are erased from your build. In `dependencies`, they add to what every install downloads with no runtime benefit, so use `-D`. A library is the exception. If its own published `.d.ts` refers to types from `@types/<name>`, its users need that package too, so it goes in `dependencies`.
- **Installing `@types/<name>` for a package that already ships types.** The compiler uses the types inside the package, so the extra package is an outdated copy that does nothing. Check the `"types"` field of the package, or see whether the import type-checks, before you install anything.
- **Expecting the `@types` version to match the library version exactly.** The major and minor numbers of an `@types` package follow the library version that it describes, and the patch number moves on its own. Match the major and minor numbers when you can.
- **Writing a declaration by hand before searching.** Someone has probably typed a popular library already. The Type Search box and the `TS7016` hint both point you at the existing `@types` package first.
```

## Practice

```task
id: tp-local-dts
title: Type a local untyped module
goal: |
  Work in `~/lab/typing-an-untyped-library/types-packages`. Write three files, in this order:

  - `greet.js`, plain JavaScript that sets `module.exports` to an object with a `hi` function, which returns `"Hi, "` followed by its `name` argument.
  - `main.ts`, which imports it with `import greet from "./greet"` and prints `greet.hi("Ada")`. At this point `tsc --noEmit main.ts` reports `TS7016`.
  - `greet.d.ts` beside `greet.js`, which declares the shape so that `main.ts` type-checks.

  One check runs `tsc --noEmit main.ts`, which must report no errors, and another confirms that `greet.d.ts` exists. The output of `tsx main.ts` must be exactly:

  ```
  Hi, Ada
  ```
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/types-packages
hints:
  - 'The declaration file must be named `greet.d.ts` and sit beside `greet.js`.'
  - 'Use `declare namespace greet { function hi(name: string): string }` and then `export = greet`.'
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
  Work in `~/lab/typing-an-untyped-library/types-packages`. Write two files, and no declaration file:

  - `nums.js`, plain JavaScript that sets `module.exports` to an object with a `sum` function, which returns `a + b`.
  - `use.ts`, which imports it with `import nums from "./nums"` and prints `nums.sum(1, 2)`.

  One check runs `tsc --noEmit use.ts` and looks for `TS7016` in its output. A second check looks for `module './nums'`, the part of the message that names the module.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/types-packages
hints:
  - 'Leave out any `nums.d.ts`, because the task is to see the error.'
  - 'Run `tsc --noEmit use.ts` yourself to read the message.'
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
