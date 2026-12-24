import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root

  moduleName: "rafi.system-monitor"
  ipcTarget: "rafi.system-monitor"
  manageIpc: false

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.activeView = "dashboard"; root.open() }
    function close(): void { root.close() }
    function show(): void { root.activeView = "dashboard"; root.open() }
    function hide(): void { root.close() }
    function toggle(): void {
      if (!root.opened) root.activeView = "dashboard"
      root.toggle()
    }
    function openSettings(): void {
      root.activeView = "settings"
      if (!root.opened) root.open()
    }
    function openTasks(): void {
      root.activeView = "tasks"
      if (!root.opened) root.open()
      else root.pollNow()
    }
    function openTasksTab(tabName: string): void {
      var t = String(tabName || "").toLowerCase()
      if (t === "apps" || t === "processes" || t === "startup") root.taskTab = t
      root.activeView = "tasks"
      if (!root.opened) root.open()
      else root.pollNow()
    }
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property color foreground: Commons.Color.popups.text
  readonly property color surface: Commons.Color.popups.background
  readonly property color accent: {
    if (accentPreset === "blue") return "#72a8e8"
    if (accentPreset === "green") return netDownColor
    if (accentPreset === "purple") return themePurple
    if (accentPreset === "red") return urgent
    return Commons.Color.accent
  }
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color warning: Commons.Color.warning
  readonly property color muted: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.62)
  readonly property color dim: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.45)
  readonly property color cardBg: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.035)
  readonly property color cardBorder: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.12)
  readonly property color trackColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.12)
  readonly property color warmColor: Qt.tint(accent, Qt.rgba(urgent.r, urgent.g, urgent.b, 0.68))
  property color netDownColor: "#adda78"
  property color themePurple: "#b993bf"
  readonly property color barBlueColor: "#72a8e8"
  readonly property color netUpColor: urgent
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  function parseThemeColors(raw) {
    var txt = String(raw || "")
    var gm = txt.match(/^\s*green\s*=\s*["']?(#[0-9A-Fa-f]{6})["']?/m)
    netDownColor = gm ? gm[1] : "#adda78"
    var mm = txt.match(/^\s*magenta\s*=\s*["']?(#[0-9A-Fa-f]{6})["']?/m)
    themePurple = mm ? mm[1] : "#b993bf"
  }

  FileView {
    id: themeGreenFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: true
    printErrors: false
    onLoaded: root.parseThemeColors(text())
    onFileChanged: reload()
  }

  Connections {
    target: Commons.Color
    function onForegroundChanged() { themeGreenFile.reload() }
    function onAccentChanged() { themeGreenFile.reload() }
  }

  // Settings
  readonly property bool showCpu: setting("showCpu", true) !== false
  readonly property bool showTemp: setting("showTemp", true) !== false
  readonly property bool showRam: setting("showRam", true) !== false
  readonly property bool showGpu: setting("showGpu", true) !== false
  readonly property bool showNetDown: setting("showNetDown", true) !== false
  readonly property bool showNetUp: setting("showNetUp", false) === true
  readonly property bool showCores: setting("showCores", true) !== false
  readonly property bool showThermals: setting("showThermals", true) !== false
  readonly property bool showNetwork: setting("showNetwork", true) !== false
  readonly property bool showProcesses: setting("showProcesses", true) !== false
  readonly property real refreshIntervalSec: Math.max(0.5, Math.min(10, Number(setting("refreshIntervalSec", 1)) || 1))
  readonly property string tempUnit: String(setting("tempUnit", "C")) === "F" ? "F" : "C"
  readonly property string netUnit: String(setting("netUnit", "bytes")) === "bits" ? "bits" : "bytes"
  function processSortFallback() {
    var s = String(setting("processSort", "cpu"))
    if (s === "ram" || s === "gpu") return s
    return "cpu"
  }
  property string selectedSort: "cpu"
  readonly property string processSort: selectedSort
  readonly property bool groupProcesses: true
  readonly property int processCount: Math.max(3, Math.min(12, Number(setting("processCount", 5)) || 5))
  readonly property string accentPreset: {
    var p = String(setting("accentPreset", "orange"))
    if (p === "blue" || p === "green" || p === "purple" || p === "red") return p
    return "orange"
  }

  property string activeView: "dashboard" // "dashboard" | "tasks" | "settings"
  readonly property bool settingsOpen: activeView === "settings"
  readonly property bool tasksOpen: activeView === "tasks"

  // Task Manager state
  property string taskTab: "apps" // "apps" | "processes" | "startup"
  property string taskSortBy: "ram" // "name" | "cpu" | "ram"
  property bool taskSortAsc: false
  property bool taskUserOnly: true
  property string taskSearch: ""
  property string selectedTaskKey: ""
  property string confirmCriticalKey: ""
  property string taskStatusMsg: ""
  property string pendingKillLabel: ""
  property var taskApps: []
  property var taskAllProcesses: []
  property var expandedTaskGroups: ({})
  property var startupItems: []
  property string selectedStartupId: ""
  property string startupStatusMsg: ""
  property string pendingStartupLabel: ""

  function toggleTaskGroupExpanded(name) {
    var key = String(name || "")
    if (!key) return
    var next = {}
    var cur = expandedTaskGroups || {}
    for (var k in cur) {
      if (cur[k]) next[k] = true
    }
    if (next[key]) delete next[key]
    else next[key] = true
    expandedTaskGroups = next
  }

  function isTaskGroupExpanded(name) {
    var cur = expandedTaskGroups || {}
    return cur[String(name || "")] === true
  }

  readonly property var filteredStartupItems: {
    var q = String(taskSearch || "").replace(/^\s+|\s+$/g, "").toLowerCase()
    var list = startupItems || []
    if (!q) return list
    var out = []
    for (var i = 0; i < list.length; i++) {
      var it = list[i]
      var hay = (String(it.name || "") + " " + String(it.exec || "") + " " + String(it.description || "") + " " + String(it.id || "")).toLowerCase()
      if (hay.indexOf(q) !== -1) out.push(it)
    }
    return out
  }

  readonly property var selectedStartupItem: {
    var list = filteredStartupItems || []
    for (var i = 0; i < list.length; i++) {
      if (String(list[i].id || "") === selectedStartupId) return list[i]
    }
    return null
  }

  readonly property int enabledStartupCount: {
    var list = startupItems || []
    var count = 0
    for (var i = 0; i < list.length; i++) {
      if (list[i].enabled === true) count++
    }
    return count
  }

  function toggleStartupItem(fileId, enable, labelName) {
    var idStr = String(fileId || "")
    if (!/^[A-Za-z0-9._-]+\.(desktop|service|timer)$/.test(idStr)) return
    if (startupToggleProc.running) return
    pendingStartupLabel = (enable ? "Enabled " : "Disabled ") + String(labelName || idStr)
    startupToggleProc.command = [root.collectorScript, "--toggle-startup", idStr, enable ? "enable" : "disable"]
    startupToggleProc.running = true
  }

  // Live metrics state
  property real prevCpuTotal: -1
  property real prevCpuIdle: -1
  property real cpuPercent: 0
  property int cpuTempC: -1
  property real memTotalBytes: 0
  property real memUsedBytes: 0
  property real memAvailableBytes: 0
  property real memCachedBytes: 0
  property real swapTotalBytes: 0
  property real swapUsedBytes: 0
  property bool gpuPresent: false
  property real gpuPercent: 0
  property int gpuTempC: -1
  property int gpuPowerW: -1
  property int gpuClockMhz: -1
  property int gpuMaxClockMhz: -1
  property string gpuName: ""
  property string gpuDriver: ""
  property real gpuVramUsedBytes: 0
  property real gpuVramTotalBytes: 0

  property string hostname: "omarchy"
  property string omarchyVersion: ""
  property int uptimeSec: 0
  property string cpuModel: "Processor"
  property int cpuCores: 1
  property int cpuThreads: 1
  property real cpuFreqGhz: 0
  property var cpuCoreLoads: []
  property real load1: 0
  property real load5: 0
  property real load15: 0

  property int nvmeTempC: -1
  property int fanRpm: -1

  property bool netPresent: false
  property bool netWireless: false
  property string netIface: ""
  property string netIp: ""
  property real netRxBytes: 0
  property real netTxBytes: 0
  property real netRxBps: 0
  property real netTxBps: 0

  property bool zramPresent: false
  property string zramName: "zram0"
  property string zramAlgo: "zstd"
  property real zramDiskBytes: 0
  property real zramOrigBytes: 0
  property real zramComprBytes: 0
  property real zramMemUsedBytes: 0
  property real zramRatio: 0

  property int storageMountedCount: 0
  property var storageDrives: []
  property var rawProcesses: []
  property var expandedGroups: ({})

  function toggleGroupExpanded(name) {
    var key = String(name || "")
    if (!key) return
    var next = {}
    var cur = expandedGroups || {}
    for (var k in cur) {
      if (cur[k]) next[k] = true
    }
    if (next[key]) delete next[key]
    else next[key] = true
    expandedGroups = next
  }

  function isGroupExpanded(name) {
    var cur = expandedGroups || {}
    return cur[String(name || "")] === true
  }

  function processGpuMemBytes(item) {
    if (!item) return 0
    var vram = Number(item.gpuVramBytes) || 0
    var gtt = Number(item.gpuGttBytes) || 0
    return vram > 0 ? vram : gtt
  }

  function formatProcessRight(item) {
    if (!item) return ""
    var cpuVal = Math.round(Number(item.cpu) || 0)
    if (root.processSort === "gpu") {
      var gpuVal = Number(item.gpu) || 0
      var gpuStr = gpuVal >= 10 || gpuVal === 0 ? Math.round(gpuVal) + "%" : gpuVal.toFixed(1) + "%"
      var gmem = processGpuMemBytes(item)
      return "GPU " + gpuStr + " • " + (gmem > 0 ? root.formatSize(gmem, true) : root.formatSize(item.rssBytes, true))
    }
    if (root.processSort === "cpu") {
      return "CPU " + cpuVal + "% • " + root.formatSize(item.rssBytes, true)
    }
    return root.formatSize(item.rssBytes, true) + " • CPU " + cpuVal + "%"
  }

  function processFraction(item) {
    if (!item) return 0.02
    if (root.processSort === "gpu") {
      if (root.topProcessMaxGpu > 0) {
        return Math.max(0.02, Math.min(1, (Number(item.gpu) || 0) / root.topProcessMaxGpu))
      }
      return Math.max(0.02, Math.min(1, processGpuMemBytes(item) / root.topProcessMaxGpuMem))
    }
    var val = root.processSort === "cpu" ? (Number(item.cpu) || 0) : (Number(item.rssBytes) || 0)
    return Math.max(0.02, Math.min(1, val / root.topProcessMaxMetric))
  }

  function sortProcessItems(list) {
    var mode = root.processSort
    list.sort(function(a, b) {
      if (mode === "gpu") {
        if (b.gpu !== a.gpu) return b.gpu - a.gpu
        var bv = Number(b.gpuVramBytes) || 0
        var av = Number(a.gpuVramBytes) || 0
        if (bv !== av) return bv - av
        var bg = Number(b.gpuGttBytes) || 0
        var ag = Number(a.gpuGttBytes) || 0
        if (bg !== ag) return bg - ag
        if (b.rssBytes !== a.rssBytes) return b.rssBytes - a.rssBytes
        return b.cpu - a.cpu
      }
      if (mode === "cpu") {
        if (b.cpu !== a.cpu) return b.cpu - a.cpu
        if (b.rssBytes !== a.rssBytes) return b.rssBytes - a.rssBytes
        return b.gpu - a.gpu
      }
      if (b.rssBytes !== a.rssBytes) return b.rssBytes - a.rssBytes
      if (b.cpu !== a.cpu) return b.cpu - a.cpu
      return b.gpu - a.gpu
    })
  }

  property var cpuHistory: []
  property int cpuHistoryVersion: 0
  property var memHistory: []
  property int memHistoryVersion: 0
  property var gpuHistory: []
  property int gpuHistoryVersion: 0
  property var netDownHistory: []
  property var netUpHistory: []
  property int netHistoryVersion: 0

  readonly property real ramPercent: memTotalBytes > 0 ? Math.max(0, Math.min(100, Math.round((memUsedBytes / memTotalBytes) * 100))) : 0
  readonly property int swapPercent: swapTotalBytes > 0 ? Math.max(0, Math.min(100, Math.round((swapUsedBytes / swapTotalBytes) * 100))) : 0
  readonly property string collectorScript: decodeURIComponent(Qt.resolvedUrl("collect.sh").toString().replace(/^file:\/\//, ""))

  readonly property var displayedProcesses: {
    var src = rawProcesses || []
    if (src.length === 0) return []
    var map = {}
    for (var i = 0; i < src.length; i++) {
      var p = src[i]
      var key = String(p.name || "process")
      var child = {
        name: key,
        pid: Number(p.pid) || 0,
        cpu: Number(p.cpu) || 0,
        rssBytes: Number(p.rssBytes) || 0,
        gpu: Number(p.gpu) || 0,
        gpuVramBytes: Number(p.gpuVramBytes) || 0,
        gpuGttBytes: Number(p.gpuGttBytes) || 0
      }
      if (!map[key]) {
        map[key] = {
          name: key,
          pid: child.pid,
          count: 1,
          cpu: child.cpu,
          rssBytes: child.rssBytes,
          gpu: child.gpu,
          gpuVramBytes: child.gpuVramBytes,
          gpuGttBytes: child.gpuGttBytes,
          topPidRss: child.rssBytes,
          items: [child]
        }
      } else {
        var g = map[key]
        g.count += 1
        g.cpu += child.cpu
        g.rssBytes += child.rssBytes
        g.gpu += child.gpu
        g.gpuVramBytes += child.gpuVramBytes
        g.gpuGttBytes += child.gpuGttBytes
        g.items.push(child)
        if (child.rssBytes > g.topPidRss) {
          g.topPidRss = child.rssBytes
          g.pid = child.pid
        }
      }
    }

    var items = []
    for (var k in map) {
      var grp = map[k]
      grp.gpu = Math.min(100, grp.gpu)
      root.sortProcessItems(grp.items)
      items.push(grp)
    }

    root.sortProcessItems(items)
    return items.slice(0, root.processCount)
  }

  readonly property real topProcessMaxMetric: {
    var list = displayedProcesses
    if (!list || list.length === 0) return 1
    if (processSort === "cpu") return Math.max(1, Number(list[0].cpu) || 1)
    return Math.max(1, Number(list[0].rssBytes) || 1)
  }

  readonly property real topProcessMaxGpu: {
    var list = displayedProcesses
    if (!list || list.length === 0) return 0
    var maxVal = 0
    for (var i = 0; i < list.length; i++) {
      var g = Number(list[i].gpu) || 0
      if (g > maxVal) maxVal = g
    }
    return maxVal
  }

  readonly property real topProcessMaxGpuMem: {
    var list = displayedProcesses
    if (!list || list.length === 0) return 1
    var maxVal = 1
    for (var i = 0; i < list.length; i++) {
      var gm = processGpuMemBytes(list[i])
      if (gm > maxVal) maxVal = gm
    }
    return maxVal
  }

  readonly property var taskRows: {
    var q = String(taskSearch || "").replace(/^\s+|\s+$/g, "").toLowerCase()
    var rows = []
    if (taskTab === "apps") {
      var apps = taskApps || []
      for (var i = 0; i < apps.length; i++) {
        var a = apps[i]
        var pidList = Array.isArray(a.pids) ? a.pids : []
        var bg = a.background === true
        var hay = (String(a.name || "") + " " + String(a.title || "") + " " + String(a.appClass || "") + " " + pidList.join(" ")).toLowerCase()
        if (q && hay.indexOf(q) === -1) continue
        var procLabel = strings.tn("processes.count", Number(a.processCount) || pidList.length).arg(Number(a.processCount) || pidList.length)
        var subtitle = bg
          ? strings.t("tasks.background") + " • " + procLabel
          : strings.tn("tasks.windows", Number(a.windowCount) || 1).arg(Number(a.windowCount) || 1) + " • " + procLabel
        rows.push({
          key: "app:" + String(a.appClass || a.name),
          kind: "app",
          name: String(a.name || "App"),
          appClass: String(a.appClass || ""),
          risk: "user",
          owned: true,
          background: bg,
          subtitle: subtitle,
          address: String(a.address || ""),
          pids: pidList,
          cpu: Number(a.cpu) || 0,
          rssBytes: Number(a.rssBytes) || 0
        })
      }
    } else if (taskTab === "processes") {
      var src = taskAllProcesses || []
      var map = {}
      for (var j = 0; j < src.length; j++) {
        var p = src[j]
        var pRisk = String(p.risk || "user")
        var pOwned = p.owned !== false
        if (taskUserOnly && (pRisk !== "user" || !pOwned)) continue
        var pname = String(p.name || "process")
        var childObj = {
          key: "pid:" + Number(p.pid),
          kind: "child",
          name: pname,
          appClass: pname,
          groupName: pname,
          risk: pRisk,
          owned: pOwned,
          subtitle: "PID " + Number(p.pid) + " • " + String(p.state || "S"),
          address: "",
          pids: [Number(p.pid)],
          cpu: Number(p.cpu) || 0,
          rssBytes: Number(p.rssBytes) || 0,
          hasChildren: false,
          isExpanded: false,
          childCount: 1
        }
        if (!map[pname]) {
          map[pname] = {
            key: "grp:" + pname,
            kind: "group",
            name: pname,
            appClass: pname,
            groupName: pname,
            risk: pRisk,
            owned: pOwned,
            pids: [Number(p.pid)],
            topPid: Number(p.pid),
            topPidRss: Number(p.rssBytes) || 0,
            cpu: Number(p.cpu) || 0,
            rssBytes: Number(p.rssBytes) || 0,
            members: [childObj]
          }
        } else {
          var g = map[pname]
          g.pids.push(Number(p.pid))
          g.cpu += Number(p.cpu) || 0
          g.rssBytes += Number(p.rssBytes) || 0
          g.members.push(childObj)
          if (pRisk === "critical") g.risk = "critical"
          else if (pRisk === "service" && g.risk === "user") g.risk = "service"
          if (!pOwned) g.owned = false
          if ((Number(p.rssBytes) || 0) > g.topPidRss) {
            g.topPidRss = Number(p.rssBytes) || 0
            g.topPid = Number(p.pid)
          }
        }
      }

      var groups = []
      for (var k in map) {
        var item = map[k]
        var hayG = (item.name + " " + item.pids.join(" ")).toLowerCase()
        if (q && hayG.indexOf(q) === -1) continue
        item.hasChildren = item.members.length > 1
        item.childCount = item.members.length
        item.isExpanded = item.hasChildren && root.isTaskGroupExpanded(item.name)
        item.subtitle = item.hasChildren
          ? strings.tn("processes.count", item.childCount).arg(item.childCount)
          : "PID " + item.topPid
        groups.push(item)
      }

      var gSortKey = root.taskSortBy
      var gAsc = root.taskSortAsc
      var cmpFn = function(x, y) {
        var cmp = 0
        if (gSortKey === "name") cmp = x.name.toLowerCase().localeCompare(y.name.toLowerCase())
        else if (gSortKey === "cpu") cmp = (x.cpu - y.cpu) || (x.rssBytes - y.rssBytes)
        else cmp = (x.rssBytes - y.rssBytes) || (x.cpu - y.cpu)
        return gAsc ? cmp : -cmp
      }
      groups.sort(cmpFn)

      for (var gi = 0; gi < groups.length; gi++) {
        var gr = groups[gi]
        rows.push(gr)
        if (gr.isExpanded) {
          gr.members.sort(cmpFn)
          for (var mi = 0; mi < gr.members.length; mi++) {
            rows.push(gr.members[mi])
          }
        }
      }
      return rows
    }

    var sortKey = root.taskSortBy
    var asc = root.taskSortAsc
    rows.sort(function(x, y) {
      var cmp = 0
      if (sortKey === "name") cmp = x.name.toLowerCase().localeCompare(y.name.toLowerCase())
      else if (sortKey === "cpu") cmp = (x.cpu - y.cpu) || (x.rssBytes - y.rssBytes)
      else cmp = (x.rssBytes - y.rssBytes) || (x.cpu - y.cpu)
      return asc ? cmp : -cmp
    })
    return rows
  }

  readonly property var selectedTaskItem: {
    var rows = taskRows
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].key === selectedTaskKey) return rows[i]
    }
    return null
  }

  property var taskIconCache: ({})

  function resolveTaskIcon(nameOrClass) {
    var cacheKey = String(nameOrClass || "")
    if (!cacheKey) return ""
    var cache = taskIconCache
    if (cache && Object.prototype.hasOwnProperty.call(cache, cacheKey)) return cache[cacheKey]
    var resolved = computeTaskIcon(cacheKey)
    if (cache) cache[cacheKey] = resolved
    return resolved
  }

  function computeTaskIcon(nameOrClass) {
    var s = String(nameOrClass || "").replace(/^[^\w]+/, "").trim()
    if (!s) return ""
    var low = s.toLowerCase()
    var slug = low.replace(/[^a-z0-9._-]+/g, "-")
    // Force full-color system icons where icon theme lookups return blank or dark monochrome glyphs
    var directFiles = {
      "fcitx": "file:///usr/share/icons/hicolor/128x128/apps/org.fcitx.Fcitx5.png",
      "fcitx5": "file:///usr/share/icons/hicolor/128x128/apps/org.fcitx.Fcitx5.png",
      "org.fcitx.fcitx5": "file:///usr/share/icons/hicolor/128x128/apps/org.fcitx.Fcitx5.png",
      "omarchy-fcitx5": "file:///usr/share/icons/hicolor/128x128/apps/org.fcitx.Fcitx5.png",
      "superwhisper": "file:///usr/share/icons/hicolor/128x128/apps/superwhisper.png",
      "superwhisper-indicator": "file:///usr/share/icons/hicolor/128x128/apps/superwhisper.png",
      "freedownloadmanager": "file:///usr/share/icons/hicolor/256x256/apps/freedownloadmanager.png",
      "fdm": "file:///usr/share/icons/hicolor/256x256/apps/freedownloadmanager.png",
      "1password": "file:///usr/share/icons/hicolor/256x256/apps/1password.png",
      "liminesnappersync": "file:///usr/share/icons/hicolor/128x128/apps/LimineSnapperSync.png",
      "limine-snapper-notify": "file:///usr/share/icons/hicolor/128x128/apps/LimineSnapperSync.png",
      "limine-restore-notify": "file:///usr/share/icons/hicolor/128x128/apps/LimineSnapperSync.png"
    }
    if (directFiles[low]) return directFiles[low]
    var aliases = {
      "chrome": ["google-chrome", "com.google.Chrome", "chromium"],
      "chrome_crashpad_handler": ["google-chrome"],
      "crashpad_handler": ["google-chrome"],
      "google-chrome": ["google-chrome", "com.google.Chrome"],
      "chromium": ["chromium", "chromium-browser"],
      "agy": ["omarchy-agent-agy"],
      "org.omarchy.agent": ["omarchy-agent-agy", "antigravity"],
      "antigravity": ["omarchy-agent-agy", "antigravity", "antigravity-ide"],
      "antigravity-ide": ["antigravity", "antigravity-ide"],
      "quickshell": ["org.quickshell", "quickshell"],
      "warp-taskbar": ["com.cloudflare.WarpTaskbar", "com.cloudflare.warp", "warp-taskbar"],
      "warp-svc": ["com.cloudflare.warp", "com.cloudflare.WarpTaskbar"],
      "cloudflare warp": ["com.cloudflare.WarpTaskbar", "com.cloudflare.warp"],
      "fdm": ["freedownloadmanager", "freedownloadmanager_fdm_up", "fdm"],
      "vscode": ["code", "code-oss", "visual-studio-code"],
      "code": ["code", "code-oss", "visual-studio-code"],
      "firefox": ["firefox"],
      "kitty": ["kitty"],
      "kitten": ["kitty"],
      "foot": ["foot"],
      "foot-server": ["foot"],
      "1password": ["1password"],
      "superwhisper": ["superwhisper"],
      "superwhisper-indicator": ["superwhisper"],
      "voxtype": ["voxtype"],
      "limine-snapper-notify": ["LimineSnapperSync"],
      "limine-restore-notify": ["LimineSnapperSync"],
      "fcitx5": ["org.fcitx.Fcitx5", "fcitx"],
      "org.fcitx.fcitx5": ["org.fcitx.Fcitx5", "fcitx"],
      "print-applet": ["printer"],
      "system-config-printer-applet": ["printer"]
    }
    var candidates = [s, slug]
    if (aliases[low]) {
      for (var ai = 0; ai < aliases[low].length; ai++) {
        candidates.push(aliases[low][ai])
      }
    }
    for (var i = 0; i < candidates.length; i++) {
      var cand = candidates[i]
      var p = Quickshell.iconPath(cand, true)
      if (p) return p
    }
    for (var j = 0; j < candidates.length; j++) {
      var entry = DesktopEntries.heuristicLookup(candidates[j])
      if (entry && entry.icon) {
        var ic = String(entry.icon)
        var resolved = ic.charAt(0) === "/" ? "file://" + encodeURI(ic) : Quickshell.iconPath(ic, true)
        if (resolved) return resolved
      }
    }
    return ""
  }

  function processFallbackGlyph(name) {
    var low = String(name || "").toLowerCase()
    if (low === "kitty" || low === "kitten" || low === "alacritty" || low === "foot" || low === "foot-server" || low === "ghostty"
        || low === "bash" || low === "zsh" || low === "sh" || low === "fish" || low === "socat"
        || low === "cat" || low === "head" || low === "sleep" || low === "waitpid" || low === "inotifywait") return "󰆍"
    if (low === "hyprland" || low === "start-hyprland" || low === "xwayland" || low === "greetd" || low === "uwsm"
        || low.indexOf("hyprlan") !== -1 || low.indexOf("monitor") !== -1) return "󰍹"
    if (low.indexOf("python") === 0) return "󰌠"
    if (low.indexOf("print") !== -1 || low === "cupsd") return "󰐪"
    if (low.indexOf("fcitx") !== -1) return "󰌌"
    if (low.indexOf("superwhisper") !== -1 || low.indexOf("voxtype") !== -1) return "󰍬"
    if (low === "bluetoothd" || low === "bt-agent" || low.indexOf("bluetooth") !== -1) return "󰂯"
    if (low === "networkmanager" || low === "nmcli" || low === "wpa_supplicant") return "󰖩"
    if (low === "pipewire" || low === "pipewire-pulse" || low === "wireplumber" || low === "pactl" || low === "rtkit-daemon" || low === "filter-chain" || low === "mpris-proxy") return "󰕾"
    if (low === "polkitd" || low.indexOf("keyring") !== -1 || low.indexOf("sleep-lock") !== -1 || low === "gcr-ssh-agent" || low === "p11-kit-server") return "󰌾"
    if (low === "upowerd" || low.indexOf("power-profiles") !== -1) return "󰚥"
    if (low === "udisksd" || low.indexOf("gvfs") !== -1 || low.indexOf("drive") !== -1 || low === "fusermount3"
        || low.indexOf("diskutility") !== -1 || low === "xdg-user-dirs" || low === "xdg-user-dirs-update") return "󰋊"
    if (low === "wl-copy" || low === "wl-paste") return "󰆏"
    if (low.indexOf("clock") !== -1 || low.indexOf("timesyn") !== -1) return "󰅐"
    if (low.indexOf("crash") !== -1 || low.indexOf("bug") !== -1) return "󰨰"
    if (low.indexOf("migrate") !== -1 || low.indexOf("notify") !== -1 || low === "fumon") return "󰂜"
    if (low === "gpu-screen-recorder" || low === "hyprsunset") return "󰍹"
    if (low === "systemd" || low.indexOf("systemd-") === 0 || low === "(sd-pam)" || low.indexOf("dbus-") === 0
        || low === "dconf-service" || low.indexOf("xdg-") === 0 || low.indexOf("at-spi") === 0
        || low === "gdbus" || low === "systemctl" || low === "journalctl" || low === "owed" || low === "warp-svc"
        || low.indexOf("podman") === 0 || low.indexOf("omarchy-tailscale") === 0) return "󰒓"
    return "󰣆"
  }

  function setDashboardSort(mode) {
    var m = (mode === "ram" || mode === "gpu") ? mode : "cpu"
    root.selectedSort = m
    root.updateSetting("processSort", m)
  }

  function setTaskSort(col) {
    if (taskSortBy === col) taskSortAsc = !taskSortAsc
    else {
      taskSortBy = col
      taskSortAsc = (col === "name")
    }
  }

  function isCriticalTask(item) {
    if (!item) return false
    if (item.risk === "critical") return true
    var n = String(item.name || "").toLowerCase()
    return n === "hyprland" || n === "quickshell" || n === "systemd" || n === "dbus-daemon"
  }

  function isProtectedTask(item) {
    if (!item) return false
    return item.risk === "critical" || item.risk === "service"
  }

  function focusSelectedTask() {
    var item = selectedTaskItem
    if (!item || !item.address || !/^0x[0-9a-f]+$/i.test(item.address)) return
    Quickshell.execDetached(["hyprctl", "dispatch", "focuswindow", "address:" + item.address])
    root.close()
  }

  function stopSelectedTask(force) {
    var item = selectedTaskItem
    if (!item || !Array.isArray(item.pids) || item.pids.length === 0) return
    if (item.owned === false) {
      taskStatusMsg = strings.t("tasks.warnRoot")
      return
    }
    if (force && isCriticalTask(item)) {
      taskStatusMsg = strings.t("tasks.warnCritical")
      return
    }
    if (isProtectedTask(item) && confirmCriticalKey !== item.key) {
      confirmCriticalKey = item.key
      taskStatusMsg = isCriticalTask(item)
        ? "Click End task again to confirm stopping " + item.name
        : "Click again to confirm stopping service " + item.name
      return
    }
    confirmCriticalKey = ""
    var sig = force ? "-KILL" : "-TERM"
    var safePids = []
    for (var i = 0; i < item.pids.length; i++) {
      var p = parseInt(item.pids[i], 10)
      if (isFinite(p) && p > 1) safePids.push(String(p))
    }
    if (safePids.length === 0) return
    pendingKillLabel = (force ? "Force killed " : "Stopped ") + item.name
    killProc.command = ["kill", sig].concat(safePids)
    killProc.running = true
  }

  function updateSetting(key, value) {
    var entry = {}
    for (var k in root.settings) {
      if (k !== "id") entry[k] = root.settings[k]
    }
    entry[key] = value
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function") {
      root.bar.shell.updateEntryInline(root.moduleName, entry)
    }
  }

  function formatTemp(tempC) {
    var c = Number(tempC)
    if (!isFinite(c) || c < 0) return "—"
    if (tempUnit === "F") return Math.round(c * 9 / 5 + 32) + "°F"
    return Math.round(c) + "°C"
  }

  function formatTempNum(tempC) {
    var c = Number(tempC)
    if (!isFinite(c) || c < 0) return "—"
    if (tempUnit === "F") return Math.round(c * 9 / 5 + 32) + "°"
    return Math.round(c) + "°"
  }

  function tempTint(tempC, fallbackColor) {
    var c = Number(tempC)
    if (!isFinite(c) || c < 0) return fallbackColor
    if (c >= 85) return root.urgent
    if (c >= 70) return root.warning
    return fallbackColor
  }

  function formatGBDecimal(bytes) {
    var gb = Number(bytes) / (1024 * 1024 * 1024)
    if (!isFinite(gb) || gb < 0) return "0.0"
    return gb.toFixed(1)
  }

  function formatDiskGB(bytes) {
    var gb = Number(bytes) / (1024 * 1024 * 1024)
    if (!isFinite(gb) || gb < 0) return "0"
    return String(Math.round(gb))
  }

  function formatNetTotal(bytes) {
    var b = Number(bytes)
    if (!isFinite(b) || b < 0) return "0 B"
    if (b < 1024) return Math.round(b) + " B"
    if (b < 1024 * 1024) return (b / 1024).toFixed(1) + " KB"
    if (b < 1024 * 1024 * 1024) return (b / (1024 * 1024)).toFixed(1) + " MB"
    return (b / (1024 * 1024 * 1024)).toFixed(2) + " GB"
  }

  function formatNetRate(bps) {
    var b = Number(bps)
    if (!isFinite(b) || b < 0) b = 0
    if (netUnit === "bits") {
      var bits = b * 8
      if (bits < 1000) return Math.round(bits) + " bps"
      if (bits < 1000 * 1000) return (bits / 1000).toFixed(1) + " Kbps"
      if (bits < 1000 * 1000 * 1000) return (bits / (1000 * 1000)).toFixed(1) + " Mbps"
      return (bits / (1000 * 1000 * 1000)).toFixed(2) + " Gbps"
    }
    if (b < 1024) return Math.round(b) + " B/s"
    if (b < 1024 * 1024) return (b / 1024).toFixed(1) + " KB/s"
    if (b < 1024 * 1024 * 1024) return (b / (1024 * 1024)).toFixed(1) + " MB/s"
    return (b / (1024 * 1024 * 1024)).toFixed(2) + " GB/s"
  }

  function formatBarNet(bps) {
    var b = Number(bps)
    if (!isFinite(b) || b < 0) b = 0
    if (netUnit === "bits") {
      var bits = b * 8
      if (bits < 1000) return Math.round(bits) + "b"
      if (bits < 1000 * 1000) return Math.round(bits / 1000) + "k"
      if (bits < 1000 * 1000 * 1000) return (bits / (1000 * 1000)).toFixed(1) + "M"
      return (bits / (1000 * 1000 * 1000)).toFixed(1) + "G"
    }
    if (b < 1024) return Math.round(b / 1024) + "K"
    if (b < 1024 * 1024) return Math.round(b / 1024) + "K"
    if (b < 1024 * 1024 * 1024) return (b / (1024 * 1024)).toFixed(1) + "M"
    return (b / (1024 * 1024 * 1024)).toFixed(1) + "G"
  }

  function pushSample(arr, val) {
    var next = (arr || []).slice()
    next.push(val)
    if (next.length > 60) next = next.slice(next.length - 60)
    return next
  }

  function formatGiBShort(bytes) {
    var gb = Number(bytes) / (1024 * 1024 * 1024)
    if (!isFinite(gb) || gb < 0) return "0"
    return String(Math.round(gb))
  }

  function formatBarRam(used, total) {
    if (total <= 0) return "—"
    return formatGiBShort(used) + "/" + formatGiBShort(total) + "G"
  }

  function formatSize(bytes, forceOneDecimal) {
    var b = Number(bytes)
    if (!isFinite(b) || b < 0) return "—"
    var mib = b / (1024 * 1024)
    var gib = b / (1024 * 1024 * 1024)
    if (gib >= 100 && !forceOneDecimal) return Math.round(gib) + " GiB"
    if (gib >= 10 && !forceOneDecimal) return Math.round(gib) + " GiB"
    if (gib >= 0.45) return gib.toFixed(1) + " GiB"
    if (mib >= 10) return Math.round(mib) + " MiB"
    if (mib >= 0.1) return mib.toFixed(1) + " MiB"
    return Math.round(b / 1024) + " KiB"
  }

  function formatPairGiB(used, total) {
    if (total <= 0) return "—"
    var gib = total / (1024 * 1024 * 1024)
    if (gib >= 10) {
      return Math.round(used / (1024 * 1024 * 1024)) + " / " + Math.round(gib) + " GiB"
    }
    if (gib >= 1.0) {
      return (used / (1024 * 1024 * 1024)).toFixed(1) + " / " + gib.toFixed(1) + " GiB"
    }
    return Math.round(used / (1024 * 1024)) + " / " + Math.round(total / (1024 * 1024)) + " MiB"
  }

  function formatVramPair(used, total) {
    if (total <= 0) return "—"
    var gib = total / (1024 * 1024 * 1024)
    var pct = Math.round((used / total) * 100)
    if (gib >= 1.0) {
      return (used / (1024 * 1024 * 1024)).toFixed(1) + " / " + gib.toFixed(1) + " GiB (" + pct + "%)"
    }
    return Math.round(used / (1024 * 1024)) + " / " + Math.round(total / (1024 * 1024)) + " MiB (" + pct + "%)"
  }

  function formatUptime(sec) {
    var s = Math.max(0, Math.floor(Number(sec) || 0))
    var days = Math.floor(s / 86400)
    var hrs = Math.floor((s % 86400) / 3600)
    var mins = Math.floor((s % 3600) / 60)
    if (days > 0) return "up " + days + "d " + hrs + "h"
    if (hrs > 0) return "up " + hrs + "h " + mins + "m"
    return "up " + mins + "m"
  }

  function updateCpuUsage(totalJiffies, idleJiffies) {
    var t = Number(totalJiffies)
    var id = Number(idleJiffies)
    if (!isFinite(t) || !isFinite(id) || t <= 0) return
    if (prevCpuTotal >= 0 && t > prevCpuTotal) {
      var dt = t - prevCpuTotal
      var didle = Math.max(0, id - prevCpuIdle)
      var pct = Math.max(0, Math.min(100, Math.round(((dt - didle) / dt) * 100)))
      cpuPercent = pct
      var next = cpuHistory.slice()
      next.push(pct)
      if (next.length > 60) next = next.slice(next.length - 60)
      cpuHistory = next
      cpuHistoryVersion += 1
    }
    prevCpuTotal = t
    prevCpuIdle = id
  }

  function applyBarPayload(raw) {
    try {
      var d = JSON.parse(raw)
      updateCpuUsage(d.cpuTotal, d.cpuIdle)
      memTotalBytes = Number(d.memTotal) || 0
      memUsedBytes = Number(d.memUsed) || 0
      if (memTotalBytes > 0) {
        memHistory = pushSample(memHistory, ramPercent)
        memHistoryVersion += 1
      }
      cpuTempC = d.cpuTempC !== undefined ? Number(d.cpuTempC) : -1
      gpuPresent = d.gpuPresent === true
      if (gpuPresent && d.gpuLoad !== undefined && Number(d.gpuLoad) >= 0) {
        gpuPercent = Number(d.gpuLoad)
        gpuHistory = pushSample(gpuHistory, gpuPercent)
        gpuHistoryVersion += 1
      }
      if (d.netPresent === true) {
        netPresent = true
        netRxBps = Math.max(0, Number(d.netRxBps) || 0)
        netTxBps = Math.max(0, Number(d.netTxBps) || 0)
        netDownHistory = pushSample(netDownHistory, netRxBps)
        netUpHistory = pushSample(netUpHistory, netTxBps)
        netHistoryVersion += 1
      }
    } catch (e) {}
  }

  function applyFullPayload(raw) {
    try {
      var d = JSON.parse(raw)
      if (d.hostname) hostname = String(d.hostname)
      if (d.omarchyVersion) omarchyVersion = String(d.omarchyVersion)
      uptimeSec = Number(d.uptimeSec) || 0

      if (d.cpu) {
        cpuModel = String(d.cpu.model || "Processor")
        cpuCores = Math.max(1, Number(d.cpu.cores) || 1)
        cpuThreads = Math.max(1, Number(d.cpu.threads) || 1)
        cpuFreqGhz = Number(d.cpu.avgClockGhz) || 0
        cpuTempC = d.cpu.tempC !== undefined ? Number(d.cpu.tempC) : -1
        cpuCoreLoads = Array.isArray(d.cpu.coreLoads) ? d.cpu.coreLoads : []
        load1 = Number(d.cpu.load1) || 0
        load5 = Number(d.cpu.load5) || 0
        load15 = Number(d.cpu.load15) || 0
        updateCpuUsage(d.cpu.totalJiffies, d.cpu.idleJiffies)
      }

      if (d.memory) {
        memTotalBytes = Number(d.memory.totalBytes) || 0
        memUsedBytes = Number(d.memory.usedBytes) || 0
        memAvailableBytes = Number(d.memory.availableBytes) || 0
        memCachedBytes = Number(d.memory.cachedBytes) || 0
        swapTotalBytes = Number(d.memory.swapTotalBytes) || 0
        swapUsedBytes = Number(d.memory.swapUsedBytes) || 0
        if (memTotalBytes > 0) {
          memHistory = pushSample(memHistory, ramPercent)
          memHistoryVersion += 1
        }

        if (d.memory.zram && d.memory.zram.present) {
          zramPresent = true
          zramName = String(d.memory.zram.name || "zram0")
          zramAlgo = String(d.memory.zram.algo || "zstd")
          zramDiskBytes = Number(d.memory.zram.diskSizeBytes) || 0
          zramOrigBytes = Number(d.memory.zram.origBytes) || 0
          zramComprBytes = Number(d.memory.zram.comprBytes) || 0
          zramMemUsedBytes = Number(d.memory.zram.memUsedBytes) || 0
          zramRatio = Number(d.memory.zram.ratio) || 0
        } else {
          zramPresent = false
        }
      }

      if (d.storage) {
        storageMountedCount = Number(d.storage.mountedCount) || 0
        storageDrives = d.storage.drives || []
      }

      if (d.gpu && d.gpu.present) {
        gpuPresent = true
        gpuName = String(d.gpu.name || "GPU")
        gpuDriver = String(d.gpu.driver || "")
        gpuPercent = Number(d.gpu.loadPercent) || 0
        gpuTempC = d.gpu.tempC !== undefined ? Number(d.gpu.tempC) : -1
        gpuPowerW = d.gpu.powerW !== undefined ? Number(d.gpu.powerW) : -1
        gpuClockMhz = d.gpu.clockMhz !== undefined ? Number(d.gpu.clockMhz) : -1
        gpuMaxClockMhz = d.gpu.maxClockMhz !== undefined ? Number(d.gpu.maxClockMhz) : -1
        gpuVramUsedBytes = Number(d.gpu.vramUsedBytes) || 0
        gpuVramTotalBytes = Number(d.gpu.vramTotalBytes) || 0
        gpuHistory = pushSample(gpuHistory, gpuPercent)
        gpuHistoryVersion += 1
      } else {
        gpuPresent = false
      }

      if (d.thermals) {
        nvmeTempC = d.thermals.nvmeTempC !== undefined ? Number(d.thermals.nvmeTempC) : -1
        fanRpm = d.thermals.fanRpm !== undefined ? Number(d.thermals.fanRpm) : -1
      }

      if (d.network && d.network.present) {
        var newIface = String(d.network.iface || "")
        if (netIface !== "" && netIface !== newIface) {
          netDownHistory = []
          netUpHistory = []
        }
        netPresent = true
        netWireless = d.network.wireless === true
        netIface = newIface
        netIp = String(d.network.ip || "")
        netRxBytes = Number(d.network.rxBytes) || 0
        netTxBytes = Number(d.network.txBytes) || 0
        netRxBps = Math.max(0, Number(d.network.rxBps) || 0)
        netTxBps = Math.max(0, Number(d.network.txBps) || 0)
        netDownHistory = pushSample(netDownHistory, netRxBps)
        netUpHistory = pushSample(netUpHistory, netTxBps)
        netHistoryVersion += 1
      } else {
        netPresent = false
      }

      if (d.processes) {
        rawProcesses = d.processes
      }
    } catch (e) {}
  }

  function applyTasksPayload(raw) {
    try {
      var d = JSON.parse(raw)
      if (d.cpuTotal !== undefined && d.cpuIdle !== undefined) {
        updateCpuUsage(d.cpuTotal, d.cpuIdle)
      }
      if (d.memTotalBytes !== undefined) memTotalBytes = Number(d.memTotalBytes) || memTotalBytes
      if (d.memUsedBytes !== undefined) memUsedBytes = Number(d.memUsedBytes) || memUsedBytes
      taskApps = Array.isArray(d.apps) ? d.apps : []
      taskAllProcesses = Array.isArray(d.processes) ? d.processes : []
    } catch (e) {}
  }

  function applyStartupPayload(raw) {
    try {
      var d = JSON.parse(raw)
      if (Array.isArray(d.items)) {
        startupItems = d.items
      }
      if (d.ok === false && d.error) {
        startupStatusMsg = "Error: " + String(d.error)
      }
    } catch (e) {}
  }

  function pollNow() {
    if (root.opened && root.tasksOpen) {
      if (root.taskTab === "startup") {
        if (!startupProc.running) startupProc.running = true
      } else {
        if (!tasksProc.running) tasksProc.running = true
      }
    } else if (root.opened) {
      if (!fullProc.running) fullProc.running = true
    } else {
      if (!barProc.running) barProc.running = true
    }
  }

  onOpenedChanged: {
    if (opened) {
      confirmCriticalKey = ""
      taskStatusMsg = ""
      pollNow()
    }
  }

  onActiveViewChanged: {
    confirmCriticalKey = ""
    taskStatusMsg = ""
    if (root.opened) pollNow()
  }

  Component.onCompleted: {
    root.selectedSort = root.processSortFallback()
    pollNow()
  }

  Process {
    id: barProc
    command: [root.collectorScript, "--bar"]
    stdout: StdioCollector {
      onStreamFinished: root.applyBarPayload(text)
    }
  }

  Process {
    id: fullProc
    command: [root.collectorScript, "--full"]
    stdout: StdioCollector {
      onStreamFinished: root.applyFullPayload(text)
    }
  }

  Process {
    id: tasksProc
    command: [root.collectorScript, "--tasks"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyTasksPayload(text)
    }
  }

  Process {
    id: startupProc
    command: [root.collectorScript, "--startup"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStartupPayload(text)
    }
  }

  Process {
    id: startupToggleProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStartupPayload(text)
    }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.startupStatusMsg = root.pendingStartupLabel || "Updated startup app"
      } else if (root.startupStatusMsg === "") {
        root.startupStatusMsg = "Failed to update startup app"
      }
      root.pendingStartupLabel = ""
    }
  }

  Process {
    id: killProc
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.taskStatusMsg = root.pendingKillLabel || "Stopped process"
      } else {
        root.taskStatusMsg = "Unable to stop process (permission denied or exited)"
      }
      root.pendingKillLabel = ""
      tasksRefreshTimer.restart()
    }
  }

  Timer {
    id: tasksRefreshTimer
    interval: 220
    repeat: false
    onTriggered: root.pollNow()
  }

  Timer {
    id: pollTimer
    interval: root.tasksOpen ? 2000 : Math.round(root.refreshIntervalSec * 1000)
    running: true
    repeat: true
    onTriggered: root.pollNow()
  }

  readonly property real leftBarGap: barButton.vertical ? 0 : Style.space(14)
  implicitWidth: leftBarGap + barButton.implicitWidth
  implicitHeight: barButton.implicitHeight

  // ---- Bar Widget Button ----
  WidgetButton {
    id: barButton
    x: root.leftBarGap
    y: 0
    width: implicitWidth
    height: implicitHeight
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    fixedWidth: vertical ? barSize : Math.max(Style.space(28), barRow.implicitWidth + Style.space(16))
    fixedHeight: vertical ? Math.max(Style.space(28), barCol.implicitHeight + Style.space(12)) : barSize
    tooltipText: strings.t("tooltip.summary")
      .arg(Math.round(root.cpuPercent))
      .arg(root.formatTemp(root.cpuTempC))
      .arg(root.formatSize(root.memUsedBytes))
      .arg(root.formatSize(root.memTotalBytes))
      .arg(root.gpuPresent ? Math.round(root.gpuPercent) : 0)
    onPressed: function(button) {
      if (button === Qt.LeftButton) {
        if (root.opened && root.activeView !== "dashboard") {
          root.activeView = "dashboard"
        } else if (!root.opened) {
          root.activeView = "dashboard"
          root.open()
        } else {
          root.close()
        }
      } else if (button === Qt.RightButton) {
        if (!root.opened) {
          root.activeView = "tasks"
          root.open()
        } else if (!root.tasksOpen) {
          root.activeView = "tasks"
        } else {
          root.close()
        }
      } else if (button === Qt.MiddleButton) {
        if (!root.opened) {
          root.activeView = "settings"
          root.open()
        } else if (!root.settingsOpen) {
          root.activeView = "settings"
        } else {
          root.close()
        }
      }
    }

    Row {
      id: barRow
      visible: !barButton.vertical
      anchors.centerIn: parent
      spacing: Style.space(11)
      scale: barButton.pressScale

      // CPU
      Row {
        visible: root.showCpu
        spacing: Style.space(5)
        anchors.verticalCenter: parent.verticalCenter
        Text {
          textFormat: Text.PlainText
          text: "󰻠"
          color: root.barBlueColor
          font.family: barButton.fontFamily
          font.pixelSize: Style.bar.iconFont
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          textFormat: Text.PlainText
          text: Math.round(root.cpuPercent) + "%"
          color: barButton.foreground
          font.family: barButton.fontFamily
          font.pixelSize: Style.font.bodySmall
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      // Temp
      Row {
        visible: root.showTemp && root.cpuTempC >= 0
        spacing: Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        Text {
          textFormat: Text.PlainText
          text: ""
          color: root.tempTint(root.cpuTempC, root.warning)
          font.family: barButton.fontFamily
          font.pixelSize: Style.bar.iconFont
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          textFormat: Text.PlainText
          text: root.formatTempNum(root.cpuTempC)
          color: root.cpuTempC >= 85 ? root.urgent : barButton.foreground
          font.family: barButton.fontFamily
          font.pixelSize: Style.font.bodySmall
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      // Memory
      Row {
        visible: root.showRam && root.memTotalBytes > 0
        spacing: Style.space(5)
        anchors.verticalCenter: parent.verticalCenter
        Text {
          textFormat: Text.PlainText
          text: ""
          color: root.netDownColor
          font.family: barButton.fontFamily
          font.pixelSize: Style.bar.iconFont
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          textFormat: Text.PlainText
          text: root.ramPercent + "%"
          color: barButton.foreground
          font.family: barButton.fontFamily
          font.pixelSize: Style.font.bodySmall
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      // GPU
      Row {
        visible: root.showGpu && root.gpuPresent
        spacing: Style.space(5)
        anchors.verticalCenter: parent.verticalCenter
        Text {
          textFormat: Text.PlainText
          text: "󰢮"
          color: Commons.Color.accent
          font.family: barButton.fontFamily
          font.pixelSize: Style.bar.iconFont
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          textFormat: Text.PlainText
          text: Math.round(root.gpuPercent) + "%"
          color: barButton.foreground
          font.family: barButton.fontFamily
          font.pixelSize: Style.font.bodySmall
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      // Network Down
      Row {
        visible: root.showNetDown && root.netPresent
        spacing: Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        Text {
          textFormat: Text.PlainText
          text: "↓"
          color: root.netDownColor
          font.family: barButton.fontFamily
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          textFormat: Text.PlainText
          text: root.formatBarNet(root.netRxBps)
          color: barButton.foreground
          font.family: barButton.fontFamily
          font.pixelSize: Style.font.bodySmall
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      // Network Up
      Row {
        visible: root.showNetUp && root.netPresent
        spacing: Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        Text {
          textFormat: Text.PlainText
          text: "↑"
          color: root.netUpColor
          font.family: barButton.fontFamily
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          textFormat: Text.PlainText
          text: root.formatBarNet(root.netTxBps)
          color: barButton.foreground
          font.family: barButton.fontFamily
          font.pixelSize: Style.font.bodySmall
          anchors.verticalCenter: parent.verticalCenter
        }
      }
    }

    Column {
      id: barCol
      visible: barButton.vertical
      anchors.centerIn: parent
      spacing: Style.space(3)
      scale: barButton.pressScale

      Text {
        visible: root.showCpu
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: Math.round(root.cpuPercent) + "%"
        color: barButton.foreground
        font.family: barButton.fontFamily
        font.pixelSize: Style.font.caption
      }
      Text {
        visible: root.showTemp && root.cpuTempC >= 0
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: root.formatTemp(root.cpuTempC)
        color: root.tempTint(root.cpuTempC, barButton.foreground)
        font.family: barButton.fontFamily
        font.pixelSize: Style.font.caption
      }
      Text {
        visible: root.showRam && root.memTotalBytes > 0
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: root.formatGiBShort(root.memUsedBytes) + "G"
        color: barButton.foreground
        font.family: barButton.fontFamily
        font.pixelSize: Style.font.caption
      }
    }
  }

  // ---- Popup Dashboard Panel ----
  KeyboardPanel {
    id: panel
    anchorItem: barButton
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(424))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: root.settingsOpen ? settingsCol.implicitHeight : (root.tasksOpen ? tasksCol.implicitHeight : scrollView.height)

      onCloseRequested: {
        if (root.tasksOpen && root.taskSearch !== "") {
          root.taskSearch = ""
          taskSearchInput.text = ""
        } else if (root.activeView !== "dashboard") {
          root.activeView = "dashboard"
        } else {
          root.close()
        }
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_R && !taskSearchInput.activeFocus) {
          root.pollNow()
          event.accepted = true
        }
      }

      Flickable {
        id: scrollView
        visible: root.activeView === "dashboard"
        width: parent.width
        height: Math.min(contentHeight, Math.max(Style.space(260), panel.availableCardHeight - panel.verticalContentInset))
        contentWidth: width
        contentHeight: mainColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        ScrollBar.vertical: ScrollBar {
          policy: scrollView.contentHeight > scrollView.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        }

        Column {
          id: mainColumn
          width: scrollView.width
          spacing: Style.space(10)

          // ---- Header ----
          Item {
            width: parent.width
            implicitHeight: Math.max(headerLabels.implicitHeight, settingsBtn.implicitHeight)

            Column {
              id: headerLabels
              anchors.left: parent.left
              anchors.right: headerActions.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: root.cpuModel
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.subtitle
                font.bold: true
                elide: Text.ElideRight
              }

              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: root.hostname
                  + (root.omarchyVersion ? " • Omarchy " + root.omarchyVersion : "")
                  + " • " + root.formatUptime(root.uptimeSec)
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }
            }

            Row {
              id: headerActions
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              PanelActionButton {
                id: tasksBtn
                iconText: ""
                tooltipText: strings.t("header.btop")
                fontSize: Style.font.body
                foreground: root.muted
                hoverColor: root.accent
                fontFamily: root.fontFamily
                bordered: true
                onClicked: {
                  Quickshell.execDetached(["omarchy-launch-or-focus-tui", "btop"])
                  root.close()
                }

                Text {
                  textFormat: Text.PlainText
                  x: Math.round((parent.width - width) / 2)
                  y: Math.round((parent.height - height) / 2)
                  text: "B"
                  color: tasksBtn.enabled ? "#d70000" : Qt.darker("#d70000", 2.0)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  font.bold: true
                }
              }

              PanelActionButton {
                id: settingsBtn
                iconText: "󰒓"
                fontSize: Style.font.body
                foreground: root.muted
                hoverColor: root.accent
                fontFamily: root.fontFamily
                bordered: true
                onClicked: root.activeView = "settings"
              }
            }
          }

          // ---- 2x2 Telemetry Grid (CPU / Memory / GPU / Disk) ----
          Rectangle {
            id: telemetryGrid
            width: parent.width
            implicitHeight: topGridRow.implicitHeight + 1 + bottomGridRow.implicitHeight
            color: root.cardBg
            border.width: 1
            border.color: root.cardBorder
            radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(6)
            clip: true

            readonly property real halfWidth: Math.floor((width - 1) / 2)
            readonly property var primaryDrive: root.storageDrives.length > 0 ? root.storageDrives[0] : null
            readonly property int coreBarCount: Math.max(1, root.cpuCoreLoads && root.cpuCoreLoads.length > 0 ? root.cpuCoreLoads.length : root.cpuThreads)
            readonly property string gpuMetaText: {
              if (!root.gpuPresent) return strings.t("grid.notDetected")
              var parts = []
              if (root.gpuClockMhz >= 0 && root.gpuMaxClockMhz > 0) {
                parts.push(root.gpuClockMhz + " / " + root.gpuMaxClockMhz + " MHz")
              } else if (root.gpuClockMhz >= 0) {
                parts.push(root.gpuClockMhz + " MHz")
              } else if (root.gpuPowerW >= 0) {
                parts.push(root.gpuPowerW + " W")
              }
              if (root.gpuTempC >= 0) {
                parts.push(root.formatTemp(root.gpuTempC))
              }
              return parts.length > 0 ? parts.join(" · ") : (root.gpuDriver || "—")
            }

            Column {
              width: parent.width

              // Top Row: CPU | Memory
              Row {
                id: topGridRow
                width: parent.width
                readonly property real cellH: Math.max(cpuCellCol.implicitHeight, memCellCol.implicitHeight) + Style.space(18)

                // Q1: CPU
                Item {
                  id: cpuCell
                  width: telemetryGrid.halfWidth
                  height: topGridRow.cellH
                  readonly property bool selected: root.processSort === "cpu"

                  Rectangle {
                    anchors.fill: parent
                    anchors.margins: Style.space(2)
                    radius: Math.max(0, telemetryGrid.radius - Style.space(2))
                    color: cpuCell.selected
                      ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.10)
                      : (cpuCellMouse.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.045) : "transparent")
                    border.width: cpuCell.selected ? 1 : 0
                    border.color: cpuCell.selected ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.85) : "transparent"
                    Behavior on color { ColorAnimation { duration: Style.duration(140) } }
                  }

                  Column {
                    id: cpuCellCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Style.space(10)
                    anchors.topMargin: Style.space(9)
                    spacing: Style.space(6)

                    Row {
                      width: parent.width
                      Text {
                        id: cpuTitleText
                        textFormat: Text.PlainText
                        text: strings.t("grid.cpu")
                        color: cpuCell.selected ? root.accent : root.muted
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: cpuCell.selected
                        anchors.baseline: cpuPctText.baseline
                      }
                      Item { width: Math.max(0, parent.width - cpuTitleText.implicitWidth - cpuPctText.implicitWidth); height: 1 }
                      Text {
                        id: cpuPctText
                        textFormat: Text.PlainText
                        text: Math.round(root.cpuPercent) + "%"
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.heading
                        font.bold: true
                      }
                    }

                    LoadHistoryChart {
                      width: parent.width
                      height: Style.space(26)
                      opacity: cpuCell.selected ? 1.0 : 0.72
                      active: root.opened && root.activeView === "dashboard"
                      samples: root.cpuHistory
                      samplesVersion: root.cpuHistoryVersion
                      maxValue: 100
                      showGrid: false
                      showBaseline: true
                      accentColor: root.accent
                      gridColor: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10)
                    }

                    Text {
                      width: parent.width
                      textFormat: Text.PlainText
                      text: (root.cpuFreqGhz > 0 ? root.cpuFreqGhz.toFixed(2) + " GHz" : "—")
                        + (root.cpuTempC >= 0 ? " · " + root.formatTemp(root.cpuTempC) : "")
                      color: root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }

                    Row {
                      id: coreBarsRow
                      visible: root.showCores
                      width: parent.width
                      height: Style.space(16)
                      spacing: telemetryGrid.coreBarCount > 10 ? Style.space(2) : Style.space(3)

                      Repeater {
                        model: telemetryGrid.coreBarCount
                        Rectangle {
                          required property int index
                          readonly property int totalCount: telemetryGrid.coreBarCount
                          readonly property real coreLoad: (root.cpuCoreLoads && index < root.cpuCoreLoads.length)
                            ? Math.max(0, Math.min(100, Number(root.cpuCoreLoads[index]) || 0))
                            : 0
                          width: Math.max(2, (coreBarsRow.width - coreBarsRow.spacing * (totalCount - 1)) / totalCount)
                          height: coreBarsRow.height
                          radius: Style.space(1)
                          color: root.trackColor
                          clip: true

                          Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: coreLoad > 0
                              ? Math.max(3, Math.round(2 + (parent.height - 2) * (coreLoad / 100)))
                              : 2
                            color: coreLoad >= 85 ? root.urgent : root.accent
                            Behavior on height {
                              NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
                            }
                          }
                        }
                      }
                    }
                  }

                  MouseArea {
                    id: cpuCellMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setDashboardSort("cpu")
                  }
                }

                // Vertical Divider
                Rectangle {
                  width: 1
                  height: topGridRow.cellH
                  color: root.cardBorder
                }

                // Q2: Memory
                Item {
                  id: memCell
                  width: topGridRow.width - telemetryGrid.halfWidth - 1
                  height: topGridRow.cellH
                  readonly property bool selected: root.processSort === "ram"

                  Rectangle {
                    anchors.fill: parent
                    anchors.margins: Style.space(2)
                    radius: Math.max(0, telemetryGrid.radius - Style.space(2))
                    color: memCell.selected
                      ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.10)
                      : (memCellMouse.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.045) : "transparent")
                    border.width: memCell.selected ? 1 : 0
                    border.color: memCell.selected ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.85) : "transparent"
                    Behavior on color { ColorAnimation { duration: Style.duration(140) } }
                  }

                  Item {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    anchors.topMargin: Style.space(9)
                    anchors.bottomMargin: Style.space(9)

                    Column {
                      id: memCellCol
                      width: parent.width
                      height: parent.height

                      Row {
                        id: memHdrRow
                        width: parent.width
                        Text {
                          id: memTitleText
                          textFormat: Text.PlainText
                          text: strings.t("grid.memory")
                          color: memCell.selected ? root.accent : root.muted
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.bodySmall
                          font.bold: memCell.selected
                          anchors.baseline: memPctText.baseline
                        }
                        Item { width: Math.max(0, parent.width - memTitleText.implicitWidth - memPctText.implicitWidth); height: 1 }
                        Text {
                          id: memPctText
                          textFormat: Text.PlainText
                          text: root.ramPercent + "%"
                          color: root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.heading
                          font.bold: true
                        }
                      }
                    }

                    LoadHistoryChart {
                      width: parent.width
                      height: Style.space(34)
                      anchors.bottom: memSubText.top
                      anchors.bottomMargin: Style.space(8)
                      opacity: memCell.selected ? 1.0 : 0.72
                      active: root.opened && root.activeView === "dashboard"
                      samples: root.memHistory
                      samplesVersion: root.memHistoryVersion
                      maxValue: 100
                      showGrid: false
                      showBaseline: true
                      accentColor: root.accent
                      gridColor: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10)
                    }

                    Text {
                      id: memSubText
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.bottom: parent.bottom
                      textFormat: Text.PlainText
                      text: strings.t("grid.of").arg(root.formatGBDecimal(root.memUsedBytes)).arg(root.formatGBDecimal(root.memTotalBytes))
                        + " · " + strings.t("grid.swap").arg(root.swapPercent)
                      color: root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }

                  MouseArea {
                    id: memCellMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setDashboardSort("ram")
                  }
                }
              }

              // Horizontal Center Divider
              Rectangle {
                width: parent.width
                height: 1
                color: root.cardBorder
              }

              // Bottom Row: GPU | Disk /
              Row {
                id: bottomGridRow
                width: parent.width
                readonly property real cellH: Math.max(gpuCellCol.implicitHeight, diskCellCol.implicitHeight, Style.space(86))

                // Q3: GPU
                Item {
                  id: gpuCell
                  width: telemetryGrid.halfWidth
                  height: bottomGridRow.cellH
                  readonly property bool selected: root.gpuPresent && root.processSort === "gpu"

                  Rectangle {
                    anchors.fill: parent
                    anchors.margins: Style.space(2)
                    radius: Math.max(0, telemetryGrid.radius - Style.space(2))
                    color: gpuCell.selected
                      ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.10)
                      : (gpuCellMouse.containsMouse && root.gpuPresent ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.045) : "transparent")
                    border.width: gpuCell.selected ? 1 : 0
                    border.color: gpuCell.selected ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.85) : "transparent"
                    Behavior on color { ColorAnimation { duration: Style.duration(140) } }
                  }

                  Item {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    anchors.topMargin: Style.space(9)
                    anchors.bottomMargin: Style.space(9)

                    Column {
                      id: gpuCellCol
                      width: parent.width
                      spacing: Style.space(6)

                      Row {
                        width: parent.width
                        Text {
                          id: gpuTitleText
                          textFormat: Text.PlainText
                          text: strings.t("grid.gpu")
                          color: gpuCell.selected ? root.accent : root.muted
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.bodySmall
                          font.bold: gpuCell.selected
                          anchors.baseline: gpuPctText.baseline
                        }
                        Item { width: Math.max(0, parent.width - gpuTitleText.implicitWidth - gpuPctText.implicitWidth); height: 1 }
                        Text {
                          id: gpuPctText
                          textFormat: Text.PlainText
                          text: root.gpuPresent ? Math.round(root.gpuPercent) + "%" : "—"
                          color: root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.heading
                          font.bold: true
                        }
                      }

                      LoadHistoryChart {
                        width: parent.width
                        height: Style.space(26)
                        opacity: gpuCell.selected ? 1.0 : 0.72
                        active: root.opened && root.activeView === "dashboard"
                        samples: root.gpuHistory
                        samplesVersion: root.gpuHistoryVersion
                        maxValue: 100
                        showGrid: false
                        showBaseline: true
                        accentColor: root.accent
                        gridColor: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10)
                      }

                      Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: telemetryGrid.gpuMetaText
                        color: root.muted
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                      }
                    }
                  }

                  MouseArea {
                    id: gpuCellMouse
                    anchors.fill: parent
                    enabled: root.gpuPresent
                    hoverEnabled: true
                    cursorShape: root.gpuPresent ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.setDashboardSort("gpu")
                  }
                }

                // Vertical Divider
                Rectangle {
                  width: 1
                  height: bottomGridRow.cellH
                  color: root.cardBorder
                }

                // Q4: Disk /
                Item {
                  width: bottomGridRow.width - telemetryGrid.halfWidth - 1
                  height: bottomGridRow.cellH

                  Item {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    anchors.topMargin: Style.space(9)
                    anchors.bottomMargin: Style.space(9)

                    Column {
                      id: diskCellCol
                      width: parent.width

                      Row {
                        width: parent.width
                        Text {
                          id: diskTitleText
                          textFormat: Text.PlainText
                          text: telemetryGrid.primaryDrive
                            ? (strings.t("grid.disk") + " " + String(telemetryGrid.primaryDrive.mount || "/"))
                            : strings.t("grid.disk")
                          color: root.muted
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.bodySmall
                          anchors.baseline: diskPctText.baseline
                        }
                        Item { width: Math.max(0, parent.width - diskTitleText.implicitWidth - diskPctText.implicitWidth); height: 1 }
                        Text {
                          id: diskPctText
                          textFormat: Text.PlainText
                          text: telemetryGrid.primaryDrive
                            ? (Math.round(Number(telemetryGrid.primaryDrive.usedPercent) || 0) + "%")
                            : "—"
                          color: root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.heading
                          font.bold: true
                        }
                      }
                    }

                    ProgressBarTrack {
                      width: parent.width
                      anchors.verticalCenter: parent.verticalCenter
                      barHeight: Style.space(5)
                      fraction: telemetryGrid.primaryDrive ? ((Number(telemetryGrid.primaryDrive.usedPercent) || 0) / 100) : 0
                      fillColor: root.accent
                    }

                    Text {
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.bottom: parent.bottom
                      textFormat: Text.PlainText
                      text: telemetryGrid.primaryDrive
                        ? (strings.t("grid.of")
                            .arg(root.formatDiskGB(telemetryGrid.primaryDrive.usedBytes))
                            .arg(root.formatDiskGB(telemetryGrid.primaryDrive.totalBytes))
                          + " · " + strings.t("grid.free").arg(root.formatDiskGB(telemetryGrid.primaryDrive.freeBytes)))
                        : "—"
                      color: root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }
                }
              }
            }
          }

          // ---- Thermal & Fan Strip ----
          Column {
            visible: root.showThermals
            width: parent.width
            spacing: Style.space(6)

            Item {
              width: parent.width
              implicitHeight: thermalRow.implicitHeight + Style.space(4)

              Row {
                id: thermalRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: Style.space(2)
                anchors.rightMargin: Style.space(2)
                anchors.verticalCenter: parent.verticalCenter

                readonly property real usedW: cpuThermItem.implicitWidth
                  + (gpuThermItem.visible ? gpuThermItem.implicitWidth : 0)
                  + (nvmeThermItem.visible ? nvmeThermItem.implicitWidth : 0)
                  + fanThermItem.implicitWidth
                readonly property int gaps: 1 + (gpuThermItem.visible ? 1 : 0) + (nvmeThermItem.visible ? 1 : 0)
                readonly property real gapW: gaps > 0 ? Math.max(Style.space(8), (width - usedW) / gaps) : 0

                Row {
                  id: cpuThermItem
                  spacing: Style.space(5)
                  Text {
                    textFormat: Text.PlainText
                    text: root.cpuTempC >= 0 ? root.formatTempNum(root.cpuTempC) : "—"
                    color: root.tempTint(root.cpuTempC, root.foreground)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                    anchors.baseline: cpuThermLbl.baseline
                  }
                  Text {
                    id: cpuThermLbl
                    textFormat: Text.PlainText
                    text: strings.t("thermals.cpu")
                    color: root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                }

                Item { width: thermalRow.gapW; height: 1 }

                Row {
                  id: gpuThermItem
                  visible: root.gpuPresent
                  spacing: Style.space(5)
                  Text {
                    textFormat: Text.PlainText
                    text: root.gpuTempC >= 0 ? root.formatTempNum(root.gpuTempC) : "—"
                    color: root.tempTint(root.gpuTempC, root.foreground)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                    anchors.baseline: gpuThermLbl.baseline
                  }
                  Text {
                    id: gpuThermLbl
                    textFormat: Text.PlainText
                    text: strings.t("thermals.gpu")
                    color: root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                }

                Item { visible: gpuThermItem.visible; width: thermalRow.gapW; height: 1 }

                Row {
                  id: nvmeThermItem
                  visible: root.nvmeTempC >= 0
                  spacing: Style.space(5)
                  Text {
                    textFormat: Text.PlainText
                    text: root.formatTempNum(root.nvmeTempC)
                    color: root.tempTint(root.nvmeTempC, root.foreground)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                    anchors.baseline: nvmeThermLbl.baseline
                  }
                  Text {
                    id: nvmeThermLbl
                    textFormat: Text.PlainText
                    text: strings.t("thermals.nvme")
                    color: root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                }

                Item { visible: nvmeThermItem.visible; width: thermalRow.gapW; height: 1 }

                Row {
                  id: fanThermItem
                  spacing: Style.space(5)
                  Text {
                    textFormat: Text.PlainText
                    text: root.fanRpm >= 0 ? String(root.fanRpm) : "—"
                    color: root.fanRpm >= 0 ? root.foreground : root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: true
                    anchors.baseline: fanThermLbl.baseline
                  }
                  Text {
                    id: fanThermLbl
                    textFormat: Text.PlainText
                    text: strings.t("thermals.fanRpm")
                    color: root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                }
              }
            }

            Rectangle {
              width: parent.width
              height: 1
              color: root.cardBorder
            }
          }

          // ---- Network Section ----
          Column {
            visible: root.showNetwork
            width: parent.width
            spacing: Style.space(6)

            Row {
              width: parent.width
              spacing: Style.space(8)

              Row {
                width: parent.width - netTotalsRow.implicitWidth - parent.spacing
                spacing: Style.space(5)
                anchors.verticalCenter: parent.verticalCenter

                Text {
                  textFormat: Text.PlainText
                  text: root.netPresent ? (root.netWireless ? "󰖩" : "󰈀") : "󰖪"
                  color: root.netPresent ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.spacing)
                  textFormat: Text.PlainText
                  text: root.netPresent
                    ? (strings.t("network.title") + " · " + root.netIface + (root.netIp !== "" ? " · " + root.netIp : ""))
                    : (strings.t("network.title") + " · " + strings.t("network.offline"))
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              Row {
                id: netTotalsRow
                visible: root.netPresent
                spacing: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter

                Row {
                  spacing: Style.space(3)
                  Text {
                    textFormat: Text.PlainText
                    text: "󰇚"
                    color: root.netDownColor
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                  Text {
                    textFormat: Text.PlainText
                    text: root.formatNetTotal(root.netRxBytes)
                    color: root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }

                Row {
                  spacing: Style.space(3)
                  Text {
                    textFormat: Text.PlainText
                    text: "󰕒"
                    color: root.netUpColor
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                  Text {
                    textFormat: Text.PlainText
                    text: root.formatNetTotal(root.netTxBytes)
                    color: root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(12)

              // Down
              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.space(4)

                Row {
                  width: parent.width
                  Row {
                    id: netDownLblRow
                    spacing: Style.space(4)
                    anchors.verticalCenter: netDownRateText.verticalCenter
                    Text {
                      textFormat: Text.PlainText
                      text: "󰇚"
                      color: root.netDownColor
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: strings.t("network.down")
                      color: root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }
                  Item { width: Math.max(0, parent.width - netDownLblRow.implicitWidth - netDownRateText.implicitWidth); height: 1 }
                  Text {
                    id: netDownRateText
                    textFormat: Text.PlainText
                    text: root.netPresent ? root.formatNetRate(root.netRxBps) : "—"
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                  }
                }

                LoadHistoryChart {
                  width: parent.width
                  height: Style.space(26)
                  active: root.opened && root.activeView === "dashboard"
                  samples: root.netDownHistory
                  samplesVersion: root.netHistoryVersion
                  autoScale: true
                  minAutoScaleMax: 10240
                  showGrid: false
                  showBaseline: true
                  accentColor: root.netDownColor
                  gridColor: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10)
                }
              }

              // Up
              Column {
                width: (parent.width - parent.spacing) / 2
                spacing: Style.space(4)

                Row {
                  width: parent.width
                  Row {
                    id: netUpLblRow
                    spacing: Style.space(4)
                    anchors.verticalCenter: netUpRateText.verticalCenter
                    Text {
                      textFormat: Text.PlainText
                      text: "󰕒"
                      color: root.netUpColor
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: strings.t("network.up")
                      color: root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }
                  Item { width: Math.max(0, parent.width - netUpLblRow.implicitWidth - netUpRateText.implicitWidth); height: 1 }
                  Text {
                    id: netUpRateText
                    textFormat: Text.PlainText
                    text: root.netPresent ? root.formatNetRate(root.netTxBps) : "—"
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                  }
                }

                LoadHistoryChart {
                  width: parent.width
                  height: Style.space(26)
                  active: root.opened && root.activeView === "dashboard"
                  samples: root.netUpHistory
                  samplesVersion: root.netHistoryVersion
                  autoScale: true
                  minAutoScaleMax: 10240
                  showGrid: false
                  showBaseline: true
                  accentColor: root.netUpColor
                  gridColor: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10)
                }
              }
            }
          }

          // ---- Top Processes ----
          SectionCard {
            visible: root.showProcesses
            Column {
              width: parent.width
              spacing: Style.space(8)

              Item {
                width: parent.width
                implicitHeight: Math.max(processesHeader.implicitHeight, sortBadge.implicitHeight)

                CardHeader {
                  id: processesHeader
                  width: parent.width - sortBadge.implicitWidth - Style.space(8)
                  icon: ""
                  title: strings.t("section.processes")
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                Rectangle {
                  id: sortBadge
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  implicitWidth: sortBadgeRow.implicitWidth + Style.space(12)
                  implicitHeight: sortBadgeRow.implicitHeight + Style.space(5)
                  radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(4)) : Style.space(4)
                  color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.14)
                  border.width: 1
                  border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.45)

                  Row {
                    id: sortBadgeRow
                    anchors.centerIn: parent
                    spacing: Style.space(4)

                    Text {
                      textFormat: Text.PlainText
                      text: root.processSort === "gpu" ? "󰢮" : (root.processSort === "ram" ? "" : "󰻠")
                      color: root.accent
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: root.processSort === "gpu"
                        ? strings.t("processes.gpu")
                        : (root.processSort === "ram" ? strings.t("processes.ram") : strings.t("processes.cpu"))
                      color: root.accent
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }
                }
              }

              Column {
                width: parent.width
                spacing: Style.space(6)

                Repeater {
                  model: root.displayedProcesses
                  Column {
                    id: procGroupWrap
                    required property var modelData
                    required property int index
                    width: parent.width
                    spacing: Style.space(4)

                    readonly property string procName: String(modelData.name || "process")
                    readonly property var childList: (modelData && modelData.items) ? modelData.items : []
                    readonly property bool hasChildren: childList.length > 1
                    readonly property bool expanded: hasChildren && root.isGroupExpanded(procName)
                    readonly property string iconUrl: root.resolveTaskIcon(procName)
                    readonly property string fallbackGlyph: root.processFallbackGlyph(procName)
                    readonly property real itemFraction: root.processFraction(modelData)

                    Rectangle {
                      width: parent.width
                      implicitHeight: procRowCol.implicitHeight + Style.space(6)
                      radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(4)) : Style.space(4)
                      color: procGroupWrap.expanded
                        ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.08)
                        : (procRowMouse.containsMouse && procGroupWrap.hasChildren
                          ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.05)
                          : "transparent")
                      Behavior on color { ColorAnimation { duration: Style.duration(140) } }

                      Column {
                        id: procRowCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Style.space(3)
                        anchors.rightMargin: Style.space(3)
                        spacing: Style.space(3)

                        Row {
                          width: parent.width
                          spacing: Style.space(6)

                          Row {
                            id: procLeft
                            width: Math.max(Style.space(80), parent.width - procRight.implicitWidth - parent.spacing)
                            spacing: Style.space(5)
                            clip: true

                            Text {
                              id: procRank
                              textFormat: Text.PlainText
                              text: (index + 1) + "."
                              color: root.foreground
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                              font.bold: procGroupWrap.expanded
                              anchors.verticalCenter: parent.verticalCenter
                            }

                            Text {
                              id: procChevron
                              textFormat: Text.PlainText
                              text: procGroupWrap.hasChildren
                                ? (procGroupWrap.expanded ? "󰅀" : "󰅂")
                                : " "
                              width: Style.space(10)
                              horizontalAlignment: Text.AlignHCenter
                              color: procGroupWrap.expanded ? root.accent : root.muted
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                              anchors.verticalCenter: parent.verticalCenter
                            }

                            Item {
                              id: procIconBox
                              width: Style.space(16)
                              height: Style.space(16)
                              anchors.verticalCenter: parent.verticalCenter

                              Image {
                                anchors.fill: parent
                                visible: procGroupWrap.iconUrl !== "" && status === Image.Ready
                                source: procGroupWrap.iconUrl
                                sourceSize.width: 32
                                sourceSize.height: 32
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                asynchronous: true
                              }

                              Text {
                                visible: procGroupWrap.iconUrl === ""
                                anchors.centerIn: parent
                                textFormat: Text.PlainText
                                text: procGroupWrap.fallbackGlyph
                                color: procGroupWrap.expanded ? root.accent : root.muted
                                font.family: root.fontFamily
                                font.pixelSize: Style.font.bodySmall
                              }
                            }

                            Text {
                              id: procNameText
                              textFormat: Text.PlainText
                              text: procGroupWrap.procName
                              color: root.foreground
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                              font.bold: procGroupWrap.expanded
                              elide: Text.ElideRight
                              width: Math.min(implicitWidth, Math.max(20, parent.width - procRank.implicitWidth - procChevron.width - procIconBox.width - procMetaText.implicitWidth - parent.spacing * 4))
                              anchors.verticalCenter: parent.verticalCenter
                            }

                            Text {
                              id: procMetaText
                              textFormat: Text.PlainText
                              text: procGroupWrap.hasChildren
                                ? " · " + strings.tn("processes.count", procGroupWrap.childList.length).arg(procGroupWrap.childList.length)
                                : " (" + Number(modelData.pid) + ")"
                              color: root.muted
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                              anchors.verticalCenter: parent.verticalCenter
                            }
                          }

                          Text {
                            id: procRight
                            textFormat: Text.PlainText
                            text: root.formatProcessRight(modelData)
                            color: root.accent
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption
                            anchors.verticalCenter: parent.verticalCenter
                          }
                        }

                        ProgressBarTrack {
                          width: parent.width
                          barHeight: Style.space(3)
                          fraction: procGroupWrap.itemFraction
                          fillColor: root.accent
                        }
                      }

                      MouseArea {
                        id: procRowMouse
                        anchors.fill: parent
                        enabled: procGroupWrap.hasChildren
                        hoverEnabled: true
                        cursorShape: procGroupWrap.hasChildren ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.toggleGroupExpanded(procGroupWrap.procName)
                      }
                    }

                    // Expanded child processes under this group
                    Column {
                      visible: procGroupWrap.expanded
                      width: parent.width
                      spacing: Style.space(3)
                      leftPadding: Style.space(14)
                      rightPadding: Style.space(3)
                      bottomPadding: Style.space(2)
                      opacity: procGroupWrap.expanded ? 1.0 : 0.0
                      Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }

                      Repeater {
                        model: procGroupWrap.expanded ? procGroupWrap.childList : []
                        Column {
                          required property var modelData
                          width: parent.width - Style.space(17)
                          spacing: Style.space(2)

                          Row {
                            width: parent.width
                            spacing: Style.space(5)

                            Row {
                              width: Math.max(Style.space(60), parent.width - childRight.implicitWidth - parent.spacing)
                              spacing: Style.space(4)
                              clip: true

                              Text {
                                textFormat: Text.PlainText
                                text: "󰘍"
                                color: root.dim
                                font.family: root.fontFamily
                                font.pixelSize: Math.max(9, Style.font.caption - 1)
                                anchors.verticalCenter: parent.verticalCenter
                              }

                              Item {
                                width: Style.space(13)
                                height: Style.space(13)
                                anchors.verticalCenter: parent.verticalCenter

                                Image {
                                  anchors.fill: parent
                                  visible: procGroupWrap.iconUrl !== "" && status === Image.Ready
                                  source: procGroupWrap.iconUrl
                                  sourceSize.width: 26
                                  sourceSize.height: 26
                                  fillMode: Image.PreserveAspectFit
                                  smooth: true
                                  asynchronous: true
                                }

                                Text {
                                  visible: procGroupWrap.iconUrl === ""
                                  anchors.centerIn: parent
                                  textFormat: Text.PlainText
                                  text: procGroupWrap.fallbackGlyph
                                  color: root.dim
                                  font.family: root.fontFamily
                                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                                }
                              }

                              Text {
                                textFormat: Text.PlainText
                                text: procGroupWrap.procName + " (" + Number(modelData.pid) + ")"
                                color: root.muted
                                font.family: root.fontFamily
                                font.pixelSize: Math.max(9, Style.font.caption - 1)
                                elide: Text.ElideRight
                                width: Math.max(20, parent.width - Style.space(34))
                                anchors.verticalCenter: parent.verticalCenter
                              }
                            }

                            Text {
                              id: childRight
                              textFormat: Text.PlainText
                              text: root.formatProcessRight(modelData)
                              color: root.muted
                              font.family: root.fontFamily
                              font.pixelSize: Math.max(9, Style.font.caption - 1)
                              anchors.verticalCenter: parent.verticalCenter
                            }
                          }

                          ProgressBarTrack {
                            width: parent.width
                            barHeight: Style.space(2)
                            fraction: root.processFraction(modelData)
                            fillColor: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.55)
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
      }

      // ---- Task Manager View ----
      Column {
        id: tasksCol
        visible: root.tasksOpen
        width: parent.width
        spacing: Style.space(10)

        // Header + Tabs
        Item {
          width: parent.width
          implicitHeight: Math.max(taskBackBtn.implicitHeight, taskTabRow.implicitHeight)

          Row {
            spacing: Style.space(8)
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter

            PanelActionButton {
              id: taskBackBtn
              iconText: "󰁍"
              fontSize: Style.font.body
              foreground: root.foreground
              hoverColor: root.accent
              fontFamily: root.fontFamily
              bordered: true
              anchors.verticalCenter: parent.verticalCenter
              onClicked: root.activeView = "dashboard"
            }

            Text {
              textFormat: Text.PlainText
              text: strings.t("tasks.title")
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          Row {
            id: taskTabRow
            spacing: Style.space(4)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter

            ModePill {
              icon: "󰀻"
              label: strings.t("tasks.tabApps")
              active: root.taskTab === "apps"
              onClicked: {
                root.taskTab = "apps"
                root.selectedTaskKey = ""
                root.confirmCriticalKey = ""
                root.taskStatusMsg = ""
                root.startupStatusMsg = ""
                if (root.opened) root.pollNow()
              }
            }
            ModePill {
              icon: "󰢻"
              label: strings.t("tasks.tabProcesses")
              active: root.taskTab === "processes"
              onClicked: {
                root.taskTab = "processes"
                root.selectedTaskKey = ""
                root.confirmCriticalKey = ""
                root.taskStatusMsg = ""
                root.startupStatusMsg = ""
                if (root.opened) root.pollNow()
              }
            }
            ModePill {
              icon: "󱓞"
              label: strings.t("tasks.tabStartup")
              active: root.taskTab === "startup"
              onClicked: {
                root.taskTab = "startup"
                root.selectedTaskKey = ""
                root.confirmCriticalKey = ""
                root.taskStatusMsg = ""
                root.startupStatusMsg = ""
                if (root.opened) root.pollNow()
              }
            }
          }
        }

        // Search input (+ User toggle right beside searchbar in Processes tab)
        Row {
          width: parent.width
          spacing: Style.space(6)

          Rectangle {
            width: userFilterPill.visible
              ? (parent.width - userFilterPill.implicitWidth - parent.spacing)
              : parent.width
            height: Style.space(30)
            radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(5)
            color: root.cardBg
            border.width: 1
            border.color: taskSearchInput.activeFocus ? root.accent : root.cardBorder

            Text {
              id: searchGlyph
              textFormat: Text.PlainText
              text: "󰍉"
              color: taskSearchInput.activeFocus ? root.accent : root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              anchors.left: parent.left
              anchors.leftMargin: Style.space(9)
              anchors.verticalCenter: parent.verticalCenter
            }

            TextInput {
              id: taskSearchInput
              anchors.fill: parent
              anchors.leftMargin: Style.space(28)
              anchors.rightMargin: Style.space(26)
              verticalAlignment: TextInput.AlignVCenter
              color: root.foreground
              selectionColor: Style.selectionFill
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              clip: true
              onTextChanged: root.taskSearch = text
              Keys.onEscapePressed: {
                if (text !== "") {
                  text = ""
                  root.taskSearch = ""
                } else {
                  keyCatcher.forceActiveFocus()
                }
              }

              Text {
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                text: root.taskTab === "startup"
                  ? strings.t("tasks.startupSearchPlaceholder")
                  : strings.t("tasks.searchPlaceholder")
                color: root.muted
                font: taskSearchInput.font
                visible: taskSearchInput.text === ""
              }
            }

            Text {
              visible: taskSearchInput.text !== ""
              textFormat: Text.PlainText
              text: "×"
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              anchors.right: parent.right
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter

              MouseArea {
                anchors.fill: parent
                anchors.margins: -Style.space(4)
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  taskSearchInput.text = ""
                  root.taskSearch = ""
                }
              }
            }
          }

          ModePill {
            id: userFilterPill
            visible: root.taskTab === "processes"
            icon: "󰀄"
            label: strings.t("tasks.userOnly")
            active: root.taskUserOnly
            implicitHeight: Style.space(30)
            onClicked: {
              root.taskUserOnly = !root.taskUserOnly
              root.selectedTaskKey = ""
            }
          }
        }

        // Apps & Processes table container
        Rectangle {
          visible: root.taskTab !== "startup"
          width: parent.width
          readonly property real maxTableH: Math.max(Style.space(220), panel.availableCardHeight - panel.verticalContentInset - Style.space(170))
          height: Math.min(maxTableH, Style.space(380))
          radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(6)
          color: root.cardBg
          border.width: 1
          border.color: root.cardBorder
          clip: true

          // Sortable column header
          Rectangle {
            id: tableHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: Style.space(26)
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)

              Item {
                width: parent.width - cpuColHdr.width - memColHdr.width
                height: parent.height
                Text {
                  textFormat: Text.PlainText
                  text: strings.t("tasks.colName") + (root.taskSortBy === "name" ? (root.taskSortAsc ? " ▴" : " ▾") : "")
                  color: root.taskSortBy === "name" ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setTaskSort("name")
                }
              }

              Item {
                id: cpuColHdr
                width: Style.space(64)
                height: parent.height
                Text {
                  textFormat: Text.PlainText
                  text: strings.t("tasks.colCpu") + (root.taskSortBy === "cpu" ? (root.taskSortAsc ? " ▴" : " ▾") : "")
                  color: root.taskSortBy === "cpu" ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setTaskSort("cpu")
                }
              }

              Item {
                id: memColHdr
                width: Style.space(76)
                height: parent.height
                Text {
                  textFormat: Text.PlainText
                  text: strings.t("tasks.colMemory") + (root.taskSortBy === "ram" ? (root.taskSortAsc ? " ▴" : " ▾") : "")
                  color: root.taskSortBy === "ram" ? root.accent : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setTaskSort("ram")
                }
              }
            }

            Rectangle {
              anchors.bottom: parent.bottom
              anchors.left: parent.left
              anchors.right: parent.right
              height: 1
              color: root.cardBorder
            }
          }

          Text {
            visible: taskList.count === 0
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("tasks.empty")
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }

          ListModel {
            id: taskModel
          }

          Connections {
            target: root
            function onTaskRowsChanged() {
              if (!taskList) return
              var rows = root.taskRows || []
              var savedY = taskList.contentY
              var existingCount = taskModel.count
              var n = rows.length

              for (var i = 0; i < n; i++) {
                var r = rows[i]
                var entry = {
                  rowKey: String(r.key || ""),
                  kind: String(r.kind || "proc"),
                  name: String(r.name || ""),
                  appClass: String(r.appClass || ""),
                  groupName: String(r.groupName || r.name || ""),
                  risk: String(r.risk || "user"),
                  owned: r.owned !== false,
                  background: r.background === true,
                  subtitle: String(r.subtitle || ""),
                  address: String(r.address || ""),
                  cpu: Number(r.cpu) || 0,
                  rssBytes: Number(r.rssBytes) || 0,
                  hasChildren: r.hasChildren === true,
                  isExpanded: r.isExpanded === true
                }
                if (i < existingCount) {
                  taskModel.set(i, entry)
                } else {
                  taskModel.append(entry)
                }
              }
              if (existingCount > n) {
                taskModel.remove(n, existingCount - n)
              }
              var maxY = Math.max(0, taskList.contentHeight - taskList.height)
              taskList.contentY = Math.max(0, Math.min(savedY, maxY))
            }
          }

          ListView {
            id: taskList
            anchors.top: tableHeader.bottom
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: taskModel

            Component.onCompleted: {
              var rows = root.taskRows || []
              for (var i = 0; i < rows.length; i++) {
                var r = rows[i]
                taskModel.append({
                  rowKey: String(r.key || ""),
                  kind: String(r.kind || "proc"),
                  name: String(r.name || ""),
                  appClass: String(r.appClass || ""),
                  groupName: String(r.groupName || r.name || ""),
                  risk: String(r.risk || "user"),
                  owned: r.owned !== false,
                  background: r.background === true,
                  subtitle: String(r.subtitle || ""),
                  address: String(r.address || ""),
                  cpu: Number(r.cpu) || 0,
                  rssBytes: Number(r.rssBytes) || 0,
                  hasChildren: r.hasChildren === true,
                  isExpanded: r.isExpanded === true
                })
              }
            }

            ScrollBar.vertical: ScrollBar {
              policy: taskList.contentHeight > taskList.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
            }

            delegate: Rectangle {
              id: taskDelegate
              required property string rowKey
              required property string kind
              required property string name
              required property string appClass
              required property string groupName
              required property string risk
              required property bool owned
              required property bool background
              required property string subtitle
              required property string address
              required property real cpu
              required property real rssBytes
              required property bool hasChildren
              required property bool isExpanded
              required property int index

              readonly property bool selected: root.selectedTaskKey === rowKey
              readonly property bool isChild: kind === "child"
              readonly property string iconUrl: root.resolveTaskIcon(appClass || name)
              readonly property string fallbackGlyph: root.processFallbackGlyph(appClass || name)

              width: taskList.width
              height: isChild ? Style.space(34) : Style.space(42)
              color: selected
                ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.16)
                : (isChild
                  ? (rowMouse.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06) : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.025))
                  : (rowMouse.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.05) : "transparent"))

              Rectangle {
                visible: taskDelegate.selected
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: Style.space(2)
                color: root.accent
              }

              Row {
                id: delegateRow
                anchors.fill: parent
                anchors.leftMargin: taskDelegate.isChild ? Style.space(22) : Style.space(8)
                anchors.rightMargin: Style.space(10)
                spacing: Style.space(6)

                // Expand chevron (processes tab groups) or child branch icon
                Item {
                  id: leadSlot
                  visible: root.taskTab === "processes"
                  width: Style.space(12)
                  height: parent.height

                  Text {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: taskDelegate.isChild
                      ? "󰘍"
                      : (taskDelegate.hasChildren ? (taskDelegate.isExpanded ? "󰅀" : "󰅂") : "")
                    color: taskDelegate.isExpanded ? root.accent : (taskDelegate.isChild ? root.dim : root.muted)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }

                // App / process icon with Nerd Font fallback
                Rectangle {
                  id: taskIconFrame
                  width: taskDelegate.isChild ? Style.space(18) : Style.space(22)
                  height: taskDelegate.isChild ? Style.space(18) : Style.space(22)
                  radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(4)) : Style.space(4)
                  color: taskDelegate.iconUrl !== "" ? "transparent" : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.08)
                  anchors.verticalCenter: parent.verticalCenter
                  clip: true

                  Image {
                    anchors.fill: parent
                    visible: taskDelegate.iconUrl !== "" && status === Image.Ready
                    source: taskDelegate.iconUrl
                    sourceSize.width: 48
                    sourceSize.height: 48
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    asynchronous: true
                  }

                  Text {
                    visible: taskDelegate.iconUrl === ""
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: taskDelegate.fallbackGlyph
                    color: taskDelegate.selected ? root.accent : root.muted
                    font.family: root.fontFamily
                    font.pixelSize: taskDelegate.isChild ? Style.font.caption : Style.font.bodySmall
                  }
                }

                // Name + flag badge + subtitle
                Column {
                  readonly property real leadW: leadSlot.visible ? (leadSlot.width + delegateRow.spacing) : 0
                  width: Math.max(60, delegateRow.width - leadW - taskIconFrame.width - Style.space(64) - Style.space(76) - delegateRow.spacing * 2)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(1)

                  Row {
                    width: parent.width
                    spacing: Style.space(5)

                    Text {
                      textFormat: Text.PlainText
                      text: String(taskDelegate.name || "")
                      color: taskDelegate.risk === "critical"
                        ? root.urgent
                        : (taskDelegate.isChild ? root.muted : root.foreground)
                      font.family: root.fontFamily
                      font.pixelSize: taskDelegate.isChild ? Style.font.caption : Style.font.bodySmall
                      font.bold: taskDelegate.selected || (taskDelegate.isExpanded && !taskDelegate.isChild)
                      elide: Text.ElideRight
                      width: Math.min(implicitWidth, parent.width
                        - (riskBadge.visible ? riskBadge.implicitWidth + parent.spacing : 0)
                        - (backgroundBadge.visible ? backgroundBadge.implicitWidth + parent.spacing : 0))
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Rectangle {
                      id: riskBadge
                      visible: taskDelegate.risk !== "user" || !taskDelegate.owned
                      implicitWidth: badgeTxt.implicitWidth + Style.space(8)
                      implicitHeight: badgeTxt.implicitHeight + Style.space(2)
                      radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(3)) : Style.space(3)
                      color: taskDelegate.risk === "critical"
                        ? Qt.rgba(root.urgent.r, root.urgent.g, root.urgent.b, 0.16)
                        : Qt.rgba(root.warmColor.r, root.warmColor.g, root.warmColor.b, 0.14)
                      border.width: 1
                      border.color: taskDelegate.risk === "critical"
                        ? Qt.rgba(root.urgent.r, root.urgent.g, root.urgent.b, 0.55)
                        : Qt.rgba(root.warmColor.r, root.warmColor.g, root.warmColor.b, 0.45)
                      anchors.verticalCenter: parent.verticalCenter

                      Text {
                        id: badgeTxt
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: taskDelegate.risk === "critical"
                          ? strings.t("tasks.badgeCritical")
                          : (!taskDelegate.owned ? strings.t("tasks.badgeRoot") : strings.t("tasks.badgeService"))
                        color: taskDelegate.risk === "critical" ? root.urgent : root.warmColor
                        font.family: root.fontFamily
                        font.pixelSize: Math.max(8, Style.font.caption - 1)
                        font.bold: true
                      }
                    }

                    Rectangle {
                      id: backgroundBadge
                      visible: taskDelegate.background
                      implicitWidth: bgBadgeTxt.implicitWidth + Style.space(8)
                      implicitHeight: bgBadgeTxt.implicitHeight + Style.space(2)
                      radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(3)) : Style.space(3)
                      color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.14)
                      border.width: 1
                      border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.45)
                      anchors.verticalCenter: parent.verticalCenter

                      Text {
                        id: bgBadgeTxt
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: strings.t("tasks.background")
                        color: root.accent
                        font.family: root.fontFamily
                        font.pixelSize: Math.max(8, Style.font.caption - 1)
                        font.bold: true
                      }
                    }
                  }

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: String(taskDelegate.subtitle || "")
                    color: taskDelegate.isChild ? root.dim : root.muted
                    font.family: root.fontFamily
                    font.pixelSize: taskDelegate.isChild ? Math.max(9, Style.font.caption - 1) : Style.font.caption
                    elide: Text.ElideRight
                  }
                }

                // CPU %
                Text {
                  width: Style.space(64) - delegateRow.spacing
                  textFormat: Text.PlainText
                  text: (Number(taskDelegate.cpu) || 0).toFixed(1) + "%"
                  color: (Number(taskDelegate.cpu) || 0) >= 10 ? root.accent : (taskDelegate.isChild ? root.muted : root.foreground)
                  font.family: root.fontFamily
                  font.pixelSize: taskDelegate.isChild ? Math.max(9, Style.font.caption - 1) : Style.font.caption
                  horizontalAlignment: Text.AlignRight
                  anchors.verticalCenter: parent.verticalCenter
                }

                // Memory
                Text {
                  width: Style.space(76) - delegateRow.spacing
                  textFormat: Text.PlainText
                  text: root.formatSize(taskDelegate.rssBytes, true)
                  color: taskDelegate.isChild ? root.muted : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: taskDelegate.isChild ? Math.max(9, Style.font.caption - 1) : Style.font.caption
                  horizontalAlignment: Text.AlignRight
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.selectedTaskKey = taskDelegate.rowKey
                  root.confirmCriticalKey = ""
                  root.taskStatusMsg = ""
                  if (root.taskTab === "processes" && taskDelegate.kind === "group" && taskDelegate.hasChildren) {
                    root.toggleTaskGroupExpanded(taskDelegate.groupName)
                  }
                }
                onDoubleClicked: {
                  if (taskDelegate.address) root.focusSelectedTask()
                }
              }
            }
          }
        }

        // Startup apps table container
        Rectangle {
          visible: root.taskTab === "startup"
          width: parent.width
          readonly property real maxTableH: Math.max(Style.space(260), panel.availableCardHeight - panel.verticalContentInset - Style.space(132))
          height: Math.min(maxTableH, Style.space(420))
          radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(6)
          color: root.cardBg
          border.width: 1
          border.color: root.cardBorder
          clip: true

          Rectangle {
            id: startupHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: Style.space(26)
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)

              Text {
                width: parent.width - Style.space(76)
                textFormat: Text.PlainText
                text: strings.t("tasks.colName")
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                width: Style.space(76)
                textFormat: Text.PlainText
                text: strings.t("tasks.colStatus")
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                horizontalAlignment: Text.AlignRight
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            Rectangle {
              anchors.bottom: parent.bottom
              anchors.left: parent.left
              anchors.right: parent.right
              height: 1
              color: root.cardBorder
            }
          }

          Text {
            visible: startupList.count === 0
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("tasks.startupEmpty")
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }

          ListView {
            id: startupList
            anchors.top: startupHeader.bottom
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.filteredStartupItems

            ScrollBar.vertical: ScrollBar {
              policy: startupList.contentHeight > startupList.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
            }

            delegate: Rectangle {
              id: startupDelegate
              required property var modelData
              readonly property string entryId: String(modelData.id || "")
              readonly property string entryName: String(modelData.name || entryId)
              readonly property string entryExec: String(modelData.exec || "")
              readonly property string entryDesc: String(modelData.description || "")
              readonly property string entryIcon: String(modelData.icon || entryName)
              readonly property string entryScope: String(modelData.scope || "user")
              readonly property bool entryEnabled: modelData.enabled === true
              readonly property bool selected: root.selectedStartupId === entryId
              readonly property string iconUrl: root.resolveTaskIcon(entryIcon) || root.resolveTaskIcon(entryName)
              readonly property string fallbackGlyph: root.processFallbackGlyph(entryIcon || entryName)

              width: startupList.width
              height: Style.space(46)
              color: startupRowMouse.containsMouse
                ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.045)
                : "transparent"

              MouseArea {
                id: startupRowMouse
                anchors.fill: parent
                hoverEnabled: true
              }

              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                spacing: Style.space(8)

                // Startup app icon
                Rectangle {
                  width: Style.space(24)
                  height: Style.space(24)
                  radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(4)) : Style.space(4)
                  color: startupDelegate.iconUrl !== "" ? "transparent" : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.08)
                  opacity: startupDelegate.entryEnabled ? 1.0 : 0.78
                  anchors.verticalCenter: parent.verticalCenter
                  clip: true

                  Image {
                    anchors.fill: parent
                    visible: startupDelegate.iconUrl !== "" && status === Image.Ready
                    source: startupDelegate.iconUrl
                    sourceSize.width: 48
                    sourceSize.height: 48
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    asynchronous: true
                  }

                  Text {
                    visible: startupDelegate.iconUrl === ""
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: startupDelegate.fallbackGlyph
                    color: startupDelegate.entryEnabled ? root.accent : root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                }

                // Name + subtitle (no USER tag needed since only user startup apps are shown)
                Column {
                  width: Math.max(60, parent.width - Style.space(24) - startupToggleWrap.width - parent.spacing * 2)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(1)

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: startupDelegate.entryName
                    color: startupDelegate.entryEnabled ? root.foreground : root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: startupDelegate.entryEnabled
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: startupDelegate.entryDesc || startupDelegate.entryExec || startupDelegate.entryId
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }

                // Status text + modern sliding toggle switch
                Row {
                  id: startupToggleWrap
                  spacing: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter

                  Text {
                    textFormat: Text.PlainText
                    text: startupDelegate.entryEnabled
                      ? strings.t("tasks.startupEnabled")
                      : strings.t("tasks.startupDisabled")
                    color: startupDelegate.entryEnabled ? root.accent : root.muted
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: startupDelegate.entryEnabled
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  Rectangle {
                    id: switchTrack
                    width: Style.space(34)
                    height: Style.space(18)
                    radius: height / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: startupDelegate.entryEnabled
                      ? root.accent
                      : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, toggleMouse.containsMouse ? 0.20 : 0.12)
                    border.width: 1
                    border.color: startupDelegate.entryEnabled
                      ? root.accent
                      : (toggleMouse.containsMouse
                        ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.45)
                        : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.24))
                    Behavior on color { ColorAnimation { duration: Style.duration(150) } }
                    Behavior on border.color { ColorAnimation { duration: Style.duration(150) } }

                    Rectangle {
                      width: Style.space(12)
                      height: Style.space(12)
                      radius: width / 2
                      anchors.verticalCenter: parent.verticalCenter
                      x: startupDelegate.entryEnabled ? (parent.width - width - Style.space(3)) : Style.space(3)
                      color: startupDelegate.entryEnabled
                        ? root.surface
                        : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, toggleMouse.containsMouse ? 0.92 : 0.72)
                      Behavior on x {
                        NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
                      }
                    }

                    MouseArea {
                      id: toggleMouse
                      anchors.fill: parent
                      anchors.leftMargin: -Style.space(52)
                      anchors.rightMargin: -Style.space(6)
                      anchors.topMargin: -Style.space(8)
                      anchors.bottomMargin: -Style.space(8)
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      enabled: !startupToggleProc.running
                      onClicked: {
                        root.toggleStartupItem(startupDelegate.entryId, !startupDelegate.entryEnabled, startupDelegate.entryName)
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // Bottom summary + actions
        Column {
          width: parent.width
          spacing: Style.space(6)

          Text {
            visible: root.taskTab !== "startup"
            width: parent.width
            textFormat: Text.PlainText
            readonly property string selectedWarn: {
              if (!root.selectedTaskItem) return ""
              if (root.selectedTaskItem.owned === false) return strings.t("tasks.warnRoot")
              if (root.selectedTaskItem.risk === "critical") return strings.t("tasks.warnCritical")
              if (root.selectedTaskItem.risk === "service") return strings.t("tasks.warnService")
              return ""
            }
            text: root.taskStatusMsg !== ""
              ? root.taskStatusMsg
              : (selectedWarn !== ""
                ? selectedWarn
                : ("CPU " + Math.round(root.cpuPercent) + "% • RAM " + root.formatPairGiB(root.memUsedBytes, root.memTotalBytes)
                   + " • " + root.taskApps.length + " apps • " + root.taskAllProcesses.length + " procs"))
            color: (root.confirmCriticalKey !== "" || (root.selectedTaskItem && root.selectedTaskItem.risk === "critical"))
              ? root.urgent
              : (selectedWarn !== "" ? root.warmColor : root.muted)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Text {
            visible: root.taskTab === "startup"
            width: parent.width
            textFormat: Text.PlainText
            text: root.startupStatusMsg !== ""
              ? root.startupStatusMsg
              : (root.enabledStartupCount + " enabled • " + root.startupItems.length + " startup apps")
            color: root.startupStatusMsg.indexOf("Error:") === 0 ? root.urgent : root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Row {
            visible: root.taskTab !== "startup"
            width: parent.width
            spacing: Style.space(6)

            Button {
              width: (parent.width - parent.spacing) / 2
              text: root.confirmCriticalKey !== "" && root.selectedTaskItem && root.confirmCriticalKey === root.selectedTaskItem.key
                ? strings.t("tasks.confirmEnd")
                : strings.t("tasks.endTask")
              fontSize: Style.font.bodySmall
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              enabled: !!root.selectedTaskItem && root.selectedTaskItem.owned !== false && !killProc.running
              onClicked: root.stopSelectedTask(false)
            }

            Button {
              width: (parent.width - parent.spacing) / 2
              text: strings.t("tasks.forceKill")
              fontSize: Style.font.bodySmall
              foreground: root.urgent
              fontFamily: root.fontFamily
              bordered: true
              enabled: !!root.selectedTaskItem && root.selectedTaskItem.owned !== false && !root.isCriticalTask(root.selectedTaskItem) && !killProc.running
              onClicked: root.stopSelectedTask(true)
            }
          }
        }
      }

      // ---- Inline Settings View (gear button) ----
      Column {
        id: settingsCol
        visible: root.settingsOpen
        width: parent.width
        spacing: Style.space(10)

        Row {
          width: parent.width
          spacing: Style.space(8)

          PanelActionButton {
            iconText: "󰁍"
            fontSize: Style.font.body
            foreground: root.foreground
            hoverColor: root.accent
            fontFamily: root.fontFamily
            bordered: true
            anchors.verticalCenter: parent.verticalCenter
            onClicked: root.activeView = "dashboard"
          }

          Text {
            textFormat: Text.PlainText
            text: strings.t("settings.title")
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }
        }

        // Top bar modules
        Column {
          width: parent.width
          spacing: Style.space(6)

          Text {
            textFormat: Text.PlainText
            text: strings.t("settings.topBarModules")
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }

          Flow {
            width: parent.width
            spacing: Style.space(12)

            SettingCheck { label: strings.t("settings.barCpu"); checked: root.showCpu; onToggled: root.updateSetting("showCpu", !root.showCpu) }
            SettingCheck { label: strings.t("settings.barTemp"); checked: root.showTemp; onToggled: root.updateSetting("showTemp", !root.showTemp) }
            SettingCheck { label: strings.t("settings.barMemory"); checked: root.showRam; onToggled: root.updateSetting("showRam", !root.showRam) }
            SettingCheck { label: strings.t("settings.barGpu"); checked: root.showGpu; onToggled: root.updateSetting("showGpu", !root.showGpu) }
            SettingCheck { label: strings.t("settings.barDown"); checked: root.showNetDown; onToggled: root.updateSetting("showNetDown", !root.showNetDown) }
            SettingCheck { label: strings.t("settings.barUp"); checked: root.showNetUp; onToggled: root.updateSetting("showNetUp", !root.showNetUp) }
          }
        }

        // Popup sections
        Column {
          width: parent.width
          spacing: Style.space(6)

          Text {
            textFormat: Text.PlainText
            text: strings.t("settings.popupSections")
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }

          Flow {
            width: parent.width
            spacing: Style.space(12)

            SettingCheck { label: strings.t("settings.secCores"); checked: root.showCores; onToggled: root.updateSetting("showCores", !root.showCores) }
            SettingCheck { label: strings.t("settings.secThermals"); checked: root.showThermals; onToggled: root.updateSetting("showThermals", !root.showThermals) }
            SettingCheck { label: strings.t("settings.secNetwork"); checked: root.showNetwork; onToggled: root.updateSetting("showNetwork", !root.showNetwork) }
            SettingCheck { label: strings.t("settings.secProcesses"); checked: root.showProcesses; onToggled: root.updateSetting("showProcesses", !root.showProcesses) }
          }
        }

        Rectangle {
          width: parent.width
          height: 1
          color: root.cardBorder
        }

        // Display
        Column {
          width: parent.width
          spacing: Style.space(8)

          Text {
            textFormat: Text.PlainText
            text: strings.t("settings.display")
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }

          // Temperature
          SettingOptionRow {
            label: strings.t("settings.temperature")
            Row {
              spacing: 0
              SegmentButton { label: "°C"; active: root.tempUnit === "C"; onClicked: root.updateSetting("tempUnit", "C") }
              SegmentButton { label: "°F"; active: root.tempUnit === "F"; onClicked: root.updateSetting("tempUnit", "F") }
            }
          }

          // Network units
          SettingOptionRow {
            label: strings.t("settings.networkUnits")
            Row {
              spacing: 0
              SegmentButton { label: strings.t("settings.bytes"); active: root.netUnit === "bytes"; onClicked: root.updateSetting("netUnit", "bytes") }
              SegmentButton { label: strings.t("settings.bits"); active: root.netUnit === "bits"; onClicked: root.updateSetting("netUnit", "bits") }
            }
          }

          // Refresh every
          SettingOptionRow {
            label: strings.t("settings.refreshEvery")
            Row {
              spacing: 0
              SegmentButton { label: "0.5s"; active: root.refreshIntervalSec === 0.5; onClicked: root.updateSetting("refreshIntervalSec", 0.5) }
              SegmentButton { label: "1s"; active: root.refreshIntervalSec === 1; onClicked: root.updateSetting("refreshIntervalSec", 1) }
              SegmentButton { label: "2s"; active: root.refreshIntervalSec === 2; onClicked: root.updateSetting("refreshIntervalSec", 2) }
              SegmentButton { label: "5s"; active: root.refreshIntervalSec === 5; onClicked: root.updateSetting("refreshIntervalSec", 5) }
            }
          }

          // Processes shown
          SettingOptionRow {
            label: strings.t("settings.processCount")
            Row {
              spacing: 0
              SegmentButton { label: "3"; active: root.processCount === 3; onClicked: root.updateSetting("processCount", 3) }
              SegmentButton { label: "5"; active: root.processCount === 5; onClicked: root.updateSetting("processCount", 5) }
              SegmentButton { label: "8"; active: root.processCount === 8; onClicked: root.updateSetting("processCount", 8) }
            }
          }

          // Default list
          SettingOptionRow {
            label: strings.t("settings.defaultList")
            Row {
              spacing: 0
              SegmentButton { label: strings.t("settings.listCpu"); active: root.processSort === "cpu"; onClicked: root.setDashboardSort("cpu") }
              SegmentButton { label: strings.t("settings.listMemory"); active: root.processSort === "ram"; onClicked: root.setDashboardSort("ram") }
              SegmentButton { label: strings.t("settings.listGpu"); active: root.processSort === "gpu"; onClicked: root.setDashboardSort("gpu") }
            }
          }

          // Accent
          SettingOptionRow {
            label: strings.t("settings.accent")
            Row {
              spacing: Style.space(6)
              AccentSwatch { swatchColor: Commons.Color.accent; active: root.accentPreset === "orange"; onClicked: root.updateSetting("accentPreset", "orange") }
              AccentSwatch { swatchColor: root.barBlueColor; active: root.accentPreset === "blue"; onClicked: root.updateSetting("accentPreset", "blue") }
              AccentSwatch { swatchColor: root.netDownColor; active: root.accentPreset === "green"; onClicked: root.updateSetting("accentPreset", "green") }
              AccentSwatch { swatchColor: root.themePurple; active: root.accentPreset === "purple"; onClicked: root.updateSetting("accentPreset", "purple") }
              AccentSwatch { swatchColor: root.urgent; active: root.accentPreset === "red"; onClicked: root.updateSetting("accentPreset", "red") }
            }
          }
        }
      }
    }
  }

  // ---- Local UI Components ----
  component SectionCard: Rectangle {
    default property alias content: innerCol.children
    width: parent.width
    implicitHeight: innerCol.implicitHeight + Style.space(20)
    color: root.cardBg
    border.width: 1
    border.color: root.cardBorder
    radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(6)

    Column {
      id: innerCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Style.space(10)
    }
  }

  component CardHeader: Row {
    property string icon: ""
    property string title: ""
    property string trailingText: ""
    width: parent.width
    spacing: Style.space(6)

    Text {
      textFormat: Text.PlainText
      text: icon
      color: root.accent
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      anchors.verticalCenter: parent.verticalCenter
    }
    Text {
      textFormat: Text.PlainText
      text: title
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      font.bold: true
      elide: Text.ElideRight
      width: Math.min(implicitWidth, Math.max(40, parent.width - parent.children[0].implicitWidth - (trailingText !== "" ? trailingLabel.implicitWidth + Style.space(12) : Style.space(6))))
      anchors.verticalCenter: parent.verticalCenter
    }
    Item {
      visible: trailingText !== ""
      width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[1].width - trailingLabel.implicitWidth - Style.space(12))
      height: 1
    }
    Text {
      id: trailingLabel
      visible: trailingText !== ""
      textFormat: Text.PlainText
      text: trailingText
      color: root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  component StatRow: Row {
    property string label: ""
    property string value: ""
    property color valueColor: root.foreground
    width: parent.width
    spacing: Style.space(6)

    Text {
      textFormat: Text.PlainText
      text: label
      color: root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      elide: Text.ElideRight
    }
    Item { width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth - parent.spacing * 2); height: 1 }
    Text {
      textFormat: Text.PlainText
      text: value
      color: valueColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  component ProgressBarTrack: Rectangle {
    property real fraction: 0
    property color fillColor: root.foreground
    property real barHeight: Style.space(5)
    implicitHeight: barHeight
    radius: height / 2
    color: root.trackColor
    clip: true

    Rectangle {
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      radius: parent.radius
      color: parent.fillColor
      width: Math.max(0, Math.min(parent.width, parent.width * Math.max(0, Math.min(1, parent.fraction))))
      Behavior on width {
        NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic }
      }
    }
  }

  component LoadCell: Column {
    property string label: ""
    property real loadVal: 0
    property int maxCores: 1
    spacing: Style.space(4)

    Row {
      width: parent.width
      Text {
        textFormat: Text.PlainText
        text: label
        color: root.muted
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }
      Item { width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth); height: 1 }
      Text {
        textFormat: Text.PlainText
        text: loadVal.toFixed(2)
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }

    ProgressBarTrack {
      width: parent.width
      barHeight: Style.space(2)
      fraction: maxCores > 0 ? Math.min(1, loadVal / maxCores) : 0
      fillColor: root.foreground
    }
  }

  component ModePill: Rectangle {
    property string icon: ""
    property string label: ""
    property bool active: false
    signal clicked()

    implicitWidth: pillRow.implicitWidth + Style.space(12)
    implicitHeight: pillRow.implicitHeight + Style.space(6)
    radius: Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(4)
    color: active ? root.accent : (pillMouse.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.14) : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06))
    border.width: 1
    border.color: active ? root.accent : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)

    Row {
      id: pillRow
      anchors.centerIn: parent
      spacing: Style.space(4)

      Text {
        visible: icon !== ""
        textFormat: Text.PlainText
        text: icon
        color: active ? root.surface : root.muted
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: pillText
        textFormat: Text.PlainText
        text: label
        color: active ? root.surface : root.muted
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: active
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      id: pillMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: parent.clicked()
    }
  }

  component SettingCheck: Item {
    id: checkItem
    property string label: ""
    property bool checked: false
    signal toggled()

    implicitWidth: checkRow.implicitWidth
    implicitHeight: checkRow.implicitHeight

    Row {
      id: checkRow
      spacing: Style.space(5)

      Rectangle {
        width: Style.space(13)
        height: Style.space(13)
        radius: Style.space(2)
        color: checkItem.checked ? root.accent : "transparent"
        border.width: 1
        border.color: checkItem.checked ? root.accent : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.35)
        anchors.verticalCenter: parent.verticalCenter

        Text {
          visible: checkItem.checked
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "✓"
          color: root.surface
          font.family: root.fontFamily
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.bold: true
        }
      }

      Text {
        textFormat: Text.PlainText
        text: checkItem.label
        color: checkItem.checked ? root.foreground : root.muted
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: checkItem.toggled()
    }
  }

  component SettingOptionRow: Item {
    property string label: ""
    default property alias control: controlHolder.children
    width: parent.width
    implicitHeight: Math.max(optLbl.implicitHeight, controlHolder.implicitHeight)

    Text {
      id: optLbl
      textFormat: Text.PlainText
      text: label
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
    }

    Row {
      id: controlHolder
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  component SegmentButton: Rectangle {
    property string label: ""
    property bool active: false
    signal clicked()

    implicitWidth: segTxt.implicitWidth + Style.space(12)
    implicitHeight: segTxt.implicitHeight + Style.space(6)
    radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(3)) : Style.space(3)
    color: active
      ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.14)
      : (segMouse.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.08) : "transparent")
    border.width: 1
    border.color: active ? root.accent : root.cardBorder

    Text {
      id: segTxt
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: label
      color: active ? root.foreground : root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: active
    }

    MouseArea {
      id: segMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: parent.clicked()
    }
  }

  component AccentSwatch: Rectangle {
    property color swatchColor: root.accent
    property bool active: false
    signal clicked()

    width: Style.space(16)
    height: Style.space(16)
    radius: Style.space(2)
    color: swatchColor
    border.width: active ? 2 : 0
    border.color: root.foreground

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: parent.clicked()
    }
  }
}
