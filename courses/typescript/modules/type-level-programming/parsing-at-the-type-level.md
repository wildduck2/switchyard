---
id: parsing-at-the-type-level
title: "Parsing at the type level"
summary: "A string literal type carries real information — `\"/users/:id\"` tells you there is a parameter called `id` — and the type system can extract it. By combining template literal pattern matching with `infer` and recursion, you can parse a string type into a structured type: split a delimited string into a tuple, or turn a route pattern into an object of its parameters. This lesson builds a recursive `Split`, then a `RouteParams` parser that reads `:name` segments out of a path and produces an object type with one `string` property per parameter — so a typo in the path becomes a compile error at the call site."
minutes: 27
objectives:
  - "Match a substring out of a string literal type with `` `${infer Head}${infer Tail}` ``"
  - "Split a delimited string type into a tuple with recursion"
  - "Parse a route pattern into an object type of its `:name` parameters"
  - "Read a parsed structured type back with the error probe"
  - "See how parsing a literal type turns a stringly-typed API into a checked one"
sources:
  - title: "TypeScript Handbook: Template Literal Types - Inference"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html
  - title: "TypeScript Handbook: Conditional Types - Inferring Within Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
resources:
  - title: "TypeScript 4.1 release notes: Template Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html#template-literal-types
    kind: reference
    note: "The release that made `` `${infer A}${infer B}` `` pattern matching on string literal types possible. Parsing a literal type depends entirely on this inference."
  - title: "TypeScript Handbook: Recursive Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
    kind: docs
    note: "The parser recurses over the remainder of the string one segment at a time; this is the same recursive conditional shape built up in [[recursive-and-variadic-types]]."
---

## A string type carries structure

A string literal type is not an opaque blob. `"a,b,c,d"` has commas in known places; `"/users/:id"` has a parameter marked with a colon. If the type system can *see* that structure, it can turn the string into something more useful — a tuple of the parts, or an object describing the parameters. The tool is the template literal pattern `` `${infer Head}${infer Tail}` ``, which matches a string type and captures pieces of it, exactly as [[template-literal-types]] introduced.

Start with the workhorse: `Split`, which breaks a string type on a delimiter into a tuple of its parts. It is a recursive conditional type — match the part before the first delimiter, recurse on the rest:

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

Read the recursion. `Split<"a,b,c,d", ",">` matches `` `${infer Head},${infer Tail}` `` with `Head = "a"` and `Tail = "b,c,d"`, so it produces `["a", ...Split<"b,c,d", ",">]`. That recurses to `["a", "b", ...Split<"c,d", ",">]`, and so on, until `Split<"d", ",">` no longer matches a comma and hits the base case `[S]` — `["d"]`. The pieces assemble into `["a", "b", "c", "d"]`.

## Reading the parsed tuple back

The runtime `a|b|c|d` tells you the *value* is a four-element array, but it does not prove the *type* is the precise tuple `["a", "b", "c", "d"]` rather than a loose `string[]`. The error probe settles it — assign a value of the wrong shape and read the expected type:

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

The expected type is `["a", "b", "c", "d"]` — a tuple with each literal pinned to its position, parsed entirely from the string `"a,b,c,d"`. The parser did not just count the parts; it knows each one's exact value.

```quiz
id: ptl-split-base
question: "In `Split<S, D>`, what is the base case — the `: [S]` branch?"
options:
  - text: "When `S` no longer contains the delimiter, so the pattern fails to match and the remaining whole string is the last element"
    correct: true
  - "When `S` is the empty string"
  - "When the recursion has run exactly `D` times"
  - "There is no base case; it recurses until `TS2589`"
explain: "Once no delimiter remains, `` `${infer Head}${D}${infer Tail}` `` cannot match, the conditional takes `: [S]`, and the final segment becomes the last tuple element. That terminating branch is what stops the recursion."
```

## Parsing a route into its parameters

Splitting is the primitive; now something you would actually ship. A web route is written as a pattern like `"/users/:id/posts/:postId"`, where each `:name` is a parameter. A parser can read those out and produce an object type `{ id: string; postId: string }` — so the rest of the program is typed by the route string itself. Two template patterns do it: one for a parameter with a path after it, one for a parameter at the end.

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

Trace it. The first pattern `` `${string}:${infer Param}/${infer Rest}` `` skips to the first colon, captures `Param = "id"`, and captures everything after the next slash as `Rest = "posts/:postId"`. It produces `{ id: string }` **and** recurses on `` `/${Rest}` `` — `"/posts/:postId"` — which has no trailing slash after its parameter, so the second pattern captures `Param = "postId"` and returns `{ postId: string }`. The intersection is `{ id: string } & { postId: string }`: both keys required. Supplying both, as above, type-checks and runs.

Leave one out and the parsed type rejects it:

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

The error names exactly what the parser derived: the route string `"/users/:id/posts/:postId"` *is* the type `{ id: string } & { postId: string }`, and omitting `postId` is a compile error. Change the route and the required object changes with it, with no hand-written type to keep in sync. This is the payoff of parsing a literal type: a stringly-typed convention becomes a checked one.

```quiz
id: ptl-route
question: "What does `RouteParams<\"/items/:sku\">` produce?"
options:
  - text: "`{ sku: string }` — an object type with one `string` property per `:name` parameter in the path"
    correct: true
  - "`[\"items\", \"sku\"]` — a tuple of the path segments"
  - "`\"/items/:sku\"` — the path string unchanged"
  - "`string` — it cannot see inside the literal"
explain: "The parser matches each `:name` segment and emits `{ name: string }`, intersecting them. A single parameter `:sku` yields `{ sku: string }`; the structure of the object is derived from the structure of the path string."
```

```mistakes
- **Forgetting the base case, or writing one that never matches.** A recursive parser with no terminating branch recurses until `TS2589`. `Split` stops when no delimiter remains; `RouteParams` stops when no further `:name` matches. Make sure some input shape falls through to the non-recursive branch.
- **Assuming `${infer X}` is greedy or lazy like a regex.** Template literal inference picks the *first* split that makes the whole pattern match. When several splits are possible, test the real output with the probe instead of guessing which one the compiler chose.
- **Parsing a `string` instead of a string literal.** `RouteParams<string>` cannot see any structure — the patterns match nothing useful and you get the empty `{}`. Parsing only works on literal types (or unions of them), so keep the input narrow, often with `as const`.
- **Building a parser more elaborate than the problem.** A full type-level grammar is possible and almost always a mistake. Parse the one convention you actually have — a delimiter, a route shape — not a general language.
```

## Practice

```task
id: ptl-split
title: Split a path into its segments
goal: |
  Work in `~/lab/type-level-programming`. Write `segs.ts` with a recursive `Split<S extends string, D extends string>` that matches `` `${infer Head}${D}${infer Tail}` `` and returns `[Head, ...Split<Tail, D>]`, falling back to `[S]`. Then `type Segs = Split<"usr/bin/node", "/">`, assign `const s: Segs = ["usr", "bin", "node"]`, and print the count:

  ```
  3
  ```

  If `Split` is wrong, the tuple annotation will reject the three-element array.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'The delimiter here is `"/"`.'
  - '`Split<"usr/bin/node", "/">` is the tuple `["usr", "bin", "node"]`.'
  - 'Print `s.length`.'
checks:
  - name: The file type-checks cleanly under strict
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
  Still in `~/lab/type-level-programming`, write `params.ts` with the `RouteParams` parser from the lesson (both template patterns and the intersection). Then `type P = RouteParams<"/org/:orgId/repo/:repoId">`, assign `const p: P = { orgId: "a", repoId: "b" }`, and print them joined:

  ```
  a/b
  ```

  Leaving out either key must fail to type-check — the parser made both required.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Use both branches: `:${infer Param}/${infer Rest}` for a parameter with a path after it, and `:${infer Param}` for one at the end.'
  - 'Intersect the per-parameter object with the recursive call: `{ [K in Param]: string } & RouteParams<`/${Rest}`>`.'
  - 'Print `` `${p.orgId}/${p.repoId}` ``.'
checks:
  - name: The file type-checks cleanly under strict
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
