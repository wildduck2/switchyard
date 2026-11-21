---
id: augmenting-global-types
title: "Augmenting global types"
summary: "A `declare global` block inside a module adds declarations to the global scope, so you can add a method to the built-in `Array` interface or a typed property to `globalThis`, and the whole program sees it. This lesson adds `Array.prototype.last` with a matching type and declares a `globalThis` variable, and it runs both. It shows the `TS2669` error that the compiler raises when the `declare global` block is in a file that is not a module."
minutes: 26
objectives:
  - "Add a method to a built-in type such as `Array` with `declare global`"
  - "Pair the global type with a matching `prototype` assignment"
  - "Declare a typed `globalThis` variable and assign it"
  - "Explain why `declare global` must be inside a module"
  - "Recognize and fix the `TS2669` error in a file that is not a module"
sources:
  - title: "TypeScript Handbook: Declaration Merging (Global Augmentation)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
  - title: "MDN: Array"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The handbook chapter on declaration merging. Its global augmentation section shows `declare global` as a module augmentation aimed at the global scope instead of a named module."
  - title: "TypeScript Handbook: Modules Theory (scripts and modules)"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html#scripts-and-modules-in-javascript
    kind: reference
    note: "The handbook section on scripts and modules. It explains that scripts share one global scope and that a module system gives each file its own scope, which is the difference that `declare global` depends on."
---

## Reaching the global scope from a module

Module augmentation reopens a named module. There is one more target, the global scope itself, where `Array`, `Window`, `globalThis` and the other built-ins live. A `declare global { ... }` block, written inside a module, merges its declarations into the global scope, so the whole program sees the addition. [[ambient-and-global-types]] covers declaring globals from scratch.

A common use is adding a method to a built-in type. Here `Array<T>` gets a `last()` method. The `declare global` block adds it to the type, and a `prototype` assignment adds it at runtime:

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

`[10, 20, 30].last()` is `30`, the element at index `this.length - 1`. Two things made it work. The `declare global` block merged a `last` member into the built-in `Array` interface, so `.last()` type-checks on every array. The `Array.prototype.last = ...` line put a real function on the prototype, so it runs. It is the same pattern as in module augmentation, a type half and a runtime half, aimed at a global this time. The language already has `[10, 20, 30].at(-1)` for the last element, so `last` here is only an example. A type-check confirms the type half:

```console runnable
$ tsc --noEmit last.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing and exits with `0`. The `interface Array<T>` that you wrote did not replace the built-in one. It merged with it, as in the interface-merging lesson, because `Array` is an interface, and interfaces stay open.

## The `export {}` that makes it a module

The first line is `export {}`. It exports nothing, but it does essential work. `declare global` is allowed only inside a module, and by default a file becomes a module only if it has at least one `import` or `export`. A file with neither is a *script*, whose top-level declarations are already in the global scope, so a `declare global` there has nothing to do, and the compiler rejects it. Leave out the `export {}`, and the check fails:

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

The position `(1,9)` points at `global` on line 1. `TS2669` says that a global augmentation must be directly inside a module, or inside an ambient module declaration such as `declare module "x" { ... }`. The fix is to add any `import` or `export`, and `export {}` is the usual way to make a module of a file that exports nothing.

```quiz
id: ag-why-export
question: "Why does a file with a `declare global` block often start with `export {}`?"
options:
  - text: "`declare global` is allowed only inside a module, and `export {}` turns a file with no other imports or exports into one"
    correct: true
  - "`export {}` exports the global augmentation to other files, because globals need an export"
  - "It resets the global scope before the augmentation, because the block starts from an empty scope"
  - "It is required only in `strict` mode, because strict mode forbids scripts"
explain: "A file with no `import` or `export` is a script, not a module, and `declare global` is not allowed there, so the compiler reports `TS2669`. `export {}` makes the file a module without exporting anything, so the augmentation is allowed."
```

## Typing a `globalThis` variable

The same block declares global variables, which is how you tell the compiler about a value that you attach to `globalThis`, such as a config object, a feature flag or a test hook. Declare it with `var` inside `declare global`, and then assign it:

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

`var appName: string` inside `declare global` adds `appName` to the global scope as a `string`, so the compiler knows both `globalThis.appName` and the bare name `appName`. The file assigns through `globalThis` and reads the bare name, which prints `switchyard`. The `var` keyword matters here. With `let` or `const`, the name is still a global variable, but `globalThis.appName` is the error `TS2339`, because only `var` declarations become properties of `globalThis`. Use a typed global sparingly. It is convenient for a real singleton, but most state is better passed as an argument than stored on `globalThis`.

```quiz
id: ag-array-merge
question: "Inside `declare global`, you write `interface Array<T> { last(): T | undefined }`. What happens to the built-in `Array` type?"
options:
  - text: "Your member merges into the existing global `Array` interface, so `.last()` is available on every array"
    correct: true
  - "It replaces the built-in `Array`, because a later declaration removes the other methods"
  - "It creates a new type `Array` that shadows the built-in one, because the block has its own scope"
  - "Nothing, because built-in types cannot be augmented"
explain: "The built-in `Array` is an interface, and interfaces stay open. An interface with the same name in `declare global` merges with it and adds your member next to the existing ones. It does not replace anything."
```

```mistakes
- **Forgetting `export {}` or another `import` or `export`.** Without one, the file is a script, and `declare global` is `TS2669`. Add an export to make the file a module.
- **Declaring the global type but not assigning the prototype.** `.last()` type-checks and then throws `TypeError: [10,20,30].last is not a function` at runtime. Add the `Array.prototype.last = ...` implementation.
- **Declaring a global variable with `let` or `const`.** Only a `var` declaration becomes a property of `globalThis`, so `globalThis.appName` is `TS2339` with the other two. Use `var` inside `declare global`.
- **Adding to a built-in prototype without a strong reason.** A method on `Array.prototype` is global, and it can collide with other code or with future language features. The standard method is called `Array.prototype.flat` because the MooTools library had already added its own `flatten`, and a standard `flatten` broke the websites that used it. Prefer a plain function unless a method reads much better.
```

## Practice

```task
id: ag-array-method
title: Add a typed method to Array
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/arr`. Write `second.ts`, which starts with `export {}` to be a module and uses `declare global` to add `second(): T | undefined` to `interface Array<T>`. Assign `Array.prototype.second` a function that returns the element at index 1, and print `["a", "b", "c"].second()`.

  The file must type-check with `tsc --noEmit`, the check looks for `declare global` in it, and the output of `tsx second.ts` must be exactly:

  ```
  b
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/arr
hints:
  - 'Start the file with `export {}`, so that `declare global` is allowed.'
  - 'Inside `declare global`, write `interface Array<T> { second(): T | undefined }`.'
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
  Work in `~/lab/declaration-merging-and-augmentation/arr`. Write `bad.ts` with only a `declare global { interface Array<T> { head(): T | undefined } }` block, with no `import` and no `export`, and run `tsc --noEmit bad.ts` to see `TS2669`. Then fix the file by adding `export {}` as its first line.

  The fixed file must type-check with `tsc --noEmit bad.ts`, and the check looks for `export {}` in it.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/arr
hints:
  - 'First write the file with only the `declare global` block, and run `tsc --noEmit bad.ts` to see `TS2669`.'
  - 'Add `export {}` as the first line to make the file a module.'
  - 'A successful `tsc --noEmit` prints nothing and exits with `0`.'
checks:
  - name: The fixed file type-checks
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
