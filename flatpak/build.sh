#!/usr/bin/env bash
# --- Локальная сборка Flatpak-пакета Keyboard-Center ---
# Ничего не ставится в системный профиль: инструменты берутся из временного
# devShell `nix develop .#flatpak` (nixpkgs зафиксирован в flake.lock), а
# Flatpak-рантаймы ставятся в пользовательскую установку (`--user`).
#
#   ./flatpak/build.sh                       # собрать и установить
#   UPDATE_SOURCES=1 ./flatpak/build.sh      # перегенерировать cargo-источники
#   INSTALL=0 ./flatpak/build.sh             # только собрать репозиторий в кэше
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ID="ru.darksiders.KeyboardCenter"
PLATFORM="org.gnome.Platform//49"
SDK="org.gnome.Sdk//49"
RUST_EXT="org.freedesktop.Sdk.Extension.rust-stable//25.08"

CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/keyboard-center-flatpak"
BUILD_DIR="$CACHE/build"
REPO="$CACHE/repo"

mkdir -p "$CACHE"

# --- Рантаймы ---------------------------------------------------------------
# org.gnome.Sdk//49 зависит от freedesktop 25.08, поэтому Rust extension
# берётся ветки 25.08 (не 49).
# Platform нужно ставить явно: Sdk//49 сам по себе его не тянет.
# У пользовательской установки Flatpak может не быть НИ ОДНОГО remote (даже
# если системный flathub есть) — тогда `flatpak install --user flathub …`
# падает с «не найдено удаленных ссылок». Добавляем его явно.
if ! flatpak remote-info --user flathub >/dev/null 2>&1; then
    echo "Добавляю flathub в пользовательскую установку Flatpak…"
    flatpak remote-add --user --if-not-exists flathub \
        https://flathub.org/repo/flathub.flatpakrepo
fi
for runtime in "$PLATFORM" "$SDK" "$RUST_EXT"; do
    if ! flatpak info "$runtime" >/dev/null 2>&1; then
        echo "Устанавливаю $runtime в пользовательскую установку Flatpak…"
        flatpak install --user --noninteractive flathub "$runtime"
    fi
done

# --- Исходники crates -------------------------------------------------------
# generated-sources.json уже лежит в репозитории. Перегенерация нужна только
# после изменения Cargo.lock; скрипт берётся из апстрима во временный каталог.
if [ "${UPDATE_SOURCES:-0}" = "1" ]; then
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    echo "Обновляю flatpak/generated-sources.json из Cargo.lock…"
    curl -fsSL \
        https://raw.githubusercontent.com/flatpak/flatpak-builder-tools/master/cargo/flatpak-cargo-generator.py \
        -o "$tmp/flatpak-cargo-generator.py"
    (
        cd "$ROOT"
        python3 "$tmp/flatpak-cargo-generator.py" Cargo.lock \
            -o flatpak/generated-sources.json
    )
fi

# --- Сборка -----------------------------------------------------------------
echo "Сборка $ID → $BUILD_DIR"
nix develop "$ROOT#flatpak" --command \
    flatpak-builder --force-clean --repo="$REPO" "$BUILD_DIR" "$ROOT/flatpak/$ID.yml"

if [ "${INSTALL:-1}" = "1" ]; then
    echo "Установка $ID в пользовательскую установку Flatpak…"
    flatpak install --user --noninteractive --reinstall "$REPO" "$ID"
fi

echo
echo "Готово."
echo "  Запуск GUI:   flatpak run $ID"
echo "  CLI:          flatpak run --command=kbc $ID list"
echo "  Демон:        flatpak run --command=kbc $ID daemon --preset default"
echo "  Ограничения:  см. docs/install.md, раздел «Вариант 6 — Flatpak»."
