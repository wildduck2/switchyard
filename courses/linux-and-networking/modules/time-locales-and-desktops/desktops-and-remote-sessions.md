---
id: desktops-and-remote-sessions
title: "Desktops and remote sessions"
summary: "Tell GNOME, KDE and Xfce apart, reach a graphical session over VNC, RDP, Spice or XDMCP, and find a desktop's accessibility settings. There's no desktop in this machine, so the settings are real and the screens are described."
minutes: 30
objectives:
  - "Tell GNOME, KDE and Xfce apart by toolkit, window manager and where they keep their settings"
  - "Say what VNC, RDP, Spice and XDMCP each carry, on which ports, and when to use which"
  - Serve a virtual display over VNC, and read the protocol's first bytes
  - "Find a desktop's accessibility settings: themes, screen reader, magnifier, on-screen keyboard, and sticky, slow and bounce keys"
sources:
  - title: "GNOME Help: Universal Access"
    url: https://help.gnome.org/users/gnome-help/stable/a11y.html
  - title: "gsettings(1)"
    url: https://man7.org/linux/man-pages/man1/gsettings.1.html
  - title: "x11vnc(1)"
    url: https://manpages.ubuntu.com/manpages/noble/man1/x11vnc.1.html
  - title: "The RFB protocol (RFC 6143)"
    url: https://datatracker.ietf.org/doc/html/rfc6143
resources:
  - title: "KDE: accessibility"
    url: https://userbase.kde.org/Accessibility
    kind: docs
    note: "The same kinds of settings on KDE Plasma."
  - title: "Spice: user manual"
    url: https://www.spice-space.org/spice-user-manual.html
    kind: docs
    note: "How QEMU offers a virtual machine's display."
  - title: "xrdp"
    url: https://www.xrdp.org/
    kind: tool
    note: "An RDP server for Linux."
---

## What's here, and what isn't

No desktop environment is installed in this machine. A full desktop is thousands of files and a graphics stack. So this lesson does what it can for real, which is a lot: a virtual display, the actual settings schemas that GNOME reads, and a VNC server you can connect to. The screens themselves are described, and there are no screenshots.

## Three desktops

A *desktop environment* is a window manager plus a panel, a file manager, a settings program and a set of applications that look alike. LPI asks you to recognise the main ones:

| | GNOME | KDE Plasma | Xfce |
|---|---|---|---|
| Toolkit | GTK | Qt | GTK |
| Window manager | Mutter | KWin | xfwm4 |
| File manager | Files (`nautilus`) | Dolphin | Thunar |
| Terminal | Console, or `gnome-terminal` | Konsole | `xfce4-terminal` |
| Settings stored in | dconf, through `gsettings` | Text files such as `~/.config/kdeglobals` | xfconf, under `~/.config/xfce4/xfconf/` |
| Login manager, usually | GDM | SDDM | LightDM |
| Weight | Large | Large | Small |
| Used by default on | Ubuntu, Fedora, RHEL | openSUSE, KDE neon | Xubuntu, some small images |

To tell which one you're in from a terminal:

```console
$ echo "$XDG_CURRENT_DESKTOP"
ubuntu:GNOME
$ echo "$XDG_SESSION_TYPE"
wayland
```

They all run each other's programs, since a GTK program runs happily on KDE. What's different is how it looks, and where your settings go.

Each of them can run over X11. GNOME and KDE default to Wayland now, as the last lesson explained.

## Settings without the desktop

GNOME's settings are *schemas*, each one a list of typed keys with defaults. The schemas are in a package you can read with no desktop at all, and `gsettings` is the command:

```console runnable
$ gsettings list-schemas | wc -l
46
$ gsettings list-schemas | grep a11y | sort
org.gnome.desktop.a11y
org.gnome.desktop.a11y.applications
org.gnome.desktop.a11y.interface
org.gnome.desktop.a11y.keyboard
org.gnome.desktop.a11y.magnifier
org.gnome.desktop.a11y.mouse
$ gsettings list-keys org.gnome.desktop.a11y.applications | sort
screen-keyboard-enabled
screen-magnifier-enabled
screen-reader-enabled
$ gsettings get org.gnome.desktop.a11y.applications screen-reader-enabled
false
$ gsettings describe org.gnome.desktop.a11y.applications screen-reader-enabled
Whether the screen reader is turned on.
$ gsettings range org.gnome.desktop.a11y.keyboard slowkeys-delay
type i
```

`a11y` is the usual short form of *accessibility*: an `a`, 11 letters and a `y`. `describe` says what a key means, and `range` says what it may hold. `type i` is an integer.

On a real desktop, values live in one binary file, `~/.config/dconf/user`, written by a small service called `dconf`. That needs a graphical session, so there's another backend with a plain text file. `GSETTINGS_BACKEND=keyfile` selects it, and the commands are the same:

```console runnable
$ GSETTINGS_BACKEND=keyfile gsettings set org.gnome.desktop.a11y.keyboard stickykeys-enable true
$ GSETTINGS_BACKEND=keyfile gsettings get org.gnome.desktop.a11y.keyboard stickykeys-enable
true
$ cat ~/.config/glib-2.0/settings/keyfile
[org/gnome/desktop/a11y/keyboard]
stickykeys-enable=true
$ rm ~/.config/glib-2.0/settings/keyfile
```

So a change in the Settings window and that `gsettings set` line do exactly the same thing, and it's the line you'd put in a script that sets up a hundred machines.

## Accessibility

Each desktop has an accessibility panel, and it's in the same place on most: **Settings → Accessibility** on GNOME, **System Settings → Accessibility** on KDE, **Settings → Accessibility** on Xfce. A shortcut usually turns it on without seeing the screen. These are the kinds of setting they all have, with GNOME's name for each.

**Seeing the screen**

| Setting | What it does | On GNOME |
|---|---|---|
| High Contrast themes | Stronger colours and edges | `org.gnome.desktop.a11y.interface high-contrast` |
| Large Print themes | Bigger text everywhere | `org.gnome.desktop.interface text-scaling-factor` |
| Screen Magnifier | Enlarges the part of the screen around the pointer | `org.gnome.desktop.a11y.applications screen-magnifier-enabled`, and the keys of `org.gnome.desktop.a11y.magnifier` |
| Screen Reader | Speaks what's on screen. `orca` is the one on GNOME | `screen-reader-enabled` |
| Braille Display | Sends text to a device with raised pins. `brltty` runs it, and `orca` uses it | |

**Typing and pointing**

LPI groups the first of these as Sticky/Repeat keys and Slow/Bounce/Toggle keys, so expect those names on a test.

| Setting | What it does | On GNOME |
|---|---|---|
| On-Screen Keyboard | A keyboard you click or touch | `screen-keyboard-enabled` |
| Sticky keys | Press Shift, then a letter, instead of both at once | `stickykeys-enable` |
| Repeat keys | How soon a held key repeats, and how fast | `org.gnome.desktop.peripherals.keyboard repeat` |
| Slow keys | A key counts only after it's held a while, which ignores a brush past | `slowkeys-enable`, `slowkeys-delay` |
| Bounce keys | Ignores a quick second press of the same key, which stops a shaking hand from typing it twice | `bouncekeys-enable`, `bouncekeys-delay` |
| Toggle keys | Beeps when Caps Lock or Num Lock changes | `togglekeys-enable` |
| Mouse keys | Moves the pointer with the number pad | `mousekeys-enable` |
| Gestures | Acts on touch or pointer movements, such as a long press for a right click | |
| Voice recognition | Controls the desktop or types by speech. It's usually a separate program, not part of the desktop | |

Those keyboard keys are real, and you can read them here:

```console runnable
$ gsettings list-recursively org.gnome.desktop.a11y.keyboard | cut -d' ' -f2- | grep -E '^(stickykeys|slowkeys|bouncekeys|togglekeys|mousekeys)-(enable|delay) '
bouncekeys-delay 300
bouncekeys-enable false
mousekeys-enable false
slowkeys-delay 300
slowkeys-enable false
stickykeys-enable false
togglekeys-enable false
$ gsettings get org.gnome.desktop.a11y.interface high-contrast
false
$ gsettings list-keys org.gnome.desktop.a11y.magnifier | sort | head -n 6
brightness-blue
brightness-green
brightness-red
caret-tracking
color-saturation
contrast-blue
```

The server handles some of that itself, without any desktop. Repeat is one. It's a live setting, as the last lesson showed:

```console runnable
$ (Xvfb :7 -noreset -screen 0 800x600x24 > /dev/null 2>&1 &)
$ until [ -S /tmp/.X11-unix/X7 ]; do sleep 0.1; done
$ DISPLAY=:7 xset q | grep 'repeat delay'
  auto repeat delay:  660    repeat rate:  25
$ DISPLAY=:7 xset r rate 500 20
$ DISPLAY=:7 xset q | grep 'repeat delay'
  auto repeat delay:  500    repeat rate:  20
```

`xset r rate DELAY RATE` waits 500 milliseconds and then repeats 20 times a second. A person whose key presses are slow may need a longer delay, and that's the setting that gets them there.

## Reaching a desktop from elsewhere

`ssh -X` sends one program's window. These send a whole desktop, or a whole login:

| Protocol | Carries | Port | Server | Client | Encrypted |
|---|---|---|---|---|---|
| VNC (RFB) | Pictures of the screen | TCP 5900 + display | `x11vnc`, `tigervnc` | `vncviewer`, Remmina | Usually not. Tunnel it |
| RDP | Drawing commands, sound, printers and files | TCP 3389 | Windows, `xrdp`, GNOME and KDE's own | `xfreerdp`, Remmina | Yes |
| Spice | A virtual machine's display, sound and USB | Chosen when starting QEMU, often 5930 | QEMU | `remote-viewer` | Optional |
| XDMCP | X11 itself, with the login screen | UDP 177, then X on TCP 6000 and up | A display manager | An X server, with `-query` | No |

**VNC** is the simplest. It doesn't know what a window is. It sends rectangles of pixels, in either direction: the screen one way, and keys and clicks the other. That means it works with any desktop, and any operating system.

`x11vnc` serves a display that's already running. Xvfb's `:7` is still up from the last section:

```console runnable
$ x11vnc -display :7 -rfbport 5907 -localhost -nopw -forever -quiet -bg -o /tmp/xvnc.log
PORT=5907
$ exec 3<>/dev/tcp/127.0.0.1/5907; head -c 12 <&3; exec 3<&-
RFB 003.008
```

| Option | Does |
|---|---|
| `-display :7` | Which display to serve |
| `-rfbport 5907` | The port. The convention is 5900 + the display number |
| `-localhost` | Accept connections from this machine only |
| `-nopw` | No password. Only sensible together with `-localhost`, and a tunnel |
| `-forever` | Keep serving after the first client leaves |
| `-bg` | Go to the background once it's ready |

That second line is the bash way to open a TCP connection, on file descriptor 3, and `head` reads what the server said first. `RFB 003.008` is the name and version of the protocol, and a real viewer would answer with its own version next.

VNC's own encryption is weak or missing, so the safe way to use it from elsewhere is through ssh. It listens on `localhost` only, and you bring that port to your laptop:

```console
$ ssh -L 5907:localhost:5907 you@server
$ vncviewer localhost:5907
```

A VNC server like this shows the same screen a person at that machine sees. `tigervnc` works differently and runs its own server, a bit like `Xvfb`, so it's a separate desktop for each person. That's the usual choice for a shared server with no monitor.

```console runnable
$ pkill -u learner -x x11vnc
$ pkill -u learner -x Xvfb
$ rm -f /tmp/xvnc.log
```

**RDP** is Microsoft's protocol. It sends drawing commands, sound and files, not only pictures, so it's better on a slow link. To reach Linux from a Windows machine, install `xrdp`, or turn on Remote Desktop in GNOME's Settings. To reach Windows from Linux:

```console
$ xfreerdp /v:winserver.example.net /u:alice /size:1280x800
```

**Spice** comes up when you use virtual machines. QEMU serves the guest's display directly, so it works even in the BIOS, before any operating system is running. The guest's `spice-vdagent` adds a shared clipboard and resizing:

```console
$ qemu-system-x86_64 -spice port=5930,addr=127.0.0.1,disable-ticketing=on ...
$ remote-viewer spice://localhost:5930
```

**XDMCP** is the old one, the X Display Manager Control Protocol. An X server on your desk asks a far machine's display manager for a login screen, and after that every X client runs over there, drawing on your screen through X11:

```console
$ Xvfb :8 -query loginserver.example.net
```

There's no encryption at all, and passwords cross the network in the open, so it's kept for trusted networks of old thin clients. The display manager must allow it too, and most turn it off by default. It's mainly here because LPI asks about it.

## Which one?

| You want | Use |
|---|---|
| One program from a Linux server | `ssh -X` |
| A whole Linux desktop, any client | VNC through an ssh tunnel |
| A Windows machine, or a good picture on a slow link | RDP |
| The screen of a QEMU virtual machine | Spice, or VNC, which QEMU also offers |
| A room of old thin clients on a trusted network | XDMCP |

## The commands

| Command | What it does |
|---|---|
| `gsettings list-schemas` | List the schemas |
| `gsettings list-keys SCHEMA` | List a schema's keys |
| `gsettings list-recursively SCHEMA` | List its keys with their values |
| `gsettings get` / `set SCHEMA KEY [VALUE]` | Read or write one |
| `gsettings describe` / `range SCHEMA KEY` | Say what a key is, or what it may hold |
| `GSETTINGS_BACKEND=keyfile gsettings ...` | Keep settings in a text file |
| `xset r rate DELAY RATE` | Set key repeat on a display |
| `x11vnc -display :N -rfbport P` | Serve a running display over VNC |
| `ssh -L P:localhost:P HOST` | Bring a far port to your machine |
| `xfreerdp /v:HOST` | Connect to an RDP server |
| `remote-viewer spice://HOST:P` | Connect to a Spice server |
| `Xvfb :N -query HOST` | Ask for a login over XDMCP |

## Practice

```quiz
id: dt-toolkit
question: 'Which pair uses the same toolkit?'
options:
  - text: 'GNOME and Xfce, on GTK'
    correct: true
  - text: 'GNOME and KDE Plasma, on Qt'
  - text: 'KDE Plasma and Xfce, on GTK'
  - text: 'All three use Qt'
explain: 'GNOME and Xfce use GTK. KDE Plasma uses Qt. Programs from any of them run on the others, though they look less at home.'
```

```quiz
id: dt-slow-bounce
question: 'A user''s hand shakes, so each key they mean to press once often gets typed twice. Which setting helps?'
options:
  - text: 'Bounce keys'
    correct: true
  - text: 'Slow keys'
  - text: 'Sticky keys'
  - text: 'Toggle keys'
explain: 'Bounce keys ignore a quick second press of the same key. Slow keys ignore a press that isn''t held for long, which is for brushing the wrong key. Sticky keys are for someone who can''t hold two at once.'
```

```quiz
id: dt-sticky
question: 'A user can press only one key at a time. How do they type a capital letter?'
options:
  - text: 'Sticky keys: press Shift, let go, then press the letter'
    correct: true
  - text: 'Mouse keys'
  - text: 'A High Contrast theme'
  - text: 'Bounce keys'
explain: 'Sticky keys hold a modifier for the next key. Mouse keys move the pointer from the number pad.'
```

```quiz
id: dt-vnc-rdp
question: 'What''s the main difference between what VNC and RDP send?'
options:
  - text: 'VNC sends pixels. RDP sends drawing commands, sound and files, so it needs less on a slow link'
    correct: true
  - text: 'VNC sends drawing commands, and RDP sends pixels'
  - text: 'VNC works only between Linux machines, and RDP works only on Windows'
  - text: 'They use the same port and differ only in their encryption'
explain: 'VNC knows only rectangles of screen, which is why it works everywhere, and why it can be slow. RDP understands more of what it''s drawing.'
```

```quiz
id: dt-vnc-port
question: 'A VNC server serves display `:2`. Which TCP port does a viewer use, by convention?'
options:
  - text: '5902'
    correct: true
  - text: '6002'
  - text: '3389'
  - text: '177'
explain: 'VNC adds the display number to 5900. X11''s own TCP port is 6000 plus the number, RDP is 3389, and 177 is XDMCP''s UDP port.'
```

```quiz
id: dt-xdmcp
question: 'Why is XDMCP rarely used on anything but a trusted network?'
options:
  - text: 'It has no encryption, so logins and everything on the screen cross the network in the open'
    correct: true
  - text: 'It works only on a screen with a graphics card'
  - text: 'It needs Wayland on both ends'
  - text: 'It can only start one session per machine'
explain: 'It''s plain X11 and UDP, from a time when networks were trusted. A tunnel doesn''t fit it well, so use VNC through ssh or RDP elsewhere.'
```

```quiz
id: dt-spice
question: 'You need to see a QEMU virtual machine''s BIOS screen from your laptop. Which fits?'
options:
  - text: 'Spice, since QEMU itself serves the guest''s display'
    correct: true
  - text: '`x11vnc` installed inside the guest'
  - text: '`ssh -X` to the guest'
  - text: 'RDP to the guest'
explain: 'Anything running in the guest needs the guest''s operating system up first. QEMU''s own Spice or VNC server shows the display from the first instruction.'
```

```task
id: dt-a11y-set
title: Set accessibility options from a script
goal: |
  Using the `keyfile` backend, with `gsettings`, set these for yourself:

  1. Turn on sticky keys.
  2. Turn on slow keys, with a delay of 500.
  3. Turn on the screen reader.

  Each `gsettings` command needs `GSETTINGS_BACKEND=keyfile` in front of it. Don't set that in your shell for good.
setup: |
  rm -f /home/learner/.config/glib-2.0/settings/keyfile
hints:
  - '`gsettings list-keys org.gnome.desktop.a11y.keyboard` finds the keyboard''s keys.'
  - 'The screen reader''s key is in `org.gnome.desktop.a11y.applications`.'
  - '`gsettings range` shows that `slowkeys-delay` takes a number.'
checks:
  - name: sticky keys
    run: |
      GSETTINGS_BACKEND=keyfile gsettings get org.gnome.desktop.a11y.keyboard stickykeys-enable
    expect: |
      true
  - name: slow keys and their delay
    run: |
      GSETTINGS_BACKEND=keyfile gsettings get org.gnome.desktop.a11y.keyboard slowkeys-enable
      GSETTINGS_BACKEND=keyfile gsettings get org.gnome.desktop.a11y.keyboard slowkeys-delay
    expect: |
      true
      500
  - name: the screen reader
    run: |
      GSETTINGS_BACKEND=keyfile gsettings get org.gnome.desktop.a11y.applications screen-reader-enabled
    expect: |
      true
solution: |
  GSETTINGS_BACKEND=keyfile gsettings set org.gnome.desktop.a11y.keyboard stickykeys-enable true
  GSETTINGS_BACKEND=keyfile gsettings set org.gnome.desktop.a11y.keyboard slowkeys-enable true
  GSETTINGS_BACKEND=keyfile gsettings set org.gnome.desktop.a11y.keyboard slowkeys-delay 500
  GSETTINGS_BACKEND=keyfile gsettings set org.gnome.desktop.a11y.applications screen-reader-enabled true
```

```task
id: dt-vnc-serve
title: Serve a display over VNC
goal: |
  In the node, start a virtual display `:3`, and serve it over VNC on the usual port for that display. It should accept connections from this machine only, and go on serving after a client leaves. Leave both running.
setup: |
  pkill -u learner -x x11vnc
  pkill -u learner -x Xvfb
  rm -f /tmp/.X3-lock /tmp/.X11-unix/X3
hints:
  - '`(Xvfb :3 -screen 0 800x600x24 > /dev/null 2>&1 &)`, then wait for the socket.'
  - 'The port is 5900 plus the display number.'
  - '`x11vnc` takes `-display`, `-rfbport`, `-localhost`, `-nopw`, `-forever` and `-bg`.'
checks:
  - name: the protocol answers on the port
    run: |
      bash -c 'exec 3<>/dev/tcp/127.0.0.1/5903; head -c 12 <&3'
    expect: |
      RFB 003.008
  - name: only this machine can reach it
    run: |
      ss -ltnH 'sport = :5903' | awk '{print $4}' | sort -u | sed 's/.*:/any:/; s/any:5903/5903/' | head -n 1
      ss -ltnH 'sport = :5903' | awk '{print $4}' | grep -cvE '^(127\.0\.0\.1|\[::1\]):'
    expect: |
      5903
      0
solution: |
  (Xvfb :3 -screen 0 800x600x24 > /dev/null 2>&1 &)
  until [ -S /tmp/.X11-unix/X3 ]; do sleep 0.1; done
  x11vnc -display :3 -rfbport 5903 -localhost -nopw -forever -quiet -bg -o /tmp/xvnc3.log
```

```mistakes
- Leaving a VNC server with no password listening on every address. Use `-localhost` with an ssh tunnel.
- Using XDMCP across an untrusted network. Nothing in it is encrypted.
- Mixing up slow keys and bounce keys. Slow keys ignore a short press. Bounce keys ignore a quick repeat.
- Setting a GNOME key in the wrong backend, then seeing no change. `dconf` and `keyfile` don't share their values.
- Expecting `x11vnc` to give each person their own desktop. It shows the screen that's already there.
```
