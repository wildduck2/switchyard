---
id: disk-images-and-dumps
title: "Disk images and dumps"
summary: "Backups made of blocks rather than files: a disk in a file with its own partition table, copying one partition out with `dd` and writing it back without destroying the disk, sparse images, checking a copy, metadata-only images with `e2image`, ISO 9660 images with `xorrisofs` and their Rock Ridge and Joliet extensions, El Torito boot records, multisession ISOs as incremental backups, and on the virtual machine, imaging a real disk, mounting an image's partitions with `losetup`, and XFS's own `xfsdump` and `xfsrestore`."
minutes: 45
objectives:
  - Say when an image of a disk is the right backup, and what it costs
  - Copy a partition out of a disk image with `dd`, and write it back with `conv=notrunc`
  - Keep images sparse, and check a copy against its source
  - Make a metadata-only image of an ext4 filesystem with `e2image`
  - Build, read and extract ISO 9660 images with `xorrisofs`, `xorriso` and `osirrox`
  - Mount the partitions of a disk image with `losetup -P`, and dump and restore XFS with `xfsdump` and `xfsrestore`
sources:
  - title: "GNU coreutils manual: dd invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/dd-invocation.html
  - title: "e2image(8)"
    url: https://man7.org/linux/man-pages/man8/e2image.8.html
  - title: "xorrisofs(1)"
    url: https://www.gnu.org/software/xorriso/man_1_xorrisofs.html
  - title: "xorriso(1)"
    url: https://www.gnu.org/software/xorriso/man_1_xorriso.html
  - title: "xfsdump(8)"
    url: https://man7.org/linux/man-pages/man8/xfsdump.8.html
resources:
  - title: "GNU ddrescue manual"
    url: https://www.gnu.org/software/ddrescue/manual/ddrescue_manual.html
    kind: reference
    note: "Copying a failing disk: what it reads first, and what the map file records."
  - title: "ECMA-119, the ISO 9660 standard"
    url: https://ecma-international.org/publications-and-standards/standards/ecma-119/
    kind: reference
    note: "The volume descriptors, directory records and name rules that every ISO image follows."
---

## Copying blocks instead of files

`tar`, `rsync` and `restic` in the last three lessons all work on files: they ask the filesystem for each file's name, contents and metadata, and write those somewhere else. An **image** works one level lower. It copies the blocks of a disk, a partition or a filesystem, in order, whatever they hold.

That's the right backup when the thing you need is below the files:

| You need | Why files aren't enough |
| --- | --- |
| A whole disk, ready to boot | The partition table and the boot loader aren't files |
| An exact copy for forensics or recovery | Deleted files and free space are only in the blocks |
| A filesystem the backup tool can't read | An image needs no knowledge of the format |
| A virtual machine's disk | It's already one file; copying it is imaging it |

And it costs three things. An image is as big as what it copies, free space included, unless it's kept sparse. A restore is all or nothing: one file comes back only by opening the image. And an image of a filesystem that's mounted and being written is a copy of blocks taken at different moments, which may not be a filesystem at all. The next lesson, on consistent snapshots, is about that last one.

The work goes in its own folder, with three small trees to copy. Every file gets the same time, so the listings below come out the same each time:

```sh runnable
mkdir -p ~/lab/backup-and-recovery/disk-images-and-dumps
cd ~/lab/backup-and-recovery/disk-images-and-dumps
rm -rf content iso site out disk.img data.img copy.img cat.img dd.img sparse.img later.txt meta.raw meta.qcow2 full.raw plain.iso rr.iso r.iso boot.iso backup.iso old-a.txt
mkdir -p content iso/docs iso/boot site
printf 'the data partition\n' > content/hello.txt
printf 'Read me first\n' > iso/README.TXT
printf 'A file with a long name\n' > 'iso/docs/A long file name.txt'
chmod 600 'iso/docs/A long file name.txt'
ln -s README.TXT iso/readme
head -c 2048 /dev/zero > iso/boot/stand-in.img
printf 'one\n' > site/a.txt
printf 'two\n' > site/b.txt
find content iso site -exec touch -h -d '2026-11-01 12:00' {} +
```

## A disk in a file

A disk is a run of numbered 512-byte sectors, and so is a file, if you read it 512 bytes at a time. Everything that partitions and formats a disk works on a file too, so a whole disk can be built, copied and taken apart here without root and without a real device. **`truncate`** makes an empty 64 MiB one:

```console runnable
$ truncate -s 64M disk.img

$ printf 'label: gpt\nlabel-id: 6C0F9B2E-1D4A-4C3B-9E57-2A8D3F1B7C40\nstart=2048, size=40960, name=boot\nstart=43008, size=86016, name=data\n' | sfdisk -q disk.img

$ sfdisk -l disk.img
Disk disk.img: 64 MiB, 67108864 bytes, 131072 sectors
Units: sectors of 1 * 512 = 512 bytes
Sector size (logical/physical): 512 bytes / 512 bytes
I/O size (minimum/optimal): 512 bytes / 512 bytes
Disklabel type: gpt
Disk identifier: 6C0F9B2E-1D4A-4C3B-9E57-2A8D3F1B7C40

Device     Start    End Sectors Size Type
disk.img1   2048  43007   40960  20M Linux filesystem
disk.img2  43008 129023   86016  42M Linux filesystem
```

`sfdisk` read a script on its input, one line per setting, and wrote a GPT partition table into the file. `label: gpt` picks the table type; `label-id` fixes the disk's GUID, which `sfdisk` otherwise makes up at random; each other line is a partition, with its first sector, its length in sectors and a name. `-q` keeps it quiet.

In the listing, `Disk identifier` is that GUID. `Start` and `End` are sector numbers, and `Sectors` is the length: 40960 sectors is 20 MiB, and 86016 is 42 MiB. The first partition starts at sector 2048, 1 MiB in, the alignment every partitioning tool uses now. The space before it holds the protective MBR in sector 0 and the GPT header and its partition entries from sector 1. The last 33 sectors of the disk hold the backup copy of the GPT, which is why the second partition ends at 129023 and not at 131071, the last sector.

## A filesystem in a partition, without mounting it

A filesystem in a partition is normally made by naming the partition's device, `/dev/vdb2`. A file has no partition devices, but `mkfs.ext4` can be told where in the file to start. `-E offset=` is that place in bytes, and the size after the file name keeps it inside the partition:

```console runnable
$ mkfs.ext4 -q -L data -d content -E offset=$((43008*512)) disk.img 43008k

$ ls -ls disk.img
4400 -rw-r--r-- 1 learner learner 67108864 Nov 10 17:48 disk.img

$ du -h --apparent-size disk.img; du -h disk.img
64M	disk.img
4.3M	disk.img
```

`$((43008*512))` is the shell's arithmetic: partition 2's first sector times the sector size. `43008k` is its length in KiB, 86016 sectors of half a KiB. Without that size, `mkfs.ext4` would have used the rest of the file and written over the backup GPT. `-L data` is the label, and **`-d content`** fills the new filesystem with the contents of a directory, as root would by mounting it and copying.

The first column of `ls -s` is the space the file takes on disk, in KiB, and the size column is its length. The two differ by fifteen times because the file is **sparse**: `truncate` made 64 MiB of nothing, and only the blocks `sfdisk` and `mkfs.ext4` wrote have been given space. `du` shows the same two numbers: `--apparent-size` is the length, and plain `du` is what's allocated. Any program reading the file gets zeros where nothing was written.

## Copying a partition with dd

**`dd`** copies blocks. It reads from `if=`, the input file, writes to `of=`, the output file, `bs=` bytes at a time, and the rest of its operands say which blocks:

| Operand | Meaning |
| --- | --- |
| `if=FILE`, `of=FILE` | Input and output; standard input and output if left out |
| `bs=N` | Block size for reading and writing: `512`, `4K`, `1M` |
| `count=N` | Copy N blocks, then stop |
| `skip=N` | Skip N blocks of the input first |
| `seek=N` | Skip N blocks of the output first |
| `conv=notrunc` | Don't truncate the output file |
| `conv=sparse` | Seek over blocks of zeros instead of writing them |
| `conv=noerror,sync` | Keep going after a read error, padding the bad block with zeros |
| `status=none`, `noxfer`, `progress` | How much it reports |

To copy one partition out of the disk, `dd` needs its first sector and its length, which the partition table holds. `sfdisk -J` prints the table as JSON, for `jq` to pick from:

```console runnable
$ sfdisk -J disk.img | jq -c '.partitiontable.partitions[] | {node, start, size, name}'
{"node":"disk.img1","start":2048,"size":40960,"name":"boot"}
{"node":"disk.img2","start":43008,"size":86016,"name":"data"}

$ dd if=disk.img of=data.img bs=512 skip=43008 count=86016 status=noxfer
86016+0 records in
86016+0 records out
```

With `bs=512`, a block is a sector, so `skip=` and `count=` take the numbers straight from the table. `dd` reports what it copied as two counts: `86016+0 records in` means 86016 full blocks and 0 partial ones read, and the same for `records out`. A partial block is a short read, which happens at the end of a file whose size isn't a multiple of `bs`, or from a pipe. `status=noxfer` leaves out the third line it usually prints, the bytes copied, the time taken and the speed.

512 bytes at a time is slow on a real disk, because every block is a separate read and write. A bigger block size goes faster, and `iflag=skip_bytes,count_bytes` makes `skip=` and `count=` count bytes, so they no longer depend on `bs`:

```console runnable
$ dd if=disk.img of=data2.img bs=1M iflag=skip_bytes,count_bytes skip=$((43008*512)) count=$((86016*512)) status=none

$ cmp data.img data2.img && echo same
same

$ ls -l data.img data2.img
-rw-r--r-- 1 learner learner 44040192 Nov 10 17:48 data.img
-rw-r--r-- 1 learner learner 44040192 Nov 10 17:48 data2.img

$ rm data2.img
```

**`cmp`** compares two files byte by byte and says nothing if they're the same, so `&& echo same` runs only then. Both are 44040192 bytes, 86016 sectors.

## Reading an image without mounting it

`data.img` is now a whole ext4 filesystem in a file, the same bytes partition 2 holds. Mounting one needs root; the e2fsprogs tools read it as it is. **`blkid`** says what a file or device holds, **`e2fsck -fn`** checks it without changing anything, and **`debugfs -R`** runs one command against it:

```console runnable
$ blkid -o value -s TYPE -s LABEL data.img
data
ext4

$ e2fsck -fn data.img
e2fsck 1.47.2 (1-Jan-2025)
Pass 1: Checking inodes, blocks, and sizes
Pass 2: Checking directory structure
Pass 3: Checking directory connectivity
Pass 4: Checking reference counts
Pass 5: Checking group summary information
data: 13/10752 files (7.7% non-contiguous), 1744/10752 blocks

$ debugfs -R 'ls -l /' data.img | cat
debugfs 1.47.2 (1-Jan-2025)
      2   40755 (2)      0      0    4096 10-Nov-2026 17:48 .
      2   40755 (2)      0      0    4096 10-Nov-2026 17:48 ..
     11   40700 (2)      0      0   16384 10-Nov-2026 17:48 lost+found
     13  100644 (1)   1000   1000      19  1-Nov-2026 12:00 hello.txt

$ debugfs -R 'cat /hello.txt' data.img
debugfs 1.47.2 (1-Jan-2025)
the data partition
```

`e2fsck` ran all five passes: inodes and blocks, the directory structure, whether every directory is reachable, link counts, and the free space summaries. `-f` forces the check even though the filesystem is marked clean, and `-n` answers no to every repair, so it opens the image read-only. The last line is the label, then inodes used out of the total, the share of files stored in more than one run of blocks, and blocks used out of the total. `debugfs` prints its version on standard error. Its `ls` sends the listing through a pager when it writes to a terminal, which `| cat` avoids, since `debugfs` then writes to a pipe. The listing is the root directory's inode numbers, modes in octal, owners, sizes and times. `hello.txt` belongs to UID 1000, the learner, because `-d` copies owners.

The same tools read the partition inside the whole disk, without copying it first: e2fsprogs accepts `?offset=` after a file name, in bytes:

```console runnable
$ debugfs -R 'ls /' "disk.img?offset=$((43008*512))" | cat
debugfs 1.47.2 (1-Jan-2025)
 2  (12) .    2  (12) ..    11  (20) lost+found    13  (4040) hello.txt
```

The short form of `ls` lists each entry as its inode number, its record length in the directory in brackets, and its name. A directory is a block of these records, each long enough for its name, and the last one runs to the end of the 4096-byte block, which is why `hello.txt` has 4040 bytes.

## Sparse copies

`disk.img` is 64 MiB long and takes about 4 MiB. Whether a copy of it stays that small depends on the program:

```console runnable
$ cp disk.img copy.img; cat disk.img > cat.img; dd if=disk.img of=dd.img bs=1M status=none

$ dd if=disk.img of=sparse.img bs=1M conv=sparse status=none

$ ls -ls disk.img copy.img cat.img dd.img sparse.img
65536 -rw-r--r-- 1 learner learner 67108864 Nov 10 17:48 cat.img
 4400 -rw-r--r-- 1 learner learner 67108864 Nov 10 17:48 copy.img
65536 -rw-r--r-- 1 learner learner 67108864 Nov 10 17:48 dd.img
 4400 -rw-r--r-- 1 learner learner 67108864 Nov 10 17:48 disk.img
 5120 -rw-r--r-- 1 learner learner 67108864 Nov 10 17:48 sparse.img

$ rm copy.img cat.img dd.img sparse.img
```

`cp` looks for the holes in its source and leaves holes in the copy, so it stays small. `cat` and a plain `dd` read the holes as zeros, as any reader would, and write the zeros, so their copies take the full 64 MiB. **`conv=sparse`** makes `dd` check each output block and seek over it instead of writing when it's all zeros, which makes the output sparse again. It does that per block, so with `bs=1M` a megabyte that holds one byte of data is written whole, which is why `sparse.img` is a little bigger than the original.

`conv=sparse` is safe only into a new file or a device that's already zeros. Writing over something, it leaves whatever was there in every block it skips, so the copy is the source with old data in its empty parts.

## Checking a copy

A copy is checked by comparing it with the source, and a hash is the way to compare two things that aren't on the same machine. **`sha256sum`** of the image, and of the same sectors read straight out of the disk:

```console runnable
$ sha256sum data.img
2f54952d5495e2a8d6be1b86f4b14daa542149da39329b348d123cf78f67d335  data.img

$ dd if=disk.img bs=512 skip=43008 count=86016 status=none | sha256sum
2f54952d5495e2a8d6be1b86f4b14daa542149da39329b348d123cf78f67d335  -
```

`dd` without `of=` writes to its standard output, so the pipe hashes the bytes as they're read, and nothing is stored. With `-` as the file name, `sha256sum` says it read standard input. The two hashes are the same, so the copy is the partition, every byte.

## Writing an image back

Restoring a partition is the copy the other way: `seek=` skips blocks of the output instead of the input. First a change, so there's something to restore. `debugfs -w` opens the image for writing, and `write` copies a file from outside into it:

```console runnable
$ printf 'added later\n' > later.txt

$ debugfs -w -R 'write later.txt later.txt' data.img
debugfs 1.47.2 (1-Jan-2025)
Allocated inode: 14

$ cp disk.img copy.img
```

Writing it back into `copy.img`, the obvious command:

```console runnable
$ dd if=data.img of=copy.img bs=512 seek=43008 status=none

$ ls -l disk.img copy.img
-rw-r--r-- 1 learner learner 66060288 Nov 10 17:48 copy.img
-rw-r--r-- 1 learner learner 67108864 Nov 10 17:48 disk.img

$ sfdisk -l copy.img
GPT PMBR size mismatch (131071 != 129023) will be corrected by write.
Disk copy.img: 63 MiB, 66060288 bytes, 129024 sectors
Units: sectors of 1 * 512 = 512 bytes
Sector size (logical/physical): 512 bytes / 512 bytes
I/O size (minimum/optimal): 512 bytes / 512 bytes
Disklabel type: dos
Disk identifier: 0x00000000

Device     Boot Start    End Sectors Size Id Type
copy.img1           1 129023  129023  63M ee GPT
```

`copy.img` is exactly a MiB shorter. When `of=` is a regular file, `dd` truncates it at the end of what it wrote, so everything after partition 2 went: the backup GPT in the last 33 sectors, and the rest of the alignment gap before them. The main GPT at the start is still there, but it records where the disk ends and where its backup lives, both past the new end of the file, so `sfdisk` rejects it. What's left is the protective MBR in sector 0: `Disklabel type: dos`, and one partition of type `ee` covering the disk, which is only there to keep old tools off a GPT disk. The first line is `sfdisk` noticing that this MBR claims a disk 131072 sectors long, and saying it would fix that if it wrote anything. On a real disk `dd` can't truncate anything and this never happens, which is why the habit comes from devices and fails on image files.

**`conv=notrunc`** keeps the rest of the output:

```console runnable
$ dd if=data.img of=disk.img bs=512 seek=43008 conv=notrunc status=none

$ ls -l disk.img
-rw-r--r-- 1 learner learner 67108864 Nov 10 17:48 disk.img

$ sfdisk --verify disk.img
disk.img:
No errors detected.
Header version: 1.0
Using 2 out of 128 partitions.
A total of 2015 free sectors is available in 1 segment.

$ debugfs -R 'ls /' "disk.img?offset=$((43008*512))" | cat
debugfs 1.47.2 (1-Jan-2025)
 2  (12) .    2  (12) ..    11  (20) lost+found    13  (20) hello.txt
 14  (4020) later.txt

$ rm copy.img
```

The disk is still 64 MiB, and `sfdisk --verify` checks both copies of the table and finds no errors. It also reports the GPT header version, how many of the 128 partition entries are used, and the free space: the 2015 sectors before partition 1 and after partition 2. Partition 2 holds `later.txt`, with the new record taking the end of the block.

## Failing disks

A disk with bad sectors gives a read error, and plain `dd` stops at the first one. `conv=noerror,sync` is the old answer: `noerror` goes on past the error, and `sync` pads the unreadable block with zeros so that everything after it stays at the right offset. Its trouble is the block size: with `bs=1M`, one bad sector costs a whole MiB of zeros, and with `bs=512` the copy of a healthy disk takes all day. It also reads each bad area many times, and a failing disk often gets worse with every read.

**GNU `ddrescue`**, in the `gddrescue` package, is the tool for this, and not installed here. It copies the good areas first in big blocks, skips the bad ones, then comes back for them sector by sector, and records in a **map file** what has been read, so it can be stopped and started again:

```console
$ ddrescue -n /dev/sdb sdb.img sdb.map
$ ddrescue -r3 /dev/sdb sdb.img sdb.map
```

The first pass, `-n`, skips the slow scraping of bad areas; the second retries them three times. The image is then read like any other, and the map says which parts of it are zeros because the disk wouldn't give them up. A disk that's failing should be imaged once, and everything else done to the image.

## Images of the metadata: e2image

A filesystem's **metadata** is everything except the contents of files: the superblock, the group descriptors, the inode tables, the bitmaps, the directories and the journal. **`e2image`** copies only that, for an ext2, ext3 or ext4 filesystem. Its first use is debugging: an `e2fsck` that fails on a large disk can be reproduced from an image of a few megabytes, which is what the e2fsprogs developers ask for. Its second is a backup of the structure, which `e2image -I` can write back over a filesystem whose metadata was destroyed.

```console runnable
$ e2image -r data.img meta.raw
e2image 1.47.2 (1-Jan-2025)

$ e2image -Q data.img meta.qcow2
e2image 1.47.2 (1-Jan-2025)

$ e2image -ra data.img full.raw
e2image 1.47.2 (1-Jan-2025)

$ ls -ls data.img meta.raw meta.qcow2 full.raw
43008 -rw-r--r-- 1 learner learner 44040192 Nov 10 17:48 data.img
  184 -rw------- 1 learner learner 44040192 Nov 10 17:49 full.raw
  204 -rw------- 1 learner learner   217088 Nov 10 17:48 meta.qcow2
  176 -rw------- 1 learner learner 44040192 Nov 10 17:48 meta.raw

$ file meta.qcow2
meta.qcow2: QEMU QCOW Image (v2), 44040192 bytes (v2), 44040192 bytes
```

`data.img` takes its full length, because the plain `dd` that made it wrote every block, zeros included. **`-r`** writes a raw image: a file as long as the filesystem, with the metadata at the offsets it has in the original and holes everywhere else, so it takes almost nothing. **`-Q`** writes the same thing as a **qcow2** file, QEMU's image format, which stores only the blocks it has and needs no sparse file support where it's copied to; `file` reads its header. **`-a`** adds the data of every file, so `full.raw` is a complete copy of the filesystem, and still sparse, because unused blocks are left out. That makes `e2image -ra` a faster way to copy a mostly empty filesystem than `dd`, which copies every block.

All three can be read with the same tools as the original, and the difference shows in what a file holds:

```console runnable
$ debugfs -R 'ls /' meta.raw 2>/dev/null | cat
 2  (12) .    2  (12) ..    11  (20) lost+found    13  (20) hello.txt
 14  (4020) later.txt

$ debugfs -R 'cat /hello.txt' meta.raw 2>/dev/null | od -c
0000000  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0
0000020  \0  \0  \0
0000023

$ debugfs -R 'cat /hello.txt' full.raw 2>/dev/null
the data partition
```

In `meta.raw` the directory is there, because directories are metadata, and `hello.txt` is the right length, but its 19 bytes are zeros: `od -c` prints each byte as a character, and `\0` is a zero byte. `full.raw` has its contents. The plain form of `e2image`, with no `-r` or `-Q`, writes a more compact format of its own that only `e2image`, `dumpe2fs -i` and `debugfs -i` can read.

## ISO images

An **ISO image** is the filesystem of a CD, DVD or Blu-ray, in a file: ISO 9660, the standard every operating system can read. It's still the format operating systems are installed from, because a machine's firmware can boot one, and it's a sensible one for an archive, because it's read-only, simple, and readable everywhere.

Plain ISO 9660 is strict about names: upper-case letters, digits and underscores, eight characters and a three-character extension, with no owners, permissions or links. Two extensions sit beside the plain names and are what most readers use:

| Extension | Adds | Read by |
| --- | --- | --- |
| **Rock Ridge** | Unix names, owners, permissions, links, device files | Linux, the BSDs, macOS |
| **Joliet** | Long Unicode names, up to 64 characters | Windows |

The tool that made ISO images for decades was `mkisofs`, from cdrtools, and its fork `genisoimage`. Both names are here, because `cloud-image-utils`, which builds the VM's seed disks, needs `genisoimage`, and `mkisofs` is a link to it. `genisoimage` has had no release in years, so this lesson uses **`xorrisofs`**, which takes the same options. It's one of three names for the `xorriso` program: run as `xorrisofs` it behaves like `mkisofs`, as `osirrox` it extracts files, and as `xorriso` it has commands of its own.

```console runnable
$ command -v mkisofs genisoimage xorrisofs xorriso osirrox
/usr/bin/mkisofs
/usr/bin/genisoimage
/usr/bin/xorrisofs
/usr/bin/xorriso
/usr/bin/osirrox

$ find iso -printf '%M %p\n' | sort -k2
drwxr-xr-x iso
-rw-r--r-- iso/README.TXT
drwxr-xr-x iso/boot
-rw-r--r-- iso/boot/stand-in.img
drwxr-xr-x iso/docs
-rw------- iso/docs/A long file name.txt
lrwxrwxrwx iso/readme
```

`command -v` prints a path for each name it finds and nothing for the rest. The tree has a file whose name is too long for ISO 9660, a file only its owner can read, and a symbolic link.

`-o` names the image, and the rest of the line is what goes in it, each directory's contents at the root:

```console runnable
$ xorrisofs -o plain.iso iso 2>/dev/null

$ xorriso -indev plain.iso -lsl / /docs -- 2>/dev/null

'/':
total 4
-rw-r--r--    1 1000     1000           14 Nov  1 12:00 'README.TXT'
drwxr-xr-x    1 1000     1000            0 Nov  1 12:00 'boot'
drwxr-xr-x    1 1000     1000            0 Nov  1 12:00 'docs'
lrwxrwxrwx    1 1000     1000            0 Nov  1 12:00 'readme' -> 'README.TXT'

'/docs':
total 1
-rw-------    1 1000     1000           24 Nov  1 12:00 'A long file name.txt'
```

`xorriso` writes its results on standard output and its progress and notes on standard error, which `2>/dev/null` drops. **`-indev`** names the image to read, and **`-lsl`** lists paths in it like `ls -l`, with numeric owners. Its list of paths ends at `--`, which is how `xorriso` knows where one command's arguments stop.

Every name, owner, mode and link came through, although the command didn't ask for Rock Ridge. That's where `xorrisofs` parts from `mkisofs`: it writes Rock Ridge always. What a reader with no Rock Ridge support sees is the plain ISO 9660 layer, which `-read_fs norock` shows:

```console runnable
$ xorriso -read_fs norock -indev plain.iso -lsl / -- 2>/dev/null
total 4
dr-xr-xr-x    1 0        0               0 Nov  1 12:00 'BOOT'
dr-xr-xr-x    1 0        0               0 Nov  1 12:00 'DOCS'
-r-xr-xr-x    1 0        0               0 Nov  1 12:00 'README'
-r-xr-xr-x    1 0        0              14 Nov  1 12:00 'README.TXT'
```

Upper-case names that fit in eight and three, mode `r-x` for everyone and owner 0, because ISO 9660 has no permissions; the link turned into an empty file called `README`, and the directories into `BOOT` and `DOCS`.

## Rock Ridge, Joliet and a volume ID

The options to know, all accepted by `mkisofs`, `genisoimage` and `xorrisofs`:

| Option | Meaning |
| --- | --- |
| `-R` | Rock Ridge, with owners and modes as they are on disk |
| `-r` | Rock Ridge, with owners set to 0 and every file made readable |
| `-J` | Joliet, for Windows |
| `-V ID` | The volume ID, the name the disc shows when mounted |
| `-iso-level 3` | Allows files over 4 GiB, split in parts |
| `-b FILE`, `-c FILE` | El Torito boot image and boot catalogue, below |

```console runnable
$ xorrisofs -J -R -V BACKUP -o rr.iso iso 2>/dev/null

$ xorrisofs -J -r -V BACKUP -o r.iso iso 2>/dev/null

$ xorriso -indev rr.iso -toc 2>/dev/null | grep -E 'ISO offers|ISO loaded|ISO session'
ISO offers   : Rock_Ridge Joliet
ISO loaded   : Rock_Ridge
ISO session  :   1 ,         0 ,       186s , BACKUP

$ xorriso -indev r.iso -lsl / /docs -- 2>/dev/null

'/':
total 4
-r--r--r--    1 0        0              14 Nov  1 12:00 'README.TXT'
dr-xr-xr-x    1 0        0               0 Nov  1 12:00 'boot'
dr-xr-xr-x    1 0        0               0 Nov  1 12:00 'docs'
lr-xr-xr-x    1 0        0               0 Nov  1 12:00 'readme' -> 'README.TXT'

'/docs':
total 1
-r--r--r--    1 0        0              24 Nov  1 12:00 'A long file name.txt'
```

**`-toc`** prints the image's table of contents. `ISO offers` lists the extensions found, `ISO loaded` the one `xorriso` read the tree from, and each `ISO session` line is a session: its index, the block it starts at, its length in 2048-byte blocks, with `s` for sectors, and its volume ID.

With **`-r`**, every owner is 0 and every file readable by everyone, including the file that was mode 600, and nothing is writable, because the medium isn't. A file with any execute bit gets all three, so a program stays runnable by everyone. That's what an image for other people wants: the UIDs on the machine that made it mean nothing on the machine that reads it. For a backup of your own files, `-R` keeps them as they are.

`file` reads the volume ID from the image's primary volume descriptor, at sector 16:

```console runnable
$ file plain.iso rr.iso
plain.iso: ISO 9660 CD-ROM filesystem data 'ISOIMAGE'
rr.iso:    ISO 9660 CD-ROM filesystem data 'BACKUP'

$ xorriso -indev rr.iso -pvd_info 2>/dev/null | grep -E 'PVD address|Volume Id|Preparer'
PVD address  : 16s
Volume Id    : BACKUP
Preparer Id  : XORRISO-1.5.6 2023.06.07.180001, LIBISOBURN-1.5.6, LIBISOFS-1.5.6, LIBBURN-1.5.6
```

`ISOIMAGE` is the volume ID `xorrisofs` gives an image without `-V`. `PVD address 16s` is where the primary volume descriptor is, and `Preparer Id` is the program that wrote it.

Getting files back doesn't need a mount either. **`osirrox`** copies a path out of the image to a directory:

```console runnable
$ osirrox -indev rr.iso -extract / out 2>/dev/null

$ find out -printf '%M %p\n' | sort -k2
drwxr-xr-x out
-rw-r--r-- out/README.TXT
drwxr-xr-x out/boot
-rw-r--r-- out/boot/stand-in.img
drwxr-xr-x out/docs
-rw------- out/docs/A long file name.txt
lrwxrwxrwx out/readme
```

With Rock Ridge read, the modes and the link come back as they were in the tree. Mounting with `mount -o loop` would work too, as root; on a desktop, `udisksctl loop-setup -f FILE` does it for a user.

## Bootable images: El Torito

A machine's firmware boots a CD by looking for an **El Torito** boot record, a pointer at sector 17 to a **boot catalogue**, which lists **boot images**: a file in the image that the firmware loads and runs. A BIOS boot image is usually ISOLINUX's or GRUB's loader; for UEFI it's a small FAT filesystem image holding the EFI loader.

Here a stand-in, 2 KiB of zeros, shows how the options fit. **`-b`** names the boot image, a path inside the tree; **`-no-emul-boot`** says it's a loader to run as it is, rather than a floppy or hard disk image to pretend to be; **`-boot-load-size 4`** loads four 512-byte sectors of it, which is what BIOSes expect:

```console runnable
$ xorrisofs -J -R -V BOOTABLE -b boot/stand-in.img -no-emul-boot -boot-load-size 4 -o boot.iso iso 2>/dev/null

$ xorriso -indev boot.iso -report_el_torito plain 2>/dev/null
El Torito catalog  : 33  1
El Torito cat path : /boot.catalog
El Torito images   :   N  Pltf  B   Emul  Ld_seg  Hdpt  Ldsiz         LBA
El Torito boot img :   1  BIOS  y   none  0x0000  0x00      4          34
El Torito img path :   1  /boot/stand-in.img

$ file boot.iso
boot.iso: ISO 9660 CD-ROM filesystem data 'BOOTABLE' (bootable)
```

`-report_el_torito plain` reads the boot record back. `El Torito catalog : 33 1` is the catalogue's block and length, and `cat path` its name: `xorrisofs` added `/boot.catalog` to the tree because no `-c` named one. The images table has one row: index 1, platform `BIOS`, `B y` for bootable, `Emul none`, the load segment, `Ldsiz 4` sectors, and the block where the image starts. `file` noticed the record.

The images Linux distributions ship are **hybrid**: they also carry an MBR and a GPT, so the same file written to a USB stick with `dd` boots as a disk. `-isohybrid-mbr` and `-e` for an EFI image are the options for that. `xorriso` can print the options that would rebuild an image's boot setup, which is how to remaster a distribution's ISO:

```console runnable
$ xorriso -indev boot.iso -report_el_torito as_mkisofs 2>/dev/null
-V 'BOOTABLE'
--modification-date='2026111017490300'
-c '/boot.catalog'
-b '/boot/stand-in.img'
-no-emul-boot
-boot-load-size 4
```

One option per line, ready to paste after `xorrisofs`: the volume ID, the image's own modification date so a rebuilt one carries the same, and the catalogue and boot image as `-c` and `-b` with their options.

## An ISO as an incremental backup

ISO 9660 can hold several **sessions**, which is how a CD-R was written a bit at a time: each new session is added after the last, with a new directory tree that points at the old files it keeps and the new files it adds. `xorriso` uses that for backups. **`-dev`** opens an image for reading and writing, **`-update_r`** makes a path in the image match a directory on disk, and **`-commit`** writes the change as a new session:

```console runnable
$ xorriso -dev backup.iso -update_r site /site -commit 2>/dev/null

$ printf 'TWO\n' > site/b.txt; printf 'three\n' > site/c.txt; rm site/a.txt

$ xorriso -dev backup.iso -update_r site /site -commit 2>/dev/null

$ xorriso -indev backup.iso -toc 2>/dev/null | grep 'ISO session'
ISO session  :   1 ,        32 ,        26s , ISOIMAGE
ISO session  :   2 ,        64 ,        26s , ISOIMAGE

$ xorriso -indev backup.iso -lsl /site -- 2>/dev/null
total 2
-rw-r--r--    1 1000     1000            4 Nov 10 17:49 'b.txt'
-rw-r--r--    1 1000     1000            6 Nov 10 17:49 'c.txt'
```

Two sessions, each 26 blocks: the second holds only the changed and new files, and a directory tree in which `a.txt` is gone. Reading the image gives the last session. **`-load session N`** reads an older one, and `osirrox` takes it too:

```console runnable
$ xorriso -load session 1 -indev backup.iso -lsl /site -- 2>/dev/null
total 2
-rw-r--r--    1 1000     1000            4 Nov  1 12:00 'a.txt'
-rw-r--r--    1 1000     1000            4 Nov  1 12:00 'b.txt'

$ osirrox -load session 1 -indev backup.iso -extract /site/a.txt old-a.txt 2>/dev/null

$ cat old-a.txt
one
```

The deleted file is still in the first session, the way an incremental `tar` chain keeps it in its level 0. `xorriso` has `-for_backup`, which also records ACLs, extended attributes and MD5 sums of every file, and `-check_md5` to test them later.

## Other image formats

ISO 9660 isn't the only filesystem for optical discs and archives:

| Format | Made with | For |
| --- | --- | --- |
| **ISO 9660 level 3** | `xorrisofs -iso-level 3` | Files over 4 GiB in an ISO |
| **UDF** | `mkudffs`, from `udftools` | DVDs and Blu-rays, files of any size, rewritable media |
| **HFS+** | `xorrisofs -hfsplus` | Hybrid images that old Macs also read |
| **qcow2**, **VMDK**, **VHDX** | `qemu-img convert` | Virtual machine disks, sparse and with snapshots |

A Blu-ray's video uses UDF, and so does any DVD written as a packet-writing disc. `mkudffs` makes one in a file, as `mkfs` does, and Linux mounts it with `-t udf`.

## A real disk: dd and losetup

Everything so far was a file pretending to be a disk. The same commands on a real one need root and a disk to spare, which the virtual machine has. It boots here with three blank disks, `/dev/vdb`, `/dev/vdc` and `/dev/vdd`:

```console runnable
$ vm stop

$ vm boot --disk a:256M --disk b:512M --disk c:512M

$ vm run 'lsblk -o NAME,SIZE,TYPE /dev/vdb /dev/vdc /dev/vdd'
NAME  SIZE TYPE
vdb   256M disk
vdc   512M disk
vdd   512M disk
```

`vm run 'COMMAND'` runs a command as root in the machine, and `vm stop` throws every change away. The first disk gets a GPT with two partitions, and a filesystem with a file on the second. In an `sfdisk` script a partition can leave out its start, which then follows the last one, and its size, which then runs to the end:

```console runnable
$ vm run "printf 'label: gpt\nsize=64M, name=boot\nname=data\n' | sfdisk -q /dev/vdb"

$ vm run 'mkfs.ext4 -q -L data /dev/vdb2 && mount /dev/vdb2 /mnt && echo "on the real disk" > /mnt/hello.txt && umount /mnt'

$ vm run 'lsblk -o NAME,SIZE,FSTYPE,LABEL /dev/vdb'
NAME    SIZE FSTYPE LABEL
vdb     256M
├─vdb1   64M
└─vdb2  190M ext4   data
```

Imaging the whole disk is `dd` with the device as `if=`. The filesystem is unmounted, so nothing changes while it's read:

```console runnable
$ vm run 'dd if=/dev/vdb of=/root/vdb.img bs=1M status=noxfer'
256+0 records in
256+0 records out
```

`/root/vdb.img` is a disk in a file, like `disk.img` above, and the kernel can make it a disk again. **`losetup`** attaches a file to a **loop device**, `/dev/loopN`, a block device whose sectors are the file's. `-f` takes the first free one, `--show` prints its name, and **`-P`** has the kernel read its partition table and make a device for each partition:

```console runnable
$ vm run 'losetup -P --show -f /root/vdb.img'
/dev/loop0

$ vm run 'lsblk -o NAME,SIZE,FSTYPE,LABEL /dev/loop0'
NAME       SIZE FSTYPE LABEL
loop0      256M
├─loop0p1   64M
└─loop0p2  190M ext4   data

$ vm run 'mount -o ro /dev/loop0p2 /mnt && cat /mnt/hello.txt && umount /mnt'
on the real disk

$ vm run 'losetup -d /dev/loop0'
```

`-o ro` mounts it read-only, which is what to do with a backup you're reading from. `losetup -d` detaches it. Without `-P`, a partition inside an image is reached with an offset instead: `losetup -o 68157440 --sizelimit …`, or `mount -o loop,offset=…`, in bytes, as `debugfs` did above. `kpartx -av`, from `multipath-tools`, is the older way to the same partition devices, through the device mapper.

A copy has the same UUIDs as the original: the filesystem's, and with GPT, the disk's and every partition's. With both attached, anything that finds devices by UUID, `/etc/fstab`, LVM, `mount UUID=`, sees two of each and may pick either. XFS refuses to mount a second filesystem with a UUID that's already mounted unless given `-o nouuid`, and a copied LVM physical volume makes LVM warn of duplicates. A clone that will live beside its original gets new UUIDs: `tune2fs -U random`, `xfs_admin -U generate`, `sfdisk --disk-id` and `--part-uuid`.

## Restoring an image to a bigger disk

Writing an image to a disk is the copy the other way, with the device as `of=`. `conv=fsync` makes `dd` flush the device before it exits, so its exit means the data is on the disk:

```console runnable
$ vm run 'dd if=/root/vdb.img of=/dev/vdc bs=4M conv=fsync status=none'

$ vm run 'sfdisk -l /dev/vdc'
GPT PMBR size mismatch (524287 != 1048575) will be corrected by write.
The backup GPT table is not on the end of the device.
Disk /dev/vdc: 512 MiB, 536870912 bytes, 1048576 sectors
Units: sectors of 1 * 512 = 512 bytes
Sector size (logical/physical): 512 bytes / 512 bytes
I/O size (minimum/optimal): 512 bytes / 512 bytes
Disklabel type: gpt
Disk identifier: 2808C988-A6F0-4208-ACEA-DC389D416115

Device      Start    End Sectors  Size Type
/dev/vdc1    2048 133119  131072   64M Linux filesystem
/dev/vdc2  133120 522239  389120  190M Linux filesystem
```

The disk is twice the size of the image, and the table still describes the small one: the protective MBR stops at the old end, and the backup GPT is in the middle of the disk, where the old end was. The kernel didn't re-read the table on its own; `dd` gave no sign it had written one. **`--relocate gpt-bak-std`** moves the backup to the end, and `-N 2` with the line `, +` grows partition 2 to fill the space after it:

```console runnable
$ vm run 'sfdisk -q --relocate gpt-bak-std /dev/vdc'
GPT PMBR size mismatch (524287 != 1048575) will be corrected by write.
The backup GPT table is not on the end of the device. This problem will be corrected by write.

$ vm run "echo ', +' | sfdisk -q -N 2 /dev/vdc"

$ vm run 'partprobe /dev/vdc && lsblk -o NAME,SIZE,FSTYPE /dev/vdc'
NAME    SIZE FSTYPE
vdc     512M
├─vdc1   64M
└─vdc2  447M ext4
```

`-q` doesn't hide the two warnings from the first command, and they're what its write then fixes. **`partprobe`**, from `parted`, asks the kernel to re-read the table, so the devices match it. The partition is bigger and the filesystem in it isn't: ext4 grows with `e2fsck -f` and then **`resize2fs`**, which with no size fills the partition:

```console runnable
$ vm run 'e2fsck -fp /dev/vdc2 && resize2fs /dev/vdc2'
data: 13/48640 files (0.0% non-contiguous), 7229/48640 blocks
resize2fs 1.47.2 (1-Jan-2025)
Resizing the filesystem on /dev/vdc2 to 114427 (4k) blocks.
The filesystem on /dev/vdc2 is now 114427 (4k) blocks long.
```

`-p` repairs whatever is safe to repair without asking, and on a clean filesystem only prints its summary. XFS grows while mounted, with `xfs_growfs`, and never shrinks.

## XFS's own dump: xfsdump and xfsrestore

`dd` copies blocks without knowing what they mean; `tar` asks the kernel for files one at a time. A **dump** program sits between: it's written for one filesystem type, reads that filesystem's own structures to find what to copy, and so copies everything the filesystem holds about each file, with incremental levels from 0 to 9 like the classic Unix `dump`. For ext2, ext3 and ext4 that is still `dump` and `restore`, in the `dump` package, little maintained now. For XFS it's **`xfsdump`** and **`xfsrestore`**, from `xfsdump`, which Red Hat systems install with XFS: they work on a mounted filesystem, and keep extended attributes, ACLs, holes in sparse files and XFS project IDs.

A small XFS filesystem to dump, on the third disk:

```console runnable
$ vm run 'mkfs.xfs -q -L home /dev/vdd && mkdir -p /srv/home && mount /dev/vdd /srv/home'

$ vm run 'mkdir /srv/home/ana /srv/home/ben && echo plans > /srv/home/ana/plans.txt && echo notes > /srv/home/ben/notes.txt'

$ vm run 'xfsdump -l 0 -L home-0 -M disk -f /root/home.0 /srv/home 2>&1 | tail -1'
xfsdump: Dump Status: SUCCESS
```

**`-l 0`** is the level, a full dump. **`-L`** labels the session and **`-M`** the medium; left out, `xfsdump` asks for both at the terminal, and a script started from cron waits there for ever. **`-f`** is the destination, a file or a tape device, and the last argument is the mount point. Its report runs to a few dozen lines, of which the last is the one that matters.

A day's changes, and a level 1, which holds what changed since the last dump of a lower level:

```console runnable
$ vm run 'echo more plans >> /srv/home/ana/plans.txt && rm /srv/home/ben/notes.txt && echo todo > /srv/home/ben/todo.txt'

$ vm run 'xfsdump -l 1 -L home-1 -M disk -f /root/home.1 /srv/home 2>&1 | tail -1'
xfsdump: Dump Status: SUCCESS
```

`xfsdump` knows what the last level 0 was because it keeps an **inventory** in `/var/lib/xfsdump/inventory`, a record of every dump of every filesystem. **`xfsdump -I`** prints it:

```console runnable
$ vm run "xfsdump -I | grep -E 'session label|level:' | tr -s '\t' ' '"
 session label: "home-0"
 level: 0
 session label: "home-1"
 level: 1
```

The inventory is on the machine being backed up, so it's lost with it; the dumps themselves are enough to restore from. `xfsrestore -t` lists what a dump holds:

```console runnable
$ vm run 'xfsrestore -t -f /root/home.1 2>/dev/null | grep -v ^xfsrestore:'
ana/plans.txt
ben/todo.txt
```

A restore of a chain uses **`-r`**, the cumulative mode, once per dump, oldest first, into the same directory. Between runs it keeps its state in `xfsrestorehousekeepingdir` there, and that's how the level 1 knows to delete `notes.txt`, the way `tar -g /dev/null` did:

```console runnable
$ vm run 'mkdir /srv/restored && xfsrestore -r -f /root/home.0 /srv/restored 2>&1 | tail -1'
xfsrestore: Restore Status: SUCCESS

$ vm run 'xfsrestore -r -f /root/home.1 /srv/restored 2>&1 | tail -1'
xfsrestore: Restore Status: SUCCESS

$ vm run 'cd /srv/restored && rm -r xfsrestorehousekeepingdir && find . -type f | sort && cat ana/plans.txt'
./ana/plans.txt
./ben/todo.txt
plans
more plans
```

The housekeeping directory is removed by hand once the last dump is in. One file, from any dump, is **`-s PATH`**, relative to the mount point, and **`-i`** opens an interactive browser of a dump, with `cd`, `ls`, `add` and `extract`:

```console runnable
$ vm run 'mkdir /srv/one && xfsrestore -f /root/home.0 -s ben/notes.txt /srv/one 2>&1 | tail -1 && cat /srv/one/ben/notes.txt'
xfsrestore: Restore Status: SUCCESS
notes

$ vm stop
```

`ben/notes.txt` is gone from the filesystem and from the cumulative restore, and still in the level 0.

```quiz
id: di-notrunc
question: "Why did writing `data.img` back into `copy.img` with `seek=` break the disk, and what fixes it?"
options:
  - text: "`dd` truncates a regular output file after what it writes, removing the backup GPT; `conv=notrunc` keeps it"
    correct: true
  - text: "`seek=` counts bytes, so the partition went to the wrong place; `oflag=seek_bytes` fixes it"
  - text: "The image was bigger than the partition; `count=` fixes it"
  - text: "The disk was sparse; `conv=sparse` fixes it"
explain: "On a device nothing can be truncated, so the same command works there and fails on an image file."
```

```quiz
id: di-sparse
question: "`ls -s` shows `disk.img` taking about 4 MiB, while `ls -l` shows 64 MiB. Which copies keep it small?"
options:
  - text: "`cp`, and `dd` with `conv=sparse`"
    correct: true
  - text: "`cat` and `dd`, because they copy exactly what they read"
  - text: "Only `rsync`"
  - text: "None: every copy of a file takes its full length"
explain: "`cat` and plain `dd` write the zeros they read; `cp` finds the holes, and `conv=sparse` seeks over zero blocks."
```

```quiz
id: di-e2image
question: "What does `e2image -r` copy from an ext4 filesystem?"
options:
  - text: "Its metadata, at the original offsets, with holes where file contents were"
    correct: true
  - text: "Every block, like `dd`"
  - text: "Only the used blocks, file contents included"
  - text: "The superblock alone"
explain: "Files keep their names and lengths but read as zeros; `-a` adds the data."
```

```quiz
id: di-rock-ridge
question: "Which ISO 9660 extension keeps a Unix file's permissions and symbolic links?"
options:
  - text: "Rock Ridge"
    correct: true
  - text: "Joliet"
  - text: "El Torito"
  - text: "UDF"
explain: "Joliet adds long Unicode names for Windows; El Torito is the boot record."
```

```quiz
id: di-r-vs-R
question: "Why would an image meant for other people be made with `-r` rather than `-R`?"
options:
  - text: "`-r` sets owners to 0 and makes every file readable, so the UIDs and modes of the machine that made it don't matter"
    correct: true
  - text: "`-r` is the only one Windows can read"
  - text: "`-r` makes the image bootable"
  - text: "`-R` leaves the Rock Ridge names out"
explain: "`-R` records owners and modes as they are, which suits a backup of your own files."
```

```quiz
id: di-ddrescue
question: "Why is `ddrescue` better than `dd conv=noerror,sync` for a failing disk?"
options:
  - text: "It copies the good areas first, retries bad ones sector by sector, and records progress in a map file"
    correct: true
  - text: "It repairs bad sectors as it reads them"
  - text: "It compresses the image"
  - text: "It's the only one that pads unreadable blocks"
explain: "`dd` loses a whole block per bad sector and keeps hammering bad areas; a dying disk may not survive that."
```

```quiz
id: di-multisession
question: "After two `xorriso -update_r … -commit` runs into one image, how do you get a file that was deleted before the second?"
options:
  - text: "Read the first session with `-load session 1`"
    correct: true
  - text: "It's gone: the second session overwrote the first"
  - text: "Mount the image with `-o session=0`"
  - text: "Run `-update_r` with `-undelete`"
explain: "Each session adds a tree after the last; the old one is still in the image."
```

```quiz
id: di-losetup-p
question: "What does `-P` add to `losetup -f --show disk.img`?"
options:
  - text: "The kernel reads the image's partition table and makes `/dev/loopNp1`, `p2` and so on"
    correct: true
  - text: "It makes the loop device read-only"
  - text: "It prints the partition table"
  - text: "It attaches the image permanently, across reboots"
explain: "Without it, a partition is reached with `-o OFFSET` and `--sizelimit`."
```

```quiz
id: di-xfsrestore-r
question: "Restoring a level 0 and a level 1 `xfsdump` with `xfsrestore -r`, how does a file deleted between them end up?"
options:
  - text: "Deleted: the cumulative restore applies the level 1's deletions, using its housekeeping directory"
    correct: true
  - text: "Restored, because the level 0 holds it"
  - text: "Restored, but marked deleted in the inventory"
  - text: "The second restore fails until it's removed by hand"
explain: "That's the job `-g /dev/null` does for a `tar` chain."
```

## The commands

| Command | What it does |
| --- | --- |
| `truncate -s 64M F` | Makes an empty, sparse file of that length |
| `sfdisk F < script`, `sfdisk -l`, `-J`, `--verify` | Writes, lists, prints as JSON and checks a partition table |
| `mkfs.ext4 -d DIR -E offset=B F SIZE` | Makes a filesystem inside a file, filled from DIR |
| `dd if= of= bs= skip= seek= count=` | Copies blocks |
| `dd … conv=notrunc`, `conv=sparse` | Writes into a file without truncating it; keeps zeros as holes |
| `cmp A B`, `sha256sum` | Compares a copy with its source |
| `debugfs -R 'CMD' F`, `debugfs -w` | Reads, or writes, an ext filesystem in a file |
| `e2image -r`, `-Q`, `-ra` | Copies a filesystem's metadata, as raw or qcow2, or with its data |
| `xorrisofs -J -R -V ID -o F DIR` | Makes an ISO image |
| `xorrisofs -b IMG -no-emul-boot` | Adds an El Torito boot image |
| `xorriso -indev F -lsl`, `-toc`, `-pvd_info`, `-report_el_torito` | Reads an image |
| `osirrox -indev F -extract PATH DIR` | Copies files out of an image |
| `xorriso -dev F -update_r DIR PATH -commit` | Adds a session that brings PATH up to date |
| `losetup -P --show -f F`, `losetup -d` | Attaches an image with its partitions; detaches it |
| `sfdisk --relocate gpt-bak-std`, `partprobe` | Moves the backup GPT to the end; re-reads the table |
| `xfsdump -l N -L L -M M -f F MNT`, `xfsdump -I` | Dumps an XFS filesystem; lists the inventory |
| `xfsrestore -r -f F DIR`, `-t`, `-s PATH`, `-i` | Restores a chain; lists; restores one path; browses |

```mistakes
- **`dd` into an image file without `conv=notrunc`.** Everything after the write is cut off.
- **Swapping `if=` and `of=`.** `dd` asks nothing; the disk you meant to read is overwritten.
- **`conv=sparse` over existing data.** The blocks it skips keep what was there.
- **Imaging a mounted, busy filesystem.** The copy is blocks from different moments.
- **`bs=512` on a big disk.** Correct, and very slow; use `1M` with `iflag=skip_bytes,count_bytes`.
- **Expecting `-R` images to look the same on other machines.** They keep the maker's UIDs; use `-r`.
- **Attaching a clone beside its original.** Two of every UUID; give the clone new ones.
- **`xfsdump` without `-L` and `-M` from a script.** It waits at the terminal for labels.
```

## Practice

```task
id: di-extract
title: Copy one partition out of a disk image
goal: |
  `~/lab/backup-and-recovery/disk-images-and-dumps/extract/disk.img` is a disk with a GPT and two partitions. Copy its second partition, exactly and nothing more, into `part2.img` beside it.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/disk-images-and-dumps/extract
  cd /home/learner/lab/backup-and-recovery/disk-images-and-dumps/extract && rm -f part2.img && { [ -f disk.img ] || { rm -rf c && mkdir c && printf 'invoices for november\n' > c/invoices.txt && truncate -s 48M disk.img && printf 'label: gpt\nlabel-id: 0F5A2C3D-7B1E-4E8F-9A6B-5C4D3E2F1A0B\nstart=2048, size=12288, name=efi\nstart=14336, size=81920, name=data\n' | sfdisk -q disk.img && mkfs.ext4 -q -L data -d c -E offset=7340032 disk.img 40960k && rm -rf c; }; }
hints:
  - '`sfdisk -l disk.img`, or `sfdisk -J` with `jq`, gives the partition''s first sector and its length in sectors.'
  - '`dd` with `bs=512` takes those as `skip=` and `count=`.'
checks:
  - name: part2.img is the partition's length
    run: stat -c %s /home/learner/lab/backup-and-recovery/disk-images-and-dumps/extract/part2.img 2>&1
    expect: "41943040"
  - name: it holds the same bytes as the partition
    run: cd /home/learner/lab/backup-and-recovery/disk-images-and-dumps/extract && dd if=disk.img bs=512 skip=14336 count=81920 status=none | cmp - part2.img 2>&1 && echo same
    expect: same
  - name: the filesystem in it reads
    run: debugfs -R 'cat /invoices.txt' /home/learner/lab/backup-and-recovery/disk-images-and-dumps/extract/part2.img 2>/dev/null
    expect: invoices for november
solution: |
  cd ~/lab/backup-and-recovery/disk-images-and-dumps/extract
  sfdisk -l disk.img
  dd if=disk.img of=part2.img bs=512 skip=14336 count=81920
```

```task
id: di-writeback
title: Restore a partition in place
goal: |
  In `~/lab/backup-and-recovery/disk-images-and-dumps/writeback/`, `data-new.img` is a newer copy of the filesystem in partition 1 of `disk.img`. Write it into that partition, so that `disk.img` keeps its size and its partition table, and partition 1 holds the new filesystem.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/disk-images-and-dumps/writeback
  cd /home/learner/lab/backup-and-recovery/disk-images-and-dumps/writeback && { [ -f .disk.orig ] && [ -f data-new.img ] || { rm -rf c && mkdir c && printf 'version 1\n' > c/release.txt && truncate -s 32M .disk.orig && printf 'label: gpt\nlabel-id: 3E8D1C2B-4A5F-4B6E-8D7C-9F0A1B2C3D4E\nstart=2048, size=20480, name=data\n' | sfdisk -q .disk.orig && mkfs.ext4 -q -L data -d c -E offset=1048576 .disk.orig 10240k && printf 'version 2\n' > c/release.txt && rm -f data-new.img && mkfs.ext4 -q -L data -d c data-new.img 10240k && rm -rf c; }; } && cp .disk.orig disk.img
hints:
  - '`sfdisk -l disk.img` says where partition 1 starts.'
  - '`seek=` skips blocks of the output. On a regular file, `dd` cuts off everything after what it wrote unless told `conv=notrunc`.'
checks:
  - name: disk.img is still 32 MiB
    run: stat -c %s /home/learner/lab/backup-and-recovery/disk-images-and-dumps/writeback/disk.img 2>&1
    expect: "33554432"
  - name: its partition table is whole
    run: sfdisk --verify /home/learner/lab/backup-and-recovery/disk-images-and-dumps/writeback/disk.img 2>&1 | sed -n 2p
    expect: No errors detected.
  - name: partition 1 holds the new filesystem
    run: debugfs -R 'cat /release.txt' '/home/learner/lab/backup-and-recovery/disk-images-and-dumps/writeback/disk.img?offset=1048576' 2>/dev/null
    expect: version 2
solution: |
  cd ~/lab/backup-and-recovery/disk-images-and-dumps/writeback
  sfdisk -l disk.img
  dd if=data-new.img of=disk.img bs=512 seek=2048 conv=notrunc
```

```task
id: di-iso
title: A bootable release image
goal: |
  In `~/lab/backup-and-recovery/disk-images-and-dumps/release-iso/`, make `release.iso` from the contents of `release/`, with:

  - the volume ID `REL_2_0`;
  - Rock Ridge, with every file owned by root and readable by everyone;
  - Joliet;
  - `boot/loader.img` as a no-emulation El Torito boot image, loading 4 sectors.
setup: |
  mkdir -p /home/learner/lab/backup-and-recovery/disk-images-and-dumps/release-iso
  cd /home/learner/lab/backup-and-recovery/disk-images-and-dumps/release-iso && rm -rf release release.iso && mkdir -p release/bin release/boot && printf '#!/bin/sh\necho hello\n' > release/bin/hello && chmod 700 release/bin/hello && ln -s bin/hello release/run && printf 'Release 2.0\n' > 'release/Release notes.txt' && head -c 2048 /dev/zero > release/boot/loader.img && find release -exec touch -h -d '2026-11-01 12:00' {} +
hints:
  - '`-r` is Rock Ridge with owners set to 0 and read bits for everyone; `-J` is Joliet; `-V` is the volume ID.'
  - '`-b boot/loader.img -no-emul-boot -boot-load-size 4`, with the path inside the tree.'
checks:
  - name: the volume ID
    run: xorriso -indev /home/learner/lab/backup-and-recovery/disk-images-and-dumps/release-iso/release.iso -pvd_info 2>/dev/null | grep 'Volume Id'
    expect: "Volume Id    : REL_2_0"
  - name: Rock Ridge and Joliet
    run: xorriso -indev /home/learner/lab/backup-and-recovery/disk-images-and-dumps/release-iso/release.iso -toc 2>/dev/null | grep 'ISO offers'
    expect: "ISO offers   : Rock_Ridge Joliet"
  - name: the program and the link, owned by root and readable
    run: xorriso -indev /home/learner/lab/backup-and-recovery/disk-images-and-dumps/release-iso/release.iso -lsl /bin /run -- 2>/dev/null | grep -E '^[-l]' | awk '{print $1, $3, $4, $NF}'
    expect: |
      lr-xr-xr-x 0 0 'bin/hello'
      -r-xr-xr-x 0 0 'hello'
  - name: the boot image
    run: xorriso -indev /home/learner/lab/backup-and-recovery/disk-images-and-dumps/release-iso/release.iso -report_el_torito plain 2>/dev/null | grep -E 'boot img|img path' | tr -s ' ' | sed 's/ [0-9]*$//'
    expect: |
      El Torito boot img : 1 BIOS y none 0x0000 0x00 4
      El Torito img path : 1 /boot/loader.img
solution: |
  cd ~/lab/backup-and-recovery/disk-images-and-dumps/release-iso
  xorrisofs -r -J -V REL_2_0 -b boot/loader.img -no-emul-boot -boot-load-size 4 -o release.iso release
```
