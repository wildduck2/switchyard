---
id: secrets-and-configs
title: Secrets and configs
summary: Services need passwords and configuration files, and neither belongs in an image or in environment variables anyone can read with `docker inspect`. The swarm keeps secrets encrypted and hands each one only to the nodes running a task that uses it, as a file on a per-container tmpfs. Configs do the same for files that are not secret. Create both and read the limits; follow a secret from the managers to the node and into the container; set targets, owners and modes, and the mistakes the CLI lets through; fill templates per task; rotate secrets and configs without downtime; and use them in stacks, where they cannot be changed in place.
minutes: 40
objectives:
  - Create secrets and configs, and explain where each is stored and who can read it
  - Mount them into services with the right target, owner and mode, and avoid the pitfalls in each field
  - Use templated configs and secrets, and know which fields they can see
  - Rotate a secret or a config under the same path without stopping the service
  - Declare secrets and configs in a stack, and change one by giving it a new name
sources:
  - title: "Manage sensitive data with Docker secrets"
    url: https://docs.docker.com/engine/swarm/secrets/
  - title: "Store configuration data using Docker configs"
    url: https://docs.docker.com/engine/swarm/configs/
  - title: "docker secret create"
    url: https://docs.docker.com/reference/cli/docker/secret/create/
  - title: "docker config create"
    url: https://docs.docker.com/reference/cli/docker/config/create/
  - title: "docker service create: secrets and configs"
    url: https://docs.docker.com/reference/cli/docker/service/create/#secret
resources:
  - title: "Compose: secrets"
    url: https://docs.docker.com/reference/compose-file/secrets/
    kind: reference
    note: "The top-level `secrets` element, with `file`, `environment` and `external`."
  - title: "Compose: configs"
    url: https://docs.docker.com/reference/compose-file/configs/
    kind: reference
    note: "The top-level `configs` element, for files that are not secret."
  - title: "moby: daemon/container_operations_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/container_operations_unix.go
    kind: reference
    note: "How a node writes secrets and configs into a container's tmpfs."
  - title: "swarmkit: template/context.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/vendor/github.com/moby/swarmkit/v2/template/context.go
    kind: reference
    note: "The fields and functions a templated secret or config can use."
  - title: "postgres image: Docker secrets"
    url: https://hub.docker.com/_/postgres
    kind: docs
    note: "See the \"Docker Secrets\" section: the `_FILE` variables many official images read."
---

## A secret, created on a manager

[[security]] kept secrets out of images and out of `docker inspect`. A swarm has a store built for them. A **secret** is a named blob of data, such as a password, a key or a certificate, kept by the managers and handed to the tasks that ask for it. Create one from standard input with `-`:

```console runnable
$ printf 'labpass' | docker secret create db_password -; docker secret ls; docker secret inspect db_password
co5y0z0jg9mwtgvvr3aqlr4ar
ID                          NAME          DRIVER    CREATED                  UPDATED
co5y0z0jg9mwtgvvr3aqlr4ar   db_password             Less than a second ago   Less than a second ago
[
    {
        "ID": "co5y0z0jg9mwtgvvr3aqlr4ar",
        "Version": {
            "Index": 21
        },
        "CreatedAt": "2026-10-05T20:08:19.195108094Z",
        "UpdatedAt": "2026-10-05T20:08:19.195108094Z",
        "Spec": {
            "Name": "db_password",
            "Labels": {}
        }
    }
]
```

- **`printf 'labpass'`**: `printf` and not `echo`, so the secret has no trailing newline. Everything the command reads becomes the secret, byte for byte.
- **`co5y0z0jg9mw…`**: the new secret's ID, printed by `docker secret create`.
- **`docker secret ls`**: `ID`, `NAME`, `DRIVER` (empty: the swarm keeps the data itself), and when it was created and updated.
- **`docker secret inspect`**: the record has an ID, a `Version`, the times and a `Spec` with the **`Name`** and **`Labels`**. There is **no data**. No command or API call gives a secret's content back.

What the managers do with it (from the docs):

> When you add a secret to the swarm, Docker sends the secret to the swarm manager over a mutual TLS connection. The secret is stored in the Raft log, which is encrypted. The entire Raft log is replicated across the other managers, ensuring the same high availability guarantees for secrets as for the rest of the swarm management data.

## What a secret may be

```console runnable
$ printf '' | docker secret create empty -; printf x | docker secret create 'bad/name' -; printf x | docker secret create db_password -; head -c 512000 /dev/zero | docker secret create big -; head -c 511999 /dev/zero | docker secret create big - >/dev/null && docker secret ls --format '{{.Name}}'; docker secret create nofile; docker secret rm big
error reading from STDIN: data is empty
Error response from daemon: rpc error: code = InvalidArgument desc = invalid name, only 64 [a-zA-Z0-9-_.] characters allowed, and the start and end character must be [a-zA-Z0-9]
Error response from daemon: rpc error: code = AlreadyExists desc = secret db_password already exists
Error response from daemon: rpc error: code = InvalidArgument desc = secret data must be larger than 0 and less than 512000 bytes
big
db_password
secret file is required
big
```

- **`error reading from STDIN: data is empty`**: the CLI refuses an empty secret before sending anything.
- **`invalid name, only 64 [a-zA-Z0-9-_.] characters allowed, and the start and end character must be [a-zA-Z0-9]`**: `bad/name` has a slash. The managers refused it.
- **`secret db_password already exists`**: names are unique, and a secret cannot be overwritten.
- **`secret data must be larger than 0 and less than 512000 bytes`**: 512,000 bytes is too big; **`big`** with 511,999 bytes was created.
- **`secret file is required`**: with no `-` and no file name, there is nothing to read.

The limits come from swarmkit (from the source, swarmkit `api/validation/secrets.go`):

```go
// MaxSecretSize is the maximum byte length of the `Secret.Spec.Data` field.
const MaxSecretSize = 500 * 1024 // 500KB

// ValidateSecretPayload validates the secret payload size
func ValidateSecretPayload(data []byte) error {
	if len(data) >= MaxSecretSize || len(data) < 1 {
		return fmt.Errorf("secret data must be larger than 0 and less than %d bytes", MaxSecretSize)
	}
	return nil
}
```

- **`500 * 1024`**: 512,000 bytes, and `>=` makes the limit itself too big: at most 511,999 bytes.

and the names (from the source, swarmkit `manager/controlapi/common.go`):

```go
// configs and secrets have different naming requirements from tasks and services
var isValidConfigOrSecretName = regexp.MustCompile(`^[a-zA-Z0-9]+(?:[a-zA-Z0-9-_.]*[a-zA-Z0-9])?$`)
```

```go
func validateConfigOrSecretAnnotations(m api.Annotations) error {
	if m.Name == "" {
		return status.Errorf(codes.InvalidArgument, "name must be provided")
	} else if len(m.Name) > 64 || !isValidConfigOrSecretName.MatchString(m.Name) {
		// if the name doesn't match the regex
		return status.Errorf(codes.InvalidArgument,
			"invalid name, only 64 [a-zA-Z0-9-_.] characters allowed, and the start and end character must be [a-zA-Z0-9]")
	}
	return nil
}
```

- **`^[a-zA-Z0-9]+(?:[a-zA-Z0-9-_.]*[a-zA-Z0-9])?$`**: letters, digits, `-`, `_` and `.`, starting and ending with a letter or digit, at most 64 characters. Configs follow the same rule.

## A secret in a task

Give the secret to a service with `--secret`. The service is held on node1 here, so that `docker exec` can look inside its container:

```console runnable
$ docker service create -d -q --name app --constraint node.hostname==node1 --secret db_password busybox sleep infinity >/dev/null; until [ -n "$(docker ps -q -f label=com.docker.swarm.service.name=app)" ]; do sleep 1; done; c=$(docker ps -q -f label=com.docker.swarm.service.name=app); docker exec $c ls -l /run/secrets; docker exec $c cat /run/secrets/db_password; echo; docker exec $c sh -c 'echo x > /run/secrets/db_password'; docker exec $c grep secrets /proc/self/mountinfo
total 4
-r--r--r--    1 root     root             7 Oct  5 20:08 db_password
labpass
sh: line 0: can't create /run/secrets/db_password: Read-only file system
458 434 0:142 /co5y0z0jg9mwtgvvr3aqlr4ar /run/secrets/db_password ro,relatime master:66 - tmpfs tmpfs ro
```

- **`--secret db_password`**: the short form. The secret becomes the file **`/run/secrets/db_password`**.
- **`-r--r--r-- … root root 7`**: owned by root, readable by everyone in the container, 7 bytes: `labpass`.
- **`Read-only file system`**: the task cannot change it.
- **`… /co5y0z0jg9mwtgvvr3aqlr4ar /run/secrets/db_password ro,relatime … - tmpfs tmpfs ro`**: the container's mount table. The fourth field is the path **inside** the mounted filesystem, a file named after the **secret's ID**; the fifth is where it appears. After the `-`: the filesystem type, **`tmpfs`**, memory and not disk, mounted **`ro`**.

The service holds a reference, and the container holds nothing:

```console runnable
$ docker service inspect -f '{{json .Spec.TaskTemplate.ContainerSpec.Secrets}}' app; docker secret inspect -f '{{.ID}}' db_password; c=$(docker ps -q -f label=com.docker.swarm.service.name=app); docker inspect -f '{{json .Config.Env}} {{json .Mounts}}' $c
[{"File":{"Name":"db_password","UID":"0","GID":"0","Mode":292},"SecretID":"co5y0z0jg9mwtgvvr3aqlr4ar","SecretName":"db_password"}]
co5y0z0jg9mwtgvvr3aqlr4ar
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"] []
```

- **`"File":{"Name":"db_password","UID":"0","GID":"0","Mode":292}`**: the target file, its owner and its mode. **`292`** is decimal for octal **`0444`**, `r--r--r--`.
- **`"SecretID":"co5y0z0j…"`**, **`"SecretName":"db_password"`**: the CLI turned the name into the ID, the one `docker secret inspect` shows.
- **`["PATH=…"]`** and **`[]`**: the container's environment holds no password, and `docker inspect` lists no mounts for it.

## Where the file lives on the node

On node1, the Engine keeps a small tmpfs per container for its secrets and configs:

```console runnable
$ c=$(docker ps -q --no-trunc -f label=com.docker.swarm.service.name=app); grep mounts/secrets /proc/self/mountinfo | sed "s/$c/<container-id>/"; sudo ls -l /var/lib/docker/containers/$c/mounts/secrets; sudo sh -c "cat /var/lib/docker/containers/$c/mounts/secrets/*"; echo; sudo ls /var/lib/docker/swarm/raft; sudo grep -rl labpass /var/lib/docker/swarm || echo 'labpass: not found under /var/lib/docker/swarm'
405 404 0:142 / /var/lib/docker/containers/<container-id>/mounts/secrets ro,relatime shared:66 - tmpfs tmpfs ro
total 4
-r--r--r-- 1 root root 7 Oct  5 20:12 a4q9s4ofpifp82315vceaf7g6
labpass
snap-v3-encrypted
wal-v3-encrypted
labpass: not found under /var/lib/docker/swarm
```

- **`/var/lib/docker/containers/<container-id>/mounts/secrets`**, **`tmpfs`**, **`ro`**: the per-container tmpfs. The Engine mounts it, writes the files, then remounts it read-only.
- **`a4q9s4ofpifp…`**: the one file in it, named after the secret's ID (a new ID: this is a new swarm). The container's `/run/secrets/db_password` is a bind mount of this file.
- **`labpass`**: in the tmpfs, on the node running the task, the secret is plain text. Root on that node can read it.
- **`snap-v3-encrypted`**, **`wal-v3-encrypted`**: the manager's Raft storage, the snapshots and the write-ahead log, both encrypted.
- **`labpass: not found under /var/lib/docker/swarm`**: the password is nowhere in plain text in the swarm's own files.

The Engine code (from the source, moby `daemon/container_operations_unix.go`):

```go
// createSecretsDir is used to create a dir suitable for storing container secrets.
// In practice this is using a tmpfs mount and is used for both "configs" and "secrets"
func (daemon *Daemon) createSecretsDir(ctr *container.Container) error {
	// retrieve possible remapped range start for root UID, GID
	uid, gid := daemon.idMapping.RootPair()
	dir, err := ctr.SecretMountPath()
	if err != nil {
		return errors.Wrap(err, "error getting container secrets dir")
	}

	// create tmpfs
	if err := user.MkdirAllAndChown(dir, 0o700, uid, gid); err != nil {
		return errors.Wrap(err, "error creating secret local mount path")
	}

	tmpfsOwnership := fmt.Sprintf("uid=%d,gid=%d", uid, gid)
	if err := mount.Mount("tmpfs", dir, "tmpfs", "nodev,nosuid,noexec,"+tmpfsOwnership); err != nil {
		return errors.Wrap(err, "unable to setup secret mount")
	}
	return nil
}
```

- **`"nodev,nosuid,noexec,"`**: no device files, no setuid programs and nothing executable from it. Configs share the same tmpfs (below).

and the paths (from the source, moby `daemon/container/container.go`):

```go
// SecretFilePath returns the path to the location of a secret on the host.
func (container *Container) SecretFilePath(secretRef swarmtypes.SecretReference) (string, error) {
	secrets, err := container.SecretMountPath()
	if err != nil {
		return "", err
	}
	return filepath.Join(secrets, secretRef.SecretID), nil
}

func getSecretTargetPath(r *swarmtypes.SecretReference) string {
	if filepath.IsAbs(r.File.Name) {
		return r.File.Name
	}

	return filepath.Join(containerSecretMountPath, r.File.Name)
}
```

- **`filepath.Join(secrets, secretRef.SecretID)`**: on the node, one file per **secret ID**.
- **`containerSecretMountPath`**: `/run/secrets`. A relative target goes there; an absolute target is used as it is.

When the task goes, so does the tmpfs:

```console runnable
$ c=$(docker ps -q --no-trunc -f label=com.docker.swarm.service.name=app); docker service rm app; while docker inspect $c >/dev/null 2>&1; do sleep 1; done; grep -c mounts/secrets /proc/self/mountinfo; sudo ls /var/lib/docker/containers/$c
app
0
ls: cannot access '/var/lib/docker/containers/b3c9a32f4c517338ebccc64620899a935a54fd99fbfb870b61008b5375183e32': No such file or directory
```

- **`0`**: no secrets tmpfs left in node1's mount table.
- **`No such file or directory`**: the container's whole directory is gone.

The docs:

> A node only has access to (encrypted) secrets if the node is a swarm manager or if it is running service tasks which have been granted access to the secret. When a container task stops running, the decrypted secrets shared to it are unmounted from the in-memory filesystem for that container and flushed from the node's memory.

## What a secret never reaches

```console runnable
$ c=$(docker ps -q -f label=com.docker.swarm.service.name=app); docker commit $c snap >/dev/null; docker run --rm snap ls -l /run/secrets; docker run --rm snap wc -c /run/secrets/db_password; docker rmi -f snap >/dev/null; ssh -n node2 docker secret ls
total 0
-rw-r--r--    1 root     root             0 Oct  5 20:08 db_password
0 /run/secrets/db_password
Error response from daemon: This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state. Please run this command on a manager node or promote the current node to a manager.
```

- **`docker commit`** then **`ls -l /run/secrets`** in the new image: **`db_password`**, **`0`** bytes, `-rw-r--r--`. The image keeps the empty file the runtime created as a mount point, never the content. (The docs' example shows `No such file or directory` here.)
- **`This node is not a swarm manager.`**: node2, a worker, cannot even list secrets. Only managers answer for the swarm's state.

```quiz
id: secret-where
question: A service uses the secret `db_password`. Where does the password exist in plain text?
options:
  - text: In the tmpfs of each running task's container, on the nodes running those tasks
    correct: true
  - text: In the managers' Raft log
    why: "The Raft log is encrypted; a search for the password under `/var/lib/docker/swarm` found nothing."
  - text: In `docker secret inspect`
    why: "Inspect shows the name, labels and dates, never the data."
  - text: In the container's environment
    why: "Secrets are files. `.Config.Env` held only `PATH`."
explain: The managers keep secrets encrypted. A node gets one only for a task that uses it, writes it into an in-memory tmpfs for that container, and removes it with the container.
```

## Target, owner and mode

The long form of `--secret` sets the file:

```console runnable
$ docker service create -d -q --name opts --constraint node.hostname==node1 --secret source=db_password,target=db.pw,uid=1000,gid=1000,mode=0400 --secret source=db_password,target=/etc/app/password busybox sleep infinity >/dev/null; until [ -n "$(docker ps -q -f label=com.docker.swarm.service.name=opts)" ]; do sleep 1; done; c=$(docker ps -q -f label=com.docker.swarm.service.name=opts); docker exec $c ls -ln /run/secrets/db.pw /etc/app/password; docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.File.Name}} {{.File.UID}}:{{.File.GID}} {{.File.Mode}}{{println}}{{end}}' opts
-r--r--r--    1 0        0                7 Oct  5 20:08 /etc/app/password
-r--r--r--    1 0        0                7 Oct  5 20:08 /run/secrets/db.pw
db.pw 1000:1000 -r--------
/etc/app/password 0:0 -r--r--r--
```

- **`source=db_password,target=db.pw,uid=1000,gid=1000,mode=0400`**: a file named `db.pw` in `/run/secrets`, owned by 1000, readable only by its owner.
- **`source=db_password,target=/etc/app/password`**: the same secret again, as an **absolute** path, with the default owner and mode.
- **`db.pw 1000:1000 -r--------`** and **`/etc/app/password 0:0 -r--r--r--`**: the service asks for two different files.
- **`-r--r--r-- 1 0 0`** on **both** files: the container got neither `1000` nor `0400`.

Both targets point to one file on the node. It is named after the secret's ID (above), so the second reference rewrote the file the first one had written, and both mounts show the result:

```go
		if err := os.WriteFile(fPath, secret.Spec.Data, s.File.Mode); err != nil {
			return errors.Wrap(err, "error injecting secret")
		}

		uid, err := strconv.Atoi(s.File.UID)
		if err != nil {
			return err
		}
		gid, err := strconv.Atoi(s.File.GID)
		if err != nil {
			return err
		}

		if err := os.Chown(fPath, ruid+uid, rgid+gid); err != nil {
			return errors.Wrap(err, "error setting ownership for secret")
		}
		if err := os.Chmod(fPath, s.File.Mode); err != nil {
			return errors.Wrap(err, "error setting file mode for secret")
		}
```

- **`os.WriteFile(fPath, …)`**, **`os.Chown`**, **`os.Chmod`**: run once per reference, on the same `fPath`. The last reference wins for everyone.

So give each secret to a service once. To have two files with different owners, create two secrets.

The `mode` is read as a number in Go syntax (from the source, docker/cli `opts/swarmopts/secret.go`):

```go
	options := &swarm.SecretReference{
		File: &swarm.SecretReferenceFileTarget{
			UID:  "0",
			GID:  "0",
			Mode: 0o444,
		},
	}
```

```go
		case "mode":
			m, err := strconv.ParseUint(val, 0, 32)
			if err != nil {
				return fmt.Errorf("invalid mode specified: %v", err)
			}

			options.File.Mode = os.FileMode(m)
```

- **`UID: "0"`**, **`GID: "0"`**, **`Mode: 0o444`**: the defaults.
- **`strconv.ParseUint(val, 0, 32)`**: base `0` means a leading `0` makes the number octal. Without it, the number is decimal:

```console runnable
$ docker service create -d -q --name dec --constraint node.hostname==node1 --secret source=db_password,target=dec.pw,mode=400 busybox sleep infinity >/dev/null; until [ -n "$(docker ps -q -f label=com.docker.swarm.service.name=dec)" ]; do sleep 1; done; c=$(docker ps -q -f label=com.docker.swarm.service.name=dec); docker exec $c ls -l /run/secrets/dec.pw; docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{printf "%d %o" .File.Mode .File.Mode}}{{end}}' dec; docker service rm dec >/dev/null
-rw--w----    1 root     root             7 Oct  5 20:08 /run/secrets/dec.pw
400 620
```

- **`mode=400`**: decimal 400, which is octal **`620`**: **`-rw--w----`**, writable by the owner (on a read-only mount) and by the group. Write the leading zero: `mode=0400`.

## Mistakes caught early, and late

```console runnable
$ docker service create -d --name bad --secret nope busybox sleep infinity; docker service create -d --name bad --secret db_password --secret source=db_password,target=db_password busybox sleep infinity; docker service create -d --name bad --secret source=db_password,mode=rw busybox sleep infinity; docker service create -d --name bad --secret source=db_password,where=x busybox sleep infinity
secret not found: nope
duplicate secret target for db_password not allowed
invalid argument "source=db_password,mode=rw" for "--secret" flag: invalid mode specified: strconv.ParseUint: parsing "rw": invalid syntax

Usage:  docker service create [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker service create --help' for more information
invalid argument "source=db_password,where=x" for "--secret" flag: invalid field in secret request: where

Usage:  docker service create [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker service create --help' for more information
```

- **`secret not found: nope`**: the CLI looks up the names before sending the service.
- **`duplicate secret target for db_password not allowed`**: two references with the same target file.
- **`invalid mode specified: strconv.ParseUint: parsing "rw": invalid syntax`**: the mode is a number, not letters.
- **`invalid field in secret request: where`**: the fields are `source` (or `src`), `target`, `uid`, `gid` and `mode`.

One mistake gets through:

```console runnable
$ docker service create -d -q --name byname --secret source=db_password,uid=nobody busybox sleep infinity >/dev/null; for i in $(seq 30); do docker service ps --format '{{.Error}}' byname | grep -q . && break; sleep 1; done; docker service ps --no-trunc --format '{{.CurrentState}} | {{.Error}}' byname | grep -m1 -v '| $'; docker service rm byname >/dev/null
Failed less than a second ago | "starting container failed: strconv.Atoi: parsing "nobody": invalid syntax"
```

- **`uid=nobody`**: the CLI and the managers accept any string.
- **`Failed … starting container failed: strconv.Atoi: parsing "nobody": invalid syntax`**: the node turns the UID into a number when it writes the file (`strconv.Atoi(s.File.UID)` in the code above). A name fails there, on every attempt. Use numeric IDs.

## A secret in use

```console runnable
$ docker secret rm db_password; docker secret ls --format '{{.Name}}'
Error response from daemon: rpc error: code = InvalidArgument desc = secret 'db_password' is in use by the following services: opts, app
db_password
```

- **`secret 'db_password' is in use by the following services: opts, app`**: a secret cannot be removed while a service refers to it, running or not.

```quiz
id: secret-mode
question: You run `docker service create --secret source=key,mode=400 …`. What mode does the file get?
options:
  - text: 0620, `rw--w----`, because 400 without a leading zero is decimal
    correct: true
  - text: 0400, `r--------`
    why: "Only `mode=0400` is octal. `400` is read as decimal 400."
  - text: The command fails, because the mode is not octal
    why: "Any number is accepted. Only letters such as `rw` are refused."
  - text: 0444, the default
    why: "The mode was set; it is just not the number you meant."
explain: The CLI parses the mode with Go's base-0 rules. A leading `0` makes it octal; without one, 400 is decimal, which is octal 620.
```

## Configs

A **config** is the same thing for data that is not secret: a configuration file kept by the managers and mounted into the tasks that use it, so the image can stay generic. An nginx site:

```console runnable
$ cd /home/learner/lab/sec && cat site.conf && docker config create site_conf site.conf && docker config ls && docker config inspect --pretty site_conf
server {
  listen 80;
  location / { return 200 "configured v1\n"; }
}
z8ox26qig1ev75oles5gmrwzw
ID                          NAME        CREATED                  UPDATED
z8ox26qig1ev75oles5gmrwzw   site_conf   Less than a second ago   Less than a second ago
ID:			z8ox26qig1ev75oles5gmrwzw
Name:			site_conf
Created at:            	2026-10-05 20:08:51.103360553 +0000 utc
Updated at:            	2026-10-05 20:08:51.103360553 +0000 utc
Data:
server {
  listen 80;
  location / { return 200 "configured v1\n"; }
}
```

- **`docker config create site_conf site.conf`**: from a file this time (`-` reads standard input, as for secrets). The output is the ID.
- **`docker config ls`**: like `docker secret ls`, without a driver column.
- **`docker config inspect --pretty`**: **`Data:`** shows the content. Configs are not secret, and the API returns their data.

Use it in a service, twice:

```console runnable
$ docker service create -d -q --name proxy --constraint node.hostname==node1 --config source=site_conf,target=/etc/nginx/conf.d/default.conf --config site_conf --publish 8084:80 nginx:alpine >/dev/null; until wget -qO- -T 2 http://node3:8084 2>/dev/null; do sleep 1; done; c=$(docker ps -q -f label=com.docker.swarm.service.name=proxy); docker exec $c ls -l /etc/nginx/conf.d/default.conf /site_conf; docker exec $c grep -e conf.d -e site_conf /proc/self/mountinfo; docker config inspect -f '{{.ID}}' site_conf
configured v1
-r--r--r--    1 root     root            71 Oct  5 20:08 /etc/nginx/conf.d/default.conf
-r--r--r--    1 root     root            71 Oct  5 20:08 /site_conf
579 570 0:166 /z8ox26qig1ev75oles5gmrwzw /site_conf ro,relatime master:75 - tmpfs tmpfs ro
583 570 0:166 /z8ox26qig1ev75oles5gmrwzw /etc/nginx/conf.d/default.conf ro,relatime master:75 - tmpfs tmpfs ro
z8ox26qig1ev75oles5gmrwzw
```

- **`--config source=site_conf,target=/etc/nginx/conf.d/default.conf`**: replaces nginx's default site. **`configured v1`** from node3, through the routing mesh, comes from this file.
- **`--config site_conf`**: the short form. A config's default target is **`/site_conf`**, at the root of the container's filesystem, where a secret's is `/run/secrets/<name>`.
- **`-r--r--r-- … root root 71`**: the same default owner and mode as secrets.
- **`/z8ox26qig1ev… … - tmpfs tmpfs ro`**: both are bind mounts of one file, named after the **config's ID**, on a read-only tmpfs: the same per-container tmpfs as secrets (from the source, moby `daemon/container/container_unix.go`):

```go
// ConfigFilePath returns the path to the on-disk location of a config.
// On unix, configs are always considered secret
func (container *Container) ConfigFilePath(configRef swarmtypes.ConfigReference) (string, error) {
	mounts, err := container.SecretMountPath()
	if err != nil {
		return "", err
	}
	return filepath.Join(mounts, configRef.ConfigID), nil
}
```

- **`On unix, configs are always considered secret`**: the file sits next to the secrets, in `mounts/secrets`, in memory.

The same owner rules as secrets, too:

```console runnable
$ docker service create -d -q --name cfgname --config source=site_conf,target=/x.conf,uid=nginx nginx:alpine >/dev/null; for i in $(seq 30); do docker service ps --format '{{.Error}}' cfgname | grep -q . && break; sleep 1; done; docker service ps --no-trunc --format '{{.CurrentState}} | {{.Error}}' cfgname | grep -m1 -v '| $'; docker service rm cfgname >/dev/null; docker config rm site_conf
Failed less than a second ago | "starting container failed: strconv.Atoi: parsing "nginx": invalid syntax"
Error response from daemon: rpc error: code = InvalidArgument desc = config 'site_conf' is in use by the following service: proxy
```

- **`uid=nginx`**: **`strconv.Atoi: parsing "nginx": invalid syntax`**: the task fails. The docs say otherwise:

  > You can set the ownership (`uid` and `gid`) for the config, using either the numerical ID or the name of the user or group.

  On Linux, only numbers work.
- **`config 'site_conf' is in use by the following service: proxy`**: a config in use cannot be removed either.

## Templates

A secret or config created with **`--template-driver golang`** is a Go template, filled in on the node for each task:

```console runnable
$ cd /home/learner/lab/sec && cat hello.tmpl && docker config create --template-driver golang hello hello.tmpl && printf 'user-{{ .Service.Name }}' | docker secret create --template-driver golang tsec - && docker config inspect -f '{{json .Spec.Templating}}' hello
service={{ .Service.Name }} slot={{ .Task.Slot }}
node={{ .Node.Hostname }} {{ .Node.Platform.OS }}/{{ .Node.Platform.Architecture }}
greeting={{ env "GREETING" }} missing=[{{ env "NOPE" }}]
password={{ secret "db_password" }}
node-env={{ env "NODE" }}
268oeyx5k2n0mcy966dwt6pmp
wsa2uf6k0g5utmohay2rri3lt
{"Name":"golang"}
```

- **`{{ .Service.Name }}`**, **`{{ .Task.Slot }}`**, **`{{ .Node.Hostname }}`**, **`{{ .Node.Platform.OS }}`**: fields about the task.
- **`{{ env "GREETING" }}`**: a variable from the service's environment.
- **`{{ secret "db_password" }}`**: the content of a secret the service has, by its **target** name.
- **`printf 'user-{{ .Service.Name }}' | docker secret create --template-driver golang tsec -`**: secrets can be templates too.
- **`{"Name":"golang"}`**: the config stores the template as written. Nothing is filled in on the manager.

A global service, so that each node fills in its own copy:

```console runnable
$ docker service create -d -q --name tpl --mode global -e GREETING=hi -e 'NODE={{.Node.Hostname}}' --secret db_password --secret tsec --config source=hello,target=/hello.txt busybox sleep infinity >/dev/null; sleep 8; for n in node1 node2; do ssh -n $n 'c=$(docker ps -q -f label=com.docker.swarm.service.name=tpl); docker exec $c cat /hello.txt; docker exec $c printenv NODE; docker exec $c cat /run/secrets/tsec; echo'; done; docker node ls --format '{{.ID}} {{.Hostname}}' | head -2
service=tpl slot=z0djvpele5zjuehtynuqebn5n
node= /
greeting=hi missing=[]
password=labpass
node-env=node1
node1
user-tpl
service=tpl slot=rz9y4rl9e3d1da8ankw192px0
node= /
greeting=hi missing=[]
password=labpass
node-env=node2
node2
user-tpl
z0djvpele5zjuehtynuqebn5n node1
rz9y4rl9e3d1da8ankw192px0 node2
```

- **`service=tpl`**: the service name.
- **`slot=z0djvpele5zj…`** on node1, **`slot=rz9y4rl9e3d1…`** on node2: a global service's tasks have no slot number, so the node's ID stands in (see `docker node ls` at the end).
- **`node= /`**: **empty**. `.Node.Hostname` and `.Node.Platform` are blank in a config or secret.
- **`greeting=hi`**, **`missing=[]`**: an unset variable gives an empty string, not an error.
- **`password=labpass`**: the secret, now inside a config file.
- **`node-env=node1`**, **`node-env=node2`**, and **`printenv NODE`**: the service sets **`-e 'NODE={{.Node.Hostname}}'`**. Service templates (the services lesson) do get the node, and `env` sees the result. That is the way to put the node's name into a config.
- **`user-tpl`**: the templated secret.

The context and its fallback (from the source, swarmkit `template/context.go`):

```go
func NewContext(n *api.NodeDescription, t *api.Task) (ctx Context) {
	ctx.Service.ID = t.ServiceID
	ctx.Service.Name = t.ServiceAnnotations.Name
	ctx.Service.Labels = t.ServiceAnnotations.Labels

	ctx.Node.ID = t.NodeID

	// Add node information to context only if we have them available
	if n != nil {
		ctx.Node.Hostname = n.Hostname
		ctx.Node.Platform = Platform{
			Architecture: n.Platform.Architecture,
			OS:           n.Platform.OS,
		}
	}
	ctx.Task.ID = t.ID
	ctx.Task.Name = naming.Task(t)

	if t.Slot != 0 {
		ctx.Task.Slot = fmt.Sprint(t.Slot)
	} else {
		// fall back to node id for slot when there is no slot
		ctx.Task.Slot = t.NodeID
	}

	return
}
```

- **`if n != nil`**: the node fields are only filled when the node's description is passed in.
- **`ctx.Task.Slot = t.NodeID`**: the fallback for a slot of 0, as for global services.

and the Engine creates the getter for secrets and configs with no node (from the source, moby `daemon/cluster/executor/container/executor.go`):

```go
func (e *executor) Controller(t *api.Task) (exec.Controller, error) {
	dependencyGetter := template.NewTemplatedDependencyGetter(agent.Restrict(e.dependencies, t), t, nil)
```

- **`t, nil)`**: the last argument is the node description, so `.Node.Hostname` and `.Node.Platform` stay empty in payloads.

The three functions a payload may call (from the source, swarmkit `template/context.go`):

```go
func (ctx *PayloadContext) Expand(s string) (string, error) {
	funcMap := template.FuncMap{
		"secret": ctx.secretGetter,
		"config": ctx.configGetter,
		"env":    ctx.envGetter,
	}
```

Failures happen on the node, when the task starts:

```console runnable
$ docker service create -d -q --name nosec --config source=hello,target=/hello.txt busybox sleep infinity >/dev/null; docker config create --template-driver jinja jcfg /home/learner/lab/sec/hello.tmpl >/dev/null && docker service create -d -q --name jinja --config source=jcfg,target=/j.txt busybox sleep infinity >/dev/null; for i in $(seq 30); do docker service ps --format '{{.Error}}' nosec | grep -q . && break; sleep 1; done; docker service ps --no-trunc --format '{{.CurrentState}} | {{.Error}}' nosec | grep -m1 -v '| $'; for i in $(seq 30); do docker service ps --format '{{.Error}}' jinja | grep -q . && break; sleep 1; done; docker service ps --no-trunc --format '{{.CurrentState}} | {{.Error}}' jinja | grep -m1 -v '| $'; docker service rm nosec jinja >/dev/null; sleep 2; docker config rm jcfg >/dev/null
Failed less than a second ago | "starting container failed: unable to get config from config store: failed to expand templated config 268oeyx5k2n0mcy966dwt6pmp: template: expansion:4:12: executing "expansion" at <secret "db_password">: error calling secret: secret target db_password not found"
Failed less than a second ago | "starting container failed: unable to get config from config store: failed to expand templated config kom2sz804xewsam4ef7lzblwx: unrecognized template type"
```

- **`nosec`**: the same config in a service **without** the secret: **`error calling secret: secret target db_password not found`**. A template can only read what the service was given.
- **`jinja`**: **`unrecognized template type`**. The managers stored a config with `--template-driver jinja` without a word; only `golang` exists.

## Rotating a secret

A secret cannot be changed. To rotate one, create a new secret and swap it in under the **same target**, so the application reads the same path:

```console runnable
$ printf 'labpass2' | docker secret create db_password_v2 - >/dev/null; docker service update -d --secret-add source=db_password_v2,target=db_password app; docker service update --detach=false -q --secret-rm db_password --secret-add source=db_password_v2,target=db_password app >/dev/null; c=$(docker ps -q -f label=com.docker.swarm.service.name=app); docker exec $c cat /run/secrets/db_password; echo; docker service ps app --format '{{.Name}} {{.DesiredState}} {{.CurrentState}}'
Error response from daemon: rpc error: code = InvalidArgument desc = secret references 'db_password' and 'db_password_v2' have a conflicting target: 'db_password'
labpass2
app.1 Running Running 5 seconds ago
app.1 Shutdown Shutdown 5 seconds ago
```

- **`--secret-add source=db_password_v2,target=db_password`** alone: **`secret references 'db_password' and 'db_password_v2' have a conflicting target: 'db_password'`**. The old reference is still there.
- **`--secret-rm db_password --secret-add source=db_password_v2,target=db_password`**: in **one** update, the CLI removes first, then adds:

```go
func getUpdatedSecrets(ctx context.Context, apiClient client.SecretAPIClient, flags *pflag.FlagSet, secrets []*swarm.SecretReference) ([]*swarm.SecretReference, error) {
	newSecrets := []*swarm.SecretReference{}

	toRemove := buildToRemoveSet(flags, flagSecretRemove)
	for _, secret := range secrets {
		if _, exists := toRemove[secret.SecretName]; !exists {
			newSecrets = append(newSecrets, secret)
		}
	}

	if flags.Changed(flagSecretAdd) {
		values := flags.Lookup(flagSecretAdd).Value.(*swarmopts.SecretOpt).Value()

		addSecrets, err := ParseSecrets(ctx, apiClient, values)
		if err != nil {
			return nil, err
		}
		newSecrets = append(newSecrets, addSecrets...)
	}

	return newSecrets, nil
}
```

- **`labpass2`**: the new password, at the same path.
- **`app.1 Running`** and **`app.1 Shutdown`**: the change in the task template replaced the task, under the update policy (the previous lessons). A running container never sees a secret change; it is replaced by one that has the new file.

Then remove the old secret, once nothing uses it:

```console runnable
$ docker secret rm db_password; docker service rm opts tpl >/dev/null; sleep 2; docker secret rm db_password tsec; docker config rm hello
Error response from daemon: rpc error: code = InvalidArgument desc = secret 'db_password' is in use by the following services: opts, tpl
db_password
tsec
hello
```

- **`in use by the following services: opts, tpl`**: two other services still had it.
- **`docker secret rm db_password tsec`** after removing them: both gone, and **`hello`** too.

The docs' rotation of a database password adds a step in the middle: give the service **both** secrets, the old one under a new target, change the password in the database while both are readable, then drop the old one. The swarm swaps files; the application must accept the new password.

## Rotating a config

The same way, with `--config-rm` and `--config-add`:

```console runnable
$ cd /home/learner/lab/sec && sed -i 's/v1/v2/' site.conf && docker config create site_conf_v2 site.conf >/dev/null && docker service update --detach=false -q --config-rm site_conf --config-add source=site_conf_v2,target=/etc/nginx/conf.d/default.conf proxy >/dev/null; wget -qO- http://node3:8084; docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Configs}}{{.ConfigName}} -> {{.File.Name}}{{println}}{{end}}' proxy; docker service rm proxy app >/dev/null; sleep 2; docker config rm site_conf site_conf_v2; docker secret rm db_password_v2
configured v2
site_conf_v2 -> /etc/nginx/conf.d/default.conf

site_conf
site_conf_v2
db_password_v2
```

- **`configured v2`**: the new file, served.
- **`site_conf_v2 -> /etc/nginx/conf.d/default.conf`**: the only reference left. **`--config-rm site_conf`** removed **every** reference to `site_conf`, the `/site_conf` file too. Removal is by name, not by target.

```command
id: secret-rotate
question: Service `api` reads `/run/secrets/token` from the secret `token_v1`. Swap in the secret `token_v2` at the same path, in one command.
accept: ['docker service update --secret-rm token_v1 --secret-add source=token_v2,target=token api']
pattern: '^docker service update (--secret-rm token_v1 --secret-add (source|src)=token_v2,target=token|--secret-add (source|src)=token_v2,target=token --secret-rm token_v1) api$'
placeholder: docker service update …
```

## Secrets and configs in a stack

A stack file declares them at the top level and gives them to services:

```console runnable
$ cd /home/learner/lab/sec && sed -i 's/v2/v1/' site.conf && printf 'LABKEYID0001' | docker secret create api_key - >/dev/null && cat compose.yaml && docker stack deploy --detach=false -q -c compose.yaml stk; docker secret ls --format '{{.Name}} {{.Labels}}'; docker config ls --format '{{.Name}}'
services:
  web:
    image: nginx:alpine
    ports:
      - "8085:80"
    environment:
      DB_PASSWORD_FILE: /run/secrets/db_password
    secrets:
      - db_password
      - source: api_key
        target: api.key
        uid: "101"
        gid: "101"
        mode: 0400
    configs:
      - source: site
        target: /etc/nginx/conf.d/default.conf

secrets:
  db_password:
    file: ./db_password.txt
  api_key:
    external: true

configs:
  site:
    file: ./site.conf
Creating network stk_default
Creating secret stk_db_password
Creating config stk_site
Creating service stk_web
api_key
stk_db_password com.docker.stack.namespace=stk
stk_site
```

- **`DB_PASSWORD_FILE: /run/secrets/db_password`**: a variable that names a **file** to read the value from, so the value itself is never in the environment. nginx ignores it; it is here to show the convention. The docs:

  > Many of the Docker Official Images in the Docker library, such as the wordpress image used in the above examples, have been updated in this way. […] such as `WORDPRESS_DB_PASSWORD`, also have variants which can read their values from a file (`WORDPRESS_DB_PASSWORD_FILE`).
- **`- db_password`**: the short form, `/run/secrets/db_password`.
- **`source: api_key`**, **`target: api.key`**, **`uid: "101"`**, **`mode: 0400`**: the long form. `uid` and `gid` are strings in the file; `mode` is a number.
- **`file: ./db_password.txt`**: the stack creates the secret from this file.
- **`external: true`**: the secret must already exist (`api_key`, created first). The stack only uses it.
- **`Creating secret stk_db_password`**, **`Creating config stk_site`**: the stack's own secrets and configs get its prefix and its label, **`com.docker.stack.namespace=stk`**. **`api_key`** keeps its name and has no label.

```console runnable
$ cd /home/learner/lab/sec && docker stack config -c compose.yaml | sed -n '/secrets:/,/^[a-z]/p' | head -12; docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.SecretName}} -> {{.File.Name}} {{.File.UID}}:{{.File.GID}} {{.File.Mode}}{{println}}{{end}}' stk_web
    secrets:
      - source: db_password
      - source: api_key
        target: api.key
        uid: "101"
        gid: "101"
        mode: 256
secrets:
api_key -> api.key 101:101 -r--------
stk_db_password -> db_password 0:0 -r--r--r--
```

- **`mode: 256`**: YAML read `0400` as octal, and `docker stack config` prints the number in decimal: 256 = 0o400.
- **`- source: db_password`**: the short form, written out.
- **`api_key -> api.key 101:101 -r--------`**: the long form, as given.
- **`stk_db_password -> db_password 0:0 -r--r--r--`**: the short form, with the defaults from the stack converter:

```go
	uid := config.UID
	gid := config.GID
	if uid == "" {
		uid = "0"
	}
	if gid == "" {
		gid = "0"
	}
	mode := config.Mode
	if mode == nil {
		mode = new(uint32(0o444))
	}
```

```console runnable
$ n=$(docker service ps -f desired-state=running --format '{{.Node}}' stk_web); ssh -n $n 'c=$(docker ps -q -f label=com.docker.swarm.service.name=stk_web); docker exec $c ls -ln /run/secrets; docker exec $c sh -c "cat \$DB_PASSWORD_FILE"; echo'; wget -qO- http://node1:8085
total 8
-r--------    1 101      101             12 Oct  5 20:09 api.key
-r--r--r--    1 0        0                7 Oct  5 20:09 db_password
labpass
configured v1
```

- **`-r-------- 1 101 101 … api.key`**: owned by UID 101, nginx's user in `nginx:alpine`.
- **`labpass`**: read through **`$DB_PASSWORD_FILE`**.
- **`configured v1`**: nginx serves the config.

Now change the password in the file and deploy again:

```console runnable
$ cd /home/learner/lab/sec && printf 'labpass2' > db_password.txt && docker stack deploy -q -c compose.yaml stk
Since --detach=false was not specified, tasks will be created in the background.
In a future release, --detach=false will become the default.
failed to update secret stk_db_password: Error response from daemon: rpc error: code = InvalidArgument desc = only updates to Labels are allowed
```

- **`failed to update secret stk_db_password: … only updates to Labels are allowed`**: the stack tried to update the existing secret with new data, and the managers refused (from the source, swarmkit `manager/controlapi/secret.go`):

```go
		// Check if the Name is different than the current name, or the secret is non-nil and different
		// than the current secret
		if secret.Spec.Annotations.Name != request.Spec.Annotations.Name ||
			(request.Spec.Data != nil && subtle.ConstantTimeCompare(request.Spec.Data, secret.Spec.Data) == 0) {
			return status.Errorf(codes.InvalidArgument, "only updates to Labels are allowed")
		}

		// We only allow updating Labels
		secret.Meta.Version = *request.SecretVersion
		secret.Spec.Annotations.Labels = request.Spec.Annotations.Labels
```

- **`subtle.ConstantTimeCompare`**: the data is compared without leaking timing; any difference is refused. Only labels can change.

So give a changed secret a **new name** with `name:`:

```console runnable
$ cd /home/learner/lab/sec && sed -i 's|    file: ./db_password.txt|    name: stk_db_password_v2\n    file: ./db_password.txt|' compose.yaml && sed -n '/^secrets:/,/^configs:/p' compose.yaml && docker stack deploy --detach=false -q -c compose.yaml stk; docker secret ls --format '{{.Name}}'
secrets:
  db_password:
    name: stk_db_password_v2
    file: ./db_password.txt
  api_key:
    external: true

configs:
Creating secret stk_db_password_v2
Updating service stk_web (id: tj06pdafz4fpt9563dc47y6zd)
api_key
stk_db_password
stk_db_password_v2
```

- **`name: stk_db_password_v2`**: the secret's name in the swarm. The key `db_password`, the target and the service's view stay the same.
- **`Creating secret stk_db_password_v2`** and **`Updating service stk_web`**: a new secret, and the service rolls to it.
- **`stk_db_password`**: the old one is still there, unused. Deploying does not clean up secrets.

A common way is a variable, `name: stk_db_password_${PW_VERSION}`, set in the shell when deploying (stacks read no `.env` file, the previous lesson).

```console runnable
$ docker stack rm --detach=false stk; docker secret ls --format '{{.Name}}'; docker config ls --format '{{.Name}}'; docker secret rm api_key
Removing service stk_web
Removing secret stk_db_password_v2
Removing secret stk_db_password
Removing config stk_site
Removing network stk_default
api_key
api_key
```

- **`Removing secret stk_db_password_v2`**, **`Removing secret stk_db_password`**, **`Removing config stk_site`**: `docker stack rm` removes every secret and config with the stack's label, used or not.
- **`api_key`**: the external secret stays, since the stack never created it.

```quiz
id: stack-secret-change
question: You edit the file behind a stack's secret and run `docker stack deploy` again. What happens?
options:
  - text: The deploy fails, because a secret's data cannot be updated
    correct: true
  - text: The secret is updated and the tasks are replaced
    why: "Secrets are immutable: `only updates to Labels are allowed`."
  - text: The secret is updated, but running tasks keep the old file
    why: "The secret is never updated at all."
  - text: The old secret is removed and a new one created
    why: "Deploy only creates and updates. Give the secret a new `name:` to make a new one."
explain: The stack sends the new data as an update, and the managers refuse any change but labels. Change the secret's `name:` so the stack creates a new secret and rolls the service to it.
```

## Drivers, and why not environment variables

```console runnable
$ printf x | docker secret create --driver nope s2 -; docker secret create --driver nope s2; docker service create -d -q --name envpw -e DB_PASSWORD=labpass busybox sleep infinity >/dev/null; docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Env}}' envpw; docker service rm envpw >/dev/null
when using secret driver secret data must be empty
Error response from daemon: rpc error: code = Unknown desc = plugin "nope" not found
[DB_PASSWORD=labpass]
```

- **`when using secret driver secret data must be empty`**: `--driver` names a **secrets plugin**, which supplies the value itself, so the CLI refuses data.
- **`plugin "nope" not found`**: with no data, the managers look for the plugin.
- **`[DB_PASSWORD=labpass]`**: a password given with `-e` is in the service spec, for anyone who can run `docker service inspect`, and in every container's environment. That is what secrets avoid.

And why secrets are never environment variables (from the docs):

> Docker secrets do not set environment variables directly. This was a conscious decision, because environment variables can unintentionally be leaked between containers (for instance, if you use `--link`).

Windows nodes ([[windows-containers]]) differ, according to the docs:

- Windows has no RAM disk driver, so secrets are written **in clear text** to the container's root disk, and removed when the container stops.
- Files with custom targets are not bind-mounted; they all sit in `C:\ProgramData\Docker\internal\secrets`, with symbolic links to the targets. The default target is `C:\ProgramData\Docker\secrets`.
- `uid`, `gid` and `mode` are not supported.

```mistakes
- **`echo 'pw' | docker secret create …`**: the secret ends with a newline, and the password no longer matches. Use `printf`.
- **Passwords in `-e`.** They show in `docker service inspect` and in every container's environment. Use a secret and a `_FILE` variable where the image supports one.
- **`mode=400`** instead of `mode=0400`. Without the leading zero the number is decimal, and the file becomes `rw--w----`.
- **User or group names in `uid` and `gid`.** The CLI accepts them, and every task then fails with `strconv.Atoi`. Use numbers.
- **The same secret twice in one service** with different owners or modes. Both targets share one file, and the last reference wins for both.
- **`--secret-add` with the old target still in place.** The managers refuse a conflicting target. Put `--secret-rm` in the same command.
- **Editing a stack's secret file and redeploying.** Secrets are immutable. Change the secret's `name:` instead.
- **`{{ .Node.Hostname }}` in a config template.** It comes out empty. Pass it through the environment with `-e NODE={{.Node.Hostname}}` and read it with `{{ env "NODE" }}`.
- **Expecting configs under `/run/secrets`.** A config's default target is `/<name>`, at the root.
```

## Practice

```task
id: app-secret
title: A secret for a service
goal: |
  Create a secret **db_password** holding `labpass` (no trailing newline), and a service **app** from `busybox` running `sleep infinity` that gets the secret.
hints: ["`printf 'labpass' | docker secret create db_password -` avoids a trailing newline."]
setup: |
  @include shared/cluster.sh
checks:
  - name: db_password exists
    run: docker secret inspect -f '{{.Spec.Name}}' db_password
    expect: db_password
  - name: app mounts it at /run/secrets/db_password
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.SecretName}}:{{.File.Name}} {{end}}' app
    expect: db_password:db_password
  - name: A task of app reads exactly labpass from the file
    run: |
      n=$(docker service ps app -f desired-state=running --format '{{.Node}}' | head -1)
      if [ -z "$n" ]; then
        # An empty $n used to vanish from `ssh -n $n '<command>'`, so ssh took the command
        # string as the hostname and said "hostname contains invalid characters" - which
        # tells you nothing about app. Say what the service is actually doing instead.
        echo "no task of app is desired-state=running. Every task it has:"
        docker service ps app --no-trunc --format '{{.Name}} node={{.Node}} desired={{.DesiredState}} current={{.CurrentState}} err={{.Error}}' 2>&1 | head -8
        exit 0
      fi
      ssh -n "$n" 'docker exec $(docker ps -q -f label=com.docker.swarm.service.name=app | head -1) cat /run/secrets/db_password; echo "|"'
    expect: labpass|
    within: 30
solution: |
  printf 'labpass' | docker secret create db_password -
  docker service create --name app --secret db_password busybox sleep infinity
```

```task
id: secret-perms
title: A key only its owner can read
goal: |
  The secret **api_key** exists. Run a service **vault** from `busybox` running `sleep infinity` that gets it as `/run/secrets/api.key`, owned by UID **1000** and GID **1000**, readable by its owner only (mode `0400`).
hints:
  - "The long form of `--secret` takes `source`, `target`, `uid`, `gid` and `mode`."
  - "Write the mode with its leading zero."
setup: |
  @include shared/cluster.sh
  docker secret inspect api_key >/dev/null 2>&1 || printf 'LABKEYID0001' | docker secret create api_key - >/dev/null
checks:
  - name: vault asks for api.key, 1000:1000, mode 0400
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.SecretName}} {{.File.Name}} {{.File.UID}}:{{.File.GID}} {{.File.Mode}}{{end}}' vault
    expect: api_key api.key 1000:1000 -r--------
  - name: The file in the task has that owner and mode
    run: |
      n=$(docker service ps vault -f desired-state=running --format '{{.Node}}' | head -1)
      if [ -z "$n" ]; then
        # An empty $n used to vanish from `ssh -n $n '<command>'`, so ssh took the command
        # string as the hostname and said "hostname contains invalid characters" - which
        # tells you nothing about vault. Say what the service is actually doing instead.
        echo "no task of vault is desired-state=running. Every task it has:"
        docker service ps vault --no-trunc --format '{{.Name}} node={{.Node}} desired={{.DesiredState}} current={{.CurrentState}} err={{.Error}}' 2>&1 | head -8
        exit 0
      fi
      ssh -n "$n" 'docker exec $(docker ps -q -f label=com.docker.swarm.service.name=vault | head -1) ls -ln /run/secrets/api.key' | awk '{print $1, $3, $4}'
    expect: -r-------- 1000 1000
    within: 30
solution: |
  docker service create --name vault --secret source=api_key,target=api.key,uid=1000,gid=1000,mode=0400 busybox sleep infinity
```

```task
id: proxy-config
title: A config file for nginx
goal: |
  Write this nginx site to `~/lab/swarm/proxy/site.conf`, store it as a config **site_conf**, and run a service **proxy** from `nginx:alpine` that mounts it as `/etc/nginx/conf.d/default.conf` and publishes port **8084** to 80:

  ```
  server {
    listen 80;
    location / { return 200 "configured\n"; }
  }
  ```
hints: ["`--config source=site_conf,target=/etc/nginx/conf.d/default.conf`"]
setup: |
  @include shared/cluster.sh
checks:
  - name: site_conf holds the site
    run: docker config inspect -f '{{printf "%s" .Spec.Data}}' site_conf | grep -c 'return 200'
    expect: "1"
  - name: proxy mounts it as the default site
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Configs}}{{.ConfigName}}:{{.File.Name}}{{end}}' proxy
    expect: site_conf:/etc/nginx/conf.d/default.conf
  - name: Every node answers with the configured page
    run: for n in node1 node2 node3; do wget -qO- -T 3 http://$n:8084; done | tr '\n' ' '
    expect: configured configured configured
    within: 30
solution: |
  mkdir -p /home/learner/lab/swarm/proxy && cd /home/learner/lab/swarm/proxy
  printf 'server {\n  listen 80;\n  location / { return 200 "configured\\n"; }\n}\n' > site.conf
  docker config create site_conf site.conf
  docker service create --name proxy --config source=site_conf,target=/etc/nginx/conf.d/default.conf --publish 8084:80 nginx:alpine
  cd /home/learner/lab
```

```task
id: rotate-secret
title: Rotate the password
goal: |
  Create **db_password_v2** holding `labpass2`. Update **app** so it uses the new secret under the **same file name**, `/run/secrets/db_password`. Then remove the old **db_password**.
hints: ["`--secret-rm` and `--secret-add source=…,target=…` go in one `docker service update`."]
setup: |
  @include shared/cluster.sh
  docker secret inspect db_password >/dev/null 2>&1 || docker secret inspect db_password_v2 >/dev/null 2>&1 || printf 'labpass' | docker secret create db_password - >/dev/null
  docker service inspect app >/dev/null 2>&1 || docker service create -q --name app --secret db_password busybox sleep infinity >/dev/null
checks:
  - name: app uses db_password_v2 as /run/secrets/db_password
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.SecretName}}:{{.File.Name}} {{end}}' app
    expect: db_password_v2:db_password
  - name: The old secret is gone
    run: docker secret ls --format '{{.Name}}' | grep -cx db_password
    expect: "0"
  - name: The task reads the new password
    run: |
      n=$(docker service ps app -f desired-state=running --format '{{.Node}}' | head -1)
      if [ -z "$n" ]; then
        # An empty $n used to vanish from `ssh -n $n '<command>'`, so ssh took the command
        # string as the hostname and said "hostname contains invalid characters" - which
        # tells you nothing about app. Say what the service is actually doing instead.
        echo "no task of app is desired-state=running. Every task it has:"
        docker service ps app --no-trunc --format '{{.Name}} node={{.Node}} desired={{.DesiredState}} current={{.CurrentState}} err={{.Error}}' 2>&1 | head -8
        exit 0
      fi
      ssh -n "$n" 'docker exec $(docker ps -q -f label=com.docker.swarm.service.name=app | head -1) cat /run/secrets/db_password'
    expect: labpass2
    within: 30
solution: |
  printf 'labpass2' | docker secret create db_password_v2 -
  docker service update --secret-rm db_password --secret-add source=db_password_v2,target=db_password app
  docker secret rm db_password
```

```task
id: stack-secret-rotate
title: A new password for a stack
goal: |
  The stack **vault** runs from `~/lab/swarm/vault/compose.yaml`, and its service reads `/run/secrets/db_password`, made from `db_password.txt`. Change the password to `labpass2` and redeploy, so that the running task reads **`labpass2`** from the same path.
hints:
  - "Editing the file and redeploying fails: a secret's data cannot be updated."
  - "Give the secret a new `name:` under the top-level `secrets:` key."
setup: |
  @include shared/cluster.sh
  mkdir -p /home/learner/lab/swarm/vault && cd /home/learner/lab/swarm/vault
  printf 'labpass' > db_password.txt
  cat > compose.yaml <<'EOF'
  services:
    web:
      image: busybox
      command: ["sleep", "infinity"]
      secrets:
        - db_password

  secrets:
    db_password:
      file: ./db_password.txt
  EOF
  docker stack deploy --detach=false -c compose.yaml vault >/dev/null 2>&1
  cd /home/learner/lab
checks:
  - name: The service still reads the secret as db_password
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.File.Name}}{{end}}' vault_web
    expect: db_password
  - name: The task reads labpass2
    run: |
      n=$(docker service ps vault_web -f desired-state=running --format '{{.Node}}' | head -1)
      if [ -z "$n" ]; then
        # An empty $n used to vanish from `ssh -n $n '<command>'`, so ssh took the command
        # string as the hostname and said "hostname contains invalid characters" - which
        # tells you nothing about vault_web. Say what the service is actually doing instead.
        echo "no task of vault_web is desired-state=running. Every task it has:"
        docker service ps vault_web --no-trunc --format '{{.Name}} node={{.Node}} desired={{.DesiredState}} current={{.CurrentState}} err={{.Error}}' 2>&1 | head -8
        echo "--- and whether the redeploy converged:"
        docker service inspect vault_web -f 'update={{if .UpdateStatus}}{{.UpdateStatus.State}}{{else}}none{{end}} secrets={{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.SecretName}} {{end}}' 2>&1
        docker secret ls --format '{{.Name}}' 2>&1 | head -6 | sed 's/^/  secret: /'
        exit 0
      fi
      ssh -n "$n" 'docker exec $(docker ps -q -f label=com.docker.swarm.service.name=vault_web | head -1) cat /run/secrets/db_password'
    expect: labpass2
    within: 40
solution: |
  cd /home/learner/lab/swarm/vault
  printf 'labpass2' > db_password.txt
  sed -i 's|    file: ./db_password.txt|    name: vault_db_password_v2\n    file: ./db_password.txt|' compose.yaml
  docker stack deploy --detach=false -c compose.yaml vault
  cd /home/learner/lab
```
