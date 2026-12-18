# Prepara cli01 como una PC del organismo: confía en la CA interna, usa el DNS
# del dominio y se une a lab.test en la OU de equipos. Vagrant reinicia al final.
param(
    [Parameter(Mandatory)] [string] $DcIp,
    [Parameter(Mandatory)] [string] $Domain,
    [Parameter(Mandatory)] [string] $OuPath,
    [Parameter(Mandatory)] [string] $JoinPassword,
    [string] $CaCertPath = 'C:\lab\lab-ca.crt'
)
$ErrorActionPreference = 'Stop'

# Una VM de laboratorio no debe suspenderse por inactividad (deja de responder por WinRM).
# Incluye UNATTENDSLEEP: sin él, Windows vuelve a dormir 2 minutos después de
# despertarse sin un usuario delante.
powercfg.exe /hibernate off
foreach ($mode in '/setacvalueindex', '/setdcvalueindex') {
    foreach ($setting in 'STANDBYIDLE', 'UNATTENDSLEEP', 'HYBRIDSLEEP') {
        powercfg.exe $mode SCHEME_CURRENT SUB_SLEEP $setting 0
    }
}
powercfg.exe /setactive SCHEME_CURRENT

Import-Certificate -FilePath $CaCertPath -CertStoreLocation Cert:\LocalMachine\Root | Out-Null

Get-NetAdapter | Where-Object Status -EQ 'Up' | ForEach-Object {
    Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ServerAddresses $DcIp
}
Clear-DnsClientCache

if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain) {
    Write-Output "cli01 ya está unida a $Domain."
    exit 0
}

$deadline = (Get-Date).AddMinutes(10)
while (-not (Resolve-DnsName $Domain -ErrorAction SilentlyContinue)) {
    if ((Get-Date) -gt $deadline) { throw "No se resuelve $Domain a través de $DcIp." }
    Start-Sleep -Seconds 10
}

$netbios = ($Domain -split '\.')[0].ToUpperInvariant()
$credential = New-Object System.Management.Automation.PSCredential(
    "$netbios\Administrator", (ConvertTo-SecureString $JoinPassword -AsPlainText -Force))
Add-Computer -DomainName $Domain -OUPath $OuPath -Credential $credential -Force
Write-Output "cli01 unida a $Domain en $OuPath; reiniciando."
