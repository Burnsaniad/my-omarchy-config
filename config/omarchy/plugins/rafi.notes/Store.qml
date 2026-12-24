import QtQuick
import Quickshell
import Quickshell.Io
import "./lib/Notes.mjs" as Notes
import "./lib/Markdown.mjs" as Markdown
import "./lib/Palette.mjs" as Palette
import "./lib/Settings.mjs" as Settings

// The notes of the session. The shell makes one store, as the plugin's
// service, and the board on every monitor shows it, so there is a single
// writer of the file and a change made on one screen is on all of them.
//
// Three parts: what the boards read, the changes they can make, and keeping
// the file in step.
QtObject {
  id: store

  readonly property string moduleId: "rafi.notes"
  readonly property string dataDir: {
    var base = Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share"
    return base + "/omarchy-notes"
  }
  readonly property string filePath: dataDir + "/notes.json"

  // ------------------------------------------------------------------ reading

  // Pinned notes first, then newest first. The roles are noteId, body, color,
  // pinned, size, updated and created.
  readonly property ListModel notes: ListModel {}
  // Goes up with every change to the notes, for whatever lays them out.
  property int revision: 0
  // The file has been read.
  property bool loaded: false
  // Why the notes cannot be used, shown in their place; "" while they can.
  property string storageError: ""
  // Why the latest changes are not on disk; "" once a save has worked again.
  property string saveError: ""

  // The style settings, handed over by a bar's widget from its entry.
  property var settings: ({})
  // What reading a note needs to know: a color it does not name, or one the
  // palette does not have, becomes the default rather than losing the note.
  readonly property var noteOptions: {
    var chosen = Settings.normalize(store.settings).defaultColor
    return { colors: Palette.SLOTS, defaultColor: chosen === "auto" ? Palette.SLOTS[0] : chosen }
  }

  function indexOf(id) {
    var wanted = String(id || "")
    var at = store.notes.count - 1
    while (at >= 0 && store.notes.get(at).noteId !== wanted) at--
    return at
  }

  function get(id) {
    var at = indexOf(id)
    return at < 0 ? null : toNote(store.notes.get(at))
  }

  function list() {
    var all = []
    for (var at = 0; at < store.notes.count; at++) all.push(toNote(store.notes.get(at)))
    return all
  }

  // A model row and a note differ in one name: "id" means something else in QML.
  function toNote(row) {
    return {
      id: row.noteId, body: row.body, color: row.color, pinned: row.pinned === true,
      size: row.size, updated: row.updated, created: row.created
    }
  }

  function toRow(note) {
    return {
      noteId: note.id, body: note.body, color: note.color, pinned: note.pinned === true,
      size: note.size, updated: note.updated, created: note.created
    }
  }

  // A note the next board to open should bring up, as asked from outside the
  // bar. The count goes up with each ask, so an open board hears of it too.
  property var pendingFocus: null
  property int focusRequest: 0

  function requestFocus(id, mode) {
    store.pendingFocus = { id: String(id), mode: mode || "preview" }
    store.focusRequest++
  }

  // ----------------------------------------------------------------- changing

  // options: body, color, pin, size, and focus (false to leave the cursor be).
  // Gives back the new note, or null if there cannot be one.
  function addNote(options) {
    var wanted = options || {}
    // A note that could not be saved, or that would make a file too long to be
    // read again, is not made.
    if (store.storageError !== "" || store.notes.count >= Notes.MAX_NOTES) return null
    var now = Date.now()
    var note = Notes.normalizeNote({
      id: Notes.uniqueId(function(candidate) { return store.indexOf(candidate) >= 0 }),
      body: wanted.body,
      color: Palette.SLOTS.indexOf(wanted.color) >= 0 ? wanted.color : nextNoteColor(),
      pinned: wanted.pin === true,
      size: wanted.size,
      created: now,
      updated: now
    }, store.noteOptions)
    store.notes.insert(note.pinned ? 0 : pinnedTotal(), toRow(note))
    if (wanted.focus !== false) requestFocus(note.id, "write")
    changed(note.id)
    save()
    return note
  }

  function removeNote(id) {
    var at = indexOf(id)
    if (at < 0) return null
    var removed = toNote(store.notes.get(at))
    store.notes.remove(at)
    changed(removed.id)
    save()
    return removed
  }

  function setBody(id, body) {
    return assign(id, "body", Markdown.clampText(Markdown.normalize(body)))
  }

  function setColor(id, color) {
    var name = String(color || "").toLowerCase()
    return assign(id, "color", Palette.SLOTS.indexOf(name) >= 0 ? name : Palette.SLOTS[0])
  }

  function setSize(id, size) {
    return assign(id, "size", size === "wide" ? "wide" : "narrow")
  }

  // A note moves with its pin: to the very top when pinned, to the head of the
  // others when let go.
  function setPinned(id, pinned) {
    var wanted = pinned === true
    var before = get(id)
    if (!before || before.pinned === wanted) return before
    assign(id, "pinned", wanted)
    var from = indexOf(id)
    var to = wanted ? 0 : pinnedTotal()
    if (from !== to) store.notes.move(from, to, 1)
    store.revision++
    return get(id)
  }

  // Sets one field of a note. Setting what it already has is not a change, and
  // must not move its edited time or lay the board out again.
  function assign(id, field, value) {
    var at = indexOf(id)
    if (at < 0) return null
    if (store.notes.get(at)[field] !== value) {
      store.notes.setProperty(at, field, value)
      store.notes.setProperty(at, "updated", Date.now())
      changed(id)
      saveSoon()
    }
    return toNote(store.notes.get(at))
  }

  function pinnedTotal() {
    return list().filter(function(note) { return note.pinned }).length
  }

  // The color the settings name for new notes, or the one after the newest
  // note's.
  function nextNoteColor() {
    var chosen = Settings.normalize(store.settings).defaultColor
    if (chosen !== "auto") return chosen
    var newest = list().sort(function(a, b) { return b.created - a.created })[0]
    return Palette.nextColor(newest ? newest.color : "")
  }

  // ------------------------------------------------------------------ the file

  // Ids with a change not yet handed to a save, and those the save now under
  // way is carrying. Both win over the file if something else rewrites it.
  property var unsaved: ({})
  property var saving: ({})
  // The file's text as the notes were last taken from it or put into it, to
  // know our own save when the file watcher reports it.
  property string fileText: ""
  // The folder has passed its check. Nothing is read or written before.
  property bool folderReady: false

  function changed(id) {
    store.unsaved = both(store.unsaved, set(id))
    store.revision++
  }

  function set(id) {
    var one = {}
    one[id] = true
    return one
  }

  function both(first, second) {
    return Object.assign({}, first, second)
  }

  // Typing asks for a save with every key; one follows a pause.
  function saveSoon() {
    store.saveDelay.restart()
  }

  function save() {
    store.saveDelay.stop()
    // A file that could not be read is left alone for its owner to repair.
    if (!store.loaded || store.storageError !== "") return
    var next = Notes.serialize(list())
    var carried = store.unsaved
    store.unsaved = ({})
    if (next === store.fileText) return
    store.saving = carried
    store.fileText = next
    store.file.setText(next)
  }

  // Takes in what the file holds. It is accepted whole or not at all: reading
  // a broken or half-written file as "no notes" would let the next save erase
  // the only copy of them.
  function take(text) {
    if (text !== store.fileText) {
      var read = Notes.parseFile(text, store.noteOptions)
      if (!read.ok) {
        store.storageError = "unreadable: " + read.reason
        console.warn("notes: " + store.filePath + " is left as it is: " + read.reason)
        return
      }
      var merged = Notes.merge(read.notes, list(), both(store.saving, store.unsaved))
      store.notes.clear()
      merged.forEach(function(note) { store.notes.append(store.toRow(note)) })
      store.fileText = text
      store.revision++
    }
    store.storageError = ""
    store.loaded = true
    if (Object.keys(store.unsaved).length > 0) saveSoon()
  }

  property Timer saveDelay: Timer {
    interval: 300
    onTriggered: store.save()
  }

  // scripts/prepare-storage.sh says what it checks. The folder is handed over
  // as an argument, never made part of a command line.
  property Process folderCheck: Process {
    command: ["bash",
      decodeURIComponent(String(Qt.resolvedUrl("scripts/prepare-storage.sh")).replace(/^(file|qs):\/\//, "")),
      store.dataDir]
    stdout: StdioCollector {
      onStreamFinished: {
        var answer = this.text.trim()
        if (answer === "ready") {
          store.folderReady = true
          return
        }
        store.storageError = "unsafe: " + (answer || "the notes folder could not be checked")
        console.warn("notes: not using " + store.dataDir + " (" + store.storageError +
          "). Put it right and restart the shell.")
      }
    }
  }

  property FileView file: FileView {
    path: store.folderReady ? store.filePath : ""
    // Replaced in one step, so a reader never sees half a file, and finished
    // before the shell can go away.
    atomicWrites: true
    blockWrites: true
    watchChanges: true
    printErrors: false

    onLoaded: store.take(text())
    onFileChanged: reload()
    onLoadFailed: function(error) {
      // No file and no notes is simply an empty board.
      if (store.notes.count === 0 && /no such file/i.test(String(error))) {
        store.storageError = ""
        store.loaded = true
      }
    }
    onSaved: {
      store.saving = ({})
      store.saveError = ""
    }
    onSaveFailed: function(error) {
      // What this save carried is still only in memory.
      store.unsaved = store.both(store.saving, store.unsaved)
      store.saving = ({})
      store.fileText = ""
      store.saveError = String(error)
      console.warn("notes: could not save " + store.filePath + ": " + error)
    }
  }

  Component.onCompleted: store.folderCheck.running = true
  // A change still waiting for its pause is written on the way out.
  Component.onDestruction: if (store.saveDelay.running) store.save()
}
