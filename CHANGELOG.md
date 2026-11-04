# Changelog

All notable changes to this project are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-11-04

Initial release.

### Added
- Detection of every Microsoft Visual C++ Redistributable package and runtime (2005 to v14, x86 and x64) in the 32-bit and 64-bit registry views.
- Silent removal: setup bundles first, then the MSI packages, with a 10 minute timeout per uninstaller.
- Dry run mode, which lists the packages and the exact commands and changes nothing.
- Optional reinstall of the latest Visual C++ v14 Redistributable (x64 and x86) with winget.
- `remove-vcredist.bat` launcher with administrator elevation and a `[Y]` / `[R]` / `[D]` / `[N]` choice.
- Verification after the removal, log file, CSV report and exit codes (`0` success, `1` warnings, `2` fatal error).
- Unit tests and a GitHub Actions workflow (PSScriptAnalyzer, tests, dry run).

[1.0.0]: https://github.com/lorenzocaputodev/remove-vcredist/releases/tag/v1.0.0
