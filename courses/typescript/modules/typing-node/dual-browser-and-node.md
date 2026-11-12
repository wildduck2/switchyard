---
id: dual-browser-and-node
title: "Code that runs in both"
summary: "A lot of TypeScript has to run in two places — the browser and Node — and the two differ: the browser has `window` and `document`, Node has `process`, and the type for each comes from a different place (the DOM library for `window`, `@types/node` for `process`). This lesson writes a runtime check that works in both, shows that `window`-and-`process` code type-checks only when both the DOM lib and the Node types are in scope, and uses web-standard globals like `fetch` and `TextDecoder` that now exist in both runtimes so a single typed function runs everywhere."
minutes: 25
objectives:
  - "Detect the current runtime by feature-checking globals"
  - "Explain that `window` comes from the DOM lib and `process` from `@types/node`"
  - "See the `TS2591` error when Node globals are used without the Node types"
  - "Guard a possibly-absent global with `typeof` and optional chaining"
  - "Prefer web-standard globals like `fetch` and `TextDecoder` for code that runs everywhere"
sources:
  - title: "Node.js: process.versions"
    url: https://nodejs.org/api/process.html#processversions
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
  - title: "TypeScript: the lib compiler option"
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

The same TypeScript file might be bundled into a web page and also run under Node — a validation function, a date formatter, a shared data model. The two runtimes do not offer the same globals. The browser has `window` and `document`; Node has `process` and `Buffer`. Code that wants to work in both asks, at runtime, where it is:

```console runnable
$ mkdir -p ~/lab/typing-node/dual

$ cd ~/lab/typing-node/dual

$ npm install --save-dev @types/node
```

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

Run under Node, there is no `window`, but `process.versions.node` is set, so the function returns `"node"`. The checks are deliberately `typeof x !== "undefined"` rather than just `if (window)` — reading an undeclared global throws a `ReferenceError`, but `typeof` on a missing name is safe and returns `"undefined"`. The second line shows `fetch` is a `function` here: it is now a global in Node too, not just the browser.

## Each global's type has a home

Here is the part that trips people up. That function references `window` *and* `process` in the same file. For it to type-check, the compiler needs the types for both — and they live in different places. `window` and `document` come from the built-in **DOM library**, which the default `lib` setting includes. `process` comes from **`@types/node`**, and only when `node` is in the `types` list, exactly as the Node types lesson showed. Leave the Node types out and the compiler cannot find `process`:

```console runnable
$ tsc --noEmit where.ts
where.ts(3,14): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
where.ts(3,41): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

`window` and `document` raised no error — the DOM lib is in scope by default — but `process` is `TS2591`, twice, because nothing pulled in the Node types. Add them and it compiles:

```console runnable
$ tsc --noEmit --types node where.ts && echo "type-checks"
type-checks
```

So an isomorphic file needs both type sources in scope: the DOM lib for the browser globals and `@types/node` for the Node ones. In a real project you set this once in `tsconfig.json` with `"lib": ["ES2023", "DOM"]` and `"types": ["node"]`, instead of passing flags each time.

```quiz
id: dbn-type-homes
question: "A file references both `window` and `process`. Where do their types come from?"
options:
  - text: "`window` from the built-in DOM library (in the default `lib`), `process` from `@types/node` (only when `node` is in `types`)"
    correct: true
  - "Both from `@types/node`"
  - "Both are built into every tsconfig with no setup"
  - "`window` from `@types/node`, `process` from the DOM library"
explain: "Browser globals like `window` and `document` are declared in the DOM library, part of the default `lib`. Node globals like `process` and `Buffer` come from `@types/node`, and TypeScript 7 includes them only when `node` is listed in the `types` field."
```

## Prefer the globals both runtimes share

Rather than branch on the runtime everywhere, lean on the globals that are now standard in both. `fetch` is one. `TextDecoder` — which turns bytes into text — is another, and unlike Node's `Buffer` it exists in the browser too, so a function built on it runs in either place unchanged:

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

The bytes `84` and `83` decode to `TS`, and `TextDecoder` is a `function` under Node — the same code would decode the same bytes in a browser. `TextDecoder`, `TextEncoder`, `fetch`, `URL`, `structuredClone` and `AbortController` are all web-standard globals that modern Node provides, and they are typed by the DOM lib, so one typed function covers both runtimes. Reach for a runtime check only for the genuinely platform-specific parts, like reading a file (`process`/`fs` in Node) or touching the page (`document` in the browser).

```quiz
id: dbn-shared-globals
question: "Why prefer `TextDecoder` over Node's `Buffer` for turning bytes into text in isomorphic code?"
options:
  - text: "`TextDecoder` is a web standard available in both the browser and Node, so the same code runs in either; `Buffer` is Node-only"
    correct: true
  - "`Buffer` cannot decode UTF-8"
  - "`TextDecoder` is faster in every case"
  - "`Buffer` is not typed by `@types/node`"
explain: "`TextDecoder` is a web-standard global present in browsers and modern Node, typed by the DOM lib. `Buffer` exists only in Node, so code that uses it will not run in a browser. For code meant for both runtimes, the shared standard global is the portable choice."
```

```mistakes
- **Reading a global without a `typeof` guard.** `if (window)` throws `ReferenceError` in Node, where `window` is undeclared. Use `typeof window !== "undefined"`.
- **Expecting `process` to type-check with only the DOM lib.** Browser globals come from the DOM lib; Node globals need `@types/node` in the `types` field. A file using both needs both in scope.
- **Reaching for `Buffer` in code meant for the browser.** It is Node-only. Use `Uint8Array`, `TextDecoder`/`TextEncoder` and other web standards for portable code.
- **Branching on the runtime for things both now support.** `fetch`, `URL` and `structuredClone` are globals in both. A runtime check there is dead weight; just call them.
```

## Practice

```task
id: dbn-detect
title: Report the runtime
goal: |
  Work in `~/lab/typing-node/dual-practice`. Write `report.ts` with a function `runtimeName(): string` that returns `"node"` when `process.versions.node` is set and `"other"` otherwise, then prints `running on: <name>`. Under Node it must print:

  ```
  running on: node
  ```

  The file must also type-check with the Node types in scope.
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
  Still in `~/lab/typing-node/dual-practice`, write `portable.ts` that decodes the byte array `[104, 105]` to text with `TextDecoder` (not `Buffer`, so it would work in a browser too) and prints it:

  ```
  text: hi
  ```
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
