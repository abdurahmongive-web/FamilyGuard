// ChildProfile.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Модель профиля ребёнка (имя, возраст, иконка и цвет).
// В бесплатной версии поддерживается 1 профиль ребёнка;
// 2 и более профилей открываются по подписке FamilyGuard Pro.

import Foundation
import SwiftUI

public struct ChildProfile: Identifiable, Codable, Equatable {

    public enum ProfileColor: String, Codable, CaseIterable {
        case blue
        case green
        case orange
        case purple
        case pink
        case teal

        public var swiftUIColor: Color {
            switch self {
            case .blue: return .blue
            case .green: return .green
            case .orange: return .orange
            case .purple: return .purple
            case .pink: return .pink
            case .teal: return .teal
            }
        }
    }

    public static let availableSymbols: [String] = [
        "face.smiling.fill",
        "star.fill",
        "bolt.fill",
        "hare.fill",
        "book.fill",
        "gamecontroller.fill",
        "music.note",
        "paintbrush.fill"
    ]

    public let id: UUID
    public var name: String
    public var age: Int?
    public var avatarSymbol: String
    public var color: ProfileColor
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        age: Int? = nil,
        avatarSymbol: String = "face.smiling.fill",
        color: ProfileColor = .blue,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.age = age
        self.avatarSymbol = Self.availableSymbols.contains(avatarSymbol) ? avatarSymbol : "face.smiling.fill"
        self.color = color
        self.createdAt = createdAt
    }
}
