import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import ".."
import "../components"
import "../lib/Settings.mjs" as Settings
import "./samples.mjs" as Samples

// Development preview of the board, outside the shell: the same Board the
// panel shows, in a plain window, filled with sample notes, with its picture
// saved to a file. dev/preview.sh runs it. It touches nothing of the shell's:
// the notes go to a data directory of the preview's own.
//
// The window is a FloatingWindow rather than the panel itself: a panel is a
// layer-shell surface, which needs the compositor, and the point here is to
// look at the notes with the compositor out of the way.
ShellRoot {
  id: preview

  readonly property string scene: Quickshell.env("OMARCHY_NOTES_SCENE") || "board"
  readonly property string out: Quickshell.env("OMARCHY_NOTES_OUT") || "notes-" + scene + ".png"

  property var cfg: Settings.normalize(sceneSettings())
  property var added: []
  // 0 waiting for the store, 1 notes placed, 2 state set, 3 captured.
  property string checked: ""
  property int step: 0
  property int settle: 0
  // How often the board asked to be closed.
  property int closes: 0
  // The scenes that press keys, which need Qt's test events.
  readonly property bool pressing: scene === "keys" || scene === "prefix"

  function change(key, value) {
    var patch = {}
    patch[key] = value
    preview.cfg = Settings.merge(preview.cfg, patch)
  }

  // What a scene sets beyond the defaults.
  function sceneSettings() {
    if (scene === "plain") return { markdown: false }
    if (scene === "dusk") return { palette: "dusk", cornerRadius: 8, fontSize: 15, backdrop: 0.9 }
    return {}
  }

  // The editing a user does, driven through the board, with the note's text
  // checked after every step: an editor that loses or rewrites a note must not
  // get past here. Says "edit ok" or the first step that went wrong.
  function editCheck() {
    var id = added[0].id
    var written = added[0].body
    var typed = written + "!"
    var said = function() { return storage.notes.get(storage.indexOf(id)).body }
    var card = function() { return board.cardFor(id) }
    var editor = function() { return card().editor }
    var steps = [
      ["rendered", function() { return said() === written && editor().text === "" }],
      ["open", function() { card().begin(-1); return said() === written && editor().text === written }],
      ["type", function() { editor().insert(editor().length, "!"); return said() === typed }],
      ["finish", function() { card().finish(false); return said() === typed && editor().text === "" }],
      ["source", function() { card().toggleSource(); return said() === typed && editor().text === typed }],
      ["reopen", function() { card().begin(-1); card().finish(false); card().toggleSource(); return said() === typed }],
      ["outside", function() { storage.setBody(id, written); card().begin(-1); storage.setBody(id, typed); return editor().text === typed && said() === typed }],
      ["close", function() { board.reset(); return said() === typed && board.editingId === "" }],
      ["bold", function() { storage.setBody(id, "milk"); card().begin(-1); editor().select(0, 4); card().format("bold"); return said() === "**milk**" && card().editing }],
      ["checklist", function() { card().format("checklist"); return said() === "- [ ] **milk**" }],
      ["unmake", function() { card().format("checklist"); card().format("bold"); card().finish(false); return said() === "milk" }],
      ["search", function() { board.query = "no such words"; var hidden = !card().matches; board.query = "MIL"; var back = card().matches; board.query = ""; return hidden && back }],
      ["tick", function() { storage.setBody(id, "- [ ] a\n- [ ] b"); return true }]
    ]
    for (var i = 0; i < steps.length; i++) {
      if (!steps[i][1]()) return "edit FAILED at " + steps[i][0] + ": " + JSON.stringify(said())
    }
    return ""
  }

  // The second half, once the boxes have been laid out: a click on the second
  // box, where it is drawn, ticks that line and no other, without opening the
  // note.
  function clickCheck() {
    var id = added[0].id
    var card = board.cardFor(id)
    var view = card.rendered
    var said = function() { return storage.notes.get(storage.indexOf(id)).body }
    for (var y = 0; view && y < view.height; y += 2) {
      if (view.taskAt(8, y) !== 1) continue
      card.click(view, 8, y)
      if (said() !== "- [ ] a\n- [x] b" || card.editing) return "edit FAILED at click: " + JSON.stringify(said())
      return "edit ok"
    }
    return "edit FAILED: no checkbox found"
  }

  // Two notes on top of each other, or "".
  function overlap() {
    var cards = []
    for (var i = 0; i < storage.notes.count; i++) {
      var card = board.cardFor(storage.notes.get(i).noteId)
      if (!card || !card.matches) continue
      for (var j = 0; j < cards.length; j++) {
        var other = cards[j]
        if (card.x < other.x + other.width && other.x < card.x + card.width
            && card.y < other.y + other.height && other.y < card.y + card.height) {
          return "layout FAILED: note " + i + " covers another"
        }
      }
      cards.push(card)
    }
    return ""
  }

  function tick() {
    if (step === 0) {
      if (!storage.loaded) return
      added = Samples.seed(storage, scene)
      step = 1
      return
    }
    // The notes measure themselves over a few passes of the event loop.
    if (++settle < 10) return
    if (step === 1) {
      // Only now, once the store's own saves have come back to it: reading one
      // of those clears an error.
      if (scene === "error") storage.storageError = "unsafe: notes.json is a symbolic link"
      if (scene === "write" && added.length > 0) board.focusNote(added[0].id, "write")
      if (scene === "style") board.view = "style"
      if (scene === "search") board.query = "the"
      if (scene === "edit") checked = editCheck()
      if (scene === "help") board.toggleHelp()
      if (scene === "prefix") { keyCheck.item.keyClick(Qt.Key_Down); keyCheck.item.prefix() }
      step = 2
      settle = 0
      return
    }
    if (scene === "keys" && !keyCheck.item.done) {
      keyCheck.item.advance()
      return
    }
    clock.stop()
    if (scene === "keys") console.log("PREVIEW_CHECK " + keyCheck.item.verdict())
    if (board.view === "notes" && overlap() !== "") console.log("PREVIEW_CHECK " + overlap())
    if (scene === "edit") console.log("PREVIEW_CHECK " + (checked || clickCheck()))
    shot.grabToImage(function(result) {
      result.saveToFile(preview.out)
      console.log("PREVIEW_SAVED " + preview.out + " " + shot.width + "x" + shot.height +
        " notes=" + storage.notes.count + " found=" + board.found + " columns=" + board.columns + " gridHeight=" + board.gridHeight)
      Qt.quit()
    }, Qt.size(shot.width * 2, shot.height * 2))
    step = 3
  }

  Store {
    id: storage
    settings: preview.cfg
  }

  readonly property int screenWidth: scene === "narrow" ? 720 : scene === "showcase" || scene === "welcome" ? 1200 : 1280
  // The keys scene is short, for the settings to have something to scroll.
  readonly property int screenHeight: scene === "style" ? 1100 : scene === "showcase" || scene === "welcome" ? 675 : scene === "keys" ? 640 : 800

  FloatingWindow {
    id: win
    visible: true
    implicitWidth: preview.screenWidth
    implicitHeight: preview.screenHeight

    // Sized here, not by the window: with no compositor the window keeps the
    // size it opened with.
    Rectangle {
      id: shot
      width: preview.screenWidth
      height: preview.screenHeight
      color: "#3a4a68"

      // Something like a desktop behind the board, so that what shows through
      // can be judged: hard-edged windows, and for the plugin's own picture a
      // plain wash of color. No blur here: that is the compositor's.
      Rectangle {
        visible: preview.scene === "showcase"
        anchors.fill: parent
        gradient: Gradient {
          orientation: Gradient.Horizontal
          GradientStop { position: 0; color: "#5b7fb8" }
          GradientStop { position: 1; color: "#b8738f" }
        }
      }
      Item {
        anchors.fill: parent
        visible: preview.scene !== "showcase"

        Rectangle { x: 40; y: 60; width: shot.width * 0.55; height: shot.height * 0.7; radius: 12; color: "#8fb3d9" }
        Rectangle { x: shot.width * 0.5; y: shot.height * 0.3; width: shot.width * 0.45; height: shot.height * 0.62; radius: 12; color: "#d98f7a" }
        Rectangle { x: 0; y: 0; width: shot.width; height: 26; color: "#11131a" }
      }

      Rectangle {
        anchors.fill: parent
        color: Qt.alpha(Commons.Color.popups.background, preview.cfg.backdrop)
      }

      BoardKeys {
        id: home
        anchors.fill: parent
        board: board
        onLeave: preview.closes++

        Board {
          id: board
          anchors.horizontalCenter: parent.horizontalCenter
          y: Math.round(Math.max(Style.space(48), parent.height * 0.08))
          width: Math.min(parent.width - 2 * Style.space(32), Style.space(1180))
          height: parent.height - y - Style.space(24)
          store: storage
          cfg: preview.cfg
          active: true
          onSettingChanged: function(key, value) { preview.change(key, value) }
          onKeysRequested: home.forceActiveFocus()
          onCloseRequested: preview.closes++
        }
      }

      Loader {
        id: keyCheck
        Component.onCompleted: {
          if (preview.pressing) setSource("KeyCheck.qml", { board: board, storage: storage, preview: preview })
        }
      }
    }
  }

  Timer {
    id: clock
    interval: 100
    running: true
    repeat: true
    onTriggered: preview.tick()
  }
}
