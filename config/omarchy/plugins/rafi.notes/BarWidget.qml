import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
// Qualified, because qs.Ui has a Panel of its own, which would win.
import "." as Local
import "./lib/Glyphs.mjs" as Glyphs
import "./lib/Settings.mjs" as Settings

// The bar button and the host of the panel. There is one of these per monitor;
// the notes belong to the plugin's service, which all of them share.
//
// Left click opens the panel, middle click starts a new note in it.
BarWidget {
  id: root
  moduleName: "rafi.notes"

  readonly property var store: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor(moduleName) : null
  // The widget's shell.json entry, with every setting filled in.
  readonly property var cfg: Settings.normalize(settings)
  readonly property int count: store ? store.notes.count : 0

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // A note added from the command line takes the new note color, which only
  // the widget's settings know.
  onCfgChanged: if (store) store.settings = cfg
  onStoreChanged: if (store) store.settings = cfg

  // Applied here at once, then written to shell.json, which comes back
  // through the bar as the same value.
  function applySettings(next) {
    var entry = Settings.changed(next)
    entry.id = moduleName
    settings = entry
    if (bar && bar.shell && typeof bar.shell.updateEntryInline === "function") {
      bar.shell.updateEntryInline(moduleName, entry)
    }
  }

  function applySetting(key, value) {
    var patch = {}
    patch[key] = value
    applySettings(Settings.merge(settings, patch))
  }

  // ---- the contract shell.summon/hide/toggle and the bar rely on
  readonly property bool opened: panel.opened
  readonly property bool popoutSwitchClosing: panel.popoutSwitchClosing

  function open() { panel.open() }
  function close() { panel.close() }
  function toggle() { panel.toggle() }
  function closeForPopoutSwitch() { panel.closeForPopoutSwitch() }

  function newNote() {
    if (!store) return
    store.addNote({ body: "", color: cfg.defaultColor, focus: true })
    open()
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Local.Panel {
    id: panel
    bar: root.bar
    moduleName: root.moduleName
    anchorItem: button
    hostWidget: root
    store: root.store
    cfg: root.cfg
    onSettingChanged: function(key, value) { root.applySetting(key, value) }
    // The style goes back to its defaults; the keys stay as the user set them.
    onResetRequested: root.applySettings({ prefix: root.cfg.prefix })
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: Glyphs.NOTE
    tooltipText: strings.tn("bar.tooltip", root.count).arg(Commons.I18n.formatNumber(root.count))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton) root.newNote()
      else root.toggle()
    }
  }
}
