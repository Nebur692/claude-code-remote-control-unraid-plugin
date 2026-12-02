#!/bin/bash
# ---------------------------------------------------------------------------
# Claude Code backup for the "Claude Code Remote Control" Unraid plugin.
# Meant for the User Scripts plugin: paste it into a new script, adjust the
# settings below and pick a schedule. Each run writes one dated folder with
# two archives (the appdata folder and the plugin's settings on the flash)
# and keeps only the newest ones.
#
# Copia de seguridad de Claude Code para el plugin de Unraid «Claude Code
# Remote Control». Pensado para el plugin User Scripts: pégalo en un guion
# nuevo, ajusta los valores de abajo y elige una programación. Cada ejecución
# escribe una carpeta con fecha y dos archivos (la carpeta de appdata y los
# ajustes del plugin en la flash) y conserva solo las más recientes.
# ---------------------------------------------------------------------------

# --- Settings / Ajustes ----------------------------------------------------

# Where the backups go. Use a share or pool, not the flash and not the appdata
# folder itself.
# Dónde se guardan. Usa un share o un pool, ni la flash ni la propia appdata.
DEST="${DEST:-/mnt/user/backups/claude-code}"

# config: login, settings, CLAUDE.md, memory, skills, accounts and the
#         plugin's settings. A few MB. Leaves out session transcripts, file
#         history, uploads and caches.
# full:   the whole appdata folder (session transcripts included). Can be GBs.
# config: inicio de sesión, ajustes, CLAUDE.md, memoria, skills, cuentas y
#         ajustes del plugin. Pocos MB. Deja fuera las transcripciones de las
#         sesiones, el historial de archivos, las subidas y las cachés.
# full:   toda la carpeta de appdata (transcripciones incluidas). Pueden ser GB.
MODE="${MODE:-config}"

# How many backups to keep. / Cuántas copias conservar.
KEEP="${KEEP:-7}"

# yes: include the login tokens (.credentials.json), so a restore needs no
#      new sign-in. Anyone who can read the backup can use your account.
# no:  leave them out; sign in again after a restore.
# yes: incluye los tokens de inicio de sesión (.credentials.json), así que al
#      restaurar no hay que volver a entrar. Quien pueda leer la copia puede
#      usar tu cuenta.
# no:  los deja fuera; tras restaurar hay que volver a iniciar sesión.
INCLUDE_LOGIN="${INCLUDE_LOGIN:-yes}"

# --- No changes needed below / No hace falta tocar nada más abajo ---------

PLUGIN_DIR="${PLUGIN_DIR:-/boot/config/plugins/claude-code}"
PLUGIN_CFG="$PLUGIN_DIR/claude-code.cfg"
PLUGIN_PLG="${PLUGIN_PLG:-/boot/config/plugins/claude-code.plg}"

say()  { echo "$1"; echo "  $2"; }
fail() { say "ERROR: $1" "ERROR: $2"; exit 1; }

# The appdata path set on the plugin's Settings tab, read without running the
# file. / La ruta de appdata de la pestaña Ajustes, leída sin ejecutar el archivo.
APPDATA=""
[ -f "$PLUGIN_CFG" ] && APPDATA=$(sed -n 's/^APPDATA_PATH="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$PLUGIN_CFG" | tail -n 1)
APPDATA="${APPDATA:-/mnt/user/appdata/claude-code}"
APPDATA="${APPDATA%/}"
DEST="${DEST%/}"

case "$MODE" in config|full) ;; *) fail "MODE must be config or full." "MODE tiene que ser config o full." ;; esac
case "$INCLUDE_LOGIN" in yes|no) ;; *) fail "INCLUDE_LOGIN must be yes or no." "INCLUDE_LOGIN tiene que ser yes o no." ;; esac
case "$KEEP" in ''|*[!0-9]*|0) fail "KEEP must be a number from 1 up." "KEEP tiene que ser un número desde 1." ;; esac
[ -n "$DEST" ] || fail "DEST is empty." "DEST está vacío."

# A path under /mnt is only real once its disk or pool is mounted; before that
# it lives in RAM and gets hidden by the mount.
# Una ruta bajo /mnt solo es real con su disco o pool montado; antes vive en la
# RAM y el montaje la tapa.
mounted() {
    case "$1" in
        /mnt/*) local root; root=$(echo "$1" | cut -d/ -f1-3); mountpoint -q "$root" ;;
        *) return 0 ;;
    esac
}

mounted "$APPDATA" || fail "$APPDATA is not mounted (is the array started?)." "$APPDATA no está montada (¿está el array iniciado?)."
[ -e "$APPDATA/.claude" ] || [ -e "$APPDATA/.claude.json" ] || fail "No Claude Code data in $APPDATA." "No hay datos de Claude Code en $APPDATA."
mounted "$DEST" || fail "$DEST is not mounted." "$DEST no está montado."
case "$DEST/" in
    "$APPDATA"/*) fail "DEST cannot be inside the appdata folder." "DEST no puede estar dentro de la carpeta de appdata." ;;
    /boot/*)      fail "DEST cannot be on the flash." "DEST no puede estar en la flash." ;;
esac

umask 077
mkdir -p "$DEST" || fail "Cannot create $DEST." "No se puede crear $DEST."

STAMP=$(date +%Y%m%d-%H%M%S)
NAME="claude-code-backup-$STAMP"
WORK="$DEST/.$NAME.partial"
rm -rf "$WORK"
mkdir "$WORK" || fail "Cannot write to $DEST." "No se puede escribir en $DEST."
trap 'rm -rf "$WORK"' EXIT

# Always left out: the cached program (it is downloaded again), temporary
# copies and lock files.
# Siempre fuera: el programa en caché (se vuelve a descargar), copias
# temporales y bloqueos.
EXCLUDES=(--exclude='./bin' --exclude='*.tmp.*' --exclude='*.lock')
if [ "$MODE" = config ]; then
    # Session transcripts and their folders, and what Claude Code rebuilds by
    # itself. Main account under .claude, other accounts under profiles/<name>.
    # Transcripciones de sesiones y sus carpetas, y lo que Claude Code rehace
    # solo. Cuenta principal en .claude, las demás en profiles/<nombre>.
    for base in './.claude' './profiles/*'; do
        EXCLUDES+=(--exclude="$base/projects/*/*.jsonl"
                   --exclude="$base/projects/*/????????-????-????-????-????????????")
        for d in file-history uploads shell-snapshots cache downloads session-env sessions \
                 telemetry debug todos statsig paste-cache image-cache child-logs; do
            EXCLUDES+=(--exclude="$base/$d")
        done
    done
fi
[ "$INCLUDE_LOGIN" = no ] && EXCLUDES+=(--exclude='*/.credentials.json')

# tar returns 1 when a file changed while it was read (a running session);
# the backup is still usable. 2 or more is a real failure.
# tar devuelve 1 si un archivo cambió mientras se leía (una sesión en marcha);
# la copia sirve igual. 2 o más es un fallo de verdad.
warn=""
tar -czf "$WORK/appdata.tar.gz" "${EXCLUDES[@]}" -C "$APPDATA" . 2>"$WORK/tar-errors.txt"
rc=$?
if [ "$rc" -ge 2 ]; then
    cat "$WORK/tar-errors.txt" >&2
    fail "Could not archive $APPDATA (tar exit $rc)." "No se pudo archivar $APPDATA (tar salió con $rc)."
fi
[ "$rc" -eq 1 ] && warn="yes"

if [ -d "$PLUGIN_DIR" ]; then
    tar -czf "$WORK/flash.tar.gz" -C "$PLUGIN_DIR" . 2>>"$WORK/tar-errors.txt" \
        || fail "Could not archive $PLUGIN_DIR." "No se pudo archivar $PLUGIN_DIR."
fi

for f in "$WORK"/*.tar.gz; do
    gzip -t "$f" || fail "$f is damaged." "$f está dañado."
done
[ -s "$WORK/tar-errors.txt" ] || rm -f "$WORK/tar-errors.txt"

plugin_version=$(grep -o '<PLUGIN [^>]*' "$PLUGIN_PLG" 2>/dev/null | grep -o ' version="[^"]*"' | cut -d'"' -f2)
{
    echo "date=$(date -Iseconds)"
    echo "mode=$MODE"
    echo "login_included=$INCLUDE_LOGIN"
    echo "appdata=$APPDATA"
    echo "plugin_dir=$PLUGIN_DIR"
    echo "plugin_version=${plugin_version:-unknown}"
} > "$WORK/INFO.txt"

mv "$WORK" "$DEST/$NAME" || fail "Cannot finish $DEST/$NAME." "No se puede terminar $DEST/$NAME."
trap - EXIT

size=$(du -sh "$DEST/$NAME" | cut -f1)
say "Backup written: $DEST/$NAME ($size, $MODE)." "Copia guardada: $DEST/$NAME ($size, $MODE)."
[ -n "$warn" ] && say "Note: some files changed while being copied (a session was running); the backup is still usable." \
                      "Nota: algunos archivos cambiaron durante la copia (había una sesión en marcha); la copia sirve igual."

# Rotation: only folders this script made (name and INFO.txt), newest first.
# Rotación: solo carpetas hechas por este guion (nombre e INFO.txt), de la más nueva a la más vieja.
n=0
for d in $(ls -1d "$DEST"/claude-code-backup-[0-9]*-[0-9]* 2>/dev/null | sort -r); do
    [ -d "$d" ] && [ -f "$d/INFO.txt" ] || continue
    n=$((n + 1))
    if [ "$n" -gt "$KEEP" ]; then
        rm -rf -- "$d" && say "Removed old backup: $d" "Copia antigua borrada: $d"
    fi
done
exit 0
