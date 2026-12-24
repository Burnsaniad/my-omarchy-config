import test from "node:test"
import assert from "node:assert/strict"

import { split, toggleTask, isPlain, MAX_BLOCKS } from "../lib/Blocks.mjs"
import { sanitize } from "../lib/Markdown.mjs"

const item = (text, extra = {}) => ({ type: "item", text, marker: "", depth: 0, checked: null, line: 0, ...extra })

test("split keeps plain Markdown as one block of text", () => {
  assert.deepEqual(split("# Title\n\nA paragraph\non two lines.\n"), [{ type: "text", text: "# Title\n\nA paragraph\non two lines." }])
  assert.deepEqual(split(""), [])
  assert.deepEqual(split(undefined), [])
})

test("split reads list items, their boxes and their line", () => {
  assert.deepEqual(split("Todo\n\n- [x] done\n- [ ] not yet\n- plain"), [
    { type: "text", text: "Todo" },
    item("done", { checked: true, line: 2 }),
    item("not yet", { checked: false, line: 3 }),
    item("plain", { line: 4 })
  ])
  // A box with nothing after it is still a box.
  assert.deepEqual(split("- [ ]"), [item("", { checked: false })])
  // A rule is not a list item.
  assert.deepEqual(split("- - -"), [{ type: "rule", text: "" }])
})

test("split nests items and counts the numbered ones", () => {
  const blocks = split("3. three\n3. four\n   - inside\n      - deeper\n7. five")
  assert.deepEqual(blocks.map((b) => [b.marker, b.depth, b.text]), [
    ["3.", 0, "three"], ["4.", 0, "four"], ["", 1, "inside"], ["", 2, "deeper"], ["5.", 0, "five"]
  ])
})

test("split keeps the indented lines under an item with it", () => {
  assert.deepEqual(split("- one\n  and on\n\nafter"), [item("one\nand on"), { type: "text", text: "after" }])
  // Four spaces outside a list is code, left for the renderer.
  assert.deepEqual(split("    - not a list"), [{ type: "text", text: "    - not a list" }])
})

test("split takes code blocks whole, whatever is in them", () => {
  assert.deepEqual(split("```bash\n- [ ] not a task\n> not a quote\n```\n- [ ] a task"), [
    { type: "code", text: "- [ ] not a task\n> not a quote" },
    item("a task", { checked: false, line: 4 })
  ])
  // A fence left open runs to the end.
  assert.deepEqual(split("~~~\nrest"), [{ type: "code", text: "rest" }])
})

test("split joins the lines of a quote", () => {
  assert.deepEqual(split("> one\n> two\n\nthree"), [{ type: "quote", text: "one\ntwo" }, { type: "text", text: "three" }])
})

test("split gives a link definition to every block that may use it", () => {
  const blocks = split("- see [here][a]\n\n[a]: https://example.com")
  assert.equal(blocks[0].text, "see [here][a]\n\n[a]: https://example.com")
})

test("split stops making blocks at the limit and keeps the rest", () => {
  const blocks = split(Array.from({ length: MAX_BLOCKS + 50 }, (_, i) => `- ${i}`).join("\n"))
  assert.equal(blocks.length, MAX_BLOCKS + 1)
  assert.equal(blocks.at(-1).type, "text")
  assert.ok(blocks.at(-1).text.endsWith(`- ${MAX_BLOCKS + 49}`))
})

test("no block carries an image that sanitize would let through", () => {
  const source = "- ![a](file:///etc/passwd)\n> <img src=x>\n\n![b][r]\n\n[r]: file:///tmp/x"
  for (const block of split(source)) {
    const shown = sanitize(block.text)
    assert.ok(!/!\[[^\]]*\]\(/.test(shown), shown)
    assert.ok(!/<img/i.test(shown), shown)
  }
})

test("toggleTask ticks and unticks one box and nothing else", () => {
  const source = "- [ ] a [ ]\n  - [x] b\n1. [ ] c\ntext [ ]"
  assert.equal(toggleTask(source, 0), "- [x] a [ ]\n  - [x] b\n1. [ ] c\ntext [ ]")
  assert.equal(toggleTask(source, 1), "- [ ] a [ ]\n  - [ ] b\n1. [ ] c\ntext [ ]")
  assert.equal(toggleTask(source, 2), "- [ ] a [ ]\n  - [x] b\n1. [x] c\ntext [ ]")
  assert.equal(toggleTask(source, 3), source)
  assert.equal(toggleTask(source, 9), source)
  assert.equal(toggleTask(source, -1), source)
})

test("isPlain says when there is nothing for Markdown to read", () => {
  assert.equal(isPlain("Call the bank at 10:00 (before lunch)!"), true)
  for (const text of ["**bold**", "a_b", "`c`", "[d](e)", "<f>", "a &amp; b", "https://x.y", "two\nlines"]) {
    assert.equal(isPlain(text), false, text)
  }
})

test("a rule is its own block, and dashes under text are a heading", () => {
  assert.deepEqual(split("a\n\n---\nb").map((block) => block.type), ["text", "rule", "text"])
  assert.deepEqual(split("- a\n---").map((block) => block.type), ["item", "rule"])
  assert.deepEqual(split("a\n***").map((block) => block.type), ["text", "rule"])
  assert.deepEqual(split("Title\n---").map((block) => block.type), ["text"])
})
