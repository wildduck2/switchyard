---
id: publishing-and-provenance
title: "Publishing and provenance"
summary: "Publishing is the one step you cannot casually undo — a version, once on the registry, is there for good — so this lesson treats it with care: dry-run first, authenticate with a token and 2FA, make a scoped package public on purpose, send previews to a `next` dist-tag instead of `latest`, and attach build provenance so consumers can verify the package was built from the source commit it claims. Every command here runs against a dry-run or an assertion; nothing is actually published."
minutes: 26
objectives:
  - "Dry-run a publish and read the plan before anything is uploaded"
  - "Authenticate with a token and an OTP, and know why a scoped package needs `--access public`"
  - "Route previews to a `next` dist-tag so they never become `latest`"
  - "Explain what `--provenance` attests and where it can be generated"
  - "Know what is and is not reversible after a publish, and use `deprecate` instead of unpublish"
sources:
  - title: "npm docs: npm-publish"
    url: https://docs.npmjs.com/cli/v10/commands/npm-publish
  - title: "npm docs: generating provenance statements"
    url: https://docs.npmjs.com/generating-provenance-statements
  - title: "npm docs: npm-dist-tag"
    url: https://docs.npmjs.com/cli/v10/commands/npm-dist-tag
resources:
  - title: "npm docs: unpublishing packages from the registry"
    url: https://docs.npmjs.com/policies/unpublish
    kind: reference
    note: "The policy that makes publishing near-permanent: the narrow window and the conditions under which a version can be removed, and why `deprecate` is the normal tool instead."
  - title: "npm docs: about two-factor authentication"
    url: https://docs.npmjs.com/about-two-factor-authentication
    kind: docs
    note: "How 2FA protects a publish, and the `--otp` flow for passing a one-time code from the command line or CI."
---

## Dry-run before you publish

A real publish is `npm publish`. It assembles the tarball, runs the lifecycle scripts, and uploads the result to the registry. The reason to approach it carefully: **you cannot overwrite a published version.** Once `@acme/kit@1.3.0` is on the registry, `1.3.0` is that tarball forever — a mistake means publishing `1.3.1`, never fixing `1.3.0` in place. So the habit is to dry-run first and read the plan. `npm publish --dry-run` does everything except the upload:

```console
$ npm publish --dry-run

> @acme/kit@1.3.0 prepublishOnly
> tsc -p . --noEmit

npm notice
npm notice 📦  @acme/kit@1.3.0
npm notice Tarball Contents
npm notice 40B README.md
npm notice 253B dist/index.d.ts
npm notice 135B dist/index.js
npm notice 349B package.json
npm notice total files: 4
npm notice
npm notice Publishing to https://registry.npmjs.org/ with tag latest and default access (dry-run)
+ @acme/kit@1.3.0
```

Read the last two lines. `Publishing to https://registry.npmjs.org/ with tag latest and default access` tells you three things before you commit: which **registry**, which **dist-tag** (`latest`), and the **access** (default — which, for a scoped package, means private). The `prepublishOnly` guard ran first, so a type error would have stopped the publish here. The `+ @acme/kit@1.3.0` line is what a real publish prints on success; under `--dry-run` nothing left your machine.

## You must be authenticated

A publish is an authenticated write. Without credentials, even reading your identity fails:

```console
$ npm whoami
npm error code E401
npm error 401 Unauthorized - GET https://registry.npmjs.org/-/whoami
```

You authenticate with `npm login` (interactive, browser-based) on a workstation, or with an **automation/granular access token** in `.npmrc` for CI. Because publishing is high-value, protect the account with **2FA**: with two-factor set to cover writes, a publish needs a one-time code, passed as `npm publish --otp=123456`. In CI you do not type codes — you use a token scoped to publish, or, better, the registry's trusted publishing (OIDC) so no long-lived token is stored at all.

```quiz
id: pap-cannot-overwrite
question: "You published `1.3.0`, then noticed a bug in the tarball. What is the correct recovery?"
options:
  - text: "Fix the code and publish `1.3.1` — a published version is immutable, so you release a new one rather than overwrite it"
    correct: true
  - "Re-run `npm publish` to overwrite `1.3.0` with the corrected tarball"
  - "Unpublish `1.3.0` and republish it with the same number"
  - "Edit the tarball on the registry through the npm website"
explain: "A published version is immutable: the registry will reject a second publish of `1.3.0`. The normal fix is a new version, `1.3.1`. Unpublishing is restricted to a narrow window and blocked once others depend on the version, so you cannot rely on it."
```

## Scoped packages are private by default: --access public

A scoped name like `@acme/kit` publishes as **restricted** (private) unless you say otherwise — the first publish fails on a free account, or silently creates a private package on a paid one. Make it public deliberately, either with the flag or (better, from the last lesson) `publishConfig.access: "public"` in the manifest. The dry-run shows the access and dist-tag it would use:

```console
$ npm publish --dry-run --tag next --access public
...
npm notice Publishing to https://registry.npmjs.org/ with tag next and public access (dry-run)
+ @acme/kit@1.3.0
```

Now the plan line reads `with tag next and public access` — the two things we overrode. `--access public` is the publisher's explicit choice to put a scoped package on the open registry.

## dist-tags: latest is not the only pointer

A dist-tag is a named pointer to a version. `latest` is the one `npm install pkg` uses by default, but it is not the only one. Publish a preview to a different tag and it never becomes the default install:

- `npm publish --tag next` puts the new version behind `next`, leaving `latest` where it is. Consumers get it only with `npm install pkg@next`.
- `npm dist-tag ls pkg` lists the tags; `npm dist-tag add pkg@2.1.0 latest` moves `latest` when the preview graduates.

This is how prereleases reach testers without reaching everyone. The `2.1.0-beta.0` from the previous lesson goes out as `npm publish --tag beta`: a `^2.0.0` range never selects it, and only `npm install pkg@beta` pulls it in.

## Provenance: proof of where the package came from

Supply-chain attacks publish a tampered tarball under a trusted name. **Provenance** defends against that by attaching a signed, public attestation to the publish: a statement, verifiable by anyone, that *this exact tarball was built by this CI workflow from this source commit*. You request it with a flag:

```console
$ npm publish --provenance
```

The important constraint: provenance can only be **generated in a supported CI/CD environment** — GitHub Actions or GitLab CI/CD — where the runner has an OIDC identity token that npm uses to sign the attestation. You cannot generate real provenance from a laptop; outside CI the real publish errors because there is no OIDC token to sign with. In the pipeline you grant the job `id-token: write` permission and add `--provenance` (or set `provenance: true` in `publishConfig`), and npm records the attestation. Consumers then see a **verified provenance** badge on the package's npm page and can confirm the link from tarball to commit. It is the strongest signal a public package can carry that it is what it claims to be.

```mistakes
- **Publishing without a dry-run.** The version is immutable; a bad tarball is permanent. Read the `npm publish --dry-run` plan first — registry, tag, access, contents.
- **Forgetting a scoped package is private by default.** The first publish of `@scope/name` needs `--access public` or `publishConfig.access: "public"`.
- **Sending a preview to `latest`.** A normal publish moves `latest`, so every `npm install` gets your beta. Use `--tag next`/`--tag beta` with a prerelease version.
- **Expecting provenance from a laptop.** `--provenance` needs a CI runner's OIDC token. Generate it in GitHub Actions or GitLab CI with `id-token: write`, not locally.
- **Relying on unpublish to fix a mistake.** The window is narrow and closes once anyone depends on the version. Use `npm deprecate pkg@1.3.0 \"message\"` to warn installers, and release a fixed version.
```

## Practice

```task
id: pap-public-scoped
title: Configure a scoped package for a correct first publish
goal: |
  Work in `~/lab/publishing-a-package/release`. A scoped package `@acme/widget` is built (it already has a `dist`). Configure its `package.json` so a first publish would be **public** and ship only `dist`: set `publishConfig.access` to `public`, keep a `files` allow-list of `dist`, and leave the version at `1.0.0`. Do not publish anything — verify the configuration and the tarball contents with `npm pack --dry-run`.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/release/dist
  cd /home/learner/lab/publishing-a-package/release
  printf '{\n  "name": "@acme/widget",\n  "version": "1.0.0",\n  "type": "module",\n  "exports": { ".": { "types": "./dist/index.d.ts", "import": "./dist/index.js" } },\n  "files": ["dist"],\n  "license": "MIT"\n}\n' > package.json
  printf 'export declare function render(): string;\n' > dist/index.d.ts
  printf 'export function render() { return "<div/>" }\n' > dist/index.js
hints:
  - 'Add a `publishConfig` object with `"access": "public"` to `package.json`.'
  - 'A scoped package is restricted by default; `publishConfig.access` makes the intent explicit and permanent.'
  - 'Confirm the files with `npm pack --dry-run --json` — `dist` ships, nothing else does.'
checks:
  - name: The manifest opts the scoped package into a public release
    run: cd /home/learner/lab/publishing-a-package/release && node -e "const p=require('./package.json');console.log(p.publishConfig&&p.publishConfig.access==='public'&&p.files.join(',')==='dist'&&p.version==='1.0.0')"
    expect: 'true'
  - name: The tarball ships dist and excludes everything else
    run: cd /home/learner/lab/publishing-a-package/release && npm pack --dry-run --json | node -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{const f=JSON.parse(s)[0].files.map(x=>x.path);console.log(f.includes('dist/index.js')&&f.includes('dist/index.d.ts')&&!f.some(p=>p.startsWith('src/'))?'ok':'wrong')})"
    expect: ok
solution: |
  cd ~/lab/publishing-a-package/release
  cat > package.json <<'EOF'
  {
    "name": "@acme/widget",
    "version": "1.0.0",
    "type": "module",
    "exports": { ".": { "types": "./dist/index.d.ts", "import": "./dist/index.js" } },
    "files": ["dist"],
    "publishConfig": { "access": "public" },
    "license": "MIT"
  }
  EOF
  npm pack --dry-run
```

```task
id: pap-prerelease-tag
title: Version a preview so it never becomes latest
goal: |
  In `~/lab/publishing-a-package/preview`, `package.json` is at `2.0.0`. You are cutting a beta of the next release. Produce a prerelease version `2.1.0-beta.0` with `npm version` (use `--no-git-tag-version`). A prerelease version is what you would pair with `npm publish --tag beta` so a `^2.0.0` range never selects it.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/preview
  printf '{\n  "name": "api",\n  "version": "2.0.0",\n  "license": "MIT"\n}\n' > /home/learner/lab/publishing-a-package/preview/package.json
hints:
  - 'From `2.0.0`, a new minor prerelease is `2.1.0-beta.0`: `npm version preminor --preid beta --no-git-tag-version`.'
  - 'A prerelease has a hyphenated tag after the numbers, like `-beta.0`.'
  - 'Pair such a version with `npm publish --tag beta` so it is excluded from normal ranges.'
checks:
  - name: The version is a 2.1.0 beta prerelease
    run: cd /home/learner/lab/publishing-a-package/preview && node -e "const v=require('./package.json').version;console.log(v==='2.1.0-beta.0')"
    expect: 'true'
solution: |
  cd ~/lab/publishing-a-package/preview
  npm version preminor --preid beta --no-git-tag-version
  node -e "console.log(require('./package.json').version)"
```
