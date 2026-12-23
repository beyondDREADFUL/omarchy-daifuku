import QtQuick
import Quickshell
import qs.Commons

// Local addition: which motion preset the bar's widgets use. The `bar-motion`
// command writes the name to one small file that every widget watches, so a
// switch applies at once. No file is playful, the one picked; any other word
// is the plugin's own motion, unchanged.
QtObject {
  id: root

  readonly property string preset: String(file.text || "").trim() || "playful"
  readonly property bool functional: preset === "functional"
  readonly property bool playful: preset === "playful"
  readonly property bool custom: functional || playful

  // Cubics on a straight time axis, so these are exactly Qt's OutCubic,
  // Linear and OutBack (about 10% past the end, then back).
  readonly property var outCubic: [1 / 3, 1, 2 / 3, 1, 1, 1]
  readonly property var linear: [1 / 3, 1 / 3, 2 / 3, 2 / 3, 1, 1]
  readonly property var spring: [1 / 3, 1.5672, 2 / 3, 1, 1, 1]

  // OutBack for a value that is computed rather than animated.
  function back(t) {
    var u = t - 1
    return 1 + 2.70158 * u * u * u + 1.70158 * u * u
  }

  readonly property WatchedFile file: WatchedFile {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/bar-motion"
  }
}
