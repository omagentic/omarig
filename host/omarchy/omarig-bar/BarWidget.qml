// omarig's bar icon: VM state and running rigs, refreshed every 30 s from
// `omarig status --short`. Installed by `omarig setup` (host/desktop.sh), which fills in
// the @@…@@ placeholders. What the VM reports is untrusted (A22 in docs/security.md): only a
// known state word, a plain VM name and a whole number are used, never the text itself.
import QtQuick
import Quickshell.Io
import qs.Ui

BarWidget {
  id: root
  moduleName: "@@PLUGIN_ID@@"

  readonly property string omarig: "@@OMARIG@@"
  readonly property string menuCommand: "omarchy-launch-or-focus-tui --app-id=TUI.float " + omarig + " menu --popup"

  property string vmName: "@@VM_NAME@@"
  property string vmState: "missing"
  property int rigs: -1

  readonly property string tip: {
    if (vmState === "running") {
      if (rigs < 0) return "omarig: VM " + vmName + " running"
      return "omarig: VM " + vmName + " running, " + (rigs === 0 ? "no rigs" : (rigs === 1 ? "1 rig" : rigs + " rigs"))
    }
    if (vmState === "stopped") return "omarig: VM " + vmName + " stopped"
    return "omarig: no VM yet"
  }

  // Reads the one JSON line of `omarig status --short`; anything unexpected means "no VM yet".
  function apply(output) {
    var state = "missing", count = -1, name = vmName
    try {
      var data = JSON.parse(String(output).trim())
      if (data.state === "running" || data.state === "stopped" || data.state === "missing") state = data.state
      if (typeof data.rigs === "number" && data.rigs >= 0 && data.rigs < 10000 && Math.floor(data.rigs) === data.rigs) count = data.rigs
      if (typeof data.vm === "string" && /^[A-Za-z0-9-]{1,40}$/.test(data.vm)) name = data.vm
    } catch (e) {}
    vmState = state
    rigs = state === "running" ? count : -1
    vmName = name
  }

  function refresh() {
    if (!probe.running) probe.running = true
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // A refresh is skipped while the last one still runs, so slow connections never pile up.
  Process {
    id: probe
    command: [root.omarig, "status", "--short"]
    stdout: StdioCollector {
      onStreamFinished: root.apply(text)
    }
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // Robot (U+F06A9, as a surrogate pair) and shield: agents, isolated. A dot when the VM is stopped.
    text: root.vmState === "stopped" ? "\uDB81\uDEA9 \uf132 \u00b7" : "\uDB81\uDEA9 \uf132"
    dimmed: root.vmState !== "running" || root.rigs === 0
    tooltipText: root.tip
    horizontalMargin: 7.5
    onPressed: function(button) {
      if (!root.bar) return
      if (button === Qt.RightButton) root.bar.run(root.menuCommand + " --page v")
      else root.bar.run(root.menuCommand)
      refreshLater.restart()
    }
  }

  // Look again shortly after a click: the menu may have started or stopped the VM.
  Timer {
    id: refreshLater
    interval: 15000
    onTriggered: root.refresh()
  }
}
