// What the formatting buttons of a note do to its Markdown. Each answers with
// one replacement, { from, to, insert }, and the selection to leave, { start,
// end }, so the editor can make the change as an edit that can be undone.
// Pure functions only, so they run under node --test as well as in the shell.

// How many of `char` run from `at`, going `step` characters at a time.
function run(text, at, step, char) {
  var count = 0
  while (text.charAt(at + count * step) === char) count++
  return count
}

// Whether the selection sits inside the marker already. The two asterisks of
// bold are not the one of italic.
function wrapped(text, start, end, marker) {
  var char = marker.charAt(0)
  var before = run(text, start - 1, -1, char)
  var after = run(text, end, 1, char)
  var shared = Math.min(before, after)
  if (marker === "*") return shared === 1 || shared >= 3
  return shared >= marker.length
}

// Puts the marker around the selection, or takes it off.
export function toggleWrap(text, start, end, marker) {
  var size = marker.length
  // Spaces at the ends of a selection stay outside: "**word **" is not bold.
  while (start < end && /\s/.test(text.charAt(start))) start++
  while (end > start && /\s/.test(text.charAt(end - 1))) end--
  var inner = text.slice(start, end)
  if (wrapped(text, start, end, marker)) {
    return { from: start - size, to: end + size, insert: inner, start: start - size, end: end - size }
  }
  return { from: start, to: end, insert: marker + inner + marker, start: start + size, end: end + size }
}

var MARKED = /^([ \t]*)(?:(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t]+)?)?/

// Starts every line of the selection with `prefix` ("- " or "- [ ] "), or
// takes the prefix off when they all have one of its kind.
export function togglePrefix(text, start, end, prefix) {
  var from = text.lastIndexOf("\n", start - 1) + 1
  var to = text.indexOf("\n", end > start && text.charAt(end - 1) === "\n" ? end - 1 : end)
  if (to < 0) to = text.length
  var lines = text.slice(from, to).split("\n")
  var kind = prefix.indexOf("[") >= 0 ? /^[ \t]*[-*+][ \t]+\[[ xX]\]/ : /^[ \t]*[-*+][ \t]+(?!\[[ xX]\])/
  var off = lines.every(function(line) { return kind.test(line) })
  var changed = lines.map(function(line) {
    var parts = MARKED.exec(line)
    var rest = line.slice(parts[0].length)
    return parts[1] + (off ? "" : prefix) + rest
  }).join("\n")
  var moved = changed.length - (to - from)
  var single = lines.length === 1
  return {
    from: from, to: to, insert: changed,
    start: single ? Math.max(from, start + moved) : from,
    end: single ? Math.max(from, end + moved) : from + changed.length
  }
}
