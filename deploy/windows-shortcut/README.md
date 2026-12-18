# AymurAI desktop shortcut for Windows clients
Language: **English** | [Español](README.es.md)

Tooling to put a shortcut to the AymurAI web app (`https://aymurai2.jusbaires.gob.ar`)
on the desktop of every Windows 10/11 PC in an organization, pushed from a central
point. The full operator guide (for the PJCABA IT team) is in
[README.es.md](README.es.md); this page summarizes it.

| File | Purpose |
|---|---|
| [`Install-AymuraiShortcut.ps1`](Install-AymuraiShortcut.ps1) | Creates, updates, checks (`-Status`) or removes (`-Uninstall`) the shortcut on one PC. Idempotent; Windows PowerShell 5.1 and PowerShell 7. |
| [`aymurai.ico`](aymurai.ico) | Shortcut icon, shipped next to the script. |
| [`gpo/New-AymuraiStartupGpo.ps1`](gpo/New-AymuraiStartupGpo.ps1) | Builds the AD GPO that runs the script at every computer startup from NETLOGON. Supports `-WhatIf`. |
| [`ansible/`](ansible/) | Push over WinRM, without a domain. |
| [`tests/`](tests/) | Pester tests (run in CI on Windows PowerShell 5.1 and PowerShell 7). |
| [`lab/`](lab/) | Vagrant + Docker lab: HTTPS stub server, domain controller, domain-joined Windows 11 client. |

## Behaviour

- Writes `AymurAI` to the public desktop (`C:\Users\Public\Desktop`).
- With a machine-wide Chrome install, the shortcut launches `chrome.exe --app=<url>`
  (own window, no tabs or address bar); otherwise Edge the same way; otherwise a
  `.url` file for the default browser. `-Browser Chrome|Edge|Default` pins the choice.
- Leaves a correct shortcut untouched, rewrites a stale or tampered one.
- Logs to `C:\ProgramData\AymurAI\shortcut.log`. Exit codes: `0` ok, `1` error,
  `2` (`-Status` only) missing or out of date.

## Distribution options

1. **GPO startup script** (recommended with AD): `gpo/New-AymuraiStartupGpo.ps1 -LinkTarget <pilot OU DN>`.
2. **GPO Preferences > Shortcuts**: no script, plain browser-tab shortcut.
3. **SCCM / Intune / PDQ**: install and uninstall commands, plus `-Status` as the detection rule.
4. **Ansible over WinRM**: `ansible-playbook -i inventory.yml ansible/deploy-shortcut.yml`.

Before rolling out: the hostname resolves on the internal DNS, the TLS certificate
is trusted by client PCs, the host is in the proxy bypass list, and the script is
signed if a GPO enforces `AllSigned`.

## Testing

- **Unit:** `Invoke-Pester ./tests -Output Detailed` on Windows; on Linux, through the
  `mcr.microsoft.com/powershell` image (the `.lnk` cases are skipped there).
- **Lab:** `lab/` reproduces client ↔ server on an isolated network. It needs
  Vagrant 2.4 with `vagrant-libvirt` and about 50 GB of disk; box versions and
  libvirt notes are in the Spanish guide. Bring it up with `./server/gen-certs.sh`,
  `docker compose -f server/compose.yml up -d` and `vagrant up --no-parallel`, then check the GPO path (`vagrant reload cli01` +
  `lab/verify/Assert-AymuraiClient.ps1`) and the Ansible push path. The scenario
  list is in [README.es.md](README.es.md#nivel-2-laboratorio-cliente--servidor).
