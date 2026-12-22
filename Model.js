// Pure helpers for Bluetooth Fast Pair plugin (no live QObject refs in row models).

function toArray(values) {
  if (!values) return []
  if (Array.isArray(values)) return values.slice()
  var length = Number(values.length || 0)
  if (!isFinite(length) || length <= 0) return []
  var list = []
  for (var i = 0; i < length; i++) list.push(values[i])
  return list
}

function deviceLabel(device) {
  if (!device) return ""
  return String(device.deviceName || device.name || "").trim()
}

function isUuidLike(value) {
  var text = String(value || "").trim()
  if (text === "") return false
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(text)
    || /^[0-9a-f]{32}$/i.test(text)
    || /^0x[0-9a-f]{4,32}$/i.test(text)
    || /^0000[0-9a-f]{4}-0000-1000-8000-00805f9b34fb$/i.test(text)
}

function isAddressLike(value) {
  var text = String(value || "").trim()
  return /^([0-9a-f]{2}[:-]){5}[0-9a-f]{2}$/i.test(text)
}

function hasHumanName(device) {
  var label = deviceLabel(device)
  return label !== "" && !isUuidLike(label) && !isAddressLike(label)
}

// Neutralize HTML/QML markup characters before passing untrusted device names
// into shared tooltip sinks whose Text format we don't control.
function safePlainText(value, maxLen) {
  var s = String(value || "")
  s = s.replace(/[\r\n\t]+/g, " ").replace(/</g, "‹").replace(/>/g, "›").trim()
  var limit = maxLen && maxLen > 0 ? maxLen : 64
  if (s.length > limit) s = s.slice(0, limit - 1) + "…"
  return s
}

function deviceKind(name, icon) {
  var blob = (String(name || "") + " " + String(icon || "")).toLowerCase()
  if (/buds|airpod|earbud|earphone|tws|pod|freebuds|galaxy buds|pixel buds|beats studio buds/.test(blob)) {
    return "earbuds"
  }
  if (/headphone|headset|wh-1000|xm[0-9]|bose qc|audio-head/.test(blob)) {
    return "headphones"
  }
  if (/speaker|soundbar|boom|flip|charge|jbl|audio-card/.test(blob)) {
    return "speaker"
  }
  if (/mouse|trackpad|mx master|input-mouse/.test(blob)) {
    return "mouse"
  }
  if (/keyboard|keychron|input-keyboard/.test(blob)) {
    return "keyboard"
  }
  if (/watch|band|wear|fitbit/.test(blob)) {
    return "watch"
  }
  if (/controller|gamepad|xbox|dualsense|dualshock|joy-con|input-gaming/.test(blob)) {
    return "gamepad"
  }
  if (/phone|pixel|iphone|android|galaxy|redmi|oneplus/.test(blob)) {
    return "phone"
  }
  return "generic"
}

function deviceGlyph(name, icon) {
  var kind = deviceKind(name, icon)
  if (kind === "earbuds") return "󱡏"
  if (kind === "headphones") return "󰋋"
  if (kind === "speaker") return "󰓃"
  if (kind === "mouse") return "󰍽"
  if (kind === "keyboard") return "󰌌"
  if (kind === "watch") return "󰖉"
  if (kind === "gamepad") return "󰊗"
  if (kind === "phone") return "󰄜"
  return "󰂯"
}

function batteryPercent(row) {
  if (!row || !row.batteryAvailable) return -1
  var pct = Math.round(Number(row.battery || 0) * 100)
  if (!isFinite(pct)) return -1
  if (pct < 0) return 0
  if (pct > 100) return 100
  return pct
}

function batteryGlyph(pct) {
  var ramp = ["󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹"]
  if (pct < 0) return "󰂯"
  var idx = Math.floor(pct / 10)
  if (idx >= ramp.length) idx = ramp.length - 1
  if (idx < 0) idx = 0
  return ramp[idx]
}

// Primitives-only projection so BlueZ churn never invalidates a live QObject
// held inside a Repeater delegate.
function deviceRow(d) {
  if (!d) return null
  var label = deviceLabel(d)
  var icon = String(d.icon || "")
  return {
    address: String(d.address || ""),
    name: label,
    icon: icon,
    glyph: deviceGlyph(label, icon),
    kind: deviceKind(label, icon),
    connected: !!d.connected,
    paired: !!(d.paired || d.bonded || d.trusted),
    pairing: !!d.pairing,
    state: d.state !== undefined ? Number(d.state) : -1,
    batteryAvailable: !!d.batteryAvailable,
    battery: d.battery !== undefined ? Number(d.battery) : 0
  }
}

function isAudioDevice(device) {
  if (!device) return false
  var label = deviceLabel(device)
  var icon = String(device.icon || "").toLowerCase()
  if (icon.indexOf("audio-") === 0) return true
  var kind = deviceKind(label, icon)
  return kind === "earbuds" || kind === "headphones" || kind === "speaker"
}

function isNearbyAvailable(device) {
  if (!device) return false
  if (device.blocked === true) return false
  // When BlueZ exposes connectable=false, skip it as unavailable/busy.
  if (device.connectable === false) return false
  return true
}

function parseDeclinedFile(raw) {
  var result = ({})
  var text = String(raw || "").trim()
  if (text === "") return result
  try {
    var parsed = JSON.parse(text)
    if (!Array.isArray(parsed)) return result
    var max = Math.min(parsed.length, 200)
    for (var i = 0; i < max; i++) {
      var addr = String(parsed[i] || "").trim().toLowerCase()
      if (isAddressLike(addr)) result[addr] = true
    }
  } catch (e) {}
  return result
}

function serializeDeclinedMap(map) {
  var list = []
  for (var k in map || {}) {
    var addr = String(k || "").trim().toLowerCase()
    if (map[k] && isAddressLike(addr)) list.push(addr)
  }
  list.sort()
  if (list.length > 200) list = list.slice(0, 200)
  return JSON.stringify(list, null, 2) + "\n"
}

function declinedCount(map) {
  var n = 0
  for (var k in map || {}) {
    if (map[k] && isAddressLike(k)) n++
  }
  return n
}

function deviceLists(devices, declinedMap) {
  var values = toArray(devices)
  var connected = []
  var paired = []
  var nearby = []
  var seen = {}
  var declined = declinedMap || ({})

  for (var i = 0; i < values.length; i++) {
    var d = values[i]
    if (!d || !hasHumanName(d) || !isAudioDevice(d)) continue
    var row = deviceRow(d)
    var key = row.address.toLowerCase()
    if (!key) continue
    var priority = row.connected ? 2 : row.paired ? 1 : 0
    if (priority === 0 && (declined[key] || !isNearbyAvailable(d))) continue
    var prev = seen[key]
    if (!prev || priority > prev.priority) {
      seen[key] = { row: row, priority: priority }
    }
  }

  for (var k in seen) {
    var entry = seen[k]
    if (entry.priority === 2) connected.push(entry.row)
    else if (entry.priority === 1) paired.push(entry.row)
    else nearby.push(entry.row)
  }

  var byName = function(a, b) { return a.name.localeCompare(b.name) }
  connected.sort(byName)
  paired.sort(byName)
  nearby.sort(byName)

  return { connected: connected, paired: paired, nearby: nearby }
}

function isInternalDefaultSink(node) {
  if (!node) return false
  var name = String(node.name || "").toLowerCase()
  var props = node.properties || {}
  var desc = String(node.description || props["node.description"] || "").toLowerCase()
  var bus = String(props["device.bus"] || "").toLowerCase()
  if (name.indexOf("bluez") !== -1 || name.indexOf("usb") !== -1 || name.indexOf("hdmi") !== -1) return false
  if (bus === "bluetooth" || bus === "usb") return false
  if (desc.indexOf("bluetooth") !== -1 || desc.indexOf("headset") !== -1 || desc.indexOf("headphone") !== -1 || desc.indexOf("buds") !== -1 || desc.indexOf("usb") !== -1 || desc.indexOf("hdmi") !== -1) return false
  return name.indexOf("alsa_output.pci-") === 0 || desc.indexOf("built-in audio") !== -1
}

function isVirtualSink(node) {
  if (!node) return true
  var name = String(node.name || "").toLowerCase()
  return name === "" || name === "auto_null" || name.indexOf("dummy") !== -1 || name.indexOf("easyeffects") !== -1
}

function hasExternalAudioSink(nodes, defaultSink) {
  var list = toArray(nodes)
  var defaultName = defaultSink && defaultSink.name ? String(defaultSink.name) : ""
  for (var i = 0; i < list.length; i++) {
    var n = list[i]
    if (!n || !n.isSink || n.isStream || isVirtualSink(n)) continue
    if (!isInternalDefaultSink(n)) return true
    if (defaultName && String(n.name || "") !== defaultName) return true
  }
  return false
}

function pruneCooldownMap(map, nowMs, ttlMs, maxEntries) {
  var entries = []
  for (var k in map || {}) {
    var ts = Number(map[k] || 0)
    if (ts > 0 && (nowMs - ts) < ttlMs) {
      entries.push({ key: k, ts: ts })
    }
  }
  var limit = maxEntries && maxEntries > 0 ? maxEntries : 40
  if (entries.length > limit) {
    entries.sort(function(a, b) { return b.ts - a.ts })
    entries = entries.slice(0, limit)
  }
  var next = ({})
  for (var i = 0; i < entries.length; i++) {
    next[entries[i].key] = entries[i].ts
  }
  return next
}

function parseBluezSignalAddress(line) {
  var text = String(line || "")
  // Only react to live advertising/RSSI/availability updates on a BlueZ Device1 object.
  if (text.indexOf("org.bluez.Device1") === -1) return ""
  if (text.indexOf("'RSSI'") === -1 && text.indexOf("'TxPower'") === -1 && text.indexOf("'AdvertisingData'") === -1 && text.indexOf("'ManufacturerData'") === -1 && text.indexOf("'ServiceData'") === -1) {
    return ""
  }
  var m = text.match(/\/org\/bluez\/[^\/\s:]+\/dev_([0-9A-Fa-f]{2}(?:_[0-9A-Fa-f]{2}){5})\b/)
  if (!m) return ""
  return m[1].replace(/_/g, ":").toLowerCase()
}

if (typeof module !== "undefined") {
  module.exports = {
    toArray: toArray,
    deviceLabel: deviceLabel,
    hasHumanName: hasHumanName,
    safePlainText: safePlainText,
    deviceKind: deviceKind,
    deviceGlyph: deviceGlyph,
    batteryPercent: batteryPercent,
    batteryGlyph: batteryGlyph,
    deviceRow: deviceRow,
    deviceLists: deviceLists,
    isAudioDevice: isAudioDevice,
    isNearbyAvailable: isNearbyAvailable,
    parseDeclinedFile: parseDeclinedFile,
    serializeDeclinedMap: serializeDeclinedMap,
    declinedCount: declinedCount,
    parseBluezSignalAddress: parseBluezSignalAddress,
    isInternalDefaultSink: isInternalDefaultSink,
    hasExternalAudioSink: hasExternalAudioSink,
    pruneCooldownMap: pruneCooldownMap
  }
}
