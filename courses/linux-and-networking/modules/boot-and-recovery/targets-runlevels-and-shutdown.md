---
id: targets-runlevels-and-shutdown
title: "Targets, runlevels and shutdown"
summary: "What a machine is aiming for when it boots: systemd's rescue, multi-user and graphical targets, moving between them and setting the default, how they map to runlevels, stopping and restarting with systemctl and shutdown, warning users with wall, holding a shutdown off with systemd-inhibit, and who handles the power button."
minutes: 35
objectives:
  - Say what a target is, and name the rescue, multi-user and graphical targets
  - Switch target with `systemctl isolate`, and set the default with `systemctl set-default`
  - Map targets to runlevels, and read the current runlevel
  - Stop, halt and reboot with `systemctl`, `shutdown`, `halt`, `poweroff` and `reboot`, and schedule and cancel a shutdown
  - Warn logged-in users with `wall` and with `shutdown`'s message
  - Hold a shutdown off with `systemd-inhibit`, and set what the power button does, as `acpid` used to
sources:
  - title: "systemd.target(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.target.5.html
  - title: "systemd.special(7)"
    url: https://man7.org/linux/man-pages/man7/systemd.special.7.html
  - title: "systemctl(1)"
    url: https://man7.org/linux/man-pages/man1/systemctl.1.html
  - title: "shutdown(8)"
    url: https://man7.org/linux/man-pages/man8/shutdown.8.html
  - title: "wall(1)"
    url: https://man7.org/linux/man-pages/man1/wall.1.html
  - title: "systemd-inhibit(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-inhibit.1.html
  - title: "logind.conf(5)"
    url: https://man7.org/linux/man-pages/man5/logind.conf.5.html
resources:
  - title: "The ACPI daemon, acpid"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/acpid.8.html
    kind: reference
    note: "For a machine with no logind, or where it is told to leave the keys alone."
---

## Where a boot is going

A target is a point a boot aims for, and a machine has one *state* at a time named after one. A target has no program of its own. It is a unit that groups other units, so "reaching" it means they have all started. This machine's list, in the virtual machine:

```console runnable
$ vm

$ systemctl list-units --no-pager --type=target --no-legend | awk '{print $1}' | head -n 14
basic.target
boot-complete.target
cryptsetup.target
getty.target
graphical.target
imports.target
integritysetup.target
local-fs-pre.target
local-fs.target
multi-user.target
network-online.target
network-pre.target
network.target
nss-lookup.target

$ systemctl get-default
graphical.target
```

Most of those are milestones on the way. The ones you choose between are these, from least to most:

| Target | What is running | Used for |
| --- | --- | --- |
| `emergency.target` | Almost nothing: root read-only, and a root shell | The root filesystem or `fstab` is broken |
| `rescue.target` | Basic system and local filesystems, and a root shell | One person repairing, no network |
| `multi-user.target` | All services, and text logins | A server |
| `graphical.target` | The same, and a display manager | A desktop |

They are nested. A target lists what it needs, and `graphical.target` needs `multi-user.target`, and wants a display manager:

```console runnable
$ systemctl show -p Requires graphical.target; systemctl list-dependencies --no-pager --plain graphical.target | grep -m 1 display-manager; systemctl status display-manager.service 2>&1 | head -n 1
Requires=multi-user.target
  display-manager.service
Unit display-manager.service could not be found.

$ systemctl show -p Requires -p Wants -p Conflicts rescue.target
Requires=sysinit.target rescue.service
Wants=grub-initrd-fallback.service
Conflicts=shutdown.target
```

`Requires=` must be there, and a unit it names that fails stops the target. A unit named by `Wants=` is started if it exists, and a missing one is no error. This machine has no display manager, so it reaches `graphical.target` with nothing added, and that is why a server image can have this default.

The `rescue.target` lines show why rescue mode is so empty: a target only pulls in what it lists, and `rescue.target` lists only the basics, `rescue.service`, the root shell, and one want that Ubuntu's GRUB package adds, `grub-initrd-fallback.service`.

## Moving between targets

`systemctl isolate` goes to a target now, and stops everything that target does not want. `graphical.target` and `multi-user.target` are the same on this machine, so `isolate` between them is quiet. To see it do something, look at something that stops. SSH is a service of the multi-user target, and it will go away, so this needs the console, from the node:

```console runnable
$ exit
logout

$ until vm log | grep -q 'login: '; do sleep 2; done; vm type root

$ until vm log | tail -n 1 | grep -q 'Password: '; do sleep 1; done; vm type root

$ until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm type 'systemctl isolate rescue.target'

$ until vm log | grep -q 'root password for system maintenance'; do sleep 2; done; vm log | grep -v '^\[' | tail -n 5 | cut -c1-60; echo
You are in rescue mode. After logging in, type "journalctl -
system logs, "systemctl reboot" to reboot, or "exit"
to continue bootup.
Enter root password for system maintenance
(or press Control-D to continue):

$ vm type root

$ until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm type 'echo ==; systemctl is-active ssh sshd multi-user.target rescue.target | xargs; systemctl list-units --type=service --state=running --no-legend --plain | cut -d" " -f1'

$ sleep 2; until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm log | sed -n '/^==$/,$p' | sed 1d | grep -v -e '^$' -e '^root@' -e '^\['
inactive inactive inactive active
multipathd.service
rescue.service
systemd-journald.service
systemd-resolved.service
systemd-udevd.service
user@0.service
user@1000.service
```

`vm type` is typing at the serial console, and each line waits in `vm log` for the prompt it answers: the login name, then the password, which here is `root`, then the shell's `#`. Typed any sooner, the line is lost: `login` turns the echo off for the password with a flush that throws away whatever was typed ahead, so that a password is never read from keys pressed before the question, and it then waits a minute for one and gives up. The console also carries messages from the kernel and from services as they stop, each line starting with `[` and a time, such as `kdump-tools` saying it has unloaded its kernel, and both displays leave them out with `grep -v`. Under `rescue.target` only that short list runs. The `user@` services are the per-user managers, which an isolate leaves alone: root's, for this console, and UID 1000's, from the SSH session the lesson began with. The SSH service has stopped, and that is why you would do this from a console and not over SSH. Going back is the same command:

```console runnable
$ vm type 'systemctl default'

$ vm boot; vm run 'systemctl is-active multi-user.target ssh | tr "\n" " "; echo'
active active
```

`systemctl default` means isolate the default target, which is what you want after a repair. The one place not to type it is emergency mode, where it stops its own shell first, as the recovery lesson shows: there, `exit` does the same. `systemctl rescue` and `systemctl emergency` are the short forms of the other two, and they also warn logged-in users first.

Only targets with `AllowIsolate=yes` can be isolated, since most targets are milestones and not states to live in.

To choose the target for one boot, there is a word on the kernel's command line, typed at GRUB's menu:

- `systemd.unit=rescue.target` (older form: `single`, or `1` on its own)
- `systemd.unit=emergency.target` (older form: `emergency`)
- `systemd.unit=multi-user.target`

## Setting the default

The default target is a symbolic link, and `set-default` moves it:

```console runnable
$ vm run 'systemctl set-default multi-user.target'
Created symlink '/etc/systemd/system/default.target' → '/usr/lib/systemd/system/multi-user.target'.

$ vm run 'systemctl get-default; readlink /etc/systemd/system/default.target'
multi-user.target
/usr/lib/systemd/system/multi-user.target
```

That is the full mechanism. It changes the next boot, and has no effect on the running state.

## Runlevels

Before systemd, the machine's state was a **runlevel**, a single digit, and those digits are still common words on the job and in old scripts. The next lesson covers the system that used them. Each one has a target that means the same:

| Runlevel | Target | Meaning |
| --- | --- | --- |
| 0 | `poweroff.target` | Power off |
| 1, or S | `rescue.target` | Single user |
| 2, 3, 4 | `multi-user.target` | Multi-user, text |
| 5 | `graphical.target` | Multi-user, graphical |
| 6 | `reboot.target` | Reboot |

On most systemd machines in use today, including Ubuntu 24.04 and Red Hat 9, that table is real files: `/usr/lib/systemd/system/runlevel3.target` is a link to `multi-user.target`, so `systemctl isolate runlevel3.target` works, `who -r` prints `run-level 5`, and `runlevel` prints the previous and current digits. The systemd on this machine is new enough to have dropped them:

```console runnable
$ vm run 'ls /usr/lib/systemd/system | grep -c runlevel; who -r; echo "who says $?"; ls /run/utmp'
0
who says 0
ls: cannot access '/run/utmp': No such file or directory
```

So you need the digits to talk to people and to read old scripts, and the target names to run this machine.

## Stopping the machine

There are three ways for a machine to stop, and the words are not the same:

| Word | What it does |
| --- | --- |
| **halt** | Stops the operating system and leaves the machine on, with the CPU stopped |
| **poweroff** | The same, then tells the firmware to cut the power |
| **reboot** | The same, then restarts the machine |

`systemctl` has one verb for each, and the old commands are links to it:

```console runnable
$ vm run 'ls -l /usr/sbin/halt /usr/sbin/poweroff /usr/sbin/reboot /usr/sbin/shutdown | cut -d" " -f9-'
/usr/sbin/halt -> ../bin/systemctl
/usr/sbin/poweroff -> ../bin/systemctl
/usr/sbin/reboot -> ../bin/systemctl
/usr/sbin/shutdown -> ../bin/systemctl
```

| Command | Same as |
| --- | --- |
| `systemctl poweroff` | `poweroff`, `shutdown -h now`, `shutdown now` |
| `systemctl reboot` | `reboot`, `shutdown -r now` |
| `systemctl halt` | `halt`, `shutdown -H now` |

The order of a shutdown is the boot's in reverse: units stop in reverse dependency order, filesystems are unmounted, and the kernel is told. Every process gets `SIGTERM`, then `SIGKILL` after a time-out, so a service gets a chance to save its work. Pulling the plug gives it none, and that is why the plug is the last resort.

## Warning people first

`shutdown` exists for one thing the others do not have: it takes a time and a message, and tells everyone logged in.

```console runnable
$ vm run 'shutdown -h +30 "New disk going in. Save your work."'
Shutdown scheduled for Tue 2026-11-10 01:01:11 UTC, use 'shutdown -c' to cancel.

$ vm run 'cat /run/systemd/shutdown/scheduled | tr "\n" " "; echo'
USEC=1794272471282581 WARN_WALL=1 MODE=poweroff UID=0 WALL_MESSAGE=New\x20disk\x20going\x20in.\x20Save\x20your\x20work.

$ vm run 'test -e /run/nologin && echo nologin exists || echo not yet'
not yet

$ vm run 'shutdown -c'
```

The forms of the time:

| Time | Means |
| --- | --- |
| `now` | At once |
| `+30` | In 30 minutes |
| `22:15` | At that clock time |

`-h` powers off, as `-P` does, `-H` halts and `-r` reboots. With no time at all it means `+1`. `-c` cancels it. Five minutes before the time, `shutdown` creates `/run/nologin`, and PAM then refuses new logins except root's. Users are warned at intervals as the time gets closer. `shutdown --show` prints what is scheduled.

That warning reaches people through **`wall`**, "write all", which prints a message on every logged-in user's terminal. You can use it on its own. It takes a file or standard input, and users who have run `mesg n` are skipped, unless root sent it. It goes only to terminals someone is logged in on, so log in at the serial console again, as before, and then send one:

```console runnable
$ until vm log | tail -n 3 | grep -q 'login: '; do sleep 2; done; vm type root

$ until vm log | tail -n 1 | grep -q 'Password: '; do sleep 1; done; vm type root

$ until vm log | tail -n 1 | grep -q '# $'; do sleep 1; done; vm run 'echo "Backups run at noon. Disks will be slow." | wall'

$ sleep 2; vm log | grep -A 3 'Broadcast message' | sed 's/ *$//' | grep -v -e '^$' -e '^root@'
Broadcast message from root@vm (somewhere) (Tue Nov 10 00:32:02 2026):
Backups run at noon. Disks will be slow.
```

The line says who sent it, from where, and when. `wall` pads its banner with spaces to 79 columns, one short of a terminal's 80, and rings the bell after it, twice. `vm log` drops the bells, and the `sed` takes off the spaces. `wall -n` leaves out the banner, and `wall -g GROUP` writes only to one group.

## Holding a shutdown off

Sometimes a program knows a shutdown would be bad right now: a disk being rewritten, a backup half done. **`systemd-inhibit`** runs a command while holding a lock that says so:

```console runnable
$ vm run 'systemd-inhibit --what=shutdown --who=lesson --why="rewriting the disk" --mode=block sleep 60 > /dev/null 2>&1 &'

$ vm run 'systemd-inhibit --list --no-pager --no-legend | grep lesson | tr -s " "'
lesson 0 root 3768 systemd-inhibit shutdown rewriting the disk block

$ vm run 'systemctl poweroff 2>&1 | head -n 4 | cut -c1-74'
Call to PowerOff failed: Operation denied due to active block inhibitor
```

- `--what` is what to hold off: `shutdown`, `sleep`, `idle`, or keys.
- `--mode=block` refuses until it is done, and `delay` only holds things up for a short time, for programs that want to save something before the machine sleeps.

`systemctl poweroff -i` overrides it, so this asks people politely, and does not stop root.

## The power button

Press the button on a modern Linux machine, and the kernel reports a key event, the same as a keyboard's. **systemd-logind** listens, and acts on it. Its settings are in `/etc/systemd/logind.conf`:

```console runnable
$ vm run 'systemd-analyze cat-config systemd/logind.conf --no-pager | grep -E "^#?Handle(Power|Reboot|Suspend|Lid)" | head -n 5'
#HandlePowerKey=poweroff
#HandlePowerKeyLongPress=ignore
#HandleRebootKey=reboot
#HandleRebootKeyLongPress=poweroff
#HandleSuspendKey=suspend
```

Each is `ignore`, `poweroff`, `reboot`, `halt`, `suspend`, `hibernate` or `lock`. QEMU's monitor can press this machine's button for you, so try it:

```console runnable
$ vm run 'mkdir -p /etc/systemd/logind.conf.d; printf "[Login]\nHandlePowerKey=ignore\n" > /etc/systemd/logind.conf.d/power.conf; systemctl restart systemd-logind'

$ vm monitor system_powerdown

$ vm run 'timeout 90 sh -c "until journalctl -u systemd-logind -o cat | grep -q \"Power key pressed\"; do sleep 1; done"; journalctl -u systemd-logind --no-pager -o cat | grep -E "Watching system buttons.*Power Button|Power key" | tail -n 2'
Watching system buttons on /dev/input/event0 (Power Button)
Power key pressed short.

$ vm run 'rm /etc/systemd/logind.conf.d/power.conf; systemctl restart systemd-logind'
```

It still reported the key, and with `ignore` it did nothing, and the machine stayed up. A server in a shared room is a place where you might want that.

Before logind, this was the job of **`acpid`**, the ACPI daemon. It read events from the kernel, matched them against the rules in `/etc/acpi/events/`, and ran a script for each, and it still exists on small systems with no logind, or for keys that logind is told to leave alone. A rule is a pair of lines:

```console
# /etc/acpi/events/powerbtn
event=button/power
action=/etc/acpi/powerbtn.sh
```

That script usually decided whether a desktop should handle the key, and if not, ran `shutdown -h now`.

```console runnable
$ vm stop
```

```quiz
id: tr-nest
question: "A server has no display manager, and its default target is `graphical.target`. What happens at boot?"
options:
  - "It stops at a failed unit, since nothing can draw a screen"
  - text: "It reaches graphical.target with all the services of multi-user.target, and text logins, since that target requires multi-user.target and adds nothing here"
    correct: true
  - "systemd falls back to rescue.target"
  - "It waits for a display to be attached"
explain: "Targets are nested. With no display manager installed, there is nothing extra to start, so the two targets are equivalent, as on this cloud image."
```

```quiz
id: tr-isolate
question: "You run `systemctl isolate rescue.target` over SSH. What happens next?"
options:
  - "Nothing changes for you: isolate only affects the next boot"
  - text: "Your connection dies, since SSH is not wanted by rescue.target and is stopped"
    correct: true
  - "The machine reboots into rescue mode"
  - "It asks for confirmation over SSH"
explain: "isolate stops every unit the target does not want. That includes sshd. Do this from a console. Changing the next boot's target is set-default, or a word at GRUB's menu."
```

```quiz
id: tr-runlevel
question: "An old runbook says \"switch the server to runlevel 3\". What is that on a systemd machine with no runlevel links?"
options:
  - "`systemctl isolate rescue.target`"
  - text: "`systemctl isolate multi-user.target`: runlevels 2, 3 and 4 all mean that target"
    correct: true
  - "`systemctl isolate graphical.target`"
  - "`init 3`, which is always there"
explain: "2, 3 and 4 map to multi-user.target, 1 to rescue, 5 to graphical, 0 to poweroff, 6 to reboot. Older systemd has those as links in /usr/lib/systemd/system, and this one has only the targets."
```

```quiz
id: tr-shutdown
question: "What does `shutdown -r +15 'Patching'` do that `systemctl reboot` does not?"
options:
  - "It kills processes harder"
  - "It only works as root"
  - text: "It schedules the reboot, warns logged-in users with the message, and blocks new logins in the last five minutes"
    correct: true
  - "It flushes the disks, which systemctl reboot does not"
explain: "Both end up doing the same clean reboot. The time and the warnings are what shutdown adds. -c cancels it."
```

## The commands

| Command | What it does |
| --- | --- |
| `systemctl get-default`, `set-default TARGET` | Reads or changes the target a boot aims for |
| `systemctl isolate TARGET` | Goes to a target now, stopping what it does not want |
| `systemctl rescue`, `emergency`, `default` | Goes to those targets |
| `who -r` | Shows the current runlevel, where the machine records one |
| `systemctl poweroff`, `reboot`, `halt` | Stops the machine |
| `shutdown -h TIME MESSAGE`, `-r` | Schedules a power-off or reboot, and warns users |
| `shutdown -c` | Cancels one |
| `wall` | Writes a message to every logged-in terminal |
| `systemd-inhibit --what=… CMD` | Runs a command with shutdown or sleep held off |
| `systemd-inhibit --list` | Lists who is holding what |
| `vm monitor system_powerdown` | Presses the virtual machine's power button |

```mistakes
- **`isolate rescue.target` over SSH.** You cut off your own connection, and nothing comes back on its own. Use a console.
- **`set-default` and expecting a change now.** It only moves a link for the next boot. `isolate` changes the present.
- **Using `halt` to mean power off.** On many systems it stops the system and leaves the fans on. Use `poweroff`.
- **`shutdown now` on a shared machine.** Users lose work with no warning. Give a time and a message.
- **Editing `/etc/systemd/logind.conf` and not restarting logind.** A setting there is read at start. Use a drop-in in `logind.conf.d`, and restart it.
- **Trusting an inhibitor to stop root.** `-i` goes straight through it. It is a request, not a lock.
```

## Practice

These tasks use the virtual machine. Each one's setup stops it first, so the first check boots it again.

```task
id: tr-default
title: A server that boots to text
goal: |
  In the virtual machine, make `multi-user.target` the target a boot aims for.

  The check reboots the machine and reads what it reached.
setup: |
  vm stop
hints:
  - '`systemctl set-default NAME` moves the link.'
checks:
  - name: the default is the multi-user target
    run: |
      vm run 'systemctl get-default'
    expect: multi-user.target
    timeout: 300
  - name: and a reboot reaches it, with no graphical target
    run: |
      vm reboot && vm run 'systemctl is-active multi-user.target graphical.target | tr "\n" " "; echo'
    expect: active inactive
    timeout: 300
solution: |
  vm run 'systemctl set-default multi-user.target'
```

```task
id: tr-schedule
title: A scheduled power-off with a warning
goal: |
  In the virtual machine, schedule a power-off **two hours** from now, with the message `Disk swap at the end of the day`.

  Leave it scheduled. The check reads what is scheduled, and the setup of the next task clears it.
setup: |
  vm stop
hints:
  - 'Minutes count: `shutdown -h +120 "MESSAGE"`.'
  - 'The record is `/run/systemd/shutdown/scheduled`, and `\x20` is how it writes a space.'
checks:
  - name: a power-off is scheduled
    run: |
      vm run 'grep -c "^MODE=poweroff" /run/systemd/shutdown/scheduled'
    expect: "1"
    timeout: 300
  - name: with the message
    run: |
      vm run 'grep "^WALL_MESSAGE=" /run/systemd/shutdown/scheduled | sed "s/.x20/ /g"'
    expect: WALL_MESSAGE=Disk swap at the end of the day
  - name: about two hours from now
    run: |
      vm run 'u=$(sed -n "s/^USEC=//p" /run/systemd/shutdown/scheduled); s=$(( u / 1000000 - $(date +%s) )); [ "$s" -gt 7000 ] && [ "$s" -le 7200 ] && echo about right'
    expect: about right
solution: |
  vm run 'shutdown -h +120 "Disk swap at the end of the day"'
```

```task
id: tr-power
title: A button that does nothing
goal: |
  In the virtual machine, make a short press of the power button do nothing, in a drop-in file under `/etc/systemd/logind.conf.d/`, in force now.

  The check presses the button.
setup: |
  vm stop
hints:
  - 'The file has a `[Login]` heading and `HandlePowerKey=ignore`.'
  - 'logind reads it when it starts: `systemctl restart systemd-logind`.'
checks:
  - name: the setting is in a drop-in
    run: |
      vm run 'grep -h "^HandlePowerKey=ignore" /etc/systemd/logind.conf.d/*.conf'
    expect: HandlePowerKey=ignore
    timeout: 300
  - name: after a press of the button the machine is still up
    run: |
      vm monitor system_powerdown; vm run 'i=0; until journalctl -u systemd-logind --no-pager -o cat | grep -q "Power key pressed"; do i=$((i+1)); [ $i -gt 90 ] && { echo "no press reached logind"; exit 0; }; sleep 1; done; sleep 5; systemctl is-system-running | grep -qv stopping && echo pressed and still up'
    expect: pressed and still up
    timeout: 150
solution: |
  vm run 'mkdir -p /etc/systemd/logind.conf.d; printf "[Login]\nHandlePowerKey=ignore\n" > /etc/systemd/logind.conf.d/power.conf; systemctl restart systemd-logind'
```
