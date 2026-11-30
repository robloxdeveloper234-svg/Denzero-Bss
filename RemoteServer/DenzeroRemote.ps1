<#
.SYNOPSIS
    DenzeroRemote: local relay between the Denzero script and the browser dashboard.

.DESCRIPTION
    Serves the dashboard at http://localhost:<Port>/ and the signed JSON API described in
    README.md. Listens on localhost only. Windows PowerShell 5.1, no extra installs.

    The API key is generated on first run and stored in %APPDATA%\DenzeroRemote\apikey.txt,
    readable only by your Windows account. It is never printed; use -CopyKey to put it on
    the clipboard.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\DenzeroRemote.ps1 -CopyKey
#>
param(
    [ValidateRange(1024, 65535)]
    [int]$Port = 8787,
    [switch]$CopyKey,
    [switch]$NewKey
)


$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------------------
$ClockSkewSeconds = 60       # signed requests older/newer than this are refused
$NonceLifetimeSeconds = 180  # nonces are remembered at least as long as the skew window
$MaxBodyBytes = 65536
$AgentOfflineSeconds = 10    # no sync for this long = agent offline
$CommandTtlSeconds = 60      # a command not picked up by the agent within this expires
$ResultTimeoutSeconds = 120  # a delivered command with no result by then has failed
$MaxCommands = 200

$CommandTypes = @('start', 'stop', 'pause', 'resume', 'set_field', 'set_feature',
    'reevaluate_goals', 'convert_now', 'harvest_planters', 'run_goal')
$Features = @('AutoFarm', 'AutoProgression', 'AutoPlanters', 'AutoPlacePlanters', 'AutoToys',
    'AutoMobs', 'AutoQuests', 'QuestObjectives', 'ConvertHoney', 'CollectTokens',
    'FarmSprouts', 'FarmPuffshrooms', 'JumpFromMobs')
$AgentStatuses = @('queued', 'executed', 'failed', 'cancelled', 'rejected')
$FinalStatuses = @('executed', 'failed', 'cancelled', 'rejected', 'expired')

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$StaticFiles = @{
    '/'             = @{ Path = 'dashboard.html'; Type = 'text/html; charset=utf-8' }
    '/dashboard.js' = @{ Path = 'dashboard.js'; Type = 'application/javascript; charset=utf-8' }
}

# ---------------------------------------------------------------------------------------
# API key
# ---------------------------------------------------------------------------------------
$ConfigDir = Join-Path $env:APPDATA 'DenzeroRemote'
$KeyFile = Join-Path $ConfigDir 'apikey.txt'

function New-ApiKey {
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

if ($NewKey -or -not (Test-Path -LiteralPath $KeyFile)) {
    New-Item -ItemType Directory -Force -Path $ConfigDir | Out-Null
    [IO.File]::WriteAllText($KeyFile, (New-ApiKey), [Text.Encoding]::ASCII)
    # Only the current user may read it
    & icacls $KeyFile /inheritance:r /grant:r "$($env:USERDOMAIN)\$($env:USERNAME):(R,W)" | Out-Null
    Write-Host "A new API key was generated in $KeyFile"
}

$ApiKey = ([IO.File]::ReadAllText($KeyFile)).Trim()
if ($ApiKey.Length -lt 32) { throw "The API key in $KeyFile is too short. Run with -NewKey." }
$KeyBytes = [Text.Encoding]::UTF8.GetBytes($ApiKey)

if ($CopyKey) {
    Set-Clipboard -Value $ApiKey
    Write-Host 'API key copied to the clipboard.'
}

# ---------------------------------------------------------------------------------------
# State (single-threaded: requests are handled one at a time)
# ---------------------------------------------------------------------------------------
$Nonces = @{}
$Commands = New-Object System.Collections.ArrayList
$CommandIndex = @{}
$Agent = @{ LastSeen = 0; SessionId = $null; RawState = $null }

function Get-Now { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }

function Write-Log([string]$Message) {
    Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $Message)
}

# ---------------------------------------------------------------------------------------
# Crypto
# ---------------------------------------------------------------------------------------
function Get-Signature([string]$Message) {
    $hmac = New-Object Security.Cryptography.HMACSHA256 (, $KeyBytes)
    try { return [Convert]::ToBase64String($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($Message))) }
    finally { $hmac.Dispose() }
}

function Test-EqualConstantTime([string]$A, [string]$B) {
    $x = [Text.Encoding]::ASCII.GetBytes($A)
    $y = [Text.Encoding]::ASCII.GetBytes($B)
    $diff = $x.Length -bxor $y.Length
    for ($i = 0; $i -lt [Math]::Min($x.Length, $y.Length); $i++) { $diff = $diff -bor ($x[$i] -bxor $y[$i]) }
    return $diff -eq 0
}

# Returns $null when the request is authentic, otherwise a short reason
function Test-Request($Request, [string]$Body) {
    $timestamp = $Request.Headers['X-Denzero-Time']
    $nonce = $Request.Headers['X-Denzero-Nonce']
    $signature = $Request.Headers['X-Denzero-Signature']

    if (-not $timestamp -or $timestamp -notmatch '^\d{9,11}$') { return 'missing or bad timestamp' }
    if (-not $nonce -or $nonce -notmatch '^[A-Za-z0-9\-]{8,64}$') { return 'missing or bad nonce' }
    if (-not $signature -or $signature.Length -gt 128) { return 'missing signature' }

    $now = Get-Now
    if ([Math]::Abs($now - [long]$timestamp) -gt $ClockSkewSeconds) { return 'clock' }

    foreach ($key in @($Nonces.Keys)) { if ($Nonces[$key] -lt $now) { $Nonces.Remove($key) } }
    if ($Nonces.ContainsKey($nonce)) { return 'replayed nonce' }

    $message = ($timestamp, $nonce, $Request.HttpMethod, $Request.Url.AbsolutePath, $Body) -join "`n"
    if (-not (Test-EqualConstantTime (Get-Signature $message) $signature)) { return 'bad signature' }

    $Nonces[$nonce] = $now + $NonceLifetimeSeconds
    return $null
}

# ---------------------------------------------------------------------------------------
# Responses
# ---------------------------------------------------------------------------------------
function Set-SecurityHeaders($Response) {
    $Response.Headers['X-Content-Type-Options'] = 'nosniff'
    $Response.Headers['Referrer-Policy'] = 'no-referrer'
    $Response.Headers['Cache-Control'] = 'no-store'
    $Response.Headers['X-Frame-Options'] = 'DENY'
}

function Send-Bytes($Context, [int]$Status, [string]$ContentType, [byte[]]$Bytes) {
    $response = $Context.Response
    $response.StatusCode = $Status
    $response.ContentType = $ContentType
    Set-SecurityHeaders $response
    $response.ContentLength64 = $Bytes.Length
    $response.OutputStream.Write($Bytes, 0, $Bytes.Length)
}

# Signed with the request's nonce so a client can tell the answer came from this relay
function Send-Json($Context, [int]$Status, [string]$Json, [string]$RequestNonce) {
    if ($RequestNonce) {
        $timestamp = [string](Get-Now)
        $Context.Response.Headers['X-Denzero-Time'] = $timestamp
        $Context.Response.Headers['X-Denzero-Signature'] = Get-Signature (('response', $RequestNonce, $timestamp, $Json) -join "`n")
    }
    Send-Bytes $Context $Status 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($Json))
}

function Send-Error($Context, [int]$Status, [string]$Message, [string]$RequestNonce) {
    $payload = @{ error = $Message }
    if ($Message -eq 'clock') { $payload.serverTime = Get-Now }
    Send-Json $Context $Status (ConvertTo-Json -InputObject $payload -Compress) $RequestNonce
}

function ConvertTo-JsonArray($Items) {
    if (@($Items).Count -eq 0) { return '[]' }
    return ConvertTo-Json -InputObject @($Items) -Depth 6 -Compress
}

# ---------------------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------------------
function Get-PublicCommand($Command) {
    [ordered]@{
        id        = $Command.id
        type      = $Command.type
        args      = $Command.args
        status    = $Command.status
        detail    = $Command.detail
        createdAt = $Command.createdAt
        updatedAt = $Command.updatedAt
    }
}

function Set-CommandStatus($Command, [string]$Status, [string]$Detail) {
    $Command.status = $Status
    if ($null -ne $Detail) {
        $Command.detail = if ($Detail.Length -gt 200) { $Detail.Substring(0, 200) } else { $Detail }
    }
    $Command.updatedAt = Get-Now
}

# Expire commands the agent never picked up or never answered
function Update-CommandTimeouts {
    $now = Get-Now
    $agentOnline = ($now - $Agent.LastSeen) -le $AgentOfflineSeconds

    foreach ($command in $Commands) {
        if ($command.status -eq 'received' -and ($now - $command.createdAt) -gt $CommandTtlSeconds) {
            Set-CommandStatus $command 'expired' 'the automation did not pick it up in time'
        }
        elseif ($command.status -eq 'delivered' -and ($now - $command.updatedAt) -gt $ResultTimeoutSeconds) {
            Set-CommandStatus $command 'failed' 'no result from the automation (disconnected?)'
        }
        elseif ($command.status -eq 'queued' -and -not $agentOnline) {
            Set-CommandStatus $command 'cancelled' 'the automation went offline'
        }
    }

    while ($Commands.Count -gt $MaxCommands) {
        $CommandIndex.Remove($Commands[0].id)
        $Commands.RemoveAt(0)
    }
}

# Returns a hashtable of validated arguments, or a string describing what's wrong
function Get-CommandArgs([string]$Type, $RawArgs) {
    switch ($Type) {
        'set_field' {
            $field = if ($RawArgs) { $RawArgs.field } else { $null }
            if ($field -isnot [string] -or $field -notmatch '^[A-Za-z ]{1,64}$') { return 'args.field must be a field name' }
            return @{ field = $field }
        }
        'set_feature' {
            $feature = if ($RawArgs) { $RawArgs.feature } else { $null }
            $enabled = if ($RawArgs) { $RawArgs.enabled } else { $null }
            if ($Features -notcontains $feature) { return 'args.feature is not a known feature' }
            if ($enabled -isnot [bool]) { return 'args.enabled must be true or false' }
            return @{ feature = $feature; enabled = $enabled }
        }
        default { return @{} }
    }
}

function Add-Command($Payload) {
    $id = $Payload.id
    $type = $Payload.type
    if ($id -isnot [string] -or $id -notmatch '^[A-Za-z0-9\-]{8,64}$') { return @{ Error = 'id must be 8-64 letters, digits or dashes' } }
    if ($CommandTypes -notcontains $type) { return @{ Error = 'unknown command type' } }

    $commandArgs = Get-CommandArgs $type $Payload.args
    if ($commandArgs -is [string]) { return @{ Error = $commandArgs } }

    # Same id sent twice (retry after a dropped response): return the original
    if ($CommandIndex.ContainsKey($id)) { return @{ Command = $CommandIndex[$id]; Duplicate = $true } }

    # Same command still in flight: don't stack a second copy
    $signature = $type + '|' + (ConvertTo-Json -InputObject $commandArgs -Compress)
    foreach ($command in $Commands) {
        if ($command.signature -eq $signature -and @('received', 'delivered', 'queued') -contains $command.status) {
            return @{ Command = $command; Duplicate = $true }
        }
    }

    $now = Get-Now
    $command = @{
        id = $id; type = $type; args = $commandArgs; signature = $signature
        status = 'received'; detail = ''; createdAt = $now; updatedAt = $now
    }
    [void]$Commands.Add($command)
    $CommandIndex[$id] = $command
    Write-Log "command $type ($id) received"
    return @{ Command = $command; Duplicate = $false }
}

# ---------------------------------------------------------------------------------------
# Routes
# ---------------------------------------------------------------------------------------
function Invoke-AgentSync($Context, $Payload, [string]$Nonce) {
    $now = Get-Now

    if ($Payload.sessionId -isnot [string] -or $Payload.sessionId -notmatch '^[A-Za-z0-9\-]{8,64}$') {
        Send-Error $Context 400 'sessionId missing' $Nonce; return
    }

    # A new script session can't finish what the old one queued
    if ($Agent.SessionId -and $Agent.SessionId -ne $Payload.sessionId) {
        foreach ($command in $Commands) {
            if (@('delivered', 'queued') -contains $command.status) {
                Set-CommandStatus $command 'cancelled' 'the automation restarted'
            }
        }
        Write-Log 'agent session changed'
    }
    if (-not $Agent.SessionId -or ($now - $Agent.LastSeen) -gt $AgentOfflineSeconds) { Write-Log 'agent connected' }

    $Agent.SessionId = $Payload.sessionId
    $Agent.LastSeen = $now

    # The state is a JSON string; keep it verbatim after checking it parses
    if ($Payload.state -is [string] -and $Payload.state.Length -le $MaxBodyBytes) {
        try { [void](ConvertFrom-Json -InputObject $Payload.state); $Agent.RawState = $Payload.state } catch { }
    }

    foreach ($result in @($Payload.results)) {
        if ($null -eq $result) { continue }
        $command = if ($result.id -is [string]) { $CommandIndex[$result.id] } else { $null }
        if ($command -and $AgentStatuses -contains $result.status -and $FinalStatuses -notcontains $command.status) {
            $detail = if ($result.detail -is [string]) { $result.detail } else { '' }
            Set-CommandStatus $command $result.status $detail
            Write-Log ("command {0} ({1}) {2}" -f $command.type, $command.id, $result.status)
        }
    }

    Update-CommandTimeouts

    $deliver = @()
    foreach ($command in $Commands) {
        if ($command.status -eq 'received') {
            Set-CommandStatus $command 'delivered' 'sent to the automation'
            $deliver += [ordered]@{ id = $command.id; type = $command.type; args = $command.args; createdAt = $command.createdAt }
        }
    }

    $json = '{"serverTime":' + $now + ',"commands":' + (ConvertTo-JsonArray $deliver) + '}'
    Send-Json $Context 200 $json $Nonce
}

function Invoke-Status($Context, [string]$Nonce) {
    Update-CommandTimeouts
    $now = Get-Now

    $agentInfo = ConvertTo-Json -Compress -InputObject ([ordered]@{
            online   = ($Agent.LastSeen -gt 0 -and ($now - $Agent.LastSeen) -le $AgentOfflineSeconds)
            lastSeen = $Agent.LastSeen
        })

    $recent = @()
    for ($i = $Commands.Count - 1; $i -ge 0 -and $recent.Count -lt 30; $i--) {
        $recent += Get-PublicCommand $Commands[$i]
    }

    $state = if ($Agent.RawState) { $Agent.RawState } else { 'null' }
    $json = '{"serverTime":' + $now + ',"agent":' + $agentInfo + ',"state":' + $state + ',"commands":' + (ConvertTo-JsonArray $recent) + '}'
    Send-Json $Context 200 $json $Nonce
}

function Invoke-NewCommand($Context, $Payload, [string]$Nonce) {
    $result = Add-Command $Payload
    if ($result.Error) { Send-Error $Context 400 $result.Error $Nonce; return }

    $json = ConvertTo-Json -Compress -Depth 6 -InputObject ([ordered]@{
            command   = Get-PublicCommand $result.Command
            duplicate = $result.Duplicate
        })
    Send-Json $Context 200 $json $Nonce
}

function Invoke-Request($Context) {
    $request = $Context.Request
    $path = $request.Url.AbsolutePath
    $method = $request.HttpMethod

    # Only this machine's names; refuses DNS-rebinding hosts
    if (@('localhost', '127.0.0.1') -notcontains $request.Url.Host) { Send-Error $Context 403 'forbidden host' $null; return }

    if ($method -eq 'GET' -and $StaticFiles.ContainsKey($path)) {
        $file = $StaticFiles[$path]
        $Context.Response.Headers['Content-Security-Policy'] =
            "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
        Send-Bytes $Context 200 $file.Type ([IO.File]::ReadAllBytes((Join-Path $Root $file.Path)))
        return
    }

    if (-not $path.StartsWith('/api/')) { Send-Error $Context 404 'not found' $null; return }

    if ($request.ContentLength64 -gt $MaxBodyBytes) { Send-Error $Context 413 'body too large' $null; return }
    $reader = New-Object IO.StreamReader($request.InputStream, [Text.Encoding]::UTF8)
    try { $body = $reader.ReadToEnd() } finally { $reader.Dispose() }
    if ($body.Length -gt $MaxBodyBytes) { Send-Error $Context 413 'body too large' $null; return }

    $authError = Test-Request $request $body
    if ($authError) {
        Write-Log "refused $method $path ($authError)"
        Send-Error $Context 401 $authError $null
        return
    }
    $nonce = $request.Headers['X-Denzero-Nonce']

    $payload = $null
    if ($method -eq 'POST') {
        try { $payload = ConvertFrom-Json -InputObject $body } catch { Send-Error $Context 400 'body is not JSON' $nonce; return }
        if ($null -eq $payload) { Send-Error $Context 400 'empty body' $nonce; return }
    }

    switch ("$method $path") {
        'POST /api/agent/sync' { Invoke-AgentSync $Context $payload $nonce }
        'GET /api/status' { Invoke-Status $Context $nonce }
        'POST /api/commands' { Invoke-NewCommand $Context $payload $nonce }
        default { Send-Error $Context 404 'unknown endpoint' $nonce }
    }
}

# ---------------------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------------------
$listener = New-Object Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
Write-Log "DenzeroRemote listening on http://localhost:$Port/  (Ctrl+C to stop)"
Write-Log "API key file: $KeyFile"

try {
    while ($listener.IsListening) {
        $pending = $listener.GetContextAsync()
        # Short waits keep Ctrl+C responsive
        while (-not $pending.AsyncWaitHandle.WaitOne(500)) { }
        $context = $pending.GetAwaiter().GetResult()

        try { Invoke-Request $context }
        catch {
            Write-Log ("error handling {0}: {1}" -f $context.Request.Url.AbsolutePath, $_.Exception.Message)
            try { Send-Error $context 500 'internal error' $null } catch { }
        }
        finally {
            try { $context.Response.Close() } catch { }
        }
    }
}
finally {
    $listener.Stop()
    $listener.Close()
    Write-Log 'DenzeroRemote stopped'
}
