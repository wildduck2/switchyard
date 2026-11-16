# shared/reading-keys.sh: the editor project as reading-keys begins (earlier pieces real, this lesson's piece stubbed).
# Writes every file fresh and unconditionally, so a setup is a reset to this lesson's starting
# state and the lesson verifies on its own and in sequence with the others.
L=/home/learner/lab/project-editor/editor
prepare_reading_keys() {
  mkdir -p "$L"
  cat > "$L/main.c" <<'CY_FILE'
#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>
#include <sys/ioctl.h>

#define CTRL(k) ((k) & 0x1f)

enum key {
    KEY_LEFT = 1000, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END
};

/* three lines of text to move a cursor over, so the movement has something to land on */
static const char *demo[] = { "first", "second line", "third" };
#define NROWS 3

struct editor {
    size_t cx, cy;
    int rows, cols;
    struct termios orig;
};
static struct editor E;

static void disable_raw(void) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &E.orig); }

static void die(const char *s) {
    write(STDOUT_FILENO, "\x1b[2J\x1b[H", 7);
    perror(s);
    exit(1);
}

static void enable_raw(void) {
    if (tcgetattr(STDIN_FILENO, &E.orig) == -1) die("tcgetattr");
    atexit(disable_raw);
    struct termios raw = E.orig;
    raw.c_iflag &= ~(BRKINT | ICRNL | INPCK | ISTRIP | IXON);
    raw.c_oflag &= ~(OPOST);
    raw.c_cflag |= (CS8);
    raw.c_lflag &= ~(ECHO | ICANON | IEXTEN | ISIG);
    raw.c_cc[VMIN] = 0;
    raw.c_cc[VTIME] = 1;
    if (tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) == -1) die("tcsetattr");
}

/* Read one keypress. A plain byte comes back as itself. An escape sequence (what the arrow
 * keys send: ESC, '[', then a letter) is not decoded yet, so an arrow press turns into a
 * bare ESC and the cursor never moves. Your job is to recognise those sequences and return
 * KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT (and Home/End) instead. */
static int read_key(void) {
    char c;
    ssize_t n;
    while ((n = read(STDIN_FILENO, &c, 1)) != 1)
        if (n == -1 && errno != EAGAIN) die("read");
    if (c != '\x1b') return (unsigned char)c;
    /* TODO: read the rest of the escape sequence and return the right KEY_* code */
    return '\x1b';
}

static void get_window_size(void) {
    struct winsize ws;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1 || ws.ws_col == 0) {
        E.cols = 80; E.rows = 24;
    } else {
        E.cols = ws.ws_col; E.rows = ws.ws_row;
    }
}

static void move_cursor(int key) {
    size_t rowlen = E.cy < NROWS ? strlen(demo[E.cy]) : 0;
    switch (key) {
        case KEY_LEFT:  if (E.cx > 0) E.cx--; break;
        case KEY_RIGHT: if (E.cx < rowlen) E.cx++; break;
        case KEY_UP:    if (E.cy > 0) E.cy--; break;
        case KEY_DOWN:  if (E.cy + 1 < NROWS) E.cy++; break;
        case KEY_HOME:  E.cx = 0; break;
        case KEY_END:   E.cx = rowlen; break;
    }
    rowlen = E.cy < NROWS ? strlen(demo[E.cy]) : 0;
    if (E.cx > rowlen) E.cx = rowlen;
}

struct abuf { char *b; size_t len; };
static void ab_append(struct abuf *a, const char *s, size_t n) {
    char *nb = realloc(a->b, a->len + n);
    if (!nb) return;
    memcpy(&nb[a->len], s, n);
    a->b = nb; a->len += n;
}
static void ab_free(struct abuf *a) { free(a->b); }

static void refresh_screen(void) {
    struct abuf a = { .b = NULL, .len = 0 };
    ab_append(&a, "\x1b[?25l", 6);
    ab_append(&a, "\x1b[H", 3);
    for (int y = 0; y < E.rows - 1; y++) {
        if (y < NROWS) ab_append(&a, demo[y], strlen(demo[y]));
        else ab_append(&a, "~", 1);
        ab_append(&a, "\x1b[K", 3);
        ab_append(&a, "\r\n", 2);
    }
    char status[80];
    int sl = snprintf(status, sizeof(status), "cursor at L%zu C%zu", E.cy + 1, E.cx + 1);
    ab_append(&a, "\x1b[7m", 4);
    ab_append(&a, status, (size_t)sl);
    for (int i = sl; i < E.cols; i++) ab_append(&a, " ", 1);
    ab_append(&a, "\x1b[m", 3);
    char buf[32];
    int bn = snprintf(buf, sizeof(buf), "\x1b[%zu;%zuH", E.cy + 1, E.cx + 1);
    ab_append(&a, buf, (size_t)bn);
    ab_append(&a, "\x1b[?25h", 6);
    write(STDOUT_FILENO, a.b, a.len);
    ab_free(&a);
}

int main(void) {
    enable_raw();
    get_window_size();
    for (;;) {
        refresh_screen();
        int c = read_key();
        if (c == CTRL('q')) { write(STDOUT_FILENO, "\x1b[H", 3); exit(0); }
        move_cursor(c);
    }
}
CY_FILE
}
