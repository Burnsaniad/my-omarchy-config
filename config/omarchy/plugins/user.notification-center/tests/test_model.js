const fs = require("fs")
const vm = require("vm")
const assert = require("assert")

const source = fs.readFileSync(require("path").join(__dirname, "..", "Model.js"), "utf8")
  .replace(/^\s*\.pragma library\s*$/m, "")
const context = {}
vm.createContext(context)
vm.runInContext(source, context)

const items = [
  { key: "old", app: "notify-send", summary: "Old", body: "", urgency: 1, ts: 2 },
  { key: "new", app: "notify-send", summary: "New", body: "", urgency: 1, ts: 1 }
]
const state = context.defaultUserState()
state.deletedKeys.old = true

const filtered = context.filterNotifications(items, state, "All", "", 10, {})
assert.strictEqual(JSON.stringify(filtered.map((item) => item.key)), JSON.stringify(["new"]))
assert.strictEqual(context.computeUnreadCount(items, state, 10), 1)

const replayed = [{ key: "replayed", app: "notify-send", summary: "Old", body: "", urgency: 1, ts: 5 }]
const clearedState = context.defaultUserState()
clearedState.clearedBefore = 5
assert.strictEqual(context.filterNotifications(replayed, clearedState, "All", "", 10, {}).length, 0)

// Test new notification arriving after clear does not show old history dumped by daemon
const staleDaemonHistoryDump = [
  { key: "new_arrival", app: "Telegram", summary: "New message", ts: 100 },
  { key: "old_history_1", app: "Slack", summary: "Old message", ts: 20 },
  { key: "old_history_2", app: "Terminal", summary: "Finished", ts: 0, closed_ts: 15 },
  { key: "old_history_3", app: "System", summary: "Update", closed_ts: 10 }
]
const clearedAt25 = context.defaultUserState()
clearedAt25.clearedBefore = 25
clearedAt25.deletedKeys["old_history_1"] = true
clearedAt25.deletedKeys["old_history_2"] = true
clearedAt25.deletedKeys["old_history_3"] = true

const parsed = staleDaemonHistoryDump.map(item => context.normalizeItem(item, false))
const visible = context.filterNotifications(parsed, clearedAt25, "All", "", 120, {})
assert.strictEqual(visible.length, 1)
assert.strictEqual(visible[0].key, "new_arrival")

// Test pinned notifications survive clearedBefore
const pinnedAndNormal = [
  { key: "pinned_1", app: "Slack", summary: "Pinned", ts: 10 },
  { key: "normal_1", app: "Slack", summary: "Normal", ts: 10 }
]
const pinnedState = context.defaultUserState()
pinnedState.pinned["pinned_1"] = true
pinnedState.clearedBefore = 25
const afterClear = context.filterNotifications(pinnedAndNormal, pinnedState, "All", "", 30, {})
assert.strictEqual(JSON.stringify(afterClear.map((item) => item.key)), JSON.stringify(["pinned_1"]))

// H2: expired snooze -> after wake + read, item is read; wokeAt orders it
{
  const st = context.defaultUserState()
  st.wokeAt.k = 100
  st.readKeys.k = true
  const r = context.filterNotifications([{ key: "k", app: "A", summary: "s", body: "", urgency: 1, ts: 50 }], st, "All", "", 500, {})
  assert.strictEqual(r[0].isRead, true)
  assert.strictEqual(r[0].effectiveTs, 100)
}

// H4: verification-code false positives & positives
for (const [s, b] of [["Shipping", "order 1234 shipped"], ["Build", "Decode 4096"], ["Zip", "Zipcode 90210"], ["Chat", "2026 pinned"]]) {
  assert.strictEqual(context.extractVerificationCode(s, b), "")
}
assert.strictEqual(context.extractVerificationCode("Bank", "Your login code is 482913"), "482913")
assert.strictEqual(context.extractVerificationCode("G", "G-123456 is your Google verification code"), "123456")
assert.strictEqual(context.extractVerificationCode("Auth", "Use code 123 456 to sign in"), "123456")
assert.strictEqual(context.extractVerificationCode("PIN", "Your PIN: 4821"), "4821")

// M1: URL sanitiser
assert.strictEqual(context.sanitizeUrl("https://google.com@evil.example/x"), "")
assert.strictEqual(context.sanitizeUrl("https://example.com/a b"), "")
assert.strictEqual(context.sanitizeUrl("http://localhost; rm"), "")
assert.strictEqual(context.sanitizeUrl("https://en.wikipedia.org/wiki/Foo_(bar))"), "https://en.wikipedia.org/wiki/Foo_(bar)")
assert.strictEqual(context.sanitizeUrl("https://bücher.de/x"), "https://bücher.de/x")
assert.strictEqual(context.sanitizeUrl("file:///etc/passwd"), "")

// M3: pinned+muted not shown in Pinned filter
{
  const st = context.defaultUserState()
  st.pinned.k1 = true
  st.mutedApps.Noisy = true
  const r = context.filterNotifications([{ key: "k1", app: "Noisy", summary: "s", body: "", urgency: 1, ts: 50 }], st, "Pinned", "", 500, {})
  assert.strictEqual(r.length, 0)
}

// M7: millisecond ts normalised; live item without ts is stable across parses
{
  const a = context.normalizeItem({ key: "x" }, true).ts
  const b = context.normalizeItem({ key: "x" }, true).ts
  assert.strictEqual(a, b)
  assert.ok(context.normalizeItem({ key: "m", ts: 1797265612470 }, false).ts < 1e11)
}

// H6: failed parse is reported
assert.strictEqual(context.parseListChecked("{not json").ok, false)
assert.strictEqual(context.parseNotificationsChecked("", "{bad").complete, false)

// L3: iconGlyphFor ignores summary text
assert.strictEqual(context.iconGlyphFor({ app: "Bank", appIcon: "", summary: "Your verification code" }), "\uf0f3")

// extractImagePreview ignores http(s) URLs while keeping local paths
assert.strictEqual(context.extractImagePreview({ body: "See https://example.com/images/banner.png" }), "")
assert.strictEqual(context.extractImagePreview({ body: "Saved to /tmp/shot.png" }), "file:///tmp/shot.png")

// normalizeItem preserves array execArgv as JSON and normalizes string urgency
assert.strictEqual(context.normalizeItem({ key: "arr", execArgv: ["echo", "hi"] }, false).execArgv, '["echo","hi"]')
assert.strictEqual(context.normalizeItem({ key: "urg", urgency: "critical" }, false).urgency, 2)
assert.strictEqual(context.normalizeItem({ key: "low", urgency: "low" }, false).urgency, 0)

// parseUserState rejects arrays for object map fields
assert.strictEqual(Array.isArray(context.parseUserState('{"pinned":["a"]}').pinned), false)

// wokeAt promotes old notification to Today
{
  const now = Math.floor(Date.now() / 1000)
  const st = context.defaultUserState()
  st.wokeAt.k = now
  const r = context.filterNotifications([{ key: "k", app: "A", summary: "s", body: "", urgency: 1, ts: now - 90000 }], st, "All", "", now, {})
  assert.strictEqual(r[0].sectionName, "Today")
}

// Pinned items remain standalone and are excluded from urgent group counts
{
  const grouped = context.groupNotifications([
    { key: "p1", app: "Slack", sectionName: "Needs attention", isPinned: true, urgency: 1, ts: 40 },
    { key: "u1", app: "Slack", sectionName: "Needs attention", isPinned: false, urgency: 2, ts: 30 },
    { key: "u2", app: "Slack", sectionName: "Needs attention", isPinned: false, urgency: 2, ts: 20 },
    { key: "u3", app: "Slack", sectionName: "Needs attention", isPinned: false, urgency: 2, ts: 10 }
  ], {})
  assert.strictEqual(grouped[0].key, "p1")
  assert.strictEqual(!!grouped[0].isGroupHeader, false)
  assert.strictEqual(grouped[1].key, "u1")
  assert.strictEqual(grouped[1].isGroupHeader, true)
  assert.strictEqual(grouped[1].groupDismissableCount, 3)
  assert.strictEqual(grouped[1].groupKey, "Needs attention::Slack")
}

console.log("ok")
