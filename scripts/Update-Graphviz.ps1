<#
.SYNOPSIS
Restores pinned Graphviz/font build assets, or explicitly upgrades the Graphviz WASI release.
.DESCRIPTION
The default operation downloads only missing or invalid locked assets into the ignored
output/dependencies/graphviz cache. It never selects a newer release implicitly.
Latest/ReleaseTag update the tracked manifest, notices, and source record after validation.
If GitHub has no published asset digest, an upgrade requires an explicit SHA256.
.EXAMPLE
./scripts/Update-Graphviz.ps1
.EXAMPLE
./scripts/Update-Graphviz.ps1 -Latest -WhatIf
.EXAMPLE
./scripts/Update-Graphviz.ps1 -ReleaseTag v0.1.5 -Sha256 37fafda7f34855e7deffcb7317c1970aeea7b82f7cf191b8919501fcb48e9e3a
#>
#Requires -Version 7.0

[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Restore')]
param(
  [Parameter(Mandatory, ParameterSetName = 'Latest')]
  [switch] $Latest,

  [Parameter(Mandatory, ParameterSetName = 'Release')]
  [ValidatePattern('^v\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?$')]
  [string] $ReleaseTag,

  [Parameter(ParameterSetName = 'Latest')]
  [Parameter(ParameterSetName = 'Release')]
  [ValidatePattern('^[a-fA-F0-9]{64}$')]
  [string] $Sha256,

  [Parameter(Mandatory, ParameterSetName = 'Verify')]
  [switch] $VerifyOnly,

  [Parameter(ParameterSetName = 'Restore')]
  [switch] $Force,

  [string] $ManifestPath = (Join-Path $PSScriptRoot '../source/Lite.StateMachine.DotGraph/Assets/graphviz-assets.json'),
  [string] $CacheDirectory = (Join-Path $PSScriptRoot '../output/dependencies/graphviz')
)

Set-StrictMode -Version Latest

$ErrorActionPreference = 'Stop'
$ManifestPath = [IO.Path]::GetFullPath($ManifestPath)
$CacheDirectory = [IO.Path]::GetFullPath($CacheDirectory)
$assetDirectory = Split-Path $ManifestPath
$headers = @{
  'User-Agent' = 'Lite.StateMachine.DotGraph-dependency-updater';
  Accept = 'application/vnd.github+json'
}

function Get-Sha256([string] $Path, [switch] $Text)
{
  if (-not $Text) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
  }

  # Git may convert notice line endings on checkout; compare canonical UTF-8/LF text.
  $content = [IO.File]::ReadAllText($Path).Replace("`r`n", "`n")
  $algorithm = [Security.Cryptography.SHA256]::Create()

  try {
    return ([BitConverter]::ToString($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($content)))).Replace('-', '').ToLowerInvariant()
  } finally {
    $algorithm.Dispose()
  }
}

function Test-Asset([string] $Path, [string] $ExpectedHash, [switch] $Text)
{
  return (Test-Path -LiteralPath $Path -PathType Leaf) -and ((Get-Sha256 $Path -Text:$Text) -eq $ExpectedHash)
}

function Assert-Descriptor($Descriptor)
{
  if ($Descriptor.sha256 -notmatch '^[a-fA-F0-9]{64}$') {
    throw "Invalid SHA-256 for $($Descriptor.fileName)."
  }

  if ($Descriptor.fileName -ne [IO.Path]::GetFileName($Descriptor.fileName) -or
      $Descriptor.fileName -match '[/\\:]' -or $Descriptor.fileName -in @('', '.', '..')) {
    throw "Asset fileName must be a plain filename: $($Descriptor.fileName)"
  }

  $uri = [Uri]$Descriptor.url
  if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https') {
    throw "Asset URL must use HTTPS: $($Descriptor.url)"
  }
}

function Write-Utf8([string] $Path, [string] $Content)
{
  [IO.File]::WriteAllText($Path, $Content.Replace("`r`n", "`n"), [Text.UTF8Encoding]::new($false))
}

function Get-Download([string] $Url, [string] $Destination)
{
  Write-Verbose "Downloading $Url"
  Invoke-WebRequest -Uri $Url -OutFile $Destination -Headers $headers -TimeoutSec 120 -MaximumRetryCount 2 | Out-Null
}

function Write-SourceRecord($Manifest)
{
  $graph = $Manifest.graphviz
  $font = $Manifest.font

  $record = @"
Bundled build assets (restored by ud.ps1; binaries are not stored in Git)
=====================================================================
Authoritative lock file: graphviz-assets.json

graphviz.wasm: Graphviz $($graph.version), WASI build $($graph.releaseTag)
SHA-256: $($graph.sha256)
Binary: $($graph.url)
Graphviz source: $($graph.sourceUrl)
Wrapper/build scripts: $($graph.buildUrl)
Licenses: Graphviz-LICENSE.txt, WasiGraphviz-LICENSE.txt, WasiGraphviz-NOTICE.txt
Upstream notices are preserved verbatim and may mention an older upstream version;
the lock file and release build script identify the selected version.

Tinos-Regular.ttf: Tinos $($font.version)
SHA-256: $($font.sha256)
Binary: $($font.url)
Source: $($font.sourceUrl)
License: Tinos-LICENSE.txt (SIL Open Font License 1.1)

The build verifies the locked hashes before embedding the binaries. NuGet consumers
receive the embedded assets and runtime dependencies and need no downloader.
Updating the lock file does not verify ABI/plugin compatibility: run the bundled
renderer suite and scripts/Test-DotGraphPackage.ps1 before releasing an update.
Execution dependency versions/licenses are declared in Directory.Packages.props
and their individual NuGet packages (Wasmtime, Svg.Skia, SkiaSharp/native assets).
"@

  Write-Utf8 (Join-Path $assetDirectory 'SOURCES.txt') ($record + "`n")
}

$manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
if ($manifest.schemaVersion -ne 1) {
  throw 'Unsupported Graphviz asset manifest schema.' }

if ($manifest.graphviz.fileName -ne 'graphviz.wasm' -or $manifest.font.fileName -ne 'Tinos-Regular.ttf') {
  throw 'Unexpected Graphviz/font asset filenames.'
}

foreach ($descriptor in @($manifest.graphviz, $manifest.font) + @($manifest.graphviz.notices) + @($manifest.font.notices)) {
  Assert-Descriptor $descriptor
}

$upgrading = $Latest -or -not [string]::IsNullOrEmpty($ReleaseTag)
if ($upgrading)
{
  $api = 'https://api.github.com/repos/pablormier/wasi-graphviz/releases/'
  $api += if ($Latest) { 'latest' } else { 'tags/' + [Uri]::EscapeDataString($ReleaseTag) }
  $release = Invoke-RestMethod -Uri $api -Headers $headers -TimeoutSec 60 -MaximumRetryCount 2
  $tag = [string]$release.tag_name

  if ($tag -notmatch '^v\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?$' -or $release.draft) {
    throw 'The selected release is not a published semantic-version tag.'
  }

  $binaries = @($release.assets | Where-Object { $_.name -eq 'graphviz.wasm' -and $_.state -eq 'uploaded' })

  if ($binaries.Count -ne 1) {
    throw "Release $tag must have exactly one uploaded graphviz.wasm asset." }

  $binary = $binaries[0]
  $digestProperty = $binary.PSObject.Properties['digest']
  $publishedHash = if ($null -ne $digestProperty -and $digestProperty.Value -match '^sha256:([a-fA-F0-9]{64})$') { $Matches[1] } else { $null }

  if (-not $Sha256)
  {
    if (-not $publishedHash) {
      throw 'GitHub has no SHA-256 digest for this asset. Review the release and supply -Sha256 explicitly.' }

    $Sha256 = $publishedHash
  }
  elseif ($publishedHash -and $Sha256 -ne $publishedHash)
  {
    throw 'The supplied -Sha256 disagrees with the digest published by GitHub.'
  }

  $raw = "https://raw.githubusercontent.com/pablormier/wasi-graphviz/$tag/"
  $buildScript = (Invoke-WebRequest -Uri ($raw + 'scripts/build_wasm.py') -Headers $headers -TimeoutSec 60).Content

  if ($buildScript -notmatch 'GRAPHVIZ_VERSION\s*=\s*"(?<version>\d+\.\d+\.\d+)"') {
    throw 'Could not determine the upstream Graphviz version from the release build script. Review this release manually.'
  }

  $version = $Matches.version
  Write-Host "Selected WASI $tag / Graphviz $version (currently $($manifest.graphviz.releaseTag) / $($manifest.graphviz.version))."
  # Refuse to overwrite local notice edits during a dependency upgrade.

  foreach ($notice in @($manifest.graphviz.notices))
  {
    if (-not (Test-Asset (Join-Path $assetDirectory $notice.fileName) $notice.sha256 -Text)) {
      throw "Local notice has changes or is missing: $($notice.fileName). Restore or review it before upgrading."
    }
  }

  $manifest.graphviz.version = $version
  $manifest.graphviz.releaseTag = $tag
  $manifest.graphviz.url = [string]$binary.browser_download_url
  $manifest.graphviz.sha256 = $Sha256.ToLowerInvariant()
  $manifest.graphviz.sourceUrl = "https://gitlab.com/graphviz/graphviz/-/tree/$version"
  $manifest.graphviz.buildUrl = "https://github.com/pablormier/wasi-graphviz/tree/$tag"
  $manifest.graphviz.notices[0].url = $raw + 'src/wasi_graphviz/assets/GRAPHVIZ_LICENSE'
  $manifest.graphviz.notices[1].url = $raw + 'LICENSE'
  $manifest.graphviz.notices[2].url = $raw + 'NOTICE'

  Assert-Descriptor $manifest.graphviz
}

if (-not $VerifyOnly -and -not $PSCmdlet.ShouldProcess($CacheDirectory, $(if ($upgrading)
  { 'Download and lock selected Graphviz release' }
  else {'Restore pinned Graphviz build assets' })))
{
  return
}

if ($VerifyOnly)
{
  foreach ($descriptor in @($manifest.graphviz, $manifest.font))
  {
    $path = Join-Path $CacheDirectory $descriptor.fileName
    if (-not (Test-Asset $path $descriptor.sha256)) {
      throw "Missing or invalid cached asset: $path. Run ./ud.ps1 to restore it." }
  }

  foreach ($notice in @($manifest.graphviz.notices) + @($manifest.font.notices))
  {
    if (-not (Test-Asset (Join-Path $assetDirectory $notice.fileName) $notice.sha256 -Text)) {
      throw "Missing or invalid notice: $($notice.fileName)" }
  }

  Write-Host "Verified Graphviz $($manifest.graphviz.version) and font assets (offline)."
  return
}

[void][IO.Directory]::CreateDirectory($CacheDirectory)
$lock = $null
$watch = [Diagnostics.Stopwatch]::StartNew()
while ($null -eq $lock)
{
  try
  {
    $lock = [IO.File]::Open((Join-Path $CacheDirectory '.restore.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
  }
  catch [IO.IOException]
  {
    if ($watch.Elapsed.TotalSeconds -ge 60) {
      throw 'Timed out waiting for another Graphviz asset restore.' }

    Start-Sleep -Milliseconds 200
  }
}

$staged = [Collections.Generic.List[object]]::new()

try
{
  foreach ($descriptor in @($manifest.graphviz, $manifest.font))
  {
    $destination = Join-Path $CacheDirectory $descriptor.fileName
    if (-not $Force -and (Test-Asset $destination $descriptor.sha256)) {
      continue }

    $temporary = Join-Path $CacheDirectory ([IO.Path]::GetRandomFileName())
    $staged.Add(@{ temporary = $temporary; destination = $destination })

    Get-Download $descriptor.url $temporary

    if (-not (Test-Asset $temporary $descriptor.sha256)) {
      throw "SHA-256 verification failed for $($descriptor.fileName). Existing assets/manifest have not been replaced." }

    if ($descriptor.fileName -eq 'graphviz.wasm')
    {
      $magic = [IO.File]::ReadAllBytes($temporary)

      if ($magic.Length -lt 8 -or [BitConverter]::ToString($magic, 0, 8) -ne '00-61-73-6D-01-00-00-00') {
        throw 'The downloaded artifact is not a WASM 1.0 module.' }
    }
  }

  foreach ($notice in @($manifest.graphviz.notices) + @($manifest.font.notices))
  {
    $destination = Join-Path $assetDirectory $notice.fileName
    $refresh = $upgrading -and $notice.fileName -ne 'Tinos-LICENSE.txt'

    if (-not $refresh -and (Test-Asset $destination $notice.sha256 -Text)) {
      continue }

    if (-not $refresh -and -not $Force -and (Test-Path -LiteralPath $destination)) {
      throw "Tracked notice differs from the lock file: $($notice.fileName). Restore/review local changes, or use -Force to restore the pinned notice."
    }

    $temporary = Join-Path $CacheDirectory ([IO.Path]::GetRandomFileName())
    $staged.Add(@{ temporary = $temporary; destination = $destination })
    Get-Download $notice.url $temporary

    if ([string]::IsNullOrWhiteSpace([IO.File]::ReadAllText($temporary))) {
      throw "Downloaded notice is empty: $($notice.fileName)." }

    if ($refresh) {
      $notice.sha256 = Get-Sha256 $temporary -Text }
    elseif (-not (Test-Asset $temporary $notice.sha256 -Text)) {
      throw "SHA-256 verification failed for notice $($notice.fileName)." }
  }

  # All downloads have passed validation before any existing artifact is replaced.
  foreach ($file in $staged) {
    Move-Item -LiteralPath $file.temporary -Destination $file.destination -Force }

  if ($upgrading)
  {
    $temporaryManifest = Join-Path $CacheDirectory ([IO.Path]::GetRandomFileName())

    try {
      Write-Utf8 $temporaryManifest (($manifest | ConvertTo-Json -Depth 10) + "`n")
      Move-Item -LiteralPath $temporaryManifest -Destination $ManifestPath -Force
    } finally {
      if (Test-Path -LiteralPath $temporaryManifest) { Remove-Item -LiteralPath $temporaryManifest -Force }
    }

    Write-SourceRecord $manifest
  }

  Write-Host "Graphviz $($manifest.graphviz.version) and font assets are ready in $CacheDirectory."
}
finally
{
  foreach ($file in $staged) {
    if (Test-Path -LiteralPath $file.temporary) { Remove-Item -LiteralPath $file.temporary -Force }
  }

  $lock.Dispose()
}
