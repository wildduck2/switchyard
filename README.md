# Switchyard

A live cloud simulator. Requests flow from clients through a load balancer into pods running on nodes across three availability zones. Pods have real vCPU and memory limits, a fixed number of workers, a queue, and a shared database behind them. Ship releases, run migrations, scale on forecasts, fail zones, and watch what the traffic does.

Built with Vite, React 19, TypeScript, Tailwind CSS v4 and shadcn/ui. No backend: the whole cluster is a discrete-event simulation in the browser.

## Run it

```sh
pnpm install
pnpm dev        # http://localhost:5173
pnpm build      # typecheck + production build into dist/
```

## Deploy on Vercel

Import the repo at [vercel.com/new](https://vercel.com/new). Vercel detects Vite: build command `pnpm build`, output directory `dist`. Every push to `main` redeploys; other branches get preview URLs.

## Pages

| Page | What you can do |
| --- | --- |
| Overview | Health at a glance: traffic, p99, errors, pods, cost, recent events |
| Traffic | Live traffic map, balancing algorithm, workload, pattern, pods table, head-to-head race |
| Deployments | Rolling, canary and blue/green releases with automatic rollback, pod template changes, database migrations, revision history |
| Autoscaling | HPA with CPU target, predictive scaling from a traffic forecast, capacity planner |
| Cluster | Nodes per zone, scheduling, pending pods, cluster autoscaler, node and zone failures, cost |
| Resilience | Retries with backoff, outlier detection, rate limiting, load shedding, database pool and cache |

Scenarios in the top bar set up a situation in one click: noisy neighbour, crash loop, memory leak, hot client, bad deploy, traffic spike, daily cycle, zone outage, blocking migration.

## How the model works

- **Pod**: runs `workers` requests at once. Each request waits on I/O (cache or database), then needs CPU. Running requests share the pod's vCPUs, one core at most each.
- **Queue**: requests over the worker limit wait in a queue of 100. Past that the pod answers 503.
- **Memory**: idle memory plus `workload.mem` per running request. Over the limit the pod is OOMKilled and restarts.
- **Database**: one connection pool for all pods. Cache hits skip it. Migrations can lock a table, and queries that need it hold their connection until the lock clears.
- **Balancer**: drops a pod on a failed connection and retries elsewhere, adds it back after 2 passing health checks. Optional retries, outlier ejection, token-bucket rate limiting and queue-time shedding. Upstream timeout is 5 s.
- **Scheduler**: spreads pods across zones, then picks the least allocated node. Pods that fit nowhere stay Pending until a node frees up or the cluster autoscaler adds one.
- **Rollouts**: a controller reconciles every 500 ms. Rolling uses maxSurge 1, maxUnavailable 0. Canary compares the new pod against the old ones for 12 s. Blue/green starts a full set, switches, and keeps the old set for 12 s.
- **HPA**: every 3 s, sizes for the target CPU, scales down only after 20 s of lower recommendations. Predictive mode also sizes for the forecast 10 s ahead (seasonal naive or Holt's linear trend).
- **Map**: shows each pod as it was when the requests now arriving on screen reached it, so dots and queues line up at any speed.

## Make it yours

| What | Where |
| --- | --- |
| Add a balancing algorithm | `src/sim/algorithms.ts`, append to `BALANCERS` |
| Add or tune a workload | `src/sim/workloads.ts` |
| Releases, instance types, migrations, traffic patterns | `src/sim/catalog.ts` |
| Add a scenario | `src/sim/scenarios.ts` |
| Limits, timeouts, queue size, zones | `src/sim/constants.ts` |
| Forecasting | `src/sim/forecast.ts` |
| Colors, radius, fonts | `src/index.css` (shadcn tokens, plus `--pod-1..16`) |
| Add a page | `src/components/layout/pages.ts` and `src/components/pages/` |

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
    engine.ts          discrete-event model: nodes, pods, queues, CPU, memory, database, rollouts, HPA
    algorithms.ts      pluggable balancers
    forecast.ts        traffic forecast
    race.ts            head-to-head runner and capacity planner
    worker.ts          runs race and planner off the main thread
    controller.ts      animation loop, snapshots, React bindings
  components/
    ui/                shadcn/ui components
    layout/            sidebar, top bar, routing
    pages/             one file per page
    deploy/            release, template, migrations, history cards
    traffic-map/       canvas map: tunnels, queues, pods
    charts.tsx         latency, autoscale, sparklines, hash ring
```
