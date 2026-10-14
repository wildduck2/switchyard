import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one compose.yaml becomes a project: a network, containers and volumes, all named after the project */
export function ComposeModel({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 280" label="docker compose up turns compose.yaml into a project with its own network, containers and volumes" caption={caption}>
      <Box x={10} y={40} w={200} h={200} tone="plain" label="compose.yaml" align="top" mono />
      <Text x={30} y={92} anchor="start" mono size={11}>
        name: shop
      </Text>
      <Text x={30} y={112} anchor="start" mono size={11}>
        services:
      </Text>
      <Text x={46} y={132} anchor="start" mono size={11}>
        web: ...
      </Text>
      <Text x={46} y={152} anchor="start" mono size={11}>
        db: ...
      </Text>
      <Text x={30} y={172} anchor="start" mono size={11}>
        volumes:
      </Text>
      <Text x={46} y={192} anchor="start" mono size={11}>
        db-data:
      </Text>
      <Arrow
        points={[
          [210, 140],
          [280, 140],
        ]}
        label="up"
        labelAt={[245, 126]}
        tone="strong"
      />

      <Box x={280} y={10} w={470} h={260} tone="muted" label="project shop" align="top" />
      <Box x={300} y={50} w={430} h={130} tone="accent" label="network shop_default" sub="service names resolve here: web, db" align="top" />
      <Box x={320} y={104} w={180} h={56} tone="plain" label="shop-web-1" sub="service web" mono />
      <Box x={530} y={104} w={180} h={56} tone="plain" label="shop-db-1" sub="service db" mono />
      <Arrow
        points={[
          [620, 160],
          [620, 206],
        ]}
      />
      <Box x={530} y={206} w={180} h={48} tone="success" label="shop_db-data" sub="named volume" mono />
      <Text x={410} y={222} muted size={11}>
        every object carries
      </Text>
      <Text x={410} y={240} muted size={11}>
        com.docker.compose.* labels
      </Text>
    </Figure>
  )
}

/** where a container's environment comes from in Compose, strongest first */
export function ComposeEnv({ caption }: { caption?: string }) {
  // biome-ignore lint/suspicious/noTemplateCurlyInString: Compose's own ${VAR} syntax, shown as text
  const VAR = "${VAR}"
  const rows = [
    { l: "docker compose run -e KEY=value", s: "one-off runs only; a bare -e KEY is filled from the shell or .env", t: "strong" },
    { l: "environment:", s: `literal or ${VAR}; a bare KEY that nothing fills removes the image's value`, t: "accent" },
    { l: "env_file:", s: "later files win; a bare KEY line that nothing fills is dropped", t: "plain" },
    { l: "ENV in the image", s: "the Dockerfile's defaults, kept unless something above sets them", t: "muted" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 300"
      label={`Compose environment precedence: run -e, then environment, then env_file, then the image's ENV; ${VAR} is filled before, from the shell, then --env-file or .env`}
      caption={caption}
    >
      <Text x={20} y={20} anchor="start" bold size={12}>
        wins
      </Text>
      <Arrow
        points={[
          [40, 32],
          [40, 226],
        ]}
      />
      <Text x={20} y={242} anchor="start" muted size={12}>
        loses
      </Text>
      {rows.map((r, i) => (
        <Box key={r.l} x={70} y={20 + i * 54} w={680} h={44} tone={r.t} label={r.l} sub={r.s} mono />
      ))}
      <Box
        x={70}
        y={246}
        w={680}
        h={44}
        tone="success"
        label={`before all of this: ${VAR} in the file`}
        sub="filled from the shell, then --env-file files or .env, then the :- default"
        mono
      />
    </Figure>
  )
}

/** where Compose's own settings come from: flags, then the shell, then .env, then defaults */
export function ComposeOptionSources({ caption }: { caption?: string }) {
  const rows = [
    { l: "-f  -p  --env-file  --progress  --ansi  --parallel", s: "flags on the command line always win", t: "strong" },
    { l: "COMPOSE_FILE=…  COMPOSE_PROJECT_NAME=…  (shell)", s: "used when the flag is not given", t: "accent" },
    {
      l: ".env: current folder, then project folder",
      s: "COMPOSE_* keys copied in when unset; too late for PROGRESS, ENV_FILES, STATUS_STDOUT",
      t: "plain",
    },
    { l: "defaults", s: "first compose.yaml from the project folder up; the folder's name", t: "muted" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 250"
      label="Compose settings: command-line flags win, then COMPOSE_ variables in the shell, then COMPOSE_ keys in .env files, then the defaults"
      caption={caption}
    >
      <Text x={20} y={20} anchor="start" bold size={12}>
        wins
      </Text>
      <Arrow
        points={[
          [40, 32],
          [40, 222],
        ]}
      />
      <Text x={20} y={240} anchor="start" muted size={12}>
        loses
      </Text>
      {rows.map((r, i) => (
        <Box key={r.l} x={70} y={20 + i * 54} w={680} h={44} tone={r.t} label={r.l} sub={r.s} mono />
      ))}
    </Figure>
  )
}

/** what up does when db's config hash changes: web (restart: true) is stopped, db replaced, both started */
export function ComposeRecreate({ caption }: { caption?: string }) {
  const rows = [
    { l: "kill rec-web-1  ·  die rec-web-1", s: "web depends on db with restart: true, so it is stopped first", t: "warning" },
    { l: "create d310d14beb1e_rec-db-1", s: "the new db, under a temporary name; it is given the old anonymous volume", t: "accent" },
    { l: "kill  ·  die  ·  destroy rec-db-1", s: "the old db container is stopped and removed", t: "danger" },
    { l: "rename rec-db-1  ·  start rec-db-1", s: "the new container takes the service's name and starts", t: "success" },
    { l: "start rec-web-1", s: "web comes back; side (plain depends_on) was never stopped", t: "strong" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 310"
      label="When db's configuration changes, up stops web, creates the new db under a temporary name, removes the old db, renames the new one, then starts db and web"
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

/** depends_on conditions: db must be healthy, migrate must finish, then app starts */
export function StartupOrder({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 250"
      label="Compose creates db, migrate and app first, then starts db, starts migrate when db is healthy, and starts app when migrate has exited with code 0"
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" muted size={11}>
        time
      </Text>
      <Arrow
        points={[
          [60, 20],
          [750, 20],
        ]}
      />
      <Box x={20} y={40} w={190} h={48} tone="muted" label="create all three" sub="db, migrate, app: created" />
      <Box x={220} y={40} w={190} h={48} tone="warning" label="db starts" sub="checks fail: starting" />
      <Box x={420} y={40} w={330} h={48} tone="success" label="db healthy" sub="a check passes: service_healthy is met" />
      <Arrow
        points={[
          [430, 88],
          [430, 116],
        ]}
      />
      <Box x={430} y={116} w={180} h={48} tone="accent" label="migrate starts" sub="then exits with code 0" />
      <Arrow
        points={[
          [610, 164],
          [610, 192],
        ]}
      />
      <Box x={570} y={192} w={180} h={48} tone="strong" label="app starts" sub="db healthy, migrate done" />
      <Text x={20} y={140} anchor="start" muted size={11}>
        conditions are checked before each start,
      </Text>
      <Text x={20} y={158} anchor="start" muted size={11}>
        not before each create
      </Text>
      <Text x={20} y={200} anchor="start" muted size={11}>
        without conditions, all three
      </Text>
      <Text x={20} y={218} anchor="start" muted size={11}>
        would start at once
      </Text>
    </Figure>
  )
}

/** compose.yaml plus compose.override.yaml, merged into one configuration */
export function ComposeMerge({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 260"
      label="Compose merges compose.yaml and compose.override.yaml: single values are replaced, lists such as ports are combined"
      caption={caption}
    >
      <Box x={10} y={20} w={220} h={100} tone="plain" label="compose.yaml" sub="image, ports 8112:80, STAGE=base" mono />
      <Box x={10} y={140} w={220} h={100} tone="accent" label="compose.override.yaml" sub="STAGE=override, DEBUG=1" mono />
      <Arrow
        points={[
          [230, 70],
          [300, 120],
        ]}
      />
      <Arrow
        points={[
          [230, 190],
          [300, 140],
        ]}
      />
      <Box x={300} y={80} w={200} h={100} tone="strong" label="docker compose up" sub="loads both, in that order" />
      <Arrow
        points={[
          [500, 130],
          [540, 130],
        ]}
      />
      <Box x={540} y={40} w={210} h={180} tone="success" label="effective config" align="top" />
      <Text x={645} y={96} mono size={11}>
        image: nginx:alpine
      </Text>
      <Text x={645} y={120} mono size={11}>
        ports: 8112:80
      </Text>
      <Text x={645} y={144} mono size={11}>
        STAGE: override
      </Text>
      <Text x={645} y={168} mono size={11}>
        DEBUG: 1
      </Text>
      <Text x={645} y={200} muted size={11}>
        check with docker compose config
      </Text>
    </Figure>
  )
}
