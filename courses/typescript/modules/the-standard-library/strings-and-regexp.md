---
id: strings-and-regexp
title: Strings and RegExp
summary: "You met how to *write* a string early on; this lesson is how to *work* with one. The `String` methods search and transform text — `trim`, `slice`, `split`, `replace`, `padStart` and the rest — and every one returns a new string, because a string is immutable. `RegExp` is the pattern language for matching: `test` for a yes/no, `match` for the captured pieces, `matchAll` for every occurrence. The TypeScript angle is small but real — a match returns a `RegExpMatchArray | null`, so you handle the no-match case, and named groups give you readable access to the parts."
minutes: 25
objectives:
  - "Transform text with `trim`, `slice`, `split`, `replace` and related methods"
  - "Know that string methods return a new string, since strings are immutable"
  - "Test a string against a `RegExp` with `test`"
  - "Read a `RegExpMatchArray`, including numbered and named capture groups"
  - "Find every match in a string with `matchAll`"
sources:
  - title: "MDN: String"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String
  - title: "MDN: RegExp"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/RegExp
resources:
  - title: "MDN: Regular expressions guide"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Regular_expressions
    kind: docs
    note: "The pattern language itself — character classes, quantifiers, groups, flags. This lesson shows how TypeScript types the matching; this guide is the syntax behind the patterns."
  - title: "MDN: String.prototype.replace"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/replace
    kind: reference
    note: "The replace method in full, including `$1` capture-group references and the replacer-function form. The reference for the transform half of this lesson."
---

## String methods transform; they never mutate

A string is a primitive, and primitives are immutable — so every `String` method that "changes" a string actually returns a *new* one and leaves the original untouched. Here is a tour of the ones you reach for daily:

```console runnable
$ mkdir -p ~/lab/the-standard-library/strings

$ cd ~/lab/the-standard-library/strings

$ cat > methods.ts <<'EOF'
const raw = "  Ada Lovelace  "
console.log(raw.trim())
console.log(raw.trim().toUpperCase())
console.log(raw.trim().slice(0, 3))
console.log(raw.trim().split(" "))
console.log(raw.trim().includes("Ada"))
console.log(raw.trim().replace("Ada", "Grace"))
console.log("a,b,a".replaceAll("a", "x"))
console.log("7".padStart(3, "0"))
console.log("duck".at(-1))
console.log("ab".repeat(3))
EOF

$ node methods.ts
Ada Lovelace
ADA LOVELACE
Ada
[ 'Ada', 'Lovelace' ]
true
Grace Lovelace
x,b,x
007
k
ababab
```

`trim` drops surrounding whitespace; `toUpperCase` changes case; `slice(0, 3)` takes characters from index 0 up to (not including) 3; `split(" ")` breaks a string into an array on a separator; `includes` tests for a substring; `replace` swaps the *first* match and `replaceAll` swaps every one; `padStart(3, "0")` left-pads to a width; `at(-1)` reads from the end (the last character); `repeat` concatenates copies. Because they return new strings, you chain them left to right, as in `raw.trim().toUpperCase()` — each call takes the result of the last.

```quiz
id: sr-immutable
question: "After `const s = \"hi\"; s.toUpperCase()`, what is `s`?"
options:
  - text: "`\"hi\"` — strings are immutable, so `toUpperCase` returns a new string and leaves `s` unchanged"
    correct: true
  - "`\"HI\"` — `toUpperCase` changes `s` in place"
  - "`undefined` — the method consumed the string"
  - "A compile error"
explain: "String methods never mutate; they return a new string. `s.toUpperCase()` produces `\"HI\"` as a *new* value, but `s` is still `\"hi\"`. To keep the result, assign it: `const upper = s.toUpperCase()`."
```

## RegExp: patterns for text

A regular expression describes a *shape* of text. Write one between slashes — `/\d+/` matches one or more digits — optionally with flags after the closing slash, like `g` (global, find all) or `i` (case-insensitive). The simplest question is yes-or-no, which `test` answers:

```console runnable
$ cat > test.ts <<'EOF'
console.log(/^\d+$/.test("123"))
console.log(/^\d+$/.test("12a"))
EOF

$ node test.ts
true
false
```

The pattern `/^\d+$/` means "start, one or more digits, end" — so an all-digits string passes and `"12a"` fails. `test` returns a plain boolean; it is the right tool when you only need to know *whether* a string matches.

## match: the captured pieces, or null

To pull *out* the matching text, use `match`. It returns an array-like `RegExpMatchArray` on a hit — or `null` on a miss — and TypeScript bakes that `null` into the type:

```console runnable
$ cat > matchtype.ts <<'EOF'
const m = "duck".match(/u(c)k/)
EOF

$ tsc --declaration --emitDeclarationOnly matchtype.ts

$ cat matchtype.d.ts
declare const m: RegExpMatchArray | null;
```

`RegExpMatchArray | null`. You must deal with the `null` before reading from the result, the same honest pattern as `Map.get` and `WeakRef.deref`. What is *in* the array when it matches? Index `0` is the whole match, and indices `1`, `2`, … are the parenthesized capture groups. Even better, name a group with `(?<name>...)` and read it off `.groups`:

```console runnable
$ cat > match.ts <<'EOF'
const m = "2026-01-15".match(/(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})/)
console.log(m?.[1])
console.log(m?.groups?.year)
console.log(m?.index)
EOF

$ node match.ts
2026
2026
0
```

`m?.[1]` is the first capture group, `2026`. `m?.groups?.year` reads the same text by its name — far clearer than counting parentheses. `m?.index` is where the match began in the string, `0`. The `?.` on each handles the `null` case; without the global flag, `match` returns the first match with these details.

## matchAll: every occurrence

With a global pattern, `matchAll` gives you an iterator over *every* match, each one a full match array with its own groups — the clean way to walk all occurrences:

```console runnable
$ cat > all.ts <<'EOF'
for (const hit of "a1 b2 c3".matchAll(/([a-z])(\d)/g)) {
  console.log(hit[1], hit[2])
}
EOF

$ node all.ts
a 1
b 2
c 3
```

Each `hit` is a match with its capture groups, so `hit[1]` and `hit[2]` are the letter and the digit of that pair. And `replace` can use capture groups in its replacement string with `$1`, `$2`, …:

```console runnable
$ cat > reorder.ts <<'EOF'
console.log("2026-01-15".replace(/(\d{4})-(\d{2})-(\d{2})/, "$3/$2/$1"))
EOF

$ node reorder.ts
15/01/2026
```

The pattern captured the three parts, and `"$3/$2/$1"` rebuilt them in day/month/year order. Between `test`, `match`, `matchAll`, and `replace` with captures, you can validate, extract, and rewrite text without a single manual index.

```quiz
id: sr-match-null
question: "What does `\"abc\".match(/x/)` return, and what is the return type of `match`?"
options:
  - text: "`null`, and the type is `RegExpMatchArray | null`, so you must handle the no-match case"
    correct: true
  - "An empty array `[]`, typed `RegExpMatchArray`"
  - "`undefined`, typed `RegExpMatchArray | undefined`"
  - "It throws, because there is no match"
explain: "`match` returns a `RegExpMatchArray` on success and `null` when nothing matches. The type `RegExpMatchArray | null` forces you to check for `null` (with `?.` or an `if`) before reading `[0]`, `.groups`, or `.index`."
```

```mistakes
- **Expecting a string method to mutate.** `s.trim()` returns a trimmed string; `s` is unchanged. Capture the result — `s = s.trim()` or a new `const`.
- **Reading `match` results without the null check.** The return is `RegExpMatchArray | null`. Reaching for `[1]` on a miss throws "Cannot read properties of null." Use `?.` or guard with an `if`.
- **Using `replace` to replace all occurrences.** `replace(str, ...)` swaps only the first. Use `replaceAll`, or a regex with the `g` flag.
- **Forgetting the `g` flag with `matchAll`.** `matchAll` requires a global regex and throws without it. If you want all matches, the pattern needs `/.../g`.
```

## Practice

```task
id: sr-slugify
title: Slugify a title
goal: |
  Work in `~/lab/the-standard-library/strings`. Write `slug.ts` with a function `slugify(title: string): string` that lowercases the title, trims it, and replaces runs of spaces with single hyphens, producing a URL slug.

  Call it with `"  The Quick Brown Fox  "` and print the result. The output must be exactly:

  ```
  the-quick-brown-fox
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/strings
hints:
  - 'Chain `.trim().toLowerCase()`.'
  - 'Replace spaces with `.replaceAll(" ", "-")`, or `.replace(/\s+/g, "-")` to collapse runs.'
  - 'Each method returns a new string, so chaining left to right works.'
checks:
  - name: It produces the hyphenated slug
    run: cd /home/learner/lab/the-standard-library/strings && node slug.ts
    expect: "the-quick-brown-fox"
  - name: It lowercases and replaces spaces
    run: cd /home/learner/lab/the-standard-library/strings && grep -q 'toLowerCase' slug.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/strings
  cat > slug.ts <<'EOF'
  function slugify(title: string): string {
    return title.trim().toLowerCase().replace(/\s+/g, "-")
  }
  console.log(slugify("  The Quick Brown Fox  "))
  EOF
  node slug.ts
```

```task
id: sr-parse-date
title: Pull fields out with a named-group regex
goal: |
  Still in `~/lab/the-standard-library/strings`, write `extract.ts` that matches `"2026-07-04"` against a regex with named groups `year`, `month`, and `day`, then prints the year and day from `.groups` — handling the `null` case by printing `no match` if it does not match.

  The output must be exactly:

  ```
  2026
  04
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/strings
hints:
  - 'Use `/(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})/`.'
  - '`match` returns `RegExpMatchArray | null`; guard with `if (m?.groups)`.'
  - 'Read `m.groups.year` and `m.groups.day` inside the guard.'
checks:
  - name: It prints the year and day from named groups
    run: cd /home/learner/lab/the-standard-library/strings && node extract.ts
    expect: |
      2026
      04
  - name: It uses named capture groups
    run: cd /home/learner/lab/the-standard-library/strings && grep -q 'groups' extract.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/strings
  cat > extract.ts <<'EOF'
  const m = "2026-07-04".match(/(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})/)
  if (m?.groups) {
    console.log(m.groups.year)
    console.log(m.groups.day)
  } else {
    console.log("no match")
  }
  EOF
  node extract.ts
```
