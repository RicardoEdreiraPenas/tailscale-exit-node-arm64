#!/usr/bin/env bats
# Fallos encontrados en la revisión de diciembre de 2026, para que no vuelvan.

load helpers

setup() { preparar; }
teardown() { limpiar; }

# Copia del repositorio con las sumas de un AdGuard y un instalador de Pi-hole de mentira,
# para probar la instalación sin --simular.
repo_con_descargas_falsas() {
    COPIA="$RAIZ/repo"
    mkdir -p "$COPIA" "$RAIZ/paquete/AdGuardHome"
    cp -r "$REPO/scripts" "$REPO/config" "$REPO/versiones.conf" "$COPIA/"
    printf '#!/bin/sh\n' >"$RAIZ/paquete/AdGuardHome/AdGuardHome"
    tar -czf "$RAIZ/adguard.tar.gz" -C "$RAIZ/paquete" AdGuardHome
    printf '#!/bin/sh\nexit 0\n' >"$RAIZ/pihole.sh"
    local ag ph
    ag="$(sha256sum "$RAIZ/adguard.tar.gz" | cut -d' ' -f1)"
    ph="$(sha256sum "$RAIZ/pihole.sh" | cut -d' ' -f1)"
    sed -i -e "s/^ADGUARD_SHA256_ARM64=.*/ADGUARD_SHA256_ARM64=\"$ag\"/" \
           -e "s/^PIHOLE_INSTALLER_SHA256=.*/PIHOLE_INSTALLER_SHA256=\"$ph\"/" "$COPIA/versiones.conf"
    # "install -o adguardhome" necesita que el usuario exista: aquí se ignora el dueño.
    mkdir -p "$RAIZ/bin"
    cat >"$RAIZ/bin/install" <<'EOF'
#!/usr/bin/env bash
args=()
while (( $# )); do
    case "$1" in -o|-g) shift 2 ;; *) args+=("$1"); shift ;; esac
done
exec /usr/bin/install "${args[@]}"
EOF
    chmod +x "$RAIZ/bin/install"
    export PATH="$RAIZ/bin:$PATH"
}

adguard_ya_instalado() {
    mkdir -p "$RAIZ/opt/AdGuardHome" "$RAIZ/etc/exitnode"
    printf '#!/bin/sh\n' >"$RAIZ/opt/AdGuardHome/AdGuardHome"
    chmod +x "$RAIZ/opt/AdGuardHome/AdGuardHome"
    touch "$RAIZ/etc/systemd/system/adguardhome.service"
    echo "BLOQUEADOR=\"$1\"" >"$RAIZ/etc/exitnode/exitnode.conf"
}

# Ejecuta un comando con terminal, escribiendo la respuesta indicada.
con_terminal() {
    local respuesta="$1"; shift
    printf '%s\n' "$respuesta" | script -qec "$*" /dev/null
}

@test "si el DNS no responde, la contraseña de AdGuard se muestra y la instalación termina" {
    repo_con_descargas_falsas
    FALSO_DNS=roto FALSA_DESCARGA="$RAIZ/adguard.tar.gz" run bash "$COPIA/scripts/install.sh" --bloqueador=adguard
    [ "$status" -eq 0 ]
    [[ "$output" == *"No resuelve dominios normales"* ]]
    [[ "$output" =~ Contraseña:\ [A-Za-z0-9]{20} ]]
    [ -f "$RAIZ/etc/systemd/system/exitnode-alertas.timer" ]
}

@test "bloqueador.sh probar devuelve error si el DNS no responde" {
    FALSO_DNS=roto run bash "$REPO/scripts/bloqueador.sh" probar
    [ "$status" -eq 1 ]
    [[ "$output" == *"No resuelve dominios normales"* ]]
}

@test "si el bloqueador falla, el resto se instala y el instalador acaba avisando con error" {
    # La descarga simulada no coincide con la suma: el bloqueador se detiene.
    run bash "$REPO/scripts/install.sh" --bloqueador=adguard
    [ "$status" -ne 0 ]
    [ -f "$RAIZ/etc/systemd/system/exitnode-alertas.timer" ]
    [[ "$output" == *"el bloqueador ha fallado"* ]]
}

@test "reinstalar sin opciones conserva el bloqueador" {
    adguard_ya_instalado adguard
    run bash "$REPO/scripts/install.sh" --simular
    [ "$status" -eq 0 ]
    [[ "$output" == *"Ya tienes adguard instalado: lo conservo"* ]]
    [[ "$output" == *"BLOQUEADOR=adguard"* ]]
    [[ "$output" != *"BLOQUEADOR=ninguno"* ]]
}

@test "pedir el otro bloqueador se rechaza antes de cambiar nada" {
    adguard_ya_instalado adguard
    run bash "$REPO/scripts/install.sh" --bloqueador=pihole
    [ "$status" -ne 0 ]
    nunca grep -qE '^(apt-get|ufw) ' "$REGISTRO"
}

@test "una placa que quedó apuntada como ninguno se desinstala bien" {
    adguard_ya_instalado ninguno
    run bash "$REPO/scripts/uninstall.sh"
    [ "$status" -eq 0 ]
    llamado "systemctl disable --now adguardhome.service"
    [ ! -d "$RAIZ/opt/AdGuardHome" ]
}

@test "picoclaw.sh instalar termina sin error" {
    run bash "$REPO/scripts/picoclaw.sh" instalar --simular
    [ "$status" -eq 0 ]
    [[ "$output" != *"unbound variable"* ]]
    run bash "$REPO/scripts/install.sh" --simular --bloqueador=ninguno --con-picoclaw
    [ "$status" -eq 0 ]
    [[ "$output" == *"Siguientes pasos"* ]]
}

@test "desinstalar conserva el SSH solo con clave si no se pide quitarlo" {
    touch "$RAIZ/etc/ssh/sshd_config.d/10-exitnode.conf"
    run bash "$REPO/scripts/uninstall.sh"
    [ "$status" -eq 0 ]
    [ -f "$RAIZ/etc/ssh/sshd_config.d/10-exitnode.conf" ]
    [[ "$output" == *"Conservo el SSH solo con clave"* ]]
}

@test "se rechaza un llavero de Tailscale con una clave de más" {
    SEGUNDA_HUELLA=0000000000000000000000000000000000000000 run bash "$REPO/scripts/install.sh" --bloqueador=ninguno
    [ "$status" -ne 0 ]
    [[ "$output" == *"no tiene la huella esperada"* ]]
    [ ! -f "$RAIZ/usr/share/keyrings/tailscale-archive-keyring.gpg" ]
}

@test "una instalación nueva de Pi-hole acaba con una lista de bloqueo" {
    repo_con_descargas_falsas
    mkdir -p "$RAIZ/opt/pihole"
    cp "$REPO/tests/shims/_registro" "$RAIZ/opt/pihole/gravity.sh"
    FALSA_DESCARGA="$RAIZ/pihole.sh" run bash "$COPIA/scripts/bloqueador.sh" instalar pihole
    [ "$status" -eq 0 ]
    llamado "gravity.sh --addadlist https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
    llamado "pihole -g"
}

@test "repetir la instalación de Pi-hole conserva la contraseña y las listas" {
    repo_con_descargas_falsas
    mkdir -p "$RAIZ/etc/pihole"; touch "$RAIZ/etc/pihole/pihole.toml"
    FALSO_PWHASH=hash FALSAS_LISTAS=3 FALSA_DESCARGA="$RAIZ/pihole.sh" run bash "$COPIA/scripts/bloqueador.sh" instalar pihole
    [ "$status" -eq 0 ]
    nunca grep -q 'setpassword' "$REGISTRO"
    nunca llamado "pihole -g"
}

@test "un Pi-hole configurado pero sin contraseña recibe una" {
    repo_con_descargas_falsas
    mkdir -p "$RAIZ/etc/pihole"; touch "$RAIZ/etc/pihole/pihole.toml"
    FALSAS_LISTAS=1 FALSA_DESCARGA="$RAIZ/pihole.sh" run bash "$COPIA/scripts/bloqueador.sh" instalar pihole
    [ "$status" -eq 0 ]
    llamado "pihole setpassword"
}

@test "la conexión SSH se detecta aunque sudo borre SSH_CONNECTION" {
    # Como con sudo: el proceso padre tiene la variable y el script no.
    SSH_CONNECTION="10.8.0.5 50000 192.168.1.50 22" run bash -c \
        "env -u SSH_CONNECTION bash '$REPO/scripts/install.sh' --bloqueador=ninguno; exit \$?"
    [ "$status" -eq 0 ]
    llamado "ufw allow from 10.8.0.5 to any port 22 proto tcp"
}

@test "el cortafuegos programa la vuelta atrás y solo la cancela si confirmas" {
    export NO_INTERACTIVO=0 SSH_CONNECTION="10.8.0.5 50000 192.168.1.50 22"
    con_terminal n "bash '$REPO/scripts/install.sh' --bloqueador=ninguno"
    llamado "systemd-run --quiet --unit=exitnode-ufw-vuelta-atras --on-active=10min /usr/sbin/ufw --force disable"
    # Un "stop" antes de programarla (por si quedaba una anterior) y ninguno después.
    [ "$(grep -c 'systemctl stop exitnode-ufw-vuelta-atras.timer' "$REGISTRO")" -eq 1 ]
    : >"$REGISTRO"
    con_terminal s "bash '$REPO/scripts/install.sh' --bloqueador=ninguno"
    [ "$(grep -c 'systemctl stop exitnode-ufw-vuelta-atras.timer' "$REGISTRO")" -eq 2 ]
}

@test "endurecer SSH programa la vuelta atrás y avisa si siguen valiendo las contraseñas" {
    export NO_INTERACTIVO=0 SSH_CONNECTION="10.8.0.5 50000 192.168.1.50 22" SUDO_USER=daemon
    casa="$RAIZ$(getent passwd daemon | cut -d: -f6)"
    mkdir -p "$casa/.ssh"; echo "ssh-ed25519 AAAA prueba" >"$casa/.ssh/authorized_keys"
    FALSO_SSH_CONTRASENAS=yes run con_terminal n "bash '$REPO/scripts/endurecer_ssh.sh'"
    llamado "systemd-run --quiet --unit=exitnode-ssh-vuelta-atras --on-active=10min"
    [[ "$output" == *"SSH sigue aceptando contraseñas"* ]]
    [[ "$output" != *"SSH solo acepta claves"* ]]
    # Si ya estaba endurecido, repetirlo no lo pone en riesgo.
    : >"$REGISTRO"
    run con_terminal n "bash '$REPO/scripts/endurecer_ssh.sh'"
    [[ "$output" == *"SSH solo acepta claves"* ]]
    nunca grep -q systemd-run "$REGISTRO"
}

@test "las alertas avisan de un apagón al volver, del reinicio pendiente y mandan el latido" {
    export TELEGRAM_TOKEN="123456789:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" TELEGRAM_CHAT_ID="987654321"  # gitleaks:allow (token falso de prueba)
    export STATE_DIRECTORY="$RAIZ/estado" LATIDO_URL="https://hc-ping.com/secreto"
    mkdir -p "$RAIZ/proc/sys/kernel/random" "$RAIZ/run"
    echo arranque-1 >"$RAIZ/proc/sys/kernel/random/boot_id"
    run bash "$REPO/scripts/alertas.sh" --comprobar
    [ "$status" -eq 0 ]
    nunca grep -q 'vuelto a encender' "$REGISTRO"
    grep -q 'hc-ping.com/secreto' "$REGISTRO.stdin"
    nunca grep -q 'hc-ping.com/secreto' "$REGISTRO"
    # Otro arranque: si el aviso no sale, se reintenta.
    echo arranque-2 >"$RAIZ/proc/sys/kernel/random/boot_id"
    CURL_RC=6 run bash "$REPO/scripts/alertas.sh" --comprobar
    : >"$REGISTRO"
    touch "$RAIZ/run/reboot-required"
    run bash "$REPO/scripts/alertas.sh" --comprobar
    [ "$(grep -c 'vuelto a encender' "$REGISTRO")" -eq 1 ]
    [ "$(grep -c 'se aplican al reiniciar' "$REGISTRO")" -eq 1 ]
    : >"$REGISTRO"
    run bash "$REPO/scripts/alertas.sh" --comprobar
    nunca grep -qE 'vuelto a encender|al reiniciar' "$REGISTRO"
}

@test "las actualizaciones automáticas incluyen el kernel de Raspberry Pi" {
    run bash "$REPO/scripts/install.sh" --bloqueador=ninguno
    grep -qF 'origin=Raspberry Pi Foundation,codename=${distro_codename}' "$RAIZ/etc/apt/apt.conf.d/52exitnode-tailscale"
}
