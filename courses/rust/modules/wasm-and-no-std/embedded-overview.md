---
id: embedded-overview
title: "Embedded overview"
summary: "A microcontroller has no operating system: your program is the only thing on it, it starts at reset from a table of addresses in flash, and it reaches the hardware by reading and writing registers at fixed addresses. This lesson maps the crates that embedded Rust is built from, the runtime crate, the peripheral access crate generated from the chip's SVD file, the HAL that implements `embedded-hal`'s traits, and the board crate, builds a real Cortex-M program with `cortex-m-rt` and looks inside it without any hardware, writes a driver against `embedded-hal` and tests it on the host with a fake pin, and says what probe-rs, defmt, RTIC and Embassy do once there's a board on the desk."
minutes: 50
objectives:
  - "Say how a microcontroller program starts without an operating system: the vector table, the reset handler, and `memory.x`"
  - "Build a Cortex-M program with `cortex-m-rt`'s `#[entry]` and a panic crate, and look at its sections and vector table with the LLVM tools"
  - "Tell the layers apart: the micro-architecture crate, the peripheral access crate, the HAL, and the board crate"
  - "Write a driver that's generic over `embedded-hal`'s traits, and test it on the host with a type of your own that implements them"
  - "Say what probe-rs flashes and debugs, what defmt and RTT are for, and what RTIC and Embassy add on top of a HAL"
sources:
  - title: "The Embedded Rust Book: Introduction"
    url: https://docs.rust-embedded.org/book/intro/index.html
  - title: "The Embedded Rust Book: Hardware"
    url: https://docs.rust-embedded.org/book/intro/hardware.html
  - title: "The Embedded Rust Book: Tooling"
    url: https://docs.rust-embedded.org/book/intro/tooling.html
  - title: "The Embedded Rust Book: Memory Mapped Registers"
    url: https://docs.rust-embedded.org/book/start/registers.html
  - title: "The Embedded Rust Book: Portability"
    url: https://docs.rust-embedded.org/book/portability/index.html
  - title: "The Embedded Rust Book: Panicking"
    url: https://docs.rust-embedded.org/book/start/panicking.html
  - title: "Crate cortex_m_rt"
    url: https://docs.rs/cortex-m-rt/latest/cortex_m_rt/
  - title: "Crate embedded_hal"
    url: https://docs.rs/embedded-hal/latest/embedded_hal/
  - title: "Crate svd2rust"
    url: https://docs.rs/svd2rust/latest/svd2rust/
  - title: "probe-rs: About probe-rs"
    url: https://probe.rs/docs/
  - title: "The rustc book: thumbv7em-none-eabi and thumbv7em-none-eabihf"
    url: https://doc.rust-lang.org/rustc/platform-support/thumbv7em-none-eabi.html
resources:
  - title: "The Embedonomicon"
    url: https://docs.rust-embedded.org/embedonomicon/
    kind: book
    note: "Builds what `cortex-m-rt` does from nothing: the linker script, the vector table, the reset handler and `.data` and `.bss` set up by hand."
  - title: "Embassy"
    url: https://embassy.dev/
    kind: guide
    note: "An async framework for microcontrollers, with an executor that sleeps the chip between tasks and HALs for the STM32, nRF and RP2040 families."
  - title: "RTIC"
    url: https://rtic.rs/
    kind: guide
    note: "Real-Time Interrupt-driven Concurrency: tasks run from interrupts at fixed priorities, with resources shared between them checked at compile time."
  - title: "defmt"
    url: https://defmt.ferrous-systems.com/
    kind: guide
    note: "A logging framework that sends small indexes over RTT instead of formatted strings, which the host turns back into text."
---
## A program with nothing under it

On a microcontroller, there's no operating system to load your program. The chip has flash, which keeps the program when the power is off, RAM, which doesn't, and peripherals: timers, pins, serial ports. When it powers up or resets, the processor reads two numbers from the start of flash: the address to start the stack at, and the address of the first instruction to run. Everything after that is your program, and it never returns, because there's nothing to return to.

The peripherals are registers at fixed addresses. Writing a number to one address starts a timer; reading another says whether a pin is high. Which addresses those are depends on the chip, and the manufacturer publishes them in the reference manual and in an SVD file, an XML description of every register.

You can't flash a chip from the sandbox, but everything up to that point runs without hardware: building for the chip, and looking inside what you built.

## The tools

Lesson 1 installed the `thumbv7em-none-eabihf` target. The toolchain also has LLVM's tools for looking at programs, for any architecture:

```console runnable
$ export TOOLS="$(rustc --print sysroot)/lib/rustlib/$(uname -m)-unknown-linux-gnu/bin"
$ ls $TOOLS | grep llvm
llvm-ar
llvm-as
llvm-cov
llvm-dis
llvm-link
llvm-nm
llvm-objcopy
llvm-objdump
llvm-profdata
llvm-readobj
llvm-size
llvm-strip
$ rustup target list --installed | grep thumb
thumbv7em-none-eabihf
```

- `rustc --print sysroot` is where the toolchain is installed, and `lib/rustlib/<host>/bin` holds the tools it ships for the machine it runs on. `$(uname -m)` is that machine's architecture, `aarch64` here, so the same line works on an `x86_64` machine. `export` keeps `TOOLS` for the rest of the terminal session.
- `llvm-size`, `llvm-nm`, `llvm-objdump` and `llvm-objcopy` are the ones this lesson uses. They're the `llvm-tools` component, which rustup installs with `rustup component add llvm-tools`. `cargo install cargo-binutils` adds `cargo size` and `cargo objdump`, which the Embedded Rust Book uses: they build the program first, then run the same tools on it.
- `thumbv7em-none-eabihf` names the instruction set, Thumb for an ARMv7E-M core, the Cortex-M4 and M7. `none` is the operating system, and `eabihf` is the ARM calling convention, with floating-point numbers passed in the FPU's registers.

## A Cortex-M program

`~/lab/blink` is a binary for a Cortex-M4 chip, the STM32F303VC that the Embedded Rust Book's Discovery board has:

```console runnable
$ cargo new blink
    Creating binary (application) `blink` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add -q cortex-m-rt panic-halt && cargo add -q cortex-m -F critical-section-single-core
$ sed -n '/dependencies/,$p' Cargo.toml
[dependencies]
cortex-m = { version = "0.7.9", features = ["critical-section-single-core"] }
cortex-m-rt = "0.7.7"
panic-halt = "1.0.0"
$ cat memory.x
MEMORY
{
  /* An STM32F303VC: 256 KiB of flash and 40 KiB of RAM */
  FLASH : ORIGIN = 0x08000000, LENGTH = 256K
  RAM : ORIGIN = 0x20000000, LENGTH = 40K
}
$ cat .cargo/config.toml
[build]
target = "thumbv7em-none-eabihf"

[target.thumbv7em-none-eabihf]
rustflags = ["-C", "link-arg=-Tlink.x"]
$ cat src/main.rs
//! Waits for the SysTick timer to count down once, then stops.

#![no_std]
#![no_main]

use cortex_m::peripheral::{Peripherals, syst};
use cortex_m_rt::entry;
use panic_halt as _;

#[entry]
fn main() -> ! {
    let peripherals = Peripherals::take().unwrap();
    let mut systick = peripherals.SYST;
    systick.set_clock_source(syst::SystClkSource::Core);
    systick.set_reload(1_000);
    systick.clear_current();
    systick.enable_counter();
    while !systick.has_wrapped() {}

    loop {}
}
$ cargo build --release 2>&1 | tail -n 4
   Compiling embedded-hal v1.0.0
   Compiling panic-halt v1.0.0
   Compiling blink v0.1.0 (/home/learner/lab/blink)
    Finished `release` profile [optimized] target(s) in 2.15s
```

- `cortex-m-rt` is the runtime: it provides the vector table, the reset handler that sets up RAM and calls your `main`, and a linker script, `link.x`. `panic-halt` is a panic handler, which `no_std` programs must have, as lesson 2 said: this one loops forever. `cortex-m` is the crate for what every Cortex-M core has, and `critical-section-single-core` tells it how to make a section of code run without interruptions on a chip with one core, by turning interrupts off.
- `memory.x` says where the chip's flash and RAM are and how big they are. `link.x` includes it, so `cortex-m-rt` can place each part of the program: code and constants in `FLASH`, variables and the stack in `RAM`. The numbers come from the chip's datasheet. They're the one file that has to change for another chip.
- `.cargo/config.toml` makes `thumbv7em-none-eabihf` the default target, as lesson 3 did for WASI, and passes `-Tlink.x` to the linker, so it uses `cortex-m-rt`'s script.
- `#![no_main]` says there's no `main` for the standard runtime to call. `#[entry]` marks the function that the reset handler calls instead. It must return `!`, never: the attribute checks that.
- `Peripherals::take()` hands out the core's peripherals once. A second call would return `None`, so two parts of a program can't both own the same timer. `SYST` is the SysTick timer, which every Cortex-M has: it counts down from the reload value, 1000 here, at the core's clock speed, and `has_wrapped` says whether it reached zero.
- The release build takes a couple of seconds.

## Inside the program

```console runnable
$ file target/thumbv7em-none-eabihf/release/blink
target/thumbv7em-none-eabihf/release/blink: ELF 32-bit LSB executable, ARM, EABI5 version 1 (SYSV), statically linked, not stripped
$ $TOOLS/llvm-size -A -x target/thumbv7em-none-eabihf/release/blink | grep -v -E "^\$"
target/thumbv7em-none-eabihf/release/blink  :
section              size         addr
.vector_table       0x400    0x8000000
.text               0x120    0x8000400
.rodata              0x48    0x8000520
.data                   0   0x20000000
.gnu.sgstubs            0    0x8000580
.bss                  0x4   0x20000000
.uninit                 0   0x20000004
.comment             0x8b            0
.ARM.attributes      0x3c            0
Total               0x633
$ $TOOLS/llvm-objdump -s -j .vector_table target/thumbv7em-none-eabihf/release/blink | head -n 6

target/thumbv7em-none-eabihf/release/blink:	file format elf32-littlearm
Contents of section .vector_table:
 8000000 00a00020 01040008 d3040008 1b050008  ... ............
 8000010 d3040008 d3040008 d3040008 00000000  ................
 8000020 00000000 00000000 00000000 d3040008  ................
$ $TOOLS/llvm-nm -n target/thumbv7em-none-eabihf/release/blink | grep -E " (__vector_table|__RESET_VECTOR|Reset|main|SysTick|DefaultHandler|HardFault|__pre_init)\$"
08000000 R __vector_table
08000004 R __RESET_VECTOR
08000400 T Reset
080004c4 T main
080004d2 T DefaultHandler
080004d2 T SysTick
080004d8 T __pre_init
0800051a T HardFault
$ $TOOLS/llvm-objdump -d --no-show-raw-insn target/thumbv7em-none-eabihf/release/blink | grep -A 3 "^[0-9a-f]* <main>:"
080004c4 <main>:
 80004c4:      	push	{r7, lr}
 80004c6:      	mov	r7, sp
 80004c8:      	bl	0x8000458 <_RNvCs1Fc8IwWt5Yc_5blink18___cortex_m_rt_main> @ imm = #-0x74
$ $TOOLS/llvm-objcopy -O binary target/thumbv7em-none-eabihf/release/blink blink.bin && ls -l blink.bin
-rwxr-xr-x 1 learner learner 1384 Oct 16 02:47 blink.bin
$ sed -i 's/40K/20K/' memory.x && cargo build --release 2>&1 | tail -n 1 && $TOOLS/llvm-objdump -s -j .vector_table target/thumbv7em-none-eabihf/release/blink | grep ' 8000000'
    Finished `release` profile [optimized] target(s) in 0.00s
 8000000 00a00020 01040008 d3040008 1b050008  ... ............
$ touch src/main.rs && cargo build --release 2>&1 | tail -n 1 && $TOOLS/llvm-objdump -s -j .vector_table target/thumbv7em-none-eabihf/release/blink | grep ' 8000000'
    Finished `release` profile [optimized] target(s) in 0.02s
 8000000 00500020 01040008 d3040008 1b050008  .P. ............
```

- `file` says it's a 32-bit ARM ELF executable, statically linked: everything it needs is in the file.
- `llvm-size -A` lists the sections, with `-x` for hexadecimal, and their addresses. `.vector_table`, `.text` (the code) and `.rodata` (the constants) start at `0x8000000`, where `memory.x` put `FLASH`. `.data` and `.bss` are at `0x20000000`, the start of `RAM`. `.bss` is 4 bytes of statics that start at zero, among them the flag that lets `Peripherals::take` succeed only once. The reset handler zeroes `.bss` and copies `.data`'s starting values from flash before it calls `main`.
- `llvm-objdump -s -j .vector_table` dumps the bytes of the vector table. Each word is little-endian, its lowest byte first, so `00a00020` is `0x2000a000`: the initial stack pointer, the end of `RAM`, `0x20000000` plus 40 KiB. The stack grows down from there.
- The second word, `01040008`, is `0x08000401`: the address of `Reset` with its lowest bit set, which marks a Thumb function. That's where the processor starts. The next ones are the exception handlers: `0x080004d3` is `DefaultHandler`, and `0x0800051b` is `HardFault`, which runs when something goes badly wrong. The table is `0x400` bytes, 256 addresses: 16 for the core's exceptions, some of them reserved and 0, and 240 for the chip's interrupts, which all go to `DefaultHandler` until a handler is written for them.
- `llvm-nm -n` lists the symbols by address. `SysTick` and `DefaultHandler` have the same address: no `#[exception]` handler was written for the SysTick timer, so it gets the default, which loops forever. `__pre_init` runs before RAM is set up, and does nothing by default.
- `main` is three instructions that call `__cortex_m_rt_main`, your function under the name `#[entry]` gave it, so that nothing else can call it.
- `llvm-objcopy -O binary` writes only the bytes that go into flash: 1384 bytes, `0x400 + 0x120 + 0x48`, the vector table, the code and the constants, starting at `0x8000000`. That's the image a flasher writes. Tools like probe-rs take the ELF file instead, which says where each section goes.
- With 20 KiB of RAM in `memory.x`, the stack should start at `0x20005000`, but `cargo build` finishes without doing anything, and the table still says `0x2000a000`. Cargo rebuilds when the source or `Cargo.toml` changes, and it doesn't know that the linker reads `memory.x`. `touch` updates `src/main.rs`'s time, so Cargo builds and links again, and the first word is `00500020`. A build script that prints `cargo:rerun-if-changed=memory.x` makes Cargo watch the file, and project templates for Cortex-M have one.

## The layers

```console runnable
$ cargo tree -e normal --depth 2
blink v0.1.0 (/home/learner/lab/blink)
├── cortex-m v0.7.9
│   ├── bare-metal v0.2.5
│   ├── bitfield v0.13.2
│   ├── cortex-m-macros v0.7.8 (proc-macro)
│   ├── critical-section v1.2.0
│   ├── embedded-hal v0.2.7
│   ├── embedded-hal v1.0.0
│   └── volatile-register v0.2.2
├── cortex-m-rt v0.7.7
│   └── cortex-m-rt-macros v0.7.7 (proc-macro)
└── panic-halt v1.0.0
$ rustc --print target-list | grep -E "^thumbv(6m|7m|7em|8m\.main)-none-eabi"
thumbv6m-none-eabi
thumbv7em-none-eabi
thumbv7em-none-eabihf
thumbv7m-none-eabi
thumbv8m.main-none-eabi
thumbv8m.main-none-eabihf
```

- `cortex-m` is the micro-architecture crate. The Embedded Rust Book: "Micro-architecture Crate - This sort of crate handles any useful routines common to the processor core your microcontroller is using, as well as any peripherals that are common to all micro-controllers that use that particular type of processor core." SysTick is one, which is why `blink` needs nothing else.
- `volatile-register` and `vcell` are how its register types read and write: every access is volatile, so the compiler can't drop or merge a read of a register whose value the hardware changes. `bare-metal` and `critical-section` are for sharing data with interrupt handlers.
- `cortex-m` depends on both `embedded-hal` 0.2.7 and 1.0.0, to implement both versions' delay traits with SysTick.
- The other targets are the other Cortex-M cores: `thumbv6m` for the Cortex-M0 and M0+, `thumbv7m` for the M3, `thumbv7em` for the M4 and M7, with `eabihf` for the ones with an FPU, and `thumbv8m.main` for the M33. RISC-V microcontrollers have `riscv32` targets.

Above `cortex-m`, each layer is about one chip or board:

- A peripheral access crate, a PAC, like `stm32f3`. The Book: "Peripheral Access Crate (PAC) - This sort of crate is a thin wrapper over the various memory-wrapper registers defined for your particular part-number of micro-controller you are using." `svd2rust` generates it from the SVD file: a type for each peripheral, with a method for each register and field, and a `device` feature that fills the 240 interrupt addresses in the vector table.
- A HAL, a hardware abstraction layer, like `stm32f3xx-hal`, built on the PAC. It configures clocks and pins, and implements `embedded-hal`'s traits, `OutputPin`, `DelayNs`, `I2c`, `SpiBus`, for that chip's peripherals.
- A board crate, like `stm32f3-discovery`, for one development board: the chip's HAL, with its LEDs, buttons and sensors already set up on the right pins.

## Drivers against embedded-hal

A driver for a sensor or a display uses `embedded-hal`'s traits instead of a chip's types, so it works with every HAL that implements them. It also means it can be tested on your machine, with a type of your own that implements them:

```console runnable
$ cargo new -q --lib pulse
$ cargo add -q embedded-hal && sed -n '/dependencies/,$p' Cargo.toml
[dependencies]
embedded-hal = "1.0.0"
$ cat src/lib.rs
//! A driver for any output pin: it only needs `embedded-hal`'s `OutputPin`.

#![cfg_attr(not(test), no_std)]

use embedded_hal::digital::OutputPin;

/// Drives `pin` high, then low again
pub fn pulse<P: OutputPin>(pin: &mut P) -> Result<(), P::Error> {
    pin.set_high()?;
    pin.set_low()
}

#[cfg(test)]
mod tests {
    use super::pulse;
    use core::convert::Infallible;
    use embedded_hal::digital::{ErrorType, OutputPin};

    /// A pin that remembers every level it was set to
    #[derive(Default)]
    struct FakePin {
        levels: Vec<bool>,
    }

    impl ErrorType for FakePin {
        type Error = Infallible;
    }

    impl OutputPin for FakePin {
        fn set_high(&mut self) -> Result<(), Infallible> {
            self.levels.push(true);
            Ok(())
        }

        fn set_low(&mut self) -> Result<(), Infallible> {
            self.levels.push(false);
            Ok(())
        }
    }

    #[test]
    fn goes_high_then_low() {
        let mut pin = FakePin::default();
        pulse(&mut pin).unwrap();
        assert_eq!(pin.levels, [true, false]);
    }
}
$ cargo test -q 2>&1 | grep -E '^(running|test result)'
running 1 test
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ cargo build --target thumbv7em-none-eabihf 2>&1 | tail -n 1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
```

- `#![cfg_attr(not(test), no_std)]` makes the crate `no_std`, except when it's compiled for its tests, which run on the host with `std`, so `FakePin` can use a `Vec`, as lesson 2 did.
- `pulse` takes any `P: OutputPin`. Each method returns a `Result` with the pin's own error type, `P::Error`, so a pin that can fail, on an I/O expander over I2C, say, reports it, and `?` passes it on.
- `ErrorType` is where a pin says what its error type is. `FakePin` can't fail, so it's `Infallible`, the error type with no values.
- The test runs on the host. The same `pulse` builds for `thumbv7em-none-eabihf`: the HAL's pin type is the one that's different.

## Once there's a board

With a board on the desk, connected through a debug probe, a small device that talks to the chip's debug interface:

- probe-rs flashes and debugs. Its documentation: "To be able to download (aka flash) the software from a host system to the target or debug the target with a debugger, the targets debug interface has to be used." `probe-rs run --chip STM32F303VCTx` as the `runner` in `.cargo/config.toml` makes `cargo run` flash the program and print what it logs, as `wasmtime` did for WASI.
- defmt is a logging framework for chips with little flash: the program sends a small index and the values, over RTT, a buffer in the chip's RAM that the probe reads while it runs, and probe-rs on the host turns them back into text.
- RTIC runs tasks from interrupts at fixed priorities, and checks at compile time that the data they share is locked properly. Embassy is an async runtime for microcontrollers: tasks are `async fn`s, and the executor puts the chip to sleep while they all wait.
- The Embedonomicon builds what `cortex-m-rt` did here from nothing, the linker script, the vector table and the reset handler, for the full story.

## Check yourself

```quiz
id: reset
question: "What does a Cortex-M processor do when it comes out of reset?"
options:
  - text: "It reads the initial stack pointer and the reset handler's address from the vector table at the start of flash, and runs the reset handler"
    correct: true
  - text: "It runs the operating system's loader, which calls `main`"
    why: "There's no operating system. The vector table's second word is where it starts: `Reset`, which sets up RAM and calls the `#[entry]` function."
  - text: "It runs the first instruction in flash"
    why: "The first words of flash are addresses, not instructions: `0x2000a000` and `0x08000401` in `blink`."
explain: "`cortex-m-rt` writes the table, from `memory.x` and the handlers in the program."
```

```quiz
id: memory-x
question: "You move `blink` to a chip with 128 KiB of RAM. What has to change?"
options:
  - text: "`memory.x`: the `RAM` length, and the flash's too if it's different. The stack then starts at the new end of RAM"
    correct: true
  - text: "Nothing: the linker asks the chip how much RAM it has"
    why: "The linker runs on your machine, long before the chip is involved. It knows only what `memory.x` says."
  - text: "The target, to one for that chip"
    why: "The target names the core, like `thumbv7em`, not the chip. Every Cortex-M4 chip uses the same one."
explain: "The initial stack pointer is the end of `RAM`: with 40 KiB it was `0x2000a000`."
```

```quiz
id: same-address
question: "`llvm-nm` shows `SysTick` and `DefaultHandler` at the same address. Why?"
options:
  - text: "No `#[exception]` handler was written for SysTick, so its entry in the vector table points at the default handler"
    correct: true
  - text: "SysTick isn't used by the program"
    why: "`main` uses the SysTick timer, by polling `has_wrapped`. Its exception handler is a separate thing, which runs only if the timer's interrupt is turned on."
  - text: "The linker merged two identical functions to save space"
    why: "They're one function with two names: `cortex-m-rt` makes each unhandled exception an alias for `DefaultHandler`."
explain: "`DefaultHandler` loops forever, like `panic-halt`."
```

```quiz
id: layers
question: "Which crate implements `embedded-hal`'s `OutputPin` for an STM32F3's pins?"
options:
  - text: "The HAL, `stm32f3xx-hal`, which builds on the PAC's register types"
    correct: true
  - text: "The PAC, `stm32f3`, which `svd2rust` generates"
    why: "The PAC is a thin layer over the registers, generated from the SVD file. It doesn't know about `embedded-hal`."
  - text: "`cortex-m`"
    why: "`cortex-m` is for what every Cortex-M core has, like SysTick. Pins are the chip's, not the core's."
explain: "A board crate sits above the HAL, with the board's pins already set up."
```

```quiz
id: generic-driver
question: "Why write a driver as `fn pulse<P: OutputPin>(pin: &mut P)` instead of for one HAL's pin type?"
options:
  - text: "It works with every HAL that implements the trait, and it can be tested on the host with a fake pin"
    correct: true
  - text: "It runs faster, because the trait's methods are inlined"
    why: "A generic is compiled for each type it's used with, as fast as the concrete one, but that isn't the reason. The reason is that it isn't tied to one chip."
  - text: "`no_std` crates can't name a HAL's types"
    why: "They can, by depending on the HAL. Then the driver would only work on that chip."
explain: "`P::Error` lets each pin report its own errors, and `Infallible` is the type for a pin that can't fail."
```

```quiz
id: probe
question: "What's probe-rs for?"
options:
  - text: "Flashing a program into a chip and debugging it through a debug probe, and showing what the program logs over RTT"
    correct: true
  - text: "Simulating a chip on your machine"
    why: "It talks to real hardware through the chip's debug interface. QEMU can emulate some Cortex-M boards."
  - text: "Generating a PAC from an SVD file"
    why: "That's `svd2rust`."
explain: "As the `runner` in `.cargo/config.toml`, it makes `cargo run` flash the program and run it."
```

## Practice

```task
id: hal-blink
title: A blink driver for any HAL
goal: |
  `~/lab/led` is a `no_std` library that depends on `embedded-hal` 1.0. Write the function it's for, in `src/lib.rs`:

  ```rust
  pub fn blink<P: OutputPin, D: DelayNs>(pin: &mut P, delay: &mut D, times: u32, ms: u32) -> Result<(), P::Error>
  ```

  - It blinks the LED on `pin` `times` times: each time, it sets the pin high, waits `ms` milliseconds, sets it low, and waits `ms` milliseconds again.
  - If setting the pin fails, it returns that error at once, without waiting.
  - It builds for `thumbv7em-none-eabihf`, and stays `no_std` there.
  - It has a test of its own, with a fake pin and a fake delay that implement the traits, and `cargo test` passes.
hints:
  - "`use embedded_hal::{delay::DelayNs, digital::OutputPin};`. `DelayNs` has `delay_ms(&mut self, ms: u32)`, which returns nothing."
  - "`pin.set_high()?` returns the pin's error from `blink`, because `blink` returns `Result<(), P::Error>`."
  - "A fake implements `ErrorType` with `type Error = Infallible;` and `OutputPin`'s `set_high` and `set_low`. A fake delay only has to implement `delay_ns(&mut self, ns: u32)`: the other methods call it."
  - "`#![cfg_attr(not(test), no_std)]` lets the tests use `Vec` to record what happened."
folder: /home/learner/lab/led
setup: |
  if [ ! -e /home/learner/lab/led/Cargo.toml ]; then
    mkdir -p /home/learner/lab/led/src
    cd /home/learner/lab/led
    printf '[package]\nname = "led"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nembedded-hal = "1.0.0"\n' > Cargo.toml
    printf '//! Blinking an LED on any pin that implements `embedded-hal`'"'"'s `OutputPin`.\n\n#![cfg_attr(not(test), no_std)]\n' > src/lib.rs
  fi
checks:
  - name: "It builds for `thumbv7em-none-eabihf`, with no `std`"
    run: |
      cd /home/learner/lab/led || exit 0
      grep -q 'no_std' src/lib.rs && echo "it says no_std" || echo "src/lib.rs doesn't say no_std"
      cargo build -q --offline --target thumbv7em-none-eabihf 2>/var/tmp/led.err && echo "builds for thumbv7em-none-eabihf" || echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/led.err)"
    expect: "it says no_std\nbuilds for thumbv7em-none-eabihf"
    timeout: 180
  - name: "It has a fake pin, and its tests pass"
    run: |
      cd /home/learner/lab/led || exit 0
      grep -q -E 'impl[^{]*OutputPin for' src/lib.rs && echo "a type implements OutputPin" || echo "no type in src/lib.rs implements OutputPin"
      cargo test -q --offline > /var/tmp/led.out 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/led.out)"
      grep -q -E '^test result: ok\. [1-9]' /var/tmp/led.out && echo "it has a test" || echo "it has no tests"
    expect: "a type implements OutputPin\ntests pass\nit has a test"
    timeout: 180
  - name: "`blink` sets the pin and waits, `times` times"
    run: |
      rm -rf /var/tmp/led-probe && mkdir -p /var/tmp/led-probe/tests
      cp -R /home/learner/lab/led/Cargo.toml /home/learner/lab/led/src /var/tmp/led-probe/ 2>/dev/null
      cat > /var/tmp/led-probe/tests/probe.rs <<'RS'
      use core::convert::Infallible;
      use embedded_hal::{delay::DelayNs, digital::{ErrorType, OutputPin}};
      use std::{cell::RefCell, rc::Rc};
      type Log = Rc<RefCell<Vec<String>>>;
      struct Pin(Log);
      struct Delay(Log);
      impl ErrorType for Pin { type Error = Infallible; }
      impl OutputPin for Pin {
          fn set_high(&mut self) -> Result<(), Infallible> { self.0.borrow_mut().push("high".into()); Ok(()) }
          fn set_low(&mut self) -> Result<(), Infallible> { self.0.borrow_mut().push("low".into()); Ok(()) }
      }
      impl DelayNs for Delay {
          fn delay_ns(&mut self, ns: u32) { self.0.borrow_mut().push(format!("wait {}ms", ns / 1_000_000)); }
          fn delay_ms(&mut self, ms: u32) { self.0.borrow_mut().push(format!("wait {ms}ms")); }
      }
      fn run(times: u32, ms: u32) -> String {
          let log: Log = Default::default();
          led::blink(&mut Pin(log.clone()), &mut Delay(log.clone()), times, ms).unwrap();
          let events = log.borrow().join(" ");
          if events.is_empty() { "(nothing)".into() } else { events }
      }
      #[test]
      fn probe() {
          let out = format!("{}\n{}\n", run(2, 250), run(0, 100));
          std::fs::write("/var/tmp/led-events.txt", out).unwrap();
      }
      RS
      cd /var/tmp/led-probe && rm -f /var/tmp/led-events.txt
      cargo test -q --offline --test probe --target-dir /var/tmp/led-target > /var/tmp/led-probe.out 2>&1 || echo "blink can't be called as asked: $(grep -m 1 -E '^error|panicked' /var/tmp/led-probe.out)"
      cat /var/tmp/led-events.txt 2>/dev/null
    expect: "high wait 250ms low wait 250ms high wait 250ms low wait 250ms\n(nothing)"
    timeout: 240
  - name: "A pin that fails stops it at once, with the pin's error"
    run: |
      cd /var/tmp/led-probe 2>/dev/null || { echo "no probe crate"; exit 0; }
      cat > tests/fails.rs <<'RS'
      use embedded_hal::{delay::DelayNs, digital::{Error, ErrorKind, ErrorType, OutputPin}};
      #[derive(Debug, PartialEq)]
      struct Broken;
      impl Error for Broken { fn kind(&self) -> ErrorKind { ErrorKind::Other } }
      struct Pin;
      struct Delay(u32);
      impl ErrorType for Pin { type Error = Broken; }
      impl OutputPin for Pin {
          fn set_high(&mut self) -> Result<(), Broken> { Err(Broken) }
          fn set_low(&mut self) -> Result<(), Broken> { Err(Broken) }
      }
      impl DelayNs for Delay {
          fn delay_ns(&mut self, _: u32) { self.0 += 1; }
          fn delay_ms(&mut self, _: u32) { self.0 += 1; }
      }
      #[test]
      fn fails() {
          let mut delay = Delay(0);
          let result = led::blink(&mut Pin, &mut delay, 3, 10);
          std::fs::write("/var/tmp/led-fails.txt", format!("{result:?}, waited {} times\n", delay.0)).unwrap();
      }
      RS
      rm -f /var/tmp/led-fails.txt
      cargo test -q --offline --test fails --target-dir /var/tmp/led-target > /var/tmp/led-fails.out 2>&1 || echo "the test didn't run: $(grep -m 1 -E '^error|panicked' /var/tmp/led-fails.out)"
      cat /var/tmp/led-fails.txt 2>/dev/null
    expect: "Err(Broken), waited 0 times"
    timeout: 240
solution: |
  cd /home/learner/lab/led
  cat > src/lib.rs <<'RS'
  //! Blinking an LED on any pin that implements `embedded-hal`'s `OutputPin`.

  #![cfg_attr(not(test), no_std)]

  use embedded_hal::{delay::DelayNs, digital::OutputPin};

  /// Blinks the LED on `pin` `times` times, `ms` milliseconds on and `ms` off
  pub fn blink<P: OutputPin, D: DelayNs>(
      pin: &mut P,
      delay: &mut D,
      times: u32,
      ms: u32,
  ) -> Result<(), P::Error> {
      for _ in 0..times {
          pin.set_high()?;
          delay.delay_ms(ms);
          pin.set_low()?;
          delay.delay_ms(ms);
      }
      Ok(())
  }

  #[cfg(test)]
  mod tests {
      use super::blink;
      use core::convert::Infallible;
      use embedded_hal::{
          delay::DelayNs,
          digital::{ErrorType, OutputPin},
      };

      /// A pin that remembers every level it was set to
      #[derive(Default)]
      struct FakePin {
          levels: Vec<bool>,
      }

      impl ErrorType for FakePin {
          type Error = Infallible;
      }

      impl OutputPin for FakePin {
          fn set_high(&mut self) -> Result<(), Infallible> {
              self.levels.push(true);
              Ok(())
          }

          fn set_low(&mut self) -> Result<(), Infallible> {
              self.levels.push(false);
              Ok(())
          }
      }

      /// A delay that adds up how long it was asked to wait
      #[derive(Default)]
      struct FakeDelay {
          total_ns: u64,
      }

      impl DelayNs for FakeDelay {
          fn delay_ns(&mut self, ns: u32) {
              self.total_ns += u64::from(ns);
          }
      }

      #[test]
      fn blinks_twice() {
          let (mut pin, mut delay) = (FakePin::default(), FakeDelay::default());
          blink(&mut pin, &mut delay, 2, 100).unwrap();
          assert_eq!(pin.levels, [true, false, true, false]);
          assert_eq!(delay.total_ns, 400_000_000);
      }
  }
  RS
  cargo test
  cargo build --target thumbv7em-none-eabihf
```

```task
id: memory-map
title: Another chip
goal: |
  `~/lab/f411` is a Cortex-M4 program for an STM32F411, and it doesn't link: it has no `memory.x`. The STM32F411CE has 512 KiB of flash at `0x08000000`, and 128 KiB of RAM at `0x20000000`. Write its `memory.x`, so that:

  - `cargo build --release` builds `target/thumbv7em-none-eabihf/release/f411`.
  - The vector table's first word, the initial stack pointer, is the end of the chip's RAM.
  - The program is in flash, and its statics are in RAM.

  Then look at the vector table yourself, with `llvm-objdump` from the toolchain.
hints:
  - "Copy the layout of `~/lab/blink/memory.x` from the lesson: a `MEMORY` block with a `FLASH` and a `RAM` line, each with an `ORIGIN` and a `LENGTH`."
  - "`LENGTH` takes `K` for KiB. 128 KiB is `0x20000` bytes, so RAM ends at `0x20020000`."
  - "The linker error says it can't find `memory.x`: it's looked for in the package's directory, next to `Cargo.toml`."
  - "After a build that worked, Cargo doesn't link again when only `memory.x` changes: `touch src/main.rs` first."
  - "`$TOOLS/llvm-objdump -s -j .vector_table target/thumbv7em-none-eabihf/release/f411 | head -n 3`, with `TOOLS` set as in the lesson. Read each word with its bytes reversed."
folder: /home/learner/lab/f411
setup: |
  if [ ! -e /home/learner/lab/f411/Cargo.toml ]; then
    mkdir -p /home/learner/lab/f411/src /home/learner/lab/f411/.cargo
    cd /home/learner/lab/f411
    printf '[package]\nname = "f411"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\ncortex-m = { version = "0.7.9", features = ["critical-section-single-core"] }\ncortex-m-rt = "0.7.7"\npanic-halt = "1.0.0"\n' > Cargo.toml
    printf '[build]\ntarget = "thumbv7em-none-eabihf"\n\n[target.thumbv7em-none-eabihf]\nrustflags = ["-C", "link-arg=-Tlink.x"]\n' > .cargo/config.toml
    cat > src/main.rs <<'RS'
  //! Counts forever, in a static that a debugger can watch.

  #![no_std]
  #![no_main]

  use core::sync::atomic::{AtomicU32, Ordering};
  use cortex_m_rt::entry;
  use panic_halt as _;

  static COUNT: AtomicU32 = AtomicU32::new(0);

  #[entry]
  fn main() -> ! {
      loop {
          COUNT.fetch_add(1, Ordering::Relaxed);
      }
  }
  RS
  fi
checks:
  - name: "It builds"
    run: |
      cd /home/learner/lab/f411 || exit 0
      cargo build -q --offline --release 2>/var/tmp/f411.err && echo built || echo "the build fails: $(grep -m 1 -o -E 'cannot find linker script memory.x|error: .{0,80}' /var/tmp/f411.err)"
    expect: "built"
    timeout: 180
  - name: "The stack starts at the end of the RAM"
    run: |
      cd /home/learner/lab/f411 || exit 0
      T="$(rustc --print sysroot)/lib/rustlib/$(uname -m)-unknown-linux-gnu/bin"
      "$T/llvm-objdump" -s -j .vector_table target/thumbv7em-none-eabihf/release/f411 2>/dev/null | awk '$1 == "8000000" { w = $2; print "initial stack pointer 0x" substr(w, 7, 2) substr(w, 5, 2) substr(w, 3, 2) substr(w, 1, 2) }'
    expect: "initial stack pointer 0x20020000"
    timeout: 60
  - name: "The code is in flash, and the statics in RAM"
    run: |
      cd /home/learner/lab/f411 || exit 0
      T="$(rustc --print sysroot)/lib/rustlib/$(uname -m)-unknown-linux-gnu/bin"
      "$T/llvm-nm" target/thumbv7em-none-eabihf/release/f411 2>/dev/null | awk '$3 == "Reset" { print "Reset at 0x" substr($1, 1, 4) "…" } $3 ~ /COUNT/ { print "COUNT at 0x" substr($1, 1, 4) "…" }' | sort
    expect: "COUNT at 0x2000…\nReset at 0x0800…"
    timeout: 60
solution: |
  cd /home/learner/lab/f411
  cat > memory.x <<'T'
  MEMORY
  {
    /* An STM32F411CE: 512 KiB of flash and 128 KiB of RAM */
    FLASH : ORIGIN = 0x08000000, LENGTH = 512K
    RAM : ORIGIN = 0x20000000, LENGTH = 128K
  }
  T
  cargo build --release
  export TOOLS="$(rustc --print sysroot)/lib/rustlib/$(uname -m)-unknown-linux-gnu/bin"
  $TOOLS/llvm-objdump -s -j .vector_table target/thumbv7em-none-eabihf/release/f411 | head -n 3
```
