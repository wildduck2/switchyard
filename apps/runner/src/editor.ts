/**
 * VS Code in node 1, for profiles with `editor`: the port it is published on and the token it
 * wants. The token is new for every node 1, so a recreated sandbox refuses the old address.
 */
import crypto from "node:crypto"
import net from "node:net"

/** whether nothing listens on `port` at `host` */
export function portFree(port: number, host = "127.0.0.1") {
  return new Promise<boolean>((resolve) => {
    const s = net.createServer()
    s.once("error", () => resolve(false))
    s.once("listening", () => s.close(() => resolve(true)))
    s.listen(port, host)
  })
}

/** a port on 127.0.0.1 that nothing listens on, chosen by the system */
export function freePort() {
  return new Promise<number>((resolve, reject) => {
    const s = net.createServer()
    s.once("error", reject)
    s.listen(0, "127.0.0.1", () => {
      const { port } = s.address() as net.AddressInfo
      s.close(() => resolve(port))
    })
  })
}

/** the profile's own port when it is free, so the address stays the same; any free port otherwise */
export async function editorHostPort(port: number, free = portFree, pick = freePort): Promise<number> {
  return (await free(port)) ? port : pick()
}

/** 24 random bytes, 32 characters once encoded */
export const newEditorToken = () => crypto.randomBytes(24).toString("base64url")
