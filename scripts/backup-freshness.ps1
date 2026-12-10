<#
.SYNOPSIS
    Read-only check that every backup prefix in R2 holds a fresh, non-empty newest object (INF-D-016).
.DESCRIPTION
    Lists each prefix of the bucket with the AWS CLI (S3 API, R2 endpoint) and classifies its newest object:
    OK, STALE (older than -MaxAgeHours), EMPTY (0 bytes), MISSING (no objects) or ERROR (the listing failed).
    Prints a short receipt (UTC time, bucket, one line per prefix) and exits 1 unless every prefix is OK.
    Credentials: AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY of a read-only R2 token; endpoint: -EndpointUrl or
    R2_ENDPOINT. Region: AWS_DEFAULT_REGION=auto.
.EXAMPLE
    pwsh scripts/backup-freshness.ps1 -EndpointUrl https://<account id>.r2.cloudflarestorage.com
#>
[CmdletBinding()]
param(
    [string]$Bucket = 'ms-prod-backups',
    [string[]]$Prefix = @('postgres/finguard/', 'postgres/vestalign/', 'postgres/veritier/', 'dokploy/'),
    [string]$EndpointUrl = $env:R2_ENDPOINT,
    [int]$MaxAgeHours = 26
)

Set-StrictMode -Version Latest

# Turns the JSON of `aws s3api list-objects-v2` into objects with Key, LastModified (UTC) and Size. An empty prefix
# prints nothing or a document without `Contents`. Keys ending in '/' are folder markers, not backups.
function ConvertFrom-BackupListing {
    param([AllowEmptyString()][AllowNull()][string]$Json)
    if ([string]::IsNullOrWhiteSpace($Json)) { return @() }
    $doc = $Json | ConvertFrom-Json
    if ($doc.PSObject.Properties.Name -notcontains 'Contents' -or $null -eq $doc.Contents) { return @() }
    @($doc.Contents | Where-Object { -not $_.Key.EndsWith('/') } | ForEach-Object {
            # PowerShell 7 may already have parsed the timestamp into a DateTime.
            $modified = if ($_.LastModified -is [DateTime]) { $_.LastModified.ToUniversalTime() }
            else { [DateTimeOffset]::Parse([string]$_.LastModified, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime }
            [pscustomobject]@{ Key = [string]$_.Key; LastModified = $modified; Size = [long]$_.Size }
        })
}

# The only call to R2 (mocked by tests/backup-freshness.Tests.ps1). The CLI paginates by itself.
function Get-BackupListing {
    param([Parameter(Mandatory)][string]$Bucket, [Parameter(Mandatory)][string]$Prefix, [Parameter(Mandatory)][string]$EndpointUrl)
    $json = aws s3api list-objects-v2 --bucket $Bucket --prefix $Prefix --endpoint-url $EndpointUrl --output json
    if ($LASTEXITCODE -ne 0) { throw "aws s3api list-objects-v2 failed for '$Prefix' (exit $LASTEXITCODE)" }
    ConvertFrom-BackupListing -Json ($json -join "`n")
}

function Test-BackupFreshness {
    param([string]$Prefix, [object[]]$Objects, [DateTime]$UtcNow, [int]$MaxAgeHours = 26)
    $newest = @($Objects) | Where-Object { $null -ne $_ } | Sort-Object LastModified -Descending | Select-Object -First 1
    if (-not $newest) { return [pscustomobject]@{ Prefix = $Prefix; Status = 'MISSING'; Detail = 'no objects' } }
    $age = $UtcNow - $newest.LastModified
    $status = if ($newest.Size -le 0) { 'EMPTY' } elseif ($age.TotalHours -gt $MaxAgeHours) { 'STALE' } else { 'OK' }
    $detail = '{0} {1:0.0} h old, {2} bytes' -f $newest.Key, $age.TotalHours, $newest.Size
    [pscustomobject]@{ Prefix = $Prefix; Status = $status; Detail = $detail }
}

function Invoke-BackupFreshness {
    param([string]$Bucket, [string[]]$Prefix, [string]$EndpointUrl, [int]$MaxAgeHours, [DateTime]$UtcNow = [DateTime]::UtcNow)
    foreach ($p in $Prefix) {
        try {
            $objects = Get-BackupListing -Bucket $Bucket -Prefix $p -EndpointUrl $EndpointUrl
            Test-BackupFreshness -Prefix $p -Objects $objects -UtcNow $UtcNow -MaxAgeHours $MaxAgeHours
        }
        catch { [pscustomobject]@{ Prefix = $p; Status = 'ERROR'; Detail = $_.Exception.Message } }
    }
}

function Format-FreshnessReceipt {
    param([string]$Bucket, [int]$MaxAgeHours, [object[]]$Results, [DateTime]$UtcNow = [DateTime]::UtcNow)
    $ok = @($Results | Where-Object Status -EQ 'OK').Count
    $lines = @("backup-freshness $($UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')) bucket=$Bucket max-age=${MaxAgeHours}h")
    $lines += $Results | ForEach-Object { '{0,-7} {1,-20} {2}' -f $_.Status, $_.Prefix, $_.Detail }
    $verdict = if ($ok -eq $Results.Count) { 'PASS' } else { 'FAIL' }
    $lines += "RESULT: $verdict ($ok/$($Results.Count))"
    $lines
}

# Run only when invoked as a script, not when dot-sourced by the tests.
if ($MyInvocation.InvocationName -ne '.') {
    $missing = @('AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY') | Where-Object { -not [Environment]::GetEnvironmentVariable($_) }
    if (-not $EndpointUrl) { $missing += 'R2_ENDPOINT (or -EndpointUrl)' }
    if ($missing) { throw "Missing configuration: $($missing -join ', ')" }
    $results = @(Invoke-BackupFreshness -Bucket $Bucket -Prefix $Prefix -EndpointUrl $EndpointUrl -MaxAgeHours $MaxAgeHours)
    Format-FreshnessReceipt -Bucket $Bucket -MaxAgeHours $MaxAgeHours -Results $results | Write-Output
    if (@($results | Where-Object Status -NE 'OK').Count -gt 0) { exit 1 }
}
