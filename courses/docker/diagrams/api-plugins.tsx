import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** config.json names the helper; the helper keeps the secret; the client sends it to the registry */
export function CredentialHelpers({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 350"
      label="config.json maps the registry localhost:5000 to the helper file. For a pull, push or login, the docker CLI runs docker-credential-file get with the server's name, and the helper returns the user and secret from its store, such as the keychain or pass. The client sends them to the registry in an Authorization header. config.json keeps only an empty entry for the registry; without a helper, it keeps the base64 of user:password"
      caption={caption}
    >
      <Box x={10} y={16} w={240} h={70} tone="plain" label="~/.docker/config.json" sub={'"localhost:5000": "file"'} mono />
      <Box x={300} y={16} w={410} h={70} tone="danger" dashed label="without a helper" sub={'"auth": the base64 of user:password, in config.json'} />
      <Arrow
        points={[
          [120, 88],
          [120, 148],
        ]}
        label="which helper?"
        labelAt={[120, 118]}
      />
      <Box x={10} y={150} w={220} h={70} tone="accent" label="docker CLI" sub="login · pull · push" />
      <Arrow
        points={[
          [232, 172],
          [328, 172],
        ]}
        label="get: server"
        labelAt={[280, 158]}
      />
      <Arrow
        points={[
          [328, 200],
          [232, 200],
        ]}
        label="user, secret"
        labelAt={[280, 214]}
      />
      <Box x={330} y={150} w={240} h={70} tone="plain" label="docker-credential-file" sub="store · get · erase · list" mono />
      <Arrow
        points={[
          [572, 185],
          [618, 185],
        ]}
      />
      <Box x={620} y={150} w={130} h={70} tone="muted" label="secret store" sub="keychain, pass…" />
      <Arrow
        points={[
          [100, 222],
          [100, 300],
          [328, 300],
        ]}
        label="Authorization header"
        labelAt={[214, 288]}
      />
      <Box x={330} y={268} w={240} h={64} tone="success" label="localhost:5000" sub="the registry" mono />
      <Text x={590} y={290} anchor="start" muted size={11}>
        config.json keeps only
      </Text>
      <Text x={590} y={308} anchor="start" muted size={11} mono>
        {'"localhost:5000": {}'}
      </Text>
    </Figure>
  )
}

/** the first setting found picks the engine */
export function ContextResolution({ caption }: { caption?: string }) {
  const rows = [
    { l: "--context · -H", s: "on the command line", ex: "docker --context node2 ps", exs: "this one command" },
    { l: "DOCKER_HOST", s: "an address", ex: "DOCKER_HOST=ssh://root@node2", exs: "every command in this shell" },
    { l: "DOCKER_CONTEXT", s: "a context's name", ex: "DOCKER_CONTEXT=node2", exs: "every command in this shell" },
    { l: "currentContext", s: "in ~/.docker/config.json", ex: "docker context use node2", exs: "every shell of this user" },
    { l: "the local socket", s: "when nothing is set", ex: "unix:///var/run/docker.sock", exs: "the default context" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 330"
      label="Which engine a command talks to: a --context or -H flag on the command line first, then the DOCKER_HOST variable, then DOCKER_CONTEXT, then currentContext in config.json, set by docker context use, and when nothing is set, the local socket"
      caption={caption}
    >
      {rows.map((r, i) => {
        const y = 10 + i * 66
        const last = i === rows.length - 1
        return (
          <g key={r.l}>
            <Box x={10} y={y} w={260} h={46} tone={last ? "success" : i === 0 ? "accent" : "plain"} label={r.l} sub={r.s} mono />
            <Arrow
              points={[
                [272, y + 23],
                [328, y + 23],
              ]}
              label={last ? undefined : "set"}
              labelAt={[300, y + 11]}
            />
            <Box x={330} y={y} w={380} h={46} tone={last ? "success" : "muted"} label={r.ex} sub={r.exs} mono />
            {!last && (
              <Arrow
                points={[
                  [140, y + 48],
                  [140, y + 64],
                ]}
                label="not set"
                labelAt={[186, y + 56]}
              />
            )}
          </g>
        )
      })}
    </Figure>
  )
}

/** one CA signs both sides; each side checks the other's certificate against it */
export function MutualTls({ caption }: { caption?: string }) {
  const client = ["ca.pem: trusts the CA", "cert.pem + key.pem", "docker --tlsverify"]
  const daemon = ["ca.pem: trusts the CA", "server-cert.pem + key", "SAN: DNS:node2, port 2376"]
  return (
    <Figure
      viewBox="0 0 760 340"
      label="Mutual TLS: one CA signs the client's certificate and the daemon's certificate, and its key stays on neither node. The client on node1 checks that the daemon's certificate is signed by the CA and names node2; the daemon on node2 checks that the client's certificate is signed by the CA"
      caption={caption}
    >
      <Box x={250} y={10} w={260} h={60} tone="strong" label="CA" sub="ca.pem; ca-key.pem stays offline" />
      <Arrow
        points={[
          [300, 72],
          [300, 118],
          [135, 118],
          [135, 146],
        ]}
        label="signs cert.pem"
        labelAt={[217, 106]}
      />
      <Arrow
        points={[
          [460, 72],
          [460, 118],
          [625, 118],
          [625, 146],
        ]}
        label="signs server-cert.pem"
        labelAt={[543, 106]}
      />
      <Box x={10} y={148} w={250} h={116} tone="accent" label="client on node1" align="top" />
      {client.map((l, i) => (
        <Text key={l} x={26} y={188 + i * 22} anchor="start" mono size={11.5}>
          {l}
        </Text>
      ))}
      <Box x={500} y={148} w={250} h={116} tone="success" label="dockerd on node2" align="top" />
      {daemon.map((l, i) => (
        <Text key={l} x={516} y={188 + i * 22} anchor="start" mono size={11.5}>
          {l}
        </Text>
      ))}
      <Arrow
        points={[
          [262, 190],
          [498, 190],
        ]}
        label="checks server-cert.pem"
        labelAt={[380, 176]}
      />
      <Arrow
        points={[
          [498, 236],
          [262, 236],
        ]}
        label="checks cert.pem"
        labelAt={[380, 222]}
      />
      <Text x={380} y={296} muted>
        Each side accepts only certificates the CA signed; the client also checks
      </Text>
      <Text x={380} y={316} muted>
        that node2, the name it dialed, is in the daemon's certificate.
      </Text>
    </Figure>
  )
}

/** docker run, request by request */
export function ApiContainerLifecycle({ caption }: { caption?: string }) {
  const steps = [
    { req: "POST /containers/create?name=greeter", res: '201  {"Id": "9300…", "Warnings": []}' },
    { req: "POST /containers/greeter/start", res: "204, no body" },
    { req: "POST /containers/greeter/wait", res: '200  {"StatusCode": 0}, once it exits' },
    { req: "GET /containers/greeter/logs?stdout=1&stderr=1", res: "200  frames of stdout and stderr" },
    { req: "DELETE /containers/greeter", res: "204, no body" },
  ]
  return (
    <Figure
      viewBox="0 0 760 390"
      label="docker run as API requests: POST /containers/create returns 201 with the new ID; POST start returns 204; POST wait answers when the container exits, with its status code; GET logs returns stdout and stderr in frames; DELETE removes the container and returns 204"
      caption={caption}
    >
      <Box x={10} y={10} w={200} h={50} tone="plain" label="client" sub="curl, the CLI, an SDK" />
      <Box x={550} y={10} w={200} h={50} tone="accent" label="dockerd" sub="/var/run/docker.sock" />
      <line x1={110} y1={62} x2={110} y2={386} className="stroke-border" strokeDasharray="4 4" />
      <line x1={650} y1={62} x2={650} y2={386} className="stroke-border" strokeDasharray="4 4" />
      {steps.map((s, i) => {
        const y = 94 + i * 64
        return (
          <g key={s.req}>
            <Arrow
              points={[
                [112, y],
                [648, y],
              ]}
              label={s.req}
              labelAt={[380, y - 14]}
              tone="strong"
            />
            <Arrow
              points={[
                [648, y + 30],
                [112, y + 30],
              ]}
              label={s.res}
              labelAt={[380, y + 16]}
              dashed
            />
          </g>
        )
      })}
    </Figure>
  )
}

/** an 8-byte header, then the payload; frames follow one another on one connection */
export function LogStreamFrame({ caption }: { caption?: string }) {
  const header = ["01", "00", "00", "00", "00", "00", "00", "06"]
  const payload = ["h", "e", "l", "l", "o", "\\n"]
  const legend = [
    { tone: "accent", t: "byte 0: the stream, 1 for stdout, 2 for stderr" },
    { tone: "muted", t: "bytes 1 to 3: zero" },
    { tone: "warning", t: "bytes 4 to 7: the payload's length, big-endian: 0x00000006 is 6" },
    { tone: "success", t: "then that many bytes of output" },
  ] as const
  const frames = [
    { x: 10, w: 118, tone: "warning", l: "header", s: "stderr, 5" },
    { x: 132, w: 92, tone: "success", l: "oops\\n" },
    { x: 228, w: 118, tone: "warning", l: "header", s: "stdout, 6" },
    { x: 350, w: 100, tone: "success", l: "hello\\n" },
    { x: 454, w: 118, tone: "warning", l: "header", s: "…", dashed: true },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 300"
      label="A log frame: byte 0 is the stream, 1 for stdout or 2 for stderr, bytes 1 to 3 are zero, bytes 4 to 7 are the payload's length as a big-endian number, here 6, and then come 6 bytes of output, hello and a newline. On one connection, frames follow one another: a stderr frame of 5 bytes, oops, then a stdout frame of 6, hello"
      caption={caption}
    >
      {header.map((b, i) => (
        <g key={`h${i}`}>
          <Text x={33 + i * 46} y={22} muted mono size={11}>
            {i}
          </Text>
          <Box x={10 + i * 46} y={34} w={42} h={42} tone={i === 0 ? "accent" : i < 4 ? "muted" : "warning"} label={b} mono />
        </g>
      ))}
      {payload.map((c, i) => (
        <g key={`p${i}`}>
          <Text x={412 + i * 44} y={22} muted mono size={11}>
            {8 + i}
          </Text>
          <Box x={392 + i * 44} y={34} w={40} h={42} tone="success" label={c} mono />
        </g>
      ))}
      {legend.map((l, i) => (
        <g key={l.t}>
          <Box x={10} y={100 + i * 24} w={18} h={14} r={3} tone={l.tone} />
          <Text x={38} y={107 + i * 24} anchor="start" size={12}>
            {l.t}
          </Text>
        </g>
      ))}
      <Text x={10} y={214} anchor="start" muted size={11.5}>
        one connection, frame after frame:
      </Text>
      {frames.map((f) => (
        <Box key={f.x} x={f.x} y={230} w={f.w} h={46} tone={f.tone} label={f.l} sub={"s" in f ? f.s : undefined} dashed={"dashed" in f} mono />
      ))}
      <Text x={590} y={253} anchor="start" muted size={12}>
        read 8, then the length
      </Text>
    </Figure>
  )
}

/** find the plugin, ask for its metadata, run it with the whole command line */
export function CliPluginDispatch({ caption }: { caption?: string }) {
  const dirs = [
    { n: "1", d: "cliPluginsExtraDirs from config.json" },
    { n: "2", d: "~/.docker/cli-plugins (the config folder's)" },
    { n: "3", d: "/usr/local/lib/docker/cli-plugins" },
    { n: "", d: "/usr/local/libexec/…, /usr/lib/…, /usr/libexec/…" },
  ]
  return (
    <Figure
      viewBox="0 0 760 380"
      label="docker --context node2 hello world: hello is not a built-in, so the CLI looks for docker-hello in the cliPluginsExtraDirs directories, then ~/.docker/cli-plugins, then the system plugin directories, and takes the first file it finds; if that one is invalid, the command fails. It runs docker-hello docker-cli-plugin-metadata and reads the JSON it prints, then runs docker-hello --context node2 hello world, with docker's own options first, for the plugin to apply"
      caption={caption}
    >
      <Box x={10} y={10} w={700} h={44} tone="strong" label="docker --context node2 hello world" mono />
      <Arrow
        points={[
          [130, 56],
          [130, 84],
        ]}
      />
      <Box x={10} y={86} w={240} h={64} tone="accent" label="docker CLI" sub="hello is not a built-in" />
      <Arrow
        points={[
          [252, 118],
          [328, 118],
        ]}
        label="find"
        labelAt={[290, 106]}
      />
      <Box x={330} y={86} w={420} h={118} tone="plain" label="search, the first file found wins" align="top" />
      {dirs.map((d, i) => (
        <g key={d.d}>
          <Text x={346} y={126 + i * 20} anchor="start" mono size={11.5} muted>
            {d.n}
          </Text>
          <Text x={366} y={126 + i * 20} anchor="start" mono size={11.5} muted={i > 0}>
            {d.d}
          </Text>
        </g>
      ))}
      <Arrow
        points={[
          [170, 152],
          [170, 254],
          [328, 254],
        ]}
        label="1 ask for metadata"
        labelAt={[249, 242]}
      />
      <Box
        x={330}
        y={222}
        w={420}
        h={64}
        tone="plain"
        label="docker-hello docker-cli-plugin-metadata"
        sub={'{"SchemaVersion": "0.1.0", "Vendor": "Switchyard", …}'}
        mono
      />
      <Arrow
        points={[
          [90, 152],
          [90, 336],
          [328, 336],
        ]}
        label="2 run it"
        labelAt={[209, 324]}
      />
      <Box
        x={330}
        y={304}
        w={420}
        h={64}
        tone="success"
        label="docker-hello --context node2 hello world"
        sub="docker's options come first; the plugin applies them"
        mono
      />
    </Figure>
  )
}

/** the daemon calls the plugin, the plugin mounts, the mount reaches the container */
export function ManagedPluginAnatomy({ caption }: { caption?: string }) {
  const lines = ["host network, /dev/fuse", "CAP_SYS_ADMIN", "/root/.ssh from the host"]
  return (
    <Figure
      viewBox="0 0 760 340"
      label="On node1, dockerd runs the sshfs plugin as a container with the privileges it was granted: host networking, /dev/fuse, CAP_SYS_ADMIN and the host's /root/.ssh. To start a container with -v shared:/data, dockerd calls VolumeDriver.Mount on the plugin's socket; the plugin mounts root@node2:/root/lab/share over SSH at a path under /mnt/volumes, which is shared with the host, and dockerd bind-mounts it into the container at /data"
      caption={caption}
    >
      <rect x={10} y={10} width={570} height={320} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={295} y={30} bold size={14}>
        node1
      </Text>
      <Box x={30} y={50} w={180} h={64} tone="accent" label="dockerd" sub="volume shared: sshfs" />
      <Arrow
        points={[
          [212, 82],
          [368, 82],
        ]}
        label="VolumeDriver.Mount"
      />
      <Text x={290} y={98} muted mono size={11}>
        sshfs.sock
      </Text>
      <Box x={370} y={50} w={190} h={112} tone="warning" label="plugin: sshfs" align="top" />
      {lines.map((l, i) => (
        <Text key={l} x={386} y={90 + i * 20} anchor="start" size={11.5}>
          {l}
        </Text>
      ))}
      <Arrow
        points={[
          [465, 164],
          [465, 194],
        ]}
        label="sshfs"
        labelAt={[496, 178]}
      />
      <Box x={370} y={196} w={190} h={60} tone="success" label="/mnt/volumes/…" sub="the sshfs mount" mono />
      <Arrow
        points={[
          [368, 226],
          [212, 226],
        ]}
        label="at /data"
      />
      <Arrow
        points={[
          [120, 116],
          [120, 194],
        ]}
        label="starts"
        labelAt={[150, 155]}
      />
      <Box x={30} y={196} w={180} h={60} tone="plain" label="container" sub="-v shared:/data" />
      <Arrow
        points={[
          [562, 226],
          [598, 226],
        ]}
        label="ssh"
        labelAt={[580, 212]}
      />
      <Box x={600} y={196} w={150} h={60} tone="plain" label="node2" sub="/root/lab/share" />
      <Text x={295} y={296} muted size={12}>
        a container the daemon manages, with the privileges you granted
      </Text>
    </Figure>
  )
}

/** docker run --use-api-socket: the socket bind mount, the copied config.json and DOCKER_CONFIG */
export function ApiSocketInjection({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="docker run --use-api-socket reads credentials from DOCKER_AUTH_CONFIG, or else from config.json and its helpers. It bind-mounts /var/run/docker.sock, copies a config.json with the resolved credentials to /run/secrets/docker after creating the container, and sets DOCKER_CONFIG only when there are credentials. The file lives in the container's writable layer."
      caption={caption}
    >
      <Box x={10} y={16} w={230} h={56} tone="plain" label="DOCKER_AUTH_CONFIG" sub="used first, when it holds auths" mono />
      <Box x={10} y={96} w={230} h={56} tone="plain" label="config.json and helpers" sub="otherwise: every login, resolved" />
      <Arrow
        points={[
          [242, 44],
          [288, 70],
        ]}
      />
      <Arrow
        points={[
          [242, 124],
          [288, 100],
        ]}
      />
      <Box x={290} y={50} w={200} h={70} tone="accent" label="docker CLI" sub="--use-api-socket" mono />
      <Arrow
        points={[
          [492, 70],
          [538, 44],
        ]}
      />
      <Arrow
        points={[
          [492, 85],
          [538, 118],
        ]}
      />
      <Arrow
        points={[
          [492, 100],
          [538, 192],
        ]}
      />
      <Box x={540} y={16} w={210} h={56} tone="success" label="/var/run/docker.sock" sub="bind mount at create" mono />
      <Box x={540} y={90} w={210} h={56} tone="warning" label="/run/secrets/docker" sub="config.json, 0600 root, after create" mono />
      <Box x={540} y={164} w={210} h={56} tone="plain" label="DOCKER_CONFIG" sub="only with credentials" mono />
      <Box
        x={10}
        y={236}
        w={740}
        h={52}
        tone="danger"
        dashed
        label="the file is in the container's writable layer"
        sub="docker diff, docker cp and docker commit see it; removing the container removes it"
      />
    </Figure>
  )
}
