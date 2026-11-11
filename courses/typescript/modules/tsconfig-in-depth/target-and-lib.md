---
id: target-and-lib
title: "target and lib"
summary: "`target` sets the JavaScript version the compiler emits, and that choice drives how much of your modern syntax gets rewritten into older forms — class fields into constructor assignments, `?.` and `??` into verbose guards. This lesson watches one file emit at `es2015` and again at `es2022` to see the down-levelling, confirms that TypeScript 7's default target leaves modern syntax alone, notes how `target` picks a default `lib` unless you set one, and meets the `TS5108` you get because `ES5` is no longer a target at all."
minutes: 26
objectives:
  - "Explain that `target` sets the emitted JavaScript language level"
  - "Read how `target` down-levels class fields, `?.` and `??`"
  - "Know that TypeScript 7's default target emits modern syntax unchanged"
  - "Explain how `target` implies a default `lib` that `lib` overrides"
  - "Recognize `TS5108`: `ES5` has been removed as a target"
sources:
  - title: "TypeScript tsconfig reference: target"
    url: https://www.typescriptlang.org/tsconfig/#target
  - title: "TypeScript Handbook: Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
  - title: "MDN: Optional chaining (?.)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining
---

## What target controls

`target` answers one question: **what version of JavaScript may the output use?** The compiler takes your modern TypeScript and emits JavaScript at the level you name — `es2015`, `es2020`, `es2022`, `esnext`. If your source uses syntax newer than the target, the compiler rewrites it into an equivalent that the target supports. That rewriting is called **down-levelling**, and the lower the target, the more of it happens.

Take one file that leans on three modern features — a class field, optional chaining, and the nullish-coalescing operator:

```console runnable
$ mkdir -p ~/lab/tsconfig-in-depth/target

$ cd ~/lab/tsconfig-in-depth/target

$ cat > feature.ts <<'EOF'
class Point {
  x = 0
  y = 0
  move(dx: number) {
    this.x += dx
  }
}
const p: Point | null = new Point()
const nearby = p?.x ?? -1
console.log(nearby)
EOF
```

## Down-levelling to es2015

Set `target` to `es2015` and emit. ES2015 has classes but not class *fields* (those are ES2022), and it has neither `?.` nor `??`, so all three must be rewritten:

```console runnable
$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "target": "es2015", "module": "esnext" }, "files": ["feature.ts"] }
EOF

$ tsc

$ cat feature.js
"use strict";
var _a;
class Point {
    constructor() {
        this.x = 0;
        this.y = 0;
    }
    move(dx) {
        this.x += dx;
    }
}
const p = new Point();
const nearby = (_a = p === null || p === void 0 ? void 0 : p.x) !== null && _a !== void 0 ? _a : -1;
console.log(nearby);
```

Look at what changed. The class fields `x = 0` and `y = 0` moved into a generated `constructor`. The one-line `p?.x ?? -1` exploded into a chain of ternaries with a temporary `_a` and `void 0` (that is just `undefined`), because ES2015 has no operator for either check. The code *behaves* identically — it is the same logic — but the compiler had to spell it out the long way for an older engine.

## The same file at es2022

Raise the target to `es2022`, which has native class fields and both operators, and the rewriting stops:

```console runnable
$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "target": "es2022", "module": "esnext" }, "files": ["feature.ts"] }
EOF

$ tsc

$ cat feature.js
"use strict";
class Point {
    x = 0;
    y = 0;
    move(dx) {
        this.x += dx;
    }
}
const p = new Point();
const nearby = p?.x ?? -1;
console.log(nearby);
```

The class fields stay as fields, and `p?.x ?? -1` emits verbatim. The only thing the compiler removed was the types — `move(dx: number)` became `move(dx)`. A higher `target` means less transformation and output that reads like the source, at the cost of needing a runtime new enough to run it.

```quiz
id: target-downlevel
question: "You compile a file using `?.` and `??` with `target: es2015`. What does the emitted JavaScript look like?"
options:
  - text: "The operators are rewritten into equivalent ternary/guard expressions, because ES2015 has neither"
    correct: true
  - "The operators stay as `?.` and `??` — `target` does not affect them"
  - "The compiler refuses to emit and reports an error"
  - "The operators are deleted along with the types"
explain: "`target` down-levels any syntax newer than the target. `?.` and `??` are post-ES2015, so at `es2015` they are rewritten into longhand with temporaries. Raise the target and they emit unchanged."
```

## The default target leaves modern syntax alone

If you set no `target`, TypeScript 7 defaults to a modern level — it emits current syntax without down-levelling. Compile the same file with only `module` set and nothing else:

```console runnable
$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "module": "esnext" }, "files": ["feature.ts"] }
EOF

$ tsc

$ cat feature.js
"use strict";
class Point {
    x = 0;
    y = 0;
    move(dx) {
        this.x += dx;
    }
}
const p = new Point();
const nearby = p?.x ?? -1;
console.log(nearby);
```

Native fields, native operators — identical to the `es2022` run. The modern default assumes a modern runtime, which is the right assumption for current Node and current browsers. You lower `target` only when you must support an old engine, and that is rarer every year.

## target implies a lib, and ES5 is gone

Setting `target` has a second effect: when you do not set `lib`, the `target` picks a default `lib` to match — an older target implies an older library, so newer built-in methods disappear from the types. The module [[ambient-and-global-types]] covers `lib` in depth, including how `lib` overrides the default that `target` implies; the short version is that `target` governs *emitted syntax* while `lib` governs *which built-in types exist*, and you can set them independently.

One target you cannot ask for is `ES5`. For most of TypeScript's history `ES5` was the default, so output ran on very old engines. TypeScript 7 removes it entirely:

```console runnable
$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "target": "es5", "module": "esnext" }, "files": ["feature.ts"] }
EOF

$ tsc
tsconfig.json(1,34): error TS5108: Option 'target=ES5' has been removed. Please remove it from your configuration.
```

`TS5108` is a configuration error — it points at the line in `tsconfig.json`, not at your code, because the compiler rejected the option before compiling anything. The modern language assumes classes, `let`, and arrow functions exist in the runtime, so down-levelling all the way to ES5 is no longer supported. Inherit an old config with `"target": "es5"` and this is the error; the fix is to delete the line and let the modern default stand.

```quiz
id: target-es5-removed
question: "An inherited `tsconfig.json` sets `\"target\": \"es5\"`. What happens under TypeScript 7?"
options:
  - text: "`TS5108` — `ES5` has been removed as a target; remove the line and the modern default applies"
    correct: true
  - "It compiles, emitting ES5 as before"
  - "`ES5` silently becomes `ES2015`"
  - "Only a warning, not an error"
explain: "TypeScript 7 removed `ES5` as a target. The compiler reports `TS5108`, a configuration error, and refuses until you remove the option. The default target already emits modern syntax."
```

```mistakes
- **Setting a low `target` out of habit.** Every down-level is a transformation that makes the output larger and less like the source. Target the lowest runtime you actually support, which for most projects is recent.
- **Confusing `target` with `lib`.** `target` changes emitted syntax; `lib` changes which built-in types the compiler knows. Lowering `target` also lowers the implied `lib`, hiding modern methods — set `lib` explicitly if you want new types with old emit.
- **Carrying `target: es5` forward.** TypeScript 7 removed it (`TS5108`). Delete the line.
- **Assuming a high `target` makes code run anywhere.** It does the opposite — less down-levelling means the output needs a newer engine. The target is a promise about the runtime, not a free upgrade.
```

## Practice

```task
id: target-emit-compare
title: Emit one file at two targets
goal: |
  Work in `~/lab/tsconfig-in-depth/target-task`. A `widget.ts` uses `??`.
  Write a `tsconfig.json` with `"target": "es2015"` and `"module": "esnext"`,
  compiling `widget.ts`, then build it and confirm the emitted `widget.js`
  down-levelled `??` (it no longer contains the `??` operator — it contains
  `void 0`).

  A check that greps the output for `void 0` should print:

  ```
  downlevelled
  ```
folder: /home/learner/lab/tsconfig-in-depth/target-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/target-task
  cat > /home/learner/lab/tsconfig-in-depth/target-task/widget.ts <<'EOF'
  function label(name: string | null): string {
    return name ?? "anon"
  }
  console.log(label(null))
  EOF
hints:
  - 'Shape: `{ "compilerOptions": { "target": "es2015", "module": "esnext" }, "files": ["widget.ts"] }`.'
  - 'Run `tsc` with no arguments so it reads the config and emits.'
  - 'At `es2015`, `??` becomes a guard using `void 0`.'
checks:
  - name: The emitted JS down-levelled the operator
    run: cd /home/learner/lab/tsconfig-in-depth/target-task && tsc && grep -q 'void 0' widget.js && echo downlevelled
    expect: downlevelled
  - name: The config targets es2015
    run: 'cd /home/learner/lab/tsconfig-in-depth/target-task && grep -q ''es2015'' tsconfig.json && echo ok'
    expect: ok
solution: |
  cd ~/lab/tsconfig-in-depth/target-task
  cat > tsconfig.json <<'EOF'
  { "compilerOptions": { "target": "es2015", "module": "esnext" }, "files": ["widget.ts"] }
  EOF
  tsc && grep -q 'void 0' widget.js && echo downlevelled
```

```task
id: target-remove-es5
title: Fix a config that still asks for ES5
goal: |
  Still in `~/lab/tsconfig-in-depth/target-task`, a config `legacy.json` sets
  `"target": "es5"`, which TypeScript 7 rejects with `TS5108`. Edit `legacy.json`
  to change the target to `es2022` (keeping `"noEmit": true` and the `files`
  list), so compiling it is clean.

  Compiling the fixed config should print:

  ```
  clean
  ```
folder: /home/learner/lab/tsconfig-in-depth/target-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/target-task
  cat > /home/learner/lab/tsconfig-in-depth/target-task/app.ts <<'EOF'
  export const version = "1.0"
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/target-task/legacy.json <<'EOF'
  {
    "compilerOptions": {
      "target": "es5",
      "noEmit": true
    },
    "files": ["app.ts"]
  }
  EOF
hints:
  - '`TS5108` means the `target` is removed from the language; pick a real one.'
  - 'Change `"es5"` to `"es2022"` (or another modern level).'
  - 'Compile the named config with `tsc -p legacy.json`.'
checks:
  - name: The fixed config compiles cleanly
    run: cd /home/learner/lab/tsconfig-in-depth/target-task && tsc -p legacy.json && echo clean
    expect: clean
  - name: ES5 is gone from the config
    run: cd /home/learner/lab/tsconfig-in-depth/target-task && grep -qi 'es5' legacy.json && echo stillthere || echo removed
    expect: removed
solution: |
  cd ~/lab/tsconfig-in-depth/target-task
  cat > legacy.json <<'EOF'
  {
    "compilerOptions": {
      "target": "es2022",
      "noEmit": true
    },
    "files": ["app.ts"]
  }
  EOF
  tsc -p legacy.json && echo clean
```
