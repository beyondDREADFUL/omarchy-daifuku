import QtQuick
import QtQuick.Shapes

Item {
  id: root

  property real faceSize: 18
  property color faceColor: "#e6e6e8"
  property color eyeColor: "#1f2029"
  property real gazeX: 0
  property real gazeY: 0
  property real blinkProgress: 0
  property real expression: 0
  property real pulse: 0
  property real smile: 0
  property real lids: 0
  property real wink: 0

  width: faceSize
  height: faceSize
  transformOrigin: Item.Center
  transform: Scale {
    origin.x: root.width / 2
    origin.y: root.height / 2
    xScale: 1 - root.pulse * 0.035
    yScale: 1 + root.pulse * 0.068
  }

  Rectangle {
    anchors.fill: parent
    radius: width / 2
    color: root.faceColor
    antialiasing: true
  }

  Repeater {
    model: 2

    Item {
      id: eye
      required property int index

      readonly property real closed: Math.max(root.blinkProgress, root.lids, root.smile,
        index === 0 ? -root.wink : root.wink)
      readonly property real opening: root.faceSize * (0.36 + 0.07 * root.expression)
      width: root.faceSize * (0.17 + 0.04 * closed)
      height: opening * (1 - closed) + root.faceSize * 0.055 * closed
      x: root.faceSize * (0.5 + (index === 0 ? -0.175 : 0.175)
        + root.gazeX * 0.135) - width / 2
      y: root.faceSize * (0.5 + root.gazeY * 0.14) - height / 2
      Rectangle {
        anchors.fill: parent
        radius: Math.min(width, height) / 2
        color: root.eyeColor
        opacity: 1 - root.smile
        antialiasing: true
      }
      Shape {
        visible: root.smile > 0
        opacity: root.smile
        anchors.centerIn: parent
        width: 4
        height: 3
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          fillColor: "transparent"
          strokeColor: root.eyeColor
          strokeWidth: 1.35
          capStyle: ShapePath.RoundCap
          startX: 0; startY: 2.4
          PathQuad { x: 4; y: 2.4; controlX: 2; controlY: 2.4 - 4 * root.smile }
        }
      }
    }
  }
}
