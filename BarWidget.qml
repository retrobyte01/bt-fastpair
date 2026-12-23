import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "dih.bt-fastpair"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // Interactive popup card state (from clicking the bar icon)
  property bool popupOpen: false
  // Floating Android Fast Pair bottom sheet state (auto-opens on connect or preview)
  property bool sheetOpen: false
  property bool sheetDemo: false
  property bool sheetHovered: false
  property bool autoPopupEnabled: true
  property int sheetGeneration: 0
  property real sheetOpenedAt: 0
  readonly property int sheetClickGuardMs: 250
  property var sheetDevice: ({
    address: "",
    name: "",
    glyph: "󱡏",
    kind: "earbuds",
    connected: false,
    paired: false,
    batteryAvailable: false,
    battery: 0
  })

  // Track which addresses were already connected / seen so we don't fire popups
  // on startup or repeatedly spam a dismissed nearby device.
  property bool initialized: false
  property bool nearbyInitialized: false
  // Enabled by default on boot; automatically pauses while an external audio device is connected.
  property bool autoScanEnabled: true
  property bool autoScanBurstActive: false
  readonly property int nearbyCooldownMs: 120000
  readonly property int nearbyCooldownMax: 40
  property var lastConnectedMap: ({})
  property var nearbyCooldownMap: ({})
  property var declinedMap: ({})
  readonly property int declinedTotal: Model.declinedCount(declinedMap)
  property var pendingActions: ({})
  property bool owesDiscoveryStop: false
  property real sheetProgress: 1.0

  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool btEnabled: !!(adapter && adapter.enabled)
  readonly property bool btDiscovering: !!(adapter && adapter.discovering)
  readonly property var rawDevices: Bluetooth.devices ? Bluetooth.devices.values : []
  readonly property var pipewireNodes: Pipewire.nodes ? Pipewire.nodes.values : []
  readonly property var defaultAudioSink: Pipewire.defaultAudioSink
  property FileView declinedFile: FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy/bt-fastpair-declined.json"
    atomicWrites: true
    printErrors: false
    onLoaded: root.declinedMap = Model.parseDeclinedFile(text())
    onLoadFailed: root.declinedMap = ({})
  }

  readonly property var groups: Model.deviceLists(rawDevices, declinedMap)
  readonly property var connectedRows: groups.connected || []
  readonly property var pairedRows: groups.paired || []
  readonly property var nearbyRows: groups.nearby || []
  readonly property var heroRow: connectedRows.length > 0 ? connectedRows[0] : (pairedRows.length > 0 ? pairedRows[0] : null)

  // Pause background auto-scan when any non-default / external audio device is connected.
  readonly property bool btAudioConnected: {
    for (var i = 0; i < connectedRows.length; i++) {
      var k = connectedRows[i].kind
      if (k === "earbuds" || k === "headphones" || k === "speaker") return true
    }
    return false
  }
  readonly property bool externalAudioConnected: btAudioConnected || Model.hasExternalAudioSink(pipewireNodes, defaultAudioSink)

  // Top bar icon: AirPods/earbuds icon when disconnected, device-specific glyph when connected.
  readonly property string barIcon: {
    if (!adapter || !adapter.enabled) return "󱡑"
    if (connectedRows.length > 0) return connectedRows[0].glyph === "󰂯" ? "󱡏" : connectedRows[0].glyph
    return "󱡒"
  }

  readonly property string safeTooltip: {
    if (!adapter || !adapter.enabled) return strings.t("tooltip.off")
    if (connectedRows.length > 0) {
      return strings.t("tooltip.connected").arg(Model.safePlainText(connectedRows[0].name, 48))
    }
    return strings.t("tooltip.idle")
  }

  readonly property color accentColor: Commons.Color.accent
  readonly property color surfaceColor: Commons.Color.background
  readonly property color cardColor: Util.alpha(Commons.Color.popups.text, 0.08)
  readonly property color cardStrongColor: Util.alpha(Commons.Color.popups.text, 0.13)
  readonly property color subtleText: Util.alpha(Commons.Color.popups.text, 0.68)
  readonly property color borderColor: Commons.Color.popups.border
  readonly property color urgentColor: Commons.Color.urgent

  function close() {
    popupOpen = false
    stopOwnedDiscovery()
  }

  function dismissSheet() {
    if (sheetDevice && sheetDevice.address && !sheetDevice.connected && !sheetDemo) {
      markNearbyCooldown(sheetDevice.address)
    }
    sheetGeneration += 1
    sheetOpen = false
    sheetDemo = false
    sheetAutoHideTimer.stop()
    sheetProgressAnim.stop()
  }

  function markNearbyCooldown(address) {
    if (!address) return
    var now = Date.now()
    var next = Model.pruneCooldownMap(nearbyCooldownMap, now, nearbyCooldownMs, nearbyCooldownMax - 1)
    next[String(address).toLowerCase()] = now
    nearbyCooldownMap = next
  }

  function isNearbyOnCooldown(address) {
    var key = String(address || "").toLowerCase()
    var ts = nearbyCooldownMap[key]
    if (!ts) return false
    return (Date.now() - ts) < nearbyCooldownMs
  }

  function declineAddress(address) {
    var key = String(address || "").trim().toLowerCase()
    if (key) {
      var next = ({})
      for (var k in declinedMap) next[k] = declinedMap[k]
      next[key] = true
      declinedMap = next
      declinedFile.setText(Model.serializeDeclinedMap(declinedMap))
    }
    sheetGeneration += 1
    sheetOpen = false
    sheetDemo = false
    sheetAutoHideTimer.stop()
    sheetProgressAnim.stop()
  }

  function clearDeclined() {
    declinedMap = ({})
    nearbyCooldownMap = ({})
    declinedFile.setText("[]\n")
  }

  function deviceForAddress(address) {
    if (!address) return null
    var target = String(address).toLowerCase()
    var list = Model.toArray(rawDevices)
    for (var i = 0; i < list.length; i++) {
      var d = list[i]
      if (d && String(d.address || "").toLowerCase() === target) return d
    }
    return null
  }

  function setPending(address, action) {
    var next = ({})
    for (var k in pendingActions) next[k] = pendingActions[k]
    if (action) next[address] = action
    else delete next[address]
    pendingActions = next
  }

  function runDeviceAction(address, action, pendingName) {
    if (!address) return
    setPending(address, pendingName)
    Quickshell.execDetached(["omarchy-bluetooth", action, "--", address])
    pendingClearTimer.restart()
  }

  function connectAddress(address, isPaired) {
    var dev = deviceForAddress(address)
    if (dev && dev.connected) return
    var action = (isPaired || (dev && (dev.paired || dev.bonded || dev.trusted))) ? "connect" : "pair"
    runDeviceAction(address, action, "connecting")
  }

  function disconnectAddress(address) {
    var dev = deviceForAddress(address)
    if (dev && !dev.connected) return
    setPending(address, "disconnecting")
    if (dev && dev.disconnect) dev.disconnect()
    Quickshell.execDetached(["omarchy-bluetooth", "disconnect", "--", address])
    pendingClearTimer.restart()
  }

  function toggleAdapter() {
    if (!adapter) return
    if (adapter.enabled) {
      stopOwnedDiscovery()
      adapter.enabled = false
    } else {
      adapter.enabled = true
    }
  }

  function toggleScan() {
    if (!adapter || !adapter.enabled) return
    if (adapter.discovering) {
      autoScanBurstActive = false
      autoScanStopTimer.stop()
      stopOwnedDiscovery()
    } else {
      // Fresh manual scan lets the user re-see nearby devices immediately.
      nearbyCooldownMap = ({})
      owesDiscoveryStop = true
      adapter.discovering = true
    }
  }

  function toggleAutoScan() {
    autoScanEnabled = !autoScanEnabled
    if (!autoScanEnabled) {
      autoScanBurstActive = false
      autoScanStopTimer.stop()
      autoScanPauseTimer.stop()
      if (!popupOpen) stopOwnedDiscovery()
    } else if (adapter && adapter.enabled && !externalAudioConnected) {
      startAutoScanBurst()
    }
  }

  function startAutoScanBurst() {
    if (!autoScanEnabled || !adapter || !adapter.enabled || externalAudioConnected) return
    autoScanPauseTimer.stop()
    if (!adapter.discovering) {
      owesDiscoveryStop = true
      autoScanBurstActive = true
      adapter.discovering = true
    }
    autoScanStopTimer.restart()
  }

  function stopOwnedDiscovery() {
    if (owesDiscoveryStop && adapter && adapter.discovering) {
      adapter.discovering = false
    }
    owesDiscoveryStop = false
    autoScanBurstActive = false
  }

  function snapshotRow(row) {
    if (!row) return null
    return {
      address: String(row.address || ""),
      name: String(row.name || ""),
      icon: String(row.icon || ""),
      glyph: String(row.glyph || "󱡏"),
      kind: String(row.kind || "earbuds"),
      connected: !!row.connected,
      paired: !!row.paired,
      pairing: !!row.pairing,
      state: row.state !== undefined ? Number(row.state) : -1,
      batteryAvailable: !!row.batteryAvailable,
      battery: row.battery !== undefined ? Number(row.battery) : 0
    }
  }

  function showFastPairSheet(row, demo, allowReplace) {
    // Never allow background events to swap out an already-open sheet's target.
    if (sheetOpen && !allowReplace) return false
    var snap = snapshotRow(row)
    if (!snap) return false
    sheetGeneration += 1
    sheetOpenedAt = Date.now()
    sheetDemo = !!demo
    sheetDevice = snap
    sheetProgress = 1.0
    sheetOpen = true
    restartSheetTimer()
    return true
  }

  function currentSheetTarget() {
    if (!sheetOpen || !sheetDevice) return null
    return {
      generation: sheetGeneration,
      demo: sheetDemo,
      address: String(sheetDevice.address || ""),
      connected: !!sheetDevice.connected,
      paired: !!sheetDevice.paired
    }
  }

  function isSheetClickAllowed(target) {
    if (!sheetOpen || !target) return false
    if (target.generation !== sheetGeneration) return false
    if ((Date.now() - sheetOpenedAt) < sheetClickGuardMs) return false
    return true
  }

  function handleSheetPrimaryAction() {
    var target = currentSheetTarget()
    if (!isSheetClickAllowed(target)) return
    if (target.address && !target.demo) {
      if (target.connected) disconnectAddress(target.address)
      else connectAddress(target.address, target.paired)
    }
    dismissSheet()
  }

  function handleSheetSecondaryAction() {
    var target = currentSheetTarget()
    if (!isSheetClickAllowed(target)) return
    if (!target.connected && !target.paired && !target.demo && target.address) {
      declineAddress(target.address)
    } else {
      dismissSheet()
    }
  }

  function previewSheet() {
    popupOpen = false
    if (heroRow) {
      showFastPairSheet({
        address: heroRow.address,
        name: heroRow.name,
        glyph: heroRow.glyph,
        kind: heroRow.kind,
        connected: heroRow.connected,
        paired: heroRow.paired,
        batteryAvailable: true,
        battery: heroRow.batteryAvailable ? heroRow.battery : 0.84
      }, !heroRow.batteryAvailable, true)
    } else {
      showFastPairSheet({
        address: "",
        name: strings.t("sheet.demoName"),
        glyph: "󱡏",
        kind: "earbuds",
        connected: true,
        paired: true,
        batteryAvailable: true,
        battery: 0.84
      }, true, true)
    }
  }

  function restartSheetTimer() {
    sheetAutoHideTimer.stop()
    sheetProgressAnim.stop()
    sheetProgress = 1.0
    if (sheetOpen && !sheetHovered) {
      sheetAutoHideTimer.start()
      sheetProgressAnim.start()
    }
  }

  function syncConnections() {
    var current = ({})
    var newlyConnected = null
    for (var i = 0; i < connectedRows.length; i++) {
      var row = connectedRows[i]
      var key = row.address.toLowerCase()
      current[key] = true
      if (initialized && !lastConnectedMap[key] && !newlyConnected) {
        newlyConnected = row
      }
      if (pendingActions[row.address] === "connecting") setPending(row.address, "")
    }
    for (var addr in pendingActions) {
      if (pendingActions[addr] === "disconnecting" && !current[addr.toLowerCase()]) {
        setPending(addr, "")
      }
    }
    lastConnectedMap = current
    if (!initialized) {
      initialized = true
      return
    }
    // Keep live battery/state synced ONLY for the exact same open device address.
    if (sheetOpen && !sheetDemo && sheetDevice && sheetDevice.address) {
      var updated = null
      var openAddr = String(sheetDevice.address).toLowerCase()
      for (var j = 0; j < connectedRows.length; j++) {
        if (String(connectedRows[j].address || "").toLowerCase() === openAddr) {
          updated = connectedRows[j]
          break
        }
      }
      if (updated) {
        sheetDevice = snapshotRow(updated)
      }
    }
    // Never replace an already-open sheet with a different device from a background event.
    if (autoPopupEnabled && newlyConnected && !sheetOpen) {
      showFastPairSheet(newlyConnected, false, false)
    }
  }

  function syncNearby() {
    if (!nearbyInitialized) {
      var seed = ({})
      var now = Date.now()
      for (var i = 0; i < nearbyRows.length; i++) {
        var addr = String(nearbyRows[i].address || "").toLowerCase()
        if (addr) seed[addr] = now
      }
      nearbyCooldownMap = seed
      nearbyInitialized = true
      return
    }
    if (!autoPopupEnabled || !btEnabled || !btDiscovering) return
    // Never interrupt or replace any already-open sheet during background discovery.
    if (sheetOpen) return

    for (var j = 0; j < nearbyRows.length; j++) {
      var row = nearbyRows[j]
      if (!row || !row.address) continue
      if (declinedMap[String(row.address).toLowerCase()]) continue
      if (isNearbyOnCooldown(row.address)) continue
      if (showFastPairSheet(row, false, false)) {
        markNearbyCooldown(row.address)
      }
      return
    }
  }

  function previewNearbySheet() {
    popupOpen = false
    showFastPairSheet({
      address: "",
      name: strings.t("sheet.demoName"),
      glyph: "󱡏",
      kind: "earbuds",
      connected: false,
      paired: false,
      batteryAvailable: false,
      battery: 0
    }, true, true)
  }

  function handleBluezSignalLine(line) {
    if (!autoPopupEnabled || !btEnabled || !btDiscovering || externalAudioConnected) return
    // Never interrupt or replace any already-open sheet from background D-Bus events.
    if (sheetOpen) return
    var addr = Model.parseBluezSignalAddress(line)
    if (!addr) return
    if (declinedMap[addr]) return
    if (isNearbyOnCooldown(addr)) return

    // Check saved/paired (not connected) audio devices first so returning earbuds pop up!
    for (var i = 0; i < pairedRows.length; i++) {
      var p = pairedRows[i]
      if (p && String(p.address || "").toLowerCase() === addr) {
        if (showFastPairSheet(p, false, false)) {
          markNearbyCooldown(addr)
        }
        return
      }
    }
    // Fall back to unpaired nearby audio devices.
    for (var j = 0; j < nearbyRows.length; j++) {
      var n = nearbyRows[j]
      if (n && String(n.address || "").toLowerCase() === addr) {
        if (showFastPairSheet(n, false, false)) {
          markNearbyCooldown(addr)
        }
        return
      }
    }
  }

  onConnectedRowsChanged: syncConnections()
  onNearbyRowsChanged: syncNearby()
  onExternalAudioConnectedChanged: {
    if (externalAudioConnected) {
      autoScanStopTimer.stop()
      autoScanPauseTimer.stop()
      if (autoScanBurstActive) stopOwnedDiscovery()
    } else if (autoScanEnabled && btEnabled) {
      // Resume background scanning shortly after the audio device disconnects.
      autoScanPauseTimer.restart()
    }
  }
  onBtEnabledChanged: {
    if (!btEnabled) {
      autoScanBurstActive = false
      autoScanStopTimer.stop()
      autoScanPauseTimer.stop()
      owesDiscoveryStop = false
    } else if (autoScanEnabled && !externalAudioConnected) {
      autoScanBootTimer.restart()
    }
  }
  Component.onCompleted: {
    syncConnections()
    syncNearby()
    if (autoScanEnabled && btEnabled && !externalAudioConnected) {
      autoScanBootTimer.restart()
    }
  }
  Component.onDestruction: {
    autoScanBootTimer.stop()
    autoScanStopTimer.stop()
    autoScanPauseTimer.stop()
    stopOwnedDiscovery()
  }

  // Event-driven D-Bus monitor for live RSSI/advertising updates from paired-but-disconnected
  // audio devices (Quickshell.Bluetooth does not expose RSSI directly).
  // Runs ONLY during an active discovery scan while no external audio device is connected.
  Process {
    id: bluezMonitor
    command: ["gdbus", "monitor", "--system", "--dest", "org.bluez"]
    running: root.btEnabled && root.btDiscovering && root.autoPopupEnabled && !root.externalAudioConnected
    stdout: SplitParser {
      onRead: function(line) {
        root.handleBluezSignalLine(line)
      }
    }
  }

  // Give BlueZ a moment after boot/shell start before running the first scan burst.
  Timer {
    id: autoScanBootTimer
    interval: 3000
    onTriggered: root.startAutoScanBurst()
  }

  // Opt-in low-power BLE discovery burst: 5s scan, 60s rest (~92% radio idle).
  // Never starts when autoScanEnabled is false or external audio is connected.
  Timer {
    id: autoScanStopTimer
    interval: 5000
    onTriggered: {
      if (root.autoScanBurstActive && !root.popupOpen) {
        root.stopOwnedDiscovery()
      }
      root.autoScanBurstActive = false
      // Prune expired cooldown entries to keep memory bounded over long uptimes.
      root.nearbyCooldownMap = Model.pruneCooldownMap(
        root.nearbyCooldownMap, Date.now(), root.nearbyCooldownMs, root.nearbyCooldownMax
      )
      if (root.autoScanEnabled && root.btEnabled && !root.externalAudioConnected) {
        autoScanPauseTimer.restart()
      }
    }
  }

  Timer {
    id: autoScanPauseTimer
    interval: 60000
    onTriggered: root.startAutoScanBurst()
  }

  Timer {
    id: pendingClearTimer
    interval: 10000
    onTriggered: root.pendingActions = ({})
  }

  Timer {
    id: sheetAutoHideTimer
    interval: 5500
    onTriggered: root.dismissSheet()
  }

  NumberAnimation {
    id: sheetProgressAnim
    target: root
    property: "sheetProgress"
    from: 1.0
    to: 0.0
    duration: 5500
    easing.type: Easing.Linear
  }

  // Optional IPC: omarchy-shell dih.bt-fastpair preview / previewNearby / dismiss / toggle / toggleAutoScan
  ShellIpc {
    target: "dih.bt-fastpair"
    function preview(): string { root.previewSheet(); return "ok" }
    function previewNearby(): string { root.previewNearbySheet(); return "ok" }
    function dismiss(): string { root.dismissSheet(); return "ok" }
    function toggle(): string { root.popupOpen = !root.popupOpen; return "ok" }
    function toggleAutoScan(): string { root.toggleAutoScan(); return root.autoScanEnabled ? "on" : "off" }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barIcon
    active: root.sheetOpen || root.popupOpen
    tooltipText: root.safeTooltip
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.previewSheet()
      } else {
        root.popupOpen = !root.popupOpen
        if (!root.popupOpen) root.stopOwnedDiscovery()
      }
    }
  }

  // ---------------------------------------------------------------------------
  // 1) Bar-click Android Quick-Sheet PopupCard
  // ---------------------------------------------------------------------------
  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(368))
    contentHeight: popup.fittedContentHeight(panelCol.implicitHeight)

    Column {
      id: panelCol
      width: parent.width
      spacing: Style.space(12)

      // Drag handle pill
      Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        width: Style.space(36)
        height: Style.space(4)
        radius: Style.space(2)
        color: Util.alpha(Commons.Color.popups.text, 0.25)
      }

      // Header row: Bluetooth title + Scan + Power toggle pill
      RowLayout {
        width: parent.width
        spacing: Style.space(8)

        Column {
          Layout.fillWidth: true
          spacing: Style.space(1)

          PlainText {
            text: strings.t("panel.title")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
          }

          PlainText {
            text: {
              if (!root.btEnabled) return strings.t("panel.subtitle.off")
              if (root.btDiscovering) return strings.t("panel.subtitle.scanning")
              if (root.connectedRows.length > 0) {
                return strings.tn("panel.subtitle.connected", root.connectedRows.length)
                  .arg(Commons.I18n.formatNumber(root.connectedRows.length))
              }
              return strings.t("panel.subtitle.on")
            }
            color: root.subtleText
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
        }

        // Scan / Stop pill
        Rectangle {
          visible: root.btEnabled
          radius: Style.space(16)
          height: Style.space(30)
          implicitWidth: scanRow.implicitWidth + Style.space(18)
          color: root.btDiscovering ? Util.alpha(root.accentColor, 0.22) : root.cardColor
          border.width: root.btDiscovering ? 1 : 0
          border.color: root.accentColor

          Row {
            id: scanRow
            anchors.centerIn: parent
            spacing: Style.space(5)
            PlainText {
              text: "󰑐"
              color: root.btDiscovering ? root.accentColor : Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              RotationAnimator on rotation {
                running: root.popupOpen && root.btDiscovering
                from: 0
                to: 360
                duration: 1200
                loops: Animation.Infinite
              }
            }
            PlainText {
              text: root.btDiscovering ? strings.t("panel.stopScan") : strings.t("panel.scan")
              color: root.btDiscovering ? root.accentColor : Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleScan()
          }
        }

        // Power toggle pill
        Rectangle {
          radius: Style.space(16)
          height: Style.space(30)
          implicitWidth: powerLabel.implicitWidth + Style.space(22)
          color: root.btEnabled ? root.accentColor : root.cardStrongColor

          PlainText {
            id: powerLabel
            anchors.centerIn: parent
            text: root.btEnabled ? strings.t("panel.powerOn") : strings.t("panel.powerOff")
            color: root.btEnabled ? Commons.Color.background : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleAdapter()
          }
        }
      }

      // Off state banner
      Rectangle {
        visible: !root.btEnabled
        width: parent.width
        height: offText.implicitHeight + Style.space(24)
        radius: Style.space(16)
        color: root.cardColor

        PlainText {
          id: offText
          anchors.centerIn: parent
          width: parent.width - Style.space(24)
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          text: strings.t("panel.off")
          color: root.subtleText
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }

      // Connected hero cards (Android Fast Pair style)
      Column {
        visible: root.btEnabled && root.connectedRows.length > 0
        width: parent.width
        spacing: Style.space(8)

        PlainText {
          text: strings.t("panel.section.connected")
          color: root.subtleText
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Repeater {
          model: root.connectedRows
          delegate: Rectangle {
            required property var modelData
            readonly property int pct: Model.batteryPercent(modelData)
            readonly property bool disconnecting: root.pendingActions[modelData.address] === "disconnecting"

            width: panelCol.width
            height: heroInner.implicitHeight + Style.space(22)
            radius: Style.space(18)
            color: Util.alpha(root.accentColor, 0.14)
            border.width: 1
            border.color: Util.alpha(root.accentColor, 0.35)

            Column {
              id: heroInner
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.margins: Style.space(12)
              spacing: Style.space(10)

              RowLayout {
                width: parent.width
                spacing: Style.space(12)

                // Circular icon badge with subtle ring
                Rectangle {
                  width: Style.space(46)
                  height: Style.space(46)
                  radius: Style.space(23)
                  color: Util.alpha(root.accentColor, 0.22)
                  border.width: 1
                  border.color: Util.alpha(root.accentColor, 0.45)

                  PlainText {
                    anchors.centerIn: parent
                    text: modelData.glyph
                    color: root.accentColor
                    font.family: Style.font.family
                    font.pixelSize: Style.space(22)
                  }
                }

                Column {
                  Layout.fillWidth: true
                  spacing: Style.space(2)

                  PlainText {
                    width: parent.width
                    elide: Text.ElideRight
                    text: modelData.name
                    color: Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                  }

                  PlainText {
                    text: disconnecting
                      ? strings.t("action.disconnecting")
                      : (pct >= 0
                        ? strings.t("sheet.battery").arg(Commons.I18n.formatNumber(pct))
                        : strings.t("sheet.audioReady"))
                    color: root.subtleText
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                  }
                }

                // Disconnect pill
                Rectangle {
                  radius: Style.space(15)
                  height: Style.space(30)
                  implicitWidth: discLabel.implicitWidth + Style.space(18)
                  color: Commons.Color.popups.text

                  PlainText {
                    id: discLabel
                    anchors.centerIn: parent
                    text: disconnecting ? strings.t("action.disconnecting") : strings.t("action.disconnect")
                    color: Commons.Color.background
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.disconnectAddress(modelData.address)
                  }
                }
              }

              // Material You battery bar when available
              Rectangle {
                visible: pct >= 0
                width: parent.width
                height: Style.space(6)
                radius: Style.space(3)
                color: Util.alpha(Commons.Color.popups.text, 0.16)

                Rectangle {
                  width: parent.width * Math.max(0.04, pct / 100)
                  height: parent.height
                  radius: parent.radius
                  color: pct <= 20 ? root.urgentColor : root.accentColor
                  Behavior on width {
                    NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
                  }
                }
              }
            }
          }
        }
      }

      // Saved / Paired devices
      Column {
        visible: root.btEnabled && root.pairedRows.length > 0
        width: parent.width
        spacing: Style.space(6)

        PlainText {
          text: strings.t("panel.section.paired")
          color: root.subtleText
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Repeater {
          model: root.pairedRows
          delegate: Rectangle {
            required property var modelData
            readonly property bool connecting: root.pendingActions[modelData.address] === "connecting"

            width: panelCol.width
            height: Style.space(52)
            radius: Style.space(14)
            color: rowMouse.containsMouse ? root.cardStrongColor : root.cardColor
            Behavior on color {
              ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
            }

            RowLayout {
              anchors.fill: parent
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)
              spacing: Style.space(10)

              Rectangle {
                width: Style.space(34)
                height: Style.space(34)
                radius: Style.space(17)
                color: Util.alpha(Commons.Color.popups.text, 0.10)

                PlainText {
                  anchors.centerIn: parent
                  text: modelData.glyph
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.space(17)
                }
              }

              Column {
                Layout.fillWidth: true
                spacing: 1
                PlainText {
                  width: parent.width
                  elide: Text.ElideRight
                  text: modelData.name
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  font.bold: true
                }
                PlainText {
                  text: connecting ? strings.t("action.connecting") : strings.t("sheet.paired")
                  color: root.subtleText
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              Rectangle {
                radius: Style.space(14)
                height: Style.space(28)
                implicitWidth: connLabel.implicitWidth + Style.space(16)
                color: root.accentColor

                PlainText {
                  id: connLabel
                  anchors.centerIn: parent
                  text: connecting ? strings.t("action.connecting") : strings.t("action.connect")
                  color: Commons.Color.background
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }

            MouseArea {
              id: rowMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.connectAddress(modelData.address, true)
            }
          }
        }
      }

      // Nearby / discovered devices while scanning
      Column {
        visible: root.btEnabled && root.btDiscovering && root.nearbyRows.length > 0
        width: parent.width
        spacing: Style.space(6)

        PlainText {
          text: strings.t("panel.section.nearby")
          color: root.subtleText
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Repeater {
          model: root.nearbyRows.slice(0, 5)
          delegate: Rectangle {
            required property var modelData
            width: panelCol.width
            height: Style.space(48)
            radius: Style.space(14)
            color: nearbyMouse.containsMouse ? root.cardStrongColor : root.cardColor

            RowLayout {
              anchors.fill: parent
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)
              spacing: Style.space(10)

              PlainText {
                text: modelData.glyph
                color: root.accentColor
                font.family: Style.font.family
                font.pixelSize: Style.space(18)
              }

              PlainText {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: modelData.name
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }

              PlainText {
                text: strings.t("action.pair")
                color: root.accentColor
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            MouseArea {
              id: nearbyMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.connectAddress(modelData.address, false)
            }
          }
        }
      }

      // Empty state
      PlainText {
        visible: root.btEnabled && root.connectedRows.length === 0 && root.pairedRows.length === 0 && !root.btDiscovering
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: strings.t("panel.empty")
        color: root.subtleText
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      // Footer pills wrap cleanly via Flow so text is never clipped.
      Flow {
        width: parent.width
        spacing: Style.space(8)

        Rectangle {
          visible: root.btEnabled
          radius: Style.space(14)
          height: Style.space(28)
          implicitWidth: autoLabel.implicitWidth + Style.space(20)
          color: root.autoScanEnabled
            ? (root.externalAudioConnected ? root.cardStrongColor : root.accentColor)
            : (autoMouse.containsMouse ? root.cardStrongColor : root.cardColor)
          border.width: root.autoScanEnabled && root.externalAudioConnected ? 1 : 0
          border.color: Util.alpha(Commons.Color.popups.text, 0.35)

          PlainText {
            id: autoLabel
            anchors.centerIn: parent
            text: !root.autoScanEnabled
              ? strings.t("panel.autoDetectOff")
              : (root.externalAudioConnected
                ? strings.t("panel.autoDetectPaused")
                : strings.t("panel.autoDetectOn"))
            color: root.autoScanEnabled && !root.externalAudioConnected
              ? Commons.Color.background
              : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          MouseArea {
            id: autoMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleAutoScan()
          }
        }

        // One-click reset for permanently declined audio devices
        Rectangle {
          visible: root.declinedTotal > 0
          radius: Style.space(14)
          height: Style.space(28)
          implicitWidth: clearDeclinedLabel.implicitWidth + Style.space(20)
          color: clearDeclinedMouse.containsMouse ? root.cardStrongColor : root.cardColor

          PlainText {
            id: clearDeclinedLabel
            anchors.centerIn: parent
            text: strings.tn("panel.clearDeclined", root.declinedTotal)
              .arg(Commons.I18n.formatNumber(root.declinedTotal))
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          MouseArea {
            id: clearDeclinedMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.clearDeclined()
          }
        }

        Rectangle {
          radius: Style.space(14)
          height: Style.space(28)
          implicitWidth: prevLabel.implicitWidth + Style.space(20)
          color: prevMouse.containsMouse ? root.cardStrongColor : root.cardColor

          PlainText {
            id: prevLabel
            anchors.centerIn: parent
            text: strings.t("panel.preview")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          MouseArea {
            id: prevMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.previewSheet()
          }
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // 2) Android Fast Pair Floating Bottom Sheet (auto-shows on connect / preview)
  // ---------------------------------------------------------------------------
  OverlayWindow {
    id: fastPairOverlay
    shown: root.sheetOpen
    shownKeyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "dih-bt-fastpair"
    mask: Region { item: sheetCard }

    readonly property int sheetPct: Model.batteryPercent(root.sheetDevice)

    BorderSurface {
      id: sheetCard
      width: Style.space(356)
      height: sheetContent.implicitHeight + Style.space(38)
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Style.space(68)
      radius: Math.max(Style.cornerRadius, Style.space(26))
      color: Util.alpha(root.surfaceColor, 0.99)
      borderSpec: Border.surfaceSpec("popups", "border", Util.alpha(root.accentColor, 0.4), Math.max(1, Style.space(1)))
      clip: true

      opacity: root.sheetOpen ? 1 : 0
      scale: root.sheetOpen ? 1 : 0.96
      transform: Translate {
        y: root.sheetOpen ? 0 : Style.space(14)
        Behavior on y {
          NumberAnimation {
            duration: Style.duration(root.sheetOpen ? 200 : 120)
            easing.type: Easing.Bezier
            easing.bezierCurve: Style.easeOut
          }
        }
      }
      Behavior on opacity {
        NumberAnimation { duration: Style.duration(root.sheetOpen ? 180 : 120); easing.type: Easing.OutCubic }
      }
      Behavior on scale {
        NumberAnimation {
          duration: Style.duration(root.sheetOpen ? 180 : 120)
          easing.type: Easing.Bezier
          easing.bezierCurve: Style.easeOut
        }
      }

      // Pause auto-dismiss while hovering the card
      HoverHandler {
        onHoveredChanged: {
          root.sheetHovered = hovered
          if (hovered) {
            sheetAutoHideTimer.stop()
            sheetProgressAnim.stop()
          } else if (root.sheetOpen) {
            root.restartSheetTimer()
          }
        }
      }

      // Close icon button (top right)
      Rectangle {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: Style.space(14)
        anchors.rightMargin: Style.space(14)
        width: Style.space(28)
        height: Style.space(28)
        radius: Style.space(14)
        color: closeMouse.containsMouse ? root.cardStrongColor : "transparent"
        z: 2

        PlainText {
          anchors.centerIn: parent
          text: "󰅖"
          color: root.subtleText
          font.family: Style.font.family
          font.pixelSize: Style.space(15)
        }

        MouseArea {
          id: closeMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.dismissSheet()
        }
      }

      Column {
        id: sheetContent
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: Style.space(12)
        anchors.leftMargin: Style.space(22)
        anchors.rightMargin: Style.space(22)
        spacing: Style.space(12)

        // Android drag handle pill
        Rectangle {
          anchors.horizontalCenter: parent.horizontalCenter
          width: Style.space(36)
          height: Style.space(4)
          radius: Style.space(2)
          color: Util.alpha(Commons.Color.popups.text, 0.25)
        }

        // Small chip label ("Bluetooth LE")
        PlainText {
          anchors.horizontalCenter: parent.horizontalCenter
          text: strings.t("sheet.label")
          color: root.accentColor
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        // Device hero badge with concentric Material You rings
        Item {
          anchors.horizontalCenter: parent.horizontalCenter
          width: Style.space(104)
          height: Style.space(104)

          Rectangle {
            anchors.centerIn: parent
            width: Style.space(104)
            height: Style.space(104)
            radius: Style.space(52)
            color: Util.alpha(root.accentColor, 0.08)
          }

          Rectangle {
            anchors.centerIn: parent
            width: Style.space(82)
            height: Style.space(82)
            radius: Style.space(41)
            color: Util.alpha(root.accentColor, 0.20)
            border.width: 1
            border.color: Util.alpha(root.accentColor, 0.50)
          }

          PlainText {
            anchors.centerIn: parent
            text: (root.sheetDevice && root.sheetDevice.glyph) ? root.sheetDevice.glyph : "󱡏"
            color: root.accentColor
            font.family: Style.font.family
            font.pixelSize: Style.space(42)
          }
        }

        // Device name
        PlainText {
          anchors.horizontalCenter: parent.horizontalCenter
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          elide: Text.ElideRight
          text: (root.sheetDevice && root.sheetDevice.name) ? root.sheetDevice.name : strings.t("sheet.demoName")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.space(20)
          font.bold: true
        }

        // Connected status pill
        Rectangle {
          anchors.horizontalCenter: parent.horizontalCenter
          height: Style.space(26)
          implicitWidth: statusPillRow.implicitWidth + Style.space(20)
          radius: Style.space(13)
          color: Util.alpha(root.accentColor, 0.15)

          Row {
            id: statusPillRow
            anchors.centerIn: parent
            spacing: Style.space(6)
            PlainText {
              text: root.sheetDevice && root.sheetDevice.connected ? "󰗠" : "󰂯"
              color: root.accentColor
              font.family: Style.font.family
              font.pixelSize: Style.space(14)
            }
            PlainText {
              text: root.sheetDevice && root.sheetDevice.connected
                ? strings.t("sheet.connected")
                : (root.sheetDevice && root.sheetDevice.paired ? strings.t("sheet.paired") : strings.t("sheet.nearby"))
              color: root.accentColor
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
        }

        // Battery readout card (Material tonal container)
        Rectangle {
          width: parent.width
          height: Style.space(44)
          radius: Style.space(14)
          color: root.cardColor

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(14)
            anchors.rightMargin: Style.space(14)
            spacing: Style.space(10)

            PlainText {
              text: Model.batteryGlyph(fastPairOverlay.sheetPct)
              color: fastPairOverlay.sheetPct >= 0 && fastPairOverlay.sheetPct <= 20
                ? root.urgentColor
                : Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.space(18)
            }

            Column {
              Layout.fillWidth: true
              spacing: Style.space(4)

              RowLayout {
                width: parent.width
                PlainText {
                  Layout.fillWidth: true
                  text: fastPairOverlay.sheetPct >= 0
                    ? strings.t("sheet.battery").arg(Commons.I18n.formatNumber(fastPairOverlay.sheetPct))
                    : (root.sheetDevice && !root.sheetDevice.connected
                      ? (root.sheetDevice.paired
                        ? strings.t("sheet.tapToConnect")
                        : strings.t("sheet.tapToPair"))
                      : strings.t("sheet.audioReady"))
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              Rectangle {
                visible: fastPairOverlay.sheetPct >= 0
                width: parent.width
                height: Style.space(5)
                radius: Style.space(3)
                color: Util.alpha(Commons.Color.popups.text, 0.16)

                Rectangle {
                  width: parent.width * Math.max(0.04, fastPairOverlay.sheetPct / 100)
                  height: parent.height
                  radius: parent.radius
                  color: fastPairOverlay.sheetPct <= 20 ? root.urgentColor : root.accentColor
                }
              }
            }
          }
        }

        // Action pills (Android Fast Pair dual buttons)
        RowLayout {
          width: parent.width
          spacing: Style.space(10)

          // Secondary tonal button: Decline (nearby unpaired) or Done (connected/saved)
          Rectangle {
            readonly property bool isNearbyUnpaired: !!(root.sheetDevice && !root.sheetDevice.connected && !root.sheetDevice.paired)
            Layout.fillWidth: true
            height: Style.space(40)
            radius: Style.space(20)
            color: doneMouse.containsMouse ? root.cardStrongColor : root.cardColor

            PlainText {
              anchors.centerIn: parent
              text: parent.isNearbyUnpaired
                ? strings.t("action.decline")
                : (root.sheetDevice && !root.sheetDevice.connected && root.sheetDevice.paired
                  ? strings.t("action.dismissNearby")
                  : strings.t("action.dismiss"))
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }

            MouseArea {
              id: doneMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.handleSheetSecondaryAction()
            }
          }

          // Primary filled pill: Disconnect / Connect / Pair
          Rectangle {
            visible: !!(root.sheetDevice && root.sheetDevice.address)
            Layout.fillWidth: true
            height: Style.space(40)
            radius: Style.space(20)
            color: root.accentColor

            PlainText {
              anchors.centerIn: parent
              text: (root.sheetDevice && root.sheetDevice.connected)
                ? strings.t("action.disconnect")
                : (root.sheetDevice && root.sheetDevice.paired
                  ? strings.t("action.connect")
                  : strings.t("action.pair"))
              color: Commons.Color.background
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.handleSheetPrimaryAction()
            }
          }
        }
      }

      // Auto-dismiss progress line inset inside rounded bottom edge
      Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: Style.space(28)
        anchors.rightMargin: Style.space(28)
        anchors.bottomMargin: Style.space(8)
        height: Style.space(3)
        radius: Style.space(2)
        color: Util.alpha(Commons.Color.popups.text, 0.10)

        Rectangle {
          anchors.left: parent.left
          height: parent.height
          radius: parent.radius
          width: parent.width * Math.max(0, Math.min(1, root.sheetProgress))
          color: Util.alpha(root.accentColor, 0.8)
        }
      }
    }
  }
}
