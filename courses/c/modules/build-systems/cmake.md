---
id: cmake
title: CMake
summary: "CMake describes targets and how they depend on each other, then generates a build for Make or Ninja. Declare a library and an executable, link one to the other, and save your configure options in a preset."
minutes: 16
objectives:
  - Describe a library and an executable as CMake targets and link them
  - Configure and build out of source with cmake -S . -B build and cmake --build
  - Save configure options in a preset and build through it
sources:
  - title: "CMake Tutorial"
    url: https://cmake.org/cmake/help/latest/guide/tutorial/index.html
  - title: "CMake command: add_library"
    url: https://cmake.org/cmake/help/latest/command/add_library.html
  - title: "cmake-presets(7)"
    url: https://cmake.org/cmake/help/latest/manual/cmake-presets.7.html
resources:
  - title: "cmake(1)"
    url: https://cmake.org/cmake/help/latest/manual/cmake.1.html
    kind: reference
    note: The command-line interface, including --preset, --build and --list-presets.
---

A Makefile is tied to one compiler and one platform, because the flags, the paths and the
tool names are written into it. *CMake* works one level up. You describe your project as a
set of targets and the relationships between them, in a file called `CMakeLists.txt`, and
CMake generates a concrete build for whatever tool is on the machine, such as GNU Make or
Ninja, with the right compiler and flags found for you. You run CMake twice, once to
*configure*, which reads the project, probes the compiler and writes the build files, and
then to *build*.

The project is the same metrics library from the Make lessons, `metrics.c` behind
`metrics.h`, used by `main.c`, here in a directory called `metrics`.

## Targets, not recipes

CMake's unit is the *target*, a thing to build, such as a library or an executable, named
once and referred to everywhere else by that name. You do not write compile commands. You
declare targets, and CMake produces the commands:

```cmake
cmake_minimum_required(VERSION 3.20)
project(metrics LANGUAGES C)

set(CMAKE_C_STANDARD 23)
set(CMAKE_C_STANDARD_REQUIRED ON)

add_library(metrics metrics.c)
target_include_directories(metrics PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})

add_executable(app main.c)
target_link_libraries(app PRIVATE metrics)
```

Read it top to bottom. `project` names the project and says it is C. `set(CMAKE_C_STANDARD
23)` asks for C23, the course's standard. `add_library(metrics metrics.c)` declares a library
target named `metrics` built from `metrics.c`. `target_include_directories(metrics PUBLIC
...)` says the directory holding `metrics.h` is part of the library's interface, so anything
linking `metrics` can find its header. `add_executable(app main.c)` declares the program, and
`target_link_libraries(app PRIVATE metrics)` links it against the library. The word
`PUBLIC` on the include directory is what carries `metrics.h` to `app`. Because `app` links
`metrics`, it inherits the library's public include path without naming it again. That
inheritance, with usage requirements flowing along the links you declare, is the idea CMake
adds over a Makefile.

## Configure, then build

CMake builds *out of source*. The generated files and objects go in a separate directory,
usually `build`, so your source tree stays clean and you can delete the whole build with one
`rm`. `-S .` names the source directory and `-B build` the build directory:

```console
$ cmake -S . -B build
-- The C compiler identification is GNU 15.2.0
-- Detecting C compiler ABI info
-- Detecting C compiler ABI info - done
-- Check for working C compiler: /usr/bin/cc - skipped
-- Detecting C compile features
-- Detecting C compile features - done
-- Configuring done (0.4s)
-- Generating done (0.0s)
-- Build files have been written to: /home/learner/metrics/build
```

That is the configure step. CMake found the compiler, checked what it can do, and wrote a
build system into `build`. The C compiler it found is `/usr/bin/cc`, which is GCC here. Now
build with `cmake --build`, which runs the underlying tool for you, so you do not have to
know whether it generated Make or Ninja:

```console
$ cmake --build build
[ 25%] Building C object CMakeFiles/metrics.dir/metrics.c.o
[ 50%] Linking C static library libmetrics.a
[ 50%] Built target metrics
[ 75%] Building C object CMakeFiles/app.dir/main.c.o
[100%] Linking C executable app
[100%] Built target app
$ ./build/app
mean 22.8
max 45
```

CMake built the library first because `app` depends on it, exactly as Make ordered the
Makefile by prerequisites. The difference is that you declared a link, not a build order,
and CMake worked out the order. The executable landed at `build/app`, inside the build
directory.

Like Make, the build is incremental. Change one source and build again, and only that
target's chain is redone:

```console
$ touch metrics.c
$ cmake --build build
[ 25%] Building C object CMakeFiles/metrics.dir/metrics.c.o
[ 50%] Linking C static library libmetrics.a
[ 50%] Built target metrics
[ 75%] Linking C executable app
[100%] Built target app
```

`main.c` was not recompiled, and `app` was only relinked. CMake generated the same
timestamp-driven dependency tracking you wrote by hand in the Makefile, including header
dependencies, with nothing to maintain.

## Presets save your options

Real projects are configured with a handful of options, such as the generator, the build
type and extra flags, and typing them every time is a chore and a source of mistakes. A
`CMakePresets.json` file records a named set of options, so that everyone configures the
project the same way:

```json
{
  "version": 6,
  "configurePresets": [
    {
      "name": "dev",
      "displayName": "Developer build",
      "generator": "Ninja",
      "binaryDir": "${sourceDir}/build/dev",
      "cacheVariables": {
        "CMAKE_BUILD_TYPE": "Debug",
        "CMAKE_C_FLAGS": "-Wall -Wextra"
      }
    }
  ],
  "buildPresets": [
    { "name": "dev", "configurePreset": "dev" }
  ]
}
```

The `dev` *preset* chooses the *Ninja* generator, a fast build tool used instead of Make, a
build directory, a debug build and the warning flags. Version 6 of the preset format needs
CMake 3.25 or later, and the sandbox has CMake 4.2. Configure and build by name, and there
are no options to remember or get wrong:

```console
$ cmake --preset dev
-- The C compiler identification is GNU 15.2.0
-- Detecting C compiler ABI info
-- Detecting C compiler ABI info - done
-- Check for working C compiler: /usr/bin/cc - skipped
-- Detecting C compile features
-- Detecting C compile features - done
-- Configuring done (0.1s)
-- Generating done (0.0s)
-- Build files have been written to: /home/learner/metrics/build/dev
$ cmake --build --preset dev
[1/4] Building C object CMakeFiles/metrics.dir/metrics.c.o
[2/4] Building C object CMakeFiles/app.dir/main.c.o
[3/4] Linking C static library libmetrics.a
[4/4] Linking C executable app
```

The new build directory meant a fresh configure, so CMake probed the compiler again.
Ninja's progress looks different from Make's, with `[1/4]` counting steps, but the targets
are the same, and `app` is now at `build/dev/app`. A preset is how a project says once how
it should be configured, so a new contributor runs two commands and gets the build the
maintainers intended.

```quiz
id: configure-vs-build
question: "What does `cmake -S . -B build` do, and what still has to happen after it?"
options:
  - text: "It configures, probing the compiler and writing a build system into `build`. You then run `cmake --build build` to compile."
    correct: true
    why: Configure generates the build files, and a separate build step runs the underlying tool.
  - text: It compiles the project and produces the executable in one step.
    why: "Configure only writes the build system, and compiling is the later `cmake --build` step."
  - text: It installs CMake into the `build` directory.
    why: "`-B build` is the build directory for generated files, not an install of CMake."
  - text: It runs the program after building it.
    why: Configure neither builds nor runs anything. It prepares the build.
explain: "CMake separates configuring, which reads the project, finds the compiler and generates the build, from building, which runs that build, so you configure once and build many times."
```

```quiz
id: link-order
question: "`add_library(metrics metrics.c)`, `add_executable(app main.c)`, `target_link_libraries(app PRIVATE metrics)`. In what order does CMake build the two targets, and did you specify it?"
options:
  - text: "`metrics` before `app`, worked out from the link, because you declared the dependency, not the order."
    correct: true
    why: Linking `app` to `metrics` makes `metrics` a dependency, so CMake builds it first.
  - text: "`app` before `metrics`, in the order the commands appear."
    why: The order of declaration does not set the build order. The dependency graph does.
  - text: You must add an explicit rule to build `metrics` first.
    why: The link already expresses the dependency, and CMake derives the order from it.
  - text: They build in parallel with no ordering, since they are separate targets.
    why: "`app` cannot link until `metrics` exists, so CMake orders `metrics` first."
explain: "You describe relationships, such as a link, and CMake derives the build order, the way Make derives it from prerequisites."
```

## Build the project with CMake

```task
id: cmake-library
title: A library target and an executable that links it
goal: |
  In `~/lab/build-systems/cmake`, the three source files are written. Write a
  `CMakeLists.txt` that does the following.

  - It requires C23.
  - It declares a library target `metrics` built from `metrics.c`, with the source
    directory as its public include directory.
  - It declares an executable `app` from `main.c` and links it against `metrics`.

  After `cmake -S . -B build` and `cmake --build build`, running `./build/app` must print
  exactly:

  ```
  mean 22.8
  max 45
  ```

  One check configures, builds and runs the program, and the other confirms that a separate
  `metrics` library, `libmetrics.a`, was built, not one executable compiling both sources.
hints:
  - "`add_library(metrics metrics.c)` then `add_executable(app main.c)`."
  - "`target_link_libraries(app PRIVATE metrics)` links the program to the library."
  - "`target_include_directories(metrics PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})` lets `app` find `metrics.h`."
folder: /home/learner/lab/build-systems/cmake
setup: |
  @include shared/metrics.sh
  metrics_src /home/learner/lab/build-systems/cmake
checks:
  - name: cmake configures, builds and the program prints the metrics
    run: |
      cd /home/learner/lab/build-systems/cmake || exit 1
      cmake -S . -B build >/dev/null 2>&1 || exit 1
      cmake --build build >/dev/null 2>&1 || exit 1
      ./build/app
    expect: |-
      mean 22.8
      max 45
  - name: a separate metrics library target was built
    run: |
      cd /home/learner/lab/build-systems/cmake || exit 1
      cmake -S . -B build >/dev/null 2>&1 || exit 1
      cmake --build build >/dev/null 2>&1 || exit 1
      find build -name 'libmetrics.a' | wc -l
    expect: "1"
solution: |
  cd /home/learner/lab/build-systems/cmake
  cat > CMakeLists.txt <<'CM'
  cmake_minimum_required(VERSION 3.20)
  project(metrics LANGUAGES C)

  set(CMAKE_C_STANDARD 23)
  set(CMAKE_C_STANDARD_REQUIRED ON)

  add_library(metrics metrics.c)
  target_include_directories(metrics PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})

  add_executable(app main.c)
  target_link_libraries(app PRIVATE metrics)
  CM
  cmake -S . -B build
  cmake --build build
  ./build/app
```

````mistakes
A frequent first CMake mistake is declaring the library target but forgetting to link it.
Delete `target_link_libraries(app PRIVATE metrics)` and build again. The program compiles,
because its calls match the header's declarations, but the linker has no library to
resolve them against:

```console
$ cmake --build build
-- Configuring done (0.0s)
-- Generating done (0.0s)
-- Build files have been written to: /home/learner/metrics/build
[ 50%] Built target metrics
[ 75%] Building C object CMakeFiles/app.dir/main.c.o
[100%] Linking C executable app
/usr/bin/aarch64-linux-gnu-ld.bfd: CMakeFiles/app.dir/main.c.o: in function `main':
main.c:(.text+0x4c): undefined reference to `metrics_mean'
/usr/bin/aarch64-linux-gnu-ld.bfd: main.c:(.text+0x6c): undefined reference to `metrics_max'
collect2: error: ld returned 1 exit status
gmake[2]: *** [CMakeFiles/app.dir/build.make:101: app] Error 1
gmake[1]: *** [CMakeFiles/Makefile2:122: CMakeFiles/app.dir/all] Error 2
gmake: *** [Makefile:91: all] Error 2
```

`cmake --build` noticed the edited `CMakeLists.txt` and configured again before building.
The three `gmake` lines are each level of the generated Makefiles giving up in turn. The
error itself is the same `undefined reference` the linker gives when you forget a source on
a `gcc` line, because the definitions live in a library nothing told the program to link.
The fix is the link line, `target_link_libraries(app PRIVATE metrics)`. Building a library
target does not link it into anything by itself, and a program uses it only once you say
so.
````
