import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Item {
  id: panelRoot
  implicitWidth: 0
  clip: true

  property var bar: null
  property bool panelOpened: true
  signal closeRequested()

  property var rawNotifications: []
  property bool rawNotificationsLoaded: false
  property bool notificationsComplete: false
  property bool userStateLoaded: false
  property var userState: Model.defaultUserState()
  property string activeFilter: "All"
  property string activeAppFilter: ""
  property string searchQuery: ""
  property var expandedApps: ({})

  // Snapshot of unread keys at the moment panel was opened
  property var unreadAtOpen: ({})

  // Track active text input focus for PanelKeyCatcher
  readonly property bool isInputActive: searchInput.activeFocus || (Window.activeFocusItem && (Window.activeFocusItem instanceof TextInput || Window.activeFocusItem.hasOwnProperty("cursorPosition")))

  // Update only while a timed focus is active; snooze expiry is reconciled on refresh.
  property int currentEpochSec: Math.floor(Date.now() / 1000)
  property int filterEpochSec: currentEpochSec

  readonly property int nextSnoozeExpiry: {
    var next = 0
    for (var key in panelRoot.userState.snoozed) {
      var expiry = Number(panelRoot.userState.snoozed[key])
      if (expiry > panelRoot.filterEpochSec && (!next || expiry < next)) next = expiry
    }
    return next
  }

  Timer {
    id: clockTickTimer
    interval: 1000
    running: panelRoot.panelOpened && panelRoot.dndActive && panelRoot.userState.focusUntil > 0
    repeat: true
    onTriggered: {
      panelRoot.currentEpochSec = Math.floor(Date.now() / 1000)
      // Reconcile focus expiry if past focusUntil
      if (panelRoot.dndActive && panelRoot.userState.focusUntil > 0 && panelRoot.currentEpochSec >= panelRoot.userState.focusUntil) {
        panelRoot.setFocusDuration(-1)
      }

    }
  }

  Timer {
    interval: 30000
    running: panelRoot.panelOpened
    repeat: true
    onTriggered: panelRoot.currentEpochSec = Math.floor(Date.now() / 1000)
  }

  function expireSnoozes() {
    var now = Math.floor(Date.now() / 1000)
    var s = Object.assign({}, panelRoot.userState.snoozed || {})
    var rk = Object.assign({}, panelRoot.userState.readKeys || {})
    var w = Object.assign({}, panelRoot.userState.wokeAt || {})
    var changed = false
    for (var k in s) {
      var until = Number(s[k])
      if (until <= now) {
        w[k] = until
        delete s[k]
        delete rk[k]
        changed = true
      }
    }
    if (!changed) return
    panelRoot.userState.snoozed = s
    panelRoot.userState.readKeys = rk
    panelRoot.userState.wokeAt = w
    panelRoot.userStateChanged()
    panelRoot.saveState()
  }

  Timer {
    id: snoozeExpiryTimer
    running: panelRoot.panelOpened && panelRoot.nextSnoozeExpiry > 0
    interval: Math.min(2147483647, Math.max(1000, (panelRoot.nextSnoozeExpiry - panelRoot.filterEpochSec) * 1000))
    repeat: false
    onTriggered: {
      panelRoot.filterEpochSec = Math.floor(Date.now() / 1000)
      panelRoot.expireSnoozes()
      if (panelRoot.nextSnoozeExpiry > 0) restart()
    }
  }

  // Pending Deletions & Undo System
  property var pendingDeletes: []
  property var pendingDeletesMap: ({})
  property var committedDeletes: ({})
  property string undoMessage: ""
  property bool undoVisible: false
  property string pendingKind: ""      // "", "delete", "clear"
  property string toastKind: ""        // "", "delete", "clear", "mute:<app>", "info"
  property real prevClearedBefore: 0

  // Non-destructive active notifications (filters out pending deletes)
  readonly property var activeNotifications: {
    var out = []
    for (var i = 0; i < panelRoot.rawNotifications.length; i++) {
      var it = panelRoot.rawNotifications[i]
      if (it && it.key &&
          !panelRoot.pendingDeletesMap[it.key] &&
          !panelRoot.committedDeletes[it.key] &&
          !Model.isCleared(panelRoot.userState, it) &&
          !(panelRoot.userState.deletedKeys && panelRoot.userState.deletedKeys[it.key])) {
        out.push(it)
      }
    }
    return out
  }

  // Filtered & grouped items
  readonly property var filteredList: {
    var base = Model.filterNotifications(
      panelRoot.activeNotifications,
      panelRoot.userState,
      panelRoot.activeFilter,
      panelRoot.searchQuery,
      panelRoot.filterEpochSec,
      panelRoot.unreadAtOpen
    )
    if (!panelRoot.activeAppFilter) return base
    var targetApp = String(panelRoot.activeAppFilter).toLowerCase()
    var out = []
    for (var i = 0; i < base.length; i++) {
      if (base[i] && String(base[i].app || "").toLowerCase() === targetApp) {
        out.push(base[i])
      }
    }
    return out
  }

  readonly property var displayList: Model.groupNotifications(filteredList, expandedApps)

  // Dictionary lookup for full notification objects
  property var notifDataByKey: ({})

  // Synchronize ListModel with displayList efficiently
  onDisplayListChanged: {
    var lookup = {}
    var i
    for (i = 0; i < panelRoot.displayList.length; i++) {
      var item = panelRoot.displayList[i]
      if (item && item.key) lookup[item.key] = item
    }
    panelRoot.notifDataByKey = lookup

    // 1. Remove deleted items
    for (var j = notifListModel.count - 1; j >= 0; j--) {
      var k = notifListModel.get(j).key
      if (!lookup[k]) {
        notifListModel.remove(j)
      }
    }

    // 2. Insert or update items in order
    for (i = 0; i < panelRoot.displayList.length; i++) {
      var it = panelRoot.displayList[i]
      if (!it || !it.key) continue

      var rowData = {
        key: String(it.key),
        sectionName: String(it.sectionName || "Today"),
        isRead: Boolean(it.isRead),
        isPinned: Boolean(it.isPinned),
        isSnoozed: Boolean(it.isSnoozed),
        isGroupHeader: Boolean(it.isGroupHeader),
        isGroupChild: Boolean(it.isGroupChild),
        groupExtraCount: Number(it.groupExtraCount || 0),
        groupExpanded: Boolean(it.groupExpanded)
      }

      if (i < notifListModel.count) {
        var currentItem = notifListModel.get(i)
        if (currentItem.key === it.key) {
          // Only update if properties actually changed
          if (currentItem.isRead !== rowData.isRead ||
              currentItem.isPinned !== rowData.isPinned ||
              currentItem.isSnoozed !== rowData.isSnoozed ||
              currentItem.sectionName !== rowData.sectionName ||
              currentItem.isGroupHeader !== rowData.isGroupHeader ||
              currentItem.isGroupChild !== rowData.isGroupChild ||
              currentItem.groupExpanded !== rowData.groupExpanded ||
              currentItem.groupExtraCount !== rowData.groupExtraCount) {
            notifListModel.set(i, rowData)
          }
        } else {
          // Check if item exists further down
          var foundIdx = -1
          for (var f = i + 1; f < notifListModel.count; f++) {
            if (notifListModel.get(f).key === it.key) {
              foundIdx = f
              break
            }
          }
          if (foundIdx !== -1) {
            notifListModel.move(foundIdx, i, 1)
            notifListModel.set(i, rowData)
          } else {
            notifListModel.insert(i, rowData)
          }
        }
      } else {
        notifListModel.append(rowData)
      }
    }
  }

  // Live filter counts (single-pass aggregation)
  readonly property var filterCounts: {
    var all = 0, unread = 0, urgent = 0, messages = 0, pinned = 0, snoozed = 0
    var list = panelRoot.activeNotifications
    var state = panelRoot.userState
    var epoch = panelRoot.filterEpochSec
    var unreadOpen = panelRoot.unreadAtOpen
    for (var i = 0; i < list.length; i++) {
      var it = list[i]
      if (Model.isSnoozed(state, it.key, epoch)) {
        snoozed++
        continue
      }
      if (Model.isMuted(state, it.app)) continue
      if (Model.isPinned(state, it.key)) pinned++
      all++
      if (!Model.isRead(state, it.key) || Boolean(unreadOpen[it.key])) unread++
      if (it.urgency === 2) urgent++
      if (Model.isMessageApp(it)) messages++
    }
    return { all: all, unread: unread, urgent: urgent, messages: messages, pinned: pinned, snoozed: snoozed }
  }

  readonly property int countAll: filterCounts.all
  readonly property int countUnread: filterCounts.unread
  readonly property int countUrgent: filterCounts.urgent
  readonly property int countMessages: filterCounts.messages
  readonly property int countPinned: filterCounts.pinned
  readonly property int countSnoozed: filterCounts.snoozed
  readonly property int countMuted: Object.keys(panelRoot.userState.mutedApps || {}).length

  // Number of clearable (non-pinned) items currently visible
  readonly property int clearableCount: {
    var count = 0
    for (var i = 0; i < panelRoot.filteredList.length; i++) {
      if (!Model.isPinned(panelRoot.userState, panelRoot.filteredList[i].key)) count++
    }
    return count
  }

  readonly property string clearBtnLabel: {
    if (panelRoot.activeFilter === "All" && panelRoot.searchQuery === "" && panelRoot.activeAppFilter === "") {
      return strings.t("clear")
    }
    return strings.t("clearCount").arg(panelRoot.clearableCount)
  }

  readonly property color foreground: Commons.Color.foreground
  readonly property color dimColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.65)
  readonly property color subtleBg: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.055)
  readonly property color subtleBorder: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.12)

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ---------------------------------------------------------------------------
  // AUDIO VOLUME / MUTE & QUICK TOGGLES
  // ---------------------------------------------------------------------------
  readonly property var audioSink: Pipewire.defaultAudioSink
  readonly property bool audioMuted: !!(audioSink && audioSink.audio && audioSink.audio.muted)
  readonly property real audioVolume: (audioSink && audioSink.audio && typeof audioSink.audio.volume === "number") ? audioSink.audio.volume : 0

  PwObjectTracker {
    objects: panelRoot.audioSink ? [panelRoot.audioSink] : []
  }

  function toggleAudioMute() {
    if (!audioSink || !audioSink.audio) return
    audioSink.audio.muted = !audioSink.audio.muted
  }

  function adjustAudioVolume(delta) {
    if (!audioSink || !audioSink.audio) return
    var next = Math.max(0, Math.min(1.0, Number(audioSink.audio.volume || 0) + delta))
    audioSink.audio.volume = next
    if (next > 0 && audioSink.audio.muted) audioSink.audio.muted = false
  }

  function runQuickManage(action) {
    if (action === "toggle-nightlight") {
      Quickshell.execDetached(["omarchy", "toggle", "nightlight"])
    } else if (action === "toggle-idle") {
      Quickshell.execDetached(["omarchy", "toggle", "idle"])
    } else if (action === "snip") {
      panelRoot.closeRequested()
      Quickshell.execDetached(["sh", "-c", "sleep 0.3; exec omarchy capture screenshot smart copy"])
    } else if (action === "clipboard") {
      panelRoot.closeRequested()
      Quickshell.execDetached(["sh", "-c", "sleep 0.2; exec omarchy-shell shell summon omarchy.clipboard"])
    } else {
      Quickshell.execDetached(["python3", panelRoot.manageScript, action])
    }
  }

  // ---------------------------------------------------------------------------
  // MEDIA PREVIEW (MPRIS / YouTube / Music Players)
  // ---------------------------------------------------------------------------
  property string preferredPlayerId: ""
  property real mediaPosition: 0

  readonly property var mprisPlayers: Mpris.players ? Mpris.players.values : []
  readonly property var mediaPlayers: {
    var real = []
    var proxies = []
    for (var i = 0; i < mprisPlayers.length; i++) {
      var p = mprisPlayers[i]
      if (!p || !(p.trackTitle || p.trackArtist)) continue
      var id = String(p.dbusName || p.identity || "")
      if (id.indexOf("playerctld") !== -1) proxies.push(p)
      else real.push(p)
    }
    var list = real.length > 0 ? real : proxies
    list.sort(function(a, b) {
      if (!!a.isPlaying !== !!b.isPlaying) return a.isPlaying ? -1 : 1
      return String(a.identity || "").localeCompare(String(b.identity || ""))
    })
    return list
  }

  readonly property var activeMediaPlayer: {
    var list = mediaPlayers
    if (list.length === 0) return null
    if (preferredPlayerId) {
      for (var i = 0; i < list.length; i++) {
        var pid = String(list[i].dbusName || list[i].identity || "")
        if (pid === preferredPlayerId) return list[i]
      }
    }
    return list[0]
  }

  readonly property bool hasMedia: activeMediaPlayer !== null && !!(activeMediaPlayer.trackTitle || activeMediaPlayer.trackArtist)

  onActiveMediaPlayerChanged: {
    mediaPosition = activeMediaPlayer && activeMediaPlayer.positionSupported ? Number(activeMediaPlayer.position || 0) : 0
  }

  Timer {
    id: mediaProgressTimer
    interval: 1000
    repeat: true
    running: panelRoot.panelOpened && panelRoot.hasMedia && !!panelRoot.activeMediaPlayer.isPlaying && !!panelRoot.activeMediaPlayer.positionSupported && Number(panelRoot.activeMediaPlayer.length || 0) > 0
    triggeredOnStart: true
    onTriggered: {
      if (panelRoot.activeMediaPlayer && panelRoot.activeMediaPlayer.positionSupported) {
        panelRoot.mediaPosition = Number(panelRoot.activeMediaPlayer.position || 0)
      }
    }
  }

  function formatMediaTime(seconds) {
    var s = Math.max(0, Math.floor(Number(seconds) || 0))
    var h = Math.floor(s / 3600)
    var m = Math.floor((s % 3600) / 60)
    var rem = s % 60
    var rStr = rem < 10 ? ("0" + rem) : String(rem)
    if (h > 0) {
      var mStr = m < 10 ? ("0" + m) : String(m)
      return h + ":" + mStr + ":" + rStr
    }
    return m + ":" + rStr
  }

  function toggleMediaPlayback() {
    var p = activeMediaPlayer
    if (!p) return
    if (p.canTogglePlaying) p.togglePlaying()
    else if (p.isPlaying && p.canPause) p.pause()
    else if (!p.isPlaying && p.canPlay) p.play()
  }

  function focusMediaPlayer() {
    var p = activeMediaPlayer
    if (!p) return
    if (p.canRaise) p.raise()
    var appHint = String(p.desktopEntry || p.identity || "").trim()
    var titleHint = String(p.trackTitle || "").trim()
    if (appHint || titleHint) {
      Quickshell.execDetached(["python3", panelRoot.manageScript, "focus-app", "--", appHint, titleHint])
    }
    panelRoot.closeRequested()
  }

  function cycleMediaPlayer() {
    var list = mediaPlayers
    if (list.length < 2) return
    var curId = activeMediaPlayer ? String(activeMediaPlayer.dbusName || activeMediaPlayer.identity || "") : ""
    var idx = 0
    for (var i = 0; i < list.length; i++) {
      if (String(list[i].dbusName || list[i].identity || "") === curId) {
        idx = (i + 1) % list.length
        break
      }
    }
    preferredPlayerId = String(list[idx].dbusName || list[idx].identity || "")
  }

  function markAllRead() {
    var rk = Object.assign({}, panelRoot.userState.readKeys || {})
    var changed = false
    for (var i = 0; i < panelRoot.activeNotifications.length; i++) {
      var k = panelRoot.activeNotifications[i].key
      if (k && !rk[k]) {
        rk[k] = true
        changed = true
      }
    }
    panelRoot.unreadAtOpen = ({})
    if (changed) {
      panelRoot.userState.readKeys = rk
      for (var j = 0; j < notifListModel.count; j++) {
        if (!notifListModel.get(j).isRead) notifListModel.setProperty(j, "isRead", true)
      }
      panelRoot.userStateChanged()
      panelRoot.saveState()
    }
  }

  // ---------------------------------------------------------------------------
  // STATE PERSISTENCE & DEBOUNCING
  // ---------------------------------------------------------------------------
  readonly property string manageScript: decodeURIComponent(Qt.resolvedUrl("manage.py").toString().replace(/^file:\/\//, ""))
  readonly property string stateFilePath: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/omarchy/notifications/user-state.json"
  property string lastSerializedState: ""

  FileView {
    id: userStateFile
    path: panelRoot.stateFilePath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      panelRoot.userStateLoaded = true
      var txt = text()
      if (txt && txt.trim() === panelRoot.lastSerializedState.trim()) {
        return // Ignore reload triggered by our own serialization write
      }
      panelRoot.userState = Model.parseUserState(txt)
      panelRoot.expireSnoozes()
      if (panelRoot.rawNotificationsLoaded) panelRoot.pruneUserState()
    }
    onLoadFailed: {
      panelRoot.userStateLoaded = true
    }
  }

  Timer {
    id: saveStateDebounceTimer
    interval: 150
    repeat: false
    onTriggered: panelRoot.saveStateNow()
  }

  function saveStateNow() {
    saveStateDebounceTimer.stop()
    if (!panelRoot.userStateLoaded) return
    var jsonText = Model.serializeUserState(panelRoot.userState)
    panelRoot.lastSerializedState = jsonText
    userStateFile.setText(jsonText)
  }

  function saveState() {
    saveStateDebounceTimer.restart()
  }

  function pruneUserState() {
    if (!panelRoot.notificationsComplete) return
    var present = {}
    for (var i = 0; i < panelRoot.rawNotifications.length; i++) {
      if (panelRoot.rawNotifications[i] && panelRoot.rawNotifications[i].key) present[panelRoot.rawNotifications[i].key] = true
    }
    var changed = false
    var fields = ["pinned", "snoozed", "wokeAt", "readKeys"]
    for (var fieldIndex = 0; fieldIndex < fields.length; fieldIndex++) {
      var field = fields[fieldIndex]
      var values = panelRoot.userState[field] || {}
      for (var key in values) {
        if (!present[key]) {
          delete values[key]
          changed = true
        }
      }
      panelRoot.userState[field] = values
    }

    // Only drop tombstones whose notification is gone from both files, with a hard safety cap of 2000
    var dk = panelRoot.userState.deletedKeys || {}
    var kept = {}
    var dropped = false
    var keptList = []
    for (var dkKey in dk) {
      if (present[dkKey]) {
        kept[dkKey] = dk[dkKey]
        keptList.push({ k: dkKey, ts: typeof dk[dkKey] === "number" ? dk[dkKey] : 0 })
      } else {
        dropped = true
      }
    }
    if (keptList.length > 2000) {
      keptList.sort(function(a, b) { return a.ts - b.ts })
      kept = {}
      for (var t = keptList.length - 2000; t < keptList.length; t++) {
        kept[keptList[t].k] = dk[keptList[t].k]
      }
      dropped = true
    }
    if (dropped) {
      panelRoot.userState.deletedKeys = kept
      changed = true
    }
    if (changed) {
      panelRoot.userStateChanged()
      panelRoot.saveState()
    }
  }

  // ---------------------------------------------------------------------------
  // VIEWPORT READ TRACKING & SNAPSHOT
  // ---------------------------------------------------------------------------
  Timer {
    id: readTimer
    interval: 800
    running: false
    repeat: false
    onTriggered: panelRoot.markVisibleAsRead()
  }

  function markVisibleAsRead() {
    if (!panelRoot.panelOpened || notifListModel.count === 0) return
    if (!panelRoot.userState.readKeys) panelRoot.userState.readKeys = {}

    var topY = notifListView.contentY
    var bottomY = topY + notifListView.height
    var changed = false

    var startIdx = notifListView.indexAt(Style.space(20), topY + Style.space(10))
    if (startIdx === -1) startIdx = 0

    // Safely iterate through items that are actually visible
    for (var i = startIdx; i < notifListModel.count; i++) {
      var itemDelegate = notifListView.itemAtIndex(i)
      if (!itemDelegate) continue
      var itemTop = itemDelegate.y
      if (itemTop > bottomY) break // Scrolled below viewport

      var it = notifListModel.get(i)
      if (it && it.key) {
        var data = panelRoot.notifDataByKey[it.key]
        var keysToMark = [it.key]
        if (data && data.isGroupHeader && !data.groupExpanded) {
          for (var g = 0; g < panelRoot.filteredList.length; g++) {
            var x = panelRoot.filteredList[g]
            if (x.app === data.app && x.sectionName === data.sectionName) {
              keysToMark.push(x.key)
            }
          }
        }
        for (var q = 0; q < keysToMark.length; q++) {
          if (!panelRoot.userState.readKeys[keysToMark[q]]) {
            panelRoot.userState.readKeys[keysToMark[q]] = true
            changed = true
          }
        }
        if (!it.isRead) notifListModel.setProperty(i, "isRead", true)
      }
    }

    if (changed) {
      panelRoot.userStateChanged()
      panelRoot.saveState()
    }
  }

  onPanelOpenedChanged: {
    if (panelOpened) {
      var nowSec = Math.floor(Date.now() / 1000)
      panelRoot.currentEpochSec = nowSec
      panelRoot.filterEpochSec = nowSec
      panelRoot.expireSnoozes()
      // 1. Take snapshot of currently unread items so Unread chip doesn't vanish while open
      var unreadMap = {}
      for (var i = 0; i < panelRoot.rawNotifications.length; i++) {
        var k = panelRoot.rawNotifications[i].key
        if (k && !Model.isRead(panelRoot.userState, k)) {
          unreadMap[k] = true
        }
      }
      panelRoot.unreadAtOpen = unreadMap
      readTimer.restart()
      notifListView.currentIndex = 0
    } else {
      // Commit any pending deletions when panel closes
      panelRoot.commitPendingDeletes()
      if (saveStateDebounceTimer.running) panelRoot.saveStateNow()
      focusMenuOverlay.visible = false
      mutedAppsOverlay.visible = false
      panelRoot.activeFilter = "All"
      panelRoot.activeAppFilter = ""
      panelRoot.searchQuery = ""
      searchInput.text = ""
      panelRoot.expandedApps = ({})
    }
  }

  onRawNotificationsChanged: {
    panelRoot.rawNotificationsLoaded = true
    panelRoot.pruneUserState()
    if (panelOpened) {
      // Add any newly arrived unread notifications to snapshot so they don't vanish immediately
      for (var i = 0; i < panelRoot.rawNotifications.length; i++) {
        var k = panelRoot.rawNotifications[i].key
        if (k && !Model.isRead(panelRoot.userState, k) && !panelRoot.unreadAtOpen[k]) {
          panelRoot.unreadAtOpen[k] = true
        }
      }
      readTimer.restart()
    }
  }

  // ---------------------------------------------------------------------------
  // CARD ACTIONS, DISMISSAL & REAL UNDO
  // ---------------------------------------------------------------------------
  function dismissItem(key) {
    if (!key) return
    var target = null
    for (var i = 0; i < panelRoot.rawNotifications.length; i++) {
      if (panelRoot.rawNotifications[i].key === key) {
        target = panelRoot.rawNotifications[i]
        break
      }
    }
    if (!target) return

    var newDeletes = panelRoot.pendingDeletes.slice()
    if (newDeletes.indexOf(key) < 0) {
      newDeletes.push(key)
    }
    panelRoot.pendingDeletes = newDeletes

    var newMap = Object.assign({}, panelRoot.pendingDeletesMap)
    newMap[key] = target
    panelRoot.pendingDeletesMap = newMap

    panelRoot.undoMessage = strings.tn("notificationsDismissed", newDeletes.length).arg(newDeletes.length)
    if (panelRoot.pendingKind !== "clear") panelRoot.pendingKind = "delete"
    panelRoot.toastKind = panelRoot.pendingKind
    panelRoot.undoVisible = true
    undoTimer.restart()
  }

  function dismissGroup(app, sectionName) {
    if (!app) return
    var toDismiss = []
    for (var i = 0; i < panelRoot.filteredList.length; i++) {
      var it = panelRoot.filteredList[i]
      if (it && it.key && it.app === app && it.sectionName === sectionName && !Model.isPinned(panelRoot.userState, it.key)) {
        toDismiss.push(it)
      }
    }
    if (toDismiss.length === 0) return

    var newDeletes = panelRoot.pendingDeletes.slice()
    var newMap = Object.assign({}, panelRoot.pendingDeletesMap)
    for (var j = 0; j < toDismiss.length; j++) {
      var item = toDismiss[j]
      if (newDeletes.indexOf(item.key) < 0) newDeletes.push(item.key)
      newMap[item.key] = item
    }
    panelRoot.pendingDeletes = newDeletes
    panelRoot.pendingDeletesMap = newMap

    panelRoot.undoMessage = strings.tn("notificationsDismissed", newDeletes.length).arg(newDeletes.length)
    if (panelRoot.pendingKind !== "clear") panelRoot.pendingKind = "delete"
    panelRoot.toastKind = panelRoot.pendingKind
    panelRoot.undoVisible = true
    undoTimer.restart()
  }

  function clearVisibleNonPinned() {
    var toClear = []
    for (var i = 0; i < panelRoot.filteredList.length; i++) {
      var it = panelRoot.filteredList[i]
      if (it && it.key && !Model.isPinned(panelRoot.userState, it.key)) {
        toClear.push(it)
      }
    }

    if (toClear.length === 0) return

    var newDeletes = panelRoot.pendingDeletes.slice()
    var newMap = Object.assign({}, panelRoot.pendingDeletesMap)

    for (var j = 0; j < toClear.length; j++) {
      var item = toClear[j]
      if (newDeletes.indexOf(item.key) < 0) {
        newDeletes.push(item.key)
      }
      newMap[item.key] = item
    }

    panelRoot.pendingDeletes = newDeletes
    panelRoot.pendingDeletesMap = newMap

    var hasPinned = Object.keys(panelRoot.userState.pinned || {}).length > 0
    var hasSnoozed = Object.keys(panelRoot.userState.snoozed || {}).length > 0
    var isClearAll = (panelRoot.activeFilter === "All" && panelRoot.searchQuery === "" && panelRoot.activeAppFilter === "" &&
                      !hasPinned && !hasSnoozed && panelRoot.countMuted === 0)
    if (isClearAll) {
      panelRoot.prevClearedBefore = Number(panelRoot.userState.clearedBefore || 0)
      panelRoot.userState.clearedBefore = Math.floor(Date.now() / 1000)
      panelRoot.userStateChanged()
      panelRoot.saveState()
    }

    panelRoot.undoMessage = strings.tn("notificationsCleared", toClear.length).arg(toClear.length)
    panelRoot.pendingKind = isClearAll ? "clear" : "delete"
    panelRoot.toastKind = panelRoot.pendingKind
    panelRoot.undoVisible = true
    undoTimer.restart()
  }

  function commitPendingDeletes() {
    if (panelRoot.pendingDeletes.length === 0) {
      panelRoot.undoVisible = false
      panelRoot.pendingKind = ""
      panelRoot.toastKind = ""
      return
    }
    var keys = panelRoot.pendingDeletes.slice()
    var isClearAll = (panelRoot.pendingKind === "clear")
    var nowSec = Math.floor(Date.now() / 1000)
    var committed = Object.assign({}, panelRoot.committedDeletes)
    var deleted = Object.assign({}, panelRoot.userState.deletedKeys || {})
    for (var i = 0; i < keys.length; i++) {
      committed[keys[i]] = true
      deleted[keys[i]] = nowSec
    }
    panelRoot.committedDeletes = committed
    panelRoot.userState.deletedKeys = deleted
    if (isClearAll) {
      panelRoot.userState.clearedBefore = Math.max(Number(panelRoot.userState.clearedBefore || 0), nowSec)
    }
    panelRoot.userStateChanged()
    panelRoot.saveStateNow()

    if (isClearAll) {
      Quickshell.execDetached(["python3", panelRoot.manageScript, "clear"])
    } else {
      Quickshell.execDetached(["python3", panelRoot.manageScript, "delete-keys", "--"].concat(keys))
    }
    panelRoot.pendingDeletes = []
    panelRoot.pendingDeletesMap = ({})
    panelRoot.undoVisible = false
    panelRoot.pendingKind = ""
    panelRoot.toastKind = ""
    undoTimer.stop()
  }

  function performUndo() {
    var keepPending = false
    if (panelRoot.toastKind === "clear") {
      panelRoot.userState.clearedBefore = panelRoot.prevClearedBefore
      panelRoot.userStateChanged()
      panelRoot.saveState()
      panelRoot.pendingDeletes = []
      panelRoot.pendingDeletesMap = ({})
      panelRoot.pendingKind = ""
    } else if (panelRoot.toastKind.indexOf("mute:") === 0) {
      panelRoot.unmuteApp(panelRoot.toastKind.slice(5))
      keepPending = panelRoot.pendingDeletes.length > 0
    } else if (panelRoot.toastKind === "delete") {
      panelRoot.pendingDeletes = []
      panelRoot.pendingDeletesMap = ({})
      panelRoot.pendingKind = ""
    }
    panelRoot.toastKind = ""
    undoTimer.stop()
    if (keepPending) {
      var n = panelRoot.pendingDeletes.length
      panelRoot.undoMessage = panelRoot.pendingKind === "clear"
        ? strings.tn("notificationsCleared", n).arg(n)
        : strings.tn("notificationsDismissed", n).arg(n)
      panelRoot.toastKind = panelRoot.pendingKind || "delete"
      panelRoot.undoVisible = true
      undoTimer.restart()
    } else {
      panelRoot.undoVisible = false
    }
  }

  Timer {
    id: undoTimer
    interval: 5000
    repeat: false
    onTriggered: panelRoot.commitPendingDeletes()
  }

  function togglePin(key) {
    if (!key) return
    var p = Object.assign({}, panelRoot.userState.pinned)
    if (p[key]) delete p[key]
    else p[key] = true
    panelRoot.userState.pinned = p
    panelRoot.userStateChanged()
    panelRoot.saveState()
  }

  function snoozeItem(key, seconds) {
    if (!key) return
    var s = Object.assign({}, panelRoot.userState.snoozed)
    s[key] = Math.floor(Date.now() / 1000) + seconds
    panelRoot.userState.snoozed = s
    panelRoot.userStateChanged()
    panelRoot.saveState()
  }

  function wakeItem(key) {
    if (!key) return
    var s = Object.assign({}, panelRoot.userState.snoozed)
    delete s[key]
    panelRoot.userState.snoozed = s
    if (panelRoot.userState.readKeys) delete panelRoot.userState.readKeys[key]
    panelRoot.userStateChanged()
    panelRoot.saveState()
  }

  function muteApp(app) {
    if (!app || app === "System") return
    var m = Object.assign({}, panelRoot.userState.mutedApps)
    m[app] = true
    panelRoot.userState.mutedApps = m
    panelRoot.userStateChanged()
    panelRoot.saveState()

    panelRoot.undoMessage = strings.t("mutedApp").arg(app)
    panelRoot.toastKind = "mute:" + app
    panelRoot.undoVisible = true
    undoTimer.restart()
  }

  function unmuteApp(app) {
    if (!app) return
    var m = Object.assign({}, panelRoot.userState.mutedApps)
    delete m[app]
    panelRoot.userState.mutedApps = m
    if (Object.keys(m).length === 0) {
      mutedAppsOverlay.visible = false
    }
    panelRoot.userStateChanged()
    panelRoot.saveState()
  }

  function toggleGroup(app) {
    if (!app) return
    var ex = Object.assign({}, panelRoot.expandedApps)
    ex[app] = !ex[app]
    panelRoot.expandedApps = ex
  }

  function triggerAction(key, actionId) {
    Quickshell.execDetached(["python3", panelRoot.manageScript, "run-action", "--", key, actionId])
  }

  // ---------------------------------------------------------------------------
  // FOCUS (DO NOT DISTURB) MANAGEMENT
  // ---------------------------------------------------------------------------
  property bool dndActive: false

  function toggleFocus() {
    if (panelRoot.dndActive) {
      panelRoot.setFocusDuration(-1)
    } else {
      panelRoot.setFocusDuration(0)
    }
  }

  function setFocusPreset(sec) {
    if (sec === -2) {
      var rem = Math.max(60, Model.getTomorrowSec() - Math.floor(Date.now() / 1000))
      panelRoot.setFocusDuration(rem, "tomorrow")
    } else {
      panelRoot.setFocusDuration(sec, String(sec))
    }
  }

  function setFocusDuration(seconds, presetKey) {
    focusMenuOverlay.visible = false
    var now = Math.floor(Date.now() / 1000)

    if (seconds > 0) {
      panelRoot.userState.focusUntil = now + seconds
      panelRoot.userState.focusPreset = presetKey || String(seconds)
    } else if (seconds === 0) {
      panelRoot.userState.focusUntil = 0
      panelRoot.userState.focusPreset = "0"
    } else {
      panelRoot.userState.focusUntil = 0
      panelRoot.userState.focusPreset = ""
    }

    panelRoot.userStateChanged()
    panelRoot.saveState()

    Quickshell.execDetached(["python3", panelRoot.manageScript, "set-focus", "--", String(seconds)])
  }

  function formatExpiryClock(epochSec) {
    if (!epochSec || epochSec <= 0) return ""
    return Qt.formatTime(new Date(epochSec * 1000), Locale.ShortFormat)
  }

  function formatRemainingDetailed(epochSec) {
    if (!epochSec || epochSec <= 0) return ""
    var diff = epochSec - panelRoot.currentEpochSec
    if (diff <= 0) return strings.t("expired")
    var mins = Math.ceil(diff / 60)
    if (mins < 60) return strings.t("minsLeft").arg(mins)
    var hrs = Math.floor(mins / 60)
    var remM = mins % 60
    return remM > 0 ? strings.t("hoursMinsLeft").arg(hrs).arg(remM) : strings.t("hoursLeft").arg(hrs)
  }

  readonly property string focusStatusText: {
    if (!panelRoot.dndActive) return strings.t("focus")
    if (panelRoot.userState.focusUntil > 0) {
      var remaining = Math.max(0, panelRoot.userState.focusUntil - panelRoot.currentEpochSec)
      if (remaining <= 0) return strings.t("focus")
      var mins = Math.ceil(remaining / 60)
      if (mins < 60) return mins + "m"
      var hrs = Math.floor(mins / 60)
      var remMins = mins % 60
      return remMins > 0 ? (hrs + "h " + remMins + "m") : (hrs + "h")
    }
    return strings.t("focusOn")
  }

  // ---------------------------------------------------------------------------
  // ROOT-LEVEL OVERLAY POSITIONING (FOCUS MENU & MUTED APPS)
  // ---------------------------------------------------------------------------
  property real focusMenuX: 0
  property real focusMenuY: 0
  property real mutedAppsX: 0
  property real mutedAppsY: 0

  function openFocusMenu() {
    mutedAppsOverlay.visible = false
    var pt = focusBtn.mapToItem(panelRoot, 0, focusBtn.height + Style.space(6))
    var boxW = Style.space(220)
    panelRoot.focusMenuX = Math.max(Style.space(8), Math.min(panelRoot.width - boxW - Style.space(8), pt.x + focusBtn.width - boxW))
    panelRoot.focusMenuY = pt.y
    focusMenuOverlay.visible = true
  }

  function openMutedApps() {
    focusMenuOverlay.visible = false
    var pt = mutedAppsBtn.mapToItem(panelRoot, 0, mutedAppsBtn.height + Style.space(6))
    var boxW = Style.space(240)
    panelRoot.mutedAppsX = Math.max(Style.space(8), Math.min(panelRoot.width - boxW - Style.space(8), pt.x + mutedAppsBtn.width - boxW))
    panelRoot.mutedAppsY = pt.y
    mutedAppsOverlay.visible = true
  }

  // ---------------------------------------------------------------------------
  // KEYBOARD NAVIGATION (Connected from PanelKeyCatcher)
  // ---------------------------------------------------------------------------
  property bool gPending: false

  Timer {
    id: gTimer
    interval: 500
    repeat: false
    onTriggered: panelRoot.gPending = false
  }

  function nextMatch() {
    if (notifListModel.count === 0) return
    var next = (notifListView.currentIndex + 1) % notifListModel.count
    notifListView.currentIndex = next
    notifListView.positionViewAtIndex(next, ListView.Contain)
  }

  function prevMatch() {
    if (notifListModel.count === 0) return
    var prev = (notifListView.currentIndex - 1 + notifListModel.count) % notifListModel.count
    notifListView.currentIndex = prev
    notifListView.positionViewAtIndex(prev, ListView.Contain)
  }

  function jumpToFirst() {
    if (notifListModel.count > 0) {
      notifListView.currentIndex = 0
      notifListView.positionViewAtIndex(0, ListView.Beginning)
    }
  }

  function jumpToLast() {
    if (notifListModel.count > 0) {
      notifListView.currentIndex = notifListModel.count - 1
      notifListView.positionViewAtIndex(notifListModel.count - 1, ListView.End)
    }
  }

  function scrollPage(delta) {
    if (notifListModel.count === 0) return
    var target = Math.max(0, Math.min(notifListModel.count - 1, notifListView.currentIndex + delta))
    notifListView.currentIndex = target
    notifListView.positionViewAtIndex(target, ListView.Contain)
  }

  function enterSearch() {
    searchInput.forceActiveFocus()
    searchInput.cursorPosition = searchInput.text.length
  }

  function submitSearch() {
    panelRoot.forceActiveFocus()
  }

  function clearSearch() {
    searchInput.text = ""
    panelRoot.searchQuery = ""
    panelRoot.forceActiveFocus()
  }

  function moveCursor(dx, dy) {
    if (dy > 0) {
      notifListView.incrementCurrentIndex()
    } else if (dy < 0) {
      notifListView.decrementCurrentIndex()
    }
    notifListView.positionViewAtIndex(notifListView.currentIndex, ListView.Contain)
  }

  function activateSelected() {
    var cur = notifListView.itemAtIndex(notifListView.currentIndex)
    if (cur && typeof cur.runFirstButton === "function") {
      cur.runFirstButton()
    }
  }

  function deleteSelected() {
    var idx = notifListView.currentIndex
    if (idx < 0 || idx >= notifListModel.count) return
    var it = notifListModel.get(idx)
    if (it && it.key) {
      panelRoot.dismissItem(it.key)
    }
  }

  function cycleFilter(delta) {
    var order = ["All", "Unread", "Urgent", "Messages", "Pinned", "Snoozed"]
    var idx = order.indexOf(panelRoot.activeFilter)
    if (idx < 0) idx = 0
    panelRoot.activeFilter = order[(idx + delta + order.length) % order.length]
  }

  function handleTextKey(text, modifiers) {
    if (modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) {
      if (modifiers & Qt.ControlModifier) {
        if (text === "\u0004" || text === "d") panelRoot.scrollPage(5)
        else if (text === "\u0015" || text === "u") panelRoot.scrollPage(-5)
      }
      return
    }
    if (text !== "g") panelRoot.gPending = false
    if (text === "/") {
      panelRoot.enterSearch()
    } else if (text === "[") {
      panelRoot.cycleFilter(-1)
    } else if (text === "]") {
      panelRoot.cycleFilter(1)
    } else if (text === "n") {
      panelRoot.nextMatch()
    } else if (text === "N") {
      panelRoot.prevMatch()
    } else if (text === "q") {
      panelRoot.closeRequested()
    } else if (text === "d") {
      panelRoot.deleteSelected()
    } else if (text === "p") {
      var idxP = notifListView.currentIndex
      if (idxP >= 0 && idxP < notifListModel.count) {
        var itP = notifListModel.get(idxP)
        if (itP && itP.key) panelRoot.togglePin(itP.key)
      }
    } else if (text === "s") {
      var idxS = notifListView.currentIndex
      if (idxS >= 0 && idxS < notifListModel.count) {
        var itS = notifListModel.get(idxS)
        if (itS && itS.key) {
          if (itS.isSnoozed) panelRoot.wakeItem(itS.key)
          else panelRoot.snoozeItem(itS.key, 3600)
        }
      }
    } else if (text === "u") {
      if (panelRoot.undoVisible) panelRoot.performUndo()
    } else if (text === "m") {
      panelRoot.markAllRead()
    } else if (text === "c") {
      var curCopy = notifListView.itemAtIndex(notifListView.currentIndex)
      if (curCopy && typeof curCopy.copyPrimaryText === "function") {
        var copied = curCopy.copyPrimaryText()
        if (copied && panelRoot.pendingDeletes.length === 0 && !panelRoot.undoVisible) {
          panelRoot.undoMessage = strings.t("copiedText")
          panelRoot.toastKind = "info"
          panelRoot.undoVisible = true
          undoTimer.restart()
        }
      }
    } else if (text === "o") {
      var curOpen = notifListView.itemAtIndex(notifListView.currentIndex)
      if (curOpen && typeof curOpen.openPrimaryLink === "function") {
        curOpen.openPrimaryLink()
      }
    } else if (text === "a") {
      var idxA = notifListView.currentIndex
      if (idxA >= 0 && idxA < notifListModel.count) {
        var itA = notifListModel.get(idxA)
        var fullA = itA && itA.key ? panelRoot.notifDataByKey[itA.key] : null
        if (fullA && fullA.app) panelRoot.toggleGroup(fullA.app)
      }
    } else if (text === " ") {
      if (panelRoot.hasMedia) panelRoot.toggleMediaPlayback()
    } else if (text === "g") {
      if (panelRoot.gPending) {
        panelRoot.jumpToFirst()
        panelRoot.gPending = false
      } else {
        panelRoot.gPending = true
        gTimer.restart()
      }
    } else if (text === "G") {
      panelRoot.jumpToLast()
    }
  }

  // ===========================================================================
  // MAIN PANEL LAYOUT
  // ===========================================================================
  ColumnLayout {
    anchors.fill: parent
    spacing: Style.space(12)

    // ==================== SECTION 1: HEADER ====================
    RowLayout {
      id: headerRow
      Layout.fillWidth: true
      Layout.maximumWidth: panelRoot.width
      spacing: Style.space(6)

      Item {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: 0
        implicitWidth: 0
        implicitHeight: titleColumn.implicitHeight

        Column {
          id: titleColumn
          width: parent.width
          spacing: Style.space(2)

          Text {
            textFormat: Text.PlainText
            text: strings.t("title")
            font.family: Style.font.family
            font.pixelSize: Math.max(16, Style.font.title)
            font.bold: true
            color: panelRoot.foreground
          }

          Text {
            textFormat: Text.PlainText
            text: panelRoot.countUnread > 0 ? (panelRoot.countUnread + " " + strings.t("unread")) : strings.t("allCaughtUp")
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            color: panelRoot.dimColor
            width: parent.width
            elide: Text.ElideRight
          }
        }
        }

      // Muted Apps Button (Shown if any apps are muted)
      Rectangle {
        id: mutedAppsBtn
        visible: panelRoot.countMuted > 0
        Layout.preferredWidth: Style.space(32)
        Layout.preferredHeight: Style.space(32)
        radius: Style.space(8)
        scale: mutedBtnMouse.pressed ? 0.95 : (mutedBtnMouse.containsMouse ? 1.02 : 1.0)
        Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }

        color: mutedBtnMouse.pressed
          ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.25)
          : (mutedBtnMouse.containsMouse ? Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.14) : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.08))
        border.color: panelRoot.subtleBorder
        border.width: 1

        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "\uf1f6"
          font.family: Style.font.family
          font.pixelSize: Style.space(12)
          color: Commons.Color.urgent
        }

        Rectangle {
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.topMargin: -Style.space(4)
          anchors.rightMargin: -Style.space(4)
          width: Math.max(Style.space(14), mutedBadgeText.implicitWidth + Style.space(6))
          height: width
          radius: width / 2
          color: Commons.Color.urgent
          Text {
            id: mutedBadgeText
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: String(panelRoot.countMuted)
            font.family: Style.font.family
            font.pixelSize: Style.space(9)
            font.bold: true
            color: Commons.Color.background
          }
        }

        MouseArea {
          id: mutedBtnMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: panelRoot.openMutedApps()
        }
      }

      // Focus (DND) Button
      Rectangle {
        id: focusBtn
        Layout.minimumWidth: implicitWidth
        height: Style.space(32)
        implicitWidth: focusRow.implicitWidth + Style.space(20)
        radius: Style.space(8)

        scale: (focusMouse.pressed || focusChevronMouse.pressed)
          ? 0.95
          : (focusMouse.containsMouse || focusChevronMouse.containsMouse ? 1.02 : 1.0)
        Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }

        color: (focusMouse.pressed || focusChevronMouse.pressed)
          ? (panelRoot.dndActive ? Qt.darker(Commons.Color.urgent, 1.25) : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.22))
          : (panelRoot.dndActive
             ? Commons.Color.urgent
             : ((focusMouse.containsMouse || focusChevronMouse.containsMouse)
                ? Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.16)
                : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.08)))

        border.color: panelRoot.dndActive
          ? Commons.Color.urgent
          : ((focusMouse.containsMouse || focusChevronMouse.containsMouse)
             ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.5)
             : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.20))
        border.width: 1

        Behavior on color { ColorAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }
        Behavior on border.color { ColorAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }

        RowLayout {
          id: focusRow
          anchors.fill: parent
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(8)
          spacing: Style.space(6)

          Item {
            Layout.fillHeight: true
            implicitWidth: focusMainRow.implicitWidth

            Row {
              id: focusMainRow
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: panelRoot.dndActive ? "\uf1f6" : "\uf0f3"
                font.family: Style.font.family
                font.pixelSize: Style.space(12)
                color: panelRoot.dndActive ? Commons.Color.background : Commons.Color.accent
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                        text: panelRoot.focusStatusText
                font.family: Style.font.family
                font.pixelSize: Math.max(12, Style.font.caption)
                font.bold: true
                color: panelRoot.dndActive ? Commons.Color.background : panelRoot.foreground
              }
            }

            MouseArea {
              id: focusMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: panelRoot.toggleFocus()
            }
          }

          // Small divider
          Rectangle {
            width: 1
            height: Style.space(14)
            color: panelRoot.dndActive ? Qt.rgba(0, 0, 0, 0.25) : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.22)
            Layout.alignment: Qt.AlignVCenter
          }

          // Chevron button to open duration menu
          Item {
            Layout.fillHeight: true
            implicitWidth: Style.space(14)

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: focusMenuOverlay.visible ? "\uf0d8" : "\uf0d7"
              font.family: Style.font.family
              font.pixelSize: Style.space(10)
              color: panelRoot.dndActive ? Commons.Color.background : (focusChevronMouse.containsMouse ? Commons.Color.accent : panelRoot.dimColor)
            }

            MouseArea {
              id: focusChevronMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                if (focusMenuOverlay.visible) focusMenuOverlay.visible = false
                else panelRoot.openFocusMenu()
              }
            }
          }
        }
      }

      // Mark All Read Button (Shown when there are unread notifications)
      Rectangle {
        id: markReadBtn
        visible: panelRoot.countUnread > 0
        Layout.preferredWidth: Style.space(32)
        Layout.preferredHeight: Style.space(32)
        radius: Style.space(8)
        scale: markReadMouse.pressed ? 0.95 : (markReadMouse.containsMouse ? 1.02 : 1.0)
        Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }

        color: markReadMouse.pressed
          ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
          : (markReadMouse.containsMouse ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.16) : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.08))
        border.color: markReadMouse.containsMouse
          ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.5)
          : panelRoot.subtleBorder
        border.width: 1

        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "\u{F012D}"
          font.family: Style.font.family
          font.pixelSize: Style.space(13)
          color: markReadMouse.containsMouse ? Commons.Color.accent : panelRoot.dimColor
        }

        MouseArea {
          id: markReadMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: panelRoot.markAllRead()
          onEntered: if (panelRoot.bar) panelRoot.bar.showTooltip(markReadBtn, strings.t("markAllRead"))
          onExited: if (panelRoot.bar) panelRoot.bar.hideTooltip(markReadBtn)
        }
      }

      // Clear All / Clear Shown Button
      Rectangle {
        id: clearBtn
        Layout.minimumWidth: implicitWidth
        visible: panelRoot.clearableCount > 0
        height: Style.space(32)
        implicitWidth: clearRow.implicitWidth + Style.space(16)
        radius: Style.space(8)

        scale: clearMouse.pressed ? 0.95 : (clearMouse.containsMouse ? 1.02 : 1.0)
        Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }

        color: clearMouse.pressed
          ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.35)
          : (clearMouse.containsMouse
             ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.22)
             : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.08))
        border.color: clearMouse.containsMouse
          ? Commons.Color.urgent
          : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.20)
        border.width: 1

        Behavior on color { ColorAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }
        Behavior on border.color { ColorAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }

        Row {
          id: clearRow
          anchors.centerIn: parent
          spacing: Style.space(6)

          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: "\uf2ed"
            font.family: Style.font.family
            font.pixelSize: Style.space(12)
            color: clearMouse.containsMouse ? Commons.Color.urgent : panelRoot.dimColor
          }

          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: panelRoot.clearBtnLabel
            font.family: Style.font.family
            font.pixelSize: Math.max(12, Style.font.caption)
            font.bold: true
            color: clearMouse.containsMouse ? Commons.Color.urgent : panelRoot.foreground
          }
        }

        MouseArea {
          id: clearMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: panelRoot.clearVisibleNonPinned()
        }
      }
    }

    // ==================== SECTION 1.5: MEDIA / MUSIC PREVIEW ====================
    Rectangle {
      id: mediaCard
      visible: panelRoot.hasMedia
      Layout.fillWidth: true
      implicitHeight: mediaCardCol.implicitHeight + Style.space(16)
      radius: Style.space(10)
      color: mediaCardMouse.containsMouse
        ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.12)
        : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.07)
      border.color: panelRoot.activeMediaPlayer && panelRoot.activeMediaPlayer.isPlaying
        ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.38)
        : panelRoot.subtleBorder
      border.width: 1

      MouseArea {
        id: mediaCardMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: panelRoot.focusMediaPlayer()
        onWheel: function(wheel) {
          if (wheel.angleDelta.y > 0) panelRoot.adjustAudioVolume(0.05)
          else if (wheel.angleDelta.y < 0) panelRoot.adjustAudioVolume(-0.05)
        }
      }

      ColumnLayout {
        id: mediaCardCol
        anchors.fill: parent
        anchors.margins: Style.space(8)
        spacing: Style.space(8)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(10)

          // Album / YouTube thumbnail
          Rectangle {
            Layout.preferredWidth: Style.space(48)
            Layout.preferredHeight: Style.space(48)
            radius: Style.space(6)
            clip: true
            color: Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.08)
            border.color: panelRoot.subtleBorder
            border.width: 1

            SizedImage {
              anchors.fill: parent
              crop: true
              url: panelRoot.activeMediaPlayer && panelRoot.activeMediaPlayer.trackArtUrl ? String(panelRoot.activeMediaPlayer.trackArtUrl) : ""
              visible: url !== ""
            }

            Text {
              anchors.centerIn: parent
              visible: !panelRoot.activeMediaPlayer || !panelRoot.activeMediaPlayer.trackArtUrl
              textFormat: Text.PlainText
              text: "󰝚"
              font.family: Style.font.family
              font.pixelSize: Style.space(20)
              color: Commons.Color.accent
            }
          }

          // Track metadata
          ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Style.space(2)

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(6)

              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: panelRoot.activeMediaPlayer ? String(panelRoot.activeMediaPlayer.trackTitle || strings.t("nowPlaying")) : ""
                font.family: Style.font.family
                font.pixelSize: Math.max(12, Style.font.body)
                font.bold: true
                color: panelRoot.foreground
                elide: Text.ElideRight
              }

              // Player source / switcher badge
              Rectangle {
                visible: panelRoot.activeMediaPlayer !== null
                height: Style.space(18)
                implicitWidth: sourceBadgeRow.implicitWidth + Style.space(10)
                radius: height / 2
                color: panelRoot.mediaPlayers.length > 1 && sourceSwitchMouse.containsMouse
                  ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
                  : Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.09)

                Row {
                  id: sourceBadgeRow
                  anchors.centerIn: parent
                  spacing: Style.space(4)

                  Text {
                    textFormat: Text.PlainText
                    text: panelRoot.activeMediaPlayer ? String(panelRoot.activeMediaPlayer.identity || panelRoot.activeMediaPlayer.desktopEntry || "Media") : ""
                    font.family: Style.font.family
                    font.pixelSize: Style.space(9)
                    font.bold: true
                    color: panelRoot.mediaPlayers.length > 1 ? Commons.Color.accent : panelRoot.dimColor
                  }

                  Text {
                    visible: panelRoot.mediaPlayers.length > 1
                    textFormat: Text.PlainText
                    text: "⇄"
                    font.family: Style.font.family
                    font.pixelSize: Style.space(9)
                    color: Commons.Color.accent
                  }
                }

                MouseArea {
                  id: sourceSwitchMouse
                  anchors.fill: parent
                  enabled: panelRoot.mediaPlayers.length > 1
                  hoverEnabled: panelRoot.mediaPlayers.length > 1
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: panelRoot.cycleMediaPlayer()
                }
              }
            }

            Text {
              Layout.fillWidth: true
              visible: text !== ""
              textFormat: Text.PlainText
              text: panelRoot.activeMediaPlayer ? String(panelRoot.activeMediaPlayer.trackArtist || panelRoot.activeMediaPlayer.trackAlbum || "") : ""
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              color: panelRoot.dimColor
              elide: Text.ElideRight
            }

            // Transport controls
            RowLayout {
              Layout.fillWidth: true
              Layout.topMargin: Style.space(2)
              spacing: Style.space(4)

              // Previous
              Rectangle {
                width: Style.space(26)
                height: Style.space(24)
                radius: Style.space(5)
                readonly property bool canAct: !!panelRoot.activeMediaPlayer && !!panelRoot.activeMediaPlayer.canGoPrevious
                opacity: canAct ? 1.0 : 0.35
                color: prevMouse.containsMouse && canAct ? Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.14) : "transparent"

                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: "󰒮"
                  font.family: Style.font.family
                  font.pixelSize: Style.space(13)
                  color: panelRoot.foreground
                }

                MouseArea {
                  id: prevMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: parent.canAct
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: if (panelRoot.activeMediaPlayer) panelRoot.activeMediaPlayer.previous()
                }
              }

              // Play / Pause
              Rectangle {
                width: Style.space(30)
                height: Style.space(24)
                radius: Style.space(5)
                readonly property bool canAct: !!panelRoot.activeMediaPlayer && (!!panelRoot.activeMediaPlayer.canTogglePlaying || !!panelRoot.activeMediaPlayer.canPlay || !!panelRoot.activeMediaPlayer.canPause)
                opacity: canAct ? 1.0 : 0.35
                color: playMouse.containsMouse && canAct
                  ? Commons.Color.accent
                  : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)

                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: panelRoot.activeMediaPlayer && panelRoot.activeMediaPlayer.isPlaying ? "󰏤" : "󰐊"
                  font.family: Style.font.family
                  font.pixelSize: Style.space(13)
                  color: playMouse.containsMouse && parent.canAct ? Commons.Color.background : Commons.Color.accent
                }

                MouseArea {
                  id: playMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: parent.canAct
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: panelRoot.toggleMediaPlayback()
                }
              }

              // Next
              Rectangle {
                width: Style.space(26)
                height: Style.space(24)
                radius: Style.space(5)
                readonly property bool canAct: !!panelRoot.activeMediaPlayer && !!panelRoot.activeMediaPlayer.canGoNext
                opacity: canAct ? 1.0 : 0.35
                color: nextMouse.containsMouse && canAct ? Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.14) : "transparent"

                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: "󰒭"
                  font.family: Style.font.family
                  font.pixelSize: Style.space(13)
                  color: panelRoot.foreground
                }

                MouseArea {
                  id: nextMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: parent.canAct
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: if (panelRoot.activeMediaPlayer) panelRoot.activeMediaPlayer.next()
                }
              }

              Item { Layout.fillWidth: true }

              // Volume / Mute toggle on Music Card
              Rectangle {
                visible: panelRoot.audioSink !== null
                width: Style.space(26)
                height: Style.space(24)
                radius: Style.space(5)
                color: muteMediaMouse.containsMouse ? Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.14) : "transparent"

                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: panelRoot.audioMuted ? "󰝟" : "󰕾"
                  font.family: Style.font.family
                  font.pixelSize: Style.space(13)
                  color: panelRoot.audioMuted ? Commons.Color.urgent : panelRoot.dimColor
                }

                MouseArea {
                  id: muteMediaMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: panelRoot.toggleAudioMute()
                }
              }

              Text {
                visible: !!panelRoot.activeMediaPlayer && !!panelRoot.activeMediaPlayer.positionSupported && Number(panelRoot.activeMediaPlayer.length || 0) > 0
                textFormat: Text.PlainText
                text: panelRoot.activeMediaPlayer
                  ? (panelRoot.formatMediaTime(panelRoot.mediaPosition) + " / " + panelRoot.formatMediaTime(panelRoot.activeMediaPlayer.length))
                  : ""
                font.family: Style.font.family
                font.pixelSize: Style.space(10)
                color: panelRoot.dimColor
              }
            }
          }
        }

        // Seekable progress bar (when track length is reported)
        Rectangle {
          id: mediaSeekTrack
          visible: !!panelRoot.activeMediaPlayer && !!panelRoot.activeMediaPlayer.positionSupported && Number(panelRoot.activeMediaPlayer.length || 0) > 0
          Layout.fillWidth: true
          height: Style.space(4)
          radius: height / 2
          color: Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.14)

          readonly property real progressRatio: {
            var len = panelRoot.activeMediaPlayer ? Number(panelRoot.activeMediaPlayer.length || 0) : 0
            if (len <= 0) return 0
            return Math.max(0, Math.min(1, panelRoot.mediaPosition / len))
          }

          Rectangle {
            width: parent.width * parent.progressRatio
            height: parent.height
            radius: parent.radius
            color: Commons.Color.accent
          }

          MouseArea {
            anchors.fill: parent
            anchors.topMargin: -Style.space(4)
            anchors.bottomMargin: -Style.space(4)
            enabled: !!panelRoot.activeMediaPlayer && !!panelRoot.activeMediaPlayer.canSeek && Number(panelRoot.activeMediaPlayer.length || 0) > 0
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onPositionChanged: function(mouse) {
              if (!pressed || !panelRoot.activeMediaPlayer) return
              var len = Number(panelRoot.activeMediaPlayer.length || 0)
              if (len <= 0 || width <= 0) return
              var t = Math.max(0, Math.min(1, mouse.x / width)) * len
              panelRoot.activeMediaPlayer.position = t
              panelRoot.mediaPosition = t
            }
            onClicked: function(mouse) {
              if (!panelRoot.activeMediaPlayer || !panelRoot.activeMediaPlayer.canSeek) return
              var len = Number(panelRoot.activeMediaPlayer.length || 0)
              if (len <= 0 || width <= 0) return
              var ratio = Math.max(0, Math.min(1, mouse.x / width))
              var targetPos = ratio * len
              panelRoot.activeMediaPlayer.position = targetPos
              panelRoot.mediaPosition = targetPos
            }
          }
        }
      }
    }

    // ==================== SECTION 2: SEARCH FIELD ====================
    Rectangle {
      Layout.fillWidth: true
      height: Style.space(34)
      radius: Style.space(8)
      color: panelRoot.subtleBg
      border.color: searchInput.activeFocus ? Commons.Color.accent : panelRoot.subtleBorder
      border.width: 1

      RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: "\uf002"
          font.family: Style.font.family
          font.pixelSize: Style.space(12)
          color: panelRoot.dimColor
        }

        TextInput {
          id: searchInput
          Layout.fillWidth: true
          color: panelRoot.foreground
          font.family: Style.font.family
          font.pixelSize: Math.max(12, Style.font.body)
          clip: true
          activeFocusOnTab: false
          onTextChanged: {
            panelRoot.searchQuery = text
            if (notifListModel.count > 0) {
              notifListView.currentIndex = 0
            }
          }

          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Down || (event.key === Qt.Key_N && (event.modifiers & Qt.ControlModifier)) || (event.key === Qt.Key_J && (event.modifiers & Qt.ControlModifier)) || (event.key === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier))) {
              panelRoot.nextMatch()
              event.accepted = true
            } else if (event.key === Qt.Key_Up || (event.key === Qt.Key_P && (event.modifiers & Qt.ControlModifier)) || (event.key === Qt.Key_K && (event.modifiers & Qt.ControlModifier)) || event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
              panelRoot.prevMatch()
              event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              panelRoot.submitSearch()
              event.accepted = true
            } else if (event.key === Qt.Key_Escape) {
              panelRoot.clearSearch()
              event.accepted = true
            }
          }

          Text {
            anchors.fill: parent
            visible: !searchInput.text && !searchInput.activeFocus
            textFormat: Text.PlainText
            text: strings.t("searchPlaceholder")
            font: searchInput.font
            color: panelRoot.dimColor
          }
        }

        // Match count badge
        Item {
          visible: panelRoot.searchQuery.trim().length > 0
          implicitWidth: matchCountText.implicitWidth + Style.space(8)
          height: parent.height

          Text {
            id: matchCountText
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: strings.tn("searchMatches", notifListModel.count).arg(notifListModel.count)
            font.family: Style.font.family
            font.pixelSize: Style.space(11)
            color: panelRoot.dimColor
          }
        }

        // Clear Search Button
        Rectangle {
          visible: searchInput.text !== ""
          width: Style.space(18)
          height: Style.space(18)
          radius: width / 2
          color: clearSearchMouse.containsMouse ? Qt.rgba(foreground.r, foreground.g, foreground.b, 0.15) : "transparent"

          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "\uf00d"
            font.family: Style.font.family
            font.pixelSize: Style.space(10)
            color: panelRoot.dimColor
          }

          MouseArea {
            id: clearSearchMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              panelRoot.clearSearch()
            }
          }
        }
      }
    }

    // ==================== SECTION 3: FILTER CHIPS ====================
    Flickable {
      id: chipFlick
      Layout.fillWidth: true
      Layout.preferredWidth: 0
      implicitWidth: 0
      height: Style.space(28)
      contentWidth: chipRow.implicitWidth
      contentHeight: height
      boundsBehavior: Flickable.StopAtBounds
      clip: true
      flickableDirection: Flickable.HorizontalFlick

      WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: function(event) {
          var d = event.angleDelta.x !== 0 ? event.angleDelta.x : event.angleDelta.y
          chipFlick.contentX = Math.max(0, Math.min(Math.max(0, chipFlick.contentWidth - chipFlick.width), chipFlick.contentX - d))
        }
      }

      Row {
        id: chipRow
        spacing: Style.space(8)

        // Active App Filter Chip (when filtering by clicking an app name)
        Rectangle {
          visible: panelRoot.activeAppFilter !== ""
          height: Style.space(26)
          implicitWidth: appFilterRow.implicitWidth + Style.space(14)
          radius: height / 2
          color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
          border.color: Commons.Color.accent
          border.width: 1

          Row {
            id: appFilterRow
            anchors.centerIn: parent
            spacing: Style.space(5)

            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: panelRoot.activeAppFilter
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: Commons.Color.accent
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "\uf00d"
              font.family: Style.font.family
              font.pixelSize: Style.space(9)
              color: Commons.Color.accent
            }
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: panelRoot.activeAppFilter = ""
          }
        }

        Repeater {
          model: [
            { id: "All", name: strings.t("filterAll"), count: panelRoot.countAll },
            { id: "Unread", name: strings.t("filterUnread"), count: panelRoot.countUnread },
            { id: "Urgent", name: strings.t("filterUrgent"), count: panelRoot.countUrgent },
            { id: "Messages", name: strings.t("filterMessages"), count: panelRoot.countMessages },
            { id: "Pinned", name: strings.t("filterPinned"), count: panelRoot.countPinned },
            { id: "Snoozed", name: strings.t("filterSnoozed"), count: panelRoot.countSnoozed }
          ]

          Rectangle {
            height: Style.space(26)
            implicitWidth: chipInnerRow.implicitWidth + Style.space(16)
            radius: height / 2
            color: panelRoot.activeFilter === modelData.id
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
              : (chipMouse.containsMouse ? Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.1) : panelRoot.subtleBg)
            border.color: panelRoot.activeFilter === modelData.id ? Commons.Color.accent : panelRoot.subtleBorder
            border.width: 1

            Row {
              id: chipInnerRow
              anchors.centerIn: parent
              spacing: Style.space(5)

              Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: modelData.name
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
                color: panelRoot.activeFilter === modelData.id ? Commons.Color.accent : panelRoot.foreground
              }

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: countTxt.implicitWidth + Style.space(6)
                height: Style.space(15)
                radius: height / 2
                color: panelRoot.activeFilter === modelData.id ? Commons.Color.accent : Qt.rgba(foreground.r, foreground.g, foreground.b, 0.12)

                Text {
                  id: countTxt
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: String(modelData.count)
                  font.family: Style.font.family
                  font.pixelSize: Style.space(9)
                  font.bold: true
                  color: panelRoot.activeFilter === modelData.id ? Commons.Color.background : panelRoot.foreground
                }
              }
            }

            MouseArea {
              id: chipMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                panelRoot.activeFilter = modelData.id
                panelRoot.forceActiveFocus()
              }
            }
          }
        }
      }
    }

    // ==================== SECTION 4: HIGH-PERFORMANCE LISTVIEW ====================
    Item {
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.maximumWidth: panelRoot.width

      // Empty State
      Column {
        anchors.centerIn: parent
        visible: notifListModel.count === 0
        spacing: Style.space(6)

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          textFormat: Text.PlainText
          text: strings.t("noNotifications")
          font.family: Style.font.family
          font.pixelSize: Math.max(14, Style.font.body)
          font.bold: true
          color: panelRoot.foreground
        }

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          textFormat: Text.PlainText
          text: strings.t("allCaughtUpDesc")
          font.family: Style.font.family
          font.pixelSize: Math.max(12, Style.font.caption)
          color: panelRoot.dimColor
        }
      }

      // Synchronized ListModel
      ListModel {
        id: notifListModel
      }

      ListView {
        id: notifListView
        anchors.fill: parent
        model: notifListModel
        clip: true
        spacing: Style.space(10)
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        onMovementEnded: readTimer.restart()
        onContentYChanged: readTimer.restart()

        section.property: "sectionName"
        section.delegate: Item {
          width: notifListView.width
          height: Style.space(26)

          Text {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: section === "Needs attention" ? strings.t("sectionNeedsAttention")
                : (section === "Today" ? strings.t("sectionToday")
                : (section === "Earlier" ? strings.t("sectionEarlier") : section))
            font.family: Style.font.family
            font.pixelSize: Math.max(12, Style.font.caption)
            font.bold: true
            color: section === "Needs attention" ? Commons.Color.urgent : panelRoot.dimColor
          }
        }

        delegate: NotificationCard {
          id: cardDelegate

          width: notifListView.width
          notificationData: panelRoot.notifDataByKey[model.key] || ({})
          isRead: model.isRead
          isPinned: model.isPinned
          isSnoozed: model.isSnoozed
          isGroupHeader: model.isGroupHeader
          isGroupChild: model.isGroupChild
          groupExtraCount: model.groupExtraCount
          groupExpanded: model.groupExpanded
          nowSec: panelRoot.currentEpochSec
          onSelectRequested: {
            notifListView.currentIndex = index
            panelRoot.forceActiveFocus()
          }

          onDismissed: function(k) { panelRoot.dismissItem(k) }
          onDismissGroupRequested: function(app, sec) { panelRoot.dismissGroup(app, sec) }
          onActionTriggered: function(k, actId) { panelRoot.triggerAction(k, actId) }
          onSnoozeRequested: function(k, sec) { panelRoot.snoozeItem(k, sec) }
          onWakeRequested: function(k) { panelRoot.wakeItem(k) }
          onPinToggled: function(k) { panelRoot.togglePin(k) }
          onMuteAppRequested: function(app) { panelRoot.muteApp(app) }
          onGroupToggleRequested: function(app) { panelRoot.toggleGroup(app) }
          onAppFilterRequested: function(app) {
            panelRoot.activeAppFilter = (panelRoot.activeAppFilter === app) ? "" : app
          }
        }
      }
    }

    // ==================== SECTION 4.5: QUICK TOGGLES ====================
    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(6)

      Repeater {
        model: [
          { icon: "󰖔", label: strings.t("nightLight"), action: "toggle-nightlight" },
          { icon: "󰅶", label: strings.t("keepAwake"), action: "toggle-idle" },
          { icon: "󰄀", label: strings.t("snip"), action: "snip" },
          { icon: "󰅌", label: strings.t("clipboard"), action: "clipboard" }
        ]

        Rectangle {
          id: qtBtn
          required property var modelData
          Layout.fillWidth: true
          height: Style.space(30)
          radius: Style.space(7)
          scale: qtMouse.pressed ? 0.96 : 1.0
          Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }
          color: qtMouse.pressed
            ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.24)
            : (qtMouse.containsMouse ? Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.12) : panelRoot.subtleBg)
          border.color: qtMouse.containsMouse ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.45) : panelRoot.subtleBorder
          border.width: 1

          Row {
            anchors.centerIn: parent
            spacing: Style.space(5)

            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: qtBtn.modelData.icon
              font.family: Style.font.family
              font.pixelSize: Style.space(12)
              color: qtMouse.containsMouse ? Commons.Color.accent : panelRoot.dimColor
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: qtBtn.modelData.label
              font.family: Style.font.family
              font.pixelSize: Style.space(10)
              font.bold: true
              color: qtMouse.containsMouse ? panelRoot.foreground : panelRoot.dimColor
            }
          }

          MouseArea {
            id: qtMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: panelRoot.runQuickManage(qtBtn.modelData.action)
          }
        }
      }
    }

    // ==================== SECTION 5: UNDO TOAST ====================
    Rectangle {
      id: undoToast
      Layout.fillWidth: true
      height: Style.space(38)
      opacity: panelRoot.undoVisible ? 1 : 0
      visible: opacity > 0
      radius: Style.space(8)
      color: Commons.Color.popups.background
      border.color: Commons.Color.accent
      border.width: 1

      Behavior on opacity {
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }

      RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Style.space(12)
        anchors.rightMargin: Style.space(12)

        Text {
          textFormat: Text.PlainText
          text: panelRoot.undoMessage
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
          color: panelRoot.foreground
        }

        Item { Layout.fillWidth: true }

        Rectangle {
          visible: panelRoot.toastKind !== "info" && panelRoot.toastKind !== ""
          height: Style.space(24)
          implicitWidth: undoLabel.implicitWidth + Style.space(16)
          radius: Style.space(4)
          color: undoMouse.containsMouse ? Commons.Color.accent : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)

          Text {
            id: undoLabel
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("undo")
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
            color: undoMouse.containsMouse ? Commons.Color.background : Commons.Color.accent
          }

          MouseArea {
            id: undoMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: panelRoot.performUndo()
          }
        }
      }
    }
  }

  // ===========================================================================
  // ROOT-LEVEL OVERLAY 1: FOCUS DURATION MENU
  // ===========================================================================
  Item {
    id: focusMenuOverlay
    anchors.fill: parent
    z: 2000
    visible: false

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.AllButtons
      onClicked: focusMenuOverlay.visible = false
    }

    Rectangle {
      id: focusMenuBox
      x: panelRoot.focusMenuX
      y: panelRoot.focusMenuY
      width: Style.space(220)
      height: focusCol.implicitHeight + Style.space(16)
      radius: Math.max(8, Style.cornerRadius)
      color: Commons.Color.popups.background
      border.color: Commons.Color.popups.border
      border.width: 1

      Column {
        id: focusCol
        anchors.fill: parent
        anchors.margins: Style.space(8)
        spacing: Style.space(6)

        // Current Active Focus Status Card
        Rectangle {
          visible: panelRoot.dndActive
          width: parent.width
          height: Style.space(42)
          radius: Style.space(6)
          color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.15)
          border.color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.35)
          border.width: 1

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(8)
            spacing: Style.space(8)

            Text {
              textFormat: Text.PlainText
              text: "\uf1f6"
              font.family: Style.font.family
              font.pixelSize: Style.space(14)
              color: Commons.Color.urgent
            }

            Column {
              Layout.fillWidth: true
              spacing: 1

              Text {
                textFormat: Text.PlainText
                text: panelRoot.userState.focusUntil > 0 ? strings.t("focusActive") : strings.t("focusIndefinite")
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
                color: panelRoot.foreground
              }

              Text {
                textFormat: Text.PlainText
                text: panelRoot.userState.focusUntil > 0
                  ? (panelRoot.formatRemainingDetailed(panelRoot.userState.focusUntil) + " • " + strings.t("untilClock").arg(panelRoot.formatExpiryClock(panelRoot.userState.focusUntil)))
                  : strings.t("focusMutedUntilOff")
                font.family: Style.font.family
                font.pixelSize: Style.font.caption - 2
                color: Commons.Color.urgent
                elide: Text.ElideRight
              }
            }
          }
        }

        // Duration Options List
        Repeater {
          model: [
            { label: strings.t("for30Mins"), sec: 1800 },
            { label: strings.t("for1Hour"), sec: 3600 },
            { label: strings.t("untilTomorrow"), sec: -2 },
            { label: strings.t("untilTurnedOff"), sec: 0 }
          ]

          Rectangle {
            width: parent.width
            height: Style.space(28)
            radius: Style.space(5)
            scale: fOptMouse.pressed ? 0.96 : 1.0
            Behavior on scale { NumberAnimation { duration: Style.duration(60) } }

            readonly property bool isCurrentChoice: panelRoot.dndActive
              && panelRoot.userState.focusPreset === (modelData.sec === -2 ? "tomorrow" : String(modelData.sec))

            color: fOptMouse.pressed
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.3)
              : (fOptMouse.containsMouse
                 ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.16)
                 : (isCurrentChoice ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.10) : "transparent"))

            RowLayout {
              anchors.fill: parent
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(8)
              spacing: Style.space(6)

              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: modelData.label
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: isCurrentChoice
                color: isCurrentChoice ? Commons.Color.accent : (fOptMouse.containsMouse ? Commons.Color.accent : panelRoot.foreground)
              }

              Text {
                visible: isCurrentChoice
                textFormat: Text.PlainText
                text: "\uf00c"
                font.family: Style.font.family
                font.pixelSize: Style.font.caption - 1
                color: Commons.Color.accent
              }
            }

            MouseArea {
              id: fOptMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: panelRoot.setFocusPreset(modelData.sec)
            }
          }
        }

        // Divider
        Rectangle {
          visible: panelRoot.dndActive
          width: parent.width
          height: 1
          color: panelRoot.subtleBorder
        }

        // Turn Off Focus Button
        Rectangle {
          visible: panelRoot.dndActive
          width: parent.width
          height: Style.space(28)
          radius: Style.space(5)
          scale: turnOffMouse.pressed ? 0.96 : 1.0
          Behavior on scale { NumberAnimation { duration: Style.duration(60) } }
          color: turnOffMouse.pressed
            ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.3)
            : (turnOffMouse.containsMouse ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.18) : "transparent")

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(8)
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: "\uf011"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              color: Commons.Color.urgent
            }

            Text {
              Layout.fillWidth: true
              textFormat: Text.PlainText
              text: strings.t("turnOffFocus")
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: Commons.Color.urgent
            }
          }

          MouseArea {
            id: turnOffMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: panelRoot.setFocusDuration(-1)
          }
        }
      }
    }
  }

  // ===========================================================================
  // ROOT-LEVEL OVERLAY 2: MUTED APPS POPUP
  // ===========================================================================
  Item {
    id: mutedAppsOverlay
    anchors.fill: parent
    z: 2000
    visible: false

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.AllButtons
      onClicked: mutedAppsOverlay.visible = false
    }

    Rectangle {
      id: mutedAppsBox
      x: panelRoot.mutedAppsX
      y: panelRoot.mutedAppsY
      width: Style.space(240)
      height: mutedCol.implicitHeight + Style.space(16)
      radius: Math.max(8, Style.cornerRadius)
      color: Commons.Color.popups.background
      border.color: Commons.Color.popups.border
      border.width: 1

      Column {
        id: mutedCol
        anchors.fill: parent
        anchors.margins: Style.space(8)
        spacing: Style.space(6)

        Text {
          textFormat: Text.PlainText
          text: strings.t("mutedApps")
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
          color: panelRoot.foreground
        }

        Repeater {
          model: Object.keys(panelRoot.userState.mutedApps || {})

          Rectangle {
            width: parent.width
            height: Style.space(28)
            radius: Style.space(4)
            color: Qt.rgba(panelRoot.foreground.r, panelRoot.foreground.g, panelRoot.foreground.b, 0.06)

            RowLayout {
              anchors.fill: parent
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(8)

              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: String(modelData)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                color: panelRoot.foreground
                elide: Text.ElideRight
              }

              Rectangle {
                height: Style.space(20)
                implicitWidth: unmuteLabel.implicitWidth + Style.space(12)
                radius: Style.space(3)
                color: unmuteMouse.containsMouse ? Commons.Color.accent : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.18)

                Text {
                  id: unmuteLabel
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: strings.t("unmute")
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  font.bold: true
                  color: unmuteMouse.containsMouse ? Commons.Color.background : Commons.Color.accent
                }

                MouseArea {
                  id: unmuteMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    var appName = String(modelData)
                    panelRoot.unmuteApp(appName)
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
