---
id: array-types
title: Array types
summary: "An array is an ordered list that can grow, and its type names the one type every element shares. You can write that type two ways, the shorthand `number[]` or the generic `Array<number>`, and both mean the same thing. This lesson builds and indexes an array, shows the element type enforced the moment you push the wrong thing, and shows what the compiler infers when the elements are mixed."
minutes: 20
objectives:
  - "Write an array type two ways: `T[]` and `Array<T>`"
  - "Build an array, index it, and read its `length`"
  - "See the element type enforced on every operation"
  - "Read the type the compiler infers for a mixed array"
  - "Know that an out-of-range index is typed as the element type, not `undefined`"
sources:
  - title: "TypeScript Handbook: Everyday Types (arrays)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#arrays
  - title: "MDN: Array"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array
  - title: "MDN: Array.prototype.length"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/length
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The chapter that introduces array types alongside the primitives, and the everyday reference for how `T[]` and `Array<T>` are written."
  - title: "MDN: Indexed collections"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Indexed_collections
    kind: docs
    note: "How arrays are created, indexed and grown in JavaScript at runtime, which is what the types in this lesson describe."
---

## One element type, two ways to write it

An array holds an ordered list of values that all share one type. You write that type in either of two forms, and they are identical. Pick one and be consistent:

- `number[]`: the type of the element, followed by `[]`.
- `Array<number>`: the generic form, `Array` with the element type in angle brackets.

Build one, read an element by its zero-based index, and ask for its `length`:

```console runnable
$ mkdir -p ~/lab/arrays-and-tuples/types

$ cd ~/lab/arrays-and-tuples/types

$ cat > build.ts <<'EOF'
const nums: number[] = [1, 2, 3]
console.log(nums[0])
console.log(nums.length)
const names: Array<string> = ["duck", "swan"]
console.log(names[1])
EOF

$ node build.ts
1
3
swan
```

`nums[0]` is the first element, `1`. `nums.length` is the count, `3`. `names[1]` is the second string, `swan`. The shorthand `number[]` and the generic `Array<string>` sit side by side here on purpose, because they are the same kind of type written two ways. Most code uses the `[]` shorthand. The `Array<T>` form reads better when the element type is itself long or generic.

## The element type is enforced

Typing an array means that every element, and every value you add later, must fit the element type. Push a string into a `number[]` and the compiler stops you:

```console runnable
$ cat > push.ts <<'EOF'
const nums: number[] = [1, 2, 3]
nums.push("4")
EOF

$ tsc --noEmit push.ts
push.ts(2,11): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

`push` on a `number[]` takes a `number`, so `"4"` is a `TS2345` argument error. A `const` does not freeze the array. You can still `push`, `pop` and reassign elements, because `const` only stops `nums` from pointing at a different array. To make the contents immutable, use a `readonly` array, which comes later in this module.

## What the compiler infers

Leave the annotation off and the compiler reads the element type from the values. When they are all one type, you get that type. When they are mixed, you get a *union*:

```console runnable
$ cat > mixed.ts <<'EOF'
const mixed = [1, "two", 3]
EOF

$ tsc --declaration --emitDeclarationOnly mixed.ts

$ cat mixed.d.ts
declare const mixed: (string | number)[];
```

The compiler typed `mixed` as `(string | number)[]`, an array whose every element is a string or a number. That is usually a sign you want a more specific type, because a mixed array is awkward to work with when every element could be either type. When you want a fixed sequence of different types by position, use a tuple, covered later in this module.

```quiz
id: arr-two-forms
question: "Which two type annotations describe the same thing (an array of strings)?"
options:
  - text: "`string[]` and `Array<string>`"
    correct: true
  - "`string[]` and `[string]`"
  - "`Array(string)` and `string{}`"
  - "`strings` and `List<string>`"
explain: "`string[]` and `Array<string>` are two spellings of the same array type. `[string]` is a one-element tuple, not an array, and TypeScript has no `List` type or `string{}` form."
```

## An index gives the element type

Reading `nums[0]` gives you a `number`, and so does `nums[99]`, even though nothing is there. By default TypeScript types every index access as the element type, trusting that you stay in range:

```console runnable
$ cat > range.ts <<'EOF'
const nums: number[] = [1, 2, 3]
const third = nums[2]
const off = nums[99]
EOF

$ tsc --declaration --emitDeclarationOnly range.ts

$ cat range.d.ts
declare const nums: number[];
declare const third: number;
declare const off: number;
```

Both `third` and `off` are typed `number`, but `nums[99]` is `undefined` at runtime. That gap, where the type says `number` and the value is `undefined`, is a real source of bugs. The compiler option `noUncheckedIndexedAccess` closes it by typing every index access as `number | undefined` instead. It is off by default, even under `strict`, and [[tsconfig-in-depth]] turns it on and shows what changes.

```quiz
id: arr-index-type
question: "By default, what type does `nums[99]` have when `nums` is `number[]` and has three elements?"
options:
  - text: "`number`, because an index access has the element type and the compiler trusts you to stay in range"
    correct: true
  - "`undefined`, because there is no element at index 99"
  - "`number | undefined`, because the index might be out of range"
  - "A compile error, because the index is past the end"
explain: "By default an index access is typed as the element type, `number`, even though the value is `undefined` at runtime. The `noUncheckedIndexedAccess` option changes this to `number | undefined`."
```

```mistakes
- **Thinking `const` freezes an array's contents.** It only stops reassigning the variable. You can still `push` and overwrite elements. Use a `readonly` array when the contents must not change.
- **Letting a mixed array infer a union.** `(string | number)[]` is awkward to use. Model data that differs by position as a tuple, or pick one element type.
- **Trusting an index access that might be out of range.** `arr[i]` is typed as the element type but can be `undefined` at runtime. Turn on `noUncheckedIndexedAccess` to make the compiler force the check.
- **Writing `Array` without its element type.** A bare `Array` is an error, `TS2314`, because the generic type needs its type argument. Say what it holds: `Array<string>` or `string[]`.
```

## Practice

```task
id: arr-build-and-index
title: Build and read an array
goal: |
  Work in `~/lab/arrays-and-tuples/types`. Write `cities.ts` with a `const cities` annotated as an array of strings (either form), holding `"oslo"`, `"lima"` and `"cairo"`. Print, one per line and in order: the first city, the number of cities and the last city, at index `cities.length - 1`.

  The output must be exactly:

  ```
  oslo
  3
  cairo
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/types
hints:
  - 'Annotate with `string[]` or `Array<string>`.'
  - '`cities.length` is the count, and the last index is `cities.length - 1`.'
  - 'Print the first, then the length, then the last.'
checks:
  - name: The first city, the count and the last city print in order
    run: cd /home/learner/lab/arrays-and-tuples/types && node cities.ts
    expect: |
      oslo
      3
      cairo
solution: |
  cd ~/lab/arrays-and-tuples/types
  cat > cities.ts <<'EOF'
  const cities: string[] = ["oslo", "lima", "cairo"]
  console.log(cities[0])
  console.log(cities.length)
  console.log(cities[cities.length - 1])
  EOF
  node cities.ts
```

```task
id: arr-element-type
title: Let the compiler reject a bad element
goal: |
  Still in `~/lab/arrays-and-tuples/types`, write `ids.ts` with a `const ids` typed `number[]` holding `1`, `2`, `3`, then on the next line call `ids.push("four")`, pushing a string into a number array. Run `tsc --noEmit ids.ts`, capture the output into `err.txt`, and confirm it reported `TS2345`.
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/types
hints:
  - 'Declare `const ids: number[] = [1, 2, 3]`.'
  - 'Capture both streams: `tsc --noEmit ids.ts > err.txt 2>&1`.'
  - 'tsc exits non-zero on the error, so add `|| true` if you chain.'
checks:
  - name: The wrong element type was caught
    run: cd /home/learner/lab/arrays-and-tuples/types && grep -q 'TS2345' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/arrays-and-tuples/types
  cat > ids.ts <<'EOF'
  const ids: number[] = [1, 2, 3]
  ids.push("four")
  EOF
  tsc --noEmit ids.ts > err.txt 2>&1 || true
  cat err.txt
```
