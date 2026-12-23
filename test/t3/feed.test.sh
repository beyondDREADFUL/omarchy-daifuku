#!/bin/sh
# sh tests/feed.test.sh: runs feed.sh against a small fixture database with
# only the columns it reads, and checks the states that come from SQL:
# waiting (held work, a blocking wait, a PR watch), Done after a wait, and the
# cases that must not say Done (cancelled work, persistent tools).
set -eu
here=$(cd "$(dirname "$0")/../.." && pwd)
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
mkdir -p "$home/userdata"
echo "aaaaaaaa-0000-4000-8000-000000000001" > "$home/userdata/environment-id"

sqlite3 "$home/userdata/statev2.sqlite" <<'SQL'
CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, title TEXT, project_id TEXT, payload_json TEXT, deleted_at TEXT, archived_at TEXT, updated_at TEXT);
CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, ordinal INT, status TEXT, requested_at TEXT, completed_at TEXT, payload_json TEXT);
CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, run_id TEXT, node_id TEXT, ordinal INT, type TEXT, status TEXT, updated_at TEXT, payload_json TEXT);
CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, runtime_request_id TEXT, node_id TEXT, kind TEXT, status TEXT, created_at TEXT);
CREATE TABLE orchestration_v2_projection_nodes (node_id TEXT, payload_json TEXT);
CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id TEXT, thread_id TEXT, payload_json TEXT, updated_at TEXT);
CREATE TABLE projection_projects (project_id TEXT, title TEXT, project_icon_json TEXT);

INSERT INTO orchestration_v2_projection_threads (thread_id, title, project_id, payload_json)
SELECT 'eeeeeeee-0000-4000-8000-00000000000' || k, k, 'p', CASE k
  WHEN '7' THEN '{"pullRequests":[{"number":7,"watch":{"checksPending":true},"source":"link"}]}'
  WHEN '8' THEN '{"pullRequests":[{"number":8,"watch":{"checksPending":false},"source":"link"}]}'
  WHEN '0' THEN json_object('settledAt', strftime('%Y-%m-%dT%H:%M:%fZ','now','-10 seconds'))
  ELSE '{}' END
FROM (SELECT '0' k UNION SELECT '1' UNION SELECT '2' UNION SELECT '3' UNION SELECT '4' UNION SELECT '5' UNION SELECT '6' UNION SELECT '7' UNION SELECT '8' UNION SELECT '9');

-- 1 waits on a running subagent; 2 its subagent finished 30 s ago (Done);
-- 3 its only wait was cancelled (no Done, not even the recent turn's);
-- 4 finished 30 s ago with no wait (Done); 5 a persistent tool ended (nothing);
-- 6 blocks on t3_thread_wait (waiting); 9 waits and runs other work (working);
-- 7 watches a PR with checks running (waiting); 8 its checks are done (nothing);
-- 0 finished 30 s ago and was settled since (nothing).
INSERT INTO orchestration_v2_projection_runs VALUES
  ('r0', 'eeeeeeee-0000-4000-8000-000000000000', 1, 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-90 seconds'), strftime('%Y-%m-%dT%H:%M:%fZ','now','-30 seconds'), '{}'),
  ('r1', 'eeeeeeee-0000-4000-8000-000000000001', 1, 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-90 seconds'), strftime('%Y-%m-%dT%H:%M:%fZ','now','-60 seconds'), '{}'),
  ('r2', 'eeeeeeee-0000-4000-8000-000000000002', 1, 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-400 seconds'), strftime('%Y-%m-%dT%H:%M:%fZ','now','-300 seconds'), '{}'),
  ('r3', 'eeeeeeee-0000-4000-8000-000000000003', 1, 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-90 seconds'), strftime('%Y-%m-%dT%H:%M:%fZ','now','-60 seconds'), '{}'),
  ('r4', 'eeeeeeee-0000-4000-8000-000000000004', 1, 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-90 seconds'), strftime('%Y-%m-%dT%H:%M:%fZ','now','-30 seconds'), '{}'),
  ('r5', 'eeeeeeee-0000-4000-8000-000000000005', 1, 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-400 seconds'), strftime('%Y-%m-%dT%H:%M:%fZ','now','-300 seconds'), '{}'),
  ('r6', 'eeeeeeee-0000-4000-8000-000000000006', 1, 'running', strftime('%Y-%m-%dT%H:%M:%fZ','now','-90 seconds'), NULL, '{}'),
  ('r9', 'eeeeeeee-0000-4000-8000-000000000009', 1, 'running', strftime('%Y-%m-%dT%H:%M:%fZ','now','-90 seconds'), NULL, '{}'),
  ('r7', 'eeeeeeee-0000-4000-8000-000000000007', 1, 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-400 seconds'), strftime('%Y-%m-%dT%H:%M:%fZ','now','-300 seconds'), '{}'),
  ('r8', 'eeeeeeee-0000-4000-8000-000000000008', 1, 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-400 seconds'), strftime('%Y-%m-%dT%H:%M:%fZ','now','-300 seconds'), '{}');
INSERT INTO orchestration_v2_projection_turn_items VALUES
  ('eeeeeeee-0000-4000-8000-000000000001', 'r1', 'n1', 1, 'subagent', 'running', strftime('%Y-%m-%dT%H:%M:%fZ','now','-50 seconds'), '{"title":"Review"}'),
  ('eeeeeeee-0000-4000-8000-000000000002', 'r2', 'n2', 1, 'subagent', 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-30 seconds'), '{"title":"Review"}'),
  ('eeeeeeee-0000-4000-8000-000000000003', 'r3', 'n3', 1, 'subagent', 'cancelled', strftime('%Y-%m-%dT%H:%M:%fZ','now','-10 seconds'), '{"title":"Review"}'),
  ('eeeeeeee-0000-4000-8000-000000000005', 'r5', 'n5', 1, 'dynamic_tool', 'completed', strftime('%Y-%m-%dT%H:%M:%fZ','now','-30 seconds'), '{"toolName":"monitor","input":{"persistent":true}}'),
  ('eeeeeeee-0000-4000-8000-000000000006', 'r6', 'n6', 1, 'dynamic_tool', 'running', strftime('%Y-%m-%dT%H:%M:%fZ','now','-50 seconds'), '{"toolName":"mcp__t3-code__t3_thread_wait","input":{}}'),
  ('eeeeeeee-0000-4000-8000-000000000009', 'r9', 'n9', 1, 'dynamic_tool', 'running', strftime('%Y-%m-%dT%H:%M:%fZ','now','-50 seconds'), '{"toolName":"mcp__t3-code__t3_thread_wait","input":{}}'),
  ('eeeeeeee-0000-4000-8000-000000000009', 'r9', 'n10', 2, 'dynamic_tool', 'running', strftime('%Y-%m-%dT%H:%M:%fZ','now','-40 seconds'), '{"toolName":"mcp__t3-code__delegate_task","input":{}}');
-- As T3 does: a thread's own time follows everything in it.
UPDATE orchestration_v2_projection_threads SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-10 seconds');
SQL

out=$(T3CODE_HOME="$home" sh "$here/feed.sh" once)
got=$(printf '%s' "$out" | jq -r '[.threads[] | "\(.id[-1:])=\(.state)"] | sort | join(" ")')
want="1=waiting 2=done 4=done 6=waiting 7=waiting 9=working"
[ "$got" = "$want" ] || { echo "feed test failed: got '$got', want '$want'" >&2; exit 1; }
# Done after a wait is timed by the wait's end, not the turn's.
ended=$(printf '%s' "$out" | jq -r '.threads[] | select(.id[-1:] == "2") | .ended')
[ "$ended" \> "$(sqlite3 :memory: "select strftime('%Y-%m-%dT%H:%M:%S', 'now', '-60 seconds')")" ] || { echo "feed test failed: done after a wait ended at $ended" >&2; exit 1; }

# What a working thread is doing: the newest step of this turn that has words.
# A: the newest step has no text yet, so the one before it speaks. B: only the
# turn before had words, so nothing. C: a thought that isn't "I'm ...ing", and a
# file read, which speaks only when nothing better does. D: a raw command never.
sqlite3 "$home/userdata/statev2.sqlite" <<'SQL'
DELETE FROM orchestration_v2_projection_runs; DELETE FROM orchestration_v2_projection_turn_items; DELETE FROM orchestration_v2_projection_threads;
INSERT INTO orchestration_v2_projection_threads (thread_id, title, project_id, payload_json)
  SELECT 'eeeeeeee-0000-4000-8000-00000000000' || k, k, 'p', '{}' FROM (SELECT 'a' k UNION SELECT 'b' UNION SELECT 'c' UNION SELECT 'd');
INSERT INTO orchestration_v2_projection_runs
  SELECT 'r' || k, 'eeeeeeee-0000-4000-8000-00000000000' || k, 2, 'running', '2026-01-01T00:00:00Z', NULL, '{}' FROM (SELECT 'a' k UNION SELECT 'b' UNION SELECT 'c' UNION SELECT 'd');
INSERT INTO orchestration_v2_projection_runs VALUES ('r0', 'eeeeeeee-0000-4000-8000-00000000000b', 1, 'completed', '2026-01-01T00:00:00Z', '2026-01-01T00:00:01Z', '{}'),
  ('rq', 'eeeeeeee-0000-4000-8000-00000000000a', 3, 'queued', '2026-01-01T00:00:00Z', NULL, '{}');
INSERT INTO orchestration_v2_projection_turn_items (thread_id, run_id, ordinal, type, status, payload_json) VALUES
  ('eeeeeeee-0000-4000-8000-00000000000a', 'ra', 1, 'reasoning', 'completed', '{"text":"I''m checking it"}'),
  ('eeeeeeee-0000-4000-8000-00000000000a', 'ra', 2, 'command_execution', 'completed', '{"input":"ls","description":"List files"}'),
  ('eeeeeeee-0000-4000-8000-00000000000a', 'ra', 3, 'command_execution', 'running', '{"input":""}'),
  ('eeeeeeee-0000-4000-8000-00000000000b', 'r0', 1, 'command_execution', 'completed', '{"input":"ls","description":"Old turn"}'),
  ('eeeeeeee-0000-4000-8000-00000000000b', 'rb', 2, 'assistant_message', 'completed', '{"text":"Will do."}'),
  ('eeeeeeee-0000-4000-8000-00000000000c', 'rc', 1, 'dynamic_tool', 'completed', '{"toolName":"Read","title":"Read /a/b.qml"}'),
  ('eeeeeeee-0000-4000-8000-00000000000c', 'rc', 2, 'reasoning', 'completed', '{"text":"The gate failed."}'),
  ('eeeeeeee-0000-4000-8000-00000000000d', 'rd', 1, 'command_execution', 'running', '{"input":"rm -rf x"}');
SQL
got=$(T3CODE_HOME="$home" sh "$here/feed.sh" once | jq -r '[.threads[] | "\(.id[-1:])=\([.steps[]?[3] | select(. != "")] | last // "-")"] | sort | join(" ")')
want="a=List files b=- c=Read /a/b.qml d=-"
[ "$got" = "$want" ] || { echo "feed test failed: doing got '$got', want '$want'" >&2; exit 1; }

# From here on like T3 has it: a WAL database that is held open, so a change
# lands in the -wal file and the main one stays as it was.
db="$home/userdata/statev2.sqlite"
mkdir "$home/tmp" "$home/late"
sqlite3 "$db" "UPDATE orchestration_v2_projection_threads SET payload_json = '{}'"
cp -r "$home/userdata" "$home/late/userdata"
sqlite3 "$db" "PRAGMA journal_mode = WAL" > /dev/null
(echo "SELECT count(*) FROM orchestration_v2_projection_threads;"; sleep 90) | sqlite3 "$db" > /dev/null & holder=$!
late=
trap 'kill $holder ${feed:-} $late 2>/dev/null || true; rm -rf "$home"' EXIT
fail() { echo "feed test failed: $1" >&2; exit 1; }
# Two things end by themselves, with nothing written to tell it so, each in a
# database of its own: a finish with 12 s left goes, and a failed thread whose
# snooze ends in 20 s comes back.
cp -r "$home/late" "$home/nap"
sqlite3 "$home/late/userdata/statev2.sqlite" "UPDATE orchestration_v2_projection_runs SET status = 'completed', completed_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-108 seconds') WHERE run_id = 'rd';
  UPDATE orchestration_v2_projection_threads SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-108 seconds')"
sqlite3 "$home/nap/userdata/statev2.sqlite" "UPDATE orchestration_v2_projection_runs SET status = 'failed', completed_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-600 seconds') WHERE run_id = 'rc';
  UPDATE orchestration_v2_projection_threads SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-600 seconds');
  UPDATE orchestration_v2_projection_threads SET payload_json = json_object('snoozedUntil', strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '+20 seconds')) WHERE thread_id LIKE '%c'"
began=$(date +%s)
for h in late nap; do
  { T3CODE_HOME="$home/$h" TMPDIR="$home/$h" sh "$here/feed.sh" & echo $! > "$home/$h/pid"; wait; } | while read -r line; do echo "$(($(date +%s) - began)) $line"; done > "$home/$h/out" &
done
sleep 0.5
late="$(cat "$home/late/pid") $(cat "$home/nap/pid")"

# It looks again when something it shows changed, and only then. Each part of
# the fingerprint is changed alone, well within the minute after which it would
# look anyway.
touch -d '10 minutes ago' "$home/tmp/t3-live.killed"
T3CODE_HOME="$home" TMPDIR="$home/tmp" sh "$here/feed.sh" keep > "$home/out" & feed=$!
reader() { ps -A -o pid= -o ppid= -o comm= | awk -v p="$1" '$2 == p && $3 ~ /sqlite3/ { print $1 }'; }
T=eeeeeeee-0000-4000-8000-00000000000
now() { grep env "$home/out" | tail -1; }
soon() { # soon <what> <jq test>: true within 8 s
  n=0
  until now | jq -e "$2" > /dev/null 2>&1; do n=$((n + 1)); [ $n -lt 40 ] || fail "missed $1"; sleep 0.2; done
}
sleep 4
# Its sqlite3 starts with the first change, and that look is always a full one.
sqlite3 "$db" "UPDATE orchestration_v2_projection_threads SET updated_at = 'a'"
sleep 4
[ -s "$db-wal" ] || [ -e "$db-wal" ] || fail "the test database is not in WAL mode"
sqlite3 "$db" "INSERT INTO orchestration_v2_projection_turn_items (thread_id, run_id, ordinal, type, status, updated_at, payload_json) VALUES ('${T}a', 'ra', 4, 'assistant_message', 'running', 'x', '{}')"
soon "that it writes" '.threads[] | select(.id[-1:] == "a") | .step[0] == "assistant_message"'
[ "$(grep -c env "$home/out")" = 2 ] || fail "printed $(grep -c env "$home/out") times by the time it writes, want 2"
sqlite3 "$db" "UPDATE orchestration_v2_projection_turn_items SET updated_at = 'xx', payload_json = '{\"text\":\"more\"}' WHERE run_id = 'ra' AND ordinal = 4"
sleep 4
[ "$(grep -c env "$home/out")" = 2 ] || fail "printed again for text that is still streaming"
main=$(stat -c %Y "$db" 2>/dev/null || stat -f %m "$db")
sqlite3 "$db" "INSERT INTO orchestration_v2_projection_turn_items (thread_id, run_id, ordinal, type, status, updated_at, payload_json) VALUES ('${T}a', 'ra', 5, 'command_execution', 'completed', 'y', '{\"description\":\"New step\"}')"
soon "a new step" '[.threads[].steps[]?[3]] | index("New step")'
sqlite3 "$db" "UPDATE orchestration_v2_projection_turn_items SET updated_at = 'z', payload_json = '{\"description\":\"Said later\"}' WHERE run_id = 'ra' AND ordinal = 5"
soon "a step that got its words later" '[.threads[].steps[]?[3]] | index("Said later")'
sqlite3 "$db" "INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('${T}a', 'q1', NULL, 'user_input', 'pending', '2026-01-01T00:00:00Z')"
soon "a question" '.threads[] | select(.id[-1:] == "a") | .state == "input"'
sqlite3 "$db" "UPDATE orchestration_v2_projection_threads SET title = 'Renamed', updated_at = 'x' WHERE thread_id = '${T}b'"
soon "a new title" '[.threads[].title] | index("Renamed")'
sqlite3 "$db" "UPDATE orchestration_v2_projection_runs SET status = 'completed', completed_at = '2026-01-01T00:00:01Z' WHERE run_id = 'rc'"
soon "a turn that ended" '[.threads[].id[-1:]] | index("c") == null'
sqlite3 "$db" "INSERT INTO orchestration_v2_projection_provider_threads VALUES ('pc', '${T}c', '{\"pendingBackgroundTasks\":[{\"awaited\":true,\"description\":\"Build\"}]}', 'x')"
soon "awaited background work" '.threads[] | select(.id[-1:] == "c") | .state == "waiting"'
sqlite3 "$db" "INSERT INTO orchestration_v2_projection_turn_items (thread_id, run_id, ordinal, type, status, updated_at, payload_json) VALUES ('${T}c', 'rc', 9, 'subagent', 'running', 'x', '{\"title\":\"Review\"}')"
soon "a background subagent" '.threads[] | select(.id[-1:] == "c") | .step[0] == "subagent"'
sqlite3 "$db" "UPDATE orchestration_v2_projection_threads SET payload_json = '{\"pullRequests\":[{\"number\":5,\"snapshot\":{\"checksState\":\"pending\"}}]}' WHERE thread_id = '${T}b'"
soon "a pull request" '.threads[] | select(.id[-1:] == "b") | .pr.checks == "pending"'
sqlite3 "$db" "UPDATE orchestration_v2_projection_threads SET payload_json = '{\"pullRequests\":[{\"number\":5,\"snapshot\":{\"checksState\":\"failure\"}}]}' WHERE thread_id = '${T}b'"
soon "a pull request whose checks failed" '.threads[] | select(.id[-1:] == "b") | .pr.checks == "failure"'
sqlite3 "$db" "UPDATE orchestration_v2_projection_threads SET archived_at = 'z' WHERE thread_id = '${T}d'"
soon "an archived thread" '[.threads[].id[-1:]] | index("d") == null'
[ "$(stat -c %Y "$db" 2>/dev/null || stat -f %m "$db")" = "$main" ] || fail "the changes did not stay in the -wal file"
# The checks all came from one sqlite3 that stays open. Killed, it is replaced.
kept=$(reader $feed)
[ -n "$kept" ] || fail "no sqlite3 was kept open"
kill -9 $kept
sqlite3 "$db" "UPDATE orchestration_v2_projection_threads SET title = 'Again', updated_at = 'y' WHERE thread_id = '${T}b'"
soon "a change after its sqlite3 was killed" '[.threads[].title] | index("Again")'

# The two that end by themselves did, well before the minute's look.
first() { # first <home> <jq test>: how many seconds in it was first true, or 99
  grep env "$home/$1/out" | { while read -r at line; do if echo "$line" | jq -e "$2" > /dev/null; then echo "$at"; exit; fi; done; echo 99; }
}
while [ $(($(date +%s) - began)) -lt 45 ]; do sleep 0.5; done
[ "$(first late '[.threads[].state] | index("done")')" -lt 10 ] || fail "no Done to begin with"
[ "$(first late '[.threads[].state] | index("done") == null')" -lt 40 ] || fail "a Done stayed too long"
[ "$(first nap '[.threads[].state] | index("failed") == null')" -lt 10 ] || fail "a snoozed failure showed"
[ "$(first nap '[.threads[].state] | index("failed")')" -lt 45 ] || fail "a snooze that ended was missed"

# It leaves no file behind, and clears what a killed one left.
kill $feed; wait $feed 2>/dev/null || true
[ -z "$(ls "$home/tmp")" ] || fail "left $(ls "$home/tmp") behind"
feed=

# Killed without a chance to tidy up, it takes its sqlite3 along.
T3CODE_HOME="$home" TMPDIR="$home/tmp" sh "$here/feed.sh" keep > "$home/out" & feed=$!
n=0
sleep 1
sqlite3 "$db" "UPDATE orchestration_v2_projection_threads SET title = 'More', updated_at = 'z' WHERE thread_id = '${T}b'"
until [ -n "$(reader $feed)" ]; do n=$((n + 1)); [ $n -lt 40 ] || fail "no sqlite3 was kept open the second time"; sleep 0.2; done
kept=$(reader $feed)
kill -9 $feed; wait $feed 2>/dev/null || true
sleep 1
if kill -0 $kept 2>/dev/null; then fail "a killed feed left its sqlite3 running"; fi

# A database it cannot read ends it, after three tries.
T3CODE_HOME="$home" TMPDIR="$home/tmp" sh "$here/feed.sh" keep > "$home/out" 2>/dev/null & feed=$!
sleep 4
sqlite3 "$db" "ALTER TABLE orchestration_v2_projection_runs RENAME TO gone"
n=0
while kill -0 $feed 2>/dev/null; do n=$((n + 1)); [ $n -lt 80 ] || fail "it goes on with a database it cannot read"; sleep 0.2; done
code=0
wait $feed || code=$?
[ $code = 2 ] || fail "it ended with $code, want 2"
feed=
echo "feed tests passed"
