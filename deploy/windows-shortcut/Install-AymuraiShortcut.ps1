<#
.SYNOPSIS
    Crea, actualiza, verifica o quita el acceso directo a la web app de AymurAI
    en el escritorio de Windows.

.DESCRIPTION
    Pensado para correr sin intervención en cada PC cliente: como script de inicio
    de una GPO (cuenta SYSTEM), desde SCCM/Intune/PDQ, por Ansible/WinRM o a mano
    con una cuenta de administrador.

    Es idempotente: si el acceso ya está como corresponde no toca nada, y si
    cambió la URL o el navegador disponible lo reescribe.

    Qué crea, según -Browser:
      Auto    (por defecto) Chrome si está instalado; si no, Edge; si no, un .url.
      Chrome  Chrome si está instalado; si no, un .url.
      Edge    Edge si está instalado; si no, un .url.
      Default siempre un .url (abre en el navegador predeterminado del usuario).

    Con Chrome o Edge crea un .lnk que abre la app en modo "--app": una ventana
    propia, sin pestañas ni barra de direcciones.

    Escribe un registro en %ProgramData%\AymurAI\shortcut.log (alcance AllUsers)
    o en %LOCALAPPDATA%\AymurAI\shortcut.log (alcance CurrentUser).

    Códigos de salida:
      0  acción completada / con -Status: el acceso está al día
      1  error
      2  con -Status: el acceso falta o difiere de lo esperado

.PARAMETER Url
    Dirección de la web app. Solo http o https.

.PARAMETER Name
    Nombre del acceso directo (sin extensión).

.PARAMETER Browser
    Auto, Chrome, Edge o Default. Ver la descripción.

.PARAMETER Scope
    AllUsers (por defecto, escritorio público; requiere administrador o SYSTEM)
    o CurrentUser (escritorio del usuario que lo ejecuta).

.PARAMETER IconSource
    Ruta local, UNC o URL de un archivo .ico. Por defecto usa aymurai.ico junto
    al script y, si no existe, <Url>/favicon.ico.

.PARAMETER Uninstall
    Quita el acceso directo y el ícono copiado.

.PARAMETER Status
    No modifica nada: informa en JSON si el acceso está al día.

.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1

.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1 -Browser Edge

.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1 -Status
#>
[CmdletBinding()]
param(
    [string] $Url = 'https://aymurai2.jusbaires.gob.ar',

    [string] $Name = 'AymurAI',

    [ValidateSet('Auto', 'Chrome', 'Edge', 'Default')]
    [string] $Browser = 'Auto',

    [ValidateSet('AllUsers', 'CurrentUser')]
    [string] $Scope = 'AllUsers',

    [string] $IconSource,

    [switch] $Uninstall,

    [switch] $Status
)

# Compatible con Windows PowerShell 5.1 (el que ejecutan las GPO) y PowerShell 7.
# Las funciones se pueden cargar con dot-sourcing (". .\Install-AymuraiShortcut.ps1")
# sin ejecutar nada: así las usan los tests.

$script:AymuraiLogPath = $null
$script:AymuraiIconFileName = 'aymurai.ico'
$script:AymuraiMaxLogBytes = 512KB
$script:AymuraiExitCode = 1
$script:AymuraiDiscardedDirectory = $null

function Write-AymuraiLog {
    param([Parameter(Mandatory)] [string] $Message)
    Write-Verbose $Message
    if (-not $script:AymuraiLogPath) { return }
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'), $Message
    try {
        Add-Content -LiteralPath $script:AymuraiLogPath -Value $line -Encoding UTF8 -ErrorAction Stop
    } catch {
        Write-Verbose "No se pudo escribir el registro: $_"
    }
}

function Initialize-AymuraiLog {
    param([Parameter(Mandatory)] [string] $DataPath)
    New-Item -ItemType Directory -Force -Path $DataPath -ErrorAction Stop | Out-Null
    $script:AymuraiLogPath = Join-Path $DataPath 'shortcut.log'
    $log = Get-Item -LiteralPath $script:AymuraiLogPath -ErrorAction SilentlyContinue
    if ($log -and $log.Length -gt $script:AymuraiMaxLogBytes) {
        Move-Item -LiteralPath $script:AymuraiLogPath -Destination "$($script:AymuraiLogPath).old" -Force -ErrorAction Stop
    }
}

function ConvertTo-AymuraiUrl {
    <# Valida la URL y la devuelve normalizada. Rechaza espacios y comillas porque
       la URL termina como argumento de línea de comandos del navegador. #>
    param([Parameter(Mandatory)] [string] $Url)
    $uri = $null
    if ($Url -match '[\s"]' -or
        -not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref] $uri) -or
        @('http', 'https') -notcontains $uri.Scheme) {
        throw "URL inválida: '$Url'. Debe ser una dirección http o https absoluta."
    }
    return $uri.AbsoluteUri
}

function Assert-AymuraiName {
    param([Parameter(Mandatory)] [string] $Name)
    if ($Name.Trim() -eq '' -or $Name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
        $Name.IndexOfAny([char[]]'\/:*?"<>|') -ge 0) {
        throw "Nombre de acceso directo inválido: '$Name'."
    }
}

function Get-AymuraiAppPath {
    <# Ruta registrada del ejecutable en App Paths (HKLM), o $null. #>
    param([Parameter(Mandatory)] [string] $Executable)
    $key = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$Executable"
    try {
        $value = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).'(default)'
        if ($value) { return $value.Trim('"') }
    } catch {
        Write-Verbose "Sin App Path para ${Executable}."
    }
    return $null
}

function Get-AymuraiBrowserCandidate {
    <# Rutas posibles de Chrome y Edge instalados para toda la máquina. Las
       instalaciones por usuario (%LOCALAPPDATA%) no se consideran: el acceso es
       para todos los usuarios y el script suele correr como SYSTEM. #>
    $roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ }
    $chrome = @(Get-AymuraiAppPath 'chrome.exe')
    $edge = @(Get-AymuraiAppPath 'msedge.exe')
    foreach ($root in $roots) {
        $chrome += Join-Path $root 'Google\Chrome\Application\chrome.exe'
        $edge += Join-Path $root 'Microsoft\Edge\Application\msedge.exe'
    }
    return @{
        Chrome = @($chrome | Where-Object { $_ })
        Edge   = @($edge | Where-Object { $_ })
    }
}

function Find-AymuraiBrowser {
    <# Devuelve @{Name; Path} del navegador a usar, o $null para usar un .url. #>
    param(
        [Parameter(Mandatory)] [ValidateSet('Auto', 'Chrome', 'Edge', 'Default')] [string] $Preference,
        [Parameter(Mandatory)] [hashtable] $Candidates
    )
    $order = switch ($Preference) {
        'Auto' { @('Chrome', 'Edge') }
        'Chrome' { @('Chrome') }
        'Edge' { @('Edge') }
        default { @() }
    }
    foreach ($browserName in $order) {
        foreach ($path in @($Candidates[$browserName])) {
            if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
                return [pscustomobject]@{ Name = $browserName; Path = $path }
            }
        }
    }
    return $null
}

function Test-AymuraiIcoFile {
    <# Comprueba la firma de un archivo .ico (00 00 01 00). Evita guardar como
       ícono una página de error HTML devuelta por un proxy. #>
    param([Parameter(Mandatory)] [string] $Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $bytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Path).ProviderPath)
    return ($bytes.Length -gt 6 -and $bytes[0] -eq 0 -and $bytes[1] -eq 0 -and $bytes[2] -eq 1 -and $bytes[3] -eq 0)
}

function Get-AymuraiIconPath {
    param([Parameter(Mandatory)] [string] $DataPath)
    $path = Join-Path $DataPath $script:AymuraiIconFileName
    if (Test-AymuraiIcoFile -Path $path) { return $path }
    return $null
}

function Import-AymuraiIcon {
    <# Copia o descarga el ícono a la carpeta de datos. Si falla, conserva el que
       ya hubiera; si no hay ninguno, el acceso usa el ícono del navegador. #>
    param(
        [string] $Source,
        [Parameter(Mandatory)] [string] $DataPath
    )
    New-Item -ItemType Directory -Force -Path $DataPath -ErrorAction Stop | Out-Null
    $destination = Join-Path $DataPath $script:AymuraiIconFileName
    if ($Source) {
        $staging = Join-Path $DataPath ('icon-{0}.tmp' -f [guid]::NewGuid().ToString('N'))
        try {
            if ($Source -match '^https?://') {
                # Windows PowerShell 5.1 no siempre ofrece TLS 1.2 por defecto.
                [Net.ServicePointManager]::SecurityProtocol =
                    [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -Uri $Source -OutFile $staging -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
            } elseif (Test-Path -LiteralPath $Source -PathType Leaf) {
                Copy-Item -LiteralPath $Source -Destination $staging -Force -ErrorAction Stop
            } else {
                throw "no existe '$Source'"
            }
            if (-not (Test-AymuraiIcoFile -Path $staging)) { throw "'$Source' no es un archivo .ico" }
            $same = (Test-Path -LiteralPath $destination) -and
                ((Get-FileHash -LiteralPath $staging).Hash -eq (Get-FileHash -LiteralPath $destination).Hash)
            if (-not $same) {
                Move-Item -LiteralPath $staging -Destination $destination -Force -ErrorAction Stop
                Write-AymuraiLog "icono actualizado desde $Source"
            }
        } catch {
            Write-AymuraiLog "icono no actualizado: $_"
        } finally {
            Remove-Item -LiteralPath $staging -Force -ErrorAction SilentlyContinue
        }
    }
    return Get-AymuraiIconPath -DataPath $DataPath
}

function Get-AymuraiShortcutSpec {
    <# Describe el acceso directo esperado, sin tocar el disco. #>
    param(
        [Parameter(Mandatory)] [string] $Url,
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [string] $DesktopPath,
        [object] $BrowserInfo,
        [string] $IconPath
    )
    if ($BrowserInfo) {
        $icon = if ($IconPath) { "$IconPath,0" } else { "$($BrowserInfo.Path),0" }
        return [pscustomobject]@{
            Kind      = 'lnk'
            Path      = Join-Path $DesktopPath "$Name.lnk"
            Browser   = $BrowserInfo.Name
            Target    = $BrowserInfo.Path
            Arguments = "--app=$Url"
            Url       = $Url
            Icon      = $icon
        }
    }
    return [pscustomobject]@{
        Kind      = 'url'
        Path      = Join-Path $DesktopPath "$Name.url"
        Browser   = 'Default'
        Target    = $null
        Arguments = $null
        Url       = $Url
        Icon      = $IconPath
    }
}

function Read-AymuraiUrlFile {
    param([Parameter(Mandatory)] [string] $Path)
    $values = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match '^\s*([^=\[]+?)\s*=\s*(.*)$') { $values[$Matches[1]] = $Matches[2] }
    }
    $icon = $null
    if ($values.ContainsKey('IconFile') -and $values['IconFile']) { $icon = $values['IconFile'] }
    return [pscustomobject]@{
        Kind      = 'url'
        Path      = $Path
        Browser   = 'Default'
        Target    = $null
        Arguments = $null
        Url       = $values['URL']
        Icon      = $icon
    }
}

function Read-AymuraiLnkFile {
    param([Parameter(Mandatory)] [string] $Path)
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($Path)
    $url = $null
    if ($shortcut.Arguments -match '^--app=(\S+)$') { $url = $Matches[1] }
    return [pscustomobject]@{
        Kind      = 'lnk'
        Path      = $Path
        Browser   = $null
        Target    = $shortcut.TargetPath
        Arguments = $shortcut.Arguments
        Url       = $url
        Icon      = $shortcut.IconLocation
    }
}

function Get-AymuraiShortcutState {
    <# Accesos existentes con ese nombre (.lnk y/o .url) en el escritorio. #>
    param(
        [Parameter(Mandatory)] [string] $DesktopPath,
        [Parameter(Mandatory)] [string] $Name
    )
    $lnk = Join-Path $DesktopPath "$Name.lnk"
    $url = Join-Path $DesktopPath "$Name.url"
    if (Test-Path -LiteralPath $lnk -PathType Leaf) { Read-AymuraiLnkFile -Path $lnk }
    if (Test-Path -LiteralPath $url -PathType Leaf) { Read-AymuraiUrlFile -Path $url }
}

function Test-AymuraiShortcutMatch {
    param(
        [Parameter(Mandatory)] [object] $Expected,
        [object[]] $Current
    )
    $Current = @($Current | Where-Object { $_ })
    if ($Current.Count -ne 1) { return $false }
    $actual = $Current[0]
    # Las rutas de Windows no distinguen mayúsculas; la URL (y los argumentos que la
    # contienen) sí, en la ruta: /App y /app pueden ser direcciones distintas.
    foreach ($property in 'Kind', 'Path', 'Target', 'Icon') {
        if ([string] $actual.$property -ne [string] $Expected.$property) { return $false }
    }
    foreach ($property in 'Arguments', 'Url') {
        if ([string] $actual.$property -cne [string] $Expected.$property) { return $false }
    }
    return $true
}

function Write-AymuraiShortcut {
    param([Parameter(Mandatory)] [object] $Spec)
    if ($Spec.Kind -eq 'lnk') {
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($Spec.Path)
        $shortcut.TargetPath = $Spec.Target
        $shortcut.Arguments = $Spec.Arguments
        $shortcut.WorkingDirectory = Split-Path -Parent $Spec.Target
        $shortcut.IconLocation = $Spec.Icon
        $shortcut.Description = "AymurAI ($($Spec.Url))"
        $shortcut.Save()
        return
    }
    $lines = @('[InternetShortcut]', "URL=$($Spec.Url)")
    if ($Spec.Icon) { $lines += @("IconFile=$($Spec.Icon)", 'IconIndex=0') }
    Set-Content -LiteralPath $Spec.Path -Value $lines -Encoding ASCII -ErrorAction Stop
}

function Install-AymuraiShortcut {
    <# Deja el acceso directo como corresponde. Devuelve @{Changed; Spec}. #>
    param(
        [Parameter(Mandatory)] [string] $Url,
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [string] $Browser,
        [Parameter(Mandatory)] [string] $DesktopPath,
        [Parameter(Mandatory)] [string] $DataPath,
        [string] $IconSource,
        [hashtable] $BrowserCandidates = (Get-AymuraiBrowserCandidate)
    )
    $Url = ConvertTo-AymuraiUrl -Url $Url
    Assert-AymuraiName -Name $Name
    New-Item -ItemType Directory -Force -Path $DataPath -ErrorAction Stop | Out-Null

    $iconPath = Import-AymuraiIcon -Source $IconSource -DataPath $DataPath
    $browserInfo = Find-AymuraiBrowser -Preference $Browser -Candidates $BrowserCandidates
    $spec = Get-AymuraiShortcutSpec -Url $Url -Name $Name -DesktopPath $DesktopPath `
        -BrowserInfo $browserInfo -IconPath $iconPath
    $current = @(Get-AymuraiShortcutState -DesktopPath $DesktopPath -Name $Name)

    if (Test-AymuraiShortcutMatch -Expected $spec -Current $current) {
        Write-AymuraiLog "sin cambios: $($spec.Path) ($($spec.Browser))"
        return [pscustomobject]@{ Changed = $false; Spec = $spec }
    }
    # Primero el acceso nuevo: si falla, el anterior sigue en su lugar.
    Write-AymuraiShortcut -Spec $spec
    Write-AymuraiLog "acceso escrito: $($spec.Path) -> $Url ($($spec.Browser))"
    foreach ($stale in $current) {
        if ($stale.Path -ne $spec.Path) {
            Remove-Item -LiteralPath $stale.Path -Force -ErrorAction Stop
            Write-AymuraiLog "quitado acceso anterior: $($stale.Path)"
        }
    }
    return [pscustomobject]@{ Changed = $true; Spec = $spec }
}

function Uninstall-AymuraiShortcut {
    <# Quita los accesos con ese nombre y el ícono copiado. Devuelve @{Changed}. #>
    param(
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [string] $DesktopPath,
        [Parameter(Mandatory)] [string] $DataPath
    )
    Assert-AymuraiName -Name $Name
    $changed = $false
    $targets = @(
        (Join-Path $DesktopPath "$Name.lnk"),
        (Join-Path $DesktopPath "$Name.url"),
        (Join-Path $DataPath $script:AymuraiIconFileName)
    )
    foreach ($path in $targets) {
        if (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path -Force -ErrorAction Stop
            Write-AymuraiLog "quitado: $path"
            $changed = $true
        }
    }
    return [pscustomobject]@{ Changed = $changed }
}

function Get-AymuraiShortcutStatus {
    <# Compara lo instalado con lo esperado sin modificar nada. #>
    param(
        [Parameter(Mandatory)] [string] $Url,
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [string] $Browser,
        [Parameter(Mandatory)] [string] $DesktopPath,
        [Parameter(Mandatory)] [string] $DataPath,
        [hashtable] $BrowserCandidates = (Get-AymuraiBrowserCandidate)
    )
    $Url = ConvertTo-AymuraiUrl -Url $Url
    Assert-AymuraiName -Name $Name
    $browserInfo = Find-AymuraiBrowser -Preference $Browser -Candidates $BrowserCandidates
    $spec = Get-AymuraiShortcutSpec -Url $Url -Name $Name -DesktopPath $DesktopPath `
        -BrowserInfo $browserInfo -IconPath (Get-AymuraiIconPath -DataPath $DataPath)
    $current = @(Get-AymuraiShortcutState -DesktopPath $DesktopPath -Name $Name)
    return [pscustomobject]@{
        InSync   = Test-AymuraiShortcutMatch -Expected $spec -Current $current
        Expected = $spec
        Current  = $current
    }
}

function Test-AymuraiIsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal $identity
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-AymuraiTrustedItem {
    <# Verdadero si el elemento no es un enlace (junction/symlink) y su dueño es
       SYSTEM, Administradores o TrustedInstaller. #>
    param([Parameter(Mandatory)] [IO.FileSystemInfo] $Item)
    if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    $owner = (Get-Acl -LiteralPath $Item.FullName).GetOwner([Security.Principal.SecurityIdentifier]).Value
    return @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464') -contains $owner
}

function Protect-AymuraiDataDirectory {
    <# Prepara la carpeta de datos de alcance AllUsers (en %ProgramData%, donde
       cualquier usuario puede crear carpetas). El script escribe ahí como SYSTEM,
       así que no debe usar una carpeta que un usuario haya creado o preparado:
       si la carpeta o algo dentro es un enlace o tiene otro dueño, la aparta y
       crea una nueva. La deja con permisos de escritura solo para SYSTEM y
       Administradores. #>
    param([Parameter(Mandatory)] [string] $Path)
    $existing = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($existing) {
        $trusted = (Test-AymuraiTrustedItem -Item $existing)
        if ($trusted) {
            foreach ($child in Get-ChildItem -LiteralPath $Path -Force -Recurse -ErrorAction Stop) {
                if (-not (Test-AymuraiTrustedItem -Item $child)) { $trusted = $false; break }
            }
        }
        if (-not $trusted) {
            $aside = '{0}.descartada-{1}' -f $Path, (Get-Date -Format 'yyyyMMddHHmmss')
            Rename-Item -LiteralPath $Path -NewName (Split-Path -Leaf $aside) -ErrorAction Stop
            $script:AymuraiDiscardedDirectory = $aside
        }
    }
    New-Item -ItemType Directory -Force -Path $Path -ErrorAction Stop | Out-Null

    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $inherit = [Security.AccessControl.InheritanceFlags] 'ContainerInherit, ObjectInherit'
    $none = [Security.AccessControl.PropagationFlags]::None
    $rules = @(
        @('S-1-5-18', 'FullControl'),
        @('S-1-5-32-544', 'FullControl'),
        @('S-1-5-32-545', 'ReadAndExecute')
    )
    foreach ($rule in $rules) {
        $sid = New-Object Security.Principal.SecurityIdentifier $rule[0]
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule $sid, $rule[1], $inherit, $none, 'Allow'))
    }
    $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
    Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
}

function Resolve-AymuraiLocation {
    <# Escritorio y carpeta de datos según el alcance. #>
    param([Parameter(Mandatory)] [ValidateSet('AllUsers', 'CurrentUser')] [string] $Scope)
    if ($Scope -eq 'AllUsers') {
        $desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
        $data = Join-Path $env:ProgramData 'AymurAI'
    } else {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $data = Join-Path $env:LOCALAPPDATA 'AymurAI'
    }
    if (-not $desktop) { throw "No se pudo determinar el escritorio para el alcance $Scope." }
    return [pscustomobject]@{ DesktopPath = $desktop; DataPath = $data }
}

function Invoke-AymuraiShortcutMain {
    <# Punto de entrada de línea de comandos. Deja el código de salida en $script:AymuraiExitCode. #>
    param(
        [string] $Url,
        [string] $Name,
        [string] $Browser,
        [string] $Scope,
        [string] $IconSource,
        [string] $ScriptDirectory,
        [switch] $Uninstall,
        [switch] $Status
    )
    try {
        $Url = ConvertTo-AymuraiUrl -Url $Url
        Assert-AymuraiName -Name $Name
        $location = Resolve-AymuraiLocation -Scope $Scope
        if ($Status) {
            $report = Get-AymuraiShortcutStatus -Url $Url -Name $Name -Browser $Browser `
                -DesktopPath $location.DesktopPath -DataPath $location.DataPath
            Write-Output ($report | ConvertTo-Json -Depth 4)
            if ($report.InSync) { $script:AymuraiExitCode = 0 } else { $script:AymuraiExitCode = 2 }
            return
        }

        if ($Scope -eq 'AllUsers' -and -not (Test-AymuraiIsAdministrator)) {
            throw 'El alcance AllUsers requiere ejecutar como administrador o SYSTEM. Use -Scope CurrentUser para el escritorio propio.'
        }
        if ($Scope -eq 'AllUsers') { Protect-AymuraiDataDirectory -Path $location.DataPath }
        Initialize-AymuraiLog -DataPath $location.DataPath
        if ($script:AymuraiDiscardedDirectory) {
            Write-AymuraiLog "carpeta de datos no confiable apartada en $($script:AymuraiDiscardedDirectory)"
        }

        if ($Uninstall) {
            $result = Uninstall-AymuraiShortcut -Name $Name -DesktopPath $location.DesktopPath `
                -DataPath $location.DataPath
            if ($result.Changed) { Write-Output 'CHANGED quitado' } else { Write-Output 'UNCHANGED no había acceso' }
            $script:AymuraiExitCode = 0; return
        }

        if (-not $IconSource) {
            $bundled = if ($ScriptDirectory) { Join-Path $ScriptDirectory $script:AymuraiIconFileName }
            if ($bundled -and (Test-Path -LiteralPath $bundled -PathType Leaf)) {
                $IconSource = $bundled
            } else {
                $IconSource = ([Uri]::new([Uri] $Url, 'favicon.ico')).AbsoluteUri
            }
        }
        $result = Install-AymuraiShortcut -Url $Url -Name $Name -Browser $Browser `
            -DesktopPath $location.DesktopPath -DataPath $location.DataPath -IconSource $IconSource
        $state = if ($result.Changed) { 'CHANGED' } else { 'UNCHANGED' }
        Write-Output ('{0} {1} {2} {3}' -f $state, $result.Spec.Kind, $result.Spec.Browser, $result.Spec.Path)
        $script:AymuraiExitCode = 0; return
    } catch {
        Write-AymuraiLog "ERROR: $_"
        Write-Error "AymurAI: $_" -ErrorAction Continue
        $script:AymuraiExitCode = 1; return
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    Invoke-AymuraiShortcutMain -Url $Url -Name $Name -Browser $Browser -Scope $Scope `
        -IconSource $IconSource -ScriptDirectory $PSScriptRoot -Uninstall:$Uninstall -Status:$Status
    exit $script:AymuraiExitCode
}
