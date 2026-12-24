import test from "node:test"
import assert from "node:assert/strict"

import { toggleWrap, togglePrefix } from "../lib/Editing.mjs"

// "a [word] here" is the text with "word" selected; the answer reads the same.
function apply(marked, change) {
  const start = marked.indexOf("[|")
  const end = marked.indexOf("|]") - 2
  const text = marked.replace("[|", "").replace("|]", "")
  const edit = change(text, start, end)
  const next = text.slice(0, edit.from) + edit.insert + text.slice(edit.to)
  return next.slice(0, edit.start) + "[|" + next.slice(edit.start, edit.end) + "|]" + next.slice(edit.end)
}

const bold = (t, s, e) => toggleWrap(t, s, e, "**")
const italic = (t, s, e) => toggleWrap(t, s, e, "*")
const checklist = (t, s, e) => togglePrefix(t, s, e, "- [ ] ")
const bullets = (t, s, e) => togglePrefix(t, s, e, "- ")

test("toggleWrap puts the marker on and takes it off", () => {
  assert.equal(apply("a [|word|] here", bold), "a **[|word|]** here")
  assert.equal(apply("a **[|word|]** here", bold), "a [|word|] here")
  assert.equal(apply("a [|word |]here", bold), "a **[|word|]** here")
  assert.equal(apply("a [||] here", bold), "a **[||]** here")
  assert.equal(apply("a **[||]** here", bold), "a [||] here")
})

test("toggleWrap keeps bold and italic apart", () => {
  assert.equal(apply("**[|word|]**", italic), "***[|word|]***")
  assert.equal(apply("***[|word|]***", italic), "**[|word|]**")
  assert.equal(apply("*[|word|]*", italic), "[|word|]")
  assert.equal(apply("*[|word|]*", bold), "***[|word|]***")
})

test("togglePrefix works on the whole of each selected line", () => {
  assert.equal(apply("one\ntw[||]o", checklist), "one\n- [ ] tw[||]o")
  assert.equal(apply("one\n- [ ] tw[||]o", checklist), "one\ntw[||]o")
  assert.equal(apply("[|one\ntwo|]\nthree", checklist), "[|- [ ] one\n- [ ] two|]\nthree")
  assert.equal(apply("[|- [x] one\n- [ ] two|]", checklist), "[|one\ntwo|]")
})

test("togglePrefix turns one kind of list into the other", () => {
  assert.equal(apply("- mi[||]lk", checklist), "- [ ] mi[||]lk")
  assert.equal(apply("- [ ] mi[||]lk", bullets), "- mi[||]lk")
  assert.equal(apply("  1. mi[||]lk", bullets), "  - mi[||]lk")
  assert.equal(apply("[||]", checklist), "- [ ] [||]")
})
