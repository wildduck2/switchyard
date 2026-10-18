import { expect, test } from "bun:test"
import { convertDiagramFences, sceneFromSvg } from "../migrate"
import { parseScene } from "../../../../../packages/kit/src/figures/scene"
import { renderSvg } from "../../../../../packages/kit/src/figures/svg"

test("migrates genuine fences while retaining captions and nested examples", () => {
  const md = "````markdown\n```diagram example\ncaption\n```\n````\n\n```diagram real\nA caption.\n```\n"
  const result = convertDiagramFences(md)
  expect(result.names).toEqual(["real"])
  expect(result.markdown).toBe(md.replace("```diagram real", "```figure real"))
  expect(convertDiagramFences(result.markdown).markdown).toBe(result.markdown)
})

test("converts labels, boxes, elbow arrows, rotation and entities to editable native elements", () => {
  const svg =
    '<svg viewBox="0 0 200 120" aria-label="A &amp; B"><g><rect x="10" y="20" width="80" height="40" rx="8" class="fill-card stroke-border"/><text x="50" y="40" text-anchor="middle" dominant-baseline="central" style="font-size:14px" class="fill-foreground">A &lt; B</text><path d="M90,40 H110 V60 L150,60" fill="none" class="stroke-muted-foreground" marker-end="url(#arrow)"/><text x="12" y="90" transform="rotate(-90 12 90)" style="font-size:11px">later</text></g></svg>'
  const scene = sceneFromSvg(svg, "example")
  expect(scene.customData.switchyard).toMatchObject({ id: "example", width: 200, height: 120, alt: "A & B" })
  expect(scene.elements.map((element) => element.type)).toEqual(["rectangle", "text", "arrow", "text"])
  expect(scene.elements[1].text).toBe("A < B")
  expect(scene.elements[2].points).toEqual([
    [0, 0],
    [20, 0],
    [20, 20],
    [60, 20],
  ])
  expect(scene.elements[3].angle).toBeCloseTo(-Math.PI / 2)
  expect(renderSvg(parseScene(JSON.stringify(scene), "example.excalidraw"), "light")).toContain("A &lt; B")
})

test("fails unsupported geometry instead of silently dropping it", () => {
  expect(() => sceneFromSvg('<svg viewBox="0 0 200 120" aria-label="test"><path d="M0 0 C10 10 20 20 40 40"/></svg>', "curve")).toThrow("Unsupported")
  expect(() => sceneFromSvg('<svg viewBox="0 0 200 120" aria-label="test"><image href="external.png"/></svg>', "image")).toThrow("Unsupported")
})

test("inline backticks do not swallow subsequent real fences", () => {
  const markdown = "```diagram example```\n\n```diagram real\ncaption\n```\n"
  expect(convertDiagramFences(markdown).names).toEqual(["real"])
})

test("keeps edge labels inside the exported canvas without moving authored geometry", () => {
  const scene = sceneFromSvg('<svg viewBox="0 0 100 80" aria-label="edge"><text x="95" y="90" style="font-size:10px">0123456789</text></svg>', "edge")
  expect(scene.customData.switchyard.width).toBe(161)
  expect(scene.customData.switchyard.height).toBe(103)
  expect(scene.elements[0].x).toBe(95)
  expect(scene.elements[0].text).toBe("0123456789")
})
