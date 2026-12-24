import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// One instance for the whole shell: runs feed.sh on this machine and over ssh
// on every host, holds the merged threads every bar's widget shows, sends a
// toast when a thread starts waiting on the user, finishes, fails or hits a
// usage limit, and resumes stopped threads (now, or when their limit resets).
// Each feed prints a line only when its threads change, so nothing here polls.
Item {
  id: root

  property var shell: null
  // Set by the bar widget from its settings. A string, so an unchanged
  // setting never rebuilds the feeds.
  property string hostsText: ""
  property bool notify: true
  // "t3": T3's own vivid phase colors (the default); "theme": the Omarchy
  // theme's palette. Surfaces, text and borders follow the theme either way.
  property string colors: "t3"
  // Linked T3 environments this machine can ssh into, found by discover.sh
  // (on by default; the widget's "Linked machines" setting).
  property bool linked: true
  // True after discovery's first complete answer; until then it retries every minute.
  property bool discovered: false
  property string linkedText: ""
  readonly property var hosts: {
    var out = [""]
    Model.parseHosts(hostsText).concat(linked ? Model.parseHosts(linkedText) : []).forEach(function(h) {
      if (out.indexOf(h) === -1) out.push(h)
    })
    return out
  }

  // host ("" for this machine) -> { env, threads } from that machine's feed.
  property var sources: ({})
  readonly property var allThreads: Model.merge(sources)

  // What the user planned for stopped threads, by planKey (environment and
  // thread, so it holds whichever host reaches the machine): { host, resetAt,
  // resume, snooze } for a limit, { host, dismissed: ended } for a dismissed
  // row. Kept in a file so a planned resume survives a shell restart.
  property var plan: ({})
  // planKey -> when a resume was sent: the row says "Resuming" until the
  // thread's machine reports it running again, or for 60 s at most.
  property var resuming: ({})
  // Moves only while a limited thread is listed, so limits reset on time.
  property real now: Date.now()

  // Dismissed threads are gone from the list; snoozed ones stay out of the
  // bar and sit at the end of the list.
  readonly property var threads: {
    var awake = [], asleep = []
    root.allThreads.forEach(function(t) {
      var p = root.plan[planKey(t)]
      if (Model.dismissed(t, p)) return
      ;(Model.snoozed(t, root.now, p) ? asleep : awake).push(t)
    })
    return awake.concat(asleep)
  }
  readonly property var awakeThreads: threads.filter(function(t) { return !Model.snoozed(t, root.now, root.plan[planKey(t)]) })
  readonly property int snoozedCount: threads.length - awakeThreads.length

  // ---- Theme ----
  // The current Omarchy theme's palette, read from its colors.toml like
  // Omarchy's own apps do, and read again whenever the shell reloads the
  // theme. Anything a theme leaves out falls back to the shell's own roles.
  property var themeColors: ({})
  readonly property var palette: {
    var c = root.themeColors, k = Commons.Color
    var pick = function(names, fallback) {
      for (var i = 0; i < names.length; i++) if (c[names[i]]) return c[names[i]]
      return String(fallback)
    }
    var base = { muted: String(k.muted), fg: String(k.foreground), bg: String(k.background) }
    if (root.colors !== "theme")
      return Object.assign(Model.t3Palette(Model.luminance(base.bg) > 0.4), base)
    return Object.assign({
      red: pick(["red", "color1"], k.urgent), green: pick(["green", "color2"], "#6ee7b7"),
      yellow: pick(["yellow", "color3"], k.warning), blue: pick(["blue", "color4"], k.accent),
      magenta: pick(["magenta", "color5"], "#a5b4fc"), cyan: pick(["cyan", "color6"], "#7dd3fc")
    }, base)
  }

  function loadTheme(text) {
    var out = {}
    String(text || "").split("\n").forEach(function(line) {
      var m = line.match(/^\s*([a-z0-9_]+)\s*=\s*["']?(#[0-9A-Fa-f]{6})/)
      if (m) out[m[1]] = m[2].toLowerCase()
    })
    root.themeColors = out
  }

  FileView {
    id: themeFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: true
    printErrors: false
    onLoaded: root.loadTheme(text())
    onFileChanged: reload()
  }
  // A theme switch replaces the theme folder; the shell's own colors change
  // when it does, so follow them.
  Connections {
    target: Commons.Color
    function onBackgroundChanged() { themeFile.reload() }
    function onAccentChanged() { themeFile.reload() }
  }
  readonly property int liveCount: Model.count(awakeThreads, "working") + Model.count(awakeThreads, "starting")
  readonly property int inputCount: Model.count(awakeThreads, "input")
  readonly property int permCount: Model.count(awakeThreads, "perm")
  readonly property int staleCount: Model.count(awakeThreads, "stale")
  readonly property int waitingCount: Model.count(awakeThreads, "waiting")
  readonly property int failedCount: Model.count(awakeThreads, "failed")
  readonly property int limitedCount: Model.count(awakeThreads, "limited")
  readonly property int activeCount: liveCount + inputCount + permCount + waitingCount + staleCount + failedCount + limitedCount
  readonly property var counts: ({ live: liveCount, input: inputCount, perm: permCount, waiting: waitingCount, stale: staleCount, failed: failedCount, limited: limitedCount })

  // "done", "failed" or "limited" for a few seconds after a thread stops, for the bar.
  property string flash: ""

  readonly property string feedPath: localPath("feed.sh")
  readonly property string openPath: localPath("open.sh")
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy-daifuku"
  readonly property int escalateAfterMs: 5 * 60 * 1000
  readonly property real startedAt: Date.now()
  // What T3 itself sends when it resumes a thread after a usage limit.
  readonly property string resumeMessage: "Continue where you left off."

  // host -> { threadId: stateKey } from its last snapshot; a host's first
  // snapshot (startup, reconnect) only fills this, so it never toasts.
  property var seen: ({})
  // stateKeys already escalated, so each question escalates once.
  property var escalated: ({})
  // host -> when its feed dropped; its threads show as stale for 10 minutes.
  property var staleSince: ({})
  // host -> its latest snapshot, while another host shows the same machine.
  property var shadow: ({})

  // Asks the widget on the focused monitor to open or close its list.
  signal toggleRequested()

  // ---- For the face ----
  // "ask", "nod", "done", "bigdone" or "failed", as it happens.
  signal tiding(string name)
  // Threads that wait for you, each with the moment it began to.
  readonly property var asks: awakeThreads.filter(Model.asking).map(function(t) { return t.env + "|" + t.id + "|" + Model.stateKey(t) })
  readonly property string asksText: asks.join(" ")
  // Those you rubbed the face for: it stops waving about them.
  property var acknowledged: []
  readonly property bool calling: asks.some(function(k) { return acknowledged.indexOf(k) === -1 })
  function acknowledge() { root.acknowledged = root.asks }
  property var askedBefore: []
  // What was already so at the start is no news.
  property bool settled: false
  onAsksTextChanged: {
    var before = root.askedBefore, now = root.asks
    root.askedBefore = now
    root.acknowledged = root.acknowledged.filter(function(k) { return now.indexOf(k) !== -1 })
    if (!settled) return
    if (now.some(function(k) { return before.indexOf(k) === -1 })) { root.tiding("ask"); return }
    // Answered, wherever that was: its thread is at work again.
    var back = root.awakeThreads.filter(Model.live).map(function(t) { return t.env + "|" + t.id + "|" })
    if (before.some(function(k) { return now.indexOf(k) === -1 && back.some(function(b) { return k.indexOf(b) === 0 }) })) root.tiding("nod")
  }
  property real busySince: 0
  onLiveCountChanged: if (liveCount > 0 && !wasLive) { wasLive = true; busySince = Date.now() } else if (liveCount === 0) wasLive = false
  property bool wasLive: false
  // Finished since the list was last open.
  property int finished: 0
  // Whether this machine's own feed answers. Without it nothing is known.
  property bool reachable: false

  // ---- AI usage ----
  // Reading asks T3 Code on this machine what it last heard, which bothers
  // nobody but costs half a second of work: at most every 15 seconds. The
  // addresses in it are not kept.
  property var usage: []
  property real usageAt: 0
  function refreshUsage() {
    // What is known shows at once, and the new numbers take its place.
    var kept = Model.keptUsage(root.usage, Date.now())
    if (JSON.stringify(kept) !== JSON.stringify(root.usage)) root.usage = kept
    if (usageReader.running || usageChecker.running || Date.now() - root.usageAt < 15000) return
    root.usageAt = Date.now()
    usageReader.running = true
  }
  Process {
    id: usageReader
    command: ["bash", "-lc", "exec timeout 20 t3 usage limits 2>/dev/null | head -c 200000"]
    stdout: StdioCollector { onStreamFinished: { root.heardUsage(Model.usageOf(text, Date.now())) } }
    // Opened just now, and T3 had nothing newer: on to the check.
    onExited: if (Date.now() - root.lookedAt < 6000) Qt.callLater(root.freshUsage)
  }
  function heardUsage(list) {
    var before = root.usage.length ? root.usage[0].checked : 0
    // T3 has no numbers after a check that failed. The last ones stay, with
    // their age, unless they are from another part of the day.
    if (list && (list.length || Date.now() - before > 6 * 3600000)) {
      root.usage = list
      usageFile.setText(JSON.stringify(list) + "\n")
    }
    if (root.checkRead) {
      root.checkRead = false
      endCheck(!!list && list.length > 0 && list[0].checked > before)
    }
  }

  // T3 Code itself checks with Claude every 5 minutes. While the pop-up is
  // open it is asked to check now, as its refresh button does. Claude turns
  // away who asks too often, so Model.mayCheck keeps the tries apart.
  property var tried: ({ at: 0, failed: 0 })
  property bool triedKnown: false
  property bool checkRead: false
  property real lookedAt: 0
  // Called on opening and every few seconds while open.
  function freshUsage() {
    var now = Date.now()
    root.lookedAt = now
    if (usageReader.running || usageChecker.running || root.checkRead || !root.triedKnown) return
    var may = Model.mayCheck(root.tried, now)
    // T3 may have newer numbers already.
    if (!root.usage.length || now - root.usageAt >= (may ? 15000 : 60000)) {
      if (!root.usage.length || Model.usageAged(root.usage, now)) refreshUsage()
      return
    }
    if (!may || !Model.usageAged(root.usage, now) || !root.usage[0].account) return
    // Written down first: a crash or restart midway still counts as a try.
    setTried({ at: now, failed: root.tried.failed })
    usageChecker.account = root.usage[0].account
    usageChecker.running = true
  }
  function setTried(t) { root.tried = t; triedFile.setText(JSON.stringify(t) + "\n") }
  function endCheck(worked) { setTried({ at: root.tried.at, failed: worked ? 0 : Math.min(3, root.tried.failed + 1) }) }
  Process {
    id: usageChecker
    property string account: ""
    command: ["bash", "-lc", "exec timeout -s INT 60 python3 -I \"$1\" \"$2\" 2>/dev/null", "daifuku", root.localPath("refresh_limits.py"), account]
    onExited: function(code) {
      if (code !== 0) { root.endCheck(false); return }
      root.checkRead = true
      root.usageAt = Date.now()
      usageReader.running = true
    }
  }
  FileView {
    id: triedFile
    atomicWrites: true
    printErrors: false
    onLoaded: {
      if (root.triedKnown) return
      try { root.tried = Model.keptTry(JSON.parse(text()), Date.now()) } catch (e) { }
      root.triedKnown = true
    }
    onLoadFailed: root.triedKnown = true
  }

  // Kept over a restart, so the first pop-up has them too.
  FileView {
    id: usageFile
    atomicWrites: true
    printErrors: false
    onLoaded: {
      if (root.usage.length) return
      try { root.usage = Model.keptUsage(JSON.parse(text()), Date.now()) } catch (e) { }
    }
  }

  function localPath(name) {
    return decodeURIComponent(String(Qt.resolvedUrl(name)).replace(/^file:\/\//, ""))
  }

  function planKey(t) { return t.env + "|" + t.id }
  function planFor(t) { return root.plan[planKey(t)] }
  function limitPhase(t) { return Model.limitPhase(t, root.now, planFor(t)) }
  // The state a thread is colored by. A limit that resumes on its own, by T3 or
  // by a plan here, asks nothing of you: it waits, and is no alarm.
  function toneOf(t) {
    return t.state === "limited" && ["t3", "t3reset", "armed"].indexOf(limitPhase(t)) !== -1 ? "waiting" : t.state
  }
  function isSnoozed(t) { return Model.snoozed(t, root.now, planFor(t)) }
  // Sent and waiting for its machine, or still queued behind another send.
  function isResuming(t) {
    var key = planKey(t)
    return !!root.resuming[key] || root.jobs.some(function(j) { return j.key === key })
  }
  function rowActions(t) {
    var p = planFor(t)
    return Model.actions(t, { phase: limitPhase(t), snoozed: isSnoozed(t), ownSnooze: !!(p && p.snooze), resuming: isResuming(t) })
  }

  function receive(host, parsed) {
    if (host === "" && !root.reachable) { root.reachable = true; Qt.callLater(function() { root.settled = true }) }
    adoptLegacyPlans(host, parsed.env)
    // One machine reached under two names (a manual host and a discovered
    // alias) is shown once: the first host to report an environment keeps it.
    // The other host's latest snapshot is kept, so it takes over the moment
    // the first one drops (its feed only prints again on a change).
    var owner = Model.owner(root.sources, root.staleSince, host, parsed.env)
    if (owner && owner.live) { root.shadow[host] = parsed; return }
    // A stale route's rows give way to this live one.
    if (owner) clear(owner.host)
    delete root.shadow[host]
    delete root.staleSince[host]
    var first = !(host in root.seen)
    var events = first ? [] : Model.transitions(root.seen[host], parsed.threads)
    root.seen[host] = Model.keys(parsed.threads)
    setSource(host, parsed)
    tidy(parsed.env, host, parsed.threads)
    events.forEach(function(t) { announce(Object.assign({}, t, { env: parsed.env, host: host }), false) })
  }

  // Plans and "Resuming" marks end once the thread is no longer stopped, a
  // newer limit replaced the one they were for, or it stopped again since a
  // dismissal.
  function tidy(env, host, list) {
    var byId = {}
    list.forEach(function(t) { byId[t.id] = t })
    var plan = Object.assign({}, root.plan), resuming = Object.assign({}, root.resuming), changed = false
    Object.keys(plan).forEach(function(key) {
      var parts = key.split("|"), t = byId[parts[1]], e = plan[key]
      if (parts[0] !== env) return
      // A thread missing from a full snapshot may only be past the row cap.
      if (!t) { if (list.length < 50) { delete plan[key]; changed = true } return }
      // A plan belongs to one stop: the same reset and the same end time.
      var limitHolds = !(e.resume || e.snooze) || (t.state === "limited" && t.failure && t.failure.resetAt === e.resetAt && (!e.ended || t.ended === e.ended))
      var dismissalHolds = !e.dismissed || t.ended === e.dismissed
      if (!Model.stopped(t) || !limitHolds || !dismissalHolds) { delete plan[key]; changed = true }
    })
    Object.keys(resuming).forEach(function(key) {
      var parts = key.split("|"), t = byId[parts[1]]
      if (parts[0] === env && (!t || !Model.finished(t))) delete resuming[key]
    })
    if (Object.keys(resuming).length !== Object.keys(root.resuming).length) root.resuming = resuming
    if (changed) setPlan(plan)
  }

  // Plans saved before they followed the machine are keyed by host name; any
  // route that reports the machine moves them, shown or not, so a plan made
  // under "mac" still fires when "mac-wan" is the route that shows it.
  function adoptLegacyPlans(host, env) {
    var plan = Object.assign({}, root.plan), changed = false
    Object.keys(plan).forEach(function(key) {
      var parts = key.split("|")
      if (parts[0] !== host || parts[0] === env) return
      if (!plan[env + "|" + parts[1]]) plan[env + "|" + parts[1]] = plan[key]
      delete plan[key]
      changed = true
    })
    if (changed) setPlan(plan)
  }

  // The host is gone from settings: forget it, and let another host that
  // reaches the same machine show it.
  function drop(host) {
    var s = root.sources[host]
    clear(host)
    var alt = s ? standIn(s.env) : undefined
    if (alt !== undefined) {
      var p = root.shadow[alt]
      delete root.shadow[alt]
      receive(alt, p)
    }
  }
  function clear(host) {
    delete root.seen[host]
    delete root.staleSince[host]
    delete root.shadow[host]
    setSource(host, null)
  }
  // A host whose live feed reports this environment but isn't shown.
  function standIn(env) {
    return Object.keys(root.shadow).filter(function(h) { return root.shadow[h].env === env })[0]
  }

  // The host's feed ended (machine asleep, network down): keep what it was
  // doing on screen as stale, like mobile's "Waiting for an update".
  function lose(host) {
    if (host === "") root.reachable = false
    delete root.shadow[host]
    var s = root.sources[host]
    // Another host still reaches that machine: it takes over, nothing goes stale.
    if (s && standIn(s.env) !== undefined) return drop(host)
    delete root.seen[host]
    if (!s) return
    // Retries that fail again keep the first drop time, so stale rows still leave.
    if (!(host in root.staleSince)) root.staleSince[host] = Date.now()
    setSource(host, { env: s.env, threads: Model.markStale(s.threads) })
  }

  function setSource(host, value) {
    var next = Object.assign({}, root.sources)
    if (value) next[host] = value
    else delete next[host]
    root.sources = next
  }

  function openThread(t) {
    Util.execArgv(["sh", root.openPath, t.env, t.id])
  }

  // ---- Resuming and snoozing stopped threads ----

  // Sends T3's own resume message through the `t3` CLI on the thread's machine.
  // Ids and hosts were validated when parsed, so they are safe in the ssh line.
  function resumeNow(t) {
    var key = planKey(t)
    // One send per stop: a second click, or a toast and the row, must not
    // queue a second turn (T3's CLI queues a message on a busy thread), and
    // a limit T3 resumes itself is left to T3.
    // Also once per stop across the queue and the send in flight.
    var queued = root.jobs.concat(root.job ? [root.job] : []).some(function(j) { return j.key === key && j.ended === t.ended })
    if (queued || root.resuming[key] || !Model.stopped(t) || (t.recovery && t.recovery.autoResume)) return
    root.jobs = root.jobs.concat([{ key: key, title: t.title, env: t.env, id: t.id, ended: t.ended }])
    pump()
  }

  function setPlanned(t, field, value) {
    if (field !== "dismissed" && (t.state !== "limited" || !t.failure)) return
    if (field === "dismissed" && !Model.stopped(t)) return
    var key = planKey(t), plan = Object.assign({}, root.plan)
    var entry = Object.assign({ resetAt: t.failure ? t.failure.resetAt : 0, ended: t.ended, resume: false, snooze: false, dismissed: 0 }, plan[key])
    entry[field] = value
    if (!entry.resume && !entry.snooze && !entry.dismissed) delete plan[key]
    else plan[key] = entry
    setPlan(plan)
  }
  function dismiss(t) { setPlanned(t, "dismissed", t.ended || 1) }
  function armResume(t) { setPlanned(t, "resume", true) }
  function disarmResume(t) { setPlanned(t, "resume", false) }
  function snooze(t) { setPlanned(t, "snooze", true) }
  function unsnooze(t) { setPlanned(t, "snooze", false) }

  // Plans past any use end on their own (Model.planExpired), checked hourly
  // and on load; a feed that still shows the thread tidies them sooner.
  function pruneExpired() {
    var plan = Object.assign({}, root.plan), changed = false, now = Date.now()
    Object.keys(plan).forEach(function(key) {
      if (Model.planExpired(plan[key], now)) { delete plan[key]; changed = true }
    })
    if (changed) setPlan(plan)
  }
  Timer { interval: 3600000; repeat: true; running: true; onTriggered: root.pruneExpired() }
  onHostsChanged: syncHosts()

  function setPlan(plan) {
    root.plan = plan
    planFile.setText(JSON.stringify(plan) + "\n")
  }

  // A plan read back from disk is checked like any other input.
  function loadPlan(text) {
    var data
    try { data = JSON.parse(text) } catch (e) { return }
    if (!data || typeof data !== "object") return
    var plan = {}
    Object.keys(data).slice(0, 100).forEach(function(key) {
      var v = data[key]
      // Environment|thread, or host|thread from before plans followed the
      // machine (adoptLegacyPlans moves those when any route reports it).
      if (!/^[A-Za-z0-9_.@-]*\|[A-Za-z0-9][A-Za-z0-9_.:%-]{7,255}$/.test(key) || !v || typeof v !== "object") return
      plan[key] = { resetAt: typeof v.resetAt === "number" ? v.resetAt : 0, ended: typeof v.ended === "number" ? v.ended : 0,
        resume: v.resume === true, snooze: v.snooze === true,
        dismissed: typeof v.dismissed === "number" ? v.dismissed : 0 }
    })
    root.plan = plan
    // Check the loaded plan against what the feeds already reported.
    // Feeds that reported before the file loaded: adopt old host-keyed plans
    // from every route, shown or shadowed, then tidy. Not a stale machine's:
    // its stopped threads are hidden, not gone.
    Object.keys(root.sources).concat(Object.keys(root.shadow)).forEach(function(h) {
      var s = root.sources[h] || root.shadow[h]
      if (s) root.adoptLegacyPlans(h, s.env)
    })
    Object.keys(root.sources).forEach(function(h) { if (root.sources[h] && !(h in root.staleSince)) root.tidy(root.sources[h].env, h, root.sources[h].threads) })
    pruneExpired()
  }

  // A resume whose time has come, and the clock that makes limits reset.
  function tick() {
    root.now = Date.now()
    root.allThreads.forEach(function(t) {
      var p = planFor(t)
      // T3's own auto-resume, armed since, owns the reset: never send twice.
      if (t.recovery && t.recovery.autoResume) return
      // The plan must be for this very stop, even if it loaded after the snapshot.
      var forThisStop = p && t.failure && p.resetAt === t.failure.resetAt && (!p.ended || p.ended === t.ended)
      if (forThisStop && p.resume && t.state === "limited" && Model.limitPhase(t, root.now, p) === "reset") resumeNow(t)
    })
  }

  // One resume at a time; each reports a failure as a toast.
  property var jobs: []
  property var job: null
  // Each send is checked against the latest snapshot first: the thread must
  // still be stopped at the same stop, and not since armed by T3 itself.
  function pump() {
    while (!resumer.running && root.jobs.length > 0) {
      var job = root.jobs[0]
      root.jobs = root.jobs.slice(1)
      var t = root.allThreads.filter(function(x) { return planKey(x) === job.key })[0]
      if (!t || !Model.stopped(t) || t.ended !== job.ended || (t.recovery && t.recovery.autoResume) || Model.dismissed(t, root.plan[job.key])) {
        var resuming = Object.assign({}, root.resuming)
        delete resuming[job.key]
        root.resuming = resuming
        continue
      }
      root.job = job
      // The 60 s "Resuming" window starts when the send goes out, and a plan
      // for this stop is used up only now.
      var marks = Object.assign({}, root.resuming)
      marks[job.key] = Date.now()
      root.resuming = marks
      if (root.plan[job.key]) { var plan = Object.assign({}, root.plan); delete plan[job.key]; setPlan(plan) }
      // Through whichever host shows the machine now; 60 s at most, so one
      // hung send can't hold up every later resume.
      resumer.command = t.host === ""
        ? ["bash", "-lc", 'exec "$@"', "bash", "timeout", "60", "t3", "thread", "send", t.id, root.resumeMessage]
        : ["timeout", "60", "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", t.host,
           'PATH="$HOME/.local/bin:$HOME/.t3/bin:$PATH" t3 thread send ' + t.id + ' "' + root.resumeMessage + '"']
      resumer.running = true
    }
  }

  Process {
    id: resumer
    onExited: function(code) {
      var job = root.job
      root.job = null
      if (job && code !== 0) {
        var resuming = Object.assign({}, root.resuming)
        delete resuming[job.key]
        root.resuming = resuming
        if (root.notify)
          Util.execArgv(["omarchy-notification-send", "--app-name", "Daifuku", "-u", "normal", "-g", "󰀨",
            Model.safeArg(Model.toastText(strings.t("toast.resumeFailed").arg(job.title))), "--action", strings.t("open"), "sh", root.openPath, job.env, job.id])
      }
      root.pump()
    }
  }

  Process {
    running: true
    command: ["mkdir", "-p", root.stateDir]
    onExited: { planFile.path = root.stateDir + "/plan.json"; usageFile.path = root.stateDir + "/usage.json"; triedFile.path = root.stateDir + "/usage-tried.json"; root.refreshUsage() }
  }

  FileView {
    id: planFile
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadPlan(text())
  }

  // ---- What a thread says ----
  // One line of what is happening now, for the bar, the list and the tooltip.
  function detailOf(t) {
    var say = function(p) { return p[0] === "" ? p[1] : p[1] !== "" ? strings.t(p[0]).arg(p[1]) : strings.t(p[0]) }
    var s = root
    switch (t.state) {
      case "input": return t.question !== "" ? t.question.replace(/\s+/g, " ") : strings.t("heading.input")
      case "perm": return say(Model.permText(t))
      case "stale": return strings.t("heading.stale")
      case "done": return strings.t("finishedIn").arg(Model.elapsed(t.ended - t.since))
      case "starting": return strings.t("heading.starting")
      case "failed":
        if (s && s.isResuming(t)) return strings.t("resuming")
        return (t.failure && t.failure.message) || strings.t("failedAfter").arg(Model.elapsed(t.ended - t.since))
      case "limited":
        if (!s) return strings.t("limit")
        if (s.isResuming(t)) return strings.t("resuming")
        var reset = root.clock(t.failure ? t.failure.resetAt : 0)
        if (s.isSnoozed(t)) return strings.t("snoozedUntil").arg(reset)
        switch (s.limitPhase(t)) {
          case "reset": return strings.t("limitReset")
          case "t3":
          case "t3reset":
          case "armed": return strings.t("resumesAt").arg(reset)
        }
        return strings.t("resetsAt").arg(reset)
      case "waiting": return say(Model.stepText(t.step))
    }
    // Working. Without a description, only steps that read as words: never the
    // raw command, or a tool's internal name.
    var line = say(Model.doingText(Model.newestSaying(t.steps || [])))
    if (line !== "") return line
    var raw = t.step && ["reasoning", "assistant_message", "web_search", "file_change"].indexOf(t.step.type) !== -1
    return raw ? say(Model.stepText(t.step)) : strings.t("working")
  }

  // One step of the waveform, in words.
  function stepLine(s) {
    var d = Model.doingText(s)
    if (d[0] !== "") return strings.t(d[0]).arg(d[1])
    return d[1] !== "" ? d[1] : strings.t("kind." + Model.kind(s.type))
  }

  // The same in two or three words, for the bar and the slim rows.
  function briefOf(t) {
    switch (t.state) {
      case "input": return strings.t("heading.input")
      case "perm": return strings.t("perm.other")
      case "failed": return root.isResuming(t) ? strings.t("resuming") : strings.t("failed")
      case "stale": return strings.t("offline")
      case "done": return strings.t("done")
      case "limited": return root.detailOf(t)
      case "starting": return strings.t("heading.starting")
      case "waiting": return t.step && t.step.type === "watch_pr" ? root.detailOf(t) : strings.t("waiting")
    }
    var steps = t.steps || []
    var words = Model.briefStep(steps, 32)
    if (words) return words[0] === "" ? words[1] : words[1] !== "" ? strings.t(words[0]).arg(words[1]) : strings.t(words[0])
    return steps.length && Model.lastStep(t).type === "reasoning" ? strings.t("step.thinking") : strings.t("working")
  }

  // ---- What the bars say ----
  // Worked out once here, however many monitors show it.
  readonly property var leading: Model.lead(awakeThreads, flash)
  readonly property var wanted: leading && (flash === "" || leading.state === flash || Model.asking(leading))
    ? { key: leading.env + leading.id + leading.state, phase: leading.state, tone: root.toneOf(leading), text: asks.length > 1 ? strings.tn(inputCount === asks.length ? "questions" : "needYou", asks.length).arg(asks.length) : root.briefOf(leading) }
    : { key: flash, phase: flash, tone: flash, text: flash !== "" ? strings.t(flash) : "" }
  readonly property string wantedText: JSON.stringify(wanted)
  property var said: ({ key: "", phase: "", tone: "", text: "" })
  property real movedAt: 0
  // One color per thread for the ring, the leading one first.
  readonly property string arcPhases: (leading ? [leading] : [])
    .concat(awakeThreads.filter(function(t) { return t !== leading && t.state !== "done" }))
    .slice(0, 6).map(root.toneOf).join(",")
  // Any thread's newest step: the ring turns because something happened.
  readonly property real beat: awakeThreads.reduce(function(sum, t) { var s = Model.lastStep(t); return sum + (s ? s.start : 0) }, 0)
  signal news()

  // A working thread takes a step every second or two, faster than anyone
  // reads. So words and ring move together, in one short glide, at most every
  // six seconds; in between nothing is drawn at all. Another thread, a
  // question or a finish shows at once.
  readonly property int holdMs: 6000
  onWantedTextChanged: root.say()
  onBeatChanged: root.say()
  property real saidBeat: 0
  function say() {
    // Nothing left to tell: it fades out with its last words on it.
    if (wanted.key === "") return
    var fresh = wanted.key !== said.key
    if (!fresh && wanted.text === said.text && beat === saidBeat) return
    var wait = fresh ? 0 : movedAt + holdMs - Date.now()
    if (wait > 0) { if (!holdTimer.running) { holdTimer.interval = wait; holdTimer.start() } return }
    holdTimer.stop()
    var calls = wanted.phase !== said.phase && ["input", "perm", "done"].indexOf(wanted.phase) !== -1 && said.key !== ""
    said = wanted
    saidBeat = beat
    move()
    if (calls) news()
  }
  Timer { id: holdTimer; onTriggered: root.say() }
  // A long quiet step still shows it is alive, a notch now and then.
  Timer {
    interval: 12000
    repeat: true
    running: root.eyes > 0 && root.liveCount > 0
    onTriggered: if (Date.now() - root.movedAt > 11000) root.move()
  }

  // How far the rings have turned, in all: they glide to it (Ring.qml), and
  // the words roll when they change (Ticker.qml).
  // eyes: how many bars can be seen.
  property int eyes: 0
  property real turn: 0
  function move() {
    movedAt = Date.now()
    if (liveCount > 0) turn += arcPhases.indexOf(",") < 0 ? 120 : 360 / arcPhases.split(",").length
  }

  // ---- Toasts ----

  function clock(ms) {
    // "11:00 PM" comes with a narrow space the bar's font lacks, and the
    // stand-in font would lift the whole line.
    return new Date(ms).toLocaleTimeString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat).replace(/[\u202f\u00a0]/g, " ")
  }

  BarMotion { id: motion }

  function showFlash(state) {
    root.flash = state
    flashTimer.restart()
  }

  function announce(t, still) {
    if (t.state === "done" || t.state === "failed" || t.state === "limited") {
      root.showFlash(t.state)
      if (t.state === "done") root.finished++
      // The last one of a long run is worth more than a smile.
      root.tiding(t.state !== "done" ? "failed"
        : !motion.functional && root.liveCount === 0 && root.asks.length === 0 && root.busySince > 0 && Date.now() - root.busySince > 600000 ? "bigdone" : "done")
    }
    if (!root.notify) return
    var took = Model.elapsed((t.ended || Date.now()) - t.since)
    var open = ["--action", strings.t("open"), "sh", root.openPath, t.env, t.id]
    // Toast buttons name the exact stop they were for, so an old toast can't
    // act on a later failure of the same thread.
    var ipc = function(label, method) { return ["--action", strings.t(label), "omarchy-shell", "beyond.daifuku", method, t.env, t.id, String(t.ended)] }
    // One card per event: the thread is the title, and the line under it says
    // what happened.
    var waiting = function(line) { return still ? strings.t("toast.still").arg(line) : line }
    var toast
    switch (t.state) {
      case "input": toast = ["normal", waiting(t.question || strings.t("heading.input")), open.slice(0, 1).concat([strings.t("answer")], open.slice(2))]; break
      case "perm": toast = ["normal", waiting(permLine(t)), open.slice(0, 1).concat([strings.t("approve")], open.slice(2))]; break
      case "done": toast = ["low", strings.t("finishedIn").arg(took), open]; break
      case "failed":
        // Open goes first: clicking a toast's body runs its first action, and
        // that must never send anything.
        toast = ["normal", t.failure && t.failure.message ? strings.t("toast.failed").arg(t.failure.message) : strings.t("failedAfter").arg(took), open.concat(ipc("resume", "resume"))]
        break
      case "limited":
        var phase = Model.limitPhase(t, Date.now(), undefined)
        var reset = t.failure ? t.failure.resetAt : 0
        toast = ["normal", phase === "reset" ? strings.t("limitReset")
            : strings.t("toast.limited").arg(strings.t(phase === "t3" || phase === "t3reset" ? "resumesAt" : "resetsAt").arg(clock(reset))),
          phase === "wait" ? open.concat(ipc("resumeAtReset", "resumeAtReset"), ipc("snooze", "snooze"))
            : phase === "reset" ? open.concat(ipc("resume", "resume")) : open]
        break
      default: return
    }
    Util.execArgv(["omarchy-notification-send", "--app-name", "Daifuku",
      "-u", still ? "critical" : toast[0], "-i", "t3code",
      Model.safeArg(Model.toastText(t.title)), Model.safeArg(Model.toastText(toast[1]))].concat(toast[2]))
  }

  function permLine(t) {
    var p = Model.permText(t)
    return p[1] !== "" ? strings.t(p[0]).arg(p[1]) : strings.t(p[0])
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Timer { id: flashTimer; interval: 4000; onTriggered: root.flash = "" }

  // A resume that started nothing within 60 s gets its buttons back.
  Timer {
    interval: 10000
    repeat: true
    running: Object.keys(root.resuming).length > 0
    onTriggered: {
      var now = Date.now(), resuming = Object.assign({}, root.resuming), changed = false
      Object.keys(resuming).forEach(function(k) { if (now - resuming[k] > 60000) { delete resuming[k]; changed = true } })
      if (changed) root.resuming = resuming
    }
  }

  // Limits reset on time and planned resumes fire, checked every 30 s while
  // a limited thread is listed.
  Timer {
    interval: 30000
    repeat: true
    triggeredOnStart: true
    running: Model.count(root.allThreads, "limited") > 0
    onTriggered: root.tick()
  }

  // Stale threads from a host that stays away leave after 10 minutes.
  Timer {
    interval: 60000
    repeat: true
    running: root.staleCount > 0
    onTriggered: {
      var now = Date.now()
      Object.keys(root.staleSince).forEach(function(host) {
        if (now - root.staleSince[host] < 10 * 60000) return
        // Gone for good; another route to the same machine takes over.
        root.drop(host)
      })
    }
  }

  // One critical toast for a question or permission left waiting too long.
  Timer {
    interval: 30000
    repeat: true
    running: root.inputCount + root.permCount > 0
    onTriggered: {
      var now = Date.now()
      root.threads.forEach(function(t) {
        var key = t.id + ":" + Model.stateKey(t)
        // Already overdue when the shell started: it escalated before a restart.
        var overdueAtStart = root.startedAt - t.since > root.escalateAfterMs
        if (!Model.asking(t) || now - t.since < root.escalateAfterMs || overdueAtStart || root.escalated[key]) return
        root.escalated[key] = true
        root.announce(t, true)
      })
    }
  }

  // `omarchy-shell beyond.daifuku toggle` opens the list, e.g. from a keybinding.
  // resume / resumeAtReset / snooze take an environment id, a thread id and the
  // stop's end time; toast buttons call them, and only that stop is acted on.
  ShellIpc {
    target: "beyond.daifuku"
    function toggle(): void { root.toggleRequested() }
    // Shows a finish without a thread finishing, for `bar-motion demo`.
    function demoFinish(): void { root.showFlash("done"); root.tiding("done") }
    function status(): string {
      return JSON.stringify({ live: root.liveCount, input: root.inputCount, perm: root.permCount, waiting: root.waitingCount, stale: root.staleCount,
        failed: root.failedCount, limited: root.limitedCount, plan: root.plan, threads: root.threads })
    }
    function resume(env: string, id: string, stop: string): void { root.withThread(env, id, stop, root.resumeNow) }
    function resumeAtReset(env: string, id: string, stop: string): void { root.withThread(env, id, stop, root.armResume) }
    function snooze(env: string, id: string, stop: string): void { root.withThread(env, id, stop, root.snooze) }
  }

  // Acts only on the very stop the caller saw (its end time).
  function withThread(env, id, stop, action) {
    var t = root.allThreads.filter(function(x) { return x.env === env && x.id === id })[0]
    if (t && Model.stopped(t) && String(t.ended) === stop) action(t)
  }

  // Linked environments, found at start and every 10 minutes.
  Process {
    id: discover
    command: ["sh", root.localPath("discover.sh")]
    stdout: StdioCollector {
      // Only a complete answer (ending in "ok") replaces what was known.
      onStreamFinished: {
        var lines = text.split("\n").filter(function(l) { return l !== "" })
        if (lines[lines.length - 1] !== "ok") return
        root.linkedText = Model.parseHosts(lines.slice(0, -1).join(",")).join(",")
        root.discovered = true
      }
    }
  }
  // Every 10 minutes; every minute until the first answer (T3 starts late at login).
  Timer {
    interval: root.discovered ? 600000 : 60000
    repeat: true
    running: root.linked
    triggeredOnStart: true
    onTriggered: if (!discover.running) discover.running = true
  }

  // Synced in place, so a machine coming or going never restarts the others' feeds.
  ListModel { id: hostModel }
  function syncHosts() {
    for (var i = hostModel.count - 1; i >= 0; i--)
      if (root.hosts.indexOf(hostModel.get(i).name) === -1) hostModel.remove(i)
    root.hosts.forEach(function(h) {
      for (var j = 0; j < hostModel.count; j++) if (hostModel.get(j).name === h) return
      hostModel.append({ name: h })
    })
  }
  Component.onCompleted: syncHosts()
  Instantiator {
    model: hostModel
    delegate: Feed {
      required property string name
      host: name
    }
  }

  component Feed: Item {
    id: feed
    property string host: ""

    Component.onDestruction: root.drop(feed.host)

    Process {
      id: proc
      running: true
      command: feed.host === ""
        ? ["sh", root.feedPath, "keep"]
        : ["sh", "-c", "exec ssh -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=10 -o ServerAliveCountMax=2 \"$1\" sh -s < \"$2\"",
           "sh", feed.host, root.feedPath]
      stdout: SplitParser {
        onRead: function(line) {
          var parsed = Model.parseLine(line)
          if (parsed) root.receive(feed.host, parsed)
        }
      }
      // An unreachable machine's threads go stale until it answers again.
      onExited: {
        root.lose(feed.host)
        retry.start()
      }
    }

    Timer { id: retry; interval: 30000; onTriggered: proc.running = true }
  }
}
