import { isValidElement, type ReactElement, type ReactNode, useContext, useMemo } from "react"
import ReactMarkdown, { type Components } from "react-markdown"
import remarkGfm from "remark-gfm"
import type { PluggableList } from "unified"

import { cn } from "@/lib/utils"
import { useScrollable } from "@/lib/use-scrollable"
import { useStudyHighlights } from "@/study/highlights/context"
import { rehypeHighlights } from "@/study/highlights/mark-plugin"
import { CodeBlock } from "./code-block"
import { headingId } from "./heading-id"
import { ModuleLinksContext, remarkModuleLinks } from "./module-links"

/**
 * A markdown table, in a wrapper that scrolls when the table is wider than the column it sits in.
 *
 * duck-ui's table, with one change: its cells do not wrap, and here a cell can hold a sentence
 * or several, so they wrap as text does. A named component rather than an inline renderer
 * because it holds a hook. Cells are not focusable, so without the wrapper taking focus the
 * columns past the edge cannot be reached.
 */
function MdTable({ children }: { children?: ReactNode }) {
  const scroll = useScrollable<HTMLDivElement>("Table", children)
  return (
    <div
      {...scroll}
      className="my-6 w-full overflow-x-auto rounded-lg border focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      <table className="relative w-full border-none text-sm [&_tbody_tr:last-child]:border-b-0">{children}</table>
    </div>
  )
}

/**
 * The elements a lesson's Markdown renders to: duck-ui's MDX components
 * (@gentleduck/docs mdx-components/typography.tsx and mdx-components-base.tsx), on this page's
 * hash routes. Weights and the code typeface come from the rules in index.css.
 */
const components: Components = {
  h2: ({ node, children }) => (
    <h2 id={headingId(node)} className="mt-12 scroll-m-20 border-b pb-2 text-xl font-semibold tracking-tight first:mt-0 sm:text-2xl">
      {children}
    </h2>
  ),
  h3: ({ node, children }) => (
    <h3 id={headingId(node)} className="mt-8 scroll-m-20 text-lg font-semibold tracking-tight sm:text-xl">
      {children}
    </h3>
  ),
  h4: ({ node, children }) => (
    <h4 id={headingId(node)} className="mt-8 scroll-m-20 text-base font-semibold tracking-tight sm:text-lg">
      {children}
    </h4>
  ),
  p: ({ children }) => <p className="leading-7 [&:not(:first-child)]:mt-6">{children}</p>,
  ul: ({ children }) => <ul className="my-6 ms-6 flex list-disc flex-col gap-2">{children}</ul>,
  ol: ({ children, start }) => (
    <ol start={start} className="my-6 ms-7 flex list-decimal flex-col gap-2">
      {children}
    </ol>
  ),
  li: ({ children }) => <li>{children}</li>,
  a: ({ href = "", children }) => {
    const external = /^https?:/.test(href)
    return (
      <a href={href} target={external ? "_blank" : undefined} rel={external ? "noreferrer" : undefined} className="font-medium underline underline-offset-4">
        {children}
      </a>
    )
  },
  strong: ({ children }) => <strong className="font-semibold">{children}</strong>,
  em: ({ children }) => <em className="italic">{children}</em>,
  blockquote: ({ children }) => <blockquote className="mt-6 border-s-2 ps-6 italic">{children}</blockquote>,
  hr: () => <hr className="my-4 md:my-8" />,
  img: ({ src, alt }) => <img src={typeof src === "string" ? src : undefined} alt={alt ?? ""} className="rounded-md" />,
  table: MdTable,
  tr: ({ children }) => <tr className="m-0 border-b">{children}</tr>,
  th: ({ children, style }) => (
    <th scope="col" style={style} className="px-4 py-2 text-start font-bold">
      {children}
    </th>
  ),
  td: ({ children, style }) => (
    <td style={style} className="px-4 py-2 text-start align-top">
      {children}
    </td>
  ),
  code: ({ children, className }) => (
    // short snippets such as -f or --set never split at a hyphen; long ones may still wrap
    <code
      className={cn(
        "relative rounded-sm bg-muted px-[0.3rem] py-[0.2rem] font-mono text-[0.875em] break-words",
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
    // the fence info after the language, as in ```sh runnable node=2 or ```rego title="Dockerfile.rego"
    const meta = (node?.children?.[0] as { data?: { meta?: string } } | undefined)?.data?.meta ?? ""
    const on = /\bnode=(\d+)\b/.exec(meta)?.[1]
    const title = /\btitle="([^"]+)"/.exec(meta)?.[1]
    // a Run button only where the fence asks for one: ```sh runnable, ```console runnable
    const runnable = /(^|\s)runnable(\s|$)/.test(meta.replace(/\btitle="[^"]*"/, ""))
    return <CodeBlock code={text} lang={lang} title={title} runnable={runnable} node={on ? Number(on) : undefined} />
  },
}

/** GitHub flavored, and "Module N" as a link where the page allows it */
function usePlugins(plain = false) {
  const context = useContext(ModuleLinksContext)
  const links = plain ? null : context
  return useMemo(() => (links ? [remarkGfm, remarkModuleLinks(links)] : [remarkGfm]), [links])
}

/** lesson Markdown (GitHub flavored), with shell blocks and console sessions that run where their fence says `runnable` */
export function Markdown({ children, className }: { children: string; className?: string }) {
  const plugins = usePlugins()
  const anchors = useStudyHighlights()
  // only a lesson with saved highlights pays for the rehype pass; everywhere else it is left off
  const rehypePlugins = useMemo<PluggableList | undefined>(() => (anchors.length ? [[rehypeHighlights, anchors]] : undefined), [anchors])
  return (
    <div className={cn("prose-lesson", className)}>
      <ReactMarkdown remarkPlugins={plugins} rehypePlugins={rehypePlugins} components={components}>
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
