import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Priority.js" as Priority

// The bar icon and the panel it opens. All work happens in Service.qml; with
// several monitors there are several of these and still one service.
Panel {
  id: root
  moduleName: "io.github.rafi-sama.audio-priority"
  ipcTarget: "io.github.rafi-sama.audio-priority"

  property var service: bar?.shell?.serviceFor("io.github.rafi-sama.audio-priority") ?? null
  readonly property bool paused: service?.paused ?? false
  readonly property bool multiActive: service?.multiOutputActive ?? false
  readonly property var outputRow: service?.output.rows.find(function(r) { return r.inUse }) ?? null
  readonly property var inputRow: service?.input.rows.find(function(r) { return r.inUse }) ?? null
  property bool multiOutputOpen: false

  QtObject {
    id: multiOutputOwner
    function close() { root.multiOutputOpen = false }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: catalog; directory: Qt.resolvedUrl("i18n") }

  function tooltipName(row) {
    if (!row) return catalog.t("tooltip.none")
    return row.manual && !paused ? catalog.t("tooltip.manual").arg(row.name) : row.name
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.multiActive ? "󰕾" : (root.outputRow ? Priority.GLYPHS[root.outputRow.icon] : "󰓄")
    dimmed: root.paused && !root.multiActive
    tooltipText: [
      root.multiActive
        ? catalog.t("tooltip.multi").arg(Commons.I18n.formatNumber(root.service.multiOutputDevices.length))
        : catalog.t("tooltip.output").arg(root.tooltipName(root.outputRow)),
      catalog.t("tooltip.input").arg(root.tooltipName(root.inputRow))
    ].concat(root.paused && !root.multiActive ? [catalog.t("paused")] : []).join("\n")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        if (root.opened) root.close()
        root.multiOutputOpen = !root.multiOutputOpen
      } else if (mouseButton === Qt.LeftButton) {
        root.multiOutputOpen = false
        root.toggle()
      }
    }
  }

  PopupCard {
    id: multiPopup
    anchorItem: button
    bar: root.bar
    owner: multiOutputOwner
    open: root.multiOutputOpen
    contentWidth: multiPopup.fittedContentWidth(Style.space(340))
    contentHeight: multiPopup.fittedContentHeight(multiContent.implicitHeight, Style.space(520))

    MultiOutputPopup {
      id: multiContent
      width: parent.width
      service: root.service
      strings: catalog
      foreground: Commons.Color.popups.text
      fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(680))

    content: PanelView {
      anchors.fill: parent
      service: root.service
      opened: root.opened
      strings: catalog
      foreground: root.bar.foreground
      fontFamily: root.bar.fontFamily
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
    }
  }
}
