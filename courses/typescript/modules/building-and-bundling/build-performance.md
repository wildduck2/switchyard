---
id: build-performance
title: "Build performance"
summary: "A build you run a hundred times a day is worth making fast, and this lesson covers the levers that do it: `incremental` writes a `.tsbuildinfo` cache so a rebuild re-checks only what changed, `tsc --build` reads that cache and reports a project as up to date when nothing has, `skipLibCheck` stops the compiler re-checking every dependency's declarations, and splitting the type-check from the emit lets a fast bundler build while `tsc` only checks. Over all of it sits the largest lever of all — TypeScript 7's native compiler, which does the same work several times faster than the compiler that came before."
minutes: 25
objectives:
  - "Cache a build with `incremental` and a `.tsbuildinfo` file"
  - "Read `tsc --build`'s up-to-date and out-of-date reports"
  - "Skip checking dependency declarations with `skipLibCheck`"
  - "Split a fast bundler emit from a `tsc --noEmit` type-check"
  - "Place the native TypeScript 7 compiler as the biggest speedup"
sources:
  - title: "TSConfig reference: incremental"
    url: https://www.typescriptlang.org/tsconfig/#incremental
  - title: "TSConfig reference: skipLibCheck"
    url: https://www.typescriptlang.org/tsconfig/#skipLibCheck
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
resources:
  - title: "TypeScript 7 announcement: a native compiler"
    url: https://devblogs.microsoft.com/typescript/typescript-native-port/
    kind: article
    note: "The single largest build-performance change in years: a native `tsc` that type-checks and emits several times faster. The backdrop for every technique in this lesson and the subject of the native-compiler module."
  - title: "TSConfig reference: tsBuildInfoFile"
    url: https://www.typescriptlang.org/tsconfig/#tsBuildInfoFile
    kind: reference
    note: "Where the incremental cache is written and how to relocate it — useful when you want the `.tsbuildinfo` kept out of the output folder or shared across CI runs."
---

## The cache: incremental builds

A full type-check re-examines every file. For a project you rebuild all day, most of those files have not changed since the last run, and re-checking them is wasted work. `"incremental": true` tells `tsc` to write a `.tsbuildinfo` file recording what it checked, so the next build can skip the files that are untouched:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/incr/src

$ cd ~/lab/building-and-bundling/incr

$ cat > src/index.ts <<'EOF'
export const n: number = 41 + 1
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "incremental": true,
    "module": "nodenext",
    "target": "es2022"
  },
  "include": ["src"]
}
EOF

$ tsc -p .

$ ls
dist
src
tsconfig.json
tsconfig.tsbuildinfo
```

The build left a `tsconfig.tsbuildinfo` beside the config. It is the compiler's memory of this build; delete it and the next run is a cold, full check again. The savings grow with the project — on a small one the difference is invisible, on a large one it is the gap between a slow rebuild and a quick one.

## tsc --build reads the cache

`tsc --build` (or `tsc -b`) is build mode. It is built around that cache: it checks whether a project's inputs are newer than its `.tsbuildinfo` and only rebuilds when they are. With `--verbose` it tells you which it decided and why. A first build has nothing cached, so it is out of date and builds:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/buildmode/src

$ cd ~/lab/building-and-bundling/buildmode

$ cat > src/index.ts <<'EOF'
export const version = "1.0.0"
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "composite": true,
    "module": "nodenext",
    "target": "es2022"
  },
  "include": ["src"]
}
EOF

$ tsc --build --verbose
01:48:55 PM - Projects in this build: 
    * tsconfig.json

01:48:55 PM - Project 'tsconfig.json' is out of date because output file 'tsconfig.tsbuildinfo' does not exist

01:48:55 PM - Building project 'tsconfig.json'...
```

(The timestamps are the wall-clock of your run.) Run it again with nothing changed, and build mode reports the project up to date and does no work:

```console runnable
$ tsc --build --verbose
01:48:56 PM - Projects in this build: 
    * tsconfig.json

01:48:56 PM - Project 'tsconfig.json' is up to date because newest input 'src/index.ts' is older than output 'tsconfig.tsbuildinfo'
```

Change a source file, and the next build sees the input is now newer than the cache and rebuilds just that project:

```console runnable
$ echo 'export const build = 1' >> src/index.ts

$ tsc --build --verbose
01:48:57 PM - Projects in this build: 
    * tsconfig.json

01:48:57 PM - Project 'tsconfig.json' is out of date because output 'tsconfig.tsbuildinfo' is older than input 'src/index.ts'

01:48:57 PM - Building project 'tsconfig.json'...
```

This per-project up-to-date check is what makes build mode scale to many packages: each project is skipped or rebuilt on its own. That is the whole point of project references, where one `tsc --build` walks a graph of projects and rebuilds only the ones affected by a change — the subject of [[project-references-and-monorepos]].

```quiz
id: perf-tsbuildinfo
question: "What is the `.tsbuildinfo` file for?"
options:
  - text: "It caches what the last build checked, so an incremental or `--build` run can skip unchanged files and report a project up to date"
    correct: true
  - "It is the bundled output of the build"
  - "It stores the project's type errors for the editor to show"
  - "It is a lockfile pinning dependency versions"
explain: "`.tsbuildinfo` is the incremental cache. `incremental` and `tsc --build` write and read it to tell what has changed since last time, so they re-check only what they must. Deleting it forces a full cold build."
```

## skipLibCheck: stop re-checking dependencies

Your project depends on packages, and each ships `.d.ts` files. By default `tsc` type-checks those declarations too — thousands of lines of them, on every build, none of it your code. `skipLibCheck` tells the compiler to trust the declaration files and check only your own source, which on a real project is a large, easy saving.

It is not purely a speed knob: it also sidesteps errors that live inside a dependency's `.d.ts`, which you cannot fix anyway. Set up a declaration file with an error in it and watch the two modes differ:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/sliberr/src ~/lab/building-and-bundling/sliberr/vendor

$ cd ~/lab/building-and-bundling/sliberr

$ cat > vendor/broken.d.ts <<'EOF'
export declare const bad: number = 3
EOF

$ cat > src/index.ts <<'EOF'
export const ok: string = "fine"
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": ".",
    "outDir": "dist",
    "module": "nodenext",
    "target": "es2022",
    "strict": true
  },
  "include": ["src", "vendor"]
}
EOF

$ tsc --noEmit -p .
vendor/broken.d.ts(1,36): error TS1039: Initializers are not allowed in ambient contexts.
```

The error is inside the `.d.ts`, not your code — a declaration cannot carry an initializer. Turn on `skipLibCheck` and the compiler stops checking that file, so the build is clean:

```console runnable
$ tsc --noEmit --skipLibCheck -p .

$ echo "exit $?"
exit 0
```

Most projects run with `skipLibCheck` on. The trade is that a genuine type mismatch between two dependencies can slip through unreported — rare, and usually worth the speed. [[tsconfig-in-depth]] places it among the other checking options.

## Split the check from the emit

The bundlers lesson showed the deepest performance split of all. A bundler like esbuild emits in milliseconds but does no type-checking; `tsc` type-checks but is slower. So the fast pipeline runs them in parallel lanes: **esbuild (or tsup) produces the JavaScript**, and **`tsc --noEmit` checks the types** — often as a separate CI step that does not block the build. The emit no longer waits on the full type-check, and you still never ship unchecked code, because the check runs, just not in the critical path.

That only works because `tsc --noEmit` is doing *less* — checking, not emitting — and with `incremental` and `skipLibCheck` on, less still.

## The largest lever

Every technique here shaves work off a build. The biggest single change needs no configuration at all: **TypeScript 7's `tsc` is a native compiler**, rewritten from the ground up, and it type-checks and emits several times faster than the JavaScript-based compiler that preceded it. A project that took uncomfortably long to check under the old `tsc` is simply fast under the new one, with the same command and the same `tsconfig.json`.

You can feel it even on a trivial project — a cold build of a dozen files finishes in a fraction of a second:

```console runnable
$ cd ~/lab/building-and-bundling/incr

$ time tsc -p .

real	0m0.674s
user	0m0.601s
sys	0m0.063s
```

(Your numbers will differ — timing depends on the machine.) On a large codebase the same speedup turns a build you used to wait on into one you barely notice. What the native port changed, and how to move an existing project onto it, is the whole of [[the-native-compiler-and-migration]].

```mistakes
- **Deleting `.tsbuildinfo` as "build junk".** It is the incremental cache. Remove it and every build is a cold one. Keep it (git-ignored), or relocate it with `tsBuildInfoFile` — do not delete it between builds.
- **Running CI with `skipLibCheck` off for no reason.** Re-checking every dependency's declarations on every run is a large cost for little gain. Most projects turn it on.
- **Making the emit wait on a slow full type-check.** If a bundler can emit in milliseconds, do not gate it behind `tsc`'s check. Run `tsc --noEmit` alongside the bundle, not in front of it.
- **Blaming the build when the compiler is the old one.** Much of the slowness people route around with caches is gone in the native TypeScript 7 compiler. Upgrade first, then tune.
```

## Practice

```task
id: perf-incremental-cache
title: Leave an incremental cache
goal: |
  Work in `~/lab/building-and-bundling/task-incr`. Put `export const name: string = "kit"` in `src/index.ts`. Write a `tsconfig.json` with `incremental` on, `rootDir` `src`, `outDir` `dist`. Build with `tsc -p .`.

  After the build, the incremental cache `tsconfig.tsbuildinfo` must exist. Confirm:

  ```
  cached
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-incr/src
hints:
  - 'Set `"incremental": true` in `compilerOptions`.'
  - 'Build with `tsc -p .`.'
  - 'The cache is written as `tsconfig.tsbuildinfo` next to the config.'
checks:
  - name: The build succeeds
    run: cd /home/learner/lab/building-and-bundling/task-incr && tsc -p . && echo ok
    expect: ok
  - name: An incremental cache was written
    run: cd /home/learner/lab/building-and-bundling/task-incr && test -f tsconfig.tsbuildinfo && echo cached
    expect: cached
solution: |
  mkdir -p ~/lab/building-and-bundling/task-incr/src
  cd ~/lab/building-and-bundling/task-incr
  cat > src/index.ts <<'EOF'
  export const name: string = "kit"
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "outDir": "dist",
      "incremental": true,
      "module": "nodenext",
      "target": "es2022"
    },
    "include": ["src"]
  }
  EOF
  tsc -p .
  ls
```

```task
id: perf-skiplibcheck
title: Skip a broken dependency declaration
goal: |
  Work in `~/lab/building-and-bundling/task-slib`. Put a declaration file `vendor/lib.d.ts` with an error inside it — `export declare const x: number = 1` (a declaration may not have an initializer). Put clean code in `src/index.ts`. Write a `tsconfig.json` that includes both `src` and `vendor`.

  Show that a plain `tsc --noEmit` reports the error in the `.d.ts`, but `tsc --noEmit --skipLibCheck` is clean:

  ```
  lib-skipped
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-slib/src /home/learner/lab/building-and-bundling/task-slib/vendor
hints:
  - 'The `.d.ts` error is TS1039 — initializers are not allowed in ambient contexts.'
  - 'A plain `tsc --noEmit` checks the declaration and reports it.'
  - 'Adding `--skipLibCheck` makes the compiler skip the declaration, so the build is clean.'
checks:
  - name: Without skipLibCheck the declaration error is reported
    run: cd /home/learner/lab/building-and-bundling/task-slib && tsc --noEmit -p . 2>&1 | grep -q TS1039 && echo caught
    expect: caught
  - name: With skipLibCheck the build is clean
    run: cd /home/learner/lab/building-and-bundling/task-slib && tsc --noEmit --skipLibCheck -p . && echo lib-skipped
    expect: lib-skipped
solution: |
  mkdir -p ~/lab/building-and-bundling/task-slib/src ~/lab/building-and-bundling/task-slib/vendor
  cd ~/lab/building-and-bundling/task-slib
  cat > vendor/lib.d.ts <<'EOF'
  export declare const x: number = 1
  EOF
  cat > src/index.ts <<'EOF'
  export const ok: string = "fine"
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": ".",
      "outDir": "dist",
      "module": "nodenext",
      "target": "es2022",
      "strict": true
    },
    "include": ["src", "vendor"]
  }
  EOF
  tsc --noEmit -p . 2>&1 | grep TS1039
  tsc --noEmit --skipLibCheck -p . && echo lib-skipped
```
