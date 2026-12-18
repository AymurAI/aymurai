# AymurAI desktop shortcut for Windows clients
Language: **English** | [Español](README.es.md)

Tooling to put a shortcut to the AymurAI web app (`https://aymurai2.jusbaires.gob.ar`)
on the desktop of every Windows PC in an organization, pushed from a central point:
an Active Directory Group Policy Object (GPO), a software distribution tool, or
Ansible. We rehearsed the GPO and Ansible paths in a lab with Windows Server 2022
and Windows 11 ([`lab/`](lab/)); we have not tested Windows 10. The full operator
guide (for the PJCABA IT team) is in [README.es.md](README.es.md), with a glossary
of the Windows administration terms; this page summarizes it.

| File | Purpose |
|---|---|
| [`Install-AymuraiShortcut.ps1`](Install-AymuraiShortcut.ps1) | Creates, updates, checks (`-Status`) or removes (`-Uninstall`) the shortcut on one PC. Idempotent, so it can run at every startup. Windows PowerShell 5.1 and PowerShell 7. |
| [`aymurai.ico`](aymurai.ico) | Shortcut icon, shipped next to the script. |
| [`gpo/New-AymuraiStartupGpo.ps1`](gpo/New-AymuraiStartupGpo.ps1) | Builds the GPO that runs the script at every computer startup from the domain's NETLOGON share. Supports `-WhatIf`. |
| [`ansible/`](ansible/) | Push over WinRM (Windows Remote Management), for PCs outside the domain or a pilot. |
| [`tests/`](tests/) | Pester tests (run in CI on Windows PowerShell 5.1 and PowerShell 7). |
| [`lab/`](lab/) | Vagrant + Docker lab: HTTPS stub server, domain controller, domain-joined Windows 11 client. |

## Behaviour

- Writes `AymurAI` to the public desktop (`C:\Users\Public\Desktop`), which every
  user of the PC sees.
- With a machine-wide Chrome install (under `Program Files` or `Program Files (x86)`),
  the shortcut launches `chrome.exe --app=<url>` (own window, no tabs or address
  bar); otherwise Edge the same way; otherwise a `.url` file that opens a tab in the
  default browser.
- `-Browser Chrome` or `-Browser Edge` always uses that browser. Where it is not
  installed machine-wide, the script does not fall back to the other one: it writes
  the `.url`. `-Browser Default` always writes the `.url`.
- Leaves a correct shortcut untouched; rewrites a missing, stale or tampered one.
- Takes the icon from `aymurai.ico` next to the script, else downloads
  `<url>/favicon.ico`; with neither, the shortcut shows the browser's icon.
- Logs to `C:\ProgramData\AymurAI\shortcut.log`, failures on a line starting with
  `ERROR:`. Exit codes: `0` ok, `1` error, `2` (`-Status` only) missing or out of
  date. `-Status` compares against its own `-Url` and `-Browser`, so pass the values
  the shortcut was installed with.
- `-Uninstall` removes the shortcut and the icon; `C:\ProgramData\AymurAI` stays,
  with the log.

## Distribution options

1. **GPO startup script** (recommended with Active Directory):
   `gpo/New-AymuraiStartupGpo.ps1 -LinkTarget <distinguished name of a pilot OU>`.
   Every run rewrites the startup script parameters from its own arguments: repeat
   `-Url`, `-Browser`, `-SkipWaitForNetwork`, `-GpoName` and `-ShareFolder` on later
   runs, or they revert to the defaults. Point `-GpoName` only at a new GPO or one
   this script created: each run disables its user settings and replaces its startup
   script list.
2. **GPO Preferences > Shortcuts**: no script. With the Update action it is
   re-applied at every policy refresh, so it restores a deleted shortcut, but it
   opens a tab in the default browser and does not pick Chrome or Edge.
3. **Configuration Manager (SCCM), Intune, PDQ Deploy**: the install and uninstall
   commands, plus a file detection rule (`AymurAI.lnk` or `AymurAI.url` on the public
   desktop). `-Status` does not work as a detection script: SCCM reads exit code `2`
   as a failure, not as "not installed", and the detection script runs without the
   rest of the package. If the tool runs commands from a 32-bit process, as Intune
   does for Win32 apps, call `%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe`;
   from 32-bit PowerShell the script may miss a 64-bit Chrome and use Edge.
4. **Ansible over WinRM**: `ansible-playbook -i inventory.yml ansible/deploy-shortcut.yml`.
   The example inventory uses Kerberos, for domain PCs; for PCs outside the domain,
   set `ansible_winrm_transport: ntlm` with a local administrator account.

## Before rolling out

- The hostname resolves on the internal DNS, client PCs trust the TLS certificate,
  and the host is in the proxy bypass list.
- If the files came in a ZIP downloaded from the internet, run
  `Get-ChildItem -Recurse | Unblock-File` in the extracted folder.
- Check `Get-ExecutionPolicy -List` on a client. A `MachinePolicy` other than
  `Undefined` comes from a GPO and overrides `-ExecutionPolicy Bypass`. `AllSigned`
  needs the script signed at the source (the NETLOGON copy is replaced on every run),
  with the signing certificate in the clients' Trusted Publishers store. Under
  `RemoteSigned` or `Unrestricted`, PowerShell may treat NETLOGON as an internet
  location and refuse an unsigned script. `Restricted` blocks every script.

## Testing

- **Unit:** `Invoke-Pester ./tests -Output Detailed` on Windows; on Linux, through the
  `mcr.microsoft.com/powershell` image (the `.lnk` cases are skipped there).
- **Lab:** `lab/` reproduces client ↔ server on an isolated network. It needs
  Vagrant 2.4 with `vagrant-libvirt` and about 50 GB of disk; box versions and
  libvirt notes are in the Spanish guide. Bring it up with `./server/gen-certs.sh`,
  `docker compose -f server/compose.yml -p aymurai-lab up -d` and
  `vagrant up --no-parallel`, then check the GPO path (`vagrant reload cli01` +
  `lab/verify/Assert-AymuraiClient.ps1`) and the Ansible push path. The scenario
  list is in [README.es.md](README.es.md#nivel-2-laboratorio-cliente--servidor).
