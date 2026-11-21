---
id: the-dom-lib
title: The DOM lib
summary: "The objects of the browser, such as `document`, `window`, every `HTMLElement`, `fetch` and the events, are not part of the language. A declaration library called `dom`, which ships with TypeScript, describes them. This lesson shows that `dom` is in the default `lib` set of the compiler, so browser code type-checks with no setup. It then turns the library off with `--lib es2025` and shows that `document`, `window` and `console` become unknown names. Finally, it runs a DOM file under Node to show that the `dom` library is types only. It promises that the browser will provide these objects, and in Node they do not exist."
minutes: 24
objectives:
  - "Explain that the DOM types come from a `lib` named `dom`, not from the language"
  - "Confirm that `dom` is in the default `lib` set of the compiler"
  - "Turn the DOM types off with `--lib` and read the errors"
  - "Set `lib` by hand when the default no longer fits"
  - "Explain that the DOM lib is types only and does not make `document` exist at runtime"
sources:
  - title: "TSConfig Reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
  - title: "TypeScript Handbook: Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
  - title: "MDN: Web APIs"
    url: https://developer.mozilla.org/en-US/docs/Web/API
---

## The DOM is a library, not the language

Nothing in the TypeScript language knows what a `document` is. The core language is the type system and the JavaScript that it checks, and it has no built-in idea of a web page. What TypeScript does have is a set of *declaration libraries*, bundled `.d.ts` files that each describe an environment. One of them, named `dom`, describes the browser. It covers `document`, `window`, every `HTMLElement` and its subclasses, the events, `fetch`, `localStorage` and the rest of the Web APIs. When you write browser code and it type-checks, the `dom` library is doing the work.

The compiler decides which libraries to load from the `lib` setting, which [[ambient-and-global-types]] introduced. Most code in this course never sets `lib`, and browser globals still work there, because the default `lib` already includes `dom`. Write a small page script and check it with nothing configured:

```console runnable
$ mkdir -p ~/lab/the-dom-types/dom-lib

$ cd ~/lab/the-dom-types/dom-lib

$ cat > page.ts <<'EOF'
const heading = document.querySelector("h1")
if (heading) {
  heading.textContent = "Hello"
}
window.addEventListener("resize", () => console.log(window.innerWidth))
EOF

$ tsc --noEmit page.ts

$ echo "exit $?"
exit 0
```

Every one of `document`, `window`, `querySelector`, `textContent`, `addEventListener` and `console` is resolved, and `tsc` exits `0`. The default `lib` for a modern target includes two groups. One is the latest ECMAScript library, with the built-ins of the language, such as `Array`, `Promise` and `Map`. The other is `dom`, for the browser. That second group is why this worked.

## Turn the DOM off and see the names disappear

The clearest way to see that these names come from a library is to remove it. The `--lib` flag replaces the default set with the libraries that you name. Ask for only the language library, `es2025`, with no `dom`:

```console runnable
$ tsc --noEmit --lib es2025 page.ts
page.ts(1,17): error TS2584: Cannot find name 'document'. Do you need to change your target library? Try changing the 'lib' compiler option to include 'dom'.
page.ts(5,1): error TS2304: Cannot find name 'window'.
page.ts(5,41): error TS2584: Cannot find name 'console'. Do you need to change your target library? Try changing the 'lib' compiler option to include 'dom'.
page.ts(5,53): error TS2304: Cannot find name 'window'.
```

There are four errors. `(1,17)` points at `document` on line 1, `(5,1)` and `(5,53)` point at the two uses of `window` on line 5, and `(5,41)` points at `console`. Without `dom`, `document` and `window` are unknown names. `TS2584` even names the fix, which is to include `dom`, while `TS2304` is the plain unknown name error. `console` disappears too, because it is not a built-in of the language. It is a Web API, and the DOM lib is where TypeScript declares it. Node provides its own `console`, but that is a different declaration, from the Node types. Put `dom` back by name, and the errors go away:

```console runnable
$ tsc --noEmit --lib es2025,dom page.ts

$ echo "exit $?"
exit 0
```

`--lib es2025,dom` names both halves of the default by hand, and the file is clean again. You rarely write `lib` on the command line, because it usually lives in `tsconfig.json`, which [[tsconfig-in-depth]] covers. The mechanism is the same. `lib` is a list of declaration libraries, and `dom` is the one that describes the browser to the compiler.

```quiz
id: dom-lib-source
question: "Where do `document`, `window` and `fetch` come from, as far as the type checker is concerned?"
options:
  - text: "A declaration library named `dom`, because the default `lib` set includes it"
    correct: true
  - "The TypeScript language itself, because they are keywords"
  - "A package that you install, because browser types are not bundled"
  - "The `@types/dom` package on npm, because every environment has an `@types` package"
explain: "The bundled `dom` declaration library describes the browser globals, and the compiler loads it by default. They are not keywords of the language, and there is no `@types/dom` to install, because the library ships with TypeScript."
```

## Types only: the DOM does not exist in Node

This part catches people out. Type-checking a DOM file succeeds because the `dom` library promises that these objects will be there. It is a promise about the runtime, not a guarantee that the compiler can keep. The `dom` library describes the browser, but it does not turn your program into one. Run the file under Node, where there is no `document`, and the promise breaks:

```console
$ cat > run.ts <<'EOF'
const title = document.querySelector("h1")
console.log(title?.textContent)
EOF

$ node run.ts
file:///home/learner/lab/the-dom-types/dom-lib/run.ts:1
const title = document.querySelector("h1")
              ^

ReferenceError: document is not defined
    at Object.<anonymous> (file:///home/learner/lab/the-dom-types/dom-lib/run.ts:1:15)
    at Module._compile (node:internal/modules/cjs/loader:1929:14)
    at Object..js (node:internal/modules/cjs/loader:2060:10)
    at Module.load (node:internal/modules/cjs/loader:1651:32)
    at Module._load (node:internal/modules/cjs/loader:1443:12)
    at wrapModuleLoad (node:internal/modules/cjs/loader:261:19)
    at Module.executeUserEntryPoint [as runMain] (node:internal/modules/run_main:154:5)
    at node:internal/main/run_main_module:33:47

Node.js v24.22.2
```

The first three lines show the file and line 1, with a caret under `document`. Then comes the error, `ReferenceError: document is not defined`. The first `at` line repeats the place, `run.ts:1:15`, which is line 1, column 15. The other `at` lines are the Node module loader that was running the file, and the last line is the Node version.

The file type-checked a moment ago, yet it throws as soon as it runs. That is not a contradiction. The `dom` library is a set of types, and types are erased before the code runs. If you include `dom` and then run the code somewhere without a DOM, the types described an environment that you are not in. DOM code belongs in a browser, or in an environment that imitates one, such as jsdom. Node code uses the Node types instead, which [[typing-node]] covers. Code that must run in both places is a real problem with a real answer, and [[typed-forms-and-events]] and [[typing-node]] both return to it.

```quiz
id: dom-lib-runtime
question: "A `.ts` file that uses `document` type-checks cleanly, then throws `ReferenceError: document is not defined` when you run it with `node`. Why?"
options:
  - text: "The `dom` lib is types only, because it promises that `document` exists, and under Node it does not"
    correct: true
  - "The file has a syntax error, because the compiler missed part of the file"
  - "`node` cannot run TypeScript, because it needs a compiled `.js` file"
  - "`document` must be imported first, because globals need an import"
explain: "The DOM library describes the browser environment but cannot create it. Types are erased before the code runs, so DOM code fails outside a browser even though it type-checked. Choose the lib that matches where the code will run."
```

## Browser-only, and when to say so

Because `dom` is on by default, most browser code type-checks with no setup, and that is the right default for front-end projects. But the default is a choice that you can override. A pure Node service has no DOM. Including `dom` there lets you write `document.querySelector` with no warning until it crashes at runtime. Such projects set `lib` to the language library, add the Node types and leave `dom` out, so the compiler stops you from using browser globals that will not be there.

So the rule is that the `lib` should match the environment that the code runs in. The default suits the browser. When you target Node, drop `dom`. When you target both, you limit yourself to the APIs that exist in each, which the rest of this part of the course builds toward.

```mistakes
- **Thinking that `document` is a language feature.** It comes from the `dom` declaration library. Remove that library, and the name is unknown. The language itself knows only the built-ins of JavaScript.
- **Believing that a clean type check means the code runs anywhere.** The `dom` lib promises a browser. Run the same file under Node, and it throws `ReferenceError: document is not defined`, because the types described an environment that you were not in.
- **Leaving `dom` on in a pure Node project.** You get no warning when you call a browser API that Node lacks, and the mistake shows up at runtime. Set `lib` to leave out `dom` there.
- **Looking for `@types/dom` on npm.** There is none. The `dom` library ships inside TypeScript, and you select it through `lib` instead of installing it.
```

## Practice

```task
id: dom-lib-default-on
title: Prove the DOM lib is on by default
goal: |
  Work in `~/lab/the-dom-types/dom-lib`. Write `widget.ts` that reads `document.title` into a `const` and calls `document.querySelector("main")`. Type-check it with a bare `tsc --noEmit` and no `lib` set, which shows that `dom` is in the default library set.

  One check runs `tsc --noEmit widget.ts`, which must report no errors.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/dom-lib
hints:
  - 'Use `document.title` and `document.querySelector("main")`, with no `lib` flag.'
  - 'A clean `tsc --noEmit` prints nothing and exits 0.'
  - 'The check adds `&& echo clean`, so it prints `clean` only when `tsc` succeeds.'
checks:
  - name: The browser code type-checks with no lib configured
    run: cd /home/learner/lab/the-dom-types/dom-lib && tsc --noEmit widget.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/the-dom-types/dom-lib
  cat > widget.ts <<'EOF'
  const current = document.title
  const main = document.querySelector("main")
  console.log(current, main)
  EOF
  tsc --noEmit widget.ts && echo clean
```

```task
id: dom-lib-off
title: Turn the DOM off and see it fail
goal: |
  Work in `~/lab/the-dom-types/dom-lib`, with the `widget.ts` from the previous task. Type-check it with `--lib es2025`, which is the language library only, with no `dom`. The compiler now rejects the file, because `document` is unknown.

  One check runs `tsc --noEmit --lib es2025 widget.ts` and looks for `TS2584`, the error that names the `dom` fix.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/dom-lib
hints:
  - 'Run `tsc --noEmit --lib es2025 widget.ts`.'
  - 'The error code for an unknown name that a library would fix is `TS2584`.'
  - 'Search the output for `TS2584` with `grep` to confirm the failure.'
checks:
  - name: Without dom, document is an unknown name
    run: cd /home/learner/lab/the-dom-types/dom-lib && tsc --noEmit --lib es2025 widget.ts 2>&1 | grep -q 'TS2584' && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/dom-lib
  cat > widget.ts <<'EOF'
  const current = document.title
  const main = document.querySelector("main")
  console.log(current, main)
  EOF
  tsc --noEmit --lib es2025 widget.ts 2>&1 | grep -q 'TS2584' && echo ok
```
