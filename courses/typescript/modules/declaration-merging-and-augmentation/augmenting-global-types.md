---
id: augmenting-global-types
title: "Augmenting global types"
summary: "A `declare global` block inside a module reaches all the way out to the global scope, so you can add a method to the built-in `Array` interface or a typed property to `globalThis` and have the whole program see it. This lesson adds `Array.prototype.last` with a matching type, declares a `globalThis` variable, runs both, and shows the `TS2669` the compiler raises when the `declare global` block sits in a file that is not a module."
minutes: 26
objectives:
  - "Add a method to a built-in like `Array` with `declare global`"
  - "Pair the global type with a matching `prototype` assignment"
  - "Declare a typed `globalThis` variable and assign it"
  - "Explain why `declare global` must live inside a module"
  - "Recognize and fix the `TS2669` raised in a non-module file"
sources:
  - title: "TypeScript Handbook: Declaration Merging — Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
  - title: "MDN: Array.prototype"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The global-augmentation section. `declare global` is module augmentation aimed at the global scope instead of a named module."
  - title: "TypeScript Handbook: The Global Scope"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html#the-global-scope
    kind: reference
    note: "What the global scope is and how a file joins it or stays a module. The ambient and global types module, [[ambient-and-global-types]], covers declaring globals from scratch."
---

## Reaching the global scope from a module

Module augmentation reopens a named module. There is one more target: the **global scope** itself, where `Array`, `Window`, `globalThis` and the other built-ins live. A `declare global { ... }` block, written inside a module, merges its declarations into that global scope, so the whole program sees the addition.

The common use is adding a method to a built-in. Here `Array<T>` gains a `last()` method — the `declare global` block adds it to the type, and a `prototype` assignment adds it at runtime:

```console runnable
$ mkdir -p ~/lab/declaration-merging-and-augmentation/global

$ cd ~/lab/declaration-merging-and-augmentation/global

$ cat > last.ts <<'EOF'
export {}

declare global {
  interface Array<T> {
    last(): T | undefined
  }
}

Array.prototype.last = function <T>(this: T[]): T | undefined {
  return this[this.length - 1]
}

console.log([10, 20, 30].last())
EOF

$ tsx last.ts
30
```

`[10, 20, 30].last()` is `30`. Two things made it work. The `declare global` block merged a `last` member into the built-in `Array` interface, so `.last()` type-checks on every array. The `Array.prototype.last = ...` line put a real function on the prototype, so it runs. It is the same two-halves pattern as module augmentation — type plus runtime — aimed at a global this time. And type-check confirms the type half landed:

```console runnable
$ tsc --noEmit last.ts

$ echo "exit $?"
exit 0
```

Clean. The `interface Array<T>` you wrote did not replace the built-in one — it *merged* into it, exactly like the interface merging from the first lesson, because `Array` is an interface the standard library leaves open.

## The export {} that makes it a module

Look at the first line: `export {}`. It exports nothing, yet it is doing essential work. `declare global` is only legal inside a **module**, and a file becomes a module only if it has at least one `import` or `export`. A file with neither is a *script*, whose top-level declarations already live in the global scope — so a `declare global` there is meaningless, and the compiler rejects it. Drop the `export {}` and watch it fail:

```console runnable
$ cat > script.ts <<'EOF'
declare global {
  interface Array<T> {
    first(): T | undefined
  }
}
EOF

$ tsc --noEmit script.ts
script.ts(1,9): error TS2669: Augmentations for the global scope can only be directly nested in external modules or ambient module declarations.
```

`TS2669` says it plainly: a global augmentation must sit inside a module. The fix is to add any `import` or `export` — `export {}` is the idiomatic way to turn a file that exports nothing real into a module. With it, the `declare global` is legal; without it, `TS2669`.

```quiz
id: ag-why-export
question: "Why does a file with a `declare global` block often start with `export {}`?"
options:
  - text: "`declare global` is only legal inside a module, and `export {}` turns a file with no other imports or exports into one"
    correct: true
  - "`export {}` exports the global augmentation to other files"
  - "It resets the global scope before augmenting it"
  - "It is required by `strict` mode only"
explain: "A file with no import or export is a script, not a module, and `declare global` is illegal there (TS2669). `export {}` makes the file a module without exporting anything, so the augmentation is allowed."
```

## Typing a globalThis variable

The same block declares global *variables*, which is how you tell the compiler about a value you attach to `globalThis` — a config object, a feature flag, a test hook. Declare it with `var` inside `declare global`, then assign it:

```console runnable
$ cat > app-name.ts <<'EOF'
export {}

declare global {
  var appName: string
}

globalThis.appName = "switchyard"
console.log(appName)
EOF

$ tsx app-name.ts
switchyard
```

`var appName: string` inside `declare global` adds `appName` to the global scope as a typed `string`, so both `globalThis.appName` and the bare `appName` are known to the compiler and print `switchyard`. The `var` keyword is required here — `let` or `const` inside `declare global` does not attach to `globalThis` the same way. Use this sparingly: a typed global is convenient for a genuine singleton, but most state is better passed explicitly than hung on `globalThis`.

```quiz
id: ag-array-merge
question: "Inside `declare global`, you write `interface Array<T> { last(): T | undefined }`. What happens to the built-in `Array` type?"
options:
  - text: "Your member merges into the existing global `Array` interface, so `.last()` is available on every array"
    correct: true
  - "It replaces the built-in `Array`, removing its other methods"
  - "It creates a new type `Array` that shadows the built-in"
  - "Nothing — you cannot augment built-in types"
explain: "The built-in `Array` is an open interface. A same-name interface in `declare global` merges into it, adding your member alongside all the existing ones — it does not replace anything."
```

```mistakes
- **Forgetting `export {}` (or any import/export).** Without it the file is a script and `declare global` is `TS2669`. Add an export to make it a module.
- **Declaring the global type but not assigning the prototype.** `.last()` type-checks, then throws `last is not a function` at runtime. Add the `Array.prototype.last = ...` implementation.
- **Using `let` or `const` in a `declare global` variable.** Global variable declarations use `var`; `let`/`const` do not merge onto `globalThis` the way you expect.
- **Augmenting a built-in prototype casually.** Adding methods to `Array.prototype` is global and can collide with other code or future language features. Prefer a free function unless a method genuinely reads better.
```

## Practice

```task
id: ag-array-method
title: Add a typed method to Array
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/arr`. Write `second.ts` that is a module (`export {}`), uses `declare global` to add `second(): T | undefined` to `interface Array<T>`, assigns `Array.prototype.second` to return the element at index 1, and prints `[ "a", "b", "c" ].second()`.

  The output must be:

  ```
  b
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/arr
hints:
  - 'Start the file with `export {}` so `declare global` is legal.'
  - 'Inside `declare global`: `interface Array<T> { second(): T | undefined }`.'
  - 'Implement `Array.prototype.second = function <T>(this: T[]) { return this[1] }`.'
checks:
  - name: The added method returns the second element
    run: cd /home/learner/lab/declaration-merging-and-augmentation/arr && tsx second.ts
    expect: 'b'
  - name: It type-checks as a global augmentation
    run: cd /home/learner/lab/declaration-merging-and-augmentation/arr && tsc --noEmit second.ts && echo clean
    expect: clean
  - name: The augmentation uses declare global
    run: cd /home/learner/lab/declaration-merging-and-augmentation/arr && grep -q 'declare global' second.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/declaration-merging-and-augmentation/arr
  cat > second.ts <<'EOF'
  export {}

  declare global {
    interface Array<T> {
      second(): T | undefined
    }
  }

  Array.prototype.second = function <T>(this: T[]): T | undefined {
    return this[1]
  }

  console.log(["a", "b", "c"].second())
  EOF
  tsx second.ts
```

```task
id: ag-fix-ts2669
title: Fix a global augmentation in a script
goal: |
  Still in `~/lab/declaration-merging-and-augmentation/arr`, write `bad.ts` with a `declare global { interface Array<T> { head(): T | undefined } }` block **and nothing else** — no import, no export. Confirm `tsc --noEmit bad.ts` fails with `TS2669`. Then fix it in place by adding `export {}` at the top so the check passes.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/arr
hints:
  - 'First write the file with only the `declare global` block and run the check to see `TS2669`.'
  - 'Add `export {}` as the first line to make the file a module.'
  - 'A clean `tsc --noEmit` prints nothing and exits 0.'
checks:
  - name: The fixed file type-checks cleanly
    run: cd /home/learner/lab/declaration-merging-and-augmentation/arr && tsc --noEmit bad.ts && echo clean
    expect: clean
  - name: It was made a module with an export
    run: cd /home/learner/lab/declaration-merging-and-augmentation/arr && grep -q 'export {}' bad.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/declaration-merging-and-augmentation/arr
  cat > bad.ts <<'EOF'
  export {}

  declare global {
    interface Array<T> {
      head(): T | undefined
    }
  }
  EOF
  tsc --noEmit bad.ts && echo clean
```
