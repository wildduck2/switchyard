import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the four ways Compose merges an attribute when files are stacked */
export function ComposeMergeRules({ caption }: { caption?: string }) {
  const rows = [
    { kind: "replaced", keys: "image, command, entrypoint", a: "nginx:1.27", b: "nginx:1.29", r: "nginx:1.29", why: "the second wins" },
    { kind: "merged by key", keys: "environment, labels, deploy", a: "MODE=dev DEBUG=1", b: "MODE=prod", r: "MODE=prod DEBUG=1", why: "keys combined" },
    { kind: "appended", keys: "ports, expose, dns", a: "8080:80", b: "80:80", r: "8080:80, 80:80", why: "both published" },
    { kind: "merged by target", keys: "volumes, secrets, configs", a: "./html:/srv", b: "./dist:/srv", r: "./dist:/srv", why: "./html replaced" },
  ]
  return (
    <Figure
      viewBox="0 0 760 310"
      label="Stacked files merge each attribute by its kind: scalars and commands are replaced, mappings merge by key, sequences are appended, and mounts merge by target"
      caption={caption}
    >
      <Text x={105} y={18} muted size={11}>
        kind
      </Text>
      <Text x={295} y={18} muted size={11} mono>
        compose.yaml
      </Text>
      <Text x={485} y={18} muted size={11} mono>
        compose.prod.yaml
      </Text>
      <Text x={670} y={18} muted size={11}>
        result
      </Text>
      {rows.map((r, i) => {
        const y = 36 + i * 68
        return (
          <g key={r.kind}>
            <Box x={10} y={y} w={190} h={56} tone="muted" label={r.kind} sub={r.keys} />
            <Box x={215} y={y} w={160} h={56} tone="plain" label={r.a} mono />
            <Text x={390} y={y + 28} bold size={16}>
              +
            </Text>
            <Box x={405} y={y} w={160} h={56} tone="accent" label={r.b} mono />
            <Arrow
              points={[
                [567, y + 28],
                [588, y + 28],
              ]}
            />
            <Box x={590} y={y} w={160} h={56} tone="success" label={r.r} sub={r.why} mono />
          </g>
        )
      })}
    </Figure>
  )
}

/** -f merges whole files, include adds an application with its own folder, extends copies one service */
export function ComposeIncludeExtends({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="Three ways to combine Compose files: -f merges whole files with paths from the first file's folder; include adds another application that keeps its own folder and .env; extends copies a single service, with paths from the base file"
      caption={caption}
    >
      <Box x={10} y={10} w={236} h={280} tone="muted" label="-f, -f" align="top" mono />
      <Box x={30} y={46} w={196} h={40} tone="plain" label="compose.yaml" mono />
      <Box x={30} y={94} w={196} h={40} tone="accent" label="compose.prod.yaml" mono />
      <Arrow
        points={[
          [128, 134],
          [128, 160],
        ]}
      />
      <Box x={30} y={160} w={196} h={52} tone="success" label="one model" sub="merged by the four rules" />
      <Text x={128} y={238} muted size={11}>
        paths from the first file's folder
      </Text>
      <Text x={128} y={256} muted size={11}>
        one .env, read from there
      </Text>

      <Box x={262} y={10} w={236} h={280} tone="muted" label="include" align="top" mono />
      <Box x={278} y={46} w={204} h={150} tone="plain" label="shop/compose.yaml" align="top" mono />
      <Text x={294} y={82} anchor="start" mono size={11}>
        include:
      </Text>
      <Box x={290} y={98} w={180} h={82} tone="accent" label="payments/compose.yaml" sub="its own folder and .env" mono dashed />
      <Text x={380} y={238} muted size={11}>
        a whole application joins,
      </Text>
      <Text x={380} y={256} muted size={11}>
        its paths and variables intact
      </Text>

      <Box x={514} y={10} w={236} h={280} tone="muted" label="extends" align="top" mono />
      <Box x={530} y={46} w={204} h={64} tone="plain" label="common/worker.yaml" sub="service worker" mono />
      <Arrow
        points={[
          [632, 110],
          [632, 150],
        ]}
        label="extends"
        labelAt={[676, 130]}
        tone="strong"
      />
      <Box x={530} y={150} w={204} h={52} tone="success" label="mail" sub="worker's keys + its own" mono />
      <Text x={632} y={238} muted size={11}>
        copies one service only
      </Text>
      <Text x={632} y={256} muted size={11}>
        paths from the base file
      </Text>
    </Figure>
  )
}

/** << copies a fragment's top-level keys; a local nested mapping replaces the fragment's whole value */
export function ComposeAnchorMerge({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 240"
      label="A fragment with driver and options is merged with << into a service that sets its own options with only max-size; the result keeps the driver but loses max-file, because the merge is shallow"
      caption={caption}
    >
      <Box x={10} y={20} w={230} h={200} tone="plain" label="x-logging: &logging" align="top" mono />
      <Text x={30} y={72} anchor="start" mono size={12}>
        driver: json-file
      </Text>
      <Text x={30} y={96} anchor="start" mono size={12}>
        options:
      </Text>
      <Text x={50} y={118} anchor="start" mono size={12}>
        max-size: 10m
      </Text>
      <Text x={50} y={140} anchor="start" mono size={12}>
        max-file: "3"
      </Text>
      <Arrow
        points={[
          [240, 120],
          [270, 120],
        ]}
      />

      <Box x={270} y={20} w={230} h={200} tone="accent" label="api: logging:" align="top" mono />
      <Text x={290} y={72} anchor="start" mono size={12}>
        {"<<: *logging"}
      </Text>
      <Text x={290} y={96} anchor="start" mono size={12}>
        options:
      </Text>
      <Text x={310} y={118} anchor="start" mono size={12}>
        max-size: 1m
      </Text>
      <Text x={385} y={176} muted size={11}>
        a local options replaces
      </Text>
      <Text x={385} y={194} muted size={11}>
        the fragment's whole options
      </Text>
      <Arrow
        points={[
          [500, 120],
          [530, 120],
        ]}
        tone="strong"
      />

      <Box x={530} y={20} w={220} h={200} tone="success" label="result" align="top" />
      <Text x={550} y={72} anchor="start" mono size={12}>
        driver: json-file
      </Text>
      <Text x={550} y={96} anchor="start" mono size={12}>
        options:
      </Text>
      <Text x={570} y={118} anchor="start" mono size={12}>
        max-size: 1m
      </Text>
      <Text x={570} y={140} anchor="start" mono size={12} className="fill-destructive line-through">
        max-file: "3"
      </Text>
      <Text x={640} y={186} muted size={11}>
        driver kept, max-file lost
      </Text>
    </Figure>
  )
}

/** a file secret is bind mounted with the host's owner and mode; environment secrets and inline configs are copied in */
export function ComposeSecretDelivery({ caption }: { caption?: string }) {
  const rows = [
    {
      src: "db_password.txt",
      srcSub: "file: owned by root, mode 600",
      dst: "/run/secrets/db_password",
      dstSub: "host owner and mode; uid, mode ignored",
      how: "bind mount",
      tone: "warning" as const,
    },
    {
      src: "API_TOKEN",
      srcSub: "a variable in Compose's shell",
      dst: "/run/secrets/token",
      dstSub: "a copy: uid 1000, mode 0400",
      how: "copied at create",
      tone: "success" as const,
    },
    {
      src: "content: |",
      srcSub: "written in compose.yaml",
      dst: "/etc/nginx/conf.d/default.conf",
      dstSub: "a copy: mode 0444 by default",
      how: "copied at create",
      tone: "success" as const,
    },
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="A secret from a file is bind mounted into the container with the host file's owner and mode. A secret from an environment variable and a config written with content are copied into the container when it is created, with the uid and mode you set"
      caption={caption}
    >
      <Box x={10} y={10} w={250} h={280} tone="muted" label="host" align="top" />
      <Box x={450} y={10} w={300} h={280} tone="muted" label="container" align="top" />
      {rows.map((r, i) => {
        const y = 50 + i * 80
        return (
          <g key={r.dst}>
            <Box x={26} y={y} w={218} h={52} tone="plain" label={r.src} sub={r.srcSub} mono />
            <Arrow
              points={[
                [244, y + 26],
                [466, y + 26],
              ]}
              label={r.how}
              labelAt={[355, y + 12]}
              tone={i === 0 ? "strong" : "success"}
            />
            <Box x={466} y={y} w={268} h={52} tone={r.tone} label={r.dst} sub={r.dstSub} mono />
          </g>
        )
      })}
    </Figure>
  )
}

/** the five watch actions, from the cheapest to the most expensive */
export function ComposeWatchActions({ caption }: { caption?: string }) {
  const rows = [
    { a: "sync", s: "copy the changed file into the running container", t: "success" },
    { a: "sync+exec", s: "copy it, then run exec.command in the container", t: "accent" },
    { a: "restart", s: "restart the container, copying nothing", t: "plain" },
    { a: "sync+restart", s: "copy it, then restart the container", t: "plain" },
    { a: "rebuild", s: "build the image and recreate the container", t: "warning" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 330"
      label="Compose watch actions from cheapest to most expensive: sync copies the file, sync+exec copies it and runs a command, restart restarts the container, sync+restart copies and restarts, rebuild builds the image and recreates the container"
      caption={caption}
    >
      <Text x={20} y={16} anchor="start" bold size={12}>
        cheaper
      </Text>
      <Arrow
        points={[
          [40, 28],
          [40, 300],
        ]}
      />
      <Text x={20} y={316} anchor="start" muted size={12}>
        costlier
      </Text>
      {rows.map((r, i) => (
        <Box key={r.a} x={70} y={28 + i * 58} w={680} h={46} tone={r.t} label={r.a} sub={r.s} mono />
      ))}
    </Figure>
  )
}

/** replicas take free ports from the published range, and the service name resolves to all of them */
export function ComposeReplicas({ caption }: { caption?: string }) {
  const replicas = [
    { n: "t5-api-1", ip: "172.20.0.2", y: 48 },
    { n: "t5-api-2", ip: "172.20.0.3", y: 116 },
    { n: "t5-api-3", ip: "172.20.0.4", y: 184 },
  ]
  // host port to replica, in the order Compose happened to assign them
  const ports: [string, number][] = [
    [":8100", 0],
    [":8101", 2],
    [":8102", 1],
  ]
  return (
    <Figure
      viewBox="0 0 760 290"
      label="Three replicas of api each take one host port from the range 8100 to 8102, in no set order, and a client on the project network that looks up api gets all three addresses"
      caption={caption}
    >
      <Box x={10} y={10} w={170} h={270} tone="plain" label="host ports" align="top" />
      <Box x={230} y={10} w={520} h={270} tone="muted" label="network t5_default" align="top" />
      {ports.map(([p, r], i) => {
        const y = 52 + i * 68
        return (
          <g key={p}>
            <Box x={25} y={y} w={140} h={40} tone="accent" label={p} mono />
            <Arrow
              points={[
                [165, y + 20],
                [250, replicas[r].y + 24],
              ]}
            />
          </g>
        )
      })}
      {replicas.map((r) => (
        <Box key={r.n} x={250} y={r.y} w={220} h={48} tone="success" label={r.n} sub={r.ip} mono />
      ))}
      <Box x={590} y={100} w={150} h={80} tone="accent" label="client" sub="looks up api" />
      {replicas.map((r) => (
        <Arrow
          key={r.n}
          points={[
            [590, 140],
            [470, r.y + 24],
          ]}
          dashed
        />
      ))}
      <Text x={490} y={258} muted size={11}>
        the service name api resolves to every replica
      </Text>
    </Figure>
  )
}

/** an init service finishes first; hooks run inside the service's container after it starts and before it stops */
export function ComposeLifecycle({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 290"
      label="seed runs and exits 0, then web starts; post_start runs inside web right after it starts, alongside its main process; when docker compose stop, down or restart stops web, pre_stop runs first and then the stop signal is sent"
      caption={caption}
    >
      <Text x={20} y={20} anchor="start" muted size={11}>
        time
      </Text>
      <Arrow
        points={[
          [60, 20],
          [750, 20],
        ]}
      />
      <Box x={20} y={44} w={170} h={48} tone="accent" label="seed" sub="runs, exits 0" mono />
      <Arrow
        points={[
          [190, 68],
          [200, 68],
          [200, 144],
          [210, 144],
        ]}
        tone="strong"
      />
      <Box x={210} y={120} w={540} h={48} tone="success" label="web: main process running" />
      <Box x={540} y={44} w={210} h={48} tone="plain" label="docker compose stop" sub="also down and restart" mono />
      <Arrow
        points={[
          [645, 92],
          [645, 120],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [240, 168],
          [240, 204],
        ]}
      />
      <Box x={210} y={204} w={210} h={48} tone="accent" label="post_start" sub="just after start, beside it" mono />
      <Arrow
        points={[
          [645, 168],
          [645, 204],
        ]}
      />
      <Box x={540} y={204} w={210} h={48} tone="warning" label="pre_stop" sub="then the stop signal" mono />
      <Text x={380} y={274} muted size={11}>
        both hooks run inside web's container, like docker compose exec; plain docker stop runs neither
      </Text>
    </Figure>
  )
}

/** pre_start: every container is created, dependencies are met, each step runs in its own container, then the service starts */
export function ComposePreStart({ caption }: { caption?: string }) {
  const rows = [
    { l: "create basic-db-1  ·  create basic-app-1", s: "up creates every container first; a step borrows app-1's mounts", t: "plain" },
    { l: "start basic-db-1  ·  health_status: healthy", s: "app's depends_on conditions are met before any step runs", t: "accent" },
    { l: "create · start · die · destroy thirsty_wescoff", s: "pre_start[0]: its own container, removed because it exited 0", t: "warning" },
    { l: "create · start · die · destroy modest_hopper", s: "pre_start[1]: starts only after [0]; a non-zero exit keeps it and stops here", t: "warning" },
    { l: "start basic-app-1", s: "the service's own container starts last, then its post_start hooks", t: "success" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 310"
      label="up creates db and app, starts db and waits for it to be healthy, runs app's first step in its own container and removes it, runs the second step the same way, and only then starts app's container"
      caption={caption}
    >
      <Text x={20} y={20} anchor="start" bold size={12}>
        first
      </Text>
      <Arrow
        points={[
          [40, 32],
          [40, 280],
        ]}
      />
      <Text x={20} y={298} anchor="start" muted size={12}>
        last
      </Text>
      {rows.map((r, i) => (
        <Box key={r.l} x={70} y={20 + i * 56} w={680} h={44} tone={r.t} label={r.l} sub={r.s} mono />
      ))}
    </Figure>
  )
}

/** which commands run a service's pre_start steps again */
export function ComposePreStartReruns({ caption }: { caption?: string }) {
  const runs = [
    "the first up",
    "up after stop",
    "start after stop",
    "up --force-recreate",
    "up after a change to the service",
    "run: a stopped dependency it starts",
  ]
  const skips = [
    "up while a replica is running",
    "up --scale (one replica running)",
    "up --no-recreate",
    "restart",
    "the Engine's restart policy",
    "create, and run's one-off container",
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The steps run on the first up, up or start after a stop, up with --force-recreate, up after a change, and for a stopped dependency that run starts. They do not run while a replica is running, when scaling up, with --no-recreate, on restart, on the Engine's restart policy, on create, or for run's one-off container."
      caption={caption}
    >
      <Text x={200} y={24} bold size={13}>
        the steps run
      </Text>
      <Text x={560} y={24} bold size={13}>
        the steps do not run
      </Text>
      {runs.map((r, i) => (
        <Box key={r} x={30} y={40 + i * 42} w={340} h={34} tone="success" label={r} mono />
      ))}
      {skips.map((r, i) => (
        <Box key={r} x={390} y={40 + i * 42} w={340} h={34} tone="muted" label={r} mono />
      ))}
      <Text x={380} y={292} muted size={11}>
        the rule: up or start is starting the service, and none of its containers is running
      </Text>
    </Figure>
  )
}

/** where a project's name comes from, strongest first */
export function ComposeProjectName({ caption }: { caption?: string }) {
  const rows = [
    { l: "docker compose -p shop …", s: "on the command line", t: "strong" },
    { l: "COMPOSE_PROJECT_NAME=shop", s: "from the shell, or the project's .env file", t: "accent" },
    { l: "name: shop", s: "at the top of the Compose file", t: "plain" },
    { l: "My.Shop/ → myshop", s: "the file's directory, lowercased and cleaned", t: "muted" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 250"
      label="The project name comes from -p first, then COMPOSE_PROJECT_NAME from the shell or .env, then name: in the file, and finally the directory name, lowercased and stripped of invalid characters"
      caption={caption}
    >
      <Text x={20} y={16} anchor="start" bold size={12}>
        wins
      </Text>
      <Arrow
        points={[
          [40, 28],
          [40, 224],
        ]}
      />
      <Text x={20} y={240} anchor="start" muted size={12}>
        loses
      </Text>
      {rows.map((r, i) => (
        <Box key={r.l} x={70} y={20 + i * 52} w={680} h={44} tone={r.t} label={r.l} sub={r.s} mono />
      ))}
    </Figure>
  )
}

/** Compose Bridge runs the resolved model through a transformation's templates into a Kustomize base and overlay */
export function ComposeBridgeFlow({ caption }: { caption?: string }) {
  const objects = ["Namespace", "Deployments", "Services", "NetworkPolicies", "PVCs, Secrets", "kustomization.yaml"]
  return (
    <Figure
      viewBox="0 0 760 270"
      label="compose.yaml is resolved into the model, which a transformation image renders with its templates into out/base, holding a Namespace, Deployments, Services, NetworkPolicies, claims, Secrets and a kustomization, and out/overlays/desktop, which patches it for Docker Desktop; kubectl apply -k applies the result"
      caption={caption}
    >
      <Box x={10} y={40} w={150} h={64} tone="plain" label="compose.yaml" sub="x- fields too" mono />
      <Arrow
        points={[
          [160, 72],
          [190, 72],
        ]}
      />
      <Box x={190} y={40} w={150} h={64} tone="accent" label="the model" sub="fully resolved" />
      <Arrow
        points={[
          [340, 72],
          [370, 72],
        ]}
      />
      <Box x={370} y={20} w={180} h={104} tone="strong" label="transformation" sub="an image of templates" />
      <Text x={460} y={146} mono size={10}>
        compose-bridge-kubernetes
      </Text>
      <Text x={460} y={164} muted size={11}>
        or -helm, or your own
      </Text>
      <Arrow
        points={[
          [550, 72],
          [580, 72],
        ]}
        tone="strong"
      />
      <Box x={580} y={10} w={170} h={166} tone="success" label="out/base" align="top" mono />
      {objects.map((o, i) => (
        <Text key={o} x={665} y={54 + i * 20} size={11} mono={o.endsWith(".yaml")}>
          {o}
        </Text>
      ))}
      <Box x={580} y={196} w={170} h={52} tone="accent" label="overlays/desktop" sub="patches: LoadBalancer" mono />
      <Arrow
        points={[
          [665, 196],
          [665, 178],
        ]}
      />
      <Arrow
        points={[
          [580, 222],
          [550, 222],
        ]}
      />
      <Box x={190} y={196} w={360} h={52} tone="plain" label="kubectl apply -k out/overlays/desktop" sub="on a cluster, such as Docker Desktop's" mono />
    </Figure>
  )
}

/** docker compose publish turns each file into a layer of one OCI manifest; -f oci:// pulls it into a cache folder and runs it */
export function ComposeOciArtifact({ caption }: { caption?: string }) {
  const files = [
    { l: "compose.yaml", s: "a layer, as written" },
    { l: "compose.prod.yaml", s: "a layer per -f file" },
    { l: "common.yaml", s: "extends: <sha256>.yaml" },
    { l: "app.env", s: "only with --with-env" },
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="docker compose publish pushes one OCI manifest whose layers are the Compose files as written, an extends file under a hashed name, the env file only with --with-env and an image-digests.yaml with --resolve-image-digests; docker compose -f oci:// pulls the manifest by digest into ~/.cache/docker-compose, joins the Compose layers into one compose.yaml and runs it"
      caption={caption}
    >
      {files.map((f, i) => (
        <Box key={f.l} x={10} y={20 + i * 62} w={190} h={50} tone="plain" label={f.l} sub={f.s} mono />
      ))}
      <Text x={240} y={112} muted size={11}>
        publish
      </Text>
      <Arrow
        points={[
          [200, 124],
          [280, 124],
        ]}
      />
      <Box x={280} y={20} w={210} h={70} tone="accent" label="OCI manifest" sub="artifactType …compose.project" />
      <Box x={280} y={104} w={210} h={50} tone="plain" label="layers" sub="file+yaml, envfile" mono />
      <Box x={280} y={168} w={210} h={50} tone="plain" label="image-digests.yaml" sub="--resolve-image-digests" mono />
      <Text x={385} y={244} muted size={11}>
        a tag moves; @sha256 does not
      </Text>
      <Text x={520} y={42} muted size={11}>
        -f oci://
      </Text>
      <Arrow
        points={[
          [490, 55],
          [550, 55],
        ]}
      />
      <Box x={550} y={20} w={200} h={70} tone="strong" label="~/.cache/docker-compose" sub="<digest>/compose.yaml" mono />
      <Arrow
        points={[
          [650, 90],
          [650, 130],
        ]}
      />
      <Box x={550} y={130} w={200} h={60} tone="accent" label="up, config, down" sub="layers joined by ---" />
      <Text x={650} y={220} muted size={11}>
        up and run can ask first:
      </Text>
      <Text x={650} y={238} muted size={11}>
        variables, remote include
      </Text>
    </Figure>
  )
}

/** Compose turns the build sections into one Bake definition and runs buildx bake; the classic builder is only a fallback */
export function ComposeBuildBake({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="Compose writes one Bake target per service with a build section into a JSON Bake definition, which docker compose build --print shows; it runs docker buildx bake --file - with a metadata file and fs.read permissions for each local context; BuildKit builds every target in one session and loads the images into the image store with output type=docker; Compose reads the image digests back from the metadata file. With DOCKER_BUILDKIT=0 or no buildx plugin, the classic builder builds one service at a time instead"
      caption={caption}
    >
      <Box x={10} y={20} w={180} h={60} tone="plain" label="compose.yaml" sub="services with build" mono />
      <Arrow
        points={[
          [190, 50],
          [250, 50],
        ]}
      />
      <Box x={250} y={20} w={220} h={60} tone="accent" label="Bake definition" sub="one target per service" />
      <Text x={360} y={100} muted size={11}>
        build --print shows it
      </Text>
      <Arrow
        points={[
          [470, 50],
          [520, 50],
        ]}
      />
      <Box x={520} y={20} w={230} h={60} tone="strong" label="docker buildx bake --file -" sub="--metadata-file, --allow fs.read" mono />
      <Arrow
        points={[
          [635, 80],
          [635, 130],
        ]}
      />
      <Box x={520} y={130} w={230} h={56} tone="plain" label="BuildKit" sub="all targets in one session" />
      <Arrow
        points={[
          [635, 186],
          [635, 230],
        ]}
      />
      <Box x={520} y={230} w={230} h={56} tone="accent" label="image store" sub="output type=docker" />
      <Arrow
        points={[
          [520, 158],
          [470, 158],
        ]}
      />
      <Box x={250} y={130} w={220} h={56} tone="plain" label="Compose" sub="reads the digests back" />
      <Arrow
        points={[
          [100, 80],
          [100, 230],
        ]}
      />
      <Text x={160} y={160} muted size={11}>
        fallback
      </Text>
      <Box x={10} y={230} w={230} h={56} tone="plain" label="classic builder" sub="DOCKER_BUILDKIT=0 or no buildx" />
    </Figure>
  )
}

/** What up does for a service with image and build, and the three ways to force a build */
export function ComposeBuildImageRules({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="For a service with image and build, up without --build uses the image if it is in the local store; otherwise it pulls it, and runs the pulled image if the pull works; if the pull fails, because the tag is not in the registry or the registry is unreachable, it shows a warning and builds. pull_policy: build builds on every up, up --build builds this time, and docker compose build always builds"
      caption={caption}
    >
      <Box x={10} y={20} w={170} h={56} tone="strong" label="up" sub="image + build" />
      <Arrow
        points={[
          [180, 48],
          [220, 48],
        ]}
      />
      <Box x={220} y={20} w={170} h={56} tone="plain" label="in the local store?" />
      <Text x={410} y={40} muted size={11}>
        yes
      </Text>
      <Arrow
        points={[
          [390, 48],
          [430, 48],
        ]}
      />
      <Box x={430} y={20} w={140} h={56} tone="accent" label="use it" sub="no pull, no build" />
      <Text x={330} y={100} muted size={11}>
        no
      </Text>
      <Arrow
        points={[
          [305, 76],
          [305, 120],
        ]}
      />
      <Box x={220} y={120} w={170} h={56} tone="plain" label="pull" />
      <Text x={410} y={140} muted size={11}>
        found
      </Text>
      <Arrow
        points={[
          [390, 148],
          [430, 148],
        ]}
      />
      <Box x={430} y={120} w={140} h={56} tone="accent" label="run the pulled image" sub="not your Dockerfile" />
      <Text x={360} y={200} muted size={11}>
        not found, unreachable
      </Text>
      <Arrow
        points={[
          [305, 176],
          [305, 220],
        ]}
      />
      <Box x={220} y={220} w={170} h={56} tone="accent" label="build" sub="after a warning" />
      <Box x={600} y={20} w={150} h={56} tone="plain" label="pull_policy: build" sub="builds on every up" mono />
      <Box x={600} y={120} w={150} h={56} tone="plain" label="up --build" sub="builds this time" mono />
      <Box x={600} y={220} w={150} h={56} tone="plain" label="compose build" sub="always builds" mono />
    </Figure>
  )
}

/** a service built FROM another service's image, without and with a service: context */
export function ComposeBuildServiceContext({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="Without a service context, Bake builds a and b at the same time; b's FROM service_a is an image name, looked up in the local store or the registry while a is still building, so the first build fails with not found and later builds use the previous service_a. With additional_contexts service_a: service:a, Compose passes target:a to Bake, b's build contains a's steps in the same session, and building b alone builds a too"
      caption={caption}
    >
      <Text x={185} y={18} bold size={12}>
        FROM service_a only
      </Text>
      <Box x={10} y={34} w={160} h={52} tone="plain" label="target a" sub="builds service_a" />
      <Box x={200} y={34} w={160} h={52} tone="plain" label="target b" sub="FROM service_a" mono />
      <Text x={185} y={110} muted size={11}>
        both start at once
      </Text>
      <Arrow
        points={[
          [280, 86],
          [280, 140],
        ]}
        tone="danger"
      />
      <Box x={200} y={140} w={160} h={52} tone="danger" label="docker.io/library/service_a" sub="looked up by name" mono />
      <Box x={10} y={214} w={350} h={70} tone="warning" label="first build: not found" sub="later builds: the previous service_a, one build late" />
      <Text x={575} y={18} bold size={12}>
        service_a: "service:a"
      </Text>
      <Box x={400} y={34} w={350} h={52} tone="accent" label="Bake target b" sub='contexts: {"service_a": "target:a"}' mono />
      <Arrow
        points={[
          [575, 86],
          [575, 140],
        ]}
        tone="success"
      />
      <Box x={400} y={140} w={350} h={52} tone="success" label="b's build includes a's steps" sub="one session, shared steps run once" />
      <Box x={400} y={214} w={350} h={70} tone="plain" label="build b builds a too" sub="group: [a, b]; images tagged service_a and service_b" />
    </Figure>
  )
}

/** a privileged build step needs both the build's request and the builder's permission */
export function ComposeBuildEntitlements({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="A RUN --security=insecure or RUN --network=host step needs the build to ask for the entitlement, with build.privileged or build.entitlements, which Compose passes to Bake as the target's entitlements plus --allow security.insecure for privileged; and it needs the builder to allow it, with builder.entitlements in the Engine's daemon.json or a docker-container builder created with --allow-insecure-entitlement. Without the request BuildKit says the entitlement is not allowed when it loads the LLB; without the builder's permission it says granting it is not allowed by the build daemon configuration"
      caption={caption}
    >
      <Box x={10} y={20} w={230} h={64} tone="plain" label="Dockerfile" sub="RUN --security=insecure" mono />
      <Box x={265} y={20} w={230} h={64} tone="accent" label="the build asks" sub="privileged: true / entitlements" mono />
      <Box x={520} y={20} w={230} h={64} tone="accent" label="the builder allows" sub="daemon.json builder.entitlements" mono />
      <Arrow
        points={[
          [240, 52],
          [265, 52],
        ]}
      />
      <Arrow
        points={[
          [495, 52],
          [520, 52],
        ]}
      />
      <Text x={372} y={104} anchor="end" muted size={11}>
        Compose: target entitlements
      </Text>
      <Text x={372} y={119} anchor="end" muted size={11}>
        + bake --allow security.insecure
      </Text>
      <Text x={627} y={104} anchor="end" muted size={11}>
        or --allow-insecure-entitlement
      </Text>
      <Text x={627} y={119} anchor="end" muted size={11}>
        on a builder
      </Text>
      <Arrow
        points={[
          [380, 84],
          [380, 140],
        ]}
        tone="danger"
      />
      <Box x={265} y={140} w={230} h={60} tone="danger" label="missing: failed to load LLB" sub="security.insecure is not allowed" mono />
      <Arrow
        points={[
          [635, 84],
          [635, 140],
        ]}
        tone="danger"
      />
      <Box x={520} y={140} w={230} h={60} tone="danger" label="missing: granting entitlement" sub="not allowed by build daemon configuration" mono />
      <Box x={140} y={228} w={480} h={56} tone="success" label="both: the step runs with every capability" sub="CapEff 000001ffffffffff" mono />
    </Figure>
  )
}
