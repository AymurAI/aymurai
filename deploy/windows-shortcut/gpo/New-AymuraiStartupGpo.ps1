<#
.SYNOPSIS
    Crea o actualiza la GPO que instala el acceso directo a AymurAI al iniciar
    cada PC del dominio.

.DESCRIPTION
    Para el área de IT. Se ejecuta una vez, en un controlador de dominio o en una
    PC con RSAT (módulos ActiveDirectory y GroupPolicy), con una cuenta que pueda
    crear GPO y escribir en NETLOGON.

      1. Copia Install-AymuraiShortcut.ps1 y aymurai.ico a \\<dominio>\NETLOGON\aymurai.
      2. Crea la GPO si no existe (solo configuración de equipo).
      3. Activa "Esperar siempre a la red al iniciar el equipo y al iniciar sesión",
         para que el script de inicio encuentre NETLOGON disponible.
      4. Registra el script de inicio:
         Configuración del equipo > Directivas > Configuración de Windows > Scripts > Inicio
      5. Si se indica -LinkTarget, vincula la GPO a esa OU.

    Se puede ejecutar de nuevo: deja la GPO en el mismo estado. Admite -WhatIf.
    La GPO es exclusiva de AymurAI: su lista de scripts de inicio se reemplaza.

.PARAMETER LinkTarget
    Nombre distinguido de la OU donde vincular la GPO, por ejemplo
    "OU=Piloto,OU=Equipos,DC=jusbaires,DC=gob,DC=ar". Recomendado: empezar por
    una OU piloto.

.EXAMPLE
    .\New-AymuraiStartupGpo.ps1 -LinkTarget 'OU=Piloto,OU=Equipos,DC=jusbaires,DC=gob,DC=ar' -WhatIf

.EXAMPLE
    .\New-AymuraiStartupGpo.ps1 -LinkTarget 'OU=Piloto,OU=Equipos,DC=jusbaires,DC=gob,DC=ar'
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $GpoName = 'AymurAI - acceso directo en el escritorio',

    [string] $Url = 'https://aymurai2.jusbaires.gob.ar',

    [ValidateSet('Auto', 'Chrome', 'Edge', 'Default')]
    [string] $Browser = 'Auto',

    # Carpeta que contiene Install-AymuraiShortcut.ps1 y aymurai.ico.
    [string] $SourceFolder = (Split-Path -Parent $PSScriptRoot),

    # Carpeta compartida desde la que las PC leen el script. Por defecto, NETLOGON.
    [string] $ShareFolder,

    [string] $LinkTarget,

    [switch] $SkipWaitForNetwork
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory, GroupPolicy

# Extensión del lado cliente "Scripts" y su complemento de edición (Startup/Shutdown).
$scriptsExtension = '[{42B5FAAE-6536-11D2-AE5A-0000F87571E3}{40B6664F-4972-11D1-A7CA-0000F87571E3}]'
$scriptName = 'Install-AymuraiShortcut.ps1'

if ($Url -match '[\s"]' -or $Url -notmatch '^https?://') { throw "URL inválida: '$Url'." }

$domain = Get-ADDomain
$dnsRoot = $domain.DNSRoot
# Todo se escribe en el mismo controlador (el emulador PDC, el que usan por
# defecto los cmdlets de GPO): así AD y SYSVOL no quedan repartidos entre réplicas.
$pdc = $domain.PDCEmulator
# Las PC leen el script por la ruta del dominio (el controlador más cercano);
# la copia se hace en el PDC y DFSR la replica.
if ($ShareFolder) {
    $copyFolder = $ShareFolder
} else {
    $ShareFolder = "\\$dnsRoot\NETLOGON\aymurai"
    $copyFolder = "\\$pdc\NETLOGON\aymurai"
}

function Get-GpoVersionState {
    param([Parameter(Mandatory)] $AdObject, [Parameter(Mandatory)] [string] $GptIniPath)
    $gptVersion = 0
    if ((Get-Content -LiteralPath $GptIniPath -Raw) -match '(?m)^Version=(\d+)') { $gptVersion = [int] $Matches[1] }
    [pscustomobject]@{
        Ad         = [int] $AdObject.Properties['versionNumber'].Value
        Gpt        = $gptVersion
        Extensions = [string] $AdObject.Properties['gPCMachineExtensionNames'].Value
    }
}

# 1. Script e ícono en el recurso compartido
if ($PSCmdlet.ShouldProcess($copyFolder, 'Copiar Install-AymuraiShortcut.ps1 y aymurai.ico')) {
    New-Item -ItemType Directory -Force -Path $copyFolder | Out-Null
    foreach ($file in $scriptName, 'aymurai.ico') {
        Copy-Item -LiteralPath (Join-Path $SourceFolder $file) -Destination $copyFolder -Force
    }
}

# 2. GPO
$gpo = Get-GPO -Name $GpoName -Server $pdc -ErrorAction SilentlyContinue
if (-not $gpo) {
    if (-not $PSCmdlet.ShouldProcess($GpoName, 'Crear GPO')) { return }
    $gpo = New-GPO -Name $GpoName -Server $pdc -Comment "Acceso directo a AymurAI ($Url). Script en $ShareFolder."
}
if ($gpo.GpoStatus -ne 'UserSettingsDisabled' -and $PSCmdlet.ShouldProcess($GpoName, 'Deshabilitar configuración de usuario')) {
    $gpo.GpoStatus = 'UserSettingsDisabled'
}

# 3. Esperar a la red en el arranque. Set-GPRegistryValue sube la versión de la
#    GPO aunque el valor no cambie, así que solo se llama si hace falta.
$winlogonKey = 'HKLM\Software\Policies\Microsoft\Windows NT\CurrentVersion\Winlogon'
$waitForNetwork = Get-GPRegistryValue -Guid $gpo.Id -Server $pdc -Key $winlogonKey -ValueName 'SyncForegroundPolicy' `
    -ErrorAction SilentlyContinue
if (-not $SkipWaitForNetwork -and [string] $waitForNetwork.Value -ne '1' -and
    $PSCmdlet.ShouldProcess($GpoName, 'Activar SyncForegroundPolicy')) {
    Set-GPRegistryValue -Guid $gpo.Id -Server $pdc -Key $winlogonKey `
        -ValueName 'SyncForegroundPolicy' -Type DWord -Value 1 | Out-Null
}

# 4. Script de inicio
$gpoFolder = "\\$pdc\SYSVOL\$dnsRoot\Policies\{$($gpo.Id)}"
$scriptsFolder = Join-Path $gpoFolder 'Machine\Scripts'
$iniPath = Join-Path $scriptsFolder 'scripts.ini'
$gptIniPath = Join-Path $gpoFolder 'GPT.INI'
$parameters = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}\{1}" -Url {2} -Browser {3}' -f `
    $ShareFolder, $scriptName, $Url, $Browser
$ini = "[Startup]`r`n0CmdLine=powershell.exe`r`n0Parameters=$parameters`r`n"
$currentIni = $null
if (Test-Path -LiteralPath $iniPath) { $currentIni = Get-Content -LiteralPath $iniPath -Raw -Encoding Unicode }

# Se usa LDAP directo contra el PDC: Set-ADObject (vía AD Web Services) falla por
# permisos cuando el script corre en una sesión remota de WinRM.
$adPath = "CN={$($gpo.Id)},CN=Policies,CN=System,$($domain.DistinguishedName)"
$adGpo = [ADSI] "LDAP://$pdc/$adPath"
$state = Get-GpoVersionState -AdObject $adGpo -GptIniPath $gptIniPath
$needsExtension = $state.Extensions -notlike '*42B5FAAE-6536-11D2-AE5A-0000F87571E3*'
# -cne: la URL distingue mayúsculas en la ruta.
$needsIni = $currentIni -cne $ini
$versionsDiffer = $state.Ad -ne $state.Gpt

if (($needsIni -or $needsExtension -or $versionsDiffer) -and
    $PSCmdlet.ShouldProcess($GpoName, "Registrar script de inicio: powershell.exe $parameters")) {
    if ($needsIni) {
        foreach ($folder in 'Startup', 'Shutdown') {
            New-Item -ItemType Directory -Force -Path (Join-Path $scriptsFolder $folder) | Out-Null
        }
        if (Test-Path -LiteralPath $iniPath) { (Get-Item -LiteralPath $iniPath -Force).Attributes = 'Normal' }
        [IO.File]::WriteAllText($iniPath, $ini, [Text.Encoding]::Unicode)
        (Get-Item -LiteralPath $iniPath -Force).Attributes = 'Hidden'
    }
    $extensions = $state.Extensions
    if ($needsExtension) {
        $entries = @([regex]::Matches($extensions, '\[[^\]]+\]') | ForEach-Object { $_.Value }) + $scriptsExtension
        $extensions = -join ($entries | Sort-Object -Unique)
    }
    # La versión de equipo ocupa los 16 bits bajos: subirla avisa a los clientes
    # que hay cambios. Se parte de la mayor de las dos por si quedaron desparejas.
    $version = [Math]::Max($state.Ad, $state.Gpt) + 1
    $adGpo.Put('gPCMachineExtensionNames', $extensions)
    $adGpo.Put('versionNumber', $version)
    $adGpo.SetInfo()
    $gpt = (Get-Content -LiteralPath $gptIniPath -Raw) -replace '(?m)^Version=\d+', "Version=$version"
    [IO.File]::WriteAllText($gptIniPath, $gpt, [Text.Encoding]::ASCII)

    $adGpo.RefreshCache()
    $check = Get-GpoVersionState -AdObject $adGpo -GptIniPath $gptIniPath
    if ($check.Ad -ne $check.Gpt) {
        throw "La versión de la GPO quedó desigual (AD $($check.Ad), GPT.INI $($check.Gpt)). Volver a ejecutar el script."
    }
}

# 5. Vínculo
if ($LinkTarget) {
    $linked = (Get-GPInheritance -Target $LinkTarget -Server $pdc).GpoLinks | Where-Object { $_.GpoId -eq $gpo.Id }
    if (-not $linked -and $PSCmdlet.ShouldProcess($LinkTarget, "Vincular $GpoName")) {
        New-GPLink -Guid $gpo.Id -Target $LinkTarget -Server $pdc -LinkEnabled Yes | Out-Null
    }
}

[pscustomobject]@{
    Gpo              = $GpoName
    Id               = $gpo.Id
    DomainController = $pdc
    Script           = "$ShareFolder\$scriptName"
    Parameters       = $parameters
    LinkedTo         = $LinkTarget
}
