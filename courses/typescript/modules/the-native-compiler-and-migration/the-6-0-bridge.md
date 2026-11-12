---
id: the-6-0-bridge
title: "The 6.0 bridge"
summary: "TypeScript 6.0 is the last JavaScript-based release, and its job is to be a bridge: it turns every option that 7 will delete into a loud deprecation error, so you can find and fix them while still on a compiler that accepts them. This lesson watches the same three retired options — `target: es5`, `baseUrl`, `esModuleInterop: false` — raise a deprecation under `tsc6` and a hard removal under `tsc`, reads the difference between the `TS5107`/`TS5101` deprecation codes and the `TS5108`/`TS5102` removal codes, and uses `ignoreDeprecations: \"6.0\"` to silence 6 temporarily while proving 7 cannot be silenced."
minutes: 27
objectives:
  - "Explain that 6.0 is the last JS-based release and a deprecation bridge to 7"
  - "Tell a 6.0 deprecation error (`TS5107`/`TS5101`) from a 7 removal error (`TS5108`/`TS5102`)"
  - "Read the removal messages for `target: es5`, `baseUrl`, and `esModuleInterop: false`"
  - "Use `ignoreDeprecations: \"6.0\"` to silence 6 while you migrate, and know 7 ignores it"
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
    note: "The `target` option, including the note that `ES5` and below are gone. One of the three retired options this lesson walks through."
  - title: "TypeScript tsconfig: esModuleInterop"
    url: https://www.typescriptlang.org/tsconfig/#esModuleInterop
    kind: reference
    note: "Why interop defaults the way it does, and why turning it off is no longer allowed. Read it when a legacy config sets it to `false`."
---

## 6.0 is a bridge, not a destination

TypeScript 6.0 is the final release written in JavaScript. It exists for one reason: to carry projects from the 5.x line onto 7 without a cliff. Rather than let 7 greet you with a wall of errors about options it silently deleted, 6.0 takes every option that 7 removes and turns it into a **deprecation error** — the same text, the same line number, but raised by a compiler that still *accepts* the option once you tell it to. You bump to 6.0, run the compiler, read the list, fix each one, and only then move to 7, where the same configs now compile clean.

The division of labour is worth naming:

- **6.0 deprecates.** The option still works. The compiler warns you, loudly, that 7 will remove it, and offers an escape hatch to silence the warning while you migrate.
- **7.0 removes.** The option is gone. There is no escape hatch. The compiler refuses until you delete it.

The error *codes* encode exactly this difference, and once you can read them you always know which side of the bridge you are on.

## The same option, two compilers

Take `target: es5` — a target TypeScript carried for a decade and 7 drops. Run the same config under the last JavaScript compiler (`tsc6`) and the native one (`tsc`):

```console
$ cat tsconfig.json
{ "compilerOptions": { "target": "es5", "module": "esnext", "noEmit": true }, "files": ["b.ts"] }

$ tsc6 -p tsconfig.json
tsconfig.json(1,34): error TS5107: Option 'target=ES5' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.

$ tsc -p tsconfig.json
tsconfig.json(1,34): error TS5108: Option 'target=ES5' has been removed. Please remove it from your configuration.
```

Read the two messages. Under 6 (`TS5107`) the option *is deprecated and will stop functioning in TypeScript 7.0* — future tense, with an offer to silence it. Under 7 (`TS5108`) it *has been removed* — past tense, no offer, just "remove it". Same option, same line and column, two codes that tell you whether you are being warned or refused.

`baseUrl` tells the same story with its own pair of codes, and 7 even hands you the replacement:

```console
$ cat tsconfig.json
{ "compilerOptions": { "baseUrl": ".", "module": "esnext", "noEmit": true }, "files": ["b.ts"] }

$ tsc6 -p tsconfig.json
tsconfig.json(1,24): error TS5101: Option 'baseUrl' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.
  Visit https://aka.ms/ts6 for migration information.

$ tsc -p tsconfig.json
tsconfig.json(1,24): error TS5102: Option 'baseUrl' has been removed. Please remove it from your configuration.
  Use '"paths": {"*": ["./*"]}' instead.
```

`TS5101` deprecates, `TS5102` removes — and the 6.0 message points you at `https://aka.ms/ts6`, the migration guide, while the 7.0 message gives the concrete fix inline: replace `baseUrl` with a `paths` entry. The module [[module-resolution]] covers why `paths` is the modern way to express that mapping.

One more, so the codes are unmistakable — turning interop *off*, which 7 no longer permits:

```console
$ cat tsconfig.json
{ "compilerOptions": { "esModuleInterop": false, "module": "esnext", "noEmit": true }, "files": ["b.ts"] }

$ tsc6 -p tsconfig.json
tsconfig.json(1,43): error TS5107: Option 'esModuleInterop=false' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.

$ tsc -p tsconfig.json
tsconfig.json(1,43): error TS5108: Option 'esModuleInterop=false' has been removed. Please remove it from your configuration.
```

`TS5107` on 6, `TS5108` on 7 — the same pair as `target`, because this is the same kind of change: an option value that 7 will not accept. The removal codes, `TS5108` for a removed option and `TS5102` for one with a prescribed replacement, are what a 7 upgrade shows you for anything left un-migrated.

```quiz
id: bridge-codes
question: "`tsc6` reports `error TS5107: Option 'target=ES5' is deprecated and will stop functioning in TypeScript 7.0`. What does this tell you, and what happens under TypeScript 7?"
options:
  - text: "6.0 still accepts the option but warns you; under 7 the same option is `TS5108` — removed, and the build fails until you delete it"
    correct: true
  - "The option is already broken in 6.0 and the build cannot proceed at all"
  - "7 will keep the option but rename it; no change is needed"
  - "It is only a style warning that never blocks any build"
explain: "`TS5107` is a 6.0 deprecation: the option works, but you are told it will stop functioning in 7. Under 7 it becomes `TS5108` (removed), with no way to keep it. The deprecation code is your cue to migrate while still on 6."
```

## Silencing 6.0 while you migrate — and why 7 won't be silenced

A real migration is rarely one commit. You might bump to 6.0, see twenty deprecations across a monorepo, and want the build to go green *today* while you fix them over the week. That is what `ignoreDeprecations: "6.0"` is for: it tells the 6.0 compiler "I have seen these, let me keep building for now". Add it and the deprecation that was failing passes:

```console
$ cat tsconfig.json
{ "compilerOptions": { "esModuleInterop": false, "ignoreDeprecations": "6.0", "module": "esnext", "noEmit": true }, "files": ["b.ts"] }

$ tsc6 -p tsconfig.json

$ echo "exit: $?"
exit: 0
```

Clean, on 6. Now carry that *same* config to 7 and watch the escape hatch do nothing:

```console
$ tsc -p tsconfig.json
tsconfig.json(1,43): error TS5108: Option 'esModuleInterop=false' has been removed. Please remove it from your configuration.
```

`ignoreDeprecations` silences a *deprecation*, and on 7 the option is not deprecated — it is *removed*. There is nothing to ignore; the option simply is not there. That is the whole point of the flag: it buys you time on 6.0 and buys you nothing on 7, so it can never become a way to carry a dead option into the new compiler. Use it to keep CI green during the migration, then delete both the flag and every option it was covering before you move to 7.

```quiz
id: bridge-ignore-deprecations
question: "You add `\"ignoreDeprecations\": \"6.0\"` and your `tsc6` build goes green with `esModuleInterop: false` still set. You upgrade to TypeScript 7 and the build fails on that option. Why?"
options:
  - text: "`ignoreDeprecations` only silences deprecations, and on 7 the option is removed, not deprecated — so there is nothing for the flag to silence"
    correct: true
  - "The flag has a typo; `\"7.0\"` would have carried it into 7"
  - "7 requires `esModuleInterop: false`, so the error is about something else"
  - "`ignoreDeprecations` was itself removed, breaking the config"
explain: "The flag suppresses 6.0's deprecation warnings so you can migrate without a red build. On 7 the option has been removed outright (`TS5108`); a removed option is not a deprecated one, so no flag reinstates it. You must delete the option to compile on 7."
```

```mistakes
- **Reading `TS5107`/`TS5101` as 'already broken'.** Those are 6.0 deprecations — the option still works. It is `TS5108`/`TS5102` (removed) that actually stops a build. Match the code, not the alarm in the wording.
- **Leaving `ignoreDeprecations: \"6.0\"` in when you move to 7.** It silences nothing on 7 and documents a debt you were supposed to pay. Remove it and the options it was hiding together.
- **Skipping 6.0 and jumping 5.x straight to 7.** You can, but then 7 shows you every removal at once with no deprecation trail and no `aka.ms/ts6` pointers. 6.0 exists precisely to turn that cliff into a list; use it.
- **Thinking `baseUrl` just disappears.** Its behaviour moves to `paths`. 7's own message gives the replacement — `"paths": {"*": ["./*"]}` — so imports that relied on `baseUrl` keep resolving.
```

## Practice

```task
id: bridge-read-the-code
title: Tell deprecation from removal
goal: |
  Work in `~/lab/bridge/codes`. A `tsconfig.json` sets `"baseUrl": "."`. Write a
  shell script `classify.sh` that runs the native `tsc` on the project and prints
  `removed` if the compiler reports `TS5102` (the removal code for `baseUrl`), and
  `ok` otherwise.

  Running `sh classify.sh` should print:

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
  - 'Shape: `tsc -p tsconfig.json 2>&1 | grep -q "TS5102" && echo removed || echo ok`.'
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
  Still in `~/lab/bridge`, a project in `~/lab/bridge/app` fails on TypeScript 7
  because its `tsconfig.json` sets `"baseUrl": "."`. Replace `baseUrl` with the
  equivalent `"paths": { "*": ["./*"] }` (the replacement 7's own error suggests),
  keeping the rest of the config, so the project compiles clean.

  A check that compiles the fixed project should print:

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
  - 'Then `tsc -p tsconfig.json` should produce no output and exit 0.'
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
