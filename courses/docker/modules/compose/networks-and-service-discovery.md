---
id: networks-and-service-discovery
title: Networks and service discovery
summary: Compose gives every project its own network, and every service a DNS name, without a single network command. Learn how service discovery works in Compose, how to split a project into front and back networks with an internal tier, add per-network aliases, and join networks that live outside the project.
minutes: 15
objectives:
  - Explain the default `<project>_default` network and service names as DNS names
  - Declare custom networks, attach services to them, and make one `internal`
  - Give a service aliases on a specific network
  - 'Join an existing network with `external: true`, and know what `network_mode` does'
sources:
  - title: Networking in Compose
    url: https://docs.docker.com/compose/how-tos/networking/
  - title: "Compose file reference: networks"
    url: https://docs.docker.com/reference/compose-file/networks/
resources:
  - title: "Compose file reference: services.networks"
    url: https://docs.docker.com/reference/compose-file/services/#networks
    kind: reference
    note: "Per-service network options: aliases, fixed addresses, priority."
  - title: "Compose file reference: network_mode"
    url: https://docs.docker.com/reference/compose-file/services/#network_mode
    kind: reference
    note: "host, none, and sharing another service's network with service:NAME."
  - title: "Awesome Compose: nginx, Flask and MySQL"
    url: https://github.com/docker/awesome-compose/tree/master/nginx-flask-mysql
    kind: guide
    note: "A real front and back network split in a sample application."
---

## Service names are hostnames

Every project gets a network called `<project>_default`, and every service joins it. On that network the **service name** resolves to the service's containers, through the embedded DNS server from [[networking]]:

```yaml
name: shop
services:
  web:
    image: nginx:alpine
  api:
    image: httpd:alpine
```

```console
$ docker compose exec web wget -qO- http://api | grep '<p>'
<p>It works!</p>
```

So applications are configured with names like `http://api:8080` or `postgres://db:5432`, never IP addresses. With several replicas of a service, the name resolves to all of them. The container name (`shop-api-1`) also works, but the service name is what you want in configuration.

## Front and back networks

Declare networks at the top level, and list them per service. A service that lists networks leaves the default network:

```yaml
name: netdemo
services:
  proxy:
    image: nginx:alpine
    networks: [front]
  api:
    image: httpd:alpine
    networks: [front, back]
  cache:
    image: redis:alpine
    networks: [back]
networks:
  front:
  back:
    internal: true
```

```console
$ docker network inspect -f '{{.Internal}}' netdemo_back
true
$ docker compose exec proxy sh -c 'nc -z -w 2 cache 6379 || echo blocked'
blocked
```

This is the layout from [[networking]], in a dozen lines. The two things it buys are easy to read as one, and they come from different places:

- **`proxy` cannot reach `cache` because they share no network.** Compose's DNS answers only for names on a network the asking container is itself on, so from `proxy` the name `cache` does not resolve at all - there is nothing to connect to, which is why `nc` fails rather than being refused. That holds with or without `internal`.
- **`internal: true` is about leaving.** It does not change who can resolve whom inside the project. It marks `back` so that traffic on it has no way off the host: `api` can still talk to `cache`, because they share `back`, and `cache` can reach nothing else.

```quiz
id: default-left
question: "A service lists `networks: [back]`. Is it still on `<project>_default`?"
options:
  - Yes, every service always is
  - text: No; listing networks replaces the default network for that service
    correct: true
  - Only if another service uses default
  - 'Only with `internal: true`'
explain: List `default` explicitly too if the service should stay on it.
```

## Aliases and outside networks

Aliases are set per network, with the long form:

```yaml
services:
  api:
    image: httpd:alpine
    networks:
      front:
        aliases: [backend]
      back:
```

To join a network that something **outside** the project created, such as a shared reverse proxy network, mark it external. Compose will neither create nor remove it:

```yaml
networks:
  edge:
    name: shared-edge
    external: true
```

`docker compose up` fails if an external network does not exist yet, and `down` leaves it alone.

`network_mode:` replaces networks entirely: `host`, `none`, or `service:NAME` to share another service's network stack, like a sidecar that must see the same `localhost`.

```quiz
id: external-net
question: 'What does `docker compose down` do to a network declared with `external: true`?'
options:
  - Removes it
  - text: Leaves it; Compose did not create it
    correct: true
  - Disconnects every container on it, including other projects'
  - Fails
explain: External networks belong to someone else. Compose only attaches its containers.
```

```command
id: compose-exec-cmd
question: From the running service `web` of the current Compose project, fetch `http://api` with `wget -qO-`.
accept:
  - docker compose exec web wget -qO- http://api
  - docker compose exec web wget -qO - http://api
pattern: '^docker compose exec web wget -qO ?- http://api$'
```

```mistakes
- **Hard-coding container IPs or container names** instead of service names.
- **Listing networks for a service** and forgetting it left the default network.
- **Publishing a database port** so another service can reach it. They share a network already.
- **Expecting `down` to clean up an external network.**
```

## Practice

```task
id: netdemo
title: A three-tier project
goal: |
  In `/root/lab/m08/net`, write the `netdemo` Compose file from this lesson: `proxy` (nginx) on `front`, `api` (httpd) on `front` and `back`, `cache` (redis) on `back`, with `back` internal. Start it in the background.
checks:
  - name: back is internal
    run: docker network inspect -f '{{.Internal}}' netdemo_back
    expect: "true"
  - name: proxy reaches api by service name
    run: docker exec netdemo-proxy-1 wget -qO- -T 3 http://api
    match: '[\s\S]*It works![\s\S]*'
    within: 20
  - name: proxy cannot reach cache, api can
    run: docker exec netdemo-proxy-1 sh -c 'nc -z -w 2 cache 6379 >/dev/null 2>&1 && echo proxy-reached || echo proxy-blocked'; docker exec netdemo-api-1 sh -c 'nc -z -w 2 cache 6379 && echo api-reached'
    expect: |-
      proxy-blocked
      api-reached
solution: |
  mkdir -p /root/lab/m08/net && cd /root/lab/m08/net
  cat > compose.yaml <<'EOF'
  name: netdemo
  services:
    proxy:
      image: nginx:alpine
      networks: [front]
    api:
      image: httpd:alpine
      networks: [front, back]
    cache:
      image: redis:alpine
      networks: [back]
  networks:
    front:
    back:
      internal: true
  EOF
  docker compose up -d
  cd /root
```

```exercise
id: netlab
title: Aliases, a sealed database and one door
prompt: |
  Write a Compose file for the project `netlab`:

  - `proxy`: `nginx:alpine`, on the network `front`, published on host port **8115**, the only published port
  - `api`: `httpd:alpine`, on `front` (where it is also reachable as `backend`) and on `back`
  - `db`: `postgres:16-alpine` with `POSTGRES_PASSWORD: example`, on `back` only
  - `back` is internal

  The checker starts the project and tests who reaches whom.
file: /root/lab/m08/netlab/compose.yaml
lang: yaml
starter: |
  name: netlab
  services:
lint:
  - name: Uses a per-network alias
    match: 'aliases:'
checks:
  - name: The project starts
    run: cd /root/lab/m08/netlab && docker compose up -d >/dev/null 2>&1; docker compose ps --format '{{.Service}}' | sort | tr '\n' ' '
    expect: api db proxy
  - name: proxy reaches the API as backend
    run: sleep 2; docker exec netlab-proxy-1 wget -qO- -T 3 http://backend
    match: '[\s\S]*It works![\s\S]*'
  - name: api reaches db on 5432, proxy does not
    run: sleep 2; docker exec netlab-api-1 sh -c 'nc -z -w 2 db 5432 && echo api-db'; docker exec netlab-proxy-1 sh -c 'nc -z -w 2 db 5432 >/dev/null 2>&1 && echo proxy-db || echo proxy-blocked'
    expect: |-
      api-db
      proxy-blocked
  - name: Only proxy publishes a port, and back is internal
    run: docker ps --filter label=com.docker.compose.project=netlab --format '{{.Label "com.docker.compose.service"}}={{.Ports}}' | grep -c '0\.0\.0\.0'; docker port netlab-proxy-1 80/tcp | grep -c '^0\.0\.0\.0:8115$'; docker network inspect -f '{{.Internal}}' netlab_back
    expect: |-
      1
      1
      true
solution: |
  name: netlab
  services:
    proxy:
      image: nginx:alpine
      ports:
        - "8115:80"
      networks: [front]
    api:
      image: httpd:alpine
      networks:
        front:
          aliases: [backend]
        back:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD: example
      networks: [back]
  networks:
    front:
    back:
      internal: true
```
