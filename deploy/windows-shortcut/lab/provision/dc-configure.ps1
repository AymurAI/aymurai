# Prepara el dominio de laboratorio: nombre DNS del servidor de AymurAI, OU de
# equipos, un usuario común y la GPO real (la misma que usaría IT del PJCABA).
param(
    [Parameter(Mandatory)] [string] $HostIp,
    [Parameter(Mandatory)] [string] $AppUrl,
    [Parameter(Mandatory)] [string] $ClientOu,
    [Parameter(Mandatory)] [string] $UserPassword
)
$ErrorActionPreference = 'Stop'

$domain = Get-ADDomain
$dnsRoot = $domain.DNSRoot
$appHost = ([Uri] $AppUrl).Host
$appLabel = $appHost.Substring(0, $appHost.Length - $dnsRoot.Length - 1)

if (-not (Get-DnsServerResourceRecord -ZoneName $dnsRoot -Name $appLabel -ErrorAction SilentlyContinue)) {
    Add-DnsServerResourceRecordA -ZoneName $dnsRoot -Name $appLabel -IPv4Address $HostIp
}

$ouName = ($ClientOu -split ',')[0] -replace '^OU=', ''
if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$ClientOu'")) {
    New-ADOrganizationalUnit -Name $ouName -Path $domain.DistinguishedName -ProtectedFromAccidentalDeletion $false
}

# Usuario sin privilegios, para comprobar lo que ve un agente judicial.
if (-not (Get-ADUser -Filter "SamAccountName -eq 'agente1'")) {
    New-ADUser -Name 'agente1' -SamAccountName 'agente1' -Enabled $true -PasswordNeverExpires $true `
        -AccountPassword (ConvertTo-SecureString $UserPassword -AsPlainText -Force)
}

& 'C:\lab\deploy\gpo\New-AymuraiStartupGpo.ps1' -Url $AppUrl -SourceFolder 'C:\lab\deploy' -LinkTarget $ClientOu
