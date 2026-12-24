// The colors a note can take. Every preset fills the same eight places, so a
// note keeps its place when the preset changes and only its color moves.
// Pure functions only, so they run under node --test as well as in the shell.

export var SLOTS = ["yellow", "pink", "blue", "green", "orange", "purple", "gray", "charcoal"]

export var PRESET_IDS = ["pastel", "paper", "vivid", "dusk"]

// The places new notes take in turn when no one color is asked for.
export var CYCLE = ["yellow", "green", "blue", "purple", "pink", "orange"]

// The color after `previous` in that turn, the first one after none.
export function nextColor(previous) {
  return CYCLE[(CYCLE.indexOf(previous) + 1) % CYCLE.length]
}

var INK_DARK = "#1f2328"
var INK_LIGHT = "#f0f2f5"

// Each place with the paper and the text color that reads on it.
var PRESETS = {
  pastel: [
    ["#fcedb4", INK_DARK], ["#fbd5e5", INK_DARK], ["#cfe0fc", INK_DARK], ["#c8f0de", INK_DARK],
    ["#fee0c5", INK_DARK], ["#e3dafd", INK_DARK], ["#e5e7eb", INK_DARK], ["#30343c", INK_LIGHT]
  ],
  paper: [
    ["#fffae3", INK_DARK], ["#fff0f4", INK_DARK], ["#eef6ff", INK_DARK], ["#ebfbf3", INK_DARK],
    ["#fff4eb", INK_DARK], ["#f5f2ff", INK_DARK], ["#f7f8f9", INK_DARK], ["#25282e", INK_LIGHT]
  ],
  vivid: [
    ["#ffd84d", INK_DARK], ["#ff8fb1", INK_DARK], ["#7ab8ff", INK_DARK], ["#6fe0a8", INK_DARK],
    ["#ffab66", INK_DARK], ["#c39bff", INK_DARK], ["#cfd3da", INK_DARK], ["#23262d", INK_LIGHT]
  ],
  dusk: [
    ["#4d4425", INK_LIGHT], ["#51293a", INK_LIGHT], ["#233a5c", INK_LIGHT], ["#1f4538", INK_LIGHT],
    ["#573420", INK_LIGHT], ["#3a2e5c", INK_LIGHT], ["#363b44", INK_LIGHT], ["#1c1e23", INK_LIGHT]
  ]
}

// A color as the settings keep it: "#rrggbb", or "" for none.
export function normalizeHex(value) {
  var text = String(value === undefined || value === null ? "" : value).trim().replace(/^#/, "")
  if (/^[0-9a-f]{3}$/i.test(text)) {
    return "#" + text.charAt(0) + text.charAt(0) + text.charAt(1) + text.charAt(1) + text.charAt(2) + text.charAt(2)
  }
  if (/^[0-9a-f]{6}([0-9a-f]{2})?$/i.test(text)) return "#" + text.slice(0, 6).toLowerCase()
  return ""
}

function channel(hex, offset) {
  return parseInt(hex.slice(offset, offset + 2), 16) / 255
}

// Relative luminance (WCAG) of "#rrggbb", in 0..1.
export function luminance(hex) {
  function linear(value) {
    return value <= 0.03928 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)
  }
  var color = normalizeHex(hex)
  if (!color) return 0
  return 0.2126 * linear(channel(color, 1)) + 0.7152 * linear(channel(color, 3)) + 0.0722 * linear(channel(color, 5))
}

// How much better than 1 the lighter of two colors reads against the darker.
export function contrast(a, b) {
  var first = luminance(a)
  var second = luminance(b)
  return (Math.max(first, second) + 0.05) / (Math.min(first, second) + 0.05)
}

// The text color for a paper nobody picked one for: dark or light, whichever
// reads better on it.
export function autoInk(paper) {
  return contrast(paper, INK_DARK) >= contrast(paper, INK_LIGHT) ? INK_DARK : INK_LIGHT
}

function isPlainObject(value) {
  return !!value && typeof value === "object" && !Array.isArray(value)
}

// One place of the palette as it is for these settings: its paper, the text
// color, and whether the text color follows the paper ("auto").
//
// settings.colors may change a place: { paper, ink }. A paper changed on its
// own takes the text color that reads best on it, since the preset's was
// chosen for the preset's paper; an ink given is used as it is, and "auto"
// asks for that by name.
export function swatch(settings, key) {
  var config = isPlainObject(settings) ? settings : {}
  var preset = PRESETS[config.palette] || PRESETS.pastel
  var place = SLOTS.indexOf(key)
  if (place < 0) place = 0
  var override = isPlainObject(config.colors) && isPlainObject(config.colors[SLOTS[place]]) ? config.colors[SLOTS[place]] : null
  var paper = preset[place][0]
  var ink = preset[place][1]
  var auto = false
  if (override) {
    var customPaper = normalizeHex(override.paper)
    if (customPaper) {
      paper = customPaper
      ink = autoInk(paper)
      auto = true
    }
    var customInk = String(override.ink === undefined ? "" : override.ink).trim().toLowerCase()
    if (customInk === "auto") {
      ink = autoInk(paper)
      auto = true
    } else if (normalizeHex(customInk)) {
      ink = normalizeHex(customInk)
      auto = false
    }
  }
  return { key: SLOTS[place], paper: paper, ink: ink, auto: auto }
}

export function palette(settings) {
  return SLOTS.map(function(key) { return swatch(settings, key) })
}

// The paper and text a note is drawn with: its own place, or the one every
// note shares while "singleColor" is on.
export function colorsForNote(settings, key) {
  // A shared color of "auto" names no place, and swatch gives the first.
  return swatch(settings, settings && settings.singleColor === true ? settings.defaultColor : key)
}

// "#rrggbb" as hue 0..360, saturation and brightness 0..1, for the color picker.
export function toHsv(hex) {
  var color = normalizeHex(hex)
  if (!color) return { h: 0, s: 0, v: 0 }
  var r = channel(color, 1)
  var g = channel(color, 3)
  var b = channel(color, 5)
  var max = Math.max(r, g, b)
  var min = Math.min(r, g, b)
  var delta = max - min
  var h = 0
  if (delta > 0) {
    if (max === r) h = ((g - b) / delta + (g < b ? 6 : 0)) * 60
    else if (max === g) h = ((b - r) / delta + 2) * 60
    else h = ((r - g) / delta + 4) * 60
  }
  return { h: h, s: max === 0 ? 0 : delta / max, v: max }
}

export function fromHsv(h, s, v) {
  function scaled(value, min, max) {
    var n = Number(value)
    if (!Number.isFinite(n)) return min
    return Math.max(min, Math.min(max, n))
  }
  // A hue outside 0..360 is the same color around the wheel.
  var hue = ((scaled(h, -3600000, 3600000) % 360) + 360) % 360
  var saturation = scaled(s, 0, 1)
  var value = scaled(v, 0, 1)
  var i = Math.floor(hue / 60)
  var f = hue / 60 - i
  var p = value * (1 - saturation)
  var q = value * (1 - saturation * f)
  var t = value * (1 - saturation * (1 - f))
  var rgb = [[value, t, p], [q, value, p], [p, value, t], [p, q, value], [t, p, value], [value, p, q]][i % 6]
  return "#" + rgb.map(function(part) {
    return Math.round(part * 255).toString(16).padStart(2, "0")
  }).join("")
}
