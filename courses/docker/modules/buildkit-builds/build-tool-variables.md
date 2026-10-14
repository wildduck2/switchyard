---
id: build-tool-variables
title: Configuring Buildx with environment variables
summary: "Twenty-three `BUILDKIT_*` and `BUILDX_*` environment variables change how `docker build` and `docker buildx bake` behave. Each is tried here with a real build: the progress display and its colors, how many log lines the TTY shows, which builder is used and where its state lives, the Git labels and provenance, the metadata file, loading and attestations, and how Bake finds files and signs in to Git. Where the docs and the tools disagree, the source shows why."
minutes: 40
objectives:
  - Choose the progress output with `BUILDKIT_PROGRESS`, and know where it behaves differently from `--progress`
  - Recolor or remove the colors of the TTY display, and predict how many log lines it shows
  - Cap a step's log with `BUILDKIT_STEP_LOG_MAX_SIZE` on the daemon, and tell a daemon variable from the client ones around it
  - Pick the builder with `BUILDX_BUILDER` and `BUILDKIT_HOST`, and move Buildx's state with `BUILDX_CONFIG`
  - Add Git labels and dirty markers, and control the provenance and warnings in the metadata file
  - Turn off default loading, default attestations and OCI artifact attestations, and see the difference in a registry
  - Load Bake files from the environment and sign in to remote Bake files over HTTP and SSH
sources:
  - title: "Build variables: build tool configuration variables"
    url: https://docs.docker.com/build/building/variables/#build-tool-configuration-variables
  - title: "docker buildx build: --progress"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#progress
  - title: "docker buildx build: --metadata-file"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#metadata-file
  - title: Remote driver
    url: https://docs.docker.com/build/builders/drivers/remote/
  - title: Remote Bake file definition
    url: https://docs.docker.com/build/bake/remote-definition/
resources:
  - title: "BuildKit: util/progress/progressui/colors.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/util/progress/progressui/colors.go
    kind: reference
    note: "The color names `BUILDKIT_COLORS` accepts, and the warnings it prints for anything else."
  - title: "Buildx: build/git.go"
    url: https://github.com/docker/buildx/blob/master/build/git.go
    kind: reference
    note: "How `BUILDX_GIT_LABELS`, `BUILDX_GIT_INFO` and `BUILDX_GIT_CHECK_DIRTY` are read."
  - title: "Go: strconv.ParseBool"
    url: https://pkg.go.dev/strconv#ParseBool
    kind: reference
    note: "The exact list of words every Boolean variable here accepts."
  - title: "BuildKit: source/git/source.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/source/git/source.go
    kind: reference
    note: "How a Git token becomes the `Authorization` header."
  - title: NO_COLOR
    url: https://no-color.org/
    kind: article
    note: "The convention BuildKit follows: any non-empty `NO_COLOR` turns colors off."
---

The Build arguments lesson of this module covered `ARG` and the `BUILDKIT_*` build arguments you pass with `--build-arg`. This lesson covers a different set of names: **environment variables** that change how Buildx itself behaves.

> These variables aren't used to configure the build container; they aren't available inside the build and they have no relation to the `ENV` instruction. They're used to configure the Buildx client, or the BuildKit daemon. (from the docs)

Everything below ran on Docker Engine 29.8.1 with Buildx v0.37.1 and the embedded BuildKit v0.33.0, on an arm64 machine. Lines cut from the output are marked `…`.

## Setting them

A variable written before a command applies to that command only. `export` sets it for every later command in the shell:

```console runnable
$ BUILDKIT_PROGRESS=plain docker build .
$ export BUILDKIT_PROGRESS=plain
$ docker build .
```

In CI you set them in the job's environment. They are read once, when `docker build`, `docker buildx build` or `docker buildx bake` starts.

```diagram build-tool-variables
The Buildx client reads every variable. None of them reach a RUN step.
```

The docs list them in one table. Here they are grouped by what they change:

| Group | Variables |
| --- | --- |
| The progress display | `BUILDKIT_PROGRESS`, `BUILDKIT_COLORS` (and `NO_COLOR`), `BUILDKIT_TTY_LOG_LINES` |
| Which builder | `BUILDX_BUILDER`, `BUILDKIT_HOST`, `BUILDX_CONFIG` |
| Experiments and profiling | `BUILDX_EXPERIMENTAL`, `BUILDX_CPU_PROFILE`, `BUILDX_MEM_PROFILE` |
| The result | `BUILDX_NO_DEFAULT_LOAD`, `BUILDX_NO_DEFAULT_ATTESTATIONS`, `BUILDX_NO_DEFAULT_OCI_ARTIFACT` |
| Git information | `BUILDX_GIT_LABELS`, `BUILDX_GIT_INFO`, `BUILDX_GIT_CHECK_DIRTY` |
| The metadata file | `BUILDX_METADATA_PROVENANCE`, `BUILDX_METADATA_WARNINGS` |
| Bake | `BUILDX_BAKE_FILE`, `BUILDX_BAKE_FILE_SEPARATOR`, `BUILDX_BAKE_GIT_AUTH_TOKEN`, `BUILDX_BAKE_GIT_AUTH_HEADER`, `BUILDX_BAKE_GIT_SSH` |
| Source policy | `EXPERIMENTAL_BUILDKIT_SOURCE_POLICY` |

`EXPERIMENTAL_BUILDKIT_SOURCE_POLICY` pins and blocks the images and files a build may use. It belongs with pinned dependencies, so the Reproducible builds lesson of this module covers it.

### Boolean values

Many of these variables are Booleans:

> You can express Boolean values for environment variables in different ways. For example, `true`, `1`, and `T` all evaluate to true. Evaluation is done using the `strconv.ParseBool` function in the Go standard library. (from the docs)

`ParseBool` "accepts 1, t, T, TRUE, true, True, 0, f, F, FALSE, false, False. Any other value returns an error" (from the Go docs). Buildx does not report that error. It ignores the variable, so the default applies. Here is `BUILDX_NO_DEFAULT_LOAD`, which stops a build from loading its image into the image store, set to eight values:

```console runnable
$ for v in 1 T true TRUE yes on 0 F; do BUILDX_NO_DEFAULT_LOAD=$v docker buildx build -q -t bool:$v . >/dev/null 2>&1; printf "%s: " "$v"; docker image inspect bool:$v >/dev/null 2>&1 && echo loaded || echo "not loaded"; done
1: not loaded
T: not loaded
true: not loaded
TRUE: not loaded
yes: loaded
on: loaded
0: loaded
F: loaded
```

`yes` and `on` look true, but `ParseBool` rejects them. The variable is ignored and the image is loaded, as if it were unset. Use `1` or `true`.

## The progress display

The first builds use this Dockerfile, written to `~/lab/bt/env/Dockerfile`:

```dockerfile
FROM alpine:3.22
RUN echo step one
RUN echo step two
```

### BUILDKIT_PROGRESS

"Sets the type of the BuildKit progress output" (from the docs), like the `--progress` flag. The docs list six values:

- `auto` (the default) uses `tty` in an interactive terminal and `plain` otherwise.
- `plain` prints each step as lines of text.
- `tty` redraws the progress in place.
- `quiet` "suppresses progress output, only shows errors and final image ID" (from the docs).
- `none` gives "no progress output, only shows errors" (from the docs).
- `rawjson` prints the progress as JSON, one object per line.

That list is right for the flag. For the variable, two values behave differently. Each command below is followed by `echo "exit=$?"`, which prints its exit status:

```console runnable
$ BUILDKIT_PROGRESS=quiet docker build --no-cache -t quiet:1 .; echo "exit=$?"
exit=0
$ docker build --progress=quiet --no-cache -t quiet:2 .; echo "exit=$?"
sha256:77452683ea21547f79a0c0691eba934207b43b9856b664400698a515653226c1
exit=0
$ docker build -q --no-cache -t quiet:3 .; echo "exit=$?"
sha256:0d2b5e28b02b81bcd92ea75d5b2a87f8020ccaa44f063e508be533b1504c934b
exit=0
$ docker build --progress=none --no-cache -t quiet:4 .; echo "exit=$?"
exit=0
$ BUILDKIT_PROGRESS=none docker build --no-cache .; echo "exit=$?"
ERROR: invalid progress mode none
exit=1
```

Line by line:

- `BUILDKIT_PROGRESS=quiet` printed **nothing**, not even the image ID. The build worked (exit 0).
- `--progress=quiet` and `-q` print the image ID at the end. The two IDs differ because each `--no-cache` build writes a new creation time into the image config.
- `--progress=none` printed nothing, as the docs say.
- `BUILDKIT_PROGRESS=none` is an error.

The source explains both. Buildx's build command handles the flag itself before BuildKit sees it (from the source):

```go
if progressMode == "quiet" {
	o.quiet = true
}
if progressMode == "none" { // in buildx "quiet" means printing image ID in the end
	progressMode = "quiet"
}
```

So `--progress=quiet` turns on `-q`, which prints the ID, and `--progress=none` becomes BuildKit's own `quiet` display, which discards everything. The variable skips that step. It goes straight to BuildKit's display, and only when the flag was left at `auto` (from the source):

```go
if v := os.Getenv("BUILDKIT_PROGRESS"); v != "" && mode == progressui.AutoMode {
	mode = progressui.DisplayMode(v)
}
```

BuildKit's display knows `auto`, `tty`, `plain`, `rawjson` and `quiet`. Its `quiet` discards the output, and any other name falls to `errors.Errorf("invalid progress mode %s", mode)` (from the source). There is no `none` there.

So a script that needs only the image ID should use `-q`. Setting the variable to `quiet` gives it nothing to read.

`-q` cannot be combined with any other progress mode:

```console runnable
$ docker build -q --progress=plain .
ERROR: progress=plain and quiet cannot be used together
```

`tty` needs a terminal. Into a pipe it fails, while the default `auto` falls back to `plain`:

```console runnable
$ docker build --progress=tty --no-cache . 2>&1 | cat
ERROR: failed to get console: provided file is not a console
$ docker build --no-cache . 2>&1 | head -3
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
```

Because the variable applies only when the flag is `auto`, **a flag always beats the variable**. Here the variable says `quiet` and the flag says `plain`, and the output is plain:

```console runnable
$ BUILDKIT_PROGRESS=quiet docker build --no-cache --progress=plain . 2>&1 | head -3
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
```

The help lists the values the flag takes. The `grep -A1` below cuts the list after its first line:

```console runnable
$ docker buildx build --help | grep -A1 -e '--progress'
      --progress string               Set type of progress output
                                      ("auto", "none",  "plain", "quiet",
```

`rawjson` prints one JSON object per line: `vertexes` describe steps, `statuses` report transfers, and `logs` carry a step's output:

```console runnable
$ BUILDKIT_PROGRESS=rawjson docker build --no-cache . 2>&1 | head -3 | cut -c1-240
{"vertexes":[{"digest":"sha256:022fc64682af4a24b1f80d9d22aa070aac9b8f7f0a6cf010f46c787c2e58c15d","name":"[internal] load build definition from Dockerfile"}]}
{"vertexes":[{"digest":"sha256:022fc64682af4a24b1f80d9d22aa070aac9b8f7f0a6cf010f46c787c2e58c15d","name":"[internal] load build definition from Dockerfile","started":"2026-09-29T15:56:49.351994177Z","completed":"2026-09-29T15:56:49.352012302
{"statuses":[{"id":"transferring dockerfile:","vertex":"sha256:022fc64682af4a24b1f80d9d22aa070aac9b8f7f0a6cf010f46c787c2e58c15d","name":"transferring","current":0,"timestamp":"2026-09-29T15:56:49.352667885Z","started":"2026-09-29T15:56:49.3
$ BUILDKIT_PROGRESS=rawjson docker build --no-cache . 2>&1 | grep -m2 '"logs"'
{"logs":[{"vertex":"sha256:c86def77d960ab094bbfaad3c6710e846964762084beed407d416995508eba74","stream":1,"data":"c3RlcCBvbmUK","timestamp":"2026-09-29T15:56:49.931922677Z"}]}
{"logs":[{"vertex":"sha256:06d3bd4159eb7273ecce91bce00d96c06f4c68d9ef3dc809bb065aa8637847fe","stream":1,"data":"c3RlcCB0d28K","timestamp":"2026-09-29T15:56:50.073981677Z"}]}
$ echo c3RlcCBvbmUK | base64 -d
step one
```

A vertex is one step, and its `digest` ties the lines together: the first line announces the step, the second adds when it `started` and `completed`. In a `logs` entry, `stream` 1 is standard output (2 would be standard error) and `data` is the output encoded in base64. `c3RlcCBvbmUK` decodes to `step one` and its newline.

### BUILDKIT_COLORS and NO_COLOR

The `tty` display colors each step. `BUILDKIT_COLORS` changes those colors. The docs' example:

```console
$ export BUILDKIT_COLORS="run=123,20,245:error=yellow:cancel=blue:warning=white"
```

The value is a list of `key=color` pairs separated by `:`. There are four keys, and they are all there are (from the source):

- `run`: a step that is running or done
- `cancel`: a step that was cancelled
- `error`: a step that failed
- `warning`: a step with a warning

The defaults are blue for `run` (cyan on Windows), yellow for `cancel` and `warning`, and red for `error` (from the source).

To see the colors, the build must think it writes to a terminal. `script -qec '…' /dev/null` runs a command in a pseudo-terminal and prints what it wrote, so `--progress=tty` works and the escape codes can be saved to a file. `< /dev/null` stops `script` from reading the keyboard. This Dockerfile, `Dockerfile.fail`, has a step that fails:

```dockerfile
FROM alpine:3.22
RUN echo about to fail; exit 3
```

`grep -a -o` then cuts out every color code, an escape character followed by `[…m`, and counts each kind. `cat -v` shows the escape character as `^[`:

```console runnable
$ script -qec 'docker build --progress=tty --no-cache -f Dockerfile.fail .' /dev/null < /dev/null > tty-default.txt
$ grep -a -o "$(printf '\033')\[[0-9;]*m" tty-default.txt | sort | uniq -c | cat -v
     15 ^[[0m
      1 ^[[31m
     14 ^[[34m
```

`34m` is blue, used for the steps each time the display redraws. `31m` is red, used once for the failed step. `0m` resets the color after each colored line.

Now with custom colors:

```console runnable
$ script -qec 'BUILDKIT_COLORS="error=yellow:cancel=blue:warning=white:run=123,20,245" docker build --progress=tty --no-cache -f Dockerfile.fail .' /dev/null < /dev/null > tty-colors.txt
$ grep -a -o "$(printf '\033')\[[0-9;]*m" tty-colors.txt | sort | uniq -c | cat -v
     23 ^[[0m
      2 ^[[33m
     21 ^[[38;5;93m
$ grep -a 'ERROR' tty-colors.txt | tail -2 | cat -v | cut -c1-110
^[[0m^[[33m => ERROR [2/2] RUN echo about to fail; exit 3                             0.1s^M
ERROR: failed to build: failed to solve: process "/bin/sh -c echo about to fail; exit 3" did not complete succ
```

- `33m` is yellow, now used for the failed step, as `error=yellow` asked.
- `38;5;93m` is color 93 of the terminal's 256-color palette. BuildKit turned `123,20,245` into it. Each channel is divided by 43, which gives a number from 0 to 5, and the 6×6×6 color cube starts at index 16: 16 + 36×(123/43) + 6×(20/43) + 245/43 = 16 + 36×2 + 6×0 + 5 = 93 (from the source: `RGB8Bit(16 + 36*(r/43) + 6*(g/43) + b/43)`). So the colors are approximate.
- `^M` is the carriage return the TTY display writes at the end of each line.

The docs say a color value "can be any valid RGB hex code". That is not what the code accepts. A color is one of the names in BuildKit's list (`default`, `black`, `blue`, `cyan`, `green`, `magenta`, `red`, `white`, `yellow`, and `light-` in front of any of the last eight), or **three decimal numbers from 0 to 255** separated by commas (from the source). A hex code is rejected:

```console runnable
$ script -qec 'BUILDKIT_COLORS="run=#7b14f5" docker build --progress=tty --no-cache -f Dockerfile.fail .' /dev/null < /dev/null > tty-hex.txt
$ sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' tty-hex.txt | tr '\r' '\n' | grep -a WARN | sort -u
WARN[0000] Unknown color value found in BUILDKIT_COLORS: run=#7b14f5  error="colors must be a name from the pre-defined list or a valid 3-part RGB value"
```

The `sed` removes the escape codes and `tr` turns carriage returns into newlines, so `grep` can find the warning. A wrong name or an unknown key gets a warning too, and the rest of the value still applies:

```console runnable
$ script -qec 'BUILDKIT_COLORS="run=purple:oops=red" docker build --progress=tty --no-cache -f Dockerfile.fail .' /dev/null < /dev/null > tty-bad.txt
$ grep -a -o "$(printf '\033')\[[0-9;]*m" tty-bad.txt | sort | uniq -c | cat -v
     25 ^[[0m
      1 ^[[31m
      3 ^[[33m
     21 ^[[34m
$ sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' tty-bad.txt | tr '\r' '\n' | grep -a WARN | sort -u
WARN[0000] Unknown color value found in BUILDKIT_COLORS: run=purple  error="colors must be a name from the pre-defined list or a valid 3-part RGB value"
WARN[0000] Unknown key found in BUILDKIT_COLORS (expected: run, cancel, error, or warning): oops 
```

`purple` is not in the list, so `run` stays blue (`34m`). `oops` is not a key, so it is ignored.

"Setting `NO_COLOR` to anything turns off colorized output" (from the docs). The code checks for a non-empty value and returns before any color is set (from the source). No color codes remain:

```console runnable
$ script -qec 'NO_COLOR=1 docker build --progress=tty --no-cache -f Dockerfile.fail .' /dev/null < /dev/null > tty-nocolor.txt
$ grep -a -c -e "$(printf '\033')\[3[0-9]m" -e "$(printf '\033')\[38;" tty-nocolor.txt
0
```

The `grep -c` counts the lines with a foreground color, `3` followed by a digit or `38;`. There are none.

### BUILDKIT_TTY_LOG_LINES

While a step runs, the `tty` display shows its last few lines of output under it, marked `=> => #`. The docs say you "can change how many log lines are visible for active steps in TTY mode by setting `BUILDKIT_TTY_LOG_LINES` to a number (default to `6`)", with the example `BUILDKIT_TTY_LOG_LINES=8`.

To test it, `Dockerfile.lines` runs a step that prints ten lines, one every 0.3 seconds:

```dockerfile
FROM alpine:3.22
RUN for i in 1 2 3 4 5 6 7 8 9 10; do echo line $i; sleep 0.3; done
```

The TTY display redraws its frame many times. Each frame starts by hiding the cursor with the escape code `ESC[?25l`. This small script splits the recording at that code, strips the other codes, and prints the step's line and its log lines from the last frame that had any:

```console runnable
$ cat lastframe.py
import re, sys
data = open(sys.argv[1], 'rb').read().decode('utf-8', 'replace')
last = None
for frame in re.split(r'\x1b\[\?25l', data):
    text = re.sub(r'\x1b\[[0-9;?]*[A-Za-z]', '', frame).replace('\r', '\n')
    lines = [l.rstrip() for l in text.split('\n') if l.startswith(' => [2/2]') or l.startswith(' => => #')]
    if any(l.startswith(' => => #') for l in lines):
        last = lines
print('\n'.join(last or []))
```

`stty rows 40 cols 100` gives the pseudo-terminal 40 rows, so the terminal has room for more lines:

```console runnable
$ script -qec 'stty rows 40 cols 100; BUILDKIT_TTY_LOG_LINES=3 docker build --progress=tty --no-cache -f Dockerfile.lines .' /dev/null < /dev/null > tty-3.txt
$ python3 lastframe.py tty-3.txt
 => [2/2] RUN for i in 1 2 3 4 5 6 7 8 9 10; do echo line $i; sleep 0.3; done                  3.1s
 => => # line 5
 => => # line 6
 => => # line 7
 => => # line 8
 => => # line 9
 => => # line 10
$ script -qec 'stty rows 40 cols 100; BUILDKIT_TTY_LOG_LINES=8 docker build --progress=tty --no-cache -f Dockerfile.lines .' /dev/null < /dev/null > tty-8.txt
$ python3 lastframe.py tty-8.txt
 => [2/2] RUN for i in 1 2 3 4 5 6 7 8 9 10; do echo line $i; sleep 0.3; done                  3.1s
 => => # line 5
 => => # line 6
 => => # line 7
 => => # line 8
 => => # line 9
 => => # line 10
$ script -qec 'stty rows 40 cols 100; docker build --progress=tty --no-cache -f Dockerfile.lines .' /dev/null < /dev/null > tty-default.txt
$ python3 lastframe.py tty-default.txt
 => [2/2] RUN for i in 1 2 3 4 5 6 7 8 9 10; do echo line $i; sleep 0.3; done                  3.1s
 => => # line 5
 => => # line 6
 => => # line 7
 => => # line 8
 => => # line 9
 => => # line 10
```

`3`, `8` and the default all show **six** lines. Larger values do change it, with a 30-line step (`Dockerfile.long`) and a 60-row terminal. The `sed` drops the step's timer:

```console runnable
$ cat Dockerfile.long
FROM alpine:3.22
RUN for i in $(seq 1 30); do echo line $i; sleep 0.2; done
$ script -qec 'stty rows 60 cols 100; BUILDKIT_TTY_LOG_LINES=14 docker build --progress=tty --no-cache -f Dockerfile.long .' /dev/null < /dev/null > tty-14.txt
$ python3 lastframe.py tty-14.txt | sed 's/ *[0-9.]*s$//'
 => [2/2] RUN for i in $(seq 1 30); do echo line $i; sleep 0.2; done
 => => # line 24
 => => # line 25
 => => # line 26
 => => # line 27
 => => # line 28
 => => # line 29
 => => # line 30
$ script -qec 'stty rows 60 cols 100; BUILDKIT_TTY_LOG_LINES=20 docker build --progress=tty --no-cache -f Dockerfile.long .' /dev/null < /dev/null > tty-20.txt
$ python3 lastframe.py tty-20.txt | sed 's/ *[0-9.]*s$//'
 => [2/2] RUN for i in $(seq 1 30); do echo line $i; sleep 0.2; done
 => => # line 18
 => => # line 19
 => => # line 20
 => => # line 21
 => => # line 22
 => => # line 23
 => => # line 24
 => => # line 25
 => => # line 26
 => => # line 27
 => => # line 28
 => => # line 29
 => => # line 30
```

`14` shows seven lines and `20` shows thirteen: seven fewer than asked. The source shows why. BuildKit keeps each step's log in a small virtual terminal, `termHeight` rows tall, with `const termHeightMin = 6`. Each time a log line arrives, it resizes that terminal (from the source):

```go
termHeight = max(termHeightMin, min(termHeightInitial, v.term.Height-termHeightMin-1))
```

`v.term.Height` is the virtual terminal's own height, which is the value you set, not the height of your screen. So the log is written into max(6, N − 7) rows, and lines that scroll off are gone. For `N` = 3 or 8 that is 6, for 14 it is 7, for 20 it is 13. The display then draws what the virtual terminal holds. In practice, to see `N` lines, set `BUILDKIT_TTY_LOG_LINES` to `N + 7`. The value must be a whole number above 0 (from the source: `strconv.Atoi`, then `termHeightVal > 0`), and anything else is ignored.

```quiz
id: progress-env-quiet
question: "A script runs `BUILDKIT_PROGRESS=quiet docker build -t app .` and reads the image ID from its output. What does it read?"
options:
  - The image ID, as with `-q`
  - text: "Nothing: the variable goes straight to BuildKit's `quiet` display, which discards everything, and Buildx's ID printing is never turned on"
    correct: true
  - An error, because `quiet` is not a valid value for the variable
  - The plain progress output, because the variable is ignored
explain: "Only `--progress=quiet` or `-q` makes Buildx print the ID at the end. `BUILDKIT_PROGRESS=none` is the value that errors: `invalid progress mode none`."
```

```quiz
id: progress-flag-wins
question: "`BUILDKIT_PROGRESS=rawjson` is exported in CI, and the build script runs `docker build --progress=plain .`. What does the log show?"
options:
  - JSON, because the environment wins
  - text: "Plain text: the variable is used only when the flag is left at `auto`"
    correct: true
  - An error about two progress modes
  - Both, one after the other
explain: "Buildx reads `BUILDKIT_PROGRESS` only when `mode == progressui.AutoMode`. Remove the flag to let the variable decide."
```

```quiz
id: colors-rgb
question: "Which `BUILDKIT_COLORS` value colors running steps a shade of purple?"
options:
  - "`run=#7b14f5`"
  - "`run=purple`"
  - text: "`run=123,20,245`"
    correct: true
  - "`running=magenta`"
explain: "Colors are names from BuildKit's list or three decimal numbers from 0 to 255. `#7b14f5` and `purple` are rejected with a warning, and the key is `run`, not `running`."
```

```quiz
id: tty-lines
question: "With `BUILDKIT_TTY_LOG_LINES=8`, how many log lines did the TTY display show for a running step?"
options:
  - "8"
  - text: "6"
    correct: true
  - "3"
  - All of them
explain: "BuildKit resizes each step's log to max(6, N − 7) rows, where N is the value you set. 8 gives 6; you need 15 to see 8."
```

### BUILDKIT_STEP_LOG_MAX_SIZE

Both variables above change what the display shows. This one changes what the **daemon keeps**, and
it is the one variable in this lesson the client does not read at all. Setting it in front of
`docker build` does nothing - the same 400-line step, twice:

```console runnable
$ docker build --no-cache --progress=plain -t slog:a . 2>&1 | grep -c '^#5 '
402
$ BUILDKIT_STEP_LOG_MAX_SIZE=1024 docker build --no-cache --progress=plain -t slog:b . 2>&1 | grep -c '^#5 '
402
```

No clip, no warning, no sign the variable was read, because it belongs to BuildKit and not to
Buildx. To see it work it has to be in the environment of a **buildkitd**, which the `remote`
driver makes easy - one daemon with the cap, one without:

```console runnable
$ docker run -d --name bk1 --privileged -e BUILDKIT_STEP_LOG_MAX_SIZE=1024 \
    -p 127.0.0.1:1251:1251 moby/buildkit:buildx-stable-1 --addr tcp://0.0.0.0:1251
$ docker run -d --name bk2 --privileged \
    -p 127.0.0.1:1252:1252 moby/buildkit:buildx-stable-1 --addr tcp://0.0.0.0:1252
$ docker buildx create --name r1 --driver remote tcp://127.0.0.1:1251
$ docker buildx create --name r2 --driver remote tcp://127.0.0.1:1252
```

The capped daemon prints the step and then stops printing it:

```console runnable
$ docker buildx --builder r1 build --no-cache --progress=plain -t slog:c .
#5 [2/2] RUN for i in $(seq 1 400); do echo "line $i padded out to make this log big enough to clip"; done
#5 0.034 line 1 padded out to make this log big enough to clip
#5 0.034 line 2 padded out to make this log big enough to clip
...
#5 0.034 line 18 padded out to make this log big enough to clip
#5 0.034 line 19 padded out to make this log big eno
#5 0.034 [output clipped, log limit 1KiB reached]
#5 DONE 0.0s
```

Three things in that tail are worth naming:

- **The cut is mid-word.** Line 19 stops at `big eno`. The value is a **byte** budget for the
  step's log, not a line count, so it falls wherever 1,024 bytes fall - 18 whole lines and part of
  a nineteenth here.
- **The message reports the limit, in KiB.** `[output clipped, log limit 1KiB reached]`. Raised to
  20480 the same build says `[output clipped, log limit 20KiB reached]`, so the message is a
  reliable way to find out what a builder you did not configure is set to.
- **`DONE 0.0s`, not an error.** The step succeeded; only its log was dropped. A clipped build is a
  passing build.

The uncapped daemon, given the identical Dockerfile, prints all 400:

```console runnable
$ docker buildx --builder r2 build --no-cache --progress=plain -t slog:d . 2>&1 | grep -c '^#5 '
402
```

And this is not a display filter. The log is never stored, so it is missing from the build record
too, with the clip message sitting in it exactly as the build printed it:

```console runnable
$ docker buildx --builder r1 history logs ^0 | tail -2
#5 0.034 [output clipped, log limit 1KiB reached]
#5 DONE 0.0s
```

Which is the reason to care: a step whose log went past the limit cannot be read afterwards from
`history logs`, `history export` or Desktop's Builds view either. The default is generous enough
that it is only ever met by a genuinely chatty step - a test suite, a verbose compiler - and then
raising it on the daemon is the fix, not re-running the build with a flag.

## Which builder

### BUILDKIT_HOST

"You use the `BUILDKIT_HOST` to specify the address of a BuildKit daemon to use as a remote builder. This is the same as specifying the address as a positional argument to `docker buildx create`." (from the docs)

A `remote` builder is a BuildKit daemon that Buildx does not start or manage; it only connects to it. To have one, this run starts BuildKit in a container:

```console runnable
$ docker run -d --name remote-bk --privileged -p 127.0.0.1:1234:1234 moby/buildkit:buildx-stable-1 --addr tcp://0.0.0.0:1234 >/dev/null
```

- `moby/buildkit:buildx-stable-1` is the image Buildx itself uses for `docker-container` builders.
- `--privileged` lets `buildkitd` create the namespaces and mounts its build steps need.
- `--addr tcp://0.0.0.0:1234` is passed to `buildkitd`, which listens on TCP port 1234 inside the container.
- `-p 127.0.0.1:1234:1234` publishes that port on the loopback address only. This daemon has no TLS and no authentication, so anyone who reaches the port can run builds as root in it. The Remote driver page shows how to add TLS certificates.

Now the builder, with the address in the variable:

```console runnable
$ BUILDKIT_HOST=tcp://127.0.0.1:1234 docker buildx create --name=remote --driver=remote
remote
$ docker buildx inspect --bootstrap remote | grep -E '^(Name|Driver|Endpoint|Status|BuildKit version)'
Name:          remote
Driver:        remote
Name:             remote0
Endpoint:         tcp://127.0.0.1:1234
Status:           running
BuildKit version: v0.32.2
```

`create` prints the builder's name. `inspect --bootstrap` connects to it: the builder `remote` has one node, `remote0`, at the address from the variable. `BuildKit version: v0.32.2` is the daemon in the container, not the Engine's embedded v0.33.0. The number is the reading from the day this was captured: `buildx-stable-1` is a moving tag, and *Buildx, BuildKit, and builders* shows how to read what it holds now. What does not move is that the two BuildKits are unrelated, and the container's can be ahead of the Engine's.

"If you specify both the `BUILDKIT_HOST` environment variable and a positional argument, the argument takes priority" (from the docs). Here the variable points at port 9, where nothing listens, and the argument at the real daemon:

```console runnable
$ BUILDKIT_HOST=tcp://127.0.0.1:9 docker buildx create --name=remote2 --driver=remote tcp://127.0.0.1:1234
remote2
$ docker buildx inspect remote2 | grep Endpoint
Endpoint:         tcp://127.0.0.1:1234
```

With neither, `create` fails:

```console runnable
$ env -u BUILDKIT_HOST docker buildx create --name=remote3 --driver=remote
ERROR: no remote endpoint provided
```

`env -u NAME` runs the command with that variable removed. A build on the remote builder works, and ends with a warning:

```console runnable
$ docker buildx build --builder remote --no-cache . 2>&1 | tail -2
#6 DONE 0.0s
WARNING: No output specified with remote driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
$ docker buildx rm remote remote2
remote removed
remote2 removed
```

The warning means what it says: a remote BuildKit has no image store of its own that Docker reads, so the image exists only in its cache until you add `--push` or `--load`. `buildx rm` removes the builders, not the daemon; the container `remote-bk` is still running until you remove it.

### BUILDX_BUILDER

"Overrides the configured builder instance. Same as the `docker buildx --builder` CLI flag." (from the docs)

```console runnable
$ docker buildx create --name second --driver docker-container
second
$ BUILDX_BUILDER=second docker buildx inspect | head -3
Name:          second
Driver:        docker-container
Last Activity: 2026-09-29 15:57:21 +0000 UTC
$ BUILDX_BUILDER=second docker buildx inspect --builder default | head -2
Name:          default
Driver:        docker
```

`inspect` with no name shows the current builder, which the variable made `second`. The `--builder` flag beats the variable.

The variable does not change the saved default. `buildx ls` still marks `default` with `*`:

```console runnable
$ BUILDX_BUILDER=second docker buildx ls
NAME/NODE     DRIVER/ENDPOINT                   STATUS     BUILDKIT   PLATFORMS
second        docker-container                                        
 \_ second0    \_ unix:///var/run/docker.sock   inactive              
default*      docker                                                  
 \_ default    \_ default                       running    v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
$ BUILDX_BUILDER=second docker buildx build --no-cache . 2>&1 | grep -E "^#0|WARNING"
#0 building with "second" instance using docker-container driver
WARNING: No output specified with docker-container driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
```

`second0` is `inactive` because its BuildKit container has not been started yet. The build's first line, `#0 building with "second" instance`, is the quickest way to see which builder a build used. A `docker-container` builder, like a remote one, keeps the result in its cache unless you add `--load` or `--push`.

`docker buildx use second` changes the saved default for every later command; `BUILDX_BUILDER` changes it only for the commands that see the variable. That makes it the right tool for one CI job.

### BUILDX_CONFIG

`BUILDX_CONFIG` sets "the directory to use for build configuration, state, and logs" (from the docs). The lookup order is `$BUILDX_CONFIG`, then `$DOCKER_CONFIG/buildx`, then `~/.docker/buildx`.

The default directory holds this:

```console runnable
$ ls ~/.docker/buildx ~/.docker/buildx/instances
/home/learner/.docker/buildx:
activity
current
defaults
instances
refs

/home/learner/.docker/buildx/instances:
second
$ cat ~/.docker/buildx/instances/second | jq -c "{Name, Driver, Nodes: [.Nodes[] | {Name, Endpoint}]}"
{"Name":"second","Driver":"docker-container","Nodes":[{"Name":"second0","Endpoint":"unix:///var/run/docker.sock"}]}
```

- `instances` has one JSON file per builder you created, with its name, driver and nodes. The `default` builder is not there; it always exists.
- `current` records the builder `docker buildx use` selected.
- `defaults` records, for each Docker context, the builder `docker buildx use --default` made its default (from the source).
- `activity` has one file per builder with the time it was last used, the `Last Activity` that `inspect` shows.
- `refs` has one file per build, under `refs/<builder>/<node>/<ref>`, with the local paths of its context and Dockerfile (from the source). `docker buildx history` reads them to show where a build came from.

Point the variable at an empty directory and the builders you created disappear from view:

```console runnable
$ BUILDX_CONFIG=/home/learner/lab/bt/buildx-state docker buildx ls
NAME/NODE     DRIVER/ENDPOINT   STATUS    BUILDKIT   PLATFORMS
default*      docker                                 
 \_ default    \_ default       running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
$ ls /home/learner/lab/bt/buildx-state
activity
current
defaults
instances
$ DOCKER_CONFIG=/home/learner/lab/bt/dockercfg docker buildx ls >/dev/null; ls /home/learner/lab/bt/dockercfg /home/learner/lab/bt/dockercfg/buildx
/home/learner/lab/bt/dockercfg:
buildx

/home/learner/lab/bt/dockercfg/buildx:
activity
current
defaults
instances
$ docker buildx rm second
second removed
```

Buildx created its layout in the new directory. With `DOCKER_CONFIG` it used a `buildx` folder inside it. The builder `second` still exists in the old directory, and its container, if it had been started, would still exist in the Engine. A separate `BUILDX_CONFIG` per CI job keeps jobs from seeing or removing each other's builders.

```quiz
id: builder-config
question: "`DOCKER_CONFIG=/ci/docker` is set and `BUILDX_CONFIG` is not. Where does Buildx keep its builders?"
options:
  - "`~/.docker/buildx`"
  - text: "`/ci/docker/buildx`"
    correct: true
  - "`/ci/docker`"
  - "`/etc/buildx`"
explain: "The lookup order is `$BUILDX_CONFIG`, then `$DOCKER_CONFIG/buildx`, then `~/.docker/buildx`."
```

## Experiments and profiling

### BUILDX_EXPERIMENTAL

"Enables experimental build features" (from the docs). The difference shows in the help:

```console runnable
$ docker buildx --help > h0.txt; BUILDX_EXPERIMENTAL=1 docker buildx --help > h1.txt; diff h0.txt h1.txt
10a11
>   debug       Start debugger (EXPERIMENTAL)
30,31d30
< 
< Experimental commands and flags are hidden. Set BUILDX_EXPERIMENTAL=1 to show them.
$ docker buildx build --help > b0.txt; BUILDX_EXPERIMENTAL=1 docker buildx build --help > b1.txt; diff b0.txt b1.txt
```

A `>` line is only in the second file and a `<` line only in the first; `10a11` says line 11 of the second was added after line 10 of the first, `30,31d30` that lines 30 and 31 were deleted. With the variable, `docker buildx debug` appears and the hint at the bottom goes away. The flags of `docker buildx build` are the same both ways in this version: the empty `diff` prints nothing. The Inspecting and debugging builds lesson of this module uses the debugger.

### BUILDX_CPU_PROFILE and BUILDX_MEM_PROFILE

Each writes a Go `pprof` profile of the Buildx client to the path you give:

```console runnable
$ BUILDX_CPU_PROFILE=/home/learner/lab/bt/cpu.prof BUILDX_MEM_PROFILE=/home/learner/lab/bt/mem.prof docker buildx build -q --no-cache .
sha256:cb510b805a3fcb60c9940ff1b56f379943741908829f5206ba0b7370ff248163
$ ls -l /home/learner/lab/bt/*.prof | awk '{print $5, $9}'
245 /home/learner/lab/bt/cpu.prof
5129 /home/learner/lab/bt/mem.prof
$ od -An -tx1 -N2 /home/learner/lab/bt/cpu.prof
 1f 8b
$ gzip -dc /home/learner/lab/bt/mem.prof | wc -c
10204
```

`1f 8b` are the first two bytes of every gzip file: a `pprof` profile is a gzip-compressed protocol buffer, and the memory profile holds 10204 bytes once uncompressed. The Go toolchain's `go tool pprof` reads them. They profile the client, not the build:

> This property is only useful for when developing Buildx. The profiling data is not relevant for analyzing a build's performance. (from the docs)

The Inspecting and debugging builds lesson of this module shows where a build spends its time.

## The result

### BUILDX_NO_DEFAULT_LOAD

"When you build an image using the `docker` driver, the image is automatically loaded to the image store when the build finishes. Set `BUILDX_NO_DEFAULT_LOAD` to disable automatic loading" (from the docs):

```console runnable
$ BUILDX_NO_DEFAULT_LOAD=1 docker buildx build --no-cache -t noload:1 . 2>&1 | tail -4

#6 [3/3] RUN echo step two
#6 0.102 step two
#6 DONE 0.1s
$ docker image inspect --format ok noload:1

Error response from daemon: No such image: noload:1
```

The build ran, but its output ends after the last step: there is no `exporting to image` or `naming to docker.io/library/noload:1` step, and the image does not exist. `inspect` printed an empty line for the missing image, then the error. The steps are in the build cache, so the same build with `--load`, or without the variable, reuses them. This is useful in CI jobs that only test that a Dockerfile builds.

### BUILDX_NO_DEFAULT_ATTESTATIONS and BUILDX_NO_DEFAULT_OCI_ARTIFACT

"By default, BuildKit v0.11 and later adds provenance attestations to images you build. Set `BUILDX_NO_DEFAULT_ATTESTATIONS=1` to disable the default provenance attestations." (from the docs)

"Starting with BuildKit v0.32.0, BuildKit stores attestations as OCI artifacts when OCI media types are enabled. Set `BUILDX_NO_DEFAULT_OCI_ARTIFACT=1` to make Buildx set `oci-artifact=false`" (from the docs), unless you set `oci-artifact` on the exporter yourself.

To compare them, one image is pushed four ways to a local registry at `localhost:5000`. Three use a `docker-container` builder, created with `--driver-opt network=host` so that its container shares the machine's network and can reach `localhost:5000`. The fourth uses the default `docker` driver:

```console runnable
$ docker buildx create --name attest --driver docker-container --driver-opt network=host
attest
$ docker buildx build -q --builder attest -f build/Dockerfile -t localhost:5000/bt/att:default --push .
sha256:62ad95d4f3ecf477d216c612613fab1d1c9651f10ff361ea10329dd204a1abef
$ BUILDX_NO_DEFAULT_OCI_ARTIFACT=1 docker buildx build -q --builder attest -f build/Dockerfile -t localhost:5000/bt/att:legacy --push .
sha256:01b408c188ae8a1a4975a0fd715943b6bd3a244832cbe80da3a21d5a2947f364
$ BUILDX_NO_DEFAULT_ATTESTATIONS=1 docker buildx build -q --builder attest -f build/Dockerfile -t localhost:5000/bt/att:none --push .
sha256:7499a6791707a205e4cceba7457869328705cb3a21351449c328e9e82cceeb2a
$ docker buildx build -q -f build/Dockerfile -t localhost:5000/bt/att:engine --push .
sha256:d83215cc0579edefc836733510ca5aa8ba26289db89ac669a0d5e4a73585a919
```

`crane manifest` fetches what the registry stores under a tag. The `jq` filter prints its media type, and for an index the platform and the `vnd.docker.reference.type` annotation of each entry:

```console runnable
$ crane manifest --insecure localhost:5000/bt/att:default | jq -c '{mediaType, manifests: [.manifests[]? | {platform: (.platform.os + "/" + .platform.architecture), type: .annotations."vnd.docker.reference.type"}]}'
{"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[{"platform":"linux/arm64","type":null},{"platform":"unknown/unknown","type":"attestation-manifest"}]}
$ crane manifest --insecure localhost:5000/bt/att:legacy | jq -c '{mediaType, manifests: [.manifests[]? | {platform: (.platform.os + "/" + .platform.architecture), type: .annotations."vnd.docker.reference.type"}]}'
{"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[{"platform":"linux/arm64","type":null},{"platform":"unknown/unknown","type":"attestation-manifest"}]}
$ crane manifest --insecure localhost:5000/bt/att:none | jq -c '{mediaType, manifests: [.manifests[]? | {platform: (.platform.os + "/" + .platform.architecture), type: .annotations."vnd.docker.reference.type"}]}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","manifests":[]}
$ crane manifest --insecure localhost:5000/bt/att:engine | jq -c '{mediaType, manifests: [.manifests[]? | {platform: (.platform.os + "/" + .platform.architecture), type: .annotations."vnd.docker.reference.type"}]}'
{"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[{"platform":"linux/arm64","type":null},{"platform":"unknown/unknown","type":"attestation-manifest"}]}
```

- `default`, `legacy` and `engine` are each an **index** with two entries: the `linux/arm64` image and an `attestation-manifest` with the platform `unknown/unknown`, so that no one pulls it by mistake. The `docker` driver attaches the attestation too, because this Engine uses the containerd image store.
- `none` is a plain image **manifest**, with no index and no attestation.

The index entry says which image the attestation describes:

```console runnable
$ crane manifest --insecure localhost:5000/bt/att:default | jq -c '[.manifests[] | {digest: .digest[0:19], platform: .platform.architecture, annotations}]'
[{"digest":"sha256:60fb490cb84d","platform":"arm64","annotations":null},{"digest":"sha256:cef02a4a829a","platform":"unknown","annotations":{"vnd.docker.reference.digest":"sha256:60fb490cb84d87eb26202c747876a98e8254beaa01fd300cca2657a59379f771","vnd.docker.reference.type":"attestation-manifest"}}]
```

`vnd.docker.reference.digest` names `sha256:60fb490cb84d…`, the arm64 image in the same index.

The difference between `default` and `legacy` is inside the attestation manifest itself:

```console runnable
$ a=$(crane manifest --insecure localhost:5000/bt/att:default | jq -r '.manifests[] | select(.annotations."vnd.docker.reference.type" == "attestation-manifest") | .digest'); crane manifest --insecure localhost:5000/bt/att@$a | jq -c '{artifactType, config: .config.mediaType, layers: [.layers[].mediaType], subject: .subject.digest}'
{"artifactType":"application/vnd.docker.attestation.manifest.v1+json","config":"application/vnd.oci.empty.v1+json","layers":["application/vnd.in-toto+json"],"subject":"sha256:60fb490cb84d87eb26202c747876a98e8254beaa01fd300cca2657a59379f771"}
$ a=$(crane manifest --insecure localhost:5000/bt/att:legacy | jq -r '.manifests[] | select(.annotations."vnd.docker.reference.type" == "attestation-manifest") | .digest'); crane manifest --insecure localhost:5000/bt/att@$a | jq -c '{artifactType, config: .config.mediaType, layers: [.layers[].mediaType], subject: .subject.digest}'
{"artifactType":null,"config":"application/vnd.oci.image.config.v1+json","layers":["application/vnd.in-toto+json"],"subject":null}
```

The first command stores the attestation manifest's digest in `a`, then fetches that manifest by digest. Both hold the same kind of layer, an in-toto statement (`application/vnd.in-toto+json`). They differ in how they say what they are:

| Field | `default` (OCI artifact) | `legacy` (`BUILDX_NO_DEFAULT_OCI_ARTIFACT=1`) |
| --- | --- | --- |
| `artifactType` | `application/vnd.docker.attestation.manifest.v1+json` | none |
| `config.mediaType` | `application/vnd.oci.empty.v1+json`, an empty config | `application/vnd.oci.image.config.v1+json`, an image config |
| `subject` | `sha256:60fb490c…`, the image it describes | none |

The artifact form follows the OCI 1.1 way of attaching one thing to another: a registry that supports the referrers API can list everything whose `subject` is an image. The legacy form looks like an image with no runnable content, and only the index annotation links it to the image. Set `BUILDX_NO_DEFAULT_OCI_ARTIFACT=1` when a registry or tool you use cannot handle the artifact form. The Provenance attestations lesson of [[supply-chain-security]] reads what the attestation says.

```console runnable
$ docker buildx rm attest
attest removed
```

```quiz
id: oci-artifact
question: "What does `BUILDX_NO_DEFAULT_OCI_ARTIFACT=1` change in the pushed image?"
options:
  - It removes the attestation
  - It removes the index and pushes a plain manifest
  - text: "The attestation manifest has no `artifactType` or `subject`, and an image config instead of an empty one; the index is the same"
    correct: true
  - It stores the attestation in a separate tag
explain: "`BUILDX_NO_DEFAULT_ATTESTATIONS=1` is the one that removes the attestation, which leaves a plain image manifest."
```

```quiz
id: no-load-yes
question: "A CI job sets `BUILDX_NO_DEFAULT_LOAD=yes` and still finds the image in the image store. Why?"
options:
  - The variable only works with the `docker-container` driver
  - text: "`strconv.ParseBool` does not accept `yes`, so the variable is ignored and the default, loading, applies"
    correct: true
  - The image was loaded by an earlier build
  - "`yes` means load"
explain: "Accepted values are `1`, `t`, `T`, `TRUE`, `true`, `True` and their false forms. Use `1` or `true`."
```

## Git information

When the build context is inside a Git repository, Buildx reads the commit and the remote. These captures use a repository at `~/lab/bt/report` with one commit, a remote, and the Dockerfile in `build/`:

```console runnable
$ git log --oneline; git remote -v | head -1
02bf249 first
origin	https://github.com/acme-corp/report.git (fetch)
```

`build/Dockerfile` holds:

```dockerfile
FROM alpine:3.22
COPY build/Dockerfile /
```

### BUILDX_GIT_LABELS

It "adds provenance labels, based on Git information, to images that you build" (from the docs):

```console runnable
$ BUILDX_GIT_LABELS=1 docker buildx build -q -f build/Dockerfile -t report:one .
sha256:124d175b00f945a3902ba7fff00b15e5eb195c97ea2a602755c48848500950f0
$ docker image inspect report:one --format '{{json .Config.Labels}}' | jq .
{
  "com.docker.image.source.entrypoint": "build/Dockerfile",
  "org.opencontainers.image.revision": "02bf249393cfd21059746f5f6c3f43937394ff82",
  "org.opencontainers.image.source": "https://github.com/acme-corp/report.git"
}
```

- `com.docker.image.source.entrypoint` is the Dockerfile's path from the repository's root.
- `org.opencontainers.image.revision` is the full commit hash.
- `org.opencontainers.image.source` is the `origin` remote's URL.

The docs say `1` adds only the entrypoint and revision labels and `full` adds all three. In Buildx v0.37.1 they are the same:

```console runnable
$ BUILDX_GIT_LABELS=full docker buildx build -q -f build/Dockerfile -t report:full .
sha256:a30ced80f04c5546d4fbb2a43992eddf0eaab4fdb994543b42f787bb3e8644ac
$ docker image inspect report:full --format '{{json .Config.Labels}}' | jq -c .
{"com.docker.image.source.entrypoint":"build/Dockerfile","org.opencontainers.image.revision":"02bf249393cfd21059746f5f6c3f43937394ff82","org.opencontainers.image.source":"https://github.com/acme-corp/report.git"}
$ docker buildx build -q -f build/Dockerfile -t report:none .
sha256:12d2298d03c3da98ec9fa8224378692a1b71d9731584948b9ffbb41345f9ca0d
$ docker image inspect report:none --format '{{json .Config.Labels}}'
null
```

The source reads the variable like this (from the source):

```go
if v == "full" { // backward compatibility with old "full" mode
	setGitLabels = true
} else if v, err := strconv.ParseBool(v); err == nil {
	setGitLabels = v
}
```

`full` is kept for old scripts and means the same as true. Without the variable there are no labels at all: `null`.

### BUILDX_GIT_CHECK_DIRTY

The docs say that "if the repository is in a dirty state, the `revision` gets a `-dirty` suffix". A dirty repository has uncommitted changes. That suffix needs a second variable:

```console runnable
$ echo "# note" >> build/Dockerfile && git status --short
 M build/Dockerfile
$ BUILDX_GIT_LABELS=1 docker buildx build -q -f build/Dockerfile -t report:dirty .
sha256:2fcb77d45742c9f1bdec612f1d4483fe834d6b83027e803508d83e7b46021999
$ docker image inspect report:dirty --format '{{index .Config.Labels "org.opencontainers.image.revision"}}'
02bf249393cfd21059746f5f6c3f43937394ff82
$ BUILDX_GIT_LABELS=1 BUILDX_GIT_CHECK_DIRTY=1 docker buildx build -q -f build/Dockerfile -t report:dirty2 .
sha256:79375fd402b690178fce64bee5a629bce3a4ca562b3ede9fa1cd372c35cd40d5
$ docker image inspect report:dirty2 --format '{{index .Config.Labels "org.opencontainers.image.revision"}}'
02bf249393cfd21059746f5f6c3f43937394ff82-dirty
$ git checkout -q -- build/Dockerfile && git status --short
```

`git status --short` marks the changed file with `M`. Without `BUILDX_GIT_CHECK_DIRTY` the label claims commit `02bf249…`, although the image was built from a file that commit does not contain. With it, the revision ends in `-dirty` (from the source: `if checkDirty && gitc.IsDirty(ctx) { sha += "-dirty" }`). The same suffix goes into the provenance. `git checkout -- build/Dockerfile` puts the file back.

### BUILDX_GIT_INFO

Buildx also records the Git information in the build's **provenance**, whether or not you add labels. `BUILDX_GIT_INFO=0` "removes source control information from provenance attestations" (from the docs). The metadata file shows it, so it comes next.

## The metadata file

`--metadata-file` writes a JSON file about the build when it finishes:

```console runnable
$ docker buildx build -q -f build/Dockerfile --metadata-file ../meta/min.json . >/dev/null
$ jq -c 'keys' ../meta/min.json
["buildx.build.provenance","buildx.build.ref","containerimage.descriptor","containerimage.digest","image.name"]
```

- `containerimage.digest` and `containerimage.descriptor` identify the image the build produced, and `image.name` its name.
- `buildx.build.ref` names the build record, in the form `builder/node/ref`, that `docker buildx history` finds.
- `buildx.build.provenance` is a copy of the build's provenance.

```console runnable
$ jq -r '."buildx.build.ref"' ../meta/min.json
default/default/6ucgwnwyu7p1jg5f1e509jhih
```

The build ran on the builder `default`, on its node `default`, and its record's ID is `6ucgwnwyu7p1jg5f1e509jhih`.

### BUILDX_METADATA_PROVENANCE

"By default, Buildx includes minimal provenance information in the metadata file" (from the docs). This is the whole of it:

```console runnable
$ jq '."buildx.build.provenance"' ../meta/min.json
{
  "builder": {
    "id": ""
  },
  "buildType": "https://mobyproject.org/buildkit@v1",
  "materials": [
    {
      "uri": "pkg:docker/alpine@3.22?platform=linux%2Farm64",
      "digest": {
        "sha256": "5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"
      }
    }
  ],
  "invocation": {
    "configSource": {
      "entryPoint": "Dockerfile"
    },
    "parameters": {
      "frontend": "dockerfile.v0",
      "locals": [
        {
          "name": "context"
        },
        {
          "name": "dockerfile"
        }
      ],
      "root": {
        "configSource": {
          "path": "Dockerfile"
        },
        "request": {
          "args": {
            "vcs:localdir:context": ".",
            "vcs:localdir:dockerfile": "build",
            "vcs:revision": "02bf249393cfd21059746f5f6c3f43937394ff82",
            "vcs:source": "https://github.com/acme-corp/report.git"
          }
        }
      },
      "compatibilityVersion": 30
    },
    "environment": {
      "dockerfileVersion": "1.27.0",
      "platform": "linux/arm64"
    }
  }
}
```

- `buildType` says BuildKit made this provenance. `builder.id` is empty because no build URL was set.
- `materials` lists every input fetched from outside, each with its digest: here `alpine:3.22` for `linux/arm64`, as a package URL (`pkg:docker/…`).
- `invocation.parameters` is the request: the `dockerfile.v0` frontend, and two local folders, `context` and `dockerfile`, sent from the client.
- `root.request.args` holds the Git information: `vcs:source` and `vcs:revision`, and where the two folders are inside the repository. `vcs:localdir:dockerfile` is `build`, the folder of `-f build/Dockerfile`.
- `compatibilityVersion` 30 and `dockerfileVersion` 1.27.0 identify the Dockerfile frontend that ran, and `environment.platform` where it ran.

`max` "sets full provenance" and `disabled`, `false` or `0` "does not set any provenance" (from the docs):

```console runnable
$ BUILDX_METADATA_PROVENANCE=max docker buildx build -q -f build/Dockerfile --metadata-file ../meta/max.json . >/dev/null
$ jq -c '."buildx.build.provenance" | keys' ../meta/max.json
["buildConfig","buildType","builder","invocation","materials","metadata"]
$ jq -c '."buildx.build.provenance".metadata."https://mobyproject.org/buildkit@v1#metadata".vcs' ../meta/max.json
{"localdir:context":".","localdir:dockerfile":"build","revision":"02bf249393cfd21059746f5f6c3f43937394ff82","source":"https://github.com/acme-corp/report.git"}
$ BUILDX_METADATA_PROVENANCE=disabled docker buildx build -q -f build/Dockerfile --metadata-file ../meta/off.json . >/dev/null
$ jq -c 'keys' ../meta/off.json
["buildx.build.ref","containerimage.descriptor","containerimage.digest","image.name"]
```

`max` adds `buildConfig`, the build steps themselves, and `metadata`, which holds the same Git information under `vcs`. `disabled` drops the `buildx.build.provenance` key.

Now `BUILDX_GIT_INFO=0` and `BUILDX_GIT_CHECK_DIRTY=1`, with the file changed again:

```console runnable
$ BUILDX_GIT_INFO=0 BUILDX_METADATA_PROVENANCE=max docker buildx build -q -f build/Dockerfile --metadata-file ../meta/nogit.json . >/dev/null
$ jq -c '."buildx.build.provenance".metadata."https://mobyproject.org/buildkit@v1#metadata".vcs' ../meta/nogit.json
null
$ echo "# note" >> build/Dockerfile
$ BUILDX_GIT_CHECK_DIRTY=1 BUILDX_METADATA_PROVENANCE=max docker buildx build -q -f build/Dockerfile --metadata-file ../meta/dirty.json . >/dev/null
$ jq -r '."buildx.build.provenance".metadata."https://mobyproject.org/buildkit@v1#metadata".vcs.revision' ../meta/dirty.json
02bf249393cfd21059746f5f6c3f43937394ff82-dirty
```

`BUILDX_GIT_INFO=0` removes the `vcs` block. Use it when the repository URL must not be published with the image. `BUILDX_GIT_CHECK_DIRTY=1` marks the provenance's revision `-dirty` too. These variables change the provenance **attestation** pushed with the image as well as the metadata file, since both come from the same request.

### BUILDX_METADATA_WARNINGS

"By default, Buildx does not include build warnings in the metadata file" (from the docs). `1` or `true` includes them. This Dockerfile, `../meta/Dockerfile.warn`, breaks a build check by writing one instruction in lowercase:

```dockerfile
from alpine:3.22 as base
COPY build/Dockerfile /
```

```console runnable
$ docker buildx build -q -f ../meta/Dockerfile.warn --metadata-file ../meta/w-off.json . >/dev/null 2>&1; jq -c keys ../meta/w-off.json
["buildx.build.provenance","buildx.build.ref","containerimage.descriptor","containerimage.digest","image.name"]
$ BUILDX_METADATA_WARNINGS=1 docker buildx build -q -f ../meta/Dockerfile.warn --metadata-file ../meta/w-on.json . >/dev/null 2>&1; jq -c keys ../meta/w-on.json
["buildx.build.provenance","buildx.build.ref","buildx.build.warnings","containerimage.descriptor","containerimage.digest","image.name"]
$ jq '."buildx.build.warnings"' ../meta/w-on.json
[
  {
    "vertex": "sha256:7ea9e7b49a79fa0d35409c7d7ec97ac0a8b1919175eb9dbdfc99d564b158e3da",
    "level": 1,
    "short": "Q29uc2lzdGVudEluc3RydWN0aW9uQ2FzaW5nOiBDb21tYW5kICdmcm9tJyBzaG91bGQgbWF0Y2ggdGhlIGNhc2Ugb2YgdGhlIGNvbW1hbmQgbWFqb3JpdHkgKHVwcGVyY2FzZSkgKGxpbmUgMSk=",
    "detail": [
      "QWxsIGNvbW1hbmRzIHdpdGhpbiB0aGUgRG9ja2VyZmlsZSBzaG91bGQgdXNlIHRoZSBzYW1lIGNhc2luZyAoZWl0aGVyIHVwcGVyIG9yIGxvd2VyKQ=="
    ],
    "url": "https://docs.docker.com/go/dockerfile/rule/consistent-instruction-casing/",
    "sourceInfo": {
      "filename": "Dockerfile.warn",
      "data": "ZnJvbSBhbHBpbmU6My4yMiBhcyBiYXNlCkNPUFkgYnVpbGQvRG9ja2VyZmlsZSAvCg==",
      "language": "Dockerfile"
    },
    "range": [
      {
        "start": {
          "line": 1
        },
        "end": {
          "line": 1
        }
      }
    ]
  }
]
```

Each warning has the `vertex` (step) that raised it, a `level`, the `url` of the rule, and the `range` of lines. `short`, `detail` and `sourceInfo.data` are base64:

```console runnable
$ jq -r '."buildx.build.warnings"[0].short' ../meta/w-on.json | base64 -d; echo
ConsistentInstructionCasing: Command 'from' should match the case of the command majority (uppercase) (line 1)
$ jq -r '."buildx.build.warnings"[0].detail[0]' ../meta/w-on.json | base64 -d; echo
All commands within the Dockerfile should use the same casing (either upper or lower)
$ jq -r '."buildx.build.warnings"[0].sourceInfo.data' ../meta/w-on.json | base64 -d
from alpine:3.22 as base
COPY build/Dockerfile /
```

`sourceInfo.data` is the whole Dockerfile, so a tool reading the file can show the line in context. A CI step can fail the job when `buildx.build.warnings` is not empty.

```quiz
id: git-labels-one
question: "With Buildx v0.37.1, which labels does `BUILDX_GIT_LABELS=1` add?"
options:
  - Only `org.opencontainers.image.revision`
  - The entrypoint and revision labels, as the docs say
  - text: "All three, the same as `full`: entrypoint, revision and source"
    correct: true
  - None; only `full` adds labels
explain: "`full` is kept for backward compatibility and means true. Any other value goes through `strconv.ParseBool`."
```

```quiz
id: dirty-marker
question: "An image was built with `BUILDX_GIT_LABELS=1` from a repository with an uncommitted change. What does its revision label say?"
options:
  - The commit hash with `-dirty`
  - text: "Only the commit hash; `-dirty` is added only when `BUILDX_GIT_CHECK_DIRTY` is true"
    correct: true
  - "`dirty`"
  - Nothing; Buildx refuses to label a dirty repository
explain: "The docs' sentence about the `-dirty` suffix assumes `BUILDX_GIT_CHECK_DIRTY=1`."
```

## Bake files from the environment

### BUILDX_BAKE_FILE and its separator

`BUILDX_BAKE_FILE` names the files `docker buildx bake` reads, instead of `-f`. Several files are separated by `:` (`;` on Windows). These two files each define a target and the `default` group:

```console runnable
$ cat one.hcl two.hcl
target "one" {
  dockerfile-inline = "FROM alpine:3.22\nRUN echo one"
}
group "default" { targets = ["one"] }
target "two" {
  dockerfile-inline = "FROM alpine:3.22\nRUN echo two"
}
group "default" { targets = ["one", "two"] }
$ BUILDX_BAKE_FILE=one.hcl:two.hcl docker buildx bake --print 2>/dev/null | jq -c '{group, targets: (.target | keys)}'
{"group":{"default":{"targets":["one","two"]}},"targets":["one","two"]}
$ BUILDX_BAKE_FILE=one.hcl:two.hcl docker buildx bake --print 2>&1 >/dev/null
#1 [internal] load local bake definitions from BUILDX_BAKE_FILE env
#1 reading one.hcl 110B / 110B done
#1 reading two.hcl 117B / 117B done
#1 DONE 0.0s
```

Both files were read and merged: the later `default` group replaced the first. The second command sends the JSON away (`>/dev/null`) and keeps only standard error, where Bake says it loaded the definitions `from BUILDX_BAKE_FILE env`. The Bake files and targets lesson of [[bake]] explains how files merge.

The docs name the separator variable `BUILDX_BAKE_FILE_SEPARATOR`, but the example under that heading sets `BUILDX_BAKE_PATH_SEPARATOR`. Only the second works:

```console runnable
$ BUILDX_BAKE_FILE_SEPARATOR=@ BUILDX_BAKE_FILE=one.hcl@two.hcl docker buildx bake --print 2>&1 | tail -1
ERROR: stat one.hcl@two.hcl: no such file or directory
$ BUILDX_BAKE_PATH_SEPARATOR=@ BUILDX_BAKE_FILE=one.hcl@two.hcl docker buildx bake --print 2>/dev/null | jq -c '{group, targets: (.target | keys)}'
{"group":{"default":{"targets":["one","two"]}},"targets":["one","two"]}
```

With the wrong name the value was not split, and Bake looked for one file called `one.hcl@two.hcl`.

"If both `BUILDX_BAKE_FILE` and the `-f` flag are set, only the files provided via `-f` are used" and "if a listed file does not exist or is invalid, bake returns an error" (from the docs):

```console runnable
$ BUILDX_BAKE_FILE=one.hcl:two.hcl docker buildx bake -f one.hcl --print 2>/dev/null | jq -c '{group, targets: (.target | keys)}'
{"group":{"default":{"targets":["one"]}},"targets":["one"]}
$ BUILDX_BAKE_FILE=one.hcl:nope.hcl docker buildx bake --print 2>&1 | tail -1
ERROR: stat nope.hcl: no such file or directory
$ cd /home/learner/lab/bt/empty && docker buildx bake --print 2>&1 | tail -1; cd /home/learner/lab/bt/bake
ERROR: couldn't find a bake definition
```

The last command runs Bake in an empty folder with no variable and no `-f`: none of the default file names exist, so there is nothing to build.

### BUILDX_BAKE_GIT_AUTH_TOKEN and BUILDX_BAKE_GIT_AUTH_HEADER

Bake can read its definition from a Git repository, as in `docker buildx bake https://github.com/acme-corp/report.git#main`. For a private repository over HTTPS, Bake needs credentials before it can even read the file. The docs say the token variable "is equivalent to the `GIT_AUTH_TOKEN` secret, but facilitates the pre-flight authentication in Bake when loading the remote Bake file". `GIT_AUTH_TOKEN` is the build secret a plain `docker build` of a private Git URL uses. The Bake in CI lesson of [[bake]] builds from a remote definition.

To see what is sent, this run serves a bare Git repository over plain HTTP with nginx, whose log records each request's method, path and `Authorization` header. The repository holds one `docker-bake.hcl` with a `default` target, and `git update-server-info` wrote the files a Git client needs to clone it without a Git server:

```console runnable
$ cat nginx.conf
log_format auth '$request_method $uri auth="$http_authorization"';
server { listen 80; root /usr/share/nginx/html; access_log /var/log/nginx/auth.log auth; }
$ docker run -d --name gitweb -p 127.0.0.1:8088:80 -v /home/learner/lab/bt/bakegit/srv:/usr/share/nginx/html:ro -v /home/learner/lab/bt/bakegit/nginx.conf:/etc/nginx/conf.d/default.conf:ro nginx:alpine >/dev/null
$ docker buildx bake 'http://127.0.0.1:8088/app.git#main' --print 2>/dev/null | jq -c '.target.default'
{"context":"http://127.0.0.1:8088/app.git#main","dockerfile":"Dockerfile","dockerfile-inline":"FROM alpine:3.22"}
$ docker exec gitweb cat /var/log/nginx/auth.log | sort | uniq -c | head -3
      3 GET /app.git/HEAD auth="-"
      3 GET /app.git/info/refs auth="-"
      1 GET /app.git/objects/03/6d1bb9f64629f000bf41a9798e723f64b9adc0 auth="-"
```

The definition loaded. The target's `context` became the repository itself, because a remote Bake file builds its own repository unless it says otherwise. `auth="-"` means no `Authorization` header was sent. The log was emptied between the runs below.

With a token:

```console runnable
$ BUILDX_BAKE_GIT_AUTH_TOKEN=labtoken docker buildx bake 'http://127.0.0.1:8088/app.git#main' --print >/dev/null 2>&1
$ docker exec gitweb cat /var/log/nginx/auth.log | sort | uniq -c | head -3
      1 GET /app.git/HEAD auth="basic eC1hY2Nlc3MtdG9rZW46bGFidG9rZW4="
      1 GET /app.git/info/refs auth="basic eC1hY2Nlc3MtdG9rZW46bGFidG9rZW4="
$ echo eC1hY2Nlc3MtdG9rZW46bGFidG9rZW4= | base64 -d; echo
x-access-token:labtoken
```

The token was not sent as a bearer token. BuildKit turned it into HTTP basic authentication with the user name `x-access-token`, the form GitHub accepts (from the source):

```go
dt = []byte("basic " + base64.StdEncoding.EncodeToString(fmt.Appendf(nil, "x-access-token:%s", dt)))
```

Buildx passes the variable to BuildKit as a secret named `GIT_AUTH_TOKEN.<host>`, here `GIT_AUTH_TOKEN.127.0.0.1:8088`, so it is used only for that host (from the source). The same holds for the header variable and `GIT_AUTH_HEADER.<host>`.

The docs describe `BUILDX_BAKE_GIT_AUTH_HEADER` as the "HTTP authentication scheme", with "supported values are `bearer` (default) and `basic`". Set to `basic` next to a token:

```console runnable
$ BUILDX_BAKE_GIT_AUTH_HEADER=basic BUILDX_BAKE_GIT_AUTH_TOKEN=labtoken docker buildx bake 'http://127.0.0.1:8088/app.git#main' --print >/dev/null 2>&1
$ docker exec gitweb cat /var/log/nginx/auth.log | sort | uniq -c | head -3
      1 GET /app.git/HEAD auth="basic"
      1 GET /app.git/info/refs auth="basic"
$ BUILDX_BAKE_GIT_AUTH_HEADER='bearer labtoken' docker buildx bake 'http://127.0.0.1:8088/app.git#main' --print >/dev/null 2>&1
$ docker exec gitweb cat /var/log/nginx/auth.log | sort | uniq -c | head -3
      1 GET /app.git/HEAD auth="bearer labtoken"
      1 GET /app.git/info/refs auth="bearer labtoken"
```

The header was just the word `basic`, with no credentials, and the token was not used. In BuildKit v0.33.0 the header secret is the **whole value** of the `Authorization` header, and it is tried before the token. BuildKit looks for four secrets in this order and uses the first it finds (from the source): `GIT_AUTH_HEADER.<host>`, `GIT_AUTH_TOKEN.<host>`, `GIT_AUTH_HEADER`, `GIT_AUTH_TOKEN`. A token is wrapped as shown above; a header is sent as it is: `-c http.<url>.extraheader=Authorization: <value>`. So:

- For GitHub, set only `BUILDX_BAKE_GIT_AUTH_TOKEN`.
- For a server that wants a bearer token, set `BUILDX_BAKE_GIT_AUTH_HEADER='bearer <token>'` and leave the token variable unset.

The token in these captures is the made-up `labtoken`. A real token in a variable is visible to every process in the same job, so load it from your CI's secret store, as the docs' example does with `$(cat git-token.txt)`.

### BUILDX_BAKE_GIT_SSH

For a repository reached over SSH, Bake uses your SSH agent:

> Setting this environment is typically not necessary, because Bake will use the `SSH_AUTH_SOCK` agent socket by default. You only need to specify this variable if you want to use a socket with a different filepath. (from the docs)

This run starts an SSH server in a container at `127.0.0.1:2222`, with a user `git`, a bare copy of the same repository in `/srv/git/app.git`, and one allowed key, `lab-key`. First with no agent:

```console runnable
$ env | grep -c SSH_AUTH_SOCK
0
$ docker buildx bake 'ssh://git@127.0.0.1:2222/srv/git/app.git#main' --print 2>&1 | tail -3
 > [internal] load git source ssh://git@127.0.0.1:2222/srv/git/app.git#main:
------
ERROR: couldn't find a bake definition
$ env -u SSH_AUTH_SOCK docker buildx bake 'ssh://git@127.0.0.1:2222/srv/git/app.git#main' --print 2>&1 | grep -E 'ERROR|Permission|denied|fatal' | head -5
#1 ERROR: no SSH key "default" forwarded from the client
ERROR: couldn't find a bake definition
```

BuildKit clones the repository and asks the client for the SSH key with the ID `default`. With no agent there is none. Now an agent on a socket of our choosing, with the key added:

```console runnable
$ ssh-agent -a /home/learner/lab/bt/ssh/agent.sock > agent.env && . ./agent.env >/dev/null && ssh-add /home/learner/lab/bt/ssh/id_ed25519
Identity added: /home/learner/lab/bt/ssh/id_ed25519 (lab-key)
$ SSH_AUTH_SOCK=/home/learner/lab/bt/ssh/agent.sock docker buildx bake 'ssh://git@127.0.0.1:2222/srv/git/app.git#main' --print 2>/dev/null | jq -c '.target.default'
{"context":"ssh://git@127.0.0.1:2222/srv/git/app.git#main","dockerfile":"Dockerfile","dockerfile-inline":"FROM alpine:3.22"}
```

`ssh-agent -a` starts the agent on that socket and prints shell commands that set `SSH_AUTH_SOCK`, saved to `agent.env` and run with `.`. `ssh-add` gives it the key. With `SSH_AUTH_SOCK` set, Bake loads the definition.

Now `BUILDX_BAKE_GIT_SSH` alone, with `SSH_AUTH_SOCK` removed:

```console runnable
$ env -u SSH_AUTH_SOCK BUILDX_BAKE_GIT_SSH=/home/learner/lab/bt/ssh/agent.sock docker buildx bake 'ssh://git@127.0.0.1:2222/srv/git/app.git#main' --print 2>&1 | tail -12
#0 building with "default" instance using docker driver

#1 [internal] load git source ssh://git@127.0.0.1:2222/srv/git/app.git#main
#1 0.127 08e36f9aeb1e73256d91faa3584f9a0ec85a9309	refs/heads/main
#1 CACHED
ERROR: failed to convert agent config {default [] false}: invalid empty ssh agent socket: make sure SSH_AUTH_SOCK is set
```

Step `#1` worked: it listed the branch `refs/heads/main` at commit `08e36f9…` through the socket from the variable (Buildx builds the `default` SSH entry from `strings.Split(os.Getenv("BUILDX_BAKE_GIT_SSH"), ",")`, from the source). Then Bake failed. The target's context is the same SSH URL, so the target needs an SSH entry of its own, `{default [] false}`: the ID `default` with no paths. With no paths it falls back to `SSH_AUTH_SOCK`, which was empty. So `BUILDX_BAKE_GIT_SSH` covers **loading the Bake file**; a target whose context is an SSH URL still needs `SSH_AUTH_SOCK`, or an `ssh` entry in the target.

The SSH server's log shows each attempt:

```console runnable
$ docker logs gitssh 2>&1 | grep -E 'Accepted|Connection closed|invalid|failed' | sed -E 's/port [0-9]+/port …/' | head -6
Connection closed by 172.17.0.1 port … [preauth]
Connection closed by 172.17.0.1 port … [preauth]
Accepted publickey for git from 172.17.0.1 port … ssh2: ED25519 SHA256:3Py/XiVZDmfeQKyM5EVVVAD9fI+Y6wRjORPQC/gPzWE
Connection closed by 172.17.0.1 port … [preauth]
Accepted publickey for git from 172.17.0.1 port … ssh2: ED25519 SHA256:3Py/XiVZDmfeQKyM5EVVVAD9fI+Y6wRjORPQC/gPzWE
$ ssh-agent -k >/dev/null; echo killed
killed
```

`[preauth]` lines are connections that closed before a key was accepted, the runs with no agent. The two `Accepted publickey` lines are the run with `SSH_AUTH_SOCK` and the run with `BUILDX_BAKE_GIT_SSH`: the clone succeeded both times. `172.17.0.1` is the bridge gateway, where BuildKit's connection came from. `ssh-agent -k` stops the agent.

BuildKit's Git runs `ssh` with `-o StrictHostKeyChecking=no` when no known hosts are given (from the source), so it does not check the server's host key: it trusts whatever answers at that address. Keep that in mind on networks you do not control.

```quiz
id: bake-auth-header
question: "Both `BUILDX_BAKE_GIT_AUTH_HEADER=basic` and `BUILDX_BAKE_GIT_AUTH_TOKEN=labtoken` are set. What `Authorization` header reaches the Git server?"
options:
  - "`basic eC1hY2Nlc3MtdG9rZW46bGFidG9rZW4=`"
  - "`bearer labtoken`"
  - text: "`basic`, with no credentials: the header secret is the whole header value and is tried before the token"
    correct: true
  - No header
explain: "BuildKit tries `GIT_AUTH_HEADER.<host>` first and sends it as it is. Set only the token for GitHub, or the whole header, such as `bearer <token>`, alone."
```

```quiz
id: bake-ssh
question: "`BUILDX_BAKE_GIT_SSH` points at an agent and `SSH_AUTH_SOCK` is unset. What happened with `docker buildx bake ssh://…#main --print`?"
options:
  - It worked
  - It failed before connecting
  - text: "The Bake file loaded through the given socket, then Bake failed because the target's SSH context needed `SSH_AUTH_SOCK`"
    correct: true
  - It asked for a password
explain: "The variable is used only to load the remote definition. The target's own SSH entry, `{default [] false}`, falls back to `SSH_AUTH_SOCK`."
```

```command
id: progress-cmd
question: "Build the current folder as `app:1` with plain progress output, set through an environment variable for this one command."
accept:
  - BUILDKIT_PROGRESS=plain docker build -t app:1 .
  - BUILDKIT_PROGRESS=plain docker buildx build -t app:1 .
pattern: '^BUILDKIT_PROGRESS=plain docker (buildx )?build (-t|--tag)[ =]app:1 \.$'
```

```command
id: remote-cmd
question: "Create a builder named `remote` with the `remote` driver for the BuildKit daemon at `tcp://127.0.0.1:1234`, giving the address through an environment variable."
accept:
  - BUILDKIT_HOST=tcp://127.0.0.1:1234 docker buildx create --name=remote --driver=remote
  - BUILDKIT_HOST=tcp://127.0.0.1:1234 docker buildx create --name remote --driver remote
pattern: '^BUILDKIT_HOST=tcp://127\.0\.0\.1:1234 docker buildx create (--name[ =]remote --driver[ =]remote|--driver[ =]remote --name[ =]remote)$'
```

```command
id: bake-file-cmd
question: "Print the merged Bake definition of `base.hcl` and `ci.hcl`, naming both files in an environment variable instead of `-f`."
accept:
  - BUILDX_BAKE_FILE=base.hcl:ci.hcl docker buildx bake --print
pattern: '^BUILDX_BAKE_FILE=base\.hcl:ci\.hcl docker buildx bake --print$'
```

```mistakes
- **Expecting `BUILDKIT_PROGRESS=quiet` to print the image ID.** It prints nothing. Use `-q`.
- **Setting `BUILDKIT_PROGRESS=none`.** It fails with `invalid progress mode none`; only the flag knows `none`.
- **Setting the variable while the script passes `--progress`.** The flag wins.
- **Hex colors in `BUILDKIT_COLORS`.** Use a name or three decimal numbers, such as `run=123,20,245`.
- **Setting `BUILDKIT_TTY_LOG_LINES=8` and expecting eight lines.** It shows max(6, N − 7); set 15 for eight.
- **Writing `yes` or `on` for a Boolean.** `ParseBool` rejects them and the variable is ignored.
- **Expecting a `-dirty` revision without `BUILDX_GIT_CHECK_DIRTY=1`.**
- **Using `BUILDX_BAKE_FILE_SEPARATOR`.** The variable Buildx reads is `BUILDX_BAKE_PATH_SEPARATOR`.
- **Setting `BUILDX_BAKE_GIT_AUTH_HEADER=basic` next to a token.** The header is sent as it is and replaces the token.
- **Publishing a remote BuildKit on `0.0.0.0` without TLS.** Anyone who reaches the port can run builds.
```

## Practice

```task
id: git-provenance
title: Label and describe a dirty build
goal: |
  `~/lab/m05/envs` is a Git repository with an uncommitted change. Build its Dockerfile as `envs:1`, writing the metadata file `~/lab/m05/envs/meta.json`, so that:

  - the image carries the three Git labels, and its revision label ends in `-dirty`
  - the metadata file holds `max` provenance and the build's warnings

  Use environment variables only. Do not change the Dockerfile or commit the change.
hints:
  - "Four variables: `BUILDX_GIT_LABELS`, `BUILDX_GIT_CHECK_DIRTY`, `BUILDX_METADATA_PROVENANCE` and `BUILDX_METADATA_WARNINGS`."
  - "`--metadata-file meta.json` writes the file."
setup: |
  rm -rf /home/learner/lab/m05/envs && mkdir -p /home/learner/lab/m05/envs && cd /home/learner/lab/m05/envs
  git init -q -b main && git config user.email lab@example.com && git config user.name lab
  git remote add origin https://github.com/acme-corp/envs.git
  printf 'from alpine:3.22\nRUN echo ok > /ok\nCMD ["cat", "/ok"]\n' > Dockerfile
  printf 'draft\n' > NOTES.md
  git add . && git commit -qm first
  printf 'edited\n' >> NOTES.md
  docker image rm -f envs:1 >/dev/null 2>&1 || true
checks:
  - name: The source label names the repository
    run: docker image inspect envs:1 --format '{{index .Config.Labels "org.opencontainers.image.source"}}'
    expect: https://github.com/acme-corp/envs.git
  - name: The revision label ends in -dirty
    run: docker image inspect envs:1 --format '{{index .Config.Labels "org.opencontainers.image.revision"}}'
    match: '[0-9a-f]{40}-dirty'
  - name: The metadata file holds max provenance
    run: jq -r '."buildx.build.provenance" | has("buildConfig")' /home/learner/lab/m05/envs/meta.json
    expect: "true"
  - name: The metadata file holds the casing warning
    run: jq -r '."buildx.build.warnings"[0].short' /home/learner/lab/m05/envs/meta.json | base64 -d | cut -d ':' -f 1
    expect: ConsistentInstructionCasing
  - name: The Dockerfile and the change are untouched
    run: cd /home/learner/lab/m05/envs && head -1 Dockerfile && git diff --name-only
    expect: "from alpine:3.22\nNOTES.md"
solution: |
  cd /home/learner/lab/m05/envs
  BUILDX_GIT_LABELS=1 BUILDX_GIT_CHECK_DIRTY=1 BUILDX_METADATA_PROVENANCE=max BUILDX_METADATA_WARNINGS=1 docker buildx build --metadata-file meta.json -t envs:1 .
  cd ~
```

```exercise
id: ci-rawjson
title: JSON progress and no load, from the environment
prompt: |
  CI runs `sh ~/lab/m05/ci/build.sh`. Its log parser needs the progress as raw JSON, and the image must not be loaded into the image store: the job only tests that the Dockerfile builds.

  Do both with two `export` lines near the top of the script, and keep the build's tag. Remember which wins when a flag and a variable disagree.
file: /home/learner/lab/m05/ci/build.sh
lang: shell
before: |
  mkdir -p /home/learner/lab/m05/ci
  printf 'FROM alpine:3.22\nRUN echo built > /built\n' > /home/learner/lab/m05/ci/Dockerfile
  docker image rm -f ci-app:1 >/dev/null 2>&1; true
starter: |
  #!/bin/sh
  # CI chooses the build's output here, through environment variables.
  set -e
  cd /home/learner/lab/m05/ci
  docker buildx build --progress=plain -t ci-app:1 .
lint:
  - name: Exports BUILDKIT_PROGRESS=rawjson
    match: '^export BUILDKIT_PROGRESS=rawjson$'
  - name: Exports BUILDX_NO_DEFAULT_LOAD as true
    match: '^export BUILDX_NO_DEFAULT_LOAD=(1|t|T|true|TRUE|True)$'
  - name: Keeps the tag
    match: '-t ci-app:1'
checks:
  - name: Every line of the output is JSON
    run: sh /home/learner/lab/m05/ci/build.sh > /home/learner/lab/m05/ci.log 2>&1; head -c 13 /home/learner/lab/m05/ci.log; echo; grep -vc '^{' /home/learner/lab/m05/ci.log || true
    expect: "{\"vertexes\":[\n0"
  - name: The image is not loaded
    run: docker image rm -f ci-app:1 >/dev/null 2>&1; sh /home/learner/lab/m05/ci/build.sh >/dev/null 2>&1; docker image inspect ci-app:1 >/dev/null 2>&1 && echo loaded || echo "not loaded"
    expect: not loaded
solution: |
  #!/bin/sh
  # CI chooses the build's output here, through environment variables.
  set -e
  export BUILDKIT_PROGRESS=rawjson
  export BUILDX_NO_DEFAULT_LOAD=1
  cd /home/learner/lab/m05/ci
  docker buildx build -t ci-app:1 .
```
