// embed's program: see /usr/local/bin/embed. It imports from this folder's node_modules.
import { pipeline, env } from "@huggingface/transformers"

env.allowRemoteModels = false
env.localModelPath = "/usr/local/lib/redis-apps/models/"
const args = process.argv.slice(2)
const raw = args[0] === "--raw"
const text = (raw ? args.slice(1) : args).join(" ")
if (!text) {
  console.error('usage: embed [--raw] "text"')
  process.exit(2)
}
const f = await pipeline("feature-extraction", "Xenova/all-MiniLM-L6-v2", { dtype: "q8" })
const v = await f(text, { pooling: "mean", normalize: true })
const a = Float32Array.from(v.data)
if (raw) process.stdout.write(Buffer.from(a.buffer))
else console.log(JSON.stringify(Array.from(a, (x) => Number(x.toFixed(6)))))
