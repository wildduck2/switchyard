---
id: the-tsconfig-shape
title: "The tsconfig shape"
summary: "A `tsconfig.json` tells the compiler which files to compile and how. This lesson lays out the three top-level keys that you reach for first. `compilerOptions` holds the flags, `include`, `exclude` and `files` choose the file set, and `extends` inherits a shared base. It shows the compiler reading each one, including the way `extends` carries the options of a base config into a child config."
minutes: 24
objectives:
  - "Run `tsc` with no arguments and have it read `tsconfig.json`"
  - "Separate `compilerOptions` from the file-selection keys"
  - "Choose between `include` and `exclude` globs and an explicit `files` list"
  - "Inherit a shared base configuration with `extends`"
  - "Recognize that the flags of an extended base apply to the child"
sources:
  - title: "TypeScript Handbook: What is a tsconfig.json"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html
  - title: "TSConfig Reference: extends"
    url: https://www.typescriptlang.org/tsconfig/#extends
  - title: "TSConfig Reference: include"
    url: https://www.typescriptlang.org/tsconfig/#include
resources:
  - title: "TSConfig Reference"
    url: https://www.typescriptlang.org/tsconfig
    kind: docs
    note: "Every option on one page. This module walks through the ones that matter most, and the reference is where you look up the rest, grouped by what they affect."
  - title: "GitHub: tsconfig/bases"
    url: https://github.com/tsconfig/bases
    kind: reference
    note: "A set of ready-made base configs for Node, a bundler and more, each meant to be pulled in through the `extends` key that this lesson introduces."
---

## One file the compiler reads

Most of the commands so far in this course named a file, such as `tsc app.ts`. That is the exception, not the rule. A real project keeps its compiler settings in a `tsconfig.json` at the project root, and you run `tsc` with no file arguments. The compiler finds the config, reads which files to compile and every option to apply, and runs. A `tsconfig.json` also marks its directory as the root of a TypeScript project.

The file has a small number of top-level keys. These are the three that you meet first:

- `compilerOptions` holds the flags, such as `target`, `strict`, `module` and the rest of this module.
- `include`, `exclude` and `files` choose which source files are part of the program.
- `extends` names another config to inherit from.

Build a project with a base config, a `tsconfig.json` that extends it and one source file. Start with the base, which holds the shared settings:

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

This command prints nothing, and neither do the next two. The `tsconfig.json` itself holds almost nothing. It points at the base and says which files to compile:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "extends": "./base.json",
  "include": ["src"]
}
EOF
```

Then write the source, a function with a parameter that has no type annotation:

```console runnable
$ cat > src/app.ts <<'EOF'
function double(n) {
  return n * 2
}
console.log(double(21))
EOF
```

## tsc with no arguments

Before compiling, ask the compiler what it read. `tsc --showConfig` prints the final config after it follows `extends` and expands `include`, and it compiles nothing:

```console runnable
$ tsc --showConfig
{
    "compilerOptions": {
        "noEmit": true,
        "strict": true
    },
    "files": [
        "./src/app.ts"
    ],
    "include": [
        "src"
    ]
}
```

`compilerOptions` holds both flags, although `tsconfig.json` sets neither of them, because they came from `base.json` through `extends`. `files` is the list of files that `include` matched, which here is the one source file. Now run `tsc` from the project root with nothing after it. It reads `tsconfig.json`, follows `extends` into `base.json` and checks the files that `include` selected:

```console runnable
$ tsc
src/app.ts(1,17): error TS7006: Parameter 'n' implicitly has an 'any' type.

$ ls src
app.ts
```

The position `(1,17)` points at `n` in `function double(n)`. `strict` turns on `noImplicitAny`, and a parameter with no annotation breaks that rule, so `n` gets `TS7006`. `strict` is also the default in TypeScript 7, so this error would appear without the base. The base writes it down anyway, so that the setting is visible in the config instead of implied by the compiler version. The flag whose effect you can see here is `noEmit`. `tsc` writes `.js` files even when a program has errors, so without the base, `ls` would show an `app.js` beside the source. Here it shows only `app.ts`. Change the base, and every project that extends it changes with it. That is what `extends` is for. One shared file holds the settings of a team, and each project is a few lines that point at it and list its sources.

Annotate the parameter, and the program compiles cleanly:

```console runnable
$ sed -i 's/double(n)/double(n: number)/' src/app.ts

$ tsc

$ echo "exit $?"
exit 0
```

`sed` and `tsc` print nothing, and `echo` prints `exit 0`.

```quiz
id: shape-extends-inherits
question: "A `tsconfig.json` has `\"extends\": \"./base.json\"` and no `compilerOptions` of its own, and `base.json` sets `\"noEmit\": true`. You run `tsc` on a program with a type error, and no `.js` file appears. Why?"
options:
  - text: "The child inherits `noEmit`, because `extends` merges the `compilerOptions` of the base into the child"
    correct: true
  - "Errors block output, because `tsc` never writes a file for a program with errors"
  - "No `outDir` is set, because `tsc` writes files only into an output folder"
  - "Nothing was inherited, because `extends` copies only `include`"
explain: "`extends` merges the `compilerOptions` of the parent into the child. The child did not set `noEmit`, so the value from the base applies. `tsc` writes `.js` files even when the program has errors, unless `noEmit` or `noEmitOnError` stops it, and without an `outDir`, it writes each file beside its source."
```

## include, exclude and files

Two keys decide which source files make up the program, and they work differently:

- `include` takes an array of glob patterns, and `["src"]` means every TypeScript file under `src`. `exclude` removes files from what `include` gathered and never adds anything on its own. `node_modules`, `bower_components`, `jspm_packages` and the `outDir` are excluded by default.
- `files` takes an explicit list of file paths, with no globs and no walking of directories. You list the files, and that is the program.

Reach for `include` in an ordinary project, where the source tree grows and you do not want to edit the config every time you add a file. Reach for `files` for a small, fixed set where you want precise control, such as a build with a single entry or a config that compiles exactly one file. If you set neither, the compiler includes every TypeScript file in the directory and below, minus the defaults. That is rarely what you want once the tree has output or tests in it.

```quiz
id: shape-include-vs-files
question: "What is the difference between `include` and `files` in a tsconfig?"
options:
  - text: "Globs against a list, because `include` patterns expand to a file set and `files` names each file"
    correct: true
  - "The other way round, because `files` supports globs and `include` does not"
  - "Nothing, because they are aliases for the same setting"
  - "The file type, because `include` is for `.ts` and `files` is for `.d.ts`"
explain: "`include` takes globs, and `[\"src\"]` walks the directory. `files` is a literal list of paths with no expansion, for when you want to name exactly which files compile."
```

## compilerOptions is the rest of this module

Everything else in `tsconfig.json` lives inside `compilerOptions`, such as `target`, `lib`, the `strict` family and the flags for emit and resolution. Each of the next lessons takes one group of it. For now, hold the shape in your head. A `tsconfig.json` is an object with `compilerOptions` for how to compile, `include`, `exclude` and `files` for what to compile, and optionally `extends` to inherit a shared base. `tsc` with no arguments reads it, and `tsc -p path/to/config.json` reads a named config instead.

```mistakes
- **Passing a file to `tsc` when a `tsconfig.json` is present.** TypeScript 7 refuses it with `error TS5112: tsconfig.json is present but will not be loaded if files are specified on commandline. Use '--ignoreConfig' to skip this error.` Run `tsc` with no arguments to use the config, or `tsc --ignoreConfig file.ts` to skip it on purpose.
- **Expecting `exclude` to add files.** `exclude` only subtracts from what `include` matched. A file that no `include` pattern covers is not in the program, whatever `exclude` says.
- **Forgetting that `extends` is inheritance.** A flag that you cannot find in `tsconfig.json` may come from the base that it extends. Follow the `extends` path when a setting surprises you, or run `tsc --showConfig` to see the merged result.
- **Leaving `include` and `files` both unset in a tree with output.** The compiler then takes every TypeScript file under the root, including stray or generated files. Set `include` to your source directory.
```

## Practice

```task
id: shape-extends-base
title: Inherit strict from a shared base
goal: |
  Work in `~/lab/tsconfig-in-depth/shape-task`. A `base.json` already sets
  `"strict": true` and `"noEmit": true`, and `src/area.ts` has a function
  with a parameter that has no type annotation. Write a `tsconfig.json` that
  extends the base and includes `src`, then run `tsc` with no arguments. It
  reports the implicit `any` error, because `strict` is on, and it writes no
  `area.js`, because the base sets `noEmit`.

  One check runs `tsc` and looks for `TS7006` in its output, which ends in:

  ```
  error TS7006: Parameter 'w' implicitly has an 'any' type.
  ```

  Another looks for `base.json` in `tsconfig.json`.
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
  - 'The config needs two keys, `extends` pointing at `./base.json` and `include` listing `src`.'
  - 'Run `tsc` with no file arguments, so that it reads the config.'
  - 'The base provides `strict`, so you do not repeat it.'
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
  Work in `~/lab/tsconfig-in-depth/shape-task`. The setup adds a clean
  `one.ts` and a `broken.ts` with a type error. Write a second config,
  `only.json`, that uses `files` to compile only `one.ts`, never
  `broken.ts`, with `strict` and `noEmit` on, so that compiling with it
  reports nothing.

  One check runs `tsc -p only.json && echo clean`, which must print exactly:

  ```
  clean
  ```

  Another looks for `one.ts` in `only.json`.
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
  - 'Use `"files": ["one.ts"]`, so that `broken.ts` is never in the program.'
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
