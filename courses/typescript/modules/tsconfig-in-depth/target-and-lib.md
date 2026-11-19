---
id: target-and-lib
title: "target and lib"
summary: "`target` sets the JavaScript version that the compiler emits, and that choice decides how much of your modern syntax is rewritten into older forms, such as class fields into assignments in a constructor and `?.` and `??` into longer guards. This lesson emits one file at `es2015` and again at `es2022` to see the down-leveling, and it confirms that the default target of TypeScript 7 leaves modern syntax alone. It notes how `target` picks a default `lib` unless you set one, and it shows the `TS5108` error that you get because `ES5` is no longer a target."
minutes: 26
objectives:
  - "Explain that `target` sets the emitted JavaScript language level"
  - "Read how `target` down-levels class fields, `?.` and `??`"
  - "Know that the default target of TypeScript 7 emits modern syntax unchanged"
  - "Explain how `target` implies a default `lib` that `lib` overrides"
  - "Recognize `TS5108`, the error for the removed `ES5` target"
sources:
  - title: "TSConfig Reference: target"
    url: https://www.typescriptlang.org/tsconfig/#target
  - title: "TypeScript Handbook: Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
  - title: "MDN: Optional chaining (?.)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining
---

## What target controls

`target` answers one question, which version of JavaScript the output may use. The compiler takes your modern TypeScript and emits JavaScript at the level that you name, such as `es2015`, `es2020`, `es2022` or `esnext`. If your source uses syntax newer than the target, the compiler rewrites it into an equivalent that the target supports. That rewriting is called *down-leveling*, and the lower the target, the more of it happens.

Take one file that relies on three modern features, a class field, optional chaining and the nullish coalescing operator:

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

## Down-leveling to es2015

This command prints nothing. Set `target` to `es2015` and emit. ES2015 has classes but not class fields, which arrived in ES2022, and it has neither `?.` nor `??`, so all three must be rewritten:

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

`tsc` prints nothing, because it only writes `feature.js`, and `cat` shows the result. The first line, `"use strict";`, is there because TypeScript 7 always compiles in strict mode. This file has no `import` or `export`, so it is a script, and a script needs the directive to run in strict mode. The class fields `x = 0` and `y = 0` moved into a generated `constructor`. The one-line `p?.x ?? -1` grew into a chain of ternaries. `var _a` declares a temporary that holds `p.x`, so that it is read only once, and `void 0` is another way to write `undefined`. ES2015 has no operator for either check, so the compiler spelled the logic out the long way for an older engine. The code behaves the same.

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

The class fields stay as fields, and `p?.x ?? -1` is emitted as written. The only thing that the compiler removed was the types, so `move(dx: number)` became `move(dx)`. A higher `target` means less transformation and output that reads like the source, but it needs a runtime new enough to run it.

```quiz
id: target-downlevel
question: "You compile a file that uses `?.` and `??` with `target: es2015`. What does the emitted JavaScript look like?"
options:
  - text: "The operators become equivalent ternaries, because ES2015 has neither of them"
    correct: true
  - "The operators stay as `?.` and `??`, because `target` does not affect them"
  - "There is no output, because the compiler refuses to emit and reports an error"
  - "The operators are gone, because they are deleted along with the types"
explain: "`target` down-levels any syntax newer than the target. `?.` and `??` arrived after ES2015, so at `es2015` they are rewritten into longhand with temporaries. Raise the target, and they are emitted unchanged."
```

## The default target leaves modern syntax alone

If you set no `target`, TypeScript 7 uses a modern level by default and emits current syntax without down-leveling. Compile the same file with only `module` set:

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

The output is identical to the `es2022` run, with native fields and native operators. The modern default assumes a modern runtime, which is the right assumption for current Node and current browsers. You lower `target` only when you must support an old engine, and that is rarer every year.

## target implies a lib, and ES5 is gone

Setting `target` has a second effect. When you do not set `lib`, the `target` picks a default `lib` to match. An older target implies an older library, so newer built-in methods disappear from the types. [[ambient-and-global-types]] covers `lib` in depth, including how `lib` overrides the default that `target` implies. `target` governs the emitted syntax, while `lib` governs which built-in types exist, and you can set them separately.

One target that you cannot ask for is `ES5`. For most of the history of TypeScript, `ES5` was the default, so output ran on very old engines. TypeScript 7 removes it entirely:

```console runnable
$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "target": "es5", "module": "esnext" }, "files": ["feature.ts"] }
EOF

$ tsc
tsconfig.json(1,34): error TS5108: Option 'target=ES5' has been removed. Please remove it from your configuration.
```

`TS5108` points at `tsconfig.json`, not at your code. The config is one line, so `(1,34)` is line 1, and column 34 is where the value `"es5"` starts. TypeScript 7 assumes that the runtime has classes, `let` and arrow functions, so it no longer down-levels all the way to ES5. The compiler still writes `feature.js`, down-leveled as for ES2015, but the error makes `tsc` exit with a failure status, so a build that checks it stops. Inherit an old config with `"target": "es5"`, and this is the error. The fix is to delete the line and let the modern default stand.

```quiz
id: target-es5-removed
question: "An inherited `tsconfig.json` sets `\"target\": \"es5\"`. What happens under TypeScript 7?"
options:
  - text: "`TS5108`, because `ES5` has been removed as a target, so you delete the line and the default applies"
    correct: true
  - "ES5 output as before, because old configs keep working"
  - "Nothing visible, because the compiler switches to `ES2015` without a word"
  - "A warning only, because a removed option does not fail the build"
explain: "TypeScript 7 removed `ES5` as a target. The compiler reports `TS5108` and exits with a failure status. It still writes output, down-leveled for ES2015, but a build that checks the status stops. Delete the option, and the default target emits modern syntax."
```

```mistakes
- **Setting a low `target` out of habit.** Every down-level is a transformation that makes the output larger and less like the source. Target the lowest runtime that you support, which for most projects is recent.
- **Confusing `target` with `lib`.** `target` changes the emitted syntax, and `lib` changes which built-in types the compiler knows. Lowering `target` also lowers the implied `lib`, which hides modern methods. Set `lib` yourself if you want new types with old emit.
- **Carrying `target: es5` forward.** TypeScript 7 removed it and reports `TS5108`. Delete the line.
- **Assuming that a high `target` makes code run anywhere.** It does the opposite, because less down-leveling means that the output needs a newer engine. The target is a promise about the runtime, not a free upgrade.
```

## Practice

```task
id: target-emit-compare
title: Emit one file at two targets
goal: |
  Work in `~/lab/tsconfig-in-depth/target-task`. A `widget.ts` uses `??`.
  Write a `tsconfig.json` with `"target": "es2015"` and `"module": "esnext"`
  that compiles `widget.ts`, then build it. The emitted `widget.js` no longer
  contains the `??` operator, and it contains `void 0` instead.

  One check runs `tsc`, looks for `void 0` in `widget.js` and must print
  exactly:

  ```
  downlevelled
  ```

  Another looks for `es2015` in `tsconfig.json`.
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
  - 'The config has this shape: `{ "compilerOptions": { "target": "es2015", "module": "esnext" }, "files": ["widget.ts"] }`.'
  - 'Run `tsc` with no arguments, so that it reads the config and emits.'
  - 'At `es2015`, `??` becomes a guard using `void 0`.'
checks:
  - name: The emitted JS down-leveled the operator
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
  Work in `~/lab/tsconfig-in-depth/target-task`. A config, `legacy.json`, sets
  `"target": "es5"`, which TypeScript 7 rejects with `TS5108`. Edit
  `legacy.json` to change the target to `es2022`, and keep `"noEmit": true`
  and the `files` list, so that compiling it is clean.

  One check runs `tsc -p legacy.json && echo clean`, which must print
  exactly:

  ```
  clean
  ```

  Another makes sure that `es5` no longer appears in `legacy.json`.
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
  - '`TS5108` means that the language no longer supports that `target`, so pick a supported one.'
  - 'Change `"es5"` to `"es2022"` or another modern level.'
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
