---
id: daemon-json
title: Configuring the daemon with daemon.json
summary: "Every host-wide setting of Docker Engine lives in one file, /etc/docker/daemon.json, or in flags on dockerd's command line. Learn how the two combine, how to check a file before the daemon reads it, which settings a reload applies while containers keep running, and how to bring back a daemon that a bad edit stopped from starting."
minutes: 24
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

```console runnable
$ dockerd --validate -H unix:///tmp/x.sock
unable to configure the Docker daemon with file /etc/docker/daemon.json: the following directives are specified both as a flag and in the configuration file: hosts: (from flag: [unix:///tmp/x.sock], from file: [unix:///var/run/docker.sock])
```

On a systemd host this bites with `hosts`, because `docker.service` already passes `-H fd://`. The last lesson of this module shows how to change the unit instead.

Your sandbox node's file is short:

```console runnable
$ cat /etc/docker/daemon.json
{"hosts":["unix:///var/run/docker.sock"],"registry-mirrors":["http://mirror:5000"]}
```

## Check before you restart

`dockerd --validate` reads the file, reports the first problem and exits, without touching the running daemon:

```console runnable
$ dockerd --validate --config-file /etc/docker/daemon.json
configuration OK
```

The three mistakes it catches most:

```console runnable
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

## What the check knows

`--validate` does not compare the file against a schema. It compares each key against the daemon's **flag** names, and that one fact explains every surprise it has.

Keys whose spelling differs from the flag by a letter are the sharp edge. Two settings for containerd sit beside each other in the documentation, and only one of them tolerates the obvious spelling:

```console runnable
$ cd /home/learner/djv
$ dockerd --validate --config-file /home/learner/djv/plugin-singular.json
unable to configure the Docker daemon with file /home/learner/djv/plugin-singular.json: the following directives don't match any configuration option: containerd-plugin-namespace
$ dockerd --validate --config-file /home/learner/djv/plugin-plural.json
configuration OK
$ dockerd --validate --config-file /home/learner/djv/ns.json
configuration OK
```

`plugin-singular.json` held `{"containerd-plugin-namespace":"labns"}` and `plugin-plural.json` held `{"containerd-plugins-namespace":"labns"}`. The plural is the real key, because the flag is `--containerd-plugins-namespace`: it names the namespace containerd **plugins** run in. Its sibling `containerd-namespace`, in `ns.json`, is singular, because that flag is singular too. There is no rule to remember here; there is a check to run.

Some keys answer to both spellings, because the flag was registered as a named option with an alias:

```console runnable
$ dockerd --validate --config-file /home/learner/djv/labels.json
configuration OK
$ dockerd --validate --config-file /home/learner/djv/label-singular.json
configuration OK
$ dockerd --validate --config-file /home/learner/djv/ngr.json
configuration OK
$ dockerd --validate --config-file /home/learner/djv/ngr-singular.json
configuration OK
```

`labels` and `label` both pass, and so do `node-generic-resources` and `node-generic-resource`. Writing the singular is not a mistake for these two, which is exactly why the singular feels safe for `containerd-plugins-namespace`, where it is.

And some keys are never checked at all, because no flag corresponds to them:

```console runnable
$ dockerd --validate --config-file /home/learner/djv/features.json
configuration OK
$ dockerd --validate --config-file /home/learner/djv/minapi.json
configuration OK
$ dockerd --validate --config-file /home/learner/djv/builder.json
configuration OK
```

`features`, `min-api-version` and `builder` are file-only settings, so the check skips them. It skips what is **inside** them too: a misspelling under `features` or `builder` passes `--validate` and is then ignored by the daemon, silently. If you turn something on through `features` and the daemon behaves as though you had not, suspect the spelling, because nothing else will tell you.

A key the daemon has stopped using is still a key it recognises:

```console runnable
$ dockerd --validate --config-file /home/learner/djv/nondist.json
configuration OK
```

`allow-nondistributable-artifacts` has been a no-op since Engine 28, and `--validate` passes it without a word. "Valid" means "spelled like a flag", not "will do something".

What it does catch, it catches completely, listing every offender rather than stopping at the first:

```console runnable
$ dockerd --validate --config-file /home/learner/djv/nosuch.json
unable to configure the Docker daemon with file /home/learner/djv/nosuch.json: the following directives don't match any configuration option: nosuchkey
$ dockerd --validate --config-file /home/learner/djv/two.json
unable to configure the Docker daemon with file /home/learner/djv/two.json: the following directives don't match any configuration option: nosuchkey, alsowrong
```

So the check earns its place for the mistake it was built for, a key that does not exist, and it is worth running every time. Just do not read `configuration OK` as "this file does what I meant". It means the daemon will start.

```quiz
id: validate-limits
question: "`dockerd --validate` prints `configuration OK` for a file containing `\"features\": {\"containerd-snapshotterr\": true}`. Why?"
options:
  - text: "`features` has no flag behind it, so neither the key nor anything inside it is checked"
    correct: true
  - text: "`containerd-snapshotterr` is a valid alias for `containerd-snapshotter`"
    why: "It is a misspelling. The daemon will ignore it and keep the snapshotter it had."
  - text: "Boolean values are not validated, only strings"
    why: "The value's type is not what is skipped here; the whole key is."
  - text: "The check only reads the first key in the file"
    why: "It lists every unknown key it finds, not the first."
explain: "`--validate` matches keys against flag names. `features`, `min-api-version` and `builder` are file-only, so they are skipped, and a typo inside them is silent at every stage."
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
| `sudo sandbox-dockerd reload` | `sudo systemctl reload docker` |
| `sudo sandbox-dockerd restart` | `sudo systemctl restart docker` |

```console runnable
$ jq '. + {"labels": ["env=lab"], "debug": true}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
$ sudo sandbox-dockerd reload
$ sandbox-dockerd logs 2
time="…" level=info msg="Got signal to reload configuration" config-file=/etc/docker/daemon.json
time="…" level=info msg="Reloaded configuration" config="{…\"debug\":true,…\"labels\":[\"env=lab\"],…}"
$ docker info -f '{{.Debug}} {{.Labels}}'
true [env=lab]
```

Three details a reload hides. Each one is worth doing once, because none of them produces a complaint.

**Options outside the list are ignored without a word.** `log-opts` changed from `5m` to `77m`, then a reload:

```console runnable
$ sudo sandbox-dockerd reload
$ sandbox-dockerd logs 3
time="…" level=info msg="Got signal to reload configuration" config-file=/etc/docker/daemon.json
time="…" level=info msg="Reloaded configuration" config="{\"labels\":[\"env=lab\"],\"pidfile\":…"
$ docker run -d --name lt alpine:3.22 sleep 30 >/dev/null
$ docker inspect -f '{{json .HostConfig.LogConfig}}' lt
{"Type":"json-file","Config":{"max-size":"5m"}}
```

A container started *after* the reload still gets `5m`. Only a restart moves it:

```console runnable
$ sudo sandbox-dockerd restart
$ docker run -d --name lt alpine:3.22 sleep 30 >/dev/null
$ docker inspect -f '{{json .HostConfig.LogConfig}}' lt
{"Type":"json-file","Config":{"max-size":"77m"}}
```

The one useful thing the log does give you is the whole merged configuration on the `Reloaded configuration` line, which is worth reading when you want to know what the daemon thinks it is running.

**Deleting a key keeps its current value.** A file with no `debug` and no `labels` in it at all:

```console runnable
$ grep -cE 'debug|labels' /etc/docker/daemon.json
0
$ sudo sandbox-dockerd reload
$ docker info -f '{{.Debug}} {{.Labels}}'
true [env=lab]
```

Both are still set, from the file that no longer mentions them. A reload applies what the file says and does not undo what it stopped saying. Writing the values out works:

```console runnable
$ sudo sandbox-dockerd reload                       # with "debug": false, "labels": []
$ docker info -f '{{.Debug}} {{.Labels}}'
false []
```

So does a restart with the file that merely omits them - `false []` - which is the difference in one line: a restart starts from the file, a reload merges into what is running.

**A broken file changes nothing, and says so only in the log.**

```console runnable
$ sudo sandbox-dockerd reload; echo $?
0
$ sandbox-dockerd logs
time="…" level=info msg="Got signal to reload configuration" config-file=/etc/docker/daemon.json
time="…" level=error msg="Error reloading configuration" error="unable to configure the Docker daemon with file /etc/docker/daemon.json: the following directives don't match any configuration option: debgu"
$ sandbox-dockerd status
running, pid 760057
```

**Exit 0.** The daemon kept its old configuration and carried on serving containers, which is the right behaviour and an easy thing to miss in a script that trusts the status of a reload. Check `docker info`, or run `dockerd --validate` first - the file is still broken, and the next *restart* will not come up.

And the list is real: `registry-mirrors` is on it, so the same change through a reload takes effect at once.

```console runnable
$ docker info -f '{{json .RegistryConfig.Mirrors}}'
["http://mirror:5000/"]
$ sudo sandbox-dockerd reload                       # after adding a second mirror
$ docker info -f '{{json .RegistryConfig.Mirrors}}'
["http://mirror:5000/","http://127.0.0.1:5999/"]
```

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

```console runnable
$ sudo systemctl restart docker
Job for docker.service failed because the control process exited with error code.
See "systemctl status docker.service" and "journalctl -xeu docker.service" for details.
```

The sandbox does the same, and its log has the reason on its last line:

```console runnable
$ sudo sandbox-dockerd restart
dockerd exited as it started, three times. See: sandbox-dockerd logs
$ sandbox-dockerd logs 1
unable to configure the Docker daemon with file /etc/docker/daemon.json: the following directives don't match any configuration option: debgu
```

While the daemon is down, no container is running and every `docker` command fails on the socket that is no longer there:

```console runnable
$ docker ps
failed to connect to the docker API at unix:///var/run/docker.sock; check if the path is correct and if the daemon is running: dial unix /var/run/docker.sock: connect: no such file or directory
```

Fix the file, run `dockerd --validate` until it says `configuration OK`, then start the daemon: `sudo sandbox-dockerd start`, or `systemctl start docker` on a host. systemd may first need `systemctl reset-failed docker` if you tried too often.

## Practice

```task
id: reload-labels
title: Label a running daemon
goal: |
  Give the daemon the labels **env=lab** and **rack=r7** and turn on **debug** mode, in `/etc/docker/daemon.json`, keeping the settings already there. Apply the change without restarting dockerd.
hints:
  - "`jq '. + {\"labels\": [\"env=lab\", \"rack=r7\"], \"debug\": true}'` adds both keys and keeps the rest."
  - "Both options are applied by a reload: `sudo sandbox-dockerd reload`."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  cat /var/run/docker.pid > /home/learner/lab/eng/.dockerd.pid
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
    run: '[ "$(cat /var/run/docker.pid)" = "$(cat /home/learner/lab/eng/.dockerd.pid)" ] && echo same process'
    expect: same process
solution: |
  jq '. + {"labels": ["env=lab", "rack=r7"], "debug": true}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd reload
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
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  mkdir -p /home/learner/lab/eng
  sudo tee /etc/docker/daemon.json >/dev/null <<'EOF'
  {
    "hosts": ["unix:///var/run/docker.sock"],
    "registry-mirrors": ["http://mirror:5000"],
    "log-driver": "local",
    "log-opts": { "max-size": "10m", "max-file": 3 },
    "debgu": true,
  }
  EOF
  sudo sandbox-dockerd restart >/dev/null 2>&1 || true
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
  sudo tee /etc/docker/daemon.json >/dev/null <<'EOF'
  {
    "hosts": ["unix:///var/run/docker.sock"],
    "registry-mirrors": ["http://mirror:5000"],
    "log-driver": "local",
    "log-opts": { "max-size": "10m", "max-file": "3" },
    "debug": true
  }
  EOF
  sudo sandbox-dockerd start
```

```mistakes Common mistakes
- **Restarting without validating.** A typo stops the daemon and every container; `dockerd --validate` first.
- **The same option as a flag and in the file.** The daemon refuses to start, even when the values match. `hosts` on systemd is the usual case.
- **Numbers in `log-opts`.** Every value there is a string: `"3"`, not `3`.
- **Trusting `Reloaded configuration`.** A reload ignores options it cannot apply; check `docker info`.
- **Deleting a key and reloading to turn it off.** The old value stays until a restart; set the value you want instead.
```
