# Switchyard

A live load balancer simulator. Requests flow from clients through a load balancer into pods with real vCPU and memory limits, a fixed number of workers, and a queue. Watch round robin, least connections, power of two choices and consistent hashing handle slow pods, crashes, OOMKills and hot clients.

Built with Vite, React 19, TypeScript, Tailwind CSS v4 and shadcn/ui.

## Run it

```sh
pnpm install
pnpm dev        # http://localhost:5173
pnpm build      # typecheck + production build into dist/
```

## Deploy on Vercel

Import the repo at [vercel.com/new](https://vercel.com/new). Vercel detects Vite: build command `pnpm build`, output directory `dist`. Every push to `main` redeploys.

## How the model works

- **Pod**: runs `workers` requests at once. Each request waits on I/O, then needs CPU. Running requests share the pod's vCPUs, one core at most each.
- **Queue**: requests over the worker limit wait in a queue of 100. Past that the pod answers 503.
- **Memory**: idle memory plus `workload.mem` per running request. Over the limit the pod is OOMKilled and restarts after 3 s.
- **Balancer**: drops a pod on the first failed connection and retries that request elsewhere. It adds the pod back after 2 passing health checks (1 s apart). Upstream timeout is 5 s.
- **Map**: shows each pod as it was when the requests now arriving on screen reached it, so dots and queues line up at any speed.

## Make it yours

| What | Where |
| --- | --- |
| Add a balancing algorithm | `src/sim/algorithms.ts`, append to `BALANCERS` |
| Add or tune a workload | `src/sim/workloads.ts` |
| Add a scenario | `src/sim/scenarios.ts` |
| Limits, timeouts, queue size | `src/sim/constants.ts` |
| Colors, radius, fonts | `src/index.css` (shadcn tokens, plus `--pod-1..8`) |
| Traffic map drawing | `src/components/traffic-map/` |

A balancer is one function:

```ts
{
  id: "random",
  name: "Random",
  short: "random",
  description: "Any pod, equal odds.",
  pick: (ctx, _req, pods) => pods[Math.floor(ctx.random() * pods.length)],
}
```

It appears in the Algorithm card and the head-to-head table automatically.

Add more shadcn components with `pnpm dlx shadcn@latest add <component>`.

## Layout

```
src/
  sim/                 simulation, no React
    engine.ts          discrete-event model: pods, workers, queues, CPU sharing, OOM, health checks
    algorithms.ts      pluggable balancers
    race.ts            head-to-head runner
    controller.ts      animation loop, visual state, React bindings
  components/
    ui/                shadcn/ui components
    traffic-map/       canvas map: tunnels, queues, pods
    charts.tsx         latency chart, sparklines, hash ring
    *-card.tsx         dashboard cards
```
