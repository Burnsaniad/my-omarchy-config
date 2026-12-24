import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { DEFAULT_PREFIX, normalizePrefix, sequence, label, commandFor, isModifier, HINTS, SHEET } from "../lib/Keymap.mjs"
import { SLOTS } from "../lib/Palette.mjs"
import { normalize, changed } from "../lib/Settings.mjs"

const key = (character) => character.toUpperCase().charCodeAt(0)

test("a prefix is written one way however it was typed", () => {
  assert.equal(normalizePrefix(" Ctrl + Space "), "ctrl+space")
  assert.equal(normalizePrefix("shift+CTRL+b"), "ctrl+shift+b")
  assert.equal(normalizePrefix("alt+1"), "alt+1")
})

test("a prefix that would swallow typing, or is not a key, is refused", () => {
  for (const bad of ["space", "b", "shift+b", "ctrl", "ctrl+", "super+n", "ctrl+f13x", "", null, 3, {}]) {
    assert.equal(normalizePrefix(bad), "", String(bad))
  }
})

test("the prefix is given to Qt and shown to people in their own forms", () => {
  assert.equal(sequence("ctrl+space"), "Ctrl+Space")
  assert.equal(label("ctrl+b"), "CTRL + B")
  assert.equal(sequence("nonsense"), "Ctrl+Space")
})

test("the setting keeps a usable prefix and drops the rest", () => {
  assert.equal(normalize({}).prefix, DEFAULT_PREFIX)
  assert.equal(normalize({ prefix: "Ctrl+B" }).prefix, "ctrl+b")
  assert.equal(normalize({ prefix: "b" }).prefix, DEFAULT_PREFIX)
  assert.deepEqual(changed({ prefix: "ctrl+b" }), { prefix: "ctrl+b" })
  assert.deepEqual(changed({ prefix: "ctrl+space" }), {})
})

test("each key after the prefix asks for one thing", () => {
  const expected = { c: "new", e: "edit", m: "source", p: "pin", q: "close", s: "settings", x: "delete", z: "wide" }
  for (const [pressed, name] of Object.entries(expected)) {
    assert.deepEqual(commandFor(key(pressed), pressed), { name })
    // With Ctrl still held the text is a control character.
    assert.deepEqual(commandFor(key(pressed), "\u0003"), { name })
  }
  assert.deepEqual(commandFor(0x3f, "?"), { name: "help" })
  assert.deepEqual(commandFor(0x2f, "?"), { name: "help" })
  assert.deepEqual(commandFor(0x2f, "/"), { name: "search" })
})

test("the digits give the colors in the palette's order", () => {
  SLOTS.forEach((color, at) => assert.deepEqual(commandFor(key(String(at + 1)), String(at + 1)), { name: "color", color }))
  assert.equal(commandFor(key("9"), "9"), null)
  assert.equal(commandFor(key("0"), "0"), null)
})

test("a key with no meaning asks for nothing, and a modifier is not a key", () => {
  assert.equal(commandFor(key("w"), "w"), null)
  assert.equal(commandFor(0x01000000, "\u001b"), null)
  assert.ok(isModifier(0x01000020))
  assert.ok(!isModifier(key("c")))
})

test("the hint and the cheatsheet are translated in every language", () => {
  const used = [...HINTS.map((hint) => hint.text), ...SHEET.map((part) => part.title),
    ...SHEET.flatMap((part) => part.rows.map((row) => row.text))]
  for (const language of ["en", "id"]) {
    const strings = JSON.parse(readFileSync(new URL(`../i18n/${language}.json`, import.meta.url)))
    for (const name of used) assert.ok(strings[name], `${language}: ${name}`)
  }
})

test("every key the cheatsheet lists after the prefix does something", () => {
  for (const row of SHEET[0].rows) {
    const first = row.keys.split(" ")[0]
    assert.ok(commandFor(key(first), first), row.keys)
  }
})
