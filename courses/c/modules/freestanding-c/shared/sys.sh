# sys_small writes the three-argument sys.h of the syscalls lesson, sys_full the six-argument one
sys_small() {
force sys.h <<'X'
#ifndef SYS_H
#define SYS_H
#include <stddef.h>
#include <sys/syscall.h>

static inline long sys_call3(long n, long a, long b, long c) {
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(n), "D"(a), "S"(b), "d"(c)
                      : "rcx", "r11", "memory");
    return ret;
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
    register long r10 __asm__("r10") = d;
    register long r8 __asm__("r8") = e;
    register long r9 __asm__("r9") = f;
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8), "r"(r9)
                      : "rcx", "r11", "memory");
    return ret;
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
