# --- Альтернативная сборка Flatpak в контейнере ---
# Собирает тот же локальный пакет, что и build.sh, НО НЕ УСТАНАВЛИВАЕТ его на хост.
# Результат — отдельный файл /out/ru.darksiders.KeyboardCenter.flatpak,
# который можно установить вручную или приложить к странице релизов проекта.
#
#   1) docker build -f flatpak/Dockerfile -t keyboard-center-flatpak .
#   2) docker run --rm --privileged -v "$PWD:/out" keyboard-center-flatpak
#   3) flatpak install --user -y ./ru.darksiders.KeyboardCenter.flatpak
#
# --privileged нужен flatpak-builder'у для bubblewrap внутри контейнера.
FROM fedora:42

RUN dnf -y install \
        flatpak \
        flatpak-builder \
        desktop-file-utils \
        bubblewrap \
        git \
        curl \
    && dnf clean all

# GNOME 49 построен на freedesktop 25.08 — Rust extension берём той же ветки.
# Рантаймы нужны именно при сборке внутри образа (flatpak-builder их вызывает);
# на хосте они не ставятся и не требуются — bundle подтянет их при установке.
RUN flatpak remote-add --if-not-exists flathub \
        https://flathub.org/repo/flathub.flatpakrepo \
    && flatpak install -y flathub \
        org.gnome.Platform//49 \
        org.gnome.Sdk//49 \
        org.freedesktop.Sdk.Extension.rust-stable//25.08

WORKDIR /src
COPY . /src

# /out монтируется с хоста. Сборка идёт во временном каталоге контейнера,
# наружу отдаём только готовый bundle (никаких ./flatpak-repo и ./target).
VOLUME ["/out"]
CMD ["sh", "-c", "flatpak-builder --force-clean --state-dir=/tmp/kbc-flatpak-state --repo=/tmp/kbc-flatpak-repo /tmp/kbc-flatpak-build /src/flatpak/ru.darksiders.KeyboardCenter.yml && flatpak build-bundle /tmp/kbc-flatpak-repo /out/ru.darksiders.KeyboardCenter.flatpak ru.darksiders.KeyboardCenter master && chown $(stat -c %u:%g /out) /out/ru.darksiders.KeyboardCenter.flatpak"]
