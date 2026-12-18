# Acceso directo a AymurAI en las PC Windows
Idioma: [English](README.md) | **Español**

Herramientas para que el acceso a la web app de AymurAI
(`https://aymurai2.jusbaires.gob.ar`) aparezca en el escritorio de todas las PC
Windows del organismo, distribuido desde un punto central: una directiva de grupo
(GPO) de Active Directory, una herramienta de distribución de software o Ansible.
Ensayamos el despliegue por GPO y por Ansible en un laboratorio con Windows Server
2022 y Windows 11 ([`lab/`](lab/)). No lo probamos en Windows 10.

Las siglas y los términos de administración de Windows que usa esta guía (GPO, OU,
NETLOGON, SYSTEM, RSAT, entre otros) se explican al final, en
[Siglas y términos](#siglas-y-términos).

| Archivo | Para qué sirve |
|---|---|
| [`Install-AymuraiShortcut.ps1`](Install-AymuraiShortcut.ps1) | Crea, actualiza, verifica o quita el acceso en una PC. Es lo que se distribuye. |
| [`aymurai.ico`](aymurai.ico) | Ícono del acceso (se copia junto al script). |
| [`gpo/New-AymuraiStartupGpo.ps1`](gpo/New-AymuraiStartupGpo.ps1) | Arma la GPO que ejecuta el script al iniciar cada PC. |
| [`ansible/`](ansible/) | Despliegue por WinRM, sin GPO. |
| [`tests/`](tests/) | Tests automáticos del script, con Pester (el framework de tests de PowerShell). |
| [`lab/`](lab/) | Laboratorio con servidor, controlador de dominio y PC cliente para ensayar el despliegue. |

## Qué hace el script

- Crea `AymurAI` en el **escritorio público** (`C:\Users\Public\Desktop`), visible
  para todos los usuarios de la PC, incluidos los que todavía no iniciaron sesión.
- Si hay **Chrome** instalado para toda la máquina, el acceso abre AymurAI con
  Chrome en una ventana propia (`--app`), sin pestañas ni barra de direcciones. Si
  no hay Chrome, usa **Edge** de la misma forma. Si no hay ninguno, crea un acceso
  `.url`, que abre una pestaña del navegador predeterminado.
- `-Browser Chrome` o `-Browser Edge` usa siempre ese navegador. En una PC donde no
  esté instalado para toda la máquina, no pasa al otro: crea el acceso `.url`.
  `-Browser Default` crea siempre el `.url`.
- Se puede ejecutar en cada arranque (es idempotente). Si el acceso ya está bien, no
  lo toca; si cambió la URL o el navegador disponible, lo corrige; si alguien lo
  borró o lo modificó a mano, lo repara.
- Toma el ícono de `aymurai.ico`, en la carpeta del script; si no está, lo descarga
  de `<Url>/favicon.ico`. Si no consigue ninguno, el acceso queda con el ícono del
  navegador.
- Registra lo que hace en `C:\ProgramData\AymurAI\shortcut.log`. Esa carpeta queda con
  escritura solo para SYSTEM y Administradores. Si la carpeta, o algo dentro de ella,
  es un enlace o tiene un dueño distinto de SYSTEM, Administradores o TrustedInstaller,
  la aparta (`AymurAI.descartada-<fecha>`) y crea una nueva, para que nadie pueda
  redirigir lo que el script escribe como SYSTEM.
- Escribe en la salida una línea `CHANGED` o `UNCHANGED`, con el tipo de acceso, el
  navegador y la ruta. Códigos de salida: `0` correcto; `1` error, con el detalle en
  una línea del registro que empieza con `ERROR:`; `2` (solo con `-Status`) el acceso
  falta o difiere.

```powershell
# Instalar o actualizar (como administrador o SYSTEM)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1
# Verificar sin modificar nada (devuelve un JSON y el código 0 o 2). Si el acceso se
# instaló con -Url o -Browser, repetirlos: sin ellos, compara contra los valores por defecto.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1 -Status
# Quitar el acceso y el ícono (la carpeta C:\ProgramData\AymurAI queda, con el registro)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1 -Uninstall
# Solo para el usuario actual, sin permisos de administrador
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1 -Scope CurrentUser
```

## Antes de desplegar

1. **Nombre y certificado.** Desde una PC cliente, `https://aymurai2.jusbaires.gob.ar`
   tiene que abrir sin advertencias: el nombre se resuelve en el DNS interno y el
   certificado lo emite una CA en la que las PC ya confían.
2. **Proxy.** Si las PC navegan por un proxy, agregar `aymurai2.jusbaires.gob.ar` a
   las excepciones (lista de exclusión o archivo PAC). Si no, el acceso abre una
   página de error del proxy.
3. **Chrome.** El script solo detecta Chrome instalado para toda la máquina
   (`C:\Program Files\Google\Chrome` o `C:\Program Files (x86)\Google\Chrome`). Las
   instalaciones por usuario no cuentan, y en ese caso se usa Edge.
4. **Archivos descargados.** Si la carpeta llegó en un ZIP descargado de internet,
   desbloquear los scripts desde la carpeta descomprimida:
   `Get-ChildItem -Recurse | Unblock-File`.
5. **Política de ejecución.** Revisarla en una PC cliente con
   `Get-ExecutionPolicy -List`. Si `MachinePolicy` dice `Undefined`, no hace falta
   nada más. Cualquier otro valor lo fija una GPO del dominio y manda sobre el
   `-ExecutionPolicy Bypass` de los comandos de esta guía:
   - `AllSigned`: firmar `Install-AymuraiShortcut.ps1` con el certificado de firma de
     código del organismo (`Set-AuthenticodeSignature`) en la carpeta de origen, no
     en NETLOGON, porque cada ejecución de `New-AymuraiStartupGpo.ps1` reemplaza esa
     copia. El certificado tiene que estar en el almacén *Editores de confianza* de
     las PC, que se puede distribuir por GPO: si PowerShell tiene que preguntar si
     confía en el firmante, el script de inicio no corre. Si la misma política
     alcanza al equipo donde se arma la GPO, firmar también
     `New-AymuraiStartupGpo.ps1`.
   - `RemoteSigned` o `Unrestricted`: PowerShell puede tratar NETLOGON como una
     ubicación de internet y no ejecutar el script si no está firmado. Firmarlo como
     en el caso anterior lo evita; sin firma, confirmar en la PC piloto que el acceso
     aparece antes de extender a otras OU.
   - `Restricted`: la PC no ejecuta ningún script de PowerShell, firmado o no. Hay
     que cambiar esa directiva antes de usar el script.

## Opción A: GPO con script de inicio (recomendada si hay dominio)

La GPO ejecuta el script como SYSTEM al iniciar cada PC, leyéndolo desde NETLOGON.

### Con el script incluido

En un controlador de dominio o una PC con RSAT, en Windows PowerShell como
administrador y con una cuenta que pueda crear GPO, vincularlas en la OU elegida y
escribir en NETLOGON:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
cd deploy\windows-shortcut\gpo
# 1. Ver qué haría, sin cambiar nada
.\New-AymuraiStartupGpo.ps1 -LinkTarget 'OU=Piloto,OU=Equipos,DC=jusbaires,DC=gob,DC=ar' -WhatIf
# 2. Aplicarlo sobre una OU piloto
.\New-AymuraiStartupGpo.ps1 -LinkTarget 'OU=Piloto,OU=Equipos,DC=jusbaires,DC=gob,DC=ar'
```

`-LinkTarget` recibe el nombre distinguido de la OU. La primera vez, `-WhatIf`
muestra solo la copia de archivos y la creación de la GPO: el resto de los pasos
necesita que la GPO ya exista.

El script:

1. copia `Install-AymuraiShortcut.ps1` y `aymurai.ico` a `\\<dominio>\NETLOGON\aymurai`;
2. crea la GPO "AymurAI - acceso directo en el escritorio", solo con configuración de equipo;
3. activa *Esperar siempre a la red al iniciar el equipo y al iniciar sesión*, para
   que la PC encuentre NETLOGON al arrancar;
4. registra el script de inicio, que corre como SYSTEM;
5. vincula la GPO a la OU indicada.

Todo se escribe en el controlador con el rol de emulador PDC, para no repartir la
GPO entre réplicas, y al final se verifica que la versión en AD y en `GPT.INI` (en
SYSVOL) coincidan. Se puede volver a ejecutar con los mismos parámetros: si no hay
cambios, no toca la GPO. Cuando la prueba piloto funcione, se vincula a las OU
definitivas con `-LinkTarget` o desde la consola de GPO.

Si el dominio tiene varios controladores, conviene esperar a que la GPO y los
archivos lleguen al controlador que usa la PC piloto antes de reiniciarla. Si no
llegaron, ese primer reinicio no trae el acceso y hace falta otro.

Parámetros:

- `-Url`: otra dirección de AymurAI (por defecto, `https://aymurai2.jusbaires.gob.ar`).
- `-Browser Auto|Chrome|Edge|Default`: se pasa al script de cada PC (ver
  [Qué hace el script](#qué-hace-el-script)).
- `-SkipWaitForNetwork`: no activa *Esperar siempre a la red*. Esa directiva hace que
  la PC espere a la red antes del inicio de sesión, lo que puede alargarlo; sin
  ella, si la red no está lista cuando arranca la PC, el acceso aparece recién en un
  reinicio posterior.
- `-GpoName`: otro nombre para la GPO. Tiene que ser una GPO nueva o una que ya haya
  creado este script: cada ejecución le deshabilita la configuración de usuario y
  reemplaza su lista de scripts de inicio.
- `-ShareFolder`: otra carpeta compartida en lugar de `\\<dominio>\NETLOGON\aymurai`.
  Las PC ejecutan como SYSTEM lo que haya ahí, así que solo los administradores
  tienen que poder escribir en ella.

Cada ejecución vuelve a escribir el script de inicio con los parámetros que recibe.
Si la primera vez se usó `-Url`, `-Browser`, `-SkipWaitForNetwork`, `-GpoName` o
`-ShareFolder`, hay que repetirlos en cada ejecución posterior, incluidas las que
vinculan otras OU; si no, el comando vuelve a los valores por defecto.

### A mano, desde la consola de administración de directivas de grupo

1. Copiar `Install-AymuraiShortcut.ps1` y `aymurai.ico` a `\\<dominio>\NETLOGON\aymurai\`.
2. Crear una GPO y editar *Configuración del equipo > Directivas > Configuración de
   Windows > Scripts (inicio o apagado) > Inicio > Agregar*, en la pestaña *Scripts*
   (no *Scripts de PowerShell*):
   - Nombre del script: `powershell.exe`
   - Parámetros: `-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "\\<dominio>\NETLOGON\aymurai\Install-AymuraiShortcut.ps1"`
3. En la misma GPO: *Configuración del equipo > Directivas > Plantillas administrativas >
   Sistema > Inicio de sesión > Esperar siempre a la red al iniciar el equipo y al
   iniciar sesión* = **Habilitada** (en Windows en inglés, *Always wait for the
   network at computer startup and logon*).
4. Vincular la GPO a la OU piloto.

### Cuándo se aplica y cómo verificarlo

- Los scripts de inicio corren al **reiniciar** la PC. Con el *inicio rápido* de
  Windows activado, apagar y encender no siempre cuenta como reinicio; el acceso
  aparece en el primer reinicio real (por ejemplo, el que piden las actualizaciones
  de Windows).
- Para probar en una PC piloto: `gpupdate /force`, reiniciar y después, como
  administrador:

  ```powershell
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File \\<dominio>\NETLOGON\aymurai\Install-AymuraiShortcut.ps1 -Status
  gpresult /scope computer /r      # la GPO debe figurar como aplicada
  ```

  Si la GPO se armó con `-Url` o `-Browser`, agregar los mismos valores a `-Status`:
  sin ellos, compara contra los valores por defecto y termina con `2`. Después de
  otro reinicio, la última línea de `shortcut.log` tiene que empezar con
  `sin cambios:`.

  [`lab/verify/Assert-AymuraiClient.ps1`](lab/verify/Assert-AymuraiClient.ps1) hace
  todas las comprobaciones juntas (DNS, HTTPS, acceso, registro y GPO).
- Para retirarlo: agregar `-Uninstall` a los parámetros del script de inicio, dejar
  pasar un reinicio en todas las PC, desvincular la GPO y borrar
  `\\<dominio>\NETLOGON\aymurai`. Mientras dure el retiro, no volver a ejecutar
  `New-AymuraiStartupGpo.ps1`: reescribe los parámetros y quita `-Uninstall`.

## Opción B: preferencias de GPO (sin script)

*Configuración del equipo > Preferencias > Configuración de Windows > Accesos directos >
Nuevo*, con acción **Actualizar**, tipo de destino **URL**, ubicación **Escritorio de
todos los usuarios** y la URL de AymurAI. Es la vía más simple y, con la acción
*Actualizar*, se vuelve a aplicar en cada actualización de directivas, así que repone
el acceso si alguien lo borra. Pero abre una pestaña del navegador predeterminado,
sin ventana propia, y no elige entre Chrome y Edge.

## Opción C: SCCM, Intune, PDQ u otra herramienta de distribución

Configuration Manager (SCCM), Intune y PDQ Deploy instalan software en muchas PC
desde una consola central. Empaquetar `Install-AymuraiShortcut.ps1` con
`aymurai.ico` y ejecutarlo como SYSTEM:

| | Comando o regla |
|---|---|
| Instalar | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File Install-AymuraiShortcut.ps1` |
| Desinstalar | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File Install-AymuraiShortcut.ps1 -Uninstall` |
| Detección | Regla por archivo: existe `C:\Users\Public\Desktop\AymurAI.lnk` o `C:\Users\Public\Desktop\AymurAI.url` |

La regla por archivo detecta que el acceso existe, no que apunte a la dirección
vigente. `-Status` no sirve como script de detección: SCCM toma su código `2` como un
error y no como «no instalado», y la detección corre sin el resto del paquete.

Si la herramienta ejecuta el comando desde un proceso de 32 bits, como hace Intune
con las aplicaciones Win32, reemplazar `powershell.exe` por
`%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe`. En 32 bits, el
script puede no encontrar Chrome de 64 bits y crear el acceso con Edge.

## Opción D: Ansible por WinRM (PC fuera del dominio o prueba piloto)

Ansible es una herramienta de automatización que corre en un servidor Linux y se
conecta a cada PC por WinRM. Requiere WinRM habilitado en las PC y una cuenta que
sea administradora local. El script se copia a una carpeta temporal privada de esa
cuenta, se ejecuta y se borra. Las variables `aymurai_url`, `aymurai_browser` y
`aymurai_state` se toman del inventario o de `-e`. Ver
[`ansible/deploy-shortcut.yml`](ansible/deploy-shortcut.yml) y
[`ansible/inventory.example.yml`](ansible/inventory.example.yml).

El inventario de ejemplo usa Kerberos, que sirve para PC del dominio con una cuenta
del dominio que sea administradora local (y necesita `pip install pywinrm[kerberos]`
y el reino configurado en `/etc/krb5.conf`). Para PC fuera del dominio, usar
`ansible_winrm_transport: ntlm` con la cuenta administradora local de cada PC.

```bash
ansible-galaxy collection install ansible.windows && pip install pywinrm
ansible-playbook -i inventory.yml deploy-shortcut.yml                       # instalar
ansible-playbook -i inventory.yml deploy-shortcut.yml -e aymurai_state=absent  # quitar
```

## Alternativa a futuro: instalarla como aplicación web (PWA) por política del navegador

Chrome y Edge pueden instalar una aplicación web progresiva (PWA) de manera forzada
con la política `WebAppInstallForceList`, con ícono en el escritorio y en el menú
Inicio:

```json
[{"url": "https://aymurai2.jusbaires.gob.ar/", "default_launch_container": "window", "create_desktop_shortcut": true}]
```

Para que quede bien instalada, el `manifest.json` del frontend necesita íconos PNG
de 192 y 512 px (hoy solo tiene el `.ico`). Hasta entonces, conviene el script.

## Pruebas

### Nivel 1: tests del script

Los tests con [Pester](https://pester.dev) en [`tests/`](tests/) cubren la validación
de la URL, la elección del navegador, el ícono, la creación de `.url` y `.lnk`, la
idempotencia, la reparación, `-Status` y `-Uninstall`. Trabajan sobre carpetas
temporales, sin tocar el escritorio real.

- En CI corren en Windows con Windows PowerShell 5.1 y PowerShell 7
  ([`.github/workflows/windows-shortcut.yml`](../../.github/workflows/windows-shortcut.yml)).
- En Windows: `Invoke-Pester .\tests -Output Detailed`.
- En Linux, sin los casos `.lnk` (necesitan Windows):

  ```bash
  docker run --rm -v "$PWD/deploy/windows-shortcut":/src:ro mcr.microsoft.com/powershell \
    pwsh -c 'Install-Module Pester -RequiredVersion 5.7.1 -Force; Invoke-Pester /src/tests -Output Detailed'
  ```

### Nivel 2: laboratorio cliente ↔ servidor

[`lab/`](lab/) levanta una réplica reducida del escenario real en una red aislada:

```
 host Linux 192.168.56.1        dc01 192.168.56.10            cli01 192.168.56.21
 servidor HTTPS de prueba  <──  AD lab.test, DNS, GPO,   ──>  Windows 11 unida al
 aymurai.lab.test:8443          NETLOGON                      dominio, OU=Equipos
```

- El servidor de prueba (nginx) imita la web app con un certificado de una CA de
  laboratorio. La PC cliente confía en esa CA, como las PC reales confían en la CA
  interna.
- dc01 crea el dominio y aplica la **misma** GPO que usaría IT, generada por
  `New-AymuraiStartupGpo.ps1`.
- cli01 entra al dominio en `OU=Equipos` y hay un usuario sin privilegios, `LAB\agente1`.

Requisitos: Vagrant 2.4 con el plugin `vagrant-libvirt` (o VirtualBox), Docker,
`openssl`, unos 10 GB de RAM libres y unos 50 GB de disco: cada caja ocupa 14–16 GB
y cada VM crece 4–5 GB. Las cajas (`gusztavvargadr/*`) son evaluaciones gratuitas de
Windows Server 2022 y Windows 11; se cambian con `LAB_SERVER_BOX`/`LAB_CLIENT_BOX` y
sus versiones con `LAB_SERVER_BOX_VERSION`/`LAB_CLIENT_BOX_VERSION` (en diciembre de
2026, las 2607.x no tenían publicado el archivo para libvirt). Si la evaluación
venció, el primer paso de cada VM la renueva con `slmgr /rearm`.

Notas para libvirt en Ubuntu:

- El usuario tiene que estar en el grupo `libvirt` (hasta volver a iniciar sesión,
  anteponer `sg libvirt -c "..."` a los comandos de Vagrant).
- `LAB_DC_POOL` y `LAB_CLIENT_POOL` eligen el pool de almacenamiento de cada VM, para
  repartirlas entre discos. Un pool dentro de `/home` necesita que AppArmor lo
  permita (agregar la ruta a `/etc/apparmor.d/local/abstractions/libvirt-qemu` y a
  `/etc/apparmor.d/local/usr.lib.libvirt.virt-aa-helper`) y que el usuario
  `libvirt-qemu` pueda atravesar las carpetas (`setfacl -m u:libvirt-qemu:x`).

```bash
cd deploy/windows-shortcut/lab
./server/gen-certs.sh
docker compose -f server/compose.yml -p aymurai-lab up -d
vagrant up --no-parallel dc01 cli01          # la primera vez descarga las cajas (~15 GB)
vagrant snapshot save cli01 en-dominio
```

**Escenario A: despliegue por GPO**

```bash
vagrant reload cli01        # reinicio real: corre el script de inicio
vagrant winrm cli01 -s powershell -c "C:\lab\Assert-AymuraiClient.ps1 -Url https://aymurai.lab.test:8443 -ExpectGpo 'AymurAI - acceso directo en el escritorio'"
```

Después, iniciar sesión en cli01 como `LAB\agente1` (misma contraseña que
`LAB_ADMIN_PASSWORD`) y comprobar que el ícono está en el escritorio y que abre
AymurAI en su propia ventana. cli01 acepta Escritorio remoto de ese usuario, así que
alcanza con un cliente RDP desde el equipo anfitrión, por ejemplo
`remmina -c rdp://192.168.56.21` con el usuario `agente1` y el dominio `LAB` en sus
campos respectivos (Remmina no separa `LAB\agente1` escrito junto). Con libvirt, las VM
no exponen la consola gráfica en red: para verla hace falta `virt-manager` o
`virt-viewer`.

**Escenario B: envío desde el servidor con Ansible**

```bash
vagrant winrm dc01 -s powershell -c "Remove-GPLink -Name 'AymurAI - acceso directo en el escritorio' -Target 'OU=Equipos,DC=lab,DC=test'"
cd ../ansible
ansible-playbook -i inventory.lab.yml deploy-shortcut.yml -e aymurai_state=absent
ansible-playbook -i inventory.lab.yml deploy-shortcut.yml      # "changed" la primera vez
ansible-playbook -i inventory.lab.yml deploy-shortcut.yml      # "ok": idempotente
```

**Otros casos para probar**

| Caso | Cómo | Resultado esperado |
|---|---|---|
| Servidor caído | `docker compose -p aymurai-lab stop` y reiniciar cli01 | El acceso se crea igual: el script y el ícono salen de NETLOGON, no del servidor de AymurAI |
| Cambio de URL | Volver a correr `New-AymuraiStartupGpo.ps1 -Url ...` en dc01 y reiniciar cli01 | El acceso apunta a la nueva URL |
| Sin Chrome / con Chrome | Instalar Chrome para toda la máquina en cli01 y reiniciar | El acceso pasa de Edge a Chrome |
| Modificación manual | Cambiar el destino del acceso y reiniciar | Se repara |
| Retiro | Parámetro `-Uninstall` en la GPO y reiniciar | El acceso desaparece |

Para volver al estado limpio: `vagrant snapshot restore cli01 en-dominio`. Para
apagar todo: `vagrant halt` y `docker compose -p aymurai-lab down`.

## Si algo falla

El primer lugar donde mirar es el registro de la PC,
`C:\ProgramData\AymurAI\shortcut.log`, y la salida de `-Status`, que muestra en JSON
el acceso esperado y el existente.

| Síntoma | Qué revisar |
|---|---|
| El acceso no aparece y no existe `shortcut.log` | El script no corrió o falló antes de crear el registro. Confirmar con `gpresult /scope computer /r` que la GPO se aplica (la que cuenta es la OU del **equipo**, no la del usuario), que hubo un reinicio real y que la PC puede leer `\\<dominio>\NETLOGON\aymurai`. Si una GPO fija la política de ejecución, revisar el punto 5 de [Antes de desplegar](#antes-de-desplegar). Para ver el error, ejecutar a mano, como administrador, el mismo comando que tiene la GPO: por ejemplo, una URL mal escrita en los parámetros termina con `URL inválida`. |
| El acceso no aparece y `shortcut.log` registra un error | Buscar la línea que empieza con `ERROR:`; el mensaje dice qué falló. Por ejemplo, un acceso denegado al escribir en el escritorio público. |
| El acceso abre una página de error del proxy | Falta la excepción de proxy para `aymurai2.jusbaires.gob.ar`. |
| La ventana muestra una advertencia de certificado | La PC no confía en la CA que emitió el certificado del sitio. |
| Abre con Edge aunque la PC tiene Chrome | Chrome está instalado solo para el usuario, no para toda la máquina. También pasa si la GPO se armó con `-Browser Edge` o si la herramienta de distribución ejecutó el script en 32 bits. |
| El acceso tiene el ícono de Chrome o Edge en lugar del logo de AymurAI | El script no pudo obtener el ícono: lo busca como `aymurai.ico` junto al script y, si no está, lo descarga de `favicon.ico`. El registro muestra `icono no actualizado:` y el motivo. |
| Aparece una carpeta `C:\ProgramData\AymurAI.descartada-<fecha>` | El script encontró la carpeta `AymurAI`, o algo dentro de ella, con un dueño distinto de SYSTEM o Administradores, o con enlaces, y la apartó por seguridad. Se puede revisar y borrar. |

## Siglas y términos

| Término | Qué es |
|---|---|
| Active Directory (AD) | El servicio de Windows que guarda los usuarios, los equipos y las directivas del dominio. |
| CA | La entidad que emite certificados para sitios web. Una PC abre un sitio sin advertencias solo si confía en la CA que emitió su certificado. |
| Controlador de dominio | Un servidor Windows que ejecuta Active Directory. Si el dominio tiene varios, se replican entre sí. |
| Emulador PDC | El controlador de dominio que las herramientas de GPO usan por defecto para escribir cambios. `New-AymuraiStartupGpo.ps1` hace todos sus cambios en ese controlador, para que no queden repartidos entre réplicas a medio sincronizar. |
| Escritorio público | La carpeta `C:\Users\Public\Desktop`. Lo que contiene aparece en el escritorio de todos los usuarios de la PC. |
| GPO | Directiva de grupo: un conjunto de configuraciones que Active Directory aplica a los equipos o usuarios de una OU. Puede incluir un script que cada PC ejecuta al arrancar. |
| Nombre distinguido | La ruta completa de un objeto en Active Directory, de lo particular a lo general, por ejemplo `OU=Piloto,OU=Equipos,DC=jusbaires,DC=gob,DC=ar`. |
| NETLOGON | Una carpeta compartida de los controladores de dominio que todas las PC del dominio pueden leer. Ahí queda el script. Donde dice `<dominio>` va el nombre DNS del dominio, por ejemplo `jusbaires.gob.ar`. |
| OU | Unidad organizativa: una carpeta de Active Directory que agrupa equipos o usuarios. Una GPO vinculada a una OU se aplica a lo que esa OU contiene. |
| PAC | El archivo de configuración automática de proxy: indica a los navegadores qué direcciones pasan por el proxy y cuáles van directo. |
| Política de ejecución | La regla que decide qué scripts de PowerShell pueden correr en la PC. `-ExecutionPolicy Bypass` la levanta para esa ejecución, salvo que una GPO del dominio fije otra. |
| RSAT | Las herramientas de administración remota del servidor: permiten administrar Active Directory y las GPO desde una PC que no es controlador de dominio. |
| SYSTEM | La cuenta interna de Windows con más permisos sobre la PC. Los scripts de inicio de equipo corren con ella. |
| SYSVOL | La carpeta compartida donde los controladores de dominio guardan los archivos de las GPO (entre ellos `GPT.INI`) y que replican entre sí. NETLOGON está dentro de ella. |
| WinRM | El servicio de Windows que permite ejecutar comandos en una PC a través de la red. |
