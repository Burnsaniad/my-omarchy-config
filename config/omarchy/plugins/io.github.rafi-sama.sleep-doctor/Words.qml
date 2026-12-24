import QtQuick
import qs.Commons as Commons
import "Model.js" as Model

// Turns the model's results into text in the user's language. Callers bind to
// these functions, so a language switch shows at once.
QtObject {
  id: root

  readonly property Commons.Translations strings: Commons.Translations { directory: Qt.resolvedUrl("i18n") }
  readonly property var locale: Qt.locale(Commons.I18n.formatLocale)

  function t(key) { return strings.t(key) }
  function number(value, decimals) { return Commons.I18n.formatNumber(value, decimals) }
  function times(key, count) { return strings.tn(key, count).arg(number(count)) }

  function duration(seconds) {
    var s = Math.round(seconds)
    if (s < 60) return t("duration.seconds").arg(number(s))
    if (s < 600 && s % 60 > 0) return t("duration.minutesSeconds").arg(number(Math.floor(s / 60))).arg(number(s % 60))
    var m = Math.round(s / 60)
    if (m < 60) return t("duration.minutes").arg(number(m))
    if (m % 60 === 0) return t("duration.hours").arg(number(m / 60))
    return t("duration.hoursMinutes").arg(number(Math.floor(m / 60))).arg(number(m % 60))
  }

  // One decimal while it says something, without a trailing zero.
  function percent(value) {
    var rounded = Math.abs(value) < 9.95 ? Math.round(value * 10) / 10 : Math.round(value)
    return number(Math.abs(rounded), rounded % 1 === 0 ? 0 : 1) + "%"
  }

  function rate(perHour) { return perHour > 0 && perHour < 0.05 ? "<" + percent(0.1) : percent(perHour) }

  // Drops carry a real minus sign, gains a plus.
  function change(battery) {
    if (battery.lost === null) return "—"
    var text = percent(battery.lost)
    if (text === percent(0)) return text
    return (battery.lost > 0 ? "−" : "+") + text
  }

  function deep(share) { return number(Math.round(share * 100)) + "%" }

  function day(ms) { return locale.toString(new Date(ms), "ddd d MMM") }
  function clock(ms) { return locale.toString(new Date(ms), "HH:mm") }

  function span(group) {
    if (group.lost) return day(group.start) + " · " + clock(group.start)
    var sameDay = new Date(group.start).toDateString() === new Date(group.end).toDateString()
    return day(group.start) + " · " + clock(group.start) + " – " + (sameDay ? "" : locale.toString(new Date(group.end), "ddd") + " ") + clock(group.end)
  }

  function cause(c) {
    if (!c) return t("evidence.unknown")
    var text = t("cause." + c.id)
    return text.indexOf("%1") < 0 ? text : text.arg(c.name)
  }

  function kind(group) {
    if (group.handover) return t("kind.handover")
    return t(["s2idle", "deep", "hibernate"].indexOf(group.kind) < 0 ? "kind.other" : "kind." + group.kind)
  }

  function safeTooltip(text) { return Model.neutralizeMarkup(text) }

  function summary(group) {
    if (!group) return safeTooltip(t("tooltip.empty"))
    var verdict = t("verdict." + group.verdict)
    if (group.verdict === "lost" || group.verdict === "failed") return safeTooltip(verdict + " · " + span(group))
    if (group.battery.lost === null) return safeTooltip(t("tooltip.sleep").arg(verdict).arg(duration(group.seconds)))
    return safeTooltip(t("tooltip.sleepBattery").arg(verdict).arg(duration(group.seconds)).arg(change(group.battery)))
  }
}
