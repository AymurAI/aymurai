# Acceso directo a AymurAI en las PC Windows
Idioma: [English](README.md) | **Español**

Herramientas para que el acceso a la web app de AymurAI
(`https://aymurai2.jusbaires.gob.ar`) aparezca en el escritorio de todas las PC
Windows 10/11 del organismo, distribuido desde un punto central.

| Archivo | Para qué sirve |
|---|---|
| [`Install-AymuraiShortcut.ps1`](Install-AymuraiShortcut.ps1) | Crea, actualiza, verifica o quita el acceso en una PC. Es lo que se distribuye. |
| [`aymurai.ico`](aymurai.ico) | Ícono del acceso (se copia junto al script). |
| [`gpo/New-AymuraiStartupGpo.ps1`](gpo/New-AymuraiStartupGpo.ps1) | Arma automáticamente la GPO que ejecuta el script al iniciar cada PC. |
| [`ansible/`](ansible/) | Despliegue por WinRM, sin GPO. |
| [`tests/`](tests/) | Tests automáticos del script (Pester). |
| [`lab/`](lab/) | Laboratorio con servidor, controlador de dominio y PC cliente para ensayar el despliegue. |

## Qué hace el script

- Crea `AymurAI` en el **escritorio público** (`C:\Users\Public\Desktop`), visible
  para todos los usuarios de la PC, incluidos los que todavía no iniciaron sesión.
- Si hay **Chrome** instalado para toda la máquina, el acceso abre AymurAI con
  Chrome en modo aplicación (`--app`): una ventana propia, sin pestañas ni barra de
  direcciones. Si no hay Chrome, usa **Edge** de la misma forma. Si no hay ninguno,
  crea un acceso `.url` que abre en el navegador predeterminado.
  `-Browser Chrome|Edge|Default` fija la elección.
- Es **idempotente**: se puede ejecutar en cada arranque. Si el acceso ya está bien
  no lo toca; si cambió la URL o el navegador disponible, lo corrige; si alguien
  lo modificó a mano, lo repara.
- Registra lo que hace en `C:\ProgramData\AymurAI\shortcut.log`. Esa carpeta queda con
  escritura solo para SYSTEM y Administradores; si ya existía creada por otro usuario o
  contiene enlaces, la aparta (`AymurAI.descartada-<fecha>`) y crea una nueva, para que
  nadie pueda redirigir lo que el script escribe como SYSTEM.
- Códigos de salida: `0` correcto, `1` error, `2` (solo con `-Status`) el acceso
  falta o difiere.

```powershell
# Instalar o actualizar (como administrador o SYSTEM)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1
# Verificar sin modificar nada (devuelve un JSON y el código 0 o 2)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-AymuraiShortcut.ps1 -Status
# Quitar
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
   (`C:\Program Files\Google\Chrome`). Las instalaciones por usuario no cuentan, y
   en ese caso se usa Edge.
4. **Política de ejecución.** Si una GPO del dominio fija la política de ejecución
   de PowerShell en `AllSigned`, `-ExecutionPolicy Bypass` no alcanza: hay que firmar
   el script con el certificado de firma de código del organismo
   (`Set-AuthenticodeSignature`).

## Opción A: GPO con script de inicio (recomendada si hay dominio)

La GPO ejecuta el script como SYSTEM al iniciar cada PC, leyéndolo desde NETLOGON.

### Con el script incluido

En un controlador de dominio o una PC con RSAT, con una cuenta de administración
de GPO:

```powershell
cd deploy\windows-shortcut\gpo
# 1. Ver qué haría, sin cambiar nada
.\New-AymuraiStartupGpo.ps1 -LinkTarget 'OU=Piloto,OU=Equipos,DC=jusbaires,DC=gob,DC=ar' -WhatIf
# 2. Aplicarlo sobre una OU piloto
.\New-AymuraiStartupGpo.ps1 -LinkTarget 'OU=Piloto,OU=Equipos,DC=jusbaires,DC=gob,DC=ar'
```

El script:

1. copia `Install-AymuraiShortcut.ps1` y `aymurai.ico` a `\\<dominio>\NETLOGON\aymurai`;
2. crea la GPO "AymurAI - acceso directo en el escritorio", solo con configuración de equipo;
3. activa *Esperar siempre a la red al iniciar el equipo y al iniciar sesión*;
4. registra el script de inicio;
5. vincula la GPO a la OU indicada.

Todo se escribe en el controlador con el rol de emulador PDC, para no repartir
la GPO entre réplicas, y al final se verifica que la versión en AD y en `GPT.INI`
coincidan. Se puede volver a ejecutar sin problema: si no hay cambios, no toca la
GPO. Cuando la prueba piloto funcione, se vincula a las OU definitivas con
`-LinkTarget` o desde la consola de GPO.

### A mano, desde la consola de administración de directivas de grupo

1. Copiar `Install-AymuraiShortcut.ps1` y `aymurai.ico` a `\\<dominio>\NETLOGON\aymurai\`.
2. Crear una GPO y editar *Configuración del equipo > Directivas > Configuración de
   Windows > Scripts (inicio o apagado) > Inicio > Agregar*:
   - Nombre del script: `powershell.exe`
   - Parámetros: `-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "\\<dominio>\NETLOGON\aymurai\Install-AymuraiShortcut.ps1"`
3. En la misma GPO: *Configuración del equipo > Directivas > Plantillas administrativas >
   Sistema > Inicio de sesión > Esperar siempre a la red al iniciar el equipo y al
   iniciar sesión* = **Habilitada**.
4. Vincular la GPO a la OU piloto.

### Cuándo se aplica y cómo verificarlo

- Los scripts de inicio corren al **reiniciar** la PC. Con el *inicio rápido* de
  Windows 10/11 activado, apagar y encender no siempre cuenta como reinicio; el
  acceso aparece en el primer reinicio real (por ejemplo, tras las actualizaciones).
- Para probar en una PC piloto: `gpupdate /force`, reiniciar y después, como
  administrador:

  ```powershell
  \\<dominio>\NETLOGON\aymurai\Install-AymuraiShortcut.ps1 -Status
  gpresult /scope computer /r      # la GPO debe figurar como aplicada
  ```

  [`lab/verify/Assert-AymuraiClient.ps1`](lab/verify/Assert-AymuraiClient.ps1) hace
  todas las comprobaciones juntas (DNS, HTTPS, acceso, registro y GPO).
- Para retirarlo: agregar `-Uninstall` a los parámetros del script de inicio, dejar
  pasar un reinicio en todas las PC y luego desvincular la GPO.

## Opción B: preferencias de GPO (sin script)

*Configuración del equipo > Preferencias > Configuración de Windows > Accesos directos >
Nuevo*, con acción **Actualizar**, tipo de destino **URL**, ubicación **Escritorio de
todos los usuarios** y la URL de AymurAI. Es la vía más simple, pero solo crea un acceso
que abre una pestaña del navegador predeterminado: no elige Chrome o Edge en modo
aplicación ni repara cambios.

## Opción C: SCCM, Intune, PDQ u otra herramienta de distribución

Empaquetar `Install-AymuraiShortcut.ps1` con `aymurai.ico`:

| | Comando |
|---|---|
| Instalar | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File Install-AymuraiShortcut.ps1` |
| Desinstalar | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File Install-AymuraiShortcut.ps1 -Uninstall` |
| Detección | `... -Status`: código 0 si está instalado y al día |

## Opción D: Ansible por WinRM (sin dominio o para una prueba piloto)

Requiere WinRM habilitado en las PC y una cuenta administradora local. El script se
copia a una carpeta temporal privada de esa cuenta, se ejecuta y se borra. Las
variables `aymurai_url`, `aymurai_browser` y `aymurai_state` se toman del inventario o
de `-e`. Ver
[`ansible/deploy-shortcut.yml`](ansible/deploy-shortcut.yml) y
[`ansible/inventory.example.yml`](ansible/inventory.example.yml).

```bash
ansible-galaxy collection install ansible.windows && pip install pywinrm
ansible-playbook -i inventory.yml deploy-shortcut.yml                       # instalar
ansible-playbook -i inventory.yml deploy-shortcut.yml -e aymurai_state=absent  # quitar
```

## Alternativa a futuro: instalarla como aplicación (PWA) por política del navegador

Chrome y Edge pueden instalar la web app de manera forzada con la política
`WebAppInstallForceList`, con ícono en el escritorio y en el menú Inicio:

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
| Servidor caído | `docker compose -p aymurai-lab stop` y reiniciar cli01 | El acceso se crea igual; el registro dice que el ícono no se actualizó |
| Cambio de URL | Volver a correr `New-AymuraiStartupGpo.ps1 -Url ...` en dc01 y reiniciar cli01 | El acceso apunta a la nueva URL |
| Sin Chrome / con Chrome | Instalar Chrome para toda la máquina en cli01 y reiniciar | El acceso pasa de Edge a Chrome |
| Modificación manual | Cambiar el destino del acceso y reiniciar | Se repara |
| Retiro | Parámetro `-Uninstall` en la GPO y reiniciar | El acceso desaparece |

Para volver al estado limpio: `vagrant snapshot restore cli01 en-dominio`. Para
apagar todo: `vagrant halt` y `docker compose -p aymurai-lab down`.

## Si algo falla

- Registro en la PC: `C:\ProgramData\AymurAI\shortcut.log`.
- `-Status` muestra en JSON el acceso esperado y el existente.
- Si el acceso no aparece con la GPO: confirmar con `gpresult` que la GPO se aplica,
  que la PC lee `\\<dominio>\NETLOGON\aymurai` y que hubo un reinicio real.
