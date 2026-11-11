---
id: when-you-still-meet-them
title: "When you still meet them"
summary: "Namespaces are legacy for code you write, but three places keep them alive and worth recognising: the `@types` packages on DefinitelyTyped, where `declare namespace` groups a library's types; UMD globals, where `export as namespace Name` lets a CDN-loaded library be used without an import; and `declare global { namespace ... }`, the standard way to add to a host's global types such as `NodeJS.ProcessEnv`. This lesson reads a UMD global and a global augmentation, type-checking each, so you know the shapes on sight and know the rule: read and augment them in place, convert them only when the code is yours."
minutes: 24
objectives:
  - "Name the three places namespaces still appear in modern TypeScript"
  - "Read a UMD global declared with `export as namespace`"
  - "Use a UMD global from a script file and know why a module cannot"
  - "Add to a host's globals with `declare global { namespace ... }`"
  - "Decide when to leave a namespace in place versus convert it"
sources:
  - title: "TypeScript Handbook: Declaration Files — Library Structures (UMD)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/library-structures.html#umd
  - title: "TypeScript Handbook: Declaration Merging — Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
  - title: "TypeScript Handbook: Namespaces and Modules — Pitfalls"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html#pitfalls-of-namespaces-and-modules
resources:
  - title: "TypeScript Handbook: Declaration File Templates — Module: UMD"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/module-d-ts.html
    kind: docs
    note: "The template for authoring a UMD library's typings, with `export as namespace`. This lesson reads that shape; the declaration-files module is where you write one."
  - title: "DefinitelyTyped: @types/node"
    url: https://www.npmjs.com/package/@types/node
    kind: reference
    note: "The typings that define `NodeJS.ProcessEnv` and the `NodeJS` namespace you augment to type `process.env`. The most common `declare global { namespace ... }` target in real projects."
---

## Three places they survive

Namespaces are not the tool for new application code, but they have not gone away. Three settings keep them in front of you:

- **`@types` packages.** A great many entries on DefinitelyTyped — the source of every `@types/*` package — were written when namespaces were current, and they group a library's types with `declare namespace`. You read these every time you hover a type from an older dependency.
- **UMD globals.** A library meant to be dropped in with a script tag (loaded from a CDN, attached to `window`) ships typings that declare a global with `export as namespace Name`, so you can use it without importing.
- **Global augmentation.** When you need to add to a host's built-in globals — most famously typing your own `process.env` keys on `NodeJS.ProcessEnv` — the mechanism is `declare global { namespace ... }`. This one you may well write yourself.

The first you only read. The second and third are worth seeing close up.

## A UMD global

A UMD library's typings describe a value that exists globally at runtime. The giveaway is the `export as namespace` line, which says "when this is loaded as a global, it is called `confetti`." Alongside it, `export =` gives the value for when the library *is* imported, and a `declare namespace` groups the supporting types:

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

Read it top to bottom: `confetti` is a callable (`declare function confetti`), it carries an `Options` type (the merged `declare namespace`), and `export as namespace confetti` publishes it as a global under that name. A file that uses the global writes no import — it just calls `confetti(...)`:

```console runnable
$ cat > confetti-use.ts <<'EOF'
const markup = confetti({ particleCount: 50 })
console.log(markup.length)
EOF

$ tsc --noEmit confetti.d.ts confetti-use.ts

$ echo "exit $?"
exit 0
```

Clean. The global resolved because `confetti-use.ts` is a **script**, not a module — it has no top-level `import` or `export`. UMD globals are available only in script files; the moment a file becomes a module, you are expected to `import` the library instead, and reaching for the global there is flagged. That is the rule to remember when a UMD global "disappears": check whether the file turned into a module. (The deeper story of how the compiler classifies a file as script or module is in [[module-resolution]].)

```quiz
id: wysm-umd
question: "`confetti.d.ts` has `export as namespace confetti`, and `confetti-use.ts` calls `confetti(...)` with no import, type-checking cleanly. What makes the global available?"
options:
  - text: "`confetti-use.ts` is a script (no top-level import/export), and UMD globals are accessible from script files"
    correct: true
  - "`export as namespace` injects the value into every file automatically"
  - "The `.d.ts` was imported implicitly by its filename"
  - "Globals are always available regardless of imports"
explain: "`export as namespace` exposes the library as a global for UMD/script consumers. A file with no top-level import or export is a script, so the global resolves. Add an import or export and the file becomes a module, where you import the library instead."
```

## Augmenting a host global

The namespace you are most likely to *write* appears inside `declare global`. A module file opens a `declare global` block to add to the ambient scope, and groups the additions in a `namespace`. This is the shape that types project-specific globals — the real-world case being extra keys on Node's `NodeJS.ProcessEnv`:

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

The `export {}` at the top is what makes `augment.d.ts` a module, which is required before `declare global` is allowed — global augmentation has to happen from inside a module. Within the block, `namespace Analytics` groups the types and `var track` declares a global function, both now visible everywhere in the program: `track-use.ts` uses `Analytics.Event` and `track` with no import, and it type-checks. Typing your own `process.env` keys is this same pattern with `namespace NodeJS { interface ProcessEnv { ... } }` in place of `Analytics`. Here you keep the namespace deliberately, because the global API you are describing is itself shaped as a namespace.

```quiz
id: wysm-global
question: "Why does `augment.d.ts` start with `export {}` before its `declare global` block?"
options:
  - text: "`declare global` is only allowed inside a module, and `export {}` makes the otherwise-script file a module"
    correct: true
  - "`export {}` exports the global types to other files"
  - "It is a stylistic convention with no effect"
  - "It prevents the namespace from emitting runtime code"
explain: "Global augmentation must come from a module. An empty `export {}` turns a file that has no other import or export into a module, so the `declare global` block is permitted. Without it, the compiler rejects `declare global` in a script file."
```

## Read, augment, convert — in that order

Put the module's advice together into a rule for what to do when you meet a namespace. If it is in a declaration file for a dependency, **read** it — you are not going to edit third-party typings. If you need to extend a host global, **augment** it with `declare global { namespace ... }`, keeping the namespace because the thing you are describing is one. Only when the namespace is in *your own* application source, structuring code you control, do you **convert** it to modules, the way the previous lesson showed. The keyword surviving in a `.d.ts` is normal and correct; the keyword appearing in your `src/` is the signal to modernise.

```mistakes
- **Trying to convert a dependency's `declare namespace`.** Third-party typings are not yours to rewrite. Read them; if they are wrong, fix them upstream on DefinitelyTyped, not in your tree.
- **Reaching for a UMD global from a module file.** Once a file has a top-level `import`/`export`, it is a module and the global is off-limits — import the library instead. The global is for script files.
- **Writing `declare global` in a script file.** It is only allowed inside a module. Add `export {}` to make the file a module first.
- **Deleting a namespace in `.d.ts` because "namespaces are legacy".** In declaration files the construct is alive and expected, especially for globals and UMD libraries. Legacy-for-new-code does not mean wrong-to-read.
```

## Practice

```task
id: wysm-use-umd-global
title: Use a UMD global from a script
goal: |
  Work in `~/lab/namespaces/umd`. Write `toast.d.ts` for a UMD library: `export as namespace toast`, `export = toast`, a `declare function toast(msg: string): number`, and a `declare namespace toast { interface Options { ms: number } }`. Then write `app.ts` (a script — no import/export) that calls `const id: number = toast("hi")` and logs `id`. Type-check `tsc --noEmit toast.d.ts app.ts` and confirm it is clean (exits 0).
setup: |
  mkdir -p /home/learner/lab/namespaces/umd
hints:
  - 'The `.d.ts` needs `export as namespace toast` plus `export = toast` and the `declare function`/`declare namespace` pair.'
  - '`app.ts` must have no top-level `import` or `export`, so it stays a script and can see the global.'
  - 'A clean `tsc --noEmit` prints nothing; capture `echo "exit $?"`.'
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
  Work in `~/lab/namespaces/global`. Write `env.d.ts` that augments a global: start with `export {}`, then `declare global { namespace Build { interface Info { version: string } } var buildInfo: Build.Info }`. Then write `use.ts` that reads `const v: string = buildInfo.version` and logs `v.length`. Type-check `tsc --noEmit env.d.ts use.ts` and confirm it is clean. Also confirm that removing the `export {}` would break it — check that `env.d.ts` contains `export {}`.
setup: |
  mkdir -p /home/learner/lab/namespaces/global
hints:
  - 'The file must be a module first: start it with `export {}`.'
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
