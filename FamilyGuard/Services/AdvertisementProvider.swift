// AdvertisementProvider.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Абстракция для будущей рекламы.
//
// Сейчас рекламы нет — используется MockAdvertisementProvider (пустой).
// В будущем его можно заменить на реальный рекламный SDK (Google AdMob и т.д.)
//
// КРИТИЧЕСКОЕ ПРАВИЛО:
// Рекламный SDK НИКОГДА не должен получать доступ к:
// - Screen Time данным
// - FamilyActivitySelection (какие приложения выбраны)
// - DeviceActivity данным (сколько времени использовано)
// - Поведению ребёнка
//
// Реклама должна быть полностью ИЗОЛИРОВАНА от данных родительского контроля.

import SwiftUI

/// Протокол для провайдера рекламы.
///
/// Любой рекламный SDK должен реализовать этот протокол.
/// Это позволяет легко заменить один SDK на другой,
/// не меняя остальной код приложения.
protocol AdvertisementProvider {
    /// Загружает рекламный баннер.
    /// Возвращает SwiftUI View с рекламой.
    func loadBanner() -> AnyView
    
    /// Готова ли реклама к показу.
    var isReady: Bool { get }
}

/// Пустой провайдер рекламы (для MVP).
///
/// Не показывает никакой рекламы.
/// Заменится на реальный провайдер в будущем.
final class MockAdvertisementProvider: AdvertisementProvider {
    
    var isReady: Bool { false }
    
    func loadBanner() -> AnyView {
        // Возвращаем пустой View — рекламы пока нет
        AnyView(EmptyView())
    }
}

/// Контейнер для рекламного баннера.
///
/// Используется в UI для показа рекламы.
/// Если реклама не готова — ничего не показывает.
struct BannerView: View {
    let provider: AdvertisementProvider
    
    init(provider: AdvertisementProvider = MockAdvertisementProvider()) {
        self.provider = provider
    }
    
    var body: some View {
        if provider.isReady {
            provider.loadBanner()
        }
        // Если реклама не готова, ничего не показываем
    }
}
