---
id: json-parser
title: "A JSON parser"
summary: "Put the module together into a complete JSON parser and serializer, decode strings and numbers exactly as the spec says, reject what it forbids, and survive input nested a million deep."
minutes: 28
objectives:
  - Parse the whole JSON grammar into an arena-allocated tree of tagged unions
  - Decode string escapes, including surrogate pairs, and validate numbers strictly
  - Serialize a tree back to compact text that parses to the same tree
  - Bound the nesting depth so hostile input cannot overflow the stack
sources:
  - title: "RFC 8259: The JSON Data Interchange Format"
    url: https://www.rfc-editor.org/rfc/rfc8259
  - title: "Introducing JSON"
    url: https://www.json.org/json-en.html
  - title: "strtod(3)"
    url: https://man7.org/linux/man-pages/man3/strtod.3.html
resources:
  - title: "Parsing JSON is a Minefield"
    url: https://seriot.ch/projects/parsing_json.html
    kind: article
    note: "A test suite of hundreds of inputs on which real parsers disagree, and where each edge case comes from."
  - title: "JSONTestSuite"
    url: https://github.com/nst/JSONTestSuite
    kind: lab
    note: "The accept and reject files behind the article, ready to run against your parser."
---

JSON looks simple enough that everyone writes a parser for it once, and the specification is
short enough to read in a sitting. It is also the format that real systems feed to untrusted
parsers all day, which makes it a good last exercise for this module: every technique from the
earlier lessons appears, and the edge cases are where a hand-written parser is found out.
Here is the whole grammar, from RFC 8259:

```text
value   = object | array | string | number | "true" | "false" | "null"
object  = "{" [ member { "," member } ] "}"
member  = string ":" value
array   = "[" [ value { "," value } ] "]"
string  = '"' { char | escape } '"'
number  = [ "-" ] ( "0" | digit1-9 { digit } ) [ "." digit { digit } ] [ ("e"|"E") ["+"|"-"] digit { digit } ]
```

It needs no precedence and no Pratt loop: it is plain recursive descent, with one function per
rule, and a one-byte lookahead decides every alternative (`{`, `[`, `"`, a digit or `-`, a
letter). There is no separate lexer either. The grammar is so regular that the parser reads the
bytes directly, which is a legitimate choice when tokens are this easy to tell apart.

## The tree

A JSON value is a tagged union, as in the AST lesson, with one twist to avoid a growing buffer.
An array has an unknown number of children, and an arena cannot extend a block it has already
handed out. So each value carries a `next` pointer to its sibling, and an array or object holds
a pointer to its first child:

```c
struct json {
    json_kind   kind;      /* the tag: says which union member is live */
    json       *next;      /* next sibling, when this value sits in an array or object */
    const char *key;       /* the member name, when it sits in an object */
    size_t      key_len;
    union {
        bool   boolean;                                  /* JSON_BOOL */
        double number;                                   /* JSON_NUMBER */
        struct { const char *data; size_t len; } string; /* JSON_STRING: decoded, may hold NULs */
        json  *first;                                    /* JSON_ARRAY, JSON_OBJECT: first child */
    };
};
```

An object member is simply a value that also has a `key`. The siblings form a linked list inside
the arena, so building an array needs no scratch buffer to copy out of, and an error halfway
through a document leaks nothing: the caller frees the arena. Strings are a pointer and a
**length**, not just a pointer, because a JSON string may legally contain the byte 0 (as
`\u0000`), and a C string cannot.

The public API is small. The tree lives and dies with the arena you pass in:

```c
json       *json_parse(arena *a, const char *text, size_t len, json_error *err);
const json *json_get(const json *obj, const char *key);
size_t      json_len(const json *v);
char       *json_dump(const json *v);   /* malloc'd; the caller frees */
```

`json_parse` takes a length rather than relying on a NUL, so it can parse a slice of a larger
buffer or a file read in binary. A run through the API:

```console
$ ./prog
Ada knows 2 languages, age 36
  C
  Rust
```

## Reading a value without running off the end

The parser holds `p` (the next byte) and `end`. Every read goes through a helper that returns
`'\0'` at the end, so no code reads past the buffer, and every other function tests `ps->p < ps->end`
when it needs to tell a real NUL from the end:

```c
static char peek(const parser *ps) { return ps->p < ps->end ? *ps->p : '\0'; }
```

Errors are recorded once, the first one wins, with the *pointer* where it happened:

```c
static void fail(parser *ps, const char *at, const char *msg) {
    if (ps->msg) return;
    ps->msg = msg;
    ps->at = at;
}
```

Line and column are computed only if the parse fails, by counting newlines from the start of the
text up to `at`. The hot path never tracks a position at all, which is a cheap trick worth
copying: record a pointer, derive the human position when you need it.

```console
$ printf '[\n  1,\n  oops\n]' | ./prog
3:3: error: unexpected character
```

## Numbers: do not trust strtod

The obvious way to read a number is `strtod`. It is also wrong, because `strtod` accepts far
more than JSON does:

```console
$ ./t
strtod("0x1F") = 31, stopped at ""
strtod("inf") = inf, stopped at ""
strtod("1e5") = 100000, stopped at ""
strtod("010") = 10, stopped at ""
strtod("+7") = 7, stopped at ""
```

Hexadecimal, `inf`, `nan`, a leading `+` and leading zeros are all fine to `strtod` and all
invalid JSON. So the parser *validates* the number against the grammar by hand, a byte at a
time, and only then calls `strtod` on the checked span, copied into a NUL-terminated buffer
because the input may not be terminated:

```c
if (*q == '0') q++;                         /* a leading zero stands alone: no "01" */
else while (q < ps->end && is_digit(*q)) q++;
if (q < ps->end && *q == '.') {
    q++;
    if (q >= ps->end || !is_digit(*q)) { fail(ps, q, "expected a digit after the decimal point"); return nullptr; }
    while (q < ps->end && is_digit(*q)) q++;
}
```

After conversion it checks `isinf`, so `1e999` becomes a clear "number out of range" instead of
an infinity in your data.

## Strings: escapes, UTF-8 and surrogates

A JSON string is the one place the grammar is not tidy. Between the quotes, a backslash starts
an escape: `\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t`, or `\uXXXX` with four hex digits. A
raw control character (any byte below `0x20`, including a real newline or tab) is *not* allowed
inside a string. The decoder turns each escape into bytes of UTF-8, which needs one more rule: a
`\u` names a UTF-16 unit, and a character above U+FFFF is written as a **surrogate pair**, two
`\u` escapes. The high half is in `D800` to `DBFF`, the low half in `DC00` to `DFFF`, and together
they give one code point:

```text
"\ud83d\ude00"   high 0xD83D, low 0xDE00
code point = 0x10000 + ((0xD83D - 0xD800) << 10) + (0xDE00 - 0xDC00) = 0x1F600
UTF-8      = F0 9F 98 80     (the grinning face)
```

A lone surrogate, one with no partner, is not a character at all, so this parser rejects it.
The decoder works in two passes. The first scans for the closing quote, skipping any byte
after a backslash so an escaped quote does not end the string; the decoded text can never be
longer than the raw text, so one arena allocation of that size is enough for the second pass,
which writes the decoded bytes. The scanner's contract is spelled out in `json_string.h`, and
that function is the first task below.

## Serializing

`json_dump` walks the tree with a `switch` on the tag, appending to a growing buffer, and
returns it as a `malloc`ed string. Two parts need care. Strings must be escaped: `"` and `\`,
the short escapes, and any other control byte as `\u00XX`; everything else, UTF-8 included,
passes through. Numbers must round-trip. `%.15g` prints most doubles in their shortest form, but not all of
them survive being read back, so the serializer prints with 15 digits, parses the text with
`strtod`, and tries 16 and then 17 digits until the value reads back equal. Seventeen always
suffices, so the loop always ends:

```c
static void dump_number(buf *b, double d) {
    char tmp[40];
    for (int digits = 15; digits <= 17; digits++) {   /* the fewest digits that read back equal */
        snprintf(tmp, sizeof tmp, "%.*g", digits, d);
        if (strtod(tmp, nullptr) == d) break;
    }
    put_str(b, tmp);
}
```

`printf` and `strtod` format numbers by the current locale, and a program that has called
`setlocale(LC_ALL, "")` in a language with a decimal comma would print `1,5`, which is not
JSON. This program never calls `setlocale`, so it stays in the `"C"` locale; a library should not
assume that of its caller.

## Against the spec's edge cases

The tool in `main.c` parses stdin and prints the compact form, or the error:

```console
$ printf '{"name": "Ada", "tags": ["a", "b"], "n": 1.5e2, "ok": true, "none": null}' | ./prog
{"name":"Ada","tags":["a","b"],"n":150,"ok":true,"none":null}
$ printf '"caf\\u00e9 \\ud83d\\ude00 \\n"' | ./prog
"café 😀 \n"
$ printf '[1, -0, 0.5, 1E2, 12345678901234567890, 0.1]' | ./prog
[1,-0,0.5,100,1.2345678901234567e+19,0.1]
```

The first parse discards the whitespace and turns `1.5e2` into `150`. The second shows the
surrogate pair becoming the real emoji and the `\n` surviving as an escape on the way out. The
third shows numbers round-tripping: `1E2` prints as `100`, and a number too big for an exact
integer prints in exponent form. Now the inputs the spec forbids:

```console
$ printf '[1, 2,]' | ./prog
1:7: error: trailing comma
$ printf '{"a": 1,}' | ./prog
1:9: error: trailing comma
$ printf '[+1]' | ./prog
1:2: error: unexpected character
$ printf '[01]' | ./prog
1:3: error: expected ',' or ']'
$ printf '[1.]' | ./prog
1:4: error: expected a digit after the decimal point
$ printf '1e999' | ./prog
1:1: error: number out of range
$ printf '"\\ud800"' | ./prog
1:2: error: unpaired surrogate
$ printf '"abc' | ./prog
1:1: error: unterminated string
$ printf '[1] x' | ./prog
1:5: error: unexpected data after the value
$ printf '' | ./prog
1:1: error: unexpected end of input
```

Every case lands on the right byte. The trailing comma gets its own message because the parser
checks for the closing bracket right after consuming a comma. `[01]` is read as the number `0`
and then fails on the `1`, which is exactly what the grammar says. The last two show the parser
insisting on exactly one value and nothing else: `json_parse` skips whitespace after the value
and fails if any bytes remain.

## Deep nesting is an attack

`parse_value` calls `parse_array`, which calls `parse_value`. Each open bracket costs a pair of
stack frames, so the input's nesting becomes the call stack's depth. `[[[[[[...` a hundred
thousand brackets long is a valid prefix of JSON, and a parser with no limit recurses until the
stack is gone: a crash from a few hundred kilobytes of input. So the parser counts:

```c
if (c == '{' || c == '[') {
    if (ps->depth >= JSON_MAX_DEPTH) { fail(ps, ps->p, "nesting too deep"); return nullptr; }
    ps->depth++;
    json *v = c == '{' ? parse_object(ps) : parse_array(ps);
    ps->depth--;
    return v;
}
```

and the same input becomes an ordinary error, on the bracket that crossed the limit:

```console
$ awk 'BEGIN{for(i=0;i<100000;i++)printf "["}' | ./prog
1:257: error: nesting too deep
```

The limit, 256 here, is a policy, and the RFC explicitly allows one. Real documents are far
shallower. Whatever number you choose, choose it, because without one the parser's maximum depth
is "however much stack the attacker can exhaust".

```quiz
id: json-number-grammar
question: "Which of these is a valid JSON number?"
options:
  - text: "-0.5e+3"
    correct: true
    why: "A minus, a zero, a fraction, and a signed exponent all fit the grammar."
  - text: "+1"
    why: "JSON has no leading plus."
  - text: "01"
    why: "A leading zero must stand alone, so 01 is invalid."
  - text: ".5"
    why: "A number needs digits before the point."
explain: "The grammar is `[-] (0 | 1-9 digits) [. digits] [e [+-] digits]`. Only -0.5e+3 fits; `strtod` would accept all four, which is why the parser validates first."
```

```quiz
id: json-surrogate-trace
question: "`json_parse` is given the 12 bytes `\"\\ud83d\\ude00\"` (a string with a surrogate pair) and then `json_dump` is called on the result. What does the dump contain, and is anything undefined?"
options:
  - text: "A string containing the 4 UTF-8 bytes F0 9F 98 80, printed raw; nothing is undefined"
    correct: true
    why: "The pair decodes to U+1F600, stored as 4 UTF-8 bytes, and the serializer passes bytes above 0x1F through unescaped."
  - text: "The original text `\\ud83d\\ude00`, escaped as it came in"
    why: "The tree stores decoded bytes, not the source text; the serializer escapes only quotes, backslashes and control bytes."
  - text: "Two 3-byte sequences, one per surrogate"
    why: "Encoding each surrogate separately is CESU-8, not UTF-8; the decoder combines the pair first."
  - text: "Undefined behaviour: the escapes are longer than the decoded string"
    why: "The decoded text is shorter (4 bytes against 12), which is why one allocation of the raw length always suffices."
explain: "Escape sequences decode into at most as many bytes as they took to write, so the buffer is big enough, and the output is the real character."
```

## Decode the strings

```task
id: json-strings
title: Write json_scan_string
goal: |
  In `~/lab/parsing/json-strings`, the whole parser and serializer work except
  `json_scan_string` in `json_string.c`, which fails every string. `json_string.h` describes it.
  Write it:

  - on success return `true`, set `*out` to a NUL-terminated copy in the arena with every
    escape decoded to UTF-8, set `*out_len`, and leave `*pp` just past the closing quote;
  - escapes are `\"` `\\` `\/` `\b` `\f` `\n` `\r` `\t` and `\uXXXX`, with a high surrogate
    followed by a `\u` low surrogate combined into one code point (`hex4` and `put_utf8` are
    given);
  - on failure return `false`, set `*msg` and point `*pp` at the byte to blame. Use exactly these
    messages: `unterminated string` (`*pp` stays at the opening quote),
    `control character in string` (the raw byte), `invalid escape` (the backslash),
    `bad \u escape` (the backslash) and `unpaired surrogate` (the backslash of the first `\u`).

  Build with `gcc -std=c23 -Wall -Wextra arena.c json.c json_string.c json_dump.c main.c -lm -o prog`
  and try `printf '"caf\\u00e9"' | ./prog`.
hints:
  - "First pass: walk to the closing quote, and when you see a backslash skip the byte after it too. A byte below 0x20 is the control-character error."
  - "Second pass: copy bytes that are not a backslash, and `switch` on the byte after one. For `u`, call `hex4(p, q, &cp)`, then if `cp` is in 0xD800 to 0xDBFF, require `\\u` and a low surrogate in 0xDC00 to 0xDFFF."
  - "Combine a pair with `0x10000 + ((hi - 0xD800) << 10) + (lo - 0xDC00)` and write it with `put_utf8`."
folder: /home/learner/lab/parsing/json-strings
setup: |
  @include shared/json.sh
  prepare_json /home/learner/lab/parsing/json-strings strings
checks:
  - name: plain text and the short escapes
    run: |
      cy-test /home/learner/lab/parsing/json-strings <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "json.h"
      static json *P(arena *a, const char *s, json_error *e) { return json_parse(a, s, strlen(s), e); }
      CY_TEST(short_escapes) {
          arena a = arena_new(512);
          json_error e;
          json *v = P(&a, "\"a\\tb\\n\\\"q\\\" \\\\ \\/\"", &e);
          CY_ASSERT(v && v->kind == JSON_STRING);
          CY_ASSERT_STR(v->string.data, "a\tb\n\"q\" \\ /");
          v = P(&a, "\"\"", &e);
          CY_ASSERT(v);
          CY_ASSERT_EQ(v->string.len, 0);
          v = P(&a, "\"\\b\\f\\r\"", &e);
          CY_ASSERT_STR(v->string.data, "\b\f\r");
          arena_free(&a);
      }
      T
    expect: ok
  - name: unicode escapes and surrogate pairs become UTF-8
    run: |
      cy-test /home/learner/lab/parsing/json-strings <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "json.h"
      static json *P(arena *a, const char *s, json_error *e) { return json_parse(a, s, strlen(s), e); }
      CY_TEST(unicode) {
          arena a = arena_new(512);
          json_error e;
          json *v = P(&a, "\"\\u00e9\"", &e);
          CY_ASSERT(v);
          CY_ASSERT_STR(v->string.data, "\xc3\xa9");
          v = P(&a, "\"x\\u20AC\"", &e);
          CY_ASSERT_STR(v->string.data, "x\xe2\x82\xac");
          v = P(&a, "\"\\ud83d\\ude00!\"", &e);
          CY_ASSERT(v);
          CY_ASSERT_STR(v->string.data, "\xf0\x9f\x98\x80!");
          CY_ASSERT_EQ(v->string.len, 5);
          v = P(&a, "\"a\\u0000b\"", &e);
          CY_ASSERT(v);
          CY_ASSERT_EQ(v->string.len, 3);
          CY_ASSERT_EQ(v->string.data[1], 0);
          arena_free(&a);
      }
      T
    expect: ok
  - name: malformed strings are rejected at the right byte
    run: |
      cy-test /home/learner/lab/parsing/json-strings <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "json.h"
      #define BAD(src, m, c) do { arena a = arena_new(512); json_error e; \
          CY_ASSERT(json_parse(&a, src, strlen(src), &e) == nullptr); \
          CY_ASSERT_STR(e.msg, m); CY_ASSERT_EQ(e.col, c); arena_free(&a); } while (0)
      CY_TEST(rejects) {
          BAD("\"abc", "unterminated string", 1);
          BAD("\"a\nb\"", "control character in string", 3);
          BAD("\"\\x\"", "invalid escape", 2);
          BAD("\"ab\\u12G4\"", "bad \\u escape", 4);
          BAD("\"\\ud800\"", "unpaired surrogate", 2);
          BAD("\"\\udc00\"", "unpaired surrogate", 2);
          BAD("\"\\ud83d\\u0041\"", "unpaired surrogate", 2);
      }
      T
    expect: ok
  - name: the tool decodes and re-encodes a document
    run: |
      printf '{"msg": "caf\\u00e9 \\ud83d\\ude00\\n"}' | cy-run /home/learner/lab/parsing/json-strings
    expect: '{"msg":"café 😀\n"}'
solution: |
  cd /home/learner/lab/parsing/json-strings
  cat > json_string.c <<'C'
  #include "json_string.h"

  /* Four hex digits at s, all inside [s, end). */
  static bool hex4(const char *s, const char *end, unsigned *out) {
      if (end - s < 4) return false;
      unsigned v = 0;
      for (int i = 0; i < 4; i++) {
          char c = s[i];
          unsigned d;
          if (c >= '0' && c <= '9') d = (unsigned)(c - '0');
          else if (c >= 'a' && c <= 'f') d = (unsigned)(c - 'a' + 10);
          else if (c >= 'A' && c <= 'F') d = (unsigned)(c - 'A' + 10);
          else return false;
          v = v << 4 | d;
      }
      *out = v;
      return true;
  }

  /* Write code point cp as UTF-8 at out; returns the byte count (1 to 4). */
  static size_t put_utf8(char *out, unsigned cp) {
      if (cp < 0x80) { out[0] = (char)cp; return 1; }
      if (cp < 0x800) {
          out[0] = (char)(0xC0 | cp >> 6);
          out[1] = (char)(0x80 | (cp & 0x3F));
          return 2;
      }
      if (cp < 0x10000) {
          out[0] = (char)(0xE0 | cp >> 12);
          out[1] = (char)(0x80 | (cp >> 6 & 0x3F));
          out[2] = (char)(0x80 | (cp & 0x3F));
          return 3;
      }
      out[0] = (char)(0xF0 | cp >> 18);
      out[1] = (char)(0x80 | (cp >> 12 & 0x3F));
      out[2] = (char)(0x80 | (cp >> 6 & 0x3F));
      out[3] = (char)(0x80 | (cp & 0x3F));
      return 4;
  }

  bool json_scan_string(const char **pp, const char *end, arena *a,
                        const char **out, size_t *out_len, const char **msg) {
      const char *p = *pp + 1;                       /* past the opening quote */
      const char *q = p;
      while (q < end && *q != '"') {                 /* first pass: find the closing quote */
          if ((unsigned char)*q < 0x20) { *pp = q; *msg = "control character in string"; return false; }
          if (*q == '\\') q++;                       /* an escaped byte is never the closing quote */
          q++;
      }
      if (q >= end) { *msg = "unterminated string"; return false; }

      char *buf = arena_alloc(a, (size_t)(q - p) + 1, 1);   /* decoded text is never longer than the raw */
      if (!buf) { *msg = "out of memory"; return false; }
      size_t n = 0;
      while (p < q) {
          if (*p != '\\') { buf[n++] = *p++; continue; }
          const char *esc = p++;                     /* remember the backslash for errors */
          switch (*p++) {
          case '"':  buf[n++] = '"';  break;
          case '\\': buf[n++] = '\\'; break;
          case '/':  buf[n++] = '/';  break;
          case 'b':  buf[n++] = '\b'; break;
          case 'f':  buf[n++] = '\f'; break;
          case 'n':  buf[n++] = '\n'; break;
          case 'r':  buf[n++] = '\r'; break;
          case 't':  buf[n++] = '\t'; break;
          case 'u': {
              unsigned cp, lo;
              if (!hex4(p, q, &cp)) { *pp = esc; *msg = "bad \\u escape"; return false; }
              p += 4;
              if (cp >= 0xD800 && cp <= 0xDBFF) {    /* a high surrogate must be followed by a low one */
                  if (q - p >= 6 && p[0] == '\\' && p[1] == 'u' && hex4(p + 2, q, &lo)
                      && lo >= 0xDC00 && lo <= 0xDFFF) {
                      cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                      p += 6;
                  } else {
                      *pp = esc; *msg = "unpaired surrogate"; return false;
                  }
              } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
                  *pp = esc; *msg = "unpaired surrogate"; return false;
              }
              n += put_utf8(buf + n, cp);
              break;
          }
          default:
              *pp = esc; *msg = "invalid escape"; return false;
          }
      }
      buf[n] = '\0';
      *out = buf;
      *out_len = n;
      *pp = q + 1;
      return true;
  }
  C
  gcc -std=c23 -Wall -Wextra arena.c json.c json_string.c json_dump.c main.c -lm -o prog
  printf '"caf\\u00e9"' | ./prog
```

## Write the serializer

```task
id: json-dump
title: Write json_dump
goal: |
  In `~/lab/parsing/json-dump`, the parser is complete and `json_dump.c` has a growing buffer
  (`put`, `put_str`) and a `json_dump` that returns an empty string. Write the serializer:

  - compact output with no spaces: `{"a":[1,2],"b":null}`, members in input order;
  - strings in quotes, with `"` and `\` escaped, `\n \r \t \b \f` as short escapes, any other
    byte below 0x20 as `\u00XX` (lowercase hex, four digits), and everything else raw;
  - object keys escaped the same way;
  - numbers with the fewest digits from 15 to 17 (`%.*g`) whose text `strtod` reads back as the
    same double.

  `json_dump` returns the `malloc`ed text, or `nullptr` if the buffer ran out of memory.
  Build with `gcc -std=c23 -Wall -Wextra arena.c json.c json_string.c json_dump.c main.c -lm -o prog`.
hints:
  - "Write `dump_string(buf *b, const char *s, size_t n)` over `n` bytes, not `strlen`, since a string may contain a NUL byte."
  - "For `\\u00XX` use `snprintf(esc, sizeof esc, \"\\\\u%04x\", c)` into a small array, then `put_str`."
  - "A recursive `dump_value` with a `switch` on `v->kind`; for arrays and objects loop over `v->first` and `->next`, with a comma before every child but the first."
folder: /home/learner/lab/parsing/json-dump
setup: |
  @include shared/json.sh
  prepare_json /home/learner/lab/parsing/json-dump dump
checks:
  - name: compact output, containers and nesting
    run: |
      cy-test /home/learner/lab/parsing/json-dump <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include <string.h>
      #include "json.h"
      static void same(const char *in, const char *want) {
          arena a = arena_new(512);
          json_error e;
          json *v = json_parse(&a, in, strlen(in), &e);
          char *out = v ? json_dump(v) : nullptr;
          if (!out || strcmp(out, want) != 0) printf("FAIL dump of %s gave %s\n", in, out ? out : "(null)");
          free(out);
          arena_free(&a);
      }
      CY_TEST(compact) {
          arena a = arena_new(512);
          json_error e;
          const char *src = " { \"name\" : \"Ada\", \"tags\": [\"a\", \"b\"], \"n\": 1.5e2, \"ok\": true, \"none\": null } ";
          json *v = json_parse(&a, src, strlen(src), &e);
          CY_ASSERT(v);
          char *out = json_dump(v);
          CY_ASSERT(out);
          CY_ASSERT_STR(out, "{\"name\":\"Ada\",\"tags\":[\"a\",\"b\"],\"n\":150,\"ok\":true,\"none\":null}");
          free(out);
          v = json_parse(&a, "[ [ ], { }, [ [ 1 ] ] ]", 23, &e);
          out = json_dump(v);
          CY_ASSERT_STR(out, "[[],{},[[1]]]");
          free(out);
          (void)same;
          arena_free(&a);
      }
      T
    expect: ok
  - name: strings are escaped and NUL bytes survive
    run: |
      cy-test /home/learner/lab/parsing/json-dump <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include <string.h>
      #include "json.h"
      CY_TEST(escapes) {
          arena a = arena_new(512);
          json_error e;
          const char *src = "[\"q\\\"b\\\\s\\n\\t\\u0001\\u001f \xc3\xa9\", \"a\\u0000b\", {\"k\\n\": 1}]";
          json *v = json_parse(&a, src, strlen(src), &e);
          CY_ASSERT(v);
          char *out = json_dump(v);
          CY_ASSERT(out);
          CY_ASSERT_STR(out, "[\"q\\\"b\\\\s\\n\\t\\u0001\\u001f \xc3\xa9\",\"a\\u0000b\",{\"k\\n\":1}]");
          free(out);
          arena_free(&a);
      }
      T
    expect: ok
  - name: numbers survive a round trip
    run: |
      cy-test /home/learner/lab/parsing/json-dump <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include <string.h>
      #include "json.h"
      CY_TEST(numbers) {
          const char *nums[] = { "0", "-0", "100", "0.1", "-0.5", "1e+21", "0.30000000000000004", "3.141592653589793" };
          for (int i = 0; i < 8; i++) {
              arena a = arena_new(512);
              json_error e;
              json *v = json_parse(&a, nums[i], strlen(nums[i]), &e);
              CY_ASSERT(v);
              char *out = json_dump(v);
              CY_ASSERT(out);
              CY_ASSERT_STR(out, nums[i]);
              json *w = json_parse(&a, out, strlen(out), &e);
              CY_ASSERT(w && w->number == v->number);
              free(out);
              arena_free(&a);
          }
      }
      T
    expect: ok
  - name: the tool prints compact text
    run: |
      printf '[1, {"a": [true, null]}, "x"]' | cy-run /home/learner/lab/parsing/json-dump
    expect: '[1,{"a":[true,null]},"x"]'
solution: |
  cd /home/learner/lab/parsing/json-dump
  cat > json_dump.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include "json.h"

  typedef struct {
      char  *data;
      size_t len;
      size_t cap;
      bool   failed;   /* set once an allocation fails; later appends are ignored */
  } buf;

  static void put(buf *b, const char *s, size_t n) {
      if (b->failed) return;
      if (b->len + n + 1 > b->cap) {
          size_t cap = b->cap ? b->cap : 64;
          while (cap < b->len + n + 1) cap *= 2;
          char *d = realloc(b->data, cap);
          if (!d) { b->failed = true; return; }
          b->data = d;
          b->cap = cap;
      }
      memcpy(b->data + b->len, s, n);
      b->len += n;
      b->data[b->len] = '\0';
  }

  static void put_str(buf *b, const char *s) { put(b, s, strlen(s)); }

  static void dump_string(buf *b, const char *s, size_t n) {
      put_str(b, "\"");
      for (size_t i = 0; i < n; i++) {
          unsigned char c = (unsigned char)s[i];
          switch (c) {
          case '"':  put_str(b, "\\\""); break;
          case '\\': put_str(b, "\\\\"); break;
          case '\n': put_str(b, "\\n");  break;
          case '\r': put_str(b, "\\r");  break;
          case '\t': put_str(b, "\\t");  break;
          case '\b': put_str(b, "\\b");  break;
          case '\f': put_str(b, "\\f");  break;
          default:
              if (c < 0x20) {
                  char esc[8];
                  snprintf(esc, sizeof esc, "\\u%04x", c);
                  put_str(b, esc);
              } else {
                  put(b, (const char *)&c, 1);
              }
          }
      }
      put_str(b, "\"");
  }

  static void dump_number(buf *b, double d) {
      char tmp[40];
      for (int digits = 15; digits <= 17; digits++) {   /* the fewest digits that read back equal */
          snprintf(tmp, sizeof tmp, "%.*g", digits, d);
          if (strtod(tmp, nullptr) == d) break;
      }
      put_str(b, tmp);
  }

  static void dump_value(buf *b, const json *v) {
      switch (v->kind) {
      case JSON_NULL:   put_str(b, "null"); break;
      case JSON_BOOL:   put_str(b, v->boolean ? "true" : "false"); break;
      case JSON_NUMBER: dump_number(b, v->number); break;
      case JSON_STRING: dump_string(b, v->string.data, v->string.len); break;
      case JSON_ARRAY:
          put_str(b, "[");
          for (const json *c = v->first; c; c = c->next) {
              if (c != v->first) put_str(b, ",");
              dump_value(b, c);
          }
          put_str(b, "]");
          break;
      case JSON_OBJECT:
          put_str(b, "{");
          for (const json *c = v->first; c; c = c->next) {
              if (c != v->first) put_str(b, ",");
              dump_string(b, c->key, c->key_len);
              put_str(b, ":");
              dump_value(b, c);
          }
          put_str(b, "}");
          break;
      }
  }

  char *json_dump(const json *v) {
      buf b = { nullptr, 0, 0, false };
      dump_value(&b, v);
      if (b.failed) { free(b.data); return nullptr; }
      return b.data;
  }
  C
  gcc -std=c23 -Wall -Wextra arena.c json.c json_string.c json_dump.c main.c -lm -o prog
  printf '[1, {"a": [true, null]}, "x"]' | ./prog
```

## Bound the nesting

```task
id: json-depth
title: Add the nesting limit
goal: |
  In `~/lab/parsing/json-depth`, the parser works but has no nesting limit: a document of a
  million `[` overflows the stack. In `parse_value` (`json.c`), where it handles `{` and `[`,
  refuse to go deeper than `JSON_MAX_DEPTH` (256) levels of arrays and objects. When the next
  open bracket would be level 257, call `fail(ps, ps->p, "nesting too deep")` and return
  `nullptr`. Count the depth with `ps->depth`, and put it back when the container is finished,
  so that many siblings at one level never add up.

  Check it with
  `awk 'BEGIN{for(i=0;i<100000;i++)printf "["}' | ./prog`, which should print
  `1:257: error: nesting too deep` instead of crashing.
hints:
  - "Before calling `parse_object` or `parse_array`, check `ps->depth >= JSON_MAX_DEPTH`, then do `ps->depth++`."
  - "After the call returns, `ps->depth--`, whether it succeeded or not, and only then return the value."
folder: /home/learner/lab/parsing/json-depth
setup: |
  @include shared/json.sh
  prepare_json /home/learner/lab/parsing/json-depth depth
checks:
  - name: a million open brackets is an error, not a crash
    run: |
      cy-test /home/learner/lab/parsing/json-depth <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include <string.h>
      #include "json.h"
      CY_TEST(deep) {
          size_t n = 1000000;
          char *s = malloc(n + 1);
          CY_ASSERT(s);
          memset(s, '[', n);
          s[n] = '\0';
          arena a = arena_new(1 << 16);
          json_error e;
          json *v = json_parse(&a, s, n, &e);
          CY_ASSERT(v == nullptr);
          CY_ASSERT_STR(e.msg, "nesting too deep");
          CY_ASSERT_EQ(e.col, JSON_MAX_DEPTH + 1);
          arena_free(&a);
          free(s);
      }
      T
    expect: ok
  - name: exactly the limit is allowed, one more is not, siblings do not add up
    run: |
      cy-test /home/learner/lab/parsing/json-depth <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include <string.h>
      #include "json.h"
      static json *nest(arena *a, int depth, json_error *e) {
          char *s = malloc((size_t)depth * 2 + 1);
          memset(s, '[', (size_t)depth);
          memset(s + depth, ']', (size_t)depth);
          s[depth * 2] = '\0';
          json *v = json_parse(a, s, strlen(s), e);
          free(s);
          return v;
      }
      CY_TEST(limit) {
          arena a = arena_new(1 << 16);
          json_error e;
          CY_ASSERT(nest(&a, JSON_MAX_DEPTH, &e) != nullptr);
          CY_ASSERT(nest(&a, JSON_MAX_DEPTH + 1, &e) == nullptr);
          CY_ASSERT_STR(e.msg, "nesting too deep");
          /* the depth counter comes back down: thousands of siblings are not nesting */
          size_t n = 2000;
          char *s = malloc(n * 5 + 3);
          char *p = s;
          *p++ = '[';
          for (size_t i = 0; i < n; i++) { memcpy(p, "[{}],", 5); p += 5; }
          p[-1] = ']';
          *p = '\0';
          json *v = json_parse(&a, s, strlen(s), &e);
          CY_ASSERT(v);
          CY_ASSERT_EQ(json_len(v), n);
          free(s);
          arena_free(&a);
      }
      T
    expect: ok
  - name: the tool reports the depth error
    run: |
      awk 'BEGIN{for(i=0;i<100000;i++)printf "["}' | cy-run /home/learner/lab/parsing/json-depth
    expect: "1:257: error: nesting too deep"
solution: |
  cd /home/learner/lab/parsing/json-depth
  sed -i 's/^        json \*v = c == .{. ? parse_object(ps) : parse_array(ps);$/        if (ps->depth >= JSON_MAX_DEPTH) { fail(ps, ps->p, "nesting too deep"); return nullptr; }\n        ps->depth++;\n&\n        ps->depth--;/' json.c
  gcc -std=c23 -Wall -Wextra arena.c json.c json_string.c json_dump.c main.c -lm -o prog
  awk 'BEGIN{for(i=0;i<100000;i++)printf "["}' | ./prog
```

````mistakes
**Leaving the depth limit out.** The parser works on every ordinary document and falls over on
a hostile one, with no message from the program, only from the operating system or a sanitizer.
Build the version without the guard under the AddressSanitizer and feed it a hundred thousand
brackets:

```console
$ gcc -std=c23 -g -fsanitize=address arena.c json.c json_string.c json_dump.c main.c -lm -o prog
$ awk 'BEGIN{for(i=0;i<100000;i++)printf "["}' | ./prog
AddressSanitizer:DEADLYSIGNAL
=================================================================
==84002==ERROR: AddressSanitizer: stack-overflow on address 0x7ffdd3293ff8 (pc 0x559d37ada5dd bp 0x7ffdd3294040 sp 0x7ffdd3293ff0 T0)
    #0 0x559d37ada5dd in arena_alloc /home/learner/cap/l6d/arena.c:28
    #1 0x559d37adabfd in new_json /home/learner/cap/l6d/json.c:30
    #2 0x559d37adb919 in parse_array /home/learner/cap/l6d/json.c:98
    #3 0x559d37adb9dd in parse_value /home/learner/cap/l6d/json.c:171
    #4 0x559d37adb9dd in parse_array /home/learner/cap/l6d/json.c:105
```

Without the sanitizer the same run is a plain segmentation fault, which is how a fuzzer or an
attacker first meets it. The two frames `parse_array` and `parse_value` alternate down the
trace, one pair per bracket. Any parser that recurses on its input needs a depth bound, or an
explicit stack of its own.

**Trusting `strtod` to validate.** Calling `strtod` straight on the input accepts `0x1F`, `inf`,
`nan`, `+7` and `010`, none of which is JSON, and the parser then holds data the format forbids
and every other parser rejects. Validate the grammar yourself, then convert.
````
