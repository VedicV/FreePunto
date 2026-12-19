#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="FreePunto"
BUNDLE_ID="dev.freepunto.FreePunto"
TARGET_DIR="/Applications"
TARGET_APP="$TARGET_DIR/${APP_NAME}.app"
SOURCE_APP=""
RESET_PERMISSIONS="${RESET_TCC:-0}"

for argument in "$@"; do
    case "$argument" in
        --reset-tcc) RESET_PERMISSIONS=1 ;;
        -*)
            echo "Невідомий параметр: $argument" >&2
            exit 1
            ;;
        *)
            if [ -n "$SOURCE_APP" ]; then
                echo "Вкажіть лише один шлях до ${APP_NAME}.app." >&2
                exit 1
            fi
            SOURCE_APP="$argument"
            ;;
    esac
done

if [ -z "$SOURCE_APP" ]; then
    if [ -d "$SCRIPT_DIR/${APP_NAME}.app" ]; then
        SOURCE_APP="$SCRIPT_DIR/${APP_NAME}.app"
    elif [ -d "$ROOT_DIR/dist/${APP_NAME}.app" ]; then
        SOURCE_APP="$ROOT_DIR/dist/${APP_NAME}.app"
    elif [ -f "$ROOT_DIR/scripts/build_app.sh" ]; then
        "$ROOT_DIR/scripts/build_app.sh"
        SOURCE_APP="$ROOT_DIR/dist/${APP_NAME}.app"
    fi
fi

if [ ! -d "$SOURCE_APP" ]; then
    echo "Не знайдено ${APP_NAME}.app: $SOURCE_APP" >&2
    exit 1
fi

SOURCE_APP="$(cd "$SOURCE_APP" && pwd -P)"
if [ "$SOURCE_APP" = "$(cd "$TARGET_DIR" && pwd -P)/${APP_NAME}.app" ]; then
    echo "Джерело та призначення збігаються: $SOURCE_APP" >&2
    exit 1
fi

verify_app() {
    local app="$1"
    local info="$app/Contents/Info.plist"
    local identifier executable
    identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info")" || return 1
    executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$info")" || return 1
    if [ "$identifier" != "$BUNDLE_ID" ] || [ "$executable" != "$APP_NAME" ] ||
       [ ! -x "$app/Contents/MacOS/$APP_NAME" ]; then
        echo "Некоректний бандл ${APP_NAME}: $app" >&2
        return 1
    fi
    codesign --verify --deep --strict "$app"
}

USE_SUDO=0
if [ ! -w "$TARGET_DIR" ] || ([ -e "$TARGET_APP" ] && [ ! -w "$TARGET_APP" ]); then
    USE_SUDO=1
fi

install_command() {
    if [ "$USE_SUDO" = "1" ]; then
        sudo "$@"
    else
        "$@"
    fi
}

echo "Перевіряємо нову збірку $APP_NAME..."
verify_app "$SOURCE_APP"
LOCK_DIR="$TARGET_DIR/.${APP_NAME}.install"
if ! install_command mkdir "$LOCK_DIR"; then
    echo "Не вдалося зарезервувати місце для оновлення: $LOCK_DIR" >&2
    exit 1
fi

STAGED_APP="$LOCK_DIR/new.app"
BACKUP_APP="$LOCK_DIR/previous.app"
startup_complete=0
replacement_started=0

finish_install() {
    local status=$?
    trap - EXIT
    if [ "$startup_complete" = "0" ] && [ "$replacement_started" = "1" ]; then
        if [ ! -e "$STAGED_APP" ] && [ -e "$TARGET_APP" ]; then
            if ! install_command mv -h "$TARGET_APP" "$STAGED_APP"; then
                echo "Не вдалося прибрати нову збірку. Файли оновлення: $LOCK_DIR" >&2
                exit 1
            fi
        fi
        if [ -e "$BACKUP_APP" ] || [ -L "$BACKUP_APP" ]; then
            if [ -e "$TARGET_APP" ] || [ -L "$TARGET_APP" ] ||
               ! install_command mv -h "$BACKUP_APP" "$TARGET_APP"; then
                echo "Автоматичне відновлення не вдалося. Попередня версія: $BACKUP_APP" >&2
                exit 1
            fi
            echo "Попередню версію відновлено." >&2
        fi
    fi
    install_command rm -rf "$LOCK_DIR" || echo "Не вдалося прибрати тимчасові файли: $LOCK_DIR" >&2
    exit "$status"
}
trap finish_install EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

install_command ditto "$SOURCE_APP" "$STAGED_APP"
verify_app "$STAGED_APP"

PUNTO_USER_ID="$(id -u)"
if pgrep -u "$PUNTO_USER_ID" -x "$APP_NAME" >/dev/null; then
    echo "Зупиняємо попередню версію..."
    pkill -TERM -u "$PUNTO_USER_ID" -x "$APP_NAME" || true
    for _ in {1..25}; do
        if ! pgrep -u "$PUNTO_USER_ID" -x "$APP_NAME" >/dev/null; then
            break
        fi
        sleep 0.2
    done
    if pgrep -u "$PUNTO_USER_ID" -x "$APP_NAME" >/dev/null; then
        echo "Не вдалося зупинити $APP_NAME. Закрийте застосунок і повторіть оновлення." >&2
        exit 1
    fi
fi

replacement_started=1
if [ -e "$TARGET_APP" ] || [ -L "$TARGET_APP" ]; then
    install_command mv -h "$TARGET_APP" "$BACKUP_APP"
fi
install_command mv -h "$STAGED_APP" "$TARGET_APP"
verify_app "$TARGET_APP"

if [ "$RESET_PERMISSIONS" = "1" ]; then
    for permission in Accessibility ListenEvent PostEvent; do
        if ! tccutil reset "$permission" "$BUNDLE_ID"; then
            echo "Не вдалося скинути $permission." >&2
        fi
    done
fi

open "$TARGET_APP"
startup_complete=1

INSTALLED_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TARGET_APP/Contents/Info.plist" 2>/dev/null || true)"
echo "Встановлено $APP_NAME ${INSTALLED_VER:-} у $TARGET_APP."
if [ -d "$HOME/Applications/${APP_NAME}.app" ]; then
    echo "У $HOME/Applications також є копія $APP_NAME."
fi
if [ -t 0 ]; then
    read -n 1 -s -r -p "Натисніть будь-яку клавішу для закриття..." || true
    echo ""
fi
