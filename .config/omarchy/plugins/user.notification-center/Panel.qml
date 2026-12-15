import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "user.notification-center"
  ipcTarget: "user.notification-center"
  manageIpc: true

  property var notifications: []
  property bool notificationsComplete: false
  property var panelUserState: Model.defaultUserState()
  property int tickSec: Math.floor(Date.now() / 1000)
  property bool dndActive: false
  property bool liveReady: false
  property bool historyReady: false

  readonly property int unreadCount: Model.computeUnreadCount(
    notifications,
    panelUserState,
    tickSec,
    Object.assign({}, notifPanel.committedDeletes, notifPanel.pendingDeletesMap)
  )

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dimColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.65)
  readonly property string manageScript: decodeURIComponent(Qt.resolvedUrl("manage.py").toString().replace(/^file:\/\//, ""))

  function updateNotifications() {
    if (!liveReady || !historyReady) return
    try {
      var r = Model.parseNotificationsChecked(liveFile.text(), historyFile.text())
      if (!r.complete && root.notifications.length > 0) return
      root.notifications = r.items
      root.notificationsComplete = r.complete
    } catch (e) {
      // keep the last good list
    }
  }

  function updateQuiet() {
    try {
      var raw = quietFile.text()
      if (raw && raw.trim()) {
        var parsed = JSON.parse(raw)
        root.dndActive = !!parsed.dnd
      } else {
        root.dndActive = false
      }
    } catch (e) {
      root.dndActive = false
    }
  }

  function refresh() {
    liveFile.reload()
    historyFile.reload()
    quietFile.reload()
    userStateFile.reload()
  }

  function toggleDnd() {
    Quickshell.execDetached(["python3", root.manageScript, "toggle-dnd"])
  }

  function open() {
    refresh()
    controller.show()
  }

  function close() {
    controller.hide()
  }

  function toggle() {
    opened ? close() : open()
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/omarchy/notifications"

  Timer {
    id: notifDebounceTimer
    interval: root.opened ? 30 : 120
    repeat: false
    onTriggered: root.updateNotifications()
  }

  FileView {
    id: historyFile
    path: root.stateDir + "/history.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { root.historyReady = true; notifDebounceTimer.restart() }
    onLoadFailed: { root.historyReady = true; notifDebounceTimer.restart() }
  }

  FileView {
    id: liveFile
    path: root.stateDir + "/live.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { root.liveReady = true; notifDebounceTimer.restart() }
    onLoadFailed: { root.liveReady = true; notifDebounceTimer.restart() }
  }

  FileView {
    id: quietFile
    path: root.stateDir + "/quiet.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.updateQuiet()
    onLoadFailed: root.dndActive = false
  }

  FileView {
    id: userStateFile
    path: root.stateDir + "/user-state.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.panelUserState = Model.parseUserState(userStateFile.text())
    onLoadFailed: root.panelUserState = Model.defaultUserState()
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    onTriggered: root.tickSec = Math.floor(Date.now() / 1000)
  }

  Timer {
    interval: 15000
    running: root.dndActive
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      var st = Model.parseUserState(userStateFile.text())
      if (st.focusUntil > 0 && Math.floor(Date.now() / 1000) >= st.focusUntil) {
        Quickshell.execDetached(["python3", root.manageScript, "set-focus", "--", "-1"])
      }
    }
  }

  // Periodic refresh while panel is open to reconcile snoozed expiry and time updates
  Timer {
    interval: 30000
    running: root.opened
    repeat: true
    onTriggered: root.updateNotifications()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // ---- Status Bar Button ----
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.dndActive ? "\u{F009B}" : (root.unreadCount > 0 ? "\u{F116B}" : "\u{F009A}")
    active: root.opened
    tooltipText: root.dndActive
      ? strings.t("dnd")
      : (root.unreadCount > 0
         ? strings.tn("notifications", root.unreadCount).arg(root.unreadCount)
         : strings.t("noNotifications"))

    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton || buttonCode === Qt.MiddleButton) {
        root.toggleDnd()
      } else {
        root.toggle()
      }
    }
  }

  // ---- Full-screen Blur & Dim Backdrop (when Notification Center is open) ----
  Variants {
    model: root.opened ? Quickshell.screens : []

    delegate: Component {
      PanelWindow {
        required property var modelData
        screen: modelData
        visible: root.opened
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        anchors {
          top: true
          bottom: true
          left: true
          right: true
        }
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "user-notification-center-backdrop"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
          anchors.fill: parent
          color: Qt.rgba(9 / 255, 10 / 255, 16 / 255, 0.55)
        }

        MouseArea {
          anchors.fill: parent
          onClicked: root.close()
        }
      }
    }
  }

  // ---- Popout Notification Center Panel ----
  KeyboardPanel {
    id: panel
    anchorItem: button
    focusTarget: keyCatcher
    owner: root
    bar: root.bar
    open: root.opened
    margin: Style.gapsOut
    contentWidth: panel.fittedContentWidth(
      Math.max(Style.space(280), Math.min(Style.space(500), panel.screenW - (2 * Style.gapsOut)))
    )
    contentHeight: panel.fittedContentHeight(Style.space(700), Style.space(800))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      clip: true
      blocked: notifPanel.isInputActive
      onCloseRequested: {
        if (notifPanel.searchQuery !== "") {
          notifPanel.clearSearch()
        } else {
          root.close()
        }
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) { notifPanel.moveCursor(dx, dy) }
      onActivateRequested: notifPanel.activateSelected()
      onDeleteRequested: notifPanel.deleteSelected()
      onTextKey: function(text, modifiers) { notifPanel.handleTextKey(text, modifiers) }

      NotificationPanel {
        id: notifPanel
        anchors.fill: parent
        clip: true
        anchors.margins: Style.space(16)
        bar: root.bar
        panelOpened: root.opened
        dndActive: root.dndActive
        rawNotifications: root.notifications
        notificationsComplete: root.notificationsComplete
        onCloseRequested: root.close()
      }
    }
  }
}
