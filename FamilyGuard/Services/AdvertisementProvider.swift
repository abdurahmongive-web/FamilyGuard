// AdvertisementProvider.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Абстракция рекламы ТОЛЬКО для интерфейса опекуна (ParentDashboardView).
// При активной подписке FamilyGuard Pro реклама полностью скрывается.
//
// КРИТИЧЕСКОЕ ПРАВИЛО:
// Рекламный SDK НИКОГДА не должен показываться в Views/Child/
// и не должен получать доступ к данным Screen Time / FamilyControls / DeviceActivity.

import SwiftUI

/// Протокол для провайдера рекламы.
/// Позволяет в одной точке подключить внешний SDK (AdMob / Yandex Ads) вместо встроенного промо-слота.
public protocol AdvertisementProvider {
    @MainActor
    func loadBanner(onUpgradeTapped: (() -> Void)?) -> AnyView

    var isReady: Bool { get }
}

/// Встроенный безопасный провайдер для бесплатного тарифа:
/// показывает компактный слот перехода на Pro (0 трекеров, 100% изоляция от детских данных),
/// пока не подключён внешний рекламный SDK.
public final class ParentPromoAdvertisementProvider: AdvertisementProvider {

    public var isReady: Bool { true }

    public init() {}

    @MainActor
    public func loadBanner(onUpgradeTapped: (() -> Void)?) -> AnyView {
        AnyView(
            Button {
                onUpgradeTapped?()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "crown.fill")
                        .foregroundColor(.orange)
                        .font(.subheadline)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(LocalizationManager.shared.tr(
                            "FamilyGuard Pro — без рекламы и 2+ детей",
                            "FamilyGuard Pro — Ad-free & 2+ children"
                        ))
                            .font(.caption.bold())
                            .foregroundColor(.primary)

                        Text(LocalizationManager.shared.tr(
                            "Нажмите, чтобы отключить рекламу или ввести промокод",
                            "Tap to remove ads or redeem an offer code"
                        ))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Text(LocalizationManager.shared.tr("Pro", "Pro"))
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.blue)
                        .cornerRadius(8)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .cornerRadius(12)
            }
            .buttonStyle(PlainButtonStyle())
        )
    }
}

/// Пустой провайдер (для тестов без UI-баннера).
public final class MockAdvertisementProvider: AdvertisementProvider {

    public var isReady: Bool { false }

    public init() {}

    @MainActor
    public func loadBanner(onUpgradeTapped: (() -> Void)?) -> AnyView {
        AnyView(EmptyView())
    }
}

/// Контейнер рекламного баннера (используется исключительно в ParentDashboardView).
@MainActor
public struct BannerView: View {
    let provider: AdvertisementProvider
    let onUpgradeTapped: (() -> Void)?
    @ObservedObject private var localizationManager = LocalizationManager.shared

    public init(
        provider: AdvertisementProvider = ParentPromoAdvertisementProvider(),
        onUpgradeTapped: (() -> Void)? = nil
    ) {
        self.provider = provider
        self.onUpgradeTapped = onUpgradeTapped
    }

    public var body: some View {
        if provider.isReady {
            provider.loadBanner(onUpgradeTapped: onUpgradeTapped)
        }
    }
}
