import { isValidElement, type ReactElement, type ReactNode, useContext, useMemo } from "react"
import ReactMarkdown, { type Components } from "react-markdown"
import remarkGfm from "remark-gfm"

import { cn } from "@/lib/utils"
import { useScrollable } from "@/lib/use-scrollable"
import { CodeBlock } from "./code-block"
import { ModuleLinksContext, remarkModuleLinks } from "./module-links"

/**
 * A markdown table, in a wrapper that scrolls when the table is wider than the column it sits in.
 *
 * A named component rather than an inline renderer because it holds a hook. Cells are not
 * focusable, so without the wrapper taking focus the columns past the edge cannot be reached.
 */
function MdTable({ children }: { children?: ReactNode }) {
  const scroll = useScrollable<HTMLDivElement>("Table", children)
  return (
    <div
      {...scroll}
      className="my-5 overflow-x-auto rounded-lg border focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      <table className="w-full border-collapse text-sm">{children}</table>
    </div>
  )
}

const slug = (children: ReactNode) =>
  String(Array.isArray(children) ? children.join("") : children)
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "")

const components: Components = {
  h2: ({ children }) => (
    <h2 id={slug(children)} className="mt-10 mb-3 scroll-mt-20 text-xl font-semibold tracking-tight first:mt-0">
      {children}
    </h2>
  ),
  h3: ({ children }) => (
    <h3 id={slug(children)} className="mt-8 mb-2 scroll-mt-20 text-base font-semibold first:mt-0">
      {children}
    </h3>
  ),
  h4: ({ children }) => <h4 className="mt-6 mb-2 text-sm font-semibold">{children}</h4>,
  p: ({ children }) => <p className="my-3 leading-7 first:mt-0 last:mb-0">{children}</p>,
  ul: ({ children }) => <ul className="my-3 ms-5 list-disc space-y-1.5 leading-7 marker:text-muted-foreground">{children}</ul>,
  ol: ({ children }) => <ol className="my-3 ms-5 list-decimal space-y-1.5 leading-7 marker:text-muted-foreground">{children}</ol>,
  li: ({ children }) => <li className="ps-1">{children}</li>,
  a: ({ href = "", children }) => {
    const external = /^https?:/.test(href)
    return (
      <a
        href={href}
        target={external ? "_blank" : undefined}
        rel={external ? "noreferrer" : undefined}
        className="font-medium underline decoration-muted-foreground/40 underline-offset-4 transition-colors hover:decoration-foreground"
      >
        {children}
      </a>
    )
  },
  blockquote: ({ children }) => <blockquote className="my-4 border-s-2 ps-4 text-muted-foreground">{children}</blockquote>,
  hr: () => <hr className="my-8" />,
  table: MdTable,
  thead: ({ children }) => <thead className="bg-muted/50">{children}</thead>,
  th: ({ children }) => <th className="border-b px-3 py-2 text-start font-semibold whitespace-nowrap">{children}</th>,
  td: ({ children }) => <td className="border-b px-3 py-2 align-top [tr:last-child_&]:border-0">{children}</td>,
  code: ({ children, className }) => (
    // short snippets such as -f or --set never split at a hyphen; long ones may still wrap
    <code
      className={cn(
        "rounded-md border bg-muted/60 px-1.5 py-0.5 font-mono text-[0.86em] font-medium break-words",
        typeof children === "string" && children.length <= 24 && "whitespace-nowrap",
        className,
      )}
    >
      {children}
    </code>
  ),
  pre: ({ children, node }) => {
    const code = isValidElement(children) ? (children as ReactElement<{ className?: string; children?: ReactNode }>) : null
    const lang = /language-([\w-]+)/.exec(code?.props.className ?? "")?.[1] ?? ""
    const text = String(code?.props.children ?? "").replace(/\n$/, "")
    // the fence info after the language, as in ```sh node=2 or ```rego title="Dockerfile.rego"
    const meta = (node?.children?.[0] as { data?: { meta?: string } } | undefined)?.data?.meta ?? ""
    const on = /\bnode=(\d+)\b/.exec(meta)?.[1]
    const title = /\btitle="([^"]+)"/.exec(meta)?.[1]
    return <CodeBlock code={text} lang={lang} title={title} node={on ? Number(on) : undefined} />
  },
}

/** GitHub flavored, and "Module N" as a link where the page allows it */
function usePlugins(plain = false) {
  const context = useContext(ModuleLinksContext)
  const links = plain ? null : context
  return useMemo(() => (links ? [remarkGfm, remarkModuleLinks(links)] : [remarkGfm]), [links])
}

/** lesson Markdown (GitHub flavored), with runnable shell blocks and console sessions */
export function Markdown({ children, className }: { children: string; className?: string }) {
  const plugins = usePlugins()
  return (
    <div className={cn("prose-lesson text-[15px] text-foreground/90", className)}>
      <ReactMarkdown remarkPlugins={plugins} components={components}>
        {children}
      </ReactMarkdown>
    </div>
  )
}

/** one-line Markdown for questions and titles: no wrapping paragraph. `nested` when it sits in a link or button, which a link must not */
export function InlineMarkdown({ children, className, nested }: { children: string; className?: string; nested?: boolean }) {
  const plugins = usePlugins(nested)
  return (
    <span className={cn("prose-lesson", className)}>
      <ReactMarkdown remarkPlugins={plugins} components={{ ...components, p: ({ children }) => <>{children}</> }}>
        {children}
      </ReactMarkdown>
    </span>
  )
}
