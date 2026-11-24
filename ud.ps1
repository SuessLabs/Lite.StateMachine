<#
.SYNOPSIS
Update Dependencies: restore pinned build artifacts, or explicitly upgrade Graphviz.
.EXAMPLE
./ud.ps1
.EXAMPLE
./ud.ps1 -Latest -WhatIf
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
  [switch] $Force
)

$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'scripts/Update-Graphviz.ps1') @PSBoundParameters
