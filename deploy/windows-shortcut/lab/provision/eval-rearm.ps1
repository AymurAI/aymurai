# Las cajas se arman con versiones de evaluación de Windows (180 días el
# servidor, 90 el cliente) que cuentan desde que se armó la caja. Si la licencia
# está vencida o vence en menos de un día, la renueva con "slmgr /rearm".
# Vagrant reinicia la VM al terminar.
$ErrorActionPreference = 'Stop'

$product = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'" |
    Select-Object -First 1
$service = Get-CimInstance SoftwareLicensingService
$minutes = [int] $product.GracePeriodRemaining
Write-Output ("Licencia: estado {0}, quedan {1:N1} días, rearms disponibles {2}" -f `
    $product.LicenseStatus, ($minutes / 1440), $service.RemainingWindowsReArmCount)

# LicenseStatus: 1 = con licencia, 2-4 = período de gracia, 5 = notificación (vencida).
if ($product.LicenseStatus -eq 5 -or $minutes -lt 1440) {
    if ($service.RemainingWindowsReArmCount -lt 1) { throw 'La evaluación venció y no quedan rearms: usar una caja más nueva.' }
    & cscript.exe //nologo "$env:SystemRoot\System32\slmgr.vbs" /rearm
    Write-Output 'Evaluación renovada; reiniciando.'
}
