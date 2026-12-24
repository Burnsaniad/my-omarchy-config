.pragma library

// Just enough D-Bus to hear logind announce sleep over Quickshell's Socket, so
// that no helper process has to sit and wait for it.
//
// Socket carries text, so every byte sent must stay below 0x80. That limits
// strings and header arrays to 127 bytes, which u32() enforces.

var MATCH = "type='signal',sender='org.freedesktop.login1',member='PrepareForSleep'"
var HELLO = "\0AUTH EXTERNAL\r\nDATA\r\nBEGIN\r\n"

function u32(n) {
  if (n > 127) throw new Error("D-Bus length " + n + " does not fit in one text byte")
  return String.fromCharCode(n) + "\0\0\0"
}

function pad(text, size) {
  while (text.length % size) text += "\0"
  return text
}

// code: 1 path, 2 interface, 3 member, 6 destination, 8 signature
function field(code, type, value) {
  var length = type === "g" ? String.fromCharCode(value.length) : u32(value.length)
  return String.fromCharCode(code) + "\x01" + type + "\0" + length + value + "\0"
}

function call(serial, member, argument) {
  var body = argument === undefined ? "" : u32(argument.length) + argument + "\0"
  var fields = pad(field(1, "o", "/org/freedesktop/DBus"), 8)
    + pad(field(2, "s", "org.freedesktop.DBus"), 8) + pad(field(3, "s", member), 8)
    + field(6, "s", "org.freedesktop.DBus")
  if (body !== "") fields = pad(fields, 8) + field(8, "g", "s")
  return pad("l\x01\0\x01" + u32(body.length) + u32(serial) + u32(fields.length) + fields, 8) + body
}

// What to send as soon as the socket connects. The bus lets the whole exchange
// be written at once.
function greeting() {
  return HELLO + call(1, "Hello") + call(2, "AddMatch", MATCH)
}

// Takes what has arrived so far; returns the sleep signals in it, oldest first
// (true going to sleep, false awake again), and what to keep for next time.
// The bus is told to send nothing else that contains the signal's name, and a
// signal's one boolean is the last four bytes of its message.
function readSignals(buffer) {
  var signals = []
  for (;;) {
    var at = buffer.indexOf("PrepareForSleep\0")
    if (at < 0) return { signals: signals, rest: buffer.slice(-16) }
    // Other header fields may follow the name, so find where the message ends.
    var next = buffer.slice(at).search(/l\x04[\x00-\x07]\x01/)
    var message = next < 0 ? buffer.slice(at) : buffer.slice(at, at + next)
    var value = message.slice(-4)
    if (value !== "\x01\0\0\0" && value !== "\0\0\0\0") return { signals: signals, rest: buffer.slice(at) }
    signals.push(value === "\x01\0\0\0")
    if (next < 0) return { signals: signals, rest: "" }
    buffer = buffer.slice(at + next)
  }
}
