import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Priority.js" as Priority

// One device. Click to use it, drag to rank it; the buttons appear with the cursor.
CursorSurface {
  id: self

  required property var section
  // Null for the moment between a device being forgotten and its row going.
  property var row: null

  readonly property var view: section.view
  readonly property var strings: section.strings
  readonly property string target: row ? section.key + "/" + row.id : ""
  readonly property bool dragging: !!row && section.dragId === row.id
  readonly property bool editing: !!row && section.editId === row.id
  readonly property color ink: row && row.connected ? foreground : view.dim
  readonly property string status: {
    if (!row) return ""
    var parts = []
    if (row.inUse) parts.push(strings.t("status.inUse"))
    else if (row.silenced) parts.push(strings.t("status.silenced"))
    else if (!row.connected) parts.push(strings.t("status.disconnected"))
    else if (!row.never) parts.push(strings.t("status.connected"))
    if (row.manual && !view.service.paused) parts.push(strings.t("status.manual"))
    if (row.never) parts.push(strings.t("status.never"))
    if (row.via !== "other") parts.push(strings.t("via." + row.via))
    return parts.join(" · ")
  }

  visible: !!row
  foreground: view.foreground
  hasCursor: dragging || view.cursorActive && section.dragId === "" && view.cursor === target
  current: !!row && row.inUse

  y: !row ? 0 : dragging ? section.dragY : section.slot(row.rank - 1) * section.step
  z: dragging || settling.running ? 1 : 0
  scale: dragging ? 1.02 : 1
  Behavior on y {
    enabled: !self.dragging && self.placed
    NumberAnimation { id: settling; duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
  }
  Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
  // New rows appear in place rather than sliding from the top.
  property bool placed: false
  Component.onCompleted: Qt.callLater(function() { self.placed = true })

  Accessible.role: Accessible.ListItem
  Accessible.name: row ? row.rank + ". " + row.name + ", " + status : ""

  // A lifted row passes over the others, so it needs a ground of its own.
  Rectangle {
    anchors.fill: parent
    z: -1
    visible: self.dragging || settling.running
    radius: self.radius
    color: Commons.Color.popups.background
  }

  Text {
    id: rank
    anchors.left: parent.left
    anchors.leftMargin: Style.spacing.xs
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(20)
    horizontalAlignment: Text.AlignHCenter
    textFormat: Text.PlainText
    text: !self.row ? "" : self.row.never ? "󰂭" : Commons.I18n.formatNumber((self.dragging ? self.section.dragTo : self.section.slot(self.row.rank - 1)) + 1)
    color: self.view.dim
    font.family: self.view.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  Text {
    id: icon
    anchors.left: rank.right
    anchors.leftMargin: Style.spacing.xs
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(24)
    horizontalAlignment: Text.AlignHCenter
    textFormat: Text.PlainText
    text: self.row ? Priority.GLYPHS[self.row.icon] : ""
    color: self.ink
    font.family: self.view.fontFamily
    font.pixelSize: Style.font.iconLarge
  }

  Column {
    visible: !self.editing
    anchors.left: icon.right
    anchors.leftMargin: Style.spacing.xl
    anchors.right: actions.visible ? actions.left : handle.left
    anchors.rightMargin: Style.spacing.md
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.spacing.xxs

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: self.row ? self.row.name : ""
      color: self.ink
      font.family: self.view.fontFamily
      font.pixelSize: Style.font.body
      font.bold: self.current
      horizontalAlignment: Text.AlignLeft
      elide: Text.ElideRight
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: self.status
      color: self.view.dim
      font.family: self.view.fontFamily
      font.pixelSize: Style.font.caption
      horizontalAlignment: Text.AlignLeft
      elide: Text.ElideRight
    }
  }

  Text {
    id: handle
    anchors.right: parent.right
    anchors.rightMargin: Style.spacing.xs
    anchors.verticalCenter: parent.verticalCenter
    visible: self.section.rows.length > 1
    width: self.section.rows.length > 1 ? Style.space(18) : 0
    horizontalAlignment: Text.AlignHCenter
    textFormat: Text.PlainText
    text: "󰇝"
    color: Util.alpha(self.view.foreground, self.hasCursor ? 0.8 : 0.4)
    font.family: self.view.fontFamily
    font.pixelSize: Style.font.iconLarge
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    enabled: !self.editing
    hoverEnabled: true
    // The list must not scroll away from under a drag.
    preventStealing: true
    cursorShape: self.dragging ? Qt.ClosedHandCursor : self.row && self.row.connected ? Qt.PointingHandCursor : Qt.OpenHandCursor
    property real grabY: 0
    property bool dragged: false

    onPressed: function(event) {
      grabY = event.y
      dragged = false
    }
    onPositionChanged: function(event) {
      if (!pressed) {
        if (self.view.pointerMoved(self, event)) self.view.setCursor(self.target)
        return
      }
      if (!dragged && Math.abs(event.y - grabY) < Application.styleHints.startDragDistance) return
      if (self.section.rows.length < 2) return
      dragged = true
      self.section.drag(self.row.id, self.y + event.y - grabY)
    }
    onReleased: {
      if (!dragged) return
      self.view.setCursor(self.target)
      self.section.endDrag(true)
    }
    onCanceled: self.section.endDrag(false)
    onClicked: if (!dragged) self.section.use(self.row)
  }

  Row {
    id: actions
    visible: self.hasCursor && !self.dragging && !self.editing
    anchors.right: handle.left
    anchors.rightMargin: Style.spacing.xs
    anchors.verticalCenter: parent.verticalCenter

    component Action: PanelActionButton {
      foreground: self.view.dim
      hoverColor: self.view.foreground
      fontFamily: self.view.fontFamily
      Accessible.role: Accessible.Button
      Accessible.name: tooltipText
    }

    Action {
      iconText: "󰏫"
      tooltipText: self.strings.t("rename")
      onClicked: self.section.edit(self.row)
    }
    Action {
      readonly property bool never: !!self.row && self.row.never
      iconText: never ? "󰁪" : "󰂭"
      tooltipText: never ? self.strings.t("never.undo") : self.strings.t("never")
      onClicked: self.section.direction.setNever(self.row.id, !never)
    }
    Action {
      visible: !!self.row && self.row.forgettable
      iconText: "󰅖"
      tooltipText: self.strings.t("forget")
      onClicked: self.section.direction.forget(self.row.id)
    }
  }

  Loader {
    active: self.editing
    anchors.left: icon.right
    anchors.leftMargin: Style.spacing.sm
    anchors.right: handle.left
    anchors.rightMargin: Style.spacing.md
    anchors.verticalCenter: parent.verticalCenter

    sourceComponent: TextField {
      foreground: self.view.foreground
      verticalPadding: Style.spacing.xs
      maximumLength: 120
      placeholderText: self.strings.t("rename.placeholder")
      text: self.row.alias || self.row.deviceName
      Component.onCompleted: {
        selectAll()
        forceActiveFocus()
      }
      Keys.onEscapePressed: self.section.stopEditing()
      // Enter keeps the name, and so does clicking elsewhere.
      onEditingFinished: {
        if (!self.editing) return
        var id = self.row.id, name = text
        self.section.stopEditing()
        self.section.direction.rename(id, name)
      }
    }
  }
}
