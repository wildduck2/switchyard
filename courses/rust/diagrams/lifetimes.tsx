import { Box, Figure, Text } from "@switchyard/diagrams"

/** one listing of main, its lines numbered as in src/main.rs, and how long each thing lasts */
type Listing = {
  title: string
  lines: string[]
  /** the lines string2 lives through: from its let to the end of the inner block */
  string2: [number, number]
  /** the lines 'a must cover: from the call to longest to the last use of result */
  region: [number, number]
  ok: boolean
  note: string
}

const LISTINGS: Listing[] = [
  {
    title: "Listing 10-22: compiles",
    lines: [
      "fn main() {",
      '    let string1 = String::from("long string is long");',
      "",
      "    {",
      '        let string2 = String::from("xyz");',
      "        let result = longest(string1.as_str(), string2.as_str());",
      '        println!("The longest string is {result}");',
      "    }",
      "}",
    ],
    string2: [9, 12],
    region: [10, 11],
    ok: true,
    note: "inside both bars",
  },
  {
    title: "Listing 10-23: E0597",
    lines: [
      "fn main() {",
      '    let string1 = String::from("long string is long");',
      "    let result;",
      "    {",
      '        let string2 = String::from("xyz");',
      "        result = longest(string1.as_str(), string2.as_str());",
      "    }",
      '    println!("The longest string is {result}");',
      "}",
    ],
    string2: [9, 11],
    region: [10, 12],
    ok: false,
    note: "'a outlasts string2",
  },
]

const LINE = 24

/** the two calls of longest<'a>(x: &'a str, y: &'a str) -> &'a str from the Book, with the region 'a beside each */
export function LongestRegions({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 900 600"
      label="Two versions of main that call longest<'a>(x: &'a str, y: &'a str) -> &'a str, each with three bars beside its lines. In Listing 10-22, string1 lives from line 6 to the end of main on line 13, string2 from line 9 to the end of the inner block on line 12, and 'a, the region where result is used, runs from the call on line 10 to the println! on line 11. That is inside both bars, so it compiles. In Listing 10-23, the inner block ends on line 11, so string2 lives from line 9 to line 11, but result is printed on line 12, so 'a runs from line 10 to line 12 and outlasts string2: E0597, string2 does not live long enough."
      caption={caption}
    >
      {LISTINGS.map((listing, i) => {
        const top = 20 + i * 290
        const y = (n: number) => top + 40 + (n - 5) * LINE
        const bar = (from: number, to: number) => ({ y: y(from) - 10, h: y(to) - y(from) + 20 })
        return (
          <g key={listing.title}>
            <Text x={20} y={top + 8} anchor="start" bold size={14}>
              {listing.title}
            </Text>
            {listing.lines.map((text, j) => (
              <g key={`${j}-${text}`}>
                <Text x={40} y={y(j + 5)} mono size={11} muted anchor="end">
                  {j + 5}
                </Text>
                <Text x={52} y={y(j + 5)} mono size={11} anchor="start">
                  {text}
                </Text>
              </g>
            ))}
            <Text x={583} y={top + 22} mono size={12} bold>
              string1
            </Text>
            <Box x={570} w={26} r={4} tone="muted" {...bar(6, 13)} />
            <Text x={653} y={top + 22} mono size={12} bold>
              string2
            </Text>
            <Box x={640} w={26} r={4} tone="muted" {...bar(...listing.string2)} />
            <Text x={723} y={top + 22} mono size={12} bold>
              'a
            </Text>
            <Box x={710} w={26} r={4} tone={listing.ok ? "success" : "danger"} {...bar(...listing.region)} />
            <Text x={750} y={y(listing.region[1])} anchor="start" size={12} muted>
              {listing.note}
            </Text>
            {!listing.ok && (
              <Text x={750} y={y(listing.string2[1])} anchor="start" size={12} muted>
                string2 dropped here
              </Text>
            )}
          </g>
        )
      })}
    </Figure>
  )
}
