#!/usr/bin/env bash
# Скрипт реверс-диагностики USB-канала AULA F75 (258A:010C).
#
# Назначение: записать серию read-only замеров и (по флагу) интерактивных
# write-тестов, чтобы проверить рабочие каналы F75:
#   * T1 — аппаратная запись конфига 06 04 (round-trip селектора data[10])
#   * T2 — direct-кадр 06 08 (host-рендеринг, keepalive)
# Закрытые гипотезы (self-define селектор, boot-индикаторы, enable-seq 0x39/0x3c,
# поиск offset 58 vs 64) удалены: ответы зафиксированы в журнале 10.36/10.85/10.86/10.94.
#
# Параметры:
#   --device f75        устройство (поддерживается только f75)
#   --sg                оборачивать команды через "sg plugdev -c ..."
#   --write-tests       выполнять интерактивные write-тесты T1/T2 (каждый
#                       восстанавливает исходные данные, маркер 5A A5 НЕ трогается)
#   --auto              без интерактивных вопросов (write-тесты пропускаются)
#   -h|--help           эта справка
#
# Результат: ~/kbc-diag-<дата-время>/ + одноимённый .tar.gz.
# Это РЕВЕРС-ИНСТРУМЕНТ: не запускайте без понимания, что происходит.
#
# Форматы пакетов (из collect-data.sh / f99-usb-rev.sh):
#   чтение конфига:   SET 06 84 00 00 01 00 80 00 (+пад до 520) -> GET 06 520
#   чтение цветов:    SET 06 8A 00 00 01 00 00 02 (512 б, ровно 520) -> GET 06 520
#   чтение keymap:    SET 06 83 00 <слой> 01 00 00 02 (+пад до 520) -> GET 06 520
#   запись конфига:   SET 06 04 00 00 01 00 80 00 + 128 б data + пад (384) = 520
#   запись цветов:    SET 06 0A 00 00 01 00 00 02 + 512 б data = 520 (без пада)
#   data[i] читается в строке ответа с поля 9+i (поле 1 = report id 06,
#   поля 2..8 = эхо cmd/addr/len, 9..136 = data[0..127], 137..138 = 5A A5).
#
# ВАЖНО: маркер 5A A5 (data[126..127]) НИКОГДА не трогаем: его затирание
# откатывает клавиатуру к заводскому конфигу (журнал 10.36).
# Запись конфига кикает клавиатуру (пересоздание hidraw) — после неё пауза ~5 с.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT_DIR="$HOME/kbc-diag-$STAMP"

DEVICE="${DEVICE:-f75}"
USE_SG=0
WRITE_TESTS=0
AUTO=0
PID_USB=""
BOOT_HIDRAW=""

# ---------- утилиты вывода ----------
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
ok()   { printf "${GREEN}OK${NC}   %s\n" "$*"; }
warn() { printf "${YELLOW}WARN${NC} %s\n" "$*"; }
fail() { printf "${RED}FAIL${NC} %s\n" "$*"; exit 1; }
hdr()  { printf '\n=== %s ===\n' "$*"; }
die()  { printf "${RED}ОШИБКА:${NC} %s\n" "$*"; exit 1; }

# ask_yn: [Y/n] - вопрос; 0 = да, 1 = нет. В --auto всегда "нет".
ask_yn() {
    local a
    if [ "$AUTO" = "1" ]; then
        return 1
    fi
    printf '\n%s [Y/n]: ' "$*"
    read -r -p "" a </dev/tty
    case "${a,,}" in
        ""|y|yes|да|д) return 0 ;;
        *) return 1 ;;
    esac
}

# ---------- поиск kbc ----------
find_kbc() {
    if command -v kbc >/dev/null 2>&1; then
        KBC_BIN="$(command -v kbc)"
    elif [ -x "$ROOT/target/release/kbc" ]; then
        KBC_BIN="$ROOT/target/release/kbc"
    else
        die "kbc не найден. Соберите: make release (или nix develop . --command cargo build --release)"
    fi
}

run_kbc() { # обёртка вокруг kbc (с sg plugdev при необходимости)
    if [ "$USE_SG" = "1" ]; then
        sg plugdev -c "$KBC_BIN $*"
    else
        "$KBC_BIN" "$@"
    fi
}

# ---------- детект устройства по USB ----------
detect_device() {
    hdr "Шаг 1: поиск AULA F75 по USB"
    local list
    mkdir -p "$OUT_DIR"
    list="$(run_kbc list 2>&1 || true)"
    printf '%s\n' "$list" > "$OUT_DIR/01-kbc-list.txt"

    # F75 и F99 делят USB PID 258A:010C — берём USB-строку и проверяем модель по PSD
    if ! printf '%s\n' "$list" | grep -q '258A:010C.*USB'; then
        warn "  Видно было:"
        printf '%s\n' "$list" | sed 's/^/    /'
        die "USB-подключение F75 (258A:010C) не найдено"
    fi
    PID_USB="258A:010C"

    local out
    out="$(run_kbc info "$PID_USB" 2>&1 || true)"
    printf '%s\n' "$out" > "$OUT_DIR/02-info.txt"
    if printf '%s\n' "$out" | grep -q 'Модель:\s\+AULA F75'; then
        ok "модель F75 подтверждена по PSD"
    elif printf '%s\n' "$out" | grep -q 'Модель:\s\+AULA F99'; then
        die "обнаружена F99 (тот же PID) — для неё используйте scripts/f99-usb-rev.sh"
    else
        die "продолжить нельзя: kbc info не подтверждает модель F75 (см. 02-info.txt). Write-тесты небезопасны на неизвестном устройстве"
    fi

    # boot-интерфейс (клавиатурный HID) — для индикаторов
    run_kbc probe "$PID_USB" > "$OUT_DIR/03-probe.txt" 2>&1 || true
    BOOT_HIDRAW="$(sed -n 's/.*\(\/dev\/hidraw[0-9]*\)  usage_page=0x0001 usage=0x0006.*/\1/p' "$OUT_DIR/03-probe.txt" | head -1)"
    if [ -n "$BOOT_HIDRAW" ]; then
        ok "boot-интерфейс (HID keyboard): $BOOT_HIDRAW"
    else
        warn "boot-интерфейс (usage 0x0006) в probe не найден — индикаторы тестировать нечем"
    fi
}

# ---------- пакетные хелперы ----------
packet_read() { # $1=cmd hex, $2=длина LE (Пример: 0x84 0x0080)
    local cmd="$1" len="$2"
    local lo hi
    lo=$(( len & 0xFF )); hi=$(( (len >> 8) & 0xFF ))
    printf '06 %02X 00 00 01 00 %02X %02X ' "$((cmd))" "$lo" "$hi"
    yes 00 | head -512 | tr '\n' ' '
}

packet_read_keymap() { # $1=слой (0=Default, 1=FN1)
    local layer="$1"
    printf '06 83 00 %02X 01 00 00 02 ' "$(( layer ))"
    yes 00 | head -512 | tr '\n' ' '
}

# полный пакет записи конфига: cmd 0x04, 128 б data (поля $9..NF), пад 384
packet_write_config() { # $1=строка ответа конфига (data[0..127] в полях 9..NF)
    printf '06 04 00 00 01 00 80 00 %s' \
        "$(printf '%s' "$1" | awk '{ s=$9; for (i=10; i<=NF; i++) s=s " " $i; print s }')"
    yes 00 | head -384 | tr '\n' ' '
}

# полный пакет записи color table: cmd 0x0A, 512 б данных = 520 (без пада)
packet_write_colors() { # $1=строка ответа color table (data в полях 9..520)
    printf '06 0A 00 00 01 00 00 02 %s' \
        "$(printf '%s' "$1" | awk '{ s=$9; for (i=10; i<=NF; i++) s=s " " $i; print s }')"
}

feature_get_line() { # последняя строка вывода feature-get (сам hex-ответ)
    sed -n '/^0[0-9A-Fa-f]/p' | tail -1
}

snapshot_config() { # вернуть строку ответа GET конфига (без CR)
    run_kbc raw "$PID_USB" feature-send "$(packet_read 0x84 0x0080)" >/dev/null 2>&1 || true
    run_kbc raw "$PID_USB" feature-get 06 520 | feature_get_line | tr -d '\r' || true
}

snapshot_colors() { # вернуть строку ответа GET color table
    run_kbc raw "$PID_USB" feature-send "$(packet_read 0x8A 0x0200)" >/dev/null 2>&1 || true
    run_kbc raw "$PID_USB" feature-get 06 520 | feature_get_line | tr -d '\r' || true
}

# ---------- сбор read-only данных ----------
collect_readonly() {
    mkdir -p "$OUT_DIR"

    hdr "Шаг 2: чтение конфиг-региона (06 84, 520 б)"
    printf '# feature-send: чтение конфига (полный 520-байтный пакет)\n' > "$OUT_DIR/04-config-before.txt"
    run_kbc raw "$PID_USB" feature-send "$(packet_read 0x84 0x0080)" >> "$OUT_DIR/04-config-before.txt" || true
    printf '# feature-get 06 520\n' >> "$OUT_DIR/04-config-before.txt"
    run_kbc raw "$PID_USB" feature-get 06 520 >> "$OUT_DIR/04-config-before.txt" || true
    ok "конфиг сохранён → $OUT_DIR/04-config-before.txt"

    hdr "Шаг 3: чтение color table (06 8A, 512 б)"
    printf '# feature-send: чтение color table (проверка канала 06 8A)\n' > "$OUT_DIR/05-color-table.txt"
    run_kbc raw "$PID_USB" feature-send "$(packet_read 0x8A 0x0200)" >> "$OUT_DIR/05-color-table.txt" || true
    printf '# feature-get 06 520\n' >> "$OUT_DIR/05-color-table.txt"
    run_kbc raw "$PID_USB" feature-get 06 520 >> "$OUT_DIR/05-color-table.txt" || true
    ok "color table сохранена → $OUT_DIR/05-color-table.txt (если пусто — канал 0x8A не отвечает)"

    hdr "Шаг 4: чтение keymap Default и FN1 (06 83, read-only)"
    for layer in 0 1; do
        local fname key
        [ "$layer" = "0" ] && fname="06-keymap-default.txt" && key="Default" || fname="07-keymap-fn1.txt" && key="FN1"
        printf '# feature-send: чтение keymap %s (write 0x03 не используется)\n' "$key" > "$OUT_DIR/$fname"
        run_kbc raw "$PID_USB" feature-send "$(packet_read_keymap "$layer")" >> "$OUT_DIR/$fname" || true
        printf '# feature-get 06 520\n' >> "$OUT_DIR/$fname"
        run_kbc raw "$PID_USB" feature-get 06 520 >> "$OUT_DIR/$fname" || true
        ok "keymap $key сохранён → $OUT_DIR/$fname"
    done

    hdr "Шаг 5: системная информация"
    lsusb > "$OUT_DIR/08-lsusb.txt" 2>&1 || true
    for h in /sys/class/hidraw/hidraw*/device/uevent; do
        [ -r "$h" ] && { echo "--- $h ---"; cat "$h"; }
    done > "$OUT_DIR/09-uevent.txt" 2>&1 || true
    ok "lsusb/uevent сохранены"
}

# ---------- write-тесты (только --write-tests) ----------

# T1: аппаратная запись конфига 06 04 (round-trip селектора data[10])
t1_config_roundtrip() {
    hdr "T1: запись конфига 06 04 (round-trip селектора data[10])"
    printf '\nT1: запись конфига 06 04 (round-trip селектора data[10])\n\n' > "$OUT_DIR/T1-config-write.txt"

    local old_data sel_old sel_new new_data
    old_data="$(snapshot_config)"
    [ -n "$old_data" ] || { warn "конфиг не прочитался — тест невозможен"; return 0; }

    sel_old="$(printf '%s' "$old_data" | awk '{print $19}')"   # data[10]
    sel_new="03"

    if ! ask_yn "Сменить селектор эффекта data[10] с 0x$sel_old на 0x$sel_new и восстановить? (тест записи)"; then
        echo "T1 пропущен" >> "$OUT_DIR/T1-config-write.txt"
        return 0
    fi

    new_data="$(printf '%s' "$old_data" | awk -v s="$sel_new" '{ $19=s; print }')"

    echo "— записываю селектор 0x$sel_new (пакет 520 б)…" >> "$OUT_DIR/T1-config-write.txt"
    run_kbc raw "$PID_USB" feature-send "$(packet_write_config "$new_data")" >> "$OUT_DIR/T1-config-write.txt" 2>&1 || true
    echo "— кик: жду пересоздания узлов (5 с)…" >> "$OUT_DIR/T1-config-write.txt"
    sleep 5

    local readback sel_rb
    readback="$(snapshot_config)"
    sel_rb="$(printf '%s' "$readback" | awk '{print $19}')"
    echo "— readback: data[10]=0x$sel_rb (ожидалось 0x$sel_new)" >> "$OUT_DIR/T1-config-write.txt"
    if [ "x$sel_rb" = "x$sel_new" ]; then
        ok "ROUND-TRIP РАБОТАЕТ: data[10] = 0x$sel_rb"
    else
        warn "readback = 0x$sel_rb (ожидалось 0x$sel_new) — возможно, запись не применилась"
    fi
    if ask_yn "Визуально эффект изменился после записи?"; then
        echo "— визуальное изменение подтверждено (latch не требуется)" >> "$OUT_DIR/T1-config-write.txt"
        ok "эффект применился на лету"
    else
        warn "визуально эффект не изменился (нужен latch/кик)"
        echo "— визуального изменения нет (нужен latch?)" >> "$OUT_DIR/T1-config-write.txt"
    fi

    echo "— восстанавливаю оригинальный селектор 0x$sel_old…" >> "$OUT_DIR/T1-config-write.txt"
    run_kbc raw "$PID_USB" feature-send "$(packet_write_config "$old_data")" >> "$OUT_DIR/T1-config-write.txt" 2>&1 || true
    sleep 5
    readback="$(snapshot_config)"
    sel_rb="$(printf '%s' "$readback" | awk '{print $19}')"
    if [ "x$sel_rb" = "x$sel_old" ]; then
        ok "восстановлено: data[10] = 0x$sel_old"
    else
        warn "ВОССТАНОВЛЕНИЕ НЕ СОВПАЛО: data[10] = 0x$sel_rb (ожидалось 0x$sel_old)"
    fi
}

# T2: direct-кадр 06 08 (host-рендеринг). Enable-последовательности 0x39/0x3c
# не существуют (журнал 10.94) — проверяем только простой кадр и keepalive.
packet_direct_frame() { # $1=RGB hex-triplet, $2=count LED -> 06 08 ... + RGB*count + пад
    local rgb="$1" n="$2" i s
    s="06 08 00 00 01 00 7A 01"
    for ((i=0; i<n; i++)); do s="$s $rgb"; done
    local used=$((8 + n*3))
    printf '%s ' "$s"
    yes 00 | head -$((520 - used)) | tr '\n' ' '
}

burst_frames() { # $1=RGB, $2=LED, $3=кадров, $4=пауза (с)
    local rgb="$1" ledcount="$2" frames="$3" pause="$4" i
    for ((i=0; i<frames; i++)); do
        run_kbc raw "$PID_USB" feature-send "$(packet_direct_frame "$rgb" "$ledcount")" >> "$OUT_DIR/T2-direct-frame.txt" 2>&1 || true
        sleep "$pause"
    done
}

t2_direct_frame() {
    hdr "T2: direct-кадр 06 08 (красный, burst 12×300 мс)"
    printf '\nT2: direct-кадр 06 08 (host-рендеринг, без enable-seq)\n\n' > "$OUT_DIR/T2-direct-frame.txt"
    if ! ask_yn "Проверить direct-кадр (серия 06 08, красный)? Смотрите на клавиатуру."; then
        echo "T2 пропущен" >> "$OUT_DIR/T2-direct-frame.txt"
        return 0
    fi
    burst_frames 'FF 00 00' 122 12 0.3
    if ask_yn "Красный был виден во время серии кадров?"; then
        ok "простой direct-кадр работает (как в журнале 10.10/10.71)"
        echo "— красный подтверждён визуально" >> "$OUT_DIR/T2-direct-frame.txt"
    else
        warn "кадры не дали видимого света"
        echo "— красный не подтверждён" >> "$OUT_DIR/T2-direct-frame.txt"
    fi
    # Гасим штатно: чёрный кадр, память не трогаем.
    run_kbc raw "$PID_USB" feature-send "$(packet_direct_frame '00 00 00' 122)" >> "$OUT_DIR/T2-direct-frame.txt" 2>&1 || true
    ok "завершено (последний чёрный кадр)"
}

# ---------- summary ----------
make_summary() {
    hdr "Шаг 6: сводка"
    local f
    {
        echo "Диагностика AULA F75 (USB $PID_USB)"
        echo "Каталог: $OUT_DIR"
        echo "Время:   $(date '+%Y-%m-%d %H:%M:%S')"
        echo
        echo "Собранные файлы:"
        for f in "$OUT_DIR"/0*.txt "$OUT_DIR"/T*.txt; do
            [ -f "$f" ] && echo "  - $(basename "$f")"
        done
        echo
        echo "Ключевые факты:"
        echo "  boot-интерфейс: ${BOOT_HIDRAW:-(не найден)}"
        echo "  write-тесты:   $([ "$WRITE_TESTS" = "1" ] && [ "$AUTO" != "1" ] && echo 'запускались T1/T2' || echo 'НЕ запускались (--write-tests + без --auto)')"
    } > "$OUT_DIR/10-svodka.txt"
    cat "$OUT_DIR/10-svodka.txt"
}

# ---------- main ----------
while [ $# -gt 0 ]; do
    case "$1" in
        --device) DEVICE="${2:-f75}"; shift 2 ;;
        --sg)     USE_SG=1; shift ;;
        --write-tests) WRITE_TESTS=1; shift ;;
        --auto)   AUTO=1; shift ;;
        -h|--help)
            sed -n '1,30p' "$0" | sed 's/^# \?//'
            exit 0
            ;;
        *) die "неизвестный параметр: $1 (см. шапку файла или --help)" ;;
    esac
done

[ "$DEVICE" = "f75" ] || die "поддерживается только --device f75"

if [ "$(id -u)" = "0" ]; then
    die "запускайте скрипт от обычного пользователя (не root)"
fi

[ "$WRITE_TESTS" = "1" ] && [ "$AUTO" = "1" ] \
    && die "--write-tests и --auto несовместимы (write-тесты интерактивные)"

find_kbc

printf 'Keyboard-Center — реверс AULA F75 (USB 258A:010C)\n'
printf 'Каталог результатов: %s\n' "$OUT_DIR"
mkdir -p "$OUT_DIR"

detect_device
collect_readonly

if [ "$WRITE_TESTS" = "1" ]; then
    warn "Включены write-тесты — они ПИШУТ в клавиатуру, но каждый шаг восстанавливает исходные данные"
    warn "Маркер 5A A5 (data[126..127]) не трогается; конфиг/цвета восстанавливаются"
    if ! ask_yn "Продолжить с write-тестами (T1/T2)?"; then
        warn "write-тесты отменены"
    else
        t1_config_roundtrip
        t2_direct_frame
    fi
else
    warn "write-тесты не запущены (нужен флаг --write-tests)"
fi

make_summary

tar -czf "$HOME/kbc-diag-$STAMP.tar.gz" -C "$(dirname "$OUT_DIR")" "$(basename "$OUT_DIR")" 2>/dev/null \
    && ok "архив: $HOME/kbc-diag-$STAMP.tar.gz" \
    || warn "не удалось создать архив (tar недоступен?)"

printf '\nГотово. Каталог: %s\n' "$OUT_DIR"
printf 'Пришлите содержимое каталога (или .tar.gz) владельцу проекта Keyboard-Center.\n'