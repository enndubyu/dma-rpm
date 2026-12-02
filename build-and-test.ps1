#Requires -Version 7.0
[CmdletBinding()]
param(
    [ValidateSet('amd64', 'arm64')]
    [string]$Architecture = 'amd64',
    [Alias('Versions')]
    [ValidateSet('rawhide', 'FC45', 'FC44', 'EL10', 'EL9', 'EL8')]
    [string[]]$Version = @('rawhide', 'FC45', 'FC44', 'EL10', 'EL9', 'EL8')
)
$ErrorActionPreference = 'Stop'
# Native failures are checked explicitly after their output has been logged.
$PSNativeCommandUseErrorActionPreference = $false
if (-not $Version.Count) { throw 'Select at least one OL or Fedora target.' }
$project = $PSScriptRoot
$rpmArch = if ($Architecture -eq 'amd64') { 'x86_64' } else { 'aarch64' }
$sourceDir = Join-Path $project "srpms/"
$resultDir = Join-Path $project "results/"
New-Item -ItemType Directory -Force -Path $sourceDir, $resultDir | Out-Null
$targets = $Version | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique
$summary = [ordered]@{}
foreach ($targetName in $targets) {
    $prefix = if ($targetName -like 'el*') { 'el' } else { 'fedora' }
    $release = $targetName -replace '^(fc|el)', ''
    $summary[$targetName] = [pscustomobject]@{
        Target = "${prefix}${release}-$rpmArch"
        Status = 'SKIPPED'
        Stage = 'not-started'
        Error = $null
    }
}

function Save-Summary {
    $json = ConvertTo-Json -InputObject @($summary.Values) -Depth 4
    [IO.File]::WriteAllText((Join-Path $resultDir 'summary.json'), $json)
}

function Invoke-Podman {
    param([string[]]$Arguments, [string]$Log)
    Write-Host "podman $($Arguments -join ' ')"
    & podman @Arguments 2>&1 | Tee-Object -FilePath $Log | Out-Host
    if ($LASTEXITCODE -in @(130, -1073741510, 3221225786)) {
        throw [System.OperationCanceledException]::new('Podman was interrupted.')
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Podman exited with code $LASTEXITCODE. See $Log"
    }
}

function Build-Image {
    param([string]$Version, [bool]$Fedora = $false)
    $family = if ($Fedora) { 'fedora' } else { 'ol' }
    $image = "localhost/dma-epel-builder:${family}${Version}-$Architecture"
    $definition = if ($Fedora) { 'containerfile.fedora' } else { 'containerfile.oracle' }
    $buildArgs = if ($Fedora) {
        @('--build-arg', "FEDORA_VERSION=$Version")
    } else {
        @('--build-arg', "EL_VERSION=$Version", '--build-arg', 'ENABLE_EPEL=1')
    }
    Invoke-Podman -Log (Join-Path $resultDir "image-${family}$Version.log") -Arguments (
        @('build', '--arch', $Architecture) + $buildArgs + @(
            '-t', $image, '-f', (Join-Path $project "builder/$definition"),
            (Join-Path $project 'builder')
        )
    )
    return $image
}

try {
    Save-Summary
    Get-Command podman -ErrorAction Stop | Out-Null
    Invoke-Podman -Arguments @('info') -Log (Join-Path $resultDir 'podman-info.log')
    # Generate distro-neutral SRPMs once in Rawhide for every selected target.
    $sourceImage = Build-Image -Version rawhide -Fedora $true
    Invoke-Podman -Log (Join-Path $resultDir 'build-srpms.log') -Arguments @(
        'run', '--rm', '--arch', $Architecture, '--entrypoint', '/bin/bash',
        '-v', "${project}:/packaging:ro,z", '-v', "${sourceDir}:/sources:rw,z",
        $sourceImage, '/packaging/build-srpms.sh', '/sources'
    )
    $stable = @(Get-ChildItem -LiteralPath $sourceDir -Filter 'dma-0*.src.rpm')
    $development = @(Get-ChildItem -LiteralPath $sourceDir -Filter 'dma-git-*.src.rpm')
    if ($stable.Count -ne 1 -or $development.Count -ne 1) {
        throw 'Expected exactly one stable and one git SRPM in this run.'
    }
    foreach ($targetName in $targets) {
        $fedora = $targetName -notlike 'el*'
        $release = $targetName -replace '^(fc|el)', ''
        $entry = $summary[$targetName]
        $targetDir = Join-Path $resultDir $entry.Target
        $entry.Status = 'INCOMPLETE'
        $entry.Stage = 'image'
        Save-Summary
        try {
            New-Item -ItemType Directory -Force -Path $targetDir | Out-Null
            $image = if ($targetName -eq 'rawhide') {
                $sourceImage
            } else {
                Build-Image -Version $release -Fedora $fedora
            }
            foreach ($packageName in @('dma', 'dma-git')) {
                $entry.Stage = "build-$packageName"
                Save-Summary
                $package = if ($packageName -eq 'dma') { $stable[0] } else { $development[0] }
                $outputDir = Join-Path $targetDir $packageName
                New-Item -ItemType Directory -Force -Path $outputDir | Out-Null
                Invoke-Podman -Log (Join-Path $outputDir 'container.log') -Arguments @(
                    'run', '--rm', '--arch', $Architecture,
                    '-v', "${sourceDir}:/input:ro,z", '-v', "${outputDir}:/output:rw,z",
                    $image, "/input/$($package.Name)"
                )
            }
            $entry.Stage = 'integration-tests'
            Save-Summary
            # Fresh container: no packages installed by the RPM builds carry over.
            $checks = Join-Path $project 'tests'
            Invoke-Podman -Log (Join-Path $targetDir 'test-container.log') -Arguments @(
                'run', '--rm', '--arch', $Architecture, '--entrypoint', '/bin/bash',
                '-v', "${targetDir}:/results:rw,z", '-v', "${checks}:/checks:ro,z",
                $image, '/checks/test-target.sh'
            )
            $entry.Status = 'PASS'
            $entry.Stage = 'complete'
        } catch [System.OperationCanceledException], [System.Management.Automation.PipelineStoppedException] {
            throw
        } catch {
            $entry.Status = 'FAIL'
            $entry.Error = "$_"
            Write-Warning "$($entry.Target): $_"
        }
        Save-Summary
    }
} catch [System.OperationCanceledException], [System.Management.Automation.PipelineStoppedException] {
    Write-Warning 'Build interrupted.'
} catch {
    # Source-generation failures prevent any selected targets from starting.
    foreach ($entry in $summary.Values) {
        if ($entry.Status -eq 'SKIPPED') {
            $entry.Stage = 'setup-or-srpms'
            $entry.Error = "$_"
        }
    }
    Write-Warning "$_"
} finally {
    Save-Summary
    $summary.Values | Format-Table Target, Status, Stage -AutoSize | Out-Host
    Write-Host "SRPMs:   $sourceDir"
    Write-Host "Results: $resultDir"
}
if (@($summary.Values | Where-Object Status -ne 'PASS').Count) { exit 1 }
