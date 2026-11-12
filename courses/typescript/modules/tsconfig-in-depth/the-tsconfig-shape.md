---
id: the-tsconfig-shape
title: "The tsconfig shape"
summary: "A `tsconfig.json` is the compiler's instruction sheet: it names which files to compile and how. This lesson lays out the three top-level keys you reach for first — `compilerOptions` for the flags, `include`/`exclude`/`files` for the file set, and `extends` for inheriting a shared base — and shows the compiler reading each one, including the way `extends` pulls a parent's `strict` down into a child config."
minutes: 24
objectives:
  - "Run `tsc` with no arguments and have it read `tsconfig.json`"
  - "Separate `compilerOptions` from the file-selection keys"
  - "Choose between `include`/`exclude` globs and an explicit `files` list"
  - "Inherit a shared base configuration with `extends`"
  - "Recognize that an extended base's flags apply to the child"
sources:
  - title: "TypeScript: What is a tsconfig.json"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html
  - title: "TypeScript tsconfig reference: extends"
    url: https://www.typescriptlang.org/tsconfig/#extends
  - title: "TypeScript tsconfig reference: include"
    url: https://www.typescriptlang.org/tsconfig/#include
resources:
  - title: "TypeScript: The TSConfig Reference"
    url: https://www.typescriptlang.org/tsconfig
    kind: docs
    note: "Every option in one page. This module walks the ones that matter most; the reference is where you look up the rest, grouped by what they affect."
  - title: "The tsconfig/bases project"
    url: https://github.com/tsconfig/bases
    kind: reference
    note: "A set of ready-made base configs for Node, a bundler, and more, each meant to be pulled in through the `extends` key this lesson introduces."
---

## One file the compiler reads

Most of the commands so far in this course named a file: `tsc app.ts`. That is the exception, not the rule. A real project keeps its compiler settings in a `tsconfig.json` at the project root, and you run `tsc` with **no file arguments** — the compiler finds the config, reads which files to compile and every option to apply, and goes. The presence of a `tsconfig.json` is also what marks a directory as the root of a TypeScript project.

The file has a small number of top-level keys. The three you meet first:

- `compilerOptions` — the flags: `target`, `strict`, `module`, and the rest of this module.
- `include`, `exclude`, `files` — which source files are part of the program.
- `extends` — a path to another config to inherit from.

Build a project with a base config, a `tsconfig.json` that extends it, and one source file. Start with the base, which holds the shared settings:

```console runnable
$ mkdir -p ~/lab/tsconfig-in-depth/shape/src

$ cd ~/lab/tsconfig-in-depth/shape

$ cat > base.json <<'EOF'
{
  "compilerOptions": {
    "strict": true,
    "noEmit": true
  }
}
EOF
```

The `tsconfig.json` itself holds almost nothing — it points at the base and says which files to compile:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "extends": "./base.json",
  "include": ["src"]
}
EOF
```

And the source, a function with an un-annotated parameter:

```console runnable
$ cat > src/app.ts <<'EOF'
function double(n) {
  return n * 2
}
console.log(double(21))
EOF
```

## tsc with no arguments

Run `tsc` from the project root with nothing after it. It reads `tsconfig.json`, follows `extends` into `base.json`, applies that `strict: true`, and checks the files that `include` selected:

```console runnable
$ tsc
src/app.ts(1,17): error TS7006: Parameter 'n' implicitly has an 'any' type.
```

That single error proves the whole chain worked. The compiler never saw `strict` written in `tsconfig.json` — it inherited it from `base.json` through `extends`. `strict` turns on `noImplicitAny`, and an un-annotated parameter trips it, so `n` is `TS7006`. Change nothing but the base, and every project extending it changes with it. That is the point of `extends`: one shared file holds the team's settings, and each project is two lines that point at it and list its sources.

Annotate the parameter and the program compiles clean:

```console runnable
$ sed -i 's/double(n)/double(n: number)/' src/app.ts

$ tsc

$ echo "exit $?"
exit 0
```

```quiz
id: shape-extends-inherits
question: "A `tsconfig.json` has `\"extends\": \"./base.json\"` and no `strict` of its own; `base.json` sets `\"strict\": true`. You compile and get `TS7006` on an un-annotated parameter. Why?"
options:
  - text: "`extends` inherits the base's `compilerOptions`, so `strict` (and its `noImplicitAny`) applies to the child project"
    correct: true
  - "`TS7006` fires regardless of configuration"
  - "The child must repeat `strict` for it to take effect"
  - "`extends` only inherits `include`, not `compilerOptions`"
explain: "`extends` merges the parent's `compilerOptions` into the child. The child did not set `strict`, but the base did, so `noImplicitAny` is on and the un-annotated parameter is an error."
```

## include, exclude, and files

Two keys decide which source files make up the program, and they work differently:

- `include` takes an array of glob patterns — `["src"]` means "every `.ts` under `src/`." `exclude` removes patterns from what `include` gathered (it does not add anything on its own); `node_modules`, `bower_components`, and output directories are excluded by default.
- `files` takes an explicit list of individual file paths — no globs, no directory walking. You list exactly the files, and that is the program.

Reach for `include` for an ordinary project where the source tree grows and you do not want to edit the config every time you add a file. Reach for `files` for a small, fixed set where you want precise control — a single-entry build, or a config that compiles exactly one file. If you set neither, the compiler includes every `.ts` file in the directory and below, minus the defaults — rarely what you want once the tree has output or tests in it.

```quiz
id: shape-include-vs-files
question: "What is the difference between `include` and `files` in a tsconfig?"
options:
  - text: "`include` takes glob patterns the compiler expands to a file set; `files` is an explicit list of individual files with no globbing"
    correct: true
  - "`files` supports globs and `include` does not"
  - "They are aliases for the same setting"
  - "`include` is for `.ts` and `files` is for `.d.ts`"
explain: "`include` globs — `[\"src\"]` walks the directory. `files` is a literal list of paths with no expansion, for when you want to name exactly which files compile."
```

## compilerOptions is the rest of this module

Everything else in `tsconfig.json` — `target`, `lib`, the `strict` family, the emit and resolution flags — lives inside `compilerOptions`, and each of the next lessons takes one group of it. For now, hold the shape in your head: a `tsconfig.json` is an object with `compilerOptions` for how to compile, `include`/`exclude`/`files` for what to compile, and optionally `extends` to inherit a shared base. `tsc` with no arguments reads it; `tsc -p path/to/config.json` reads a named one instead.

```mistakes
- **Passing a file to `tsc` when a `tsconfig.json` is present.** TypeScript 7 refuses it with `TS5112` — the config is ignored when you name files on the command line. Run `tsc` with no arguments to use the config, or `tsc --ignoreConfig file.ts` to deliberately skip it.
- **Expecting `exclude` to add files.** `exclude` only subtracts from what `include` matched. A file no `include` pattern covers is not in the program no matter what `exclude` says.
- **Forgetting that `extends` is inheritance.** A flag you cannot find in `tsconfig.json` may be coming from the base it extends. Follow the `extends` path when a setting surprises you.
- **Leaving `include` and `files` both unset in a tree with output.** The compiler then grabs every `.ts` under the root, including stray or generated files. Set `include` to your source directory.
```

## Practice

```task
id: shape-extends-base
title: Inherit strict from a shared base
goal: |
  Work in `~/lab/tsconfig-in-depth/shape-task`. A `base.json` already sets
  `"strict": true` and `"noEmit": true`. A `src/area.ts` has a function with an
  un-annotated parameter. Write a `tsconfig.json` that `extends` the base and
  `include`s `src`, then compile — it should report the implicit-`any` error
  the base's `strict` causes.

  Running `tsc` should print an error ending in:

  ```
  error TS7006: Parameter 'w' implicitly has an 'any' type.
  ```
folder: /home/learner/lab/tsconfig-in-depth/shape-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/shape-task/src
  cat > /home/learner/lab/tsconfig-in-depth/shape-task/base.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "noEmit": true
    }
  }
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/shape-task/src/area.ts <<'EOF'
  function area(w, h: number) {
    return w * h
  }
  console.log(area(3, 4))
  EOF
hints:
  - 'The config needs two keys: `extends` pointing at `./base.json`, and `include` listing `src`.'
  - 'Run `tsc` with no file arguments so it reads the config.'
  - 'The base provides `strict`; you do not repeat it.'
checks:
  - name: The extended config reports the inherited strict error
    run: cd /home/learner/lab/tsconfig-in-depth/shape-task && tsc 2>&1 | grep -q 'TS7006' && echo found
    expect: found
  - name: The config extends the base
    run: 'cd /home/learner/lab/tsconfig-in-depth/shape-task && grep -q ''base.json'' tsconfig.json && echo ok'
    expect: ok
solution: |
  cd ~/lab/tsconfig-in-depth/shape-task
  cat > tsconfig.json <<'EOF'
  {
    "extends": "./base.json",
    "include": ["src"]
  }
  EOF
  tsc
```

```task
id: shape-files-list
title: Compile exactly one file with files
goal: |
  Still in `~/lab/tsconfig-in-depth/shape-task`, there is now a `one.ts` (clean)
  and a `broken.ts` (has a type error). Write a second config `only.json` that
  uses `files` to compile **only** `one.ts` — not `broken.ts` — with `strict`
  and `noEmit` on, so compiling with it is silent.

  Running `tsc -p only.json` should print:

  ```
  clean
  ```
folder: /home/learner/lab/tsconfig-in-depth/shape-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/shape-task
  cat > /home/learner/lab/tsconfig-in-depth/shape-task/one.ts <<'EOF'
  export const one = 1
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/shape-task/broken.ts <<'EOF'
  export const bad: number = "no"
  EOF
hints:
  - 'Use `"files": ["one.ts"]` so `broken.ts` is never in the program.'
  - 'Put `strict` and `noEmit` in `compilerOptions`.'
  - 'Compile the named config with `tsc -p only.json`.'
checks:
  - name: Compiling only.json is clean
    run: cd /home/learner/lab/tsconfig-in-depth/shape-task && tsc -p only.json && echo clean
    expect: clean
  - name: The config names one.ts in files
    run: 'cd /home/learner/lab/tsconfig-in-depth/shape-task && grep -q ''one.ts'' only.json && echo ok'
    expect: ok
solution: |
  cd ~/lab/tsconfig-in-depth/shape-task
  cat > only.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "noEmit": true
    },
    "files": ["one.ts"]
  }
  EOF
  tsc -p only.json && echo clean
```
