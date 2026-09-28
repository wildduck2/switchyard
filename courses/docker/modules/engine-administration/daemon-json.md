---
id: daemon-json
title: Configuring the daemon with daemon.json
summary: "Every host-wide setting of Docker Engine lives in one file, /etc/docker/daemon.json, or in flags on dockerd's command line. Learn how the two combine, how to check a file before the daemon reads it, which settings a reload applies while containers keep running, and how to bring back a daemon that a bad edit stopped from starting."
minutes: 16
objectives:
  - Write daemon.json keys from dockerd flags, and avoid setting one option in both places
  - Check a configuration with `dockerd --validate` before restarting
  - Know which options a reload (SIGHUP) applies and which need a restart
  - Find why a daemon does not start, and fix it
sources:
  - title: "dockerd: daemon configuration file"
    url: https://docs.docker.com/reference/cli/dockerd/#daemon-configuration-file
  - title: "dockerd: configuration reload behavior"
    url: https://docs.docker.com/reference/cli/dockerd/#configuration-reload-behavior
  - title: Configure the Docker daemon
    url: https://docs.docker.com/engine/daemon/
resources:
  - title: "dockerd: on Linux, the full daemon.json example"
    url: https://docs.docker.com/reference/cli/dockerd/#on-linux
    kind: reference
    note: "Every key the file accepts, with its default."
---

## Flags or a file

dockerd takes its settings from two places:

- **flags** on its command line, which on a systemd host are in the `ExecStart=` line of `docker.service`;
- **`/etc/docker/daemon.json`**, a JSON object whose keys are the long flag names. Flags you can repeat become arrays with a plural name.

| Flag | daemon.json |
| --- | --- |
| `--debug` | `"debug": true` |
| `--label env=lab --label rack=r7` | `"labels": ["env=lab", "rack=r7"]` |
| `--registry-mirror http://mirror:5000` | `"registry-mirrors": ["http://mirror:5000"]` |
| `--log-opt max-size=10m` | `"log-opts": {"max-size": "10m"}` |
| `-H unix:///var/run/docker.sock` | `"hosts": ["unix:///var/run/docker.sock"]` |

The file is `/etc/docker/daemon.json` on Linux, and `~/.config/docker/daemon.json` for a daemon in rootless mode; `--config-file` names another. On Docker Desktop you edit it under **Settings**, **Docker Engine**. The file does not exist until you create it: an installation runs on defaults.

The two combine, with one rule: **an option may be set in one place only.** Set it in both, even to the same value, and the daemon refuses to start:

```console
$ dockerd --validate -H unix:///tmp/x.sock
unable to configure the Docker daemon with file /etc/docker/daemon.json: the following directives are specified both as a flag and in the configuration file: hosts: (from flag: [unix:///tmp/x.sock], from file: [unix:///var/run/docker.sock])
```

On a systemd host this bites with `hosts`, because `docker.service` already passes `-H fd://`. The last lesson of this module shows how to change the unit instead.

Your sandbox node's file is short:

```console
$ cat /etc/docker/daemon.json
{"hosts":["unix:///var/run/docker.sock"],"registry-mirrors":["http://mirror:5000"]}
```

## Check before you restart

`dockerd --validate` reads the file, reports the first problem and exits, without touching the running daemon:

```console
$ dockerd --validate --config-file /etc/docker/daemon.json
configuration OK
```

The three mistakes it catches most:

```console
$ dockerd --validate --config-file typo.json
unable to configure the Docker daemon with file typo.json: the following directives don't match any configuration option: debgu
$ dockerd --validate --config-file number.json
unable to configure the Docker daemon with file number.json: invalid JSON: json: cannot unmarshal number into Go struct field Config.CommonConfig.LogConfig.log-opts of type string
$ dockerd --validate --config-file comma.json
unable to configure the Docker daemon with file comma.json: invalid JSON: invalid character '}' looking for beginning of object key string
```

An unknown key, such as a misspelled one; a number where a string is expected, as every value in `log-opts` is; and a comma after the last entry, which JSON does not allow. `jq . /etc/docker/daemon.json` catches only the last kind.

```command
id: validate
question: "You edited `/etc/docker/daemon.json`. Check it without starting or restarting anything."
accept:
  - dockerd --validate --config-file /etc/docker/daemon.json
  - sudo dockerd --validate --config-file /etc/docker/daemon.json
  - dockerd --validate
  - sudo dockerd --validate
pattern: '^(sudo )?dockerd --validate( --config-file[ =]/etc/docker/daemon\.json)?$'
placeholder: dockerd …
```

## Reload or restart

A restart applies everything but stops every container first, unless live restore is on. A **reload** sends dockerd `SIGHUP`: it rereads the file and applies a fixed set of options while containers keep running.

```diagram daemon-reload-restart
A reload applies a short list of options in place; everything else waits for a restart.
```

| Applied by a reload | Needs a restart |
| --- | --- |
| `debug`, `labels` | `log-driver`, `log-opts`, `log-level` |
| `live-restore`, `shutdown-timeout` | `data-root`, `storage-driver` |
| `insecure-registries`, `registry-mirrors` | `default-address-pools`, `bip`, `dns` |
| `max-concurrent-downloads`, `max-concurrent-uploads`, `max-download-attempts` | `proxies`, `hosts` |
| `default-runtime`, `runtimes`, `authorization-plugins`, `features` | everything else |

| Sandbox | systemd host |
| --- | --- |
| `sandbox-dockerd reload` | `sudo systemctl reload docker` |
| `sandbox-dockerd restart` | `sudo systemctl restart docker` |

```console
$ jq '. + {"labels": ["env=lab"], "debug": true}' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
$ sandbox-dockerd reload
$ sandbox-dockerd logs 2
time="…" level=info msg="Got signal to reload configuration" config-file=/etc/docker/daemon.json
time="…" level=info msg="Reloaded configuration" config="{…\"debug\":true,…\"labels\":[\"env=lab\"],…}"
$ docker info -f '{{.Debug}} {{.Labels}}'
true [env=lab]
```

Three details a reload hides:

- **Options outside the list are ignored without a word.** Change `log-opts` or `proxies` and reload, and the log still says `Reloaded configuration`; `docker info` shows the old values until a restart.
- **Deleting a key keeps its current value.** Remove `"debug": true` and reload, and debug stays on, because a reload changes only what the file sets. Set the value you want, `"debug": false` or `"labels": []`, or restart.
- **A broken file changes nothing.** The log says `Error reloading configuration` with the same message as `--validate`, and the daemon carries on with what it had. A restart with that file would not start at all.

```quiz
id: reload-what
question: "You add `\"log-opts\": {\"max-size\": \"10m\"}` and `\"labels\": [\"tier=web\"]` to daemon.json and run `systemctl reload docker`. What changes?"
options:
  - text: "The labels change; log-opts need a restart, and then apply to new containers only"
    correct: true
  - text: "Both change, for new containers"
    why: "log-opts is not on the list a reload applies. The reload succeeds and ignores it."
  - text: "Nothing, because the reload fails"
    why: "The file is valid; the reload applies what it can."
explain: "Check `docker info` after a reload instead of trusting the log."
```

## A daemon that does not start

A restart with a broken file fails, and after three failures within a minute systemd stops trying:

```console
$ sudo systemctl restart docker
Job for docker.service failed because the control process exited with error code.
See "systemctl status docker.service" and "journalctl -xeu docker.service" for details.
```

The sandbox does the same, and its log has the reason on its last line:

```console
$ sandbox-dockerd restart
dockerd exited as it started, three times. See: sandbox-dockerd logs
$ sandbox-dockerd logs 1
unable to configure the Docker daemon with file /etc/docker/daemon.json: the following directives don't match any configuration option: debgu
```

While the daemon is down, every `docker` command fails with `Cannot connect to the Docker daemon`, and no container is running. Fix the file, run `dockerd --validate` until it says `configuration OK`, then start the daemon: `sandbox-dockerd start`, or `systemctl start docker` on a host. systemd may first need `systemctl reset-failed docker` if you tried too often.

## Practice

```task
id: reload-labels
title: Label a running daemon
goal: |
  Give the daemon the labels **env=lab** and **rack=r7** and turn on **debug** mode, in `/etc/docker/daemon.json`, keeping the settings already there. Apply the change without restarting dockerd.
hints:
  - "`jq '. + {\"labels\": [\"env=lab\", \"rack=r7\"], \"debug\": true}'` adds both keys and keeps the rest."
  - "Both options are applied by a reload: `sandbox-dockerd reload`."
setup: |
  sandbox-dockerd config-reset >/dev/null 2>&1
  sandbox-dockerd start >/dev/null
  mkdir -p /root/lab/eng
  cat /var/run/docker.pid > /root/lab/eng/.dockerd.pid
checks:
  - name: daemon.json is valid and keeps the mirror
    run: dockerd --validate --config-file /etc/docker/daemon.json 2>&1 && jq -r '."registry-mirrors"[0]' /etc/docker/daemon.json
    expect: |-
      configuration OK
      http://mirror:5000
  - name: The daemon has both labels and debug on
    run: docker info -f '{{range .Labels}}{{println .}}{{end}}{{.Debug}}' | sort
    expect: |-
      env=lab
      rack=r7
      true
  - name: dockerd was not restarted
    run: '[ "$(cat /var/run/docker.pid)" = "$(cat /root/lab/eng/.dockerd.pid)" ] && echo same process'
    expect: same process
solution: |
  jq '. + {"labels": ["env=lab", "rack=r7"], "debug": true}' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
  sandbox-dockerd reload
```

```task
id: fix-daemon-json
title: Bring the daemon back
goal: |
  A colleague edited `/etc/docker/daemon.json` and restarted Docker, and now it does not start. They meant to keep the node's settings and add three things: the **local** log driver, rotating at **10m** with **3** files, and **debug** mode. Find the mistakes, fix the file so it does what they meant, and start the daemon.
hints:
  - "`sandbox-dockerd logs 1` shows why the last start failed; `dockerd --validate` checks your fix."
  - "There is more than one mistake: validate again after each fix."
  - "Every value in `log-opts` is a string."
setup: |
  sandbox-dockerd config-reset >/dev/null 2>&1
  mkdir -p /root/lab/eng
  cat > /etc/docker/daemon.json <<'EOF'
  {
    "hosts": ["unix:///var/run/docker.sock"],
    "registry-mirrors": ["http://mirror:5000"],
    "log-driver": "local",
    "log-opts": { "max-size": "10m", "max-file": 3 },
    "debgu": true,
  }
  EOF
  sandbox-dockerd restart >/dev/null 2>&1 || true
checks:
  - name: daemon.json is valid
    run: dockerd --validate --config-file /etc/docker/daemon.json 2>&1
    expect: configuration OK
  - name: The daemon runs, with the local driver and debug on
    run: docker info -f '{{.LoggingDriver}} {{.Debug}}'
    expect: local true
  - name: New containers rotate at 10m with 3 files
    run: docker rm -f eng-probe >/dev/null 2>&1; docker create --name eng-probe alpine >/dev/null && docker inspect -f '{{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' eng-probe; docker rm eng-probe >/dev/null
    expect: 10m 3
solution: |
  cat > /etc/docker/daemon.json <<'EOF'
  {
    "hosts": ["unix:///var/run/docker.sock"],
    "registry-mirrors": ["http://mirror:5000"],
    "log-driver": "local",
    "log-opts": { "max-size": "10m", "max-file": "3" },
    "debug": true
  }
  EOF
  sandbox-dockerd start
```

```mistakes Common mistakes
- **Restarting without validating.** A typo stops the daemon and every container; `dockerd --validate` first.
- **The same option as a flag and in the file.** The daemon refuses to start, even when the values match. `hosts` on systemd is the usual case.
- **Numbers in `log-opts`.** Every value there is a string: `"3"`, not `3`.
- **Trusting `Reloaded configuration`.** A reload ignores options it cannot apply; check `docker info`.
- **Deleting a key and reloading to turn it off.** The old value stays until a restart; set the value you want instead.
```
