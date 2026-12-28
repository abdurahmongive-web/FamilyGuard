// ChildProfilesView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран управления профилями детей для опекуна.
// Показывает список профилей, позволяет переключать активный профиль,
// редактировать данные и ограничивает добавление 2+ детей подпиской Pro.

import SwiftUI

public struct ChildProfilesView: View {
    @EnvironmentObject private var childProfileService: ChildProfileService
    @EnvironmentObject private var subscriptionService: SubscriptionService
    @ObservedObject private var localizationManager = LocalizationManager.shared

    @State private var showAddSheet = false
    @State private var editingProfile: ChildProfile?
    @State private var showPaywall = false
    @State private var showCannotDeleteAlert = false

    public init() {}

    public var body: some View {
        List {
            Section {
                planStatusCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            if childProfileService.storageError {
                Text(localizationManager.tr("Не удалось прочитать профили. Изменения приостановлены до повторной загрузки.",
                                            "Could not read profiles. Changes are paused until the next successful load."))
                    .foregroundStyle(.red)
            }

            Section(header: Text(localizationManager.tr("Профили детей", "Child Profiles"))) {
                ForEach(childProfileService.profiles) { profile in
                    profileRow(profile)
                }
            }

            Section {
                Button {
                    if childProfileService.canAddAnotherChild {
                        showAddSheet = true
                    } else {
                        showPaywall = true
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: childProfileService.canAddAnotherChild ? "plus.circle.fill" : "crown.fill")
                            .foregroundColor(childProfileService.canAddAnotherChild ? .blue : .orange)
                            .font(.title3)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(localizationManager.tr("Добавить ребёнка", "Add Child"))
                                .font(.headline)
                                .foregroundColor(childProfileService.canAddAnotherChild ? .blue : .primary)

                            if !childProfileService.canAddAnotherChild {
                                Text(localizationManager.tr(
                                    "2 и более детей доступны в FamilyGuard Pro",
                                    "2+ children require FamilyGuard Pro"
                                ))
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            }
                        }

                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("addChildProfile")
            }
        }
        .disabled(childProfileService.storageError)
        .navigationTitle(localizationManager.tr("Профили детей", "Child Profiles"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAddSheet) {
            ChildProfileEditorSheet(profileToEdit: nil) { name, age, symbol, color in
                guard let session = GuardianActions.current else { return false }
                await subscriptionService.updateCustomerProductStatus()
                guard !Task.isCancelled, session == GuardianActions.current else { return false }
                return childProfileService.addProfile(
                    name: name,
                    age: age,
                    avatarSymbol: symbol,
                    color: color
                )
            }
        }
        .sheet(item: $editingProfile) { profile in
            ChildProfileEditorSheet(profileToEdit: profile) { name, age, symbol, color in
                guard GuardianActions.current != nil else { return false }
                var updated = profile
                updated.name = name
                updated.age = age
                updated.avatarSymbol = symbol
                updated.color = color
                childProfileService.updateProfile(updated)
                return true
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
        .alert(
            localizationManager.tr("Не удалось удалить профиль", "Cannot delete profile"),
            isPresented: $showCannotDeleteAlert
        ) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(localizationManager.tr(
                "Оставьте хотя бы один профиль. Перед удалением связанного профиля отмените приглашение или завершите отключение iPhone.",
                "Keep at least one profile. Cancel the invitation or finish disconnecting the iPhone before deleting its profile."
            ))
        }
    }

    @MainActor
    private var planStatusCard: some View {
        FamilySummary {
            SummaryHeading(icon: subscriptionService.isPro ? "crown.fill" : "person.2.fill",
                           title: localizationManager.tr("Моя семья", "My family"),
                           value: subscriptionService.planLabel)
            Text(subscriptionService.isPro
                 ? localizationManager.tr("Безлимитные профили детей и отсутствие рекламы", "Unlimited child profiles and ad-free guardian experience")
                 : localizationManager.tr("Сохранено профилей — \(childProfileService.profiles.count). Для добавления второго и следующих нужен Pro.",
                                          "Saved profiles — \(childProfileService.profiles.count). Adding more than one requires Pro."))
                .font(.subheadline)
        }
    }

    @MainActor
    private func profileRow(_ profile: ChildProfile) -> some View {
        let isActive = childProfileService.activeProfile?.id == profile.id

        return HStack(spacing: 14) {
            Button {
                guard GuardianActions.current != nil else { return }
                childProfileService.selectActiveProfile(id: profile.id)
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(profile.color.swiftUIColor.opacity(0.15))
                            .frame(width: 44, height: 44)
                        Image(systemName: profile.avatarSymbol)
                            .foregroundColor(profile.color.swiftUIColor)
                            .font(.title3)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.headline)
                                .foregroundColor(.primary)

                            if isActive {
                                Text(localizationManager.tr("Активный", "Active"))
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.15))
                                    .foregroundColor(.green)
                                    .cornerRadius(6)
                            }
                        }

                        if let age = profile.age {
                            Text(localizationManager.tr("Возраст: \(age)", "Age: \(age)"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            Text(localizationManager.tr("Нажмите, чтобы выбрать", "Tap to select"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer()
                }
            }
            .buttonStyle(PlainButtonStyle())

            Button {
                editingProfile = profile
            } label: {
                Image(systemName: "pencil.circle.fill")
                    .font(.title3)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(localizationManager.tr("Редактировать профиль", "Edit Profile"))
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                guard GuardianActions.current != nil else { return }
                if !childProfileService.deleteProfile(id: profile.id) {
                    showCannotDeleteAlert = true
                }
            } label: {
                Label(localizationManager.tr("Удалить", "Delete"), systemImage: "trash")
            }
        }
    }
}

private struct ChildProfileEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var localizationManager = LocalizationManager.shared

    let profileToEdit: ChildProfile?
    let onSave: @MainActor (String, Int?, String, ChildProfile.ProfileColor) async -> Bool

    @State private var saving = false
    @State private var saveFailed = false
    @State private var name: String = ""
    @State private var hasAge: Bool = false
    @State private var age: Int = 10
    @State private var selectedSymbol: String = "face.smiling.fill"
    @State private var selectedColor: ChildProfile.ProfileColor = .blue

    init(
        profileToEdit: ChildProfile?,
        onSave: @escaping @MainActor (String, Int?, String, ChildProfile.ProfileColor) async -> Bool
    ) {
        self.profileToEdit = profileToEdit
        self.onSave = onSave
        _name = State(initialValue: profileToEdit?.name ?? "")
        _hasAge = State(initialValue: profileToEdit?.age != nil)
        _age = State(initialValue: profileToEdit?.age ?? 10)
        _selectedSymbol = State(initialValue: profileToEdit?.avatarSymbol ?? "face.smiling.fill")
        _selectedColor = State(initialValue: profileToEdit?.color ?? .blue)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(localizationManager.tr("Имя ребёнка", "Child's Name"))) {
                    TextField(localizationManager.tr("Например: Амир или София", "e.g. Alex or Emma"), text: $name)
                        .onChange(of: name) { newValue in
                            if newValue.count > 32 {
                                name = String(newValue.prefix(32))
                            }
                        }

                    Toggle(localizationManager.tr("Указать возраст", "Specify Age"), isOn: $hasAge)
                    if hasAge {
                        Stepper(
                            localizationManager.tr("Возраст: \(age) лет", "Age: \(age) years"),
                            value: $age,
                            in: 3...18
                        )
                    }
                }

                Section(header: Text(localizationManager.tr("Иконка", "Avatar Icon"))) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                        ForEach(ChildProfile.availableSymbols, id: \.self) { symbol in
                            Button {
                                selectedSymbol = symbol
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(selectedSymbol == symbol ? selectedColor.swiftUIColor.opacity(0.2) : Color(uiColor: .tertiarySystemFill))
                                        .frame(height: 50)
                                    Image(systemName: symbol)
                                        .font(.title2)
                                        .foregroundColor(selectedSymbol == symbol ? selectedColor.swiftUIColor : .secondary)
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(selectedSymbol == symbol ? selectedColor.swiftUIColor : Color.clear, lineWidth: 2)
                                )
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section(header: Text(localizationManager.tr("Цвет профиля", "Profile Color"))) {
                    HStack(spacing: 14) {
                        ForEach(ChildProfile.ProfileColor.allCases, id: \.self) { colorOption in
                            Button {
                                selectedColor = colorOption
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(colorOption.swiftUIColor)
                                        .frame(width: 34, height: 34)
                                    if selectedColor == colorOption {
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .alert(localizationManager.tr("Не удалось добавить профиль", "Could not add profile"), isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(localizationManager.tr("Проверьте подписку Pro. Для дополнительного профиля нужен активный доступ.",
                                            "Check your Pro subscription. Adding another profile requires active access."))
            }
            .navigationTitle(profileToEdit == nil
                             ? localizationManager.tr("Новый профиль", "New Profile")
                             : localizationManager.tr("Редактировать профиль", "Edit Profile"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Отмена", "Cancel")) { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localizationManager.tr("Сохранить", "Save")) {
                        guard !saving else { return }
                        saving = true
                        Task {
                            let saved = await onSave(name, hasAge ? age : nil, selectedSymbol, selectedColor)
                            saving = false
                            if saved { dismiss() } else { saveFailed = true }
                        }
                    }
                    .fontWeight(.bold)
                    .disabled(!canSave || saving)
                }
            }
        }
    }
}
