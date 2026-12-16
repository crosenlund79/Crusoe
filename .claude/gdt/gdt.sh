#!/usr/bin/env bash
# FrogBox GameDevTracker (GDT) reporter, protocol v2. Linux / Claude Code on the web; on Windows
# (Git Bash / MSYS) it hands over to gdt.ps1, so every hook uses this one command line:
#
#   bash .claude/gdt/gdt.sh hook <Event>                         (hook JSON on stdin)
#   bash .claude/gdt/gdt.sh run --kind build|check|test [--dry-run] [--session ID] -- <cmd> [args...]
#   bash .claude/gdt/gdt.sh result --kind K --result succeeded|failed|not_run [--dry-run] [--session ID]
#   bash .claude/gdt/gdt.sh commission completed [--ref M002] [--session ID]
#   bash .claude/gdt/gdt.sh reconcile        (rebuild the project record from the whole event history)
#   bash .claude/gdt/gdt.sh show | version
#
# Contract: docs/PROTOCOL.md. Never prints or logs FROGBOX_TRACKER_TOKEN. Always exits 0, except
# 'run' (and its aliases build/check/test), which returns the wrapped command's exit code.

case "$(uname -s 2>/dev/null)" in
  MINGW*|MSYS*|CYGWIN*)
    ps1="$(dirname "${BASH_SOURCE[0]}")/gdt.ps1"
    command -v cygpath >/dev/null 2>&1 && ps1="$(cygpath -w "$ps1")"
    exec powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1" "$@" ;;
esac

GDT_VERSION=0.2.3
S_SESSION=frogbox.gdt.session/2
S_EVENT=frogbox.gdt.event/2
S_PROJECT=frogbox.gdt.project/2
HB=300
[[ "${GDT_HEARTBEAT_SECONDS:-}" =~ ^[0-9]+$ ]] && (( GDT_HEARTBEAT_SECONDS >= 2 )) && HB=$GDT_HEARTBEAT_SECONDS  # testing only
IDLE_STOP_MIN=20
WORKER_MAX_SEC=$((8*3600))
API=${GDT_API_URL:-https://api.github.com}   # testing only (offline mock)
HTTP_TIMEOUT=${GDT_HTTP_TIMEOUT:-15}
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
HERE="$(dirname "$SELF")"
SDIR="${XDG_STATE_HOME:-$HOME/.local/state}/frogbox-gdt/v2"

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log() { { [ -f "$SDIR/gdt.log" ] && [ "$(wc -c <"$SDIR/gdt.log")" -gt 524288 ] && mv -f "$SDIR/gdt.log" "$SDIR/gdt.log.1"; printf '%s [%s] %s\n' "$(now)" "$$" "$*" >>"$SDIR/gdt.log"; } 2>/dev/null; }
clean() { printf '%s' "$1" | tr -cd 'A-Za-z0-9 _.-' | sed 's/^ *//;s/ *$//' | cut -c1-"$2"; }
slug() { printf '%s' "$1" | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9][^a-z0-9]*/-/g;s/^-//;s/-$//'; }
valid_sid() { [[ "$1" =~ ^[A-Za-z0-9_-]{1,80}$ ]]; }
alive() { [[ "$1" =~ ^[0-9]+$ ]] && kill -0 "$1" 2>/dev/null; }
rnd() { head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n'; }

cmd=${1:-help}; shift 2>/dev/null

# ---------------------------------------------------------------- config (opt-out first)
ENABLED=1; WHY=""
[ "${GDT_DISABLE:-}" = 1 ] && { ENABLED=0; WHY="GDT_DISABLE=1"; }
if [ $ENABLED = 1 ] && ! { command -v jq >/dev/null && command -v curl >/dev/null; }; then ENABLED=0; WHY="jq/curl missing"; fi
if [ $ENABLED = 1 ]; then
  CFG="$HERE/config.json"
  if [ ! -f "$CFG" ] || ! jq -e 'type=="object"' "$CFG" >/dev/null 2>&1; then ENABLED=0; WHY="no valid config.json"
  elif [ "$(jq -r 'if .enabled==false then "off" else "on" end' "$CFG")" = off ]; then ENABLED=0; WHY="opted out (enabled=false)"
  else
    PROJECT=$(clean "$(jq -r '.public_name // empty' "$CFG")" 60)
    PROJECT_ID=$(jq -r '.project_id // empty' "$CFG")
    REPO=$(jq -r '.tracker_repo // empty' "$CFG")
    LIFECYCLE=$(jq -r '.lifecycle // "active"' "$CFG")
    TEST=$(jq -r 'if .test==true then "true" else "false" end' "$CFG")
    [[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || REPO=crosenlund79/GameDevTracker
    [[ "$LIFECYCLE" =~ ^(active|paused|released|archived)$ ]] || LIFECYCLE=active
    if [ -z "$PROJECT" ] || ! [[ "$PROJECT_ID" =~ ^[a-z0-9][a-z0-9-]{1,39}$ ]]; then ENABLED=0; WHY="config.json needs public_name and project_id (run the installer)"; fi
    COMMIT=$(jq -r '.source_commit // empty' "$HERE/install.json" 2>/dev/null); [[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || COMMIT=""
    m=$(slug "${FROGBOX_MACHINE:-}" | cut -c1-40)
    case "${m//-/}" in shadow|shadowpc) m=shadow ;; web|claudeweb|claudecodeweb) m=web ;; esac
    [ -z "$m" ] && [ "${CLAUDE_CODE_REMOTE:-}" = true ] && m=web
    MACHINE=${m:-unknown}
  fi
fi
if [ $ENABLED = 0 ]; then
  case "$cmd" in run|build|check|test) ;;   # still run the wrapped command, just don't report
    show|version) echo "gdt $GDT_VERSION: reporting disabled ($WHY)"; exit 0 ;;
    *) exit 0 ;; esac
else
  mkdir -p "$SDIR/sessions" "$SDIR/outbox" "$SDIR/projects" 2>/dev/null
fi
OWNER=${REPO%%/*}

lock() { local d=$1 max=$2 n=0
  while ! mkdir "$d" 2>/dev/null; do
    [ -n "$(find "$d" -maxdepth 0 -mmin +3 2>/dev/null)" ] && rm -rf "$d"
    n=$((n+1)); [ $n -ge "$max" ] && return 1; sleep 0.1
  done; }
unlock() { rmdir "$1" 2>/dev/null; }

# ---------------------------------------------------------------- local state
# Keep pub/core in sync with schema/session.v2.schema.json.
JQDEFS='
def op: if .operation then {kind:.operation.kind, dry_run:.operation.dry_run, started_at:.operation.started_at} else null end;
def core: {project_id, project, machine, session_id, activity, operation:op, last_result, completed_at, started_at, ended_at, gdt_commit};
def pub: {schema:$s_session, gdt_version:$ver, gdt_commit, project_id, project, machine, session_id, activity,
  operation:op, last_result, completed_at, started_at, updated_at, last_heartbeat, ended_at, seq};
def act($a): .activity=$a;
def emit($e): .emit += [$e];
def result_event($k; $r; $st; $code): emit({type:"result", result:{kind:$k, result:$r, started_at:$st, finished_at:$now, exit_code:$code}});
'
JQARGS=()
jqargs() { JQARGS=(--arg now "$(now)" --arg s_session "$S_SESSION" --arg ver "$GDT_VERSION" --arg commit "$COMMIT"
  --arg project "$PROJECT" --arg pid "$PROJECT_ID" --arg machine "$MACHINE" --arg repo "$REPO"); }

# write_events SID|"" JSON-ARRAY -> one outbox file per event (the durable, deduplicated history queue)
write_events() {
  local sid=$1 arr=$2 n i id f
  n=$(jq 'length' <<<"$arr" 2>/dev/null); [ "${n:-0}" -gt 0 ] || return 0
  for ((i=0; i<n; i++)); do
    id="$(date -u +%Y%m%d%H%M%S)-$(rnd)"; f="$SDIR/outbox/$(date +%s%N)-$id.json"
    jq -c --argjson i "$i" --arg id "$id" --arg s "$S_EVENT" --arg ver "$GDT_VERSION" --arg commit "$COMMIT" --arg now "$(now)" \
      --arg pid "$PROJECT_ID" --arg project "$PROJECT" --arg machine "$MACHINE" --arg sid "$sid" --arg repo "$REPO" \
      --arg lc "$LIFECYCLE" --argjson test "$TEST" '
      {repo:$repo, state:"pending", posted:false,
       project:{project_id:$pid, project:$project, lifecycle:$lc, test:$test},
       event:({schema:$s, event_id:$id, type:.[$i].type, project_id:$pid, machine:$machine,
               session_id:(if $sid=="" then null else $sid end), at:$now,
               gdt_version:$ver, gdt_commit:(if $commit=="" then null else $commit end)} + (.[$i] | del(.type)))}' <<<"$arr" \
      >"$f.tmp" && mv -f "$f.tmp" "$f"
  done
}

# update_state SID 'jq filter' [jq args] -> exit 0 if the published record changed (seq bumped).
# Events the filter emits are queued in the same locked step, so state and history never disagree.
update_state() {
  local sid=$1 filter=$2; shift 2
  local f="$SDIR/sessions/$sid.json" new=false cur out opdead=false locked
  lock "$f.lock" 30; locked=$?
  if [ -s "$f" ]; then cur=$(cat "$f"); else new=true
    cur=$(jq -n --arg sid "$sid" --arg now "$(now)" '{session_id:$sid, activity:"idle", operation:null, last_result:null,
      completed_at:null, started_at:$now, updated_at:$now, last_heartbeat:$now, ended_at:null, seq:0,
      last_activity:$now, hb_token:null, hb_pid:null}'); fi
  alive "$(jq -r '.operation.pid // empty' <<<"$cur")" || opdead=true
  jqargs
  out=$(jq -c "${JQARGS[@]}" --argjson new "$new" --argjson opdead "$opdead" --argjson hb "$HB" "$@" "$JQDEFS
    . as \$old
    | .project=\$project | .project_id=\$pid | .machine=\$machine | .repo=\$repo
    | .gdt_commit=(if \$commit==\"\" then null else \$commit end)
    | (core|tojson) as \$c0 | .last_heartbeat as \$hb0 | .emit=[]
    | (if \$opdead and .operation then
         result_event(.operation.kind; (if .operation.dry_run then \"dry_run\" else \"aborted\" end); .operation.started_at; null)
         | .last_result={kind:.operation.kind, result:(if .operation.dry_run then \"dry_run\" else \"aborted\" end), finished_at:\$now}
         | .operation=null else . end)
    | ($filter)
    | ((core|tojson) != \$c0 or \$new) as \$ch | (.last_heartbeat != \$hb0) as \$hbch
    | (if \$ch then .updated_at=\$now | .last_heartbeat=\$now else . end)
    | (if \$ch or \$hbch then .seq=(.seq+1) else . end)
    | {s:del(.emit), emit:.emit, ch:(\$ch or \$hbch)} | .w=(.s != \$old)" <<<"$cur") || { [ $locked = 0 ] && unlock "$f.lock"; log "update_state $sid: jq failed"; return 1; }
  if [ "$(jq -r .w <<<"$out")" = true ]; then jq '.s' <<<"$out" >"$f.$$.tmp" && mv -f "$f.$$.tmp" "$f"; fi
  write_events "$sid" "$(jq -c .emit <<<"$out")"
  [ $locked = 0 ] && unlock "$f.lock"
  [ "$(jq -r .ch <<<"$out")" = true ]
}

state_get() { jq -r "$2 // empty" "$SDIR/sessions/$1.json" 2>/dev/null; }

spawn() { if command -v setsid >/dev/null; then (setsid bash "$SELF" "$@" </dev/null >/dev/null 2>&1 &)
          else (nohup bash "$SELF" "$@" </dev/null >/dev/null 2>&1 &); fi; }

needs_worker() { # sid -> 0 if a heartbeat worker should run (Claude working, or an operation alive)
  [ "$(state_get "$1" .activity)" = working ] || alive "$(state_get "$1" .operation.pid)"; }

after_change() { # sid
  local sid=$1 tok
  if [ -n "$sid" ] && needs_worker "$sid" && ! alive "$(state_get "$sid" .hb_pid)"; then
    tok=$(rnd)
    update_state "$sid" '.hb_token=$tok | .hb_pid=null' --arg tok "$tok"
    spawn heartbeat "$sid" "$tok"
  fi
  spawn flush
}

# ---------------------------------------------------------------- GitHub
HTTP_CODE=000; UNCERTAIN=false
RESP="$SDIR/resp.$$"
gh_call() { # METHOD PATH [BODYFILE] -> response body in $RESP; non-zero on failure. UNCERTAIN=true when a write may have landed.
  # Always call it in the current shell (never inside $(...)), so HTTP_CODE/UNCERTAIN reach the caller.
  local m=$1 p=$2 b=${3:-} rc auth=""
  HTTP_CODE=000; UNCERTAIN=false
  if [ -n "${FROGBOX_TRACKER_TOKEN:-}" ]; then auth=1
  elif [ "${CLAUDE_CODE_REMOTE:-}" != true ] && [ -z "${GDT_API_URL:-}" ]; then log "FROGBOX_TRACKER_TOKEN not set; not publishing"; return 1; fi
  if [ "${GDT_PUBLISH:-}" = dry-run ]; then
    { echo "$(now) $m $p"; [ -n "$b" ] && cat "$b"; echo; } >>"$SDIR/publish-dryrun.log"; HTTP_CODE=299
    case "$m" in POST) echo '{"number":0,"id":0}' ;; GET) echo '[]' ;; *) echo '{}' ;; esac >"$RESP"; return 0
  fi
  # The token reaches curl through a stdin config, never argv or the log. Without a token, in
  # Claude Code on the web, the session's GitHub proxy supplies the credential (best effort).
  HTTP_CODE=$( { [ -n "$auth" ] && printf 'header = "Authorization: Bearer %s"\n' "$FROGBOX_TRACKER_TOKEN"; } | curl -sS --max-time "$HTTP_TIMEOUT" -K - \
      -X "$m" -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' -H "User-Agent: frogbox-gdt/$GDT_VERSION" \
      ${b:+-H 'Content-Type: application/json' --data-binary "@$b"} -o "$RESP" -w '%{http_code}' "$API$p" 2>>"$SDIR/gdt.log"); rc=$?
  [[ "$HTTP_CODE" =~ ^2 ]] && return 0
  [[ "$HTTP_CODE" =~ ^4 ]] || UNCERTAIN=true   # timeout, reset or 5xx: the server may have applied it
  log "GitHub $m ${p%%\?*} failed (HTTP $HTTP_CODE, curl $rc)"; return 1
}
json_block() { jq -r '.body // ""' | awk '/^```json$/{f=1;next} /^```$/{if(f)exit} f'; }

# find_issue LABELS [SID] -> FOUND = lowest matching owner-created issue number; non-zero if the lookup itself failed
find_issue() {
  local p
  FOUND=""
  for p in 1 2 3 4 5 6 7 8 9 10; do   # oldest first, so the first match is the lowest number
    gh_call GET "/repos/$REPO/issues?labels=$1&state=all&creator=$OWNER&per_page=100&page=$p&sort=created&direction=asc" || return 1
    FOUND=$(jq -r --arg sid "${2:-}" --arg o "$OWNER" '[.[] | select(.user.login==$o and ((.body // "") | contains("<!-- frogbox-gdt:")))
          | select($sid=="" or ((.body // "") | test("\"session_id\"\\s*:\\s*\"" + $sid + "\"")))] | sort_by(.number) | .[0].number // empty' "$RESP" 2>/dev/null)
    [ -n "$FOUND" ] && return 0
    [ "$(jq 'length' "$RESP" 2>/dev/null || echo 0)" -lt 100 ] && return 0
  done
}

publish_session() { # sid -> 0 when published or nothing to do
  local sid=$1 sf="$SDIR/sessions/$1.json" pf="$SDIR/sessions/$1.pub.json" seq pseq issue pl closed i
  for i in 1 2 3 4 5; do
    [ -s "$sf" ] || return 0
    seq=$(jq -r .seq "$sf"); pseq=0; issue=""
    if [ "$(jq -r '.repo // empty' "$pf" 2>/dev/null)" = "$REPO" ]; then pseq=$(jq -r '.seq // 0' "$pf"); issue=$(jq -r '.issue // empty' "$pf"); fi
    [ "${seq:-0}" -le "${pseq:-0}" ] && return 0
    pl="$SDIR/pl.$$.json"; jqargs
    jq "${JQARGS[@]}" --argjson test "$TEST" "$JQDEFS
      (pub) as \$r | (.activity==\"ended\") as \$closed
      | {title:\"[GDT] \(.project) | \(.machine) | \(.session_id[0:8])\",
         body:(\"<!-- frogbox-gdt:session:v2 -->\n**\(.activity)**\(if .operation then \" (\(.operation.kind) running)\" else \"\" end) - \(.project) on \(.machine)\n\n\`\`\`json\n\" + (\$r|tojson) + \"\n\`\`\`\n\n<sub>Machine-generated by FrogBox GameDevTracker \(\$ver). Do not edit.</sub>\n\"),
         labels:([\"gdt-session\",\"gdt-activity:\(.activity)\",\"gdt-project:\(.project_id)\"] + (if \$test then [\"gdt-test\"] else [] end)),
         state:(if \$closed then \"closed\" else \"open\" end)}" "$sf" >"$pl" || return 1
    closed=$(jq -r .state "$pl")
    if [ -z "$issue" ]; then find_issue "gdt-session,gdt-project:$PROJECT_ID" "$sid" || { rm -f "$pl"; return 1; }; issue=$FOUND; fi   # never create blind
    if [ -z "$issue" ]; then
      jq '{title,body,labels}' "$pl" >"$pl.c"; gh_call POST "/repos/$REPO/issues" "$pl.c" || { rm -f "$pl" "$pl.c"; return 1; }
      issue=$(jq -r '.number // empty' "$RESP"); rm -f "$pl.c"; [ -n "$issue" ] || { rm -f "$pl"; return 1; }
      log "created session issue #$issue"
      [ "$closed" = closed ] && { gh_call PATCH "/repos/$REPO/issues/$issue" "$pl" || { rm -f "$pl"; return 1; }; }
    else
      gh_call PATCH "/repos/$REPO/issues/$issue" "$pl" || { rm -f "$pl"; return 1; }
    fi
    rm -f "$pl"
    jq -n --argjson issue "$issue" --argjson seq "$seq" --arg repo "$REPO" '{issue:$issue,seq:$seq,repo:$repo}' >"$pf.tmp" && mv -f "$pf.tmp" "$pf"
  done
}

project_issue() { # project-json -> PISSUE = issue number of the project record (created if missing)
  local pj=$1 pid repo cache issue b
  pid=$(jq -r .project_id <<<"$pj"); repo=$REPO; cache="$SDIR/projects/$pid.json"
  issue=$(jq -r --arg r "$repo" 'select(.repo==$r) | .issue // empty' "$cache" 2>/dev/null)
  PISSUE=$issue; [ -n "$issue" ] && return 0
  find_issue "gdt-project-record,gdt-project:$pid" || return 1; issue=$FOUND
  if [ -z "$issue" ]; then
    b="$SDIR/pp.$$.json"
    jq --arg s "$S_PROJECT" --arg ver "$GDT_VERSION" --arg now "$(now)" '
      {schema:$s, project_id, project, lifecycle, latest_results:{build:null, check:null, test:null}, updated_at:$now, gdt_version:$ver} as $r
      | {title:"[GDT project] \(.project)",
         body:("<!-- frogbox-gdt:project:v2 -->\nProject record and event history for **\(.project)**. Each comment is one event.\n\n```json\n" + ($r|tojson) + "\n```\n\n<sub>Machine-generated by FrogBox GameDevTracker \($ver). Do not edit.</sub>\n"),
         labels:(["gdt-project-record","gdt-project:\(.project_id)"] + (if .test then ["gdt-test"] else [] end))}' <<<"$pj" >"$b"
    gh_call POST "/repos/$repo/issues" "$b" || { rm -f "$b"; return 1; }; rm -f "$b"; issue=$(jq -r '.number // empty' "$RESP")
    [ -n "$issue" ] || return 1
    log "created project issue #$issue"
  fi
  jq -n --argjson i "$issue" --arg r "$repo" '{issue:$i, repo:$r}' >"$cache"
  PISSUE=$issue
}

# merge_project ISSUE [OUTBOX-ENTRY] [full] -> reconcile the project record, a recoverable cache of the event history
# (DESIGN.md section 12). Each kind independently gets the newest (finished_at, event_id) succeeded/failed result
# among the record, this event and the history comments since the record's updated_at minus 10 minutes (all of
# them with "full"). After a write it waits briefly and reconciles again, so a concurrent writer can't erase it.
merge_project() {
  local issue=$1 entry=${2:-null} full=${3:-} rec pj since t srv p n new b try h="$SDIR/hist.$$.jsonl"
  [ -n "$entry" ] || entry=null
  if [ "$entry" != null ]; then pj=$(jq -c .project <<<"$entry")
  else pj=$(jq -nc --arg pid "$PROJECT_ID" --arg p "$PROJECT" --arg lc "$LIFECYCLE" --argjson t "$TEST" '{project_id:$pid, project:$p, lifecycle:$lc, test:$t}'); fi
  for try in 1 2 3; do
    gh_call GET "/repos/$REPO/issues/$issue" || return 1
    rec=$(json_block <"$RESP" | jq -c 'if type=="object" then . else {} end' 2>/dev/null); [ -n "$rec" ] || rec='{}'
    since=""
    t=$(jq -r '.updated_at // empty' <<<"$rec")
    if [ -z "$full" ] && [ -n "$t" ] && t=$(date -u -d "$t" +%s 2>/dev/null); then
      srv=$(date -u -d "$(jq -r '.updated_at // empty' "$RESP")" +%s 2>/dev/null) && [ "$srv" -lt "$t" ] && t=$srv   # a fast writer clock can't skip comments
      since="&since=$(date -u -d "@$((t - 600))" +%Y-%m-%dT%H:%M:%SZ)"
    fi
    : >"$h"
    for ((p=1; p<=100; p++)); do
      gh_call GET "/repos/$REPO/issues/$issue/comments?per_page=100&page=$p$since" || { rm -f "$h"; return 1; }
      jq -c --arg o "$OWNER" --arg pid "$(jq -r .project_id <<<"$pj")" '.[] | select(.user.login==$o and ((.body // "") | contains("<!-- frogbox-gdt:event:v2 -->")))
        | (try ((.body | capture("```json\\s*\\n(?<j>[\\s\\S]*?)\\n```").j) | fromjson) catch null)
        | select(type=="object" and .type=="result" and .project_id==$pid and (.event_id|type)=="string" and (.result.finished_at|type)=="string"
                 and (.result.kind=="build" or .result.kind=="check" or .result.kind=="test") and (.result.result=="succeeded" or .result.result=="failed"))
        | {kind:.result.kind, e:{result:.result.result, finished_at:.result.finished_at, session_id, machine, event_id}}' "$RESP" >>"$h" 2>/dev/null
      n=$(jq 'length' "$RESP" 2>/dev/null || echo 0); [ "$n" -lt 100 ] && break
      [ $p = 100 ] && log "reconcile: history read stopped at 10000 comments"
    done
    new=$(jq -sc --argjson o "$rec" --argjson e "$entry" --argjson pj "$pj" --arg s "$S_PROJECT" --arg ver "$GDT_VERSION" --arg now "$(now)" '
      def key: [.finished_at, (.event_id // "")];
      def ok: type=="object" and (.finished_at|type)=="string" and (.result=="succeeded" or .result=="failed");
      (. + (if ($e|type)=="object" and $e.event.type=="result" and ($e.event.result.result=="succeeded" or $e.event.result.result=="failed")
             then [{kind:$e.event.result.kind, e:{result:$e.event.result.result, finished_at:$e.event.result.finished_at,
                    session_id:$e.event.session_id, machine:$e.event.machine, event_id:$e.event.event_id}}] else [] end)) as $c
      | (if ($o.latest_results|type)=="object" then $o.latest_results else {} end) as $old
      | {schema:$s, project_id:$pj.project_id, project:$pj.project, lifecycle:$pj.lifecycle,
         latest_results:(reduce ("build","check","test") as $k ({};
           .[$k] = ([($old[$k] | select(ok))] + [$c[] | select(.kind==$k) | .e] | max_by(key)))),
         updated_at:($o.updated_at // $now), gdt_version:$ver}
      | if (del(.updated_at) != ($o|del(.updated_at))) then .updated_at=$now else . end' "$h") || { rm -f "$h"; return 1; }
    rm -f "$h"
    [ "$new" = "$rec" ] && return 0
    b="$SDIR/pm.$$.json"
    jq -n --argjson r "$new" --arg ver "$GDT_VERSION" --argjson test "$(jq '.test == true' <<<"$pj")" '
      {title:"[GDT project] \($r.project)",
       body:("<!-- frogbox-gdt:project:v2 -->\nProject record and event history for **\($r.project)**. Each comment is one event.\n\n```json\n" + ($r|tojson) + "\n```\n\n<sub>Machine-generated by FrogBox GameDevTracker \($ver). Do not edit.</sub>\n"),
       labels:(["gdt-project-record","gdt-project:\($r.project_id)"] + (if $test then ["gdt-test"] else [] end))}' >"$b"
    gh_call PATCH "/repos/$REPO/issues/$issue" "$b" || { rm -f "$b"; return 1; }
    rm -f "$b"
    sleep "$((1 + RANDOM % 2)).$((RANDOM % 10))"   # then verify: re-read and repair what a concurrent writer overwrote
  done
}

comment_exists() { # issue event_id since -> 0 if an owner comment already carries this event_id
  local p
  for p in 1 2 3 4 5 6 7 8 9 10; do
    gh_call GET "/repos/$REPO/issues/$1/comments?since=$3&per_page=100&page=$p" || return 2
    jq -e --arg id "$2" --arg o "$OWNER" 'any(.[]; .user.login==$o and ((.body // "") | test("\"event_id\"\\s*:\\s*\"" + $id + "\"")))' "$RESP" >/dev/null && return 0
    [ "$(jq length "$RESP")" -lt 100 ] && return 1
  done; return 1
}

publish_event() { # outbox-file -> 0 when fully delivered (comment posted, project record merged)
  local f=$1 e issue id since b st
  e=$(cat "$f" 2>/dev/null) || return 0
  [ "$(jq -r .repo <<<"$e")" = "$REPO" ] || { log "outbox: repo changed, dropping $(basename "$f")"; rm -f "$f"; return 0; }
  project_issue "$(jq -c .project <<<"$e")" || return 1; issue=$PISSUE
  id=$(jq -r .event.event_id <<<"$e")
  if [ "$(jq -r .posted <<<"$e")" != true ]; then
    st=$(jq -r .state <<<"$e")
    if [ "$st" = uncertain ]; then   # an earlier POST may have landed: look before posting again
      since=$(date -u -d "$(jq -r .event.at <<<"$e") - 10 minutes" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || jq -r .event.at <<<"$e")
      comment_exists "$issue" "$id" "$since"; case $? in 0) e=$(jq -c '.posted=true' <<<"$e"); log "event $id already posted";; 2) return 1;; esac
    fi
  fi
  if [ "$(jq -r .posted <<<"$e")" != true ]; then
    b="$SDIR/pe.$$.json"
    jq '{body:("<!-- frogbox-gdt:event:v2 -->\n`\(.event.type)`\(if .event.result then " \(.event.result.kind): **\(.event.result.result)**" else "" end)\n\n```json\n" + (.event|tojson) + "\n```\n")}' <<<"$e" >"$b"
    if gh_call POST "/repos/$REPO/issues/$issue/comments" "$b"; then e=$(jq -c '.posted=true' <<<"$e")
    else rm -f "$b"; $UNCERTAIN && { jq -c '.state="uncertain"' <<<"$e" >"$f.tmp" && mv -f "$f.tmp" "$f"; }; return 1; fi
    rm -f "$b"
  fi
  printf '%s' "$e" >"$f.tmp" && mv -f "$f.tmp" "$f"
  merge_project "$issue" "$e" || return 1
  rm -f "$f"
}

flush() { # publish everything pending on this machine; one publisher at a time, others leave a mark
  local f sid ok
  touch "$SDIR/flush.dirty"
  lock "$SDIR/publish.lock" 1 || return 0
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    rm -f "$SDIR/flush.dirty"; ok=1
    for f in $(find "$SDIR/sessions" -maxdepth 1 -name '*.json' ! -name '*.pub.json' -mtime -7 2>/dev/null); do
      sid=$(basename "$f" .json); valid_sid "$sid" || continue
      publish_session "$sid" || { ok=0; break; }
    done
    if [ $ok = 1 ]; then
      for f in $(ls "$SDIR/outbox"/*.json 2>/dev/null | sort); do publish_event "$f" || { ok=0; break; }; done
    fi
    [ $ok = 1 ] && [ -e "$SDIR/flush.dirty" ] && continue
    break
  done
  unlock "$SDIR/publish.lock"; rm -f "$RESP"
}

# ---------------------------------------------------------------- heartbeat worker (never creates events)
heartbeat() {
  local sid=$1 tok=$2 born la
  born=$(date +%s)
  update_state "$sid" 'if .hb_token==$tok then .hb_pid=$p else . end' --arg tok "$tok" --argjson p $$
  while sleep "$HB"; do
    [ "$(state_get "$sid" .hb_token)" = "$tok" ] || { log "heartbeat: superseded"; return; }
    [ $(( $(date +%s) - born )) -gt $WORKER_MAX_SEC ] && { log "heartbeat: max lifetime"; break; }
    if ! alive "$(state_get "$sid" .operation.pid)"; then
      [ "$(state_get "$sid" .activity)" = working ] || { update_state "$sid" '.' && spawn flush; break; }   # also settles a dead operation
      la=$(date -u -d "$(state_get "$sid" .last_activity)" +%s 2>/dev/null || echo 0)
      [ $(( $(date +%s) - la )) -gt $((IDLE_STOP_MIN*60)) ] && { log "heartbeat: no activity"; break; }
    fi
    update_state "$sid" 'if .hb_token==$tok and .activity!="ended" then .last_heartbeat=$now else . end' --arg tok "$tok" && flush
  done
  update_state "$sid" 'if .hb_token==$tok then .hb_pid=null | .hb_token=null else . end' --arg tok "$tok"
}

# ---------------------------------------------------------------- hooks
hook() {
  local evt=$1 in sid f="" src agent
  in=$(cat 2>/dev/null)
  sid=$(jq -r '.session_id // empty' <<<"$in" 2>/dev/null)
  valid_sid "$sid" || { log "hook $evt: missing/invalid session_id"; return; }
  agent=$(jq -r '.agent_id // empty' <<<"$in" 2>/dev/null)
  src=$(jq -r '.source // empty' <<<"$in" 2>/dev/null)
  case "$evt" in
    SessionStart)
      [ -n "${CLAUDE_ENV_FILE:-}" ] && echo "export GDT_SESSION_ID=$sid" >>"$CLAUDE_ENV_FILE" 2>/dev/null
      f='.last_activity=$now
         | if $new or .activity=="ended" or $src=="startup" or $src=="fork" then emit({type:"session_started", source:(if $src=="" then null else $src end)}) else . end
         | if .activity=="ended" then .ended_at=null else . end
         | if $src=="compact" and .activity!="ended" then . else act("idle") end' ;;
    UserPromptSubmit) f='.last_activity=$now | act("working") | .ended_at=null' ;;
    PreToolUse) f='.last_activity=$now | if .activity=="ended" then . else act("waiting_for_input") end' ;;   # matcher: AskUserQuestion
    PostToolUse|PostToolUseFailure)   # async: may land after Stop, so it can only resume from waiting_for_input
      f='.last_activity=$now | if .activity=="waiting_for_input" and $agent=="" then act("working")
         elif .activity=="working" and ((now - (.last_heartbeat|fromdateiso8601)) > $hb) then .last_heartbeat=$now else . end' ;;
    Notification)
      case "$(jq -r '.notification_type // empty' <<<"$in")" in
        permission_prompt|elicitation_dialog|elicitation_url_dialog|agent_needs_input) f='if .activity=="working" then act("waiting_for_input") else . end' ;;
        *) return ;; esac ;;
    Stop|StopFailure) f='.last_activity=$now | if .activity=="working" or .activity=="waiting_for_input" then act("idle") else . end' ;;
    Interrupt) f='if .activity=="working" or .activity=="waiting_for_input" then act("interrupted") else . end' ;;
    SessionEnd) f='if .activity=="ended" then . else act("ended") | .ended_at=$now
         | emit({type:"session_ended", reason:($reason | if test("^[a-z_]{1,40}$") then . else "other" end)}) end' ;;
    *) return ;;
  esac
  # first sight outside SessionStart (e.g. the session that installed GDT): its start is still recorded
  if [ "$evt" != SessionStart ]; then f='(if $new then emit({type:"session_started", source:"first_seen"}) else . end) | '"$f"; fi
  update_state "$sid" "$f" --arg src "$src" --arg agent "$agent" --arg reason "$(jq -r '.reason // "other"' <<<"$in")"
  local rc=$?
  if [ "$evt" = SessionEnd ]; then spawn flush; return; fi   # minimal path: no worker bookkeeping at exit
  [ $rc = 0 ] && { after_change "$sid"; return; }
  [ "$evt" = SessionStart ] && spawn flush                  # retry anything left unpublished
}

# ---------------------------------------------------------------- commands
# resolve_sid: only an explicit identity counts (--session, else GDT_SESSION_ID from CLAUDE_ENV_FILE). Never guessed.
SID_ARG=""
resolve_sid() { local s=${SID_ARG:-${GDT_SESSION_ID:-}}; valid_sid "$s" && printf '%s' "$s"; }
has_state() { [ -s "$SDIR/sessions/$1.json" ]; }

record_result() { # sid kind result started exit_code
  local sid=$1 k=$2 r=$3 st=${4:-} code=${5:-null} f
  f='.last_activity=$now | result_event($k; $r; (if $st=="" then null else $st end); $code) | .last_result={kind:$k, result:$r, finished_at:$now}'
  if [ -n "$sid" ] && has_state "$sid"; then
    update_state "$sid" "$f"' | if .operation.pid==$me then .operation=null else . end' --arg k "$k" --arg r "$r" --arg st "$st" --argjson code "$code" --argjson me "$$"
    after_change "$sid"
  else   # identity unknown or no local session: project-level history only
    [ -n "$sid" ] || log "result $k/$r recorded without a session (no session identity)"
    jqargs
    write_events "$sid" "$(jq -nc "${JQARGS[@]}" --arg k "$k" --arg r "$r" --arg st "$st" --argjson code "$code" "$JQDEFS {emit:[]} | result_event(\$k; \$r; (if \$st==\"\" then null else \$st end); \$code) | .emit")"
    spawn flush
  fi
}

KIND=build; RESULT=""; DRY=false; REF=""
parse_opts() { # sets globals; leaves the wrapped command in ARGV
  ARGV=()
  while [ $# -gt 0 ]; do case "$1" in
    --kind) KIND=${2:-}; shift 2 ;; --result) RESULT=${2:-}; shift 2 ;; --session) SID_ARG=${2:-}; shift 2 ;;
    --ref) REF=${2:-}; shift 2 ;; --dry-run) DRY=true; shift ;; --) shift; ARGV=("$@"); return ;;
    *) ARGV=("$@"); return ;; esac; done; }

case "$cmd" in
  hook) hook "${1:-}" ;;
  flush) flush ;;
  heartbeat) heartbeat "${1:-}" "${2:-}" ;;
  run|build|check|test)
    [ "$cmd" != run ] && KIND=$cmd
    parse_opts "$@"
    [[ "$KIND" =~ ^(build|check|test)$ ]] || { echo "gdt: --kind must be build, check or test"; exit 2; }
    [ ${#ARGV[@]} -gt 0 ] || { echo "gdt: $cmd requires a command after --"; exit 2; }
    for a in "${ARGV[@]}"; do [[ "${a,,}" =~ ^-{1,2}dry-?run$ ]] && DRY=true; done   # a dry run can never become a real result
    sid=""; started=$(now)
    if [ $ENABLED = 1 ]; then
      sid=$(resolve_sid)
      if [ -n "$sid" ] && has_state "$sid"; then
        update_state "$sid" '.last_activity=$now | .operation={kind:$k, dry_run:$d, started_at:$now, pid:$me}' \
          --arg k "$KIND" --argjson d "$DRY" --argjson me "$$" && after_change "$sid"
      fi
    fi
    "${ARGV[@]}"; rc=$?
    if [ $ENABLED = 1 ]; then
      if $DRY; then r=dry_run; elif [ $rc -eq 0 ]; then r=succeeded; elif [ $rc -eq 3 ] || [ $rc -eq 126 ] || [ $rc -eq 127 ]; then r=not_run
      elif [ $rc -eq 130 ] || [ $rc -eq 137 ] || [ $rc -eq 143 ]; then r=aborted   # interrupted or killed: no verified outcome
      else r=failed; fi
      record_result "$sid" "$KIND" "$r" "$started" "$rc"
    fi
    exit $rc ;;
  result)
    parse_opts "$@"
    [[ "$KIND" =~ ^(build|check|test)$ ]] && [[ "$RESULT" =~ ^(succeeded|failed|not_run)$ ]] || { echo "gdt: result --kind build|check|test --result succeeded|failed|not_run"; exit 0; }
    $DRY && RESULT=dry_run
    record_result "$(resolve_sid)" "$KIND" "$RESULT"
    echo "gdt: $KIND $RESULT" ;;
  commission|set)
    [ "${1:-}" = completed ] || { echo "gdt: usage: commission completed [--ref M002]"; exit 0; }
    shift; parse_opts "$@"; [[ "$REF" =~ ^[A-Z]{1,4}[0-9]{1,4}$ ]] || REF=""
    sid=$(resolve_sid); { [ -n "$sid" ] && has_state "$sid"; } || { echo "gdt: no known session (GDT_SESSION_ID or --session); not recorded"; log "commission: no session identity"; exit 0; }
    update_state "$sid" '.last_activity=$now | .completed_at=$now | emit({type:"commission_completed", ref:(if $ref=="" then null else $ref end)})' --arg ref "$REF"
    after_change "$sid"; echo "gdt: commission completed" ;;
  show)
    parse_opts "$@"; sid=$(resolve_sid)
    echo "gdt $GDT_VERSION, project $PROJECT_ID, machine $MACHINE, commit ${COMMIT:-unknown}"
    echo "auth: $([ -n "${FROGBOX_TRACKER_TOKEN:-}" ] && echo token || { [ "${CLAUDE_CODE_REMOTE:-}" = true ] && echo 'web proxy (best effort)' || echo 'none (not publishing)'; })"
    echo "pending events: $(ls "$SDIR/outbox"/*.json 2>/dev/null | wc -l)"
    if [ -n "$sid" ] && has_state "$sid"; then jqargs; jq "${JQARGS[@]}" "$JQDEFS pub" "$SDIR/sessions/$sid.json"
      [ -f "$SDIR/sessions/$sid.pub.json" ] && echo "published: $(cat "$SDIR/sessions/$sid.pub.json")"
    else echo "session: unknown (set by hooks via GDT_SESSION_ID)"; fi ;;
  reconcile)
    if project_issue "$(jq -nc --arg pid "$PROJECT_ID" --arg p "$PROJECT" --arg lc "$LIFECYCLE" --argjson t "$TEST" '{project_id:$pid, project:$p, lifecycle:$lc, test:$t}')" \
       && merge_project "$PISSUE" "" full; then echo "gdt: project record reconciled from history"
    else echo "gdt: tracker not reachable; nothing changed"; fi; rm -f "$RESP" ;;
  version) echo "$GDT_VERSION" ;;
  *) echo "FrogBox GDT $GDT_VERSION. Commands: hook <Event> | run --kind K [--dry-run] -- <cmd> | build|check|test -- <cmd> | result --kind K --result R | commission completed [--ref M002] | reconcile | show | version" ;;
esac
exit 0
