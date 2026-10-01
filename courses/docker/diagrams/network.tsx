import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** bridge, host and none: how much of the network a container gets */
export function NetworkDrivers({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 290"
      label="Bridge gives a container its own interface behind a virtual switch; host shares the host's network; none leaves only loopback"
      caption={caption}
    >
      <Box x={10} y={10} w={240} h={270} tone="muted" label="bridge (the default)" align="top" />
      <Box x={30} y={46} w={200} h={44} tone="accent" label="container" sub="eth0 172.18.0.2" />
      <Arrow
        points={[
          [130, 90],
          [130, 112],
        ]}
      />
      <Box x={30} y={112} w={200} h={44} tone="plain" label="virtual switch docker0" sub="gateway 172.18.0.1" />
      <Arrow
        points={[
          [80, 156],
          [80, 200],
        ]}
      />
      <Text x={160} y={182} muted size={11} mono>
        NAT out, -p in
      </Text>
      <Box x={30} y={200} w={200} h={44} tone="success" label="host's network" sub="eth0, the outside world" />
      <Text x={130} y={262} muted size={11}>
        own IP, isolated, ports published on demand
      </Text>

      <Box x={260} y={10} w={240} h={270} tone="muted" label="host" align="top" />
      <Box x={280} y={50} w={200} h={190} tone="success" label="host's network stack" sub="eth0, lo, every port" align="top" />
      <Box x={300} y={120} w={160} h={60} tone="accent" dashed label="container" sub="no interface of its own" />
      <Text x={380} y={262} muted size={11}>
        no isolation, -p is ignored
      </Text>

      <Box x={510} y={10} w={240} h={270} tone="muted" label="none" align="top" />
      <Box x={530} y={50} w={200} h={100} tone="accent" label="container" sub="lo 127.0.0.1 only" />
      <Box x={530} y={194} w={200} h={46} tone="danger" dashed label="no way in or out" />
      <Text x={630} y={262} muted size={11}>
        complete network isolation
      </Text>
    </Figure>
  )
}

/** containers on a user-defined network find each other by name through Docker's DNS server */
export function EmbeddedDns({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 270"
      label="On a user-defined network, Docker's DNS server at 127.0.0.11 answers container names and aliases; the default bridge has no names"
      caption={caption}
    >
      <Box x={10} y={10} w={470} h={250} tone="muted" label="user-defined network appnet" align="top" />
      <Box x={30} y={60} w={170} h={56} tone="accent" label="web" sub="wget http://backend" />
      <Box x={290} y={60} w={170} h={56} tone="accent" label="api" sub="alias backend, 172.19.0.2" />
      <Arrow
        points={[
          [200, 88],
          [290, 88],
        ]}
        label="HTTP"
        labelAt={[245, 74]}
        tone="strong"
      />
      <Box x={120} y={170} w={250} h={60} tone="strong" label="DNS server 127.0.0.11" sub="names, aliases, then outside DNS" mono />
      <Arrow
        points={[
          [100, 116],
          [160, 170],
        ]}
        label="backend?"
        labelAt={[106, 150]}
      />
      <Arrow
        points={[
          [330, 170],
          [370, 116],
        ]}
        label="172.19.0.2"
        labelAt={[400, 150]}
      />

      <Box x={500} y={10} w={250} h={250} tone="muted" label="default bridge" align="top" />
      <Box x={520} y={60} w={210} h={56} tone="plain" label="net-a" sub="172.18.0.2" />
      <Box x={520} y={130} w={210} h={56} tone="plain" label="net-b" sub="ping net-a: bad address" />
      <Text x={625} y={220} muted size={11}>
        no container names, only IP addresses,
      </Text>
      <Text x={625} y={238} muted size={11}>
        and the host's DNS servers
      </Text>
    </Figure>
  )
}

/** a front network and an internal back network, with only app on both */
export function MultiNetwork({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 280"
      label="web and app share frontnet; app and db share the internal backnet; web cannot reach db, and backnet has no route out"
      caption={caption}
    >
      <Box x={10} y={40} w={400} h={180} tone="accent" label="frontnet" align="top" />
      <Box x={350} y={40} w={400} h={180} tone="warning" dashed label="" align="top" />
      <Text x={640} y={58} bold size={12} mono>
        backnet --internal
      </Text>
      <Box x={30} y={100} w={140} h={56} tone="plain" label="web" sub="frontnet only" />
      <Box x={310} y={100} w={140} h={56} tone="strong" label="app" sub="on both networks" />
      <Box x={590} y={100} w={140} h={56} tone="plain" label="db" sub="backnet only" />
      <Arrow
        points={[
          [170, 128],
          [310, 128],
        ]}
        label="ok"
        labelAt={[240, 114]}
        tone="success"
      />
      <Arrow
        points={[
          [450, 128],
          [590, 128],
        ]}
        label="ok"
        labelAt={[520, 114]}
        tone="success"
      />
      <Arrow
        points={[
          [100, 156],
          [100, 196],
          [660, 196],
          [660, 156],
        ]}
        label="web to db: bad address"
        labelAt={[380, 184]}
        tone="danger"
        dashed
      />
      <Box x={500} y={232} w={250} h={42} tone="danger" dashed label="internet" sub="no route out from backnet" />
    </Figure>
  )
}
