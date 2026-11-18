---
id: strings-and-regexp
title: Strings and RegExp
summary: "You learned to write a string early in the course. This lesson is about working with one. The `String` methods search and transform text, such as `trim`, `slice`, `split`, `replace` and `padStart`, and every one returns a new string, because a string is immutable. `RegExp` is the pattern language for matching. `test` answers yes or no, `match` returns the captured pieces and `matchAll` finds every occurrence. TypeScript adds one thing here. A match returns `RegExpMatchArray | null`, so you have to handle the case where nothing matched, and named groups give you readable access to the parts."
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
    note: "The pattern language itself, with character classes, quantifiers, groups and flags. This lesson shows how TypeScript types the matching, and this guide covers the syntax of the patterns."
  - title: "MDN: String.prototype.replace"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/replace
    kind: reference
    note: "The replace method in full, including `$1` capture-group references and the form that takes a replacer function. It is the reference for the transform half of this lesson."
---

## String methods return new strings

A string is a primitive, and primitives are immutable. Every `String` method that seems to change a string returns a new one and leaves the original as it was. These are the ones you will use most:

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

`trim` removes the whitespace at both ends, and `toUpperCase` changes the case. `slice(0, 3)` takes the characters from index 0 up to, but not including, index 3. `split(" ")` breaks the string into an array at each separator. `includes` tests for a substring. `replace` swaps the first match and `replaceAll` swaps every one. `padStart(3, "0")` pads on the left to a width of three. `at(-1)` counts from the end, so it reads the last character. `repeat` joins copies of the string. Because each method returns a new string, you can chain them left to right, as in `raw.trim().toUpperCase()`, where each call works on the result of the one before.

```quiz
id: sr-immutable
question: "After `const s = \"hi\"; s.toUpperCase()`, what is `s`?"
options:
  - text: "`\"hi\"`, because `toUpperCase` returns a new string and leaves `s` unchanged"
    correct: true
  - "`\"HI\"`, because `toUpperCase` changes `s` in place"
  - "`undefined`, because the method used up the string"
  - "A compile error, because the result of `toUpperCase()` is never used"
explain: "String methods never change the string they are called on. They return a new one. `s.toUpperCase()` produces `\"HI\"` as a new value, but `s` is still `\"hi\"`. To keep the result, assign it, as in `const upper = s.toUpperCase()`."
```

## RegExp: patterns for text

A regular expression describes a pattern of text. You write one between slashes, so `/\d+/` matches one or more digits, with optional flags after the closing slash, such as `g` (global, find all) or `i` (ignore case). The simplest question is yes or no, and `test` answers it:

```console runnable
$ cat > test.ts <<'EOF'
console.log(/^\d+$/.test("123"))
console.log(/^\d+$/.test("12a"))
EOF

$ node test.ts
true
false
```

The pattern `/^\d+$/` means the start of the string, one or more digits, then the end, so a string of only digits passes and `"12a"` fails. `test` returns a plain boolean, so use it when you only need to know whether a string matches.

## match returns the pieces, or null

To pull out the matching text, use `match`. It returns an array, typed `RegExpMatchArray`, when the pattern matches, and `null` when it does not. TypeScript puts that `null` in the return type:

```console runnable
$ cat > matchtype.ts <<'EOF'
const m = "duck".match(/u(c)k/)
EOF

$ tsc --declaration --emitDeclarationOnly matchtype.ts

$ cat matchtype.d.ts
declare const m: RegExpMatchArray | null;
```

The type is `RegExpMatchArray | null`, so you must handle the `null` before reading from the result, the same pattern as `Map.get` and `WeakRef.deref`. When it matches, index `0` holds the whole match, and indices `1`, `2` and so on hold the capture groups, the parts in parentheses. You can also name a group with `(?<name>...)` and read it from `.groups`:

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

`m?.[1]` is the first capture group, `2026`. `m?.groups?.year` reads the same text by its name, which is clearer than counting parentheses. `m?.index` is the position where the match began, `0`. The `?.` on each line handles the `null` case. Without the global flag, `match` returns the first match with these details. With it, `match` returns only the matched strings, with no groups and no `index`, which is why the next section uses `matchAll`.

## matchAll finds every occurrence

With a global pattern, `matchAll` gives you an iterator over every match, and each one is a full match array with its own groups:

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

Each `hit` is a match with its capture groups, so `hit[1]` and `hit[2]` are the letter and the digit of that pair. `replace` can also use capture groups in its replacement string, as `$1`, `$2` and so on:

```console runnable
$ cat > reorder.ts <<'EOF'
console.log("2026-01-15".replace(/(\d{4})-(\d{2})-(\d{2})/, "$3/$2/$1"))
EOF

$ node reorder.ts
15/01/2026
```

The pattern captured the three parts, and `"$3/$2/$1"` rebuilt them in day/month/year order. With `test`, `match`, `matchAll` and `replace` with captures, you can validate, extract and rewrite text without counting indexes by hand.

```quiz
id: sr-match-null
question: "What does `\"abc\".match(/x/)` return, and what is the return type of `match`?"
options:
  - text: "`null`, and the type is `RegExpMatchArray | null`, so you must handle the case with no match"
    correct: true
  - "An empty array `[]`, typed `RegExpMatchArray`, because there was nothing to collect"
  - "`undefined`, typed `RegExpMatchArray | undefined`, because a missing value in JavaScript is `undefined`"
  - "It throws, because there is no match"
explain: "`match` returns a `RegExpMatchArray` on success and `null` when nothing matches. The type `RegExpMatchArray | null` forces you to check for `null` (with `?.` or an `if`) before reading `[0]`, `.groups` or `.index`."
```

```mistakes
- **Expecting a string method to change the string.** `s.trim()` returns a trimmed copy and leaves `s` unchanged. Keep the result, with `s = s.trim()` or a new `const`.
- **Reading `match` results without the null check.** The return type is `RegExpMatchArray | null`, and `tsc` rejects `m[1]` with `TS18047`, `'m' is possibly 'null'`. Forced past the compiler, `[1]` on a miss throws `TypeError: Cannot read properties of null (reading '1')`. Use `?.` or guard with an `if`.
- **Using `replace` to replace every occurrence.** `replace(str, ...)` swaps only the first match. Use `replaceAll`, or a regex with the `g` flag. `replaceAll` with a regex needs the `g` flag as well, or it throws a `TypeError`.
- **Forgetting the `g` flag with `matchAll`.** `matchAll` requires a global regex. Without the flag it throws `TypeError: String.prototype.matchAll called with a non-global RegExp argument`. Write the pattern as `/.../g`.
```

## Practice

```task
id: sr-slugify
title: Slugify a title
goal: |
  Work in `~/lab/the-standard-library/strings`. Write `slug.ts` with a function `slugify(title: string): string` that trims the title, lowercases it and replaces each run of spaces with one hyphen, which gives a URL slug.

  Call it with `"  The Quick Brown Fox  "` and print the result. The output must be exactly:

  ```
  the-quick-brown-fox
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/strings
hints:
  - 'Chain `.trim().toLowerCase()`.'
  - 'Replace spaces with `.replaceAll(" ", "-")`, or use `.replace(/\s+/g, "-")` to turn a run of spaces into one hyphen.'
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
  Still in `~/lab/the-standard-library/strings`, write `extract.ts` that matches `"2026-07-04"` against a regex with the named groups `year`, `month` and `day`, then prints the year and the day from `.groups`. Handle the `null` case by printing `no match` when the string does not match.

  The output must be exactly:

  ```
  2026
  04
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/strings
hints:
  - 'Use `/(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})/`.'
  - '`match` returns `RegExpMatchArray | null`, so guard with `if (m?.groups)`.'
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
