import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// What Daifuku knows, in one sentence, the thread that needs you, the others,
// and what is left of the AI plans. BarWidget makes it when the pointer comes
// near and lets go of it when it is of no use.
KeyboardPanel {
  id: panel

  required property var widget
  required property Item chip
  readonly property var service: widget.service
  readonly property var threads: service ? service.threads : []
  readonly property var asks: threads.filter(Model.asking)

  anchorItem: chip
  bar: widget.bar
  owner: widget
  // Opened a moment after it is made, so it grows in like any other.
  property bool ready: false
  open: ready && widget.popupOpen
  focusTarget: keys
  Component.onCompleted: { syncRows(); ready = true }

  // How many finished since the last look, kept while it is open.
  property int finished: 0
  onOpenChanged: {
    if (!open) return
    now = Date.now()
    finished = service ? service.finished : 0
    if (service) service.finished = 0
    picked = -1
    syncRows()
  }
  onVisibleChanged: if (!visible && !widget.popupOpen) widget.letGo()
  property real now: Date.now()

  Item {
    Timer { interval: 1000; repeat: true; running: panel.visible; onTriggered: panel.now = Date.now() }
    Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
    ListModel { id: rows }
  }

  contentWidth: fittedContentWidth(Style.space(380))
  contentHeight: fittedContentHeight(card.implicitHeight, Style.space(640))

  readonly property color surface: Commons.Color.popups.background
  readonly property color ink: Commons.Color.popups.text
  // Quiet text that still reads at 4.5:1.
  readonly property color quiet: Model.readable(String(Qt.tint(ink, Qt.rgba(surface.r, surface.g, surface.b, 0.42))), String(surface), widget.pal.fg, 4.5)
  function toneOf(t) { return service ? service.toneOf(t) : t.state }
  function loud(t) { return Model.asking(t) || Model.stopped(t) && toneOf(t) !== "waiting" && !!service && !service.isSnoozed(t) }

  // ---- The sentence ----
  readonly property string headline: {
    var s = service
    if (!s) return ""
    if (asks.length) return s.inputCount === asks.length ? strings.tn("questions", asks.length).arg(asks.length)
      : asks.length === 1 ? strings.t("perm.other") : strings.tn("needYou", asks.length).arg(asks.length)
    if (s.liveCount) return strings.tn("workingCount", s.liveCount).arg(s.liveCount)
    if (!s.reachable) return strings.t("unreachable")
    var stopped = s.failedCount + s.limitedCount
    if (stopped) return strings.tn("stopped", stopped).arg(stopped)
    if (s.waitingCount) return strings.tn("waitingCount", s.waitingCount).arg(s.waitingCount)
    return s.staleCount ? strings.t("heading.stale") : strings.t("allQuiet")
  }
  readonly property string subline: {
    var s = service
    if (!s) return ""
    var parts = []
    if (!s.reachable) parts.push(strings.t("trying"))
    else if (asks.length && s.liveCount) parts.push(strings.tn("workingCount", s.liveCount).arg(s.liveCount))
    if (finished) parts.push(strings.tn("finishedSince", finished).arg(finished))
    if (!parts.length && s.activeCount === 0 && s.reachable) parts.push(strings.t("nothingRunning"))
    return parts.join("  ·  ")
  }

  // ---- The threads ----
  readonly property var lead: service ? Model.urgent(threads.filter(function(t) { return !panel.service.isSnoozed(t) }), toneOf) : null
  readonly property var rest: threads.filter(function(t) { return t !== lead })
  onRestChanged: if (visible) syncRows()
  // Kept by thread, so that one that comes, goes or moves is seen to.
  function syncRows() {
    if (!panel.service) return
    var want = panel.rest, keysOf = want.map(function(t) { return t.host + "|" + t.id })
    for (var i = rows.count - 1; i >= 0; i--) if (keysOf.indexOf(rows.get(i).key) === -1) rows.remove(i)
    for (var j = 0; j < want.length; j++) {
      var json = JSON.stringify(Object.assign({}, want[j], { steps: [], brief: panel.service.briefOf(want[j]) })), found = -1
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
    color: panel.ink
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }
  component Lit: Rectangle {
    property bool on: false
    radius: Math.min(Style.space(8), Style.cornerRadius)
    color: panel.ink
    opacity: on ? 0.08 : 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(100) } }
  }

  // The first acts, the others are ways out.
  component Actions: Row {
    id: actions
    property var thread: null
    spacing: Style.space(6)
    Repeater {
      model: actions.thread && panel.service ? panel.service.rowActions(actions.thread) : []
      delegate: Rectangle {
        id: capsule
        required property var modelData
        readonly property bool filled: modelData[2] !== ""
        width: capsuleLabel.implicitWidth + Style.space(22)
        height: capsuleLabel.implicitHeight + Style.space(10)
        radius: Math.min(height / 2, Style.cornerRadius)
        color: Qt.rgba(panel.ink.r, panel.ink.g, panel.ink.b, filled ? (capsuleMouse.containsMouse ? 0.86 : 1) : capsuleMouse.containsMouse ? 0.16 : 0.08)
        scale: capsuleMouse.pressed ? 0.97 : 1
        Behavior on scale { NumberAnimation { duration: Style.duration(100); easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: Style.duration(120) } }
        Label {
          id: capsuleLabel
          anchors.centerIn: parent
          text: strings.t(capsule.modelData[0])
          color: capsule.filled ? panel.surface : panel.ink
          font.pixelSize: Style.font.bodySmall
          font.weight: Font.DemiBold
        }
        MouseArea {
          id: capsuleMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: widget.act(actions.thread, capsule.modelData[1])
        }
      }
    }
  }

  PanelKeyCatcher {
    id: keys
    anchors.fill: parent
    onMoveRequested: function(dx, dy) { if (dy) panel.step(dy) }
    onTabRequested: function(direction) { panel.step(direction) }
    onActivateRequested: panel.activate()
    onCloseRequested: panel.close()

    Column {
      id: card
      width: parent.width
      spacing: Style.space(12)

      Column {
        width: parent.width
        spacing: Style.space(2)
        Label { width: parent.width; text: panel.headline; font.pixelSize: Style.font.subtitle; font.weight: Font.Bold }
        Label { width: parent.width; visible: text !== ""; text: panel.subline; color: panel.quiet; font.pixelSize: Style.font.bodySmall }
      }

      // The one that needs you.
      Item {
        id: top
        readonly property var t: panel.lead || ({ state: "input", title: "", since: 0, ended: 0, host: "", project: "" })
        visible: panel.lead !== null
        width: parent.width
        height: visible ? topColumn.implicitHeight : 0

        Lit { anchors.fill: parent; anchors.margins: -Style.space(8); on: panel.picked === 0 || topMouse.containsMouse }
        MouseArea { id: topMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: widget.openThread(panel.lead) }

        Column {
          id: topColumn
          width: parent.width
          spacing: Style.space(4)
          Item {
            width: parent.width
            height: topTitle.implicitHeight
            Ring {
              id: topMark
              anchors.verticalCenter: parent.verticalCenter
              size: Math.round(Style.space(14))
              readonly property color hue: widget.phaseOn(panel.toneOf(top.t), panel.surface)
              colors: [String(hue)]
              sign: widget.signOf(top.t.state)
              tint: hue
              signInk: Model.inkOn(String(hue))
            }
            Label {
              id: topTitle
              x: topMark.width + Style.space(10)
              width: parent.width - x - topClock.width - Style.space(10)
              text: top.t.title
              font.weight: Font.Bold
            }
            Label {
              id: topClock
              anchors.right: parent.right
              anchors.baseline: topTitle.baseline
              text: panel.lead ? Model.elapsed((Model.finished(top.t) ? top.t.ended : panel.now) - top.t.since) : ""
              color: panel.quiet
              font.family: widget.barFont
              font.pixelSize: Style.font.bodySmall
              font.features: { "tnum": 1 }
            }
          }
          Label {
            x: topTitle.x
            width: parent.width - x
            text: panel.lead && panel.service ? panel.service.detailOf(top.t) : ""
            wrapMode: Text.Wrap
            maximumLineCount: 5
          }
          Item {
            x: topTitle.x
            width: parent.width - x
            height: topActions.height + Style.space(4)
            Label {
              anchors.verticalCenter: topActions.verticalCenter
              width: parent.width - topActions.width - Style.space(12)
              text: [top.t.project && top.t.project !== "No project" ? top.t.project : "", top.t.host || ""].filter(function(s) { return s !== "" }).join("  ·  ")
              color: panel.quiet
              font.pixelSize: Style.font.bodySmall
            }
            Actions { id: topActions; anchors.right: parent.right; anchors.bottom: parent.bottom; thread: panel.lead }
          }
        }
      }

      PanelSeparator { visible: rows.count > 0; foreground: panel.ink }

      ListView {
        id: list
        visible: rows.count > 0
        width: parent.width
        height: Math.min(contentHeight, Style.space(32) * 6)
        model: rows
        clip: contentHeight > height
        interactive: contentHeight > height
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
          readonly property bool dimmed: !!panel.service && panel.service.isSnoozed(t)
          readonly property color hue: dimmed ? panel.quiet : widget.phaseOn(panel.toneOf(t), panel.surface)
          width: list.width
          height: Style.space(32)

          Lit { anchors.fill: parent; anchors.leftMargin: list.clip ? 0 : -Style.space(8); anchors.rightMargin: anchors.leftMargin; on: panel.picked === row.index + 1 || rowMouse.containsMouse }
          MouseArea { id: rowMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: widget.openThread(row.t) }
          Ring {
            id: rowMark
            anchors.verticalCenter: parent.verticalCenter
            size: Math.round(Style.space(14))
            colors: [String(row.hue)]
            sign: widget.signOf(row.t.state)
            tint: row.hue
            signInk: Model.inkOn(String(row.hue))
          }
          Label {
            id: rowTitle
            anchors.left: rowMark.right
            anchors.leftMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Math.max(row.width * 0.42, row.width - rowMark.width - Style.space(24) - rowBrief.implicitWidth))
            text: row.t.title
            color: row.dimmed ? panel.quiet : panel.ink
          }
          Label {
            id: rowBrief
            anchors.left: rowTitle.right
            anchors.leftMargin: Style.space(12)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignRight
            text: row.t.brief
            color: panel.loud(row.t) ? panel.ink : panel.quiet
            font.pixelSize: Style.font.bodySmall
          }
        }
      }

      PanelSeparator { visible: usage.count > 0; foreground: panel.ink }

      Column {
        visible: usage.count > 0
        width: parent.width
        spacing: Style.space(8)
        Repeater {
          id: usage
          model: panel.service ? panel.service.usage : []
          Item {
            id: plan
            required property var modelData
            // Where an even use would be, and how far past that it is.
            readonly property real pace: Model.paceOf(modelData, panel.now)
            readonly property int over: pace < 0 ? 0 : Math.round(modelData.used - pace)
            readonly property bool hot: over > 2
            readonly property color heat: widget.phaseOn("perm", panel.surface, 4.5)
            width: card.width
            height: planName.implicitHeight + (pace < 0 ? 0 : planPace.implicitHeight + Style.space(1))
            Label { id: planName; width: Style.space(112); text: strings.t("usage." + plan.modelData.key); font.pixelSize: Style.font.bodySmall }
            Item {
              id: planBar
              anchors.left: planName.right
              anchors.right: planUsed.left
              anchors.rightMargin: Style.space(10)
              anchors.verticalCenter: planName.verticalCenter
              height: Style.space(4)
              readonly property real full: Math.max(plan.modelData.used > 0 ? height : 0, width * plan.modelData.used / 100)
              readonly property real mark: Math.round(width * plan.pace / 100)
              Rectangle { anchors.fill: parent; radius: height / 2; color: Qt.rgba(panel.ink.r, panel.ink.g, panel.ink.b, 0.16) }
              Rectangle { width: planBar.full; height: parent.height; radius: height / 2; color: plan.hot ? plan.heat : panel.ink }
              // What was in order up to the marker.
              Rectangle { visible: plan.hot; width: Math.min(planBar.full, planBar.mark); height: parent.height; radius: height / 2; color: panel.ink }
              Rectangle {
                visible: plan.pace >= 0
                x: Math.max(0, Math.min(parent.width - width, planBar.mark - width / 2))
                anchors.verticalCenter: parent.verticalCenter
                width: 4
                height: Style.space(12)
                color: panel.surface
                Rectangle { anchors.centerIn: parent; width: 2; height: parent.height; color: panel.ink }
              }
            }
            Label {
              id: planUsed
              anchors.right: planReset.left
              width: Style.space(62)
              horizontalAlignment: Text.AlignRight
              text: strings.t("used").arg(plan.modelData.used)
              font.pixelSize: Style.font.bodySmall
              font.weight: plan.modelData.used >= 90 ? Font.Bold : Font.Normal
              font.features: { "tnum": 1 }
            }
            Label {
              id: planReset
              anchors.right: parent.right
              width: Style.space(58)
              horizontalAlignment: Text.AlignRight
              text: Model.until(plan.modelData.reset - panel.now)
              color: panel.quiet
              font.pixelSize: Style.font.bodySmall
              font.features: { "tnum": 1 }
            }
            Label {
              id: planPace
              visible: plan.pace >= 0
              anchors.left: planName.right
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              text: Math.abs(plan.over) <= 2 ? strings.t("pace.on") : strings.t(plan.over > 0 ? "pace.over" : "pace.under").arg(Math.abs(plan.over))
              color: plan.hot ? plan.heat : panel.quiet
              font.pixelSize: Style.font.bodySmall
              font.features: { "tnum": 1 }
            }
          }
        }
      }

      PanelSeparator { foreground: panel.ink }

      // The two looks, to compare.
      Item {
        width: parent.width
        height: looks.height
        Label { anchors.verticalCenter: looks.verticalCenter; text: strings.t("face"); color: panel.quiet; font.pixelSize: Style.font.bodySmall }
        Row {
          id: looks
          anchors.right: parent.right
          spacing: Style.space(4)
          Repeater {
            model: ["hollow", "filled"]
            Item {
              id: look
              required property string modelData
              readonly property bool chosen: widget.faceStyle === modelData
              width: lookLabel.x + lookLabel.implicitWidth + Style.space(9)
              height: lookLabel.implicitHeight + Style.space(8)
              Lit { anchors.fill: parent; on: look.chosen || lookMouse.containsMouse }
              // A small drawing of it: the ring, and the face in it or only its eyes.
              Rectangle {
                id: lookFace
                readonly property bool full: look.modelData === "filled"
                readonly property color hue: lookLabel.color
                x: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(Style.space(8)) * 2
                height: width
                radius: width / 2
                color: "transparent"
                border.width: 1
                border.color: hue
                Rectangle { visible: lookFace.full; anchors.centerIn: parent; width: parent.width - 6; height: width; radius: width / 2; color: lookFace.hue }
                Repeater {
                  model: 2
                  Rectangle { required property int index; x: lookFace.width / 2 - 3 + index * 4; y: lookFace.height / 2 - 2; width: 2; height: 4; color: lookFace.full ? panel.surface : lookFace.hue }
                }
              }
              Label { id: lookLabel; x: lookFace.x + lookFace.width + Style.space(6); anchors.verticalCenter: parent.verticalCenter; text: strings.t("face." + look.modelData); color: look.chosen ? panel.ink : panel.quiet; font.pixelSize: Style.font.bodySmall }
              MouseArea { id: lookMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: widget.chooseFace(look.modelData) }
            }
          }
        }
      }
    }
  }
}
