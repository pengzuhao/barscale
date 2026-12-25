# Security Policy

## Privacy & Local-First Threat Model

**BarScale** is a 100% local macOS desktop utility with zero third-party dependencies:

- **Zero Network Activity**: BarScale never makes outbound HTTP requests, collects telemetry, sends crash reports, or syncs data to external servers.
- **Local-Only Persistence**: Zone assignments, trigger preferences, and hotkey bindings are stored exclusively in local `UserDefaults` (`com.barscale.app`). Menu bar spacing overrides are stored in your local macOS user/host `CFPreferences`.
- **No Credential Access**: BarScale never reads Keychain secrets, browser passwords, SSH keys, or personal documents.

## macOS Permissions & Trust Boundaries

BarScale adheres to least-privilege access and keeps every privileged API strictly scoped:

| Capability / Permission | Exact Scope in BarScale | Safeguards |
|---|---|---|
| **Full Disk Access** *(recommended)* | Read-only reads of `com.apple.MenuBar.plist` and `group.com.apple.controlcenter.plist` (plus read-only existence probe on `Bookmarks.plist`) to discover running menu bar app Bundle IDs and order. | Never writes to system containers or user files; never reads file contents outside those preference plists. |
| **Accessibility / Device Control & Data Access** *(optional)* | Read-only queries to `AXExtrasMenuBar` attributes (`kAXChildrenAttribute`, `kAXPositionAttribute`) of running applications. | Never injects synthetic clicks, keystrokes, or window mutations into other processes. |
| **Carbon Global Hotkeys** | Registers up to 3 explicit user-defined modifier + key shortcuts via `RegisterEventHotKey`. | Does not install global keyboard logging taps or inspect arbitrary typed text. |
| **macOS 27 `MenuBarClientCore` Assertion** | Dynamically loaded via `dlopen` only on macOS 27+ to control menu bar icon visibility by Bundle ID. | Scoped solely to menu bar presentation; macOS automatically invalidates the assertion and restores 100% of icons if BarScale exits or crashes. Soft-degrades safely on macOS 15–26. |
| **TCC Cache Reset (`tccutil`)** | Runs `/usr/bin/tccutil reset Accessibility com.barscale.app` or `SystemPolicyAllFiles com.barscale.app` only when explicitly clicked by the user in the **Permissions** tab. | Strictly scoped to BarScale's own Bundle ID; never touches permissions of any other app. |
| **Menu Bar Spacing Refresh** | Calls `NSRunningApplication.terminate()` on `ControlCenter` and `SystemUIServer` when the user clicks **Refresh System Menu Bar** or chooses a spacing preset from the context menu. | Uses graceful termination so `launchd` immediately relaunches both system UI processes without requiring root/sudo privileges. |

## Distribution & Binary Verification

- Official release artifacts (`BarScale-<tag>.dmg`, `BarScale-<tag>.zip`, and `SHA256SUMS.txt`) are built reproducibly in GitHub Actions (`.github/workflows/release.yml`) directly from tagged source commits.
- Release bundles are ad-hoc signed with a fixed designated requirement (`designated => identifier "com.barscale.app"`). Verify downloaded artifacts against `SHA256SUMS.txt` using `shasum -a 256 -c SHA256SUMS.txt` before installation.

## Supported Versions

Security fixes are applied to the latest release on the `main` branch.

| Version | Supported |
|---|---|
| Latest `v*` release / `main` | Yes |
| Older releases | No |

## Reporting a Vulnerability

If you discover a security or privacy issue (such as unintended file reads, privilege escalation, TCC bypass, or supply-chain/workflow risks):

1. **Do not** open a public GitHub Issue with exploit details.
2. Report it privately through [GitHub Security Advisories](https://github.com/pengzuhao/barscale/security/advisories/new) on the `pengzuhao/barscale` repository.
3. Include macOS version, BarScale version/commit SHA, reproduction steps, and potential impact.

We aim to acknowledge reports within **72 hours** and provide a remediation plan or fix timeline as soon as the issue is verified.
