---
id: extra-safety-flags
title: "Extra safety flags"
summary: "`strict` is the floor, not the ceiling. A handful of stronger checks sit outside the `strict` family, because they are stricter than most codebases want by default. `noUncheckedIndexedAccess` makes every index lookup return `T | undefined`, `exactOptionalPropertyTypes` stops an optional property from accepting an explicit `undefined`, and `noUnusedLocals` and `noUnusedParameters` flag dead bindings. This lesson turns each one on, reads the error that it raises and explains the real bug that it guards against, so that you can decide which ones a project should adopt."
minutes: 27
objectives:
  - "Understand that these flags are opt-in, on top of `strict`"
  - "See `noUncheckedIndexedAccess` add `| undefined` to index lookups with `TS18048`"
  - "See `exactOptionalPropertyTypes` reject an explicit `undefined` with `TS2375`"
  - "See `noUnusedLocals` flag a dead local with `TS6133`"
  - "Decide which extra flags a project should adopt"
sources:
  - title: "TSConfig Reference: noUncheckedIndexedAccess"
    url: https://www.typescriptlang.org/tsconfig/#noUncheckedIndexedAccess
  - title: "TSConfig Reference: exactOptionalPropertyTypes"
    url: https://www.typescriptlang.org/tsconfig/#exactOptionalPropertyTypes
  - title: "TSConfig Reference: noUnusedLocals"
    url: https://www.typescriptlang.org/tsconfig/#noUnusedLocals
---

## Beyond strict

Setting `strict: true` turns on the family from the last lesson, and that is the right baseline. But a few checks are stronger than `strict` and are not part of it. They catch real bugs, but they also reject patterns that are common enough for the compiler to leave the choice to you. You add them one by one, on top of `strict`, when a project wants the extra safety. This lesson covers the three that you are most likely to reach for.

## noUncheckedIndexedAccess

When you read `array[i]` or `record[key]`, TypeScript normally gives you the element type and assumes that the element is there. But an index out of range or a missing key returns `undefined` at runtime, and the plain types hide that. `noUncheckedIndexedAccess` closes the gap. It adds `| undefined` to the result of every index access, which forces you to admit that the lookup might miss.

```console runnable
$ mkdir -p ~/lab/tsconfig-in-depth/extra

$ cd ~/lab/tsconfig-in-depth/extra

$ cat > lookup.ts <<'EOF'
const names = ["ada", "alan", "grace"]
const picked = names[10]
console.log(picked.toUpperCase())

const ages: Record<string, number> = { ada: 36 }
const n = ages["alan"]
console.log(n + 1)
EOF

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "noUncheckedIndexedAccess": true, "noEmit": true }, "files": ["lookup.ts"] }
EOF

$ tsc
lookup.ts(3,13): error TS18048: 'picked' is possibly 'undefined'.
lookup.ts(7,13): error TS18048: 'n' is possibly 'undefined'.
```

These commands print nothing until `tsc`. Both lookups are the bug that this flag is for. The first error, at `(3,13)`, points at `picked` in `picked.toUpperCase()`. `names[10]` is past the end of an array of three, so `picked` is `undefined`, and calling `.toUpperCase()` on it throws at runtime. The second, at `(7,13)`, points at `n` in `n + 1`. `ages` has no `"alan"` key, so `n` is `undefined`, and `n + 1` is `NaN`. Without the flag, the types said `string` and `number`, and both lines compiled. With it, `TS18048`, "possibly 'undefined'", stops you until you check. The fix is a guard, such as `if (picked)`, or the optional chain `picked?.toUpperCase()`, after which the type narrows to the real element type.

```quiz
id: extra-unchecked-index
question: "With `noUncheckedIndexedAccess` on, what type does `names[10]` have when `names` is `string[]`?"
options:
  - text: "`string | undefined`, because the flag adds `| undefined` to every index access"
    correct: true
  - "`string`, because the flag does not change index access"
  - "`undefined`, because the flag replaces the element type"
  - "`any`, because the index is out of range"
explain: "`noUncheckedIndexedAccess` makes an index lookup return the element type plus `undefined`, because the index may be out of range or the key may be missing at runtime. You must narrow before using the value."
```

## exactOptionalPropertyTypes

An optional property written `theme?: string` means that the property may be absent. But by default, TypeScript also lets you set it to `undefined` explicitly, so `{ theme: undefined }` is accepted. The two are different. A key that is missing and a key that is present with the value `undefined` behave differently with `in` and `Object.keys`, and when you spread one object over another. Spreading `{ theme: undefined }` over `{ theme: "dark" }` gives `{ theme: undefined }`, while spreading `{}` keeps `"dark"`. `exactOptionalPropertyTypes` makes the type respect that difference, so optional means absent or a `string`, not a `string` or `undefined`.

```console runnable
$ cat > opt.ts <<'EOF'
interface Settings {
  theme?: string
}

const s: Settings = { theme: undefined }
console.log(s)
EOF

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "exactOptionalPropertyTypes": true, "noEmit": true }, "files": ["opt.ts"] }
EOF

$ tsc
opt.ts(5,7): error TS2375: Type '{ theme: undefined; }' is not assignable to type 'Settings' with 'exactOptionalPropertyTypes: true'. Consider adding 'undefined' to the types of the target's properties.
  Types of property 'theme' are incompatible.
    Type 'undefined' is not assignable to type 'string'.
```

The position `(5,7)` points at `s`, the variable that receives the object. `TS2375` names the flag directly, and its first line suggests one way out, "adding 'undefined' to the types of the target's properties". The indented lines narrow the problem to the `theme` property, where `undefined` is not assignable to `string`. If you want to allow the explicit `undefined`, widen the property to `theme?: string | undefined`. If you do not, leave the key out instead of setting it to `undefined`. The flag stops you from confusing a theme that was never chosen with a theme set to nothing, a difference that causes real bugs when code later checks `"theme" in settings`.

## noUnusedLocals and noUnusedParameters

The last pair is about dead code rather than runtime safety. `noUnusedLocals` flags a local variable that you declare and never read, and `noUnusedParameters` does the same for function parameters. A leftover binding is usually a sign of an unfinished edit, such as a value that you meant to use or a rename that you only half applied.

```console runnable
$ cat > calc.ts <<'EOF'
function add(a: number, b: number): number {
  const scratch = a * 2
  return a + b
}
console.log(add(1, 2))
EOF

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "noUnusedLocals": true, "noUnusedParameters": true, "noEmit": true }, "files": ["calc.ts"] }
EOF

$ tsc
calc.ts(2,9): error TS6133: 'scratch' is declared but its value is never read.
```

The position `(2,9)` points at `scratch` on line 2. It is computed and then never used, so `TS6133` flags it. These two flags keep a codebase tidy, with no slow pile-up of dead locals, but they can be noisy during active development, when code that you are still writing naturally has unused bindings. A common setup leaves them out of the config that the editor uses and turns them on in the build or lint step, so that they gate what ships without nagging in the middle of an edit. For a parameter that is unused on purpose, start its name with `_`, and `noUnusedParameters` allows it.

```quiz
id: extra-which-strict
question: "Does `strict: true` enable `noUncheckedIndexedAccess`, `exactOptionalPropertyTypes` and `noUnusedLocals`?"
options:
  - text: "No, because they are stronger opt-in flags that you add on top of `strict`"
    correct: true
  - "Yes, because `strict: true` turns all three on"
  - "Only `noUncheckedIndexedAccess`, because it is the one index check in the family"
  - "No, because `target` enables them instead"
explain: "These three sit outside the `strict` family, because they reject patterns that many codebases use freely. You enable them one by one, on top of `strict`, when you want the extra checking."
```

```mistakes
- **Assuming that `strict` already covers these.** It does not. `noUncheckedIndexedAccess`, `exactOptionalPropertyTypes` and the flags for unused bindings are separate opt-ins.
- **Silencing `TS18048` with a non-null `!` everywhere.** The `!` asserts that the value is there. If the index can miss, you have brought the crash back. Use a real guard, and let the type narrow.
- **Setting an optional property to `undefined` under `exactOptionalPropertyTypes`.** If you mean absent, leave the key out. If you mean present and `undefined`, widen the type to `| undefined` on purpose.
- **Running the flags for unused bindings in your editor during active work.** They flag the code that you are still writing. Gate them in the build or lint step instead.
```

## Practice

```task
id: extra-guard-index
title: Handle a lookup that may be undefined
goal: |
  Work in `~/lab/tsconfig-in-depth/extra-task`. Under
  `noUncheckedIndexedAccess`, a `read.ts` fails with `TS18048`, because it
  uses `items[0]` without checking it. Fix the code so that it compiles.
  Guard the value or use optional chaining, so that the compiler sees that
  you handled the `undefined` case.

  One check runs `tsc && echo clean`, which must print exactly:

  ```
  clean
  ```
folder: /home/learner/lab/tsconfig-in-depth/extra-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/extra-task
  cat > /home/learner/lab/tsconfig-in-depth/extra-task/read.ts <<'EOF'
  function firstUpper(items: string[]): string {
    const head = items[0]
    return head.toUpperCase()
  }
  console.log(firstUpper(["duck"]))
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/extra-task/tsconfig.json <<'EOF'
  { "compilerOptions": { "strict": true, "noUncheckedIndexedAccess": true, "noEmit": true }, "files": ["read.ts"] }
  EOF
hints:
  - 'Under the flag, `items[0]` is `string | undefined`.'
  - 'Guard with `if (head === undefined) return ""` before using it, or return `head?.toUpperCase() ?? ""`.'
  - 'The return type is `string`, so make sure that every path returns a `string`.'
checks:
  - name: The guarded code compiles cleanly
    run: cd /home/learner/lab/tsconfig-in-depth/extra-task && tsc && echo clean
    expect: clean
solution: |
  cd ~/lab/tsconfig-in-depth/extra-task
  cat > read.ts <<'EOF'
  function firstUpper(items: string[]): string {
    const head = items[0]
    if (head === undefined) return ""
    return head.toUpperCase()
  }
  console.log(firstUpper(["duck"]))
  EOF
  tsc && echo clean
```

```task
id: extra-remove-dead-local
title: Clear a noUnusedLocals error
goal: |
  Work in `~/lab/tsconfig-in-depth/extra-task`. Under `noUnusedLocals`, a
  `total.ts` reports `TS6133` for a local that is computed and never used.
  Remove the dead local, so that the file compiles.

  One check runs `tsc -p clean.json && echo clean`, which must print
  exactly:

  ```
  clean
  ```

  Another makes sure that `const count` no longer appears in `total.ts`.
folder: /home/learner/lab/tsconfig-in-depth/extra-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/extra-task
  cat > /home/learner/lab/tsconfig-in-depth/extra-task/total.ts <<'EOF'
  function total(prices: number[]): number {
    const count = prices.length
    let sum = 0
    for (const p of prices) sum += p
    return sum
  }
  console.log(total([1, 2, 3]))
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/extra-task/clean.json <<'EOF'
  { "compilerOptions": { "strict": true, "noUnusedLocals": true, "noEmit": true }, "files": ["total.ts"] }
  EOF
hints:
  - '`count` is declared but never read, which is the `TS6133`.'
  - 'Delete the `const count = prices.length` line.'
  - 'Compile with `tsc -p clean.json`.'
checks:
  - name: The tidied file compiles cleanly
    run: cd /home/learner/lab/tsconfig-in-depth/extra-task && tsc -p clean.json && echo clean
    expect: clean
  - name: The dead local is gone
    run: cd /home/learner/lab/tsconfig-in-depth/extra-task && grep -q 'const count' total.ts && echo stillthere || echo removed
    expect: removed
solution: |
  cd ~/lab/tsconfig-in-depth/extra-task
  cat > total.ts <<'EOF'
  function total(prices: number[]): number {
    let sum = 0
    for (const p of prices) sum += p
    return sum
  }
  console.log(total([1, 2, 3]))
  EOF
  tsc -p clean.json && echo clean
```
