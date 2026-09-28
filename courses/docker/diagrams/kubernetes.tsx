import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** what each part of a Compose file becomes in Kubernetes */
export function K8sConceptsMap({ caption }: { caption?: string }) {
  const rows = [
    { c: "project shop", cs: "name: shop", k: "Namespace shop", ks: "every object below lives in it" },
    { c: "service web", cs: 'ports: ["8080:80"]', k: "Deployment web + Service web", ks: "type NodePort or LoadBalancer" },
    { c: "service api", cs: "reached by name", k: "Deployment api + Service api", ks: "ClusterIP, DNS name api" },
    { c: "service db", cs: "healthcheck:", k: "StatefulSet db + probes", ks: "readiness, liveness, startup" },
    { c: "volume data", cs: "named volume", k: "PersistentVolumeClaim", ks: "bound to a PersistentVolume" },
    { c: "secret db-password", cs: "file: ./db-password.txt", k: "Secret db", ks: "mounted as a file" },
  ]
  return (
    <Figure
      viewBox="0 0 850 420"
      label="Two columns. On the left, the parts of a Compose file; on the right, the Kubernetes objects each becomes. The project shop becomes a Namespace that holds everything else. The service web with a published port becomes a Deployment and a Service of type NodePort or LoadBalancer. The service api, reached by name, becomes a Deployment and a ClusterIP Service whose DNS name is api. The service db with a health check becomes a StatefulSet with readiness, liveness and startup probes. The named volume data becomes a PersistentVolumeClaim bound to a PersistentVolume. The secret db-password becomes a Secret mounted as a file"
      caption={caption}
    >
      <Text x={150} y={24} bold size={13}>
        compose.yaml
      </Text>
      <Text x={635} y={24} bold size={13}>
        Kubernetes objects
      </Text>
      {rows.map((r, i) => (
        <g key={r.c}>
          <Box x={20} y={40 + i * 62} w={260} h={50} tone="muted" label={r.c} sub={r.cs} mono />
          <Arrow
            points={[
              [282, 65 + i * 62],
              [436, 65 + i * 62],
            ]}
          />
          <Box x={440} y={40 + i * 62} w={390} h={50} tone={i === 0 ? "accent" : "plain"} label={r.k} sub={r.ks} />
        </g>
      ))}
    </Figure>
  )
}

/** what the kubelet does with each imagePullPolicy when a container starts */
export function PullPolicy({ caption }: { caption?: string }) {
  const cols = [
    {
      x: 20,
      l: "Never",
      s: "set by hand only",
      a: { l: "uses the node's copy", s: "ErrImageNeverPull if none" },
      b: { l: "images loaded by hand", s: "kind load, preloaded nodes", t: "muted" as const },
    },
    {
      x: 305,
      l: "IfNotPresent",
      s: "default: other tags, digests",
      a: { l: "on the node?", s: "yes: start; no: pull" },
      b: { l: "no registry needed", s: "once the node has the image", t: "success" as const },
    },
    {
      x: 590,
      l: "Always",
      s: "default: :latest or no tag",
      a: { l: "asks the registry", s: "what the tag points to now" },
      b: { l: "pulls only a new digest", s: "fails if the registry is down", t: "warning" as const },
    },
  ]
  return (
    <Figure
      viewBox="0 0 850 330"
      label="A container starts and the kubelet looks at its imagePullPolicy. Never, which is only ever set by hand, uses the node's copy and fails with ErrImageNeverPull if there is none; it suits images loaded by hand. IfNotPresent, the default for tags other than latest and for digests, starts from the node's copy and pulls only when the node does not have the image, so no registry is needed once it does. Always, the default for latest or no tag, asks the registry what the tag points to now and pulls only when that digest is new, but it fails when the registry cannot be reached"
      caption={caption}
    >
      <Box x={325} y={10} w={200} h={44} tone="strong" label="a container starts" />
      {cols.map((c) => (
        <g key={c.l}>
          <Arrow
            points={[
              [425, 56],
              [425, 70],
              [c.x + 120, 70],
              [c.x + 120, 90],
            ]}
          />
          <Box x={c.x} y={92} w={240} h={56} tone="accent" label={c.l} sub={c.s} mono />
          <Arrow
            points={[
              [c.x + 120, 150],
              [c.x + 120, 178],
            ]}
          />
          <Box x={c.x} y={180} w={240} h={56} label={c.a.l} sub={c.a.s} />
          <Arrow
            points={[
              [c.x + 120, 238],
              [c.x + 120, 262],
            ]}
          />
          <Box x={c.x} y={264} w={240} h={56} tone={c.b.t} label={c.b.l} sub={c.b.s} />
        </g>
      ))}
    </Figure>
  )
}

/** a kind cluster: each Kubernetes node is a container of the Docker Engine */
export function KindNode({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 850 350"
      label="A Docker Engine runs a container named dev-control-plane from the image kindest/node. Inside it run systemd, containerd and the kubelet; the kubelet starts the control plane as Pods, the API server on port 6443, etcd, the scheduler and the controller manager, and then your Pods. kubectl on the host reaches the API server through a port that kind publishes on 127.0.0.1 and writes into the context kind-dev. kind load docker-image copies an image from the Engine into the node's containerd. extraPortMappings publish a host port such as 8080 to a NodePort such as 30080, and a NodePort Service forwards it to the Pods"
      caption={caption}
    >
      <rect x={4} y={30} width={842} height={312} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={20} y={22} anchor="start" muted size={11}>
        Docker Engine
      </Text>
      <Box x={20} y={50} w={180} h={56} label="kubectl" sub="context kind-dev" mono />
      <Box x={20} y={150} w={180} h={56} label="docker images" sub="web:dev" mono />
      <Box x={20} y={262} w={180} h={56} label="localhost:8080" sub="extraPortMappings" mono />
      <rect x={250} y={46} width={586} height={284} rx={10} className="fill-[color-mix(in_oklab,var(--info)_6%,var(--card))] stroke-border" />
      <Text x={543} y={66} bold size={12}>
        container dev-control-plane · kindest/node:v1.37.0
      </Text>
      <Box x={266} y={80} w={170} h={44} tone="muted" label="systemd" />
      <Box x={458} y={80} w={170} h={44} tone="muted" label="containerd" />
      <Box x={650} y={80} w={170} h={44} tone="muted" label="kubelet" />
      <Box x={266} y={150} w={362} h={56} tone="accent" label="control plane Pods" sub="kube-apiserver :6443, etcd, scheduler, controller-manager" />
      <Box x={650} y={150} w={170} h={56} tone="success" label="your Pods" />
      <Box x={266} y={262} w={554} h={56} label="NodePort 30080 → Service → Pods" mono />
      <Arrow
        points={[
          [202, 78],
          [230, 78],
          [230, 170],
          [264, 170],
        ]}
        label="127.0.0.1:port"
        labelAt={[160, 132]}
        mono
      />
      <Arrow
        points={[
          [202, 190],
          [240, 190],
          [240, 136],
          [543, 136],
          [543, 126],
        ]}
        dashed
        label="kind load docker-image"
        labelAt={[390, 232]}
        mono
      />
      <Arrow
        points={[
          [202, 290],
          [264, 290],
        ]}
      />
    </Figure>
  )
}

/** the three probes: startup gates the others, readiness gates traffic, liveness restarts */
export function Probes({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 850 250"
      label="A container starts and its startupProbe runs until it passes, while the other probes wait; if it fails failureThreshold times in a row, the container is restarted. Then two probes run for the rest of the container's life, each every periodSeconds. When the readinessProbe fails, the Pod is taken out of its Services' endpoints and gets no traffic, and nothing is restarted; when it passes again, the Pod is put back. When the livenessProbe fails failureThreshold times in a row, the kubelet restarts the container"
      caption={caption}
    >
      <Box x={10} y={96} w={130} h={56} tone="muted" label="container starts" />
      <Arrow
        points={[
          [142, 124],
          [168, 124],
        ]}
      />
      <Box x={170} y={96} w={190} h={56} tone="accent" label="startupProbe" sub="the others wait for it" mono />
      <Arrow
        points={[
          [362, 110],
          [380, 110],
          [380, 58],
          [398, 58],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [362, 138],
          [380, 138],
          [380, 192],
          [398, 192],
        ]}
        tone="success"
      />
      <Box x={400} y={30} w={200} h={56} label="readinessProbe" sub="every periodSeconds" mono />
      <Box x={400} y={164} w={200} h={56} label="livenessProbe" sub="every periodSeconds" mono />
      <Arrow
        points={[
          [602, 58],
          [636, 58],
        ]}
        tone="danger"
        label="fails"
        labelAt={[619, 48]}
      />
      <Arrow
        points={[
          [602, 192],
          [636, 192],
        ]}
        tone="danger"
        label="fails"
        labelAt={[619, 182]}
      />
      <Box x={638} y={30} w={200} h={56} tone="warning" label="out of the Service" sub="no traffic; nothing restarts" />
      <Box x={638} y={164} w={200} h={56} tone="danger" label="container restarted" sub="after failureThreshold" />
      <Text x={265} y={186} muted size={11}>
        fails too long: restarted
      </Text>
    </Figure>
  )
}
