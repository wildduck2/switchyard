/** diagram names lessons may use in ```diagram fences; checked at build time */
export const DIAGRAM_NAMES = [
  "container-vs-vm",
  "client-daemon",
  "image-layers",
  "image-reference",
  "docker-run-steps",
  "container-lifecycle",
  "port-publishing",
  "logs-and-exec",
  "entrypoint-and-cmd",
  "env-precedence",
  "restart-policies",
  "resource-limits",
  "image-anatomy",
  "push-pull",
  "commit-snapshot",
  "build-flow",
  "build-cache",
  "buildx-builders",
  "multi-stage",
  "build-mounts",
  "exporters",
  "writable-layer",
  "mount-types",
  "volume-backup",
] as const

export type DiagramName = (typeof DIAGRAM_NAMES)[number]
