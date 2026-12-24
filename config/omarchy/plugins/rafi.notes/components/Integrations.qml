import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../lib/Glyphs.mjs" as Glyphs

// The optional extras: the command on the PATH, the skill for coding agents and
// the keyboard shortcut. The work, and what is safe to touch, is all in
// scripts/integrations.sh, the same one the command's setup runs.
Column {
  id: root

  required property var strings

  readonly property string command: "omarchy-notes"
  readonly property string script: decodeURIComponent(
    String(Qt.resolvedUrl("../scripts/integrations.sh")).replace(/^(file|qs):\/\//, ""))

  // What the script last reported; null until it has.
  property var report: null
  property string failure: ""
  readonly property bool busy: action.running

  readonly property var items: ["cli", "skill", "keybinding"]
  // The items Install would do something for.
  readonly property var pending: items.filter(function(item) { return canInstall(stateOf(item)) })

  function stateOf(item) {
    return report && report[item] ? String(report[item].state) : ""
  }

  function canInstall(state) {
    return state === "missing" || state === "partial" || state === "stale"
  }

  function canRemove(state) {
    return state === "installed" || state === "partial" || state === "stale"
  }

  // A path as people write it, with ~ for their home.
  function short_(path) {
    var home = Quickshell.env("HOME")
    var text = String(path)
    return home && text.indexOf(home + "/") === 0 ? "~" + text.slice(home.length) : text
  }

  function refresh() {
    status.running = true
  }

  function run(verb, chosen) {
    if (busy) return
    failure = ""
    action.command = ["bash", script, verb].concat(chosen)
    action.running = true
  }

  function described(item) {
    var state = stateOf(item)
    if (state === "") return strings.t("setup.busy")
    var info = report[item]
    if (item === "cli") {
      var folder = short_(info.link).replace(/\/[^\/]*$/, "")
      if (state === "installed" && info.onPath !== true) return strings.t("setup.cli.notOnPath").arg(folder)
      var text = strings.t("setup.cli." + state).arg(command)
      return state === "missing" || state === "conflict" ? text.arg(folder) : text
    }
    if (item === "skill") return strings.t("setup.skill." + state)
    if (state === "unavailable" || state === "broken") return strings.t("setup.keybinding." + state).arg(short_(info.file))
    var said = strings.t("setup.keybinding." + state).arg(info.keys)
    return state === "conflict" ? said.arg(info.usedBy) : said
  }

  Component.onCompleted: refresh()
  // Something may have changed from a terminal since the sheet was last shown.
  onVisibleChanged: if (visible) refresh()

  spacing: Style.spacing.md

  Process {
    id: status
    command: ["bash", root.script, "status", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          root.report = JSON.parse(text)
        } catch (error) {
          root.report = null
        }
      }
    }
  }

  Process {
    id: action
    stderr: StdioCollector { id: complaint }
    onExited: function(exitCode) {
      if (exitCode !== 0) root.failure = complaint.text.trim()
      root.refresh()
    }
  }

  Text {
    width: root.width
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    text: root.strings.t("style.integrations.description")
    color: Qt.alpha(Commons.Color.popups.text, 0.6)
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
  }

  Repeater {
    model: root.items

    Item {
      id: row

      required property string modelData
      readonly property string state_: root.stateOf(modelData)

      width: root.width
      height: Math.max(words.implicitHeight, buttons.implicitHeight)

      Column {
        id: words
        anchors.left: parent.left
        anchors.right: buttons.left
        anchors.rightMargin: Style.spacing.md
        anchors.verticalCenter: parent.verticalCenter

        Text {
          width: parent.width
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          text: root.strings.t("setup." + row.modelData + ".name")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.bold: true
        }
        Text {
          width: parent.width
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          text: root.described(row.modelData)
          color: Qt.alpha(Commons.Color.popups.text, 0.6)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      Row {
        id: buttons
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.spacing.md

        Button {
          visible: root.canInstall(row.state_)
          bordered: true
          foreground: Commons.Color.popups.text
          text: root.strings.t(row.state_ === "missing" ? "setup.install" : "setup.repair")
          onClicked: root.run("install", [row.modelData])
        }
        Button {
          visible: root.canRemove(row.state_)
          bordered: true
          foreground: Commons.Color.popups.text
          text: root.strings.t("setup.remove")
          onClicked: root.run("remove", [row.modelData])
        }
      }
    }
  }

  Button {
    visible: root.pending.length > 1
    bordered: true
    foreground: Commons.Color.popups.text
    iconText: Glyphs.LINK
    text: root.strings.t("setup.all")
    onClicked: root.run("install", root.pending)
  }

  Text {
    visible: root.failure !== ""
    width: root.width
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    text: root.strings.t("setup.failed").arg(root.failure)
    color: Commons.Color.urgent
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
  }
}
