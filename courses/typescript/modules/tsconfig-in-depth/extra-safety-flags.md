---
id: extra-safety-flags
title: "Extra safety flags"
summary: "`strict` is the floor, not the ceiling. A handful of stronger checks sit outside the `strict` family because they are stricter than most codebases want by default — `noUncheckedIndexedAccess` makes every index lookup return `T | undefined`, `exactOptionalPropertyTypes` stops an optional property from quietly accepting `undefined`, and `noUnusedLocals`/`noUnusedParameters` flag dead bindings. This lesson turns each one on, reads the error it raises, and explains the real bug it guards against so you can decide which ones a project should adopt."
minutes: 27
objectives:
  - "Understand that these flags are opt-in, on top of `strict`"
  - "See `noUncheckedIndexedAccess` add `| undefined` to index lookups (`TS18048`)"
  - "See `exactOptionalPropertyTypes` reject an explicit `undefined` (`TS2375`)"
  - "See `noUnusedLocals` flag a dead local (`TS6133`)"
  - "Decide which extra flags a project should adopt"
sources:
  - title: "TypeScript tsconfig reference: noUncheckedIndexedAccess"
    url: https://www.typescriptlang.org/tsconfig/#noUncheckedIndexedAccess
  - title: "TypeScript tsconfig reference: exactOptionalPropertyTypes"
    url: https://www.typescriptlang.org/tsconfig/#exactOptionalPropertyTypes
  - title: "TypeScript tsconfig reference: noUnusedLocals"
    url: https://www.typescriptlang.org/tsconfig/#noUnusedLocals
---

## Beyond strict

Setting `strict: true` turns on the family from the last lesson, and that is the right baseline. But a few checks are *stronger* than `strict` and are not part of it — they catch real bugs, but they also reject patterns common enough that the compiler leaves the choice to you. You add them one by one, on top of `strict`, when a project wants the extra safety. This lesson covers the three you are most likely to reach for.

## noUncheckedIndexedAccess

When you read `array[i]` or `record[key]`, TypeScript normally gives you the element type and assumes the element is there. But an out-of-range index or a missing key returns `undefined` at runtime, and the plain types hide that. `noUncheckedIndexedAccess` fixes the gap: it adds `| undefined` to the result of every index access, forcing you to acknowledge the lookup might miss.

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

Both lookups are the bug this flag is for. `names[10]` is past the end of a three-element array, so `picked` is really `undefined`, and calling `.toUpperCase()` on it throws at runtime. `ages["alan"]` has no `"alan"` key, so `n` is `undefined`, and `n + 1` is `NaN`. Without the flag the types said `string` and `number` and both lines compiled; with it, `TS18048` — "possibly `undefined`" — stops you until you check. The fix is a guard (`if (picked) ...`) or the optional chain (`picked?.toUpperCase()`), after which the type narrows to the real element type.

```quiz
id: extra-unchecked-index
question: "With `noUncheckedIndexedAccess` on, what type does `names[10]` have when `names` is `string[]`?"
options:
  - text: "`string | undefined` — the flag adds `| undefined` to every index access so you handle a miss"
    correct: true
  - "`string` — the flag does not change index access"
  - "`undefined` — the flag replaces the element type"
  - "`any` — the index is out of range"
explain: "`noUncheckedIndexedAccess` makes an index lookup return the element type plus `undefined`, because the index may be out of range or the key absent at runtime. You must narrow before using the value."
```

## exactOptionalPropertyTypes

An optional property written `theme?: string` means "this property may be absent." But by default TypeScript also lets you set it to `undefined` explicitly — `{ theme: undefined }` is accepted. Those are subtly different: a key that is *missing* and a key that is *present with the value `undefined`* behave differently to `Object.keys`, to `in`, and to `JSON.stringify`. `exactOptionalPropertyTypes` makes the type honor that distinction: optional means "absent or a `string`," not "a `string` or `undefined`."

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

`TS2375` names the flag directly and tells you the two ways out. If you genuinely want to allow the explicit `undefined`, widen the property to `theme?: string | undefined` — then the error names that fix ("adding `undefined` to the types"). If you do not, drop the key entirely instead of setting it to `undefined`. The flag's value is that it stops you confusing "no theme chosen" with "theme set to nothing," a distinction that causes real bugs when code later checks `"theme" in settings`.

## noUnusedLocals and noUnusedParameters

The last pair is about dead code rather than runtime safety. `noUnusedLocals` flags a local variable you declare and never read; `noUnusedParameters` does the same for function parameters. A leftover binding is usually a sign of an unfinished edit — a value you meant to use, a rename you half-applied.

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

`scratch` is computed and then never used, so `TS6133` flags it. These two flags keep a codebase tidy — no slow accumulation of dead locals — but they can be noisy during active development, when half-written code naturally has unused bindings. A common setup leaves them off in the editor's fast feedback loop and turns them on in the build or lint step, so they gate what ships without nagging mid-edit. (For an intentionally unused parameter, prefixing its name with `_` tells `noUnusedParameters` to allow it.)

```quiz
id: extra-which-strict
question: "Are `noUncheckedIndexedAccess`, `exactOptionalPropertyTypes`, and `noUnusedLocals` enabled by `strict: true`?"
options:
  - text: "No — they are stronger, opt-in flags you add on top of `strict`; `strict` does not include them"
    correct: true
  - "Yes — `strict: true` turns all three on"
  - "Only `noUncheckedIndexedAccess` is part of `strict`"
  - "They are enabled by `target`, not `strict`"
explain: "These three sit outside the `strict` family because they reject patterns many codebases use freely. You enable them individually, on top of `strict`, when you want the extra checking."
```

```mistakes
- **Assuming `strict` already covers these.** It does not. `noUncheckedIndexedAccess`, `exactOptionalPropertyTypes`, and the unused-binding flags are separate opt-ins.
- **Silencing `TS18048` with a non-null `!` everywhere.** The `!` asserts the value is there; if the index can really miss, you have reintroduced the crash. Use a real guard and let the type narrow.
- **Setting an optional property to `undefined` under `exactOptionalPropertyTypes`.** If you mean "absent," omit the key. If you really mean "present and `undefined`," widen the type to `| undefined` on purpose.
- **Running the unused-binding flags in your editor during active work.** They flag the half-written code you are still filling in. Gate them in the build or lint step instead.
```

## Practice

```task
id: extra-guard-index
title: Handle a possibly-undefined lookup
goal: |
  Work in `~/lab/tsconfig-in-depth/extra-task`. Under `noUncheckedIndexedAccess`,
  a `read.ts` fails with `TS18048` because it uses `items[0]` without checking it.
  Fix the code so it compiles — guard the value, or use optional chaining, so the
  compiler sees you handled the `undefined` case.

  After your fix, compiling should print:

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
  - 'The return type is `string`, so make sure every path returns a `string`.'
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
  Still in `~/lab/tsconfig-in-depth/extra-task`, a `total.ts` under
  `noUnusedLocals` reports `TS6133` for a local that is computed and never used.
  Remove the dead local so the file compiles.

  Compiling `tsc -p clean.json` should print:

  ```
  clean
  ```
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
  - '`count` is declared but never read — that is the `TS6133`.'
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
