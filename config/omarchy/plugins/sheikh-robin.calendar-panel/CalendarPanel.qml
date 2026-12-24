pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "CalendarModel.js" as Model

PanelWindow {
  id: panelWindow

  property bool opened: false
  property var bar: null
  property var targetScreen: null
  property var settings: ({})

  readonly property string home: Quickshell.env("HOME")
  readonly property string dataHome: Quickshell.env("XDG_DATA_HOME") || (home + "/.local/share")
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state")
  readonly property string pluginDir: home + "/.config/omarchy/plugins/sheikh-robin.calendar-panel"
  readonly property string manageScript: pluginDir + "/manage.py"
  readonly property string settingsFilePath: pluginDir + "/settings.json"
  readonly property string defaultLocalIcsPath: dataHome + "/omarchy/calendar/events.ics"
  readonly property string defaultTasksPath: dataHome + "/omarchy/calendar/tasks.json"

  // Track theme colors from Commons.Color with dark-green fallbacks
  readonly property color themeBg: Commons.Color.background ? Commons.Color.background : "#0b1a14"
  readonly property color themeFg: Commons.Color.foreground ? Commons.Color.foreground : "#e6f4ec"
  readonly property color themeMuted: Commons.Color.muted ? Commons.Color.muted : "#7f9a8c"
  readonly property color themeAccent: (settings && settings.accentOverride)
    ? settings.accentOverride
    : (Commons.Color.accent ? Commons.Color.accent : "#8fe3b8")

  readonly property color colorPanelBg: Qt.rgba(themeBg.r, themeBg.g, themeBg.b, 0.95)
  readonly property color colorBorderNormal: Qt.rgba(themeAccent.r, themeAccent.g, themeAccent.b, 0.28)
  readonly property color colorBorderAccent: (settings && settings.accentOverride)
    ? settings.accentOverride
    : (Commons.Color.popups && Commons.Color.popups.border ? Commons.Color.popups.border : Qt.rgba(themeAccent.r, themeAccent.g, themeAccent.b, 0.75))
  readonly property color colorPrimaryText: themeFg
  readonly property color colorSecondaryText: Qt.rgba(themeFg.r, themeFg.g, themeFg.b, 0.68)
  readonly property color colorDimText: themeMuted
  readonly property color colorOtherMonth: Qt.rgba(themeFg.r, themeFg.g, themeFg.b, 0.42)
  readonly property color colorWeekend: Qt.tint(themeFg, Qt.rgba(themeAccent.r, themeAccent.g, themeAccent.b, 0.45))
  readonly property color colorAccentMint: themeAccent
  readonly property color colorTextOnAccent: themeBg
  readonly property color colorEventDot: "#f2b45a"
  readonly property color colorEventSecondary: "#6fa8dc"
  readonly property color colorSurface: Qt.lighter(themeBg, 1.3)
  readonly property color colorSurfaceHover: Qt.lighter(themeBg, 1.7)
  readonly property color colorButtonBorder: Qt.rgba(themeAccent.r, themeAccent.g, themeAccent.b, 0.36)
  readonly property color colorCardBg: Qt.lighter(themeBg, 1.2)
  readonly property color colorInputBg: Qt.darker(themeBg, 1.25)

  readonly property string fontFamily: Style.font.family || "JetBrains Mono, monospace"

  // State
  property date today: new Date()
  property int viewYear: today.getFullYear()
  property int viewMonth: today.getMonth() // 0-11
  property string selectedDateKey: Model.keyForDate(today)
  property var localEventsMap: ({})
  readonly property var eventsMap: localEventsMap
  property var tasksList: []
  readonly property var taskDates: Model.taskDatesMap(tasksList)
  property string statusHint: ""
  property real wheelAccum: 0
  property string rightMode: "agenda" // "agenda" | "all-tasks" | "new-event"
  property string taskFilterMode: "all" // "all" | "active" | "done"
  property string newItemKind: "task" // "task" | "event"
  property string newTaskPriority: "normal" // "low" | "normal" | "high"

  readonly property string activeLocalIcsPath: (settings && settings.icsPath && String(settings.icsPath).trim() !== "")
    ? String(settings.icsPath).trim()
    : defaultLocalIcsPath

  readonly property string activeTasksPath: (settings && settings.tasksPath && String(settings.tasksPath).trim() !== "")
    ? String(settings.tasksPath).trim()
    : defaultTasksPath

  // Track whether any text input is focused so letter shortcuts don't hijack typing
  readonly property bool isInputActive: titleInput.activeFocus || dueDateInput.activeFocus || startInput.activeFocus || endInput.activeFocus

  // Timer & Focus wiring
  property int timerSeconds: 0
  property bool timerRunning: false
  property bool dndActive: false

  signal startTimerRequested(int seconds)
  signal toggleDndRequested()
  signal closeRequested()

  function resolveFocusedScreen() {
    var focused = Hyprland.focusedMonitor
    if (focused && focused.name) {
      var screens = Quickshell.screens
      for (var i = 0; i < screens.length; i++) {
        if (screens[i].name === focused.name) return screens[i]
      }
    }
    return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
  }

  function showHint(msg) {
    statusHint = String(msg || "")
    hintResetTimer.restart()
  }

  function open(preferredScreen) {
    if (preferredScreen) targetScreen = preferredScreen
    else if (!targetScreen) targetScreen = resolveFocusedScreen()

    today = new Date()
    viewYear = today.getFullYear()
    viewMonth = today.getMonth()
    selectedDateKey = Model.keyForDate(today)
    rightMode = "agenda"
    statusHint = ""
    loadEvents()
    if (bar && typeof bar.requestPopout === "function") {
      bar.requestPopout(panelWindow)
    }
    opened = true
    Qt.callLater(function() { keyHandler.forceActiveFocus() })
  }

  function close() {
    opened = false
    rightMode = "agenda"
    statusHint = ""
    if (bar && typeof bar.releasePopout === "function") {
      bar.releasePopout(panelWindow)
    }
    closeRequested()
  }

  function closeForPopoutSwitch() {
    opened = false
    rightMode = "agenda"
    statusHint = ""
  }

  function toggle(preferredScreen) {
    if (opened) close()
    else open(preferredScreen)
  }

  function goToToday() {
    today = new Date()
    viewYear = today.getFullYear()
    viewMonth = today.getMonth()
    selectedDateKey = Model.keyForDate(today)
  }

  function prevMonth() {
    var step = Model.stepMonth(viewYear, viewMonth, -1)
    viewYear = step.year
    viewMonth = step.month
  }

  function nextMonth() {
    var step = Model.stepMonth(viewYear, viewMonth, 1)
    viewYear = step.year
    viewMonth = step.month
  }

  function selectDate(key) {
    selectedDateKey = key
  }

  function openNewEventForm(defaultKind) {
    newItemKind = (defaultKind === "event") ? "event" : "task"
    newTaskPriority = "normal"
    titleInput.text = ""
    dueDateInput.text = selectedDateKey
    startInput.text = ""
    endInput.text = ""
    rightMode = "new-event"
    Qt.callLater(function() { titleInput.forceActiveFocus() })
  }

  function toggleAllTasksView() {
    if (rightMode === "all-tasks") {
      cancelSubMode()
    } else {
      rightMode = "all-tasks"
      Qt.callLater(function() { keyHandler.forceActiveFocus() })
    }
  }

  function cancelSubMode() {
    rightMode = "agenda"
    Qt.callLater(function() { keyHandler.forceActiveFocus() })
  }

  function saveNewItem() {
    var t = titleInput.text.trim()
    if (!t) {
      showHint("Please enter a title")
      return
    }
    var targetDate = dueDateInput.text.trim() || selectedDateKey
    if (newItemKind === "event") {
      if (addEventProc.running) return
      addEventProc.command = [
        "python3", manageScript, "add-event",
        targetDate, t, startInput.text.trim(), endInput.text.trim(), activeLocalIcsPath
      ]
      addEventProc.running = true
    } else {
      if (addTaskProc.running) return
      addTaskProc.command = [
        "python3", manageScript, "add-task",
        targetDate, t, startInput.text.trim(), newTaskPriority, activeTasksPath
      ]
      addTaskProc.running = true
    }
  }

  function toggleTask(taskId) {
    if (!taskId || toggleTaskProc.running) return
    toggleTaskProc.command = ["python3", manageScript, "toggle-task", taskId, activeTasksPath]
    toggleTaskProc.running = true
  }

  function moveTaskToToday(taskId) {
    if (!taskId || setTaskDateProc.running) return
    setTaskDateProc.command = ["python3", manageScript, "set-task-date", taskId, todayKey, activeTasksPath]
    setTaskDateProc.running = true
  }

  function deleteTask(taskId) {
    if (!taskId || deleteTaskProc.running) return
    deleteTaskProc.command = ["python3", manageScript, "delete-task", taskId, activeTasksPath]
    deleteTaskProc.running = true
  }

  function clearDoneTasks() {
    if (clearDoneProc.running) return
    clearDoneProc.command = ["python3", manageScript, "clear-done-tasks", activeTasksPath]
    clearDoneProc.running = true
  }

  function deleteLocalEvent(uid) {
    if (!uid || deleteEventProc.running) return
    deleteEventProc.command = ["python3", manageScript, "delete-event", uid, activeLocalIcsPath]
    deleteEventProc.running = true
  }

  function triggerNewEvent() {
    openNewEventForm("task")
  }

  function toggleFocus() {
    toggleDndRequested()
  }

  function startOrResetTimer() {
    if (timerRunning) startTimerRequested(0)
    else startTimerRequested(1500)
  }

  function loadEvents() {
    localIcsFile.reload()
    tasksFile.reload()
  }

  function reparseLocal() {
    var is24h = !!(settings && settings.clock24h)
    localEventsMap = Model.parseIcs(localIcsFile.text(), {
      color: colorEventDot,
      source: "local",
      is24h: is24h
    })
  }

  function reparseTasks() {
    tasksList = Model.parseTasksJson(tasksFile.text())
  }

  onSettingsChanged: {
    reparseLocal()
    reparseTasks()
  }

  FileView {
    id: localIcsFile
    path: panelWindow.activeLocalIcsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: panelWindow.reparseLocal()
    onLoadFailed: panelWindow.localEventsMap = ({})
  }

  FileView {
    id: tasksFile
    path: panelWindow.activeTasksPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: panelWindow.reparseTasks()
    onLoadFailed: panelWindow.tasksList = []
  }

  Process {
    id: addEventProc
    stderr: StdioCollector {
      onStreamFinished: {
        if (text && text.trim()) {
          try {
            var errObj = JSON.parse(text.trim())
            if (errObj.error) panelWindow.showHint(errObj.error)
          } catch (e) {}
        }
      }
    }
    onExited: function(code) {
      if (code === 0) {
        localIcsFile.reload()
        panelWindow.rightMode = "agenda"
        panelWindow.showHint("Event saved")
        Qt.callLater(function() { keyHandler.forceActiveFocus() })
      }
    }
  }

  Process {
    id: deleteEventProc
    onExited: function(code) {
      if (code === 0) {
        localIcsFile.reload()
        panelWindow.showHint("Event removed")
      }
    }
  }

  Process {
    id: addTaskProc
    stderr: StdioCollector {
      onStreamFinished: {
        if (text && text.trim()) {
          try {
            var errObj = JSON.parse(text.trim())
            if (errObj.error) panelWindow.showHint(errObj.error)
          } catch (e) {}
        }
      }
    }
    onExited: function(code) {
      if (code === 0) {
        tasksFile.reload()
        panelWindow.rightMode = "agenda"
        panelWindow.showHint("Task saved")
        Qt.callLater(function() { keyHandler.forceActiveFocus() })
      }
    }
  }

  Process {
    id: toggleTaskProc
    onExited: function(code) {
      if (code === 0) tasksFile.reload()
    }
  }

  Process {
    id: setTaskDateProc
    onExited: function(code) {
      if (code === 0) {
        tasksFile.reload()
        panelWindow.showHint("Moved to Today")
      }
    }
  }

  Process {
    id: deleteTaskProc
    onExited: function(code) {
      if (code === 0) {
        tasksFile.reload()
        panelWindow.showHint("Task removed")
      }
    }
  }

  Process {
    id: clearDoneProc
    onExited: function(code) {
      if (code === 0) {
        tasksFile.reload()
        panelWindow.showHint("Cleared completed tasks")
      }
    }
  }

  Timer {
    id: hintResetTimer
    interval: 3500
    repeat: false
    onTriggered: panelWindow.statusHint = ""
  }

  // Derived properties
  readonly property string todayKey: Model.keyForDate(today)
  readonly property int weekStartDay: Model.normalizedWeekStart(settings && settings.weekStartDay ? settings.weekStartDay : 0)
  readonly property string tomorrowKey: {
    var tom = new Date(today.getTime() + 86400000)
    return Model.keyForDate(tom)
  }

  readonly property var weekdayHeaders: {
    var order = Model.weekdayOrder(weekStartDay)
    var headers = []
    for (var i = 0; i < order.length; i++) {
      headers.push(Model.WEEKDAY_NAMES_SHORT[order[i]])
    }
    return headers
  }

  readonly property var weeks: Model.monthGrid(viewYear, viewMonth, weekStartDay, todayKey, eventsMap)

  readonly property int dayNum: Model.dayOfYear(today.getFullYear(), today.getMonth(), today.getDate())
  readonly property int daysLeft: Model.daysRemaining(today.getFullYear(), today.getMonth(), today.getDate())
  readonly property real yrProgress: Model.yearProgress(today.getFullYear(), today.getMonth(), today.getDate())

  // Window properties
  screen: targetScreen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "omarchy-calendar-panel"
  WlrLayershell.keyboardFocus: opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
  visible: opened || card.opacity > 0

  // Outside click dismiss scrim
  MouseArea {
    anchors.fill: parent
    onClicked: panelWindow.close()
  }

  // Keyboard handler (respects text input focus!)
  Item {
    id: keyHandler
    anchors.fill: parent
    focus: panelWindow.opened

    Keys.onEscapePressed: function(event) {
      if (panelWindow.rightMode !== "agenda") {
        panelWindow.cancelSubMode()
      } else {
        panelWindow.close()
      }
      event.accepted = true
    }
    Keys.onLeftPressed: function(event) {
      if (!panelWindow.isInputActive) {
        panelWindow.prevMonth()
        event.accepted = true
      }
    }
    Keys.onRightPressed: function(event) {
      if (!panelWindow.isInputActive) {
        panelWindow.nextMonth()
        event.accepted = true
      }
    }
    Keys.onBackPressed: function(event) {
      panelWindow.close()
      event.accepted = true
    }

    Keys.onPressed: function(event) {
      if (panelWindow.isInputActive) return
      if (event.key === Qt.Key_T) {
        panelWindow.goToToday()
        event.accepted = true
      } else if (event.key === Qt.Key_N) {
        panelWindow.openNewEventForm("task")
        event.accepted = true
      } else if (event.key === Qt.Key_A) {
        panelWindow.toggleAllTasksView()
        event.accepted = true
      } else if (event.key === Qt.Key_Escape) {
        if (panelWindow.rightMode !== "agenda") panelWindow.cancelSubMode()
        else panelWindow.close()
        event.accepted = true
      }
    }
  }

  // Central Card (2px max radius)
  Rectangle {
    id: card
    anchors.horizontalCenter: parent.horizontalCenter
    y: 44
    width: Math.min(880, parent.width - 32)
    height: mainLayout.implicitHeight + 48
    radius: 2
    color: panelWindow.colorPanelBg
    border.width: 1
    border.color: panelWindow.colorBorderAccent
    clip: true

    MouseArea {
      anchors.fill: parent
      onClicked: function(mouse) { mouse.accepted = true }
    }

    Rectangle {
      anchors.fill: parent
      anchors.margins: -1
      radius: 2
      color: "transparent"
      border.width: 1
      border.color: Qt.rgba(0, 0, 0, 0.5)
      z: -1
    }

    opacity: panelWindow.opened ? 1 : 0
    transform: Translate {
      y: panelWindow.opened ? 0 : -10
      Behavior on y {
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }
    }
    Behavior on opacity {
      NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
    }

    ColumnLayout {
      id: mainLayout
      anchors.top: parent.top
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.leftMargin: 32
      anchors.rightMargin: 32
      anchors.topMargin: 28
      spacing: 18

      // ==========================================
      // 1. HEADER ROW
      // ==========================================
      RowLayout {
        Layout.fillWidth: true
        spacing: 16

        Rectangle {
          width: 44
          height: 44
          radius: 2
          color: panelWindow.colorSurface
          border.width: 1
          border.color: panelWindow.colorBorderAccent

          Canvas {
            id: calIconCanvas
            anchors.centerIn: parent
            width: 24
            height: 24
            property color iconColor: panelWindow.colorAccentMint
            onIconColorChanged: requestPaint()
            onPaint: {
              var ctx = getContext("2d")
              ctx.reset()
              ctx.strokeStyle = iconColor
              ctx.lineWidth = 1.8
              ctx.lineJoin = "miter"
              ctx.lineCap = "square"

              ctx.strokeRect(3, 5, 18, 16)
              ctx.beginPath()
              ctx.moveTo(3, 10)
              ctx.lineTo(21, 10)
              ctx.stroke()
              ctx.beginPath()
              ctx.moveTo(7, 2)
              ctx.lineTo(7, 6)
              ctx.moveTo(17, 2)
              ctx.lineTo(17, 6)
              ctx.stroke()
              ctx.fillStyle = iconColor
              ctx.fillRect(7, 13, 2, 2)
              ctx.fillRect(11, 13, 2, 2)
              ctx.fillRect(15, 13, 2, 2)
              ctx.fillRect(7, 17, 2, 2)
              ctx.fillRect(11, 17, 2, 2)
            }
          }
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: 2

          Text {
            textFormat: Text.PlainText
            font.family: panelWindow.fontFamily
            font.pixelSize: 12
            font.bold: true
            font.letterSpacing: 1.68
            color: panelWindow.colorSecondaryText
            text: Model.formatHeaderAbove(panelWindow.today)
          }

          Text {
            textFormat: Text.PlainText
            font.family: panelWindow.fontFamily
            font.pixelSize: 34
            font.bold: true
            color: panelWindow.colorPrimaryText
            text: Model.formatHeaderDate(panelWindow.today)
          }
        }

        // Right navigation + All Tasks toggle buttons (44px tall, radius 2)
        RowLayout {
          spacing: 6

          Rectangle {
            id: prevBtn
            Accessible.name: "Previous month"
            activeFocusOnTab: true
            width: 44
            height: 44
            radius: 2
            color: prevMa.containsMouse ? panelWindow.colorSurfaceHover : panelWindow.colorSurface
            border.width: activeFocus ? 2 : 1
            border.color: (activeFocus || prevMa.containsMouse) ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

            Keys.onReturnPressed: panelWindow.prevMonth()
            Keys.onSpacePressed: panelWindow.prevMonth()

            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              font.family: panelWindow.fontFamily
              font.pixelSize: 18
              font.bold: true
              color: panelWindow.colorPrimaryText
              text: "‹"
            }
            MouseArea {
              id: prevMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: panelWindow.prevMonth()
            }
          }

          Rectangle {
            id: todayBtn
            Accessible.name: "Jump to today"
            activeFocusOnTab: true
            width: 76
            height: 44
            radius: 2
            color: todayMa.containsMouse ? panelWindow.colorSurfaceHover : panelWindow.colorSurface
            border.width: activeFocus ? 2 : 1
            border.color: (activeFocus || todayMa.containsMouse) ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

            Keys.onReturnPressed: panelWindow.goToToday()
            Keys.onSpacePressed: panelWindow.goToToday()

            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              font.family: panelWindow.fontFamily
              font.pixelSize: 13
              font.bold: true
              color: panelWindow.colorPrimaryText
              text: "Today"
            }
            MouseArea {
              id: todayMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: panelWindow.goToToday()
            }
          }

          Rectangle {
            id: nextBtn
            Accessible.name: "Next month"
            activeFocusOnTab: true
            width: 44
            height: 44
            radius: 2
            color: nextMa.containsMouse ? panelWindow.colorSurfaceHover : panelWindow.colorSurface
            border.width: activeFocus ? 2 : 1
            border.color: (activeFocus || nextMa.containsMouse) ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

            Keys.onReturnPressed: panelWindow.nextMonth()
            Keys.onSpacePressed: panelWindow.nextMonth()

            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              font.family: panelWindow.fontFamily
              font.pixelSize: 18
              font.bold: true
              color: panelWindow.colorPrimaryText
              text: "›"
            }
            MouseArea {
              id: nextMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: panelWindow.nextMonth()
            }
          }

          // All Tasks Toggle Button (Past / Present / Future)
          Rectangle {
            id: allTasksToggleBtn
            Accessible.name: "Toggle all tasks"
            activeFocusOnTab: true
            height: 44
            width: allTasksRow.implicitWidth + 20
            radius: 2
            readonly property var taskCounts: Model.groupTasksByBucket(panelWindow.tasksList, panelWindow.todayKey, "all").counts
            color: allTasksMa.containsMouse ? panelWindow.colorSurfaceHover : (panelWindow.rightMode === "all-tasks" ? panelWindow.colorAccentMint : panelWindow.colorSurface)
            border.width: activeFocus ? 2 : 1
            border.color: (activeFocus || allTasksMa.containsMouse) ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

            Keys.onReturnPressed: panelWindow.toggleAllTasksView()

            RowLayout {
              id: allTasksRow
              anchors.centerIn: parent
              spacing: 6

              Text {
                textFormat: Text.PlainText
                font.family: panelWindow.fontFamily
                font.pixelSize: 13
                font.bold: true
                color: panelWindow.rightMode === "all-tasks" ? panelWindow.colorTextOnAccent : panelWindow.colorPrimaryText
                text: "☑ Tasks" + (allTasksToggleBtn.taskCounts.active > 0 ? (" (" + allTasksToggleBtn.taskCounts.active + ")") : "")
              }
            }
            MouseArea {
              id: allTasksMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: panelWindow.toggleAllTasksView()
            }
          }
        }
      }

      // ==========================================
      // 2. YEAR PROGRESS ROW
      // ==========================================
      RowLayout {
        Layout.fillWidth: true
        spacing: 14

        Text {
          textFormat: Text.PlainText
          font.family: panelWindow.fontFamily
          font.pixelSize: 13
          font.bold: true
          color: panelWindow.colorSecondaryText
          text: String(panelWindow.today.getFullYear())
        }

        Rectangle {
          Layout.fillWidth: true
          height: 6
          radius: 2
          color: panelWindow.colorSurface

          Rectangle {
            height: parent.height
            width: parent.width * panelWindow.yrProgress
            radius: 2
            color: panelWindow.colorAccentMint
          }
        }

        Text {
          textFormat: Text.PlainText
          font.family: panelWindow.fontFamily
          font.pixelSize: 12
          font.bold: true
          color: panelWindow.colorSecondaryText
          text: "Day " + panelWindow.dayNum + " · " + panelWindow.daysLeft + " left"
        }
      }

      // Status hint banner
      Rectangle {
        Layout.fillWidth: true
        height: panelWindow.statusHint !== "" ? 28 : 0
        visible: panelWindow.statusHint !== ""
        radius: 2
        color: panelWindow.colorSurface
        border.width: 1
        border.color: panelWindow.colorBorderAccent
        clip: true

        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          font.family: panelWindow.fontFamily
          font.pixelSize: 12
          color: panelWindow.colorAccentMint
          text: panelWindow.statusHint
        }
      }

      // ==========================================
      // 3. BODY (TWO COLUMNS, 32px GAP)
      // ==========================================
      RowLayout {
        Layout.fillWidth: true
        spacing: 32

        // ------------------------------------------
        // LEFT COLUMN (MONTH GRID)
        // ------------------------------------------
        ColumnLayout {
          Layout.fillWidth: true
          spacing: 6

          RowLayout {
            Layout.fillWidth: true
            Text {
              textFormat: Text.PlainText
              font.family: panelWindow.fontFamily
              font.pixelSize: 16
              font.bold: true
              color: panelWindow.colorPrimaryText
              text: Model.MONTH_NAMES_FULL[panelWindow.viewMonth] + " " + panelWindow.viewYear
            }
            Item { Layout.fillWidth: true }
          }

          Item {
            Layout.fillWidth: true
            implicitWidth: monthGridCol.implicitWidth
            implicitHeight: monthGridCol.implicitHeight

            WheelHandler {
              onWheel: function(event) {
                var wheel = Util.wheelSteps(panelWindow.wheelAccum, event.angleDelta.y)
                panelWindow.wheelAccum = wheel.remainder
                if (wheel.steps > 0) panelWindow.prevMonth()
                else if (wheel.steps < 0) panelWindow.nextMonth()
              }
            }

            Column {
              id: monthGridCol
              width: parent.width
              spacing: 3

              Row {
                spacing: 4
                Rectangle {
                  width: 32
                  height: 24
                  color: "transparent"
                  Rectangle {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: 1
                    color: panelWindow.colorBorderNormal
                  }
                  Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 11
                    font.bold: true
                    color: panelWindow.colorDimText
                    text: "W"
                  }
                }

                Repeater {
                  model: panelWindow.weekdayHeaders
                  delegate: Item {
                    required property var modelData
                    width: 62
                    height: 24
                    Text {
                      textFormat: Text.PlainText
                      anchors.centerIn: parent
                      font.family: panelWindow.fontFamily
                      font.pixelSize: 11
                      font.bold: true
                      font.letterSpacing: 1.0
                      color: (modelData === "SUN" || modelData === "SAT") ? panelWindow.colorWeekend : panelWindow.colorSecondaryText
                      text: modelData
                    }
                  }
                }
              }

              Repeater {
                id: weekRepeater
                model: panelWindow.weeks
                delegate: Row {
                  id: weekRow
                  required property var modelData
                  spacing: 4

                  Rectangle {
                    width: 32
                    height: 44
                    color: "transparent"
                    Rectangle {
                      anchors.right: parent.right
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      width: 1
                      color: panelWindow.colorBorderNormal
                    }
                    Text {
                      textFormat: Text.PlainText
                      anchors.centerIn: parent
                      font.family: panelWindow.fontFamily
                      font.pixelSize: 12
                      font.bold: true
                      color: panelWindow.colorDimText
                      text: String(weekRow.modelData.week)
                    }
                  }

                  Repeater {
                    model: weekRow.modelData.days
                    delegate: Rectangle {
                      id: dayCell
                      required property var modelData
                      activeFocusOnTab: true
                      Accessible.name: modelData.key
                      width: 62
                      height: 44
                      radius: 2

                      readonly property bool isToday: modelData.today
                      readonly property bool isSelected: modelData.key === panelWindow.selectedDateKey
                      readonly property bool inMonth: modelData.inMonth
                      readonly property bool isWeekend: modelData.weekend
                      readonly property bool hasEvents: modelData.hasEvents
                      readonly property var dayTaskInfo: panelWindow.taskDates[modelData.key] || null
                      readonly property bool hasPendingTasks: !!(dayTaskInfo && dayTaskInfo.pending > 0)

                      color: isToday
                        ? panelWindow.colorAccentMint
                        : (cellMa.containsMouse
                           ? panelWindow.colorSurfaceHover
                           : (isSelected ? panelWindow.colorSurface : "transparent"))

                      border.width: activeFocus ? 2 : (isSelected && !isToday ? 1 : 0)
                      border.color: panelWindow.colorBorderAccent

                      Keys.onReturnPressed: panelWindow.selectDate(dayCell.modelData.key)
                      Keys.onSpacePressed: panelWindow.selectDate(dayCell.modelData.key)

                      Text {
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 14
                        font.bold: dayCell.isToday || dayCell.isSelected
                        color: dayCell.isToday
                          ? panelWindow.colorTextOnAccent
                          : (!dayCell.inMonth
                             ? panelWindow.colorOtherMonth
                             : (dayCell.isWeekend ? panelWindow.colorWeekend : panelWindow.colorPrimaryText))
                        text: String(dayCell.modelData.day)
                      }

                      // Event & Task indicator dots (radius <= 2)
                      Row {
                        visible: dayCell.hasEvents || dayCell.hasPendingTasks
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 3

                        Rectangle {
                          visible: dayCell.hasPendingTasks
                          width: 4
                          height: 4
                          radius: 2
                          color: dayCell.isToday ? panelWindow.colorTextOnAccent : panelWindow.colorAccentMint
                        }

                        Rectangle {
                          visible: dayCell.hasEvents
                          width: 4
                          height: 4
                          radius: 2
                          color: dayCell.isToday ? panelWindow.colorTextOnAccent : panelWindow.colorEventDot
                        }
                      }

                      MouseArea {
                        id: cellMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panelWindow.selectDate(dayCell.modelData.key)
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // ------------------------------------------
        // RIGHT COLUMN (270px AGENDA / NEW EVENT / SETTINGS)
        // ------------------------------------------
        ColumnLayout {
          Layout.preferredWidth: 270
          Layout.maximumWidth: 270
          Layout.minimumWidth: 270
          Layout.fillHeight: true
          spacing: 12

          // ==========================================
          // MODE A: AGENDA VIEW
          // ==========================================
          Flickable {
            visible: panelWindow.rightMode === "agenda"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 240
            contentWidth: width
            contentHeight: agendaColumn.implicitHeight
            clip: true

            ColumnLayout {
              id: agendaColumn
              width: parent.width
              spacing: 8

              readonly property bool isDefaultDay: panelWindow.selectedDateKey === panelWindow.todayKey
              readonly property var todayEvents: panelWindow.eventsMap[panelWindow.todayKey] || []
              readonly property var tomorrowEvents: panelWindow.eventsMap[panelWindow.tomorrowKey] || []
              readonly property var selectedEvents: panelWindow.eventsMap[panelWindow.selectedDateKey] || []
              readonly property var selectedTasks: Model.tasksForDate(panelWindow.tasksList, panelWindow.selectedDateKey)

              // Selected date's tasks (always shown when tasks exist for that date)
              ColumnLayout {
                Layout.fillWidth: true
                spacing: 6
                visible: agendaColumn.selectedTasks.length > 0

                Text {
                  textFormat: Text.PlainText
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  font.bold: true
                  font.letterSpacing: 1.2
                  color: panelWindow.colorAccentMint
                  text: "TASKS · " + (agendaColumn.isDefaultDay ? "TODAY" : panelWindow.selectedDateKey)
                }

                Repeater {
                  model: agendaColumn.selectedTasks
                  delegate: Rectangle {
                    id: agTaskCard
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: agTaskRow.implicitHeight + 12
                    radius: 2
                    color: panelWindow.colorCardBg
                    border.width: 1
                    border.color: panelWindow.colorButtonBorder
                    opacity: modelData.done ? 0.6 : 1.0

                    Rectangle {
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      width: 3
                      color: agTaskCard.modelData.priority === "high" ? "#e5626f"
                        : (agTaskCard.modelData.priority === "low" ? panelWindow.colorDimText : panelWindow.colorAccentMint)
                    }

                    RowLayout {
                      id: agTaskRow
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      anchors.leftMargin: 10
                      anchors.rightMargin: 8
                      spacing: 8

                      Rectangle {
                        width: 16
                        height: 16
                        radius: 2
                        color: agTaskCard.modelData.done ? panelWindow.colorAccentMint : "transparent"
                        border.width: 1
                        border.color: agTaskCard.modelData.done ? panelWindow.colorAccentMint : panelWindow.colorSecondaryText

                        Text {
                          anchors.centerIn: parent
                          textFormat: Text.PlainText
                          font.family: panelWindow.fontFamily
                          font.pixelSize: 11
                          font.bold: true
                          color: panelWindow.colorTextOnAccent
                          visible: agTaskCard.modelData.done
                          text: "✓"
                        }

                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: panelWindow.toggleTask(agTaskCard.modelData.id)
                        }
                      }

                      ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                          Layout.fillWidth: true
                          textFormat: Text.PlainText
                          font.family: panelWindow.fontFamily
                          font.pixelSize: 12
                          font.bold: !agTaskCard.modelData.done
                          font.strikeout: agTaskCard.modelData.done
                          color: panelWindow.colorPrimaryText
                          text: agTaskCard.modelData.title
                          elide: Text.ElideRight
                        }

                        Text {
                          visible: !!agTaskCard.modelData.time
                          textFormat: Text.PlainText
                          font.family: panelWindow.fontFamily
                          font.pixelSize: 10
                          color: panelWindow.colorSecondaryText
                          text: agTaskCard.modelData.time
                        }
                      }

                      Rectangle {
                        width: 18
                        height: 18
                        radius: 2
                        color: agTaskDelMa.containsMouse ? panelWindow.colorSurfaceHover : "transparent"

                        Text {
                          anchors.centerIn: parent
                          textFormat: Text.PlainText
                          font.family: panelWindow.fontFamily
                          font.pixelSize: 11
                          color: panelWindow.colorDimText
                          text: "×"
                        }

                        MouseArea {
                          id: agTaskDelMa
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: panelWindow.deleteTask(agTaskCard.modelData.id)
                        }
                      }
                    }
                  }
                }
              }

              // Selected day (not today)
              ColumnLayout {
                Layout.fillWidth: true
                spacing: 8
                visible: !agendaColumn.isDefaultDay

                Text {
                  textFormat: Text.PlainText
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  font.bold: true
                  font.letterSpacing: 1.2
                  color: panelWindow.colorSecondaryText
                  text: "AGENDA · " + panelWindow.selectedDateKey
                }

                Rectangle {
                  Layout.fillWidth: true
                  height: 74
                  visible: agendaColumn.selectedEvents.length === 0
                  radius: 2
                  color: panelWindow.colorCardBg
                  border.width: 1
                  border.color: panelWindow.colorButtonBorder

                  Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 12
                    font.bold: true
                    color: panelWindow.colorSecondaryText
                    text: "No events"
                  }
                }

                Repeater {
                  model: agendaColumn.selectedEvents
                  delegate: Rectangle {
                    id: selCard
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: selCardContent.implicitHeight + 16
                    radius: 2
                    color: panelWindow.colorCardBg
                    border.width: 1
                    border.color: panelWindow.colorButtonBorder
                    clip: true

                    Rectangle {
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      width: 3
                      color: selCard.modelData.color || panelWindow.colorEventDot
                    }

                    ColumnLayout {
                      id: selCardContent
                      anchors.left: parent.left
                      anchors.right: selDelBtn.visible ? selDelBtn.left : parent.right
                      anchors.leftMargin: 12
                      anchors.rightMargin: 8
                      anchors.topMargin: 8
                      anchors.bottomMargin: 8
                      spacing: 2

                      Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 13
                        font.bold: true
                        color: panelWindow.colorPrimaryText
                        text: String(selCard.modelData.title || "")
                        elide: Text.ElideRight
                      }

                      Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 12
                        color: panelWindow.colorSecondaryText
                        text: String(selCard.modelData.timeRange || "")
                      }
                    }

                    Rectangle {
                      id: selDelBtn
                      visible: selCard.modelData.source === "local" && !!selCard.modelData.uid
                      anchors.right: parent.right
                      anchors.rightMargin: 6
                      anchors.verticalCenter: parent.verticalCenter
                      width: 20
                      height: 20
                      radius: 2
                      color: selDelMa.containsMouse ? panelWindow.colorSurfaceHover : "transparent"

                      Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 12
                        color: panelWindow.colorDimText
                        text: "×"
                      }
                      MouseArea {
                        id: selDelMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panelWindow.deleteLocalEvent(selCard.modelData.uid)
                      }
                    }
                  }
                }
              }

              // Default (Today + Tomorrow)
              ColumnLayout {
                Layout.fillWidth: true
                spacing: 8
                visible: agendaColumn.isDefaultDay

                Text {
                  textFormat: Text.PlainText
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  font.bold: true
                  font.letterSpacing: 1.2
                  color: panelWindow.colorSecondaryText
                  text: "TODAY"
                }

                Rectangle {
                  Layout.fillWidth: true
                  height: 60
                  visible: agendaColumn.todayEvents.length === 0
                  radius: 2
                  color: panelWindow.colorCardBg
                  border.width: 1
                  border.color: panelWindow.colorButtonBorder

                  Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 12
                    font.bold: true
                    color: panelWindow.colorSecondaryText
                    text: "No events"
                  }
                }

                Repeater {
                  model: agendaColumn.todayEvents
                  delegate: Rectangle {
                    id: todayCard
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: todayCardContent.implicitHeight + 16
                    radius: 2
                    color: panelWindow.colorCardBg
                    border.width: 1
                    border.color: panelWindow.colorButtonBorder
                    clip: true

                    Rectangle {
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      width: 3
                      color: todayCard.modelData.color || panelWindow.colorEventDot
                    }

                    ColumnLayout {
                      id: todayCardContent
                      anchors.left: parent.left
                      anchors.right: todayDelBtn.visible ? todayDelBtn.left : parent.right
                      anchors.leftMargin: 12
                      anchors.rightMargin: 8
                      anchors.topMargin: 8
                      anchors.bottomMargin: 8
                      spacing: 2

                      Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 13
                        font.bold: true
                        color: panelWindow.colorPrimaryText
                        text: String(todayCard.modelData.title || "")
                        elide: Text.ElideRight
                      }

                      Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 12
                        color: panelWindow.colorSecondaryText
                        text: String(todayCard.modelData.timeRange || "")
                      }
                    }

                    Rectangle {
                      id: todayDelBtn
                      visible: todayCard.modelData.source === "local" && !!todayCard.modelData.uid
                      anchors.right: parent.right
                      anchors.rightMargin: 6
                      anchors.verticalCenter: parent.verticalCenter
                      width: 20
                      height: 20
                      radius: 2
                      color: todayDelMa.containsMouse ? panelWindow.colorSurfaceHover : "transparent"

                      Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 12
                        color: panelWindow.colorDimText
                        text: "×"
                      }
                      MouseArea {
                        id: todayDelMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panelWindow.deleteLocalEvent(todayCard.modelData.uid)
                      }
                    }
                  }
                }

                Item { height: 2 }

                Text {
                  textFormat: Text.PlainText
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  font.bold: true
                  font.letterSpacing: 1.2
                  color: panelWindow.colorSecondaryText
                  text: "TOMORROW"
                }

                Rectangle {
                  Layout.fillWidth: true
                  height: 60
                  visible: agendaColumn.tomorrowEvents.length === 0
                  radius: 2
                  color: panelWindow.colorCardBg
                  border.width: 1
                  border.color: panelWindow.colorButtonBorder

                  Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 12
                    font.bold: true
                    color: panelWindow.colorSecondaryText
                    text: "No events"
                  }
                }

                Repeater {
                  model: agendaColumn.tomorrowEvents
                  delegate: Rectangle {
                    id: tomCard
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: tomCardContent.implicitHeight + 16
                    radius: 2
                    color: panelWindow.colorCardBg
                    border.width: 1
                    border.color: panelWindow.colorButtonBorder
                    clip: true

                    Rectangle {
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      width: 3
                      color: tomCard.modelData.color || panelWindow.colorEventSecondary
                    }

                    ColumnLayout {
                      id: tomCardContent
                      anchors.left: parent.left
                      anchors.right: tomDelBtn.visible ? tomDelBtn.left : parent.right
                      anchors.leftMargin: 12
                      anchors.rightMargin: 8
                      anchors.topMargin: 8
                      anchors.bottomMargin: 8
                      spacing: 2

                      Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 13
                        font.bold: true
                        color: panelWindow.colorPrimaryText
                        text: String(tomCard.modelData.title || "")
                        elide: Text.ElideRight
                      }

                      Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 12
                        color: panelWindow.colorSecondaryText
                        text: String(tomCard.modelData.timeRange || "")
                      }
                    }

                    Rectangle {
                      id: tomDelBtn
                      visible: tomCard.modelData.source === "local" && !!tomCard.modelData.uid
                      anchors.right: parent.right
                      anchors.rightMargin: 6
                      anchors.verticalCenter: parent.verticalCenter
                      width: 20
                      height: 20
                      radius: 2
                      color: tomDelMa.containsMouse ? panelWindow.colorSurfaceHover : "transparent"

                      Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        font.family: panelWindow.fontFamily
                        font.pixelSize: 12
                        color: panelWindow.colorDimText
                        text: "×"
                      }
                      MouseArea {
                        id: tomDelMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panelWindow.deleteLocalEvent(tomCard.modelData.uid)
                      }
                    }
                  }
                }

              }
            }
          }

          // ==========================================
          // MODE B: INLINE "+ NEW TASK / EVENT" FORM
          // ==========================================
          ColumnLayout {
            visible: panelWindow.rightMode === "new-event"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 240
            spacing: 8

            // Kind toggle: Task vs Event
            RowLayout {
              Layout.fillWidth: true
              spacing: 6

              Rectangle {
                Layout.fillWidth: true
                height: 28
                radius: 2
                color: panelWindow.newItemKind === "task" ? panelWindow.colorAccentMint : panelWindow.colorSurface
                border.width: 1
                border.color: panelWindow.newItemKind === "task" ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 11
                  font.bold: true
                  color: panelWindow.newItemKind === "task" ? panelWindow.colorTextOnAccent : panelWindow.colorPrimaryText
                  text: "Task"
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: panelWindow.newItemKind = "task"
                }
              }

              Rectangle {
                Layout.fillWidth: true
                height: 28
                radius: 2
                color: panelWindow.newItemKind === "event" ? panelWindow.colorAccentMint : panelWindow.colorSurface
                border.width: 1
                border.color: panelWindow.newItemKind === "event" ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 11
                  font.bold: true
                  color: panelWindow.newItemKind === "event" ? panelWindow.colorTextOnAccent : panelWindow.colorPrimaryText
                  text: "Event (.ics)"
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: panelWindow.newItemKind = "event"
                }
              }
            }

            // Title input
            Rectangle {
              Layout.fillWidth: true
              height: 34
              radius: 2
              color: panelWindow.colorInputBg
              border.width: 1
              border.color: titleInput.activeFocus ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

              TextInput {
                id: titleInput
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                font.family: panelWindow.fontFamily
                font.pixelSize: 12
                color: panelWindow.colorPrimaryText
                selectionColor: panelWindow.colorAccentMint
                selectedTextColor: panelWindow.colorTextOnAccent
                clip: true
                Keys.onReturnPressed: panelWindow.saveNewItem()
                Keys.onEscapePressed: panelWindow.cancelSubMode()

                Text {
                  textFormat: Text.PlainText
                  anchors.fill: parent
                  verticalAlignment: Text.AlignVCenter
                  visible: !titleInput.text
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  color: panelWindow.colorDimText
                  text: panelWindow.newItemKind === "task" ? "Task title..." : "Event title..."
                }
              }
            }

            // Due Date input + quick date pills
            Rectangle {
              Layout.fillWidth: true
              height: 30
              radius: 2
              color: panelWindow.colorInputBg
              border.width: 1
              border.color: dueDateInput.activeFocus ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

              TextInput {
                id: dueDateInput
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                font.family: panelWindow.fontFamily
                font.pixelSize: 11
                color: panelWindow.colorPrimaryText
                selectionColor: panelWindow.colorAccentMint
                selectedTextColor: panelWindow.colorTextOnAccent
                clip: true
                Keys.onReturnPressed: panelWindow.saveNewItem()
                Keys.onEscapePressed: panelWindow.cancelSubMode()

                Text {
                  textFormat: Text.PlainText
                  anchors.fill: parent
                  verticalAlignment: Text.AlignVCenter
                  visible: !dueDateInput.text
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 11
                  color: panelWindow.colorDimText
                  text: "YYYY-MM-DD"
                }
              }
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: 4

              Repeater {
                model: [
                  { label: "Today", offset: 0 },
                  { label: "Tomorrow", offset: 1 },
                  { label: "+7d", offset: 7 }
                ]
                delegate: Rectangle {
                  required property var modelData
                  Layout.fillWidth: true
                  height: 24
                  radius: 2
                  readonly property string targetK: Model.offsetDateKey(panelWindow.todayKey, modelData.offset)
                  color: dueDateInput.text === targetK ? panelWindow.colorSurfaceHover : panelWindow.colorSurface
                  border.width: 1
                  border.color: dueDateInput.text === targetK ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

                  Text {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 10
                    color: panelWindow.colorSecondaryText
                    text: modelData.label
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dueDateInput.text = targetK
                  }
                }
              }
            }

            // Time input(s)
            RowLayout {
              Layout.fillWidth: true
              spacing: 8

              Rectangle {
                Layout.fillWidth: true
                height: 30
                radius: 2
                color: panelWindow.colorInputBg
                border.width: 1
                border.color: startInput.activeFocus ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

                TextInput {
                  id: startInput
                  anchors.fill: parent
                  anchors.leftMargin: 8
                  anchors.rightMargin: 8
                  verticalAlignment: TextInput.AlignVCenter
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  color: panelWindow.colorPrimaryText
                  selectionColor: panelWindow.colorAccentMint
                  selectedTextColor: panelWindow.colorTextOnAccent
                  clip: true
                  Keys.onReturnPressed: panelWindow.saveNewItem()
                  Keys.onEscapePressed: panelWindow.cancelSubMode()

                  Text {
                    textFormat: Text.PlainText
                    anchors.fill: parent
                    verticalAlignment: Text.AlignVCenter
                    visible: !startInput.text
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 11
                    color: panelWindow.colorDimText
                    text: panelWindow.newItemKind === "task" ? "Time (optional)" : "Start (14:00)"
                  }
                }
              }

              Rectangle {
                visible: panelWindow.newItemKind === "event"
                Layout.fillWidth: true
                height: 30
                radius: 2
                color: panelWindow.colorInputBg
                border.width: 1
                border.color: endInput.activeFocus ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

                TextInput {
                  id: endInput
                  anchors.fill: parent
                  anchors.leftMargin: 8
                  anchors.rightMargin: 8
                  verticalAlignment: TextInput.AlignVCenter
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  color: panelWindow.colorPrimaryText
                  selectionColor: panelWindow.colorAccentMint
                  selectedTextColor: panelWindow.colorTextOnAccent
                  clip: true
                  Keys.onReturnPressed: panelWindow.saveNewItem()
                  Keys.onEscapePressed: panelWindow.cancelSubMode()

                  Text {
                    textFormat: Text.PlainText
                    anchors.fill: parent
                    verticalAlignment: Text.AlignVCenter
                    visible: !endInput.text
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 11
                    color: panelWindow.colorDimText
                    text: "End (15:00)"
                  }
                }
              }
            }

            // Priority pills (tasks only)
            RowLayout {
              visible: panelWindow.newItemKind === "task"
              Layout.fillWidth: true
              spacing: 4

              Repeater {
                model: [
                  { id: "low", label: "Low" },
                  { id: "normal", label: "Normal" },
                  { id: "high", label: "High" }
                ]
                delegate: Rectangle {
                  required property var modelData
                  Layout.fillWidth: true
                  height: 24
                  radius: 2
                  color: panelWindow.newTaskPriority === modelData.id ? panelWindow.colorSurfaceHover : panelWindow.colorSurface
                  border.width: 1
                  border.color: panelWindow.newTaskPriority === modelData.id ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

                  Text {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 10
                    font.bold: panelWindow.newTaskPriority === modelData.id
                    color: modelData.id === "high" ? "#e5626f" : panelWindow.colorPrimaryText
                    text: modelData.label
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panelWindow.newTaskPriority = modelData.id
                  }
                }
              }
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: 6

              Rectangle {
                Layout.fillWidth: true
                height: 32
                radius: 2
                color: saveEvMa.containsMouse ? panelWindow.colorSurfaceHover : panelWindow.colorAccentMint
                border.width: 1
                border.color: panelWindow.colorBorderAccent

                Text {
                  textFormat: Text.PlainText
                  anchors.centerIn: parent
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  font.bold: true
                  color: saveEvMa.containsMouse ? panelWindow.colorPrimaryText : panelWindow.colorTextOnAccent
                  text: "Save"
                }
                MouseArea {
                  id: saveEvMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: panelWindow.saveNewItem()
                }
              }

              Rectangle {
                Layout.fillWidth: true
                height: 32
                radius: 2
                color: cancelEvMa.containsMouse ? panelWindow.colorSurfaceHover : panelWindow.colorSurface
                border.width: 1
                border.color: panelWindow.colorButtonBorder

                Text {
                  textFormat: Text.PlainText
                  anchors.centerIn: parent
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 12
                  color: panelWindow.colorPrimaryText
                  text: "Cancel"
                }
                MouseArea {
                  id: cancelEvMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: panelWindow.cancelSubMode()
                }
              }
            }

            Item { Layout.fillHeight: true }
          }

          // ==========================================
          // MODE C: ALL TASKS (PAST / PRESENT / FUTURE / DONE)
          // ==========================================
          ColumnLayout {
            id: allTasksView
            visible: panelWindow.rightMode === "all-tasks"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 240
            spacing: 8

            readonly property var grouped: Model.groupTasksByBucket(panelWindow.tasksList, panelWindow.todayKey, panelWindow.taskFilterMode)

            // Filter & Clear Done bar
            RowLayout {
              Layout.fillWidth: true
              spacing: 4

              Repeater {
                model: [
                  { id: "all", label: "All" },
                  { id: "active", label: "Active" },
                  { id: "done", label: "Done" }
                ]
                delegate: Rectangle {
                  required property var modelData
                  height: 24
                  width: filterLbl.implicitWidth + 14
                  radius: 2
                  color: panelWindow.taskFilterMode === modelData.id ? panelWindow.colorAccentMint : panelWindow.colorSurface
                  border.width: 1
                  border.color: panelWindow.taskFilterMode === modelData.id ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

                  Text {
                    id: filterLbl
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 10
                    font.bold: panelWindow.taskFilterMode === modelData.id
                    color: panelWindow.taskFilterMode === modelData.id ? panelWindow.colorTextOnAccent : panelWindow.colorPrimaryText
                    text: modelData.label
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panelWindow.taskFilterMode = modelData.id
                  }
                }
              }

              Item { Layout.fillWidth: true }

              Rectangle {
                visible: allTasksView.grouped.counts.done > 0
                height: 24
                width: clearDoneLbl.implicitWidth + 12
                radius: 2
                color: clearDoneMa.containsMouse ? panelWindow.colorSurfaceHover : panelWindow.colorSurface
                border.width: 1
                border.color: panelWindow.colorButtonBorder

                Text {
                  id: clearDoneLbl
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  font.family: panelWindow.fontFamily
                  font.pixelSize: 10
                  color: panelWindow.colorDimText
                  text: "Clear Done"
                }
                MouseArea {
                  id: clearDoneMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: panelWindow.clearDoneTasks()
                }
              }
            }

            Flickable {
              Layout.fillWidth: true
              Layout.fillHeight: true
              contentWidth: width
              contentHeight: allTasksCol.implicitHeight
              clip: true

              ColumnLayout {
                id: allTasksCol
                width: parent.width
                spacing: 8

                Rectangle {
                  Layout.fillWidth: true
                  height: 70
                  visible: allTasksView.grouped.past.length === 0 && allTasksView.grouped.present.length === 0 && allTasksView.grouped.future.length === 0 && allTasksView.grouped.done.length === 0
                  radius: 2
                  color: panelWindow.colorCardBg
                  border.width: 1
                  border.color: panelWindow.colorButtonBorder

                  Text {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    font.family: panelWindow.fontFamily
                    font.pixelSize: 12
                    color: panelWindow.colorSecondaryText
                    text: "No tasks yet — click + Task"
                  }
                }

                // Helper Repeater over Past / Present / Future / Done buckets
                Repeater {
                  model: [
                    { title: "PAST / OVERDUE", items: allTasksView.grouped.past, accent: "#e5626f", isPast: true },
                    { title: "PRESENT · TODAY", items: allTasksView.grouped.present, accent: panelWindow.colorAccentMint, isPast: false },
                    { title: "FUTURE · UPCOMING", items: allTasksView.grouped.future, accent: panelWindow.colorEventDot, isPast: false },
                    { title: "COMPLETED", items: allTasksView.grouped.done, accent: panelWindow.colorDimText, isPast: false }
                  ]
                  delegate: ColumnLayout {
                    id: bucketSection
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 5
                    visible: modelData.items.length > 0

                    Text {
                      textFormat: Text.PlainText
                      font.family: panelWindow.fontFamily
                      font.pixelSize: 11
                      font.bold: true
                      font.letterSpacing: 1.1
                      color: bucketSection.modelData.accent
                      text: bucketSection.modelData.title + " (" + bucketSection.modelData.items.length + ")"
                    }

                    Repeater {
                      model: bucketSection.modelData.items
                      delegate: Rectangle {
                        id: tCard
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: tRow.implicitHeight + 10
                        radius: 2
                        color: panelWindow.colorCardBg
                        border.width: 1
                        border.color: panelWindow.colorButtonBorder
                        opacity: tCard.modelData.done ? 0.6 : 1.0

                        Rectangle {
                          anchors.left: parent.left
                          anchors.top: parent.top
                          anchors.bottom: parent.bottom
                          width: 3
                          color: tCard.modelData.priority === "high" ? "#e5626f" : bucketSection.modelData.accent
                        }

                        RowLayout {
                          id: tRow
                          anchors.left: parent.left
                          anchors.right: parent.right
                          anchors.verticalCenter: parent.verticalCenter
                          anchors.leftMargin: 10
                          anchors.rightMargin: 6
                          spacing: 6

                          Rectangle {
                            width: 15
                            height: 15
                            radius: 2
                            color: tCard.modelData.done ? panelWindow.colorAccentMint : "transparent"
                            border.width: 1
                            border.color: tCard.modelData.done ? panelWindow.colorAccentMint : panelWindow.colorSecondaryText

                            Text {
                              anchors.centerIn: parent
                              textFormat: Text.PlainText
                              font.family: panelWindow.fontFamily
                              font.pixelSize: 10
                              font.bold: true
                              color: panelWindow.colorTextOnAccent
                              visible: tCard.modelData.done
                              text: "✓"
                            }

                            MouseArea {
                              anchors.fill: parent
                              cursorShape: Qt.PointingHandCursor
                              onClicked: panelWindow.toggleTask(tCard.modelData.id)
                            }
                          }

                          ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Text {
                              Layout.fillWidth: true
                              textFormat: Text.PlainText
                              font.family: panelWindow.fontFamily
                              font.pixelSize: 12
                              font.bold: !tCard.modelData.done
                              font.strikeout: tCard.modelData.done
                              color: panelWindow.colorPrimaryText
                              text: tCard.modelData.title
                              elide: Text.ElideRight
                            }

                            Text {
                              textFormat: Text.PlainText
                              font.family: panelWindow.fontFamily
                              font.pixelSize: 10
                              color: bucketSection.modelData.isPast ? "#e5626f" : panelWindow.colorSecondaryText
                              text: (tCard.modelData.dueDate || "No date") + (tCard.modelData.time ? (" · " + tCard.modelData.time) : "")
                            }
                          }

                          Rectangle {
                            visible: bucketSection.modelData.isPast
                            width: todayMvLbl.implicitWidth + 8
                            height: 18
                            radius: 2
                            color: todayMvMa.containsMouse ? panelWindow.colorSurfaceHover : panelWindow.colorSurface
                            border.width: 1
                            border.color: panelWindow.colorButtonBorder

                            Text {
                              id: todayMvLbl
                              anchors.centerIn: parent
                              textFormat: Text.PlainText
                              font.family: panelWindow.fontFamily
                              font.pixelSize: 9
                              color: panelWindow.colorAccentMint
                              text: "→ Today"
                            }
                            MouseArea {
                              id: todayMvMa
                              anchors.fill: parent
                              hoverEnabled: true
                              cursorShape: Qt.PointingHandCursor
                              onClicked: panelWindow.moveTaskToToday(tCard.modelData.id)
                            }
                          }

                          Rectangle {
                            width: 18
                            height: 18
                            radius: 2
                            color: tDelMa.containsMouse ? panelWindow.colorSurfaceHover : "transparent"

                            Text {
                              anchors.centerIn: parent
                              textFormat: Text.PlainText
                              font.family: panelWindow.fontFamily
                              font.pixelSize: 11
                              color: panelWindow.colorDimText
                              text: "×"
                            }
                            MouseArea {
                              id: tDelMa
                              anchors.fill: parent
                              hoverEnabled: true
                              cursorShape: Qt.PointingHandCursor
                              onClicked: panelWindow.deleteTask(tCard.modelData.id)
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }

          // Bottom Quick Actions: "+ Event", "Timer", "Focus"
          RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
              Accessible.name: "Add task or event"
              activeFocusOnTab: true
              Layout.fillWidth: true
              height: 36
              radius: 2
              color: addEvMa.containsMouse ? panelWindow.colorSurfaceHover : (panelWindow.rightMode === "new-event" ? panelWindow.colorAccentMint : panelWindow.colorSurface)
              border.width: activeFocus ? 2 : 1
              border.color: (activeFocus || addEvMa.containsMouse) ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

              Keys.onReturnPressed: panelWindow.openNewEventForm("task")
              Keys.onSpacePressed: panelWindow.openNewEventForm("task")

              Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                font.family: panelWindow.fontFamily
                font.pixelSize: 12
                font.bold: true
                color: panelWindow.rightMode === "new-event" ? panelWindow.colorTextOnAccent : panelWindow.colorPrimaryText
                text: "+ Task"
              }
              MouseArea {
                id: addEvMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (panelWindow.rightMode === "new-event") panelWindow.cancelSubMode()
                  else panelWindow.openNewEventForm("task")
                }
              }
            }

            Rectangle {
              Accessible.name: "Toggle timer"
              activeFocusOnTab: true
              Layout.fillWidth: true
              height: 36
              radius: 2
              color: timerMa.containsMouse ? panelWindow.colorSurfaceHover : (panelWindow.timerRunning ? panelWindow.colorAccentMint : panelWindow.colorSurface)
              border.width: activeFocus ? 2 : 1
              border.color: (activeFocus || timerMa.containsMouse) ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

              Keys.onReturnPressed: panelWindow.startOrResetTimer()
              Keys.onSpacePressed: panelWindow.startOrResetTimer()

              Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                font.family: panelWindow.fontFamily
                font.pixelSize: 12
                font.bold: true
                color: panelWindow.timerRunning ? panelWindow.colorTextOnAccent : panelWindow.colorPrimaryText
                text: panelWindow.timerRunning ? Model.formatTimerSeconds(panelWindow.timerSeconds) : "Timer"
              }
              MouseArea {
                id: timerMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: panelWindow.startOrResetTimer()
              }
            }

            Rectangle {
              Accessible.name: "Toggle Do Not Disturb"
              activeFocusOnTab: true
              Layout.fillWidth: true
              height: 36
              radius: 2
              color: focusMa.containsMouse ? panelWindow.colorSurfaceHover : (panelWindow.dndActive ? panelWindow.colorAccentMint : panelWindow.colorSurface)
              border.width: activeFocus ? 2 : 1
              border.color: (activeFocus || focusMa.containsMouse) ? panelWindow.colorBorderAccent : panelWindow.colorButtonBorder

              Keys.onReturnPressed: panelWindow.toggleFocus()
              Keys.onSpacePressed: panelWindow.toggleFocus()

              Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                font.family: panelWindow.fontFamily
                font.pixelSize: 12
                font.bold: true
                color: panelWindow.dndActive ? panelWindow.colorTextOnAccent : panelWindow.colorPrimaryText
                text: panelWindow.dndActive ? "DND On" : "Focus"
              }
              MouseArea {
                id: focusMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: panelWindow.toggleFocus()
              }
            }
          }
        }
      }

      // ==========================================
      // 4. FOOTER (SEPARATED BY TOP BORDER)
      // ==========================================
      Rectangle {
        Layout.fillWidth: true
        height: 1
        color: panelWindow.colorBorderNormal
      }

      RowLayout {
        Layout.fillWidth: true
        spacing: 16

        RowLayout {
          spacing: 6
          Rectangle {
            width: 28; height: 18; radius: 2; color: panelWindow.colorSurface
            border.width: 1; border.color: panelWindow.colorButtonBorder
            Text { textFormat: Text.PlainText; anchors.centerIn: parent; font.family: panelWindow.fontFamily; font.pixelSize: 10; color: panelWindow.colorDimText; text: "←/→" }
          }
          Text { textFormat: Text.PlainText; font.family: panelWindow.fontFamily; font.pixelSize: 11; color: panelWindow.colorDimText; text: "month" }
        }

        RowLayout {
          spacing: 6
          Rectangle {
            width: 20; height: 18; radius: 2; color: panelWindow.colorSurface
            border.width: 1; border.color: panelWindow.colorButtonBorder
            Text { textFormat: Text.PlainText; anchors.centerIn: parent; font.family: panelWindow.fontFamily; font.pixelSize: 10; color: panelWindow.colorDimText; text: "T" }
          }
          Text { textFormat: Text.PlainText; font.family: panelWindow.fontFamily; font.pixelSize: 11; color: panelWindow.colorDimText; text: "today" }
        }

        RowLayout {
          spacing: 6
          Rectangle {
            width: 20; height: 18; radius: 2; color: panelWindow.colorSurface
            border.width: 1; border.color: panelWindow.colorButtonBorder
            Text { textFormat: Text.PlainText; anchors.centerIn: parent; font.family: panelWindow.fontFamily; font.pixelSize: 10; color: panelWindow.colorDimText; text: "N" }
          }
          Text { textFormat: Text.PlainText; font.family: panelWindow.fontFamily; font.pixelSize: 11; color: panelWindow.colorDimText; text: "new task" }
        }

        RowLayout {
          spacing: 6
          Rectangle {
            width: 20; height: 18; radius: 2; color: panelWindow.colorSurface
            border.width: 1; border.color: panelWindow.colorButtonBorder
            Text { textFormat: Text.PlainText; anchors.centerIn: parent; font.family: panelWindow.fontFamily; font.pixelSize: 10; color: panelWindow.colorDimText; text: "A" }
          }
          Text { textFormat: Text.PlainText; font.family: panelWindow.fontFamily; font.pixelSize: 11; color: panelWindow.colorDimText; text: "all tasks" }
        }

        Item { Layout.fillWidth: true }

        RowLayout {
          spacing: 6
          Rectangle {
            width: 32; height: 18; radius: 2; color: panelWindow.colorSurface
            border.width: 1; border.color: panelWindow.colorButtonBorder
            Text { textFormat: Text.PlainText; anchors.centerIn: parent; font.family: panelWindow.fontFamily; font.pixelSize: 10; color: panelWindow.colorDimText; text: "Esc" }
          }
          Text { textFormat: Text.PlainText; font.family: panelWindow.fontFamily; font.pixelSize: 11; color: panelWindow.colorDimText; text: "close" }
        }
      }
    }
  }
}
