---
id: module-vs-script
title: "Module versus script"
summary: "A file with a top-level `import` or `export` is a module with its own private scope. A file with neither is a script, and its top-level declarations share one global scope with every other script. This lesson shows two scripts colliding on the same name, fixes them with the `export {}` line that turns a file into a module, and covers the other thing a module allows, top-level `await`."
minutes: 22
objectives:
  - "Tell a module, which has a top-level `import` or `export`, from a script, which has neither"
  - "Explain that script files share one global scope, while modules are isolated"
  - "Recognize the `TS2451` collision two scripts cause by declaring the same name"
  - "Turn a file into a module with `export {}`"
  - "Know that top-level `await` requires a module and read the `TS1375` error that says so"
sources:
  - title: "TypeScript Handbook: How JavaScript Modules are Defined"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html#how-javascript-modules-are-defined
  - title: "MDN: await (top-level await)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
resources:
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The full rules for when a file is a module or a script, and how the two are compiled differently."
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "The runtime view. A module has its own scope and must be loaded as a module, while a classic script runs in the shared global scope, and TypeScript follows the same split."
---

## Two kinds of file

TypeScript sorts every file into one of two kinds, and by default the test is simple. Does the file have a top-level `import` or `export`?

- A *module* has at least one. It gets its own private scope, and its names stay hidden until you export them, as in every lesson so far.
- A *script* has neither. Its top-level declarations go into the global scope, which it shares with every other script in the program.

Scripts are how JavaScript worked in the browser's `<script>` tags before modules, and TypeScript still treats a file with no imports or exports that way. One script's top-level `const` is visible to another, with no import at all:

```console runnable
$ mkdir -p ~/lab/modules/scope

$ cd ~/lab/modules/scope

$ cat > shareA.ts <<'EOF'
const appName = "switchyard"
EOF

$ cat > shareB.ts <<'EOF'
console.log(appName)
EOF

$ tsc --noEmit shareA.ts shareB.ts

$ echo "exit $?"
exit 0
```

`shareB.ts` reads `appName` although it never declared or imported it. The compiler checks the two files as one program, and as scripts they share its global scope, so a name declared in either is in scope for both. A browser page that loads both compiled files as `<script>` tags shares them the same way at runtime. A module never does this. Its `appName` would be invisible to other files until exported and imported.

## When sharing collides

Shared scope is convenient until two files pick the same name. Then they are redeclaring one global binding, and the compiler rejects it:

```console runnable
$ cat > alpha.ts <<'EOF'
const greeting = "hello from alpha"
console.log(greeting)
EOF

$ cat > beta.ts <<'EOF'
const greeting = "hello from beta"
console.log(greeting)
EOF

$ tsc --noEmit alpha.ts beta.ts
alpha.ts(1,7): error TS2451: Cannot redeclare block-scoped variable 'greeting'.
beta.ts(1,7): error TS2451: Cannot redeclare block-scoped variable 'greeting'.
```

Both files declare `const greeting` at the top level. Both are scripts sharing the global scope, so that is one name declared twice, and `tsc` reports `TS2451`. Neither file is wrong on its own. They conflict only because they are not isolated, which is the problem modules were designed to solve.

```quiz
id: ms-which-is-which
question: "What makes a TypeScript file a script instead of a module?"
options:
  - text: "It has no top-level `import` or `export`, so its top-level names live in the shared global scope"
    correct: true
  - "It has a `.ts` extension instead of `.mts`"
  - "Its `package.json` has no `\"type\": \"module\"` field"
  - "It is run directly instead of imported"
explain: "By default the test is a top-level `import` or `export`. With neither, the file is a script and shares the global scope. With either, it is a module with its own scope. The `package.json` decides how Node and `tsx` run a file, not whether `tsc` calls it a script."
```

## export {} makes it a module

The fix is to make each file a module, and one import or export is enough. When a file has nothing to export but you still want module scope, add an empty export:

```console runnable
$ cat >> alpha.ts <<'EOF'

export {}
EOF

$ cat >> beta.ts <<'EOF'

export {}
EOF

$ tsc --noEmit alpha.ts beta.ts

$ echo "exit $?"
exit 0
```

`export {}` exports nothing, because the braces are empty, but its presence turns each file from a script into a module. Each `greeting` now lives in its own module scope, the two files no longer share a namespace and the collision is gone. The line only tells the compiler to treat the file as a module. You will meet it whenever a file needs to be a module but has nothing of its own to export.

Some files skip the test. A `.mts` or `.cts` file is always a module, and setting `moduleDetection` to `"force"` makes every file one. `tsc --init` writes that setting into the config it creates.

## Top-level await needs a module

Isolation is not the only thing a module gets. Top-level `await`, which awaits a promise at the outermost level of a file instead of inside an `async` function, is allowed only in a module. Try it in a script and the compiler says so:

```console runnable
$ cat > startup.ts <<'EOF'
const value = await Promise.resolve(42)
console.log(value)
EOF

$ tsc --noEmit startup.ts
startup.ts(1,15): error TS1375: 'await' expressions are only allowed at the top level of a file when that file is a module, but this file has no imports or exports. Consider adding an empty 'export {}' to make this file a module.
```

`TS1375` names the fix in its own message, which is to add `export {}`. That satisfies `tsc`, but try to run the file:

```console runnable
$ cat >> startup.ts <<'EOF'

export {}
EOF

$ tsc --noEmit startup.ts

$ tsx startup.ts
```
```text
/home/learner/lab/modules/scope/startup.ts:1:14: ERROR: Top-level await is currently not supported with the "cjs" output format
```

Running the file is a separate decision. `tsx` makes it from the nearest `package.json`, not from the file's `import` and `export` lines. `~/lab/package.json` has no `"type"` field, so `tsx` compiled `startup.ts` to CommonJS, where top-level `await` does not exist. Mark this folder as ES modules and the same file runs:

```console runnable
$ echo '{ "type": "module" }' > package.json

$ tsx startup.ts
42
```

Every multi-file example in this module was already a module, because each file had imports or exports. Scripts show up mostly as small single-file programs and in older code. When you want isolation or top-level `await` in one, `export {}` makes it a module for `tsc`, and a `package.json` with `"type": "module"` makes it one for `tsx`.

```quiz
id: ms-export-empty
question: "What does adding `export {}` to a file do?"
options:
  - text: "Turns the file from a script into a module, giving it its own scope, while exporting nothing"
    correct: true
  - "Exports every top-level binding in the file"
  - "Re-exports another module's contents"
  - "Nothing, because it is a syntax error"
explain: "`export {}` exports no names, but it is a top-level export, and that is what makes a file a module. It is the usual way to make a file with nothing to export a module."
```

```mistakes
- **Two script files colliding on a common name like `config` or `main`.** They share the global scope, so one name is declared twice. Make them modules, with `export {}` if nothing else, and each gets its own scope.
- **Using top-level `await` in a script.** It needs a module. `TS1375` tells you to add `export {}`, and running the file with `tsx` also needs a `package.json` with `"type": "module"`.
- **Thinking an un-exported binding in a module leaks like a script's.** It does not. A module's top-level names are private. Only scripts share the global scope.
- **Assuming a file with only type declarations is a module.** A `.ts` file with only `interface` and `type` declarations and no `import` or `export` is still a script, and its type names go into the global scope. Add `export {}`, or export the types, to keep them in the file.
```

## Practice

```task
id: ms-make-module
title: Resolve a script collision
goal: |
  Work in `~/lab/modules/collide`. Create two files, `one.ts` and `two.ts`, that each declare `const role = "..."` at the top level, with any string, and log it. Compiled together as scripts, they collide with `TS2451`. Make each file a module with `export {}` so that `tsc --noEmit one.ts two.ts` is silent, without renaming `role` in either file.
setup: |
  mkdir -p /home/learner/lab/modules/collide
hints:
  - 'First write both with a top-level `const role` and confirm `tsc --noEmit one.ts two.ts` reports `TS2451` twice.'
  - 'Add a line `export {}` to the end of each file.'
  - 'Do not rename `role`. Module scope is what makes two `role` constants legal.'
checks:
  - name: Both files compile together with no collision
    run: cd /home/learner/lab/modules/collide && tsc --noEmit one.ts two.ts && echo clean
    expect: clean
  - name: Each file is a module via export {}
    run: cd /home/learner/lab/modules/collide && grep -qE 'export \{\}' one.ts && grep -qE 'export \{\}' two.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/collide
  cat > one.ts <<'EOF'
  const role = "reader"
  console.log(role)

  export {}
  EOF
  cat > two.ts <<'EOF'
  const role = "writer"
  console.log(role)

  export {}
  EOF
  tsc --noEmit one.ts two.ts && echo clean
```

```task
id: ms-top-level-await
title: Enable top-level await
goal: |
  Work in `~/lab/modules/await`, where the setup has already written a `package.json` with `"type": "module"`. Write `boot.ts`, which uses a top-level `await` on `Promise.resolve("ready")` and logs the result. As a plain script it fails with `TS1375`, so make it a module that type-checks and runs, printing:

  ```
  ready
  ```
setup: |
  mkdir -p /home/learner/lab/modules/await
  printf '{"type":"module"}\n' > /home/learner/lab/modules/await/package.json
hints:
  - 'Write `const status = await Promise.resolve("ready")` at the top level.'
  - 'Add `export {}` to turn the file into a module.'
  - 'Run it with `tsx boot.ts`.'
checks:
  - name: It runs the top-level await and prints the value
    run: cd /home/learner/lab/modules/await && tsx boot.ts
    expect: 'ready'
  - name: The file is a module
    run: cd /home/learner/lab/modules/await && grep -qE 'export \{\}' boot.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/await
  cat > boot.ts <<'EOF'
  const status = await Promise.resolve("ready")
  console.log(status)

  export {}
  EOF
  tsx boot.ts
```
