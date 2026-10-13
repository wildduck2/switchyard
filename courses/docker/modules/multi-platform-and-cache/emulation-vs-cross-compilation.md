---
id: emulation-vs-cross-compilation
title: Emulation and cross-compilation
summary: "A multi-platform build runs every `RUN` step once per platform, with that platform's programs. Learn how a builder runs code for a CPU it does not have, what emulation costs, and how cross-compiling keeps the slow steps on your own CPU, using the platform arguments BuildKit passes to every stage."
minutes: 33
objectives:
  - Explain how a builder runs `RUN` steps for another platform, and what emulation costs
  - Read `BUILDPLATFORM` and the `TARGET…` arguments for every platform of a build
  - Cross-compile with `FROM --platform=$BUILDPLATFORM` and `TARGETOS`, `TARGETARCH` and `TARGETVARIANT`
  - Check which CPU a binary in an image was built for, without running it
sources:
  - title: "Multi-platform builds: strategies"
    url: https://docs.docker.com/build/building/multi-platform/#strategies
  - title: "Dockerfile reference: automatic platform ARGs"
    url: https://docs.docker.com/reference/dockerfile/#automatic-platform-args-in-the-global-scope
  - title: "Build output: local exporter"
    url: https://docs.docker.com/build/exporters/local-tar/
resources:
  - title: "xx: Dockerfile cross-compilation helpers"
    url: https://github.com/tonistiigi/xx
    kind: tool
    note: "Wrappers such as xx-apk, xx-cargo and xx-clang that cross-compile C, C++ and Rust as easily as Go."
  - title: "binfmt (tonistiigi/binfmt)"
    url: https://github.com/tonistiigi/binfmt
    kind: tool
    note: "Installs QEMU emulators on a Linux host's kernel, for builders that do not bring their own."
  - title: "Kernel support for miscellaneous binary formats"
    url: https://docs.kernel.org/admin-guide/binfmt-misc.html
    kind: reference
    note: "How binfmt_misc hands a binary it recognises by its first bytes to an interpreter, such as QEMU."
  - title: "Go: optional environment variables"
    url: https://go.dev/doc/install/source#environment
    kind: reference
    note: "Every GOOS and GOARCH pair Go compiles for, and GOARM, GOAMD64 and the other per-CPU settings."
---

## Programs for another CPU

A multi-platform build runs the Dockerfile once per platform. `COPY` only moves files, so it works for any platform. `RUN` starts a program, and a program is machine code for one kind of CPU. When the builder's CPU is not the target's, there are three ways to run it:

- **The CPU runs it anyway.** An arm64 CPU with 32-bit support runs `linux/arm/v7` and `v6` code, and an amd64 CPU runs `linux/386` code.
- **Emulation.** QEMU, a user-mode emulator, translates each instruction to the host's own. The Linux kernel calls it by itself: its `binfmt_misc` feature recognises a binary for another CPU by its first bytes and hands it to the emulator registered for that CPU.
- **A native node.** A builder with a machine of each architecture sends every platform to its own, as this module's lessons on build drivers and Build Cloud show.

Emulation needs no change to the Dockerfile. Docker Desktop sets it up in its VM, and the official BuildKit releases, such as the `moby/buildkit` image a `docker-container` builder runs, bring their own QEMU emulators. On other Linux hosts, one command registers them in the host's kernel. It changes the kernel for every container on the host, so it is a job for the host's administrator:

```sh
docker run --privileged --rm tonistiigi/binfmt --install all
```

`docker buildx inspect` lists the platforms a builder has found it can run, and the two drivers do not agree:

```console runnable
$ docker buildx inspect | grep Platforms
Platforms:        linux/arm64, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386
$ docker buildx inspect emu1 | grep Platforms
Platforms:        linux/arm64, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386, linux/arm/v7, linux/arm/v6
```

`emu1` is a `docker-container` builder on the same machine, and it claims two platforms the default builder does not: `linux/arm/v7` and `linux/arm/v6`. The obvious conclusion is that the default builder cannot build 32-bit ARM, and it is wrong. The same `RUN uname -m` build, on the builder that does not list it:

```console runnable
$ docker build -q -f Dockerfile.run --platform linux/arm/v7 -o out-v7 .
$ cat out-v7/m
armv7l
$ echo $?
0
```

It worked, and so did `linux/386` (`i686`) and `linux/s390x`. **The list is what the builder reports about itself, not a limit it enforces.** Each entry comes from the emulators BuildKit found registered when it started; the kernel's handlers are the thing that actually decides, they are shared by everything on the host, and a build for a platform missing from the list fails only if no handler takes it. So read the list as a hint about this builder's setup, and test the platform you need rather than trusting or distrusting the line.

An emulated step sees the CPU it emulates. This build writes what `uname -m` says in each platform to a file, and `-o out` exports the files instead of an image, one folder per platform:

```dockerfile
FROM alpine:3.22
RUN uname -m > /m

FROM scratch
COPY --from=0 /m /
```

```console runnable
$ docker build -q --platform linux/amd64,linux/arm64,linux/riscv64 -o out .
$ cat out/linux_amd64/m out/linux_arm64/m out/linux_riscv64/m
x86_64
aarch64
riscv64
```

The catch is speed. Emulation is fine for steps that mostly copy and unpack, such as `apk add`, and slow for steps that compute, and compiling computes more than anything. The same Go program, built four ways on one aarch64 machine with both toolchain images already pulled so that only the build is timed:

```console
arm64, native toolchain                          5.1s
amd64, toolchain under emulation                26.3s
arm64, cross-compiling Dockerfile                5.3s
amd64, cross-compiling Dockerfile                4.9s
```

Emulation costs a bit over five times here. Cross-compiling for amd64 costs **nothing** against building natively for arm64 — the compiler runs on the CPU it was built for, and only its output is foreign. Two things to keep in mind about the 5.3× before quoting it: the program is one `fmt.Printf`, so a good share of those 26 seconds is the emulated toolchain starting up rather than compiling, and the ratio grows with the amount of real work. The shape is the lesson, not the multiplier.

### Which platform is slowest is not which is most foreign

The first bullet above said an arm64 CPU with 32-bit support runs `arm/v7` code directly. Whether this CPU has that support is a question you can answer by timing it. A `RUN` step that only computes - a shell loop summing 300,000 integers, no I/O, no package manager - on one `docker-container` builder, with the cache pruned between runs:

```console
linux/arm64     3s
linux/arm/v7   11s
linux/amd64     3s
```

Each wrote the same `44999850000`, so all three did the same work. And the ordering is the opposite of what the architectures suggest: **`arm/v7`, the nearest relative of the host's own arm64, is the slowest of the three, while `amd64`, an entirely different instruction set, is as fast as native.**

Both halves have the same explanation. This CPU has no AArch32 support - `/proc/cpuinfo` lists `fp asimd evtstrm aes pmull sha1 sha2 crc32 atomics …` and nothing about 32-bit execution - so `arm/v7` goes through QEMU, instruction by instruction. `amd64` does not: on Apple silicon the Docker Desktop VM translates x86-64 with Rosetta, which translates ahead of time and caches the result, and lands near native speed. The lesson's first bullet is still correct about a CPU that has 32-bit support; this one does not, and newer arm64 server cores mostly do not either.

The practical consequence: do not reason about emulation cost from how similar the architectures look. Time the step on the builder you will actually use. A table of multipliers for every platform is in this module's lesson on manifest lists, and the number that matters is the one your own build produces.

```quiz
id: emulated-step
question: "An arm64 host builds `--platform linux/amd64,linux/arm64`. The Dockerfile is `FROM alpine:3.22`, then `COPY app /app`, then `RUN apk add --no-cache curl`. Which step runs under emulation?"
options:
  - text: "`RUN apk add` for linux/amd64"
    correct: true
  - text: "`COPY app /app` for linux/amd64"
    why: "Copying files runs no program of the target platform."
  - text: "Every step for both platforms"
    why: "arm64 steps run natively on this host, and `FROM` and `COPY` run no program at all."
  - text: "None: BuildKit converts `apk` to arm64"
    why: "BuildKit never rewrites programs. It runs them natively or under an emulator."
explain: "Only `RUN` starts programs, and only the amd64 ones need translating on an arm64 host."
```

## The platform arguments

BuildKit passes every stage the platform it builds for and the one it builds on, as build arguments in the global scope:

| Argument | Is |
| --- | --- |
| `BUILDPLATFORM`, with `BUILDOS`, `BUILDARCH` and `BUILDVARIANT` | the platform of the builder that runs the build |
| `TARGETPLATFORM`, with `TARGETOS`, `TARGETARCH` and `TARGETVARIANT` | the platform this pass of the Dockerfile builds for |

`FROM` lines can use them directly. Inside a stage, declare the ones you use with `ARG` first. This Dockerfile writes them to a file, from a stage pinned to the build platform, so its `RUN` never needs emulation:

```dockerfile
FROM --platform=$BUILDPLATFORM alpine:3.22 AS gen
ARG BUILDPLATFORM TARGETPLATFORM TARGETOS TARGETARCH TARGETVARIANT
RUN echo "$BUILDPLATFORM $TARGETPLATFORM $TARGETOS $TARGETARCH $TARGETVARIANT" > /args.txt

FROM scratch
COPY --from=gen /args.txt /
```

Built on an arm64 host for four platforms:

```console runnable
$ docker build -q --platform linux/amd64,linux/arm64,linux/arm/v7,linux/riscv64 -o out .
$ for d in out/*/; do printf '%-18s %s\n' "$(basename "$d")" "$(cat "$d/args.txt")"; done
linux_amd64        linux/arm64 linux/amd64 linux amd64
linux_arm64        linux/arm64 linux/arm64 linux arm64
linux_arm_v7       linux/arm64 linux/arm/v7 linux arm v7
linux_riscv64      linux/arm64 linux/riscv64 linux riscv64
```

`BUILDPLATFORM` is `linux/arm64` in every pass — one builder, four passes — while the `TARGET…` arguments change. `TARGETARCH` is `arm` for `v7`, with the version in `TARGETVARIANT` rather than in the architecture, and `TARGETVARIANT` is the only one that can be empty:

```console runnable
$ od -c out/linux_amd64/args.txt | tail -2
0000040   d   6   4      \n
0000045
```

A space and then the newline. The variable expanded to the empty string rather than being left unset, which is why `"$TARGETVARIANT"` in a script is safe to read and `${TARGETVARIANT#v}` below gives an empty string rather than an error.

## Cross-compiling

A **cross-compiler** runs on one platform and writes machine code for another. Go, Rust, C and C++ compilers can all do it, so a build stage can stay on the builder's own CPU and compile for each target in turn. [[buildkit-builds]] showed the pattern for Go:

```dockerfile
FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
ARG TARGETOS TARGETARCH
WORKDIR /src
COPY . .
RUN GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /hello .

FROM alpine:3.22
COPY --from=build /hello /usr/local/bin/hello
CMD ["hello"]
```

```diagram cross-compile
```

- `FROM --platform=$BUILDPLATFORM` runs the build stage, compiler included, natively for every target. The builder pulls `golang:1.27-alpine` for its own platform only.
- `GOOS` and `GOARCH` tell Go which platform to write code for.
- The final stage has the default platform, the target's. Its only step copies a file, so it needs no emulation either.

The build output shows which platform each step runs on and which one it builds for:

```console runnable
$ docker build --progress=plain --no-cache --platform linux/amd64,linux/arm64 -t hello:cross .
#12 [linux/arm64->amd64 build 4/4] RUN GOOS=linux GOARCH=amd64 go build -o /hello .
#12 DONE 8.3s
#13 [linux/arm64 build 4/4] RUN GOOS=linux GOARCH=arm64 go build -o /hello .
#13 DONE 8.5s
```

`linux/arm64->amd64` is a step that runs on arm64 for the amd64 image, and `linux/arm64` with no arrow is a step whose two platforms are the same. That notation is the fastest way to tell whether a Dockerfile is really cross-compiling: an arrow on the compile step means it is.

The emulating Dockerfile labels the same step differently, and takes much longer over it:

```console runnable
$ docker build --progress=plain --no-cache --platform linux/amd64,linux/arm64 -f Dockerfile.emu .
#17 [linux/arm64 build 4/4] RUN go build -o /hello .
#17 DONE 9.2s
#16 [linux/amd64 build 4/4] RUN go build -o /hello .
#16 DONE 29.6s
```

No arrow on either: each step runs on the platform it builds for, the amd64 one under QEMU. Both of these runs build two platforms at once, which is why every figure is higher than the one-platform timings above — the two passes compete for the same CPUs. The 9.2 against 29.6 within one run is the comparison to take from it.

For 32-bit ARM, Go also wants the ARM version. `TARGETVARIANT` has it with a `v` in front, so declare that argument too and pass `GOARM=${TARGETVARIANT#v}`. Go records the setting in the binary, so `go version -m` proves whether it took effect — built for `linux/arm/v6` twice, once without the export and once with it:

```console
GOARM_SET=(unset)  build GOARCH=arm  build GOARM=7
GOARM_SET=1        build GOARCH=arm  build GOARM=6
```

Without it Go writes **ARMv7** code while the image's config says `linux/arm/v6`: an image that an ARMv6 board cannot run, and that no tool will warn you about, because `GOARCH=arm` was right both times. The whole build record of the correct one:

```console runnable
$ go version -m /hello
	build	-buildmode=exe
	build	-compiler=gc
	build	CGO_ENABLED=0
	build	GOARCH=arm
	build	GOOS=linux
	build	GOARM=6
```

`go version -m` reads the binary rather than running it, so it works on a cross-compiled binary from any platform — the same property that makes the ELF check below work. Other platforms leave `TARGETVARIANT` empty, `GOARM=` is ignored, and nothing needs a conditional.

Other languages follow the same plan with their own switches: `cargo build --target` for Rust, a cross toolchain for C and C++. The `xx` helpers in the resources below wrap both. Interpreted languages such as Python and Node.js compile nothing, until a package brings native code; then install it in the target's stage, under emulation, or use prebuilt packages for each platform.

```quiz
id: build-stage-platform
question: "Why does the Go example put `--platform=$BUILDPLATFORM` on the build stage but not on the final one?"
options:
  - text: The compiler runs natively for every target, and each image still gets a base image for its own platform
    correct: true
  - text: "`--platform` is allowed on only one `FROM`"
    why: "Every `FROM` can take it."
  - text: The final stage has no `RUN`, so its platform does not matter
    why: "It does: its base image, `alpine:3.22`, is what the container runs, `/bin/sh` included."
  - text: To pull `golang:1.27-alpine` for every platform
    why: "It does the opposite: the builder pulls it for its own platform only."
explain: "On the final stage, `--platform=$BUILDPLATFORM` would give every image the build machine's alpine."
```

### Cross-compiling reaches platforms emulation cannot

The distinction is sharpest at the edge of what the host can emulate. A build whose only `RUN` runs on the **build** platform asks nothing of the kernel's handlers, so it builds for anything:

```console runnable
$ docker build -q -f Dockerfile.cross \
    --platform linux/arm/v7,linux/386,linux/s390x,linux/mips64le -o xout .
$ for d in xout/*/; do printf '%-16s %s\n' "$(basename "$d")" "$(cat "$d/args.txt")"; done
linux_386        build=linux/arm64 target=linux/386 os=linux arch=386 variant=
linux_arm_v7     build=linux/arm64 target=linux/arm/v7 os=linux arch=arm variant=v7
linux_mips64le   build=linux/arm64 target=linux/mips64le os=linux arch=mips64le variant=
linux_s390x      build=linux/arm64 target=linux/s390x os=linux arch=s390x variant=
```

`linux/mips64le` is in that list, and it is **not** a platform this host can emulate: a build with a `RUN` step that must execute mips64le code is refused outright, as this module's manifest-list lesson measures. Here every `RUN` ran as arm64, on the build platform, and only the output was foreign - so the unsupported platform cost nothing and worked.

`build=` is the same on every line and `target=` differs, which is the whole mechanism in one table: one build machine, four targets, no emulator involved. The loaded image records the target faithfully:

```console runnable
$ docker image inspect emu:v7 -f '{{.Os}}/{{.Architecture}}/{{.Variant}}'
linux/arm/v7
```

Cross-compiling is therefore not only faster than emulation - it reaches further. If a platform must be supported and the build machine cannot emulate it, cross-compiling is the only option that does not need a machine of that architecture.

## Checking what you built

A cross-compiled image is only right if each platform got its own binary. Leave out the `ARG` line, and `TARGETOS` and `TARGETARCH` are empty in the stage, so Go builds for the machine it runs on, the build platform, every time:

```console runnable
$ docker run --rm --platform linux/amd64 hello:oops
hello from linux/arm64
$ docker build --check -f Dockerfile.oops .
#4 transferring context: 2B done
#4 DONE 0.0s
Check complete, no warnings found.
```

Read those two together: the program the amd64 image contains announces that it is arm64, and the linter says the Dockerfile is fine. It even ran, because this arm64 host runs arm64 code natively whatever the image's config claims. On an amd64 server without emulation the same image fails with `exec format error` — a bug that reaches production and nothing in the build caught, because `$TARGETOS` and `$TARGETARCH` were simply empty strings and the shell was happy with `GOOS= GOARCH= go build`.

Running each platform proves little on a host with emulation. The binary itself says which CPU it is for: bytes 18 and 19 of an ELF file hold its machine type. `docker create` makes a container without running anything, so the check works on any host:

```console runnable
$ c=$(docker create --platform linux/amd64 hello:cross)
$ docker cp $c:/usr/local/bin/hello - | tar -xO | od -An -tx2 -j18 -N2
 003e
$ docker rm $c
```

| Machine type | CPU |
| --- | --- |
| `003e` | x86-64, `linux/amd64` |
| `00b7` | AArch64, `linux/arm64` |
| `0028` | 32-bit ARM, `linux/arm/v6` and `v7` |
| `00f3` | RISC-V, `linux/riscv64` |

One four-platform build, read the same way, gives one of each:

```console runnable
$ for p in amd64 arm64 arm/v7 riscv64; do c=$(docker create --platform linux/$p hello:four); printf '%-14s %s\n' "linux/$p" "$(docker cp $c:/usr/local/bin/hello - | tar -xO | od -An -tx2 -j18 -N2 | tr -d ' ')"; docker rm $c >/dev/null; done
linux/amd64    003e
linux/arm64    00b7
linux/arm/v7   0028
linux/riscv64  00f3
```

And the broken image beside the correct one, which is the whole point of the check:

```console
hello:oops   amd64  00b7
hello:oops   arm64  00b7
hello:cross  amd64  003e
hello:cross  arm64  00b7
```

`hello:oops` ships the same arm64 binary under both platforms. Four lines, no containers run, and it works on a host with no emulation at all.

```command
id: export-platforms
question: "Build the current folder for `linux/amd64` and `linux/arm64`, exporting the files each platform's final stage holds into `./out` instead of making an image."
accept:
  - docker build --platform linux/amd64,linux/arm64 -o out .
  - docker build --platform linux/amd64,linux/arm64 --output out .
  - docker buildx build --platform linux/amd64,linux/arm64 -o out .
  - docker build --platform linux/amd64,linux/arm64 -o type=local,dest=out .
pattern: '^docker (buildx )?build --platform[ =]linux/amd64,linux/arm64 (-o|--output)[ =](type=local,dest=)?(\./)?out \.$'
placeholder: docker build …
```

```mistakes Common mistakes
- **Leaving out `ARG TARGETOS TARGETARCH` in the build stage.** The global arguments do not reach a stage by themselves, and Go quietly builds for the build platform.
- **Putting `--platform=$BUILDPLATFORM` on the final stage.** Every image gets the build machine's base image, while its config still names the target platform, so nothing warns.
- **Compiling under emulation** because the build stage has no `--platform`. It works, several times slower.
- **Testing only by running.** An arm64 host with emulation runs amd64 and arm64 binaries alike. Check the binary, or test on the target.
- **Cross-compiling for `linux/arm/v6` without `GOARM`.** Go writes ARMv7 code, which an ARMv6 board cannot run.
```

## Practice

```task
id: platform-args
title: The arguments of every platform
goal: |
  `~/lab/mp/args/Dockerfile` writes the platform arguments into `args.txt`, as in this lesson. Build it for `linux/amd64`, `linux/arm/v7` and `linux/riscv64`, exporting the files, not an image, into `~/lab/mp/args/out`.
hints:
  - "`-o out` exports the final stage's files, with one folder per platform."
setup: |
  mkdir -p /home/learner/lab/mp/args && rm -rf /home/learner/lab/mp/args/out
  printf 'FROM --platform=$BUILDPLATFORM alpine:3.22 AS gen\nARG BUILDPLATFORM TARGETPLATFORM TARGETOS TARGETARCH TARGETVARIANT\nRUN echo "$BUILDPLATFORM $TARGETPLATFORM $TARGETOS $TARGETARCH $TARGETVARIANT" > /args.txt\n\nFROM scratch\nCOPY --from=gen /args.txt /\n' > /home/learner/lab/mp/args/Dockerfile
checks:
  - name: out has one args.txt per platform, with its TARGETPLATFORM
    run: for p in linux_amd64 linux_arm_v7 linux_riscv64; do awk '{print $2}' /home/learner/lab/mp/args/out/$p/args.txt; done
    expect: |-
      linux/amd64
      linux/arm/v7
      linux/riscv64
  - name: BUILDPLATFORM is this Engine's platform in every one
    run: |
      awk '{print $1}' /home/learner/lab/mp/args/out/*/args.txt | sort -u > /tmp/bp.txt
      docker version -f '{{.Server.Os}}/{{.Server.Arch}}' | cmp -s - /tmp/bp.txt && echo same
    expect: same
solution: |
  cd /home/learner/lab/mp/args
  docker build --platform linux/amd64,linux/arm/v7,linux/riscv64 -o out .
  cd ~
```

```exercise
id: cross-go
title: One binary per platform
prompt: |
  This Dockerfile cross-compiles the Go program in `~/lab/mp/hello` for amd64 and arm64, and both builds are fast. But both images get the same binary. Fix it, keeping the compiler on the build platform.

  The checker builds `hello:cross` for `linux/amd64,linux/arm64` and reads the machine type of each image's binary, without running it.
file: /home/learner/lab/mp/hello/Dockerfile
lang: dockerfile
starter: |
  FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
  WORKDIR /src
  COPY . .
  RUN GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /hello .

  FROM alpine:3.22
  COPY --from=build /hello /usr/local/bin/hello
  CMD ["hello"]
lint:
  - name: The compiler stays on the build platform
    match: '^FROM --platform=\$(BUILDPLATFORM|\{BUILDPLATFORM\}) golang'
setup: docker pull -q golang:1.27-alpine >/dev/null
before: |
  mkdir -p /home/learner/lab/mp/hello && cd /home/learner/lab/mp/hello
  printf 'package main\n\nimport (\n\t"fmt"\n\t"runtime"\n)\n\nfunc main() {\n\tfmt.Printf("hello from %%s/%%s\\n", runtime.GOOS, runtime.GOARCH)\n}\n' > main.go
  printf 'module hello\n\ngo 1.27\n' > go.mod
checks:
  - name: hello:cross builds for linux/amd64 and linux/arm64
    run: cd /home/learner/lab/mp/hello && docker build -q --platform linux/amd64,linux/arm64 -t hello:cross . >/dev/null 2>&1 && echo built
    expect: built
    within: 120
  - name: "The amd64 image has an x86-64 binary (003e), the arm64 one an AArch64 binary (00b7)"
    run: for p in amd64 arm64; do c=$(docker create --platform linux/$p hello:cross); docker cp $c:/usr/local/bin/hello - | tar -xO | od -An -tx2 -j18 -N2 | tr -d ' '; docker rm $c >/dev/null; done
    expect: |-
      003e
      00b7
solution: |
  FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
  ARG TARGETOS TARGETARCH
  WORKDIR /src
  COPY . .
  RUN GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /hello .

  FROM alpine:3.22
  COPY --from=build /hello /usr/local/bin/hello
  CMD ["hello"]
```
