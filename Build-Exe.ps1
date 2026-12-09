<#
.SYNOPSIS
    Builds FasCertManager.exe from FasCertManager.ps1 using PS2EXE.

.EXAMPLE
    .\Build-Exe.ps1                  # normal exe (shows the "not administrator" banner when not elevated)
    .\Build-Exe.ps1 -RequireAdmin    # exe that always asks for UAC elevation at start
    .\Build-Exe.ps1 -IconFile .\FasCertManager.ico
    .\Build-Exe.ps1 -Version "0.3"
#>
param(
    [switch]$RequireAdmin,
    [string]$IconFile,
    [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Version,
    [string]$Source = (Join-Path $PSScriptRoot 'FasCertManager.ps1'),
    [string]$Output
)

if (-not $Version) {
    $Output = Join-Path $PSScriptRoot "FasCertManager.exe"
} else {
    $Output = Join-Path $PSScriptRoot "FasCertManager_v$Version.exe"
}

if (-not (Get-Module -ListAvailable ps2exe)) {
    Install-Module ps2exe -Scope CurrentUser -Force
}
Import-Module ps2exe

$p = @{
    InputFile   = $Source
    OutputFile  = $Output
    NoConsole   = $true          # no console window, GUI only
    STA         = $true          # required for WPF
    X64         = $true          # the Citrix FAS snap-in is 64-bit
    Title       = 'Citrix FAS Certificate Manager'
    Product     = 'Citrix FAS Certificate Manager'
    Description = 'Manage Citrix FAS user certificates'
    Version     = $Version
    Company     = "Curatec"
    Copyright   = "Copyright (c) 2026 Curatec. All rights reserved."
}

if ($RequireAdmin) { $p.RequireAdmin = $true }

# use FasCertManager.ico from the same folder unless another icon is given
if (-not $IconFile) {
    $default = Join-Path $PSScriptRoot 'FasCertManager.ico'
    if (Test-Path $default) { $IconFile = $default }
}

if ($IconFile) { $p.IconFile = $IconFile }

Invoke-ps2exe @p
if (Test-Path $Output) { Write-Host "Built: $Output" -ForegroundColor Green }
