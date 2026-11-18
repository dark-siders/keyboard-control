# --- Альтернативная сборка Flatpak в контейнере ---
# Собирает тот же локальный пакет, что и build.sh, но не ставит SDK и
# flatpak-builder на хост: они живут внутри образа.
#
#   1) docker build -f flatpak/Dockerfile -t keyboard-center-flatpak .
#   2) docker run --rm --privileged -v "$PWD:/out" keyboard-center-flatpak
#   3) flatpak install --user -y ./flatpak-repo ru.darksiders.KeyboardCenter
#
# Шаг 2 пишет готовый flatpak-репозиторий в ./flatpak-repo на хосте.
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
RUN flatpak remote-add --if-not-exists flathub \
        https://flathub.org/repo/flathub.flatpakrepo \
    && flatpak install -y flathub \
        org.gnome.Platform//49 \
        org.gnome.Sdk//49 \
        org.freedesktop.Sdk.Extension.rust-stable//25.08

WORKDIR /src
COPY . /src

# /out монтируется с хоста; сборка идёт во временном каталоге контейнера.
VOLUME ["/out"]
CMD ["sh", "-c", "flatpak-builder --force-clean --state-dir=/tmp/kbc-flatpak-state --repo=/out/flatpak-repo /tmp/kbc-flatpak-build /src/flatpak/ru.darksiders.KeyboardCenter.yml"]
