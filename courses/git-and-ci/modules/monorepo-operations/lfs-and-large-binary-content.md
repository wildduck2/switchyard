---
id: lfs-and-large-binary-content
title: "Git LFS and large binary content"
summary: "Git LFS leaves a hundred and thirty bytes of text in your history and keeps the real file somewhere else. This lesson tracks two large files, reads the pointer the commit actually stores, follows the bytes into a transfer agent that copies them to a folder on this machine, clones the result, watches a fresh clone arrive holding nothing but pointers, and then loses an object on purpose to see what `git lfs fsck` says about a history whose contents are gone."
minutes: 90
objectives:
  - "Install LFS into one repository with `git lfs install --local`"
  - "Track a pattern with `git lfs track` and read the `.gitattributes` line it writes"
  - "Read the pointer a commit stores with `git cat-file -p` and `git cat-file -s`"
  - "Find the real bytes under `.git/lfs/objects`"
  - "Wire a custom transfer agent with `lfs.standalonetransferagent`"
  - "Upload and download objects with `git push`, `git lfs fetch` and `git lfs checkout`"
  - "Tell a fetch from a checkout by what each one changes"
  - "Read `git lfs fsck` on a repository whose objects are missing"
sources:
  - title: "git-lfs(1) and the Git LFS command reference"
    url: https://github.com/git-lfs/git-lfs/tree/main/docs/man
  - title: "Git LFS pointer file specification"
    url: https://github.com/git-lfs/git-lfs/blob/main/docs/spec.md
  - title: "Git LFS custom transfer agents"
    url: https://github.com/git-lfs/git-lfs/blob/main/docs/custom-transfers.md
resources:
  - title: "gitattributes(5), filter drivers"
    url: https://git-scm.com/docs/gitattributes#_filter
    kind: reference
    note: "The clean and smudge mechanism LFS installs itself into."
  - title: "git-lfs-migrate(1)"
    url: https://github.com/git-lfs/git-lfs/blob/main/docs/man/git-lfs-migrate.adoc
    kind: reference
    note: "For moving files into or out of LFS after the fact."
---

## A hundred and thirty bytes instead of a hundred kilobytes

Git stores every version of every file forever. That is the whole point of it, and it is also why a repository that collects photographs, recordings, design files or compiled artefacts grows in a way nobody can undo later: a clone pays for the full history of every binary that was ever committed, even the versions replaced an hour afterwards.

Git LFS answers that by committing a stand-in. The file Git records is a three-line text file called a pointer; the real bytes go somewhere else, and the clone fetches only the versions it actually checks out.

The lab has two large files waiting to be committed, an empty bare repository to push to, an empty folder called `store`, and a small program in `policy`.

```console runnable
$ ls
backup
book
policy
store
yard.git

$ ls store backup
backup:

store:

$ cd book && git log --oneline
f148540 book: the opening page

$ git status --short
?? photo.bin
?? plan.bin

$ ls -l photo.bin plan.bin
-rw-r--r-- 1 learner learner 99000 Oct 20 15:48 photo.bin
-rw-r--r-- 1 learner learner 33000 Oct 20 15:48 plan.bin

$ head -2 photo.bin
row 00001 of the yard photograph
row 00002 of the yard photograph
```

Ninety-nine kilobytes and thirty-three kilobytes. They are called `.bin` because that is the sort of file this is usually about, but they are text generated line by line, so that the checksums in this lesson are the same ones you will see. LFS does not care either way; it never looks inside a file.

## Installing LFS into one repository

`git lfs install` is the command that teaches a repository to use LFS at all. Without `--local` it edits your global configuration and affects everything you clone from now on; with `--local` it writes into `.git/config` of this repository and nothing else.

```console runnable
$ git lfs version
git-lfs/3.7.1 (GitHub; linux arm64; go 1.25.0)

$ git lfs install --local
Updated Git hooks.
Git LFS initialized.

$ git lfs track "*.bin"
Tracking "*.bin"

$ cat .gitattributes
*.bin filter=lfs diff=lfs merge=lfs -text

$ git check-attr filter diff merge -- photo.bin
photo.bin: filter: lfs
photo.bin: diff: lfs
photo.bin: merge: lfs

$ git lfs track
Listing tracked patterns
    *.bin (.gitattributes)
Listing excluded patterns
```

Three things happened there.

`git lfs install --local` printed `Updated Git hooks.` and `Git LFS initialized.` The hooks are the first half: LFS writes a `pre-push` hook, which is what uploads objects when you push. The second half is a set of filter settings in `.git/config`, which you will see in a moment.

`git lfs track "*.bin"` wrote one line into `.gitattributes`:

- `filter=lfs` is the important one. A filter attribute names a pair of commands — a *clean* filter run on the way into the repository, a *smudge* filter run on the way out. Both are `git lfs filter-process` here, which is why the committed blob is a pointer and the working-tree file is not.
- `diff=lfs` makes `git diff` show something useful about a file nobody can read as text.
- `merge=lfs` does the same for conflicts.
- `-text` turns off end-of-line conversion. It is a leading hyphen, so it is the unset form: do not treat this as text, do not touch the bytes. The attribute machinery is the subject of [[attributes-and-portability]]; LFS is a heavy user of it rather than a special case in Git.

The quotes around `"*.bin"` matter. Without them the shell expands the pattern to the files in the current directory and you end up tracking `photo.bin` and `plan.bin` by name, which works today and not tomorrow.

`git check-attr` asks the attribute machinery what it thinks, which is the honest way to confirm a pattern matched: `.gitattributes` can be wrong in ways that are hard to see, and `git lfs track` with no arguments lists the patterns it knows about rather than the ones that are in force.

## What the commit actually stores

```console runnable
$ git add .gitattributes photo.bin plan.bin

$ git status --short
A  .gitattributes
A  photo.bin
A  plan.bin

$ git commit -q -m "book: the photograph and the plan" && git log --oneline -1
bbb4343 book: the photograph and the plan

$ git cat-file -p HEAD:photo.bin
version https://git-lfs.github.com/spec/v1
oid sha256:33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7
size 99000

$ git cat-file -s HEAD:photo.bin
130

$ git ls-files -s photo.bin
100644 e1534d6f4dae4436fbfa7793191f0036b308a32a 0	photo.bin
```

`git cat-file -p HEAD:photo.bin` prints the blob that the commit points at, and the blob is not a photograph. It is three lines:

- `version https://git-lfs.github.com/spec/v1` identifies the pointer format. It is a URL because the specification lives there; nothing fetches it.
- `oid sha256:33051e8b…` is the content address of the real bytes. LFS hashes with SHA-256 regardless of what Git itself is hashing with, and this is the name the object has everywhere — in your `.git/lfs/objects`, on a server, in the folder store this lab uses.
- `size 99000` is the real length, which lets tools report what a checkout will cost before fetching anything.

`git cat-file -s` confirms the size of the blob Git stored: a hundred and thirty bytes. Every future version of this file will cost another hundred and thirty bytes of history, no matter how large the file gets.

`git ls-files -s` shows the index entry, and it is an ordinary one: mode `100644`, a blob name, stage zero. Nothing in the index says `lfs`. The pointer is a normal file as far as Git is concerned, and that is what makes the scheme work — every command that walks history, packs objects or computes a diff is handling three lines of ASCII.

## Where the bytes went

```console runnable
$ git lfs ls-files --long
33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7 * photo.bin
6b21a74eb3f2347ea34826531b142d7ce92e5e79f9d92503d9ac2e16a1dd4c1d * plan.bin

$ git lfs ls-files --size
33051e8b48 * photo.bin (99 KB)
6b21a74eb3 * plan.bin (33 KB)

$ find .git/lfs/objects -type f
.git/lfs/objects/6b/21/6b21a74eb3f2347ea34826531b142d7ce92e5e79f9d92503d9ac2e16a1dd4c1d
.git/lfs/objects/33/05/33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7

$ du -sh .git/lfs/objects
156K	.git/lfs/objects

$ cmp .git/lfs/objects/33/05/33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7 photo.bin && echo same bytes
same bytes
```

`git lfs ls-files` is the list of files in the current checkout that are LFS pointers. The long form prints the full oid; the `*` between the oid and the name means the object is present locally. A `-` there means Git has the pointer and not the content, which is the state a fresh clone starts in.

The bytes are under `.git/lfs/objects`, in a two-level fan-out by the first four characters of the oid — the same shape as the loose object directories in [[git-internals]], for the same reason: a flat directory of fifty thousand files is slow on most filesystems.

`cmp` proves the point: the file under `.git/lfs/objects` is byte-for-byte the working-tree file. LFS did not compress it, encrypt it or chunk it. It copied it and named the copy after its hash.

This is also the first thing to understand about disk usage. A repository with LFS content holds the working-tree copy *and* the object copy, so a checked-out large file costs twice its size locally. `git lfs prune` deletes object copies that are not needed by any recent commit, and is the subject of the maintenance end of this story.

## The thing at the other end

An LFS object has to go somewhere when you push. Normally that somewhere is an LFS server speaking an HTTP API, which is what GitHub, GitLab and Bitbucket provide. There is no server in this lab and no network to reach one over, so the lab uses the escape hatch LFS provides for exactly this: a *custom transfer agent*, a program that LFS starts and talks to over a pipe.

The agent in `policy/yard-lfs-store` is forty lines of Python.

```console runnable
$ sed -n "/^store = /,$ p" ../policy/yard-lfs-store
store = sys.argv[1]
spool = None


def answer(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    message = json.loads(line)
    event = message.get("event")
    if event == "init":
        os.makedirs(store, exist_ok=True)
        spool = tempfile.mkdtemp(prefix="yard-lfs-")
        answer({})
    elif event == "upload":
        shutil.copyfile(message["path"], os.path.join(store, message["oid"]))
        answer({"event": "complete", "oid": message["oid"]})
    elif event == "download":
        source = os.path.join(store, message["oid"])
        if not os.path.exists(source):
            answer({"event": "complete", "oid": message["oid"],
                    "error": {"code": 2, "message": "not in the yard store"}})
            continue
        target = os.path.join(spool, message["oid"])
        shutil.copyfile(source, target)
        answer({"event": "complete", "oid": message["oid"], "path": target})
    elif event == "terminate":
        break
```

The protocol is four messages, one JSON object per line on standard input, each answered with one JSON object on standard output:

- `init` arrives once, and says whether this run is uploading or downloading. An empty object `{}` means ready; an object with an `error` key means give up.
- `upload` carries an `oid` and a `path` to a file LFS has prepared. The agent is expected to store those bytes under that oid and answer with a `complete` event.
- `download` carries an `oid` and expects the reverse: the agent produces a file somewhere and names it in `path`, and LFS moves it into `.git/lfs/objects` after checking its hash.
- `terminate` means stop.

An error for one object is reported in that object's `complete` event — `{"error": {"code": 2, "message": "not in the yard store"}}` — rather than by exiting, so one missing object does not abandon the rest of the transfer. You will see that message later in this lesson.

A real agent for a folder on a shared drive would look very much like this. The published ones add progress events, concurrency and retries; none of that changes the shape.

## Wiring it up

```console runnable
$ git remote add origin /home/learner/lab/monorepo-operations/lfs/yard.git

$ git config set lfs.standalonetransferagent yard

$ git config set lfs.customtransfer.yard.path /home/learner/lab/monorepo-operations/lfs/policy/yard-lfs-store

$ git config set lfs.customtransfer.yard.args /home/learner/lab/monorepo-operations/lfs/store

$ git config list --local --name-only | grep lfs
lfs.repositoryformatversion
lfs.standalonetransferagent
filter.lfs.clean
filter.lfs.smudge
filter.lfs.process
filter.lfs.required
lfs.customtransfer.yard.path
lfs.customtransfer.yard.args
```

Three settings and a remote:

- `lfs.standalonetransferagent` names the agent to use and, more importantly, tells LFS not to contact a server at all. Without it LFS would first ask an API endpoint where to put each object, which is the part that needs a network.
- `lfs.customtransfer.yard.path` is the program to run. `yard` is just a name; it matches the one in the setting above.
- `lfs.customtransfer.yard.args` is appended to the command line, and that is how this agent learns which folder to use.

`git config list --local --name-only` shows what LFS wrote for itself next to what we wrote. `filter.lfs.clean`, `filter.lfs.smudge` and `filter.lfs.process` are the filter commands the attribute refers to; `filter.lfs.required` makes a failing filter an error rather than a silent pass-through, which is the difference between noticing that LFS is not installed and committing a hundred megabytes by accident.

## Pushing

```console runnable
$ git push -u origin main
To /home/learner/lab/monorepo-operations/lfs/yard.git
 * [new branch]      main -> main
branch 'main' set up to track 'origin/main'.

$ ls -l ../store
total 136
-rw-r--r-- 1 learner learner 99000 Oct 20 15:48 33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7
-rw-r--r-- 1 learner learner 33000 Oct 20 15:48 6b21a74eb3f2347ea34826531b142d7ce92e5e79f9d92503d9ac2e16a1dd4c1d

$ git -C ../yard.git cat-file -p main:photo.bin
version https://git-lfs.github.com/spec/v1
oid sha256:33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7
size 99000

$ du -sh ../yard.git ../store
188K	../yard.git
140K	../store
```

`Uploading LFS objects: 100% (2/2)` comes from the `pre-push` hook, before any Git object moves. The order matters: objects first, then the commits that refer to them, so a reader who can see the branch can always fetch its contents.

The store now holds two files, named by oid, with no extension and no directory structure. That is the whole format.

And the bare repository holds — the pointer. `git cat-file -p main:photo.bin` in `yard.git` prints the same three lines. The push transferred a hundred and thirty-two kilobytes to the store and a few hundred bytes to the repository, which is why `yard.git` is smaller than the two files it nominally contains.

This is the fact to carry away about backups: a backup of `yard.git` — a clone, a bundle of the kind [[bundles-and-backups]] covers, a tarball of the directory — contains the complete history and none of the content. The store is a second thing to back up, with its own schedule and its own verification. A great many teams have discovered this the hard way.

## What a fresh clone gets

```console runnable
$ cd .. && git clone /home/learner/lab/monorepo-operations/lfs/yard.git mine
Cloning into 'mine'...
done.

$ cd mine && ls -l photo.bin
-rw-r--r-- 1 learner learner 130 Oct 20 15:48 photo.bin

$ cat photo.bin
version https://git-lfs.github.com/spec/v1
oid sha256:33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7
size 99000

$ git config get --local filter.lfs.smudge || echo "no lfs filters in this clone yet"
no lfs filters in this clone yet
```

A hundred and thirty bytes, and `cat` shows the pointer in the working tree rather than in the object store. The clone is not broken; it simply has no idea that LFS is involved. `git config get --local filter.lfs.smudge` finds nothing, because the filter settings live in `.git/config`, and `.git/config` is not cloned.

This is the single most common confusion about LFS, and it is worth stating plainly: a clone of an LFS repository on a machine where LFS is not installed gives you text files full of oids. Nothing warns you. If a build reads one of those files it will fail in a way that has nothing to do with LFS in the error message.

The fix is to install LFS — globally with `git lfs install`, which is what you would normally do once per machine, or locally as here — and then fetch the content.

## Fetch and checkout are two different things

```console runnable
$ git lfs install --local
Updated Git hooks.
Git LFS initialized.

$ git config set lfs.standalonetransferagent yard

$ git config set lfs.customtransfer.yard.path /home/learner/lab/monorepo-operations/lfs/policy/yard-lfs-store

$ git config set lfs.customtransfer.yard.args /home/learner/lab/monorepo-operations/lfs/store

$ git lfs fetch
Fetching reference refs/heads/main

$ find .git/lfs/objects -type f
.git/lfs/objects/6b/21/6b21a74eb3f2347ea34826531b142d7ce92e5e79f9d92503d9ac2e16a1dd4c1d
.git/lfs/objects/33/05/33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7

$ ls -l photo.bin
-rw-r--r-- 1 learner learner 130 Oct 20 15:48 photo.bin
```

`git lfs fetch` downloaded both objects: they are under `.git/lfs/objects` now, in the same fan-out as before. And `photo.bin` in the working tree is still a hundred and thirty bytes.

That is not a bug. `git lfs fetch` fills the local object store, exactly as `git fetch` fills the local object database without touching your files. Replacing the working-tree pointers with their contents is a separate step:

```console runnable
$ git lfs checkout
Checking out LFS objects: 100% (2/2), 132 KB | 0 B/s, done.

$ ls -l photo.bin plan.bin
-rw-r--r-- 1 learner learner 99000 Oct 20 15:48 photo.bin
-rw-r--r-- 1 learner learner 33000 Oct 20 15:48 plan.bin

$ head -2 photo.bin
row 00001 of the yard photograph
row 00002 of the yard photograph

$ git lfs fsck
Git LFS fsck OK

$ git status --short
```

`git lfs checkout` ran the smudge side: it read each pointer in the working tree, found the object locally, and wrote the real bytes over it. `git status --short` is empty afterwards, because as far as Git is concerned nothing changed — the pointer and the content are the same entry in the index, and the filter is what converts between them.

`git lfs pull` is the two steps together, and is what you will normally type. It is worth knowing them separately because they fail separately: a `pull` that reports a transfer error has failed at the fetch, and your working tree still holds pointers.

`git lfs fsck` checks that every object a pointer refers to is present locally and hashes to the oid it claims. `Git LFS fsck OK` is what a complete checkout looks like.

## Losing an object

Now the interesting case. The store is the only copy of the content outside this machine's clones — so what does a repository look like when the store loses one?

```console runnable
$ cd .. && mv store/33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7 backup/

$ ls store backup
backup:
33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7

store:
6b21a74eb3f2347ea34826531b142d7ce92e5e79f9d92503d9ac2e16a1dd4c1d

$ git clone -q /home/learner/lab/monorepo-operations/lfs/yard.git spare && cd spare

$ git lfs install --local
Updated Git hooks.
Git LFS initialized.

$ git config set lfs.standalonetransferagent yard

$ git config set lfs.customtransfer.yard.path /home/learner/lab/monorepo-operations/lfs/policy/yard-lfs-store

$ git config set lfs.customtransfer.yard.args /home/learner/lab/monorepo-operations/lfs/store

$ git lfs pull
error transferring "33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7": [2] not in the yard store
Failed to fetch some objects from 'file:///home/learner/lab/monorepo-operations/lfs/yard.git'

$ ls -l photo.bin plan.bin
-rw-r--r-- 1 learner learner   130 Oct 20 15:48 photo.bin
-rw-r--r-- 1 learner learner 33000 Oct 20 15:48 plan.bin

$ git lfs fsck
objects: openError: photo.bin (33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7) could not be checked: no such file or directory
objects: repair: moving corrupt objects to /home/learner/lab/monorepo-operations/lfs/spare/.git/lfs/bad

$ git lfs fsck --pointers
Git LFS fsck OK
```

Three things to read here.

`git lfs pull` printed `error transferring … [2] not in the yard store` — that is our agent's own message and code, arriving through LFS unchanged — followed by `Failed to fetch some objects`, and exited with status 2. The other object arrived: `plan.bin` is thirty-three kilobytes and `photo.bin` is still a pointer. A partial failure leaves a partially filled working tree.

`git lfs fsck` reports `openError: photo.bin (33051e8b…) could not be checked: no such file or directory` and then `repair: moving corrupt objects to …/.git/lfs/bad`. The wording is confusing the first time: nothing was corrupt and nothing was moved, because there was nothing there. `fsck` checks each pointer against the object it names, and it cannot tell "never downloaded" from "downloaded and damaged" by looking at the pointer alone.

`git lfs fsck --pointers` says `Git LFS fsck OK`, and that is the useful distinction. The pointer side of the repository is perfect. Every commit, every tree, every pointer blob is intact; `git fsck` on this repository would have nothing to say either. The history is fine and the content is gone, and only the object check can tell you so.

Put the object back and the repository heals itself:

```console runnable
$ mv ../backup/33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7 ../store/

$ git lfs pull

$ ls -l photo.bin
-rw-r--r-- 1 learner learner 99000 Oct 20 15:48 photo.bin

$ git lfs fsck
Git LFS fsck OK
```

No clone had to be redone, no history had to be rewritten. The content is addressed by hash, so restoring it from any copy anywhere — a backup, a colleague's `.git/lfs/objects`, the store's own snapshot — is a file copy.

## Reading the state of an LFS repository

```console runnable
$ git lfs env | head -12
git-lfs/3.7.1 (GitHub; linux arm64; go 1.25.0)
git version 2.53.0

Endpoint=file:///home/learner/lab/monorepo-operations/lfs/yard.git (auth=none)
LocalWorkingDir=/home/learner/lab/monorepo-operations/lfs/spare
LocalGitDir=/home/learner/lab/monorepo-operations/lfs/spare/.git
LocalGitStorageDir=/home/learner/lab/monorepo-operations/lfs/spare/.git
LocalMediaDir=/home/learner/lab/monorepo-operations/lfs/spare/.git/lfs/objects
LocalReferenceDirs=
TempDir=/home/learner/lab/monorepo-operations/lfs/spare/.git/lfs/tmp
ConcurrentTransfers=8
TusTransfers=false

$ git lfs status
On branch main
Objects to be pushed to origin/main:


Objects to be committed:


Objects not staged for commit:



$ git lfs prune --dry-run --verbose
2 local objects, 2 retained, done.

$ git lfs migrate info --everything
Sorting commits: ..., done.
Examining commits: 100% (2/2), done.
*.md           	90 B  	2/2 files	100%
*.gitattributes	42 B  	1/1 file 	100%

LFS Objects    	132 KB	2/2 files	100%
```

`git lfs env` is the first thing to run when something is wrong. `Endpoint` is the server LFS would talk to if it were talking to one — derived from the remote URL, and here a `file://` URL with `auth=none`, which the standalone agent means we never use. `LocalMediaDir` is where objects live. `ConcurrentTransfers` is how many the client will run at once.

`git lfs status` is `git status` for pointers: objects waiting to be pushed, objects staged, objects modified. All three are empty on a clean tree.

`git lfs prune --dry-run --verbose` reports `2 local objects, 2 retained`. Retention is by reachability and recency — the default keeps anything referenced by the current checkout, plus anything referenced by commits within `lfs.fetchrecentcommitsdays` of a recent branch tip. Pruning deletes local copies only; it never touches the server.

`git lfs migrate info --everything` walks the history and reports what is in it by extension: here, ninety bytes of Markdown, forty-two bytes of `.gitattributes`, and a hundred and thirty-two kilobytes of LFS objects. On a repository you are considering converting, this is the survey that tells you what moving to LFS would save — and `git lfs migrate import` is the command that rewrites the history to do it, with all the consequences for existing clones that [[migration-and-history-repair]] goes into.

```console runnable
$ cd /home/learner/lab/monorepo-operations/lfs && ls
backup
book
mine
policy
spare
store
yard.git

$ ls store
33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7
6b21a74eb3f2347ea34826531b142d7ce92e5e79f9d92503d9ac2e16a1dd4c1d

$ du -sh book/.git/lfs/objects store
156K	book/.git/lfs/objects
140K	store
```

Two copies of the content in `book`, one in each clone that has checked it out, and one in the store. That multiplication is the cost of LFS, and it is a good trade only when the history would otherwise carry every version forever.

## When not to use it

LFS is a commitment. Every clone needs a client, every build machine needs credentials for the object server, and converting a repository to or from it rewrites history. Before reaching for it:

- A file that is large and changes rarely, such as a single reference dataset, may be cheaper left in Git than it is to operate.
- A file that is generated, such as a compiled binary or a minified bundle, should not be in the repository at all; the answer is a build artefact store, not LFS.
- A file that is large and changes constantly, such as a database dump, costs the same in LFS as in Git on the server, and more in operational complexity. The saving is on the *clone* side, not the storage side.

The case LFS is actually good at is the one in this lab: files that are big, opaque to diff, needed in a checkout, and worth keeping every version of.

## Practice

```task
id: lfs-track-and-commit-a-pointer
title: Put two large files behind pointers
goal: |
  Work in `~/lab/monorepo-operations/lfs-track`, whose `book` repository has one ordinary commit and two untracked large files.

  Install LFS into that repository alone, track every `.bin` file, and commit `.gitattributes`, `photo.bin` and `plan.bin` together, so that what the commit stores is a pointer.
hints:
  - 'Installing LFS globally would change every repository on the machine; there is a flag for doing it in one.'
  - 'Quote the pattern, or the shell will expand it to the two files that happen to exist today.'
  - '`.gitattributes` has to be in the same commit, or a later clone will not know the files are special.'
checks:
  - name: The attribute is in force for the file
    run: "cd /home/learner/lab/monorepo-operations/lfs-track/book && git check-attr filter -- photo.bin"
    expect: "photo.bin: filter: lfs"
  - name: The commit stores a pointer
    run: "cd /home/learner/lab/monorepo-operations/lfs-track/book && git cat-file -p HEAD:photo.bin | head -1"
    expect: "version https://git-lfs.github.com/spec/v1"
  - name: And the blob is tiny
    run: "cd /home/learner/lab/monorepo-operations/lfs-track/book && git cat-file -s HEAD:photo.bin"
    expect: "130"
  - name: The photograph has the oid its bytes deserve
    run: "cd /home/learner/lab/monorepo-operations/lfs-track/book && git lfs ls-files --long | grep -c '^33051e8b4855d3e9'"
    expect: "1"
setup: |
  LFS_DIR=/home/learner/lab/monorepo-operations/lfs-track
  @include shared/lfs-start.sh
solution: |
  cd ~/lab/monorepo-operations/lfs-track/book
  git lfs install --local
  git lfs track "*.bin"
  git add .gitattributes photo.bin plan.bin
  git commit -q -m "book: the photograph and the plan"
  git lfs ls-files --long
```

```task
id: lfs-push-to-the-folder-store
title: Send the objects to the store
goal: |
  Work in `~/lab/monorepo-operations/lfs-push`. The `book` repository already tracks and has committed the two large files; the bare repository `yard.git` and the folder `store` are both empty.

  Add `yard.git` as `origin`, wire up the transfer agent in `policy/yard-lfs-store` under the name `yard` so that it keeps its objects in `store`, and push `main`.
hints:
  - 'Three settings: which agent, where the program is, and what argument it takes. Use full paths.'
  - 'The agent needs to be the only thing LFS talks to, or it will look for a server first.'
  - 'An ordinary `git push` is what uploads the objects; the hook LFS installed does it for you.'
checks:
  - name: The remote is there
    run: "cd /home/learner/lab/monorepo-operations/lfs-push/book && git config get remote.origin.url"
    expect: "/home/learner/lab/monorepo-operations/lfs-push/yard.git"
  - name: The agent is the only transport
    run: "cd /home/learner/lab/monorepo-operations/lfs-push/book && git config get lfs.standalonetransferagent"
    expect: "yard"
  - name: The photograph is in the store under its oid
    run: "cd /home/learner/lab/monorepo-operations/lfs-push && test -f store/33051e8b4855d3e9588c3f1241a4f90d275a4422b32ccb099ae6caff4fb230b7 && echo stored"
    expect: "stored"
  - name: The bare repository got the pointer, not the bytes
    run: "git -C /home/learner/lab/monorepo-operations/lfs-push/yard.git cat-file -s main:photo.bin"
    expect: "130"
setup: |
  LFS_DIR=/home/learner/lab/monorepo-operations/lfs-push
  LFS_STAGE=committed
  @include shared/lfs-start.sh
solution: |
  cd ~/lab/monorepo-operations/lfs-push/book
  git remote add origin /home/learner/lab/monorepo-operations/lfs-push/yard.git
  git config set lfs.standalonetransferagent yard
  git config set lfs.customtransfer.yard.path /home/learner/lab/monorepo-operations/lfs-push/policy/yard-lfs-store
  git config set lfs.customtransfer.yard.args /home/learner/lab/monorepo-operations/lfs-push/store
  git push -u origin main
  ls -l ../store
```

```task
id: lfs-clone-and-fill-it-in
title: Clone it and get the content
goal: |
  Work in `~/lab/monorepo-operations/lfs-clone`, where `yard.git` has already been pushed to and `store` holds both objects.

  Clone `yard.git` into a directory called `mine`, then do whatever that clone needs so it ends up holding the real `photo.bin` and `plan.bin` rather than their pointers.
hints:
  - 'A fresh clone knows nothing about LFS: no filters, no agent, no objects.'
  - 'The three settings from the push are per-repository, so the clone needs its own copy of them.'
  - 'One command does the fetch and the checkout together; two commands do them separately.'
checks:
  - name: The photograph is the real thing
    run: "cd /home/learner/lab/monorepo-operations/lfs-clone/mine && wc -c < photo.bin"
    expect: "99000"
  - name: Its first line reads
    run: "cd /home/learner/lab/monorepo-operations/lfs-clone/mine && head -1 photo.bin"
    expect: "row 00001 of the yard photograph"
  - name: Both objects are in the local store
    run: "cd /home/learner/lab/monorepo-operations/lfs-clone/mine && find .git/lfs/objects -type f | wc -l"
    expect: "2"
  - name: And the checkout is complete
    run: "cd /home/learner/lab/monorepo-operations/lfs-clone/mine && git lfs fsck"
    expect: "Git LFS fsck OK"
setup: |
  LFS_DIR=/home/learner/lab/monorepo-operations/lfs-clone
  LFS_STAGE=pushed
  @include shared/lfs-start.sh
solution: |
  cd ~/lab/monorepo-operations/lfs-clone
  git clone yard.git mine
  cd mine
  git lfs install --local
  git config set lfs.standalonetransferagent yard
  git config set lfs.customtransfer.yard.path /home/learner/lab/monorepo-operations/lfs-clone/policy/yard-lfs-store
  git config set lfs.customtransfer.yard.args /home/learner/lab/monorepo-operations/lfs-clone/store
  git lfs pull
  git lfs fsck
```

```task
id: lfs-restore-a-lost-object
title: Restore an object the store lost
goal: |
  Work in `~/lab/monorepo-operations/lfs-hole`. The history in `yard.git` is complete, but `store` has lost one of its two objects. A copy of it is in `backup`.

  Clone `yard.git` into a directory called `rescue`, put the missing object back where it belongs, and finish with a clone that holds both files and passes `git lfs fsck`.
hints:
  - 'Clone and wire up the agent first; the failing pull tells you which oid is missing.'
  - 'The file in `backup` is named after its oid, and so is the file the store wants.'
  - '`git lfs fsck` without `--pointers` is the one that checks the content.'
checks:
  - name: The store has both objects again
    run: "cd /home/learner/lab/monorepo-operations/lfs-hole && ls store | wc -l"
    expect: "2"
  - name: The rescue clone has both of them locally
    run: "cd /home/learner/lab/monorepo-operations/lfs-hole/rescue && git lfs ls-files | grep -c ' [*] '"
    expect: "2"
  - name: The photograph is the real thing
    run: "cd /home/learner/lab/monorepo-operations/lfs-hole/rescue && wc -c < photo.bin"
    expect: "99000"
  - name: And the content check passes
    run: "cd /home/learner/lab/monorepo-operations/lfs-hole/rescue && git lfs fsck"
    expect: "Git LFS fsck OK"
setup: |
  LFS_DIR=/home/learner/lab/monorepo-operations/lfs-hole
  LFS_STAGE=holed
  @include shared/lfs-start.sh
solution: |
  cd ~/lab/monorepo-operations/lfs-hole
  git clone -q yard.git rescue
  cd rescue
  git lfs install --local
  git config set lfs.standalonetransferagent yard
  git config set lfs.customtransfer.yard.path /home/learner/lab/monorepo-operations/lfs-hole/policy/yard-lfs-store
  git config set lfs.customtransfer.yard.args /home/learner/lab/monorepo-operations/lfs-hole/store
  git lfs ls-files
  mv ../backup/* ../store/
  git lfs pull
  git lfs ls-files
  git lfs fsck
```

## Check yourself

```quiz
id: lfs-what-is-committed
question: "A colleague asks why the repository is only a few megabytes when it contains four hundred megabytes of photographs. What is in the commits?"
options:
  - id: a
    text: "A three-line pointer per file, naming the oid and size of the real bytes"
    correct: true
  - id: b
    text: "The photographs, compressed by LFS before they are stored"
  - id: c
    text: "A symbolic link into the LFS object store"
  - id: d
    text: "Nothing; the files are listed in `.gitattributes` and fetched on demand"
explanation: |
  The pointer is an ordinary blob holding ordinary text, which is why every Git command that walks history stays cheap: packing, diffing and cloning all deal with a hundred and thirty bytes per version. The real bytes are addressed by the `oid sha256:` line and live wherever the client was told to put them.
```

```quiz
id: lfs-fresh-clone-pointers
question: "You clone an LFS repository onto a new build machine and the build fails reading a `.bin` file that turns out to contain the text `version https://git-lfs.github.com/spec/v1`. What happened?"
options:
  - id: a
    text: "LFS is not installed in that clone, so the smudge filter never ran and the pointers were written out as-is"
    correct: true
  - id: b
    text: "The clone was interrupted and the files are truncated"
  - id: c
    text: "The repository was pushed without running `git lfs push` first"
  - id: d
    text: "`.gitattributes` is missing from the commit that was checked out"
explanation: |
  The filter settings live in `.git/config`, and `.git/config` is not cloned — so a machine where `git lfs install` has never run checks out pointers and says nothing about it. Option d describes a real failure too, but it produces the same text for a different reason, which is why `git lfs env` and `git config get filter.lfs.smudge` are the first two things to check.
```

```quiz
id: lfs-fetch-versus-checkout
question: "`git lfs fetch` finished without an error, and `photo.bin` in your working tree is still a hundred and thirty bytes. What is the state?"
options:
  - id: a
    text: "The objects are in `.git/lfs/objects`; nothing has written them over the working-tree pointers yet"
    correct: true
  - id: b
    text: "The fetch silently failed and the objects are not there"
  - id: c
    text: "The file is excluded by an `lfs.fetchexclude` pattern"
  - id: d
    text: "The working tree is correct; a hundred and thirty bytes is the stored size"
explanation: |
  Fetch fills the local object store, exactly as `git fetch` does for Git objects, and leaves the working tree alone. `git lfs checkout` is the step that reads each pointer and writes the content in its place, and `git lfs pull` is the two of them in one command.
```

```quiz
id: lfs-backups-and-fsck
question: "You restore a repository from last night's bundle onto a fresh machine. `git fsck` is clean and `git lfs fsck --pointers` is clean, but `git lfs fsck` reports `openError … no such file or directory` for half the files. What do you conclude?"
options:
  - id: a
    text: "The history is intact and the content is not; the object store was never part of that backup"
    correct: true
  - id: b
    text: "The bundle is corrupt and has to be taken again"
  - id: c
    text: "The pointers were committed before the objects were uploaded"
  - id: d
    text: "The restore used a different LFS version and the oids no longer match"
explanation: |
  A bundle, a clone or a tarball of a bare repository carries commits, trees and pointer blobs — everything Git knows about. The LFS objects are a separate store with a separate backup, and the split between `git lfs fsck --pointers` and `git lfs fsck` is exactly the split between the two. Restoring is then a file copy, because the objects are named by their own hashes.
```
