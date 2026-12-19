// RoleSelectionView.swift
// FamilyGuard
//
// Второй экран онбординга — выбор роли пользователя.
// Пользователь выбирает, кто он: «Родитель / Опекун» или «Ребёнок».
// В зависимости от выбора приложение перенаправляет на разные экраны:
// — Родитель → экран авторизации Screen Time
// — Ребёнок → упрощённый интерфейс просмотра ограничений
//
// Архитектура: MVVM. Этот файл — View (представление).

import SwiftUI // Фреймворк SwiftUI — декларативный UI-фреймворк Apple для iOS/macOS/watchOS/tvOS.

// MARK: - RoleSelectionView

/// Экран выбора роли. Содержит два больших «карточных» элемента (cards),
/// каждый из которых представляет одну роль: Родитель или Ребёнок.
struct RoleSelectionView: View {

    // MARK: - Зависимости

    /// Глобальное состояние приложения, внедрённое через окружение (environment).
    /// Мы используем его, чтобы вызвать `appState.selectRole(...)` при выборе роли.
    /// `@EnvironmentObject` работает по принципу «подписки»: когда `appState` меняется,
    /// все представления, которые от него зависят, автоматически перерисовываются.
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var familyControlsService: FamilyControlsService
    @ObservedObject private var localizationManager = LocalizationManager.shared

    // MARK: - Внутреннее состояние

    /// Флаг для управления анимацией появления карточек.
    /// `private` означает, что это свойство доступно только внутри данной структуры.
    /// Другие файлы или структуры не могут к нему обращаться.
    @State private var isAnimating: Bool = false
    @State private var isAuthorizingChild: Bool = false
    @State private var childAuthError: String?
    @State private var showChildAuthAlert: Bool = false

    // MARK: - Тело представления

    var body: some View {

        // `VStack` — вертикальный стек. `spacing: 32` — расстояние между элементами.
        VStack(spacing: 32) {

            // ── Заголовок секции ──

            // Внутренний `VStack` группирует заголовок и подзаголовок
            // с меньшим расстоянием между ними (spacing: 8).
            VStack(spacing: 8) {
                Text(localizationManager.tr("Кто вы?", "Who are you?"))
                    // `.font(.largeTitle.bold())` — комбинация: сначала применяется
                    // стиль `.largeTitle`, затем к нему добавляется жирное начертание.
                    // Это эквивалентно `.font(.largeTitle)` + `.fontWeight(.bold)`,
                    // но записано более компактно.
                    .font(.largeTitle.bold())

                Text(localizationManager.tr("Выберите роль, чтобы продолжить", "Select your role to continue"))
                    .font(.subheadline)
                    // `.foregroundStyle(.secondary)` — серый цвет текста,
                    // который адаптируется к Light/Dark Mode.
                    .foregroundStyle(.secondary)
            }
            // `.padding(.top, 40)` — отступ сверху, чтобы заголовок не прижимался
            // к верхнему краю экрана (или к навигационной панели).
            .padding(.top, 40)

            // ── Карточки выбора роли ──

            // Ещё один `VStack` для группировки двух карточек.
            VStack(spacing: 20) {

                // ── Карточка «Родитель / Опекун» ──

                // Мы вызываем вспомогательный метод `roleCard(...)`, который
                // возвращает отдельное представление карточки.
                // Это приём, называемый «извлечение подпредставления» (subview extraction) —
                // он делает код `body` чище и легче для чтения.
                roleCard(
                    icon: "person.badge.shield.checkmark",
                    title: localizationManager.tr("Родитель / Опекун", "Parent / Guardian"),
                    description: localizationManager.tr(
                        "Управляйте экранным временем ребёнка, задавайте лимиты и расписания",
                        "Manage your child's screen time, set limits and schedules"
                    ),
                    accentColor: .blue
                ) {
                    // Замыкание `action`, которое выполнится при нажатии на карточку.
                    // `selectRole(.parent)` сообщает `AppState`, что пользователь выбрал
                    // роль «Родитель», и переключает навигацию на следующий экран.
                    appState.selectRole(.parent)
                }

                // ── Карточка «Ребёнок» ──

                roleCard(
                    icon: "face.smiling",
                    title: localizationManager.tr("Ребёнок", "Child"),
                    description: localizationManager.tr(
                        "Просматривайте экранное время и активные ограничения",
                        "View your screen time and active restrictions"
                    ),
                    accentColor: .green
                ) {
                    Task {
                        await handleChildRoleSelection()
                    }
                }
                .disabled(isAuthorizingChild)
            }
            // `.padding(.horizontal, 24)` — горизонтальные отступы для карточек.
            .padding(.horizontal, 24)

            if isAuthorizingChild {
                ProgressView(localizationManager.tr("Настройка устройства ребёнка...", "Configuring child device..."))
                    .font(.subheadline)
            }

            // `Spacer()` заполняет оставшееся пространство снизу,
            // прижимая контент к верхней части экрана.
            Spacer()
        }
        // Анимация появления — аналогична WelcomeView.
        .opacity(isAnimating ? 1 : 0)
        .offset(y: isAnimating ? 0 : 20)
        .onAppear {
            withAnimation(.easeOut(duration: 0.6)) {
                isAnimating = true
            }
        }
        .alert(localizationManager.tr("Требуется авторизация ребёнка", "Child Authorization Required"), isPresented: $showChildAuthAlert) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(childAuthError ?? localizationManager.tr(
                "Подтвердите разрешение Family Controls для устройства ребёнка.",
                "Please approve Family Controls authorization for this child device."
            ))
        }
    }

    @MainActor
    private func handleChildRoleSelection() async {
        guard !isAuthorizingChild else { return }
        isAuthorizingChild = true
        await familyControlsService.requestChildAuthorization()
        _ = await NotificationService.shared.requestPermission()
        isAuthorizingChild = false
        
        if !familyControlsService.isAuthorized || !AppGroupStorage.shared.isAppGroupAvailable {
            childAuthError = !AppGroupStorage.shared.isAppGroupAvailable
                ? localizationManager.tr(
                    "Общая группа приложения недоступна. Проверьте подпись и права App Groups.",
                    "The app group is unavailable. Check signing and App Groups entitlements."
                )
                : familyControlsService.errorMessage ?? localizationManager.tr(
                    "Авторизация Screen Time для ребёнка не была выдана.",
                    "Screen Time child authorization was not granted."
                )
            showChildAuthAlert = true
            return
        }
        
        appState.selectRole(.child)
    }

    // MARK: - Вспомогательные методы (Helper Methods)

    /// Создаёт карточку выбора роли.
    ///
    /// Это `@ViewBuilder`-функция — специальный атрибут Swift, который позволяет
    /// возвращать представления SwiftUI из функции, используя декларативный синтаксис
    /// (без явного `return`). `@ViewBuilder` автоматически собирает несколько
    /// дочерних представлений в одно.
    ///
    /// - Parameters:
    ///   - icon: Имя иконки SF Symbol (строка).
    ///   - title: Заголовок карточки.
    ///   - description: Описание роли.
    ///   - accentColor: Цвет акцента для иконки и обводки.
    ///   - action: Замыкание (closure), которое вызывается при нажатии.
    ///
    /// `@escaping` не нужен здесь, потому что замыкание используется синхронно
    /// внутри `Button`, а `@ViewBuilder` сам управляет жизненным циклом.
    @ViewBuilder
    private func roleCard(
        icon: String,
        title: String,
        description: String,
        accentColor: Color,
        action: @escaping () -> Void
    ) -> some View {

        // `Button` с пользовательским содержимым (label).
        Button(action: action) {

            // `HStack` — горизонтальный стек. Внутри него: иконка слева, текст справа.
            HStack(spacing: 16) {

                // ── Круг с иконкой ──

                // `ZStack` накладывает иконку поверх цветного круга.
                ZStack {
                    // `Circle()` — встроенная фигура SwiftUI (круг).
                    // `.fill(accentColor.opacity(0.15))` — заливаем круг полупрозрачным
                    // цветом акцента. `.opacity(0.15)` = 15 % непрозрачности.
                    Circle()
                        .fill(accentColor.opacity(0.15))
                        // `.frame(width: 56, height: 56)` — фиксированный размер круга.
                        .frame(width: 56, height: 56)

                    // Иконка SF Symbol поверх круга.
                    Image(systemName: icon)
                        .font(.title2)
                        .foregroundStyle(accentColor)
                }

                // ── Текстовый блок ──

                // `VStack(alignment: .leading, ...)` — вертикальный стек с выравниванием
                // по левому краю. По умолчанию `VStack` выравнивает по центру,
                // но для текста карточек нам нужно выравнивание по левому краю.
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        // `.foregroundStyle(.primary)` — основной цвет текста.
                        // Важно указать его явно, потому что внутри `Button`
                        // текст по умолчанию окрашивается в accentColor.
                        .foregroundStyle(.primary)

                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        // `.lineLimit(2)` — ограничивает текст двумя строками.
                        // Если текст длиннее, он будет обрезан многоточием.
                        .lineLimit(2)
                }

                // `Spacer()` внутри `HStack` отталкивает шеврон к правому краю.
                Spacer()

                // ── Шеврон (стрелка вправо) ──

                // Маленькая стрелка справа — визуальный индикатор того, что карточка
                // является интерактивной и ведёт на следующий экран.
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            // `.padding(20)` — внутренние отступы со всех сторон (top, bottom, leading, trailing).
            .padding(20)
            // `.background { ... }` — задний фон карточки.
            .background {
                // `RoundedRectangle` — прямоугольник с закруглёнными углами.
                // `.style(withStroke:lineWidth:fill:)` — не существует как единый метод,
                // поэтому мы разделяем на `.fill` и `.overlay` для обводки.
                RoundedRectangle(cornerRadius: 16)
                    // `.fill(.ultraThinMaterial)` — полупрозрачный размытый фон
                    // (так называемый «Material» в iOS). Он выглядит как стекло —
                    // слегка размывает то, что находится позади карточки.
                    // `.ultraThinMaterial` — самый лёгкий вариант размытия.
                    .fill(.ultraThinMaterial)
            }
            // `.overlay(...)` — рисует что-то поверх содержимого.
            // Здесь мы добавляем тонкую обводку (border) вокруг карточки.
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    // `.stroke(...)` — рисует только контур фигуры (без заливки).
                    // `lineWidth: 1` — толщина линии обводки в 1 точку.
                    .stroke(accentColor.opacity(0.3), lineWidth: 1)
            )
        }
        // `.buttonStyle(.plain)` — убирает стандартный стиль кнопки iOS
        // (подсветку, изменение цвета при нажатии). Мы хотим, чтобы карточка
        // выглядела как карточка, а не как обычная кнопка.
        .buttonStyle(.plain)
    }
}

// MARK: - Предварительный просмотр

/// Предварительный просмотр экрана в Xcode Canvas.
/// Обязательно передаём `AppState()` через `.environmentObject(...)`,
/// иначе SwiftUI не найдёт нужный объект и покажет ошибку.
#Preview {
    RoleSelectionView()
        .environmentObject(AppState())
        .environmentObject(FamilyControlsService.shared)
}
