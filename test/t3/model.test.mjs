// node tests/model.test.mjs — checks Model.js, which the QML imports.
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const src = readFileSync(new URL("../../Model.js", import.meta.url), "utf8").replace(".pragma library", "")
const names = "parseHosts feedHosts parseLine owner planExpired merge count stateKey transitions keys asking markStale glyph limitPhase snoozed dismissed actions toastText readable inkOn contrast phaseColor projectColor prLook t3Palette luminance stepText doingText lead brief briefStep kind barHeight stepsOf lastStep newestSaying tipLines prText permText escapeMarkup safeArg elapsed threadUrl usageOf urgent until askLines paceOf keptUsage accountOf usageAged mayCheck keptTry"
const M = vm.runInThisContext(`(() => { ${src}\nreturn { ${names.split(" ").join(", ")} } })()`)

const env = "7262cf01-c98b-4af8-af5f-e943001b545d"
const id = "cd44952b-1db2-4a50-acfd-dde0414d497e"
const id2 = "d6f5e8bb-2b83-43d5-8e6a-a1d71aa3ca38"

// Hosts: commas, spaces, and nothing ssh could take as an option.
assert.deepEqual(M.parseHosts(" mac, box2 ,,-oProxyCommand=x, a b"), ["mac", "box2"])

// This machine first, then the named ones, each once, and an end to them.
assert.deepEqual(M.feedHosts("mac, box2", "box2,box3"), ["", "mac", "box2", "box3"])
const many = M.feedHosts("mine", Array.from({ length: 500 }, (_, i) => "h" + i).join())
assert.equal(many.length, 17)
assert.deepEqual(many.slice(0, 2), ["", "mine"])

// Feed lines from another machine are untrusted: bad ids, unknown states and
// junk are dropped, text is clipped, odd shapes become null.
const parsed = M.parseLine(JSON.stringify({ env, threads: [
  { id, state: "input", title: "x".repeat(500), question: "q".repeat(900), step: ["command_execution", "c".repeat(900)],
    pr: { n: 12, state: "open", checks: "failure", review: null }, since: "2026-11-23T19:35:48.235Z", ended: "" },
  { id: "$(rm -rf ~)", state: "working", title: "evil" },
  { id, state: "hacked", title: "unknown state" },
  { id: id2, state: "done", title: "<img src=https://example.invalid/t>", step: "nope", pr: { n: "12" }, since: "x", ended: "2026-11-23T20:00:00Z" },
] }))
assert.equal(parsed.threads.length, 2)
const [ask, fin] = parsed.threads
assert.equal(ask.title.length, 120)
assert.equal(ask.question.length, 300)
assert.equal(ask.step.detail.length, 160)
assert.deepEqual(ask.pr, { n: 12, state: "open", checks: "failure", review: "" })
assert.equal(fin.step, null)
assert.equal(fin.pr, null)
assert.equal(fin.since, 0)
assert.ok(fin.ended > 0)
for (const bad of ["not json", "", JSON.stringify({ env: "../x", threads: [] })]) assert.equal(M.parseLine(bad), null)

// Merge in mobile's order: needs you (longest waiting first), failed, working
// and starting (newest first), then done and stale.
const t = (id, state, since, ended = 0) => ({ id, state, since, ended, title: id, step: null, pr: null })
const merged = M.merge({
  "": { env, threads: [t("work-old", "working", 1), t("done", "done", 1, 50), t("failed", "failed", 1, 40)] },
  mac: { env, threads: [t("perm", "perm", 9), t("start", "starting", 5), t("input", "input", 3)] },
})
assert.deepEqual(merged.map(x => x.id + "@" + x.host), ["input@mac", "perm@mac", "failed@", "start@mac", "work-old@", "done@"])
assert.equal(M.count(merged, "working"), 1)

// A dropped host: in-flight threads go stale, finished ones leave.
assert.deepEqual(M.markStale([t("a", "working", 1), t("b", "input", 2), t("c", "done", 1, 2)]).map(x => x.id + ":" + x.state), ["a:stale", "b:stale"])

assert.deepEqual(M.merge({ "": { env, threads: [t("d", "done", 1, 9), t("w", "waiting", 1), t("x", "working", 1)] } }).map(x => x.id), ["x", "w", "d"])
assert.equal(M.parseLine(JSON.stringify({ env, threads: [{ id, state: "waiting", step: ["watch_pr", "76"] }] })).threads[0].state, "waiting")
assert.deepEqual(M.transitions({}, [t("w", "waiting", 1)]), [])
assert.deepEqual(M.stepText({ type: "watch_pr", detail: "76" }), ["step.watchPr", "76"])
assert.deepEqual(M.stepText({ type: "wait_thread", detail: "" }), ["step.waitThread", ""])
assert.deepEqual(M.stepText({ type: "background", detail: "" }), ["step.backgroundAny", ""])

// Failed and limited threads: failure and T3's own recovery are parsed and
// clipped; junk becomes null.
const lim = M.parseLine(JSON.stringify({ env, threads: [
  { id, state: "limited", title: "x", since: "2026-11-24T10:00:00Z", ended: "2026-11-24T10:05:00Z",
    failure: { class: "usage_limit", message: "m".repeat(500), resetAt: "2026-11-24T12:00:00Z" }, recovery: { autoResume: true, snooze: "yes" } },
  { id: id2, state: "failed", title: "y", failure: "nope", recovery: 7 },
] })).threads
assert.equal(lim[0].failure.cls, "usage_limit")
assert.equal(lim[0].failure.message.length, 200)
assert.deepEqual(lim[0].recovery, { autoResume: true, snooze: false })
assert.equal(lim[1].failure, null)
assert.equal(lim[1].recovery, null)

// Where a limited thread stands, and whether it is snoozed out of the bar.
const reset = Date.parse("2026-11-24T12:00:00Z"), early = reset - 60000, late = reset + 1
const L = (recovery = null) => ({ state: "limited", failure: { cls: "usage_limit", resetAt: reset }, recovery })
assert.equal(M.limitPhase(L(), late, undefined), "reset")
assert.equal(M.limitPhase(L({ autoResume: true, snooze: false }), early, { resume: true }), "t3")
assert.equal(M.limitPhase(L(), early, { resume: true }), "armed")
assert.equal(M.limitPhase(L(), early, undefined), "wait")
assert.equal(M.limitPhase({ state: "limited", failure: { resetAt: 0 } }, early), "reset")
assert.equal(M.snoozed(L(), early, { snooze: true }), true)
assert.equal(M.snoozed(L({ autoResume: false, snooze: true }), early), true)
assert.equal(M.snoozed(L(), late, { snooze: true }), false)
assert.equal(M.snoozed(L(), early, undefined), false)
assert.equal(M.snoozed({ state: "failed", failure: { resetAt: reset } }, early, { snooze: true }), false)

// Every state's buttons: only what that state needs.
const A = (state, ctx = {}) => M.actions({ state }, Object.assign({ phase: "wait", snoozed: false, ownSnooze: false, resuming: false }, ctx)).map(x => x[0]).join(",")
for (const s of ["starting", "working", "stale", "done"]) assert.equal(A(s), "", s)
assert.equal(A("input"), "answer")
assert.equal(A("perm"), "approve")
assert.equal(A("failed"), "resume,dismiss")
assert.equal(A("failed", { resuming: true }), "")
assert.equal(A("limited", { phase: "wait" }), "resumeAt,snooze")
assert.equal(A("limited", { phase: "armed" }), "cancel,snooze")
assert.equal(A("limited", { phase: "t3" }), "snooze")
assert.equal(A("limited", { phase: "reset" }), "resume,dismiss")
assert.equal(A("limited", { phase: "wait", snoozed: true, ownSnooze: true }), "wake")
assert.equal(A("limited", { phase: "wait", snoozed: true, ownSnooze: false }), "")
assert.equal(A("limited", { phase: "reset", resuming: true }), "")
// Opening is the only thing a question or approval offers, whatever else is true.
assert.equal(A("input", { resuming: true, snoozed: true }), "answer")
for (const [, , phase] of [].concat(...["input", "perm", "failed"].map(s => M.actions({ state: s }, { phase: "wait" }))))
  assert.ok(["input", "perm", "working", ""].includes(phase))

// Dismissed: a stopped thread hides until it stops again.
assert.equal(M.dismissed({ state: "failed", ended: 5 }, { dismissed: 5 }), true)
assert.equal(M.dismissed({ state: "failed", ended: 9 }, { dismissed: 5 }), false)
assert.equal(M.dismissed({ state: "working", ended: 5 }, { dismissed: 5 }), false)
assert.equal(M.dismissed({ state: "failed", ended: 5 }, undefined), false)

// Approval text comes from the approval's own item.
assert.deepEqual(M.permText({ askKind: "command", permDetail: "rm -rf build" }), ["perm.commandRun", "rm -rf build"])
assert.deepEqual(M.permText({ askKind: "file-change", permDetail: "/a/b/Hero.tsx" }), ["perm.editFile", "Hero.tsx"])
assert.deepEqual(M.permText({ askKind: "command", permDetail: "", step: { type: "command_execution", detail: "other" } }), ["perm.command", ""])

// T3 owns a limit it armed itself: no Resume before or after its reset.
assert.equal(M.limitPhase(L({ autoResume: true, snooze: false }), late, undefined), "t3reset")
assert.equal(A("limited", { phase: "t3reset" }), "")

// Theme colors: too-dim colors are lifted to read; button labels pick black or white.
const pal = { red: "#c38b7b", green: "#87a9b0", yellow: "#6B5E73", blue: "#b59790", magenta: "#c4d8e2", cyan: "#a5a0b6", muted: "#584e51", fg: "#e0e0e0", bg: "#101315" }
assert.ok(M.contrast(M.readable(pal.yellow, pal.bg, pal.fg), pal.bg) >= 3)
assert.equal(M.readable("#7dd3fc", "#000000", "#ffffff"), "#7dd3fc")
assert.equal(M.inkOn("#fcd34d"), "#000000")
assert.equal(M.inkOn("#4f46e5"), "#ffffff")
assert.equal(M.phaseColor("input", pal), pal.magenta)
assert.equal(M.phaseColor("limited", pal), pal.red)
assert.equal(M.projectColor("indigo", pal), pal.magenta)
assert.equal(M.projectColor("sky", pal), pal.blue)
assert.equal(M.projectColor("gray", pal), pal.muted)
assert.deepEqual(M.prLook({ state: "merged" }, pal), ["\uf419", pal.magenta])
assert.deepEqual(M.prLook({ state: "open", checks: "failure" }, pal), ["\uf407", pal.red])
assert.equal(M.prLook(null, pal), null)

// T3's vivid palette by default, its darker stops on a light surface.
assert.equal(M.t3Palette(false).yellow, "#fcd34d")
assert.equal(M.t3Palette(true).magenta, "#4f46e5")
assert.ok(M.luminance("#ffffff") > 0.9 && M.luminance("#101315") < 0.1)

// Small text reaches 4.5:1; Qt's translucent "#aarrggbb" still counts.
assert.ok(M.contrast(M.readable("#584e51", "#101315", "#e0e0e0", 4.5), "#101315") >= 4.5)
assert.ok(M.contrast(M.readable(pal.yellow, "#cc101315", pal.fg), pal.bg) >= 3)
// Toast text can't turn into markup, however many times it is decoded.
assert.equal(M.toastText("<b>x</b>"), "\u2039b\u203ax\u2039/b\u203a")
for (const s of ["&lt;b&gt;x&lt;/b&gt;", "&#60;b&#62;", "&#x3c;a href=&quot;u&quot;&#x3e;", "&amp;lt;b&amp;gt;"])
  assert.ok(!/&#?[A-Za-z0-9]+;/.test(M.toastText(s)), s)

// New fields from another machine are checked too.
const extra = M.parseLine(JSON.stringify({ env, threads: [{ id, state: "working", title: "x", projectColor: "Blue; rm", issue: "#40471" }, { id: id2, state: "working", title: "y", projectColor: "indigo", issue: "<b>1</b>" }] })).threads
assert.deepEqual(extra.map(x => [x.projectColor, x.issue]), [["", "#40471"], ["indigo", ""]])

assert.equal(M.glyph("input"), "󰋗")

// Transitions: a host's next snapshot toasts what newly waits or finishes, once.
const before = [t("a", "working", 1), t("b", "input", 2)]
const after = [t("a", "done", 1, 9), t("b", "input", 2), t("c", "perm", 3), t("d", "working", 4), t("e", "stale", 1), t("f", "starting", 5)]
assert.deepEqual(M.transitions(M.keys(before), after).map(x => x.id), ["a", "c"])
assert.deepEqual(M.transitions(M.keys(after), after), [])
// A second question on the same thread is a new state, so it toasts again.
assert.deepEqual(M.transitions(M.keys(before), [t("b", "input", 7)]).map(x => x.id), ["b"])

// Step and PR text.
assert.deepEqual(M.stepText({ type: "file_change", detail: "/home/u/x/README.md" }), ["step.edit", "README.md"])
assert.deepEqual(M.stepText({ type: "dynamic_tool", detail: "mcp__t3-code__t3_project_list" }), ["step.tool", "t3_project_list"])
assert.deepEqual(M.stepText({ type: "reasoning", detail: "" }), ["step.thinking", ""])
assert.deepEqual(M.stepText({ type: "checkpoint", detail: "" }), ["", ""])
assert.deepEqual(M.stepText(null), ["", ""])

// What a working thread is doing, in plain words.
const says = (type, text) => M.doingText({ type, text })
assert.deepEqual(says("command_execution", "Read the data model"), ["", "Reading the data model"])
assert.deepEqual(says("command_execution", "Run tests, then stop"), ["", "Running tests, then stop"])
assert.deepEqual(says("command_execution", "Take the lock and build it"), ["", "Taking the lock and building it"])
assert.deepEqual(says("command_execution", "Debug the letter and test results"), ["", "Debugging the letter and test results"])
assert.deepEqual(says("command_execution", "Install, restart it once, and capture it"), ["", "Installing, restarting it once, and capturing it"])
assert.deepEqual(says("command_execution", "See the log"), ["", "Seeing the log"])
assert.deepEqual(says("command_execution", "Kør i headless browser"), ["", "Kør i headless browser"])
assert.deepEqual(says("reasoning", "I'm checking the Atwood machine problem, which is numbered 3. Next"), ["", "Checking the Atwood machine problem"])
assert.deepEqual(says("reasoning", "I’m checking which rows use `PARTOPT` (1894, 1902)."), ["", "Checking which rows use PARTOPT"])
assert.deepEqual(says("reasoning", "I'm waiting, and reading feed.sh v2.1 now."), ["", "Waiting, and reading feed.sh v2.1 now"])
assert.deepEqual(says("subagent", "Review"), ["step.subagent", "Review"])
assert.deepEqual(says("file_change", "/home/u/x/README.md"), ["step.edit", "README.md"])
assert.deepEqual(says("web_search", "https://www.t3.codes/docs?x=1"), ["step.read", "t3.codes"])
assert.deepEqual(says("web_search", "qt elide text"), ["step.searchFor", "qt elide text"])
assert.deepEqual(says("tool_title", "Read /a/b/Bar.qml"), ["step.read", "Bar.qml"])
assert.deepEqual(says("tool_title", "Skill: quiz"), ["step.skill", "quiz"])
assert.deepEqual(says("other", "x"), ["", ""])
assert.deepEqual(M.doingText(null), ["", ""])
// The newest step that says something; a file read only when nothing else does.
const saying = (...steps) => M.newestSaying(steps)
assert.equal(saying(["reasoning", 1, 2, "a"], ["tool_title", 3, 4, "Read /x"], ["command_execution", 5, 0, ""]).text, "a")
assert.equal(saying(["tool_title", 3, 4, "Read /x"]).text, "Read /x")
assert.equal(saying(), null)
assert.equal(M.lastStep({ steps: [["a", 1, 2, ""], ["b", 3, 0, ""]] }).start, 3)
assert.equal(M.lastStep({}), null)

// The bar's thread: one that needs you, then a working one, never a stop from
// hours ago while something runs; a finish leads while it flashes.
const mixed = [t("f", "failed", 1, 2), t("a", "working", 9), t("b", "working", 5), t("w", "waiting", 1), t("d", "done", 1, 9)]
assert.equal(M.lead(mixed, "").id, "a")
assert.equal(M.lead([...mixed, t("q", "input", 1)], "").id, "q")
assert.equal(M.lead(mixed, "done").id, "d")
assert.equal(M.lead([mixed[0]], "").id, "f")
assert.equal(M.lead([], "done"), null)
// A question is never covered by something else ending.
assert.equal(M.lead([...mixed, t("q", "input", 1)], "done").id, "q")
// Threads that agents or a schedule start are threads too; what a shell could read is not.
const withId = i => M.parseLine(JSON.stringify({ env, threads: [{ id: i, title: "x", state: "working" }] })).threads.length
assert.equal(withId("mcp:" + id), 1)
assert.equal(withId("mcp:x;rm -rf /"), 0)
assert.equal(withId("thread:project:mcp%3A" + id + ":" + id), 1)
for (const bad of ["$(reboot)xx", "`reboot`xx", "aaaaaaaa b", "aaaaaaaa\nb", "-aaaaaaaa", "aaaaaaaa'b", "aaaaaaaa&b", "aaaaaaaa|b"]) assert.equal(withId(bad), 0, bad)

// The bar's few words: a verb and its object, or nothing.
const brief = x => M.brief(x, 32)
assert.equal(brief("Checking the shell log for widget errors"), "Checking shell log")
assert.equal(brief("Looking for leftovers from the preview runs"), "Looking for leftovers")
assert.equal(brief("Going to fix the test case"), "Fixing test case")
assert.equal(brief("Checking whether the output matches"), "")
assert.equal(brief("Noting that the .head rule depends on it"), "")
assert.equal(brief("Checking for a circular import between transition files"), "Checking for circular import")
assert.equal(brief("Reading the bar per-screen window instantiation code"), "")
assert.equal(brief("Reading ~/.config/hypr/x.conf"), "")
assert.equal(brief("Running tests"), "Running tests")
assert.equal(brief(""), "")
const step = (type, text, start = 1, end = 2) => [type, start, end, text]
// A weak newest step lets the one before it speak.
assert.deepEqual(M.briefStep([step("command_execution", "Run the tests"), step("reasoning", "I'm checking whether it works")], 26), ["", "Running tests"])
assert.deepEqual(M.briefStep([step("file_change", "/a/Bar.qml")], 26), ["step.edit", "Bar.qml"])
assert.deepEqual(M.briefStep([step("subagent", "Review the diff")], 26), ["", "Reviewing the diff"])
assert.equal(M.briefStep([step("command_execution", "")], 26), null)
assert.equal(M.kind("reasoning"), "think")
assert.equal(M.kind("anything"), "run")
assert.ok(M.barHeight(1000) < M.barHeight(10000) && M.barHeight(1e9) === 1 && M.barHeight(-5) === 0.08)
const withSteps = M.stepsOf(M.parseLine(JSON.stringify({ env, threads: [{ id, state: "working", steps: [["reasoning", 5, 0, "x".repeat(999)], "bad", ["a", -1, 0, ""]] }] })).threads[0])
assert.deepEqual(withSteps.map(s => [s.type, s.start, s.end, s.text.length]), [["reasoning", 5, 0, 160]])

// The tooltip can't be told to use plain text, so markup must arrive broken.
assert.equal(M.tipLines([["<img src=x>", "a & <b>"], ["B", ""]]), "‹img src=x›  ·  a & ‹b›\nB")
assert.equal(M.tipLines(Array(10).fill(["A", ""])).split("\n").pop(), "+2")
assert.equal(M.prText({ state: "open", checks: "failure", review: "APPROVED" }), "pr.failing")
assert.equal(M.prText({ state: "merged", checks: "failure" }), "pr.merged")
assert.equal(M.prText({ state: "open", checks: "success", review: "CHANGES_REQUESTED" }), "pr.changes")
assert.equal(M.prText(null), "")

// Permission text names the command when the latest step is that command.
assert.deepEqual(M.permText({ askKind: "command", step: null }), ["perm.command", ""])
assert.deepEqual(M.permText({ askKind: "file-change" }), ["perm.edit", ""])
assert.deepEqual(M.permText({ askKind: "permission" }), ["perm.other", ""])

// Toast text: markup shows as typed, and a leading "-" can't become a flag.
assert.equal(M.escapeMarkup("<img src=x> & <b>"), "&lt;img src=x&gt; &amp; &lt;b&gt;")
assert.equal(M.safeArg("--exec rm"), "​--exec rm")
assert.equal(M.safeArg("Done: x"), "Done: x")

assert.equal(M.elapsed(134000), "2:14")
assert.equal(M.elapsed(3725000), "1:02:05")
assert.equal(M.elapsed(-5), "0:00")
assert.equal(M.threadUrl({ env, id }), `t3code://threads/${env}/${id}`)

// One machine reached under two names: a live route keeps it, a stale one gives way.
const routes = { mac: { env, threads: [] }, "mac-wan": { env, threads: [] }, box: { env: id, threads: [] } }
assert.deepEqual(M.owner(routes, {}, "mac", env), { host: "mac-wan", live: true })
assert.deepEqual(M.owner(routes, { "mac-wan": 1 }, "mac", env), { host: "mac-wan", live: false })
assert.equal(M.owner(routes, {}, "box", id), null)
assert.equal(M.owner({ mac: null }, {}, "x", env), null)

// Plans end 13 h after their stop or reset, whatever host showed them.
const H = 3600000
assert.equal(M.planExpired({ resetAt: 10 * H, ended: 1 * H, dismissed: 0 }, 22 * H), false)
assert.equal(M.planExpired({ resetAt: 10 * H, ended: 1 * H, dismissed: 0 }, 24 * H), true)
assert.equal(M.planExpired({ resetAt: 0, ended: 0, dismissed: 5 * H }, 17 * H), false)
assert.equal(M.planExpired({ resetAt: 0, ended: 0, dismissed: 5 * H }, 19 * H), true)

console.log("model tests passed")

// AI usage: Claude's two limits, a reset that has passed, and nothing else kept.
const at = Date.parse("2026-12-23T10:00:00Z")
const usage = accounts => JSON.parse(JSON.stringify(M.usageOf(JSON.stringify({ accounts }), at)))
const claude = windows => ({ driver: "claudeAgent", displayName: "Claude", email: "a@b.c", limits: { windows } })
const other = { driver: "antigravity", displayName: "Antigravity", limits: { windows: [{ label: "Weekly", remainingPercent: 3 }] } }
assert.deepEqual(usage([other, null, claude([{ label: "Weekly", remainingPercent: 9.4, resetsAt: "2026-12-30T07:00:00Z", windowDurationMins: 10080 }, { label: "Opus", remainingPercent: 1 }, { label: "Session", remainingPercent: 3, resetsAt: "2026-12-23T09:00:00Z" }])]),
  [{ key: "session", used: 0, reset: 0, span: 0, checked: 0, account: "" }, { key: "weekly", used: 91, reset: Date.parse("2026-12-30T07:00:00Z"), span: 10080 * 60000, checked: 0, account: "" }])
assert.deepEqual(usage([claude([{ label: "Session", remainingPercent: "7" }, null])]), [])
assert.deepEqual(usage([other]), [])
const kept = list => JSON.parse(JSON.stringify(M.keptUsage(list, at)))
assert.deepEqual(kept([{ key: "session", used: 66, reset: at - 1, span: 5, email: "a@b" }, { key: "weekly", used: 9, reset: at + 5, span: 7 }]),
  [{ key: "session", used: 0, reset: 0, span: 5, checked: 0, account: "" }, { key: "weekly", used: 9, reset: at + 5, span: 7, checked: 0, account: "" }])
assert.deepEqual(kept([{ key: "<b>", used: 1, reset: 1, span: 1 }, { key: "weekly", used: "9", reset: 1, span: 1 }]), [])
assert.deepEqual(kept({}), [])
assert.equal(M.paceOf({ reset: at + 60000, span: 240000 }, at), 75)
assert.equal(M.paceOf({ reset: at + 480000, span: 240000 }, at), 0)
assert.equal(M.paceOf({ reset: 0, span: 240000 }, at), -1)
assert.equal(M.paceOf({ reset: at + 1, span: 0 }, at), -1)
assert.equal(M.usageOf("no", at), null)
assert.equal(M.usageOf("{}", at), null)
assert.equal(M.until(130 * 60000), "2h 10m")
assert.equal(M.until(76 * 3600000), "3d 4h")
assert.equal(M.until(-5), "")
// The one that needs you: a question before a failure, and no limit that ends by itself.
const tone = t => t.auto ? "waiting" : t.state
assert.equal(M.urgent([{ state: "working" }, { state: "failed" }, { state: "input", n: 1 }], tone).n, 1)
assert.equal(M.urgent([{ state: "limited", auto: true }, { state: "working" }], tone), null)
// Asking Claude: only for old numbers, a minute apart, and slower after failing.
assert.equal(usage([{ ...claude([{ label: "Session", remainingPercent: 3 }]), id: "7262cf01:claudeAgent_main" }])[0].account, "claudeAgent_main")
for (const bad of ["-I", "a b", "a;b", "", "a".repeat(101), 7, undefined]) assert.equal(M.accountOf(bad), "")
assert.equal(M.usageAged([], at), false)
assert.equal(M.usageAged([{ checked: at - 59999 }], at), false)
assert.equal(M.usageAged([{ checked: at - 60000 }], at), true)
assert.equal(M.usageAged([{ checked: 0 }], at), true)
for (const [failed, minutes] of [[0, 1], [1, 5], [2, 15], [3, 60], [9, 60]]) {
  assert.equal(M.mayCheck({ at: at - minutes * 60000 + 1, failed }, at), false)
  assert.equal(M.mayCheck({ at: at - minutes * 60000, failed }, at), true)
}
assert.equal(M.mayCheck({ at: 0, failed: 0 }, at), true)
assert.equal(M.mayCheck(M.keptTry({ at: at + 1e9, failed: 0 }, at), at), false)
const tries = t => JSON.parse(JSON.stringify(M.keptTry(t, at)))
assert.deepEqual(tries({ at: at - 5, failed: 2 }), { at: at - 5, failed: 2 })
for (const bad of [null, 3, {}, { at: "1", failed: 0 }, { at: -1, failed: 0 }]) assert.deepEqual(tries(bad), { at: 0, failed: 0 })
console.log("usage and urgency ok")

const asked = M.askLines([["Title", "Should the ring stay hollow while an agent works, or be filled all the time?"], ["b", "x".repeat(200)], ["c", ""], ["d", "e"]])
assert.ok(asked.startsWith("Title\nShould the ring") && asked.endsWith("+1"))
assert.ok(asked.split("\n").every(l => l.length <= 56))
assert.ok(asked.replace(/\n/g, " ").includes("or be filled all the time?"))
