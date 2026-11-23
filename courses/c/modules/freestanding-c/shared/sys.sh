# sys_small writes the three-argument sys.h of the syscalls lesson, sys_full the six-argument one
sys_small() {
force sys.h <<'X'
#ifndef SYS_H
#define SYS_H
#include <stddef.h>
#include <sys/syscall.h>

static inline long sys_call3(long n, long a, long b, long c) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    __asm__ volatile ("svc #0"
                      : "+r"(x0)
                      : "r"(x1), "r"(x2), "r"(x8)
                      : "memory");
    return x0;
}

static inline long sys_write(int fd, const void *buf, size_t n) {
    return sys_call3(SYS_write, fd, (long)buf, (long)n);
}

[[noreturn]] static inline void sys_exit(int code) {
    sys_call3(SYS_exit_group, code, 0, 0);
    __builtin_unreachable();
}
#endif
X
}
sys_full() {
force sys.h <<'X'
#ifndef SYS_H
#define SYS_H
#include <stddef.h>
#include <sys/syscall.h>

static inline long sys_call6(long n, long a, long b, long c, long d, long e, long f) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x4 __asm__("x4") = e;
    register long x5 __asm__("x5") = f;
    __asm__ volatile ("svc #0"
                      : "+r"(x0)
                      : "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x8)
                      : "memory");
    return x0;
}

static inline long sys_write(int fd, const void *buf, size_t n) {
    return sys_call6(SYS_write, fd, (long)buf, (long)n, 0, 0, 0);
}

static inline long sys_mmap(void *addr, size_t len, int prot, int flags, int fd, long off) {
    return sys_call6(SYS_mmap, (long)addr, (long)len, prot, flags, fd, off);
}

[[noreturn]] static inline void sys_exit(int code) {
    sys_call6(SYS_exit_group, code, 0, 0, 0, 0, 0);
    __builtin_unreachable();
}
#endif
X
}
