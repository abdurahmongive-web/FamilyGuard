// PaywallView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран подписки FamilyGuard Pro ($4.99/мес):
// - Снимает лимит 1 ребёнка (разрешает 2+ профилей детей)
// - Отключает рекламу у родителей
// - Включает кнопку «Восстановить покупки» и системное окно Apple Offer Codes («Ввести промокод»)
// - Содержит условия автопродления и встроенные Условия использования / Политику конфиденциальности

import SwiftUI
import StoreKit

public struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var subscriptionService: SubscriptionService
    @ObservedObject private var localizationManager = LocalizationManager.shared

    @State private var showOfferCodeSheet = false
    @State private var showManageSubscriptions = false
    @State private var activeLegalDoc: LegalDocumentType?

    public init() {}

    @MainActor
    private var formattedMonthlyPrice: String {
        if let product = subscriptionService.monthlyProduct {
            return localizationManager.tr("\(product.displayPrice) / месяц", "\(product.displayPrice) / month")
        }
        return subscriptionService.isLoadingProduct
            ? localizationManager.tr("Загрузка…", "Loading…")
            : localizationManager.tr("Нет цены", "Price unavailable")
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    headerCard

                    benefitsCard

                    if subscriptionService.isPro {
                        activeProBanner
                    } else if subscriptionService.access == .free {
                        pricingAndPurchaseCard
                    } else if subscriptionService.access == .unconfirmed {
                        Text(subscriptionService.planLabel).foregroundStyle(.orange)
                        Button(localizationManager.tr("Проверить ещё раз", "Check again")) {
                            subscriptionService.refreshStatus()
                        }
                    } else {
                        ProgressView(subscriptionService.planLabel)
                    }

                    secondaryActionsSection

                    if let message = subscriptionService.statusMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundColor(subscriptionService.isErrorMessage ? .red : .secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }

                    legalFooter
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(localizationManager.tr("FamilyGuard Pro", "FamilyGuard Pro"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Закрыть", "Close")) {
                        dismiss()
                    }
                }
            }
            .task {
                subscriptionService.clearMessage()
                subscriptionService.refreshStatus()
                await subscriptionService.loadProducts()
            }
            .manageSubscriptionsSheet(isPresented: $showManageSubscriptions)
            .onChange(of: showManageSubscriptions) { presented in
                if !presented { subscriptionService.refreshStatus() }
            }
            .offerCodeRedemption(isPresented: $showOfferCodeSheet) { result in
                Task {
                    await subscriptionService.handleOfferCodeResult(result)
                }
            }
            .sheet(item: $activeLegalDoc) { doc in
                LegalDocumentSheet(docType: doc, localizationManager: localizationManager)
            }
        }
    }

    // MARK: - Sections

    @MainActor
    private var headerCard: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.blue, .indigo],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 78, height: 78)
                Image(systemName: "crown.fill")
                    .font(.system(size: 34))
                    .foregroundColor(.yellow)
            }

            Text("FamilyGuard Pro")
                .font(.title.bold())

            Text(localizationManager.tr(
                "Защита всей семьи без ограничений и рекламы",
                "Unlimited family protection without ads"
            ))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    @MainActor
    private var benefitsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            benefitRow(
                icon: "person.2.fill",
                color: .blue,
                title: localizationManager.tr("2 и более профилей детей", "2+ Child Profiles"),
                subtitle: localizationManager.tr(
                    "В бесплатном тарифе доступен 1 ребёнок. Pro снимает это ограничение.",
                    "Free plan covers 1 child. Pro unlocks unlimited child profiles."
                )
            )

            Divider()

            benefitRow(
                icon: "nosign",
                color: .green,
                title: localizationManager.tr("Никакой рекламы у родителей", "Zero Ads for Parents"),
                subtitle: localizationManager.tr(
                    "Рекламные баннеры полностью убираются из Панели Опекуна (у детей рекламы нет никогда).",
                    "Removes all ad banners from Guardian Dashboard (children never see ads)."
                )
            )

            Divider()

            benefitRow(
                icon: "ticket.fill",
                color: .orange,
                title: localizationManager.tr("Поддержка промокодов Apple", "Apple Offer Codes Support"),
                subtitle: localizationManager.tr(
                    "Подарочный или VIP-код от разработчика активируется в одно нажатие.",
                    "Redeem developer offer codes safely through Apple's official sheet."
                )
            )
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func benefitRow(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(color.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .foregroundColor(color)
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.bold())
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
    }

    @MainActor
    private var activeProBanner: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 36))
                .foregroundColor(.green)
            Text(localizationManager.tr("Подписка FamilyGuard Pro активна", "FamilyGuard Pro is Active"))
                .font(.headline)
            if case let .active(until, grace) = subscriptionService.access {
                Text((grace ? localizationManager.tr("Льготный период до ", "Billing grace period until ")
                            : localizationManager.tr("Текущий оплаченный период до ", "Current subscription period until ")) + until.formatted())
                    .font(.caption)
                if grace {
                    Text(localizationManager.tr("Проверьте способ оплаты в App Store.", "Check your App Store payment method."))
                        .font(.caption)
                }
            }
            Text(localizationManager.tr(
                "Вы можете добавлять неограниченное число детей, а реклама полностью отключена.",
                "You can add unlimited child profiles and all guardian ads are removed."
            ))
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(Color.green.opacity(0.12))
        .cornerRadius(16)
    }

    @MainActor
    private var pricingAndPurchaseCard: some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(localizationManager.tr("Месячная подписка", "Monthly Subscription"))
                        .font(.headline)
                    Text(localizationManager.tr("Отмена в любой момент в настройках Apple ID", "Cancel anytime in Apple ID settings"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text(formattedMonthlyPrice)
                    .font(.headline.bold())
                    .foregroundColor(.blue)
            }

            Button {
                Task {
                    await subscriptionService.purchaseMonthly()
                }
            } label: {
                HStack(spacing: 8) {
                    if subscriptionService.isPurchasing {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "crown.fill")
                    }
                    Text(localizationManager.tr("Оформить FamilyGuard Pro", "Subscribe to FamilyGuard Pro"))
                        .fontWeight(.bold)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.blue)
                .cornerRadius(14)
            }
            .disabled(subscriptionService.isPurchasing || subscriptionService.isLoadingProduct || subscriptionService.monthlyProduct == nil)
            if subscriptionService.monthlyProduct == nil && !subscriptionService.isLoadingProduct {
                Text(localizationManager.tr("Не удалось загрузить тариф из App Store. Можно повторить попытку или восстановить покупки.",
                                            "Could not load the plan from the App Store. Retry or restore purchases."))
                    .font(.caption)
                Button(localizationManager.tr("Загрузить тариф снова", "Reload plan")) {
                    Task { await subscriptionService.loadProducts() }
                }
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    @MainActor
    private var secondaryActionsSection: some View {
        VStack(spacing: 10) {
            Button {
                showOfferCodeSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "giftcard.fill")
                    Text(localizationManager.tr("Ввести промокод", "Redeem Offer Code"))
                        .fontWeight(.semibold)
                }
                .foregroundColor(.orange)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Color.orange.opacity(0.12))
                .cornerRadius(12)
            }

            Button {
                Task {
                    await subscriptionService.restorePurchases()
                }
            } label: {
                Text(localizationManager.tr("Восстановить покупки", "Restore Purchases"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.blue)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
            }
            Button(localizationManager.tr("Управлять подписками в App Store", "Manage subscriptions in the App Store")) {
                showManageSubscriptions = true
            }
            .font(.subheadline)
        }
        .disabled(subscriptionService.isPurchasing)
    }

    @MainActor
    private var legalFooter: some View {
        VStack(spacing: 8) {
            Text(localizationManager.tr(
                "Оплата списывается с вашего аккаунта Apple ID после подтверждения покупки. Подписка продлевается автоматически, если не отключить автопродление минимум за 24 часа до окончания оплаченного периода.",
                "Payment will be charged to your Apple ID account at confirmation of purchase. Subscription automatically renews unless auto-renew is turned off at least 24 hours before the end of the current period."
            ))
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 16) {
                Button {
                    activeLegalDoc = .terms
                } label: {
                    Text(localizationManager.tr("Условия использования", "Terms of Use"))
                        .underline()
                        .font(.caption2)
                }

                Button {
                    activeLegalDoc = .privacy
                } label: {
                    Text(localizationManager.tr("Политика конфиденциальности", "Privacy Policy"))
                        .underline()
                        .font(.caption2)
                }
            }
            .foregroundColor(.secondary)
        }
        .padding(.top, 4)
        .padding(.bottom, 12)
    }
}

private enum LegalDocumentType: String, Identifiable {
    case privacy
    case terms

    var id: String { rawValue }
}

private struct LegalDocumentSheet: View {
    @Environment(\.dismiss) private var dismiss
    let docType: LegalDocumentType
    @ObservedObject var localizationManager: LocalizationManager

    @MainActor
    private var titleText: String {
        switch docType {
        case .privacy:
            return localizationManager.tr("Политика конфиденциальности", "Privacy Policy")
        case .terms:
            return localizationManager.tr("Условия использования", "Terms of Use")
        }
    }

    @MainActor
    private var bodyText: String {
        switch docType {
        case .privacy:
            return localizationManager.tr(
                """
                FamilyGuard уважает конфиденциальность вашей семьи.

                • Данные Screen Time и список выбранных приложений хранятся локально на устройстве с помощью системных фреймворков Apple (FamilyControls, ManagedSettings, DeviceActivity).
                • Разработчик не имеет доступа к списку ваших приложений, истории активности и перепискам.
                • Все PIN-коды и ключи восстановления защищены криптографической солью SHA-256 и хранятся в системном Keychain устройства.
                • Рекламные модули (в бесплатном тарифе) никогда не показываются детям и изолированы от данных родительского контроля.
                """,
                """
                FamilyGuard respects your family's privacy.

                • Screen Time rules and app selections remain local to your device using Apple's system frameworks (FamilyControls, ManagedSettings, DeviceActivity).
                • The developer never has access to your selected apps or personal usage history.
                • All PIN codes and recovery keys are salted with SHA-256 and stored in the device Keychain.
                • Advertising modules (in the free tier) are strictly isolated from parental control data and never shown on child screens.
                """
            )
        case .terms:
            return localizationManager.tr(
                """
                Условия использования FamilyGuard Pro

                • Подписка FamilyGuard Pro ($4.99 / месяц или эквивалент в вашей валюте) открывает добавление 2 и более профилей детей и отключает рекламу у родителей.
                • Оплата списывается через ваш аккаунт Apple ID.
                • Подписка продлевается автоматически, если не отключить автопродление минимум за 24 часа до конца оплаченного периода в Настройках Apple ID.
                • Промокоды (Offer Codes) активируются через официальную систему Apple.
                """,
                """
                FamilyGuard Pro Terms of Use

                • FamilyGuard Pro ($4.99 / month or local currency equivalent) unlocks 2+ child profiles and removes guardian ads.
                • Payment is charged to your Apple ID account upon confirmation.
                • The subscription automatically renews unless auto-renew is canceled at least 24 hours before the end of the current period in your Apple ID settings.
                • Offer codes are redeemed through Apple's official redemption system.
                """
            )
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(bodyText)
                    .font(.body)
                    .foregroundColor(.primary)
                    .padding(20)
            }
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(localizationManager.tr("Готово", "Done")) {
                        dismiss()
                    }
                }
            }
        }
    }
}
