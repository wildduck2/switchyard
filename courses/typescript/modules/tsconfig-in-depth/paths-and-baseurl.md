---
id: paths-and-baseurl
title: "paths and baseUrl"
summary: "`paths` lets you write an import as `@app/money` instead of `../../money`, and TypeScript 7 reshapes how it is configured: `baseUrl` is gone and every path target must be relative. This lesson triggers the two removal errors an old config now raises, writes the modern `paths` form that replaces it, and then exposes the gotcha that catches everyone — `tsc` resolves the alias for type-checking but emits it unchanged, so an alias needs a runtime resolver to actually run."
minutes: 27
objectives:
  - "Explain what a `paths` alias does for imports"
  - "Recognize `TS5102`: `baseUrl` has been removed"
  - "Recognize `TS5090`: non-relative path targets are not allowed"
  - "Write the modern `paths` form with relative targets"
  - "Know that `tsc` does not rewrite the alias in emitted JavaScript"
sources:
  - title: "TypeScript tsconfig reference: paths"
    url: https://www.typescriptlang.org/tsconfig/#paths
  - title: "TypeScript tsconfig reference: baseUrl"
    url: https://www.typescriptlang.org/tsconfig/#baseUrl
  - title: "Node.js: subpath imports"
    url: https://nodejs.org/api/packages.html#subpath-imports
---

## What paths buys you

Deep import trees breed ugly specifiers: `import { format } from "../../../lib/money"`. The `paths` option lets you define an alias — a short prefix the compiler expands — so the same import reads `import { format } from "@app/money"`. It is purely a convenience for resolution: `paths` tells the *compiler* how to find the file a `@app/...` import refers to. Older projects paired `paths` with `baseUrl`, a root that non-relative imports resolved against. TypeScript 7 removed `baseUrl`, and that changes how the whole feature is configured.

## The old config now errors

Here is the way a `paths` config was written for years — a `baseUrl` of `./src` and bare (non-relative) path targets. Under TypeScript 7 it no longer compiles:

```console runnable
$ mkdir -p ~/lab/tsconfig-in-depth/paths/src

$ cd ~/lab/tsconfig-in-depth/paths

$ cat > src/money.ts <<'EOF'
export function format(cents: number): string {
  return "$" + (cents / 100).toFixed(2)
}
EOF

$ cat > src/main.ts <<'EOF'
import { format } from "@app/money"

console.log(format(2599))
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "strict": true,
    "module": "nodenext",
    "baseUrl": "./src",
    "paths": { "@app/*": ["*"] },
    "noEmit": true
  },
  "include": ["src"]
}
EOF

$ tsc
tsconfig.json(5,5): error TS5102: Option 'baseUrl' has been removed. Please remove it from your configuration.
  Use '"paths": {"*": ["./src/*"]}' instead.
tsconfig.json(6,27): error TS5090: Non-relative paths are not allowed. Did you forget a leading './'?
```

Two configuration errors, both pointing at `tsconfig.json`:

- **`TS5102`** — `baseUrl` is removed. The message even hands you the replacement shape: fold the root into the `paths` targets instead. The compiler resolves aliases without a separate base now.
- **`TS5090`** — the path target `"*"` is non-relative. Every target must start with `./`. The flag is explicit about the fix ("Did you forget a leading `./`?").

Together they say the same thing: a `paths` entry must now carry its own relative location, with no `baseUrl` doing half the work.

```quiz
id: paths-removed-baseurl
question: "An old config has `\"baseUrl\": \"./src\"` and `\"paths\": { \"@app/*\": [\"*\"] }`. What does TypeScript 7 report?"
options:
  - text: "`TS5102` (`baseUrl` removed) and `TS5090` (non-relative path target) — the modern form folds the root into relative `paths` targets"
    correct: true
  - "Nothing — this is still the recommended configuration"
  - "Only a warning about `baseUrl`"
  - "`TS5108`, the same error as a removed `target`"
explain: "TypeScript 7 removed `baseUrl` (`TS5102`) and now requires `paths` targets to be relative (`TS5090`). The base is folded into each `paths` value, which must start with `./`."
```

## The modern form

Rewrite it the TypeScript 7 way: drop `baseUrl`, give the `paths` target a relative `./src/*`, and — because we will emit this time — set an explicit `rootDir` and `outDir`. Now it compiles clean:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "strict": true,
    "module": "nodenext",
    "rootDir": "src",
    "outDir": "dist",
    "paths": { "@app/*": ["./src/*"] }
  },
  "include": ["src"]
}
EOF

$ tsc

$ echo "exit $?"
exit 0
```

`@app/money` now resolves through the single `paths` entry: the `*` captures `money`, and `./src/*` places it at `./src/money`, which the compiler finds. No `baseUrl` needed. This is the whole modern pattern — one `paths` map, every target relative, and `rootDir`/`outDir` describing the emit.

## The gotcha: tsc does not rewrite the alias

Here is what surprises everyone. `paths` is a *compile-time* resolution hint. It tells the type checker where `@app/money` lives so it can check your code — but it does **not** rewrite the import in the emitted JavaScript. Look at the output:

```console runnable
$ cat dist/main.js
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const money_1 = require("@app/money");
console.log((0, money_1.format)(2599));
```

The emitted `require("@app/money")` is the alias verbatim — exactly what you wrote. At runtime Node has never heard of `@app`, so this file throws `Cannot find module '@app/money'` the moment it runs. `tsc` checked your types against the real file and then handed the alias straight through. An alias only works at runtime if something *else* resolves it: a bundler that rewrites imports, Node's own `imports` field in `package.json` (subpath imports, the `#app/*` form), or a runtime loader. `paths` by itself makes the type checker happy and the program broken.

This is the single most common `paths` mistake, and the module [[modules]] covers how real resolution works at runtime. The rule to carry out of here: `paths` is for the compiler's eyes; give the alias a runtime resolver too, or use a relative import and skip the alias.

```quiz
id: paths-no-rewrite
question: "You compile a project whose `paths` maps `@app/*` to `./src/*`, and the emitted JS still contains `require(\"@app/money\")`. Why, and what do you need?"
options:
  - text: "`paths` only guides the compiler's resolution; it does not rewrite emitted imports. You need a runtime resolver — a bundler, Node's `imports` field, or a loader — for the alias to work when the code runs"
    correct: true
  - "It is a compiler bug; `tsc` should have rewritten the import"
  - "The alias will resolve at runtime automatically because `tsc` registered it"
  - "You must set `baseUrl` to make the rewrite happen"
explain: "`paths` is a compile-time hint for type-checking only. The emitted import is verbatim, so Node cannot find `@app/money` unless a bundler, Node subpath imports, or a loader resolves the alias at runtime."
```

```mistakes
- **Carrying `baseUrl` forward.** TypeScript 7 removed it (`TS5102`). Fold the root into the relative `paths` targets.
- **Writing a bare path target.** `"@app/*": ["*"]` is now `TS5090`. Every target must start with `./`, as in `["./src/*"]`.
- **Expecting `paths` to make imports work at runtime.** It does not rewrite emit. The alias in the output is literal, and Node cannot resolve it without a bundler, Node's `imports` field, or a loader.
- **Reaching for aliases in a small project.** A relative import needs no configuration and no runtime resolver. Use `paths` when the import depth genuinely hurts, and pair it with a runtime that understands the alias.
```

## Practice

```task
id: paths-modernize
title: Modernize a baseUrl config
goal: |
  Work in `~/lab/tsconfig-in-depth/paths-task`. A `tsconfig.json` uses the old
  `baseUrl` form and fails with `TS5102` and `TS5090`. Rewrite it the TypeScript 7
  way: remove `baseUrl`, and change the `paths` target to the relative `./src/*`,
  keeping `strict`, `module`, and `noEmit`. The alias `@lib/*` should still resolve
  files under `src`.

  After your fix, compiling should print:

  ```
  clean
  ```
folder: /home/learner/lab/tsconfig-in-depth/paths-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/paths-task/src
  cat > /home/learner/lab/tsconfig-in-depth/paths-task/src/math.ts <<'EOF'
  export function dbl(n: number): number {
    return n * 2
  }
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/paths-task/src/main.ts <<'EOF'
  import { dbl } from "@lib/math"

  console.log(dbl(21))
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/paths-task/tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "module": "nodenext",
      "baseUrl": "./src",
      "paths": { "@lib/*": ["*"] },
      "noEmit": true
    },
    "include": ["src"]
  }
  EOF
hints:
  - 'Delete the `baseUrl` line entirely.'
  - 'Change the target `["*"]` to the relative `["./src/*"]`.'
  - 'Run `tsc` with no arguments to read the config.'
checks:
  - name: The modernized config compiles cleanly
    run: cd /home/learner/lab/tsconfig-in-depth/paths-task && tsc && echo clean
    expect: clean
  - name: baseUrl is gone
    run: cd /home/learner/lab/tsconfig-in-depth/paths-task && grep -q 'baseUrl' tsconfig.json && echo stillthere || echo removed
    expect: removed
  - name: The path target is relative
    run: 'cd /home/learner/lab/tsconfig-in-depth/paths-task && grep -q ''./src/\*'' tsconfig.json && echo ok'
    expect: ok
solution: |
  cd ~/lab/tsconfig-in-depth/paths-task
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "module": "nodenext",
      "paths": { "@lib/*": ["./src/*"] },
      "noEmit": true
    },
    "include": ["src"]
  }
  EOF
  tsc && echo clean
```

```task
id: paths-emit-verbatim
title: Prove the alias is not rewritten
goal: |
  Still in `~/lab/tsconfig-in-depth/paths-task`, a second config `emit.json`
  compiles the project to `dist`. Build it, then confirm the emitted
  `dist/main.js` still contains the alias `@lib/math` verbatim — `tsc` resolves
  the alias for type-checking but does not rewrite it in the output.

  A check that greps the emitted JS for the alias should print:

  ```
  verbatim
  ```
folder: /home/learner/lab/tsconfig-in-depth/paths-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/paths-task/src
  cat > /home/learner/lab/tsconfig-in-depth/paths-task/src/math.ts <<'EOF'
  export function dbl(n: number): number {
    return n * 2
  }
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/paths-task/src/main.ts <<'EOF'
  import { dbl } from "@lib/math"

  console.log(dbl(21))
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/paths-task/emit.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "module": "nodenext",
      "rootDir": "src",
      "outDir": "dist",
      "paths": { "@lib/*": ["./src/*"] }
    },
    "include": ["src"]
  }
  EOF
hints:
  - 'Compile with `tsc -p emit.json`.'
  - 'The output lands in `dist/main.js`.'
  - 'The emitted `require(...)` keeps the alias `@lib/math` unchanged.'
checks:
  - name: The emitted JS keeps the alias verbatim
    run: cd /home/learner/lab/tsconfig-in-depth/paths-task && tsc -p emit.json && grep -q '@lib/math' dist/main.js && echo verbatim
    expect: verbatim
solution: |
  cd ~/lab/tsconfig-in-depth/paths-task
  tsc -p emit.json && grep -q '@lib/math' dist/main.js && echo verbatim
```
