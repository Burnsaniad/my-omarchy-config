import test from "node:test"
import assert from "node:assert/strict"

import { DEFAULTS, SCHEMA, normalize, changed, isDefault, merge, sansFamily } from "../lib/Settings.mjs"
import { swatch, SLOTS, PRESET_IDS } from "../lib/Palette.mjs"

test("normalize fills in every default", () => {
  assert.deepEqual(normalize(undefined), DEFAULTS)
  assert.deepEqual(normalize(null), DEFAULTS)
  assert.deepEqual(normalize({}), DEFAULTS)
  assert.deepEqual(normalize("junk"), DEFAULTS)
  assert.deepEqual(normalize([1, 2]), DEFAULTS)
})

test("normalize keeps values that are in range", () => {
  const raw = {
    palette: "dusk",
    colors: { yellow: { paper: "#abc", ink: "auto" } },
    defaultColor: "charcoal",
    singleColor: true,
    fontFamily: "JetBrainsMono Nerd Font",
    fontSize: 16,
    markdown: false,
    cornerRadius: 8,
    shadow: 0.5,
    backdrop: 0.9,
    prefix: "ctrl+b"
  }
  assert.deepEqual(normalize(raw), {
    palette: "dusk",
    colors: { yellow: { paper: "#aabbcc", ink: "auto" } },
    defaultColor: "charcoal",
    singleColor: true,
    fontFamily: "JetBrainsMono Nerd Font",
    fontSize: 16,
    markdown: false,
    cornerRadius: 8,
    shadow: 0.5,
    backdrop: 0.9,
    prefix: "ctrl+b"
  })
})

test("normalize repairs values that are out of range or of the wrong kind", () => {
  const value = normalize({
    palette: "neon",
    defaultColor: "neon",
    singleColor: "yes",
    fontFamily: "  ",
    fontSize: 99,
    cornerRadius: 400,
    shadow: -3,
    markdown: "false"
  })
  assert.equal(value.palette, "pastel")
  assert.equal(value.defaultColor, "auto")
  assert.equal(value.singleColor, false)
  assert.equal(value.fontFamily, "")
  assert.equal(value.fontSize, 28)
  assert.equal(value.cornerRadius, 24)
  assert.equal(value.shadow, 0)
  // Only an explicit false turns this off.
  assert.equal(value.markdown, true)
  assert.deepEqual(normalize({ fontSize: "abc", shadow: "x" }), DEFAULTS)
  assert.equal(normalize({ fontSize: 3 }).fontSize, 10)
  assert.equal(normalize({ cornerRadius: -1 }).cornerRadius, -1)
  assert.equal(normalize({ cornerRadius: 0 }).cornerRadius, 0)
  assert.equal(normalize({ cornerRadius: 5.4 }).cornerRadius, 5)
  // Settings the plugin no longer has are dropped.
  assert.equal("wide" in normalize({ wide: true }), false)
})

test("normalize drops colors that are not colors", () => {
  assert.deepEqual(normalize({ colors: { yellow: { paper: "neon" }, pink: { ink: "hot" }, blue: "x", gray: {} } }).colors, {})
  assert.deepEqual(normalize({ colors: "x" }).colors, {})
  assert.deepEqual(normalize({ colors: { neon: { paper: "#ffffff" } } }).colors, {})
  // A place with only a text color keeps that and no paper.
  assert.deepEqual(normalize({ colors: { pink: { ink: "#123456" } } }).colors, { pink: { ink: "#123456" } })
})

test("a family name with a control character is not a family name", () => {
  assert.equal(normalize({ fontFamily: "A\nB" }).fontFamily, "")
  assert.equal(normalize({ fontFamily: "x".repeat(100) }).fontFamily.length, 80)
  // None of the characters that could stand for something else in a font
  // pattern or in the settings file is taken.
  for (const name of ['A"B', "A'B", "A;B", "A{B}", "A&B", "A(B)", "A/B", "A<B>"]) {
    assert.equal(normalize({ fontFamily: name }).fontFamily, "", name)
  }
  assert.equal(normalize({ fontFamily: "  Noto Sans  " }).fontFamily, "Noto Sans")
})

test("changed lists only what differs from the defaults", () => {
  assert.deepEqual(changed(DEFAULTS), {})
  assert.deepEqual(changed({}), {})
  assert.equal(isDefault({ palette: "pastel" }), true)
  assert.deepEqual(changed({ palette: "paper", fontSize: 14, markdown: false }), { palette: "paper", fontSize: 14, markdown: false })
  // A value put back to its default leaves the entry again.
  assert.deepEqual(changed({ palette: "paper", fontSize: 0 }), { palette: "paper" })
  // Colors that only repeat the preset are still a change: they were written.
  assert.deepEqual(changed({ colors: { yellow: { ink: "auto" } } }), { colors: { yellow: { ink: "auto" } } })
})

test("merge applies a change and takes back what is set to nothing", () => {
  const next = merge({ palette: "paper" }, { fontSize: 15, palette: "vivid" })
  assert.equal(next.palette, "vivid")
  assert.equal(next.fontSize, 15)
  // It is normalized, so a change that is not usable changes nothing.
  assert.equal(merge({}, { palette: "neon" }).palette, "pastel")
  // null removes the setting, so the default applies again.
  assert.equal(merge({ fontSize: 15 }, { fontSize: null }).fontSize, 0)
  assert.equal(merge({ fontSize: 15 }, { palette: undefined }).fontSize, 15)
  // The input is left alone.
  const raw = { palette: "paper" }
  merge(raw, { palette: "vivid" })
  assert.deepEqual(raw, { palette: "paper" })
})

test("the schema describes exactly the settings", () => {
  assert.deepEqual(SCHEMA.map((entry) => entry.key).sort(), Object.keys(DEFAULTS).sort())
  for (const entry of SCHEMA) {
    assert.ok(entry.label && entry.description && entry.type)
    // A default the normalizer would change could never be kept.
    assert.deepEqual(normalize({ [entry.key]: entry.defaultValue })[entry.key], DEFAULTS[entry.key])
  }
})

test("every palette place and preset can be a setting", () => {
  for (const slot of SLOTS) assert.equal(normalize({ defaultColor: slot }).defaultColor, slot)
  for (const id of PRESET_IDS) assert.equal(normalize({ palette: id }).palette, id)
  assert.equal(swatch(normalize({ colors: { gray: { paper: "#101010" } } }), "gray").ink, "#f0f2f5")
})

test("the manifest declares the same settings and defaults", async () => {
  const { readFileSync } = await import("node:fs")
  const manifest = JSON.parse(readFileSync(new URL("../manifest.json", import.meta.url)))
  assert.deepEqual(manifest.barWidget.schema, SCHEMA)
  assert.deepEqual(manifest.barWidget.defaults, DEFAULTS)
})

test("the backdrop stays between see-through and solid", () => {
  assert.equal(normalize({ backdrop: 0 }).backdrop, 0.2)
  assert.equal(normalize({ backdrop: 3 }).backdrop, 1)
  assert.equal(normalize({ backdrop: "x" }).backdrop, DEFAULTS.backdrop)
})

test("the default note font is the first good sans installed", () => {
  assert.equal(sansFamily(["Zed", "Noto Sans", "Adwaita Sans"]), "Adwaita Sans")
  assert.equal(sansFamily(["Zed"]), "sans-serif")
  // Not a real array, as Qt hands the list over.
  assert.equal(sansFamily({ indexOf: (name) => (name === "Noto Sans" ? 0 : -1) }), "Noto Sans")
  assert.equal(sansFamily(undefined), "sans-serif")
})
