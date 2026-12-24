import QtQuick
import qs.Commons
import qs.Ui

// One ranked section of the panel: its title, the way back from a manual choice,
// and the rows, which are placed by rank so that reordering slides them.
Column {
  id: devices

  required property var view
  required property string key
  property var direction: null
  readonly property var rows: direction ? direction.rows : []
  readonly property var strings: view.strings
  readonly property real listY: list.y
  readonly property real step: rowHeight + Style.spacing.xs
  readonly property real rowHeight: Math.ceil(nameMetrics.height + statusMetrics.height) + Style.spacing.xxs + Style.spacing.xl

  // Rows are made per device, not per rank, so that a row lives on while it
  // moves. They wait for a drag or an edit to end before they are remade.
  property var ids: []
  onRowsChanged: syncIds()
  Component.onCompleted: syncIds()
  function syncIds() {
    if (dragId !== "" || editing) return
    var next = rows.map(function(r) { return r.id }).sort()
    if (next.join("\n") !== ids.join("\n")) ids = next
  }

  function use(row) { if (row.connected && !(row.inUse && !row.manual)) direction.choose(row.id) }

  // ---- Renaming ----
  property string editId: ""
  readonly property bool editing: editId !== ""
  function edit(row) { editId = row.id }
  function stopEditing() {
    if (!editing) return
    editId = ""
    syncIds()
    if (view.opened) view.forceActiveFocus()
  }

  // ---- Dragging ----
  property string dragId: ""
  property real dragY: 0
  readonly property int dragFrom: rows.findIndex(function(r) { return r.id === dragId })
  readonly property int dragTo: Math.max(0, Math.min(rows.length - 1, Math.round(dragY / step)))

  // Where a row goes: its own place, or one aside for the row held over it.
  function slot(index) {
    if (dragFrom < 0 || index === dragFrom) return index
    if (index > dragFrom && index <= dragTo) return index - 1
    if (index < dragFrom && index >= dragTo) return index + 1
    return index
  }
  function drag(id, y) {
    dragId = id
    dragY = Math.max(0, Math.min((rows.length - 1) * step, y))
  }
  function endDrag(drop) {
    var id = dragId, from = dragFrom, to = dragTo
    dragId = ""
    if (drop && id !== "" && to !== from) direction.move(id, to)
    syncIds()
  }

  // Held at the edge of a long list, the row takes the list along.
  Timer {
    interval: 16
    repeat: true
    running: devices.dragId !== ""
    onTriggered: {
      var moved = devices.view.reveal(devices, devices.dragY, devices.rowHeight, Style.space(6))
      if (moved !== 0) devices.drag(devices.dragId, devices.dragY + moved)
    }
  }

  spacing: Style.spacing.md

  FontMetrics { id: nameMetrics; font.family: devices.view.fontFamily; font.pixelSize: Style.font.body }
  FontMetrics { id: statusMetrics; font.family: devices.view.fontFamily; font.pixelSize: Style.font.caption }

  Item {
    width: parent.width
    implicitHeight: header.implicitHeight

    PanelSectionHeader {
      id: header
      anchors.left: parent.left
      text: devices.strings.t(devices.key)
      foreground: devices.view.foreground
      fontFamily: devices.view.fontFamily
    }

    Text {
      anchors.right: parent.right
      anchors.rightMargin: Style.spacing.md
      anchors.bottom: header.bottom
      visible: devices.rows.length > 1
      textFormat: Text.PlainText
      text: devices.strings.t("bestFirst")
      color: devices.view.dim
      font.family: devices.view.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  Text {
    visible: devices.rows.length === 0
    width: parent.width
    textFormat: Text.PlainText
    text: devices.strings.t(devices.key + ".empty")
    color: devices.view.dim
    font.family: devices.view.fontFamily
    font.pixelSize: Style.font.body
    horizontalAlignment: Text.AlignLeft
    wrapMode: Text.Wrap
  }

  Item {
    visible: !!devices.direction && devices.direction.overridden && !devices.view.service.paused
    width: parent.width
    implicitHeight: back.implicitHeight

    Text {
      anchors.left: parent.left
      anchors.leftMargin: Style.spacing.md
      anchors.right: back.left
      anchors.rightMargin: Style.spacing.md
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: "󰆽  " + devices.strings.t("manual")
      color: devices.view.foreground
      font.family: devices.view.fontFamily
      font.pixelSize: Style.font.bodySmall
      horizontalAlignment: Text.AlignLeft
      elide: Text.ElideRight
    }

    Button {
      id: back
      anchors.right: parent.right
      text: devices.strings.t("manual.end")
      bordered: true
      verticalPadding: Style.spacing.xs
      foreground: devices.view.foreground
      fontFamily: devices.view.fontFamily
      fontSize: Style.font.bodySmall
      hasCursor: devices.view.cursorActive && devices.view.cursor === devices.key + "/"
      onHovered: function(on) { if (on) devices.view.setCursor(devices.key + "/") }
      onClicked: devices.direction.automatic()
      Accessible.role: Accessible.Button
      Accessible.name: text
    }
  }

  Item {
    id: list
    visible: devices.rows.length > 0
    width: parent.width
    implicitHeight: devices.rows.length * devices.step - Style.spacing.xs

    Repeater {
      model: devices.ids

      DeviceRow {
        required property string modelData
        section: devices
        row: devices.rows.find(function(r) { return r.id === modelData }) ?? null
        width: list.width
        height: devices.rowHeight
      }
    }
  }
}
