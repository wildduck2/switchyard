---
id: autolock-and-backups
title: Autolock and backups
summary: Everything a swarm knows, from services to secrets, lives in a few files on each manager, and the key that decrypts them sits right beside them. Read those files, lock the keys with autolock, unlock, rotate and disable it, back a manager up, and restore a swarm from a backup, including the traps autolock sets for a swarm that has lost its majority.
minutes: 35
objectives:
  - Say what a node keeps in `/var/lib/docker/swarm`, and where the Raft log's key is
  - Turn on autolock, unlock a manager after a restart, and read each unlock error
  - Rotate the unlock key, and know which key opens a manager that was down
  - Back up a manager's swarm state safely
  - Restore a swarm from a backup with `--force-new-cluster`
  - Explain why an autolocked swarm without a majority cannot be rebuilt from one manager
sources:
  - title: "Lock your swarm to protect its encryption key"
    url: https://docs.docker.com/engine/swarm/swarm_manager_locking/
  - title: "Administer and maintain a swarm: back up the swarm"
    url: https://docs.docker.com/engine/swarm/admin_guide/#back-up-the-swarm
  - title: "Administer and maintain a swarm: recover from disaster"
    url: https://docs.docker.com/engine/swarm/admin_guide/#recover-from-disaster
resources:
  - title: "docker swarm unlock-key"
    url: https://docs.docker.com/reference/cli/docker/swarm/unlock-key/
    kind: reference
    note: "Showing and rotating the unlock key."
  - title: "docker swarm unlock"
    url: https://docs.docker.com/reference/cli/docker/swarm/unlock/
    kind: reference
    note: "Unlocking a manager from a prompt or standard input."
  - title: "moby/moby#36852"
    url: https://github.com/moby/moby/issues/36852
    kind: article
    note: "The open issue about `--force-new-cluster` on an autolocked swarm."
  - title: "swarmkit: the Raft DEK in the TLS key"
    url: https://github.com/moby/swarmkit/blob/master/manager/deks.go
    kind: tool
    note: "How the data encryption key is stored, encrypted and rotated."
---

## What a manager keeps

Everything a swarm knows lives under `/var/lib/docker/swarm` on each node. On node1, the only manager of a fresh swarm:

```console runnable
$ sudo sh -c 'cd /var/lib/docker/swarm && ls -l; find . -type f | sort; du -sh .; cat docker-state.json; echo; cat state.json; echo'; ssh -n node2 'sudo ls /var/lib/docker/swarm /var/lib/docker/swarm/worker'
total 20
drwxr-xr-x 2 root root 4096 Oct  5 21:22 certificates
-rw------- 1 root root  205 Oct  5 21:22 docker-state.json
drwx------ 4 root root 4096 Oct  5 21:22 raft
-rw------- 1 root root   66 Oct  5 21:22 state.json
drwxrwxrwx 2 root root 4096 Oct  5 21:22 worker
./certificates/swarm-node.crt
./certificates/swarm-node.key
./certificates/swarm-root-ca.crt
./docker-state.json
./raft/wal-v3-encrypted/0.tmp
./raft/wal-v3-encrypted/0000000000000000-0000000000000000.wal
./state.json
./worker/tasks.db
123M	.
{"LocalAddr":"172.19.0.3","RemoteAddr":"","ListenAddr":"0.0.0.0:2377","AdvertiseAddr":"172.19.0.3:2377","DataPathAddr":"","DefaultAddressPool":[],"SubnetSize":24,"DataPathPort":4789,"JoinInProgress":false}
[{"node_id":"j1mtzx8uuha626a8wdownjlhw","addr":"172.19.0.3:2377"}]
/var/lib/docker/swarm:
certificates
docker-state.json
state.json
worker

/var/lib/docker/swarm/worker:
tasks.db
```

- **`certificates/`**: **`swarm-node.crt`** and **`swarm-node.key`**, this node's TLS identity, and **`swarm-root-ca.crt`**, the swarm's root CA certificate (the last lesson of this module).
- **`docker-state.json`**: how this engine joined, read again at every start: **`"ListenAddr":"0.0.0.0:2377"`**, **`"AdvertiseAddr":"172.19.0.3:2377"`**, the data path port **`4789`** and the overlay address pool settings.
- **`state.json`**: **`[{"node_id":"j1mt…","addr":"172.19.0.3:2377"}]`**, the managers this node knows how to reach.
- **`raft/wal-v3-encrypted/`**: the Raft log, every change ever made, in **`0000000000000000-0000000000000000.wal`**, and **`0.tmp`**, the next file of the log, made ready in advance. Raft snapshots go into `raft/snap-v3-encrypted/`.
- **`worker/tasks.db`**: the tasks this node runs, as a worker. Every node has one.
- **`123M`**: for a swarm with nothing in it yet (`du -h` rounds up; it is 122.1 MiB). The log's files are created at full size (from the source, etcd's `wal.go` and `file_pipeline.go`, which swarmkit uses):

```go
	// SegmentSizeBytes is the preallocated size of each wal segment file.
	// The actual size might be larger than this. In general, the default
	// value should be used, but this is defined as an exported variable
	// so that tests can set a different segment size.
	SegmentSizeBytes int64 = 64 * 1000 * 1000 // 64MB
```

```go
func (fp *filePipeline) alloc() (f *fileutil.LockedFile, err error) {
	// count % 2 so this file isn't the same as the one last published
	fpath := filepath.Join(fp.dir, fmt.Sprintf("%d.tmp", fp.count%2))
	if f, err = createNewWALFile[*fileutil.LockedFile](fpath, false); err != nil {
		return nil, err
	}
	if err = fileutil.Preallocate(f.File, fp.size, true); err != nil {
		fp.lg.Error("failed to preallocate space when creating a new WAL", zap.Int64("size", fp.size), zap.Error(err))
		f.Close()
		return nil, err
	}
	fp.count++
	return f, nil
}
```

- **`SegmentSizeBytes`**: each `.wal` file is 64 MB from the start, and **`fileutil.Preallocate`** reserves the space of the next one, **`0.tmp`**, before it is needed.
- On node2, a worker: **`certificates`**, **`docker-state.json`**, **`state.json`** and **`worker`**. No `raft`: only managers hold the swarm's state.

## The Raft log is encrypted

```console runnable
$ sudo sed -n '1,/^$/p' /var/lib/docker/swarm/certificates/swarm-node.key | cut -c1-40; printf labpass | docker secret create pw - >/dev/null; sleep 2; sudo grep -rc labpass /var/lib/docker/swarm/raft; sudo sh -c 'ls /var/lib/docker/swarm/raft/*'
-----BEGIN PRIVATE KEY-----
kek-version: 0
raft-dek: EiAvgkauBq5UURtH+ah3q8YUiMB0xC

/var/lib/docker/swarm/raft/wal-v3-encrypted/0000000000000000-0000000000000000.wal:0
/var/lib/docker/swarm/raft/wal-v3-encrypted/0.tmp:0
/var/lib/docker/swarm/raft/snap-v3-encrypted:

/var/lib/docker/swarm/raft/wal-v3-encrypted:
0.tmp
0000000000000000-0000000000000000.wal
```

- **`-----BEGIN PRIVATE KEY-----`**: the node's TLS key, readable by anyone who can read the file.
- **`kek-version: 0`** and **`raft-dek: EiAv…`**: PEM headers stored with the key. **`raft-dek`** is the **data encryption key** of the Raft log. The values are cut at 40 characters here; this swarm no longer exists.
- **`:0`** for every file: a secret holding `labpass` was created, and the word is in no Raft file. The log is encrypted with that DEK.
- **`snap-v3-encrypted`** (empty so far) and **`wal-v3-encrypted`**.

So the Raft log is encrypted, but the key that opens it sits next to it, in the clear: anyone with a copy of the disk, or of a backup of it, can read every secret. From the docs: "When Docker restarts, both the TLS key used to encrypt communication among swarm nodes and the key used to encrypt and decrypt Raft logs on disk are loaded into each manager node's memory."

How the DEK is written into the header (from the source, swarmkit `manager/deks.go`):

```go
func encodePEMHeaderValue(headerValue []byte, kek []byte, fips bool) (string, error) {
	var encrypter encryption.Encrypter = encryption.NoopCrypter
	if kek != nil {
		encrypter, _ = encryption.Defaults(kek, fips)
	}
	encrypted, err := encryption.Encrypt(headerValue, encrypter)
	if err != nil {
		return "", err
	}
	return base64.StdEncoding.EncodeToString(encrypted), nil
}
```

- **`encryption.NoopCrypter`**: with no **KEK** (key encryption key), the DEK is only base64-encoded.
- **`if kek != nil`**: with one, the DEK is encrypted with it first. That KEK is what **autolock** adds.

## Autolock

```console runnable
$ docker swarm update --autolock=true; docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}'; sudo sed -n '1,/^$/p' /var/lib/docker/swarm/certificates/swarm-node.key | cut -c1-40; docker swarm unlock-key; docker swarm unlock-key -q > /home/learner/lab/swarm/unlock.key; wc -c < /home/learner/lab/swarm/unlock.key
Swarm updated.
To unlock a swarm manager after it restarts, run the `docker swarm unlock`
command and provide the following key:

    SWMKEY-1-dIfQ…

Remember to store this key in a password manager, since without it you
will not be able to restart the manager.
true
-----BEGIN ENCRYPTED PRIVATE KEY-----
kek-version: 22
raft-dek: CAESMBWEyzzceGOG2aKGDjslSsZOqE

To unlock a swarm manager after it restarts, run the `docker swarm unlock`
command and provide the following key:

    SWMKEY-1-dIfQ…

Remember to store this key in a password manager, since without it you
will not be able to restart the manager.
53
```

- **`Swarm updated.`** and **`SWMKEY-1-dIfQ…`**: the **unlock key**, shortened here. It is the KEK, printed for you to store; the managers keep it only in memory.
- **`true`**: `.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers`.
- **`-----BEGIN ENCRYPTED PRIVATE KEY-----`**: the TLS key is now encrypted with the unlock key.
- **`kek-version: 22`**: the header that tracks which KEK encrypted the file.
- **`raft-dek: CAESMB…`**: a different value, now encrypted with the KEK. It is also a new DEK: going from unlocked to locked marks the DEK for rotation, since the old one was on disk in the clear (`manager/deks.go`):

```go
// UpdateKEK sets NeedRotation to true if we go from unlocked to locked.
func (r RaftDEKData) UpdateKEK(oldKEK, candidateKEK ca.KEKData) ca.PEMKeyHeaders {
	if _, unlockedToLocked, err := compareKEKs(oldKEK, candidateKEK); err == nil && unlockedToLocked {
		return RaftDEKData{
			EncryptionKeys: r.EncryptionKeys,
			NeedsRotation:  true,
			FIPS:           r.FIPS,
		}
	}
	return r
}
```

- **`docker swarm unlock-key`**: the same key, with the same advice. `docker swarm unlock-key -q` prints the key alone.
- **`53`**: the key saved to a file, `SWMKEY-1-` and 43 base64 characters, and a newline.

From the docs: "Store the key in a safe place, such as in a password manager." While Docker runs, nothing changes. A new manager does not need it either: "You don't need to unlock the swarm when a new node joins the swarm, because the key is propagated to it over mutual TLS."

## A locked manager

A service, three managers, then node1's engine restarted:

```console runnable
$ docker service create --detach=false -q --name web --replicas 3 --replicas-max-per-node 1 nginx:alpine >/dev/null; docker node promote node2 node3 >/dev/null; for i in $(seq 60); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done; sudo sandbox-dockerd restart >/dev/null; docker info -f '{{.Swarm.LocalNodeState}}'; docker node ls; docker service ls; docker ps -a --format '{{.Names}} {{.Status}}' | sed 's/\.[a-z0-9]\{25\} / /'; sleep 15; ssh -n node2 "docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'"; ssh -n node2 "docker service ps -f desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}}' web"
locked
Error response from daemon: Swarm is encrypted and needs to be unlocked before it can be used. Please use "docker swarm unlock" to unlock it.
Error response from daemon: Swarm is encrypted and needs to be unlocked before it can be used. Please use "docker swarm unlock" to unlock it.
node1 Unknown Unreachable
node2 Unknown Leader
node3 Ready Reachable
web.1 node1 Running 24 seconds ago
web.2 node2 Running 24 seconds ago
web.3 node3 Running 24 seconds ago
```

- **`locked`**: `.Swarm.LocalNodeState` after the restart.
- **`Swarm is encrypted and needs to be unlocked before it can be used. Please use "docker swarm unlock" to unlock it.`**: `docker node ls` and `docker service ls` both.
- Nothing from `docker ps -a`: node1 runs no container at all, not even a stopped one from its task.
- From node2, 15 seconds later: **`node2 Unknown Leader`**. node1 was the leader; node2 won the election and marked every node `Unknown`, and **`node3 Ready`** has already reported back. **`node1 Unknown Unreachable`**: a locked manager takes no part in the swarm.
- **`web.1 node1 Running 24 seconds ago`**: the last thing node1 reported, before its restart.

Unlock it:

```console runnable
$ echo SWMKEY-1-wrong | docker swarm unlock; echo 'SWMKEY-1-AAAA…' | docker swarm unlock; docker swarm unlock < /home/learner/lab/swarm/unlock.key; echo "exit $?"; docker info -f '{{.Swarm.LocalNodeState}}'; docker swarm unlock < /home/learner/lab/swarm/unlock.key; sleep 10; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; docker ps --format '{{.Names}} {{.Status}}' | sed 's/\.[a-z0-9]\{25\} / /'
Error response from daemon: invalid key string
Error response from daemon: swarm could not be unlocked: invalid key provided
exit 0
active
error: swarm is not locked
node1 Ready Reachable
node2 Ready Leader
node3 Ready Reachable
web.1 Up 10 seconds
```

- **`invalid key string`**: `SWMKEY-1-wrong` is not a key at all.
- **`swarm could not be unlocked: invalid key provided`**: a well-formed key of 43 characters (shortened above), but not this swarm's.
- No output and **`exit 0`**: the right key, read from the file on standard input.
- **`active`**.
- **`error: swarm is not locked`**: unlocking twice. The CLI checks first.
- **`node1 Ready Reachable`**: back in the swarm, no longer the leader. **`web.1 Up 10 seconds`**: a new container for its task.

What `docker swarm unlock` does before sending anything (from the source, docker/cli `cli/command/swarm/unlock.go`):

```go
	switch res.Info.Swarm.LocalNodeState {
	case swarm.LocalNodeStateInactive:
		return errors.New("error: this node is not part of a swarm")
	case swarm.LocalNodeStateLocked:
		break
	case swarm.LocalNodeStatePending, swarm.LocalNodeStateActive, swarm.LocalNodeStateError:
		return errors.New("error: swarm is not locked")
	}

	key, err := readKey(dockerCLI.In(), "Enter unlock key: ")
	if err != nil {
		return err
	}

	_, err = apiClient.SwarmUnlock(ctx, client.SwarmUnlockOptions{
		Key: key,
	})
	return err
}

func readKey(in *streams.In, prompt string) (string, error) {
	if in.IsTerminal() {
		fmt.Print(prompt)
		dt, err := term.ReadPassword(int(in.FD()))
		fmt.Println()
		return string(dt), err
	}
	key, err := bufio.NewReader(in).ReadString('\n')
	if err == io.EOF {
		err = nil
	}
	return strings.TrimSpace(key), err
}
```

- **`LocalNodeStateInactive`**, **`LocalNodeStatePending, … Active, … Error`**: only a `locked` node is asked for a key.
- **`in.IsTerminal()`**: at a terminal, it prompts **`Enter unlock key: `** and reads without echo. Otherwise it reads one line from standard input, which is why `< unlock.key` works.

And on the daemon (swarmkit `manager/encryption/encryption.go`):

```go
func ParseHumanReadableKey(key string) ([]byte, error) {
	if !strings.HasPrefix(key, humanReadablePrefix) {
		return nil, fmt.Errorf("invalid key string")
	}
	keyBytes, err := base64.RawStdEncoding.DecodeString(strings.TrimPrefix(key, humanReadablePrefix))
	if err != nil {
		return nil, fmt.Errorf("invalid key string")
	}
	return keyBytes, nil
}
```

- **`humanReadablePrefix`** is `SWMKEY-1-`, and the rest must be valid base64: anything else is `invalid key string` before any decryption is tried.

```quiz
id: autolock-protects
question: What does autolock protect against?
options:
  - text: Someone with a copy of a manager's disk, or a backup of it, reading the swarm's secrets and keys
    correct: true
  - text: Someone on the network reading traffic between nodes
    why: "Traffic between nodes is always encrypted with mutual TLS, autolock or not."
  - text: A user without the unlock key running `docker service create`
    why: "Who may run commands depends on access to a manager's Docker socket. An unlocked manager takes commands from anyone who can reach it."
  - text: Losing the swarm's state when a manager fails
    why: "That is what more managers, and backups, are for."
explain: Autolock protects the data at rest, by encrypting the keys on disk with a key that is never written there, at the price of an unlock after every restart.
```

## Rotating the key

The docs advise rotating the unlock key on a schedule. A manager that is down during the rotation is the interesting case: node3 is stopped first.

```console runnable
$ ssh -n node3 sudo sandbox-dockerd stop; until [ "$(docker node inspect -f '{{.ManagerStatus.Reachability}}' node3)" = unreachable ]; do sleep 1; done; docker swarm unlock-key --rotate; docker swarm unlock-key -q > /home/learner/lab/swarm/unlock2.key; cmp -s /home/learner/lab/swarm/unlock.key /home/learner/lab/swarm/unlock2.key || echo 'the key changed'; ssh -n node3 sudo sandbox-dockerd start >/dev/null; ssh -n node3 docker info -f '{{.Swarm.LocalNodeState}}'; ssh node3 docker swarm unlock < /home/learner/lab/swarm/unlock2.key; ssh node3 docker swarm unlock < /home/learner/lab/swarm/unlock.key; echo "exit $?"; ssh -n node3 docker info -f '{{.Swarm.LocalNodeState}}'
Successfully rotated manager unlock key.
To unlock a swarm manager after it restarts, run the `docker swarm unlock`
command and provide the following key:

    SWMKEY-1-AcNm…

Remember to store this key in a password manager, since without it you
will not be able to restart the manager.
the key changed
locked
Error response from daemon: swarm could not be unlocked: invalid key provided
exit 0
active
```

- **`Successfully rotated manager unlock key.`** and the new key, **`SWMKEY-1-AcNm…`**.
- **`the key changed`**: the saved files differ.
- **`locked`**: node3 started again, locked.
- **`invalid key provided`**: the **new** key does not open node3. Its files were encrypted with the old one, and it was down when the others switched.
- **`exit 0`**, **`active`**: the **old** key does.

What `--rotate` does (from the source, docker/cli `cli/command/swarm/unlock_key.go`):

```go
	if opts.rotate {
		res, err := apiClient.SwarmInspect(ctx, client.SwarmInspectOptions{})
		if err != nil {
			return err
		}

		if !res.Swarm.Spec.EncryptionConfig.AutoLockManagers {
			return errors.New("cannot rotate because autolock is not turned on")
		}

		_, err = apiClient.SwarmUpdate(ctx, client.SwarmUpdateOptions{
			Version: res.Swarm.Version,
			Spec:    res.Swarm.Spec,

			RotateManagerUnlockKey: true,
		})
		if err != nil {
			return err
		}

		if !opts.quiet {
			_, _ = fmt.Fprintln(dockerCLI.Out(), "Successfully rotated manager unlock key.")
		}
	}
```

- **`cannot rotate because autolock is not turned on`**: there is no key to rotate.
- **`RotateManagerUnlockKey: true`**: a swarm update like any other, so it needs a leader. The managers that are up re-encrypt their files with the new key.
- **`if !opts.quiet`**: with `-q` the success line is left out, and only the new key is printed: ready to save to a file.

From the docs:

> When you rotate the unlock key, keep a record of the old key around for a few minutes, so that if a manager goes down before it gets the new key, it may still be unlocked with the old one.

And a manager that was up during the rotation:

```console runnable
$ sleep 20; ssh -n node2 sudo sandbox-dockerd restart >/dev/null; ssh node2 docker swarm unlock < /home/learner/lab/swarm/unlock.key; ssh node2 docker swarm unlock < /home/learner/lab/swarm/unlock2.key; echo "exit $?"; ssh -n node2 docker info -f '{{.Swarm.LocalNodeState}}'
Error response from daemon: swarm could not be unlocked: invalid key provided
exit 0
active
```

- **`invalid key provided`**: 20 seconds later, node2 is restarted, and the old key no longer opens it.
- **`exit 0`**, **`active`**: the new key does. node2 had re-encrypted its files with the new key while running.

If the key was rotated after a manager went down and nobody kept the old one, the docs' advice is to "force the manager to leave the swarm and join it back to the swarm as a new manager".

## Turning autolock off

```console runnable
$ docker swarm update --autolock=false; docker swarm unlock-key; sudo sed -n '1,/^$/p' /var/lib/docker/swarm/certificates/swarm-node.key | cut -c1-40; sleep 5; sudo sandbox-dockerd restart >/dev/null; docker info -f '{{.Swarm.LocalNodeState}}'; docker swarm update --autolock=true >/dev/null; docker swarm unlock-key -q > /home/learner/lab/swarm/unlock3.key; cmp -s /home/learner/lab/swarm/unlock2.key /home/learner/lab/swarm/unlock3.key || echo 'a new key, not the last one'
Swarm updated.
no unlock key is set
-----BEGIN PRIVATE KEY-----
kek-version: 82
raft-dek: EiBiBajl/p6PR0ct/uNdn6/uxcqJtG

active
a new key, not the last one
```

- **`Swarm updated.`**: `--autolock=false`.
- **`no unlock key is set`**: `docker swarm unlock-key` has nothing to show.
- **`-----BEGIN PRIVATE KEY-----`** and a readable **`raft-dek`** again: the keys are back on disk in the clear.
- **`active`**: a restart needs no unlock.
- **`a new key, not the last one`**: turning autolock on again makes a new key. Any key saved earlier is useless now.

From the docs: "Keep the unlock key around for a short time after disabling autolocking, in case a manager goes down while it is still configured to lock using the old key."

| Command | Does |
| --- | --- |
| `docker swarm init --autolock` | creates a swarm that is locked from the start |
| `docker swarm update --autolock=true` | locks an existing swarm and prints the key |
| `docker swarm unlock-key` | shows the current key, on an unlocked manager; `-q` prints it alone |
| `docker swarm unlock-key --rotate` | makes a new key; keep the old one for a while |
| `docker swarm unlock` | unlocks this manager, from a prompt or standard input |
| `docker swarm update --autolock=false` | stores the keys unencrypted again |

## Backing up

From the admin guide: back up "using any manager", with Docker **stopped** on it, "so that no data is being changed during the backup", and "Back up the entire `/var/lib/docker/swarm` directory." With three managers, stop one that is not the leader, and the other two keep a quorum meanwhile. A service, `ledger`, is created first, so that the backup has something to restore later:

```console runnable
$ docker service create -d -q --name ledger --replicas 2 nginx:alpine >/dev/null; sleep 5; for i in $(seq 60); do [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break; sleep 1; done; ssh -n node2 sudo sandbox-dockerd stop; ssh -n node2 'sudo tar -czf /home/learner/swarm-backup.tar.gz -C /var/lib/docker swarm && ls -l /home/learner/swarm-backup.tar.gz | cut -d" " -f5- && tar -tzf /home/learner/swarm-backup.tar.gz | sort | head -20'; docker service create -d -q --name during busybox sleep infinity >/dev/null && echo 'node1 and node3 kept working'; ssh -n node2 sudo sandbox-dockerd start >/dev/null; ssh node2 docker swarm unlock < /home/learner/lab/swarm/unlock3.key; ssh -n node2 docker info -f '{{.Swarm.LocalNodeState}}'
237213 Oct  5 21:24 /home/learner/swarm-backup.tar.gz
swarm/
swarm/certificates/
swarm/certificates/swarm-node.crt
swarm/certificates/swarm-node.key
swarm/certificates/swarm-root-ca.crt
swarm/docker-state.json
swarm/raft/
swarm/raft/snap-v3-encrypted/
swarm/raft/snap-v3-encrypted/0000000000000004-0000000000000063.snap
swarm/raft/wal-v3-encrypted/
swarm/raft/wal-v3-encrypted/0000000000000000-0000000000000000.wal
swarm/state.json
swarm/worker/
swarm/worker/tasks.db
node1 and node3 kept working
active
```

- **`237213`**: about 230 KB, compressed. The space reserved in advance compresses to almost nothing.
- **`swarm/certificates/`**, **`swarm/raft/`**, **`swarm/state.json`** and the rest: the whole directory. **`snap-v3-encrypted/…0063.snap`**: a Raft snapshot now exists. **`0.tmp`** is not in it: with the engine stopped, the reserved file is gone.
- **`node1 and node3 kept working`**: a service created while node2 was down. From the docs: "While the manager is down, other nodes continue generating swarm data that is not part of this backup."
- **`active`**: node2 started again, unlocked with the current key.

The note in the docs on the number of managers:

> If you regularly take down managers to do backups, consider running a five manager swarm, so that you can lose an additional manager while the backup is running, without disrupting your services.

A backup holds the whole swarm as it was: services, networks, secrets, configs, nodes, certificates, and the encrypted keys. Keep it as carefully as the unlock key, and keep the unlock key **of that moment** with it. From the docs: "In the case of a swarm with auto-lock enabled, the unlock key is also the same as on the old swarm, and the unlock key is needed to restore the swarm." A key rotated since then does not open the backup's files.

## Restoring a backup

The admin guide's procedure, in short: stop Docker on the target machine, empty its `/var/lib/docker/swarm`, put the backup there, start Docker, "Unlock the swarm if necessary", then run `docker swarm init --force-new-cluster` "so that this node does not attempt to connect to nodes that were part of the old swarm, and presumably no longer exist." Then check the services, rotate the unlock key if you use autolock, add nodes, and start backing up again.

A fresh swarm of three managers, without autolock, with a service `ledger` and a secret `pw`. node2 is backed up, and then one more service, `late`, is created:

```console runnable
$ docker info -f '{{.Swarm.Cluster.ID}}'; ssh -n node2 'sudo sandbox-dockerd stop; sudo tar -czf /home/learner/swarm-backup.tar.gz -C /var/lib/docker swarm; sudo sandbox-dockerd start >/dev/null'; docker service create -d -q --name late nginx:alpine >/dev/null; docker service ls --format '{{.Name}}'
37unpk39l748dckjobukxhajv
late
ledger
```

- **`37unpk39l748dckjobukxhajv`**: the swarm's cluster ID.
- **`late`** and **`ledger`**: `late` exists only after the backup.

Then the disaster: node1 and node3 are gone. node2 gets the backup:

```console runnable
$ for n in node1 node3; do ssh -n $n sudo sandbox-dockerd stop; done; ssh -n node2 'sudo sandbox-dockerd stop; sudo rm -rf /var/lib/docker/swarm; sudo tar -xzf /home/learner/swarm-backup.tar.gz -C /var/lib/docker; sudo sandbox-dockerd start >/dev/null; sleep 15; docker info -f "{{.Swarm.LocalNodeState}} | {{.Swarm.Error}}"'
pending | rpc error: code = Unknown desc = The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.
```

- **`pending`** and **`The swarm does not have a leader.`**: the restored node2 still believes in three managers, and waits for two of them. This is what `--force-new-cluster` is for:

```console runnable
$ ssh -n node2 'docker swarm init --force-new-cluster | head -1; docker info -f "{{.Swarm.Cluster.ID}} managers={{.Swarm.Managers}}"; docker node ls --format "{{.Hostname}} {{.Status}} {{.ManagerStatus}}"; docker node inspect -f "{{.Description.Hostname}} {{.Spec.Role}}" node1 node3; docker service ls --format "{{.Name}}"; docker secret ls --format "{{.Name}}"'
Swarm initialized: current node (u71nzy1t7kqb9hkvbgflkcpu5) is now a manager.
37unpk39l748dckjobukxhajv managers=1
node1 Unknown
node2 Ready Leader
node3 Unknown
node1 manager
node3 manager
ledger
pw
```

- **`Swarm initialized: current node (u71n…) is now a manager.`**: the first line of the usual init output (the rest is the join command).
- **`37unpk39l748dckjobukxhajv`**: the same cluster ID. It is the same swarm, from the backup, with one manager: **`managers=1`**.
- **`node1 Unknown`**, **`node3 Unknown`**, with an empty manager status: still in the node list, no longer in Raft.
- **`node1 manager`**, **`node3 manager`**: their `Spec.Role` has not changed.
- **`ledger`** and **`pw`**, and no **`late`**: the state of the backup, and nothing after it.

What `Init` does with `--force-new-cluster` on a node that is already in a swarm (from the source, `daemon/cluster/swarm.go`):

```go
func (c *Cluster) Init(req types.InitRequest) (string, error) {
	c.controlMutex.Lock()
	defer c.controlMutex.Unlock()
	if c.nr != nil {
		if req.ForceNewCluster {

			// Take c.mu temporarily to wait for presently running
			// API handlers to finish before shutting down the node.
			c.mu.Lock()
			if !c.nr.nodeState.IsManager() {
				c.mu.Unlock()
				return "", errSwarmNotManager
			}
			c.mu.Unlock()

			if err := c.nr.Stop(); err != nil {
				return "", err
			}
		} else {
			return "", errSwarmExists
		}
	}
```

- **`if c.nr != nil`**: this node already runs a swarm node. Without `--force-new-cluster` that is **`errSwarmExists`**, "This node is already part of a swarm".
- **`!c.nr.nodeState.IsManager()`**: forcing a new cluster needs a manager.
- **`c.nr.Stop()`**: the running node is stopped, and a new one starts:

```go
	nr, err := c.newNodeRunner(nodeStartConfig{
		forceNewCluster:    req.ForceNewCluster,
		autolock:           req.AutoLockManagers,
		LocalAddr:          localAddr,
		ListenAddr:         net.JoinHostPort(listenHost, listenPort),
		AdvertiseAddr:      net.JoinHostPort(advertiseHost, advertisePort),
		DataPathAddr:       dataPathAddr,
		DefaultAddressPool: req.DefaultAddrPool,
		SubnetSize:         req.SubnetSize,
		availability:       req.Availability,
		DataPathPort:       port,
	})
	if err != nil {
		return "", err
	}
	c.mu.Lock()
	c.nr = nr
	c.mu.Unlock()

	if err := <-nr.Ready(); err != nil {
		c.mu.Lock()
		c.nr = nil
		c.mu.Unlock()
		if !req.ForceNewCluster { // if failure on first attempt don't keep state
			if err := clearPersistentState(c.stateDir); err != nil {
				return "", err
			}
		}
		return "", err
	}
```

- **`forceNewCluster: req.ForceNewCluster`**: the new node keeps its Raft data and makes itself the only member.
- **`<-nr.Ready()`**: init returns when the node is ready.
- **`if !req.ForceNewCluster`**: when a plain first init fails, the half-made state is removed. A failed `--force-new-cluster` leaves the files alone.

## The old managers come back

The docs presume the old managers "no longer exist". If they do come back:

```console runnable
$ for n in node1 node3; do ssh -n $n 'wc -l < /var/log/dockerd.log > /home/learner/log.n; sudo sandbox-dockerd start >/dev/null'; done; sleep 30; ssh -n node2 "docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'; docker info -f 'managers={{.Swarm.Managers}}'; docker service ls --format '{{.Name}}'"; ssh -n node1 'tail -n +$(cat /home/learner/log.n) /var/log/dockerd.log | grep -o "msg=\"[^\"]*" | grep -e "removed from raft" -e "worker role" -e "raft member" | sort | uniq -c'
node1 Ready Reachable
node2 Ready Leader
node3 Ready
managers=2
ledger
      1 msg="failed to get worker role after manager stop, forcing certificate renewal
      1 msg="failed to get worker role after manager stop, restarting manager
      1 msg="manager removed from raft cluster, stopping manager
```

- **`node1 Ready Reachable`**: node1 is a manager again, a member of Raft, 30 seconds after it started.
- **`node3 Ready`**, no manager status: node3, started a moment later, is not yet back in Raft.
- **`managers=2`**.
- **`ledger`**: and still no `late`, though node1 had it in its own log.
- The three lines from node1's daemon log tell how. In swarmkit's `node/node.go`:

```go
	select {
	case <-done:
		return false, runErr
	case <-workerRole:
		log.G(ctx).Info("role changed to worker, stopping manager")
		clearData = true
	case <-m.RemovedFromRaft():
		log.G(ctx).Info("manager removed from raft cluster, stopping manager")
		clearData = true
	case <-ctx.Done():
		return false, ctx.Err()
	}
	return clearData, nil
```

- **`manager removed from raft cluster, stopping manager`**: the new swarm has no Raft member for node1's old ID, and **`clearData = true`** throws node1's own Raft data away, `late` with it.

```go
			if !wasRemoved {
				log.G(ctx).Warn("failed to get worker role after manager stop, restarting manager")
				return nil
			}
			// We need to be extra careful about restarting the
			// manager. It may cause the node to wrongly join under
			// a new Raft ID. Since we didn't see a role change
			// yet, force a certificate renewal. If the certificate
			// comes back with a worker role, we know we shouldn't
			// restart the manager. However, if we don't see
			// workerRole get closed, it means we didn't switch to
			// a worker certificate, either because we couldn't
			// contact a working CA, or because we've been
			// re-promoted. In this case, we must assume we were
			// re-promoted, and restart the manager.
			log.G(ctx).Warn("failed to get worker role after manager stop, forcing certificate renewal")

			// We can safely reset this timer without stopping/draining the timer
			// first because the only way the code has reached this point is if the timer
			// has already expired - if the role changed or the context were canceled,
			// then we would have returned already.
			timer.Reset(roleChangeTimeout)

			renewer.Renew()
```

- **`roleChangeTimeout`**, 16 seconds, twice: node1 waits for its role to change to worker, asks for a new certificate (**`forcing certificate renewal`**), and waits again. Its node record still says `manager`, so the certificate comes back as a manager's, and **`restarting manager`**: node1 joins Raft under a new ID.

From node1 now:

```console runnable
$ ssh -n node1 "docker service ls --format '{{.Name}}'; docker node ls --format '{{.Hostname}} {{.ManagerStatus}}'"
ledger
node1 Reachable
node2 Leader
node3
```

- **`ledger`**: node1 shows the swarm of the backup.
- **`node1 Reachable`**, **`node2 Leader`**, and node3 still on its way.

So an old manager that comes back rejoins the restored swarm, and whatever it held that the backup did not is gone. If an old machine must not rejoin, empty its `/var/lib/docker/swarm` before its Docker starts again.

```quiz
id: restore-key
question: A swarm with autolock was backed up in March, and its key was rotated in April. Which key opens the backup?
options:
  - text: The March key, current when the backup was taken
    correct: true
  - text: The April key
    why: "A rotation re-encrypts the files of the managers that are up. A backup is not one of them, like node3 above, which was down during a rotation."
  - text: Either one
    why: "Files open with the key they were last encrypted with. node2 above refused the old key once it had the new one."
  - text: None; a backup holds the keys in the clear
    why: "It holds the directory as it was: the TLS key and the Raft key encrypted with the unlock key of that moment."
explain: Store each backup with the unlock key that was current when it was taken.
```

## Autolock and a lost majority

The last lesson rebuilt a swarm from one manager with `--force-new-cluster`. With autolock, that path is closed. A fresh swarm with three managers and autolock on, then node2 and node3 stopped for good:

```console runnable
$ for n in node2 node3; do ssh -n $n sudo sandbox-dockerd stop; done; sleep 15; docker info -f '{{.Swarm.LocalNodeState}} | {{.Swarm.Error}}'; docker swarm init --force-new-cluster; docker info -f '{{.Swarm.LocalNodeState}}'; sudo ls /var/lib/docker/swarm
active | rpc error: code = DeadlineExceeded desc = context deadline exceeded
Error response from daemon: Swarm is encrypted and needs to be unlocked before it can be used. Please use "docker swarm unlock" to unlock it.
inactive
certificates
docker-state.json
raft
state.json
worker
```

- **`active | … context deadline exceeded`**: 15 seconds later node1 still says `active`. It was unlocked before the others went, and it has no leader to answer.
- **`Swarm is encrypted and needs to be unlocked before it can be used.`**: but node1 was not locked. `Init` stops the running node and starts a new one from a fresh `nodeStartConfig` (the excerpt above), and that config has no unlock key: the new node cannot read its own encrypted keys.
- **`inactive`**: on that failure `Init` sets **`c.nr = nil`**. node1 is in no swarm at all, as far as the daemon can tell.
- **`certificates`**, **`raft`** and the rest: still on disk. With `ForceNewCluster`, a failed init skips **`clearPersistentState`**.

This is the bug reported in moby/moby#36852, open since 2018. Restart Docker, and try again:

```console runnable
$ sudo sandbox-dockerd restart >/dev/null; docker info -f '{{.Swarm.LocalNodeState}}'; docker swarm init --force-new-cluster
locked
Error response from daemon: This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state. Please run this command on a manager node or promote the current node to a manager.
```

- **`locked`**: the files are read again at start.
- **`This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state.`**: a locked node is not a manager until it is unlocked, so `init --force-new-cluster` stops at **`!c.nr.nodeState.IsManager()`** and returns **`errSwarmNotManager`**.

So unlock first. In the background this time, since it does not come back:

```console runnable
$ s=$(date +%s); (docker swarm unlock < /home/learner/lab/swarm/unlock.key; echo "unlock: exit $? after $(($(date +%s)-s)) s") > /home/learner/lab/swarm/unlock.out 2>&1 & sleep 30; docker info -f '{{.Swarm.LocalNodeState}} | {{.Swarm.Error}}'; cat /home/learner/lab/swarm/unlock.out; echo "$(wc -c < /home/learner/lab/swarm/unlock.out) bytes so far"
pending | rpc error: code = Unknown desc = The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.
0 bytes so far
```

- **`pending | … The swarm does not have a leader.`**: the key was right. node1 is running again as a manager, and looking for a majority.
- **`0 bytes so far`**: after 30 seconds, `docker swarm unlock` has neither succeeded nor failed.

Why it waits (from the source, `daemon/cluster/swarm.go`, the end of `UnlockSwarm`):

```go
	config := nr.config
	config.lockKey = key
	if err := nr.Stop(); err != nil {
		return err
	}
	nr, err = c.newNodeRunner(config)
	if err != nil {
		return err
	}

	c.mu.Lock()
	c.nr = nr
	c.mu.Unlock()

	if err := <-nr.Ready(); err != nil {
		if errors.Is(err, errSwarmLocked) {
			return invalidUnlockKey{}
		}
		return errors.Errorf("swarm component could not be started: %v", err)
	}
	return nil
}
```

- **`config.lockKey = key`**: the key goes into the node's config, in memory only.
- **`nr.Stop()`** and **`c.newNodeRunner(config)`**: the locked node is replaced by one that can read the keys.
- **`<-nr.Ready()`**: and then the call waits until that node is ready, which for a manager takes a leader. There is no timeout. `UnlockSwarm` starts with `c.controlMutex.Lock()`, like `Init`, `Join` and `Leave`, so those wait behind it on this daemon.

Bring back one more manager, unlocked with the same key:

```console runnable
$ ssh -n node2 sudo sandbox-dockerd start >/dev/null; ssh node2 timeout 120 docker swarm unlock < /home/learner/lab/swarm/unlock.key; echo "node2: exit $?"; cat /home/learner/lab/swarm/unlock.out; docker info -f '{{.Swarm.LocalNodeState}}'; docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'
node2: exit 0
unlock: exit 0 after 45 s
active
node1 Ready Leader
node2 Ready Reachable
node3 Unknown Unreachable
```

- **`node2: exit 0`**: node2's unlock, which also waited, until node1 and node2 together made a majority.
- **`unlock: exit 0 after 45 s`**: node1's unlock, back at last.
- **`node1 Ready Leader`**, **`node2 Ready Reachable`**: two of three, a majority. **`node3 Unknown Unreachable`**: still stopped.

Put together, for a swarm with autolock and several managers:

- A manager that is up but has lost its majority cannot force a new cluster: the new node starts without the key.
- A manager that restarts while the majority is gone starts locked, and its unlock waits for that majority.
- A backup of such a swarm restored on one machine is the same: it starts locked, its unlock waits for managers that no longer exist, and `init --force-new-cluster` refuses a locked node.

The way out is the one the admin guide gives first for any lost quorum: "The best way to recover is to bring the missing manager nodes back online." A backup of a swarm with **one** manager restores with an unlock alone, since that manager is its own majority: that is the last task below.

```quiz
id: locked-no-majority
question: Two of the three managers of an autolocked swarm are gone for good. The third restarts, locked. What does `docker swarm unlock` with the right key do?
options:
  - text: It waits, with no timeout, for a majority that will not come
    correct: true
  - text: It unlocks the manager, and `docker swarm init --force-new-cluster` then rebuilds the swarm
    why: "The unlock does not return without a leader. And on an unlocked manager without a majority, `--force-new-cluster` starts a node without the key."
  - text: It fails with `invalid key provided`
    why: "The key is right. The manager is waiting for a leader, not rejecting the key."
  - text: It fails at once with `The swarm does not have a leader`
    why: "That is what `docker info` reports meanwhile. The unlock itself waits."
explain: With autolock, a swarm that lost its majority recovers when enough managers come back.
```

```mistakes
- **Storing the unlock key on the manager it unlocks**, or in the same place as the backups. Whoever has both has everything autolock was meant to protect.
- **Throwing the old key away right after a rotation.** A manager that was down during the rotation opens only with the old key.
- **Losing the key that was current when a backup was taken.** A rotation since then does not re-encrypt the backup. Store each backup with its key.
- **Taking a backup with Docker running.** The docs call it a "hot" backup, "not recommended", with results "less predictable when restoring".
- **Backing up with too few managers to spare.** With three managers, stopping one for a backup leaves no room for another failure. Five leave room for one.
- **Turning on autolock without a plan for restarts.** Every manager restart, planned or not, needs someone with the key before that manager does any work again.
- **Expecting `--force-new-cluster` to rescue an autolocked swarm** that has lost its majority for good. It cannot, today: bring the missing managers back instead.
- **Waiting on `docker swarm unlock` with no majority.** It does not fail: it waits for one, and holds up every other swarm command on that daemon meanwhile.
```

## Practice

```task
id: lock-swarm
title: Lock the swarm
goal: |
  Turn on autolock, and save the unlock key, just the key, in `~/lab/swarm/unlock.key`.
hints: ["`docker swarm unlock-key -q` prints only the key."]
setup: |
  @include shared/cluster.sh
checks:
  - name: Autolock is on
    run: docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}'
    expect: "true"
  - name: The saved key is the current unlock key
    run: '[ "$(cat /home/learner/lab/swarm/unlock.key)" = "$(docker swarm unlock-key -q)" ] && echo same'
    expect: same
solution: |
  docker swarm update --autolock=true
  docker swarm unlock-key -q > /home/learner/lab/swarm/unlock.key
```

```task
id: unlock-after-restart
title: Unlock after a restart
goal: |
  Docker on node1 has just restarted, and node1 is locked. Unlock it with the key in `~/lab/swarm/unlock.key`.
hints: ["`docker swarm unlock` reads the key from its input."]
setup: |
  @include shared/cluster.sh
  # autolock on, its key saved, and Docker on node1 restarted
  [ "$(docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}')" = true ] || docker swarm update --autolock=true >/dev/null
  docker swarm unlock-key -q >/home/learner/lab/swarm/unlock.key
  sudo sandbox-dockerd restart >/dev/null
checks:
  - name: node1 is unlocked and back in the swarm
    run: docker info -f '{{.Swarm.LocalNodeState}}'
    expect: active
  - name: node1 answers as a manager
    run: docker node inspect -f '{{.Spec.Role}}' self
    expect: manager
  - name: Autolock is still on
    run: docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}'
    expect: "true"
solution: docker swarm unlock < /home/learner/lab/swarm/unlock.key
```

```task
id: rotate-key
title: Rotate the unlock key
goal: |
  The swarm is autolocked, and its key is in `~/lab/swarm/unlock.key`. Rotate the key. Keep the old one in `~/lab/swarm/old.key`, for a manager that may have missed the change, and save the new one in `~/lab/swarm/unlock.key`.
hints:
  - Copy the old key before rotating.
  - "`docker swarm unlock-key --rotate -q` rotates and prints only the new key."
setup: |
  @include shared/cluster.sh
  # autolock on, its key saved, no old key yet
  [ "$(docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}')" = true ] || docker swarm update --autolock=true >/dev/null
  docker swarm unlock-key -q >/home/learner/lab/swarm/unlock.key
  rm -f /home/learner/lab/swarm/old.key
checks:
  - name: unlock.key holds the current key
    run: '[ "$(cat /home/learner/lab/swarm/unlock.key)" = "$(docker swarm unlock-key -q)" ] && echo same'
    expect: same
  - name: old.key holds a key that is no longer current
    run: '[ "$(cat /home/learner/lab/swarm/old.key)" != "$(docker swarm unlock-key -q)" ] && grep -c "^SWMKEY-1-" /home/learner/lab/swarm/old.key'
    expect: "1"
solution: |
  cp /home/learner/lab/swarm/unlock.key /home/learner/lab/swarm/old.key
  docker swarm unlock-key --rotate -q > /home/learner/lab/swarm/unlock.key
```
```task
id: backup-swarm
title: Back up the swarm
goal: |
  Back up node1's swarm state to `~/lab/swarm/swarm-backup.tar.gz`: stop Docker on node1, archive `/var/lib/docker/swarm`, then start Docker again, and unlock node1 if it is locked.
hints:
  - "`sudo sandbox-dockerd stop` and `sudo sandbox-dockerd start` stop and start Docker on this node."
  - "`sudo tar -czf … -C /var/lib/docker swarm` stores the paths as `swarm/…`: the folder is root's."
setup: |
  @include shared/cluster.sh
checks:
  - name: The archive holds raft, certificates and state.json
    run: tar -tzf /home/learner/lab/swarm/swarm-backup.tar.gz | cut -d/ -f2 | grep -E '^(raft|certificates|state\.json)$' | sort -u | tr '\n' ' '
    expect: certificates raft state.json
  - name: node1 is running and unlocked
    run: docker info -f '{{.Swarm.LocalNodeState}}'
    expect: active
solution: |
  sudo sandbox-dockerd stop
  sudo tar -czf /home/learner/lab/swarm/swarm-backup.tar.gz -C /var/lib/docker swarm
  sudo sandbox-dockerd start
  docker swarm unlock < /home/learner/lab/swarm/unlock.key
```

```task
id: restore-swarm
title: Restore a removed service
goal: |
  Someone removed the service **ledger** by mistake. `~/lab/swarm/ledger-backup.tar.gz` was taken while it still ran, and `~/lab/swarm/unlock.key` holds the key from that time. Restore node1's swarm state from the backup, so ledger runs again.
hints:
  - "Stop Docker, replace `/var/lib/docker/swarm` with the backup's `swarm` directory (both with `sudo`: the folder is root's), and start Docker."
  - The restored swarm is locked, like any autolocked manager that starts.
setup: |
  @include shared/cluster.sh
  # node1 as the only manager, autolocked; a backup taken while ledger ran; then ledger removed
  docker node demote node2 node3 >/dev/null 2>&1
  [ "$(docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}')" = true ] || docker swarm update --autolock=true >/dev/null
  docker swarm unlock-key -q >/home/learner/lab/swarm/unlock.key
  docker service inspect ledger >/dev/null 2>&1 || docker service create -q --name ledger --replicas 2 nginx:alpine >/dev/null
  sudo sandbox-dockerd stop
  sudo tar -czf /home/learner/lab/swarm/ledger-backup.tar.gz -C /var/lib/docker swarm
  sudo sandbox-dockerd start >/dev/null
  docker swarm unlock </home/learner/lab/swarm/unlock.key
  docker service rm ledger >/dev/null
checks:
  - name: ledger runs 2 of 2 again
    run: docker service ls --filter name=ledger --format '{{.Replicas}}'
    expect: 2/2
    within: 60
  - name: node1 leads the swarm
    run: docker node inspect -f '{{.ManagerStatus.Leader}}' self
    expect: "true"
  - name: node2 and node3 are back
    run: docker node ls --format '{{.Hostname}} {{.Status}}' | sort | tr '\n' ' '
    expect: node1 Ready node2 Ready node3 Ready
    within: 30
solution: |
  sudo sandbox-dockerd stop
  sudo rm -rf /var/lib/docker/swarm
  sudo tar -xzf /home/learner/lab/swarm/ledger-backup.tar.gz -C /var/lib/docker
  sudo sandbox-dockerd start
  docker swarm unlock < /home/learner/lab/swarm/unlock.key
  docker service ls
```
