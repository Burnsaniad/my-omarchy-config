import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root

  moduleName: "rafi.warp"
  ipcTarget: "rafi.warp"
  manageIpc: false

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function toggleWarp(): void { root.toggleConnection() }
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property color foreground: Commons.Color.popups.text
  readonly property color surface: Commons.Color.popups.background
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color warning: Commons.Color.warning
  readonly property color muted: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.62)
  readonly property color cardBg: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.035)
  readonly property color cardBorder: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.12)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property int pollIntervalSec: Math.max(1, Math.min(30, Number(setting("pollIntervalSec", 3)) || 3))

  property string warpStatus: "Disconnected"
  property string warpReason: ""
  property string operationMode: "warp"
  property string tunnelProtocol: "masque"
  property string accountType: ""
  property bool actionBusy: false
  property string actionError: ""
  property color greenColor: "#adda78"

  readonly property bool isConnected: warpStatus === "Connected"
  readonly property bool isConnecting: warpStatus === "Connecting"
  readonly property bool needsRegistration: warpStatus === "RegistrationMissing"

  readonly property string statusLabel: {
    if (isConnected) return strings.t("status.connected")
    if (isConnecting) return strings.t("status.connecting")
    if (needsRegistration) return strings.t("status.unregistered")
    if (warpStatus === "Disconnected") return strings.t("status.disconnected")
    return warpStatus || strings.t("status.unknown")
  }

  readonly property color stateColor: {
    if (isConnected) return root.accent
    if (isConnecting) return root.warning
    return Qt.darker(barForeground, 1.55)
  }

  readonly property string barGlyph: {
    if (isConnected) return "󰅟"
    if (isConnecting) return "󰘿"
    if (needsRegistration) return "󰧠"
    return "󰅣"
  }

  function parseThemeGreen(raw) {
    var m = String(raw || "").match(/^\s*green\s*=\s*["']?(#[0-9A-Fa-f]{6})["']?/m)
    greenColor = m ? m[1] : "#adda78"
  }

  FileView {
    id: themeGreenFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: true
    printErrors: false
    onLoaded: root.parseThemeGreen(text())
    onFileChanged: reload()
  }

  Connections {
    target: Commons.Color
    function onForegroundChanged() { themeGreenFile.reload() }
    function onAccentChanged() { themeGreenFile.reload() }
  }

  function formatModeLabel(mode) {
    var m = String(mode || "").toLowerCase()
    if (m === "warp") return strings.t("mode.warp")
    if (m === "doh") return strings.t("mode.doh")
    if (m === "warp+doh" || m === "warp_with_doh") return strings.t("mode.warpDoh")
    if (m === "tunnel_only") return strings.t("mode.tunnelOnly")
    return m ? m.toUpperCase() : "—"
  }

  function formatReason(reason) {
    var r = String(reason || "")
    if (!r) return ""
    return r.replace(/([a-z])([A-Z])/g, "$1 $2")
  }

  function pollStatus() {
    if (!statusProc.running) statusProc.running = true
  }

  function pollDetails() {
    if (!settingsProc.running) settingsProc.running = true
    if (!regProc.running) regProc.running = true
  }

  function toggleConnection() {
    if (actionBusy) return
    actionError = ""
    actionBusy = true
    if (needsRegistration) {
      actionProc.command = ["warp-cli", "registration", "new"]
    } else if (isConnected || isConnecting) {
      actionProc.command = ["warp-cli", "disconnect"]
    } else {
      actionProc.command = ["warp-cli", "connect"]
    }
    actionProc.running = true
  }

  function setMode(mode) {
    if (actionBusy) return
    actionError = ""
    actionBusy = true
    actionProc.command = ["warp-cli", "mode", mode]
    actionProc.running = true
  }

  onOpenedChanged: {
    if (opened) {
      pollStatus()
      pollDetails()
    }
  }

  Component.onCompleted: {
    pollStatus()
    pollDetails()
  }

  Process {
    id: statusProc
    command: ["warp-cli", "--json", "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text)
          if (d && d.status) root.warpStatus = String(d.status)
          root.warpReason = d && d.reason ? String(d.reason) : ""
        } catch (e) {}
      }
    }
  }

  Process {
    id: settingsProc
    command: ["warp-cli", "--json", "settings"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text)
          var s = d && d.settings ? d.settings : d
          if (s && s.operation_mode) root.operationMode = String(s.operation_mode)
          if (s && s.warp_tunnel_protocol) root.tunnelProtocol = String(s.warp_tunnel_protocol)
        } catch (e) {}
      }
    }
  }

  Process {
    id: regProc
    command: ["warp-cli", "--json", "registration", "show"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text)
          if (d && d.account && d.account.type) {
            root.accountType = String(d.account.type)
          }
        } catch (e) {}
      }
    }
  }

  Process {
    id: actionProc
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var msg = String(text || "").trim()
        if (msg !== "") root.actionError = msg.split("\n")[0]
      }
    }
    onExited: function(exitCode) {
      root.actionBusy = false
      if (exitCode === 0) root.actionError = ""
      refreshAfterAction.restart()
    }
  }

  Timer {
    id: refreshAfterAction
    interval: 250
    repeat: false
    onTriggered: {
      root.pollStatus()
      root.pollDetails()
    }
  }

  Timer {
    id: pollTimer
    interval: (root.opened || root.isConnecting) ? 1500 : root.pollIntervalSec * 1000
    running: true
    repeat: true
    onTriggered: root.pollStatus()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // ---- Bar Widget Button ----
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barGlyph
    foreground: root.stateColor
    tooltipText: strings.t("tooltip.state")
      .arg(root.statusLabel)
      .arg(root.formatModeLabel(root.operationMode))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton || mouseButton === Qt.MiddleButton) {
        root.toggleConnection()
      } else {
        root.toggle()
      }
    }
  }

  // ---- Popup Panel ----
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(344))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: mainCol.implicitHeight

      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: mainCol
        width: parent.width
        spacing: Style.space(10)

        // Header
        Item {
          width: parent.width
          implicitHeight: Math.max(hdrLeft.implicitHeight, toggleBtn.implicitHeight)

          Row {
            id: hdrLeft
            anchors.left: parent.left
            anchors.right: toggleBtn.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(8)

            Text {
              textFormat: Text.PlainText
              text: root.barGlyph
              color: root.isConnected ? root.accent : (root.isConnecting ? root.warning : root.muted)
              font.family: root.fontFamily
              font.pixelSize: Style.font.heading
              anchors.verticalCenter: parent.verticalCenter
            }

            Column {
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(1)

              Text {
                textFormat: Text.PlainText
                text: strings.t("title")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.subtitle
                font.bold: true
              }

              Text {
                textFormat: Text.PlainText
                text: root.statusLabel + (root.warpReason ? " • " + root.formatReason(root.warpReason) : "")
                color: root.isConnected ? root.greenColor : (root.isConnecting ? root.warning : root.muted)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }
          }

          Button {
            id: toggleBtn
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: root.needsRegistration
              ? strings.t("action.register")
              : (root.isConnected || root.isConnecting ? strings.t("action.disconnect") : strings.t("action.connect"))
            fontSize: Style.font.bodySmall
            foreground: root.isConnected ? root.urgent : root.accent
            fontFamily: root.fontFamily
            bordered: true
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(4)
            enabled: !root.actionBusy
            onClicked: root.toggleConnection()
          }
        }

        // Info card
        Rectangle {
          width: parent.width
          implicitHeight: infoCol.implicitHeight + Style.space(16)
          color: root.cardBg
          border.width: 1
          border.color: root.cardBorder
          radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(6)

          Column {
            id: infoCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(8)
            spacing: Style.space(5)

            InfoRow { label: strings.t("detail.status"); value: root.statusLabel; valueColor: root.isConnected ? root.greenColor : root.foreground }
            InfoRow { label: strings.t("detail.mode"); value: root.formatModeLabel(root.operationMode) }
            InfoRow { label: strings.t("detail.protocol"); value: root.tunnelProtocol ? root.tunnelProtocol.toUpperCase() : "—" }
            InfoRow { visible: root.accountType !== ""; label: strings.t("detail.account"); value: root.accountType.toUpperCase() }
          }
        }

        // Mode switcher
        Column {
          width: parent.width
          spacing: Style.space(6)

          Text {
            textFormat: Text.PlainText
            text: strings.t("section.mode")
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Row {
            width: parent.width
            spacing: Style.space(4)

            ModeChoice {
              width: (parent.width - parent.spacing * 3) / 4
              label: strings.t("mode.warp")
              active: root.operationMode === "warp"
              onClicked: root.setMode("warp")
            }
            ModeChoice {
              width: (parent.width - parent.spacing * 3) / 4
              label: strings.t("mode.doh")
              active: root.operationMode === "doh"
              onClicked: root.setMode("doh")
            }
            ModeChoice {
              width: (parent.width - parent.spacing * 3) / 4
              label: strings.t("mode.warpDoh")
              active: root.operationMode === "warp+doh" || root.operationMode === "warp_with_doh"
              onClicked: root.setMode("warp+doh")
            }
            ModeChoice {
              width: (parent.width - parent.spacing * 3) / 4
              label: strings.t("mode.tunnelOnly")
              active: root.operationMode === "tunnel_only"
              onClicked: root.setMode("tunnel_only")
            }
          }
        }

        Text {
          visible: root.actionError !== ""
          width: parent.width
          textFormat: Text.PlainText
          text: root.actionError
          color: root.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: strings.t("hint.quickToggle")
          color: root.muted
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }

  component InfoRow: Item {
    property string label: ""
    property string value: ""
    property color valueColor: root.foreground
    width: parent.width
    implicitHeight: Math.max(lbl.implicitHeight, val.implicitHeight)

    Text {
      id: lbl
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: label
      color: root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }

    Text {
      id: val
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: value
      color: valueColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  component ModeChoice: Rectangle {
    property string label: ""
    property bool active: false
    signal clicked()

    implicitHeight: choiceTxt.implicitHeight + Style.space(8)
    radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(4)) : Style.space(4)
    color: active ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.16)
      : (choiceMouse.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.08) : "transparent")
    border.width: 1
    border.color: active ? root.accent : root.cardBorder

    Text {
      id: choiceTxt
      anchors.centerIn: parent
      width: parent.width - Style.space(6)
      textFormat: Text.PlainText
      text: label
      color: active ? root.foreground : root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: active
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
    }

    MouseArea {
      id: choiceMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      enabled: !root.actionBusy
      onClicked: parent.clicked()
    }
  }
}
