#!/usr/bin/env bash
# Compara las versiones fijadas en versiones.conf con la última estable de cada proyecto.
#
# Uso: bash scripts/comprobar_versiones.sh
#
# No necesita root ni cambia nada. Devuelve 1 si hay alguna versión nueva, para que
# la tarea semanal de GitHub Actions avise.

source "$(dirname "${BASH_SOURCE[0]}")/lib/comun.sh"
cargar_versiones

NUEVAS=0

comparar() {
    local nombre="$1" repo="$2" fijada="$3" etiquetas ultima
    etiquetas="$(git ls-remote --tags --refs "https://github.com/$repo")" || morir "No se pudo consultar $repo"
    # Solo versiones estables (vX.Y o vX.Y.Z); las beta llevan sufijo.
    ultima="$(awk -F/ '{print $NF}' <<<"$etiquetas" | grep -E '^v[0-9]+(\.[0-9]+)+$' | sort -V | tail -1)" || true
    [[ -n "$ultima" ]] || morir "No se encontró ninguna versión estable de $repo"
    if [[ "$(printf '%s\n' "$fijada" "$ultima" | sort -V | tail -1)" != "$fijada" ]]; then
        aviso "$nombre: fijada $fijada, disponible $ultima (https://github.com/$repo/releases)"
        NUEVAS=1
    else
        ok "$nombre $fijada está al día"
    fi
}

titulo "Versiones fijadas"
comparar "AdGuard Home" AdguardTeam/AdGuardHome "$ADGUARD_VERSION"
comparar "Pi-hole" pi-hole/pi-hole "$PIHOLE_VERSION"
comparar "PicoClaw" sipeed/picoclaw "$PICOCLAW_VERSION"
exit "$NUEVAS"
