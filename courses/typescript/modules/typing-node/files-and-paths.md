---
id: files-and-paths
title: "Files and paths"
summary: "Reading and writing files in Node means two built-in modules — `node:fs/promises` for the promise-based file operations and `node:path` for building and taking apart paths — and the types carry one important detail: `readFile` returns a `Buffer` of raw bytes unless you pass an encoding, in which case it returns a `string`. This lesson writes and reads a file both ways, lets the compiler catch the Buffer-versus-string mistake, and uses `path.join`, `basename`, `extname` and `dirname` to manipulate paths without hand-splicing slashes."
minutes: 25
objectives:
  - "Write and read a file with `writeFile` and `readFile` from `node:fs/promises`"
  - "Explain why `readFile` returns a `Buffer` without an encoding and a `string` with one"
  - "Build and decompose paths with `path.join`, `basename`, `extname` and `dirname`"
  - "Use `.mts` so top-level `await` type-checks and runs as an ES module"
  - "Keep path handling portable instead of concatenating slashes by hand"
sources:
  - title: "Node.js: File system promises API"
    url: https://nodejs.org/api/fs.html#promises-api
  - title: "Node.js: Path"
    url: https://nodejs.org/api/path.html
  - title: "Node.js: Reading files with Node.js"
    url: https://nodejs.org/en/learn/manipulating-files/reading-files-with-nodejs
resources:
  - title: "Node.js: Buffer"
    url: https://nodejs.org/api/buffer.html
    kind: reference
    note: "The raw-bytes type `readFile` hands back when you give it no encoding. The next lesson works with it directly."
  - title: "TypeScript handbook: Function overloads"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-overloads
    kind: docs
    note: "How a single function can have several call signatures — the mechanism behind `readFile` returning a `Buffer` or a `string` depending on its arguments."
---

## Writing and reading a file

The modern file API is `node:fs/promises`: every operation returns a promise, so you `await` it. Writing and reading back is two calls. Because this uses top-level `await`, give the file the `.mts` extension — that makes it an ES module unambiguously, where top-level `await` is allowed and the Node types resolve cleanly:

```console runnable
$ mkdir -p ~/lab/typing-node/files

$ cd ~/lab/typing-node/files

$ npm install --save-dev @types/node
```

```console runnable
$ cat > io.mts <<'EOF'
import { writeFile, readFile } from "node:fs/promises"
import { join } from "node:path"

const file = join(".", "note.txt")
await writeFile(file, "hello from node\n")

const text = await readFile(file, "utf8")
console.log("as text:", text.trim())
console.log("text type:", typeof text)

const bytes = await readFile(file)
console.log("as buffer, isBuffer:", Buffer.isBuffer(bytes))
console.log("byte length:", bytes.length)
EOF

$ node io.mts
as text: hello from node
text type: string
as buffer, isBuffer: true
byte length: 16
```

Two reads of the same file gave two different things. `readFile(file, "utf8")` returned a **string** — the text, decoded. `readFile(file)` with no encoding returned a **Buffer** — the raw bytes, which `Buffer.isBuffer` confirms. That is not a quirk of this run; it is the function's two call signatures, and the types know the difference.

## The compiler knows which overload you called

`readFile` is an *overloaded* function: pass an encoding and its return type is `Promise<string>`; omit it and the return type is `Promise<Buffer>`. So the mistake of reading bytes but expecting text is a compile error, not a runtime surprise:

```console runnable
$ cat > wrong.mts <<'EOF'
import { readFile } from "node:fs/promises"
const text: string = await readFile("note.txt")
console.log(text)
EOF

$ tsc --noEmit --types node --module nodenext wrong.mts
wrong.mts(2,7): error TS2322: Type 'NonSharedBuffer' is not assignable to type 'string'.
```

`TS2322` catches it: `readFile("note.txt")` with no encoding returns a Buffer (`NonSharedBuffer` is the precise type), and a Buffer is not a string. The fix is to say what you want — add `"utf8"` for text, or keep the Buffer and decode it later with `.toString()`. The types turn "did I remember the encoding?" from a runtime bug into a red squiggle.

```quiz
id: fp-readfile-overload
question: "What does `await readFile(\"data.json\")` return, with no second argument?"
options:
  - text: "A `Buffer` of raw bytes — you get a `string` only by passing an encoding like `\"utf8\"`"
    correct: true
  - "A `string`, always — Node decodes files as UTF-8 by default"
  - "A parsed object"
  - "`any` — the type depends on the file contents"
explain: "`readFile` is overloaded. With no encoding it returns `Promise<Buffer>`; with an encoding such as `\"utf8\"` it returns `Promise<string>`. The compiler tracks which overload you called and types the result accordingly."
```

## path builds paths correctly

Never build a path by gluing strings with `/`. Separators differ across platforms, and doubled or missing slashes cause real bugs. The `node:path` module does it right:

```console runnable
$ cat > paths.mts <<'EOF'
import { join, basename, extname, dirname } from "node:path"
console.log("join:", join("src", "lib", "index.ts"))
console.log("basename:", basename("/home/learner/lab/app.ts"))
console.log("extname:", extname("app.ts"))
console.log("dirname:", dirname("/home/learner/lab/app.ts"))
EOF

$ node paths.mts
join: src/lib/index.ts
basename: app.ts
extname: .ts
dirname: /home/learner/lab
```

Each function has one clear job. `join` assembles segments with the right separator and collapses redundancy. `basename` takes the final segment, `dirname` takes everything before it, and `extname` returns the extension with its dot. There is also `resolve`, which turns a relative path into an absolute one against the current directory. All of them are typed to take and return strings, so they compose with the rest of your code without surprises — and they keep your path logic correct on any platform.

```quiz
id: fp-path-join
question: "Why use `path.join(\"src\", \"lib\", \"index.ts\")` instead of `\"src\" + \"/\" + \"lib\" + \"/index.ts\"`?"
options:
  - text: "`path.join` inserts the correct separator and normalises the result, so the path is right on any platform and never doubles or drops a slash"
    correct: true
  - "`path.join` is faster at runtime"
  - "String concatenation does not work with `const`"
  - "`path.join` returns a `Buffer`, which is safer"
explain: "`path.join` uses the platform separator and normalises the segments, avoiding the doubled or missing slashes that hand-concatenation produces. It returns a plain string, typed as such."
```

```mistakes
- **Expecting `readFile(path)` to return text.** With no encoding it returns a `Buffer`. Pass `\"utf8\"` for a string, or decode the Buffer yourself.
- **Using top-level `await` in a plain `.ts` file.** The compiler treats it as CommonJS and rejects it (`TS1309`). Use `.mts`, or set `\"type\": \"module\"`.
- **Concatenating paths with `/`.** Use `path.join`/`path.resolve`. Hand-built paths break across platforms and on edge cases like trailing slashes.
- **Forgetting `extname` includes the dot.** `extname(\"app.ts\")` is `\".ts\"`, not `\"ts\"`. Compare against `\".ts\"` or slice the dot off.
```

## Practice

```task
id: fp-copy-upper
title: Read, transform, write
goal: |
  Work in `~/lab/typing-node/files-practice`. Write `shout.mts` that writes `hello\n` to `in.txt`, reads it back **as text**, upper-cases it, writes the result to `out.txt`, and prints the upper-cased value (trimmed):

  ```
  HELLO
  ```

  Use `node:fs/promises` and read with the `"utf8"` encoding so you get a string.
setup: |
  mkdir -p /home/learner/lab/typing-node/files-practice
  cd /home/learner/lab/typing-node/files-practice
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - 'Give the file the `.mts` extension so top-level `await` works.'
  - 'Read with `readFile(path, "utf8")` to get a string, then `.toUpperCase()`.'
  - 'Print the trimmed, upper-cased text.'
checks:
  - name: It type-checks against the Node types
    run: cd /home/learner/lab/typing-node/files-practice && tsc --noEmit --types node --module nodenext shout.mts && echo ok
    expect: ok
  - name: It prints the upper-cased text
    run: cd /home/learner/lab/typing-node/files-practice && node shout.mts
    expect: 'HELLO'
solution: |
  cd ~/lab/typing-node/files-practice
  npm install --save-dev @types/node
  cat > shout.mts <<'EOF'
  import { writeFile, readFile } from "node:fs/promises"
  await writeFile("in.txt", "hello\n")
  const text = await readFile("in.txt", "utf8")
  const loud = text.trim().toUpperCase()
  await writeFile("out.txt", loud + "\n")
  console.log(loud)
  EOF
  tsc --noEmit --types node --module nodenext shout.mts && echo ok
  node shout.mts
```

```task
id: fp-split-path
title: Take a path apart
goal: |
  Still in `~/lab/typing-node/files-practice`, write `parts.mts` that takes the path `/home/learner/lab/report.md` and prints its directory, base name and extension, each on its own line, using `node:path`:

  ```
  dir: /home/learner/lab
  base: report.md
  ext: .md
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/files-practice
hints:
  - 'Import `dirname`, `basename` and `extname` from `node:path`.'
  - 'Print `dir:`, `base:` and `ext:` followed by each result.'
  - '`extname` includes the leading dot.'
checks:
  - name: It decomposes the path
    run: cd /home/learner/lab/typing-node/files-practice && node parts.mts
    expect: |
      dir: /home/learner/lab
      base: report.md
      ext: .md
solution: |
  cd ~/lab/typing-node/files-practice
  cat > parts.mts <<'EOF'
  import { dirname, basename, extname } from "node:path"
  const p = "/home/learner/lab/report.md"
  console.log("dir:", dirname(p))
  console.log("base:", basename(p))
  console.log("ext:", extname(p))
  EOF
  node parts.mts
```
