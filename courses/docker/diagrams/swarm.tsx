import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one manager with the cluster state, two workers running tasks */
export function SwarmCluster({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 320"
      label="The docker CLI talks to a manager, which keeps the cluster state in its Raft store, turns services into tasks and hands them to workers. Managers run tasks too"
      caption={caption}
    >
      <Box x={10} y={122} w={110} h={56} tone="strong" label="docker" sub="on node1" />
      <Arrow
        points={[
          [120, 150],
          [170, 150],
        ]}
      />
      <Box x={170} y={10} w={250} h={276} tone="muted" label="node1: manager (leader)" align="top" />
      <Box x={190} y={46} w={210} h={50} label="Engine API" sub="docker service, docker node" />
      <Box x={190} y={104} w={210} h={50} label="orchestrator, scheduler" sub="desired state into tasks" />
      <Box x={190} y={162} w={210} h={50} tone="accent" label="Raft store" sub="cluster state, secrets" />
      <Box x={190} y={220} w={210} h={50} tone="success" label="web.3" sub="managers run tasks too" />

      <Box x={520} y={10} w={230} h={128} tone="muted" label="node2: worker" align="top" />
      <Box x={540} y={52} w={190} h={64} tone="success" label="web.1" sub="a task: one container" />
      <Box x={520} y={158} w={230} h={128} tone="muted" label="node3: worker" align="top" />
      <Box x={540} y={200} w={190} h={64} tone="success" label="web.2" sub="a task: one container" />
      <Arrow
        points={[
          [420, 110],
          [520, 80],
        ]}
        label="tasks"
        labelAt={[470, 82]}
      />
      <Arrow
        points={[
          [420, 190],
          [520, 222],
        ]}
        label="tasks"
        labelAt={[470, 222]}
      />
      <Text x={380} y={306} muted size={11}>
        between nodes: 2377/tcp cluster management · 7946 tcp+udp node discovery · 4789/udp overlay traffic
      </Text>
    </Figure>
  )
}

/** a service's desired state becomes slots of tasks, each assigned to a node and run as one container */
export function ServiceTasks({ caption }: { caption?: string }) {
  const slots = [
    { y: 20, task: "web.1", node: "node2", container: "web.1.ojf6bf…" },
    { y: 110, task: "web.2", node: "node3", container: "web.2.sgn2bd…" },
    { y: 200, task: "web.3", node: "node1", container: "web.3.t49t07…" },
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The service holds the desired state, three replicas of nginx:alpine. The orchestrator keeps one task per slot, the scheduler assigns each task to a node, and that node's agent runs it as one container. A task that fails is replaced by a new task in the same slot"
      caption={caption}
    >
      <Box x={10} y={95} w={150} h={90} tone="strong" label="service web" sub="3 replicas, nginx:alpine" />
      <Text x={85} y={210} muted size={11}>
        desired state, in Raft
      </Text>
      {slots.map((s) => (
        <g key={s.task}>
          <Arrow
            points={[
              [160, 140],
              [210, 140],
              [210, s.y + 30],
              [250, s.y + 30],
            ]}
          />
          <Box x={250} y={s.y} w={150} h={60} tone="accent" label={`task ${s.task}`} sub="slot, ID, desired state" />
          <Arrow
            points={[
              [400, s.y + 30],
              [470, s.y + 30],
            ]}
            label="assigned"
            labelAt={[435, s.y + 22]}
          />
          <Box x={470} y={s.y} w={280} h={60} tone="success" label={`${s.node}: container`} sub={s.container} />
        </g>
      ))}
      <Text x={380} y={290} muted size={11}>
        a failed task stays as history; the orchestrator creates a new task in the same slot
      </Text>
    </Figure>
  )
}

/** a published port answers on every node and is balanced across the tasks */
export function RoutingMesh({ caption }: { caption?: string }) {
  const nodes = [
    { y: 10, label: "node1", sub: "port 8080 open" },
    { y: 105, label: "node2", sub: "no task, still answers" },
    { y: 200, label: "node3", sub: "port 8080 open" },
  ]
  return (
    <Figure
      viewBox="0 0 760 290"
      label="A request to port 8080 on any node, even one with no task, enters the ingress network and is load balanced to one of the service's tasks"
      caption={caption}
    >
      <Box x={10} y={115} w={130} h={60} tone="strong" label="client" sub="curl node2:8080" />
      <Arrow
        points={[
          [140, 145],
          [250, 145],
        ]}
        label="any node"
      />
      {nodes.map((n) => (
        <Box key={n.label} x={250} y={n.y} w={220} h={80} tone="muted" label={n.label} sub={n.sub} />
      ))}
      <Arrow
        points={[
          [470, 145],
          [530, 145],
          [530, 50],
          [590, 50],
        ]}
      />
      <Arrow
        points={[
          [470, 145],
          [530, 145],
          [530, 240],
          [590, 240],
        ]}
      />
      <Text x={560} y={145} muted size={11} anchor="start">
        ingress
      </Text>
      <Box x={590} y={10} w={160} h={80} tone="success" label="web.1" sub="on node1" />
      <Box x={590} y={200} w={160} h={80} tone="success" label="web.2" sub="on node3" />
    </Figure>
  )
}

/** three replicas updated one at a time, with a pause between batches */
export function RollingUpdate({ caption }: { caption?: string }) {
  const cols = ["start", "batch 1", "batch 2", "batch 3"]
  const rows = ["web.1", "web.2", "web.3"]
  return (
    <Figure
      viewBox="0 0 760 250"
      label="With parallelism 1, the swarm replaces one task at a time with the new version and waits the update delay between batches, so most replicas keep serving"
      caption={caption}
    >
      {cols.map((c, ci) => (
        <Text key={c} x={175 + ci * 150} y={20} muted size={11}>
          {c}
        </Text>
      ))}
      {rows.map((r, ri) => (
        <g key={r}>
          <Text x={50} y={60 + ri * 58} mono size={12}>
            {r}
          </Text>
          {cols.map((c, ci) => {
            const next = ri < ci
            return <Box key={c} x={115 + ci * 150} y={38 + ri * 58} w={120} h={44} tone={next ? "success" : "muted"} label={next ? "v2" : "v1"} mono />
          })}
        </g>
      ))}
      {/* the gaps between batch 1, 2 and 3 */}
      {[400, 550].map((x) => (
        <Text key={x} x={x} y={212} muted size={11}>
          delay
        </Text>
      ))}
      <Text x={380} y={238} muted size={11}>
        --update-parallelism 1 --update-delay 10s: one task per batch; a failure pauses, continues or rolls back
      </Text>
    </Figure>
  )
}
