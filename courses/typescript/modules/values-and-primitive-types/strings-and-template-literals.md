---
id: strings-and-template-literals
title: Strings and template literals
summary: "Text is the `string` type, and you can write it with single quotes, double quotes or backticks. Backticks make a template literal, which can insert values with `${...}` and span several lines, so it is often the clearest choice. This lesson covers all three styles, the escape sequences for awkward characters, and the type the compiler gives string values."
minutes: 20
objectives:
  - Write strings with single quotes, double quotes, and backticks
  - Interpolate values and expressions with a template literal
  - Write multiline strings and use escape sequences
  - Read the `string` type and the literal type of a `const` string
  - Know that interpolation coerces any value to text
sources:
  - title: "TypeScript Handbook: Everyday Types (string)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#the-primitives-string-number-and-boolean
  - title: "MDN: Template literals"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Template_literals
  - title: "MDN: String"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String
resources:
  - title: "MDN: Tagged templates"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Template_literals#tagged_templates
    kind: docs
    note: "The advanced form, where a function receives a template's strings and values. You will not need it yet. Libraries use it to build safe SQL queries and HTML."
  - title: "MDN: Text formatting guide"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Text_formatting
    kind: reference
    note: "A tour of string handling: slicing, searching, replacing, padding and the rest. Keep it open, since a lot of everyday code works with strings."
---

## Three ways to write a string

A `string` is text. JavaScript gives you three quote styles, and they produce identical values:

```console runnable
$ mkdir -p ~/lab/values-and-primitive-types/strings

$ cd ~/lab/values-and-primitive-types/strings

$ cat > quotes.ts <<'EOF'
const single = 'duck'
const double = "duck"
const backtick = `duck`
console.log(single, double, backtick)
EOF

$ node quotes.ts
duck duck duck
```

Single (`'`) and double (`"`) quotes are interchangeable. Pick one and use it consistently, or let a formatter decide, as most projects do. The third style, backticks (`` ` ``), makes a *template literal*, which can do things the other two cannot.

## Template literals: interpolation and multiple lines

Inside a backtick string, `${...}` drops the value of any expression into the text:

```console runnable
$ cat > template.ts <<'EOF'
const place = "world"
const greeting = `Hello, ${place}!`
const math = `2 + 2 = ${2 + 2}`
console.log(greeting)
console.log(math)
EOF

$ node template.ts
Hello, world!
2 + 2 = 4
```

`${place}` became `world`, and `${2 + 2}` evaluated the expression and inserted `4`. Anything between `${` and `}` is ordinary code. That is easier to read than joining strings with `+`, which gets hard to follow quickly.

A backtick string can also span several lines, because it may contain a real newline:

```console runnable
$ cat > multi.ts <<'EOF'
const poem = `line one
line two`
console.log(poem)
EOF

$ node multi.ts
line one
line two
```

The line break in the source becomes a line break in the string. Single- and double-quoted strings cannot do this: a raw newline in them is a syntax error.

```quiz
id: str-template
question: "What does `` `total: ${10 * 3}` `` evaluate to?"
options:
  - text: "`total: 30`"
    correct: true
  - "`total: ${10 * 3}`"
  - "`total: 10 * 3`"
  - It is a syntax error
explain: "A template literal evaluates the expression inside `${...}` and inserts the result. `10 * 3` is `30`, so the string is `total: 30`. The `${}` is replaced, not left as text."
```

## Escape sequences

Some characters are awkward to type directly: a quote that would end the string, a tab, or a newline inside a single-quoted string. For those you write an *escape sequence*, a backslash followed by a code:

```console runnable
$ cat > escapes.ts <<'EOF'
const quoted = "She said \"hi\""
const tabbed = "a\tb"
const newline = "first\nsecond"
console.log(quoted)
console.log(tabbed)
console.log(newline)
EOF

$ node escapes.ts
She said "hi"
a	b
first
second
```

`\"` is a double quote that does not end the string, `\t` is a tab, and `\n` is a newline. The common escapes are `\n` (newline), `\t` (tab), `\"` and `\'` (quotes), and `\\` (a literal backslash). Inside a backtick string you rarely need `\"` or `\'`, because the string is delimited by backticks.

## The type of a string

The type of text is lowercase `string`. As you saw with the other primitives, a `const` holding a string gets the *literal* type, while a `let` gets the wide `string`:

```console runnable
$ cat > types.ts <<'EOF'
const fixed = "ready"
let changeable = "ready"
EOF

$ tsc --declaration --emitDeclarationOnly types.ts

$ cat types.d.ts
declare const fixed = "ready";
declare let changeable: string;
```

`fixed` is the literal type `"ready"`, and `changeable` is `string`. Interpolation always produces a `string`, whatever you put in it. A number, a boolean or any other value is coerced to text:

```console runnable
$ node -e 'const n = 42; console.log(typeof `${n}`)'
string
```

`${n}` turned the number `42` into the characters `"42"`. That is useful for building output, and a trap when you meant to keep the number.

```quiz
id: str-coercion
question: "What is the type of `` `${someNumber}` `` (a template literal wrapping a number)?"
options:
  - "`number`"
  - text: "`string`"
    correct: true
  - "`number | string`"
  - It depends on the number
explain: "A template literal always produces a `string`. Whatever you interpolate (a number, a boolean, an object) is converted to its text form. `` `${42}` `` is the string `\"42\"`."
```

```mistakes
- **Putting a raw newline in a single- or double-quoted string.** That is a syntax error. Use `\n`, or switch to a backtick string, which allows real line breaks.
- **Building strings with lots of `+`.** `"Hello, " + name + "! You have " + count + " messages"` is hard to read. A template literal (`` `Hello, ${name}! You have ${count} messages` ``) is clearer.
- **Forgetting interpolation coerces to text.** `` `${count}` `` is a `string`, not a `number`. If you need the number back, parse it.
- **Reaching for capital `String`.** The type is lowercase `string`, and `String` is the wrapper object. Calling the `String(x)` function to convert a value to text is fine, because that is a different use.
```

## Practice

```task
id: str-build-greeting
title: Build a line with a template literal
goal: |
  Work in `~/lab/values-and-primitive-types/strings`. Write `greet.ts` with a `const user` of `"Ada"` and a `const count` of `3`, and use a single template literal to print exactly:

  ```
  Hi Ada, you have 3 new messages.
  ```
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/strings
hints:
  - 'Use backticks and two `${...}` placeholders.'
  - 'The sentence is `Hi ${user}, you have ${count} new messages.`'
  - 'Mind the comma and the full stop.'
checks:
  - name: The interpolated line prints exactly
    run: cd /home/learner/lab/values-and-primitive-types/strings && node greet.ts
    expect: 'Hi Ada, you have 3 new messages.'
solution: |
  cd ~/lab/values-and-primitive-types/strings
  cat > greet.ts <<'EOF'
  const user = "Ada"
  const count = 3
  console.log(`Hi ${user}, you have ${count} new messages.`)
  EOF
  node greet.ts
```

```task
id: str-multiline-escape
title: A multiline string with a quote in it
goal: |
  Still in `~/lab/values-and-primitive-types/strings`, write `note.ts` that prints these two lines, with the title in real double quotes:

  ```
  Title: "The Duck"
  by Ada
  ```

  Use whichever string style makes this cleanest.
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/strings
hints:
  - 'A backtick string can hold a real newline and real double quotes with no escaping.'
  - 'Or use a double-quoted string with `\n` and `\"` escapes.'
  - 'The first line ends with the closing double quote after Duck. Nothing follows it.'
checks:
  - name: Both lines print, with the quoted title
    run: cd /home/learner/lab/values-and-primitive-types/strings && node note.ts
    expect: |
      Title: "The Duck"
      by Ada
solution: |
  cd ~/lab/values-and-primitive-types/strings
  cat > note.ts <<'EOF'
  const note = `Title: "The Duck"
  by Ada`
  console.log(note)
  EOF
  node note.ts
```
