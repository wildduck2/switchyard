import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** where Model Runner's API and engines run on Docker Engine and on Docker Desktop */
export function ModelRunner({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 420"
      label="Two panels. On the left, Docker Engine on Linux: the host reaches Model Runner at 127.0.0.1 port 12434 and containers reach it at 172.17.0.1 port 12434. Both go to the docker-model-runner container, which holds the model API on port 12434, speaking the OpenAI, Anthropic and Ollama dialects, and the llama.cpp engine, which loads a model when a request needs it. The container keeps its models in the named volume docker-model-runner-models, mounted at /models, so they outlive the container. On the right, Docker Desktop on macOS and Windows: the host reaches the API at localhost port 12434 only with host-side TCP support on, and containers reach it by the name model-runner.docker.internal. The API is part of Desktop and off by default. The engines run as host processes, sandboxed with seatbelt on macOS and Job Objects on Windows, so that they can use the GPU"
      caption={caption}
    >
      <Box x={10} y={10} w={410} h={400} tone="plain" dashed label="Docker Engine (Linux)" align="top" />
      <Box x={30} y={46} w={370} h={40} tone="muted" label="host: 127.0.0.1:12434" mono />
      <Box x={30} y={94} w={370} h={40} tone="muted" label="containers: 172.17.0.1:12434" mono />
      <Arrow
        points={[
          [215, 134],
          [215, 160],
        ]}
      />
      <Box x={30} y={160} w={370} h={170} tone="plain" dashed label="docker-model-runner" align="top" mono />
      <Box x={50} y={195} w={330} h={50} tone="accent" label="model API :12434" sub="OpenAI, Anthropic and Ollama dialects" />
      <Arrow
        points={[
          [215, 245],
          [215, 265],
        ]}
      />
      <Box x={50} y={265} w={330} h={50} tone="success" label="llama.cpp" sub="loads a model when a request needs it" />
      <Arrow
        points={[
          [215, 330],
          [215, 350],
        ]}
      />
      <Box x={30} y={350} w={370} h={50} tone="strong" label="docker-model-runner-models" sub="a named volume at /models: the store" mono />

      <Box x={440} y={10} w={410} h={400} tone="plain" dashed label="Docker Desktop (macOS, Windows)" align="top" />
      <Box x={460} y={46} w={370} h={40} tone="muted" label="host: localhost:12434, with TCP support on" />
      <Box x={460} y={94} w={370} h={40} tone="muted" label="containers: model-runner.docker.internal" mono />
      <Arrow
        points={[
          [645, 134],
          [645, 160],
        ]}
      />
      <Box x={460} y={160} w={370} h={170} tone="plain" dashed label="Docker Desktop" align="top" />
      <Box x={480} y={195} w={330} h={50} tone="accent" label="model API" sub="part of Desktop, off by default" />
      <Arrow
        points={[
          [645, 245],
          [645, 265],
        ]}
      />
      <Box x={480} y={265} w={330} h={50} tone="success" label="engines as host processes" sub="seatbelt on macOS, Job Objects on Windows" />
      <Arrow
        points={[
          [645, 330],
          [645, 350],
        ]}
      />
      <Box x={460} y={350} w={370} h={50} tone="strong" label="the GPU" sub="why the engines are not in a container" />
    </Figure>
  )
}

/** catalogs, profiles, clients and the gateway that starts each server in a container */
export function McpToolkit({ caption }: { caption?: string }) {
  const servers = [
    { l: "time", x: 490 },
    { l: "github", x: 612 },
    { l: "shout", x: 734 },
  ]
  return (
    <Figure
      viewBox="0 0 860 330"
      label="Four boxes across the top. Catalogs list the servers you can use: Docker's has more than 300, and your own catalog files live under ~/.docker/mcp/catalogs, where file references must resolve. You pick servers from a catalog into a profile, which holds the servers you chose with their configuration and tool lists. A profile can be pushed to and pulled from a registry, but credentials stay on the machine that has them. Clients such as Claude Code, VS Code and Cursor are connected to a profile, and each runs docker mcp gateway run with that profile. The MCP Gateway starts each of the profile's servers, here time, github and shout, in a container of its own"
      caption={caption}
    >
      <Box x={10} y={30} w={190} h={72} tone="muted" label="catalogs" sub="Docker's has 300+ servers" />
      <Arrow
        points={[
          [200, 66],
          [250, 66],
        ]}
        label="pick"
      />
      <Box x={250} y={30} w={180} h={72} tone="accent" label="profile" sub="servers, config, tools" />
      <Arrow
        points={[
          [430, 66],
          [510, 66],
        ]}
        label="--profile"
        labelAt={[470, 50]}
      />
      <Box x={510} y={30} w={170} h={72} tone="strong" label="MCP Gateway" sub="docker mcp gateway" />
      <Arrow
        points={[
          [720, 66],
          [680, 66],
        ]}
      />
      <Box x={720} y={30} w={130} h={72} tone="plain" label="clients" sub="Claude Code, …" />

      <Box x={10} y={150} w={190} h={72} tone="plain" dashed label="your catalogs" sub="~/.docker/mcp/catalogs" />
      <Arrow
        points={[
          [105, 150],
          [105, 102],
        ]}
        dashed
      />
      <Box x={250} y={150} w={180} h={72} tone="plain" dashed label="push and pull" sub="credentials stay local" />
      <Arrow
        points={[
          [340, 102],
          [340, 150],
        ]}
        dashed
      />
      {servers.map((s) => (
        <g key={s.l}>
          <Arrow
            points={[
              [595, 102],
              [s.x + 55, 150],
            ]}
          />
          <Box x={s.x} y={150} w={110} h={72} tone="success" label={s.l} sub="a container" mono />
        </g>
      ))}
      <Text x={667} y={255} muted size={12}>
        one container per server, started by the gateway
      </Text>
      <Text x={220} y={255} muted size={12}>
        set up once, used by every connected client
      </Text>
    </Figure>
  )
}

/** what the gateway does with each request */
export function McpGateway({ caption }: { caption?: string }) {
  const steps = [
    "find the server that owns the tool",
    "start its container if it isn't running",
    "inject the server's secrets",
    "apply restrictions and interceptors",
    "forward the call, return the result",
  ]
  return (
    <Figure
      viewBox="0 0 860 380"
      label="On the left, an MCP client connects to one gateway, over stdio or over streaming HTTP with a Bearer token, and sends tools/list and tools/call. Below it, the gateway's inputs: the catalog, the server configuration and the secrets. In the middle, the MCP Gateway handles every call in five steps: find the server that owns the tool; start its container if it isn't running; inject the server's secrets; apply restrictions and interceptors; forward the call and return the result. For tools/list it asks each enabled server and answers with one combined list. On the right, the servers' containers: shout runs with --network none because its catalog entry says disableNetwork, and every server gets one CPU and 2 GB of memory by default, no mounts of the host and no published ports"
      caption={caption}
    >
      <Box x={10} y={60} w={180} h={80} tone="plain" label="MCP client" sub="stdio, or HTTP + token" />
      <Arrow
        points={[
          [190, 100],
          [240, 100],
        ]}
      />
      <Box x={10} y={220} w={180} h={80} tone="muted" label="catalog, config" sub="and secrets" />
      <Arrow
        points={[
          [190, 260],
          [240, 260],
        ]}
      />
      <Box x={240} y={20} w={340} h={340} tone="plain" dashed label="MCP Gateway" align="top" />
      {steps.map((s, i) => (
        <g key={s}>
          <Box x={260} y={56 + i * 60} w={300} h={44} tone={i === 3 ? "accent" : "muted"} label={s} />
          {i < steps.length - 1 && (
            <Arrow
              points={[
                [410, 100 + i * 60],
                [410, 116 + i * 60],
              ]}
            />
          )}
        </g>
      ))}
      <Arrow
        points={[
          [580, 120],
          [630, 90],
        ]}
      />
      <Arrow
        points={[
          [580, 200],
          [630, 230],
        ]}
      />
      <Box x={630} y={50} w={220} h={80} tone="success" label="shout" sub="--network none" mono />
      <Box x={630} y={190} w={220} h={80} tone="success" label="time" sub="its own container" mono />
      <Text x={740} y={300} muted size={12}>
        1 CPU and 2 GB by default,
      </Text>
      <Text x={740} y={318} muted size={12}>
        no host mounts, no ports
      </Text>
    </Figure>
  )
}

/** an agent file, the loop between the root agent, its model and its tools, and a sub-agent */
export function DockerAgent({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 390"
      label="An agent file, agent.yaml, holds models, agents and toolsets, and docker agent run reads it. You talk to the root agent, with a prompt or with --exec. The root agent is a model, instructions and tools. It sends the conversation to its model, which comes from a provider such as dmr, Docker Model Runner, or openai or anthropic. The model answers, or asks for a tool call. Docker Agent runs the call with one of the agent's toolsets, such as shell, filesystem or mcp, from a command or from the Docker MCP Catalog with ref, and gives the result back to the model. The loop goes on until the model answers. With sub_agents, the root gets a transfer_task tool that hands a task to a sub-agent, which has its own model and its own context"
      caption={caption}
    >
      <Box x={10} y={20} w={200} h={70} tone="muted" label="agent.yaml" sub="models, agents, toolsets" mono />
      <Arrow
        points={[
          [210, 55],
          [270, 55],
        ]}
      />
      <Box x={270} y={20} w={220} h={70} tone="muted" label="docker agent run" sub="reads the file, runs the loop" mono />
      <Arrow
        points={[
          [380, 90],
          [380, 140],
        ]}
      />

      <Box x={10} y={140} w={200} h={80} tone="plain" label="you" sub="a prompt, or --exec" />
      <Arrow
        points={[
          [210, 180],
          [270, 180],
        ]}
      />
      <Box x={270} y={140} w={220} h={80} tone="strong" label="root agent" sub="model, instructions, tools" />

      <Box x={610} y={140} w={240} h={80} tone="accent" label="model" sub="dmr (Model Runner), openai, …" />
      <Arrow
        points={[
          [490, 165],
          [610, 165],
        ]}
        label="conversation"
        labelAt={[550, 152]}
      />
      <Arrow
        points={[
          [610, 198],
          [490, 198],
        ]}
        label="tool call"
        labelAt={[550, 212]}
      />

      <Box x={570} y={290} w={280} h={80} tone="success" label="toolsets" sub="shell, filesystem, mcp (command or ref)" />
      <Arrow
        points={[
          [460, 220],
          [460, 330],
          [570, 330],
        ]}
        label="run the call"
        labelAt={[515, 318]}
      />

      <Box x={200} y={290} w={220} h={80} tone="plain" label="sub-agent" sub="its own model and context" />
      <Arrow
        points={[
          [320, 220],
          [320, 290],
        ]}
        label="transfer_task"
        labelAt={[320, 255]}
      />
    </Figure>
  )
}

/** a local sandbox: the microVM, the daemon, the workspace and the proxy on the host */
export function DockerSandbox({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 500"
      label="Your machine holds the sandbox. On the left, the host side: the sbx CLI talks to the sandboxd daemon, which runs each sandbox. Your project folder is the workspace you pass. Your secrets are in a store such as your OS keychain. The host proxy enforces the network policy and adds credentials to requests. On the right, a microVM with its own kernel: inside, the agent runs as a user with sudo, next to the sandbox's own Docker Engine, and the workspace is mounted directly, as a clone, or not at all. All outbound TCP from the VM goes through the host proxy, which lets it out only to destinations the policy allows. The VM has no path to the host's Docker daemon, to other sandboxes, or to ICMP"
      caption={caption}
    >
      <Box x={10} y={10} w={840} h={410} tone="plain" dashed label="your machine" align="top" />
      <Box x={30} y={46} w={140} h={54} tone="muted" label="sbx" sub="the CLI" mono />
      <Arrow
        points={[
          [170, 73],
          [190, 73],
        ]}
      />
      <Box x={190} y={46} w={140} h={54} tone="muted" label="sandboxd" sub="the daemon" mono />
      <Arrow
        points={[
          [330, 73],
          [380, 73],
        ]}
        label="runs"
        labelAt={[355, 61]}
      />
      <Box x={30} y={130} w={300} h={54} tone="plain" label="your project folder" sub="the workspace you pass" />
      <Box x={30} y={210} w={300} h={54} tone="plain" label="secrets store" sub="such as your OS keychain" />
      <Arrow
        points={[
          [180, 264],
          [180, 290],
        ]}
      />
      <Box x={30} y={290} w={300} h={70} tone="accent" label="host proxy" sub="enforces the policy, adds credentials" />

      <Box x={380} y={46} w={450} h={274} tone="plain" dashed label="microVM: its own kernel" align="top" />
      <Box x={400} y={86} w={200} h={60} tone="strong" label="agent" sub="a user with sudo" />
      <Box x={620} y={86} w={190} h={60} tone="success" label="Docker Engine" sub="the sandbox's own" />
      <Box x={400} y={170} w={410} h={54} tone="muted" label="workspace" sub="mounted directly, as a clone, or not at all" />
      <Arrow
        points={[
          [330, 157],
          [400, 197],
        ]}
      />
      <Text x={605} y={258} muted size={12}>
        no path to the host's Docker daemon,
      </Text>
      <Text x={605} y={276} muted size={12}>
        to other sandboxes, or to ICMP
      </Text>
      <Arrow
        points={[
          [380, 305],
          [330, 305],
        ]}
      />
      <Text x={355} y={290} muted size={11}>
        all TCP
      </Text>
      <Arrow
        points={[
          [180, 360],
          [180, 457],
          [380, 457],
        ]}
      />
      <Box x={380} y={430} w={450} h={54} tone="success" label="allowed destinations" sub="what the network policy permits" />
    </Figure>
  )
}
