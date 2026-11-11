---
id: versioning-and-semver
title: "Versioning and semver"
summary: "A version number is a promise to the people who installed your last one, and for a typed package the promise covers the types as much as the runtime: tightening a return type or narrowing a parameter breaks a consumer's build even when the JavaScript is unchanged. This lesson uses `npm version` to do the semver arithmetic, then proves with a real consumer that changing `find(): string` to `find(): string | undefined` is a breaking change the version number has to reflect."
minutes: 26
objectives:
  - "State what a major, minor and patch bump each promise under semver"
  - "Bump a package with `npm version` and know what it does in a git repo"
  - "Explain why a type change is an API change, with a consumer that breaks"
  - "Classify common type changes as patch, minor or major"
  - "Use `0.x` and prerelease versions for pre-stable and preview releases"
sources:
  - title: "Semantic Versioning 2.0.0"
    url: https://semver.org/
  - title: "npm docs: npm-version"
    url: https://docs.npmjs.com/cli/v10/commands/npm-version
  - title: "npm docs: about semantic versioning"
    url: https://docs.npmjs.com/about-semantic-versioning
resources:
  - title: "npm docs: semver calculator and ranges"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#dependencies
    kind: reference
    note: "How the version you publish is matched by the `^`/`~` ranges in consumers' dependency lists — the reason a wrong bump reaches them automatically."
  - title: "TypeScript Handbook: everyday types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Background on the union and optional types whose appearance or disappearance in a signature is what makes a change breaking or not."
---

## A version is a promise

Semver gives a release three numbers, `MAJOR.MINOR.PATCH`, and each is a promise to everyone running your previous version:

- **patch** (`1.2.3 → 1.2.4`): bug fixes only, no API change. Safe to take automatically.
- **minor** (`1.2.3 → 1.3.0`): new features, but everything that worked still works. Also safe to take automatically.
- **major** (`1.2.3 → 2.0.0`): a breaking change — something that used to compile or run no longer does. Consumers must read the changelog and update their code.

The promise matters because consumers depend on you with *ranges*, not exact versions. A dependency of `"^1.2.3"` silently accepts any `1.x` on the next install. Publish a breaking change as a minor and you have not just mis-labelled it — you have pushed a break into every consumer's next `npm install` without them asking. The whole system runs on publishers bumping honestly.

## npm version does the arithmetic

You rarely edit the version by hand. `npm version` takes `patch`, `minor` or `major` and computes the next number. Here it is bumping a package three times (the `--no-git-tag-version` flag keeps it from touching git, which we will come back to):

```console runnable
$ mkdir -p ~/lab/publishing-a-package/ver

$ cd ~/lab/publishing-a-package/ver

$ printf '{ "name": "demo", "version": "1.4.2", "license": "MIT" }\n' > package.json

$ npm version patch --no-git-tag-version
v1.4.3

$ npm version minor --no-git-tag-version
v1.5.0

$ npm version major --no-git-tag-version
v2.0.0
```

`patch` touched the last number, `minor` bumped the middle and reset the last, `major` bumped the first and reset the rest — the semver rules, applied for you, writing the result straight into `package.json`.

By default — without that flag, and inside a git repository — `npm version` does two more things: it makes a commit with the new version as the message, and it creates a git tag like `v2.0.0`. That is usually what you want for a release, so the version in `package.json`, the commit, and the tag all agree. It requires a clean working tree, which is why `--no-git-tag-version` exists for the times you only want the number changed.

```quiz
id: vas-range-break
question: "A consumer depends on your package with `\"^1.4.0\"`. You publish a breaking change as `1.5.0`. What happens on their next install?"
options:
  - text: "`^1.4.0` accepts any `1.x`, so they get `1.5.0` automatically — and the break lands in their project without them choosing to upgrade"
    correct: true
  - "Nothing; `^` only accepts patch releases"
  - "npm refuses to install because the change is breaking"
  - "They stay on `1.4.0` until they edit their dependency range"
explain: "`^1.4.0` means '>=1.4.0 <2.0.0', so any `1.x` matches and installs automatically. That is exactly why a breaking change must be a major bump (`2.0.0`): the major digit is what a caret range stops at, protecting consumers from an unasked-for break."
```

## A type is part of your public API

Here is the part specific to a typed package. Your public API is not only the runtime behaviour — it is the **types** consumers compile against. Change a signature and you can break a consumer's build while the JavaScript runs exactly as before. Watch it happen. A package `finder` ships `find(): string`, and a consumer calls `.toUpperCase()` on the result:

```console runnable
$ mkdir -p ~/lab/publishing-a-package/semver/lib/src ~/lab/publishing-a-package/semver/app/src

$ cd ~/lab/publishing-a-package/semver/lib

$ cat > package.json <<'EOF'
{
  "name": "finder",
  "version": "1.0.0",
  "type": "module",
  "exports": { ".": { "types": "./dist/index.d.ts", "import": "./dist/index.js" } },
  "license": "MIT"
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": { "rootDir": "src", "outDir": "dist", "module": "nodenext", "moduleResolution": "nodenext", "declaration": true, "target": "es2023", "strict": true },
  "include": ["src"]
}
EOF

$ cat > src/index.ts <<'EOF'
const data: Record<string, string> = { a: "apple", b: "banana" }

export function find(key: string): string {
  return data[key]
}
EOF

$ tsc -p .

$ cd ~/lab/publishing-a-package/semver/app

$ printf '{ "name": "app", "private": true, "type": "module" }\n' > package.json

$ mkdir -p node_modules

$ ln -sfn ~/lab/publishing-a-package/semver/lib node_modules/finder

$ cat > src/main.ts <<'EOF'
import { find } from "finder"

const name = find("a")
console.log(name.toUpperCase())
EOF

$ printf '{"compilerOptions":{"module":"nodenext","moduleResolution":"nodenext","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json

$ tsc -p . && echo compiles
compiles
```

The consumer compiles: `find` returns `string`, so `.toUpperCase()` is valid. Now the package author decides to be more honest — a missing key returns `undefined`, so the type should say so — and changes the return to `string | undefined`. The runtime is arguably *more* correct. But the consumer's build, unchanged, now fails:

```console
$ cat > src/index.ts <<'EOF'
const data: Record<string, string> = { a: "apple", b: "banana" }

export function find(key: string): string | undefined {
  return data[key]
}
EOF

$ tsc -p .

$ cd ~/lab/publishing-a-package/semver/app

$ tsc -p .
src/main.ts(3,13): error TS18048: 'name' is possibly 'undefined'.
```

Nothing in the consumer's code changed, and the JavaScript `finder` runs is the same. Yet the consumer no longer compiles, because `name` might be `undefined` and you cannot call `.toUpperCase()` on `undefined`. **That is a breaking change** — it must be a major bump, `2.0.0`, with a changelog entry telling consumers to handle the `undefined`. Shipping it as a minor or patch would drop a red build into every `^1` consumer's next install.

## Which type changes break

The rule of thumb is about whether existing consumer code still type-checks. Widening what you *demand* and narrowing what you *return* are safe; the reverse breaks.

- **Patch / minor (safe):**
  - Add a new optional parameter, a new exported function, a new optional field.
  - Widen a parameter type (accept more than before — old callers still fit).
  - Narrow a return type (`string | undefined → string` — old code handling the wider type still works).
- **Major (breaking):**
  - Narrow a parameter type (accept less — some old callers no longer fit).
  - Widen a return type (`string → string | undefined` — old code trusting the narrower type breaks, as above).
  - Add a required parameter, remove or rename an export, change a field's type.

`strict` consumers feel these most sharply, and most of the ecosystem is `strict`. When unsure whether a change is breaking, pack it and type-check a real consumer against it — the technique in [[building-and-bundling]] and the one this module's last lesson automates.

## 0.x and prerelease versions

Two cases bend the rules deliberately. While a package is `0.x`, it is pre-stable: semver lets a **minor** (`0.3.0 → 0.4.0`) carry breaking changes, and only patch is "safe". Consumers pinning `"^0.3.1"` get `>=0.3.1 <0.4.0` — the caret locks to the minor, because that is where breaks live before 1.0.

For previews, use a **prerelease** version with a tag so it never installs as the default. `npm version prerelease --preid beta` turns `2.0.0` into `2.0.1-beta.0`:

```console runnable
$ cd ~/lab/publishing-a-package/ver

$ npm version prerelease --preid beta --no-git-tag-version
v2.0.1-beta.0
```

A `-beta.0` version is "less than" its release (`2.0.1-beta.0 < 2.0.1`) and is excluded from normal ranges like `^2.0.0`, so only someone who asks for the prerelease explicitly gets it. The next lesson publishes such a version to a `next` dist-tag so it never becomes `latest`.

```mistakes
- **Labelling a breaking change as minor or patch.** Consumers' `^` ranges take it automatically, so a mis-labelled break reaches them unasked. The break defines the bump, not how small the diff looks.
- **Forgetting that a type change is an API change.** Tightening a return type or narrowing a parameter breaks builds with no runtime change at all. It is still a major bump.
- **Treating `0.x` like stable.** Before 1.0, a minor can break. Say so, and expect consumers to pin on the minor.
- **Publishing a preview as a normal version.** A `2.1.0` "beta" installs as `latest`. Use a prerelease version (`2.1.0-beta.0`) and a dist-tag so it stays opt-in.
- **Running `npm version` on a dirty tree expecting a tag.** In a git repo it needs a clean working tree to commit and tag; otherwise it errors.
```

## Practice

```task
id: vas-correct-bump
title: Bump to the version the change deserves
goal: |
  Work in `~/lab/publishing-a-package/bump`, where `package.json` starts at version `3.2.1`. The change you are releasing **narrows a parameter type** — a function that accepted `string | number` now accepts only `string`. That is a breaking change. Bump the version correctly with `npm version` (use `--no-git-tag-version`), landing on `4.0.0`.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/bump
  printf '{\n  "name": "api",\n  "version": "3.2.1",\n  "license": "MIT"\n}\n' > /home/learner/lab/publishing-a-package/bump/package.json
hints:
  - 'Narrowing a parameter type rejects some old callers, so it is breaking — a major bump.'
  - 'A major bump from `3.2.1` is `4.0.0`.'
  - 'Run `npm version major --no-git-tag-version`.'
checks:
  - name: The version is bumped to the correct major
    run: cd /home/learner/lab/publishing-a-package/bump && node -e "console.log(require('./package.json').version)"
    expect: 4.0.0
solution: |
  cd ~/lab/publishing-a-package/bump
  npm version major --no-git-tag-version
  node -e "console.log(require('./package.json').version)"
```

```task
id: vas-absorb-break
title: Absorb a widened return type in the consumer
goal: |
  In `~/lab/publishing-a-package/absorb`, the `store` package has upgraded: `get(key)` now returns `string | undefined` instead of `string`. The consumer in `app/` calls `.trim()` on the result and no longer compiles. You are the consumer: update `app/src/main.ts` to handle the `undefined` (guard it, or default it) so `tsc --noEmit` passes again. Do not change the `store` package.

  The check runs the consumer's `tsc --noEmit`; it must pass.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/absorb/store/src /home/learner/lab/publishing-a-package/absorb/app/src
  cd /home/learner/lab/publishing-a-package/absorb/store
  printf '{\n  "name": "store",\n  "version": "2.0.0",\n  "type": "module",\n  "exports": { ".": { "types": "./dist/index.d.ts", "import": "./dist/index.js" } },\n  "license": "MIT"\n}\n' > package.json
  printf '{"compilerOptions":{"rootDir":"src","outDir":"dist","module":"nodenext","moduleResolution":"nodenext","declaration":true,"target":"es2023","strict":true},"include":["src"]}\n' > tsconfig.json
  printf 'const data: Record<string, string> = { a: "x" }\nexport function get(key: string): string | undefined {\n  return data[key]\n}\n' > src/index.ts
  tsc -p . >/dev/null 2>&1
  cd /home/learner/lab/publishing-a-package/absorb/app
  printf '{ "name": "app", "private": true, "type": "module" }\n' > package.json
  mkdir -p node_modules
  ln -sfn /home/learner/lab/publishing-a-package/absorb/store node_modules/store
  printf 'import { get } from "store"\n\nconst v = get("a")\nconsole.log(v.trim())\n' > src/main.ts
  printf '{"compilerOptions":{"module":"nodenext","moduleResolution":"nodenext","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json
hints:
  - '`get("a")` is now `string | undefined`; `.trim()` is only valid on a `string`.'
  - 'Guard with `if (v !== undefined) { ... }`, or default it with `const v = get("a") ?? ""`.'
  - 'Re-run `tsc -p .` in `app/` to confirm.'
checks:
  - name: The consumer compiles against the widened return type
    run: cd /home/learner/lab/publishing-a-package/absorb/app && tsc -p . && echo ok
    expect: ok
  - name: The store package was left untouched
    run: cd /home/learner/lab/publishing-a-package/absorb/store && node -e "const s=require('fs').readFileSync('src/index.ts','utf8');console.log(/string \| undefined/.test(s))"
    expect: 'true'
solution: |
  cd ~/lab/publishing-a-package/absorb/app
  cat > src/main.ts <<'EOF'
  import { get } from "store"

  const v = get("a") ?? ""
  console.log(v.trim())
  EOF
  tsc -p . && echo ok
```
