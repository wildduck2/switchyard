---
id: string-views
title: Pointer-and-length views
summary: Pass text as a pointer and a length instead of a NUL-terminated string, so you can name a slice of a buffer without copying it, and handle bytes that have no terminator at all.
minutes: 16
objectives:
  - Pass text as a pointer and a length, and print it with the %.*s precision
  - Use memchr, memcmp and the counted functions on data that has no NUL
  - Make an owning copy of a view with strdup when the bytes must outlive the buffer
sources:
  - title: "cppreference: memchr"
    url: https://en.cppreference.com/w/c/string/byte/memchr
  - title: "Modern C, 3rd edition: Character strings"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "strdup(3) manual page"
    url: https://man7.org/linux/man-pages/man3/strdup.3.html
resources:
  - title: "cppreference: Null-terminated byte strings"
    url: https://en.cppreference.com/w/c/string/byte
    kind: reference
    note: The counted functions (memchr, memcmp, memcpy) listed beside their NUL-walking cousins.
---

A NUL-terminated string has two limits. It cannot contain a zero byte, so it cannot
hold arbitrary binary data, and naming a piece of a larger buffer means either copying
it out or scribbling a terminator into the middle of the original. The way past both
is a **string view**: a pointer to the first byte and a separate length, carried
together. The view borrows the bytes where they already sit and says how many there
are, with no terminator required and no copy made. Parsers, network code and text
editors are built almost entirely out of views. This lesson is how to pass and use
one.

## A pointer and a length

A view is just two values. A function that takes one takes a `const char *` and a
`size_t`, and prints it with `printf`'s `%.*s`, which takes a maximum length and a
pointer and stops at the length instead of at a NUL:

```c
#include <stdio.h>
#include <string.h>

/* a view: a pointer to the first byte and a length, with no NUL anywhere.
   It can name a slice of a larger buffer without copying or terminating it. */
void print_field(const char *data, size_t len) {
    printf("%zu bytes: [%.*s]\n", len, (int)len, data);
}

int main(void) {
    /* one network buffer holding three fields back to back, no separators */
    char buf[] = "GET/index.html HTTP/1.1";

    print_field(buf, 3);          /* "GET" */
    print_field(buf + 3, 11);     /* "/index.html" */
    print_field(buf + 15, 8);     /* "HTTP/1.1" */
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra view.c -o view
$ ./view
3 bytes: [GET]
11 bytes: [/index.html]
8 bytes: [HTTP/1.1]
```

Each call names a different slice of the same buffer: a pointer into `buf` and a count.
Nothing was copied and no terminators were written, yet three fields came out of one
array. `%.*s` is the tool that makes a view printable: the `*` reads the length from
the argument list, `(int)len`, and prints exactly that many bytes starting at `data`.

## The counted functions work without a terminator

The `str...` functions all walk to a NUL, so they are useless on data that has none.
For every one there is a counted cousin in `<string.h>` that takes a byte count
instead. **`memchr`** finds a byte within `n` bytes, **`memcmp`** compares `n` bytes,
and `memcpy` copies `n` bytes, none of them looking for a terminator:

```c
#include <stdio.h>
#include <string.h>

int main(void) {
    /* a chunk read from a socket: not NUL-terminated, length known separately */
    char chunk[] = {'r', 'e', 'd', ',', 'g', 'r', 'e', 'e', 'n'};
    size_t len = sizeof chunk;

    /* memchr searches a fixed number of bytes and never needs a terminator */
    const char *comma = memchr(chunk, ',', len);
    if (comma) {
        size_t first = (size_t)(comma - chunk);
        printf("first token: [%.*s]\n", (int)first, chunk);
        printf("rest:        [%.*s]\n", (int)(len - first - 1), comma + 1);
    }
    /* memcmp compares a fixed count, with no stop at a NUL */
    printf("starts with \"red\"? %d\n", memcmp(chunk, "red", 3) == 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra chunk.c -o chunk
$ ./chunk
first token: [red]
rest:        [green]
starts with "red"? 1
```

`chunk` has no terminator anywhere; its length lives in `len`. `memchr` finds the
comma by scanning exactly `len` bytes, and the two views that result, `red` and
`green`, are printed by length. `memcmp(chunk, "red", 3)` tests the first three bytes
without caring that `chunk` is not a string. When you are holding a pointer and a
length, reach for the `mem...` functions, not the `str...` ones.

## Keeping a view's bytes: strdup

A view is a loan. It is valid only while the buffer it points into is alive and
unchanged; store the pointer, let the buffer be reused for the next packet, and the
view now describes different bytes. When a slice must outlive its buffer, copy it into
memory of its own. For a NUL-terminated string the shortcut is **`strdup`**, which
allocates exactly enough and copies the string in:

```c
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

int main(void) {
    const char *src = "session-token";

    /* strdup allocates exactly strlen(src)+1 bytes and copies the string in.
       The caller owns that memory and must free it. */
    char *copy = strdup(src);
    if (!copy) return 1;

    printf("copy = %s (%zu bytes owned)\n", copy, strlen(copy) + 1);
    free(copy);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra dup.c -o dup
$ ./dup
copy = session-token (14 bytes owned)
```

`strdup` allocates on the heap, so the copy survives after the original buffer is
gone, and the caller owns it: every `strdup` needs a matching `free`, as shown here.
That allocation is your first contact with the heap; `malloc`, `free` and who owns
what get their own module two along, so for now take `strdup` as a copy you must
`free` and nothing more.

## Check yourself

```quiz
id: star-s
question: "`char b[] = \"abcdef\";` What does `printf(\"%.*s\\n\", 3, b + 1);` print?"
options:
  - text: "`bcd`"
    correct: true
    why: "`%.*s` prints at most 3 bytes starting at b+1, which are b, c, d."
  - text: "`abc`"
    why: The pointer is b+1, so printing starts at the second character, not the first.
  - text: "`abcdef`"
    why: The precision 3 caps the output at three bytes, not the whole string.
  - text: "`bcdef`"
    why: The `3` limits it to three bytes; it does not run to the terminator.
explain: "`%.*s` takes a length and a pointer and prints that many bytes: 3 bytes from b+1 is `bcd`, no terminator needed."
```

```quiz
id: mem-vs-str
question: You hold a buffer of bytes and a length, and the bytes may include a zero. Which finds the first comma?
options:
  - text: "`memchr(buf, ',', len)`"
    correct: true
    why: memchr scans exactly len bytes and does not stop at a zero byte, so it works on arbitrary data.
  - text: "`strchr(buf, ',')`"
    why: strchr stops at the first NUL, so an embedded zero would end the search early and a missing terminator runs off the end.
  - text: "`strtok(buf, \",\")`"
    why: strtok needs a NUL-terminated string and modifies it; it is wrong for a counted buffer that may hold zeros.
  - text: "`strstr(buf, \",\")`"
    why: strstr also walks to a NUL and cannot handle embedded zeros or a missing terminator.
explain: "On counted data that may contain zero bytes, use the `mem...` functions. The `str...` functions assume a terminator and stop at the first zero."
```

```quiz
id: view-lifetime
question: A function returns a view (`const char *` and length) into a local `char buf[256]` it filled. What is wrong?
options:
  - text: The view points into `buf`, which is destroyed when the function returns, so it dangles.
    correct: true
    why: A view borrows its bytes; when the buffer's lifetime ends, the pointer refers to memory that is no longer valid.
  - text: Nothing; the length makes the view safe to return.
    why: The length does not keep the bytes alive; the pointer still refers to a destroyed local.
  - text: Nothing, as long as the buffer was NUL-terminated.
    why: Termination is irrelevant; the storage itself is gone after the function returns.
  - text: The view should have used `int` for the length, not `size_t`.
    why: The type of the length is not the problem; the lifetime of the pointed-to bytes is.
explain: "A view is only valid while the bytes it points to live. To return text from a function, copy it (for example with strdup) so it outlives the local buffer."
```

## Build it yourself

```task
id: field-len
title: Measure a field up to a separator
goal: |
  In `~/lab/arrays-and-strings/field`, finish `field_len()` in `field.c`. Given a
  view (`data` and `len`) and a separator byte `sep`, it returns the length of the
  first field: the number of bytes before the first `sep`, or `len` if `sep` does not
  appear. The data is not NUL-terminated, so use `memchr`, not `strchr`. The starter
  returns 0.
hints:
  - "`memchr(data, sep, len)` returns a pointer to the first `sep` within `len` bytes, or NULL."
  - "If it returns a pointer `p`, the field length is `p - data`; if it returns NULL, the whole view is one field, so return `len`."
folder: /home/learner/lab/arrays-and-strings/field
setup: |
  mkdir -p /home/learner/lab/arrays-and-strings/field
  cd /home/learner/lab/arrays-and-strings/field
  [ -f field.h ] || cat > field.h <<'H'
  #include <stddef.h>
  size_t field_len(const char *data, size_t len, char sep);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "field.h"
  int main(void) {
      char buf[] = {'r','e','d',',','g','r','e','e','n'};
      printf("%zu\n", field_len(buf, sizeof buf, ','));
      return 0;
  }
  M
  [ -f field.c ] || cat > field.c <<'C'
  #include <string.h>
  #include "field.h"

  size_t field_len(const char *data, size_t len, char sep) {
      (void)data; (void)len; (void)sep;
      return 0;   /* TODO: bytes before the first sep, or len if none */
  }
  C
checks:
  - name: field length is correct with, without, and at the edges of the separator
    run: |
      cy-test /home/learner/lab/arrays-and-strings/field <<'T'
      #include <cy/assert.h>
      #include "field.h"
      CY_TEST(lengths) {
          char a[] = {'r','e','d',',','g','r','e','e','n'};
          CY_ASSERT_EQ(field_len(a, sizeof a, ','), 3);
          char b[] = {'o','n','l','y'};
          CY_ASSERT_EQ(field_len(b, sizeof b, ','), 4);   /* no sep: whole view */
          char c[] = {',','x'};
          CY_ASSERT_EQ(field_len(c, sizeof c, ','), 0);   /* sep first: empty field */
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/arrays-and-strings/field
  cat > field.c <<'C'
  #include <string.h>
  #include "field.h"

  size_t field_len(const char *data, size_t len, char sep) {
      const char *p = memchr(data, sep, len);
      return p ? (size_t)(p - data) : len;
  }
  C
  cy-build .
```

````mistakes
A fixed-width `char` array that is meant to hold exactly N characters, with no
terminator, trips a C23 warning if you initialize it from a string literal of the same
width. Both compilers flag it, since the NUL silently does not fit:

```console
$ gcc -std=c23 -Wall -Wextra tag.c -o tag
tag.c: In function 'main':
tag.c:5:19: warning: initializer-string for array of 'char' truncates NUL terminator but destination lacks 'nonstring' attribute (4 chars into 3 available) [-Wunterminated-string-initialization]
    5 |     char tag[3] = "red";   /* the NUL does not fit; tag is not NUL-terminated */
      |                   ^~~~~
```

Clang says the same with its own wording:

```console
$ clang -std=c23 -Wall -Wextra tag.c -o tag
tag.c:5:19: warning: initializer-string for character array is too long, array size is 3 but initializer has size 4 (including the null terminating character); did you mean to use the 'nonstring' attribute? [-Wunterminated-string-initialization]
    5 |     char tag[3] = "red";   /* the NUL does not fit; tag is not NUL-terminated */
      |                   ^~~~~
1 warning generated.
```

If you truly want a fixed-width, non-terminated field, that is a view, so track its
length separately and use the `mem...` functions on it, never `strlen` or `%s`, which
would read past the three bytes looking for a terminator that is not there.
````
