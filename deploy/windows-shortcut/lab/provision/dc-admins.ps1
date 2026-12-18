# Tras la promoción, la cuenta "vagrant" queda solo en BUILTIN\Administrators.
# Crear GPO, registros DNS y OU requiere Domain Admins: se agrega acá y el
# siguiente provisionador (nueva sesión, nuevo token) ya tiene esos permisos.
$ErrorActionPreference = 'Stop'

$deadline = (Get-Date).AddMinutes(15)
while ($true) {
    try { Get-ADDomain | Out-Null; break } catch {
        if ((Get-Date) -gt $deadline) { throw }
        Write-Output 'Esperando a Active Directory...'
        Start-Sleep -Seconds 15
    }
}
foreach ($group in 'Domain Admins', 'Group Policy Creator Owners') {
    Add-ADGroupMember -Identity $group -Members $env:USERNAME
}
Write-Output "$env:USERNAME agregado a Domain Admins y Group Policy Creator Owners."
