# FAS Certificate Manager

A modern desktop tool (PowerShell + WPF) to view, export and delete the **user certificates** cached on
**Citrix Federated Authentication Service (FAS)** servers. It is a graphical front-end for the official Citrix FAS
PowerShell cmdlets, with light/dark themes, multi-server support and failover-aware deletion.

> **Disclaimer:** This is an independent tool and is not affiliated with or endorsed by Citrix. Deleting certificates
> affects live users. Always review the confirmation dialog before you delete. Use at your own risk.

---

## Table of contents

- [Features](#features)
- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Using the app](#using-the-app)
- [Failover handling](#failover-handling)
- [Settings and About](#settings-and-about)
- [Building an executable](#building-an-executable)
- [Command-line parameters](#command-line-parameters)
- [Files and data stored on disk](#files-and-data-stored-on-disk)
- [Technical details](#technical-details)
- [Security considerations](#security-considerations)
- [Troubleshooting](#troubleshooting)
- [Limitations](#limitations)
- [Repository contents](#repository-contents)
- [License](#license)

---

## Features

**Certificates**
- Lists all user certificates cached on a FAS server (`Get-FasUserCertificate`).
- Columns: user (UPN), rule, certificate definition, security context, expiry date and serial number.
- Live search box that filters on every column.
- Multi-select (Ctrl / Shift) for bulk actions.
- Configurable maximum number of certificates to load (default **5000**).

**Refresh**
- Refresh button with a progress bar: animated while the server is contacted, then a determinate bar while rows load.
- Data is fetched on a background runspace, so the window never freezes.
- Status bar shows the result, the server and the time of the last refresh.

**Connect to other FAS servers**
- Connect dialog with an **editable drop-down**: pick a known server or type any name by hand.
- The list contains previously used servers, servers reported by `Get-FasServer`, and the local machine. It shows 5
  entries and scrolls when there are more.
- Optional alternate credentials (user name and password) per connection.
- The app always uses the real server name; `localhost`, `127.0.0.1` and `.` are replaced by the machine's FQDN.

**Context menu** (right-click, double-click or keyboard)
- **Show certificate** (double-click or Enter): all properties returned by FAS plus decoded X.509 details when the
  certificate body is available (subject, issuer, validity, serial, thumbprint, signature algorithm), with a copy button.
- **Export certificate**: opens a *Save as* dialog. Default format is **Base-64 encoded X.509 (.cer)**; DER binary
  `.cer` is also available.
- **Delete certificate** (or the Delete key): shows a confirmation dialog first.

**Delete**
- Styled confirmation dialog listing the user, rule, server and **failover server**; *Cancel* is the default button.
- Also deletes the certificate on the user's **failover server** (see [Failover handling](#failover-handling)).
- Bulk delete for several selected certificates, with a per-server result summary.
- Refuses to run when no filter values are available, because `Remove-FasUserCertificate` without filters deletes
  **all** certificates.

**Administrator awareness**
- No blocking pop-up: a banner explains that the app should be started as administrator to see all certificates and
  offers a **Restart as administrator** button.

**Look and feel**
- Modern, rounded design with Segoe Fluent icons (falls back to Segoe MDL2 Assets on Windows 10).
- Light, dark or **follow-the-system** theme, switchable at runtime, including the title bar, dialogs, scrollbars and
  context menu.
- Dedicated Settings window (gear icon) and About page.
- Consistent styled dialogs instead of the grey Windows message boxes.
- Errors appear as a short message in the status bar (full text in the tooltip) instead of pop-ups.

---

## Requirements

| Requirement | Details |
|---|---|
| Operating system | Windows 10 / 11 or Windows Server 2016 and later |
| PowerShell | **Windows PowerShell 5.1** (`powershell.exe`). PowerShell 7 is **not** supported, see below |
| Citrix FAS module | Installed on the machine, normally on a FAS server or a machine with the FAS administration tools. The app loads the snap-in `Citrix.Authentication.FederatedAuthenticationService.V1` (falls back to a module with the same name) |
| Permissions | A FAS administrator account. Start the app elevated to see all certificates |
| Network | Access to the FAS server(s) you connect to |

**Why not PowerShell 7?** The Citrix FAS cmdlets are shipped as a PowerShell *snap-in* (`Add-PSSnapin`), and snap-ins
are not supported in PowerShell 7. The script detects PowerShell 7 and stops with a clear message. (The script
relaunches itself in `powershell.exe -STA` when started from another host.)

---

## Quick start

```powershell
# Run from Windows PowerShell 5.1, ideally as administrator
powershell.exe -STA -ExecutionPolicy Bypass -File .\FasCertManager.ps1

# Connect to a specific server on start
powershell.exe -STA -ExecutionPolicy Bypass -File .\FasCertManager.ps1 -Server fas01.contoso.local
```

If you start it without `-STA` (for example by double-clicking), the script relaunches itself with the right apartment
state automatically. To run without installing anything you can also build a standalone `.exe`, see
[Building an executable](#building-an-executable). Or download a prebuild `.exe` in the build folder.

---

## Using the app

| Action | How |
|---|---|
| Load / reload certificates | **Refresh** button |
| Connect to another server | **Connect** button, then pick or type a server name |
| Filter the list | Type in the search box |
| Show details | Double-click a row, press Enter, or right-click > *Show certificate* |
| Export | Right-click > *Export certificate...* (works for several rows, one save dialog per certificate) |
| Delete | Right-click > *Delete certificate*, or press Delete. Confirm in the dialog |
| Open settings | Gear icon next to *Refresh* |
| Restart elevated | *Restart as administrator* in the yellow banner |

Right-clicking a row selects it first, so the menu always acts on the row under the cursor.

### Export formats

| Choice | Result |
|---|---|
| Base-64 encoded X.509 (.cer) *(default)* | Text file between `-----BEGIN CERTIFICATE-----` and `-----END CERTIFICATE-----`, identical to the "Base-64 encoded X.509" option of the Windows export wizard |
| DER encoded binary X.509 (.cer) | Raw binary certificate |

If FAS does not return the certificate body for an entry, the app exports the entry's properties as a text file instead
and tells you.

Only the **public** certificate is exported. Private keys stay in FAS.

---

## Failover handling

Every user can have a primary and a **failover** FAS server, each holding its own cached copy of the certificate.
When you delete a certificate, the app removes it on both:

1. Looks up the failover server(s):
   - from a `Failover*` property on the certificate object, if FAS returns one; otherwise
   - with `Get-FasServerForUser -UserPrincipalNames <upn>` (the same call you would run by hand). The app only passes
     parameters that the installed cmdlet version actually supports, and retries with just
     `-UserPrincipalNames` if needed.
2. Excludes the server you are connected to (if you are connected to the failover, the primary is used instead).
3. Shows the result in the confirmation dialog (*Failover server: ...*). If the lookup fails, the reason is shown.
4. Runs `Remove-FasUserCertificate` on the connected server first, then on each failover server, using the same
   filters (user, rule, certificate definition and security context).
5. Reports the outcome per server. A failure on one server (for example an offline failover) does not stop the others.

Your account needs administrative rights on the failover server as well.

---

## Settings and About

Open the settings with the **gear icon** in the top-right corner.

**General**
- *Signed in as*: current account and whether the app is elevated.
- *Theme*: **System**, **Light** or **Dark**. *System* follows the Windows "app mode" setting and switches live (polled
  every 2 seconds). The choice is stored in `settings.json`.
- *Server history*: shows how many servers are remembered and lets you clear the list.
- *Desktop shortcut*: creates `FAS Certificate Manager.lnk` on the desktop. For the `.ps1` it points to
  `powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File <script>`; for the exe it points to
  the exe. `FasCertManager.ico` next to the app is used as the icon.

**About**
- Version, PowerShell version, FAS module status, connected server, account and theme, with a *Copy details* button.

---

## Building an executable

`Build-Exe.ps1` wraps the script into `FasCertManager.exe` using the free
[PS2EXE](https://github.com/MScholtes/PS2EXE) module (installed for the current user if missing).

```powershell
.\Build-Exe.ps1                  # normal exe (shows the admin banner when not elevated)
.\Build-Exe.ps1 -RequireAdmin    # exe that always asks for UAC elevation
.\Build-Exe.ps1 -IconFile .\other.ico
```

Build options used: no console window, STA, 64-bit (the FAS snap-in is 64-bit), version `1.0.0.0`. If
`FasCertManager.ico` is next to `Build-Exe.ps1` it is used automatically.

The exe still requires the Citrix FAS snap-in on the machine where it runs. Some antivirus products flag PS2EXE
executables; sign the exe or add an exclusion if that happens. Rebuild the exe whenever you change the script.

---

## Command-line parameters

| Parameter | Description |
|---|---|
| `-Server <name>` | FAS server to connect to on start. Defaults to the first server reported by `Get-FasServer`, otherwise the local machine's FQDN. `localhost` is never used |

The same parameter works for the compiled exe: `FasCertManager.exe -Server fas01.contoso.local`.

---

## Files and data stored on disk

The app stores two small JSON files for the current user. Nothing is written to the repository, the script folder or
the registry, and **no passwords or certificates are ever stored**.

| File | Location | Content |
|---|---|---|
| `settings.json` | `%APPDATA%\FasCertManager\settings.json` | `{ "theme": "system" }`, where theme is `system`, `light` or `dark` |
| `servers.json` | `%APPDATA%\FasCertManager\servers.json` | JSON array of the last 20 successfully connected server names, most recent first |

`%APPDATA%` normally expands to `C:\Users\<user>\AppData\Roaming`.

Example `servers.json`:

```json
[
  "fas01.contoso.local",
  "fas02.contoso.local"
]
```

- A server is added to `servers.json` only after a successful load.
- *Settings > Server history > Clear* deletes `servers.json`.
- Deleting either file simply resets that setting to its default.
- Exported certificates are written only where you choose in the save dialog.
- Alternate credentials typed in the Connect dialog are kept in memory for the session only.

---

## Technical details

**Architecture**
- Single script, no external dependencies besides the Citrix FAS snap-in: WPF UI defined in embedded XAML, logic in
  PowerShell.
- Shared XAML resource dictionary injected into every window (colours, buttons, text boxes, combo box, scrollbars,
  context menu, data grid), so all windows share one design language.
- Icons are glyphs from *Segoe Fluent Icons* / *Segoe MDL2 Assets*.

**Cmdlets used**

| Cmdlet | Purpose |
|---|---|
| `Get-FasUserCertificate` | List cached user certificates (`-Address`, `-MaximumRecordCount`, optional `-UserName`/`-Password`) |
| `Remove-FasUserCertificate` | Delete certificates, filtered by `-UserPrincipalName`, `-Rule`, `-CertificateDefinition`, `-SecurityContext` |
| `Get-FasServer` | Discover configured FAS servers for the Connect drop-down |
| `Get-FasServerForUser` | Determine the primary and failover server of a user |

**Threading model**
- The certificate query runs in a separate PowerShell runspace; a `DispatcherTimer` polls for completion and then
  adds rows to the grid in batches of 25, which drives the progress bar.
- Delete and export run on the UI thread (short operations) with a wait cursor.
- A second `DispatcherTimer` checks the Windows theme registry value every 2 seconds when the theme is *System*.

**Theming**
- All brushes are `DynamicResource` keys that are swapped at runtime for the light or dark palette; every open window
  is updated at once.
- System theme is read from
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\AppsUseLightTheme`.
- The title bar uses `DwmSetWindowAttribute` (`DWMWA_USE_IMMERSIVE_DARK_MODE`) from `dwmapi.dll`.

**Delete safety**
- Deletion uses filters, because `Remove-FasUserCertificate` has no certificate-ID parameter. If several certificates
  share the same user, rule, definition and security context, they are all removed.
- The app aborts when no filter value is available instead of calling the cmdlet without filters.

**Compiled mode**
- The script detects when it runs as a PS2EXE executable and adjusts "Restart as administrator" and the desktop
  shortcut accordingly.

---

## Security considerations

- Run the tool only from trusted locations and with a FAS administrator account.
- Deleting a certificate removes the certificate and its private key from FAS immediately. It does **not** revoke the
  certificate at the certification authority, and users with an active virtual smart card session may be affected. A
  new certificate can be issued the next time the user logs on.
- Passwords entered for alternate credentials are passed to the FAS cmdlets as plain strings (as the cmdlets require)
  and live in process memory until the app closes. Prefer running under an account that already has FAS access.
- Review the script before use in production, and test in a lab first.

---

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| "Access denied" / `FederatedAuthenticationServerFault` | The account has no rights on that FAS server. Start the app as administrator, or use *Connect > Use alternate credentials* with an authorized account |
| Status bar: "Citrix FAS module not available" | Run on a FAS server or install the FAS administration tools; use Windows PowerShell 5.1 |
| "Cannot reach the FAS server" | Check the server name, DNS and firewall. Hover over the status text for the full error |
| Failover shows "none found" | The user has no failover server assigned, or the lookup failed. The dialog shows the reason. Compare with `Get-FasServerForUser -UserPrincipalNames <upn> \| Format-List *` |
| Fewer certificates than expected | Raise the maximum under *Connect*, and start the app as administrator |
| Window does not start | Make sure you use `powershell.exe` (not `pwsh.exe`) and that execution policy allows the script (`-ExecutionPolicy Bypass`) |
| Exe flagged by antivirus | Typical for PS2EXE builds. Sign the exe or add an exclusion |

---

## Limitations

- Windows PowerShell 5.1 only (FAS snap-in limitation).
- Manages **user certificates** only, not FAS rules, authorization certificates or certificate definitions.
- The certificate body (and therefore export in certificate format and X.509 details) depends on what your FAS version
  returns from `Get-FasUserCertificate`.
- Failover discovery relies on `Get-FasServerForUser` or a failover property on the certificate object.
- "Pin to taskbar / start" is not offered because Windows does not allow apps to pin themselves.
- The app has not been tested against every FAS version; test in a lab before production use.

---

## Repository contents

| File | Description |
|---|---|
| `Prod\FasCertManager.ps1` | The application |
| `Build\prd\FasCertManager_v<version>.exe` | The application prebuild |
| `Build-Exe.ps1` | Builds `FasCertManager.exe` with PS2EXE |
| `Resources\Icon\FasCertManager.ico` | Multi-size application icon (16 to 256 px) |
| `Resources\Icon\FasCertManager-icon.png` | 1024 px version of the icon |
| `README.md` | This file |
| `LICENSE` | MIT license text |

---

## License

This project is licensed under the **MIT License**. See the [LICENSE](LICENSE) file in the root of the repository for
the full text.

The Citrix FAS PowerShell module and the Citrix names are the property of their respective owners and are not covered
by this license.