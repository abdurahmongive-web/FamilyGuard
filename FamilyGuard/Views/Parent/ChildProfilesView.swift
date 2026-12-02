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
    @ObservedObject private var localizationManager = LocalizationManager.shared

    @State private var showAddSheet = false
    @State private var editingProfile: ChildProfile?
    @State private var showProLimitAlert = false
    @State private var showCannotDeleteLastAlert = false

    public init() {}

    public var body: some View {
        List {
            Section {
                planStatusCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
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
                        showProLimitAlert = true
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
            }
        }
        .navigationTitle(localizationManager.tr("Профили детей", "Child Profiles"))
        .sheet(isPresented: $showAddSheet) {
            ChildProfileEditorSheet(profileToEdit: nil) { name, age, symbol, color in
                _ = childProfileService.addProfile(
                    name: name,
                    age: age,
                    avatarSymbol: symbol,
                    color: color
                )
            }
        }
        .sheet(item: $editingProfile) { profile in
            ChildProfileEditorSheet(profileToEdit: profile) { name, age, symbol, color in
                var updated = profile
                updated.name = name
                updated.age = age
                updated.avatarSymbol = symbol
                updated.color = color
                childProfileService.updateProfile(updated)
            }
        }
        .alert(
            localizationManager.tr("Нужна подписка FamilyGuard Pro", "FamilyGuard Pro Required"),
            isPresented: $showProLimitAlert
        ) {
            Button(localizationManager.tr("Понятно", "OK"), role: .cancel) { }
        } message: {
            Text(localizationManager.tr(
                "В бесплатной версии можно добавить 1 ребёнка. Подписка Pro ($4.99/мес) открывает добавление нескольких детей и отключает рекламу для родителей (экран оплаты добавим на следующем этапе).",
                "The free tier allows 1 child profile. Pro ($4.99/mo) unlocks multiple children and removes guardian ads (paywall will be connected next)."
            ))
        }
        .alert(
            localizationManager.tr("Нельзя удалить единственный профиль", "Cannot Delete Only Profile"),
            isPresented: $showCannotDeleteLastAlert
        ) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(localizationManager.tr(
                "В приложении должен оставаться хотя бы один профиль ребёнка.",
                "At least one child profile must remain."
            ))
        }
    }

    @MainActor
    private var planStatusCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((childProfileService.isProUnlocked ? Color.orange : Color.blue).opacity(0.14))
                    .frame(width: 46, height: 46)
                Image(systemName: childProfileService.isProUnlocked ? "crown.fill" : "person.crop.circle.badge.checkmark")
                    .foregroundColor(childProfileService.isProUnlocked ? .orange : .blue)
                    .font(.title3)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(childProfileService.isProUnlocked
                     ? localizationManager.tr("FamilyGuard Pro активен", "FamilyGuard Pro Active")
                     : localizationManager.tr("Бесплатный тариф: 1 ребёнок", "Free Plan: 1 Child"))
                    .font(.subheadline)
                    .fontWeight(.bold)

                Text(childProfileService.isProUnlocked
                     ? localizationManager.tr(
                        "Безлимитные профили детей и отсутствие рекламы",
                        "Unlimited child profiles and ad-free guardian experience"
                     )
                     : localizationManager.tr(
                        "Профилей: \(childProfileService.profiles.count) из \(ChildProfileService.freeChildLimit). 2+ детей — в Pro",
                        "Profiles: \(childProfileService.profiles.count) of \(ChildProfileService.freeChildLimit). 2+ children with Pro"
                     ))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    @MainActor
    private func profileRow(_ profile: ChildProfile) -> some View {
        let isActive = childProfileService.activeProfile?.id == profile.id

        return HStack(spacing: 14) {
            Button {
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
                if !childProfileService.deleteProfile(id: profile.id) {
                    showCannotDeleteLastAlert = true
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
    let onSave: (String, Int?, String, ChildProfile.ProfileColor) -> Void

    @State private var name: String = ""
    @State private var hasAge: Bool = false
    @State private var age: Int = 10
    @State private var selectedSymbol: String = "face.smiling.fill"
    @State private var selectedColor: ChildProfile.ProfileColor = .blue

    init(
        profileToEdit: ChildProfile?,
        onSave: @escaping (String, Int?, String, ChildProfile.ProfileColor) -> Void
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
            .navigationTitle(profileToEdit == nil
                             ? localizationManager.tr("Новый профиль", "New Profile")
                             : localizationManager.tr("Редактировать профиль", "Edit Profile"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Отмена", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localizationManager.tr("Сохранить", "Save")) {
                        onSave(name, hasAge ? age : nil, selectedSymbol, selectedColor)
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(!canSave)
                }
            }
        }
    }
}
