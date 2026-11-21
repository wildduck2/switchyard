---
id: publishing-and-provenance
title: "Publishing and provenance"
summary: "Publishing is the one step that you cannot casually undo, because a version on the registry stays there for good. So this lesson treats it with care. You dry-run first, authenticate with a token and 2FA, make a scoped package public on purpose and send previews to a `next` dist-tag instead of `latest`. Then you attach build provenance, so that consumers can verify that the package was built from the source commit that it claims. Every command here is a dry run or a read from the registry, and nothing is actually published."
minutes: 26
objectives:
  - "Dry-run a publish and read the plan before anything is uploaded"
  - "Authenticate with a token and a one-time code, and know why a scoped package needs `--access public`"
  - "Route previews to a `next` dist-tag, so that they never become `latest`"
  - "Explain what `--provenance` attests and where it can be generated"
  - "Know what can and cannot be undone after a publish, and use `deprecate` instead of unpublish"
sources:
  - title: "npm docs: npm-publish"
    url: https://docs.npmjs.com/cli/v11/commands/npm-publish
  - title: "npm docs: generating provenance statements"
    url: https://docs.npmjs.com/generating-provenance-statements
  - title: "npm docs: npm-dist-tag"
    url: https://docs.npmjs.com/cli/v11/commands/npm-dist-tag
resources:
  - title: "npm docs: unpublishing packages from the registry"
    url: https://docs.npmjs.com/policies/unpublish
    kind: reference
    note: "The policy that makes publishing close to permanent. It gives the narrow window and the conditions under which a version can be removed, and explains why `deprecate` is the normal tool instead."
  - title: "npm docs: about two-factor authentication"
    url: https://docs.npmjs.com/about-two-factor-authentication
    kind: docs
    note: "How 2FA protects a publish, and the `--otp` flow for passing a one-time code from the command line."
---

## Dry-run before you publish

A real publish is `npm publish`. It assembles the tarball, runs the lifecycle scripts and uploads the result to the registry. Approach it carefully, because you cannot overwrite a published version. Once `@acme/kit@1.3.0` is on the registry, `1.3.0` is that tarball forever. A mistake means publishing `1.3.1`, never fixing `1.3.0` in place. So the habit is to dry-run first and read the plan. `npm publish --dry-run` does everything except the upload. Run it in the package from the lesson on preparing to publish.

```console
$ cd ~/lab/publishing-a-package/release-demo

$ npm publish --dry-run

> @acme/kit@1.3.0 prepublishOnly
> tsc -p . --noEmit

npm notice
npm notice 📦  @acme/kit@1.3.0
npm notice Tarball Contents
npm notice 40B README.md
npm notice 109B dist/index.d.ts
npm notice 135B dist/index.js
npm notice 349B package.json
npm notice Tarball Details
npm notice name: @acme/kit
npm notice version: 1.3.0
npm notice filename: acme-kit-1.3.0.tgz
npm notice package size: 504 B
npm notice unpacked size: 633 B
npm notice shasum: a940a28dfb55e59122a3fb4085b92e1c660e54fa
npm notice integrity: sha512-CUuPSxCSX3M1G[...]7da1Y/2SuEr7A==
npm notice total files: 4
npm notice
npm warn publish This command requires you to be logged in to https://registry.npmjs.org/ (dry-run)
npm notice Publishing to https://registry.npmjs.org/ with tag latest and default access (dry-run)
+ @acme/kit@1.3.0
```

The `prepublishOnly` guard ran first, so a type error would have stopped the publish there. The tarball report lists the four files and the hashes that a consumer could check. Then read the last three lines.

- The warning says that this machine is not logged in. A dry run carries on, and a real publish would stop here.
- The `Publishing to` line tells you three things before you commit. It names the registry, the dist-tag, `latest`, and the access, `default`, which for a scoped package means private.
- The `+ @acme/kit@1.3.0` line is what a real publish prints on success. Under `--dry-run`, nothing left your machine.

## You must be authenticated

A publish is an authenticated write. Without credentials, even asking the registry who you are fails.

```console
$ npm whoami
npm error code ENEEDAUTH
npm error need auth This command requires you to be logged in.
npm error need auth You need to authorize this machine using `npm adduser`
npm error A complete log of this run can be found in: /home/learner/.npm/_logs/2026-11-19T14_40_24_935Z-debug-0.log
```

The error code is `ENEEDAUTH`, and npm stops without asking the registry, because no token is configured. The two `need auth` lines explain the problem and suggest `npm adduser`, which creates an account or signs in to one. The last line points at a debug log named after the time of the run. The exit status is `1`.

On a workstation, you authenticate with `npm login`, which signs you in to an existing account through a browser. In CI, you use a granular access token that is allowed to publish, stored in `.npmrc` as a secret. Publishing is a high-value action, so protect the account with 2FA. With two-factor set to cover writes, a publish needs a one-time code, passed as `npm publish --otp=123456`. In CI, nobody types codes. Better than any stored token is the trusted publishing of the registry, which uses OIDC so that no long-lived token is stored at all. npm keeps tightening its rules for tokens, so check the current docs before you set one up.

```quiz
id: pap-cannot-overwrite
question: "You published `1.3.0`, then noticed a bug in the tarball. What is the correct recovery?"
options:
  - text: "Fix the code and publish `1.3.1`, because a published version cannot be changed, so you release a new one rather than overwrite it"
    correct: true
  - "Run `npm publish` again to overwrite `1.3.0` with the corrected tarball, because the registry keeps the newest upload"
  - "Unpublish `1.3.0` and publish it again with the same number, because unpublishing frees the version"
  - "Edit the tarball on the registry through the npm website, because the site allows fixes"
explain: "A published version cannot be changed, and the registry rejects a second publish of `1.3.0`. Even after an unpublish, npm never lets that version number be used again. The normal fix is a new version, `1.3.1`. Unpublishing is limited to a narrow window and blocked once others depend on the version, so you cannot rely on it."
```

## Scoped packages are private by default

A scoped name such as `@acme/kit` publishes as restricted, meaning private, unless you say otherwise. The first publish fails on a free account, or quietly creates a private package on a paid one. Make it public on purpose, either with the `--access public` flag or, better, with `publishConfig.access: "public"` in the manifest, from the lesson on preparing to publish. The dry run shows the access and dist-tag that it would use.

```console
$ npm publish --dry-run --tag next --access public
```

The tarball report is the same as before, and the last three lines are these.

```text
npm warn publish This command requires you to be logged in to https://registry.npmjs.org/ (dry-run)
npm notice Publishing to https://registry.npmjs.org/ with tag next and public access (dry-run)
+ @acme/kit@1.3.0
```

The plan line now reads `with tag next and public access`, the two things that the flags changed. `--access public` is the explicit choice of the publisher to put a scoped package on the open registry.

## dist-tags: latest is not the only pointer

A *dist-tag* is a named pointer to a version. `latest` is the one that `npm install pkg` uses by default, but it is not the only one. Ask the registry for the tags of the `typescript` package.

```console
$ npm dist-tag ls typescript
beta: 7.1.0-beta
dev: 3.9.4
insiders: 4.6.2-insiders.20220225
latest: 7.0.2
next: 7.1.0-dev.20261119.1
rc: 7.0.1-rc
tag-for-publishing-older-releases: 4.1.6
```

Each line is a tag and the version that it points at, sorted by tag name, and every version here moves as the TypeScript team publishes. `latest` is the release that a plain install gets, and it matches the `tsc` in the lab. `next` is a nightly build, with the date in its version. `beta` and `rc` are previews of the next release. `dev`, `insiders` and `tag-for-publishing-older-releases` are old tags that nobody moved, which shows that a tag stays wherever it was last pointed. Anyone who wants the nightly runs `npm install typescript@next`, and everyone else stays on `latest`.

Publish a preview to a tag of its own, and it never becomes the default install.

- `npm publish --tag next` puts the new version behind `next` and leaves `latest` where it is. Consumers get it only with `npm install pkg@next`.
- `npm dist-tag ls pkg` lists the tags, as above, and `npm dist-tag add pkg@2.1.0 latest` moves `latest` when the preview graduates.

This is how prereleases reach testers without reaching everyone. A prerelease such as `2.1.0-beta.0` goes out with `npm publish --tag beta`. A `^2.0.0` range never selects it, and only `npm install pkg@beta` pulls it in. npm 11 enforces half of this. Publish a prerelease version without `--tag`, even as a dry run, and it stops with `npm error You must specify a tag using --tag when publishing a prerelease version.` A preview with a normal version number, such as a `2.1.0` that is meant as a beta, gets no such check.

## Provenance: proof of where the package came from

Supply-chain attacks publish a tampered tarball under a trusted name. *Provenance* defends against that by attaching a signed, public attestation to the publish. It is a statement, which anyone can verify, that this exact tarball was built by this CI workflow from this source commit. You request it with a flag.

```console
$ npm publish --provenance
```

The important limit is that provenance can be generated only in a supported CI system, which is GitHub Actions or GitLab CI/CD, on their cloud-hosted runners. There, the runner has an OIDC identity token that npm uses to sign the attestation. You cannot generate real provenance from a laptop, because there is no OIDC token to sign with, so a real publish with `--provenance` fails there. A dry run does not check this, so `npm publish --dry-run --provenance` on a laptop prints the normal plan.

In the pipeline, you grant the job the `id-token: write` permission and add `--provenance`, or set `provenance: true` in `publishConfig`, and npm records the attestation. Consumers then see a verified provenance badge on the npm page of the package, and can confirm the link from the tarball to the commit. It is the strongest signal that a public package can carry that it is what it claims to be.

```mistakes
- **Publishing without a dry run.** A version cannot be changed after it is published, so a bad tarball is permanent. Read the plan from `npm publish --dry-run` first, which gives the registry, the tag, the access and the contents.
- **Forgetting that a scoped package is private by default.** The first publish of `@scope/name` needs `--access public` or `publishConfig.access: "public"`.
- **Sending a preview to `latest`.** A normal publish moves `latest`, so every `npm install` gets your beta. Use a prerelease version with `--tag next` or `--tag beta`. npm 11 refuses a prerelease without a tag, but a beta with a normal version number slips through.
- **Expecting provenance from a laptop.** `--provenance` needs the OIDC token of a CI runner. Generate it in GitHub Actions or GitLab CI with `id-token: write`, not locally.
- **Relying on unpublish to fix a mistake.** The window is narrow, and it closes once anyone depends on the version. Use `npm deprecate pkg@1.3.0 "message"` to warn people who install it, and release a fixed version.
```

## Practice

```task
id: pap-public-scoped
title: Configure a scoped package for a correct first publish
goal: |
  Work in `~/lab/publishing-a-package/release`. A scoped package, `@acme/widget`, is already built and has a `dist`. Configure its `package.json`, so that a first publish would be public and ship only `dist`.

  - Set `publishConfig.access` to `public`.
  - Keep a `files` allow-list of only `dist`.
  - Leave the version at `1.0.0`.

  Do not publish anything. Check the configuration and the contents of the tarball with `npm pack --dry-run`.

  One check reads the manifest, and prints `true` when all three settings are right. The other reads the file list from `npm pack --dry-run --json`, and prints `ok` when both `dist` files are there and nothing from `src/` is.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/release/dist
  cd /home/learner/lab/publishing-a-package/release
  printf '{\n  "name": "@acme/widget",\n  "version": "1.0.0",\n  "type": "module",\n  "exports": { ".": { "types": "./dist/index.d.ts", "import": "./dist/index.js" } },\n  "files": ["dist"],\n  "license": "MIT"\n}\n' > package.json
  printf 'export declare function render(): string;\n' > dist/index.d.ts
  printf 'export function render() { return "<div/>" }\n' > dist/index.js
hints:
  - 'Add a `publishConfig` object with `"access": "public"` to `package.json`.'
  - 'A scoped package is restricted by default, and `publishConfig.access` makes the intent explicit and keeps it in the manifest.'
  - 'Confirm the files with `npm pack --dry-run --json`. `dist` ships, and nothing else apart from `package.json` does.'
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
  In `~/lab/publishing-a-package/preview`, `package.json` is at `2.0.0`, and you are cutting a beta of the next minor release. Produce the prerelease version `2.1.0-beta.0` with `npm version`, using `--no-git-tag-version`. A prerelease version is what you would pair with `npm publish --tag beta`, so that a `^2.0.0` range never selects it.

  The check prints `true` when the version in `package.json` is exactly `2.1.0-beta.0`.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/preview
  printf '{\n  "name": "api",\n  "version": "2.0.0",\n  "license": "MIT"\n}\n' > /home/learner/lab/publishing-a-package/preview/package.json
hints:
  - 'From `2.0.0`, a new minor prerelease is `2.1.0-beta.0`, which `npm version preminor --preid beta --no-git-tag-version` produces.'
  - 'A prerelease has a label after the numbers, joined with a hyphen, such as `-beta.0`.'
  - 'Pair such a version with `npm publish --tag beta`, so that it stays out of normal ranges and off `latest`.'
checks:
  - name: The version is a 2.1.0 beta prerelease
    run: cd /home/learner/lab/publishing-a-package/preview && node -e "const v=require('./package.json').version;console.log(v==='2.1.0-beta.0')"
    expect: 'true'
solution: |
  cd ~/lab/publishing-a-package/preview
  npm version preminor --preid beta --no-git-tag-version
  node -e "console.log(require('./package.json').version)"
```
