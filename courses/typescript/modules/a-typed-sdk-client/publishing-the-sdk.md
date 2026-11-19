---
id: publishing-the-sdk
title: "Publishing the SDK"
summary: "The SDK works in the lab, but a package that others install is a different artifact. It ships compiled JavaScript and the `.d.ts` declaration files that give consumers the types that this module built, and `package.json` wires them up so that both the runtime and the compiler find the right entry. This lesson compiles the client with `tsc` emitting declarations and writes the `exports`, `main` and `types` fields that point at them. It inspects the exact tarball with `npm pack --dry-run`, and it proves that a consumer who imports the package by name catches a typo against the shipped types."
minutes: 28
objectives:
  - "Compile the SDK to JavaScript and emit `.d.ts` declarations with `tsc`"
  - "Point `main`, `types` and `exports` at the built entry and its declaration"
  - "Use `files` to ship `dist` and nothing else"
  - "Inspect the real contents of the tarball with `npm pack --dry-run`"
  - "Confirm that a consumer resolves the shipped types and catches a wrong field"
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
    note: "`npm pack --dry-run` lists exactly what would be published, without creating a tarball or touching the registry. Run it before every publish."
  - title: "TypeScript: the declaration option"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "`declaration: true` makes `tsc` emit a `.d.ts` next to each `.js`. Those files are what give consumers the types of the SDK."
---

## A package is not the source

Everything that this module built, the surface, the wrapper, the validation and the typed errors, runs in the lab as `.ts` files. A package that someone installs from a registry is a different thing. It ships JavaScript, because that is what runs. It also ships `.d.ts` declaration files, because they carry the types to the compiler of the consumer. [[declaration-files]] covers them. The `.ts` source stays in the repository. The package is the compiled output plus its declarations, described by a `package.json` that tells both Node and TypeScript where each entry is.

Get that description wrong, and the symptom is specific. The package imports and runs, but the consumer gets no types. Every call is `any`, and the whole point of a typed SDK is lost. So the last job is to package it so that the types arrive.

## Compile to JavaScript and declarations

`src/index.ts` is the SDK condensed to one entry file, and `tsconfig.json` is the build config that compiles it.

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

These commands print nothing. Three lines of the config do the work. `declaration: true` emits a `.d.ts` beside each `.js`. `outDir` and `rootDir` put the output in `dist`, with the same layout as `src`. Build it.

```console runnable
$ tsc -p tsconfig.json

$ ls dist
index.d.ts
index.js
```

`tsc` prints nothing, so the build succeeded, and `ls` shows two files. `index.js` is what runs. `index.d.ts` holds the types. It is generated from the source, not written by hand, so it cannot drift from the code.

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

Every exported type and signature is there, with the bodies stripped.

- `ApiError` keeps its `readonly status` field and its constructor signature, and the code that sets `this.name` is gone.
- `User` and `ClientOptions` are copied as they are, because a type has no body to strip.
- `createClient` had no written return type in the source. `tsc` inferred it and wrote it out in full, so a consumer sees `getUser(id: string): Promise<User>` exactly.

## Point `package.json` at the output

Now the manifest. Three fields route consumers to the build, and one controls what ships.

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

This prints nothing. Read the fields in order.

- `files: ["dist"]` is the allowlist. Only `dist` is packed, so `src`, `tsconfig.json` and anything else stay out of the tarball. npm always adds `package.json` itself.
- `main` is the older entry field. Node versions and tools that predate `exports` read it, and current Node ignores it when `exports` is present.
- `types` is the matching older field for TypeScript, read under the older `moduleResolution` settings that ignore `exports`.
- `exports` is the modern map that supersedes both. Its `types` condition points the compiler at the `.d.ts`, and its `import` condition points the runtime at the `.js`.

TypeScript tries the conditions from top to bottom. Put `types` first, so that the declaration it reads is the one that you named.

`"type": "module"` also changes the build. Under `module: nodenext`, `tsc` takes the module format of each file from the nearest `package.json`. The first build ran before this file existed, so the nearest one was `~/lab/package.json`, which has no `type`, and `tsc` emitted CommonJS. Look at the output, rebuild and look again.

```console runnable
$ head -2 dist/index.js
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });

$ tsc -p tsconfig.json

$ head -1 dist/index.js
export class ApiError extends Error {
```

- `"use strict";` and `Object.defineProperty(exports, ...)` open a CommonJS file, which hangs its exports on the `exports` object.
- The rebuild prints nothing, and the file now starts with `export class`, an ES module that matches `"type": "module"`.

Shipping the first build would have been a real bug. Node treats every `.js` file in a `"type": "module"` package as an ES module, so loading the CommonJS build fails with `ReferenceError: exports is not defined in ES module scope`. The `.d.ts` is the same for both formats, so a check of the types alone never notices.

## Inspect the tarball before publishing

Never publish blind. `npm pack --dry-run` reports the exact contents of the tarball that `npm publish` would upload, without creating it or touching the registry.

```console runnable
$ npm pack --dry-run
npm notice
npm notice 📦  @acme/blog-sdk@1.0.0
npm notice Tarball Contents
npm notice 349B dist/index.d.ts
npm notice 641B dist/index.js
npm notice 262B package.json
npm notice Tarball Details
npm notice name: @acme/blog-sdk
npm notice version: 1.0.0
npm notice filename: acme-blog-sdk-1.0.0.tgz
npm notice package size: 661 B
npm notice unpacked size: 1.3 kB
npm notice shasum: cd3e091fdfff63515d72281c67279638c2cd0a6a
npm notice integrity: sha512-oodYKXtnmqcHD[...]tL0uHrlcl/R1w==
npm notice total files: 3
npm notice
acme-blog-sdk-1.0.0.tgz
```

npm writes the report as `npm notice` lines on stderr, and the last line on stdout.

- `📦  @acme/blog-sdk@1.0.0` is the name and the version from `package.json`.
- Under `Tarball Contents` are the three files and their sizes, the declaration, the JavaScript and the manifest. There is no `src` and no config, because `files` kept them out.
- `filename` is the name that a real `npm pack` would write, `acme-blog-sdk-1.0.0.tgz`. The scope `@acme/` becomes the prefix `acme-`.
- `package size` is the compressed size of the tarball, and `unpacked size` is the total of the files inside it.
- `shasum` and `integrity` are hashes of the tarball. npm shortens the `integrity` value with `[...]` in this report.
- `total files: 3` counts the files under `Tarball Contents`.
- `acme-blog-sdk-1.0.0.tgz` on stdout is the file name again, which a script can capture. With `--dry-run`, no file is written.

This is the check that catches the two classic mistakes, shipping your source by forgetting `files`, or shipping no `.d.ts` by forgetting `declaration: true`. If `index.d.ts` is not in this list, the package has no types. The real publish is `npm publish`, which [[publishing-a-package]] covers. This lesson stops at the dry run, because publishing to a registry is a one-way action.

## Prove that the types reach a consumer

The payoff is a consumer that imports the package and gets the types of the SDK. A file inside a package can import that package by its own name, and Node and TypeScript resolve the name through the `exports` of the package. That is the same path that an installed copy takes. Here a small app imports the SDK as `@acme/blog-sdk` and reads a field off the result.

```console runnable
$ mkdir -p consumer

$ cat > consumer/app.ts <<'EOF'
import { createClient } from "@acme/blog-sdk"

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

$ tsc -p consumer/tsconfig.json
consumer/app.ts(6,20): error TS2339: Property 'nmae' does not exist on type 'User'.
```

TypeScript looked up `@acme/blog-sdk`, found the `package.json` with that name, entered its `exports` and resolved the `.` entry to `dist/index.d.ts`. The deliberate typo `user.nmae` is the test. TS2339 points at line 6, column 20, the `nmae`, in code that uses a package and does not define it. The `User` type traveled from `src/index.ts` through the generated `dist/index.d.ts` and the `exports` map into the compile of the consumer. Every type in this SDK now takes that path to the people who install it. The surface designed in the first lesson is a typed contract all the way to its callers.

```quiz
id: pub-ships-dts
question: "A consumer installs the SDK, and every call comes back typed as `any`. The code runs fine. What is the most likely cause?"
options:
  - text: "The package shipped no `.d.ts` files, or `package.json` does not point at them, because without declarations the compiler falls back to `any`"
    correct: true
  - "The consumer uses the wrong version of Node, because Node decides the types of an import"
  - "The functions of the SDK are not exported, because an export is what gives a value its type"
  - "`strict` is off in the SDK, because the settings of the SDK carry over to the consumer"
explain: "Types reach a consumer only through `.d.ts` files that `package.json` points at through `types` or `exports`. If `declaration` was off at build time, or the manifest does not name the declarations, imports resolve to `any`, even though the JavaScript runs. A missing export would be a compile error, not `any`."
```

```quiz
id: pub-pack-dry-run
question: "What does `npm pack --dry-run` tell you?"
options:
  - text: "The exact list of files that would be published, because it applies the `files` allowlist without creating a tarball or contacting the registry"
    correct: true
  - "Whether the name of the package is already taken on npm, because it asks the registry first"
  - "The TypeScript errors in the package, because it runs `tsc` before packing"
  - "How many people downloaded the package, because it reads the statistics of the registry"
explain: "`npm pack --dry-run` applies the `files` allowlist and reports the contents of the tarball locally. It is the check before a publish that your `dist` and its `.d.ts` ship and that your source does not. Run it before every publish."
```

```mistakes
- **Forgetting `declaration: true`.** Without it, `tsc` emits only `.js`, so the package has no `.d.ts`, and a consumer who imports it gets TS7016, "Could not find a declaration file for module", with an implicit `any`. The build looks fine, and the types never ship.
- **Building before `package.json` sets `type`.** Under `module: nodenext`, the nearest `package.json` decides between ES modules and CommonJS. A build from before `"type": "module"` was written ships CommonJS in a package that says it is ESM, and loading it fails with `exports is not defined in ES module scope`. Write the manifest first, or rebuild after you change it.
- **Omitting `files` and shipping the whole repository.** With no `files` allowlist, `src`, the tests and the configs land in the tarball. Set `files: ["dist"]`, and confirm with `npm pack --dry-run`.
- **Putting the `types` condition after `import`.** TypeScript tries the conditions from top to bottom. With `import` first, it looks for a `.d.ts` beside the `.js` and reads the `types` condition only when there is none. A stale declaration left beside the `.js` then wins over the one that you named. Put `types` first in every entry.
- **Pointing `types` at a `.ts` source file.** The `types` field and the `types` condition must name a `.d.ts` in the build output, not a file in `src`. Shipping `.ts` and pointing at it makes the consumer compile your source under their own settings.
- **Publishing without a dry run.** A published version number can never be used again, even after an unpublish. Run `npm pack --dry-run` first, read the file list and only then publish.
```

## Practice

```task
id: pub-package-with-types
title: Package a library with its types
goal: |
  Work in `~/lab/a-typed-sdk-client/library`. Write three files.

  - `src/index.ts`, which exports `function greet(name: string): string`.
  - `tsconfig.json`, with `declaration: true`, `outDir: "dist"`,
    `rootDir: "src"` and `include: ["src"]`.
  - `package.json`, with `name`, `version`, `type: "module"`,
    `files: ["dist"]`, `types: "./dist/index.d.ts"` and an `exports` map
    whose `.` entry has a `types` condition.

  The first check builds with `tsc -p tsconfig.json` and prints `emitted`
  when `dist/index.d.ts` exists and declares `greet`. The second builds
  again and prints `packed` when `npm pack --dry-run` lists
  `dist/index.d.ts` among the contents of the tarball.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/library/src
hints:
  - "`tsconfig.json` needs `\"declaration\": true`, `\"outDir\": \"dist\"`, `\"rootDir\": \"src\"` and `\"include\": [\"src\"]`."
  - "Build with `tsc -p tsconfig.json`. The declaration lands at `dist/index.d.ts`."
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
