---
id: dual-browser-and-node
title: "Code that runs in both"
summary: "A lot of TypeScript has to run in two places, the browser and Node, and the two differ. The browser has `window` and `document`, Node has `process`, and the types for each come from a different place. `window` comes from the DOM library, and `process` comes from `@types/node`. This lesson writes a runtime check that works in both and shows that code using `window` and `process` type-checks only when both the DOM lib and the Node types are in scope. It then uses web-standard globals such as `fetch` and `TextDecoder`, which exist in both runtimes, so that a single typed function runs everywhere."
minutes: 25
objectives:
  - "Detect the current runtime by feature-checking globals"
  - "Explain that `window` comes from the DOM lib and `process` from `@types/node`"
  - "See the `TS2591` error when Node globals are used without the Node types"
  - "Guard a global that may be missing with `typeof` and optional chaining"
  - "Prefer web-standard globals such as `fetch` and `TextDecoder` for code that runs everywhere"
sources:
  - title: "Node.js: process.versions"
    url: https://nodejs.org/api/process.html#processversions
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
  - title: "TSConfig Reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
resources:
  - title: "MDN: fetch()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/fetch
    kind: reference
    note: "The HTTP client that is now a global in both the browser and Node, so one typed call works in either."
  - title: "MDN: Optional chaining (?.)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining
    kind: reference
    note: "The `?.` used to read `process.versions?.node` without crashing when `process` is absent."
---

## Two runtimes, different globals

The same TypeScript file might be bundled into a web page and also run under Node. A validation function, a date formatter and a shared data model are common examples. The two runtimes do not offer the same globals. The browser has `window` and `document`, and Node has `process` and `Buffer`. Code that wants to work in both asks at runtime where it is:

```console runnable
$ mkdir -p ~/lab/typing-node/dual

$ cd ~/lab/typing-node/dual

$ npm install --save-dev @types/node
```

As in the earlier lessons, npm installs `@types/node` into `~/lab`, or reports that it is `up to date` when an earlier lesson already installed it.

```console runnable
$ cat > where.ts <<'EOF'
function currentRuntime(): "node" | "browser" | "unknown" {
  if (typeof window !== "undefined" && typeof document !== "undefined") return "browser"
  if (typeof process !== "undefined" && process.versions?.node) return "node"
  return "unknown"
}

console.log("runtime:", currentRuntime())
console.log("has fetch:", typeof fetch)
EOF

$ node where.ts
runtime: node
has fetch: function
```

Under Node, there is no `window`, but `process.versions.node` is set, so the function returns `"node"`. The checks use `typeof x !== "undefined"` on purpose, rather than `if (window)`. Reading an undeclared global throws a `ReferenceError`, but `typeof` on a missing name is safe and returns `"undefined"`. The second line shows that `fetch` is a `function` here, because it is a global in Node as well as in the browser.

## The types for each global have a home

This part trips people up. That function references `window` and `process` in the same file. For it to type-check, the compiler needs the types for both, and they live in different places. `window` and `document` come from the built-in DOM library, which the default `lib` setting includes. `process` comes from `@types/node`, and only when `node` is in the `types` list, as the first lesson of this module showed. Leave the Node types out, and the compiler cannot find `process`:

```console runnable
$ tsc --noEmit where.ts
where.ts(3,14): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
where.ts(3,41): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

Both errors are on line 3. Column 14 is the `process` after `typeof`, and column 41 is the `process` in `process.versions`. `window` and `document` raised no error, because the DOM lib is in scope by default. `process` is `TS2591` twice, because nothing pulled in the Node types. The message even tells you which package to install. Add the Node types, and it compiles:

```console runnable
$ tsc --noEmit --types node where.ts && echo "type-checks"
type-checks
```

`tsc` prints `type-checks` only when it reports no errors. So a file that runs in both places needs both type sources in scope, the DOM lib for the browser globals and `@types/node` for the Node ones. In a real project, you set this once in `tsconfig.json` with `"lib": ["ES2023", "DOM"]` and `"types": ["node"]`, instead of passing flags each time.

```quiz
id: dbn-type-homes
question: "A file references both `window` and `process`. Where do their types come from?"
options:
  - text: "From two places, because `window` is in the default DOM lib and `process` needs `node` in `types`"
    correct: true
  - "From `@types/node` alone, because it declares the browser globals too"
  - "From nowhere extra, because every tsconfig has both with no setup"
  - "From swapped places, because `window` is in `@types/node` and `process` is in the DOM lib"
explain: "Browser globals such as `window` and `document` are declared in the DOM library, which is part of the default `lib`. Node globals such as `process` and `Buffer` come from `@types/node`, and TypeScript 7 includes them only when `node` is listed in the `types` field."
```

## Prefer the globals both runtimes share

Rather than branch on the runtime everywhere, lean on the globals that are standard in both. `fetch` is one. `TextDecoder`, which turns bytes into text, is another. Unlike the `Buffer` of Node, it exists in the browser too, so a function built on it runs in either place unchanged:

```console runnable
$ cat > decode.ts <<'EOF'
const bytes = new Uint8Array([84, 83])
const text = new TextDecoder().decode(bytes)
console.log("decoded:", text)
console.log("has TextDecoder:", typeof TextDecoder)
EOF

$ node decode.ts
decoded: TS
has TextDecoder: function
```

The bytes `84` and `83` decode to `TS`, and `TextDecoder` is a `function` under Node. The same code would decode the same bytes in a browser. `TextDecoder`, `TextEncoder`, `fetch`, `URL`, `structuredClone` and `AbortController` are all web-standard globals that modern Node provides. The DOM lib types them, so one typed function covers both runtimes. Use a runtime check only for the parts that belong to one platform, such as reading a file with `fs` in Node or changing the page with `document` in the browser.

```quiz
id: dbn-shared-globals
question: "Why prefer `TextDecoder` over the `Buffer` of Node for turning bytes into text in code that runs in both places?"
options:
  - text: "Portability, because `TextDecoder` exists in the browser and in Node, and `Buffer` exists only in Node"
    correct: true
  - "Correctness, because `Buffer` cannot decode UTF-8"
  - "Speed, because `TextDecoder` is faster in every case"
  - "Typing, because `@types/node` does not declare `Buffer`"
explain: "`TextDecoder` is a web-standard global in browsers and modern Node, and the DOM lib types it. `Buffer` exists only in Node, so code that uses it will not run in a browser. For code meant for both runtimes, the shared standard global is the portable choice."
```

```mistakes
- **Reading a global without a `typeof` guard.** `if (window)` throws `ReferenceError` in Node, where `window` is undeclared. Use `typeof window !== "undefined"`.
- **Expecting `process` to type-check with only the DOM lib.** Browser globals come from the DOM lib, and Node globals need `@types/node` in the `types` field. A file that uses both needs both in scope.
- **Reaching for `Buffer` in code meant for the browser.** It exists only in Node. Use `Uint8Array`, `TextDecoder`, `TextEncoder` and other web standards for portable code.
- **Branching on the runtime for things both support.** `fetch`, `URL` and `structuredClone` are globals in both. A runtime check there does nothing useful, so call them directly.
```

## Practice

```task
id: dbn-detect
title: Report the runtime
goal: |
  Work in `~/lab/typing-node/dual-practice`. Write `report.ts` with a function `runtimeName(): string` that returns `"node"` when `process.versions.node` is set and `"other"` otherwise. The file prints `running on:` followed by the name.

  One check runs `tsc --noEmit --types node report.ts`, which must report no errors. Another runs `node report.ts`, which must print exactly:

  ```
  running on: node
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/dual-practice
  cd /home/learner/lab/typing-node/dual-practice
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - 'Guard with `typeof process !== "undefined" && process.versions?.node`.'
  - 'Return `"node"` or `"other"` from the function.'
  - 'Print `running on:` followed by the returned name.'
checks:
  - name: It type-checks against the Node types
    run: cd /home/learner/lab/typing-node/dual-practice && tsc --noEmit --types node report.ts && echo ok
    expect: ok
  - name: It reports node under Node
    run: cd /home/learner/lab/typing-node/dual-practice && node report.ts
    expect: 'running on: node'
solution: |
  cd ~/lab/typing-node/dual-practice
  npm install --save-dev @types/node
  cat > report.ts <<'EOF'
  function runtimeName(): string {
    if (typeof process !== "undefined" && process.versions?.node) return "node"
    return "other"
  }
  console.log("running on:", runtimeName())
  EOF
  tsc --noEmit --types node report.ts && echo ok
  node report.ts
```

```task
id: dbn-portable-decode
title: Decode bytes the portable way
goal: |
  Work in `~/lab/typing-node/dual-practice`. Write `portable.ts` that decodes the byte array `[104, 105]` to text with `TextDecoder` and prints it. Do not use `Buffer`, so that the code would work in a browser too.

  One check runs `node portable.ts`, which must print exactly:

  ```
  text: hi
  ```

  Another looks for `TextDecoder` in `portable.ts` and makes sure that `Buffer` does not appear.
setup: |
  mkdir -p /home/learner/lab/typing-node/dual-practice
  cd /home/learner/lab/typing-node/dual-practice
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - 'Build a `new Uint8Array([104, 105])`.'
  - 'Decode with `new TextDecoder().decode(bytes)`.'
  - 'Print `text:` followed by the decoded string.'
checks:
  - name: It decodes without Buffer
    run: cd /home/learner/lab/typing-node/dual-practice && node portable.ts
    expect: 'text: hi'
  - name: It uses TextDecoder, not Buffer
    run: cd /home/learner/lab/typing-node/dual-practice && grep -q TextDecoder portable.ts && ! grep -q Buffer portable.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typing-node/dual-practice
  cat > portable.ts <<'EOF'
  const bytes = new Uint8Array([104, 105])
  const text = new TextDecoder().decode(bytes)
  console.log("text:", text)
  EOF
  node portable.ts
```
