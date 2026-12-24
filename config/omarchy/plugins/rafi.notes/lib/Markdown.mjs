// What a note may contain, and what may be handed to Qt's rich text engine.
// Pure functions only, so they run under node --test as well as in the shell.

// A note is a sticky note, not a document: this is a generous ceiling that
// keeps one note from making the board, the file or an IPC argument huge. The
// shell lays a note's text out on its one thread, so the ceiling is also what
// keeps the slowest note there can be from stalling the bar.
export var MAX_TEXT_LENGTH = 20000

// A link destination longer than this is not read as a link. It is left as
// typed, and whatever it is, it is never followed: only a web address is.
var MAX_LINK_LENGTH = 2048

// How deep a link may sit inside the label of another before the label is
// kept as plain text. One is already rare.
var MAX_LINK_NESTING = 8

// C0 controls other than tab and newline, DEL, C1, and the two separators
// omarchy-shell splits an IPC request on. None can be typed into a note, and
// each would break a file, a tooltip or an IPC call that carried one.
var CONTROL = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]/g

// Cuts a note to length on a character boundary, never inside a surrogate pair.
export function clampText(text, maxLength) {
  var limit = maxLength === undefined ? MAX_TEXT_LENGTH : maxLength
  var value = String(text === undefined || text === null ? "" : text)
  if (value.length <= limit) return value
  value = value.slice(0, limit)
  // A cut that left a high surrogate at the end dropped half a character.
  var last = value.charCodeAt(value.length - 1)
  if (last >= 0xd800 && last <= 0xdbff) value = value.slice(0, -1)
  return value
}

export function stripControl(text) {
  return String(text === undefined || text === null ? "" : text).replace(CONTROL, "")
}

// The one line ending a note is stored with.
export function normalize(text) {
  return stripControl(text).replace(/\r\n?/g, "\n")
}

export function fenceAt(line) {
  var match = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line)
  if (!match) return null
  // A backtick fence may not have a backtick after it: such a line is text.
  if (match[1].charAt(0) === "`" && match[2].indexOf("`") >= 0) return null
  return { mark: match[1].charAt(0), length: match[1].length }
}

export function isClosingFence(line, fence) {
  var pattern = new RegExp("^ {0,3}" + fence.mark + "{" + fence.length + ",}[ \t]*$")
  return pattern.test(line)
}

// The index of the next run of exactly `length` backticks at or after `from`,
// which is what closes a code span opened by a run of that length, or -1.
function closingBackticks(line, from, length) {
  // The g flag is what makes exec start at lastIndex; without it the search
  // would restart at the opening run.
  var pattern = new RegExp("`{" + length + "}`*", "g")
  pattern.lastIndex = from
  var match = pattern.exec(line)
  if (!match || match[0].length !== length) return -1
  return match.index
}

// For each "[" of the line, the index after the "]" that closes it. A bracket
// a backslash escapes does not count, and brackets nest. One pass, so a line
// full of brackets costs no more than a line of any other character.
function bracketEnds(line) {
  var ends = []
  var open = []
  for (var i = 0; i < line.length; i++) {
    var ch = line.charAt(i)
    if (ch === "\\") { i++; continue }
    if (ch === "[") open.push(i)
    else if (ch === "]" && open.length > 0) ends[open.pop()] = i + 1
  }
  return ends
}

function onlySpaces(line, from) {
  var i = from
  while (line.charAt(i) === " " || line.charAt(i) === "\t") i++
  return i
}

// The destination of an inline link that starts at `at`: in angle brackets or
// bare, as { text, end, bracketed }. A bare one ends at whitespace, at an
// unbalanced ")", which closes the link, and may hold one pair of balanced
// parentheses. Null if there is none there.
function destinationAt(line, at) {
  var limit = Math.min(line.length, at + MAX_LINK_LENGTH)
  if (line.charAt(at) === "<") {
    for (var j = at + 1; j < limit; j++) {
      var inside = line.charAt(j)
      if (inside === ">") return { text: line.slice(at + 1, j), end: j + 1, bracketed: true }
      if (inside === "<") return null
    }
    return null
  }
  var depth = 0
  var i = at
  for (; i < limit; i++) {
    var ch = line.charAt(i)
    if (ch === "\\") { i++; continue }
    if (ch === "(") {
      if (depth > 0) return null
      depth++
    } else if (ch === ")") {
      if (depth === 0) break
      depth--
    } else if (ch === " " || ch === "\t" || ch === "<" || ch === ">") break
  }
  if (depth !== 0 || (i === limit && limit < line.length)) return null
  return { text: line.slice(at, i), end: i, bracketed: false }
}

// An inline link or image that starts at `at` in `line`, `![label](destination "title")`
// or `[label](destination)`, as { text, bang, label, destination, bracketed,
// title, length }. Null if what is there is not one. `ends` is bracketEnds of
// the line.
function inlineLinkAt(line, at, ends) {
  var i = at
  var bang = ""
  if (line.charAt(i) === "!") { bang = "!"; i++ }
  if (line.charAt(i) !== "[" || ends[i] === undefined) return null
  var label = line.slice(i + 1, ends[i] - 1)
  i = ends[i]
  if (line.charAt(i) !== "(") return null
  i = onlySpaces(line, i + 1)
  var destination = destinationAt(line, i)
  if (!destination) return null
  i = onlySpaces(line, destination.end)
  var title = ""
  if (i < line.length && line.charAt(i) === "\"" && i > destination.end) {
    // The whitespace that separates the title from the destination is part
    // of the title, as the link was typed.
    var close = line.indexOf("\"", i + 1)
    if (close < 0 || close - i > MAX_LINK_LENGTH) return null
    title = line.slice(destination.end, close + 1)
    i = onlySpaces(line, close + 1)
  }
  if (line.charAt(i) !== ")") return null
  return {
    text: line.slice(at, i + 1), bang: bang, label: label, destination: destination.text,
    bracketed: destination.bracketed, title: title, length: i + 1 - at
  }
}

function entities(text) {
  return text.replace(/</g, "&lt;")
}

// "[label](destination)" shown as those characters: the brackets are escaped,
// so there is nothing left to click.
function asPlainLink(match) {
  return entities(match.replace(/([\[\]()])/g, "\\$1"))
}

function rendered(link, depth) {
  var bang = link.bang ? "\\!" : ""
  // An image is a link, and a link is followed only if it is a web address.
  if (!isWebLink(link.destination)) return bang + asPlainLink(link.text.slice(link.bang.length))
  var label = depth >= MAX_LINK_NESTING
    ? entities(link.label.replace(/([\[\]])/g, "\\$1"))
    : escapeMarkup(link.label, depth + 1)
  return bang + "[" + label + "](" +
    (link.bracketed ? "<" + link.destination + ">" : link.destination) +
    entities(link.title) + ")"
}

// What is left unescaped as code is still made unable to load or tag anything:
// a zero-width space splits "![" and the "<" of a tag. Telling code from text
// line by line can disagree with the renderer (a fence inside a quote or a
// list ends where this does not see it), and an image would then be loaded.
function inert(text) {
  return text.replace(/!\[/g, "!\u200b[").replace(/<(?=[A-Za-z!\/?])/g, "<\u200b")
}

// The rest of a line outside code, as the markdown the renderer is given. A
// "<" that Qt's rich text engine could read as the start of a tag is written
// as the entity that displays as the same character. A web address in angle
// brackets keeps working as a link, and an image becomes a link.
function escapeMarkup(line, depth) {
  var level = depth || 0
  var ends = bracketEnds(line)
  var out = ""
  var i = 0
  while (i < line.length) {
    var ch = line.charAt(i)
    if (ch === "\\") {
      // An escaped character is literal already: "\<" is a "<" of the text.
      out += line.slice(i, i + 2)
      i += 2
      continue
    }
    if (ch === "<") {
      var auto = /^<https?:\/\/[^\s<>]+>/.exec(line.slice(i, i + MAX_LINK_LENGTH + 2))
      if (auto) {
        out += "[" + auto[0].slice(1, -1) + "](" + auto[0].slice(1, -1) + ")"
        i += auto[0].length
        continue
      }
      out += "&lt;"
      i++
      continue
    }
    if (ch === "!" || ch === "[") {
      var link = inlineLinkAt(line, i, ends)
      if (link) {
        out += rendered(link, level)
        i += link.length
        continue
      }
      // "![", with no inline link behind it, is an image by reference or a
      // shortcut: its "!" is escaped before the "[" is read again.
      if (ch === "!" && line.charAt(i + 1) === "[") {
        out += "\\!"
        i++
        continue
      }
    }
    out += ch
    i++
  }
  // A destination written on the next line is not looked at, so the "(" that
  // would open it is escaped and the link is closed before it.
  return out.replace(/(^|[^\\])\]\([\t ]*$/, "$1]\\(")
}

// Code is shown as written, so a code span keeps its "<" and "!": inside code,
// markup is already only text.
function escapeOutsideCode(line) {
  var out = ""
  var i = 0
  while (i < line.length) {
    var at = line.indexOf("`", i)
    if (at < 0) return out + escapeMarkup(line.slice(i))
    out += escapeMarkup(line.slice(i, at))
    var run = /^`+/.exec(line.slice(at))[0]
    var end = closingBackticks(line, at + run.length, run.length)
    if (end < 0) {
      // A run nothing closes is only a character.
      out += run
      i = at + run.length
      continue
    }
    out += inert(line.slice(at, end + run.length))
    i = end + run.length
  }
  return out
}

// A link reference definition, `[label]: destination`. With nothing after the
// colon the destination is on the next line.
var DEFINITION = /^ {0,3}\[([^\]]+)\]:[ \t]*(.*)$/

// The destination of a link reference definition, in angle brackets or bare;
// "" when it is on the next line; null when the line is not a definition.
function definitionDestination(line) {
  var match = DEFINITION.exec(line)
  if (!match) return null
  var rest = match[2].trim()
  if (rest === "") return ""
  if (rest.charAt(0) === "<") {
    var end = rest.indexOf(">")
    return rest.slice(1, end < 0 ? rest.length : end)
  }
  return rest.split(/\s/)[0]
}

// The same line with its brackets escaped, so that it is no definition.
function asPlainDefinition(line) {
  return line.replace(/^(\s{0,3})\[([^\]]+)\]:/, "$1\\[$2\\]:")
}

// The markdown a note is rendered from. Its meaning stays the user's: headings,
// lists, tables, links and code all render; what goes is anything a renderer
// could act on beyond text. Raw HTML shows as the characters typed, no image
// is loaded, from disk or the network, and a link is kept only if it points at
// a web address: any other would be handed to whatever the system has
// registered for its scheme, or read from disk. Fenced blocks and code spans
// are not escaped, so `<div>` in either still reads `<div>` (see inert()).
//
// Indented (four-space) code blocks are not told apart from text, so "<" in
// one shows as "&lt;": a fenced block is the way to write that code.
export function sanitize(source) {
  var lines = normalize(source).split("\n")
  var out = []
  var fence = null
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (fence) {
      if (isClosingFence(line, fence)) fence = null
      out.push(inert(line))
    } else {
      var marker = fenceAt(line)
      if (marker) {
        fence = marker
        out.push(inert(line))
      } else {
        var destination = definitionDestination(line)
        out.push(escapeOutsideCode(destination === null || isWebLink(destination) ? line : asPlainDefinition(line)))
      }
    }
  }
  return out.join("\n")
}

// The plain text a note starts with, for a list row or a tooltip: no markup,
// one line.
export function excerpt(text, maxLength) {
  var limit = maxLength === undefined ? 80 : maxLength
  var lines = normalize(text).split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
      .replace(/^\s{0,3}#{1,6}\s+/, "")
      .replace(/^\s*(?:[-*+]|\d+\.)\s+(?:\[[ xX]\]\s+)?/, "")
      .replace(/^\s*>\s?/, "")
      .replace(/`+([^`]*)`+/g, "$1")
      .replace(/([*_~]{1,3})(.+?)\1/g, "$2")
      .replace(/\[([^\]]*)\]\([^)]*\)/g, "$1")
      .replace(/^\s*\|/, "")
    line = line.replace(/\s+/g, " ").trim()
    if (line === "") continue
    return line.length > limit ? line.slice(0, limit - 1).replace(/\s+$/, "") + "…" : line
  }
  return ""
}

// Qt's rich text of a rendered note, put right where a note needs it:
//
// - links take `color`: Qt gives a link in Markdown the application's link
//   color, which cannot be set for one note and may not read on its paper;
// - code gets `shade` behind it: Qt marks it with a monospace font only,
//   which says nothing where the whole note is in one;
// - the head of a table is bold throughout: Qt leaves its first cell plain
//   when the table follows other text;
// - the body's own font goes, so the element showing the text decides it.
export function restyle(html, color, shade) {
  var heading = { "xx-large": "x-large", "x-large": "large", "large": "medium" }
  return String(html)
    .replace(/<body style="[^"]*">/, "<body>")
    // Headings sized for a note rather than a page.
    .replace(/font-size:(xx-large|x-large|large);/g, function(match, size) {
      return "font-size:" + heading[size] + ";"
    })
    // Table lines in a hairline of the note's own text color.
    .replace(/<table border="1" style="/g, '<table border="1" style="border-color:' + shade + '; border-style:solid; ')
    // No room above the first line: the note has its own margin.
    .replace(/(<body>\s*<(?:p|h[1-6]|table)\b[^>]*?margin-top:)\d+px/, "$10px")
    .replace(/<span style="[^"]*font-family:'monospace';/g, function(span) {
      return span + " background-color:" + shade + ";"
    })
    .replace(/<table\b[\s\S]*?<\/tr>/g, function(head) {
      return head.replace(/(<p\b[^>]*>)([\s\S]*?)(<\/p>)/g, "$1<b>$2</b>$3")
    })
    .replace(/<a href="[^"]*">[\s\S]*?<\/a>/g, function(anchor) {
      return anchor.replace(/([";]\s*color:)#[0-9a-fA-F]{6,8}/g, "$1" + color)
    })
}

// The only links a rendered note opens: a web address. Anything else a note
// could hold (a file, a command, another scheme) is left as text.
export function isWebLink(link) {
  return /^https?:\/\/\S+$/i.test(String(link === undefined || link === null ? "" : link).trim())
}
