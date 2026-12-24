# Creates harmless synthetic test files in a NEW unique local directory.
# Does not alter permissions, delete anything, access a network, or touch existing files.
[CmdletBinding()]
param(
    [string]$BaseDir = [IO.Path]::GetTempPath(),
    [switch]$IncludeJunction
)
$ErrorActionPreference = 'Stop'
$BaseDir = [IO.Path]::GetFullPath($BaseDir)
if ($BaseDir.StartsWith('\\') -or
    (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($BaseDir))).DriveType -ne [IO.DriveType]::Fixed) {
    throw 'Choose a fixed local drive.'
}
if (-not (Test-Path -LiteralPath $BaseDir -PathType Container)) {
    throw 'BaseDir must already exist.'
}
$Root = Join-Path $BaseDir ('ScannerTest_' + [guid]::NewGuid().ToString('N').Substring(0,8))
[void][IO.Directory]::CreateDirectory($Root)
$Small = Join-Path $Root 'Small'
$Large = Join-Path $Root 'Large'
$Output = Join-Path $Root 'Output'
$A = Join-Path $Small 'FolderA'
$Nested = Join-Path $A 'Nested'
$Bulk = Join-Path $Large 'Bulk'
foreach ($dir in @($Small,$Large,$Output,$A,$Nested,(Join-Path $Small 'Empty'),$Bulk)) {
    [void][IO.Directory]::CreateDirectory($dir)
}
function Write-TestFile([string]$Path,[int]$Count) {
    $stream = [IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
    try { $stream.SetLength($Count) } finally { $stream.Dispose() }
}
Write-TestFile (Join-Path $A 'one.bin') 1024
Write-TestFile (Join-Path $Nested 'two.bin') 2048
$Hidden = Join-Path $Nested 'hidden.bin'
Write-TestFile $Hidden 10
[IO.File]::SetAttributes($Hidden,[IO.FileAttributes]::Hidden)
Write-TestFile (Join-Path $Small 'root.bin') 12345
Write-TestFile (Join-Path $Small '=1+1') 7
for ($i = 1; $i -le 300; $i++) {
    Write-TestFile (Join-Path $Bulk ('File_{0:D4}.bin' -f $i)) 10
}
if ($IncludeJunction) {
    $LinkTest = Join-Path $Root 'LinkTest'
    $LinkTarget = Join-Path $Root 'LinkTarget'
    [void][IO.Directory]::CreateDirectory($LinkTest)
    [void][IO.Directory]::CreateDirectory($LinkTarget)
    Write-TestFile (Join-Path $LinkTarget 'not_to_be_scanned.bin') 999
    Write-TestFile (Join-Path $LinkTest 'normal.bin') 5
    try {
        New-Item -ItemType Junction -Path (Join-Path $LinkTest 'Link') -Target $LinkTarget -ErrorAction Stop | Out-Null
        Write-Host "Junction test source: $LinkTest"
    } catch {
        Write-Warning "Junction could not be created; skip the link test. $($_.Exception.Message)"
    }
}
Write-Host ""
Write-Host "Small scan source : $Small"
Write-Host "Large scan source : $Large"
Write-Host "Report destination: $Output"
Write-Host ""
Write-Host 'Expected Small result: 4 rows, 8 visited entries, no issues.'
Write-Host 'FolderA: 3082 bytes / 3 files / 1 folder; Empty: 0 / 0 / 0.'
Write-Host 'root.bin: 12345 bytes; TEXT: =1+1: 7 bytes.'
Write-Host 'Expected Large result: Bulk = 3000 bytes / 300 files / 0 folders.'
Write-Host 'Set maximum entries to 100 for a PARTIAL report.'
