---
id: stacks
title: Stacks
summary: Typing `docker service create` for every part of an app does not scale, and it leaves no record. A stack deploys a whole app from a Compose file, with a `deploy` section for the swarm. Deploy one and find its services by their short names; read the file as the stack sees it; redeploy without replacing tasks, merge files and prune; learn which keys a swarm ignores, converts anyway or refuses, and why `.env` does nothing; build, push and pin images; map every `deploy` key to the service it produces; and remove a stack, minding its volumes.
minutes: 40
objectives:
  - Deploy a multi-service app with `docker stack deploy`, and reach its services by their names in the file
  - Read a stack with `docker stack config`, and predict which redeploys replace tasks
  - Update a stack by editing, merging and pruning, and remove it with its leftovers in mind
  - Tell which Compose keys a swarm ignores, converts anyway or refuses, and how stacks handle variables
  - Map each `deploy` key to the service spec it produces, including jobs, resources and placement
sources:
  - title: "Deploy a stack to a swarm"
    url: https://docs.docker.com/engine/swarm/stack-deploy/
  - title: "docker stack deploy"
    url: https://docs.docker.com/reference/cli/docker/stack/deploy/
  - title: "docker stack config"
    url: https://docs.docker.com/reference/cli/docker/stack/config/
  - title: "docker stack rm"
    url: https://docs.docker.com/reference/cli/docker/stack/rm/
  - title: "Compose file version 3 reference (legacy)"
    url: https://docs.docker.com/reference/compose-file/legacy-versions/
resources:
  - title: "Compose Deploy Specification"
    url: https://docs.docker.com/reference/compose-file/deploy/
    kind: reference
    note: "The `deploy` section in the current Compose Specification, mostly the same keys."
  - title: "docker/cli: cli/compose/types/types.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/compose/types/types.go
    kind: reference
    note: "The lists of keys a stack ignores, warns about and refuses."
  - title: "dockersamples/example-voting-app"
    url: https://github.com/dockersamples/example-voting-app
    kind: lab
    note: "A five-service sample app with a stack file, to deploy on your own swarm."
---
## A whole app from one file

A **stack** is a group of services, networks, volumes, secrets and configs, deployed together from one Compose file. The file is the kind [[compose]] used, plus a `deploy` section for what only a swarm understands. Two services on an overlay network:

```console runnable
$ cd /home/learner/lab/shop && cat compose.yaml && docker stack deploy -c compose.yaml shop
services:
  web:
    image: nginx:alpine
    ports:
      - "8083:80"
    networks: [back]
    deploy:
      replicas: 2
      update_config:
        parallelism: 1
        order: start-first
  api:
    image: traefik/whoami:v1.11
    networks: [back]
    deploy:
      replicas: 1
      placement:
        constraints: [node.role == manager]

networks:
  back:
    driver: overlay
Since --detach=false was not specified, tasks will be created in the background.
In a future release, --detach=false will become the default.
Creating network shop_back
Creating service shop_web
Creating service shop_api
```

The file:

- **`web`**: `nginx:alpine`, port 8083 published through the routing mesh, **`replicas: 2`**, and an update policy of one task at a time, start-first (the previous lesson).
- **`api`**: `traefik/whoami:v1.11`, **one replica**, placed only on managers.
- **`networks: back: driver: overlay`**: a network for the two services to talk on. In a stack, networks are overlay networks unless you say otherwise.

The output:

- **`Since --detach=false was not specified, tasks will be created in the background.`** and **`In a future release, --detach=false will become the default.`**: unlike `docker service create`, `docker stack deploy` does **not** wait for the tasks by default (`--detach` defaults to `true`). It printed this on stderr and returned.
- **`Creating network shop_back`**, **`Creating service shop_web`**, **`Creating service shop_api`**: every object gets the stack's name, `shop`, as a prefix. The network comes first, since the services need it.

The commands for stacks:

```console runnable
$ sleep 8; docker stack ls; docker stack services shop; docker stack ps shop --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}}'
NAME      SERVICES
shop      2
ID             NAME       MODE         REPLICAS   IMAGE                  PORTS
jkffmnwn2c7x   shop_api   replicated   1/1        traefik/whoami:v1.11
ymndp8j0lrrl   shop_web   replicated   2/2        nginx:alpine           *:8083->80/tcp
shop_api.1 node1 Running Running 7 seconds ago
shop_web.1 node2 Running Running 8 seconds ago
shop_web.2 node1 Running Running 8 seconds ago
```

- **`docker stack ls`**: the stacks and their number of services.
- **`docker stack services shop`**: `docker service ls` for this stack only. `REPLICAS 2/2` and `1/1`, the image as written in the file, and the mesh port.
- **`docker stack ps shop`**: `docker service ps` for all the stack's services. `shop_api.1` runs on node1, the only manager.

A stack is not an object of its own in the swarm. It is a **label** on everything it created:

```console runnable
$ docker network ls --filter label=com.docker.stack.namespace=shop; docker service inspect -f '{{json .Spec.Labels}}' shop_web; docker service inspect -f '{{json .Spec.TaskTemplate.Networks}}' shop_api; docker service inspect -f '{{json .Spec.TaskTemplate.ContainerSpec.Labels}}' shop_api
NETWORK ID     NAME        DRIVER    SCOPE
yes6acjbx3xx   shop_back   overlay   swarm
{"com.docker.stack.image":"nginx:alpine","com.docker.stack.namespace":"shop"}
[{"Target":"yes6acjbx3xxki08322x9exmr","Aliases":["api"]}]
{"com.docker.stack.namespace":"shop"}
```

- **`--filter label=com.docker.stack.namespace=shop`**: the network carries the label, and so does everything else the stack made. `docker stack ls`, `services`, `ps` and `rm` all work by this filter.
- **`{"com.docker.stack.image":"nginx:alpine","com.docker.stack.namespace":"shop"}`**: the service's labels. `com.docker.stack.image` keeps the image **as written in the file**, which matters for redeploys (below).
- **`[{"Target":"yes6acjb…","Aliases":["api"]}]`**: `shop_api` joins `shop_back` with the **alias** `api`, its name in the file.
- **`{"com.docker.stack.namespace":"shop"}`**: the container labels get the namespace too.

So inside the stack, services find each other by their short names. From a `web` task:

```console runnable
$ n=$(docker service ps shop_web -f desired-state=running --format "{{.Node}}" | head -1); echo "web task on $n"; ssh -n $n 'c=$(docker ps -q --filter label=com.docker.swarm.service.name=shop_web | head -1); for h in api shop_api tasks.api tasks.shop_api web; do echo "$h -> $(docker exec $c nslookup -type=a $h 127.0.0.11 | awk "/^Name:/{getline; print \$2}" | tr "\n" " ")"; done'; docker service inspect -f "{{range .Endpoint.VirtualIPs}}{{.Addr}} {{end}}" shop_api shop_web
web task on node2
api -> 10.0.1.7
shop_api -> 10.0.1.7
tasks.api -> 10.0.1.8
tasks.shop_api -> 10.0.1.8
web -> 10.0.1.2
10.0.1.7/24
10.0.0.5/24 10.0.1.2/24
```

- **`api -> 10.0.1.7`** and **`shop_api -> 10.0.1.7`**: both names resolve to the service's **virtual IP** on `back` (the routing mesh lesson). The alias and the full name are the same service.
- **`tasks.api -> 10.0.1.8`**: the task's own address.
- **`web -> 10.0.1.2`**: `web` itself has a name and a virtual IP on `back` too.
- **`10.0.1.7/24`**: `shop_api`'s virtual IPs: one, on `back`.
- **`10.0.0.5/24 10.0.1.2/24`**: `shop_web` has two, one on `ingress` for its published port and one on `back`.

And a request by the short name:

```console runnable
$ n=$(docker service ps shop_web -f desired-state=running --format "{{.Node}}" | head -1); ssh -n $n 'c=$(docker ps -q --filter label=com.docker.swarm.service.name=shop_web | head -1); docker exec $c wget -qO- http://api | grep -E "^(Hostname|IP: 10|RemoteAddr)"'
Hostname: 72a7fd2ba14d
IP: 10.0.1.8
RemoteAddr: 10.0.1.6:42300
```

- **`Hostname: 72a7fd2ba14d`**: the `api` task's container.
- **`IP: 10.0.1.8`**: its address on `back`, the one `tasks.api` returned.
- **`RemoteAddr: 10.0.1.6:42300`**: the caller as whoami sees it, an address on `back`.

```quiz
id: stack-names
question: In the stack `shop`, how can a `web` task reach the service `api`?
options:
  - text: As `api` or `shop_api`, both resolving to the same virtual IP
    correct: true
  - text: Only as `shop_api`
    why: "Stack services also join their networks with their short name as an alias."
  - text: Only as `api`
    why: "The full service name resolves too."
  - text: Only through the published port on a node
    why: "Services on the same overlay network talk to each other directly."
explain: A stack's services join its networks with their name from the file as an alias, so `api` and `shop_api` both resolve to the service's virtual IP.
```

## The file as the stack sees it

`docker stack config` prints the file after the stack has read it:

```console runnable
$ cd /home/learner/lab/shop && docker stack config -c compose.yaml
version: "3.13"
services:
  api:
    deploy:
      replicas: 1
      placement:
        constraints:
          - node.role == manager
    image: traefik/whoami:v1.11
    networks:
      back: null
  web:
    deploy:
      replicas: 2
      update_config:
        parallelism: 1
        order: start-first
    image: nginx:alpine
    networks:
      back: null
    ports:
      - mode: ingress
        target: 80
        published: 8083
        protocol: tcp
networks:
  back:
    driver: overlay
```

- **`version: "3.13"`**: the file had no `version`. `docker stack` reads the **Compose file format version 3**, the format before the Compose Specification that `docker compose` uses, and assumes its last version, 3.13. Some newer keys are refused (below).
- **`back: null`**: the service's networks as a map; `null` means no options for that network.
- **`ports`** in the long form: `mode: ingress` (the routing mesh), `target`, `published`, `protocol`.
- The keys are sorted.

The docs describe it:

> Outputs the final Compose file, after doing the merges and interpolations of the input Compose files.

With `--skip-interpolation`, it prints the merged file with variables left as they are.

## Redeploying applies the differences

To change a stack, run the same `docker stack deploy` again. Deploy the same file, unchanged, and wait this time:

```console runnable
$ cd /home/learner/lab/shop && b=$(docker stack ps -q -f desired-state=running shop | sort); docker stack deploy --detach=false -c compose.yaml shop | uniq; a=$(docker stack ps -q -f desired-state=running shop | sort); [ "$b" = "$a" ] && echo 'same tasks as before'
Updating service shop_web (id: ymndp8j0lrrl6470ku8410fhv)
Updating service shop_api (id: jkffmnwn2c7xxw7bk1kybh5hh)
overall progress: 0 out of 2 tasks
1/2:
2/2:
overall progress: 2 out of 2 tasks
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service ymndp8j0lrrl6470ku8410fhv converged
overall progress: 0 out of 1 tasks
1/1:
overall progress: 1 out of 1 tasks
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service jkffmnwn2c7xxw7bk1kybh5hh converged
same tasks as before
```

- **`Updating service shop_web (id: ymndp8j0…)`** and **`shop_api`**: every service in the file is sent again, as an update.
- **`overall progress`** and **`verify`**: with `--detach=false`, the CLI follows each service as `docker service update` does.
- **`same tasks as before`**: no task was replaced. The updates changed nothing in the task templates, so the managers had nothing to roll out.

That needs care in the CLI, because the swarm stores images with their digest. For each service that already exists (from the source, docker/cli `cli/command/stack/deploy_composefile.go`):

```go
		if svc, exists := existingServiceMap[name]; exists {
			_, _ = fmt.Fprintf(out, "Updating service %s (id: %s)\n", name, svc.ID)

			updateOpts := client.ServiceUpdateOptions{
				Version:             svc.Version,
				EncodedRegistryAuth: encodedAuth,
			}

			switch resolveImage {
			case resolveImageAlways:
				// image should be updated by the server using QueryRegistry
				updateOpts.QueryRegistry = true
			case resolveImageChanged:
				if image != svc.Spec.Labels[convert.LabelImage] {
					// Query the registry to resolve digest for the updated image
					updateOpts.QueryRegistry = true
				} else {
					// image has not changed; update the serviceSpec with the
					// existing information that was set by QueryRegistry on the
					// previous deploy. Otherwise this will trigger an incorrect
					// service update.
					serviceSpec.TaskTemplate.ContainerSpec.Image = svc.Spec.TaskTemplate.ContainerSpec.Image
				}
			default:
				if image == svc.Spec.Labels[convert.LabelImage] {
					// image has not changed; update the serviceSpec with the
					// existing information that was set by QueryRegistry on the
					// previous deploy. Otherwise this will trigger an incorrect
					// service update.
					serviceSpec.TaskTemplate.ContainerSpec.Image = svc.Spec.TaskTemplate.ContainerSpec.Image
				}
			}

			// Stack deploy does not have a `--force` option. Preserve existing
			// ForceUpdate value so that tasks are not re-deployed if not updated.
			// TODO move this to API client?
			serviceSpec.TaskTemplate.ForceUpdate = svc.Spec.TaskTemplate.ForceUpdate
```

- **`resolveImageAlways`** (the default): the client asks the registry for the tag's digest again. If the tag still points to the same image, the spec comes out the same.
- **`resolveImageChanged`**: asks the registry only if the image **in the file** differs from the label `com.docker.stack.image`. Otherwise it copies the image, digest and all, from the running service.
- **`default`** (`never`): the same copy when the name is unchanged, and no registry at all.
- **`serviceSpec.TaskTemplate.ForceUpdate = svc.Spec.TaskTemplate.ForceUpdate`**: a stack file has no `--force` counter, so the current one is kept. Without that, every deploy would replace every task.

Now change one value: three `web` replicas.

```console runnable
$ cd /home/learner/lab/shop && api=$(docker service ps -q -f desired-state=running shop_api); sed -i 's/replicas: 2/replicas: 3/' compose.yaml && docker stack deploy --detach=false -c compose.yaml shop | uniq; docker stack services shop; [ "$api" = "$(docker service ps -q -f desired-state=running shop_api)" ] && echo 'shop_api task kept'
Updating service shop_web (id: ymndp8j0lrrl6470ku8410fhv)
Updating service shop_api (id: jkffmnwn2c7xxw7bk1kybh5hh)
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 3 out of 3 tasks
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service ymndp8j0lrrl6470ku8410fhv converged
overall progress: 0 out of 1 tasks
1/1:
overall progress: 1 out of 1 tasks
verify: Waiting 5 seconds to verify that tasks are stable...
verify: Waiting 4 seconds to verify that tasks are stable...
verify: Waiting 3 seconds to verify that tasks are stable...
verify: Waiting 2 seconds to verify that tasks are stable...
verify: Waiting 1 seconds to verify that tasks are stable...
verify: Service jkffmnwn2c7xxw7bk1kybh5hh converged
ID             NAME       MODE         REPLICAS   IMAGE                  PORTS
jkffmnwn2c7x   shop_api   replicated   1/1        traefik/whoami:v1.11
ymndp8j0lrrl   shop_web   replicated   3/3        nginx:alpine           *:8083->80/tcp
shop_api task kept
```

- **`sed -i 's/replicas: 2/replicas: 3/'`**: the file now asks for 3.
- **`shop_web … 3/3`**: one more task.
- **`shop_api task kept`**: `api` was sent again, unchanged, and kept its task.

```quiz
id: redeploy-unchanged
question: You run `docker stack deploy -c compose.yaml shop` twice with the same file and the same images in the registry. What happens the second time?
options:
  - text: Each service is updated with an identical spec, and no task is replaced
    correct: true
  - text: Every task is replaced, because every service is updated
    why: "Tasks are only replaced when their task template changes, and it does not."
  - text: The deploy fails because the services already exist
    why: "Deploy creates what is missing and updates what exists."
  - text: Nothing is sent to the swarm
    why: "The CLI prints `Updating service …` for each one: it sends them all."
explain: Deploy always sends every service. The CLI keeps the digest and the force counter stable, so an unchanged file produces unchanged task templates.
```

## Several files, and stdin

Like `docker compose`, a stack can be built from several files, later ones overriding earlier ones:

```console runnable
$ cd /home/learner/lab/shop && cat prod.yaml && docker stack config -c compose.yaml -c prod.yaml | sed -n "/^  web:/,/^networks:/p" | grep -B1 -A4 "deploy:"; cat compose.yaml prod.yaml | docker stack config -c - | grep -c replicas
services:
  web:
    deploy:
      replicas: 3
  web:
    deploy:
      replicas: 3
      update_config:
        parallelism: 1
        order: start-first
yaml: unmarshal errors:
  line 23: mapping key "services" already defined at line 1
0
```

- **`prod.yaml`**: only `web.deploy.replicas: 3`.
- **`-c compose.yaml -c prod.yaml`**: merged, `replicas: 3` and the `update_config` from the first file.
- **`cat compose.yaml prod.yaml | docker stack config -c -`**: `-c -` reads **one** file from stdin. Two files glued together are one YAML document with `services` twice: **`mapping key "services" already defined at line 1`**, and nothing is printed, so `grep -c` counts **`0`**. Use `-c` once per file to merge.

## Removing a service from the file

Delete `api` from the file and deploy:

```console runnable
$ cd /home/learner/lab/shop && sed -i '/^  api:/,/^$/d' compose.yaml && cat compose.yaml && docker stack deploy -q -c compose.yaml shop 2>/dev/null; docker stack services shop --format '{{.Name}}'; docker stack deploy --prune -c compose.yaml shop 2>/dev/null; docker stack services shop --format '{{.Name}}'
services:
  web:
    image: nginx:alpine
    ports:
      - "8083:80"
    networks: [back]
    deploy:
      replicas: 3
      update_config:
        parallelism: 1
        order: start-first
networks:
  back:
    driver: overlay
Updating service shop_web (id: ymndp8j0lrrl6470ku8410fhv)
shop_api
shop_web
Removing service shop_api
Updating service shop_web (id: ymndp8j0lrrl6470ku8410fhv)
shop_web
```

- **`Updating service shop_web`**: only `web` is in the file now.
- **`shop_api`**, **`shop_web`**: `shop_api` still runs. A deploy only creates and updates.
- **`--prune`**: **`Removing service shop_api`**.

```go
	if opts.prune {
		services := map[string]struct{}{}
		for _, svc := range config.Services {
			services[svc.Name] = struct{}{}
		}
		pruneServices(ctx, dockerCli, namespace, services)
	}
```

`--prune` removes the stack's services that are not in the file (`pruneServices`). Networks, secrets and configs no longer used are not pruned; `docker stack rm` removes those.

## Keys a swarm ignores, warns about or refuses

A swarm runs images from registries, on many nodes, starts services in any order and names tasks itself. Some Compose keys mean nothing there:

```console runnable
$ cd /home/learner/lab/shop && cat bad.yaml && docker stack deploy -c bad.yaml bad 2>&1 | grep -v -e "^Since --detach" -e "^In a future release"; docker service ls --filter label=com.docker.stack.namespace=bad --format "{{.Name}} {{.Replicas}}"; docker service inspect -f "{{json .Spec.TaskTemplate.RestartPolicy}}" bad_web; docker service inspect -f "{{.Spec.TaskTemplate.ContainerSpec.Privileged}}" bad_web; docker stack rm bad
services:
  web:
    image: nginx:alpine
    build: .
    restart: on-failure:2
    container_name: web
    expose: ["80"]
    privileged: true
    depends_on: [api]
  api:
    image: traefik/whoami:v1.11
Ignoring unsupported options: build, privileged, restart

Ignoring deprecated options:

container_name: Setting the container name is not supported.

expose: Exposing ports is unnecessary - services on the same network can access each other's containers on any port.

Creating network bad_default
Creating service bad_api
Creating service bad_web
bad_api 1/1
bad_web 0/1
{"Condition":"on-failure","Delay":5000000000,"MaxAttempts":2}

template parsing error: template: :1:7: executing "" at <.Spec.TaskTemplate.ContainerSpec.Privileged>: map has no entry for key "Privileged"
Removing service bad_api
Removing service bad_web
Removing network bad_default
```

- **`Ignoring unsupported options: build, privileged, restart`**: three keys the stack does not use.
- **`Ignoring deprecated options:`**, **`container_name: Setting the container name is not supported.`**, **`expose: Exposing ports is unnecessary…`**: two more, each with a reason.
- **`depends_on`** is not mentioned at all, and ignored just the same: services start in any order.
- **`bad_api 1/1`**, **`bad_web 0/1`**: the stack was deployed anyway; `web` was still starting.

The lists are in the CLI (from the source, docker/cli `cli/compose/types/types.go`):

```go
// UnsupportedProperties not yet supported by this implementation of the compose file
var UnsupportedProperties = []string{
	"build",
	"cgroupns_mode",
	"cgroup_parent",
	"devices",
	"domainname",
	"external_links",
	"ipc",
	"links",
	"mac_address",
	"network_mode",
	"pid",
	"privileged",
	"restart",
	"security_opt",
	"shm_size",
	"userns_mode",
}

// DeprecatedProperties that were removed from the v3 format, but their
// use should not impact the behaviour of the application.
var DeprecatedProperties = map[string]string{
	"container_name": "Setting the container name is not supported.",
	"expose":         "Exposing ports is unnecessary - services on the same network can access each other's containers on any port.",
}

// ForbiddenProperties that are not supported in this implementation of the
// compose file.
var ForbiddenProperties = map[string]string{
	"extends":       "Support for `extends` is not implemented yet.",
	"volume_driver": "Instead of setting the volume driver on the service, define a volume using the top-level `volumes` option and specify the driver there.",
	"volumes_from":  "To share a volume between services, define it using the top-level `volumes` option and reference it from each service that shares it using the service-level `volumes` option.",
	"cpu_quota":     "Set resource limits using deploy.resources",
	"cpu_shares":    "Set resource limits using deploy.resources",
	"cpuset":        "Set resource limits using deploy.resources",
	"mem_limit":     "Set resource limits using deploy.resources",
	"memswap_limit": "Set resource limits using deploy.resources",
}
```

- **`UnsupportedProperties`**: warned about and ignored.
- **`DeprecatedProperties`**: warned about with the reason.
- **`ForbiddenProperties`**: refused, the deploy stops (below).

The warnings are not the whole story. Two of the "ignored" options:

- **`{"Condition":"on-failure","Delay":5000000000,"MaxAttempts":2}`**: `restart: on-failure:2` **was** converted into the service's restart policy, despite the warning. (`Delay` is the swarm's default, 5 seconds, filled in by `docker service inspect`.)
- **`map has no entry for key "Privileged"`**: a swarm service's container spec has **no** privileged field at all. `privileged: true` is dropped, and the task runs unprivileged.

When `deploy.restart_policy` is missing, the converter falls back to the `restart` key (from the source, docker/cli `cli/compose/convert/service.go`):

```go
	if restart == "" {
		return nil, nil
	}

	// Fall back to the legacy service.restart restart-policy.
	policy, err := opts.ParseRestartPolicy(restart)
	if err != nil {
		return nil, err
	}
	if policy.MaximumRetryCount < 0 {
		return nil, errors.New("invalid restart policy: maximum retry count cannot be negative")
	}
	uint64Ptr := func(i int) *uint64 {
		if i <= 0 {
			return nil
		}
		return new(uint64(i))
	}

	switch policy.Name {
	case container.RestartPolicyDisabled, "":
		return nil, nil
	case container.RestartPolicyAlways, container.RestartPolicyUnlessStopped:
		return &swarm.RestartPolicy{
			Condition:   swarm.RestartPolicyConditionAny,
			MaxAttempts: uint64Ptr(policy.MaximumRetryCount),
		}, nil
	case container.RestartPolicyOnFailure:
		return &swarm.RestartPolicy{
			Condition:   swarm.RestartPolicyConditionOnFailure,
			MaxAttempts: uint64Ptr(policy.MaximumRetryCount),
		}, nil
```

- **`always`** and **`unless-stopped`** become the condition **`any`**.
- **`on-failure:2`** becomes **`on-failure`** with **`MaxAttempts: 2`**.
- `deploy.restart_policy`, when present, wins.

The **forbidden** keys stop a deploy:

```console runnable
$ cd /home/learner/lab/shop && docker stack deploy -c mem.yaml memtest; docker stack config -c mem.yaml
compose file contains unsupported options:

mem_limit: Set resource limits using deploy.resources

Configuration contains forbidden properties
```

- **`compose file contains unsupported options:`** and **`mem_limit: Set resource limits using deploy.resources`**: `docker stack deploy` names the key and the replacement.
- **`Configuration contains forbidden properties`**: `docker stack config` prints only the error's short form.

And the schema refuses what version 3 does not know:

```console runnable
$ cd /home/learner/lab/shop && for f in mem cpus spec; do echo "--- $f.yaml"; docker stack config -c $f.yaml; done
--- mem.yaml
Configuration contains forbidden properties
--- cpus.yaml
services.web.deploy.resources.limits.cpus: must be a string
--- spec.yaml
services.web: additional property 'pull_policy' is not allowed
```

- **`mem.yaml`**: the forbidden `mem_limit`, as above.
- **`services.web.deploy.resources.limits.cpus: must be a string`**: `cpus: 0.5` as a number. The version 3 schema wants `"0.5"`; `docker compose` accepts both.
- **`services.web: additional property 'pull_policy' is not allowed`**: `pull_policy` is a Compose Specification key. The file also had a top-level `name: shop`, just as unknown to version 3, but the CLI reports only **one** error, the most specific (deepest) one it finds. Fix it, and the next one appears.

## Variables

Variables in the file work as in [[compose]], `${GREETING:-default}` and all, with one big difference:

```console runnable
$ cd /home/learner/lab/vars && cat compose.yaml .env app.env && docker stack config -c compose.yaml | sed -n "/environment/,/image/p" && GREETING=from-shell docker stack config -c compose.yaml | sed -n "/environment/,/image/p" && docker compose config | sed -n "/environment/,/image/p"
services:
  hello:
    image: busybox
    command: ["sleep", "infinity"]
    environment:
      GREETING: ${GREETING:-default}
    env_file: [app.env]
GREETING=from-dotenv
COLOR=green
    environment:
      COLOR: green
      GREETING: default
    env_file:
      - app.env
    image: busybox
    environment:
      COLOR: green
      GREETING: from-shell
    env_file:
      - app.env
    image: busybox
    environment:
      COLOR: green
      GREETING: from-dotenv
    image: busybox
```

- **`.env`** says `GREETING=from-dotenv`, **`app.env`** says `COLOR=green`.
- **`docker stack config`**: **`GREETING: default`**. The stack did not read `.env`.
- **`GREETING=from-shell docker stack config`**: **`from-shell`**. Only the shell's environment counts.
- **`docker compose config`**: **`from-dotenv`**: Compose reads `.env`.
- **`COLOR: green`** in all three: `env_file` is a different thing, the variables passed into the containers,, and stacks read it.

```go
	// Take the first file version (2 files can't have different version)
	details.Version = schema.Version(details.ConfigFiles[0].Config)
	details.Environment, err = buildEnvironment(os.Environ())
	return details, err
```

- **`buildEnvironment(os.Environ())`**: the environment for `${…}` is the CLI's own environment, and nothing else.

## Images from a registry

The nodes need the image from a registry (the previous lesson). Compose can build and push it for the stack. Start the registry and push:

```console runnable
$ docker service create -d -q --name registry --publish 5000:5000 registry:3 >/dev/null; until wget -qO /dev/null http://127.0.0.1:5000/v2/; do sleep 1; done; cd /home/learner/lab/shop && cat build.yaml web/Dockerfile && docker compose -f build.yaml build --quiet && docker compose -f build.yaml push --quiet && wget -qO- http://127.0.0.1:5000/v2/shop-web/tags/list
wget: can't connect to remote host (127.0.0.1): Connection refused
services:
  web:
    image: 127.0.0.1:5000/shop-web:1
    build: ./web
    ports:
      - "8084:80"
FROM nginx:alpine
RUN echo shop v1 > /usr/share/nginx/html/index.html
 Image 127.0.0.1:5000/shop-web:1 Building
 Image 127.0.0.1:5000/shop-web:1 Built
 127.0.0.1:5000/shop-web:1 Pushing
 127.0.0.1:5000/shop-web:1 Pushed
{"name":"shop-web","tags":["1"]}
```

- **`wget: can't connect to remote host (127.0.0.1): Connection refused`**: the first try of the `until` loop, before the registry was up.
- **`image: 127.0.0.1:5000/shop-web:1`** and **`build: ./web`**: Compose builds `./web` and tags the result with the `image` name.
- **`docker compose -f build.yaml build`**: **`Image 127.0.0.1:5000/shop-web:1 Built`**.
- **`docker compose -f build.yaml push`**: **`Pushed`**, and the registry lists the tag.

Deploy the same file as a stack:

```console runnable
$ cd /home/learner/lab/shop && docker stack deploy --detach=false -q -c build.yaml app; docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' app_web; docker service inspect -f '{{index .Spec.Labels "com.docker.stack.image"}}' app_web; wget -qO- http://node2:8084/
Ignoring unsupported options: build

Creating network app_default
Creating service app_web
127.0.0.1:5000/shop-web:1@sha256:f967356e44591b4b99b0bdafbdd2b75ec0e3db6401ba7af0f0e2af2f73276d27
127.0.0.1:5000/shop-web:1
shop v1
```

- **`Ignoring unsupported options: build`**: the stack uses `image` and skips `build`.
- **`Creating network app_default`**: the file names no network, so the stack makes `app_default`, an overlay network, for its services.
- **`127.0.0.1:5000/shop-web:1@sha256:f967356e…`**: **pinned**. Unlike `docker service update --image` in the previous lesson, `docker stack deploy` resolves and stores the digest.
- **`127.0.0.1:5000/shop-web:1`**: the label keeps the name from the file.
- **`shop v1`**: served on node2.

Now rebuild with different content under the **same** tag, and deploy twice:

```console runnable
$ cd /home/learner/lab/shop && sed -i 's/shop v1/shop v2/' web/Dockerfile && docker compose -f build.yaml build --quiet && docker compose -f build.yaml push --quiet && docker stack deploy --detach=false -q --resolve-image changed -c build.yaml app; wget -qO- http://node2:8084/; docker stack deploy --detach=false -q -c build.yaml app; docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' app_web; wget -qO- http://node2:8084/
 Image 127.0.0.1:5000/shop-web:1 Building
 Image 127.0.0.1:5000/shop-web:1 Built
 127.0.0.1:5000/shop-web:1 Pushing
 127.0.0.1:5000/shop-web:1 Pushed
Ignoring unsupported options: build

Updating service app_web (id: k0b2z0j7qk6ri48some3vcwv4)
shop v1
Ignoring unsupported options: build

Updating service app_web (id: k0b2z0j7qk6ri48some3vcwv4)
127.0.0.1:5000/shop-web:1@sha256:69305b0f504f3cff53630e7e5cb5f0450e8b055c2f4d27aeb21c6bce3548905a
shop v2
```

- **`--resolve-image changed`**: the image name in the file did not change, so the CLI copied the old digest from the service: still **`shop v1`**.
- the default, **`always`**: the CLI asked the registry and got the new digest, **`sha256:69305b0f…`**: **`shop v2`**.

So with the default, a redeploy picks up a tag that moved, and rolls the service out to it (with its update policy). With `changed` or `never`, only a new name in the file does. The docs list the flag with the default `always`:

> Query the registry to resolve image digest and supported platforms (`always`, `changed`, `never`)

## The deploy section, key by key

A stack that uses most of `deploy`, in `~/lab/kit/compose.yaml`:

```yaml
services:
  agent:
    image: busybox
    command: ["sleep", "infinity"]
    labels:
      com.example.role: container-label
    deploy:
      mode: global
      labels:
        com.example.role: service-label
      resources:
        limits:
          cpus: "0.25"
          memory: 32M
          pids: 50
        reservations:
          memory: 16M
      restart_policy:
        condition: on-failure
        delay: 3s
        max_attempts: 3
        window: 30s
  db:
    image: traefik/whoami:v1.11
    deploy:
      endpoint_mode: dnsrr
      replicas: 2
      placement:
        max_replicas_per_node: 1
        preferences:
          - spread: node.labels.zone
      rollback_config:
        parallelism: 0
        order: start-first
  once:
    image: busybox
    command: ["echo", "done"]
    deploy:
      mode: replicated-job
      replicas: 2
  store:
    image: busybox
    command: ["sh", "-c", "hostname > /data/host; sleep infinity"]
    volumes:
      - data:/data
    deploy:
      mode: global

volumes:
  data:
```

```console runnable
$ cd /home/learner/lab/kit && docker stack deploy --detach=false -q -c compose.yaml kit; docker stack services kit
Creating network kit_default
Creating service kit_agent
Creating service kit_db
Creating service kit_once
Creating service kit_store
ID             NAME        MODE             REPLICAS               IMAGE                  PORTS
6tqbp8pn3dht   kit_agent   global           3/3                    busybox:latest
vz1yl9kxznus   kit_db      replicated       2/2 (max 1 per node)   traefik/whoami:v1.11
r8w5z5ruqo1y   kit_once    replicated job   0/2 (2/2 completed)    busybox:latest
pz4g0p3vgwwu   kit_store   global           3/3                    busybox:latest
```

- **`Creating network kit_default`**: no networks in the file, so one default overlay network.
- **`kit_agent global 3/3`**: `mode: global`, one task per node.
- **`kit_db replicated 2/2 (max 1 per node)`**: `max_replicas_per_node: 1` shows in the list.
- **`kit_once replicated job 0/2 (2/2 completed)`**: `mode: replicated-job`; none running, both done.
- **`kit_store global 3/3`**.
- **`busybox:latest`**: the client added the `latest` tag before resolving the digest; the list does not show the digest.

How each key landed in the service, `agent` first:

```console runnable
$ docker service inspect -f '{{json .Spec.Mode}} {{json .Spec.Labels}}' kit_agent; docker service inspect -f '{{json .Spec.TaskTemplate.ContainerSpec.Labels}}' kit_agent; docker service inspect -f '{{json .Spec.TaskTemplate.Resources}}' kit_agent; docker service inspect -f '{{json .Spec.TaskTemplate.RestartPolicy}}' kit_agent
{"Global":{}} {"com.docker.stack.image":"busybox","com.docker.stack.namespace":"kit","com.example.role":"service-label"}
{"com.docker.stack.namespace":"kit","com.example.role":"container-label"}
{"Limits":{"NanoCPUs":250000000,"MemoryBytes":33554432,"Pids":50},"Reservations":{"MemoryBytes":16777216}}
{"Condition":"on-failure","Delay":3000000000,"MaxAttempts":3,"Window":30000000000}
```

- **`{"Global":{}}`**: `mode: global`.
- **`"com.example.role":"service-label"`**: `deploy.labels` are labels on the **service**.
- **`"com.example.role":"container-label"`**: `labels` outside `deploy` are labels on the **containers**. The same key, in two places, with different values.
- **`"NanoCPUs":250000000`**: `cpus: "0.25"`, in billionths of a CPU.
- **`"MemoryBytes":33554432`**: `32M`, 32 × 1024 × 1024 bytes. **`"Pids":50`**: the process limit.
- **`"Reservations":{"MemoryBytes":16777216}`**: 16 MiB that the scheduler must find free on a node before it places a task there ([[swarm-operations]]).
- **`{"Condition":"on-failure","Delay":3000000000,"MaxAttempts":3,"Window":30000000000}`**: `restart_policy`: restart only after a failure, 3 s apart, at most 3 times, counting attempts in a 30 s window.

Then `db` and `once`:

```console runnable
$ docker service inspect -f '{{json .Spec.EndpointSpec}} {{json .Spec.TaskTemplate.Placement}}' kit_db; docker service inspect -f '{{json .Spec.RollbackConfig}}' kit_db; docker service inspect -f '{{json .Spec.Mode}} {{.JobStatus.JobIteration.Index}}' kit_once; docker service ps kit_once --format '{{.Name}} {{.CurrentState}}'
{"Mode":"dnsrr"} {"Preferences":[{"Spread":{"SpreadDescriptor":"node.labels.zone"}}],"MaxReplicas":1,"Platforms":[{"Architecture":"amd64","OS":"linux"},{"Architecture":"arm64","OS":"linux"},{"OS":"linux"}]}
{"Parallelism":0,"FailureAction":"pause","Monitor":5000000000,"MaxFailureRatio":0,"Order":"start-first"}
{"ReplicatedJob":{"MaxConcurrent":2,"TotalCompletions":2}} 0
kit_once.1 Complete 15 seconds ago
kit_once.sh44f5f2yzzlu1c4oifevqig6 Complete 15 seconds ago
```

- **`{"Mode":"dnsrr"}`**: `endpoint_mode: dnsrr`: no virtual IP, the name resolves to the tasks directly (the routing mesh lesson).
- **`"Spread":{"SpreadDescriptor":"node.labels.zone"}`** and **`"MaxReplicas":1`**: the placement.
- **`"Platforms":[{…"amd64"…},{…"arm64"…},{"OS":"linux"}]`**: the platforms of `traefik/whoami:v1.11`, recorded when the stack resolved its digest.
- **`{"Parallelism":0,…,"Order":"start-first"}`**: `rollback_config`, with the defaults filled in for what the file left out.
- **`{"ReplicatedJob":{"MaxConcurrent":2,"TotalCompletions":2}}`**: `mode: replicated-job` with `replicas: 2` sets both numbers to 2: two runs, at most two at once.
- **`0`**: the job's iteration, the number of times it was re-run.
- **`kit_once.1 Complete`** and **`kit_once.sh44f5f2yzzlu1c4oifevqig6 Complete`**: two names of two kinds.

The third platform is `linux/arm/v7`. node1's image store lists the image's platforms:

```console runnable
$ docker image ls --tree traefik/whoami:v1.11
IMAGE                  ID             DISK USAGE   CONTENT SIZE   EXTRA
traefik/whoami:v1.11   200689790a0a       10.7MB         2.81MB   U
├─ linux/amd64         4f90b33ddca9           0B             0B
├─ linux/arm64         c2c89736959e       10.7MB         2.81MB   U
└─ linux/arm/v7        9564f83910c9           0B             0B
```

- **`linux/arm/v7`**: the client drops the architecture of 32-bit ARM images, because nodes report `armv7l` and would never match `arm` (the previous lesson showed the code). So `{"OS":"linux"}` is that entry.
- **`U`** in `EXTRA`: the image is in use by a container. Only `linux/arm64` holds content on this node (`10.7MB`); the others are listed in the image's index but not pulled.

And the task names. A replicated job's tasks take slots from **0** (from the source, swarmkit `manager/orchestrator/jobs/replicated/reconciler.go`):

```go
	// for replicated jobs, each task will get a different slot number, so that
	// when the job has completed, there will be one Completed task in every
	// slot number [0, TotalCompletions-1].
```

and the CLI prints slot 0 as if the task belonged to a global service, with its node's ID (from the source, docker/cli `cli/command/task/print.go`):

```go
		if task.Slot != 0 {
			t[i].Name = fmt.Sprintf("%v.%v", serviceName, task.Slot)
		} else {
			t[i].Name = fmt.Sprintf("%v.%v", serviceName, task.NodeID)
		}
```

So `kit_once.sh44f5f2…` is slot 0, named after the node that ran it.

All the modes come from one function (from the source, docker/cli `cli/compose/convert/service.go`):

```go
func convertDeployMode(mode string, replicas *uint64) (swarm.ServiceMode, error) {
	serviceMode := swarm.ServiceMode{}

	switch mode {
	case "global-job":
		if replicas != nil {
			return serviceMode, errors.New("replicas can only be used with replicated or replicated-job mode")
		}
		serviceMode.GlobalJob = &swarm.GlobalJob{}
	case "global":
		if replicas != nil {
			return serviceMode, errors.New("replicas can only be used with replicated or replicated-job mode")
		}
		serviceMode.Global = &swarm.GlobalService{}
	case "replicated-job":
		serviceMode.ReplicatedJob = &swarm.ReplicatedJob{
			MaxConcurrent:    replicas,
			TotalCompletions: replicas,
		}
	case "replicated", "":
		serviceMode.Replicated = &swarm.ReplicatedService{Replicas: replicas}
	default:
		return serviceMode, fmt.Errorf("unknown mode: %s", mode)
	}
	return serviceMode, nil
}
```

- **`global-job`** and **`global`** refuse `replicas`: "replicas can only be used with replicated or replicated-job mode".
- **`replicated-job`**: `replicas` becomes both `MaxConcurrent` and `TotalCompletions`. There is no key for setting them apart; use `docker service create --mode replicated-job --max-concurrent … --replicas …` for that.
- **`replicated`** or nothing: the usual service.

## Volumes in a stack

`store` mounts the named volume `data`. A `local` volume lives on one node's disk, so each node that runs a task gets its own:

```console runnable
$ docker volume ls --filter label=com.docker.stack.namespace=kit; for n in node2 node3; do ssh -n $n docker volume ls -q --filter label=com.docker.stack.namespace=kit; done; docker volume inspect -f '{{json .Labels}}' kit_data
DRIVER    VOLUME NAME
local     kit_data
kit_data
kit_data
{"com.docker.stack.namespace":"kit"}
```

- **`kit_data`** on node1, node2 and node3: the stack's prefix again, one volume per node, created by each node's Engine when the task started there.
- **`{"com.docker.stack.namespace":"kit"}`**: the label, so the stack's volumes can be found.

## Removing a stack

```console runnable
$ docker stack rm --detach=false kit; for n in node1 node2 node3; do echo "$n: $(ssh -n $n docker volume ls -q --filter label=com.docker.stack.namespace=kit)"; done; for n in node1 node2 node3; do ssh -n $n docker volume rm kit_data; done
Removing service kit_agent
Removing service kit_db
Removing service kit_once
Removing service kit_store
Removing network kit_default
node1: kit_data
node2: kit_data
node3: kit_data
Error response from daemon: remove kit_data: volume is in use - [8f36f6a92ab211f2b9d5ddc76423f9609296697b0f245e312e15cef58994f2a1]
Error response from daemon: remove kit_data: volume is in use - [0bf1c96486b5df6cf20fce63f003c9f0d8d4929308c05edfbffa8cac18ace0e9]
Error response from daemon: remove kit_data: volume is in use - [5c7cbe9501730140c73d93f328736e6e111273eb779cd88f290346ef36b3b6d8]
```

- **`Removing service …`**, **`Removing network kit_default`**: `docker stack rm` removes services, networks, secrets and configs with the stack's label.
- **`kit_data`** on all three nodes: **volumes are never removed** by `docker stack rm`, as `docker compose down` keeps them without `-v`.
- **`volume is in use - [8f36f6a9…]`**: and right after the command, each volume was still in use by a container the node had not removed yet, although `--detach=false` was meant to wait.

The wait looks at the tasks as the managers see them (from the source, docker/cli `cli/command/stack/remove.go`):

```go
func terminalState(state swarm.TaskState) bool {
	return numberedStates[state] > numberedStates[swarm.TaskStateRunning]
}

func waitOnTasks(ctx context.Context, apiClient client.APIClient, namespace string) error {
	terminalStatesReached := 0
	for {
		res, err := getStackTasks(ctx, apiClient, namespace)
		if err != nil {
			return fmt.Errorf("failed to get tasks: %w", err)
		}

		for _, task := range res.Items {
			if terminalState(task.Status.State) {
				terminalStatesReached++
				break
			}
		}

		if terminalStatesReached == len(res.Items) {
			break
		}
	}
	return nil
```

- **`terminalState`**: a task in a state after `running`: shut down, failed, rejected, complete. That is the managers' view; the node removes the container afterwards.
- **`terminalStatesReached++`** then **`break`**: each pass adds **at most one** to the count, and the count is never reset, so the loop ends when the passes that saw a finished task add up to the number of tasks, not when every task is finished.

So after `docker stack rm`, wait for the containers to be gone on each node (`docker ps --filter label=com.docker.stack.namespace=kit`) before removing volumes. Several stacks go in one command:

```console runnable
$ docker stack rm shop app; docker stack ls; docker service rm registry
Removing service shop_web
Removing network shop_back
Removing service app_web
Removing network app_default
NAME      SERVICES
registry
```

- **`docker stack rm shop app`**: both stacks.
- **`NAME SERVICES`** with nothing under it: no stacks left.
- **`registry`**: the registry service, which was never part of a stack.

```command
id: stack-rm
question: Remove the stack `shop` and everything it created, except volumes.
accept: [docker stack rm shop]
pattern: '^docker stack (rm|remove|down) shop$'
placeholder: docker stack …
```

```mistakes
- **Leaving `build` in the file** and expecting the swarm to build. It warns and moves on, and the service fails on every node where the image is not in a registry. Build and push first.
- **Trusting the "ignored" list.** `restart:` is still turned into a restart policy when `deploy.restart_policy` is missing, and `privileged: true` is dropped, so the task runs unprivileged.
- **Relying on `depends_on`** for start order. It is ignored without a word. Make services retry instead.
- **Counting on a `.env` file.** A stack reads variables only from the shell, so they fall back to their defaults or stay empty.
- **Compose Specification keys** in a stack file: `name`, `pull_policy` and the like are refused, `cpus` must be a string, and only one error shows at a time.
- **Deleting a service from the file** and expecting it to stop. Deploy with `--prune`.
- **`cat a.yaml b.yaml | docker stack deploy -c -`** to merge files. Pass `-c` once per file.
- **`--resolve-image changed` or `never` with a reused tag.** The redeploy keeps the old digest. Use new tags, or the default `always`.
- **Removing volumes right after `docker stack rm`.** The containers may still be there; check with `docker ps` on each node first.
```

## Practice

```exercise
id: shop-stack
title: Write the shop stack
prompt: |
  Write a stack file with two services on an overlay network **back**:

  - **web**: `nginx:alpine`, **2 replicas**, port **8083** published to 80, updated **one task at a time**, **start-first**
  - **api**: `traefik/whoami:v1.11`, **1 replica**, placed only on **manager** nodes

  The checker deploys it as the stack **shop** and waits for it.
file: /home/learner/lab/swarm/shop/compose.yaml
lang: yaml
starter: |
  services:
    web:
      image: nginx:alpine
lint:
  - name: Has a deploy section
    match: 'deploy:'
  - name: Does not try to build
    not: 'build:'
setup: |
  @include shared/cluster.sh
checks:
  - name: The stack deploys, with 2 web and 1 api replica running
    run: |
      cd /home/learner/lab/swarm/shop
      # This used --detach=false, which waits for every task to converge. A check gets ONE
      # 30-second exec, so under the load of a full run the deploy alone outran it and the report
      # said only "The check timed out" - and `within:` could not have saved it, because it
      # retries the same 30-second window rather than extending it. So deploy DETACHED and let
      # `within:` poll until the replicas are up. Re-deploying on a retry is a no-op while the
      # file is unchanged, which is the property this lesson demonstrates two tasks earlier.
      docker stack deploy -d -c compose.yaml shop >/dev/null 2>&1
      out=$(docker stack services shop --format '{{.Name}} {{.Replicas}}' | sort | tr '\n' ' ')
      printf '%s\n' "$out"
      # Run 5 reported `shop_api 0/1 shop_web 2/2`, and then shop-scale - which uses this same
      # stack - PASSED. So api's task did start, just not inside the 90 seconds above, and the
      # deploy, the overlay and the placement were all fine. The replica count cannot say what
      # it was waiting on; the task's own state can. api is the only service here pulling
      # traefik/whoami, which the nodes fetch through the mirror, so a first pull is the leading
      # candidate - but it is not fixed here, because pre-pulling it in the setup would destroy
      # the measurement that would confirm it.
      case "$out" in
        *"shop_api 1/1"*) : ;;
        *)
          echo "--- api's task, with its error and state in full:"
          docker service ps shop_api --no-trunc --format '{{.Node}} {{.DesiredState}} {{.CurrentState}} {{.Error}}' 2>&1 | head -4
          echo "--- the nodes it is allowed on (it is pinned to managers):"
          docker node ls --format '{{.Hostname}} {{.Status}} {{.Availability}} {{.ManagerStatus}}' 2>&1
          echo "--- is the image already on this node:"
          docker image inspect traefik/whoami:v1.11 -f 'image present' 2>&1 | tail -1
          ;;
      esac
    expect: shop_api 1/1 shop_web 2/2
    within: 90
  - name: back is an overlay network
    run: docker network inspect -f '{{.Driver}}' shop_back
    expect: overlay
  - name: web updates one at a time, start-first
    run: docker service inspect -f '{{.Spec.UpdateConfig.Parallelism}} {{.Spec.UpdateConfig.Order}}' shop_web
    expect: 1 start-first
  - name: api is placed on managers only
    run: docker service inspect -f '{{join .Spec.TaskTemplate.Placement.Constraints ","}}' shop_api
    match: 'node\.role ?== ?manager'
  - name: node3 serves web on 8083
    run: wget -qO- -T 3 http://node3:8083 | grep -q 'Welcome to nginx' && echo served
    expect: served
solution: |
  @include shared/shop.yaml
```

```task
id: shop-scale
title: Scale by redeploying
goal: |
  Change **web** to **3 replicas** in `~/lab/swarm/shop/compose.yaml`, then apply it by deploying the stack **shop** again.
hints: ["Edit the file with `nano`, then run the same `docker stack deploy` command."]
setup: |
  @include shared/cluster.sh
  mkdir -p /home/learner/lab/swarm/shop
  [ -f /home/learner/lab/swarm/shop/compose.yaml ] || cat > /home/learner/lab/swarm/shop/compose.yaml <<'EOF'
  @include shared/shop.yaml
  EOF
  docker stack ls --format '{{.Name}}' | grep -qx shop || docker stack deploy -c /home/learner/lab/swarm/shop/compose.yaml shop >/dev/null 2>&1
checks:
  - name: The file asks for 3 web replicas
    run: docker stack config -c /home/learner/lab/swarm/shop/compose.yaml | awk '/^  web:/{w=1} /^  [a-z]+:/ && !/^  web:/{w=0} w && /replicas:/{print $2}'
    expect: "3"
  - name: shop_web runs 3 replicas
    run: docker service ls --filter name=shop_web --format '{{.Replicas}}'
    expect: 3/3
    # 90, not 30: the setup deploys this stack DETACHED, so this check waits for the setup's own
    # convergence (two image pulls, three tasks) as well as the scale to 3. The solution used to
    # absorb that wait with --detach=false and ran out of its 300 seconds doing it.
    within: 90
solution: |
  cd /home/learner/lab/swarm/shop
  sed -i 's/replicas: 2/replicas: 3/' compose.yaml
  docker stack deploy -d -c compose.yaml shop
  cd /home/learner/lab
```

```task
id: stack-prune
title: Drop a service from the stack
goal: |
  The stack **shop** runs `web` and `api`. Remove `api` from `~/lab/swarm/shop/compose.yaml` and deploy the stack again so that **shop_api** is removed too, while **shop_web** keeps running.
hints:
  - "Delete the `api:` block from the file."
  - "A plain redeploy leaves services that are no longer in the file. One flag of `docker stack deploy` removes them."
setup: |
  @include shared/cluster.sh
  mkdir -p /home/learner/lab/swarm/shop
  cat > /home/learner/lab/swarm/shop/compose.yaml <<'EOF'
  @include shared/shop.yaml
  EOF
  docker stack deploy --detach=false -c /home/learner/lab/swarm/shop/compose.yaml shop >/dev/null 2>&1
checks:
  - name: The file has no api service
    run: docker stack config -c /home/learner/lab/swarm/shop/compose.yaml | awk '/^  api:/{n++} END{print n+0}'
    expect: "0"
  - name: shop_api is gone
    run: docker service ls -q --filter name=shop_api | wc -l
    expect: "0"
  - name: shop_web still runs 2 replicas
    run: docker service ls --filter name=shop_web --format '{{.Replicas}}'
    expect: 2/2
solution: |
  cd /home/learner/lab/swarm/shop
  sed -i '/^  api:/,/^$/d' compose.yaml
  docker stack deploy --prune -c compose.yaml shop
  cd /home/learner/lab
```

```task
id: stack-vars
title: Variables without .env
goal: |
  `~/lab/swarm/vars/compose.yaml` sets `GREETING: ${GREETING:-default}`, and the `.env` file next to it says `GREETING=from-dotenv`. Deploy it as the stack **hello** so that the service's `GREETING` is **`hi`**.
hints:
  - "A stack never reads `.env`. Where does `docker stack deploy` take its variables from?"
setup: |
  @include shared/cluster.sh
  mkdir -p /home/learner/lab/swarm/vars
  cat > /home/learner/lab/swarm/vars/compose.yaml <<'EOF'
  services:
    hello:
      image: busybox
      command: ["sleep", "infinity"]
      environment:
        GREETING: ${GREETING:-default}
  EOF
  echo GREETING=from-dotenv > /home/learner/lab/swarm/vars/.env
checks:
  - name: hello_hello is set to GREETING=hi
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}' hello_hello | grep '^GREETING='
    expect: GREETING=hi
  - name: The task sees it
    run: |
      n=$(docker service ps -f desired-state=running --format '{{.Node}}' hello_hello | head -1)
      if [ -z "$n" ]; then
        # An empty $n used to vanish from `ssh -n $n '<command>'`, so ssh took the command
        # string as the hostname and said "hostname contains invalid characters" - which
        # tells you nothing about hello_hello. Say what the service is actually doing instead.
        echo "no task of hello_hello is desired-state=running. Every task it has:"
        docker service ps hello_hello --no-trunc --format '{{.Name}} node={{.Node}} desired={{.DesiredState}} current={{.CurrentState}} err={{.Error}}' 2>&1 | head -8
        exit 0
      fi
      ssh -n "$n" 'docker exec $(docker ps -q --filter label=com.docker.swarm.service.name=hello_hello | head -1) printenv GREETING'
    expect: hi
    within: 30
solution: |
  cd /home/learner/lab/swarm/vars
  GREETING=hi docker stack deploy -c compose.yaml hello
  cd /home/learner/lab
```
