// LimitListView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Это главный экран управления дневными лимитами.
//
// Дневной лимит — это ограничение по времени: "YouTube — не более 1 часа в день".
// Когда ребёнок использует приложение больше заданного времени, оно блокируется.
//
// ЭТОТ ЭКРАН ПОКАЗЫВАЕТ:
// - Список всех созданных лимитов (название, время, вкл/выкл)
// - Тогл для включения/отключения каждого лимита
// - Свайп влево для удаления лимита
// - Кнопку "+" для создания нового лимита (переход в LimitEditorView)
// - Пустое состояние, если лимитов ещё нет
//
// АРХИТЕКТУРНАЯ СХЕМА:
//
//   ┌──────────────────────────────────────┐
//   │  📋 Daily Limits                [+]  │  ← NavigationStack + Toolbar
//   ├──────────────────────────────────────┤
//   │                                      │
//   │  ┌──────────────────────────────┐    │
//   │  │ Social Media      1h 30m     │    │  ← Название + Лимит
//   │  │ [🟢 Enabled]                 │    │  ← Toggle
//   │  └──────────────────────────────┘    │
//   │                                      │
//   │  ┌──────────────────────────────┐    │
//   │  │ Games             2h         │    │
//   │  │ [🔴 Disabled]                │    │
//   │  └──────────────────────────────┘    │
//   │                                      │
//   │  ┌──────────────────────────────┐    │
//   │  │ YouTube           45m        │    │
//   │  │ [🟢 Enabled]                 │    │
//   │  └──────────────────────────────┘    │
//   │                                      │
//   └──────────────────────────────────────┘
//
// СВЯЗЬ С ДРУГИМИ ФАЙЛАМИ:
// - AppLimit.swift — модель данных лимита
// - LimitEditorView.swift — экран создания/редактирования лимита
// - AppGroupStorage.swift — хранение лимитов в App Group
// - DeviceActivityService.swift — запуск/остановка мониторинга

import SwiftUI

/// Экран со списком всех дневных лимитов.
///
/// Этот View реализует основной CRUD (Create, Read, Update, Delete)
/// для дневных лимитов использования приложений.
///
/// Использование:
/// ```swift
/// LimitListView()
///     .environmentObject(DeviceActivityService.shared)
/// ```
struct LimitListView: View {
    
    // MARK: - Properties (Свойства)
    
    /// Массив дневных лимитов, загруженный из AppGroupStorage.
    ///
    /// @State означает, что это ЛОКАЛЬНОЕ состояние этого View.
    /// Когда массив изменяется (добавление, удаление, toggle),
    /// SwiftUI автоматически перерисовывает список.
    ///
    /// Данные загружаются при появлении экрана через .onAppear.
    /// Пустой массив — начальное состояние до загрузки.
    @State private var limits: [AppLimit] = []
    
    /// Ссылка на сервис DeviceActivity, внедрённый через @EnvironmentObject.
    ///
    /// Этот сервис отвечает за запуск и остановку мониторинга.
    /// Когда пользователь включает Toggle для лимита, мы вызываем:
    ///   deviceActivityService.startDailyLimitMonitoring(for: limit)
    /// Когда выключает:
    ///   deviceActivityService.stopDailyLimitMonitoring(for: limit)
    @EnvironmentObject var deviceActivityService: DeviceActivityService
    
    // MARK: - Body (Основной интерфейс)
    
    var body: some View {
        
        // NavigationStack — контейнер навигации в SwiftUI (iOS 16+).
        // Он заменяет устаревший NavigationView и поддерживает:
        // - Программную навигацию (navigationDestination)
        // - Заголовок навигации (navigationTitle)
        // - Панель инструментов (toolbar)
        // - Стек экранов с возможностью вернуться "назад"
        NavigationStack {
            
            // Group — контейнер, который не добавляет визуального оформления,
            // но позволяет применять модификаторы к разным типам View.
            // Здесь нужен, чтобы if/else возвращали один "обёрнутый" тип.
            Group {
                
                if limits.isEmpty {
                    
                    // ────────────────────────────────────────
                    // ПУСТОЕ СОСТОЯНИЕ (Empty State)
                    // ────────────────────────────────────────
                    // Показывается, когда пользователь ещё не создал ни одного лимита.
                    // Хороший UX подсказывает пользователю, что делать дальше.
                    emptyStateView
                    
                } else {
                    
                    // ────────────────────────────────────────
                    // СПИСОК ЛИМИТОВ
                    // ────────────────────────────────────────
                    limitsListView
                }
            }
            // ────────────────────────────────────────
            // ЗАГОЛОВОК НАВИГАЦИИ
            // ────────────────────────────────────────
            // .navigationTitle — устанавливает заголовок экрана в NavigationBar.
            // В iOS заголовок отображается крупным шрифтом (large title)
            // и уменьшается при скролле.
            .navigationTitle("Daily Limits")
            // ────────────────────────────────────────
            // ПАНЕЛЬ ИНСТРУМЕНТОВ (Toolbar)
            // ────────────────────────────────────────
            // .toolbar — добавляет кнопки в NavigationBar.
            // .topBarTrailing — кнопка располагается справа вверху.
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    
                    // NavigationLink — кнопка, которая при нажатии
                    // открывает новый экран (push navigation).
                    //
                    // destination: LimitEditorView — экран создания нового лимита.
                    // При нажатии на "+" откроется LimitEditorView.
                    // Когда пользователь сохранит лимит, LimitEditorView закроется,
                    // и мы перезагрузим список через .onAppear.
                    NavigationLink {
                        // Создаём LimitEditorView для НОВОГО лимита (без начальных данных).
                        // onSave — замыкание, которое будет вызвано, когда пользователь
                        // нажмёт "Save" в LimitEditorView.
                        LimitEditorView { newLimit in
                            // Добавляем новый лимит в массив.
                            limits.append(newLimit)
                            // Сохраняем обновлённый массив в AppGroupStorage.
                            saveLimits()
                        }
                    } label: {
                        // Иконка "+" — стандартная кнопка добавления в iOS.
                        // SF Symbol "plus" — знак плюса.
                        Image(systemName: "plus")
                    }
                }
            }
            // ────────────────────────────────────────
            // ЗАГРУЗКА ДАННЫХ ПРИ ПОЯВЛЕНИИ ЭКРАНА
            // ────────────────────────────────────────
            // .onAppear — вызывается КАЖДЫЙ РАЗ, когда View появляется на экране.
            // Это может быть:
            // - Первый показ экрана
            // - Возврат с другого экрана (pop navigation)
            // - Переключение вкладки (tab)
            //
            // Мы загружаем данные из AppGroupStorage каждый раз,
            // чтобы получить актуальное состояние (могло измениться в Extension).
            .onAppear {
                loadLimits()
            }
        }
    }
    
    // MARK: - Subviews (Подвиды)
    
    /// Список лимитов в виде List.
    ///
    /// List — это аналог UITableView из UIKit, но с декларативным синтаксисом.
    /// Он автоматически:
    /// - Создаёт ячейки для каждого элемента
    /// - Поддерживает свайп для удаления
    /// - Поддерживает pull-to-refresh (при необходимости)
    /// - Переиспользует ячейки для экономии памяти
    private var limitsListView: some View {
        
        // List — создаёт прокручиваемый список с ячейками.
        //
        // $limits — двухсторонняя привязка к массиву.
        // Символ $ перед @State-переменной создаёт Binding,
        // что позволяет элементам списка ИЗМЕНЯТЬ данные (Toggle).
        //
        // Без $ мы бы имели только чтение, и Toggle не смог бы
        // переключать isEnabled.
        List {
            // ForEach с $limits — создаёт привязку для КАЖДОГО элемента.
            // $limit — это Binding<AppLimit>, который позволяет Toggle
            // напрямую изменять isEnabled для конкретного лимита.
            ForEach($limits) { $limit in
                
                // Ячейка одного лимита.
                limitRow(limit: $limit)
            }
            // .onDelete — добавляет возможность удаления свайпом влево.
            //
            // SwiftUI автоматически:
            // 1. Показывает красную кнопку "Delete" при свайпе
            // 2. Вызывает deleteLimit() с индексами удаляемых элементов
            // 3. Анимирует удаление ячейки
            .onDelete(perform: deleteLimit)
        }
        // .listStyle(.insetGrouped) — стиль списка с отступами и группировкой.
        // Это стандартный стиль для настроек (Settings-style) в iOS.
        // Ячейки имеют скруглённые углы и отступы от краёв экрана.
        .listStyle(.insetGrouped)
    }
    
    /// Одна строка (ячейка) лимита в списке.
    ///
    /// Показывает:
    /// - Название лимита (например: "Social Media")
    /// - Форматированный лимит (например: "1h 30m")
    /// - Toggle для включения/отключения
    /// - Количество выбранных приложений
    ///
    /// - Parameter limit: Binding к конкретному лимиту в массиве.
    ///   Binding нужен для Toggle — чтобы он мог изменять isEnabled.
    private func limitRow(limit: Binding<AppLimit>) -> some View {
        
        // HStack — горизонтальный стек для строки.
        HStack {
            
            // Левая часть: иконка + информация о лимите.
            VStack(alignment: .leading, spacing: 4) {
                
                // Название лимита — основной текст.
                // .wrappedValue — получает реальное значение из Binding.
                // Binding — это обёртка вокруг значения, и .wrappedValue
                // даёт доступ к самому значению (не к обёртке).
                Text(limit.wrappedValue.name)
                    .font(.headline)
                    // .foregroundStyle — устанавливает цвет текста.
                    // Для отключённых лимитов используем .secondary (серый),
                    // для включённых — .primary (чёрный/белый в зависимости от темы).
                    .foregroundStyle(limit.wrappedValue.isEnabled ? .primary : .secondary)
                
                // Нижняя строка: лимит + количество приложений.
                HStack(spacing: 8) {
                    
                    // Иконка часов + форматированный лимит.
                    // SF Symbol "clock.fill" — заполненная иконка часов.
                    Label(limit.wrappedValue.formattedLimit, systemImage: "clock.fill")
                        .font(.subheadline)
                        // .foregroundStyle(.blue) — синий цвет для времени.
                        // Синий — стандартный акцентный цвет в iOS.
                        .foregroundStyle(.blue)
                    
                    // Количество выбранных приложений.
                    // Помогает пользователю понять охват лимита.
                    let appCount = limit.wrappedValue.selection.applicationTokens.count
                    let catCount = limit.wrappedValue.selection.categoryTokens.count
                    
                    // Показываем количество только если есть выбранные элементы.
                    if appCount + catCount > 0 {
                        Text("\(appCount + catCount) items")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            
            // Spacer — толкает Toggle вправо.
            Spacer()
            
            // ────────────────────────────────────────
            // TOGGLE: Включение/отключение лимита
            // ────────────────────────────────────────
            //
            // Toggle — переключатель (switch) в iOS.
            // Привязан к limit.isEnabled через Binding ($limit.isEnabled).
            //
            // Когда пользователь переключает Toggle:
            // 1. SwiftUI автоматически изменяет limit.isEnabled
            // 2. .onChange(of:) срабатывает
            // 3. Мы сохраняем изменения и запускаем/останавливаем мониторинг
            Toggle("", isOn: limit.isEnabled)
                // .labelsHidden() — скрывает текстовую метку Toggle.
                // Мы уже показываем название лимита в VStack выше,
                // поэтому метка Toggle не нужна.
                .labelsHidden()
                // .onChange(of:) — реагирует на изменение значения Toggle.
                // Вызывается ПОСЛЕ того, как SwiftUI обновил isEnabled.
                .onChange(of: limit.wrappedValue.isEnabled) { _, isEnabled in
                    // Сохраняем обновлённый массив лимитов в AppGroupStorage.
                    saveLimits()
                    
                    if isEnabled {
                        // Лимит ВКЛЮЧЁН → запускаем мониторинг.
                        // Apple начнёт считать время использования приложений.
                        deviceActivityService.startDailyLimitMonitoring(for: limit.wrappedValue)
                    } else {
                        // Лимит ОТКЛЮЧЁН → останавливаем мониторинг.
                        // Apple перестанет считать время.
                        deviceActivityService.stopDailyLimitMonitoring(for: limit.wrappedValue)
                    }
                }
        }
        // Вертикальные отступы для каждой строки.
        .padding(.vertical, 4)
    }
    
    /// Пустое состояние — когда нет ни одного лимита.
    ///
    /// Показывает:
    /// - Иконку таймера
    /// - Заголовок "No Limits Set"
    /// - Описание, что делать
    ///
    /// ContentUnavailableView — стандартный Apple-компонент для пустого состояния.
    /// Он автоматически центрируется на экране и выглядит нативно.
    private var emptyStateView: some View {
        
        ContentUnavailableView {
            // Заголовок с иконкой — привлекает внимание.
            // SF Symbol "timer" — иконка таймера/секундомера.
            Label("No Limits Set", systemImage: "timer")
        } description: {
            // Описание — объясняет пользователю, что это за экран и что делать.
            Text("Set daily usage limits for apps and categories. Tap '+' to create your first limit.")
        } actions: {
            // Дополнительное действие — кнопка для быстрого создания.
            // NavigationLink здесь работает как inline-кнопка перехода.
            NavigationLink {
                LimitEditorView { newLimit in
                    limits.append(newLimit)
                    saveLimits()
                }
            } label: {
                Text("Create First Limit")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
        }
    }
    
    // MARK: - Data Methods (Методы работы с данными)
    
    /// Загружает лимиты из AppGroupStorage.
    ///
    /// Вызывается при каждом появлении экрана (.onAppear).
    /// Это гарантирует, что мы видим актуальные данные,
    /// даже если они были изменены в Extension или другом экране.
    private func loadLimits() {
        limits = AppGroupStorage.shared.loadLimits()
        print("📋 [LimitListView] Загружено \(limits.count) лимитов")
    }
    
    /// Сохраняет текущий массив лимитов в AppGroupStorage.
    ///
    /// Вызывается при:
    /// - Добавлении нового лимита
    /// - Удалении лимита
    /// - Изменении Toggle (включение/отключение)
    ///
    /// Данные сохраняются через PropertyListEncoder в shared UserDefaults,
    /// доступные и основному приложению, и всем расширениям.
    private func saveLimits() {
        AppGroupStorage.shared.saveLimits(limits)
        print("💾 [LimitListView] Сохранено \(limits.count) лимитов")
    }
    
    /// Удаляет лимиты по индексам (вызывается свайпом влево).
    ///
    /// IndexSet — это набор индексов элементов, которые нужно удалить.
    /// SwiftUI передаёт его автоматически при свайпе.
    ///
    /// Алгоритм:
    /// 1. Для каждого удаляемого лимита останавливаем мониторинг
    /// 2. Удаляем элементы из массива
    /// 3. Сохраняем обновлённый массив
    ///
    /// - Parameter offsets: Набор индексов удаляемых элементов.
    private func deleteLimit(at offsets: IndexSet) {
        
        // Перед удалением останавливаем мониторинг для каждого удаляемого лимита.
        // Если не остановить мониторинг, Apple продолжит следить за приложениями
        // по правилам удалённого лимита, что приведёт к нежелательным блокировкам.
        for index in offsets {
            let limit = limits[index]
            
            // Останавливаем мониторинг, если он был активен.
            if limit.isEnabled {
                deviceActivityService.stopDailyLimitMonitoring(for: limit)
            }
            
            print("🗑️ [LimitListView] Удаляем лимит: '\(limit.name)'")
        }
        
        // Удаляем элементы из массива.
        // .remove(atOffsets:) — метод Array, который удаляет элементы по IndexSet.
        // SwiftUI автоматически анимирует удаление ячеек из List.
        limits.remove(atOffsets: offsets)
        
        // Сохраняем обновлённый массив (без удалённых элементов).
        saveLimits()
    }
}

// MARK: - Preview (Предпросмотр в Xcode)

/// Предпросмотр экрана списка лимитов.
///
/// Для работы предпросмотра необходимо предоставить environmentObject.
/// DeviceActivityService.shared — синглтон, доступный во всём приложении.
#Preview {
    LimitListView()
        .environmentObject(DeviceActivityService.shared)
}
