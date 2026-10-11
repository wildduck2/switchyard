import { describe, expect, it } from "bun:test"

import { buildAliasMap } from "@switchyard/kit/aliases"
import { canonical, href, parse, routeCourse } from "../router"

const map = buildAliasMap([
  { id: "docker", modules: [{ id: "images-and-registries", aliases: ["m03"], lessons: [{ id: "names-tags-and-digests", aliases: [] }] }] },
] as never)
const known = {
  module: (c: string, m: string) => c === "docker" && m === "images-and-registries",
  lesson: (c: string, m: string, l: string) => c === "docker" && m === "images-and-registries" && l === "names-tags-and-digests",
}
const canon = (h: string) => {
  const { route, query } = parse(h, "docker")
  return canonical(route, query, map, known)
}

describe("parse and href", () => {
  it("round-trips every page", () => {
    for (const h of [
      "#/",
      "#/learn/docker",
      "#/learn/docker/resources",
      "#/learn/docker/storage",
      "#/learn/docker/storage/volumes",
      "#/learn/docker/storage/exam",
      "#/sandbox",
      "#/progress",
      "#/review",
    ])
      expect(href(parse(h, "docker").route)).toBe(h)
  })
  it("keeps the query", () => {
    const { route, query } = parse("#/learn/docker/resources?module=storage&q=bind", "docker")
    expect(href(route, query)).toBe("#/learn/docker/resources?module=storage&q=bind")
  })
  it("redirects the old resources page to the course's", () => {
    expect(parse("#/resources?module=m03&kind=video", "docker").redirect).toBe("#/learn/docker/resources?module=m03&kind=video")
  })
  it("sends unknown paths to notfound", () => {
    expect(parse("#/sim/overview", "docker").route).toEqual({ page: "notfound" })
    expect(parse("#/learn/docker/a/b/c", "docker").route).toEqual({ page: "notfound" })
    expect(parse("#/resources", "").route).toEqual({ page: "notfound" })
  })
})

describe("canonical", () => {
  it("rewrites old module, lesson and exam urls", () => {
    expect(canon("#/learn/docker/m03")).toBe("#/learn/docker/images-and-registries")
    expect(canon("#/learn/docker/m03/names-tags-and-digests")).toBe("#/learn/docker/images-and-registries/names-tags-and-digests")
    expect(canon("#/learn/docker/m03/exam")).toBe("#/learn/docker/images-and-registries/exam")
    expect(canon("#/learn/docker/resources?module=m03&kind=video")).toBe("#/learn/docker/resources?module=images-and-registries&kind=video")
  })
  it("leaves canonical and unknown urls alone", () => {
    expect(canon("#/learn/docker/images-and-registries/names-tags-and-digests")).toBeNull()
    expect(canon("#/learn/docker/nope/x")).toBeNull()
    expect(canon("#/learn/docker/resources?module=images-and-registries")).toBeNull()
    expect(canon("#/progress")).toBeNull()
  })
})

describe("routeCourse", () => {
  it("names the course of every page inside one", () => {
    for (const h of ["#/learn/rust", "#/learn/rust/resources", "#/learn/rust/ownership", "#/learn/rust/ownership/slices", "#/learn/rust/ownership/exam"])
      expect(routeCourse(parse(h, "docker").route)).toBe("rust")
  })
  it("is null outside a course", () => {
    for (const h of ["#/", "#/sandbox", "#/progress", "#/review", "#/sim/overview"]) expect(routeCourse(parse(h, "docker").route)).toBeNull()
  })
})
