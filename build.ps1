# Build an unsigned x64 Windows executable using an approved PS2EXE installation.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') {
    throw 'Run this build using Windows PowerShell 5.1.'
}
$source = Join-Path $PSScriptRoot 'FolderScanner.ps1'
$icon = Join-Path $PSScriptRoot 'assets\FolderScanner.ico'
$outDir = Join-Path $PSScriptRoot 'dist'
$output = Join-Path $outDir 'FolderScanner.exe'

# Reject missing or malformed sources before starting the packager.
& (Join-Path $PSScriptRoot 'tests\Test-Source.ps1')
Import-Module ps2exe -ErrorAction Stop
[void][IO.Directory]::CreateDirectory($outDir)
if (Test-Path -LiteralPath $output) {
    throw 'A previous dist\FolderScanner.exe exists. Close it and move it to a backup location before building again.'
}
Invoke-PS2EXE -inputFile $source -outputFile $output -iconFile $icon `
    -noConsole -STA -x64 -title 'Folder Properties Scanner - Developed by Tirth Modi' `
    -description 'Windows Directory Reporting Tool - Developed by Tirth Modi' `
    -product 'Folder Properties Scanner' -version '1.1.3.0' -ErrorAction Stop
if (-not (Test-Path -LiteralPath $output -PathType Leaf)) {
    throw 'No executable was created.'
}
Write-Host "Build output: $output"
Get-FileHash -Algorithm SHA256 -LiteralPath $output
