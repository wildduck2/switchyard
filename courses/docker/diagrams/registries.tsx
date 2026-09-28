import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** a 401 names the token server; the token carries the scope; the manifest response carries the limit */
export function HubTokenFlow({ caption }: { caption?: string }) {
  const x = { client: 90, registry: 400, auth: 680 }
  const steps = [
    { from: x.client, to: x.registry, y: 104, label: "GET /v2/library/alpine/manifests/latest" },
    { from: x.registry, to: x.client, y: 136, label: "401  WWW-Authenticate: Bearer realm=…", back: true },
    { from: x.client, to: x.auth, y: 188, label: "GET /token?service=registry.docker.io&scope=repository:library/alpine:pull" },
    { from: x.auth, to: x.client, y: 220, label: '200  {"token": "eyJ…", "expires_in": 300}', back: true },
    { from: x.client, to: x.registry, y: 272, label: "HEAD …/manifests/latest  + the Bearer token" },
    { from: x.registry, to: x.client, y: 304, label: "200  ratelimit-remaining: 92;w=3600", back: true },
  ]
  return (
    <Figure
      viewBox="0 0 760 370"
      label="The token flow: a request without a token gets 401 with a WWW-Authenticate header naming the token server, auth.docker.io. The client asks it for a token for the scope repository:library/alpine:pull and gets one valid for 300 seconds, then repeats the request with the token. The response to a HEAD of the manifest carries the ratelimit-limit and ratelimit-remaining headers"
      caption={caption}
    >
      <Box x={10} y={10} w={160} h={50} tone="plain" label="client" sub="curl, dockerd" />
      <Box x={300} y={10} w={200} h={50} tone="accent" label="registry-1.docker.io" sub="the registry" mono />
      <Box x={600} y={10} w={150} h={50} tone="success" label="auth.docker.io" sub="the token server" mono />
      {Object.values(x).map((lx) => (
        <line key={lx} x1={lx} y1={62} x2={lx} y2={330} className="stroke-border" strokeDasharray="4 4" />
      ))}
      {steps.map((s) => (
        <Arrow
          key={s.y}
          points={[
            [s.from + (s.to > s.from ? 2 : -2), s.y],
            [s.to + (s.to > s.from ? -2 : 2), s.y],
          ]}
          label={s.label}
          labelAt={[(s.from + s.to) / 2, s.y - 14]}
          tone={s.back ? undefined : "strong"}
          dashed={s.back}
        />
      ))}
      <Text x={380} y={354} muted>
        A HEAD is not counted as a pull; a GET of the same manifest is.
      </Text>
    </Figure>
  )
}

/** names are small link files; content is stored once, by digest */
export function RegistryStorageLayout({ caption }: { caption?: string }) {
  const links = [
    { y: 50, l: "_manifests/tags/1/current/link", s: "sha256:2604…: the tag" },
    { y: 100, l: "_manifests/revisions/…/2604…/link", s: "a manifest this repository serves" },
    { y: 150, l: "_layers/sha256/33be…/link", s: "a blob this repository serves" },
    { y: 200, l: "_layers/sha256/a998…/link", s: "a blob this repository serves" },
  ]
  const blobs = [
    { y: 60, l: "26/2604…/data", s: "the manifest, 1 KB", tone: "accent" },
    { y: 160, l: "33/33be…/data", s: "the config, 627 B", tone: "plain" },
    { y: 260, l: "a9/a998…/data", s: "the layer, 4 MB", tone: "success" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 380"
      label="The registry's storage: under repositories/team/api, the tag 1 is a link file holding the manifest's digest, and _manifests/revisions and _layers hold link files for the manifests and blobs the repository may serve. The content is under blobs/sha256, stored once by digest: the manifest, the config and the layer. The repository team/worker has its own link to the same layer blob, which is not stored twice"
      caption={caption}
    >
      <Box x={10} y={10} w={370} h={250} tone="muted" label="repositories/team/api" mono align="top" />
      {links.map((r) => (
        <Box key={r.y} x={24} y={r.y} w={342} h={40} tone="plain" label={r.l} sub={r.s} mono />
      ))}
      <Box x={10} y={280} w={370} h={90} tone="muted" label="repositories/team/worker" mono align="top" />
      <Box x={24} y={320} w={342} h={40} tone="plain" label="_layers/sha256/a998…/link" sub="the same layer, linked" mono />
      <Box x={460} y={10} w={290} h={360} tone="muted" label="blobs/sha256" mono align="top" />
      {blobs.map((b) => (
        <Box key={b.y} x={476} y={b.y} w={258} h={60} tone={b.tone} label={b.l} sub={b.s} mono />
      ))}
      <Arrow
        points={[
          [368, 70],
          [474, 70],
        ]}
      />
      <Arrow
        points={[
          [368, 170],
          [420, 170],
          [420, 190],
          [474, 190],
        ]}
      />
      <Arrow
        points={[
          [368, 220],
          [404, 220],
          [404, 280],
          [474, 280],
        ]}
      />
      <Arrow
        points={[
          [368, 340],
          [436, 340],
          [436, 300],
          [474, 300],
        ]}
        dashed
      />
    </Figure>
  )
}

/** the CA signs the registry's certificate; node2 trusts the CA for that registry, then logs in */
export function RegistryTlsAuth({ caption }: { caption?: string }) {
  const node2 = ["certs.d/node1:5443/ca.crt", "config.json: node1:5443", "push node1:5443/team/base:1"]
  const node1 = ["registry.crt: DNS:node1", "registry.key", "auth/htpasswd: bcrypt"]
  return (
    <Figure
      viewBox="0 0 760 350"
      label="The lab CA signs the registry's certificate, registry.crt, which names node1, and a copy of the CA's certificate goes to node2 in /etc/docker/certs.d/node1:5443/ca.crt. When node2's daemon pushes, it first checks that the registry's certificate is signed by that CA and names node1, then sends the user and password that docker login stored in config.json; the registry checks them against the bcrypt hashes in its htpasswd file, and answers 401 or accepts the push"
      caption={caption}
    >
      <Box x={280} y={10} w={200} h={56} tone="strong" label="lab CA" sub="ca.crt; ca.key stays private" />
      <Arrow
        points={[
          [480, 38],
          [625, 38],
          [625, 116],
        ]}
        label="signs registry.crt"
        labelAt={[552, 24]}
      />
      <Arrow
        points={[
          [280, 38],
          [135, 38],
          [135, 116],
        ]}
        label="a copy of ca.crt"
        labelAt={[208, 24]}
        dashed
      />
      <Box x={10} y={118} w={250} h={124} tone="accent" label="dockerd on node2" align="top" />
      {node2.map((l, i) => (
        <Text key={l} x={26} y={160 + i * 24} anchor="start" mono size={11.5}>
          {l}
        </Text>
      ))}
      <Box x={500} y={118} w={250} h={124} tone="success" label="secure on node1:5443" align="top" />
      {node1.map((l, i) => (
        <Text key={l} x={516} y={160 + i * 24} anchor="start" mono size={11.5}>
          {l}
        </Text>
      ))}
      <Arrow
        points={[
          [262, 156],
          [498, 156],
        ]}
        label="1  TLS: verified by ca.crt"
        labelAt={[380, 142]}
        tone="strong"
      />
      <Arrow
        points={[
          [262, 196],
          [498, 196],
        ]}
        label="2  Authorization: Basic ci:…"
        labelAt={[380, 182]}
        tone="strong"
      />
      <Arrow
        points={[
          [498, 230],
          [262, 230],
        ]}
        label="401, or the push goes through"
        labelAt={[380, 216]}
        dashed
      />
      <Text x={380} y={290} muted>
        No CA in certs.d: x509: certificate signed by unknown authority
      </Text>
      <Text x={380} y={312} muted>
        No login: no basic auth credentials · a wrong password: 401 Unauthorized
      </Text>
    </Figure>
  )
}

/** each missing blob is uploaded or mounted, then the manifest is stored under its tag */
export function RegistryPushSequence({ caption }: { caption?: string }) {
  const steps = [
    { req: "HEAD /v2/team/api/blobs/sha256:a998…", res: "404: not here yet" },
    { req: "POST /v2/team/api/blobs/uploads/", res: "202  Location: …/uploads/<id>?_state=…" },
    { req: "PUT <Location>&digest=sha256:a998…  + the bytes", res: "201 Created" },
    { req: "POST …/blobs/uploads/?mount=sha256:33be…&from=team/base", res: "201: mounted, nothing uploaded" },
    { req: "PUT /v2/team/api/manifests/1  + the manifest", res: "201  Docker-Content-Digest: sha256:2604…" },
  ]
  return (
    <Figure
      viewBox="0 0 760 400"
      label="A push as requests: a HEAD asks whether the registry has a blob, and gets 404. A POST starts an upload and returns its URL in Location; a PUT of the bytes to that URL, with the digest they must have, returns 201. A blob that another repository has is mounted with a POST naming mount and from, and returns 201 without an upload. Last, a PUT of the manifest under the tag returns 201 with the manifest's digest"
      caption={caption}
    >
      <Box x={10} y={10} w={200} h={50} tone="plain" label="client" sub="docker push, curl" />
      <Box x={550} y={10} w={200} h={50} tone="accent" label="registry" sub="localhost:5000" mono />
      <line x1={110} y1={62} x2={110} y2={390} className="stroke-border" strokeDasharray="4 4" />
      <line x1={650} y1={62} x2={650} y2={390} className="stroke-border" strokeDasharray="4 4" />
      {steps.map((s, i) => {
        const y = 100 + i * 62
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
                [648, y + 28],
                [112, y + 28],
              ]}
              label={s.res}
              labelAt={[380, y + 14]}
              dashed
            />
          </g>
        )
      })}
    </Figure>
  )
}

/** marking starts at tags; what no tag reaches is swept, untagged manifests only with --delete-untagged */
export function RegistryMarkAndSweep({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 410"
      label="Garbage collection: the tag team/app:1 reaches its index, the index reaches its image manifest and attestation manifest, and those reach alpine's layer and the app's layer, so all are marked and kept. The tag dev-1 and its index were deleted through the API. The index's image and attestation manifests are left untagged, and still reach the 8 MB dev layer; they and the layer are swept only with --delete-untagged"
      caption={caption}
    >
      <Text x={85} y={22} muted>
        tags
      </Text>
      <Text x={335} y={22} muted>
        manifests
      </Text>
      <Text x={630} y={22} muted>
        blobs
      </Text>
      <Box x={10} y={44} w={150} h={44} tone="success" label="team/app:1" mono />
      <Box x={10} y={226} w={150} h={44} tone="danger" dashed label="team/app:dev-1" sub="deleted" mono />
      <Box x={210} y={44} w={250} h={44} tone="success" label="index" sub="reached from a tag" />
      <Box x={234} y={98} w={226} h={36} tone="success" label="image manifest" />
      <Box x={234} y={142} w={226} h={36} tone="success" label="attestation manifest" />
      <Box x={210} y={226} w={250} h={44} tone="danger" dashed label="index" sub="deleted with its tag" />
      <Box x={234} y={280} w={226} h={36} tone="warning" label="image manifest" sub="untagged" />
      <Box x={234} y={324} w={226} h={36} tone="warning" label="attestation manifest" sub="untagged" />
      <Box x={510} y={70} w={240} h={44} tone="success" label="alpine's layer" sub="shared" />
      <Box x={510} y={130} w={240} h={44} tone="success" label="the app's layer" />
      <Box x={510} y={280} w={240} h={44} tone="warning" label="the 8 MB dev layer" />
      <Arrow
        points={[
          [162, 66],
          [208, 66],
        ]}
      />
      <Arrow
        points={[
          [162, 248],
          [208, 248],
        ]}
        dashed
      />
      <Arrow
        points={[
          [462, 116],
          [484, 116],
          [484, 92],
          [508, 92],
        ]}
      />
      <Arrow
        points={[
          [462, 124],
          [490, 124],
          [490, 152],
          [508, 152],
        ]}
      />
      <Arrow
        points={[
          [462, 298],
          [484, 298],
          [484, 302],
          [508, 302],
        ]}
        dashed
      />
      <Text x={380} y={388} muted>
        Green is marked and kept. Amber is swept only with --delete-untagged.
      </Text>
    </Figure>
  )
}

/** referrers name their subject; the API or a fallback tag lists them */
export function ReferrersGraph({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 350"
      label="Two artifacts, an SBOM and a scan report, each have a subject field with the digest of the image lab/app:1, sha256:2604…. To find them from the image, a client either calls the referrers API, GET /v2/lab/app/referrers/ followed by the digest, which returns an index of them on registries that implement OCI Distribution 1.1, or reads the tag sha256-2604… in the same repository, an index of referrers that clients keep up to date, on registries such as registry:3 that have no such API"
      caption={caption}
    >
      <Box x={10} y={50} w={260} h={70} tone="accent" label="lab/app:1" sub="image manifest sha256:2604…" />
      <Box x={490} y={10} w={260} h={60} tone="success" label="SBOM" sub="artifactType: application/spdx+json" />
      <Box x={490} y={100} w={260} h={60} tone="success" label="scan report" sub="artifactType: …vnd.lab.scan.v1" />
      <Arrow
        points={[
          [488, 40],
          [380, 40],
          [380, 72],
          [272, 72],
        ]}
        label="subject"
        labelAt={[434, 26]}
      />
      <Arrow
        points={[
          [488, 130],
          [380, 130],
          [380, 98],
          [272, 98],
        ]}
        label="subject"
        labelAt={[434, 116]}
      />
      <Arrow
        points={[
          [140, 122],
          [140, 208],
        ]}
        label="who refers to me?"
        labelAt={[210, 166]}
        dashed
      />
      <Box x={10} y={210} w={360} h={124} tone="plain" label="the referrers API" align="top" />
      <Text x={26} y={252} anchor="start" mono size={11.5}>
        GET /v2/lab/app/referrers/sha256:2604…
      </Text>
      <Text x={26} y={276} anchor="start" size={12}>
        an index of the referrers, kept by the registry
      </Text>
      <Text x={26} y={300} anchor="start" muted size={12}>
        registries with OCI Distribution 1.1
      </Text>
      <Box x={390} y={210} w={360} h={124} tone="muted" dashed label="the fallback tag" align="top" />
      <Text x={406} y={252} anchor="start" mono size={11.5}>
        lab/app:sha256-2604…
      </Text>
      <Text x={406} y={276} anchor="start" size={12}>
        an index of the referrers, kept by clients
      </Text>
      <Text x={406} y={300} anchor="start" muted size={12}>
        registry:3, and registries without the API
      </Text>
    </Figure>
  )
}

/** the daemon pulls through the cache; the cache fetches each image from upstream once */
export function PullThroughCache({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 330"
      label="A pull-through cache: node2's daemon lists http://node1:5100 in registry-mirrors, so it asks the cache hubcache on node1 for Docker Hub images. On a miss, the cache fetches the image from Docker Hub once, and keeps it in its volume for seven days by default; later pulls are served from the volume. Names of other registries, such as ghcr.io, go to their registry directly, and pushes to the cache are refused"
      caption={caption}
    >
      <Box x={290} y={10} w={180} h={50} tone="muted" label="hubcache volume" sub="/var/lib/registry" />
      <Arrow
        points={[
          [380, 62],
          [380, 116],
        ]}
      />
      <Box x={10} y={118} w={210} h={92} tone="accent" label="dockerd on node2" sub="a mirror: http://node1:5100" />
      <Box x={275} y={118} w={210} h={92} tone="success" label="hubcache on node1" sub="REGISTRY_PROXY_REMOTEURL" />
      <Box x={540} y={118} w={210} h={92} tone="plain" label="upstream" sub="registry-1.docker.io" />
      <Arrow
        points={[
          [222, 146],
          [273, 146],
        ]}
        label="pull"
        labelAt={[248, 132]}
        tone="strong"
      />
      <Arrow
        points={[
          [273, 184],
          [222, 184],
        ]}
        dashed
      />
      <Arrow
        points={[
          [487, 146],
          [538, 146],
        ]}
        label="a miss"
        labelAt={[512, 132]}
        tone="strong"
      />
      <Arrow
        points={[
          [538, 184],
          [487, 184],
        ]}
        dashed
      />
      <Text x={380} y={248} muted>
        Kept for 168 hours by default, then fetched again on the next pull.
      </Text>
      <Text x={380} y={272} muted>
        Only Docker Hub names use registry-mirrors: ghcr.io/… goes to ghcr.io.
      </Text>
      <Text x={380} y={296} muted>
        Pushes and deletes to the cache are refused.
      </Text>
    </Figure>
  )
}

/** registry to layout to archive, across the gap, and back */
export function AirGapTransfer({ caption }: { caption?: string }) {
  const side = (x: number, top: string, tone: "success" | "accent") => [
    <Box key={`${x}r`} x={x} y={40} w={250} h={50} tone={tone} label={top} sub="a registry" mono />,
    <Box key={`${x}l`} x={x} y={140} w={250} h={50} tone="plain" label="OCI layout" sub="oci-layout · index.json · blobs/" />,
    <Box key={`${x}t`} x={x} y={240} w={250} h={50} tone="muted" label="bundle.tar" mono />,
  ]
  return (
    <Figure
      viewBox="0 0 760 340"
      label="An air-gapped transfer: on the connected side, skopeo copies the image from the registry into an OCI layout directory, which tar packs into bundle.tar. The archive crosses the gap on a disk, with scp or through a data diode. On the isolated side, tar unpacks it, and skopeo copies the image from the layout into the internal registry. The image keeps its digest from end to end"
      caption={caption}
    >
      <Text x={135} y={24} muted>
        connected
      </Text>
      <Text x={625} y={24} muted>
        isolated
      </Text>
      {side(10, "registry.corp", "success")}
      {side(500, "registry.isolated", "accent")}
      <Arrow
        points={[
          [135, 92],
          [135, 138],
        ]}
        label="skopeo copy"
        labelAt={[196, 115]}
      />
      <Arrow
        points={[
          [135, 192],
          [135, 238],
        ]}
        label="tar -cf"
        labelAt={[180, 215]}
      />
      <Arrow
        points={[
          [262, 265],
          [498, 265],
        ]}
        label="a disk, scp, a data diode"
        labelAt={[380, 251]}
        tone="strong"
      />
      <Arrow
        points={[
          [625, 238],
          [625, 192],
        ]}
        label="tar -xf"
        labelAt={[670, 215]}
      />
      <Arrow
        points={[
          [625, 138],
          [625, 92],
        ]}
        label="skopeo copy"
        labelAt={[686, 115]}
      />
      <Text x={380} y={322} muted>
        The digest is the same on both registries.
      </Text>
    </Figure>
  )
}
