import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "./components"
import "./lib/Glyphs.mjs" as Glyphs
import "./lib/Keymap.mjs" as Keymap
import "./lib/Notes.mjs" as Notes
import "./lib/Settings.mjs" as Settings

// What the panel shows over the dimmed desktop: a header with the search, the
// notes in columns under it, and the Style sheet in their place while it is
// open.
//
// The board holds what lasts for the session and is never written to the
// file: which note is being edited, where the keyboard cursor is, what is
// searched for, and what is open over a note. The notes themselves belong to
// the store, and every change to one goes there directly.
Item {
  id: board

  property var store: null
  // The style settings, normalized.
  property var cfg: ({})
  // The panel is up. A note asked for from the command line is brought up
  // when this turns true, never while the panel is closed.
  property bool active: false

  readonly property alias strings: strings
  readonly property color ink: Commons.Color.popups.text
  readonly property color inkDim: Qt.alpha(ink, 0.6)
  // What the header's fields and buttons sit on, over the dimmed desktop.
  readonly property color chip: Qt.alpha(ink, 0.08)
  // The font of the board and of notes with no font of their own.
  readonly property string sans: Settings.sansFamily(Qt.fontFamilies())

  // A setting was changed on the Style sheet.
  signal settingChanged(string key, var value)
  // Every setting back to its default.
  signal resetRequested()
  // The close button, or a click on the empty board.
  signal closeRequested()
  // The keyboard should go back to the panel, from a text field or a button.
  signal keysRequested()

  // ---- session state
  property string editingId: ""
  // "notes" or "style".
  property string view: "notes"
  // Where the keyboard cursor is, as an index into the notes; -1 for nowhere.
  property int cursorIndex: -1
  property alias query: searchInput.text
  // The cheatsheet is over the board.
  property bool helpOpen: false
  // The prefix was pressed and a key is awaited.
  readonly property alias prefixPending: prefixKeys.pending
  // Keys go to a text field of the panel rather than to the board.
  readonly property bool keysClaimed: editingId !== "" || searchInput.activeFocus
    || (sheet.item && sheet.item.typing === true)

  readonly property real gap: Style.space(16)
  readonly property real headerHeight: Style.space(40)
  // A note taller than this scrolls inside itself rather than filling the board.
  readonly property real maxCardHeight: Math.max(Style.space(220), flick.height * 0.72)

  // The notes, in columns of about this width; one more whenever they fit.
  readonly property int columns: Math.max(1, Math.min(4, Math.floor((width + gap) / (Style.space(260) + gap))))
  readonly property real columnWidth: Math.floor((width - gap * (columns - 1)) / columns)

  property real gridHeight: 0
  // How many notes the search leaves.
  property int found: 0
  property bool laying: false
  property bool again: false

  Component.onCompleted: {
    relayout()
    Qt.callLater(board.takeFocusRequest)
  }

  Connections {
    target: board.store
    ignoreUnknownSignals: true
    function onRevisionChanged() {
      board.queueLayout()
      Qt.callLater(board.checkEditing)
    }
    function onFocusRequestChanged() { board.takeFocusRequest() }
  }
  onActiveChanged: {
    if (active) Qt.callLater(board.takeFocusRequest)
    else board.reset()
  }
  onColumnsChanged: queueLayout()
  onColumnWidthChanged: queueLayout()
  onMaxCardHeightChanged: queueLayout()
  onQueryChanged: {
    cursorIndex = -1
    flick.contentY = 0
    queueLayout()
  }
  onViewChanged: flick.contentY = 0

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // A click on the empty board puts away what is open, and with nothing open
  // closes the board.
  function dismiss() {
    if (helpOpen) helpOpen = false
    else if (editingId !== "" || searchInput.activeFocus) focusKeys()
    else if (view === "style") view = "notes"
    else closeRequested()
  }

  MouseArea {
    anchors.fill: parent
    onClicked: board.dismiss()
  }

  // ------------------------------------------------------------------ header

  // A round button of the header.
  component Round: Rectangle {
    id: round
    property string glyph: ""
    property string hint: ""
    signal clicked()
    width: board.headerHeight
    height: width
    radius: width / 2
    color: Qt.alpha(board.ink, roundArea.containsMouse ? 0.16 : 0.08)

    Text {
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: round.glyph
      color: board.ink
      font.family: Style.font.family
      font.pixelSize: Style.space(16)
    }
    MouseArea {
      id: roundArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: round.clicked()
    }
    PanelToolTip {
      visible: roundArea.containsMouse && round.hint !== ""
      text: round.hint
    }
  }

  Item {
    id: header
    width: parent.width
    height: board.headerHeight
    // Stepped back while the cheatsheet is over the board.
    opacity: board.helpOpen ? 0.2 : 1

    Text {
      id: heading
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: strings.t(board.view === "style" ? "style.title" : "panel.title")
      color: board.ink
      font.family: board.sans
      font.pixelSize: Style.space(24)
      font.weight: Font.DemiBold
    }

    Text {
      id: countText
      // The notes there are, in the language's own figures.
      property int count: board.store ? board.store.notes.count : 0
      visible: board.view === "notes" && count > 0 && !message.failed && header.width > Style.space(640)
      anchors.left: heading.right
      anchors.leftMargin: Style.space(10)
      anchors.baseline: heading.baseline
      textFormat: Text.PlainText
      text: strings.tn("panel.count", count).arg(Commons.I18n.formatNumber(count))
      color: board.inkDim
      font.family: board.sans
      font.pixelSize: Style.space(13)
    }

    Rectangle {
      id: search
      readonly property real leftBound: heading.implicitWidth
        + (countText.visible ? Style.space(10) + countText.implicitWidth : 0)
        + Style.space(16)
      readonly property real rightBound: header.width - actionsRow.implicitWidth - Style.space(16)
      readonly property real availableGap: Math.max(Style.space(120), rightBound - leftBound)
      readonly property real symmetricRoom: 2 * Math.min(header.width / 2 - leftBound, rightBound - header.width / 2)
      readonly property real targetWidth: Math.min(Style.space(440), header.width * 0.42)
      readonly property bool centered: symmetricRoom >= Style.space(200)
      readonly property real rawOffset: (leftBound + rightBound) / 2 - header.width / 2

      visible: board.view === "notes" && !message.failed
      anchors.verticalCenter: parent.verticalCenter
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.horizontalCenterOffset: centered ? 0 : (Commons.I18n.rightToLeft ? -rawOffset : rawOffset)
      width: Math.max(Style.space(120), Math.min(targetWidth, centered ? symmetricRoom : availableGap))
      height: board.headerHeight
      radius: height / 2
      color: board.chip
      border.width: searchInput.activeFocus ? Math.max(1, Style.space(1)) : 0
      border.color: Qt.alpha(board.ink, 0.45)

      Text {
        id: magnifier
        anchors.left: parent.left
        anchors.leftMargin: Style.space(14)
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: Glyphs.SEARCH
        color: board.inkDim
        font.family: Style.font.family
        font.pixelSize: Style.space(15)
      }
      TextInput {
        id: searchInput
        anchors.left: magnifier.right
        anchors.leftMargin: Style.space(8)
        anchors.right: parent.right
        anchors.rightMargin: Style.space(36)
        anchors.verticalCenter: parent.verticalCenter
        clip: true
        color: board.ink
        selectionColor: Qt.alpha(board.ink, 0.3)
        selectedTextColor: board.ink
        font.family: board.sans
        font.pixelSize: Style.space(14)
        maximumLength: 200
        Keys.onEscapePressed: {
          if (text !== "") text = ""
          else board.focusKeys()
        }
        onAccepted: board.leaveSearch()
        Keys.onDownPressed: board.leaveSearch()
        // The panel's own keys are off while this field has them.
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_N && (event.modifiers & Qt.ControlModifier)) {
            board.addNote()
            event.accepted = true
          }
        }

        Text {
          visible: searchInput.text === ""
          textFormat: Text.PlainText
          text: strings.t("search.placeholder")
          color: board.inkDim
          font: searchInput.font
        }
      }
      MouseArea {
        anchors.fill: parent
        anchors.rightMargin: Style.space(36)
        cursorShape: Qt.IBeamCursor
        onPressed: function(mouse) {
          searchInput.forceActiveFocus()
          mouse.accepted = false
        }
      }
      ToolButton {
        visible: searchInput.text !== ""
        anchors.right: parent.right
        anchors.rightMargin: Style.space(7)
        anchors.verticalCenter: parent.verticalCenter
        ink: board.ink
        glyph: Glyphs.CLOSE
        hint: strings.t("search.clear")
        onClicked: searchInput.text = ""
      }
    }

    Row {
      id: actionsRow
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(8)

      // The one filled button: writing a note is what the board is for.
      Rectangle {
        visible: board.view === "notes" && !message.failed
        width: addLabel.implicitWidth + Style.space(32)
        height: board.headerHeight
        radius: height / 2
        color: addArea.containsMouse ? Qt.alpha(board.ink, 0.88) : board.ink

        Row {
          id: addLabel
          anchors.centerIn: parent
          spacing: Style.space(6)

          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: Glyphs.ADD
            color: Commons.Color.popups.background
            font.family: Style.font.family
            font.pixelSize: Style.space(15)
          }
          Text {
            visible: header.width > Style.space(560)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: strings.t("action.add")
            color: Commons.Color.popups.background
            font.family: board.sans
            font.pixelSize: Style.space(14)
            font.weight: Font.DemiBold
          }
        }
        MouseArea {
          id: addArea
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: board.addNote()
        }
      }

      Round {
        glyph: "?"
        hint: strings.t("action.help").arg(Keymap.label(board.cfg.prefix))
        onClicked: board.toggleHelp()
      }
      Round {
        glyph: board.view === "style" ? Glyphs.BACK : Glyphs.STYLE
        hint: strings.t(board.view === "style" ? "action.back" : "action.style")
        onClicked: {
          board.focusKeys()
          board.view = board.view === "style" ? "notes" : "style"
        }
      }
    }
  }

  // -------------------------------------------------------------------- list

  Flickable {
    id: flick
    anchors {
      top: header.bottom
      bottom: parent.bottom
      left: parent.left
      right: parent.right
      topMargin: Style.space(24)
      // Room at the sides for the shadows and the cursor's ring.
      leftMargin: -board.gap
      rightMargin: -board.gap
    }
    clip: true
    opacity: board.helpOpen ? 0.2 : 1
    contentWidth: width
    contentHeight: Math.max(height, (board.view === "style" ? sheetCard.height
      : (message.visible ? message.implicitHeight : board.gridHeight)) + board.gap)
    boundsBehavior: Flickable.StopAtBounds
    flickableDirection: Flickable.VerticalFlick

    WheelScroll {
      flickable: flick
      stepHeight: Style.space(48)
    }

    // The empty room between and under the notes is the board's, too. The
    // Flickable would keep these clicks from the one behind it.
    MouseArea {
      width: flick.contentWidth
      height: flick.contentHeight
      onClicked: board.dismiss()
    }

    // What stands in for the notes when there are none, when the search finds
    // none, or when they cannot be used.
    Column {
      id: message
      property bool failed: !!board.store && board.store.storageError !== ""
      readonly property bool none: repeater.count === 0
      visible: board.view === "notes" && (failed || none || board.found === 0)
      x: Math.round((flick.width - width) / 2)
      y: Math.round(flick.height * 0.22)
      width: Math.min(flick.width - 2 * board.gap, Style.space(420))
      spacing: Style.spacing.lg

      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        text: strings.t(message.failed ? "storage.title" : message.none ? "panel.empty.title" : "search.none")
        color: board.ink
        font.family: board.sans
        font.pixelSize: Style.space(18)
        font.weight: Font.DemiBold
      }
      Text {
        visible: message.failed || message.none
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        // The store's own words, as they are.
        text: message.failed ? board.store.storageError : strings.t("panel.empty.body")
        color: board.inkDim
        font.family: board.sans
        font.pixelSize: Style.space(14)
      }
    }

    // The notes, in columns: each goes under the shortest one there is room
    // in, a wide one under the shortest pair.
    Item {
      id: grid
      x: board.gap
      width: board.width
      height: board.gridHeight
      visible: board.view === "notes" && !message.failed

      Repeater {
        id: repeater
        model: board.store ? board.store.notes : null

        delegate: NoteCard {
          owner: board
          store: board.store
          cfg: board.cfg
          strings: board.strings
          current: board.cursorIndex === index
          onImplicitHeightChanged: board.queueLayout()
          onEditStarted: board.editBegan(noteId)
          onEditFinished: function(refocus) { board.editEnded(noteId, refocus) }
        }
      }
    }

    // The Style sheet, on a card of its own in the middle of the board.
    Rectangle {
      id: sheetCard
      visible: board.view === "style"
      anchors.horizontalCenter: parent.horizontalCenter
      width: Math.min(board.width, Style.space(760))
      height: sheet.height + 2 * Style.space(24)
      radius: Style.space(18)
      color: Commons.Color.popups.background
      border.width: Math.max(1, Style.space(1))
      border.color: Qt.alpha(board.ink, 0.12)

      MouseArea { anchors.fill: parent }

      Loader {
        id: sheet
        x: Style.space(24)
        y: Style.space(24)
        width: parent.width - 2 * x
        height: item ? item.implicitHeight : 0
        active: board.view === "style"
        sourceComponent: StyleSheet {
          store: board.store
          cfg: board.cfg
          strings: board.strings
          sans: board.sans
          onSettingChanged: function(key, value) { board.settingChanged(key, value) }
          onResetRequested: board.resetRequested()
          onKeysRequested: board.keysRequested()
        }
      }
    }
  }

  // The latest edits are not on disk yet.
  Rectangle {
    visible: !!board.store && board.store.saveError !== ""
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    width: warning.implicitWidth + Style.space(32)
    height: warning.implicitHeight + Style.space(16)
    radius: height / 2
    color: Commons.Color.popups.background

    Text {
      id: warning
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: strings.t("save.failed")
      color: Commons.Color.urgent
      font.family: board.sans
      font.pixelSize: Style.space(13)
    }
  }

  // -------------------------------------------------------------- key extras

  PrefixKeys {
    id: prefixKeys
    sequence: Keymap.sequence(board.cfg.prefix)
    listening: board.active
    onCommand: function(name, color) { board.run(name, color) }
    onHomeless: board.keysRequested()
    onAbandoned: Qt.callLater(board.leaveUnfocused)
    onPendingChanged: if (pending) notice.text = ""
  }

  KeyHint {
    visible: prefixKeys.pending || notice.text !== ""
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    z: 20
    strings: board.strings
    family: board.sans
    prefix: board.cfg.prefix || ""
    message: prefixKeys.pending ? "" : notice.text
    room: board.width
  }

  // Why a key did nothing, for a moment.
  Timer {
    id: notice
    property string text: ""
    interval: 2500
    onTriggered: text = ""
  }

  Loader {
    anchors.fill: parent
    z: 10
    active: board.helpOpen
    sourceComponent: KeyHelp {
      strings: board.strings
      family: board.sans
      prefix: board.cfg.prefix || ""
      onCloseRequested: board.helpOpen = false
    }
  }

  // ----------------------------------------------------------------- layout

  // The column a note of `span` columns fits best in: the one whose lowest
  // note is highest.
  function lowest(bottom, span) {
    var best = 0
    var bestRoom = Infinity
    for (var c = 0; c + span <= bottom.length; c++) {
      var room = Math.max(bottom[c], bottom[c + span - 1])
      if (room < bestRoom) {
        best = c
        bestRoom = room
      }
    }
    return best
  }

  // One pass over the board for any number of changes made together. Every
  // note asks for one as it measures itself, and a pass for each would take
  // time that grows with the square of the number of notes.
  function queueLayout() {
    Qt.callLater(board.relayout)
  }

  // Places every note the search finds and sizes the grid. A note may measure
  // itself only once it has its width, which asks for another pass.
  function relayout() {
    if (board.laying) {
      board.again = true
      return
    }
    board.laying = true
    var count = repeater.count
    var width = board.columnWidth
    var gap = board.gap
    var bottom = []
    var found = 0
    for (var c = 0; c < board.columns; c++) bottom.push(0)
    for (var i = 0; i < count; i++) {
      var card = repeater.itemAt(i)
      if (!card || !card.matches) continue
      found++
      var span = card.size === "wide" && board.columns > 1 ? 2 : 1
      var at = lowest(bottom, span)
      card.width = span === 2 ? width * 2 + gap : width
      card.maxHeight = board.maxCardHeight
      card.x = at * (width + gap)
      var top = Math.max(bottom[at], bottom[at + span - 1])
      card.y = top
      card.targetY = top
      card.height = Math.min(card.implicitHeight, card.maxHeight)
      // From where the note is going, not card.y: that is where it is now, on
      // its way there.
      var edge = top + card.height + gap
      for (var s = 0; s < span; s++) bottom[at + s] = edge
    }
    var tallest = 0
    for (var t = 0; t < bottom.length; t++) tallest = Math.max(tallest, bottom[t])
    board.gridHeight = Math.max(0, tallest - gap)
    board.found = found
    board.laying = false
    if (board.again) {
      board.again = false
      Qt.callLater(board.relayout)
    }
  }

  function scrollTo(index) {
    var card = repeater.itemAt(index)
    if (!card) return
    var top = card.targetY
    var bottom = top + card.height
    var lowest = Math.max(0, flick.contentHeight - flick.height)
    if (top < flick.contentY + board.gap) flick.contentY = Math.max(0, top - board.gap)
    else if (bottom > flick.contentY + flick.height - board.gap) {
      flick.contentY = Math.min(lowest, bottom - flick.height + board.gap)
    }
  }

  // ---------------------------------------------------------------- session

  function editBegan(id) {
    collapse(id)
    for (var i = 0; i < repeater.count; i++) {
      var card = repeater.itemAt(i)
      if (card && card.noteId !== id && card.editing) card.finish(false)
    }
    editingId = id
    cursorIndex = store.indexOf(id)
  }

  function editEnded(id, refocus) {
    if (editingId === id) editingId = ""
    if (refocus) Qt.callLater(function() { board.keysRequested() })
  }

  // Closes what is open over every note but the one named.
  function collapse(except) {
    for (var i = 0; i < repeater.count; i++) {
      var card = repeater.itemAt(i)
      if (card && card.noteId !== except) card.collapse()
    }
  }

  // The card showing the note with this id, or null.
  function cardFor(id) {
    var at = store ? store.indexOf(id) : -1
    return at < 0 ? null : repeater.itemAt(at)
  }

  // Takes the keyboard back to the board: an edit elsewhere is over.
  function focusKeys() {
    searchInput.focus = false
    for (var i = 0; i < repeater.count; i++) {
      var card = repeater.itemAt(i)
      if (card && card.editing) card.finish(false)
    }
    board.keysRequested()
  }

  function addNote() {
    if (!store) return
    // A new note must not be one the search hides.
    searchInput.text = ""
    view = "notes"
    helpOpen = false
    store.addNote({ body: "", color: cfg.defaultColor, pin: false, size: "narrow", focus: true })
  }

  function removeNote(id) {
    if (editingId === id) editingId = ""
    store.removeNote(id)
    if (cursorIndex >= repeater.count) cursorIndex = repeater.count - 1
  }

  // A note being edited can go from under the editor: removed from the
  // command line, or reloaded because the file changed outside. Keys must not
  // stay claimed by an editor that is no more.
  function checkEditing() {
    if (editingId === "") return
    var card = store ? repeater.itemAt(store.indexOf(editingId)) : null
    if (card && card.editing) return
    editingId = ""
    keysRequested()
  }

  // The panel closed: nothing stays open or half done for the next time.
  function reset() {
    helpOpen = false
    notice.text = ""
    for (var i = 0; i < repeater.count; i++) {
      var card = repeater.itemAt(i)
      if (!card) continue
      card.finish(false)
      card.collapse()
    }
    view = "notes"
    searchInput.text = ""
    searchInput.focus = false
    cursorIndex = -1
    flick.contentY = 0
  }

  // Brings a note up: the keyboard cursor on it, in view, and in write mode
  // with the cursor waiting in it.
  function focusNote(id, mode) {
    var at = store.indexOf(id)
    if (at < 0) return
    helpOpen = false
    if (view !== "notes") view = "notes"
    if (!Notes.matches(store.get(id).body, query)) searchInput.text = ""
    cursorIndex = at
    relayout()
    // The new note has its width, and with it its height, only after this pass.
    Qt.callLater(function() {
      board.relayout()
      board.scrollTo(at)
      if (mode === "write") {
        var card = repeater.itemAt(at)
        if (card) card.begin(-1)
      }
    })
  }

  // The note the store was asked for, if the ask is new and the panel is up.
  property int handledRequest: -1

  function takeFocusRequest() {
    if (!active || !store || store.focusRequest === handledRequest || !store.pendingFocus) return
    handledRequest = store.focusRequest
    var wanted = store.pendingFocus
    // Taken: a board on another monitor, opened later, must not act on it.
    store.pendingFocus = null
    focusNote(wanted.id, wanted.mode)
  }

  // --------------------------------------------------------------- keyboard

  function startSearch() {
    helpOpen = false
    if (view !== "notes") view = "notes"
    searchInput.forceActiveFocus()
    searchInput.selectAll()
  }

  // From the search box to the first note it found.
  function leaveSearch() {
    searchInput.focus = false
    var shown = shownNotes()
    cursorIndex = shown.length > 0 ? shown[0] : -1
    keysRequested()
  }

  // The notes on the board, as indexes into the model.
  function shownNotes() {
    var out = []
    for (var i = 0; i < repeater.count; i++) {
      var card = repeater.itemAt(i)
      if (card && card.matches) out.push(i)
    }
    return out
  }

  function moveCursor(dx, dy) {
    var shown = shownNotes()
    if (helpOpen || view !== "notes" || shown.length === 0) return
    collapse()
    var at = shown.indexOf(cursorIndex)
    if (at < 0) at = dx < 0 || dy < 0 ? shown.length - 1 : 0
    else at = Math.max(0, Math.min(shown.length - 1, at + dx + dy * columns))
    cursorIndex = shown[at]
    scrollTo(cursorIndex)
  }

  function activateCursor() {
    if (helpOpen || view !== "notes" || cursorIndex < 0) return
    var card = repeater.itemAt(cursorIndex)
    if (card) card.begin(-1)
  }

  function deleteCurrent() {
    if (helpOpen || view !== "notes" || cursorIndex < 0) return
    var card = repeater.itemAt(cursorIndex)
    if (card) card.arm()
  }

  // Write or preview, for the note in hand: the one being edited, or the one
  // the keyboard cursor is on.
  function toggleWrite() {
    if (helpOpen || view !== "notes") return
    var id = editingId
    if (id === "" && cursorIndex >= 0) {
      var cursor = repeater.itemAt(cursorIndex)
      id = cursor ? cursor.noteId : ""
    }
    if (id === "") return
    var card = repeater.itemAt(store.indexOf(id))
    if (!card) return
    if (card.editing) {
      card.source = false
      card.finish(true)
    } else {
      card.source = false
      card.begin(-1)
    }
  }

  function toggleHelp() {
    if (!helpOpen) focusKeys()
    helpOpen = !helpOpen
  }

  function toggleSettings() {
    focusKeys()
    view = view === "style" ? "notes" : "style"
  }

  // Notes whose editor lost the keyboard while a key was awaited.
  function leaveUnfocused() {
    for (var i = 0; i < repeater.count; i++) {
      var card = repeater.itemAt(i)
      if (card && card.editing && !card.editor.activeFocus) card.finish(false)
    }
  }

  // The note a key acts on: the one being written, or the one the keyboard
  // cursor is on. Null, with a word about it, when there is none in view.
  function noteInHand() {
    if (view !== "notes") return null
    var at = editingId !== "" ? store.indexOf(editingId) : cursorIndex
    var card = at >= 0 ? repeater.itemAt(at) : null
    if (card && card.matches) return card
    notice.text = strings.t("keys.noNote")
    notice.restart()
    return null
  }

  // The cursor stays with a note that a change moved to another place.
  function follow(id) {
    cursorIndex = store.indexOf(id)
    relayout()
    Qt.callLater(function() { board.scrollTo(board.store.indexOf(id)) })
  }

  // What a key after the prefix asked for.
  function run(name, color) {
    if (name === "help") {
      toggleHelp()
      return
    }
    helpOpen = false
    if (name === "close") closeRequested()
    else if (name === "new") addNote()
    else if (name === "search") startSearch()
    else if (name === "settings") toggleSettings()
    else runOnNote(name, color)
  }

  function runOnNote(name, color) {
    var card = noteInHand()
    if (!card) return
    var id = card.noteId
    if (name === "edit") {
      cursorIndex = card.index
      toggleWrite()
    } else if (name === "pin") {
      store.setPinned(id, !card.pinned)
      follow(id)
    } else if (name === "wide") {
      store.setSize(id, card.wide ? "narrow" : "wide")
      follow(id)
    } else if (name === "color") {
      store.setColor(id, color)
    } else if (name === "source") {
      if (!cfg.markdown) return
      if (card.editing) {
        card.source = false
        card.finish(true)
      } else {
        card.toggleSource()
      }
    } else if (name === "delete") {
      // Asking first, with the keyboard back on the board, where a second x
      // answers.
      cursorIndex = card.index
      card.finish(true)
      card.arm()
    }
  }
}
