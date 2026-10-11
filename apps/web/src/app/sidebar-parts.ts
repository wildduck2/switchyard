/** a course's modules as the sidebar groups them, by the part each one belongs to */
export interface PartGroupLike {
  part?: string
  modules: { module: { id: string } }[]
}

/**
 * The part the sidebar opens: the one holding the module on screen, else the first. A course
 * without parts has nothing to open.
 */
export function partToOpen(groups: PartGroupLike[], moduleId: string | null): string | null {
  const holding = moduleId ? groups.find((g) => g.modules.some((m) => m.module.id === moduleId)) : undefined
  return (holding ?? groups[0])?.part ?? null
}
