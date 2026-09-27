import { cn } from "@/lib/utils"

export function Logo({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 32 32" className={cn("size-8 shrink-0", className)} aria-hidden>
      <rect width="32" height="32" rx="8" className="fill-primary" />
      <circle cx="10" cy="16" r="3.5" className="fill-primary-foreground" />
      <path d="M13.5 16H17M17 16l5-6M17 16h5M17 16l5 6" className="stroke-primary-foreground" strokeWidth="2" strokeLinecap="round" fill="none" />
    </svg>
  )
}
