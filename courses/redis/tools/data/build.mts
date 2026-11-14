// The course's lab data, built once from fixed seeds and shipped in the redis add-on as a file
// `redis-cli --pipe` loads. Run it in a capture node with the typescript-redis add-on, from that
// add-on's folder so the import resolves:
//   cp build.mts /usr/local/lib/redis-apps/ && cd /usr/local/lib/redis-apps && node build.mts <out-dir>
// It writes lab.resp (the commands) and dbsize (how many keys they make). Every value comes from
// the seeds below, so two runs write the same bytes, and the vectors come from the same model and
// runtime the typescript-redis add-on carries as `embed`.
import { writeFileSync } from "node:fs"
import { pipeline, env } from "@huggingface/transformers"

const out = process.argv[2]
if (!out) throw new Error("usage: node build.mts <out-dir>")

// mulberry32: a small seeded generator, so the data is the same on every run
function rng(seed: number) {
  return () => {
    seed = (seed + 0x6d2b79f5) | 0
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}
const r = rng(20261113)
const pick = <T,>(a: readonly T[]): T => a[Math.floor(r() * a.length)]
const int = (lo: number, hi: number) => lo + Math.floor(r() * (hi - lo + 1))

const chunks: Buffer[] = []
let keys = 0
function cmd(...args: (string | number | Buffer)[]) {
  const parts: Buffer[] = [Buffer.from(`*${args.length}\r\n`)]
  for (const a of args) {
    const b = Buffer.isBuffer(a) ? a : Buffer.from(String(a))
    parts.push(Buffer.from(`$${b.length}\r\n`), b, Buffer.from("\r\n"))
  }
  chunks.push(Buffer.concat(parts))
}

// users: hashes, one per account
const first = [
  "Ada",
  "Ben",
  "Chen",
  "Dara",
  "Eli",
  "Fatima",
  "Goran",
  "Hana",
  "Ivan",
  "Jun",
  "Kofi",
  "Lena",
  "Mateo",
  "Nia",
  "Omar",
  "Priya",
  "Quinn",
  "Rosa",
  "Sami",
  "Tara",
  "Uma",
  "Viktor",
  "Wen",
  "Yara",
  "Zane",
]
const last = [
  "Abe",
  "Brandt",
  "Costa",
  "Diallo",
  "Eriksen",
  "Fischer",
  "Garcia",
  "Haddad",
  "Ito",
  "Jensen",
  "Kim",
  "Lopez",
  "Moreau",
  "Nowak",
  "Okafor",
  "Petrov",
  "Rossi",
  "Sato",
  "Tanaka",
  "Weber",
]
const countries = ["BR", "CA", "DE", "EG", "ES", "FR", "IN", "JP", "KE", "MX", "NG", "PL", "SE", "US", "VN"]
const plans = ["free", "free", "free", "pro", "pro", "team"]
for (let i = 1; i <= 200; i++) {
  const f = pick(first),
    l = pick(last)
  cmd(
    "HSET",
    `user:${i}`,
    "name",
    `${f} ${l}`,
    "email",
    `${f.toLowerCase()}.${l.toLowerCase()}${i}@example.com`,
    "country",
    pick(countries),
    "plan",
    pick(plans),
    "signup",
    `2025-${String(int(1, 12)).padStart(2, "0")}-${String(int(1, 28)).padStart(2, "0")}`,
    "visits",
    int(0, 500),
  )
  keys++
}

// products: the same 500 as hashes (product:N) and as JSON documents (catalog:N)
const cats: Record<string, string[]> = {
  bikes: ["road bike", "mountain bike", "city bike", "folding bike", "cargo bike"],
  kitchen: ["chef knife", "cast iron pan", "espresso grinder", "rice cooker", "stand mixer"],
  audio: ["wireless headphones", "studio monitor", "turntable", "bluetooth speaker", "microphone"],
  garden: ["pruning shears", "garden hose", "raised bed", "compost bin", "watering can"],
  outdoor: ["tent", "sleeping bag", "hiking boots", "rain jacket", "camping stove"],
  office: ["standing desk", "mechanical keyboard", "desk lamp", "ergonomic chair", "monitor arm"],
}
const brands = ["Northwind", "Acme", "Globex", "Initech", "Umbrella", "Stark", "Wayne", "Tyrell"]
const adjs = ["lightweight", "durable", "compact", "classic", "professional", "quiet", "waterproof", "adjustable", "premium", "budget"]
const colors = ["red", "blue", "black", "white", "green", "silver", "orange"]
for (let i = 1; i <= 500; i++) {
  const cat = pick(Object.keys(cats)),
    kind = pick(cats[cat]),
    brand = pick(brands),
    a = pick(adjs),
    c = pick(colors)
  const name = `${brand} ${a} ${kind}`
  const price = (int(500, 250000) / 100).toFixed(2)
  const rating = (int(10, 50) / 10).toFixed(1)
  const stock = int(0, 300)
  const desc = `A ${a} ${c} ${kind} from ${brand}, made for everyday use.`
  cmd("HSET", `product:${i}`, "name", name, "category", cat, "brand", brand, "color", c, "price", price, "rating", rating, "stock", stock, "description", desc)
  const doc = {
    name,
    category: cat,
    brand,
    color: c,
    price: Number(price),
    rating: Number(rating),
    stock,
    description: desc,
    tags: [cat, a, c],
    specs: { weight_kg: int(1, 300) / 10, warranty_years: int(1, 5) },
  }
  cmd("JSON.SET", `catalog:${i}`, "$", JSON.stringify(doc))
  keys += 2
}

// articles: 2,000 short documents with a vector each, for full-text and vector search
const topics: Record<string, { verbs: string[]; things: string[]; goals: string[] }> = {
  cooking: {
    verbs: ["bake", "braise", "season", "ferment", "grill"],
    things: ["sourdough bread", "a tomato sauce", "vegetable curry", "roast chicken", "fresh pasta"],
    goals: ["for a weeknight dinner", "for a crowd", "on a budget", "without an oven"],
  },
  cycling: {
    verbs: ["repair", "tune", "clean", "upgrade", "adjust"],
    things: ["a bike chain", "disc brakes", "a flat tyre", "the gears", "a saddle"],
    goals: ["before a long ride", "for commuting", "in the rain", "at home"],
  },
  gardening: {
    verbs: ["plant", "prune", "water", "grow", "protect"],
    things: ["tomatoes", "fruit trees", "a herb garden", "roses", "seedlings"],
    goals: ["in a small balcony", "through the winter", "from seed", "without chemicals"],
  },
  travel: {
    verbs: ["plan", "pack for", "book", "budget", "explore"],
    things: ["a train journey", "a weekend city break", "a hiking trip", "a long flight", "a road trip"],
    goals: ["with children", "on a tight budget", "in the off season", "alone"],
  },
  computing: {
    verbs: ["speed up", "back up", "secure", "debug", "set up"],
    things: ["a laptop", "a home network", "a database", "a web server", "a password manager"],
    goals: ["in ten minutes", "for a small team", "without losing data", "from scratch"],
  },
  music: {
    verbs: ["learn", "record", "practise", "mix", "tune"],
    things: ["the guitar", "a piano piece", "vocals", "a drum loop", "a podcast"],
    goals: ["at home", "as a beginner", "in a small room", "every day"],
  },
  fitness: {
    verbs: ["train for", "recover from", "start", "improve", "track"],
    things: ["a first marathon", "a knee injury", "strength training", "your posture", "a swimming habit"],
    goals: ["after forty", "with no equipment", "in winter", "safely"],
  },
  finance: {
    verbs: ["save for", "plan", "reduce", "track", "understand"],
    things: ["a house deposit", "retirement", "monthly bills", "your spending", "index funds"],
    goals: ["on a low income", "as a freelancer", "in a year", "without stress"],
  },
}
const tnames = Object.keys(topics)
const texts: string[] = []
const docs: { title: string; body: string; topic: string; year: number }[] = []
for (let i = 1; i <= 2000; i++) {
  const topic = tnames[(i - 1) % tnames.length],
    t = topics[topic]
  const v = pick(t.verbs),
    th = pick(t.things),
    g = pick(t.goals)
  const title = `How to ${v} ${th} ${g}`
  const body =
    `${title}. This guide covers the tools you need, the common mistakes, and a step by step method to ${v} ${th}. ` +
    `Readers who tried it ${g} said it took ${int(2, 9)} attempts to get right.`
  docs.push({ title, body, topic, year: int(2018, 2026) })
  texts.push(`${title}. ${body}`)
}
// the model folder the typescript-redis add-on installs, so `embed` gives back exactly these vectors. One
// text at a time, as `embed` does: a batch pads its shorter texts, and the quantized model's mean
// moves in the third decimal with the padding
env.allowRemoteModels = false
env.localModelPath = "/usr/local/lib/redis-apps/models/"
const embed = await pipeline("feature-extraction", "Xenova/all-MiniLM-L6-v2", { dtype: "q8" })
for (let i = 0; i < docs.length; i++) {
  const d = docs[i]
  const v = await embed(texts[i], { pooling: "mean", normalize: true })
  const vec = Buffer.from(Float32Array.from(v.data).buffer)
  cmd("HSET", `doc:${i + 1}`, "title", d.title, "body", d.body, "topic", d.topic, "year", d.year, "embedding", vec)
  keys++
}

// a leaderboard of 1,000 players
for (let i = 1; i <= 1000; i += 100) {
  const args: (string | number)[] = []
  for (let j = i; j < i + 100; j++) args.push(int(0, 100000), `player:${j}`)
  cmd("ZADD", "leaderboard:global", ...args)
}
keys++

// cities, for the geospatial lessons: longitude, latitude, name
const cities: [number, number, string][] = [
  [-0.1276, 51.5072, "London"],
  [2.3522, 48.8566, "Paris"],
  [13.405, 52.52, "Berlin"],
  [-3.7038, 40.4168, "Madrid"],
  [12.4964, 41.9028, "Rome"],
  [4.9041, 52.3676, "Amsterdam"],
  [16.3738, 48.2082, "Vienna"],
  [14.4378, 50.0755, "Prague"],
  [21.0122, 52.2297, "Warsaw"],
  [18.0686, 59.3293, "Stockholm"],
  [10.7522, 59.9139, "Oslo"],
  [12.5683, 55.6761, "Copenhagen"],
  [24.9384, 60.1699, "Helsinki"],
  [-6.2603, 53.3498, "Dublin"],
  [-9.1393, 38.7223, "Lisbon"],
  [23.7275, 37.9838, "Athens"],
  [28.9784, 41.0082, "Istanbul"],
  [37.6173, 55.7558, "Moscow"],
  [31.2357, 30.0444, "Cairo"],
  [3.3792, 6.5244, "Lagos"],
  [36.8219, -1.2921, "Nairobi"],
  [18.4241, -33.9249, "Cape Town"],
  [55.2708, 25.2048, "Dubai"],
  [72.8777, 19.076, "Mumbai"],
  [77.209, 28.6139, "Delhi"],
  [100.5018, 13.7563, "Bangkok"],
  [103.8198, 1.3521, "Singapore"],
  [106.8456, -6.2088, "Jakarta"],
  [121.4737, 31.2304, "Shanghai"],
  [116.4074, 39.9042, "Beijing"],
  [114.1694, 22.3193, "Hong Kong"],
  [126.978, 37.5665, "Seoul"],
  [139.6503, 35.6762, "Tokyo"],
  [135.5023, 34.6937, "Osaka"],
  [151.2093, -33.8688, "Sydney"],
  [144.9631, -37.8136, "Melbourne"],
  [174.7633, -36.8485, "Auckland"],
  [-74.006, 40.7128, "New York"],
  [-87.6298, 41.8781, "Chicago"],
  [-118.2437, 34.0522, "Los Angeles"],
  [-122.4194, 37.7749, "San Francisco"],
  [-122.3321, 47.6062, "Seattle"],
  [-79.3832, 43.6532, "Toronto"],
  [-73.5674, 45.5019, "Montreal"],
  [-123.1207, 49.2827, "Vancouver"],
  [-99.1332, 19.4326, "Mexico City"],
  [-58.3816, -34.6037, "Buenos Aires"],
  [-46.6333, -23.5505, "Sao Paulo"],
  [-43.1729, -22.9068, "Rio de Janeiro"],
  [-77.0428, -12.0464, "Lima"],
  [-74.0721, 4.711, "Bogota"],
  [-70.6693, -33.4489, "Santiago"],
]
cmd("GEOADD", "geo:cities", ...cities.flat())
keys++

// four sensors, one reading a minute for the first day of 2026, as time series with labels
const t0 = 1767225600000
const sensors = [
  ["1", "kitchen", "temperature", 21],
  ["2", "kitchen", "humidity", 45],
  ["3", "office", "temperature", 23],
  ["4", "office", "humidity", 40],
] as const
for (const [id, room, kind, base] of sensors) {
  cmd("TS.CREATE", `ts:sensor:${id}`, "LABELS", "room", room, "kind", kind, "sensor", id)
  keys++
  for (let m = 0; m < 1440; m += 240) {
    const args: (string | number)[] = []
    for (let k = m; k < m + 240; k++) {
      const value = base + 3 * Math.sin((k / 1440) * 2 * Math.PI) + (r() - 0.5)
      args.push(`ts:sensor:${id}`, t0 + k * 60000, value.toFixed(2))
    }
    cmd("TS.MADD", ...args)
  }
}

// a stream of 1,000 orders with fixed IDs, one a second from the start of 2026
const statuses = ["created", "paid", "shipped", "delivered", "cancelled"]
for (let i = 0; i < 1000; i++) {
  cmd(
    "XADD",
    "stream:orders",
    `${t0 + i * 1000}-0`,
    "order",
    10000 + i,
    "user",
    `user:${int(1, 200)}`,
    "product",
    `product:${int(1, 500)}`,
    "qty",
    int(1, 4),
    "status",
    pick(statuses),
  )
}
keys++

writeFileSync(`${out}/lab.resp`, Buffer.concat(chunks))
writeFileSync(`${out}/dbsize`, `${keys}\n`)
console.log(`${keys} keys`)
