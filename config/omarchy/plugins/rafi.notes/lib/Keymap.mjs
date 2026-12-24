// The board's keys: the prefix, what each key after it does, and what the
// cheatsheet lists. Pure functions only, so they run under node --test as well
// as in the shell.

import { SLOTS } from "./Palette.mjs"

export var DEFAULT_PREFIX = "ctrl+space"

var MODIFIERS = ["ctrl", "alt", "shift"]

// A prefix as it is kept, such as "ctrl+space", or "" for what cannot be one.
// It needs Ctrl or Alt: without, typing that key into a note would be lost.
export function normalizePrefix(value) {
  var parts = String(value === undefined || value === null ? "" : value)
    .toLowerCase().split("+").map(function(part) { return part.trim() })
  var key = parts.pop()
  if (!/^([a-z0-9]|space)$/.test(key)) return ""
  for (var i = 0; i < parts.length; i++) if (MODIFIERS.indexOf(parts[i]) < 0) return ""
  if (parts.indexOf("ctrl") < 0 && parts.indexOf("alt") < 0) return ""
  var held = MODIFIERS.filter(function(name) { return parts.indexOf(name) >= 0 })
  return held.concat(key).join("+")
}

function capital(word) {
  return word.charAt(0).toUpperCase() + word.slice(1)
}

// The prefix as Qt writes a key sequence: "Ctrl+Space".
export function sequence(prefix) {
  return (normalizePrefix(prefix) || DEFAULT_PREFIX).split("+").map(capital).join("+")
}

// The prefix as the board shows it: "CTRL + SPACE".
export function label(prefix) {
  return (normalizePrefix(prefix) || DEFAULT_PREFIX).split("+").join(" + ").toUpperCase()
}

// Qt's key codes: letters and digits are their own character codes.
var KEY_SLASH = 0x2f
var KEY_QUESTION = 0x3f
var KEY_A = 0x41
var KEY_Z = 0x5a
var KEY_1 = 0x31

var LETTERS = {
  c: "new",
  e: "edit",
  m: "source",
  p: "pin",
  q: "close",
  s: "settings",
  x: "delete",
  z: "wide"
}

// What the key pressed after the prefix asks for, as { name } (with the color's
// name for "color"), or null for a key that asks for nothing.
export function commandFor(key, text) {
  if (text === "?" || key === KEY_QUESTION) return { name: "help" }
  if (text === "/" || key === KEY_SLASH) return { name: "search" }
  if (key >= KEY_1 && key < KEY_1 + SLOTS.length) return { name: "color", color: SLOTS[key - KEY_1] }
  if (key >= KEY_A && key <= KEY_Z) {
    var name = LETTERS[String.fromCharCode(key).toLowerCase()]
    if (name) return { name: name }
  }
  return null
}

// Shift, Control, Meta, Alt, the locks, Super and AltGr: pressed on the way to
// a key, not a key of their own.
export function isModifier(key) {
  return (key >= 0x01000020 && key <= 0x01000026) || key === 0x01000053 || key === 0x01000054 || key === 0x01001103
}

// The keys the hint under the board shows while it waits after the prefix: only
// the ones worth learning first.
export var HINTS = [
  { keys: "c", text: "keys.new" },
  { keys: "/", text: "keys.search" },
  { keys: "s", text: "keys.settings" },
  { keys: "?", text: "keys.help" },
  { keys: "esc", text: "keys.cancel" }
]

// The cheatsheet. `prefix` says the keys of a section follow the prefix; `text`
// is the string that says what a key does. Key names are not translated.
export var SHEET = [
  {
    title: "keys.section.prefix",
    prefix: true,
    rows: [
      { keys: "c", text: "keys.new" },
      { keys: "/", text: "keys.search" },
      { keys: "e", text: "keys.edit" },
      { keys: "p", text: "keys.pin" },
      { keys: "z", text: "keys.wide" },
      { keys: "m", text: "keys.source" },
      { keys: "1 … 8", text: "keys.color" },
      { keys: "x  x", text: "keys.delete" },
      { keys: "s", text: "keys.settings" },
      { keys: "?", text: "keys.help" },
      { keys: "q", text: "keys.close" }
    ]
  },
  {
    title: "keys.section.board",
    rows: [
      { keys: "← ↓ ↑ →  h j k l", text: "keys.move" },
      { keys: "Enter", text: "keys.edit" },
      { keys: "/  Ctrl+F", text: "keys.search" },
      { keys: "Ctrl+N", text: "keys.new" },
      { keys: "x  Delete", text: "keys.delete" },
      { keys: "?", text: "keys.help" },
      { keys: "Esc", text: "keys.back" }
    ]
  },
  {
    title: "keys.section.writing",
    rows: [
      { keys: "Ctrl+B", text: "keys.bold" },
      { keys: "Ctrl+I", text: "keys.italic" },
      { keys: "Ctrl+E", text: "keys.done" },
      { keys: "Esc", text: "keys.done" }
    ]
  }
]
