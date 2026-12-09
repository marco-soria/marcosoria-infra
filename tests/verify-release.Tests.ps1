# Unit tests of scripts/verify-release.ps1 with the HTTP and TLS layers mocked (no network).
BeforeAll {
    . (Join-Path $PSScriptRoot '../scripts/verify-release.ps1')

    $script:Sha = '057c8fde8c3d189f953e7baaff191dfe3797f622'
    $script:Url = 'https://app.example.test'

    function New-Response {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Test helper, builds an in-memory object')]
        param([int]$Status, [string]$Content = '', [hashtable]$Headers = @{})
        [pscustomobject]@{ StatusCode = $Status; Headers = $Headers; Content = $Content }
    }

    # A healthy release; a test overrides one route to break exactly one check.
    function Get-HealthyResponse([string]$Uri) {
        switch -Exact ($Uri) {
            'http://app.example.test/' { New-Response 308 '' @{ Location = 'https://app.example.test/' } }
            'https://app.example.test/version.json' { New-Response 200 "{`"sha`":`"$script:Sha`"}" }
            'https://app.example.test/api/v1/version' { New-Response 200 "{`"sha`":`"$script:Sha`"}" }
            'https://app.example.test/health' { New-Response 200 'Healthy' }
            'https://app.example.test/alive' { New-Response 200 'Healthy' }
            'https://app.example.test/api/v1/me' { New-Response 401 }
            'https://app.example.test/' { New-Response 200 '<html></html>' @{ 'Content-Security-Policy' = "default-src 'self'" } }
            default { throw "unexpected request $Uri" }
        }
    }

    function Get-Result([object[]]$Results, [string]$Name) { $Results | Where-Object Name -EQ $Name }
}

Describe 'Invoke-ReleaseVerification' {
    BeforeEach {
        Mock Get-TlsCertificate { [pscustomobject]@{ Subject = 'CN=app.example.test'; Issuer = 'CN=R11'; NotAfter = [DateTime]::UtcNow.AddDays(80) } }
        Mock Invoke-ReleaseRequest { Get-HealthyResponse $Uri }
    }

    It 'passes all eight checks for a healthy release' {
        $results = Invoke-ReleaseVerification -Url $script:Url -Sha $script:Sha
        $results.Count | Should -Be 8
        @($results | Where-Object { -not $_.Passed }) | Should -BeNullOrEmpty
        Should -Invoke Invoke-ReleaseRequest -Times 7 -Exactly
    }

    It 'fails http-redirect when plain HTTP is served' {
        Mock Invoke-ReleaseRequest { New-Response 200 '<html></html>' } -ParameterFilter { $Uri -eq 'http://app.example.test/' }
        (Get-Result (Invoke-ReleaseVerification -Url $script:Url -Sha $script:Sha) 'http-redirect').Passed | Should -BeFalse
    }

    It 'fails http-redirect when the redirect goes to another host' {
        Mock Invoke-ReleaseRequest { New-Response 301 '' @{ Location = 'https://evil.example.test/' } } -ParameterFilter { $Uri -eq 'http://app.example.test/' }
        (Get-Result (Invoke-ReleaseVerification -Url $script:Url -Sha $script:Sha) 'http-redirect').Passed | Should -BeFalse
    }

    It 'fails certificate when the TLS handshake fails, and keeps checking the rest' {
        Mock Get-TlsCertificate { throw 'The remote certificate is invalid according to the validation procedure.' }
        $results = Invoke-ReleaseVerification -Url $script:Url -Sha $script:Sha
        $cert = Get-Result $results 'certificate'
        $cert.Passed | Should -BeFalse
        $cert.Detail | Should -BeLike 'error:*certificate is invalid*'
        @($results | Where-Object { -not $_.Passed }).Count | Should -Be 1
    }

    It 'fails <name> when it serves another SHA' -TestCases @(
        @{ Name = 'web-version'; Uri = 'https://app.example.test/version.json' }
        @{ Name = 'api-version'; Uri = 'https://app.example.test/api/v1/version' }
    ) {
        $target = $Uri
        Mock Invoke-ReleaseRequest { New-Response 200 '{"sha":"1111111111111111111111111111111111111111"}' } -ParameterFilter { $Uri -eq $target }
        $result = Get-Result (Invoke-ReleaseVerification -Url $script:Url -Sha $script:Sha) $Name
        $result.Passed | Should -BeFalse
        $result.Detail | Should -Be 'sha 1111111111111111111111111111111111111111'
    }

    It 'fails <name> on HTTP <status>' -TestCases @(
        @{ Name = 'health'; Uri = 'https://app.example.test/health'; Status = 503 }
        @{ Name = 'alive'; Uri = 'https://app.example.test/alive'; Status = 502 }
        @{ Name = 'anonymous-401'; Uri = 'https://app.example.test/api/v1/me'; Status = 200 }
        @{ Name = 'web-version'; Uri = 'https://app.example.test/version.json'; Status = 404 }
    ) {
        $target = $Uri; $code = $Status
        Mock Invoke-ReleaseRequest { New-Response $code } -ParameterFilter { $Uri -eq $target }
        (Get-Result (Invoke-ReleaseVerification -Url $script:Url -Sha $script:Sha) $Name).Passed | Should -BeFalse
    }

    It 'fails csp-header when the header is missing' {
        Mock Invoke-ReleaseRequest { New-Response 200 '<html></html>' } -ParameterFilter { $Uri -eq 'https://app.example.test/' }
        (Get-Result (Invoke-ReleaseVerification -Url $script:Url -Sha $script:Sha) 'csp-header').Passed | Should -BeFalse
    }

    It 'turns a network error into a failed check instead of stopping' {
        Mock Invoke-ReleaseRequest { throw 'No such host is known.' } -ParameterFilter { $Uri -eq 'https://app.example.test/health' }
        $results = Invoke-ReleaseVerification -Url $script:Url -Sha $script:Sha
        (Get-Result $results 'health').Detail | Should -Be 'error: No such host is known.'
        $results.Count | Should -Be 8
    }

    It 'rejects <case>' -TestCases @(
        @{ Case = 'an http URL'; Url = 'http://app.example.test'; Sha = '057c8fde8c3d189f953e7baaff191dfe3797f622' }
        @{ Case = 'a URL with a path'; Url = 'https://app.example.test/app'; Sha = '057c8fde8c3d189f953e7baaff191dfe3797f622' }
        @{ Case = 'a short SHA'; Url = 'https://app.example.test'; Sha = '057c8fd' }
        @{ Case = 'an uppercase SHA'; Url = 'https://app.example.test'; Sha = '057C8FDE8C3D189F953E7BAAFF191DFE3797F622' }
    ) {
        { Invoke-ReleaseVerification -Url $Url -Sha $Sha } | Should -Throw
        Should -Invoke Invoke-ReleaseRequest -Times 0 -Exactly
    }
}

Describe 'Format-Receipt' {
    It 'prints the UTC time, host, SHA, one line per check and the verdict' {
        $results = @(
            [pscustomobject]@{ Name = 'health'; Passed = $true; Detail = 'HTTP 200 (expected 200)' }
            [pscustomobject]@{ Name = 'alive'; Passed = $false; Detail = 'HTTP 502 (expected 200)' }
        )
        $lines = Format-Receipt -HostName 'app.example.test' -Sha 'abc' -Results $results -UtcNow ([DateTime]::new(2026, 12, 9, 10, 30, 0, [DateTimeKind]::Utc))
        $lines[0] | Should -Be 'verify-release 2026-12-09T10:30:00Z host=app.example.test sha=abc'
        $lines[1] | Should -BeLike 'PASS health*HTTP 200 (expected 200)'
        $lines[2] | Should -BeLike 'FAIL alive*HTTP 502 (expected 200)'
        $lines[-1] | Should -Be 'RESULT: FAIL (1/2)'
    }
}
