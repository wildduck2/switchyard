import { expect, it } from "bun:test"
import names from "../names.json"
import { DIAGRAMS } from "../registry"

it("the registry and names.json list the same diagrams", () => {
  expect(Object.keys(DIAGRAMS).sort()).toEqual([...names].sort())
})
