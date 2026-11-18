---
id: page-tables
title: Page tables
summary: Build an Sv39 page table that maps the kernel and one user page, switch on paging with satp, and watch an unmapped access fault.
minutes: 40
objectives:
  - Split a 39-bit virtual address into three 9-bit indices and a page offset
  - Build page table entries with the right physical page number and permission bits
  - Walk and fill a three-level table, then enable it through satp and sfence.vma
sources:
  - title: RISC-V privileged specification
    url: https://riscv.org/technical/specifications/
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
  - title: "xv6: a simple, Unix-like teaching operating system"
    url: https://pdos.csail.mit.edu/6.828/2023/xv6/book-riscv-rev3.pdf
resources:
  - title: QEMU RISC-V virt machine
    url: https://www.qemu.org/docs/master/system/riscv/virt.html
    kind: docs
    note: The memory map the kernel identity-maps.
---

Until now every pointer in the kernel has been a physical address. That cannot last: two programs
cannot both believe they own address `0x1000000`, and a user program that can store anywhere can
overwrite the kernel. **Paging** fixes both. The CPU translates every address a program uses
through a table the kernel owns, and a page the table does not mention simply does not exist for
that program. This lesson builds the table, with one rule: the kernel keeps running at the same
addresses before and after.

## Sv39

RISC-V defines several translation schemes. **Sv39** gives each address space 39 bits of virtual
address, 512 GiB, translated through a tree three levels deep. A virtual address splits into four
fields:

```text
 38        30 29        21 20        12 11          0
 +-----------+------------+------------+-------------+
 |  VPN[2]   |   VPN[1]   |   VPN[0]   |   offset    |
 |  9 bits   |   9 bits   |   9 bits   |   12 bits   |
 +-----------+------------+------------+-------------+
```

Each table is one 4 KiB frame holding 512 eight-byte entries, so a 9-bit index selects one. The
walk starts at the root table, whose frame number is in the `satp` register:

```text
satp ──▶ root table ──[VPN2]──▶ level-1 table ──[VPN1]──▶ level-0 table ──[VPN0]──▶ page frame
                                                                                       + offset
```

Take the user address the lesson maps, `0x1000000`. Shifted right by 12 it is `0x1000`, so
`VPN[0] = 0x1000 & 0x1ff = 0`, `VPN[1] = (0x1000 >> 9) & 0x1ff = 8` and `VPN[2] = 0`. The kernel
at `0x80200000` has `VPN[2] = 2`, `VPN[1] = 1`, `VPN[0] = 0`.

## A page table entry

An entry is 64 bits. The physical page number sits at bit 10 and above; the low ten bits are flags:

```text
 63    54 53                        10 9  8 7 6 5 4 3 2 1 0
 +-------+----------------------------+----+-+-+-+-+-+-+-+-+
 | rsvd  |   PPN (frame address >> 12) | RSW| D A G U X W R V |
 +-------+----------------------------+----+-+-+-+-+-+-+-+-+
```

| flag | meaning |
| --- | --- |
| `V` | valid: an entry without it is a hole, any access faults |
| `R` `W` `X` | the page may be read, written, executed |
| `U` | user mode may touch it |
| `A` `D` | accessed, dirty: the hardware may set them; this kernel sets them up front |

If `R`, `W` and `X` are all clear the entry is a **pointer** to the next-level table. Otherwise it
is a **leaf** that maps a page. A leaf at level 0 maps 4 KiB.

To build one: `((pa >> 12) << 10) | flags`. Here is the real thing, from a build of the kernel that
maps a frame at `0x1000000`:

```console
$ sh run.sh
page frame = 0x80218000
root[0]    = 0x20085801
l1[8]      = 0x20086401
l0[0]      = 0x200860d7
root[2]    = 0x20084801
```

`l0[0]` is the leaf. `0x200860d7 >> 10` is `0x80218`, so it maps frame `0x80218000`, the one
`pmm_alloc` returned. The low byte `0xd7` is `1101 0111`: `D`, `A`, `U`, `W`, `R`, `V`. `root[0]` is
`0x20085801`: flags `0x01` is only `V`, so it is a pointer. Following it and then `l1[8]` (index 8,
the `VPN[1]` we computed) reaches `l0[0]`.

## Writing map_page

`map_page(root, va, pa, flags)` walks down two levels, creating any table that is not there yet by
taking a zeroed frame from the allocator, and writes the leaf at the bottom:

```c
#include "kernel.h"

#define PTE_FLAGS_KERNEL (PTE_R | PTE_W | PTE_X | PTE_A | PTE_D)

void map_page(uint64_t *root, uint64_t va, uint64_t pa, uint64_t flags) {
    uint64_t *table = root;
    for (int level = 2; level > 0; level--) {
        uint64_t *pte = &table[(va >> (12 + 9 * level)) & 0x1ff];
        if (!(*pte & PTE_V)) {
            uint64_t next = (uint64_t)pmm_alloc();
            *pte = ((next >> 12) << 10) | PTE_V;
        }
        table = (uint64_t *)((*pte >> 10) << 12);
    }
    table[(va >> 12) & 0x1ff] = ((pa >> 12) << 10) | flags | PTE_V;
}

uint64_t *vm_init(void) {
    uint64_t *root = pmm_alloc();
    for (uint64_t p = (uint64_t)__kernel_base; p < (uint64_t)__free_ram_end; p += PAGE_SIZE)
        map_page(root, p, p, PTE_FLAGS_KERNEL);
    map_page(root, UART0, UART0, PTE_R | PTE_W | PTE_A | PTE_D);
    return root;
}

void vm_enable(uint64_t *root) {
    w_csr(satp, SATP_SV39 | ((uint64_t)root >> 12));
    asm volatile("sfence.vma zero, zero");
}
```

`pmm_alloc` zeroing frames is doing real work here: a new table must start with every entry
invalid. And a table's address is turned into a pointer by `(*pte >> 10) << 12` because the kernel
is still running on physical addresses.

`vm_init` builds the kernel's own mappings **identity**: virtual address equals physical address,
for the whole image from `__kernel_base` to `__free_ram_end` and for the UART page. This is the
trick that makes turning paging on survivable. The instruction after `csrw satp` is fetched through
the new table; if the table maps that address to itself, execution just continues.

## Turning it on

`satp` holds the **mode** in its top four bits (8 selects Sv39) and the root table's frame number
in the low bits:

```c
w_csr(satp, SATP_SV39 | ((uint64_t)root >> 12));
asm volatile("sfence.vma zero, zero");
```

`sfence.vma` flushes the translation cache, the **TLB**, so the CPU forgets any stale answers. It
is cheap, and forgetting it is an intermittent bug that works until it does not.

The demo `kmain` maps a fresh frame at `USER_BASE` (`0x1000000`) with the `U` bit, fills it by
physical address, turns paging on, and prints the string through the *virtual* address. Then it
reads `0x20000000`, where nothing is mapped:

```console
$ sh run.sh
paging is on
hello from a mapped page
trap: scause=0xd sepc=0x802000c0 stval=0x20000000
survived the fault
```

The same bytes were reached through a second name. The last access is the other half of the story:
`scause=0xd` is a **load page fault**, and `stval` is the address that failed, `0x20000000`. The
handler from lesson 3 reports it and steps over the load, so the kernel survives.

One line in the demo is easy to miss: `w_csr(sstatus, r_csr(sstatus) | SSTATUS_SUM)`. A page with the
`U` bit belongs to user programs, and by default supervisor code may not touch it either. `SUM`
(permit Supervisor User Memory access) lifts that for the kernel's own reads. Without it the kernel
faults on the page it just mapped:

```console
$ sh run.sh
paging is on
trap: scause=0xd sepc=0x80200128 stval=0x1000000
trap: scause=0xd sepc=0x802000b0 stval=0x20000000
survived the fault
```

```quiz
id: vm-decode
question: "A program reads virtual address `0x1000000` under Sv39. Which table indices does the walk use, root first?"
options:
  - text: "VPN[2] = 0, VPN[1] = 8, VPN[0] = 0"
    correct: true
    why: "`0x1000000 >> 12 = 0x1000`. The low 9 bits are 0 (VPN[0]), the next 9 are 0x1000 >> 9 = 8 (VPN[1]), the rest 0 (VPN[2])."
  - text: "VPN[2] = 8, VPN[1] = 0, VPN[0] = 0"
    why: "The top index is the highest bits, which are zero for this address."
  - text: "VPN[2] = 1, VPN[1] = 0, VPN[0] = 0"
    why: "0x1000000 is 2^24, not 2^30; the bit that is set lands in VPN[1]."
  - text: "VPN[2] = 0, VPN[1] = 0, VPN[0] = 0x1000"
    why: "Each index is only 9 bits wide, at most 0x1ff."
explain: "Drop the 12 offset bits, then slice the remaining bits into three groups of nine, lowest group last."
```

```quiz
id: vm-pte-trace
question: "A leaf entry reads `0x200860d7`. Which frame does it map, and what may user mode do with it?"
options:
  - text: "Frame `0x80218000`; user mode may read and write it."
    correct: true
    why: "`0x200860d7 >> 10 = 0x80218`, so the frame is 0x80218000. The low byte 0xd7 has V, R, W, U, A and D set and X clear."
  - text: "Frame `0x200860d7`; user mode may execute it."
    why: "The frame number is the entry shifted right by 10, not the entry itself, and X (0x08) is clear in 0xd7."
  - text: "Frame `0x80218000`; only the kernel may touch it."
    why: "The U bit (0x10) is set in 0xd7."
  - text: "Nothing: the entry is not valid."
    why: "Bit 0 of 0xd7 is 1."
explain: "PPN = entry >> 10; permissions come from the low bits: 0xd7 = D A U W R V."
```

## Your turn

The stub `vm.c` has the three functions with empty bodies (`vm_init` only allocates the root). The
demo `kmain` and the trap code are written.

```task
id: sv39-paging
title: Turn on Sv39 paging
goal: |
  In `~/lab/project-kernel/kernel/vm.c`:

  - `map_page(root, va, pa, flags)` walks levels 2 and 1, allocating missing tables with
    `pmm_alloc`, and writes the level-0 leaf `((pa >> 12) << 10) | flags | PTE_V`;
  - `vm_init` allocates the root and identity-maps every page from `__kernel_base` to
    `__free_ram_end` with `R|W|X|A|D`, plus the UART page `UART0` with `R|W|A|D`, and returns the root;
  - `vm_enable` writes `satp` (`SATP_SV39 | root >> 12`) and runs `sfence.vma zero, zero`.

  `kmain` then reads a mapped page through its virtual address and touches an unmapped one.
hints:
  - "Index at level `l` with `(va >> (12 + 9 * l)) & 0x1ff`; the leaf index is `(va >> 12) & 0x1ff`."
  - "A pointer entry is `((next >> 12) << 10) | PTE_V` with no R, W or X; follow it with `(*pte >> 10) << 12`."
  - "If the kernel dies right after `satp`, the kernel image itself is not mapped identity."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_6
checks:
  - name: Paging is on and the user page reads back through its virtual address
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c -E '^(paging is on|hello from a mapped page)'
    expect: "2"
  - name: An unmapped address is a load page fault
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^trap: scause=0xd .* stval=0x20000000'
    expect: "1"
  - name: The kernel survives the fault
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c -E '^(trap: scause=0xd|survived the fault)'
    expect: "2"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > vm.c <<'C'
  #include "kernel.h"

  #define PTE_FLAGS_KERNEL (PTE_R | PTE_W | PTE_X | PTE_A | PTE_D)

  void map_page(uint64_t *root, uint64_t va, uint64_t pa, uint64_t flags) {
      uint64_t *table = root;
      for (int level = 2; level > 0; level--) {
          uint64_t *pte = &table[(va >> (12 + 9 * level)) & 0x1ff];
          if (!(*pte & PTE_V)) {
              uint64_t next = (uint64_t)pmm_alloc();
              *pte = ((next >> 12) << 10) | PTE_V;
          }
          table = (uint64_t *)((*pte >> 10) << 12);
      }
      table[(va >> 12) & 0x1ff] = ((pa >> 12) << 10) | flags | PTE_V;
  }

  uint64_t *vm_init(void) {
      uint64_t *root = pmm_alloc();
      for (uint64_t p = (uint64_t)__kernel_base; p < (uint64_t)__free_ram_end; p += PAGE_SIZE)
          map_page(root, p, p, PTE_FLAGS_KERNEL);
      map_page(root, UART0, UART0, PTE_R | PTE_W | PTE_A | PTE_D);
      return root;
  }

  void vm_enable(uint64_t *root) {
      w_csr(satp, SATP_SV39 | ((uint64_t)root >> 12));
      asm volatile("sfence.vma zero, zero");
  }
  C
  sh build.sh && sh run.sh < /dev/null
```

```mistakes Common mistakes
- **No supervisor access to the user page.** Without `SSTATUS_SUM` the kernel faults on its own mapping: `trap: scause=0xd sepc=0x80200128 stval=0x1000000`, and `hello from a mapped page` never appears.
- **Leaving out `PTE_V`.** If the leaf (or a pointer entry) lacks the valid bit, the very next instruction after `csrw satp` has no translation. The trap vector is unmapped too, so nothing is printed; the run just ends with `qemu-system-riscv64: terminating on signal 15 from pid 136788 (timeout)`.
- **Mapping the kernel but not the page tables' frames.** The tables live in the free-RAM region; the identity map must cover up to `__free_ram_end`, or the walker's own memory is unreachable once paging is on.
- **No `sfence.vma`.** Stale TLB entries make the behaviour depend on what was cached: a bug that appears and disappears.
```

## What you have

The kernel runs in an address space it built. Every address it uses is looked up in a table in its
own memory, the kernel's pages and the UART map to themselves, and a user page has a second name
with a permission bit that says who may use it. The processes lesson gives each thread of control a
stack; the syscall lesson later sends one into user mode on exactly this page.
