# Changelog

All notable changes to this project are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [1.1.0] - 2026-12-29

### Added
- The final check also reports the hidden runtimes that are still installed.
- When another installation is in progress, the script waits and tries again, up to three times.
- Notice to save your work and close the open programs.

### Changed
- With the reinstall option, `winget` is checked first: if it does not work, the script stops before removing anything.
- Exit code for "completed with warnings" is now `10`. `1` is what PowerShell returns when it cannot run the script at all, and the two cases could not be told apart.
- MSI packages are removed without letting Windows Installer close the open programs.
- The log no longer contains the computer and user name.

### Fixed
- A damaged registry entry of any other program hid every package: the script reported "nothing to remove".
- Pressing Ctrl+C at the menu and then answering `N` started the removal.
- Nothing happened after the administrator prompt when the folder name contained characters such as `&` or `^`; scripts on a network drive now get a clear message.
- The reinstall failed if the Microsoft Store source of winget did not answer, and could wait forever.
- With a single package, its number and name were not shown.
- From the 32-bit PowerShell the 64-bit packages were not seen: the script now stops with an error.
- The CSV report hid the real reason of a failure, and an old report was left next to a new log.
- A relative `-OutputDir` could put the log and the report in two different folders.
- After a timeout, the child processes of a stuck uninstaller were left running.
- The unit tests could pass even if a function was missing.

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

[1.1.0]: https://github.com/lorenzocaputodev/remove-vcredist/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/lorenzocaputodev/remove-vcredist/releases/tag/v1.0.0
