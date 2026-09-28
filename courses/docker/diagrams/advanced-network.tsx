import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** a published port is a DNAT rule for traffic from outside, and docker-proxy for the node's own */
export function PublishPath({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 330"
      label="A request from node2 to node1:8080 is rewritten by a DNAT rule in nat PREROUTING to 172.17.0.2:80, passes the filter FORWARD chain and crosses docker0 to the container. A request to localhost:8080 on node1 itself is answered by docker-proxy, which opens its own connection to the container"
      caption={caption}
    >
      <Box x={10} y={50} w={140} h={56} tone="plain" label="node2" sub="curl node1:8080" />
      <Box x={180} y={10} w={570} h={280} tone="muted" label="node1" align="top" />
      <Box x={200} y={50} w={170} h={56} tone="accent" label="nat PREROUTING" sub="DNAT to 172.17.0.2:80" mono />
      <Box x={390} y={50} w={170} h={56} tone="accent" label="filter FORWARD" sub="DOCKER-USER first" mono />
      <Box x={590} y={130} w={140} h={60} tone="success" label="web" sub="172.17.0.2:80" />
      <Box x={200} y={210} w={170} h={56} tone="plain" label="curl localhost:8080" sub="on node1 itself" mono />
      <Box x={390} y={210} w={170} h={56} tone="warning" label="docker-proxy" sub="listens on :8080" mono />
      <Arrow
        points={[
          [150, 78],
          [200, 78],
        ]}
        label="eth0"
        labelAt={[175, 64]}
        tone="strong"
      />
      <Arrow
        points={[
          [370, 78],
          [390, 78],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [560, 78],
          [660, 78],
          [660, 130],
        ]}
        label="docker0"
        labelAt={[612, 64]}
        tone="strong"
      />
      <Arrow
        points={[
          [370, 238],
          [390, 238],
        ]}
      />
      <Arrow
        points={[
          [560, 238],
          [660, 238],
          [660, 190],
        ]}
        label="a new connection"
        labelAt={[610, 252]}
      />
      <Text x={380} y={156} muted size={11}>
        from outside: the packet is rewritten, the client address is kept
      </Text>
      <Text x={380} y={174} muted size={11}>
        from the node: a proxy process relays it
      </Text>
      <Text x={380} y={314} muted size={11}>
        with "userland-proxy": false, the node's own requests take the DNAT path too (nat OUTPUT) and no proxy runs
      </Text>
    </Figure>
  )
}

/** Docker's filter chains for forwarded traffic, with DOCKER-USER first */
export function ForwardChains({ caption }: { caption?: string }) {
  const rows = [
    { y: 10, label: "DOCKER-CT", sub: "replies to known connections: accept", tone: "success" as const },
    { y: 76, label: "DOCKER-INTERNAL", sub: "into or out of internal networks: drop", tone: "danger" as const },
    { y: 142, label: "DOCKER-BRIDGE → DOCKER", sub: "published ports: accept; the rest: drop", tone: "plain" as const },
    { y: 208, label: "-i docker0 -j ACCEPT", sub: "leaving a bridge: accept", tone: "success" as const },
  ]
  return (
    <Figure
      viewBox="0 0 760 330"
      label="Forwarded packets enter FORWARD, which jumps to DOCKER-USER first and then to DOCKER-FORWARD. DOCKER-FORWARD accepts replies in DOCKER-CT, drops traffic to internal networks in DOCKER-INTERNAL, accepts published ports and drops the rest in DOCKER-BRIDGE and DOCKER, and accepts traffic leaving a bridge"
      caption={caption}
    >
      <Box x={20} y={10} w={230} h={48} tone="muted" label="FORWARD" sub="every routed packet" mono />
      <Box x={20} y={100} w={230} h={56} tone="accent" label="DOCKER-USER" sub="yours: runs first, Docker leaves it" mono />
      <Box x={20} y={198} w={230} h={48} tone="muted" label="DOCKER-FORWARD" mono />
      <Arrow
        points={[
          [135, 58],
          [135, 100],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [135, 156],
          [135, 198],
        ]}
        label="no verdict"
        labelAt={[185, 177]}
        tone="strong"
      />
      {rows.map((r) => (
        <g key={r.label}>
          <Box x={390} y={r.y} w={350} h={52} tone={r.tone} label={r.label} sub={r.sub} mono />
          <Arrow
            points={[
              [250, 222],
              [320, 222],
              [320, r.y + 26],
              [390, r.y + 26],
            ]}
          />
        </g>
      ))}
      <Box x={20} y={276} w={720} h={44} tone="warning" label="raw PREROUTING: drop packets from outside sent straight to a container's address" mono />
    </Figure>
  )
}

/** macvlan children are machines of their own on the parent's LAN */
export function MacvlanLan({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="On node1, two containers on a macvlan network hang off eth0, each with its own MAC address and an address on the LAN. node2 and the gateway see them as machines of their own, with no NAT and no published ports"
      caption={caption}
    >
      <Box x={10} y={10} w={380} h={200} tone="muted" label="node1" align="top" />
      <Box x={30} y={50} w={160} h={56} tone="success" label="lanweb" sub="own MAC, own address" />
      <Box x={210} y={50} w={160} h={56} tone="success" label="lanapi" sub="own MAC, own address" />
      <Box x={30} y={150} w={340} h={40} tone="plain" label="eth0: the parent" mono />
      <Arrow
        dashed
        points={[
          [110, 106],
          [110, 150],
        ]}
      />
      <Arrow
        dashed
        points={[
          [290, 106],
          [290, 150],
        ]}
      />
      <Box x={430} y={70} w={140} h={60} tone="plain" label="node2" sub="curl lanweb's IP" />
      <Box x={600} y={70} w={140} h={60} tone="plain" label="gateway" sub="out of the LAN" />
      <Box x={10} y={244} w={740} h={40} tone="accent" label="the LAN: every machine and container on it is one hop away" />
      {[200, 500, 670].map((x) => (
        <line key={x} x1={x} y1={x === 200 ? 210 : 130} x2={x} y2={244} className="stroke-border" strokeWidth={2} />
      ))}
      <Text x={585} y={24} muted size={11}>
        no NAT, so -p does nothing
      </Text>
      <Text x={585} y={42} muted size={11}>
        the parent cannot reach its own children
      </Text>
    </Figure>
  )
}

/** ipvlan L2 shares the parent's MAC on the LAN; L3 routes a subnet of its own through the node */
export function IpvlanModes({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="In L2 mode, containers get addresses on the LAN and all answer ARP with node1's MAC address. In L3 mode, containers get a subnet of their own, 10.60.0.0/24, which other machines reach through a route via node1, with no broadcast or ARP"
      caption={caption}
    >
      <Box x={10} y={10} w={365} h={280} tone="muted" label="ipvlan_mode=l2 (the default)" align="top" />
      <Box x={30} y={50} w={150} h={56} tone="success" label="l2web" sub="a LAN address" />
      <Box x={205} y={50} w={150} h={56} tone="success" label="l2api" sub="a LAN address" />
      <Box x={30} y={140} w={325} h={44} tone="plain" label="node1 eth0: one MAC for all three" mono />
      <Text x={192} y={218} muted size={11}>
        node2 resolves every container's address
      </Text>
      <Text x={192} y={236} muted size={11}>
        to node1's MAC: switches see one machine
      </Text>
      <Text x={192} y={264} size={12}>
        like macvlan, without extra MACs
      </Text>

      <Box x={385} y={10} w={365} h={280} tone="muted" label="ipvlan_mode=l3" align="top" />
      <Box x={405} y={50} w={150} h={56} tone="success" label="l3web" sub="10.60.0.10" mono />
      <Box x={580} y={50} w={150} h={56} tone="plain" label="node2" sub="a route via node1" />
      <Box x={405} y={140} w={325} h={44} tone="plain" label="node1 routes 10.60.0.0/24" mono />
      <Arrow
        points={[
          [655, 106],
          [655, 140],
        ]}
      />
      <Arrow
        points={[
          [480, 140],
          [480, 106],
        ]}
      />
      <Text x={567} y={218} muted size={11}>
        a subnet of its own, reached by routing:
      </Text>
      <Text x={567} y={236} muted size={11}>
        no broadcast, no ARP for containers
      </Text>
      <Text x={567} y={264} mono size={12}>
        ip route add 10.60.0.0/24 via node1
      </Text>
    </Figure>
  )
}

/** how a lookup reaches 127.0.0.11, and what dockerd does with it */
export function DnsPath({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="Inside the container's network namespace, the resolver sends a query to 127.0.0.11 port 53. A DNAT rule in that namespace redirects it to a random port, where dockerd holds a socket. dockerd answers container names, aliases and reverse lookups for the container's networks, and forwards every other name to the upstream servers"
      caption={caption}
    >
      <Box x={10} y={10} w={330} h={280} tone="muted" label="the container's network namespace" align="top" />
      <Box x={30} y={50} w={290} h={52} tone="plain" label="resolver: nameserver 127.0.0.11" mono />
      <Box x={30} y={134} w={290} h={52} tone="accent" label="nat OUTPUT: DNAT" sub=":53 → 127.0.0.11:52747" mono />
      <Box x={30} y={218} w={290} h={52} tone="warning" label="socket 127.0.0.11:52747" sub="opened here by dockerd" mono />
      <Arrow
        points={[
          [175, 102],
          [175, 134],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [175, 186],
          [175, 218],
        ]}
        tone="strong"
      />
      <Box x={400} y={118} w={140} h={64} tone="strong" label="dockerd" sub="on the node" mono />
      <Arrow
        points={[
          [320, 244],
          [470, 244],
          [470, 182],
        ]}
        tone="strong"
      />
      <Box x={590} y={40} w={160} h={64} tone="success" label="answers itself" sub="names, aliases, PTR" />
      <Box x={590} y={196} w={160} h={64} tone="plain" label="forwards" sub="to upstream servers" />
      <Arrow
        points={[
          [540, 136],
          [565, 136],
          [565, 72],
          [590, 72],
        ]}
      />
      <Arrow
        points={[
          [540, 164],
          [565, 164],
          [565, 228],
          [590, 228],
        ]}
      />
      <Text x={670} y={126} muted size={11}>
        on this container's
      </Text>
      <Text x={670} y={142} muted size={11}>
        networks, TTL 600
      </Text>
      <Text x={670} y={276} muted size={11}>
        the host's, or --dns
      </Text>
    </Figure>
  )
}

/** check a connection from the bottom up; each layer has its tool */
export function NetDebugLadder({ caption }: { caption?: string }) {
  const steps = [
    { q: "Is the process listening, and where?", tool: "nsenter -t $pid -n ss -ltn" },
    { q: "Does the name resolve?", tool: "getent hosts <name>, dig" },
    { q: "Is there a route?", tool: "ip route get <address>" },
    { q: "Does a rule drop or rewrite it?", tool: "iptables -vnL, conntrack -L" },
    { q: "Do packets arrive, and do replies leave?", tool: "tcpdump -ni <interface>" },
  ]
  return (
    <Figure
      viewBox="0 0 760 330"
      label="Five questions to ask of a failing connection, each with its tool: is the process listening and where (ss in the container's namespace), does the name resolve (getent or dig), is there a route (ip route get), does a firewall or NAT rule drop or rewrite it (iptables and conntrack), and do packets arrive and replies leave (tcpdump)"
      caption={caption}
    >
      {steps.map((s, i) => (
        <g key={s.q}>
          <Text x={20} y={34 + i * 62} bold size={22} anchor="start" className="fill-muted-foreground">
            {i + 1}
          </Text>
          <Box x={52} y={10 + i * 62} w={320} h={48} tone={i === 0 ? "accent" : "plain"} label={s.q} />
          <Box x={392} y={10 + i * 62} w={350} h={48} tone="muted" label={s.tool} mono />
        </g>
      ))}
    </Figure>
  )
}
