---
id: apparmor-and-selinux
title: AppArmor and SELinux
summary: "Seccomp decides which system calls a container may make. AppArmor and SELinux, the security modules most Linux distributions ship, decide which files, sockets and mounts those calls may reach, and Docker confines every container with one of them when the host runs it. Learn Docker's AppArmor profile and how to change it, SELinux types, levels and relabeled mounts, and why the sandbox accepts every one of these options and enforces none."
minutes: 19
objectives:
  - Tell which security module a host runs, and what Docker does with it by default
  - Run a container with an AppArmor profile of your own, and change `docker-default` for every container
  - Read a container's SELinux label, relabel bind mounts with `z` and `Z`, and know when `label=disable` is the answer
  - Explain why a host without the module, like the sandbox, accepts these options and proves nothing about them
sources:
  - title: AppArmor security profiles for Docker
    url: https://docs.docker.com/engine/security/apparmor/
  - title: "Bind mounts: Configure the SELinux label"
    url: https://docs.docker.com/engine/storage/bind-mounts/#configure-the-selinux-label
  - title: "docker container run: Optional security options"
    url: https://docs.docker.com/reference/cli/docker/container/run/#security-opt
  - title: dockerd reference
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: "Docker's AppArmor template"
    url: https://github.com/moby/profiles/blob/main/apparmor/template.go
    kind: reference
    note: "The rules of docker-default. Copy the version your Engine is built with, not main."
  - title: "AppArmor Quick Profile Language"
    url: https://gitlab.com/apparmor/apparmor/-/wikis/QuickProfileLanguage
    kind: reference
    note: "Rule syntax for files, networks, capabilities and signals."
  - title: container-selinux
    url: https://github.com/containers/container-selinux
    kind: reference
    note: "The SELinux policy that defines container_t and container_file_t on Fedora and RHEL."
---

## Two kinds of security module

A container's process is checked more than once on its way into the kernel. Seccomp, from [[security]], looks at the system call and its arguments. A **Linux security module** (LSM) looks at the object the call reaches: this file, this socket, this mount. Two of them matter for Docker, and a host runs one or the other:

| | AppArmor | SELinux |
| --- | --- | --- |
| Found on | Ubuntu, Debian, SUSE | Fedora, RHEL and its rebuilds |
| Policy is | a profile of path rules per program | a label on every process and file, and rules between labels |
| Docker turns it on | by itself, when the host has it | with `"selinux-enabled": true` in `daemon.json` |
| A container gets | the `docker-default` profile | the `container_t` type and a level of its own |
| One container opts out | `--security-opt apparmor=unconfined` | `--security-opt label=disable` |
| A privileged container | runs unconfined | runs without labels |

The kernel lists the modules it runs, and `docker info` names the one Docker uses as `name=apparmor` or `name=selinux`. The sandbox's kernel, Docker Desktop's, has neither:

```console runnable
$ cat /sys/kernel/security/lsm
capability,bpf,landlock
$ docker info -f '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=cgroupns"]
```

## AppArmor and docker-default

Each time it starts on a host with AppArmor, the daemon renders its **`docker-default`** profile from a template, loads it into the kernel, and gives it to every container that is not privileged and names no other profile. The profile allows files, networking and capabilities, since Docker already limits those, and denies what a container has no business doing:

- mounting file systems
- writing to most of `/proc` and `/sys`, and reading `/proc/kcore`, `/sys/firmware` and `/sys/kernel/security`
- sockets for the kernel's crypto API and for VM sockets
- signals and ptrace from processes under other profiles, except signals from runc, crun, the daemon and unconfined host processes

`docker inspect -f '{{.AppArmorProfile}}' web` names a container's profile, `cat /proc/self/attr/current` inside it shows `docker-default (enforce)`, and `sudo aa-status` lists the profiles loaded and the processes under each. A denial lands in the kernel log, which `dmesg` or `journalctl -k` shows, as a line with `apparmor="DENIED"`, the `operation`, and `profile="docker-default"`.

### A profile for one container

A profile of your own is a file of rules that `apparmor_parser` loads into the kernel under the name it declares. Load it on every host that runs the container, then name it:

```sh
sudo apparmor_parser -r -W /etc/apparmor.d/containers/docker-nginx   # load, or replace
docker run -d --security-opt apparmor=docker-nginx nginx:alpine
sudo apparmor_parser -R /etc/apparmor.d/containers/docker-nginx      # unload
```

In Compose the option goes under `security_opt: ["apparmor=docker-nginx"]`. On a host with AppArmor, a container that names a profile the kernel does not have fails to start. Start the file from `docker-default`'s rules rather than from nothing, and keep its `signal` and `ptrace` rules: they are what lets runc stop the container and the daemon kill it.

### docker-default for every container

Since Engine 29.8, `apparmor-profile` in `daemon.json` points the daemon at a template of your own to render as `docker-default`. It is the way to take something away from every container that the daemon has no option for. Docker's default capabilities include `NET_RAW`, raw sockets that can forge packets on the bridge, and `dockerd` cannot drop a capability for everyone; one AppArmor rule can refuse the sockets:

```sh runnable
f=/etc/docker/apparmor/docker-default
src=https://raw.githubusercontent.com/moby/profiles/61eaf32614c7/apparmor
sudo mkdir -p /etc/docker/apparmor
curl -fsSL $src/template.go | sed -n '/^const baseTemplate = `/,/^`$/p' \
  | sed '1s/^const baseTemplate = `//; $d' | sudo tee $f >/dev/null
# two rules after the one that refuses VM sockets, raw first
sudo sed -i '/deny network vsock,/a \  deny network packet,' $f
sudo sed -i '/deny network vsock,/a \  deny network raw,' $f
jq '. + {"apparmor-profile": "/etc/docker/apparmor/docker-default"}' \
  /etc/docker/daemon.json > /tmp/daemon.json
sudo cp /tmp/daemon.json /etc/docker/daemon.json && sudo sandbox-dockerd restart
```

`61eaf32614c7` is the commit of `moby/profiles` that Engine 29.8.1 is built with, as its `go.mod` says. The template on `main` already uses a field, `.PeerName`, that this Engine does not provide, and a template that fails to render leaves the daemon logging `Failed to load default apparmor profile` and running with the profile it loaded before. Keep the file outside `/etc/apparmor.d`, where the host's AppArmor service would try to load it as it is. On a host with AppArmor, `docker info` then shows `name=apparmor,profile=/etc/docker/apparmor/docker-default`.

The sandbox's daemon reads and parses the template even without AppArmor, so it catches two mistakes, and both stop it from starting:

```console runnable
$ sandbox-dockerd logs | tail -1
failed to start daemon: opening AppArmor profile (/etc/docker/apparmor/docker-default) failed: open /etc/docker/apparmor/docker-default: no such file or directory
$ sandbox-dockerd logs | tail -1
failed to start daemon: parsing AppArmor profile (/etc/docker/apparmor/docker-default) failed: template: apparmor_profile:1: bad character U+007D '}'
```

It cannot catch a field the Engine lacks or a rule AppArmor rejects: only a host with AppArmor renders the template and loads the result.

```quiz
id: template-from-main
question: "On an Ubuntu host with Engine 29.8.1, you point `apparmor-profile` at Docker's template copied from the `main` branch of moby/profiles, which uses `{{.PeerName}}`, and restart. What happens?"
options:
  - "The daemon refuses to start until the template is fixed"
  - text: "The daemon starts, logs `Failed to load default apparmor profile`, and containers keep the docker-default it loaded before"
    correct: true
  - "Containers start unconfined, because docker-default could not be rendered"
  - "The daemon fills in `.PeerName` with the profile's name"
explain: "The daemon only parses the template before starting; rendering and loading happen later, and a failure there is logged while the previous profile stays loaded. Copy the template from the moby/profiles commit in your Engine's go.mod."
```

## SELinux: types and levels

With `"selinux-enabled": true` on a host that runs SELinux and has the container-selinux policy, the daemon labels each container. Its processes run as `system_u:system_r:container_t:s0:c123,c456` and its files as `container_file_t`. The type, `container_t`, may only touch files of type `container_file_t`. The two categories at the end, `c123,c456`, are picked at random for each container, and a process may only touch files whose categories it has. So a process that breaks out of one container, even as root, meets `Permission denied` on the host's files and on every other container's.

`docker inspect` shows a container's labels as `.ProcessLabel` and `.MountLabel`; on the host, `ps -eZ` and `ls -Z` show the labels of processes and files. Three options change them for one container:

| Option | Effect |
| --- | --- |
| `label=level:s0:c100,c200` | fixed categories, so two containers given the same ones share files |
| `label=type:TYPE` | another process type, which a policy of yours must define |
| `label=disable` | no labels: the container is not separated by SELinux at all |

`--privileged` implies `label=disable`, and `docker inspect` shows it in the container's `SecurityOpt`.

### Bind mounts: z and Z

A folder from the host keeps its own label, a user's home is `user_home_t`, so a container gets `Permission denied` reading it, even as root. Two mount options relabel the folder on the host:

| Option | Relabels to | Usable by |
| --- | --- | --- |
| `:z` | `container_file_t` with no categories | every container |
| `:Z` | `container_file_t` with this container's categories | this container only |

```yaml
services:
  web:
    image: nginx:alpine
    volumes:
      - ./site:/usr/share/nginx/html:ro,Z   # only web reads the site
      - type: bind                          # the long form of :z
        source: ./shared
        target: /shared
        bind:
          selinux: z
```

Relabeling changes the files on the host for good. `:Z` on a user's home or on `/usr` locks the programs that used them out, and the host may not boot until the files are relabeled by hand. The SELinux library refuses the worst cases, `/`, `/etc`, `/home`, `/usr`, `/var` and the other top-level system folders, with `SELinux relabeling of /home is not allowed`, but not the folders inside them. `--mount` cannot relabel at all; use `-v` or Compose's `bind.selinux`. Swarm services ignore `z` and `Z`.

When a container needs something that must keep its label, like the Docker socket that the daemon and every client share, relabeling is wrong and `label=disable` for that one container is the usual answer:

```yaml
  monitor:
    image: alpine:3.22
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
    security_opt:
      - label=disable
```

```quiz
id: shared-folder
question: "On a Fedora host with SELinux, `web` and `backup` must both write `./shared`. Which mount do both services use?"
options:
  - "`./shared:/shared:Z`, so the folder gets a private label"
  - text: "`./shared:/shared:z`, so the folder's label has no categories and any container may use it"
    correct: true
  - "`./shared:/shared` with `label=disable` on both, since SELinux cannot share folders"
  - "`--mount type=bind,src=./shared,dst=/shared,z`"
explain: "`:Z` relabels the folder with one container's categories, so whichever service starts second takes it away from the first. `:z` leaves out the categories. `--mount` has no relabeling option."
```

## What the sandbox cannot show

On a kernel without AppArmor or SELinux, Docker stores these options and applies none of them. Every one of these starts in the sandbox:

```console runnable
$ docker run --rm --security-opt apparmor=no-such-profile alpine:3.22 true; echo $?
0
$ docker run --rm --security-opt label=bogus alpine:3.22 true; echo $?
0
$ docker run --rm -v /:/host:Z alpine:3.22 true; echo $?
0
$ docker inspect -f 'apparmor=[{{.AppArmorProfile}}] process=[{{.ProcessLabel}}]' web
apparmor=[] process=[]
```

Only the CLI's own syntax check fails, as `invalid --security-opt: "apparmor"` for an option with no value.

Two fields tell you what happened, and they are not the same field. `HostConfig.SecurityOpt` is what was **asked for**; `.AppArmorProfile` and `.ProcessLabel` are what the container **got**:

```console runnable
$ docker run -d --name aa2 --security-opt apparmor=docker-nginx alpine:3.22 sleep 300
$ docker inspect -f '{{json .HostConfig.SecurityOpt}} AppArmorProfile=[{{.AppArmorProfile}}]' aa2
["apparmor=docker-nginx"] AppArmorProfile=[]
```

The request is recorded, the result is empty. That pair is the check worth putting in a pipeline: an audit that greps `SecurityOpt` proves someone wrote the option, and only `AppArmorProfile` proves the kernel applied it. On an Ubuntu host the same command would refuse to start until the profile is loaded, and then both fields would say `docker-nginx`.

It also settles what `--privileged` does to labelling, which is otherwise a claim about a host nobody has handy:

```console runnable
$ docker run -d --name aa4 --privileged alpine:3.22 sleep 300
$ docker inspect -f 'Privileged={{.HostConfig.Privileged}} SecurityOpt={{json .HostConfig.SecurityOpt}}' aa4
Privileged=true SecurityOpt=["label=disable"]
```

Nobody wrote `label=disable`; the daemon added it. A policy that looks for `label=disable` therefore catches privileged containers too, which is usually what you want.

From inside a container, the file that names the profile is the quickest way to tell which kind of host you are on:

```console runnable
$ docker exec aa1 cat /proc/self/attr/current
cat: read error: Invalid argument
```

On a host with AppArmor that prints `docker-default (enforce)`, and under SELinux a label such as `system_u:system_r:container_t:s0:c123,c456`. An `Invalid argument` means no module is answering - the file exists because `procfs` always provides it, and reading it fails because nothing is behind it.

`"selinux-enabled": true` does not stop the daemon either. It starts, logs one warning, and `SecurityOptions` is unchanged:

```console runnable
$ sandbox-dockerd status
running, pid 195735
$ sandbox-dockerd logs | grep -i selinux
time="2026-10-13T12:07:53.726500465Z" level=warning msg="Docker could not enable SELinux on the host system"
$ docker info -f '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=cgroupns"]
$ docker inspect -f 'ProcessLabel=[{{.ProcessLabel}}] MountLabel=[{{.MountLabel}}]' sel
ProcessLabel=[] MountLabel=[]
```

Worth comparing with the two `apparmor-profile` failures above, which **do** stop the daemon: a missing or unparsable template is a configuration error the daemon refuses to start with, while asking for an LSM the kernel does not have is a warning it carries on past. A profile or a label tested on a Mac, in CI, or here proves nothing: test it on a host that runs the same module as production, and look for the profile in `docker inspect` and the denials in the kernel log.

```quiz
id: sandbox-accepts
question: "`docker run --security-opt apparmor=docker-nginx nginx:alpine` starts in the sandbox, though no docker-nginx profile was ever loaded. On an Ubuntu host with AppArmor, the same command…"
options:
  - "Starts the same way, unconfined"
  - "Starts with docker-default instead"
  - text: "Fails to start until `apparmor_parser` has loaded a profile named docker-nginx on that host"
    correct: true
  - "Loads docker-nginx from `/etc/apparmor.d` by itself"
explain: "Without AppArmor, Docker ignores the option. With it, the kernel must already have the profile, so load it on every host that runs the container."
```

```command
id: label-disable
question: "Run `alpine:3.22` without SELinux labels for this container only, and remove the container when it exits."
accept:
  - docker run --rm --security-opt label=disable alpine:3.22
  - docker run --security-opt label=disable --rm alpine:3.22
  - docker run --rm --security-opt label:disable alpine:3.22
  - docker container run --rm --security-opt label=disable alpine:3.22
pattern: '^docker (container )?run (--rm --security-opt[= ]label[=:]disable|--security-opt[= ]label[=:]disable --rm) alpine:3\.22$'
```

```mistakes
- **Testing a profile where the module is not running.** The sandbox, a Mac and most CI runners accept every AppArmor and SELinux option and apply none.
- **Auditing `HostConfig.SecurityOpt` and calling it done.** That field is the request; `.AppArmorProfile` and `.ProcessLabel` are the result, and on a host without the module they stay empty.
- **Loading an AppArmor profile on one host.** Every host that runs the container needs it, or the container does not start there.
- **Copying Docker's AppArmor template from `main`.** Use the moby/profiles commit your Engine's `go.mod` names.
- **`:Z` on a home folder or a system folder.** It relabels the host's files for one container; mount a folder made for the container instead.
- **`:Z` on a folder two containers share.** The second one takes the folder from the first; use `:z`.
- **`--privileged` or `label=disable` to fix a `Permission denied` on a bind mount.** Relabel the folder with `z` or `Z`, and keep `label=disable` for what must keep its label, like the Docker socket.
```

## Practice

```task
id: no-raw-sockets
title: docker-default without raw sockets
goal: |
  On node 1, make every container's AppArmor profile refuse raw and packet sockets:

  - save Docker's AppArmor template for this Engine, from commit `61eaf32614c7` of moby/profiles, as `/etc/docker/apparmor/docker-default`, with `deny network raw,` and `deny network packet,` added to the profile
  - make the daemon render `docker-default` from that file, keeping everything else in `daemon.json`, and restart it

  The sandbox has no AppArmor, so the checks read the file and the daemon's configuration; the daemon itself refuses to start on a missing or unparsable template.
hints:
  - "The template is the text between the backticks of `baseTemplate` in `apparmor/template.go`; the lesson's `sed` lines cut it out."
  - "Merge `\"apparmor-profile\": \"/etc/docker/apparmor/docker-default\"` into `daemon.json` with jq, then `sudo sandbox-dockerd restart`."
checks:
  - name: daemon.json names the template and keeps the mirror
    run: echo $(jq -r '."apparmor-profile"' /etc/docker/daemon.json) $(docker info -f '{{.RegistryConfig.Mirrors}}')
    expect: /etc/docker/apparmor/docker-default [http://mirror:5000/]
  - name: The template is Docker's, from the commit this Engine uses
    run: f=/etc/docker/apparmor/docker-default; echo $(grep -c 'peer="{{.Name}}"' $f) $(grep -c 'PeerName' $f) $(grep -c 'deny /sys/kernel/security/\*\* rwklx' $f)
    expect: 2 0 1
  - name: The profile refuses raw and packet sockets
    run: grep -E '^[[:space:]]*deny network (raw|packet),' /etc/docker/apparmor/docker-default | tr -s ' ' | sed 's/^ //' | sort
    expect: |-
      deny network packet,
      deny network raw,
  - name: The daemon has restarted since daemon.json changed
    run: start=$(( $(date +%s) - $(ps -o etimes= -p $(cat /var/run/docker.pid)) )); [ $start -ge $(( $(stat -c %Y /etc/docker/daemon.json) - 1 )) ] && echo restarted || echo "still the old daemon"
    expect: restarted
solution: |
  f=/etc/docker/apparmor/docker-default
  src=https://raw.githubusercontent.com/moby/profiles/61eaf32614c7/apparmor
  sudo mkdir -p /etc/docker/apparmor
  curl -fsSL $src/template.go | sed -n '/^const baseTemplate = `/,/^`$/p' \
    | sed '1s/^const baseTemplate = `//; $d' | sudo tee $f >/dev/null
  sudo sed -i '/deny network vsock,/a \  deny network packet,' $f
  sudo sed -i '/deny network vsock,/a \  deny network raw,' $f
  jq '. + {"apparmor-profile": "/etc/docker/apparmor/docker-default"}' \
    /etc/docker/daemon.json > /tmp/daemon.json
  sudo cp /tmp/daemon.json /etc/docker/daemon.json && sudo sandbox-dockerd restart
```

```exercise
id: selinux-mounts
title: Mounts for a host with SELinux
prompt: |
  This stack will run on a Fedora host with SELinux enforcing. Write its Compose file so that:

  - `web`, from `nginx:alpine`, serves `./site` read-only at `/usr/share/nginx/html`, relabeled for `web` alone
  - `web` and `backup`, from `alpine:3.22` running `sleep infinity`, both mount `./shared` at `/shared` and can write it
  - `monitor`, from `alpine:3.22` running `sleep infinity`, mounts `/var/run/docker.sock` read-only at the same path; the socket keeps its label, so `monitor` runs without SELinux labels, and it is the only service that does

  The sandbox has no SELinux: the checker starts the stack with `docker compose up -d` in the file's folder and reads what Docker recorded.
file: /home/learner/lab/selinux/compose.yaml
lang: yaml
starter: |
  services:
    web:
      image: nginx:alpine
    backup:
      image: alpine:3.22
      command: sleep infinity
    monitor:
      image: alpine:3.22
      command: sleep infinity
before: |
  mkdir -p /home/learner/lab/selinux/site /home/learner/lab/selinux/shared
  echo '<h1>site</h1>' > /home/learner/lab/selinux/site/index.html
  cd /home/learner/lab/selinux && docker compose down >/dev/null 2>&1; true
checks:
  - name: All three services run
    run: cd /home/learner/lab/selinux && docker compose up -d >/dev/null 2>&1; sleep 2; docker compose ps -a --format '{{.Service}} {{.State}}' | sort
    expect: |-
      backup running
      monitor running
      web running
  - name: web mounts the site for itself, read-only, and the shared folder for everyone
    run: cd /home/learner/lab/selinux && docker inspect -f '{{range .Mounts}}{{.Destination}} {{.Mode}}{{"\n"}}{{end}}' $(docker compose ps -q web) | grep . | sort
    expect: |-
      /shared rw,z
      /usr/share/nginx/html ro,Z
  - name: backup mounts the shared folder for everyone
    run: cd /home/learner/lab/selinux && docker inspect -f '{{range .Mounts}}{{.Destination}} {{.Mode}}{{"\n"}}{{end}}' $(docker compose ps -q backup) | grep .
    expect: /shared rw,z
  - name: Only monitor runs without labels, and its socket is not relabeled
    run: cd /home/learner/lab/selinux && for s in web backup monitor; do id=$(docker compose ps -q $s); l=$(docker inspect -f '{{json .HostConfig.SecurityOpt}}' $id | grep -q 'label[=:]disable' && echo unlabeled || echo labeled); m=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/var/run/docker.sock"}}{{.Mode}}{{end}}{{end}}' $id); echo "$s $l ${m:-no-socket}"; done
    expect: |-
      web labeled no-socket
      backup labeled no-socket
      monitor unlabeled ro
solution: |
  services:
    web:
      image: nginx:alpine
      volumes:
        - ./site:/usr/share/nginx/html:ro,Z
        - ./shared:/shared:z
    backup:
      image: alpine:3.22
      command: sleep infinity
      volumes:
        - ./shared:/shared:z
    monitor:
      image: alpine:3.22
      command: sleep infinity
      volumes:
        - /var/run/docker.sock:/var/run/docker.sock:ro
      security_opt:
        - label=disable
```
