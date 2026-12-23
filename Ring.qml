import QtQuick
import QtQuick.Shapes
import qs.Commons

// The mark: a ring with one arc per thread, each in its state's color, that
// turns a notch when an agent takes a step. When something is over or needs
// you it closes into a disc with a sign on it.
Item {
  id: ring

  property real size: 16
  property var colors: []
  // "" (the ring), or the sign on the disc: "?", "!", "x", "check", "wait".
  property string sign: ""
  property color tint: "white"
  property color signInk: "black"
  property real stroke: Math.max(2, size / 8)
  // Where the ring has turned to, in all. It glides there; with live off (a bar
  // nobody can see) it is simply there.
  property real turn: 0
  property bool live: true
  property var signCurve: Style.easeOut

  readonly property int count: Math.min(6, colors.length)
  readonly property bool solid: sign !== ""
  readonly property real reach: (size - stroke) / 2
  // Round caps reach into the gap, so it is measured from their ends.
  // One arc alone gets a little more, so its turning shows, but not so much
  // that the ring looks empty.
  readonly property real gap: count < 2 ? 50 : (stroke * 2.1) / reach * 180 / Math.PI

  // The glide is an animator's: it runs where the ring is drawn, on every frame
  // of the screen, and costs no script. The fades are plain animations: an
  // animator started in a window that is not shown yet may never finish, and
  // would leave the ring unseen.
  property bool made: false
  property real turned: 0
  Component.onCompleted: { turned = turn; spinner.rotation = turn % 360; made = true; settle() }
  onTurnChanged: {
    if (!made) return
    var by = turn - turned, from = turned % 360
    turned = turn
    spin.stop()
    if (!live || Style.duration(100) === 0) { spinner.rotation = turn % 360; return }
    spinner.rotation = from
    spin.from = from
    spin.to = from + by
    spin.start()
  }
  // An InOutCubic of 460 ms without its first and last fifth, which together
  // move the arcs less than a pixel and cost as many frames as the rest: every
  // frame costs the same, however little moves in it.
  RotationAnimator { id: spin; target: spinner; duration: 276; easing.type: Easing.Bezier; easing.bezierCurve: [0.1667, 0.0513, 0.3333, 0.1795, 0.5, 0.5, 0.6667, 0.8205, 0.8333, 0.9487, 1, 1] }

  // The disc keeps its face while it fades back into the ring.
  property string face: ""
  property color faceTint: "white"
  property bool lingers: false
  function settle() { if (solid) { face = sign; faceTint = tint; lingers = false } }
  onSignChanged: settle()
  onTintChanged: settle()
  onSolidChanged: {
    settle()
    if (!solid && made && live && Style.duration(100) > 0) { lingers = true; fade.restart() }
  }
  Timer { id: fade; interval: 220; onTriggered: ring.lingers = false }

  implicitWidth: size
  implicitHeight: size

  // A ripple, once, for the moment something starts to need you.
  function ping() { ripple.active = false; ripple.active = Style.duration(100) > 0 }
  Loader {
    id: ripple
    active: false
    anchors.fill: parent
    sourceComponent: Rectangle {
      id: wave
      radius: width / 2
      color: "transparent"
      border.width: ring.stroke * 0.75
      border.color: ring.tint
      ParallelAnimation {
        running: true
        NumberAnimation { target: wave; property: "scale"; from: 1; to: 1.9; duration: Style.duration(620); easing.type: Easing.OutCubic }
        NumberAnimation { target: wave; property: "opacity"; from: 0.7; to: 0; duration: Style.duration(620); easing.type: Easing.OutCubic }
        onFinished: ripple.active = false
      }
    }
  }

  Item {
    id: spinner
    anchors.fill: parent
    // Under the disc it stays, so the one fades into the other.
    opacity: ring.solid ? 0 : 1
    visible: !ring.solid || ring.lingers || opacity > 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(200) } }

    Repeater {
      model: ring.count
      Shape {
        id: arc
        required property int index
        // A thread that comes or goes makes the others give way or close up.
        property real sweep: Math.max(8, 360 / Math.max(1, ring.count) - ring.gap)
        property real start: -90 + ring.gap / 2 + index * 360 / Math.max(1, ring.count)
        property color ink: ring.colors[index] || "transparent"
        Behavior on sweep { NumberAnimation { duration: Style.duration(320); easing.type: Easing.OutCubic } }
        Behavior on start { NumberAnimation { duration: Style.duration(320); easing.type: Easing.OutCubic } }
        Behavior on ink { ColorAnimation { duration: Style.duration(200) } }
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        opacity: ring.made && ring.live ? 0 : 1
        Component.onCompleted: opacity = 1
        Behavior on opacity { NumberAnimation { duration: Style.duration(260) } }
        ShapePath {
          fillColor: "transparent"
          strokeColor: arc.ink
          strokeWidth: ring.stroke
          capStyle: ShapePath.RoundCap
          PathAngleArc {
            centerX: ring.size / 2; centerY: ring.size / 2
            radiusX: ring.reach; radiusY: ring.reach
            startAngle: arc.start
            sweepAngle: arc.sweep
          }
        }
      }
    }
  }

  // Signs are drawn, not typed: a font's own never sit dead center.
  readonly property var signs: ({
    check: "M4.8 8.3 L7 10.5 L11.3 5.9",
    x: "M5.5 5.5 L10.5 10.5 M10.5 5.5 L5.5 10.5",
    wait: "M8 4.6 L8 8.2 L10.6 9.8",
    "!": "M8 4.2 L8 8.6 M8 11.5 L8 11.55",
    "?": "M5.9 6.1 C6 3.2 10.1 3.2 10.1 6 C10.1 7.6 8 7.4 8 9 M8 11.5 L8 11.55"
  })
  Loader {
    active: ring.solid || ring.lingers
    anchors.fill: parent
    sourceComponent: Rectangle {
      id: disc
      radius: width / 2
      color: ring.faceTint
      antialiasing: true
      scale: 0.7
      opacity: 0
      Component.onCompleted: { shows = Qt.binding(function() { return ring.solid }); pen = 1 }
      property bool shows: false
      onShowsChanged: { scale = shows ? 1 : 0.7; opacity = shows ? 1 : 0 }
      Behavior on color { ColorAnimation { duration: Style.duration(200) } }
      Behavior on opacity { NumberAnimation { duration: Style.duration(disc.shows ? 120 : 200) } }
      Behavior on scale { NumberAnimation { duration: Style.duration(260); easing.type: Easing.Bezier; easing.bezierCurve: ring.signCurve } }
      // A tick is drawn from its short end.
      property real pen: ring.face === "check" ? 0 : 1
      Behavior on pen { SequentialAnimation { PauseAnimation { duration: Style.duration(100) } NumberAnimation { duration: Style.duration(240); easing.type: Easing.OutCubic } } }
      Shape {
        width: 16; height: 16
        scale: ring.size / 16
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          fillColor: "transparent"
          strokeColor: ring.signInk
          strokeWidth: Math.max(1.9, 1.6 * 16 / ring.size)
          capStyle: ShapePath.RoundCap
          joinStyle: ShapePath.RoundJoin
          strokeStyle: disc.pen < 1 ? ShapePath.DashLine : ShapePath.SolidLine
          dashPattern: [9.6 / strokeWidth, 9.6 / strokeWidth]
          dashOffset: (1 - disc.pen) * 9.6 / strokeWidth
          PathSvg { path: ring.signs[ring.face] || "" }
        }
      }
    }
  }
}
