---
id: versioning-and-semver
title: "Versioning and semver"
summary: "A version number is a promise to the people who installed your last one, and for a typed package the promise covers the types as much as the runtime. Widening a return type or narrowing a parameter breaks the build of a consumer even when the JavaScript is unchanged. This lesson uses `npm version` to do the semver arithmetic, then proves with a real consumer that changing `find(): string` to `find(): string | undefined` is a breaking change that the version number has to reflect."
minutes: 26
objectives:
  - "State what a major, minor and patch bump each promise under semver"
  - "Bump a package with `npm version`, and know what it does in a git repository"
  - "Explain why a type change is an API change, with a consumer that breaks"
  - "Classify common type changes as patch, minor or major"
  - "Use `0.x` and prerelease versions for releases before 1.0 and for previews"
sources:
  - title: "Semantic Versioning 2.0.0"
    url: https://semver.org/
  - title: "npm docs: npm-version"
    url: https://docs.npmjs.com/cli/v11/commands/npm-version
  - title: "npm docs: about semantic versioning"
    url: https://docs.npmjs.com/about-semantic-versioning
resources:
  - title: "npm docs: package.json dependencies and version ranges"
    url: https://docs.npmjs.com/cli/v11/configuring-npm/package-json#dependencies
    kind: reference
    note: "How the version that you publish is matched by the `^` and `~` ranges in the dependency lists of consumers, which is why a wrong bump reaches them on its own."
  - title: "TypeScript Handbook: everyday types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Background on the union and optional types whose appearance or disappearance in a signature decides whether a change breaks."
---

## A version is a promise

Semver gives a release three numbers, `MAJOR.MINOR.PATCH`, and each one is a promise to everyone running your previous version.

- A patch, such as `1.2.3` to `1.2.4`, carries only bug fixes, with no change to the API. It is safe to take on its own.
- A minor, such as `1.2.3` to `1.3.0`, adds features, but everything that worked still works. It is also safe to take on its own.
- A major, such as `1.2.3` to `2.0.0`, carries a breaking change, where something that used to compile or run no longer does. Consumers must read the changelog and update their code.

The promise matters because consumers depend on you with *ranges*, not exact versions. A dependency of `"^1.2.3"` accepts any later `1.x` on the next install, without asking. Publish a breaking change as a minor, and you have done more than label it wrong. You have pushed a break into the next `npm install` of every consumer, without them asking for it. The whole system relies on publishers bumping honestly.

## npm version does the arithmetic

You rarely edit the version by hand. `npm version` takes `patch`, `minor` or `major` and computes the next number. Here it bumps a package three times. The `--no-git-tag-version` flag keeps it away from git, which is covered below.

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

Each command prints the new version with a `v` in front and writes it into `package.json`. `patch` raised the last number. `minor` raised the middle one and reset the last to `0`. `major` raised the first and reset the other two. Those are the semver rules, applied for you.

Without that flag, and inside a git repository, `npm version` does two more things. It makes a commit whose message is the new version, such as `1.4.3`, and it creates a git tag, such as `v1.4.3`. That is usually what you want for a release, because the version in `package.json`, the commit and the tag all agree. It refuses to run on a working tree with uncommitted changes, and it stops with `npm error Git working directory not clean.` That is why `--no-git-tag-version` exists, for the times when you only want the number changed.

```quiz
id: vas-range-break
question: "A consumer depends on your package with `\"^1.4.0\"`. You publish a breaking change as `1.5.0`. What happens on their next install?"
options:
  - text: "They get `1.5.0` on their own, and the break lands in their project without them choosing to upgrade, because `^1.4.0` accepts any later `1.x`"
    correct: true
  - "Nothing, because `^` accepts only patch releases"
  - "npm refuses to install it, because the change is breaking"
  - "They stay on `1.4.0` until they edit their dependency range, because ranges never move on their own"
explain: "`^1.4.0` means `>=1.4.0 <2.0.0`, so any later `1.x` matches and installs without asking. That is exactly why a breaking change must be a major bump, `2.0.0`. The major number is where a caret range stops, which protects consumers from a break that they did not ask for."
```

## A type is part of your public API

This part is specific to a typed package. Your public API is not only the runtime behavior. It is also the types that consumers compile against. Change a signature, and you can break the build of a consumer while the JavaScript runs exactly as before. Watch it happen. A package, `finder`, ships `find(): string`, and a consumer calls `.toUpperCase()` on the result.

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

The consumer compiles, because `find` returns `string`, so `.toUpperCase()` is valid. Now the author of the package decides to be more honest. A missing key returns `undefined`, so the type should say so, and the return becomes `string | undefined`. The type is now more accurate. But the build of the consumer, which has not changed, now fails.

```console
$ cd ~/lab/publishing-a-package/semver/lib

$ cat > src/index.ts <<'EOF'
const data: Record<string, string> = { a: "apple", b: "banana" }

export function find(key: string): string | undefined {
  return data[key]
}
EOF

$ tsc -p .

$ cd ~/lab/publishing-a-package/semver/app

$ tsc -p .
src/main.ts(4,13): error TS18048: 'name' is possibly 'undefined'.
```

The package builds cleanly, and its new `dist/index.d.ts` declares `find(key: string): string | undefined`. The consumer then fails on line 4, column 13, which is `name` in `name.toUpperCase()`. TS18048 says that `name` might be `undefined`, and you cannot call `.toUpperCase()` on `undefined`.

Nothing in the code of the consumer changed, and the JavaScript that `finder` runs is the same, so `tsx src/main.ts` still prints `APPLE`. Yet the consumer no longer compiles. That is a breaking change. It must be a major bump, `2.0.0`, with a changelog entry that tells consumers to handle the `undefined`. Shipping it as a minor or a patch would drop a failing build into the next install of every consumer on `^1`.

## Which type changes break

The test is whether existing code in a consumer still type-checks. For a function that you write and consumers call, accepting more and returning less is safe, and the reverse breaks.

- These changes are safe, and adding something new makes them a minor.
  - Add a new exported function, a new optional parameter or a new optional field on an object that callers pass in.
  - Widen a parameter type, so that it accepts more than before. Old callers still fit.
  - Narrow a return type, such as from `string | undefined` to `string`. Old code that handles the wider type still works.
- These changes break, so they are a major.
  - Narrow a parameter type, so that it accepts less. Some old callers no longer fit.
  - Widen a return type, such as from `string` to `string | undefined`. Old code that trusted the narrower type breaks, as above.
  - Add a required parameter, remove or rename an export or change the type of a field.

Consumers with `strict` on feel these most sharply, and most of the ecosystem uses `strict`. When you are unsure whether a change breaks, pack it and type-check a real consumer against it. [[building-and-bundling]] showed that technique, and the last lesson of this module builds on it.

## 0.x and prerelease versions

Two cases bend the rules on purpose. While a package is at `0.x`, it is not yet stable, and semver lets a minor, such as `0.3.0` to `0.4.0`, carry breaking changes. Only a patch is safe. Consumers on `"^0.3.1"` get `>=0.3.1 <0.4.0`, because before 1.0 the caret stops at the minor, where the breaks live.

For previews, use a *prerelease* version, so that it never installs by default. `npm version prerelease --preid beta` turns `2.0.0` into `2.0.1-beta.0`.

```console runnable
$ cd ~/lab/publishing-a-package/ver

$ npm version prerelease --preid beta --no-git-tag-version
v2.0.1-beta.0
```

The `ver` package was at `2.0.0`, so npm raised the patch and added `-beta.0`. Running `npm version prerelease` again gives `2.0.1-beta.1`, and `npm version patch` then drops the suffix and gives `2.0.1`. A `-beta.0` version sorts below its release, so `2.0.1-beta.0` is less than `2.0.1`. It is also left out of normal ranges such as `^2.0.0`, so only someone who asks for the prerelease by name gets it. The next lesson publishes such a version under a `next` dist-tag, so that it never becomes `latest`.

```mistakes
- **Labeling a breaking change as a minor or a patch.** The `^` ranges of consumers take it on their own, so a mislabeled break reaches them without asking. The break sets the bump, however small the diff looks.
- **Forgetting that a type change is an API change.** Widening a return type or narrowing a parameter breaks builds with no runtime change at all. It is still a major bump.
- **Treating `0.x` as stable.** Before 1.0, a minor can break. Say so, and expect consumers to pin on the minor.
- **Publishing a preview as a normal version.** A `2.1.0` that is meant as a beta installs as `latest`. Use a prerelease version, such as `2.1.0-beta.0`, and a dist-tag, so that it stays opt-in.
- **Running `npm version` on a dirty tree and expecting a tag.** In a git repository, it needs a clean working tree to commit and tag, and it stops with `Git working directory not clean.` otherwise.
```

## Practice

```task
id: vas-correct-bump
title: Bump to the version the change deserves
goal: |
  Work in `~/lab/publishing-a-package/bump`, where `package.json` starts at version `3.2.1`. The change that you are releasing narrows a parameter type, because a function that accepted `string | number` now accepts only `string`. That is a breaking change. Bump the version correctly with `npm version`, using `--no-git-tag-version`.

  The check prints the version in `package.json`, and must print exactly:

  ```
  4.0.0
  ```
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/bump
  printf '{\n  "name": "api",\n  "version": "3.2.1",\n  "license": "MIT"\n}\n' > /home/learner/lab/publishing-a-package/bump/package.json
hints:
  - 'Narrowing a parameter type rejects some old callers, so it is a breaking change and needs a major bump.'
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
  In `~/lab/publishing-a-package/absorb`, the `store` package has a new version, where `get(key)` returns `string | undefined` instead of `string`. The consumer in `app/` calls `.trim()` on the result and no longer compiles. You are the consumer. Update `app/src/main.ts` to handle the `undefined`, with a guard or a default, so that `tsc -p .` in `app/` passes again. Do not change the `store` package.

  One check runs `tsc -p .` in `app/`, and prints `ok` when it finds no errors. The other prints `true` when `store/src/index.ts` still declares `string | undefined`.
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
  - '`get("a")` is now `string | undefined`, and `.trim()` is valid only on a `string`.'
  - 'Guard with `if (v !== undefined) { ... }`, or default it with `const v = get("a") ?? ""`.'
  - 'Run `tsc -p .` in `app/` again to confirm.'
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
