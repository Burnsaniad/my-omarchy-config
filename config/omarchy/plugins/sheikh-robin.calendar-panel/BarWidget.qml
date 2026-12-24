import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "CalendarModel.js" as Model

BarWidget {
  id: root
  moduleName: "sheikh-robin.calendar-panel"

  readonly property string home: Quickshell.env("HOME")
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state")
  readonly property string barFont: bar ? bar.fontFamily : Style.font.family
  readonly property color barForeground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property color barDim: Util.alpha(barForeground, 0.56)
  readonly property color accentColor: (pluginSettings && pluginSettings.accentOverride)
    ? pluginSettings.accentOverride
    : Commons.Color.accent
  readonly property bool tooltipHovered: visible && !vertical && clockMa.containsMouse
  readonly property bool opened: calendarPanel.opened

  implicitWidth: clockBtnRow.implicitWidth + Style.space(10)
  implicitHeight: Style.space(22)

  property var pluginSettings: ({
    weekStartDay: "sunday",
    clock24h: false,
    icsPath: "",
    tasksPath: "",
    accentOverride: ""
  })

  FileView {
    id: settingsWatcher
    path: root.home + "/.config/omarchy/plugins/sheikh-robin.calendar-panel/settings.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        root.pluginSettings = JSON.parse(text())
      } catch (e) {}
    }
  }

  // Clock (minute-resolution display; 10s poll avoids 1Hz wakeups)
  property date currentDate: new Date()
  Timer {
    interval: 10000
    repeat: true
    running: true
    onTriggered: root.currentDate = new Date()
  }

  // Timer state
  property int timerSeconds: 0
  property bool timerRunning: false

  Timer {
    id: countdownTimer
    interval: 1000
    repeat: true
    running: root.timerRunning
    onTriggered: {
      if (root.timerSeconds > 0) {
        root.timerSeconds--
      } else {
        root.timerRunning = false
        timerDoneProcess.running = true
      }
    }
  }

  Process {
    id: timerDoneProcess
    command: ["notify-send", "-a", "Omarchy Timer", "Timer Completed!", "Your countdown timer has ended."]
  }

  function startTimer(seconds) {
    if (seconds <= 0) {
      root.timerRunning = false
      root.timerSeconds = 0
    } else {
      root.timerSeconds = seconds
      root.timerRunning = true
    }
  }

  // DND state
  property bool dndActive: false

  FileView {
    id: quietFile
    path: root.stateHome + "/omarchy/notifications/quiet.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var raw = text()
        root.dndActive = (raw && raw.trim()) ? !!JSON.parse(raw).dnd : false
      } catch (e) {
        root.dndActive = false
      }
    }
  }

  function toggleDnd() {
    var notifService = (root.bar && root.bar.shell && typeof root.bar.shell.firstPartyServiceFor === "function")
      ? root.bar.shell.firstPartyServiceFor("omarchy.notifications")
      : null
    if (notifService && typeof notifService.setDoNotDisturb === "function") {
      var nextDnd = !root.dndActive
      notifService.setDoNotDisturb(nextDnd)
      root.dndActive = nextDnd
      return
    }
    if (dndProcess.running) return
    var manageScript = root.home + "/.config/omarchy/plugins/sheikh-robin.notification-center/manage.py"
    dndProcess.command = ["python3", manageScript, "toggle-dnd"]
    dndProcess.running = true
    root.dndActive = !root.dndActive
  }

  Process {
    id: dndProcess
    command: ["true"]
  }

  function open(screenObj) {
    calendarPanel.open(screenObj || null)
  }

  function close() {
    calendarPanel.close()
  }

  function toggle(screenObj) {
    calendarPanel.toggle(screenObj || null)
  }

  CalendarPanel {
    id: calendarPanel
    bar: root.bar
    settings: root.pluginSettings
    timerSeconds: root.timerSeconds
    timerRunning: root.timerRunning
    dndActive: root.dndActive

    onStartTimerRequested: function(secs) { root.startTimer(secs) }
    onToggleDndRequested: function() { root.toggleDnd() }
  }

  ShellIpc {
    target: "sheikh-robin.calendar-panel"

    function toggle(): void { root.toggle(null) }
    function open(): void { root.open(null) }
    function close(): void { root.close() }
    function startTimer(seconds: int): void { root.startTimer(seconds) }
    function toggleDnd(): void { root.toggleDnd() }
  }

  RowLayout {
    id: clockBtnRow
    anchors.centerIn: parent
    spacing: 7

    Canvas {
      width: 13
      height: 13
      property color iconColor: root.accentColor
      onIconColorChanged: requestPaint()
      onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        ctx.strokeStyle = iconColor
        ctx.lineWidth = 1.2
        ctx.strokeRect(1, 2, 11, 9.5)
        ctx.beginPath()
        ctx.moveTo(1, 5)
        ctx.lineTo(12, 5)
        ctx.stroke()
        ctx.beginPath()
        ctx.moveTo(3.5, 0.5)
        ctx.lineTo(3.5, 3)
        ctx.moveTo(9.5, 0.5)
        ctx.lineTo(9.5, 3)
        ctx.stroke()
      }
    }

    Text {
      textFormat: Text.PlainText
      font.family: root.barFont
      font.pixelSize: 11
      color: Util.alpha(root.barForeground, 0.78)
      text: Model.formatBarDate(root.currentDate)
    }

    Text {
      textFormat: Text.PlainText
      font.family: root.barFont
      font.pixelSize: 11
      color: root.barDim
      text: "·"
    }

    Text {
      textFormat: Text.PlainText
      font.family: root.barFont
      font.pixelSize: 11
      font.bold: true
      color: root.barForeground
      text: Model.formatClockTime(root.currentDate, root.pluginSettings.clock24h)
    }

    Rectangle {
      visible: root.timerRunning
      height: 18
      width: timerText.implicitWidth + 8
      radius: 2
      color: root.accentColor

      Text {
        id: timerText
        anchors.centerIn: parent
        textFormat: Text.PlainText
        font.family: root.barFont
        font.pixelSize: 10
        font.bold: true
        color: Commons.Color.background
        text: "⏱ " + Model.formatTimerSeconds(root.timerSeconds)
      }
    }
  }

  MouseArea {
    id: clockMa
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onEntered: if (root.bar && typeof root.bar.showTooltip === "function") root.bar.showTooltip(root, "Calendar & Tasks (Click) · Toggle 12h/24h (Right-click)")
    onExited: if (root.bar && typeof root.bar.hideTooltip === "function") root.bar.hideTooltip(root)
    onClicked: function(mouse) {
      if (root.bar && typeof root.bar.hideTooltip === "function") root.bar.hideTooltip(root)
      if (mouse.button === Qt.RightButton) {
        var updated = Object.assign({}, root.pluginSettings, { clock24h: !root.pluginSettings.clock24h })
        root.pluginSettings = updated
      } else {
        root.toggle(null)
      }
    }
  }
}
