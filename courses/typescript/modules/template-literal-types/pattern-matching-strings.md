---
id: pattern-matching-strings
title: "Pattern-matching strings"
summary: "A template literal type can do more than build a string — with `infer` inside it, it can take one apart. Writing `` S extends `${infer A}-${infer B}` ? [A, B] : [S] `` matches a string type against a pattern and captures the pieces on either side of the delimiter, so `Split<\"2024-11\">` becomes `[\"2024\", \"11\"]`. This lesson uses `infer` inside a template literal to split and to grab a prefix, reads the captured literal types out of the compiler, and shows the matched type describing a real `string.split` result at runtime."
minutes: 24
objectives:
  - "Capture a substring with `infer` inside a template literal pattern"
  - "Split a string type into a head and a tail at a delimiter"
  - "Read where the match boundary falls — the first delimiter, not the last"
  - "Return the whole string in the false branch when the pattern does not match"
  - "Use a pattern-matched type to describe a real runtime `split` result"
sources:
  - title: "TypeScript Handbook: Inference with Template Literals"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html#inference-with-template-literals
  - title: "TypeScript Handbook: Inferring Within Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
resources:
  - title: "MDN: String.prototype.split"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/split
    kind: docs
    note: "The runtime method whose result a pattern-matched string type describes. The type captures the pieces at compile time; `split` produces them at runtime."
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
    kind: reference
    note: "The `extends ... ? ... : ...` form that a template literal pattern sits inside. The module on `infer` goes deeper into capture; here it is applied to strings."
---

## Matching a pattern inside a string

The module [[infer-and-inference]] showed `infer` capturing a type out of an array or a promise. Inside a template literal type it does the same job on a string: the template is the pattern, and each `infer` names a slot to capture. Where a `${string}` placeholder *accepts* any string, an `${infer A}` placeholder *captures* whatever matched it.

Split a dated string at its dash and capture both sides:

```console runnable
$ cd ~/lab/template-literal-types

$ cat > split.ts <<'EOF'
type Split<S extends string> = S extends `${infer A}-${infer B}` ? [A, B] : [S]
const whole: Split<"2024-11"> = ["x", "y"]
EOF

$ tsc --noEmit split.ts
split.ts(2,34): error TS2322: Type '"x"' is not assignable to type '"2024"'.
split.ts(2,39): error TS2322: Type '"y"' is not assignable to type '"11"'.
```

Two errors, one per tuple slot, and together they read out the result: `Split<"2024-11">` is `["2024", "11"]`. The pattern `` `${infer A}-${infer B}` `` matched `"2024-11"`, bound `A` to `"2024"` and `B` to `"11"`, and the true branch returned them as a tuple. Each captured piece is an exact literal type — the compiler sliced the string at the type level.

```quiz
id: tlt-infer-captures
question: "In `` S extends `${infer A}-${infer B}` ? [A, B] : [S] ``, what does `infer A` capture for `S = \"ab-cd\"`?"
options:
  - text: "`\"ab\"` — the text before the first dash"
    correct: true
  - "`\"ab-cd\"` — the whole string"
  - "`\"cd\"` — the text after the dash"
  - "`string` — a placeholder cannot capture a literal"
explain: "`${infer A}` captures whatever fills its slot in the match. With the pattern `` `${A}-${B}` `` against `\"ab-cd\"`, `A` binds to `\"ab\"` and `B` to `\"cd\"`. Both are exact literal types, not the wide `string`."
```

## The match stops at the first delimiter

When a string has more than one delimiter, where does the boundary fall? A capture that is followed by a fixed delimiter matches as *little* as possible — it stops at the **first** delimiter, not the last. Grab just the head and watch:

```console runnable
$ cat > head.ts <<'EOF'
type FirstPart<S extends string> = S extends `${infer A}-${infer _Rest}` ? A : S
const part: FirstPart<"a-b-c"> = 1
EOF

$ tsc --noEmit head.ts
head.ts(2,7): error TS2322: Type '1' is not assignable to type '"a"'.
```

`FirstPart<"a-b-c">` is `"a"`, not `"a-b"`. The `${infer A}` slot ends at the first dash it can, leaving `${infer _Rest}` to absorb everything after — `"b-c"`, dashes and all. (The leading underscore in `_Rest` is a convention for a capture you do not use, so the reader knows it is intentional.) If you need the part after the *last* delimiter instead, you recurse, feeding `_Rest` back through the same pattern until no delimiter remains — the subject of the recursion lesson later in this module.

## The false branch returns the whole string

A conditional always needs a false branch — the result when the pattern does not match. For a splitter, the honest answer is "the string had no delimiter, so return it whole":

```console runnable
$ cat > nomatch.ts <<'EOF'
type Split<S extends string> = S extends `${infer A}-${infer B}` ? [A, B] : [S]
const one: Split<"plain"> = [1]
EOF

$ tsc --noEmit nomatch.ts
nomatch.ts(2,30): error TS2322: Type 'number' is not assignable to type '"plain"'.
```

`"plain"` has no dash, so the match failed and the false branch returned `[S]` — a one-element tuple holding the original string. The error confirms the single slot wanted `"plain"`. Designing the false branch is half the work: it is both the "no match" answer and, in a recursive splitter, the base case that stops the recursion.

## The matched type describes a real value

A pattern-matched string type is still a real type, so it can annotate a value and run. Here a `Head` type captures the first path segment, and the function's return is typed by it — matching what `string.split("/")[0]` actually produces at runtime:

```console runnable
$ cat > segment.ts <<'EOF'
type Head<S extends string> = S extends `${infer A}/${infer _B}` ? A : S

function firstSegment<S extends string>(path: S): Head<S> {
  return path.split("/")[0] as Head<S>
}

const seg = firstSegment("users/42/posts")
console.log(seg)
EOF

$ node segment.ts
users
```

The call returns `"users"`, and the compiler typed `seg` as the literal `"users"` — not the wide `string` — because `Head<"users/42/posts">` captured it. Read the derived type back from a declaration file:

```console runnable
$ tsc --declaration --emitDeclarationOnly segment.ts

$ cat segment.d.ts
type Head<S extends string> = S extends `${infer A}/${infer _B}` ? A : S;
declare function firstSegment<S extends string>(path: S): Head<S>;
declare const seg: "users";
```

`declare const seg: "users"` — the type the compiler sliced out of the pattern is the exact string the program prints. The one `as Head<S>` is the honest seam: the compiler cannot see that `split("/")[0]` really is the head it captured, so the assertion bridges the gap, and the pattern guarantees it is the right literal.

```quiz
id: tlt-first-delim
question: "For `` S extends `${infer A}.${infer _B}` ? A : S ``, what is `A` when `S = \"a.b.c\"`?"
options:
  - text: "`\"a\"` — the capture stops at the first dot"
    correct: true
  - "`\"a.b\"` — the capture stops at the last dot"
  - "`\"a.b.c\"` — the whole string"
  - "`\"c\"` — the last segment"
explain: "A capture followed by a fixed delimiter matches as little as possible, so `A` stops at the first dot and binds `\"a\"`. The remaining `\"b.c\"` falls into `_B`. Reaching the last segment needs recursion."
```

```mistakes
- **Expecting the capture to stop at the last delimiter.** `${infer A}` followed by a delimiter matches the shortest prefix, stopping at the *first* delimiter. The rest, delimiters and all, goes to the next capture.
- **Forgetting the false branch.** Every conditional needs both branches. For a splitter, the false branch returns the whole string — and in a recursive version it is the base case.
- **Capturing from a wide `string`.** `Split<string>` cannot pull out literals, because `string` has no fixed text to match. Pattern matching pays off on literal string types.
- **Assuming the match runs at runtime.** `infer` inside a template is pure compile-time work. To split a value, call `string.split`; the matched type only describes the result.
```

## Practice

```task
id: tlt-split-pair
title: Split a key-value string type
goal: |
  Work in `~/lab/template-literal-types`. Write `kv.ts` with `type Pair<S extends string> = ` `` S extends `${infer K}=${infer V}` ? [K, V] : never `` `` and reveal it with `const probe: Pair<"color=green"> = ["x", "y"]`.

  Run `tsc --noEmit kv.ts` and confirm the two errors show the captured key `"color"` and value `"green"`.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The delimiter in the pattern is `=`.'
  - 'Assign the wrong tuple `["x", "y"]` so both captured literals print.'
  - 'The false branch can be `never` here.'
checks:
  - name: The key and value are captured
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit kv.ts 2>&1 | grep -q "'\"color\"'" && tsc --noEmit kv.ts 2>&1 | grep -q "'\"green\"'" && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > kv.ts <<'EOF'
  type Pair<S extends string> = S extends `${infer K}=${infer V}` ? [K, V] : never
  const probe: Pair<"color=green"> = ["x", "y"]
  EOF
  tsc --noEmit kv.ts
```

```task
id: tlt-strip-prefix
title: Strip a fixed prefix from a string type
goal: |
  Still in `~/lab/template-literal-types`, write `strip.ts` with `type Unprefix<S extends string> = ` `` S extends `get_${infer Rest}` ? Rest : S `` `` — it drops a leading `get_`. Reveal it with `const probe: Unprefix<"get_name"> = 1`.

  Run `tsc --noEmit strip.ts` and confirm the computed type is `"name"`.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The pattern is the literal `get_` followed by `${infer Rest}`.'
  - '`Rest` captures everything after the prefix.'
  - 'A string without the prefix falls to the false branch and stays whole.'
checks:
  - name: The prefix is stripped to name
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit strip.ts 2>&1 | grep -q "type '\"name\"'" && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > strip.ts <<'EOF'
  type Unprefix<S extends string> = S extends `get_${infer Rest}` ? Rest : S
  const probe: Unprefix<"get_name"> = 1
  EOF
  tsc --noEmit strip.ts
```
