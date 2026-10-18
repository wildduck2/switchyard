import { parseScene, type FigureMetadata, type Scene, type SceneElement } from "../../../../packages/kit/src/figures/scene"

/** Only top-level fenced blocks count; longer example fences shield their contents. */
export function convertDiagramFences(markdown: string): { markdown: string; names: string[] } {
  let fence: { char: string; length: number } | undefined
  const names: string[] = []
  const lines = markdown.split(/(?<=\n)/)
  const output = lines.map((line) => {
    if (fence) {
      const close = line.match(/^ {0,3}(`{3,}|~{3,})[ \t]*(?:\r?\n)?$/)
      if (close && close[1][0] === fence.char && close[1].length >= fence.length) fence = undefined
      return line
    }
    const open = line.match(/^( {0,3})(`{3,}|~{3,})([^\r\n]*)/)
    if (!open || (open[2][0] === "`" && open[3].includes("`"))) return line
    fence = { char: open[2][0], length: open[2].length }
    const diagram = open[3].match(/^diagram[ \t]+([a-z0-9]+(?:-[a-z0-9]+)*)[ \t]*$/)
    if (!diagram) return line
    names.push(diagram[1])
    return line.replace(`${open[2]}diagram`, `${open[2]}figure`)
  })
  return { markdown: output.join(""), names }
}

const decode = (text: string) =>
  text.replace(/&(#x[\da-f]+|#\d+|amp|lt|gt|quot|apos|#x27);/gi, (_, entity: string) => {
    if (entity[0] === "#") return String.fromCodePoint(entity[1].toLowerCase() === "x" ? Number.parseInt(entity.slice(2), 16) : Number(entity.slice(1)))
    return { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" }[entity as "amp"] ?? _
  })
const tokens: Record<string, [string, string]> = {
  card: ["#ffffff", "#171717"],
  foreground: ["#18181b", "#fafafa"],
  border: ["#d4d4d8", "#52525b"],
  muted: ["#f4f4f5", "#27272a"],
  "muted-foreground": ["#71717a", "#a1a1aa"],
  primary: ["#18181b", "#fafafa"],
  "primary-foreground": ["#fafafa", "#18181b"],
  info: ["#2563eb", "#60a5fa"],
  success: ["#15803d", "#4ade80"],
  warning: ["#a16207", "#facc15"],
  destructive: ["#dc2626", "#f87171"],
}
const mix = (a: string, b: string, weight: number) =>
  `#${[1, 3, 5]
    .map((i) =>
      Math.round(Number.parseInt(a.slice(i, i + 2), 16) * weight + Number.parseInt(b.slice(i, i + 2), 16) * (1 - weight))
        .toString(16)
        .padStart(2, "0"),
    )
    .join("")}`
function resolveColor(source: string, palette: Record<string, string>): string {
  if (source === "none" || source === "transparent") return "transparent"
  let pair: [string, string] | undefined
  const mixed = source.match(/^\[color-mix\(in_oklab,var\(--([a-z-]+)\)_(\d+)%?,var\(--([a-z-]+)\)\)\]$/)
  if (mixed && tokens[mixed[1]] && tokens[mixed[3]])
    pair = [mix(tokens[mixed[1]][0], tokens[mixed[3]][0], Number(mixed[2]) / 100), mix(tokens[mixed[1]][1], tokens[mixed[3]][1], Number(mixed[2]) / 100)]
  else {
    const [name, opacity] = source.replace(/^var\(--([a-z-]+)\)$/, "$1").split("/")
    pair = tokens[name]
    if (pair && opacity)
      pair = pair.map(
        (color) =>
          color +
          Math.round(Number(opacity) * 2.55)
            .toString(16)
            .padStart(2, "0"),
      ) as [string, string]
  }
  if (!pair) {
    if (/^#[0-9a-f]{6}$/i.test(source)) return source
    throw new Error(`Unsupported SVG color: ${source}`)
  }
  // Ambiguous token colors intentionally share the same theme mapping.
  palette[pair[0]] = pair[1]
  return pair[0]
}
function pointsFromPath(d: string): [number, number][] {
  if (/[^\d\s.,+eEMLHVmlhv-]/.test(d)) throw new Error(`Unsupported SVG path: ${d}`)
  const pieces = d.match(/[MLHVmlhv]|[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?/g) ?? []
  const points: [number, number][] = []
  let command = "",
    x = 0,
    y = 0
  for (let i = 0; i < pieces.length; ) {
    if (/^[MLHVmlhv]$/.test(pieces[i])) command = pieces[i++]
    const relative = command === command.toLowerCase()
    const upper = command.toUpperCase()
    if (!["M", "L", "H", "V"].includes(upper)) throw new Error(`Unsupported SVG path: ${d}`)
    const a = Number(pieces[i++])
    if (!Number.isFinite(a)) throw new Error(`Unsupported SVG path: ${d}`)
    if (upper === "H") x = a + (relative ? x : 0)
    else if (upper === "V") y = a + (relative ? y : 0)
    else {
      const b = Number(pieces[i++])
      if (!Number.isFinite(b)) throw new Error(`Unsupported SVG path: ${d}`)
      x = a + (relative ? x : 0)
      y = b + (relative ? y : 0)
      if (upper === "M" && points.length) throw new Error(`Unsupported disconnected SVG path: ${d}`)
      if (upper === "M") command = relative ? "l" : "L"
    }
    points.push([x, y])
  }
  if (points.length < 2) throw new Error(`Unsupported SVG path: ${d}`)
  return points
}

/** Convert the known server-rendered SVG vocabulary to actual editable Excalidraw elements. */
export function sceneFromSvg(markup: string, id: string): Scene {
  const svg = markup.match(/<svg\b[\s\S]*?<\/svg>/)?.[0]
  if (!svg) throw new Error(`${id}: expected an SVG diagram`)
  const palette: Record<string, string> = {}
  const elements: SceneElement[] = []
  let metadata: FigureMetadata | undefined
  let skipping = 0
  let textElement: { attrs: Record<string, string>; text: string } | undefined
  const stack: { tag: string; attrs: Record<string, string> }[] = []
  const number = (attrs: Record<string, string>, key: string, fallback = 0) => (attrs[key] === undefined ? fallback : Number(attrs[key]))
  const add = (tag: string, attrs: Record<string, string>, text = "") => {
    const classes = (attrs.class ?? "").split(/\s+/).filter(Boolean)
    let fill = attrs.fill ?? (tag === "text" ? "foreground" : "none")
    let stroke = attrs.stroke ?? "none"
    let strokeWidth = number(attrs, "stroke-width", 1.25)
    for (const cls of classes) {
      if (cls.startsWith("fill-")) fill = cls.slice(5)
      else if (/^stroke-\[[\d.]+\]$/.test(cls)) strokeWidth = Number(cls.slice(8, -1))
      else if (cls.startsWith("stroke-")) stroke = cls.slice(7)
      else if (!["font-semibold", "font-mono", "line-through"].includes(cls)) throw new Error(`Unsupported SVG class: ${cls}`)
    }
    const index = elements.length
    const base: SceneElement = {
      id: `${id}-${index + 1}`,
      type: "rectangle",
      x: 0,
      y: 0,
      width: 0,
      height: 0,
      angle: 0,
      strokeColor: resolveColor(stroke, palette),
      backgroundColor: resolveColor(fill, palette),
      fillStyle: "solid",
      strokeWidth,
      strokeStyle: attrs["stroke-dasharray"] ? "dashed" : "solid",
      roughness: 1,
      opacity: number(attrs, "opacity", 1) * 100,
      seed: (index + 1) * 7919,
      version: 1,
      versionNonce: 0,
      isDeleted: false,
      groupIds: [],
      frameId: null,
      roundness: null,
      boundElements: null,
      updated: 1,
      link: null,
      locked: false,
    }
    if (tag === "rect") {
      Object.assign(base, {
        x: number(attrs, "x"),
        y: number(attrs, "y"),
        width: number(attrs, "width"),
        height: number(attrs, "height"),
        roundness: attrs.rx ? { type: 2, value: number(attrs, "rx") } : null,
      })
    } else if (tag === "circle" || tag === "ellipse") {
      const rx = number(attrs, tag === "circle" ? "r" : "rx"),
        ry = number(attrs, tag === "circle" ? "r" : "ry")
      Object.assign(base, { type: "ellipse", x: number(attrs, "cx") - rx, y: number(attrs, "cy") - ry, width: rx * 2, height: ry * 2 })
    } else if (tag === "text") {
      let fontSize = Number(attrs.style?.match(/font-size:([\d.]+)/)?.[1] ?? attrs["font-size"] ?? 12)
      const x = number(attrs, "x"),
        y = number(attrs, "y")
      const box = [...elements]
        .reverse()
        .find((element) => element.type === "rectangle" && x > element.x && x < element.x + element.width && y > element.y && y < element.y + element.height)
      const estimatedWidth = Math.max(...text.split("\n").map((line) => [...line].length)) * fontSize * 0.6
      if (box && attrs["text-anchor"] === "middle" && estimatedWidth > box.width - 16)
        fontSize = Math.max(fontSize * 0.75, (fontSize * (box.width - 16)) / estimatedWidth)
      const width = Math.max(...text.split("\n").map((line) => [...line].length)) * fontSize * 0.6,
        height = fontSize * 1.25 * text.split("\n").length
      const align = attrs["text-anchor"] === "middle" ? "center" : attrs["text-anchor"] === "end" ? "right" : "left"
      Object.assign(base, {
        type: "text",
        x: x - (align === "center" ? width / 2 : align === "right" ? width : 0),
        y: y - height / 2,
        width,
        height,
        strokeColor: resolveColor(fill, palette),
        backgroundColor: "transparent",
        text,
        originalText: text,
        fontSize,
        fontFamily: 3,
        textAlign: align,
        verticalAlign: "middle",
        containerId: null,
        autoResize: true,
        lineHeight: 1.25,
        customData: { bold: classes.includes("font-semibold"), lineThrough: classes.includes("line-through"), halo: attrs["paint-order"] === "stroke" },
      })
    } else if (tag === "line" || tag === "path" || tag === "polyline") {
      const absolute: [number, number][] =
        tag === "line"
          ? [
              [number(attrs, "x1"), number(attrs, "y1")],
              [number(attrs, "x2"), number(attrs, "y2")],
            ]
          : tag === "path"
            ? pointsFromPath(attrs.d ?? "")
            : (attrs.points.match(/[-\d.]+[ ,]+[-\d.]+/g) ?? []).map((pair) => pair.split(/[ ,]+/).map(Number) as [number, number])
      const [x, y] = absolute[0]
      Object.assign(base, {
        type: attrs["marker-end"] || attrs["marker-start"] ? "arrow" : "line",
        x,
        y,
        width: Math.max(...absolute.map(([px]) => px)) - Math.min(...absolute.map(([px]) => px)),
        height: Math.max(...absolute.map(([, py]) => py)) - Math.min(...absolute.map(([, py]) => py)),
        points: absolute.map(([px, py]) => [px - x, py - y]),
        startBinding: null,
        endBinding: null,
        lastCommittedPoint: null,
        startArrowhead: attrs["marker-start"] ? "triangle" : null,
        endArrowhead: attrs["marker-end"] ? "triangle" : null,
      })
    } else throw new Error(`Unsupported SVG element: ${tag}`)
    if (attrs.transform) {
      const rotation = attrs.transform.match(/^rotate\((-?[\d.]+)[ ,]+(-?[\d.]+)[ ,]+(-?[\d.]+)\)$/)
      if (!rotation) throw new Error(`Unsupported SVG transform: ${attrs.transform}`)
      const angle = (Number(rotation[1]) * Math.PI) / 180,
        cx = Number(rotation[2]),
        cy = Number(rotation[3])
      const dx = base.x + base.width / 2 - cx,
        dy = base.y + base.height / 2 - cy
      base.x = cx + dx * Math.cos(angle) - dy * Math.sin(angle) - base.width / 2
      base.y = cy + dx * Math.sin(angle) + dy * Math.cos(angle) - base.height / 2
      base.angle = angle
    }
    elements.push(base)
  }
  for (const token of svg.match(/<[^>]*>|[^<]+/g) ?? []) {
    if (!token.startsWith("<")) {
      if (textElement) textElement.text += decode(token)
      continue
    }
    const close = token.startsWith("</")
    const tag = token.match(/^<\/?([\w-]+)/)?.[1]
    if (!tag) throw new Error(`Unsupported SVG token: ${token}`)
    if (skipping) {
      if (tag === "defs") skipping += close ? -1 : 1
      continue
    }
    if (tag === "defs" && !close) {
      skipping = 1
      continue
    }
    if (close) {
      if (tag === "text" && textElement) {
        add("text", textElement.attrs, textElement.text)
        textElement = undefined
      }
      if (["g", "svg"].includes(tag)) stack.pop()
      continue
    }
    const own: Record<string, string> = {}
    for (const attribute of token.matchAll(/([\w:-]+)="([^"]*)"/g)) own[attribute[1]] = decode(attribute[2])
    const parent = stack.at(-1)?.attrs ?? {}
    const attrs = { ...parent, ...own, class: [parent.class, own.class].filter(Boolean).join(" ") }
    if (tag === "svg") {
      const viewBox = (own.viewBox ?? "").split(/\s+/).map(Number)
      if (viewBox.length !== 4 || viewBox[0] !== 0 || viewBox[1] !== 0) throw new Error(`Unsupported SVG viewBox: ${own.viewBox}`)
      metadata = { id, width: viewBox[2], height: viewBox[3], alt: own["aria-label"] ?? id, palette }
      stack.push({ tag, attrs: {} })
    } else if (tag === "g") stack.push({ tag, attrs })
    else if (tag === "text") textElement = { attrs, text: "" }
    else add(tag, attrs)
  }
  if (!metadata || !elements.length) throw new Error(`${id}: diagram has no editable elements`)
  // Static labels cannot rely on browser font fitting. Expand the canvas when a
  // preserved label extends past the old viewport, without moving any geometry.
  for (const element of elements) {
    if (element.type !== "text") continue
    const halfWidth = (Math.abs(Math.cos(element.angle)) * element.width + Math.abs(Math.sin(element.angle)) * element.height) / 2
    const halfHeight = (Math.abs(Math.sin(element.angle)) * element.width + Math.abs(Math.cos(element.angle)) * element.height) / 2
    const right = element.x + element.width / 2 + halfWidth
    const bottom = element.y + element.height / 2 + halfHeight
    if (right > metadata.width) metadata.width = Math.ceil(right + 6)
    if (bottom > metadata.height) metadata.height = Math.ceil(bottom + 6)
  }
  elements[0].customData = { ...elements[0].customData, switchyard: metadata }
  return parseScene(
    JSON.stringify({
      type: "excalidraw",
      version: 2,
      source: "https://switchyard.dev",
      elements,
      appState: { viewBackgroundColor: "#ffffff", name: id },
      files: {},
      customData: { switchyard: metadata },
    }),
    `${id}.excalidraw`,
  )
}
