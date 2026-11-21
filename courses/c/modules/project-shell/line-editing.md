---
id: line-editing
title: "Line editing and history"
summary: "Read input in raw mode so the shell controls every keystroke: a moving cursor, backspace, and up-arrow history, repainted by hand on each key. Enter raw mode only while typing, and leave it before a command runs."
minutes: 20
objectives:
  - Enter raw mode with termios and read one keystroke at a time
  - Handle printable keys, backspace, the arrow keys and Enter, repainting the line
  - Walk a history of past lines with the up and down arrows
sources:
  - title: "termios(3) manual page"
    url: https://man7.org/linux/man-pages/man3/termios.3.html
  - title: "Console Codes: escape sequences console_codes(4)"
    url: https://man7.org/linux/man-pages/man4/console_codes.4.html
resources:
  - title: "Build Your Own Text Editor (antirez's kilo, annotated)"
    url: https://viewsourcecode.org/snaptoken/kilo/
    kind: article
    note: The clearest walkthrough of termios raw mode and reading keys, which this reuses.
---

Up to now the shell has read a line the easy way. The terminal's own line discipline echoes your
keystrokes, handles backspace, and hands over a finished line when you press Enter. That is
*cooked mode*, and it is why the earlier shells had no cursor and no history. A real shell takes
over. It reads one keystroke at a time in *raw mode*, draws the line itself, and can move a
cursor and recall past commands. This lesson writes that line editor.

## Raw mode, for the duration of a line only

Raw mode turns off the terminal's cooperation, with no echo, no line buffering and no built-in
editing. The shell sets it with `termios` by clearing three flags, and keeps the old settings to
restore. In the finished `line.c`:

```c
struct termios orig, raw;
tcgetattr(STDIN_FILENO, &orig);
raw = orig;
raw.c_lflag &= ~(ICANON | ECHO | ISIG);   /* no line mode, no echo, no signal keys */
tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);
```

Clearing `ICANON` makes `read` return each keystroke immediately instead of waiting for Enter.
Clearing `ECHO` stops the terminal printing the keys, because the editor prints them itself,
where it wants. Clearing `ISIG` means Ctrl-C arrives as a byte to handle instead of a signal. The
editor enters raw mode when it starts reading a line and restores `orig` before it returns, so
the command that runs next sees a normal terminal.

## Keys, and repainting the line

In raw mode the editor reads bytes and decides what each means. A printable character is inserted
at the cursor, backspace deletes the one before it, and Enter finishes the line. The arrow keys
are not single bytes. They arrive as an *escape sequence*, `ESC [ A` for up, `ESC [ C` for right,
and so on, which the editor reads as three bytes.

After every edit the editor repaints the line. It sends a carriage return, the prompt, the buffer,
a clear to the end of the line, and then moves the cursor to the right column. The key handling
reads:

```c
if (c == 27) {                                 /* ESC: an arrow key follows */
    char seq[2];
    read(STDIN_FILENO, &seq[0], 1);
    read(STDIN_FILENO, &seq[1], 1);
    if (seq[0] == '[') {
        if (seq[1] == 'C' && cur < len) cur++;         /* right */
        else if (seq[1] == 'D' && cur > 0) cur--;      /* left */
        else if (seq[1] == 'A') /* up: recall older history */ ;
    }
}
```

## History

Each finished line is appended to a *history* list. The up arrow walks back through it, loading
an older line into the buffer, and the down arrow walks forward, back to an empty line at the
end. Because the editor owns the buffer, recalling a line is copying it in and repainting.

## Running it

With the task below finished, drive the shell with `cy-tty`. Run a command, press up to recall
it, and press Enter to run it again. `Up` is `cy-tty`'s name for the up arrow:

```console
$ cy-tty ~/lab/project-shell/shell "$(printf 'echo hey\nEnter\nUp\nEnter\nexit\nEnter\n')"
sh$ echo hey
hey
sh$ echo hey
hey
sh$ exit
```

The up arrow brought back the previous `echo hey`, and running it printed `hey` a second time.
In cooked mode the up arrow would have put the raw escape bytes into the line, and in raw mode
the editor interprets it as "recall history".

```quiz
id: why-restore-termios
question: "Why does the editor restore the saved terminal settings before the command runs, not just when the shell exits?"
options:
  - text: "So the command runs with a normal terminal, because a program like cat expects the terminal in cooked mode."
    correct: true
    why: Raw mode is for line editing only, and the child program needs the terminal in its normal state, so the shell restores it before each command.
  - text: "Because termios settings cannot be kept across a read."
    why: They can be kept. The shell restores them deliberately so the command does not inherit raw mode.
  - text: "Because raw mode would make the command run faster."
    why: It is about correctness, not speed. The command needs the terminal in its usual mode.
  - text: "Because the shell can only call tcsetattr once."
    why: It is called many times, and each command should see a normal terminal.
explain: "Raw mode exists only so the shell can edit a line. A program that runs next expects a normal terminal, so the shell restores the saved settings before handing it over."
```

```quiz
id: arrow-escape
question: "You press the up arrow in raw mode. What does the program receive?"
options:
  - text: "A short escape sequence of several bytes, starting with ESC, byte 27, such as ESC `[` `A`."
    correct: true
    why: Arrow keys are not single characters. The terminal sends an escape sequence the program must parse.
  - text: "A single byte with a special code for 'up'."
    why: There is no single up byte, because the terminal encodes it as an escape sequence of several bytes.
  - text: "Nothing, until Enter is pressed."
    why: In raw mode each keystroke arrives immediately, including the escape sequence for an arrow.
  - text: "The literal text `up`."
    why: The terminal sends the control bytes ESC [ A, never the word.
explain: "Arrow keys send an escape sequence, ESC, then `[`, then a letter. The editor reads ESC and the following bytes and maps them to cursor moves or history."
```

## Write the line editor

```task
id: write-line-editor
title: Read a line in raw mode with history
goal: |
  In `~/lab/project-shell/shell`, `line.c` reads a whole line with `getline` in cooked mode, so
  there is no cursor and no history. Rewrite `read_line` so, when interactive, it enters raw mode
  with `termios`, reads one key at a time, and handles printable characters, which insert at the
  cursor, backspace, which deletes before the cursor, the left and right arrows, which move the
  cursor, the up and down arrows, which walk a history list, and Enter, which finishes. Repaint
  the line after each edit,
  and restore the saved terminal settings before returning. In non-interactive mode, keep reading
  a plain line with `getline`.
hints:
  - "For raw mode, clear `ICANON | ECHO | ISIG` in `c_lflag`, save the original, and restore it with `tcsetattr` before returning."
  - "An arrow key is `ESC`, byte 27, then `[` then a letter, so read the two following bytes and branch on the letter."
  - "Keep a static history array. Append each finished line, and the up arrow loads an older entry into the buffer."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/line.sh
  prepare_line
checks:
  - name: the up arrow recalls the previous command and runs it again
    run: |
      test "$(cy-tty /home/learner/lab/project-shell/shell "$(printf 'echo hey\nEnter\nUp\nEnter\nexit\nEnter\n')" | grep -cE '^hey$')" = 2 && echo yes || echo no
    expect: yes
  - name: the left arrow moves the cursor so a character inserts in the middle
    run: |
      test "$(cy-tty /home/learner/lab/project-shell/shell "$(printf 'echo AC\nLeft\nB\nEnter\nexit\nEnter\n')" | grep -cE '^ABC$')" = 1 && echo yes || echo no
    expect: yes
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > line.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <unistd.h>
  #include <termios.h>
  #include "shell.h"

  static char *history[256];
  static int   hist_len = 0;

  static void history_add(const char *line) {
      if (!*line) return;
      if (hist_len > 0 && strcmp(history[hist_len - 1], line) == 0) return;
      if (hist_len < 256) history[hist_len++] = strdup(line);
  }

  static void out(const char *s) { (void)!write(STDOUT_FILENO, s, strlen(s)); }

  static void redraw(const char *prompt, const char *buf, size_t len, size_t cur) {
      char seq[32];
      out("\r");
      out(prompt);
      (void)!write(STDOUT_FILENO, buf, len);
      out("\x1b[K");
      out("\r");
      size_t col = strlen(prompt) + cur;
      snprintf(seq, sizeof seq, "\x1b[%zuC", col);
      if (col) out(seq);
  }

  static char *read_cooked(void) {
      char *line = nullptr;
      size_t cap = 0;
      ssize_t r = getline(&line, &cap, stdin);
      if (r < 0) { free(line); return nullptr; }
      if (r > 0 && line[r - 1] == '\n') line[r - 1] = '\0';
      return line;
  }

  char *read_line(shell *sh, const char *prompt) {
      if (!sh->interactive) return read_cooked();

      struct termios orig, raw;
      tcgetattr(STDIN_FILENO, &orig);
      raw = orig;
      raw.c_lflag &= (unsigned)~(ICANON | ECHO | ISIG);
      raw.c_iflag &= (unsigned)~(IXON | ICRNL);
      raw.c_cc[VMIN] = 1;
      raw.c_cc[VTIME] = 0;
      tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);

      char buf[4096];
      size_t len = 0, cur = 0;
      int hpos = hist_len;
      buf[0] = '\0';
      out(prompt);

      for (;;) {
          char c;
          if (read(STDIN_FILENO, &c, 1) <= 0) {
              if (len == 0) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig); out("\r\n"); return nullptr; }
              break;
          }
          if (c == '\r' || c == '\n') { out("\r\n"); break; }
          if (c == 4) {
              if (len == 0) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig); out("\r\n"); return nullptr; }
              continue;
          }
          if (c == 3) { out("^C\r\n"); len = cur = 0; buf[0] = '\0'; out(prompt); continue; }
          if (c == 127 || c == 8) {
              if (cur > 0) {
                  memmove(buf + cur - 1, buf + cur, len - cur);
                  cur--; len--; buf[len] = '\0';
                  redraw(prompt, buf, len, cur);
              }
              continue;
          }
          if (c == 27) {
              char seq[2];
              if (read(STDIN_FILENO, &seq[0], 1) <= 0) continue;
              if (read(STDIN_FILENO, &seq[1], 1) <= 0) continue;
              if (seq[0] != '[') continue;
              if (seq[1] == 'C') { if (cur < len) cur++; }
              else if (seq[1] == 'D') { if (cur > 0) cur--; }
              else if (seq[1] == 'A' || seq[1] == 'B') {
                  if (seq[1] == 'A' && hpos > 0) hpos--;
                  else if (seq[1] == 'B' && hpos < hist_len) hpos++;
                  else continue;
                  if (hpos == hist_len) { len = cur = 0; buf[0] = '\0'; }
                  else { strcpy(buf, history[hpos]); len = cur = strlen(buf); }
              }
              redraw(prompt, buf, len, cur);
              continue;
          }
          if ((unsigned char)c >= 32 && len + 1 < sizeof buf) {
              memmove(buf + cur + 1, buf + cur, len - cur);
              buf[cur++] = c; len++; buf[len] = '\0';
              redraw(prompt, buf, len, cur);
          }
      }

      tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig);
      buf[len] = '\0';
      history_add(buf);
      return strdup(buf);
  }
  C
  cy-build .
```

````mistakes
The classic raw-mode bug is leaving the terminal in raw mode on the way out. `rawleak.c` enters
raw mode and exits without restoring the saved settings:

```c
#include <stdio.h>
#include <termios.h>
#include <unistd.h>

int main(void) {
    struct termios t;
    tcgetattr(STDIN_FILENO, &t);
    t.c_lflag &= ~(ICANON | ECHO);
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &t);   /* enter raw mode, never restore */
    printf("in raw mode now\n");
    return 0;
}
```

Run it from the sandbox's zsh and you may never notice. zsh saves the terminal settings it likes
and puts them back before every prompt, so after `./rawleak` exits, `stty -a` reports `echo`
on again. A shell without a line editor gives the terminal back exactly as the program left it.
Start `dash`, the plain `sh`, with the prompt set to `$ `, and run the program there:

```console
$ ./rawleak
in raw mode now
$ -echo
$ visible
$ $ echo back
back
```

After `./rawleak`, three commands were typed, and the screen shows only their output. The first
was `stty -a | grep -o -- "-*echo "`, which printed `-echo`, the terminal's echo still off. The
second was `echo visible`, whose output appeared without the command itself. The third was
`stty sane`, which restores normal terminal settings, so the prompt after it shows `echo back`
as you type it. Every program run from that broken terminal inherits the same raw mode. The
editor avoids this by saving the original settings and calling `tcsetattr` to restore them on
every path out, including end of input, so the terminal is always handed back the way it was
found.
````
