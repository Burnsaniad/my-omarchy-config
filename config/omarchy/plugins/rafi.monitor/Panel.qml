import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

Panel {
  id: root
  moduleName: "omarchy.monitor"
  ipcTarget: "omarchy.monitor"
  manageIpc: false

  readonly property color foreground: Commons.Color.popups.text
  readonly property color surface: Commons.Color.popups.background
  readonly property color accent: Commons.Color.accent
  readonly property color muted: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.58)
  readonly property color cardBg: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.035)
  readonly property color cardBorder: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.12)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Live state from monitor-helper.sh
  property int brightnessPercent: 0
  property int pendingBrightnessPercent: 0
  property bool brightnessAvailable: false
  property var monitorBrightnessOverrides: ({})
  property var brightnessQueue: []
  property string activeBrightnessMonitor: ""
  property string internalMonitor: ""
  property string externalMonitor: ""
  property string focusedMonitor: ""
  property string monitorScale: ""
  property var displays: []
  property int enabledDisplayCount: 0

  // Draft display arrangement & settings state
  property var draftDisplays: []
  property string selectedMonitorName: ""
  property bool dirty: false
  property bool identifying: false
  property real wheelAccumulator: 0

  readonly property string helperScript: decodeURIComponent(Qt.resolvedUrl("monitor-helper.sh").toString().replace(/^file:\/\//, ""))
  readonly property var brightnessDisplays: Model.brightnessDisplays(displays)
  readonly property var activeDraft: {
    var list = draftDisplays.length > 0 ? draftDisplays : displays
    for (var i = 0; i < list.length; i++) {
      if (list[i] && list[i].name === selectedMonitorName) return list[i]
    }
    for (var j = 0; j < list.length; j++) {
      if (list[j] && list[j].enabled) return list[j]
    }
    return list.length > 0 ? list[0] : null
  }
  readonly property int activeDraftCount: {
    var list = draftDisplays.length > 0 ? draftDisplays : displays
    var c = 0
    for (var i = 0; i < list.length; i++) if (list[i] && list[i].enabled) c++
    return c
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function cloneDisplays(list) {
    try {
      return JSON.parse(JSON.stringify(list || []))
    } catch (e) {
      return []
    }
  }

  function syncDraftFromLive(forceReset) {
    if (!forceReset && dirty && draftDisplays.length > 0) return
    draftDisplays = cloneDisplays(displays)
    dirty = false
    if (!selectedMonitorName || !findDraft(selectedMonitorName)) {
      var focused = Model.findDisplay(displays, "")
      selectedMonitorName = focused ? focused.name : (displays.length > 0 ? displays[0].name : "")
    }
  }

  function findDraft(name) {
    for (var i = 0; i < draftDisplays.length; i++) {
      if (draftDisplays[i] && draftDisplays[i].name === name) return draftDisplays[i]
    }
    return null
  }

  function updateDraft(name, patch) {
    var next = cloneDisplays(draftDisplays.length > 0 ? draftDisplays : displays)
    for (var i = 0; i < next.length; i++) {
      if (next[i] && next[i].name === name) {
        for (var k in patch) next[i][k] = patch[k]
        break
      }
    }
    draftDisplays = next
    dirty = true
  }

  function revertDraft() {
    syncDraftFromLive(true)
  }

  function applyDraft() {
    if (!dirty || draftDisplays.length === 0) return
    var payload = JSON.stringify(draftDisplays.map(function(m) {
      return {
        name: m.name,
        enabled: m.enabled !== false,
        width: Number(m.width) || 1920,
        height: Number(m.height) || 1080,
        refreshRate: Number(m.refreshRate) || 60.0,
        x: Math.round(Number(m.x) || 0),
        y: Math.round(Number(m.y) || 0),
        scale: Number(m.scale) || 1,
        transform: Number(m.transform) || 0
      }
    }))
    root.dirty = false
    actionProc.command = [root.helperScript, "apply-all", payload]
    if (!actionProc.running) actionProc.running = true
  }

  function makePrimary(name) {
    var target = findDraft(name)
    if (!target || !target.enabled) return
    var next = cloneDisplays(draftDisplays)
    var sel = null
    var others = []
    for (var i = 0; i < next.length; i++) {
      if (next[i].name === name) sel = next[i]
      else others.push(next[i])
    }
    if (!sel) return
    sel.x = 0
    sel.y = 0
    var curX = logicalWidth(sel)
    others.sort(function(a, b) { return (Number(a.x) || 0) - (Number(b.x) || 0) })
    for (var j = 0; j < others.length; j++) {
      if (!others[j].enabled) continue
      others[j].x = Math.round(curX)
      others[j].y = 0
      curX += logicalWidth(others[j])
    }
    draftDisplays = next
    dirty = true
  }

  function logicalWidth(m) {
    if (!m) return 1920
    var tr = Number(m.transform) || 0
    var w = (tr % 2 === 1) ? Number(m.height) : Number(m.width)
    var s = Number(m.scale) || 1
    return Math.max(100, (w || 1920) / (s > 0 ? s : 1))
  }

  function logicalHeight(m) {
    if (!m) return 1080
    var tr = Number(m.transform) || 0
    var h = (tr % 2 === 1) ? Number(m.width) : Number(m.height)
    var s = Number(m.scale) || 1
    return Math.max(100, (h || 1080) / (s > 0 ? s : 1))
  }

  // ---- Mode / Option builders for Dropdowns ----
  function resolutionOptions(m) {
    if (!m || !Array.isArray(m.availableModes) || m.availableModes.length === 0) {
      var cur = (m ? m.width + "x" + m.height : "1920x1080")
      var curLbl = (m ? m.width + " × " + m.height : "1920 × 1080")
      return [{ value: cur, label: curLbl }]
    }
    var seen = {}
    var out = []
    for (var i = 0; i < m.availableModes.length; i++) {
      var match = String(m.availableModes[i]).match(/^(\d+)x(\d+)@/)
      if (!match) continue
      var val = match[1] + "x" + match[2]
      if (seen[val]) continue
      seen[val] = true
      out.push({ value: val, label: match[1] + " × " + match[2] })
    }
    var curKey = (Number(m.width) || 1920) + "x" + (Number(m.height) || 1080)
    if (!seen[curKey]) out.unshift({ value: curKey, label: (Number(m.width) || 1920) + " × " + (Number(m.height) || 1080) })
    return out
  }

  function refreshOptions(m) {
    if (!m) return []
    var resPrefix = (Number(m.width) || 1920) + "x" + (Number(m.height) || 1080) + "@"
    var seen = {}
    var out = []
    var modes = Array.isArray(m.availableModes) ? m.availableModes : []
    for (var i = 0; i < modes.length; i++) {
      var s = String(modes[i])
      if (s.indexOf(resPrefix) !== 0) continue
      var hz = s.slice(resPrefix.length).replace(/Hz$/i, "")
      var num = Number(hz)
      if (!isFinite(num)) continue
      var val = num.toFixed(2)
      if (seen[val]) continue
      seen[val] = true
      out.push({ value: val, label: val + " Hz" })
    }
    var curHz = (Number(m.refreshRate) || 60).toFixed(2)
    if (!seen[curHz]) out.unshift({ value: curHz, label: curHz + " Hz" })
    return out
  }

  function currentRefreshValue(m) {
    if (!m) return ""
    var target = Number(m.refreshRate) || 60
    var opts = refreshOptions(m)
    var best = target.toFixed(2)
    var bestDiff = Infinity
    for (var i = 0; i < opts.length; i++) {
      var diff = Math.abs(Number(opts[i].value) - target)
      if (diff < bestDiff) {
        bestDiff = diff
        best = opts[i].value
      }
    }
    return best
  }

  function scaleOptions(m) {
    var base = ["1", "1.25", "1.5", "1.6", "2", "2.5", "3"]
    var w = m ? Number(m.width) || 1920 : 1920
    var h = m ? Number(m.height) || 1080 : 1080
    var cur = m ? Number(m.scale) || 1 : 1
    var seen = {}
    var out = []
    var candidates = base.slice()
    var curStr = Model.normalizeScale(cur)
    if (candidates.indexOf(curStr) < 0 && curStr) candidates.push(curStr)
    candidates.sort(function(a, b) { return Number(a) - Number(b) })
    for (var i = 0; i < candidates.length; i++) {
      var cleaned = Model.cleanScale(candidates[i], w, h) || candidates[i]
      if (seen[cleaned]) continue
      seen[cleaned] = true
      out.push({ value: cleaned, label: Number(cleaned).toFixed(2) })
    }
    return out
  }

  function currentScaleValue(m) {
    if (!m) return "1"
    var w = Number(m.width) || 1920
    var h = Number(m.height) || 1080
    return Model.cleanScale(Number(m.scale) || 1, w, h) || Model.normalizeScale(Number(m.scale) || 1)
  }

  readonly property var orientationOptions: [
    { value: "0", label: "0°" },
    { value: "1", label: "90°" },
    { value: "2", label: "180°" },
    { value: "3", label: "270°" }
  ]

  // ---- Brightness & IPC (backward-compatible with omarchy.monitor) ----
  function brightnessIpc(percent) {
    var value = Number(percent)
    setMonitorBrightness(root.focusedMonitor, value)
    return "got " + root.pendingBrightnessPercent
  }

  function stateIpc() {
    return JSON.stringify({
      brightness: root.brightnessPercent,
      brightnessAvailable: root.brightnessAvailable,
      focusedMonitor: root.focusedMonitor,
      scale: root.monitorScale,
      displays: root.displays
    })
  }

  ShellIpc {
    target: "omarchy.monitor"

    function brightness(percent: string): string { return root.brightnessIpc(percent) }
    function state(): string { return root.stateIpc() }
    function open() { root.open() }
    function close() { root.close() }
    function toggle() { root.toggle() }
    function show() { root.open() }
    function hide() { root.close() }
  }

  function refresh() {
    if (!stateProc.running) stateProc.running = true
  }

  function monitorHasBrightness(monitorName) {
    if (!monitorName) return false
    if (root.monitorBrightnessOverrides[monitorName] !== undefined) return true
    for (var i = 0; i < root.displays.length; i++) {
      var d = root.displays[i]
      if (d && d.name === monitorName) {
        return d.enabled && typeof d.brightness === "number" && isFinite(d.brightness)
      }
    }
    return false
  }

  function monitorBrightness(monitorName) {
    if (monitorName && root.monitorBrightnessOverrides[monitorName] !== undefined) {
      return root.monitorBrightnessOverrides[monitorName]
    }
    for (var i = 0; i < root.displays.length; i++) {
      var d = root.displays[i]
      if (d && d.name === monitorName && typeof d.brightness === "number" && isFinite(d.brightness)) {
        return Math.round(d.brightness)
      }
    }
    return root.brightnessPercent
  }

  function _isBrightnessBusyFor(monitorName) {
    if (!monitorName) return false
    if (root.activeBrightnessMonitor === monitorName) return true
    if (brightnessDebounce.running && brightnessDebounce.pendingMonitor === monitorName) return true
    for (var i = 0; i < root.brightnessQueue.length; i++) {
      if (root.brightnessQueue[i].monitor === monitorName) return true
    }
    return false
  }

  function _startNextBrightnessJob() {
    if (setBrightnessProc.running || root.brightnessQueue.length === 0) return
    var next = root.brightnessQueue.shift()
    root.activeBrightnessMonitor = next.monitor
    setBrightnessProc.command = ["omarchy-brightness-display", "--no-osd", "--monitor", next.monitor, next.percent + "%"]
    setBrightnessProc.running = true
  }

  function setMonitorBrightness(monitorName, value) {
    var target = String(monitorName || root.focusedMonitor || "")
    if (!/^[A-Za-z0-9._-]+$/.test(target)) return
    var percent = Model.clampBrightness(value)

    var nextOverrides = Object.assign({}, root.monitorBrightnessOverrides)
    nextOverrides[target] = percent
    root.monitorBrightnessOverrides = nextOverrides

    if (target === root.focusedMonitor) {
      root.brightnessPercent = percent
      root.pendingBrightnessPercent = percent
    }

    var queue = root.brightnessQueue.slice()
    var replaced = false
    for (var i = 0; i < queue.length; i++) {
      if (queue[i].monitor === target) {
        queue[i].percent = percent
        replaced = true
        break
      }
    }
    if (!replaced) queue.push({ monitor: target, percent: percent })
    root.brightnessQueue = queue

    if (!setBrightnessProc.running) _startNextBrightnessJob()
  }

  function previewMonitorBrightness(monitorName, value) {
    var target = String(monitorName || root.focusedMonitor || "")
    if (!target) return
    var percent = Model.clampBrightness(value)

    if (brightnessDebounce.running && brightnessDebounce.pendingMonitor !== "" && brightnessDebounce.pendingMonitor !== target) {
      brightnessDebounce.stop()
      setMonitorBrightness(brightnessDebounce.pendingMonitor, brightnessDebounce.pendingValue)
    }

    var nextOverrides = Object.assign({}, root.monitorBrightnessOverrides)
    nextOverrides[target] = percent
    root.monitorBrightnessOverrides = nextOverrides

    if (target === root.focusedMonitor) {
      root.brightnessPercent = percent
    }

    brightnessDebounce.pendingMonitor = target
    brightnessDebounce.pendingValue = percent
    brightnessDebounce.restart()
  }

  function showBrightnessOsd(percent) {
    if (!bar || !bar.shell) return
    bar.shell.summon("omarchy.osd", JSON.stringify({
      icon: "brightness",
      value: percent
    }))
  }

  function updateDisplays(displaysJson) {
    var parsed = Model.parseDisplays(displaysJson)
    root.displays = parsed.displays
    root.enabledDisplayCount = parsed.enabledDisplayCount
    syncDraftFromLive(false)
  }

  function triggerIdentify() {
    root.identifying = true
    identifyTimer.restart()
  }

  onOpenedChanged: {
    if (opened) {
      dirty = false
      refresh()
    }
  }

  Component.onCompleted: refresh()

  Timer {
    id: identifyTimer
    interval: 2400
    repeat: false
    onTriggered: root.identifying = false
  }

  Timer {
    interval: 5000
    running: root.opened
    repeat: true
    onTriggered: root.refresh()
  }

  Process {
    id: stateProc
    command: [root.helperScript, "state"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = String(text || "").split("\n")
        var brightness = String(lines[0] || "").trim()
        root.brightnessAvailable = brightness !== "unavailable" && brightness !== ""
        root.brightnessPercent = root.brightnessAvailable ? Math.max(0, Math.min(100, parseInt(brightness, 10))) : 0
        root.internalMonitor = String(lines[1] || "").trim()
        root.externalMonitor = String(lines[2] || "").trim()
        root.focusedMonitor = String(lines[5] || "").trim()
        root.monitorScale = Model.normalizeScale(String(lines[6] || "").trim())
        var nextOverrides = ({})
        for (var k in root.monitorBrightnessOverrides) {
          if (root._isBrightnessBusyFor(k)) {
            nextOverrides[k] = root.monitorBrightnessOverrides[k]
          }
        }
        root.monitorBrightnessOverrides = nextOverrides
        root.updateDisplays(String(lines[7] || "[]").trim())
      }
    }
  }

  Timer {
    id: brightnessDebounce
    property string pendingMonitor: ""
    property int pendingValue: 0
    interval: 180
    repeat: false
    onTriggered: {
      if (pendingMonitor !== "") {
        root.setMonitorBrightness(pendingMonitor, pendingValue)
        pendingMonitor = ""
      }
    }
  }

  Process {
    id: setBrightnessProc
    stdout: StdioCollector { waitForEnd: true }
    onRunningChanged: {
      if (running) return
      root.activeBrightnessMonitor = ""
      root._startNextBrightnessJob()
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector { waitForEnd: true }
    onRunningChanged: {
      if (running) return
      root.refresh()
    }
  }

  // ---- Identify Overlay across all outputs ----
  Variants {
    model: root.identifying ? Quickshell.screens : []

    delegate: Component {
      PanelWindow {
        required property var modelData
        screen: modelData
        visible: root.identifying
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "omarchy-display-identify"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        anchors { bottom: true; left: true; right: true }
        implicitHeight: Style.space(120)
        mask: Region {}

        BorderSurface {
          anchors.centerIn: parent
          implicitWidth: idCol.implicitWidth + Style.space(36)
          implicitHeight: idCol.implicitHeight + Style.space(22)
          radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(8)
          color: Commons.Color.popups.background
          borderSpec: Border.surfaceSpec("popups", "border", root.accent, Math.max(2, Style.space(2)))

          Column {
            id: idCol
            anchors.centerIn: parent
            spacing: Style.space(2)
            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              textFormat: Text.PlainText
              text: String(modelData.name || "")
              color: root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
              font.bold: true
            }
            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              textFormat: Text.PlainText
              text: modelData.width + " × " + modelData.height
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }
      }
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // ---- Bar Widget Button ----
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰍹"
    tooltipText: root.brightnessAvailable
      ? strings.t("monitor.brightness") + ": " + Commons.I18n.formatNumber(root.brightnessPercent) + "%"
      : strings.t("monitor.title")
    onPressed: function(b) {
      if (b === Qt.LeftButton) root.toggle()
    }
    onWheelMoved: function(delta) {
      var target = root.selectedMonitorName || root.focusedMonitor
      if (!root.brightnessAvailable && !root.monitorHasBrightness(target)) return
      root.wheelAccumulator += delta
      if (Math.abs(root.wheelAccumulator) < 120) return
      var steps = Math.trunc(root.wheelAccumulator / 120)
      root.wheelAccumulator -= steps * 120
      var next = Model.clampBrightness(root.monitorBrightness(target) + steps * 5)
      root.setMonitorBrightness(target, next)
      root.showBrightnessOsd(next)
    }
  }

  // ---- Popup Displays Panel ----
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(424))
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
        spacing: Style.space(12)

        // ---- Header ----
        Item {
          width: parent.width
          implicitHeight: Math.max(titleRow.implicitHeight, identifyBtn.implicitHeight)

          Row {
            id: titleRow
            anchors.left: parent.left
            anchors.right: identifyBtn.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: "Displays"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }
            Text {
              textFormat: Text.PlainText
              text: root.activeDraft ? "— " + root.activeDraft.name : ""
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              elide: Text.ElideRight
            }
          }

          Button {
            id: identifyBtn
            text: "Identify"
            fontSize: Style.font.bodySmall
            foreground: root.foreground
            fontFamily: root.fontFamily
            bordered: true
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(4)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            onClicked: root.triggerIdentify()
          }
        }

        // ---- Interactive Monitor Layout Canvas ----
        Rectangle {
          id: stage
          width: parent.width
          height: Style.space(156)
          radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(6)
          color: root.cardBg
          border.width: 1
          border.color: root.cardBorder
          clip: true

          readonly property var list: root.draftDisplays.length > 0 ? root.draftDisplays : root.displays
          readonly property var bounds: {
            var arr = list
            if (!arr || arr.length === 0) return { minX: 0, minY: 0, spanW: 1920, spanH: 1080, scale: 0.08, offX: 0, offY: 0 }
            var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
            var fallbackX = 0
            for (var i = 0; i < arr.length; i++) {
              var m = arr[i]
              var lw = root.logicalWidth(m)
              var lh = root.logicalHeight(m)
              var mx = m.enabled ? Number(m.x || 0) : fallbackX
              var my = m.enabled ? Number(m.y || 0) : 0
              if (!m.enabled) fallbackX += lw + 120
              if (mx < minX) minX = mx
              if (my < minY) minY = my
              if (mx + lw > maxX) maxX = mx + lw
              if (my + lh > maxY) maxY = my + lh
            }
            var spanW = Math.max(400, maxX - minX)
            var spanH = Math.max(300, maxY - minY)
            var pad = Style.space(22)
            var availW = Math.max(60, stage.width - pad * 2)
            var availH = Math.max(60, stage.height - pad * 2)
            var sc = Math.min(availW / spanW, availH / spanH)
            // Cap max scale so a single monitor stays well-proportioned inside the stage
            sc = Math.min(sc, 0.088)
            var drawW = spanW * sc
            var drawH = spanH * sc
            return {
              minX: minX,
              minY: minY,
              spanW: spanW,
              spanH: spanH,
              scale: sc,
              offX: (stage.width - drawW) / 2,
              offY: (stage.height - drawH) / 2
            }
          }

          Repeater {
            model: stage.list

            Rectangle {
              id: monTile
              required property var modelData
              required property int index

              readonly property bool selected: root.activeDraft && root.activeDraft.name === modelData.name
              readonly property real lw: root.logicalWidth(modelData)
              readonly property real lh: root.logicalHeight(modelData)
              readonly property real baseX: stage.bounds.offX + ((Number(modelData.x) || 0) - stage.bounds.minX) * stage.bounds.scale
              readonly property real baseY: stage.bounds.offY + ((Number(modelData.y) || 0) - stage.bounds.minY) * stage.bounds.scale

              property bool dragging: false
              property real dragOffsetX: 0
              property real dragOffsetY: 0
              x: baseX + dragOffsetX
              y: baseY + dragOffsetY
              width: Math.max(Style.space(44), Math.round(lw * stage.bounds.scale))
              height: Math.max(Style.space(36), Math.round(lh * stage.bounds.scale))
              radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(4)) : Style.space(3)
              color: selected ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10) : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
              border.width: selected ? 1.5 : 1
              border.color: selected ? root.accent : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.25)
              opacity: modelData.enabled ? 1.0 : 0.45
              z: selected ? 10 : 1

              // Top bar preview strip inside selected/active monitor
              Rectangle {
                visible: modelData.enabled
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: 1
                height: Math.max(Style.space(4), Math.round(parent.height * 0.08))
                color: selected ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.28) : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10)
              }

              Column {
                anchors.centerIn: parent
                spacing: Style.space(1)

                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  textFormat: Text.PlainText
                  text: String(modelData.name || "")
                  color: selected ? root.accent : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: selected
                }
                Text {
                  visible: !modelData.enabled
                  anchors.horizontalCenter: parent.horizontalCenter
                  textFormat: Text.PlainText
                  text: "(off)"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: stage.list.length > 1 && modelData.enabled ? Qt.OpenHandCursor : Qt.PointingHandCursor
                property real pressStageX: 0
                property real pressStageY: 0

                onPressed: function(mouse) {
                  root.selectedMonitorName = modelData.name
                  var pt = mapToItem(stage, mouse.x, mouse.y)
                  pressStageX = pt.x
                  pressStageY = pt.y
                  monTile.dragOffsetX = 0
                  monTile.dragOffsetY = 0
                  monTile.dragging = false
                }

                onPositionChanged: function(mouse) {
                  if (!(mouse.buttons & Qt.LeftButton)) return
                  if (stage.list.length < 2 || !modelData.enabled) return
                  var pt = mapToItem(stage, mouse.x, mouse.y)
                  var dx = pt.x - pressStageX
                  var dy = pt.y - pressStageY
                  if (!monTile.dragging && (Math.abs(dx) > 4 || Math.abs(dy) > 4)) {
                    monTile.dragging = true
                  }
                  if (monTile.dragging) {
                    var clampedX = Math.max(0, Math.min(stage.width - monTile.width, monTile.baseX + dx))
                    var clampedY = Math.max(0, Math.min(stage.height - monTile.height, monTile.baseY + dy))
                    monTile.dragOffsetX = clampedX - monTile.baseX
                    monTile.dragOffsetY = clampedY - monTile.baseY
                  }
                }

                onReleased: {
                  if (!monTile.dragging) return
                  monTile.dragging = false
                  var sc = stage.bounds.scale > 0 ? stage.bounds.scale : 0.08
                  var dropX = monTile.baseX + monTile.dragOffsetX
                  var dropY = monTile.baseY + monTile.dragOffsetY
                  monTile.dragOffsetX = 0
                  monTile.dragOffsetY = 0
                  var newX = Math.round(stage.bounds.minX + (dropX - stage.bounds.offX) / sc)
                  var newY = Math.round(stage.bounds.minY + (dropY - stage.bounds.offY) / sc)
                  // Snap to nearest neighbor edge if another monitor exists
                  var others = stage.list.filter(function(o) { return o.name !== modelData.name && o.enabled })
                  if (others.length > 0) {
                    var ref = others[0]
                    var refX = Number(ref.x) || 0
                    var refY = Number(ref.y) || 0
                    var refW = root.logicalWidth(ref)
                    var refH = root.logicalHeight(ref)
                    var myW = monTile.lw
                    var myH = monTile.lh
                    var cx = newX + myW / 2
                    var cy = newY + myH / 2
                    var rcx = refX + refW / 2
                    var rcy = refY + refH / 2
                    if (Math.abs(cx - rcx) >= Math.abs(cy - rcy)) {
                      newX = cx < rcx ? Math.round(refX - myW) : Math.round(refX + refW)
                      newY = Math.round(refY)
                    } else {
                      newX = Math.round(refX)
                      newY = cy < rcy ? Math.round(refY - myH) : Math.round(refY + refH)
                    }
                  }
                  root.updateDraft(modelData.name, { x: newX, y: newY })
                }

                onCanceled: {
                  monTile.dragging = false
                  monTile.dragOffsetX = 0
                  monTile.dragOffsetY = 0
                }
              }
            }
          }
        }

        // ---- Brightness for Selected Monitor ----
        Column {
          id: brightnessSection
          readonly property string targetName: root.activeDraft ? root.activeDraft.name : root.focusedMonitor
          readonly property bool supported: root.monitorHasBrightness(targetName) || (root.brightnessAvailable && targetName === root.focusedMonitor)
          readonly property int currentVal: Math.round(
            bSlider.dragging ? bSlider.liveValue : root.monitorBrightness(targetName)
          )

          visible: supported
          width: parent.width
          spacing: Style.space(2)

          Item {
            width: parent.width
            implicitHeight: Math.max(bLabel.implicitHeight, bVal.implicitHeight)

            Row {
              id: bLabel
              spacing: Style.space(5)
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter

              Text {
                textFormat: Text.PlainText
                text: "󰃠"
                color: root.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                anchors.verticalCenter: parent.verticalCenter
              }
              Text {
                textFormat: Text.PlainText
                text: "Brightness (" + brightnessSection.targetName + ")"
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            Text {
              id: bVal
              textFormat: Text.PlainText
              text: Commons.I18n.formatNumber(brightnessSection.currentVal) + "%"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          PanelSlider {
            id: bSlider
            bar: root.bar
            width: parent.width
            minimum: 1
            maximum: 100
            step: 1
            value: root.monitorBrightness(brightnessSection.targetName)
            integer: true
            onMoved: function(v) { root.previewMonitorBrightness(brightnessSection.targetName, v) }
            onReleased: function(v) {
              if (brightnessDebounce.pendingMonitor === brightnessSection.targetName) {
                brightnessDebounce.stop()
                brightnessDebounce.pendingMonitor = ""
              }
              root.setMonitorBrightness(brightnessSection.targetName, v)
            }
          }
        }

        // ---- 2x2 Display Settings Grid ----
        Column {
          width: parent.width
          spacing: Style.space(8)
          enabled: !!root.activeDraft

          Row {
            width: parent.width
            spacing: Style.space(10)

            Dropdown {
              width: (parent.width - parent.spacing) / 2
              label: "Resolution"
              fontFamily: root.fontFamily
              options: root.resolutionOptions(root.activeDraft)
              value: root.activeDraft ? (root.activeDraft.width + "x" + root.activeDraft.height) : ""
              onChanged: function(val) {
                if (!root.activeDraft) return
                var parts = String(val).split("x")
                if (parts.length !== 2) return
                var nw = Number(parts[0])
                var nh = Number(parts[1])
                var patch = { width: nw, height: nh }
                // Pick best matching refresh rate for new resolution
                var temp = Object.assign({}, root.activeDraft, patch)
                var refs = root.refreshOptions(temp)
                if (refs.length > 0) patch.refreshRate = Number(refs[0].value)
                root.updateDraft(root.activeDraft.name, patch)
              }
            }

            Dropdown {
              width: (parent.width - parent.spacing) / 2
              label: "Refresh"
              fontFamily: root.fontFamily
              options: root.refreshOptions(root.activeDraft)
              value: root.currentRefreshValue(root.activeDraft)
              onChanged: function(val) {
                if (!root.activeDraft) return
                var hz = Number(val)
                if (isFinite(hz)) root.updateDraft(root.activeDraft.name, { refreshRate: hz })
              }
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(10)

            Dropdown {
              width: (parent.width - parent.spacing) / 2
              label: "Scale"
              fontFamily: root.fontFamily
              options: root.scaleOptions(root.activeDraft)
              value: root.currentScaleValue(root.activeDraft)
              onChanged: function(val) {
                if (!root.activeDraft) return
                var sc = Number(val)
                if (isFinite(sc) && sc > 0) root.updateDraft(root.activeDraft.name, { scale: sc })
              }
            }

            Dropdown {
              width: (parent.width - parent.spacing) / 2
              label: "Orientation"
              fontFamily: root.fontFamily
              options: root.orientationOptions
              value: root.activeDraft ? String(Number(root.activeDraft.transform) || 0) : "0"
              onChanged: function(val) {
                if (!root.activeDraft) return
                var tr = parseInt(val, 10)
                if (isFinite(tr)) root.updateDraft(root.activeDraft.name, { transform: tr })
              }
            }
          }
        }

        // ---- Output Actions (Disable output / Primary) ----
        Row {
          width: parent.width
          spacing: Style.space(10)

          Button {
            width: (parent.width - parent.spacing) / 2
            text: root.activeDraft && !root.activeDraft.enabled ? "Enable output" : "Disable output"
            fontSize: Style.font.bodySmall
            foreground: root.foreground
            fontFamily: root.fontFamily
            bordered: true
            enabled: !!root.activeDraft && (!root.activeDraft.enabled || root.activeDraftCount > 1)
            onClicked: {
              if (!root.activeDraft) return
              root.updateDraft(root.activeDraft.name, { enabled: !root.activeDraft.enabled })
            }
          }

          Button {
            width: (parent.width - parent.spacing) / 2
            text: "Primary"
            fontSize: Style.font.bodySmall
            foreground: root.foreground
            fontFamily: root.fontFamily
            bordered: true
            active: !!root.activeDraft && root.activeDraft.enabled && Number(root.activeDraft.x) === 0 && Number(root.activeDraft.y) === 0
            enabled: !!root.activeDraft && root.activeDraft.enabled
            onClicked: {
              if (root.activeDraft) root.makePrimary(root.activeDraft.name)
            }
          }
        }

        // ---- Footer (Active count + Revert / Apply) ----
        Item {
          width: parent.width
          implicitHeight: Math.max(activeText.implicitHeight, footerBtns.implicitHeight)

          Text {
            id: activeText
            textFormat: Text.PlainText
            text: root.activeDraftCount + " active"
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
          }

          Row {
            id: footerBtns
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)

            Button {
              text: "Revert"
              fontSize: Style.font.bodySmall
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              horizontalPadding: Style.space(12)
              verticalPadding: Style.space(4)
              enabled: root.dirty && !actionProc.running
              onClicked: root.revertDraft()
            }

            Button {
              text: "Apply"
              fontSize: Style.font.bodySmall
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              active: root.dirty
              horizontalPadding: Style.space(12)
              verticalPadding: Style.space(4)
              enabled: root.dirty && !actionProc.running
              onClicked: root.applyDraft()
            }
          }
        }
      }
    }
  }
}
