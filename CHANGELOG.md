# Cambios

## 2.1.0 (diciembre de 2026): fallos de instalación y avisos

Para aplicarlo en una placa ya instalada: `git pull && sudo bash scripts/install.sh`.
Conserva el bloqueador que tengas, pero vuelve a crear las reglas del cortafuegos.

### Correcciones
- Pi-hole recién instalado no bloqueaba nada: quedaba sin ninguna lista. Ahora se añade la de
  StevenBlack si no hay ninguna, también al repetir la instalación.
- La vuelta atrás del cortafuegos a los 10 minutos no llegaba a programarse nunca, y tampoco se abría
  SSH al equipo de la instalación: `sudo` borra `SSH_CONNECTION`. Ahora se busca en la sesión de origen.
- Si el DNS no respondía al instalar AdGuard, el script se cortaba antes de mostrar la contraseña y
  no instalaba las alertas.
- Reinstalar sin opciones con un bloqueador ya puesto lo apuntaba como "ninguno": perdía la regla del
  DNS, las alertas y las actualizaciones. Ahora se conserva.
- Repetir la instalación de Pi-hole ya no cambia la contraseña del panel.
- `picoclaw.sh instalar` acababa siempre en error (`tmp: unbound variable`).
- La hora de un corte de internet ya no se pierde si el aviso falla.

### Seguridad
- AdGuard Home v1.0.3 y Pi-hole v6.7, con sus parches de seguridad. Una tarea semanal de GitHub
  Actions avisa cuando hay versiones nuevas de lo fijado en `versiones.conf`.
- Se comprueban todas las claves del llavero de Tailscale, no solo la primera.
- `uninstall.sh` ya no quita el SSH solo con clave sin preguntar.
- `endurecer_ssh.sh` se deshace solo a los 10 minutos si no confirmas que puedes entrar.
- Las actualizaciones automáticas incluyen el kernel y el firmware de Raspberry Pi.

### Nuevo
- Alertas al volver de un apagón y cuando hay un reinicio pendiente; este también sale en `status.sh`.
- Latido opcional hacia un servicio como healthchecks.io, que avisa mientras la placa está apagada.

## 2.0.0 (octubre de 2026): revisión de seguridad

### Seguridad
- PicoClaw pasa a ser opcional y deja de poder ejecutar comandos por defecto. Antes corría con el
  usuario principal (con `sudo`) y la guía no pedía limitar quién podía escribir al bot. Todas sus
  versiones tienen una inyección de comandos sin parche (CVE-2026-36045). Ahora corre con su propio
  usuario sin privilegios, aislado por systemd, exige tu ID de Telegram y se actualiza a v0.3.1.
- Todas las descargas se verifican con SHA-256 (`versiones.conf`). Antes se instalaban paquetes
  `.deb` como root sin comprobarlos, también desde una tarea cron nocturna.
- Tailscale se instala desde su repositorio apt firmado, comprobando la huella de la clave, en lugar
  de `curl | sh`.
- Cortafuegos (ufw): entrada cerrada salvo SSH desde la red local, Tailscale y su puerto de
  conexiones directas.
- AdGuard Home deja de correr como root y se instala ya configurado, con contraseña y el panel solo
  accesible por Tailscale. Antes el asistente inicial quedaba abierto a toda la red local.
- Nuevo `endurecer_ssh.sh`: SSH solo con clave, comprobando antes que la del usuario funciona.
- Actualizaciones de seguridad automáticas del sistema y de Tailscale con `unattended-upgrades`.
- El token de Telegram de las alertas sale del script a `/etc/exitnode/alertas.env` (permisos 600)
  y ya no aparece en la lista de procesos.
- La guía de Smart TV recomendaba anunciar toda la red local a Tailscale; se retira y se explica
  por qué no funcionaba.

### Rendimiento
- UDP GRO forwarding en la interfaz de salida, como recomienda Tailscale para exit nodes en Linux.
- El cortafuegos permite el puerto 41641/udp para que Tailscale use conexiones directas en vez de relés.
- AdGuard: sin límite de 20 consultas/s por /24 (todos los dispositivos de Tailscale comparten
  rango y se frenaban entre sí), caché de 8 MB con respuesta optimista.

### Nuevo
- Pi-hole como alternativa a AdGuard (`bloqueador.sh instalar pihole`), con comparación medida
  en `pruebas/laboratorio_dns/`.
- `pruebas/benchmark_pi.sh` y `pruebas/velocidad_cliente.sh` para medir en la placa real.
- Pruebas automáticas (bats, unittest, shellcheck) en GitHub Actions.
- El instalador detecta y desactiva la configuración insegura de versiones anteriores.

### Correcciones
- Revisión independiente antes de publicar: la instalación de un bloqueador nuevo se cortaba al
  generar la contraseña (SIGPIPE con `pipefail`) y Pi-hole quedaba sin contraseña; el cron antiguo
  como única tarea cortaba la instalación; las alertas se paraban si Telegram no respondía;
  `--simular` no llegaba a los scripts que lanza el instalador; root escribía en la carpeta de
  PicoClaw (riesgo con enlaces simbólicos); AdGuard no arrancaba con IPv6 desactivado.
- El cortafuegos deja entrar siempre al equipo desde el que se instala y se desactiva solo a los
  10 minutos si no confirmas que sigues teniendo SSH.
- `status.sh` nunca detectaba el exit node aprobado: buscaba `"ExitNodeOption":true` sin espacio y
  Tailscale escribe el JSON con espacios. Ahora se lee con `jq`.
- `auto_update.sh` no actualizaba nunca (la URL tenía la versión fija). Se elimina; lo sustituyen
  `unattended-upgrades` y `update.sh`.
- `status.sh` mostraba campos equivocados de vnStat para el tráfico del mes.
- `uninstall.sh` forzaba el reenvío a 0 aunque otra cosa lo necesitara; ahora recarga la
  configuración del sistema.
- Las alertas avisan del corte de internet cuando vuelve la conexión (antes se perdían).
