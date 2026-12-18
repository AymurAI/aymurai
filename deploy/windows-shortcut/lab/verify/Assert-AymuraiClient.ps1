<#
.SYNOPSIS
    Verifica, en una PC cliente, que el acceso directo a AymurAI quedó bien
    instalado y que la web app es alcanzable desde esa PC.

.DESCRIPTION
    Imprime una línea PASS/FAIL por comprobación y termina con un código igual a
    la cantidad de fallas (0 = todo bien). Sirve en el laboratorio y en una PC
    piloto real.

.EXAMPLE
    C:\lab\Assert-AymuraiClient.ps1 -Url https://aymurai.lab.test:8443 -ExpectGpo 'AymurAI - acceso directo en el escritorio'
#>
param(
    [string] $Url = 'https://aymurai2.jusbaires.gob.ar',
    [string] $Name = 'AymurAI',
    [string] $Browser = 'Auto',
    [string] $ExpectGpo,
    [string] $ScriptPath = (Join-Path $PSScriptRoot 'Install-AymuraiShortcut.ps1')
)

$failures = 0
function Write-Check([string] $Label, [bool] $Ok, [string] $Detail) {
    $mark = if ($Ok) { 'PASS' } else { 'FAIL' }
    Write-Output ('{0}  {1}{2}' -f $mark, $Label, $(if ($Detail) { " - $Detail" } else { '' }))
    if (-not $Ok) { $script:failures++ }
}

$uri = [Uri] $Url

$dns = Resolve-DnsName $uri.Host -ErrorAction SilentlyContinue | Where-Object IPAddress
Write-Check "DNS resuelve $($uri.Host)" ([bool] $dns) (($dns | ForEach-Object IPAddress) -join ', ')

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
try {
    $response = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 15
    Write-Check 'HTTPS responde con certificado de confianza' ($response.StatusCode -eq 200) "HTTP $($response.StatusCode)"
} catch {
    Write-Check 'HTTPS responde con certificado de confianza' $false $_.Exception.Message
}

$status = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ScriptPath -Url $Url -Name $Name -Browser $Browser -Status
$statusCode = $LASTEXITCODE
$report = $null
try { $report = ($status -join "`n") | ConvertFrom-Json } catch { $report = $null }
$detail = if ($report) { "$($report.Expected.Kind) $($report.Expected.Browser) $($report.Expected.Path)" } else { "código $statusCode" }
Write-Check 'Acceso directo instalado y al día' ($statusCode -eq 0) $detail

$log = Join-Path $env:ProgramData 'AymurAI\shortcut.log'
$lastLine = if (Test-Path $log) { Get-Content $log -Tail 1 }
Write-Check 'Registro del script sin errores' ([bool] $lastLine -and $lastLine -notmatch 'ERROR') $lastLine

if ($ExpectGpo) {
    $gpresult = gpresult /scope computer /r 2>&1 | Out-String
    Write-Check "GPO aplicada: $ExpectGpo" ($gpresult -match [regex]::Escape($ExpectGpo))
}

exit $failures
