# momen

## Чистая установка Tachyon 1.7.25

OpenWrt от 24.10.1, Tachyon Core 0.5.0. Перед запуском положите на роутер
`/tmp/subscription.url` и `/tmp/oxidns.url` с правами `0600`. Команда
сверяет SHA-256 установщика, запускает проверку и готовит профиль для
первого запуска через LuCI.

```sh
sh -c 'f=$(mktemp /tmp/momen-tachyon.XXXXXX) || exit 1; trap "rm -f \"$f\"" EXIT; wget -q -T 30 -O "$f" https://raw.githubusercontent.com/Konglomeratovich/momen/main/scripts/install-tachyon-clean.sh && printf "%s  %s\n" 40a93f8007ae3c7b4a326b0ccd4187b8f03decf01529bc247a4ef156dd86920c "$f" | sha256sum -c - && sh "$f" --plan && sh "$f" --prepare --subscription-file /tmp/subscription.url --oxidns-file /tmp/oxidns.url'
```

[Подготовка файлов, списки DIRECT и VPN и проверка после запуска](docs/tachyon-clean-install.md).

## Gemini через Tailscale на Tachyon 1.7.11

[Проверяемая инструкция](docs/tachyon-tailscale-gemini.md): userspace Tailscale
через существующий exit node, plan/apply/verify, backup и rollback. Скрипт
закреплён на OpenWrt 25.12.2 и sing-box extended 1.14.3-extended-2.7.3;
exit node задаётся его Tailscale IPv4. В инструкции описаны compatibility fix
planner 1.7.11 и итоговые домены Google AI/авторизации. Сначала прочитайте
ограничения и выполните `--plan`.

Публичный канал доставки проверенного установщика DIRECT-политики для Podkop.

## Quick Start

По умолчанию используется Podkop-секция `main` типа `proxy` или `vpn`:

```sh
sh -c 'f=/tmp/momen-install.$$; wget -q -T 20 -O "$f" https://raw.githubusercontent.com/Konglomeratovich/momen/main/install.sh && ash "$f" --configure-all; rc=$?; rm -f "$f"; exit $rc'
```

Другая proxy/VPN-секция:

```sh
sh -c 'f=/tmp/momen-install.$$; wget -q -T 20 -O "$f" https://raw.githubusercontent.com/Konglomeratovich/momen/main/install.sh && ash "$f" --configure-all --download-proxy-section NAME; rc=$?; rm -f "$f"; exit $rc'
```

Скрипт принимает только проверенные Podkop `0.7.0`–`0.7.22` (также фирменную запись `v0.7.x` после строгой нормализации одного префикса), требует OpenWrt 24.10 или новее либо совместимую прошивку с точным `ID=openwrt` в `/etc/os-release`. Требование к месту вычисляется по размерам установленного Podkop и UCI-конфига: консервативная оценка записи плюс обязательный остаток 12 MiB. RouteRich 24.10.5 с Podkop `v0.7.22` проверен отдельной runtime-фикстурой. Более старые и будущие версии отклоняются до изменений с понятным сообщением. Перед изменениями проверяются HTTPS-загрузка каталога, SHA-256 и его содержимое. Создаются резервные копии, после применения выполняются `podkop reload`, ожидание, проверка sing-box, UCI, сгенерированного JSON и DNS.

Контрольный снимок прежнего `Russia outside` проверяется в закрытом build-процессе Vless и не встраивается plaintext в публичный `install.sh`. На роутере целостность единого каталога подтверждается закреплённым SHA-256 и ожидаемым числом правил. Из 724 правил 720 сохраняются в текстовом поле LuCI, а четыре кириллические Punycode-зоны — в `/etc/momen-r1-cyrillic-tlds.lst`, поскольку валидатор LuCI Podkop 0.7.22 не принимает одноуровневые TLD.

Для Tachyon и других клиентов опубликовано точное распакованное представление
того же каталога:

```text
https://raw.githubusercontent.com/Konglomeratovich/momen/main/assets/r1.lst
```

`assets/r1.lst` содержит ровно 724 отсортированные уникальные строки и побайтно
совпадает с результатом `gzip -dc assets/r1.gz`. Отчёт о проверке структуры,
двух независимых DNS-прогонах и актуальных upstream-источниках приведён в
[документе каталога](docs/r1-catalog.md). DNS-ответ сам по себе не используется
для автоматического удаления домена.

При переносе Tachyon на rule-set безопасная последовательность такая:

1. создать снапшот конфигурации;
2. добавить URL `r1.lst` в поле rule-set секции `DIRECT`, пока старые inline
   записи ещё сохранены;
3. применить настройки и проверить трассировщиком несколько DIRECT-маршрутов;
4. удалить из inline-поля только 724 записи каталога, оставив персональные
   исключения (например, `plex.tv`);
5. снова применить настройки, проверить маршруты и сохранить новый снапшот.

Такой порядок не оставляет промежутка без DIRECT-правил и позволяет откатиться
встроенным снапшотом Tachyon.

URL ветки `main` удобен для массовой установки, но является изменяемым. Для контролируемой волны развёртывания лучше заменить `main` в URL на заранее проверенный тег или commit SHA.

## Переход с Podkop на Tachyon

Для точного исходного состояния OpenWrt `25.12.2` ARM64, Podkop `0.7.22-r1`
и sing-box `1.12.17-r1` подготовлена контролируемая миграция на Tachyon `1.7.11`
с закреплённым ядром `sing-box extended-compressed 1.14.3-extended-2.7.3`.

Сначала безопасный `--plan` проверяет совместимость и место именно на текущем
роутере, скачивает только закреплённые по SHA-256 компоненты и создаёт
rollback-комплект в `/tmp/podkop-rollback`. Пакеты, UCI и службы не меняются:

```sh
sh -c 'f=/tmp/momen-tachyon-bootstrap.$$; trap '\''rm -f "$f"'\'' EXIT; wget -q -T 30 -O "$f" https://raw.githubusercontent.com/Konglomeratovich/momen/main/scripts/bootstrap-podkop-to-tachyon.sh && echo "857d9cb58ebaa3c7e2c6ab75d7b9cf8338b08ba06246cee6093d7d766579bd79  $f" | sha256sum -c - && ash "$f" --plan'
```

После plan весь каталог `/tmp/podkop-rollback` необходимо скопировать с
роутера на компьютер и там проверить `SHA256SUMS`. Только после создания этой
внешней копии запускается Apply:

```sh
sh -c 'f=/tmp/momen-tachyon-bootstrap.$$; trap '\''rm -f "$f"'\'' EXIT; wget -q -T 30 -O "$f" https://raw.githubusercontent.com/Konglomeratovich/momen/main/scripts/bootstrap-podkop-to-tachyon.sh && echo "857d9cb58ebaa3c7e2c6ab75d7b9cf8338b08ba06246cee6093d7d766579bd79  $f" | sha256sum -c - && m="$(sha256sum /tmp/podkop-rollback/SHA256SUMS | awk '\''{print $1}'\'')" && ash "$f" --apply --rollback-manifest-sha256 "$m" --confirm-backup COPIED-OFF-ROUTER --confirm MIGRATE-PODKOP-TO-TACHYON'
```

Apply заново выполняет readiness, plan и семантический preflight до первого
изменения. При ошибке после начала транзакции запускается автоматический
rollback. Подробный порядок, отдельная команда preflight, состав backup,
health-check и ограничения приведены в
[инструкции миграции Podkop → Tachyon](docs/podkop-to-tachyon.md).

## Переход с Podkop на Forkop

Для OpenWrt 25.12.2 с `apk`, Podkop 0.7.22 и конфигурации, ранее подготовленной
этим репозиторием через `install.sh --configure-all`, доступна автоматическая
миграция на Forkop 1.0.5:

```sh
sh -c 'f=/tmp/momen-forkop.$$; wget -q -T 20 -O "$f" https://raw.githubusercontent.com/Konglomeratovich/momen/main/migrate-podkop-to-forkop.sh && ash "$f" --apply; rc=$?; rm -f "$f"; exit $rc'
```

Однострочник сам выполняет audit и план с `apk --simulate`, проверяет SHA-256
закреплённых APK, создаёт backup на роутере, переносит DNS, proxy/VPN-секцию и
724 правила DIRECT, сохраняет установленный `sing-box` как движок Forkop,
запускает и проверяет Forkop. Пакеты Podkop удаляются только
после успешной проверки Forkop. При ошибке после начала изменений запускается
автоматический rollback; backup не удаляется.

В тот же сценарий включена идемпотентная установка PPTP/GRE-поддержки:
`kmod-gre`, `kmod-pptp`, `ppp-mod-pptp`, `kmod-nf-nathelper`,
`kmod-nf-nathelper-extra` и диагностического `tcpdump`. Проверяются пакеты и
модули ядра. Rollback сохраняет пакеты, которые присутствовали до миграции, и
удаляет только добавленные самим скриптом.

До запуска на важном роутере рекомендуется отдельно прочитать
[подробную инструкцию](docs/podkop-to-forkop.md). Там приведены режимы только
для аудита и плана, состав backup, проверки результата и явная команда rollback.

Проекты:

- [Podkop](https://github.com/itdoginfo/podkop);
- [Forkop](https://github.com/ushan0v/forkop);
- [momen](https://github.com/Konglomeratovich/momen).

## HAPP

Каталог `happ/` содержит воспроизводимую сборку общей политики маршрутизации для
кроссплатформенного клиента HAPP:

- `happ/artifacts/happ-routing.json` — читаемый профиль маршрутизации;
- `happ/artifacts/happ-routing-link.txt` — импорт-ссылка
  `happ://routing/onadd/...`, которую можно скопировать в HAPP;
- `happ/data/momen-direct` — те же 724 DIRECT-домена, что находятся в
  `assets/r1.gz`, в формате domain-list-community;
- `happ/artifacts/manifest.json` — контрольные количества и SHA-256.

GitHub Actions собирает полный `momen-geosite.dat`, проверяет наличие категории
`geosite:momen-direct` и публикует файл вместе с профилем в GitHub Releases.
Стабильные адреса:

```text
https://github.com/Konglomeratovich/momen/releases/latest/download/momen-geosite.dat
https://github.com/Konglomeratovich/momen/releases/latest/download/happ-routing.json
https://github.com/Konglomeratovich/momen/releases/latest/download/happ-routing-link.txt
```

Персональные VLESS/XHTTP-ссылки в репозиторий не входят. Сначала пользователь
импортирует своё подключение в HAPP, затем импортирует общий routing-профиль из
текстового файла. Политика использует DIRECT по умолчанию, отдельную категорию
`momen-direct` для российских чувствительных сервисов и явный список сервисов,
которые должны идти через выбранное VPN-подключение.

Локальная проверка:

```sh
python tools/audit-r1.py --no-dns --write-lst assets/r1.lst
python -m unittest tests.test-audit-r1 -v
python happ/build.py
python -m unittest discover -s happ -p 'test_*.py'
ash tests/test-migrate-podkop-to-forkop.sh
```

`momen-geosite.dat` строится официальным компилятором
[`v2fly/domain-list-community`](https://github.com/v2fly/domain-list-community).
