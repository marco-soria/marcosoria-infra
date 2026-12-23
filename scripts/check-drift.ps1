<#
.SYNOPSIS
    Fails when the environment keys of our VPS Compose files drift from the apps' generated Compose files (INF-D-007).
.DESCRIPTION
    For each app, downloads deploy/compose/docker-compose.yaml from the app's public repository at -Ref, renders both
    files with `docker compose config --no-interpolate --format json`, and compares the set of `environment` keys of
    the `api` and `web` services. Values are not compared: ours differ on purpose (`${VAR:?}`). Requires Docker.
.EXAMPLE
    pwsh scripts/check-drift.ps1
#>
[CmdletBinding()]
param([string]$Ref = 'main')

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$apps = @(
    @{ Name = 'finguard'; Repo = 'marco-soria/finguard' }
    @{ Name = 'vestalign'; Repo = 'marco-soria/vestalign' }
    @{ Name = 'veritier'; Repo = 'marco-soria/veritier' }
)
# Keys we intentionally replace or drop, per app and service. Each entry needs a decision reference.
# DocumentHash__Key (INF-D-038): here before VeriTier's main has it. Remove the entry once that release is live.
$ignoredKeys = @{
    'finguard/api' = @(); 'finguard/web' = @()
    'vestalign/api' = @(); 'vestalign/web' = @()
    'veritier/api' = @('DocumentHash__Key'); 'veritier/web' = @()
}

function Get-EnvironmentKey {
    param([string]$ComposeFile, [string]$Service)
    $json = docker compose -f $ComposeFile config --no-interpolate --format json
    if ($LASTEXITCODE -ne 0) { throw "docker compose config failed for $ComposeFile" }
    $environment = ($json | Out-String | ConvertFrom-Json).services.$Service.environment
    if ($null -eq $environment) { return @() }
    @($environment.PSObject.Properties.Name | Sort-Object)
}

$tempDir = Join-Path ([IO.Path]::GetTempPath()) "check-drift-$PID"
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
$failed = $false
try {
    foreach ($app in $apps) {
        $upstreamUrl = "https://raw.githubusercontent.com/$($app.Repo)/$Ref/deploy/compose/docker-compose.yaml"
        $upstream = Join-Path $tempDir "$($app.Name).yaml"
        Invoke-WebRequest -Uri $upstreamUrl -OutFile $upstream -TimeoutSec 30
        $ours = Join-Path $repoRoot "apps/$($app.Name)/docker-compose.yml"

        foreach ($service in 'api', 'web') {
            $ignored = $ignoredKeys["$($app.Name)/$service"]
            $theirs = @(Get-EnvironmentKey $upstream $service | Where-Object { $_ -notin $ignored })
            $mine = @(Get-EnvironmentKey $ours $service | Where-Object { $_ -notin $ignored })
            $diff = @(Compare-Object -ReferenceObject $theirs -DifferenceObject $mine)
            if ($theirs.Count -eq 0) {
                Write-Output "FAIL $($app.Name)/${service}: no environment keys upstream (file moved or service renamed?)"
                $failed = $true
            }
            elseif ($diff.Count -eq 0) {
                Write-Output "OK   $($app.Name)/${service}: $($mine.Count) keys match $($app.Repo)@$Ref"
            }
            else {
                $failed = $true
                foreach ($d in $diff) {
                    $where = if ($d.SideIndicator -eq '<=') { 'only upstream (add it here)' } else { 'only here (removed upstream?)' }
                    Write-Output "FAIL $($app.Name)/${service}: $($d.InputObject) $where"
                }
            }
        }
    }
}
finally {
    Remove-Item -Recurse -Force $tempDir -ErrorAction SilentlyContinue
}

if ($failed) {
    Write-Output 'Compose drift found: update apps/<app>/docker-compose.yml and .env.example from the generated file.'
    exit 1
}
