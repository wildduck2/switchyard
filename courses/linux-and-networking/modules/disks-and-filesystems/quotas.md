---
id: quotas
title: "Quotas"
summary: "Limits on how much each user and group may store: turning quotas on for ext4 and XFS, soft and hard limits and the grace period between them, setting limits with `setquota` and `edquota`, and reporting them with `quota` and `repquota`."
minutes: 35
objectives:
  - Say what a quota limits, and what soft limits, hard limits and the grace period do
  - Turn on user and group quotas on ext4, with the `quota` feature or with quota files
  - Set limits with `setquota` and `edquota`, and copy them from one user to others
  - Report usage and limits with `quota` and `repquota`
  - Set quotas on XFS with `xfs_quota`
sources:
  - title: "setquota(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/setquota.8.html
  - title: "edquota(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/edquota.8.html
  - title: "repquota(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/repquota.8.html
  - title: "quotaon(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/quotaon.8.html
  - title: "quotacheck(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/quotacheck.8.html
  - title: "xfs_quota(8)"
    url: https://man7.org/linux/man-pages/man8/xfs_quota.8.html
  - title: "Linux kernel: ext4 mount options"
    url: https://docs.kernel.org/admin-guide/ext4.html
resources:
  - title: "ArchWiki: Disk quota"
    url: https://wiki.archlinux.org/title/Disk_quota
    kind: guide
    note: "Both ways of turning quotas on for ext4, with XFS and project quotas."
  - title: "Linux DiskQuota tools"
    url: https://sourceforge.net/projects/linuxquota/
    kind: tool
    note: "Where `quota`, `setquota`, `edquota` and `repquota` come from."
---

## The setup

Boot the virtual machine with a disk, make three filesystems, two ext4 and one XFS, and add two users and a group:

```console runnable
$ vm stop

$ vm boot --disk data:4G

$ printf '%s\n' 'label: gpt' 'size=512MiB' 'size=512MiB' 'size=512MiB' | vm run 'sfdisk -q /dev/vdb'

$ vm run 'mkfs.ext4 -q /dev/vdb1; mkfs.ext4 -q /dev/vdb2; mkfs.xfs -q /dev/vdb3; mkdir -p /srv/data /srv/old /srv/xfs; useradd -m alex; useradd -m sam; groupadd design; usermod -aG design alex; usermod -aG design sam'
```

## What a quota limits

On a machine many people share, one of them filling `/home` stops everyone. A **quota** is a limit the filesystem enforces on how much one user, or one group, may store on it:

| Term | Meaning |
| --- | --- |
| User quota | Counts the files a user owns |
| Group quota | Counts the files whose group is that group, whoever owns them |
| Project quota | Counts the files in a folder tree, whoever owns them (ext4 and XFS) |
| Block limit | How much space, in 1 KiB blocks |
| Inode limit | How many files and folders |
| Soft limit | May be exceeded for a while: the grace period |
| Hard limit | Can't be exceeded; writing past it fails with `Disk quota exceeded` |
| Grace period | How long a user may stay over a soft limit. When it runs out, the soft limit acts as a hard one |

Each user has its own four numbers on each filesystem: block soft and hard, inode soft and hard. 0 means no limit. Root isn't held to limits: a process with the `CAP_SYS_RESOURCE` capability writes past them, so test quotas as the user.

There are two parts to switching quotas on. The filesystem has to **account**, keeping a running total of what each user and group uses. Then it has to **enforce**, refusing writes past the limits. On ext4 there are two ways to get both.

## The ext4 quota feature

The modern way is a filesystem feature. `tune2fs -O quota` adds it to an unmounted filesystem, or `mkfs.ext4 -O quota` makes the filesystem with it:

```console runnable
$ vm run 'tune2fs -O quota /dev/vdb1'
tune2fs 1.47.2 (1-Jan-2025)

$ vm run 'dumpe2fs -h /dev/vdb1 2> /dev/null | grep -i quota'
Filesystem features:      has_journal ext_attr resize_inode dir_index orphan_file filetype extent 64bit flex_bg metadata_csum_seed sparse_super large_file huge_file dir_nlink extra_isize quota metadata_csum
User quota inode:         3
Group quota inode:        4
```

The totals live in inodes 3 and 4, two of the reserved ones, where no user can see or damage them. `tune2fs` counted what's already on the filesystem when it added the feature, and from then on the kernel keeps the totals in step as part of the journal, so they're right even after a crash. `debugfs` can read them straight off the disk; `space` is in bytes, and the 20480 bytes and 2 inodes are the root folder and `lost+found`:

```console runnable
$ vm run 'debugfs -R "lq user" /dev/vdb1'
debugfs 1.47.2 (1-Jan-2025)
   user id      space    quota    limit      inodes    quota    limit
         0      20480        0        0           2        0        0
```

With the feature, every mount accounts. The mount options **`usrquota`** and **`grpquota`** add enforcement, so put them in `/etc/fstab`:

```console runnable
$ vm run 'echo "/dev/vdb1 /srv/data ext4 usrquota,grpquota 0 2" >> /etc/fstab; systemctl daemon-reload; mount /srv/data; quotaon -p /srv/data 2>&1'
quotaon: Cannot stat() mounted device tmpfs: No such file or directory
quotaon: Cannot stat() mounted device tmpfs: No such file or directory
group quota on /srv/data (/dev/vdb1) is on
user quota on /srv/data (/dev/vdb1) is on
project quota on /srv/data (/dev/vdb1) is off
```

**`quotaon -p`** prints the state of all three kinds; this filesystem has no project quota inode, so that one is `off`. The two `Cannot stat()` lines aren't about `/srv/data`. On this release systemd mounts `/tmp` and `/dev/shm`, both `tmpfs`, with `usrquota`, since `tmpfs` can enforce quotas too. The quota tools look at every mount with a quota option and try to find its device, and the device of a `tmpfs` is only the word `tmpfs`. The lines are harmless and every quota command prints them, so from here on a quota command ends with `2> /dev/null` to drop them.

Without the mount options `quotaon -p` would say `off`, and `quotaon /srv/data` turns enforcement on until the next mount; `quotaoff` turns it off. `tune2fs -Q prjquota` adds project quotas as a third inode, and `tune2fs -O ^quota` takes the feature away again.

## The older way: quota files

Before the feature, the totals were kept in two ordinary files at the top of the filesystem, `aquota.user` and `aquota.group`. It's still how most guides and older systems do it, and how quotas work on filesystems without the feature. Mount with the options, then **`quotacheck`** walks the whole filesystem and writes the files:

```console runnable
$ vm run 'mount -o usrquota,grpquota /dev/vdb2 /srv/old; quotacheck -cugm /srv/old 2>&1 | grep -v tmpfs; ls /srv/old'
quotacheck: Your kernel probably supports ext4 quota feature but you are using external quota files. Please switch your filesystem to use ext4 quota feature as external quota files on ext4 are deprecated. You can enable the feature by unmounting the file system and running 'tune2fs -O quota <device>'.
aquota.group
aquota.user
lost+found

$ vm run 'quotaon /srv/old 2> /dev/null; quotaon -p /srv/old 2> /dev/null'
group quota on /srv/old (/dev/vdb2) is on
user quota on /srv/old (/dev/vdb2) is on
project quota on /srv/old (/dev/vdb2) is off
```

| `quotacheck` option | Means |
| --- | --- |
| `-c` | Create new files rather than reading old ones |
| `-u`, `-g` | User and group files |
| `-m` | Don't remount read-only while counting. Faster, and wrong if something writes meanwhile |
| `-a` | Every filesystem in `/etc/fstab` with quota options |

The tool's own warning says why to prefer the feature. The files aren't part of the journal, so after a crash they're out of step until `quotacheck` walks the filesystem again, which on a large disk takes a long time. At boot, systemd runs `systemd-quotacheck.service` and `quotaon.service` for any `/etc/fstab` line with quota options, which is what keeps this way working across reboots.

## Setting limits with setquota

**`setquota`** sets a user's four limits in one line: block soft, block hard, inode soft, inode hard, then the filesystem. Blocks are in KiB unless you add `K`, `M`, `G` or `T`:

```console runnable
$ vm run 'install -d -o learner -g learner /srv/data/learner; setquota -u learner 10M 20M 0 0 /srv/data 2> /dev/null; repquota /srv/data 2> /dev/null'
*** Report for user quotas on device /dev/vdb1
Block grace time: 7days; Inode grace time: 7days
                        Block limits                File limits
User            used    soft    hard  grace    used  soft  hard  grace
----------------------------------------------------------------------
root      --      20       0       0              2     0     0
learner   --       4   10240   20480              1     0     0
```

**`repquota`** reports every user with usage or limits on a filesystem. `10M` became 10240 1 KiB blocks. `learner` uses 4 blocks and 1 inode: the folder just made for them. The two characters after the name are flags, the first for blocks and the second for inodes: `-` is under the soft limit, `+` is over it.

Limits on files rather than space take the last two numbers:

```console runnable
$ vm run 'install -d -o sam -g sam /srv/data/sam; setquota -u sam 0 0 100 120 /srv/data 2> /dev/null; cd /srv/data/sam; for i in $(seq 1 200); do runuser -u sam -- touch f$i 2> /dev/null || { echo "failed at $i"; break; }; done; cd /; rm -r /srv/data/sam'
failed at 120
```

The folder is one of `sam`'s 120 inodes, so the 120th file is the one refused. The last command clears them away again.

## Over the soft limit, then the hard one

Write 15 MiB as `learner`, which is over the soft limit and under the hard one:

```console runnable
$ vm run 'runuser -u learner -- dd if=/dev/zero of=/srv/data/learner/a bs=1M count=15 status=none; repquota /srv/data 2> /dev/null | grep learner'
learner   +-   15364   10240   20480  7days       2     0     0
```

Nothing failed, and nothing told `learner`. The flag is now `+`, and the grace column says how long they have before the soft limit starts refusing writes. Now go past the hard limit:

```console runnable
$ vm run 'runuser -u learner -- dd if=/dev/zero of=/srv/data/learner/b bs=1M count=10 status=none'
dd: IO error: Disk quota exceeded

$ vm run 'runuser -u learner -- quota 2> /dev/null'
Disk quotas for user learner (uid 1000):
     Filesystem  blocks   quota   limit   grace   files   quota   limit   grace
      /dev/vdb1   19460*  10240   20480   7days       3       0       0
```

`EDQUOT`, `Disk quota exceeded`, is a different error from a full disk, so a program can tell them apart. `dd` stopped at 19460 blocks: the folder, the 15 MiB file, and the 4 MiB of this one that fitted whole, since the next 1 MiB block was more than the 1020 left under the hard limit. **`quota`** is the user's own view: their usage and limits on every filesystem, with `*` marking a limit they're over. Run as root, `quota -u NAME` shows anyone's. `-s` in both `quota` and `repquota` prints sizes with units.

Being over the soft limit when the grace period runs out is the same as being at the hard limit: the user has to delete files to get under it again, and then the grace clock resets. `warnquota`, run from a scheduled job, mails users who are over a soft limit; it's configured in `/etc/warnquota.conf`.

```console runnable
$ vm run 'rm /srv/data/learner/a /srv/data/learner/b; repquota /srv/data 2> /dev/null | grep learner'
learner   --       4   10240   20480              1     0     0
```

## Grace periods and copying limits

The grace period is one setting per filesystem and per quota type, in seconds for `setquota -t`:

```console runnable
$ vm run 'setquota -u -t 259200 259200 /srv/data 2> /dev/null; repquota /srv/data 2> /dev/null | sed -n 2p'
Block grace time: 3days; Inode grace time: 3days
```

A changed grace period applies to the next user who goes over; one already counting down keeps the time they were given. `setquota -T` sets a different time left for one user who's already over.

To give many users the same limits, set one up as a model and copy it. `edquota -p` copies the model's limits to every user named after it:

```console runnable
$ vm run 'edquota -p learner alex 2> /dev/null; repquota -v /srv/data 2> /dev/null | grep -E "^(learner|alex) "'
learner   --       4   10240   20480              1     0     0
alex      --       0   10240   20480              0     0     0
```

`-v` makes `repquota` list every user with limits; without it, a user who has stored nothing, like `alex` here, is left out. `setquota -p learner alex /srv/data` does the same copy on one filesystem. A script that makes accounts can run one of them after each `useradd`, so new accounts start with the model's limits.

## edquota: limits in an editor

**`edquota`** opens a user's limits in a text editor, `$EDITOR` or `vi`, and writes them back when you save and quit. It's the traditional way and what most guides show, though `setquota` is easier in a script:

```console
$ sudo edquota -u learner
Disk quotas for user learner (uid 1000):
  Filesystem                   blocks       soft       hard     inodes     soft     hard
  /dev/vdb1                         4      10240      20480          1        0        0
```

You change the `soft` and `hard` numbers and save. The `blocks` and `inodes` columns are current usage, and editing them does nothing. `edquota -g GROUP` edits a group, and `edquota -t` edits the grace periods:

```console
$ sudo edquota -t
Grace period before enforcing soft limits for users:
Time units may be: days, hours, minutes, or seconds
  Filesystem             Block grace period     Inode grace period
  /dev/vdb1                     3days                  3days
```

## Group quotas

A group quota counts files by their **group**, whoever owns them. A shared folder with the set-group-ID bit makes every new file in it belong to the folder's group, so a group quota on it limits the team as a whole:

```console runnable
$ vm run 'install -d -g design -m 2775 /srv/data/shared; setquota -g design 30M 40M 0 0 /srv/data 2> /dev/null; runuser -u alex -- dd if=/dev/zero of=/srv/data/shared/mock.psd bs=1M count=15 status=none; runuser -u sam -- dd if=/dev/zero of=/srv/data/shared/logo.png bs=1M count=30 status=none'
dd: IO error: Disk quota exceeded

$ vm run 'repquota -g /srv/data 2> /dev/null | grep "^design "'
design    +-   39940   30720   40960  7days       3     0     0
```

`sam` has no block limit of their own, and `alex` is under their hard one, yet `sam`'s write failed, because the group was at its hard limit. The 39940 blocks are the folder, `alex`'s 15 MiB, and 24 of `sam`'s 30 MiB, as many whole megabytes as fitted under the hard limit. A file outside the folder would have gone in the user's own group, and not counted here.

## XFS quotas

XFS has quotas built in, with no feature to add and no files. They're turned on by the mount options alone, and **only at mount time**: a remount can't switch them on, so for an XFS root filesystem they go on the kernel command line as `rootflags=uquota`. `usrquota`, `uquota` and `quota` all mean user quotas; `grpquota` or `gquota` group quotas; `prjquota` or `pquota` project quotas.

`setquota` and `repquota` work on XFS too, and XFS has its own tool, **`xfs_quota`**. `-x` allows the commands that change things, and `-c` gives one command to run:

```console runnable
$ vm run 'mount -o usrquota,grpquota /dev/vdb3 /srv/xfs; xfs_quota -x -c "limit bsoft=10m bhard=20m isoft=500 ihard=600 learner" /srv/xfs; xfs_quota -x -c "report -u -h" /srv/xfs'
User quota on /srv/xfs (/dev/vdb3)
                        Blocks
User ID      Used   Soft   Hard Warn/Grace
---------- ---------------------------------
root            0      0      0  00 [------]
learner         0    10M    20M  00 [------]

$ vm run 'xfs_quota -x -c "state -u" /srv/xfs | head -3'
User quota state on /srv/xfs (/dev/vdb3)
  Accounting: ON
  Enforcement: ON
```

| `xfs_quota -x -c` command | What it does |
| --- | --- |
| `limit bsoft=… bhard=… isoft=… ihard=… NAME` | Sets a user's limits; `-g` for a group, `-p` for a project |
| `report -h` | Usage and limits, with units; `-u`, `-g`, `-p` pick the type, `-i` adds inodes |
| `state` | Whether accounting and enforcement are on |
| `timer -b 3d` | The grace period |
| `quota -u NAME` | One user's usage |
| `project -s NAME` | Sets up a project from `/etc/projects` and `/etc/projid` |

**Project quotas** limit a folder tree whoever writes to it, such as one web site's upload folder. A project is a number written into the folder's inode and inherited by everything made under it; `/etc/projects` maps numbers to folders and `/etc/projid` names to numbers. ext4 has them too, with the `project` feature and `tune2fs -Q prjquota`.

```quiz
id: qt-soft
question: "A user has a soft limit of 10G, a hard limit of 12G, and a grace period of 7 days. They store 11G. What happens?"
options:
  - text: "Nothing at first; after 7 days over the soft limit, new writes fail until they're back under 10G"
    correct: true
  - text: "The write that crosses 10G fails"
  - text: "Their files over 10G are deleted after 7 days"
  - text: "They can keep writing up to 12G forever"
explain: "The soft limit can be exceeded for the grace period. When it runs out, it acts like a hard limit."
```

```quiz
id: qt-inode
question: "A user's writes fail with `Disk quota exceeded`, and `quota` shows they use 2 GB of a 50 GB block limit. What's the likeliest cause?"
options:
  - text: "They're at their inode limit: too many files, not too many bytes"
    correct: true
  - text: "The filesystem is full"
  - text: "Their group is over its block limit"
  - text: "The grace period has expired"
explain: "`quota` shows inode usage and limits in the `files` columns. A group at its limit is the other possibility, which `quota -g` would show."
```

```quiz
id: qt-feature
question: "Why is the ext4 `quota` feature better than `aquota.user` files?"
options:
  - text: "The totals are kept in the journal, so they're right after a crash without a `quotacheck`"
    correct: true
  - text: "It allows hard limits, which the files don't"
  - text: "It works without the `quota` tools installed"
  - text: "It allows quotas for groups as well as users"
explain: "The files are ordinary files updated outside the journal. After a crash they're wrong until `quotacheck` walks the whole filesystem."
```

```quiz
id: qt-group
question: "`alex` is in groups `alex` and `design`. They save a file in a folder owned by group `design` with the set-group-ID bit set. Which group quota does it count against?"
options:
  - text: "`design`, the file's group"
    correct: true
  - text: "`alex`, their primary group"
  - text: "Both"
  - text: "Neither; files only count against user quotas"
explain: "Group quotas count each file against its group. The set-group-ID bit makes new files in the folder take its group."
```

```quiz
id: qt-xfs
question: "An XFS filesystem is mounted without quota options. You add `usrquota` to `/etc/fstab` and run `mount -o remount /srv`. Are quotas on?"
options:
  - text: "No: XFS turns quotas on only at mount time, so it needs an unmount and mount"
    correct: true
  - text: "Yes, once `quotaon` is run"
  - text: "Yes, once `quotacheck` is run"
  - text: "Yes; remount reads the new options"
explain: "For the root filesystem, that means `rootflags=uquota` on the kernel command line and a reboot."
```

```quiz
id: qt-root
question: "You set a 1M hard limit for `root` and test it with `dd` as root. The write succeeds. Why?"
options:
  - text: "A process with `CAP_SYS_RESOURCE` isn't held to quota limits"
    correct: true
  - text: "Limits for user 0 are ignored when set"
  - text: "The grace period hasn't started"
  - text: "Root's files count against the group quota only"
explain: "Test quotas as the user they're for, with `runuser -u NAME -- …` or `sudo -u NAME …`."
```

## The commands

| Command | What it does |
| --- | --- |
| `tune2fs -O quota DEVICE`, `mkfs.ext4 -O quota` | Adds the ext4 quota feature, which accounts on every mount |
| `usrquota,grpquota` (mount options) | Enforce user and group limits |
| `quotacheck -cugm MOUNTPOINT` | Counts usage into `aquota.user` and `aquota.group`, the older way |
| `quotaon MOUNTPOINT`, `quotaoff`, `quotaon -p` | Turns enforcement on or off, or prints the state |
| `setquota -u NAME BSOFT BHARD ISOFT IHARD MOUNTPOINT` | Sets a user's limits; `-g` for a group |
| `setquota -t BLOCKGRACE INODEGRACE MOUNTPOINT` | Sets the grace periods, in seconds |
| `edquota -u NAME`, `edquota -g NAME`, `edquota -t` | Edits limits or grace periods in an editor |
| `edquota -p MODEL NAME…` | Copies one user's limits to others |
| `quota`, `quota -u NAME` | A user's usage and limits |
| `repquota MOUNTPOINT`, `repquota -g`, `repquota -a`, `-s` | Everyone's usage and limits, for groups, every filesystem, with units |
| `debugfs -R "lq user" DEVICE` | Reads the ext4 quota totals off the disk |
| `xfs_quota -x -c "limit …" MOUNTPOINT`, `-c "report -h"` | Sets and reports XFS quotas |
| `warnquota` | Mails users who are over a soft limit |

```mistakes
- **Testing a quota as root.** Root isn't held to limits. Use `runuser -u NAME`.
- **Adding `usrquota` to `/etc/fstab` and nothing else.** With quota files, `quotacheck` and `quotaon` still have to run; with the feature, the filesystem still needs `tune2fs -O quota`.
- **Remounting an XFS filesystem to turn quotas on.** XFS reads quota options only at mount.
- **Setting only block limits on a filesystem of small files.** Millions of empty files fill the inode table; set inode limits too.
- **Giving `setquota` mebibytes as bare numbers.** Bare numbers are KiB: `10` is 10 KiB. Write `10M`.
```

## Practice

These tasks use the virtual machine. Each setup boots it fresh and makes a filesystem mounted at `/srv/data`.

```task
id: qt-limit
title: Turn on quotas and set a limit
goal: |
  `/srv/data` is an ext4 filesystem on `/dev/vdb1`, mounted from `/etc/fstab` with no quotas. In the virtual machine:

  - Turn on user and group quotas with the ext4 `quota` feature, enforced every time it's mounted.
  - Give `learner` a block soft limit of 50 MiB and a hard limit of 60 MiB, and an inode soft limit of 1000 and hard limit of 1200.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=512MiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q /dev/vdb1; mkdir -p /srv/data; echo "/dev/vdb1 /srv/data ext4 defaults 0 2" >> /etc/fstab; systemctl daemon-reload; mount /srv/data; install -d -o learner -g learner /srv/data/learner'
hints:
  - 'Unmount first: `tune2fs -O quota` works on an unmounted filesystem.'
  - 'Change `defaults` to `usrquota,grpquota` in `/etc/fstab`, run `systemctl daemon-reload`, and mount it again.'
  - '`setquota -u learner 50M 60M 1000 1200 /srv/data`.'
checks:
  - name: the filesystem has user and group quota inodes
    run: |
      vm run 'dumpe2fs -h /dev/vdb1 2> /dev/null | grep -c "quota inode"'
    expect: "2"
    timeout: 300
  - name: learner has the four limits
    run: |
      vm run 'repquota -u /srv/data' | awk '$1 == "learner" {print $4, $5, $7, $8}'
    expect: 51200 61440 1000 1200
  - name: the limit is enforced after unmounting and mounting again
    run: |
      vm run 'umount /srv/data && mount /srv/data && runuser -u learner -- dd if=/dev/zero of=/srv/data/learner/qtest bs=1M count=70 status=none 2>&1 | grep -o "Disk quota exceeded"; rm -f /srv/data/learner/qtest'
    expect: Disk quota exceeded
solution: |
  vm run 'umount /srv/data; tune2fs -O quota /dev/vdb1; sed -i "s|^/dev/vdb1 /srv/data ext4 defaults|/dev/vdb1 /srv/data ext4 usrquota,grpquota|" /etc/fstab; systemctl daemon-reload; mount /srv/data'
  vm run 'setquota -u learner 50M 60M 1000 1200 /srv/data'
```

```task
id: qt-copy
title: Copy limits and set the grace period
goal: |
  Quotas are on for `/srv/data`, and `learner` has limits. In the virtual machine:

  - Give `alex` and `sam` the same limits as `learner`, by copying them.
  - Set the grace period for user quotas on `/srv/data` to 3 days, for blocks and for inodes.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=512MiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q -O quota /dev/vdb1; mkdir -p /srv/data; echo "/dev/vdb1 /srv/data ext4 usrquota,grpquota 0 2" >> /etc/fstab; systemctl daemon-reload; mount /srv/data; useradd -m alex; useradd -m sam; setquota -u learner 50M 60M 1000 1200 /srv/data'
hints:
  - '`edquota -p learner alex sam` copies the limits.'
  - '`setquota -u -t SECONDS SECONDS /srv/data`; a day is 86400 seconds.'
checks:
  - name: alex and sam have learner's limits
    run: |
      vm run 'repquota -uv /srv/data 2> /dev/null' | awk '$1 == "alex" || $1 == "sam" {print $1, $4, $5, $7, $8}'
    expect: |
      alex 51200 61440 1000 1200
      sam 51200 61440 1000 1200
    timeout: 300
  - name: the grace periods are 3 days
    run: |
      vm run 'repquota -u /srv/data | sed -n 2p'
    expect: "Block grace time: 3days; Inode grace time: 3days"
solution: |
  vm run 'edquota -p learner alex sam'
  vm run 'setquota -u -t 259200 259200 /srv/data'
```

```task
id: qt-over
title: Find who is over their limit
goal: |
  Three users, `alex`, `sam` and `kim`, have quotas on `/srv/data`. One of them is over their block soft limit. In the virtual machine:

  - Write that user's name alone to `/home/learner/over.txt` in the node.
  - Raise that user's block limits to a soft limit of 100 MiB and a hard limit of 120 MiB, with no inode limits.
setup: |
  vm stop
  vm boot --disk data:4G
  printf '%s\n' 'label: gpt' 'size=512MiB' | vm run 'sfdisk -q /dev/vdb'
  vm run 'mkfs.ext4 -q -O quota /dev/vdb1; mkdir -p /srv/data; echo "/dev/vdb1 /srv/data ext4 usrquota,grpquota 0 2" >> /etc/fstab; systemctl daemon-reload; mount /srv/data; for u in alex sam kim; do useradd -m $u; install -d -o $u -g $u /srv/data/$u; setquota -u $u 10M 20M 0 0 /srv/data; done; runuser -u sam -- dd if=/dev/zero of=/srv/data/sam/video bs=1M count=15 status=none; runuser -u alex -- dd if=/dev/zero of=/srv/data/alex/notes bs=1M count=5 status=none'
  rm -f /home/learner/over.txt
hints:
  - '`repquota /srv/data`: a `+` in the first flag means over the block soft limit.'
  - '`setquota -u NAME 100M 120M 0 0 /srv/data`.'
checks:
  - name: over.txt names the user over their soft limit
    run: cat /home/learner/over.txt
    expect: sam
    timeout: 300
  - name: that user is under their new limits
    run: |
      vm run 'repquota -u /srv/data' | awk '$1 == "sam" {print $2, $4, $5}'
    expect: "-- 102400 122880"
solution: |
  vm run 'repquota -u /srv/data' | awk '$2 ~ /^\+/ {print $1}' > /home/learner/over.txt
  vm run 'setquota -u sam 100M 120M 0 0 /srv/data'
```
