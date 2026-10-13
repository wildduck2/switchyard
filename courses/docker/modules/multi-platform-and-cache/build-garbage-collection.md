---
id: build-garbage-collection
title: Build cache garbage collection
summary: "Every build leaves records in its builder, and nothing deletes them until you prune or garbage collection runs. Learn to read `docker buildx du` down to each marker and total, to prune by type, age, description and ID and with size limits, and to predict exactly what goes. Then read the garbage collection rules of a builder, see when they run, and change them for a container builder in `buildkitd.toml` and for the default builder in `daemon.json`, including the settings from the docs that do nothing or stop garbage collection altogether."
minutes: 40
objectives:
  - Read every column, marker, field and total of `docker buildx du`, and relate them to `docker system df`
  - Prune by type, age, description and ID, and explain which records a plain prune keeps and why
  - Predict what `--max-used-space`, `--reserved-space` and `--min-free-space` leave behind
  - Read a builder's garbage collection rules, and explain when they run and in what order
  - Configure garbage collection for a container builder in `buildkitd.toml` and for the default builder in `daemon.json`, and avoid the settings that do nothing or break it
sources:
  - title: Build garbage collection
    url: https://docs.docker.com/build/cache/garbage-collection/
  - title: docker buildx prune
    url: https://docs.docker.com/reference/cli/docker/buildx/prune/
  - title: docker buildx du
    url: https://docs.docker.com/reference/cli/docker/buildx/du/
  - title: docker builder prune
    url: https://docs.docker.com/reference/cli/docker/builder/prune/
resources:
  - title: "BuildKit configuration file"
    url: https://docs.docker.com/build/buildkit/toml-configuration/
    kind: docs
    note: "Every `buildkitd.toml` setting, including the worker's `gc` options and `gcpolicy` blocks."
  - title: "Daemon configuration file"
    url: https://docs.docker.com/reference/cli/dockerd/#daemon-configuration-file
    kind: reference
    note: "Where the `builder` section of `daemon.json` lives, and how to reload the daemon."
  - title: "BuildKit source: the cache manager"
    url: https://github.com/moby/buildkit/blob/master/cache/manager.go
    kind: tool
    note: "`prune`, `calculateKeepBytes` and `sortDeleteRecords`: what a prune or a garbage collection pass deletes, and in which order."
  - title: "Moby source: the docker driver's default rules"
    url: https://github.com/moby/moby/blob/master/daemon/internal/builder-next/worker/gc.go
    kind: tool
    note: "The four default rules of the default builder, and the 13.8% chosen because it is \"mathematically pleasing\"."
---

## What a build leaves behind

[[writing-dockerfiles]] emptied the build cache with `docker builder prune`, and [[buildkit-builds]] found cache mounts in `docker buildx du` and printed a builder's `GC Policy` rules. This lesson takes both apart: what exactly is in the cache, what a prune deletes, and what the builder deletes by itself.

The first examples build this Dockerfile, with a `note.txt` that holds `hello`:

```dockerfile
# syntax=docker/dockerfile:1
FROM alpine:3.22
COPY note.txt /note.txt
RUN --mount=type=cache,target=/cache head -c 2000000 /dev/urandom > /cache/blob
RUN head -c 3000000 /dev/urandom > /a
RUN head -c 1000000 /dev/urandom > /b
```

It has one of each kind of thing a build keeps: a `# syntax` line, a base image, a copied file, a cache mount and two steps that write 3 MB and 1 MB.

```console runnable
$ docker build -q -t gc:1 . >/dev/null; docker buildx du
ID                           RECLAIMABLE   SIZE       LAST ACCESSED
qlfi6frczk2cb2w6zfux5vf84*   true          4.096kB    Less than a second ago
pfkph49sg2c23s9l9kslzc87n*   true          8.192kB    Less than a second ago
wr742s4dgtea94lubbn2y9lcn*   true          8.192kB    Less than a second ago
n0cjutsccjdk7hah5ghtmdp24    true          8.224kB*   Less than a second ago
t2cp41xsiili6lvynxtnuucow    true          8.302kB*   Less than a second ago
n594wmsl4unc9jnoxn088xf5v*   true          2.007MB    1 second ago
welumquzbno4tzk69a2c7yiry    true          2.012MB*   Less than a second ago
wmqvs0hl9ks7juowiy41n7ky8    true          6.012MB*   Less than a second ago
47kxzchpvm2cb9nmkxej7wamu    true          13.33MB*   Less than a second ago
xzomptp1t9qusvn5xzqaie9uy    true          39.92MB    Less than a second ago
Shared:		21.37MB
Private:	41.95MB
Reclaimable:	63.32MB
Total:		63.32MB
```

`docker buildx du` lists the **records** of the selected builder, here `default`, smallest first. A record is one piece of the cache: a layer, a set of files received from the client, a cache mount's folder. The columns:

- **ID** is the record's name on the builder. A `*` after it marks a **mutable** record, one that can still be written to. The three small ones are files the client sent, and `n594…` is the cache mount.
- **RECLAIMABLE** is `true` when no build is using the record at this moment (from the source, it prints `!InUse`). A record in use is never deleted, by a prune or by garbage collection.
- **SIZE** is the space the record takes on disk. A `*` after the size marks a **shared** record: something outside the build cache uses the same data. On the `default` builder that is the image store, which keeps the layers of `gc:1`.
- **LAST ACCESSED** is how long ago a build last used it.

The four totals are sums of the lines above:

- **Shared: 21.37MB** is the starred sizes: 8.224 kB + 8.302 kB + 2.012 MB + 6.012 MB + 13.33 MB.
- **Private: 41.95MB** is the rest: 4.096 kB + 8.192 kB + 8.192 kB + 2.007 MB + 39.92 MB.
- **Reclaimable: 63.32MB** is every record not in use, which here is all of them.
- **Total: 63.32MB** is everything.

The units are decimal: 1 kB is 1000 bytes and 1 MB is 1,000,000 bytes. Sizes count space on disk, so tiny records show as a few kilobytes: the layer that holds the 6-byte `note.txt` is 8.302kB.

### What each record is

`--format` takes a Go template with the fields `.ID`, `.Parents`, `.CreatedAt`, `.Mutable`, `.Reclaimable`, `.Shared`, `.Size`, `.Description`, `.UsageCount`, `.LastUsedAt` and `.Type`. Sorting by type shows what each record holds:

```console runnable
$ docker buildx du --format '{{.Type}}\t{{.Size}}\t{{.Shared}}\t{{.Mutable}}\t{{.UsageCount}}\t{{.Description}}' | sort
exec.cachemount	2.007MB	false	true	2	cached mount /cache from exec /bin/sh -c head -c 2000000 /dev/urandom > /cache/blob with id "//cache"
frontend	39.92MB	false	false	1	pulled from docker.io/docker/dockerfile:1@sha256:ecfaec9ed6d810b56388c508f4121597bfbba70d41a6dfeee4d8cad5f295fc32
regular	13.33MB	true	false	1	pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
regular	2.012MB	true	false	1	mount / from exec /bin/sh -c head -c 1000000 /dev/urandom > /b
regular	6.012MB	true	false	1	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /a
regular	8.224kB	true	false	1	mount / from exec /bin/sh -c head -c 2000000 /dev/urandom > /cache/blob
regular	8.302kB	true	false	1	[stage-0 2/5] COPY note.txt /note.txt
source.local	4.096kB	false	true	1	local source for context
source.local	8.192kB	false	true	1	local source for context
source.local	8.192kB	false	true	1	local source for dockerfile
```

There are six record types (from the reference), and this build made four of them:

| Type | What it holds | Here |
| --- | --- | --- |
| `source.local` | files the client sent: the Dockerfile, the context | the Dockerfile, and the context twice: once to read `.dockerignore`, once for `note.txt` |
| `regular` | a layer: a pulled image layer or the result of a step | `alpine:3.22`, the `COPY` and the three `RUN` steps |
| `exec.cachemount` | the folder of a `RUN --mount=type=cache` | the 2 MB `/cache/blob` |
| `frontend` | the image of a Dockerfile frontend | `docker/dockerfile:1`, pulled because of the `# syntax` line |
| `source.git.checkout` | a Git repository used as a context or by `ADD` | none here |
| `internal` | BuildKit's own data | none here |

Notice that the `RUN` step with the cache mount wrote only 8.224kB into its layer. The 2 MB went into the cache mount's own record.

One description above is worth reading twice, because it is the only one that depends on something other than the build. `pulled from docker.io/library/alpine:3.22@...` is there because *this* build pulled the image. The description records the pull, so once `alpine:3.22` sits in the image store a later build resolves it from there, has no pull to describe, and leaves the field empty:

```console runnable
$ docker buildx prune -af >/dev/null
$ docker build -q -t gc:1 . >/dev/null
$ docker buildx du --format '{{.Size}} | [{{.Description}}]' | grep 13.33
13.33MB | []
```

Same record, same 13.33MB layer, same `Shared: true` - only the description is gone. So a base image's record is the one record you cannot find by its description.

Do not reach for its size instead. That moves too: the same `alpine:3.22` layer measures 13.33MB after a build that loads an image and less after one that only writes to the cache. What does not move is its place in the chain. The verbose view in the next section shows why: `Parents` appears only on a record built on another one, so every `RUN` layer has a parent, and the base layer, at the bottom of the chain, has none. That is what to match on in anything that has to keep working.

### The verbose view

`--verbose` is short for `--format=pretty` and prints every field of every record:

```console runnable
$ docker buildx du --verbose | head -40
ID:           qlfi6frczk2cb2w6zfux5vf84
Created at:   2026-09-29 19:12:00.136089014 +0000 UTC
Mutable:      true
Reclaimable:  true
Shared:       false
Size:         4.096kB
Description:  local source for context
Usage count:  1
Last used:    Less than a second ago
Type:         source.local
…
ID:           n0cjutsccjdk7hah5ghtmdp24
Parents:
 - t2cp41xsiili6lvynxtnuucow
Created at:   2026-09-29 19:12:00.647769458 +0000 UTC
Mutable:      false
Reclaimable:  true
Shared:       true
```

- **Parents** appears on layers built on another record. `n0cj…` is the layer of the cache-mount `RUN` step, and its parent `t2cp…` is the `COPY` layer below it. Layers form a chain from the base image up.
- **Created at** is when the record was made, **Usage count** how many times builds have used it, and **Last used** when they last did. Garbage collection reads the last two.

The JSON output is one object per line. Its `Size` and `LastUsedAt` are the same human-readable strings as the table, and `CreatedAt` is a Go time string:

```console runnable
$ docker buildx du --format json | head -1 | jq .
{
  "CreatedAt": "2026-09-29 19:12:00.136089014 +0000 UTC",
  "Description": "local source for context",
  "ID": "qlfi6frczk2cb2w6zfux5vf84",
  "LastUsedAt": "Less than a second ago",
  "Mutable": true,
  "Parents": null,
  "Reclaimable": true,
  "Shared": false,
  "Size": "4.096kB",
  "Type": "source.local",
  "UsageCount": 1
}
```

The reference's example shows `"Size":"829889526"` and times like `"2025-07-29T12:36:01Z"`, which Buildx v0.37.1 does not print. For byte counts, ask the Engine API, which sends numbers. The last section of this lesson does.

### The Build Cache row of docker system df

`docker system df` sums the same records in one line:

```console runnable
$ docker system df | head -1; docker system df | grep "Build Cache"
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Build Cache     10        0         63.32MB   41.95MB
```

- **TOTAL 10** records, of which **ACTIVE 0** are in use by a build.
- **SIZE 63.32MB**, the same total as `du`.
- **RECLAIMABLE 41.95MB**. That is not `du`'s Reclaimable (63.32MB) but its **Private** figure: `system df` leaves out the 21.37MB that `gc:1` shares, because deleting those records would not free their space while the image keeps the same layers.

`docker system df -v` lists the records too, here after the same build made again:

```console runnable
$ docker system df -v | sed -n "/Build cache usage/,\$p" | cut -c1-110
Build cache usage: 63.32MB

CACHE ID       CACHE TYPE        SIZE      CREATED         LAST USED                USAGE     SHARED
578et22fmumr   exec.cachemount   2.01MB    1 second ago    1 second ago             1         false
uve16zho0jlk   regular           2.01MB    1 second ago    Less than a second ago   1         true
l7loeif9jdn3   source.local      8.19kB    3 seconds ago   Less than a second ago   1         false
utbk0tzb2a7e   source.local      4.1kB     1 second ago    Less than a second ago   1         false
ec7mdpwjupac   regular           6.01MB    1 second ago    Less than a second ago   1         true
x8c93r8mh569   frontend          39.9MB    2 seconds ago   Less than a second ago   1         false
ul9a5hjdhd5j   regular           13.3MB    1 second ago    Less than a second ago   1         true
10fr3yx6948w   source.local      8.19kB    1 second ago    Less than a second ago   1         false
xdroy9t3od8o   regular           8.3kB     1 second ago    Less than a second ago   1         true
j7axaa94s547   regular           8.22kB    1 second ago    Less than a second ago   1         true
```

It shortens IDs to 12 characters and sizes to three digits, has a SHARED column instead of stars, and does not sort. It always shows the Engine's own builder, whichever builder is selected. `docker buildx du` shows the selected builder, or the one named with `--builder`.

```quiz
id: du-star
question: "In `docker buildx du`, a line reads `wmqvs0hl9ks7juowiy41n7ky8    true          6.012MB*   Less than a second ago`. What does the `*` after the size mean?"
options:
  - The record is mutable
  - The record is in use by a running build
  - text: Something outside the build cache, such as an image in the image store, uses the same data
    correct: true
  - The size is an estimate
explain: "A `*` after the ID marks a mutable record; a `*` after the size marks a shared one. Shared records count towards `Shared:`, and a plain prune skips them."
```

## Pruning by hand

`docker buildx prune` deletes records of the selected builder now. `docker builder prune` runs the same command, but on the context's builder, `default`, unless you pass `--builder`: the Docker CLI forwards `docker builder` to Buildx and picks the builder, as [[buildkit-builds]] showed. Without `-f` it asks first:

```console runnable
$ printf 'n\n' | docker buildx prune
WARNING! This will remove all dangling build cache. Are you sure you want to continue? [y/N]
```

With `--all` the prompt changes to `WARNING! This will remove all build cache. Are you sure you want to continue?` (from the source). The options:

```console runnable
$ docker buildx prune --help | sed -n 1,20p
Usage:  docker buildx prune

Remove build cache

Options:
  -a, --all                    Include internal/frontend images
      --builder string         Override the configured builder instance
  -D, --debug                  Enable debug logging
      --filter filter          Provide filter values
  -f, --force                  Do not prompt for confirmation
      --max-used-space bytes   Maximum amount of disk space allowed to
                               keep for cache
      --min-free-space bytes   Target amount of free disk space after pruning
      --reserved-space bytes   Amount of disk space always allowed to
                               keep for cache
      --timeout duration       Override the default timeout for loading
                               builder status (default 20s)
      --verbose                Provide a more verbose output
```

### What a plain prune keeps

Start from the ten records above. The first prune keeps anything used in the last hour, which is everything:

```console runnable
$ docker buildx prune -f --filter until=1h
Total:	0B
```

Without a filter, `--verbose` lists each record it deletes:

```console runnable
$ docker buildx prune -f --verbose 2>&1 | cut -c1-110
ID:		wr742s4dgtea94lubbn2y9lcn
Created at:	2026-09-29 19:11:57.963108263 +0000 UTC
Mutable:	true
Reclaimable:	true
Shared:		false
Size:		8.192kB
Description:	local source for dockerfile
Usage count:	1
Last used:	14 seconds ago

ID:		n594wmsl4unc9jnoxn088xf5v
…
Description:	cached mount /cache from exec /bin/sh -c head -c 2000000 /dev/urandom > /cache/blob with id "//ca
…
ID:		qlfi6frczk2cb2w6zfux5vf84
…
ID:		pfkph49sg2c23s9l9kslzc87n
…
Total:	2.028MB
```

Only four records went: the Dockerfile, the two context records and the cache mount, 2.028MB in all. Six stayed. `d` here is a small shell function that prints each record's type, size, `Shared` and description, then the total:

```console runnable
$ d
frontend	39.92MB	false	pulled from docker.io/docker/dockerfile:1@sha256:ecfaec9ed6d810b563
regular	13.33MB	true	pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed8
regular	2.012MB	true	mount / from exec /bin/sh -c head -c 1000000 /dev/urandom > /b
regular	6.012MB	true	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /a
regular	8.224kB	true	mount / from exec /bin/sh -c head -c 2000000 /dev/urandom > /cache/bl
regular	8.302kB	true	[stage-0 2/5] COPY note.txt /note.txt
Total:		61.29MB
```

The five layers are shared with `gc:1`. Remove the image, and they stop being shared (no more `*`), and the next prune takes them:

```console runnable
$ docker rmi gc:1 >/dev/null; docker buildx du | tail -4
47kxzchpvm2cb9nmkxej7wamu   true          13.33MB   14 seconds ago
xzomptp1t9qusvn5xzqaie9uy   true          39.92MB   14 seconds ago
Reclaimable:	61.29MB
Total:		61.29MB
$ docker buildx prune -f 2>&1 | tail -3
t2cp41xsiili6lvynxtnuucow               	true 	8.302kB   	14 seconds ago
47kxzchpvm2cb9nmkxej7wamu               	true 	13.33MB   	14 seconds ago
Total:	21.37MB
$ d
frontend	39.92MB	false	pulled from docker.io/docker/dockerfile:1@sha256:ecfaec9ed6d810b563
Total:		39.92MB
```

The frontend record is neither shared nor in use, and still stayed. Only `--all` removes it:

```console runnable
$ docker buildx prune -af 2>&1 | tail -3
ID						RECLAIMABLE	SIZE		LAST ACCESSED
xzomptp1t9qusvn5xzqaie9uy               	true 		39.92MB   	15 seconds ago
Total:	39.92MB
$ docker buildx du
ID        RECLAIMABLE   SIZE      LAST ACCESSED
Reclaimable:	0B
Total:		0B
```

The rule is in BuildKit's cache manager (from the source, `cache/manager.go`). Every record goes through this check, unless it is in use:

```go
if !opt.all {
	if recordType == client.UsageRecordTypeInternal || recordType == client.UsageRecordTypeFrontend || shared {
		cr.mu.Unlock()
		continue
	}
}
```

So a prune without `--all` skips three kinds of record:

- **internal** records, BuildKit's own;
- **frontend** records, so the next build does not pull `docker/dockerfile` again;
- **shared** records, whose space an image still holds.

Everything else that is not in use goes.

### On this host, every committed record is shared

The capture above unshares records by removing the image that held them. On a daemon using the
**containerd image store** there is no image to remove: a record is shared with containerd's
snapshot store, which is where the layer already lives. `docker info` names the store:

```console runnable
$ docker info -f 'Storage Driver: {{.Driver}}'
Storage Driver: overlayfs
$ docker info -f '{{json .DriverStatus}}'
[["driver-type","io.containerd.snapshotter.v1"]]
```

Build `Dockerfile.big` with `-o type=cacheonly`, so the build leaves cache records and **no
image at all**, and every committed record still reports `shared=true`:

```console runnable
$ docker buildx prune -af >/dev/null
$ docker build -q -f Dockerfile.big --build-arg X=$(cat /proc/sys/kernel/random/uuid) \
    --no-cache -o type=cacheonly . >/dev/null 2>&1
$ docker buildx du --format '{{.Type}} shared={{.Shared}} {{.Size}} {{.Description}}'
source.local shared=false 4.096kB local source for context
source.local shared=false 8.192kB local source for dockerfile
regular shared=true 3.011MB mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /2
regular shared=true 3.011MB mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /3
regular shared=true 3.011MB mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /4
regular shared=true 3.011MB mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /1
regular shared=true 4.123MB
```

The last one, 4.123MB with no description, is the base image's record - blank for the reason
given earlier. So a plain prune takes the two `source.local` records and nothing else, 12.29 kB
out of 16,177,612 bytes:

```console runnable
$ docker buildx prune -f | tail -1
Total:	12.29kB
$ docker buildx du --format '{{.Type}}' | sort | uniq -c
      5 regular
```

Three builds and three prunes in a row each reclaimed 12.29 kB and each left 16,165,324 bytes in
those five records.

**No space limit gets past this.** Each row below ran against a fresh 28,170,700-byte cache of
four 6 MB layers on the same base, and every one of them reclaimed `0B`:

| prune | reclaimed |
| --- | --- |
| `--max-used-space 20mb` | `0B` |
| `--max-used-space 10mb` | `0B` |
| `--max-used-space 20mb --min-free-space 0` | `0B` |
| `--reserved-space 10mb --max-used-space 20mb` | `0B` |
| `--filter type=regular --filter description~=urandom` | `0B` |

Space an image store still holds is not space a prune can return, so no limit makes those
records eligible. Only `--all` removes them.

Records that nothing else holds still behave the way the flags promise. A `scratch` base with
four `COPY` layers shares nothing:

```console runnable
$ docker buildx du --format '{{.Type}} shared={{.Shared}} {{.Size}} {{.Description}}'
source.local shared=false 4.096kB local source for context
source.local shared=false 8.192kB local source for dockerfile
regular shared=false 6.005MB [4/4] COPY f4 /4
regular shared=false 6.005MB [1/4] COPY f1 /1
regular shared=false 6.005MB [2/4] COPY f2 /2
regular shared=false 6.005MB [3/4] COPY f3 /3
source.local shared=false 24.01MB local source for context
$ docker buildx prune -f --max-used-space 20mb | tail -1
Total:	30.02MB
```

48,037,888 bytes down to 18,022,400, under the 20,971,520-byte ceiling. The 24.01MB record is the
context itself: four 6 MB files that `COPY` had to read.

**Which** records survive is not fixed. Three identical runs of that build and prune left
18,014,208 bytes in 3 records, 18,014,208 in 3, and 6,004,736 in 1; an earlier run left nothing
at all. Treat a space limit as a ceiling it will get under, never as a promise about what is
still there afterwards.


`docker system prune` removes build cache too, along with containers, networks and images:

```console runnable
$ printf 'n\n' | docker system prune; echo
WARNING! This will remove:
  - all stopped containers
  - all networks not used by at least one container
  - all dangling images
  - unused build cache

Are you sure you want to continue? [y/N] 
$ printf 'n\n' | docker system prune -a; echo
WARNING! This will remove:
  - all stopped containers
  - all networks not used by at least one container
  - all images without at least one container associated to them
  - all build cache

Are you sure you want to continue? [y/N] 
```

### Filters

`--filter KEY=VALUE` limits a prune to matching records. Buildx turns what you type into BuildKit's filter syntax before it sends it (from the source, `toBuildkitPruneInfo` in Buildx's `prune.go`):

| You type | BuildKit receives | Meaning |
| --- | --- | --- |
| `type=regular` | `type==regular` | equal |
| `type!=regular` | `type!=regular` | not equal |
| `description~=urandom` | `description~=urandom` | regular expression |
| `id=0z5dc6` | `id~=0z5dc6` | regular expression, so part of an ID is enough |
| `until=24h` | not a filter: a keep duration of 24 hours | skip records used in the last 24 hours |

Several `--filter` flags are joined with a comma into one filter, and every part must match. The keys are `until`, `id`, `parents`, `description`, `type`, and the value-less `inuse`, `mutable`, `immutable`, `shared` and `private`, which do not work from Buildx (see below).

The next examples use a Dockerfile with four 3 MB layers and no `# syntax` line:

```dockerfile
FROM alpine:3.22
RUN head -c 3000000 /dev/urandom > /1
RUN head -c 3000000 /dev/urandom > /2
RUN head -c 3000000 /dev/urandom > /3
RUN head -c 3000000 /dev/urandom > /4
```

`b` empties the cache and builds it from scratch. A new random `X` and `--no-cache` make every step run. `-o type=cacheonly` keeps only the cache, and no image, so nothing is shared. Then `b` prints the total:

```console runnable
$ b() { docker buildx prune -af >/dev/null; docker build -q -f Dockerfile.big --build-arg X=$(cat /proc/sys/kernel/random/uuid) --no-cache -o type=cacheonly . >/dev/null 2>&1; docker buildx du | tail -1; }
$ b
Total:		25.38MB
$ docker buildx du --format '{{.Size}}\t{{.Description}}' | cut -c1-80
4.096kB	local source for context
8.192kB	local source for dockerfile
3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /1
3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /4
3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /2
3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /3
13.33MB	pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e6
```

Two filters, both of which must match. Only the four `RUN` layers are `regular` and mention `urandom`:

```console runnable
$ docker buildx prune -f --filter type=regular --filter description~=urandom | tail -1; docker buildx du | tail -1
Total:	12.04MB
Total:		13.34MB
$ docker buildx du --format '{{.Type}}\t{{.Size}}\t{{.Description}}' | cut -c1-80
source.local	4.096kB	local source for context
source.local	8.192kB	local source for dockerfile
regular	13.33MB	pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73ca
```

`!=` keeps a type. After a new build, this prune deletes only the two `source.local` records:

```console runnable
$ b
Total:		25.38MB
$ docker buildx prune -f --filter "type!=regular" | tail -1
Total:	12.29kB
$ docker buildx du --format '{{.Type}}\t{{.Description}}' | cut -c1-80
regular	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /2
regular	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /4
regular	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /1
regular	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /3
regular	pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e6
```

`until` takes a Go duration such as `90m`, `24h` or `2s`, and deletes only records **not** used within it. Three seconds after the build, `until=2s` matches everything:

```console runnable
$ sleep 3; docker buildx prune -f --filter until=2s | tail -1; docker buildx du | tail -1
Total:	25.37MB
Total:		0B
```

`~=` is a regular expression, not a plain substring as the reference says. BuildKit's filter syntax (from containerd's `filters` package, which BuildKit uses) also reads a value that starts with `/` as the start of a quoted value, so a path fails until you put it in double quotes:

```console runnable
$ docker buildx du --filter 'description~=/3' --format '{{.Description}}' 2>&1 | tail -1
ERROR: failed to call diskusage: failed to parse diskusage filters [description~=/3]: filters: parse error: [description~= >|/|< 3]: quoted literal not terminated: invalid argument
$ docker buildx du --filter 'description~="/3"' --format '{{.Description}}' 2>&1
mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /3
$ docker buildx du --filter 'description~="> /[34]$"' --format '{{.Description}}' 2>&1
mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /4
mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /3
```

`docker buildx du` takes the same `--filter`, which makes it the safe way to try a filter before a prune. It sends only the filter, not `until` (from the source), so `until` changes nothing there.

`id` becomes `~=`, so a few characters of an ID are enough. Make sure they match only one record:

```console runnable
$ docker buildx du --format '{{.ID}}' | grep -c '0z5dc6'
1
$ docker buildx prune -f --filter id=0z5dc6
ID						RECLAIMABLE	SIZE		LAST ACCESSED
0z5dc62s0a38iy8kykfr8det9*              	true 		3.011MB   	Less than a second ago
Total:	3.011MB
```

Mistakes in a filter mostly fail loudly:

```console runnable
$ docker buildx prune -f --filter until=soon 2>&1 | tail -1
ERROR: "until" filter expects a duration (e.g., '24h'): time: invalid duration "soon"
$ docker buildx prune -f --filter type=source.local --filter type=exec.cachemount 2>&1 | tail -1
ERROR: "type" filter expects only one value
$ docker buildx prune -f --filter 'type=source.local,type=exec.cachemount' 2>&1 | tail -1
ERROR: rpc error: code = Unknown desc = failed to parse prune filters [type==source.local,type=exec.cachemount]: filters: parse error: [type==source.local,type >|=|< exec.cachemount]: unsupported operator "=": invalid argument
$ docker buildx prune -f --filter 'type==source.local' 2>&1 | tail -1
ERROR: rpc error: code = Unknown desc = failed to parse prune filters [type===source.local]: filters: parse error: [type >|=|< ==source.local]: unsupported operator "===": invalid argument
```

- A key takes one value. There is no way to say "this type or that type" in one prune, so run two prunes.
- A comma inside one value is not split for you. Buildx adds `==` only after the first key, and BuildKit refuses the bare `=` that follows.
- Typing BuildKit's own `==` gives `===`, which is also refused.

An unknown key is not an error, though. It matches nothing, so nothing is deleted:

```console runnable
$ b
Total:		25.38MB
$ docker buildx prune -f --filter nope=1 2>&1 | tail -1; docker buildx du | tail -1
Total:	0B
Total:		25.38MB
```

**The value-less keys do not work from Buildx.** The reference lists `inuse`, `mutable`, `immutable`, `shared` and `private`. BuildKit tests these keys only for presence, and their value is always empty (from the source, `adaptUsageInfo`). Buildx's `--filter` insists on `KEY=VALUE`, so no spelling of them selects anything. The next commands ran with `gc:1` built again, so it has shared records:

```console runnable
$ docker buildx du --filter shared --format '{{.Size}}\t{{.Description}}' | cut -c1-80
invalid argument "shared" for "--filter" flag: bad format of filter (expected name=value)

Usage:  docker buildx du

Run 'docker buildx du --help' for more information
$ docker buildx du --filter 'shared=true' 2>&1 | tail -1
ID        RECLAIMABLE   SIZE      LAST ACCESSED
$ docker buildx du --filter 'shared!=x' 2>&1 | tail -1
1gngimtwcj1z2j4i7jgrxbdi5    true          39.92MB    Less than a second ago
$ docker buildx prune -f --filter 'private!=x' | tail -1
Total:	2.028MB
```

- A bare `shared` is refused before anything is sent.
- `shared=true` compares the empty value with `true`, and lists nothing.
- `shared!=x` lists every record, including the 39.92MB frontend record, which is not shared.
- The `private!=x` prune deleted exactly what a plain prune would, 2.028MB.

BuildKit's own client, `buildctl`, sends a bare key. It is inside every `docker-container` builder, and there the keys work:

```console runnable
$ docker exec buildx_buildkit_gcb0 buildctl du --filter mutable
ID									RECLAIMABLE	SIZE	LAST ACCESSED
t8tx3c3k9a3tpbhlsn2cgtx1x*                                             	true       	4.10kB	
xtzlzp951esh5fc7vex4nz5lx*                                             	true       	8.19kB	
mtx5a5n9wiumasnmhwrq9t9df*                                             	true       	3.01MB	
```

From Buildx, read the `.Shared` and `.Mutable` fields with `--format` instead, and use `--all` to include shared records. A `buildkitd.toml` filter is sent as written, so the bare keys work there too.

### A chain of layers

Each layer holds on to its parent, and a record that another record holds is not deleted. The verbose view of the four-layer build shows the chain:

```console runnable
$ docker buildx du --verbose | grep -E '^(ID|Parents| - |Description)' | cut -c1-80
ID:           rvavqbrbq2crnl34r8205qd43
Description:  local source for context
ID:           1arn3rr8ggbicx5hqy8o9i7uz
Description:  local source for dockerfile
ID:           ayoz3e9afsvmqad9urpic9ao2
Parents:
 - kx1vf182y4jzgzghfmkgm9l7x
Description:  mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /3
ID:           dibukwgsuodztirgc27x53iwe
Parents:
 - kllqwrszyhsquqydn4m956wae
Description:  mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /1
ID:           kx1vf182y4jzgzghfmkgm9l7x
Parents:
 - dibukwgsuodztirgc27x53iwe
Description:  mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /2
ID:           sacw69iz8izh8dziun0ng0yeu
Parents:
 - ayoz3e9afsvmqad9urpic9ao2
Description:  mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /4
ID:           kllqwrszyhsquqydn4m956wae
Description:  pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73caf6
```

Follow the parents: `alpine` (`kllq…`) ← `/1` (`dibu…`) ← `/2` (`kx1v…`) ← `/3` (`ayoz…`) ← `/4` (`sacw…`). Now prune by ID:

```console runnable
$ docker buildx prune -f --filter id=kx1vf182y4jzgzghfmkgm9l7x | tail -1
Total:	0B
$ docker buildx prune -f --filter id=sacw69iz8izh8dziun0ng0yeu
ID						RECLAIMABLE	SIZE		LAST ACCESSED
sacw69iz8izh8dziun0ng0yeu*              	true 		3.011MB   	Less than a second ago
Total:	3.011MB
$ docker buildx prune -f --filter parents=kx1vf182y4jzgzghfmkgm9l7x | tail -1
Total:	0B
```

- `/2` could not go, because `/3` is built on it.
- `/4`, the top of the chain, could.
- `parents=` deleted nothing, although `/3`'s parent is exactly that ID.

`parents` works in `du`, and fails only in a prune:

```console runnable
$ docker buildx du --filter parents=lwxs512a1j65cgzq65upons7e --format '{{.Description}}'
mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /3
```

(That is another build of the same file, where `lwxs…` was the `/2` layer.) In a prune, BuildKit builds the record it matches without its parents (from the source), so `parents` never matches there.

A plain prune still clears a whole chain. It deletes what it may, then starts again, and the parents that are now free go on the next round, until a round frees nothing.

```quiz
id: plain-prune
question: "After `docker build -t app .` on the default builder, `docker builder prune -f` frees only a few kilobytes, and `docker buildx du` still shows most records. Why?"
options:
  - The builder is still running the build
  - text: "The layers are shared with the image `app`, and the `# syntax` frontend is a frontend record: a prune without `--all` skips both"
    correct: true
  - Garbage collection has already run
  - Prune only deletes records older than 48 hours
explain: "A plain prune skips internal, frontend and shared records. Remove the image, or use `--all`."
```

## Size limits

Instead of deleting everything that matches, a prune can stop once the cache is small enough. The three limits (from the reference and the source):

- `--max-used-space SIZE`: the most the cache may hold.
- `--reserved-space SIZE`: the cache is never pruned below this.
- `--min-free-space SIZE`: the free disk space to aim for.
- `--keep-storage SIZE` is an older, hidden name for `--reserved-space`.

Sizes are binary, whatever the letters say. Buildx, BuildKit and the Engine all read them with the same function, `units.RAMInBytes`, so `5mb` is 5 MiB (5,242,880 bytes) and `20mb` is 20 MiB (20,971,520 bytes), while `du` prints decimal MB. Case does not matter.

The target is worked out in `calculateKeepBytes` (from the source, `cache/manager.go`):

```go
func calculateKeepBytes(totalSize int64, dstat disk.DiskStat, opt client.PruneInfo) int64 {
	// 0 values are special, and means we have no keep cap
	if opt.MaxUsedSpace == 0 && opt.ReservedSpace == 0 && opt.MinFreeSpace == 0 {
		return 0
	}

	// try and keep as many bytes as we can
	keepBytes := opt.MaxUsedSpace

	// if we need to free up space, then decrease to that
	if excess := opt.MinFreeSpace - dstat.Free; excess > 0 {
		if keepBytes == 0 {
			keepBytes = totalSize - excess
		} else {
			keepBytes = min(keepBytes, totalSize-excess)
		}
	} else if opt.MinFreeSpace != 0 && keepBytes == 0 {
		// if only minFreeSpace is set and it doesn't match then we don't delete anything
		keepBytes = totalSize
	}

	// but make sure we don't take the total below the reserved space
	keepBytes = max(keepBytes, opt.ReservedSpace)

	return keepBytes
}
```

In words:

1. **No limit at all**: delete every record that matches. That is every prune so far.
2. **Otherwise** the target starts at the maximum.
3. **If free space is below `--min-free-space`**, the target drops far enough to free the difference. If only `--min-free-space` is set and there is enough free space, the target is the current total.
4. **The target never goes below `--reserved-space`.** So `--reserved-space` on its own is a target of its own.
5. **Then records go one at a time**, until the cache is below the target. The cache here means records that are not shared; shared records do not count towards the total.

The order comes from `sortDeleteRecords`. Each record is ranked by how long ago it was last used and by how few times it was used, and the two ranks are added, so a record that is both old and rarely used goes first. A record another record builds on only becomes a candidate once its child is gone.

Watch the limits on the 25.38MB four-layer cache. The node's disk is 223.6G, with 199.1G free (`df -h /var/lib/docker`):

```console runnable
$ b
Total:		25.38MB
$ docker buildx prune -f --max-used-space 5mb | tail -1; docker buildx du | tail -1
Total:	25.38MB
Total:		0B
$ b
Total:		25.38MB
$ docker buildx prune -f --max-used-space 5mb --reserved-space 20mb | tail -1; docker buildx du | tail -1
Total:	6.029MB
Total:		19.35MB
$ docker buildx du --format '{{.Size}}\t{{.Description}}' | cut -c1-80
4.096kB	local source for context
3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /2
3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /1
13.33MB	pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e6
$ b
Total:		25.38MB
$ docker buildx prune -f --min-free-space 1gb; docker buildx du | tail -1
ID						RECLAIMABLE	SIZE		LAST ACCESSED
cvnt9t3n1ulklcpow37l0vwcn*              	true 		8.192kB   	Less than a second ago
Total:	8.192kB
Total:		25.37MB
$ docker buildx prune -f --min-free-space 100000gb --reserved-space 20mb | tail -1; docker buildx du | tail -1
Total:	6.025MB
Total:		19.35MB
```

- **`--max-used-space 5mb`** on its own: the target is 5 MiB, and the whole cache went. Records are deleted whole, and `alpine` alone is 13.33MB, over the target by itself.
- **`--max-used-space 5mb --reserved-space 20mb`**: the target is the larger, 20 MiB (20.97 MB). `/4`, `/3` and the Dockerfile went, 6.029MB, and the prune stopped at 19.35MB, below the target.
- **`--min-free-space 1gb`**: 199 GB were free, so the target was the total itself. The loop stops only once the total is *below* the target (`if opt.keepBytes != 0 && opt.totalSize < opt.keepBytes`), so one record went anyway, 8.192kB.
- **`--min-free-space 100000gb --reserved-space 20mb`**: 100,000 GiB free can never be reached, so the target fell to nothing and was raised back to the reserved 20 MiB.

`--reserved-space` on its own works like a maximum:

```console runnable
$ b
Total:		25.38MB
$ docker buildx prune -f --reserved-space 10mb | tail -1; docker buildx du | tail -1
Total:	25.38MB
Total:		0B
```

The reference describes `--reserved-space` with the same sentence as `--min-free-space` ("If the available disk space is less than this value, the least recently used cache records are deleted until the available free space is greater than or equal to the specified value"). That is not what it does: on its own it is a target for the cache's size, and with other limits it is a floor. Here it deleted everything, because once `alpine` was the only layer left, 13.33MB was still over 10 MiB.

The hidden `--keep-storage` is the same setting:

```console runnable
$ docker buildx prune -f --keep-storage 1mb | tail -1; docker buildx du | tail -1
Total:	22.37MB
Total:		0B
```

The Engine API's `GET /system/df?type=build-cache` sends exact byte counts. It measures a 20 MiB cap:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/system/df?type=build-cache' | jq '[.BuildCache[].Size] | add'
25381324
$ docker buildx prune -f --max-used-space 20mb
ID						RECLAIMABLE	SIZE		LAST ACCESSED
70fqbmcbn0zki7hhvqrau7wwk*              	true 		3.011MB   	Less than a second ago
wja9zqxnrpdfy7fmb8phvy1am*              	true 	8.192kB   	Less than a second ago
vb3kx8z2lksroq5r4jm4myx7a*              	true 	4.096kB   	Less than a second ago
vgpgs8vo5rg6du9uhcqheikua               	true 	3.011MB   	Less than a second ago
Total:	6.033MB
$ docker buildx du --format '{{.Size}}\t{{.Description}}' | cut -c1-80; docker buildx du | tail -1
3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /1
3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /2
13.33MB	pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e6
Total:		19.35MB
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/system/df?type=build-cache' | jq '[.BuildCache[].Size] | add'
19347916
```

19,347,916 bytes is under 20,971,520. The top two layers and both `source.local` records went, and the rest of the chain stayed.

```quiz
id: reserved-alone
question: "A 25 MB cache, whose largest record is 13 MB, is pruned with `docker buildx prune -f --reserved-space 10mb`. What is left?"
options:
  - The whole cache, because `--reserved-space` only protects space
  - About 10 MB
  - text: Nothing
    correct: true
  - Only the 13 MB record
explain: "On its own, `--reserved-space` becomes the target. Records go whole until the cache is below 10 MiB, and the 13 MB record is over it by itself, so it goes too."
```

## Garbage collection

From the docs: "While `docker builder prune` or `docker buildx prune` commands run at once, Garbage Collection (GC) runs periodically and follows an ordered list of prune policies." Every builder carries its **rules**, and `docker buildx inspect` prints them:

```console runnable
$ docker buildx inspect default | sed -n '/GC Policy/,$p'
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 2.96GiB
GC Policy rule#1:
 All:            false
 Keep Duration:  1440h0m0s
 Reserved Space: 21.42GiB
 Max Used Space: 166.7GiB
 Min Free Space: 41.91GiB
GC Policy rule#2:
 All:            false
 Reserved Space: 21.42GiB
 Max Used Space: 166.7GiB
 Min Free Space: 41.91GiB
GC Policy rule#3:
 All:            true
 Reserved Space: 21.42GiB
 Max Used Space: 166.7GiB
 Min Free Space: 41.91GiB
```

Each rule is a prune, with the options you now know:

- **All** is `--all`: whether the rule may delete frontend, internal and shared records.
- **Filters** are BuildKit filters. The items on one line are **alternatives**: each item is a filter of its own, and a record that matches any of them qualifies. Commas *inside* an item mean "and", as in a `--filter` prune.
- **Keep Duration** is `until`: records used more recently are safe.
- **Reserved Space**, **Max Used Space** and **Min Free Space** are the three limits, worked out exactly as in the previous section.

A pass runs the rules in order, each on what the previous one left:

```diagram gc-rules
```

- **Rule 0** deletes the easiest things to make again: build contexts, cache mounts and Git checkouts not used for 48 hours, and only while they pass 2.96 GiB.
- **Rule 1** deletes any unshared record not used for 60 days (1440 hours), while the cache is over its limits.
- **Rule 2** does the same at any age.
- **Rule 3** adds `All`, so shared, frontend and internal records go too.

Where do the numbers come from? For the `docker` driver they are in the Engine (from the source, `worker/gc.go` in Moby):

- The reserved space is 10% of the disk, the maximum 80% and the minimum free space 20%. Each is rounded up to a whole number of gigabytes: on this node's 223.6 GiB disk, 10% is 22.36 GiB, rounded up to 23 GB, which `inspect` shows as 21.42GiB.
- Rule 0's maximum is 13.8% of the reserved space, but at least 512 MB: 23 GB × 13.8% is 2.96 GiB. The 13.8 is `math.E * math.Pi * math.Phi`, and the source says why: "Because there is no perfect value, a mathematically pleasing one was chosen."

A `docker-container` builder runs its own BuildKit, with its own defaults (from the source, `cmd/buildkitd/config` in BuildKit):

```console runnable
$ docker buildx inspect gcb | sed -n '/GC Policy/,$p'
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 488.3MiB
GC Policy rule#1:
 All:            false
 Keep Duration:  1440h0m0s
 Reserved Space: 9.313GiB
 Max Used Space: 93.13GiB
 Min Free Space: 41.91GiB
GC Policy rule#2:
 All:            false
 Reserved Space: 9.313GiB
 Max Used Space: 93.13GiB
 Min Free Space: 41.91GiB
GC Policy rule#3:
 All:            true
 Reserved Space: 9.313GiB
 Max Used Space: 93.13GiB
 Min Free Space: 41.91GiB
```

- Rule 0 stops at a flat 512 MB (488.3 MiB).
- The reserved space is 10% of the disk but at most 10 GB (9.313 GiB).
- The maximum is 80% of the disk but at most 100 GB (93.13 GiB).
- The minimum free space is 20% of the disk, with no cap.

The docs' table gives the defaults as "60% of total disk space or 100GB" for `maxUsedSpace` and "20GB" for `minFreeSpace`, although the example below that table writes `minFreeSpace = "20%"`. The source says 80% (`DiskSpaceMaxPercentage int64 = 80`) and 20% (`DiskSpaceFreePercentage int64 = 20`), which is the 41.91 GiB above, not 20 GB.

### When garbage collection runs

GC is not a timer. BuildKit calls it (from the source, `control/control.go`):

- one second after the builder starts, and
- one second after every build ends, through a throttle: `throttle.After(time.Minute, c.gc)`.

The throttle runs GC at once, then waits a minute. Any calls during that minute are merged into one more run at the end of it.

This builder has rules that allow at most 10 MB (`gc-a2.toml`, below). The script waits well past the startup run, builds the four layers, then prints `du` every 5 seconds:

```bash runnable
docker buildx create --name gcb --buildkitd-config gc-a2.toml --buildkitd-flags '--debug' --bootstrap >/dev/null 2>&1
t0=$(date +%s)
sleep 150
docker buildx build --builder gcb -q -f Dockerfile.big --build-arg X=3 . >/dev/null 2>&1
echo "built at +$(( $(date +%s) - t0 ))s $(date -u +%T)"
for i in $(seq 1 18); do sleep 5; echo "+$(( $(date +%s) - t0 ))s $(date -u +%T) $(docker buildx du --builder gcb | tail -1 | tr '\t' ' ')"; done
docker logs -t buildx_buildkit_gcb0 2>&1 | grep -E 'gc cleaned|solve request|session' | cut -c1-140 | head
```

```console
built at +154s 19:35:54
+159s 19:35:59 Total:  25.38MB
+164s 19:36:04 Total:  25.38MB
…
+210s 19:36:50 Total:  25.38MB
+215s 19:36:55 Total:  0B
+220s 19:37:00 Total:  0B
…
2026-09-29T19:35:50.692815551Z time="2026-09-29T19:35:50Z" level=debug msg="session started" …
2026-09-29T19:35:50.698234051Z time="2026-09-29T19:35:50Z" level=debug msg="session finished: <nil>" …
2026-09-29T19:35:50.703315967Z time="2026-09-29T19:35:50Z" level=debug msg="session started" …
2026-09-29T19:35:54.739571219Z time="2026-09-29T19:35:54Z" level=debug msg="session finished: <nil>" …
2026-09-29T19:36:51.733767051Z time="2026-09-29T19:36:51Z" level=debug msg="gc cleaned up 25381324 bytes"
```

The cache stayed over its limit for 57 seconds after the build ended. The debug log shows why:

- Buildx opened two sessions. A 5-millisecond one ended at 19:35:50.698, and the build itself ended at 19:35:54.74.
- A pass that deletes nothing prints nothing, but the times fit the source exactly. One second after the short session, GC ran at once. The build was still running and its records were in use, so it deleted nothing, and the throttle began its minute.
- The build's own call, at 19:35:55.7, fell inside that minute and was kept for the end of it: 19:35:51.7 + 60 s = 19:36:51.7, the `gc cleaned up 25381324 bytes` line.

`--debug` is what prints that line, and it appears only when something was deleted. So expect your builder's limits to be enforced within about a minute of a build, not while it runs. A builder that nobody builds on never runs GC again after its startup.

## Configuring a container builder: buildkitd.toml

A `docker-container` or `kubernetes` builder takes its GC settings from the BuildKit configuration file, `buildkitd.toml`, that you give to `docker buildx create --buildkitd-config FILE`. Buildx copies it into the builder, so to change it later, remove the builder and create it again. A `remote` builder uses whatever file its BuildKit daemon was started with.

**The three limits.** `reservedSpace`, `maxUsedSpace` and `minFreeSpace` under `[worker.oci]` replace the disk-based numbers and keep the default rules:

```console runnable
$ cat gc-a.toml
[worker.oci]
  gc = true
  reservedSpace = "5MB"
  maxUsedSpace = "10MB"
  minFreeSpace = "1GB"
$ docker buildx create --name gcb --buildkitd-config gc-a.toml --buildkitd-flags '--debug' --bootstrap 2>&1 | tail -1
gcb
$ docker buildx inspect gcb | sed -n '/GC Policy/,$p'
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 488.3MiB
GC Policy rule#1:
 All:            false
 Keep Duration:  1440h0m0s
 Reserved Space: 5MiB
 Max Used Space: 10MiB
 Min Free Space: 1GiB
GC Policy rule#2:
 All:            false
 Reserved Space: 5MiB
 Max Used Space: 10MiB
 Min Free Space: 1GiB
GC Policy rule#3:
 All:            true
 Reserved Space: 5MiB
 Max Used Space: 10MiB
 Min Free Space: 1GiB
File#buildkitd.toml:
 > [worker]
 > [worker.oci]
 > gc = true
 > maxUsedSpace = '10MB'
 > minFreeSpace = '1GB'
 > reservedSpace = '5MB'
 > 
```

- Rules 1 to 3 took the three values. Rule 0 kept its 512 MB.
- `"5MB"` became `5MiB`: the same binary units as the prune flags. A value can also be a percentage of the disk, such as `"20%"` (from the docs).
- `File#buildkitd.toml` is the copy the builder was given. Buildx rewrote it when it stored it: sorted keys, single quotes, an empty `[worker]` table.

The timing test above used `gc-a2.toml`, the same file without the `minFreeSpace` line. GC took the cache from 25.38MB to 0B. The target was 10 MiB, and the `alpine` record alone is over it.

**Your own rules.** `[[worker.oci.gcpolicy]]` blocks replace all four default rules, and the global limits no longer apply to them (from the docs). Each block takes `all`, `filters`, `keepDuration`, `reservedSpace`, `maxUsedSpace` and `minFreeSpace`:

```console runnable
$ cat gc-b.toml
[worker.oci]
  gc = true

[[worker.oci.gcpolicy]]
  filters = ["type==source.local"]
  keepDuration = "10s"

[[worker.oci.gcpolicy]]
  all = true
  maxUsedSpace = "20MB"
$ docker buildx create --name gcb --buildkitd-config gc-b.toml --buildkitd-flags '--debug' --bootstrap 2>&1 | tail -1
gcb
$ docker buildx inspect gcb | sed -n '/GC Policy/,$p'
GC Policy rule#0:
 All:           false
 Filters:       type==source.local
 Keep Duration: 10s
GC Policy rule#1:
 All:            true
 Max Used Space: 20MiB
File#buildkitd.toml:
 > [worker]
 > [worker.oci]
 > gc = true
 > 
 > [[worker.oci.gcpolicy]]
 > filters = ['type==source.local']
 > keepDuration = '10s'
 > 
 > [[worker.oci.gcpolicy]]
 > all = true
 > maxUsedSpace = '20MB'
 > 
```

- Rule 0 has no limit, so it deletes every build context and Dockerfile record not used for 10 seconds.
- Rule 1 keeps the whole cache under 20 MiB.
- Filters are written in BuildKit's own syntax, with `==`. BuildKit reads them as written, so the value-less keys such as `mutable` or `private` work here.
- `keepDuration` takes a Go duration, or a plain number of seconds (from the source).

A build, then a failing build 70 seconds later to trigger a pass:

```console runnable
$ docker buildx build --builder gcb -q -f Dockerfile.big --build-arg X=2 . >/dev/null 2>&1; sleep 3; docker buildx du --builder gcb --format '{{.Type}}\t{{.Size}}\t{{.Description}}' | cut -c1-80
source.local	4.096kB	local source for context
source.local	8.192kB	local source for dockerfile
regular	3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /3
regular	3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /1
regular	3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /2
regular	3.011MB	mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /4
regular	13.33MB	pulled from docker.io/library/alpine:3.22@sha256:5291449c3df73ca
$ sleep 70; docker buildx build --builder gcb -q -f Dockerfile.big --build-arg X=2 --target=nosuch . 2>&1 | tail -1; sleep 3; docker buildx du --builder gcb --format '{{.Type}}\t{{.Size}}\t{{.LastUsedAt}}\t{{.Description}}' | cut -c1-90
ERROR: failed to build: failed to solve: target stage "nosuch" could not be found
source.local	8.192kB	3 seconds ago	local source for dockerfile
regular	3.011MB	About a minute ago	mount / from exec /bin/sh -c head -c 3000000 /dev/urand
regular	3.011MB	About a minute ago	mount / from exec /bin/sh -c head -c 3000000 /dev/urand
regular	13.33MB	About a minute ago	pulled from docker.io/library/alpine:3.22@sha256:529144
$ docker logs buildx_buildkit_gcb0 2>&1 | grep -E 'gc cleaned' | sed -E 's/^time="[^"]+" //'
level=debug msg="gc cleaned up 6033408 bytes"
```

- The failed build still ran a solve, which triggered a pass.
- Rule 0 deleted the context and the old Dockerfile record. The 8.192kB Dockerfile record left is the failed build's own, 3 seconds old.
- Rule 1 deleted two 3 MB layers, which brought the cache to 19.36 MB, under 20 MiB.
- 6,033,408 bytes is 4.096 kB + 8.192 kB + 2 × 3.011 MB.

**Turning it off.** `gc = false` gives a builder no rules at all, so only your prunes delete anything:

```console runnable
$ cat gc-c.toml
[worker.oci]
  gc = false
$ docker buildx create --name gcb --buildkitd-config gc-c.toml --bootstrap 2>&1 | tail -1
gcb
$ docker buildx inspect gcb | sed -n '/Labels/,$p' | grep -c 'GC Policy'
0
```

## Configuring the default builder: daemon.json

The `docker` driver's BuildKit lives in the Engine, so its GC settings are in `daemon.json`, under `builder.gc`. With Docker Desktop, edit them in **Settings > Docker Engine**. The Engine reads them when it starts (from the source, `config/builder.go` in Moby):

| Key | Meaning |
| --- | --- |
| `enabled` | `false` removes every rule. The default is `true` |
| `defaultReservedSpace`, `defaultMaxUsedSpace`, `defaultMinFreeSpace` | the three limits of the four default rules |
| `defaultKeepStorage` | deprecated, the same as `defaultReservedSpace` |
| `policy` | your own list of rules, which replaces the default rules |
| `policy[].all`, `policy[].filter` | as in `buildkitd.toml` |
| `policy[].reservedSpace`, `.maxUsedSpace`, `.minFreeSpace` | the limits of one rule |
| `policy[].keepStorage` | deprecated, the same as `reservedSpace` |

Each change below was written to the node's `daemon.json`, followed by a restart of the Engine and `docker buildx inspect default`. `sandbox-dockerd` is this course's helper that restarts the node's Engine.

**`defaultKeepStorage`**, the one setting in Docker Desktop's default `builder` section (with `20GB` there, from the docs):

```console runnable
$ jq .builder /etc/docker/daemon.json
{
  "gc": {
    "enabled": true,
    "defaultKeepStorage": "10GB"
  }
}
$ sudo sandbox-dockerd restart && g
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 1.382GiB
GC Policy rule#1:
 All:            false
 Keep Duration:  1440h0m0s
 Reserved Space: 10GiB
GC Policy rule#2:
 All:            false
 Reserved Space: 10GiB
GC Policy rule#3:
 All:            true
 Reserved Space: 10GiB
```

(`g` prints the `GC Policy` part of `docker buildx inspect default`.)

- `"10GB"` is 10 GiB, and rule 0's cap is 13.8% of it, 1.382GiB.
- As soon as any of the limits is set, the Engine stops working out the others from the disk (from the source). Rules 1 to 3 have only a reserved space, which on its own works as their maximum.

**All three limits:**

```console runnable
$ jq .builder /etc/docker/daemon.json
{
  "gc": {
    "defaultReservedSpace": "10GB",
    "defaultMaxUsedSpace": "50GB",
    "defaultMinFreeSpace": "20GB"
  }
}
$ sudo sandbox-dockerd restart && g
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 1.382GiB
GC Policy rule#1:
 All:            false
 Keep Duration:  1440h0m0s
 Reserved Space: 10GiB
 Max Used Space: 50GiB
 Min Free Space: 20GiB
…
GC Policy rule#3:
 All:            true
 Reserved Space: 10GiB
 Max Used Space: 50GiB
 Min Free Space: 20GiB
```

This is the safe way to tune the default builder: the four rules stay, with your limits.

### The docs' policy example stops garbage collection

The docs show what the default rules "resolve to" for a 20GB `defaultKeepStorage`, as a `policy` list. Here it is with 20GB, as printed there:

```console runnable
$ jq -c .builder.gc.policy[] /etc/docker/daemon.json
{"reservedSpace":"2.764GB","keepDuration":"48h","filter":["type=source.local,type=exec.cachemount,type=source.git.checkout"]}
{"reservedSpace":"20GB","keepDuration":["1440h"]}
{"reservedSpace":"20GB"}
{"reservedSpace":"20GB","all":true}
$ sudo sandbox-dockerd restart && g
GC Policy rule#0:
 All:            false
 Filters:        type==source.local,type=exec.cachemount,type=source.git.checkout
 Reserved Space: 2.764GiB
GC Policy rule#1:
 All:            false
 Filters:        
 Reserved Space: 20GiB
GC Policy rule#2:
 All:            false
 Filters:        
 Reserved Space: 20GiB
GC Policy rule#3:
 All:            true
 Filters:        
 Reserved Space: 20GiB
```

Two things went wrong, and the Engine said nothing about either.

- **There is no `keepDuration` in `daemon.json`.** A rule has only `all`, `filter` and the limits, so the field is ignored and no rule has a `Keep Duration`. Rule 1 no longer waits 60 days.
- **The filter cannot be parsed.** The Engine splits each filter item at its first `=`, and makes `==` of it: key `type`, value `source.local,type=exec.cachemount,type=source.git.checkout`. At the first GC pass, BuildKit fails on the second `=`:

```console runnable
$ docker build -q -t gc:1 . >/dev/null; sleep 3; sudo sandbox-dockerd logs 40 | grep -i "gc error" | sed -E "s/^time=\"[^\"]+\" //" | cut -c1-260
level=error msg="gc error: filters: parse error: [type==source.local,type >|=|< exec.cachemount,type=source.git.checkout]: unsupported operator \"=\": invalid argument\nfailed to parse prune filters [type==source.local,type=exec.cachemount,type=source.git.chec
```

A pass stops at the first rule that fails (from the source, `Prune` returns at the first error), so rules 1 to 3 never run either. With this example in `daemon.json`, the default builder has no garbage collection at all, and `docker buildx inspect` still lists four rules.

**What works instead:**

- **A keep duration** is an `until` filter. The Engine turns it into the rule's keep duration:

```console runnable
$ jq -c .builder.gc.policy[] /etc/docker/daemon.json
{"filter":["type=source.local","until=48h"],"maxUsedSpace":"512MB"}
{"filter":["until=1440h"],"reservedSpace":"20GB","maxUsedSpace":"50GB"}
{"reservedSpace":"20GB","maxUsedSpace":"50GB","all":true}
$ sudo sandbox-dockerd restart && g
GC Policy rule#0:
 All:            false
 Filters:        type==source.local
 Keep Duration:  48h0m0.00000525s
 Max Used Space: 512MiB
GC Policy rule#1:
 All:            false
 Filters:        
 Keep Duration:  1440h0m0.000000208s
 Reserved Space: 20GiB
 Max Used Space: 50GiB
GC Policy rule#2:
 All:            true
 Filters:        
 Reserved Space: 20GiB
 Max Used Space: 50GiB
```

The odd tails, like `0.00000525s`, come from how the Engine reads `until`. It takes the value as a point in time (48 hours ago) and then measures the time since then, which is a few microseconds more.

- **One value per key.** All the items of a rule's `filter` are joined into one filter, and every part must match. A key given twice stops the Engine from starting at all:

```console runnable
$ jq -c .builder.gc.policy[] /etc/docker/daemon.json
{"filter":["type=source.local","type=exec.cachemount"],"maxUsedSpace":"512MB"}
$ sudo sandbox-dockerd restart; sudo sandbox-dockerd logs 5 | grep -iE "error|fail" | sed -E "s/^time=\"[^\"]+\" //" | cut -c1-200
dockerd exited as it started, three times. See: sandbox-dockerd logs
…
level=info msg="Daemon shutdown complete" error="error initializing buildkit: error creating buildkit instance: filters expect only one value"
error initializing buildkit: error creating buildkit instance: filters expect only one value
```

So `daemon.json` cannot say "contexts or cache mounts" in one rule the way the built-in rule 0 does. Write one rule per type.

- **A single `=`.** The docs' note is right: `daemon.json` takes `type=source.local` where `buildkitd.toml` takes `type==source.local`. Writing `==` gives `type===source.local`, which BuildKit refuses at every pass, as the `docker buildx prune` above showed:

```console runnable
$ jq -c .builder.gc.policy[] /etc/docker/daemon.json
{"filter":["type==source.local"],"maxUsedSpace":"512MB"}
$ sudo sandbox-dockerd restart && g
GC Policy rule#0:
 All:            false
 Filters:        type===source.local
 Max Used Space: 512MiB
```

- **No value-less keys.** The same note's `shared=true` and `private=true` become `shared==true` and `private==true`. That is the string `--filter shared=true` sent in the filters section, which matched nothing.

**Turning it off:**

```console runnable
$ jq -c .builder /etc/docker/daemon.json
{"gc":{"enabled":false}}
$ sudo sandbox-dockerd restart && docker buildx inspect default | grep -c 'GC Policy'
0
```

The node's `daemon.json` was then put back:

```console runnable
$ sudo sandbox-dockerd config-reset; jq -c . /etc/docker/daemon.json; docker buildx inspect default | grep -A4 "rule#0"
{"hosts":["unix:///var/run/docker.sock"],"registry-mirrors":["http://mirror:5000"]}
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 2.96GiB
```

```quiz
id: daemon-keepduration
question: "You put `{\"reservedSpace\": \"20GB\", \"keepDuration\": \"720h\"}` in `builder.gc.policy` of `daemon.json`. What does the rule do?"
options:
  - Deletes records unused for 30 days while the cache is over 20 GB
  - The Engine refuses to start
  - text: "Deletes records of any age while the cache is over 20 GiB: `keepDuration` is not a `daemon.json` field and is ignored"
    correct: true
  - Deletes nothing, because 720h is too long
explain: "`daemon.json` rules have `all`, `filter` and the three limits. A keep duration is written as a filter, `\"filter\": [\"until=720h\"]`."
```

```quiz
id: gc-timing
question: "A container builder's rules allow 10 MB, and a build leaves 25 MB. When is the cache brought under 10 MB?"
options:
  - As the build writes each layer
  - Right after the build, before the command returns
  - text: At the next garbage collection pass, within about a minute after the build
    correct: true
  - Only when you run `docker buildx prune`
explain: "GC runs one second after each build and at most once a minute. The run started during the build finds its records in use, and the next one, a minute later, deletes them."
```

```command
id: prune-old
question: "Delete, without a prompt, every build cache record of the selected builder that has not been used in the last 24 hours, including frontend and shared records."
accept:
  - docker buildx prune -af --filter until=24h
  - docker buildx prune -a -f --filter until=24h
  - docker buildx prune --all --force --filter until=24h
pattern: '^docker buildx prune (-af|-fa|-a -f|-f -a|--all --force|--force --all|--all -f|-f --all|-a --force|--force -a) --filter[ =]until=24h$'
```

```mistakes
- **Expecting a plain prune to empty the cache.** It skips frontend, internal and shared records. Use `--all`, or remove the images first.
- **Passing `id=` a few characters that match several records.** `id` is a regular expression. Check with `docker buildx du --filter id=…` first.
- **Using `shared`, `private`, `mutable`, `immutable` or `inuse` from Buildx.** They cannot be written as `KEY=VALUE`. Read the `.Shared` and `.Mutable` fields with `--format`.
- **Giving `--reserved-space` alone** and expecting it to protect the cache. On its own it is the target size.
- **Reading `5mb` as 5,000,000 bytes.** Every limit is binary: 5 MiB.
- **Copying the docs' `policy` example into `daemon.json`.** Its filter string breaks every GC pass, and its `keepDuration` is ignored.
- **Writing `type==…` in `daemon.json`**, or `type=…` in `buildkitd.toml`. The Engine adds the second `=`; BuildKit does not.
- **Expecting limits to hold during a build.** GC runs after builds, at most once a minute.
```

## Practice

```task
id: tidy-builder
title: A builder with two rules
goal: |
  Create a `docker-container` builder named `tidy`, started, whose garbage collection has **exactly two rules**, in this order:

  1. delete build contexts (`source.local` records) not used for **1 hour**;
  2. keep **all** of the cache, shared and internal records included, under **1 GiB**.

  Write the configuration to `~/lab/gc/tidy.toml`. Leave `default` as the selected builder.
hints:
  - "Two `[[worker.oci.gcpolicy]]` blocks: one with `filters = [\"type==source.local\"]` and `keepDuration = \"1h\"`, one with `all = true` and `maxUsedSpace = \"1GB\"`."
  - "`docker buildx create --name tidy --driver docker-container --buildkitd-config ~/lab/gc/tidy.toml --bootstrap`"
setup: |
  docker buildx rm tidy >/dev/null 2>&1; docker buildx use default
  mkdir -p /home/learner/lab/gc
checks:
  - name: tidy uses the docker-container driver and is running
    run: docker buildx inspect tidy | awk '/^Driver:/{d=$2} /^Status:/{s=$2} END{print d, s}'
    expect: docker-container running
  - name: tidy has exactly two rules
    run: docker buildx inspect tidy | grep -c '^GC Policy rule'
    expect: "2"
  - name: Rule 0 deletes build contexts unused for 1 hour
    run: docker buildx inspect tidy | awk '/^GC Policy rule#0/{f=1;next} /^GC Policy rule#1/{f=0} f' | tr -s ' ' | sed 's/^ //' | grep -E '^(All|Filters|Keep Duration):' | paste -sd ';' -
    expect: "All: false;Filters: type==source.local;Keep Duration: 1h0m0s"
  - name: Rule 1 keeps all of the cache under 1 GiB
    run: docker buildx inspect tidy | awk '/^GC Policy rule#1/{f=1;next} /^[A-Z]/{f=0} f' | tr -s ' ' | sed 's/^ //' | grep -E '^(All|Max Used Space):' | paste -sd ';' -
    expect: "All: true;Max Used Space: 1GiB"
  - name: default is still the selected builder
    run: docker buildx inspect | awk '/^Name:/{print $2; exit}'
    expect: default
solution: |
  cat > /home/learner/lab/gc/tidy.toml <<'EOF'
  [worker.oci]
    gc = true

  [[worker.oci.gcpolicy]]
    filters = ["type==source.local"]
    keepDuration = "1h"

  [[worker.oci.gcpolicy]]
    all = true
    maxUsedSpace = "1GB"
  EOF
  docker buildx create --name tidy --driver docker-container --buildkitd-config /home/learner/lab/gc/tidy.toml --bootstrap
```

```task
id: cap-cache
title: What a plain prune is allowed to take
goal: |
  The button below empties the default builder's cache and builds `~/lab/gc/Dockerfile.big` with `-o type=cacheonly`, so the build leaves cache records and no image: `alpine:3.22` and four 3 MB layers on top of it, **seven records** in all.

  Run **one** prune, without `--all`, that takes everything it is allowed to take. All five `regular` records must survive it.
hints:
  - "A prune without `--all` skips shared records, and under this host's containerd image store every committed layer is shared."
  - "That leaves the two `source.local` records as the only ones it may take."
  - "`docker buildx prune -f`"
setup: |
  docker buildx use default
  mkdir -p /home/learner/lab/gc && cd /home/learner/lab/gc
  printf 'FROM alpine:3.22\nRUN head -c 3000000 /dev/urandom > /1\nRUN head -c 3000000 /dev/urandom > /2\nRUN head -c 3000000 /dev/urandom > /3\nRUN head -c 3000000 /dev/urandom > /4\n' > Dockerfile.big
  docker pull -q alpine:3.22 >/dev/null 2>&1
  docker buildx prune -af >/dev/null
  docker build -q -f Dockerfile.big --build-arg X=$(cat /proc/sys/kernel/random/uuid) --no-cache -o type=cacheonly . >/dev/null 2>&1
  cd ~
checks:
  - name: Neither source.local record is left
    run: docker buildx du --format '{{.Type}}' | grep -c '^source.local$'
    expect: "0"
  - name: All five committed layers are still there
    run: docker buildx du --format '{{.Type}}' | grep -c '^regular$'
    expect: "5"
solution: |
  docker buildx prune -f
```
