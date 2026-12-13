<#
.SYNOPSIS
Builds the solution and stages both NuGet packages and their symbols in publish/.
#>
#Requires -Version 7.0

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repository = [IO.Path]::GetFullPath($PSScriptRoot)
$solution = Join-Path $repository 'Lite.StateMachine.slnx'
$staging = Join-Path $repository 'output/nuget-packages'
$publish = Join-Path $repository 'publish'
$dotnet = (Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$projects = @(
  (Join-Path $repository 'source/Lite.StateMachine/Lite.StateMachine.csproj'),
  (Join-Path $repository 'source/Lite.StateMachine.DotGraph/Lite.StateMachine.DotGraph.csproj')
)

function Invoke-DotNetBuildStep([string[]] $Arguments) {
  & $dotnet @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "dotnet $($Arguments -join ' ') failed with exit code $LASTEXITCODE."
  }
}

function Get-PackageArtifacts([string] $Directory) {
  Get-ChildItem -LiteralPath $Directory -File |
    Where-Object { $_.Name -match '^Lite\.StateMachine(?:\.DotGraph)?\.\d.*\.s?nupkg$' }
}

Push-Location $repository
try {
  # dotnet clean removes compiled outputs while retaining the verified Graphviz cache.
  foreach ($configuration in @('Debug', 'Release')) {
    Invoke-DotNetBuildStep -Arguments @('clean', $solution, '--configuration', $configuration)
  }
  Invoke-DotNetBuildStep -Arguments @('build', $solution, '--configuration', 'Release')

  [void][IO.Directory]::CreateDirectory($staging)
  foreach ($artifact in @(Get-PackageArtifacts $staging)) {
    Remove-Item -LiteralPath $artifact.FullName -Force
  }

  # Use each project's own version metadata; do not force a shared package version.
  foreach ($project in $projects) {
    Invoke-DotNetBuildStep -Arguments @('pack', $project, '--configuration', 'Release', '--no-build', '--output', $staging)
  }

  # Replace staged release packages only once both projects pack successfully.
  [void][IO.Directory]::CreateDirectory($publish)
  foreach ($artifact in @(Get-PackageArtifacts $publish)) {
    Remove-Item -LiteralPath $artifact.FullName -Force
  }
  foreach ($artifact in @(Get-PackageArtifacts $staging)) {
    Copy-Item -LiteralPath $artifact.FullName -Destination $publish
    Write-Output "Created $($artifact.Name)"
  }
  Write-Output "Packages are ready in $publish"
} finally {
  Pop-Location
}
