import type { Scene } from "./scene"

const darkColors: Record<string, string> = {
  "#ffffff": "#171717",
  "#334155": "#cbd5e1",
  "#18181b": "#fafafa",
  "#71717a": "#a1a1aa",
  "#d4d4d8": "#52525b",
  "#f4f4f5": "#27272a",
}
const escapeXml = (value: string) =>
  value.replace(/[&<>"']/g, (char) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&apos;" })[char] ?? char)
const n = (value: number) => String(Math.round(value * 1000) / 1000)
type Point = [number, number]

/** A seeded hand-drawn renderer: no browser, fonts, runtime CSS, or remote assets. */
export function renderSvg(scene: Scene, theme: "light" | "dark"): string {
  const meta = scene.customData.switchyard
  const color = (value: string) =>
    value === "transparent" ? "none" : theme === "dark" ? (meta.palette?.[value] ?? darkColors[value.toLowerCase()] ?? value) : value
  const body: string[] = []
  const definitions: string[] = []
  scene.elements.forEach((element, index) => {
    if (element.isDeleted) return
    const e = element
    let seed = e.seed >>> 0
    const random = () => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
      return seed / 4294967296 - 0.5
    }
    const jitter = () => random() * Math.min(e.roughness, 3) * 4
    const stroke = color(e.strokeColor)
    let fill = color(e.backgroundColor)
    if (fill !== "none" && e.fillStyle !== "solid") {
      const id = `hatch-${index}`
      const cross = e.fillStyle === "cross-hatch" ? `<path d="M0 0 L8 8"/>` : ""
      definitions.push(
        `<pattern id="${id}" width="8" height="8" patternUnits="userSpaceOnUse"><g fill="none" stroke="${fill}" stroke-width="1"><path d="M-2 2 L2 -2 M0 8 L8 0 M6 10 L10 6"/>${cross}</g></pattern>`,
      )
      fill = `url(#${id})`
    }
    const dash = e.strokeStyle === "dashed" ? ' stroke-dasharray="6 4"' : e.strokeStyle === "dotted" ? ' stroke-dasharray="1 4"' : ""
    const attrs = `stroke="${stroke}" stroke-width="${n(e.strokeWidth)}" stroke-linecap="round" stroke-linejoin="round"${dash}`
    const transform = `translate(${n(e.x)} ${n(e.y)})${e.angle ? ` rotate(${n((e.angle * 180) / Math.PI)} ${n(e.width / 2)} ${n(e.height / 2)})` : ""}`
    const paths: string[] = []
    const linePath = (points: Point[], rough: boolean, close = false) => {
      let d = `M${n(points[0][0])} ${n(points[0][1])}`
      for (let i = 1; i < points.length; i++) {
        const [x, y] = points[i]
        const previous = points[i - 1]
        d += rough ? ` Q${n((previous[0] + x) / 2 + jitter())} ${n((previous[1] + y) / 2 + jitter())} ${n(x)} ${n(y)}` : ` L${n(x)} ${n(y)}`
      }
      return d + (close ? " Z" : "")
    }
    const drawnPath = (d: string, sketch?: string) => {
      paths.push(`<path d="${d}" fill="${fill}" ${attrs}/>`)
      if (e.roughness && sketch) paths.push(`<path d="${sketch}" fill="none" ${attrs} opacity="0.55"/>`)
    }
    if (e.type === "text") {
      const size = e.fontSize ?? 16
      const lines = (e.text ?? "").split("\n")
      const align = e.textAlign ?? "left"
      const x = align === "center" ? e.width / 2 : align === "right" ? e.width : 0
      const anchor = align === "center" ? "middle" : align === "right" ? "end" : "start"
      const font =
        e.fontFamily === 3
          ? "ui-monospace, SFMono-Regular, Menlo, Consolas, monospace"
          : [1, 5].includes(e.fontFamily ?? 0)
            ? "'Comic Sans MS', 'Segoe Print', cursive"
            : "Arial, Helvetica, sans-serif"
      const decoration = e.customData?.lineThrough === true ? ' text-decoration="line-through"' : ""
      const weight = e.customData?.bold === true ? ' font-weight="600"' : ""
      const halo = e.customData?.halo === true ? ` stroke="${color("#ffffff")}" stroke-width="5" paint-order="stroke" stroke-linejoin="round"` : ""
      paths.push(
        `<text x="${n(x)}" fill="${stroke}" font-family="${font}" font-size="${n(size)}" text-anchor="${anchor}" dominant-baseline="central"${weight}${decoration}${halo}>${lines.map((line, i) => `<tspan x="${n(x)}" y="${n(size * (e.lineHeight ?? 1.25) * (i + 0.5))}">${escapeXml(line)}</tspan>`).join("")}</text>`,
      )
    } else if (e.type === "rectangle") {
      const w = e.width,
        h = e.height
      const r = Math.min(w / 2, h / 2, e.roundness ? (e.roundness.value ?? Math.min(w, h) * 0.12) : 0)
      const d = `M${n(r)} 0 H${n(w - r)} Q${n(w)} 0 ${n(w)} ${n(r)} V${n(h - r)} Q${n(w)} ${n(h)} ${n(w - r)} ${n(h)} H${n(r)} Q0 ${n(h)} 0 ${n(h - r)} V${n(r)} Q0 0 ${n(r)} 0 Z`
      // Both seeded passes bend edges gently around the authored geometry.
      const sketch = () =>
        `M${n(r)} 0 Q${n(w / 2 + jitter())} ${n(jitter())} ${n(w - r)} 0 Q${n(w)} 0 ${n(w)} ${n(r)} Q${n(w + jitter())} ${n(h / 2 + jitter())} ${n(w)} ${n(h - r)} Q${n(w)} ${n(h)} ${n(w - r)} ${n(h)} Q${n(w / 2 + jitter())} ${n(h + jitter())} ${n(r)} ${n(h)} Q0 ${n(h)} 0 ${n(h - r)} Q${n(jitter())} ${n(h / 2 + jitter())} 0 ${n(r)} Q0 0 ${n(r)} 0 Z`
      drawnPath(e.roughness ? sketch() : d, sketch())
    } else if (e.type === "ellipse") {
      paths.push(`<ellipse cx="${n(e.width / 2)}" cy="${n(e.height / 2)}" rx="${n(e.width / 2)}" ry="${n(e.height / 2)}" fill="${fill}" ${attrs}/>`)
      if (e.roughness)
        paths.push(
          `<ellipse cx="${n(e.width / 2 + jitter())}" cy="${n(e.height / 2 + jitter())}" rx="${n(e.width / 2)}" ry="${n(e.height / 2)}" fill="none" ${attrs} opacity="0.55"/>`,
        )
    } else if (e.type === "diamond") {
      const points: Point[] = [
        [e.width / 2, 0],
        [e.width, e.height / 2],
        [e.width / 2, e.height],
        [0, e.height / 2],
        [e.width / 2, 0],
      ]
      drawnPath(linePath(points, !!e.roughness, true), linePath(points, true, true))
    } else {
      const points = e.points ?? []
      drawnPath(linePath(points, !!e.roughness), e.roughness ? linePath(points, true) : undefined)
      const head = (kind: string | null | undefined, end: "start" | "end") => {
        if (!kind) return
        const tip = end === "end" ? points[points.length - 1] : points[0]
        const before = end === "end" ? points[points.length - 2] : points[1]
        const angle = (Math.atan2(tip[1] - before[1], tip[0] - before[0]) * 180) / Math.PI
        const scale = Math.max(7, e.strokeWidth * 5)
        const s = n(scale),
          half = n(scale / 2)
        let shape: string
        if (["dot", "circle", "circle_outline"].includes(kind))
          shape = `<circle cx="-${half}" cy="0" r="${half}" fill="${kind.endsWith("outline") ? "none" : stroke}" ${attrs}/>`
        else if (kind.startsWith("diamond"))
          shape = `<path d="M0 0 L-${half} -${half} L-${s} 0 L-${half} ${half} Z" fill="${kind.endsWith("outline") ? "none" : stroke}" ${attrs}/>`
        else if (kind === "bar" || kind === "crowfoot_one") shape = `<path d="M0 -${half} V${half}" fill="none" ${attrs}/>`
        else if (kind.startsWith("crowfoot"))
          shape = `<path d="M0 -${half} L-${s} 0 L0 ${half} M0 0 H-${s}${kind === "crowfoot_one_or_many" ? ` M-${s} -${half} V${half}` : ""}" fill="none" ${attrs}/>`
        else
          shape = `<path d="M-${s} -${half} L0 0 L-${s} ${half}${kind.startsWith("triangle") ? " Z" : ""}" fill="${kind === "triangle" ? stroke : "none"}" ${attrs}/>`
        paths.push(`<g data-arrowhead="${end}" transform="translate(${n(tip[0])} ${n(tip[1])}) rotate(${n(angle)})">${shape}</g>`)
      }
      head(e.startArrowhead, "start")
      head(e.endArrowhead, "end")
    }
    body.push(`<g transform="${transform}" opacity="${n(e.opacity / 100)}">${paths.join("")}</g>`)
  })
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${n(meta.width)}" height="${n(meta.height)}" viewBox="0 0 ${n(meta.width)} ${n(meta.height)}" role="img" aria-labelledby="figure-title"><title id="figure-title">${escapeXml(meta.alt)}</title>${definitions.length ? `<defs>${definitions.join("")}</defs>` : ""}${body.join("")}</svg>\n`
}
