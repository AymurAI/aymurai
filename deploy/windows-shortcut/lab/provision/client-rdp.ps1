# Habilita el Escritorio remoto en cli01 y permite entrar a un usuario del dominio,
# para comprobar a simple vista el acceso directo desde el equipo anfitrión.
param(
    [Parameter(Mandatory)] [string] $Domain,
    [string] $User = 'agente1'
)
$ErrorActionPreference = 'Stop'

Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' `
    -Name fDenyTSConnections -Value 0
Get-NetFirewallRule -Group '@FirewallAPI.dll,-28752' | Enable-NetFirewallRule

$netbios = ($Domain -split '\.')[0].ToUpperInvariant()
$member = "$netbios\$User"
# S-1-5-32-555 es "Usuarios de escritorio remoto" en cualquier idioma de Windows.
$group = Get-LocalGroup -SID 'S-1-5-32-555'
$already = Get-LocalGroupMember -Group $group |
    Where-Object { $_.Name -eq $member }
if (-not $already) {
    Add-LocalGroupMember -Group $group -Member $member
    Write-Output "$member agregado a $($group.Name)."
} else {
    Write-Output "$member ya estaba en $($group.Name)."
}
