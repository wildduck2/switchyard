---
id: files-and-paths
title: "Files and paths"
summary: "Reading and writing files in Node uses two built-in modules, `node:fs/promises` for the file operations that return promises and `node:path` for building paths and taking them apart. The types carry one important detail. `readFile` returns a `Buffer` of raw bytes unless you pass an encoding, and then it returns a `string`. This lesson writes and reads a file both ways, lets the compiler catch the mix-up between a Buffer and a string and uses `path.join`, `basename`, `extname` and `dirname` to work with paths without joining slashes by hand."
minutes: 25
objectives:
  - "Write and read a file with `writeFile` and `readFile` from `node:fs/promises`"
  - "Explain why `readFile` returns a `Buffer` without an encoding and a `string` with one"
  - "Build and decompose paths with `path.join`, `basename`, `extname` and `dirname`"
  - "Use `.mts`, so that top-level `await` type-checks and runs as an ES module"
  - "Keep path handling portable instead of concatenating slashes by hand"
sources:
  - title: "Node.js: File System Promises API"
    url: https://nodejs.org/api/fs.html#promises-api
  - title: "Node.js: Path"
    url: https://nodejs.org/api/path.html
  - title: "Node.js: Reading Files with Node.js"
    url: https://nodejs.org/en/learn/manipulating-files/reading-files-with-nodejs
resources:
  - title: "Node.js: Buffer"
    url: https://nodejs.org/api/buffer.html
    kind: reference
    note: "The type of raw bytes that `readFile` returns when you give it no encoding. The next lesson works with it directly."
  - title: "TypeScript Handbook: Function Overloads"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-overloads
    kind: docs
    note: "How a single function can have several call signatures. That is why `readFile` returns a `Buffer` or a `string`, depending on its arguments."
---

## Writing and reading a file

The modern file API is `node:fs/promises`. Every operation returns a promise, so you `await` it, and writing a file and reading it back takes two calls. The file uses top-level `await`, so give it the `.mts` extension. That makes it an ES module with no doubt, and an ES module allows top-level `await`:

```console runnable
$ mkdir -p ~/lab/typing-node/files

$ cd ~/lab/typing-node/files

$ npm install --save-dev @types/node
```

As in the earlier lessons, npm installs `@types/node` into `~/lab`, or reports that it is `up to date` when an earlier lesson already installed it.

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

Two reads of the same file gave two different things. `readFile(file, "utf8")` returned a `string`, the decoded text, so `typeof` prints `string`. `readFile(file)` with no encoding returned a `Buffer` of raw bytes, which `Buffer.isBuffer` confirms. Its length is `16`, the fifteen characters of `hello from node` plus the newline. That is not a quirk of this run. It comes from the two call signatures of the function, and the types know the difference.

## The compiler knows which overload you called

`readFile` is an *overloaded* function. Pass an encoding, and its return type is `Promise<string>`. Leave it out, and the return type is `Promise<Buffer>`. So reading bytes but expecting text is a compile error, not a surprise at runtime:

```console runnable
$ cat > wrong.mts <<'EOF'
import { readFile } from "node:fs/promises"
const text: string = await readFile("note.txt")
console.log(text)
EOF

$ tsc --noEmit --types node --module nodenext wrong.mts
wrong.mts(2,7): error TS2322: Type 'NonSharedBuffer' is not assignable to type 'string'.
```

The error at (2,7) points at `text`, the variable that receives the result. `readFile("note.txt")` with no encoding returns a Buffer, and `NonSharedBuffer` is its precise type, so `TS2322` reports that a Buffer is not a string. The fix is to say what you want. Add `"utf8"` for text, or keep the Buffer and decode it later with `.toString()`. The types turn a forgotten encoding from a runtime bug into an error in your editor.

```quiz
id: fp-readfile-overload
question: "What does `await readFile(\"data.json\")` return, with no second argument?"
options:
  - text: "A `Buffer` of raw bytes, because only an encoding such as `\"utf8\"` gives a `string`"
    correct: true
  - "A `string`, because Node decodes files as UTF-8 by default"
  - "A parsed object, because the file name ends in `.json`"
  - "`any`, because the type depends on the file contents"
explain: "`readFile` is overloaded. With no encoding, it returns `Promise<Buffer>`, and with an encoding such as `\"utf8\"`, it returns `Promise<string>`. The compiler tracks which overload you called and types the result to match."
```

## path builds paths correctly

Do not build a path by joining strings with `/`. Separators differ across platforms, and doubled or missing slashes cause real bugs. The `node:path` module gets it right:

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

Each function has one job. `join` puts the segments together with the right separator and removes redundant parts, so it prints `src/lib/index.ts`. `basename` takes the final segment, which is `app.ts`. `dirname` takes everything before it, which is `/home/learner/lab`. `extname` returns the extension with its dot, which is `.ts`. There is also `resolve`, which turns a relative path into an absolute one against the current directory. All of them are typed to take and return strings, so they fit the rest of your code without surprises and keep your path logic correct on any platform.

```quiz
id: fp-path-join
question: "Why use `path.join(\"src\", \"lib\", \"index.ts\")` instead of `\"src\" + \"/\" + \"lib\" + \"/index.ts\"`?"
options:
  - text: "Correctness, because `path.join` uses the right separator and never doubles or drops a slash"
    correct: true
  - "Speed, because `path.join` is faster at runtime"
  - "Syntax, because string concatenation does not work with `const`"
  - "Safety, because `path.join` returns a `Buffer`"
explain: "`path.join` uses the platform separator and normalizes the segments, which avoids the doubled or missing slashes that joining strings by hand produces. It returns a plain string, typed as such."
```

```mistakes
- **Expecting `readFile(path)` to return text.** With no encoding, it returns a `Buffer`. Pass `"utf8"` for a string, or decode the Buffer yourself.
- **Using top-level `await` in a plain `.ts` file.** With `--module nodenext` and no `type` field, the compiler treats the file as CommonJS and rejects the `await` with `TS1309`. Use `.mts`, or set `"type": "module"`.
- **Concatenating paths with `/`.** Use `path.join` or `path.resolve`. Paths built by hand break across platforms and on edge cases such as trailing slashes.
- **Forgetting that `extname` includes the dot.** `extname("app.ts")` is `".ts"`, not `"ts"`. Compare against `".ts"`, or slice the dot off.
```

## Practice

```task
id: fp-copy-upper
title: Read, transform, write
goal: |
  Work in `~/lab/typing-node/files-practice`. Write `shout.mts` with `node:fs/promises`. It writes `hello\n` to `in.txt`, reads it back as text with the `"utf8"` encoding, converts it to upper case, writes the result to `out.txt` and prints the trimmed value.

  One check runs `tsc --noEmit --types node --module nodenext shout.mts`, which must report no errors. Another runs `node shout.mts`, which must print exactly:

  ```
  HELLO
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/files-practice
  cd /home/learner/lab/typing-node/files-practice
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - 'Give the file the `.mts` extension, so that top-level `await` works.'
  - 'Read with `readFile(path, "utf8")` to get a string, and then call `.toUpperCase()`.'
  - 'Print the trimmed text in upper case.'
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
  Work in `~/lab/typing-node/files-practice`. Write `parts.mts` that uses `node:path` to print the directory, base name and extension of the path `/home/learner/lab/report.md`, each on its own line.

  One check runs `node parts.mts`, which must print exactly:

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
