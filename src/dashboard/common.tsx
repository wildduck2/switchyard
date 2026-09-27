import { MinusIcon, PlusIcon } from "lucide-react"
import type { ReactNode } from "react"

import { Button } from "@/ui/button"
import { Card } from "@/ui/card"
import { Progress } from "@/ui/progress"
import { cn } from "@/lib/utils"
import { PREWARM } from "@/sim/constants"
import type { PodState } from "@/sim/types"

/** sim time as mm:ss since the scenario started */
export function clock(t: number) {
  const s = Math.max(0, Math.floor((t - PREWARM) / 1000))
  return `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`
}

export function StatCard({
  title,
  icon,
  children,
  delay = 0,
  className,
}: {
  title: string
  icon?: ReactNode
  children: ReactNode
  delay?: number
  className?: string
}) {
  return (
    <Card className={cn("gap-0 px-5 pt-4 pb-3", className)} style={{ animationDelay: `${delay}ms` }}>
      <div className="flex items-center justify-between text-muted-foreground">
        <span className="text-sm font-medium">{title}</span>
        {icon && <span className="[&_svg]:size-4">{icon}</span>}
      </div>
      {children}
    </Card>
  )
}

export function Value({ children, bad, className }: { children: ReactNode; bad?: boolean; className?: string }) {
  return (
    <div
      className={cn(
        "mt-1 text-[26px] leading-tight font-semibold tracking-tight tabular-nums transition-colors duration-300",
        bad && "text-destructive",
        className,
      )}
    >
      {children}
    </div>
  )
}

export const Unit = ({ children }: { children: ReactNode }) => <small className="ml-1 text-[13px] font-medium text-muted-foreground">{children}</small>

export function Hint({ children, className }: { children: ReactNode; className?: string }) {
  return <p className={cn("text-xs leading-relaxed text-muted-foreground", className)}>{children}</p>
}

export function Field({
  label,
  htmlFor,
  value,
  hint,
  children,
  className,
}: {
  label: ReactNode
  htmlFor?: string
  value?: ReactNode
  hint?: ReactNode
  children: ReactNode
  className?: string
}) {
  return (
    <div className={cn("flex flex-col gap-2.5", className)}>
      <div className="flex items-baseline justify-between gap-2">
        <label htmlFor={htmlFor} className="text-sm font-medium">
          {label}
        </label>
        {value !== undefined && <output className="text-sm font-medium tabular-nums">{value}</output>}
      </div>
      {children}
      {hint && <Hint>{hint}</Hint>}
    </div>
  )
}

export function Stepper({
  value,
  min,
  max,
  onChange,
  label,
}: {
  value: number
  min: number
  max: number
  onChange: (v: number) => void
  label: string
}) {
  return (
    <div className="inline-flex items-center gap-2" role="group" aria-label={label}>
      <Button variant="outline" size="icon-sm" onClick={() => onChange(Math.max(min, value - 1))} disabled={value <= min} aria-label={`Decrease ${label}`}>
        <MinusIcon />
      </Button>
      <output className="min-w-6 text-center font-semibold tabular-nums">{value}</output>
      <Button variant="outline" size="icon-sm" onClick={() => onChange(Math.min(max, value + 1))} disabled={value >= max} aria-label={`Increase ${label}`}>
        <PlusIcon />
      </Button>
    </div>
  )
}

export const TONE = {
  default: "bg-primary",
  warning: "bg-warning",
  destructive: "bg-destructive",
  muted: "bg-primary/30",
} as const

export function Meter({ value, text, tone, width = "w-12" }: { value: number; text: string; tone?: "warning" | "destructive"; width?: string }) {
  return (
    <div className="flex items-center gap-2">
      <Progress value={value * 100} indicatorClassName={TONE[tone ?? "default"]} className={cn("h-1.5", width)} />
      <span className="min-w-11 text-[13px] text-muted-foreground tabular-nums">{text}</span>
    </div>
  )
}

export function Row({ label, children }: { label: ReactNode; children: ReactNode }) {
  return (
    <div className="flex items-center justify-between gap-3 py-1.5 text-sm">
      <span className="text-muted-foreground">{label}</span>
      <span className="font-medium tabular-nums">{children}</span>
    </div>
  )
}

export const POD_STATE: Record<PodState, { label: string; dot: string; variant: "outline" | "destructive" | "secondary" }> = {
  running: { label: "Running", dot: "bg-success", variant: "outline" },
  starting: { label: "Starting", dot: "bg-warning animate-pulse", variant: "outline" },
  pending: { label: "Pending", dot: "bg-muted-foreground", variant: "secondary" },
  standby: { label: "Standby", dot: "bg-muted-foreground", variant: "outline" },
  oom: { label: "OOMKilled", dot: "bg-destructive", variant: "destructive" },
  error: { label: "Crashed", dot: "bg-destructive", variant: "destructive" },
  lost: { label: "Node lost", dot: "bg-destructive", variant: "destructive" },
  terminating: { label: "Terminating", dot: "bg-muted-foreground", variant: "outline" },
}

export const podColor = (slot: number) => `var(--pod-${(slot % 16) + 1})`
