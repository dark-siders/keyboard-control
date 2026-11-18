# Установка

Keyboard-Center разрабатывается и тестируется на **NixOS** — это основной путь установки. Ниже собраны все варианты: NixOS-модуль, Home Manager, сборка без флейка, разработка и Fedora/другие дистрибутивы.

**Общее требование для всех вариантов** — доступ к `/dev/hidraw`: пользователь должен входить в группу `plugdev`, а udev-правила `99-keyboard-center.rules` должны быть установлены. После добавления в группу нужно **перелогиниться**; быстро проверить без перелогина: `sg plugdev -c "kbc list"`.

---

## Вариант 1 — NixOS (флейк в системном конфиге)

В `flake.nix` своего конфига добавьте вход:

```nix
inputs = {
  keyboard-center = {
    url = "git+https://altlinux.space/dark-siders/keyboard-control";
    inputs.nixpkgs.follows = "nixpkgs";   # или "flake-utils.crane.nixpkgs..."
  };
};
```

Подключите модуль и включите:

```nix
{
  imports = [
    inputs.keyboard-center.nixosModules.default
  ];

  programs.keyboard-center.enable = true;

  # Добавить пользователя в группу plugdev (доступ к hidraw без sudo)
  programs.keyboard-center.enableUserGroup = true;   # по умолчанию true
  programs.keyboard-center.enableUdevRules = true;   # по умолчанию true

  # Пользователь в группе (иначе hidraw без root не откроется):
  users.users.ваше_имя.extraGroups = [ "plugdev" ];
}
```

Собрать:

```bash
sudo nixos-rebuild switch --flake .#имя_хоста
```

Модуль ставит: бинарники `keyboard-center`/`kbc` в `environment.systemPackages`, udev-правила через `services.udev.packages`, группу `plugdev`, `.desktop`-файл и иконку.

> [!NOTE] Доступ к `/dev/hidraw`
> Если вы никогда не перелогинивались после добавления в `plugdev` — группа не применится к текущей сессии. Список активных групп: `id -nG`. Быстрый способ без перелогина: обернуть команду в `sg plugdev -c "kbc list"`.

## Вариант 2 — Home Manager (пользовательский уровень)

```nix
{ inputs, ... }:
{
  home-manager.users.ваше_имя = { ... }: {
    imports = [
      inputs.keyboard-center.homeManagerModules.default
    ];
    programs.keyboard-center.enable = true;
    # systemd user unit: держит host-эффект пресета при входе в сессию
    programs.keyboard-center.daemon.enable = true;
    programs.keyboard-center.daemon.preset = "wave2";   # имя пресета (kbc preset save …)
  };
}
```

Ставит бинарники и `.desktop`-файл на уровне пользователя. **Udev-правила при этом должен дать NixOS-модуль** (права на hidraw — системное дело).

Даемон перезапускается без ребилда: `systemctl --user restart keyboard-center-daemon`. До пересоздания пресета останавливайте юнит (`systemctl --user stop keyboard-center-daemon`), иначе `kbc preset save` перезапишет эффект на лету.

**Аудио-реактив в фоне, без GUI:** поставьте `programs.keyboard-center.daemon.preset = "audio-viz"` (встроенный режим верхнего ряда) или `"cava"` (встроенный режим столбиков по известной LED-матрице, включая NumPad у F99). Оба пресета зашиты в бинарник и не требуют пользовательского TOML-файла. Юнит стартует с графической сессией, сам открывает монитор `@DEFAULT_MONITOR@` и **переоткрывает поток** при перезапуске PipeWire/PulseAudio; если клавиатура или звук появятся позже старта — демон дождётся (ленивое открытие + ретраи). Нужен USB: на 2.4G/BT демон честно завершится с ошибкой «только USB».

## Вариант 3 — без флейка (NixOS / чистая сборка)

```bash
# собрать из репозитория
nix-build -E 'import (builtins.getFlake (toString ./.)) { }' -A packages.x86_64-linux.default

# либо через обёртку default.nix
nix-build
```

Результат — в `result/`, при желании установить в окружение:

```bash
# udev-правила
sudo cp 99-keyboard-center.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules && sudo udevadm trigger

# бинарники (путь по образцу)
cp result/bin/* ~/.local/bin/

# .desktop + иконка
mkdir -p ~/.local/share/applications ~/.local/share/icons/hicolor/scalable/apps
cp result/share/applications/keyboard-center.desktop ~/.local/share/applications/
cp result/share/icons/hicolor/scalable/apps/keyboard-center.svg ~/.local/share/icons/hicolor/scalable/apps/
```

> [!NOTE] Доступ к hidraw без флейка
> Группа `plugdev` должна существовать и пользователь в неё входить (`sudo groupadd plugdev`, `sudo usermod -aG plugdev $USER`, перелогин). Правила выше выставляют `GROUP="plugdev" MODE="0664"`.

## Вариант 4 — разработка (cargo / dev-shell)

```bash
nix develop . --command cargo build --release
nix develop . --command cargo check --all-targets
nix develop . --command cargo test --lib
# без nix (если есть системные gtk4/libadwaita/udev)
cargo build --release
```

Готовые бинарники: `target/release/kbc`, `target/release/keyboard-center`.

## Вариант 5 — Fedora / любой дистрибутив без nix (Makefile + fedora.sh)

Один интерактивный скрипт `fedora.sh` вместо установки и удаления по отдельности.
Запустите без аргументов — скрипт спросит, что делать: **установить с нуля**,
**обновить до последней версии** (пересобрать и переустановить) или **полностью удалить**.
При установке/обновлении дополнительно выбирается место (для пользователя или системно).

**Полный пошаговый сценарий** (Fedora 40/41+, аналогично других дистрибутивах с `dnf`).

### Шаг 1. Разрешения на доступ к клавиатуре (группа `plugdev`)

Доступ к `/dev/hidraw` без root даёт группа `plugdev` и udev-правила `99-keyboard-center.rules`.
Скрипт установки создаёт правило при системной установке, а группу нужно сделать один раз:

```bash
sudo groupadd plugdev           # ошибка «уже существует» — не страшно
sudo usermod -aG plugdev $USER
```

> [!IMPORTANT]
> После добавления в `plugdev` нужно **перелогиниться** (группа применяется только к новой сессии).
> Проверка: `id -nG` должен содержать `plugdev`. Быстрый временный способ без перелогина —
> обернуть команду: `sg plugdev -c "kbc list"`.

### Шаг 2. Установка зависимостей и сборка

```bash
sudo ./fedora.sh deps           # системные зависимости через dnf (Rust, GTK4/hidapi dev-пакеты)
make release                    # cargo build --release
```

Или всё одной командой — скрипт поставит зависимости и сам соберёт:
`sudo ./fedora.sh install --install-deps --system`.

### Шаг 3. Установка

Проще всего запустить интерактивно и выбрать пункт «Установить с нуля»:

```bash
./fedora.sh
```

Либо сразу указать режим:

```bash
./fedora.sh install --user                 # для пользователя: ~/.local/bin, без sudo
sudo ./fedora.sh install --system          # системно: /usr/local/bin + udev + .desktop
sudo ./fedora.sh install --udev-only       # только 99-keyboard-center.rules
```

> [!NOTE]
> При **пользовательской** установке (`--user`) udev-правило не ставится — без него hidraw
> не откроется даже с группой `plugdev`. Решите разово (нужен sudo):
> `sudo ./fedora.sh install --udev-only`.

### Шаг 4. Обновление до последней версии

Скрипт пересобирает release-бинарники из текущих исходников и переустанавливает их туда,
где программа уже стоит (system или user — определяется автоматически):

```bash
./fedora.sh update
```

Или через Makefile: `make update`. Так «прилетают» любые изменения из последнего кода.

### Шаг 5. Проверка

```bash
kbc list                  # видит поддерживаемые клавиатуры (после перелогина)
keyboard-center           # запуск GUI
```

### Шаг 6. Удаление

Запустите интерактивно и выберите «Полностью удалить», либо напрямую:

```bash
./fedora.sh uninstall --dry-run     # сначала посмотреть, что будет удалено
sudo ./fedora.sh uninstall          # бинарники, .desktop, иконка, udev-правила
sudo ./fedora.sh uninstall --purge  # то же + пресеты (~/.config/keyboard-center) и кэш иконок
```

Или через Makefile: `make uninstall`, `make uninstall UNINSTALL_FLAGS=--purge`.
Скрипт требует `sudo`, если найдены системные файлы; пользовательские данные по умолчанию не трогаются.

Полезные таргеты Makefile:

| Цель | Что делает |
|---|---|
| `make build` / `make release` | debug / оптимизированная сборка |
| `make check` | `cargo check --all-targets` |
| `make test` | `cargo test --lib` |
| `make install-user` | локальная установка без sudo (`fedora.sh install --user`) |
| `make install` | системная установка (`fedora.sh install --system`) |
| `make install-udev` | только udev-правила |
| `make update` | пересборка + переустановка туда, где стоит (`fedora.sh update --auto`) |
| `make install-deps` | установка зависимостей через dnf (`fedora.sh deps`) |
| `make uninstall` | полное удаление (`fedora.sh uninstall`) |
| `make uninstall UNINSTALL_FLAGS=--purge` | удаление вместе с пресетами и кэшем иконок |

Режимы `fedora.sh`: `install` (по умолчанию `--user`, также `--system`, `--udev-only`), `update` (`--auto`/`--user`/`--system`), `uninstall`, `deps`. Флаги: `--install-deps` (поставить системные зависимости через dnf), `--purge` (пресеты `~/.config/keyboard-center` и кэш иконок), `--keep-rules` (оставить `/etc/udev/rules.d/99-keyboard-center.rules`), `--dry-run`. Без аргументов — интерактивное меню.

После установки/обновления/удаления скрипт пересобирает кэши иконок и `.desktop` (`gtk-update-icon-cache` + `update-desktop-database`) — без этого иконка в меню приложений не появится/не исчезнет на рабочих столах на базе GTK.

## Вариант 6 — локальный Flatpak (без публикации в Flathub)

Манифест: `flatpak/ru.darksiders.KeyboardCenter.yml`. ID локальный (`ru.darksiders.KeyboardCenter`), не привязан к хостингу репозитория — пакет **не предназначен** для Flathub.

**Один раз на хосте** — udev-правила Flatpak поставить не может:

```sh
sudo cp 99-keyboard-center.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules && sudo udevadm trigger
```

Права выдаёт `TAG+="uaccess"` активному локальному пользователю, поэтому добавление в `plugdev` для Flatpak не обязательно.

**Сборка и установка:**

```sh
./flatpak/build.sh
```

Скрипт:

- берёт `flatpak-builder`, `flatpak`, `desktop-file-utils`, Python-генератор cargo-источников из временной оболочки `nix develop .#flatpak` (nixpkgs зафиксирован в `flake.lock`, **ничего не ставится в профиль**);
- если в пользовательской установке Flatpak нет remote `flathub`, добавляет его сам (системного remote недостаточно — `flatpak install --user flathub …` иначе не находит источник);
- ставит в пользовательскую установку Flatpak `org.gnome.Platform//49`, `org.gnome.Sdk//49` и `org.freedesktop.Sdk.Extension.rust-stable//25.08` (Platform указываем явно — `Sdk//49` не тянет его автоматически; ветка extension — 25.08, потому что GNOME 49 построен на freedesktop 25.08);
- собирает офлайн из `flatpak/generated-sources.json` (271 crate из `Cargo.lock`) — сети при сборке не нужны;
- устанавливает пакет через `flatpak install --user`.

После изменения `Cargo.lock` источники нужно перегенерировать:

```sh
UPDATE_SOURCES=1 ./flatpak/build.sh
```

Альтернатива без Nix — `flatpak/Dockerfile`: образ готовит `flatpak-builder` и SDK, а сборка идёт внутри Fedora-контейнера (для `bubblewrap` нужен `--privileged`). **Пакет только собирается, но не устанавливается** — на выходе один переносимый файл:

```sh
docker build -f flatpak/Dockerfile -t keyboard-center-flatpak .
docker run --rm --privileged -v "$PWD:/out" keyboard-center-flatpak
```

Если сборка через BuildKit падает на `failed to fetch anonymous token` / TLS-timeout при обращении к `fedora:42`, используйте legacy-сборщик: `DOCKER_BUILDKIT=0 docker build …` (образ и кэш слоёв при этом переиспользуются). Файл на выходе получается владельцем того пользователя, который смонтировал `/out`.

Результат — `./ru.darksiders.KeyboardCenter.flatpak` в каталоге проекта (уже закрыт `.gitignore`). Этот файл можно:

- установить вручную: `flatpak install --user ./ru.darksiders.KeyboardCenter.flatpak` (при установке Flatpak сам предложит поставить недостающие `org.gnome.Platform//49` и extension из `flathub`; remote `flathub` должен быть добавлен);
- приложить к странице релизов GitLab/GitHub как готовый артефакт — пользователю достаточно скачать его и выполнить ту же команду `flatpak install`.

Внутри контейнера репозиторий и intermediate-файлы живут в `/tmp`, наружу отдаётся только bundle — локальный `./flatpak-repo` больше не создаётся. `.dockerignore` не даёт тащить в образ локальный `target/` (там гигабайты артефактов). Хост-udev-правила `99-keyboard-center.rules` по-прежнему обязательны (см. шаг выше) — bundle их не ставит.

> [!NOTE]
> Путь `./flatpak/build.sh` (через Nix) по-прежнему собирает **и сразу устанавливает** пакет — он оставлен как «быстрый локальный» вариант. Если нужен отдельный файл для релиза, используйте Docker-вариант выше.

Проверено на 2026-11-18: `nix flake check --no-build` зелёный, `nix develop .#flatpak` даёт `flatpak-builder 1.4.4`, манифест проходит `--show-manifest`; Docker-сборка компилирует оба бинарника и создаёт `.flatpak`-бандл, установка этого бандла в изолированную пользовательскую установку Flatpak проходит, `flatpak info` показывает ожидаемые ID/ветку/разрешения. Установленный на хосте пакет при этом не изменялся. GUI визуально не проверялся.

**Запуск:**

```sh
flatpak run ru.darksiders.KeyboardCenter                 # GUI
flatpak run --command=kbc ru.darksiders.KeyboardCenter list
flatpak run --command=kbc ru.darksiders.KeyboardCenter daemon --preset default
```

**Разрешения манифеста:** `--device=all` (доступ к `/dev/hidraw*`), `--socket=pulseaudio` (аудио-реактив), `--share=ipc` + wayland/fallback-x11 (GUI), `--talk-name=org.kde.StatusNotifierWatcher` и `--own-name=org.kde.*` (трей SNI: имя имеет вид `org.kde.StatusNotifierItem-<PID>-<ID>`, а шаблон с дефисом `org.kde.StatusNotifierItem-*` Flatpak отвергает; широкое `org.kde.*` — рекомендованный документами workaround), плюс `--own-name=org.darkside.keyboard-center` — внутренний `APP_ID` GTK-приложения из `src/gui/app.rs`; без него GUI не стартует («Failed to register: ServiceUnknown»). `--filesystem=home` **не выдаётся**: пресеты и кэш иконок живут в `~/.var/app/ru.darksiders.KeyboardCenter/`.

**Ограничения Flatpak-варианта:**

- systemd user unit `keyboard-center-daemon` из песочницы не установить — демон запускается вручную или через собственную запись в `~/.config/autostart/`;
- `--device=all` — широкое разрешение (дешевле было бы точечное, но hot-plug hidraw без него не работает);
- трей в GNOME требует поддерживающее расширение оболочки (SNI);
- доступ к клавиатуре нужен активный локальный сеанс (`uaccess`).
