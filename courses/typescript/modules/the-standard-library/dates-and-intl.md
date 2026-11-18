---
id: dates-and-intl
title: Dates and Intl
summary: "A `Date` is a single instant, stored as the number of milliseconds since the start of 1970 UTC. That fact explains most of its quirks. The same instant reads differently in different time zones, so the local getters depend on the machine while the UTC getters give the same answer everywhere. Months are also numbered from zero, a common source of bugs. Formatting a date, a number or a list for a person is a separate job, and the `Intl` object does it for any locale, including currency, grouping, long dates, lists and relative times. This lesson covers reading a `Date` safely and formatting with `Intl`."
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
    note: "The date-and-time formatter, including the `timeZone` option this lesson uses to make output the same on every machine."
---

## A Date is a number of milliseconds

A `Date` object holds one thing, a count of milliseconds since the Unix epoch, midnight on 1 January 1970 UTC. Everything else is a view of that number. Create one from an ISO 8601 string, then read the raw number with `getTime` and the standard UTC string with `toISOString`:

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

`getTime()` is the underlying number, `1768469400000` milliseconds since the epoch. Compare or subtract two dates through it, because then it is plain arithmetic. `toISOString()` always renders in UTC with a `Z` suffix, so it is the same on every machine, and it is the string to log, store or send. The `Z` stands for "Zulu", the military name for UTC.

For the current instant, `Date.now()` returns the millisecond number directly, and `new Date()` with no argument wraps it in an object.

## UTC getters are portable, local getters are not

To pull a date apart into year, month and day, a `Date` offers two parallel sets of getters. The UTC set (`getUTCFullYear`, `getUTCMonth`, …) reads the instant in UTC and gives the same answer everywhere. The plain set (`getFullYear`, `getMonth`, …) reads it in the machine's local time zone, so its answer depends on where the code runs. For anything portable, such as tests, stored values and servers, use the UTC getters:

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

The year is `2026` and the day of the month is `15`, as you would expect. The month is `0`. Months are zero-based, so January is `0` and December is `11`. JavaScript copied this from Java's first `Date` class in 1995, and it has caused off-by-one bugs ever since. The day of the month, from `getUTCDate`, is one-based, so a valid date can read month `0`, day `15`. Add one to a month before you show it.

```quiz
id: di-month-zero
question: "For `new Date(\"2026-01-15T09:30:00Z\")`, what does `getUTCMonth()` return?"
options:
  - text: "`0`, because months are zero-based and January is 0"
    correct: true
  - "`1`, because January is the first month"
  - "`15`, because it returns the day of the month"
  - "`\"January\"`, because it returns the month's name"
explain: "`getMonth` and `getUTCMonth` number months from 0 (January) to 11 (December). The day of the month, from `getUTCDate`, is one-based. Mixing the two up is a common off-by-one bug."
```

## Intl.NumberFormat: numbers for humans

Showing a value to a person in their own conventions is a different job from reading a date's parts, and it is easy to get wrong by hand. `Intl.NumberFormat` formats a number for a locale, with grouping separators, decimal places and currency symbols. Create a formatter once with a locale and options, then call `format`:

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

The currency formatter added the `$`, grouped the thousands and padded to two decimal places, giving `$1,234.50` rather than `$1234.5`. The plain formatter grouped `1,234,567.89` with commas. Pass a different locale and the separators and symbol placement change to match. With `"de-DE"` and `currency: "EUR"`, the same `1234.5` prints as `1.234,50 €`. Pinning the locale to `"en-US"` here makes the output the same on every machine. With no locale argument, the formatter uses the machine's default, which varies.

## The other Intl formatters

The same pattern (construct with a locale, then `format`) covers dates, lists and relative times. For dates, pass `timeZone: "UTC"` so the output does not depend on the machine:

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

`DateTimeFormat` with `dateStyle: "long"` wrote `January 15, 2026`, with the month spelled out and no zero-based month to get wrong. `ListFormat` joined the names with the right commas and `and`. `RelativeTimeFormat` with `numeric: "auto"` said `yesterday` for `-1` day, where the default `numeric: "always"` says `1 day ago`, and it said `in 3 hours` for a positive count. Use these formatters instead of building text for people by joining strings. They are built in, correct and work in any locale.

```quiz
id: di-intl-pattern
question: "What is the shape of using an `Intl` formatter?"
options:
  - text: "Construct it once with a locale and options, then call `.format(value)`, because the formatter holds the settings"
    correct: true
  - "Call a static method such as `Intl.format(value, locale)`, because `Intl` is a namespace of functions"
  - "Set a global locale, then call `value.toLocale()`, because formatting reads a global setting"
  - "Pass the value to the constructor and read a `.text` property, because each formatter wraps one value"
explain: "Every `Intl` formatter follows the same pattern. Construct it with `new Intl.NumberFormat(locale, options)` (or `DateTimeFormat`, `ListFormat` or `RelativeTimeFormat`), then call `.format(...)`. Building it once and reusing it is also faster than building a new one per call."
```

```mistakes
- **Reading `getMonth()` as the calendar month.** It is zero-based, so January is `0`. Add one before displaying it, or use `Intl.DateTimeFormat` and let it name the month.
- **Using local getters in tests or stored data.** `getFullYear` and `getHours` depend on the machine's time zone, so the same instant reads differently elsewhere. Use the `getUTC*` getters or `toISOString` for anything portable.
- **Parsing non-ISO date strings.** `new Date("01/02/2026")` is not covered by the standard, so engines may read it differently. Stick to ISO 8601. Even then, a date alone such as `"2026-01-02"` is read as UTC midnight, while a date and time with no `Z` or offset, such as `"2026-01-02T00:00"`, is read as local time.
- **Hand-formatting numbers and dates.** `"$" + price.toFixed(2)` gives `$1234567.00` for a large price, with no grouping, and it suits only one locale. `Intl.NumberFormat` handles grouping, currency and locale.
```

## Practice

```task
id: di-format-price
title: Format a price as US currency
goal: |
  Work in `~/lab/the-standard-library/dates`. Write `price.ts` that formats the number `2500` as US dollars using `Intl.NumberFormat` with the `"en-US"` locale and the options `style: "currency"` and `currency: "USD"`, and prints the result.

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
  Still in `~/lab/the-standard-library/dates`, write `when.ts` that takes the instant `"2026-07-04T18:00:00Z"` and prints its UTC year, its UTC month as people count it (1-based, so add one) and its UTC day, one per line.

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
