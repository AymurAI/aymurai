# Convierte la VM en el controlador del dominio de laboratorio. Vagrant reinicia
# la VM al terminar. Si ya es controlador de dominio, no hace nada.
param(
    [string] $Domain = 'lab.test',
    [string] $NetbiosName = 'LAB',
    [Parameter(Mandatory)] [string] $AdminPassword
)
$ErrorActionPreference = 'Stop'

if ((Get-CimInstance Win32_ComputerSystem).DomainRole -ge 4) {
    Write-Output "dc01 ya es controlador de $Domain."
    exit 0
}

$secure = ConvertTo-SecureString $AdminPassword -AsPlainText -Force
# El Administrador local pasa a ser el administrador del dominio: necesita contraseña.
Set-LocalUser -Name Administrator -Password $secure -PasswordNeverExpires $true
Enable-LocalUser -Name Administrator

Install-WindowsFeature AD-Domain-Services, DNS -IncludeManagementTools | Out-Null
Import-Module ADDSDeployment
Install-ADDSForest -DomainName $Domain -DomainNetbiosName $NetbiosName -InstallDns `
    -SafeModeAdministratorPassword $secure -NoRebootOnCompletion -Force | Out-Null
Write-Output "Bosque $Domain creado; reiniciando."
