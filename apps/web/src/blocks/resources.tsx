import {
  BookIcon,
  BookMarkedIcon,
  BookOpenIcon,
  CirclePlayIcon,
  CompassIcon,
  ExternalLinkIcon,
  FileCodeIcon,
  FlaskConicalIcon,
  type LucideIcon,
  NewspaperIcon,
  ScrollTextIcon,
  WrenchIcon,
} from "lucide-react"

import { cn } from "@/lib/utils"
import type { Resource, ResourceKind, Source } from "@switchyard/kit/types"
import { InlineMarkdown } from "./markdown"

export const KINDS: Record<ResourceKind, { label: string; plural: string; icon: LucideIcon }> = {
  docs: { label: "Docs", plural: "Docs", icon: BookOpenIcon },
  reference: { label: "Reference", plural: "Reference", icon: FileCodeIcon },
  guide: { label: "Guide", plural: "Guides", icon: CompassIcon },
  article: { label: "Article", plural: "Articles", icon: NewspaperIcon },
  video: { label: "Video", plural: "Videos", icon: CirclePlayIcon },
  lab: { label: "Hands-on lab", plural: "Labs", icon: FlaskConicalIcon },
  spec: { label: "Specification", plural: "Specs", icon: ScrollTextIcon },
  tool: { label: "Tool", plural: "Tools", icon: WrenchIcon },
  book: { label: "Book", plural: "Books", icon: BookIcon },
}

export function domain(url: string) {
  try {
    return new URL(url).hostname.replace(/^www\./, "")
  } catch {
    return url
  }
}

/** one "go further" link: kind icon, title, site and a one-line note */
export function ResourceRow({ r, context, className }: { r: Resource; context?: React.ReactNode; className?: string }) {
  const k = KINDS[r.kind]
  return (
    <a
      href={r.url}
      target="_blank"
      rel="noreferrer"
      className={cn("group flex gap-3 rounded-lg border bg-card px-4 py-3 transition-colors hover:border-foreground/20 hover:bg-accent/40", className)}
    >
      <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-md border bg-muted/50 text-muted-foreground transition-colors group-hover:text-foreground">
        <k.icon className="size-4" />
      </span>
      <span className="flex min-w-0 flex-1 flex-col gap-0.5">
        <span className="flex items-baseline gap-2">
          <span className="font-medium leading-snug text-pretty">{r.title}</span>
          <ExternalLinkIcon className="size-3 shrink-0 translate-y-px text-muted-foreground opacity-0 transition-opacity group-hover:opacity-100" />
        </span>
        <span className="text-xs text-muted-foreground">
          {k.label} · {domain(r.url)}
          {context && <> · {context}</>}
        </span>
        {r.note && (
          <InlineMarkdown nested className="mt-1 block text-sm leading-[1.55] text-muted-foreground">
            {r.note}
          </InlineMarkdown>
        )}
      </span>
    </a>
  )
}

/** the end of a lesson: the docs it is built on, then links to go further */
export function LessonResources({ sources, resources, moduleHref }: { sources: Source[]; resources: Resource[]; moduleHref?: string }) {
  if (!sources.length && !resources.length) return null
  return (
    <section className="flex flex-col gap-5 border-t pt-8" aria-labelledby="resources-heading">
      <div className="flex items-end justify-between gap-3">
        <div>
          <h2 id="resources-heading" className="text-lg font-semibold tracking-tight">
            Resources
          </h2>
          <p className="text-sm text-muted-foreground">Where this lesson comes from, and where to go next.</p>
        </div>
        {moduleHref && (
          <a href={moduleHref} className="shrink-0 text-sm text-muted-foreground underline-offset-4 hover:text-foreground hover:underline">
            All resources
          </a>
        )}
      </div>

      {sources.length > 0 && (
        <div className="flex flex-col gap-2">
          <h3 className="flex items-center gap-2 text-xs font-semibold tracking-wide text-muted-foreground uppercase">
            <BookMarkedIcon className="size-3.5" />
            Built on the Docker docs
          </h3>
          <ul className="grid gap-x-6 gap-y-1.5 text-sm sm:grid-cols-2">
            {sources.map((s) => (
              <li key={s.url} className="min-w-0">
                <a
                  href={s.url}
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex max-w-full items-center gap-1.5 text-muted-foreground underline-offset-4 hover:text-foreground hover:underline"
                >
                  <span className="truncate">{s.title}</span>
                  <ExternalLinkIcon className="size-3 shrink-0" />
                </a>
              </li>
            ))}
          </ul>
        </div>
      )}

      {resources.length > 0 && (
        <div className="flex flex-col gap-2">
          <h3 className="flex items-center gap-2 text-xs font-semibold tracking-wide text-muted-foreground uppercase">
            <CompassIcon className="size-3.5" />
            Go further
          </h3>
          <div className="grid gap-2">
            {resources.map((r) => (
              <ResourceRow key={r.url} r={r} />
            ))}
          </div>
        </div>
      )}
    </section>
  )
}
