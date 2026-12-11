# Throne for iOS

Нативный iOS-клиент [Throne](https://github.com/throneproj/Throne) на базе `ThroneCore` (`sing-box` + `xray-core` + `WireGuard/AmneziaWG` + `OpenVPN/OpenConnect` + `NaïveProxy`) с системным VPN (`NEPacketTunnelProvider`), полным набором из 26 типов outbound, маршрутизацией, Clash Dashboard, диагностикой, виджетами и совместимостью бэкапов `.thrbackup`.

## Архитектура

- **`CorePatch/`** — минимальный iOS-патч поверх зафиксированного коммита `throneproj/Throne` (`THRONE_CORE_REF` в `throne.properties`) для сборки `ThroneCore.xcframework` через `sagernet/gomobile` с флагом `with_low_memory`.
- **`Shared/`** — общий слой данных (SQLite WAL в App Group), модели всех 26 протоколов, парсеры ссылок/подписок/Clash/WireGuard/OpenVPN, генераторы конфигов `sing-box` и `Xray`, маршрутизация и `.thrbackup` v2.
- **`PacketTunnel/`** — `NEPacketTunnelProvider` с `NWPathMonitor`, защитой от лимита памяти iOS (50 МБ Jetsam), IPC-статистикой и поддержкой интерактивной авторизации VPN.
- **`ThroneApp/`** — нативный интерфейс на SwiftUI (iOS 16+, iPhone и iPad, Русский / English).
- **`ThroneWidget/`** — виджеты WidgetKit и быстрые команды AppIntents / Siri Shortcuts.

## Сборка `.ipa` в GitHub Actions

Вкладка **Actions → Build Unsigned IPA** автоматически собирает `ThroneCore.xcframework` и неподписанный `ThroneIOS-<version>-unsigned.ipa` на `macos-latest`.

### Переподпись платным сертификатом

Неподписанный `.ipa` можно подписать любым инструментом с поддержкой **App Groups** и **Network Extensions (`packet-tunnel-provider`)** (Xcode / `ios-app-signer` / Feather / ESign / Sideloadly с платным Apple Developer Account).

Для корректной работы VPN убедитесь, что ваши provisioning profiles содержат:
1. Основное приложение (`<BUNDLE_ID>`): `App Groups` (`group.<BUNDLE_ID>`) + `Network Extensions` (`packet-tunnel-provider`).
2. Расширение туннеля (`<BUNDLE_ID>.tunnel`): `App Groups` (`group.<BUNDLE_ID>`) + `Network Extensions` (`packet-tunnel-provider`).
3. Виджет (`<BUNDLE_ID>.widget`): `App Groups` (`group.<BUNDLE_ID>`).

> App Group определяется автоматически из `ThroneAppGroupIdentifier` в `Info.plist` или из текущего Bundle ID (`group.<main-bundle-id>`), поэтому смена Bundle ID при переподписи поддерживается автоматически.

## Лицензия

GNU General Public License v3.0 — см. [LICENSE](LICENSE).
