---
id: the-dom-lib
title: The DOM lib
summary: "The browser's objects — `document`, `window`, every `HTMLElement`, `fetch` and the events — are not part of the language; they are described by a declaration library called `dom` that TypeScript ships. This lesson shows that `dom` is in the compiler's default `lib` set, so browser code type-checks out of the box, then turns the library off with `--lib es2025` to watch `document` and `fetch` vanish, and finally runs a DOM file under Node to prove the hard truth underneath: the `dom` library is *types only* — it promises the browser will provide these objects, and in Node it does not."
minutes: 24
objectives:
  - "Explain that the DOM types come from a `lib` named `dom`, not from the language"
  - "Confirm `dom` is in the compiler's default `lib` set"
  - "Turn the DOM types off with `--lib` and read the resulting errors"
  - "Set `lib` explicitly when the default no longer fits"
  - "Know that the DOM lib is types only — it does not make `document` exist at runtime"
sources:
  - title: "TypeScript Handbook: The lib option"
    url: https://www.typescriptlang.org/tsconfig/#lib
  - title: "TypeScript Handbook: Compiler options (target and lib)"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
  - title: "MDN: Web APIs"
    url: https://developer.mozilla.org/en-US/docs/Web/API
---

## The DOM is a library, not the language

Nothing in the TypeScript language knows what a `document` is. The core language is the type system and the JavaScript it checks; it has no built-in idea of a web page. What it *does* have is a set of **declaration libraries** — bundled `.d.ts` files that describe an environment — and one of them, named `dom`, describes the browser: `document`, `window`, every `HTMLElement` and its subclasses, the events, `fetch`, `localStorage`, and the rest of the Web APIs. When you write browser code and it type-checks, that is the `dom` library doing the work.

The compiler decides which libraries to load from the `lib` setting. You have not set `lib` once in this course, and browser globals still would have worked — because the default `lib` already includes `dom`. Write a small page script and check it with nothing configured:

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

`document`, `window`, `querySelector`, `textContent`, `addEventListener`, `console` — every one of those is resolved, and `tsc` exits `0`. The default `lib` for a modern target includes two groups: the latest ECMAScript library (the language's own built-ins — `Array`, `Promise`, `Map`) and `dom` (the browser). That second group is why this worked.

## Turn the DOM off and watch it vanish

The clearest way to see that these names come from a *library* is to remove it. The `--lib` flag replaces the default set with exactly what you name. Ask for only the language library, `es2025`, with no `dom`:

```console runnable
$ tsc --noEmit --lib es2025 page.ts
page.ts(1,17): error TS2584: Cannot find name 'document'. Do you need to change your target library? Try changing the 'lib' compiler option to include 'dom'.
page.ts(5,1): error TS2304: Cannot find name 'window'.
page.ts(5,41): error TS2584: Cannot find name 'console'. Do you need to change your target library? Try changing the 'lib' compiler option to include 'dom'.
page.ts(5,53): error TS2304: Cannot find name 'window'.
```

Without `dom`, `document` and `window` are unknown names — `TS2584` even spells out the fix: *include `dom`*. Note that `console` disappears too: it is not a language built-in, it is a Web API, and the DOM lib is where TypeScript declares it. (Node provides its own `console`; that is a different declaration, from the Node types.) Put `dom` back, explicitly, and the errors go away:

```console runnable
$ tsc --noEmit --lib es2025,dom page.ts

$ echo "exit $?"
exit 0
```

`--lib es2025,dom` names both halves of the default by hand, and the file is clean again. You rarely write `lib` on the command line — it lives in `tsconfig.json`, the subject of [[tsconfig-in-depth]] — but the mechanism is the same: `lib` is a list of declaration libraries, and `dom` is the one that makes the browser real to the compiler.

```quiz
id: dom-lib-source
question: "Where do `document`, `window` and `fetch` come from, as far as the type checker is concerned?"
options:
  - text: "A declaration library named `dom`, included in the default `lib` set"
    correct: true
  - "The TypeScript language itself — they are keywords"
  - "A package you must `npm install` before they resolve"
  - "The `@types/dom` package on npm"
explain: "The browser globals are described by the bundled `dom` declaration library, which the compiler loads by default for a browser-ready target. They are not language keywords, and there is no `@types/dom` to install — the library ships with TypeScript."
```

## Types only: the DOM does not exist in Node

Here is the part that trips people up. Type-checking a DOM file succeeds because the `dom` library *promises* these objects will be there. It is a promise about the runtime, not a guarantee the compiler can keep. The `dom` library describes the browser; it does not *make* you a browser. Run the file under Node, where there is no `document`, and the promise breaks:

```console
$ cat > run.ts <<'EOF'
const title = document.querySelector("h1")
console.log(title?.textContent)
EOF

$ node run.ts
/home/learner/lab/the-dom-types/dom-lib/run.ts:1
const title = document.querySelector("h1")
              ^
ReferenceError: document is not defined
```

The file type-checked a moment ago, yet it throws `ReferenceError: document is not defined` the instant it runs. That is not a contradiction — it is the whole point. The `dom` library is a set of types, and types are erased before the code runs. If you include `dom` and then run the code somewhere without a DOM, the types were telling you about an environment you are not in. DOM code belongs in a browser (or a browser-like environment such as jsdom); Node code uses the Node types instead, which [[typing-node]] covers. Writing code that must run in *both* is a real problem with a real answer, and [[typed-forms-and-events]] and [[typing-node]] both return to it.

```quiz
id: dom-lib-runtime
question: "A `.ts` file that uses `document` type-checks cleanly, then throws `ReferenceError: document is not defined` when you run it with `node`. Why?"
options:
  - text: "The `dom` lib provides types only; it promises `document` exists at runtime, and under Node it does not"
    correct: true
  - "The file has a syntax error the compiler missed"
  - "`node` cannot run TypeScript at all"
  - "`document` must be imported before use"
explain: "The DOM library describes the browser environment but cannot create it. Types are erased at runtime, so running DOM code outside a browser fails even though it type-checked. Choose the lib that matches where the code will actually run."
```

## Browser-only, and when to say so

Because `dom` is on by default, most browser code *just works*, and that is the right default for front-end projects. But the default is a choice you can override. A pure Node service has no DOM; including `dom` there lets you write `document.querySelector` and get no warning until it crashes at runtime. Such projects set `lib` to the language library plus the Node types and leave `dom` out, so the compiler stops you from reaching for browser globals that will not be there.

So the rule is simple: the `lib` should match the environment the code runs in. The default suits the browser. When you target Node, drop `dom`. When you target both, you narrow to the APIs that exist in each — a discipline this part of the course builds toward.

```mistakes
- **Thinking `document` is a language feature.** It comes from the `dom` declaration library. Remove that library and the name is unknown. The language proper knows only JavaScript's own built-ins.
- **Believing a clean type-check means the code will run anywhere.** The `dom` lib promises a browser. Run the same file under Node and `document is not defined` — the types described an environment you were not in.
- **Leaving `dom` on in a pure Node project.** You get no warning when you call a browser API that Node lacks, and the mistake surfaces at runtime. Set `lib` to exclude `dom` there.
- **Looking for `@types/dom` on npm.** There is none — the `dom` library ships inside TypeScript and is selected through `lib`, not installed.
```

## Practice

```task
id: dom-lib-default-on
title: Prove the DOM lib is on by default
goal: |
  Work in `~/lab/the-dom-types/dom-lib`. Write `widget.ts` that reads `document.title` into a `const` and calls `document.querySelector("main")`. Confirm it type-checks under a bare `tsc --noEmit` with no `lib` set — proof that `dom` is in the default library set.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/dom-lib
hints:
  - 'Use `document.title` and `document.querySelector("main")`; no `lib` flag.'
  - 'A clean `tsc --noEmit` prints nothing and exits 0.'
  - 'End the command with `&& echo clean` so there is output to match.'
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
  Still in `~/lab/the-dom-types/dom-lib`, type-check the same `widget.ts` with `--lib es2025` (the language library only, no `dom`). Confirm the compiler now rejects it because `document` is unknown — capture the `TS2584` error that names the `dom` fix.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/dom-lib
hints:
  - 'Run `tsc --noEmit --lib es2025 widget.ts`.'
  - 'The error code for an unknown name the lib would fix is `TS2584`.'
  - 'Grep the output for `TS2584` to confirm the failure.'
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
