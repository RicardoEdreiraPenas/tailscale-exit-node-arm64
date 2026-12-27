#!/usr/bin/env bash
# Alertas por Telegram cuando algo falla en el exit node.
#
# Uso:
#   sudo bash scripts/alertas.sh --configurar   guarda el token y el chat, envía una prueba y activa el temporizador
#   sudo bash scripts/alertas.sh --desactivar
#   alertas.sh --comprobar                      lo ejecuta systemd cada 5 minutos (no hace falta lanzarlo a mano)
#
# El token se guarda en /etc/exitnode/alertas.env (solo legible por root). systemd lo
# lee al arrancar la comprobación, que corre con un usuario temporal sin privilegios.
#
# Una placa apagada no puede avisar de que está apagada. Para eso está el "latido" (opcional):
# en cada comprobación se llama a una dirección de un servicio externo, como healthchecks.io,
# que es quien te avisa si deja de recibirla. Sin latido, el aviso llega al volver a encenderse.

source "$(dirname "${BASH_SOURCE[0]}")/lib/comun.sh"

MODO="${1:---comprobar}"
ENV_FILE="$DIR_CONF/alertas.env"
ESTADO="${STATE_DIRECTORY:-/var/lib/exitnode-alertas}/activas"

# Envía un mensaje sin poner el token en la línea de comandos (no aparece en 'ps').
enviar_telegram() {
    local texto="$1"
    [[ -n "${TELEGRAM_TOKEN:-}" && -n "${TELEGRAM_CHAT_ID:-}" ]] || { error "Faltan TELEGRAM_TOKEN o TELEGRAM_CHAT_ID"; return 1; }
    printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TELEGRAM_TOKEN" \
        | curl --fail --silent --show-error --max-time 15 --proto '=https' --config - \
               --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
               --data-urlencode "text=${texto}" >/dev/null
}

# Señal de vida para el servicio externo. La dirección es secreta: tampoco va en la línea de comandos.
enviar_latido() {
    [[ -n "${LATIDO_URL:-}" ]] || return 0
    printf 'url = "%s"\n' "$LATIDO_URL" \
        | curl --fail --silent --show-error --max-time 15 --proto '=https' --config - >/dev/null
}

# Avisa si la placa ha arrancado desde la última comprobación (corte de luz, cuelgue o reinicio).
comprobar_arranque() {
    local actual anterior ultima
    actual="$(cat "$(r /proc/sys/kernel/random/boot_id)" 2>/dev/null)"
    [[ -n "$actual" ]] || return 0
    anterior="$(cat "$ESTADO.arranque" 2>/dev/null)"
    if [[ -n "$anterior" && "$anterior" != "$actual" ]]; then
        ultima="$(cat "$ESTADO.ultima" 2>/dev/null)"
        # Si el aviso no sale, no se apunta el arranque: se reintenta en la próxima comprobación.
        enviar_telegram "🔌 $(hostname): la placa se ha vuelto a encender. Última comprobación antes de apagarse: ${ultima:-desconocida}." || return 0
    fi
    printf '%s\n' "$actual" >"$ESTADO.arranque"
    date '+%d/%m %H:%M' >"$ESTADO.ultima"
}

# Avisa una sola vez por problema y otra vez cuando se resuelve.
alerta() {
    local clave="$1" texto="$2"
    grep -qxF "$clave" "$ESTADO" 2>/dev/null && return 0
    enviar_telegram "🔴 $(hostname): $texto" && echo "$clave" >>"$ESTADO"
}
resuelto() {
    local clave="$1" texto="$2"
    grep -qxF "$clave" "$ESTADO" 2>/dev/null || return 0
    if enviar_telegram "✅ $(hostname): $texto"; then
        grep -vxF "$clave" "$ESTADO" >"$ESTADO.tmp" || true
        mv -f "$ESTADO.tmp" "$ESTADO"
    fi
}
comprobar_servicio() {
    local svc="$1" nombre="$2"
    if servicio_activo "$svc"; then
        resuelto "svc_$svc" "$nombre vuelve a funcionar."
    else
        alerta "svc_$svc" "$nombre está parado. Revisa: sudo systemctl status $svc"
    fi
}

comprobar() {
    # Un aviso que no se puede enviar no debe cortar el resto de comprobaciones.
    set +o errexit
    mkdir -p "$(dirname "$ESTADO")"
    touch "$ESTADO"
    leer_config

    # Internet primero: si no hay conexión, se apunta el corte para avisar al volver.
    if curl --silent --head --max-time 10 --proto '=https' https://api.telegram.org >/dev/null; then
        resuelto internet "Vuelve a haber internet. Hubo un corte desde $(cat "$ESTADO.internet" 2>/dev/null || echo 'hace un rato')."
        # La hora del corte se conserva hasta que el aviso haya salido.
        grep -qxF internet "$ESTADO" || rm -f "$ESTADO.internet"
    elif ! grep -qxF internet "$ESTADO"; then
        # Sin internet el aviso no puede salir: se apunta el corte y se avisa al volver.
        echo internet >>"$ESTADO"
        date '+%d/%m %H:%M' >"$ESTADO.internet"
    fi

    comprobar_arranque
    comprobar_servicio tailscaled "Tailscale"
    case "$BLOQUEADOR" in
        adguard) comprobar_servicio adguardhome "AdGuard Home" ;;
        pihole)  comprobar_servicio pihole-FTL "Pi-hole" ;;
    esac
    if [[ "${PICOCLAW:-no}" == "si" ]]; then
        comprobar_servicio picoclaw "PicoClaw"
    fi

    local disco
    disco="$(df --output=pcent / | tail -1 | tr -dc '0-9')"
    if (( disco > 90 )); then
        alerta disco "Disco al ${disco}%. Libera espacio para evitar fallos."
    else
        resuelto disco "Uso de disco normal (${disco}%)."
    fi

    local t
    if [[ -r /sys/class/thermal/thermal_zone0/temp ]]; then
        t=$(( $(cat /sys/class/thermal/thermal_zone0/temp) / 1000 ))
        if (( t > 80 )); then
            alerta temperatura "Temperatura de la CPU en ${t} °C. Revisa la ventilación."
        elif (( t < 75 )); then
            resuelto temperatura "Temperatura normal (${t} °C)."
        fi
    fi

    if [[ -f "$(r /run/reboot-required)" ]]; then
        alerta reinicio "Hay actualizaciones (normalmente del kernel) que se aplican al reiniciar: sudo reboot"
    else
        resuelto reinicio "Reinicio hecho: las actualizaciones pendientes ya están aplicadas."
    fi

    enviar_latido
    return 0
}

configurar() {
    requiere_root
    local token chat latido
    echo "  1. En Telegram, habla con @BotFather, escribe /newbot y copia el token."
    echo "  2. Habla con @userinfobot y copia tu ID numérico."
    read -r -s -p "  Token del bot: " token; echo
    read -r -p "  Tu ID numérico de Telegram: " chat
    echo "  3. Opcional: para enterarte si la placa se apaga, crea un 'check' en https://healthchecks.io"
    echo "     (periodo 5 minutos, margen 10) y pega aquí su dirección. Vacío = sin este aviso."
    read -r -p "  Dirección del latido: " latido
    [[ "$token" =~ ^[0-9]{6,12}:[A-Za-z0-9_-]{30,}$ ]] || morir "El token no tiene el formato esperado."
    [[ "$chat" =~ ^-?[0-9]{5,15}$ ]] || morir "El ID debe ser numérico."
    [[ -z "$latido" || "$latido" =~ ^https://[A-Za-z0-9._/-]+$ ]] || morir "La dirección del latido debe empezar por https:// y no llevar parámetros."
    install -d -m 0755 "$DIR_CONF"
    ( umask 077; printf 'TELEGRAM_TOKEN=%s\nTELEGRAM_CHAT_ID=%s\nLATIDO_URL=%s\n' "$token" "$chat" "$latido" >"$ENV_FILE" )
    chmod 0600 "$ENV_FILE"
    TELEGRAM_TOKEN="$token" TELEGRAM_CHAT_ID="$chat" enviar_telegram "Alertas del exit node configuradas en $(hostname)." \
        || morir "No se pudo enviar el mensaje de prueba. Revisa el token y que hayas escrito antes al bot."
    LATIDO_URL="$latido" enviar_latido || aviso "El latido no ha respondido. Revisa la dirección en healthchecks.io."
    systemctl enable --now exitnode-alertas.timer
    ok "Alertas activas. Te ha llegado un mensaje de prueba."
}

desactivar() {
    requiere_root
    systemctl disable --now exitnode-alertas.timer 2>/dev/null || true
    rm -f "$ENV_FILE"
    ok "Alertas desactivadas y token borrado."
}

case "$MODO" in
    --comprobar)  comprobar ;;
    --configurar) configurar ;;
    --desactivar) desactivar ;;
    *) sed -n '2,10p' "$0"; exit 1 ;;
esac
