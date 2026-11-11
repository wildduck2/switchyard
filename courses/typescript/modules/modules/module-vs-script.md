---
id: module-vs-script
title: "Module versus script"
summary: "A file with a top-level `import` or `export` is a module, with its own private scope; a file with neither is a global script, whose top-level declarations share one scope with every other script. This lesson shows the difference bite — two scripts that each declare `const greeting` collide, because they share the global scope — then fixes it with the `export {}` idiom that turns a file into a module, and explains the other thing module-hood unlocks: top-level `await`."
minutes: 22
objectives:
  - "Tell a module (has a top-level import/export) from a script (has neither)"
  - "Explain that script files share one global scope, while modules are isolated"
  - "Recognize the `TS2451` collision two scripts cause by declaring the same name"
  - "Turn a file into a module with `export {}`"
  - "Know that top-level `await` requires a module, and read the `TS1375` that says so"
sources:
  - title: "TypeScript Handbook: How JavaScript Modules are Defined"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html#how-javascript-modules-are-defined
  - title: "MDN: await — top-level await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
resources:
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The precise rules for when a file is a module versus a script, and how the two are compiled differently. The reference behind this lesson's one practical rule."
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "The runtime view — a module has its own scope and must be loaded as a module, while a classic script runs in the shared global scope. TypeScript mirrors exactly this split."
---

## Two kinds of file

TypeScript sorts every file into one of two kinds, and the test is mechanical: does the file have a top-level `import` or `export`?

- **Module** — it has at least one. It gets its own private scope; names are hidden until exported, as you have seen all module long.
- **Script** — it has neither. Its top-level declarations go into the **global scope**, shared with every other script in the program.

That second kind is the classic `<script>`-tag world, and it is still how TypeScript treats a file with no imports or exports. The sharing is real: one script's top-level `const` is visible to another, with no import at all:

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

`shareB.ts` reads `appName` though it never declared or imported it — the two files share one global scope, so a name declared in either is in scope for both. No module does this: a module's `appName` would be invisible to another file until exported and imported.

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

Both files declare `const greeting` at the top level, and because both are scripts sharing the global scope, that is one name declared twice — `TS2451`. Neither file is wrong on its own; they conflict only because they are not isolated. This is exactly the problem modules were invented to end.

```quiz
id: ms-which-is-which
question: "What makes a TypeScript file a *script* rather than a module?"
options:
  - text: "It has no top-level `import` or `export`, so its top-level names live in the shared global scope"
    correct: true
  - "It has a `.ts` extension instead of `.mts`"
  - "It contains a `console.log` call"
  - "It is run directly instead of imported"
explain: "The single test is the presence of a top-level import or export. With neither, the file is a script and shares the global scope; with either, it is a module with its own scope."
```

## export {} makes it a module

The fix is to make each file a module, and a module needs only *one* import or export to qualify. When a file has nothing natural to export but you still want module scope, the idiom is an empty export:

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

`export {}` exports nothing — the braces are empty — but its mere presence flips each file from script to module. Now each `greeting` lives in its own module scope, the two no longer share a namespace, and the collision is gone. The statement is pure signal: "treat this file as a module." You will meet it whenever a file needs to be a module for some other reason but has no exports of its own to give.

## The other thing modules unlock

Isolation is not the only privilege of module-hood. Top-level `await` — awaiting a promise at the outermost level of a file, not inside an `async` function — is allowed *only* in a module. Try it in a script and the compiler tells you exactly that:

```console runnable
$ cat > startup.ts <<'EOF'
const value = await Promise.resolve(42)
console.log(value)
EOF

$ tsc --noEmit startup.ts
startup.ts(1,15): error TS1375: 'await' expressions are only allowed at the top level of a file when that file is a module, but this file has no imports or exports. Consider adding an empty 'export {}' to make this file a module.
```

`TS1375` names the fix in its own message — add `export {}`. Do it, and the top-level `await` is legal and runs:

```console runnable
$ cat >> startup.ts <<'EOF'

export {}
EOF

$ tsx startup.ts
42
```

Every multi-file example in this module has been a module already, because it had imports or exports. The script case shows up mostly in small single-file scripts and in older code — and the moment you want isolation or top-level `await`, `export {}` is how you opt in.

```quiz
id: ms-export-empty
question: "What does adding `export {}` to a file do?"
options:
  - text: "Turns the file from a script into a module, giving it its own scope — while exporting nothing"
    correct: true
  - "Exports every top-level binding in the file"
  - "Re-exports another module's contents"
  - "Nothing; it is a syntax error"
explain: "`export {}` exports no names, but its presence is a top-level export, which is the test for module-hood. It is the standard way to make an otherwise-export-less file a module."
```

```mistakes
- **Two script files colliding on a common name like `config` or `main`.** They share the global scope, so one name is declared twice. Make them modules — `export {}` if nothing else — and each gets its own scope.
- **Reaching for top-level `await` in a script.** It needs a module. The `TS1375` error even tells you to add `export {}`.
- **Thinking an un-exported binding in a module leaks like a script's.** It does not — a module's top-level names are private. Only scripts share the global scope.
- **Assuming a file with only type declarations is a module.** A `.ts` with just `interface` and `type` declarations and no import/export is still a *script*; those type names go into the global type scope. Add `export {}` (or export the types) to scope them to the file.
```

## Practice

```task
id: ms-make-module
title: Resolve a script collision
goal: |
  Work in `~/lab/modules/collide`. Create two files, `one.ts` and `two.ts`, that **each** declare `const role = "..."` at the top level (any strings) and log it. Compiled together as scripts they collide with `TS2451`. Fix both so that `tsc --noEmit one.ts two.ts` is silent — by making each a module with `export {}` — without renaming `role` in either file.
setup: |
  mkdir -p /home/learner/lab/modules/collide
hints:
  - 'First write both with a top-level `const role` and confirm `tsc --noEmit one.ts two.ts` reports `TS2451` twice.'
  - 'Add a line `export {}` to the end of each file.'
  - 'Do not rename `role`; the point is that module scope makes two `role`s legal.'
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
  Work in `~/lab/modules/await`. Write `boot.ts` that uses a top-level `await` on `Promise.resolve("ready")` and logs the result. As a plain script it fails with `TS1375`; make it a module so it type-checks and runs, printing:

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
