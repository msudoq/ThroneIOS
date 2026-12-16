# Throne for iOS

Нативный iOS-клиент [Throne](https://github.com/throneproj/Throne) на базе `ThroneCore` (`sing-box` + `xray-core` + `WireGuard/AmneziaWG` + `OpenVPN/OpenConnect` + `NaïveProxy`) с системным VPN (`NEPacketTunnelProvider`), полным набором из 26 типов outbound, маршрутизацией, Clash Dashboard, диагностикой, виджетами и кроссплатформенной совместимостью `.thrbackup`.

## Основные возможности

- **Все 26 протоколов Throne:** `VLESS`, `VMess`, `Shadowsocks`, `Trojan`, `Hysteria` / `Hysteria2`, `TUIC`, `AnyTLS`, `WireGuard` (+ `AmneziaWG`), `MASQUE`, `ShadowTLS`, `Snell`, `NaïveProxy`, `Mieru`, `TrustTunnel`, `SSH`, `SOCKS` (`4/4a/5`), `HTTP(S)`, `DNSTT / VayDNS`, `MasterDNS`, `OpenVPN`, `OpenConnect`, `Xray VLESS` (XHTTP / XDrive / Reality с ленивым запуском `XrayLazyStart`), `Direct`, `Chain`, `AutoSelector`, `Custom Config` (`sing-box` и `Xray`).
- **Импорт и подписки:** буфер обмена, QR-сканер (камера + фото из галереи), файлы (`.conf`, `.ovpn`, `.json`, `.thrbackup`), диплинки `throne://` / `sing-box://`, Base64, Clash YAML, WireGuard INI; отображение остатка трафика и срока подписки (`subscription-userinfo`), кастомный `User-Agent` / HWID, дедупликация.
- **Системный TUN (`PacketTunnel`):** IPv4 + IPv6, MTU, AutoRoute / StrictRoute, `Include All Networks`, On-Demand (Wi-Fi / сотовая сеть), `NWPathMonitor` сброс сети при смене интерфейса, защита от Jetsam-лимита 50 МБ (`SetMemoryLimit` + `FreeOSMemory`), интерактивная авторизация OpenVPN / OpenConnect.
- **Маршрутизация и панель управления:** встроенный каталог `routeprofiles`, редактор правил, **Route Tester** (живой + офлайн), управление группами и `AutoSelector`, переключение Clash Mode (`Rule` / `Global` / `Direct`) и встроенный **sing-box Clash Dashboard** (`WKWebView`).
- **Инструменты и резервные копии:** URL-тест, IP/GeoIP, SpeedTest, проверка сервисов, сканер эндпоинтов, регистратор **Cloudflare WARP** (`WireGuard` / `MASQUE`), генератор ключей WireGuard и QUIC-сигнатур AmneziaWG, живые логи с фильтрами и маскированием UUID, экспорт/импорт **`.thrbackup` v2** (совместим с Throne Desktop и ThroneForAndroid).
- **iOS-интеграции и локализация:** WidgetKit (домашний экран и экран блокировки), `AppIntents` / Siri Shortcuts, **Русский** и **English**.

## Как добавить подписку

1. Откройте **Профили → + → Добавить подписку** и вставьте прямую ссылку от провайдера. Можно указать имя группы.
2. Нажмите **Добавить**. После загрузки откроется группа со списком серверов. Можно также выбрать **Импорт из буфера** или **Вставить текст / ссылку**.
3. Для повторной загрузки выберите группу и нажмите **Обновить подписку**. Если скачивание или разбор ответа завершится ошибкой, прежний список сохранится.

Если старая версия создала одну запись HTTP вместо группы серверов, добавьте исходную ссылку заново. Для подписки вида `https://host:порт` без пути используйте **Добавить подписку**, поскольку такая ссылка также может обозначать отдельный прокси.

## Архитектура

- **`CorePatch/`** — минимальный iOS-патч поверх зафиксированного коммита `throneproj/Throne` (`THRONE_CORE_REF` в `throne.properties`) для сборки `ThroneCore.xcframework` (`ios/arm64` + `ios-arm64-simulator`) через `sagernet/gomobile` с флагом `with_low_memory`.
- **`Shared/`** — общий слой данных (SQLite WAL в App Group), модели всех 26 протоколов, парсеры, генераторы конфигов `sing-box` и `Xray`, `.thrbackup` v2 и `VPNTunnelController`.
- **`PacketTunnel/`** — `NEPacketTunnelProvider` с `NWPathMonitor`, контролем памяти и IPC.
- **`ThroneApp/`** — нативный SwiftUI-интерфейс (iOS 16+, iPhone и iPad).
- **`ThroneWidget/`** — виджеты WidgetKit и быстрые команды `AppIntents`.

## Скачивание и переподпись `.ipa`

Готовый неподписанный `ThroneIOS-<version>-unsigned.ipa` собирается автоматически в GitHub Actions (**Actions → Build Unsigned IPA**) и публикуется в **Releases**.

### Переподпись платным сертификатом (Feather / ESign / Sideloadly / Xcode)

Для работы системного VPN и общих данных между приложением, туннелем и виджетом переподписывающий инструмент должен использовать provisioning profiles со следующими capabilities:
1. **`<BUNDLE_ID>`** (`Throne.app`): `App Groups` (`group.<BUNDLE_ID>`) + `Network Extensions` (`packet-tunnel-provider`).
2. **`<BUNDLE_ID>.tunnel`** (`PacketTunnel.appex`): `App Groups` (`group.<BUNDLE_ID>`) + `Network Extensions` (`packet-tunnel-provider`).
3. **`<BUNDLE_ID>.widget`** (`ThroneWidget.appex`): `App Groups` (`group.<BUNDLE_ID>`).

> `AppEnvironment` автоматически вычисляет App Group как `group.<main-bundle-id>` (с fallback на `ThroneAppGroupIdentifier` из `Info.plist`), поэтому при смене Bundle ID во время переподписи все 3 таргета продолжают использовать единую базу `throne.db`.

### Автоматическая публикация в TestFlight (`.github/workflows/release-testflight.yml`)

Когда у вас появится платный Apple Developer Account, добавьте секреты в **Settings → Secrets and variables → Actions** и запустите workflow **Release Signed IPA & TestFlight**:
- `APPLE_CERTIFICATE_P12_BASE64` и `APPLE_CERTIFICATE_PASSWORD` — Distribution-сертификат `.p12` в Base64 и пароль к нему.
- `PROVISIONING_PROFILE_APP_BASE64`, `PROVISIONING_PROFILE_TUNNEL_BASE64`, `PROVISIONING_PROFILE_WIDGET_BASE64` — три App Store Connect provisioning profiles в Base64.
- `APPLE_TEAM_ID` — Team ID аккаунта разработчика.
- `ASC_API_KEY_ID`, `ASC_API_ISSUER_ID`, `ASC_API_KEY_BASE64` — App Store Connect API Key (`.p8` в Base64) для автоматической загрузки в TestFlight.

## Лицензия

GNU General Public License v3.0 — см. [LICENSE](LICENSE).
