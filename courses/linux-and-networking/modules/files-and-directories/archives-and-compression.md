---
id: archives-and-compression
title: Archives and compression
summary: "An archive packs many files into one, and a compressor makes one file smaller: tar does the first, gzip, bzip2, xz and zstd the second, and tar -z, -j, -J and --zstd join them. Create, list and extract tar archives, take out one member, strip leading directories, time the four compressors against each other on 11 MB of text, read compressed files without unpacking them with zcat, zgrep and their kin, and meet zip, which archives and compresses in one, and cpio, which takes its list of names from find."
minutes: 55
objectives:
  - Create, list and extract a `tar` archive, into another directory, whole or one member at a time
  - Tell an archive from a compressed file, and compress a `tar` archive with `-z`, `-j`, `-J`, `--zstd` or `-a`
  - Compress and decompress single files with `gzip`, `bzip2`, `xz` and `zstd`, and say which of them keeps the original
  - Read, search and compare compressed files without unpacking them, with `zcat`, `zgrep`, `zdiff` and their kin for each format
  - Compare the four compressors for speed and size, and choose one for a job
  - Pack, inspect and unpack zip archives with `zip`, `zipinfo` and `unzip`
  - Archive a list of names from `find` with `cpio`, and copy a tree with `cpio -p`
sources:
  - title: "GNU tar manual"
    url: https://www.gnu.org/software/tar/manual/tar.html
  - title: "GNU gzip manual"
    url: https://www.gnu.org/software/gzip/manual/gzip.html
  - title: "bzip2 and libbzip2 manual"
    url: https://sourceware.org/bzip2/manual/manual.html
  - title: "xz(1)"
    url: https://manpages.debian.org/unstable/xz-utils/xz.1.en.html
  - title: "zstd(1)"
    url: https://manpages.debian.org/unstable/zstd/zstd.1.en.html
  - title: "zip(1)"
    url: https://manpages.debian.org/unstable/zip/zip.1.en.html
  - title: "unzip(1)"
    url: https://manpages.debian.org/unstable/unzip/unzip.1.en.html
  - title: "GNU cpio manual"
    url: https://www.gnu.org/software/cpio/manual/cpio.html
resources:
  - title: "Zstandard"
    url: https://facebook.github.io/zstd/
    kind: reference
    note: "zstd's home page, with a table of compressors' speed and ratio on one benchmark, and the levels in between."
---

## An archive and a compressed file

Two jobs are often named in one breath. An **archive** puts many files into one, with each file's name, mode, owner and time, so a whole tree can be stored or sent as a single file and unpacked again as it was. A **compressor** takes one stream of bytes and writes a shorter one that decodes back to exactly the same bytes. `tar` does the first; `gzip`, `bzip2`, `xz` and `zstd` do the second; a `.tar.gz` is both, one after the other. `zip` does both at once.

Make a small web site to pack:

```console runnable
$ mkdir -p ~/lab/files-and-directories/archives-and-compression

$ cd ~/lab/files-and-directories/archives-and-compression

$ mkdir -p site/css site/img site/.cache

$ cp /usr/share/common-licenses/GPL-3 site/license.txt

$ seq 1 5000 > site/numbers.txt

$ printf 'body { color: navy; }\n' > site/css/style.css

$ head -c 200000 /dev/urandom > site/img/photo.bin

$ printf 'tmp\n' > site/.cache/state

$ ls -lR site
site:
total 68
drwxr-xr-x 2 learner learner  4096 Oct 28 02:45 css
drwxr-xr-x 2 learner learner  4096 Oct 28 02:45 img
-rw-r--r-- 1 learner learner 35149 Oct 28 02:45 license.txt
-rw-r--r-- 1 learner learner 23893 Oct 28 02:45 numbers.txt

site/css:
total 4
-rw-r--r-- 1 learner learner 22 Oct 28 02:45 style.css

site/img:
total 196
-rw-r--r-- 1 learner learner 200000 Oct 28 02:45 photo.bin
```

`license.txt` is the GNU General Public License, ordinary English. `numbers.txt` is five thousand lines of digits. `photo.bin` is 200000 random bytes, standing in for a photo: a JPEG is compressed already, and no compressor can shrink random bytes. `.cache` is the kind of directory you leave out of a backup; `ls` hides it, because its name starts with a dot, and `tar` will not.

## tar: many files into one

**`tar`**, the tape archiver, was made to write directories to tape drives, and still writes the format they used. `-c` creates an archive, and `-f NAME` names its file; the names after that are what goes in:

```console runnable
$ tar -cf site.tar site

$ ls -l site.tar
-rw-r--r-- 1 learner learner 266240 Oct 28 02:45 site.tar
```

The archive is larger than the 259068 bytes in the five files, because nothing is compressed and `tar` works in 512-byte blocks: a block of header before each member, with its name, mode, owner, size and time; the file's bytes, padded to whole blocks; two empty blocks at the end; and the whole rounded up to a 10240-byte record. That is 26 records here.

`-f` takes the word after it as the archive's name, so in a bundle of letters it goes last:

```console runnable
$ tar -cfv x.tar site
tar: x.tar: Cannot stat: No such file or directory
tar: Exiting with failure status due to previous errors

$ ls
site  site.tar  v

$ rm v
```

`tar -cfv` read `v` as the archive's name, then tried to put a file named `x.tar` into it, beside `site`. The archive `v` was made anyway, with `site` in it.

### Listing: -t

**`tar -t`** lists the members, the names stored in the archive:

```console runnable
$ tar -tf site.tar
site/
site/css/
site/css/style.css
site/license.txt
site/numbers.txt
site/img/
site/img/photo.bin
site/.cache/
site/.cache/state
```

The names are in the order `tar` met them on the disk, not sorted, and a directory's name ends in `/`. They start with `site/` because that is the name you gave: `tar` stores names as you write them. `.cache` is in.

**`-v`**, verbose, adds the details from each header:

```console runnable
$ tar -tvf site.tar
drwxr-xr-x learner/learner   0 2026-10-28 02:45 site/
drwxr-xr-x learner/learner   0 2026-10-28 02:45 site/css/
-rw-r--r-- learner/learner  22 2026-10-28 02:45 site/css/style.css
-rw-r--r-- learner/learner 35149 2026-10-28 02:45 site/license.txt
-rw-r--r-- learner/learner 23893 2026-10-28 02:45 site/numbers.txt
drwxr-xr-x learner/learner     0 2026-10-28 02:45 site/img/
-rw-r--r-- learner/learner 200000 2026-10-28 02:45 site/img/photo.bin
drwxr-xr-x learner/learner      0 2026-10-28 02:45 site/.cache/
-rw-r--r-- learner/learner      4 2026-10-28 02:45 site/.cache/state
```

The mode, the owner and group, the size in bytes, the modification time, and the name. The columns wander because `tar` prints each line as it reads, widening the size column when a wider number comes. With `-c`, `-v` prints each name as it goes in.

### Extracting: -x

**`tar -x`** writes the members back out, into the current directory unless **`-C DIR`** names another:

```console runnable
$ mkdir restore

$ tar -xf site.tar -C restore

$ find restore | sort
restore
restore/site
restore/site/.cache
restore/site/.cache/state
restore/site/css
restore/site/css/style.css
restore/site/img
restore/site/img/photo.bin
restore/site/license.txt
restore/site/numbers.txt
```

Each file gets its stored mode and time back. `tar` replaces a file that is already there without asking. **`-k`**, `--keep-old-files`, refuses instead, and `--skip-old-files` skips quietly:

```console runnable
$ tar -xkf site.tar -C restore site/css/style.css
tar: site/css/style.css: Cannot open: File exists
tar: Exiting with failure status due to previous errors
```

That command also shows how to take out one member: name it after the archive, exactly as `tar -t` prints it. A pattern needs **`--wildcards`**:

```console runnable
$ tar -tf site.tar 'site/*.txt'
tar: Pattern matching characters used in file names
tar: Use --wildcards to enable pattern matching, or --no-wildcards to suppress this warning
tar: site/*.txt: Not found in archive
tar: Exiting with failure status due to previous errors

$ tar -tf site.tar --wildcards '*.txt'
site/license.txt
site/numbers.txt
```

Without it, `tar` looked for a member named `site/*.txt`, star and all. With it, `*` matches any characters, `/` included. The quotes keep the shell from expanding the pattern against the files in the current directory first.

**`-O`** writes a member to standard output instead of to a file, to read it or pipe it on:

```console runnable
$ tar -xOf site.tar site/css/style.css
body { color: navy; }
```

**`--strip-components=N`** drops the first N directories from each name as it extracts. It is how you unpack `project-2.1/…` straight into a directory of your choosing:

```console runnable
$ mkdir strip

$ tar -xf site.tar -C strip --strip-components=1

$ ls -A strip
.cache  css  img  license.txt  numbers.txt
```

The member `site/` itself had nothing left after the strip, and was skipped.

### What goes in

**`--exclude=PATTERN`** leaves out every member whose name, or any directory in it, matches:

```console runnable
$ tar -cf nocache.tar --exclude=.cache site

$ tar -tf nocache.tar
site/
site/css/
site/css/style.css
site/license.txt
site/numbers.txt
site/img/
site/img/photo.bin
```

`--exclude-vcs` leaves out `.git` and the other version-control directories, and `--exclude-caches` any directory holding a `CACHEDIR.TAG` file.

`-C` works when creating, too: `tar` changes into the directory before it reads the names after it. The members then start below it:

```console runnable
$ tar -cf css.tar -C site css

$ tar -tf css.tar
css/
css/style.css
```

An absolute name loses its first `/`:

```console runnable
$ tar -cf abs.tar /etc/hostname
tar: Removing leading `/' from member names

$ tar -tf abs.tar
etc/hostname
```

So extracting `abs.tar` writes `etc/hostname` below the current directory, and not over the real `/etc/hostname`. `-P`, `--absolute-names`, keeps the slash; an archive made that way overwrites system files when root extracts it, which is why `tar` strips the slash on extraction too unless `-P` is given again.

Check an archive's names before you extract it. One made from inside a directory has no top directory at all:

```console runnable
$ mkdir bomb

$ cd bomb

$ touch a b c

$ tar -cf ../bomb.tar a b c

$ cd ..

$ tar -tf bomb.tar
a
b
c
```

Extracted in your home directory, an archive like that scatters its files among yours. It is called a *tarbomb*; `tar -tf` first, then `-C` into a new directory, keeps it contained.

### Owners and modes

`tar` stores each member's owner and mode:

```console runnable
$ sudo tar -cf owners.tar /etc/hostname
tar: Removing leading `/' from member names

$ tar -tvf owners.tar
-rw-r--r-- root/root         6 2026-10-28 01:16 etc/hostname
```

Extracted by root, each file gets its stored owner and its full mode back. Extracted by anyone else, the files belong to whoever runs `tar`, and the mode loses the bits in the umask, unless `-p`, `--preserve-permissions`, keeps them. That is why a backup that must restore owners is extracted with `sudo`; [[backup-and-recovery]] takes it further, with incremental backups and tapes.

### Compare, append, stream

`tar`'s letters also work with no dash, the oldest form, and every letter has a long name:

```console runnable
$ tar cf old.tar site/css

$ tar --list --file=old.tar
site/css/
site/css/style.css
```

`c` is `--create`, `t` `--list`, `x` `--extract`, `f` `--file`, `v` `--verbose`, `C` `--directory`. Scripts use the long names, because they say what they do.

**`-d`**, `--diff`, compares an archive with the files on disk, and prints nothing when they match:

```console runnable
$ tar -df site.tar

$ echo changed >> site/css/style.css

$ tar -df site.tar
site/css/style.css: Mod time differs
site/css/style.css: Size differs
```

The `echo` changed the file's time and its size; `tar -d` names each difference, and reads the contents too when the size is the same.

**`-r`**, `--append`, adds members at the end of an archive:

```console runnable
$ cp site.tar both.tar

$ tar -rf both.tar site/css/style.css

$ tar -tvf both.tar | tail -3
drwxr-xr-x learner/learner      0 2026-10-28 02:45 site/.cache/
-rw-r--r-- learner/learner      4 2026-10-28 02:45 site/.cache/state
-rw-r--r-- learner/learner     30 2026-10-28 02:45 site/css/style.css
```

`both.tar` now holds `site/css/style.css` twice: the 22-byte one from the first run, and the 30-byte one at the end. Extracting writes both in turn, so the last one wins. `-u`, `--update`, appends only files newer than their member. Take the old style back from `site.tar`, and the site matches it again:

```console runnable
$ tar -xf site.tar site/css/style.css

$ cat site/css/style.css
body { color: navy; }

$ tar -df site.tar
```

A file name of **`-`** is standard output when creating and standard input when extracting, so a tree can go through a pipe:

```console runnable
$ tar -cf - site | wc -c
266240

$ mkdir copy

$ tar -cf - site/css | tar -xf - -C copy

$ find copy
copy
copy/site
copy/site/css
copy/site/css/style.css
```

The second line is a copy that keeps modes and times, and the pipe can cross machines: `tar -cf - site | ssh host tar -xf - -C /srv` copies the tree to another computer, as the [[ssh]] module shows.

## Compressing the archive

`tar` compresses its own output with one more letter: **`-z`** for gzip, **`-j`** for bzip2, **`-J`** for xz, and **`--zstd`** for zstd. It runs the compressor itself:

```console runnable
$ tar -czf site.tar.gz site

$ tar -cjf site.tar.bz2 site

$ tar -cJf site.tar.xz site

$ tar --zstd -cf site.tar.zst site

$ ls -l site.tar*
-rw-r--r-- 1 learner learner 266240 Oct 28 02:45 site.tar
-rw-r--r-- 1 learner learner 225046 Oct 28 02:45 site.tar.bz2
-rw-r--r-- 1 learner learner 228545 Oct 28 02:45 site.tar.gz
-rw-r--r-- 1 learner learner 214220 Oct 28 02:45 site.tar.xz
-rw-r--r-- 1 learner learner 233701 Oct 28 02:45 site.tar.zst
```

The gain is small, because 200000 of the bytes are the random photo, which none of them can shrink; your sizes differ by a few bytes, for the same reason. `.tgz` is a common short name for `.tar.gz`. **`file`** reads what each one really is:

```console runnable
$ file site.tar site.tar.gz site.tar.bz2 site.tar.xz site.tar.zst
site.tar:     POSIX tar archive (GNU)
site.tar.gz:  gzip compressed data, from Unix, original size modulo 2^32 266240
site.tar.bz2: bzip2 compressed data, block size = 900k
site.tar.xz:  XZ compressed data, checksum CRC64
site.tar.zst: Zstandard compressed data (v0.8+), Dictionary ID: None
```

The name does not compress anything. **`-a`**, `--auto-compress`, picks the compressor from the suffix you give:

```console runnable
$ tar -cf named.tar.gz site

$ file named.tar.gz
named.tar.gz: POSIX tar archive (GNU)

$ tar -caf auto.tar.xz site

$ file auto.tar.xz
auto.tar.xz: XZ compressed data, checksum CRC64
```

Reading needs no letter at all: GNU `tar` looks at the first bytes of the archive and runs the right decompressor:

```console runnable
$ tar -tf site.tar.xz | head -3
site/
site/css/
site/css/style.css
```

`tar -xzf`, `tar xjf` and their kin still work, and older `tar`s on other systems need them. A compressed archive is one compressed stream, so `tar` cannot append to it:

```console runnable
$ tar -rf site.tar.gz site/css/style.css
tar: Cannot update compressed archives
tar: Error is not recoverable: exiting now
```

Leave the photo out, and the four compressors show what they do with text:

```console runnable
$ tar -cf text.tar --exclude=img site

$ ls -l text.tar
-rw-r--r-- 1 learner learner 71680 Oct 28 02:45 text.tar

$ for c in gzip bzip2 xz zstd; do echo "$c $($c -c text.tar | wc -c)"; done
gzip 25327
bzip2 17218
xz 12964
zstd 25898
```

`-c` writes each compressed stream to standard output, for `wc -c` to count. xz made the smallest, about a fifth of the archive. Each of these tools works on single files too.

## Compressing one file

Every manual page in section 1 makes about 11 MB of text, a fair test. **`zcat`** decompresses gzip files to standard output, and the manual pages are stored gzipped:

```console runnable
$ zcat /usr/share/man/man1/*.1.gz > man1.txt

$ ls -l man1.txt
-rw-r--r-- 1 learner learner 11023210 Oct 28 02:45 man1.txt
```

Yours is larger or smaller, with what is installed.

### gzip

**`gzip FILE`** compresses the file into `FILE.gz` and removes the original; **`gunzip`** does the reverse:

```console runnable
$ cp man1.txt a.txt

$ gzip a.txt

$ ls -l a.txt*
-rw-r--r-- 1 learner learner 3061638 Oct 28 02:45 a.txt.gz

$ gunzip a.txt.gz

$ ls -l a.txt*
-rw-r--r-- 1 learner learner 11023210 Oct 28 02:45 a.txt
```

The compressed file keeps the original's mode, owner and modification time, and `gunzip` restores them. **`-k`** keeps the original, and **`-v`** reports how much was saved:

```console runnable
$ gzip -k -v a.txt
a.txt:	 72.2% -- created a.txt.gz

$ gzip -l a.txt.gz
         compressed        uncompressed  ratio uncompressed_name
            3061638            11023210  72.2% a.txt

$ gzip -t a.txt.gz

$ zcat a.txt.gz | head -2
.\" DO NOT MODIFY THIS FILE!  It was generated by help2man 1.50.1.
.TH TEST "1" "August 2026" "GNU coreutils 9.7" "User Commands"
```

`-l` lists the sizes and the ratio saved: 72.2% smaller. `-t` tests the file, and says nothing when it is whole. `zcat` is `gzip -dc`: `-d` decompresses, so `gzip -d` is `gunzip`, and `-c` writes to standard output and leaves the files alone. `gzip` also stores the original name inside the file, and `gunzip -N` restores that name; a stream from `tar -z` has none.

`gzip` will not compress a file twice:

```console runnable
$ gzip a.txt.gz
gzip: a.txt.gz already has .gz suffix -- unchanged

$ rm a.txt a.txt.gz
```

### Four compressors, timed

**`time -p`** runs a command and then prints how long it took: `real` is the time on the clock, `user` the processor time spent in the program, and `sys` the time the kernel spent working for it, in seconds. Compress the same file with each tool, keeping the original with `-k`:

```console runnable
$ time -p gzip -k man1.txt
real 0.21
user 0.21
sys 0.00

$ time -p bzip2 -k man1.txt
real 0.46
user 0.46
sys 0.00

$ time -p xz -k man1.txt
real 2.35
user 2.33
sys 0.03

$ time -p zstd -q man1.txt
real 0.03
user 0.03
sys 0.00

$ ls -l man1.txt*
-rw-r--r-- 1 learner learner 11023210 Oct 28 02:45 man1.txt
-rw-r--r-- 1 learner learner  2316204 Oct 28 02:45 man1.txt.bz2
-rw-r--r-- 1 learner learner  3061641 Oct 28 02:45 man1.txt.gz
-rw-r--r-- 1 learner learner  1780308 Oct 28 02:45 man1.txt.xz
-rw-r--r-- 1 learner learner  2535886 Oct 28 02:45 man1.txt.zst
```

**`bzip2`** and **`xz`** take the same `-k`, `-d`, `-c`, `-t` and `-v` as `gzip`. **`zstd`** keeps the original without being asked, and `-q` stops it printing a line for each file. Your times depend on the machine, and change a little from run to run. Now decompress each one to nowhere:

```console runnable
$ time -p zcat man1.txt.gz > /dev/null
real 0.03
user 0.03
sys 0.00

$ time -p bzcat man1.txt.bz2 > /dev/null
real 0.17
user 0.17
sys 0.00

$ time -p xzcat man1.txt.xz > /dev/null
real 0.06
user 0.06
sys 0.01

$ time -p zstdcat man1.txt.zst > /dev/null
real 0.01
user 0.01
sys 0.00
```

Side by side:

| | gzip | bzip2 | xz | zstd |
| --- | --- | --- | --- | --- |
| Size of the 11 MB | 3061641 bytes, 27.8% | 2316204, 21.0% | 1780308, 16.2% | 2535886, 23.0% |
| Compress | 0.21 s | 0.46 s | 2.35 s | 0.03 s |
| Decompress | 0.03 s | 0.17 s | 0.06 s | 0.01 s |
| Levels, and the default | `-1` to `-9`, `-6` | `-1` to `-9`, `-9` | `-0` to `-9` and `-e`, `-6` | `-1` to `-19`, `--ultra -22`, `-3` |
| Keeps the original | with `-k` | with `-k` | with `-k` | always, unless `--rm` |
| Decompress with | `gunzip`, `gzip -d` | `bunzip2`, `bzip2 -d` | `unxz`, `xz -d` | `unzstd`, `zstd -d` |
| To standard output | `zcat` | `bzcat` | `xzcat` | `zstdcat` |

xz makes the smallest file and takes the longest; bzip2 is slow both ways; zstd is the fastest by far, with gzip's size or better. Decompressing costs much less than compressing for all but bzip2, which suits a file compressed once and read many times.

### Levels and threads

A level trades time for size. The pipe sends the result to `wc -c`, and `time` times the whole pipeline:

```console runnable
$ time -p gzip -1 -c man1.txt | wc -c
3769808
real 0.07
user 0.07
sys 0.00

$ time -p gzip -9 -c man1.txt | wc -c
3045686
real 0.30
user 0.29
sys 0.00

$ time -p xz -9 -c man1.txt | wc -c
1777332
real 2.59
user 2.45
sys 0.14

$ time -p zstd -19 -c man1.txt | wc -c
1810146
real 2.09
user 2.07
sys 0.02
```

`gzip -9` took half as long again as the default, for half a percent. `xz -9` saved almost nothing on 11 MB: its higher levels mostly use a larger dictionary, the window it looks back through for repeats, which pays only on larger inputs, and `xz -9` needs about 674 MiB of memory to compress. `zstd -19` came close to xz's size in less time. For bzip2, the level is the block it compresses at a time: `-1` is 100 kB, `-9` 900 kB.

**`-T0`** lets xz and zstd use every processor, each one compressing its own block of the input. It only pays on input larger than one block, which for xz at its default level is 24 MiB; this file is one block. xz uses threads by default since version 5.6. **`zstdmt`** is `zstd -T0`, and **`pzstd`** is a separate parallel zstd that splits its input into frames any `zstd` can read.

### What each tool keeps

```console runnable
$ seq 1 10 > s1

$ xz -k s1

$ unxz -k s1.xz
unxz: s1: File exists

$ zstd s1
s1                   :161.90%   (    21 B =>     34 B, s1.zst) 

$ zstd --rm s1 -o s1-again.zst
s1                   :161.90%   (    21 B =>     34 B, s1-again.zst) 

$ ls s1*
s1-again.zst  s1.xz  s1.zst
```

None of them overwrites a file that is there unless `-f`, force, says so. `zstd` reports each file, and `-o` names the output. On a 21-byte file, every format's header and checksum make the result larger than the input: compression pays on files of a few hundred bytes and more. `--rm` removed `s1` once its copy was written.

### xz and lzma

**`xz -l`** lists what is inside an `.xz` file:

```console runnable
$ xz -l man1.txt.xz
Strms  Blocks   Compressed Uncompressed  Ratio  Check   Filename
    1       1   1738.6 KiB     10.5 MiB  0.162  CRC64   man1.txt.xz
```

One stream of one block, a sixth of the size, checked with a CRC64. Before `.xz` came `.lzma`, the same LZMA compression in a format with no checksum and no index. **`lzma`**, **`unlzma`** and **`lzcat`** read and write it, all three being `xz` under other names, and **`lzmainfo`** shows its header:

```console runnable
$ seq 1 10 > s2

$ lzma -k s2

$ lzmainfo s2.lzma

s2.lzma
Uncompressed size:             Unknown
Dictionary size:               8 MB (2^23 bytes)
Literal context bits (lc):     3
Literal pos bits (lp):         0
Number of pos bits (pb):       2

$ lzcat s2.lzma | tail -1
10
```

The size is unknown because `lzma` wrote the file as a stream, with an end marker instead of a length.

Kernels and their modules ship compressed too. The kernel's build lets you pick gzip, bzip2, lzma, xz compression, lzo, lz4 or zstd for its image, and the image unpacks itself as it boots; [[kernel-and-hardware]] builds one.

### bzip2 blocks and bzip2recover

`bzip2` compresses each 900 kB block on its own, so damage in one block leaves the others readable. Break a byte near the start of a two-block file:

```console runnable
$ head -c 1000000 man1.txt > small.txt

$ bzip2 -k small.txt

$ cp small.txt.bz2 broken.bz2

$ printf 'XXXXXXXX' | dd of=broken.bz2 bs=1 seek=1000 conv=notrunc status=none

$ bzip2 -t broken.bz2
bzip2: broken.bz2: data integrity (CRC) error in data

You can use the `bzip2recover' program to attempt to recover
data from undamaged sections of corrupted files.

```

`dd` wrote eight `X`s over the bytes from offset 1000, without shortening the file. **`bzip2recover`** writes each block it can find to a file of its own:

```console runnable
$ bzip2recover broken.bz2
bzip2recover 1.0.8: extracts blocks from damaged .bz2 files.
bzip2recover: searching for block boundaries ...
   block 1 runs from 80 to 1575870
   block 2 runs from 1575919 to 1745673
bzip2recover: splitting into blocks
   writing block 1 to `rec00001broken.bz2' ...
   writing block 2 to `rec00002broken.bz2' ...
bzip2recover: finished

$ bzip2 -t rec00002broken.bz2

$ bzcat rec00002broken.bz2 | wc -c
93900
```

The positions are in bits. Block 1 holds the damage and fails its test; block 2, the last 93900 bytes of the text, is whole. A gzip or xz file damaged the same way is lost from the damage onward.

## Reading compressed files without unpacking them

Each format has a family of commands that decompress on the fly and hand the text to an ordinary tool:

| Do this | gzip | bzip2 | xz | lzma | zstd |
| --- | --- | --- | --- | --- | --- |
| Print | `zcat` | `bzcat` | `xzcat` | `lzcat` | `zstdcat` |
| Page through | `zless`, `zmore` | `bzless`, `bzmore` | `xzless`, `xzmore` | `lzless`, `lzmore` | `zstdless` |
| Search | `zgrep`, `zegrep`, `zfgrep` | `bzgrep`, `bzegrep`, `bzfgrep` | `xzgrep`, `xzegrep`, `xzfgrep` | `lzgrep`, `lzegrep`, `lzfgrep` | `zstdgrep` |
| Compare | `zdiff`, `zcmp` | `bzdiff`, `bzcmp` | `xzdiff`, `xzcmp` | `lzdiff`, `lzcmp` | |

`zless man1.txt.gz` opens the text in `less`, and `zmore` in `more`. Most of them are short shell scripts:

```console runnable
$ file "$(command -v zless)" "$(command -v bzless)" "$(command -v xzmore)" "$(command -v lzless)"
/usr/bin/zless:  POSIX shell script, ASCII text executable
/usr/bin/bzless: symbolic link to bzmore
/usr/bin/xzmore: POSIX shell script, ASCII text executable
/usr/bin/lzless: symbolic link to /etc/alternatives/lzless
```

The grep family takes `grep`'s options. Count the manual pages' `NAME` lines in each copy:

```console runnable
$ zgrep -c NAME man1.txt.gz
1024

$ bzgrep -c NAME man1.txt.bz2
1024

$ xzgrep -c NAME man1.txt.xz
1024

$ zstdgrep -c NAME man1.txt.zst
1024

$ zegrep -c 'NAME|SYNOPSIS' man1.txt.gz
1788

$ zfgrep -c '.TH' man1.txt.gz
795
```

`zegrep` is `zgrep -E`, extended patterns, where `|` means or. `zfgrep` is `zgrep -F`, fixed strings, where `.` is only a dot. `bzegrep`, `xzfgrep` and the rest do the same for their formats; [[text-processing]] teaches the patterns.

`zdiff` and `zcmp` run `diff` and `cmp` on the decompressed contents:

```console runnable
$ seq 1 10 > n10

$ seq 1 11 > n11

$ gzip n10 n11

$ zdiff n10.gz n11.gz
10a11
> 11

$ zcmp n10.gz n11.gz
cmp: EOF on ‘/dev/fd/5’ after byte 21, line 10
```

The second file has one more line, `11`, after line 10. `cmp` names the shorter input, which `zcmp` passed it as `/dev/fd/5`, a pipe. This module's lesson Comparing and patching reads `diff`'s output in full.

### The rest of gzip's family

**`uncompress`** reads `.Z` files from `compress`, the Unix compressor before gzip; on this system it is `gunzip` under another name, since `gunzip` reads `.Z` too:

```console runnable
$ file "$(command -v uncompress)" "$(command -v gunzip)"
/usr/bin/uncompress: symbolic link to gunzip
/usr/bin/gunzip:     POSIX shell script, ASCII text executable
```

**`znew`** recompresses `.Z` files as `.gz`: `znew old.Z` writes `old.gz`. **`zforce`** adds `.gz` to gzip files whose names lack it, so `gunzip` will take them:

```console runnable
$ cp n10.gz n10-copy

$ zforce n10-copy
n10-copy -- replaced with n10-copy.gz
```

**`gzexe`** compresses a program into one that unpacks itself into a temporary file each time it runs; **`bzexe`** does the same with bzip2:

```console runnable
$ cp /usr/bin/seq myseq

$ gzexe myseq
myseq:	 68.5% -- replaced with stdout

$ ls -l myseq myseq~
-rwxr-xr-x 1 learner learner 22411 Oct 28 02:45 myseq
-rwxr-xr-x 1 learner learner 68224 Oct 28 02:45 myseq~

$ ./myseq 3
1
2
3

$ head -2 myseq
#!/bin/sh
skip=49

$ gzexe -d myseq

$ ls -l myseq
-rwxr-xr-x 1 learner learner 68224 Oct 28 02:45 myseq
```

The new `myseq` is a shell script with the compressed program after it; the original is kept as `myseq~`. `gzexe -d` puts the program back. It saves disk space at the cost of every start, and is rarely worth it today.

## zip and unzip

A **zip** file is an archive and its compression in one, and the format Windows and macOS open with no tools. **`zip -r`** adds a directory and everything below it:

```console runnable
$ zip -r site.zip site
  adding: site/ (stored 0%)
  adding: site/css/ (stored 0%)
  adding: site/css/style.css (stored 0%)
  adding: site/license.txt (deflated 66%)
  adding: site/numbers.txt (deflated 54%)
  adding: site/img/ (stored 0%)
  adding: site/img/photo.bin (deflated 0%)
  adding: site/.cache/ (stored 0%)
  adding: site/.cache/state (stored 0%)

$ ls -l site.zip
-rw-r--r-- 1 learner learner 224684 Oct 28 02:45 site.zip
```

`stored` means kept as it was, `deflated` compressed, with the same method as gzip. zip compresses each file on its own, so it can take one out quickly, but it cannot use what files have in common, as a compressed `tar` does. `-x` leaves files out, `-q` stops the report, and `-1` to `-9` set the level, as in gzip; `-0` only stores. **`unzip -l`** lists the contents, and **`zipinfo`** lists them in the style of `ls -l`:

```console runnable
$ unzip -l site.zip
Archive:  site.zip
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  2026-10-28 02:45   site/
        0  2026-10-28 02:45   site/css/
       22  2026-10-28 02:45   site/css/style.css
    35149  2026-10-28 02:45   site/license.txt
    23893  2026-10-28 02:45   site/numbers.txt
        0  2026-10-28 02:45   site/img/
   200000  2026-10-28 02:45   site/img/photo.bin
        0  2026-10-28 02:45   site/.cache/
        4  2026-10-28 02:45   site/.cache/state
---------                     -------
   259068                     9 files

$ zipinfo site.zip
Archive:  site.zip
Zip file size: 224684 bytes, number of entries: 9
drwxr-xr-x  3.0 unx        0 bx stor 26-Oct-28 02:45 site/
drwxr-xr-x  3.0 unx        0 bx stor 26-Oct-28 02:45 site/css/
-rw-r--r--  3.0 unx       22 tx stor 26-Oct-28 02:45 site/css/style.css
-rw-r--r--  3.0 unx    35149 tx defN 26-Oct-28 02:45 site/license.txt
-rw-r--r--  3.0 unx    23893 tx defN 26-Oct-28 02:45 site/numbers.txt
drwxr-xr-x  3.0 unx        0 bx stor 26-Oct-28 02:45 site/img/
-rw-r--r--  3.0 unx   200000 bx defN 26-Oct-28 02:45 site/img/photo.bin
drwxr-xr-x  3.0 unx        0 bx stor 26-Oct-28 02:45 site/.cache/
-rw-r--r--  3.0 unx        4 tx stor 26-Oct-28 02:45 site/.cache/state
9 files, 259068 bytes uncompressed, 223270 bytes compressed:  13.8%
```

Each `zipinfo` line has the mode, the zip version and system that made the entry, the size, `t` or `b` for text or binary, then `x` when the entry carries extra fields such as Unix times, the method, `stor` or `defN`, and the time. `zipinfo -1` prints only the names.

**`unzip -t`** tests every entry, and **`-d DIR`** extracts into a directory:

```console runnable
$ unzip -t site.zip
Archive:  site.zip
    testing: site/                    OK
    testing: site/css/                OK
    testing: site/css/style.css       OK
    testing: site/license.txt         OK
    testing: site/numbers.txt         OK
    testing: site/img/                OK
    testing: site/img/photo.bin       OK
    testing: site/.cache/             OK
    testing: site/.cache/state        OK
No errors detected in compressed data of site.zip.

$ unzip -q site.zip -d out

$ find out -type f | sort
out/site/.cache/state
out/site/css/style.css
out/site/img/photo.bin
out/site/license.txt
out/site/numbers.txt
```

Unlike `tar`, `unzip` asks before it replaces a file:

```console
$ unzip site.zip -d out site/numbers.txt
Archive:  site.zip
replace out/site/numbers.txt? [y]es, [n]o, [A]ll, [N]one, [r]ename: n
```

`-o` overwrites without asking, and `-n` never overwrites. Names after the zip file pick entries, and there `*` matches across `/` with no option needed. `-p` writes entries to standard output, and `-j` drops their directories:

```console runnable
$ unzip -p site.zip site/css/style.css
body { color: navy; }

$ unzip -j -q site.zip 'site/css/*' -d flat

$ ls flat
style.css
```

**`zipgrep`** searches inside the entries with `egrep`'s patterns:

```console runnable
$ zipgrep navy site.zip
site/css/style.css:body { color: navy; }
```

### Changing a zip file

`zip` updates an archive in place. **`-u`** replaces entries whose files changed, and **`-d`** deletes entries:

```console runnable
$ zip -d site.zip 'site/.cache/*'
deleting: site/.cache/
deleting: site/.cache/state

$ zip -z site.zip <<< 'Site backup for October'
enter new zip file comment (end with .):

$ unzip -z site.zip
Archive:  site.zip
Site backup for October
```

`-z` sets the comment for the whole file, from standard input. **`zipnote`** writes out every entry's name and comment, and `zipnote -w` reads them back; a line `@=NEWNAME` under a name renames that entry:

```console runnable
$ zipnote site.zip > notes.txt

$ head -8 notes.txt
@ site/
@ (comment above this line)
@ site/css/
@ (comment above this line)
@ site/css/style.css
@ (comment above this line)
@ site/license.txt
@ (comment above this line)

$ sed -i 's|^@ site/numbers.txt$|&\n@=site/count.txt|' notes.txt

$ zipnote -w site.zip < notes.txt

$ zipinfo -1 site.zip
site/
site/css/
site/css/style.css
site/license.txt
site/count.txt
site/img/
site/img/photo.bin
```

### Passwords

**`zip -e`** encrypts the entries it adds, and asks for a password twice:

```console
$ zip -e locked.zip site/css/style.css
Enter password:
Verify password:
  adding: site/css/style.css (stored 0%)
```

`unzip` asks for it in turn, `[locked.zip] site/css/style.css password:`, and **`zipcloak`** encrypts the entries of an existing zip file, or with `-d` decrypts them. `-P` gives the password on the command line, where other users can see it in the process list and your shell keeps it in its history; this lab file is the only place for it:

```console runnable
$ zip -q -P secret locked.zip site/css/style.css

$ zipinfo locked.zip | tail -2
-rw-r--r--  3.0 unx       22 TX stor 26-Oct-28 02:45 site/css/style.css
1 file, 22 bytes uncompressed, 22 bytes compressed:  0.0%

$ unzip -P secret -p locked.zip site/css/style.css
body { color: navy; }
```

A capital `T` or `B` in `zipinfo` marks an encrypted entry. This is zip's old encryption, which tools can break, and the names and sizes stay readable. For real secrets, encrypt with the tools [[cryptography]] teaches.

### Splitting, streaming, self-extracting

**`zipsplit`** splits a zip file into smaller zip files, each one whole and readable alone, as long as no single entry is too big:

```console runnable
$ for n in 1 2 3; do head -c 400000 /dev/urandom > part$n.bin; done

$ zip -q parts.zip part1.bin part2.bin part3.bin

$ zipsplit -n 900000 parts.zip
2 zip files will be made (100% efficiency)
creating: parts1.zip
creating: parts2.zip

$ zipinfo -1 parts2.zip
part3.bin
```

`zip -s 1m` instead writes one archive in 1 MB pieces, `.z01`, `.z02` and the `.zip`, which need each other. **`funzip`** extracts the first entry of a zip file from standard input, so it works at the end of a pipe:

```console runnable
$ zip -q one.zip site/css/style.css

$ cat one.zip | funzip
body { color: navy; }
```

**`unzipsfx`** is a small extractor; a zip file put after it makes a program that unpacks itself, and `zip -A` fixes the offsets inside it:

```console runnable
$ cat /usr/bin/unzipsfx one.zip > one.run

$ chmod +x one.run

$ zip -A one.run
Zip entry offsets appear off by 137696 bytes - correcting...

$ mkdir sfx

$ cd sfx

$ ../one.run
UnZipSFX 6.00 of 20 April 2009, by Info-ZIP (http://www.info-zip.org).
 extracting: site/css/style.css      

$ cd ..
```

## cpio

**`cpio`**, copy in and out, is older than `tar`'s common form, and reads the names to archive from standard input, one per line. That makes it the partner of `find`. **`-o`**, copy-out, writes an archive; **`-H newc`** picks the portable format the Linux kernel reads:

```console runnable
$ find site | cpio -o -H newc > site.cpio
509 blocks

$ file site.cpio
site.cpio: ASCII cpio archive (SVR4 with no CRC)
```

`cpio` reports its size in 512-byte blocks, on standard error. **`-i`**, copy-in, reads an archive from standard input; with **`-t`** it only lists, and `-v` lists in the style of `ls -l`:

```console runnable
$ cpio -t < site.cpio
site
site/css
site/css/style.css
site/license.txt
site/numbers.txt
site/img
site/img/photo.bin
site/.cache
site/.cache/state
509 blocks

$ cpio -itv < site.cpio | head -3
509 blocks
drwxr-xr-x   5 learner  learner         0 Oct 28 02:45 site
drwxr-xr-x   2 learner  learner         0 Oct 28 02:45 site/css
-rw-r--r--   1 learner  learner        22 Oct 28 02:45 site/css/style.css
```

In the second listing, `509 blocks` came first: `cpio` wrote it to the terminal directly, before `head` had printed what came down the pipe. The names are `find`'s, in `find`'s order, with no `/` after a directory; `numbers.txt` has its own name, since `zipnote` renamed only the zip file's entry. Extract with `-i` into the current directory; **`-d`** makes the directories that are needed, and patterns pick members:

```console runnable
$ mkdir cp-out

$ cd cp-out

$ cpio -id 'site/css/*' < ../site.cpio
509 blocks

$ find . -type f
./site/css/style.css

$ cpio -id < ../site.cpio
cpio: ‘site/css/style.css’ not created: newer or same age version exists
509 blocks

$ cd ..
```

`cpio` does not replace a file that is as new as the member, and `-u` makes it. **`-p`**, pass-through, copies the named files into a directory with no archive between, as a filtered copy of a tree:

```console runnable
$ mkdir cp-pass

$ find site -name '*.txt' | cpio -pd cp-pass
116 blocks

$ find cp-pass -type f | sort
cp-pass/site/license.txt
cp-pass/site/numbers.txt
```

`find -print0 | cpio -0` copes with names that hold newlines, and `find -depth` lists each directory after its contents, so that `cpio` can set a read-only directory's mode after filling it. The kernel unpacks a `newc` archive, compressed, as the first files it sees when it boots: the initramfs, in [[boot-and-recovery]]. `rpm2cpio` turns an RPM package into one, in [[software-and-packages]].

## Which tool

| Job | Tool |
| --- | --- |
| A backup or a copy of a tree, keeping modes and owners | `tar`, compressed with `-z` or `--zstd` |
| A release, downloaded many times | `tar -J` for the smallest, or zstd at a high level |
| Logs and other files you compress as they are written | `gzip` or `zstd` |
| Files for someone on Windows or macOS | `zip` |
| An archive of what `find` selects, or an initramfs | `cpio -H newc` |
| One damaged file whose rest you want back | bzip2's blocks, and `bzip2recover` |

```quiz
id: arc-gzip-keeps
question: "A directory holds only notes.txt. You run  gzip notes.txt . What does  ls  show?"
options:
  - text: "notes.txt.gz"
    correct: true
  - "notes.txt  notes.txt.gz"
  - "notes.txt, now compressed in place"
  - "notes.gz"
explanation: "gzip, bzip2 and xz replace the file with the compressed one, unless -k keeps the original. zstd is the one that keeps it without being asked."
```

```quiz
id: arc-name-no-gzip
question: "You run  tar -cf backup.tar.gz docs . What is backup.tar.gz?"
options:
  - text: "An uncompressed tar archive, whatever its name says"
    correct: true
  - "A gzip-compressed tar archive"
  - "Nothing: tar refuses the .gz name without -z"
  - "A gzip file of docs with no tar inside"
explanation: "The name does not compress anything. -z compresses with gzip, and -a picks the compressor from the name. file backup.tar.gz says POSIX tar archive."
```

```quiz
id: arc-strip
question: "release.tar.gz lists  app-2.1/bin/app  and  app-2.1/README . What does  tar -xzf release.tar.gz -C /opt/app --strip-components=1  create?"
options:
  - text: "/opt/app/bin/app and /opt/app/README"
    correct: true
  - "/opt/app/app-2.1/bin/app and /opt/app/app-2.1/README"
  - "/opt/app/app and /opt/app/README"
  - "app-2.1/bin/app and app-2.1/README in the current directory"
explanation: "-C changes into /opt/app first, and --strip-components=1 drops the first part of each name, app-2.1/, as it extracts."
```

```mistakes
- **`tar -cfv x.tar dir`.** `-f` takes the next word, so the archive is named `v`. Put `f` last in a bundle: `tar -cvf x.tar dir`.
- **Naming an archive `.tar.gz` without `-z`.** The name compresses nothing. Use `-z`, or `-a` to follow the name.
- **Extracting an archive you have not listed.** It may have no top directory, or absolute names. `tar -tf` first, then `-C` into a new directory.
- **`tar -xf a.tar 'dir/*'`.** Without `--wildcards`, `tar` looks for a member with a star in its name.
- **Forgetting that `gzip` deletes the original.** `-k` keeps it, and `-c` writes to standard output and touches nothing.
- **Compressing what is compressed already.** Photos, videos, zip files and `.gz` files shrink by almost nothing, and take time.
- **`zip -P` for a password you care about.** It shows in the process list and the history, and zip's old encryption is weak anyway.
- **`cpio -i` with the archive as an argument.** `cpio` reads the archive, and the list of names, from standard input: `cpio -i < a.cpio`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/files-and-directories/archives-and-compression`.

```task
id: arc-backup
title: Back up a site
goal: |
  Make `~/lab/files-and-directories/archives-and-compression/blog-backup.tar.gz`, a tar archive compressed with gzip, of the directory `blog` beside it. Leave `blog/.cache` out of it. The members' names start with `blog/`, as they do when you archive `blog` from `~/lab/files-and-directories/archives-and-compression`. Leave `blog` itself as it is.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/archives-and-compression
  cd /home/learner/lab/files-and-directories/archives-and-compression && rm -rf blog blog-backup.tar.gz && mkdir -p blog/posts blog/img blog/.cache/thumbs && printf '<h1>My blog</h1>\n' > blog/index.html && printf 'First post\n' > blog/posts/first.md && printf 'Second post\n' > blog/posts/second.md && printf 'logo\n' > blog/img/logo.png && printf 'cached\n' > blog/.cache/pages.db && printf 'thumb\n' > blog/.cache/thumbs/logo.png
hints:
  - '`tar -czf NAME.tar.gz DIR` creates a gzip-compressed archive of DIR.'
  - '`--exclude=.cache` leaves out every member with `.cache` in its path.'
  - '`tar -tzf blog-backup.tar.gz` lists what went in.'
checks:
  - name: blog-backup.tar.gz is gzip-compressed
    run: cd /home/learner/lab/files-and-directories/archives-and-compression && test -f blog-backup.tar.gz && file -b blog-backup.tar.gz | cut -d, -f1
    expect: gzip compressed data
  - name: it holds the four files, and not .cache
    run: cd /home/learner/lab/files-and-directories/archives-and-compression && tar -tzf blog-backup.tar.gz | sed -e 's|^\./||' -e 's|/$||' | grep -vx blog | LC_ALL=C sort
    expect: |
      blog/img
      blog/img/logo.png
      blog/index.html
      blog/posts
      blog/posts/first.md
      blog/posts/second.md
  - name: blog is still whole
    run: cd /home/learner/lab/files-and-directories/archives-and-compression && test -f blog-backup.tar.gz && cd blog && find . -type f | LC_ALL=C sort
    expect: |
      ./.cache/pages.db
      ./.cache/thumbs/logo.png
      ./img/logo.png
      ./index.html
      ./posts/first.md
      ./posts/second.md
solution: |
  cd ~/lab/files-and-directories/archives-and-compression
  tar -czf blog-backup.tar.gz --exclude=.cache blog
  tar -tzf blog-backup.tar.gz
```

```task
id: arc-extract
title: Take one file from a release
goal: |
  `~/lab/files-and-directories/archives-and-compression/deploy/release.tar.xz` holds a release under the directory `tool-1.4/`. Take its `tool-1.4/config/default.conf` out, and put it at `deploy/restore/default.conf`: in `restore` itself, with the same contents. Leave nothing else in `deploy` but `release.tar.xz` and that file.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/archives-and-compression
  cd /home/learner/lab/files-and-directories/archives-and-compression && rm -rf deploy && mkdir -p deploy/restore deploy/tool-1.4/bin deploy/tool-1.4/config && printf '#!/bin/sh\necho tool 1.4\n' > deploy/tool-1.4/bin/tool && printf 'port = 8080\nlog = info\n' > deploy/tool-1.4/config/default.conf && printf 'port = 9090\n' > deploy/tool-1.4/config/extra.conf && printf 'Tool 1.4\n' > deploy/tool-1.4/README && cd deploy && tar -cJf release.tar.xz tool-1.4 && rm -rf tool-1.4
hints:
  - '`tar -tf release.tar.xz` lists the members; name the one you want after the archive.'
  - '`-C restore` extracts into `restore`, and `--strip-components=2` drops `tool-1.4/config/` from the name.'
  - 'Or write the member to standard output with `-O`, and redirect it into the file.'
checks:
  - name: restore holds default.conf, and deploy nothing else
    run: cd /home/learner/lab/files-and-directories/archives-and-compression/deploy && test -f restore/default.conf && find . | LC_ALL=C sort
    expect: |
      .
      ./release.tar.xz
      ./restore
      ./restore/default.conf
  - name: it is the file from the release
    run: cd /home/learner/lab/files-and-directories/archives-and-compression/deploy && tar -xOJf release.tar.xz tool-1.4/config/default.conf | cmp - restore/default.conf && echo same
    expect: same
solution: |
  cd ~/lab/files-and-directories/archives-and-compression/deploy
  tar -tf release.tar.xz
  tar -xf release.tar.xz -C restore --strip-components=2 tool-1.4/config/default.conf
  ls restore
```

```task
id: arc-cpio
title: Archive the notes with cpio
goal: |
  Make `~/lab/files-and-directories/archives-and-compression/notes.cpio`, a cpio archive in the `newc` format holding every file under `notes` whose name ends in `.md`, at any depth, and nothing else. Its names are the ones `find` prints when you start from `~/lab/files-and-directories/archives-and-compression` (`notes/…`).
setup: |
  mkdir -p /home/learner/lab/files-and-directories/archives-and-compression
  cd /home/learner/lab/files-and-directories/archives-and-compression && rm -rf notes notes.cpio && mkdir -p notes/2026 notes/drafts && printf 'Ideas\n' > notes/ideas.md && printf 'Plan\n' > notes/2026/plan.md && printf 'Team meeting\n' > 'notes/2026/team meeting.md' && printf 'Budget\n' > notes/2026/budget.txt && printf 'Draft\n' > notes/drafts/draft.md && printf 'Scratch\n' > notes/drafts/scratch.tmp
hints:
  - '`find notes -name ''*.md''` prints the names; `cpio -o` reads names like these from its standard input.'
  - '`-H newc` picks the format, and `> notes.cpio` keeps the archive.'
  - '`cpio -it < notes.cpio` lists what went in.'
checks:
  - name: notes.cpio is a newc archive
    run: cd /home/learner/lab/files-and-directories/archives-and-compression && test -f notes.cpio && file -b notes.cpio
    expect: ASCII cpio archive (SVR4 with no CRC)
  - name: it holds the four .md files
    run: cd /home/learner/lab/files-and-directories/archives-and-compression && cpio -it --quiet < notes.cpio | sed 's|^\./||' | LC_ALL=C sort
    expect: |
      notes/2026/plan.md
      notes/2026/team meeting.md
      notes/drafts/draft.md
      notes/ideas.md
  - name: with their contents
    run: cd /home/learner/lab/files-and-directories/archives-and-compression && cpio -i --quiet --to-stdout '*team meeting.md' < notes.cpio | cmp - 'notes/2026/team meeting.md' && echo same
    expect: same
solution: |
  cd ~/lab/files-and-directories/archives-and-compression
  find notes -name '*.md'
  find notes -name '*.md' | cpio -o -H newc > notes.cpio
  cpio -it < notes.cpio
```
