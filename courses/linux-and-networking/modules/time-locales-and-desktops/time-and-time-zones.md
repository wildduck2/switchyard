---
id: time-and-time-zones
title: "Time and time zones"
summary: "Linux keeps one clock counting seconds in UTC, and a time zone only changes how a reading is printed. Format times with date, read and compile the zone files, set a machine's zone with timedatectl, and tell the system clock from the hardware clock."
minutes: 35
objectives:
  - Read and set the time zone with `timedatectl`, `tzselect`, `TZ`, `/etc/localtime` and `/etc/timezone`
  - Format any moment with `date`, and convert it between zones
  - Read a zone's rules with `zdump`, and compile a zone of your own with `zic`
  - Tell the system clock from the hardware clock, and move a time between them with `hwclock`
sources:
  - title: "date(1)"
    url: https://man7.org/linux/man-pages/man1/date.1.html
  - title: "timedatectl(1)"
    url: https://www.freedesktop.org/software/systemd/man/latest/timedatectl.html
  - title: "hwclock(8)"
    url: https://man7.org/linux/man-pages/man8/hwclock.8.html
  - title: "tzfile(5)"
    url: https://man7.org/linux/man-pages/man5/tzfile.5.html
  - title: "zic(8)"
    url: https://man7.org/linux/man-pages/man8/zic.8.html
resources:
  - title: "Sources for time zone and daylight saving time data"
    url: https://data.iana.org/time-zones/tz-link.html
    kind: reference
    note: "The project behind `/usr/share/zoneinfo`, with why the zones are named after cities."
---

## One clock, printed many ways

The kernel keeps one number for the time: seconds since midnight on 1 January 1970, UTC. That moment is called the *epoch*. There is no time zone in that number. A time zone is a rule applied at the very end, when a program prints the number for a person.

`date` prints the current time. `+%s` asks for the raw number:

```console runnable
$ date +%s
1794343864
$ date
Tue Nov 10 20:51:04 UTC 2026
$ date -u
Tue Nov 10 20:51:04 UTC 2026
```

`-u` prints in UTC. The first line is the number the kernel holds, and the next two are the same moment printed two ways. On this node they look alike because the node's zone is UTC.

Now take one fixed moment, so that the output below is what you'll get too. `-d @NUMBER` gives `date` a moment to print in place of now, and setting `TZ` on the command line changes the zone for that one command:

```console runnable
$ date -u -d @1790000000
Mon Sep 21 14:13:20 UTC 2026
$ TZ=Asia/Tokyo date -d @1790000000
Mon Sep 21 23:13:20 JST 2026
$ TZ=America/New_York date -d @1790000000
Mon Sep 21 10:13:20 EDT 2026
$ TZ=Asia/Kolkata date -d @1790000000
Mon Sep 21 19:43:20 IST 2026
```

Those four lines are the same second. Tokyo is nine hours ahead of UTC. New York is four hours behind on this date. Kolkata is five and a half ahead, because zones don't have to differ by whole hours.

This is why servers log in UTC, and why a log line that says `14:13` means nothing until you know its zone.

## Formatting a time

`date` takes a format after a `+`. Each `%` letter is one field:

```console runnable
$ date -u -d @1790000000 '+%Y-%m-%d %H:%M:%S'
2026-09-21 14:13:20
$ date -u -d @1790000000 '+%a %b %e, week %V, day %j of the year'
Mon Sep 21, week 39, day 264 of the year
$ TZ=Asia/Tokyo date -d @1790000000 '+%H:%M %Z (%z)'
23:13 JST (+0900)
$ date -u -d @1790000000 -I
2026-09-21
$ date -u -d @1790000000 -Iseconds
2026-09-21T14:13:20+00:00
$ date -u -d @1790000000 -R
Mon, 21 Sep 2026 14:13:20 +0000
```

| Field | Means |
|---|---|
| `%Y` `%m` `%d` | Year, month and day of the month |
| `%H` `%M` `%S` | Hour on a 24-hour clock, minute and second |
| `%a` `%b` | Short weekday and month name, in the locale's language |
| `%e` | Day of the month, padded with a space |
| `%V` `%j` | ISO week number, and day of the year |
| `%Z` `%z` | The zone's abbreviation, and its offset from UTC |
| `%s` | Seconds since the epoch |

`-I` prints ISO 8601 and `-R` prints the form email headers use. Neither needs a format of your own.

`-d` also reads dates written for people, and it converts the other way too. A zone name inside the string says which zone the words are in:

```console runnable
$ date -u -d '2026-07-01 12:00 UTC' +%s
1782907200
$ date -u -d 'TZ="Asia/Tokyo" 2026-07-01 12:00'
Wed Jul  1 03:00:00 UTC 2026
$ date -u -d '2026-07-01 12:00 UTC + 3 days'
Sat Jul  4 12:00:00 UTC 2026
$ TZ=Europe/London date -d '2026-07-01 12:00 UTC' '+%H:%M %Z'
13:00 BST
$ TZ=Europe/London date -d '2026-12-01 12:00 UTC' '+%H:%M %Z'
12:00 GMT
```

The last two ask London for noon UTC in summer and in winter. The offset and the abbreviation both changed, because the zone's rules changed. A fixed offset such as `+01:00` can't describe that, and it's why zones are named after places.

## Where the zones live

A zone is a file. `/usr/share/zoneinfo/` holds one for each place, and the name you give `TZ` is a path inside that folder:

```console runnable
$ ls /usr/share/zoneinfo | head -n 8
Africa
America
Antarctica
Arctic
Asia
Atlantic
Australia
Etc
$ ls /usr/share/zoneinfo/Africa | wc -l
53
$ file /usr/share/zoneinfo/Asia/Tokyo
/usr/share/zoneinfo/Asia/Tokyo: timezone data (fat), version 2, 4 gmt time flags, 4 std time flags, no leap seconds, 9 transition times, 4 local time types, 12 abbreviation chars
$ ls -l /usr/share/zoneinfo/Asia/Tokyo
-rw-r--r-- 1 root root 309 Jul 17 12:43 /usr/share/zoneinfo/Asia/Tokyo
$ tail -n 1 /usr/share/zoneinfo/Asia/Tokyo
JST-9
$ tail -n 1 /usr/share/zoneinfo/Europe/London
GMT0BST,M3.5.0/1,M10.5.0
```

Each one is a compiled binary, documented in `tzfile(5)`. It holds every change of offset that place has had, as a table of moments, followed by one text line. `tail -n 1` shows that line: a POSIX `TZ` rule for all dates after the table ends.

`JST-9` gives the abbreviation and then the offset. POSIX writes the offset as what you add to *local* time to reach UTC, which is the reverse of how people say it, so Tokyo, nine hours ahead, has a minus sign. London's line says GMT in winter, BST in summer (`M3.5.0/1` is the last Sunday of March at 1:00, and `M10.5.0` is the last Sunday of October).

`TZ` takes that kind of rule too, with no file at all:

```console runnable
$ TZ=JST-9 date -d @1790000000 '+%H:%M %Z'
23:13 JST
$ TZ=XYZ-3:30 date -d @1790000000 '+%H:%M %Z'
17:43 XYZ
$ TZ=Mars/Olympus date -d @1790000000 '+%H:%M %Z'
14:13 Mars
```

The last line is the trap. `Mars/Olympus` isn't a file, so the C library gives up on it and prints UTC under a piece of the name you typed. No error, and a time that looks fine. A typo in `TZ` can go unnoticed for months.

## Reading a zone's rules

`zdump` prints what a zone file says. Given a zone, it prints the time there now. With `-v` it prints every change, and `-c` limits the years:

```console runnable
$ zdump Asia/Tokyo Europe/London
Asia/Tokyo     Wed Nov 11 05:51:07 2026 JST
Europe/London  Tue Nov 10 20:51:07 2026 GMT
$ zdump -v -c 2026,2027 Europe/London | grep ' 2026 '
Europe/London  Sun Mar 29 00:59:59 2026 UT = Sun Mar 29 00:59:59 2026 GMT isdst=0 gmtoff=0
Europe/London  Sun Mar 29 01:00:00 2026 UT = Sun Mar 29 02:00:00 2026 BST isdst=1 gmtoff=3600
Europe/London  Sun Oct 25 00:59:59 2026 UT = Sun Oct 25 01:59:59 2026 BST isdst=1 gmtoff=3600
Europe/London  Sun Oct 25 01:00:00 2026 UT = Sun Oct 25 01:00:00 2026 GMT isdst=0 gmtoff=0
$ zdump -v -c 2026,2027 Asia/Tokyo | grep -c ' 2026 '
0
```

Without the `grep`, `zdump -v` also prints the very first and last moments it can represent, with `gmtime failed` beside them, and those aren't changes at all. So the `grep` keeps the lines for 2026.

Each change takes two lines: the last second before it and the first second after it. `isdst=1` means summer time is on, and `gmtoff` is the offset in seconds. London has a change in March and one in October. Japan has no summer time, so it has no line for 2026 at all.

## Compiling a zone

`zic` is the zone compiler. It reads a short text format and writes those binary files. You don't need it on a normal day, since zones come in the `tzdata` package, but one small zone shows that nothing here is magic.

`-d` sends the output somewhere you can write:

```sh runnable
mkdir -p ~/lab/time/zones
cd ~/lab/time
printf '%s\n' 'Zone Lab/Base 3:30 - LAB' > base.zi
```

```console runnable
$ cat base.zi
Zone Lab/Base 3:30 - LAB
$ zic -d zones base.zi
$ file zones/Lab/Base
zones/Lab/Base: timezone data (slim), version 2, no gmt time flags, no std time flags, no leap seconds, no transition times, 1 local time type, 4 abbreviation chars
$ tail -n 1 zones/Lab/Base
LAB-3:30
$ TZ=:$HOME/lab/time/zones/Lab/Base date -d @1790000000 '+%H:%M %Z (%z)'
17:43 LAB (+0330)
```

The line reads: a zone named `Lab/Base`, three and a half hours ahead, no summer-time rules (`-`), abbreviated `LAB`. A `TZ` that starts with `:` and a `/` names a file by its full path, so it's read without needing to be in `/usr/share/zoneinfo`.

## tzselect

`tzselect` asks where you are and prints the zone's name. It changes nothing. It's a helper for when you don't know the name:

```console runnable
$ printf '%s\n' 1 14 1 | tzselect 2>/dev/null
Africa/Cairo
$ printf '%s\n' 1 14 1 | tzselect 2>&1 | grep -A 3 'will be used'
TZ='Africa/Cairo' will be used.
Selected time is now:	Tue Nov 10 22:51:08 EET 2026.
Universal Time is now:	Tue Nov 10 20:51:08 UTC 2026.
Is the above information OK?
```

The three answers were `1` for Africa, `14` for Egypt, and `1` for yes. Its questions go to standard error, and the answer alone goes to standard output, so a script can catch it.

Run at a terminal, with nothing piped, it adds some advice: append `TZ='Africa/Cairo'; export TZ` to your `~/.profile`. That sets the zone for one user. For a whole machine, read on.

## The machine's zone

When `TZ` isn't set, programs read `/etc/localtime`. It's a symbolic link to one of the files above, and it's all a machine's time zone is. `timedatectl` reads and sets it. It needs systemd, so go into the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ timedatectl
               Local time: Tue 2026-11-10 20:51:12 UTC
           Universal time: Tue 2026-11-10 20:51:12 UTC
                 RTC time: n/a
                Time zone: Etc/UTC (UTC, +0000)
System clock synchronized: no
              NTP service: inactive
          RTC in local TZ: no
$ ls -l /etc/localtime
lrwxrwxrwx 1 root root 27 Oct 29 09:44 /etc/localtime -> /usr/share/zoneinfo/Etc/UTC
$ timedatectl list-timezones | wc -l
485
$ timedatectl list-timezones | grep -E '^Africa/C'
Africa/Cairo
Africa/Casablanca
Africa/Ceuta
Africa/Conakry
$ sudo timedatectl set-timezone Asia/Tokyo
$ ls -l /etc/localtime
lrwxrwxrwx 1 root root 32 Nov 11 05:51 /etc/localtime -> ../usr/share/zoneinfo/Asia/Tokyo
$ date -d @1790000000 '+%H:%M %Z'
23:13 JST
$ timedatectl show -p Timezone --value
Asia/Tokyo
$ sudo timedatectl set-timezone Etc/UTC
$ exit
logout
```

`set-timezone` did nothing more than move the link. Here's what `timedatectl`'s fields say:

| Field | Means |
|---|---|
| `Local time` | The system clock, in the machine's zone |
| `Universal time` | The same clock, in UTC |
| `RTC time` | The hardware clock. `n/a` here, since a container has none |
| `Time zone` | The zone's name, its abbreviation and its offset |
| `System clock synchronized` | Whether something has told the kernel the clock is in step |
| `NTP service` | Whether a time service is running |
| `RTC in local TZ` | Whether the hardware clock holds local time rather than UTC |

You can do the same by hand, on any Linux at all, with `ln -sf /usr/share/zoneinfo/Asia/Tokyo /etc/localtime`.

You'll also read about `/etc/timezone`. It's a text file with the zone's name in it, which older Debian and Ubuntu kept next to the link, and which `dpkg-reconfigure tzdata` wrote. See what this Ubuntu does with it:

```console runnable
$ lab run 'cat /etc/timezone; ls /etc/localtime'
cat: /etc/timezone: No such file or directory
/etc/localtime
```

It's gone. If a script of yours reads `/etc/timezone`, it needs to read the link instead (`timedatectl show -p Timezone --value`, or `readlink /etc/localtime`). Red Hat's systems never had the file.

## Setting the clock

`date -s` and `timedatectl set-time` set the system clock, and both need the `CAP_SYS_TIME` capability. A clock belongs to a whole kernel, so a container shouldn't hold that. You can read whether a shell does. It's bit 25 of the capability bounding set, which `/proc/self/status` prints in hex:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ grep CapBnd /proc/self/status
CapBnd:	00000004fdecbfff
$ echo $(( 0x$(awk '/CapBnd/ { print $2 }' /proc/self/status) >> 25 & 1 ))
0
$ exit
logout
```

`0` means this shell, and everything it starts, can't set the clock, sudo or not. So in a `lab` shell, `timedatectl set-time` is refused:

```console
$ sudo timedatectl set-time '2030-01-01 00:00:00'
Failed to set time: Access denied
```

**Don't try this outside the VM.** Your node is a privileged container, and `lab run` enters the machine with the node's capabilities, not the machine's. In either place `sudo date -s` works, and it moves the clock of the kernel that all your containers share. It happened while this lesson was being written, and every container on that Docker jumped four years ahead until the clock was set back.

The next part is safe because the VM has a kernel, and clocks, of its own.

## Two clocks

So far there's been one clock. There are really two:

```figure clocks
Three layers side by side. On the left a network box with NTP servers sends time over UDP port 123 to chronyd, which disciplines the system clock in the kernel. The system clock is a counter in memory that holds seconds since the epoch in UTC, and date, timedatectl and every program read it. Below it the hardware clock, a battery-backed chip, keeps running when the machine is off. An arrow labelled hwclock --hctosys and boot goes from the hardware clock up to the system clock, and an arrow labelled hwclock --systohc and rtcsync goes back down. On the right the time zone is applied only at the point of printing, from /etc/localtime or TZ.
```

The **system clock** is the kernel's counter. It's in memory, it's what the `date` command reads, and it disappears at power-off.

The **hardware clock**, or real-time clock (RTC), is a small chip on the motherboard with its own battery. It keeps counting when the machine is off, but it's not very accurate, and it can't do time zones.

At boot the kernel reads the RTC once to set the system clock. After that the two run on their own and drift apart. `hwclock` is the tool that reads and writes the chip. It isn't in the node, which has no such chip of its own. Try it in the VM:

```console runnable
$ vm run 'ls -l /dev/rtc*; cat /sys/class/rtc/rtc0/name'
lrwxrwxrwx 1 root root       4 Nov 10 20:51 /dev/rtc -> rtc0
crw-rw---- 1 root clock 247, 0 Nov 10 20:53 /dev/rtc0
rtc_cmos PNP0B00:00
$ vm run 'hwclock --show; date'
2026-11-10 20:54:11.582658+00:00
Tue Nov 10 20:54:11 UTC 2026
$ vm run timedatectl
               Local time: Tue 2026-11-10 20:54:21 UTC
           Universal time: Tue 2026-11-10 20:54:21 UTC
                 RTC time: Tue 2026-11-10 20:54:21
                Time zone: Etc/UTC (UTC, +0000)
System clock synchronized: no
              NTP service: active
          RTC in local TZ: no
```

The VM's RTC is QEMU's emulated `rtc_cmos` chip, and `RTC time` now has a value.

Now pull the two clocks apart. `date -s` moves only the system clock:

```console runnable
$ vm run "systemctl stop chrony; date -s '2030-01-01 12:00:00'; date; hwclock --show"
Tue Jan  1 12:00:00 UTC 2030
2026-11-10 20:54:27.817654+00:00
$ vm run 'hwclock --hctosys; date'
Tue Nov 10 20:54:41 UTC 2026
$ vm run 'hwclock --systohc; hwclock --show; cat /etc/adjtime'
2026-11-10 20:54:51.586191+00:00
0.000000 1794344090 0.000000
1794344090
UTC
```

`date -s` set the clock without a word, as this `date` is the Rust one from uutils; GNU's prints the time it has just set. The next `date` shows 2030, while the chip still says today. `--hctosys` copies the chip back into the system clock, and `--systohc` copies the system clock down to the chip.

`hwclock` has two directions, and they're easy to mix up:

| Command | Direction |
|---|---|
| `hwclock --show` | Read the chip, change nothing |
| `hwclock --hctosys` | Hardware clock **to** system clock. Run at boot on older systems |
| `hwclock --systohc` | System clock **to** hardware clock. Run at shutdown on older systems |

`/etc/adjtime` records the last change and how much the chip drifts, so that `hwclock --adjust` can correct for it. Its third line says whether the chip holds UTC or local time.

That line matters when a machine also boots Windows, which keeps local time in the RTC by default. Linux assumes UTC, so the two then disagree by your offset. Keep the RTC in UTC if you can. `timedatectl set-local-rtc 1` is there for when you can't, and it warns you about it.

Most modern systems don't need `hwclock` in daily use. With `rtcsync` set in chrony's configuration, the kernel copies the system clock to the RTC every eleven minutes for you. The next lesson sets that up.

## The commands

| Command | What it does |
|---|---|
| `date` | Print the time, in any format and any zone |
| `date -d @N` | Print a moment given in epoch seconds |
| `date -u` / `-I` / `-R` | Print in UTC, ISO 8601 or email form |
| `TZ=ZONE command` | Run one command in another zone |
| `zdump -v -c Y1,Y2 ZONE` | Show a zone's changes between two years |
| `zic -d DIR FILE` | Compile zone rules into DIR |
| `tzselect` | Ask where you are and print the zone's name |
| `timedatectl` | Show the clock, the RTC and the zone |
| `timedatectl set-timezone ZONE` | Set the machine's zone, by moving `/etc/localtime` |
| `timedatectl list-timezones` | List the zone names |
| `hwclock --show` | Read the hardware clock |
| `hwclock --hctosys` / `--systohc` | Copy one clock to the other |

## Practice

```quiz
id: tz-what-changes
question: 'A server moves from `Etc/UTC` to `Asia/Tokyo` with `timedatectl set-timezone`. What happens to the number `date +%s` prints?'
options:
  - text: 'Nothing. It counts seconds in UTC, and the zone only affects how a time is printed'
    correct: true
  - text: 'It grows by nine hours'
  - text: 'It shrinks by nine hours'
  - text: 'It restarts from the moment the zone changed'
explain: 'The kernel holds one count of seconds since the epoch, and a zone is applied only when printing. `set-timezone` moved the `/etc/localtime` link, and nothing else.'
```

```quiz
id: tz-typo
question: 'You run `TZ=Europe/Londn date`, with the name misspelled. What do you get?'
options:
  - text: 'The time in UTC, with no error and the wrong name beside it'
    correct: true
  - text: 'An error saying the zone doesn''t exist'
  - text: 'The time in the machine''s zone'
  - text: 'London''s time, since the C library corrects near matches'
explain: 'The `Mars/Olympus` line showed it: a name with no file falls back to UTC silently. It''s a good reason to check a zone name against `timedatectl list-timezones`.'
```

```quiz
id: tz-link
question: 'On this Ubuntu, what makes a machine''s time zone Tokyo?'
options:
  - text: 'The `/etc/localtime` link points to `/usr/share/zoneinfo/Asia/Tokyo`'
    correct: true
  - text: 'A line in `/etc/timezone`'
  - text: 'A setting the kernel holds, read with `sysctl`'
  - text: 'The hardware clock holding Tokyo''s time'
explain: 'That link is all there is, and `timedatectl set-timezone` only moves it. `/etc/timezone` was the older Debian file, and this Ubuntu doesn''t have it.'
```

```quiz
id: tz-posix-sign
question: 'A `TZ` rule reads `JST-9`, and Tokyo is nine hours ahead of UTC. Why the minus sign?'
options:
  - text: 'POSIX writes the offset as what you add to local time to reach UTC'
    correct: true
  - text: 'It''s a mistake that the file format keeps for compatibility with old files'
  - text: 'The minus means the zone has no summer time'
  - text: 'Tokyo is behind UTC, and the rule says so'
explain: 'Local time plus (minus nine) is UTC. It''s the reverse of how people say it, and the opposite of `%z`, which printed `+0900`.'
```

```quiz
id: tz-hctosys
question: 'A machine''s hardware clock is right, and `date -s` has just set its system clock wrong. Which command puts it back?'
options:
  - text: '`hwclock --hctosys`'
    correct: true
  - text: '`hwclock --systohc`'
  - text: '`hwclock --show`'
  - text: '`timedatectl set-timezone Etc/UTC`'
explain: '`hctosys` copies hardware to system. `systohc` is the other direction, and here it would copy the wrong time onto the good chip.'
```

```quiz
id: tz-rtc-off
question: 'What keeps counting while a machine is powered off?'
options:
  - text: 'The hardware clock, on its own battery'
    correct: true
  - text: 'The system clock'
  - text: 'Both, since the kernel saves one into the other'
  - text: 'Neither. The time comes from NTP at every boot'
explain: 'The system clock is a counter in the kernel''s memory, and it goes with the power. The RTC is the chip it gets set from at the next boot.'
```

```task
id: tz-convert
title: One second, in three zones
goal: |
  Write `/home/learner/lab/time/when.txt` with three lines, for the moment `1790000000`, in this exact form:

  ```text
  2026-09-21 14:13 UTC
  2026-09-21 23:13 JST
  2026-09-21 10:13 EDT
  ```

  That's that moment in `Etc/UTC`, in `Asia/Tokyo` and in `America/New_York`. Make it with `date`, not by typing it.

  Then write `/home/learner/lab/time/back.txt` with one line: the epoch seconds of `2026-07-01 12:00` in Tokyo.
setup: |
  rm -f /home/learner/lab/time/when.txt /home/learner/lab/time/back.txt
  mkdir -p /home/learner/lab/time
hints:
  - 'The format is `+%Y-%m-%d %H:%M %Z`.'
  - '`TZ=Asia/Tokyo date -d @1790000000 FORMAT` prints one line. Use `>>` for the next.'
  - '`date -d ''TZ="Asia/Tokyo" 2026-07-01 12:00'' +%s` converts the other way.'
checks:
  - name: three lines in three zones
    run: |
      cat /home/learner/lab/time/when.txt
    expect: |
      2026-09-21 14:13 UTC
      2026-09-21 23:13 JST
      2026-09-21 10:13 EDT
  - name: back to the epoch
    run: |
      cat /home/learner/lab/time/back.txt
    expect: |
      1782874800
solution: |
  cd ~/lab/time
  TZ=Etc/UTC date -d @1790000000 '+%Y-%m-%d %H:%M %Z' > when.txt
  TZ=Asia/Tokyo date -d @1790000000 '+%Y-%m-%d %H:%M %Z' >> when.txt
  TZ=America/New_York date -d @1790000000 '+%Y-%m-%d %H:%M %Z' >> when.txt
  date -d 'TZ="Asia/Tokyo" 2026-07-01 12:00' +%s > back.txt
```

```task
id: tz-own-zone
title: A zone with summer time
goal: |
  In `/home/learner/lab/time/`, write the rules for a zone named `Lab/Summer` in `summer.zi`, and compile them into `/home/learner/lab/time/zones` with `zic`.

  The zone is at UTC+2, abbreviated `LST`. From 2020 onward it moves to UTC+3, abbreviated `LDT`, from the last Sunday in March at 02:00 to the last Sunday in October at 03:00.

  You need two `Rule` lines and one `Zone` line:

  ```text
  Rule Lab 2020 max - Mar lastSun 2:00 1:00 D
  Rule Lab 2020 max - Oct lastSun 3:00 0 S
  Zone Lab/Summer 2:00 Lab L%sT
  ```
setup: |
  rm -rf /home/learner/lab/time/zones/Lab/Summer /home/learner/lab/time/summer.zi
  mkdir -p /home/learner/lab/time/zones
hints:
  - '`printf ''%s\n'' ''first line'' ''second line'' > summer.zi` writes several lines.'
  - '`zic -d zones summer.zi` compiles it. Any complaint it prints is about a line in your file.'
checks:
  - name: summer in the zone
    run: |
      TZ=:/home/learner/lab/time/zones/Lab/Summer date -d '2026-07-01 12:00 UTC' '+%H:%M %Z %z'
    expect: |
      15:00 LDT +0300
  - name: winter in the zone
    run: |
      TZ=:/home/learner/lab/time/zones/Lab/Summer date -d '2026-12-01 12:00 UTC' '+%H:%M %Z %z'
    expect: |
      14:00 LST +0200
solution: |
  cd ~/lab/time
  printf '%s\n' 'Rule Lab 2020 max - Mar lastSun 2:00 1:00 D' 'Rule Lab 2020 max - Oct lastSun 3:00 0 S' 'Zone Lab/Summer 2:00 Lab L%sT' > summer.zi
  zic -d zones summer.zi
```

```task
id: tz-machine
title: Set the lab machine's zone
goal: |
  Put the lab machine in the time zone of `Africa/Cairo`, using `timedatectl`. Then write the path `/etc/localtime` resolves to, as read inside the machine, into `/home/learner/lab/time/link.txt`.
setup: |
  rm -f /home/learner/lab/time/link.txt
  mkdir -p /home/learner/lab/time
  chown learner:learner /home/learner/lab/time
  lab stop
  lab run 'timedatectl set-timezone Etc/UTC'
hints:
  - '`sudo timedatectl set-timezone Africa/Cairo`, inside the lab machine.'
  - '`readlink -f /etc/localtime` follows the link all the way.'
  - 'Your home is the same in the node and in the lab machine.'
checks:
  - name: the machine's zone
    run: |
      lab run 'timedatectl show -p Timezone --value'
    expect: |
      Africa/Cairo
    timeout: 120
  - name: the link
    run: |
      cat /home/learner/lab/time/link.txt
    expect: |
      /usr/share/zoneinfo/Africa/Cairo
solution: |
  lab run 'timedatectl set-timezone Africa/Cairo'
  lab run 'readlink -f /etc/localtime' > ~/lab/time/link.txt
```

```mistakes
- Treating a zone as part of the time. A zone is applied at printing, and the kernel's number has none.
- Trusting a `TZ` value because nothing complained. A wrong name silently prints UTC.
- Writing an offset where a zone is meant. `+01:00` is right for half the year in London, and wrong for the rest.
- Mixing up `--hctosys` and `--systohc`. One way round, you overwrite a good clock with a bad one.
- Reading `/etc/timezone` in a script. This Ubuntu doesn't have it, and `/etc/localtime` is the one that counts.
```
