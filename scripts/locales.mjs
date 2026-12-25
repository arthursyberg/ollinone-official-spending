// Writes priv/locales.json, how each locale writes amounts, dates and times, from what
// Node knows (the CLDR). Run `node scripts/locales.mjs` with a new Node to update it.
// Spending.Locale reads it, and says there what each field is.
import {readFileSync, writeFileSync} from "node:fs"

const money = readFileSync(new URL("../lib/spending/money.ex", import.meta.url), "utf8")
const currencies = [...money.matchAll(/~w\(([A-Z\s]+)\)/g)].flatMap(found => found[1].trim().split(/\s+/))
if (currencies.length < 150) throw new Error("the currencies are no longer found in money.ex")

const letters = [..."abcdefghijklmnopqrstuvwxyz"]
const pairs = letters.flatMap(a => letters.map(b => a + b))
// Node 26 crashes on this one, whose dates have something it doesn't know.
const broken = ["gd"]
const languages = [...pairs, ...pairs.flatMap(pair => letters.map(c => pair + c))]
const regions = [...pairs.map(pair => pair.toUpperCase()), "001", "150", "419"]
const scripts = ["Latn", "Cyrl", "Arab", "Hans", "Hant", "Deva", "Guru", "Beng", "Mtei", "Olck", "Adlm", "Tfng", "Vaii"]

// Digits as in the texts around them, and the calendar that banks use
const plain = tag => `${tag}-u-ca-gregory-nu-latn`
// Marks for the direction of text would be in the middle of an English one.
const clean = text => text.replace(/[\u200e\u200f\u061c]/g, "").replace(/\u202f/g, "\u00a0")

function read(tag) {
  const number = options => new Intl.NumberFormat(plain(tag), options)
  const parts = (format, value) => format.formatToParts(value).map(part => ({...part, value: clean(part.value)}))
  const whole = parts(number(), 1234567.5)
  const integers = whole.filter(part => part.type === "integer").map(part => part.value.length)
  const template = format => value => {
    let written = false
    return parts(format, value).map(part => {
      if (part.type === "currency") return "¤"
      if (part.type === "minusSign") return "−"
      if (!["integer", "group", "decimal", "fraction"].includes(part.type)) return part.value
      if (written) return ""
      written = true
      return "#"
    }).join("").trim()
  }
  const amount = template(number({style: "currency", currency: "EUR"}))

  // One for each month, as the words around it may differ too
  const days = options => Array.from({length: 12}, (_, month) => {
    const format = new Intl.DateTimeFormat(plain(tag), {timeZone: "UTC", ...options})
    return parts(format, Date.UTC(2026, month, 5)).map(part => {
      if (part.type === "day") return part.value === "05" ? "{dd}" : "{d}"
      if (part.type === "year") return part.value === "26" ? "{yy}" : "{y}"
      return part.value
    }).join("").replace(/\u00a0/g, " ")
  })

  const clock = new Intl.DateTimeFormat(plain(tag), {timeZone: "UTC", timeStyle: "short"})
  const at = hour => parts(clock, Date.UTC(2026, 0, 1, hour, 7))
  const half = hour => at(hour).find(part => part.type === "dayPeriod")?.value
  const time = at(9).map(part => {
    if (part.type === "hour") return part.value === "09" ? "{hh}" : "{h}"
    if (part.type === "minute") return "{m}"
    return part.type === "dayPeriod" ? "{half}" : part.value
  }).join("").replace(/\u00a0/g, " ")

  const weekday = new Intl.DateTimeFormat(plain(tag), {timeZone: "UTC", weekday: "short"})
  return {
    decimal: whole.find(part => part.type === "decimal").value,
    group: whole.find(part => part.type === "group")?.value ?? "",
    second: integers.at(-2),
    least: /\D/.test(clean(number().format(1234))) ? 4 : 5,
    positive: amount(1),
    negative: amount(-1),
    percent: template(number({style: "percent"}))(0.5),
    day: days({dateStyle: "medium"}),
    short_day: days({month: "short", day: "numeric"}),
    month: days({month: "short", year: "numeric"}),
    time,
    halves: half(9) ? [half(9), half(15)] : null,
    // Monday, June 1, 2026 first
    weekdays: Array.from({length: 7}, (_, n) => clean(weekday.format(Date.UTC(2026, 5, 1 + n)))),
    week_start: new Intl.Locale(tag).getWeekInfo().firstDay,
    symbols: Object.fromEntries(currencies.map(currency => {
      const format = number({style: "currency", currency})
      return [currency, parts(format, 1).find(part => part.type === "currency").value]
    })),
  }
}

// Only what is another than in the locale it is looked up in next
const known = {}
const written = []
function add(tag, parent) {
  const all = known[tag] = read(tag)
  const base = known[parent] ?? {}
  const {symbols, ...rest} = all
  const own = Object.fromEntries(
    Object.entries(rest).filter(([name, value]) => JSON.stringify(value) !== JSON.stringify(base[name])))
  const others = Object.entries(symbols).filter(([code, symbol]) => symbol !== (base.symbols?.[code] ?? code))
  if (others.length) own.symbols = Object.fromEntries(others)
  if (Object.keys(own).length) written.push([tag, own])
}

const has = tag => {
  const [found] = Intl.NumberFormat.supportedLocalesOf(tag)
  return found && new Intl.NumberFormat(tag).resolvedOptions().locale === tag
}

add("en", null)
for (const language of languages) {
  if (broken.includes(language) || !has(language)) continue
  if (language !== "en") add(language, "en")
  for (const region of regions) if (has(`${language}-${region}`)) add(`${language}-${region}`, language)
  for (const script of scripts) {
    const tag = `${language}-${script}`
    if (!has(tag)) continue
    add(tag, language)
    for (const region of regions) if (has(`${tag}-${region}`)) add(`${tag}-${region}`, tag)
  }
}

const lines = written.map(([tag, own]) => `${JSON.stringify(tag)}: ${JSON.stringify(own)}`)
writeFileSync(new URL("../priv/locales.json", import.meta.url), `{\n${lines.join(",\n")}\n}\n`)
console.log(`${lines.length} locales`)
