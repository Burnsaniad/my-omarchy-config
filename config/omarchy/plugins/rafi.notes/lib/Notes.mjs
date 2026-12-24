// The notes file: what a note is, how the file is read and written, and how a
// note is named on the command line. Pure functions only, so they run under
// node --test as well as in the shell.

import { clampText, normalize, MAX_TEXT_LENGTH } from "./Markdown.mjs"

export var FILE_VERSION = 1

// A board is for notes in reach, not an archive. Past this the file is
// refused rather than trimmed, so nothing is ever dropped silently.
export var MAX_NOTES = 500

export var SIZES = ["narrow", "wide"]

// The id of a note on the command line: it starts with a letter, so it can
// never be mistaken for a number, and uses only lowercase letters and digits,
// so it needs no quoting in any shell.
export var ID_PATTERN = /^[a-z][a-z0-9]{7,11}$/

// Time in base 36, which sorts, plus two characters of randomness: ids stay
// short enough to type, and two made in different milliseconds never meet.
export function newId(now, random) {
  var time = (now === undefined ? Date.now() : now).toString(36)
  var noise = Math.floor((random === undefined ? Math.random : random)() * 1296)
    .toString(36)
    .padStart(2, "0")
  return (time + noise).toLowerCase()
}

// An id that `taken(id)` says no note has. Within one millisecond there are
// only 1296 ids, so two notes made then can ask for the same one; a few more
// tries settle it, and a run that keeps meeting one steps the clock forward.
export function uniqueId(taken, now, random) {
  var base = now === undefined ? Date.now() : now
  var check = typeof taken === "function" ? taken : function() { return false }
  for (var attempt = 0; attempt < 1000; attempt++) {
    var id = newId(base + Math.floor(attempt / 4), random)
    if (!check(id)) return id
  }
  return newId(base + 1000, random)
}

// "pinned" as a file written by hand may have it, as well as the true the
// plugin writes.
function isTrue(value) {
  return value === true || value === "true" || value === 1
}

function numberOf(value, fallback) {
  var n = Number(value)
  return Number.isFinite(n) && n > 0 ? Math.round(n) : fallback
}

// One note as the plugin keeps it, whatever the file or a caller sent. A note
// short of a usable id gets one: losing a note over a missing field would be
// the wrong repair. options.colors are the keys the palette knows and
// options.defaultColor the one a note with no color of its own takes.
export function normalizeNote(raw, options) {
  var settings = options || {}
  var source = raw && typeof raw === "object" && !Array.isArray(raw) ? raw : {}
  var colors = settings.colors || []
  var now = numberOf(settings.now, Date.now())
  var id = String(source.id === undefined ? "" : source.id).trim().toLowerCase()
  if (!ID_PATTERN.test(id)) id = newId(now)
  var color = String(source.color === undefined ? "" : source.color).trim().toLowerCase()
  var size = String(source.size === undefined ? "" : source.size).trim().toLowerCase()
  var updated = numberOf(source.updated, now)
  return {
    id: id,
    body: clampText(normalize(source.body === undefined ? source.text : source.body)),
    color: colors.indexOf(color) >= 0 ? color : (settings.defaultColor || colors[0] || ""),
    pinned: isTrue(source.pinned) || isTrue(source.pin),
    size: SIZES.indexOf(size) >= 0 ? size : SIZES[0],
    updated: updated,
    created: numberOf(source.created, updated)
  }
}

function fail(reason) {
  return { ok: false, reason: reason, notes: [] }
}

// Reads notes.json. The whole file is checked before any note is taken, and
// anything that is not a notes file is refused: a file caught half written or
// broken must not come back as an empty board that is then saved over it.
// A bare array of notes is read too, for a file made by hand.
export function parseFile(text, options) {
  var source = String(text === undefined || text === null ? "" : text)
  if (source.trim() === "") return { ok: true, notes: [] }
  var data
  try {
    data = JSON.parse(source)
  } catch (error) {
    return fail("not a JSON file (" + error.message + ")")
  }
  var list = Array.isArray(data) ? data
    : data && typeof data === "object" && Array.isArray(data.notes) ? data.notes : null
  if (!list) return fail("neither a list of notes nor an object with a notes list")
  if (list.length > MAX_NOTES) return fail("more than " + MAX_NOTES + " notes")
  for (var i = 0; i < list.length; i++) {
    if (!list[i] || typeof list[i] !== "object" || Array.isArray(list[i])) {
      return fail("note " + i + " is not an object")
    }
  }
  var notes = list.map(function(entry) { return normalizeNote(entry, options) })
  var seen = Object.create(null)
  for (var j = 0; j < notes.length; j++) {
    // Two notes that ended up with one id would answer to it together; the
    // later one is given its own.
    if (seen[notes[j].id]) notes[j].id = newId()
    seen[notes[j].id] = true
  }
  return { ok: true, notes: notes }
}

// Whether a note is one the search box's text asks for: every word of it
// somewhere in the note, in any case.
export function matches(body, query) {
  var text = String(body === undefined || body === null ? "" : body).toLowerCase()
  var words = String(query === undefined || query === null ? "" : query).toLowerCase().split(/\s+/)
  for (var i = 0; i < words.length; i++) {
    if (words[i] !== "" && text.indexOf(words[i]) < 0) return false
  }
  return true
}

export function serialize(notes) {
  var list = (Array.isArray(notes) ? notes : []).map(function(note) {
    return {
      id: note.id,
      body: note.body,
      color: note.color,
      pinned: note.pinned === true,
      size: note.size,
      updated: note.updated,
      created: note.created
    }
  })
  return JSON.stringify({ version: FILE_VERSION, notes: list }, null, 2) + "\n"
}

// The note an id from the command line names: the whole id, or a start of one
// that only one note has. A start several notes share names none of them,
// and that is -2 rather than -1 so the caller can say which it was.
export function findIndex(notes, query) {
  var needle = String(query === undefined || query === null ? "" : query).trim().toLowerCase()
  if (needle === "") return -1
  var match = -1
  for (var i = 0; i < notes.length; i++) {
    var id = String(notes[i].id || "").toLowerCase()
    if (id === needle) return i
    if (id.slice(0, needle.length) === needle) {
      if (match >= 0) return -2
      match = i
    }
  }
  return match
}

export { MAX_TEXT_LENGTH }

// What the board holds once something else has changed the file. `pending`
// names, by id, the notes with a change of ours that is not on disk yet. For
// those our side wins, whether the change is an edit, a new note or a removal.
export function merge(fromFile, mine, pending) {
  var local = Object.create(null)
  mine.forEach(function(note) { local[note.id] = note })
  var result = []
  var taken = Object.create(null)
  fromFile.forEach(function(theirs) {
    var ours = pending[theirs.id] === true
    // Removed here, and the file has not caught up.
    if (ours && !local[theirs.id]) return
    result.push(ours ? local[theirs.id] : theirs)
    taken[theirs.id] = true
  })
  // Notes the file does not know yet, as near to where they were as it allows.
  mine.forEach(function(note, at) {
    if (pending[note.id] === true && !taken[note.id]) result.splice(Math.min(at, result.length), 0, note)
  })
  return result
}
