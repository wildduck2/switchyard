import { DatabaseZapIcon } from "lucide-react"
import { useEffect, useState } from "react"

import { MiniSeries } from "@/components/charts"
import { CodesCard } from "@/components/codes-card"
import { Field, Hint, Row } from "@/components/common"
import { LatencyCard } from "@/components/latency-card"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Slider } from "@/components/ui/slider"
import { Switch } from "@/components/ui/switch"
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { controller, useSimSnapshot } from "@/sim/controller"
import { fmtMs } from "@/sim/format"
import { WORKLOADS } from "@/sim/workloads"

function useLocal(v: number) {
  const [x, setX] = useState(v)
  useEffect(() => setX(v), [v])
  return [x, setX] as const
}

function share(codes: Record<string, number>, code: string) {
  const total = Object.values(codes).reduce((a, b) => a + b, 0)
  return total ? (codes[code] ?? 0) / total : 0
}

function RetriesCard() {
  const snap = useSimSnapshot()
  const r = snap.resilience.retries
  return (
    <Card>
      <CardHeader>
        <CardTitle>Retries</CardTitle>
        <CardDescription>The balancer retries 500, 502 and 503 on another pod, backing off 25 ms, then 50, then 100, with jitter.</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        <Tabs value={String(r)} onValueChange={(v) => controller.setResilience({ retries: Number(v) })}>
          <TabsList className="w-full">
            {[0, 1, 2, 3].map((n) => (
              <TabsTrigger key={n} value={String(n)}>
                {n === 0 ? "Off" : `${n}×`}
              </TabsTrigger>
            ))}
          </TabsList>
        </Tabs>
        <div className="flex flex-col">
          <Row label="Retries">{snap.retriesPerSec.toFixed(1)} / s</Row>
          <Row label="Load amplification">×{snap.amplification.toFixed(2)}</Row>
        </div>
        <MiniSeries get={() => controller.series.retries} height={36} tone="warning" />
        <Hint>Retries hide errors from one bad pod. When every pod is overloaded they add load instead: a retry storm.</Hint>
      </CardContent>
    </Card>
  )
}

function OutlierCard() {
  const snap = useSimSnapshot()
  const on = snap.resilience.outlier
  return (
    <Card>
      <CardHeader>
        <CardTitle>Outlier detection</CardTitle>
        <CardDescription>A circuit breaker per pod: 5 errors in a row and the pod is ejected for 10 s.</CardDescription>
        <CardAction>
          <Switch checked={on} onCheckedChange={(v) => controller.setResilience({ outlier: v })} aria-label="Outlier detection" />
        </CardAction>
      </CardHeader>
      <CardContent className="flex flex-col gap-3">
        <Row label="Pods ejected now">
          <span className={snap.ejected ? "text-warning" : undefined}>{snap.ejected}</span>
        </Row>
        <Row label="500 responses">{(share(snap.codes, "500") * 100).toFixed(1)}%</Row>
        <Hint>Try it with a buggy release or a crashing pod. The balancer never sends more than half the pool away, so a bad deploy on every pod still gets traffic.</Hint>
      </CardContent>
    </Card>
  )
}

function RateLimitCard() {
  const snap = useSimSnapshot()
  const wl = WORKLOADS[snap.wl]
  const lim = snap.resilience.rateLimit
  const [v, setV] = useLocal(lim || Math.round(snap.capacity * 0.7) || 100)
  return (
    <Card>
      <CardHeader>
        <CardTitle>Rate limiting</CardTitle>
        <CardDescription>A token bucket at the balancer. Over the limit, clients get 429 right away instead of waiting.</CardDescription>
        <CardAction>
          <Switch
            checked={lim > 0}
            onCheckedChange={(on) => controller.setResilience({ rateLimit: on ? Math.max(5, Math.round(snap.capacity * 0.7)) : 0 })}
            aria-label="Rate limiting"
          />
        </CardAction>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        {lim > 0 ? (
          <Field label="Limit" value={`${v} req/s`} htmlFor="rl">
            <Slider
              id="rl"
              min={5}
              max={wl.max}
              step={wl.max > 300 ? 10 : 1}
              value={[v]}
              onValueChange={([x]) => {
                setV(x)
                controller.setResilience({ rateLimit: x })
              }}
            />
          </Field>
        ) : (
          <Hint>Off. Everything is admitted, even when pods cannot keep up.</Hint>
        )}
        <Row label="Rate limited">{(share(snap.codes, "429") * 100).toFixed(1)}%</Row>
      </CardContent>
    </Card>
  )
}

function SheddingCard() {
  const snap = useSimSnapshot()
  const ms = snap.resilience.shedMs
  const [v, setV] = useLocal(ms || 500)
  return (
    <Card>
      <CardHeader>
        <CardTitle>Load shedding</CardTitle>
        <CardDescription>Pods drop requests that waited in the queue too long, since the client has probably given up.</CardDescription>
        <CardAction>
          <Switch checked={ms > 0} onCheckedChange={(on) => controller.setResilience({ shedMs: on ? v : 0 })} aria-label="Load shedding" />
        </CardAction>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        {ms > 0 ? (
          <Field label="Max queue wait" value={`${v} ms`} htmlFor="shed">
            <Slider
              id="shed"
              min={100}
              max={3000}
              step={50}
              value={[v]}
              onValueChange={([x]) => {
                setV(x)
                controller.setResilience({ shedMs: x })
              }}
            />
          </Field>
        ) : (
          <Hint>Off. Queued requests wait until a worker frees up or the 5 s timeout hits.</Hint>
        )}
        <Row label="Shed or queue full (503)">{(share(snap.codes, "503") * 100).toFixed(1)}%</Row>
      </CardContent>
    </Card>
  )
}

function DatabaseCard() {
  const snap = useSimSnapshot()
  const db = snap.db
  const [pool, setPool] = useLocal(db.pool)
  const [hit, setHit] = useLocal(Math.round(db.cacheHit * 100))
  const [p, u] = fmtMs(db.p99)
  return (
    <Card className="lg:col-span-2">
      <CardHeader>
        <CardTitle>Database</CardTitle>
        <CardDescription>Shared by every pod. Requests that miss the cache run a query; queries beyond the pool wait for a connection.</CardDescription>
        <CardAction>
          {db.slow ? (
            <Badge variant="destructive">Degraded</Badge>
          ) : snap.migration?.locked ? (
            <Badge variant="destructive">Table locked</Badge>
          ) : (
            <Badge variant="outline" className="text-success">
              Healthy
            </Badge>
          )}
        </CardAction>
      </CardHeader>
      <CardContent className="grid gap-6 md:grid-cols-2">
        <div className="flex flex-col gap-5">
          <Field label="Connection pool" value={`${pool}`} htmlFor="pool" hint="Max concurrent queries across all pods.">
            <Slider
              id="pool"
              min={10}
              max={300}
              step={10}
              value={[pool]}
              onValueChange={([x]) => {
                setPool(x)
                controller.setDb({ pool: x })
              }}
            />
          </Field>
          <Field label="Cache hit ratio" value={`${hit}%`} htmlFor="hit" hint="Share of requests served from cache without a query.">
            <Slider
              id="hit"
              min={0}
              max={95}
              step={5}
              value={[hit]}
              onValueChange={([x]) => {
                setHit(x)
                controller.setDb({ cacheHit: x / 100 })
              }}
            />
          </Field>
          <Button variant="outline" disabled={db.slow} onClick={() => controller.slowDb()}>
            <DatabaseZapIcon />
            {db.slow ? "Degraded for 15 s" : "Degrade the database for 15 s"}
          </Button>
        </div>
        <div className="flex flex-col gap-3">
          <div>
            <Row label="Connections in use">
              {db.active} of {db.pool}
            </Row>
            <MiniSeries get={() => controller.series.dbActive} height={44} max={db.pool} />
          </div>
          <div>
            <Row label="Waiting for a connection">
              <span className={db.waiting ? "text-destructive" : undefined}>{db.waiting}</span>
            </Row>
            <Row label="Query p99">
              {p} {u}
            </Row>
            <MiniSeries get={() => controller.series.dbP99} height={44} tone="warning" />
          </div>
        </div>
      </CardContent>
    </Card>
  )
}

export function ResiliencePage() {
  return (
    <div className="flex flex-col gap-4">
      <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-4">
        <RetriesCard />
        <OutlierCard />
        <RateLimitCard />
        <SheddingCard />
      </div>
      <div className="grid gap-4 lg:grid-cols-3">
        <DatabaseCard />
        <CodesCard />
      </div>
      <LatencyCard height={170} />
    </div>
  )
}
