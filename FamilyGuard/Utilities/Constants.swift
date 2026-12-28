// Constants.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Здесь хранятся все константы, которые используются И в основном приложении,
// И в расширениях (extensions). Это единый источник правды — если нужно
// что-то поменять (например, ID группы), меняешь только здесь.

import Foundation
import DeviceActivity
import ManagedSettings

// MARK: - App Group

/// App Group — это механизм Apple, который позволяет основному приложению
/// и его расширениям (extensions) обмениваться данными.
///
/// Представь: основное приложение и DeviceActivityMonitor Extension —
/// это два РАЗНЫХ процесса. Они не могут напрямую передать друг другу данные.
/// App Group создаёт общую "папку", куда оба могут писать и читать.
///
/// ВАЖНО: Этот ID должен совпадать с тем, что ты укажешь в Xcode
/// при настройке capability "App Groups" для ВСЕХ targets.
enum AppConstants {
    static let appGroupID = "group.com.familyguard.shared"
}

// Cross-process barrier for delayed DeviceActivity callbacks. The authoritative
// recovery event lives in LinkArchive and repairs this marker after a crash.
enum RecoveryBarrier {
    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID)?
            .appendingPathComponent("FamilyGuard-recovery-v1")
    }

    static var paused: Bool {
        guard let file else { return false }
        return FileManager.default.fileExists(atPath: file.path)
    }

    static func setPaused(_ pause: Bool) throws {
        guard var file else { throw CocoaError(.fileNoSuchFile) }
        if pause {
            try Data([1]).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try file.setResourceValues(flags)
        } else if paused {
            try FileManager.default.removeItem(at: file)
        }
    }
}

// MARK: - Device Activity Names

/// DeviceActivityName — это уникальное имя для каждого "расписания мониторинга".
///
/// Когда мы говорим системе Apple: "Следи за использованием YouTube 1 час в день",
/// мы создаём DeviceActivitySchedule и даём ему имя (DeviceActivityName).
/// Потом Apple вызовет наш DeviceActivityMonitor Extension и скажет:
/// "Эй, расписание с ЭТИМ именем — лимит достигнут!"
///
/// Поэтому имена должны быть уникальными и понятными.
extension DeviceActivityName {
    /// Дневной лимит использования (например: "YouTube — 1 час/день")
    static let dailyLimit = Self("com.familyguard.dailyLimit")
    
    /// Расписание "Время сна" (например: 22:00 — 07:00)
    static let bedtime = Self("com.familyguard.bedtime")
    
    /// Расписание "Школа" (например: 08:00 — 14:00)
    static let school = Self("com.familyguard.school")
    
    /// Расписание "Домашнее задание" (например: 16:00 — 18:00)
    static let homework = Self("com.familyguard.homework")
    
    /// Произвольное пользовательское расписание
    static func custom(_ id: String) -> Self {
        Self("com.familyguard.custom.\(id)")
    }

    /// Фоновый одноразовый таймер истечения бонусного времени
    static let bonusExpiration = Self("com.familyguard.bonusExpiration")
}

// MARK: - Device Activity Event Names

/// DeviceActivityEvent.Name — имя для конкретного "события" внутри расписания.
///
/// Событие — это когда Apple замечает, что ребёнок использовал определённые
/// приложения суммарно N минут. Например:
/// - "YouTube использован 60 минут" → событие "dailyLimitReached"
/// - "Осталось 10 минут до лимита" → событие "dailyLimitWarning"
extension DeviceActivityEvent.Name {
    /// Событие: дневной лимит достигнут (время использования исчерпано)
    static let dailyLimitReached = Self("com.familyguard.event.dailyLimitReached")
    
    /// Событие: предупреждение — до лимита осталось мало времени
    static let dailyLimitWarning = Self("com.familyguard.event.dailyLimitWarning")
}

// MARK: - Managed Settings Store Names

/// ManagedSettingsStore.Name — имя для "хранилища ограничений".
///
/// Зачем несколько хранилищ? Представь:
/// - Родитель нажал "Block Now" → ограничения в хранилище "blockNow"
/// - Наступило расписание "Школа" → ограничения в хранилище "schedule"
/// - Лимит YouTube достигнут → ограничения в хранилище "dailyLimit"
///
/// Все три работают ОДНОВРЕМЕННО (Apple объединяет их).
/// Но когда родитель нажимает "Unblock", мы очищаем ТОЛЬКО хранилище "blockNow",
/// не трогая остальные. Это позволяет управлять ограничениями независимо.
extension ManagedSettingsStore.Name {
    /// Хранилище для дневных лимитов (YouTube — 1 час и т.д.)
    static let dailyLimit = Self("com.familyguard.store.dailyLimit")
    
    /// Хранилище для расписаний (Школа, Сон и т.д.)
    static let schedule = Self("com.familyguard.store.schedule")
    
    /// Хранилище для кнопки "Block Now" (мгновенная блокировка)
    static let blockNow = Self("com.familyguard.store.blockNow")
    
    /// Хранилище для защитных настроек (запрет удаления приложений и т.д.)
    static let protection = Self("com.familyguard.store.protection")

    /// Хранилище для режима фокуса на учёбе
    static let studyFocus = Self("com.familyguard.store.studyFocus")
}

// MARK: - UserDefaults Keys

/// Ключи для хранения данных в общем UserDefaults (через App Group).
///
/// UserDefaults — это простое хранилище "ключ → значение".
/// Через App Group его могут читать и основное приложение, и все расширения.
enum StorageKeys {
    /// Выбранные родителем приложения/категории (FamilyActivitySelection в формате Data)
    static let selectedActivities = "familyguard.selectedActivities"
    
    /// Роль пользователя: "parent" или "child"
    static let userRole = "familyguard.userRole"
    
    /// Прошёл ли пользователь onboarding (первый запуск)
    static let hasCompletedOnboarding = "familyguard.hasCompletedOnboarding"
    
    /// Активен ли режим "Block Now" (мгновенная блокировка)
    static let isBlockNowActive = "familyguard.isBlockNowActive"
    static let blockNowSelection = "familyguard.blockNowSelection"
    
    /// Настройки лимитов (массив лимитов в формате Data)
    static let limitsConfiguration = "familyguard.limitsConfig"
    
    /// Настройки расписаний (массив расписаний в формате Data)
    static let schedulesConfiguration = "familyguard.schedulesConfig"
    
    /// Включена ли защита от действий ребёнка (denyAppRemoval и т.д.)
    static let childProtectionEnabled = "familyguard.childProtectionEnabled"

    /// Отключён ли ночной режим на эту ночь
    static let isBedtimeSuspendedTonight = "familyguard.isBedtimeSuspendedTonight"
    static let bedtimeSuspendedDate = "familyguard.bedtimeSuspendedDate"

    /// Снят ли дневной лимит на сегодня
    static let isDailyLimitSuspendedToday = "familyguard.isDailyLimitSuspendedToday"
    static let dailyLimitSuspendedDate = "familyguard.dailyLimitSuspendedDate"

    /// Был ли достигнут дневной лимит сегодня
    static let isDailyLimitReachedToday = "familyguard.isDailyLimitReachedToday"
    static let dailyLimitReachedDate = "familyguard.dailyLimitReachedDate"

    /// Время окончания бонусного времени
    static let bonusTimeExpiration = "familyguard.bonusTimeExpiration"

    /// Идентификаторы активных расписаний и сработавших лимитов
    static let activeScheduleIDs = "familyguard.activeScheduleIDs"
    static let reachedLimitIDs = "familyguard.reachedLimitIDs"
    static let reachedLimitIDsDate = "familyguard.reachedLimitIDsDate"

    /// Дополнительные настройки опекуна, задания и серия привычек
    static let parentalSettings = "familyguard.parentalSettings"
    static let choresList = "familyguard.choresList"
    static let choresSeeded = "familyguard.choresSeeded"
    static let habitStreak = "familyguard.habitStreak"
    static let selectedLanguage = "familyguard.selectedLanguage"

    /// Профили детей
    static let childProfiles = "familyguard.childProfiles"
    static let activeChildProfileID = "familyguard.activeChildProfileID"
}
