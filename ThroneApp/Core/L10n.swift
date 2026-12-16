import Foundation

/// Bilingual Russian / English localization for Throne iOS.
public enum L10n {
    public static func resolveLanguage(_ setting: String) -> String {
        switch setting.lowercased() {
        case "ru": return "ru"
        case "en": return "en"
        default:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("ru") ? "ru" : "en"
        }
    }

    public static func t(_ key: String, lang: String) -> String {
        let code = resolveLanguage(lang)
        if code == "ru", let ru = ruStrings[key] { return ru }
        return enStrings[key] ?? key
    }

    private static let enStrings: [String: String] = [
        "tab.profiles": "Profiles",
        "tab.routing": "Routing",
        "tab.tools": "Tools",
        "tab.settings": "Settings",

        "status.connected": "Connected",
        "status.connecting": "Connecting…",
        "status.reasserting": "Reconnecting…",
        "status.disconnecting": "Disconnecting…",
        "status.disconnected": "Disconnected",
        "status.error": "Error",

        "action.connect": "Connect",
        "action.disconnect": "Disconnect",
        "action.save": "Save",
        "action.cancel": "Cancel",
        "action.delete": "Delete",
        "action.edit": "Edit",
        "action.add": "Add",
        "action.share": "Share / QR",
        "action.copy": "Copy",
        "action.done": "Done",
        "action.test": "Test",
        "action.stop": "Stop",
        "action.refresh": "Refresh",
        "action.clear": "Clear",
        "action.validate": "Validate",

        "profiles.title": "Profiles",
        "profiles.search": "Search profiles",
        "profiles.import_clipboard": "Import from Clipboard",
        "profiles.scan_qr": "Scan QR Code",
        "profiles.import_file": "Import File",
        "profiles.new_profile": "New Profile",
        "profiles.add_subscription": "Add Subscription",
        "profiles.loading_subscription": "Loading servers…",
        "profiles.invalid_subscription": "Enter a valid HTTP or HTTPS subscription URL.",
        "profiles.no_matches": "No servers match your search.",
        "profiles.servers": "Servers",
        "profiles.new_group": "New Group",
        "profiles.edit_group": "Edit Group",
        "profiles.update_sub": "Update Subscription",
        "profiles.url_test_all": "URL Test Group",
        "profiles.deduplicate": "Remove Duplicates",
        "profiles.clear_unavailable": "Clear Unavailable",
        "profiles.empty": "No profiles in this group yet. Tap + to import or create one.",
        "profiles.pin": "Pin",
        "profiles.unpin": "Unpin",

        "routing.title": "Routing",
        "routing.profiles": "Route Profiles",
        "routing.presets": "Built-in Presets",
        "routing.tester": "Route Tester",
        "routing.groups": "Outbound Groups & AutoSelector",
        "routing.dashboard": "Clash Dashboard",
        "routing.rulesets": "Rule-Set Catalog",
        "routing.new_profile": "New Route Profile",

        "tools.title": "Tools",
        "tools.logs": "Live Logs",
        "tools.network_tests": "Network Tests (IP / Speed / Services)",
        "tools.scanner": "Endpoint Scanner",
        "tools.warp": "WARP & Key Generators",
        "tools.vpn_auth": "VPN Auth Challenges",
        "tools.backup": "Backup & Restore (.thrbackup)",
        "tools.reset_network": "Reset Tunnel Network",
        "tools.free_memory": "Free Go Heap Memory",

        "settings.title": "Settings",
        "settings.general": "General & Appearance",
        "settings.vpn": "VPN & TUN",
        "settings.dns": "DNS & FakeIP",
        "settings.core": "Core, Clash API & Xray",
        "settings.presets": "uTLS, Multiplex & Fragment",
        "settings.warp": "Exit Through WARP",
        "settings.subs": "Subscriptions & Testing",
        "settings.about": "Core & Environment"
    ]

    private static let ruStrings: [String: String] = [
        "tab.profiles": "Профили",
        "tab.routing": "Маршруты",
        "tab.tools": "Инструменты",
        "tab.settings": "Настройки",

        "status.connected": "Подключено",
        "status.connecting": "Подключение…",
        "status.reasserting": "Переподключение…",
        "status.disconnecting": "Отключение…",
        "status.disconnected": "Отключено",
        "status.error": "Ошибка",

        "action.connect": "Подключить",
        "action.disconnect": "Отключить",
        "action.save": "Сохранить",
        "action.cancel": "Отмена",
        "action.delete": "Удалить",
        "action.edit": "Изменить",
        "action.add": "Добавить",
        "action.share": "Поделиться / QR",
        "action.copy": "Копировать",
        "action.done": "Готово",
        "action.test": "Тест",
        "action.stop": "Остановить",
        "action.refresh": "Обновить",
        "action.clear": "Очистить",
        "action.validate": "Проверить",

        "profiles.title": "Профили",
        "profiles.search": "Поиск профилей",
        "profiles.import_clipboard": "Импорт из буфера",
        "profiles.scan_qr": "Сканировать QR-код",
        "profiles.import_file": "Импорт файла",
        "profiles.new_profile": "Новый профиль",
        "profiles.add_subscription": "Добавить подписку",
        "profiles.loading_subscription": "Загрузка серверов…",
        "profiles.invalid_subscription": "Введите корректную ссылку на подписку с http:// или https://.",
        "profiles.no_matches": "По вашему запросу серверы не найдены.",
        "profiles.servers": "Серверы",
        "profiles.new_group": "Новая группа",
        "profiles.edit_group": "Настроить группу",
        "profiles.update_sub": "Обновить подписку",
        "profiles.url_test_all": "URL-тест группы",
        "profiles.deduplicate": "Удалить дубликаты",
        "profiles.clear_unavailable": "Удалить недоступные",
        "profiles.empty": "В этой группе пока нет профилей. Нажмите +, чтобы добавить.",
        "profiles.pin": "Закрепить",
        "profiles.unpin": "Открепить",

        "routing.title": "Маршрутизация",
        "routing.profiles": "Профили маршрутов",
        "routing.presets": "Встроенные пресеты",
        "routing.tester": "Тестер маршрутов",
        "routing.groups": "Группы и AutoSelector",
        "routing.dashboard": "Панель Clash Dashboard",
        "routing.rulesets": "Каталог Rule-Set",
        "routing.new_profile": "Новый профиль маршрута",

        "tools.title": "Инструменты",
        "tools.logs": "Журнал работы (Логи)",
        "tools.network_tests": "Тесты сети (IP / Скорость / Сервисы)",
        "tools.scanner": "Сканер эндпоинтов",
        "tools.warp": "WARP и генератор ключей",
        "tools.vpn_auth": "Авторизация VPN (OTP / Пароль)",
        "tools.backup": "Резервная копия (.thrbackup)",
        "tools.reset_network": "Сброс сети туннеля",
        "tools.free_memory": "Очистка памяти Go",

        "settings.title": "Настройки",
        "settings.general": "Общие и интерфейс",
        "settings.vpn": "VPN и TUN",
        "settings.dns": "DNS и FakeIP",
        "settings.core": "Ядро, Clash API и Xray",
        "settings.presets": "uTLS, Multiplex и Fragment",
        "settings.warp": "Выход через WARP",
        "settings.subs": "Подписки и тесты",
        "settings.about": "Ядро и окружение"
    ]
}
