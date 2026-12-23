import QtQuick
import QtQuick.Effects
import qs.Commons
import qs.Commons as Commons

// Makes a bar card grow out of its icon a little more than Omarchy's own 3%,
// the same way the menu does, and only once the card is really on screen, so
// none of the movement is lost while its window opens. Put it inside a
// KeyboardPanel. Should Omarchy change how its card is built, this finds
// nothing to do and the card opens the normal way.
Item {
  id: root

  required property var panel
  readonly property bool open: panel.open
  readonly property bool onScreen: panel.backingWindowVisible
  property real grown: 1
  property var card: null

  // Taking over from another card in the same part of the bar, it slides over
  // from there instead.
  property bool sliding: false

  function start() {
    if (!card || !open || !onScreen || sliding || growing.running || grown === 1) return
    growing.time = 0
    growing.restart()
  }

  onOpenChanged: {
    growing.stop()
    leaving.stop()
    if (open) {
      sliding = panel.morph < 1 || panel.takingOver
      grown = sliding ? 1 : 0
      start()
    } else leaving.restart()
  }
  onOnScreenChanged: start()

  // Counts frames rather than the clock: the first opening builds the card, and
  // that one slow frame would otherwise swallow the whole movement.
  FrameAnimation {
    id: growing
    property real time: 0
    readonly property real length: Style.duration(240) / 1000
    onTriggered: {
      time += Math.min(frameTime, 0.02)
      var left = length > 0 ? Math.max(0, 1 - time / length) : 0
      root.grown = 1 - left * left * left
      if (left === 0) stop()
    }
  }
  NumberAnimation {
    id: leaving
    target: root; property: "grown"; to: 0.6
    duration: Style.duration(120)
    easing.type: Easing.OutCubic
  }

  Scale {
    id: growth
    origin.x: root.panel.growOrigin.x
    origin.y: root.panel.growOrigin.y
    xScale: 0.92 + 0.08 * root.grown
    yScale: 0.92 + 0.08 * root.grown
  }

  // The soft shadow a Mac puts under what floats. It lies beside the card, not in
  // it, since the card crops what it holds while it changes size.
  RectangularShadow {
    parent: root.card ? root.card.parent : root
    visible: root.card !== null
    z: -1
    x: root.card ? root.card.x : 0
    y: root.card ? root.card.y : 0
    width: root.card ? root.card.width : 0
    height: root.card ? root.card.height : 0
    radius: root.card ? root.card.radius : 0
    opacity: root.card ? root.card.opacity : 0
    blur: Style.space(36)
    spread: -Style.space(3)
    offset: Qt.vector2d(0, Style.space(9))
    // Fainter on light themes, where black weighs more.
    color: Qt.rgba(0, 0, 0, Commons.Color.popups.background.hslLightness > 0.5 ? 0.24 : 0.45)
    transform: Scale {
      origin.x: root.panel.growOrigin ? root.panel.growOrigin.x : 0
      origin.y: root.panel.growOrigin ? root.panel.growOrigin.y : 0
      xScale: growth.xScale
      yScale: growth.yScale
    }
  }

  Component.onCompleted: {
    if (!panel.growOrigin) return
    for (var item = parent, i = 0; item && i < 4; item = item.parent, i++) {
      if (!("shown" in item) || !("borderSpec" in item)) continue
      item.transform = [growth]
      card = item
      if (open) { grown = 0; start() }
      return
    }
  }
}
