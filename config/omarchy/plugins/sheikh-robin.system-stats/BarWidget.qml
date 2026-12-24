import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "sheikh-robin.system-stats"

  readonly property string barFont: bar ? bar.fontFamily : Style.font.family
  readonly property color barForeground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property bool tooltipHovered: visible && !vertical && mouseArea.containsMouse

  // Palette derived live from Omarchy's active system theme (Commons.Color)
  function luminance(col) {
    return 0.299 * col.r + 0.587 * col.g + 0.114 * col.b
  }

  function themeTint(hueNorm, satScale) {
    var rawSat = root.cThemeAccent.hslSaturation
    var baseSat = (rawSat >= 0 && !isNaN(rawSat)) ? rawSat : 0
    // Keep monochrome themes tastefully muted; keep vivid themes balanced
    var sat = baseSat < 0.08 ? 0.18 : Math.max(0.28, Math.min(0.68, baseSat * satScale))
    var light = root.isDarkSurface ? 0.66 : 0.36
    return Qt.hsla(hueNorm, sat, light, 1.0)
  }

  function contrastOn(bg) {
    var bright = root.luminance(bg) > 0.58
    return bright
      ? (root.isDarkSurface ? root.cPanel : root.cInk)
      : (root.isDarkSurface ? root.cInk : root.cPanel)
  }

  readonly property color cPanel: Commons.Color.popups.background
  readonly property color cInk: Commons.Color.popups.text
  readonly property color cMute: Util.alpha(Commons.Color.popups.text, 0.56)
  readonly property color cLine: Util.alpha(Commons.Color.popups.text, 0.16)
  readonly property bool isDarkSurface: root.luminance(root.cPanel) < 0.5
  readonly property color cThemeAccent: Commons.Color.accent
  readonly property color cCool: root.themeTint(210 / 360.0, 0.95)
  readonly property color cWarn: root.themeTint(42 / 360.0, 1.0)
  readonly property color cBad: Commons.Color.urgent
  readonly property color cOk: root.themeTint(108 / 360.0, 0.85)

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
  property string customAccent: ""
  readonly property color cAccent: root.customAccent !== "" ? root.customAccent : root.cThemeAccent

  property int warnPct: 65
  property int critPct: 85
  property int tempWarnC: 72
  property int tempCritC: 85

  readonly property bool anyBarItemVisible: showCpu || showTemp || showMem || showGpu || showDn || showUp
  readonly property var accentSwatches: ["theme", "#e08a4a", "#6f9bd6", "#7fb069", "#b48ead", "#e5626f"]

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
    var acc = String(setting("accentColor", "")).trim()
    if (acc === "" || acc === "theme" || !/^#[0-9a-fA-F]{6}$/.test(acc)) {
      customAccent = ""
    } else {
      customAccent = acc
    }

    warnPct = Math.max(40, Math.min(94, Number(setting("warnPct", 65)) || 65))
    critPct = Math.max(50, Math.min(99, Number(setting("critPct", 85)) || 85))
    if (warnPct >= critPct) warnPct = Math.max(40, critPct - 1)
    tempWarnC = Math.max(50, Math.min(90, Number(setting("tempWarnC", 72)) || 72))
    tempCritC = Math.max(60, Math.min(100, Number(setting("tempCritC", 85)) || 85))
    if (tempWarnC >= tempCritC) tempWarnC = Math.max(50, tempCritC - 1)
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
  property bool advancedSettingsOpen: false
  property bool taskManagerOpen: false
  property bool paused: false
  property string procTab: "cpu"
  property string armedPid: ""
  property string taskTab: "apps"
  property string procFilterKind: "all"
  property bool filterMenuOpen: false
  property string expandedAppKey: ""
  property int selectedTaskIdx: -1
  property string taskFilter: ""
  property string hostName: ""
  property string taskSort: "cpu"
  property bool taskSortAsc: false
  property int _iconEpoch: 0
  property var _cacheBox: ({ index: null, meta: null, icons: {}, appMeta: {} })
  property string killStatusMsg: ""
  property bool killStatusError: false
  property string _pendingKillPid: ""
  property string _pendingKillSignal: "TERM"
  property string _pendingKillName: ""
  property int _pendingKillCount: 0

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
  property var appWindowsMap: ({})
  property var groupedAppsList: []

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
    else if (key === "accentColor") {
      var v = String(value || "").trim()
      customAccent = (v === "" || v === "theme" || !/^#[0-9a-fA-F]{6}$/.test(v)) ? "" : v
    }
    else if (key === "warnPct") {
      value = Math.max(40, Math.min(root.critPct - 1, Number(value) || 65))
      warnPct = value
    } else if (key === "critPct") {
      value = Math.max(root.warnPct + 1, Math.min(99, Number(value) || 85))
      critPct = value
    } else if (key === "tempWarnC") {
      value = Math.max(50, Math.min(root.tempCritC - 1, Number(value) || 72))
      tempWarnC = value
    } else if (key === "tempCritC") {
      value = Math.max(root.tempWarnC + 1, Math.min(100, Number(value) || 85))
      tempCritC = value
    }

    if (root.bar) {
      var arg = isJson ? (Util.shellQuote(JSON.stringify(value)) + " --json") : Util.shellQuote(String(value))
      root.bar.run("omarchy bar set sheikh-robin.system-stats " + Util.shellQuote(key) + " " + arg)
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
    setPref("accentColor", "theme", false)
    setPref("critPct", 85, true)
    setPref("warnPct", 65, true)
    setPref("tempCritC", 85, true)
    setPref("tempWarnC", 72, true)
  }

  function setProcTab(tab) {
    var next = tab === "ram" ? "ram" : "cpu"
    root.setPref("defaultTab", next, false)
  }

  function cycleRefresh() {
    var opts = [500, 1000, 2000, 5000]
    var idx = opts.indexOf(root.pollMs)
    var next = opts[(idx + 1) % opts.length]
    root.setPref("pollMs", next, true)
  }

  function cycleProcCount() {
    var opts = [3, 5, 8]
    var idx = opts.indexOf(root.procCount)
    var next = opts[(idx + 1) % opts.length]
    root.setPref("procCount", next, true)
  }

  function toggleTaskSort(key) {
    if (root.taskSort === key) {
      root.taskSortAsc = !root.taskSortAsc
    } else {
      root.taskSort = key
      root.taskSortAsc = (key === "name" || key === "pid")
    }
  }

  function setTaskTab(tab) {
    var next = tab === "procs" ? "procs" : "apps"
    if (root.taskTab !== next) {
      root.taskTab = next
      root.armedPid = ""
      root.expandedAppKey = ""
      root.filterMenuOpen = false
      root.selectedTaskIdx = -1
      armTimer.stop()
      taskListView.contentY = 0
    }
  }

  function focusAppWindow(addr) {
    var clean = String(addr || "").trim()
    if (!/^0x[0-9a-fA-F]+$/.test(clean)) return
    root.expandedAppKey = ""
    root.popupOpen = false
    var cmd = "hyprctl dispatch " + Util.shellQuote("hl.dsp.focus({ window = \"address:" + clean + "\" })")
      + " >/dev/null 2>&1 || hyprctl dispatch focuswindow " + Util.shellQuote("address:" + clean) + " >/dev/null 2>&1"
    if (root.bar) {
      root.bar.run(cmd)
    } else {
      Quickshell.execDetached(["sh", "-c", cmd])
    }
  }

  function countProcMatches(query) {
    var q = String(query || "").trim().toLowerCase()
    if (!q) return 0
    var list = root.allProcsList || []
    var c = 0
    for (var i = 0; i < list.length; i++) {
      var p = list[i]
      if (String(p.name || "").toLowerCase().indexOf(q) !== -1 || String(p.pid || "").indexOf(q) !== -1) c++
    }
    return c
  }

  function isWrapperBin(name) {
    var lower = String(name || "").toLowerCase().trim()
    return /^(omarchy-|sh$|bash$|zsh$|fish$|dash$|ash$|env$|python$|python3(\.\d+)?$|node$|nodejs$|java$|javaw$|flatpak$|snap$|xdg-open$|gtk-launch$|gio$|uwsm$|dbus-run-session$|systemd-run$|setsid$|nohup$|nice$|timeout$|foot$|footclient$|kitty$|alacritty$|ghostty$|wezterm$|electron$|wine$|proton$)/.test(lower)
  }

  function buildDesktopMetaIndex() {
    var meta = {}
    var model = DesktopEntries.applications
    var vals = model && model.values ? model.values : []
    for (var i = 0; i < vals.length; i++) {
      var e = vals[i]
      if (!e) continue
      var info = {
        id: String(e.id || "").replace(/\.desktop$/, ""),
        name: String(e.name || e.id || "").replace(/\.desktop$/, ""),
        icon: String(e.icon || ""),
        noDisplay: e.noDisplay === true,
        runInTerminal: e.runInTerminal === true,
        ambiguous: false
      }
      function put(k, allowCollisionMark) {
        if (!k) return
        var existing = meta[k]
        if (!existing) {
          meta[k] = info
          return
        }
        if (existing.ambiguous) return
        // Prefer visible GUI entries over hidden handlers
        if (existing.noDisplay && !info.noDisplay) {
          meta[k] = info
          return
        }
        if (!existing.noDisplay && info.noDisplay) return
        // If two distinct visible desktop entries share a key (e.g. foot / libreoffice / webapps),
        // mark it ambiguous so we never misidentify one app (or shell launcher) as another.
        if (allowCollisionMark && existing.id.toLowerCase() !== info.id.toLowerCase()) {
          meta[k] = { ambiguous: true, icon: "" }
          return
        }
        if (!existing.icon && info.icon) meta[k] = info
      }
      var idLow = info.id.toLowerCase()
      if (idLow) {
        put(idLow, false)
        var lastSeg = idLow.split(".").pop()
        if (lastSeg && !root.isWrapperBin(lastSeg)) put(lastSeg, true)
      }
      var nameLow = info.name.toLowerCase()
      if (nameLow && !root.isWrapperBin(nameLow)) put(nameLow, true)
      var wmLow = String(e.startupClass || "").toLowerCase()
      if (wmLow) put(wmLow, true)
      var cmd = e.command
      if (cmd && cmd.length > 0) {
        var bin = String(cmd[0] || "").split("/").pop().toLowerCase()
        // Never index shared launcher/wrapper binaries or 15-char truncated prefixes
        if (bin && !root.isWrapperBin(bin)) {
          put(bin, true)
          var binClean = bin.replace(/-(bin|esr|wrapped)$/, "")
          if (binClean && binClean !== bin && !root.isWrapperBin(binClean)) put(binClean, true)
        }
      }
    }
    return meta
  }

  function buildDesktopIconIndex() {
    var box = root._cacheBox
    if (!box.meta) box.meta = root.buildDesktopMetaIndex()
    var meta = box.meta
    var map = {}
    for (var k in meta) {
      if (meta[k] && !meta[k].ambiguous && meta[k].icon) map[k] = meta[k].icon
    }
    return map
  }

  readonly property var _procAliases: ({
    "chrome": "google-chrome",
    "google-chrome-s": "google-chrome",
    "chrome_crashpad": "google-chrome",
    "chrome-sandbox": "google-chrome",
    "chromium-browse": "chromium",
    "isolated web co": "firefox",
    "web content": "firefox",
    "webextensions": "firefox",
    "privileged cont": "firefox",
    "rdd process": "firefox",
    "socket process": "firefox",
    "code-oss": "visual-studio-code",
    "code": "visual-studio-code",
    "msedge": "microsoft-edge",
    "gnome-terminal-": "org.gnome.Terminal",
    "nautilus": "org.gnome.Nautilus",
    "soffice.bin": "libreoffice-startcenter"
  })

  function isHelperProc(name) {
    var lower = String(name || "").toLowerCase()
    return /^(isolated web co|web content|webextensions|privileged cont|rdd process|socket process|chrome_crashpad|chrome-sandbox|crashpad_handle|zygote|gpu-process|renderer|utility)$/.test(lower)
  }

  function isSystemProc(name) {
    var lower = String(name || "").toLowerCase()
    return /^(kworker|ksoftirqd|kswapd|migration|rcu_|irq\/|cpuhp|idle_inject|khugepaged|watchdog|jbd2|nvme|systemd|dbus|udev|polkit|wpa_|networkmanager|iwd|bluetoothd|pipewire|wireplumber|pulseaudio|hyprland|hyprpaper|quickshell|xwayland|omarchy-|uwsm|waybar|awww|swww|swaybg|rofi|wofi|seatd|logind|agetty|sshd|crond|sddm|gdm|xdg-|dconf|gvfs|at-spi|gnome-keyring|fcitx|ibus|mako|dunst|wl-paste|wl-copy)/.test(lower)
  }

  function resolveAppMeta(rawName, allowHeuristic) {
    var raw = String(rawName || "").trim()
    if (!raw) return null
    var cacheKey = (allowHeuristic ? "H:" : "S:") + raw
    var box = root._cacheBox
    if (Object.prototype.hasOwnProperty.call(box.appMeta, cacheKey)) return box.appMeta[cacheKey]

    var lower = raw.toLowerCase()
    if (root.isSystemProc(lower) || (!allowHeuristic && root.isWrapperBin(lower))) {
      box.appMeta[cacheKey] = null
      return null
    }
    if (!box.meta) box.meta = root.buildDesktopMetaIndex()
    var meta = box.meta
    var base = lower.replace(/-(bin|esr|wrapped|sandbox)$/, "").replace(/[_ ]?(crashpad|helper|gpu|renderer).*$/, "")
    var firstTok = base.split(/\s+/)[0] || ""

    var candidates = [raw, lower]
    if (root._procAliases[lower]) candidates.push(root._procAliases[lower])
    if (base && base !== lower && !root.isWrapperBin(base)) candidates.push(base)
    if (allowHeuristic && firstTok && firstTok !== base && firstTok !== lower && !root.isWrapperBin(firstTok)) candidates.push(firstTok)

    var hit = null
    for (var i = 0; i < candidates.length && !hit; i++) {
      var c = candidates[i]
      if (!c) continue
      var m = meta[c.toLowerCase()]
      if (m && m.ambiguous) continue
      if (m && !m.noDisplay) { hit = m; break }
      var de = DesktopEntries.byId(c)
      if (!de && allowHeuristic && typeof DesktopEntries.heuristicLookup === "function") de = DesktopEntries.heuristicLookup(c)
      if (de && de.noDisplay !== true) {
        hit = {
          id: String(de.id || "").replace(/\.desktop$/, ""),
          name: String(de.name || de.id || raw).replace(/\.desktop$/, ""),
          icon: String(de.icon || ""),
          noDisplay: false,
          runInTerminal: de.runInTerminal === true,
          ambiguous: false
        }
        break
      }
    }

    box.appMeta[cacheKey] = hit
    return hit
  }

  function classifyAppEntries(allProcs, winMap) {
    var list = allProcs || []
    var wins = winMap || {}
    var byPid = {}
    for (var i = 0; i < list.length; i++) {
      byPid[list[i].pid] = list[i]
    }

    function canonicalFamily(name) {
      var low = String(name || "").toLowerCase().trim()
      if (root._procAliases[low]) return root._procAliases[low].toLowerCase()
      return low.replace(/-(bin|esr|wrapped|sandbox)$/, "").replace(/[_ ]?(crashpad|helper|gpu|renderer).*$/, "")
    }

    function findAppForProc(p) {
      var directWin = wins[p.pid]
      if (directWin) {
        var wmMeta = root.resolveAppMeta(directWin.appClass, true) || root.resolveAppMeta(p.name, false)
        var wmKey = (wmMeta && wmMeta.id) ? wmMeta.id.toLowerCase() : (directWin.appClass || p.name).toLowerCase()
        return {
          key: wmKey,
          name: (wmMeta && wmMeta.name) ? wmMeta.name : (directWin.appClass || p.name),
          iconName: (wmMeta && wmMeta.icon) ? wmMeta.icon : (directWin.appClass || p.name),
          isWin: true,
          winAddress: directWin.address || "",
          isHelper: false
        }
      }

      var helper = root.isHelperProc(p.name)
      var pFam = canonicalFamily(p.name)

      // Walk up ancestors (max 6 hops) to attach same-family child/helper processes
      // without swallowing unrelated CLI commands launched inside a terminal
      var curPpid = String(p.ppid || "0")
      var seen = {}
      seen[p.pid] = true
      for (var hop = 0; hop < 6 && curPpid && curPpid !== "0" && curPpid !== "1" && !seen[curPpid]; hop++) {
        seen[curPpid] = true
        var anc = byPid[curPpid]
        if (!anc) break
        var ancWin = wins[anc.pid]
        var ancFam = canonicalFamily(anc.name)
        var sameFam = (pFam && ancFam && pFam === ancFam)
        if (ancWin && (helper || sameFam)) {
          var aMeta = root.resolveAppMeta(ancWin.appClass, true) || root.resolveAppMeta(anc.name, false)
          var aKey = (aMeta && aMeta.id) ? aMeta.id.toLowerCase() : (ancWin.appClass || anc.name).toLowerCase()
          return {
            key: aKey,
            name: (aMeta && aMeta.name) ? aMeta.name : (ancWin.appClass || anc.name),
            iconName: (aMeta && aMeta.icon) ? aMeta.icon : (ancWin.appClass || anc.name),
            isWin: false,
            isHelper: helper
          }
        }
        curPpid = String(anc.ppid || "0")
      }

      // Fallback: strict unambiguous match for non-terminal GUI apps (never shell/launcher wrappers)
      if (root.isSystemProc(p.name) || root.isWrapperBin(p.name)) return null
      var meta = root.resolveAppMeta(p.name, false)
      if (meta && !meta.ambiguous && !meta.noDisplay && !meta.runInTerminal) {
        return {
          key: meta.id ? meta.id.toLowerCase() : meta.name.toLowerCase(),
          name: meta.name || p.name,
          iconName: meta.icon || p.name,
          isWin: false,
          isHelper: helper
        }
      }

      return null
    }

    var groups = {}
    for (var j = 0; j < list.length; j++) {
      var proc = list[j]
      var info = findAppForProc(proc)
      if (!info) continue
      var g = groups[info.key]
      if (!g) {
        g = {
          key: info.key,
          name: info.name,
          iconName: info.iconName,
          pid: proc.pid,
          cpu: 0,
          mem: 0,
          count: 0,
          winCount: 0,
          winAddress: "",
          pids: [],
          children: [],
          hasWinPid: false,
          mainIsHelper: info.isHelper,
          mainCpu: -1,
          isApp: true
        }
        groups[info.key] = g
      }
      g.cpu += proc.cpu
      g.mem += proc.mem
      g.count += 1
      g.pids.push(proc.pid)
      g.children.push(proc)
      if (info.isWin) {
        g.winCount += 1
        if (info.winAddress && (!g.winAddress || proc.cpu > g.mainCpu)) {
          g.winAddress = info.winAddress
        }
        if (!g.hasWinPid || proc.cpu > g.mainCpu) {
          g.pid = proc.pid
          g.hasWinPid = true
          g.mainIsHelper = false
          g.mainCpu = proc.cpu
        }
      } else if (!g.hasWinPid) {
        if ((g.mainIsHelper && !info.isHelper) ||
            (g.mainIsHelper === info.isHelper && (Number(proc.pid) < Number(g.pid)))) {
          g.pid = proc.pid
          g.mainIsHelper = info.isHelper
        }
      }
    }

    var out = []
    for (var gk in groups) {
      var gr = groups[gk]
      gr.cpu = Math.round(gr.cpu * 10) / 10
      gr.mem = Math.round(gr.mem * 10) / 10
      gr.children.sort(function(a, b) {
        return (b.cpu - a.cpu) || (b.mem - a.mem)
      })
      out.push(gr)
    }
    out.sort(function(a, b) {
      return (b.cpu - a.cpu) || (b.mem - a.mem)
    })
    return out
  }

  function resolveAppIcon(procName, epoch) {
    void epoch
    var raw = String(procName || "").trim()
    if (!raw) return ""
    var box = root._cacheBox
    if (Object.prototype.hasOwnProperty.call(box.icons, raw)) return box.icons[raw]

    var lower = raw.toLowerCase()
    var base = lower.replace(/-(bin|esr|wrapped|sandbox)$/, "").replace(/[_ ]?(crashpad|helper|gpu|renderer).*$/, "")
    var firstTok = base.split(/\s+/)[0] || ""

    var found = ""
    // Skip lookup for kernel threads, system daemons, and shell/launcher wrappers
    if (root.isSystemProc(lower)) {
      box.icons[raw] = ""
      return ""
    }

    // 1. Common Linux comm aliases
    var aliases = {
      "chrome": "google-chrome",
      "google-chrome-s": "google-chrome",
      "chrome_crashpad": "google-chrome",
      "chrome-sandbox": "google-chrome",
      "chromium-browse": "chromium",
      "isolated web co": "firefox",
      "web content": "firefox",
      "webextensions": "firefox",
      "privileged cont": "firefox",
      "rdd process": "firefox",
      "socket process": "firefox",
      "code-oss": "visual-studio-code",
      "code": "visual-studio-code",
      "electron": "electron",
      "msedge": "microsoft-edge",
      "gnome-terminal-": "org.gnome.Terminal",
      "nautilus": "org.gnome.Nautilus",
      "soffice.bin": "libreoffice-startcenter",
      "python3": "python",
      "python3.11": "python",
      "python3.12": "python",
      "python3.13": "python",
      "node": "nodejs",
      "mpv": "mpv",
      "vlc": "vlc",
      "obs": "com.obsproject.Studio"
    }

    var candidates = [raw, lower]
    if (aliases[lower]) candidates.push(aliases[lower])
    if (base && base !== lower) candidates.push(base)
    if (firstTok && firstTok !== base && firstTok !== lower) candidates.push(firstTok)

    if (!box.index) box.index = root.buildDesktopIconIndex()
    var idx = box.index

    for (var i = 0; i < candidates.length && !found; i++) {
      var c = candidates[i]
      if (!c) continue
      var de = DesktopEntries.byId(c)
      if (!de && typeof DesktopEntries.heuristicLookup === "function") de = DesktopEntries.heuristicLookup(c)
      if (de && de.icon) {
        var p1 = Quickshell.iconPath(de.icon, true)
        if (p1) { found = p1; break }
      }
      var mapped = idx[c.toLowerCase()]
      if (mapped) {
        var p2 = Quickshell.iconPath(mapped, true)
        if (p2) { found = p2; break }
      }
      var p3 = Quickshell.iconPath(c, true)
      if (p3) { found = p3; break }
    }

    box.icons[raw] = found
    return found
  }

  function fallbackIconGlyph(procName) {
    var lower = String(procName || "").toLowerCase()
    if (/^(bash|zsh|fish|sh|dash|ash|tmux|screen|kitty|alacritty|foot|ghostty|wezterm|nvim|vim|btop|htop|top|ssh|sudo|git|cargo|node|python|ruby|go|make|rg|fzf)/.test(lower))
      return "\u{F018D}" // terminal
    if (/^(kworker|ksoftirqd|kswapd|migration|rcu_|irq\/|cpuhp|systemd|dbus|udev|polkit|wpa_|networkmanager|iwd|bluetoothd|pipewire|wireplumber|pulseaudio|hyprland|hyprpaper|quickshell|xwayland|omarchy-|uwsm|waybar|awww|swww|swaybg|seatd|logind)/.test(lower))
      return "\u{F0493}" // cog
    return "\u{F01BC}" // cube / generic process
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
    root._pendingKillCount = 0
    killProc.command = ["kill", force ? "-9" : "-TERM", clean]
    killProc.running = true
  }

  function executeKillGroup(pids, name, force) {
    var cleanList = []
    var arr = pids || []
    for (var i = 0; i < arr.length; i++) {
      var p = String(arr[i] || "").trim()
      if (/^\d+$/.test(p) && p !== "1") cleanList.push(p)
    }
    if (cleanList.length === 0) {
      showKillStatus(strings.t("killRefusedPid1"), true)
      return
    }
    if (killProc.running) return
    root._pendingKillPid = cleanList[0]
    root._pendingKillName = String(name || "")
    root._pendingKillSignal = force ? "KILL" : "TERM"
    root._pendingKillCount = cleanList.length
    killProc.command = ["kill", force ? "-9" : "-TERM"].concat(cleanList)
    killProc.running = true
  }

  function armOrKill(pid, name, force, groupPids) {
    var clean = String(pid || "").trim()
    if (!/^\d+$/.test(clean)) return
    if (force) {
      armedPid = ""
      armTimer.stop()
      if (groupPids && groupPids.length > 1) {
        executeKillGroup(groupPids, name, true)
      } else {
        executeKill(clean, name, true)
      }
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

  function procKindCounts() {
    var list = root.allProcsList || []
    var userCnt = 0
    var sysCnt = 0
    for (var i = 0; i < list.length; i++) {
      if (root.isSystemProc(list[i].name)) sysCnt++
      else userCnt++
    }
    return { all: list.length, user: userCnt, system: sysCnt }
  }

  function filteredTasks() {
    var source = root.taskTab === "apps" ? (root.groupedAppsList || []) : (root.allProcsList || [])
    var list = source.slice()
    if (root.taskTab === "procs" && root.procFilterKind !== "all") {
      var wantSys = root.procFilterKind === "system"
      list = list.filter(function(p) {
        return root.isSystemProc(p.name) === wantSys
      })
    }
    var q = String(root.taskFilter || "").trim().toLowerCase()
    if (q.length > 0) {
      list = list.filter(function(p) {
        if (String(p.name || "").toLowerCase().indexOf(q) !== -1) return true
        if (String(p.pid || "").indexOf(q) !== -1) return true
        if (p.pids && p.pids.length > 0) {
          for (var i = 0; i < p.pids.length; i++) {
            if (String(p.pids[i]).indexOf(q) !== -1) return true
          }
        }
        return false
      })
    }
    var sortKey = root.taskSort
    var dir = root.taskSortAsc ? 1 : -1
    list.sort(function(a, b) {
      if (sortKey === "mem") return dir * ((a.mem - b.mem) || (a.cpu - b.cpu))
      if (sortKey === "pid") return dir * ((Number(a.pid) || 0) - (Number(b.pid) || 0))
      if (sortKey === "name") return dir * String(a.name || "").toLowerCase().localeCompare(String(b.name || "").toLowerCase())
      return dir * ((a.cpu - b.cpu) || (a.mem - b.mem))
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
      } else if (tag === "HOST" && parts.length >= 2) {
        root.hostName = sanitizePlain(line.slice(5).trim())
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
    var nextWins = {}
    var lines = String(output || "").split("\n")

    for (var i = 0; i < lines.length; i++) {
      var raw = lines[i]
      if (!raw || !raw.trim()) continue
      var parts = raw.split("\t")
      if (parts.length < 4) continue
      var tag = parts[0].trim()

      if (tag === "APPWIN") {
        var wpid = sanitizePlain(parts[1].trim())
        var waddr = String(parts[4] || "").trim()
        if (!/^0x[0-9a-fA-F]+$/.test(waddr)) waddr = ""
        if (wpid && wpid !== "0") {
          nextWins[wpid] = {
            appClass: sanitizePlain((parts[2] || "").trim()),
            title: sanitizePlain((parts[3] || "").trim()),
            address: waddr
          }
        }
        continue
      }

      if (tag === "ALLPROC" && parts.length >= 6) {
        var aEntry = {
          pid: sanitizePlain(parts[1].trim()),
          ppid: sanitizePlain(parts[2].trim()) || "0",
          cpu: Number(parts[3]) || 0,
          mem: Number(parts[4]) || 0,
          name: sanitizePlain(parts[5].trim())
        }
        if (aEntry.pid) nextAll.push(aEntry)
        continue
      }

      if (parts.length < 5) continue
      var entry = {
        pid: sanitizePlain(parts[1].trim()),
        ppid: "0",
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
      root.appWindowsMap = nextWins
      root.allProcsList = nextAll
      root.groupedAppsList = root.classifyAppEntries(nextAll, nextWins)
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
    if (!force && (root.armedPid !== "" || taskListView.moving || taskListView.flicking)) return
    if (procProbeProcess.running) return
    if (root.taskManagerOpen) {
      procProbeProcess.command = [
        "sh", "-c",
        "ps -eo pid=,ppid=,%cpu=,%mem=,comm= --sort=-%cpu | awk '{pid=$1; ppid=$2; cpu=$3; mem=$4; sub(/^[[:space:]]*[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+/, \"\"); printf \"ALLPROC\\t%s\\t%s\\t%s\\t%s\\t%s\\n\", pid, ppid, cpu, mem, $0}'; "
        + "command -v hyprctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && hyprctl clients -j 2>/dev/null | jq -r '.[] | \"APPWIN\\t\\(.pid // 0)\\t\\(.class // \"\")\\t\\(.title // \"\")\\t\\(.address // \"\")\"' 2>/dev/null || true"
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
      + "  hn=$(cat /proc/sys/kernel/hostname 2>/dev/null || uname -n 2>/dev/null || echo \"\"); "
      + "  [ -n \"$hn\" ] && echo \"HOST $hn\"; "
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
        if (root._pendingKillCount > 1) {
          root.showKillStatus(strings.t("killGroupSent").arg(root._pendingKillSignal).arg(root._pendingKillName).arg(root._pendingKillCount), false)
        } else {
          var label = root._pendingKillName ? (root._pendingKillName + " (" + root._pendingKillPid + ")") : root._pendingKillPid
          root.showKillStatus(strings.t("killSent").arg(root._pendingKillSignal).arg(label), false)
        }
      } else {
        var err = killProc.stderrText || ("exit " + exitCode)
        root.showKillStatus(strings.t("killFailed").arg(err), true)
      }
      root._pendingKillCount = 0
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

  Connections {
    target: DesktopEntries
    function onApplicationsChanged() {
      root._cacheBox.index = null
      root._cacheBox.meta = null
      root._cacheBox.icons = {}
      root._cacheBox.appMeta = {}
      root._iconEpoch++
    }
  }

  // Crisp native-rendered text matching Omarchy's WidgetButton
  component CrispText: Text {
    textFormat: Text.PlainText
    font.family: root.barFont
    renderType: Text.NativeRendering
    font.features: ({ "tnum": 1 })
  }

  // Top bar icon + value module using Omarchy's OpticalGlyph
  component BarMod: Row {
    property string icon: ""
    property color iconColor: root.cCool
    property string valueText: ""
    property color valueColor: root.barForeground
    property real valueOpacity: 1.0
    property int iconSpacing: Style.space(3)
    property int minValueWidth: 0
    spacing: iconSpacing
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
      width: Math.max(implicitWidth, parent.minValueWidth)
      horizontalAlignment: Text.AlignLeft
      text: parent.valueText
      color: parent.valueColor
      opacity: parent.valueOpacity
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
    spacing: Style.space(10)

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
      iconColor: root.cpuPercent > root.critPct ? root.cBad : Util.alpha(root.barForeground, 0.78)
      minValueWidth: Style.space(24)
      valueText: Commons.I18n.formatNumber(root.cpuPercent, 0) + "%"
      valueColor: root.cpuPercent > root.critPct ? root.cBad : root.barForeground
    }

    BarMod {
      visible: root.showTemp
      icon: "\u{F050F}"
      iconColor: root.cpuTempC > root.tempCritC ? root.cBad : Util.alpha(root.barForeground, 0.78)
      minValueWidth: Style.space(20)
      valueText: root.formatTemp(root.cpuTempC, false)
      valueColor: root.cpuTempC > root.tempCritC ? root.cBad : root.barForeground
    }

    BarMod {
      visible: root.showMem
      icon: "\u{F035B}"
      iconColor: root.memPercent > root.critPct ? root.cBad : Util.alpha(root.barForeground, 0.78)
      minValueWidth: Style.space(24)
      valueText: Commons.I18n.formatNumber(root.memPercent, 0) + "%"
      valueColor: root.memPercent > root.critPct ? root.cBad : root.barForeground
    }

    BarMod {
      visible: root.showGpu
      icon: "\u{F08AE}"
      iconColor: Util.alpha(root.barForeground, 0.78)
      minValueWidth: Style.space(24)
      valueText: root.gpuAvailable ? (Commons.I18n.formatNumber(root.gpuPercent, 0) + "%") : strings.t("unavailable")
    }

    // Visual hairline separating compute stats from the unified network pair
    Rectangle {
      visible: (root.showCpu || root.showTemp || root.showMem || root.showGpu) && (root.showDn || root.showUp)
      width: 1
      height: Style.space(12)
      color: Util.alpha(root.barForeground, 0.22)
      anchors.verticalCenter: parent.verticalCenter
    }

    // Unified network throughput group (↓ and ↑ paired tightly)
    Row {
      id: netBarGroup
      visible: root.showDn || root.showUp
      spacing: Style.space(6)
      anchors.verticalCenter: parent.verticalCenter

      BarMod {
        visible: root.showDn
        icon: "\u{F0045}"
        iconColor: root.rxBytesPerSec >= 1024 ? root.cAccent : Util.alpha(root.barForeground, 0.65)
        iconSpacing: Style.space(1)
        minValueWidth: Style.space(22)
        valueText: root.formatCompactRate(root.rxBytesPerSec)
        valueColor: root.barForeground
        valueOpacity: root.rxBytesPerSec >= 1024 ? 1.0 : 0.7
      }

      BarMod {
        visible: root.showUp
        icon: "\u{F005D}"
        iconColor: root.txBytesPerSec >= 1024 ? root.cAccent : Util.alpha(root.barForeground, 0.65)
        iconSpacing: Style.space(1)
        minValueWidth: Style.space(22)
        valueText: root.formatCompactRate(root.txBytesPerSec)
        valueColor: root.barForeground
        valueOpacity: root.txBytesPerSec >= 1024 ? 1.0 : 0.7
      }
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
      if (width <= 0 || height <= 0) return

      // Faint 50% horizontal reference hairline
      ctx.beginPath()
      ctx.moveTo(0, Math.round(height / 2) + 0.5)
      ctx.lineTo(width, Math.round(height / 2) + 0.5)
      ctx.strokeStyle = Qt.rgba(root.cInk.r, root.cInk.g, root.cInk.b, 0.08)
      ctx.lineWidth = 1
      ctx.stroke()

      var arr = sp.values || []
      if (arr.length < 2) return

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
          color: root.contrastOn(root.cAccent)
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
    property string displayText: ""
    property int minVal: 40
    property int maxVal: 95
    property string unit: "%"
    signal adjusted(int nextVal)

    width: parent.width
    spacing: Style.space(8)
    height: Style.space(22)

    Text {
      width: Math.max(80, parent.width - Style.space(166))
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
      text: rrow.displayText !== "" ? rrow.displayText : (rrow.value + rrow.unit)
      color: root.cInk
      font.family: Style.font.family
      font.pixelSize: root.pBodySmall
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  component AppIcon: Item {
    id: aic
    property string procName: ""
    readonly property string iconUrl: root.resolveAppIcon(aic.procName, root._iconEpoch)
    width: Style.space(16)
    height: Style.space(16)

    IconImage {
      id: realIcon
      anchors.fill: parent
      source: aic.iconUrl
      implicitSize: Style.space(16)
      asynchronous: true
      mipmap: true
      visible: aic.iconUrl !== "" && status === Image.Ready
    }

    OpticalGlyph {
      anchors.centerIn: parent
      width: Style.space(14)
      height: Style.space(14)
      paintedSize: Style.space(12)
      fontFamily: root.barFont
      text: root.fallbackIconGlyph(aic.procName)
      color: root.cMute
      opacity: 0.72
      visible: !realIcon.visible
    }
  }

  component KillButton: Item {
    id: kb
    property string pid: ""
    property string name: ""
    property string confirmLabel: strings.t("confirmKill")
    property var groupPids: []
    property string winAddress: ""
    property bool rowHovered: false
    readonly property bool isArmed: root.armedPid === kb.pid && kb.pid !== ""

    width: Style.space(44)
    height: Style.space(22)

    // Optional hover-revealed Focus Window icon (reuses left half of reserved 44px slot)
    Rectangle {
      id: focusBtn
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(20)
      height: Style.space(22)
      radius: 2
      visible: kb.rowHovered && !kb.isArmed && kb.winAddress !== ""
      color: focusMouse.containsMouse ? Util.alpha(root.cAccent, 0.16) : "transparent"
      border.width: 1
      border.color: focusMouse.containsMouse ? root.cAccent : root.cLine

      Text {
        anchors.centerIn: parent
        textFormat: Text.PlainText; renderType: Text.NativeRendering
        text: "↗"
        color: focusMouse.containsMouse ? root.cAccent : root.cMute
        font.family: Style.font.family
        font.pixelSize: root.pCaption
      }

      MouseArea {
        id: focusMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: if (root.bar) root.bar.showTooltip(focusBtn, strings.t("focusWindow"))
        onExited: if (root.bar) root.bar.hideTooltip(focusBtn)
        onClicked: root.focusAppWindow(kb.winAddress)
      }
    }

    Rectangle {
      id: kbRect
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: kb.isArmed ? Style.space(44) : Style.space(22)
      height: Style.space(22)
      radius: 2
      clip: true
      visible: kb.rowHovered || kb.isArmed
      color: kb.isArmed ? root.cBad : (kbMouse.containsMouse ? Util.alpha(root.cBad, 0.14) : "transparent")
      border.width: 1
      border.color: kb.isArmed ? root.cBad : (kbMouse.containsMouse ? root.cBad : root.cLine)

      Behavior on width {
        NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
      }

      // Shrinking 2.5s confirmation countdown bar matching armTimer.interval
      Rectangle {
        id: kbCountdown
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        height: 2
        color: Util.alpha(root.contrastOn(root.cBad), 0.78)
        visible: kb.isArmed
        width: 0

        NumberAnimation on width {
          id: kbCountdownAnim
          running: kb.isArmed
          from: Style.space(44)
          to: 0
          duration: armTimer.interval
          easing.type: Easing.Linear
        }
      }

      Text {
        anchors.centerIn: parent
        textFormat: Text.PlainText; renderType: Text.NativeRendering
        text: kb.isArmed ? kb.confirmLabel : "×"
        color: kb.isArmed ? root.contrastOn(root.cBad) : (kbMouse.containsMouse ? root.cBad : root.cMute)
        font.family: Style.font.family
        font.pixelSize: kb.isArmed ? root.pCaption : root.pBodySmall
        font.bold: kb.isArmed
      }

      MouseArea {
        id: kbMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: if (root.bar) {
          var tip = (kb.groupPids && kb.groupPids.length > 1)
            ? strings.t("quitGroupTip").arg(kb.pid).arg(kb.groupPids.length)
            : strings.t("killPidTip").arg(kb.pid)
          root.bar.showTooltip(kbRect, tip)
        }
        onExited: if (root.bar) root.bar.hideTooltip(kbRect)
        onClicked: function(mouse) {
          if (root.bar) root.bar.hideTooltip(kbRect)
          root.armOrKill(kb.pid, kb.name, (mouse.modifiers & Qt.ShiftModifier) !== 0, kb.groupPids)
        }
      }
    }
  }

  component ColHeaderBtn: Item {
    id: chb
    property string label: ""
    property string sortKey: ""
    property int align: Text.AlignRight
    readonly property bool active: root.taskSort === chb.sortKey
    readonly property string arrow: chb.active ? (root.taskSortAsc ? " ↑" : " ↓") : ""

    height: Style.space(20)

    Text {
      anchors.verticalCenter: parent.verticalCenter
      width: parent.width
      horizontalAlignment: chb.align
      textFormat: Text.PlainText; renderType: Text.NativeRendering
      text: chb.label + chb.arrow
      color: chb.active ? root.cAccent : (chbMouse.containsMouse ? root.cInk : root.cMute)
      font.family: Style.font.family
      font.pixelSize: root.pCaption
      font.bold: chb.active
    }

    MouseArea {
      id: chbMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.toggleTaskSort(chb.sortKey)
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
        root.selectedTaskIdx = -1
        root.filterMenuOpen = false
      }
    }

    FocusScope {
      id: rootItem
      width: parent.width
      implicitHeight: outerCol.implicitHeight + Style.space(22)
      focus: root.popupOpen

      Keys.onPressed: function(event) {
        var inSearch = taskSearchInput.activeFocus
        var inTasks = root.taskManagerOpen && !root.settingsOpen
        var listLen = inTasks ? taskSortRow.tasksModel.length : 0

        if (event.key === Qt.Key_Escape) {
          if (root.filterMenuOpen) {
            root.filterMenuOpen = false
          } else if (inSearch && taskSearchInput.text.length > 0) {
            taskSearchInput.text = ""
            root.taskFilter = ""
            rootItem.forceActiveFocus()
          } else {
            root.popupOpen = false
          }
          event.accepted = true
        } else if (inTasks && inSearch && event.key === Qt.Key_Down && listLen > 0) {
          root.selectedTaskIdx = 0
          rootItem.forceActiveFocus()
          taskListView.positionViewAtIndex(0, ListView.Contain)
          event.accepted = true
        } else if (inTasks && !inSearch && (event.key === Qt.Key_Down || event.key === Qt.Key_J) && listLen > 0) {
          root.selectedTaskIdx = Math.min(listLen - 1, root.selectedTaskIdx + 1)
          taskListView.positionViewAtIndex(root.selectedTaskIdx, ListView.Contain)
          event.accepted = true
        } else if (inTasks && !inSearch && (event.key === Qt.Key_Up || event.key === Qt.Key_K) && listLen > 0) {
          root.selectedTaskIdx = root.selectedTaskIdx <= 0 ? 0 : root.selectedTaskIdx - 1
          taskListView.positionViewAtIndex(root.selectedTaskIdx, ListView.Contain)
          event.accepted = true
        } else if (inTasks && !inSearch && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && root.selectedTaskIdx >= 0 && root.selectedTaskIdx < listLen) {
          var sel = taskSortRow.tasksModel[root.selectedTaskIdx]
          if (root.taskTab === "apps") {
            if (sel.winAddress) root.focusAppWindow(sel.winAddress)
            else if ((sel.count || 0) > 1) root.expandedAppKey = (root.expandedAppKey === sel.key ? "" : sel.key)
          }
          event.accepted = true
        } else if (inTasks && !inSearch && event.key === Qt.Key_Right && root.taskTab === "apps" && root.selectedTaskIdx >= 0 && root.selectedTaskIdx < listLen) {
          var selR = taskSortRow.tasksModel[root.selectedTaskIdx]
          if ((selR.count || 0) > 1) root.expandedAppKey = selR.key
          event.accepted = true
        } else if (inTasks && !inSearch && event.key === Qt.Key_Left && root.taskTab === "apps") {
          root.expandedAppKey = ""
          event.accepted = true
        } else if (inTasks && !inSearch && event.key === Qt.Key_X && root.selectedTaskIdx >= 0 && root.selectedTaskIdx < listLen) {
          var selK = taskSortRow.tasksModel[root.selectedTaskIdx]
          root.armOrKill(selK.pid, selK.name, (event.modifiers & Qt.ShiftModifier) !== 0, root.taskTab === "apps" ? (selK.pids || []) : [])
          event.accepted = true
        } else if (event.key === Qt.Key_Space && !inSearch) {
          root.paused = !root.paused
          event.accepted = true
        } else if (event.key === Qt.Key_Tab && !inSearch && !root.settingsOpen) {
          if (root.taskManagerOpen) {
            root.setTaskTab(root.taskTab === "apps" ? "procs" : "apps")
          } else {
            root.setProcTab(root.procTab === "cpu" ? "ram" : "cpu")
          }
          event.accepted = true
        } else if (event.key === Qt.Key_T && !inSearch) {
          root.settingsOpen = false
          root.filterMenuOpen = false
          root.taskManagerOpen = !root.taskManagerOpen
          root.selectedTaskIdx = -1
          if (root.taskManagerOpen) root.pollProcs(true)
          event.accepted = true
        } else if (event.key === Qt.Key_B && !inSearch) {
          root.popupOpen = false
          if (root.bar) root.bar.run("omarchy-launch-tui btop")
          event.accepted = true
        } else if (event.key === Qt.Key_Slash && inTasks && !inSearch) {
          taskSearchInput.forceActiveFocus()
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
            width: Math.max(0, parent.width - hdrBtns.implicitWidth - Style.space(8))
            clip: true
            spacing: 1

            Text {
              width: parent.width
              elide: Text.ElideRight
              textFormat: Text.PlainText; renderType: Text.NativeRendering
              text: root.hostName !== "" ? root.hostName : strings.t("title")
              color: root.cInk
              font.family: Style.font.family
              font.pixelSize: root.pBody + 1
              font.bold: true
            }

            Row {
              width: parent.width
              spacing: Style.space(6)

              Text {
                width: Math.min(implicitWidth, Math.max(0, parent.width - (pausedChip.visible ? pausedChip.implicitWidth + Style.space(6) : 0)))
                elide: Text.ElideRight
                textFormat: Text.PlainText; renderType: Text.NativeRendering
                text: "up " + root.uptimeStr + " · load " + root.loadAvg
                color: root.cMute
                font.family: Style.font.family
                font.pixelSize: root.pCaption + 1
                anchors.verticalCenter: parent.verticalCenter
              }

              Rectangle {
                id: pausedChip
                visible: root.paused
                implicitWidth: pausedLbl.implicitWidth + Style.space(10)
                implicitHeight: Style.space(16)
                radius: 2
                color: Util.alpha(root.cWarn, 0.16)
                border.width: 1
                border.color: Util.alpha(root.cWarn, 0.55)
                anchors.verticalCenter: parent.verticalCenter

                Text {
                  id: pausedLbl
                  anchors.centerIn: parent
                  textFormat: Text.PlainText; renderType: Text.NativeRendering
                  text: strings.t("paused") + " · " + strings.t("resume")
                  color: root.cWarn
                  font.family: Style.font.family
                  font.pixelSize: root.pCaption - 1
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.paused = false
                }
              }
            }
          }

          Row {
            id: hdrBtns
            spacing: Style.space(4)

            FlatBtn {
              visible: !root.settingsOpen && !root.taskManagerOpen
              label: strings.t("tasks")
              onClicked: {
                root.settingsOpen = false
                root.filterMenuOpen = false
                root.taskManagerOpen = true
                root.pollProcs(true)
              }
            }

            FlatBtn {
              visible: !root.taskManagerOpen
              label: root.settingsOpen ? strings.t("done") : strings.t("settings")
              active: root.settingsOpen
              onClicked: {
                root.settingsOpen = !root.settingsOpen
                if (root.settingsOpen) {
                  root.taskManagerOpen = false
                  root.filterMenuOpen = false
                }
              }
            }

            FlatBtn {
              visible: root.taskManagerOpen && !root.settingsOpen
              label: strings.t("back")
              active: true
              onClicked: {
                root.taskManagerOpen = false
                root.filterMenuOpen = false
                root.armedPid = ""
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

        // SETTINGS VIEW (scrollable guard for smaller screens when Advanced is expanded)
        Flickable {
          visible: root.settingsOpen
          width: parent.width
          height: Math.min(settingsCol.implicitHeight, Style.space(420))
          contentWidth: width
          contentHeight: settingsCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: settingsCol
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
            CheckOption {
              label: strings.t("network")
              checked: root.showDn || root.showUp
              onToggled: {
                var next = !(root.showDn || root.showUp)
                root.setPref("showDn", next, true)
                root.setPref("showUp", next, true)
              }
            }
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

          // Compact single-button toggles & cycle pills (labels elide safely)
          Row {
            width: parent.width
            spacing: Style.space(8)
            Text { width: Math.max(0, parent.width - pillT.implicitWidth - Style.space(8)); elide: Text.ElideRight; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optTemp"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            FlatBtn {
              id: pillT
              label: root.useFahrenheit ? "°F" : "°C"
              onClicked: root.setPref("tempUnit", root.useFahrenheit ? "C" : "F", false)
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(8)
            Text { width: Math.max(0, parent.width - pillN.implicitWidth - Style.space(8)); elide: Text.ElideRight; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optNetUnits"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            FlatBtn {
              id: pillN
              label: root.netBits ? strings.t("optBits") : strings.t("optBytes")
              onClicked: root.setPref("netBits", !root.netBits, true)
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(8)
            Text { width: Math.max(0, parent.width - pillP.implicitWidth - Style.space(8)); elide: Text.ElideRight; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optProcsShown"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            FlatBtn {
              id: pillP
              label: String(root.procCount)
              onClicked: root.cycleProcCount()
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(8)
            Text { width: Math.max(0, parent.width - pillDen.implicitWidth - Style.space(8)); elide: Text.ElideRight; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optDensity"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            FlatBtn {
              id: pillDen
              label: root.compactMode ? strings.t("optCompact") : strings.t("optComfortable")
              onClicked: root.setPref("compact", !root.compactMode, true)
            }
          }

          Rectangle { width: parent.width; height: 1; color: root.cLine }

          // Collapsible Advanced section
          Item {
            width: parent.width
            height: Style.space(22)

            Text {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText; renderType: Text.NativeRendering
              text: strings.t("advanced")
              color: advArea.containsMouse || root.advancedSettingsOpen ? root.cInk : root.cMute
              font.family: Style.font.family
              font.pixelSize: root.pBodySmall
            }

            Text {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText; renderType: Text.NativeRendering
              text: root.advancedSettingsOpen ? "▴" : "▾"
              color: root.cMute
              font.family: Style.font.family
              font.pixelSize: root.pBodySmall
            }

            MouseArea {
              id: advArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.advancedSettingsOpen = !root.advancedSettingsOpen
            }
          }

          Column {
            visible: root.advancedSettingsOpen
            width: parent.width
            spacing: Style.space(6)

            Row {
              width: parent.width
              spacing: Style.space(8)
              Text { width: Math.max(0, parent.width - pillR.implicitWidth - Style.space(8)); elide: Text.ElideRight; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optRefresh"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
              FlatBtn {
                id: pillR
                label: (root.pollMs / 1000) + "s"
                onClicked: root.cycleRefresh()
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(8)
              Text { width: Math.max(0, parent.width - pillPos.implicitWidth - Style.space(8)); elide: Text.ElideRight; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("optPopupPos"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
              FlatBtn {
                id: pillPos
                label: root.popupPos === "center" ? strings.t("optCenter") : strings.t("optAnchor")
                onClicked: root.setPref("popupPos", root.popupPos === "center" ? "anchor" : "center", false)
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
                    readonly property bool isThemeSwatch: modelData === "theme"
                    readonly property bool isSelected: isThemeSwatch
                      ? root.customAccent === ""
                      : root.customAccent.toLowerCase() === modelData.toLowerCase()
                    width: Style.space(18)
                    height: Style.space(18)
                    radius: 2
                    color: isThemeSwatch ? root.cThemeAccent : modelData
                    border.width: isSelected ? 2 : 1
                    border.color: isSelected ? root.cInk : root.cLine

                    // Small inner dot distinguishes the live system-theme swatch
                    Rectangle {
                      visible: parent.isThemeSwatch
                      anchors.centerIn: parent
                      width: Style.space(5)
                      height: Style.space(5)
                      radius: width / 2
                      color: root.contrastOn(root.cThemeAccent)
                    }

                    MouseArea {
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onEntered: if (parent.isThemeSwatch && root.bar) root.bar.showTooltip(parent, strings.t("themeSwatch"))
                      onExited: if (parent.isThemeSwatch && root.bar) root.bar.hideTooltip(parent)
                      onClicked: root.setPref("accentColor", modelData, false)
                    }
                  }
                }
              }
            }

            Text {
              textFormat: Text.PlainText; renderType: Text.NativeRendering
              text: strings.t("alerts")
              color: root.cMute
              font.family: Style.font.family
              font.pixelSize: root.pCaption
              topPadding: Style.space(4)
            }

            RangeRow { label: strings.t("warnUsage"); value: root.warnPct; minVal: 40; maxVal: Math.max(41, root.critPct - 1); unit: "%"; onAdjusted: function(v) { root.setPref("warnPct", v, true) } }
            RangeRow { label: strings.t("critUsage"); value: root.critPct; minVal: Math.min(98, root.warnPct + 1); maxVal: 99; unit: "%"; onAdjusted: function(v) { root.setPref("critPct", v, true) } }
            RangeRow { label: strings.t("warnTemp"); value: root.tempWarnC; displayText: root.formatTemp(root.tempWarnC, true); minVal: 50; maxVal: Math.max(51, root.tempCritC - 1); unit: "°C"; onAdjusted: function(v) { root.setPref("tempWarnC", v, true) } }
            RangeRow { label: strings.t("critTemp"); value: root.tempCritC; displayText: root.formatTemp(root.tempCritC, true); minVal: Math.min(99, root.tempWarnC + 1); maxVal: 100; unit: "°C"; onAdjusted: function(v) { root.setPref("tempCritC", v, true) } }
          }

          Rectangle { width: parent.width; height: 1; color: root.cLine }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("savedAuto"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.verticalCenter: parent.verticalCenter }
            Item { width: Math.max(0, parent.width - x - resetBtn.implicitWidth); height: 1 }
            FlatBtn { id: resetBtn; label: strings.t("resetDefaults"); onClicked: root.resetDefaults() }
          }
          }
        }

        // Kill feedback banner
        Rectangle {
          visible: !root.settingsOpen && root.killStatusMsg !== ""
          width: parent.width
          implicitHeight: killStatusLbl.implicitHeight + Style.space(8)
          radius: 2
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
            radius: 2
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
              onTextChanged: {
                if (root.taskFilter !== text) {
                  root.taskFilter = text
                  root.selectedTaskIdx = -1
                  taskListView.contentY = 0
                }
              }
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

          // Underline tabs (Apps | Processes) + btop link — replaces count row with zero extra height
          Row {
            id: taskSortRow
            width: parent.width
            height: Style.space(24)
            spacing: Style.space(12)
            readonly property var tasksModel: root.taskManagerOpen ? root.filteredTasks() : []

            Row {
              id: taskTabsRow
              spacing: Style.space(14)
              height: parent.height

              Item {
                width: appsTabRow.implicitWidth
                height: parent.height
                readonly property bool active: root.taskTab === "apps"

                Row {
                  id: appsTabRow
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(5)
                  Text {
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: strings.t("tabApps")
                    color: parent.parent.active ? root.cInk : (appsTabArea.containsMouse ? root.cInk : root.cMute)
                    font.family: Style.font.family
                    font.pixelSize: root.pBodySmall
                    font.bold: parent.parent.active
                  }
                  Text {
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: String((root.groupedAppsList || []).length)
                    color: parent.parent.active ? root.cAccent : root.cMute
                    font.family: Style.font.family
                    font.pixelSize: root.pCaption
                    font.features: ({ "tnum": 1 })
                    anchors.baseline: parent.children[0].baseline
                  }
                }

                Rectangle {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  height: 2
                  color: parent.active ? root.cAccent : "transparent"
                }

                MouseArea {
                  id: appsTabArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setTaskTab("apps")
                }
              }

              Item {
                width: procsTabRow.implicitWidth
                height: parent.height
                readonly property bool active: root.taskTab === "procs"

                Row {
                  id: procsTabRow
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(5)
                  Text {
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: strings.t("tabProcs")
                    color: parent.parent.active ? root.cInk : (procsTabArea.containsMouse ? root.cInk : root.cMute)
                    font.family: Style.font.family
                    font.pixelSize: root.pBodySmall
                    font.bold: parent.parent.active
                  }
                  Text {
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: String((root.allProcsList || []).length)
                    color: parent.parent.active ? root.cAccent : root.cMute
                    font.family: Style.font.family
                    font.pixelSize: root.pCaption
                    font.features: ({ "tnum": 1 })
                    anchors.baseline: parent.children[0].baseline
                  }
                }

                Rectangle {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  height: 2
                  color: parent.active ? root.cAccent : "transparent"
                }

                MouseArea {
                  id: procsTabArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setTaskTab("procs")
                }
              }
            }

            Item { width: Math.max(0, parent.width - taskTabsRow.implicitWidth - taskActionsRow.implicitWidth - Style.space(24)); height: 1 }

            Row {
              id: taskActionsRow
              spacing: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter

              // Single filter & sort icon button (replaces separate All/User/System row)
              Rectangle {
                id: filterMenuBtn
                readonly property bool hasActiveFilter: (root.taskTab === "procs" && root.procFilterKind !== "all") || root.taskSort !== "cpu" || root.taskSortAsc
                width: Style.space(22)
                height: Style.space(22)
                radius: 2
                color: root.filterMenuOpen ? Util.alpha(root.cAccent, 0.16) : (filterBtnArea.containsMouse ? Util.alpha(root.cInk, 0.06) : "transparent")
                border.width: 1
                border.color: root.filterMenuOpen ? root.cAccent : (filterBtnArea.containsMouse ? root.cMute : root.cLine)

                OpticalGlyph {
                  anchors.centerIn: parent
                  width: Style.space(13)
                  height: Style.space(13)
                  paintedSize: Style.space(12)
                  fontFamily: root.barFont
                  text: "\u{F0232}"
                  color: root.filterMenuOpen || parent.hasActiveFilter ? root.cAccent : root.cMute
                }

                Rectangle {
                  visible: parent.hasActiveFilter
                  width: Style.space(5)
                  height: Style.space(5)
                  radius: width / 2
                  color: root.cAccent
                  anchors.top: parent.top
                  anchors.right: parent.right
                  anchors.topMargin: 2
                  anchors.rightMargin: 2
                }

                MouseArea {
                  id: filterBtnArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onEntered: if (root.bar) root.bar.showTooltip(filterMenuBtn, strings.t("filterMenu"))
                  onExited: if (root.bar) root.bar.hideTooltip(filterMenuBtn)
                  onClicked: root.filterMenuOpen = !root.filterMenuOpen
                }
              }

              // Compact btop icon button right beside filter icon
              Rectangle {
                id: btopIconBtn
                width: Style.space(22)
                height: Style.space(22)
                radius: 2
                color: btopBtnArea.containsMouse ? Util.alpha(root.cInk, 0.06) : "transparent"
                border.width: 1
                border.color: btopBtnArea.containsMouse ? root.cAccent : root.cLine

                OpticalGlyph {
                  anchors.centerIn: parent
                  width: Style.space(13)
                  height: Style.space(13)
                  paintedSize: Style.space(12)
                  fontFamily: root.barFont
                  text: "\u{F018D}"
                  color: btopBtnArea.containsMouse ? root.cAccent : root.cMute
                }

                MouseArea {
                  id: btopBtnArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onEntered: if (root.bar) root.bar.showTooltip(btopIconBtn, strings.t("openBtop"))
                  onExited: if (root.bar) root.bar.hideTooltip(btopIconBtn)
                  onClicked: {
                    root.popupOpen = false
                    if (root.bar) root.bar.run("omarchy-launch-tui btop")
                  }
                }
              }
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(6)

            ColHeaderBtn {
              width: parent.width - Style.space(44) - Style.space(44) - Style.space(44) - Style.space(18)
              label: strings.t("colName")
              sortKey: "name"
              align: Text.AlignLeft
            }

            ColHeaderBtn {
              width: Style.space(44)
              label: strings.t("colCpu")
              sortKey: "cpu"
              align: Text.AlignRight
            }

            ColHeaderBtn {
              width: Style.space(44)
              label: strings.t("colMem")
              sortKey: "mem"
              align: Text.AlignRight
            }

            Item { width: Style.space(44); height: 1 }
          }

          Rectangle { width: parent.width; height: 1; color: root.cLine }

          // Scrollable process list + inline Filter & Sort popover overlay
          Item {
            width: parent.width
            height: Style.space(340)

            ListView {
              id: taskListView
              anchors.fill: parent
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              model: taskSortRow.tasksModel
              property real _savedY: 0
              property bool _restoringY: false

            onContentYChanged: {
              if (!_restoringY && contentY >= 0) _savedY = contentY
            }

            onModelChanged: {
              var targetY = _savedY
              if (root.selectedTaskIdx >= taskSortRow.tasksModel.length) {
                root.selectedTaskIdx = taskSortRow.tasksModel.length - 1
              }
              if (targetY <= 0) return
              _restoringY = true
              Qt.callLater(function() {
                var maxY = Math.max(0, taskListView.contentHeight - taskListView.height)
                taskListView.contentY = Math.min(targetY, maxY)
                taskListView._restoringY = false
              })
            }

            Column {
              anchors.centerIn: parent
              visible: taskSortRow.tasksModel.length === 0
              spacing: Style.space(6)
              readonly property int otherMatches: (root.taskTab === "apps" && String(root.taskFilter || "").trim().length > 0)
                ? root.countProcMatches(root.taskFilter)
                : 0

              Text {
                anchors.horizontalCenter: parent.horizontalCenter
                textFormat: Text.PlainText; renderType: Text.NativeRendering
                text: root.taskTab === "apps"
                  ? (String(root.taskFilter || "").trim().length > 0 ? strings.t("noMatchingApps") : strings.t("noAppsRunning"))
                  : strings.t("noMatchingProcs")
                color: root.cMute
                font.family: Style.font.family
                font.pixelSize: root.pBodySmall
              }

              Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: parent.otherMatches > 0
                textFormat: Text.PlainText; renderType: Text.NativeRendering
                text: strings.t("seeInProcs").arg(parent.otherMatches)
                color: root.cAccent
                font.family: Style.font.family
                font.pixelSize: root.pCaption + 1

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setTaskTab("procs")
                }
              }
            }

            delegate: Column {
              id: taskDel
              width: taskListView.width
              readonly property bool isAppRow: root.taskTab === "apps"
              readonly property bool isExpandable: isAppRow && (modelData.count || 0) > 1
              readonly property bool isExpanded: isExpandable && root.expandedAppKey === modelData.key
              readonly property bool hasWin: isAppRow && !!modelData.winAddress
              readonly property bool isSelected: root.selectedTaskIdx === index

              Rectangle {
                visible: index > 0
                width: parent.width
                height: 1
                color: root.cLine
              }

              Item {
                width: parent.width
                height: Style.space(26)

                HoverHandler { id: tmHover }

                // Subtle proportional background fill for active sort metric
                Rectangle {
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  readonly property real metricVal: root.taskSort === "mem" ? modelData.mem : modelData.cpu
                  readonly property real scaleFactor: root.taskSort === "mem" ? 0.05 : 0.01
                  width: parent.width * Math.max(0, Math.min(1, metricVal * scaleFactor))
                  color: Util.alpha(root.taskSort === "mem" ? root.cCool : root.cAccent, 0.07)
                  visible: root.taskSort === "cpu" || root.taskSort === "mem"
                }

                // Row hover / keyboard selection highlight
                Rectangle {
                  anchors.fill: parent
                  radius: 2
                  color: taskDel.isSelected
                    ? Util.alpha(root.cAccent, 0.11)
                    : (tmHover.hovered ? Util.alpha(root.cInk, 0.045) : (taskDel.isExpanded ? Util.alpha(root.cAccent, 0.04) : "transparent"))
                }

                Rectangle {
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  width: 2
                  color: root.cAccent
                  visible: taskDel.isSelected
                }

                // Click to expand grouped app children; double-click to focus window
                MouseArea {
                  anchors.fill: parent
                  acceptedButtons: Qt.LeftButton
                  cursorShape: (taskDel.isExpandable || taskDel.hasWin) ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: {
                    root.selectedTaskIdx = index
                    if (taskDel.isExpandable) {
                      root.expandedAppKey = taskDel.isExpanded ? "" : modelData.key
                    }
                  }
                  onDoubleClicked: {
                    if (taskDel.hasWin) root.focusAppWindow(modelData.winAddress)
                  }
                }

                Row {
                  anchors.fill: parent
                  spacing: Style.space(6)

                  Row {
                    width: parent.width - Style.space(44) - Style.space(44) - Style.space(44) - Style.space(18)
                    spacing: Style.space(6)
                    clip: true
                    anchors.verticalCenter: parent.verticalCenter

                    AppIcon {
                      procName: modelData.iconName || modelData.name
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Text {
                      width: Math.min(implicitWidth, Math.max(20, parent.width - Style.space(22) - (badgeRect.visible ? badgeRect.implicitWidth + Style.space(10) : Style.space(48))))
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: modelData.name
                      color: root.cInk
                      font.family: Style.font.family
                      font.pixelSize: root.pBodySmall
                      font.bold: taskDel.isExpanded
                      elide: Text.ElideRight
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    // Multi-window / grouped process count badge
                    Rectangle {
                      id: badgeRect
                      visible: taskDel.isAppRow && ((modelData.count || 0) > 1 || (modelData.winCount || 0) > 1)
                      implicitWidth: badgeTxt.implicitWidth + Style.space(8)
                      implicitHeight: Style.space(15)
                      radius: 2
                      color: taskDel.isExpanded ? Util.alpha(root.cAccent, 0.16) : Util.alpha(root.cInk, 0.08)
                      anchors.verticalCenter: parent.verticalCenter

                      Text {
                        id: badgeTxt
                        anchors.centerIn: parent
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: {
                          var w = modelData.winCount || 0
                          var c = modelData.count || 0
                          var base = (w > 1 && c > 1)
                            ? strings.t("multiWinCount").arg(w).arg(c)
                            : (w > 1 ? strings.t("multiWinOnly").arg(w) : String(c))
                          return taskDel.isExpandable ? (base + (taskDel.isExpanded ? " ▾" : " ▸")) : base
                        }
                        color: taskDel.isExpanded ? root.cAccent : root.cMute
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption - 1
                        font.features: ({ "tnum": 1 })
                      }

                      MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                        onEntered: if (root.bar) {
                          var tip = (modelData.winCount || 0) > 1
                            ? strings.t("winBadgeTip").arg(modelData.winCount).arg(modelData.count)
                            : strings.t("procsBadgeTip").arg(modelData.count)
                          root.bar.showTooltip(badgeRect, tip)
                        }
                        onExited: if (root.bar) root.bar.hideTooltip(badgeRect)
                      }
                    }

                    Text {
                      visible: !taskDel.isAppRow || ((modelData.count || 0) <= 1 && (modelData.winCount || 0) <= 1)
                      textFormat: Text.PlainText; renderType: Text.NativeRendering
                      text: modelData.pid
                      color: root.cMute
                      font.family: Style.font.family
                      font.pixelSize: root.pCaption
                      font.features: ({ "tnum": 1 })
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }

                  Text {
                    width: Style.space(44)
                    horizontalAlignment: Text.AlignRight
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: Commons.I18n.formatNumber(modelData.cpu, 1) + "%"
                    color: modelData.cpu >= 50 ? root.cBad : (modelData.cpu >= 20 ? root.cWarn : (root.taskSort === "cpu" ? root.cInk : root.cMute))
                    font.family: Style.font.family
                    font.pixelSize: root.pBodySmall
                    font.features: ({ "tnum": 1 })
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  Text {
                    width: Style.space(44)
                    horizontalAlignment: Text.AlignRight
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: Commons.I18n.formatNumber(modelData.mem, 1) + "%"
                    color: modelData.mem >= 15 ? root.cBad : (modelData.mem >= 8 ? root.cWarn : (root.taskSort === "mem" ? root.cInk : root.cMute))
                    font.family: Style.font.family
                    font.pixelSize: root.pBodySmall
                    font.features: ({ "tnum": 1 })
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  KillButton {
                    pid: modelData.pid
                    name: modelData.name
                    confirmLabel: taskDel.isAppRow ? strings.t("confirmQuit") : strings.t("confirmKill")
                    groupPids: taskDel.isAppRow ? (modelData.pids || []) : []
                    winAddress: taskDel.isAppRow ? (modelData.winAddress || "") : ""
                    rowHovered: tmHover.hovered || taskDel.isSelected
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }
              }

              // Expand-in-place child PID tree for grouped Apps
              Column {
                visible: taskDel.isExpanded
                width: parent.width

                Repeater {
                  model: taskDel.isExpanded ? (modelData.children || []) : []
                  delegate: Item {
                    width: taskDel.width
                    height: Style.space(22)

                    HoverHandler { id: chHover }

                    // Subtle indented tree guide
                    Rectangle {
                      x: Style.space(11)
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      width: 1
                      color: root.cLine
                    }

                    Rectangle {
                      anchors.fill: parent
                      color: chHover.hovered ? Util.alpha(root.cInk, 0.04) : Util.alpha(root.cInk, 0.015)
                    }

                    Row {
                      anchors.fill: parent
                      spacing: Style.space(6)

                      Row {
                        width: parent.width - Style.space(44) - Style.space(44) - Style.space(44) - Style.space(18)
                        spacing: Style.space(5)
                        clip: true
                        anchors.verticalCenter: parent.verticalCenter

                        Item { width: Style.space(16); height: 1 }

                        Text {
                          width: Math.min(implicitWidth, Math.max(20, parent.width - Style.space(22) - Style.space(48)))
                          textFormat: Text.PlainText; renderType: Text.NativeRendering
                          text: modelData.name
                          color: root.cMute
                          font.family: Style.font.family
                          font.pixelSize: root.pCaption + 1
                          elide: Text.ElideRight
                          anchors.verticalCenter: parent.verticalCenter
                        }

                        Text {
                          textFormat: Text.PlainText; renderType: Text.NativeRendering
                          text: modelData.pid
                          color: root.cMute
                          opacity: 0.75
                          font.family: Style.font.family
                          font.pixelSize: root.pCaption - 1
                          font.features: ({ "tnum": 1 })
                          anchors.verticalCenter: parent.verticalCenter
                        }
                      }

                      Text {
                        width: Style.space(44)
                        horizontalAlignment: Text.AlignRight
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: Commons.I18n.formatNumber(modelData.cpu, 1) + "%"
                        color: modelData.cpu >= 50 ? root.cBad : (modelData.cpu >= 20 ? root.cWarn : root.cMute)
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption + 1
                        font.features: ({ "tnum": 1 })
                        anchors.verticalCenter: parent.verticalCenter
                      }

                      Text {
                        width: Style.space(44)
                        horizontalAlignment: Text.AlignRight
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: Commons.I18n.formatNumber(modelData.mem, 1) + "%"
                        color: modelData.mem >= 15 ? root.cBad : (modelData.mem >= 8 ? root.cWarn : root.cMute)
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption + 1
                        font.features: ({ "tnum": 1 })
                        anchors.verticalCenter: parent.verticalCenter
                      }

                      KillButton {
                        pid: modelData.pid
                        name: modelData.name
                        confirmLabel: strings.t("confirmKill")
                        rowHovered: chHover.hovered
                        anchors.verticalCenter: parent.verticalCenter
                      }
                    }
                  }
                }
              }
            }
          }

            // Click-outside dismissal backdrop for filter popover
            MouseArea {
              anchors.fill: parent
              visible: root.filterMenuOpen
              z: 10
              onClicked: root.filterMenuOpen = false
            }

            // Compact Filter & Sort dropdown anchored top-right inside list bounds
            Rectangle {
              id: filterPopover
              visible: root.filterMenuOpen
              z: 20
              anchors.top: parent.top
              anchors.right: parent.right
              anchors.topMargin: Style.space(4)
              width: Style.space(184)
              implicitHeight: filterPopCol.implicitHeight + Style.space(16)
              radius: 2
              color: root.cPanel
              border.width: 1
              border.color: root.cLine

              Column {
                id: filterPopCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(8)
                spacing: Style.space(6)
                readonly property var kindCounts: root.filterMenuOpen ? root.procKindCounts() : ({ all: 0, user: 0, system: 0 })

                // Scope section (Processes tab)
                Column {
                  visible: root.taskTab === "procs"
                  width: parent.width
                  spacing: Style.space(2)

                  Text {
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: strings.t("filterScope")
                    color: root.cMute
                    font.family: Style.font.family
                    font.pixelSize: root.pCaption - 1
                  }

                  Repeater {
                    model: [
                      { key: "all", label: strings.t("procAll") },
                      { key: "user", label: strings.t("procUser") },
                      { key: "system", label: strings.t("procSystem") }
                    ]
                    delegate: Rectangle {
                      readonly property bool active: root.procFilterKind === modelData.key
                      readonly property int cnt: filterPopCol.kindCounts[modelData.key] || 0
                      width: parent.width
                      height: Style.space(22)
                      radius: 2
                      color: active ? Util.alpha(root.cAccent, 0.14) : (scopeMouse.containsMouse ? Util.alpha(root.cInk, 0.05) : "transparent")

                      Text {
                        anchors.left: parent.left
                        anchors.leftMargin: Style.space(6)
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: modelData.label
                        color: parent.active ? root.cAccent : root.cInk
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption + 1
                        font.bold: parent.active
                      }

                      Text {
                        anchors.right: parent.right
                        anchors.rightMargin: Style.space(6)
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: String(parent.cnt)
                        color: parent.active ? root.cAccent : root.cMute
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption
                        font.features: ({ "tnum": 1 })
                      }

                      MouseArea {
                        id: scopeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                          root.procFilterKind = modelData.key
                          root.selectedTaskIdx = -1
                          taskListView.contentY = 0
                        }
                      }
                    }
                  }

                  Rectangle { width: parent.width; height: 1; color: root.cLine }
                }

                // Sort section (both Apps & Processes)
                Column {
                  width: parent.width
                  spacing: Style.space(2)

                  Text {
                    textFormat: Text.PlainText; renderType: Text.NativeRendering
                    text: strings.t("filterSort")
                    color: root.cMute
                    font.family: Style.font.family
                    font.pixelSize: root.pCaption - 1
                  }

                  Repeater {
                    model: [
                      { key: "cpu", label: strings.t("colCpu") },
                      { key: "mem", label: strings.t("colMem") },
                      { key: "name", label: strings.t("colName") },
                      { key: "pid", label: strings.t("pidLabel") }
                    ]
                    delegate: Rectangle {
                      readonly property bool active: root.taskSort === modelData.key
                      width: parent.width
                      height: Style.space(22)
                      radius: 2
                      color: active ? Util.alpha(root.cAccent, 0.14) : (sortOptMouse.containsMouse ? Util.alpha(root.cInk, 0.05) : "transparent")

                      Text {
                        anchors.left: parent.left
                        anchors.leftMargin: Style.space(6)
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: modelData.label
                        color: parent.active ? root.cAccent : root.cInk
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption + 1
                        font.bold: parent.active
                      }

                      Text {
                        visible: parent.active
                        anchors.right: parent.right
                        anchors.rightMargin: Style.space(6)
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: root.taskSortAsc ? "↑" : "↓"
                        color: root.cAccent
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption
                      }

                      MouseArea {
                        id: sortOptMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                          root.toggleTaskSort(modelData.key)
                        }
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

                // CPU Block (clickable to switch process list)
                Rectangle {
                  width: Math.floor((parent.width - 1) / 2)
                  height: Math.max(cpuBlkCol.implicitHeight, memBlkCol.implicitHeight) + (root.compactMode ? Style.space(10) : Style.space(16))
                  color: cpuCardArea.containsMouse ? Util.alpha(root.cInk, 0.05) : root.cPanel

                  Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 2
                    color: root.showProcs && root.procTab === "cpu" ? root.cAccent : (cpuCardArea.containsMouse ? Util.alpha(root.cAccent, 0.4) : "transparent")
                  }

                  MouseArea {
                    id: cpuCardArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: if (root.bar) root.bar.showTooltip(parent, strings.t("clickToSortHint"))
                    onExited: if (root.bar) root.bar.hideTooltip(parent)
                    onClicked: root.setProcTab("cpu")
                  }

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
                      Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("cpu"); color: root.showProcs && root.procTab === "cpu" ? root.cAccent : root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.baseline: cpuValTxt.baseline }
                      Item { width: Math.max(0, parent.width - x - cpuValTxt.implicitWidth); height: 1 }
                      Text { id: cpuValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: Commons.I18n.formatNumber(root.cpuPercent, 0) + "%"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle + 1; font.bold: true; font.features: ({ "tnum": 1 }) }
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

                // Memory Block (clickable to switch process list)
                Rectangle {
                  width: parent.width - Math.floor((parent.width - 1) / 2) - 1
                  height: Math.max(cpuBlkCol.implicitHeight, memBlkCol.implicitHeight) + (root.compactMode ? Style.space(10) : Style.space(16))
                  color: memCardArea.containsMouse ? Util.alpha(root.cInk, 0.05) : root.cPanel

                  Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 2
                    color: root.showProcs && root.procTab === "ram" ? root.cAccent : (memCardArea.containsMouse ? Util.alpha(root.cAccent, 0.4) : "transparent")
                  }

                  MouseArea {
                    id: memCardArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: if (root.bar) root.bar.showTooltip(parent, strings.t("clickToSortHint"))
                    onExited: if (root.bar) root.bar.hideTooltip(parent)
                    onClicked: root.setProcTab("ram")
                  }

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
                      Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("mem"); color: root.showProcs && root.procTab === "ram" ? root.cAccent : root.cMute; font.family: Style.font.family; font.pixelSize: root.pBodySmall; anchors.baseline: memValTxt.baseline }
                      Item { width: Math.max(0, parent.width - x - memValTxt.implicitWidth); height: 1 }
                      Text { id: memValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: Commons.I18n.formatNumber(root.memPercent, 0) + "%"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle + 1; font.bold: true; font.features: ({ "tnum": 1 }) }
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
                      Text { id: gpuValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.gpuAvailable ? (Commons.I18n.formatNumber(root.gpuPercent, 0) + "%") : strings.t("unavailable"); color: root.gpuAvailable ? root.cInk : root.cMute; font.family: Style.font.family; font.pixelSize: root.pSubtitle + 1; font.bold: true; font.features: ({ "tnum": 1 }) }
                    }

                    Item {
                      width: parent.width
                      height: Style.space(26)

                      Sparkline {
                        anchors.fill: parent
                        visible: root.gpuAvailable
                        values: root.gpuHistory
                        strokeColor: root.levelColor(root.gpuPercent)
                        maxValue: 100
                      }

                      Text {
                        anchors.centerIn: parent
                        visible: !root.gpuAvailable
                        textFormat: Text.PlainText; renderType: Text.NativeRendering
                        text: strings.t("noGpuSensor")
                        color: root.cMute
                        opacity: 0.72
                        font.family: Style.font.family
                        font.pixelSize: root.pCaption
                      }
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
                      Text { id: dskValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: Commons.I18n.formatNumber(root.diskPercent, 0) + "%"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle + 1; font.bold: true; font.features: ({ "tnum": 1 }) }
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
                          Behavior on width {
                            NumberAnimation { duration: Style.duration(300); easing.type: Easing.OutCubic }
                          }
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

          // Sensors Strip (NVMe & Fan — CPU/GPU temps live in their cards; click to toggle °C/°F)
          Column {
            visible: root.showTemps
            width: parent.width
            spacing: Style.space(6)

            Rectangle { width: parent.width; height: 1; color: root.cLine }

            Item {
              width: parent.width
              height: sensorRow.implicitHeight

              Row {
                id: sensorRow
                width: parent.width

                Row {
                  width: parent.width / 2
                  spacing: Style.space(6)
                  Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.nvmeTempC > 0 ? root.formatTemp(root.nvmeTempC, true) : strings.t("unavailable"); color: root.nvmeTempC > 0 ? root.tempColor(root.nvmeTempC) : root.cMute; font.family: Style.font.family; font.pixelSize: root.pBody; font.bold: true; font.features: ({ "tnum": 1 }) }
                  Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("nvme"); color: sensorArea.containsMouse ? root.cInk : root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; anchors.baseline: parent.children[0].baseline }
                }

                Row {
                  width: parent.width / 2
                  spacing: Style.space(6)
                  Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.fanRpm > 0 ? Commons.I18n.formatNumber(root.fanRpm, 0) : strings.t("unavailable"); color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pBody; font.bold: true; font.features: ({ "tnum": 1 }) }
                  Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("fanRpm"); color: sensorArea.containsMouse ? root.cInk : root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; anchors.baseline: parent.children[0].baseline }
                }
              }

              MouseArea {
                id: sensorArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: if (root.bar) root.bar.showTooltip(parent, strings.t("toggleUnitHint"))
                onExited: if (root.bar) root.bar.hideTooltip(parent)
                onClicked: root.setPref("tempUnit", root.useFahrenheit ? "C" : "F", false)
              }
            }
          }

          // Network Section (click header to toggle Bytes/Bits)
          Column {
            visible: root.showNet
            width: parent.width
            spacing: Style.space(6)

            Rectangle { width: parent.width; height: 1; color: root.cLine }

            Item {
              width: parent.width
              height: netHdrRow.implicitHeight

              Row {
                id: netHdrRow
                width: parent.width
                Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("network") + " · " + root.netIface + (root.localIp !== "-" ? (" · " + root.localIp) : ""); color: netUnitArea.containsMouse ? root.cInk : root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; elide: Text.ElideRight; width: parent.width - netTotals.implicitWidth - Style.space(8) }
                Text { id: netTotals; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "↓ " + root.formatBytes(root.totalRxBytes) + " ↑ " + root.formatBytes(root.totalTxBytes); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
              }

              MouseArea {
                id: netUnitArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: if (root.bar) root.bar.showTooltip(parent, strings.t("toggleUnitHint"))
                onExited: if (root.bar) root.bar.hideTooltip(parent)
                onClicked: root.setPref("netBits", !root.netBits, true)
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(16)

              Column {
                width: (parent.width - Style.space(16)) / 2
                spacing: Style.space(3)
                readonly property real peakRx: root.maxHist(root.dnHistory, 1024)

                Row {
                  width: parent.width
                  Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "↓ " + strings.t("down"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; anchors.baseline: dnValTxt.baseline }
                  Item { width: Math.max(0, parent.width - x - dnValTxt.implicitWidth); height: 1 }
                  Text { id: dnValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.formatFullRate(root.rxBytesPerSec); color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle; font.bold: true; font.features: ({ "tnum": 1 }) }
                }

                Sparkline {
                  width: parent.width
                  height: Style.space(18)
                  values: root.dnHistory
                  strokeColor: root.cOk
                  maxValue: parent.peakRx
                }

                Text {
                  width: parent.width
                  horizontalAlignment: Text.AlignRight
                  textFormat: Text.PlainText; renderType: Text.NativeRendering
                  text: strings.t("peakLabel").arg(root.formatCompactRate(parent.peakRx))
                  color: root.cMute
                  opacity: 0.8
                  font.family: Style.font.family
                  font.pixelSize: root.pCaption - 1
                  font.features: ({ "tnum": 1 })
                }
              }

              Column {
                width: (parent.width - Style.space(16)) / 2
                spacing: Style.space(3)
                readonly property real peakTx: root.maxHist(root.upHistory, 512)

                Row {
                  width: parent.width
                  Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "↑ " + strings.t("up"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption; anchors.baseline: upValTxt.baseline }
                  Item { width: Math.max(0, parent.width - x - upValTxt.implicitWidth); height: 1 }
                  Text { id: upValTxt; textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.formatFullRate(root.txBytesPerSec); color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pSubtitle; font.bold: true; font.features: ({ "tnum": 1 }) }
                }

                Sparkline {
                  width: parent.width
                  height: Style.space(18)
                  values: root.upHistory
                  strokeColor: root.cBad
                  maxValue: parent.peakTx
                }

                Text {
                  width: parent.width
                  horizontalAlignment: Text.AlignRight
                  textFormat: Text.PlainText; renderType: Text.NativeRendering
                  text: strings.t("peakLabel").arg(root.formatCompactRate(parent.peakTx))
                  color: root.cMute
                  opacity: 0.8
                  font.family: Style.font.family
                  font.pixelSize: root.pCaption - 1
                  font.features: ({ "tnum": 1 })
                }
              }
            }
          }

          // Processes Section (click CPU/Memory cards above to switch list)
          Column {
            visible: root.showProcs
            width: parent.width
            spacing: Style.space(5)

            Rectangle { width: parent.width; height: 1; color: root.cLine }

            Row {
              width: parent.width
              Text {
                textFormat: Text.PlainText; renderType: Text.NativeRendering
                text: strings.t("processes") + " · " + (root.procTab === "cpu" ? strings.t("cpu") : strings.t("mem"))
                color: root.cMute
                font.family: Style.font.family
                font.pixelSize: root.pCaption
                anchors.verticalCenter: parent.verticalCenter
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

                    Item {
                      width: parent.width
                      height: Style.space(26)

                      HoverHandler { id: mpHover }

                      // Row hover highlight tying process name to revealed kill button
                      Rectangle {
                        anchors.fill: parent
                        radius: 2
                        color: mpHover.hovered ? Util.alpha(root.cInk, 0.045) : "transparent"
                      }

                      Row {
                        anchors.fill: parent
                        spacing: Style.space(8)

                        Row {
                          width: parent.width - Style.space(76) - Style.space(44) - Style.space(16)
                          spacing: Style.space(6)
                          clip: true
                          anchors.verticalCenter: parent.verticalCenter

                          AppIcon {
                            procName: modelData.name
                            anchors.verticalCenter: parent.verticalCenter
                          }

                          Text {
                            width: Math.min(implicitWidth, Math.max(20, parent.width - Style.space(22) - Style.space(48)))
                            textFormat: Text.PlainText; renderType: Text.NativeRendering
                            text: modelData.name
                            color: root.cInk
                            font.family: Style.font.family
                            font.pixelSize: root.pBodySmall
                            elide: Text.ElideRight
                            anchors.verticalCenter: parent.verticalCenter
                          }

                          Text {
                            textFormat: Text.PlainText; renderType: Text.NativeRendering
                            text: modelData.pid
                            color: root.cMute
                            font.family: Style.font.family
                            font.pixelSize: root.pCaption
                            font.features: ({ "tnum": 1 })
                            anchors.verticalCenter: parent.verticalCenter
                          }
                        }

                        Rectangle {
                          width: Style.space(76)
                          height: Style.space(6)
                          color: root.cLine
                          anchors.verticalCenter: parent.verticalCenter

                          Rectangle {
                            property real pct: root.procTab === "cpu" ? modelData.cpu : modelData.mem
                            width: Math.max(1, parent.width * Math.min(1, pct * (root.procTab === "cpu" ? 0.012 : 0.05)))
                            height: parent.height
                            color: root.cAccent
                            Behavior on width {
                              NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic }
                            }
                          }
                        }

                        // Right-aligned % slot swapped cleanly with KillButton on hover/arm (zero dead margin)
                        Item {
                          width: Style.space(44)
                          height: Style.space(22)
                          anchors.verticalCenter: parent.verticalCenter

                          Text {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !mpHover.hovered && !mpKb.isArmed
                            textFormat: Text.PlainText; renderType: Text.NativeRendering
                            text: Commons.I18n.formatNumber(root.procTab === "cpu" ? modelData.cpu : modelData.mem, 1) + "%"
                            color: root.cInk
                            font.family: Style.font.family
                            font.pixelSize: root.pBodySmall
                            font.features: ({ "tnum": 1 })
                          }

                          KillButton {
                            id: mpKb
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            pid: modelData.pid
                            name: modelData.name
                            rowHovered: mpHover.hovered
                          }
                        }
                      }
                    }
                }
              }
            }
          }
        }

        // Contextual footer keybinding hints (Flow wraps safely on narrow/scaled panels)
        Rectangle { width: parent.width; height: 1; color: root.cLine }

        Flow {
          width: parent.width
          spacing: Style.space(10)

          Row {
            visible: !root.settingsOpen
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "Tab"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pCaption }
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.taskManagerOpen ? strings.t("hintTaskTab") : strings.t("hintTab"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
          }

          Row {
            visible: !root.settingsOpen && !root.taskManagerOpen
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "T"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pCaption }
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("hintTasks"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
          }

          Row {
            visible: !root.settingsOpen
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "Space"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pCaption }
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.paused ? strings.t("hintResume") : strings.t("hintSpace"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
          }

          Row {
            visible: root.taskManagerOpen && !root.settingsOpen
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: "/"; color: root.cInk; font.family: Style.font.family; font.pixelSize: root.pCaption }
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: strings.t("hintSearch"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
          }

          Row {
            visible: root.taskManagerOpen && !root.settingsOpen
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; renderType: Text.NativeRendering; text: root.taskTab === "apps" ? strings.t("hintAppKill") : strings.t("hintForceKill"); color: root.cMute; font.family: Style.font.family; font.pixelSize: root.pCaption }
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
