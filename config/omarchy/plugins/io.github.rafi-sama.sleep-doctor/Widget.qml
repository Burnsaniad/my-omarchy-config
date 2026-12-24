pragma ComponentBehavior: Bound
import QtQuick
import qs.Commons as Commons
import qs.Ui

// The bar icon and the panel that hangs from it. Everything shown comes from
// the service, which exists once however many bars there are.
Panel {
  id: root
  moduleName: "io.github.rafi-sama.sleep-doctor"
  ipcTarget: "io.github.rafi-sama.sleep-doctor"

  readonly property var service: bar && bar.shell && typeof bar.shell.serviceFor === "function" ? bar.shell.serviceFor(moduleName) : null
  property var view: service ? service.view : null
  property bool attention: service ? service.attention : false
  readonly property string tooltip: words.summary(last)
  readonly property var last: view && view.groups.length > 0 ? view.groups[0] : null

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: {
    if (!opened) return
    if (panel.loadedContent) panel.loadedContent.reset()
    if (service) service.markSeen()
  }

  Words { id: words }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // Another shape as well as another colour.
    text: root.attention ? "󰒳" : "󰒲"
    active: root.attention
    activeColor: Commons.Color.warning
    tooltipText: root.tooltip
    onPressed: root.toggle()
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: loadedContent
    contentWidth: fittedContentWidth(Commons.Style.space(400))
    contentHeight: fittedContentHeight(loadedContentHeight)

    content: PanelContent {
      anchors.fill: parent
      view: root.view
      running: root.service !== null
      storageProblem: root.service ? root.service.storageProblem : ""
      damaged: root.service ? root.service.damaged : 0
      foreground: root.bar ? root.bar.foreground : Commons.Color.foreground
      fontFamily: root.bar ? root.bar.fontFamily : Commons.Style.font.family
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
    }
  }
}
