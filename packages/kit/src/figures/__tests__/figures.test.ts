import { describe, expect, test } from "bun:test"
import { ContentError } from "../../compiler/errors"
import { parseScene } from "../scene"
import { renderSvg } from "../svg"

const metadata = { id: "boxes", width: 200, height: 120, alt: "A < B & C" }
const rectangle = {
  id: "box",
  type: "rectangle",
  x: 10,
  y: 20,
  width: 100,
  height: 50,
  angle: 0,
  strokeColor: "#334155",
  backgroundColor: "#ffffff",
  fillStyle: "solid",
  strokeWidth: 1.5,
  strokeStyle: "solid",
  roughness: 1,
  opacity: 100,
  seed: 42,
  isDeleted: false,
  roundness: null,
}
function fixture() {
  return { type: "excalidraw", version: 2, source: "switchyard", elements: [rectangle], appState: {}, files: {}, customData: { switchyard: metadata } }
}

describe("editable figure scenes", () => {
  test("recovers metadata after editor Save As drops top-level customData", () => {
    const source = fixture()
    const saved = { ...source, customData: undefined, elements: [{ ...rectangle, customData: { switchyard: metadata } }] }
    expect(parseScene(JSON.stringify(saved), "boxes.excalidraw").customData.switchyard).toEqual(metadata)
  })

  test("rejects malformed metadata and unsupported live elements with a file diagnostic", () => {
    for (const source of [
      "{",
      JSON.stringify({ ...fixture(), customData: {} }),
      JSON.stringify({ ...fixture(), elements: [{ ...rectangle, type: "image" }] }),
      JSON.stringify({ ...fixture(), elements: [{ ...rectangle, x: "oops" }] }),
    ]) {
      expect(() => parseScene(source, "figures/boxes.excalidraw")).toThrow(ContentError)
      expect(() => parseScene(source, "figures/boxes.excalidraw")).toThrow("figures/boxes.excalidraw")
    }
  })

  test("rejects unsafe colors and non-finite geometry before SVG output", () => {
    expect(() => parseScene(JSON.stringify({ ...fixture(), elements: [{ ...rectangle, strokeColor: "url(https://evil.test)" }] }), "bad.excalidraw")).toThrow()
    expect(() => parseScene(JSON.stringify({ ...fixture(), customData: { switchyard: { ...metadata, width: 0 } } }), "bad.excalidraw")).toThrow()
  })

  test("renders seeded standalone SVGs with escaped labels and theme colors", () => {
    const source = fixture()
    const scene = parseScene(
      JSON.stringify({
        ...source,
        elements: [
          ...source.elements,
          { ...rectangle, id: "label", type: "text", text: 'A < B & "C"', fontSize: 14, fontFamily: 3, textAlign: "center", lineHeight: 1.25 },
        ],
      }),
      "boxes.excalidraw",
    )
    const light = renderSvg(scene, "light")
    const dark = renderSvg(scene, "dark")
    expect(light).toStartWith('<svg xmlns="http://www.w3.org/2000/svg"')
    expect(light).toContain('viewBox="0 0 200 120"')
    expect(light).toContain("A &lt; B &amp; &quot;C&quot;")
    expect(light).toContain('fill="#ffffff"')
    expect(dark).not.toBe(light)
    expect(light).toBe(renderSvg(scene, "light"))
    expect(light).toEndWith("</svg>\n")
    expect(light).not.toMatch(/(?:<script|<foreignObject|https?:\/\/evil|<image|var\(--|class=)/)
  })

  test("honors edited positions, ignores deleted elements, and renders arrowheads", () => {
    const source = fixture()
    const scene = parseScene(
      JSON.stringify({
        ...source,
        elements: [
          { ...rectangle, isDeleted: true },
          {
            ...rectangle,
            id: "arrow",
            type: "arrow",
            x: 25,
            y: 30,
            width: 70,
            height: 10,
            points: [
              [0, 0],
              [70, 10],
            ],
            startArrowhead: null,
            endArrowhead: "arrow",
          },
        ],
      }),
      "boxes.excalidraw",
    )
    const svg = renderSvg(scene, "light")
    expect(svg).toContain("translate(25 30)")
    expect(svg).not.toContain("translate(10 20)")
    expect(svg).toContain('data-arrowhead="end"')
  })
})

test("rejects malformed Excalidraw wrappers instead of accepting non-editor scenes", () => {
  for (const patch of [{ source: null }, { appState: [] }, { files: null }]) {
    expect(() => parseScene(JSON.stringify({ ...fixture(), ...patch }), "bad.excalidraw")).toThrow(ContentError)
  }
})
