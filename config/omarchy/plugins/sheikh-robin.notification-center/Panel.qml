import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "sheikh-robin.notification-center"
  ipcTarget: "sheikh-robin.notification-center"
  manageIpc: true

  property var notifications: []
  property bool notificationsComplete: false
  property var panelUserState: Model.defaultUserState()
  property bool panelUserStateLoaded: false
  property int tickSec: Math.floor(Date.now() / 1000)
  property bool dndActive: false
  property bool liveReady: false
  property bool historyReady: false

  readonly property int unreadCount: {
    var hidden = {}
    var pm = notifPanel ? notifPanel.pendingDeletesMap : null
    var cm = notifPanel ? notifPanel.committedDeletes : null
    var k
    if (pm) { for (k in pm) hidden[k] = true }
    if (cm) { for (k in cm) hidden[k] = true }
    return Model.computeUnreadCount(notifications, panelUserState, tickSec, hidden)
  }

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
    syncDebounceTimer.restart()
  }

  function triggerSync() {
    Quickshell.execDetached(["python3", root.manageScript, "sync"])
  }

  Component.onCompleted: syncDebounceTimer.restart()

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

  readonly property string xdgStateHome: Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")
  readonly property string stateDir: root.xdgStateHome + "/omarchy/notifications"
  readonly property string pluginStateDir: root.xdgStateHome + "/omarchy/notification-center"
  property bool syncedOnceOnMissing: false

  Timer {
    id: notifDebounceTimer
    interval: root.opened ? 30 : 120
    repeat: false
    onTriggered: {
      root.updateNotifications()
      syncDebounceTimer.restart()
    }
  }

  Timer {
    id: syncDebounceTimer
    interval: 150
    repeat: false
    onTriggered: root.triggerSync()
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

  // Derived read-only snapshot exported by manage.py from SQLite store.db
  FileView {
    id: userStateFile
    path: root.pluginStateDir + "/state-snapshot.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.syncedOnceOnMissing = false
      root.panelUserStateLoaded = true
      root.panelUserState = Model.parseUserState(userStateFile.text())
    }
    onLoadFailed: {
      root.panelUserStateLoaded = true
      root.panelUserState = Model.defaultUserState()
      if (!root.syncedOnceOnMissing) {
        root.syncedOnceOnMissing = true
        syncDebounceTimer.restart()
      }
    }
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    onTriggered: root.tickSec = Math.floor(Date.now() / 1000)
  }

  Timer {
    id: focusExpiryTimer
    interval: 5000
    running: root.dndActive && root.panelUserState.focusUntil > 0
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      if (root.panelUserState.focusUntil > 0 && Math.floor(Date.now() / 1000) >= root.panelUserState.focusUntil) {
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
        if (notifPanel.dismissOverlay()) {
          return
        } else if (notifPanel.searchQuery !== "") {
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
        externalUserState: root.panelUserState
        externalUserStateLoaded: root.panelUserStateLoaded
        onLocalUserStateUpdated: function(nextState) { root.panelUserState = nextState }
        onCloseRequested: root.close()
      }
    }
  }
}
