import type { ComponentType } from "react"

import { ToolchainMap } from "./toolchain"

/**
 * The diagrams lessons can show with a ```diagram <name>``` block. Add a component here and
 * its name to names.json; the building blocks are in @switchyard/diagrams.
 */
export const DIAGRAMS: Record<string, ComponentType<{ caption?: string }>> = {
  "toolchain-map": ToolchainMap,
}
