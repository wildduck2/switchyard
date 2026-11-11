---
id: publishing-the-sdk
title: "Publishing the SDK"
summary: "The SDK works in the lab, but a package others install is a different artifact — it ships compiled JavaScript and the `.d.ts` declaration files that give consumers the very types this module built, wired through `package.json` so both the runtime and the compiler find the right entry; this lesson compiles the client with `tsc` emitting declarations, writes the `exports`, `main`, and `types` fields that point at them, inspects the exact tarball with `npm pack --dry-run`, and proves a consumer importing the built package catches a typo against the shipped types."
minutes: 28
objectives:
  - "Compile the SDK to JavaScript and emit `.d.ts` declarations with `tsc`"
  - "Point `main`, `types`, and `exports` at the built entry and its declaration"
  - "Use `files` to ship `dist` and nothing else"
  - "Inspect the real tarball contents with `npm pack --dry-run`"
  - "Confirm a consumer resolves the shipped types and catches a wrong field"
sources:
  - title: "TypeScript Handbook: Publishing"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
  - title: "npm Docs: package.json"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
  - title: "Node.js: Package entry points"
    url: https://nodejs.org/api/packages.html#package-entry-points
resources:
  - title: "npm Docs: npm pack"
    url: https://docs.npmjs.com/cli/v10/commands/npm-pack
    kind: reference
    note: "`npm pack --dry-run` lists exactly what would be published without creating a tarball or touching the registry. Run it before every publish."
  - title: "TypeScript: the declaration option"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "`declaration: true` makes `tsc` emit a `.d.ts` next to each `.js`. Those files are what give consumers the SDK's types."
---

## A package is not the source

Everything this module built — the surface, the wrapper, the validation, the typed errors — runs in the lab as `.ts` files. A package someone installs from a registry is a different thing. It ships **JavaScript**, because that is what runs, and it ships **`.d.ts` declaration files** — the subject of [[declaration-files]] — because that is what carries the types to the consumer's compiler. The `.ts` source stays in the repository; the package is the compiled output plus its declarations, described by a `package.json` that tells both Node and TypeScript where each entry is.

Get that description wrong and the symptom is specific: the package imports and runs, but the consumer gets no types — every call is `any`, and the entire point of a *typed* SDK is lost. So the last job is packaging it so the types arrive.

## Compile to JavaScript and declarations

Here is the SDK, condensed to one entry file, and the build config that compiles it:

```console runnable
$ mkdir -p ~/lab/a-typed-sdk-client/publish/src

$ cd ~/lab/a-typed-sdk-client/publish

$ cat > src/index.ts <<'EOF'
export class ApiError extends Error {
  constructor(public readonly status: number) {
    super("HTTP " + status)
    this.name = "ApiError"
  }
}

export type User = { id: string; name: string }
export type ClientOptions = { baseUrl: string; token?: string }

export function createClient(options: ClientOptions) {
  return {
    async getUser(id: string): Promise<User> {
      const headers: Record<string, string> = {}
      if (options.token) {
        headers["authorization"] = "Bearer " + options.token
      }
      const res = await fetch(`${options.baseUrl}/users/${id}`, { headers })
      if (!res.ok) {
        throw new ApiError(res.status)
      }
      return (await res.json()) as User
    },
  }
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "es2022",
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "declaration": true,
    "outDir": "dist",
    "rootDir": "src",
    "strict": true
  },
  "include": ["src"]
}
EOF
```

The config's three key lines are `declaration: true` — emit a `.d.ts` beside each `.js` — and `outDir`/`rootDir`, which put the output in `dist` mirroring `src`. Build it:

```console runnable
$ tsc -p tsconfig.json

$ ls dist
index.d.ts
index.js
```

Two files. `index.js` is what runs; `index.d.ts` is the types, generated from the source — not written by hand, so it cannot drift from the code:

```console runnable
$ cat dist/index.d.ts
export declare class ApiError extends Error {
    readonly status: number;
    constructor(status: number);
}
export type User = {
    id: string;
    name: string;
};
export type ClientOptions = {
    baseUrl: string;
    token?: string;
};
export declare function createClient(options: ClientOptions): {
    getUser(id: string): Promise<User>;
};
```

Every exported type and signature is there, bodies stripped. `createClient`'s return type was inferred in the source and written out in full in the declaration — a consumer sees `getUser(id: string): Promise<User>` exactly.

## Point package.json at the output

Now the manifest. Three fields route consumers to the build, and one controls what ships:

```console runnable
$ cat > package.json <<'EOF'
{
  "name": "@acme/blog-sdk",
  "version": "1.0.0",
  "type": "module",
  "files": ["dist"],
  "main": "./dist/index.js",
  "types": "./dist/index.d.ts",
  "exports": {
    ".": {
      "types": "./dist/index.d.ts",
      "import": "./dist/index.js"
    }
  }
}
EOF
```

`main` is the legacy entry Node falls back to; `types` is where TypeScript looks for declarations; and `exports` is the modern map that supersedes both — its `types` condition points the compiler at the `.d.ts`, its `import` condition points the runtime at the `.js`. The `types` condition must come **first** in each entry, because conditions are matched in order and TypeScript's is the one that has to win. `files: ["dist"]` is the allowlist: only `dist` is packed, so the `src`, the `tsconfig.json`, and anything else stay out of the tarball.

## Inspect the tarball before publishing

Never publish blind. `npm pack --dry-run` reports the exact contents of the tarball that `npm publish` would upload, without creating it or touching the registry:

```console runnable
$ npm pack --dry-run
npm notice 📦  @acme/blog-sdk@1.0.0
npm notice Tarball Contents
npm notice 349B dist/index.d.ts
npm notice 797B dist/index.js
npm notice 262B package.json
npm notice Tarball Details
npm notice name: @acme/blog-sdk
npm notice version: 1.0.0
npm notice total files: 3
npm notice
acme-blog-sdk-1.0.0.tgz
```

Three files: the declaration, the JavaScript, and the manifest. No `src`, no config — `files` kept them out. This is the check that catches the two classic mistakes: shipping your source by forgetting `files`, or shipping *no* `.d.ts` because you forgot `declaration: true`. If `index.d.ts` is not in this list, the package has no types. (The real publish is `npm publish`, covered in [[publishing-a-package]]; this lesson stops at the dry run, since publishing to a registry is a one-way action.)

## Prove the types reach a consumer

The payoff is a consumer that imports the built package and gets the SDK's types. Here a small app imports from the compiled entry and reads a field off the result:

```console runnable
$ mkdir -p consumer

$ cat > consumer/app.ts <<'EOF'
import { createClient } from "../dist/index.js"

async function main() {
  const client = createClient({ baseUrl: "https://api.example.com", token: "t" })
  const user = await client.getUser("1")
  console.log(user.nmae)
}
main()
EOF

$ cat > consumer/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "noEmit": true,
    "strict": true
  },
  "include": ["app.ts"]
}
EOF
```

The app imports `createClient` from `../dist/index.js` — the built JavaScript — and TypeScript resolves the sibling `index.d.ts` for its types. The deliberate typo `user.nmae` is the test:

```console
$ tsc -p consumer/tsconfig.json
consumer/app.ts(6,20): error TS2339: Property 'nmae' does not exist on type 'User'.
```

`TS2339`, from a package the consumer imported rather than wrote. The `User` type travelled from `src/index.ts`, through the generated `dist/index.d.ts`, across the `exports` map, into the consumer's compile — which is exactly the path every type in this SDK now takes to the people who install it. The surface designed in the first lesson is a typed contract all the way to its callers.

```quiz
id: pub-ships-dts
question: "A consumer installs the SDK, and every call comes back typed as `any`. The code runs fine. What is the most likely cause?"
options:
  - text: "The package shipped no `.d.ts` files (or `package.json` does not point at them), so the compiler has no declarations and falls back to `any`"
    correct: true
  - "The consumer is using the wrong version of Node"
  - "The SDK's functions are not exported"
  - "`strict` mode is off in the SDK"
explain: "Types reach a consumer only through `.d.ts` files that `package.json` points at via `types`/`exports`. If `declaration` was off at build time, or the manifest does not name the declarations, imports resolve to `any` even though the JavaScript runs."
```

```quiz
id: pub-pack-dry-run
question: "What does `npm pack --dry-run` tell you?"
options:
  - text: "The exact list of files that would be published, without creating a tarball or contacting the registry"
    correct: true
  - "Whether the package name is already taken on npm"
  - "The TypeScript errors in the package"
  - "How many people have downloaded the package"
explain: "`npm pack --dry-run` resolves the `files` allowlist and reports the tarball's contents locally. It is the pre-flight check that your `dist` (and its `.d.ts`) ships and your source does not — run it before every publish."
```

```mistakes
- **Forgetting `declaration: true`.** Without it `tsc` emits only `.js`, so the package has no `.d.ts` and consumers get `any`. The build looks fine; the types just never ship.
- **Omitting `files` and shipping the whole repo.** No `files` allowlist means `src`, tests, and configs land in the tarball. Set `files: ["dist"]` and confirm with `npm pack --dry-run`.
- **Ordering `exports` conditions wrong.** The `types` condition must come before `import`/`require`; conditions match top to bottom, and if `import` matches first the compiler never reads `types`. Put `types` first in every entry.
- **Pointing `types` at a `.ts` source file.** `types` and the `exports` `types` condition must name a `.d.ts` in the build output, not a file in `src`. Shipping `.ts` and pointing at it makes the consumer recompile your source under their settings.
- **Publishing without a dry run.** `npm publish` is irreversible for a given version. `npm pack --dry-run` first, read the file list, then publish.
```

```task
id: pub-package-with-types
title: Package a library with its types
goal: |
  Work in `~/lab/a-typed-sdk-client/library`. Create `src/index.ts` exporting `function greet(name: string): string`, a `tsconfig.json` with `declaration: true`, `outDir: "dist"`, `rootDir: "src"`, and `include: ["src"]`, and a `package.json` with `name`, `version`, `type: "module"`, `files: ["dist"]`, `types: "./dist/index.d.ts"`, and an `exports` map whose `.` entry has a `types` condition.

  Building must emit `dist/index.d.ts` that declares `greet`, and `npm pack --dry-run` must list `dist/index.d.ts` among the tarball contents.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/library/src
hints:
  - "`tsconfig.json` needs `\"declaration\": true`, `\"outDir\": \"dist\"`, `\"rootDir\": \"src\"`, `\"include\": [\"src\"]`."
  - "Build with `tsc -p tsconfig.json`; the declaration lands at `dist/index.d.ts`."
  - "In `package.json`, `files: [\"dist\"]` ships only the build, and the `exports` `.` entry points its `types` condition at `./dist/index.d.ts`."
checks:
  - name: the build emits a declaration that includes the export
    run: 'cd /home/learner/lab/a-typed-sdk-client/library && tsc -p tsconfig.json && test -f dist/index.d.ts && grep -q greet dist/index.d.ts && echo emitted'
    expect: emitted
  - name: npm pack ships the declaration file
    run: 'cd /home/learner/lab/a-typed-sdk-client/library && tsc -p tsconfig.json && npm pack --dry-run 2>&1 | grep -q "dist/index.d.ts" && echo packed'
    expect: packed
solution: |
  cd ~/lab/a-typed-sdk-client/library
  cat > src/index.ts <<'EOF'
  export function greet(name: string): string {
    return "Hello, " + name
  }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "target": "es2022",
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "declaration": true,
      "outDir": "dist",
      "rootDir": "src",
      "strict": true
    },
    "include": ["src"]
  }
  EOF
  cat > package.json <<'EOF'
  {
    "name": "@acme/greeter",
    "version": "1.0.0",
    "type": "module",
    "files": ["dist"],
    "main": "./dist/index.js",
    "types": "./dist/index.d.ts",
    "exports": {
      ".": {
        "types": "./dist/index.d.ts",
        "import": "./dist/index.js"
      }
    }
  }
  EOF
  tsc -p tsconfig.json
  npm pack --dry-run
```
