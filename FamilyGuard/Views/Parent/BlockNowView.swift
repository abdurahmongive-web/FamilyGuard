// BlockNowView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран мгновенной блокировки приложений — "Block Now".
//
// Это самая быстрая функция приложения. Родитель нажимает ОДНУ кнопку,
// и выбранные приложения МГНОВЕННО блокируются на устройстве ребёнка.
//
// Не нужно настраивать расписание или лимит — просто "Заблокировать СЕЙЧАС".
//
// СЦЕНАРИЙ ИСПОЛЬЗОВАНИЯ:
//   Ситуация: ребёнок играет в Fortnite уже 3 часа подряд.
//   Родитель открывает FamilyGuard → "Block Now" → выбирает Fortnite →
//   нажимает красную кнопку "Block Now" → Fortnite мгновенно блокируется.
//   Поверх Fortnite появляется экран-щит (shield) с сообщением о блокировке.
//
// ДВА СОСТОЯНИЯ ЭКРАНА:
//
// 1. НЕ ЗАБЛОКИРОВАНО (isBlockNowActive = false):
//    - Кнопка выбора приложений (FamilyActivityPicker)
//    - Список выбранных приложений (Label(token))
//    - Большая красная кнопка "Block Now"
//
// 2. ЗАБЛОКИРОВАНО (isBlockNowActive = true):
//    - Иконка предупреждения ⚠️
//    - Текст "Apps are currently blocked"
//    - Зелёная кнопка "Unblock"
//
// КАК РАБОТАЕТ БЛОКИРОВКА:
//
//   "Block Now" → ManagedSettingsService.blockNow(selection:)
//     → blockNowStore.shield.applications = [токены]
//       → iOS мгновенно показывает экран блокировки поверх приложений
//
//   "Unblock" → ManagedSettingsService.unblock()
//     → blockNowStore.clearAllSettings()
//       → iOS мгновенно убирает экраны блокировки
//
// ВАЖНО: Мгновенная блокировка использует ОТДЕЛЬНОЕ хранилище (blockNowStore).
// Это значит, что "Unblock" НЕ снимет блокировки от расписаний или лимитов.
// Каждый тип ограничения работает независимо.

import SwiftUI
import FamilyControls

/// Экран мгновенной блокировки приложений.
///
/// Показывает два разных интерфейса в зависимости от состояния:
/// - Не заблокировано → интерфейс выбора приложений + кнопка блокировки
/// - Заблокировано → информация о блокировке + кнопка разблокировки
struct BlockNowView: View {
    
    // MARK: - Environment Objects
    
    /// Сервис управления ограничениями (ManagedSettings).
    ///
    /// Через него мы ПРИМЕНЯЕМ и СНИМАЕМ блокировку.
    /// Содержит свойство isBlockNowActive (Bool), которое определяет,
    /// какой интерфейс показывать (заблокировано / не заблокировано).
    ///
    /// @EnvironmentObject — объект передаётся через иерархию View.
    /// Обязательно должен быть установлен в родительском View через
    /// .environmentObject(ManagedSettingsService.shared).
    @EnvironmentObject var managedSettingsService: ManagedSettingsService
    
    /// Сервис авторизации FamilyControls.
    ///
    /// Используется для загрузки ранее сохранённого выбора приложений.
    /// При первом открытии экрана мы берём activitySelection из этого
    /// сервиса, чтобы пользователю не пришлось выбирать приложения заново.
    @EnvironmentObject var familyControlsService: FamilyControlsService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    // MARK: - State Properties
    
    /// Выбранные приложения и категории для блокировки.
    ///
    /// Инициализируется из familyControlsService.activitySelection
    /// при появлении экрана (.onAppear). Это значит, что если родитель
    /// ранее выбирал приложения (например, в LimitEditorView),
    /// тот же выбор появится здесь.
    ///
    /// FamilyActivitySelection содержит:
    /// - applicationTokens: Set<ApplicationToken> — токены приложений
    /// - categoryTokens: Set<ActivityCategoryToken> — токены категорий
    /// - webDomainTokens: Set<WebDomainToken> — токены веб-доменов
    @State var selection = FamilyActivitySelection()
    
    /// Флаг показа FamilyActivityPicker.
    ///
    /// Когда true — открывается системный пикер Apple для выбора приложений.
    /// Пикер показывается как sheet (модальный экран поверх текущего).
    @State private var isPickerPresented: Bool = false
    @State private var showProtectionUnavailableAlert: Bool = false
    
    // MARK: - Body
    
    var body: some View {
        
        /// ScrollView — прокручиваемый контейнер.
        /// Нужен, если содержимое не помещается на экране
        /// (например, выбрано много приложений и список длинный).
        ScrollView {
            
            /// VStack — вертикальный контейнер.
            /// spacing: 24 — расстояние между элементами (24 пункта).
            VStack(spacing: 24) {
                
                // ─── Условное отображение в зависимости от состояния ───
                
                /// if/else — показываем РАЗНЫЙ интерфейс в зависимости от того,
                /// активна ли блокировка. managedSettingsService.isBlockNowActive
                /// — это @Published свойство, поэтому SwiftUI автоматически
                /// перерисовывает View при его изменении.
                if managedSettingsService.isBlockNowActive {
                    
                    // ═══════════════════════════════════════════
                    // СОСТОЯНИЕ: ЗАБЛОКИРОВАНО
                    // ═══════════════════════════════════════════
                    
                    blockedStateView
                    
                } else {
                    
                    // ═══════════════════════════════════════════
                    // СОСТОЯНИЕ: НЕ ЗАБЛОКИРОВАНО
                    // ═══════════════════════════════════════════
                    
                    unblockedStateView
                }
            }
            .padding()
        }
        
        /// .onAppear — вызывается, когда View появляется на экране.
        /// Загружаем ранее сохранённый выбор приложений из сервиса.
        .onAppear {
            selection = familyControlsService.activitySelection
        }
        
        /// .familyActivityPicker — системный модификатор Apple.
        ///
        /// Показывает СИСТЕМНЫЙ пикер для выбора приложений.
        /// Мы не можем изменить его внешний вид — Apple контролирует его.
        ///
        /// isPresented: $isPickerPresented — привязка к флагу показа.
        /// selection: $selection — привязка к FamilyActivitySelection.
        ///
        /// Когда пользователь выбирает приложения и нажимает "Done":
        /// - selection обновляется с новыми токенами
        /// - isPickerPresented автоматически становится false
        /// - SwiftUI перерисовывает View, показывая выбранные приложения
        .familyActivityPicker(
            isPresented: $isPickerPresented,
            selection: $selection
        )
        
        /// .navigationTitle — заголовок экрана в navigation bar.
        .navigationTitle(localizationManager.tr("Мгновенная блокировка", "Block Now"))
        .alert(localizationManager.tr("Защита недоступна", "Protection unavailable"), isPresented: $showProtectionUnavailableAlert) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(localizationManager.tr(
                "Проверьте разрешение Screen Time, подпись приложения и доступ к App Groups.",
                "Check Screen Time authorization, app signing, and App Groups access."
            ))
        }
    }
    
    // MARK: - Unblocked State View (Экран "Не заблокировано")
    
    /// Интерфейс, когда блокировка НЕ активна.
    ///
    /// Показывает:
    /// 1. Описание функции
    /// 2. Кнопку выбора приложений
    /// 3. Список выбранных приложений (Label(token))
    /// 4. Большую красную кнопку "Block Now"
    @MainActor
    @ViewBuilder
    private var unblockedStateView: some View {
        
        // ─── Описание функции ───
        
        /// VStack для группировки заголовка и описания.
        VStack(spacing: 12) {
            /// Иконка молнии в круге — символ "мгновенного" действия.
            /// SF Symbol "bolt.shield.fill" — щит с молнией.
            Image(systemName: "bolt.shield.fill")
                .font(.system(size: 48))
                .foregroundStyle(.red)
            
            /// Заголовок секции.
            Text(localizationManager.tr("Заблокировать сейчас", "Block Now"))
                .font(.title2)
                .fontWeight(.bold)
            
            /// Описание функции. Объясняет родителю, что эта кнопка
            /// мгновенно заблокирует выбранные приложения.
            Text(localizationManager.tr(
                "Мгновенно ограничить выбранные приложения и категории",
                "Immediately restrict selected apps and categories"
            ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
        
        // ─── Карточка выбора приложений ───
        
        /// Карточка с кнопкой выбора и списком выбранных приложений.
        VStack(alignment: .leading, spacing: 16) {
            
            /// Кнопка открытия FamilyActivityPicker.
            Button {
                isPickerPresented = true
            } label: {
                HStack {
                    /// Иконка "plus.app.fill" — системная иконка Apple
                    /// для добавления приложения.
                    Label(localizationManager.tr("Выбрать приложения и категории", "Select Apps & Categories"), systemImage: "plus.app.fill")
                        .font(.headline)
                    
                    Spacer()
                    
                    /// Стрелка "chevron.right" — указывает, что кнопка
                    /// откроет новый экран (пикер).
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .background(
                    /// RoundedRectangle — прямоугольник со скруглёнными углами.
                    /// .fill(.blue.opacity(0.1)) — полупрозрачный синий фон.
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.blue.opacity(0.1))
                )
            }
            .buttonStyle(.plain)
            
            // ─── Список выбранных приложений ───
            
            /// Показываем выбранные приложения, только если они есть.
            if !selection.applicationTokens.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    /// Подзаголовок "Selected Applications" серым мелким шрифтом.
                    Text(localizationManager.tr("Выбранные приложения", "Selected Applications"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    
                    /// Перебираем все токены приложений.
                    ForEach(Array(selection.applicationTokens), id: \.self) { token in
                        HStack {
                            /// Label(token) — SwiftUI автоматически рисует
                            /// иконку и название приложения из токена.
                            Label(token)
                                .font(.callout)
                            
                            Spacer()
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding()
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(.secondarySystemBackground))
                )
            }
            
            // ─── Список выбранных категорий ───
            
            /// Аналогично приложениям, но для категорий.
            if !selection.categoryTokens.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localizationManager.tr("Выбранные категории", "Selected Categories"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    
                    ForEach(Array(selection.categoryTokens), id: \.self) { token in
                        HStack {
                            /// Label(token) для категории показывает
                            /// иконку категории и её название.
                            Label(token)
                                .font(.callout)
                            
                            Spacer()
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding()
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(.secondarySystemBackground))
                )
            }
            
            // ─── Список выбранных веб-доменов ───
            
            if !selection.webDomainTokens.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localizationManager.tr("Выбранные сайты", "Selected Web Domains"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    
                    ForEach(Array(selection.webDomainTokens), id: \.self) { token in
                        HStack {
                            Label(token)
                                .font(.callout)
                            
                            Spacer()
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding()
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(.secondarySystemBackground))
                )
            }
        }
        
        // ─── Большая красная кнопка "Block Now" ───
        
        /// Кнопка, которая МГНОВЕННО блокирует выбранные приложения.
        ///
        /// При нажатии вызывает managedSettingsService.blockNow(selection:),
        /// который записывает токены в ManagedSettingsStore.shield.
        /// iOS мгновенно показывает экран блокировки (shield) на этих приложениях.
        Button {
            /// Вызываем метод мгновенной блокировки.
            /// Внутри он:
            /// 1. Записывает токены в blockNowStore.shield.applications
            /// 2. Записывает категории в blockNowStore.shield.applicationCategories
            /// 3. Устанавливает isBlockNowActive = true
            /// 4. Сохраняет статус в AppGroupStorage
            if !managedSettingsService.blockNow(selection: selection) {
                showProtectionUnavailableAlert = true
            }
        } label: {
            HStack {
                Spacer()
                
                /// Label с иконкой "lock.fill" (замок) и текстом "Block Now".
                Label(localizationManager.tr("Заблокировать сейчас", "Block Now"), systemImage: "lock.fill")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                
                Spacer()
            }
            .padding()
            .background(
                /// Красный фон с gradient — визуально подчёркивает
                /// "опасность" / "серьёзность" действия.
                RoundedRectangle(cornerRadius: 16)
                    .fill(.red.gradient)
            )
        }
        /// Кнопка неактивна, если ничего не выбрано.
        /// Нет смысла блокировать пустой список — ничего не произойдёт.
        .disabled(!hasSelection)
        /// Уменьшаем прозрачность, когда кнопка неактивна,
        /// чтобы визуально показать, что она disabled.
        .opacity(hasSelection ? 1.0 : 0.5)
        .buttonStyle(.plain)
    }

    private var hasSelection: Bool {
        !selection.applicationTokens.isEmpty ||
        !selection.categoryTokens.isEmpty ||
        !selection.webDomainTokens.isEmpty
    }
    
    // MARK: - Blocked State View (Экран "Заблокировано")
    
    /// Интерфейс, когда блокировка АКТИВНА.
    ///
    /// Показывает:
    /// 1. Предупреждающую иконку
    /// 2. Текст "Apps are currently blocked"
    /// 3. Зелёную кнопку "Unblock"
    @MainActor
    @ViewBuilder
    private var blockedStateView: some View {
        
        /// Карточка с информацией о текущей блокировке.
        VStack(spacing: 20) {
            
            // ─── Предупреждающая иконка ───
            
            /// SF Symbol "exclamationmark.triangle.fill" — жёлтый треугольник
            /// с восклицательным знаком. Стандартная иконка предупреждения в iOS.
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.orange)
                .padding(.top, 20)
            
            // ─── Текст статуса ───
            
            /// Заголовок "Currently Blocked" — сообщает, что блокировка активна.
            Text(localizationManager.tr("Сейчас заблокировано", "Currently Blocked"))
                .font(.title2)
                .fontWeight(.bold)
            
            /// Пояснительный текст.
            Text(localizationManager.tr("Приложения сейчас заблокированы", "Apps are currently blocked"))
                .font(.body)
                .foregroundStyle(.secondary)
            
            /// Дополнительное пояснение — объясняет, что произойдёт
            /// при нажатии "Unblock".
            Text(localizationManager.tr(
                "Нажмите кнопку ниже, чтобы снять мгновенную блокировку. Расписания и дневные лимиты останутся активными.",
                "Tap the button below to remove the instant block. Note: scheduled restrictions and daily limits will remain active."
            ))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            
            // ─── Зелёная кнопка "Unblock" ───
            
            /// Кнопка разблокировки.
            ///
            /// При нажатии вызывает managedSettingsService.unblock(),
            /// который:
            /// 1. Очищает blockNowStore (clearAllSettings)
            /// 2. Устанавливает isBlockNowActive = false
            /// 3. Сохраняет статус в AppGroupStorage
            ///
            /// iOS мгновенно убирает экраны блокировки (shield) с приложений.
            ///
            /// ВАЖНО: Снимается ТОЛЬКО мгновенная блокировка.
            /// Ограничения от расписаний и лимитов остаются!
            Button {
                managedSettingsService.unblock()
            } label: {
                HStack {
                    Spacer()
                    
                    /// Label с иконкой "lock.open.fill" (открытый замок).
                    Label(localizationManager.tr("Разблокировать", "Unblock"), systemImage: "lock.open.fill")
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                    
                    Spacer()
                }
                .padding()
                .background(
                    /// Зелёный фон — визуально противоположен красному "Block Now".
                    /// Зелёный = "безопасно", "разблокировать".
                    RoundedRectangle(cornerRadius: 16)
                        .fill(.green.gradient)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .padding()
        .background(
            /// Карточка с фоном secondarySystemBackground.
            /// В Light Mode — светло-серый фон.
            /// В Dark Mode — тёмно-серый фон.
            /// Автоматически адаптируется к текущей теме.
            RoundedRectangle(cornerRadius: 20)
                .fill(Color(.secondarySystemBackground))
        )
    }
}
