import QtQuick
import QtQuick.Effects
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "./components"
import "./lib/Blocks.mjs" as Blocks
import "./lib/Editing.mjs" as Editing
import "./lib/Glyphs.mjs" as Glyphs
import "./lib/Markdown.mjs" as Markdown
import "./lib/Notes.mjs" as Notes
import "./lib/Palette.mjs" as Palette

// One sticky note on the board: a sheet of color, the note itself, and a row
// of tools along its foot that shows when the note is looked at.
//
// A note is shown rendered. A click on its text brings its source up in the
// same place, and it renders again when the edit is done: the cursor left it,
// Escape was pressed, or the done button. Every keystroke goes to the store at
// once, so there is no save step and nothing to lose by closing the board.
// A checkbox is ticked where it is, without opening the source.
//
// Whether a note is being edited, and whether it keeps showing its source
// instead of the rendered note, lasts for the session only: the file holds
// what a note says, not how it was last looked at.
Item {
  id: card

  // Set by the board for every note.
  // The board the note is on.
  required property var owner
  required property var store
  // The style settings, normalized.
  required property var cfg
  required property var strings
  required property int index
  required property string noteId
  required property string body
  required property string color
  required property bool pinned
  required property string size

  // The board's search finds this note; one it does not is put away.
  readonly property bool matches: Notes.matches(body, owner ? owner.query : "")
  visible: matches

  // The board's keyboard cursor is on this note.
  property bool current: false
  // The tallest a note may grow before the rest of it scrolls inside.
  property real maxHeight: 0

  // Session state, never written to the file.
  property bool editing: false
  property bool source: false
  // Delete was pressed once; the next press on the check throws the note away.
  property bool armed: false
  property bool picking: false
  property bool hovered: false
  // Where the board last put the note, which y is on its way to.
  property real targetY: 0
  // Positions are not animated until the note has been placed once.
  property bool placed: false

  // The text field of the note, for the development preview's checks.
  readonly property alias editor: editor
  // The rendered note, null while the note shows its source.
  readonly property Item rendered: !plain ? view.item : null

  signal editStarted()
  // With refocus true the keyboard should go back to the board.
  signal editFinished(bool refocus)

  readonly property bool wide: size === "wide"
  // Shown as the text it was typed as: Markdown is off, the note keeps its
  // source, or it is being edited.
  readonly property bool plain: !cfg.markdown || source || editing
  readonly property var colors: Palette.colorsForNote(cfg, card.color)
  readonly property color paperColor: colors.paper
  readonly property color inkColor: colors.ink
  readonly property real shade: cfg.shadow / 0.6
  readonly property real radius: cfg.cornerRadius >= 0 ? Math.round(Style.space(cfg.cornerRadius)) : Style.cornerRadius
  readonly property string family: cfg.fontFamily !== "" ? cfg.fontFamily : (owner ? owner.sans : "sans-serif")
  readonly property int textSize: Math.round(Style.space(cfg.fontSize > 0 ? cfg.fontSize : 14))

  readonly property real room: Style.space(16)
  readonly property real footerHeight: Style.space(26)
  readonly property real footerGap: Style.space(8)
  // The tools show while the note is looked at.
  readonly property bool toolsShown: hovered || current || editing || armed || picking
  // The buttons are built the first time they are wanted, not for every note
  // on the board: with their tooltips they would be most of what a note costs.
  property bool tooled: false
  onToolsShownChanged: if (toolsShown) tooled = true

  // Text is never wrapped narrower than this, as it would be before the board
  // has given the note its width: a long note wrapped a character to a line
  // takes many seconds, with the whole shell waiting.
  readonly property real textWidth: Math.max(Style.space(160), width - 2 * room)

  // The note as tall as its text, uncapped: the board caps the height.
  implicitHeight: Math.max(Style.space(120), room + page.implicitHeight + footerGap * 2 + footerHeight)

  // A note with its color picker open is drawn over the others.
  z: picking ? 1 : 0

  Component.onCompleted: Qt.callLater(function() { card.placed = true })

  Behavior on x {
    enabled: card.placed
    NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
  }
  Behavior on y {
    enabled: card.placed
    NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
  }
  // The width is not animated: the text would be wrapped again on every frame.

  HoverHandler {
    id: hover
    onHoveredChanged: card.hovered = hover.hovered
  }

  // The text changed from outside while being edited here, as by the command
  // line: the editor takes it, or the next keystroke would undo the change.
  onBodyChanged: {
    if (!card.editing || editor.text === card.body) return
    var at = editor.cursorPosition
    editor.text = card.body
    editor.cursorPosition = Math.min(at, editor.length)
  }

  // ------------------------------------------------------------------ editing

  // Brings the source up for editing, the cursor at `position`, or at the end
  // when position is -1 (a click on a rendered note has no place in its
  // source to land on).
  function begin(position) {
    if (card.editing) return
    card.armed = false
    card.picking = false
    card.editStarted()
    // The editor of a rendered note is empty. It takes the text before the
    // note is marked as edited, so that taking it is not read as typing.
    editor.text = card.body
    card.editing = true
    // The editor only takes the focus once it is editable, which it is from
    // the next pass of the event loop.
    Qt.callLater(function() {
      if (!card.editing) return
      editor.forceActiveFocus()
      editor.cursorPosition = position >= 0 && position <= editor.length ? position : editor.length
    })
  }

  // Ends the edit. The text is in the store already. With `refocus` the
  // keyboard goes back to the board, as it does after Escape: the next
  // Escape then closes the panel. A click elsewhere leaves the focus where
  // the click put it.
  function finish(refocus) {
    if (!card.editing) return
    card.editing = false
    card.editFinished(refocus === true)
  }

  // Between the rendered note and its source. A note that keeps its source
  // is one to type in again and again, a list or some code: it shows the
  // text as typed until this is pressed again.
  function toggleSource() {
    card.source = !card.source
  }

  // Deletes on the second press: the first only arms, and the note says so.
  function arm() {
    if (card.armed) {
      card.armed = false
      card.owner.removeNote(card.noteId)
      return
    }
    card.owner.collapse(card.noteId)
    card.picking = false
    card.armed = true
    armTimer.restart()
  }

  function togglePicker() {
    if (card.picking) {
      card.picking = false
      return
    }
    card.owner.collapse(card.noteId)
    card.armed = false
    card.picking = true
  }

  // Closes what is open over the note: another note is being acted on.
  function collapse() {
    card.armed = false
    card.picking = false
  }

  function follow(link) {
    // A rendered note has no link that is not a web address, but the
    // decision is made here too, where the opening happens.
    if (Markdown.isWebLink(link)) Qt.openUrlExternally(link)
  }

  Timer {
    id: armTimer
    interval: 4000
    onTriggered: card.armed = false
  }

  // A click at a point of `item`, as the development preview makes one.
  function click(item, x, y) {
    var point = opener.mapFromItem(item, x, y)
    opener.pressedAt(point.x, point.y)
  }

  // Makes one of the formatting buttons' changes, as an edit to undo.
  function format(kind) {
    if (!card.editing) return
    var from = editor.selectionStart
    var to = editor.selectionEnd
    var change = kind === "bold" ? Editing.toggleWrap(editor.text, from, to, "**")
      : kind === "italic" ? Editing.toggleWrap(editor.text, from, to, "*")
        : kind === "code" ? Editing.toggleWrap(editor.text, from, to, "`")
          : Editing.togglePrefix(editor.text, from, to, kind === "checklist" ? "- [ ] " : "- ")
    editor.remove(change.from, change.to)
    editor.insert(change.from, change.insert)
    editor.select(change.start, change.end)
  }

  // ------------------------------------------------------------------- sheet

  RectangularShadow {
    anchors.fill: sheet
    visible: card.shade > 0
    radius: card.radius
    offset.y: Style.space(6)
    blur: Style.space(22)
    spread: -Style.space(2)
    color: Qt.rgba(0, 0, 0, 0.75 * card.shade)
  }

  Rectangle {
    id: sheet
    anchors.fill: parent
    radius: card.radius
    color: card.paperColor
    // A hairline a shade off the paper keeps a pale note apart from a pale
    // board; the keyboard cursor's ring is the theme's accent.
    border.width: card.current ? Math.max(2, Style.space(2)) : Math.max(1, Style.space(1))
    border.color: card.current ? Commons.Color.accent : Qt.darker(card.paperColor, 1.07)

    // Clicks on the sheet, outside the text, take the keyboard back from a
    // note being edited elsewhere and end that edit.
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton
      onClicked: if (!card.editing) card.owner.focusKeys()
    }
  }

  // -------------------------------------------------------------------- text

  // A note taller than the board allows scrolls inside itself. Dragging
  // never scrolls it, a drag being a selection or a click: the wheel and the
  // cursor do.
  Flickable {
    id: scroller
    x: card.room
    y: card.room
    width: parent.width - 2 * card.room
    height: Math.max(0, parent.height - y - card.footerHeight - card.footerGap * 2)
    clip: true
    contentWidth: width
    contentHeight: Math.max(page.implicitHeight, height)
    flickableDirection: Flickable.VerticalFlick
    interactive: false
    boundsBehavior: Flickable.StopAtBounds

    Item {
      id: page
      width: scroller.width
      // Until the rendered note is built, the source gives the height.
      implicitHeight: card.plain || !view.item ? editor.implicitHeight : view.item.implicitHeight

      // The source, and the editor. Shown whenever the note is not rendered.
      TextEdit {
        id: editor
        width: card.textWidth
        visible: card.plain
        textFormat: TextEdit.PlainText
        readOnly: !card.editing
        activeFocusOnPress: card.editing
        color: card.inkColor
        selectionColor: Qt.rgba(card.inkColor.r, card.inkColor.g, card.inkColor.b, 0.3)
        selectedTextColor: card.inkColor
        persistentSelection: false
        font.family: card.family
        font.pixelSize: card.textSize
        wrapMode: TextEdit.Wrap
        // While the note is not being edited the text is the store's. Once
        // it is, the text is what is typed: the store follows along. Under a
        // rendered note there is no text, which would only be laid out unseen.
        Binding on text {
          when: !card.editing
          value: card.plain ? card.body : ""
          restoreMode: Binding.RestoreNone
        }
        onTextChanged: if (card.editing) card.store.setBody(card.noteId, editor.text)
        // The cursor left the note: the edit is over, wherever the cursor went.
        // The board borrowing the keyboard for the key after its prefix is not
        // leaving.
        onActiveFocusChanged: if (!activeFocus && card.editing && !card.owner.prefixPending) card.finish(false)
        Keys.onEscapePressed: function(event) {
          card.finish(true)
          event.accepted = true
        }
        // The panel's own shortcuts, taken before the editor reads them as
        // cursor movement.
        Keys.onPressed: function(event) {
          if (!(event.modifiers & Qt.ControlModifier)) return
          if (event.key === Qt.Key_B) {
            card.format("bold")
            event.accepted = true
          } else if (event.key === Qt.Key_I) {
            card.format("italic")
            event.accepted = true
          } else if (event.key === Qt.Key_E) {
            card.finish(true)
            event.accepted = true
          } else if (event.key === Qt.Key_N) {
            card.owner.addNote()
            event.accepted = true
          }
        }
        onCursorRectangleChanged: {
          if (!card.editing) return
          var caret = editor.cursorRectangle
          var lowest = Math.max(0, scroller.contentHeight - scroller.height)
          if (caret.bottom > scroller.contentY + scroller.height - Style.space(4)) {
            scroller.contentY = Math.min(lowest, caret.bottom - scroller.height + Style.space(4))
          } else if (caret.top < scroller.contentY + Style.space(4)) {
            scroller.contentY = Math.max(0, caret.top - Style.space(4))
          }
        }
      }

      // The rendered note, built only while it is shown.
      Loader {
        id: view
        visible: !card.plain
        active: card.visible && !card.plain
        width: card.textWidth
        sourceComponent: MarkdownView {
          source: card.body
          fontFamily: card.family
          fontSize: card.textSize
          ink: card.inkColor
          paper: card.paperColor
        }
      }

      // What an empty note says until it is written in.
      Text {
        visible: card.body === "" && !card.editing
        textFormat: Text.PlainText
        text: card.strings.t("note.placeholder")
        color: Qt.alpha(card.inkColor, 0.45)
        font.family: card.family
        font.pixelSize: card.textSize
      }
    }

    // Over the text while the note is not being edited: a click there ticks a
    // box or follows a link if it fell on one, and begins the edit if not.
    MouseArea {
      id: opener
      anchors.fill: parent
      enabled: !card.editing
      acceptedButtons: Qt.LeftButton
      hoverEnabled: true
      property bool pointing: false
      onPositionChanged: function(mouse) {
        opener.pointing = opener.taskUnder(mouse.x, mouse.y) >= 0 || opener.linkUnder(mouse.x, mouse.y) !== ""
      }
      onExited: pointing = false
      cursorShape: pointing ? Qt.PointingHandCursor : Qt.IBeamCursor
      onClicked: function(mouse) { opener.pressedAt(mouse.x, mouse.y) }
      function pressedAt(x, y) {
        var line = opener.taskUnder(x, y)
        if (line >= 0) {
          card.store.setBody(card.noteId, Blocks.toggleTask(card.body, line))
          return
        }
        var link = opener.linkUnder(x, y)
        if (link !== "") {
          card.follow(link)
          return
        }
        // A click on the source puts the cursor where it fell.
        var point = editor.mapFromItem(opener, x, y)
        card.begin(card.plain ? editor.positionAt(point.x, point.y) : -1)
      }
      function linkUnder(x, y) {
        if (card.plain || !view.item) return ""
        var point = view.item.mapFromItem(opener, x, y)
        return view.item.linkAt(point.x, point.y)
      }
      function taskUnder(x, y) {
        if (card.plain || !view.item) return -1
        var point = view.item.mapFromItem(opener, x, y)
        return view.item.taskAt(point.x, point.y)
      }
    }

    // The wheel scrolls a note that is taller than its room, and is handed
    // on to the board once the note is at its end.
    WheelHandler {
      acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
      target: null
      onWheel: function(event) {
        var delta = event.pixelDelta.y * Style.touchpadScrollFactor
          || event.angleDelta.y / 120 * Style.spacing.popupRowHeight * 3
        var lowest = Math.max(0, scroller.contentHeight - scroller.height)
        var next = Math.max(0, Math.min(lowest, scroller.contentY - delta))
        if (delta !== 0 && next !== scroller.contentY) {
          scroller.contentY = next
          event.accepted = true
        } else {
          event.accepted = false
        }
      }
    }
  }

  // There is more of the note below: it fades out into the sheet.
  Rectangle {
    x: card.room
    y: scroller.y + scroller.height - height
    width: scroller.width
    height: Style.space(24)
    visible: scroller.contentY < scroller.contentHeight - scroller.height - 1
    gradient: Gradient {
      GradientStop { position: 0; color: Qt.alpha(card.paperColor, 0) }
      GradientStop { position: 1; color: card.paperColor }
    }
  }

  // ------------------------------------------------------------------- tools

  component Tool: ToolButton {
    ink: card.inkColor
    opacity: card.toolsShown ? 1 : 0
    enabled: opacity > 0
    Behavior on opacity {
      NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
    }
  }

  Item {
    id: footer
    x: card.room - Style.space(6)
    y: parent.height - height - card.footerGap
    width: parent.width - 2 * x
    height: card.footerHeight

    // The pin of a pinned note, until its buttons are there to show it.
    Text {
      visible: card.pinned && !card.tooled
      width: Style.space(26)
      height: parent.height
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.PlainText
      text: Glyphs.PIN
      color: Qt.alpha(card.inkColor, 0.72)
      font.family: Style.font.family
      font.pixelSize: Style.space(14)
    }

    Loader {
      anchors.fill: parent
      active: card.tooled || card.toolsShown
      sourceComponent: tools
    }
  }

  Component {
    id: tools

    Item {
          // A click between the buttons is not a click on the sheet: it must not
          // end the edit the buttons belong to.
          MouseArea { anchors.fill: parent }

          Row {
            visible: !card.armed
            anchors.left: parent.left
            spacing: Style.space(1)

            Tool {
              // The pin of a pinned note stays, to say that it is.
              opacity: card.toolsShown || card.pinned ? 1 : 0
              visible: !card.editing
              glyph: card.pinned ? Glyphs.PIN : Glyphs.PIN_OUTLINE
              hint: card.strings.t(card.pinned ? "note.unpin" : "note.pin")
              onClicked: card.store.setPinned(card.noteId, !card.pinned)
            }
            Tool {
              active: card.picking
              glyph: Glyphs.PALETTE
              hint: card.strings.t("note.color")
              onClicked: card.togglePicker()
            }
            Tool {
              // A note is only wider than the others where there are others beside it.
              visible: !card.editing && card.owner.columns > 1
              glyph: card.wide ? Glyphs.NARROW : Glyphs.WIDEN
              hint: card.strings.t(card.wide ? "note.makeNarrow" : "note.makeWide")
              onClicked: card.store.setSize(card.noteId, card.wide ? "narrow" : "wide")
            }
            Tool {
              visible: !card.editing && card.cfg.markdown
              glyph: card.source ? Glyphs.VIEW : Glyphs.SOURCE
              hint: card.strings.t(card.source ? "note.render" : "note.showSource")
              onClicked: card.toggleSource()
            }
            Tool {
              visible: card.editing
              glyph: Glyphs.BOLD
              hint: card.strings.t("note.bold")
              onClicked: card.format("bold")
            }
            Tool {
              visible: card.editing
              glyph: Glyphs.ITALIC
              hint: card.strings.t("note.italic")
              onClicked: card.format("italic")
            }
            Tool {
              visible: card.editing
              glyph: Glyphs.CHECKLIST
              hint: card.strings.t("note.checklist")
              onClicked: card.format("checklist")
            }
            Tool {
              visible: card.editing
              glyph: Glyphs.LIST
              hint: card.strings.t("note.list")
              onClicked: card.format("list")
            }
            Tool {
              visible: card.editing
              glyph: Glyphs.CODE
              hint: card.strings.t("note.code")
              onClicked: card.format("code")
            }
          }

          Row {
            visible: !card.armed
            anchors.right: parent.right
            spacing: Style.space(1)

            Tool {
              visible: card.editing
              glyph: Glyphs.CHECK
              hint: card.strings.t("note.done")
              onClicked: card.finish(true)
            }
            Tool {
              glyph: Glyphs.DELETE
              hoverInk: Commons.Color.urgent
              hint: card.strings.t("note.delete")
              onClicked: card.arm()
            }
          }

          // In place of the tools while a delete waits to be confirmed.
          Text {
            visible: card.armed
            x: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - answers.width - 2 * x
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: card.strings.t("note.deleteQuestion")
            color: card.inkColor
            font.family: card.family
            font.pixelSize: Math.round(card.textSize * 0.9)
            font.bold: true
          }
          Row {
            id: answers
            visible: card.armed
            anchors.right: parent.right
            spacing: Style.space(1)

            Tool {
              glyph: Glyphs.CHECK
              hoverInk: Commons.Color.urgent
              hint: card.strings.t("note.deleteConfirm")
              onClicked: card.arm()
            }
            Tool {
              glyph: Glyphs.CLOSE
              hint: card.strings.t("note.keep")
              onClicked: card.armed = false
            }
          }
    }
  }

  // The colors a note can take, opened over the tools. It is part of the note
  // rather than a popup, so it takes the focus from nothing: a note can be
  // recolored in the middle of being written.
  Loader {
    active: card.picking
    z: 5
    x: footer.x
    y: footer.y - height - Style.space(6)
    sourceComponent: colorPicker
  }

  Component {
    id: colorPicker

      Rectangle {
        id: picker
        width: swatches.implicitWidth + 2 * Style.space(10)
        height: swatches.implicitHeight + 2 * Style.space(10)
        radius: Style.space(12)
        color: Commons.Color.popups.background
        border.color: Qt.alpha(Commons.Color.popups.text, 0.15)
        border.width: Math.max(1, Style.space(1))

        MouseArea { anchors.fill: parent }

        Grid {
          id: swatches
          x: Style.space(10)
          y: Style.space(10)
          columns: 4
          spacing: Style.space(8)

          Repeater {
            model: Palette.SLOTS

            Rectangle {
              id: swatch
              required property string modelData

              readonly property var pair: Palette.swatch(card.cfg, swatch.modelData)
              readonly property bool chosen: swatch.modelData === card.color
              width: Style.space(22)
              height: width
              radius: width / 2
              color: swatch.pair.paper
              border.width: Math.max(1, Style.space(1))
              border.color: Qt.alpha(Commons.Color.popups.text, swatch.chosen ? 0.9 : 0.15)

              Text {
                visible: swatch.chosen
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: Glyphs.CHECK
                color: swatch.pair.ink
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  card.store.setColor(card.noteId, swatch.modelData)
                  card.picking = false
                }
              }
              HoverHandler { id: swatchHover }
              Loader {
                anchors.fill: parent
                active: swatchHover.hovered
                sourceComponent: Item {
                  PanelToolTip {
                    visible: true
                    text: card.strings.t("color." + swatch.modelData)
                  }
                }
              }
            }
          }
        }
      }
  }
}
