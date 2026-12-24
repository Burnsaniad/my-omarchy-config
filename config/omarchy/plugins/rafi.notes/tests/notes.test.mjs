import test from "node:test"
import assert from "node:assert/strict"

import {
  FILE_VERSION,
  MAX_NOTES,
  MAX_TEXT_LENGTH,
  ID_PATTERN,
  SIZES,
  newId,
  uniqueId,
  normalizeNote,
  parseFile,
  serialize,
  findIndex, matches, merge } from "../lib/Notes.mjs"

const OPTIONS = {
  colors: ["yellow", "pink", "gray"],
  defaultColor: "yellow",
  now: 1700000000000
}

test("newId is short, lowercase, starts with a letter and sorts by time", () => {
  const a = newId(1700000000000, () => 0)
  const b = newId(1700000000001, () => 0.999)
  assert.match(a, ID_PATTERN)
  assert.match(b, ID_PATTERN)
  assert.ok(a < b, `${a} should sort before ${b}`)
  // Same millisecond, different randomness: different ids.
  assert.notEqual(newId(1700000000000, () => 0), newId(1700000000000, () => 0.5))
  assert.match(newId(), ID_PATTERN)
})

test("ids made in different milliseconds never meet", () => {
  const seen = new Set()
  for (let i = 0; i < 20000; i++) seen.add(newId(1700000000000 + i))
  assert.equal(seen.size, 20000)
})

test("uniqueId steps around an id a note already has", () => {
  // Every id the first four milliseconds can make is taken.
  const taken = new Set()
  for (let ms = 0; ms < 4; ms++) {
    for (let n = 0; n < 1296; n++) taken.add(newId(1700000000000 + ms, () => n / 1296))
  }
  const id = uniqueId((candidate) => taken.has(candidate), 1700000000000)
  assert.match(id, ID_PATTERN)
  assert.equal(taken.has(id), false)
  // With nothing taken it is the plain id, and with no check at all too.
  assert.equal(uniqueId(undefined, 1700000000000, () => 0), newId(1700000000000, () => 0))
})

test("normalizeNote repairs a note rather than dropping it", () => {
  const note = normalizeNote({ text: "hi\r\nthere", color: "PINK", size: "wide", pin: 1, updated: "5" }, OPTIONS)
  assert.equal(note.body, "hi\nthere")
  assert.equal(note.color, "pink")
  assert.equal(note.pinned, true)
  assert.equal(note.size, "wide")
  assert.equal(note.updated, 5)
  assert.equal(note.created, 5)
  assert.match(note.id, ID_PATTERN)

  const empty = normalizeNote(null, OPTIONS)
  assert.equal(empty.body, "")
  assert.equal(empty.color, "yellow")
  assert.equal(empty.size, "narrow")
  assert.equal(empty.pinned, false)
  assert.equal(empty.updated, OPTIONS.now)

  // A color or size the palette does not know falls back, and an id that is
  // not usable gets a new one.
  const odd = normalizeNote({ id: "1", color: "neon", size: "huge" }, OPTIONS)
  assert.match(odd.id, ID_PATTERN)
  assert.equal(odd.color, "yellow")
  assert.equal(odd.size, SIZES[0])
})

test("normalizeNote caps a note that is too long", () => {
  const note = normalizeNote({ body: "x".repeat(MAX_TEXT_LENGTH + 500) }, OPTIONS)
  assert.equal(note.body.length, MAX_TEXT_LENGTH)
})

test("parseFile reads an empty file as no notes", () => {
  assert.deepEqual(parseFile(""), { ok: true, notes: [] })
  assert.deepEqual(parseFile("  \n "), { ok: true, notes: [] })
  assert.deepEqual(parseFile(undefined), { ok: true, notes: [] })
})

test("parseFile reads the file the plugin writes", () => {
  const notes = [
    { id: "aaaaaaaaaa", body: "one", color: "pink", pinned: true, size: "wide", updated: 3, created: 2 },
    { id: "bbbbbbbbbb", body: "two", color: "yellow", pinned: false, size: "narrow", updated: 5, created: 4 }
  ]
  const parsed = parseFile(serialize(notes), OPTIONS)
  assert.equal(parsed.ok, true)
  assert.deepEqual(parsed.notes, notes)
  assert.equal(JSON.parse(serialize(notes)).version, FILE_VERSION)
})

test("parseFile reads a bare array of notes", () => {
  const parsed = parseFile('[{"id":"aaaaaaaaaa","body":"x"}]', OPTIONS)
  assert.equal(parsed.ok, true)
  assert.equal(parsed.notes[0].body, "x")
})

test("parseFile refuses anything that is not a notes file", () => {
  assert.equal(parseFile("{not json").ok, false)
  assert.equal(parseFile("42").ok, false)
  assert.equal(parseFile('"a string"').ok, false)
  assert.equal(parseFile('{"version": 1}').ok, false)
  assert.equal(parseFile('{"notes": "nope"}').ok, false)
  assert.equal(parseFile('[{"id":"aaaaaaaaaa"}, 7]').ok, false)
  assert.equal(parseFile('[[]]').ok, false)
})

test("parseFile refuses a file with too many notes instead of trimming it", () => {
  const many = []
  for (let i = 0; i < MAX_NOTES + 1; i++) many.push({ body: "x" })
  assert.equal(parseFile(JSON.stringify({ notes: many }), OPTIONS).ok, false)
  many.pop()
  assert.equal(parseFile(JSON.stringify({ notes: many }), OPTIONS).notes.length, MAX_NOTES)
})

test("parseFile gives notes that share an id their own", () => {
  const parsed = parseFile('[{"id":"aaaaaaaaaa","body":"a"},{"id":"aaaaaaaaaa","body":"b"}]', OPTIONS)
  assert.equal(parsed.ok, true)
  assert.notEqual(parsed.notes[0].id, parsed.notes[1].id)
  assert.equal(parsed.notes[1].body, "b")
})

test("findIndex matches a whole id or a unique start", () => {
  const notes = [{ id: "abcdefghij" }, { id: "abcxyz1234" }, { id: "zzzzzzzzzz" }]
  assert.equal(findIndex(notes, "zzzzzzzzzz"), 2)
  assert.equal(findIndex(notes, "ABCDEF"), 0)
  assert.equal(findIndex(notes, "zzz"), 2)
  // A start two notes share names neither, and nothing names none.
  assert.equal(findIndex(notes, "abc"), -2)
  assert.equal(findIndex(notes, "qqq"), -1)
  assert.equal(findIndex(notes, ""), -1)
})

test("matches wants every word of the search somewhere in the note", () => {
  assert.equal(matches("Buy oat MILK today", "milk oat"), true)
  assert.equal(matches("Buy oat milk", "milk bread"), false)
  assert.equal(matches("anything", "   "), true)
  assert.equal(matches(undefined, "x"), false)
})

test("merge takes the file's notes but keeps our changes that are not saved", () => {
  const note = (id, body) => ({ id, body })
  const file = [note("new-outside", "theirs"), note("a", "theirs"), note("b", "theirs"), note("gone", "theirs")]
  const mine = [note("added", "ours"), note("a", "ours"), note("b", "ours"), note("dropped", "ours")]
  assert.deepEqual(merge(file, mine, { added: true, a: true, gone: true }), [
    note("added", "ours"), note("new-outside", "theirs"), note("a", "ours"), note("b", "theirs")
  ])
  // With nothing pending the file is the truth.
  assert.deepEqual(merge(file, mine, {}), file)
  // An id that names something every object has is still only a note.
  assert.deepEqual(merge([note("constructor", "theirs")], [], {}), [note("constructor", "theirs")])
})
