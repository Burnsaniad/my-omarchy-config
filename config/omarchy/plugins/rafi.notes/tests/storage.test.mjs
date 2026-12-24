import { test } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"
import { ID_PATTERN, MAX_TEXT_LENGTH, parseFile } from "../lib/Notes.mjs"
import { SLOTS } from "../lib/Palette.mjs"

const SCRIPT = fileURLToPath(new URL("../scripts/prepare-storage.sh", import.meta.url))
const WELCOME = readFileSync(new URL("../welcome.json", import.meta.url), "utf8")

// A throwaway place for a notes folder, removed after the test.
function place(t) {
  const root = mkdtempSync(join(tmpdir(), "notes-storage-"))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  const folder = join(root, "data with space", "omarchy-notes")
  return { root, folder, notes: join(folder, "notes.json") }
}

const prepare = (folder) => spawnSync("bash", [SCRIPT, folder], { encoding: "utf8" })
const mode = (path) => statSync(path).mode & 0o777

test("a new folder and notes file are private and readable as notes", (t) => {
  const { folder, notes } = place(t)
  const run = prepare(folder)
  assert.equal(run.stdout, "ready\n")
  assert.equal(run.status, 0)
  assert.equal(mode(folder), 0o700)
  assert.equal(mode(notes), 0o600)
  assert.equal(readFileSync(notes, "utf8"), WELCOME)
})

test("the welcome notes are read as they are written", () => {
  const written = JSON.parse(WELCOME).notes
  const read = parseFile(WELCOME, { colors: SLOTS, defaultColor: SLOTS[0] })
  assert.equal(read.ok, true)
  assert.equal(read.notes.length, 3)
  assert.equal(new Set(written.map((note) => note.id)).size, written.length)
  written.forEach((note, i) => {
    // An id or color the plugin would have to replace is a mistake in the file.
    assert.match(note.id, ID_PATTERN)
    assert.ok(SLOTS.includes(note.color))
    assert.ok(note.body.length <= MAX_TEXT_LENGTH)
    assert.deepEqual([read.notes[i].id, read.notes[i].color, read.notes[i].body], [note.id, note.color, note.body])
  })
})

test("a board the user emptied is left empty", (t) => {
  const { folder, notes } = place(t)
  mkdirSync(folder, { recursive: true })
  writeFileSync(notes, '{"version":1,"notes":[]}')
  assert.equal(prepare(folder).stdout, "ready\n")
  assert.equal(readFileSync(notes, "utf8"), '{"version":1,"notes":[]}')
})

test("loose permissions are tightened and the notes left as they were", (t) => {
  const { folder, notes } = place(t)
  mkdirSync(folder, { recursive: true })
  writeFileSync(notes, "kept as it is")
  chmodSync(folder, 0o755)
  chmodSync(notes, 0o644)
  assert.equal(prepare(folder).stdout, "ready\n")
  assert.equal(mode(folder), 0o700)
  assert.equal(mode(notes), 0o600)
  assert.equal(readFileSync(notes, "utf8"), "kept as it is")
})

test("a notes file that is a link is refused and its target not touched", (t) => {
  const { root, folder, notes } = place(t)
  const target = join(root, "elsewhere")
  mkdirSync(folder, { recursive: true })
  writeFileSync(target, "not ours to change")
  chmodSync(target, 0o644)
  symlinkSync(target, notes)
  const run = prepare(folder)
  assert.equal(run.stdout, "notes.json is a symbolic link\n")
  assert.equal(run.status, 1)
  assert.equal(mode(target), 0o644)
  assert.ok(lstatSync(notes).isSymbolicLink())
})

test("a link that points nowhere is refused rather than written through", (t) => {
  const { root, folder, notes } = place(t)
  mkdirSync(folder, { recursive: true })
  symlinkSync(join(root, "absent"), notes)
  assert.equal(prepare(folder).stdout, "notes.json is a symbolic link\n")
  assert.equal(existsSync(join(root, "absent")), false)
})

test("a folder in the place of the notes file is refused", (t) => {
  const { folder, notes } = place(t)
  mkdirSync(notes, { recursive: true })
  assert.equal(prepare(folder).stdout, "notes.json is not a regular file\n")
})

test("a file in the place of the folder is refused", (t) => {
  const { folder } = place(t)
  mkdirSync(join(folder, ".."), { recursive: true })
  writeFileSync(folder, "")
  assert.equal(prepare(folder).stdout, "the notes folder could not be created\n")
})

test("no folder named is refused", () => {
  assert.equal(prepare("").stdout, "no notes folder was named\n")
})

test("a notes folder that is a link is refused before anything touches it", (t) => {
  const { root, folder } = place(t)
  const elsewhere = join(root, "elsewhere")
  mkdirSync(elsewhere)
  chmodSync(elsewhere, 0o755)
  mkdirSync(join(folder, ".."), { recursive: true })
  symlinkSync(elsewhere, folder)
  const run = prepare(folder)
  assert.equal(run.status, 1)
  assert.equal(run.stdout, "the notes folder is a symbolic link\n")
  assert.equal(mode(elsewhere), 0o755)
  assert.equal(existsSync(join(elsewhere, "notes.json")), false)
})
