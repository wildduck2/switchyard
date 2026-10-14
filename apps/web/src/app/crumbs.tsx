import { Fragment } from "react"

import type { Route } from "@/app/router"
import { cn } from "@/lib/utils"
import { Breadcrumb, BreadcrumbItem, BreadcrumbLink, BreadcrumbList, BreadcrumbPage, BreadcrumbSeparator } from "@/ui/breadcrumb"
import { getCourse, moduleNumber } from "@/content"

/** where the page sits: course, module, lesson */
export function Crumbs({ route }: { route: Route }) {
  const items: { label: string; href?: string }[] = []
  if (route.page === "catalog") items.push({ label: "Catalog" })
  if (route.page === "sandbox") items.push({ label: "Sandbox" })
  if (route.page === "progress") items.push({ label: "Progress" })
  if (route.page === "review") items.push({ label: "Review" })
  if ("course" in route) {
    const c = getCourse(route.course)
    items.push({ label: c?.title ?? route.course, href: route.page === "course" ? undefined : `#/learn/${route.course}` })
    if (route.page === "resources") items.push({ label: "Resources" })
    if ("module" in route && c) {
      const m = c.modules.find((x) => x.id === route.module)
      items.push({
        label: `Module ${moduleNumber(c, route.module)}${m ? `: ${m.title}` : ""}`,
        href: route.page === "module" ? undefined : `#/learn/${c.id}/${route.module}`,
      })
      if (route.page === "lesson") items.push({ label: m?.lessons.find((l) => l.id === route.lesson)?.title ?? route.lesson })
      if (route.page === "exam") items.push({ label: "Exam" })
    }
  }
  return (
    <Breadcrumb className="min-w-0">
      <BreadcrumbList className="flex-nowrap">
        {items.map((it, i) => (
          <Fragment key={i}>
            {i > 0 && <BreadcrumbSeparator className="hidden md:block" />}
            <BreadcrumbItem className={cn("min-w-0", i < items.length - 1 && "hidden md:inline-flex")}>
              {it.href ? (
                <BreadcrumbLink href={it.href} className="truncate">
                  {it.label}
                </BreadcrumbLink>
              ) : (
                <BreadcrumbPage className="truncate">{it.label}</BreadcrumbPage>
              )}
            </BreadcrumbItem>
          </Fragment>
        ))}
      </BreadcrumbList>
    </Breadcrumb>
  )
}
