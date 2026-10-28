---
id: listing-in-depth
title: Listing in depth
summary: "A long listing has more in it than a name and a size. Read the seven file types, owners as names and numbers, the size of a file against the blocks it takes on the disk, and the four times every file keeps; sort by version, extension and time, filter out patterns and backups, read the quoting ls puts on odd names, and get every field on its own from stat."
minutes: 40
objectives:
  - Name the seven file types by the first letter of `ls -l`, and read the size column for files, directories, links and devices
  - Show owners and groups by number with `ls -n`, and leave one of them out with `-o` and `-g`
  - Tell a file's size from the blocks it takes, with `ls -s` and a sparse file made by `truncate`, and print sizes with `-h`, `--si` and `--block-size`
  - Read the four times a file keeps, what changes each one, and set two of them with `touch -d`
  - Sort by version, extension and directory order, put directories first, and filter with `-B`, `-I` and `--hide`
  - Read the quoting `ls` puts on odd names, and get plain names when its output is not a terminal
  - Read every line of `stat`, and print the fields you want with `stat -c`
sources:
  - title: "GNU coreutils: ls invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/ls-invocation.html
  - title: "GNU coreutils: stat invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/stat-invocation.html
  - title: "GNU coreutils: touch invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/touch-invocation.html
  - title: "GNU coreutils: truncate invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/truncate-invocation.html
  - title: "inode(7)"
    url: https://man7.org/linux/man-pages/man7/inode.7.html
resources:
  - title: "mount(8): relatime"
    url: https://man7.org/linux/man-pages/man8/mount.8.html
    kind: docs
    note: "The mount options atime, noatime and relatime, and the rule relatime uses to decide when reading a file updates its access time."
  - title: "GNU coreutils: Formatting file timestamps"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Formatting-file-timestamps.html
    kind: docs
    note: "Every --time-style ls accepts, and the format letters it takes after a +."
  - title: "Greg's Wiki: Why you shouldn't parse the output of ls"
    url: https://mywiki.wooledge.org/ParsingLs
    kind: article
    note: "What breaks when a script reads ls, and the globs and find commands to use instead."
---

## Seven kinds of file

[[getting-started]] read a long listing of files and directories. A directory can hold five other kinds of thing. Make one of most of them:

```console runnable
$ mkdir -p ~/lab/files-and-directories/listing-in-depth

$ cd ~/lab/files-and-directories/listing-in-depth

$ mkdir -p photos/2025 photos/2026

$ printf 'milk\neggs\n' > list.txt

$ ln -s list.txt today

$ mkfifo queue

$ truncate -s 1G disk.img

$ ls -l
total 8
-rw-r--r-- 1 learner learner 1073741824 Oct 28 01:36 disk.img
-rw-r--r-- 1 learner learner         10 Oct 28 01:36 list.txt
drwxr-xr-x 4 learner learner       4096 Oct 28 01:36 photos
prw-r--r-- 1 learner learner          0 Oct 28 01:36 queue
lrwxrwxrwx 1 learner learner          8 Oct 28 01:36 today -> list.txt

$ ls -l /dev/null /dev/loop0
brw-rw-rw- 1 root root 7, 0 Oct 28 01:16 /dev/loop0
crw-rw-rw- 1 root root 1, 3 Oct 28 01:16 /dev/null
```

- **`ln -s`** made **`today`**, a symbolic link to `list.txt`. This module's lesson Links and inodes makes links of both kinds.
- **`mkfifo`** made **`queue`**, a *named pipe*: what one program writes into it, another reads out, in order, and nothing is kept on the disk.
- **`truncate -s 1G`** made **`disk.img`**, a file a gibibyte long, in no time at all. The section on blocks below shows why.

The first letter of each line is the type:

| Letter | Type | Here |
| --- | --- | --- |
| `-` | A regular file: text, a program, an image, anything | `list.txt`, `disk.img` |
| `d` | A directory | `photos` |
| `l` | A symbolic link, with `->` and its target after the name | `today` |
| `p` | A named pipe, or *FIFO*, first in, first out | `queue` |
| `c` | A character device, read and written a byte at a time through a driver | `/dev/null` |
| `b` | A block device, read and written in blocks, such as a disk | `/dev/loop0` |
| `s` | A socket, where a program listens for others to connect on this machine | none on this machine |

The size column depends on the type:

- A **regular file**'s size is its length in bytes: **10** for `milk`, `eggs` and their two newlines.
- A **directory**'s is the space its list of names takes, **4096** bytes, one block, until it holds enough names to need more.
- A **link**'s is the length of its target: `list.txt` is **8** characters.
- A **pipe** holds nothing, **0**.
- A **device** has no size, and shows two numbers instead: **`7, 0`** is its *major* number, the driver, 7 for loop devices, and its *minor* number, which of that driver's devices, the first.

The second column counts a file's names. **`photos`** has **4**: its name here, its own `.`, and the `..` inside each of its two subdirectories, which both mean `photos`. An empty directory, such as `photos/2025`, has 2.

### Owners and groups

The third and fourth columns are the owner and the group, by name. Most of your own files have the same name in both, because Ubuntu gives each user a group of their own; `/etc/shadow` shows the two apart. **`-n`**, *numeric*, prints the numbers the names stand for, and **`-o`** and **`-g`** each leave one out:

```console runnable
$ ls -l /etc/shadow
-rw-r----- 1 root shadow 503 Oct 18 14:35 /etc/shadow

$ ls -n /etc/shadow
-rw-r----- 1 0 42 503 Oct 18 14:35 /etc/shadow

$ ls -lo /etc/shadow
-rw-r----- 1 root 503 Oct 18 14:35 /etc/shadow

$ ls -lg /etc/shadow
-rw-r----- 1 shadow 503 Oct 18 14:35 /etc/shadow
```

**`0`** is the number of `root`, and **`42`** of the group `shadow`. The disk stores only the numbers, and `ls` looks each one up to print a name; a number with no name, from a user since deleted or a disk from another machine, is printed as a number. **`-o`** leaves out the group, and **`-g`**, despite its letter, leaves out the owner. [[users-and-permissions]] reads where the names come from.

## Size and blocks

A file's size and the space it takes on the disk are two different numbers. **`-s`**, *size*, adds the space at the front of each line, in blocks of 1024 bytes:

```console runnable
$ ls -ls
total 8
0 -rw-r--r-- 1 learner learner 1073741824 Oct 28 01:36 disk.img
4 -rw-r--r-- 1 learner learner         10 Oct 28 01:36 list.txt
4 drwxr-xr-x 4 learner learner       4096 Oct 28 01:36 photos
0 prw-r--r-- 1 learner learner          0 Oct 28 01:36 queue
0 lrwxrwxrwx 1 learner learner          8 Oct 28 01:36 today -> list.txt
```

- **`list.txt`** is 10 bytes long and takes **4** KiB: the disk hands out space in blocks of 4096 bytes, and a file with any data in it takes at least a whole one.
- **`disk.img`** is a gibibyte long and takes **0**. `truncate` set its length without writing anything, so it is a *sparse* file: a file with holes, ranges no block has been given to. Reading a hole gives zero bytes, and a block is found for it only when something writes there. Disk images for virtual machines are made this way, and grow as they fill.
- **`today`** and **`queue`** take nothing: a short link's target is kept in the file's own record, with no block of its own, and a pipe holds no data.
- **`total 8`** adds up the column: 0, 4, 4, 0 and 0.

`ls -l` prints sizes in bytes. **`-h`** turns them into powers of 1024, **`--si`** into powers of 1000, and **`--block-size`** into the unit you name:

```console runnable
$ ls -lh disk.img
-rw-r--r-- 1 learner learner 1.0G Oct 28 01:36 disk.img

$ ls -l --si disk.img
-rw-r--r-- 1 learner learner 1.1G Oct 28 01:36 disk.img

$ ls -l --block-size=M disk.img
-rw-r--r-- 1 learner learner 1024M Oct 28 01:36 disk.img
```

1073741824 bytes is 1024³, exactly **`1.0G`** in powers of 1024, and about **`1.1G`** in powers of 1000: 1.07 billion bytes. The letters mean the two different things in different programs, which is why the standards name them apart:

| Written | Powers of 1024 | Written | Powers of 1000 |
| --- | --- | --- | --- |
| `K`, `KiB` | 1024 | `kB` | 1000 |
| `M`, `MiB` | 1024² = 1048576 | `MB` | 1000² |
| `G`, `GiB` | 1024³ = 1073741824 | `GB` | 1000³ |

`--block-size=M` asks for whole MiB, **`1024M`**; `--block-size=MB` would ask for MB. `truncate` reads its sizes the same way, so `-s 1G` was 1024³ bytes.

`stat -c` prints any of the numbers on its own. **`%s`** is the size in bytes, **`%b`** the blocks taken, and **`%B`** the size of the blocks `%b` counts:

```console runnable
$ stat -c '%n %s %b %B' disk.img list.txt
disk.img 1073741824 0 512
list.txt 10 8 512
```

`stat` counts in blocks of **512** bytes, the old Unix unit, so `list.txt`'s **8** blocks are the same 4096 bytes as `ls`'s 4 KiB. Always read the unit beside the count.

`truncate` also cuts a file down, or makes it longer, to the size it is given. Cutting `milk\neggs\n` to 5 bytes keeps `milk` and its newline:

```console runnable
$ cp list.txt short.txt

$ truncate -s 5 short.txt

$ cat short.txt
milk
```

## Four times

Every file keeps four times. `stat` with no options prints them, and everything else it knows:

```console runnable
$ stat list.txt
  File: list.txt
  Size: 10        	Blocks: 8          IO Block: 4096   regular file
Device: 0,122	Inode: 98346       Links: 1
Access: (0644/-rw-r--r--)  Uid: ( 1000/ learner)   Gid: ( 1000/ learner)
Access: 2026-10-28 01:36:43.619017001 +0000
Modify: 2026-10-28 01:36:43.619017001 +0000
Change: 2026-10-28 01:36:43.619017001 +0000
 Birth: 2026-10-28 01:36:43.619017001 +0000
```

- **`Size`**, **`Blocks`** and the type are the numbers above. **`IO Block: 4096`** is the size of read or write the filesystem prefers.
- **`Device: 0,122`** is the filesystem the file is on, as a major and minor number, and **`Inode: 98346`** is the file's number within it. Together they name the file, whatever its name; the next lessons use both.
- **`Links: 1`** is the count of names, the second column of `ls -l`.
- **`Access: (0644/-rw-r--r--)`** is the permissions, as a number and as `ls` writes them, and **`Uid`** and **`Gid`** the owner and the group, by number and by name.
- The four times, to the nanosecond, with the time zone, **`+0000`**, UTC here:
  - **`Access`**, the *atime*: when the file's contents were last read.
  - **`Modify`**, the *mtime*: when its contents last changed. This is the time `ls -l` shows.
  - **`Change`**, the *ctime*: when anything about the file last changed, its contents or its details, such as its name, permissions or owner.
  - **`Birth`**: when it was made. Not every filesystem keeps it, and `stat` prints `-` where it is not kept.

All four are the same because nothing has happened to the file since `printf` wrote it. `touch -d` sets the access and modification times to any date:

```console runnable
$ touch -d '2025-12-24 18:00' list.txt

$ ls -l list.txt
-rw-r--r-- 1 learner learner 10 Dec 24  2025 list.txt

$ stat -c '%x | %y | %z | %w' list.txt
2025-12-24 18:00:00.000000000 +0000 | 2025-12-24 18:00:00.000000000 +0000 | 2026-10-28 01:36:44.199017001 +0000 | 2026-10-28 01:36:43.619017001 +0000
```

`ls -l` now shows **`Dec 24  2025`**, a year instead of a time, because the date is more than six months ago. In `stat -c`, **`%x`**, **`%y`**, **`%z`** and **`%w`** are the access, modification, change and birth times. The first two are the date `touch` was given. The change time is **now**: setting the other two times was itself a change, and no command can set the change time to anything but the moment it happens. The birth time stayed when the file was made. `touch -m` sets only the modification time, and `touch -a` only the access time.

Read the file, and change its permissions, and see which time moves:

```console runnable
$ cat list.txt
milk
eggs

$ ls -lu list.txt
-rw-r--r-- 1 learner learner 10 Oct 28 01:36 list.txt

$ chmod g+w list.txt

$ ls -lc list.txt
-rw-rw-r-- 1 learner learner 10 Oct 28 01:36 list.txt

$ stat -c '%y | %z' list.txt
2025-12-24 18:00:00.000000000 +0000 | 2026-10-28 01:36:44.400017001 +0000
```

- **`-u`** makes `ls -l` show the access time, and `cat` reading the file moved it to **now**.
- `chmod g+w` let the group write to the file, as the **`rw-rw-r--`** shows. It changed the file's details, not its contents, so it moved the change time, which **`-c`** shows, and left the modification time on **2025-12-24**.

With `-t`, the same `-u` and `-c` sort by the access or the change time instead of the modification time. `--time=birth` shows and sorts by the birth time.

### When reading updates the access time

Updating the access time on every read would mean a write to the disk for every read, so Linux mounts filesystems with **`relatime`** unless told otherwise:

```console runnable
$ findmnt -n -o OPTIONS / | cut -d, -f1,2
rw,relatime
```

`findmnt` prints the options `/` is mounted with, and `cut` keeps the first two, separated by commas. Under **`relatime`**, reading a file updates its access time only if that time is no later than the modification or change time, or more than a day old. `list.txt`'s access time had been set back to 2025, before its change time, so the `cat` updated it; another `cat` straight after would have left it alone. A filesystem mounted with `noatime` never updates it, and one with `strictatime` always does. Do not trust the access time to say exactly when a file was last read. [[disks-and-filesystems]] sets mount options.

### Showing the time in full

`ls -l` prints the time to the minute, and a year only for old files. Two options show more:

```console runnable
$ ls -l --full-time list.txt
-rw-rw-r-- 1 learner learner 10 2025-12-24 18:00:00.000000000 +0000 list.txt

$ ls -l --time-style=long-iso list.txt
-rw-rw-r-- 1 learner learner 10 2025-12-24 18:00 list.txt
```

**`--full-time`** prints the whole time, the same as `stat`. **`--time-style=long-iso`** prints the date and time in one fixed form, the same for old and new files, which sorts and compares as text.

## Sorting

[[getting-started]] sorted by size with `-S` and by time with `-t`. `ls` has a few more orders. Make some files to sort:

```console runnable
$ mkdir sorting

$ cd sorting

$ touch file1 file2 file10 b.txt a.log c.md 'my notes' report~ .hidden

$ ls
 a.log   b.txt   c.md   file1   file10   file2  'my notes'   report~

$ ls -v
 a.log   b.txt   c.md   file1   file2   file10  'my notes'   report~

$ ls -X
 file1   file10   file2  'my notes'   report~   a.log   c.md   b.txt

$ ls -U
 file10   file1   c.md   b.txt   a.log   report~   file2  'my notes'
```

- **`touch`** makes an empty file for each name that does not exist yet.
- The plain order is by name, character by character, so **`file10`** comes before **`file2`**: `1` sorts before `2`, whatever follows.
- **`-v`**, *version*, reads the numbers in names as numbers: **`file1`**, **`file2`**, **`file10`**, as the versions of a program would be.
- **`-X`**, *extension*, sorts by what follows the last dot: names with none first, then **`.log`**, **`.md`**, **`.txt`**.
- **`-U`** does not sort at all, and lists the names in the order the directory stores them, which is fastest on a directory of a million files. The order means nothing, and can differ on another machine.

`--group-directories-first` lists directories before everything else, and sorts each group in the order asked for. **`-F`** marks each name with its type, now with **`|`** for a pipe:

```console runnable
$ cd ..

$ ls --group-directories-first -F
photos/  sorting/  disk.img  list.txt  queue|  short.txt  today@

$ ls -lSr --group-directories-first
total 16
drwxr-xr-x 2 learner learner       4096 Oct 28 01:36 sorting
drwxr-xr-x 4 learner learner       4096 Oct 28 01:36 photos
prw-r--r-- 1 learner learner          0 Oct 28 01:36 queue
-rw-r--r-- 1 learner learner          5 Oct 28 01:36 short.txt
lrwxrwxrwx 1 learner learner          8 Oct 28 01:36 today -> list.txt
-rw-rw-r-- 1 learner learner         10 Dec 24  2025 list.txt
-rw-r--r-- 1 learner learner 1073741824 Oct 28 01:36 disk.img
```

## Filtering

Three options leave names out of a listing, and they treat `-a` and `-A` differently:

```console runnable
$ cd sorting

$ ls -B
 a.log   b.txt   c.md   file1   file10   file2  'my notes'

$ ls -I '*.txt'
 a.log   c.md   file1   file10   file2  'my notes'   report~

$ ls -A -I '*.txt'
 .hidden   a.log   c.md   file1   file10   file2  'my notes'   report~

$ ls -A --hide='*.txt'
 .hidden   a.log   b.txt   c.md   file1   file10   file2  'my notes'   report~

$ ls -A -B
 .hidden   a.log   b.txt   c.md   file1   file10   file2  'my notes'
```

- **`-B`**, *ignore backups*, leaves out names ending in `~`, the backup copies some editors leave beside the file they saved.
- **`-I`**, *ignore*, leaves out names that match a pattern, written as the globs of [[the-command-line]]. Quote the pattern, so the shell passes it to `ls` instead of expanding it.
- **`--hide`** leaves them out too, unless `-a` or `-A` asks for everything: with **`-A`**, `b.txt` is back. `-I` and `-B` stay in force with `-A`, so **`ls -A -B`** shows the hidden `.hidden` and still leaves out `report~`.

`--hide` is for a shell alias that hides files by default, which `-A` can then override; `-I` is for leaving something out for certain.

## Names with odd characters

A file name may hold any character except `/` and the zero byte: spaces, tabs, even newlines. Listing to a terminal, `ls` quotes the odd ones so that you can see where each name starts and ends, and could paste it into a command. That is why the names above line up with a space before them: room for the quotes. Listing into a pipe or a file, it prints the names as they are, one a line:

```console runnable
$ ls | cat
a.log
b.txt
c.md
file1
file10
file2
my notes
report~

$ ls -Q
"a.log"  "b.txt"  "c.md"  "file1"  "file10"  "file2"  "my notes"  "report~"

$ ls -m
a.log, b.txt, c.md, file1, file10, file2, 'my notes', report~
```

`| cat` sends `ls`'s output into `cat`, which prints it, so `ls` is not writing to the terminal: no quotes, and one name a line, as `-1` would ask for. **`-Q`** puts every name in double quotes, and **`-m`** lists the names across the line, separated by commas. Now make a name with a tab in it:

```console runnable
$ touch "$(printf 'odd\tname')"

$ ls
 a.log   b.txt   c.md   file1   file10   file2  'my notes'  'odd'$'\t''name'   report~

$ ls -b
a.log  b.txt  c.md  file1  file10  file2  my\ notes  odd\tname  report~

$ ls | cat
a.log
b.txt
c.md
file1
file10
file2
my notes
odd	name
report~

$ ls --quoting-style=literal
a.log  b.txt  c.md  file1  file10  file2  my notes  odd?name  report~
```

- `$(printf 'odd\tname')` made the name from `odd`, a tab and `name`, as [[the-command-line]]'s command substitution does.
- **`'odd'$'\t''name'`** is how Bash would write it: `'odd'`, then `$'\t'`, Bash's way to write a tab, then `'name'`, run together into one word. Pasted into a command, it names the file.
- **`-b`** writes the odd characters as C escapes, **`odd\tname`**, and a space as **`\ `**.
- Into the pipe, the name goes out as it is, with a real tab in it.
- **`--quoting-style=literal`** turns the quoting off; on a terminal, `ls` still prints **`?`** for a character it would not show, the tab.

The names `ls` prints for a person are not safe to read back in a script: a name with a newline in it looks like two names. To work on every file in a folder, a script uses a glob, `for f in *`, or `find`, which this module's lesson Finding files reads.

## dir and vdir

Two more programs come with `ls`. **`dir`** is `ls` in columns with `-b`'s escapes, whatever its output is going to, and **`vdir`** is `ls -l` with them:

```console runnable
$ cd ..

$ dir
disk.img  list.txt  photos  queue  short.txt  sorting  today

$ vdir
total 16
-rw-r--r-- 1 learner learner 1073741824 Oct 28 01:36 disk.img
-rw-rw-r-- 1 learner learner         10 Dec 24  2025 list.txt
drwxr-xr-x 4 learner learner       4096 Oct 28 01:36 photos
prw-r--r-- 1 learner learner          0 Oct 28 01:36 queue
-rw-r--r-- 1 learner learner          5 Oct 28 01:36 short.txt
drwxr-xr-x 2 learner learner       4096 Oct 28 01:36 sorting
lrwxrwxrwx 1 learner learner          8 Oct 28 01:36 today -> list.txt
```

They exist for people used to the names from other systems, and take every option `ls` does.

## Every field with stat

`ls -i` prints each file's inode number, the one in `stat`'s third line:

```console runnable
$ ls -i
98353 disk.img  98346 list.txt  98340 photos  98348 queue  98356 short.txt  98377 sorting  98347 today
```

`stat` reports on a link itself, unless **`-L`** tells it to follow the link to its target. `today` is a link to `list.txt`, so `stat -L today` gives `list.txt`'s inode, **98346**, and its times, with the newer access and change times from the last section:

```console runnable
$ stat -L today
  File: today
  Size: 10        	Blocks: 8          IO Block: 4096   regular file
Device: 0,122	Inode: 98346       Links: 1
Access: (0664/-rw-rw-r--)  Uid: ( 1000/ learner)   Gid: ( 1000/ learner)
Access: 2026-10-28 01:36:44.334017001 +0000
Modify: 2025-12-24 18:00:00.000000000 +0000
Change: 2026-10-28 01:36:44.400017001 +0000
 Birth: 2026-10-28 01:36:43.619017001 +0000

$ stat -c '%n %F' list.txt today photos queue disk.img /dev/null
list.txt regular file
today symbolic link
photos directory
queue fifo
disk.img regular file
/dev/null character special file

$ stat -c '%n %a %A %U %G %h %i' list.txt
list.txt 664 -rw-rw-r-- learner learner 1 98346
```

`-c` takes a *format*, text with `%` letters that `stat` replaces with a field for each file. These are the ones used most:

| Letter | Field |
| --- | --- |
| `%n` | The name, as given |
| `%F` | The type, in words |
| `%s` | The size in bytes |
| `%b`, `%B` | The blocks taken, and the size of one, 512 |
| `%a`, `%A` | The permissions as a number, and as `ls` writes them |
| `%U`, `%G` | The owner's and the group's names; `%u` and `%g` give their numbers |
| `%h` | The number of names, *hard links* |
| `%i` | The inode number |
| `%x`, `%y`, `%z`, `%w` | The access, modification, change and birth times |
| `%X`, `%Y`, `%Z`, `%W` | The same times as seconds since 1 January 1970, for arithmetic |

`stat --printf` does the same but prints no newline of its own, and turns `\n` and `\t` in the format into a newline and a tab. `stat -f`, as the last lesson used, reports on the filesystem instead of the file.

```quiz
id: list-size-and-blocks
question: "ls -ls shows a file as  0 -rw-r--r-- 1 learner learner 2147483648 … vm.img . What is true of vm.img?"
options:
  - text: "It is 2 GiB long, and no blocks on the disk have been given to it yet"
    correct: true
  - "It is empty, and ls is showing the size it was made for"
  - "It takes 2 GiB on the disk, and ls -s rounds that down to 0"
  - "It is a link to a 2 GiB file somewhere else"
explanation: "The size, 2147483648 bytes, is the file's length; the 0 in front is the space it takes. A file can be long without taking space when it is sparse, made by truncate or by seeking past the end: reading it gives zero bytes until something writes there. A link would start with l and show ->."
```

```quiz
id: list-ctime
question: "You run  chmod o-r report.txt . Which of the file's times changes?"
options:
  - text: "Only the change time, ctime"
    correct: true
  - "The modification time, and so what ls -l shows"
  - "The access time"
  - "None: chmod changes no times"
explanation: "chmod changes the file's details, not its contents, and every change to a file sets its change time. The modification time moves only when the contents change, and the access time when they are read."
```

```quiz
id: list-hide
question: "In a folder with  a.txt b.log .env , what does  ls -A --hide='*.log'  list?"
options:
  - text: ".env  a.txt  b.log"
    correct: true
  - ".env  a.txt"
  - "a.txt"
  - "a.txt  b.log"
explanation: "-A lists every name but . and .., and --hide gives way to -a and -A, so nothing is hidden. With -I '*.log' in place of --hide, b.log would stay out."
```

```mistakes
- **Reading a file's size as the space it takes.** `ls -l` shows the length; `ls -s` and `stat`'s `Blocks` show the space, which can be far less for a sparse file and a little more for a small one.
- **Mixing up the units.** `ls -s` counts KiB, `stat`'s `%b` counts 512-byte blocks, `-h` uses powers of 1024 and `--si` powers of 1000. Read the unit before comparing.
- **Expecting the access time to show every read.** Under `relatime` a read updates it only when it is older than the modification time or a day old, and under `noatime` never.
- **Trying to set the change time with `touch`.** `touch` sets the access and modification times, and that itself sets the change time to now. Nothing else can set it.
- **Reading `file10` before `file2` as a mistake.** `ls` sorts by character; `ls -v` sorts the numbers in names as numbers.
- **Parsing `ls` in a script.** Its output quotes odd names for a terminal and shows a newline in a name as two names. Use a glob or `find`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/files-and-directories/listing-in-depth`.

```task
id: list-newest
title: Newest first, without the backups
goal: |
  `~/lab/files-and-directories/listing-in-depth/inbox` holds a few files, some hidden, and some backups ending in `~`. Write into `~/lab/files-and-directories/listing-in-depth/newest.txt` the names of everything in `inbox` except `.`, `..` and the backups, newest modification time first, one a line.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/listing-in-depth
  cd /home/learner/lab/files-and-directories/listing-in-depth && rm -rf inbox newest.txt && mkdir inbox && cd inbox && touch -d '2026-02-01 10:00' plan.md && touch -d '2026-05-12 09:30' .env && touch -d '2026-05-12 09:00' plan.md~ && touch -d '2026-03-30 16:45' budget.csv && touch -d '2026-06-02 08:15' budget.csv~ && touch -d '2026-01-05 12:00' .notes
hints:
  - '`-A` lists hidden names but not `.` and `..`; `-B` leaves out names ending in `~`.'
  - '`-t` sorts by modification time, newest first.'
  - 'Into a file, `ls` writes one name a line by itself.'
checks:
  - name: newest.txt lists the four files, newest first
    run: cat /home/learner/lab/files-and-directories/listing-in-depth/newest.txt
    expect: |
      .env
      budget.csv
      plan.md
      .notes
solution: |
  cd ~/lab/files-and-directories/listing-in-depth
  ls -AtB inbox > newest.txt
  cat newest.txt
```

```task
id: list-sparse
title: A disk image that takes no space
goal: |
  Make `~/lab/files-and-directories/listing-in-depth/swap.img`, a file exactly 256 MiB long, 268435456 bytes, that takes no blocks on the disk.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/listing-in-depth
  rm -f /home/learner/lab/files-and-directories/listing-in-depth/swap.img
hints:
  - '`truncate -s` sets a file''s length, and makes the file if it does not exist.'
  - 'Writing zeros into it, with `head -c` or `dd`, gives the right size but takes the space.'
  - '`ls -ls swap.img` shows the blocks in front and the size in the middle.'
checks:
  - name: swap.img is 268435456 bytes long
    run: stat -c %s /home/learner/lab/files-and-directories/listing-in-depth/swap.img
    expect: "268435456"
  - name: swap.img takes no blocks
    run: f=/home/learner/lab/files-and-directories/listing-in-depth/swap.img; b=$(stat -c %b "$f") && if [ "$b" -lt 8 ]; then echo sparse; else echo "$b blocks of 512 bytes"; fi
    expect: sparse
solution: |
  cd ~/lab/files-and-directories/listing-in-depth
  truncate -s 256M swap.img
  ls -ls swap.img
```

```task
id: list-times
title: Back-date a receipt
goal: |
  `~/lab/files-and-directories/listing-in-depth/receipt.txt` was scanned today, but the receipt is from 31 January 2026 at 14:30. Set the file's modification time to that, without changing what is in it. Then write into `~/lab/files-and-directories/listing-in-depth/times.txt` one line, as `stat -c '%s %y'` prints it for `receipt.txt`: its size and its modification time.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/listing-in-depth
  cd /home/learner/lab/files-and-directories/listing-in-depth && rm -f times.txt && printf 'coffee 3.20\nbagel 2.10\n' > receipt.txt
hints:
  - '`touch -d` takes a date and a time, such as `''2026-01-31 14:30''`.'
  - '`touch` changes no contents, only times.'
  - 'Run `stat` after `touch`, so it prints the new time, and send it into the file with `>`.'
checks:
  - name: receipt.txt was modified on 2026-01-31 at 14:30, and still holds the receipt
    run: f=/home/learner/lab/files-and-directories/listing-in-depth/receipt.txt; stat -c %y "$f" | cut -c1-16; cat "$f"
    expect: |
      2026-01-31 14:30
      coffee 3.20
      bagel 2.10
  - name: times.txt holds the size and the modification time
    run: |
      cd /home/learner/lab/files-and-directories/listing-in-depth && if stat -c '%s %y' receipt.txt | cmp -s - times.txt; then echo same; else echo "times.txt: $(cat times.txt 2>&1)"; fi
    expect: same
solution: |
  cd ~/lab/files-and-directories/listing-in-depth
  touch -d '2026-01-31 14:30' receipt.txt
  stat -c '%s %y' receipt.txt > times.txt
  cat times.txt
```
