// What the Style sheet sets, and what each setting is until the user changes
// it. Pure functions only, so they run under node --test as well as in the shell.

import { SLOTS, PRESET_IDS, normalizeHex } from "./Palette.mjs"
import { DEFAULT_PREFIX, normalizePrefix } from "./Keymap.mjs"

// A "", 0 or -1 means "follow the Omarchy theme": the shell's font, its text
// size, its corner rounding. A setting left there is not written to
// shell.json at all, so the widget's entry stays as short as what changed.
export var DEFAULTS = {
  palette: "pastel",
  // Only the places of the palette changed from the preset, as { paper, ink }.
  colors: {},
  // "auto" gives new notes the colors in turn.
  defaultColor: "auto",
  singleColor: false,
  fontFamily: "",
  fontSize: 0,
  markdown: true,
  cornerRadius: 14,
  shadow: 0.18,
  // How solid the board's background is: below 1 the desktop shows through.
  backdrop: 0.72,
  // The key before the board's key bindings, as "ctrl+space".
  prefix: DEFAULT_PREFIX
}

var LIMITS = {
  fontSize: [10, 28],
  cornerRadius: [0, 24],
  shadow: [0, 0.6],
  backdrop: [0.2, 1]
}

// The same settings as the manifest declares them, for whatever reads a
// widget's schema later.
export var SCHEMA = [
  { key: "palette", type: "string", label: "Palette", description: "Preset of note colors: pastel, paper, vivid or dusk.", defaultValue: "pastel" },
  { key: "colors", type: "object", label: "Changed note colors", description: "Colors changed from the preset, per place: { paper, ink }. ink may be \"auto\" to follow the paper.", defaultValue: {} },
  { key: "defaultColor", type: "string", label: "New note color", description: "Color a new note starts in: auto (the colors in turn), yellow, pink, blue, green, orange, purple, gray or charcoal.", defaultValue: "auto" },
  { key: "singleColor", type: "boolean", label: "One color for all notes", description: "Draw every note in the new note color, whatever color each was given.", defaultValue: false },
  { key: "fontFamily", type: "string", label: "Note font", description: "Font family for note text. Empty uses a sans-serif font. Code in a rendered note keeps the system monospace font.", defaultValue: "" },
  { key: "fontSize", type: "number", label: "Note text size", description: "Text size in pixels, 10 to 28. 0 is the default size.", defaultValue: 0 },
  { key: "markdown", type: "boolean", label: "Render Markdown", description: "Show notes rendered. Off shows each note as the text it was typed as.", defaultValue: true },
  { key: "cornerRadius", type: "number", label: "Note corner rounding", description: "Corner radius of a note in pixels, 0 to 24. -1 follows the theme.", defaultValue: 14 },
  { key: "shadow", type: "number", label: "Note shadow", description: "Strength of the shadow under a note, 0 to 0.6.", defaultValue: 0.18 },
  { key: "backdrop", type: "number", label: "Board background", description: "How solid the background of the board is, 0.2 to 1. Below 1 the desktop shows through.", defaultValue: 0.72 },
  { key: "prefix", type: "string", label: "Key binding prefix", description: "Key pressed before the board's key bindings, such as ctrl+space or ctrl+b. It needs ctrl or alt.", defaultValue: "ctrl+space" }
]

function isPlainObject(value) {
  return !!value && typeof value === "object" && !Array.isArray(value)
}

function bounded(value, fallback, key) {
  var n = Number(value)
  if (!Number.isFinite(n)) return fallback
  return Math.max(LIMITS[key][0], Math.min(LIMITS[key][1], n))
}

function inList(value, fallback, list) {
  var text = String(value === undefined || value === null ? "" : value).trim().toLowerCase()
  return list.indexOf(text) >= 0 ? text : fallback
}

function text(value, fallback) {
  var str = String(value === undefined || value === null ? "" : value).trim()
  return str.length > 0 && !/[\u0000-\u001f\u007f]/.test(str) ? str : fallback
}

// Family names are not checked against the fonts installed: one that is
// missing falls back by itself, and a family could be installed later. What
// is refused is anything that is not a name: the shell writes the family
// into its settings file and Qt takes it as a pattern.
var NOT_A_FAMILY = /['"<>;{}\\\[\]()/&\u0000-\u001f\u007f]/

function family(value) {
  var name = text(value, "").slice(0, 80)
  return NOT_A_FAMILY.test(name) ? "" : name
}

// Whether a family name is one the settings would keep, for a list to pick from.
export function isFamily(name) {
  return name !== "" && family(name) === name
}

function colors(value) {
  var out = {}
  if (!isPlainObject(value)) return out
  for (var i = 0; i < SLOTS.length; i++) {
    var entry = value[SLOTS[i]]
    if (!isPlainObject(entry)) continue
    var paper = normalizeHex(entry.paper)
    var ink = String(entry.ink === undefined ? "" : entry.ink).trim().toLowerCase()
    ink = ink === "auto" ? "auto" : normalizeHex(ink)
    // A place with neither is no change at all.
    if (!paper && !ink) continue
    out[SLOTS[i]] = paper ? { paper: paper, ink: ink } : { ink: ink }
  }
  return out
}

// The settings with every key present and every value one the plugin can use,
// whatever the file, the command line or an older version left in `raw`.
export function normalize(raw) {
  var source = isPlainObject(raw) ? raw : {}
  var fontSize = Number(source.fontSize)
  return {
    palette: inList(source.palette, DEFAULTS.palette, PRESET_IDS),
    colors: colors(source.colors),
    defaultColor: inList(source.defaultColor, DEFAULTS.defaultColor, ["auto"].concat(SLOTS)),
    singleColor: source.singleColor === true,
    fontFamily: family(source.fontFamily),
    fontSize: Number.isFinite(fontSize) && fontSize !== 0 ? Math.round(bounded(fontSize, DEFAULTS.fontSize, "fontSize")) : DEFAULTS.fontSize,
    markdown: source.markdown === undefined ? DEFAULTS.markdown : source.markdown !== false,
    cornerRadius: Number(source.cornerRadius) === -1 ? -1 : Math.round(bounded(source.cornerRadius, DEFAULTS.cornerRadius, "cornerRadius")),
    shadow: Math.round(bounded(source.shadow, DEFAULTS.shadow, "shadow") * 100) / 100,
    backdrop: Math.round(bounded(source.backdrop, DEFAULTS.backdrop, "backdrop") * 100) / 100,
    prefix: normalizePrefix(source.prefix) || DEFAULTS.prefix
  }
}

function sameColors(a, b) {
  var aKeys = Object.keys(a)
  if (aKeys.length !== Object.keys(b).length) return false
  for (var i = 0; i < aKeys.length; i++) {
    var other = b[aKeys[i]]
    if (!other || a[aKeys[i]].paper !== other.paper || a[aKeys[i]].ink !== other.ink) return false
  }
  return true
}

// Only what differs from the defaults, which is what goes in the widget's
// shell.json entry next to its id.
export function changed(settings) {
  var value = normalize(settings)
  var out = {}
  for (var key in DEFAULTS) {
    if (key === "colors") {
      if (Object.keys(value.colors).length > 0) out.colors = value.colors
      continue
    }
    if (value[key] !== DEFAULTS[key]) out[key] = value[key]
  }
  return out
}

export function isDefault(settings) {
  return Object.keys(changed(settings)).length === 0
}

// The settings after a change: `patch` over `raw`, each value taken only if
// the plugin can use it.
export function merge(raw, patch) {
  var next = {}
  var source = isPlainObject(raw) ? raw : {}
  for (var key in source) next[key] = source[key]
  var changes = isPlainObject(patch) ? patch : {}
  for (var name in changes) {
    if (changes[name] === undefined || changes[name] === null) delete next[name]
    else next[name] = changes[name]
  }
  return normalize(next)
}

// The font of a note nobody picked one for: a sans-serif that reads well, the
// first of these that is installed.
var SANS = ["Inter", "Adwaita Sans", "Noto Sans", "Liberation Sans"]

export function sansFamily(installed) {
  // Qt's list of families is array-like, and Array.isArray says no to it.
  var families = installed && typeof installed.indexOf === "function" ? installed : []
  for (var i = 0; i < SANS.length; i++) if (families.indexOf(SANS[i]) >= 0) return SANS[i]
  return "sans-serif"
}

export { SLOTS, PRESET_IDS }
