---
id: physical-memory
title: Physical memory
summary: Carve free RAM into 4 KiB frames and manage them with a free list threaded through the frames themselves.
minutes: 30
objectives:
  - Treat linker symbols as addresses and walk a RAM region in page-sized steps
  - Build a free list that stores its links inside the free frames
  - Hand out zeroed frames and take them back in constant time
sources:
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
  - title: "xv6: a simple, Unix-like teaching operating system"
    url: https://pdos.csail.mit.edu/6.828/2023/xv6/book-riscv-rev3.pdf
  - title: QEMU RISC-V virt machine
    url: https://www.qemu.org/docs/master/system/riscv/virt.html
resources:
  - title: RISC-V privileged specification
    url: https://riscv.org/technical/specifications/
    kind: spec
    note: Section 12.3 defines the 4 KiB page that Sv39 translates.
---

You have written C with `malloc` for the whole earlier course. A kernel cannot call it: `malloc`
is built on something that gives it memory, and the thing that gives it memory is the kernel. The
lowest layer is the **physical memory manager**. It knows which pieces of RAM are in use and hands
out the rest in fixed-size units. The page tables in the next lesson, the process stacks after
that, and the user program's pages all come from it.

## Frames

Memory management hardware thinks in **pages**: 4096 bytes, aligned to 4096. A page of physical
RAM is a **frame**. The kernel will map and protect memory a page at a time, so the allocator hands
out whole frames and nothing smaller; a finer-grained allocator would sit on top.

The linker script already carved out the region. After the stack, `__free_ram` marks a 4096-aligned
address and `__free_ram_end` marks 4 MiB further on:

```text
0x80200000  kernel image  (text, rodata, data, bss)
0x80210090  stack, 64 KiB: __stack_top is the high end
0x80211000  __free_ram       <- 1024 frames of 4 KiB
   ...
0x80611000  __free_ram_end
```

`__free_ram` is a symbol the linker defines, not a variable the program stores. Its **value is its
address**. That is why `kernel.h` declares `extern char __free_ram[]` as an array: using the array
name gives the address, and reading through it gives whatever bytes happen to be there. Writing
`__free_ram` without the `&` or the array form, as if it held a number, is a classic bug.

## The free list

How do you remember which frames are free? The obvious structure is a list of them. The clever part
is where the list lives. A free frame holds nothing the kernel cares about, so the list node can
*be* the frame: the first 8 bytes of a free frame store a pointer to the next free frame. This is an
**intrusive free list**, and it costs no extra memory.

```text
free_list ──▶ frame 0x80211000 ──▶ frame 0x80212000 ──▶ frame 0x80213000 ──▶ 0
              [ next ][.........]  [ next ][.........]   [ next ][.........]
```

Allocation pops the head, freeing pushes onto it, both in constant time and with no search:

```c
#include "kernel.h"

struct frame { struct frame *next; };

static struct frame *free_list;
static uint64_t free_count;

void pmm_free(void *p) {
    struct frame *f = p;
    f->next = free_list;
    free_list = f;
    free_count++;
}

void pmm_init(void) {
    free_list = 0;
    free_count = 0;
    for (char *p = __free_ram_end - PAGE_SIZE; p >= __free_ram; p -= PAGE_SIZE)
        pmm_free(p);
}

void *pmm_alloc(void) {
    struct frame *f = free_list;
    if (!f) return 0;
    free_list = f->next;
    free_count--;
    uint64_t *w = (uint64_t *)f;
    for (int i = 0; i < PAGE_SIZE / 8; i++) w[i] = 0;
    return f;
}

uint64_t pmm_free_count(void) {
    return free_count;
}
```

`pmm_init` pushes frames from the top of the region downward, so the lowest address ends up at the
head and the first `pmm_alloc` returns `__free_ram` itself. Order does not matter for correctness,
but a predictable first frame makes the output below easy to read.

`pmm_alloc` **zeroes** the frame before returning it. This is a kernel's duty, not a nicety: a
frame comes back from `pmm_free` holding whatever the previous owner stored, including secrets,
and a frame that becomes a page table must start with every entry invalid. Zero it once, at the
allocator, and no caller can forget.

The demo `kmain` exercises it: it allocates three frames, frees the middle one after dirtying it,
and asks for another.

```console
$ sh run.sh
free frames: 1024
after 3 allocs: 1021
a=0x80211000 b=0x80212000 c=0x80213000
reused the freed frame
frame is zeroed
free frames: 1024
```

1024 frames at the start: 4 MiB / 4 KiB. Three allocations came off the head in order, and the
freed `b` went back to the head, so the next allocation returned the same frame, now zeroed even
though `kmain` had stored `0xdeadbeef` into it. A free list is **LIFO**, last freed first reused.

```quiz
id: pmm-free-list-trace
question: "After `pmm_init`, the program runs `a = pmm_alloc(); b = pmm_alloc(); pmm_free(a); c = pmm_alloc();`. Which frame is `c`?"
options:
  - text: "The same frame as `a`."
    correct: true
    why: "`pmm_free(a)` pushed `a` onto the head of the list, so the next pop returns it."
  - text: "The same frame as `b`."
    why: "`b` is still allocated; it is not on the list."
  - text: "The third frame, the next one after `b`."
    why: "That would be true only if `a` had not been freed. The freed frame is at the head."
  - text: "The highest frame in the region."
    why: "Frames are handed out from the head of the list, the lowest address after `pmm_init` here."
explain: "A free list pops the most recently pushed frame first."
```

```quiz
id: pmm-intrusive
question: "Why can the free list store its `next` pointers inside the free frames?"
options:
  - text: "A free frame's contents are unused, so the kernel may overwrite them. The links take no extra memory."
    correct: true
    why: "The list node only needs to exist while the frame is free, which is exactly when its bytes are free to use."
  - text: "Because the hardware reserves the first 8 bytes of every page."
    why: "No such reservation exists; the kernel chooses to use those bytes."
  - text: "Because frames are always zero, so a pointer fits without clobbering anything."
    why: "A freed frame can hold anything until the allocator zeroes it on the way out."
  - text: "It cannot: the list would need a separate array."
    why: "That array is exactly the cost this design avoids."
explain: "While a frame is free nobody reads it, so its first word can hold the list link."
```

## Your turn

`pmm.c` is a stub with the types declared and every function empty. `kmain` is the demo above, and
the checks read its output.

```task
id: frame-allocator
title: Write the frame allocator
goal: |
  In `~/lab/project-kernel/kernel/pmm.c`:

  - `pmm_init` puts every `PAGE_SIZE` frame between `__free_ram` and `__free_ram_end` on the free list;
  - `pmm_alloc` pops a frame, zeroes all 4096 bytes and returns it, or returns `0` when the list is
    empty;
  - `pmm_free` pushes a frame back;
  - `pmm_free_count` reports how many frames are free (the stub already returns the counter, so
    keep it correct).
hints:
  - "A frame is a `struct frame`: `f->next = free_list; free_list = f;` is the whole push."
  - "Walk `char *p` from `__free_ram_end - PAGE_SIZE` down to `__free_ram` so the lowest frame ends up first."
  - "Zero 512 `uint64_t` words rather than 4096 bytes: it is eight times fewer stores."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_5
checks:
  - name: The region holds 1024 frames, before and after the exercise
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^free frames: 1024'
    expect: "2"
  - name: Three allocations leave 1021
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^after 3 allocs: 1021'
    expect: "1"
  - name: A freed frame is reused and comes back zeroed
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c -E '(reused the freed frame|frame is zeroed)'
    expect: "2"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > pmm.c <<'C'
  #include "kernel.h"

  struct frame { struct frame *next; };

  static struct frame *free_list;
  static uint64_t free_count;

  void pmm_free(void *p) {
      struct frame *f = p;
      f->next = free_list;
      free_list = f;
      free_count++;
  }

  void pmm_init(void) {
      free_list = 0;
      free_count = 0;
      for (char *p = __free_ram_end - PAGE_SIZE; p >= __free_ram; p -= PAGE_SIZE)
          pmm_free(p);
  }

  void *pmm_alloc(void) {
      struct frame *f = free_list;
      if (!f) return 0;
      free_list = f->next;
      free_count--;
      uint64_t *w = (uint64_t *)f;
      for (int i = 0; i < PAGE_SIZE / 8; i++) w[i] = 0;
      return f;
  }

  uint64_t pmm_free_count(void) {
      return free_count;
  }
  C
  sh build.sh && sh run.sh < /dev/null
```

```mistakes Common mistakes
- **Skipping `pmm_init`.** Without it the list is empty, `pmm_alloc` returns a null pointer, and the first store goes to address 0. The run shows `free frames: 0`, `a=0x0 b=0x0 c=0x0`, then `trap: scause=0x7 sepc=0x80200104 stval=0x0` (a store access fault), and `frame is dirty`, because the "frame" it read was nothing.
- **Freeing the same frame twice.** The list now contains it twice, so two later allocations return the same frame: `b=0x80211000 c=0x80211000`. Two owners share one page, and each one's writes corrupt the other's. This allocator does not detect it; the fix is to free exactly once.
- **Reading `__free_ram` as a value.** The symbol's value is its address. Use `__free_ram` as an array or take `&__free_ram[0]`; do not load from it expecting a number.
- **Forgetting to zero.** A frame that becomes a page table must start all zero, or stale bits look like valid entries.
```

## What you have

A kernel that owns its memory: 1024 frames, constant-time allocate and free, every frame handed out
clean. Nothing uses it yet. The next lesson asks it for page tables, and the kernel starts running
inside an address space that it built itself.
