---
id: xds-and-service-meshes
title: "xDS, dynamic configuration and service meshes"
summary: "Envoy was built to be configured by a program. Learn the xDS resource types and how they travel: files, gRPC streams, state of the world or delta, one aggregated stream, with acknowledgements and a rejected update that leaves the last good configuration in place. Change a cluster's endpoints from a watched file while Envoy runs, with no restart and no reload, drain one with an EDS health status, and see a bad update refused. Then Envoy as the data plane under Istio, Envoy Gateway, Contour, Emissary-ingress and kgateway, certificates delivered by SDS for mutual TLS, and its statistics, access logs and tracing, each against what nginx does with a configuration file and a reload."
minutes: 40
objectives:
  - Name the xDS resource types and the nginx configuration each one replaces
  - Explain state of the world and delta xDS, the aggregated stream, acknowledgements and warming
  - Update a cluster's endpoints from a watched file without restarting Envoy, and explain why the file must be moved into place
  - Drain an endpoint with an EDS health status and read its flags in /clusters
  - Describe Envoy's place under Istio, Envoy Gateway, Contour, Emissary-ingress and kgateway, and how SDS delivers certificates for mutual TLS
  - Compare Envoy's statistics sinks, access loggers and tracers with nginx's observability tools
sources:
  - title: "Envoy: xDS REST and gRPC protocol (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/api-docs/xds_protocol.rst
  - title: "Envoy API: config_source.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/core/v3/config_source.proto
  - title: "Envoy: dynamic configuration from the file system (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/start/quick-start/configuration-dynamic-filesystem.rst
  - title: "Envoy: dynamic configuration from a control plane (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/start/quick-start/configuration-dynamic-control-plane.rst
  - title: "Envoy source: the file system subscription (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/config_subscription/filesystem/filesystem_subscription_impl.cc
  - title: "Envoy source: host health flags (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/upstream/host_utility.cc
  - title: "Envoy: cluster statistics (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/upstream/cluster_manager/cluster_stats.rst
  - title: "Envoy source: extensions and their status (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/extensions_metadata.yaml
  - title: "Istio: architecture"
    url: https://istio.io/latest/docs/ops/deployment/architecture/
  - title: "Istio: ambient mode overview"
    url: https://istio.io/latest/docs/ambient/overview/
  - title: "Istio: security concepts"
    url: https://istio.io/latest/docs/concepts/security/
  - title: "Envoy Gateway documentation"
    url: https://gateway.envoyproxy.io/docs/
  - title: "CNCF: Emissary-ingress becomes an incubating project"
    url: https://www.cncf.io/blog/2021/04/13/emissary-ingress-formerly-ambassador-is-now-a-cncf-incubating-project/
  - title: "nginx: ngx_http_upstream_module (resolve)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolve
---

## Configuration as an API

nginx's configuration is a file. To change it you edit the file and reload, and the master starts new workers that read it ([[reloads-and-upgrades]]). In a fleet where back ends come and go every minute, that means generating the file and reloading often, which is what ingress controllers for nginx do ([[nginx-and-kubernetes]]).

Envoy's configuration is a set of **resources**, protobuf messages of a few types. The bootstrap can hold them (`static_resources`), or name a source that delivers them while Envoy runs (`dynamic_resources`). The family of APIs that deliver them is **xDS**, "x discovery service", where x is the type:

| API | Resource | Type URL ends in | What nginx does instead |
| --- | --- | --- | --- |
| **LDS** | listeners, with their filter chains | `envoy.config.listener.v3.Listener` | `listen` and `server` blocks, reload |
| **RDS** | route configurations | `envoy.config.route.v3.RouteConfiguration` | `location` blocks, reload |
| **CDS** | clusters | `envoy.config.cluster.v3.Cluster` | `upstream` blocks, reload |
| **EDS** | endpoints of a cluster | `envoy.config.endpoint.v3.ClusterLoadAssignment` | `server` lines, reload; `resolve` re-reads DNS; NGINX Plus's API |
| **SDS** | secrets: certificates, keys, trusted CAs | `envoy.extensions.transport_sockets.tls.v3.Secret` | `ssl_certificate` files, reload |
| **RTDS** | runtime values: feature flags, percentages | `envoy.service.runtime.v3.Runtime` | none |
| **ECDS** | the configuration of one extension, such as a filter | `envoy.config.core.v3.TypedExtensionConfig` | none |

Every type URL starts with `type.googleapis.com/`, the same prefix as the `"@type"` fields in the bootstrap: a resource delivered over xDS is the same message you would write by hand.

The program that serves them is a **control plane** (or management server); the proxies it configures are the **data plane**. Envoy ships no control plane. Istio, Envoy Gateway, Contour and the others below are control planes, and the project's `go-control-plane` library is the usual starting point for writing one.

## How resources travel

A bootstrap names a **config source** for each type:

- **`path_config_source`**: a file on disk, read again when it changes. The lab uses this, below.
- **`api_config_source`** with `api_type: GRPC` or `DELTA_GRPC`: a long-lived gRPC stream to a management server, which pushes updates. `REST` polls a JSON endpoint instead.
- **`ads: {}`**: use the **aggregated** stream, one gRPC stream that carries every type.

Two flavours of the protocol:

- **State of the world** (SotW): each response carries every resource of the type that the client asked for. For listeners and clusters that is the whole set; a cluster missing from a response is removed.
- **Delta**: responses carry only resources that changed and the names of those removed. Large meshes use it because one changed endpoint does not resend thousands.

The protocol has rules that a file and a reload never needed:

- **ACK and NACK.** Envoy answers every response with a request that carries the `version_info` it accepted (an ACK), or the last good version plus an `error_detail` (a NACK). A rejected update leaves the previous configuration in force; nothing is half applied.
- **Ordering.** A route may name a cluster that has not arrived yet, and removing a cluster before the routes that use it drops traffic. On separate streams the order is not guaranteed; the aggregated stream lets the control plane send clusters before routes and add before remove ("make before break").
- **Warming.** A new cluster is not used until its endpoints (and its first health checks) are in; a new listener waits for its routes. The old one serves until then.

A bootstrap for a gRPC control plane, as the project's quick start writes it (not run here: the lab has no control plane):

```yaml
node:
  cluster: test-cluster
  id: test-id

dynamic_resources:
  ads_config:
    api_type: GRPC
    grpc_services:
    - envoy_grpc:
        cluster_name: xds_cluster
  cds_config:
    ads: {}
  lds_config:
    ads: {}

static_resources:
  clusters:
  - type: STRICT_DNS
    typed_extension_protocol_options:
      envoy.extensions.upstreams.http.v3.HttpProtocolOptions:
        "@type": type.googleapis.com/envoy.extensions.upstreams.http.v3.HttpProtocolOptions
        explicit_http_config:
          http2_protocol_options: {}
    name: xds_cluster
    load_assignment:
      cluster_name: xds_cluster
      endpoints:
      - lb_endpoints:
        - endpoint:
            address:
              socket_address:
                address: my-control-plane
                port_value: 18000
```

- **`node`**: who this Envoy is. The control plane uses `id` and `cluster` to decide which resources to send.
- **`ads_config`**: the aggregated stream, gRPC, to the cluster `xds_cluster`.
- **`cds_config: { ads: {} }`** and **`lds_config: { ads: {} }`**: fetch clusters and listeners over it. Routes and endpoints follow, named by the listeners and clusters.
- **`xds_cluster`**: the one cluster the bootstrap must define, the control plane itself. gRPC needs HTTP/2, hence `http2_protocol_options` in the cluster's protocol options.

## Endpoints from a file, live

Three back ends, and an Envoy whose cluster `apps` is of type `EDS` with its endpoints in a file:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
@include shared/envoy-eds.sh
cat /var/lib/nlab/run/envoy.pid > ~/lab/envoy/before.pid
cat ~/lab/envoy/eds/apps.yaml
```

The parts that are new, in `~/lab/envoy/envoy.yaml`:

```yaml
node:
  id: lab-envoy
  cluster: lab
...
  clusters:
  - name: apps
    type: EDS
    connect_timeout: 1s
    eds_cluster_config:
      eds_config:
        path_config_source:
          path: /home/learner/lab/envoy/eds/apps.yaml
          watched_directory:
            path: /home/learner/lab/envoy/eds
```

- **`node`**: who this Envoy is. Envoy refuses any xDS source, a file included, unless the bootstrap gives a node `id` and `cluster`.
- **`type: EDS`**: the endpoints are not in the cluster; they come from the cluster's **`eds_config`**.
- **`path_config_source.path`**: the file to read.
- **`watched_directory.path`**: "If configured, this directory will be watched for moves. When an entry in this directory is moved to, the path will be reloaded." Without it, Envoy watches the file itself, again only for moves, "because in general only moves are atomic". Writing the file in place changes nothing until something is moved into the directory.

The file `eds/apps.yaml` is a `DiscoveryResponse` written as YAML, what a control plane would send: **`resources`**, a list of resources each with its `"@type"`, here one `ClusterLoadAssignment` whose **`cluster_name`** is the cluster it belongs to and whose **`lb_endpoints`** are app1 and app2.

Add app3: write the new version beside the directory, then move it in:

```sh runnable
cat > ~/lab/envoy/apps.next.yaml <<'EOF'
resources:
- "@type": type.googleapis.com/envoy.config.endpoint.v3.ClusterLoadAssignment
  cluster_name: apps
  endpoints:
  - lb_endpoints:
    - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
    - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
    - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
EOF
mv ~/lab/envoy/apps.next.yaml ~/lab/envoy/eds/apps.yaml
```

```console runnable
$ i=0; until curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.membership_total' | grep -q ': 3$' || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.(membership_total|update_success)'
cluster.apps.membership_total: 3
cluster.apps.update_success: 2
$ for i in $(seq 9); do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test:8580/; done | sort | uniq -c
      3 app1
      3 app2
      3 app3
$ [ "$(cat /var/lib/nlab/run/envoy.pid)" = "$(cat ~/lab/envoy/before.pid)" ] && echo "same Envoy process"
same Envoy process
```
<!-- capture: membership_total reaches 3 within a second or two and update_success is one more than at start (2 here); app3 answers, though each worker thread balances on its own, so the three counts may be uneven; the process id has not changed -->

The running Envoy took the new endpoint without a restart, a reload or a dropped connection: the main thread read the file, built the new host set and posted it to each worker. **`update_success`** counts updates taken from the source, the first read at start included.

The nginx way to the same result is to edit the `upstream`, `nginx -t` and `nginx -s reload`: new workers start, old ones finish their requests. That is cheap enough for a change an hour and awkward for a change a second. Open-source nginx can follow DNS without a reload, `server name resolve;` since 1.27.3, and NGINX Plus has an API to add and remove servers ([[upstreams-and-load-balancing]]).

### A rejected update

Move in a file with a port that cannot exist:

```sh runnable
sed 's/8083/70000/' ~/lab/envoy/eds/apps.yaml > ~/lab/envoy/apps.next.yaml
mv ~/lab/envoy/apps.next.yaml ~/lab/envoy/eds/apps.yaml
```

```console runnable
$ i=0; until curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.update_rejected' | grep -q ': [1-9]' || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.(membership_total|update_rejected|update_success)'
cluster.apps.membership_total: 3
cluster.apps.update_rejected: 1
cluster.apps.update_success: 2
$ grep -m 1 'config update rejected' /var/lib/nlab/log/envoy.log
[2026-11-18 10:52:40.117][2402][warning][config] [source/extensions/config_subscription/filesystem/filesystem_subscription_impl.cc:81] Filesystem config update rejected: Proto constraint validation failed (ClusterLoadAssignmentValidationError.Endpoints[0]: embedded message failed validation | caused by LocalityLbEndpointsValidationError.LbEndpoints[2]: embedded message failed validation | caused by ... value must be less than or equal to 65535): ...
```
<!-- capture: update_rejected is 1 and membership_total stays 3; the warning names the file system subscription and the port's limit (its full text is long and varies) -->

Envoy validated the new resource, refused it, counted `update_rejected` and logged a warning from the `config` logger. The three endpoints it had stay in force. A gRPC control plane would have received a NACK carrying the same error. Put the good file back for the tasks:

```sh runnable
sed 's/70000/8083/' ~/lab/envoy/eds/apps.yaml > ~/lab/envoy/apps.next.yaml
mv ~/lab/envoy/apps.next.yaml ~/lab/envoy/eds/apps.yaml
```

### Draining an endpoint

An endpoint in EDS can carry a **`health_status`** set by the control plane, which knows a host is going away before Envoy can notice:

```yaml
    - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
      health_status: DRAINING
```

`HEALTHY` and `UNKNOWN` (the default) are used normally; `UNHEALTHY` and `TIMEOUT` show in `/clusters` as `/failed_eds_health`; `DEGRADED` as `/degraded_eds_health`, used only when too few hosts are healthy; and `DRAINING` as `/eds_status_draining`: the host stays listed but is **excluded**, so it gets no new requests while existing ones finish. It is what a rolling deploy needs: mark the host draining, wait, then remove it. nginx's nearest is the `drain` parameter on the `server` line (open source since 1.29.6) and a reload; it still lets through requests bound to the server by `sticky`, and without `sticky` it is the same as `down` ([[health-failover-and-affinity]]).

## Envoy as a data plane

Most Envoys are not configured by hand. They run under a control plane that turns higher-level objects into xDS:

| Project | What it is | How Envoy runs |
| --- | --- | --- |
| **Istio** | a service mesh; `istiod` is its control plane, serving xDS and acting as the certificate authority | sidecar mode: an Envoy in every pod beside the application; ambient mode: a per-node `ztunnel` for layer 4 and mutual TLS, plus Envoy-based **waypoint** proxies where layer 7 policy is needed |
| **Envoy Gateway** | the Envoy project's own Kubernetes Gateway API implementation | Envoy deployments as gateways at the edge of the cluster |
| **Contour** | an ingress controller with its own `HTTPProxy` resource and the Gateway API | Envoy as the reverse proxy |
| **Emissary-ingress** | an API gateway, formerly Ambassador, a CNCF incubating project since 2021 | Envoy, configured from annotations and its own resources |
| **kgateway** | a gateway that started as Gloo in 2018, now a CNCF sandbox project | Envoy, with its own policies over the Gateway API |

How nginx fits the same places is [[nginx-and-kubernetes]]: ingress controllers and NGINX Gateway Fabric generate nginx configuration and reload it (NGINX Plus changes upstreams through its API instead), and no mainstream mesh uses nginx as its sidecar today. Envoy's design, a configuration API, hot changes, per-cluster statistics and a sidecar-sized process, is why the mesh projects chose it.

### Certificates over SDS, and mutual TLS

A mesh encrypts and authenticates every call between services with **mutual TLS**: both sides present a certificate. Thousands of certificates that expire and are renewed automatically cannot be files edited by hand and loaded with reloads. Envoy fetches them as **SDS** resources:

- A TLS context (on a listener's filter chain for incoming connections, or on a cluster's transport socket for outgoing ones) names a secret and a config source, instead of a file path.
- In Istio's sidecar mode, "the Istio agent creates the private key and CSR, and then sends the CSR with its credentials to `istiod` for signing"; the certificate authority in `istiod` signs it, and Envoy "requests the certificate and key from the Istio agent in the same container" over the SDS API. The certificate names the workload's identity, its Kubernetes service account, which authorization policies match as a principal such as `cluster.local/ns/default/sa/curl`.
- The agent watches the certificate's expiry and repeats the process before it runs out; Envoy takes the new secret for new connections without a restart.

SDS also works from files: a `path_config_source` for the secret, watched like the EDS file above. nginx reads certificate files at start and on reload, or per handshake when `ssl_certificate` holds variables; the client side of mutual TLS is `ssl_verify_client`, and the proxy side `proxy_ssl_certificate` ([[mutual-tls-and-upstream-tls]]).

## Observability

Envoy measures more by default than nginx can without NGINX Plus, and sends it further:

- **Statistics**: counters, gauges and histograms per listener, connection manager, cluster and host, on `/stats` and `/stats/prometheus`. **Stats sinks** push them every 5 s (`stats_flush_interval`) to statsd, DogStatsD, a gRPC metrics service or an OpenTelemetry collector. nginx open source has `stub_status`'s seven numbers, and per-upstream numbers come from NGINX Plus's API or from log processing ([[observability]]).
- **Access logs**: per connection manager or listener, to a file, standard output, a gRPC log service or OpenTelemetry, with format strings or JSON, and **filters** that log only some requests (by status, duration, a runtime percentage). nginx's `access_log` has `if=` for the last part ([[logging]]).
- **Tracing**: the connection manager starts or continues a trace, adds spans for the proxy hop and passes the context on; providers include OpenTelemetry, Zipkin and Datadog. In 1.40's extension list the OpenTelemetry tracer (`envoy.tracers.opentelemetry`) is still marked **wip**, while the OpenTelemetry access logger is stable. nginx has the `ngx_otel_module` (packaged, loaded with `load_module`) for traces.

A tracing block on the connection manager, to show its shape (not run here: the lab has no collector):

```yaml
tracing:
  provider:
    name: envoy.tracers.opentelemetry
    typed_config:
      "@type": type.googleapis.com/envoy.config.trace.v3.OpenTelemetryConfig
      grpc_service:
        envoy_grpc:
          cluster_name: otel_collector
      service_name: web-edge
```

`grpc_service` names a cluster that reaches an OpenTelemetry collector over gRPC, and `service_name` is how this proxy appears in traces.

```mistakes
- **Writing an EDS file in place.** Envoy watches for moves; write a new file beside the directory and `mv` it in.
- **Moving the new file from another file system.** `mv` across file systems copies and deletes, which is not an atomic rename; keep the staging file next to the watched directory.
- **Expecting a bad update to break Envoy.** It is refused and counted (`update_rejected`); the last good configuration stays. Watch that counter, or a broken pipeline goes unnoticed.
- **Removing a cluster before the routes that use it.** Requests to the missing cluster fail; add before remove, which the aggregated stream makes possible.
- **Treating `DRAINING` as removal.** The host stays listed and keeps its open requests; remove it from EDS once they are done.
- **Assuming the OpenTelemetry tracer is production-ready.** Check its status in the release you run.
```

## Practice

```quiz
id: xd-types
question: "Which xDS API delivers the addresses of a cluster's back ends?"
options:
  - "CDS"
  - text: "EDS, with ClusterLoadAssignment resources"
    correct: true
  - "LDS"
  - "SDS"
explain: "CDS delivers the clusters themselves, LDS listeners, RDS routes, SDS certificates and keys; EDS fills a cluster of type EDS with endpoints."
```

```quiz
id: xd-nack
question: "A control plane sends Envoy an update that fails validation. What happens?"
options:
  - "Envoy exits so that a supervisor restarts it with the bootstrap"
  - "Envoy applies the valid parts"
  - text: "Envoy keeps the last accepted configuration and answers with a NACK carrying the error"
    correct: true
  - "Envoy removes the resources of that type"
explain: "The request after a rejected response carries the previous version_info and an error_detail. With files, the same rejection shows as update_rejected and a warning in the log."
```

```quiz
id: xd-delta
question: "What does delta xDS change compared with state of the world?"
options:
  - text: "Responses carry only changed resources and the names of removed ones, instead of the full set"
    correct: true
  - "It uses REST instead of gRPC"
  - "It needs no acknowledgements"
  - "It works only with files"
explain: "Both run over gRPC with ACKs and NACKs; delta saves resending thousands of unchanged resources in a large mesh."
```

```quiz
id: xd-move
question: "Envoy's EDS file is watched with `watched_directory`. Which update does Envoy take?"
options:
  - "`cat new.yaml > eds/apps.yaml`"
  - "`cp apps.next.yaml eds/apps.yaml`"
  - text: "`mv apps.next.yaml eds/apps.yaml`, with the new file on the same file system"
    correct: true
  - "Any of them, at the next stats flush"
explain: "Envoy reacts to a file being moved into the directory, the atomic way to swap a file; writing in place, as `cat >` and `cp` do, triggers nothing. GNU `sed -i` happens to work: it writes a temporary file beside the original and renames it over it."
```

```quiz
id: xd-mesh
question: "In Istio's ambient mode, which component handles layer 7 policy for a service?"
options:
  - "ztunnel, on every node"
  - text: "A waypoint proxy, which is Envoy"
    correct: true
  - "The application's sidecar"
  - "istiod itself"
explain: "ztunnel carries layer 4 traffic and mutual TLS for every pod on its node; waypoints, Envoy-based, are added where HTTP routing or policy is needed."
```

```task
id: xd-swap
title: Move a cluster to new back ends without a restart
goal: |
  Three back ends run. The setup started an Envoy (`~/lab/envoy/envoy.yaml`) whose cluster `apps` takes its endpoints from `~/lab/envoy/eds/apps.yaml`, watched through the directory `~/lab/envoy/eds`; it lists `app1` and `app2`.

  Make the cluster use **`app2` and `app3`** only (ports 8082 and 8083), **without** starting Envoy again: the same process must keep running.
hints:
  - "Write the new `ClusterLoadAssignment` to a file next to the directory, such as `~/lab/envoy/apps.next.yaml`, then `mv` it to `~/lab/envoy/eds/apps.yaml`."
  - "Writing `eds/apps.yaml` in place does nothing: Envoy watches for moves."
  - "`curl -sS -m 10 http://127.0.0.1:8588/clusters | grep health_flags` lists the endpoints Envoy has."
setup: |
  nlab backends 3 > /dev/null
  @include shared/envoy-eds.sh
  cat /var/lib/nlab/run/envoy.pid > /home/learner/lab/envoy/setup.pid
checks:
  - name: Requests reach only app2 and app3
    run: |
      for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test:8580/ 2>&1; done | sort -u | tr '\n' ' '
    expect: app2 app3
    within: 30
  - name: The same Envoy process lists 8083 and not 8081
    run: |
      c=$(curl -sS -m 10 http://127.0.0.1:8588/clusters 2>&1)
      p=restarted; [ "$(cat /var/lib/nlab/run/envoy.pid 2>/dev/null)" = "$(cat /home/learner/lab/envoy/setup.pid 2>/dev/null)" ] && p="same process"
      a=no; printf '%s\n' "$c" | grep -q '^apps::127.0.0.1:8083::health_flags::' && a=yes
      b=no; printf '%s\n' "$c" | grep -q '^apps::127.0.0.1:8081::health_flags::' && b=yes
      echo "$p, 8083 listed: $a, 8081 listed: $b"
    expect: "same process, 8083 listed: yes, 8081 listed: no"
    within: 30
solution: |
  cat > ~/lab/envoy/apps.next.yaml <<'EOF'
  resources:
  - "@type": type.googleapis.com/envoy.config.endpoint.v3.ClusterLoadAssignment
    cluster_name: apps
    endpoints:
    - lb_endpoints:
      - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
      - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
  EOF
  mv ~/lab/envoy/apps.next.yaml ~/lab/envoy/eds/apps.yaml
```

```task
id: xd-drain
title: Drain one endpoint through EDS
goal: |
  Three back ends run. The setup started an Envoy whose cluster `apps` takes its endpoints from `~/lab/envoy/eds/apps.yaml` (watched through `~/lab/envoy/eds`), now listing `app1`, `app2` and `app3`.

  Mark **`app1`** (port 8081) as **draining** in the endpoint data, so that it stays listed in the cluster but gets no new requests, without starting Envoy again.
hints:
  - "An `lb_endpoints` entry can carry `health_status` next to `endpoint`; the value for this job is `DRAINING`."
  - "Write the whole new file next to the directory and `mv` it into place."
setup: |
  nlab backends 3 > /dev/null
  @include shared/envoy-eds.sh
  cat > /home/learner/lab/envoy/apps.next.yaml <<'EOF'
  resources:
  - "@type": type.googleapis.com/envoy.config.endpoint.v3.ClusterLoadAssignment
    cluster_name: apps
    endpoints:
    - lb_endpoints:
      - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
      - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
      - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
  EOF
  mv /home/learner/lab/envoy/apps.next.yaml /home/learner/lab/envoy/eds/apps.yaml
  i=0; until curl -sS -m 2 'http://127.0.0.1:8588/stats?filter=cluster.apps.membership_total' 2>/dev/null | grep -q ': 3$' || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
  cat /var/lib/nlab/run/envoy.pid > /home/learner/lab/envoy/setup.pid
checks:
  - name: The same Envoy lists app1 as draining
    run: |
      f=$(curl -sS -m 10 http://127.0.0.1:8588/clusters 2>&1 | sed -n 's/^apps::127\.0\.0\.1:8081::health_flags:://p')
      p=restarted; [ "$(cat /var/lib/nlab/run/envoy.pid 2>/dev/null)" = "$(cat /home/learner/lab/envoy/setup.pid 2>/dev/null)" ] && p="same process"
      echo "$p, 8081: ${f:-not listed}"
    match: 'same process, 8081: .*/eds_status_draining.*'
    within: 30
  - name: New requests reach only app2 and app3
    run: |
      for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test:8580/ 2>&1; done | sort -u | tr '\n' ' '
    expect: app2 app3
    within: 30
solution: |
  cat > ~/lab/envoy/apps.next.yaml <<'EOF'
  resources:
  - "@type": type.googleapis.com/envoy.config.endpoint.v3.ClusterLoadAssignment
    cluster_name: apps
    endpoints:
    - lb_endpoints:
      - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        health_status: DRAINING
      - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
      - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
  EOF
  mv ~/lab/envoy/apps.next.yaml ~/lab/envoy/eds/apps.yaml
```
