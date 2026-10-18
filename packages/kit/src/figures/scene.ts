import { ContentError } from "../compiler/errors"

/** A deliberately small, portable subset of native Excalidraw elements. */
export type SceneElement = {
  id: string
  type: "rectangle" | "ellipse" | "diamond" | "text" | "line" | "arrow" | "freedraw"
  x: number
  y: number
  width: number
  height: number
  angle: number
  strokeColor: string
  backgroundColor: string
  fillStyle: "solid" | "hachure" | "cross-hatch" | "zigzag"
  strokeWidth: number
  strokeStyle: "solid" | "dashed" | "dotted"
  roughness: number
  opacity: number
  seed: number
  isDeleted: boolean
  roundness: { type: number; value?: number } | null
  text?: string
  fontSize?: number
  fontFamily?: number
  textAlign?: "left" | "center" | "right"
  lineHeight?: number
  points?: [number, number][]
  startArrowhead?: string | null
  endArrowhead?: string | null
  customData?: Record<string, unknown>
  [key: string]: unknown
}
export type FigureMetadata = {
  id: string
  width: number
  height: number
  alt: string
  palette?: Record<string, string>
}
export type Scene = {
  type: "excalidraw"
  version: 2
  source: string
  elements: SceneElement[]
  appState: Record<string, unknown>
  files: Record<string, unknown>
  customData: { switchyard: FigureMetadata }
}

const supported = new Set(["rectangle", "ellipse", "diamond", "text", "line", "arrow", "freedraw"])
const arrowheads = new Set([
  null,
  undefined,
  "arrow",
  "triangle",
  "triangle_outline",
  "bar",
  "dot",
  "circle",
  "circle_outline",
  "diamond",
  "diamond_outline",
  "crowfoot_one",
  "crowfoot_many",
  "crowfoot_one_or_many",
])
const record = (value: unknown): value is Record<string, unknown> => value !== null && typeof value === "object" && !Array.isArray(value)
const finite = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value)
export const validColor = (value: unknown): value is string =>
  typeof value === "string" && /^(?:transparent|#[0-9a-fA-F]{3,8})$/.test(value) && (value === "transparent" || [4, 5, 7, 9].includes(value.length))

/** Metadata is duplicated on the first element because Excalidraw Save As keeps element customData. */
export function parseScene(text: string, file: string): Scene {
  const fail = (message: string): never => {
    throw new ContentError(file, null, message)
  }
  let value: unknown
  try {
    value = JSON.parse(text)
  } catch {
    return fail("Invalid Excalidraw JSON")
  }
  if (!record(value) || value.type !== "excalidraw" || value.version !== 2 || !Array.isArray(value.elements))
    return fail("Expected an Excalidraw v2 scene with elements")
  if (typeof value.source !== "string" || !value.source || !record(value.appState) || !record(value.files))
    return fail("Expected source, appState and files in the Excalidraw scene")
  const metadata =
    (record(value.customData) ? value.customData.switchyard : undefined) ??
    value.elements.map((element: unknown) => (record(element) && record(element.customData) ? element.customData.switchyard : undefined)).find(Boolean)
  if (!record(metadata) || typeof metadata.id !== "string" || !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(metadata.id))
    return fail("Missing or invalid switchyard figure id")
  if (!finite(metadata.width) || metadata.width <= 0 || !finite(metadata.height) || metadata.height <= 0)
    return fail("Figure width and height must be positive finite numbers")
  if (typeof metadata.alt !== "string" || !metadata.alt.trim()) return fail("Figure alt text must not be empty")
  if (
    metadata.palette !== undefined &&
    (!record(metadata.palette) || Object.entries(metadata.palette).some(([light, dark]) => !validColor(light) || !validColor(dark)))
  )
    return fail("Invalid figure theme palette")
  const ids = new Set<string>()
  for (const element of value.elements) {
    if (!record(element) || typeof element.id !== "string" || !element.id || ids.has(element.id)) return fail("Every figure element needs a unique id")
    ids.add(element.id)
    if (element.isDeleted === true) continue
    if (!supported.has(String(element.type))) return fail(`Unsupported figure element type: ${element.type}`)
    for (const key of ["x", "y", "width", "height", "angle", "strokeWidth", "roughness", "opacity", "seed"]) {
      if (!finite(element[key])) return fail(`Element ${element.id}: ${key} must be a finite number`)
    }
    if (
      Number(element.width) < 0 ||
      Number(element.height) < 0 ||
      Number(element.strokeWidth) < 0 ||
      Number(element.roughness) < 0 ||
      Number(element.opacity) < 0 ||
      Number(element.opacity) > 100
    )
      return fail(`Element ${element.id}: invalid dimensions or stroke settings`)
    if (!validColor(element.strokeColor) || !validColor(element.backgroundColor)) return fail(`Element ${element.id}: colors must be hex colors or transparent`)
    if (
      !["solid", "hachure", "cross-hatch", "zigzag"].includes(String(element.fillStyle)) ||
      !["solid", "dashed", "dotted"].includes(String(element.strokeStyle))
    )
      return fail(`Element ${element.id}: unsupported fill or stroke style`)
    if (
      element.roundness != null &&
      (!record(element.roundness) || !finite(element.roundness.type) || (element.roundness.value !== undefined && !finite(element.roundness.value)))
    )
      return fail(`Element ${element.id}: invalid roundness`)
    if (
      element.type === "text" &&
      (typeof element.text !== "string" ||
        !finite(element.fontSize) ||
        element.fontSize <= 0 ||
        !["left", "center", "right"].includes(String(element.textAlign)) ||
        !finite(element.lineHeight) ||
        element.lineHeight <= 0)
    )
      return fail(`Element ${element.id}: invalid text layout`)
    if (["line", "arrow", "freedraw"].includes(String(element.type))) {
      if (
        !Array.isArray(element.points) ||
        element.points.length < 2 ||
        element.points.some((point: unknown) => !Array.isArray(point) || point.length !== 2 || !point.every(finite))
      )
        return fail(`Element ${element.id}: expected at least two finite points`)
      if (!arrowheads.has(element.startArrowhead as string | null | undefined) || !arrowheads.has(element.endArrowhead as string | null | undefined))
        return fail(`Element ${element.id}: unsupported arrowhead`)
      if (element.elbowed === true) return fail(`Element ${element.id}: elbowed editor routing is unsupported; use a regular multi-point arrow`)
    }
  }
  return { ...value, customData: { switchyard: metadata } } as Scene
}
