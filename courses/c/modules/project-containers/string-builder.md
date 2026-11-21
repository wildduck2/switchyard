---
id: string-builder
title: "A string builder"
summary: "Assemble a string from many small pieces without a reallocation per piece, and keep it NUL-terminated at every step so it is always a valid C string to hand out."
minutes: 16
objectives:
  - Append to a buffer that grows amortized, not once per piece
  - Keep the buffer NUL-terminated after every append so it is always a usable C string
  - Reserve room for the content plus the terminator, and never for just the content
sources:
  - title: "cppreference: strlen"
    url: https://en.cppreference.com/w/c/string/byte/strlen
  - title: "Modern C, 3rd edition: Character strings"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: null-terminated byte strings"
    url: https://en.cppreference.com/w/c/string/byte
resources:
  - title: "Effective C, 2nd edition: Strings"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: How C strings and their terminator work, and the bugs that follow from forgetting it.
---

Building a string piece by piece is where a lot of C programs waste time and memory.
Concatenating with `strcat` in a loop re-scans the whole string on every call to find its end,
and growing with a fresh `malloc` and copy per piece is worse. A *string builder* fixes both.
It owns a growing buffer, remembers its own length so it never re-scans, and doubles its
capacity so that appending many pieces costs little. It is the vector's idea applied to text,
with one extra obligation C imposes. The result must stay a valid *C string*, a run of bytes
ended by a `'\0'`.

## The terminator is not optional

A C string is only as long as the bytes before its first `'\0'`. Functions like `printf("%s")`
and `strlen` read forward until they hit that byte, so a buffer that holds `"GET"` without a
terminator after it is not the string `"GET"`. It is the start of a read that runs off into
whatever follows in memory. The string builder's core promise is that after every append,
`s->data[s->len]` is `'\0'`, so `sb_str` can hand the buffer straight to any function that
expects a C string.

```text
after appending "GET" then ' ':

data -> [ 'G' ][ 'E' ][ 'T' ][ ' ' ][ '\0' ][  ?  ] ...
          0      1      2      3      4=len
cap = 8, so there is room for the NUL at index len and more to come
```

The fields mirror the vector's, `data`, `len` for the bytes before the NUL, and `cap` for the
bytes allocated. The difference is that `cap` must always leave room for one byte beyond `len`,
the terminator, which the content length alone never accounts for.

## Reserve for content plus one

Every append first makes sure the buffer can hold the new bytes and the terminator, then
copies and terminates again:

```c
/* ensure room for `need` more bytes plus the NUL */
static bool sb_reserve(sb *s, size_t need) {
    if (s->data && s->len + need + 1 <= s->cap) return true;
    size_t ncap = s->cap ? s->cap : 8;
    while (s->len + need + 1 > ncap) ncap *= 2;
    char *nd = realloc(s->data, ncap);
    if (!nd) return false;
    s->data = nd;
    s->cap = ncap;
    s->data[s->len] = '\0';
    return true;
}

bool sb_append(sb *s, const char *str) {
    size_t n = strlen(str);
    if (!sb_reserve(s, n)) return false;
    memcpy(s->data + s->len, str, n);
    s->len += n;
    s->data[s->len] = '\0';
    return true;
}
```

The `+ 1` in `sb_reserve` is the heart of the lesson. The buffer must fit `len + need` content
bytes and the `'\0'` after them, so the capacity check is against `len + need + 1`. Leave the
`+ 1` out, and an append that fills the buffer exactly writes its terminator one byte past the
allocation. The loop doubles the new capacity until it is large enough and only then calls
`realloc`, so a long append grows the buffer in one step. And `sb_str` returns `""` instead of
`nullptr` when nothing has been appended, so a caller can always print it. This lesson's demo
`main.c` appends five pieces of a request line:

```c
#include <stdio.h>
#include "containers.h"

int main(void) {
    sb s = sb_new();
    const char *parts[] = { "GET", " ", "/items/42", " ", "HTTP/1.1" };
    for (int i = 0; i < 5; i++) sb_append(&s, parts[i]);
    printf("[%s] len=%zu cap=%zu\n", sb_str(&s), sb_len(&s), s.cap);
    sb_free(&s);
    return 0;
}
```

With your `sb.c` in place, it prints:

```console
$ cy-run /home/learner/lab/project-containers/containers
[GET /items/42 HTTP/1.1] len=22 cap=32
```

Five appends built a 22-byte string in a 32-byte buffer. The first append made 8 bytes, the
third needed 14 and doubled to 16, and the fifth needed 23 and doubled to 32. After every
append the terminator sat at index `len`, 22 at the end, which is why printing it as `%s` stops
exactly where it should.

```quiz
id: reserve-plus-one
question: Why does `sb_reserve` check capacity against `s->len + need + 1` rather than `s->len + need`?
options:
  - text: The buffer must hold the content bytes and the terminating `'\0'` after them, so it needs one byte beyond the content.
    correct: true
    why: The NUL at index `len` is part of what the buffer stores, and without the `+ 1` the terminator can be written one byte past the allocation.
  - text: C requires every allocation to be one byte larger than requested.
    why: There is no such rule. The extra byte is for the string terminator.
  - text: The `+ 1` rounds the capacity up to an even number.
    why: It accounts for the terminator. Capacities here come from doubling.
  - text: It reserves space for a length prefix stored before the string.
    why: This builder stores the length in the struct, not in the buffer, and the extra byte is the NUL.
explain: A C string includes its terminator. The builder stores `len` content bytes plus a `'\0'`, so it must reserve `len + need + 1` bytes or the terminator overflows the block.
```

```quiz
id: what-sb-str-prints
question: "A fresh `sb s = sb_new();` has never been appended to. What does `printf(\"%s\", sb_str(&s));` print?"
options:
  - text: An empty string, because `sb_str` returns `""` when `data` is still `nullptr`.
    correct: true
    why: "`sb_str` substitutes the empty string literal for a null buffer, so printing it is always safe."
  - text: It is undefined behavior, because `data` is `nullptr`.
    why: "`sb_str` guards against exactly this by returning `\"\"`, so the print is well defined."
  - text: It prints `(null)`.
    why: "That can happen when `%s` is handed a null pointer, which is why `sb_str` never returns one."
  - text: It prints garbage until a random `'\0'`.
    why: "`sb_str` returns a valid empty C string, not an uninitialized pointer."
explain: "`sb_str` returns `\"\"` for an empty builder, never `nullptr`, so callers can always treat the result as a printable C string."
```

## Build the string builder

```task
id: implement-sb
title: Implement reserve, append and append_char
goal: |
  In `~/lab/project-containers/containers`, `sb.c` has `sb_new`, `sb_str`, `sb_len` and
  `sb_free` written, but `sb_append` and `sb_append_char` are stubs. Write an `sb_reserve`
  helper and both appends.

  - `sb_reserve(s, need)` makes sure there is room for `need` more bytes plus the terminator.
    It doubles the capacity, starting at 8, until it fits, calls `realloc`, and terminates at
    `len`.
  - `sb_append` reserves for `strlen(str)`, copies the bytes, advances `len` and writes the
    `'\0'`.
  - `sb_append_char` reserves for one byte, stores it, advances `len` and writes the `'\0'`.

  After every append `s->data[s->len]` must be `'\0'`. The hidden tests append many pieces,
  check the length and the terminator, and run under the sanitizers.
hints:
  - "Reserve against `s->len + need + 1`, so the terminator always fits."
  - "`sb_append` copies `strlen(str)` bytes with `memcpy`, then sets `s->data[s->len] = '\\0'`."
  - "Make `sb_reserve` a `static` helper so it is not part of the public interface."
folder: /home/learner/lab/project-containers/containers
setup: |
  @include shared/sb.sh
  prepare_sb
checks:
  - name: the library still builds clean
    run: cy-build /home/learner/lab/project-containers/containers
    expect: ok
  - name: appends grow, stay terminated, and count correctly
    run: |
      cy-test /home/learner/lab/project-containers/containers <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "containers.h"
      CY_TEST(empty_is_a_string) {
          sb s = sb_new();
          CY_ASSERT_STR(sb_str(&s), "");
          CY_ASSERT_EQ(sb_len(&s), 0);
          sb_free(&s);
      }
      CY_TEST(many_appends_stay_terminated) {
          sb s = sb_new();
          for (int i = 0; i < 50; i++) CY_ASSERT(sb_append(&s, "ab"));
          CY_ASSERT_EQ(sb_len(&s), 100);
          CY_ASSERT_EQ(strlen(sb_str(&s)), 100);
          CY_ASSERT(sb_append_char(&s, '!'));
          CY_ASSERT_EQ(sb_str(&s)[100], '!');
          CY_ASSERT_EQ(sb_str(&s)[101], '\0');
          sb_free(&s);
      }
      T
    expect: ok
  - name: no leaks across growth
    run: cy-mem /home/learner/lab/project-containers/containers
    expect: ok
solution: |
  cd /home/learner/lab/project-containers/containers
  cat > sb.c <<'C'
  #include <stdlib.h>
  #include <string.h>
  #include "containers.h"

  sb sb_new(void) {
      return (sb){ .data = nullptr, .len = 0, .cap = 0 };
  }

  static bool sb_reserve(sb *s, size_t need) {
      if (s->data && s->len + need + 1 <= s->cap) return true;
      size_t ncap = s->cap ? s->cap : 8;
      while (s->len + need + 1 > ncap) ncap *= 2;
      char *nd = realloc(s->data, ncap);
      if (!nd) return false;
      s->data = nd;
      s->cap = ncap;
      s->data[s->len] = '\0';
      return true;
  }

  bool sb_append(sb *s, const char *str) {
      size_t n = strlen(str);
      if (!sb_reserve(s, n)) return false;
      memcpy(s->data + s->len, str, n);
      s->len += n;
      s->data[s->len] = '\0';
      return true;
  }

  bool sb_append_char(sb *s, char c) {
      if (!sb_reserve(s, 1)) return false;
      s->data[s->len++] = c;
      s->data[s->len] = '\0';
      return true;
  }

  const char *sb_str(const sb *s) {
      return s->data ? s->data : "";
  }

  size_t sb_len(const sb *s) { return s->len; }

  void sb_free(sb *s) {
      free(s->data);
      s->data = nullptr;
      s->len = s->cap = 0;
  }
  C
  cy-build .
```

````mistakes
Reserve for the content but forget the terminator, checking `s->len + need <= s->cap` instead
of `s->len + need + 1 <= s->cap`, and the code looks right and even works for a while. Then an
append fills the buffer exactly, and writing the `'\0'` at `s->len` lands one byte past the
block. To see it, copy the project with `cp -r ~/lab/project-containers/containers ~/sbbug`,
drop the `+ 1` from the first line of the copy's `sb_reserve`, and replace the copy's `main.c`
with this one:

```c
#include <stdio.h>
#include "containers.h"

int main(void) {
    sb s = sb_new();
    sb_append(&s, "GET /ite");     /* 8 bytes: the first growth makes room for 16 */
    sb_append(&s, "ms/42 HT");     /* 8 more: exactly fills the 16-byte buffer */
    printf("%s\n", sb_str(&s));
    sb_free(&s);
    return 0;
}
```

```console
$ cd ~/sbbug
$ gcc -std=c23 -g -fsanitize=address *.c -o sbbug
$ ./sbbug
=================================================================
==30082==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc1fa7de0020 at pc 0xaaaad0811b34 bp 0xffffc4ff8230 sp 0xffffc4ff8220
WRITE of size 1 at 0xfc1fa7de0020 thread T0
    #0 0xaaaad0811b30 in sb_append /home/learner/sbbug/sb.c:26
    #1 0xaaaad08112d0 in main /home/learner/sbbug/main.c:7
…
0xfc1fa7de0020 is located 0 bytes after 16-byte region [0xfc1fa7de0010,0xfc1fa7de0020)
allocated by thread T0 here:
    #0 0xffffa8ef64e0 in realloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:81
    #1 0xaaaad08118f4 in sb_reserve /home/learner/sbbug/sb.c:13
    #2 0xaaaad0811a2c in sb_append /home/learner/sbbug/sb.c:23
    #3 0xaaaad08112bc in main /home/learner/sbbug/main.c:6
…
```

The first append still grew to 16, because the loop that picks the new size kept its `+ 1`.
The second append found `8 + 8 <= 16`, skipped the growth, copied its 8 bytes, and then line 26
of `sb.c`, `s->data[s->len] = '\0'`, wrote at index 16. "WRITE of size 1, 0 bytes after a
16-byte region" is that terminator going off the end of a buffer filled with 16 content
bytes. The run is from an Arm64 machine, and the cut lines are the C library frames, the
summary and the shadow dump. What the string builder stores is never only the content. It is
the content and the `'\0'`, and the capacity has to be reserved for both.
````
