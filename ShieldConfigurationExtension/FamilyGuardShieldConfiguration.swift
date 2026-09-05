// FamilyGuardShieldConfiguration.swift
// ShieldConfigurationExtension
//
// Расширение ShieldConfiguration — отвечает за ВИЗУАЛЬНОЕ ОФОРМЛЕНИЕ экрана
// блокировки (shield), который Apple показывает поверх заблокированного приложения.
//
// ╔══════════════════════════════════════════════════════════════════════╗
// ║  Когда ребёнок пытается открыть заблокированное приложение,         ║
// ║  iOS показывает полноэкранный «щит» (shield) поверх приложения.    ║
// ║  Этот класс определяет, КАК выглядит этот щит:                    ║
// ║  - Какой фон (цвет, размытие)                                     ║
// ║  - Какая иконка                                                   ║
// ║  - Какой заголовок и подзаголовок                                  ║
// ║  - Какие кнопки и их оформление                                   ║
// ╚══════════════════════════════════════════════════════════════════════╝
//
// ВАЖНО: Это расширение запускается СИСТЕМОЙ Apple в отдельном процессе.
// У него НЕТ доступа к UI основного приложения, к его ViewModel'ам и т.д.
// Оно только возвращает структуру ShieldConfiguration, описывающую внешний вид.

import ManagedSettings      // Фреймворк управляемых настроек; предоставляет базовые типы
                            // Application, WebDomain, ActivityCategory, которые идентифицируют
                            // заблокированные элементы.

import ManagedSettingsUI    // UI-часть фреймворка ManagedSettings; предоставляет:
                            // - ShieldConfigurationDataSource (базовый класс, который мы наследуем)
                            // - ShieldConfiguration (структура с описанием внешнего вида щита)
                            // Без этого импорта компилятор не найдёт ShieldConfigurationDataSource.

import UIKit                // UIKit нужен для работы с:
                            // - UIColor (цвета для кнопок, текста, фона)
                            // - UIImage (системные иконки SF Symbols)
                            // Хотя мы используем SwiftUI в основном приложении, расширение
                            // ShieldConfiguration использует UIKit-совместимые типы,
                            // потому что Apple реализовала его на уровне UIKit.

// MARK: - FamilyGuardShieldConfiguration

/// Класс, определяющий визуальное оформление экрана блокировки (shield).
///
/// `ShieldConfigurationDataSource` — это абстрактный базовый класс Apple,
/// который мы ОБЯЗАНЫ наследовать в расширении ShieldConfiguration.
/// Apple вызывает его методы `configuration(shielding:)` каждый раз,
/// когда нужно показать экран блокировки для конкретного приложения,
/// категории или веб-домена.
///
/// Мы переопределяем (override) 4 метода для разных типов блокировки:
/// 1. Конкретное приложение (по токену)
/// 2. Приложение в категории (по токену + категория)
/// 3. Конкретный веб-домен
/// 4. Веб-домен в категории
class FamilyGuardShieldConfiguration: ShieldConfigurationDataSource {

    // MARK: - Блокировка конкретного приложения

    /// Вызывается Apple, когда нужно показать щит для КОНКРЕТНОГО ПРИЛОЖЕНИЯ.
    ///
    /// Этот метод вызывается каждый раз, когда ребёнок пытается открыть
    /// заблокированное приложение (например, Instagram, TikTok, игру и т.д.).
    ///
    /// - Parameter application: Объект `Application`, содержащий информацию
    ///   о заблокированном приложении. Содержит:
    ///   - `localizedDisplayName`: Название приложения (например, "Instagram")
    ///   - `bundleIdentifier`: Bundle ID (например, "com.instagram.ios")
    ///   - `token`: Непрозрачный токен для идентификации
    ///
    /// - Returns: `ShieldConfiguration` — структура, описывающая внешний вид щита.
    ///
    /// ЗАМЕТКА: Apple кэширует ShieldConfiguration. Если вы измените этот код,
    /// изменения могут появиться не сразу — может потребоваться перезагрузка устройства.
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        // Формируем подзаголовок с названием заблокированного приложения.
        // `application.localizedDisplayName` может быть nil, если система
        // не смогла определить название (редкий случай).
        let appName = application.localizedDisplayName ?? "Это приложение"

        // Создаём и возвращаем конфигурацию щита с помощью вспомогательного метода.
        // Все 4 метода configuration() используют один и тот же вспомогательный метод
        // для единообразного внешнего вида, но с разными подзаголовками.
        return buildShieldConfiguration(
            title: "Приложение ограничено",
            subtitle: "\(appName) заблокировано FamilyGuard. Обратитесь к родителю для разблокировки."
        )
    }

    // MARK: - Блокировка приложения в категории

    /// Вызывается Apple, когда нужно показать щит для приложения,
    /// заблокированного как ЧАСТЬ КАТЕГОРИИ.
    ///
    /// Отличие от предыдущего метода: здесь приложение заблокировано не поимённо,
    /// а потому что его категория (например, «Игры» или «Социальные сети»)
    /// была заблокирована целиком.
    ///
    /// - Parameter application: Конкретное приложение, для которого показывается щит.
    /// - Parameter category: Категория, из-за которой приложение заблокировано.
    ///   `ActivityCategory` содержит `localizedDisplayName` (например, "Games").
    ///
    /// - Returns: `ShieldConfiguration` с информацией о категории в подзаголовке.
    override func configuration(
        shielding application: Application,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        // Получаем название категории для отображения в подзаголовке.
        let categoryName = category.localizedDisplayName ?? "Эта категория"
        let appName = application.localizedDisplayName ?? "Это приложение"

        return buildShieldConfiguration(
            title: "Категория ограничена",
            subtitle: "\(appName) заблокировано, так как категория «\(categoryName)» ограничена FamilyGuard."
        )
    }

    // MARK: - Блокировка веб-домена

    /// Вызывается Apple, когда нужно показать щит для ЗАБЛОКИРОВАННОГО ВЕБ-ДОМЕНА.
    ///
    /// Работает в Safari и других браузерах, поддерживающих Screen Time API.
    /// Например, если родитель заблокировал "youtube.com", при попытке зайти
    /// на этот сайт ребёнок увидит этот экран блокировки.
    ///
    /// - Parameter webDomain: Объект `WebDomain`, содержащий информацию о домене.
    ///   Содержит `domain` (строка, например "youtube.com").
    ///
    /// - Returns: `ShieldConfiguration` для веб-домена.
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        // Получаем название домена для отображения.
        // `webDomain.domain` — это строка с доменным именем (например, "youtube.com").
        let domainName = webDomain.domain ?? "Этот сайт"

        return buildShieldConfiguration(
            title: "Сайт ограничен",
            subtitle: "\(domainName) заблокирован FamilyGuard. Обратитесь к родителю для разблокировки."
        )
    }

    // MARK: - Блокировка веб-домена в категории

    /// Вызывается Apple, когда нужно показать щит для веб-домена,
    /// заблокированного как ЧАСТЬ КАТЕГОРИИ.
    ///
    /// Например, если родитель заблокировал категорию «Развлечения»,
    /// все сайты из этой категории (YouTube, Netflix и т.д.) будут заблокированы.
    ///
    /// - Parameter webDomain: Конкретный веб-домен.
    /// - Parameter category: Категория, из-за которой домен заблокирован.
    ///
    /// - Returns: `ShieldConfiguration` с информацией о категории.
    override func configuration(
        shielding webDomain: WebDomain,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        let categoryName = category.localizedDisplayName ?? "Эта категория"
        let domainName = webDomain.domain ?? "Этот сайт"

        return buildShieldConfiguration(
            title: "Категория сайтов ограничена",
            subtitle: "\(domainName) заблокирован, так как категория «\(categoryName)» ограничена FamilyGuard."
        )
    }

    // MARK: - Вспомогательный метод построения конфигурации

    /// Создаёт единообразную конфигурацию экрана блокировки (shield).
    ///
    /// Этот приватный метод инкапсулирует всю логику визуального оформления щита,
    /// чтобы все 4 переопределённых метода выглядели одинаково и различались
    /// только текстом заголовка и подзаголовка.
    ///
    /// - Parameter title: Основной заголовок щита (например, "Приложение ограничено").
    /// - Parameter subtitle: Подзаголовок с деталями (название приложения/сайта/категории).
    ///
    /// - Returns: Полностью сконфигурированный `ShieldConfiguration`.
    ///
    /// Визуальная структура щита (сверху вниз):
    /// ┌─────────────────────────────┐
    /// │         [Фоновое размытие]  │
    /// │                             │
    /// │          ⏳ (иконка)         │
    /// │                             │
    /// │    Приложение ограничено     │  ← title (белый, жирный)
    /// │                             │
    /// │  Instagram заблокировано     │  ← subtitle (серый)
    /// │  FamilyGuard...             │
    /// │                             │
    /// │     ┌──────────────┐        │
    /// │     │    Закрыть   │        │  ← primary button (белый на индиго)
    /// │     └──────────────┘        │
    /// │                             │
    /// │       Узнать больше         │  ← secondary button (серый текст)
    /// │                             │
    /// └─────────────────────────────┘
    private func buildShieldConfiguration(
        title: String,
        subtitle: String
    ) -> ShieldConfiguration {

        // Создаём иконку из SF Symbols.
        //
        // SF Symbols — это библиотека из 5000+ векторных иконок от Apple,
        // встроенная в iOS. Они масштабируются без потери качества и
        // автоматически адаптируются под Dynamic Type (размер шрифта).
        //
        // "hourglass" — иконка песочных часов, символизирующая истёкшее время.
        // Если по какой-то причине иконка не найдена (невозможно в iOS 14+),
        // используем fallback "xmark.circle" — крестик в круге.
        let shieldIcon = UIImage(systemName: "hourglass") ?? UIImage(systemName: "xmark.circle")!

        // Настраиваем ЗАГОЛОВОК щита.
        //
        // ShieldConfiguration.Label — это структура с двумя свойствами:
        // - text: String — текст для отображения
        // - color: UIColor — цвет текста
        //
        // Используем белый цвет (.white), потому что наш фон — тёмное размытие.
        // На тёмном фоне белый текст обеспечивает максимальный контраст и читаемость.
        let titleLabel = ShieldConfiguration.Label(
            text: title,
            color: .white   // Белый цвет текста для контраста с тёмным фоном
        )

        // Настраиваем ПОДЗАГОЛОВОК щита.
        //
        // Подзаголовок содержит больше деталей (название приложения, причина блокировки).
        // Используем светло-серый цвет (.lightGray), чтобы визуально отделить его
        // от заголовка — подзаголовок менее важен и не должен конкурировать за внимание.
        let subtitleLabel = ShieldConfiguration.Label(
            text: subtitle,
            color: .lightGray   // Серый — менее контрастный, для вторичной информации
        )

        // Настраиваем ОСНОВНУЮ КНОПКУ (Primary Button).
        //
        // Это главная кнопка действия — «Закрыть». При нажатии на неё
        // ShieldActionDelegate (в другом расширении) обработает действие.
        // По умолчанию мы закрываем приложение (возврат на домашний экран).
        //
        // Дизайн: белый текст на индиго фоне. Индиго (#4B0082) — это
        // цвет бренда FamilyGuard, создающий ощущение авторитетности и надёжности.
        let primaryButton = ShieldConfiguration.Label(
            text: "Закрыть",
            color: .white   // Белый текст на цветном фоне кнопки
        )

        // Настраиваем ВТОРИЧНУЮ КНОПКУ (Secondary Button).
        //
        // Менее заметная кнопка для дополнительного действия.
        // «Узнать больше» может открыть объяснение, почему приложение заблокировано,
        // или показать оставшееся время до разблокировки.
        // Серый цвет делает её менее заметной, чем основную кнопку.
        let secondaryButton = ShieldConfiguration.Label(
            text: "Узнать больше",
            color: .systemGray   // Системный серый — адаптируется к теме оформления
        )

        // Собираем и возвращаем финальную конфигурацию щита.
        //
        // ShieldConfiguration — это immutable (неизменяемая) структура.
        // После создания её нельзя изменить — нужно создавать новую.
        //
        // Параметры:
        // - backgroundBlurStyle: Стиль размытия фона.
        //   .systemThickMaterialDark — тёмное плотное размытие, как в Control Center.
        //   Другие варианты: .systemThinMaterial, .systemUltraThinMaterial и т.д.
        //   «Dark» означает, что размытие всегда тёмное, независимо от темы устройства.
        //
        // - backgroundColor: Дополнительный цвет фона поверх размытия.
        //   Мы используем полупрозрачный чёрный (.black.withAlphaComponent(0.3))
        //   для дополнительного затемнения и создания эффекта «занавеса».
        //
        // - icon: Иконка, отображаемая в центре щита (наши песочные часы).
        //
        // - title, subtitle: Текстовые метки, настроенные выше.
        //
        // - primaryButtonLabel, primaryButtonBackgroundColor:
        //   Текст и фон основной кнопки. .systemIndigo — насыщенный фиолетово-синий.
        //
        // - secondaryButtonLabel: Текст вторичной кнопки (без отдельного фона).
        return ShieldConfiguration(
            backgroundBlurStyle: .systemThickMaterialDark,
            backgroundColor: UIColor.black.withAlphaComponent(0.3),
            icon: shieldIcon,
            title: titleLabel,
            subtitle: subtitleLabel,
            primaryButtonLabel: primaryButton,
            primaryButtonBackgroundColor: .systemIndigo,
            secondaryButtonLabel: secondaryButton
        )
    }
}
