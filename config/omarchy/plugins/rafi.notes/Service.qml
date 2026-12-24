import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "./lib/Notes.mjs" as Notes
import "./lib/Markdown.mjs" as Markdown
import "./lib/Palette.mjs" as Palette

// The plugin's service: the one store, and the door the command line comes in
// by. The shell makes a single copy of this for the session and hands the
// bars' widgets a facade that reaches it, so every monitor reads and writes
// the same notes.
//
// Every function answers with one line of JSON, { ok: true, ... } or
// { ok: false, error, message }, so the command line has one thing to parse
// whichever way the call reached it (the shell's own socket or qs ipc).
//
// A function that takes a payload is not given it as text but as the name of a
// file holding it: the arguments of a process can be read by others, and a
// payload may hold the text of a note.
Store {
  id: store

  // Set by the shell: the plugin's scoped shell facade, which reaches this
  // plugin's own panel and nothing else.
  property var shell: null

  readonly property string version: "1.0.0"

  function answer(value) { return JSON.stringify(value) }
  function refuse(error, message) { return JSON.stringify({ ok: false, error: error, message: message }) }

  // Where the command line leaves its request files.
  readonly property string requestDir: Quickshell.env("XDG_RUNTIME_DIR") + "/omarchy-notes"

  property FileView requestFile: FileView {
    preload: false
    blockAllReads: true
    printErrors: false
  }

  // The object a request file holds, or null.
  function requestData(name) {
    // Only a name the command line makes, so there is no way out of the folder.
    if (!/^request-[A-Za-z0-9]{10}$/.test(String(name))) return null
    store.requestFile.path = store.requestDir + "/" + name
    store.requestFile.reload()
    var text = store.requestFile.text()
    store.requestFile.path = ""
    var data
    try {
      data = JSON.parse(text)
    } catch (error) {
      return null
    }
    return data && typeof data === "object" && !Array.isArray(data) ? data : null
  }

  // Runs a call on what its request file holds. One that cannot be read is
  // refused, never taken as empty: an empty "add" would make a note.
  function withRequest(name, run) {
    var data = requestData(name)
    return data ? run(data) : refuse("bad-request", "the request could not be read")
  }

  // Brings a note up: opens the panel on the monitor that has the focus (the
  // bar picks that copy of it) and asks for the note in there.
  function reveal(id, mode) {
    if (id) requestFocus(id, mode)
    if (shell) shell.summon(moduleId, "{}")
  }

  // Why the values in a payload cannot be used, as a refusal, or "". A bad
  // value is said rather than quietly swapped for a default.
  function invalid(data) {
    if (String(data.body === undefined ? "" : data.body).length > Markdown.MAX_TEXT_LENGTH) {
      return refuse("too-long", "a note holds at most " + Markdown.MAX_TEXT_LENGTH + " characters")
    }
    if (data.color !== undefined && Palette.SLOTS.indexOf(data.color) < 0) {
      return refuse("bad-color", "the colors are " + Palette.SLOTS.join(", "))
    }
    if (data.size !== undefined && Notes.SIZES.indexOf(data.size) < 0) {
      return refuse("bad-size", "the sizes are " + Notes.SIZES.join(", "))
    }
    return ""
  }

  // The note a payload names, by its id or a start of it that only one note
  // has: { note } or { error } with the refusal to answer with.
  function named(data) {
    if (storageError !== "") return { error: refuse("storage", storageError) }
    var notes = list()
    var at = Notes.findIndex(notes, data.id)
    if (at === -2) return { error: refuse("ambiguous", "more than one note starts with " + data.id) }
    if (at < 0) return { error: refuse("not-found", "no note has the id " + data.id) }
    return { note: notes[at] }
  }

  // What a list of notes says about each: all but the text itself.
  function summaries(notes) {
    return notes.map(function(note) {
      return {
        id: note.id, color: note.color, pinned: note.pinned, size: note.size,
        updated: note.updated, created: note.created,
        excerpt: Markdown.excerpt(note.body, 100)
      }
    })
  }

  // ShellIpc, so omarchy-shell reaches this over the shell's own socket.
  property ShellIpc ipc: ShellIpc {
    // The target is the plugin's id: namespaced like the plugin, so it cannot
    // meet another plugin's target.
    target: store.moduleId

    // Whether the plugin is up, and how many notes it holds.
    function ping(): string {
      return store.answer({ ok: true, version: store.version, count: store.notes.count })
    }

    // The notes as the shell holds them right now, each with a one-line
    // excerpt of its text in place of the text.
    function list(): string {
      return store.answer({ ok: true, notes: store.summaries(store.list()) })
    }

    // The same for the notes that hold every word asked for, as the board's
    // search finds them. payload: { query }.
    function search(request: string): string {
      return store.withRequest(request, function(data) {
        var query = String(data.query || "").trim()
        if (query === "") return store.refuse("no-query", "give words to search for")
        if (store.storageError !== "") return store.refuse("storage", store.storageError)
        var found = store.list().filter(function(note) { return Notes.matches(note.body, query) })
        return store.answer({ ok: true, notes: store.summaries(found) })
      })
    }

    // One note with its whole text. payload: { id }.
    function read(request: string): string {
      return store.withRequest(request, function(data) {
        var found = store.named(data)
        return found.error || store.answer({ ok: true, note: found.note })
      })
    }

    // payload: { body, color?, pin?, size?, open? }. open is "write" to bring
    // the new note up ready to type in, "preview" to bring it up rendered, or
    // false to leave the panel as it is.
    function add(request: string): string {
      return store.withRequest(request, function(data) {
        if (store.storageError !== "") return store.refuse("storage", store.storageError)
        if (store.notes.count >= Notes.MAX_NOTES) {
          return store.refuse("too-many", "the board holds at most " + Notes.MAX_NOTES + " notes")
        }
        var bad = store.invalid(data)
        if (bad) return bad
        var note = store.addNote({ body: data.body, color: data.color, pin: data.pin === true, size: data.size, focus: false })
        if (!note) return store.refuse("storage", store.storageError)
        if (data.open === "write" || data.open === "preview") store.reveal(note.id, data.open)
        return store.answer({ ok: true, id: note.id, note: note })
      })
    }

    // payload: { id, body?, append?, color?, pin?, size?, ifUpdated?, open? }.
    // A field left out is left as it is. append adds lines to the end of the
    // text. ifUpdated refuses the change when the note has been edited since
    // the time given.
    function update(request: string): string {
      return store.withRequest(request, function(data) {
        var found = store.named(data)
        if (found.error) return found.error
        var id = found.note.id
        if (data.ifUpdated !== undefined && data.ifUpdated !== found.note.updated) {
          return store.refuse("changed", "the note was edited in the meantime")
        }
        if (data.append !== undefined) {
          data.body = found.note.body === "" ? String(data.append) : found.note.body.replace(/\n+$/, "") + "\n" + data.append
        }
        var bad = store.invalid(data)
        if (bad) return bad
        if (data.body !== undefined) store.setBody(id, data.body)
        if (data.color !== undefined) store.setColor(id, data.color)
        if (data.size !== undefined) store.setSize(id, data.size)
        if (data.pin !== undefined) store.setPinned(id, data.pin === true)
        if (data.open === "write" || data.open === "preview") store.reveal(id, data.open)
        return store.answer({ ok: true, id: id, note: store.get(id) })
      })
    }

    // payload: { id }. The note that was removed comes back in the answer.
    function remove(request: string): string {
      return store.withRequest(request, function(data) {
        var found = store.named(data)
        if (found.error) return found.error
        store.removeNote(found.note.id)
        return store.answer({ ok: true, id: found.note.id, note: found.note })
      })
    }

    // Brings a note up in the panel. payload: { id, mode? } ("write", the
    // default, or "preview").
    function show(request: string): string {
      return store.withRequest(request, function(data) {
        var found = store.named(data)
        if (found.error) return found.error
        store.reveal(found.note.id, data.mode === "preview" ? "preview" : "write")
        return store.answer({ ok: true, id: found.note.id })
      })
    }

    function open(): string {
      if (shell) shell.summon(moduleId, "{}")
      return store.answer({ ok: true, open: true })
    }

    function close(): string {
      if (shell) shell.hide(moduleId)
      return store.answer({ ok: true, open: false })
    }

    function toggle(): string {
      if (shell) shell.toggle(moduleId, "{}")
      return store.answer({ ok: true, open: shell ? shell.isPluginOpen(moduleId) === true : false })
    }
  }
}
