<#
  FrogBox GameDevTracker (GDT) reporter, protocol v2 - Windows PowerShell 5.1+ / PowerShell 7+.
  Same protocol and commands as gdt.sh (docs/PROTOCOL.md). Hooks call gdt.sh, which hands over to
  this script under Git Bash on Windows; it can also be run directly:

    powershell -NoProfile -ExecutionPolicy Bypass -File .claude/gdt/gdt.ps1 <command> [args]

  Commands:
    hook <Event>                                   Claude Code hooks (hook JSON on stdin)
    run --kind build|check|test [--dry-run] [--session ID] -- <cmd> [args]
    build|check|test [--dry-run] -- <cmd> [args]   aliases of run --kind <x>
    result --kind K --result succeeded|failed|not_run [--dry-run] [--session ID]
    commission completed [--ref M002] [--session ID]
    reconcile                                      rebuild the project record from the whole event history
    show | version
    flush | heartbeat <sid> <tok>                  (internal)

  Never prints or logs FROGBOX_TRACKER_TOKEN. Every path exits 0 except run/build/check/test,
  which return the wrapped command's exit code.
#>
# No param() block on purpose: wrapped arguments such as -Command or -quit must pass through untouched.
$Command = 'help'; $Rest = @()
if ($args.Count -gt 0) { $Command = [string]$args[0]; $Rest = @($args | Select-Object -Skip 1 | ForEach-Object { [string]$_ }) }

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -lt 6) { Remove-TypeData -TypeName System.Array -ErrorAction SilentlyContinue }
$GDT_VERSION = '0.2.3'
$S_SESSION = 'frogbox.gdt.session/2'
$S_EVENT = 'frogbox.gdt.event/2'
$S_PROJECT = 'frogbox.gdt.project/2'
$HB = 300
if ($env:GDT_HEARTBEAT_SECONDS -match '^\d+$' -and [int]$env:GDT_HEARTBEAT_SECONDS -ge 2) { $HB = [int]$env:GDT_HEARTBEAT_SECONDS }  # testing only
$IDLE_STOP_MINUTES = 20
$WORKER_MAX_HOURS = 8
$API = 'https://api.github.com'; if ($env:GDT_API_URL) { $API = $env:GDT_API_URL }  # testing only (offline mock)
$HTTP_TIMEOUT = 15; if ($env:GDT_HTTP_TIMEOUT -match '^\d+$') { $HTTP_TIMEOUT = [int]$env:GDT_HTTP_TIMEOUT }
$IsWin = ($env:OS -eq 'Windows_NT')
$Utf8 = New-Object Text.UTF8Encoding $false

# ---------------------------------------------------------------- utilities

function NowUtc { [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ') }
function ParseUtc([string]$s) {
  if (-not $s) { return [DateTime]::MinValue }
  return [DateTime]::Parse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AdjustToUniversal,AssumeUniversal')
}
function Rnd { return ([Guid]::NewGuid().ToString('N')).Substring(0, 16) }

function StateDir {
  if ($IsWin -and $env:LOCALAPPDATA) { $d = Join-Path $env:LOCALAPPDATA 'FrogBox\gdt\v2' }
  elseif ($env:XDG_STATE_HOME) { $d = Join-Path $env:XDG_STATE_HOME 'frogbox-gdt/v2' }
  else { $d = Join-Path $HOME '.local/state/frogbox-gdt/v2' }
  return $d
}
$SDIR = StateDir

function Log([string]$msg) {
  # Local diagnostic log only. Never contains the token, prompts or paths of the game repo.
  try {
    $p = Join-Path $SDIR 'gdt.log'
    if ((Test-Path $p) -and ((Get-Item $p).Length -gt 512KB)) { Move-Item $p "$p.1" -Force }
    [IO.File]::AppendAllText($p, "$(NowUtc) [$PID] $msg`n")
  } catch {}
}

function Clean([string]$s, [int]$max) {
  if (-not $s) { return '' }
  $c = ($s -replace '[^A-Za-z0-9 _.\-]', '').Trim()
  if ($c.Length -gt $max) { $c = $c.Substring(0, $max) }
  return $c
}
function Slug([string]$s) { if (-not $s) { return '' }; return (($s.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')) }
function ValidSid([string]$sid) { return ($sid -match '^[A-Za-z0-9_\-]{1,80}$') }

function ToJson($o) { return ($o | ConvertTo-Json -Depth 8 -Compress) }
function WriteJsonFile([string]$path, $obj) {
  $tmp = "$path.$PID.tmp"
  [IO.File]::WriteAllText($tmp, (ToJson $obj), $Utf8)
  Move-Item -LiteralPath $tmp -Destination $path -Force
}
function ToHash($o) {
  if ($null -eq $o) { return $null }
  if ($o -is [Collections.IDictionary]) { return $o }
  if ($o -is [DateTime]) { return $o.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }  # PS7 auto-converts dates
  if ($o -isnot [Management.Automation.PSCustomObject]) { return $o }
  $h = [ordered]@{}
  foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = ToHash $p.Value }
  return $h
}
function ReadJsonFile([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return $null }
  try { return ToHash ([IO.File]::ReadAllText($path) | ConvertFrom-Json) } catch { return $null }
}
function JsonBlock([string]$body) {
  $m = [regex]::Match([string]$body, '```json\s*\n([\s\S]*?)\n```')
  if (-not $m.Success) { return $null }
  try { return ToHash ($m.Groups[1].Value | ConvertFrom-Json) } catch { return $null }
}

function TakeLock([string]$path, [int]$timeoutMs) {
  $deadline = [DateTime]::UtcNow.AddMilliseconds($timeoutMs)
  while ($true) {
    try { return New-Object IO.FileStream($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None, 1, [IO.FileOptions]::DeleteOnClose) } catch {}
    try { if (([DateTime]::UtcNow - (Get-Item -LiteralPath $path).LastWriteTimeUtc).TotalSeconds -gt 180) { Remove-Item -LiteralPath $path -Force } } catch {}
    if ([DateTime]::UtcNow -gt $deadline) { return $null }
    Start-Sleep -Milliseconds 100
  }
}
function DropLock($fs, [string]$path) {
  if ($fs) { try { $fs.Dispose() } catch {}; try { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue } catch {} }
}
function ProcAlive($procId) {
  if (-not ([string]$procId -match '^\d+$')) { return $false }
  return [bool](Get-Process -Id ([int]$procId) -ErrorAction SilentlyContinue)
}

# ---------------------------------------------------------------- config (opt-out first)

$CFG = $null; $WHY = ''
function LoadConfig {
  if ($env:GDT_DISABLE -eq '1') { $script:WHY = 'GDT_DISABLE=1'; return $null }
  $c = ReadJsonFile (Join-Path $PSScriptRoot 'config.json')
  if (-not $c) { $script:WHY = 'no valid config.json'; return $null }
  if ($c.Contains('enabled') -and $c['enabled'] -eq $false) { $script:WHY = 'opted out (enabled=false)'; return $null }
  $name = Clean ([string]$c['public_name']) 60
  $projId = [string]$c['project_id']
  if (-not $name -or $projId -notmatch '^[a-z0-9][a-z0-9-]{1,39}$') { $script:WHY = 'config.json needs public_name and project_id (run the installer)'; return $null }
  $repo = [string]$c['tracker_repo']
  if ($repo -notmatch '^[A-Za-z0-9_.\-]+/[A-Za-z0-9_.\-]+$') { $repo = 'crosenlund79/GameDevTracker' }
  $lc = [string]$c['lifecycle']
  if (@('active', 'paused', 'released', 'archived') -notcontains $lc) { $lc = 'active' }
  $inst = ReadJsonFile (Join-Path $PSScriptRoot 'install.json')
  $commit = $null
  if ($inst -and ([string]$inst['source_commit'] -match '^[0-9a-f]{40}$')) { $commit = [string]$inst['source_commit'] }
  $m = Slug $env:FROGBOX_MACHINE
  if ($m.Length -gt 40) { $m = $m.Substring(0, 40) }
  $flat = $m -replace '-', ''
  if (@('shadow', 'shadowpc') -contains $flat) { $m = 'shadow' }
  if (@('web', 'claudeweb', 'claudecodeweb') -contains $flat) { $m = 'web' }
  if (-not $m -and $env:CLAUDE_CODE_REMOTE -eq 'true') { $m = 'web' }
  if (-not $m) { $m = 'unknown' }
  return @{ project = $name; project_id = $projId; repo = $repo; owner = $repo.Split('/')[0]; lifecycle = $lc
    test = ($c['test'] -eq $true); commit = $commit; machine = $m }
}

function Paths([string]$sid) {
  $d = Join-Path $SDIR 'sessions'
  return @{ state = Join-Path $d "$sid.json"; lock = Join-Path $d "$sid.lock"; pub = Join-Path $d "$sid.pub.json" }
}

# ---------------------------------------------------------------- records

function OpPublic($s) {
  if (-not $s.operation) { return $null }
  return [ordered]@{ kind = $s.operation.kind; dry_run = [bool]$s.operation.dry_run; started_at = $s.operation.started_at }
}
function Core($s) {
  return ToJson ([ordered]@{ project_id = $s.project_id; project = $s.project; machine = $s.machine; session_id = $s.session_id
    activity = $s.activity; operation = (OpPublic $s); last_result = $s.last_result; completed_at = $s.completed_at
    started_at = $s.started_at; ended_at = $s.ended_at; gdt_commit = $s.gdt_commit })
}
function PublicRecord($s) {
  # The ONLY session fields ever published. Keep in sync with schema/session.v2.schema.json.
  return [ordered]@{
    schema = $S_SESSION; gdt_version = $GDT_VERSION; gdt_commit = $s.gdt_commit
    project_id = $s.project_id; project = $s.project; machine = $s.machine; session_id = $s.session_id
    activity = $s.activity; operation = (OpPublic $s); last_result = $s.last_result; completed_at = $s.completed_at
    started_at = $s.started_at; updated_at = $s.updated_at; last_heartbeat = $s.last_heartbeat; ended_at = $s.ended_at
    seq = [int]$s.seq
  }
}

function WriteEvents([string]$sid, $list) {
  # One outbox file per event: the durable, deduplicated history queue.
  foreach ($e in @($list)) {
    if (-not $e) { continue }
    $id = [DateTime]::UtcNow.ToString('yyyyMMddHHmmss') + '-' + (Rnd)
    $sidv = $null; if ($sid) { $sidv = $sid }
    $ev = [ordered]@{ schema = $S_EVENT; event_id = $id; type = $e.type; project_id = $CFG.project_id; machine = $CFG.machine
      session_id = $sidv; at = (NowUtc); gdt_version = $GDT_VERSION; gdt_commit = $CFG.commit }
    foreach ($k in @($e.Keys)) { if ($k -ne 'type') { $ev[$k] = $e[$k] } }
    $entry = [ordered]@{ repo = $CFG.repo; state = 'pending'; posted = $false
      project = [ordered]@{ project_id = $CFG.project_id; project = $CFG.project; lifecycle = $CFG.lifecycle; test = [bool]$CFG.test }
      event = $ev }
    $name = ('{0:D20}' -f [DateTime]::UtcNow.Ticks) + "-$id.json"
    WriteJsonFile (Join-Path (Join-Path $SDIR 'outbox') $name) $entry
  }
}
function ResultEvent($kind, $res, $started, $code) {
  return [ordered]@{ type = 'result'; result = [ordered]@{ kind = $kind; result = $res; started_at = $started; finished_at = (NowUtc); exit_code = $code } }
}

# Apply $mutator (scriptblock receiving the state and an event list) under the state lock.
# Returns $true when the published record changed (seq bumped). Emitted events are queued in the same step.
# Locals use a __ prefix because mutator scriptblocks see caller variables via dynamic scope.
function UpdateState([string]$__sid, [scriptblock]$__mut) {
  $__p = Paths $__sid
  $__lock = TakeLock $__p.lock 3000
  try {
    $__s = ReadJsonFile $__p.state
    $__new = $false; $__t = NowUtc
    if (-not $__s) {
      $__new = $true
      $__s = [ordered]@{ session_id = $__sid; activity = 'idle'; operation = $null; last_result = $null; completed_at = $null
        started_at = $__t; updated_at = $__t; last_heartbeat = $__t; ended_at = $null; seq = 0; last_activity = $__t; hb_token = $null; hb_pid = $null }
    }
    $__old = ToJson $__s
    $__s.project = $CFG.project; $__s.project_id = $CFG.project_id; $__s.machine = $CFG.machine; $__s.repo = $CFG.repo; $__s.gdt_commit = $CFG.commit
    $__c0 = Core $__s; $__hb0 = $__s.last_heartbeat
    $__emit = New-Object Collections.ArrayList
    if ($__s.operation -and -not (ProcAlive $__s.operation.pid)) {
      # The wrapper died without recording an outcome: settle it honestly.
      $__r = 'aborted'; if ($__s.operation.dry_run) { $__r = 'dry_run' }
      [void]$__emit.Add((ResultEvent $__s.operation.kind $__r $__s.operation.started_at $null))
      $__s.last_result = [ordered]@{ kind = $__s.operation.kind; result = $__r; finished_at = $__t }
      $__s.operation = $null
    }
    & $__mut $__s $__emit $__new
    $__ch = $__new -or ((Core $__s) -ne $__c0)
    $__hbch = ($__s.last_heartbeat -ne $__hb0)
    if ($__ch) { $__s.updated_at = $__t; $__s.last_heartbeat = $__t }
    if ($__ch -or $__hbch) { $__s.seq = [int]$__s.seq + 1 }
    if ((ToJson $__s) -ne $__old) { WriteJsonFile $__p.state $__s }
    WriteEvents $__sid $__emit
    return ($__ch -or $__hbch)
  } finally { DropLock $__lock $__p.lock }
}

function StateOf([string]$sid) { return ReadJsonFile (Paths $sid).state }

function Spawn([string[]]$argv) {
  # Start a detached, hidden copy of this script. No inherited stdio, so the hook returns at once.
  $exe = (Get-Process -Id $PID).Path
  $all = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath) + $argv
  $quoted = ($all | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
  if ($IsWin) { $pr = Start-Process -FilePath $exe -ArgumentList $quoted -WindowStyle Hidden -PassThru }
  else {
    $pr = Start-Process -FilePath $exe -ArgumentList $quoted -PassThru -RedirectStandardInput '/dev/null' `
      -RedirectStandardOutput (Join-Path $SDIR 'spawn.out') -RedirectStandardError (Join-Path $SDIR 'spawn.err')
  }
  return $pr.Id
}

function NeedsWorker($s) { return ($s -and (($s.activity -eq 'working') -or ($s.operation -and (ProcAlive $s.operation.pid)))) }

function AfterChange([string]$sid) {
  if ($sid) {
    $s = StateOf $sid
    if ((NeedsWorker $s) -and -not (ProcAlive $s.hb_pid)) {
      $tok = Rnd
      $null = UpdateState $sid { param($x) $x.hb_token = $tok; $x.hb_pid = $null }
      $null = Spawn @('heartbeat', $sid, $tok)
    }
  }
  $null = Spawn @('flush')
}

# ---------------------------------------------------------------- GitHub

$script:Uncertain = $false
function Gh([string]$method, [string]$path, $body) {
  # Throws on failure. Sets $script:Uncertain when a write may have been applied (timeout, reset, 5xx).
  $script:Uncertain = $false
  $h = @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28'; 'User-Agent' = "frogbox-gdt/$GDT_VERSION" }
  if ($env:FROGBOX_TRACKER_TOKEN) { $h.Authorization = "Bearer $($env:FROGBOX_TRACKER_TOKEN)" }
  elseif ($env:CLAUDE_CODE_REMOTE -ne 'true' -and -not $env:GDT_API_URL) { throw 'FROGBOX_TRACKER_TOKEN not set; not publishing' }
  # Without a token, in Claude Code on the web, the session's GitHub proxy supplies the credential (best effort).
  if ($env:GDT_PUBLISH -eq 'dry-run') {
    $line = "$(NowUtc) $method $path`n"; if ($null -ne $body) { $line += (ToJson $body) + "`n" }
    [IO.File]::AppendAllText((Join-Path $SDIR 'publish-dryrun.log'), $line)
    if ($method -eq 'POST') { return [pscustomobject]@{ number = 0; id = 0 } }
    if ($method -eq 'GET') { return ,@() }
    return $null
  }
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
  $a = @{ Method = $method; Uri = "$API$path"; Headers = $h; TimeoutSec = $HTTP_TIMEOUT }
  if ($null -ne $body) { $a.Body = $Utf8.GetBytes((ToJson $body)); $a.ContentType = 'application/json; charset=utf-8' }
  try { return Invoke-RestMethod @a }
  catch {
    $code = 0
    try { $code = [int]$_.Exception.Response.StatusCode } catch {}
    if ($code -lt 400 -or $code -ge 500) { $script:Uncertain = $true }
    $q = $path; $i = $q.IndexOf('?'); if ($i -ge 0) { $q = $q.Substring(0, $i) }
    throw "GitHub $method $q failed (HTTP $code)"
  }
}

function GhList([string]$path) {
  # GET a JSON array as a flat object[]. Invoke-RestMethod can hand back the whole array as one pipeline item,
  # which would make per-item filters and page counts silently wrong.
  $out = New-Object Collections.ArrayList
  foreach ($x in @(Gh 'GET' $path $null)) {
    if ($x -is [array]) { foreach ($y in $x) { if ($null -ne $y) { [void]$out.Add($y) } } }
    elseif ($null -ne $x) { [void]$out.Add($x) }
  }
  return , ($out.ToArray())
}

function FindIssue([string]$labels, [string]$sid) {
  # Lowest-numbered owner-created GDT issue with these labels (and this session id). Throws if the lookup fails.
  $rx = $null; if ($sid) { $rx = '"session_id"\s*:\s*"' + [Regex]::Escape($sid) + '"' }
  for ($pg = 1; $pg -le 10; $pg++) {   # oldest first, so the first page with a match holds the lowest number
    $list = GhList "/repos/$($CFG.repo)/issues?labels=$labels&state=all&creator=$($CFG.owner)&per_page=100&page=$pg&sort=created&direction=asc"
    $best = $null
    foreach ($i in $list) {
      if (-not $i -or $i.user.login -ne $CFG.owner -or -not ([string]$i.body).Contains('<!-- frogbox-gdt:')) { continue }
      if ($rx -and -not ([string]$i.body -match $rx)) { continue }
      if ($null -eq $best -or [int]$i.number -lt $best) { $best = [int]$i.number }
    }
    if ($null -ne $best -or $list.Count -lt 100) { return $best }
  }
  return $null
}

function SessionPayload($s) {
  $short = $s.session_id; if ($short.Length -gt 8) { $short = $short.Substring(0, 8) }
  $closed = ($s.activity -eq 'ended')
  $op = ''; if ($s.operation) { $op = " ($($s.operation.kind) running)" }
  $labels = @('gdt-session', "gdt-activity:$($s.activity)", "gdt-project:$($s.project_id)")
  if ($CFG.test) { $labels += 'gdt-test' }
  $body = "<!-- frogbox-gdt:session:v2 -->`n**$($s.activity)**$op - $($s.project) on $($s.machine)`n`n" + '```json' + "`n" + (ToJson (PublicRecord $s)) + "`n" + '```' + "`n`n<sub>Machine-generated by FrogBox GameDevTracker $GDT_VERSION. Do not edit.</sub>`n"
  $st = 'open'; if ($closed) { $st = 'closed' }
  return [ordered]@{ title = "[GDT] $($s.project) | $($s.machine) | $short"; body = $body; labels = $labels; state = $st }
}

function PublishSession([string]$sid) {
  $p = Paths $sid
  for ($i = 0; $i -lt 5; $i++) {
    $s = ReadJsonFile $p.state
    if (-not $s) { return }
    $pub = ReadJsonFile $p.pub
    if (-not $pub -or $pub.repo -ne $CFG.repo) { $pub = [ordered]@{ issue = $null; seq = 0; repo = $CFG.repo } }
    if ([int]$s.seq -le [int]$pub.seq) { return }
    $pl = SessionPayload $s
    if (-not $pub.issue) { $pub.issue = FindIssue "gdt-session,gdt-project:$($CFG.project_id)" $sid }   # never create blind
    if (-not $pub.issue) {
      $created = Gh 'POST' "/repos/$($CFG.repo)/issues" ([ordered]@{ title = $pl.title; body = $pl.body; labels = $pl.labels })
      $pub.issue = [int]$created.number
      Log "created session issue #$($pub.issue)"
      if ($pl.state -eq 'closed') { $null = Gh 'PATCH' "/repos/$($CFG.repo)/issues/$($pub.issue)" $pl }
    } else { $null = Gh 'PATCH' "/repos/$($CFG.repo)/issues/$($pub.issue)" $pl }
    $pub.seq = [int]$s.seq
    WriteJsonFile $p.pub $pub
  }
}

function ProjectBody($r, [bool]$test) {
  $labels = @('gdt-project-record', "gdt-project:$($r.project_id)"); if ($test) { $labels += 'gdt-test' }
  $body = "<!-- frogbox-gdt:project:v2 -->`nProject record and event history for **$($r.project)**. Each comment is one event.`n`n" + '```json' + "`n" + (ToJson $r) + "`n" + '```' + "`n`n<sub>Machine-generated by FrogBox GameDevTracker $GDT_VERSION. Do not edit.</sub>`n"
  return [ordered]@{ title = "[GDT project] $($r.project)"; body = $body; labels = $labels }
}

function ProjectIssue($pj) {
  $cache = Join-Path (Join-Path $SDIR 'projects') "$($pj.project_id).json"
  $c = ReadJsonFile $cache
  if ($c -and $c.repo -eq $CFG.repo -and $c.issue) { return [int]$c.issue }
  $n = FindIssue "gdt-project-record,gdt-project:$($pj.project_id)" $null
  if (-not $n) {
    $r = [ordered]@{ schema = $S_PROJECT; project_id = $pj.project_id; project = $pj.project; lifecycle = $pj.lifecycle
      latest_results = [ordered]@{ build = $null; check = $null; test = $null }; updated_at = (NowUtc); gdt_version = $GDT_VERSION }
    $created = Gh 'POST' "/repos/$($CFG.repo)/issues" (ProjectBody $r ([bool]$pj.test))
    $n = [int]$created.number
    Log "created project issue #$n"
  }
  WriteJsonFile $cache ([ordered]@{ issue = $n; repo = $CFG.repo })
  return $n
}

function ResultCandidate($e, [string]$projectId) {
  # A verified (succeeded/failed) result event as a latest_results entry, or $null.
  if (-not ($e -is [Collections.IDictionary]) -or $e.type -ne 'result' -or $e.project_id -ne $projectId -or -not ($e.result -is [Collections.IDictionary])) { return $null }
  $r = $e.result
  if (@('build', 'check', 'test') -notcontains $r.kind -or @('succeeded', 'failed') -notcontains $r.result -or -not ($r.finished_at -is [string]) -or -not ($e.event_id -is [string])) { return $null }
  return [ordered]@{ kind = $r.kind; e = [ordered]@{ result = $r.result; finished_at = $r.finished_at; session_id = $e.session_id; machine = $e.machine; event_id = $e.event_id } }
}
function IsNewer($a, $b) {
  # $true if entry $b sorts after entry $a by (finished_at, event_id), ordinal like jq.
  if (-not $b) { return $false }
  if (-not $a) { return $true }
  $c = [string]::CompareOrdinal([string]$b.finished_at, [string]$a.finished_at)
  if ($c -ne 0) { return ($c -gt 0) }
  return ([string]::CompareOrdinal([string]$b.event_id, [string]$a.event_id) -gt 0)
}

function MergeProject([int]$issue, $entry, [bool]$full) {
  # Reconcile the project record, a recoverable cache of the event history (DESIGN.md section 12). Each kind
  # independently gets the newest (finished_at, event_id) succeeded/failed result among the record, this event and
  # the history comments since the record's updated_at minus 10 minutes (all of them when $full). After a write it
  # waits briefly and reconciles again, so a concurrent writer can't erase it.
  if ($entry) { $pj = $entry.project }
  else { $pj = [ordered]@{ project_id = $CFG.project_id; project = $CFG.project; lifecycle = $CFG.lifecycle; test = [bool]$CFG.test } }
  for ($try = 0; $try -lt 3; $try++) {
    $cur = Gh 'GET' "/repos/$($CFG.repo)/issues/$issue" $null
    $o = JsonBlock $cur.body
    if (-not ($o -is [Collections.IDictionary])) { $o = [ordered]@{} }
    $since = ''
    if (-not $full -and $o.updated_at) {
      $t = ParseUtc ([string]$o.updated_at)
      $srv = ParseUtc ([string](ToHash $cur.updated_at))
      if ($srv -gt [DateTime]::MinValue -and $srv -lt $t) { $t = $srv }   # a fast writer clock can't skip comments
      $since = '&since=' + $t.AddMinutes(-10).ToString('yyyy-MM-ddTHH:mm:ssZ')
    }
    $cands = New-Object Collections.ArrayList
    for ($pg = 1; $pg -le 100; $pg++) {
      $list = GhList "/repos/$($CFG.repo)/issues/$issue/comments?per_page=100&page=$pg$since"
      foreach ($c in $list) {
        if (-not $c -or $c.user.login -ne $CFG.owner -or -not ([string]$c.body).Contains('<!-- frogbox-gdt:event:v2 -->')) { continue }
        $x = ResultCandidate (JsonBlock $c.body) $pj.project_id
        if ($x) { [void]$cands.Add($x) }
      }
      if ($list.Count -lt 100) { break }
      if ($pg -eq 100) { Log 'reconcile: history read stopped at 10000 comments' }
    }
    if ($entry) { $x = ResultCandidate $entry.event $pj.project_id; if ($x) { [void]$cands.Add($x) } }
    $lr = [ordered]@{ build = $null; check = $null; test = $null }
    if ($o.latest_results -is [Collections.IDictionary]) {
      foreach ($k in @('build', 'check', 'test')) {
        $v = $null; if ($o.latest_results.Contains($k)) { $v = $o.latest_results[$k] }
        if ($v -is [Collections.IDictionary] -and $v.finished_at -is [string] -and @('succeeded', 'failed') -contains $v.result) { $lr[$k] = $v }
      }
    }
    foreach ($c in $cands) { if (IsNewer $lr[$c.kind] $c.e) { $lr[$c.kind] = $c.e } }
    $upd = $o.updated_at; if (-not $upd) { $upd = NowUtc }
    $r = [ordered]@{ schema = $S_PROJECT; project_id = $pj.project_id; project = $pj.project; lifecycle = $pj.lifecycle
      latest_results = $lr; updated_at = $upd; gdt_version = $GDT_VERSION }
    $oc = [ordered]@{}; foreach ($k in @($o.Keys)) { if ($k -ne 'updated_at') { $oc[$k] = $o[$k] } }
    $nc = [ordered]@{}; foreach ($k in @($r.Keys)) { if ($k -ne 'updated_at') { $nc[$k] = $r[$k] } }
    if ((ToJson $nc) -eq (ToJson $oc)) { return }
    $r.updated_at = NowUtc
    $null = Gh 'PATCH' "/repos/$($CFG.repo)/issues/$issue" (ProjectBody $r ([bool]$pj.test))
    Start-Sleep -Milliseconds (Get-Random -Minimum 1000 -Maximum 3000)   # then verify: re-read and repair what a concurrent writer overwrote
  }
}

function CommentExists([int]$issue, [string]$eventId, [string]$since) {
  $rx = '"event_id"\s*:\s*"' + [Regex]::Escape($eventId) + '"'
  for ($pg = 1; $pg -le 10; $pg++) {
    $list = GhList "/repos/$($CFG.repo)/issues/$issue/comments?since=$since&per_page=100&page=$pg"
    foreach ($c in $list) { if ($c -and $c.user.login -eq $CFG.owner -and ([string]$c.body -match $rx)) { return $true } }
    if ($list.Count -lt 100) { return $false }
  }
  return $false
}

function PublishEvent([string]$file) {
  $e = ReadJsonFile $file
  if (-not $e) { return }
  if ($e.repo -ne $CFG.repo) { Log "outbox: repo changed, dropping $([IO.Path]::GetFileName($file))"; Remove-Item -LiteralPath $file -Force; return }
  $issue = ProjectIssue $e.project
  $id = $e.event.event_id
  if (-not $e.posted -and $e.state -eq 'uncertain') {
    # An earlier POST may have landed: look before posting again.
    $since = (ParseUtc $e.event.at).AddMinutes(-10).ToString('yyyy-MM-ddTHH:mm:ssZ')
    if (CommentExists $issue $id $since) { $e.posted = $true; Log "event $id already posted" }
  }
  if (-not $e.posted) {
    $head = '`' + $e.event.type + '`'
    if ($e.event.result) { $head += " $($e.event.result.kind): **$($e.event.result.result)**" }
    $body = "<!-- frogbox-gdt:event:v2 -->`n$head`n`n" + '```json' + "`n" + (ToJson $e.event) + "`n" + '```' + "`n"
    try { $null = Gh 'POST' "/repos/$($CFG.repo)/issues/$issue/comments" ([ordered]@{ body = $body }) }
    catch { if ($script:Uncertain) { $e.state = 'uncertain'; WriteJsonFile $file $e }; throw }
    $e.posted = $true
  }
  WriteJsonFile $file $e
  MergeProject $issue $e
  Remove-Item -LiteralPath $file -Force
}

function Flush {
  # Publish everything pending on this machine. One publisher at a time; others leave a mark and exit.
  $dirty = Join-Path $SDIR 'flush.dirty'
  [IO.File]::WriteAllText($dirty, '')
  $lp = Join-Path $SDIR 'publish.lock'
  $lock = TakeLock $lp 0
  if (-not $lock) { return }
  try {
    for ($n = 0; $n -lt 10; $n++) {
      Remove-Item -LiteralPath $dirty -Force -ErrorAction SilentlyContinue
      $sd = Join-Path $SDIR 'sessions'
      Get-ChildItem -Path $sd -Filter '*.json' | Where-Object { $_.Name -notlike '*.pub.json' -and $_.LastWriteTimeUtc -gt [DateTime]::UtcNow.AddDays(-7) } | ForEach-Object {
        if (ValidSid $_.BaseName) { PublishSession $_.BaseName }
      }
      Get-ChildItem -Path (Join-Path $SDIR 'outbox') -Filter '*.json' | Sort-Object Name | ForEach-Object { PublishEvent $_.FullName }
      if (-not (Test-Path -LiteralPath $dirty)) { break }
    }
  } catch { Log "flush: $($_.Exception.Message)" }
  finally { DropLock $lock $lp }
}

# ---------------------------------------------------------------- heartbeat worker (never creates events)

function HeartbeatWorker([string]$sid, [string]$tok) {
  $born = [DateTime]::UtcNow
  $null = UpdateState $sid { param($x) if ($x.hb_token -eq $tok) { $x.hb_pid = $PID } }
  while ($true) {
    Start-Sleep -Seconds $HB
    $s = StateOf $sid
    if (-not $s -or $s.hb_token -ne $tok) { Log 'heartbeat: superseded'; return }
    if (([DateTime]::UtcNow - $born).TotalHours -gt $WORKER_MAX_HOURS) { Log 'heartbeat: max lifetime'; break }
    if (-not ($s.operation -and (ProcAlive $s.operation.pid))) {
      if ($s.activity -ne 'working') { if (UpdateState $sid { param($x) }) { Flush }; break }   # also settles a dead operation
      if (([DateTime]::UtcNow - (ParseUtc $s.last_activity)).TotalMinutes -gt $IDLE_STOP_MINUTES) { Log 'heartbeat: no activity'; break }
    }
    if (UpdateState $sid { param($x) if ($x.hb_token -eq $tok -and $x.activity -ne 'ended') { $x.last_heartbeat = NowUtc } }) { Flush }
  }
  $null = UpdateState $sid { param($x) if ($x.hb_token -eq $tok) { $x.hb_pid = $null; $x.hb_token = $null } }
}

# ---------------------------------------------------------------- hooks

function Hook([string]$evt) {
  $raw = ''
  try { $raw = [Console]::In.ReadToEnd() } catch {}
  $in = $null
  try { if ($raw) { $in = ToHash ($raw | ConvertFrom-Json) } } catch {}
  if (-not $in) { $in = @{} }
  $sid = [string]$in['session_id']
  if (-not (ValidSid $sid)) { Log "hook $evt : missing/invalid session_id"; return }
  $now = NowUtc
  $src = [string]$in['source']; $agent = [string]$in['agent_id']
  $reason = [string]$in['reason']; if ($reason -notmatch '^[a-z_]{1,40}$') { $reason = 'other' }
  $m = $null
  switch ($evt) {
    'SessionStart' {
      if ($env:CLAUDE_ENV_FILE) { try { [IO.File]::AppendAllText($env:CLAUDE_ENV_FILE, "export GDT_SESSION_ID=$sid`n") } catch {} }
      $m = { param($x, $em, $isNew)
        $x.last_activity = $now
        if ($isNew -or $x.activity -eq 'ended' -or $src -eq 'startup' -or $src -eq 'fork') {
          $sv = $null; if ($src) { $sv = $src }
          [void]$em.Add([ordered]@{ type = 'session_started'; source = $sv })
        }
        if ($x.activity -eq 'ended') { $x.ended_at = $null }
        if (-not ($src -eq 'compact' -and $x.activity -ne 'ended')) { $x.activity = 'idle' }
      }
    }
    'UserPromptSubmit' { $m = { param($x) $x.last_activity = $now; $x.activity = 'working'; $x.ended_at = $null } }
    'PreToolUse' { $m = { param($x) $x.last_activity = $now; if ($x.activity -ne 'ended') { $x.activity = 'waiting_for_input' } } }  # matcher: AskUserQuestion
    { @('PostToolUse', 'PostToolUseFailure') -contains $_ } {
      # Async: may land after Stop, so it can only resume from waiting_for_input.
      $m = { param($x)
        $x.last_activity = $now
        if ($x.activity -eq 'waiting_for_input' -and -not $agent) { $x.activity = 'working' }
        elseif ($x.activity -eq 'working' -and ([DateTime]::UtcNow - (ParseUtc $x.last_heartbeat)).TotalSeconds -gt $HB) { $x.last_heartbeat = $now }
      }
    }
    'Notification' {
      $t = [string]$in['notification_type']
      if (@('permission_prompt', 'elicitation_dialog', 'elicitation_url_dialog', 'agent_needs_input') -notcontains $t) { return }
      $m = { param($x) if ($x.activity -eq 'working') { $x.activity = 'waiting_for_input' } }
    }
    { @('Stop', 'StopFailure') -contains $_ } {
      $m = { param($x) $x.last_activity = $now; if (@('working', 'waiting_for_input') -contains $x.activity) { $x.activity = 'idle' } }
    }
    'Interrupt' { $m = { param($x) if (@('working', 'waiting_for_input') -contains $x.activity) { $x.activity = 'interrupted' } } }
    'SessionEnd' {
      $m = { param($x, $em) if ($x.activity -ne 'ended') { $x.activity = 'ended'; $x.ended_at = $now; [void]$em.Add([ordered]@{ type = 'session_ended'; reason = $reason }) } }
    }
    default { return }
  }
  if ($evt -ne 'SessionStart') {
    # First sight outside SessionStart (e.g. the session that installed GDT): its start is still recorded.
    $hookInner = $m
    $m = { param($x, $em, $isNew)
      if ($isNew) { [void]$em.Add([ordered]@{ type = 'session_started'; source = 'first_seen' }) }
      & $hookInner $x $em $isNew
    }
  }
  $changed = UpdateState $sid $m
  if ($evt -eq 'SessionEnd') { $null = Spawn @('flush'); return }   # minimal path at exit
  if ($changed) { AfterChange $sid; return }
  if ($evt -eq 'SessionStart') { $null = Spawn @('flush') }        # retry anything left unpublished
}

# ---------------------------------------------------------------- commands

$O = @{ kind = 'build'; result = ''; session = ''; ref = ''; dry = $false; argv = @() }
function ParseOpts([string[]]$a) {
  $i = 0
  while ($i -lt $a.Count) {
    switch -Exact ($a[$i]) {
      '--kind' { $O.kind = $a[$i + 1]; $i += 2; continue }
      '--result' { $O.result = $a[$i + 1]; $i += 2; continue }
      '--session' { $O.session = $a[$i + 1]; $i += 2; continue }
      '--ref' { $O.ref = $a[$i + 1]; $i += 2; continue }
      '--dry-run' { $O.dry = $true; $i += 1; continue }
      '--' { $O.argv = @($a | Select-Object -Skip ($i + 1)); return }
      default { $O.argv = @($a | Select-Object -Skip $i); return }
    }
  }
}
function ResolveSid {
  # Only an explicit identity counts (--session, else GDT_SESSION_ID from CLAUDE_ENV_FILE). Never guessed.
  $s = $O.session; if (-not $s) { $s = $env:GDT_SESSION_ID }
  if (ValidSid $s) { return $s }
  return $null
}
function HasState([string]$sid) { return ($sid -and (Test-Path -LiteralPath (Paths $sid).state)) }

function RecordResult([string]$sid, [string]$kind, [string]$res, $started, $code) {
  if (HasState $sid) {
    $me = $PID
    $null = UpdateState $sid { param($x, $em)
      $x.last_activity = NowUtc
      [void]$em.Add((ResultEvent $kind $res $started $code))
      $x.last_result = [ordered]@{ kind = $kind; result = $res; finished_at = (NowUtc) }
      if ($x.operation -and [string]$x.operation.pid -eq [string]$me) { $x.operation = $null }
    }
    AfterChange $sid
  } else {
    # Identity unknown or no local session: project-level history only.
    if (-not $sid) { Log "result $kind/$res recorded without a session (no session identity)" }
    WriteEvents $sid @((ResultEvent $kind $res $started $code))
    $null = Spawn @('flush')
  }
}

$CFG = LoadConfig
if (-not $CFG) {
  if (@('run', 'build', 'check', 'test') -notcontains $Command) {
    if (@('show', 'version') -contains $Command) { Write-Host "gdt $GDT_VERSION : reporting disabled ($WHY)" }
    exit 0
  }
} else {
  foreach ($d in @('sessions', 'outbox', 'projects')) { $p = Join-Path $SDIR $d; if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null } }
}

switch ($Command) {
  'hook' { try { Hook ($Rest | Select-Object -First 1) } catch { Log "hook error: $($_.Exception.Message)" }; exit 0 }
  'flush' { try { Flush } catch { Log "flush error: $($_.Exception.Message)" }; exit 0 }
  'heartbeat' { try { HeartbeatWorker $Rest[0] $Rest[1] } catch { Log "heartbeat error: $($_.Exception.Message)" }; exit 0 }
  { @('run', 'build', 'check', 'test') -contains $_ } {
    if ($Command -ne 'run') { $O.kind = $Command }
    ParseOpts $Rest
    if (@('build', 'check', 'test') -notcontains $O.kind) { Write-Host 'gdt: --kind must be build, check or test'; exit 2 }
    $argv = @($O.argv | Where-Object { $null -ne $_ })
    if ($argv.Count -eq 0) { Write-Host "gdt: $Command requires a command after --"; exit 2 }
    foreach ($a in $argv) { if ($a -match '^-{1,2}dry-?run$') { $O.dry = $true } }   # a dry run can never become a real result
    $sid = $null; $started = NowUtc
    if ($CFG) {
      try {
        $sid = ResolveSid
        if (HasState $sid) {
          $me = $PID; $k = $O.kind; $dr = [bool]$O.dry
          if (UpdateState $sid { param($x) $x.last_activity = NowUtc; $x.operation = [ordered]@{ kind = $k; dry_run = $dr; started_at = (NowUtc); pid = $me } }) { AfterChange $sid }
        }
      } catch { Log "run start: $($_.Exception.Message)" }
    }
    $exe = $argv[0]; $bargs = @($argv | Select-Object -Skip 1)
    $code = 1; $notStarted = $false
    $ErrorActionPreference = 'Continue'   # the wrapped command's own errors must not be turned into terminating ones
    try { & $exe @bargs; $code = $LASTEXITCODE; if ($null -eq $code) { if ($?) { $code = 0 } else { $code = 1 } } }
    catch { Write-Host "gdt: command failed to start: $($_.Exception.Message)"; $code = 127; $notStarted = $true }
    $ErrorActionPreference = 'Stop'
    if ($CFG) {
      try {
        if ($O.dry) { $r = 'dry_run' } elseif ($code -eq 0) { $r = 'succeeded' } elseif ($notStarted -or @(3, 126, 127) -contains $code) { $r = 'not_run' }
        elseif (@(130, 137, 143, -1073741510, 3221225786) -contains $code) { $r = 'aborted' }   # interrupted (Ctrl+C, killed): no verified outcome
        else { $r = 'failed' }
        RecordResult $sid $O.kind $r $started ([int]$code)
      } catch { Log "run end: $($_.Exception.Message)" }
    }
    exit $code
  }
  'result' {
    try {
      ParseOpts $Rest
      if (@('build', 'check', 'test') -notcontains $O.kind -or @('succeeded', 'failed', 'not_run') -notcontains $O.result) {
        Write-Host 'gdt: result --kind build|check|test --result succeeded|failed|not_run'; exit 0
      }
      $r = $O.result; if ($O.dry) { $r = 'dry_run' }
      RecordResult (ResolveSid) $O.kind $r $null $null
      Write-Host "gdt: $($O.kind) $r"
    } catch { Log "result error: $($_.Exception.Message)" }
    exit 0
  }
  { @('commission', 'set') -contains $_ } {
    try {
      if (($Rest | Select-Object -First 1) -ne 'completed') { Write-Host 'gdt: usage: commission completed [--ref M002]'; exit 0 }
      ParseOpts @($Rest | Select-Object -Skip 1)
      $ref = $null; if ($O.ref -cmatch '^[A-Z]{1,4}[0-9]{1,4}$') { $ref = $O.ref }
      $sid = ResolveSid
      if (-not (HasState $sid)) { Write-Host 'gdt: no known session (GDT_SESSION_ID or --session); not recorded'; Log 'commission: no session identity'; exit 0 }
      $null = UpdateState $sid { param($x, $em) $x.last_activity = NowUtc; $x.completed_at = NowUtc; [void]$em.Add([ordered]@{ type = 'commission_completed'; ref = $ref }) }
      AfterChange $sid
      Write-Host 'gdt: commission completed'
    } catch { Log "commission error: $($_.Exception.Message)" }
    exit 0
  }
  'show' {
    ParseOpts $Rest
    $sid = ResolveSid
    Write-Host "gdt $GDT_VERSION, project $($CFG.project_id), machine $($CFG.machine), commit $($CFG.commit)"
    $auth = 'none (not publishing)'
    if ($env:FROGBOX_TRACKER_TOKEN) { $auth = 'token' } elseif ($env:CLAUDE_CODE_REMOTE -eq 'true') { $auth = 'web proxy (best effort)' }
    Write-Host "auth: $auth"
    Write-Host "pending events: $(@(Get-ChildItem -Path (Join-Path $SDIR 'outbox') -Filter '*.json').Count)"
    if (HasState $sid) {
      PublicRecord (StateOf $sid) | ConvertTo-Json -Depth 8
      $pub = ReadJsonFile (Paths $sid).pub
      if ($pub) { Write-Host "published: issue #$($pub.issue) seq $($pub.seq)" }
    } else { Write-Host 'session: unknown (set by hooks via GDT_SESSION_ID)' }
    exit 0
  }
  'reconcile' {
    try {
      $pj = [ordered]@{ project_id = $CFG.project_id; project = $CFG.project; lifecycle = $CFG.lifecycle; test = [bool]$CFG.test }
      MergeProject (ProjectIssue $pj) $null $true
      Write-Host 'gdt: project record reconciled from history'
    } catch { Log "reconcile: $($_.Exception.Message)"; Write-Host 'gdt: tracker not reachable; nothing changed' }
    exit 0
  }
  'version' { Write-Host $GDT_VERSION; exit 0 }
  default { Write-Host "FrogBox GDT $GDT_VERSION. Commands: hook <Event> | run --kind K [--dry-run] -- <cmd> | build|check|test -- <cmd> | result --kind K --result R | commission completed [--ref M002] | reconcile | show | version"; exit 0 }
}
