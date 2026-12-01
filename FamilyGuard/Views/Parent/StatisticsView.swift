// StatisticsView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран статистики и отчётов об использовании устройства.
//
// Показывает родителю:
// - Сколько времени ребёнок провёл в приложениях (через DeviceActivityReport)
// - Какие лимиты сейчас активны
// - Какие расписания сейчас активны
// - Доступны ли расширенные данные (EU DMA)
//
// О DeviceActivityReport:
//
// DeviceActivityReport — это специальный SwiftUI View от Apple,
// который рендерит данные об использовании устройства.
//
// ОСОБЕННОСТЬ: DeviceActivityReport работает ТОЛЬКО в специальном
// sandboxed extension (DeviceActivityReportExtension). Это расширение
// запускается Apple в изолированной песочнице (sandbox), и ТОЛЬКО
// оно имеет доступ к данным об использовании.
//
// Основное приложение НЕ МОЖЕТ напрямую читать данные об использовании.
// Оно может только ВСТРОИТЬ DeviceActivityReport в свой интерфейс,
// а рендеринг данных выполняет extension.
//
// В ЭТОМ ФАЙЛЕ мы показываем PLACEHOLDER (заглушку), потому что:
// 1. DeviceActivityReport требует настроенный extension target в Xcode
// 2. Extension должен быть правильно подписан
// 3. Работает только на реальном устройстве (не в симуляторе)
// 4. Требует авторизацию FamilyControls
//
// В реальном проекте здесь был бы:
//   DeviceActivityReport(.totalActivity, filter: filter)
// где filter определяет, за какой период и какие приложения показывать.

import SwiftUI
import FamilyControls

/// Экран статистики использования устройства.
///
/// Отображает:
/// - Отчёт об использовании (placeholder для DeviceActivityReport)
/// - Список активных лимитов
/// - Список активных расписаний
/// - Статус доступа к расширенным данным
struct StatisticsView: View {
    
    // MARK: - Environment Objects
    
    /// Сервис авторизации FamilyControls.
    ///
    /// Используется для проверки hasExtendedDataAccess — доступны ли
    /// расширенные данные об использовании (EU DMA).
    /// hasExtendedDataAccess = true только если authorizationStatus == .approvedWithDataAccess.
    @EnvironmentObject var familyControlsService: FamilyControlsService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    // MARK: - State Properties
    
    /// Массив активных лимитов, загруженных из AppGroupStorage.
    ///
    /// @State — SwiftUI владеет этим значением.
    /// Загружается при появлении экрана (.onAppear).
    @State private var limits: [AppLimit] = []
    
    /// Массив активных расписаний, загруженных из AppGroupStorage.
    @State private var schedules: [BlockSchedule] = []
    
    // MARK: - Body
    
    var body: some View {
        List {
                
                // ═══════════════════════════════════════════
                // СЕКЦИЯ 1: Отчёт о сегодняшнем использовании
                // ═══════════════════════════════════════════
                
                Section {
                    /// Карточка-заглушка для DeviceActivityReport.
                    ///
                    /// В РЕАЛЬНОМ ПРОЕКТЕ здесь был бы:
                    ///
                    ///   DeviceActivityReport(.totalActivity, filter: DeviceActivityFilter())
                    ///
                    /// DeviceActivityReport — это специальный SwiftUI View, который:
                    /// 1. Автоматически загружает данные об использовании из Apple
                    /// 2. Передаёт их в DeviceActivityReportExtension
                    /// 3. Extension рендерит красивый отчёт (графики, списки)
                    /// 4. Результат встраивается обратно в наш интерфейс
                    ///
                    /// Это работает через РАСШИРЕНИЕ (extension), а не напрямую.
                    /// Extension должен быть создан как отдельный target в Xcode.
                    ///
                    /// Мы не можем использовать DeviceActivityReport здесь, потому что:
                    /// - Требуется настроенный DeviceActivityReportExtension target
                    /// - Требуется реальное устройство (не симулятор)
                    /// - Требуется подпись и entitlements от Apple
                    ///
                    /// Поэтому показываем информативную заглушку.
                    VStack(spacing: 12) {
                        /// Иконка "chart.bar.doc.horizontal" — символ отчёта/статистики.
                        Image(systemName: "chart.bar.doc.horizontal")
                            .font(.system(size: 36))
                            .foregroundStyle(.blue)
                        
                        /// Заголовок карточки.
                        Text(localizationManager.tr("Отчёт экранного времени", "Screen Time Report"))
                            .font(.headline)
                        
                        /// Пояснительный текст — объясняет, что здесь будет
                        /// DeviceActivityReport на реальном устройстве.
                        Text(localizationManager.tr(
                            "Здесь отображается отчёт DeviceActivityReport на реальном устройстве с авторизацией Family Controls.",
                            "This view will display the DeviceActivityReport extension when running on a real device with Family Controls authorization."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        
                        /// Дополнительная информация с иконкой "info".
                        HStack(spacing: 6) {
                            /// SF Symbol "info.circle" — иконка информации.
                            Image(systemName: "info.circle")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                            
                            Text(localizationManager.tr(
                                "DeviceActivityReport формирует отчёт в изолированном расширении",
                                "DeviceActivityReport renders usage data in a sandboxed extension"
                            ))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                } header: {
                    /// Заголовок секции — "Today's Activity".
                    Text(localizationManager.tr("Активность сегодня", "Today's Activity"))
                }
                
                // ═══════════════════════════════════════════
                // СЕКЦИЯ 2: Активные лимиты
                // ═══════════════════════════════════════════
                
                Section {
                    /// Проверяем, есть ли лимиты.
                    /// Если массив пуст — показываем сообщение "No active limits".
                    if limits.isEmpty {
                        /// ContentUnavailableView — стандартный SwiftUI элемент
                        /// для пустых состояний (доступен с iOS 17+).
                        /// Мы используем простой текст для совместимости.
                        HStack {
                            Image(systemName: "clock.badge.xmark")
                                .foregroundStyle(.secondary)
                            Text(localizationManager.tr("Нет активных лимитов", "No active limits"))
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    } else {
                        /// ForEach перебирает все лимиты.
                        /// AppLimit уже Identifiable (имеет свойство id: UUID),
                        /// поэтому не нужно указывать id: \.self.
                        ForEach(limits) { limit in
                            /// HStack — горизонтальный контейнер для одного лимита.
                            HStack {
                                /// Иконка таймера.
                                Image(systemName: "hourglass")
                                    .foregroundStyle(.orange)
                                
                                /// VStack для названия и формата лимита.
                                VStack(alignment: .leading, spacing: 2) {
                                    /// Название лимита (например: "Social Media").
                                    Text(limit.name)
                                        .font(.body)
                                    
                                    /// Форматированный лимит (например: "1h 30m").
                                    /// formattedLimit — computed property из модели AppLimit.
                                    Text(limit.formattedLimit)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                
                                Spacer()
                                
                                /// Индикатор статуса: включён/выключен.
                                ///
                                /// Если isEnabled = true, показываем зелёный кружок
                                /// с галочкой. Если false — серый кружок с крестиком.
                                if limit.isEnabled {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                } else {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.gray)
                                }
                            }
                        }
                    }
                } header: {
                    Text(localizationManager.tr("Активные лимиты", "Active Limits"))
                }
                
                // ═══════════════════════════════════════════
                // СЕКЦИЯ 3: Активные расписания
                // ═══════════════════════════════════════════
                
                Section {
                    /// Аналогично лимитам — показываем расписания или пустое сообщение.
                    if schedules.isEmpty {
                        HStack {
                            Image(systemName: "calendar.badge.exclamationmark")
                                .foregroundStyle(.secondary)
                            Text(localizationManager.tr("Нет активных расписаний", "No active schedules"))
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    } else {
                        ForEach(schedules) { schedule in
                            let isEffectivelyEnabled = schedule.isEnabled && !schedule.isExpiredOneTime()
                            HStack {
                                /// Иконка календаря с часами.
                                Image(systemName: "calendar.circle")
                                    .foregroundStyle(isEffectivelyEnabled ? .purple : .secondary)
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    /// Название расписания (например: "Bedtime").
                                    Text(schedule.name)
                                        .font(.body)
                                        .foregroundStyle(isEffectivelyEnabled ? .primary : .secondary)
                                    
                                    /// Форматированный диапазон времени (например: "22:00 — 07:00").
                                    /// formattedTimeRange — computed property из модели BlockSchedule.
                                    HStack(spacing: 6) {
                                        Text(schedule.formattedTimeRange)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if !schedule.repeats {
                                            Text(schedule.isExpiredOneTime() && !schedule.isEnabled
                                                 ? localizationManager.tr("• Однократно (завершено)", "• One-time (completed)")
                                                 : localizationManager.tr("• Однократно", "• One-time"))
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                                
                                Spacer()
                                
                                /// Индикатор статуса расписания.
                                if isEffectivelyEnabled {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                } else {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.gray)
                                }
                            }
                        }
                    }
                } header: {
                    Text(localizationManager.tr("Активные расписания", "Active Schedules"))
                }
                
                // ═══════════════════════════════════════════
                // СЕКЦИЯ 4: Доступ к данным
                // ═══════════════════════════════════════════
                
                Section {
                    /// Проверяем, есть ли расширенный доступ к данным.
                    ///
                    /// hasExtendedDataAccess = true означает:
                    /// - authorizationStatus == .approvedWithDataAccess
                    /// - Устройство находится в стране ЕС (EU)
                    /// - Apple предоставляет доступ к детальным данным
                    ///   об использовании (конкретные приложения, время и т.д.)
                    ///
                    /// Это связано с Digital Markets Act (DMA) Евросоюза,
                    /// который обязывает Apple предоставлять расширенный
                    /// доступ к данным об использовании.
                    ///
                    /// За пределами ЕС доступ ограничен — приложения получают
                    /// только зашифрованные токены, без реальных bundle ID и названий.
                    if familyControlsService.hasExtendedDataAccess {
                        /// Карточка "Расширенные данные доступны".
                        HStack(spacing: 12) {
                            /// Иконка "checkmark.seal.fill" — печать с галочкой.
                            /// Визуально подчёркивает "подтверждённый" статус.
                            Image(systemName: "checkmark.seal.fill")
                                .font(.title2)
                                .foregroundStyle(.green)
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(localizationManager.tr("Расширенные данные доступны", "Extended Data Available"))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                
                                /// Пояснение, что расширенные данные доступны
                                /// благодаря EU DMA.
                                Text(localizationManager.tr("Расширенные данные доступны (EU)", "Extended data available (EU)"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        /// Карточка "Расширенные данные недоступны".
                        HStack(spacing: 12) {
                            /// Иконка "info.circle.fill" — информационная.
                            Image(systemName: "info.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.blue)
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(localizationManager.tr("Стандартный доступ к данным", "Standard Data Access"))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                
                                /// Пояснение, что детальные данные недоступны.
                                Text(localizationManager.tr(
                                    "Детальные данные об использовании недоступны на этом устройстве или в этом регионе.",
                                    "Detailed usage data is unavailable on this device or region."
                                ))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text(localizationManager.tr("Доступ к данным", "Data Access"))
                }
            }
            
            /// .navigationTitle — заголовок экрана "Statistics".
            .navigationTitle(localizationManager.tr("Статистика", "Statistics"))
            
            /// .onAppear — загружаем данные при появлении экрана.
            ///
            /// Мы загружаем лимиты и расписания из AppGroupStorage каждый раз,
            /// когда экран появляется (а не один раз при создании).
            /// Это гарантирует, что данные всегда актуальны —
            /// если пользователь создал новый лимит на другом экране,
            /// мы увидим его здесь.
            .onAppear {
                loadData()
            }
    }
    
    // MARK: - Data Loading
    
    /// Загружает лимиты и расписания из общего хранилища (App Group).
    ///
    /// AppGroupStorage.shared — singleton, доступный из любого места.
    /// loadLimits() возвращает [AppLimit] — массив всех сохранённых лимитов.
    /// loadSchedules() возвращает [BlockSchedule] — массив всех расписаний.
    ///
    /// Если данных нет — возвращаются пустые массивы.
    @MainActor
    private func loadData() {
        ManagedSettingsService.shared.syncDailyLimitStoreAfterRuleChange()
        ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
        limits = AppGroupStorage.shared.loadLimits()
        schedules = AppGroupStorage.shared.loadSchedules()
    }
}
