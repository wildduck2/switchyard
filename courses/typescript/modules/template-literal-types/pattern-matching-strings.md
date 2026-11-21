---
id: pattern-matching-strings
title: "Pattern-matching strings"
summary: "A template literal type can also take a string apart when it has `infer` inside it. A type `Split` written as `` S extends `${infer A}-${infer B}` ? [A, B] : [S] `` matches a string type against a pattern and captures the pieces on either side of the delimiter, so `Split<\"2024-11\">` is `[\"2024\", \"11\"]`. This lesson uses `infer` inside a template literal to split a string and to take its first part, reads the captured literal types from the compiler and uses a matched type to describe the result of a real `split` call at runtime."
minutes: 24
objectives:
  - "Capture a substring with `infer` inside a template literal pattern"
  - "Split a string type into a head and a tail at a delimiter"
  - "Predict that the match boundary falls at the first delimiter, not the last"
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
    note: "The runtime method whose result a pattern-matched string type describes. The type captures the pieces at compile time, and `split` produces them at runtime."
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
    kind: reference
    note: "The `extends ... ? ... : ...` form that a template literal pattern sits inside, with its section on `infer`. This lesson applies the same capture to strings."
---

## Matching a pattern inside a string

[[infer-and-inference]] showed `infer` capturing a type from inside an array or a promise. Inside a template literal type it does the same job on a string. The template is the pattern, and each `infer` names a slot to capture. A `${string}` placeholder accepts any string, and a `${infer A}` placeholder also captures the text that matched it.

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

There are two errors, one for each tuple slot, and together they show the result: `Split<"2024-11">` is `["2024", "11"]`. The pattern `` `${infer A}-${infer B}` `` matched `"2024-11"`, bound `A` to `"2024"` and `B` to `"11"`, and the true branch returned them as a tuple. Each captured piece is an exact literal type, because the compiler cut the string apart at the type level.

```quiz
id: tlt-infer-captures
question: "In `` S extends `${infer A}-${infer B}` ? [A, B] : [S] ``, what does `infer A` capture for `S = \"ab-cd\"`?"
options:
  - text: "`\"ab\"`, the text before the first dash"
    correct: true
  - "`\"ab-cd\"`, the whole string"
  - "`\"cd\"`, the text after the dash"
  - "`string`, because a placeholder cannot capture a literal"
explain: "`${infer A}` captures whatever fills its slot in the match. When the pattern `` `${infer A}-${infer B}` `` matches `\"ab-cd\"`, `A` binds to `\"ab\"` and `B` binds to `\"cd\"`. Both are exact literal types, not the wide `string`."
```

## The match stops at the first delimiter

When a string has more than one delimiter, where does the boundary fall? A capture that is followed by a fixed delimiter matches as little as possible, so it stops at the first delimiter, not the last. Capture only the first part to see it:

```console runnable
$ cat > head.ts <<'EOF'
type FirstPart<S extends string> = S extends `${infer A}-${infer _Rest}` ? A : S
const part: FirstPart<"a-b-c"> = 1
EOF

$ tsc --noEmit head.ts
head.ts(2,7): error TS2322: Type '1' is not assignable to type '"a"'.
```

`FirstPart<"a-b-c">` is `"a"`, not `"a-b"`. The `${infer A}` slot ends at the first dash it finds, and `${infer _Rest}` takes everything after it, which is `"b-c"` with its dash. The leading underscore in `_Rest` is a convention for a capture that you do not use, so that a reader knows the unused name is intentional. To get the part after the last delimiter, you recurse: you feed `_Rest` back through the same pattern until no delimiter remains. A later lesson in this module, the-limits-of-string-types, walks a string with a recursive pattern of this kind.

## The false branch returns the whole string

A conditional type always has a false branch, the result when the pattern does not match. For a splitter, a string without a delimiter has nothing to split, so the false branch returns it whole:

```console runnable
$ cat > nomatch.ts <<'EOF'
type Split<S extends string> = S extends `${infer A}-${infer B}` ? [A, B] : [S]
const one: Split<"plain"> = [1]
EOF

$ tsc --noEmit nomatch.ts
nomatch.ts(2,30): error TS2322: Type 'number' is not assignable to type '"plain"'.
```

`"plain"` has no dash, so the match failed and the false branch returned `[S]`, a one-element tuple that holds the original string. The error shows that the single slot expects `"plain"`. The false branch needs as much thought as the true one. It is the answer when nothing matches, and in a recursive splitter it is also the base case that stops the recursion.

## The matched type describes a real value

A pattern-matched string type is an ordinary type, so it can describe what a real function returns. Here a `Head` type captures the first segment of a path, and it types the return value of a function that computes the same segment at runtime with `split("/")[0]`:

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

The program prints `users`, and the compiler typed `seg` as the literal `"users"`, not the wide `string`, because `Head<"users/42/posts">` captured it. This time a declaration file shows the computed type, because `seg` is a variable, and the declaration file prints a variable's type as the compiler computed it:

```console runnable
$ tsc --declaration --emitDeclarationOnly segment.ts

$ cat segment.d.ts
type Head<S extends string> = S extends `${infer A}/${infer _B}` ? A : S;
declare function firstSegment<S extends string>(path: S): Head<S>;
declare const seg: "users";
```

The line `declare const seg: "users"` shows that the type the compiler cut out of the pattern is the exact string that the program prints. The function needs one `as Head<S>`, because `split("/")[0]` returns a plain `string`, and the compiler cannot see that it equals the part the pattern captured. The assertion is not checked, so it is up to you to keep the runtime code and the type in step.

```quiz
id: tlt-first-delim
question: "For `` S extends `${infer A}.${infer _B}` ? A : S ``, what is `A` when `S = \"a.b.c\"`?"
options:
  - text: "`\"a\"`, because the capture stops at the first dot"
    correct: true
  - "`\"a.b\"`, because the capture stops at the last dot"
  - "`\"a.b.c\"`, because the capture takes the whole string"
  - "`\"c\"`, because the capture takes the last segment"
explain: "A capture followed by a fixed delimiter matches as little as possible, so `A` stops at the first dot and binds `\"a\"`. The remaining `\"b.c\"` goes into `_B`. To reach the last segment, you need recursion."
```

```mistakes
- **Expecting the capture to stop at the last delimiter.** `${infer A}` followed by a delimiter matches the shortest prefix and stops at the first delimiter. The rest, with any further delimiters, goes to the next capture.
- **Treating the false branch as an afterthought.** It decides what happens to a string that does not match. For a splitter, return the whole string, and in a recursive version the same branch is the base case.
- **Capturing from a wide `string`.** `Split<string>` is `[string]`, because a plain `string` has no fixed text to match, so the false branch runs. Pattern matching gives useful results only on literal string types.
- **Assuming the match runs at runtime.** `infer` inside a template is compile-time work only. To split a value, call `split`. The matched type only describes the result.
```

## Practice

```task
id: tlt-split-pair
title: Split a key-value string type
goal: |
  Work in `~/lab/template-literal-types`. Write `kv.ts` with `` type Pair<S extends string> = S extends `${infer K}=${infer V}` ? [K, V] : never `` and reveal it with `const probe: Pair<"color=green"> = ["x", "y"]`.

  Run `tsc --noEmit kv.ts` and confirm that the two errors show the captured key `"color"` and the captured value `"green"`:

  ```
  kv.ts(2,37): error TS2322: Type '"x"' is not assignable to type '"color"'.
  kv.ts(2,42): error TS2322: Type '"y"' is not assignable to type '"green"'.
  ```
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
  Still in `~/lab/template-literal-types`, write `strip.ts` with `` type Unprefix<S extends string> = S extends `get_${infer Rest}` ? Rest : S ``, which drops a leading `get_`. Reveal it with `const probe: Unprefix<"get_name"> = 1`.

  Run `tsc --noEmit strip.ts` and confirm that the computed type is `"name"`:

  ```
  strip.ts(2,7): error TS2322: Type '1' is not assignable to type '"name"'.
  ```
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
