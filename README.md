![VC++ Redist Remover Banner](assets/Banner-Remove-VCRedist.png)

# VC++ Redist Remover for Windows

[![CI](https://img.shields.io/github/actions/workflow/status/lorenzocaputodev/remove-vcredist/ci.yml?branch=main&label=CI)](https://github.com/lorenzocaputodev/remove-vcredist/actions/workflows/ci.yml) [![Release](https://img.shields.io/github/v/release/lorenzocaputodev/remove-vcredist)](https://github.com/lorenzocaputodev/remove-vcredist/releases/latest) [![License](https://img.shields.io/github/license/lorenzocaputodev/remove-vcredist)](LICENSE) ![Platform](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D4)

Script that **removes every Microsoft Visual C++ Redistributable** installed on Windows 10 and Windows 11, from 2005 to the current v14 (2015 and later), both x86 and x64. Useful to clean up a system full of duplicated or broken runtimes and start fresh: it can preview everything first (dry run) and reinstall the latest runtime right after the removal.

## 📦 Project files

| File | Description |
|---|---|
| `remove-vcredist.bat` | Main script, run this one (elevation and confirmation) |
| `remove-vcredist.ps1` | Removal engine invoked by the batch script (must stay in the same folder) |
| `tests/remove-vcredist.tests.ps1` | Automated tests for the detection and command logic |
| `CHANGELOG.md` | Version history |

## ✨ Features

- ✅ Compatible with **Windows 10** and **Windows 11** (Windows PowerShell 5.1, built in)
- ✅ Automatic administrator elevation, with anti-loop protection and a clear error if it is denied
- ✅ Explicit choice before proceeding: **[Y]** remove, **[R]** remove and reinstall, **[D]** dry run, **[N]** cancel
- ✅ **Dry run**: lists every package and the exact command that would be run, and changes nothing
- ✅ Finds the packages in both the 64-bit and the 32-bit (`WOW6432Node`) registry views
- ✅ Also removes the orphan *Minimum Runtime* / *Additional Runtime* entries left behind by broken 2012 and 2013 installations
- ✅ Uninstalls the setup bundles first (`/uninstall /quiet /norestart`), then the MSI packages (`msiexec /x {GUID} /qn /norestart`), with a timeout so a stuck uninstaller cannot hang the script; if another installation is running, it waits and tries again
- ✅ Leaves alone the *Debug Runtime* packages of Visual Studio and the hidden components owned by a bundle
- ✅ Checks the system again at the end and reports anything still installed, hidden runtimes included
- ✅ **Reinstall** option: installs the latest Visual C++ v14 Redistributable (x64 and x86) with `winget`, after checking that `winget` works **before** removing anything
- ✅ Detailed log (`remove-vcredist-log.txt`), CSV report (`remove-vcredist-report.csv`) and exit codes that tell how the run went (see below)

## 🚀 Usage

1. Download **both** files (`remove-vcredist.bat` and `remove-vcredist.ps1`) into the same folder, or download the repository as a ZIP
2. Right-click `remove-vcredist.bat` and choose "Run as administrator" (or run it normally: it asks for elevation on its own)
3. **Recommended:** choose **[D]** first to preview what would be removed
4. Run it again and choose **[R]** to remove everything and reinstall the latest runtime, or **[Y]** to remove only
5. Restart your PC to complete the removal

> 💾 Save your work and close the open programs first: the ones that use these runtimes may stop working until the restart.

> ⚠️ **Warning:** many games and applications need the Visual C++ runtimes and **will not start** until they are installed again. Choose **[R]**, or reinstall them yourself afterwards (see below). Applications that ship an older runtime (for example 2008 or 2010) may ask you to reinstall that version too.

### From PowerShell

```powershell
# Preview, no administrator privileges needed
powershell -ExecutionPolicy Bypass -File .\remove-vcredist.ps1 -DryRun

# From an elevated PowerShell: remove everything and reinstall the latest runtime, no prompt
powershell -ExecutionPolicy Bypass -File .\remove-vcredist.ps1 -Force -Reinstall
```

| Parameter | Description |
|---|---|
| `-DryRun` | Lists what would be done and changes nothing |
| `-Reinstall` | After the removal, installs the latest v14 runtime with `winget` |
| `-Force` | Skips the confirmation prompt |
| `-OutputDir <folder>` | Where the log and the CSV report are written (default: the script folder) |

## 📋 Requirements

- Windows 10 or Windows 11
- Administrator privileges (not needed for the dry run)
- `winget` only for the reinstall option: if it is missing, the script stops before changing anything
- Both files in a **local** folder (a mapped network drive is not visible to the administrator session)

## 🔍 What exactly is removed

Every entry of *Programs and Features* (`HKLM\...\Uninstall`, 64-bit and 32-bit views) whose name starts with `Microsoft Visual C++` and contains `Redistributable` or `Runtime`, for example:

| Version | Typical entry |
|---|---|
| 2005 | `Microsoft Visual C++ 2005 Redistributable (x64)` |
| 2008 | `Microsoft Visual C++ 2008 Redistributable - x86 9.0.30729.6161` |
| 2010 | `Microsoft Visual C++ 2010 x64 Redistributable - 10.0.40219` |
| 2012 / 2013 | `Microsoft Visual C++ 2013 Redistributable (x64)`, `Microsoft Visual C++ 2013 x64 Minimum Runtime` |
| 2015 and later | `Microsoft Visual C++ 2015-2022 Redistributable (x64)`, `Microsoft Visual C++ v14 Redistributable (x64)` |

Not removed: the `Debug Runtime` packages (they belong to Visual Studio) and the hidden components (`SystemComponent = 1`) that are removed together with their setup bundle.

## 🛠️ How it works

1. **Scan**: reads the registry and lists the matching packages
2. **Bundles**: runs the cached setup of each bundle (2012 and later) in quiet mode
3. **MSI packages**: uninstalls the remaining packages with `msiexec /x` (with `MSIRESTARTMANAGERCONTROL=Disable`, so that Windows Installer does not close the open programs), skipping those already removed by their bundle
4. **Verification**: scans the registry again and reports anything still installed
5. **Reinstall** (optional): installs `Microsoft.VCRedist.2015+.x64` and `Microsoft.VCRedist.2015+.x86` with `winget`

### Exit codes

| Code | Meaning |
|---|---|
| `0` | Completed, nothing left behind |
| `2` | Fatal error, e.g. not administrator, 32-bit PowerShell or `winget` missing with `-Reinstall` (nothing was changed) |
| `10` | Completed with warnings (see the log) |

`1` is what PowerShell itself returns when it cannot run the script, for example because a company policy blocks it: nothing was changed. In version 1.0.0 it meant "completed with warnings".

### Log and report

Both are created next to the script (or in `%TEMP%` if that folder is not writable) and are recreated at each run:

- `remove-vcredist-log.txt`: everything that was found, run or skipped, with every warning
- `remove-vcredist-report.csv`: one row per package with its product code and the result (not created when there is nothing to report)

The paths in the log can contain your Windows user name: have a look before sharing it.

## 🧯 Troubleshooting

- **A package is still installed and Visual Studio is present**: the 2015+ runtime is in use by Visual Studio, which keeps it installed. Remove it from the Visual Studio Installer, or leave it.
- **`The system cannot find the file specified`**: the cached setup in `C:\ProgramData\Package Cache` was deleted. Install the same version again (or the latest one) and then run the script again.
- **`hidden runtime(s) still installed`**: they belong to another product, usually Visual Studio, or were left by a damaged setup.
- **`Failed (another installation is in progress)`**: the script already waited and tried again. Wait for Windows Update or the other installer to finish, then run the script again.

### Reinstall the runtimes manually

```powershell
winget install --id Microsoft.VCRedist.2015+.x64 --exact
winget install --id Microsoft.VCRedist.2015+.x86 --exact
```

Or download them from Microsoft: [x64](https://aka.ms/vc14/vc_redist.x64.exe) · [x86](https://aka.ms/vc14/vc_redist.x86.exe).

## 🧪 Development

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\remove-vcredist.tests.ps1
```

CI (GitHub Actions) also runs PSScriptAnalyzer, checks that the scripts are ASCII with CRLF line endings, and runs a dry run. The `.bat` and `.ps1` files are stored with CRLF and are **not** normalized by Git (see `.gitattributes`): keep them that way when editing.

## 🤝 Contributing

Pull requests and issue reports are welcome! If you find a Visual C++ package that is not detected or not removed, please open an issue (attach the dry-run log if you can).

## 📜 License

Distributed under the [MIT](LICENSE) license.

---

Made by [lorenzocaputodev](https://github.com/lorenzocaputodev)
