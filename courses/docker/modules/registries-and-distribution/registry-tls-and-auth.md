---
id: registry-tls-and-auth
title: TLS and authentication
summary: "Make a registry other machines can use safely. Build a CA and a certificate whose SAN names the registry, serve it over TLS, and trust the CA in the daemon with certs.d (port included, .crt not .cert), then require client certificates (where the docs' indexed variable fails). Protect it with htpasswd, read every log line it writes, and find out what the docs get wrong: the file is reread while it runs, and a broken one doesn't stop it starting. Then keep the password out of config.json: trace a credential helper's calls, set up pass, the Linux default, and use DOCKER_AUTH_CONFIG."
minutes: 40
objectives:
  - Issue a registry certificate from your own CA with the right SAN, and serve the registry over TLS
  - Trust a CA for one registry with certs.d, and add client certificates for mutual TLS
  - Protect a registry with htpasswd, read its log, and add users while it runs
  - Explain when the CLI calls a credential helper, and keep logins in pass or DOCKER_AUTH_CONFIG instead of config.json
sources:
  - title: "Distribution: deploying a registry server"
    url: https://distribution.github.io/distribution/about/deploying/
  - title: "Distribution: configuring a registry"
    url: https://distribution.github.io/distribution/about/configuration/
  - title: Verify repository client with certificates
    url: https://docs.docker.com/engine/security/certificates/
  - title: docker login
    url: https://docs.docker.com/reference/cli/docker/login/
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

*Registry mirrors, insecure registries and proxies* in [[engine-administration]] showed the daemon's one exception: it talks plain HTTP to registries in `127.0.0.0/8` and `::1`, and HTTPS with a verified certificate to every other registry. Turning verification off with `insecure-registries` is the shortcut. This lesson does it properly, as the docs ask: "A production-ready registry must be protected by TLS and should ideally use an access-control mechanism" (from the docs, *Deploy a registry server*). By the end, a daemon pushes to `node1:5443` over verified TLS, with a password, and keeps that password out of `config.json`.

```diagram registry-tls-auth
Node2's daemon checks the registry's certificate against the CA in certs.d, then sends the password from config.json; the registry checks it against the htpasswd file.
```

## A certificate that names the registry

You need a **CA**, and a certificate for the registry signed by it. In production the CA is your company's, or a public one such as Let's Encrypt, and the registry side is the same. In the lab, make one with `openssl`. First the CA:

```console runnable
$ openssl req -quiet -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.crt -subj '/CN=Lab Registry CA'
-----
```

- **`req -x509`** makes a self-signed certificate instead of a request: the CA signs itself.
- **`-newkey rsa:2048 -nodes`** creates a new 2048-bit RSA key, not encrypted with a passphrase (`-nodes`, "no DES").
- **`-keyout ca.key -out ca.crt`**: the key, which signs certificates and must stay private, and the certificate, which you hand out.
- **`-subj '/CN=Lab Registry CA'`** gives the name without asking. **`-quiet`** hides the progress dots; the `-----` line is all that's left of them.

```console runnable
$ openssl x509 -in ca.crt -noout -subject -issuer -ext basicConstraints,keyUsage
subject=CN=Lab Registry CA
issuer=CN=Lab Registry CA
X509v3 Basic Constraints: critical
    CA:TRUE
```

Subject and issuer are the same, as for every root CA, and **`CA:TRUE`** under Basic Constraints marks it as one. There is no Key Usage extension, so `-ext keyUsage` printed nothing. Now the registry's key and a **certificate signing request** for it:

```console runnable
$ openssl req -quiet -newkey rsa:2048 -nodes -keyout registry.key -out registry.csr -subj '/CN=node1'
-----
```

The CA signs the request. The certificate must name the host that clients use, in its **subject alternative names**: clients check the SAN, not the common name.

```console runnable
$ printf 'subjectAltName=DNS:node1,DNS:localhost\n' > san.ext; openssl x509 -req -in registry.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out registry.crt -extfile san.ext
Certificate request self-signature ok
subject=CN=node1
```

- **`-req -in registry.csr`** reads a request instead of a certificate.
- **`-CA ca.crt -CAkey ca.key`** signs it with the CA. **`-CAcreateserial`** creates `ca.srl`, the file that numbers certificates.
- **`-extfile san.ext`** adds the extension in the file: `subjectAltName=DNS:node1,DNS:localhost`.

`Certificate request self-signature ok` means the request was signed by the key it carries, so whoever made it holds the key. Check the result:

```console runnable
$ openssl x509 -in registry.crt -noout -subject -issuer -ext subjectAltName; openssl verify -CAfile ca.crt registry.crt; ls
subject=CN=node1
issuer=CN=Lab Registry CA
X509v3 Subject Alternative Name:
    DNS:node1, DNS:localhost
registry.crt: OK
ca.crt
ca.key
ca.srl
registry.crt
registry.csr
registry.key
san.ext
```

`DNS:node1, DNS:localhost`, issued by the lab CA, and `openssl verify` accepts it. The name `node1` is the node's address on the lab network:

```console runnable
$ getent hosts node1
172.19.0.3        node1  node1
```

## TLS on the registry

Two variables turn TLS on: `http.tls.certificate` and `http.tls.key`. The registry still listens on 5000 inside the container; publish it on 5443:

```console runnable
$ docker run -d --name secure -p 5443:5000 -v /home/learner/lab/reg/tls:/certs:ro -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key -e REGISTRY_LOG_LEVEL=info registry:3 >/dev/null; sleep 2; docker logs secure 2>&1 | grep -o 'msg="[^"]*"'
msg="No HTTP secret provided - generated random secret. This may cause problems with uploads if multiple registries are behind a load-balancer. To provide a shared secret, fill in http.secret in the configuration file or set the REGISTRY_HTTP_SECRET environment variable."
msg="redis not configured"
msg="using inmemory blob descriptor cache"
msg="Starting upload purge in 17m0s"
msg="providing prometheus metrics on /metrics"
msg="debug server listening :5001"
msg="restricting TLS version to tls1.2 or higher"
msg="restricting TLS cipher suites to: TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384,TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384,TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256,TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256,TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256,TLS_AES_128_GCM_SHA256,TLS_CHACHA20_POLY1305_SHA256,TLS_AES_256_GCM_SHA384"
msg="listening on [::]:5000, tls"
```

Three new lines:

- **`restricting TLS version to tls1.2 or higher`**: `http.tls.minimumtls`, which "Defaults to tls1.2" (from the docs).
- **`restricting TLS cipher suites to: …`**: the suites it accepts, set by `http.tls.ciphersuites`.
- **`listening on [::]:5000, tls`**: the API now speaks only HTTPS.

A client that doesn't know the CA refuses the connection:

```console runnable
$ curl -sS https://node1:5443/v2/; echo "exit $?"
curl: (60) SSL certificate OpenSSL verify result: unable to get local issuer certificate (20)
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
exit 60
```

**`curl: (60)`** with `unable to get local issuer certificate`: the certificate is signed by a CA curl doesn't trust. Give it the CA:

```console runnable
$ curl -s --cacert ca.crt https://node1:5443/v2/; echo
{}
```

The name has to match too. The same registry by its IP address:

```console runnable
$ IP=$(getent hosts node1 | cut -d' ' -f1); curl -sS --cacert ca.crt https://$IP:5443/v2/; echo "exit $?"
curl: (60) SSL: no alternative certificate subject name matches target IPv4 address '172.19.0.3'
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
exit 60
```

**`no alternative certificate subject name matches target IPv4 address`**: the SAN lists names, not `172.19.0.3`. A certificate for an address needs an `IP:` entry in its SAN. Plain HTTP to the TLS port:

```console runnable
$ curl -s http://node1:5443/v2/; echo
Client sent an HTTP request to an HTTPS server.
```

Go's HTTP server, which the registry uses, answers plain HTTP on a TLS port with that sentence. The handshake, from `curl -v`:

```console runnable
$ curl -sv --cacert ca.crt https://node1:5443/v2/ 2>&1 | grep -E '^\* (SSL connection|ALPN|Server certificate| +subject| +issuer| +subjectAltName|SSL certificate verify)'
* ALPN: curl offers h2,http/1.1
* SSL connection using TLSv1.3 / TLS_AES_128_GCM_SHA256 / X25519MLKEM768 / RSASSA-PSS
* ALPN: server accepted h2
* Server certificate:
*   subject: CN=node1
*   issuer: CN=Lab Registry CA
*   subjectAltName: "node1" matches cert's "node1"
```

- **`ALPN: curl offers h2,http/1.1`** and **`server accepted h2`**: they agree on HTTP/2.
- **`TLSv1.3 / TLS_AES_128_GCM_SHA256 / X25519MLKEM768 / RSASSA-PSS`**: the TLS version, the cipher, the key exchange (X25519 combined with the post-quantum ML-KEM-768), and the signature algorithm.
- **`subjectAltName: "node1" matches cert's "node1"`**: the name check.

Why a port at all? A registry's name in an image reference must contain a `.` or a `:`, or be `localhost`; otherwise its first part is read as a Docker Hub namespace, as *Names, tags, and digests* in [[images-and-registries]] showed. `node1:5443/team/base:1` is unambiguous. A name such as `registry.example.com` works on port 443 with no port at all.

## Trusting the CA in the daemon

The daemon, not the CLI, connects to registries, so it's the daemon that must trust the CA. `node1` is not a loopback address, so the daemon checks the certificate:

```console runnable
$ docker tag busybox node1:5443/team/base:1; docker push node1:5443/team/base:1
The push refers to repository [node1:5443/team/base]
55d2dadd4bbc: Unavailable
failed to do request: Head "https://node1:5443/v2/team/base/blobs/sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927": tls: failed to verify certificate: x509: certificate signed by unknown authority
```

**`x509: certificate signed by unknown authority`**: the push stopped at the daemon's first `HEAD` request for a blob, and the layer shows `Unavailable`. The docs on the fix (*Verify repository client with certificates*):

> A custom certificate is configured by creating a directory under the daemon's certificate root using the same name as the registry's hostname, such as `localhost`. All `*.crt` files are added to this directory as CA roots.

On Linux, the certificate root is `/etc/docker/certs.d/`. Rootless Docker uses `~/.config/docker/certs.d`, and Docker Desktop takes client certificates from `~/.docker/certs.d` on your computer and copies them into its VM. Name the directory after the host alone:

```console runnable
$ sudo mkdir -p /etc/docker/certs.d/node1; sudo cp ca.crt /etc/docker/certs.d/node1/; docker push -q node1:5443/team/base:1
failed to do request: Head "https://node1:5443/v2/team/base/blobs/sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927": tls: failed to verify certificate: x509: certificate signed by unknown authority
```

The same error. The registry's name is `node1:5443`, port included, so the directory must be too:

```console runnable
$ sudo mv /etc/docker/certs.d/node1 /etc/docker/certs.d/node1:5443; ls /etc/docker/certs.d/node1:5443; docker push -q node1:5443/team/base:1
ca.crt
node1:5443/team/base:1

 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e -> sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
```

That push worked, with no reload and no restart: the daemon reads the directory when it connects. Any name ending in `.crt` counts:

```console runnable
$ sudo mv /etc/docker/certs.d/node1:5443/ca.crt /etc/docker/certs.d/node1:5443/lab-ca.crt; docker push -q node1:5443/team/base:1
node1:5443/team/base:1

 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e -> sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
```

A CA named `.cert` doesn't:

```console runnable
$ sudo mv /etc/docker/certs.d/node1:5443/lab-ca.crt /etc/docker/certs.d/node1:5443/ca.cert; docker push -q node1:5443/team/base:1
failed to load X509 key pair: tls: found a certificate rather than a key in the PEM for the private key
```

The docs explain why: "The Docker daemon interprets `.crt` files as CA certificates and `.cert` files as client certificates". A `.cert` file is half of a client key pair, so the daemon looks for its key, and the push fails with `failed to load X509 key pair`. The docs quote a different message, `Missing key KEY_NAME for client certificate CERT_NAME`, which Docker 29.8.1 no longer prints.

The CA in `certs.d` is trusted for this registry only, not for every site the node visits. On Linux it is added to the system's CAs for that registry: "On Linux any root certificates authorities are merged with the system defaults" (from the docs).

### Client certificates

The registry can also ask the client for a certificate, so that only machines holding one signed by your CA can connect at all. Issue one for the daemon, with **`extendedKeyUsage=clientAuth`**, the purpose a client certificate needs:

```console runnable
$ openssl req -quiet -newkey rsa:2048 -nodes -keyout client.key -out client.csr -subj '/CN=node1-daemon'; printf 'extendedKeyUsage=clientAuth\n' > client.ext; openssl x509 -req -in client.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out client.cert -extfile client.ext; openssl x509 -in client.cert -noout -subject -ext extendedKeyUsage
-----
Certificate request self-signature ok
subject=CN=node1-daemon
subject=CN=node1-daemon
X509v3 Extended Key Usage:
    TLS Web Client Authentication
```

The setting is `http.tls.clientcas`, a list of CA files. The docs' rule for lists is to put the index in the variable name, as in `REGISTRY_HTTP_TLS_LETSENCRYPT_HOSTS_0`:

```console runnable
$ docker run -d --name mtls0 -v /home/learner/lab/reg/tls:/certs:ro -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key -e REGISTRY_HTTP_TLS_CLIENTCAS_0=/certs/ca.crt registry:3 >/dev/null; sleep 2; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' mtls0; docker logs mtls0 2>&1 | tail -1 | grep -o 'level=.*msg="[^"]*"'
exited 1
level=fatal msg="open : no such file or directory"
```

The registry **exited with 1**: `open : no such file or directory`, an empty path. The parser handles an index by adding an element to the list and then setting the rest of the path inside it (from the source, `configuration/parser.go`):

```go
	case reflect.Slice:
		idx, err := strconv.Atoi(path[0])
		if err != nil {
			return fmt.Errorf("non-numeric index: %s", path[0])
		}

		if idx > v.Len() {
			return fmt.Errorf("undefined index: %s", path[0])
		}

		// if there is no element or the current slice length
		// is the same as the indexed variable create a new element,
		// append it and then set it to the passed in env var value.
		if v.Len() == 0 || idx == v.Len() {
			typ := v.Type().Elem()
			elem := reflect.New(typ).Elem()
			v.Set(reflect.Append(v, elem))
		}
		return p.overwriteFields(v.Index(idx), fullpath, path[1:], payload)
```

For a list of plain strings there is no rest of the path: `path[1:]` is empty, and nothing in `overwriteFields` handles a string with an empty path, so the new element stays `""`. A whole list as a YAML value works, because the parser unmarshals the value into the field:

```console runnable
$ docker rm -f secure >/dev/null; docker run -d --name secure -p 5443:5000 -v /home/learner/lab/reg/tls:/certs:ro -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key -e 'REGISTRY_HTTP_TLS_CLIENTCAS=[/certs/ca.crt]' -e REGISTRY_LOG_LEVEL=info registry:3 >/dev/null; sleep 2; curl -sS --cacert ca.crt https://node1:5443/v2/; echo "exit $?"; curl -s --cacert ca.crt --cert client.cert --key client.key https://node1:5443/v2/; echo
curl: (55) OpenSSL SSL_read: OpenSSL/3.5.8: error:0A00045C:SSL routines::tlsv13 alert certificate required, errno 0
exit 55
{}
```

`'REGISTRY_HTTP_TLS_CLIENTCAS=[/certs/ca.crt]'` started the registry. `curl` without a certificate gets **`tlsv13 alert certificate required`** (exit 55); with `--cert client.cert --key client.key` it gets `{}`. The daemon needs the pair too:

```console runnable
$ sudo mv /etc/docker/certs.d/node1:5443/ca.cert /etc/docker/certs.d/node1:5443/ca.crt; docker push -q node1:5443/team/base:1
failed to do request: Head "https://node1:5443/v2/team/base/blobs/sha256:55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07": remote error: tls: certificate required
```

**`remote error: tls: certificate required`**. Put the client pair in the registry's `certs.d` directory, as `client.cert` and `client.key`:

```console runnable
$ sudo cp client.cert client.key /etc/docker/certs.d/node1:5443/; ls /etc/docker/certs.d/node1:5443; docker push -q node1:5443/team/base:1
ca.crt
client.cert
client.key
node1:5443/team/base:1

 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e -> sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
```

The directory now holds the three files the docs' layout shows:

- **`ca.crt`**: the CA that signed the registry's certificate, in PEM.
- **`client.cert`**: the client certificate the daemon presents.
- **`client.key`**: its key.

The registry logged each refused handshake:

```console runnable
$ docker logs secure 2>&1 | grep -c 'tls: '; docker logs secure 2>&1 | grep -o 'http: TLS handshake error from [0-9.]*:[0-9]*: .*' | sed 's/:[0-9]*: /: /' | sort | uniq -c
3
      3 http: TLS handshake error from 172.19.0.3: tls: client didn't provide a certificate
```

Three, from the `curl` and the push that came without a certificate. `clientauth` sets how strict the check is, and "Defaults to require-and-verify-client-cert" (from the docs). [[contexts-api-and-plugins]] protects the daemon's own API with the same kind of client certificates.

```quiz
id: certs-dir
question: "Pushes to `registry.lab:8443/app:1` fail with `x509: certificate signed by unknown authority`, although the CA is in `/etc/docker/certs.d/registry.lab/ca.crt`. What is wrong?"
options:
  - text: "The directory must be named registry.lab:8443, like the registry in the image name"
    correct: true
  - text: "The daemon must be restarted to read certs.d"
    why: "certs.d is read when the daemon connects; no restart is needed."
  - text: "The file must be called ca.pem"
    why: "Any `.crt` file in the directory is a CA; `.pem` is not read as one."
explain: "The directory name is the registry's host and port, exactly."
```

```quiz
id: client-cas-env
question: "A registry is started with `-e REGISTRY_HTTP_TLS_CLIENTCAS_0=/certs/ca.crt` and exits with `open : no such file or directory`. Which variable works?"
options:
  - text: "`REGISTRY_HTTP_TLS_CLIENTCAS=[/certs/ca.crt]`"
    correct: true
  - text: "`REGISTRY_HTTP_TLS_CLIENTCAS_1=/certs/ca.crt`"
    why: "Index 1 of an empty list is refused as an undefined index, and an index never sets a string element anyway."
  - text: "`REGISTRY_HTTP_TLS_CLIENTCA=/certs/ca.crt`"
    why: "There is no field called ClientCA; the registry ignores it with a warning and requires no client certificate."
explain: "For a list of strings, give the whole list as a YAML value. An index adds an element but leaves it empty."
```

## Users with htpasswd

The simplest authentication is a file of users and password hashes, as Apache's `htpasswd` makes them. "The only supported password format is `bcrypt`. Entries with other hash types are ignored" (from the docs), so always pass `-B`:

```console runnable
$ htpasswd -Bbn ci ship-it-19 | tee auth/htpasswd
ci:$2y$05$HbHTpBGF9MOVYNyIXUXN3uLbp5gon6IS3IY7JONgNp0GixwT77ogu
```

- **`-B`**: bcrypt. **`-b`**: the password is on the command line instead of asked for. **`-n`**: print the line instead of writing a file.
- **`ci:$2y$05$…`**: the user, then the hash. `$2y$` is bcrypt, and `05` its cost: 2⁵ rounds of key setup.

Three more variables name the method, the **realm** the client is told about, and the file. Mount the directory, read-only:

```console runnable
$ docker run -d --name secure --restart unless-stopped -p 5443:5000 -v /home/learner/lab/reg/tls:/certs:ro -v /home/learner/lab/reg/auth:/auth:ro -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd -e REGISTRY_LOG_LEVEL=info registry:3 >/dev/null; sleep 2; curl -si --cacert tls/ca.crt https://node1:5443/v2/ | tr -d '\r'; echo
HTTP/2 401
content-type: application/json
docker-distribution-api-version: registry/2.0
www-authenticate: Basic realm="lab"
content-length: 87
date: Mon, 05 Oct 2026 03:55:08 GMT

{"errors":[{"code":"UNAUTHORIZED","message":"authentication required","detail":null}]}
```

**`HTTP/2 401`**, with **`www-authenticate: Basic realm="lab"`**: the challenge that tells a client to send a user and password with HTTP Basic authentication. The body is the registry's error, `UNAUTHORIZED`. The docs warn: "Only use the `htpasswd` authentication scheme with TLS configured, since basic authentication sends passwords as part of the HTTP header."

```console runnable
$ curl -s --cacert tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/; echo; for u in ci:wrong nobody:x; do curl -s -o /dev/null -w "$u %{http_code}\n" --cacert tls/ca.crt -u $u https://node1:5443/v2/; done
{}
ci:wrong 401
nobody:x 401
```

The right password gets `{}`; a wrong password and an unknown user both get `401`. The log tells them apart:

```console runnable
$ docker logs secure 2>&1 | grep -v '^172\.' | grep -v 'msg="\(response completed\|redis not\|using \|providing\|debug server\|Starting\|listening\|restricting\|No HTTP\)' | cut -c1-400
time="2026-10-05T03:55:08.097539257Z" level=warning msg="error authorizing context: basic authentication challenge for realm \"lab\": invalid authorization credential" environment=development go.version=go1.26.8 http.request.host="node1:5443" http.request.id=01a10a33-79bf-783b-af18-4af1eeac181f http.request.method=GET http.request.remoteaddr="172.19.0.3:35690" http.request.uri=/v2/ http.request.us
time="2026-10-05T03:55:08.117092007Z" level=info msg="authorized request" auth.user.name=ci environment=development go.version=go1.26.8 http.request.host="node1:5443" http.request.id=01a10a33-79d1-786e-bdf4-d950841ccbd9 http.request.method=GET http.request.remoteaddr="172.19.0.3:35700" http.request.uri=/v2/ http.request.useragent=curl/8.22.0 instance.id=01a10a33-71eb-723a-87c0-eddcb7659ff4 service
time="2026-10-05T03:55:08.128621548Z" level=info msg="user failed to authenticate" environment=development error="crypto/bcrypt: hashedPassword is not the hash of the given password" go.version=go1.26.8 http.request.host="node1:5443" http.request.id=01a10a33-79dd-77b0-92a7-72a2dd6e8560 http.request.method=GET http.request.remoteaddr="172.19.0.3:35712" http.request.uri=/v2/ http.request.useragent=c
time="2026-10-05T03:55:08.128697298Z" level=warning msg="error authorizing context: basic authentication challenge for realm \"lab\": authentication failure" environment=development go.version=go1.26.8 http.request.host="node1:5443" http.request.id=01a10a33-79dd-77b0-92a7-72a2dd6e8560 http.request.method=GET http.request.remoteaddr="172.19.0.3:35712" http.request.uri=/v2/ http.request.useragent=cu
time="2026-10-05T03:55:08.140089465Z" level=warning msg="error authorizing context: basic authentication challenge for realm \"lab\": authentication failure" environment=development go.version=go1.26.8 http.request.host="node1:5443" http.request.id=01a10a33-79e8-7d3e-94dc-ef2f5f290eaf http.request.method=GET http.request.remoteaddr="172.19.0.3:35726" http.request.uri=/v2/ http.request.useragent=cu
```

- **`invalid authorization credential`**, a `warning`: the first request had no password at all.
- **`authorized request`** with **`auth.user.name=ci`**: who was let in.
- **`user failed to authenticate`** with `crypto/bcrypt: hashedPassword is not the hash of the given password`, at `info`, then **`authentication failure`**: a wrong password for a user who exists.
- An unknown user gets only the `authentication failure` line.

The source explains the last two (from the source, `registry/auth/htpasswd/htpasswd.go`):

```go
func (htpasswd *htpasswd) authenticateUser(ctx context.Context, username string, password string) error {
	credentials, ok := htpasswd.entries[username]
	if !ok {
		// timing attack paranoia, always compare the hash even if the user is not found.
		_ = bcrypt.CompareHashAndPassword(htpasswd.dummyHash, []byte(password))
		return auth.ErrAuthenticationFailure
	}

	if err := bcrypt.CompareHashAndPassword(credentials, []byte(password)); err != nil {
		logger := dcontext.GetLogger(ctx).WithError(err).WithField("username", username)
		if !errors.Is(err, bcrypt.ErrMismatchedHashAndPassword) {
			logger.Error("error authenticating user")
		} else {
			logger.Info("user failed to authenticate")
		}
		// Always return a generic "ErrAuthenticationFailure", not the underlying error.
		return auth.ErrAuthenticationFailure
	}

	return nil
}
```

An unknown user is still compared against a dummy hash, so a wrong user takes as long as a wrong password and the timing doesn't reveal which users exist. Either way the client gets the same generic failure.

### Logging in

The daemon sends a password only if the CLI gives it one:

```console runnable
$ docker push node1:5443/team/base:1
The push refers to repository [node1:5443/team/base]
55d2dadd4bbc: Unavailable
push access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials
```

**`no basic auth credentials`**: the CLI had no login for `node1:5443`. A wrong password is refused at login, before anything is stored:

```console runnable
$ echo wrong | docker login node1:5443 -u ci --password-stdin; echo "exit $?"
Error response from daemon: login attempt to https://node1:5443/v2/ failed with status: 401 Unauthorized
exit 1
```

The right one:

```console runnable
$ echo ship-it-19 | docker login node1:5443 -u ci --password-stdin

WARNING! Your credentials are stored unencrypted in '/home/learner/.docker/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
```

Logged in, with a warning that the password is stored unencrypted:

```console runnable
$ cat ~/.docker/config.json; echo; jq -r '.auths["node1:5443"].auth' ~/.docker/config.json | base64 -d; echo
{
	"auths": {
		"node1:5443": {
			"auth": "Y2k6c2hpcC1pdC0xOQ=="
		}
	}
}
ci:ship-it-19
```

`auth` is base64 of `ci:ship-it-19`, readable by anyone who can read the file. *Credential helpers* below removes it. The push now works:

```console runnable
$ docker push -q node1:5443/team/base:1
node1:5443/team/base:1

 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e -> sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
```

### Users added while it runs

The docs say "The `htpasswd` file is loaded once, at startup". Add two users to the running registry, one with an MD5 hash (`-m`) and one with bcrypt, and watch the file's inode:

```console runnable
$ docker inspect -f '{{.RestartCount}} {{.State.StartedAt}}' secure; ls -i auth/htpasswd; htpasswd -bm auth/htpasswd old md5-pass-19; htpasswd -Bb auth/htpasswd reader read-only-19; ls -i auth/htpasswd; cut -c1-12 auth/htpasswd
0 2026-10-05T03:55:05.950332381Z
  14489 auth/htpasswd
Adding password for user old
Adding password for user reader
  14489 auth/htpasswd
ci:$2y$05$Hb

old:$apr1$Ls
reader:$2y$0
```

`RestartCount` 0, and the same inode `14489` before and after: `htpasswd` wrote into the file instead of replacing it. Now try all three users:

```console runnable
$ for u in old:md5-pass-19 reader:read-only-19 ci:ship-it-19; do curl -s -o /dev/null -w "${u%%:*} %{http_code}\n" --cacert tls/ca.crt -u $u https://node1:5443/v2/; done; docker inspect -f '{{.RestartCount}} {{.State.StartedAt}}' secure
old 401
reader 200
ci 200
0 2026-10-05T03:55:05.950332381Z
```

**`reader` is in**, with the same `StartedAt`: the registry read the file again without a restart. **`old` is refused**, because its `$apr1$` MD5 hash is not bcrypt. The source rereads the file whenever its modification time changes (from the source, `registry/auth/htpasswd/access.go`):

```go
	// Dynamically parsing the latest account list
	fstat, err := os.Stat(ac.path)
	if err != nil {
		return nil, err
	}

	lastModified := fstat.ModTime()
	ac.mu.Lock()
	if ac.htpasswd == nil || !ac.modtime.Equal(lastModified) {
		ac.modtime = lastModified

		f, err := os.Open(ac.path)
		if err != nil {
			ac.mu.Unlock()
			return nil, err
		}
		defer f.Close()

		h, err := newHTPasswd(f, ac.overrideDummyHash)
		if err != nil {
			ac.mu.Unlock()
			return nil, err
		}
		ac.htpasswd = h
	}
```

So the docs' "loaded once, at startup" is out of date for 3.1.2. Mount the directory rather than the file: a tool that replaces the file with a new one, instead of writing into it, would leave a single-file bind mount showing the old one. The MD5 user's failure is an `error` in the log:

```console runnable
$ docker logs secure 2>&1 | grep 'username=old' | grep -o 'level=[a-z]* msg="[^"]*"\|error="[^"]*"'
level=error msg="error authenticating user"
error="crypto/bcrypt: hashedSecret too short to be a bcrypted password"
```

`hashedSecret too short to be a bcrypted password`: the entry is read, but it can never match.

### Who may do what

htpasswd knows who you are, not what you may do:

```console runnable
$ echo read-only-19 | docker login node1:5443 -u reader --password-stdin >/dev/null; docker tag busybox node1:5443/reader/was-here:1; docker push -q node1:5443/reader/was-here:1 >/dev/null && echo pushed; curl -s --cacert tls/ca.crt -u reader:read-only-19 https://node1:5443/v2/_catalog; echo

WARNING! Your credentials are stored unencrypted in '/home/learner/.docker/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

pushed
{"repositories":["reader/was-here","team/base"]}
```

`reader` pushed a repository of its own. Every user htpasswd accepts can push and pull every repository. For read-only users or permissions per repository, the registry supports **token** authentication: "Token-based authentication allows you to decouple the authentication system from the registry" (from the docs). An authorization server issues tokens scoped to repositories and actions, as Docker Hub's does in *Docker Hub in depth*. The other providers are `silly`, which "simply checks for the existence of the `Authorization` header" and is "only appropriate for development", and `none`. "You can configure only one authentication provider."

### A broken or missing file

The docs: "If the file is invalid, the registry will display an error and will not start." Break the file while the registry runs:

```console runnable
$ printf 'not a valid line\n' > auth/htpasswd; docker inspect -f '{{.State.Status}}' secure; curl -s -w ' %{http_code}\n' --cacert tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/
running
 400
```

Still `running`, and the request gets an empty **`400`**. Restart it with the broken file:

```console runnable
$ docker restart secure >/dev/null; sleep 2; docker inspect -f '{{.State.Status}}' secure; curl -s -w ' %{http_code}\n' --cacert tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/; docker logs secure 2>&1 | grep 'level=error' | tail -1 | grep -o 'msg="[^"]*"\|err.message="[^"]*"\|error="[^"]*"'
running
 400
msg="error checking authorization: htpasswd: invalid entry at line 1: \"
```

It starts anyway, and the error appears in the log only when a request comes in: `error checking authorization: htpasswd: invalid entry at line 1: "…`. The registry checks only that the file exists when it starts, and parses it on the first request that carries a password. The parse error quotes the line (from the source, `htpasswd.go`):

```go
			return nil, fmt.Errorf("htpasswd: invalid entry at line %d: %q", line, scanner.Text())
```

Fix the file and it works again, still without a restart:

```console runnable
$ htpasswd -Bbn ci ship-it-19 > auth/htpasswd; curl -s -w ' %{http_code}\n' --cacert tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/
{} 200
```

A **missing** file is different: "the file will be created and provisioned with a default user and automatically generated password" (from the docs):

```console runnable
$ mkdir prov; docker run -d --name prov -v /home/learner/lab/reg/prov:/auth -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3 >/dev/null; sleep 2; docker logs prov 2>&1 | grep 'htpasswd is missing' | sed 's/password=[^ ]*/password=<random>/' | grep -o 'level=.*user=docker'; cut -c1-11 prov/htpasswd; echo
level=warning msg="htpasswd is missing, provisioning with default user" environment=development go.version=go1.26.8 instance.id=01a10a33-84cd-702c-a771-c25efd463489 password=<random> service=registry user=docker
docker:$2a$
```

The registry created the file with the user **`docker`**, a bcrypt hash (`$2a$`), and a random password in the log, replaced here with `<random>`. A typo in `REGISTRY_AUTH_HTPASSWD_PATH` gives you a registry that works, with a password nobody chose, so check the log for `htpasswd is missing`.

```quiz
id: htpasswd-scope
question: "The registry uses htpasswd with the users `ci` and `viewer`. What can `viewer` do?"
options:
  - text: "Push and pull every repository, exactly like ci"
    correct: true
  - text: "Pull only, because only ci was meant to push"
    why: "htpasswd has no permissions: it only checks passwords."
  - text: "Nothing, until it is added to a group"
    why: "There are no groups either. Use token auth, or a product such as Harbor, for roles."
explain: "htpasswd authenticates; it does not authorize."
```

```quiz
id: htpasswd-reload
question: "You run `htpasswd -Bb ~/lab/reg/auth/htpasswd grace pw-19` while the registry runs, with the directory mounted. When can grace log in?"
options:
  - text: "At once: the registry rereads the file when its modification time changes"
    correct: true
  - text: "After `docker restart`, because the docs say the file is loaded at startup"
    why: "registry:3 (Distribution 3.1.2) checks the file's modification time on every request with a password."
  - text: "Never, because the file is mounted read-only"
    why: "Read-only applies to the container; you changed the file on the host."
explain: "The docs' 'loaded once, at startup' is out of date."
```

## Credential helpers

Logging out removes the login from `config.json`:

```console runnable
$ docker logout node1:5443; cat ~/.docker/config.json; echo
Removing login credentials for node1:5443
{
	"auths": {}
}
```

A **credential helper** keeps the secret somewhere else. *The client's configuration and credentials* in [[contexts-api-and-plugins]] lists the protocol: a program called `docker-credential-<name>`, run with one argument (`store`, `get`, `erase` or `list`) and talking JSON on standard input and output. To see when the CLI calls one, this helper logs each call to `helper.log` and keeps the logins in `creds.json`:

```console runnable
$ cat /usr/local/bin/docker-credential-lab
#!/usr/bin/env python3
# docker-credential-lab: keeps logins in a JSON file, and logs every call
import json, os, sys
STORE = '/home/learner/lab/reg/creds.json'
LOG = '/home/learner/lab/reg/helper.log'
action = sys.argv[1] if len(sys.argv) > 1 else ''
data = sys.stdin.read().strip() if action in ('store', 'get', 'erase') else ''
with open(LOG, 'a') as f:
    f.write(action + ' ' + (json.loads(data)['ServerURL'] if action == 'store' else data) + '\n')
creds = json.load(open(STORE)) if os.path.exists(STORE) else {}
if action == 'store':
    c = json.loads(data)
    creds[c['ServerURL']] = {'Username': c['Username'], 'Secret': c['Secret']}
elif action == 'get':
    if data not in creds:
        print('credentials not found in native keychain')
        sys.exit(1)
    print(json.dumps({'ServerURL': data, **creds[data]}))
elif action == 'erase':
    creds.pop(data, None)
elif action == 'list':
    print(json.dumps({url: c['Username'] for url, c in creds.items()}))
else:
    print('unknown action: ' + action)
    sys.exit(1)
with open(STORE, 'w') as f:
    json.dump(creds, f)
```

Name it in `credsStore`, and log in:

```console runnable
$ echo '{"credsStore": "lab"}' > ~/.docker/config.json; echo ship-it-19 | docker login node1:5443 -u ci --password-stdin; cat ~/.docker/config.json; echo
Login Succeeded
{
	"auths": {
		"node1:5443": {}
	},
	"credsStore": "lab"
}
```

No warning this time, and `config.json` keeps only an empty entry for `node1:5443`, so the CLI knows there is a login, plus `"credsStore": "lab"`. The call and the stored login:

```console runnable
$ cat helper.log; cat creds.json; echo
store node1:5443
{"node1:5443": {"Username": "ci", "Secret": "ship-it-19"}}
```

One `store`, with the server, user and secret on standard input. A push:

```console runnable
$ : > helper.log; docker push -q node1:5443/team/base:1 >/dev/null; cat helper.log
get node1:5443
```

One `get`: the CLI asked the helper for the password and passed it to the daemon. A pull and a build that pulls:

```console runnable
$ docker rmi node1:5443/team/base:1 >/dev/null; : > helper.log; docker pull -q node1:5443/team/base:1; printf 'FROM node1:5443/team/base:1\nRUN true\n' | docker build -q --pull -t lab/from-secure - >/dev/null; cat helper.log
node1:5443/team/base:1
get node1:5443
get node1:5443
```

A `get` for each. The helper also answers by hand:

```console runnable
$ docker-credential-lab list; echo; echo node1:5443 | docker-credential-lab get; echo nowhere:1 | docker-credential-lab get; echo "exit $?"
{"node1:5443": "ci"}

{"ServerURL": "node1:5443", "Username": "ci", "Secret": "ship-it-19"}
credentials not found in native keychain
exit 1
```

`list` maps servers to users, `get` returns the JSON, and an unknown server gets **`credentials not found in native keychain`** with exit 1. That exact sentence matters: the CLI's client library recognizes it, treats it as "no login" and goes on without a password, while any other output is an error that stops the push or pull (from the source, `client/client.go` in `docker-credential-helpers`):

```go
func Get(program ProgramFunc, serverURL string) (*credentials.Credentials, error) {
	cmd := program(credentials.ActionGet)
	cmd.Input(strings.NewReader(serverURL))

	out, err := cmd.Output()
	if err != nil {
		if credentials.IsErrCredentialsNotFoundMessage(string(out)) {
			return nil, credentials.NewErrCredentialsNotFound()
		}

		if isValidErr := isValidCredsMessage(string(out)); isValidErr != nil {
			err = isValidErr
		}

		return nil, fmt.Errorf("error getting credentials - err: %v, out: `%s`", err, strings.TrimSpace(string(out)))
```

Log out:

```console runnable
$ : > helper.log; docker logout node1:5443; cat helper.log; cat ~/.docker/config.json; echo; cat creds.json; echo
Removing login credentials for node1:5443
erase node1:5443
erase node1:5443
erase http://node1:5443
erase https://node1:5443
{
	"auths": {},
	"credsStore": "lab"
}
{}
```

**Four `erase` calls**: `node1:5443` twice, then `http://node1:5443` and `https://node1:5443`. The comment in the source gives the reason (from the source, `cli/command/registry/logout.go`):

```go
	var (
		regsToLogout    = []string{serverAddress}
		hostnameAddress = serverAddress
	)
	if !isDefaultRegistry {
		hostnameAddress = credentials.ConvertToHostname(serverAddress)
		// the tries below are kept for backward compatibility where a user could have
		// saved the registry in one of the following format.
		regsToLogout = append(regsToLogout, hostnameAddress, "http://"+hostnameAddress, "https://"+hostnameAddress)
	}
```

`config.json` keeps `credsStore`, and `creds.json` is empty. **`credHelpers`** chooses a helper per registry instead of one for all:

```console runnable
$ echo '{"credHelpers": {"node1:5443": "lab"}}' > ~/.docker/config.json; echo ship-it-19 | docker login node1:5443 -u ci --password-stdin; cat ~/.docker/config.json; echo
Login Succeeded
{
	"auths": {
		"node1:5443": {}
	},
	"credHelpers": {
		"node1:5443": "lab"
	}
}
```

For `node1:5443` the CLI uses `lab`; any other registry would use `credsStore`, or `config.json` without one. The CLI picks the helper like this (from the source, `cli/config/configfile/file.go`):

```go
// getConfiguredCredentialStore returns the credential helper configured for the
// given registry, the default credsStore, or the empty string if neither are
// configured.
func getConfiguredCredentialStore(c *ConfigFile, registryHostname string) string {
	if c.CredentialHelpers != nil && registryHostname != "" {
		if helper, exists := c.CredentialHelpers[registryHostname]; exists {
			return helper
		}
	}
	return c.CredentialsStore
}
```

### pass, the Linux default

The docs: "By default, Docker looks for the native binary on each of the platforms, i.e. `osxkeychain` on macOS, `wincred` on Windows, and `pass` on Linux. A special case is that on Linux, Docker will fall back to the `secretservice` binary if it cannot find the `pass` binary." The source (from `cli/config/credentials/default_store_linux.go` and `default_store.go`):

```go
func defaultCredentialsStore() string {
	if _, err := exec.LookPath("pass"); err == nil {
		return "pass"
	}

	return "secretservice"
}
```

```go
func DetectDefaultStore(customStore string) string {
	if customStore != "" {
		// use user-defined
		return customStore
	}

	platformDefault := defaultCredentialsStore()
	if platformDefault == "" {
		return ""
	}

	if _, err := exec.LookPath(remoteCredentialsPrefix + platformDefault); err != nil {
		return ""
	}
	return platformDefault
}
```

So the CLI looks for the program **`pass`**, and then needs **`docker-credential-pass`** on the `PATH` as well; without `pass` it wants `docker-credential-secretservice`. The node has none of them, so a login with no `config.json` falls back to the file:

```console runnable
$ docker logout node1:5443 >/dev/null; rm ~/.docker/config.json; command -v pass docker-credential-pass docker-credential-secretservice; echo ship-it-19 | docker login node1:5443 -u ci --password-stdin 2>&1 | head -2; jq -c . ~/.docker/config.json; docker logout node1:5443 >/dev/null; rm ~/.docker/config.json

WARNING! Your credentials are stored unencrypted in '/home/learner/.docker/config.json'.
{"auths":{"node1:5443":{"auth":"Y2k6c2hpcC1pdC0xOQ=="}}}
```

`command -v` printed nothing, and the login wrote `auth` into `config.json`. Install `pass` and the helper from the `docker-credential-helpers` releases ("You can download the helpers from the `docker-credential-helpers` releases page", from the docs):

```console runnable
$ sudo apt-get update -qq && sudo apt-get install -y -qq --no-install-recommends pass >/dev/null 2>&1; A=$(docker version -f '{{.Server.Arch}}'); sudo curl -fsSL -o /usr/local/bin/docker-credential-pass https://github.com/docker/docker-credential-helpers/releases/download/v0.9.9/docker-credential-pass-v0.9.9.linux-$A; sudo chmod +x /usr/local/bin/docker-credential-pass; docker-credential-pass version; command -v pass
docker-credential-pass (github.com/docker/docker-credential-helpers) v0.9.9
/usr/bin/pass
```

`docker version -f '{{.Server.Arch}}'` gives `arm64` here and `amd64` on most PCs, the same words the release file names use. `pass` keeps each secret in a file encrypted with **GPG**, so it needs a GPG key and a store initialized for it:

```console runnable
$ gpg --batch --passphrase '' --quick-gen-key lab-user default default never 2>&1; pass init lab-user
gpg: directory '/home/learner/.gnupg' created
gpg: keybox '/home/learner/.gnupg/pubring.kbx' created
gpg: /home/learner/.gnupg/trustdb.gpg: trustdb created
gpg: directory '/home/learner/.gnupg/openpgp-revocs.d' created
gpg: revocation certificate stored as '/home/learner/.gnupg/openpgp-revocs.d/81C9B8F8DA8270FA49135CE33099A07F0C033162.rev'
mkdir: created directory '/home/learner/.password-store/'
Password store initialized for lab-user
```

- **`gpg --batch --passphrase '' --quick-gen-key lab-user default default never`** creates a key for the user ID `lab-user`, with the default algorithm and usage, that never expires, and no passphrase. A passphrase would protect the key, but then reading a secret needs the passphrase entered through `gpg-agent`.
- **`pass init lab-user`** creates `~/.password-store` and encrypts everything in it to that key.

Log in with no `config.json` at all:

```console runnable
$ echo ship-it-19 | docker login node1:5443 -u ci --password-stdin; cat ~/.docker/config.json; echo
Login Succeeded
{
	"auths": {
		"node1:5443": {}
	},
	"credsStore": "pass"
}
```

No warning, and the CLI wrote **`"credsStore": "pass"`** by itself. The detection only runs when the file has no logins, helpers or stores (from the source, `cli/config/config.go`):

```go
	if !configFile.ContainsAuth() {
		configFile.CredentialsStore = credentials.DetectDefaultStore(configFile.CredentialsStore)
	}
```

Where the secret went:

```console runnable
$ find ~/.password-store -name '*.gpg'; echo bm9kZTE6NTQ0Mw== | base64 -d; echo
/home/learner/.password-store/docker-credential-helpers/bm9kZTE6NTQ0Mw==/ci.gpg
node1:5443
```

`docker-credential-helpers/<server in base64>/<user>.gpg`: `bm9kZTE6NTQ0Mw==` is `node1:5443`.

```console runnable
$ pass show docker-credential-helpers/bm9kZTE6NTQ0Mw==/ci; echo; docker-credential-pass list; echo
ship-it-19
{"node1:5443":"ci"}
```

`pass show` decrypts it with the GPG key, and `docker-credential-pass list` answers like any helper. The password is encrypted on disk, but anyone who can use the GPG key, here the learner's with no passphrase, can read it. Pushes work as before:

```console runnable
$ docker push -q node1:5443/team/base:1
node1:5443/team/base:1
```

Logging out removes the file from the store:

```console runnable
$ docker logout node1:5443; find ~/.password-store -name '*.gpg' | wc -l
Removing login credentials for node1:5443
0
```

### DOCKER_AUTH_CONFIG

In CI, writing a login to disk at all is often unwanted. The CLI also reads logins from the **`DOCKER_AUTH_CONFIG`** variable, in the same JSON as `config.json` (from the source, `cli/config/configfile/file.go`):

```go
	envConfig := os.Getenv(DockerEnvConfigKey)
	if envConfig == "" {
		return store
	}

	authConfig, err := parseEnvConfig(envConfig)
	if err != nil {
		_, _ = fmt.Fprintln(os.Stderr, "Failed to create credential store from DOCKER_AUTH_CONFIG: ", err)
		return store
	}

	// use DOCKER_AUTH_CONFIG if set
	// it uses the native or file store as a fallback to fetch and store credentials
	envStore, err := memorystore.New(
		memorystore.WithAuthConfig(authConfig),
		memorystore.WithFallbackStore(store),
	)
	if err != nil {
		_, _ = fmt.Fprintln(os.Stderr, "Failed to create credential store from DOCKER_AUTH_CONFIG: ", err)
		return store
	}

	return envStore
```

```console runnable
$ rm ~/.docker/config.json; A=$(printf ci:ship-it-19 | base64); C=$(jq -nc --arg a $A '{auths: {"node1:5443": {auth: $a}}}'); echo $C; DOCKER_AUTH_CONFIG=$C docker push -q node1:5443/team/base:1; DOCKER_AUTH_CONFIG=$C docker logout node1:5443; ls ~/.docker
{"auths":{"node1:5443":{"auth":"Y2k6c2hpcC1pdC0xOQ=="}}}
node1:5443/team/base:1

 Warn -> DOCKER_AUTH_CONFIG is set and takes precedence.
         Unset DOCKER_AUTH_CONFIG to restore the CLI auth behaviour.

Removing login credentials for node1:5443
memorystore:  error erasing credentials - err: exit status 1, out: `exit status 1: Error: docker-credential-helpers/bm9kZTE6NTQ0Mw== is not in the password store.`
memorystore:  error erasing credentials - err: exit status 1, out: `exit status 1: Error: docker-credential-helpers/bm9kZTE6NTQ0Mw== is not in the password store.`
memorystore:  error erasing credentials - err: exit status 1, out: `exit status 1: Error: docker-credential-helpers/aHR0cDovL25vZGUxOjU0NDM= is not in the password store.`
memorystore:  error erasing credentials - err: exit status 1, out: `exit status 1: Error: docker-credential-helpers/aHR0cHM6Ly9ub2RlMTo1NDQz is not in the password store.`
buildx
```

- **`echo $C`**: the variable's value, an `auths` object with the base64 `auth`.
- **The push worked** with no `config.json` and no login: `ls ~/.docker` shows only `buildx`.
- **`docker logout`** warns that `DOCKER_AUTH_CONFIG is set and takes precedence`, then tries the four erases against the store behind it. That store is `pass` again, detected because there is no `config.json` and `pass` is still installed, and it has nothing to erase, so each erase reports `is not in the password store`.

The warning comes from `cli/command/registry/warning.go`:

```go
// maybePrintEnvAuthWarning if the `DOCKER_AUTH_CONFIG` environment variable is
// set this function will output a warning to stdErr
func maybePrintEnvAuthWarning(out command.Streams) {
	if os.Getenv(configfile.DockerEnvConfigKey) != "" {
		tui.NewOutput(out.Err()).
			PrintWarning("%[1]s is set and takes precedence.\nUnset %[1]s to restore the CLI auth behaviour.\n", configfile.DockerEnvConfigKey)
	}
}
```

```quiz
id: four-erases
question: "With a credential helper, `docker logout node1:5443` calls the helper's `erase` four times. Why?"
options:
  - text: "Logins saved by older clients may be under `node1:5443`, `http://node1:5443` or `https://node1:5443`, so the CLI erases every form"
    correct: true
  - text: "The helper failed three times and the CLI retried"
    why: "Every call succeeded; the CLI tries each form once, as `logout.go` shows."
  - text: "One erase per layer pushed"
    why: "Logout doesn't know about pushes; it erases by server address."
explain: "The extra forms are 'kept for backward compatibility' (from the source)."
```

```quiz
id: default-store
question: "On a Linux machine with `pass` and `docker-credential-pass` installed and no `~/.docker/config.json`, you run `docker login`. Where does the password go?"
options:
  - text: "Into pass, and config.json gets `\"credsStore\": \"pass\"`"
    correct: true
  - text: "Into config.json, because credsStore is not set"
    why: "With no logins in the file, the CLI detects `pass` and uses it."
  - text: "Into the Secret Service"
    why: "secretservice is the fallback only when the `pass` program is missing."
explain: "DetectDefaultStore picks pass when both `pass` and `docker-credential-pass` are on the PATH."
```

## Practice

```task
id: secure-registry
title: TLS and a password
goal: |
  The lab CA is in `~/lab/reg/tls`: `ca.crt` and `ca.key`. Issue the registry a key and certificate for the name **node1**, signed by it, in the same directory. Create the password file `~/lab/reg/auth/htpasswd` with the user **ci** and the password **ship-it-19**. Then run **secure** from `registry:3` on port **5443** of the node, with TLS and htpasswd, mounting the two directories.
hints:
  - "The certificate needs `subjectAltName=DNS:node1`, given to `openssl x509 -req` in an `-extfile`."
  - "`htpasswd -Bbn ci ship-it-19`: registry:3 accepts bcrypt only."
  - "`REGISTRY_HTTP_TLS_CERTIFICATE`, `REGISTRY_HTTP_TLS_KEY`, `REGISTRY_AUTH=htpasswd`, `REGISTRY_AUTH_HTPASSWD_REALM` and `REGISTRY_AUTH_HTPASSWD_PATH`."
setup: |
  docker rm -f secure >/dev/null 2>&1
  rm -rf /home/learner/lab/reg/tls /home/learner/lab/reg/auth
  mkdir -p /home/learner/lab/reg/tls && cd /home/learner/lab/reg/tls
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.crt -subj '/CN=Lab Registry CA' 2>/dev/null
checks:
  - name: secure answers over TLS that the lab CA verifies, to ci
    run: curl -s --max-time 3 --cacert /home/learner/lab/reg/tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/
    expect: "{}"
    within: 8
  - name: It refuses requests without a password
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 --cacert /home/learner/lab/reg/tls/ca.crt https://node1:5443/v2/
    expect: "401"
  - name: It refuses a wrong password
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 --cacert /home/learner/lab/reg/tls/ca.crt -u ci:wrong https://node1:5443/v2/
    expect: "401"
solution: |
  cd /home/learner/lab/reg/tls
  openssl req -newkey rsa:2048 -nodes -keyout registry.key -out registry.csr -subj '/CN=node1'
  printf 'subjectAltName=DNS:node1,DNS:localhost\n' > san.ext
  openssl x509 -req -in registry.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out registry.crt -extfile san.ext
  mkdir -p /home/learner/lab/reg/auth
  htpasswd -Bbn ci ship-it-19 > /home/learner/lab/reg/auth/htpasswd
  docker run -d --name secure --restart unless-stopped -p 5443:5000 -v /home/learner/lab/reg/tls:/certs:ro -v /home/learner/lab/reg/auth:/auth:ro -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3
```

```task
id: push-from-node2
title: Push from node2
node: 2
goal: |
  On **node2**, the image `node1:5443/team/base:1` is tagged. Push it to **secure** on node1, which uses a certificate from the lab CA (`~/lab/reg/tls/ca.crt` on node1) and accepts **ci** with the password **ship-it-19**. Make node2's daemon trust the CA for that registry only, without `insecure-registries`.
hints:
  - "`/etc/docker/certs.d/node1:5443/ca.crt`, copied with `scp node1:…` and put there with `sudo`: `/etc/docker` is root's."
  - "`docker login node1:5443 -u ci --password-stdin`."
setup: |
  ssh node1 sh -s <<'EOF'
  @include shared/secure.sh
  EOF
  sudo rm -rf /etc/docker/certs.d/node1:5443
  docker logout node1:5443 >/dev/null 2>&1
  docker pull -q alpine:3.22 >/dev/null
  docker tag alpine:3.22 node1:5443/team/base:1
checks:
  - name: node2's daemon trusts the lab CA for node1:5443
    run: ssh node1 cat /home/learner/lab/reg/tls/ca.crt | cmp -s - /etc/docker/certs.d/node1:5443/ca.crt && echo trusted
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
  sudo mkdir -p /etc/docker/certs.d/node1:5443
  scp node1:/home/learner/lab/reg/tls/ca.crt /tmp/ca.crt && sudo cp /tmp/ca.crt /etc/docker/certs.d/node1:5443/ca.crt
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
  htpasswd -D /home/learner/lab/reg/auth/htpasswd reader >/dev/null 2>&1
  docker inspect -f '{{.Id}} {{.State.StartedAt}}' secure > /home/learner/lab/reg/.secure-started
checks:
  - name: reader logs in with read-only-19
    run: curl -s --max-time 3 --cacert /home/learner/lab/reg/tls/ca.crt -u reader:read-only-19 https://node1:5443/v2/
    expect: "{}"
    within: 4
  - name: ci still logs in
    run: curl -s --max-time 3 --cacert /home/learner/lab/reg/tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/
    expect: "{}"
  - name: secure was neither restarted nor recreated
    run: '[ "$(docker inspect -f "{{.Id}} {{.State.StartedAt}}" secure)" = "$(cat /home/learner/lab/reg/.secure-started)" ] && echo same'
    expect: same
solution: |
  htpasswd -Bb /home/learner/lab/reg/auth/htpasswd reader read-only-19
```

```task
id: no-plain-password
title: A login that stays out of config.json
goal: |
  **secure** runs on this node at `node1:5443`, and the daemon already trusts its CA. The helper `docker-credential-lab` is installed: it keeps logins in `~/lab/reg/creds.json`. Configure the CLI to use it **for node1:5443 only**, log in as **ci** with the password **ship-it-19**, and push `node1:5443/team/base:1`, which is tagged. `~/.docker/config.json` must not contain the password in any form.
hints:
  - "`credHelpers` maps one registry to a helper: `{\"credHelpers\": {\"node1:5443\": \"lab\"}}`."
  - "Log in after writing config.json, so the login goes to the helper."
setup: |
  @include shared/secure.sh
  sudo mkdir -p /etc/docker/certs.d/node1:5443
  sudo cp /home/learner/lab/reg/tls/ca.crt /etc/docker/certs.d/node1:5443/ca.crt
  sudo tee /usr/local/bin/docker-credential-lab >/dev/null <<'EOF'
  @include shared/docker-credential-lab
  EOF
  sudo chmod +x /usr/local/bin/docker-credential-lab
  rm -f /home/learner/lab/reg/creds.json /home/learner/lab/reg/helper.log
  docker logout node1:5443 >/dev/null 2>&1
  mkdir -p ~/.docker && rm -f ~/.docker/config.json
  docker pull -q busybox >/dev/null
  docker tag busybox node1:5443/team/base:1
checks:
  - name: node1:5443 uses the lab helper
    run: jq -r '.credHelpers["node1:5443"]' ~/.docker/config.json
    expect: lab
  - name: config.json has no auth field
    run: jq '[.. | objects | select(has("auth"))] | length' ~/.docker/config.json
    expect: "0"
  - name: The helper holds ci's login for node1:5443
    run: jq -r '.["node1:5443"].Username' /home/learner/lab/reg/creds.json
    expect: ci
  - name: secure has team/base:1
    run: curl -s --max-time 3 --cacert /home/learner/lab/reg/tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/team/base/tags/list
    expect: '{"name":"team/base","tags":["1"]}'
solution: |
  echo '{"credHelpers": {"node1:5443": "lab"}}' > ~/.docker/config.json
  echo ship-it-19 | docker login node1:5443 -u ci --password-stdin
  docker push node1:5443/team/base:1
```

```mistakes Common mistakes
- **A certificate without a SAN for the name clients use.** Clients check the SAN, not the common name, and an IP address needs an `IP:` entry.
- **`certs.d/<host>` without the port.** The directory must match the registry's name exactly.
- **A CA file named `.cert`.** The daemon reads it as a client certificate and looks for its key; CAs end in `.crt`.
- **`REGISTRY_HTTP_TLS_CLIENTCAS_0`.** It leaves an empty path and the registry exits; give the list as a YAML value.
- **MD5 or SHA hashes in htpasswd.** registry:3 accepts bcrypt only: `htpasswd -B`. Other entries never match.
- **A wrong `REGISTRY_AUTH_HTPASSWD_PATH`.** The registry creates a file there with a user `docker` and a random password.
- **Expecting htpasswd users to have roles.** Every user can push everything; use token auth for permissions.
- **Writing `config.json` with a redirect when `~/.docker` does not exist.** `echo ... > ~/.docker/config.json` fails outright, and the next `docker login` then creates the file itself - with the password in it, which is the one thing the helper was there to prevent. `mkdir -p ~/.docker` first.
- **`insecure-registries` to get past a certificate error.** It turns verification off; trust the CA instead.
- **Leaving the password in config.json.** Use a credential helper, or `DOCKER_AUTH_CONFIG` in CI.
```
