# A learner account with sudo in the Linux sandbox

## What the learner asked for

> why in linux i am not able to use sudo and stuff ?? … make me full two profiles admin and the user mode so it's clean pro env

Today every shell in the Linux sandbox is root. The prompt only says `learner`, so `sudo` is not installed and is not needed. The learner wants the machine to feel like a real Ubuntu workstation instead. They work as a normal user, become root with `sudo` when a task needs it, and can open a root terminal directly.

Their choice, from three options: **learner + sudo**.

## The result

```text
Terminal  [ User ▾ ]
learner@node1:~/lab$ apt install htop
E: Could not open lock file /var/lib/dpkg/lock-frontend - open (13: Permission denied)
learner@node1:~/lab$ sudo apt install htop
…
learner@node1:~/lab$ sudo -i
root@node1:~#

Terminal  [ Admin ▾ ]
root@node1:~#
```

- **The learner:** the user `learner`, uid 1000, home `/home/learner`, shell bash. It belongs to `sudo` and to `docker`.
- **`sudo`:** it needs no password, because it is the learner's own sandbox and a check must be able to run `sudo -n`. `sudo -i` opens a root shell.
- **The lab:** `~/lab`, which is `/home/learner/lab`, owned by the learner.
- **The prompts:** Ubuntu's, `learner@node1:~/lab$` and `root@node1:~#`. The rule that shows root as `learner` goes.
- **The terminal:** the panel has a User/Admin switch. User opens a login shell as the learner in `~`. Admin opens a login shell as root in `/root`. The switch shows which one the panel runs.
- **VS Code:** it runs as the learner, so its terminal is the learner's, and files saved in it belong to the learner.

## Where it applies

**The `linux` profile and its add-ons, Docker and Rust, and so the Rust course.** The `docker` profile, and the Docker course on it, stay root as they are. That course moves to the learner when it comes onto the Linux base, with its own plan: its lessons have 4,630 `/root/lab` paths and many root-only steps.

A profile names its user with a new field, `user: learner`. Its home is `/home/<user>`. A profile without the field, such as `docker`, runs everything as root, as now, and its terminal has no switch.

## What runs as whom

| What | User | Why |
|---|---|---|
| Terminal, User | learner | the learner's own shell |
| Terminal, Admin | root | the switch's other side |
| A lesson's checks and setup steps (`exec`) | learner | a check that builds in the learner's project must not leave root's files in it; a root-only check says `sudo` |
| A lesson's file writes (`write`) | root, then owned by the learner under `/home/learner` | a setup can write to `/etc` too |
| The profile's `workdir` | created by the learner | it is the learner's folder |
| Add-on scripts, the reset, readiness, the sweep | root | the machine's own work |
| VS Code's server | learner | its files and terminal are the learner's |
| VS Code's gate | root | it reads the token and serves the fonts; nothing of the learner's |

`exec`, `write` and `term.open` take the user from the profile. `term.open` gains `as: "user" | "root"`, and the profile info gains `user`, so the page shows the switch only where there is one. The protocol becomes version 5.

## The base

- **The account:** its `prepare` creates the group `docker` and the user `learner`, in `sudo` and `docker`. The group exists before the Docker add-on, so a terminal opened before Docker comes on can use it at once: a process has only the groups it started with, and an add-on cannot add one to it.
- **`sudo`:** the base installs it, with `/etc/sudoers.d/learner` (`learner ALL=(ALL:ALL) NOPASSWD: ALL`, mode 440).
- **The editor:** `sandbox-editor` starts the server as the learner, with its data in `/home/learner/.openvscode-server` and the machine settings there. `/opt/vscode-extensions` and the token file belong to the learner, and `vsix` runs the extension CLI as the learner. The server rewrites the extension list itself, so a root-owned list would fail.
- **The reset:** `sandbox-reset` empties `~/lab` and `/tmp`, and stops the learner's processes as it stops them now. `/root/lab` no longer exists.
- **The shell setup:** `/etc/profile.d/switchyard.sh` keeps the motd and the alias, and sets Ubuntu's colored prompt for every user.

## The add-ons

- **Rust:**
  - `rustup`, Cargo and Miri's sysroot go in the learner's home (`~/.rustup`, `~/.cargo`, `~/.cache/miri`), where rustup puts them on a workstation. The install runs those steps as the learner, with `runuser -u learner --`.
  - The stash keeps those paths, and tar restores their owner.
  - The links in `/usr/local/bin` stay, so a check finds the tools without a login shell.
  - The graders' cache, `/var/cache/sy-grade`, belongs to the learner.
  - `rust-analyzer.server.path` is `/home/learner/.cargo/bin/rust-analyzer`.
- **Docker:**
  - The learner uses `docker` without `sudo` through the `docker` group.
  - Controlling the daemon needs root: `sudo sandbox-dockerd restart`. Run without root, `sandbox-dockerd` says to use `sudo`.
  - Its remove also deletes the learner's `~/.docker`.
- **Both:** the clean test runs again for each. Turned on and then off, the machine is as it was, byte for byte.

## The Rust course

- **Paths:** `/root/lab` becomes `/home/learner/lab` in commands and checks, and `~/lab` in prose.
- **The checks:** they run as the learner. A step that needs root says `sudo`.
- **The outputs:** the add-ons plan's Task 14 captures them again, already as the learner.

## Order

This plan runs after the add-ons plan's Task 12 and before its Task 13. Tasks 13–16 then run on the learner base: the verify, the Rust lessons, the docs and the cleanup. Where their text says `/root/lab` or root's shell, they follow this spec, and the ledger records each ruling.

## Tests

- **Units:**
  - the profile's `user` (kit);
  - the user, `HOME` and working folder of each kind of exec, and the owner of a written file (runner, with its fake Docker);
  - `term.open`'s `as` (protocol);
  - the switch (web).
- **In a node:**
  - `id learner`;
  - `sudo -n true` as the learner;
  - the two prompts;
  - the owner of a file `write` puts in `~/lab`;
  - the user VS Code's server runs as;
  - `docker ps` as the learner in a terminal opened before Docker came on;
  - `cargo new` and `sy-build` in `~/lab` as the learner, with nothing of root's left in the project;
  - the clean test for each add-on.

## What would bite first

1. **A file the runner puts in the learner's home owned by root:** the learner's next save or build fails with `Permission denied`.
2. **A check that builds as root in the learner's project:** it leaves a root-owned `target/`, and the learner's next `cargo build` fails.
3. **VS Code's server as the learner, with a file root wrote:** the extension list or the settings cannot be rewritten.
4. **`sudo` that asks for a password in a check:** the check waits until it times out.
5. **A terminal opened before an add-on:** it lacks what a new login shell gets. The `docker` group exists from the start, and the links in `/usr/local/bin` cover the `PATH`.

## Not in this plan

- the Docker course on the learner;
- a password for `sudo`;
- more than one learner account;
- a root password.
