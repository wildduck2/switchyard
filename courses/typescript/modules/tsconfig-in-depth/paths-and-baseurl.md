---
id: paths-and-baseurl
title: "paths and baseUrl"
summary: "`paths` lets you write an import as `@app/money` instead of `../../money`, and TypeScript 7 changes how it is configured. `baseUrl` is gone, and every path target must be relative. This lesson triggers the two errors that an old config now raises and writes the modern `paths` form that replaces it. Then it shows a common trap. `tsc` resolves the alias for type-checking but emits it unchanged, so an alias needs a runtime resolver before the program can run."
minutes: 27
objectives:
  - "Explain what a `paths` alias does for imports"
  - "Recognize `TS5102`, which says that `baseUrl` has been removed"
  - "Recognize `TS5090`, which says that path targets must be relative"
  - "Write the modern `paths` form with relative targets"
  - "Know that `tsc` does not rewrite the alias in emitted JavaScript"
sources:
  - title: "TSConfig Reference: paths"
    url: https://www.typescriptlang.org/tsconfig/#paths
  - title: "TSConfig Reference: baseUrl"
    url: https://www.typescriptlang.org/tsconfig/#baseUrl
  - title: "Node.js: Subpath imports"
    url: https://nodejs.org/api/packages.html#subpath-imports
---

## What paths buys you

Deep folder trees lead to ugly specifiers, such as `import { format } from "../../../lib/money"`. The `paths` option lets you define an alias, a short prefix that the compiler expands, so that the same import reads `import { format } from "@app/money"`. It is only a convenience for resolution. `paths` tells the compiler how to find the file that a `@app/...` import refers to. Older projects paired `paths` with `baseUrl`, a root folder that non-relative imports were resolved against. TypeScript 7 removed `baseUrl`, and that changes how the whole feature is configured.

## The old config now fails

For years, a `paths` config was written with a `baseUrl` of `./src` and a path target that does not start with `./`. Under TypeScript 7, that config no longer compiles:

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

The commands before `tsc` print nothing. Both errors point at `tsconfig.json`, and `tsc` checks no code until the config is fixed:

- `TS5102` at `(5,5)` points at the `baseUrl` key on line 5 and says that the option is removed. Its indented second line suggests a replacement, `"paths": {"*": ["./src/*"]}`. That maps every bare import to `./src`, the way `baseUrl` used to. An alias such as `@app/*` needs only its own entry with the root folded into the target.
- `TS5090` at `(6,27)` points at the target `"*"` on line 6, which is not relative. Every target must start with `./`, and the message names that fix, "Did you forget a leading './'?".

Together they say the same thing. A `paths` entry must now carry its own relative location, with no `baseUrl` doing half the work.

```quiz
id: paths-removed-baseurl
question: "An old config has `\"baseUrl\": \"./src\"` and `\"paths\": { \"@app/*\": [\"*\"] }`. What does TypeScript 7 report?"
options:
  - text: "`TS5102` and `TS5090`, because `baseUrl` is removed and the target `\"*\"` is not relative"
    correct: true
  - "Nothing, because this is still the recommended configuration"
  - "Only a warning, because `baseUrl` is deprecated but still works"
  - "`TS5108`, because it is the same error as a removed `target`"
explain: "TypeScript 7 removed `baseUrl`, which raises `TS5102`, and now requires `paths` targets to be relative, which raises `TS5090`. The root folder moves into each `paths` value, which must start with `./`."
```

## The modern form

Rewrite it the TypeScript 7 way. Drop `baseUrl` and give the `paths` target the relative `./src/*`. This time the compiler should emit files, so set an explicit `rootDir` and `outDir` as well. Now it compiles cleanly:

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

`tsc` prints nothing, and `echo` prints `exit 0`. `@app/money` now resolves through the single `paths` entry. The `*` captures `money`, and `./src/*` turns it into `./src/money`, which the compiler finds without a `baseUrl`. This is the whole modern pattern, one `paths` map with every target relative, and `rootDir` and `outDir` to describe the emit. The build writes `dist/main.js` and `dist/money.js`.

## The trap: tsc does not rewrite the alias

`paths` is a resolution hint for compile time. It tells the type checker where `@app/money` lives so that it can check your code, but it does not rewrite the import in the emitted JavaScript. Look at the output:

```console runnable
$ cat dist/main.js
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const money_1 = require("@app/money");
console.log((0, money_1.format)(2599));
```

The lab `package.json` has no `"type"` field, so `module: "nodenext"` emits CommonJS. The first line is the strict mode directive. The second marks the file as compiled from an ES module, so that other compiled code can import it the same way. The third is the import, turned into `require`. The last line calls `format` as `(0, money_1.format)`, which calls the function without `money_1` as its `this`, the way the original import would.

The emitted `require("@app/money")` is the alias exactly as you wrote it. At runtime, Node has never heard of `@app`, so `node dist/main.js` fails at once with `Error: Cannot find module '@app/money'`. `tsc` checked your types against the real file and then passed the alias straight through. An alias works at runtime only if something else resolves it, such as a bundler that rewrites imports, the `imports` field in `package.json` for Node subpath imports with a `#app/*` name, or a runtime loader. `paths` on its own makes the type checker happy and leaves the program broken.

This is the most common `paths` mistake, and [[modules]] covers how real resolution works at runtime. The rule to take away is that `paths` is for the compiler only. Give the alias a runtime resolver too, or use a relative import and skip the alias.

```quiz
id: paths-no-rewrite
question: "You compile a project whose `paths` maps `@app/*` to `./src/*`, and the emitted JS still contains `require(\"@app/money\")`. Why, and what do you need?"
options:
  - text: "`paths` only guides how the compiler resolves imports, so you need a runtime resolver such as a bundler, the Node `imports` field or a loader"
    correct: true
  - "A compiler bug, because `tsc` should have rewritten the import"
  - "Nothing, because the alias resolves at runtime once `tsc` has registered it"
  - "A `baseUrl`, because setting it makes `tsc` rewrite the import"
explain: "`paths` is a hint for type-checking only. The emitted import is unchanged, so Node cannot find `@app/money` unless a bundler, Node subpath imports or a loader resolves the alias at runtime."
```

```mistakes
- **Carrying `baseUrl` forward.** TypeScript 7 removed it, and it raises `TS5102`. Move the root folder into the relative `paths` targets.
- **Writing a target that does not start with `./`.** `"@app/*": ["*"]` is now `TS5090`. Every target must start with `./`, as in `["./src/*"]`.
- **Expecting `paths` to make imports work at runtime.** It does not rewrite the emitted code. The alias in the output is unchanged, and Node cannot resolve it without a bundler, the `imports` field or a loader.
- **Reaching for aliases in a small project.** A relative import needs no configuration and no runtime resolver. Use `paths` when deep relative imports hurt, and pair it with a runtime that understands the alias.
```

## Practice

```task
id: paths-modernize
title: Modernize a baseUrl config
goal: |
  Work in `~/lab/tsconfig-in-depth/paths-task`. A `tsconfig.json` uses the
  old `baseUrl` form and fails with `TS5102` and `TS5090`. Rewrite it the
  TypeScript 7 way. Remove `baseUrl` and change the `paths` target to the
  relative `./src/*`, keeping `strict`, `module` and `noEmit`. The alias
  `@lib/*` should still resolve files under `src`.

  One check runs `tsc && echo clean`, which must print exactly:

  ```
  clean
  ```

  Another makes sure that `baseUrl` no longer appears in `tsconfig.json`, and
  a third looks for `./src/*` there.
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
  - 'Delete the whole `baseUrl` line.'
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
  Work in `~/lab/tsconfig-in-depth/paths-task`. A second config, `emit.json`,
  compiles the project to `dist`. Build it, then confirm that the emitted
  `dist/main.js` still contains the alias `@lib/math` unchanged. `tsc`
  resolves the alias for type-checking but does not rewrite it in the output.

  One check runs `tsc -p emit.json` and searches `dist/main.js` for
  `@lib/math`, and it must print exactly:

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
