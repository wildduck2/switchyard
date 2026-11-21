---
id: dlopen
title: Plugins with dlopen
summary: "dlopen loads a shared object while the program runs and dlsym looks up a function in it by name, the basis of a plugin system. A constructor marked __attribute__((constructor)) runs when the object loads, before main or on dlopen."
minutes: 17
objectives:
  - Load a shared object at run time with dlopen and call into it with dlsym
  - Handle a load or lookup failure with dlerror
  - Write a constructor that runs when an object loads, and say when it runs relative to main
sources:
  - title: "dlopen(3), dlsym(3), dlerror(3)"
    url: https://man7.org/linux/man-pages/man3/dlopen.3.html
  - title: "GCC: Common Function Attributes (constructor)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Common-Function-Attributes.html
  - title: "ld.so(8)"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
resources:
  - title: "dlopen(3) examples"
    url: https://man7.org/linux/man-pages/man3/dlmopen.3.html
    kind: reference
    note: The manual's worked plugin example and the dlmopen namespace variant.
---

So far the loader did its work before `main`. It read the `NEEDED` list and mapped
every library at startup. `dlopen` moves that power into your program's own hands. It
loads a shared object while the program runs, from a path you choose, and `dlsym` looks
up a symbol in it by name and hands you a pointer you can call. A program can thus load
code it had never heard of at build time, which is the idea of a plugin. The host
program and the plugin are compiled separately and meet only at run time. These are the
function pointers of [[pointers]] put to work across a library boundary.

`host.c` takes a plugin path, loads it, and calls a known function in it:

```c
#include <stdio.h>
#include <dlfcn.h>

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s PLUGIN.so\n", argv[0]); return 1; }

    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }

    int (*run)(int) = dlsym(h, "plugin_run");
    if (!run) { fprintf(stderr, "dlsym: %s\n", dlerror()); return 1; }

    printf("plugin_run(21) = %d\n", run(21));
    dlclose(h);
    return 0;
}
```

Four calls carry the whole API, declared in `<dlfcn.h>`:

- `dlopen(path, flag)` maps the shared object and returns a handle, or `NULL` on
  failure. `RTLD_NOW` resolves the plugin's own undefined symbols immediately, and
  `RTLD_LAZY` defers them. Since glibc 2.34 the `dl*` functions are in libc itself, so
  no `-ldl` is needed, and on older systems you link `-ldl`.
- `dlsym(handle, "name")` returns the address of that symbol in the loaded object, or
  `NULL` if it has no such symbol. Assigning it to a function pointer converts it, and
  C allows that conversion here because POSIX requires it to work.
- `dlerror()` returns the text of the last failure, and clears it.
- `dlclose(handle)` unmaps the object when you are done.

## A plugin

The plugin, `double.c`, is an ordinary shared object that defines `plugin_run`. It also
prints when it loads, which the next section explains:

```c
#include <stdio.h>

__attribute__((constructor))
static void on_load(void) {
    printf("[plugin loaded]\n");
}

int plugin_run(int x) {
    return x * 2;
}
```

Build the host and the plugin separately. The host does not name the plugin at build
time. It receives the path at run time. On an Arm host, build both with
`x86_64-linux-gnu-gcc` and run `cy-x86 ./host ./double.so`, or build natively, and the
output is the same:

```console
$ gcc -std=c23 -Wall -Wextra host.c -o host
$ gcc -std=c23 -Wall -Wextra -fPIC -shared double.c -o double.so
$ ./host ./double.so
[plugin loaded]
plugin_run(21) = 42
```

`dlopen` mapped `double.so`, `dlsym` found `plugin_run`, and the host called it through
the pointer to get `42`. You could write a second plugin that squares its input, build
it as `square.so`, and `./host ./square.so` would run that instead, with the host
untouched. That is a plugin system in twenty lines.

## Constructors run on load

Notice `[plugin loaded]` printed before the result, without the host ever calling
`on_load`. The `__attribute__((constructor))` marker makes a function run automatically
when its object is loaded, at startup for a library on the `NEEDED` list, or at
`dlopen` time for one loaded this way. A matching `destructor` runs at unload. The
pointers live in the `.init_array` and `.fini_array` sections you saw in the ELF
lesson, which the loader walks.

In a plain executable, constructors run before `main` and destructors after it, as
`ctor.c` shows:

```c
#include <stdio.h>
__attribute__((constructor)) static void setup(void)    { puts("constructor"); }
__attribute__((destructor))  static void teardown(void) { puts("destructor"); }
int main(void) { puts("main"); return 0; }
```

```console
$ gcc -std=c23 -Wall -Wextra ctor.c -o ctor
$ ./ctor
constructor
main
destructor
$ readelf -S ctor | grep -E 'init_array|fini_array'
  [21] .init_array       INIT_ARRAY       0000000000003da8  00002da8
  [22] .fini_array       FINI_ARRAY       0000000000003db8  00002db8
```

`readelf -S` prints two lines per section and `grep` keeps the first, so the sizes are
on the lines it dropped. With `readelf -SW` each array is `0x10` bytes, two 8-byte
pointers, one to the C runtime's own setup or teardown function and one to yours. Constructors are how a
library initializes itself, to register a plugin, open a log or set up a table, without
the program having to call an init function. The cost is that the code runs before
`main`, where there is no way to return an error, so a constructor that can fail has to
signal it some other way.

## Handle failure

`dlsym` on a symbol the plugin lacks returns `NULL`, and `dlerror` says why. `bad.c`
defines `other`, not `plugin_run`:

```c
int other(int x) { return x + 1; }
```

The host above checks for it:

```console
$ gcc -std=c23 -fPIC -shared bad.c -o bad.so
$ ./host ./bad.so
dlsym: ./bad.so: undefined symbol: plugin_run
```

Because `dlopen` and `dlsym` report failure in their return value instead of by
crashing, a plugin host can reject a bad plugin cleanly and carry on. Always check the
handle and the symbol pointer. A `dlsym` result called without checking is a `NULL`
function pointer and a crash.

```quiz
id: dlopen-vs-needed
question: "What does `dlopen(\"./plugin.so\", RTLD_NOW)` let a program do that a `NEEDED` dynamic dependency does not?"
options:
  - text: Load a shared object chosen at run time, a path in a variable, instead of one named at build time, and get a handle to look symbols up in.
    correct: true
    why: "`dlopen` is run-time loading under program control, while `NEEDED` libraries are fixed at link time and mapped at startup."
  - text: Run the library's code faster.
    why: Speed is not the point. `dlopen` is about when and which library loads, decided at run time.
  - text: Avoid needing the library to be position-independent.
    why: A `dlopen`ed object is still a `.so` and still built `-fPIC`, so nothing changes there.
  - text: Call `static` functions inside the library.
    why: "`dlsym` finds exported symbols, and a `static` function is not exported and cannot be looked up."
explain: "`dlopen` and `dlsym` move library loading into the running program, so a host can load plugins it never knew about at build time and call into them by name."
```

```quiz
id: constructor-order
question: |
  A program defines `__attribute__((constructor)) void a(void){ puts("A"); }`,
  `__attribute__((destructor)) void z(void){ puts("Z"); }`, and `int main(void){ puts("M"); }`.
  What does it print?
options:
  - text: |
      A
      M
      Z
    correct: true
    why: The constructor runs before main, main runs, then the destructor runs at exit.
  - text: |
      M
      A
      Z
    why: A constructor runs before main, not after, which is the point of the attribute.
  - text: |
      A
      Z
      M
    why: The destructor runs at program exit, after main returns, not before it.
  - text: |
      M
      only
    why: Both the constructor and destructor run automatically, and the loader calls them through `.init_array` and `.fini_array`.
explain: "`constructor` functions run before `main`, through `.init_array`, and `destructor` functions after it, through `.fini_array`. Here that is A, then M, then Z."
```

## Write a plugin the host loads

```task
id: write-plugin
title: Build a plugin that dlopen loads at run time
goal: |
  In `~/lab/linkers-loaders-and-elf/dlopen`, `host.c` is written. It `dlopen`s the `.so`
  path you pass, `dlsym`s `plugin_run`, and calls `plugin_run(21)`. Build the host and
  write a plugin:

  - build the host with `gcc -std=c23 host.c -o host`
  - write `double.c` defining `int plugin_run(int x)` that returns `x * 2`, with a
    `__attribute__((constructor))` that prints `[plugin loaded]`
  - build it with `gcc -std=c23 -fPIC -shared double.c -o double.so`, then run
    `./host ./double.so`

  One check runs the host on your plugin and expects the constructor line then
  `plugin_run(21) = 42`, and another confirms `double.so` exports `plugin_run`. The
  checks run `./host` directly, so build with plain `gcc`.
hints:
  - "`plugin_run` must be a non-`static` global so `dlsym` can find it."
  - "A `__attribute__((constructor))` function runs when the plugin is dlopened, before `plugin_run` is called."
  - "Build the plugin with `-fPIC -shared`, and the host takes the path as its argument."
folder: /home/learner/lab/linkers-loaders-and-elf/dlopen
setup: |
  mkdir -p /home/learner/lab/linkers-loaders-and-elf/dlopen
  cd /home/learner/lab/linkers-loaders-and-elf/dlopen
  [ -f host.c ] || cat > host.c <<'C'
  #include <stdio.h>
  #include <dlfcn.h>

  int main(int argc, char **argv) {
      if (argc < 2) { fprintf(stderr, "usage: %s PLUGIN.so\n", argv[0]); return 1; }

      void *h = dlopen(argv[1], RTLD_NOW);
      if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }

      int (*run)(int) = dlsym(h, "plugin_run");
      if (!run) { fprintf(stderr, "dlsym: %s\n", dlerror()); return 1; }

      printf("plugin_run(21) = %d\n", run(21));
      dlclose(h);
      return 0;
  }
  C
checks:
  - name: the host loads the plugin, the constructor runs, and the call returns 42
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/dlopen
      ./host ./double.so
    expect: |-
      [plugin loaded]
      plugin_run(21) = 42
  - name: the plugin exports plugin_run
    run: nm -D /home/learner/lab/linkers-loaders-and-elf/dlopen/double.so 2>/dev/null | grep -c ' T plugin_run'
    expect: "1"
solution: |
  cd /home/learner/lab/linkers-loaders-and-elf/dlopen
  gcc -std=c23 -Wall -Wextra host.c -o host
  cat > double.c <<'C'
  #include <stdio.h>

  __attribute__((constructor))
  static void on_load(void) {
      printf("[plugin loaded]\n");
  }

  int plugin_run(int x) {
      return x * 2;
  }
  C
  gcc -std=c23 -Wall -Wextra -fPIC -shared double.c -o double.so
  ./host ./double.so
```

````mistakes
The commonest `dlopen` crash is calling a `dlsym` result without checking it:

```console
$ ./host ./bad.so
dlsym: ./bad.so: undefined symbol: plugin_run
```

The host above prints this and exits because it tested the pointer. `host_unchecked.c`
is the same host with the `if (!run)` line deleted, so `run` is `NULL`, and `run(21)`
jumps to address zero:

```console
$ gcc -std=c23 -Wall -Wextra host_unchecked.c -o host_unchecked
$ ./host_unchecked ./bad.so
[1]    104392 segmentation fault  ./host_unchecked ./bad.so
```

That last line is zsh reporting how the program died, with its process ID. This run is
a native build on an Arm host, and an x86-64 build dies the same way. Always compare the
`dlopen` handle and every `dlsym` pointer against `NULL` and read `dlerror()` on
failure. A second trap is that `dlsym` finds only exported symbols, so a plugin's entry
point must be a non-`static` global, and a plugin built with `-fvisibility=hidden`, as
in the interposition lesson, must mark it `visibility("default")` or `dlsym` will not
find it.
````
