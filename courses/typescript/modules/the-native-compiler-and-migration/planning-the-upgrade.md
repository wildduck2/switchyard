---
id: planning-the-upgrade
title: "Planning the upgrade"
summary: "Moving a real project from TypeScript 5.x to 7 is not one jump but a short path in a fixed order. Bump to 6.0 first and let it list every option that 7 removes, fix each one while still on a compiler that can accept it, then move to 7 and watch the same config compile cleanly. This lesson runs that sequence on a project that carries three old options. `tsc6` reports all three deprecations at once, `tsc` shows the matching removals, you rewrite the config, and both compilers pass. Then it lays out the full checklist, from pinning the version to checking the tools again."
minutes: 26
objectives:
  - "Order an upgrade as 5.x, then 6.0, then 7, not a single jump"
  - "Use 6.0 to show every deprecation before touching 7"
  - "Rewrite an old config and confirm that both compilers accept it"
  - "Follow an ordered checklist for the upgrade, including a second look at the tools that use the API"
sources:
  - title: "TypeScript Handbook: Release Notes overview"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/overview.html
  - title: "TypeScript 6.0 migration information (aka.ms/ts6)"
    url: https://aka.ms/ts6
  - title: "TypeScript tsconfig: paths"
    url: https://www.typescriptlang.org/tsconfig/#paths
resources:
  - title: "TypeScript tsconfig reference"
    url: https://www.typescriptlang.org/tsconfig/
    kind: reference
    note: "Look up the replacement for each removed option as you work through the list of deprecations. The message often names the fix, and this is where you confirm it."
  - title: "npm: package.json dependencies and version ranges"
    url: https://docs.npmjs.com/cli/v11/configuring-npm/package-json#dependencies
    kind: docs
    note: "How to pin an exact TypeScript version for the migration, so that CI and your machine upgrade together, not at random."
---

## Upgrade in order, not in one leap

You can install TypeScript 7 over a 5.x project and start deleting errors, but then you read removal messages with no context and fix them in a compiler that gives you no second chance. The planned path has two steps.

1. Go from 5.x to 6.0. Bump to the last release written in JavaScript. It turns every option that 7 removes into a *deprecation*, a labeled list with line numbers of exactly what you must change, often with a link or the fix. `ignoreDeprecations: "6.0"` keeps the build going while you work, so you are collecting the work, not fighting a broken build.
2. Go from 6.0 to 7.0. Once 6.0 passes with no deprecations left, install 7. The options are already gone from your config, so 7 has nothing to remove, and you get the speed of the native compiler on a project that you proved clean on the bridge.

The middle step pays off because 6.0 and 7.0 agree on what is wrong, the same option on the same line, and differ only in whether you are warned or refused. Fix it under the warning, and the refusal never happens. [[migrating-js-to-ts]] covers the earlier, separate journey of adding types to JavaScript. This lesson covers the narrower task of moving a project that already has types across to 7.

## Run the sequence

This project is the kind that a 5.x codebase might leave behind, with three options that 7 removes, all in one config.

```console
$ mkdir -p ~/lab/upgrade/demo/src

$ cd ~/lab/upgrade/demo

$ cat > src/main.ts <<'EOF'
export const title = "report"
export function heading(n: number): string {
  return title + " " + String(n)
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "es5",
    "baseUrl": ".",
    "esModuleInterop": false,
    "module": "esnext",
    "noEmit": true
  },
  "include": ["src"]
}
EOF
```

These commands print nothing. Step one is to build on 6.0. The bridge compiler reports all three options at once, each with its own code and its own cue.

```console
$ tsc6 -p tsconfig.json
tsconfig.json(3,15): error TS5107: Option 'target=ES5' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.
tsconfig.json(4,5): error TS5101: Option 'baseUrl' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.
  Visit https://aka.ms/ts6 for migration information.
tsconfig.json(5,24): error TS5107: Option 'esModuleInterop=false' is deprecated and will stop functioning in TypeScript 7.0. Specify compilerOption '"ignoreDeprecations": "6.0"' to silence this error.
```

Each error names a line of `tsconfig.json`, so the list reads from the top of the file down. Line 3 is `target`, line 4 is `baseUrl` and line 5 is `esModuleInterop`. For comparison, here is what 7 says about the same file.

```console
$ tsc -p tsconfig.json
tsconfig.json(3,15): error TS5108: Option 'target=ES5' has been removed. Please remove it from your configuration.
tsconfig.json(4,5): error TS5102: Option 'baseUrl' has been removed. Please remove it from your configuration.
  Use '"paths": {"*": ["./*"]}' instead.
tsconfig.json(5,24): error TS5108: Option 'esModuleInterop=false' has been removed. Please remove it from your configuration.
```

The positions match one for one, and each deprecation code has become the matching removal code, as the lesson on the 6.0 bridge showed. That is your whole to-do list, written by the compiler.

- Drop `target: es5`, and name a modern target such as `es2022`.
- Replace `baseUrl: "."` with the `paths` entry that 7 suggests.
- Remove `esModuleInterop: false`, because interop is always on now.

Rewrite the config to match.

```console
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "es2022",
    "paths": { "*": ["./*"] },
    "module": "esnext",
    "noEmit": true
  },
  "include": ["src"]
}
EOF
```

This command prints nothing. Step two is to confirm that 6.0 passes, then that 7 passes on the same file. Both compilers print nothing, which is what success looks like.

```console
$ tsc6 -p tsconfig.json

$ echo "6.0 exit: $?"
6.0 exit: 0

$ tsc -p tsconfig.json

$ echo "7.0 exit: $?"
7.0 exit: 0
```

Both exit with `0`. The config that the 5.x project could not carry into 7 now compiles cleanly on both compilers. You did the work once, on the bridge, checked it there, and the final move to 7 was a non-event, which is exactly how a compiler upgrade should feel.

```quiz
id: plan-sequence
question: "What is the advantage of going from 5.x to 6.0 to 7, instead of installing 7 directly over a 5.x project?"
options:
  - text: "6.0 turns every option that 7 removes into a labeled deprecation that you can fix while still building, because `ignoreDeprecations` keeps the build going, so by 7 there is nothing left to remove"
    correct: true
  - "6.0 rewrites your config for you, because the bridge release applies each fix automatically"
  - "Installing 7 directly deletes your source files, because the native compiler cleans the project first"
  - "7 cannot read a config written for 5.x at all, because the format of `tsconfig.json` changed"
explain: "The bridge release flags everything that 7 drops, with codes, lines and often the fix, and `ignoreDeprecations` lets it keep building while you work. You clear the list under a compiler that still builds, then move to 7 with an empty to-do list. It is the same work either way, and 6.0 lets you do it without a broken build."
```

## The checklist

The sequence above is the core, and a real upgrade wraps a little process around it. Work through these in order.

1. Pin the version. Install an exact `typescript` for the migration, so that your machine and CI move together, not on different days. Upgrade one package, not the world.
2. Get to green on 6.0. Install 6.0, run `tsc` and read every TS5101 and TS5107 line. Each is an option that 7 removes. Fix the code or the config, because the message usually names the replacement.
3. Read the errors from the new defaults. 6.0 also moved the defaults from the lesson on default and config changes. TS7006 and TS18048 come from strictness, TS2591 from `types: []` and TS5011 from `rootDir`. Fix them on 6.0 too.
4. Clear `ignoreDeprecations` if you used it. Setting `"ignoreDeprecations": "6.0"` to keep CI passing while you work through the list is fine, but the migration is not done until that setting and everything that it hid are gone.
5. Run your tests on 6.0. A clean type-check is not a working build. [[testing]] is your safety net here. If the suite passes on 6.0 with the new config, the behavior did not shift.
6. Install 7 and build. With the deprecations cleared, 7 should compile with nothing to remove. If it reports a removal, you missed one in step 2. Go back, because the fix is the same.
7. Check the tools that use the API again. The `typescript@7` package ships no classic API in-process, so typed linting and similar tools may still need a 6.x `typescript` beside it, as the previous lesson showed. Confirm that each tool runs, and keep the 6.x install only for the ones that still need it.
8. In a monorepo, go package by package. Composite builds let you upgrade and check one project at a time instead of switching everything at once. [[project-references-and-monorepos]] covers the build graph that makes that safe.

Pinning, in step 1, means an exact version in `package.json`, with no `^` in front of it. `--save-exact` writes it that way.

```console
$ mkdir -p ~/lab/upgrade/pin

$ cd ~/lab/upgrade/pin

$ printf '{\n  "name": "pin",\n  "private": true\n}\n' > package.json

$ npm install -D --save-exact typescript@6.0.3

added 1 package, and audited 2 packages in 763ms

found 0 vulnerabilities

$ grep typescript package.json
    "typescript": "6.0.3"

$ npx tsc --version
Version 6.0.3
```

npm adds the one package, and `grep` shows `"6.0.3"` with no `^`, so every machine that installs from this `package.json` gets exactly 6.0.3. The time that npm reports varies from run to run. When the project is clean on 6.0, step 6 is the same command with the new version.

```console
$ npm install -D --save-exact typescript@7.0.2

added 1 package, changed 1 package, and audited 3 packages in 968ms

found 0 vulnerabilities

$ grep typescript package.json
    "typescript": "7.0.2"

$ npx tsc --version
Version 7.0.2
```

npm changes `typescript` to 7.0.2 and adds one package, the native binary for your platform. The pin now says `"7.0.2"`, and `npx tsc` runs the native compiler.

Work through the list from top to bottom, and the upgrade is boring, which is the goal. The payoff, the speed of the native compiler on every build and every keystroke in the editor after it, arrives on a codebase that you proved clean one careful step at a time.

```quiz
id: plan-checklist
question: "You finish clearing the deprecations of 6.0 without ever needing `\"ignoreDeprecations\": \"6.0\"`. You install 7, and it reports TS5108 on an option. What does that tell you?"
options:
  - text: "A removed option slipped through the pass on 6.0, because the removal in 7 is the same change that 6.0 deprecated, so go back and fix it"
    correct: true
  - "TypeScript 7 is broken, because a clean 6.0 build guarantees a clean 7 build, so roll back to 6.0 for good"
  - "You must add `\"ignoreDeprecations\": \"7.0\"` to go on, because 7 has its own setting to silence removals"
  - "The option is new in 7 and must be added, because TS5108 reports a missing option"
explain: "7 reports TS5108 only for an option that it removed, the same option that 6.0 would have deprecated. If one reaches 7, it was not cleared on the bridge. Return to the config and remove it, as the message says, and 7 passes. No setting carries a removed option into 7."
```

```mistakes
- **Jumping from 5.x straight to 7 on a large codebase.** You trade one labeled list of deprecations on a working compiler for a pile of removals on a broken one. Use 6.0 as the staging ground even if the final diff is identical.
- **Calling a clean type-check a finished upgrade.** A passing `tsc` means that the types line up, not that the program behaves. Run the test suite on 6.0 with the new config before you move to 7.
- **Forgetting the tools that use the API.** The build can be fully on 7 while your typed linter is down because it needs the 6.x API. Check every tool that reads types again, and keep a `typescript@6` beside 7 for the ones that are not ready for the native compiler.
- **Treating `ignoreDeprecations: "6.0"` as the finish line.** It is scaffolding for the migration, not a destination. If it is still in your config, the upgrade is unfinished, so remove it and the options that it was hiding.
- **Upgrading the whole monorepo in one commit.** One failing package can hide behind another. Move package by package along the graph of project references, so that each one is proven before the next.
```

## Practice

```task
id: plan-run-migration
title: Migrate a legacy config to compile on 7
goal: |
  Work in `~/lab/upgrade/project`, where `tsconfig.json` carries three options that TypeScript 7 removes, `target: es5`, `baseUrl` and `esModuleInterop: false`. Rewrite the config so that it compiles cleanly on the native `tsc`. Use a modern `target`, such as `es2022`, replace `baseUrl` with `"paths": { "*": ["./*"] }` and drop `esModuleInterop: false`. Keep `"module": "esnext"`, `"noEmit": true` and the `include`.

  One check confirms that none of the three options is left in the config and prints `clean`. The other runs `tsc -p tsconfig.json` and must print exactly:

  ```
  onseven
  ```
folder: /home/learner/lab/upgrade/project
setup: |
  mkdir -p /home/learner/lab/upgrade/project/src
  cat > /home/learner/lab/upgrade/project/src/main.ts <<'EOF'
  export const title = "report"
  export function heading(n: number): string {
    return title + " " + String(n)
  }
  EOF
  cat > /home/learner/lab/upgrade/project/tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "target": "es5",
      "baseUrl": ".",
      "esModuleInterop": false,
      "module": "esnext",
      "noEmit": true
    },
    "include": ["src"]
  }
  EOF
hints:
  - 'Change `"target": "es5"` to a modern level, such as `"es2022"`.'
  - 'Replace `"baseUrl": "."` with `"paths": { "*": ["./*"] }`.'
  - 'Delete `"esModuleInterop": false` entirely, because interop is always on now.'
checks:
  - name: The migrated project compiles on the native compiler
    run: cd /home/learner/lab/upgrade/project && tsc -p tsconfig.json && echo onseven
    expect: onseven
  - name: No removed options remain in the config
    run: cd /home/learner/lab/upgrade/project && grep -Eq 'es5|baseUrl|esModuleInterop' tsconfig.json && echo leftover || echo clean
    expect: clean
solution: |
  cd ~/lab/upgrade/project
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "target": "es2022",
      "paths": { "*": ["./*"] },
      "module": "esnext",
      "noEmit": true
    },
    "include": ["src"]
  }
  EOF
  tsc -p tsconfig.json && echo onseven
```

```task
id: plan-list-deprecations
title: Collect the deprecation list on the bridge
goal: |
  Work in `~/lab/upgrade/legacy`, where the project has the same kind of old config. Before fixing anything, write a script, `audit.sh`, that runs the bridge compiler `tsc6` on the project and counts the options that 7 removes, which is the number of lines with an `error TS51` code. Print `deprecations=` followed by the count.

  The config has three such options, and the check runs `sh audit.sh`, which must print exactly:

  ```
  deprecations=3
  ```
folder: /home/learner/lab/upgrade/legacy
setup: |
  mkdir -p /home/learner/lab/upgrade/legacy/src
  cat > /home/learner/lab/upgrade/legacy/src/app.ts <<'EOF'
  export const ready = true
  EOF
  cat > /home/learner/lab/upgrade/legacy/tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "target": "es5",
      "baseUrl": ".",
      "esModuleInterop": false,
      "module": "esnext",
      "noEmit": true
    },
    "include": ["src"]
  }
  EOF
hints:
  - '`tsc6` prints its deprecation errors to stdout, and each option that 7 removes is a line with a code that starts with `TS51`.'
  - 'Count the matching lines with `tsc6 -p tsconfig.json 2>&1 | grep -c "error TS51"`.'
  - 'Print the count as `deprecations=` followed by the number.'
checks:
  - name: The audit counts three deprecations
    run: cd /home/learner/lab/upgrade/legacy && sh audit.sh
    expect: deprecations=3
solution: |
  cd ~/lab/upgrade/legacy
  cat > audit.sh <<'EOF'
  n=$(tsc6 -p tsconfig.json 2>&1 | grep -c "error TS51")
  echo "deprecations=$n"
  EOF
  sh audit.sh
```
