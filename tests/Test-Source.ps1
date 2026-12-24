# Source-only smoke test. Parses PowerShell and compiles embedded C#.
# Does not start the GUI, enumerate a directory, or produce scan reports.
[CmdletBinding()]
param([string]$SourcePath = (Join-Path $PSScriptRoot '..\FolderScanner.ps1'))
$ErrorActionPreference = 'Stop'
$SourcePath = (Resolve-Path -LiteralPath $SourcePath).Path
$tokens = $null
$errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($SourcePath,[ref]$tokens,[ref]$errors)
if ($errors.Count -gt 0) {
    $messages = ($errors | ForEach-Object {
        "Line $($_.Extent.StartLineNumber): $($_.Message)"
    }) -join [Environment]::NewLine
    throw "PowerShell syntax check failed:`n$messages"
}
Write-Host 'PowerShell syntax check passed.'
$source = [IO.File]::ReadAllText($SourcePath)
$match = [regex]::Match($source, '(?ms)-TypeDefinition @''\r?\n(?<code>.*?)\r?\n''@(?=\r?\n)')
if (-not $match.Success) { throw 'Embedded C# source was not found.' }
$code = $match.Groups['code'].Value
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not ('FolderScannerBusinessV113.App' -as [type])) {
    Add-Type -ReferencedAssemblies @('System.dll','System.Core.dll','System.Windows.Forms.dll','System.Drawing.dll') `
        -TypeDefinition $code -ErrorAction Stop
}
if (-not ('FolderScannerBusinessV113.App' -as [type])) {
    throw 'Expected application type was not compiled.'
}
Write-Host 'Embedded C# compilation check passed; application was not launched.'
