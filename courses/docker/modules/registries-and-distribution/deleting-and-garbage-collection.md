---
id: deleting-and-garbage-collection
title: Deleting images and reclaiming space
summary: "A registry that receives a build from every commit fills its disk. Read the links a repository stores, delete by tag and by digest and see which links go, find a deleted image's layers still served, and delete a blob. Run garbage-collect dry and for real, line by line, with the registry stopped, and see why an index's manifests survive until --delete-untagged, which can also leave a shared manifest without its layer links. Compare crane and skopeo deletes in the access log, freeze a registry in read-only mode (and the variable that panics), and read upload purging."
minutes: 35
objectives:
  - Read the links a repository stores, and predict which a delete by tag, by digest or of a blob removes
  - Run garbage-collect safely, with a dry run first and the registry stopped or read-only, and read every line it prints
  - Explain why an index's manifests survive until --delete-untagged, and when that flag leaves a manifest without its blobs
  - Put a registry in read-only maintenance mode, and configure upload purging without a panic
sources:
  - title: "Distribution: garbage collection"
    url: https://distribution.github.io/distribution/about/garbage-collection/
  - title: "Distribution configuration: storage"
    url: https://distribution.github.io/distribution/about/configuration/#storage
  - title: "OCI Distribution specification: content management"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md#content-management
resources:
  - title: "crane delete"
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/doc/crane_delete.md
    kind: reference
    note: "Sends DELETE for the reference as given: a tag deletes the tag."
  - title: "skopeo delete"
    url: https://github.com/podman-container-tools/skopeo/blob/main/docs/skopeo-delete.1.md
    kind: reference
    note: "Resolves the reference and deletes its digest, with every tag on it."
  - title: Harbor tag retention
    url: https://goharbor.io/docs/main/working-with-projects/working-with-images/create-tag-retention-rules/
    kind: docs
    note: "Retention rules in a registry product, for comparison with a script."
---
## Two steps

A registry that receives an image from every commit fills its disk, and nothing in it ever expires on its own. Removing content takes two steps, and only the second frees space:

1. **Delete manifests** through the API. The image disappears from tag lists and pulls. Its layers stay, because another manifest might use them.
2. **Collect garbage**: a separate command marks every blob that some manifest still uses, and deletes the rest.

The docs define the second step: "In the context of the registry, garbage collection is the process of removing blobs from the filesystem when they are no longer referenced by a manifest. Blobs can include both layers and manifests." They also give a second reason for it besides disk space: "garbage collection can be a security consideration, when it is desirable to ensure that certain layers no longer exist on the filesystem" (from the docs, *Garbage collection*).

The registry for this lesson runs on node1 with its storage in the volume `gcdata`. It holds:

- **`team/app`**: tag `1`, and two dev builds `dev-1` and `dev-2`, each with an 8 MB layer of random bytes. All three were built with BuildKit and pushed with their attestations, so each tag is an **index**.
- **`lab/c`**: `busybox` under the tags `1`, `2` and `latest`, all the same manifest.
- **`lab/e`** and **`lab/f`**: `busybox` again, tags `1` and `2`.
- **`lab/d`**: tag `1` was pushed as `busybox`, then pushed again as `alpine:3.22`. The busybox manifest is still in the repository, with no tag.

Deletes must be switched on, with `storage.delete.enabled`. The configuration in `registry:3` does it:

```console runnable
$ docker exec registry cat /etc/distribution/config.yml
version: 0.1
log:
  level: debug
  fields:
    service: registry
    environment: development
storage:
    delete:
      enabled: true
    cache:
        blobdescriptor: inmemory
    filesystem:
        rootdirectory: /var/lib/registry
    tag:
      concurrencylimit: 5
http:
    addr: :5000
    debug:
        addr: :5001
        prometheus:
            enabled: true
            path: /metrics
health:
  storagedriver:
    enabled: true
    interval: 10s
    threshold: 3
```

The `delete` block under `storage` is the switch. The rest is the default configuration that *Running a registry* read line by line. The starting point:

```console runnable
$ docker exec registry du -sh /var/lib/registry; curl -s localhost:5000/v2/_catalog; for r in lab/c lab/d team/app; do curl -s localhost:5000/v2/$r/tags/list; done
22.1M	/var/lib/registry
{"repositories":["lab/c","lab/d","lab/e","lab/f","team/app"]}
{"name":"lab/c","tags":["1","2","latest"]}
{"name":"lab/d","tags":["1"]}
{"name":"team/app","tags":["1","dev-1","dev-2"]}
```

22.1 MB on disk, five repositories, and the tags listed above.

## What a repository stores

A repository holds **links**, small files that each contain a digest. The blobs themselves are stored once for the whole registry, under `blobs/`, as *Running a registry* showed. `lab/c`:

```console runnable
$ docker exec registry sh -c 'cd /var/lib/registry/docker/registry/v2/repositories/lab/c && find . -type f | sort'
./_layers/sha256/55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07/link
./_layers/sha256/d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927/link
./_manifests/revisions/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
./_manifests/tags/1/current/link
./_manifests/tags/1/index/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
./_manifests/tags/2/current/link
./_manifests/tags/2/index/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
./_manifests/tags/latest/current/link
./_manifests/tags/latest/index/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
```

- **`_layers/sha256/<digest>/link`**: one per blob the repository may serve, here busybox's layer `55d2dadd…` and its config `d2482869…`.
- **`_manifests/revisions/sha256/<digest>/link`**: one per manifest in the repository, here `365a051f…`.
- **`_manifests/tags/<tag>/current/link`**: the digest the tag points to now.
- **`_manifests/tags/<tag>/index/sha256/<digest>/link`**: every digest the tag has ever pointed to. Three tags on one manifest give three `index` entries for the same digest.

Deleting through the API removes links. Garbage collection removes blobs.

## Deleting manifests

A registry with deletes switched off refuses before it looks for anything. A second registry, with `REGISTRY_STORAGE_DELETE_ENABLED=false`, on port 5002:

```console runnable
$ docker run -d --name nodel -p 5002:5000 -e REGISTRY_STORAGE_DELETE_ENABLED=false registry:3 >/dev/null; sleep 2; curl -s -w ' %{http_code}\n' -X DELETE localhost:5002/v2/x/y/manifests/sha256:0000000000000000000000000000000000000000000000000000000000000000; curl -s -w ' %{http_code}\n' -X DELETE localhost:5002/v2/x/y/manifests/1; docker rm -f -v nodel >/dev/null
{"errors":[{"code":"UNSUPPORTED","message":"The operation is unsupported."}]}
 405
{"errors":[{"code":"UNSUPPORTED","message":"The operation is unsupported."}]}
 405
```

**`UNSUPPORTED`** and **`405`**, for a digest that doesn't exist and for a tag. The spec allows either `400` or `405` here: "If manifest deletion is disabled, the registry MUST respond with either a `400 Bad Request` or a `405 Method Not Allowed`" (from the spec). The handler checks the setting first (from the source, `registry/handlers/manifests.go` in Distribution v3.1.2):

```go
func (imh *manifestHandler) DeleteManifest(w http.ResponseWriter, r *http.Request) {
	dcontext.GetLogger(imh).Debug("DeleteImageManifest")

	if imh.App.isCache {
		imh.Errors = append(imh.Errors, errcode.ErrorCodeUnsupported)
		return
	}

	if !imh.App.deleteEnabled {
		imh.Errors = append(imh.Errors, errcode.ErrorCodeUnsupported)
		return
	}
```

`isCache` is the pull-through cache of *Pull-through caches*, which refuses deletes the same way.

A `DELETE` names a tag or a digest, and the two do different things. **By tag**:

```console runnable
$ curl -si -X DELETE localhost:5000/v2/lab/c/manifests/2 | tr -d '\r' | head -1; curl -s localhost:5000/v2/lab/c/tags/list; docker exec registry sh -c 'cd /var/lib/registry/docker/registry/v2/repositories/lab/c/_manifests && find . -type f | sort'
HTTP/1.1 202 Accepted
{"name":"lab/c","tags":["1","latest"]}
./revisions/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
./tags/1/current/link
./tags/1/index/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
./tags/latest/current/link
./tags/latest/index/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
```

- **`202 Accepted`**, and tag `2` is gone from the list.
- On disk, the `tags/2` directory is gone. The revision link stays, and so do tags `1` and `latest`: the manifest is untouched.

The handler calls `Untag` and stops there:

```go
	if imh.Tag != "" {
		dcontext.GetLogger(imh).Debug("DeleteImageTag")
		tagService := imh.Repository.Tags(imh.Context)
		if err := tagService.Untag(imh.Context, imh.Tag); err != nil {
			if errors.Is(err, distribution.ErrUnsupported) {
				imh.Errors = append(imh.Errors, errcode.ErrorCodeUnsupported.WithDetail(err))
				return
			}
			switch err.(type) {
			case distribution.ErrTagUnknown, driver.PathNotFoundError:
				imh.Errors = append(imh.Errors, errcode.ErrorCodeManifestUnknown.WithDetail(err))
			default:
				imh.Errors = append(imh.Errors, errcode.ErrorCodeUnknown.WithDetail(err))
			}
			return
		}
		w.WriteHeader(http.StatusAccepted)
		return
	}
```

The spec has this request: "To delete a tag, perform a `DELETE` request to a path in the following format: `/v2/<name>/manifests/<tag>`" (from the spec, *Deleting tags*). Not every registry implements it. **By digest**:

```console runnable
$ D=$(curl -sI $(cat accept.txt) localhost:5000/v2/lab/c/manifests/1 | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" {print $2}'); echo $D > d.txt; echo $D; curl -si -X DELETE localhost:5000/v2/lab/c/manifests/$D | tr -d '\r' | head -1; curl -s localhost:5000/v2/lab/c/tags/list; docker exec registry sh -c 'cd /var/lib/registry/docker/registry/v2/repositories/lab/c && find . -type f | sort'
sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
HTTP/1.1 202 Accepted
{"name":"lab/c","tags":[]}
./_layers/sha256/55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07/link
./_layers/sha256/d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927/link
```

- The `HEAD` resolves tag `1` to **`365a051f…`**, which is saved to `d.txt` for the next command.
- **`202 Accepted`**, and the tag list is now **empty**: `1` and `latest` went too.
- On disk, only the two `_layers` links are left. The revision link and both remaining tag directories are gone.

After deleting the revision, the handler finds every tag whose current link is that digest and untags each one:

```go
	tagService := imh.Repository.Tags(imh)
	referencedTags, err := tagService.Lookup(imh, v1.Descriptor{Digest: imh.Digest})
	if err != nil {
		imh.Errors = append(imh.Errors, err)
		return
	}

	var (
		errs []error
		mu   sync.Mutex
	)
	g := errgroup.Group{}
	g.SetLimit(storage.DefaultConcurrencyLimit)
	for _, tag := range referencedTags {

		g.Go(func() error {
			if err := tagService.Untag(imh, tag); err != nil {
				mu.Lock()
				errs = append(errs, err)
				mu.Unlock()
			}
			return nil
		})
	}
	_ = g.Wait() // imh will record all errors, so ignore the error of Wait()
	imh.Errors = errs
```

So a delete by digest removes the image under all its names. The requests that follow:

```console runnable
$ D=$(cat d.txt); curl -s -w ' %{http_code}\n' $(cat accept.txt) localhost:5000/v2/lab/c/manifests/$D; curl -s -w ' %{http_code}\n' -X DELETE localhost:5000/v2/lab/c/manifests/$D; curl -s -w ' %{http_code}\n' -X DELETE localhost:5000/v2/lab/c/manifests/9; curl -s localhost:5000/v2/_catalog
{"errors":[{"code":"MANIFEST_UNKNOWN","message":"manifest unknown","detail":"unknown manifest name=lab/c revision=sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83"}]}
 404
{"errors":[{"code":"MANIFEST_UNKNOWN","message":"manifest unknown"}]}
 404
{"errors":[{"code":"MANIFEST_UNKNOWN","message":"manifest unknown","detail":"filesystem: Path not found: /docker/registry/v2/repositories/lab/c/_manifests/tags/9"}]}
 404
{"repositories":["lab/c","lab/d","lab/e","lab/f","team/app"]}
```

- **`GET` by digest**: **`MANIFEST_UNKNOWN`**, `404`, with the detail `unknown manifest name=lab/c revision=sha256:365a…`. "Once deleted, a `GET` to `/v2/<name>/manifests/<digest>` and any tag pointing to that digest will return a 404" (from the spec).
- **The same `DELETE` again**: `MANIFEST_UNKNOWN`, `404`, no detail.
- **`DELETE` of tag `9`**, which never existed: `MANIFEST_UNKNOWN`, and the detail gives the storage path, `filesystem: Path not found: /docker/registry/v2/repositories/lab/c/_manifests/tags/9`.
- **The catalog** still lists `lab/c`. An empty repository stays: the API has no request that deletes a repository, and `registry:3` keeps its `_layers` directory.

```quiz
id: delete-digest
question: "`team/api:2.4.1`, `team/api:2.4` and `team/api:latest` are the same image. You DELETE `/v2/team/api/manifests/<its digest>`. What is left?"
options:
  - text: "None of the three tags"
    correct: true
  - text: "2.4 and latest: only the tag you looked up is deleted"
    why: "A delete by digest removes the manifest and every tag that points to it."
  - text: "All three, until garbage collection runs"
    why: "Tags go at once; garbage collection is about blobs."
explain: "Delete by digest when you mean the image; delete by tag, where the registry supports it, when you mean one name."
```

## Blobs after a delete

The manifest of `lab/c` is gone, and its `_layers` links are not. The busybox layer, by digest, from `lab/c` and from `lab/e`:

```console runnable
$ L=$(crane manifest --insecure localhost:5000/lab/e:1 | jq -r '.layers[0].digest'); echo $L > l.txt; for r in lab/c lab/e; do curl -s -o /dev/null -w "$r %{http_code}\n" -I localhost:5000/v2/$r/blobs/$L; done
lab/c 200
lab/e 200
```

**`200`** from both. A deleted image's layers can still be downloaded from its repository by anyone who knows their digests, until garbage collection removes the links. A blob can also be deleted directly, with end-10 of the API:

```console runnable
$ L=$(cat l.txt); curl -s -o /dev/null -w '%{http_code}\n' -X DELETE localhost:5000/v2/lab/c/blobs/$L; for r in lab/c lab/e; do curl -s -o /dev/null -w "$r %{http_code}\n" -I localhost:5000/v2/$r/blobs/$L; done; docker exec registry ls -l /var/lib/registry/docker/registry/v2/blobs/sha256/$(echo $L | cut -c8-9)/${L#sha256:}
202
lab/c 404
lab/e 200
total 1872
-rw-r--r--    1 root     root       1915390 Oct  5 04:31 data
```

- **`202`** for the `DELETE`.
- **`lab/c 404`**, **`lab/e 200`**: the delete removed `lab/c`'s link only.
- The `data` file, **1915390** bytes, is still on disk under `blobs/`.

The blob store's `Delete` only clears the link (from the source, `registry/storage/linkedblobstore.go`):

```go
func (lbs *linkedBlobStore) Delete(ctx context.Context, dgst digest.Digest) error {
	if !lbs.deleteEnabled {
		return distribution.ErrUnsupported
	}

	// Ensure the blob is available for deletion
	_, err := lbs.blobAccessController.Stat(ctx, dgst)
	if err != nil {
		return err
	}

	err = lbs.blobAccessController.Clear(ctx, dgst)
	if err != nil {
		return err
	}

	return nil
}
```

The docs say the same of both kinds of delete: "This API removes references to the target and makes them eligible for garbage collection. It also makes them unable to be read via the API" (from the docs).

```quiz
id: deleted-but-served
question: "You deleted `team/app:leaky` by digest because a layer contained a secret. Can someone who saved the layer's digest still download it from `team/app`?"
options:
  - text: "Yes, until garbage collection removes the repository's link to it (or you DELETE the blob)"
    correct: true
  - text: "No, deleting the manifest deletes its layers"
    why: "The manifest delete removes the revision and tag links; the `_layers` links stay, and the layer is still served."
  - text: "No, blobs are only served through a manifest"
    why: "`GET /v2/<name>/blobs/<digest>` needs only the repository's link, not a manifest."
explain: "Delete the manifest, then run garbage collection, or delete the blob in each repository too."
```

Now the two dev builds, by the digests of their indexes:

```console runnable
$ for t in dev-1 dev-2; do D=$(curl -sI $(cat accept.txt) localhost:5000/v2/team/app/manifests/$t | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" {print $2}'); curl -s -o /dev/null -w "$t $D %{http_code}\n" -X DELETE localhost:5000/v2/team/app/manifests/$D; done; curl -s localhost:5000/v2/team/app/tags/list; docker exec registry du -sh /var/lib/registry
dev-1 sha256:4a3259e850827dc6ed96dcf92f9bc05a9a8a9bed545b14701446e8433e342d2e 202
dev-2 sha256:efb9211a7207875a999638ce9d33611a630bbc987e9beb2fcf98ceab923260ef 202
{"name":"team/app","tags":["1"]}
21.9M	/var/lib/registry
```

- **`202`** for each. The `Accept` headers come from `accept.txt`, which lists the four manifest types; with the index type among them, the `HEAD` gives the index's digest.
- Only tag **`1`** is left.
- **21.9M**: 0.2 MB less. `du` counts directories, and the links and their directories are what went. The 8 MB layers are all still there.

## Garbage collection

The collector is the `registry` binary's second command:

```console runnable
$ docker exec registry registry garbage-collect --help
`garbage-collect` deletes layers not referenced by any manifests

Usage:
  registry garbage-collect <config> [flags]

Flags:
  -m, --delete-untagged   delete manifests that are not currently referenced via tag
  -d, --dry-run           do everything except remove the blobs
  -h, --help              help for garbage-collect
  -q, --quiet             silence output
```

- **`--dry-run`** (`-d`): do everything except delete. Note that it also skips deleting manifests and layer links, not only blobs.
- **`--delete-untagged`** (`-m`): also delete manifests that no tag points to, the next section.
- **`--quiet`** (`-q`): print nothing.
- **`<config>`**: the same configuration file the registry runs with, so the collector finds the same storage.

The docs describe the two phases:

> Garbage collection runs in two phases. First, in the 'mark' phase, the process scans all the manifests in the registry. From these manifests, it constructs a set of content address digests. This set is the 'mark set' and denotes the set of blobs to *not* delete. Secondly, in the 'sweep' phase, the process scans all the blobs and if a blob's content address digest is not in the mark set, the process deletes it.

A dry run, inside the running registry, which is safe because it changes nothing:

```console runnable
$ docker exec registry registry garbage-collect --dry-run /etc/distribution/config.yml 2>/dev/null
lab/c
lab/d
lab/d: marking manifest sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
lab/d: marking blob sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
lab/d: marking blob sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
lab/d: marking manifest sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
lab/d: marking blob sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927
lab/d: marking blob sha256:55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07
lab/e
lab/e: marking manifest sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
lab/f
lab/f: marking manifest sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
team/app
team/app: marking manifest sha256:01a8e1a9b5689bab13dcd29df3ccfbcfa03455e73496f679387a58ee83081a1d
team/app: marking blob sha256:60e47ca81ef96bcf92c13a1d0ca6187967266e5f5fcc8e15bb7605e29a2a9308
team/app: marking blob sha256:b266244b9c6e6cd1fc39e9ef9a2229627b03c2b225fa02650ae9f3f36a036a98
team/app: marking manifest sha256:0af3e8f0f8a18c4fb341dbb333e6d64daff06471c8fac2ec00e13b5ebe145f92
team/app: marking blob sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a
team/app: marking blob sha256:d326d4a583191b834d8f571030190eefd4e3c3e8fc82fefc43c34b39f8fa5426
team/app: marking manifest sha256:102350463cf864306e7a58e0819f2b017cf4a28e93e1d13f63f30438c7073886
team/app: marking blob sha256:0de12f681b5059cd083ef0b6fd6c9c86b50d3a449c394ff7c1b8e9f7fcdfe98b
team/app: marking manifest sha256:6608a63f315f543c993e080ca85429ae5bdaeda091f9e378133c54503d1623d5
team/app: marking blob sha256:f40f8db0dd550ee4587afa8db43d7fdabb0c13fca7a89b04ede922e6a09ce84e
team/app: marking blob sha256:018272538fd225525e7bf50a89285c0a65449db54bc2495ae1cfc8e9e9434252
team/app: marking manifest sha256:6bb9d20d57bffc4d4ad653f324b6d9ab58ae6fdb612e758a8673e4169f5fc303
team/app: marking blob sha256:473ac6e01f8e8dc93663a542605a4f0a86a1d37c5ff36382b3d2d803e7860d4a
team/app: marking manifest sha256:719e6c3b11a7694c005bac022ee43489f3e5b41e1ea5fd2acdf62f37e888d288
team/app: marking manifest sha256:c0633eb9d1896baba697a8ad7bf4e23fc64d9300472b7d0f7d6fe82836e86076
team/app: marking blob sha256:779c828a5da37fc11ebac8e2677da74485f5878b4d53aeb01dfa65729f80c0e6
team/app: marking blob sha256:22dbf9f784885ef241bdce2647a66a57273253bdd406d327b60ac9a7e5463257

23 blobs marked, 2 blobs and 0 manifests eligible for deletion
blob eligible for deletion: sha256:4a3259e850827dc6ed96dcf92f9bc05a9a8a9bed545b14701446e8433e342d2e
blob eligible for deletion: sha256:efb9211a7207875a999638ce9d33611a630bbc987e9beb2fcf98ceab923260ef
lab/c: layer link eligible for deletion: sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927
```

- **A repository's name** on a line of its own starts its part of the walk, in alphabetical order.
- **`lab/c`** prints nothing more: it has no manifests left.
- **`lab/d: marking manifest sha256:2e1a…`**: alpine, tag `1`, then its config and layer. Then **`365a051f…`**, the busybox manifest with no tag, and its two blobs. Without `--delete-untagged`, every manifest in the repository is marked, tagged or not.
- **`lab/e`** and **`lab/f`** mark `365a051f…` too, but print no blob lines: a blob is printed only the first time it is marked.
- **`team/app`** marks **seven** manifests: tag `1`'s index and the two manifests in it, and the four manifests of the dev indexes, which are still revisions in the repository although their indexes are gone.
- **`23 blobs marked, 2 blobs and 0 manifests eligible for deletion`**: the two blobs are `4a3259…` and `efb921…`, the dev indexes deleted above. Manifests are blobs too.
- **`lab/c: layer link eligible for deletion: sha256:d2482869…`**: `lab/c`'s last link, to busybox's config. It will be removed, though the blob itself stays, since `lab/d` marked it.

The mark phase, with the `--delete-untagged` branch (from the source, `registry/storage/garbagecollect.go`):

```go
		err = manifestEnumerator.Enumerate(ctx, func(dgst digest.Digest) error {
			if opts.RemoveUntagged {
				// fetch all tags where this manifest is the latest one
				tags, err := repository.Tags(ctx).Lookup(ctx, v1.Descriptor{Digest: dgst})
				if err != nil {
					return fmt.Errorf("failed to retrieve tags for digest %v: %v", dgst, err)
				}
				if len(tags) == 0 {
					// fetch all tags from repository
					// all of these tags could contain manifest in history
					// which means that we need check (and delete) those references when deleting manifest
					allTags, err := repository.Tags(ctx).All(ctx)
					if err != nil {
						if _, ok := err.(distribution.ErrRepositoryUnknown); ok {
							if !opts.Quiet {
								emit("manifest tags path of repository %s does not exist", repoName)
							}
							return nil
						}
						return fmt.Errorf("failed to retrieve tags %v", err)
					}
					manifestArr = append(manifestArr, ManifestDel{Name: repoName, Digest: dgst, Tags: allTags})
					return nil
				}
			}
			// Mark the manifest's blob
			if !opts.Quiet {
				emit("%s: marking manifest %s ", repoName, dgst)
			}
			markSet[dgst] = struct{}{}

			return markManifestReferences(dgst, manifestService, ctx, func(d digest.Digest) bool {
				_, marked := markSet[d]
				if !marked {
					markSet[d] = struct{}{}
					if !opts.Quiet {
						emit("%s: marking blob %s", repoName, d)
					}
				}
				return marked
			})
		})
```

And the layer links, checked per repository right after its manifests:

```go
		var deleteLayers []digest.Digest
		err = layerEnumerator.Enumerate(ctx, func(dgst digest.Digest) error {
			if _, ok := markSet[dgst]; !ok {
				deleteLayers = append(deleteLayers, dgst)
			}
			return nil
		})
		if len(deleteLayers) > 0 {
			deleteLayerSet[repoName] = deleteLayers
		}
```

The output goes to standard output with `fmt.Printf`. Standard error gets the registry's log:

```console runnable
$ docker exec registry registry garbage-collect --dry-run /etc/distribution/config.yml 2>&1 >/dev/null | cut -c1-160 | head -3
time="2026-10-05T04:31:05.937830589Z" level=debug msg="using \"text\" logging formatter"
time="2026-10-05T04:31:05.938426922Z" level=debug msg="(*manifestStore).Get" environment=development go.version=go1.26.8 instance.id=01a10a54-66d1-7d45-894f-f9f
time="2026-10-05T04:31:05.938494214Z" level=debug msg="(*ocischemaManifestHandler).Unmarshal" environment=development go.version=go1.26.8 instance.id=01a10a54-6
```

`level=debug` lines, because the default configuration logs at `debug`. The docs say "Running with a log level of `info` gives a clear indication of items eligible for deletion"; the summary and the `eligible` lines print at any level, and `2>/dev/null` hides the rest.

The collector must not run while clients push. The docs:

> **Note**: You should ensure that the registry is in read-only mode or not running at all. If you were to upload an image while garbage collection is running, there is the risk that the image's layers are mistakenly deleted leading to a corrupted image.

A push uploads its blobs first and its manifest last. Between the two, the new blobs belong to no manifest, so a collector running then deletes them, and the manifest that arrives next names blobs that are gone. Stop the registry, collect in a one-off container that shares its volume, and start it again:

```console runnable
$ docker stop registry >/dev/null; docker run --rm --volumes-from registry registry:3 garbage-collect /etc/distribution/config.yml 2>/dev/null | grep -e 'marked' -e 'layer link'; docker start registry >/dev/null; docker exec registry du -sh /var/lib/registry
23 blobs marked, 2 blobs and 0 manifests eligible for deletion
lab/c: layer link eligible for deletion: sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927
21.9M	/var/lib/registry
```

- **`--volumes-from registry`** mounts the stopped container's volume at the same path, and the image brings the same `/etc/distribution/config.yml`. The image's entrypoint passes `garbage-collect` on to the `registry` binary.
- The two index blobs went, and `lab/c`'s link. **21.9M**: the 8 MB layers are still there, used by the dev builds' manifests.

## Indexes and --delete-untagged

```diagram registry-mark-and-sweep
The collector marks what tags reach. Deleting a tag's index leaves its children, untagged; only --delete-untagged sweeps them and their layers.
```

Deleting an index removed the index and nothing it lists. Its children are manifests of their own, still in the repository, and a plain collection marks every manifest it finds. `--delete-untagged` marks only manifests that a tag reaches, directly or through an index. A dry run, with the `marking` lines filtered out:

```console runnable
$ docker exec registry registry garbage-collect --dry-run --delete-untagged /etc/distribution/config.yml 2>/dev/null | grep -v marking
lab/c
lab/d
lab/e
lab/f
team/app
manifest eligible for deletion: {team/app sha256:01a8e1a9b5689bab13dcd29df3ccfbcfa03455e73496f679387a58ee83081a1d [1]}
manifest eligible for deletion: {team/app sha256:0af3e8f0f8a18c4fb341dbb333e6d64daff06471c8fac2ec00e13b5ebe145f92 [1]}
manifest eligible for deletion: {team/app sha256:6bb9d20d57bffc4d4ad653f324b6d9ab58ae6fdb612e758a8673e4169f5fc303 [1]}
manifest eligible for deletion: {team/app sha256:c0633eb9d1896baba697a8ad7bf4e23fc64d9300472b7d0f7d6fe82836e86076 [1]}

13 blobs marked, 10 blobs and 4 manifests eligible for deletion
blob eligible for deletion: sha256:22dbf9f784885ef241bdce2647a66a57273253bdd406d327b60ac9a7e5463257
blob eligible for deletion: sha256:473ac6e01f8e8dc93663a542605a4f0a86a1d37c5ff36382b3d2d803e7860d4a
blob eligible for deletion: sha256:60e47ca81ef96bcf92c13a1d0ca6187967266e5f5fcc8e15bb7605e29a2a9308
blob eligible for deletion: sha256:779c828a5da37fc11ebac8e2677da74485f5878b4d53aeb01dfa65729f80c0e6
blob eligible for deletion: sha256:b266244b9c6e6cd1fc39e9ef9a2229627b03c2b225fa02650ae9f3f36a036a98
blob eligible for deletion: sha256:d326d4a583191b834d8f571030190eefd4e3c3e8fc82fefc43c34b39f8fa5426
blob eligible for deletion: sha256:01a8e1a9b5689bab13dcd29df3ccfbcfa03455e73496f679387a58ee83081a1d
blob eligible for deletion: sha256:0af3e8f0f8a18c4fb341dbb333e6d64daff06471c8fac2ec00e13b5ebe145f92
blob eligible for deletion: sha256:6bb9d20d57bffc4d4ad653f324b6d9ab58ae6fdb612e758a8673e4169f5fc303
blob eligible for deletion: sha256:c0633eb9d1896baba697a8ad7bf4e23fc64d9300472b7d0f7d6fe82836e86076
team/app: layer link eligible for deletion: sha256:22dbf9f784885ef241bdce2647a66a57273253bdd406d327b60ac9a7e5463257
team/app: layer link eligible for deletion: sha256:473ac6e01f8e8dc93663a542605a4f0a86a1d37c5ff36382b3d2d803e7860d4a
team/app: layer link eligible for deletion: sha256:60e47ca81ef96bcf92c13a1d0ca6187967266e5f5fcc8e15bb7605e29a2a9308
team/app: layer link eligible for deletion: sha256:779c828a5da37fc11ebac8e2677da74485f5878b4d53aeb01dfa65729f80c0e6
team/app: layer link eligible for deletion: sha256:b266244b9c6e6cd1fc39e9ef9a2229627b03c2b225fa02650ae9f3f36a036a98
team/app: layer link eligible for deletion: sha256:d326d4a583191b834d8f571030190eefd4e3c3e8fc82fefc43c34b39f8fa5426
lab/d: layer link eligible for deletion: sha256:55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07
lab/d: layer link eligible for deletion: sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927
```

- **`manifest eligible for deletion: {team/app sha256:01a8… [1]}`**, four times: the image and attestation manifests of `dev-1` and `dev-2`. The braces print the collector's record of a manifest: the repository, the digest, and **every tag of the repository**, here only `1`. Each tag's history (`index`) is cleaned of the digest when it is deleted.
- **`13 blobs marked, 10 blobs and 4 manifests eligible for deletion`**: the four manifests, and the six blobs only they used: the two dev images' configs and 8 MB layers, and their two attestations' layers.
- **`team/app: layer link eligible for deletion`**, six times: `team/app`'s links to those blobs.
- **`lab/d: layer link eligible for deletion`**: busybox's layer and config, in `lab/d`. That is a surprise, explained below.

The children of tag `1`'s index are kept: they are untagged, but the index marks them. The record that is filtered out at the end (from the source, `registry/storage/garbagecollect.go`):

```go
// unmarkReferencedManifest filters out manifest present in markSet
func unmarkReferencedManifest(manifestArr []ManifestDel, markSet map[digest.Digest]struct{}, quietOutput bool) []ManifestDel {
	filtered := make([]ManifestDel, 0)
	for _, obj := range manifestArr {
		if _, ok := markSet[obj.Digest]; !ok {
			if !quietOutput {
				emit("manifest eligible for deletion: %s", obj)
			}

			filtered = append(filtered, obj)
		}
	}
	return filtered
}
```

A manifest whose digest ended up in the mark set, from anywhere in the registry, is not deleted. Now for real:

```console runnable
$ docker stop registry >/dev/null; docker run --rm --volumes-from registry registry:3 garbage-collect --delete-untagged /etc/distribution/config.yml 2>/dev/null | grep -e 'marked'; docker start registry >/dev/null; sleep 1; docker exec registry du -sh /var/lib/registry; curl -s -o /dev/null -w 'old lab/d %{http_code}\n' -I $(cat accept.txt) localhost:5000/v2/lab/d/manifests/$(cat old.txt); docker pull -q localhost:5000/team/app:1; docker rmi -f localhost:5000/team/app:1 >/dev/null
13 blobs marked, 10 blobs and 4 manifests eligible for deletion
6.5M	/var/lib/registry
old lab/d 200
localhost:5000/team/app:1
```

- **6.5M** on disk, from 22.1M.
- **`old lab/d 200`**: the busybox manifest that has no tag in `lab/d` is still there.
- `team/app:1` still pulls.

## An untagged manifest left without its blobs

`lab/d`'s old manifest survived because the mark set holds **digests, for the whole registry**: `lab/e` and `lab/f` tag the same busybox manifest. Its layer links in `lab/d` were removed, because they are checked per repository, when that repository is walked. The same thing in a smaller registry, with `lab/d`, `lab/e` and `lab/g`:

```console runnable
$ curl -s localhost:5000/v2/lab/d/tags/list; cat old.txt; crane digest --insecure localhost:5000/lab/e:1
{"name":"lab/d","tags":["1"]}
sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
```

`lab/d:1` is now alpine, and the old digest **`365a051f…`** is the digest of `lab/e:1`. Collect with `--delete-untagged`, filtering the blob lines and the repository names:

```console runnable
$ docker stop registry >/dev/null; docker run --rm --volumes-from registry registry:3 garbage-collect --delete-untagged /etc/distribution/config.yml 2>/dev/null | grep -v -e 'marking blob' -e '^lab/[a-z]$'; docker start registry >/dev/null
lab/d: marking manifest sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
lab/e: marking manifest sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
lab/g: marking manifest sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83

6 blobs marked, 0 blobs and 0 manifests eligible for deletion
lab/d: layer link eligible for deletion: sha256:55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07
lab/d: layer link eligible for deletion: sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927
```

1. **`lab/d`** is walked first. It marks only alpine; `365a051f…` has no tag in `lab/d`, so it is set aside.
2. Then `lab/d`'s layer links are checked. busybox's config and layer are not marked yet, so both links become eligible.
3. **`lab/e`** and **`lab/g`** mark `365a051f…`, which is tagged there.
4. **`0 manifests eligible`**: `365a051f…` is in the mark set now, so it is kept in `lab/d`. The two links in `lab/d` are deleted anyway.

```console runnable
$ O=$(cat old.txt); sleep 1; curl -s -o /dev/null -w 'manifest %{http_code}\n' -I -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/lab/d/manifests/$O; for b in $(crane manifest --insecure localhost:5000/lab/e:1 | jq -r '.config.digest, .layers[].digest'); do curl -s -o /dev/null -w "$b %{http_code}\n" -I localhost:5000/v2/lab/d/blobs/$b; done; crane pull --insecure localhost:5000/lab/d@$O d.tar 2>&1 | cut -c1-200
manifest 200
sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927 404
sha256:55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07 404
Error: saving tarball d.tar: unable to calculate manifest: GET http://localhost:5000/v2/lab/d/blobs/sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927: BLOB_UNKNOWN: blob unknown
```

- The manifest **`200`** in `lab/d`.
- Its config and layer, **`404`** in `lab/d`.
- crane fails to pull it, **`BLOB_UNKNOWN`**.

A manifest that is untagged in one repository and tagged in another that sorts later is left broken by `--delete-untagged`. Pushing the same image to several repositories, and then moving a tag in one of them, is all it takes. Before you run the collector with the flag, delete such manifests by digest through the API, so nothing is set aside, or check the dry run for `layer link eligible` lines in repositories whose manifests stay.

`--delete-untagged` also removes images that were pushed by digest only, with no tag, which some pipelines do on purpose. Know whether yours does before you add the flag.

```quiz
id: untagged-children
question: "You deleted `team/app:dev-1`, an image built with BuildKit, by the digest of its index, and ran `garbage-collect`. Its 8 MB layer is still on disk. Why?"
options:
  - text: "The index's image manifest is still in the repository, untagged, and it uses the layer"
    correct: true
  - text: "Garbage collection needs a restart of the registry to take effect"
    why: "It deletes files directly; nothing needs a restart."
  - text: "Layers are only deleted after a week"
    why: "That is the upload purge, for abandoned uploads."
explain: "Deleting an index deletes only the index. Run the collector again with --delete-untagged."
```

## Deleting with crane and skopeo

Tools delete with the same request. `lab/e` and `lab/f` each have tags `1` and `2` on one manifest:

```console runnable
$ crane delete --insecure localhost:5000/lab/e:1; curl -s localhost:5000/v2/lab/e/tags/list
{"name":"lab/e","tags":["2"]}
```

```console runnable
$ skopeo delete --tls-verify=false docker://localhost:5000/lab/f:1; curl -s localhost:5000/v2/lab/f/tags/list
{"name":"lab/f","tags":[]}
```

`crane delete` of `lab/e:1` left tag `2`. `skopeo delete` of `lab/f:1` left nothing. The registry's access log shows why:

```console runnable
$ docker logs registry 2>&1 | grep -E '^[0-9.]+ - - .*"(DELETE|GET /v2/lab/f/manifests)'
172.17.0.1 - - [05/Oct/2026:04:33:28 +0000] "DELETE /v2/lab/e/manifests/1 HTTP/1.1" 202 0 "" "crane/(devel) go-containerregistry/(devel)"
172.17.0.1 - - [05/Oct/2026:04:33:28 +0000] "GET /v2/lab/f/manifests/1 HTTP/1.1" 200 610 "" "skopeo/1.20.1"
172.17.0.1 - - [05/Oct/2026:04:33:28 +0000] "DELETE /v2/lab/f/manifests/sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83 HTTP/1.1" 202 0 "" "skopeo/1.20.1"
```

- Each line is in Apache's combined log format: the client, the time, the request line, the status, the bytes sent, the referrer (`""`) and the client program.
- **crane** sent `DELETE /v2/lab/e/manifests/1`: the reference as given, a tag, which `registry:3` deletes as a tag.
- **skopeo** first fetched the manifest with `GET`, then sent `DELETE` with its **digest**, which deletes every tag on it.

Know which one your tool does: the same command line deletes one name or every name.

## Read-only mode

Stopping the registry stops pulls too. The other way is **read-only** mode (from the docs, *Distribution configuration*, `readonly`):

> If the `readonly` section under `maintenance` has `enabled` set to `true`, clients will not be allowed to write to the registry. This mode is useful to temporarily prevent writes to the backend storage so a garbage collection pass can be run.

The setting is a map, `storage.maintenance.readonly.enabled`. As a variable, the whole map is given as JSON:

```console runnable
$ docker rm -f registry >/dev/null; docker run -d --name registry -p 5000:5000 -v gcdata:/var/lib/registry -e 'REGISTRY_STORAGE_MAINTENANCE_READONLY={"enabled": true}' registry:3 >/dev/null; sleep 2; curl -si -X POST localhost:5000/v2/lab/x/blobs/uploads/ | tr -d '\r'; curl -s -o /dev/null -w 'DELETE %{http_code}\n' -X DELETE localhost:5000/v2/team/app/manifests/1; curl -s -o /dev/null -w 'GET %{http_code}\n' $(cat accept.txt) localhost:5000/v2/team/app/manifests/1
HTTP/1.1 405 Method Not Allowed
Allow: GET, HEAD
Content-Type: text/plain; charset=utf-8
Docker-Distribution-Api-Version: registry/2.0
X-Content-Type-Options: nosniff
Date: Mon, 05 Oct 2026 04:31:10 GMT
Content-Length: 19

Method not allowed
DELETE 405
GET 200
```

- **`POST`** to start an upload: **`405 Method Not Allowed`**, as plain text, with **`Allow: GET, HEAD`**. This is not a registry error code in JSON: the write methods are not registered at all.
- **`DELETE 405`** and **`GET 200`**: pulls keep working.

The manifest route adds `PUT` and `DELETE` only when the registry is writable (from the source, `registry/handlers/manifests.go`); the upload routes do the same for `POST`, `PATCH`, `PUT` and `DELETE`:

```go
	mhandler := handlers.MethodHandler{
		http.MethodGet:  http.HandlerFunc(manifestHandler.GetManifest),
		http.MethodHead: http.HandlerFunc(manifestHandler.GetManifest),
	}

	if !ctx.readOnly {
		mhandler[http.MethodPut] = http.HandlerFunc(manifestHandler.PutManifest)
		mhandler[http.MethodDelete] = http.HandlerFunc(manifestHandler.DeleteManifest)
	}
```

What `docker push` prints:

```console runnable
$ docker tag busybox localhost:5000/lab/ro:1; docker push localhost:5000/lab/ro:1; echo "exit $?"; docker rmi localhost:5000/lab/ro:1 >/dev/null
The push refers to repository [localhost:5000/lab/ro]
55d2dadd4bbc: Unavailable
unknown: unexpected status from POST request to http://localhost:5000/v2/lab/ro/blobs/uploads/?mount=sha256:55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07&from=lab/f: 405 Method Not Allowed
exit 1
```

- **`55d2dadd4bbc: Unavailable`**: busybox's layer could not be pushed.
- The failed request is a `POST` with **`?mount=…&from=lab/f`**: the daemon remembered pushing that blob to `lab/f` and tried to mount it. **`405 Method Not Allowed`**, and exit status **1**.

The variable that names the key directly does not work:

```console runnable
$ docker rm -f registry >/dev/null; docker run -d --name registry -p 5000:5000 -v gcdata:/var/lib/registry -e REGISTRY_STORAGE_MAINTENANCE_READONLY_ENABLED=true registry:3 >/dev/null; sleep 2; docker ps -a --filter name=^registry$ --format '{{.Status}}'; docker logs registry 2>&1 | grep -m1 panic
Exited (2) 2 seconds ago
panic: readonly config key must contain additional keys
```

**`Exited (2)`** and **`panic: readonly config key must contain additional keys`**: `REGISTRY_STORAGE_MAINTENANCE_READONLY_ENABLED=true` turns `readonly` into the value `true` instead of a map with `enabled` in it. The check (from the source, `registry/handlers/app.go`):

```go
	purgeConfig := uploadPurgeDefaultConfig()
	if mc, ok := config.Storage["maintenance"]; ok {
		if v, ok := mc["uploadpurging"]; ok {
			purgeConfig, ok = v.(map[any]any)
			if !ok {
				panic("uploadpurging config key must contain additional keys")
			}
		}
		if v, ok := mc["readonly"]; ok {
			readOnly, ok := v.(map[any]any)
			if !ok {
				panic("readonly config key must contain additional keys")
			}
			if readOnlyEnabled, ok := readOnly["enabled"]; ok {
				app.readOnly, ok = readOnlyEnabled.(bool)
				if !ok {
					panic("readonly's enabled config key must have a boolean value")
				}
			}
		}
	}
```

## Abandoned uploads

Uploads that never finish leave files in the repository's `_uploads` directory. The registry removes them itself, with **upload purging** (from the docs): "a background process that periodically removes orphaned files from the upload directories of the registry. Upload purging is enabled by default." It has four settings, `enabled`, `age`, `interval` and `dryrun`, and the docs mark all four required. Give only some:

```console runnable
$ docker rm -f registry >/dev/null; docker run -d --name registry -p 5000:5000 -v gcdata:/var/lib/registry -e 'REGISTRY_STORAGE_MAINTENANCE_UPLOADPURGING={"enabled": true, "age": "1h"}' registry:3 >/dev/null; sleep 2; docker ps -a --filter name=^registry$ --format '{{.Status}}'; docker logs registry 2>&1 | grep -m1 panic
Exited (2) 2 seconds ago
panic: Unable to parse upload purge configuration: interval missing
```

**`panic: Unable to parse upload purge configuration: interval missing`**: setting `uploadpurging` replaces the whole default, so every key must be there. The defaults (from the source, `registry/handlers/app.go`):

```go
func uploadPurgeDefaultConfig() map[any]any {
	config := map[any]any{}
	config["enabled"] = true
	config["age"] = "168h"
	config["interval"] = "24h"
	config["dryrun"] = false
	return config
}
```

Uploads older than 168 hours, a week, are removed every 24 hours. The first run waits a random number of minutes:

```go
		jitter := time.Duration(randInt.Int64()%60) * time.Minute
		log.Infof("Starting upload purge in %s", jitter)
```

```console runnable
$ docker rm -f registry >/dev/null; docker run -d --name registry -p 5000:5000 -v gcdata:/var/lib/registry registry:3 >/dev/null; sleep 2; docker logs registry 2>&1 | grep -o 'msg="Starting upload purge in [^"]*"'; curl -s -o /dev/null -X POST localhost:5000/v2/lab/c/blobs/uploads/; docker exec registry find /var/lib/registry/docker/registry/v2/repositories/lab/c/_uploads -type f
msg="Starting upload purge in 42m0s"
/var/lib/registry/docker/registry/v2/repositories/lab/c/_uploads/01a10a54-92ae-7b4d-9f19-cc82d5582e26/hashstates/sha256/0
/var/lib/registry/docker/registry/v2/repositories/lab/c/_uploads/01a10a54-92ae-7b4d-9f19-cc82d5582e26/data
/var/lib/registry/docker/registry/v2/repositories/lab/c/_uploads/01a10a54-92ae-7b4d-9f19-cc82d5582e26/startedat
```

- **`Starting upload purge in 42m0s`**: this start's random wait, between 0 and 59 minutes.
- A `POST` that starts an upload and never finishes leaves **`data`** (the bytes so far, none here), **`startedat`** (when it began, which the purge compares with `age`) and **`hashstates/sha256/0`** (the hash state at offset 0, so the upload could resume) under `_uploads/<id>/`.

## Practice

```task
id: free-space
title: Clean up the dev builds
goal: |
  The registry **registry** on port 5000 holds `team/app:1`, `team/app:dev-1` and `team/app:dev-2`, each an image with attestations. Delete the two **dev** images and reclaim their space: their big layers must be gone from the disk. `team/app:1` must still pull, and the registry must be running at the end.
hints:
  - "Resolve each tag to its digest with a HEAD that accepts `application/vnd.oci.image.index.v1+json`, then DELETE that digest."
  - "Stop the registry, then `docker run --rm --volumes-from registry registry:3 garbage-collect --delete-untagged /etc/distribution/config.yml`."
setup: |
  mkdir -p /home/learner/lab/reg/gc
  docker rm -f registry >/dev/null 2>&1
  docker volume rm registry-data >/dev/null 2>&1
  docker run -d --name registry -p 5000:5000 -v registry-data:/var/lib/registry -e REGISTRY_LOG_LEVEL=info registry:3 >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  cd /home/learner/lab/reg/gc
  printf 'FROM alpine:3.22\nRUN echo app > /app\n' > Dockerfile
  docker build -q -t localhost:5000/team/app:1 . >/dev/null && docker push -q localhost:5000/team/app:1 >/dev/null
  : > /home/learner/lab/reg/gc/.dev-layers
  for t in dev-1 dev-2; do
    printf 'FROM alpine:3.22\nRUN head -c 8000000 /dev/urandom > /%s\n' $t > Dockerfile
    docker build -q -t localhost:5000/team/app:$t . >/dev/null && docker push -q localhost:5000/team/app:$t >/dev/null
    crane manifest --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/team/app:$t | jq -r '.layers[-1].digest' >> /home/learner/lab/reg/gc/.dev-layers
    docker rmi localhost:5000/team/app:$t >/dev/null
  done
  rm -f Dockerfile
checks:
  - name: Only team/app:1 is left
    run: curl -s --max-time 3 localhost:5000/v2/team/app/tags/list
    expect: '{"name":"team/app","tags":["1"]}'
    within: 6
  - name: The dev layers are gone from the disk
    run: for d in $(cat /home/learner/lab/reg/gc/.dev-layers); do h=${d#sha256:}; docker run --rm -v registry-data:/r alpine:3.22 test -e /r/docker/registry/v2/blobs/sha256/$(echo $h | cut -c1-2)/$h/data && echo "$d is still there"; done; echo checked
    expect: checked
  - name: team/app:1 still pulls, layers included
    run: rm -f /tmp/.app.tar && crane pull --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/team/app:1 /tmp/.app.tar && echo pulled
    expect: pulled
  - name: The registry is running
    run: docker inspect -f '{{.State.Running}}' registry
    expect: "true"
solution: |
  for t in dev-1 dev-2; do
    d=$(curl -sI -H 'Accept: application/vnd.oci.image.index.v1+json' -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/team/app/manifests/$t | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" {print $2}')
    curl -s -X DELETE localhost:5000/v2/team/app/manifests/$d
  done
  docker stop registry
  docker run --rm --volumes-from registry registry:3 garbage-collect --delete-untagged /etc/distribution/config.yml >/dev/null 2>&1
  docker start registry
```

```task
id: archive-read-only
title: Freeze the archive registry
goal: |
  A second registry, **archive**, runs on port 5003 with its storage in the volume **archive-data**, and holds `team/old:1`. Put it in **read-only** maintenance mode: recreate it with the same name, port and volume, so that pulls keep working and every push is refused.
hints:
  - "The setting is `storage.maintenance.readonly.enabled`. As one variable, the whole `readonly` map goes in as JSON: `REGISTRY_STORAGE_MAINTENANCE_READONLY={\"enabled\": true}`."
  - "`REGISTRY_STORAGE_MAINTENANCE_READONLY_ENABLED=true` makes the registry panic at start."
  - "`docker rm -f archive`, then `docker run -d --name archive -p 5003:5000 -v archive-data:/var/lib/registry -e …  registry:3`."
setup: |
  docker rm -f archive >/dev/null 2>&1
  docker volume rm archive-data >/dev/null 2>&1
  docker run -d --name archive -p 5003:5000 -v archive-data:/var/lib/registry registry:3 >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5003/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5003/team/old:1 && docker push -q localhost:5003/team/old:1 >/dev/null
  docker rmi localhost:5003/team/old:1 >/dev/null
checks:
  - name: Uploads are refused with 405
    run: curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 -X POST localhost:5003/v2/team/old/blobs/uploads/
    expect: "405"
    within: 6
  - name: team/old:1 is still there
    run: curl -s --max-time 3 localhost:5003/v2/team/old/tags/list
    expect: '{"name":"team/old","tags":["1"]}'
  - name: archive still uses the volume archive-data
    run: docker inspect -f '{{range .Mounts}}{{.Name}} {{.Destination}}{{end}}' archive
    expect: archive-data /var/lib/registry
solution: |
  docker rm -f archive
  docker run -d --name archive -p 5003:5000 -v archive-data:/var/lib/registry \
    -e 'REGISTRY_STORAGE_MAINTENANCE_READONLY={"enabled": true}' registry:3
```

```mistakes Common mistakes
- **Deleting and expecting free space.** The API removes links; only garbage collection removes blobs.
- **Thinking a deleted image is unreadable.** Its layers stay downloadable by digest from the repository until garbage collection removes the links.
- **Deleting by digest to remove one tag.** Every tag on that digest goes with it. Deleting by tag, where supported, leaves the manifest and its other tags.
- **Not knowing what your tool sends.** `crane delete` of a tag deletes the tag; `skopeo delete` resolves it and deletes the digest, with all its tags.
- **Collecting while pushes run.** Blobs of a push in progress look unused and are deleted. Stop the registry or make it read-only.
- **Forgetting --delete-untagged with BuildKit images.** Deleting an index deletes only the index; its manifests keep their layers.
- **Trusting --delete-untagged with shared images.** A manifest untagged in one repository and tagged in another can survive without its layer links.
- **`REGISTRY_STORAGE_MAINTENANCE_READONLY_ENABLED=true`.** The registry panics; give the `readonly` map as JSON.
- **A partial uploadpurging block.** All four keys are required, or the registry panics at start.
```
