import { describe, expect, test } from "bun:test"

import { demux, imageRef, pullParams, refName, streamDemux } from "../docker"

/** one of Docker's stream frames: 1 byte stream type, 3 zero, 4 bytes big-endian length */
function frame(type: 1 | 2, text: string): Buffer {
  const payload = Buffer.from(text)
  const head = Buffer.alloc(8)
  head[0] = type
  head.writeUInt32BE(payload.length, 4)
  return Buffer.concat([head, payload])
}

describe("streamDemux", () => {
  test("gives complete lines and holds the last partial one back", () => {
    const s = streamDemux()
    expect(s.push(frame(1, "fetching index\nunpacking"))).toEqual(["fetching index"])
    expect(s.push(frame(1, " busybox\ndone\n"))).toEqual(["unpacking busybox", "done"])
    expect(s.rest()).toEqual([])
  })

  test("reassembles a frame split across chunks, header included", () => {
    const s = streamDemux()
    const f = frame(1, "installing\n")
    // a split inside the 8-byte header is the case a whole-buffer demux cannot survive
    expect(s.push(f.subarray(0, 3))).toEqual([])
    expect(s.push(f.subarray(3, 9))).toEqual([])
    expect(s.push(f.subarray(9))).toEqual(["installing"])
  })

  test("keeps stderr as well as stdout, in arrival order", () => {
    const s = streamDemux()
    expect(s.push(Buffer.concat([frame(1, "out\n"), frame(2, "warning: slow\n")]))).toEqual(["out", "warning: slow"])
  })

  test("strips carriage returns and drops blank lines", () => {
    const s = streamDemux()
    expect(s.push(frame(1, "step 1\r\n\r\nstep 2\r\n"))).toEqual(["step 1", "step 2"])
  })

  test("rest() flushes a line the container never terminated", () => {
    const s = streamDemux()
    expect(s.push(frame(1, "no trailing newline"))).toEqual([])
    expect(s.rest()).toEqual(["no trailing newline"])
    expect(s.rest()).toEqual([])
  })

  test("hands over a line that never ends, so a \\r progress bar cannot grow forever", () => {
    const s = streamDemux()
    // 5000 characters and not one newline: what a progress bar writing only \r looks like
    const out = s.push(frame(1, "x".repeat(5000)))
    expect(out).toHaveLength(1)
    expect(out[0].length).toBeGreaterThan(4096)
    expect(s.rest()).toEqual([])
  })

  test("agrees with demux over the same whole buffer", () => {
    const buf = Buffer.concat([frame(1, "a\nb\n"), frame(2, "c\n")])
    const whole = demux(buf)
    const streamed = streamDemux()
    expect(streamed.push(buf)).toEqual([...whole.stdout.trim().split("\n"), ...whole.stderr.trim().split("\n")].filter(Boolean))
  })
})

describe("image references", () => {
  test("pull a digest by the digest, and a tag by the tag", () => {
    expect(pullParams("ubuntu:26.04@sha256:abc")).toEqual({ fromImage: "ubuntu", tag: "sha256:abc" })
    expect(pullParams("docker:dind")).toEqual({ fromImage: "docker", tag: "dind" })
    expect(pullParams("ghcr.io/distribution/distribution:3")).toEqual({ fromImage: "ghcr.io/distribution/distribution", tag: "3" })
    expect(pullParams("registry:5000/x")).toEqual({ fromImage: "registry:5000/x", tag: "latest" })
  })
  test("find an image pinned by digest by its digest alone", () => {
    expect(imageRef("ubuntu:26.04@sha256:abc")).toBe("ubuntu@sha256:abc")
    expect(imageRef("registry:5000/ubuntu:26.04@sha256:abc")).toBe("registry:5000/ubuntu@sha256:abc")
    expect(imageRef("docker:dind")).toBe("docker:dind")
  })
  test("name an image in the log without its digest", () => {
    expect(refName("ubuntu:26.04@sha256:abc")).toBe("ubuntu:26.04")
    expect(refName("docker:dind")).toBe("docker:dind")
  })
})
