---
id: autolock-and-backups
title: Autolock and backups
summary: Everything a swarm knows, from services to secrets, lives in a few files on each manager. Lock those files with a key only you hold, so a stolen disk reveals nothing, then back them up and restore them, so a lost manager, or a service removed by mistake, is not the end.
minutes: 16
objectives:
  - Say what a manager keeps in `/var/lib/docker/swarm`
  - Turn on autolock, and unlock a manager after it restarts
  - Back up a manager's swarm state safely
  - Restore a swarm from a backup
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
  - title: "moby/moby#36852"
    url: https://github.com/moby/moby/issues/36852
    kind: article
    note: "The open issue about `--force-new-cluster` on an autolocked swarm."
---

## What a manager keeps

A manager's swarm state is one directory:

```console
$ ls /var/lib/docker/swarm
certificates  docker-state.json  raft  state.json  worker
```

- `raft/` holds the Raft log and its snapshots: every service, network, node, secret and config. It is encrypted.
- `certificates/` holds the node's TLS certificate and key, and the swarm's root CA certificate.
- The JSON files record this node's own settings, such as the address it listens on.

The Raft log is encrypted, but by default the key that decrypts it is stored in the same directory. Anyone with a copy of a manager's disk, or of one of its backups, can read every secret.

## Autolock

With **autolock**, the key that opens the Raft log and the TLS key is itself encrypted with an **unlock key** that the swarm prints once and then keeps only in memory:

```console
$ docker swarm update --autolock=true
Swarm updated.
To unlock a swarm manager after it restarts, run the `docker swarm unlock`
command and provide the following key:

    SWMKEY-1-lyMGrDbmWHG5k0ZgJLeeUMqZodZGvUXVPpmdw0LsoZY
```

Store the key where you store other secrets, such as a password manager. While Docker runs, nothing changes. When Docker restarts on a manager, the manager starts **locked**:

```console
$ docker node ls
Error response from daemon: Swarm is encrypted and needs to be unlocked before it can be used. Please use "docker swarm unlock" to unlock it.
$ docker swarm unlock
Enter unlock key:
```

`docker swarm unlock` asks for the key, or reads it from its input: `docker swarm unlock < unlock.key`. Until then, the locked manager takes no part in the swarm and starts none of its tasks. The other managers carry on, and one of them leads.

| Command | Does |
| --- | --- |
| `docker swarm init --autolock` | creates a swarm that is locked from the start |
| `docker swarm unlock-key` | shows the current key, on an unlocked manager |
| `docker swarm unlock-key --rotate` | makes a new key; keep the old one for a while, for managers that were down during the change |
| `docker swarm update --autolock=false` | turns it off again |

Turning autolock off and on again makes a new key, so the one you saved before no longer works.

```quiz
id: autolock-protects
question: What does autolock protect against?
options:
  - text: Someone with a copy of a manager's disk, or a backup of it, reading the swarm's secrets and keys
    correct: true
  - Someone on the network reading traffic between nodes
  - A user without the unlock key running `docker service create`
  - Losing the swarm's state when a manager fails
explain: Traffic between nodes is always encrypted with TLS, and who may run commands depends on access to a manager's Docker socket. Autolock protects the data at rest, at the price of an unlock after every restart.
```

## Backing up

Back up from a manager, with Docker **stopped**, so the Raft files do not change while you copy them. In a swarm of three or five managers, pick one that is not the leader, and the others keep a quorum meanwhile. With one manager, the swarm cannot change anything during the backup, although its containers keep running.

```sh
sandbox-dockerd stop                                             # systemctl stop docker on a real server
tar -czf /root/lab/swarm/swarm-backup.tar.gz -C /var/lib/docker swarm
sandbox-dockerd start
docker swarm unlock < /root/lab/swarm/unlock.key                 # if autolock is on
```

A backup holds the whole swarm as it was at that moment: services, networks, secrets, configs, nodes and certificates. Keep it as carefully as the unlock key, and keep that key's value from the time of the backup with it. A restored swarm needs the key it had then, not today's.

## Restoring

To restore onto a manager, whether the old machine or a new one:

1. Stop Docker.
2. Remove `/var/lib/docker/swarm`.
3. Unpack the backup in its place.
4. Start Docker, and unlock with the key from the time of the backup.
5. If the backup came from a swarm with other managers that no longer exist, run `docker swarm init --force-new-cluster`, so this manager stops waiting for them.

```sh
sandbox-dockerd stop
rm -rf /var/lib/docker/swarm
tar -xzf /root/lab/swarm/swarm-backup.tar.gz -C /var/lib/docker
sandbox-dockerd start
docker swarm unlock < /root/lab/swarm/unlock.key
```

The swarm comes back exactly as it was at the time of the backup. Services removed since then return, and services created since then are gone. Workers that still run reconnect by themselves, since the restored certificates still trust them.

### Autolock and a new cluster

Step 5 has a catch. On an autolocked swarm, `docker swarm init --force-new-cluster` fails, even on an unlocked manager, and the manager drops out of the swarm until Docker restarts:

```console
$ docker swarm init --force-new-cluster
Error response from daemon: Swarm is encrypted and needs to be unlocked before it can be used. Please use "docker swarm unlock" to unlock it.
```

The issue has been open since 2018 ([moby/moby#36852](https://github.com/moby/moby/issues/36852)). While the swarm still has a quorum, turn autolock off, force the new cluster, and turn autolock on again, which prints a new key. Without a quorum, autolock cannot be turned off, so with the Engine used here, an autolocked swarm that lost its majority for good could not be rebuilt this way. That is a reason to run five managers rather than three when you use autolock, and to rehearse a restore before you need one.

```mistakes
- **Keeping the unlock key only on the managers.** A key stored next to the data it protects protects nothing. Keep it with your other secrets, and with each backup.
- **Copying `/var/lib/docker/swarm` while Docker runs.** The Raft files may change mid-copy, and the backup may not restore.
- **Never restoring a backup.** A backup you have not restored is a hope. Rehearse it on a spare machine.
- **Forgetting that a restore rewinds.** Everything since the backup is gone: services, secret rotations, nodes that joined. Write down what changed.
```

## Practice

```task
id: lock-swarm
title: Lock the swarm
goal: |
  Turn on autolock, and save the unlock key, just the key, in `/root/lab/swarm/unlock.key`.
hints: ["`docker swarm unlock-key -q` prints only the key."]
setup: |
  @include shared/cluster.sh
checks:
  - name: Autolock is on
    run: docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}'
    expect: "true"
  - name: The saved key is the current unlock key
    run: '[ "$(cat /root/lab/swarm/unlock.key)" = "$(docker swarm unlock-key -q)" ] && echo same'
    expect: same
solution: |
  docker swarm update --autolock=true
  docker swarm unlock-key -q > /root/lab/swarm/unlock.key
```

```task
id: unlock-after-restart
title: Unlock after a restart
goal: |
  Docker on node1 has just restarted, and node1 is locked. Unlock it with the key in `/root/lab/swarm/unlock.key`.
hints: ["`docker swarm unlock` reads the key from its input."]
setup: |
  @include shared/cluster.sh
  # autolock on, its key saved, and Docker on node1 restarted
  [ "$(docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}')" = true ] || docker swarm update --autolock=true >/dev/null
  docker swarm unlock-key -q >/root/lab/swarm/unlock.key
  sandbox-dockerd restart >/dev/null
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
solution: docker swarm unlock < /root/lab/swarm/unlock.key
```

```task
id: backup-swarm
title: Back up the swarm
goal: |
  Back up node1's swarm state to `/root/lab/swarm/swarm-backup.tar.gz`: stop Docker on node1, archive `/var/lib/docker/swarm`, then start Docker again, and unlock node1 if it is locked.
hints:
  - "`sandbox-dockerd stop` and `sandbox-dockerd start` stop and start Docker on this node."
  - "`tar -czf … -C /var/lib/docker swarm` stores the paths as `swarm/…`."
setup: |
  @include shared/cluster.sh
checks:
  - name: The archive holds raft, certificates and state.json
    run: tar -tzf /root/lab/swarm/swarm-backup.tar.gz | cut -d/ -f2 | grep -E '^(raft|certificates|state\.json)$' | sort -u | tr '\n' ' '
    expect: certificates raft state.json
  - name: node1 is running and unlocked
    run: docker info -f '{{.Swarm.LocalNodeState}}'
    expect: active
solution: |
  sandbox-dockerd stop
  tar -czf /root/lab/swarm/swarm-backup.tar.gz -C /var/lib/docker swarm
  sandbox-dockerd start
  docker swarm unlock < /root/lab/swarm/unlock.key
```

```task
id: restore-swarm
title: Restore a removed service
goal: |
  Someone removed the service **ledger** by mistake. `/root/lab/swarm/ledger-backup.tar.gz` was taken while it still ran, and `/root/lab/swarm/unlock.key` holds the key from that time. Restore node1's swarm state from the backup, so ledger runs again.
hints:
  - Stop Docker, replace `/var/lib/docker/swarm` with the backup's `swarm` directory, and start Docker.
  - The restored swarm is locked, like any autolocked manager that starts.
setup: |
  @include shared/cluster.sh
  # node1 as the only manager, autolocked; a backup taken while ledger ran; then ledger removed
  docker node demote node2 node3 >/dev/null 2>&1
  [ "$(docker info -f '{{.Swarm.Cluster.Spec.EncryptionConfig.AutoLockManagers}}')" = true ] || docker swarm update --autolock=true >/dev/null
  docker swarm unlock-key -q >/root/lab/swarm/unlock.key
  docker service inspect ledger >/dev/null 2>&1 || docker service create -q --name ledger --replicas 2 nginx:alpine >/dev/null
  sandbox-dockerd stop
  tar -czf /root/lab/swarm/ledger-backup.tar.gz -C /var/lib/docker swarm
  sandbox-dockerd start >/dev/null
  docker swarm unlock </root/lab/swarm/unlock.key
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
  sandbox-dockerd stop
  rm -rf /var/lib/docker/swarm
  tar -xzf /root/lab/swarm/ledger-backup.tar.gz -C /var/lib/docker
  sandbox-dockerd start
  docker swarm unlock < /root/lab/swarm/unlock.key
  docker service ls
```
