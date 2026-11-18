# shared/exam.sh: the exam's starting points. Each copies the finished kernel into its own folder
# and leaves the one file the learner changes in place when it exists.
EXAM=/home/learner/lab/project-kernel/exam
ebase() {
k_common
ref_1
ref_2
ref_3
refk_4
ref_5
ref_6
ref_7
}

exam_getpid() {
K=$EXAM/getpid
ebase
refk_8
cd $K
build_9
cd $K
force shell.c <<'K_EOF'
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
    long pid = syscall(5, 0);               /* the new SYS_GETPID */
    puts("pid=");
    if (pid < 0) puts("error");
    else putchar('0' + (char)pid);
    putchar('\n');
    exit();
}
K_EOF
}

exam_rev() {
K=$EXAM/rev
ebase
refk_8
cd $K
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
build_9
}

exam_seconds() {
K=$EXAM/seconds
ebase
refk_8
cd $K
force shell.c <<'K_EOF'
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
    while (syscall(6, 0) < 1 && syscall(3, 0) < 300) ;   /* SYS_SECONDS, bounded by 3 s of ticks */
    if (syscall(6, 0) >= 1) puts("one second passed\n");
    else puts("seconds never advanced\n");
    exit();
}
K_EOF
build_9
}
