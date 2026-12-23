import QtQuick
import qs.Commons
import qs.Ui
import "kit" as Motion

// The pop-up around AgentCard, and its keys. BarWidget makes it when the
// pointer comes near and lets go of it when it is of no use.
KeyboardPanel {
  id: panel

  Motion.Grow { panel: panel }


  required property var widget
  required property Item chip
  readonly property var service: widget.service

  anchorItem: chip
  bar: widget.bar
  owner: widget
  // Opened a moment after it is made, so it grows in like any other.
  property bool ready: false
  open: ready && widget.popupOpen
  focusTarget: keys
  Component.onCompleted: ready = true
  onOpenChanged: {
    if (!open) return
    card.now = Date.now()
    // Kept while it is open.
    card.finished = service ? service.finished : 0
    if (service) service.finished = 0
    card.picked = -1
    card.syncRows()
  }
  onVisibleChanged: if (!visible && !widget.popupOpen) widget.letGo()

  contentWidth: fittedContentWidth(Style.space(360))
  contentHeight: fittedContentHeight(card.implicitHeight, Style.space(680))

  PanelKeyCatcher {
    id: keys
    anchors.fill: parent
    onMoveRequested: function(dx, dy) { if (dy) card.step(dy) }
    onTabRequested: function(direction) { card.step(direction) }
    onActivateRequested: card.activate()
    onCloseRequested: panel.close()

    Timer { interval: 1000; repeat: true; running: panel.visible; onTriggered: card.now = Date.now() }
    // Fresh numbers for as long as somebody looks. Left open for more than ten
    // minutes, nobody does.
    Timer {
      property int ticks: 0
      interval: ticks < 120 ? 5000 : 300000
      repeat: true
      running: panel.visible
      onRunningChanged: ticks = 0
      onTriggered: { ticks++; if (panel.service) panel.service.freshUsage() }
    }
    AgentCard { id: card; width: parent.width; widget: panel.widget; live: panel.visible }
  }
}
