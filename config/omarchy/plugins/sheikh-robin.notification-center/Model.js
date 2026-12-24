// Model.js: Data normalization, regex helpers, state management, and section grouping for Notification Center

.pragma library

// -----------------------------------------------------------------------------
// 1. REGEX HELPERS: VERIFICATION CODES & URLS
// -----------------------------------------------------------------------------

function extractVerificationCode(summary, body) {
  var text = (summary || "") + " " + (body || "")
  if (!text.trim()) return ""

  // Require word boundaries and a code-ish noun to avoid false positives
  var m1 = text.match(/\b(?:code|otp|passcode|pin)\b[^0-9\n]{0,25}\b(?:G-)?([0-9]{3}[- ]?[0-9]{3}|[0-9]{4,8})\b/i)
  if (m1 && m1[1]) return m1[1].replace(/[- ]/g, "")

  var m2 = text.match(/\b(?:G-)?([0-9]{3}[- ]?[0-9]{3}|[0-9]{4,8})\b[^0-9\n]{0,25}\b(?:is your |is the )?(?:verification |security |login |confirmation )?(?:code|otp|passcode|pin)\b/i)
  if (m2 && m2[1]) return m2[1].replace(/[- ]/g, "")

  return ""
}

function sanitizeUrl(url) {
  if (!url || typeof url !== "string") return ""
  var t = url.trim()
  if (/[\s<>"'{}|\\^`\u0000-\u001f]/.test(t)) return ""
  t = t.replace(/[.,;:!?]+$/, "")
  while (t.slice(-1) === ")" &&
         (t.match(/\)/g) || []).length > (t.match(/\(/g) || []).length) {
    t = t.slice(0, -1)
  }
  var m = t.match(/^https?:\/\/([^\/?#]+)(?:[\/?#].*)?$/i)
  if (!m) return ""
  // host[:port] only: rejects user@host spoofing
  if (!/^(?:localhost|(?:\d{1,3}\.){3}\d{1,3}|[a-z0-9\u00a1-\uffff-]+(?:\.[a-z0-9\u00a1-\uffff-]+)+)(?::\d{1,5})?$/i.test(m[1])) return ""
  return t
}

function extractUrl(summary, body) {
  var text = (summary || "") + " " + (body || "")
  if (!text.trim()) return ""
  var m = text.match(/\bhttps?:\/\/[^\s<>"'{}|\\^`]+/i)
  if (m && m[0]) {
    return sanitizeUrl(m[0])
  }
  return ""
}

// -----------------------------------------------------------------------------
// 2. PARSING & ACTIONS NORMALIZATION
// -----------------------------------------------------------------------------

function parseListChecked(text) {
  if (!text || typeof text !== "string") return { ok: true, list: [] }
  var t = text.trim()
  if (!t || t === "[]") return { ok: true, list: [] }
  try {
    var p = JSON.parse(t)
    return Array.isArray(p) ? { ok: true, list: p } : { ok: false, list: [] }
  } catch (e) {
    return { ok: false, list: [] }
  }
}

function parseList(text) {
  return parseListChecked(text).list
}

function isPlainObject(v) {
  return !!v && typeof v === "object" && !Array.isArray(v)
}

function isSystemApp(app) {
  var norm = String(app || "").trim().toLowerCase()
  return norm === "" || norm === "system" || norm === "notify-send"
}

function parseActions(raw, t) {
  var list = []
  if (!raw) return list
  var defaultActionLabel = t ? t("action") : "Action"

  var acts = raw.actions || raw.actionList
  if (acts && typeof acts.count === "number") {
    for (var m = 0; m < acts.count; m++) {
      var itm = acts.get(m)
      if (itm && (itm.id || itm.label)) {
        list.push({
          id: String(itm.id || itm.key || m),
          label: String(itm.label || itm.text || itm.id || defaultActionLabel),
          argv: itm.argv || null
        })
      }
    }
    return list
  }

  if (Array.isArray(acts)) {
    if (acts.length > 0 && typeof acts[0] === "object") {
      for (var i = 0; i < acts.length; i++) {
        if (acts[i] && (acts[i].id || acts[i].label)) {
          list.push({
            id: String(acts[i].id || acts[i].key || i),
            label: String(acts[i].label || acts[i].text || acts[i].id || defaultActionLabel),
            argv: acts[i].argv || null
          })
        }
      }
    } else if (acts.length >= 2 && typeof acts[0] === "string") {
      for (var j = 0; j < acts.length; j += 2) {
        list.push({
          id: String(acts[j]),
          label: String(acts[j + 1] || acts[j]),
          argv: null
        })
      }
    }
  }

  if (list.length === 0 && raw.execActions) {
    try {
      var ea = typeof raw.execActions === "string" ? JSON.parse(raw.execActions) : raw.execActions
      if (Array.isArray(ea)) {
        for (var k = 0; k < ea.length; k++) {
          if (ea[k] && ea[k].label) {
            list.push({
              id: "exec_" + k,
              label: String(ea[k].label),
              argv: ea[k].argv || null
            })
          }
        }
      }
    } catch(e) {}
  }

  if (list.length === 0 && raw.execArgv && raw.execArgv.length > 2) {
    list.push({
      id: "default",
      label: t ? t("open") : "Open",
      argv: raw.execArgv
    })
  }

  return list
}

function isMessageApp(item) {
  if (!item) return false
  var app = (item.app || "").toLowerCase()
  var messagingApps = ["telegram", "slack", "discord", "signal", "whatsapp", "messages", "sms", "element", "matrix", "chat", "zulip", "thunderbird"]
  for (var j = 0; j < messagingApps.length; j++) {
    if (app.indexOf(messagingApps[j]) >= 0) return true
  }
  return false
}

function getCardActions(item, t) {
  if (!item) {
    return { direct: [], more: [], total: 0 }
  }

  var all = []
  var seenLabels = {}

  // 1. Smart Verification Code action
  var code = extractVerificationCode(item.summary, item.body)
  if (code) {
    var codeLabel = t ? t("copyCode", { code: code }) : ("Copy " + code)
    var codeAction = { id: "smart_copy_code", label: codeLabel, kind: "code", value: code }
    all.push(codeAction)
    seenLabels[codeAction.label] = true
  }

  // 2. Smart URL action
  var url = extractUrl(item.summary, item.body) || sanitizeUrl(item.link)
  if (url) {
    var hostMatch = url.match(/^https?:\/\/([^\/?#]+)/i)
    var host = hostMatch ? hostMatch[1] : ""
    var urlLabel = host ? (t ? t("openApp", { app: host }) : ("Open " + host)) : (t ? t("openLink") : "Open link")
    var urlAction = { id: "smart_open_url", label: urlLabel, kind: "url", value: url, host: host }
    all.push(urlAction)
    seenLabels[urlAction.label] = true
  }

  // 3. Real notification actions (only executable ones with argv, default, or exec_)
  var realActions = parseActions(item, t)
  for (var i = 0; i < realActions.length; i++) {
    var act = realActions[i]
    if (!act.argv && act.id !== "default" && String(act.id).indexOf("exec_") !== 0) continue
    if (!seenLabels[act.label]) {
      all.push(act)
      seenLabels[act.label] = true
    }
  }

  // 4. Default App focus action if no actions and has valid app
  var appName = (item.app || "").trim()
  if (all.length === 0 && !isSystemApp(appName)) {
    var appLabel = t ? t("openApp", { app: appName }) : ("Open " + appName)
    var appAction = { id: "default_open_app", label: appLabel, kind: "app", value: appName }
    all.push(appAction)
    seenLabels[appAction.label] = true
  }

  // Split into up to 2 direct buttons, and the rest into more menu
  var direct = []
  var more = []
  if (all.length <= 2) {
    direct = all
  } else {
    direct = all.slice(0, 2)
    more = all.slice(2)
  }

  return {
    direct: direct,
    more: more,
    total: all.length,
    code: code,
    url: url
  }
}

function extractImagePreview(raw) {
  if (!raw || typeof raw !== "object") return ""

  var rawImage = String(raw.image || (raw.hints && (raw.hints["image-path"] || raw.hints["image_path"])) || "").trim()
  if (rawImage) {
    if (/^image:\/\/qsimage\/[0-9]+\/[0-9]+$/.test(rawImage)) return rawImage
    if (/^file:\/\/\//i.test(rawImage)) return rawImage
    if (rawImage.charAt(0) === "/") return "file://" + rawImage
  }

  // Fallback for persisted history items where Store.js clears raw.image:
  // look for a local screenshot/image file path in execActions, execArgv, or body.
  // Strip http(s)/file/scheme URLs first so URLs like https://example.com/a.png never become file:////example.com/a.png
  var sources = [raw.execActions, raw.execArgv, raw.body, raw.rawBody]
  for (var i = 0; i < sources.length; i++) {
    var src = sources[i]
    if (!src) continue
    var text = typeof src === "string" ? src : JSON.stringify(src)
    var cleaned = text.replace(/\b[a-z][a-z0-9+.-]*:\/\/[^\s"'<>|\\]+/gi, " ")
    var m = cleaned.match(/(?:^|[\s"'<>|(\[,])(\/(?!\/)[^\s"'<>|\\]+\.(?:png|jpe?g|webp|gif|avif))(?=$|[\s"'<>|,)\\\]])/i)
    if (m && m[1]) return "file://" + m[1]
  }

  return ""
}

var _firstSeen = Object.create(null)

function _normalizeTs(v) {
  v = Number(v)
  if (!isFinite(v) || v <= 0) return 0
  return v > 1e11 ? Math.floor(v / 1000) : v
}

function normalizeItem(raw, isLive) {
  if (!raw || typeof raw !== "object") return null
  var key = String(raw.key || "").trim()
  if (!key) return null

  var summary = String(raw.summary || "").slice(0, 500)
  var body = String(raw.body || raw.rawBody || "").slice(0, 2000)
  var app = String(raw.app || raw.source || "System").slice(0, 100)
  var appIcon = String(raw.appIcon || "").slice(0, 256)
  var glyph = String(raw.glyph || "").slice(0, 32)
  var senderPid = Number(raw.senderPid || 0)
  if (!isFinite(senderPid) || senderPid < 0) senderPid = 0
  var urgency = 1
  if (typeof raw.urgency === "number" && isFinite(raw.urgency)) {
    urgency = Math.max(0, Math.min(2, Math.floor(raw.urgency)))
  } else if (typeof raw.urgency === "string") {
    var ul = raw.urgency.trim().toLowerCase()
    if (ul === "low" || ul === "0") urgency = 0
    else if (ul === "critical" || ul === "urgent" || ul === "2") urgency = 2
    else urgency = 1
  }
  var ts = _normalizeTs(raw.ts) || _normalizeTs(raw.closed_ts)
  if (!ts && isLive) {
    if (Object.keys(_firstSeen).length > 2000) _firstSeen = Object.create(null)
    ts = _firstSeen[key] || (_firstSeen[key] = Math.floor(Date.now() / 1000))
  }
  var execArgv = ""
  if (Array.isArray(raw.execArgv)) {
    try { execArgv = JSON.stringify(raw.execArgv) } catch (e) { execArgv = "" }
  } else if (raw.execArgv) {
    execArgv = String(raw.execArgv)
  }
  var link = String(raw.link || "")

  // Progress detection
  var progress = -1
  if (typeof raw.progress === "number") progress = raw.progress
  else if (typeof raw.value === "number") progress = raw.value
  else if (raw.hints && typeof raw.hints["value"] === "number") progress = raw.hints["value"]
  else if (raw.hints && typeof raw.hints["x-canonical-progress"] === "number") progress = raw.hints["x-canonical-progress"]

  var eta = String(raw.eta || (raw.hints && raw.hints["eta"]) || "")
  var image = extractImagePreview(raw)

  return {
    key: key,
    summary: summary,
    body: body,
    app: app,
    appIcon: appIcon,
    image: image,
    glyph: glyph,
    senderPid: senderPid,
    urgency: urgency,
    ts: ts,
    execArgv: execArgv,
    execActions: raw.execActions || "",
    actions: raw.actions || raw.actionList || [],
    link: link,
    progress: progress,
    eta: eta,
    isLive: !!isLive
  }
}

function parseNotificationsChecked(liveText, historyText) {
  var live = parseListChecked(liveText)
  var hist = parseListChecked(historyText)
  var out = []
  var seenKeys = Object.create(null)

  for (var i = 0; i < live.list.length; i++) {
    var item = normalizeItem(live.list[i], true)
    if (item && !seenKeys[item.key]) {
      seenKeys[item.key] = true
      out.push(item)
    }
  }

  for (var j = 0; j < hist.list.length; j++) {
    var hItem = normalizeItem(hist.list[j], false)
    if (hItem && !seenKeys[hItem.key]) {
      seenKeys[hItem.key] = true
      out.push(hItem)
    }
  }

  out.sort(function(a, b) {
    return (b.ts || 0) - (a.ts || 0)
  })

  return { items: out, complete: live.ok && hist.ok }
}

function parseNotifications(liveText, historyText) {
  return parseNotificationsChecked(liveText, historyText).items
}

// -----------------------------------------------------------------------------
// 3. STATE PERSISTENCE (PINNED, SNOOZED, MUTED APPS, READ STATUS, FOCUS)
// -----------------------------------------------------------------------------

function defaultUserState() {
  return {
    pinned: {},
    snoozed: {},
    wokeAt: {},
    mutedApps: {},
    readKeys: {},
    deletedKeys: {},
    clearedBefore: 0,
    focusUntil: 0,
    focusPreset: ""
  }
}

function parseUserState(text) {
  if (!text || typeof text !== "string") return defaultUserState()
  try {
    var s = JSON.parse(text)
    if (isPlainObject(s)) {
      var out = Object.assign({}, s)
      out.pinned = isPlainObject(s.pinned) ? s.pinned : {}
      out.snoozed = isPlainObject(s.snoozed) ? s.snoozed : {}
      out.wokeAt = isPlainObject(s.wokeAt) ? s.wokeAt : {}
      out.mutedApps = isPlainObject(s.mutedApps) ? s.mutedApps : {}
      out.readKeys = isPlainObject(s.readKeys) ? s.readKeys : {}
      out.deletedKeys = isPlainObject(s.deletedKeys) ? s.deletedKeys : {}
      out.clearedBefore = Number(s.clearedBefore || 0)
      out.focusUntil = Number(s.focusUntil || 0)
      out.focusPreset = String(s.focusPreset || "")
      return out
    }
  } catch(e) {}
  return defaultUserState()
}

// Note: minified serialization to match backend JSON format
function serializeUserState(state) {
  return JSON.stringify(state || defaultUserState())
}

function isPinned(state, key) {
  return !!(state && state.pinned && state.pinned[key])
}

function isSnoozed(state, key, nowSec) {
  if (!state || !state.snoozed || !state.snoozed[key]) return false
  var until = Number(state.snoozed[key])
  return isFinite(until) && until > (nowSec || (Date.now() / 1000))
}

function countSnoozed(items, state, nowSec) {
  nowSec = nowSec || (Date.now() / 1000)
  var count = 0
  for (var i = 0; i < items.length; i++) {
    if (isSnoozed(state, items[i].key, nowSec)) count++
  }
  return count
}

function isMuted(state, app) {
  return !!(state && state.mutedApps && state.mutedApps[app])
}

function isRead(state, key) {
  return !!(state && state.readKeys && state.readKeys[key])
}

function isDeleted(state, key) {
  return !!(state && state.deletedKeys && state.deletedKeys[key])
}

function isCleared(state, item) {
  if (!item || !item.key) return false
  if (isDeleted(state, item.key)) return true
  if (isPinned(state, item.key)) return false
  if (state && Number(state.clearedBefore) > 0) {
    var itemTs = Number(item.ts || 0)
    if (itemTs <= Number(state.clearedBefore)) return true
  }
  return false
}

// -----------------------------------------------------------------------------
// 4. SECTION CLASSIFICATION & GROUPING
// -----------------------------------------------------------------------------

function isSameDay(ts1, ts2) {
  var d1 = new Date(ts1 * 1000)
  var d2 = new Date(ts2 * 1000)
  return d1.getFullYear() === d2.getFullYear() &&
         d1.getMonth() === d2.getMonth() &&
         d1.getDate() === d2.getDate()
}

function classifySection(item, state, nowSec, effectiveTsOverride) {
  var pinned = isPinned(state, item.key)
  if (pinned || item.urgency === 2) {
    return "Needs attention"
  }
  var now = (typeof nowSec === "number" && isFinite(nowSec) && nowSec > 0) ? nowSec : (Date.now() / 1000)
  var ts = (typeof effectiveTsOverride === "number" && isFinite(effectiveTsOverride) && effectiveTsOverride > 0)
    ? effectiveTsOverride
    : item.ts
  if (isSameDay(ts, now)) {
    return "Today"
  }
  return "Earlier"
}

function sectionWeight(section) {
  if (section === "Needs attention") return 1
  if (section === "Today") return 2
  return 3
}

// Filters list by search, chip filter, snoozed and muted states
function filterNotifications(items, state, activeFilter, searchQuery, nowSec, unreadAtOpen) {
  nowSec = nowSec || (Date.now() / 1000)
  var q = (searchQuery || "").trim().toLowerCase()
  var out = []

  for (var i = 0; i < items.length; i++) {
    var item = items[i]
    if (!item) continue

    if (isCleared(state, item)) continue

    var currentlySnoozed = isSnoozed(state, item.key, nowSec)

    // Snoozed chip filter handling
    if (activeFilter === "Snoozed") {
      if (!currentlySnoozed) continue
    } else {
      if (currentlySnoozed) continue
      // Skip muted applications only when not looking at snoozed
      if (isMuted(state, item.app)) continue
    }

    // Search query matching
    if (q) {
      var inApp = (item.app || "").toLowerCase().indexOf(q) >= 0
      var inSum = (item.summary || "").toLowerCase().indexOf(q) >= 0
      var inBody = (item.body || "").toLowerCase().indexOf(q) >= 0
      if (!inApp && !inSum && !inBody) continue
    }

    var read = isRead(state, item.key)
    var pinned = isPinned(state, item.key)

    // Unread filter handling: respects unreadAtOpen snapshot so items don't vanish while open
    if (activeFilter === "Unread") {
      var wasUnreadAtOpen = unreadAtOpen && Boolean(unreadAtOpen[item.key])
      if (read && !wasUnreadAtOpen) continue
    } else if (activeFilter === "Urgent") {
      if (item.urgency !== 2) continue
    } else if (activeFilter === "Messages") {
      if (!isMessageApp(item)) continue
    } else if (activeFilter === "Pinned") {
      if (!pinned) continue
    }

    // Attach section property for ListView
    var effectiveTs = Math.max(item.ts || 0, Number((state && state.wokeAt && state.wokeAt[item.key]) || 0))
    var clone = Object.assign({}, item)
    clone.effectiveTs = effectiveTs
    clone.sectionName = classifySection(item, state, nowSec, effectiveTs)
    clone.isRead = read
    clone.isPinned = pinned
    clone.isSnoozed = currentlySnoozed
    out.push(clone)
  }

  // Sort: Section priority first, then effective timestamp descending
  out.sort(function(a, b) {
    var wA = sectionWeight(a.sectionName)
    var wB = sectionWeight(b.sectionName)
    if (wA !== wB) return wA - wB
    return (b.effectiveTs || b.ts || 0) - (a.effectiveTs || a.ts || 0)
  })

  return out
}

function groupKeyFor(sectionName, appName) {
  return String(sectionName || "Today") + "::" + String(appName || "Other")
}

// Groups non-pinned notifications by app if an app has 3 or more items within each section
function groupNotifications(items, expandedApps) {
  expandedApps = expandedApps || {}

  // 1. Partition by section to ensure groups never span across sections
  var sectionGroups = {}
  var sectionOrder = []
  for (var i = 0; i < items.length; i++) {
    var sec = items[i].sectionName || "Today"
    if (!sectionGroups[sec]) {
      sectionGroups[sec] = []
      sectionOrder.push(sec)
    }
    sectionGroups[sec].push(items[i])
  }

  var out = []
  for (var s = 0; s < sectionOrder.length; s++) {
    var secName = sectionOrder[s]
    var secItems = sectionGroups[secName]
    var appCounts = {}
    for (var a = 0; a < secItems.length; a++) {
      // Keep pinned cards standalone so they are never hidden inside collapsed groups or counted in "Dismiss all"
      if (secItems[a].isPinned) continue
      var app = secItems[a].app || "Other"
      appCounts[app] = (appCounts[app] || 0) + 1
    }

    var seenGroupLeaders = {}
    for (var j = 0; j < secItems.length; j++) {
      var it = secItems[j]
      if (it.isPinned) {
        out.push(it)
        continue
      }
      var appName = it.app || "Other"
      var totalForApp = appCounts[appName] || 0

      if (totalForApp >= 3) {
        if (!seenGroupLeaders[appName]) {
          seenGroupLeaders[appName] = true
          var gKey = groupKeyFor(secName, appName)
          var isExpanded = !!expandedApps[gKey]
          var leader = Object.assign({}, it)
          leader.isGroupHeader = true
          leader.groupKey = gKey
          leader.groupTotal = totalForApp
          leader.groupExtraCount = totalForApp - 1
          leader.groupDismissableCount = totalForApp
          leader.groupExpanded = isExpanded
          out.push(leader)

          if (isExpanded) {
            for (var k = j + 1; k < secItems.length; k++) {
              if (!secItems[k].isPinned && (secItems[k].app || "Other") === appName) {
                var child = Object.assign({}, secItems[k])
                child.isGroupHeader = false
                child.isGroupChild = true
                child.groupKey = gKey
                out.push(child)
              }
            }
          }
        }
      } else {
        out.push(it)
      }
    }
  }

  return out
}

function computeUnreadCount(notifications, userState, nowSec, hiddenKeys) {
  if (!notifications || !userState) return 0
  nowSec = nowSec || (Date.now() / 1000)
  hiddenKeys = hiddenKeys || {}
  var count = 0
  for (var i = 0; i < notifications.length; i++) {
    var it = notifications[i]
    if (!it || hiddenKeys[it.key]) continue
    if (!isCleared(userState, it) && !isRead(userState, it.key) && !isSnoozed(userState, it.key, nowSec) && !isMuted(userState, it.app)) {
      count++
    }
  }
  return count
}

function getTomorrowSec() {
  var d = new Date()
  var t = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 8, 0, 0, 0)
  if (t.getTime() <= d.getTime()) t.setDate(t.getDate() + 1)
  return Math.floor(t.getTime() / 1000)
}

function formatRelativeTime(ts, nowSec, t) {
  if (!ts) return ""
  var now = (typeof nowSec === "number" && nowSec > 0) ? nowSec : (Date.now() / 1000)
  var diff = Math.max(0, Math.floor(now - ts))
  if (diff < 45) return t ? t("justNow") : "Just now"
  if (diff < 3600) {
    var m = Math.floor(diff / 60)
    return t ? t("minutesAgo", { count: m }) : (m + "m ago")
  }
  if (diff < 86400) {
    var h = Math.floor(diff / 3600)
    return t ? t("hoursAgo", { count: h }) : (h + "h ago")
  }
  var d = Math.floor(diff / 86400)
  return t ? t("daysAgo", { count: d }) : (d + "d ago")
}

function iconGlyphFor(item) {
  if (!item) return "\uf0f3"
  if (item.glyph && item.glyph.length > 0) return item.glyph

  var name = ((item.app || "") + " " + (item.appIcon || "")).toLowerCase()
  if (/\b(chrome|chromium|browser)\b/.test(name)) return "\udb80\udeaf"
  if (/\b(kitty|foot|terminal|alacritty)\b/.test(name)) return "\ue795"
  if (/\b(code|vscode|vscodium)\b/.test(name)) return "\udb82\ude1e"
  if (/\bgit\b/.test(name)) return "\uf09b"
  if (/\b(wifi|network)\b/.test(name)) return "\udb81\udda9"
  if (/\bbluetooth\b/.test(name)) return "\udb80\udcb0"
  if (/\b(audio|volume|sound)\b/.test(name)) return "\udb81\udd7e"
  if (/\b(music|spotify)\b/.test(name)) return "\udb81\udf5a"
  if (/\bslack\b/.test(name)) return "\udb80\udf31"
  if (/\bdiscord\b/.test(name)) return "\udb80\ude7c"
  if (/\btelegram\b/.test(name)) return "\udb81\uddfe"
  if (/\bupdate\b/.test(name)) return "\uf021"
  if (/\bfingerprint\b/.test(name)) return "\udb80\ude37"
  if (/\b(keybinding|keyboard)\b/.test(name)) return "\uf11c"
  if (/\bagent\b/.test(name)) return "\udb81\udea9"

  return "\uf0f3"
}
