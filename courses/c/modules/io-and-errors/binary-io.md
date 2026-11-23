---
id: binary-io
title: Binary files
summary: "fread and fwrite move raw bytes, not text, so a value written on one machine reads back only if the byte order, type sizes and struct padding match. This lesson shows the bytes on disk and the portable way to write them."
minutes: 16
objectives:
  - Write and read raw values with fwrite and fread, and check their element counts
  - Read a file's bytes with od and explain the little-endian layout you see
  - Know why writing a struct directly is not portable, and serialize fields instead
sources:
  - title: "cppreference: fread"
    url: https://en.cppreference.com/w/c/io/fread
  - title: "cppreference: fwrite"
    url: https://en.cppreference.com/w/c/io/fwrite
  - title: "Modern C, 3rd edition: Byte-wise copying and representation"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "od(1) manual page"
    url: https://man7.org/linux/man-pages/man1/od.1.html
    kind: reference
    note: How to dump a file's bytes in hex, decimal or other formats to see exactly what you wrote.
---

A text file stores the number 1000 as the four characters `1`, `0`, `0`, `0`. A binary file
stores it as the four bytes of the machine's `uint32_t`, exactly as they sit in memory.
Binary is smaller and needs no parsing, which is why on-disk formats, caches and network
protocols use it, but it trades that speed for a hard rule. The bytes mean something only if
the reader agrees with the writer about their size and order. `fwrite` copies bytes from
memory to a stream and `fread` copies them back, and this lesson is about what those bytes
are.

## A round trip

In `roundtrip.c`, three 32-bit values are written to a file opened in *binary mode*, the
`b` in `"wb"`, then read back into a fresh array:

```c
#include <stdio.h>
#include <stdint.h>

int main(void) {
    uint32_t out[3] = { 0x01020304u, 1000u, 65535u };

    FILE *w = fopen("vals.bin", "wb");
    if (!w) return 1;
    fwrite(out, sizeof out[0], 3, w);     /* element size, then element count */
    fclose(w);

    uint32_t in[3];
    FILE *r = fopen("vals.bin", "rb");
    if (!r) return 1;
    size_t got = fread(in, sizeof in[0], 3, r);
    fclose(r);

    printf("read %zu values: %u %u %u\n", got, in[0], in[1], in[2]);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra roundtrip.c -o roundtrip
$ ./roundtrip
read 3 values: 16909060 1000 65535
```

Both functions take the element size and the element count as two separate arguments, and
return the number of elements transferred, not bytes. `fread`'s return is how you detect a
short read. Ask for 3 and get fewer, and the file was truncated or an error happened. The
value `16909060` is `0x01020304` in decimal, so the round trip is exact.

## Looking at the bytes

The point of binary is the layout, and `od`, octal dump despite the name, shows it. `-An`
drops the address column, and `-tx1` prints one byte at a time in hex:

```console
$ od -An -tx1 vals.bin
 04 03 02 01 e8 03 00 00 ff ff 00 00
```

Read the first four bytes, `04 03 02 01`. The value was `0x01020304`, whose most significant
byte is `01`, yet `01` is written last. This machine is *little-endian*, which means it stores
the least significant byte first. The next four, `e8 03 00 00`, are 1000, `0x000003E8`, the
same way, and `ff ff 00 00` is 65535. Ask `od` to read the file back as 32-bit decimals, and
the order comes right again, because `od` reads with the machine's byte order too:

```console
$ od -An -tu4 vals.bin
   16909060       1000      65535
```

Little-endian is what x86-64 and Arm64 Linux use. A file written here and read on a
big-endian machine would see `0x01020304` as `0x04030201`. That is why binary formats specify
a byte order, and portable code converts to it explicitly instead of dumping whatever the
host happens to use.

## Why not just write the struct

It is tempting to give a record a `struct` and `fwrite` the whole thing. The trap is that a
struct is not only its fields. The compiler inserts *padding* so that each field lands on its
natural alignment, and those padding bytes go to disk too. A one-byte tag followed by a
four-byte length is not five bytes, as `padding.c` shows:

```c
#include <stdio.h>
#include <stdint.h>

struct header {
    uint8_t  kind;      /* 1 byte  */
    uint32_t length;    /* 4 bytes, but needs 4-byte alignment */
};

int main(void) {
    printf("sizeof(struct header) = %zu\n", sizeof(struct header));
    struct header h = { .kind = 7, .length = 1000 };
    FILE *w = fopen("hdr.bin", "wb");
    fwrite(&h, sizeof h, 1, w);
    fclose(w);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra padding.c -o padding
$ ./padding
sizeof(struct header) = 8
$ od -An -tx1 hdr.bin
 07 00 00 00 e8 03 00 00
```

That is eight bytes, not five, `07` for `kind`, then three padding bytes the compiler added
to align `length`, then `e8 03 00 00` for 1000. The padding's size and position are the
compiler's choice, so another compiler, or the same one on another target, can lay the struct
out differently, and the file stops being readable. The padding bytes happen to print as `00`
here, but they belong to no field, and in a struct filled in field by field they can hold
leftover stack bytes, which then go to disk. The portable habit is to write each field
deliberately, in a fixed order and a known byte order, instead of trusting the memory image.
The task has you do exactly that for an array of fixed-width integers, where there is no
padding to worry about.

```warning
Binary mode, `"rb"` and `"wb"`, matters where `"r"` and `"w"` translate line endings, most
notably on Windows, which would corrupt binary data. On Linux the two modes behave the same,
but write the `b` anyway, because it documents intent and keeps the code portable.
```

## Check yourself

```quiz
id: od-endianness
question: "A program does `uint32_t v = 0xDEADBEEF; fwrite(&v, 4, 1, f);` on 64-bit Linux, x86-64 or Arm. What does `od -An -tx1` show for those four bytes?"
options:
  - text: "`ef be ad de`"
    correct: true
    why: Little-endian stores the least significant byte first, so 0xEF leads and 0xDE trails.
  - text: "`de ad be ef`"
    why: That is big-endian order. Both are little-endian, so the bytes are reversed on disk.
  - text: "`ed ae db fe`"
    why: The nibbles within a byte are not reversed. Only the byte order changes, giving ef be ad de.
  - text: "It is stored as the text `DEADBEEF`."
    why: fwrite copies the raw 4 bytes of the integer, not a hex string, and text would be 8 bytes of ASCII.
explain: "On a little-endian machine the least significant byte is written first, so `0xDEADBEEF` becomes `ef be ad de`."
```

```quiz
id: fread-count
question: "`fread(buf, sizeof(int), 10, f)` is called on a file holding only 6 ints. What does it return, and what is in `buf`?"
options:
  - text: "It returns 6, the first 6 ints of `buf` are filled, and the rest are untouched."
    correct: true
    why: fread returns the number of complete elements it read, 6, and writes only those. A short read is not an error.
  - text: "It returns 10 and zero-fills the missing 4 elements."
    why: fread neither pads nor zero-fills, and it returns the count it read, here 6.
  - text: "It returns 24, the number of bytes read."
    why: The return is a count of elements, 6, not bytes. The element size is the second argument, not the unit of the result.
  - text: "It returns -1 to signal the file was too short."
    why: A short read is not an error. fread returns the smaller count, and you compare it to what you asked for.
explain: "`fread` returns the number of whole elements read. Asking for 10 but finding 6 returns 6, which is how you detect a short or truncated file."
```

## Build it yourself

```task
id: u32-store
title: Save and load an array of integers
goal: |
  In `~/lab/io-and-errors/store`, implement two functions in `store.c` declared in
  `store.h`:

  - `int save_u32(const char *path, const uint32_t *vals, size_t n)` writes the `n`
    values to `path` as raw bytes and returns 0, or -1 if the file could not be opened.
  - `long load_u32(const char *path, uint32_t *out, size_t cap)` reads up to `cap`
    values from `path` into `out` and returns how many it read, or -1 if the file could
    not be opened.

  Use `fwrite` and `fread` with an element size of `sizeof(uint32_t)`. The hidden test
  saves an array, loads it back, and checks the values and the count match.
hints:
  - "`fopen(path, \"wb\")` then `fwrite(vals, sizeof(uint32_t), n, f)`, and return -1 if fopen gave NULL."
  - "`fread(out, sizeof(uint32_t), cap, f)` returns the element count, so return it as a `long`."
  - "Close the file in both functions, and return -1 before touching a NULL `FILE *`."
folder: /home/learner/lab/io-and-errors/store
setup: |
  mkdir -p /home/learner/lab/io-and-errors/store
  cd /home/learner/lab/io-and-errors/store
  [ -f store.h ] || cat > store.h <<'H'
  #ifndef STORE_H
  #define STORE_H
  #include <stddef.h>
  #include <stdint.h>
  int  save_u32(const char *path, const uint32_t *vals, size_t n);
  long load_u32(const char *path, uint32_t *out, size_t cap);
  #endif
  H
  [ -f store.c ] || cat > store.c <<'C'
  #include <stdio.h>
  #include "store.h"

  int save_u32(const char *path, const uint32_t *vals, size_t n) {
      (void)path; (void)vals; (void)n;
      return -1;   /* TODO: write the values as raw bytes */
  }

  long load_u32(const char *path, uint32_t *out, size_t cap) {
      (void)path; (void)out; (void)cap;
      return -1;   /* TODO: read the values back */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "store.h"

  int main(void) {
      uint32_t v[3] = { 10, 1000, 65535 };
      save_u32("out.bin", v, 3);
      uint32_t back[3];
      long n = load_u32("out.bin", back, 3);
      printf("loaded %ld\n", n);
      return 0;
  }
  C
checks:
  - name: a saved array loads back byte-for-byte
    run: |
      cy-test /home/learner/lab/io-and-errors/store <<'T'
      #include <cy/assert.h>
      #include "store.h"
      CY_TEST(round_trip) {
          uint32_t in[4] = { 0x01020304u, 0u, 1000u, 65535u };
          CY_ASSERT_EQ(save_u32("t.bin", in, 4), 0);
          uint32_t out[4] = { 0 };
          CY_ASSERT_EQ(load_u32("t.bin", out, 4), 4);
          for (int i = 0; i < 4; i++)
              CY_ASSERT_EQ(out[i], in[i]);
      }
      CY_TEST(missing_file) {
          uint32_t out[1];
          CY_ASSERT_EQ(load_u32("no_such.bin", out, 1), -1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/io-and-errors/store
  cat > store.c <<'C'
  #include <stdio.h>
  #include "store.h"

  int save_u32(const char *path, const uint32_t *vals, size_t n) {
      FILE *f = fopen(path, "wb");
      if (!f) return -1;
      fwrite(vals, sizeof(uint32_t), n, f);
      fclose(f);
      return 0;
  }

  long load_u32(const char *path, uint32_t *out, size_t cap) {
      FILE *f = fopen(path, "rb");
      if (!f) return -1;
      size_t got = fread(out, sizeof(uint32_t), cap, f);
      fclose(f);
      return (long)got;
  }
  C
  cy-build .
```

````mistakes
A subtle `fwrite` and `fread` bug is passing the whole array's size as the element size.
`sizeof vals` is the size of the array, not of one element, so `fwrite(vals, sizeof vals, 3,
f)` tries to move three whole arrays and reads far past the end. Here is `oversize.c`, and the
run below is from an Arm64 machine, so the addresses look different from x86-64:

```c
#include <stdint.h>
#include <stdio.h>

int main(void) {
    uint32_t vals[3] = { 0x01020304, 1000, 65535 };
    FILE *f = fopen("vals.bin", "wb");
    if (f == nullptr) return 1;
    fwrite(vals, sizeof vals, 3, f);    /* sizeof vals is the whole array, 12, not 4 */
    fclose(f);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -fsanitize=address -g oversize.c -o oversize
$ ./oversize
=================================================================
==24683==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbffa04f002c at pc 0xffffa2a0f45c bp 0xffffe23874f0 sp 0xffffe2386cd0
READ of size 36 at 0xfbffa04f002c thread T0
    #0 0xffffa2a0f458 in fwrite ../../../../src/libsanitizer/sanitizer_common/sanitizer_common_interceptors.inc:1151
    #1 0xaaaac22a0e94 in main /home/learner/bin/oversize.c:8
…
  This frame has 1 object(s):
    [32, 44) 'vals' (line 5) <== Memory access at offset 44 overflows this variable
…
```

The array is 12 bytes, three `uint32_t`, but the bad call read 36. AddressSanitizer's
`fwrite` checks the whole range before passing it on, which is why frame `#0` is inside the
sanitizer's own source. The cut lines are the C library frames, the shadow memory dump and its
legend. The frame section names the variable the read ran past, `vals` from line 5, which
covers offsets 32 to 44 of `main`'s frame. Without ASan the extra bytes would be silent garbage
written to disk. The rule is simple. The element size is `sizeof` one element, and the count
is how many, so write `fwrite(vals, sizeof vals[0], 3, f)` or
`fwrite(vals, sizeof(uint32_t), 3, f)`, never `sizeof vals`.
````
