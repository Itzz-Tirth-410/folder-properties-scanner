# Changelog

## 1.1.3

- Removed the maximum-entry cutoff.
- Made the duration limit optional (zero disables the duration cutoff).
- Updated elapsed-time display for longer scans.
- Retained network pacing, cancellation, partial-result status and diagnostic logging.

## 1.1.2

- Removed artificial pacing delays for local drives.
- Introduced configurable, batched network enumeration pacing.
- Recorded a local test of 50,000 visited entries in 4.4 seconds; this was an entry-limited, partial scan.

## 1.1.1

- Removed the mandatory authorization checkbox.
- Adjusted GUI layout and window sizing.
- Retained the scanning engine and safety controls.

## 1.1

- Added background scanning, cancellation, diagnostic logs and per-row scan status.
- Added bounded scan rate, time and entry controls, source/output validation, link handling and CSV filename protection.

## 1.0

- Initial PowerShell/Windows Forms metadata reporting tool with Windows-style sizes, exact byte counts and timestamped CSV export.
