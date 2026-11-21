---
id: typing-a-commonjs-module
title: "Typing a CommonJS module"
summary: "A CommonJS library sets `module.exports = value`, and the declaration that matches it is `export =`, the TypeScript syntax for a module whose whole value is one thing. `export default` describes something else. This lesson types a real CommonJS module with `export =` and then imports it. A plain default import works, because TypeScript 7 keeps interop between CommonJS and ES modules always on, and setting `esModuleInterop=false` is now `TS5108`. The old `import x = require()` form fails with `TS1202` under the default ES module format, so a default import is the one form you need."
minutes: 27
objectives:
  - "Match `module.exports = value` with an `export =` declaration"
  - "Import an `export =` module with a plain default import, since interop is always on"
  - "Recognize `TS1202` for the legacy `import x = require()` form under an ES module format"
  - "Know that TypeScript 7 removed `esModuleInterop=false`, which now reports `TS5108`"
  - "Choose `export =` over `export default` when the runtime sets `module.exports` directly"
sources:
  - title: "TypeScript Modules Reference: export = and import = require()"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#export--and-import--require
  - title: "TypeScript Modules: ESM and CJS Interoperability"
    url: https://www.typescriptlang.org/docs/handbook/modules/appendices/esm-cjs-interop.html
  - title: "TSConfig Reference: esModuleInterop"
    url: https://www.typescriptlang.org/tsconfig/#esModuleInterop
resources:
  - title: "Node.js: CommonJS Modules"
    url: https://nodejs.org/api/modules.html
    kind: reference
    note: "What `module.exports`, `exports` and `require` do at runtime, which is the shape that an `export =` declaration describes."
  - title: "TSConfig Reference: module"
    url: https://www.typescriptlang.org/tsconfig/#module
    kind: reference
    note: "The option that sets the module format. With no setting, the compiler uses an ES module format, which is why `import = require()` is rejected and a default import is the usual form."
---

## export = mirrors module.exports =

CommonJS is the older of the two JavaScript module systems, and it is still everywhere on npm. A CommonJS module assigns its public value to `module.exports`:

```js
module.exports = {
  pad: function (s, n) {
    return String(s).padStart(n, "0")
  }
}
```

The whole module is that one object. TypeScript has a declaration syntax for this shape, `export =`, which says that the export of the module is this one value, just as `module.exports = ...` does. `export default` is different. It describes an ES module export named `default`, and it does not describe a CommonJS `module.exports =` assignment.

Set up the module and its declaration:

```console runnable
$ mkdir -p ~/lab/typing-an-untyped-library/commonjs

$ cd ~/lab/typing-an-untyped-library/commonjs

$ cat > numfmt.js <<'EOF'
module.exports = {
  pad: function (s, n) {
    return String(s).padStart(n, "0")
  }
}
EOF

$ cat > numfmt.d.ts <<'EOF'
declare namespace numfmt {
  function pad(s: string, n: number): string
}

export = numfmt
EOF
```

`declare namespace numfmt { ... }` describes the shape of the object, a `pad` function that takes a `string` and a `number` and returns a `string`. `export = numfmt` says that the value of the module is that whole object. A namespace is the usual partner for `export =`, because it can hold several members and still be exported as one value.

## A default import works

TypeScript 7 made this part simpler. In older versions, whether a default import of a CommonJS module worked depended on the `esModuleInterop` setting. In TypeScript 7, interop is always on, so a plain default import of an `export =` module gives you the `module.exports` value with no configuration.

```console runnable
$ cat > app.ts <<'EOF'
import numfmt from "./numfmt"

console.log(numfmt.pad("7", 3))
EOF

$ tsc --noEmit app.ts

$ echo "exit $?"
exit 0
```

`import numfmt from "./numfmt"` binds `numfmt` to the exported object, and `numfmt.pad` has its full type. It type-checks, and it runs:

```console runnable
$ tsx app.ts
007
```

`pad("7", 3)` pads `"7"` to a width of 3 with leading zeros, which gives `007`. At runtime, `tsx` loads `numfmt.js` with `require`, and the default import receives the `module.exports` object. That is the same value that the compiler typed.

A named import works too, because the compiler treats the members of the `export =` object as named exports:

```console runnable
$ cat > named.ts <<'EOF'
import { pad } from "./numfmt"

console.log(pad("7", 3))
EOF

$ tsc --noEmit named.ts

$ tsx named.ts
007
```

The default import keeps the whole value under one name, which matches how the library is written, and it is the form that the rest of this lesson uses.

```quiz
id: tcm-export-equals
question: "A CommonJS library does `module.exports = { parse, stringify }`. Which declaration form describes it?"
options:
  - text: "`export = ...`, because it matches a direct `module.exports =` assignment"
    correct: true
  - "`export default { parse, stringify }`, because a CommonJS export is the default export"
  - "`export { parse, stringify }`, because each property is a separate named export"
  - "`declare global { ... }`, because a CommonJS library adds globals"
explain: "`export =` is the TypeScript syntax for a module whose entire value is one thing, which is what `module.exports = X` produces. `export default` describes an ES module export named `default`, which is a different runtime shape."
```

## The legacy import form is now an error

Before interop was standard, the way to import an `export =` module was the matching `import x = require(...)` syntax. With the default ES module format of the compiler, that form is rejected:

```console runnable
$ cat > req.ts <<'EOF'
import numfmt = require("./numfmt")

console.log(numfmt.pad("7", 3))
EOF

$ tsc --noEmit req.ts
req.ts(1,1): error TS1202: Import assignment cannot be used when targeting ECMAScript modules. Consider using 'import * as ns from "mod"', 'import {a} from "mod"', 'import d from "mod"', or another module format instead.
```

`import = require()` compiles to a CommonJS `require` call, and the default module format is an ES module format, so the compiler rejects it with `TS1202` at line 1, column 1. The error lists the replacements. For an `export =` module, the one you want is the default import, `import d from "mod"`, which you already used. You will still see `import = require()` in older codebases and in `.d.ts` files written for CommonJS, but in new code the default import replaces it.

## Interop is no longer optional

In older TypeScript, `esModuleInterop` was a switch, and with it off, a default import of a CommonJS module did not get the `module.exports` value. TypeScript 7 removed the off position. Interop is always on, and asking to turn it off is an error:

```console runnable
$ tsc --esModuleInterop false --noEmit app.ts
error TS5108: Option 'esModuleInterop=false' has been removed. Please remove it from your configuration.
```

`TS5108` says that the setting is gone, and the error has no file position because it is about an option, not a line of code. The change is a deliberate simplification. With interop off, a default import of a CommonJS module did not work as people expected, which was a common source of confusion. With interop always on, the default import is reliable, and there is one fewer setting to get wrong. The rule for a CommonJS dependency is now short. Write `import x from "pkg"`, and type the module with `export =`.

```quiz
id: tcm-interop-removed
question: "Under TypeScript 7, what happened to `esModuleInterop`?"
options:
  - text: "Interop is always on, because the `false` setting was removed and now reports `TS5108`"
    correct: true
  - "It defaults to `false`, because default imports now need an explicit opt-in"
  - "It was renamed to `commonjsInterop`, because the old name was confusing"
  - "It applies only to `.cjs` files, because ES module files no longer need it"
explain: "TypeScript 7 made interop between CommonJS and ES modules permanent and removed the off setting. Setting `esModuleInterop=false` gives `TS5108`. A default import of an `export =` module works with no configuration."
```

```mistakes
- **Using `export default` for a `module.exports =` library.** That describes an ES module export named `default`, not an assignment of the whole module. Use `export =`, and interop gives users a default import.
- **Reaching for `import x = require()` in new code.** It is `TS1202` under the ES module format. Use a default import instead. The `import = require()` form belongs to code compiled to CommonJS and to older declarations.
- **Trying to turn interop off to fix an import.** `esModuleInterop=false` is gone and reports `TS5108`. If a default import does not give you what you expect, check the `export =` shape in the declaration.
- **Adding other exports beside `export =`.** A `.d.ts` with `export =` and an `export declare const` fails with `TS2309: An export assignment cannot be used in a module with other exported elements`. Put every member inside the namespace that `export =` names.
```

## Practice

```task
id: tcm-type-cjs
title: Type a CommonJS module with export =
goal: |
  Work in `~/lab/typing-an-untyped-library/commonjs`. Write three files:

  - `casing.js`, CommonJS that sets `module.exports` to an object with a `shout` function, which returns its argument in uppercase followed by `"!"`.
  - `casing.d.ts`, which types it with a `declare namespace casing` and `export = casing`.
  - `main.ts`, which imports `casing` with a default import and prints `casing.shout("ready")`.

  One check runs `tsc --noEmit main.ts`, which must report no errors, and another looks for `export = casing` in `casing.d.ts`. The output of `tsx main.ts` must be exactly:

  ```
  READY!
  ```
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/commonjs
hints:
  - 'The declaration is `declare namespace casing { function shout(s: string): string }` and then `export = casing`.'
  - 'Import it with `import casing from "./casing"`, a default import with no `require`.'
  - 'Run with `tsx main.ts`.'
checks:
  - name: The default import runs
    run: cd /home/learner/lab/typing-an-untyped-library/commonjs && tsx main.ts
    expect: 'READY!'
  - name: It type-checks
    run: cd /home/learner/lab/typing-an-untyped-library/commonjs && tsc --noEmit main.ts && echo clean
    expect: clean
  - name: The declaration uses export =
    run: cd /home/learner/lab/typing-an-untyped-library/commonjs && grep -q 'export = casing' casing.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typing-an-untyped-library/commonjs
  cat > casing.js <<'EOF'
  module.exports = {
    shout: function (s) {
      return s.toUpperCase() + "!"
    }
  }
  EOF
  cat > casing.d.ts <<'EOF'
  declare namespace casing {
    function shout(s: string): string
  }

  export = casing
  EOF
  cat > main.ts <<'EOF'
  import casing from "./casing"

  console.log(casing.shout("ready"))
  EOF
  tsc --noEmit main.ts
  tsx main.ts
```

```task
id: tcm-ts1202
title: See the import = require error
goal: |
  Work in `~/lab/typing-an-untyped-library/commonjs`, with the `casing` module from the previous task. Write `legacy.ts`, which imports it with the legacy `import casing = require("./casing")` form and prints `casing.shout("hi")`.

  The check runs `tsc --noEmit legacy.ts` and looks for `TS1202`, the error for an import assignment under an ES module format.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/commonjs
hints:
  - 'Use the old form `import casing = require("./casing")` on purpose.'
  - 'The error code is `TS1202`.'
  - 'Run `tsc --noEmit legacy.ts` yourself to read the message.'
checks:
  - name: The legacy import form is TS1202
    run: cd /home/learner/lab/typing-an-untyped-library/commonjs && tsc --noEmit legacy.ts 2>&1 | grep -q "TS1202" && echo caught
    expect: caught
solution: |
  cd ~/lab/typing-an-untyped-library/commonjs
  cat > legacy.ts <<'EOF'
  import casing = require("./casing")

  console.log(casing.shout("hi"))
  EOF
  tsc --noEmit legacy.ts
```
