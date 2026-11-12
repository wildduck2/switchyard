---
id: the-x-window-system
title: "The X Window System"
summary: "X11 is a server that owns the screen and clients that ask it to draw. Run one on a virtual display, point programs at it with DISPLAY, control who may connect with xauth and xhost, set a keyboard layout, and read what a session complained about."
minutes: 35
objectives:
  - "Explain X11's clients, server, display manager and window manager, and what each one does"
  - Run programs against a virtual display, and read `DISPLAY`
  - Control who may connect to a display with `xauth` and `xhost`
  - Set a keyboard layout in `/etc/X11/xorg.conf.d`, and change one for a running session
  - Read `~/.xsession-errors`, and say what Wayland changes
sources:
  - title: "X(7)"
    url: https://www.x.org/releases/current/doc/man/man7/X.7.xhtml
  - title: "xorg.conf(5)"
    url: https://www.x.org/releases/current/doc/man/man5/xorg.conf.5.xhtml
  - title: "Xvfb(1)"
    url: https://www.x.org/releases/current/doc/man/man1/Xvfb.1.xhtml
  - title: "xauth(1)"
    url: https://www.x.org/releases/current/doc/man/man1/xauth.1.xhtml
  - title: "xhost(1)"
    url: https://www.x.org/releases/current/doc/man/man1/xhost.1.xhtml
resources:
  - title: "Wayland: the Wayland protocol"
    url: https://wayland.freedesktop.org/docs/html/ch01.html
    kind: docs
    note: "The project's own account of how it differs from X."
  - title: "Debian wiki: Xsession"
    url: https://wiki.debian.org/Xsession
    kind: guide
    note: "How a graphical login starts on Debian and Ubuntu."
---

## A server in front of you

Most people meet servers as machines far away. In X11 the words are the other way round: the **server** is the program that owns your screen, keyboard and mouse, and the **clients** are the programs that want a window. A client connects, asks the server to draw a line or show some text, and gets told about key presses and clicks.

They talk over a socket, so a client doesn't have to be on the same machine as the server. That's what `ssh -X` uses, as the lesson on ssh tunnels showed.

Two more parts make a desktop out of that:

| Part | Does | Examples |
|---|---|---|
| X server | Draws, and reads the keyboard and mouse | `X`, which is `Xorg`, and `Xvfb` |
| Client | Any program with a window | `xclock`, a browser, a text editor |
| Window manager | Puts title bars on windows and moves them. It's an ordinary client with one extra privilege | `mutter`, `kwin`, `xfwm4` |
| Display manager | Starts the server, shows the login screen, and starts your session | `gdm3`, `sddm`, `lightdm` |

```figure x-parts
On the left, a box for the display manager, with an arrow to the X server saying it starts the server, and an arrow to the session saying it starts the session after login. In the middle, the X server box holds the screen, keyboard and mouse, and listens on a socket named by the DISPLAY value. On the right, three client boxes connect to that socket: xclock, a browser and the window manager. The window manager's box notes that it is an ordinary client that frames the others.
```

The server has no idea what a title bar is. That job belongs to a client, and you're about to see a desktop with no window manager at all.

## A display with no screen

Nothing here has a screen, and `X` itself isn't installed. Its name is how you'd start the real server on a machine with graphics hardware, and it's a link to `Xorg`. What's here is `Xvfb`, the same server code drawing into memory. Programs can't tell the difference, which is why it's used to test graphical programs on machines with no monitor.

```console runnable
$ command -v X Xorg Xvfb
/usr/bin/Xvfb
$ readlink /usr/bin/X11
.
$ (Xvfb :7 -screen 0 800x600x24 > /dev/null 2>&1 &)
$ until [ -S /tmp/.X11-unix/X7 ]; do sleep 0.1; done
$ ls -l /tmp/.X11-unix/X7 | cut -d' ' -f1,3,4
srwxrwxrwx learner learner
```

`:7` is the display's number. `-screen 0 800x600x24` is one screen, 800 by 600, at 24 bits for each pixel. A display numbered 7 listens on the socket `/tmp/.X11-unix/X7`, which is what that `until` line waits for. `/usr/bin/X11` is an old path, kept as a link to its own folder for scripts that still name it.

## DISPLAY

A client finds its server through the `DISPLAY` variable, and it has nothing to go on without it:

```console runnable
$ xdpyinfo
xdpyinfo:  unable to open display "".
$ DISPLAY=:7 xdpyinfo | grep -E '^(name of display|version number|vendor string|X.Org version|number of extensions)|dimensions|depth of root'
name of display:    :7
version number:    11.0
vendor string:    The X.Org Foundation
X.Org version: 21.1.22
number of extensions:    23
  dimensions:    800x600 pixels (203x152 millimeters)
  depth of root window:    24 planes
$ DISPLAY=:7 xrandr
Screen 0: minimum 1 x 1, current 800 x 600, maximum 800 x 600
screen connected 800x600+0+0 0mm x 0mm
   800x600        0.00*
```

The value's full form is `HOST:DISPLAY.SCREEN`:

| Value | Means |
|---|---|
| `:7` | Display 7 on this machine, through its Unix socket |
| `:7.0` | The same, naming screen 0 |
| `localhost:10` | Display 10 over TCP, on port 6000 + 10. That's what `ssh -X` gives you |
| `server1:0` | Display 0 on `server1`, over TCP port 6000 |

A real server refuses TCP unless you start it with `-listen tcp`, so that last form almost never works today. Ssh's forwarding reaches the socket from the far side instead.

Now some clients. `xclock`, `xeyes` and `xlogo` are the small programs people use to test a display:

```console runnable
$ (DISPLAY=:7 xclock > /dev/null 2>&1 &)
$ (DISPLAY=:7 xeyes > /dev/null 2>&1 &)
$ until DISPLAY=:7 xwininfo -root -tree | grep -q xeyes; do sleep 0.1; done
$ DISPLAY=:7 xwininfo -root -tree | grep -E 'xclock|xeyes' | sed 's/^ *0x[0-9a-f]* //'
"xeyes": ("xeyes" "XEyes")  150x100+0+0  +0+0
"xclock": ("xclock" "XClock")  164x164+0+0  +0+0
$ DISPLAY=:7 xprop -root _NET_SUPPORTING_WM_CHECK
_NET_SUPPORTING_WM_CHECK:  no such atom on any window.
```

There's no window manager here. `_NET_SUPPORTING_WM_CHECK` is where a window manager announces itself, and no window has it. The end of each line says where the window sits, and both sit at `+0+0`, one on top of the other, since placing windows is the window manager's job and there isn't one. They have no title bars either, and nothing would move them.

Take a picture. `xwd` dumps a window to a file, and `xwud` would show that file again on a display:

```console runnable
$ mkdir -p ~/lab/x
$ DISPLAY=:7 xsetroot -solid grey
$ DISPLAY=:7 xwd -root -out ~/lab/x/shot.xwd
$ file ~/lab/x/shot.xwd | cut -d: -f2 | cut -c1-70
 X-Window screen dump image data, version X11, "xwdump", 800x600x24, 2
$ pkill -u learner -x xclock
$ pkill -u learner -x xeyes
```

`xsetroot` paints the background, which is called the *root window*. Every other window is its child. `xwd`'s file format is old and simple, and most modern tools won't open it.

`xvfb-run` wraps all of that up. It starts a server, gives it a cookie, runs one command, and stops the server:

```console runnable
$ xvfb-run -a sh -c 'echo "$DISPLAY"; xdpyinfo | grep dimensions'
:99
  dimensions:    1280x1024 pixels (325x260 millimeters)
```

`-a` picks a free display number. It's the usual way to run a graphical test in a build pipeline.

## Who may connect

A client that can reach the server can read every key press and take a picture of the screen. Access control is the only thing in the way, and there are two kinds.

`xhost` allows by name. It lists what's allowed, adds with `+` and removes with `-`:

```console runnable
$ DISPLAY=:7 xhost
access control enabled, only authorized clients can connect
```

`xauth` allows by secret, and it's the one a login uses. A **cookie** is a random value that the server and the client both hold. The server reads its copy from the file named by `-auth`. A client reads its copy from `~/.Xauthority`, or from the file named by `XAUTHORITY`. `mcookie` makes a good value, 32 hex digits long:

```console runnable
$ mcookie | wc -c
33
$ xauth -f ~/lab/x/cookie add :8 . $(mcookie)
xauth:  file /home/learner/lab/x/cookie does not exist
$ (Xvfb :8 -noreset -auth ~/lab/x/cookie -screen 0 800x600x24 > /dev/null 2>&1 &)
$ until [ -S /tmp/.X11-unix/X8 ]; do sleep 0.1; done
$ xauth -f ~/lab/x/cookie list | awk '{print $1, $2}' | sed 's/^[^/]*//'
/unix:8 MIT-MAGIC-COOKIE-1
$ XAUTHORITY=/dev/null DISPLAY=:8 xdpyinfo 2>&1 | head -n 2
Authorization required, but no authorization protocol specified
$ XAUTHORITY=~/lab/x/cookie DISPLAY=:8 xdpyinfo | sed -n 1p
name of display:    :8
```

In `xauth add`, `.` is a short way of saying the usual protocol, `MIT-MAGIC-COOKIE-1`, and the `does not exist` line is `xauth` telling you it's creating the file. The client with no cookie gets refused, and the one with the cookie gets in. `-noreset` will matter in a moment.

`xhost` can let someone in without the cookie:

```console runnable
$ XAUTHORITY=~/lab/x/cookie DISPLAY=:8 xhost +si:localuser:learner
localuser:learner being added to access control list
$ XAUTHORITY=/dev/null DISPLAY=:8 xdpyinfo | sed -n 1p
name of display:    :8
$ XAUTHORITY=~/lab/x/cookie DISPLAY=:8 xhost
access control enabled, only authorized clients can connect
SI:localuser:learner
$ XAUTHORITY=~/lab/x/cookie DISPLAY=:8 xhost -si:localuser:learner
localuser:learner being removed from access control list
$ pkill -u learner -x Xvfb
```

`si:localuser:NAME` means a local user, which the server checks through the socket. That one's reasonable, and an Ubuntu login adds it for you. `xhost +` is not. `xhost +` on its own turns access control off, so that anyone who can reach the server gets in, and it's the line to look for when someone's advice says "it fixes the error". If a program as root can't open your display, give it your cookie with `XAUTHORITY=~/.Xauthority` instead.

## Keyboard layouts

Keys send numbers, and a *keymap* says what each number means. `setxkbmap` changes the keymap of a running server, and that's the fix for one session:

```console runnable
$ (Xvfb :7 -screen 0 800x600x24 > /dev/null 2>&1 &)
$ until [ -S /tmp/.X11-unix/X7 ]; do sleep 0.1; done
$ DISPLAY=:7 setxkbmap -query
rules:      evdev
model:      pc105
layout:     us
$ DISPLAY=:7 xmodmap -pke | grep -E '^keycode +(29|52) '
keycode  29 = y Y y Y
keycode  52 = z Z z Z
$ DISPLAY=:7 setxkbmap de
$ DISPLAY=:7 setxkbmap -query
rules:      evdev
model:      pc105
layout:     us
```

It still says `us`, and `setxkbmap` isn't broken. **An X server resets itself when its last client disconnects**: it forgets its keymap, its resources and its access list, and starts again as if it were new. `setxkbmap` was the only client, so its change lasted until it exited. A real desktop always has clients connected, and you'll only see this on a bare display. Keep one client running, or start the server with `-noreset`, as the cookie display did:

```console runnable
$ (DISPLAY=:7 xeyes > /dev/null 2>&1 &)
$ until DISPLAY=:7 xwininfo -root -tree | grep -q xeyes; do sleep 0.1; done
$ DISPLAY=:7 setxkbmap de
$ DISPLAY=:7 setxkbmap -query
rules:      evdev
model:      pc105
layout:     de
$ DISPLAY=:7 xmodmap -pke | grep -E '^keycode +(29|52) '
keycode  29 = z Z z Z leftarrow yen leftarrow
keycode  52 = y Y y Y guillemotright U203A guillemotright
```

Those are the same two keys, and on a German layout `Y` and `Z` trade places, so the keycodes didn't change and the answers did. `xmodmap` is the older tool that reads and edits that table. `xkbcomp :7 -` prints the whole keymap in the modern format. It's thousands of lines, so `xkbcomp` is mostly what `setxkbmap` calls.

To make a layout permanent, the server's configuration has to say so. The server reads `/etc/X11/xorg.conf` if it exists, and every file in `/etc/X11/xorg.conf.d/`. Modern machines usually have no `xorg.conf` at all, since `Xorg` works out its hardware at startup. The folder holds only what you want to differ.

That's a system change, so it happens in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ ls /etc/X11
Xreset  Xreset.d  Xresources  Xsession  Xsession.d  Xsession.options  app-defaults  fonts  rgb.txt  xkb  xorg.conf.d
$ ls /etc/X11/xorg.conf /etc/X11/xorg.conf.d
ls: cannot access '/etc/X11/xorg.conf': No such file or directory
/etc/X11/xorg.conf.d:
$ printf '%s\n' 'Section "InputClass"' '    Identifier "system keyboard"' '    MatchIsKeyboard "on"' '    Option "XkbLayout" "de"' '    Option "XkbModel" "pc105"' 'EndSection' | sudo tee /etc/X11/xorg.conf.d/00-keyboard.conf
Section "InputClass"
    Identifier "system keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "de"
    Option "XkbModel" "pc105"
EndSection
$ sudo rm /etc/X11/xorg.conf.d/00-keyboard.conf
$ exit
logout
```

An `InputClass` section applies to every device that matches it, and this one matches keyboards. `localectl set-x11-keymap de pc105` writes that same file for you, on a machine where `systemd-localed` is allowed to. `Xvfb` doesn't read any of this, since it isn't `Xorg`, so you can't see this file take effect here. On a real machine, it takes effect at the next start of the server.

`xorg.conf` has more section types, and you'll mostly see them in old advice, or for a machine with a difficult graphics card:

| Section | Holds |
|---|---|
| `Files` | Paths to fonts and modules |
| `ServerFlags` | Settings for the whole server |
| `Module` | Extra modules to load |
| `InputDevice`, `InputClass` | Keyboards and mice |
| `Device` | The graphics card and its driver |
| `Monitor` | A monitor's sync ranges |
| `Screen` | Pairs a device with a monitor, and sets depth and modes |
| `ServerLayout` | Ties the screens and input devices together |

`Xorg -configure` writes a starting file, and `/var/log/Xorg.0.log` says what the server made of it.

`xrandr` sets resolution and rotation for a running server. `xset` handles the rest of the live settings, and `xrdb` loads *resources*, the old per-program settings:

```console runnable
$ DISPLAY=:7 xset q | grep -E 'auto repeat:|repeat delay'
  auto repeat:  on    key click percent:  0    LED mask:  00000000
  auto repeat delay:  660    repeat rate:  25
$ printf 'XClock.update: 1\n' | DISPLAY=:7 xrdb -merge
$ DISPLAY=:7 xrdb -query
XClock.update:	1
```

## When a session goes wrong

A display manager starts your session by running a script, and on Ubuntu that's `/etc/X11/Xsession`. Its first job is to choose where errors go:

```console runnable
$ grep -n 'ERRFILE=' /etc/X11/Xsession
61:ERRFILE=$HOME/.xsession-errors
85:elif ERRFILE=$(mktemp 2> /dev/null); then
$ ls /etc/X11/Xsession.d | head -n 4
20x11-common_process-args
30x11-common_xresources
35x11-common_xhost-local
40x11-common_xsessionrc
$ grep -n 'xhost' /etc/X11/Xsession.d/35x11-common_xhost-local
3:# If xhost (from x11-xserver-utils) is installed, use it to give access
5:# Unlike other uses of xhost, this is safe since the kernel can check
8:if type xhost >/dev/null 2>&1; then
9:  xhost +si:localuser:$(id -un) || :
```

So everything your graphical programs print to their standard error ends up in `~/.xsession-errors`. Each script in `Xsession.d` handles one step of starting a session, and you can see the `xhost` line from the last section in one of them. It's the first place to look when a session dies right after login and drops you back at the login screen.

A session's programs come from `~/.xsession`, if it exists. Here's a very short one, with a mistake in it:

```sh runnable
printf '%s\n' '#!/bin/sh' 'echo "session started on $DISPLAY" >&2' 'xsetroot -solid grey' 'no-such-window-manager' > ~/.xsession
chmod +x ~/.xsession
```

```console runnable
$ DISPLAY=:7 timeout 20 /etc/X11/Xsession; echo status $?
status 127
$ grep -E 'session started|no-such' ~/.xsession-errors
Xsession: X session started for learner at Sat Nov  7 07:27:14 UTC 2026
session started on :7
/home/learner/.xsession: 4: no-such-window-manager: not found
$ rm ~/.xsession ~/.xsession-errors
$ pkill -u learner -x xeyes
$ pkill -u learner -x Xvfb
```

That's the failure you'd meet at a real login screen. The session script fails, the session ends, the display manager shows the login screen again, and the reason is sitting in that file. Log in on a text console (Ctrl+Alt+F3) to read it.

## The display manager

The display manager is an ordinary service. It's named `display-manager.service`, a link set when the package is installed, and on Debian and Ubuntu `/etc/X11/default-display-manager` also says which one's chosen. There's none here. To get a text login on a graphical machine, `systemctl set-default multi-user.target` is what you want, as the lesson on targets showed.

## What Wayland changes

Wayland is the replacement for X11, and it's the default on GNOME and KDE on most current distributions. It's not a program. It's a protocol, and there's no separate server: the program that manages the windows is also the display server, and it's called the *compositor*. `mutter` and `kwin` both do this.

| | X11 | Wayland |
|---|---|---|
| Who draws | The server draws for clients, or shows what they drew | Clients draw into their own buffers, and the compositor combines them |
| Window manager | A separate client | Part of the compositor |
| Finding it | `DISPLAY=:0` | `WAYLAND_DISPLAY=wayland-0`, a socket in `$XDG_RUNTIME_DIR` |
| One client reading another | Any client can read every key and take a screenshot | Not allowed. Screenshots go through a portal that asks you |
| Over the network | Part of the design | Not part of it. `waypipe` adds something similar |
| Access control | `xauth`, `xhost` | The socket's permissions |
| Old programs | | `Xwayland`, an X server that runs as a Wayland client |

A session says which it is in `XDG_SESSION_TYPE`, as `x11` or `wayland`. `xhost`, `xrandr`, `xset` and `ssh -X` belong to X11, and they do little or nothing to a Wayland session. A program using `Xwayland` still sees a `DISPLAY`, and that's why `xclock` keeps working there.

## The commands

| Command | What it does |
|---|---|
| `Xvfb :N -screen 0 WxHxD` | Run a display with no screen |
| `xvfb-run -a CMD` | Run one command on a throwaway display |
| `DISPLAY=:N CMD` | Point one program at a display |
| `xdpyinfo` / `xwininfo -root -tree` | Read the display, or its windows |
| `xprop` | Read a window's properties |
| `xrandr` | Show or change the screen's size |
| `xclock` / `xeyes` / `xlogo` | Small clients for testing |
| `xsetroot -solid COLOUR` | Paint the root window |
| `xwd` / `xwud` | Dump a window to a file, or show a dump |
| `xauth add` / `list` | Add or list a cookie |
| `mcookie` | Print a random cookie |
| `xhost` / `xhost +si:localuser:NAME` / `xhost -...` | List, add or remove what's allowed |
| `setxkbmap LAYOUT` / `-query` | Change the running layout, or read it |
| `xkbcomp` / `xmodmap -pke` | Print the keymap |
| `xset q` / `xrdb -query` | Read live settings or resources |

## Practice

```quiz
id: x-who-server
question: 'You run a browser on a remote machine over `ssh -X`, and its window appears on your laptop. Where is the X server?'
options:
  - text: 'On your laptop. The browser, on the far machine, is its client'
    correct: true
  - text: 'On the remote machine, since it''s the one running the program'
  - text: 'In `sshd`, which draws the window'
  - text: 'There are two, one at each end'
explain: 'The server owns the screen, and your screen is on the laptop. The program is a client wherever it runs.'
```

```quiz
id: x-wm
question: 'A program''s window has no title bar, and it can''t be moved. The program itself works. What''s the likeliest cause?'
options:
  - text: 'No window manager is running'
    correct: true
  - text: 'The X server is out of memory'
  - text: '`DISPLAY` points at the wrong screen'
  - text: 'The keymap didn''t load'
explain: 'Title bars and placement come from the window manager, an ordinary client. With none running, windows appear bare and stay where they''re put, as `xclock` and `xeyes` did at `+0+0`.'
```

```quiz
id: x-display-value
question: 'What does `DISPLAY=localhost:10` tell a client to connect to?'
options:
  - text: 'TCP port 6010 on this machine'
    correct: true
  - text: 'The socket `/tmp/.X11-unix/X10`'
  - text: 'TCP port 10 on this machine'
  - text: 'Screen 10 of display 0'
explain: 'A host name in the value means TCP, on port 6000 plus the display number. That''s what `ssh -X` sets, with sshd listening on that port. Leaving the host out means the Unix socket.'
```

```quiz
id: x-xhost-plus
question: 'Someone''s advice for "cannot open display" is to run `xhost +`. What does it do?'
options:
  - text: 'Turns access control off, so anyone who can reach the server can read your keys and screen'
    correct: true
  - text: 'Adds the current user to the allowed list'
  - text: 'Creates a new cookie in `~/.Xauthority`'
  - text: 'Sets `DISPLAY` for every program'
explain: 'With no name, `+` disables the check for everyone. `xhost +si:localuser:NAME` allows one local user, and passing `XAUTHORITY` hands over the cookie.'
```

```quiz
id: x-reset
question: 'You start `Xvfb :2`, run `DISPLAY=:2 setxkbmap fr`, and `setxkbmap -query` still says `us`. No other program is connected. What happened?'
options:
  - text: 'The server reset when `setxkbmap`, its last client, disconnected'
    correct: true
  - text: '`Xvfb` has no keyboard, so it refuses a keymap'
  - text: 'The `fr` layout has to be generated first with `locale-gen`'
  - text: '`setxkbmap` needs root'
explain: 'An X server starts over when its last client leaves. Keep a client connected, or start the server with `-noreset`.'
```

```quiz
id: x-xorg-conf-d
question: 'You want a German layout for every keyboard on a machine, at every login. What do you do?'
options:
  - text: 'Add an `InputClass` section with `XkbLayout "de"` in a file under `/etc/X11/xorg.conf.d/`'
    correct: true
  - text: 'Run `setxkbmap de`, which saves itself for later'
  - text: 'Set `LANG=de_DE.UTF-8`'
  - text: 'Run `xmodmap -pke`'
explain: '`setxkbmap` changes a running server only, and it''s gone when that server stops. A locale says nothing about the keyboard. `xmodmap -pke` only prints.'
```

```quiz
id: x-xsession-errors
question: 'After you log in on a graphical screen, it blinks and returns to the login screen. Where do you look first?'
options:
  - text: '`~/.xsession-errors`, read from a text console'
    correct: true
  - text: '`/etc/X11/xorg.conf`'
  - text: '`xdpyinfo`'
  - text: '`/etc/motd`'
explain: 'The session script sends standard error there, so a failure in your session leaves its reason in that file. The X server started fine, since you saw a login screen.'
```

```quiz
id: x-wayland
question: 'On a Wayland session, a screen recorder that uses X11 calls sees only blank windows, or only other X11 programs. Why?'
options:
  - text: 'Wayland doesn''t let one client read another. An X11 program sees only what `Xwayland` holds'
    correct: true
  - text: 'Wayland has no screen'
  - text: '`DISPLAY` is unset on every Wayland session'
  - text: 'Wayland clients draw with the X server'
explain: 'Clients draw into their own buffers and the compositor combines them. Capture goes through a portal that asks you, so older tools can''t see past `Xwayland`.'
```

```task
id: x-virtual
title: Run a display and photograph it
goal: |
  Using only your own programs, in the node:

  1. Run a virtual display numbered `:5`, with one screen of 640x480 at a depth of 24, that doesn't reset when its last client leaves. Leave it running.
  2. Paint its root window `grey`.
  3. Dump the root window to `/home/learner/lab/x/shot.xwd`.
setup: |
  pkill -u learner -x Xvfb
  rm -rf /home/learner/lab/x /tmp/.X5-lock /tmp/.X11-unix/X5
  mkdir -p /home/learner/lab/x
  chown learner:learner /home/learner/lab/x
hints:
  - '`(Xvfb :5 -noreset -screen 0 640x480x24 > /dev/null 2>&1 &)` leaves it running after the subshell ends.'
  - '`DISPLAY=:5` in front of a command points that one command at the display.'
  - '`xsetroot -solid grey`, then `xwd -root -out FILE`.'
checks:
  - name: the display answers
    run: |
      DISPLAY=:5 xdpyinfo | awk '/dimensions/ {print $2}'
    expect: |
      640x480
  - name: it keeps what clients set
    run: |
      pgrep -u learner -a -x Xvfb | grep -c -e '-noreset'
    expect: |
      1
  - name: the picture is of that screen
    run: |
      file /home/learner/lab/x/shot.xwd | grep -o '640x480x24'
    expect: |
      640x480x24
solution: |
  (Xvfb :5 -noreset -screen 0 640x480x24 > /dev/null 2>&1 &)
  until [ -S /tmp/.X11-unix/X5 ]; do sleep 0.1; done
  DISPLAY=:5 xsetroot -solid grey
  DISPLAY=:5 xwd -root -out ~/lab/x/shot.xwd
```

```task
id: x-cookie
title: Lock a display with a cookie
goal: |
  In the node:

  1. Make the cookie file `/home/learner/lab/x/cookie`, holding a cookie for display `:6`.
  2. Run a virtual display `:6` that requires it, and leave it running.

  A client with no cookie must be refused, and a client with `XAUTHORITY` set to that file must get in.
setup: |
  pkill -u learner -x Xvfb
  rm -rf /home/learner/lab/x /tmp/.X6-lock /tmp/.X11-unix/X6
  mkdir -p /home/learner/lab/x
  chown learner:learner /home/learner/lab/x
hints:
  - '`xauth -f FILE add :6 . $(mcookie)` makes the file.'
  - '`-auth FILE` tells `Xvfb` to read it.'
  - 'Test with `XAUTHORITY=/dev/null DISPLAY=:6 xdpyinfo`, which should fail.'
checks:
  - name: the cookie gets in
    run: |
      XAUTHORITY=/home/learner/lab/x/cookie DISPLAY=:6 xdpyinfo | awk '/name of display/ {print $4}'
    expect: |
      :6
  - name: no cookie is refused
    run: |
      XAUTHORITY=/dev/null DISPLAY=:6 xdpyinfo 2>&1 | grep -c 'unable to open display'
    expect: |
      1
solution: |
  xauth -f ~/lab/x/cookie add :6 . $(mcookie)
  (Xvfb :6 -auth ~/lab/x/cookie -screen 0 800x600x24 > /dev/null 2>&1 &)
  until [ -S /tmp/.X11-unix/X6 ]; do sleep 0.1; done
```

```task
id: x-keyboard
title: Set the system's keyboard
goal: |
  In the lab machine, make a French layout (`fr`) on a `pc105` keyboard the default for every keyboard, in the file `/etc/X11/xorg.conf.d/00-keyboard.conf`. It holds one `InputClass` section.
setup: |
  lab stop
  lab run 'rm -f /etc/X11/xorg.conf.d/*'
hints:
  - 'The section starts with `Section "InputClass"`, and ends with `EndSection`.'
  - 'Inside: an `Identifier`, `MatchIsKeyboard "on"`, and one `Option` for each of `XkbLayout` and `XkbModel`.'
  - '`printf ''%s\n'' LINE LINE ... | sudo tee FILE` writes it from one command.'
checks:
  - name: the section is whole
    run: |
      lab run 'grep -cE "^ *(Section \"InputClass\"|MatchIsKeyboard \"on\"|EndSection)" /etc/X11/xorg.conf.d/00-keyboard.conf'
    expect: |
      3
    timeout: 120
  - name: the layout and the model
    run: |
      lab run 'grep -oE "\"Xkb(Layout|Model)\" +\"[a-z0-9]+\"" /etc/X11/xorg.conf.d/00-keyboard.conf | tr -s " " | sort'
    expect: |
      "XkbLayout" "fr"
      "XkbModel" "pc105"
solution: |
  lab run "printf '%s\n' 'Section \"InputClass\"' '    Identifier \"system keyboard\"' '    MatchIsKeyboard \"on\"' '    Option \"XkbLayout\" \"fr\"' '    Option \"XkbModel\" \"pc105\"' 'EndSection' > /etc/X11/xorg.conf.d/00-keyboard.conf"
```

```mistakes
- Running `xhost +` to fix a display error. It removes access control. Pass the cookie with `XAUTHORITY`, or name one local user.
- Reading "server" as a machine far away. The X server is what's in front of you.
- Using `setxkbmap` for a permanent change. It's gone when the server stops.
- Testing a setting on a bare virtual display, and finding it gone. The server reset when your command left.
- Trying `sudo xclock` and being surprised. Root has its own home, so it doesn't have your `~/.Xauthority`.
- Debugging a login loop from the login screen. Go to a text console, and read `~/.xsession-errors`.
- Following X11 advice on a Wayland session. `XDG_SESSION_TYPE` says which you have.
```
