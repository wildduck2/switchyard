---
id: the-6-0-bridge
title: "The 6.0 bridge"
summary: "TypeScript 6.0 is the last release written in JavaScript, and its job is to be a bridge. It turns every option that 7 deletes into a deprecation error, so that you can find and fix each one while still on a compiler that can accept it. This lesson watches three retired settings, `target: es5`, `baseUrl` and `esModuleInterop: false`, raise a deprecation under `tsc6` and a removal under `tsc`. It reads the deprecation codes `TS5101` and `TS5107` against the removal codes `TS5102` and `TS5108`, and uses `ignoreDeprecations: \"6.0\"` to silence 6 for a while, then shows that nothing silences 7."
minutes: 27
objectives:
  - "Explain that 6.0 is the last release written in JavaScript and a bridge of deprecations to 7"
  - "Tell a deprecation error of 6.0, `TS5101` or `TS5107`, from a removal error of 7, `TS5102` or `TS5108`"
  - "Read the removal messages for `target: es5`, `baseUrl` and `esModuleInterop: false`"
  - "Use `ignoreDeprecations: \"6.0\"` to silence 6 while you migrate, and know that 7 ignores it"
sources:
  - title: "TypeScript tsconfig: ignoreDeprecations"
    url: https://www.typescriptlang.org/tsconfig/#ignoreDeprecations
  - title: "TypeScript tsconfig: baseUrl and paths"
    url: https://www.typescriptlang.org/tsconfig/#paths
  - title: "TypeScript 6.0 migration information (aka.ms/ts6)"
    url: https://aka.ms/ts6
resources:
  - title: "TypeScript tsconfig: target"
    url: https://www.typescriptlang.org/tsconfig/#target
    kind: reference
    note: "The `target` option, including the note that `ES5` and below are gone. It is one of the three retired settings that this lesson walks through."
  - title: "TypeScript tsconfig: esModuleInterop"
    url: https://www.typescriptlang.org/tsconfig/#esModuleInterop
    kind: reference
    note: "Why interop defaults the way it does, and why turning it off is no longer allowed. Read it when an old config sets it to `false`."
---

## 6.0 is a bridge, not a destination

TypeScript 6.0 is the final release written in JavaScript, and it exists to carry projects from the 5.x line onto 7 without a cliff. Instead of letting 7 greet you with a wall of errors about options that it deleted, 6.0 takes every option that 7 removes and turns it into a *deprecation error*. The error points at the same place in the config, but it comes from a compiler that still accepts the option once you tell it to. You bump to 6.0, run the compiler, read the list and fix each item. Only then do you move to 7, where the same configs compile cleanly.

The two releases split the work.

- 6.0 deprecates. The option still works. The compiler fails the build to tell you that 7 will remove the option, and it offers a way to silence that error while you migrate.
- 7.0 removes. The option is gone, and nothing silences the error. The compiler refuses to build until you delete the option.

The error codes encode exactly this difference, and once you can read them, you always know which side of the bridge you are on.

## The same option, two compilers

Take `target: es5`, a target that TypeScript carried for a decade and that 7 drops. Run the same config under `tsc6`, the last JavaScript compiler, and under `tsc`, the native one.

```console
$ mkdir -p ~/lab/bridge/demo

$ cd ~/lab/bridge/demo

$ printf 'export const b = 1\n' > b.ts

$ printf '{ "compilerOptions": { "target": "es5", "module": "esnext", "noEmit": true }, "files": ["b.ts"] }\n' > tsconfig.json

$ tsc6 -p tsconfig.json
tsconfig.json(1,34): error TS5107: Option 'target=ES5' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.

$ tsc -p tsconfig.json
tsconfig.json(1,34): error TS5108: Option 'target=ES5' has been removed. Please remove it from your configuration.
```

Both errors point at line 1, column 34 of `tsconfig.json`, which is the value `"es5"`. Under 6, TS5107 says that the option "is deprecated and will stop functioning in TypeScript 7.0", in the future tense, and it names the setting that silences the error. Under 7, TS5108 says that the option "has been removed", in the past tense, with no offer and only the instruction to remove it. The option and the position are the same, and the code tells you whether you are being warned or refused. `tsc6` exits with `2` here and `tsc` with `1`, so both fail a build.

`baseUrl` tells the same story with its own pair of codes, and 7 even hands you the replacement.

```console
$ printf '{ "compilerOptions": { "baseUrl": ".", "module": "esnext", "noEmit": true }, "files": ["b.ts"] }\n' > tsconfig.json

$ tsc6 -p tsconfig.json
tsconfig.json(1,24): error TS5101: Option 'baseUrl' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.
  Visit https://aka.ms/ts6 for migration information.

$ tsc -p tsconfig.json
tsconfig.json(1,24): error TS5102: Option 'baseUrl' has been removed. Please remove it from your configuration.
  Use '"paths": {"*": ["./*"]}' instead.
```

This time the position, column 24, is the key `"baseUrl"` itself, because the whole option goes, whatever its value. TS5101 deprecates and TS5102 removes. The indented line under the message of 6 points at `https://aka.ms/ts6`, the migration guide, and the one under the message of 7 gives the fix, which is to replace `baseUrl` with a `paths` entry. [[module-resolution]] covers why `paths` is the modern way to express that mapping.

That is the rule behind the two pairs of codes.

- TS5101 and TS5102 name a whole option, such as `baseUrl`, `outFile` or `downlevelIteration`, which goes whatever its value.
- TS5107 and TS5108 name an option set to one value, such as `target=ES5`, where the option stays but that value goes.

Only some removals come with a replacement line. `outFile` and `downlevelIteration` get TS5102 with no hint at all.

One more makes the pattern unmistakable. It turns interop off, which 7 no longer allows.

```console
$ printf '{ "compilerOptions": { "esModuleInterop": false, "module": "esnext", "noEmit": true }, "files": ["b.ts"] }\n' > tsconfig.json

$ tsc6 -p tsconfig.json
tsconfig.json(1,43): error TS5107: Option 'esModuleInterop=false' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.

$ tsc -p tsconfig.json
tsconfig.json(1,43): error TS5108: Option 'esModuleInterop=false' has been removed. Please remove it from your configuration.
```

The position, column 43, is the value `false`. It is TS5107 on 6 and TS5108 on 7, the same pair as `target`, because this is the same kind of change, a value that 7 no longer accepts. `esModuleInterop` itself stays, set to `true`. The removal codes, TS5102 and TS5108, are what an upgrade to 7 shows you for anything left that you have not migrated.

```quiz
id: bridge-codes
question: "`tsc6` reports `error TS5107: Option 'target=ES5' is deprecated and will stop functioning in TypeScript 7.0`. What does this tell you, and what happens under TypeScript 7?"
options:
  - text: "6.0 can still accept the value once you silence the error, and under 7 the same setting gives TS5108, because 7 removed it, so the build fails until you delete it"
    correct: true
  - "The option is already broken in 6.0, because a deprecation means that the feature no longer works"
  - "7 keeps the option under a new name, because a deprecation only renames it, so no change is needed"
  - "It is only a style warning, because deprecations never block a build"
explain: "TS5107 is a deprecation in 6.0. The build fails, but `ignoreDeprecations` can silence it, and the message tells you that the value stops working in 7. Under 7, it becomes TS5108, a removal, with no way to keep it. The deprecation code is your cue to migrate while still on 6."
```

## Silencing 6.0 while you migrate, and why 7 cannot be silenced

A real migration is rarely one commit. You might bump to 6.0, see twenty deprecations across a monorepo and want the build to pass today while you fix them over the week. That is what `ignoreDeprecations: "6.0"` is for. It tells the 6.0 compiler that you have seen these errors and want to keep building for now. Add it, and the deprecation that was failing passes.

```console
$ printf '{ "compilerOptions": { "esModuleInterop": false, "ignoreDeprecations": "6.0", "module": "esnext", "noEmit": true }, "files": ["b.ts"] }\n' > tsconfig.json

$ tsc6 -p tsconfig.json

$ echo "exit: $?"
exit: 0
```

`tsc6` prints nothing and exits with `0`, so the build is clean on 6. Now carry that same config to 7, and watch the setting do nothing.

```console
$ tsc -p tsconfig.json
tsconfig.json(1,43): error TS5108: Option 'esModuleInterop=false' has been removed. Please remove it from your configuration.
```

`ignoreDeprecations` silences a deprecation, and on 7 the option is not deprecated. It is removed, so there is nothing to ignore. That is how the setting is meant to work. It buys you time on 6.0 and nothing on 7, so it can never carry a dead option into the new compiler. Use it to keep CI passing during the migration, then delete both the setting and every option that it was covering before you move to 7.

```quiz
id: bridge-ignore-deprecations
question: "You add `\"ignoreDeprecations\": \"6.0\"`, and your `tsc6` build passes with `esModuleInterop: false` still set. You upgrade to TypeScript 7, and the build fails on that option. Why?"
options:
  - text: "`ignoreDeprecations` only silences deprecations, because on 7 the option is removed, not deprecated, so there is nothing for the setting to silence"
    correct: true
  - "The setting has a typo, because `\"7.0\"` would have carried the option into 7"
  - "7 requires `esModuleInterop: false`, because the error is about something else"
  - "`ignoreDeprecations` was itself removed, because 7 has no deprecations, and that breaks the config"
explain: "The setting suppresses the deprecation errors of 6.0, so that you can migrate without a failing build. On 7, the option has been removed outright, with TS5108. A removed option is not a deprecated one, so no setting brings it back. You must delete the option to compile on 7."
```

```mistakes
- **Reading TS5101 and TS5107 as "already broken".** Those are deprecations in 6.0, and `ignoreDeprecations` lets the build go on. TS5102 and TS5108, the removals, are what no setting can get past. Match the code, not the alarm in the wording.
- **Leaving `ignoreDeprecations: "6.0"` in when you move to 7.** It silences nothing on 7 and records a debt that you were supposed to pay. Remove it together with the options that it was hiding.
- **Skipping 6.0 and jumping from 5.x straight to 7.** You can, but then 7 shows you every removal at once, with no trail of deprecations and no pointers to `aka.ms/ts6`. 6.0 exists to turn that cliff into a list, so use it.
- **Thinking that `baseUrl` disappears without a trace.** Its behavior moves to `paths`. The message of 7 gives the replacement, `"paths": {"*": ["./*"]}`, so imports that relied on `baseUrl` keep resolving.
```

## Practice

```task
id: bridge-read-the-code
title: Tell deprecation from removal
goal: |
  Work in `~/lab/bridge/codes`, where `tsconfig.json` sets `"baseUrl": "."`. Write a shell script, `classify.sh`, that runs the native `tsc` on the project and prints `removed` if the compiler reports `TS5102`, the removal code for `baseUrl`, and `ok` otherwise.

  The check runs `sh classify.sh`, which must print exactly:

  ```
  removed
  ```
folder: /home/learner/lab/bridge/codes
setup: |
  mkdir -p /home/learner/lab/bridge/codes
  cat > /home/learner/lab/bridge/codes/lib.ts <<'EOF'
  export const ok = true
  EOF
  cat > /home/learner/lab/bridge/codes/tsconfig.json <<'EOF'
  { "compilerOptions": { "baseUrl": ".", "module": "esnext", "noEmit": true }, "files": ["lib.ts"] }
  EOF
hints:
  - 'The native `tsc` prints diagnostics to stdout, so you can pipe them to `grep`.'
  - 'The script has the shape `tsc -p tsconfig.json 2>&1 | grep -q "TS5102" && echo removed || echo ok`.'
  - 'Under TypeScript 7, `baseUrl` is removed with code `TS5102`.'
checks:
  - name: The script detects the removal code
    run: cd /home/learner/lab/bridge/codes && sh classify.sh
    expect: removed
solution: |
  cd ~/lab/bridge/codes
  cat > classify.sh <<'EOF'
  tsc -p tsconfig.json 2>&1 | grep -q "TS5102" && echo removed || echo ok
  EOF
  sh classify.sh
```

```task
id: bridge-migrate-baseurl
title: Migrate baseUrl to paths
goal: |
  A project in `~/lab/bridge/app` fails on TypeScript 7, because its `tsconfig.json` sets `"baseUrl": "."`. Replace `baseUrl` with the equivalent `"paths": { "*": ["./*"] }`, the replacement that the error of 7 suggests, and keep the rest of the config, so that the project compiles cleanly.

  One check confirms that `baseUrl` is gone and prints `removed`. The other runs `tsc -p tsconfig.json` and must print exactly:

  ```
  clean
  ```
folder: /home/learner/lab/bridge/app
setup: |
  mkdir -p /home/learner/lab/bridge/app
  cat > /home/learner/lab/bridge/app/index.ts <<'EOF'
  export function hello(name: string): string {
    return "hi " + name
  }
  EOF
  cat > /home/learner/lab/bridge/app/tsconfig.json <<'EOF'
  { "compilerOptions": { "baseUrl": ".", "module": "esnext", "noEmit": true }, "files": ["index.ts"] }
  EOF
hints:
  - 'Delete the `"baseUrl": "."` entry.'
  - 'Add `"paths": { "*": ["./*"] }` in its place inside `compilerOptions`.'
  - 'Then `tsc -p tsconfig.json` prints nothing and exits with `0`.'
checks:
  - name: The migrated project compiles cleanly
    run: cd /home/learner/lab/bridge/app && tsc -p tsconfig.json && echo clean
    expect: clean
  - name: baseUrl is gone
    run: cd /home/learner/lab/bridge/app && grep -q 'baseUrl' tsconfig.json && echo present || echo removed
    expect: removed
solution: |
  cd ~/lab/bridge/app
  cat > tsconfig.json <<'EOF'
  { "compilerOptions": { "paths": { "*": ["./*"] }, "module": "esnext", "noEmit": true }, "files": ["index.ts"] }
  EOF
  tsc -p tsconfig.json && echo clean
```
