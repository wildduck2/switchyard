---
id: when-you-still-meet-them
title: "When you still meet them"
summary: "Namespaces are legacy for code that you write, but three places keep them alive. The `@types` packages on DefinitelyTyped group the types of a library with `declare namespace`. UMD globals use `export as namespace Name`, so that a library loaded from a CDN can be used without an import. And `declare global { namespace ... }` is the standard way to add to the global types of a host, such as `NodeJS.ProcessEnv`. This lesson reads a UMD global and a global augmentation and type-checks each, so that you know the shapes on sight. It ends with the rule to read and augment namespaces where they are and to convert them only when the code is yours."
minutes: 24
objectives:
  - "Name the three places where namespaces still appear in modern TypeScript"
  - "Read a UMD global declared with `export as namespace`"
  - "Use a UMD global from a script file and know why a module cannot"
  - "Add to the globals of a host with `declare global { namespace ... }`"
  - "Decide when to leave a namespace in place and when to convert it"
sources:
  - title: "TypeScript Handbook: Library Structures, UMD"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/library-structures.html#umd
  - title: "TypeScript Handbook: Declaration Merging, Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
  - title: "TypeScript Handbook: Pitfalls of Namespaces and Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html#pitfalls-of-namespaces-and-modules
resources:
  - title: "TypeScript Handbook: Module .d.ts Template"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/module-d-ts.html
    kind: docs
    note: "The template for writing the typings of a UMD library, with `export as namespace`. This lesson reads that shape, and [[declaration-files]] is where you write one."
  - title: "npm: @types/node"
    url: https://www.npmjs.com/package/@types/node
    kind: reference
    note: "The typings that define the `NodeJS` namespace and its `ProcessEnv`, which you augment to type `process.env`. It is the most common target of `declare global { namespace ... }` in real projects."
---

## Three places they survive

Namespaces are not the tool for new application code, but they have not gone away. You still meet them in three places:

- **`@types` packages.** Many entries on DefinitelyTyped, the source of every `@types` package, were written when namespaces were current, and they group the types of a library with `declare namespace`. You read these every time you hover over a type from an older dependency.
- **UMD globals.** A library that you add with a script tag, loaded from a CDN and attached to `window`, ships typings that declare a global with `export as namespace Name`, so you can use it without an import.
- **Global augmentation.** When you need to add to the built-in globals of a host, the mechanism is `declare global { namespace ... }`. The best-known case is typing your own `process.env` keys on `NodeJS.ProcessEnv`. You may well write this one yourself.

The first you only read. The second and third are worth seeing close up.

## A UMD global

The typings of a UMD library describe a value that exists globally at runtime. The sign is the `export as namespace` line, which says that the library is called `confetti` when it is loaded as a global. Next to it, `export =` gives the value for when the library is imported, and a `declare namespace` groups the types that go with it:

```console runnable
$ mkdir -p ~/lab/namespaces/survive

$ cd ~/lab/namespaces/survive

$ cat > confetti.d.ts <<'EOF'
export as namespace confetti

export = confetti

declare function confetti(opts?: confetti.Options): string

declare namespace confetti {
  interface Options {
    particleCount: number
  }
}
EOF
```

Read it from the top. `declare function confetti` makes `confetti` callable, the merged `declare namespace` gives it an `Options` type, and `export as namespace confetti` publishes it as a global under that name. A file that uses the global writes no import and only calls `confetti(...)`:

```console runnable
$ cat > confetti-use.ts <<'EOF'
const markup = confetti({ particleCount: 50 })
console.log(markup.length)
EOF

$ tsc --noEmit confetti.d.ts confetti-use.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing and exits with status 0. The global resolved because `confetti-use.ts` is a script, not a module, since it has no top-level `import` or `export`. UMD globals are available only in script files. Once a file becomes a module, you are expected to import the library instead, and using the global there fails with `TS2686: 'confetti' refers to a UMD global, but the current file is a module. Consider adding an import instead.` When a UMD global seems to disappear, check whether the file turned into a module. [[ambient-and-global-types]] covers how the compiler tells a script from a module.

```quiz
id: wysm-umd
question: "`confetti.d.ts` has `export as namespace confetti`, and `confetti-use.ts` calls `confetti(...)` with no import, type-checking cleanly. What makes the global available?"
options:
  - text: "`confetti-use.ts` is a script with no top-level `import` or `export`, and UMD globals are available in script files"
    correct: true
  - "`export as namespace` adds the value to every file, because a UMD global ignores the file kind"
  - "The `.d.ts` was imported by its file name, because a matching name works as an import"
  - "Globals are always available, because imports never change what is in scope"
explain: "`export as namespace` exposes the library as a global for script files. A file with no top-level `import` or `export` is a script, so the global resolves. Add an `import` or `export`, and the file becomes a module, where you import the library instead."
```

## Augmenting a host global

The namespace that you are most likely to write appears inside `declare global`. A module file opens a `declare global` block to add to the global scope and groups the additions in a `namespace`. This is the shape that types the globals of a project, and the common real case is extra keys on `NodeJS.ProcessEnv` in Node:

```console runnable
$ cat > augment.d.ts <<'EOF'
export {}

declare global {
  namespace Analytics {
    interface Event {
      name: string
      at: number
    }
  }
  var track: (e: Analytics.Event) => void
}
EOF

$ cat > track-use.ts <<'EOF'
const e: Analytics.Event = { name: "click", at: Date.now() }
track(e)
EOF

$ tsc --noEmit augment.d.ts track-use.ts

$ echo "exit $?"
exit 0
```

The `export {}` at the top makes `augment.d.ts` a module, and `declare global` is allowed only inside a module. Within the block, `namespace Analytics` groups the types, and `var track` declares a global function. Both are now visible everywhere in the program, so `track-use.ts` uses `Analytics.Event` and `track` with no import and type-checks. Typing your own `process.env` keys is the same pattern with `namespace NodeJS { interface ProcessEnv { ... } }` in place of `Analytics`. Here you keep the namespace on purpose, because the global API that you describe is itself shaped as a namespace.

```quiz
id: wysm-global
question: "Why does `augment.d.ts` start with `export {}` before its `declare global` block?"
options:
  - text: "`declare global` is allowed only inside a module, and `export {}` turns the file into a module"
    correct: true
  - "`export {}` exports the global types to other files, because globals need an export"
  - "It has no effect, because it is only a style convention"
  - "It stops the namespace from emitting runtime code, because exports turn emit off"
explain: "Global augmentation must come from a module. An empty `export {}` turns a file with no other `import` or `export` into a module, so the `declare global` block is allowed. Without it, the compiler rejects `declare global` with `TS2669`."
```

## Read, augment and then convert

Put the advice of this module together into a rule for what to do when you meet a namespace. If it is in a declaration file for a dependency, read it, because you are not going to edit typings from other packages. If you need to extend a host global, augment it with `declare global { namespace ... }`, and keep the namespace because the thing that you describe is one. Only when the namespace is in your own application source, structuring code that you control, do you convert it to modules, the way the previous lesson showed. The keyword in a `.d.ts` is normal and correct. The keyword in your `src` folder is the signal to modernize.

```mistakes
- **Trying to convert the `declare namespace` of a dependency.** Typings from other packages are not yours to rewrite. Read them, and if they are wrong, fix them upstream on DefinitelyTyped, not in your tree.
- **Using a UMD global from a module file.** Once a file has a top-level `import` or `export`, it is a module, and the global fails with `TS2686`. Import the library instead, because the global is for script files.
- **Writing `declare global` in a script file.** It is allowed only inside a module, and a script fails with `TS2669`. Add `export {}` to make the file a module first.
- **Deleting a namespace from a `.d.ts` because namespaces are legacy.** In declaration files, the construct is alive and expected, especially for globals and UMD libraries. Legacy for new code does not mean wrong to read.
```

## Practice

```task
id: wysm-use-umd-global
title: Use a UMD global from a script
goal: |
  Work in `~/lab/namespaces/umd`. Write `toast.d.ts` for a UMD library with `export as namespace toast`, `export = toast`, a `declare function toast(msg: string): number` and a `declare namespace toast { interface Options { ms: number } }`. Then write `app.ts`, a script with no `import` or `export`, that runs `const id: number = toast("hi")` and logs `id`.

  One check runs `tsc --noEmit toast.d.ts app.ts`, which must report no errors. Another looks for `export as namespace toast` in `toast.d.ts`.
setup: |
  mkdir -p /home/learner/lab/namespaces/umd
hints:
  - 'The `.d.ts` needs `export as namespace toast`, `export = toast`, the `declare function` and the `declare namespace`.'
  - '`app.ts` must have no top-level `import` or `export`, so that it stays a script and can see the global.'
  - 'A clean `tsc --noEmit` prints nothing, so check its exit status with `echo "exit $?"`.'
checks:
  - name: The UMD global type-checks from a script file
    run: cd /home/learner/lab/namespaces/umd && tsc --noEmit toast.d.ts app.ts && echo clean
    expect: clean
  - name: The declaration exposes a UMD global
    run: cd /home/learner/lab/namespaces/umd && grep -q 'export as namespace toast' toast.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/umd
  cat > toast.d.ts <<'EOF'
  export as namespace toast

  export = toast

  declare function toast(msg: string): number

  declare namespace toast {
    interface Options {
      ms: number
    }
  }
  EOF
  cat > app.ts <<'EOF'
  const id: number = toast("hi")
  console.log(id)
  EOF
  tsc --noEmit toast.d.ts app.ts && echo clean
```

```task
id: wysm-augment-global
title: Augment a global with a namespace
goal: |
  Work in `~/lab/namespaces/global`. Write `env.d.ts` that augments the global scope. Start it with `export {}`, and then add `declare global { namespace Build { interface Info { version: string } } var buildInfo: Build.Info }`. Then write `use.ts` that runs `const v: string = buildInfo.version` and logs `v.length`.

  One check runs `tsc --noEmit env.d.ts use.ts`, which must report no errors. Another looks for `export {}` and `declare global` in `env.d.ts`, because without `export {}` the file is a script and `declare global` fails.
setup: |
  mkdir -p /home/learner/lab/namespaces/global
hints:
  - 'The file must be a module first, so start it with `export {}`.'
  - 'Inside `declare global`, put `namespace Build { interface Info { version: string } }` and `var buildInfo: Build.Info`.'
  - '`use.ts` uses `buildInfo` and `Build.Info` with no import.'
checks:
  - name: The global augmentation type-checks
    run: cd /home/learner/lab/namespaces/global && tsc --noEmit env.d.ts use.ts && echo clean
    expect: clean
  - name: The augmentation file is a module
    run: cd /home/learner/lab/namespaces/global && grep -q 'export {}' env.d.ts && grep -q 'declare global' env.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/global
  cat > env.d.ts <<'EOF'
  export {}

  declare global {
    namespace Build {
      interface Info {
        version: string
      }
    }
    var buildInfo: Build.Info
  }
  EOF
  cat > use.ts <<'EOF'
  const v: string = buildInfo.version
  console.log(v.length)
  EOF
  tsc --noEmit env.d.ts use.ts && echo clean
```
