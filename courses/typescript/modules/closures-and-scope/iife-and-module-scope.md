---
id: iife-and-module-scope
title: "IIFE and module scope"
summary: "There are two ways to keep code from leaking into a shared scope. An immediately invoked function expression, or IIFE, is a function that you define and call at once, so that setup runs one time inside a private scope. Module scope is the modern replacement, where the top-level names of each file belong to that file alone. This lesson builds an IIFE that computes a value and hides its intermediate variables, and explains the module pattern that IIFEs made possible before ES modules existed. Then it shows that two modules can declare the same top-level name without a clash, and that a module's top-level `const` does not become a property of `globalThis`. That is why you need an IIFE far less often now."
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
  - title: "MDN: JavaScript Modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
resources:
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
    kind: reference
    note: "The reference for the global object. This lesson reads a property from it to show that a module's top-level `const` did not become a property of the global object."
  - title: "MDN: function Expression (Using an Immediately Invoked Function Expression)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/function#using_an_immediately_invoked_function_expression_iife
    kind: docs
    note: "The reference for function expressions. It notes that a statement cannot begin with the `function` keyword, which is why an IIFE needs its wrapping parentheses, and its examples include the module pattern and the `var` loop fix from the-loop-variable-trap lesson."
---

## An IIFE runs once in its own scope

An *immediately invoked function expression*, or IIFE, is a function that you define and call in the same expression. The parentheses around the function make it an expression, and the `()` after them calls it at once:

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

The arrow function runs at once, and `config` holds its return value, `{ url: "localhost:8080" }`, so the output is `localhost:8080`. What matters is what happens to `host` and `port`. They live only inside the scope of the IIFE and are gone as soon as it returns. Nothing outside can see them, so the surrounding scope gains one name, `config`, and none of the intermediate variables used to build it. An IIFE is a private scope for setup work that you use once and throw away.

The older form wraps a plain `function` in parentheses, `(function () { ... })()`, and the arrow version above is the same idea in modern syntax. Both define a function and call it once.

```quiz
id: im-iife-scope
question: "After the IIFE runs, which names exist in the surrounding scope?"
options:
  - text: "Only `config`, because `host` and `port` were local to the IIFE and are gone"
    correct: true
  - "`config`, `host` and `port`, because an IIFE runs in the surrounding scope"
  - "None, because an IIFE returns nothing"
  - "`host` and `port` but not `config`, because the IIFE's locals are hoisted out of it"
explain: "The body of the IIFE is its own scope. `host` and `port` exist only inside it and are gone when it returns. The surrounding scope gains only `config`, the value that the IIFE returned, which is the privacy an IIFE exists to provide."
```

## The module pattern it enabled

Before JavaScript had modules, every script shared one global scope, and an IIFE was the standard way to get privacy. You wrapped a library in one, kept its internals as local variables and returned a single object of public methods. That is the *module pattern*:

```ts
const Calculator = (() => {
  let total = 0
  return {
    add(n: number) { total += n },
    result() { return total },
  }
})()
```

`total` is private. The returned methods closed over it, and nothing outside can reach it, which is the closure privacy from the closures lesson. `Calculator` is the one global that the library adds. For years before ES modules arrived in 2015, this was how libraries kept their names out of the global scope, and you will see it often in older code.

## Module scope replaces it

Modern JavaScript gives every file its own scope. In an ES module, top-level declarations are local to that module. They are not global, and no other file can see them unless you `export` and `import` them. Two modules can declare the same name with no clash:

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

Both files declare `const version`, and nothing clashes. `label` in `mod-a` closed over the `version` of its own file, `"A-1.0"`, while the `version` in `mod-b` is a separate binding, `"B-2.0"`. The top level of each module is private to it. That is the isolation an IIFE gave by hand, now built into the file. The example runs with `tsx` instead of `node`, because `node` needs the full file name in a relative import and fails on `"./mod-a"` with `ERR_MODULE_NOT_FOUND`. [[modules]] covers that detail.

`globalThis` is the global object. Asking it for a top-level name shows whether the name became a property of the global object:

```console runnable
$ cat > modglobal.ts <<'EOF'
const secret = "hidden"
console.log(typeof (globalThis as Record<string, unknown>).secret)
export {}
EOF

$ node modglobal.ts
(node:26305) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/closures-and-scope/iife/modglobal.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
undefined
```

The first four lines are a warning that Node writes to stderr, and only the last line, `undefined`, comes from the program. The `package.json` in `~/lab` has no `type` field, so Node first tries to run the file as CommonJS. The `export {}` line is not valid CommonJS, so Node runs the file again as an ES module and warns that the second parse costs time. A `"type": "module"` field in that `package.json` would remove the warning, and [[typing-node]] covers that field.

`secret` is a top-level `const` in a module, and `globalThis.secret` is `undefined`, so the binding did not become a property of the global object. This check alone does not prove that the name is private, because a top-level `const` never becomes a property of `globalThis`, even in a script. `node` prints `undefined` for this file without the `export {}` line too. What makes the name private is that the file is a module. The `export {}` line marks it as one for TypeScript, which treats a file with no `import` or `export` as a script. All script files share one global scope, so two script files that both declare `const version` fail to compile with `TS2451: Cannot redeclare block-scoped variable 'version'`. [[modules]] covers the rule that tells a module from a script.

This is why the IIFE wrapper is rarely needed now, because the module itself is the private scope. Use an IIFE today only for a one-off inline computation like the first example, not to isolate a whole file, which is already isolated.

```quiz
id: im-module-scope
question: "Two ES modules each declare `const version` at the top level. What happens?"
options:
  - text: "Nothing goes wrong, because the top-level scope of each module is its own, so the two `version` bindings are independent"
    correct: true
  - "A redeclaration error, because `const` names must be unique across the program"
  - "The second module overwrites the first one's `version`, because the later import wins"
  - "Both become properties of `globalThis`, because top-level names are global"
explain: "Module scope makes the top level of every file private to that file. The two `version` declarations are separate bindings in separate scopes. They cannot see each other unless they are exported and imported, and neither is a global."
```

```mistakes
- **Forgetting the wrapping parentheses on an IIFE.** `function () {}()` is a syntax error, because a statement cannot begin with the `function` keyword. Wrap the function to make it an expression, as in `(function () {})()` or `(() => {})()`.
- **Wrapping a whole module in an IIFE out of habit.** The module is already its own scope, so the wrapper adds nothing. Keep IIFEs for small inline computations.
- **Expecting a module's top-level `const` to be a global.** It is local to the module. `globalThis` does not have it, and other files cannot see it without an `import`.
- **Running a module with extensionless relative imports under bare `node`.** `node` needs the full file name, so `import { label } from "./mod-a"` fails with `ERR_MODULE_NOT_FOUND`. Use `tsx`, or compile first.
```

## Practice

```task
id: im-iife
title: Hide setup work in an IIFE
goal: |
  Work in `~/lab/closures-and-scope/iife`. Write `setup.ts` with a `const settings` that holds the result of an IIFE. Inside the IIFE, declare two local constants, `const name = "switchyard"` and `const level = 3`, and return `{ tag: name + "-v" + level }`. Then print `settings.tag`. Only `settings` exists outside the IIFE.

  The output of `node setup.ts` must be exactly:

  ```
  switchyard-v3
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/iife
hints:
  - 'Wrap an arrow function in parentheses and call it: `(() => { ... })()`.'
  - 'Declare `name` and `level` inside the IIFE, so that they stay private.'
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
  Work in `~/lab/closures-and-scope/iife`. Write `priv.ts` with three parts:

  - A top-level `const token = "abc"`.
  - A line that prints `typeof (globalThis as Record<string, unknown>).token`.
  - The line `export {}` at the end, so that the file is a module.

  A module's top-level names never become properties of the global object, so the output of `node priv.ts` must be exactly:

  ```
  undefined
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/iife
hints:
  - 'Declare `const token = "abc"` at the top level.'
  - 'Read it from the global object with `(globalThis as Record<string, unknown>).token`.'
  - 'Add `export {}` at the end to mark the file as a module.'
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
