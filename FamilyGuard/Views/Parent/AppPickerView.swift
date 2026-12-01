// AppPickerView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Этот экран оборачивает системный FamilyActivityPicker от Apple.
//
// FamilyActivityPicker — это СИСТЕМНЫЙ компонент Apple, который показывает
// пользователю список ВСЕХ установленных приложений и категорий на устройстве.
// Родитель может выбрать, какие приложения/категории ограничивать.
//
// ВАЖНО: Мы НЕ можем создать свой собственный пикер приложений!
// Apple запрещает доступ к списку установленных приложений из соображений
// конфиденциальности. Единственный способ — использовать FamilyActivityPicker,
// который Apple предоставляет в фреймворке FamilyControls.
//
// Пикер возвращает "токены" — зашифрованные идентификаторы приложений.
// Мы НЕ знаем настоящие bundle ID или названия приложений.
// Но мы можем передать токен в Label(token), и Apple покажет
// иконку и название приложения (без раскрытия bundle ID нам).
//
// КАК РАБОТАЕТ ЭТОТ ЭКРАН:
//
//   ┌──────────────────────────────────────────┐
//   │          Select Apps & Categories         │  ← Кнопка
//   │            [Apps: 3] [Categories: 2]      │  ← Бейджи с количеством
//   ├──────────────────────────────────────────┤
//   │  Selected Applications:                   │
//   │    📱 YouTube                              │  ← Label(token) — Apple
//   │    📱 TikTok                               │    сама рисует иконку
//   │    📱 Instagram                            │    и название
//   │                                            │
//   │  Selected Categories:                      │
//   │    📂 Social Networking                     │
//   │    📂 Entertainment                         │
//   │                                            │
//   │  Selected Web Domains:                     │
//   │    🌐 youtube.com                           │
//   └──────────────────────────────────────────┘
//
// АРХИТЕКТУРА:
// - Получает @Binding var selection от родительского View
// - При изменении selection вызывает familyControlsService.updateSelection()
//   чтобы сохранить выбор в App Group (доступно для расширений)
// - Использует модификатор .familyActivityPicker(isPresented:selection:)
//   для показа системного пикера Apple

import SwiftUI
import FamilyControls

/// Экран выбора приложений и категорий для ограничения.
///
/// Этот View оборачивает системный FamilyActivityPicker от Apple
/// и отображает результат выбора (выбранные приложения, категории, веб-домены).
///
/// Использование:
/// ```swift
/// @State var selection = FamilyActivitySelection()
/// AppPickerView(selection: $selection)
///     .environmentObject(FamilyControlsService.shared)
/// ```
struct AppPickerView: View {
    
    // MARK: - Properties (Свойства)
    
    /// Двухсторонняя привязка к выбору приложений/категорий.
    ///
    /// @Binding означает, что этот View НЕ владеет данными.
    /// Данные хранятся в родительском View, а этот View может их читать и изменять.
    ///
    /// Когда родитель выбирает приложения в FamilyActivityPicker,
    /// Apple автоматически обновляет этот selection.
    /// Затем мы сохраняем его в AppGroupStorage через FamilyControlsService.
    @Binding var selection: FamilyActivitySelection
    
    /// Флаг отображения системного FamilyActivityPicker.
    ///
    /// @State означает, что это ЛОКАЛЬНОЕ состояние этого View.
    /// Когда pickerIsPresented = true, iOS показывает системный экран выбора.
    /// Когда пользователь закрывает пикер, Apple устанавливает обратно false.
    @State private var pickerIsPresented: Bool = false
    
    /// Ссылка на сервис FamilyControls, внедрённый через @EnvironmentObject.
    ///
    /// @EnvironmentObject — это способ внедрения зависимостей (Dependency Injection)
    /// в SwiftUI. Родительский View (или App) должен предоставить этот объект
    /// через модификатор .environmentObject(FamilyControlsService.shared).
    ///
    /// Если объект не предоставлен — приложение упадёт с ошибкой.
    /// Это осознанный выбор Apple: лучше упасть рано, чем работать неправильно.
    @EnvironmentObject var familyControlsService: FamilyControlsService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    // MARK: - Computed Properties (Вычисляемые свойства)
    
    /// Общее количество выбранных элементов (приложения + категории + домены).
    ///
    /// Используется для отображения суммарного бейджа.
    /// Например: "Total: 7 items selected"
    private var totalSelectedCount: Int {
        selection.applicationTokens.count +
        selection.categoryTokens.count +
        selection.webDomainTokens.count
    }
    
    /// Есть ли хоть один выбранный элемент.
    ///
    /// Используется для условного отображения секций.
    /// Если ничего не выбрано — показываем empty state (пустое состояние).
    private var hasAnySelection: Bool {
        totalSelectedCount > 0
    }
    
    // MARK: - Body (Основной интерфейс)
    
    var body: some View {
        
        // VStack — вертикальный стек, располагает дочерние элементы сверху вниз.
        // spacing: 16 — расстояние между элементами в поинтах (points).
        // Points — это логические единицы в iOS; 1 point = 2 пикселя на Retina дисплее.
        VStack(spacing: 16) {
            
            // ────────────────────────────────────────────
            // СЕКЦИЯ 1: Кнопка открытия пикера
            // ────────────────────────────────────────────
            
            pickerButton
            
            // ────────────────────────────────────────────
            // СЕКЦИЯ 2: Бейджи с количеством выбранных элементов
            // ────────────────────────────────────────────
            
            // Показываем бейджи только если есть хотя бы один выбранный элемент.
            // В SwiftUI конструкция "if условие { View }" работает как conditional rendering
            // в React — View появляется/исчезает с анимацией.
            if hasAnySelection {
                countBadgesSection
            }
            
            // ────────────────────────────────────────────
            // СЕКЦИЯ 3: Списки выбранных элементов
            // ────────────────────────────────────────────
            
            // ScrollView — прокручиваемый контейнер.
            // Нужен, потому что пользователь может выбрать МНОГО приложений,
            // и они не поместятся на экране. ScrollView добавляет скроллинг.
            ScrollView {
                
                // LazyVStack — ленивый вертикальный стек.
                // "Ленивый" означает, что элементы создаются только когда
                // они видны на экране. Для длинных списков это экономит память.
                // alignment: .leading — элементы выравниваются по левому краю.
                LazyVStack(alignment: .leading, spacing: 12) {
                    
                    // Отображаем секции только если есть выбранные элементы
                    if hasAnySelection {
                        
                        // Секция выбранных приложений
                        selectedApplicationsSection
                        
                        // Секция выбранных категорий
                        selectedCategoriesSection
                        
                        // Секция выбранных веб-доменов
                        selectedWebDomainsSection
                        
                    } else {
                        
                        // Empty state — состояние, когда ничего не выбрано.
                        // Хороший UX требует показывать подсказку, что делать.
                        emptyStateView
                    }
                }
                // padding(.horizontal) добавляет горизонтальные отступы слева и справа.
                // Apple рекомендует 16 поинтов, но SwiftUI подставляет
                // платформенный стандарт автоматически.
                .padding(.horizontal)
            }
        }
        // ────────────────────────────────────────────
        // МОДИФИКАТОР: FamilyActivityPicker
        // ────────────────────────────────────────────
        //
        // Это КЛЮЧЕВОЙ модификатор от Apple.
        // Когда pickerIsPresented = true, iOS показывает системный экран
        // со списком всех приложений. Пользователь выбирает нужные,
        // нажимает "Done", и Apple заполняет selection новыми токенами.
        //
        // Мы НЕ можем настроить внешний вид этого экрана — это системный UI.
        // Мы можем только контролировать, когда он показывается (isPresented)
        // и куда сохраняется результат (selection).
        .familyActivityPicker(
            isPresented: $pickerIsPresented,
            selection: $selection
        )
        // Синхронизируем выбор и studyFocusStore только после закрытия системного пикера,
        // чтобы промежуточное снятие всех галочек при смене приложений не отключало Study Focus.
        .onChange(of: pickerIsPresented) { isPresented in
            if !isPresented {
                familyControlsService.updateSelection(selection)
            }
        }
    }
    
    // MARK: - Subviews (Подвиды — отдельные части интерфейса)
    
    /// Кнопка для открытия системного FamilyActivityPicker.
    ///
    /// При нажатии устанавливает pickerIsPresented = true,
    /// что триггерит модификатор .familyActivityPicker и открывает системный UI.
    ///
    /// Дизайн: крупная кнопка с иконкой и текстом, с закруглёнными углами.
    @MainActor
    private var pickerButton: some View {
        
        // Button — базовый компонент кнопки в SwiftUI.
        // Первый аргумент (action) — что делать при нажатии.
        // Второй аргумент (label) — как кнопка выглядит.
        Button {
            // При нажатии устанавливаем флаг = true.
            // SwiftUI заметит изменение @State и вызовет
            // .familyActivityPicker(isPresented: $pickerIsPresented, ...)
            // который покажет системный экран выбора приложений.
            pickerIsPresented = true
        } label: {
            // HStack — горизонтальный стек.
            // Располагает иконку и текст в одну строку.
            HStack(spacing: 12) {
                
                // Image(systemName:) — SF Symbol (системная иконка Apple).
                // "apps.iphone" — иконка телефона с приложениями.
                // SF Symbols — это бесплатная библиотека из 5000+ иконок от Apple.
                // Они адаптируются к размеру текста, теме (light/dark) и accessibility.
                Image(systemName: "apps.iphone")
                    // .font(.title2) — размер иконки соответствует заголовку 2-го уровня.
                    // SF Symbols масштабируются как текст — это главное преимущество.
                    .font(.title2)
                
                // VStack с выравниванием по левому краю для текста кнопки.
                VStack(alignment: .leading, spacing: 2) {
                    
                    // Основной текст кнопки — что делает кнопка.
                    Text(localizationManager.tr("Выбрать приложения и категории", "Select Apps & Categories"))
                        // .fontWeight(.semibold) — полужирный шрифт.
                        // Apple использует полужирный для кнопок действия (action buttons).
                        .fontWeight(.semibold)
                    
                    // Подпись под основным текстом — сколько элементов выбрано.
                    // Помогает пользователю понять текущее состояние без открытия пикера.
                    Text(localizationManager.tr("Выбрано: \(totalSelectedCount)", "\(totalSelectedCount) items selected"))
                        // .font(.caption) — маленький шрифт для подписей.
                        // В iOS caption = 12pt, что хорошо читается, но не отвлекает.
                        .font(.caption)
                        // .foregroundStyle(.secondary) — вторичный цвет текста.
                        // В Light Mode = серый, в Dark Mode = светло-серый.
                        // Apple рекомендует использовать .secondary для подписей.
                        .foregroundStyle(.secondary)
                }
                
                // Spacer() — «распорка», которая занимает всё доступное пространство.
                // Она толкает иконку и текст влево, а стрелку — вправо.
                // Без Spacer все элементы были бы по центру.
                Spacer()
                
                // Иконка-стрелка справа — подсказка, что кнопка открывает новый экран.
                // Это стандартный UX-паттерн в iOS (disclosure indicator).
                Image(systemName: "chevron.right")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            // Горизонтальные и вертикальные внутренние отступы кнопки.
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            // Фон кнопки — системный цвет, который адаптируется к Light/Dark Mode.
            // Color(.secondarySystemGroupedBackground):
            //   Light Mode → светло-серый
            //   Dark Mode → тёмно-серый
            // Это стандартный фон для карточек в iOS.
            .background(Color(.secondarySystemGroupedBackground))
            // .clipShape(RoundedRectangle(...)) — обрезает фон по закруглённым углам.
            // cornerRadius: 12 — радиус скругления 12 поинтов.
            // style: .continuous — "squircle" (суперэллипс) — фирменный стиль Apple,
            // более гладкое скругление, чем обычное (circular).
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        // .buttonStyle(.plain) — убирает стандартное синее выделение кнопки.
        // Мы сами контролируем внешний вид через label.
        .buttonStyle(.plain)
        .padding(.horizontal)
    }
    
    /// Секция с бейджами количества выбранных элементов.
    ///
    /// Показывает три горизонтальных бейджа:
    /// - 📱 Apps: N — количество выбранных приложений
    /// - 📂 Categories: N — количество выбранных категорий
    /// - 🌐 Web: N — количество выбранных веб-доменов
    ///
    /// Бейджи помогают пользователю быстро оценить масштаб выбора
    /// без необходимости скроллить весь список.
    @MainActor
    private var countBadgesSection: some View {
        
        // HStack — горизонтальный стек для бейджей.
        // spacing: 8 — расстояние между бейджами.
        HStack(spacing: 8) {
            
            // Бейдж для приложений (applications).
            // SF Symbol "app.fill" — иконка приложения (квадратик с закруглёнными углами).
            // .blue — синий цвет — стандартный для приложений в iOS.
            countBadge(
                icon: "app.fill",
                label: localizationManager.tr("Прилож.", "Apps"),
                count: selection.applicationTokens.count,
                color: .blue
            )
            
            // Бейдж для категорий (categories).
            // SF Symbol "square.grid.2x2.fill" — сетка из 4 квадратиков.
            // .purple — фиолетовый цвет — для визуального разделения от приложений.
            countBadge(
                icon: "square.grid.2x2.fill",
                label: localizationManager.tr("Категор.", "Categories"),
                count: selection.categoryTokens.count,
                color: .purple
            )
            
            // Бейдж для веб-доменов (web domains).
            // SF Symbol "globe" — глобус, стандартная иконка для веба.
            // .green — зелёный цвет — для визуального разделения.
            countBadge(
                icon: "globe",
                label: localizationManager.tr("Сайты", "Web"),
                count: selection.webDomainTokens.count,
                color: .green
            )
        }
        .padding(.horizontal)
    }
    
    /// Секция выбранных приложений.
    ///
    /// Для каждого applicationToken из selection создаёт Label(token).
    /// Label(token) — это специальный SwiftUI View от Apple, который
    /// АВТОМАТИЧЕСКИ отображает иконку и название приложения по токену.
    /// Мы не знаем bundle ID приложения — Apple рисует всё сама.
    ///
    /// Если нет выбранных приложений — секция не отображается.
    @MainActor
    @ViewBuilder
    private var selectedApplicationsSection: some View {
        
        // Показываем секцию только если есть выбранные приложения.
        // @ViewBuilder позволяет использовать if/else внутри computed property,
        // возвращающего some View. Без @ViewBuilder Swift не знал бы,
        // какой конкретный тип View возвращать.
        if !selection.applicationTokens.isEmpty {
            
            // Section — группирующий контейнер с заголовком.
            // В SwiftUI Section обычно используется внутри List или Form,
            // но здесь мы используем его внутри VStack для визуальной группировки.
            VStack(alignment: .leading, spacing: 8) {
                
                // Заголовок секции с иконкой и количеством.
                sectionHeader(
                    title: localizationManager.tr("Выбранные приложения", "Selected Applications"),
                    icon: "app.fill",
                    count: selection.applicationTokens.count
                )
                
                // ForEach — цикл, который создаёт View для каждого элемента массива.
                //
                // selection.applicationTokens — это Set<ApplicationToken>.
                // ApplicationToken соответствует протоколу Hashable, что позволяет
                // SwiftUI использовать его как уникальный идентификатор (id: \.self).
                //
                // \.self означает: "используй сам элемент как ID".
                // Это работает, потому что ApplicationToken — Hashable.
                ForEach(Array(selection.applicationTokens), id: \.self) { token in
                    
                    // Label(token) — МАГИЯ Apple.
                    // Мы передаём зашифрованный токен, и Apple САМА:
                    // 1. Расшифровывает токен
                    // 2. Находит иконку приложения
                    // 3. Находит название приложения
                    // 4. Отрисовывает красивый Label с иконкой и текстом
                    //
                    // Мы НИКОГДА не узнаем bundle ID или название —
                    // это privacy-preserving (сохраняющий конфиденциальность) подход.
                    Label(token)
                        // .font(.body) — стандартный размер текста для контента.
                        .font(.body)
                        // Горизонтальные отступы для визуального вложения (indentation).
                        .padding(.horizontal, 8)
                        // Вертикальные отступы для каждой строки.
                        .padding(.vertical, 4)
                }
            }
            // Стилизация секции: фон + скругление.
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
    
    /// Секция выбранных категорий.
    ///
    /// Категории — это группы приложений, определённые Apple:
    /// "Social Networking", "Entertainment", "Games" и т.д.
    ///
    /// Если родитель выберет категорию "Games", то Apple АВТОМАТИЧЕСКИ
    /// заблокирует ВСЕ игры — даже те, которые будут установлены ПОСЛЕ выбора.
    /// Это мощнее, чем блокировка отдельных приложений.
    @MainActor
    @ViewBuilder
    private var selectedCategoriesSection: some View {
        
        if !selection.categoryTokens.isEmpty {
            
            VStack(alignment: .leading, spacing: 8) {
                
                // Заголовок секции категорий.
                sectionHeader(
                    title: localizationManager.tr("Выбранные категории", "Selected Categories"),
                    icon: "square.grid.2x2.fill",
                    count: selection.categoryTokens.count
                )
                
                // Перебираем все выбранные токены категорий.
                // ActivityCategoryToken — зашифрованный идентификатор категории.
                ForEach(Array(selection.categoryTokens), id: \.self) { token in
                    
                    // Label(token) для категории работает аналогично приложениям.
                    // Apple покажет иконку категории (например, джойстик для Games)
                    // и название категории на языке системы.
                    Label(token)
                        .font(.body)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
    
    /// Секция выбранных веб-доменов.
    ///
    /// Веб-домены — это сайты, которые можно ограничить в Safari.
    ///
    /// ВАЖНО: Ограничение веб-доменов работает ТОЛЬКО в Safari!
    /// Другие браузеры (Chrome, Firefox) не подчиняются этим ограничениям.
    /// Поэтому рекомендуется также блокировать альтернативные браузеры.
    @MainActor
    @ViewBuilder
    private var selectedWebDomainsSection: some View {
        
        if !selection.webDomainTokens.isEmpty {
            
            VStack(alignment: .leading, spacing: 8) {
                
                // Заголовок секции веб-доменов.
                sectionHeader(
                    title: localizationManager.tr("Выбранные сайты", "Selected Web Domains"),
                    icon: "globe",
                    count: selection.webDomainTokens.count
                )
                
                // Перебираем все выбранные токены веб-доменов.
                // WebDomainToken — зашифрованный идентификатор домена.
                ForEach(Array(selection.webDomainTokens), id: \.self) { token in
                    
                    // Label(token) для веб-домена — Apple покажет favicon сайта
                    // и его доменное имя (например, "youtube.com").
                    Label(token)
                        .font(.body)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
    
    /// Пустое состояние (empty state) — отображается, когда ничего не выбрано.
    ///
    /// Хороший UX требует ВСЕГДА показывать подсказку пользователю,
    /// когда экран пуст. Без этого пользователь может подумать,
    /// что приложение сломано или загружается.
    ///
    /// ContentUnavailableView — стандартный компонент Apple для empty state.
    /// Он показывает иконку, заголовок и описание в центре экрана.
    @MainActor
    private var emptyStateView: some View {
        
        // ContentUnavailableView — рекомендуемый Apple способ показывать пустое состояние.
        // Он автоматически центрируется и выглядит как стандартный empty state в iOS.
        VStack(spacing: 12) {
            Image(systemName: "app.dashed")
                .font(.system(size: 44))
                .foregroundColor(.secondary)
            Text(localizationManager.tr("Приложения не выбраны", "No Apps Selected"))
                .font(.headline)
            Text(localizationManager.tr(
                "Нажмите кнопку выше, чтобы выбрать приложения, категории и сайты для управления.",
                "Tap the button above to choose which apps, categories, and websites to manage."
            ))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        // Уменьшаем отступ сверху, чтобы empty state не был слишком далеко от кнопки.
        .padding(.top, 40)
    }
    
    // MARK: - Helper Views (Вспомогательные View)
    
    /// Создаёт бейдж с иконкой, подписью и числом.
    ///
    /// Бейдж — это компактный индикатор количества.
    /// Используется в секции countBadgesSection для отображения:
    /// - "Apps: 5" — пять выбранных приложений
    /// - "Categories: 2" — две категории
    /// - "Web: 1" — один веб-домен
    ///
    /// - Parameters:
    ///   - icon: Имя SF Symbol (например: "app.fill")
    ///   - label: Текст подписи (например: "Apps")
    ///   - count: Число для отображения (например: 5)
    ///   - color: Цвет акцента для бейджа
    /// - Returns: View с бейджем
    private func countBadge(icon: String, label: String, count: Int, color: Color) -> some View {
        
        // HStack для горизонтального расположения иконки и текста.
        HStack(spacing: 6) {
            
            // Иконка — SF Symbol с указанным именем.
            Image(systemName: icon)
                // .font(.caption2) — самый маленький стандартный шрифт.
                // Идеально для компактных бейджей.
                .font(.caption2)
            
            // Текст: "Apps: 5" или "Categories: 2" и т.д.
            Text("\(label): \(count)")
                .font(.caption)
                .fontWeight(.medium)
        }
        // Внутренние отступы бейджа.
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        // Фон бейджа — цвет с прозрачностью 15%.
        // Это стандартный паттерн для "мягких" бейджей в iOS.
        // .opacity(0.15) делает цвет приглушённым (subtle), а текст хорошо читается.
        .background(color.opacity(0.15))
        // Цвет текста и иконки — основной цвет бейджа.
        .foregroundStyle(color)
        // Скругление бейджа — .capsule означает полностью закруглённые края (pill shape).
        // Это стандартный стиль для бейджей и тегов в iOS.
        .clipShape(Capsule())
    }
    
    /// Создаёт заголовок секции с иконкой, текстом и количеством.
    ///
    /// Используется для визуального разделения секций:
    /// "📱 Selected Applications (3)"
    /// "📂 Selected Categories (2)"
    /// "🌐 Selected Web Domains (1)"
    ///
    /// - Parameters:
    ///   - title: Текст заголовка
    ///   - icon: Имя SF Symbol
    ///   - count: Количество элементов в секции
    /// - Returns: View с заголовком секции
    private func sectionHeader(title: String, icon: String, count: Int) -> some View {
        
        HStack {
            // Иконка и название секции.
            Label(title, systemImage: icon)
                // .font(.headline) — жирный шрифт стандартного размера.
                // Apple использует headline для заголовков секций.
                .font(.headline)
                // .foregroundStyle(.primary) — основной цвет текста.
                // Light Mode = чёрный, Dark Mode = белый.
                .foregroundStyle(.primary)
            
            Spacer()
            
            // Количество элементов в кружке (бейдж).
            Text("\(count)")
                .font(.caption)
                .fontWeight(.bold)
                // Внутренние отступы для создания "кружка" вокруг числа.
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                // Полупрозрачный фон.
                .background(Color.accentColor.opacity(0.15))
                .foregroundStyle(Color.accentColor)
                .clipShape(Capsule())
        }
    }
}

// MARK: - Preview (Предпросмотр в Xcode)

/// Макрос #Preview — это способ увидеть View прямо в Xcode без запуска приложения.
/// Xcode Canvas (правая панель) показывает живой предпросмотр.
///
/// Для AppPickerView нужна @Binding переменная и environmentObject.
/// .constant() создаёт статичную привязку для предпросмотра.
#Preview {
    AppPickerView(selection: .constant(FamilyActivitySelection()))
        .environmentObject(FamilyControlsService.shared)
}
