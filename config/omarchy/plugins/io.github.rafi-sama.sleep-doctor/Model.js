.pragma library

// All of Sleep Doctor's reasoning, free of I/O and of QML so it can be tested
// with fixtures. Times are epoch milliseconds unless a name says otherwise.
//
//   snapshot (before, after) + journal cycles -> record (stored, one per sleep)
//   records -> groups (what the user calls "a sleep") -> verdict

// ---------------------------------------------------------------- thresholds

// Fuel gauges drift by about half a percent as the load drops, which over less
// than half an hour swamps a normal sleep's drain.
var RATE_MIN_S = 30 * 60
// Below this, entering and leaving sleep is too much of the total to judge.
var JUDGE_MIN_S = 10 * 60
// Healthy laptops lose 0.2-1% an hour asleep; powered off they lose about none.
var DRAIN_PER_HOUR = 1.5
var DRAIN_PER_HOUR_HIBERNATE = 0.3
// A worn battery can show a high rate from one gauge step, so ask for a real loss.
var DRAIN_MIN_PCT = 3
var DEEP_NONE = 0.1
var DEEP_GOOD = 0.7
// Waking up once or twice happens; from three, something is doing it.
var WAKES_MANY = 3
// logind puts a laptop with a closed lid back to sleep 30 s after a stray
// wake, and Omarchy's idle timers within a few minutes.
var MERGE_GAP_MS = 3 * 60 * 1000
// Suspend-then-hibernate goes from one to the other in a few seconds.
var HANDOVER_GAP_MS = 10 * 1000
// Entering and leaving sleep keeps the CPU up for this long at most; a machine
// that stays up longer while "asleep" is not sleeping, and must not be excused.
var TRANSITION_MAX_S = 5

// A gauge corrects a battery's capacity by up to a tenth after a full charge.
var SWAP_CHANGE = 0.2

var MAX_RECORDS = 1000
var MAX_AGE_MS = 90 * 24 * 3600 * 1000
// Normal records are under 2 KB; these caps keep startup bounded even if a
// state file grows huge or is corrupted.
var MAX_RECORD_CHARS = 64 * 1024
var MAX_HISTORY_BYTES = 4 * 1024 * 1024
var MAX_HISTORY_LINES = 20000
var MAX_NOTE_BYTES = 256 * 1024

var ATTENTION = ["lost", "failed", "noDeep", "waking", "drained"]
var USER_WAKES = ["lid", "power", "sleepKey", "keyboard", "poweredOn"]

// ------------------------------------------------------------------ snapshot

// Device names and log text come from hardware and other programs.
function clean(value, max) {
  return String(value === undefined || value === null ? "" : value)
    .replace(/[\u0000-\u001f\u007f-\u009f\u2028-\u202e\u2066-\u2069]+/g, " ").trim().slice(0, max || 60)
}

// Neutralizes markup-like tags before dynamic text reaches host-owned tooltip
// sinks whose Text.textFormat the plugin cannot set. Uses a zero-width space
// after `<` rather than HTML entities so Text.PlainText sinks stay readable.
function neutralizeMarkup(value) {
  return String(value === undefined || value === null ? "" : value)
    .replace(/<(?=[A-Za-z\/!?])/g, "<\u200b")
}

function num(value) {
  return /^-?\d+$/.test(String(value)) ? Number(value) : null
}

// Turns `grep "" <files>` output ("path:value" lines) into one plain object.
// Every file is optional.
function parseSnapshot(text, now) {
  var files = {}
  var irqs = {}
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    var irq = line.match(/^\/proc\/interrupts:\s*(\d+):.*?(?:-(?:edge|fasteoi|level)|\samd_gpio\s+\d+)\s+(.+)$/)
    if (irq) { irqs[irq[1]] = clean(irq[2]); continue }
    // Supply names may hold colons (ucsi-source-psy-USBC000:001), file names don't.
    var kv = line.match(/^(\/(?:sys|proc)\/.*?\/[a-z_]+|\/proc\/uptime):(.*)$/)
    if (kv && !(kv[1] in files)) files[kv[1]] = kv[2].trim()
  }

  function stat(name) { return num(files["/sys/power/suspend_stats/" + name]) }

  var lid = null
  var supplies = {}
  var sources = {}
  for (var path in files) {
    var part = path.match(/^\/sys\/class\/(power_supply|wakeup)\/([^/]+)\/(.+)$/)
    if (part) {
      var into = part[1] === "wakeup" ? sources : supplies
      if (!into[part[2]]) into[part[2]] = {}
      into[part[2]][part[3]] = files[path]
    } else if (path.indexOf("/proc/acpi/button/lid/") === 0) {
      lid = /open/.test(files[path]) ? "open" : "closed"
    }
  }

  var wake = []
  for (var id in sources) {
    var s = sources[id]
    var count = num(s.event_count)
    if (!count) continue
    var kind = wakeKind(s)
    wake.push({ id: id, kind: kind.id, name: kind.name, n: count, ms: num(s.last_change_ms) })
  }

  var irqNumber = num(files["/sys/power/pm_wakeup_irq"])
  var mode = String(files["/sys/power/mem_sleep"] || "").match(/\[(\w+)\]/)
  return {
    at: now,
    boot: clean(files["/proc/sys/kernel/random/boot_id"]).replace(/-/g, ""),
    up: parseFloat(files["/proc/uptime"]) || 0,
    mode: mode ? mode[1] : "",
    battery: readBatteries(supplies),
    ac: readCharger(supplies),
    lid: lid,
    hw: stat("total_hw_sleep"),
    hwLast: stat("last_hw_sleep"),
    hwMax: stat("max_hw_sleep"),
    ok: stat("success"),
    fail: stat("fail"),
    failStep: clean(files["/sys/power/suspend_stats/last_failed_step"]),
    failDevice: clean(files["/sys/power/suspend_stats/last_failed_dev"]),
    irq: irqNumber,
    irqName: irqNumber === null ? "" : (irqs[irqNumber] || ""),
    wake: wake
  }
}

function systemBattery(supply) {
  return supply.type === "Battery" && supply.present !== "0" && supply.scope !== "Device"
}

// One level for the whole machine: { now, full, id }, or null without a battery.
function readBatteries(supplies) {
  var found = []
  for (var name in supplies) {
    var s = supplies[name]
    if (!systemBattery(s)) continue
    var volts = num(s.voltage_min_design)
    var now = num(s.energy_now), full = num(s.energy_full), unit = "energy"
    if (now === null || !(full > 0)) {
      now = num(s.charge_now)
      full = num(s.charge_full)
      unit = "charge"
      // Charge only adds up across packs as energy. The design voltage is used
      // because the live one recovers during sleep and would hide drain.
      if (now !== null && full > 0 && volts > 0) {
        now = now * volts / 1e6
        full = full * volts / 1e6
        unit = "energy"
      }
    }
    if (now === null || !(full > 0)) {
      now = num(s.capacity)
      full = 100
      unit = "percent"
    }
    if (now === null) continue
    found.push({ now: now, full: full, unit: unit,
      id: name + "/" + (s.energy_full_design || s.charge_full_design || "") })
  }
  if (found.length === 0) return null
  var sameUnit = found.every(function(b) { return b.unit === found[0].unit })
  var total = { now: 0, full: 0, id: found.map(function(b) { return b.id }).sort().join(",") }
  found.forEach(function(b) {
    total.now += sameUnit ? b.now : b.now / b.full * 100
    total.full += sameUnit ? b.full : 100
  })
  return total
}

function readCharger(supplies) {
  var known = false
  for (var name in supplies) {
    var s = supplies[name]
    if (s.type === "Battery") {
      if (systemBattery(s) && /^(Charging|Full|Not charging)$/.test(s.status)) return true
      continue
    }
    if (s.scope === "Device" || num(s.online) === null) continue
    known = true
    if (num(s.online) > 0) return true
  }
  return known ? false : null
}

// What a /sys/class/wakeup source stands for. "ignored" ones fire as a side
// effect of waking up (bridges, the embedded controller), so they name nobody.
function wakeKind(source) {
  var name = clean(source.name)
  if (/^PNP0C0D/.test(name)) return { id: "lid", name: "" }
  if (/^(PNP0C0C|LNXPWRBN)/.test(name)) return { id: "power", name: "" }
  if (/^(PNP0C0E|LNXSLPBN)/.test(name)) return { id: "sleepKey", name: "" }
  if (/^(Mains|USB)/.test(source["device/type"] || "") || /^ACPI0003/.test(name)) return { id: "charger", name: "" }
  if (/^PNP0C0A/.test(name) || source["device/type"] === "Battery") return { id: "battery", name: "" }
  if (/^(PNP0B00|alarmtimer|rtc)/.test(name)) return { id: "timer", name: "" }
  if (/^(PNP0303|serio0|i8042)/.test(name)) return { id: "keyboard", name: "" }
  var product = clean(source["device/product"])
  if (product !== "") {
    var maker = clean(source["device/manufacturer"])
    return { id: "usb", name: clean(maker === "" || product.indexOf(maker) === 0 ? product : maker + " " + product) }
  }
  var pci = String(source["device/class"] || "")
  if (/^0x02/.test(pci)) return { id: "network", name: "" }
  if (/^0x0c03/.test(pci)) return { id: "usbPort", name: "" }
  if (/^i2c-/.test(name)) return { id: "touch", name: clean(source["device/name"] || name.slice(4)) }
  if (pci !== "" || /^(device:|PNP0C09|PNP0A|LNX)/.test(name)) return { id: "ignored", name: name }
  return { id: "device", name: name }
}

function irqKind(name) {
  if (/^rtc/.test(name)) return { id: "timer", name: "" }
  if (/^i8042/.test(name)) return { id: "keyboard", name: "" }
  if (/^xhci/.test(name)) return { id: "usbPort", name: "" }
  // Interrupts shared by many things say only that the firmware passed it on.
  if (name === "" || /^(acpi|pinctrl|INT3|intel-gpio|amd_gpio|PCIe|pciehp)/i.test(name)) return null
  return { id: "device", name: name }
}

// ------------------------------------------------------------------- journal

// `journalctl -o json` lines -> suspend and hibernate cycles, oldest first.
// A cycle still open in an earlier boot never came back. `currentBoot` tells
// those from one that is under way.
// The text is newest first: journalctl can't do otherwise when it is asked to
// search and to stop at a number of lines.
function parseJournal(text, currentBoot) {
  var events = []
  String(text || "").split("\n").reverse().forEach(function(line) {
    if (line === "") return
    try {
      var entry = JSON.parse(line)
      if (typeof entry.MESSAGE !== "string") return
      var at = Number(entry.__REALTIME_TIMESTAMP) / 1000
      if (!(at > 0)) return
      events.push({ at: at, mono: Number(entry.__MONOTONIC_TIMESTAMP) / 1000,
        source: Number(entry._SOURCE_MONOTONIC_TIMESTAMP) / 1000 || 0,
        boot: String(entry._BOOT_ID || ""), kernel: entry._TRANSPORT === "kernel",
        text: clean(entry.MESSAGE, 160) })
    } catch (e) {
      // A line cut short; the others still count.
    }
  })

  var cycles = []
  var open = null
  var last = null
  function loseOpen(boot) {
    if (open && open.boot !== boot) {
      open.lost = true
      cycles.push(open)
    }
    open = null
  }

  events.forEach(function(e) {
    if (open && open.boot !== e.boot) loseOpen(e.boot)
    var entry = e.kernel && e.text.match(/^PM: (?:suspend entry \((\w+)\)|hibernation: hibernation entry)/)
    if (entry) {
      open = { boot: e.boot, kind: entry[1] || "hibernate", start: e.at, end: e.at,
        mono0: e.mono, mono1: null, source: e.source, lost: false, shallow: false, problem: "", wokeBy: "" }
      last = null
    } else if (e.kernel && open && /^PM: (suspend|hibernation: hibernation) exit/.test(e.text)) {
      open.end = Math.max(e.at, open.start)
      // journald may be frozen before it stamps the entry line; the kernel's
      // own stamps then show the sleep was longer.
      var bySource = open.source > 0 && e.source > 0 ? e.source - open.source : 0
      if (bySource > open.end - open.start + 5000) open.start = open.end - bySource
      open.mono1 = e.mono
      cycles.push(open)
      last = open
      open = null
    } else {
      var cycle = open || (last && last.boot === e.boot && e.at - last.end < 2000 ? last : null)
      if (!cycle) return
      if (e.kernel) {
        if (/didn't reach deepest state|did not enter .*!!!/.test(e.text)) cycle.shallow = true
        else if (/failed to (suspend|power down)|of devices failed|Freezing .*(failed|aborted)|rolling back/.test(e.text) && cycle.problem === "") cycle.problem = e.text
      } else if (/^Lid opened/.test(e.text)) cycle.wokeBy = "lid"
      else if (/^Power key pressed/.test(e.text)) cycle.wokeBy = "power"
    }
  })
  if (open && currentBoot !== "") loseOpen(currentBoot)
  return cycles
}

// Cycles that belong to one request to sleep.
function splitSleeps(cycles) {
  var sleeps = []
  cycles.forEach(function(c) {
    var prev = sleeps[sleeps.length - 1]
    var tail = prev && prev[prev.length - 1]
    if (tail && !tail.lost && tail.boot === c.boot && tail.kind !== "hibernate" && c.kind === "hibernate"
        && c.start - tail.end <= HANDOVER_GAP_MS) prev.push(c)
    else sleeps.push([c])
  })
  return sleeps
}

// Seconds the cycle was really down, leaving out the moments it took to get
// there and back.
function cycleSeconds(c) {
  var total = (c.end - c.start) / 1000
  var awake = c.mono1 === null ? 0 : Math.max(0, (c.mono1 - c.mono0) / 1000)
  return Math.max(0, total - Math.min(awake, TRANSITION_MAX_S))
}

// -------------------------------------------------------------------- record

// New records for what the journal and the two snapshots show, skipping sleeps
// already in `records`. `before` and `after` surround the newest sleep; either
// may be null. `latest` is any current snapshot: its last_hw_sleep still
// describes the newest cycle of this boot when nothing was captured around it.
function newRecords(records, cycles, before, after, latest) {
  var found = []
  var sleeps = splitSleeps(cycles)
  var boot = latest ? latest.boot : ""
  sleeps.forEach(function(sleep, index) {
    var start = sleep[0].start, end = sleep[sleep.length - 1].end
    var covered = records.some(function(r) { return start < r.end + 1000 && end > r.start - 1000 })
    if (covered) return
    var b = before && before.boot === sleep[0].boot && start >= before.at - 2000 && start - before.at < 120000 ? before : null
    var a = after && after.boot === sleep[0].boot && after.at >= end - 2000 && after.at - end < 120000 ? after : null
    var newest = index === sleeps.length - 1 && sleep[0].boot === boot ? latest : null
    found.push(makeRecord(sleep, b, a, newest))
  })
  // Without a journal, or with the sleep refused before the kernel logged it,
  // the snapshots are all there is.
  if (before && after && !found.some(function(r) { return r.end > before.at && r.start < after.at })
      && !records.some(function(r) { return r.end > before.at && r.start < after.at }))
    found.push(recordFromSnapshots(before, after))
  // Started afresh with the last sleep never finished.
  if (before && !after && latest && before.boot !== latest.boot
      && !found.concat(records).some(function(r) { return r.boot === before.boot && r.end >= before.at - 1000 }))
    found.push(recordFromSnapshots(before, latest))
  return found
}

function sameRun(before, after) {
  return !!before && !!after && before.boot === after.boot && after.up >= before.up
}

function failure(before, after, problem) {
  if (sameRun(before, after) && before.fail !== null && after.fail > before.fail)
    return { step: after.failStep, device: after.failDevice, text: problem }
  return problem !== "" ? { step: "", device: "", text: problem } : null
}

function makeRecord(sleep, before, after, latest) {
  var first = sleep[0], last = sleep[sleep.length - 1]
  var record = {
    boot: first.boot,
    start: Math.round(first.start),
    end: Math.round(last.end),
    kind: last.kind,
    handover: sleep.length > 1,
    lost: last.lost,
    seconds: 0,
    suspendSeconds: 0,
    deepSeconds: null,
    deepWhy: "",
    clockStep: 0,
    failure: null,
    cause: null,
    irq: "",
    sources: [],
    before: trim(before),
    after: trim(after)
  }
  sleep.forEach(function(c) {
    var s = cycleSeconds(c)
    record.seconds += s
    if (c.kind !== "hibernate") record.suspendSeconds += s
  })
  if (last.lost) return record

  if (sameRun(before, after)) {
    // Uptime counts sleep and ignores changes to the clock.
    var elapsed = after.up - before.up
    var step = Math.round((after.at - before.at) / 1000 - elapsed)
    if (Math.abs(step) > 5) {
      record.clockStep = step
      record.start = Math.round(record.end - elapsed * 1000)
      if (sleep.length === 1) {
        record.seconds = elapsed
        if (last.kind !== "hibernate") record.suspendSeconds = elapsed
      }
    }
  }

  var problem = ""
  sleep.forEach(function(c) { if (problem === "") problem = c.problem })
  record.failure = failure(before, after, problem)
  readDeep(record, sleep, before, after, latest)
  readCause(record, last, before, after)
  return record
}

function recordFromSnapshots(before, after) {
  var same = sameRun(before, after)
  var elapsed = same ? after.up - before.up : Math.max(0, (after.at - before.at) / 1000)
  var slept = !same || before.ok === null || after.ok > before.ok
  var failed = failure(before, after, "")
  var end = same ? after.at : before.at
  var cycle = { boot: before.boot, kind: before.mode, start: same ? end - elapsed * 1000 : end, end: end,
    mono0: 0, mono1: null, lost: !same, shallow: false, problem: "", wokeBy: "" }
  var record = makeRecord([cycle], before, same ? after : null, null)
  if (same && !slept) {
    // The counters don't cover hibernation, so a long gap is no failure.
    if (failed || elapsed < 60) record.failure = failed || { step: "", device: "", text: "" }
    else record.kind = ""
  }
  return record
}

function trim(snapshot) {
  return snapshot ? { at: snapshot.at, battery: snapshot.battery, ac: snapshot.ac, lid: snapshot.lid } : null
}

function readDeep(record, sleep, before, after, latest) {
  var suspends = sleep.filter(function(c) { return c.kind !== "hibernate" })
  if (suspends.length === 0) { record.deepWhy = "hibernated"; return }
  // S3 hands the whole machine to the firmware: there is nothing to measure.
  if (suspends[0].kind === "deep") { record.deepWhy = "s3"; return }
  var view = after || latest
  // Only a driver that measures deep sleep sets max_hw_sleep, so zero there
  // means "not measured" and not "never deep".
  var measured = view && view.hw !== null && (view.hwMax > 0 || view.hw > 0)
  var us = null
  if (measured) {
    if (sameRun(before, after) && before.hw !== null && after.hw >= before.hw) us = after.hw - before.hw
    else if (suspends.length === 1 && view.hwLast !== null) us = view.hwLast
    if (us !== null && view.hwMax > 0 && record.suspendSeconds * 1e6 > view.hwMax) us = null
  }
  // The counter can wrap; more deep sleep than sleep is not a reading.
  if (us !== null && us / 1e6 > record.suspendSeconds * 1.05 + 2) us = null
  if (us === null && suspends.length === 1 && suspends[0].shallow) us = 0
  if (us !== null) record.deepSeconds = Math.min(us / 1e6, record.suspendSeconds)
  else record.deepWhy = view && !measured ? "unsupported" : "missed"
}

function readCause(record, cycle, before, after) {
  var candidates = []
  function add(kind, name, sure) { candidates.push({ id: kind, name: name || "", sure: sure }) }

  if (cycle.wokeBy !== "") add(cycle.wokeBy, "", true)
  var window = cycle.mono1 !== null
  var counts = {}
  if (before && before.wake) before.wake.forEach(function(w) { counts[w.id + w.name] = w.n })
  var acChanged = !!before && !!after && before.ac !== null && after.ac !== null && before.ac !== after.ac
  var lidOpened = !!before && !!after && before.lid === "closed" && after.lid === "open"

  if (after) {
    (after.wake || []).forEach(function(w) {
      // The monotonic clock stands still during sleep, so a source that fired
      // between the entry and exit lines fired while going down, asleep or
      // coming up. Without those lines only the counters are left, and they
      // also move while the machine is awake.
      var fired = window ? w.ms !== null && w.ms >= cycle.mono0 && w.ms <= cycle.mono1 + 150
        : !!before && w.n > (counts[w.id + w.name] || 0)
      if (!fired) return
      record.sources.push({ kind: w.kind, name: w.name })
      if (w.kind === "ignored" || w.kind === "battery") return
      if (w.kind === "charger") { if (acChanged) add(after.ac ? "chargerOn" : "chargerOff", "", window) }
      else add(w.kind, w.name, w.kind === "lid" ? window || lidOpened : window && (w.kind === "power" || w.kind === "sleepKey"))
    })
    if (cycle.kind !== "hibernate") {
      record.irq = after.irqName || (after.irq === null ? "" : String(after.irq))
      var irq = after.irq === null ? null : irqKind(after.irqName)
      if (irq) add(irq.id, irq.name, irq.id === "timer")
    }
  }
  if (lidOpened) add("lid", "", false)
  if (cycle.kind === "hibernate") add("poweredOn", "", true)
  record.sources = record.sources.slice(0, 8)

  var order = ["lid", "power", "sleepKey", "chargerOn", "chargerOff", "timer", "usb", "keyboard", "touch", "network", "device", "usbPort", "poweredOn"]
  candidates.sort(function(x, y) {
    return (y.sure ? 1 : 0) - (x.sure ? 1 : 0) || order.indexOf(x.id) - order.indexOf(y.id)
  })
  record.cause = candidates[0]
    || (after ? { id: after.irq !== null ? "firmware" : "nothing", name: "", sure: false } : null)
}

// -------------------------------------------------------------------- groups

function confidence(cause) {
  if (!cause || cause.id === "firmware" || cause.id === "nothing") return "unknown"
  return cause.sure ? "confirmed" : "likely"
}

// Stray wakes that go straight back to sleep are one night to the user.
function groupRecords(records) {
  var groups = []
  records.slice().sort(function(a, b) { return a.start - b.start }).forEach(function(r) {
    var group = groups[groups.length - 1]
    var prev = group && group[group.length - 1]
    if (prev && !prev.lost && prev.boot === r.boot && r.start - prev.end <= MERGE_GAP_MS
        && !(prev.cause && USER_WAKES.indexOf(prev.cause.id) !== -1)) group.push(r)
    else groups.push([r])
  })
  return groups.map(summarize)
}

function summarize(records) {
  var first = records[0], last = records[records.length - 1]
  var g = {
    start: first.start, end: last.end, lost: last.lost, kind: last.kind, handover: last.handover,
    seconds: 0, deep: null, deepSeconds: null, deepOf: 0, deepWhy: last.deepWhy,
    wakes: 0, wokenBy: [], fails: 0, failure: null,
    cause: last.cause, confidence: confidence(last.cause),
    incomplete: !first.before || (!last.after && !last.lost),
    battery: readDrain(records), records: records
  }
  records.forEach(function(r, i) {
    g.seconds += r.seconds
    if (r.failure) { g.fails++; g.failure = r.failure }
    if (r.deepSeconds !== null) {
      g.deepSeconds = (g.deepSeconds || 0) + r.deepSeconds
      g.deepOf += r.suspendSeconds
    }
    if (i === records.length - 1 || r.failure) return
    g.wakes++
    if (!r.cause || confidence(r.cause) === "unknown") return
    var same = g.wokenBy.filter(function(w) { return w.id === r.cause.id && w.name === r.cause.name })[0]
    if (same) same.n++
    else g.wokenBy.push({ id: r.cause.id, name: r.cause.name, n: 1 })
  })
  g.wokenBy.sort(function(a, b) { return b.n - a.n })
  if (g.deepSeconds !== null && g.deepOf > 0) g.deep = Math.min(1, g.deepSeconds / g.deepOf)
  var judged = judge(g)
  g.verdict = judged.id
  g.reason = judged.reason
  g.attention = ATTENTION.indexOf(g.verdict) !== -1
  g.step = nextStep(g)
  return g
}

// state: battery | charger | none | swapped | missed. lost is in percent of a
// full battery, negative when it gained.
function readDrain(records) {
  var first = records[0], last = records[records.length - 1]
  var b = first.before, a = last.after
  var out = { state: "missed", lost: null, perHour: null,
    from: b && b.battery ? b.battery.now / b.battery.full * 100 : null,
    to: a && a.battery ? a.battery.now / a.battery.full * 100 : null }
  if ((b && !b.battery && (!a || !a.battery)) || (a && !a.battery && !b)) { out.state = "none"; return out }
  if (!b || !a || !b.battery || !a.battery) return out
  if (b.battery.id !== a.battery.id || Math.abs(a.battery.full / b.battery.full - 1) > SWAP_CHANGE) {
    out.state = "swapped"
    return out
  }
  out.lost = (b.battery.now - a.battery.now) / b.battery.full * 100
  var charged = records.some(function(r, i) {
    // A charger that ended the sleep was not there during it.
    var ended = i === records.length - 1 && r.cause && r.cause.id === "chargerOn"
    return (r.before && r.before.ac) || (r.after && r.after.ac && !ended)
  })
  // A gain of a whole percent means it was charged and unplugged again.
  if (charged || out.lost < -1) { out.state = "charger"; return out }
  out.state = "battery"
  out.lost = Math.max(0, out.lost)
  var elapsed = (last.end - first.start) / 1000
  if (elapsed >= RATE_MIN_S) out.perHour = out.lost / (elapsed / 3600)
  return out
}

function judge(g) {
  if (g.lost) return { id: "lost", reason: "" }
  if (g.fails > 0 && g.seconds < 60) return { id: "failed", reason: "" }
  if (g.deep !== null && g.deep < DEEP_NONE && g.deepOf >= JUDGE_MIN_S) return { id: "noDeep", reason: "" }
  if (g.wakes >= WAKES_MANY) return { id: "waking", reason: "" }
  var limit = g.kind === "hibernate" && !g.handover ? DRAIN_PER_HOUR_HIBERNATE : DRAIN_PER_HOUR
  if (g.battery.perHour !== null) {
    if (g.battery.perHour >= limit && g.battery.lost >= DRAIN_MIN_PCT) return { id: "drained", reason: "" }
    return { id: "good", reason: "" }
  }
  if (g.seconds < JUDGE_MIN_S) return { id: "unknown", reason: "short" }
  if (g.deep !== null && g.deep >= DEEP_GOOD && !(g.battery.state === "battery" && g.battery.lost >= DRAIN_MIN_PCT))
    return { id: "good", reason: "" }
  if (g.deep !== null && g.deep < DEEP_GOOD) return { id: "unknown", reason: "shallow" }
  if (g.battery.state === "battery") return { id: "unknown", reason: "short" }
  return { id: "unknown", reason: g.battery.state }
}

// Advice only where the evidence points somewhere.
function nextStep(g) {
  if (g.verdict === "lost") {
    if (g.battery.from === null) return null
    return { id: g.battery.from < 30 ? "lostEmpty" : "lostCharged", name: "" }
  }
  if (g.verdict === "failed") return g.failure.device !== "" ? { id: "failedDevice", name: g.failure.device } : null
  if (g.verdict === "noDeep") return { id: "noDeep", name: "" }
  if (g.verdict === "waking") {
    var top = g.wokenBy[0]
    if (!top || top.n * 2 <= g.wakes) return null
    if (top.id === "usb") return { id: "wakingUsb", name: top.name }
    if (top.id === "timer" || top.id === "network" || top.id === "touch") return { id: "waking_" + top.id, name: "" }
    return null
  }
  if (g.verdict === "drained") {
    if (g.kind === "hibernate") return null
    return { id: g.deep !== null && g.deep < DEEP_GOOD ? "noDeep" : "drained", name: "" }
  }
  return null
}

// ---------------------------------------------------------------- whole view

// What the interface shows: groups newest first, the usual drain for each kind
// of sleep, and whoever keeps waking the machine.
function buildView(records) {
  var groups = groupRecords(records).reverse()
  var kinds = {}
  var offenders = {}
  groups.forEach(function(g) {
    if (g.battery.perHour !== null) {
      var kind = g.handover ? "handover" : g.kind
      if (!kinds[kind]) kinds[kind] = { kind: kind, lost: 0, hours: 0, n: 0 }
      kinds[kind].lost += g.battery.lost
      kinds[kind].hours += (g.end - g.start) / 3600000
      kinds[kind].n++
    }
    g.wokenBy.forEach(function(w) {
      var key = w.id + "/" + w.name
      if (!offenders[key]) offenders[key] = { id: w.id, name: w.name, n: 0 }
      offenders[key].n += w.n
    })
  })
  return {
    groups: groups,
    usual: Object.keys(kinds).map(function(k) {
      return { kind: k, perHour: kinds[k].lost / kinds[k].hours, n: kinds[k].n }
    }).sort(function(a, b) { return b.n - a.n }),
    offender: Object.keys(offenders).map(function(k) { return offenders[k] })
      .filter(function(o) { return o.n >= WAKES_MANY })
      .sort(function(a, b) { return b.n - a.n })[0] || null
  }
}

// ------------------------------------------------------------------- storage

function validSnapshot(s) {
  if (s === null) return true
  if (!s || typeof s !== "object" || !isFinite(s.at)) return false
  return s.battery === null || (!!s.battery && isFinite(s.battery.now) && s.battery.full > 0 && typeof s.battery.id === "string")
}

function validRecord(r) {
  return !!r && typeof r === "object" && !Array.isArray(r)
    && typeof r.start === "number" && isFinite(r.start)
    && typeof r.end === "number" && isFinite(r.end)
    && r.end >= r.start && r.start > 0
    && typeof r.seconds === "number" && isFinite(r.seconds)
    && typeof r.suspendSeconds === "number" && isFinite(r.suspendSeconds)
    && typeof r.kind === "string"
    && typeof r.boot === "string" && typeof r.lost === "boolean"
    && (r.deepSeconds === null || (typeof r.deepSeconds === "number" && isFinite(r.deepSeconds)))
    && (r.cause === null || (!!r.cause && typeof r.cause.id === "string" && typeof r.cause.name === "string"))
    && (r.failure === null || (!!r.failure && typeof r.failure.device === "string" && typeof r.failure.text === "string"))
    && Array.isArray(r.sources) && validSnapshot(r.before) && validSnapshot(r.after)
}

function isSpace(c) {
  return c === 32 || c === 9 || c === 13 || c === 11 || c === 12 || c === 160
}

// One JSON record a line, so damage costs the damaged lines only. Scans in
// place and keeps at most MAX_RECORDS newest records so oversized or damaged
// files cannot allocate unbounded arrays. Pass `now` to also drop expired ones.
function parseHistory(text, now) {
  var out = { records: [], damaged: 0 }
  var raw = String(text || "")
  var checkAge = typeof now === "number" && isFinite(now)
  var pos = 0
  var len = raw.length
  while (pos < len) {
    var end = raw.indexOf("\n", pos)
    if (end === -1) end = len
    if (end - pos > MAX_RECORD_CHARS) {
      out.damaged++
    } else if (end > pos) {
      var a = pos
      var b = end
      while (a < b && isSpace(raw.charCodeAt(a))) a++
      while (b > a && isSpace(raw.charCodeAt(b - 1))) b--
      if (a < b) {
        var record = null
        if (raw.charCodeAt(a) === 123 && raw.charCodeAt(b - 1) === 125) {
          try {
            record = JSON.parse(raw.slice(a, b))
          } catch (e) {
            record = null
          }
        }
        if (validRecord(record)) {
          if (!checkAge || now - record.end <= MAX_AGE_MS) {
            out.records.push(record)
            if (out.records.length >= MAX_RECORDS * 2) {
              out.records.sort(function(x, y) { return x.start - y.start })
              out.records = out.records.slice(-MAX_RECORDS)
            }
          }
        } else {
          out.damaged++
        }
      }
    }
    pos = end + 1
  }
  if (out.records.length > MAX_RECORDS) {
    out.records.sort(function(x, y) { return x.start - y.start })
    out.records = out.records.slice(-MAX_RECORDS)
  }
  return out
}

function prune(records, now) {
  return records.filter(function(r) { return now - r.end <= MAX_AGE_MS })
    .sort(function(a, b) { return a.start - b.start }).slice(-MAX_RECORDS)
}

function writeHistory(records) {
  return records.map(function(r) { return JSON.stringify(r) + "\n" }).join("")
}

// The note kept between sleeps: the "before" snapshot (so a machine that never
// comes back still has one), how far the journal was read, and which sleep the
// user has already looked at.
function parseState(text) {
  if (typeof text !== "string" || text.length > MAX_NOTE_BYTES) return { before: null, checked: 0, seen: 0 }
  try {
    var s = JSON.parse(text)
    var before = s.before && typeof s.before.boot === "string" && typeof s.before.up === "number" && validSnapshot(s.before) ? s.before : null
    return { before: before, checked: Number(s.checked) || 0, seen: Number(s.seen) || 0 }
  } catch (e) {
    return { before: null, checked: 0, seen: 0 }
  }
}
