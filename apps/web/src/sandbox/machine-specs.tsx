/** The running sandbox's facts as tiles and its nodes as a table, for the sandbox page's machine card. */
import type { NodeInfo } from "@switchyard/kit/protocol"
import type { LucideIcon } from "lucide-react"
import type { ReactNode } from "react"

import { cn } from "@/lib/utils"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/ui/table"
import { phaseTone, StateBadge } from "@/blocks/state-badge"

export interface Spec {
  icon: LucideIcon
  label: string
  value: ReactNode
  /** the icon tile's colours */
  tint: string
}

/** the facts, one to three a row by the card's width */
export function SpecGrid({ specs }: { specs: Spec[] }) {
  return (
    <div className="@container overflow-hidden rounded-lg border">
      {/* every tile draws its end and bottom edges, and the outer ones fall under the box's border,
          so a row that is not full still closes its last tile */}
      <dl className="-me-px -mb-px grid @md:grid-cols-2 @2xl:grid-cols-3">
        {specs.map((s) => (
          <div key={s.label} className="flex min-w-0 items-center gap-3 border-e border-b p-3">
            <div className={cn("flex size-9 shrink-0 items-center justify-center rounded-md", s.tint)}>
              <s.icon className="size-4" />
            </div>
            <div className="flex min-w-0 flex-col">
              <dt className="text-xs text-muted-foreground">{s.label}</dt>
              {/* wraps rather than cutting off: the last of the ports is as much the fact as the first */}
              <dd className="text-sm font-medium break-words">{s.value}</dd>
            </div>
          </div>
        ))}
      </dl>
    </div>
  )
}

const HEAD = "h-9 px-3 text-xs"
const CELL = "px-3 py-2"

/** the nodes, in a bordered box that scrolls sideways rather than widen the card */
export function NodesTable({ nodes }: { nodes: NodeInfo[] }) {
  return (
    <div className="overflow-hidden rounded-lg border">
      <Table className="whitespace-nowrap">
        <TableHeader className="bg-muted/50">
          <TableRow className="hover:bg-transparent">
            <TableHead className={HEAD}>Node</TableHead>
            <TableHead className={HEAD}>Container</TableHead>
            <TableHead className={HEAD}>State</TableHead>
            <TableHead className={HEAD}>Runs</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {nodes.map((n) => (
            <TableRow key={n.n}>
              <TableCell className={cn(CELL, "font-mono text-[13px] font-medium")}>node{n.n}</TableCell>
              <TableCell className={cn(CELL, "font-mono text-[13px] text-muted-foreground")}>{n.container}</TableCell>
              <TableCell className={CELL}>
                <StateBadge tone={phaseTone(n.phase)} className="capitalize">
                  {n.phase}
                </StateBadge>
              </TableCell>
              <TableCell className={cn(CELL, "text-muted-foreground")}>{n.engine ?? "starting"}</TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
    </div>
  )
}
