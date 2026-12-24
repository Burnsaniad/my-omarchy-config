// A note cut into the pieces the card draws itself: list items with their
// bullets and checkboxes, code blocks, quotes and rules. What is left over is text,
// which Qt renders. Pure functions only, so they run under node --test as
// well as in the shell.

import { fenceAt, isClosingFence } from "./Markdown.mjs"

// A card builds an element per block, on the shell's one thread. Past this the
// rest of a note stays one block of text.
export var MAX_BLOCKS = 150

var ITEM = /^([ \t]*)([-*+]|\d{1,9}[.)])[ \t]+(.*)$/
var TASK = /^\[([ xX])\](?:[ \t]+(.*))?$/
var RULE = /^ {0,3}([-*_])[ \t]*(?:\1[ \t]*){2,}$/
var QUOTE = /^ {0,3}>[ \t]?(.*)$/
var DEFINITION = /^ {0,3}\[[^\]]+\]:[ \t]*\S.*$/

function width(indent) {
  return indent.replace(/\t/g, "    ").length
}

// A line that carries on the list item above it rather than starting
// something of its own.
function continues(line) {
  return /^[ \t]{2,}\S/.test(line) && !ITEM.test(line) && !fenceAt(line.trim()) && !QUOTE.test(line.trim())
}

export function split(source) {
  var lines = String(source === undefined || source === null ? "" : source).split("\n")
  var blocks = []
  var text = []
  var definitions = []
  // The indents of the list being read, outermost first, and the number each
  // level of it has reached. Empty outside a list.
  var indents = []
  var numbers = []

  function flush() {
    var joined = text.join("\n").replace(/^\n+|\s+$/g, "")
    if (joined !== "") blocks.push({ type: "text", text: joined })
    text = []
  }
  function endList() {
    indents = []
    numbers = []
  }

  for (var i = 0; i < lines.length; i++) {
    if (blocks.length >= MAX_BLOCKS) {
      text = lines.slice(i)
      break
    }
    var line = lines[i]

    var fence = fenceAt(line)
    if (fence) {
      flush()
      endList()
      var margin = new RegExp("^ {0," + /^ */.exec(line)[0].length + "}")
      var code = []
      for (i++; i < lines.length && !isClosingFence(lines[i], fence); i++) code.push(lines[i].replace(margin, ""))
      blocks.push({ type: "code", text: code.join("\n") })
      continue
    }

    // A line of dashes right under text makes that text a heading, so only
    // one on its own is a rule.
    var rule = RULE.exec(line)
    if (rule && (rule[1] !== "-" || text.length === 0 || text[text.length - 1].trim() === "")) {
      flush()
      endList()
      blocks.push({ type: "rule", text: "" })
      continue
    }

    var item = rule ? null : ITEM.exec(line)
    // Four spaces in, outside a list, is a code block and not a list.
    if (item && (indents.length > 0 || width(item[1]) < 4)) {
      flush()
      var indent = width(item[1])
      while (indents.length > 0 && indent < indents[indents.length - 1]) {
        indents.pop()
        numbers.pop()
      }
      if (indents.length === 0 || indent >= indents[indents.length - 1] + 2) {
        indents.push(indent)
        numbers.push(null)
      }
      var depth = indents.length - 1
      var marker = ""
      if (/\d/.test(item[2])) {
        numbers[depth] = numbers[depth] === null ? parseInt(item[2], 10) : numbers[depth] + 1
        marker = numbers[depth] + "."
      } else {
        numbers[depth] = null
      }
      var task = TASK.exec(item[3])
      var body = task ? task[2] || "" : item[3]
      var at = i
      while (i + 1 < lines.length && continues(lines[i + 1])) body += "\n" + lines[++i].trim()
      blocks.push({ type: "item", text: body, marker: marker, depth: Math.min(depth, 4), checked: task ? task[1] !== " " : null, line: at })
      continue
    }

    var quote = QUOTE.exec(line)
    if (quote) {
      flush()
      endList()
      var quoted = [quote[1]]
      while (i + 1 < lines.length && QUOTE.test(lines[i + 1])) quoted.push(QUOTE.exec(lines[++i])[1])
      blocks.push({ type: "quote", text: quoted.join("\n") })
      continue
    }

    if (DEFINITION.test(line)) definitions.push(line)
    if (line.trim() !== "") endList()
    text.push(line)
  }
  flush()

  // A link named in one block may be defined in another: each block that
  // could use one takes them all.
  if (definitions.length > 0) {
    var all = definitions.join("\n")
    for (var b = 0; b < blocks.length; b++) {
      var block = blocks[b]
      if (block.type !== "code" && block.text.indexOf("[") >= 0 && block.text.indexOf(all) < 0) block.text += "\n\n" + all
    }
  }
  return blocks
}

// The note with the box on one of its lines ticked or unticked. A line that
// holds no box leaves the note as it was.
export function toggleTask(source, line) {
  var lines = String(source).split("\n")
  var item = line >= 0 && line < lines.length ? ITEM.exec(lines[line]) : null
  var task = item ? TASK.exec(item[3]) : null
  if (!task) return String(source)
  var at = lines[line].length - item[3].length
  lines[line] = lines[line].slice(0, at) + (task[1] === " " ? "[x]" : "[ ]") + lines[line].slice(at + 3)
  return lines.join("\n")
}

// Whether text can be shown as it is: nothing in it means anything to
// Markdown, which saves reading it as such.
export function isPlain(text) {
  return !/[*_`~\[\]<>&\\|#]|:\/\/|www\.|\n/.test(String(text))
}
