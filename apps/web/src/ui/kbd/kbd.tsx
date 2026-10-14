import { cn } from "@gentleduck/libs/cn"
import * as React from "react"

/** duck-ui's Kbd (@gentleduck/registry-ui/kbd): a key, as a small muted cap */
const Kbd = React.forwardRef<HTMLElement, React.ComponentPropsWithoutRef<"kbd">>(({ className, ...props }, ref) => (
  <kbd
    ref={ref}
    data-slot="kbd"
    className={cn(
      "pointer-events-none inline-flex h-5 w-fit min-w-5 select-none items-center justify-center gap-1 rounded-sm bg-muted px-1 font-medium font-sans text-muted-foreground text-xs",
      "[&_svg:not([class*='size-'])]:size-3",
      className,
    )}
    {...props}
  />
))
Kbd.displayName = "Kbd"

export { Kbd }
