#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
# Tests del script de acceso directo. Corren en Windows PowerShell 5.1, en
# PowerShell 7 sobre Windows y, salvo los casos de .lnk (necesitan COM de
# Windows), en PowerShell 7 sobre Linux.
#
#   Invoke-Pester -Path deploy/windows-shortcut/tests -Output Detailed

BeforeDiscovery {
    $script:OnWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
    $script:IsElevated = $false
    if ($script:OnWindows) {
        $principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
        $script:IsElevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

BeforeAll {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'Install-AymuraiShortcut.ps1')

    $script:AppUrl = 'https://aymurai.lab.test/'
    $script:IcoBytes = [byte[]] (0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0)

    function Initialize-TestLayout {
        # Escritorio, carpeta de datos y "navegadores" falsos dentro de TestDrive.
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $layout = [pscustomobject]@{
            Desktop = Join-Path $root 'Desktop'
            Data    = Join-Path $root 'ProgramData'
            Chrome  = Join-Path $root 'Google/Chrome/Application/chrome.exe'
            Edge    = Join-Path $root 'Microsoft/Edge/Application/msedge.exe'
            Icon    = Join-Path $root 'source/aymurai.ico'
        }
        foreach ($dir in $layout.Desktop, (Split-Path $layout.Icon)) {
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
        }
        [IO.File]::WriteAllBytes($layout.Icon, $script:IcoBytes)
        return $layout
    }

    function Add-FakeBrowser([string] $Path) {
        New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
        Set-Content -LiteralPath $Path -Value 'fake'
    }

    function Get-CandidateMap($Layout) {
        return @{ Chrome = @($Layout.Chrome); Edge = @($Layout.Edge) }
    }

    function Install-Test($Layout, [string] $Browser = 'Auto', [string] $Url = $script:AppUrl, [string] $IconSource) {
        Install-AymuraiShortcut -Url $Url -Name 'AymurAI' -Browser $Browser `
            -DesktopPath $Layout.Desktop -DataPath $Layout.Data -IconSource $IconSource `
            -BrowserCandidates (Get-CandidateMap $Layout)
    }

    function Get-Status($Layout, [string] $Browser = 'Auto', [string] $Url = $script:AppUrl) {
        Get-AymuraiShortcutStatus -Url $Url -Name 'AymurAI' -Browser $Browser `
            -DesktopPath $Layout.Desktop -DataPath $Layout.Data -BrowserCandidates (Get-CandidateMap $Layout)
    }
}

Describe 'Validación de la URL' {
    It 'normaliza una URL https' {
        ConvertTo-AymuraiUrl -Url 'https://aymurai2.jusbaires.gob.ar' | Should -Be 'https://aymurai2.jusbaires.gob.ar/'
    }

    It 'rechaza <Url>' -ForEach @(
        @{ Url = 'ftp://aymurai.lab.test' }
        @{ Url = 'aymurai.lab.test' }
        @{ Url = 'https://aymurai.lab.test/ --disable-web-security' }
        @{ Url = 'https://aymurai.lab.test/"x' }
        @{ Url = 'file:///C:/Windows/System32/calc.exe' }
    ) {
        { ConvertTo-AymuraiUrl -Url $Url } | Should -Throw '*URL inválida*'
    }

    It 'rechaza nombres de archivo inválidos' {
        { Assert-AymuraiName -Name 'Aymur/AI' } | Should -Throw
        { Assert-AymuraiName -Name ' ' } | Should -Throw
    }
}

Describe 'Elección del navegador' {
    BeforeEach { $layout = Initialize-TestLayout }

    It 'Auto prefiere Chrome cuando están los dos' {
        Add-FakeBrowser $layout.Chrome; Add-FakeBrowser $layout.Edge
        (Find-AymuraiBrowser -Preference Auto -Candidates (Get-CandidateMap $layout)).Name | Should -Be 'Chrome'
    }

    It 'Auto usa Edge si no hay Chrome' {
        Add-FakeBrowser $layout.Edge
        (Find-AymuraiBrowser -Preference Auto -Candidates (Get-CandidateMap $layout)).Name | Should -Be 'Edge'
    }

    It 'Edge ignora Chrome' {
        Add-FakeBrowser $layout.Chrome; Add-FakeBrowser $layout.Edge
        (Find-AymuraiBrowser -Preference Edge -Candidates (Get-CandidateMap $layout)).Name | Should -Be 'Edge'
    }

    It 'Chrome sin Chrome instalado no elige navegador' {
        Add-FakeBrowser $layout.Edge
        Find-AymuraiBrowser -Preference Chrome -Candidates (Get-CandidateMap $layout) | Should -BeNullOrEmpty
    }

    It 'Default nunca elige navegador' {
        Add-FakeBrowser $layout.Chrome
        Find-AymuraiBrowser -Preference Default -Candidates (Get-CandidateMap $layout) | Should -BeNullOrEmpty
    }
}

Describe 'Ícono' {
    BeforeEach { $layout = Initialize-TestLayout }

    It 'copia un .ico válido a la carpeta de datos' {
        $path = Import-AymuraiIcon -Source $layout.Icon -DataPath $layout.Data
        $path | Should -Be (Join-Path $layout.Data 'aymurai.ico')
        Test-AymuraiIcoFile -Path $path | Should -BeTrue
    }

    It 'descarta un archivo que no es .ico (por ejemplo, una página de error de un proxy)' {
        $html = Join-Path $TestDrive 'error.html'
        Set-Content -LiteralPath $html -Value '<html>Proxy error</html>'
        New-Item -ItemType Directory -Force -Path $layout.Data | Out-Null
        Import-AymuraiIcon -Source $html -DataPath $layout.Data | Should -BeNullOrEmpty
    }

    It 'conserva el ícono anterior si la fuente no está disponible' {
        Import-AymuraiIcon -Source $layout.Icon -DataPath $layout.Data | Out-Null
        Import-AymuraiIcon -Source (Join-Path $TestDrive 'no-existe.ico') -DataPath $layout.Data |
            Should -Be (Join-Path $layout.Data 'aymurai.ico')
    }
}

Describe 'Acceso .url (sin Chrome ni Edge)' {
    BeforeEach { $layout = Initialize-TestLayout }

    It 'crea el .url con la URL y el ícono' {
        $result = Install-Test $layout -IconSource $layout.Icon
        $result.Changed | Should -BeTrue
        $file = Join-Path $layout.Desktop 'AymurAI.url'
        $content = Get-Content -LiteralPath $file
        $content | Should -Contain '[InternetShortcut]'
        $content | Should -Contain "URL=$script:AppUrl"
        $content | Should -Contain ('IconFile=' + (Join-Path $layout.Data 'aymurai.ico'))
    }

    It 'es idempotente: la segunda ejecución no reescribe el archivo' {
        Install-Test $layout -IconSource $layout.Icon | Out-Null
        $file = Join-Path $layout.Desktop 'AymurAI.url'
        $before = (Get-Item -LiteralPath $file).LastWriteTimeUtc
        Start-Sleep -Milliseconds 50
        (Install-Test $layout -IconSource $layout.Icon).Changed | Should -BeFalse
        (Get-Item -LiteralPath $file).LastWriteTimeUtc | Should -Be $before
    }

    It 'actualiza el acceso si cambia la URL' {
        Install-Test $layout | Out-Null
        (Install-Test $layout -Url 'https://aymurai.lab.test:8443').Changed | Should -BeTrue
        Get-Content -LiteralPath (Join-Path $layout.Desktop 'AymurAI.url') | Should -Contain 'URL=https://aymurai.lab.test:8443/'
    }

    It 'informa el estado con -Status' {
        (Get-Status $layout).InSync | Should -BeFalse
        Install-Test $layout | Out-Null
        (Get-Status $layout).InSync | Should -BeTrue
        (Get-Status $layout -Url 'https://otro.lab.test').InSync | Should -BeFalse
    }

    It 'se desinstala y una segunda desinstalación no hace nada' {
        Install-Test $layout -IconSource $layout.Icon | Out-Null
        (Uninstall-AymuraiShortcut -Name 'AymurAI' -DesktopPath $layout.Desktop -DataPath $layout.Data).Changed |
            Should -BeTrue
        Join-Path $layout.Desktop 'AymurAI.url' | Should -Not -Exist
        Join-Path $layout.Data 'aymurai.ico' | Should -Not -Exist
        (Uninstall-AymuraiShortcut -Name 'AymurAI' -DesktopPath $layout.Desktop -DataPath $layout.Data).Changed |
            Should -BeFalse
    }
}

Describe 'Errores de escritura' {
    BeforeEach { $layout = Initialize-TestLayout }

    It 'falla si no puede escribir el acceso (no informa éxito)' {
        $layout.Desktop = Join-Path $layout.Desktop 'no-existe'
        { Install-Test $layout } | Should -Throw
    }

    # Linux no bloquea el borrado de archivos abiertos.
    It 'falla si no puede quitar el acceso' -Skip:(-not $script:OnWindows) {
        Install-Test $layout | Out-Null
        $file = Join-Path $layout.Desktop 'AymurAI.url'
        $stream = [IO.File]::Open($file, 'Open', 'Read', 'None')
        try {
            { Uninstall-AymuraiShortcut -Name 'AymurAI' -DesktopPath $layout.Desktop -DataPath $layout.Data } |
                Should -Throw
        } finally {
            $stream.Dispose()
        }
    }
}

Describe 'Mayúsculas en la URL' {
    BeforeEach { $layout = Initialize-TestLayout }

    It 'aplica un cambio que solo difiere en mayúsculas de la ruta' {
        Install-Test $layout -Url 'https://aymurai.lab.test/App' | Out-Null
        (Get-Status $layout -Url 'https://aymurai.lab.test/app').InSync | Should -BeFalse
        (Install-Test $layout -Url 'https://aymurai.lab.test/app').Changed | Should -BeTrue
        Get-Content -LiteralPath (Join-Path $layout.Desktop 'AymurAI.url') | Should -Contain 'URL=https://aymurai.lab.test/app'
    }

    It 'no reescribe el acceso si solo cambian mayúsculas en las rutas de archivos' {
        Install-Test $layout -IconSource $layout.Icon | Out-Null
        $upperData = $layout.Data.ToUpperInvariant()
        $expected = Get-AymuraiShortcutSpec -Url $script:AppUrl -Name 'AymurAI' -DesktopPath $layout.Desktop `
            -IconPath ((Join-Path $layout.Data 'aymurai.ico'))
        $current = [pscustomobject]@{
            Kind = 'url'; Path = $expected.Path.ToUpperInvariant(); Target = $null; Arguments = $null
            Url = $expected.Url; Icon = (Join-Path $upperData 'AYMURAI.ICO')
        }
        Test-AymuraiShortcutMatch -Expected $expected -Current @($current) | Should -BeTrue
    }
}

Describe 'Acceso .lnk en modo app' -Skip:(-not $script:OnWindows) {
    BeforeEach { $layout = Initialize-TestLayout }

    It 'abre la URL con Chrome en modo --app y usa el ícono de AymurAI' {
        Add-FakeBrowser $layout.Chrome; Add-FakeBrowser $layout.Edge
        $result = Install-Test $layout -IconSource $layout.Icon
        $result.Spec.Browser | Should -Be 'Chrome'
        $lnk = Read-AymuraiLnkFile -Path (Join-Path $layout.Desktop 'AymurAI.lnk')
        $lnk.Target | Should -Be $layout.Chrome
        $lnk.Arguments | Should -Be "--app=$script:AppUrl"
        $lnk.Icon | Should -Be ((Join-Path $layout.Data 'aymurai.ico') + ',0')
    }

    It 'sin ícono propio usa el ícono del navegador' {
        Add-FakeBrowser $layout.Edge
        Install-Test $layout | Out-Null
        (Read-AymuraiLnkFile -Path (Join-Path $layout.Desktop 'AymurAI.lnk')).Icon | Should -Be "$($layout.Edge),0"
    }

    It 'es idempotente' {
        Add-FakeBrowser $layout.Chrome
        Install-Test $layout -IconSource $layout.Icon | Out-Null
        (Install-Test $layout -IconSource $layout.Icon).Changed | Should -BeFalse
        (Get-Status $layout).InSync | Should -BeTrue
    }

    It 'reemplaza un .url anterior cuando aparece un navegador' {
        Install-Test $layout | Out-Null
        Join-Path $layout.Desktop 'AymurAI.url' | Should -Exist
        Add-FakeBrowser $layout.Edge
        (Install-Test $layout).Changed | Should -BeTrue
        Join-Path $layout.Desktop 'AymurAI.url' | Should -Not -Exist
        Join-Path $layout.Desktop 'AymurAI.lnk' | Should -Exist
    }

    It 'repara un acceso modificado a mano' {
        Add-FakeBrowser $layout.Chrome
        Install-Test $layout | Out-Null
        $path = Join-Path $layout.Desktop 'AymurAI.lnk'
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
        $shortcut.Arguments = '--app=https://otro.sitio/'
        $shortcut.Save()
        (Get-Status $layout).InSync | Should -BeFalse
        (Install-Test $layout).Changed | Should -BeTrue
        (Read-AymuraiLnkFile -Path $path).Arguments | Should -Be "--app=$script:AppUrl"
    }
}

Describe 'Carpeta de datos de alcance AllUsers' -Skip:(-not $script:IsElevated) {
    BeforeEach {
        $script:AymuraiDiscardedDirectory = $null
        $dataPath = Join-Path $TestDrive ('ProgramData-' + [guid]::NewGuid().ToString('N'))
    }

    It 'la crea con escritura solo para SYSTEM y Administradores' {
        Protect-AymuraiDataDirectory -Path $dataPath
        $acl = Get-Acl -LiteralPath $dataPath
        $acl.AreAccessRulesProtected | Should -BeTrue
        $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value | Should -Be 'S-1-5-32-544'
        $writers = $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | Where-Object {
            $_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::Write
        } | ForEach-Object { $_.IdentityReference.Value }
        @($writers | Sort-Object -Unique) | Should -Be @('S-1-5-18', 'S-1-5-32-544')
    }

    It 'aparta una carpeta que es un enlace (junction) sin tocar su destino' {
        $target = Join-Path $TestDrive ('destino-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $target | Out-Null
        New-Item -ItemType Junction -Path $dataPath -Target $target | Out-Null
        Protect-AymuraiDataDirectory -Path $dataPath
        (Get-Item -LiteralPath $dataPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint | Should -Be 0
        $script:AymuraiDiscardedDirectory | Should -Not -BeNullOrEmpty
        (Get-Acl -LiteralPath $target).AreAccessRulesProtected | Should -BeFalse
    }

    It 'aparta una carpeta que contiene un enlace' {
        New-Item -ItemType Directory -Path $dataPath | Out-Null
        $target = Join-Path $TestDrive ('destino-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $target | Out-Null
        New-Item -ItemType Junction -Path (Join-Path $dataPath 'shortcut.log') -Target $target | Out-Null
        Protect-AymuraiDataDirectory -Path $dataPath
        Join-Path $dataPath 'shortcut.log' | Should -Not -Exist
        $script:AymuraiDiscardedDirectory | Should -Not -BeNullOrEmpty
    }

    It 'conserva una carpeta propia y confiable' {
        Protect-AymuraiDataDirectory -Path $dataPath
        Set-Content -LiteralPath (Join-Path $dataPath 'shortcut.log') -Value 'linea'
        Protect-AymuraiDataDirectory -Path $dataPath
        $script:AymuraiDiscardedDirectory | Should -BeNullOrEmpty
        Get-Content -LiteralPath (Join-Path $dataPath 'shortcut.log') | Should -Be 'linea'
    }
}

Describe 'Ejecución como script' {
    BeforeAll {
        $script:ScriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Install-AymuraiShortcut.ps1'
        $script:Shell = (Get-Process -Id $PID).Path
    }

    It 'termina con código 1 y no toca nada ante una URL inválida' {
        # Windows PowerShell 5.1 convierte el stderr redirigido de un proceso hijo en
        # errores, y con 'Stop' (como en GitHub Actions) eso cortaría el test antes de
        # leer el código de salida, que es lo que importa acá.
        $ErrorActionPreference = 'Continue'
        & $script:Shell -NoProfile -NonInteractive -File $script:ScriptPath -Url 'ftp://x' -Scope CurrentUser 2>$null |
            Out-Null
        $LASTEXITCODE | Should -Be 1
    }

    It '-Status termina con código 2 si el acceso no existe' -Skip:(-not $script:OnWindows) {
        & $script:Shell -NoProfile -NonInteractive -File $script:ScriptPath -Scope CurrentUser `
            -Name ('AymurAI-test-' + [guid]::NewGuid().ToString('N')) -Status | Out-Null
        $LASTEXITCODE | Should -Be 2
    }
}
