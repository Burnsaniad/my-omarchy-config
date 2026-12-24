import QtQuick
import "../lib/Keymap.mjs" as Keymap

// The prefix and the one key after it, as in a terminal multiplexer.
//
// The prefix is a window shortcut, so it works wherever the cursor is, in a
// note being written too. This item then takes the keyboard for one key, and
// gives it back to whatever had it before saying what was asked.
Item {
  id: root

  // As Qt writes it, such as "Ctrl+Space".
  property string sequence: "Ctrl+Space"
  property bool listening: false
  // Between the prefix and the key that follows it.
  property bool pending: false
  property Item returnTo: null

  signal command(string name, string color)
  // The keyboard has nowhere to go back to.
  signal homeless()
  // Something else took the keyboard while a key was awaited.
  signal abandoned()

  function start() {
    root.returnTo = root.Window.activeFocusItem
    // Set before the focus moves: a note must know it is not being left.
    root.pending = true
    root.forceActiveFocus()
  }

  function stop() {
    if (!root.pending) return
    var back = root.returnTo
    root.returnTo = null
    if (back && back.visible) back.forceActiveFocus()
    else root.homeless()
    root.pending = false
  }

  onListeningChanged: if (!listening) {
    root.pending = false
    root.returnTo = null
  }

  onActiveFocusChanged: {
    // stop() moves the focus too, after taking returnTo.
    if (activeFocus || !root.pending || !root.returnTo) return
    root.pending = false
    root.returnTo = null
    root.abandoned()
  }

  Shortcut {
    sequence: root.sequence
    enabled: root.listening
    context: Qt.WindowShortcut
    autoRepeat: false
    // The prefix twice is a change of mind.
    onActivated: root.pending ? root.stop() : root.start()
  }

  Keys.onPressed: function(event) {
    if (!root.pending) return
    event.accepted = true
    if (event.isAutoRepeat || Keymap.isModifier(event.key)) return
    var asked = Keymap.commandFor(event.key, event.text)
    root.stop()
    if (asked) root.command(asked.name, asked.color || "")
  }
}
