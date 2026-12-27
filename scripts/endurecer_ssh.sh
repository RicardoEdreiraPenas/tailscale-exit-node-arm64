#!/usr/bin/env bash
# Desactiva el acceso SSH por contraseña y deja solo el acceso con clave.
#
# Uso: sudo bash scripts/endurecer_ssh.sh
#
# Antes de tocar nada mira que tu usuario tenga una clave autorizada; si no la tiene, explica
# cómo añadirla. Eso no garantiza que la clave funcione, así que después te pide que entres
# desde otra terminal y, si no lo confirmas, deshace el cambio solo a los 10 minutos.

source "$(dirname "${BASH_SOURCE[0]}")/lib/comun.sh"
for arg in "$@"; do [[ "$arg" == "--simular" ]] && SIMULAR=1; done
requiere_root

USUARIO="${SUDO_USER:-}"
[[ -n "$USUARIO" && "$USUARIO" != "root" ]] || morir "Ejecútalo con sudo desde tu usuario normal, no como root."
CLAVES="$(getent passwd "$USUARIO" | cut -d: -f6)/.ssh/authorized_keys"

if ! grep -qE '^(ssh-(ed25519|rsa)|ecdsa-sha2|sk-)' "$(r "$CLAVES")" 2>/dev/null; then
    cat <<EOF
  Tu usuario ($USUARIO) todavía no tiene ninguna clave SSH autorizada.
  Desde tu ordenador (Mac, Linux o Windows con PowerShell):

    ssh-keygen -t ed25519                         # si aún no tienes una clave
    ssh-copy-id $USUARIO@$(hostname).local         # copia la clave a la placa

  Comprueba que entras sin contraseña y vuelve a ejecutar este script.
EOF
    exit 1
fi

FICHERO="$(r /etc/ssh/sshd_config.d/10-exitnode.conf)"
YA_ESTABA=0
[[ -f "$FICHERO" ]] && YA_ESTABA=1

escribir_fichero /etc/ssh/sshd_config.d/10-exitnode.conf 0644 <<'EOF'
# Creado por scripts/endurecer_ssh.sh
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
PubkeyAuthentication yes
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
EOF

if [[ "$SIMULAR" != "1" ]]; then
    if ! sshd -t; then
        rm -f "$FICHERO"
        morir "La configuración de SSH no es válida; la he retirado y no he cambiado nada."
    fi
fi

VUELTA_ATRAS=0
if [[ "$YA_ESTABA" == "0" ]] && programar_vuelta_atras exitnode-ssh-vuelta-atras \
        /bin/sh -c "rm -f '$FICHERO'; systemctl reload ssh"; then
    VUELTA_ATRAS=1
fi
ejecutar systemctl reload ssh

if [[ "$SIMULAR" != "1" ]] && ! grep -qx 'passwordauthentication no' <<<"$(sshd -T 2>/dev/null)"; then
    aviso "SSH sigue aceptando contraseñas: otro fichero las vuelve a activar. Revisa /etc/ssh/sshd_config y /etc/ssh/sshd_config.d/."
else
    ok "SSH solo acepta claves."
fi

if [[ "$VUELTA_ATRAS" == "1" ]]; then
    printf '\n  %s\n  %s\n\n' \
        "Sin cerrar esta sesión, abre OTRA terminal y entra por SSH con tu clave." \
        "Si no pudieras entrar, no hagas nada: el cambio se deshará solo en 10 minutos."
    if confirmar "¿Has podido entrar desde otra terminal?" n; then
        cancelar_vuelta_atras exitnode-ssh-vuelta-atras
        ok "SSH solo con clave confirmado"
    else
        aviso "El cambio se deshará en 10 minutos. Revisa tu clave y vuelve a ejecutar este script."
    fi
else
    info "No cierres esta sesión hasta comprobar que entras desde otra terminal."
fi
