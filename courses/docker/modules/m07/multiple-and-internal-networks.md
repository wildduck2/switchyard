---
id: multiple-and-internal-networks
title: Multiple networks and internal networks
summary: Real applications have layers, and not every layer should talk to every other. A container can join several networks, and an internal network has no way out at all. Learn to connect and disconnect containers on the fly and build the classic front and back topology where only the application reaches the database.
minutes: 15
objectives:
  - Attach a container to several networks, at run time and afterwards
  - Disconnect a container from a network without restarting it
  - Create an internal network that has no route to the outside world
  - Build and check a front and back network layout
sources:
  - title: "Networking overview: connecting to multiple networks"
    url: https://docs.docker.com/engine/network/#connecting-to-multiple-networks
  - title: docker network connect
    url: https://docs.docker.com/reference/cli/docker/network/connect/
  - title: "docker network create: --internal"
    url: https://docs.docker.com/reference/cli/docker/network/create/#internal
resources:
  - title: "docker network disconnect"
    url: https://docs.docker.com/reference/cli/docker/network/disconnect/
    kind: reference
    note: "Detach a running container from a network, and what -f does."
  - title: "Packet filtering and firewalls"
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
    kind: docs
    note: "The firewall rules Docker writes to keep networks apart and internal networks sealed."
  - title: "Compose file reference: networks"
    url: https://docs.docker.com/reference/compose-file/networks/
    kind: reference
    note: "The same topology in a Compose file, with internal: true."
  - title: "OWASP Docker Security Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "Network segmentation is one of its rules for limiting what a compromised container can reach."
---

## One container, several networks

A container can be on more than one network. It gets one interface, and one IP address, per network, and it can resolve names on all of them.

```sh
docker network create appnet
docker network create --internal backnet
docker run -d --name db --network backnet redis:alpine
docker run -d --name app --network appnet alpine:3.22 sleep 1d
docker network connect backnet app
```

```console
$ docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' app
appnet backnet
```

`docker network connect` attaches a **running** container, and `docker network disconnect NETWORK CONTAINER` detaches it, both without a restart. `docker run` can also take `--network` more than once.

The template walks the `Networks` map: `$k` is each network's name, `$v` its settings, such as `$v.IPAddress`.

## The front and back layout

```diagram multi-network
```

- `web` is only on `appnet`. It can reach `app`, but the name `db` does not even resolve for it.
- `app` is on both, so it reaches `web` and `db`.
- `db` is only on `backnet`.

If an attacker takes over `web`, the database is not one hop away. This is the most common reason to use more than one network.

## Internal networks

`--internal` creates a network with **no route out**: containers on it can talk to each other, but not to the internet or the host's other networks, and ports cannot be published from it.

```console
$ docker network inspect -f '{{.Internal}}' backnet
true
$ docker run --rm --network backnet busybox wget -qO- -T 3 http://1.1.1.1
wget: can't connect to remote host (1.1.1.1): Network is unreachable
```

A database, a cache or a queue rarely needs to download anything at run time, so they are natural candidates. A container that also sits on a normal network, like `app`, still gets out through that one.

```quiz
id: internal-egress
question: "`app` is on `appnet` and the internal `backnet`. Can `app` reach the internet?"
options:
  - No, internal networks block the whole container
  - text: Yes, through appnet; only traffic on backnet has no way out
    correct: true
  - Only with `-p`
  - Only through the database
explain: Each network has its own rules. The container uses whichever interface routes the traffic.
```

```quiz
id: web-to-db
question: In the layout above, what happens when `web` runs `nc -z db 6379`?
options:
  - It connects through app
  - text: It fails, because `db` is not on any network web is on
    correct: true
  - It works, all containers share DNS
  - It works after publishing 6379
explain: Names resolve only on shared networks, and there is no route between the two networks.
```

```command
id: connect-cmd
question: Attach the running container `worker` to the network `backnet`, giving it the extra alias `jobs` there.
accept:
  - docker network connect --alias jobs backnet worker
  - docker network connect backnet worker --alias jobs
  - docker network connect --alias=jobs backnet worker
pattern: '^docker network connect (--alias[ =]jobs backnet worker|backnet worker --alias[ =]jobs)$'
```

```mistakes
- **Putting the database on the same network as the public-facing container** "because it is easier".
- **Forgetting that a container on two networks is a bridge between them** for anyone who controls it.
- **Expecting an internal network to allow publishing** or outbound downloads.
- **Reading `.NetworkSettings.Networks` with a fixed network name** when a container may be on several. Range over the map.
```

## Practice

```task
id: front-back
title: Keep the database in the back
goal: |
  1. Create an **internal** network `backnet`. The button below makes sure `appnet` exists.
  2. Run `redis:alpine` in the background as `db` on `backnet` only.
  3. Run `alpine:3.22` in the background as `app` (`sleep 1d`) on `appnet`, then connect it to `backnet` as well.
setup: docker network inspect appnet >/dev/null 2>&1 || docker network create appnet >/dev/null
checks:
  - name: app is on appnet and backnet
    run: docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' app
    expect: appnet backnet
  - name: backnet is internal
    run: docker network inspect -f '{{.Internal}}' backnet
    expect: "true"
  - name: app reaches db on port 6379
    run: docker exec app sh -c 'nc -z -w 2 db 6379 && echo db-ok'
    expect: db-ok
  - name: A container on appnet alone cannot resolve db
    run: docker run --rm --network appnet redis:alpine redis-cli -h db ping 2>&1 | grep -c PONG; docker network inspect backnet -f '{{range .Containers}}{{.Name}} {{end}}' | grep -cw db
    expect: |-
      0
      1
solution: |
  docker network inspect appnet >/dev/null 2>&1 || docker network create appnet
  docker network create --internal backnet
  docker run -d --name db --network backnet redis:alpine
  docker run -d --name app --network appnet alpine:3.22 sleep 1d
  docker network connect backnet app
```

```exercise
id: topology
title: Script a three-tier layout
prompt: |
  Write `topology.sh`, runnable any number of times, that builds:

  - networks `frontnet` (normal) and `backnet3` (**internal**), created only when missing
  - `web`: `nginx:alpine` on frontnet
  - `app`: `httpd:alpine` on frontnet **and** backnet3
  - `db`: `redis:alpine` on backnet3

  Each run replaces the three containers. The checker runs it twice, then tests who can reach whom.
file: /root/lab/m07/topology.sh
lang: shell
starter: |
  #!/bin/sh
  set -e
lint:
  - name: Creates an internal network
    match: 'network create [^\n]*--internal'
before: |
  docker rm -f web app db >/dev/null 2>&1
  docker network rm frontnet backnet3 >/dev/null 2>&1
  true
checks:
  - name: The script runs twice without errors
    run: sh /root/lab/m07/topology.sh >/dev/null 2>&1 && sh /root/lab/m07/topology.sh >/dev/null 2>&1 && echo twice-ok
    expect: twice-ok
  - name: web reaches app over HTTP
    run: docker exec web wget -qO- -T 3 http://app
    expect: <html><body><h1>It works!</h1></body></html>
  - name: app reaches db, web does not
    run: docker exec app sh -c 'nc -z -w 2 db 6379 && echo app-to-db'; docker exec web sh -c 'nc -z -w 2 db 6379 >/dev/null 2>&1 && echo web-to-db || echo web-blocked'
    expect: |-
      app-to-db
      web-blocked
  - name: backnet3 is internal
    run: docker network inspect -f '{{.Internal}}' backnet3
    expect: "true"
solution: |
  #!/bin/sh
  set -e
  docker network inspect frontnet >/dev/null 2>&1 || docker network create frontnet
  docker network inspect backnet3 >/dev/null 2>&1 || docker network create --internal backnet3
  docker rm -f web app db >/dev/null 2>&1 || true
  docker run -d --name db --network backnet3 redis:alpine
  docker run -d --name app --network frontnet httpd:alpine
  docker network connect backnet3 app
  docker run -d --name web --network frontnet nginx:alpine
```
