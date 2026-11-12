---
id: typing-a-commonjs-module
title: "Typing a CommonJS module"
summary: "A CommonJS library sets `module.exports = value`, and the declaration that mirrors it is `export =`, not `export default` — the TypeScript syntax for a module whose whole value is one thing. This lesson types a real CommonJS module with `export =`, then consumes it: a plain default import works, because TypeScript 7 made CommonJS/ES-module interop always on and removed the switch to turn it off (`esModuleInterop=false` is now `TS5108`), while the old `import x = require()` form is a hard `TS1202` against the default ES-module target. The upshot is simpler than it ever was — a default import is the one move you need."
minutes: 27
objectives:
  - "Mirror `module.exports = value` with an `export =` declaration"
  - "Consume an `export =` module with a plain default import under always-on interop"
  - "Recognize `TS1202` for the legacy `import x = require()` form against an ES-module target"
  - "Know that TypeScript 7 removed `esModuleInterop=false` (`TS5108`), making interop non-optional"
  - "Choose `export =` over `export default` when the runtime sets `module.exports` directly"
sources:
  - title: "TypeScript Handbook: export = and import = require()"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#export--and-import--require
  - title: "TypeScript Handbook: ESM/CommonJS interop"
    url: https://www.typescriptlang.org/docs/handbook/modules/appendices/esm-cjs-interop.html
  - title: "TSConfig reference: esModuleInterop"
    url: https://www.typescriptlang.org/tsconfig/#esModuleInterop
resources:
  - title: "Node.js: CommonJS modules"
    url: https://nodejs.org/api/modules.html
    kind: reference
    note: "What `module.exports`, `exports` and `require` actually do at runtime — the runtime shape an `export =` declaration describes."
  - title: "TSConfig reference: module"
    url: https://www.typescriptlang.org/tsconfig/#module
    kind: reference
    note: "The option that sets the module target. Its default under the native compiler is an ES-module format, which is why `import = require()` is rejected and a default import is the idiom."
---

## export = mirrors module.exports =

CommonJS is the older of JavaScript's two module systems, and it is still everywhere in npm. A CommonJS module assigns its public value to `module.exports`:

```text
module.exports = {
  pad: function (s, n) {
    return String(s).padStart(n, "0")
  }
}
```

The whole module *is* that object — not a namespace of named exports, one value. TypeScript has a dedicated declaration syntax for exactly this shape: `export =`. It says "the export of this module is this one thing," matching `module.exports = ...` precisely. `export default` is a different thing (an ES-module named `default` export) and does **not** describe a CommonJS `module.exports =` assignment.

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

The `declare namespace numfmt { ... }` describes the object's shape — a `pad` taking a `string` and a `number`, returning a `string` — and `export = numfmt` says the module's value is that whole object. A namespace is the usual partner for `export =` because it can hold several members while still being exported as one value.

## Consuming it: a default import just works

Here is the part TypeScript 7 made simpler. Historically, the CommonJS/ES-module boundary needed care, and whether a default import of a CommonJS module worked depended on the `esModuleInterop` setting. Under the native compiler, **interop is always on**: a plain default import of an `export =` module gives you the `module.exports` value, no configuration required.

```console runnable
$ cat > app.ts <<'EOF'
import numfmt from "./numfmt"

console.log(numfmt.pad("7", 3))
EOF

$ tsc --noEmit app.ts

$ echo "exit $?"
exit 0
```

`import numfmt from "./numfmt"` binds `numfmt` to the exported object, and `numfmt.pad` is fully typed. It type-checks, and it runs:

```console runnable
$ tsx app.ts
007
```

`pad("7", 3)` pads `"7"` to width 3 with leading zeros — `007`. The default import resolved the CommonJS value at runtime because the same interop that satisfies the compiler is what the runtime loader does too.

```quiz
id: tcm-export-equals
question: "A CommonJS library does `module.exports = { parse, stringify }`. Which declaration form describes it?"
options:
  - text: "`export = ...` — it mirrors a direct `module.exports =` assignment"
    correct: true
  - "`export default { parse, stringify }`"
  - "`export { parse, stringify }`"
  - "`declare global { ... }`"
explain: "`export =` is TypeScript's syntax for a module whose entire value is one thing, which is exactly what `module.exports = X` produces. `export default` describes an ES-module `default` export, a different runtime shape."
```

## The legacy import form is now an error

Before interop was standard, the way to consume an `export =` module was the matching `import x = require(...)` syntax. Against the native compiler's default ES-module target, that form is rejected:

```console runnable
$ cat > req.ts <<'EOF'
import numfmt = require("./numfmt")

console.log(numfmt.pad("7", 3))
EOF

$ tsc --noEmit req.ts
req.ts(1,1): error TS1202: Import assignment cannot be used when targeting ECMAScript modules. Consider using 'import * as ns from "mod"', 'import {a} from "mod"', 'import d from "mod"', or another module format instead.
```

`TS1202` — `import = require()` is a CommonJS-emit construct, and the default module target is an ES-module format, so it has no meaning. The error even lists the replacements, and for an `export =` module the one you want is the default import (`import d from "mod"`) you already used. You will still see `import = require()` in older codebases and in `.d.ts` files targeting CommonJS, but in new code the default import replaces it.

## Interop is no longer optional

In older TypeScript you could set `esModuleInterop: false` to opt out of the interop helpers. The native compiler removed that switch entirely — interop is always on, and asking to disable it is an error:

```console runnable
$ tsc --esModuleInterop false --noEmit app.ts
error TS5108: Option 'esModuleInterop=false' has been removed. Please remove it from your configuration.
```

`TS5108` — the option is gone. This is a deliberate simplification: the single most common source of CommonJS-import confusion was interop being off, so a default import of a CommonJS module not working. With interop always on, the default import is reliable, and there is one fewer setting to get wrong. The practical rule for consuming a CommonJS dependency is now short: write `import x from "pkg"` and type the module with `export =`.

```quiz
id: tcm-interop-removed
question: "Under TypeScript 7, what happened to `esModuleInterop`?"
options:
  - text: "Interop is always on; setting `esModuleInterop=false` is removed and reports `TS5108`"
    correct: true
  - "It now defaults to `false`, so you must enable it for default imports"
  - "It was renamed to `commonjsInterop`"
  - "It only applies to `.cjs` files now"
explain: "The native compiler made CommonJS/ES-module interop non-optional and removed the off switch. Trying to set `esModuleInterop=false` is `TS5108`. A default import of an `export =` module works with no configuration."
```

```mistakes
- **Using `export default` for a `module.exports =` library.** That describes an ES-module `default` export, not a CommonJS whole-module assignment. Use `export =`, and let the always-on interop give consumers a default import.
- **Reaching for `import x = require()` in new code.** It is `TS1202` against the ES-module target. Use a default import instead; the `import = require()` form belongs to CommonJS-targeted code and older declarations.
- **Trying to disable interop to fix an import.** `esModuleInterop=false` is gone (`TS5108`). If a default import is not giving you what you expect, the declaration's `export =` shape is the thing to check, not an interop toggle.
- **Mixing named imports with an `export =` module.** `import { pad } from "./numfmt"` does not work for a module whose value is one object — import the whole value by default and reach members off it (`numfmt.pad`).
```

## Practice

```task
id: tcm-type-cjs
title: Type a CommonJS module with export =
goal: |
  Work in `~/lab/typing-an-untyped-library/commonjs`. Create `casing.js` as CommonJS: `module.exports = { shout: function (s) { return s.toUpperCase() + "!" } }`. Write `casing.d.ts` using a `declare namespace` and `export =` to type it. Then `main.ts` that does a default import and prints `shout("ready")`.

  The output must be:

  ```
  READY!
  ```
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/commonjs
hints:
  - 'The declaration is `declare namespace casing { function shout(s: string): string }` then `export = casing`.'
  - 'Consume it with `import casing from "./casing"` — a default import, no `require`.'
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
  Still in `~/lab/typing-an-untyped-library/commonjs`, write `legacy.ts` that consumes your `casing` module with the legacy `import casing = require("./casing")` form and calls `casing.shout("hi")`. Confirm `tsc --noEmit legacy.ts` reports `TS1202`, the error for import assignment against an ES-module target.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/commonjs
hints:
  - 'Use the old form `import casing = require("./casing")` on purpose.'
  - 'The error code is `TS1202`.'
  - 'Redirect stderr for the grep: `2>&1`.'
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
