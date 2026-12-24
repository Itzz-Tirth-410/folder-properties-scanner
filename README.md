# Folder Properties Scanner

[![Windows CI](https://github.com/Itzz-Tirth-410/folder-properties-scanner/actions/workflows/source-check.yml/badge.svg?branch=main)](https://github.com/Itzz-Tirth-410/folder-properties-scanner/actions/workflows/source-check.yml)
![Version](https://img.shields.io/badge/Version-1.1.3-blue)
![Platform](https://img.shields.io/badge/Platform-Windows-0078D4)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE)
![Language](https://img.shields.io/badge/Language-C%23-512BD4)

<img src="assets/FolderScanner_Icon.png" width="96" alt="Folder Properties Scanner icon" />

**A Windows desktop utility for automated file and folder metadata reporting.**

Folder Properties Scanner replaces repetitive manual Windows Properties checks with a single directory scan and structured CSV report. It is implemented with Windows PowerShell, embedded C#, .NET Framework and Windows Forms, and can be packaged as a Windows executable with PS2EXE.

Current version: **1.1.3** | Platform: **Windows x64**

## What it does

Select a local directory, mapped network drive or UNC share, and choose a separate local output folder. The scanner creates one report row for every immediate file or folder in the source. Each folder row summarizes its accessible nested files and subfolders. It reports logical file sizes in Windows-style units and exact bytes; it does not read or hash file contents.

- Local scans run without intentional throttling.
- Network and unidentified drives use configurable average enumeration pacing.
- Hidden and system items are included when accessible.
- A single background worker keeps the GUI available for cancellation.
- No fixed entry-count cutoff; an optional duration limit can be set to zero.
- Scan results distinguish complete and partial rows. A companion plain-text log records detected issues and elapsed time.
- Formula-like names are visibly prefixed with `TEXT: ` in the CSV; normal names remain unchanged.
- Reports use unique filenames with a whole-scan status to avoid silent overwrites.

## Application Screenshots

### Application Interface

![Folder Properties Scanner Interface](assets/application.png)

### Generated CSV Report

![Generated CSV Report](assets/csv-report.png)
## Architecture

```mermaid
flowchart TD
    A["Windows Forms GUI"] --> B["Background C# worker"]
    B --> C["Directory metadata enumeration"]
    C --> D["Per-item byte and count aggregation"]
    D --> E["Windows size formatting (shlwapi.dll)"]
    E --> F["CSV report"]
    B --> G["Scan status and diagnostic log"]
    A -->|"Cancel"| B
```

The application uses existing Windows file permissions and does not require administrator rights for ordinary accessible folders. It writes report and log files to the selected approved destination rather than editing source documents.

## Example report

Synthetic sample illustrating the report columns, not an exported company inventory.

| Name | Type | Size | Size in Bytes | Files Count | Folders Count | Scan Status | Issue Count |
| --- | --- | --- | ---: | ---: | ---: | --- | ---: |
| FolderA | Folder | 3.00 KB | 3082 | 3 | 1 | COMPLETE | 0 |
| Empty | Folder | 0 bytes | 0 | 0 | 0 | COMPLETE | 0 |
| root.bin | File | 12.0 KB | 12345 | 0 | 0 | COMPLETE | 0 |
| TEXT: =1+1 | File | 7 bytes | 7 | 0 | 0 | COMPLETE | 0 |

## Requirements

- Windows PowerShell 5.1 and compatible .NET Framework 4.7.2 or later.
- Windows Forms and the Windows shell size-formatting library.
- Permission to run the reviewed script under the applicable execution policy.
- PS2EXE for optional executable packaging; not needed to run the source.

## Run from source

Open Windows PowerShell in the repository root and run the reviewed script:

```powershell
& .\FolderScanner.ps1
```

1. Choose the source folder and a separate existing local report destination.
2. For network scans, select a rate accepted by the network owner; the default is 500 attempts/sec.
3. Set the time limit if needed. Set it to zero for an approved scan without a duration cutoff.
4. Select **Generate CSV Report** and use **Open Report** or **Open Error Log** once the scan finishes.

The documented scan-rate value is a pacing target for enumeration attempts, not a guaranteed SMB request or IOPS limit.

## Build the Windows EXE

Install or import PS2EXE using your approved software process. From the repository root:

```powershell
& .\build.ps1
```

This checks PowerShell syntax, compiles the embedded C# for validation, and writes `dist/FolderScanner.exe` with the custom application icon and version metadata. Close and back up an existing executable before building again. The output is unsigned; use your organization's approved signing and deployment process if required.

## Validation

**Local functional testing:** a synthetic dataset check on an earlier 1.1 release matched expected byte totals, nested file/folder counts, hidden-file inclusion, four report rows and a protected formula-like filename.

**Recorded performance observation:** version 1.1.2 visited **50,000 filesystem entries in 4.4 seconds** on a local Windows drive with native-speed scanning (about 11,364 entries/sec). That particular run stopped at its then-configured entry limit and was reported as partial; it was not a full-drive scan or a network benchmark. Version 1.1.3 removed the entry-count cutoff. Network throughput and the final unlimited-scan behavior still require validation.

To perform the source smoke check locally:

```powershell
& .\tests\Test-Source.ps1
```

The repository includes a Windows CI workflow using GitHub Actions to validate PowerShell syntax and embedded C# compilation automatically. The workflow has successfully passed validation on the main branch.

## Safe manual tests

Create a new synthetic test dataset using Windows PowerShell:

```powershell
& .\tests\Create-TestData.ps1
```

The script prints independent `Small`, `Large` and `Output` paths under a new temporary folder. Scan the printed Small source and select the printed Output location.

Expected Small report: 4 rows, 8 visited entries, 0 issues and the exact values in the example above. The Large example contains one folder with 300 nested files and 3,000 bytes. To test cancellation during native-speed scanning, use a sufficiently large synthetic dataset; cancellation may be delayed by a blocking filesystem request. To test network pacing, use a small approved test share.

## Security and limitations

- File and folder names are metadata but can still disclose confidential information. Keep generated CSV/log files, actual network paths, screenshots containing personal data and credentials out of this repository.
- Access-denied errors, deliberately skipped reparse points (including junctions and links), cancellation or a configured time cutoff can yield partial reports. The scanner never intentionally marks incomplete results as complete merely to hide warnings. A complete result means no detected issues, not proof of access to everything or a consistent snapshot.
- Network metadata requests can impact shared infrastructure. Pacing is per process and not a server-wide load control. Test approved scopes and rates with the network owner.
- The file system can change during scanning. Matching file counts and sizes does not verify file-content integrity.
- Spreadsheet formula protection reduces risk but is not a guarantee across spreadsheet programs or after re-saving. Use an explicit text import when working with untrusted names.
- The utility does not perform a formal security audit, privilege elevation, code signing or centralized policy enforcement.
- Windows runtime compatibility, performance on network drives and deployment approval must be validated for the intended environment.

## Repository structure

```text
FolderScanner.ps1              Application source
build.ps1                      Optional EXE build script
assets/                        Application icon files
tests/Create-TestData.ps1      Synthetic test fixture
tests/Test-Source.ps1          PowerShell / C# source smoke check
.github/workflows/             Windows source validation workflow
CHANGELOG.md                   Version history
.gitignore                     Excludes reports, build products and credentials
```

## License

No open-source license is specified in this package. Confirm the rights to share and license the project (including any employer or third-party rights) before publishing it publicly, and choose the appropriate license only with that authorization.
