import QtQuick
import qs.Commons

// Words that change like a departure board: only those that differ roll over,
// left to right, so the line is never empty in between. The rolling is done by
// animators, which run where the bar is drawn: every frame of the screen, even
// while the shell is busy, and without a line of script per frame. At rest it
// is one plain text; the pieces that roll are hidden then, and used again.
Item {
  id: ticker

  property string text: ""
  property color color: "white"
  property font font
  // Off (the plain motion preset): the words fade over in place.
  property bool roll: true
  // Off: a change just shows, for a bar nobody can see.
  property bool live: true

  property string before: ""
  property string last: ""
  property bool moving: false
  readonly property real widthNow: metrics.advanceWidth(text)
  // The room it takes: both lines' while they pass each other.
  readonly property real room: moving ? Math.max(metrics.advanceWidth(before), widthNow) : widthNow
  // The tail an ease-out would still have here moves less than a pixel.
  readonly property int rollMs: 300
  implicitWidth: widthNow
  implicitHeight: metrics.height

  Component.onCompleted: last = text
  onTextChanged: {
    if (live && last !== "" && last !== text && Style.duration(100) > 0) {
      before = last
      moving = true
      board.go(before.split(" "), text.split(" "))
      rest.restart()
    } else moving = false
    last = text
  }
  Timer { id: rest; interval: ticker.rollMs + 10; onTriggered: ticker.moving = false }

  FontMetrics { id: metrics; font: ticker.font }

  component Words: Text {
    textFormat: Text.PlainText
    // Qt's usual text switches between gray and colored edges when it is
    // redrawn, a flicker after every roll. This kind keeps one look.
    renderType: Text.NativeRendering
    font: ticker.font
    color: ticker.color
  }

  Words {
    visible: !ticker.moving
    text: ticker.text
  }

  Item {
    id: board
    visible: ticker.moving
    width: ticker.room
    height: metrics.height
    clip: true

    function go(old, now) {
      // The words both lines begin with stay where they are.
      var same = 0, longest = Math.max(old.length, now.length)
      while (same < old.length && old[same] === now[same]) same++
      stays.text = now.slice(0, same).join(" ")
      var need = old.length + now.length - 2 * same
      if (pool.model < need) pool.model = need
      for (var i = 0; i < pool.count; i++) {
        var leaving = i < old.length - same, line = leaving ? old : now
        var at = same + (leaving ? i : i - (old.length - same))
        pool.itemAt(i).go(i < need ? line[at] : "", i < need && at > 0 ? metrics.advanceWidth(line.slice(0, at).join(" ") + " ") : 0, leaving, curve(0.46 * at / longest))
      }
    }
    // An ease-out that starts late: flat until d, so the words follow one
    // another inside one animation.
    function curve(d) {
      var ease = [d + (1 - d) * 0.3, 0.6, d + (1 - d) * 0.65, 1, 1, 1]
      return d > 0 ? [d / 3, 0, d * 2 / 3, 0, d, 0].concat(ease) : ease
    }

    Words { id: stays }
    Repeater {
      id: pool
      model: 0
      Words {
        id: piece
        visible: text !== ""
        function go(word, spot, leaving, path) {
          var away = ticker.roll ? metrics.height * 0.7 : 0
          trip.stop()
          text = word
          x = spot
          y = leaving ? 0 : away
          opacity = leaving ? 1 : 0
          if (word === "") return
          slide.from = y
          slide.to = leaving ? -away : 0
          fade.from = opacity
          fade.to = 1 - opacity
          slide.easing.bezierCurve = fade.easing.bezierCurve = path
          trip.start()
        }
        ParallelAnimation {
          id: trip
          YAnimator { id: slide; target: piece; duration: ticker.rollMs; easing.type: Easing.Bezier }
          OpacityAnimator { id: fade; target: piece; duration: ticker.rollMs; easing.type: Easing.Bezier }
        }
      }
    }
  }
}
