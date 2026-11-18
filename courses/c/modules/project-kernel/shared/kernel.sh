# shared/kernel.sh: every checkpoint of the RISC-V kernel. Each function writes its files from
# scratch, so a setup that calls them is also a reset; only the file the learner writes in the
# current lesson goes through keep, and only when it is absent.
K=/home/learner/lab/project-kernel/kernel
force() { cat > "$1"; }
keep() { [ -f "$1" ] || cat > "$1"; }

k_common() {
mkdir -p $K
cd $K
force boot.S <<'K_EOF'
.section .text.boot
.global boot
boot:
    la sp, __stack_top
    la t0, __bss
    la t1, __bss_end
1:  bgeu t0, t1, 2f
    sd zero, 0(t0)
    addi t0, t0, 8
    j 1b
2:  call kmain
3:  wfi
    j 3b
K_EOF
force kernel.ld <<'K_EOF'
ENTRY(boot)

SECTIONS {
    . = 0x80200000;
    __kernel_base = .;

    .text : { KEEP(*(.text.boot)) *(.text .text.*) }
    .rodata : ALIGN(8) { *(.rodata .rodata.*) }
    .data : ALIGN(8) { *(.data .data.*) }
    .bss : ALIGN(8) {
        __bss = .;
        *(.bss .bss.* COMMON)
        __bss_end = .;
    }

    . = ALIGN(16);
    . += 64 * 1024;
    __stack_top = .;

    . = ALIGN(4096);
    __free_ram = .;
    . += 4 * 1024 * 1024;
    __free_ram_end = .;
}
K_EOF
force kernel.h <<'K_EOF'
#pragma once
#include <stdint.h>
#include <stddef.h>

#define UART0 0x10000000UL

/* CSR access: the register name is pasted into the instruction */
#define r_csr(name) ({ uint64_t v_; asm volatile("csrr %0, " #name : "=r"(v_)); v_; })
#define w_csr(name, v) asm volatile("csrw " #name ", %0" :: "r"((uint64_t)(v)))

#define SSTATUS_SIE  (1UL << 1)
#define SSTATUS_SPIE (1UL << 5)
#define SSTATUS_SPP  (1UL << 8)
#define SSTATUS_SUM  (1UL << 18)
#define SIE_STIE     (1UL << 5)

/* sbi.c, print.c, console.c */
void sbi_shutdown(void) __attribute__((noreturn));
void sbi_set_timer(uint64_t when);
void uart_putc(char c);
int uart_getc(void);
void puts(const char *s);
int readline(char *buf, int max);
void put_hex(uint64_t v);
void put_dec(uint64_t v);

/* every register a trap must preserve, in the order trap.S stores them */
struct trap_frame {
    uint64_t ra, gp, tp, t0, t1, t2, s0, s1;
    uint64_t a0, a1, a2, a3, a4, a5, a6, a7;
    uint64_t s2, s3, s4, s5, s6, s7, s8, s9, s10, s11;
    uint64_t t3, t4, t5, t6;
    uint64_t sp;
    uint64_t sepc, sstatus, pad;
};

/* trap.S, trap.c, timer.c */
void trap_entry(void);
void trap_init(void);
void handle_trap(struct trap_frame *f);
extern volatile uint64_t ticks;
void timer_init(void);
void timer_tick(void);

/* pmm.c */
#define PAGE_SIZE 4096
extern char __kernel_base[], __free_ram[], __free_ram_end[], __stack_top[];
void pmm_init(void);
void *pmm_alloc(void);
void pmm_free(void *frame);
uint64_t pmm_free_count(void);

/* vm.c: Sv39 */
#define PTE_V (1UL << 0)
#define PTE_R (1UL << 1)
#define PTE_W (1UL << 2)
#define PTE_X (1UL << 3)
#define PTE_U (1UL << 4)
#define PTE_A (1UL << 6)
#define PTE_D (1UL << 7)
#define SATP_SV39 (8UL << 60)
#define USER_BASE 0x1000000UL
#define USER_STACK_TOP 0x1F01000UL
void map_page(uint64_t *root, uint64_t va, uint64_t pa, uint64_t flags);
uint64_t *vm_init(void);
void vm_enable(uint64_t *root);

/* proc.c, switch.S */
enum { P_FREE, P_RUNNABLE, P_ZOMBIE };
#define MAX_PROCS 4
struct proc {
    int pid;
    int state;
    uint64_t sp;                  /* saved kernel stack pointer while not running */
    uint8_t stack[8192] __attribute__((aligned(16)));
};
extern struct proc *current;
void switch_context(uint64_t *old_sp, uint64_t *new_sp);
struct proc *create_process(void (*entry)(void));
void yield(void);
void proc_exit(void) __attribute__((noreturn));
int procs_alive(void);

/* syscall.c: numbers a user program passes in a7 */
#define SYS_PUTCHAR 1
#define SYS_GETCHAR 2
#define SYS_TICKS   3
#define SYS_EXIT    4
void handle_syscall(struct trap_frame *f);
K_EOF
force sbi.c <<'K_EOF'
#include "kernel.h"

struct sbiret { long error; long value; };

static struct sbiret sbi_call(long eid, long fid, long arg0, long arg1) {
    register long a0 asm("a0") = arg0;
    register long a1 asm("a1") = arg1;
    register long a6 asm("a6") = fid;
    register long a7 asm("a7") = eid;
    asm volatile("ecall" : "+r"(a0), "+r"(a1) : "r"(a6), "r"(a7) : "memory");
    return (struct sbiret){a0, a1};
}

void sbi_shutdown(void) {
    sbi_call(0x53525354, 0, 0, 0);      /* SRST extension, system reset: shutdown */
    for (;;) asm volatile("wfi");
}

void sbi_set_timer(uint64_t when) {
    sbi_call(0x54494D45, 0, (long)when, 0);   /* TIME extension, set_timer */
}
K_EOF
force print.c <<'K_EOF'
#include "kernel.h"

void put_hex(uint64_t v) {
    puts("0x");
    int started = 0;
    for (int shift = 60; shift >= 0; shift -= 4) {
        int d = (v >> shift) & 0xf;
        if (d || started || shift == 0) {
            uart_putc("0123456789abcdef"[d]);
            started = 1;
        }
    }
}

void put_dec(uint64_t v) {
    char buf[20];
    int n = 0;
    do { buf[n++] = '0' + v % 10; v /= 10; } while (v);
    while (n) uart_putc(buf[--n]);
}
K_EOF
force run.sh <<'K_EOF'
#!/bin/sh
# run.sh: boot kernel.elf under QEMU, feed this script's stdin to the serial port, and print what
# the kernel wrote. OpenSBI resets the UART while it prints its banner, so the input waits for
# the banner's last line; the banner itself is left out of the output.
cd "$(dirname "$0")"
d=$(mktemp -d)
mkfifo $d/in
timeout 10 qemu-system-riscv64 -nographic -machine virt -bios default -kernel kernel.elf < $d/in > $d/out &
exec 3> $d/in
n=0
until grep -q 'Boot HART MEDELEG' $d/out 2>/dev/null || [ $n -ge 50 ]; do
    sleep 0.1
    n=$((n + 1))
done
cat >&3
wait
sed '1,/Boot HART MEDELEG/d' $d/out
rm -rf $d
K_EOF
}

ref_1() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include <stdint.h>

#define UART0 0x10000000UL

static void uart_putc(char c) {
    *(volatile uint8_t *)UART0 = c;
}

static void puts(const char *s) {
    while (*s) uart_putc(*s++);
}

static void sbi_shutdown(void) {
    register long a0 asm("a0") = 0;      /* reset type: shutdown */
    register long a1 asm("a1") = 0;      /* reason: none */
    register long a6 asm("a6") = 0;      /* function 0: system_reset */
    register long a7 asm("a7") = 0x53525354;   /* extension "SRST" */
    asm volatile("ecall" : "+r"(a0), "+r"(a1) : "r"(a6), "r"(a7) : "memory");
}

void kmain(void) {
    puts("Hello, kernel!\n");
    sbi_shutdown();
    for (;;) asm volatile("wfi");
}
K_EOF
}

ref_2() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    char line[64];
    puts("console ready\n> ");
    int n = readline(line, sizeof line);
    puts("you typed: ");
    puts(line);
    puts(" (");
    put_dec(n);
    puts(" bytes)\n");
    sbi_shutdown();
}
K_EOF
force console.c <<'K_EOF'
#include "kernel.h"

#define LSR 5
#define LSR_RX_READY 0x01
#define LSR_TX_EMPTY 0x20

static volatile uint8_t *const uart = (volatile uint8_t *)UART0;

void uart_putc(char c) {
    if (c == '\n') uart_putc('\r');
    while (!(uart[LSR] & LSR_TX_EMPTY)) ;
    uart[0] = c;
}

int uart_getc(void) {
    if (!(uart[LSR] & LSR_RX_READY)) return -1;
    return uart[0];
}

void puts(const char *s) {
    while (*s) uart_putc(*s++);
}

int readline(char *buf, int max) {
    int n = 0;
    for (;;) {
        int c = uart_getc();
        if (c < 0) continue;
        if (c == '\r' || c == '\n') { uart_putc('\n'); break; }
        if (c == 0x7f || c == '\b') {
            if (n > 0) { n--; puts("\b \b"); }
            continue;
        }
        if (n < max - 1) { buf[n++] = c; uart_putc(c); }
    }
    buf[n] = 0;
    return n;
}
K_EOF
}

ref_3() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.S <<'K_EOF'
.macro SAVE reg, slot
    sd \reg, 8*\slot(sp)
.endm
.macro LOAD reg, slot
    ld \reg, 8*\slot(sp)
.endm

.align 2
.global trap_entry
trap_entry:
    csrw sscratch, sp
    addi sp, sp, -8*34
    SAVE ra, 0
    SAVE gp, 1
    SAVE tp, 2
    SAVE t0, 3
    SAVE t1, 4
    SAVE t2, 5
    SAVE s0, 6
    SAVE s1, 7
    SAVE a0, 8
    SAVE a1, 9
    SAVE a2, 10
    SAVE a3, 11
    SAVE a4, 12
    SAVE a5, 13
    SAVE a6, 14
    SAVE a7, 15
    SAVE s2, 16
    SAVE s3, 17
    SAVE s4, 18
    SAVE s5, 19
    SAVE s6, 20
    SAVE s7, 21
    SAVE s8, 22
    SAVE s9, 23
    SAVE s10, 24
    SAVE s11, 25
    SAVE t3, 26
    SAVE t4, 27
    SAVE t5, 28
    SAVE t6, 29
    csrr a0, sscratch
    SAVE a0, 30
    csrr a0, sepc
    SAVE a0, 31
    csrr a0, sstatus
    SAVE a0, 32

    mv a0, sp
    call handle_trap

    LOAD a0, 31
    csrw sepc, a0
    LOAD a0, 32
    csrw sstatus, a0
    LOAD ra, 0
    LOAD gp, 1
    LOAD tp, 2
    LOAD t0, 3
    LOAD t1, 4
    LOAD t2, 5
    LOAD s0, 6
    LOAD s1, 7
    LOAD a0, 8
    LOAD a1, 9
    LOAD a2, 10
    LOAD a3, 11
    LOAD a4, 12
    LOAD a5, 13
    LOAD a6, 14
    LOAD a7, 15
    LOAD s2, 16
    LOAD s3, 17
    LOAD s4, 18
    LOAD s5, 19
    LOAD s6, 20
    LOAD s7, 21
    LOAD s8, 22
    LOAD s9, 23
    LOAD s10, 24
    LOAD s11, 25
    LOAD t3, 26
    LOAD t4, 27
    LOAD t5, 28
    LOAD t6, 29
    LOAD sp, 30
    sret
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    puts("before the trap\n");
    asm volatile(".word 0");            /* all zeros is never a valid instruction */
    puts("survived the trap\n");
    sbi_shutdown();
}
K_EOF
force trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    f->sepc += 4;
}
K_EOF
}

ref_4() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    if ((int64_t)scause < 0) {              /* top bit set: an interrupt, not an exception */
        if ((scause & 0xff) == 5) timer_tick();
        return;
    }
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    f->sepc += 4;
}
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    timer_init();
    uint64_t seen = 0;
    while (seen < 3) {
        asm volatile("wfi");
        if (ticks != seen) {
            seen = ticks;
            puts("tick "); put_dec(seen); puts("\n");
        }
    }
    puts("uptime: "); put_dec(ticks * 10); puts(" ms\n");
    sbi_shutdown();
}
K_EOF
force timer.c <<'K_EOF'
#include "kernel.h"

#define INTERVAL 100000      /* 10 ms at the virt machine's 10 MHz time base */

volatile uint64_t ticks;

static uint64_t now(void) {
    return r_csr(time);
}

void timer_init(void) {
    sbi_set_timer(now() + INTERVAL);
    w_csr(sie, r_csr(sie) | SIE_STIE);
    w_csr(sstatus, r_csr(sstatus) | SSTATUS_SIE);
}

void timer_tick(void) {
    ticks++;
    sbi_set_timer(now() + INTERVAL);
}
K_EOF
}

ref_5() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    pmm_init();
    puts("free frames: "); put_dec(pmm_free_count()); puts("\n");

    uint64_t *a = pmm_alloc();
    uint64_t *b = pmm_alloc();
    uint64_t *c = pmm_alloc();
    puts("after 3 allocs: "); put_dec(pmm_free_count()); puts("\n");
    puts("a="); put_hex((uint64_t)a);
    puts(" b="); put_hex((uint64_t)b);
    puts(" c="); put_hex((uint64_t)c); puts("\n");

    b[0] = 0xdeadbeef;
    pmm_free(b);
    uint64_t *d = pmm_alloc();
    puts(d == b ? "reused the freed frame\n" : "did not reuse the frame\n");
    puts(d[0] == 0 ? "frame is zeroed\n" : "frame is dirty\n");
    pmm_free(a);
    pmm_free(c);
    pmm_free(d);
    puts("free frames: "); put_dec(pmm_free_count()); puts("\n");
    sbi_shutdown();
}
K_EOF
force pmm.c <<'K_EOF'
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
K_EOF
}

ref_6() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    pmm_init();
    uint64_t *root = vm_init();

    char *page = pmm_alloc();
    const char *msg = "hello from a mapped page\n";
    for (int i = 0; msg[i]; i++) page[i] = msg[i];
    map_page(root, USER_BASE, (uint64_t)page, PTE_R | PTE_W | PTE_U | PTE_A | PTE_D);

    vm_enable(root);
    w_csr(sstatus, r_csr(sstatus) | SSTATUS_SUM);   /* let S-mode touch U pages */
    puts("paging is on\n");
    puts((char *)USER_BASE);

    volatile char c = *(volatile char *)0x20000000UL;     /* nothing is mapped here */
    (void)c;
    puts("survived the fault\n");
    sbi_shutdown();
}
K_EOF
force vm.c <<'K_EOF'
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
K_EOF
}

ref_7() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force switch.S <<'K_EOF'
.global switch_context
switch_context:
    addi sp, sp, -13*8
    sd ra,  0*8(sp)
    sd s0,  1*8(sp)
    sd s1,  2*8(sp)
    sd s2,  3*8(sp)
    sd s3,  4*8(sp)
    sd s4,  5*8(sp)
    sd s5,  6*8(sp)
    sd s6,  7*8(sp)
    sd s7,  8*8(sp)
    sd s8,  9*8(sp)
    sd s9, 10*8(sp)
    sd s10, 11*8(sp)
    sd s11, 12*8(sp)
    sd sp, (a0)
    ld sp, (a1)
    ld ra,  0*8(sp)
    ld s0,  1*8(sp)
    ld s1,  2*8(sp)
    ld s2,  3*8(sp)
    ld s3,  4*8(sp)
    ld s4,  5*8(sp)
    ld s5,  6*8(sp)
    ld s6,  7*8(sp)
    ld s7,  8*8(sp)
    ld s8,  9*8(sp)
    ld s9, 10*8(sp)
    ld s10, 11*8(sp)
    ld s11, 12*8(sp)
    addi sp, sp, 13*8
    ret
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

static void proc_a(void) {
    for (int i = 1; i <= 3; i++) {
        puts("A"); put_dec(i); puts(" ");
        yield();
    }
    proc_exit();
}

static void proc_b(void) {
    for (int i = 1; i <= 3; i++) {
        puts("B"); put_dec(i); puts(" ");
        yield();
    }
    proc_exit();
}

void kmain(void) {
    trap_init();
    pmm_init();
    vm_enable(vm_init());
    puts("paging is on\n");

    create_process(proc_a);
    create_process(proc_b);
    while (procs_alive()) yield();
    puts("\nall processes finished\n");
    sbi_shutdown();
}
K_EOF
force proc.c <<'K_EOF'
#include "kernel.h"

/* slot 0 is the boot thread: kmain itself, already running on its own stack */
static struct proc procs[MAX_PROCS] = {[0] = {.pid = 0, .state = P_RUNNABLE}};
struct proc *current = &procs[0];

struct proc *create_process(void (*entry)(void)) {
    for (int i = 1; i < MAX_PROCS; i++) {
        struct proc *p = &procs[i];
        if (p->state != P_FREE) continue;
        uint64_t *sp = (uint64_t *)(p->stack + sizeof p->stack);
        sp -= 13;                           /* room for ra and s0..s11 */
        for (int r = 0; r < 13; r++) sp[r] = 0;
        sp[0] = (uint64_t)entry;            /* switch_context's ret jumps here */
        p->pid = i;
        p->sp = (uint64_t)sp;
        p->state = P_RUNNABLE;
        return p;
    }
    return 0;
}

void yield(void) {
    struct proc *prev = current;
    for (int i = 1; i <= MAX_PROCS; i++) {
        struct proc *next = &procs[(prev->pid + i) % MAX_PROCS];
        if (next->state != P_RUNNABLE) continue;
        if (next == prev) return;
        current = next;
        switch_context(&prev->sp, &next->sp);
        return;
    }
}

void proc_exit(void) {
    current->state = P_ZOMBIE;
    yield();
    for (;;) asm volatile("wfi");
}

int procs_alive(void) {
    int n = 0;
    for (int i = 1; i < MAX_PROCS; i++)
        if (procs[i].state == P_RUNNABLE) n++;
    return n;
}
K_EOF
}

ref_8() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
$CC user.c -o user.o
ld.lld -T user.ld -nostdlib user.o -o user.elf
ld.lld --oformat binary -T user.ld -nostdlib user.o -o user.bin
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S syscall.c user_bin.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.S <<'K_EOF'
.macro SAVE reg, slot
    sd \reg, 8*\slot(sp)
.endm
.macro LOAD reg, slot
    ld \reg, 8*\slot(sp)
.endm

.align 2
.global trap_entry
trap_entry:
    csrrw sp, sscratch, sp
    bnez sp, 1f
    csrr sp, sscratch
1:  addi sp, sp, -8*34
    SAVE ra, 0
    SAVE gp, 1
    SAVE tp, 2
    SAVE t0, 3
    SAVE t1, 4
    SAVE t2, 5
    SAVE s0, 6
    SAVE s1, 7
    SAVE a0, 8
    SAVE a1, 9
    SAVE a2, 10
    SAVE a3, 11
    SAVE a4, 12
    SAVE a5, 13
    SAVE a6, 14
    SAVE a7, 15
    SAVE s2, 16
    SAVE s3, 17
    SAVE s4, 18
    SAVE s5, 19
    SAVE s6, 20
    SAVE s7, 21
    SAVE s8, 22
    SAVE s9, 23
    SAVE s10, 24
    SAVE s11, 25
    SAVE t3, 26
    SAVE t4, 27
    SAVE t5, 28
    SAVE t6, 29
    csrr a0, sscratch
    SAVE a0, 30
    csrr a0, sepc
    SAVE a0, 31
    csrr a0, sstatus
    SAVE a0, 32
    csrw sscratch, zero

    mv a0, sp
    call handle_trap

    LOAD a0, 31
    csrw sepc, a0
    LOAD a0, 32
    csrw sstatus, a0
    andi a0, a0, 0x100
    bnez a0, 2f
    addi a0, sp, 8*34
    csrw sscratch, a0
2:  LOAD ra, 0
    LOAD gp, 1
    LOAD tp, 2
    LOAD t0, 3
    LOAD t1, 4
    LOAD t2, 5
    LOAD s0, 6
    LOAD s1, 7
    LOAD a0, 8
    LOAD a1, 9
    LOAD a2, 10
    LOAD a3, 11
    LOAD a4, 12
    LOAD a5, 13
    LOAD a6, 14
    LOAD a7, 15
    LOAD s2, 16
    LOAD s3, 17
    LOAD s4, 18
    LOAD s5, 19
    LOAD s6, 20
    LOAD s7, 21
    LOAD s8, 22
    LOAD s9, 23
    LOAD s10, 24
    LOAD s11, 25
    LOAD t3, 26
    LOAD t4, 27
    LOAD t5, 28
    LOAD t6, 29
    LOAD sp, 30
    sret
K_EOF
force trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    w_csr(sscratch, 0);                 /* zero tells trap_entry the trap came from the kernel */
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    if ((int64_t)scause < 0) {
        if ((scause & 0xff) == 5) timer_tick();
        return;
    }
    if (scause == 8) {                  /* ecall from U-mode */
        handle_syscall(f);
        f->sepc += 4;                   /* step past the ecall, or it traps forever */
        return;
    }
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    if (!(f->sstatus & SSTATUS_SPP)) {  /* the fault came from user mode: end that process */
        puts("user process killed\n");
        proc_exit();
    }
    f->sepc += 4;
}
K_EOF
force user.ld <<'K_EOF'
ENTRY(start)

SECTIONS {
    . = 0x1000000;
    .text : { *(.text.start) *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) }
}
K_EOF
force user_bin.S <<'K_EOF'
.section .rodata
.global user_bin_start
.global user_bin_end
.balign 8
user_bin_start:
    .incbin "user.bin"
user_bin_end:
K_EOF
force user.c <<'K_EOF'
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static void exit(void) { syscall(4, 0); }

static void puts(const char *s) {
    while (*s) putchar(*s++);
}

__attribute__((section(".text.start"))) void start(void) {
    puts("hello from user mode\n");
    while (syscall(3, 0) < 2) ;                 /* SYS_TICKS: wait for two timer ticks */
    puts("two ticks passed\n");
    long c;
    while ((c = syscall(2, 0)) < 0 && syscall(3, 0) < 30) ;   /* SYS_GETCHAR, for a while */
    if (c >= 0) {
        puts("getchar: ");
        putchar((char)c);
        putchar('\n');
    } else {
        puts("getchar: none\n");
    }
    exit();
}
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

extern char user_bin_start[], user_bin_end[];

static void load_user(uint64_t *root) {
    uint64_t size = user_bin_end - user_bin_start;
    uint64_t flags = PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D;
    for (uint64_t off = 0; off < size; off += PAGE_SIZE) {
        char *page = pmm_alloc();
        for (uint64_t i = 0; i < PAGE_SIZE && off + i < size; i++)
            page[i] = user_bin_start[off + i];
        map_page(root, USER_BASE + off, (uint64_t)page, flags);
    }
    map_page(root, USER_STACK_TOP - PAGE_SIZE, (uint64_t)pmm_alloc(), flags);
}

static void user_main(void) {
    uint64_t sstatus = (r_csr(sstatus) & ~(SSTATUS_SIE | SSTATUS_SPP)) | SSTATUS_SPIE;
    uint64_t ktop = (uint64_t)current->stack + sizeof current->stack;
    asm volatile(
        "csrw sstatus, %0\n"        /* SPP=0: sret lands in user mode; SPIE=1: interrupts on there */
        "csrw sscratch, %1\n"       /* trap_entry finds this process's kernel stack here */
        "csrw sepc, %2\n"
        "mv sp, %3\n"
        "sret"
        :: "r"(sstatus), "r"(ktop), "r"(USER_BASE), "r"(USER_STACK_TOP) : "memory");
    __builtin_unreachable();
}

void kmain(void) {
    trap_init();
    timer_init();
    pmm_init();
    uint64_t *root = vm_init();
    load_user(root);
    vm_enable(root);

    create_process(user_main);
    while (procs_alive()) yield();
    puts("user program exited\n");
    sbi_shutdown();
}
K_EOF
force syscall.c <<'K_EOF'
#include "kernel.h"

void handle_syscall(struct trap_frame *f) {
    switch (f->a7) {
    case SYS_PUTCHAR:
        uart_putc((char)f->a0);
        f->a0 = 0;
        break;
    case SYS_GETCHAR:
        f->a0 = (uint64_t)(int64_t)uart_getc();     /* -1 when nothing has arrived */
        break;
    case SYS_TICKS:
        f->a0 = ticks;
        break;
    case SYS_EXIT:
        proc_exit();
    default:
        f->a0 = (uint64_t)-1;
    }
}
K_EOF
}

ref_9() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
$CC shell.c -o user.o
ld.lld -T user.ld -nostdlib user.o -o user.elf
ld.lld --oformat binary -T user.ld -nostdlib user.o -o user.bin
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S syscall.c user_bin.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force shell.c <<'K_EOF'
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static long ticks(void) { return syscall(3, 0); }
static void exit(void) { syscall(4, 0); }

static int getchar(void) {
    long c;
    while ((c = syscall(2, 0)) < 0) ;
    return (int)c;
}

static void puts(const char *s) {
    while (*s) putchar(*s++);
}

static void put_dec(unsigned long v) {
    char buf[20];
    int n = 0;
    do { buf[n++] = '0' + v % 10; v /= 10; } while (v);
    while (n) putchar(buf[--n]);
}

static int starts_with(const char *s, const char *prefix) {
    while (*prefix) if (*s++ != *prefix++) return 0;
    return 1;
}

static int same(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return *a == *b;
}

static void read_line(char *buf, int max) {
    int n = 0;
    for (;;) {
        int c = getchar();
        if (c == '\r' || c == '\n') break;
        if (n < max - 1) { buf[n++] = (char)c; putchar((char)c); }
    }
    buf[n] = 0;
    putchar('\n');
}

__attribute__((section(".text.start"))) void start(void) {
    char line[64];
    puts("kernel shell ready\n");
    for (;;) {
        puts("$ ");
        read_line(line, sizeof line);
        if (same(line, "help")) {
            puts("commands: help echo uptime exit\n");
        } else if (starts_with(line, "echo ")) {
            puts(line + 5);
            putchar('\n');
        } else if (same(line, "uptime")) {
            puts("uptime: ");
            put_dec(ticks() * 10);
            puts(" ms\n");
        } else if (same(line, "exit")) {
            puts("bye\n");
            exit();
        } else if (line[0]) {
            puts("unknown command: ");
            puts(line);
            putchar('\n');
        }
    }
}
K_EOF
}

stub_1() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
keep kernel.c <<'K_EOF'
#include <stdint.h>

#define UART0 0x10000000UL

/* TODO: uart_putc, puts, sbi_shutdown */

void kmain(void) {
    /* TODO: print "Hello, kernel!" then shut the machine down */
    for (;;) asm volatile("wfi");
}
K_EOF
}

stub_2() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    char line[64];
    puts("console ready\n> ");
    int n = readline(line, sizeof line);
    puts("you typed: ");
    puts(line);
    puts(" (");
    put_dec(n);
    puts(" bytes)\n");
    sbi_shutdown();
}
K_EOF
keep console.c <<'K_EOF'
#include "kernel.h"

#define LSR 5
#define LSR_RX_READY 0x01
#define LSR_TX_EMPTY 0x20

static volatile uint8_t *const uart = (volatile uint8_t *)UART0;

void uart_putc(char c) {
    /* TODO: turn '\n' into "\r\n", wait for LSR_TX_EMPTY, then write the byte */
    uart[0] = c;
}

int uart_getc(void) {
    /* TODO: return -1 when LSR_RX_READY is clear, else the received byte */
    return -1;
}

void puts(const char *s) {
    while (*s) uart_putc(*s++);
}

int readline(char *buf, int max) {
    /* TODO: read bytes until '\r' or '\n', echo them, handle backspace, NUL-terminate */
    (void)buf; (void)max;
    return 0;
}
K_EOF
}

stub_3() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.S <<'K_EOF'
.macro SAVE reg, slot
    sd \reg, 8*\slot(sp)
.endm
.macro LOAD reg, slot
    ld \reg, 8*\slot(sp)
.endm

.align 2
.global trap_entry
trap_entry:
    csrw sscratch, sp
    addi sp, sp, -8*34
    SAVE ra, 0
    SAVE gp, 1
    SAVE tp, 2
    SAVE t0, 3
    SAVE t1, 4
    SAVE t2, 5
    SAVE s0, 6
    SAVE s1, 7
    SAVE a0, 8
    SAVE a1, 9
    SAVE a2, 10
    SAVE a3, 11
    SAVE a4, 12
    SAVE a5, 13
    SAVE a6, 14
    SAVE a7, 15
    SAVE s2, 16
    SAVE s3, 17
    SAVE s4, 18
    SAVE s5, 19
    SAVE s6, 20
    SAVE s7, 21
    SAVE s8, 22
    SAVE s9, 23
    SAVE s10, 24
    SAVE s11, 25
    SAVE t3, 26
    SAVE t4, 27
    SAVE t5, 28
    SAVE t6, 29
    csrr a0, sscratch
    SAVE a0, 30
    csrr a0, sepc
    SAVE a0, 31
    csrr a0, sstatus
    SAVE a0, 32

    mv a0, sp
    call handle_trap

    LOAD a0, 31
    csrw sepc, a0
    LOAD a0, 32
    csrw sstatus, a0
    LOAD ra, 0
    LOAD gp, 1
    LOAD tp, 2
    LOAD t0, 3
    LOAD t1, 4
    LOAD t2, 5
    LOAD s0, 6
    LOAD s1, 7
    LOAD a0, 8
    LOAD a1, 9
    LOAD a2, 10
    LOAD a3, 11
    LOAD a4, 12
    LOAD a5, 13
    LOAD a6, 14
    LOAD a7, 15
    LOAD s2, 16
    LOAD s3, 17
    LOAD s4, 18
    LOAD s5, 19
    LOAD s6, 20
    LOAD s7, 21
    LOAD s8, 22
    LOAD s9, 23
    LOAD s10, 24
    LOAD s11, 25
    LOAD t3, 26
    LOAD t4, 27
    LOAD t5, 28
    LOAD t6, 29
    LOAD sp, 30
    sret
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    puts("before the trap\n");
    asm volatile(".word 0");            /* all zeros is never a valid instruction */
    puts("survived the trap\n");
    sbi_shutdown();
}
K_EOF
keep trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    /* TODO: point stvec at trap_entry */
}

void handle_trap(struct trap_frame *f) {
    /* TODO: print scause, sepc and stval, then step f->sepc past the instruction */
    (void)f;
}
K_EOF
}

stub_4() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    if ((int64_t)scause < 0) {              /* top bit set: an interrupt, not an exception */
        if ((scause & 0xff) == 5) timer_tick();
        return;
    }
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    f->sepc += 4;
}
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    timer_init();
    uint64_t seen = 0;
    while (seen < 3) {
        asm volatile("wfi");
        if (ticks != seen) {
            seen = ticks;
            puts("tick "); put_dec(seen); puts("\n");
        }
    }
    puts("uptime: "); put_dec(ticks * 10); puts(" ms\n");
    sbi_shutdown();
}
K_EOF
keep timer.c <<'K_EOF'
#include "kernel.h"

#define INTERVAL 100000      /* 10 ms at the virt machine's 10 MHz time base */

volatile uint64_t ticks;

void timer_init(void) {
    /* TODO: ask SBI for the first timer, enable STIE in sie and SIE in sstatus */
}

void timer_tick(void) {
    /* TODO: count the tick and ask for the next one */
}
K_EOF
}

stub_5() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    pmm_init();
    puts("free frames: "); put_dec(pmm_free_count()); puts("\n");

    uint64_t *a = pmm_alloc();
    uint64_t *b = pmm_alloc();
    uint64_t *c = pmm_alloc();
    puts("after 3 allocs: "); put_dec(pmm_free_count()); puts("\n");
    puts("a="); put_hex((uint64_t)a);
    puts(" b="); put_hex((uint64_t)b);
    puts(" c="); put_hex((uint64_t)c); puts("\n");

    b[0] = 0xdeadbeef;
    pmm_free(b);
    uint64_t *d = pmm_alloc();
    puts(d == b ? "reused the freed frame\n" : "did not reuse the frame\n");
    puts(d[0] == 0 ? "frame is zeroed\n" : "frame is dirty\n");
    pmm_free(a);
    pmm_free(c);
    pmm_free(d);
    puts("free frames: "); put_dec(pmm_free_count()); puts("\n");
    sbi_shutdown();
}
K_EOF
keep pmm.c <<'K_EOF'
#include "kernel.h"

struct frame { struct frame *next; };

static struct frame *free_list;
static uint64_t free_count;

void pmm_init(void) {
    /* TODO: push every PAGE_SIZE frame from __free_ram to __free_ram_end onto free_list */
}

void *pmm_alloc(void) {
    /* TODO: pop a frame, zero it, return it (0 when none is left) */
    return 0;
}

void pmm_free(void *p) {
    /* TODO: push the frame back onto the list */
    (void)p;
}

uint64_t pmm_free_count(void) {
    return free_count;
}
K_EOF
}

stub_6() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    pmm_init();
    uint64_t *root = vm_init();

    char *page = pmm_alloc();
    const char *msg = "hello from a mapped page\n";
    for (int i = 0; msg[i]; i++) page[i] = msg[i];
    map_page(root, USER_BASE, (uint64_t)page, PTE_R | PTE_W | PTE_U | PTE_A | PTE_D);

    vm_enable(root);
    w_csr(sstatus, r_csr(sstatus) | SSTATUS_SUM);   /* let S-mode touch U pages */
    puts("paging is on\n");
    puts((char *)USER_BASE);

    volatile char c = *(volatile char *)0x20000000UL;     /* nothing is mapped here */
    (void)c;
    puts("survived the fault\n");
    sbi_shutdown();
}
K_EOF
keep vm.c <<'K_EOF'
#include "kernel.h"

void map_page(uint64_t *root, uint64_t va, uint64_t pa, uint64_t flags) {
    /* TODO: walk the three levels, allocating tables, and write the leaf entry */
    (void)root; (void)va; (void)pa; (void)flags;
}

uint64_t *vm_init(void) {
    uint64_t *root = pmm_alloc();
    /* TODO: identity-map __kernel_base up to __free_ram_end, and the UART page */
    return root;
}

void vm_enable(uint64_t *root) {
    /* TODO: write satp (mode Sv39 plus the root's page number), then sfence.vma */
    (void)root;
}
K_EOF
}

stub_7() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force switch.S <<'K_EOF'
.global switch_context
switch_context:
    addi sp, sp, -13*8
    sd ra,  0*8(sp)
    sd s0,  1*8(sp)
    sd s1,  2*8(sp)
    sd s2,  3*8(sp)
    sd s3,  4*8(sp)
    sd s4,  5*8(sp)
    sd s5,  6*8(sp)
    sd s6,  7*8(sp)
    sd s7,  8*8(sp)
    sd s8,  9*8(sp)
    sd s9, 10*8(sp)
    sd s10, 11*8(sp)
    sd s11, 12*8(sp)
    sd sp, (a0)
    ld sp, (a1)
    ld ra,  0*8(sp)
    ld s0,  1*8(sp)
    ld s1,  2*8(sp)
    ld s2,  3*8(sp)
    ld s3,  4*8(sp)
    ld s4,  5*8(sp)
    ld s5,  6*8(sp)
    ld s6,  7*8(sp)
    ld s7,  8*8(sp)
    ld s8,  9*8(sp)
    ld s9, 10*8(sp)
    ld s10, 11*8(sp)
    ld s11, 12*8(sp)
    addi sp, sp, 13*8
    ret
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

static void proc_a(void) {
    for (int i = 1; i <= 3; i++) {
        puts("A"); put_dec(i); puts(" ");
        yield();
    }
    proc_exit();
}

static void proc_b(void) {
    for (int i = 1; i <= 3; i++) {
        puts("B"); put_dec(i); puts(" ");
        yield();
    }
    proc_exit();
}

void kmain(void) {
    trap_init();
    pmm_init();
    vm_enable(vm_init());
    puts("paging is on\n");

    create_process(proc_a);
    create_process(proc_b);
    while (procs_alive()) yield();
    puts("\nall processes finished\n");
    sbi_shutdown();
}
K_EOF
keep proc.c <<'K_EOF'
#include "kernel.h"

/* slot 0 is the boot thread: kmain itself, already running on its own stack */
static struct proc procs[MAX_PROCS] = {[0] = {.pid = 0, .state = P_RUNNABLE}};
struct proc *current = &procs[0];

struct proc *create_process(void (*entry)(void)) {
    /* TODO: find a P_FREE slot, build the first stack frame so switch_context
       "returns" into entry, mark it P_RUNNABLE */
    (void)entry;
    return 0;
}

void yield(void) {
    /* TODO: pick the next P_RUNNABLE slot after current, then switch_context to it */
}

void proc_exit(void) {
    /* TODO: mark current P_ZOMBIE and yield away for good */
    for (;;) asm volatile("wfi");
}

int procs_alive(void) {
    int n = 0;
    for (int i = 1; i < MAX_PROCS; i++)
        if (procs[i].state == P_RUNNABLE) n++;
    return n;
}
K_EOF
}

stub_8() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
$CC user.c -o user.o
ld.lld -T user.ld -nostdlib user.o -o user.elf
ld.lld --oformat binary -T user.ld -nostdlib user.o -o user.bin
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S syscall.c user_bin.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.S <<'K_EOF'
.macro SAVE reg, slot
    sd \reg, 8*\slot(sp)
.endm
.macro LOAD reg, slot
    ld \reg, 8*\slot(sp)
.endm

.align 2
.global trap_entry
trap_entry:
    csrrw sp, sscratch, sp
    bnez sp, 1f
    csrr sp, sscratch
1:  addi sp, sp, -8*34
    SAVE ra, 0
    SAVE gp, 1
    SAVE tp, 2
    SAVE t0, 3
    SAVE t1, 4
    SAVE t2, 5
    SAVE s0, 6
    SAVE s1, 7
    SAVE a0, 8
    SAVE a1, 9
    SAVE a2, 10
    SAVE a3, 11
    SAVE a4, 12
    SAVE a5, 13
    SAVE a6, 14
    SAVE a7, 15
    SAVE s2, 16
    SAVE s3, 17
    SAVE s4, 18
    SAVE s5, 19
    SAVE s6, 20
    SAVE s7, 21
    SAVE s8, 22
    SAVE s9, 23
    SAVE s10, 24
    SAVE s11, 25
    SAVE t3, 26
    SAVE t4, 27
    SAVE t5, 28
    SAVE t6, 29
    csrr a0, sscratch
    SAVE a0, 30
    csrr a0, sepc
    SAVE a0, 31
    csrr a0, sstatus
    SAVE a0, 32
    csrw sscratch, zero

    mv a0, sp
    call handle_trap

    LOAD a0, 31
    csrw sepc, a0
    LOAD a0, 32
    csrw sstatus, a0
    andi a0, a0, 0x100
    bnez a0, 2f
    addi a0, sp, 8*34
    csrw sscratch, a0
2:  LOAD ra, 0
    LOAD gp, 1
    LOAD tp, 2
    LOAD t0, 3
    LOAD t1, 4
    LOAD t2, 5
    LOAD s0, 6
    LOAD s1, 7
    LOAD a0, 8
    LOAD a1, 9
    LOAD a2, 10
    LOAD a3, 11
    LOAD a4, 12
    LOAD a5, 13
    LOAD a6, 14
    LOAD a7, 15
    LOAD s2, 16
    LOAD s3, 17
    LOAD s4, 18
    LOAD s5, 19
    LOAD s6, 20
    LOAD s7, 21
    LOAD s8, 22
    LOAD s9, 23
    LOAD s10, 24
    LOAD s11, 25
    LOAD t3, 26
    LOAD t4, 27
    LOAD t5, 28
    LOAD t6, 29
    LOAD sp, 30
    sret
K_EOF
force trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    w_csr(sscratch, 0);                 /* zero tells trap_entry the trap came from the kernel */
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    if ((int64_t)scause < 0) {
        if ((scause & 0xff) == 5) timer_tick();
        return;
    }
    if (scause == 8) {                  /* ecall from U-mode */
        handle_syscall(f);
        f->sepc += 4;                   /* step past the ecall, or it traps forever */
        return;
    }
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    if (!(f->sstatus & SSTATUS_SPP)) {  /* the fault came from user mode: end that process */
        puts("user process killed\n");
        proc_exit();
    }
    f->sepc += 4;
}
K_EOF
force user.ld <<'K_EOF'
ENTRY(start)

SECTIONS {
    . = 0x1000000;
    .text : { *(.text.start) *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) }
}
K_EOF
force user_bin.S <<'K_EOF'
.section .rodata
.global user_bin_start
.global user_bin_end
.balign 8
user_bin_start:
    .incbin "user.bin"
user_bin_end:
K_EOF
force user.c <<'K_EOF'
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static void exit(void) { syscall(4, 0); }

static void puts(const char *s) {
    while (*s) putchar(*s++);
}

__attribute__((section(".text.start"))) void start(void) {
    puts("hello from user mode\n");
    while (syscall(3, 0) < 2) ;                 /* SYS_TICKS: wait for two timer ticks */
    puts("two ticks passed\n");
    long c;
    while ((c = syscall(2, 0)) < 0 && syscall(3, 0) < 30) ;   /* SYS_GETCHAR, for a while */
    if (c >= 0) {
        puts("getchar: ");
        putchar((char)c);
        putchar('\n');
    } else {
        puts("getchar: none\n");
    }
    exit();
}
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

extern char user_bin_start[], user_bin_end[];

static void load_user(uint64_t *root) {
    uint64_t size = user_bin_end - user_bin_start;
    uint64_t flags = PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D;
    for (uint64_t off = 0; off < size; off += PAGE_SIZE) {
        char *page = pmm_alloc();
        for (uint64_t i = 0; i < PAGE_SIZE && off + i < size; i++)
            page[i] = user_bin_start[off + i];
        map_page(root, USER_BASE + off, (uint64_t)page, flags);
    }
    map_page(root, USER_STACK_TOP - PAGE_SIZE, (uint64_t)pmm_alloc(), flags);
}

static void user_main(void) {
    uint64_t sstatus = (r_csr(sstatus) & ~(SSTATUS_SIE | SSTATUS_SPP)) | SSTATUS_SPIE;
    uint64_t ktop = (uint64_t)current->stack + sizeof current->stack;
    asm volatile(
        "csrw sstatus, %0\n"        /* SPP=0: sret lands in user mode; SPIE=1: interrupts on there */
        "csrw sscratch, %1\n"       /* trap_entry finds this process's kernel stack here */
        "csrw sepc, %2\n"
        "mv sp, %3\n"
        "sret"
        :: "r"(sstatus), "r"(ktop), "r"(USER_BASE), "r"(USER_STACK_TOP) : "memory");
    __builtin_unreachable();
}

void kmain(void) {
    trap_init();
    timer_init();
    pmm_init();
    uint64_t *root = vm_init();
    load_user(root);
    vm_enable(root);

    create_process(user_main);
    while (procs_alive()) yield();
    puts("user program exited\n");
    sbi_shutdown();
}
K_EOF
keep syscall.c <<'K_EOF'
#include "kernel.h"

void handle_syscall(struct trap_frame *f) {
    /* TODO: switch on f->a7 (SYS_PUTCHAR, SYS_GETCHAR, SYS_TICKS, SYS_EXIT),
       argument in f->a0, result back in f->a0 */
    (void)f;
}
K_EOF
}

stub_9() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
$CC shell.c -o user.o
ld.lld -T user.ld -nostdlib user.o -o user.elf
ld.lld --oformat binary -T user.ld -nostdlib user.o -o user.bin
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S syscall.c user_bin.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
keep shell.c <<'K_EOF'
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static int getchar(void) { return (int)syscall(2, 0); }
static void exit(void) { syscall(4, 0); }

static void puts(const char *s) {
    while (*s) putchar(*s++);
}

__attribute__((section(".text.start"))) void start(void) {
    puts("kernel shell ready\n");
    /* TODO: loop: print "$ ", read a line with getchar, run help, echo, uptime or exit */
    (void)getchar;
    exit();
}
K_EOF
}

clean_1() {
cd $K 2>/dev/null || return 0
rm -f console.c kernel.h pmm.c print.c proc.c sbi.c shell.c switch.S syscall.c timer.c trap.S trap.c user.c user.ld user_bin.S vm.c *.o *.elf user.bin
}

clean_2() {
cd $K 2>/dev/null || return 0
rm -f pmm.c proc.c shell.c switch.S syscall.c timer.c trap.S trap.c user.c user.ld user_bin.S vm.c *.o *.elf user.bin
}

clean_3() {
cd $K 2>/dev/null || return 0
rm -f pmm.c proc.c shell.c switch.S syscall.c timer.c user.c user.ld user_bin.S vm.c *.o *.elf user.bin
}

clean_4() {
cd $K 2>/dev/null || return 0
rm -f pmm.c proc.c shell.c switch.S syscall.c user.c user.ld user_bin.S vm.c *.o *.elf user.bin
}

clean_5() {
cd $K 2>/dev/null || return 0
rm -f proc.c shell.c switch.S syscall.c user.c user.ld user_bin.S vm.c *.o *.elf user.bin
}

clean_6() {
cd $K 2>/dev/null || return 0
rm -f proc.c shell.c switch.S syscall.c user.c user.ld user_bin.S *.o *.elf user.bin
}

clean_7() {
cd $K 2>/dev/null || return 0
rm -f shell.c syscall.c user.c user.ld user_bin.S *.o *.elf user.bin
}

clean_8() {
cd $K 2>/dev/null || return 0
rm -f shell.c *.o *.elf user.bin
}

clean_9() {
cd $K 2>/dev/null || return 0
rm -f  *.o *.elf user.bin
}

prepare_1() {
clean_1
k_common
stub_1
}

prepare_2() {
clean_2
k_common
ref_1
stub_2
}

prepare_3() {
clean_3
k_common
ref_1
ref_2
stub_3
}

prepare_4() {
clean_4
k_common
ref_1
ref_2
ref_3
stub_4
}

prepare_5() {
clean_5
k_common
ref_1
ref_2
ref_3
ref_4
stub_5
}

prepare_6() {
clean_6
k_common
ref_1
ref_2
ref_3
ref_4
ref_5
stub_6
}

prepare_7() {
clean_7
k_common
ref_1
ref_2
ref_3
ref_4
ref_5
ref_6
stub_7
}

prepare_8() {
clean_8
k_common
ref_1
ref_2
ref_3
ref_4
ref_5
ref_6
ref_7
stub_8
}

prepare_9() {
clean_9
k_common
ref_1
ref_2
ref_3
ref_4
ref_5
ref_6
ref_7
ref_8
stub_9
}

ref_all() {
k_common
ref_1
ref_2
ref_3
ref_4
ref_5
ref_6
ref_7
ref_8
ref_9
}

# refk_N: ref_N, but the file the learner writes in lesson N is only written when absent
refk_1() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
keep kernel.c <<'K_EOF'
#include <stdint.h>

#define UART0 0x10000000UL

static void uart_putc(char c) {
    *(volatile uint8_t *)UART0 = c;
}

static void puts(const char *s) {
    while (*s) uart_putc(*s++);
}

static void sbi_shutdown(void) {
    register long a0 asm("a0") = 0;      /* reset type: shutdown */
    register long a1 asm("a1") = 0;      /* reason: none */
    register long a6 asm("a6") = 0;      /* function 0: system_reset */
    register long a7 asm("a7") = 0x53525354;   /* extension "SRST" */
    asm volatile("ecall" : "+r"(a0), "+r"(a1) : "r"(a6), "r"(a7) : "memory");
}

void kmain(void) {
    puts("Hello, kernel!\n");
    sbi_shutdown();
    for (;;) asm volatile("wfi");
}
K_EOF
}

refk_2() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    char line[64];
    puts("console ready\n> ");
    int n = readline(line, sizeof line);
    puts("you typed: ");
    puts(line);
    puts(" (");
    put_dec(n);
    puts(" bytes)\n");
    sbi_shutdown();
}
K_EOF
keep console.c <<'K_EOF'
#include "kernel.h"

#define LSR 5
#define LSR_RX_READY 0x01
#define LSR_TX_EMPTY 0x20

static volatile uint8_t *const uart = (volatile uint8_t *)UART0;

void uart_putc(char c) {
    if (c == '\n') uart_putc('\r');
    while (!(uart[LSR] & LSR_TX_EMPTY)) ;
    uart[0] = c;
}

int uart_getc(void) {
    if (!(uart[LSR] & LSR_RX_READY)) return -1;
    return uart[0];
}

void puts(const char *s) {
    while (*s) uart_putc(*s++);
}

int readline(char *buf, int max) {
    int n = 0;
    for (;;) {
        int c = uart_getc();
        if (c < 0) continue;
        if (c == '\r' || c == '\n') { uart_putc('\n'); break; }
        if (c == 0x7f || c == '\b') {
            if (n > 0) { n--; puts("\b \b"); }
            continue;
        }
        if (n < max - 1) { buf[n++] = c; uart_putc(c); }
    }
    buf[n] = 0;
    return n;
}
K_EOF
}

refk_3() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.S <<'K_EOF'
.macro SAVE reg, slot
    sd \reg, 8*\slot(sp)
.endm
.macro LOAD reg, slot
    ld \reg, 8*\slot(sp)
.endm

.align 2
.global trap_entry
trap_entry:
    csrw sscratch, sp
    addi sp, sp, -8*34
    SAVE ra, 0
    SAVE gp, 1
    SAVE tp, 2
    SAVE t0, 3
    SAVE t1, 4
    SAVE t2, 5
    SAVE s0, 6
    SAVE s1, 7
    SAVE a0, 8
    SAVE a1, 9
    SAVE a2, 10
    SAVE a3, 11
    SAVE a4, 12
    SAVE a5, 13
    SAVE a6, 14
    SAVE a7, 15
    SAVE s2, 16
    SAVE s3, 17
    SAVE s4, 18
    SAVE s5, 19
    SAVE s6, 20
    SAVE s7, 21
    SAVE s8, 22
    SAVE s9, 23
    SAVE s10, 24
    SAVE s11, 25
    SAVE t3, 26
    SAVE t4, 27
    SAVE t5, 28
    SAVE t6, 29
    csrr a0, sscratch
    SAVE a0, 30
    csrr a0, sepc
    SAVE a0, 31
    csrr a0, sstatus
    SAVE a0, 32

    mv a0, sp
    call handle_trap

    LOAD a0, 31
    csrw sepc, a0
    LOAD a0, 32
    csrw sstatus, a0
    LOAD ra, 0
    LOAD gp, 1
    LOAD tp, 2
    LOAD t0, 3
    LOAD t1, 4
    LOAD t2, 5
    LOAD s0, 6
    LOAD s1, 7
    LOAD a0, 8
    LOAD a1, 9
    LOAD a2, 10
    LOAD a3, 11
    LOAD a4, 12
    LOAD a5, 13
    LOAD a6, 14
    LOAD a7, 15
    LOAD s2, 16
    LOAD s3, 17
    LOAD s4, 18
    LOAD s5, 19
    LOAD s6, 20
    LOAD s7, 21
    LOAD s8, 22
    LOAD s9, 23
    LOAD s10, 24
    LOAD s11, 25
    LOAD t3, 26
    LOAD t4, 27
    LOAD t5, 28
    LOAD t6, 29
    LOAD sp, 30
    sret
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    puts("before the trap\n");
    asm volatile(".word 0");            /* all zeros is never a valid instruction */
    puts("survived the trap\n");
    sbi_shutdown();
}
K_EOF
keep trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    f->sepc += 4;
}
K_EOF
}

refk_4() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    if ((int64_t)scause < 0) {              /* top bit set: an interrupt, not an exception */
        if ((scause & 0xff) == 5) timer_tick();
        return;
    }
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    f->sepc += 4;
}
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    timer_init();
    uint64_t seen = 0;
    while (seen < 3) {
        asm volatile("wfi");
        if (ticks != seen) {
            seen = ticks;
            puts("tick "); put_dec(seen); puts("\n");
        }
    }
    puts("uptime: "); put_dec(ticks * 10); puts(" ms\n");
    sbi_shutdown();
}
K_EOF
keep timer.c <<'K_EOF'
#include "kernel.h"

#define INTERVAL 100000      /* 10 ms at the virt machine's 10 MHz time base */

volatile uint64_t ticks;

static uint64_t now(void) {
    return r_csr(time);
}

void timer_init(void) {
    sbi_set_timer(now() + INTERVAL);
    w_csr(sie, r_csr(sie) | SIE_STIE);
    w_csr(sstatus, r_csr(sstatus) | SSTATUS_SIE);
}

void timer_tick(void) {
    ticks++;
    sbi_set_timer(now() + INTERVAL);
}
K_EOF
}

refk_5() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    pmm_init();
    puts("free frames: "); put_dec(pmm_free_count()); puts("\n");

    uint64_t *a = pmm_alloc();
    uint64_t *b = pmm_alloc();
    uint64_t *c = pmm_alloc();
    puts("after 3 allocs: "); put_dec(pmm_free_count()); puts("\n");
    puts("a="); put_hex((uint64_t)a);
    puts(" b="); put_hex((uint64_t)b);
    puts(" c="); put_hex((uint64_t)c); puts("\n");

    b[0] = 0xdeadbeef;
    pmm_free(b);
    uint64_t *d = pmm_alloc();
    puts(d == b ? "reused the freed frame\n" : "did not reuse the frame\n");
    puts(d[0] == 0 ? "frame is zeroed\n" : "frame is dirty\n");
    pmm_free(a);
    pmm_free(c);
    pmm_free(d);
    puts("free frames: "); put_dec(pmm_free_count()); puts("\n");
    sbi_shutdown();
}
K_EOF
keep pmm.c <<'K_EOF'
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
K_EOF
}

refk_6() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

void kmain(void) {
    trap_init();
    pmm_init();
    uint64_t *root = vm_init();

    char *page = pmm_alloc();
    const char *msg = "hello from a mapped page\n";
    for (int i = 0; msg[i]; i++) page[i] = msg[i];
    map_page(root, USER_BASE, (uint64_t)page, PTE_R | PTE_W | PTE_U | PTE_A | PTE_D);

    vm_enable(root);
    w_csr(sstatus, r_csr(sstatus) | SSTATUS_SUM);   /* let S-mode touch U pages */
    puts("paging is on\n");
    puts((char *)USER_BASE);

    volatile char c = *(volatile char *)0x20000000UL;     /* nothing is mapped here */
    (void)c;
    puts("survived the fault\n");
    sbi_shutdown();
}
K_EOF
keep vm.c <<'K_EOF'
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
K_EOF
}

refk_7() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force switch.S <<'K_EOF'
.global switch_context
switch_context:
    addi sp, sp, -13*8
    sd ra,  0*8(sp)
    sd s0,  1*8(sp)
    sd s1,  2*8(sp)
    sd s2,  3*8(sp)
    sd s3,  4*8(sp)
    sd s4,  5*8(sp)
    sd s5,  6*8(sp)
    sd s6,  7*8(sp)
    sd s7,  8*8(sp)
    sd s8,  9*8(sp)
    sd s9, 10*8(sp)
    sd s10, 11*8(sp)
    sd s11, 12*8(sp)
    sd sp, (a0)
    ld sp, (a1)
    ld ra,  0*8(sp)
    ld s0,  1*8(sp)
    ld s1,  2*8(sp)
    ld s2,  3*8(sp)
    ld s3,  4*8(sp)
    ld s4,  5*8(sp)
    ld s5,  6*8(sp)
    ld s6,  7*8(sp)
    ld s7,  8*8(sp)
    ld s8,  9*8(sp)
    ld s9, 10*8(sp)
    ld s10, 11*8(sp)
    ld s11, 12*8(sp)
    addi sp, sp, 13*8
    ret
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

static void proc_a(void) {
    for (int i = 1; i <= 3; i++) {
        puts("A"); put_dec(i); puts(" ");
        yield();
    }
    proc_exit();
}

static void proc_b(void) {
    for (int i = 1; i <= 3; i++) {
        puts("B"); put_dec(i); puts(" ");
        yield();
    }
    proc_exit();
}

void kmain(void) {
    trap_init();
    pmm_init();
    vm_enable(vm_init());
    puts("paging is on\n");

    create_process(proc_a);
    create_process(proc_b);
    while (procs_alive()) yield();
    puts("\nall processes finished\n");
    sbi_shutdown();
}
K_EOF
keep proc.c <<'K_EOF'
#include "kernel.h"

/* slot 0 is the boot thread: kmain itself, already running on its own stack */
static struct proc procs[MAX_PROCS] = {[0] = {.pid = 0, .state = P_RUNNABLE}};
struct proc *current = &procs[0];

struct proc *create_process(void (*entry)(void)) {
    for (int i = 1; i < MAX_PROCS; i++) {
        struct proc *p = &procs[i];
        if (p->state != P_FREE) continue;
        uint64_t *sp = (uint64_t *)(p->stack + sizeof p->stack);
        sp -= 13;                           /* room for ra and s0..s11 */
        for (int r = 0; r < 13; r++) sp[r] = 0;
        sp[0] = (uint64_t)entry;            /* switch_context's ret jumps here */
        p->pid = i;
        p->sp = (uint64_t)sp;
        p->state = P_RUNNABLE;
        return p;
    }
    return 0;
}

void yield(void) {
    struct proc *prev = current;
    for (int i = 1; i <= MAX_PROCS; i++) {
        struct proc *next = &procs[(prev->pid + i) % MAX_PROCS];
        if (next->state != P_RUNNABLE) continue;
        if (next == prev) return;
        current = next;
        switch_context(&prev->sp, &next->sp);
        return;
    }
}

void proc_exit(void) {
    current->state = P_ZOMBIE;
    yield();
    for (;;) asm volatile("wfi");
}

int procs_alive(void) {
    int n = 0;
    for (int i = 1; i < MAX_PROCS; i++)
        if (procs[i].state == P_RUNNABLE) n++;
    return n;
}
K_EOF
}

refk_8() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
$CC user.c -o user.o
ld.lld -T user.ld -nostdlib user.o -o user.elf
ld.lld --oformat binary -T user.ld -nostdlib user.o -o user.bin
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S syscall.c user_bin.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
force trap.S <<'K_EOF'
.macro SAVE reg, slot
    sd \reg, 8*\slot(sp)
.endm
.macro LOAD reg, slot
    ld \reg, 8*\slot(sp)
.endm

.align 2
.global trap_entry
trap_entry:
    csrrw sp, sscratch, sp
    bnez sp, 1f
    csrr sp, sscratch
1:  addi sp, sp, -8*34
    SAVE ra, 0
    SAVE gp, 1
    SAVE tp, 2
    SAVE t0, 3
    SAVE t1, 4
    SAVE t2, 5
    SAVE s0, 6
    SAVE s1, 7
    SAVE a0, 8
    SAVE a1, 9
    SAVE a2, 10
    SAVE a3, 11
    SAVE a4, 12
    SAVE a5, 13
    SAVE a6, 14
    SAVE a7, 15
    SAVE s2, 16
    SAVE s3, 17
    SAVE s4, 18
    SAVE s5, 19
    SAVE s6, 20
    SAVE s7, 21
    SAVE s8, 22
    SAVE s9, 23
    SAVE s10, 24
    SAVE s11, 25
    SAVE t3, 26
    SAVE t4, 27
    SAVE t5, 28
    SAVE t6, 29
    csrr a0, sscratch
    SAVE a0, 30
    csrr a0, sepc
    SAVE a0, 31
    csrr a0, sstatus
    SAVE a0, 32
    csrw sscratch, zero

    mv a0, sp
    call handle_trap

    LOAD a0, 31
    csrw sepc, a0
    LOAD a0, 32
    csrw sstatus, a0
    andi a0, a0, 0x100
    bnez a0, 2f
    addi a0, sp, 8*34
    csrw sscratch, a0
2:  LOAD ra, 0
    LOAD gp, 1
    LOAD tp, 2
    LOAD t0, 3
    LOAD t1, 4
    LOAD t2, 5
    LOAD s0, 6
    LOAD s1, 7
    LOAD a0, 8
    LOAD a1, 9
    LOAD a2, 10
    LOAD a3, 11
    LOAD a4, 12
    LOAD a5, 13
    LOAD a6, 14
    LOAD a7, 15
    LOAD s2, 16
    LOAD s3, 17
    LOAD s4, 18
    LOAD s5, 19
    LOAD s6, 20
    LOAD s7, 21
    LOAD s8, 22
    LOAD s9, 23
    LOAD s10, 24
    LOAD s11, 25
    LOAD t3, 26
    LOAD t4, 27
    LOAD t5, 28
    LOAD t6, 29
    LOAD sp, 30
    sret
K_EOF
force trap.c <<'K_EOF'
#include "kernel.h"

void trap_init(void) {
    w_csr(sscratch, 0);                 /* zero tells trap_entry the trap came from the kernel */
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    if ((int64_t)scause < 0) {
        if ((scause & 0xff) == 5) timer_tick();
        return;
    }
    if (scause == 8) {                  /* ecall from U-mode */
        handle_syscall(f);
        f->sepc += 4;                   /* step past the ecall, or it traps forever */
        return;
    }
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    if (!(f->sstatus & SSTATUS_SPP)) {  /* the fault came from user mode: end that process */
        puts("user process killed\n");
        proc_exit();
    }
    f->sepc += 4;
}
K_EOF
force user.ld <<'K_EOF'
ENTRY(start)

SECTIONS {
    . = 0x1000000;
    .text : { *(.text.start) *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) }
}
K_EOF
force user_bin.S <<'K_EOF'
.section .rodata
.global user_bin_start
.global user_bin_end
.balign 8
user_bin_start:
    .incbin "user.bin"
user_bin_end:
K_EOF
force user.c <<'K_EOF'
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static void exit(void) { syscall(4, 0); }

static void puts(const char *s) {
    while (*s) putchar(*s++);
}

__attribute__((section(".text.start"))) void start(void) {
    puts("hello from user mode\n");
    while (syscall(3, 0) < 2) ;                 /* SYS_TICKS: wait for two timer ticks */
    puts("two ticks passed\n");
    long c;
    while ((c = syscall(2, 0)) < 0 && syscall(3, 0) < 30) ;   /* SYS_GETCHAR, for a while */
    if (c >= 0) {
        puts("getchar: ");
        putchar((char)c);
        putchar('\n');
    } else {
        puts("getchar: none\n");
    }
    exit();
}
K_EOF
force kernel.c <<'K_EOF'
#include "kernel.h"

extern char user_bin_start[], user_bin_end[];

static void load_user(uint64_t *root) {
    uint64_t size = user_bin_end - user_bin_start;
    uint64_t flags = PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D;
    for (uint64_t off = 0; off < size; off += PAGE_SIZE) {
        char *page = pmm_alloc();
        for (uint64_t i = 0; i < PAGE_SIZE && off + i < size; i++)
            page[i] = user_bin_start[off + i];
        map_page(root, USER_BASE + off, (uint64_t)page, flags);
    }
    map_page(root, USER_STACK_TOP - PAGE_SIZE, (uint64_t)pmm_alloc(), flags);
}

static void user_main(void) {
    uint64_t sstatus = (r_csr(sstatus) & ~(SSTATUS_SIE | SSTATUS_SPP)) | SSTATUS_SPIE;
    uint64_t ktop = (uint64_t)current->stack + sizeof current->stack;
    asm volatile(
        "csrw sstatus, %0\n"        /* SPP=0: sret lands in user mode; SPIE=1: interrupts on there */
        "csrw sscratch, %1\n"       /* trap_entry finds this process's kernel stack here */
        "csrw sepc, %2\n"
        "mv sp, %3\n"
        "sret"
        :: "r"(sstatus), "r"(ktop), "r"(USER_BASE), "r"(USER_STACK_TOP) : "memory");
    __builtin_unreachable();
}

void kmain(void) {
    trap_init();
    timer_init();
    pmm_init();
    uint64_t *root = vm_init();
    load_user(root);
    vm_enable(root);

    create_process(user_main);
    while (procs_alive()) yield();
    puts("user program exited\n");
    sbi_shutdown();
}
K_EOF
keep syscall.c <<'K_EOF'
#include "kernel.h"

void handle_syscall(struct trap_frame *f) {
    switch (f->a7) {
    case SYS_PUTCHAR:
        uart_putc((char)f->a0);
        f->a0 = 0;
        break;
    case SYS_GETCHAR:
        f->a0 = (uint64_t)(int64_t)uart_getc();     /* -1 when nothing has arrived */
        break;
    case SYS_TICKS:
        f->a0 = ticks;
        break;
    case SYS_EXIT:
        proc_exit();
    default:
        f->a0 = (uint64_t)-1;
    }
}
K_EOF
}

refk_9() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
$CC shell.c -o user.o
ld.lld -T user.ld -nostdlib user.o -o user.elf
ld.lld --oformat binary -T user.ld -nostdlib user.o -o user.bin
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S syscall.c user_bin.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
keep shell.c <<'K_EOF'
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static long ticks(void) { return syscall(3, 0); }
static void exit(void) { syscall(4, 0); }

static int getchar(void) {
    long c;
    while ((c = syscall(2, 0)) < 0) ;
    return (int)c;
}

static void puts(const char *s) {
    while (*s) putchar(*s++);
}

static void put_dec(unsigned long v) {
    char buf[20];
    int n = 0;
    do { buf[n++] = '0' + v % 10; v /= 10; } while (v);
    while (n) putchar(buf[--n]);
}

static int starts_with(const char *s, const char *prefix) {
    while (*prefix) if (*s++ != *prefix++) return 0;
    return 1;
}

static int same(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return *a == *b;
}

static void read_line(char *buf, int max) {
    int n = 0;
    for (;;) {
        int c = getchar();
        if (c == '\r' || c == '\n') break;
        if (n < max - 1) { buf[n++] = (char)c; putchar((char)c); }
    }
    buf[n] = 0;
    putchar('\n');
}

__attribute__((section(".text.start"))) void start(void) {
    char line[64];
    puts("kernel shell ready\n");
    for (;;) {
        puts("$ ");
        read_line(line, sizeof line);
        if (same(line, "help")) {
            puts("commands: help echo uptime exit\n");
        } else if (starts_with(line, "echo ")) {
            puts(line + 5);
            putchar('\n');
        } else if (same(line, "uptime")) {
            puts("uptime: ");
            put_dec(ticks() * 10);
            puts(" ms\n");
        } else if (same(line, "exit")) {
            puts("bye\n");
            exit();
        } else if (line[0]) {
            puts("unknown command: ");
            puts(line);
            putchar('\n');
        }
    }
}
K_EOF
}

build_9() {
mkdir -p $K
cd $K
force build.sh <<'K_EOF'
#!/bin/sh
set -e
cd "$(dirname "$0")"
CC="clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c"
$CC shell.c -o user.o
ld.lld -T user.ld -nostdlib user.o -o user.elf
ld.lld --oformat binary -T user.ld -nostdlib user.o -o user.bin
OBJS=
for f in boot.S kernel.c console.c print.c sbi.c trap.S trap.c timer.c pmm.c vm.c proc.c switch.S syscall.c user_bin.S; do
    $CC $f -o $f.o
    OBJS="$OBJS $f.o"
done
ld.lld -T kernel.ld -nostdlib $OBJS -o kernel.elf
K_EOF
}

