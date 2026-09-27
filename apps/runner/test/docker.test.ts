import { describe, expect, it } from "bun:test"

import { demux, errorMessage, parseUpgradeHead, responseBody, tarFiles } from "../src/docker"

const enc = (s: string) => new TextEncoder().encode(s)

describe("parseUpgradeHead", () => {
  it("waits for the full head", () => {
    expect(parseUpgradeHead(enc("HTTP/1.1 101 UPGRADED\r\nConnection: Upgrade\r\n"))).toBeNull()
  })
  it("finds the end of the head and keeps TTY bytes that follow in the same chunk", () => {
    const buf = enc("HTTP/1.1 101 UPGRADED\r\nContent-Type: application/vnd.docker.raw-stream\r\nConnection: Upgrade\r\nUpgrade: tcp\r\n\r\n/ # ")
    const h = parseUpgradeHead(buf)
    expect(h?.status).toBe(101)
    expect(new TextDecoder().decode(buf.subarray(h?.headerEnd))).toBe("/ # ")
  })
  it("finds a head split across chunks once they are joined", () => {
    const a = enc("HTTP/1.1 101 UPGRADED\r\nUpgrade: tcp\r")
    expect(parseUpgradeHead(a)).toBeNull()
    const joined = new Uint8Array([...a, ...enc("\n\r\nhi")])
    expect(parseUpgradeHead(joined)?.headerEnd).toBe(joined.length - 2)
  })
  it("reads an error status", () => {
    expect(parseUpgradeHead(enc('HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\n\r\n{"message":"No such exec instance"}'))?.status).toBe(404)
  })
})

describe("errorMessage", () => {
  it("prefers Docker's message", () => {
    expect(errorMessage(409, '{"message":"container is not running"}\n')).toBe("container is not running")
    expect(errorMessage(500, "plain text\n")).toBe("plain text")
    expect(errorMessage(502, "")).toBe("Docker answered 502")
  })
})

describe("demux", () => {
  it("splits stdout and stderr frames", () => {
    const frame = (t: number, s: string) => Buffer.concat([Buffer.from([t, 0, 0, 0, 0, 0, 0, s.length]), Buffer.from(s)])
    expect(demux(Buffer.concat([frame(1, "out"), frame(2, "err"), frame(1, "!")]))).toEqual({ stdout: "out!", stderr: "err" })
  })
})

describe("tarFiles", () => {
  it("writes ustar headers with mode and a valid checksum, padded to 512", () => {
    const t = tarFiles([
      { name: "etc/a.sh", content: enc("hi\n"), mode: 0o755 },
      { name: "b", content: enc("") },
    ])
    expect(t.length % 512).toBe(0)
    expect(t.subarray(0, 8).toString()).toBe("etc/a.sh")
    expect(t.subarray(100, 107).toString()).toBe("0000755")
    const sum = [...t.subarray(0, 512)].reduce((a, b, i) => a + (i >= 148 && i < 156 ? 32 : b), 0)
    expect(Number.parseInt(t.subarray(148, 154).toString(), 8)).toBe(sum)
    // second entry starts after one header block and one padded data block
    expect(t.subarray(1024, 1025).toString()).toBe("b")
  })
  it("rejects names that do not fit the header", () => {
    expect(() => tarFiles([{ name: "x".repeat(101), content: enc("") }])).toThrow(/too long/)
  })
})

describe("responseBody", () => {
  it("waits for a complete chunked body and decodes it", () => {
    const head = "HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked"
    expect(responseBody(head, enc(""))).toBeNull()
    expect(responseBody(head, enc('2a\r\n{"message":"No such exec instance: nope"}\n'))).toBeNull()
    expect(responseBody(head, enc('2a\r\n{"message":"No such exec instance: nope"}\n\r\n0\r\n\r\n'))).toBe('{"message":"No such exec instance: nope"}\n')
  })
  it("uses Content-Length when there is one", () => {
    const head = "HTTP/1.1 409 Conflict\r\nContent-Length: 5"
    expect(responseBody(head, enc("abc"))).toBeNull()
    expect(responseBody(head, enc("abcde"))).toBe("abcde")
  })
})
