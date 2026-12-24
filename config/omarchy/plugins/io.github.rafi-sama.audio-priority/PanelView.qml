import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Priority.js" as Priority

// The panel's content. Mouse and keyboard share one cursor, named by what it is
// on: "pause", "output/" or "input/" (back to automatic), "output/<device id>".
PanelKeyCatcher {
  id: panel

  property var service: null
  property bool opened: true
  required property var strings
  property color foreground: Commons.Color.foreground
  property string fontFamily: Style.font.family
  readonly property color dim: Util.alpha(foreground, 0.78)

  property string cursor: ""
  property bool cursorActive: false
  readonly property var targets: {
    if (!service) return []
    var list = ["pause"]
    var sections = [["output", service.output], ["input", service.input]]
    sections.forEach(function(s) {
      if (s[1].overridden && !service.paused) list.push(s[0] + "/")
      s[1].rows.forEach(function(r) { list.push(s[0] + "/" + r.id) })
    })
    return list
  }

  implicitHeight: column.implicitHeight
  reorderable: true
  blocked: outputs.editing || inputs.editing

  function setCursor(target) {
    cursorActive = true
    cursor = target
  }

  // The section and device the cursor is on, or null.
  function cursorRow() {
    if (!cursorActive) return null
    var sections = [outputs, inputs]
    for (let i = 0; i < sections.length; i++) {
      const section = sections[i]
      if (!cursor.startsWith(section.key + "/")) continue
      const row = section.rows.find(function(r) { return section.key + "/" + r.id === cursor })
      return row ? { section: section, row: row } : null
    }
    return null
  }

  // The panel opens without a cursor, like Omarchy's own; the first key shows it.
  onOpenedChanged: {
    outputs.stopEditing()
    inputs.stopEditing()
    cursorActive = false
    cursor = ""
    gate.reset()
    scroll.contentItem.contentY = 0
  }

  onMoveRequested: function(dx, dy) {
    if (dy === 0) return
    gate.reset()
    var at = targets.indexOf(cursor)
    if (!cursorActive || at < 0) {
      const first = service ? service.output.rows.concat(service.input.rows)[0] : null
      setCursor(first ? (service.output.rows.length ? "output/" : "input/") + first.id : "pause")
    } else {
      setCursor(targets[Math.max(0, Math.min(targets.length - 1, at + dy))])
    }
    Qt.callLater(showCursor)
  }
  onReorderRequested: function(dy) {
    var at = cursorRow()
    if (!at) return
    gate.reset()
    at.section.direction.move(at.row.id, at.row.rank - 1 + dy)
    Qt.callLater(showCursor)
  }
  onActivateRequested: {
    if (!cursorActive || !service) return
    var at = cursorRow()
    if (at) at.section.use(at.row)
    else if (cursor === "pause") service.setPaused(!service.paused)
    else if (cursor === "output/") service.output.automatic()
    else if (cursor === "input/") service.input.automatic()
  }
  onDeleteRequested: {
    var at = cursorRow()
    if (at && at.row.forgettable) at.section.direction.forget(at.row.id)
  }
  onTextKey: function(text) {
    var at = cursorRow()
    if (!at) return
    if (text === "r" || text === "R") at.section.edit(at.row)
    else if (text === "n" || text === "N") at.section.direction.setNever(at.row.id, !at.row.never)
  }

  function showCursor() {
    var at = cursorRow()
    if (at) reveal(at.section, (at.row.rank - 1) * at.section.step, at.section.step, Infinity)
    else if (cursor === "pause") scroll.contentItem.contentY = 0
  }

  // Scrolls so that a stretch of a section is in view, by at most `limit`, and
  // returns how far it went.
  function reveal(section, y, height, limit) {
    var flick = scroll.contentItem
    var top = section.mapToItem(column, 0, section.listY + y).y
    var delta = top < flick.contentY ? top - flick.contentY
      : Math.max(0, top + height - flick.contentY - flick.height)
    var before = flick.contentY
    var end = Math.max(0, flick.contentHeight - flick.height)
    flick.contentY = Math.max(0, Math.min(end, before + Math.max(-limit, Math.min(limit, delta))))
    return flick.contentY - before
  }

  PointerMoveGate { id: gate; referenceItem: panel }
  // Rows sliding under a resting pointer don't take the cursor.
  function pointerMoved(item, mouse) { return gate.moved(item, mouse) }

  ScrollView {
    id: scroll
    // Room beside the rows, so that a lifted one isn't clipped.
    readonly property real overhang: Style.spacing.md
    anchors.fill: parent
    anchors.leftMargin: -overhang
    anchors.rightMargin: -overhang
    clip: true
    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
    Binding {
      target: scroll.contentItem
      property: "interactive"
      value: column.implicitHeight > scroll.height
    }

    Column {
      id: column
      x: scroll.overhang
      width: scroll.availableWidth - scroll.overhang * 2
      spacing: Style.spacing.panelGap

      PanelHero {
        id: hero
        title: panel.strings.t("title")
        meta: !panel.service?.available ? "" : panel.service.paused ? panel.strings.t("paused") : panel.strings.t("automatic")
        foreground: panel.foreground
        fontFamily: panel.fontFamily
        iconOpacity: panel.service?.paused ? 0.5 : 1
        iconComponent: Text {
          readonly property var row: outputs.rows.find(function(r) { return r.inUse })
          textFormat: Text.PlainText
          text: row ? Priority.GLYPHS[row.icon] : "󰓄"
          color: panel.foreground
          font.family: panel.fontFamily
          font.pixelSize: Style.font.display
        }
        trailingControl: ToggleSwitch {
          id: pauseSwitch
          visible: !!panel.service
          checked: !!panel.service && !panel.service.paused
          hasCursor: panel.cursorActive && panel.cursor === "pause"
          foreground: panel.foreground
          onHovered: function(on) { if (on) panel.setCursor("pause") }
          onToggled: panel.service.setPaused(!panel.service.paused)
          Accessible.role: Accessible.CheckBox
          Accessible.name: panel.strings.t("automatic")
          Accessible.checked: checked

          PanelToolTip {
            visible: pauseSwitch.containsMouse
            text: pauseSwitch.checked ? panel.strings.t("pause") : panel.strings.t("resume")
            fontFamily: panel.fontFamily
          }
        }
      }

      Text {
        visible: !panel.service || !panel.service.available
        width: parent.width
        textFormat: Text.PlainText
        text: "󰀦  " + (panel.service ? panel.strings.t("unavailable") : panel.strings.t("stopped"))
        color: panel.foreground
        font.family: panel.fontFamily
        font.pixelSize: Style.font.body
        horizontalAlignment: Text.AlignLeft
        wrapMode: Text.Wrap
      }

      PanelSeparator { visible: outputs.visible; foreground: panel.foreground }

      DeviceList {
        id: outputs
        visible: !!panel.service
        width: parent.width
        view: panel
        key: "output"
        direction: panel.service ? panel.service.output : null
      }

      PanelSeparator { visible: inputs.visible; foreground: panel.foreground }

      DeviceList {
        id: inputs
        visible: !!panel.service
        width: parent.width
        view: panel
        key: "input"
        direction: panel.service ? panel.service.input : null
      }

      PanelSeparator { visible: hints.visible; foreground: panel.foreground }

      Column {
        id: hints
        readonly property int most: Math.max(outputs.rows.length, inputs.rows.length)
        visible: most > 0
        width: parent.width
        spacing: Style.spacing.xxs

        Repeater {
          // With one device each there is nothing to rank or choose.
          model: hints.most > 1 ? ["hint.rank", "hint.use"] : ["hint.one"]

          Text {
            required property string modelData
            width: parent.width
            textFormat: Text.PlainText
            text: panel.strings.t(modelData)
            color: panel.dim
            font.family: panel.fontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
          }
        }
      }
    }
  }
}
