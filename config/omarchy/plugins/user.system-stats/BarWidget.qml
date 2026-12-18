import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "user.system-stats"

  readonly property string barFont: bar ? bar.fontFamily : Style.font.family
  readonly property color barForeground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property bool tooltipHovered: visible && !vertical && mouseArea.containsMouse

  // Palette matching the architectural terminal aesthetic while honoring theme dark/light surface
  readonly property color cPanel: Commons.Color.popups.background
  readonly property color cInk: Commons.Color.popups.text
  readonly property color cMute: Util.alpha(Commons.Color.popups.text, 0.56)
  readonly property color cLine: Util.alpha(Commons.Color.popups.text, 0.16)
  readonly property color cCool: "#6f9bd6"
  readonly property color cWarn: "#d9b45a"
  readonly property color cBad: "#e5626f"
  readonly property color cOk: "#7fb069"

  // User-configurable preferences (backed by shell.json via BarWidget.setting)
  property bool showCpu: true
  property bool showTemp: true
  property bool showMem: true
  property bool showGpu: true
  property bool showDn: true
  property bool showUp: true

  property bool showCores: true
  property bool showTemps: true
  property bool showNet: true
  property bool showProcs: true

  property bool useFahrenheit: false
  property bool netBits: false
  property int pollMs: 1000
  property int procCount: 5
  property string defaultTab: "cpu"
  property bool compactMode: false
  property string popupPos: "anchor"
  property color cAccent: "#e08a4a"

  property int warnPct: 65
  property int critPct: 85
  property int tempWarnC: 72
  property int tempCritC: 85

  readonly property bool anyBarItemVisible: showCpu || showTemp || showMem || showGpu || showDn || showUp
  readonly property var accentSwatches: ["#e08a4a", "#6f9bd6", "#7fb069", "#b48ead", "#e5626f"]

  function syncSettings() {
    showCpu = setting("showCpu", true) !== false
    showTemp = setting("showTemp", true) !== false
    showMem = setting("showMem", true) !== false
    showGpu = setting("showGpu", true) !== false
    showDn = setting("showDn", true) !== false
    showUp = setting("showUp", true) !== false

    showCores = setting("showCores", true) !== false
    showTemps = setting("showTemps", true) !== false
    showNet = setting("showNet", true) !== false
    showProcs = setting("showProcs", true) !== false

    useFahrenheit = String(setting("tempUnit", "C")).toUpperCase() === "F"
    netBits = setting("netBits", false) === true
    pollMs = Math.max(500, Math.min(10000, Number(setting("pollMs", 1000)) || 1000))
    var n = Number(setting("procCount", 5)) || 5
    procCount = (n === 3 || n === 8) ? n : 5
    defaultTab = String(setting("defaultTab", "cpu")) === "ram" ? "ram" : "cpu"
    procTab = defaultTab
    compactMode = setting("compact", false) === true
    popupPos = String(setting("popupPos", "anchor")) === "center" ? "center" : "anchor"
    var acc = String(setting("accentColor", "#e08a4a"))
    if (/^#[0-9a-fA-F]{6}$/.test(acc)) cAccent = acc

    warnPct = Math.max(40, Math.min(95, Number(setting("warnPct", 65)) || 65))
    critPct = Math.max(50, Math.min(99, Number(setting("critPct", 85)) || 85))
    tempWarnC = Math.max(50, Math.min(90, Number(setting("tempWarnC", 72)) || 72))
    tempCritC = Math.max(60, Math.min(100, Number(setting("tempCritC", 85)) || 85))
  }

  Component.onCompleted: syncSettings()
  onSettingsChanged: syncSettings()

  // Popup font scale (+2px over Style.font defaults for readability)
  readonly property int pCaption: Style.font.caption + 2
  readonly property int pBodySmall: Style.font.bodySmall + 2
  readonly property int pBody: Style.font.body + 2
  readonly property int pSubtitle: Style.font.subtitle + 2

  // Runtime state
  property bool popupOpen: false
  onPopupOpenChanged: if (popupOpen) root.pollStats()
  property bool settingsOpen: false
  property bool taskManagerOpen: false
  property bool paused: false
  property string procTab: "cpu"
  property string armedPid: ""
  property string taskFilter: ""
  property string taskSort: "cpu"
  property string killStatusMsg: ""
  property bool killStatusError: false
  property string _pendingKillPid: ""
  property string _pendingKillSignal: "TERM"
  property string _pendingKillName: ""

  property int cpuPercent: 0
  property int cpuTempC: 0
  property int cpuFreqMhz: 0
  property int memPercent: 0
  property real memUsedGb: 0
  property real memTotalGb: 0
  property int swapPercent: 0
  property int gpuPercent: 0
  property int gpuTempC: 0
  property int gpuCurMhz: 0
  property int gpuMaxMhz: 0
  property bool gpuAvailable: false
  property int diskPercent: 0
  property real diskUsedGb: 0
  property real diskTotalGb: 0
  property real diskFreeGb: 0
  property int nvmeTempC: 0
  property int fanRpm: 0
  property real rxBytesPerSec: 0
  property real txBytesPerSec: 0
  property real totalRxBytes: 0
  property real totalTxBytes: 0
  property string netIface: "-"
  property string localIp: "-"
  property string loadAvg: "-"
  property string uptimeStr: "-"

  readonly property int histLen: 40
  property var cpuHistory: []
  property var memHistory: []
  property var gpuHistory: []
  property var dnHistory: []
  property var upHistory: []
  property var corePcts: [0, 0, 0, 0, 0, 0, 0, 0]
  property var topCpuList: []
  property var topMemList: []
  property var allProcsList: []

  property real _prevCpuTotal: -1
  property real _prevCpuIdle: -1
  property var _prevCores: []
  property real _prevRc6Ms: -1
  property real _prevRc6Time: -1
  property real _prevRxBytes: -1
  property real _prevTxBytes: -1
  property real _prevNetTime: -1

  implicitWidth: contentRow.implicitWidth + Style.space(12)
  implicitHeight: bar ? bar.barSize : Style.bar.sizeHorizontal

  function close() {
    popupOpen = false
  }

  function levelColor(pct) {
    return pct > critPct ? cBad : (pct > warnPct ? cWarn : cAccent)
  }

  function tempColor(c) {
    return c > tempCritC ? cBad : (c > tempWarnC ? cWarn : cInk)
  }

  function pushHist(arr, val) {
    var next = arr ? arr.slice() : []
    next.push(Math.max(0, val))
    while (next.length > histLen) next.shift()
    return next
  }

  function maxHist(arr, floor) {
    var m = floor
    for (var i = 0; i < arr.length; i++) {
      if (arr[i] > m) m = arr[i]
    }
    return m
  }

  function setPref(key, value, isJson) {
    if (key === "showCpu") showCpu = value
    else if (key === "showTemp") showTemp = value
    else if (key === "showMem") showMem = value
    else if (key === "showGpu") showGpu = value
    else if (key === "showDn") showDn = value
    else if (key === "showUp") showUp = value
    else if (key === "showCores") showCores = value
    else if (key === "showTemps") showTemps = value
    else if (key === "showNet") showNet = value
    else if (key === "showProcs") showProcs = value
    else if (key === "tempUnit") useFahrenheit = (String(value).toUpperCase() === "F")
    else if (key === "netBits") netBits = value
    else if (key === "pollMs") pollMs = value
    else if (key === "procCount") procCount = value
    else if (key === "defaultTab") { defaultTab = value; procTab = value }
    else if (key === "compact") compactMode = value
    else if (key === "popupPos") popupPos = value
    else if (key === "accentColor") cAccent = value
    else if (key === "warnPct") warnPct = value
    else if (key === "critPct") critPct = value
    else if (key === "tempWarnC") tempWarnC = value
    else if (key === "tempCritC") tempCritC = value

    if (root.bar) {
      var arg = isJson ? (Util.shellQuote(JSON.stringify(value)) + " --json") : Util.shellQuote(String(value))
      root.bar.run("omarchy bar set user.system-stats " + Util.shellQuote(key) + " " + arg)
    }
  }

  function resetDefaults() {
    setPref("showCpu", true, true)
    setPref("showTemp", true, true)
    setPref("showMem", true, true)
    setPref("showGpu", true, true)
    setPref("showDn", true, true)
    setPref("showUp", true, true)
    setPref("showCores", true, true)
    setPref("showTemps", true, true)
    setPref("showNet", true, true)
    setPref("showProcs", true, true)
    setPref("tempUnit", "C", false)
    setPref("netBits", false, true)
    setPref("pollMs", 1000, true)
    setPref("procCount", 5, true)
    setPref("defaultTab", "cpu", false)
    setPref("compact", false, true)
    setPref("popupPos", "anchor", false)
    setPref("accentColor", "#e08a4a", false)
    setPref("warnPct", 65, true)
    setPref("critPct", 85, true)
    setPref("tempWarnC", 72, true)
    setPref("tempCritC", 85, true)
  }

  function sanitizePlain(value) {
    return String(value || "").replace(/[<>&]/g, "")
  }

  function formatTemp(celsius, withUnit) {
    var val = root.useFahrenheit ? Math.round(celsius * 9 / 5 + 32) : Math.round(celsius)
    return Commons.I18n.formatNumber(val, 0) + (withUnit ? (root.useFahrenheit ? "°F" : "°C") : "°")
  }

  function formatCompactRate(bytesPerSec) {
    var v = root.netBits ? bytesPerSec * 8 : bytesPerSec
    if (v >= 1048576) return Commons.I18n.formatNumber(v / 1048576, 1) + "M"
    return Commons.I18n.formatNumber(Math.round(v / 1024), 0) + "K"
  }

  function formatFullRate(bytesPerSec) {
    var u = root.netBits ? "b/s" : "B/s"
    var v = root.netBits ? bytesPerSec * 8 : bytesPerSec
    if (v >= 1048576) return Commons.I18n.formatNumber(v / 1048576, 1) + " M" + u
    if (v >= 1024) return Commons.I18n.formatNumber(v / 1024, 1) + " K" + u
    return Commons.I18n.formatNumber(Math.round(v), 0) + " " + u
  }

  function formatBytes(bytes) {
    if (bytes < 1048576) return Commons.I18n.formatNumber(bytes / 1024, 0) + " KB"
    var mb = bytes / 1048576
    if (mb < 1024) return Commons.I18n.formatNumber(mb, 1) + " MB"
    return Commons.I18n.formatNumber(mb / 1024, 2) + " GB"
  }

  function formatUptime(sec) {
    var d = Math.floor(sec / 86400)
    var h = Math.floor((sec % 86400) / 3600)
    var m = Math.floor((sec % 3600) / 60)
    if (d > 0) return d + "d " + h + "h"
    if (h > 0) return h + "h " + m + "m"
    return m + "m"
  }

  function buildTooltip() {
    return strings.t("tooltip")
      .arg(Commons.I18n.formatNumber(root.cpuPercent, 0))
      .arg(root.formatTemp(root.cpuTempC, true))
      .arg(Commons.I18n.formatNumber(root.memPercent, 0))
      .arg(root.gpuAvailable ? Commons.I18n.formatNumber(root.gpuPercent, 0) : strings.t("unavailable"))
      .arg(root.formatFullRate(root.rxBytesPerSec))
      .arg(root.formatFullRate(root.txBytesPerSec))
  }

  function showKillStatus(msg, isErr) {
    root.killStatusMsg = String(msg || "")
    root.killStatusError = !!isErr
    killStatusTimer.restart()
  }

  function executeKill(pid, name, force) {
    var clean = String(pid || "").trim()
    if (!/^\d+$/.test(clean)) return
    if (clean === "1") {
      showKillStatus(strings.t("killRefusedPid1"), true)
      return
    }
    if (killProc.running) return
    root._pendingKillPid = clean
    root._pendingKillName = String(name || "")
    root._pendingKillSignal = force ? "KILL" : "TERM"
    killProc.command = ["kill", force ? "-9" : "-TERM", clean]
    killProc.running = true
  }

  function armOrKill(pid, name, force) {
    var clean = String(pid || "").trim()
    if (!/^\d+$/.test(clean)) return
    if (force) {
      armedPid = ""
      armTimer.stop()
      executeKill(clean, name, true)
      return
    }
    if (armedPid === clean) {
      armedPid = ""
      armTimer.stop()
      executeKill(clean, name, false)
    } else {
      armedPid = clean
      armTimer.restart()
    }
  }

  function filteredTasks() {
    var list = (root.allProcsList || []).slice()
    var q = String(root.taskFilter || "").trim().toLowerCase()
    if (q.length > 0) {
      list = list.filter(function(p) {
        return String(p.name || "").toLowerCase().indexOf(q) !== -1 ||
               String(p.pid || "").indexOf(q) !== -1
      })
    }
    var sortKey = root.taskSort
    list.sort(function(a, b) {
      if (sortKey === "mem") return (b.mem - a.mem) || (b.cpu - a.cpu)
      if (sortKey === "pid") return (Number(a.pid) || 0) - (Number(b.pid) || 0)
      if (sortKey === "name") return String(a.name || "").toLowerCase().localeCompare(String(b.name || "").toLowerCase())
      return (b.cpu - a.cpu) || (b.mem - a.mem)
    })
    return list
  }

  function parseProbeOutput(output) {
    var now = Date.now()
    var lines = String(output || "").split("\n")

    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim()
      if (!line) continue
      var parts = line.split(/\s+/)
      var tag = parts[0]

      if (tag === "CPU" && parts.length >= 8) {
        var user = Number(parts[1]) || 0
        var nice = Number(parts[2]) || 0
        var sys = Number(parts[3]) || 0
        var idle = Number(parts[4]) || 0
        var iowait = Number(parts[5]) || 0
        var irq = Number(parts[6]) || 0
        var softirq = Number(parts[7]) || 0
        var steal = parts.length > 8 ? (Number(parts[8]) || 0) : 0
        var idleAll = idle + iowait
        var total = user + nice + sys + idleAll + irq + softirq + steal

        if (root._prevCpuTotal >= 0 && total > root._prevCpuTotal) {
          var dt = total - root._prevCpuTotal
          var didle = idleAll - root._prevCpuIdle
          root.cpuPercent = Math.max(0, Math.min(100, Math.round(100 * (dt - didle) / dt)))
          root.cpuHistory = root.pushHist(root.cpuHistory, root.cpuPercent)
        }
        root._prevCpuTotal = total
        root._prevCpuIdle = idleAll
      } else if (tag === "CORES" && parts.length >= 2) {
        var pcts = []
        var curCores = []
        for (var c = 1; c < parts.length; c++) {
          var pair = parts[c].split(":")
          var act = Number(pair[0]) || 0
          var tot = Number(pair[1]) || 0
          curCores.push({ act: act, tot: tot })
          if (root._prevCores.length === parts.length - 1) {
            var prev = root._prevCores[c - 1]
            var dTot = tot - prev.tot
            var dAct = act - prev.act
            pcts.push(dTot > 0 ? Math.max(0, Math.min(100, Math.round(100 * dAct / dTot))) : 0)
          } else {
            pcts.push(0)
          }
        }
        root._prevCores = curCores
        root.corePcts = pcts
      } else if (tag === "CPUFREQ" && parts.length >= 2) {
        root.cpuFreqMhz = Number(parts[1]) || 0
      } else if (tag === "MEM" && parts.length >= 5) {
        var memTotalKb = Number(parts[1]) || 0
        var memAvailKb = Number(parts[2]) || 0
        var swapTotalKb = Number(parts[3]) || 0
        var swapFreeKb = Number(parts[4]) || 0
        if (memTotalKb > 0) {
          var usedKb = Math.max(0, memTotalKb - memAvailKb)
          root.memTotalGb = memTotalKb / 1048576.0
          root.memUsedGb = usedKb / 1048576.0
          root.memPercent = Math.max(0, Math.min(100, Math.round(100 * usedKb / memTotalKb)))
          root.memHistory = root.pushHist(root.memHistory, root.memPercent)
        }
        if (swapTotalKb > 0) {
          var swapUsedKb = Math.max(0, swapTotalKb - swapFreeKb)
          root.swapPercent = Math.max(0, Math.min(100, Math.round(100 * swapUsedKb / swapTotalKb)))
        }
      } else if (tag === "SENSORS" && parts.length >= 5) {
        var cRaw = Number(parts[1]) || 0
        var gRaw = Number(parts[2]) || 0
        var nRaw = Number(parts[3]) || 0
        var fRaw = Number(parts[4]) || 0
        root.cpuTempC = cRaw > 1000 ? Math.round(cRaw / 1000) : Math.round(cRaw)
        root.gpuTempC = gRaw > 1000 ? Math.round(gRaw / 1000) : Math.round(gRaw)
        root.nvmeTempC = nRaw > 1000 ? Math.round(nRaw / 1000) : Math.round(nRaw)
        root.fanRpm = Math.round(fRaw)
      } else if (tag === "GPU" && parts.length >= 5) {
        var gtype = parts[1]
        if (gtype === "RC6") {
          var rc6 = Number(parts[2]) || 0
          root.gpuCurMhz = Number(parts[3]) || 0
          root.gpuMaxMhz = Number(parts[4]) || 0
          root.gpuAvailable = true
          if (root._prevRc6Time >= 0 && now > root._prevRc6Time && rc6 >= root._prevRc6Ms) {
            var dtMs = now - root._prevRc6Time
            var dRc6 = rc6 - root._prevRc6Ms
            root.gpuPercent = Math.max(0, Math.min(100, Math.round(100 * (1 - dRc6 / dtMs))))
            root.gpuHistory = root.pushHist(root.gpuHistory, root.gpuPercent)
          }
          root._prevRc6Ms = rc6
          root._prevRc6Time = now
        } else if (gtype === "PCT") {
          root.gpuPercent = Math.max(0, Math.min(100, Math.round(Number(parts[2]) || 0)))
          root.gpuCurMhz = Number(parts[3]) || 0
          root.gpuMaxMhz = Number(parts[4]) || 0
          root.gpuAvailable = true
          root.gpuHistory = root.pushHist(root.gpuHistory, root.gpuPercent)
        } else {
          root.gpuAvailable = false
        }
      } else if (tag === "DISK" && parts.length >= 4) {
        var dTotal = Number(parts[1]) || 0
        var dUsed = Number(parts[2]) || 0
        var dFree = Number(parts[3]) || 0
        if (dTotal > 0) {
          root.diskTotalGb = dTotal / 1073741824.0
          root.diskUsedGb = dUsed / 1073741824.0
          root.diskFreeGb = dFree / 1073741824.0
          root.diskPercent = Math.max(0, Math.min(100, Math.round(100 * dUsed / dTotal)))
        }
      } else if (tag === "NET" && parts.length >= 4) {
        var rx = Number(parts[1]) || 0
        var tx = Number(parts[2]) || 0
        root.totalRxBytes = rx
        root.totalTxBytes = tx
        root.netIface = sanitizePlain(parts[3]) || "-"
        if (root._prevNetTime >= 0 && now > root._prevNetTime) {
          var sec = (now - root._prevNetTime) / 1000.0
          if (sec > 0) {
            root.rxBytesPerSec = rx >= root._prevRxBytes ? (rx - root._prevRxBytes) / sec : 0
            root.txBytesPerSec = tx >= root._prevTxBytes ? (tx - root._prevTxBytes) / sec : 0
            root.dnHistory = root.pushHist(root.dnHistory, root.rxBytesPerSec)
            root.upHistory = root.pushHist(root.upHistory, root.txBytesPerSec)
          }
        }
        root._prevRxBytes = rx
        root._prevTxBytes = tx
        root._prevNetTime = now
      } else if (tag === "IP" && parts.length >= 2) {
        root.localIp = sanitizePlain(parts[1]) || "-"
      } else if (tag === "LOAD" && parts.length >= 4) {
        root.loadAvg = sanitizePlain(parts[1] + " " + parts[2] + " " + parts[3])
      } else if (tag === "UP" && parts.length >= 2) {
        root.uptimeStr = formatUptime(Number(parts[1]) || 0)
      }
    }
  }

  function parseProcOutput(output) {
    if (root.armedPid !== "") return
    var nextTopCpu = []
    var nextTopMem = []
    var nextAll = []
    var lines = String(output || "").split("\n")

    for (var i = 0; i < lines.length; i++) {
      var raw = lines[i]
      if (!raw || !raw.trim()) continue
      var parts = raw.split("\t")
      if (parts.length < 5) continue
      var tag = parts[0].trim()
      var entry = {
        pid: sanitizePlain(parts[1].trim()),
        cpu: Number(parts[2]) || 0,
        mem: Number(parts[3]) || 0,
        name: sanitizePlain(parts[4].trim())
      }
      if (!entry.pid) continue
      if (tag === "TOPCPU") nextTopCpu.push(entry)
      else if (tag === "TOPMEM") nextTopMem.push(entry)
      else if (tag === "ALLPROC") nextAll.push(entry)
    }

    if (nextAll.length > 0) {
      root.allProcsList = nextAll
      root.topCpuList = nextAll.slice(0, 8)
      root.topMemList = nextAll.slice().sort(function(a, b) {
        return (b.mem - a.mem) || (b.cpu - a.cpu)
      }).slice(0, 8)
    } else {
      if (nextTopCpu.length > 0) root.topCpuList = nextTopCpu
      if (nextTopMem.length > 0) root.topMemList = nextTopMem
    }
  }

  function pollStats() {
    if (!paused && !probeProcess.running) {
      probeProcess.running = true
    }
    if (!paused) pollProcs(false)
  }

  function pollProcs(force) {
    if (!root.popupOpen) return
    if (!root.showProcs && !root.taskManagerOpen) return
    if (!force && root.armedPid !== "") return
    if (procProbeProcess.running) return
    if (root.taskManagerOpen) {
      procProbeProcess.command = [
        "sh", "-c",
        "ps -eo pid=,%cpu=,%mem=,comm= --sort=-%cpu | awk '{pid=$1; cpu=$2; mem=$3; sub(/^[[:space:]]*[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+/, \"\"); printf \"ALLPROC\\t%s\\t%s\\t%s\\t%s\\n\", pid, cpu, mem, $0}'"
      ]
    } else {
      procProbeProcess.command = [
        "sh", "-c",
        "ps -eo pid=,%cpu=,%mem=,comm= --sort=-%cpu | awk 'NR<=8{pid=$1; cpu=$2; mem=$3; sub(/^[[:space:]]*[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+/, \"\"); printf \"TOPCPU\\t%s\\t%s\\t%s\\t%s\\n\", pid, cpu, mem, $0}'; "
        + "ps -eo pid=,%cpu=,%mem=,comm= --sort=-%mem | awk 'NR<=8{pid=$1; cpu=$2; mem=$3; sub(/^[[:space:]]*[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+/, \"\"); printf \"TOPMEM\\t%s\\t%s\\t%s\\t%s\\n\", pid, cpu, mem, $0}'"
      ]
    }
    procProbeProcess.running = true
  }

  Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Process {
    id: probeProcess
    command: [
      "sh", "-c",
      "awk '/^cpu /{print \"CPU\", $2, $3, $4, $5, $6, $7, $8, $9} /^cpu[0-9]+ /{if(full==\"1\"){idle=$5+$6; tot=0; for(i=2;i<=NF;i++) tot+=$i; printf \"%s%d:%d\", (c++?\" \":\"CORES \"), tot-idle, tot}} END{if(c) print \"\"}' full=\"$1\" /proc/stat; "
      + "if [ \"$1\" = \"1\" ]; then awk '/^cpu MHz/{s+=$4; n++} END{if(n>0) printf \"CPUFREQ %.0f\\n\", s/n; else print \"CPUFREQ 0\"}' /proc/cpuinfo; fi; "
      + "awk '/^MemTotal:/{mt=$2} /^MemAvailable:/{ma=$2} /^SwapTotal:/{st=$2} /^SwapFree:/{sf=$2} END{printf \"MEM %d %d %d %d\\n\", mt, ma, st, sf}' /proc/meminfo; "
      + "cput=0; gput=0; nvmet=0; fan=0; "
      + "for h in /sys/class/hwmon/hwmon*; do "
      + "  read -r name < \"$h/name\" 2>/dev/null || name=\"\"; "
      + "  case \"$name\" in "
      + "    coretemp|k10temp|zenpower) [ \"$cput\" -eq 0 ] && [ -r \"$h/temp1_input\" ] && { read -r cput < \"$h/temp1_input\" 2>/dev/null || cput=0; } ;; "
      + "    amdgpu|nouveau|radeon) [ \"$gput\" -eq 0 ] && [ -r \"$h/temp1_input\" ] && { read -r gput < \"$h/temp1_input\" 2>/dev/null || gput=0; } ;; "
      + "    nvme) [ \"$nvmet\" -eq 0 ] && [ -r \"$h/temp1_input\" ] && { read -r nvmet < \"$h/temp1_input\" 2>/dev/null || nvmet=0; } ;; "
      + "    dell_ddv|dell_smm|thinkpad|asus*|nct*|it87*) "
      + "      [ \"$fan\" -eq 0 ] && [ -r \"$h/fan1_input\" ] && { read -r fan < \"$h/fan1_input\" 2>/dev/null || fan=0; }; "
      + "      [ \"$gput\" -eq 0 ] && [ -r \"$h/temp2_input\" ] && { read -r gput < \"$h/temp2_input\" 2>/dev/null || gput=0; } ;; "
      + "  esac; "
      + "done; "
      + "if [ \"$cput\" -eq 0 ]; then "
      + "  for z in /sys/class/thermal/thermal_zone*; do "
      + "    read -r t < \"$z/type\" 2>/dev/null || t=\"\"; "
      + "    case \"$t\" in x86_pkg_temp|TCPU) [ -r \"$z/temp\" ] && { read -r cput < \"$z/temp\" 2>/dev/null || cput=0; } && break ;; esac; "
      + "  done; "
      + "fi; "
      + "echo \"SENSORS ${cput:-0} ${gput:-0} ${nvmet:-0} ${fan:-0}\"; "
      + "gpu=\"NA 0 0 0\"; "
      + "for c in /sys/class/drm/card*; do "
      + "  if [ -r \"$c/gt/gt0/rc6_residency_ms\" ]; then "
      + "    read -r rc6 < \"$c/gt/gt0/rc6_residency_ms\" 2>/dev/null || rc6=0; "
      + "    read -r cur < \"$c/gt_act_freq_mhz\" 2>/dev/null || cur=0; "
      + "    read -r max < \"$c/gt_max_freq_mhz\" 2>/dev/null || max=0; "
      + "    gpu=\"RC6 ${rc6:-0} ${cur:-0} ${max:-0}\"; break; "
      + "  elif [ -r \"$c/device/gpu_busy_percent\" ]; then "
      + "    read -r busy < \"$c/device/gpu_busy_percent\" 2>/dev/null || busy=0; "
      + "    gpu=\"PCT ${busy:-0} 0 0\"; break; "
      + "  fi; "
      + "done; "
      + "echo \"GPU $gpu\"; "
      + "if [ \"$1\" = \"1\" ]; then df -B1 / | awk 'NR==2{print \"DISK\", $2, $3, $4}'; fi; "
      + "rx=0; tx=0; ifaces=\"\"; "
      + "for d in /sys/class/net/*; do "
      + "  [ -e \"$d/device\" ] || continue; "
      + "  iface=${d##*/}; "
      + "  read -r r < \"$d/statistics/rx_bytes\" 2>/dev/null || r=0; "
      + "  read -r t < \"$d/statistics/tx_bytes\" 2>/dev/null || t=0; "
      + "  rx=$((rx + r)); tx=$((tx + t)); "
      + "  read -r op < \"$d/operstate\" 2>/dev/null || op=\"\"; "
      + "  [ \"$op\" = \"up\" ] && ifaces=\"${ifaces:+$ifaces,}$iface\"; "
      + "done; "
      + "echo \"NET $rx $tx ${ifaces:--}\"; "
      + "if [ \"$1\" = \"1\" ]; then "
      + "  ip=$(ip -4 -o addr show scope global 2>/dev/null | awk 'NR==1{split($4,a,\"/\"); print a[1]}'); "
      + "  echo \"IP ${ip:--}\"; "
      + "  read -r l1 l5 l15 _ < /proc/loadavg; echo \"LOAD $l1 $l5 $l15\"; "
      + "  read -r up _ < /proc/uptime; echo \"UP ${up%.*}\"; "
      + "fi",
      "probe",
      root.popupOpen ? "1" : "0"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.parseProbeOutput(text)
    }
  }

  Process {
    id: procProbeProcess
    command: ["sh", "-c", "true"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.parseProcOutput(text)
    }
  }

  Process {
    id: killProc
    property string stderrText: ""
    command: ["true"]
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: killProc.stderrText = String(text || "").trim()
    }
    onExited: function(exitCode, exitStatus) {
      if (exitCode === 0) {
        var label = root._pendingKillName ? (root._pendingKillName + " (" + root._pendingKillPid + ")") : root._pendingKillPid
        root.showKillStatus(strings.t("killSent").arg(root._pendingKillSignal).arg(label), false)
      } else {
        var err = killProc.stderrText || ("exit " + exitCode)
        root.showKillStatus(strings.t("killFailed").arg(err), true)
      }
      killProc.stderrText = ""
      recheckTimer.restart()
    }
  }

  Timer {
    id: pollTimer
    interval: root.pollMs
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: root.pollStats()
  }

  Timer {
    id: armTimer
    interval: 2500
    repeat: false
    onTriggered: root.armedPid = ""
  }

  Timer {
    id: recheckTimer
    interval: 300
    repeat: false
    onTriggered: {
      if (!probeProcess.running) probeProcess.running = true
      root.pollProcs(true)
    }
  }

  Timer {
    id: killStatusTimer
    interval: 3000
    repeat: false
    onTriggered: root.killStatusMsg = ""
  }

  // Crisp native-rendered text matching Omarchy's WidgetButton
  component CrispText: Text {
    textFormat: Text.PlainText
    font.family: root.barFont
    renderType: Text.NativeRendering
  }

  // Top bar icon + value module using Omarchy's OpticalGlyph
  component BarMod: Row {
    property string icon: ""
    property color iconColor: root.cCool
    property string valueText: ""
    property color valueColor: root.barForeground
    spacing: Style.space(4)
    anchors.verticalCenter: parent.verticalCenter

    OpticalGlyph {
      width: Style.space(14)
      height: Style.space(14)
      paintedSize: Style.space(13)
      fontFamily: root.barFont
      text: parent.icon
      color: parent.iconColor
      anchors.verticalCenter: parent.verticalCenter
    }

    CrispText {
      text: parent.valueText
      color: parent.valueColor
      font.pixelSize: Style.font.body
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  // Top bar active bottom border (matches aria-expanded="true")
  Rectangle {
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    height: Style.space(2)
    color: root.popupOpen ? root.cAccent : (mouseArea.containsMouse ? Util.alpha(root.barForeground, 0.25) : "transparent")
  }

  Row {
    id: contentRow
    anchors.centerIn: parent
    spacing: Style.space(11)

    OpticalGlyph {
      visible: !root.anyBarItemVisible
      width: Style.space(14)
      height: Style.space(14)
      paintedSize: Style.space(13)
      fontFamily: root.barFont
      text: "\u{F0EE0}"
      color: root.cAccent
      anchors.verticalCenter: parent.verticalCenter
    }

    BarMod {
      visible: root.showCpu
      icon: "\u{F0EE0}"
      iconColor: root.cCool
      valueText: Commons.I18n.formatNumber(root.cpuPercent, 0) + "%"
    }

    BarMod {
      visible: root.showTemp
      icon: "\u{F050F}"
      iconColor: root.cpuTempC > root.tempCritC ? root.cBad : root.cWarn
      valueText: root.formatTemp(root.cpuTempC, false)
      valueColor: root.cpuTempC > root.tempCritC ? root.cBad : root.barForeground
    }

    BarMod {
      visible: root.showMem
      icon: "\u{F035B}"
      iconColor: root.cAccent
      valueText: Commons.I18n.formatNumber(root.memPercent, 0) + "%"
    }

    BarMod {
      visible: root.showGpu
      icon: "\u{F08AE}"
      iconColor: root.cOk
      valueText: root.gpuAvailable ? (Commons.I18n.formatNumber(root.gpuPercent, 0) + "%") : strings.t("unavailable")
    }

    BarMod {
      visible: root.showDn
      icon: "\u{F0045}"
      iconColor: root.cOk
      valueText: root.formatCompactRate(root.rxBytesPerSec)
      valueColor: root.cOk
    }

    BarMod {
      visible: root.showUp
      icon: "\u{F005D}"
      iconColor: root.cBad
      valueText: root.formatCompactRate(root.txBytesPerSec)
      valueColor: root.cBad
    }
  }

  MouseArea {
    id: mouseArea
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    cursorShape: Qt.PointingHandCursor

    onEntered: if (root.bar) root.bar.showTooltip(root, root.buildTooltip())
    onExited: if (root.bar) root.bar.hideTooltip(root)
    onClicked: function(mouse) {
      if (root.bar) root.bar.hideTooltip(root)
      if (mouse.button === Qt.RightButton) {
        if (root.popupOpen && root.taskManagerOpen && !root.settingsOpen) {
          root.popupOpen = false
        } else {
          root.settingsOpen = false
          root.taskManagerOpen = true
          root.popupOpen = true
          root.pollProcs(true)
        }
      } else {
        if (root.popupOpen && !root.taskManagerOpen) {
          root.popupOpen = false
        } else {
          root.settingsOpen = false
          root.taskManagerOpen = false
          root.popupOpen = true
        }
      }
    }
  }

  // Reusable architectural components matching the mockup
  component FlatBtn: Rectangle {
    id: btn
    property string label: ""
    property bool active: false
    signal clicked()

    implicitWidth: btnTxt.implicitWidth + Style.space(18)
    implicitHeight: Style.space(23)
    radius: 2
    color: "transparent"
    border.width: 1
    border.color: btn.active ? root.cAccent : (btnMouse.containsMouse ? root.cMute : root.cLine)

    Text {
      id: btnTxt
      anchors.centerIn: parent
      textFormat: Text.PlainText; renderType: Text.NativeRendering
      text: btn.label
      color: btn.active ? root.cAccent : root.cInk
      font.family: Style.font.family
      font.pixelSize: root.pCaption + 1
    }

    MouseArea {
      id: btnMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: btn.clicked()
    }
  }

  component Sparkline: Canvas {
    id: sp
    property var values: []
    property color strokeColor: root.cAccent
    property real maxValue: 100

    onValuesChanged: if (root.popupOpen) requestPaint()
    onStrokeColorChanged: if (root.popupOpen) requestPaint()
    onMaxValueChanged: if (root.popupOpen) requestPaint()
    onWidthChanged: if (root.popupOpen) requestPaint()
    onHeightChanged: if (root.popupOpen) requestPaint()
    onVisibleChanged: if (visible) requestPaint()

    onPaint: {
      var ctx = getContext("2d")
      ctx.clearRect(0, 0, width, height)
      var arr = sp.values || []
      if (arr.length < 2 || width <= 0 || height <= 0) return

      var maxV = sp.maxValue > 0 ? sp.maxValue : 100
      var step = width / (root.histLen - 1)
      var offset = root.histLen - arr.length

      ctx.beginPath()
      ctx.moveTo(offset * step, height)
      for (var i = 0; i < arr.length; i++) {
        var x = (i + offset) * step
        var ratio = Math.max(0, Math.min(1, Number(arr[i]) / maxV))
        var y = (height - 1) - ratio * (height - 3)
        ctx.lineTo(x, y)
      }
      ctx.lineTo(width, height)
      ctx.closePath()
      ctx.fillStyle = Qt.rgba(sp.strokeColor.r, sp.strokeColor.g, sp.strokeColor.b, 0.16)
      ctx.fill()

      ctx.beginPath()
      for (var j = 0; j < arr.length; j++) {
        var px = (j + offset) * step
        var pr = Math.max(0, Math.min(1, Number(arr[j]) / maxV))
        var py = (height - 1) - pr * (height - 3)
        if (j === 0) ctx.moveTo(px, py)
        else ctx.lineTo(px, py)
      }
      ctx.strokeStyle = sp.strokeColor
      ctx.lineWidth = 1.5
      ctx.stroke()
    }
  }

  component CheckOption: Item {
    id: chk
    property string label: ""
    property bool checked: false
    signal toggled()

    implicitWidth: chkRow.implicitWidth
    implicitHeight: Style.space(20)

    Row {
      id: chkRow
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(6)

      Rectangle {
        width: Style.space(13)
        height: Style.space(13)
        radius: 2
        color: chk.checked ? root.cAccent : "transparent"
        border.width: 1
        border.color: chk.checked ? root.cAccent : root.cMute
        anchors.verticalCenter: parent.verticalCenter

        Text {
          visible: chk.checked
          anchors.centerIn: parent
          textFormat: Text.PlainText; renderType: Text.NativeRendering
          text: "✓"
          color: "#ffffff"
          font.family: Style.font.family
          font.pixelSize: root.pCaption - 1
          font.bold: true
        }
      }

      Text {
        textFormat: Text.PlainText; renderType: Text.NativeRendering
        text: chk.label
        color: root.cInk
        font.family: Style.font.family
        font.pixelSize: root.pBodySmall
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: chk.toggled()
    }
  }

  component RangeRow: Row {
    id: rrow
    property string label: ""
    property int value: 65
    property int minVal: 40
    property int maxVal: 95
    property string unit: "%"
    signal adjusted(int nextVal)

    width: parent.width
    spacing: Style.space(8)
    height: Style.space(22)

    Text {
      width: Math.max(80, parent.width - Style.space(165))
      elide: Text.ElideRight
      textFormat: Text.PlainText; renderType: Text.NativeRendering
      text: rrow.label
      color: root.cMute
      font.family: Style.font.family
      font.pixelSize: root.pBodySmall
      anchors.verticalCenter: parent.verticalCenter
    }

    Item {
      id: trackWrap
      width: Style.space(106)
      height: Style.space(18)
      anchors.verticalCenter: parent.verticalCenter

      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: 4
        color: root.cLine

        Rectangle {
          width: parent.width * Math.max(0, Math.min(1, (rrow.value - rrow.minVal) / Math.max(1, rrow.maxVal - rrow.minVal)))
          height: parent.height
          color: root.cAccent
        }
      }

      Rectangle {
        width: Style.space(10)
        height: Style.space(10)
        radius: 2
        color: root.cAccent
        anchors.verticalCenter: parent.verticalCenter
        x: Math.max(0, Math.min(parent.width - width, (parent.width - width) * (rrow.value - rrow.minVal) / Math.max(1, rrow.maxVal - rrow.minVal)))
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        function updateFromX(mx) {
          var ratio = Math.max(0, Math.min(1, mx / width))
          var next = Math.round(rrow.minVal + ratio * (rrow.maxVal - rrow.minVal))
          rrow.adjusted(next)
        }
        onPressed: function(m) { updateFromX(m.x) }
        onPositionChanged: function(m) { if (pressed) updateFromX(m.x) }
      }
    }

    Text {
      width: Style.space(44)
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText; renderType: Text.NativeRendering
      text: rrow.value + rrow.unit
      color: root.cInk
      font.family: Style.font.family
      font.pixelSize: root.pBodySmall
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  KeyboardPanel {
    id: popup
    anchorItem: root
    focusTarget: rootItem
    bar: root.bar
    owner: root
    open: root.popupOpen
    centerOnBar: root.popupPos === "center"
    padding: 0
    contentWidth: popup.fittedContentWidth(Style.space(460))
    contentHeight: popup.fittedContentHeight(rootItem.implicitHeight)

    onOpenChanged: {
      if (open) {
        root.pollProcs(true)
      } else {
        root.armedPid = ""
      }
    }

    FocusScope {
      id: rootItem
      width: parent.width
      implicitHeight: outerCol.implicitHeight + Style.space(22)
      focus: root.popupOpen

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape) {
          root.popupOpen = false
          event.accepted = true
        } else if (event.key === Qt.Key_Space && !taskSearchInput.activeFocus) {
          root.paused = !root.paused
          event.accepted = true
        } else if (event.key === Qt.Key_Tab && !taskSearchInput.activeFocus) {
          root.procTab = root.procTab === "cpu" ? "ram" : "cpu"
          event.accepted = true
        } else if (event.key === Qt.Key_T && !taskSearchInput.activeFocus) {
          root.settingsOpen = false
          root.taskManagerOpen = !root.taskManagerOpen
          if (root.taskManagerOpen) root.pollProcs(true)
          event.accepted = true
        }
      }

      // 2px top accent border inside the card
      Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 2
        color: root.cAccent
      }

      Column {
        id: outerCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: Style.space(12)
        anchors.leftMargin: Style.space(12)
        anchors.rightMargin: Style.space(12)
        spacing: root.compactMode ? Style.space(6) : Style.space(8)

        // Header
        Row {
          width: parent.width
          spacing: Style.space(8)

          Column {
            spacing: 1

            Text {
              textFormat: Text.PlainText; renderType: Text.NativeRendering
              text: strings.t("title")
              color: root.cInk
              font.family: Style.font.family
              font.pixelSize: root.pBody + 1
              font.bold: true
            }

            Text {
              textFormat: Text.PlainText; renderType: Text.NativeRendering
              text: "up " + root.uptimeStr + " · load " + root.loadAvg
              color: root.cMute
              font.family: Style.font.family
              font.pixelSize: root.pCaption + 1
            }
          }

          Item {
            width: Math.max(0, parent.width - x - hdrBtns.implicitWidth)
            height: 1
          }

          Row {
            id: hdrBtns
            spacing: Style.space(4)

            FlatBtn {
              label: root.settingsOpen ? strings.t("done") : strings.t("settings")
              active: root.settingsOpen
              onClicked: {
                root.settingsOpen = !root.settingsOpen
                if (root.settingsOpen) root.taskManagerOpen = false
              }
            }

            FlatBtn {
              label: root.taskManagerOpen ? strings.t("back") : strings.t("tasks")
              active: root.taskManagerOpen
              onClicked: {
                root.settingsOpen = false
                root.taskManagerOpen = !root.taskManagerOpen
                if (root.taskManagerOpen) root.pollProcs(true)
              }
            }

            FlatBtn {
              label: strings.t("btop")
              onClicked: {
                root.popupOpen = false
                if (root.bar) root.bar.run("omarchy-launch-tui btop")
              }
            }
          }
        }

        // Dynamic thermal / memory alert banner
        Item {
          readonly property bool isCrit: root.cpuTempC > root.tempCritC || root.memPercent > root.critPct
          readonly property bool isWarn: !isCrit && (root.cpuTempC > root.tempWarnC || root.memPercent > root.warnPct)
          visible: !root.settingsOpen && !root.taskManagerOpen && (isCrit || isWarn)
          width: parent.width
          implicitHeight: noteText.implicitHeight + Style.space(4)

          Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 2
            color: parent.isCrit ? root.cBad : root.cWarn
          }

          Text {
            id: noteText
            anchors.left: parent.left
            anchors.leftMargin: Style.space(8)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText; renderType: Text.NativeRendering
            wrapMode: Text.WordWrap
            text: parent.isCrit
              ? (root.cpuTempC > root.tempCritC ? strings.t("hotCrit") : strings.t("memCrit"))
              : (root.cpuTempC > root.tempWarnC ? strings.t("hotWarn") : strings.t("memWarn"))
            color: root.cInk
            font.family: Style.font.family
            font.pixelSize: root.pCaption + 1
          }
        }

        // SETTINGS VIEW
        Column {
          visible: root.settingsOpen
          width: parent.width
          spacing: Style.space(6)

          Text {
            textFormat: Text.PlainText; renderType: Text.NativeRendering
            text: strings.t("topBarModules")
            color: root.cMute
            font.family: Style.font.family
            font.pixelSize: root.pCaption
          }

          Flow {
            width: parent.width
            spacing: Style.space(12)

            CheckOption { label: strings.t("cpu"); checked: root.showCpu; onToggled: root.setPref("showCpu", !root.showCpu, true) }
            CheckOption { label: strings.t("temp"); checked: root.showTemp; onToggled: root.setPref("showTemp", !root.showTemp, true) }
            CheckOption { label: strings.t("mem"); checked: root.showMem; onToggled: root.setPref("showMem", !root.showMem, true) }
            CheckOption { label: strings.t("gpu"); checked: root.showGpu; onToggled: root.setPref("showGpu", !root.showGpu, true) }
            CheckOption { label: strings.t("down"); checked: root.showDn; onToggled: root.setPref("showDn", !root.showDn, true) }
            CheckOption { label: strings.t("up"); checked: root.showUp; onToggled: root.setPref("showUp", !root.showUp, true) }
          }

          Text {
            textFormat: Text.PlainText; renderType: Text.NativeRendering
            text: strings.t("popupSections")
            color: root.cMute
            font.family: Style.font.family
            font.pixelSize: root.pCaption
            topPadding: Style.space(4)
          }

          Flow {
            width: parent.width
            spacing: Style.space(12)

            CheckOption { label: strings.t("cores"); checked: root.showCores; onToggled: root.setPref("showCores", !root.showCores, true) }
            CheckOption { label: strings.t("temperatures"); checked: root.showTemps; onToggled: root.setPref("showTemps", !root.showTemps, true) }
            CheckOption { label: strings.t("network"); checked: root.showNet; onToggled: root.setPref("showNet", !root.showNet, true) }
            CheckOption { label: strings.t("processes"); checked: root.showProcs; onToggled: root.setPref("showProcs", !root.showProcs, true) }
          }

          Rectangle { width: parent.width; height: 1; color: root.cLine }

          Text {
            textFormat: Text.PlainText; renderType: Text.NativeRendering
            text: strings.t("display")
            color: root.cMute
            font.family: Style.font.family
            font.pixelSize: root.pCaption
          }

          // Display segmented controls
          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optTemp"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - segT.implicitWidth); height: 1 }
            Row {
              id: segT; spacing: -1
              FlatBtn { label: "°C"; active: !root.useFahrenheit; onClicked: root.setPref("tempUnit", "C", false) }
              FlatBtn { label: "°F"; active: root.useFahrenheit; onClicked: root.setPref("tempUnit", "F", false) }
            }
          }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optNetUnits"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - segN.implicitWidth); height: 1 }
            Row {
              id: segN; spacing: -1
              FlatBtn { label: strings.t("optBytes"); active: !root.netBits; onClicked: root.setPref("netBits", false, true) }
              FlatBtn { label: strings.t("optBits"); active: root.netBits; onClicked: root.setPref("netBits", true, true) }
            }
          }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optRefresh"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - segR.implicitWidth); height: 1 }
            Row {
              id: segR; spacing: -1
              FlatBtn { label: "0.5s"; active: root.pollMs === 500; onClicked: root.setPref("pollMs", 500, true) }
              FlatBtn { label: "1s"; active: root.pollMs === 1000; onClicked: root.setPref("pollMs", 1000, true) }
              FlatBtn { label: "2s"; active: root.pollMs === 2000; onClicked: root.setPref("pollMs", 2000, true) }
              FlatBtn { label: "5s"; active: root.pollMs === 5000; onClicked: root.setPref("pollMs", 5000, true) }
            }
          }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optProcsShown"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - segP.implicitWidth); height: 1 }
            Row {
              id: segP; spacing: -1
              FlatBtn { label: "3"; active: root.procCount === 3; onClicked: root.setPref("procCount", 3, true) }
              FlatBtn { label: "5"; active: root.procCount === 5; onClicked: root.setPref("procCount", 5, true) }
              FlatBtn { label: "8"; active: root.procCount === 8; onClicked: root.setPref("procCount", 8, true) }
            }
          }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optDefaultList"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - segD.implicitWidth); height: 1 }
            Row {
              id: segD; spacing: -1
              FlatBtn { label: strings.t("cpu"); active: root.defaultTab === "cpu"; onClicked: root.setPref("defaultTab", "cpu", false) }
              FlatBtn { label: strings.t("mem"); active: root.defaultTab === "ram"; onClicked: root.setPref("defaultTab", "ram", false) }
            }
          }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optDensity"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - segDen.implicitWidth); height: 1 }
            Row {
              id: segDen; spacing: -1
              FlatBtn { label: strings.t("optComfortable"); active: !root.compactMode; onClicked: root.setPref("compact", false, true) }
              FlatBtn { label: strings.t("optCompact"); active: root.compactMode; onClicked: root.setPref("compact", true, true) }
            }
          }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optPopupPos"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - segPos.implicitWidth); height: 1 }
            Row {
              id: segPos; spacing: -1
              FlatBtn { label: strings.t("optAnchor"); active: root.popupPos === "anchor"; onClicked: root.setPref("popupPos", "anchor", false) }
              FlatBtn { label: strings.t("optCenter"); active: root.popupPos === "center"; onClicked: root.setPref("popupPos", "center", false) }
            }
          }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optAccent"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - swatches.implicitWidth); height: 1 }
            Row {
              id: swatches
              spacing: Style.space(6)
              Repeater {
                model: root.accentSwatches
                delegate: Rectangle {
                  width: Style.space(18)
                  height: Style.space(18)
                  color: modelData
                  border.width: String(root.cAccent).toLowerCase() === modelData.toLowerCase() ? 2 : 1
                  border.color: String(root.cAccent).toLowerCase() === modelData.toLowerCase() ? root.cInk : root.cLine
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setPref("accentColor", modelData, false)
                  }
                }
              }
            }
          }

          Rectangle { width: parent.width; height: 1; color: root.cLine }

          Text {
            textFormat: Text.PlainText; renderType: Text.NativeRendering
            text: strings.t("alerts")
            color: root.cMute
            font.family: Style.font.family
            font.pixelSize: root.pCaption
          }

          RangeRow { label: strings.t("warnUsage"); value: root.warnPct; minVal: 40; maxVal: 95; unit: "%"; onAdjusted: function(v) { root.setPref("warnPct", v, true) } }
          RangeRow { label: strings.t("critUsage"); value: root.critPct; minVal: 50; maxVal: 99; unit: "%"; onAdjusted: function(v) { root.setPref("critPct", v, true) } }
          RangeRow { label: strings.t("warnTemp"); value: root.tempWarnC; minVal: 50; maxVal: 90; unit: "°C"; onAdjusted: function(v) { root.setPref("tempWarnC", v, true) } }
          RangeRow { label: strings.t("critTemp"); value: root.tempCritC; minVal: 60; maxVal: 100; unit: "°C"; onAdjusted: function(v) { root.setPref("tempCritC", v, true) } }

          Rectangle { width: parent.width; height: 1; color: root.cLine }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("savedAuto"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - resetBtn.implicitWidth); height: 1 }
            FlatBtn { id: resetBtn; label: strings.t("resetDefaults"); onClicked: root.resetDefaults() }
          }
        }

        // Kill feedback banner
        Rectangle {
          visible: !root.settingsOpen && root.killStatusMsg !== ""
          width: parent.width
          implicitHeight: killStatusLbl.implicitHeight + Style.space(8)
          radius: 3
          color: Util.alpha(root.killStatusError ? root.cBad : root.cOk, 0.14)
          border.width: 1
          border.color: Util.alpha(root.killStatusError ? root.cBad : root.cOk, 0.45)

          Text {
            id: killStatusLbl
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(8)
            textFormat: Text.PlainText; renderType: Text.NativeRendering
            wrapMode: Text.WordWrap
            text: root.killStatusMsg
            color: root.killStatusError ? root.cBad : root.cOk
            font.family: Style.font.family
            font.pixelSize: root.pCaption + 1
          }
        }

        // TASK MANAGER VIEW
        Column {
          visible: !root.settingsOpen && root.taskManagerOpen
          width: parent.width
          spacing: Style.space(6)

          // Filter input
          Rectangle {
            width: parent.width
            height: Style.space(28)
            radius: 3
            color: Util.alpha(root.cInk, 0.04)
            border.width: 1
            border.color: taskSearchInput.activeFocus ? root.cAccent : root.cLine

            TextInput {
              id: taskSearchInput
              anchors.left: parent.left
              anchors.right: clearFilterBtn.visible ? clearFilterBtn.left : parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(6)
              color: root.cInk
              selectionColor: Util.alpha(root.cAccent, 0.35)
              font.family: Style.font.family
              font.pixelSize: root.pBodySmall
              clip: true
              text: root.taskFilter
              onTextChanged: root.taskFilter = text
            }

            Text {
              anchors.left: taskSearchInput.left
              anchors.verticalCenter: parent.verticalCenter
              visible: taskSearchInput.text.length === 0
              textFormat: Text.PlainText; renderType: Text.NativeRendering
              text: strings.t("filterProcs")
              color: root.cMute
              font.family: Style.font.family
              font.pixelSize: root.pBodySmall
            }

            Rectangle {
              id: clearFilterBtn
              visible: taskSearchInput.text.length > 0
              anchors.right: parent.right
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(18)
              height: Style.space(18)
              radius: 2
              color: clearFilterArea.containsMouse ? Util.alpha(root.cInk, 0.1) : "transparent"

              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText; renderType: Text.NativeRendering
                text: "×"
                color: root.cMute
                font.family: Style.font.family
                font.pixelSize: root.pBodySmall
              }

              MouseArea {
                id: clearFilterArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  taskSearchInput.text = ""
                  root.taskFilter = ""
                }
              }
            }
          }

          // Sort & count row
          Row {
            id: taskSortRow
            width: parent.width
            readonly property var tasksModel: root.taskManagerOpen ? root.filteredTasks() : []

            Text {
              textFormat: Text.PlainText; renderType: Text.NativeRendering
              text: strings.t("procCountLabel").arg(taskSortRow.tasksModel.length)
              color: root.cMute
              font.family: Style.font.family
              font.pixelSize: root.pCaption
              anchors.verticalCenter: parent.verticalCenter
            }

            Item { width: Math.max(0, parent.width - x - taskSortBtns.implicitWidth); height: 1 }

            Row {
              id: taskSortBtns
              spacing: Style.space(4)
              FlatBtn {
                label: root.paused ? strings.t("resume") : strings.t("pause")
                active: root.paused
                onClicked: root.paused = !root.paused
              }
              FlatBtn { label: strings.t("cpu"); active: root.taskSort === "cpu"; onClicked: root.taskSort = "cpu" }
              FlatBtn { label: strings.t("mem"); active: root.taskSort === "mem"; onClicked: root.taskSort = "mem" }
              FlatBtn { label: strings.t("pidLabel"); active: root.taskSort === "pid"; onClicked: root.taskSort = "pid" }
              FlatBtn { label: strings.t("nameLabel"); active: root.taskSort === "name"; onClicked: root.taskSort = "name" }
            }
          }

          Rectangle { width: parent.width; height: 1; color: root.cLine }

          // Scrollable process list
          ListView {
            id: taskListView
            width: parent.width
            height: Style.space(340)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: taskSortRow.tasksModel

            delegate: Column {
              width: taskListView.width

              Rectangle {
                visible: index > 0
                width: parent.width
                height: 1
                color: root.cLine
              }

              Row {
                width: parent.width
                height: Style.space(26)
                spacing: Style.space(6)
                readonly property bool isArmed: root.armedPid === modelData.pid
                readonly property int btnWidth: isArmed ? Style.space(48) : Style.space(22)

                Row {
                  width: parent.width - Style.space(44) - Style.space(44) - parent.btnWidth - Style.space(18)
                  spacing: Style.space(6)
                  clip: true
                  anchors.verticalCenter: parent.verticalCenter

                  Text {
                    width: Math.min(implicitWidth, parent.width - Style.space(46))
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: modelData.name
                    color: root.cInk
                    font.family: Style.font.family
                    font.pixelSize: root.pBodySmall
                    elide: Text.ElideRight
                  }

                  Text {
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: modelData.pid
                    color: root.cMute
                    font.family: Style.font.family
                    font.pixelSize: root.pCaption
                    anchors.baseline: parent.children[0].baseline
                  }
                }

                Text {
                  width: Style.space(44)
                  horizontalAlignment: Text.AlignRight
                  textFormat: Text.PlainText; renderType: Text.NativeRendering
                  text: Commons.I18n.formatNumber(modelData.cpu, 1) + "%"
                  color: root.taskSort === "cpu" ? root.cInk : root.cMute
                  font.family: Style.font.family
                  font.pixelSize: root.pBodySmall
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  width: Style.space(44)
                  horizontalAlignment: Text.AlignRight
                  textFormat: Text.PlainText; renderType: Text.NativeRendering
                  text: Commons.I18n.formatNumber(modelData.mem, 1) + "%"
                  color: root.taskSort === "mem" ? root.cInk : root.cMute
                  font.family: Style.font.family
                  font.pixelSize: root.pBodySmall
                  anchors.verticalCenter: parent.verticalCenter
                }

                Row {
                  spacing: Style.space(4)
                  anchors.verticalCenter: parent.verticalCenter

                  Rectangle {
                    visible: parent.parent.isArmed
                    width: Style.space(22)
                    height: Style.space(22)
                    radius: 2
                    color: tmForceArea.containsMouse ? root.cBad : Util.alpha(root.cBad, 0.2)
                    border.width: 1
                    border.color: root.cBad

                    Text {
                      anchors.centerIn: parent
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: "-9"
                      color: tmForceArea.containsMouse ? "#ffffff" : root.cBad
                      font.family: Style.font.family
                      font.pixelSize: root.pCaption
                    }

                    MouseArea {
                      id: tmForceArea
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.armOrKill(modelData.pid, modelData.name, true)
                    }
                  }

                  Rectangle {
                    width: Style.space(22)
                    height: Style.space(22)
                    radius: 2
                    color: parent.parent.isArmed ? root.cBad : "transparent"
                    border.width: 1
                    border.color: parent.parent.isArmed ? root.cBad : (tmKillArea.containsMouse ? root.cBad : root.cLine)

                    Text {
                      anchors.centerIn: parent
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: parent.parent.parent.isArmed ? "✓" : "×"
                      color: parent.parent.parent.isArmed ? "#ffffff" : (tmKillArea.containsMouse ? root.cBad : root.cMute)
                      font.family: Style.font.family
                      font.pixelSize: root.pBodySmall
                    }

                    MouseArea {
                      id: tmKillArea
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: function(mouse) {
                        root.armOrKill(modelData.pid, modelData.name, (mouse.modifiers & Qt.ShiftModifier) !== 0)
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // MAIN MONITOR VIEW
        Column {
          visible: !root.settingsOpen && !root.taskManagerOpen
          width: parent.width
          spacing: root.compactMode ? Style.space(6) : Style.space(8)

          // 2x2 Hairline Grid (grid4)
          Rectangle {
            width: parent.width
            implicitHeight: gridCol.implicitHeight + 2
            color: root.cLine

            readonly property int padV: root.compactMode ? Style.space(5) : Style.space(8)
            readonly property int padH: root.compactMode ? Style.space(8) : Style.space(10)
            readonly property int cellW: Math.floor((width - 3) / 2)

            Column {
              id: gridCol
              x: 1
              y: 1
              width: parent.width - 2
              spacing: 1

              // Top Row: CPU | Memory
              Row {
                width: parent.width
                spacing: 1

                // CPU Block
                Rectangle {
                  width: Math.floor((parent.width - 1) / 2)
                  height: Math.max(cpuBlkCol.implicitHeight, memBlkCol.implicitHeight) + (root.compactMode ? Style.space(10) : Style.space(16))
                  color: root.cPanel

                  Column {
                    id: cpuBlkCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: root.compactMode ? Style.space(5) : Style.space(8)
                    anchors.leftMargin: root.compactMode ? Style.space(8) : Style.space(10)
                    anchors.rightMargin: root.compactMode ? Style.space(8) : Style.space(10)
                    spacing: Style.space(3)

                    Row {
                      width: parent.width
                      Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("cpu"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.baseline: cpuValTxt.baseline }
                      Item { width: Math.max(0, parent.width - x - cpuValTxt.implicitWidth); height: 1 }
                      Text { id: cpuValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: Commons.I18n.formatNumber(root.cpuPercent, 0) + "%"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle + 1; font.bold: true }
                    }

                    Sparkline {
                      width: parent.width
                      height: Style.space(26)
                      values: root.cpuHistory
                      strokeColor: root.levelColor(root.cpuPercent)
                      maxValue: 100
                    }

                    Text {
                      width: parent.width
                      elide: Text.ElideRight
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: (root.cpuFreqMhz > 0 ? (Commons.I18n.formatNumber(root.cpuFreqMhz / 1000.0, 2) + " GHz · ") : "") + root.formatTemp(root.cpuTempC, true)
                      color: root.cMute
                      font.family: Style.font.family
                      font.pixelSize: root.pCaption
                    }

                    Row {
                      visible: root.showCores && root.corePcts.length > 0
                      width: parent.width
                      height: Style.space(20)
                      spacing: Style.space(3)

                      Repeater {
                        model: root.corePcts
                        delegate: Rectangle {
                          width: Math.max(2, (parent.width - (root.corePcts.length - 1) * Style.space(3)) / root.corePcts.length)
                          height: parent.height
                          color: root.cLine

                          Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: Math.max(1, parent.height * Math.max(0, Math.min(1, Number(modelData) / 100.0)))
                            color: root.levelColor(Number(modelData))
                            Behavior on height {
                              NumberAnimation { duration: Style.duration(300); easing.type: Easing.OutCubic }
                            }
                          }
                        }
                      }
                    }
                  }
                }

                // Memory Block
                Rectangle {
                  width: parent.width - Math.floor((parent.width - 1) / 2) - 1
                  height: Math.max(cpuBlkCol.implicitHeight, memBlkCol.implicitHeight) + (root.compactMode ? Style.space(10) : Style.space(16))
                  color: root.cPanel

                  Column {
                    id: memBlkCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: root.compactMode ? Style.space(5) : Style.space(8)
                    anchors.leftMargin: root.compactMode ? Style.space(8) : Style.space(10)
                    anchors.rightMargin: root.compactMode ? Style.space(8) : Style.space(10)
                    spacing: Style.space(3)

                    Row {
                      id: memHeaderRow
                      width: parent.width
                      Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("mem"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.baseline: memValTxt.baseline }
                      Item { width: Math.max(0, parent.width - x - memValTxt.implicitWidth); height: 1 }
                      Text { id: memValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: Commons.I18n.formatNumber(root.memPercent, 0) + "%"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle + 1; font.bold: true }
                    }

                    Sparkline {
                      width: parent.width
                      height: Math.max(Style.space(26), cpuBlkCol.implicitHeight - memHeaderRow.implicitHeight - memFooterTxt.implicitHeight - memBlkCol.spacing * 2)
                      values: root.memHistory
                      strokeColor: root.levelColor(root.memPercent)
                      maxValue: 100
                    }

                    Text {
                      id: memFooterTxt
                      width: parent.width
                      elide: Text.ElideRight
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: Commons.I18n.formatNumber(root.memUsedGb, 1) + " " + strings.t("of") + " " + Commons.I18n.formatNumber(root.memTotalGb, 1) + " GB · " + strings.t("swap") + " " + Commons.I18n.formatNumber(root.swapPercent, 0) + "%"
                      color: root.cMute
                      font.family: Style.font.family
                      font.pixelSize: root.pCaption
                    }
                  }
                }
              }

              // Bottom Row: GPU | Disk /
              Row {
                width: parent.width
                spacing: 1

                // GPU Block
                Rectangle {
                  width: Math.floor((parent.width - 1) / 2)
                  height: Math.max(gpuBlkCol.implicitHeight, dskBlkCol.implicitHeight) + (root.compactMode ? Style.space(10) : Style.space(16))
                  color: root.cPanel

                  Column {
                    id: gpuBlkCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: root.compactMode ? Style.space(5) : Style.space(8)
                    anchors.leftMargin: root.compactMode ? Style.space(8) : Style.space(10)
                    anchors.rightMargin: root.compactMode ? Style.space(8) : Style.space(10)
                    spacing: Style.space(3)

                    Row {
                      width: parent.width
                      Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("gpu"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.baseline: gpuValTxt.baseline }
                      Item { width: Math.max(0, parent.width - x - gpuValTxt.implicitWidth); height: 1 }
                      Text { id: gpuValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.gpuAvailable ? (Commons.I18n.formatNumber(root.gpuPercent, 0) + "%") : strings.t("unavailable"); color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle + 1; font.bold: true }
                    }

                    Sparkline {
                      width: parent.width
                      height: Style.space(26)
                      values: root.gpuHistory
                      strokeColor: root.levelColor(root.gpuPercent)
                      maxValue: 100
                    }

                    Text {
                      width: parent.width
                      elide: Text.ElideRight
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: (root.gpuAvailable && root.gpuMaxMhz > 0 ? (Commons.I18n.formatNumber(root.gpuCurMhz, 0) + " / " + Commons.I18n.formatNumber(root.gpuMaxMhz, 0) + " MHz") : strings.t("unavailable")) + (root.gpuTempC > 0 ? (" · " + root.formatTemp(root.gpuTempC, true)) : "")
                      color: root.cMute
                      font.family: Style.font.family
                      font.pixelSize: root.pCaption
                    }
                  }
                }

                // Disk / Block
                Rectangle {
                  width: parent.width - Math.floor((parent.width - 1) / 2) - 1
                  height: Math.max(gpuBlkCol.implicitHeight, dskBlkCol.implicitHeight) + (root.compactMode ? Style.space(10) : Style.space(16))
                  color: root.cPanel

                  Column {
                    id: dskBlkCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.topMargin: root.compactMode ? Style.space(5) : Style.space(8)
                    anchors.bottomMargin: root.compactMode ? Style.space(5) : Style.space(8)
                    anchors.leftMargin: root.compactMode ? Style.space(8) : Style.space(10)
                    anchors.rightMargin: root.compactMode ? Style.space(8) : Style.space(10)
                    spacing: Style.space(3)

                    Row {
                      width: parent.width
                      Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("disk"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.baseline: dskValTxt.baseline }
                      Item { width: Math.max(0, parent.width - x - dskValTxt.implicitWidth); height: 1 }
                      Text { id: dskValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: Commons.I18n.formatNumber(root.diskPercent, 0) + "%"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle + 1; font.bold: true }
                    }

                    Item {
                      width: parent.width
                      height: Style.space(26)

                      Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: Style.space(6)
                        color: root.cLine

                        Rectangle {
                          width: parent.width * Math.max(0, Math.min(1, root.diskPercent / 100.0))
                          height: parent.height
                          color: root.levelColor(root.diskPercent)
                        }
                      }
                    }

                    Text {
                      width: parent.width
                      elide: Text.ElideRight
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: Commons.I18n.formatNumber(root.diskUsedGb, 0) + " " + strings.t("of") + " " + Commons.I18n.formatNumber(root.diskTotalGb, 0) + " GB · " + Commons.I18n.formatNumber(root.diskFreeGb, 0) + " " + strings.t("free")
                      color: root.cMute
                      font.family: Style.font.family
                      font.pixelSize: root.pCaption
                    }
                  }
                }
              }
            }
          }

          // Temperatures & Fan Strip
          Column {
            visible: root.showTemps
            width: parent.width
            spacing: Style.space(6)

            Rectangle { width: parent.width; height: 1; color: root.cLine }

            Row {
              width: parent.width

              Row {
                width: parent.width / 4
                spacing: Style.space(5)
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.formatTemp(root.cpuTempC, false); color: root.tempColor(root.cpuTempC); font.family: Style.font.family; font.pixelSize: root.pBody; font.bold: true }
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("cpu"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
              }

              Row {
                width: parent.width / 4
                spacing: Style.space(5)
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.gpuTempC > 0 ? root.formatTemp(root.gpuTempC, false) : strings.t("unavailable"); color: root.gpuTempC > 0 ? root.tempColor(root.gpuTempC) : root.cMute; font.family: Style.font.family; font.pixelSize: root.pBody; font.bold: true }
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("gpu"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
              }

              Row {
                width: parent.width / 4
                spacing: Style.space(5)
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.nvmeTempC > 0 ? root.formatTemp(root.nvmeTempC, false) : strings.t("unavailable"); color: root.nvmeTempC > 0 ? root.tempColor(root.nvmeTempC) : root.cMute; font.family: Style.font.family; font.pixelSize: root.pBody; font.bold: true }
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("nvme"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
              }

              Row {
                width: parent.width / 4
                spacing: Style.space(5)
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.fanRpm > 0 ? Commons.I18n.formatNumber(root.fanRpm, 0) : strings.t("unavailable"); color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pBody; font.bold: true }
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("fanRpm"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
              }
            }
          }

          // Network Section
          Column {
            visible: root.showNet
            width: parent.width
            spacing: Style.space(6)

            Rectangle { width: parent.width; height: 1; color: root.cLine }

            Row {
              width: parent.width
              Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("network") + " · " + root.netIface + (root.localIp !== "-" ? (" · " + root.localIp) : ""); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; elide: Text.ElideRight; width: parent.width - netTotals.implicitWidth - Style.space(8) }
              Text { id: netTotals; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "↓ " + root.formatBytes(root.totalRxBytes) + " ↑ " + root.formatBytes(root.totalTxBytes); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
            }

            Row {
              width: parent.width
              spacing: Style.space(16)

              Column {
                width: (parent.width - Style.space(16)) / 2
                spacing: Style.space(3)

                Row {
                  width: parent.width
                  Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "↓ " + strings.t("down"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; anchors.baseline: dnValTxt.baseline }
                  Item { width: Math.max(0, parent.width - x - dnValTxt.implicitWidth); height: 1 }
                  Text { id: dnValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.formatFullRate(root.rxBytesPerSec); color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle; font.bold: true }
                }

                Sparkline {
                  width: parent.width
                  height: Style.space(18)
                  values: root.dnHistory
                  strokeColor: root.cOk
                  maxValue: root.maxHist(root.dnHistory, 1024)
                }
              }

              Column {
                width: (parent.width - Style.space(16)) / 2
                spacing: Style.space(3)

                Row {
                  width: parent.width
                  Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "↑ " + strings.t("up"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; anchors.baseline: upValTxt.baseline }
                  Item { width: Math.max(0, parent.width - x - upValTxt.implicitWidth); height: 1 }
                  Text { id: upValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.formatFullRate(root.txBytesPerSec); color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle; font.bold: true }
                }

                Sparkline {
                  width: parent.width
                  height: Style.space(18)
                  values: root.upHistory
                  strokeColor: root.cBad
                  maxValue: root.maxHist(root.upHistory, 512)
                }
              }
            }
          }

          // Processes Section
          Column {
            visible: root.showProcs
            width: parent.width
            spacing: Style.space(5)

            Rectangle { width: parent.width; height: 1; color: root.cLine }

            Row {
              width: parent.width
              Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("processes"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; anchors.verticalCenter: parent.verticalCenter }
              Item { width: Math.max(0, parent.width - x - procTabs.implicitWidth); height: 1 }
              Row {
                id: procTabs
                spacing: Style.space(4)
                FlatBtn { label: strings.t("cpu"); active: root.procTab === "cpu"; onClicked: root.procTab = "cpu" }
                FlatBtn { label: strings.t("mem"); active: root.procTab === "ram"; onClicked: root.procTab = "ram" }
              }
            }

            Column {
              width: parent.width

              Repeater {
                model: (root.procTab === "cpu" ? root.topCpuList : root.topMemList).slice(0, root.procCount)
                delegate: Column {
                  width: parent.width

                  Rectangle {
                    visible: index > 0
                    width: parent.width
                    height: 1
                    color: root.cLine
                  }

                  Row {
                    width: parent.width
                    height: Style.space(26)
                    spacing: Style.space(8)
                    readonly property bool isArmed: root.armedPid === modelData.pid
                    readonly property int btnWidth: isArmed ? Style.space(48) : Style.space(22)

                    Row {
                      width: parent.width - Style.space(70) - Style.space(44) - parent.btnWidth - Style.space(24)
                      spacing: Style.space(6)
                      clip: true
                      anchors.verticalCenter: parent.verticalCenter

                      Text {
                        width: Math.min(implicitWidth, parent.width - Style.space(46))
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: modelData.name
                        color: root.cInk
                        font.family: Style.font.family
                        font.pixelSize: root.pBodySmall
                        elide: Text.ElideRight
                      }

                      Text {
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: modelData.pid
                        color: root.cMute
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption
                        anchors.baseline: parent.children[0].baseline
                      }
                    }

                    Rectangle {
                      width: Style.space(70)
                      height: Style.space(6)
                      color: root.cLine
                      anchors.verticalCenter: parent.verticalCenter

                      Rectangle {
                        property real pct: root.procTab === "cpu" ? modelData.cpu : modelData.mem
                        width: Math.max(1, parent.width * Math.min(1, pct * (root.procTab === "cpu" ? 0.012 : 0.05)))
                        height: parent.height
                        color: root.cAccent
                      }
                    }

                    Text {
                      width: Style.space(44)
                      horizontalAlignment: Text.AlignRight
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: Commons.I18n.formatNumber(root.procTab === "cpu" ? modelData.cpu : modelData.mem, 1) + "%"
                      color: root.cInk
                      font.family: Style.font.family
                      font.pixelSize: root.pBodySmall
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Row {
                      spacing: Style.space(4)
                      anchors.verticalCenter: parent.verticalCenter
                      readonly property bool isArmed: root.armedPid === modelData.pid

                      Rectangle {
                        visible: parent.isArmed
                        width: Style.space(22)
                        height: Style.space(22)
                        radius: 2
                        color: forceKillArea.containsMouse ? root.cBad : Util.alpha(root.cBad, 0.2)
                        border.width: 1
                        border.color: root.cBad

                        Text {
                          anchors.centerIn: parent
                          textFormat: Text.PlainText; renderType: Text.NativeRendering
                          text: "-9"
                          color: forceKillArea.containsMouse ? "#ffffff" : root.cBad
                          font.family: Style.font.family
                          font.pixelSize: root.pCaption
                        }

                        MouseArea {
                          id: forceKillArea
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.armOrKill(modelData.pid, modelData.name, true)
                        }
                      }

                      Rectangle {
                        width: Style.space(22)
                        height: Style.space(22)
                        radius: 2
                        color: parent.isArmed ? root.cBad : "transparent"
                        border.width: 1
                        border.color: parent.isArmed ? root.cBad : (killArea.containsMouse ? root.cBad : root.cLine)

                        Text {
                          anchors.centerIn: parent
                          textFormat: Text.PlainText; renderType: Text.NativeRendering
                          text: parent.parent.isArmed ? "✓" : "×"
                          color: parent.parent.isArmed ? "#ffffff" : (killArea.containsMouse ? root.cBad : root.cMute)
                          font.family: Style.font.family
                          font.pixelSize: root.pBodySmall
                        }

                        MouseArea {
                          id: killArea
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: function(mouse) {
                            root.armOrKill(modelData.pid, modelData.name, (mouse.modifiers & Qt.ShiftModifier) !== 0)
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

        // Footer keybinding hints
        Rectangle { width: parent.width; height: 1; color: root.cLine }

        Row {
          width: parent.width
          spacing: Style.space(12)

          Row {
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "Tab"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pCaption }
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("hintTab"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
          }

          Row {
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "T"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pCaption }
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("hintTasks"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
          }

          Row {
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "Esc"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pCaption }
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("hintEsc"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
          }
        }
      }
    }
  }
}
