---
id: iife-and-module-scope
title: "IIFE and module scope"
summary: "Two ways to keep code from leaking into shared scope: the immediately-invoked function expression (IIFE), a function you define and call in one breath to run setup once inside a private scope, and module scope, the modern replacement, where every file's top-level names belong to that file alone. This lesson builds an IIFE that computes a value and hides its intermediate variables, explains the module pattern it powered before ES modules existed, and then shows that a top-level `const` in a module is genuinely private — invisible to other modules and absent from `globalThis` — which is why you reach for an IIFE far less often now."
minutes: 25
objectives:
  - "Write an IIFE and explain that it runs once in a private scope"
  - "Recognize the module pattern an IIFE enabled before ES modules"
  - "Explain that each module has its own top-level scope"
  - "Show that a module's top-level `const` is not a global"
  - "Choose module scope over an IIFE in modern code"
sources:
  - title: "MDN: IIFE"
    url: https://developer.mozilla.org/en-US/docs/Glossary/IIFE
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
resources:
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
    kind: reference
    note: "The single global object this lesson checks to prove a module's top-level `const` is not a global. Reading `globalThis.x` and getting `undefined` is the test."
  - title: "MDN: Grouping functions with an IIFE"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/function#immediately_invoked_function_expressions
    kind: docs
    note: "The function-expression operator reference, with the parenthesized call form this lesson uses. Shows why the wrapping parentheses turn a declaration into an expression that can be invoked."
---

## An IIFE runs once in its own scope

An **immediately-invoked function expression** is a function you define and call in the same expression. The parentheses around the function turn it into an expression, and the `()` after calls it on the spot:

```console runnable
$ mkdir -p ~/lab/closures-and-scope/iife

$ cd ~/lab/closures-and-scope/iife

$ cat > iife.ts <<'EOF'
const config = (() => {
  const host = "localhost"
  const port = 8080
  return { url: host + ":" + port }
})()
console.log(config.url)
EOF

$ node iife.ts
localhost:8080
```

The arrow function runs immediately, and `config` holds its return value, `{ url: "localhost:8080" }`. The point is what happens to `host` and `port`: they live only inside the IIFE's scope and are gone the moment it returns. Nothing outside can see them — the surrounding scope gains exactly one name, `config`, and none of the intermediate variables used to build it. An IIFE is a disposable private room for setup work.

The classic form uses a plain `function` wrapped in parentheses, `(function () { ... })()`; the arrow version above is the same idea in modern syntax. Both define a function and call it once.

```quiz
id: im-iife-scope
question: "After the IIFE runs, which names exist in the surrounding scope?"
options:
  - text: "Only `config` — `host` and `port` were local to the IIFE and are gone"
    correct: true
  - "`config`, `host`, and `port` — all three leak out"
  - "None; an IIFE returns nothing"
  - "`host` and `port`, but not `config`"
explain: "The IIFE's body is its own scope. `host` and `port` exist only inside it and vanish when it returns. The surrounding scope gains just `config`, the value the IIFE returned — the privacy an IIFE exists to provide."
```

## The module pattern it enabled

Before JavaScript had modules, every script shared one global scope, and an IIFE was the standard way to carve out privacy. You would wrap a library in one, keep its internals as local variables, and return a single object of public methods — the **module pattern**:

```console
const Calculator = (() => {
  let total = 0
  return {
    add(n: number) { total += n },
    result() { return total },
  }
})()
```

`total` is private — closed over by the returned methods, unreachable from outside, exactly the closure privacy shown in the earlier closures lesson. `Calculator` is the one global the library adds. For two decades this is how serious JavaScript avoided polluting the global namespace. You will meet it constantly in older code.

## Module scope replaces it

Modern JavaScript gives every file its own scope for free. In an ES module, **top-level declarations are local to that module** — not global, and not shared with any other file unless you explicitly `export` and `import` them. Two modules can declare the same name with no collision:

```console runnable
$ cat > mod-a.ts <<'EOF'
const version = "A-1.0"
export function label() {
  return "module " + version
}
EOF

$ cat > mod-b.ts <<'EOF'
import { label } from "./mod-a"
const version = "B-2.0"
console.log(label())
console.log("here " + version)
EOF

$ tsx mod-b.ts
module A-1.0
here B-2.0
```

Both files declare `const version`, and nothing clashes. `mod-a`'s `label` closed over *its* `version` (`"A-1.0"`), while `mod-b`'s own `version` is a separate binding (`"B-2.0"`). Each module's top level is private to it — the same isolation an IIFE gave by hand, now built into the file. (This runs with `tsx` rather than `node` because the relative `import "./mod-a"` needs the full module resolution `tsx` provides, the detail from [[modules]].)

You can prove the top-level name is not a global by asking the one global object, `globalThis`, for it:

```console runnable
$ cat > modglobal.ts <<'EOF'
const secret = "hidden"
console.log(typeof (globalThis as Record<string, unknown>).secret)
export {}
EOF

$ node modglobal.ts
undefined
```

`secret` is a top-level `const` in a module, and `globalThis.secret` is `undefined` — the binding never touched the global object. (The `export {}` is what marks the file as a module rather than a plain script; without it, the file would be treated as a script and the rules differ.) This is why the IIFE wrapper is rarely needed now: the module *is* the private scope. Reach for an IIFE today only for a one-off inline computation like the first example, not to isolate a whole file — the file already is isolated.

```quiz
id: im-module-scope
question: "Two ES modules each declare `const version` at the top level. What happens?"
options:
  - text: "Nothing — each module's top-level scope is its own, so the two `version` bindings are independent"
    correct: true
  - "A redeclaration error, because `const` names must be globally unique"
  - "The second module overwrites the first module's `version`"
  - "Both become properties of `globalThis`"
explain: "Module scope makes every file's top level private to that file. The two `version` declarations are separate bindings in separate scopes, invisible to each other unless exported and imported, and neither is a global."
```

```mistakes
- **Forgetting the wrapping parentheses on an IIFE.** `function () {}()` is a syntax error; the function must be an *expression* first — `(function () {})()` or `(() => {})()`.
- **Wrapping a whole module in an IIFE out of habit.** The module is already its own scope. The wrapper adds nothing now; keep IIFEs for small inline computations.
- **Expecting a module's top-level `const` to be a global.** It is local to the module. `globalThis` will not have it, and other files cannot see it without an `import`.
- **Running a module with relative imports under bare `node`.** Use `tsx`, or compile first — `node file.ts` strip mode does not resolve `./other` the way a full loader does.
```

## Practice

```task
id: im-iife
title: Hide setup work in an IIFE
goal: |
  Work in `~/lab/closures-and-scope/iife`. Write `setup.ts` that assigns to a `const settings` the result of an IIFE. Inside the IIFE, declare two locals — `const name = "switchyard"` and `const level = 3` — and return `{ tag: name + "-v" + level }`. Then print `settings.tag`.

  Only `settings` should exist outside the IIFE. The output must be exactly:

  ```
  switchyard-v3
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/iife
hints:
  - 'Wrap an arrow function in parentheses and call it: `(() => { ... })()`.'
  - 'Declare `name` and `level` inside the IIFE; they stay private.'
  - 'Return `{ tag: name + "-v" + level }` and read `settings.tag`.'
checks:
  - name: The IIFE result prints the tag
    run: cd /home/learner/lab/closures-and-scope/iife && node setup.ts
    expect: "switchyard-v3"
solution: |
  cd ~/lab/closures-and-scope/iife
  cat > setup.ts <<'EOF'
  const settings = (() => {
    const name = "switchyard"
    const level = 3
    return { tag: name + "-v" + level }
  })()
  console.log(settings.tag)
  EOF
  node setup.ts
```

```task
id: im-module-private
title: Prove a module const is not global
goal: |
  Still in `~/lab/closures-and-scope/iife`, write `priv.ts` that declares a top-level `const token = "abc"`, then prints the `typeof` of `token` as read off `globalThis` — `typeof (globalThis as Record<string, unknown>).token`. End the file with `export {}` so it is treated as a module.

  Because module top-level names are not globals, the output must be exactly:

  ```
  undefined
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/iife
hints:
  - 'Declare `const token = "abc"` at the top level.'
  - 'Read it off the global object: `(globalThis as Record<string, unknown>).token`.'
  - 'Add `export {}` at the end to mark the file a module.'
checks:
  - name: The module const is absent from globalThis
    run: cd /home/learner/lab/closures-and-scope/iife && node priv.ts
    expect: "undefined"
solution: |
  cd ~/lab/closures-and-scope/iife
  cat > priv.ts <<'EOF'
  const token = "abc"
  console.log(typeof (globalThis as Record<string, unknown>).token)
  export {}
  EOF
  node priv.ts
```
