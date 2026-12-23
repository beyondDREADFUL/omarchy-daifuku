import QtQuick
import qs.Commons
import "Model.js" as Model

// One limit: its name and how much is used, the bar, and what that means.
// The track is lighter up to where an even use would be by now.
Column {
  id: meter

  required property var use
  required property real now
  required property var words
  required property color ink
  required property color quiet
  required property color heat

  readonly property real pace: Model.paceOf(use, now)
  readonly property int over: pace < 0 ? 0 : Math.round(use.used - pace)
  // Color is for what needs a thought: not for a limit that has only begun.
  readonly property bool hot: over > 2 && pace >= 10
  function shade(alpha) { return Qt.rgba(ink.r, ink.g, ink.b, alpha) }

  spacing: Style.space(6)

  component Words: Text {
    textFormat: Text.PlainText
    color: meter.quiet
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
    font.features: { "tnum": 1 }
  }

  Item {
    width: parent.width
    height: title.implicitHeight
    Words { id: title; text: meter.words.t("usage." + meter.use.key); color: meter.ink; font.pixelSize: Style.font.body }
    Words { anchors.right: parent.right; anchors.baseline: title.baseline; text: meter.words.t("used").arg(meter.use.used); color: meter.ink; font.pixelSize: Style.font.body; font.weight: Font.DemiBold }
  }

  Item {
    id: bar
    width: parent.width
    height: Math.round(Style.space(6))
    function wide(percent) { return percent > 0 ? Math.max(height, Math.round(width * percent / 100)) : 0 }
    Rectangle { anchors.fill: parent; radius: height / 2; color: meter.shade(0.12) }
    Rectangle { width: bar.wide(meter.pace); height: parent.height; radius: height / 2; color: meter.shade(0.22) }
    Rectangle { width: bar.wide(meter.use.used); height: parent.height; radius: height / 2; color: meter.hot ? meter.heat : meter.ink }
    // In order up to here.
    Rectangle { visible: meter.hot; width: bar.wide(meter.pace); height: parent.height; radius: height / 2; color: meter.ink }
  }

  Item {
    width: parent.width
    height: verdict.implicitHeight
    visible: meter.pace >= 0
    Words { id: verdict; text: Math.abs(meter.over) <= 2 ? meter.words.t("pace.on") : meter.words.t(meter.over > 0 ? "pace.over" : "pace.under").arg(Math.abs(meter.over)) }
    Words { anchors.right: parent.right; text: meter.words.t("resetsIn").arg(Model.until(meter.use.reset - meter.now)) }
  }
}
