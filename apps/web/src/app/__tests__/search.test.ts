import { describe, expect, it } from "bun:test"

import type { Course } from "@switchyard/kit/types"
import { search, searchIndex } from "../search"

const course = {
  id: "docker",
  title: "Docker from zero",
  icon: "docker",
  level: "Beginner",
  tagline: "Containers, hands-on.",
  modules: [
    {
      id: "containers",
      title: "Containers from zero",
      outcome: "Run and stop containers.",
      hasExam: true,
      lessons: [
        { id: "first-run", title: "Your first `docker run`", objective: "Explain the pull, create and start steps", ready: true },
        { id: "ports", title: "Publishing a port", objective: "Reach a container from the host", ready: true },
        { id: "later", title: "Not written yet", objective: "", ready: false },
      ],
    },
    { id: "planned", title: "Planned module", outcome: "", hasExam: false, lessons: [{ id: "x", title: "X", objective: "", ready: false }] },
  ],
} as unknown as Course

const index = searchIndex([course])

describe("searchIndex", () => {
  it("lists pages, the course, its ready modules, lessons and exams", () => {
    const hrefs = index.map((e) => e.href)
    expect(hrefs).toContain("#/sandbox")
    expect(hrefs).toContain("#/learn/docker/containers/first-run")
    expect(hrefs).toContain("#/learn/docker/containers/exam")
    expect(hrefs).not.toContain("#/learn/docker/containers/later")
    expect(hrefs).not.toContain("#/learn/docker/planned")
  })
  it("drops markdown from titles", () => {
    expect(index.find((e) => e.href.endsWith("first-run"))?.title).toBe("Your first docker run")
  })
  it("gives the course its logo, and nothing else one", () => {
    expect(index.find((e) => e.kind === "course")?.icon).toBe("docker")
    expect(index.filter((e) => e.icon).map((e) => e.kind)).toEqual(["course"])
  })
})

describe("search", () => {
  const titles = (q: string) => search(index, q).map((e) => e.title)
  it("needs every word to match", () => {
    expect(titles("docker run")).toContain("Your first docker run")
    expect(titles("docker banana")).toEqual([])
  })
  it("ranks title matches above text matches", () => {
    expect(titles("port")[0]).toBe("Publishing a port")
  })
  it("finds lessons by their objective", () => {
    expect(titles("pull create")).toEqual(["Your first docker run"])
  })
  it("ignores case and extra spaces", () => {
    expect(titles("  PUBLISHING  ")).toEqual(["Publishing a port"])
  })
  it("returns the start of the index for an empty query", () => {
    expect(search(index, "", 2).map((e) => e.title)).toEqual(["Catalog", "Sandbox"])
  })
})
