---
id: dates-and-intl
title: Dates and Intl
summary: "A `Date` is a single instant, stored as the number of milliseconds since the start of 1970 UTC. That one fact explains most of its quirks: the same instant reads differently in different time zones, so the local getters depend on the machine while the UTC getters are portable, and — the classic trap — months are numbered from zero. Formatting a date, a number or a list for a human is a separate job, and the `Intl` object does it properly for any locale: currency, grouping, long dates, lists and relative times. This lesson covers reading a `Date` safely and formatting with `Intl`."
minutes: 25
objectives:
  - "Create a `Date` from an ISO string and from `Date.now()`"
  - "Read a `Date` with `getTime`, `toISOString` and the UTC getters"
  - "Know that months are zero-based and local getters vary by machine"
  - "Format a number as currency and with grouping using `Intl.NumberFormat`"
  - "Format dates, lists and relative times with the other `Intl` formatters"
sources:
  - title: "MDN: Date"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Date
  - title: "MDN: Intl"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Intl
resources:
  - title: "MDN: Intl.NumberFormat"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Intl/NumberFormat
    kind: docs
    note: "Every option for formatting numbers, currency and units for a locale. The reference for the number-formatting half of this lesson."
  - title: "MDN: Intl.DateTimeFormat"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Intl/DateTimeFormat
    kind: reference
    note: "The date-and-time formatter, including the `timeZone` option that makes output deterministic — which this lesson leans on."
---

## A Date is a number of milliseconds

A `Date` object holds one thing: a count of milliseconds since the Unix epoch, midnight on 1 January 1970 UTC. Everything else is a view onto that number. Create one from an ISO 8601 string, and read the raw number with `getTime` and the canonical UTC string with `toISOString`:

```console runnable
$ mkdir -p ~/lab/the-standard-library/dates

$ cd ~/lab/the-standard-library/dates

$ cat > instant.ts <<'EOF'
const launch = new Date("2026-01-15T09:30:00Z")
console.log(launch.getTime())
console.log(launch.toISOString())
EOF

$ node instant.ts
1768469400000
2026-01-15T09:30:00.000Z
```

`getTime()` is the underlying number — `1768469400000` milliseconds since the epoch — and it is the right way to compare or subtract two dates, since it is just arithmetic. `toISOString()` always renders in UTC with the `Z` suffix, so it is the same on every machine; it is the string to log, store, or send. The `Z` means "Zulu," i.e. UTC.

For the current instant, `Date.now()` returns the millisecond number directly, and `new Date()` with no argument wraps it in an object.

## UTC getters are portable; local getters are not

To pull a date apart — year, month, day — a `Date` offers two parallel sets of getters. The UTC set (`getUTCFullYear`, `getUTCMonth`, …) reads the instant in UTC and gives the same answer everywhere. The plain set (`getFullYear`, `getMonth`, …) reads it in the machine's local time zone, so its answer depends on where the code runs. For anything portable — tests, stored values, servers — use the UTC getters:

```console runnable
$ cat > parts.ts <<'EOF'
const launch = new Date("2026-01-15T09:30:00Z")
console.log(launch.getUTCFullYear())
console.log(launch.getUTCMonth())
console.log(launch.getUTCDate())
EOF

$ node parts.ts
2026
0
15
```

The year is `2026` and the day of the month is `15`, as you would expect. But look at the month: `0`. **Months are zero-based** — January is `0`, December is `11`. This is one of the most reliable sources of off-by-one bugs in all of JavaScript, inherited from an old C library and never fixed. The day of the month (`getUTCDate`) is one-based, so a date can legitimately read month `0`, date `15`. Burn it in: add one to a month before you show it.

```quiz
id: di-month-zero
question: "For `new Date(\"2026-01-15T09:30:00Z\")`, what does `getUTCMonth()` return?"
options:
  - text: "`0` — months are zero-based, so January is 0"
    correct: true
  - "`1` — January is the first month"
  - "`15` — it returns the day"
  - "`\"January\"`"
explain: "`getMonth` and `getUTCMonth` number months from 0 (January) to 11 (December). The *day* of the month, from `getUTCDate`, is one-based. Mixing these up is a classic off-by-one bug."
```

## Intl.NumberFormat: numbers for humans

Reading a date's parts is one thing; showing a value to a person in their own conventions is another, and you should never build that by hand. `Intl.NumberFormat` formats a number for a locale — grouping separators, decimal places, currency symbols. Create a formatter once with a locale and options, then call `format`:

```console runnable
$ cat > money.ts <<'EOF'
const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" })
console.log(usd.format(1234.5))

const plain = new Intl.NumberFormat("en-US")
console.log(plain.format(1234567.89))
EOF

$ node money.ts
$1,234.50
1,234,567.89
```

The currency formatter added the `$`, grouped the thousands, and padded to two decimal places — `$1,234.50`, not `$1234.5`. The plain formatter grouped `1,234,567.89` with commas. Pass a different locale, like `"de-DE"`, and the separators and symbol placement change to match. Pinning the locale to `"en-US"` here makes the output deterministic; with no locale argument, the formatter uses the machine's default, which varies.

## The other Intl formatters

The same pattern — construct with a locale, then `format` — covers dates, lists and relative times. For dates, pass `timeZone: "UTC"` so the output does not depend on the machine:

```console runnable
$ cat > format.ts <<'EOF'
const date = new Date("2026-01-15T09:30:00Z")
const long = new Intl.DateTimeFormat("en-US", { dateStyle: "long", timeZone: "UTC" })
console.log(long.format(date))

const list = new Intl.ListFormat("en-US", { style: "long", type: "conjunction" })
console.log(list.format(["ada", "linus", "grace"]))

const rel = new Intl.RelativeTimeFormat("en-US", { numeric: "auto" })
console.log(rel.format(-1, "day"))
console.log(rel.format(3, "hour"))
EOF

$ node format.ts
January 15, 2026
ada, linus, and grace
yesterday
in 3 hours
```

`DateTimeFormat` with `dateStyle: "long"` wrote `January 15, 2026` — month spelled out, no zero-based arithmetic for you to get wrong. `ListFormat` joined the names with the right commas and `and`. `RelativeTimeFormat` with `numeric: "auto"` was clever enough to say `yesterday` for `-1` day rather than "1 day ago," and `in 3 hours` for a positive count. These are the tools to reach for instead of string-concatenating human text — they are built in, correct, and localizable.

```quiz
id: di-intl-pattern
question: "What is the shape of using an `Intl` formatter?"
options:
  - text: "Construct it once with a locale and options, then call `.format(value)`"
    correct: true
  - "Call a static method like `Intl.format(value, locale)`"
  - "Set a global locale, then call `value.toLocale()`"
  - "Pass the value to the constructor and read a `.text` property"
explain: "Every `Intl` formatter follows the same pattern: `new Intl.NumberFormat(locale, options)` (or `DateTimeFormat`, `ListFormat`, `RelativeTimeFormat`), then `.format(...)`. Constructing once and reusing the formatter is also faster than rebuilding it per call."
```

```mistakes
- **Reading `getMonth()` as the calendar month.** It is zero-based: January is `0`. Add one before displaying, or use `Intl.DateTimeFormat` and let it name the month.
- **Using local getters in tests or stored data.** `getFullYear`/`getHours` depend on the machine's time zone, so the same instant reads differently elsewhere. Use the `getUTC*` getters or `toISOString` for anything portable.
- **Parsing non-ISO date strings.** `new Date("01/02/2026")` is interpreted differently across engines and locales. Stick to ISO 8601 (`"2026-01-02"`) for reliable parsing.
- **Hand-formatting numbers and dates.** Concatenating `"$" + price.toFixed(2)` breaks for other locales and large numbers. `Intl.NumberFormat` handles grouping, currency and locale correctly.
```

## Practice

```task
id: di-format-price
title: Format a price as US currency
goal: |
  Work in `~/lab/the-standard-library/dates`. Write `price.ts` that formats the number `2500` as US dollars using `Intl.NumberFormat` with the `"en-US"` locale and `style: "currency"`, `currency: "USD"`, and prints the result.

  The output must be exactly:

  ```
  $2,500.00
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/dates
hints:
  - 'Construct `new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" })`.'
  - 'Call `.format(2500)` on it.'
  - 'Currency style pads to two decimals and adds the grouping comma.'
checks:
  - name: It prints the price as US currency
    run: cd /home/learner/lab/the-standard-library/dates && node price.ts
    expect: "$2,500.00"
  - name: It uses Intl.NumberFormat with the en-US locale
    run: cd /home/learner/lab/the-standard-library/dates && grep -q 'Intl.NumberFormat' price.ts && grep -q 'en-US' price.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/dates
  cat > price.ts <<'EOF'
  const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" })
  console.log(usd.format(2500))
  EOF
  node price.ts
```

```task
id: di-utc-parts
title: Read a Date in UTC
goal: |
  Still in `~/lab/the-standard-library/dates`, write `when.ts` that takes the instant `"2026-07-04T18:00:00Z"`, and prints its UTC year, its UTC month *as a human sees it* (1-based, so add one), and its UTC day — one per line.

  The output must be exactly:

  ```
  2026
  7
  4
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/dates
hints:
  - 'Build the date with `new Date("2026-07-04T18:00:00Z")`.'
  - 'Use the UTC getters: `getUTCFullYear`, `getUTCMonth`, `getUTCDate`.'
  - '`getUTCMonth()` returns 6 for July, so print `getUTCMonth() + 1`.'
checks:
  - name: It prints the UTC year, 1-based month, and day
    run: cd /home/learner/lab/the-standard-library/dates && node when.ts
    expect: |
      2026
      7
      4
  - name: It uses the UTC getters and adds one to the month
    run: cd /home/learner/lab/the-standard-library/dates && grep -q 'getUTCMonth' when.ts && grep -q '+ 1' when.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/dates
  cat > when.ts <<'EOF'
  const d = new Date("2026-07-04T18:00:00Z")
  console.log(d.getUTCFullYear())
  console.log(d.getUTCMonth() + 1)
  console.log(d.getUTCDate())
  EOF
  node when.ts
```
