---
id: registry-tls-and-auth
title: TLS and authentication
summary: "A registry that other machines use needs two things the lab registry lacks: TLS, so clients know they reach the real registry and nobody reads or changes what passes, and authentication, so not everyone can push. Issue the registry a certificate from your own CA, protect it with htpasswd, and make a second node's daemon trust it for that registry alone."
minutes: 20
objectives:
  - Serve a registry over TLS with a certificate from your own CA that names the host
  - Protect it with htpasswd users, and add users without a restart
  - Make a daemon trust the CA for one registry with certs.d, and log in from another node
sources:
  - title: "Distribution: deploying a registry server"
    url: https://distribution.github.io/distribution/about/deploying/
  - title: Verify repository client with certificates
    url: https://docs.docker.com/engine/security/certificates/
resources:
  - title: "Distribution configuration: auth"
    url: https://distribution.github.io/distribution/about/configuration/#auth
    kind: reference
    note: "htpasswd, token and silly auth, with every option."
  - title: "Token authentication specification"
    url: https://distribution.github.io/distribution/spec/auth/token/
    kind: reference
    note: "How registries hand out scoped bearer tokens, as Docker Hub does."
  - title: Harbor
    url: https://goharbor.io/
    kind: tool
    note: "An open source registry with projects, roles, replication and scanning, when htpasswd is not enough."
---

## A registry other machines use

[[engine-administration]] listed the two ways to use a registry that is not on `localhost`: trust its certificate, or turn off verification with `insecure-registries`. This lesson does it properly. By the end, node2 pushes to a registry on node1 over verified TLS, with a password:

```diagram registry-tls-auth
Node2's daemon checks the registry's certificate against the CA in certs.d, then sends the password from config.json; the registry checks it against the htpasswd file.
```

## A certificate that names the registry

You need a CA, and a certificate for the registry signed by it. The certificate must name the host that clients use, in its **subject alternative names**: clients check the SAN, not the common name.

```sh
mkdir -p /root/lab/reg/tls && cd /root/lab/reg/tls
# the CA: its key signs certificates, and must stay private
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.crt -subj '/CN=Lab Registry CA'
# the registry's key and certificate, for the names node1 and localhost
openssl req -newkey rsa:2048 -nodes -keyout registry.key -out registry.csr -subj '/CN=node1'
printf 'subjectAltName=DNS:node1,DNS:localhost\n' > san.ext
openssl x509 -req -in registry.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out registry.crt -extfile san.ext
```

In production, the CA is your company's, or a public one such as Let's Encrypt; the steps on the registry side are the same.

Two environment variables turn TLS on. The registry still listens on 5000 inside the container; publish it on 5443 of the node:

```sh
docker run -d --name secure -p 5443:5000 -v /root/lab/reg/tls:/certs:ro \
  -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key \
  registry:3
```

Why a port at all? A registry's name in an image reference must contain a `.` or a `:`, or be `localhost`. Otherwise it is read as a Docker Hub namespace:

```console
$ docker push node1/team/app:1
The push refers to repository [docker.io/node1/team/app]
```

`node1:5443/team/app:1` is unambiguous. In production, a name such as `registry.example.com` works on port 443 with no port at all.

A client that does not know the CA refuses the connection. `curl` needs `--cacert`, and the name must match:

```console
$ curl -s https://node1:5443/v2/; echo "exit $?"
exit 60
$ curl -s --cacert ca.crt https://node1:5443/v2/
{}
$ curl -sv --cacert ca.crt https://172.21.0.2:5443/v2/ 2>&1 | grep 'SSL:'
* SSL: no alternative certificate subject name matches target IPv4 address '172.21.0.2'
```

## Users with htpasswd

The simplest authentication is a file of users and password hashes, as Apache's `htpasswd` makes them. The registry accepts only **bcrypt** hashes, so always pass `-B`:

```sh
mkdir -p /root/lab/reg/auth
htpasswd -Bbn ci ship-it-19 > /root/lab/reg/auth/htpasswd
```

Three more variables name the method, the realm the client is told about, and the file:

```sh
docker rm -f secure
docker run -d --name secure --restart unless-stopped -p 5443:5000 \
  -v /root/lab/reg/tls:/certs:ro -v /root/lab/reg/auth:/auth:ro \
  -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key \
  -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd \
  registry:3
```

```console
$ curl -si --cacert ca.crt https://node1:5443/v2/
HTTP/2 401
www-authenticate: Basic realm="lab"

{"errors":[{"code":"UNAUTHORIZED","message":"authentication required","detail":null}]}
$ curl -s --cacert ca.crt -u ci:ship-it-19 https://node1:5443/v2/
{}
```

The registry reads the file again when it changes, so `htpasswd -B /root/lab/reg/auth/htpasswd grace` adds a user with no restart. Mount the directory rather than the file: tools that replace the file, instead of writing into it, would leave a file mount pointing at the old one. A hash that is not bcrypt is refused, and the log says why:

```console
$ docker logs secure 2>&1 | grep 'error authenticating'
time="…" level=error msg="error authenticating user" error="crypto/bcrypt: hashedSecret too short to be a bcrypted password" …
```

htpasswd knows who you are, not what you may do: every user it accepts can push and pull every repository. For read-only users or per-repository permissions, the registry supports **token** authentication, where an authorization server hands out tokens scoped to repositories and actions, as Docker Hub's does. Products such as Harbor add projects and roles on top of the same registry.

```quiz
id: htpasswd-scope
question: "The registry uses htpasswd with the users `ci` and `viewer`. What can `viewer` do?"
options:
  - text: "Push and pull every repository, exactly like ci"
    correct: true
  - text: "Pull only, because only ci was meant to push"
    why: "htpasswd has no permissions: it only checks passwords."
  - text: "Nothing, until it is added to a group"
    why: "There are no groups either. Use token auth or a product such as Harbor for roles."
explain: "htpasswd authenticates; it does not authorize."
```

## Trusting the CA on another node

The daemon, not the client, connects to registries, so it is the daemon that must trust the CA. Put the CA certificate in `/etc/docker/certs.d/`, in a directory named exactly like the registry in image names, port included:

```sh
mkdir -p /etc/docker/certs.d/node1:5443
scp node1:/root/lab/reg/tls/ca.crt /etc/docker/certs.d/node1:5443/ca.crt
```

The daemon reads it at every connection: no reload, no restart. The CA is trusted for this registry only, not for every site the node visits. Each step has its own error, in this order:

```console
$ docker push node1:5443/team/base:1
failed to do request: Head "https://node1:5443/v2/team/base/blobs/sha256:a998…": tls: failed to verify certificate: x509: certificate signed by unknown authority
$ docker push node1:5443/team/base:1
push access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials
$ echo ship-it-19 | docker login node1:5443 -u ci --password-stdin
Login Succeeded
```

The first is a missing or misnamed `certs.d` directory: `/etc/docker/certs.d/node1` without the port gives the same error. The second is a missing login. A wrong password says `401 Unauthorized` at login.

The same directory takes two more files for registries that also want a client certificate, as the daemon in [[contexts-api-and-plugins]] did: `client.cert` and `client.key`.

Adding the CA to the system's store, with `update-ca-certificates`, also works, but trusts it for every program on the node, and dockerd reads that store only when it starts.

```quiz
id: certs-dir
question: "Pushes to `registry.lab:8443/app:1` fail with `x509: certificate signed by unknown authority`, although the CA is in `/etc/docker/certs.d/registry.lab/ca.crt`. What is wrong?"
options:
  - text: "The directory must be named registry.lab:8443, like the registry in the image name"
    correct: true
  - text: "The daemon must be restarted to read certs.d"
    why: "certs.d is read at every connection."
  - text: "The file must be called ca.pem"
    why: "ca.crt is the name certs.d expects for a CA."
explain: "The directory name is the registry's host and port, exactly."
```

## Practice

```task
id: secure-registry
title: TLS and a password
goal: |
  The lab CA is in `/root/lab/reg/tls`: `ca.crt` and `ca.key`. Issue the registry a key and certificate for the name **node1**, signed by it, in the same directory. Create the password file `/root/lab/reg/auth/htpasswd` with the user **ci** and the password **ship-it-19**. Then run **secure** from `registry:3` on port **5443** of the node, with TLS and htpasswd, mounting the two directories.
hints:
  - "The certificate needs `subjectAltName=DNS:node1`, given to `openssl x509 -req` in an `-extfile`."
  - "`htpasswd -Bbn ci ship-it-19`: registry:3 accepts bcrypt only."
  - "`REGISTRY_HTTP_TLS_CERTIFICATE`, `REGISTRY_HTTP_TLS_KEY`, `REGISTRY_AUTH=htpasswd`, `REGISTRY_AUTH_HTPASSWD_REALM` and `REGISTRY_AUTH_HTPASSWD_PATH`."
setup: |
  docker rm -f secure >/dev/null 2>&1
  rm -rf /root/lab/reg/tls /root/lab/reg/auth
  mkdir -p /root/lab/reg/tls && cd /root/lab/reg/tls
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.crt -subj '/CN=Lab Registry CA' 2>/dev/null
checks:
  - name: secure answers over TLS that the lab CA verifies, to ci
    run: curl -s --max-time 3 --cacert /root/lab/reg/tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/
    expect: "{}"
    within: 8
  - name: It refuses requests without a password
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 --cacert /root/lab/reg/tls/ca.crt https://node1:5443/v2/
    expect: "401"
  - name: It refuses a wrong password
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 --cacert /root/lab/reg/tls/ca.crt -u ci:wrong https://node1:5443/v2/
    expect: "401"
solution: |
  cd /root/lab/reg/tls
  openssl req -newkey rsa:2048 -nodes -keyout registry.key -out registry.csr -subj '/CN=node1'
  printf 'subjectAltName=DNS:node1,DNS:localhost\n' > san.ext
  openssl x509 -req -in registry.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out registry.crt -extfile san.ext
  mkdir -p /root/lab/reg/auth
  htpasswd -Bbn ci ship-it-19 > /root/lab/reg/auth/htpasswd
  docker run -d --name secure --restart unless-stopped -p 5443:5000 -v /root/lab/reg/tls:/certs:ro -v /root/lab/reg/auth:/auth:ro -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3
```

```task
id: push-from-node2
title: Push from node2
node: 2
goal: |
  On **node2**, the image `node1:5443/team/base:1` is tagged. Push it to **secure** on node1, which uses a certificate from the lab CA (`/root/lab/reg/tls/ca.crt` on node1) and accepts **ci** with the password **ship-it-19**. Make node2's daemon trust the CA for that registry only, without `insecure-registries`.
hints:
  - "`/etc/docker/certs.d/node1:5443/ca.crt`, copied with `scp node1:…`."
  - "`docker login node1:5443 -u ci --password-stdin`."
setup: |
  ssh node1 sh -s <<'EOF'
  @include shared/secure.sh
  EOF
  rm -rf /etc/docker/certs.d/node1:5443
  docker logout node1:5443 >/dev/null 2>&1
  docker pull -q alpine:3.22 >/dev/null
  docker tag alpine:3.22 node1:5443/team/base:1
checks:
  - name: node2's daemon trusts the lab CA for node1:5443
    run: ssh node1 cat /root/lab/reg/tls/ca.crt | cmp -s - /etc/docker/certs.d/node1:5443/ca.crt && echo trusted
    expect: trusted
  - name: node1:5443 is not an insecure registry
    run: jq -r '."insecure-registries" // [] | map(select(. == "node1:5443")) | length' /etc/docker/daemon.json
    expect: "0"
  - name: node2 is logged in to node1:5443
    run: jq -r '.auths | has("node1:5443")' ~/.docker/config.json
    expect: "true"
  - name: secure has team/base:1
    run: curl -s --max-time 3 --cacert /etc/docker/certs.d/node1:5443/ca.crt -u ci:ship-it-19 https://node1:5443/v2/team/base/tags/list
    expect: '{"name":"team/base","tags":["1"]}'
solution: |
  mkdir -p /etc/docker/certs.d/node1:5443
  scp node1:/root/lab/reg/tls/ca.crt /etc/docker/certs.d/node1:5443/ca.crt
  echo ship-it-19 | docker login node1:5443 -u ci --password-stdin
  docker push node1:5443/team/base:1
```

```task
id: add-user
title: A second user, without a restart
goal: |
  Add the user **reader** with the password **read-only-19** to **secure** on this node, without restarting or recreating it. `ci` must keep working.
hints:
  - "`htpasswd -B` without `-c` adds to an existing file."
  - "The registry notices the changed file by itself."
setup: |
  @include shared/secure.sh
  htpasswd -D /root/lab/reg/auth/htpasswd reader >/dev/null 2>&1
  docker inspect -f '{{.Id}} {{.State.StartedAt}}' secure > /root/lab/reg/.secure-started
checks:
  - name: reader logs in with read-only-19
    run: curl -s --max-time 3 --cacert /root/lab/reg/tls/ca.crt -u reader:read-only-19 https://node1:5443/v2/
    expect: "{}"
    within: 4
  - name: ci still logs in
    run: curl -s --max-time 3 --cacert /root/lab/reg/tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/
    expect: "{}"
  - name: secure was neither restarted nor recreated
    run: '[ "$(docker inspect -f "{{.Id}} {{.State.StartedAt}}" secure)" = "$(cat /root/lab/reg/.secure-started)" ] && echo same'
    expect: same
solution: |
  htpasswd -Bb /root/lab/reg/auth/htpasswd reader read-only-19
```

```mistakes Common mistakes
- **A certificate without a SAN for the name clients use.** Modern clients ignore the common name; the SAN must list it.
- **`certs.d/<host>` without the port.** The directory must match the registry's name exactly.
- **MD5 or SHA hashes in htpasswd.** registry:3 accepts bcrypt only: `htpasswd -B`.
- **Expecting htpasswd users to have roles.** Every user can push everything; use token auth for permissions.
- **`insecure-registries` to get past a certificate error.** It turns verification off; trust the CA instead.
```
