import { ArrowLeftIcon, GraduationCapIcon } from "lucide-react"

import { Logo } from "@/app/logo"
import { clock } from "@/dashboard/common"
import { cn } from "@/lib/utils"
import { useSimSnapshot } from "@/sim/controller"
import {
  Sidebar,
  SidebarContent,
  SidebarFooter,
  SidebarGroup,
  SidebarGroupContent,
  SidebarGroupLabel,
  SidebarHeader,
  SidebarMenu,
  SidebarMenuBadge,
  SidebarMenuButton,
  SidebarMenuItem,
  SidebarRail,
} from "@/ui/sidebar"
import { PAGES, type PageId } from "./pages"

export function SimSidebar({ page }: { page: PageId }) {
  const snap = useSimSnapshot()
  const readyNodes = snap.nodes.filter((n) => n.ready).length
  return (
    <Sidebar collapsible="icon">
      <SidebarHeader>
        <SidebarMenu>
          <SidebarMenuItem>
            <SidebarMenuButton size="lg" asChild>
              <a href="#/sim/overview">
                <Logo className="size-8" />
                <div className="grid min-w-0 leading-tight">
                  <span className="truncate font-semibold">Cloud simulator</span>
                  <span className="truncate text-xs text-muted-foreground">prod · eu-central-1</span>
                </div>
              </a>
            </SidebarMenuButton>
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarHeader>
      <SidebarContent>
        <SidebarGroup>
          <SidebarGroupLabel>Platform</SidebarGroupLabel>
          <SidebarGroupContent>
            <SidebarMenu>
              {PAGES.map((p) => {
                const badge =
                  p.id === "deployments" && snap.rollout && ["progressing", "analyzing", "paused"].includes(snap.rollout.state)
                    ? "live"
                    : p.id === "cluster" && (snap.downZones.length || readyNodes < snap.nodes.length)
                      ? "!"
                      : null
                return (
                  <SidebarMenuItem key={p.id}>
                    <SidebarMenuButton asChild isActive={p.id === page} tooltip={p.label}>
                      <a href={`#/sim/${p.id}`}>
                        <p.icon />
                        <span>{p.label}</span>
                      </a>
                    </SidebarMenuButton>
                    {badge && (
                      <SidebarMenuBadge>
                        <span className={cn("size-1.5 rounded-full", badge === "live" ? "animate-pulse bg-warning" : "bg-destructive")} />
                      </SidebarMenuBadge>
                    )}
                  </SidebarMenuItem>
                )
              })}
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
        <SidebarGroup className="mt-auto">
          <SidebarGroupContent>
            <SidebarMenu>
              <SidebarMenuItem>
                <SidebarMenuButton asChild tooltip="Back to Learn">
                  <a href="#/">
                    <ArrowLeftIcon />
                    <span>Back to Learn</span>
                  </a>
                </SidebarMenuButton>
              </SidebarMenuItem>
              <SidebarMenuItem>
                <SidebarMenuButton asChild tooltip="Docker course">
                  <a href="#/learn/docker">
                    <GraduationCapIcon />
                    <span>Docker course</span>
                  </a>
                </SidebarMenuButton>
              </SidebarMenuItem>
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
      </SidebarContent>
      <SidebarFooter className="gap-3 border-t p-4 text-xs group-data-[collapsible=icon]:hidden">
        <div className="flex items-center justify-between">
          <span className="inline-flex items-center gap-2 font-medium">
            <span className="relative flex size-2">
              {snap.running && <span className="absolute inline-flex size-full animate-ping rounded-full bg-success opacity-60" />}
              <span className={cn("relative inline-flex size-2 rounded-full", snap.running ? "bg-success" : "bg-muted-foreground")} />
            </span>
            {snap.running ? "Live" : "Paused"}
          </span>
          <span className="font-mono text-muted-foreground tabular-nums">{clock(snap.t)}</span>
        </div>
        <div className="grid grid-cols-3 gap-2 text-center">
          <div className="rounded-md bg-sidebar-accent px-1 py-1.5">
            <div className="font-semibold tabular-nums">
              {readyNodes}/{snap.nodes.length}
            </div>
            <div className="text-muted-foreground">nodes</div>
          </div>
          <div className="rounded-md bg-sidebar-accent px-1 py-1.5">
            <div className="font-semibold tabular-nums">
              {snap.ready}/{snap.desired}
            </div>
            <div className="text-muted-foreground">pods</div>
          </div>
          <div className="rounded-md bg-sidebar-accent px-1 py-1.5">
            <div className="font-semibold tabular-nums">${snap.costPerHour.toFixed(2)}</div>
            <div className="text-muted-foreground">per h</div>
          </div>
        </div>
      </SidebarFooter>
      <SidebarRail />
    </Sidebar>
  )
}
