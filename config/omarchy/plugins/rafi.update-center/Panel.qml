import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root

  moduleName: "rafi.update-center"
  ipcTarget: "rafi.update-center"
  manageIpc: false

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.refresh() }
    function postUpdate(): void { root.schedulePostUpdateRefresh(500) }
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property color foreground: Commons.Color.popups.text
  readonly property color surface: Commons.Color.popups.background
  readonly property color accent: Commons.Color.accent
  readonly property color muted: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.60)
  readonly property color dim: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.42)
  readonly property color cardBg: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.04)
  readonly property color cardBorder: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.09)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property int checkIntervalMin: Math.max(15, Math.min(720, Number(setting("checkIntervalMin", 120)) || 120))
  readonly property string homeDir: Quickshell.env("HOME")
  readonly property string checkScript: decodeURIComponent(Qt.resolvedUrl("check-updates.sh").toString().replace(/^file:\/\//, ""))
  readonly property string cachePath: (Quickshell.env("XDG_CACHE_HOME") || (homeDir + "/.cache")) + "/omarchy-update-center.json"

  property bool checking: false
  property bool refreshPending: false
  property string lockWaitMode: "wait"
  property int totalUpdates: 0
  property int checkedAtSec: 0
  property int lastUpdatedSec: 0
  property var sources: [
    { id: "system", label: "System", items: [] },
    { id: "aur", label: "AUR", items: [] },
    { id: "mise", label: "mise", items: [] },
    { id: "flatpak", label: "Flatpak", items: [] },
    { id: "omarchy", label: "Omarchy", items: [] },
    { id: "plugins", label: "Plugins", items: [] }
  ]
  property var expandedMap: ({})
  property double nowMs: Date.now()

  function asArray(v) {
    if (!v || typeof v === "string" || typeof v.length !== "number") return []
    if (Array.isArray(v)) return v
    var out = []
    for (var i = 0; i < v.length; i++) out.push(v[i])
    return out
  }

  function applyPayload(raw) {
    try {
      var data = JSON.parse(String(raw || "{}"))
      if (!data || !Array.isArray(data.sources)) return
      totalUpdates = Number(data.total) || 0
      checkedAtSec = Number(data.checkedAt) || 0
      lastUpdatedSec = Number(data.lastUpdatedAt) || 0
      sources = data.sources
      nowMs = Date.now()
    } catch (e) {}
  }

  function refresh() {
    if (checkProc.running) {
      refreshPending = true
      return
    }
    checking = true
    checkProc.running = true
  }

  function startLockWait(mode) {
    if (lockWaitProc.running) {
      if (mode === "wait") lockWaitMode = "wait"
      return
    }
    if (checkProc.running) {
      if (mode === "wait") refreshPending = true
      return
    }
    lockWaitMode = mode
    lockWaitProc.running = true
  }

  function schedulePostUpdateRefresh(delayMs) {
    if (lockWaitProc.running) {
      lockWaitMode = "wait"
      return
    }
    if (checkProc.running) {
      refreshPending = true
      return
    }
    var ms = typeof delayMs === "number" ? delayMs : 1500
    if (ms <= 0) {
      postUpdateDebounceTimer.stop()
      startLockWait("wait")
      return
    }
    lockWaitMode = "wait"
    postUpdateDebounceTimer.interval = ms
    postUpdateDebounceTimer.restart()
  }

  function toggleExpanded(sourceId) {
    var next = Object.assign({}, expandedMap)
    next[sourceId] = !next[sourceId]
    expandedMap = next
  }

  function runUpdateNow() {
    var hasPkgUpdates = false
    for (var i = 0; i < sources.length; i++) {
      var s = sources[i]
      if (s && s.id !== "plugins" && asArray(s.items).length > 0) {
        hasPkgUpdates = true
        break
      }
    }
    var argv = hasPkgUpdates || totalUpdates === 0
      ? ["omarchy-launch-floating-terminal-with-presentation", "omarchy-update"]
      : ["omarchy-launch-floating-terminal-with-presentation", "omarchy", "plugin", "update", "--yes"]
    Quickshell.execDetached(argv)
    root.close()
  }

  function formatAgo(epochSec) {
    var ts = Number(epochSec) || 0
    if (ts <= 0) return "—"
    var diff = Math.max(0, Math.floor(nowMs / 1000 - ts))
    if (diff < 60) return "just now"
    var mins = Math.floor(diff / 60)
    if (mins < 60) return mins === 1 ? "1 minute ago" : mins + " minutes ago"
    var hrs = Math.floor(mins / 60)
    if (hrs < 24) return hrs === 1 ? "1 hour ago" : hrs + " hours ago"
    var days = Math.floor(hrs / 24)
    return days === 1 ? "1 day ago" : days + " days ago"
  }

  function formatCheckedTime(epochSec) {
    var ts = Number(epochSec) || 0
    if (ts <= 0) return "—"
    var dt = new Date(ts * 1000)
    var locale = Qt.locale(Commons.I18n.formatLocale)
    return locale.toString(dt, "HH:mm")
  }

  function formatNextReminder() {
    var base = checkedAtSec > 0 ? checkedAtSec : Math.floor(nowMs / 1000)
    var nextMs = (base + checkIntervalMin * 60) * 1000
    var dt = new Date(nextMs)
    var locale = Qt.locale(Commons.I18n.formatLocale)
    return locale.toString(dt, "ddd d MMM HH:mm")
  }

  onOpenedChanged: {
    nowMs = Date.now()
    if (opened && checkedAtSec === 0) refresh()
  }

  Component.onCompleted: {
    cacheFile.reload()
    startupCheckTimer.start()
  }

  FileView {
    id: cacheFile
    path: root.cachePath
    watchChanges: true
    printErrors: false
    onLoaded: root.applyPayload(text())
    onFileChanged: reload()
    onLoadFailed: {}
  }

  FileView {
    path: "/var/log/pacman.log"
    watchChanges: true
    preload: false
    printErrors: false
    onFileChanged: root.schedulePostUpdateRefresh(1500)
  }

  FileView {
    path: root.homeDir + "/.local/share/mise/installs"
    watchChanges: true
    preload: false
    printErrors: false
    onFileChanged: root.schedulePostUpdateRefresh(1500)
  }

  FileView {
    path: root.homeDir + "/.local/share/flatpak/db"
    watchChanges: true
    preload: false
    printErrors: false
    onFileChanged: root.schedulePostUpdateRefresh(1500)
  }

  Timer {
    id: startupCheckTimer
    interval: 4000
    repeat: false
    onTriggered: {
      if (root.checking || lockWaitProc.running || postUpdateDebounceTimer.running) return
      var nowSec = Math.floor(Date.now() / 1000)
      if (root.checkedAtSec === 0 || root.totalUpdates > 0 || nowSec - root.checkedAtSec >= 60) {
        root.schedulePostUpdateRefresh(0)
      } else {
        root.startLockWait("probe")
      }
    }
  }

  Timer {
    id: postUpdateDebounceTimer
    interval: 1500
    repeat: false
    onTriggered: root.startLockWait("wait")
  }

  Timer {
    interval: root.checkIntervalMin * 60 * 1000
    running: true
    repeat: true
    onTriggered: root.refresh()
  }

  Process {
    id: lockWaitProc
    command: [
      "bash", "-c",
      "mode=\"$1\"; lock_path=\"${XDG_RUNTIME_DIR:-/tmp/omarchy-$UID}/omarchy-update.lock\"; " +
      "is_locked() { [[ -e /var/lib/pacman/db.lck ]] && return 0; " +
      "if [[ -f \"$lock_path\" && ! -L \"$lock_path\" ]]; then ! flock -n -s \"$lock_path\" true 2>/dev/null; return $?; fi; " +
      "return 1; }; " +
      "if [[ \"$mode\" == \"probe\" ]] && ! is_locked; then exit 1; fi; " +
      "if [[ -f \"$lock_path\" && ! -L \"$lock_path\" ]]; then flock -s -w 600 \"$lock_path\" true 2>/dev/null || true; fi; " +
      "waited=0; while [[ -e /var/lib/pacman/db.lck ]] && (( waited < 600 )); do sleep 1; waited=$((waited + 1)); done; exit 0",
      "_", root.lockWaitMode
    ]
    onExited: function(exitCode) {
      var shouldRefresh = (exitCode === 0 || root.lockWaitMode === "wait")
      root.lockWaitMode = "wait"
      if (shouldRefresh) root.refresh()
    }
  }

  Process {
    id: checkProc
    command: [root.checkScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyPayload(text)
    }
    onExited: {
      root.checking = false
      if (root.refreshPending) {
        root.refreshPending = false
        root.schedulePostUpdateRefresh(300)
      }
    }
  }

  implicitWidth: barButton.implicitWidth
  implicitHeight: barButton.implicitHeight

  // ---- Bar Widget Button ----
  BarIconButton {
    id: barButton
    anchors.fill: parent
    bar: root.bar
    slotSize: Style.bar.statusSlot
    text: "󰑐"
    active: root.totalUpdates > 0
    activeColor: root.accent
    tooltipText: root.totalUpdates > 0
      ? strings.tn("tooltip.waiting", root.totalUpdates).arg(root.totalUpdates)
      : strings.t("tooltip.upToDate")
    onPressed: function(button) {
      if (button === Qt.RightButton) root.runUpdateNow()
      else if (button === Qt.LeftButton) root.toggle()
    }

    // Trigger right-click / two-finger click on press instead of waiting for
    // WidgetButton's onClicked (release). Left-click still goes through Bar's
    // drag handler, and forwarded right-clicks via an open panel's dismissArea
    // still invoke barButton.onPressed above.
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.RightButton
      hoverEnabled: false
      enabled: barButton.interactive && barButton.pressable && !barButton.concealed
      onPressed: {
        barButton.heldButtons = Qt.RightButton
        barButton.hideOwnTooltip()
        root.runUpdateNow()
      }
      onReleased: barButton.heldButtons = Qt.NoButton
      onCanceled: barButton.heldButtons = Qt.NoButton
    }
  }

  // ---- Popup Update Center Panel ----
  KeyboardPanel {
    id: panel
    anchorItem: barButton
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: mainCol.implicitHeight

      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_R) {
          root.refresh()
          event.accepted = true
        }
      }

      Column {
        id: mainCol
        width: parent.width
        spacing: Style.space(12)

        // ---- Header ----
        Item {
          width: parent.width
          implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight, refreshBtn.implicitHeight)

          Text {
            id: heroIcon
            textFormat: Text.PlainText
            text: "󰑐"
            color: root.totalUpdates > 0 ? root.accent : root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.display
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
          }

          Column {
            id: heroLabels
            anchors.left: heroIcon.right
            anchors.leftMargin: Style.space(12)
            anchors.right: refreshBtn.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: strings.t("header.title")
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: root.checking
                ? strings.t("header.checking")
                : (root.totalUpdates > 0
                  ? strings.tn("header.waiting", root.totalUpdates).arg(root.totalUpdates)
                  : strings.t("header.upToDate"))
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 1.1
              elide: Text.ElideRight
            }
          }

          PanelActionButton {
            id: refreshBtn
            iconText: "󰑐"
            fontSize: Style.font.body
            foreground: root.checking ? root.accent : root.muted
            hoverColor: root.foreground
            fontFamily: root.fontFamily
            enabled: !root.checking
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            onClicked: root.refresh()

            RotationAnimator on rotation {
              from: 0
              to: 360
              duration: 900
              loops: Animation.Infinite
              running: root.checking && !Style.reduceMotion
              onRunningChanged: if (!running) refreshBtn.rotation = 0
            }
          }
        }

        // ---- Summary Timestamps ----
        Column {
          width: parent.width
          spacing: Style.space(4)

          Row {
            width: parent.width
            Text {
              textFormat: Text.PlainText
              text: strings.t("info.lastUpdated")
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Item { width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth); height: 1 }
            Text {
              textFormat: Text.PlainText
              text: root.formatAgo(root.lastUpdatedSec)
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          Row {
            width: parent.width
            Text {
              textFormat: Text.PlainText
              text: strings.t("info.nextReminder")
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Item { width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth); height: 1 }
            Text {
              textFormat: Text.PlainText
              text: root.formatNextReminder()
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        PanelSeparator {
          foreground: root.foreground
        }

        // ---- Pending Sources (scrollable when expanded) ----
        Flickable {
          id: pendingFlick
          width: parent.width
          readonly property real maxPendingH: Math.max(Style.space(120), panel.availableCardHeight - panel.verticalContentInset - Style.space(200))
          height: Math.min(pendingCol.implicitHeight, maxPendingH)
          contentWidth: width
          contentHeight: pendingCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          interactive: contentHeight > height

          ScrollBar.vertical: ScrollBar {
            policy: pendingFlick.contentHeight > pendingFlick.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
          }

          Column {
            id: pendingCol
            width: pendingFlick.width
            spacing: Style.space(8)

            Text {
              textFormat: Text.PlainText
              text: strings.t("section.pending")
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 1.0
            }

            Repeater {
              model: root.sources

              Column {
                id: sourceGroup
                required property var modelData
                readonly property string srcId: String(modelData.id || "")
                readonly property var items: root.asArray(modelData.items)
                readonly property int itemCount: items.length
                readonly property bool hasUpdates: itemCount > 0
                readonly property bool expanded: !!root.expandedMap[srcId]

                width: parent.width
                spacing: Style.space(4)

                Rectangle {
                  width: parent.width
                  height: Style.space(26)
                  radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(4)
                  color: srcMouse.containsMouse && sourceGroup.hasUpdates ? root.cardBg : "transparent"

                  Row {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(2)
                    anchors.rightMargin: Style.space(2)
                    spacing: Style.space(8)

                    Text {
                      width: Style.space(12)
                      textFormat: Text.PlainText
                      text: sourceGroup.hasUpdates ? (sourceGroup.expanded ? "▾" : "▸") : ""
                      color: root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Text {
                      textFormat: Text.PlainText
                      text: strings.t("source." + sourceGroup.srcId)
                      color: sourceGroup.hasUpdates ? root.foreground : root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      font.bold: sourceGroup.hasUpdates
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Item {
                      width: Math.max(0, parent.width - parent.children[0].width - parent.children[1].implicitWidth - countLabel.implicitWidth - parent.spacing * 3)
                      height: 1
                    }

                    Text {
                      id: countLabel
                      textFormat: Text.PlainText
                      text: sourceGroup.hasUpdates ? String(sourceGroup.itemCount) : strings.t("status.upToDate")
                      color: sourceGroup.hasUpdates ? root.foreground : root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      font.bold: sourceGroup.hasUpdates
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }

                  MouseArea {
                    id: srcMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: sourceGroup.hasUpdates
                    cursorShape: sourceGroup.hasUpdates ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.toggleExpanded(sourceGroup.srcId)
                  }
                }

                // Expanded package list
                Column {
                  visible: sourceGroup.hasUpdates && sourceGroup.expanded
                  width: parent.width - Style.space(20)
                  anchors.right: parent.right
                  spacing: Style.space(3)

                  Repeater {
                    model: sourceGroup.expanded ? sourceGroup.items.slice(0, 40) : []

                    Row {
                      required property var modelData
                      width: parent.width
                      spacing: Style.space(6)

                      Text {
                        textFormat: Text.PlainText
                        text: String(modelData.name || "")
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                        width: Math.max(40, parent.width - detailText.implicitWidth - parent.spacing)
                      }

                      Text {
                        id: detailText
                        textFormat: Text.PlainText
                        text: String(modelData.detail || "")
                        color: root.muted
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // ---- Footer ----
        Item {
          width: parent.width
          implicitHeight: Math.max(checkedLabel.implicitHeight, updateBtn.implicitHeight)

          Text {
            id: checkedLabel
            textFormat: Text.PlainText
            text: root.checking
              ? strings.t("footer.checking")
              : strings.t("footer.lastChecked").arg(root.formatCheckedTime(root.checkedAtSec))
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
          }

          Button {
            id: updateBtn
            iconText: "󰑐"
            text: strings.t("footer.updateNow")
            fontSize: Style.font.bodySmall
            foreground: root.foreground
            fontFamily: root.fontFamily
            bordered: true
            horizontalPadding: Style.space(12)
            verticalPadding: Style.space(6)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            onClicked: root.runUpdateNow()
          }
        }
      }
    }
  }
}
