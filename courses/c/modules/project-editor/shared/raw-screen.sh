# shared/raw-screen.sh: the editor project as raw-screen begins (earlier pieces real, this lesson's piece stubbed).
# Writes every file fresh and unconditionally, so a setup is a reset to this lesson's starting
# state and the lesson verifies on its own and in sequence with the others.
L=/home/learner/lab/project-editor/editor
prepare_raw_screen() {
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

#define EDITOR_VERSION "0.1"
#define CTRL(k) ((k) & 0x1f)

struct editor {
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

static int read_key(void) {
    char c;
    ssize_t n;
    while ((n = read(STDIN_FILENO, &c, 1)) != 1)
        if (n == -1 && errno != EAGAIN) die("read");
    return (unsigned char)c;
}

static void get_window_size(void) {
    struct winsize ws;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1 || ws.ws_col == 0) {
        E.cols = 80;
        E.rows = 24;
    } else {
        E.cols = ws.ws_col;
        E.rows = ws.ws_row;
    }
}

/* Draw one frame. Right now it only blanks the screen: every frame is a flicker of nothing.
 * Your job is to draw a column of ~ down the left and a centred welcome line, building the
 * whole frame in one buffer and sending it with a single write(). */
static void refresh_screen(void) {
    write(STDOUT_FILENO, "\x1b[2J\x1b[H", 7);
    /* TODO: draw the ~ column and the welcome line here, in one write */
}

int main(void) {
    enable_raw();
    get_window_size();
    for (;;) {
        refresh_screen();
        int c = read_key();
        if (c == CTRL('q')) {
            write(STDOUT_FILENO, "\x1b[H", 3);
            exit(0);
        }
    }
}
CY_FILE
}
