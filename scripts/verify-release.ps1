<#
.SYNOPSIS
    Read-only check that a deployed app serves the expected commit over HTTPS (INF-D-008).
.DESCRIPTION
    Checks: HTTP redirects to HTTPS; the certificate is valid; /version.json and /api/v1/version both return the
    expected SHA; /health and /alive return 200; /api/v1/me returns 401 anonymously; the CSP header is present.
    Prints a short receipt (UTC time, host, SHA, one line per check) and exits 1 when any check fails.
    With -WaitSeconds N it first polls both version endpoints and /health every 10 s until they serve the SHA and
    /health is 200, or N seconds pass (INF-D-014); the eight checks run afterwards either way.
.EXAMPLE
    pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha 057c8fde8c3d189f953e7baaff191dfe3797f622
.EXAMPLE
    pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha 057c8fde8c3d189f953e7baaff191dfe3797f622 -WaitSeconds 300
#>
[CmdletBinding()]
param(
    [string]$Url,
    [string]$Sha,
    [int]$TimeoutSec = 15,
    [ValidateRange(0, 3600)][int]$WaitSeconds = 0
)

Set-StrictMode -Version Latest

# The only HTTP call of the script (mocked by tests/verify-release.Tests.ps1). Never follows redirects, never throws
# on an HTTP status; TLS validation stays on, so an invalid certificate makes an https request throw.
function Invoke-ReleaseRequest {
    param([Parameter(Mandatory)][string]$Uri, [int]$TimeoutSec = 15)
    # With -MaximumRedirection 0, PowerShell 7 reports an unfollowed 3xx as an error while still returning it, so
    # only "no response at all" (DNS, TLS, timeout) is an error here.
    $response = Invoke-WebRequest -Uri $Uri -Method Get -MaximumRedirection 0 -SkipHttpErrorCheck `
        -TimeoutSec $TimeoutSec -Headers @{ 'Cache-Control' = 'no-cache' } `
        -ErrorAction SilentlyContinue -ErrorVariable requestErrors
    if ($null -eq $response) { throw $requestErrors[0] }
    $headers = @{}
    foreach ($key in $response.Headers.Keys) { $headers[$key] = ($response.Headers[$key] -join ', ') }
    $content = if ($response.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($response.Content) } else { [string]$response.Content }
    [pscustomobject]@{ StatusCode = [int]$response.StatusCode; Headers = $headers; Content = $content }
}

# TLS handshake with the default validation (chain, name, dates); throws when the certificate is not valid.
function Get-TlsCertificate {
    param([Parameter(Mandatory)][string]$HostName, [int]$Port = 443, [int]$TimeoutSec = 15)
    $client = [Net.Sockets.TcpClient]::new()
    try {
        if (-not $client.ConnectAsync($HostName, $Port).Wait([TimeSpan]::FromSeconds($TimeoutSec))) {
            throw "TCP connect to ${HostName}:$Port timed out"
        }
        $ssl = [Net.Security.SslStream]::new($client.GetStream(), $false)
        try {
            $ssl.AuthenticateAsClient($HostName)
            $cert = [Security.Cryptography.X509Certificates.X509Certificate2]::new($ssl.RemoteCertificate)
            [pscustomobject]@{ Subject = $cert.Subject; Issuer = $cert.Issuer; NotAfter = $cert.NotAfter.ToUniversalTime() }
        }
        finally { $ssl.Dispose() }
    }
    finally { $client.Dispose() }
}

function New-CheckResult {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an in-memory object only')]
    param([string]$Name, [bool]$Passed, [string]$Detail)
    [pscustomobject]@{ Name = $Name; Passed = $Passed; Detail = $Detail }
}

# Runs one check and turns an unexpected exception (DNS, TLS, timeout) into a failed result.
function Invoke-Check {
    param([string]$Name, [scriptblock]$Body)
    try { & $Body }
    catch { New-CheckResult $Name $false "error: $($_.Exception.Message)" }
}

function Test-VersionEndpoint {
    param([string]$Name, [string]$Uri, [string]$Sha, [int]$TimeoutSec)
    try {
        $r = Invoke-ReleaseRequest -Uri $Uri -TimeoutSec $TimeoutSec
        if ($r.StatusCode -ne 200) { return New-CheckResult $Name $false "HTTP $($r.StatusCode)" }
        $served = ($r.Content | ConvertFrom-Json).sha
        New-CheckResult $Name ($served -eq $Sha) "sha $served"
    }
    catch { New-CheckResult $Name $false "error: $($_.Exception.Message)" }
}

function Test-StatusCode {
    param([string]$Name, [string]$Uri, [int]$Expected, [int]$TimeoutSec)
    try {
        $r = Invoke-ReleaseRequest -Uri $Uri -TimeoutSec $TimeoutSec
        New-CheckResult $Name ($r.StatusCode -eq $Expected) "HTTP $($r.StatusCode) (expected $Expected)"
    }
    catch { New-CheckResult $Name $false "error: $($_.Exception.Message)" }
}

function Assert-ReleaseInput {
    param([string]$Url, [string]$Sha)
    $base = [Uri]$Url
    if ($base.Scheme -ne 'https' -or $base.AbsolutePath -ne '/') { throw "-Url must be https://<host> without a path, got '$Url'" }
    if ($Sha -cnotmatch '^[0-9a-f]{40}$') { throw "-Sha must be the full 40-character lowercase commit SHA, got '$Sha'" }
}

# One poll: the SHA each version endpoint serves (or "HTTP <code>" / "error") and the /health status.
function Get-ReleaseState {
    param([string]$Origin, [int]$TimeoutSec)
    $state = [ordered]@{}
    foreach ($item in @(@('web', "$Origin/version.json"), @('api', "$Origin/api/v1/version"), @('health', "$Origin/health"))) {
        $state[$item[0]] = try {
            $r = Invoke-ReleaseRequest -Uri $item[1] -TimeoutSec $TimeoutSec
            if ($item[0] -ne 'health' -and $r.StatusCode -eq 200) { [string]($r.Content | ConvertFrom-Json).sha } else { "HTTP $($r.StatusCode)" }
        }
        catch { 'error' }
    }
    [pscustomobject]$state
}

# Polls until both version endpoints serve $Sha and /health is 200, or $WaitSeconds pass. Returns one receipt line.
# The poll count bounds the loop when Start-Sleep is mocked; the stopwatch bounds it in real time (slow requests).
function Wait-Release {
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Sha, [int]$WaitSeconds, [int]$PollSeconds = 10, [int]$TimeoutSec = 15)
    Assert-ReleaseInput -Url $Url -Sha $Sha
    $origin = "https://$(([Uri]$Url).Host)"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $polls = 0
    while ($true) {
        $polls++
        $s = Get-ReleaseState -Origin $origin -TimeoutSec $TimeoutSec
        if ($s.web -eq $Sha -and $s.api -eq $Sha -and $s.health -eq 'HTTP 200') {
            return "wait: matched after $([int]$clock.Elapsed.TotalSeconds) s ($polls polls)"
        }
        if ($polls * $PollSeconds -gt $WaitSeconds -or $clock.Elapsed.TotalSeconds -ge $WaitSeconds) {
            return "wait: timed out after $WaitSeconds s ($polls polls), last: web sha $($s.web), api sha $($s.api), health $($s.health)"
        }
        Start-Sleep -Seconds $PollSeconds
    }
}

function Invoke-ReleaseVerification {
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Sha, [int]$TimeoutSec = 15)
    Assert-ReleaseInput -Url $Url -Sha $Sha
    $hostName = ([Uri]$Url).Host
    $origin = "https://$hostName"

    @(
        Invoke-Check 'http-redirect' {
            $r = Invoke-ReleaseRequest -Uri "http://$hostName/" -TimeoutSec $TimeoutSec
            $location = if ($r.Headers.ContainsKey('Location')) { $r.Headers['Location'] } else { '' }
            $ok = $r.StatusCode -in 301, 302, 307, 308 -and $location.StartsWith("$origin/", [StringComparison]::OrdinalIgnoreCase)
            New-CheckResult 'http-redirect' $ok "HTTP $($r.StatusCode) -> $location"
        }
        Invoke-Check 'certificate' {
            $cert = Get-TlsCertificate -HostName $hostName -TimeoutSec $TimeoutSec
            $days = [int][Math]::Floor(($cert.NotAfter - [DateTime]::UtcNow).TotalDays)
            New-CheckResult 'certificate' $true "valid, expires $($cert.NotAfter.ToString('yyyy-MM-dd')) ($days days), $($cert.Issuer)"
        }
        Test-VersionEndpoint 'web-version' "$origin/version.json" $Sha $TimeoutSec
        Test-VersionEndpoint 'api-version' "$origin/api/v1/version" $Sha $TimeoutSec
        Test-StatusCode 'health' "$origin/health" 200 $TimeoutSec
        Test-StatusCode 'alive' "$origin/alive" 200 $TimeoutSec
        Test-StatusCode 'anonymous-401' "$origin/api/v1/me" 401 $TimeoutSec
        Invoke-Check 'csp-header' {
            $r = Invoke-ReleaseRequest -Uri "$origin/" -TimeoutSec $TimeoutSec
            $csp = if ($r.Headers.ContainsKey('Content-Security-Policy')) { $r.Headers['Content-Security-Policy'] } else { '' }
            $detail = if ($csp) { "present ($($csp.Length) chars)" } else { "missing (HTTP $($r.StatusCode))" }
            New-CheckResult 'csp-header' ([bool]$csp) $detail
        }
    )
}

function Format-Receipt {
    param([string]$HostName, [string]$Sha, [object[]]$Results, [DateTime]$UtcNow = [DateTime]::UtcNow, [string]$WaitLine)
    $passed = @($Results | Where-Object Passed).Count
    $lines = @("verify-release $($UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')) host=$HostName sha=$Sha")
    if ($WaitLine) { $lines += $WaitLine }
    $lines += $Results | ForEach-Object { '{0} {1,-14} {2}' -f ($(if ($_.Passed) { 'PASS' } else { 'FAIL' }), $_.Name, $_.Detail) }
    $verdict = if ($passed -eq $Results.Count) { 'PASS' } else { 'FAIL' }
    $lines += "RESULT: $verdict ($passed/$($Results.Count))"
    $lines
}

# Run only when invoked as a script, not when dot-sourced by the tests.
if ($MyInvocation.InvocationName -ne '.') {
    if (-not $Url -or -not $Sha) { throw 'Usage: verify-release.ps1 -Url https://<host> -Sha <40 hex>' }
    $waitLine = if ($WaitSeconds -gt 0) { Wait-Release -Url $Url -Sha $Sha -WaitSeconds $WaitSeconds -TimeoutSec $TimeoutSec }
    $results = Invoke-ReleaseVerification -Url $Url -Sha $Sha -TimeoutSec $TimeoutSec
    Format-Receipt -HostName ([Uri]$Url).Host -Sha $Sha -Results $results -WaitLine $waitLine | Write-Output
    if (@($results | Where-Object { -not $_.Passed }).Count -gt 0) { exit 1 }
}
