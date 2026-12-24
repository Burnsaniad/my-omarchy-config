.pragma library

// Everything Audio Priority decides, as pure functions: no QML, no clock, no
// input or output. Service.qml feeds them; the tests load this file in Node.
//
// A "list" is what is remembered for one direction (output or input):
//   devices    ranked best first: { id, name, icon, via, alias, never }
//   manual     id of the device picked by hand, or ""
//   configured node name of the system default we last knew about
//   connected  ids connected at the last decision
//   gone       id -> time it was noticed missing
//
// A "device" is what is in the machine right now:
//   { id, node, name, icon, via, connected, listed, jack, sensed }
// `id` survives reconnects. `node` is the PipeWire node name that plays it;
// the headphone jack and the speakers of one sound card share a node.

// A device back within this time never left: a Bluetooth headset changing
// profile for a call, a server restart, a cable nudged.
var RETURN_MS = 5000
var MAX_DEVICES = 100
var MAX_STATE_BYTES = 1048576
var MAX_LISTING_BYTES = 1048576
var MAX_LISTING_NODES = 256
var MAX_NODE_PORTS = 64
var GLYPHS = { speaker: "󰓃", headphones: "󰋋", headset: "󰋎", display: "󰍹", microphone: "󰍬", webcam: "󰄀" }
var VIAS = ["builtin", "jack", "usb", "bluetooth", "display", "virtual", "other"]

function emptyList() {
  return { devices: [], manual: "", configured: "", connected: [], gone: {} }
}

// The hand-picked device while it is what keeps the ranking from being followed,
// "" otherwise. (It is remembered for a moment after it disconnects, and it may
// have become the best device anyway.)
function overriding(list) {
  var best = list.devices.find(function(d) { return !d.never && list.connected.includes(d.id) })
  return list.connected.includes(list.manual) && !(best && best.id === list.manual) ? list.manual : ""
}

function indexOfId(devices, id) {
  return devices.findIndex(function(d) { return d.id === id })
}

// ---- The decision ------------------------------------------------------------
//
// input: { devices, configured, inUse, now, paused, pick, automatic }
//   configured  node name the system default is set to now ("" when unknown)
//   inUse       node name really in use now, only used to seed an empty list
//   pick        id just chosen in our own panel, "" otherwise
//   automatic   true when asked to drop the manual choice
// returns { list, target }: the new list, and the node name to make the
// default, "" to leave everything alone.
//
// The manual-choice rule: a device picked by hand stays in use until it
// disconnects, or until a higher-ranked device is newly connected.
function decide(list, input) {
  if (input.automatic) list = Object.assign({}, list, { manual: "", configured: input.configured })
  var connected = input.devices.filter(function(d) { return d.connected })
  // No devices at all is an audio server starting or restarting, never a
  // choice to act on: hold everything until something is there.
  if (connected.length === 0)
    return { list: withDevices(list, input.devices, input), target: "" }

  var next = withDevices(list, input.devices, input)
  var ids = connected.map(function(d) { return d.id })
  var byId = function(id) { return connected.find(function(d) { return d.id === id }) }

  var gone = {}
  for (var id in list.gone)
    if (!ids.includes(id) && recent(list.gone[id], input.now)) gone[id] = list.gone[id]
  list.connected.forEach(function(id) { if (!ids.includes(id)) gone[id] = input.now })
  var fresh = ids.filter(function(id) {
    return !list.connected.includes(id) && !(id in list.gone && recent(list.gone[id], input.now))
  })
  next.connected = ids
  next.gone = gone

  // A default that is neither ours nor the last one seen was set by somebody:
  // the audio panel, a hotkey, another app.
  var picked = byId(input.pick)
  if (!picked && input.configured && input.configured !== list.configured)
    picked = connected.find(function(d) { return d.node === input.configured })

  var best = next.devices.find(function(d) { return !d.never && ids.includes(d.id) })
  var manual = list.manual
  if (picked) {
    // Picking the device the ranking would use anyway is going back to automatic.
    manual = best && picked.id === best.id ? "" : picked.id
  } else if (manual) {
    if (!byId(manual)) {
      // Plugging headphones into a hand-picked sound card is still that card.
      var sibling = connected.find(function(d) { return nodeOf(d.id) === nodeOf(manual) })
      if (sibling) manual = sibling.id
      else if (!(manual in gone)) manual = ""
    } else if (fresh.includes(manual)) {
      manual = ""
    }
    var rank = indexOfId(next.devices, manual)
    if (next.devices.slice(0, Math.max(0, rank)).some(function(d) { return !d.never && fresh.includes(d.id) }))
      manual = ""
  }
  next.manual = manual

  var target = byId(manual) || (best ? byId(best.id) : null)
  if (input.paused && !picked) target = null
  if (target) next.configured = target.node
  else if (input.configured) next.configured = input.configured
  return { list: next, target: target ? target.node : "" }
}

function recent(time, now) { return Math.abs(now - time) <= RETURN_MS }
function nodeOf(id) { return id.split("#")[0] }

// The list with present devices refreshed and unknown ones added where they
// change nothing: last, or beside the other jack of the same card, since
// plugging headphones into it silences its speakers.
function withDevices(list, present, input) {
  var next = Object.assign({}, list, { devices: list.devices.slice() })
  var known = present.filter(function(d) { return d.listed })
  if (next.devices.length === 0) {
    var current = input.configured || input.inUse
    var weight = function(d) { return d.connected ? (d.node === current ? 0 : 1) : 2 }
    known = known.slice().sort(function(a, b) { return weight(a) - weight(b) })
  }
  known.forEach(function(d) {
    var at = indexOfId(next.devices, d.id)
    if (at >= 0) {
      next.devices[at] = Object.assign({}, next.devices[at], { name: d.name, icon: d.icon, via: d.via })
      return
    }
    var sibling = next.devices.findIndex(function(o) { return nodeOf(o.id) === nodeOf(d.id) })
    var record = { id: d.id, name: d.name, icon: d.icon, via: d.via, alias: "", never: false }
    next.devices.splice(sibling < 0 ? next.devices.length : sibling + (d.jack ? 0 : 1), 0, record)
  })
  var ids = present.map(function(d) { return d.id })
  for (var i = next.devices.length - 1; i >= 0 && next.devices.length > MAX_DEVICES; i--)
    if (!ids.includes(next.devices[i].id)) next.devices.splice(i, 1)
  return next
}

// ---- Edits from the panel ----------------------------------------------------

// Changing the ranking is asking for it to be followed, unless a choice by hand
// is visibly in its way.
function ranked(list, devices) {
  return Object.assign({}, list, { devices: devices, manual: overriding(list) })
}

function move(list, id, to) {
  var from = indexOfId(list.devices, id)
  if (from < 0) return list
  var devices = list.devices.slice()
  devices.splice(Math.max(0, Math.min(devices.length - 1, to)), 0, devices.splice(from, 1)[0])
  return ranked(list, devices)
}

function edit(list, id, changes) {
  return ranked(list, list.devices.map(function(d) {
    return d.id === id ? Object.assign({}, d, changes) : d
  }))
}

function forget(list, id) {
  return ranked(list, list.devices.filter(function(d) { return d.id !== id }))
}

// ---- What the panel shows ----------------------------------------------------

function rows(list, present, inUse) {
  var seen = {}
  var manual = overriding(list)
  return list.devices.map(function(d, i) {
    var here = present.find(function(p) { return p.id === d.id })
    var name = d.alias || d.name
    seen[name] = (seen[name] || 0) + 1
    return {
      id: d.id,
      rank: i + 1,
      // Two identical devices: tell them apart by number.
      name: seen[name] > 1 ? name + " (" + seen[name] + ")" : name,
      deviceName: d.name,
      alias: d.alias,
      icon: d.icon,
      via: d.via,
      never: d.never,
      connected: !!here && here.connected,
      inUse: !!here && here.connected && here.node === inUse,
      manual: manual === d.id,
      // Speakers, while headphones are in the jack of the same card.
      silenced: !!here && !here.connected && !here.jack && present.some(function(p) { return p.connected && p.node === here.node }),
      // A device still in the machine would only be added again.
      forgettable: !here
    }
  })
}

// ---- Reading `pactl -f json list sinks|sources` ------------------------------

// Device names are written by whoever made, or renamed, the device.
function cleanText(text, max) {
  return String(text === undefined || text === null ? "" : text)
    .replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]+/g, " ")
    .replace(/\s+/g, " ").trim().slice(0, max || 120)
}

// The devices in one listing, or null when it can't be read.
function parseDevices(json, isOutput) {
  if (typeof json !== "string" || json.length > MAX_LISTING_BYTES) return null
  var nodes
  try { nodes = JSON.parse(json) } catch (e) { return null }
  if (!Array.isArray(nodes)) return null
  var devices = []
  var limit = Math.min(nodes.length, MAX_LISTING_NODES)
  for (var i = 0; i < limit && devices.length < MAX_DEVICES; i++) {
    var node = nodes[i]
    // A sink's monitor isn't a microphone; auto_null is WirePlumber's stand-in
    // for "no sink at all".
    if (!node || typeof node.name !== "string" || node.name.length === 0 || node.name.length > 512 || node.name === "auto_null") continue
    if (!isOutput && node.monitor_source) continue
    var parsed = parseNode(node, isOutput)
    for (var j = 0; j < parsed.length && devices.length < MAX_DEVICES; j++) {
      if (indexOfId(devices, parsed[j].id) < 0) devices.push(parsed[j])
    }
  }
  return devices
}

function parseNode(node, isOutput) {
  var props = isObject(node.properties) ? node.properties : {}
  var rawPorts = Array.isArray(node.ports) ? node.ports : []
  var ports = rawPorts.slice(0, MAX_NODE_PORTS).filter(function(p) {
    return !!p && typeof p === "object" && typeof p.name === "string" && p.name.length > 0 && p.name.length <= 512
  })
  var bluetooth = /^bluez_(?:output|input)\.([0-9A-Fa-f]{2}(?:[_:][0-9A-Fa-f]{2}){5})/.exec(node.name)
  var isVirtual = !bluetooth && (props["node.virtual"] === "true" || !props["device.api"])
  var base = {
    // The rest of a Bluetooth node's name changes with its profile.
    id: bluetooth ? "bluetooth:" + bluetooth[1].replace(/:/g, "_").toUpperCase() : node.name,
    node: node.name,
    name: "",
    icon: "",
    via: bluetooth ? "bluetooth" : isVirtual ? "virtual" : viaOf(props),
    connected: true,
    // Virtual and effect sources are left out of the microphones, but one that
    // was picked by hand is still respected.
    listed: isOutput || !isVirtual,
    jack: false,
    // Its plug can come and go without the node doing so.
    sensed: !bluetooth && ports.some(senses)
  }
  var label = cleanText(node.description || props["node.nick"] || node.name)
    .replace(/ (Analog|Digital) (Stereo|Mono|Surround [\d.]+)/, "").replace(/ Mono$/, "")
  var active = ports.find(function(p) { return p.name === node.active_port })

  // Speakers and headphones on one sound card are ports of one node, and only
  // the active one makes sound. With a jack that senses plugs each is a device.
  if (ports.length > 1 && ports.some(senses)) {
    return ports.map(function(port) {
      var name = cleanText(port.description || port.name)
      return Object.assign({}, base, {
        id: base.id + "#" + port.name,
        name: base.via === "builtin" ? name : label + " " + name,
        icon: iconOf(port, props, isOutput),
        via: senses(port) && base.via === "builtin" ? "jack" : base.via,
        connected: port === active && port.availability !== "not available",
        jack: senses(port)
      })
    })
  }

  base.icon = iconOf(active, props, isOutput)
  if (base.icon === "display") base.via = "display"
  // For HDMI the nickname is the monitor's own name, when it has one.
  var nick = cleanText(props["node.nick"])
  base.name = base.via === "display" && nick && !/^HDMI/i.test(nick) ? nick : label
  base.connected = ports.length === 0 || ports.some(function(p) { return p.availability !== "not available" })
  return [base]
}

function senses(port) {
  return port.availability === "available" || port.availability === "not available"
}

function viaOf(props) {
  var bus = props["device.bus"]
  return bus === "usb" || bus === "bluetooth" ? bus : bus === "pci" || bus === "isa" || bus === "platform" ? "builtin" : "other"
}

function iconOf(port, props, isOutput) {
  var text = [port ? port.type : "", props["device.form_factor"], props["device.icon_name"],
              props["node.name"], props["device.description"], props["device.product.name"]].join(" ").toLowerCase()
  // "Headset Microphone" on a jack is still a headset.
  if (/headset|hands-?free|airpods/.test(text)) return "headset"
  if (/headphone|earphone|earbud/.test(text)) return "headphones"
  if (!isOutput) return /webcam|camera/.test(text) ? "webcam" : "microphone"
  if (port && port.type === "Speaker") return "speaker"
  return /hdmi|displayport/.test(text) ? "display" : "speaker"
}

// ---- Remembering -------------------------------------------------------------

function serialize(state) {
  var kept = function(list) { return Object.assign({}, list, { gone: undefined }) }
  var out = { version: 1, paused: state.paused, output: kept(state.output), input: kept(state.input) }
  var multi = cleanIds(state.multiOutput)
  if (multi.length > 0) out.multiOutput = multi
  return JSON.stringify(out, null, 2) + "\n"
}

// The remembered state, or null when the text isn't one. Anything odd inside an
// otherwise good file is dropped rather than trusted.
function parseState(text) {
  if (text.length > MAX_STATE_BYTES) return null
  var data
  try { data = JSON.parse(text) } catch (e) { return null }
  if (!isObject(data) || data.version !== 1 || !isObject(data.output) || !isObject(data.input)) return null
  var state = { paused: data.paused === true, output: parseList(data.output), input: parseList(data.input) }
  var multi = cleanIds(data.multiOutput)
  if (multi.length > 0) state.multiOutput = multi
  return state
}

function cleanIds(value) {
  if (!Array.isArray(value)) return []
  var out = []
  value.forEach(function(id) {
    if (text(id) && out.indexOf(id) < 0 && out.length < MAX_DEVICES) out.push(id)
  })
  return out
}

function isObject(value) { return !!value && typeof value === "object" && !Array.isArray(value) }
function text(value, max) { return typeof value === "string" && value.length <= (max || 512) ? value : "" }

function parseList(data) {
  var list = emptyList()
  var devices = Array.isArray(data.devices) ? data.devices : []
  devices.slice(0, MAX_DEVICES).forEach(function(d) {
    if (!isObject(d) || !text(d.id) || indexOfId(list.devices, d.id) >= 0) return
    list.devices.push({
      id: d.id,
      name: cleanText(d.name) || d.id,
      icon: Object.keys(GLYPHS).includes(d.icon) ? d.icon : "speaker",
      via: VIAS.includes(d.via) ? d.via : "other",
      alias: cleanText(d.alias),
      never: d.never === true
    })
  })
  list.manual = text(data.manual)
  list.configured = text(data.configured)
  if (Array.isArray(data.connected)) list.connected = data.connected.filter(function(id) { return text(id) }).slice(0, MAX_DEVICES)
  return list
}

if (typeof module !== "undefined") {
  module.exports = { RETURN_MS, MAX_DEVICES, MAX_LISTING_BYTES, MAX_LISTING_NODES, MAX_NODE_PORTS, emptyList, decide, move, edit, forget, rows, overriding, parseDevices, parseState, serialize, cleanText }
}
