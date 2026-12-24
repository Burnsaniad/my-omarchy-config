import test from "node:test"
import assert from "node:assert/strict"

import {
  SLOTS,
  PRESET_IDS,
  normalizeHex,
  luminance,
  contrast,
  autoInk,
  swatch,
  palette,
  colorsForNote,
  toHsv,
  fromHsv,
  CYCLE,
  nextColor
} from "../lib/Palette.mjs"

test("every preset fills every place with a readable pair", () => {
  assert.equal(SLOTS.length, 8)
  for (const id of PRESET_IDS) {
    const swatches = palette({ palette: id })
    assert.equal(swatches.length, SLOTS.length)
    swatches.forEach((entry, i) => {
      assert.equal(entry.key, SLOTS[i])
      assert.match(entry.paper, /^#[0-9a-f]{6}$/)
      assert.match(entry.ink, /^#[0-9a-f]{6}$/)
      // Text has to read on its paper: WCAG AA for large text is 3.
      assert.ok(contrast(entry.paper, entry.ink) >= 3, `${id}/${entry.key} contrast ${contrast(entry.paper, entry.ink)}`)
    })
  }
})

test("normalizeHex accepts the ways a color is written", () => {
  assert.equal(normalizeHex("#a5D8FF"), "#a5d8ff")
  assert.equal(normalizeHex("a5d8ff"), "#a5d8ff")
  assert.equal(normalizeHex("#abc"), "#aabbcc")
  assert.equal(normalizeHex("#aabbcc80"), "#aabbcc")
  assert.equal(normalizeHex(" #aabbcc "), "#aabbcc")
  assert.equal(normalizeHex("red"), "")
  assert.equal(normalizeHex("#12"), "")
  assert.equal(normalizeHex("#gggggg"), "")
  assert.equal(normalizeHex(undefined), "")
  assert.equal(normalizeHex(null), "")
})

test("luminance orders colors from dark to light", () => {
  assert.ok(luminance("#000000") < luminance("#3b3b3b"))
  assert.ok(luminance("#3b3b3b") < luminance("#a5d8ff"))
  assert.ok(luminance("#a5d8ff") < luminance("#ffffff"))
  assert.equal(luminance("nonsense"), 0)
  assert.ok(contrast("#000000", "#ffffff") > 20)
  assert.ok(Math.abs(contrast("#000000", "#ffffff") - 21) < 0.01)
})

test("autoInk picks the text color that reads better on the paper", () => {
  assert.equal(autoInk("#ffffff"), "#1f2328")
  assert.equal(autoInk("#fff176"), "#1f2328")
  assert.equal(autoInk("#3b3b3b"), "#f0f2f5")
  assert.equal(autoInk("#000000"), "#f0f2f5")
})

test("swatch is the preset's pair when nothing was changed", () => {
  assert.deepEqual(swatch({ palette: "pastel" }, "blue"), { key: "blue", paper: "#cfe0fc", ink: "#1f2328", auto: false })
  assert.deepEqual(swatch({ palette: "dusk" }, "blue"), { key: "blue", paper: "#233a5c", ink: "#f0f2f5", auto: false })
  // A place the palette does not have is the first one.
  assert.equal(swatch({}, "neon").key, "yellow")
  assert.equal(swatch(null, "gray").paper, "#e5e7eb")
})

test("swatch applies a changed paper with a text color that follows it", () => {
  const dark = swatch({ colors: { yellow: { paper: "#222222" } } }, "yellow")
  assert.deepEqual(dark, { key: "yellow", paper: "#222222", ink: "#f0f2f5", auto: true })
  const light = swatch({ colors: { yellow: { paper: "#eeeeee" } } }, "yellow")
  assert.deepEqual(light, { key: "yellow", paper: "#eeeeee", ink: "#1f2328", auto: true })
})

test("swatch applies a text color given for a place", () => {
  const picked = swatch({ colors: { yellow: { paper: "#fff176", ink: "#1a4a9c" } } }, "yellow")
  assert.deepEqual(picked, { key: "yellow", paper: "#fff176", ink: "#1a4a9c", auto: false })
  // The text color alone changes, on the preset's paper.
  assert.deepEqual(swatch({ colors: { pink: { ink: "#8a1c4a" } } }, "pink"), { key: "pink", paper: "#fbd5e5", ink: "#8a1c4a", auto: false })
  // "auto" names the color that follows the paper.
  assert.deepEqual(swatch({ colors: { pink: { ink: "auto" } } }, "pink"), { key: "pink", paper: "#fbd5e5", ink: "#1f2328", auto: true })
  // A text color that is not a color changes nothing.
  assert.equal(swatch({ colors: { pink: { ink: "blueish" } } }, "pink").ink, "#1f2328")
})

test("colorsForNote honors one color for all notes", () => {
  const shared = { singleColor: true, defaultColor: "green" }
  assert.equal(colorsForNote(shared, "pink").key, "green")
  assert.equal(colorsForNote({ singleColor: false, defaultColor: "green" }, "pink").key, "pink")
})

test("toHsv and fromHsv make a round trip", () => {
  for (const hex of ["#ffffff", "#000000", "#a5d8ff", "#3b3b3b", "#ff0000", "#00ff80", "#123456"]) {
    const hsv = toHsv(hex)
    assert.equal(fromHsv(hsv.h, hsv.s, hsv.v), hex)
  }
  assert.deepEqual(toHsv("#ff0000"), { h: 0, s: 1, v: 1 })
  assert.equal(toHsv("#00ff00").h, 120)
  assert.equal(toHsv("#0000ff").h, 240)
})

test("fromHsv wraps a hue that is out of range and clamps the rest", () => {
  // -60 is 300 around the wheel: magenta, and 420 is 60: yellow.
  assert.equal(fromHsv(-60, 1, 1), "#ff00ff")
  assert.equal(fromHsv(420, 1, 1), "#ffff00")
  assert.equal(fromHsv(0, 5, -1), "#000000")
  assert.equal(fromHsv("x", "y", "z"), "#000000")
  assert.equal(fromHsv(180, 0, 1), "#ffffff")
})

test("new notes take the colors in turn", () => {
  assert.equal(nextColor(""), CYCLE[0])
  assert.equal(nextColor("gray"), CYCLE[0])
  CYCLE.forEach((color, i) => assert.equal(nextColor(color), CYCLE[(i + 1) % CYCLE.length]))
  assert.ok(CYCLE.every((color) => SLOTS.includes(color)))
  // One color for every note, and none named: the first place.
  assert.equal(colorsForNote({ singleColor: true, defaultColor: "auto" }, "pink").key, "yellow")
})
