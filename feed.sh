#!/bin/sh
# Streams this machine's live T3 Code threads, one JSON line per change:
#   {"env":"<environmentId>","threads":[{
#     "id","title","project",
#     "state",      starting | working | input (a question) | perm (an approval) |
#                   waiting (T3's "Waiting": its turn ended but it still watches a
#                   pull request or has background work, or it waits on another
#                   thread) | done | failed | limited (stopped at a usage limit)
#     "failure",    {class, message, retryable, resetAt} for failed and limited
#     "recovery",   T3's own {autoResume, snooze} for this limit, when armed
#     "askKind",    the pending request's kind, for input and perm
#     "question",   what an input thread asks
#     "permDetail", the command or file a perm thread asks about
#     "step",       [type, detail] of a working thread's latest item, or of what
#                   a waiting one waits on
#     "steps",      a working thread's last 36 steps this turn, oldest first, as
#                   [type, startedMs, endedMs (0 while it runs), text (what it is
#                   doing in plain words, see $says below, or "")]. Times are
#                   when things happened, never "so far": a line is only printed
#                   when something changed.
#     "pr",         {n, state, checks, review} of its newest pull request
#     "issue",      its first linked issue, as T3 shows it ("#40471")
#     "projectColor" the project's T3 icon color name ("gray", "blue", ...)
#     "since",      when the run (or the pending request) started
#     "ended"}]}    when the run ended. Done threads stay listed for 2 minutes;
#                   failed ones for 12 hours, limited ones until 12 hours past
#                   their reset (so a resume planned for the reset still fires),
#                   until settled or resumed, and not while T3 snoozes them.
#                   Settling a Done thread removes it at once.
# Run it locally with `sh feed.sh`, or on another machine with
# `ssh <host> sh -s < feed.sh`. Pass `once` to print the current state and exit,
# or `keep` to keep one sqlite3 open for the checks while T3 is busy.
# It only reads T3's database, opened read-only.
data="${T3CODE_HOME:-$HOME/.t3}/userdata"
db="$data/statev2.sqlite"
env=$(cat "$data/environment-id" 2>/dev/null)
case "$env" in *[!0-9a-fA-F-]*|"") echo "feed.sh: no T3 Code data in $data" >&2; exit 1 ;; esac
# Plain bytes: no time spent on telling letters apart.
LC_ALL=C
export LC_ALL
command -v sqlite3 >/dev/null || { echo "feed.sh: sqlite3 is not installed" >&2; exit 1; }

# What a step says in plain words, or NULL: a command's own description, a
# subagent's title, the file being edited, the search, or a thought that opens
# with "I'm <doing something>". Never the raw command. A step that has only just
# started often has no text yet, so the newest step that has some is used.
says="CASE i.type
  WHEN 'command_execution' THEN substr(json_extract(i.payload_json, '\$.description'), 1, 200)
  WHEN 'subagent' THEN substr(json_extract(i.payload_json, '\$.title'), 1, 200)
  WHEN 'file_change' THEN substr(json_extract(i.payload_json, '\$.fileName'), -120)
  WHEN 'web_search' THEN substr(json_extract(i.payload_json, '\$.patterns[0]'), 1, 200)
  WHEN 'reasoning' THEN CASE WHEN json_extract(i.payload_json, '\$.streaming') IS NOT 1
    AND substr(json_extract(i.payload_json, '\$.text'), 1, 4) IN ('I''m ', 'I’m ')
    AND substr(json_extract(i.payload_json, '\$.text'), 5, instr(substr(json_extract(i.payload_json, '\$.text'), 5), ' ') - 1) LIKE '%ing'
    THEN substr(json_extract(i.payload_json, '\$.text'), 1, 240) END
END"

# What the answer depends on, cheap to read, in two lines. The first is what $gist
# below comes from: the runs, background items of turns that ended, what
# providers run in the background, pull requests, whose status T3 updates without
# touching the thread's time, and the threads: how many, and the last change to
# one that is not at work. The second is the rest: the newest change to a run's
# steps and whether it writes, active items, open requests, the threads' last
# change, and snoozes about to end. Where T3 has an index of the few that matter,
# it is asked for the way that index has it. Text that is still streaming in is
# left out, since nothing is shown of it. While both are the same as last time,
# nothing more is asked.
runs="status IN ('queued', 'preparing', 'starting', 'running', 'waiting')"
active="FROM orchestration_v2_projection_turn_items WHERE status IN ('pending', 'running', 'waiting') AND type IN ('dynamic_tool', 'subagent')"
sig="(SELECT coalesce(group_concat(run_id || status), '') FROM orchestration_v2_projection_runs WHERE $runs)
  || '/' || (SELECT count(*) || coalesce(max(updated_at), '') $active
    AND coalesce(run_id, '') NOT IN (SELECT run_id FROM orchestration_v2_projection_runs WHERE $runs))
  || '/' || (SELECT coalesce(group_concat(provider_thread_id || updated_at), '') FROM orchestration_v2_projection_provider_threads
    WHERE CASE WHEN json_valid(payload_json) THEN json_array_length(payload_json, '\$.pendingBackgroundTasks') > 0 ELSE 0 END)
  || '/' || (SELECT coalesce(group_concat(json_extract(payload_json, '\$.pullRequests')), '') FROM orchestration_v2_projection_threads
    WHERE deleted_at IS NULL AND archived_at IS NULL AND json_extract(payload_json, '\$.settledAt') IS NULL
      AND (CASE WHEN json_valid(payload_json) THEN json_type(payload_json, '\$.pullRequests[0]') END) IS NOT NULL)
  || '/' || (SELECT count(*) || coalesce(max(CASE WHEN thread_id NOT IN (SELECT thread_id FROM orchestration_v2_projection_runs WHERE $runs) THEN updated_at END), '')
    FROM orchestration_v2_projection_threads WHERE deleted_at IS NULL AND archived_at IS NULL)
  || char(10)
  || (SELECT coalesce(group_concat(coalesce((
      SELECT max(CASE WHEN i.type = 'reasoning' AND i.status = 'running' THEN '' ELSE i.updated_at END) || max(i.ordinal)
      FROM orchestration_v2_projection_turn_items i
      WHERE i.run_id = r.run_id AND i.type NOT IN ('assistant_message', 'user_message', 'checkpoint')
        AND i.ordinal > (SELECT max(m.ordinal) FROM orchestration_v2_projection_turn_items m WHERE m.run_id = r.run_id) - 90), '')
      || coalesce((SELECT i.type = 'assistant_message' FROM orchestration_v2_projection_turn_items i WHERE i.run_id = r.run_id ORDER BY i.ordinal DESC LIMIT 1), '')), '')
    FROM orchestration_v2_projection_runs r WHERE r.$runs)
  || '/' || (SELECT count(*) || coalesce(max(updated_at), '') $active)
  || '/' || (SELECT coalesce(group_concat(runtime_request_id), '') FROM orchestration_v2_projection_runtime_requests WHERE status = 'pending')
  || '/' || (SELECT coalesce(max(updated_at), '') FROM orchestration_v2_projection_threads WHERE deleted_at IS NULL AND archived_at IS NULL)
  || '~' || (SELECT count(*) FROM orchestration_v2_projection_threads WHERE deleted_at IS NULL AND archived_at IS NULL
    AND CASE WHEN json_valid(payload_json) THEN json_extract(payload_json, '\$.snoozedUntil') END
      BETWEEN strftime('%Y-%m-%dT%H:%M:%fZ', 'now') AND strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '+70 seconds')
    AND json_extract(payload_json, '\$.settledAt') IS NULL)"

# Which threads there is something to tell about, and why: at work, waiting, or
# ended. It is most of the work and seldom changes, so it is kept as a table of
# sqlite3's own (T3's database is never written) while agents just take steps.
gist="
DROP TABLE IF EXISTS temp.act;
CREATE TEMP TABLE act AS
WITH live AS (
  SELECT thread_id, min(coalesce(json_extract(payload_json, '\$.startedAt'), requested_at)) AS since,
         max(status IN ('running', 'waiting')) AS running
  FROM orchestration_v2_projection_runs
  WHERE status IN ('queued', 'preparing', 'starting', 'running', 'waiting')
  GROUP BY thread_id
), pend AS (
  -- T3's pending background work (derivePendingBackgroundWork), only what
  -- holds the thread's completion (backgroundWorkHoldsCompletion, which the
  -- sidebar's "Waiting" uses): subagents and background tool calls always; a
  -- command or monitor only when the agent marked it awaited (a dev server
  -- left running is not a wait); a pull request watch while its checks run or
  -- it waits for the merge. prio picks the one a row shows.
  SELECT i.thread_id, 1 AS prio, json_array(i.type, coalesce(CASE i.type
      WHEN 'dynamic_tool' THEN json_extract(i.payload_json, '\$.toolName')
      WHEN 'subagent' THEN substr(json_extract(i.payload_json, '\$.title'), 1, 120)
    END, '')) AS step
  FROM orchestration_v2_projection_turn_items i
  WHERE i.type IN ('dynamic_tool', 'subagent') AND i.status IN ('pending', 'running', 'waiting')
    AND NOT (i.type = 'dynamic_tool' AND json_extract(i.payload_json, '\$.input.persistent') IS 1)
    AND coalesce((SELECT r.status FROM orchestration_v2_projection_runs r WHERE r.run_id = i.run_id), '') <> 'rolled_back'
  UNION ALL
  SELECT pt.thread_id, 2, json_array('background', replace(substr(coalesce(json_extract(b.value, '\$.description'), ''), 1, 160), char(10), ' '))
  FROM orchestration_v2_projection_provider_threads pt
  JOIN orchestration_v2_projection_threads t ON t.thread_id = pt.thread_id
  JOIN json_each(pt.payload_json, '\$.pendingBackgroundTasks') b
  -- Nearly all have none: T3 has an index of those that do.
  WHERE CASE WHEN json_valid(pt.payload_json) THEN json_array_length(pt.payload_json, '\$.pendingBackgroundTasks') > 0 ELSE 0 END
    AND coalesce(json_extract(t.payload_json, '\$.activeProviderThreadId'), pt.provider_thread_id) = pt.provider_thread_id
    AND (json_extract(b.value, '\$.awaited') IS 1 OR json_extract(b.value, '\$.kind') IN ('subagent', 'background_task'))
  UNION ALL
  SELECT t.thread_id, 0, json_array('watch_pr', CAST(json_extract(w.value, '\$.number') AS TEXT))
  FROM orchestration_v2_projection_threads t
  JOIN json_each(t.payload_json, '\$.pullRequests') w
  WHERE json_extract(w.value, '\$.watch') IS NOT NULL AND coalesce(json_extract(w.value, '\$.source'), '') <> 'stack-dismissed'
    AND (json_type(w.value, '\$.watch.checksPending') IS NOT 'false' OR json_extract(w.value, '\$.watch.until') IS 'merged'
      OR json_extract(w.value, '\$.snapshot.state') IS 'merged')
    AND t.deleted_at IS NULL AND t.archived_at IS NULL AND instr(t.payload_json, '\"watch\"') > 0
), held AS (
  -- One line per thread, with the step of its lowest prio. Grouped, so SQLite
  -- works it out once for all that ask.
  SELECT thread_id, min(prio) AS prio, step FROM pend GROUP BY thread_id
), recent AS (
  -- The latest run of each thread whose end could still matter. T3 moves a
  -- thread's own time with everything in it, so only threads that changed
  -- lately are looked at, not every run there ever was: 3 minutes for a finish
  -- or a wait that ended (shown for 2), 13 hours for a failure (12), and any
  -- error that names a reset. The LIMIT, which leaves nothing out, keeps SQLite
  -- from doing this again for each that asks. \"later\" is 5 s past its end.
  SELECT r.run_id, r.thread_id, r.status, coalesce(json_extract(r.payload_json, '\$.startedAt'), r.requested_at) AS since, r.completed_at,
         strftime('%Y-%m-%dT%H:%M:%fZ', r.completed_at, '+5 seconds') AS later
  FROM orchestration_v2_projection_runs r
  WHERE r.run_id IN (
      SELECT c.run_id FROM orchestration_v2_projection_threads t JOIN orchestration_v2_projection_runs c ON c.thread_id = t.thread_id AND c.status = 'completed'
      WHERE t.deleted_at IS NULL AND t.archived_at IS NULL AND t.updated_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-3 minutes')
      UNION ALL
      SELECT c.run_id FROM orchestration_v2_projection_threads t JOIN orchestration_v2_projection_runs c ON c.thread_id = t.thread_id AND c.status = 'failed'
      WHERE t.deleted_at IS NULL AND t.archived_at IS NULL AND t.updated_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-13 hours')
      UNION ALL
      SELECT i.run_id FROM orchestration_v2_projection_turn_items i
      WHERE i.type = 'error' AND i.status = 'failed' AND json_extract(i.payload_json, '\$.failure.resetAt') > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-12 hours'))
    AND (r.status = 'failed' OR (r.status = 'completed' AND r.completed_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-24 hours')))
    AND r.ordinal = (SELECT max(o.ordinal) FROM orchestration_v2_projection_runs o
                     WHERE o.thread_id = r.thread_id AND o.status <> 'queued')
  LIMIT -1
), waits AS (
  -- A turn that ended with pending work is waiting, not done (T3 says
  -- "Waiting" and holds the completion). A failed one still shows as failed.
  SELECT r.run_id, r.thread_id, r.completed_at AS since
  FROM orchestration_v2_projection_runs r
  WHERE r.thread_id IN (SELECT thread_id FROM held) AND r.thread_id NOT IN (SELECT thread_id FROM live)
    AND r.status IN ('completed', 'cancelled', 'interrupted')
    AND r.ordinal = (SELECT max(o.ordinal) FROM orchestration_v2_projection_runs o
                     WHERE o.thread_id = r.thread_id AND o.status <> 'queued')
  UNION ALL
  -- A thread that never ran can still wait on a pull request watch.
  SELECT NULL, t.thread_id, json_extract(t.payload_json, '\$.updatedAt')
  FROM orchestration_v2_projection_threads t
  WHERE t.thread_id IN (SELECT thread_id FROM held WHERE prio = 0)
    AND NOT EXISTS (SELECT 1 FROM orchestration_v2_projection_runs o WHERE o.thread_id = t.thread_id AND o.status <> 'queued')
    -- Its queued first run already shows it as starting.
    AND t.thread_id NOT IN (SELECT thread_id FROM live)
), waitend AS (
  -- How each recent wait ended: the background items that finished after the
  -- turn did (5 s later, so the turn's own last writes don't count), only
  -- those that could have held it (as in pend: no persistent tools, no
  -- rolled-back runs). "at" is when the last one ended, "ok" when the last
  -- one completed or failed. An eligible item still running keeps the thread
  -- in pend, so "at" is the moment the wait ended and stays put.
  -- shortcut: only turns that ended in the last 24 h are checked, which keeps
  -- each poll cheap; a longer wait ends without a Done. So does a wait that
  -- is released without a new turn (an awaited provider task or a PR watch
  -- that ends without waking the agent); T3 usually wakes it, and that turn
  -- brings the Done.
  SELECT r.thread_id, max(i.updated_at) AS at,
         max(CASE WHEN i.status IN ('completed', 'failed') THEN i.updated_at END) AS ok
  FROM recent r
  JOIN orchestration_v2_projection_turn_items i ON i.thread_id = r.thread_id
    AND i.type IN ('dynamic_tool', 'subagent') AND i.status IN ('completed', 'failed', 'cancelled', 'interrupted')
    AND i.updated_at > r.later
    AND NOT (i.type = 'dynamic_tool' AND json_extract(i.payload_json, '\$.input.persistent') IS 1)
    AND coalesce((SELECT x.status FROM orchestration_v2_projection_runs x WHERE x.run_id = i.run_id), '') <> 'rolled_back'
  WHERE r.status = 'completed'
  GROUP BY r.thread_id
), waitdone AS (
  -- A wait that ended with its work done: Done for 2 minutes from then, like
  -- any finish (an archived thread never gets here). One wait, one time.
  SELECT thread_id, at FROM waitend
  WHERE at = ok AND at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-120 seconds')
), waitcancel AS (
  -- A wait whose work was cancelled or interrupted last (a T3 restart, Stop)
  -- ended nothing: no Done, not even from the turn's own recent finish.
  SELECT thread_id FROM waitend WHERE ok IS NULL OR at > ok
), ended AS (
  -- Only a thread's latest run counts: a failure an earlier run had is history.
  SELECT r.run_id, r.thread_id, r.status, r.since,
         coalesce((SELECT w.at FROM waitdone w WHERE w.thread_id = r.thread_id AND r.status = 'completed'), r.completed_at) AS ended
  FROM recent r
  WHERE ((r.status = 'completed' AND (r.completed_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-120 seconds')
        OR r.thread_id IN (SELECT thread_id FROM waitdone)))
      OR (r.status = 'failed' AND (r.completed_at > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-12 hours')
        -- A usage limit stays until 12 hours past its reset, so a resume planned for then fires.
        OR EXISTS (SELECT 1 FROM orchestration_v2_projection_turn_items i
          WHERE i.thread_id = r.thread_id AND i.run_id = r.run_id AND i.type = 'error' AND i.status = 'failed'
            AND json_extract(i.payload_json, '\$.failure.resetAt') > strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-12 hours')))))
    AND r.thread_id NOT IN (SELECT thread_id FROM live) AND r.thread_id NOT IN (SELECT thread_id FROM waits)
    AND NOT (r.status = 'completed' AND r.thread_id IN (SELECT thread_id FROM waitcancel))
)
SELECT thread_id, since, NULL AS ended, NULL AS outcome, running, NULL AS run_id, NULL AS step FROM live
UNION ALL
SELECT w.thread_id, w.since, NULL, 'waiting', 1, w.run_id, (SELECT h.step FROM held h WHERE h.thread_id = w.thread_id) FROM waits w
UNION ALL
SELECT thread_id, since, ended, status, 1, run_id, NULL FROM ended;"

# Those threads as they are now.
sql="
WITH cur AS (
  -- The run a live thread is on now (a queued one only if nothing runs), so an
  -- earlier turn's steps never describe this one. The bare column comes from
  -- the row holding the max().
  SELECT thread_id, run_id, max((status = 'running') * 1000000 + ordinal) AS pick
  FROM orchestration_v2_projection_runs
  WHERE status IN ('queued', 'preparing', 'starting', 'running', 'waiting')
  GROUP BY thread_id
), blocked AS (
  -- T3's deriveBlockedOnThreadWait: a running turn whose only running work
  -- waits on another thread (t3_thread_wait, or delegate_task in wait mode).
  SELECT i.thread_id
  FROM orchestration_v2_projection_turn_items i
  JOIN orchestration_v2_projection_runs r ON r.run_id = i.run_id AND r.status = 'running'
  -- Written so SQLite can use T3's partial index on active items.
  WHERE i.status IN ('pending', 'running', 'waiting') AND i.status <> 'pending'
    AND i.type IN ('command_execution', 'dynamic_tool', 'subagent', 'file_change', 'file_search', 'web_search', 'compaction')
    AND NOT (i.type = 'subagent' AND json_extract(i.payload_json, '\$.origin') = 'app_owned')
  GROUP BY i.thread_id
  -- T3's own tool, under T3's server names as written (shortcut: T3 also
  -- accepts other casings of the server name and looser ACP prefixes; only
  -- mcp__t3-code__ appears in practice, upgrade if T3 starts writing others).
  -- Every other item counts as 0, never NULL, so it always breaks the wait.
  HAVING min(coalesce(i.type = 'dynamic_tool' AND (json_extract(i.payload_json, '\$.toolName') IN ('t3_thread_wait', 'mcp__t3-code__t3_thread_wait', 'mcp__t3_code__t3_thread_wait', 'mcp__t3code__t3_thread_wait', 'mcp__t3-code-direct__t3_thread_wait', 'mcp__t3_code_direct__t3_thread_wait', 't3-code.t3_thread_wait', 't3-code:t3_thread_wait', 't3-code/t3_thread_wait', 't3_code.t3_thread_wait', 't3_code:t3_thread_wait', 't3_code/t3_thread_wait', 't3code.t3_thread_wait', 't3code:t3_thread_wait', 't3code/t3_thread_wait', 't3-code-direct.t3_thread_wait', 't3-code-direct:t3_thread_wait', 't3-code-direct/t3_thread_wait', 't3_code_direct.t3_thread_wait', 't3_code_direct:t3_thread_wait', 't3_code_direct/t3_thread_wait', 't3-code · t3_thread_wait', 't3_code · t3_thread_wait', 't3code · t3_thread_wait', 't3-code-direct · t3_thread_wait', 't3_code_direct · t3_thread_wait')
    OR (json_extract(i.payload_json, '\$.toolName') IN ('delegate_task', 'mcp__t3-code__delegate_task', 'mcp__t3_code__delegate_task', 'mcp__t3code__delegate_task', 'mcp__t3-code-direct__delegate_task', 'mcp__t3_code_direct__delegate_task', 't3-code.delegate_task', 't3-code:delegate_task', 't3-code/delegate_task', 't3_code.delegate_task', 't3_code:delegate_task', 't3_code/delegate_task', 't3code.delegate_task', 't3code:delegate_task', 't3code/delegate_task', 't3-code-direct.delegate_task', 't3-code-direct:delegate_task', 't3-code-direct/delegate_task', 't3_code_direct.delegate_task', 't3_code_direct:delegate_task', 't3_code_direct/delegate_task', 't3-code · delegate_task', 't3_code · delegate_task', 't3code · delegate_task', 't3-code-direct · delegate_task', 't3_code_direct · delegate_task') AND json_extract(i.payload_json, '\$.input.mode') = 'wait')), 0)) = 1
), now AS (
  SELECT thread_id, since, ended, coalesce(outcome, CASE WHEN thread_id IN (SELECT thread_id FROM blocked) THEN 'blocked' END) AS outcome,
    running, run_id, step FROM temp.act
), ask AS (
  -- SQLite takes the bare columns from the row holding min(created_at).
  SELECT thread_id, runtime_request_id, node_id, kind, min(created_at) AS since
  FROM orchestration_v2_projection_runtime_requests
  WHERE status = 'pending' AND kind <> 'dynamic_tool_call'
  GROUP BY thread_id
), rows AS (
  SELECT t.thread_id AS id, t.title, coalesce(p.title, '') AS project,
    coalesce(json_extract(p.project_icon_json, '\$.color'), '') AS projectColor,
    coalesce(json_extract(t.payload_json, '\$.issues[0].displayKey'), '') AS issue,
    (SELECT json_extract(i.payload_json, '\$.failure')
      FROM orchestration_v2_projection_turn_items i
      WHERE x.outcome = 'failed' AND i.thread_id = t.thread_id AND i.run_id = x.run_id
        AND i.type = 'error' AND i.status = 'failed'
      ORDER BY i.ordinal DESC LIMIT 1) AS failure,
    CASE WHEN json_extract(t.payload_json, '\$.limitRecovery.runId') = x.run_id
      THEN json_object('autoResume', json(CASE WHEN json_extract(t.payload_json, '\$.limitRecovery.autoResume') THEN 'true' ELSE 'false' END),
                       'snooze', json(CASE WHEN json_extract(t.payload_json, '\$.limitRecovery.snooze') THEN 'true' ELSE 'false' END))
    END AS recovery,
    CASE
      WHEN x.outcome = 'completed' THEN 'done'
      WHEN x.outcome = 'failed' THEN 'failed'
      WHEN a.kind IN ('command', 'file-read', 'file-change', 'permission') THEN 'perm'
      WHEN a.thread_id IS NOT NULL THEN 'input'
      WHEN x.outcome IN ('waiting', 'blocked') THEN 'waiting'
      WHEN x.running = 0 THEN 'starting'
      ELSE 'working'
    END AS state,
    coalesce(a.kind, '') AS askKind,
    -- The approval's own item (the request node's parent), not just the latest one.
    CASE WHEN a.kind IN ('command', 'file-read', 'file-change', 'permission') THEN coalesce((
      SELECT replace(replace(substr(coalesce(json_extract(i.payload_json, '\$.input'), json_extract(i.payload_json, '\$.fileName'), ''), 1, 160), char(10), ' '), char(13), ' ')
      FROM orchestration_v2_projection_turn_items i
      WHERE i.thread_id = t.thread_id
        AND i.node_id = (SELECT json_extract(n.payload_json, '\$.parentNodeId') FROM orchestration_v2_projection_nodes n WHERE n.node_id = a.node_id)
      LIMIT 1), '') ELSE '' END AS permDetail,
    coalesce(a.since, x.since) AS since,
    coalesce(x.ended, '') AS ended,
    CASE WHEN a.kind = 'user_input' THEN coalesce((
      SELECT json_extract(i.payload_json, '\$.questions[0].question')
      FROM orchestration_v2_projection_turn_items i
      WHERE i.thread_id = t.thread_id AND i.type = 'user_input_request'
        AND json_extract(i.payload_json, '\$.requestId') = a.runtime_request_id
    ), '') ELSE '' END AS question,
    CASE WHEN x.outcome = 'waiting' THEN x.step
      WHEN x.outcome = 'blocked' THEN json_array('wait_thread', '')
      WHEN x.ended IS NULL THEN (
      SELECT json_array(i.type, coalesce(CASE i.type
        WHEN 'command_execution' THEN replace(replace(substr(json_extract(i.payload_json, '\$.input'), 1, 160), char(10), ' '), char(13), ' ')
        WHEN 'file_change' THEN substr(json_extract(i.payload_json, '\$.fileName'), -120)
        WHEN 'dynamic_tool' THEN json_extract(i.payload_json, '\$.toolName')
        WHEN 'subagent' THEN substr(json_extract(i.payload_json, '\$.title'), 1, 120)
      END, ''))
      FROM orchestration_v2_projection_turn_items i
      WHERE i.thread_id = t.thread_id
      ORDER BY i.ordinal DESC LIMIT 1
    ) END AS step,
    CASE WHEN x.ended IS NULL THEN (
      SELECT json_group_array(json(s.step)) FROM (
        SELECT json_array(
            CASE WHEN i.type = 'dynamic_tool' AND json_extract(i.payload_json, '\$.title') LIKE 'Read %' THEN 'tool_title' ELSE i.type END,
            CAST(round((julianday(json_extract(i.payload_json, '\$.startedAt')) - 2440587.5) * 86400000) AS INTEGER),
            coalesce(CAST(round((julianday(json_extract(i.payload_json, '\$.completedAt')) - 2440587.5) * 86400000) AS INTEGER), 0),
            coalesce(replace(substr(CASE WHEN i.type = 'dynamic_tool' THEN CASE WHEN json_extract(i.payload_json, '\$.title') LIKE 'Read %'
              THEN json_extract(i.payload_json, '\$.title') END ELSE $says END, 1, 160), char(10), ' '), '')) AS step
        FROM (SELECT i.* FROM cur c JOIN orchestration_v2_projection_turn_items i ON i.run_id = c.run_id
          WHERE c.thread_id = t.thread_id
            AND i.type IN ('reasoning', 'command_execution', 'dynamic_tool', 'file_change', 'file_search', 'web_search', 'subagent', 'compaction')
            AND i.ordinal > (SELECT max(m.ordinal) FROM orchestration_v2_projection_turn_items m WHERE m.run_id = c.run_id) - 90
          ORDER BY i.ordinal DESC LIMIT 36) i
        ORDER BY i.ordinal) s
    ) END AS steps,
    (SELECT json_object('n', json_extract(value, '\$.number'),
        'state', json_extract(value, '\$.snapshot.state'),
        'checks', json_extract(value, '\$.snapshot.checksState'),
        'review', json_extract(value, '\$.snapshot.reviewDecision'))
      FROM json_each(t.payload_json, '\$.pullRequests')
      ORDER BY json_extract(value, '\$.linkedAt') DESC LIMIT 1) AS pr
  FROM orchestration_v2_projection_threads t
  JOIN now x ON x.thread_id = t.thread_id
  LEFT JOIN ask a ON a.thread_id = t.thread_id AND x.ended IS NULL
  LEFT JOIN projection_projects p ON p.project_id = t.project_id
  WHERE t.deleted_at IS NULL AND t.archived_at IS NULL
    AND coalesce(json_extract(t.payload_json, '\$.lineage.relationshipToParent'), '') <> 'subagent'
    -- A failed thread leaves once settled, and hides while T3 has it snoozed.
    AND (x.outcome IS NOT 'failed' OR (json_extract(t.payload_json, '\$.settledAt') IS NULL
      AND coalesce(json_extract(t.payload_json, '\$.snoozedUntil'), '') < strftime('%Y-%m-%dT%H:%M:%fZ', 'now')))
    -- A Done thread leaves early once settled after it finished.
    AND (x.outcome IS NOT 'completed' OR coalesce(json_extract(t.payload_json, '\$.settledAt'), '') < x.ended)
  -- Most urgent first, so the cap never drops a question for a finished thread.
  ORDER BY CASE WHEN state IN ('input', 'perm') THEN 0 WHEN state = 'failed' THEN 1
                WHEN state IN ('working', 'starting') THEN 2 WHEN state = 'waiting' THEN 3 ELSE 4 END, since DESC
  LIMIT 50
)
SELECT json_group_array(json_object('id', id, 'title', substr(title, 1, 120),
  'project', substr(project, 1, 60), 'projectColor', substr(projectColor, 1, 16), 'issue', substr(issue, 1, 24),
  'state', CASE WHEN state = 'failed' AND json_extract(failure, '\$.class') = 'usage_limit' THEN 'limited' ELSE state END,
  'askKind', askKind, 'permDetail', permDetail,
  'failure', CASE WHEN failure IS NULL THEN NULL ELSE json_object('class', json_extract(failure, '\$.class'),
    'message', substr(json_extract(failure, '\$.message'), 1, 200), 'resetAt', json_extract(failure, '\$.resetAt')) END,
  'recovery', json(recovery),
  'question', substr(question, 1, 300), 'step', json(step), 'steps', json(steps), 'pr', json(pr),
  'since', since, 'ended', ended)) FROM rows"

# The database only needs a look when its files changed since the last one, and
# every minute for what time alone changes, or every 15 s while a Done is out,
# which leaves after two, or a snooze is about to end (the count after the "~").
# "seen" is touched right before each look; test and : are built in, so a quiet
# round starts nothing but its pause.
# A killed feed cannot tidy up, so the next one does; a live one's is touched
# every minute.
find "${TMPDIR:-/tmp}/" -maxdepth 1 -name 't3-live.*' -user "$(id -u)" -mmin +5 -exec rm -f {} + 2>/dev/null
umask 077
seen=$(mktemp "${TMPDIR:-/tmp}/t3-live.XXXXXX") || exit 1
trap 'rm -f "$seen" "$seen.i" "$seen.o" "$seen.r"' EXIT
trap 'exit 0' HUP INT TERM PIPE
ask() { sqlite3 -readonly -noheader -cmd ".timeout 2000" "file:$db?mode=ro" "$1" </dev/null 2>/dev/null; }

# Starting sqlite3 costs seven times what the check itself does, so with `keep`
# one stays open, reading on 3 and answering on 4. It ends by itself when this
# script does, however that ends: nothing else holds the pipe it reads.
kept=
drop() { [ -z "$kept" ] || exec 3>&- 4<&-; kept=; }
keep() {
  mkfifo "$seen.i" "$seen.o" || return 1
  sqlite3 -readonly -noheader -cmd ".timeout 2000" "file:$db?mode=ro" < "$seen.i" > "$seen.o" 2>/dev/null &
  exec 3> "$seen.i" 4< "$seen.o"
  kept=1
  lastwas=
  rm -f "$seen.i" "$seen.o"
}
# Each answer ends with a "." line, so a query that fails is told from one that
# takes its time. A kept one that is gone must not take this script with it.
tell() {
  trap '' PIPE
  printf "$1" "$2" 2>/dev/null >&3
  trap 'exit 0' PIPE
}
nl='
'
# The fingerprint's two lines, into $was and $now. If the kept one is gone, a
# new one answers.
check() {
  if [ -n "$kept" ]; then
    tell 'SELECT %s;\n.print .\n' "$sig"
    was=
    read -r was <&4
    [ "$was" = . ] && return 1
    [ -n "$was" ] && read -r now <&4 && read -r end <&4 && [ "$end" = . ] && return
    drop
  fi
  now=$(ask "SELECT $sig;") && [ -n "$now" ] || return
  was=${now%%"$nl"*}
  now=${now#*"$nl"}
}
# The full answer, into $rows. It goes through a file, since a shell reads a
# pipe one letter at a time.
look() {
  rows=
  if [ -n "$kept" ]; then
    [ "$was" = "$lastwas" ] || tell '%s\n' "$gist"
    tell ".output '$seen.r'\n%s;\n.output\n.print .\n" "$sql"
    if read -r end <&4 && [ "$end" = . ]; then
      read -r rows < "$seen.r"
      : > "$seen.r"
      [ -n "$rows" ]; return
    fi
    drop
  fi
  rows=$(ask "$gist $sql;") && [ -n "$rows" ]
}
# Three seconds. bash can wait on a pipe nobody writes to, which starts nothing.
idle=
if [ -n "$BASH_VERSION" ] && mkfifo "$seen.i"; then
  exec 5<> "$seen.i" && idle=1
  rm -f "$seen.i"
fi
pause() { if [ -n "$idle" ]; then read -r -t 3 _ <&5; else sleep 3 3>&- 4<&-; fi; }

last=
lastwas=
lastsig=
tick=0
fails=0
while :; do
  full=
  every=20
  case $last in *'"state":"done"'*) every=5 ;; esac
  case $lastsig in *~0|'') ;; *) every=5 ;; esac
  [ $((tick % every)) -eq 0 ] && full=1
  busy=
  { [ "$seen" -nt "$db-wal" ] && [ "$seen" -nt "$db" ]; } || busy=1
  # A new one each minute, in case the database was replaced; none while quiet.
  [ $((tick % 20)) -eq 0 ] && drop
  if [ -n "$full" ] || [ "$fails" -gt 0 ] || [ -n "$busy" ]; then
    : > "$seen"
    [ "$1" = keep ] && [ -n "$busy" ] && [ -z "$kept" ] && keep
    [ -n "$full" ] && lastwas= && lastsig=
    # A busy database waits up to 2 s. A query that keeps failing (T3 changed
    # its schema, the file is gone) ends the feed, so the bar shows this machine
    # as out of date instead of its last snapshot as if it were live.
    rows=
    # The fingerprint is asked for alone: just reading the full query's text
    # costs sqlite as much as answering this. It is taken first, so a change in
    # between is seen next time rather than missed.
    if check && { { [ "$was" = "$lastwas" ] && [ "$now" = "$lastsig" ]; } || look; }; then
      fails=0
      lastwas=$was
      lastsig=$now
    else
      fails=$((fails + 1))
      lastwas=
      [ "$fails" -ge 3 ] && { echo "feed.sh: cannot read $db" >&2; exit 2; }
      rows=
    fi
    if [ -n "$rows" ] && [ "$rows" != "$last" ]; then
      printf '{"env":"%s","threads":%s}\n' "$env" "$rows" || exit 0
      last=$rows
    fi
  fi
  [ "$1" = once ] && exit 0
  # A blank line every 30 s: once the reader (the bar, or ssh) is gone the
  # write fails and the loop ends instead of running on the remote host.
  tick=$((tick + 1))
  [ $((tick % 10)) -eq 0 ] && { printf '\n' || exit 0; }
  pause
done
