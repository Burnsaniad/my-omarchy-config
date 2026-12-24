function clampBrightness(value) {
  var n = Number(value)
  if (!isFinite(n)) return 1
  return Math.max(1, Math.min(100, Math.round(n)))
}

function normalizeScale(scale) {
  var n = parseFloat(String(scale || ""))
  if (!isFinite(n)) return ""
  return String(Math.round(n * 100) / 100)
}

function gcd(a, b) {
  while (b) {
    var remainder = a % b
    a = b
    b = remainder
  }
  return a
}

function cleanScale(scale, width, height) {
  var requested = Number(scale)
  var modeWidth = Number(width)
  var modeHeight = Number(height)
  if (!isFinite(requested) || !isFinite(modeWidth) || !isFinite(modeHeight)
      || requested <= 0 || modeWidth <= 0 || modeHeight <= 0) return ""

  var divisor = gcd(Math.round(modeWidth * 120), Math.round(modeHeight * 120))
  var scaleUnits = Math.round(requested * 120)
  if (scaleUnits > divisor) scaleUnits = divisor
  while (divisor % scaleUnits !== 0) scaleUnits++
  return normalizeScale(scaleUnits / 120)
}

function matchingScaleIndex(scales, currentScale, width, height) {
  var current = Number(currentScale)
  if (!Array.isArray(scales) || !isFinite(current)) return -1

  var bestIndex = -1
  var bestDistance = Infinity
  var normalizedCurrent = normalizeScale(current)
  for (var i = 0; i < scales.length; i++) {
    if (cleanScale(scales[i], width, height) !== normalizedCurrent) continue

    var distance = Math.abs(Number(scales[i]) - current)
    if (distance < bestDistance) {
      bestIndex = i
      bestDistance = distance
    }
  }
  return bestIndex
}

function availableScales(scales, width, height) {
  if (!Array.isArray(scales) || Number(width) <= 0 || Number(height) <= 0) return scales || []

  var byEffectiveScale = {}
  for (var i = 0; i < scales.length; i++) {
    var requested = Number(scales[i])
    var effective = Number(cleanScale(requested, width, height))

    if (!isFinite(requested) || !isFinite(effective)) continue

    var key = normalizeScale(effective)
    var existing = byEffectiveScale[key]
    if (!existing || Math.abs(requested - effective) < existing.distance) {
      byEffectiveScale[key] = {
        value: String(scales[i]),
        index: i,
        distance: Math.abs(requested - effective)
      }
    }
  }

  return Object.keys(byEffectiveScale)
    .map(function(key) { return byEffectiveScale[key] })
    .sort(function(a, b) { return a.index - b.index })
    .map(function(candidate) { return candidate.value })
}

// tr is an optional translate(key, english) from the QML side (I18n.t);
// without it the English text stands, which is what the Node tests assert.
function brightnessName(percent, tr) {
  var t = typeof tr === "function" ? tr : function(key, english) { return english }
  var p = Math.round(percent)
  if (p >= 95) return t("monitor.level.sunBlast", "Sun blast")
  if (p >= 80) return t("monitor.level.solarFlare", "Solar flare")
  if (p >= 65) return t("monitor.level.goldenHour", "Golden hour")
  if (p >= 45) return t("monitor.level.evenDay", "Even day")
  if (p >= 30) return t("monitor.level.softGlow", "Soft glow")
  if (p >= 20) return t("monitor.level.lampLight", "Lamp light")
  if (p >= 10) return t("monitor.level.candlelit", "Candlelit")
  return t("monitor.level.nightOwl", "Night owl")
}

function parseDisplays(raw) {
  var displays = []
  try {
    displays = raw ? JSON.parse(String(raw)) : []
  } catch (e) {
    displays = []
  }
  if (!Array.isArray(displays)) displays = []

  var count = 0
  for (var i = 0; i < displays.length; i++) {
    if (displays[i] && displays[i].enabled) count++
  }

  return {
    displays: displays,
    enabledDisplayCount: count
  }
}

function isInternalDisplayName(name) {
  return /^(eDP|LVDS|DSI)-/.test(String(name || ""))
}

function enabledDisplays(displays) {
  if (!Array.isArray(displays)) return []
  var list = []
  for (var i = 0; i < displays.length; i++) {
    var d = displays[i]
    if (d && d.enabled) list.push(d)
  }
  return list
}

function brightnessDisplays(displays) {
  if (!Array.isArray(displays)) return []
  var list = []
  for (var i = 0; i < displays.length; i++) {
    var d = displays[i]
    if (d && d.enabled && typeof d.brightness === "number" && isFinite(d.brightness)) {
      list.push(d)
    }
  }
  return list
}

function findDisplay(displays, preferredName) {
  if (!Array.isArray(displays) || displays.length === 0) return null
  var i
  if (preferredName) {
    for (i = 0; i < displays.length; i++) {
      if (displays[i] && displays[i].enabled && displays[i].name === preferredName) return displays[i]
    }
  }
  for (i = 0; i < displays.length; i++) {
    if (displays[i] && displays[i].enabled && displays[i].focused) return displays[i]
  }
  for (i = 0; i < displays.length; i++) {
    if (displays[i] && displays[i].enabled) return displays[i]
  }
  return null
}

function sortedArrangementDisplays(displays) {
  if (!Array.isArray(displays)) return []

  var active = []
  for (var i = 0; i < displays.length; i++) {
    var d = displays[i]
    if (!d || !d.enabled) continue
    if (d.mirrorOf && d.mirrorOf !== "none") continue
    active.push(d)
  }

  active.sort(function(a, b) {
    var ax = Number(a.x || 0)
    var bx = Number(b.x || 0)
    if (ax !== bx) return ax - bx
    var ay = Number(a.y || 0)
    var by = Number(b.y || 0)
    if (ay !== by) return ay - by
    return String(a.name || "").localeCompare(String(b.name || ""))
  })
  return active
}

function arrangementPairOptions(orderedDisplays) {
  if (!Array.isArray(orderedDisplays) || orderedDisplays.length !== 2) return []

  var sorted = orderedDisplays.slice().sort(function(a, b) {
    var aInternal = isInternalDisplayName(a.name) ? 0 : 1
    var bInternal = isInternalDisplayName(b.name) ? 0 : 1
    if (aInternal !== bInternal) return aInternal - bInternal
    return String(a.name || "").localeCompare(String(b.name || ""))
  })

  return [
    [sorted[0], sorted[1]],
    [sorted[1], sorted[0]]
  ]
}

function matchingPairOptionIndex(pairOptions, orderedDisplays) {
  if (!Array.isArray(pairOptions) || !Array.isArray(orderedDisplays) || orderedDisplays.length !== 2)
    return -1

  for (var i = 0; i < pairOptions.length; i++) {
    var pair = pairOptions[i]
    if (pair && pair.length === 2
        && pair[0].name === orderedDisplays[0].name
        && pair[1].name === orderedDisplays[1].name) {
      return i
    }
  }
  return -1
}

function movedOrderNames(orderedDisplays, index, delta) {
  if (!Array.isArray(orderedDisplays) || index < 0 || index >= orderedDisplays.length) return []
  var target = index + delta
  if (target < 0 || target >= orderedDisplays.length) return []

  var names = []
  for (var i = 0; i < orderedDisplays.length; i++) {
    names.push(String(orderedDisplays[i].name || ""))
  }
  var tmp = names[index]
  names[index] = names[target]
  names[target] = tmp
  return names
}

if (typeof module !== "undefined") {
  module.exports = {
    clampBrightness: clampBrightness,
    normalizeScale: normalizeScale,
    cleanScale: cleanScale,
    matchingScaleIndex: matchingScaleIndex,
    availableScales: availableScales,
    brightnessName: brightnessName,
    parseDisplays: parseDisplays,
    isInternalDisplayName: isInternalDisplayName,
    enabledDisplays: enabledDisplays,
    brightnessDisplays: brightnessDisplays,
    findDisplay: findDisplay,
    sortedArrangementDisplays: sortedArrangementDisplays,
    arrangementPairOptions: arrangementPairOptions,
    matchingPairOptionIndex: matchingPairOptionIndex,
    movedOrderNames: movedOrderNames
  }
}
