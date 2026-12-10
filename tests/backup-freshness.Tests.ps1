# Unit tests of scripts/backup-freshness.ps1 with sample listings; the AWS CLI is never called.
BeforeAll {
    . (Join-Path $PSScriptRoot '../scripts/backup-freshness.ps1')
    # Dot-sourcing binds the script's parameters with their defaults: the prefixes the scheduled run checks.
    $script:DefaultPrefix = $Prefix

    $script:Now = [DateTime]::new(2026, 12, 10, 12, 0, 0, [DateTimeKind]::Utc)

    # The shape `aws s3api list-objects-v2 --output json` prints (trimmed to the fields the script reads).
    $script:SampleListing = @'
{
    "Contents": [
        { "Key": "postgres/finguard/", "LastModified": "2026-12-10T08:00:00+00:00", "Size": 0 },
        { "Key": "postgres/finguard/finguard-2026-12-08T08:00:03.sql.gz", "LastModified": "2026-12-08T08:00:05+00:00", "Size": 48211 },
        { "Key": "postgres/finguard/finguard-2026-12-10T08:00:02.sql.gz", "LastModified": "2026-12-10T08:00:04.000Z", "Size": 48390 },
        { "Key": "postgres/finguard/finguard-2026-12-09T08:00:02.sql.gz", "LastModified": "2026-12-09T08:00:04+00:00", "Size": 48302 }
    ],
    "RequestCharged": null,
    "Prefix": "postgres/finguard/"
}
'@

    function New-BackupObject {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Test helper, builds an in-memory object')]
        param([string]$Key, [double]$HoursAgo, [long]$Size = 1024)
        [pscustomobject]@{ Key = $Key; LastModified = $script:Now.AddHours(-$HoursAgo); Size = $Size }
    }
}

Describe 'ConvertFrom-BackupListing' {
    It 'reads keys, UTC timestamps and sizes, and skips folder markers' {
        $objects = ConvertFrom-BackupListing -Json $script:SampleListing
        $objects.Count | Should -Be 3
        $newest = $objects | Sort-Object LastModified -Descending | Select-Object -First 1
        $newest.Key | Should -Be 'postgres/finguard/finguard-2026-12-10T08:00:02.sql.gz'
        $newest.LastModified | Should -Be ([DateTime]::new(2026, 12, 10, 8, 0, 4, [DateTimeKind]::Utc))
        $newest.LastModified.Kind | Should -Be 'Utc'
        $newest.Size | Should -Be 48390
    }

    It 'returns nothing for <case>' -TestCases @(
        @{ Case = 'empty output'; Json = '' }
        @{ Case = 'a listing without Contents'; Json = '{ "RequestCharged": null, "Prefix": "dokploy/" }' }
    ) {
        @(ConvertFrom-BackupListing -Json $Json).Count | Should -Be 0
    }
}

Describe 'Test-BackupFreshness' {
    It 'is <expected> when the newest object is <case>' -TestCases @(
        @{ Case = '4 h old'; Hours = 4; Size = 1024; Expected = 'OK' }
        @{ Case = '1 minute under 26 h'; Hours = 25.98; Size = 1024; Expected = 'OK' }
        @{ Case = 'exactly 26 h old'; Hours = 26; Size = 1024; Expected = 'OK' }
        @{ Case = '1 minute over 26 h'; Hours = 26.02; Size = 1024; Expected = 'STALE' }
        @{ Case = 'fresh but empty'; Hours = 4; Size = 0; Expected = 'EMPTY' }
    ) {
        $objects = @((New-BackupObject 'p/old.sql.gz' 50), (New-BackupObject 'p/new.sql.gz' $Hours $Size))
        (Test-BackupFreshness -Prefix 'p/' -Objects $objects -UtcNow $script:Now).Status | Should -Be $Expected
    }

    It 'judges the newest object only: an older non-empty one does not hide an empty newest one' {
        $objects = @((New-BackupObject 'p/new.sql.gz' 2 0), (New-BackupObject 'p/old.sql.gz' 20 5000))
        $result = Test-BackupFreshness -Prefix 'p/' -Objects $objects -UtcNow $script:Now
        $result.Status | Should -Be 'EMPTY'
        $result.Detail | Should -Be 'p/new.sql.gz 2.0 h old, 0 bytes'
    }

    It 'is MISSING when the prefix has no objects' {
        (Test-BackupFreshness -Prefix 'p/' -Objects @() -UtcNow $script:Now).Status | Should -Be 'MISSING'
    }

    It 'classifies the sample listing as OK at noon' {
        $objects = ConvertFrom-BackupListing -Json $script:SampleListing
        $result = Test-BackupFreshness -Prefix 'postgres/finguard/' -Objects $objects -UtcNow $script:Now
        $result.Status | Should -Be 'OK'
        $result.Detail | Should -BeLike 'postgres/finguard/finguard-2026-12-10T08:00:02.sql.gz 4.0 h old, 48390 bytes'
    }
}

Describe 'Invoke-BackupFreshness' {
    It 'checks every default prefix and turns a failed listing into ERROR' {
        Mock Get-BackupListing { @(New-BackupObject "$($Prefix)a.sql.gz" 3) }
        Mock Get-BackupListing { throw 'aws s3api list-objects-v2 failed for ''dokploy/'' (exit 254)' } -ParameterFilter { $Prefix -eq 'dokploy/' }
        $results = @(Invoke-BackupFreshness -Bucket 'b' -Prefix $script:DefaultPrefix -EndpointUrl 'https://r2.example.test' -MaxAgeHours 26 -UtcNow $script:Now)
        $results.Prefix | Should -Be @('postgres/finguard/', 'postgres/vestalign/', 'postgres/veritier/', 'dokploy/')
        $results.Status | Should -Be @('OK', 'OK', 'OK', 'ERROR')
        $results[3].Detail | Should -BeLike '*exit 254*'
        Should -Invoke Get-BackupListing -Times 4 -Exactly
    }

    It 'is MISSING for a reserved prefix that has no backup yet' {
        Mock Get-BackupListing { @(New-BackupObject "$($Prefix)a.sql.gz" 3) }
        Mock Get-BackupListing { @() } -ParameterFilter { $Prefix -eq 'postgres/veritier/' }
        $results = @(Invoke-BackupFreshness -Bucket 'b' -Prefix $script:DefaultPrefix -EndpointUrl 'https://r2.example.test' -MaxAgeHours 26 -UtcNow $script:Now)
        $results.Status | Should -Be @('OK', 'OK', 'MISSING', 'OK')
        Format-FreshnessReceipt -Bucket 'b' -MaxAgeHours 26 -Results $results -UtcNow $script:Now | Select-Object -Last 1 |
            Should -Be 'RESULT: FAIL (3/4)'
    }
}

Describe 'Format-FreshnessReceipt' {
    It 'prints the UTC time, bucket, one line per prefix and the verdict' {
        $results = @(
            [pscustomobject]@{ Prefix = 'postgres/finguard/'; Status = 'OK'; Detail = 'a 4.0 h old, 10 bytes' }
            [pscustomobject]@{ Prefix = 'dokploy/'; Status = 'STALE'; Detail = 'b 30.0 h old, 10 bytes' }
        )
        $lines = Format-FreshnessReceipt -Bucket 'ms-prod-backups' -MaxAgeHours 26 -Results $results -UtcNow $script:Now
        $lines[0] | Should -Be 'backup-freshness 2026-12-10T12:00:00Z bucket=ms-prod-backups max-age=26h'
        $lines[1] | Should -BeLike 'OK*postgres/finguard/*a 4.0 h old, 10 bytes'
        $lines[2] | Should -BeLike 'STALE*dokploy/*b 30.0 h old, 10 bytes'
        $lines[-1] | Should -Be 'RESULT: FAIL (1/2)'
    }
}

Describe 'backup-freshness.ps1 as a script' {
    It 'fails before listing anything when the credentials are missing' {
        $script = Join-Path $PSScriptRoot '../scripts/backup-freshness.ps1'
        $output = pwsh -NoProfile -Command "`$env:AWS_ACCESS_KEY_ID = ''; `$env:AWS_SECRET_ACCESS_KEY = ''; & '$script' -EndpointUrl 'https://r2.example.test'" 2>&1
        $LASTEXITCODE | Should -Not -Be 0
        ($output -join "`n") | Should -BeLike '*Missing configuration: AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY*'
    }
}
