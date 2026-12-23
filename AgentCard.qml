import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// What is in the pop-up: one sentence, the thread that needs you on a card of
// its own, the others, what is used of Claude, and how the face looks. Groups
// are told apart by space, and color is kept for the state of a thread.
Column {
  id: card

  required property var widget
  property bool live: true
  property real now: Date.now()
  // How many finished since the last look.
  property int finished: 0
  readonly property var service: widget.service
  readonly property var threads: service ? service.threads : []
  readonly property var asks: threads.filter(Model.asking)

  readonly property color surface: Commons.Color.popups.background
  readonly property color ink: Commons.Color.popups.text
  // Quiet text that still reads at 4.5:1.
  readonly property color quiet: Model.readable(String(Qt.tint(ink, Qt.rgba(surface.r, surface.g, surface.b, 0.38))), String(surface), widget.pal.fg, 4.5)
  function shade(alpha) { return Qt.rgba(ink.r, ink.g, ink.b, alpha) }
  // Highlights reach this far past the text, so their corners sit inside the
  // pop-up's own, around the same middle.
  readonly property real reach: Style.space(8)
  readonly property real corner: Style.cornerRadius > 0 ? Math.max(6, Style.cornerRadius - reach) : 0

  spacing: Style.space(20)

  Item {
    visible: false
    Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
    ListModel { id: rows }
  }

  function toneOf(t) { return service ? service.toneOf(t) : t.state }
  // Since when, for those that are still at it.
  function clockOf(t) { return Model.finished(t) || t.state === "stale" || !(t.since > 0) ? "" : Model.elapsed(now - t.since) }

  // ---- The sentence ----
  readonly property string headline: {
    var s = service
    if (!s) return ""
    if (asks.length) return s.inputCount === asks.length ? strings.tn("questions", asks.length).arg(asks.length)
      : asks.length === 1 ? strings.t("perm.other") : strings.tn("needYou", asks.length).arg(asks.length)
    if (stopped) return strings.tn("stopped", stopped).arg(stopped)
    if (s.liveCount) return strings.tn("workingCount", s.liveCount).arg(s.liveCount)
    if (!s.reachable) return strings.t("unreachable")
    if (s.waitingCount) return strings.tn("waitingCount", s.waitingCount).arg(s.waitingCount)
    return s.staleCount ? strings.t("heading.stale") : strings.t("allQuiet")
  }
  // Those that stopped and need a hand.
  readonly property int stopped: threads.filter(function(t) { return Model.stopped(t) && toneOf(t) !== "waiting" && !card.service.isSnoozed(t) }).length
  readonly property string subline: {
    var s = service
    if (!s) return ""
    var parts = []
    if (!s.reachable) parts.push(strings.t("trying"))
    else if ((asks.length || stopped) && s.liveCount) parts.push(strings.tn("workingCount", s.liveCount).arg(s.liveCount))
    if (finished) parts.push(strings.tn("finishedSince", finished).arg(finished))
    if (!parts.length && s.activeCount === 0 && s.reachable) parts.push(strings.t("nothingRunning"))
    return parts.join("  ·  ")
  }

  // ---- The threads ----
  readonly property var lead: service ? Model.urgent(threads.filter(function(t) { return !card.service.isSnoozed(t) }), toneOf) : null
  readonly property var rest: threads.filter(function(t) { return t !== lead })
  onRestChanged: if (live) syncRows()
  Component.onCompleted: syncRows()
  // Kept by thread, so that one that comes, goes or moves is seen to.
  function syncRows() {
    if (!card.service) return
    var want = card.rest, keysOf = want.map(function(t) { return t.host + "|" + t.id })
    for (var i = rows.count - 1; i >= 0; i--) if (keysOf.indexOf(rows.get(i).key) === -1) rows.remove(i)
    for (var j = 0; j < want.length; j++) {
      var json = JSON.stringify(Object.assign({}, want[j], { steps: [], says: card.service.detailOf(want[j]) })), found = -1
      for (var k = j; k < rows.count; k++) if (rows.get(k).key === keysOf[j]) { found = k; break }
      if (found === -1) rows.insert(j, { key: keysOf[j], json: json })
      else {
        if (found !== j) rows.move(found, j, 1)
        if (rows.get(j).json !== json) rows.setProperty(j, "json", json)
      }
    }
  }

  // ---- The keyboard ----
  // -1 nothing yet, 0 the one on top if there is one, then the rows.
  property int picked: -1
  readonly property int first: lead ? 0 : 1
  function step(by) {
    var last = rows.count
    if (last < first) return
    picked = picked < first ? (by > 0 ? first : last) : Math.max(first, Math.min(last, picked + by))
    if (picked > 0) list.positionViewAtIndex(picked - 1, ListView.Contain)
  }
  function activate() {
    var at = picked < first ? first : picked
    if (at === 0) widget.openThread(lead)
    else if (at <= rows.count) widget.openThread(JSON.parse(rows.get(at - 1).json))
  }

  component Label: Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: card.ink
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    font.features: { "tnum": 1 }
  }
  component Note: Label {
    color: card.quiet
    font.pixelSize: Style.font.bodySmall
  }
  component Mark: Ring {
    property var thread: null
    readonly property color hue: thread ? widget.phaseOn(card.toneOf(thread), card.surface) : card.quiet
    size: Math.round(Style.space(14))
    colors: [String(hue)]
    sign: thread ? widget.signOf(thread.state) : ""
    tint: hue
    signInk: Model.inkOn(String(hue))
  }
  // What the pointer or the keys are on.
  component Lit: Rectangle {
    property bool on: false
    property bool pressed: false
    radius: card.corner
    color: card.ink
    opacity: pressed ? 0.14 : on ? 0.08 : 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }
  }

  Column {
    width: parent.width
    spacing: Style.space(2)
    Label { width: parent.width; text: card.headline; font.pixelSize: Style.font.subtitle; font.weight: Font.Bold }
    Note { width: parent.width; visible: text !== ""; text: card.subline }
  }

  // The one that needs you.
  Rectangle {
    id: top
    readonly property var t: card.lead || ({ state: "input", title: "", since: 0, ended: 0, host: "", project: "" })
    readonly property real pad: Style.space(14)
    visible: card.lead !== null
    x: -card.reach
    width: parent.width + 2 * card.reach
    height: topColumn.implicitHeight + 2 * pad
    radius: card.corner
    color: card.shade(0.07)

    Lit { anchors.fill: parent; on: card.picked === 0 || topMouse.containsMouse; pressed: topMouse.pressed }
    MouseArea { id: topMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: widget.openThread(card.lead) }

    Column {
      id: topColumn
      x: top.pad
      y: top.pad
      width: parent.width - 2 * top.pad
      spacing: Style.space(6)
      Item {
        width: parent.width
        height: topTitle.implicitHeight
        Mark { id: topMark; anchors.verticalCenter: parent.verticalCenter; thread: card.lead }
        Label { id: topTitle; x: topMark.width + Style.space(10); width: parent.width - x - topClock.width - Style.space(10); text: top.t.title; font.weight: Font.DemiBold }
        Note { id: topClock; anchors.right: parent.right; anchors.baseline: topTitle.baseline; text: card.lead ? card.clockOf(top.t) : "" }
      }
      Label {
        width: parent.width
        text: card.lead && card.service ? card.service.detailOf(top.t) : ""
        wrapMode: Text.Wrap
        maximumLineCount: 5
      }
      Item {
        width: parent.width
        height: topActions.height + Style.space(6)
        Note {
          anchors.verticalCenter: topActions.verticalCenter
          width: parent.width - topActions.width - Style.space(12)
          text: [top.t.project && top.t.project !== "No project" ? top.t.project : "", top.t.host || ""].filter(function(s) { return s !== "" }).join("  ·  ")
        }
        // The first acts, the others are ways out.
        Row {
          id: topActions
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          spacing: Style.space(8)
          Repeater {
            model: card.lead && card.service ? card.service.rowActions(card.lead) : []
            delegate: Rectangle {
              id: capsule
              required property var modelData
              readonly property bool main: modelData[2] !== ""
              width: capsuleLabel.implicitWidth + Style.space(26)
              height: Math.max(Style.space(26), capsuleLabel.implicitHeight + Style.space(10))
              radius: Style.cornerRadius > 0 ? height / 2 : 0
              color: card.shade(main ? (capsuleMouse.pressed ? 0.72 : capsuleMouse.containsMouse ? 0.88 : 1) : capsuleMouse.pressed ? 0.24 : capsuleMouse.containsMouse ? 0.17 : 0.1)
              Behavior on color { ColorAnimation { duration: Style.duration(120) } }
              Label {
                id: capsuleLabel
                anchors.centerIn: parent
                text: strings.t(capsule.modelData[0])
                color: capsule.main ? Qt.rgba(card.surface.r, card.surface.g, card.surface.b, 1) : card.ink
                font.pixelSize: Style.font.bodySmall
                font.weight: Font.DemiBold
              }
              MouseArea { id: capsuleMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: widget.act(card.lead, capsule.modelData[1]) }
            }
          }
        }
      }
    }
  }

  ListView {
    id: list
    readonly property real rowHeight: Math.round(Style.font.body * 1.4 + Style.font.bodySmall * 1.4 + Style.space(14))
    visible: rows.count > 0
    x: -card.reach
    width: parent.width + 2 * card.reach
    height: Math.min(rows.count, 5) * rowHeight + (rows.count > 5 ? rowHeight / 2 : 0)
    model: rows
    clip: rows.count > 5
    interactive: clip
    boundsBehavior: Flickable.StopAtBounds
    add: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Style.duration(180) } }
    remove: Transition { NumberAnimation { property: "opacity"; to: 0; duration: Style.duration(120) } }
    displaced: Transition {
      NumberAnimation { property: "y"; duration: Style.duration(200); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
      NumberAnimation { property: "opacity"; to: 1; duration: Style.duration(120) }
    }
    move: Transition { NumberAnimation { property: "y"; duration: Style.duration(200); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

    delegate: Item {
      id: row
      required property string json
      required property int index
      readonly property var t: JSON.parse(json)
      readonly property bool dimmed: !!card.service && card.service.isSnoozed(t)
      width: list.width
      height: list.rowHeight

      Lit { anchors.fill: parent; on: card.picked === row.index + 1 || rowMouse.containsMouse; pressed: rowMouse.pressed }
      MouseArea { id: rowMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: widget.openThread(row.t) }
      Mark { id: rowMark; x: card.reach; y: Math.round(rowText.y + (rowTitle.height - height) / 2); thread: row.t; opacity: row.dimmed ? 0.5 : 1 }
      Column {
        id: rowText
        x: rowMark.x + rowMark.width + Style.space(10)
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - x - card.reach
        Item {
          id: rowTitle
          width: parent.width
          height: rowName.implicitHeight
          Label { id: rowName; width: parent.width - rowClock.width - Style.space(10); text: row.t.title; color: row.dimmed ? card.quiet : card.ink }
          Note { id: rowClock; anchors.right: parent.right; anchors.baseline: rowName.baseline; text: card.clockOf(row.t) }
        }
        Note { width: parent.width; text: row.t.says }
      }
    }
  }

  Column {
    visible: usage.count > 0
    width: parent.width
    spacing: Style.space(16)
    Repeater {
      id: usage
      model: card.service ? card.service.usage : []
      UsageMeter {
        required property var modelData
        width: card.width
        use: modelData
        now: card.now
        words: strings
        ink: card.ink
        quiet: card.quiet
        heat: widget.phaseOn("perm", card.surface, 3)
      }
    }
    // Said when T3 Code has not heard from Claude for a while.
    Note {
      readonly property real age: usage.count > 0 && card.service.usage[0].checked > 0 ? card.now - card.service.usage[0].checked : 0
      width: parent.width
      visible: age >= 120000
      text: strings.t("checked").arg(Model.until(Math.floor(age / 60000) * 60000))
    }
  }

  // How the face looks: one control with two halves.
  Rectangle {
    id: looks
    width: parent.width
    height: Style.space(30)
    radius: Style.cornerRadius > 0 ? height / 2 : 0
    color: card.shade(0.07)
    readonly property int inset: 2
    Rectangle {
      x: looks.inset + (widget.faceStyle === "filled" ? width : 0)
      y: looks.inset
      width: (parent.width - 2 * looks.inset) / 2
      height: parent.height - 2 * looks.inset
      radius: Math.max(0, looks.radius - looks.inset)
      color: card.shade(0.14)
      Behavior on x { NumberAnimation { duration: Style.duration(200); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }
    }
    Row {
      anchors.fill: parent
      Repeater {
        model: ["hollow", "filled"]
        Item {
          id: look
          required property string modelData
          readonly property bool chosen: widget.faceStyle === modelData
          readonly property color hue: chosen || lookMouse.containsMouse ? card.ink : card.quiet
          width: looks.width / 2
          height: looks.height
          opacity: lookMouse.pressed ? 0.6 : 1
          Row {
            anchors.centerIn: parent
            spacing: Style.space(7)
            // A small drawing of it: the ring, and the face in it or only its eyes.
            Rectangle {
              id: drawing
              readonly property bool full: look.modelData === "filled"
              anchors.verticalCenter: parent.verticalCenter
              width: 16; height: 16; radius: 8
              color: "transparent"
              border.width: 1
              border.color: look.hue
              Rectangle { visible: drawing.full; anchors.centerIn: parent; width: 10; height: 10; radius: 5; color: look.hue }
              Repeater {
                model: 2
                Rectangle { required property int index; x: 5 + index * 4; y: 6; width: 2; height: 4; color: drawing.full ? card.surface : look.hue }
              }
            }
            Note { anchors.verticalCenter: parent.verticalCenter; text: strings.t("face." + look.modelData); color: look.hue; font.weight: look.chosen ? Font.DemiBold : Font.Normal }
          }
          MouseArea { id: lookMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: widget.chooseFace(look.modelData) }
        }
      }
    }
  }
}
