import QtQuick
import qs.Ui

// The board's keys without the prefix, while no text field has the keyboard.
// The panel wraps the board in this, and so does the development preview, so
// what is checked there is what runs.
PanelKeyCatcher {
  id: root

  property var board: null

  // Escape with nothing left to put away.
  signal leave()

  blocked: board ? board.keysClaimed === true : false
  onCloseRequested: {
    if (!board) root.leave()
    else if (board.helpOpen) board.helpOpen = false
    else if (board.view === "style") board.view = "notes"
    else if (board.query !== "") board.query = ""
    else root.leave()
  }
  onMoveRequested: function(dx, dy) { if (board) board.moveCursor(dx, dy) }
  onActivateRequested: if (board) board.activateCursor()
  onDeleteRequested: if (board) board.deleteCurrent()
  onTextKey: function(text, modifiers) {
    if (!board) return
    if (text === "?") board.toggleHelp()
    else if (text === "/") board.startSearch()
    if (!(modifiers & Qt.ControlModifier)) return
    // With Ctrl held the text is the control character of the letter.
    if (text === "\u000e") board.addNote()
    else if (text === "\u0005") board.toggleWrite()
    else if (text === "\u0006") board.startSearch()
  }
}
