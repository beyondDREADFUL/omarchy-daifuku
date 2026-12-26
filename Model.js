.pragma library

// Pure helpers for Service.qml and BarWidget.qml; tests/model.test.mjs runs
// them under node.

var UUID = /^[0-9a-fA-F-]{8,64}$/
// A thread's id is a uuid, mcp:<uuid> when an agent started it, or
// thread:project:mcp%3A<uuid>:<uuid> when a schedule did. It goes into a shell
// line (Resume), so nothing a shell reads is let through.
var THREAD = /^[A-Za-z0-9][A-Za-z0-9_.:%-]{7,255}$/
var HOST = /^[A-Za-z0-9_.@][A-Za-z0-9_.@-]*$/
// The phases of T3's own mobile live notification, by our names:
// starting, working (running), input, perm (approval), stale, done, failed,
// plus limited (a run that stopped at a usage limit) and waiting (the
// sidebar's "Waiting": its turn ended but it still watches a pull request or
// has background work, or it waits on another thread).
var STATES = ["starting", "working", "input", "perm", "waiting", "stale", "done", "failed", "limited"]
var ASKING = ["input", "perm"]
var TOASTS = ["input", "perm", "done", "failed", "limited"]

// "mac, box2" -> ["mac", "box2"]; drops names ssh could read as options.
function parseHosts(text) {
  return String(text || "").split(",").map(function(h) { return h.trim() })
    .filter(function(h) { return HOST.test(h) })
}

// Each linked machine costs an ssh and a feed, so there is an end to them.
var MAX_LINKED = 16

// This machine ("") first, then the ones the user named, then the ones found.
function feedHosts(named, found) {
  var out = [""]
  parseHosts(named).concat(parseHosts(found)).forEach(function(h) {
    if (out.length <= MAX_LINKED && out.indexOf(h) === -1) out.push(h)
  })
  return out
}

function clip(value, max) {
  return typeof value === "string" ? value.slice(0, max) : ""
}

function time(value) {
  // Most threads have no end yet, and Qt tries every date format it knows on an
  // empty text: 1 to 5 ms each time, more than all the rest of a line together.
  if (typeof value !== "string" || !/^\d{4}-\d\d-\d\d/.test(value)) return 0
  var ms = Date.parse(value)
  return isNaN(ms) ? 0 : ms
}

// One feed.sh line -> { env, threads } or null. The line comes from another
// machine's database, so every field is checked and clipped here.
function parseLine(line) {
  var data
  try { data = JSON.parse(line) } catch (e) { return null }
  if (!data || typeof data.env !== "string" || !UUID.test(data.env) || !Array.isArray(data.threads)) return null
  var threads = []
  for (var i = 0; i < data.threads.length && threads.length < 50; i++) {
    var t = data.threads[i]
    if (!t || typeof t.id !== "string" || !THREAD.test(t.id) || STATES.indexOf(t.state) === -1) continue
    var step = Array.isArray(t.step) ? { type: clip(t.step[0], 40), detail: clip(t.step[1], 160) } : null
    // Left as they came: most are never looked at, so stepOf() checks each when
    // it is, and nothing else may read them.
    var steps = Array.isArray(t.steps) ? t.steps.slice(-36) : []
    var pr = t.pr && typeof t.pr === "object" && Number.isInteger(t.pr.n) && t.pr.n > 0
      ? { n: t.pr.n, state: clip(t.pr.state, 20), checks: clip(t.pr.checks, 20), review: clip(t.pr.review, 40) }
      : null
    var failure = t.failure && typeof t.failure === "object"
      ? { cls: clip(t.failure["class"], 40), message: clip(t.failure.message, 200), resetAt: time(t.failure.resetAt) }
      : null
    var recovery = t.recovery && typeof t.recovery === "object"
      ? { autoResume: t.recovery.autoResume === true, snooze: t.recovery.snooze === true }
      : null
    threads.push({
      id: t.id,
      failure: failure,
      recovery: recovery,
      title: clip(t.title, 120),
      project: clip(t.project, 60),
      projectColor: /^[a-z]{3,16}$/.test(t.projectColor) ? t.projectColor : "",
      issue: /^#?[A-Za-z0-9_.-]{1,24}$/.test(t.issue) ? t.issue : "",
      state: t.state,
      askKind: clip(t.askKind, 40),
      permDetail: clip(t.permDetail, 160),
      question: clip(t.question, 300),
      step: step,
      steps: steps,
      pr: pr,
      since: time(t.since),
      ended: time(t.ended)
    })
  }
  return { env: data.env, threads: threads }
}

function asking(t) { return ASKING.indexOf(t.state) !== -1 }
function stopped(t) { return t.state === "failed" || t.state === "limited" }
function finished(t) { return t.state === "done" || stopped(t) }
function live(t) { return t.state === "working" || t.state === "starting" }

// Mobile's order: needs you, failed (and limited), working, waiting, then
// done and stale.
function rank(t) {
  return asking(t) ? 0 : stopped(t) ? 1 : live(t) ? 2 : t.state === "waiting" ? 3 : 4
}

// Where a limited thread stands, given what the plugin planned for it
// (plan: { resume, snooze } or undefined):
//   "reset"  the limit has reset: it can resume now
//   "armed"  the plugin resumes it at the reset
//   "wait"   nothing planned yet
//   "t3" / "t3reset" T3 itself resumes it at the reset (its own auto-resume
//                    is armed), before / after the reset: the plugin never sends
function limitPhase(t, now, plan) {
  var reset = t.failure ? t.failure.resetAt : 0
  var due = !reset || now >= reset
  if (t.recovery && t.recovery.autoResume) return due ? "t3reset" : "t3"
  if (due) return "reset"
  if (plan && plan.resume) return "armed"
  return "wait"
}

// A limited thread snoozed until its reset, by T3 or by the plugin, stays
// out of the bar until then.
function snoozed(t, now, plan) {
  if (t.state !== "limited" || !t.failure || !(now < t.failure.resetAt)) return false
  return !!((plan && plan.snooze) || (t.recovery && t.recovery.snooze))
}

// sources: { host: { env, threads } } -> one list in mobile's order; within
// a group, the longest waiting question first, otherwise the newest.
// Who already shows the machine (env) that `host` also reaches: a live host
// keeps it ({ host, live: true }); a stale one gives way ({ host, live: false }).
function owner(sources, stale, host, env) {
  var others = Object.keys(sources).filter(function(h) { return h !== host && sources[h] && sources[h].env === env })
  var live = others.filter(function(h) { return !(h in stale) })
  if (live.length) return { host: live[0], live: true }
  return others.length ? { host: others[0], live: false } : null
}

function merge(sources) {
  var all = []
  Object.keys(sources).forEach(function(host) {
    var s = sources[host]
    if (!s) return
    s.threads.forEach(function(t) {
      all.push(Object.assign({}, t, { env: s.env, host: host }))
    })
  })
  all.sort(function(a, b) {
    return (rank(a) - rank(b)) || (rank(a) === 0 ? a.since - b.since : (b.ended || b.since) - (a.ended || a.since))
  })
  return all
}

function count(threads, state) {
  return threads.filter(function(t) { return t.state === state }).length
}

// A host whose feed dropped: what was in flight is now out of date.
function markStale(threads) {
  return threads.filter(function(t) { return !finished(t) })
    .map(function(t) { return Object.assign({}, t, { state: "stale" }) })
}

// A row's glyph, by phase.
function glyph(phase) {
  return { working: "󱥸", starting: "󰝦", input: "󰋗", perm: "󰀨", waiting: "󰥔", done: "󰗠", failed: "󰅙", limited: "󰔟", stale: "󰌙" }[phase] || "●"
}

// ---- Colors ----
// A palette is { red, green, yellow, blue, magenta, cyan, muted, fg, bg } as
// "#rrggbb". Surfaces (fg, bg, muted) always come from the Omarchy theme; the
// phase colors are T3's vivid ones (t3Palette) or the theme's, by setting.

// "#rrggbb", or Qt's "#aarrggbb" for a translucent color.
function rgb(hex) {
  var m = /^#?(?:[0-9a-f]{2})?([0-9a-f]{6})$/i.exec(String(hex || ""))
  if (!m) return null
  var n = parseInt(m[1], 16)
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255]
}
function hexOf(c) {
  return "#" + c.map(function(v) { var h = Math.round(Math.max(0, Math.min(255, v))).toString(16); return h.length < 2 ? "0" + h : h }).join("")
}
function luminance(hex) {
  var c = rgb(hex)
  if (!c) return 0
  var l = c.map(function(v) { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) })
  return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
}
function contrast(a, b) {
  var x = luminance(a), y = luminance(b)
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05)
}
// A color too close to its background is mixed toward the theme's text color
// until it reads: 3:1 by default (bold UI text, glyphs), 4.5:1 for small text.
function readable(hex, bg, fg, target) {
  if (!rgb(hex) || !rgb(bg) || !rgb(fg)) return hex
  var a = rgb(hex), f = rgb(fg), need = target || 3
  for (var i = 0; i <= 10; i++) {
    var c = hexOf(a.map(function(v, k) { return v + (f[k] - v) * i / 10 }))
    if (contrast(c, bg) >= need) return c
  }
  return fg
}

// Toast text shows as typed: Omarchy's notifications decode entities more
// than once before rendering their few allowed tags, so escaping alone can't
// keep "<b>" literal. Angle brackets become look-alikes instead.
// Entities are broken too, so "&lt;b&gt;" can't decode into a tag.
function toastText(text) {
  return String(text || "").replace(/&(?=#?[A-Za-z0-9]+;)/g, "&\u2060").replace(/</g, "\u2039").replace(/>/g, "\u203a")
}
// Black or white, whichever reads better on a filled button.
function inkOn(fill) {
  return contrast(fill, "#000000") >= contrast(fill, "#ffffff") ? "#000000" : "#ffffff"
}

// Which palette color each phase takes.
var PHASE_SLOT = { starting: "blue", working: "blue", input: "magenta", perm: "yellow",
  failed: "red", limited: "red", done: "green", waiting: "muted", stale: "muted" }
function phaseColor(phase, pal) {
  return pal[PHASE_SLOT[phase]] || pal.fg
}

// T3's own vivid phase colors as a palette (Tailwind 300 stops on a dark
// surface, 600 on a light one): sky, indigo, amber, red, emerald, cyan.
function t3Palette(light) {
  return light
    ? { red: "#dc2626", green: "#059669", yellow: "#d97706", blue: "#0284c7", magenta: "#4f46e5", cyan: "#0891b2" }
    : { red: "#fca5a5", green: "#6ee7b7", yellow: "#fcd34d", blue: "#7dd3fc", magenta: "#a5b4fc", cyan: "#67e8f9" }
}

// T3's project icon colors (Tailwind names) folded onto the theme's palette.
function projectColor(name, pal) {
  var slot = {
    red: "red", rose: "red", pink: "red", orange: "yellow", amber: "yellow", yellow: "yellow",
    lime: "green", green: "green", emerald: "green", teal: "cyan", cyan: "cyan", sky: "blue",
    blue: "blue", indigo: "magenta", violet: "magenta", purple: "magenta", fuchsia: "magenta"
  }[name]
  return slot ? pal[slot] : pal.muted
}

// A pull request's glyph and color: merged, closed, failing, or open.
function prLook(pr, pal) {
  if (!pr) return null
  // Octicons: git-merge, git-pull-request-closed, git-pull-request.
  if (pr.state === "merged") return ["\uf419", pal.magenta]
  if (pr.state === "closed") return ["\uf4dc", pal.red]
  if (pr.checks === "failure" || pr.review === "CHANGES_REQUESTED") return ["\uf407", pal.red]
  if (pr.checks === "pending") return ["\uf407", pal.yellow]
  return ["\uf407", pal.green]
}


// A plan outlives the feed's own window for its stop (stopped rows leave 12 h
// after the stop, limits 12 h after the reset): then nothing can use it.
// Plans end this way, not by host, so a machine reached under a new name keeps
// them, and one removed for good leaves nothing behind.
function planExpired(entry, now) {
  return now > Math.max(entry.resetAt || 0, entry.ended || 0, entry.dismissed || 0) + 13 * 3600000
}

// A stopped thread the user dismissed stays out of sight until it stops
// again (a new run ends at a new time).
function dismissed(t, plan) {
  return !!(plan && plan.dismissed && stopped(t) && plan.dismissed === t.ended)
}

// The buttons a row shows, as [i18n key, action, phase]; only what that state
// needs. Questions and approvals open the thread in T3 (they need its
// context); stopped threads resume, wait for their limit, snooze or dismiss
// right in the list. ctx: { phase: limitPhase(), snoozed, ownSnooze, resuming }.
//   question -> Answer · approval -> Approve · failed -> Resume, Dismiss
//   limit: not planned -> On reset, Snooze · planned -> Cancel, Snooze
//          T3 resumes it -> Snooze · reset -> Resume, Dismiss
//   snoozed by you -> Wake · snoozed by T3, resuming, anything else -> none
function actions(t, ctx) {
  if (t.state === "input") return [["answer", "open", "input"]]
  if (t.state === "perm") return [["approve", "open", "perm"]]
  if (!stopped(t) || ctx.resuming) return []
  if (t.state === "failed") return [["resume", "resume", "working"], ["dismiss", "dismiss", ""]]
  if (ctx.snoozed) return ctx.ownSnooze ? [["wake", "unsnooze", ""]] : []
  switch (ctx.phase) {
    case "reset": return [["resume", "resume", "working"], ["dismiss", "dismiss", ""]]
    case "armed": return [["cancel", "disarm", ""], ["snooze", "snooze", ""]]
    case "t3": return [["snooze", "snooze", ""]]
    case "t3reset": return []
    default: return [["resumeAt", "arm", "working"], ["snooze", "snooze", ""]]
  }
}

// [[title, detail], ...] -> the bar's tooltip, one thread a line.
function tipLines(pairs) {
  var cut = function(s, max) { return s.length > max ? s.slice(0, max - 1).trim() + "…" : s }
  var lines = pairs.slice(0, 8).map(function(p) { return toastText(cut(plain(p[0]), 40) + (p[1] ? "  ·  " + cut(plain(p[1]), 60) : "")) })
  if (pairs.length > 8) lines.push("+" + (pairs.length - 8))
  return lines.join("\n")
}

// Questions in full, each under its title, in lines of a readable length.
function askLines(pairs) {
  return pairs.slice(0, 3).map(function(p) {
    var lines = [""]
    toastText(plain(p[1])).slice(0, 300).split(" ").forEach(function(word) {
      var at = lines.length - 1
      while (word.length > 56) { lines.push(word.slice(0, 56)); word = word.slice(56); at = lines.length - 1 }
      if (lines[at] !== "" && lines[at].length + 1 + word.length > 56) lines.push(word)
      else lines[at] += (lines[at] ? " " : "") + word
    })
    var title = toastText(plain(p[0]))
    return [title.length > 56 ? title.slice(0, 55) + "…" : title].concat(lines.filter(function(l) { return l !== "" }).slice(0, 5)).join("\n")
  }).concat(pairs.length > 3 ? ["+" + (pairs.length - 3)] : []).join("\n\n")
}

// What a state change is about, so a change toasts once: a new question gets
// a new `since`, a new finish a new `ended`.
function stateKey(t) {
  return t.state + "@" + (finished(t) ? t.ended : t.since)
}

// prev: { id: stateKey } from the last snapshot of the same host. Returns
// the threads that just started waiting on the user, or just finished.
function transitions(prev, threads) {
  return threads.filter(function(t) {
    return TOASTS.indexOf(t.state) !== -1 && prev[t.id] !== stateKey(t)
  })
}

function keys(threads) {
  var out = {}
  threads.forEach(function(t) { out[t.id] = stateKey(t) })
  return out
}

// A step as an i18n key and its argument: ["step.edit", "README.md"].
function stepText(step) {
  if (!step) return ["", ""]
  var d = step.detail
  switch (step.type) {
    case "command_execution": return d ? ["step.command", d] : ["", ""]
    case "file_change": return d ? ["step.edit", d.split("/").pop()] : ["", ""]
    case "dynamic_tool": return d ? ["step.tool", d.split("__").pop()] : ["", ""]
    case "subagent": return ["step.subagent", d]
    case "watch_pr": return ["step.watchPr", d]
    case "wait_thread": return ["step.waitThread", ""]
    case "background": return d ? ["step.background", d] : ["step.backgroundAny", ""]
    case "web_search": return ["step.search", ""]
    case "reasoning": return ["step.thinking", ""]
    case "assistant_message": return ["step.writing", ""]
    default: return ["", ""]
  }
}

// ---- What a working thread is doing, in plain words ----

// Verbs that open a command's description ("Read the data model"), so every
// line speaks in one voice ("Reading the data model"). A word that isn't
// listed is left as written, other languages included.
var VERBS = ("add,analyze,append,apply,ask,audit,back,benchmark,build,calculate,capture,check,clean,clear,clone,close,collect,commit,compare,"
  + "compile,compute,confirm,convert,copy,correct,count,crawl,crop,create,debug,delete,deploy,describe,detect,diff,dig,disable,display,download,draw,drop,dump,edit,"
  + "enable,examine,execute,explore,export,extract,fetch,filter,find,finish,fix,format,generate,get,grep,identify,import,inspect,install,"
  + "investigate,kill,launch,link,list,load,locate,lock,log,look,make,map,measure,merge,migrate,move,open,parse,patch,ping,plot,poll,prepare,"
  + "print,probe,profile,publish,pull,push,put,query,read,rebuild,record,refresh,reload,remove,rename,render,replace,reproduce,rerun,reset,"
  + "resize,restart,restore,restyle,resolve,retry,review,rewrite,run,sample,save,scan,schedule,screenshot,search,see,send,set,show,skip,sort,split,start,stop,strip,"
  + "summarize,swap,switch,sync,tag,take,test,tighten,time,trace,trim,try,turn,uninstall,update,upgrade,upload,use,validate,verify,view,wait,watch,wire,write").split(",")
var DOUBLED = "commit,crop,debug,dig,drop,get,log,map,plot,put,rerun,reset,run,scan,set,skip,split,stop,strip,swap,tag,trim".split(",")
// Later verbs follow ("Take the lock and build it" -> "...and building it"),
// but only those that are hardly ever nouns ("and test results").
var CLEAR = "add,apply,build,calculate,capture,check,compare,compile,confirm,copy,create,delete,deploy,extract,fetch,find,fix,generate,get,"
  + "inspect,install,launch,make,open,print,read,reload,remove,render,replace,restart,run,save,see,send,take,update,validate,verify,write"
CLEAR = CLEAR.split(",")
function ing(verb) {
  return DOUBLED.indexOf(verb) !== -1 ? verb + verb.slice(-1) + "ing" : /[^e]e$/.test(verb) ? verb.slice(0, -1) + "ing" : verb + "ing"
}
function gerund(text) {
  var m = /^([A-Za-z]+)(?=[\s,]|$)/.exec(text), verb = m ? m[1].toLowerCase() : ""
  if (VERBS.indexOf(verb) === -1) return text
  var first = ing(verb)
  return first.charAt(0).toUpperCase() + first.slice(1) + text.slice(m[0].length)
    .replace(/((?:,? and|,? then|,) )([a-z]+)(?= )/g, function(all, join, word) { return CLEAR.indexOf(word) === -1 ? all : join + ing(word) })
}

function plain(text) {
  return String(text || "").replace(/[`*]+/g, "").replace(/\s+/g, " ").trim()
}
function basename(path) { return path.replace(/\/+$/, "").split("/").pop() }

// A thought's opening clause: "I'm checking the gate, which..." -> "Checking
// the gate". A clause of a word or two says too little, so it runs on.
function clause(text) {
  var s = plain(text).replace(/^I['’]m\s+/, "")
  var at = /[.!?;:,](?=\s|$)|\s[–—-]\s/g, m
  while ((m = at.exec(s))) if (m.index >= 14) { s = s.slice(0, m.index); break }
  // A cut inside a bracket takes the whole bracket with it.
  s = s.replace(/\s*\([^)]*$/, "").replace(/[.!?;:,]+$/, "")
  return s.charAt(0).toUpperCase() + s.slice(1)
}

// One raw step of the feed, checked and clipped like every other field.
function stepOf(raw) {
  var ok = Array.isArray(raw)
  return { type: ok ? clip(raw[0], 40) : "", start: ok && raw[1] > 0 ? Number(raw[1]) : 0, end: ok && raw[2] > 0 ? Number(raw[2]) : 0, text: ok ? clip(raw[3], 160) : "" }
}
function stepsOf(t) { return ((t && t.steps) || []).map(stepOf).filter(function(s) { return s.start > 0 }) }
function lastStep(t) { return t && t.steps && t.steps.length ? stepOf(t.steps[t.steps.length - 1]) : null }

// The newest step with something to say; a file read only when nothing else has.
function newestSaying(steps) {
  var read = null
  for (var i = steps.length - 1; i >= 0; i--) {
    var s = stepOf(steps[i])
    if (s.text === "") continue
    if (s.type !== "tool_title") return s
    read = read || s
  }
  return read
}

// The step as [i18n key, argument]; the key is "" when the text is already a
// whole line, and both are "" when nothing readable is known.
function doingText(doing) {
  var d = doing ? plain(doing.text) : ""
  if (d === "") return ["", ""]
  switch (doing.type) {
    case "command_execution": return ["", gerund(d)]
    case "reasoning": return ["", clause(d)]
    case "subagent": return ["step.subagent", d]
    case "file_change": return ["step.edit", basename(d)]
    case "web_search":
      var site = /^https?:\/\/(?:www\.)?([^\/?#]+)/i.exec(d)
      return site ? ["step.read", site[1]] : ["step.searchFor", d]
    case "tool_title":
      if (d.indexOf("Read ") === 0) return ["step.read", basename(d.slice(5))]
      if (d.indexOf("Skill: ") === 0) return ["step.skill", d.slice(7)]
  }
  return ["", ""]
}

// A line cut down to the few words the bar has room for: a verb and what it is
// about, without articles, ending on a whole phrase ("Checking the shell log
// for widget errors" -> "Checking shell log"). "" when that leaves too little
// to say anything ("Checking whether it..."), so an earlier step can speak.
var SMALL = "for,from,to,and,with,in,on,at,of,by,through,into,over,out,up,against,without,via,as,or,but,then,so,after,before,between,across,per,about,not,vs".split(",")
var TURNS = "whether,if,which,that,how,what,why,where,when,while,who,since,because,is,are,was,were,has,have,does,do,can,gets,it,i,them,there,there's".split(",")
var EMPTY = "noting,noticing,realizing,thinking,wondering,assuming,seeing,considering,weighing,leaning,sticking,deciding,confirming,waiting,hoping,now".split(",")
function has(list, word) { return list.indexOf(word.toLowerCase().replace(/[,;:.]+$/, "")) !== -1 }
function brief(text, max) {
  var s = plain(text), going = /^Going to ([a-z]+)\b(.*)$/i.exec(s)
  if (going) s = has(VERBS, going[1]) ? gerund(going[1].charAt(0).toUpperCase() + going[1].slice(1) + going[2]) : going[1].charAt(0).toUpperCase() + going[1].slice(1) + going[2]
  var words = s.split(" ").filter(function(w, i) { return i === 0 || !/^(the|a|an|my|its|their|this|these|those|your|user's)$/i.test(w) })
  // Thinking aloud, not doing.
  if (has(EMPTY, words[0]) && (words.length < 3 || has(TURNS, words[1]) || !/ing$/i.test(words[0]) || has(EMPTY, words[0]) && /^(noting|noticing|realizing|thinking|wondering|assuming)$/i.test(words[0]))) return ""
  var out = []
  for (var i = 0; i < words.length; i++) {
    if (i > 0 && has(TURNS, words[i])) break
    if (i >= 3 && has(SMALL, words[i])) break
    // Too long to finish: half a phrase says less than an earlier step does.
    if (out.concat(words[i]).join(" ").length > max) return ""
    // A path or a code name says nothing at a glance.
    if (i > 0 && /[\/\\={}<>|$]|^\.|\w\.\w+\.\w|_\w+_/.test(words[i])) return ""
    out.push(words[i])
    if (i >= 1 && /[,;:]$/.test(words[i])) break
  }
  while (out.length > 1 && has(SMALL, out[out.length - 1])) out.pop()
  var line = out.join(" ").replace(/[,;:.]+$/, "")
  return out.length < 2 || (line.match(/"/g) || []).length % 2 ? "" : line
}

// What kind of work a step is; the panel colors its bars by it.
function kind(type) {
  return { reasoning: "think", file_change: "edit", web_search: "look", file_search: "look", tool_title: "look" }[type] || "run"
}
// The newest of the last few steps that has something short to say, as
// [i18n key, argument] or ["", words]; null when none does.
function briefStep(steps, max) {
  for (var i = steps.length - 1; i >= 0 && i >= steps.length - 10; i--) {
    var s = stepOf(steps[i]), d = doingText(s)
    if (s.type === "subagent") {
      var job = plain(s.text).split(/[:,;(]/)[0].trim()
      if (job !== "" && job.length <= max) return ["", gerund(job)]
      continue
    }
    if (s.type === "file_change" || s.type === "tool_title") { if (d[1] !== "" && d[1].length <= max - 8) return d; continue }
    if (s.type === "web_search") return ["step.search", ""]
    var words = d[0] === "" && d[1] !== "" ? brief(d[1], max) : ""
    if (words !== "") return ["", words]
  }
  return null
}

// A step's bar, 0..1, by how long it took: a second is small, two minutes full.
// Logarithmic, or one long step would flatten all the others.
function barHeight(ms) {
  return Math.max(0.08, Math.min(1, Math.log(1 + Math.max(0, ms) / 1000) / Math.log(121)))
}

// The thread the bar tells about: one that needs you, else the one that
// started working last, then one that waits. A stopped thread stays listed
// for hours, so it leads only when nothing moves. threads come from merge(),
// whose order within a group only changes when a thread starts or ends, so
// the bar never hops between two working threads.
function lead(threads, flash) {
  var first = function(test) { return threads.filter(test)[0] || null }
  // A question outranks the moment something else ends.
  var asks = first(asking)
  if (asks) return asks
  if (flash) {
    var ended = first(function(t) { return t.state === flash })
    if (ended) return ended
  }
  return first(live) || first(function(t) { return t.state === "waiting" })
    || first(stopped) || first(function(t) { return t.state === "stale" })
}

// A pull request as an i18n key: the one thing worth knowing about it now.
function prText(pr) {
  if (!pr) return ""
  if (pr.state === "merged") return "pr.merged"
  if (pr.state === "closed") return "pr.closed"
  if (pr.checks === "failure") return "pr.failing"
  if (pr.review === "CHANGES_REQUESTED") return "pr.changes"
  if (pr.review === "APPROVED") return "pr.approved"
  if (pr.checks === "pending") return "pr.pending"
  if (pr.checks === "success") return "pr.passing"
  return "pr.open"
}

// What a perm thread asks for, as an i18n key and its argument, taken from
// the approval's own item: the command to run, or the file to read or edit.
function permText(t) {
  var d = t.permDetail || ""
  if (d !== "" && t.askKind === "command") return ["perm.commandRun", d]
  if (d !== "" && t.askKind === "file-change") return ["perm.editFile", d.split("/").pop()]
  if (d !== "" && t.askKind === "file-read") return ["perm.readFile", d.split("/").pop()]
  return [{ command: "perm.command", "file-read": "perm.read", "file-change": "perm.edit" }[t.askKind] || "perm.other", ""]
}

// Notification bodies are markup; thread text must show as typed.
function escapeMarkup(text) {
  return String(text || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
}

// omarchy-notification-send reads a leading "-" as one of its flags; a
// zero-width space keeps a title like "--exec x" plain text.
function safeArg(text) {
  var s = String(text || "")
  return s.charAt(0) === "-" ? "​" + s : s
}

// 134000 -> "2:14", 3725000 -> "1:02:05".
function elapsed(ms) {
  var s = Math.max(0, Math.floor(ms / 1000))
  var h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, sec = s % 60
  var pad = function(n) { return n < 10 ? "0" + n : String(n) }
  return h > 0 ? h + ":" + pad(m) + ":" + pad(sec) : m + ":" + pad(sec)
}

function threadUrl(t) {
  return "t3code://threads/" + t.env + "/" + t.id
}

// Claude's session and weekly limits out of `t3 usage limits`, or null when
// that says nothing. Only a number and a time are taken from it.
function usageOf(text, now) {
  var data
  try { data = JSON.parse(text) } catch (e) { return null }
  if (!data || !Array.isArray(data.accounts)) return null
  var claude = data.accounts.slice(0, 12).filter(function(a) { return a && a.driver === "claudeAgent" && a.limits && Array.isArray(a.limits.windows) })[0]
  if (!claude) return []
  var out = [], account = accountOf(String(claude.id || "").split(":").pop())
  ;["Session", "Weekly"].forEach(function(label) {
    var w = claude.limits.windows.slice(0, 20).filter(function(x) { return x && x.label === label })[0]
    if (!w || typeof w.remainingPercent !== "number" || !isFinite(w.remainingPercent)) return
    var reset = time(w.resetsAt), used = Math.round(100 - Math.max(0, Math.min(100, w.remainingPercent)))
    var span = typeof w.windowDurationMins === "number" && w.windowDurationMins > 0 ? w.windowDurationMins * 60000 : 0
    // Reset since it was last looked up.
    if (reset > 0 && reset <= now) { used = 0; reset = 0 }
    out.push({ key: label.toLowerCase(), used: used, reset: reset, span: span, checked: time(claude.limits.checkedAt), account: account })
  })
  return out
}

// Numbers kept from before, checked like any other input. A limit that has
// reset since then starts over.
function keptUsage(list, now) {
  if (!Array.isArray(list)) return []
  return list.slice(0, 2).filter(function(u) {
    return u && (u.key === "session" || u.key === "weekly") && [u.used, u.reset, u.span].every(function(n) { return typeof n === "number" && isFinite(n) && n >= 0 })
  }).map(function(u) {
    var over = u.reset > 0 && u.reset <= now
    return { key: u.key, used: over ? 0 : Math.min(100, Math.round(u.used)), reset: over ? 0 : u.reset, span: u.span, checked: u.checked > 0 ? Number(u.checked) : 0, account: accountOf(u.account) }
  })
}

// T3 Code's own name for the Claude account, which is handed to a command.
function accountOf(name) { return typeof name === "string" && /^[A-Za-z0-9][A-Za-z0-9_.-]{0,99}$/.test(name) ? name : "" }

// Whether the numbers are a minute old or more.
function usageAged(list, now) {
  return list.length > 0 && !(now - list[0].checked < 60000)
}

// Whether Claude may be asked again. Never within a minute of the last time,
// and after a try that brought nothing not for 5 minutes, then 15, then an
// hour. A time ahead of the clock counts as just now.
function mayCheck(tried, now) {
  var wait = [1, 5, 15, 60][Math.max(0, Math.min(3, tried.failed))] * 60000
  return !(tried.at > 0) || now - tried.at >= wait
}

// The last try, kept over a restart so that restarting asks no sooner.
function keptTry(kept, now) {
  var ok = kept && [kept.at, kept.failed].every(function(n) { return typeof n === "number" && isFinite(n) && n >= 0 })
  return ok ? { at: Math.min(kept.at, now), failed: Math.min(3, Math.floor(kept.failed)) } : { at: 0, failed: 0 }
}

// How much of a limit an even use of it would have taken by now, 0 to 100, or
// -1 when its length or its end is not known.
function paceOf(use, now) {
  if (!(use.reset > now) || !(use.span > 0)) return -1
  return Math.max(0, Math.min(100, 100 * (1 - (use.reset - now) / use.span)))
}

// The one that needs you most: a question, else a stop that needs a hand.
function urgent(threads, toneOf) {
  return threads.filter(asking)[0] || threads.filter(function(t) { return stopped(t) && toneOf(t) !== "waiting" })[0] || null
}

// "2h 10m", "3d 4h", "12m": how long until a limit resets.
function until(ms) {
  if (!(ms > 0)) return ""
  var m = Math.ceil(ms / 60000), h = Math.floor(m / 60), d = Math.floor(h / 24)
  return d ? d + "d " + h % 24 + "h" : h ? h + "h " + m % 60 + "m" : m + "m"
}
