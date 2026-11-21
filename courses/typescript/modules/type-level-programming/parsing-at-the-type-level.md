---
id: parsing-at-the-type-level
title: "Parsing at the type level"
summary: "A string literal type carries real information. `\"/users/:id\"` says that there is a parameter called `id`, and the type system can extract it. By combining template literal pattern matching with `infer` and recursion, you can parse a string type into a structured type, such as a tuple of the parts of a delimited string or an object of the parameters in a route pattern. This lesson builds a recursive `Split`, then a `RouteParams` parser that reads the `:name` segments out of a path and produces an object type with one `string` property for each parameter. A missing parameter then becomes a compile error where the object is written."
minutes: 27
objectives:
  - "Match a substring out of a string literal type with `` `${infer Head}${infer Tail}` ``"
  - "Split a delimited string type into a tuple with recursion"
  - "Parse a route pattern into an object type of its `:name` parameters"
  - "Read a parsed structured type back with the error probe"
  - "See how parsing a literal type turns a convention kept in strings into a checked API"
sources:
  - title: "TypeScript Handbook: Template Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html
  - title: "TypeScript Handbook: Conditional Types (Inferring Within Conditional Types)"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
resources:
  - title: "TypeScript 4.1 Release Notes: Template Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html#template-literal-types
    kind: reference
    note: "Template literal types arrived in TypeScript 4.1. The notes show them building strings from unions and inferring the key `\"firstName\"` from the string `\"firstNameChanged\"`, the idea that `${infer ...}` patterns build on."
  - title: "TypeScript 4.5 Release Notes: Tail-Recursion Elimination on Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-5.html#tail-recursion-elimination-on-conditional-types
    kind: reference
    note: "Its `TrimLeft` and `GetChars` examples parse a string type with `${infer Rest}` and recursion, the technique that this lesson uses. They also show why a parser that passes an accumulator along can handle longer strings. [[recursive-and-variadic-types]] covers the recursive shape."
---

## A string type carries structure

A string literal type is not an opaque blob. `"a,b,c,d"` has commas in known places, and `"/users/:id"` has a parameter marked with a colon. If the type system can see that structure, it can turn the string into something more useful, such as a tuple of the parts or an object that describes the parameters. The tool is the template literal pattern `` `${infer Head}${infer Tail}` ``, which matches a string type and captures pieces of it. [[template-literal-types]] introduced it.

Start with `Split`, which breaks a string type on a delimiter into a tuple of its parts. It is a recursive conditional type that matches the part before the first delimiter and recurses on the rest:

```console runnable
$ mkdir -p ~/lab/type-level-programming

$ cd ~/lab/type-level-programming

$ cat > split.ts <<'EOF'
type Split<S extends string, D extends string> =
  S extends `${infer Head}${D}${infer Tail}`
    ? [Head, ...Split<Tail, D>]
    : [S]

type Parts = Split<"a,b,c,d", ",">
const p: Parts = ["a", "b", "c", "d"]
console.log(p.join("|"))
EOF

$ tsc --noEmit split.ts

$ node split.ts
a|b|c|d
```

`tsc` prints nothing, and `node` prints the parts joined with `|`. Read the recursion. `Split<"a,b,c,d", ",">` matches `` `${infer Head},${infer Tail}` `` with `Head = "a"` and `Tail = "b,c,d"`, so it produces `["a", ...Split<"b,c,d", ",">]`. `Head` ends at the first comma, because an `infer` placeholder followed by fixed text stops at the first occurrence of that text. The type recurses to `["a", "b", ...Split<"c,d", ",">]`, and so on, until `Split<"d", ",">` no longer matches a comma and reaches the base case `[S]`, which is `["d"]`. The pieces assemble into `["a", "b", "c", "d"]`.

## Reading the parsed tuple back

The output `a|b|c|d` shows that the value is a four-element array, but it does not prove that the type is the exact tuple `["a", "b", "c", "d"]` and not a loose `string[]`. The error probe settles it. Assign a value of the wrong shape and read the expected type:

```console runnable
$ cat > reveal.ts <<'EOF'
type Split<S extends string, D extends string> =
  S extends `${infer Head}${D}${infer Tail}` ? [Head, ...Split<Tail, D>] : [S]

type Parts = Split<"a,b,c,d", ",">
const p: Parts = 0
EOF

$ tsc --noEmit reveal.ts
reveal.ts(5,7): error TS2322: Type 'number' is not assignable to type '["a", "b", "c", "d"]'.
```

The position `(5,7)` points at `p`, and the expected type is `["a", "b", "c", "d"]`, a tuple with each literal fixed to its position, parsed from the string `"a,b,c,d"`. The parser did more than count the parts, because it knows the exact value of each one.

```quiz
id: ptl-split-base
question: "In `Split<S, D>`, when does the base case, the `: [S]` branch, apply?"
options:
  - text: "When `S` no longer contains the delimiter, because the pattern cannot match, so the whole remaining string becomes the last element"
    correct: true
  - "When `S` is the empty string, because an empty string has nothing left to split"
  - "When the recursion has run `D` times, because `D` counts the parts"
  - "Never, because the recursion stops only at `TS2589`"
explain: "Once no delimiter remains, `` `${infer Head}${D}${infer Tail}` `` cannot match, the conditional takes `: [S]`, and the final segment becomes the last tuple element. That branch is what stops the recursion."
```

## Parsing a route into its parameters

Splitting is the primitive, and a route parser is something you might ship. A web route is written as a pattern such as `"/users/:id/posts/:postId"`, where each `:name` is a parameter. A parser can read those out and produce the object type `{ id: string; postId: string }`, so that the route string itself types the rest of the program. Two template patterns do it, one for a parameter with more path after it and one for a parameter at the end.

```console runnable
$ cat > route.ts <<'EOF'
type RouteParams<Path extends string> =
  Path extends `${string}:${infer Param}/${infer Rest}`
    ? { [K in Param]: string } & RouteParams<`/${Rest}`>
    : Path extends `${string}:${infer Param}`
      ? { [K in Param]: string }
      : {}

type P = RouteParams<"/users/:id/posts/:postId">
const params: P = { id: "u1", postId: "p9" }
console.log(params.id, params.postId)
EOF

$ tsc --noEmit route.ts

$ node route.ts
u1 p9
```

Trace it. The first pattern `` `${string}:${infer Param}/${infer Rest}` `` skips to the first colon, captures `Param = "id"` and captures everything after the next slash as `Rest = "posts/:postId"`. It produces `{ id: string }` and recurses on `` `/${Rest}` ``, which is `"/posts/:postId"`. That path has no slash after its parameter, so the first pattern fails, and the second pattern captures `Param = "postId"` and returns `{ postId: string }`. The result is the intersection `{ id: string } & { postId: string }`, so both keys are required. The object above supplies both, so `tsc` prints nothing, and `node` prints the two values.

With one key left out, the parsed type rejects the object:

```console runnable
$ cat > missing.ts <<'EOF'
type RouteParams<Path extends string> =
  Path extends `${string}:${infer Param}/${infer Rest}`
    ? { [K in Param]: string } & RouteParams<`/${Rest}`>
    : Path extends `${string}:${infer Param}`
      ? { [K in Param]: string }
      : {}

type P = RouteParams<"/users/:id/posts/:postId">
const params: P = { id: "u1" }
EOF

$ tsc --noEmit missing.ts
missing.ts(9,7): error TS2322: Type '{ id: string; }' is not assignable to type '{ id: string; } & { postId: string; }'.
  Property 'postId' is missing in type '{ id: string; }' but required in type '{ postId: string; }'.
```

The error at `(9,7)` points at `params` and names the type that the parser derived. The route string `"/users/:id/posts/:postId"` became the type `{ id: string } & { postId: string }`, and the second line of the message says that `postId` is missing. Change the route and the required object changes with it, with no hand-written type to keep in sync. That is what parsing a literal type buys you, because a convention kept in strings becomes a checked one.

```quiz
id: ptl-route
question: "What does `RouteParams<\"/items/:sku\">` produce?"
options:
  - text: "`{ sku: string }`, because the parser emits one `string` property for each `:name` parameter in the path"
    correct: true
  - "`[\"items\", \"sku\"]`, because the parser splits the path into its segments"
  - "`\"/items/:sku\"`, because a path with one parameter passes through unchanged"
  - "`string`, because the type system cannot see inside a literal"
explain: "The parser matches each `:name` segment, emits `{ name: string }` and intersects the results. A single parameter `:sku` gives `{ sku: string }`, so the shape of the object comes from the shape of the path string."
```

```mistakes
- **Forgetting the base case, or writing one that never matches.** A recursive parser with no branch that ends the recursion recurses until `TS2589`. `Split` stops when no delimiter remains, and `RouteParams` stops when no further `:name` matches. Make sure that some input shape falls through to the branch that does not recurse.
- **Guessing where an `infer` placeholder ends.** A placeholder followed by fixed text ends at the first occurrence of that text, so `` `${infer Head},${infer Tail}` `` on `"a,b,c"` gives `Head = "a"` and `Tail = "b,c"`. When a string can be split in several ways, check the real result with the probe instead of guessing.
- **Parsing a `string` instead of a string literal.** `RouteParams<string>` cannot see any structure, so neither pattern matches, and you get the empty `{}`, which accepts almost any value. Parsing works only on literal types and unions of them, so keep the input narrow, often with `as const`.
- **Building a parser more elaborate than the problem.** A full type-level grammar is possible and almost always a mistake. Parse the one convention that you have, such as a delimiter or a route shape, not a general language.
```

## Practice

```task
id: ptl-split
title: Split a path into its segments
goal: |
  Work in `~/lab/type-level-programming`. Write `segs.ts` with a recursive `Split<S extends string, D extends string>` that matches `` `${infer Head}${D}${infer Tail}` ``, returns `[Head, ...Split<Tail, D>]` and falls back to `[S]`. Then add `type Segs = Split<"usr/bin/node", "/">` and `const s: Segs = ["usr", "bin", "node"]`, and print `s.length`. If `Split` is wrong, the tuple annotation rejects the three-element array.

  `segs.ts` must type-check under `strict`. The check looks for `Split<Tail, D>`, and the output of `node segs.ts` must be exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'The delimiter here is `"/"`.'
  - '`Split<"usr/bin/node", "/">` is the tuple `["usr", "bin", "node"]`.'
  - 'Print `s.length`.'
checks:
  - name: The file type-checks under strict
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict segs.ts && echo clean
    expect: clean
  - name: Split recurses on the tail
    run: cd /home/learner/lab/type-level-programming && grep -q 'Split<Tail, D>' segs.ts && echo ok
    expect: ok
  - name: It prints the segment count
    run: cd /home/learner/lab/type-level-programming && node segs.ts
    expect: "3"
solution: |
  cd ~/lab/type-level-programming
  cat > segs.ts <<'EOF'
  type Split<S extends string, D extends string> =
    S extends `${infer Head}${D}${infer Tail}` ? [Head, ...Split<Tail, D>] : [S]

  type Segs = Split<"usr/bin/node", "/">
  const s: Segs = ["usr", "bin", "node"]
  console.log(s.length)
  EOF
  tsc --noEmit --strict segs.ts
  node segs.ts
```

```task
id: ptl-route-params
title: Derive a params object from a route
goal: |
  Work in `~/lab/type-level-programming`. Write `params.ts` with the `RouteParams` parser from the lesson, with both template patterns and the intersection. Then add `type P = RouteParams<"/org/:orgId/repo/:repoId">` and `const p: P = { orgId: "a", repoId: "b" }`, and print the two values joined with a slash. The parser makes both keys required, so leaving either one out fails to type-check.

  `params.ts` must type-check under `strict`. The check looks for `& RouteParams`, and the output of `node params.ts` must be exactly:

  ```
  a/b
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Use both branches, `:${infer Param}/${infer Rest}` for a parameter with more path after it and `:${infer Param}` for one at the end.'
  - 'Intersect the object for one parameter with the recursive call, as in `` { [K in Param]: string } & RouteParams<`/${Rest}`> ``.'
  - 'Print `` `${p.orgId}/${p.repoId}` ``.'
checks:
  - name: The file type-checks under strict
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict params.ts && echo clean
    expect: clean
  - name: It parses parameters into an object and intersects recursively
    run: cd /home/learner/lab/type-level-programming && grep -q '& RouteParams' params.ts && echo ok
    expect: ok
  - name: It prints both parameters
    run: cd /home/learner/lab/type-level-programming && node params.ts
    expect: a/b
solution: |
  cd ~/lab/type-level-programming
  cat > params.ts <<'EOF'
  type RouteParams<Path extends string> =
    Path extends `${string}:${infer Param}/${infer Rest}`
      ? { [K in Param]: string } & RouteParams<`/${Rest}`>
      : Path extends `${string}:${infer Param}`
        ? { [K in Param]: string }
        : {}

  type P = RouteParams<"/org/:orgId/repo/:repoId">
  const p: P = { orgId: "a", repoId: "b" }
  console.log(`${p.orgId}/${p.repoId}`)
  EOF
  tsc --noEmit --strict params.ts
  node params.ts
```
