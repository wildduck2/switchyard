---
id: build-performance
title: "Build performance"
summary: "A build that you run a hundred times a day is worth making fast, and this lesson covers the settings that do it. `incremental` writes a `.tsbuildinfo` cache, so that a rebuild checks again only what changed. `tsc --build` reads that cache and reports a project as up to date when nothing changed. `skipLibCheck` stops the compiler from checking every declaration file again, and splitting the type check from the emit lets a fast bundler build while `tsc` only checks. Above all of it sits the native compiler of TypeScript 7, which does the same work several times faster than the compiler that came before."
minutes: 25
objectives:
  - "Cache a build with `incremental` and a `.tsbuildinfo` file"
  - "Read the up to date and out of date reports of `tsc --build`"
  - "Skip checking declaration files with `skipLibCheck`"
  - "Split a fast bundler emit from a `tsc --noEmit` type check"
  - "Place the native TypeScript 7 compiler as the biggest speedup"
sources:
  - title: "TSConfig Reference: incremental"
    url: https://www.typescriptlang.org/tsconfig/#incremental
  - title: "TSConfig Reference: skipLibCheck"
    url: https://www.typescriptlang.org/tsconfig/#skipLibCheck
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
resources:
  - title: "TypeScript Blog: A 10x Faster TypeScript"
    url: https://devblogs.microsoft.com/typescript/typescript-native-port/
    kind: article
    note: "The largest change to build performance in years, a native `tsc` that type-checks and emits several times faster. It is the backdrop for every technique in this lesson, and [[the-native-compiler-and-migration]] covers it in full."
  - title: "TSConfig Reference: tsBuildInfoFile"
    url: https://www.typescriptlang.org/tsconfig/#tsBuildInfoFile
    kind: reference
    note: "Where the incremental cache is written and how to move it. It helps when you want the `.tsbuildinfo` kept out of the output folder or shared across CI runs."
---

## The cache: incremental builds

A full type check examines every file again. In a project that you rebuild all day, most of those files have not changed since the last run, and checking them again is wasted work. `"incremental": true` tells `tsc` to write a `.tsbuildinfo` file that records what it checked, so that the next build can skip the files that did not change.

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

The commands before `ls` print nothing. `ls` shows the build output in `dist`, the source in `src`, the config and a new file, `tsconfig.tsbuildinfo`, beside the config. It is the memory of the compiler for this build. Delete it, and the next run is a cold, full check again. The savings grow with the project. On a small one, the difference is too small to notice, and on a large one, it is the gap between a slow rebuild and a quick one.

## tsc --build reads the cache

`tsc --build`, or `tsc -b`, is build mode, and it is built around that cache. It checks whether the inputs of a project are newer than its `.tsbuildinfo`, and rebuilds only when they are. With `--verbose`, it tells you what it decided and why. This config sets `composite`, which turns on `incremental` and `declaration` and marks the project as one that other projects can reference. A first build has nothing cached, so the project is out of date and builds.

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

Each report line starts with the time of day of your run, so your times will differ. The lines say three things:

- `Projects in this build:` lists the projects that this build covers, here only `tsconfig.json`.
- `is out of date because output file 'tsconfig.tsbuildinfo' does not exist` gives the reason for building. There is no cache yet.
- `Building project 'tsconfig.json'...` says that the build started. It prints nothing more when it succeeds.

Run it again with nothing changed, and build mode reports the project up to date and does no work.

```console runnable
$ tsc --build --verbose
01:48:56 PM - Projects in this build: 
    * tsconfig.json

01:48:56 PM - Project 'tsconfig.json' is up to date because newest input 'src/index.ts' is older than output 'tsconfig.tsbuildinfo'
```

The reason line now says `is up to date because newest input 'src/index.ts' is older than output 'tsconfig.tsbuildinfo'`. Build mode compared the newest source file with the cache, found the cache newer and skipped the build, so no `Building project` line follows. Change a source file, and the next build sees that the input is now newer than the cache, and rebuilds that project.

```console runnable
$ echo 'export const build = 1' >> src/index.ts

$ tsc --build --verbose
01:48:57 PM - Projects in this build: 
    * tsconfig.json

01:48:57 PM - Project 'tsconfig.json' is out of date because output 'tsconfig.tsbuildinfo' is older than input 'src/index.ts'

01:48:57 PM - Building project 'tsconfig.json'...
```

`echo ... >>` adds a line to `src/index.ts` and prints nothing. The reason line now reads `is out of date because output 'tsconfig.tsbuildinfo' is older than input 'src/index.ts'`, and the `Building project` line follows. This up to date check for each project is what lets build mode scale to many packages, because each project is skipped or rebuilt on its own. That is the point of project references, where one `tsc --build` walks a graph of projects and rebuilds only the ones that a change affects. [[project-references-and-monorepos]] covers them.

```quiz
id: perf-tsbuildinfo
question: "What is the `.tsbuildinfo` file for?"
options:
  - text: "It caches what the last build checked, because an incremental or `--build` run uses it to skip unchanged files and report a project up to date"
    correct: true
  - "It is the bundled output, because `tsc` writes the build into it"
  - "It stores the type errors of the project, because the editor reads them from it"
  - "It is a lockfile, because it pins dependency versions"
explain: "`.tsbuildinfo` is the incremental cache. `incremental` and `tsc --build` write and read it to tell what changed since last time, so they check again only what they must. Deleting it forces a full cold build."
```

## skipLibCheck, stop checking declaration files

Your project depends on packages, and each one ships `.d.ts` files. By default, `tsc` type-checks those declarations too, thousands of lines of them on every build, and none of it is your code. `skipLibCheck` tells the compiler to trust every declaration file, in `node_modules` and in your own project alike, and check only the `.ts` source. On a real project, that is a large, easy saving.

It is not only about speed. It also sidesteps errors inside the `.d.ts` of a dependency, which you cannot fix anyway. Set up a declaration file with an error in it, and watch the two modes differ.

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

`tsc` reports `TS1039` at line 1, column 36 of `vendor/broken.d.ts`, where the initializer `3` starts. A `.d.ts` file is an ambient context, which describes code without running it, so a declaration cannot carry an initializer. The error is inside the `.d.ts`, not in your code. Turn on `skipLibCheck`, and the compiler stops checking that file, so the build is clean.

```console runnable
$ tsc --noEmit --skipLibCheck -p .

$ echo "exit $?"
exit 0
```

`tsc` prints nothing this time, and `echo` prints `exit 0`. Most projects run with `skipLibCheck` on. The trade is that a real type mismatch between two dependencies can slip through unreported. That is rare, and usually worth the speed. [[tsconfig-in-depth]] places it among the other checking options.

## Split the check from the emit

The bundlers lesson showed the biggest split of all. A bundler like esbuild emits in milliseconds but does no type checking, and `tsc` type-checks but is slower. So the fast pipeline runs them side by side. esbuild produces the JavaScript, and `tsc --noEmit` checks the types, often as a separate CI step that does not block the build. The emit no longer waits for the full type check, and you still never ship unchecked code, because the check runs, only outside the path that produces the build.

That works because `tsc --noEmit` does less, checking without emitting, and with `incremental` and `skipLibCheck` on, it does less still.

## The biggest speedup

Every technique here takes work off a build. The biggest single change needs no configuration at all. The `tsc` of TypeScript 7 is a native compiler, ported from JavaScript to Go, and it type-checks and emits several times faster than the compiler written in JavaScript that came before it. The TypeScript team measured about ten times faster on large codebases. A project that took a long time to check under the old `tsc` is fast under the new one, with the same command and the same `tsconfig.json`.

You can see it even on a small project. Remove the cache from the first section, so that the build starts cold, and time it.

```console runnable
$ cd ~/lab/building-and-bundling/incr

$ rm tsconfig.tsbuildinfo

$ time tsc -p .

real	0.674s
user	0.601s
sys	0.063s
```

`cd` and `rm` print nothing, and neither does `tsc`. `time` runs the command and then reports how long it took, in the format that the lab sets for the shell:

- `real` is the wall clock time, from start to finish.
- `user` is the time that the compiler spent running its own code.
- `sys` is the time that the kernel spent working for it, such as reading files.

Your numbers will differ, because timing depends on the machine. This project has one file, and the cold build still finishes in well under a second. On a large codebase, the same speedup turns a build that you used to wait for into one that you barely notice. [[the-native-compiler-and-migration]] covers what the native port changed and how to move an existing project onto it.

```mistakes
- **Deleting `.tsbuildinfo` as build junk.** It is the incremental cache. Remove it, and every build is a cold one. Keep it, ignored by git, or move it with `tsBuildInfoFile`, but do not delete it between builds.
- **Running CI with `skipLibCheck` off for no reason.** Checking the declarations of every dependency on every run is a large cost for little gain. Most projects turn it on.
- **Making the emit wait for a slow full type check.** If a bundler can emit in milliseconds, do not put the check of `tsc` in front of it. Run `tsc --noEmit` next to the bundle, not before it.
- **Blaming the build when the compiler is the old one.** Much of the slowness that people work around with caches is gone in the native TypeScript 7 compiler. Upgrade first, then tune.
```

## Practice

```task
id: perf-incremental-cache
title: Leave an incremental cache
goal: |
  Work in `~/lab/building-and-bundling/task-incr`. Put `export const name: string = "kit"` in `src/index.ts`. Write a `tsconfig.json` with `incremental` on, `rootDir` set to `src` and `outDir` set to `dist`. Build with `tsc -p .`.

  One check runs `tsc -p .` and must print `ok`. Another tests that the incremental cache, `tsconfig.tsbuildinfo`, exists, and must print exactly:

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
  Work in `~/lab/building-and-bundling/task-slib`. Put a declaration file, `vendor/lib.d.ts`, with an error inside it, `export declare const x: number = 1`, because a declaration may not have an initializer. Put clean code in `src/index.ts`. Write a `tsconfig.json` that includes both `src` and `vendor`. A plain `tsc --noEmit` reports the error in the `.d.ts`, but `tsc --noEmit --skipLibCheck` is clean.

  One check runs `tsc --noEmit -p .`, looks for `TS1039` in its output and must print `caught`. Another runs `tsc --noEmit --skipLibCheck -p .` and must print exactly:

  ```
  lib-skipped
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-slib/src /home/learner/lab/building-and-bundling/task-slib/vendor
hints:
  - 'The `.d.ts` error is TS1039, `Initializers are not allowed in ambient contexts.`'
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
