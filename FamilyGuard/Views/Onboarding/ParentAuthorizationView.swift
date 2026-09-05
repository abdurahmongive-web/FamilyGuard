// ParentAuthorizationView.swift
// FamilyGuard
//
// Экран авторизации для роли «Родитель».
// После того как пользователь выбрал роль «Родитель / Опекун»,
// ему необходимо предоставить приложению доступ к технологиям Screen Time
// (через фреймворк FamilyControls от Apple).
//
// Этот экран объясняет, зачем нужен доступ, и предоставляет кнопку «Authorize»,
// которая вызывает системный диалог авторизации.
//
// Возможные состояния экрана:
// 1. Начальное (idle) — описание + кнопка «Authorize»
// 2. Загрузка (loading) — индикатор загрузки (ProgressView) пока идёт авторизация
// 3. Ошибка (error) — сообщение об ошибке с кнопкой «Try Again»
// 4. Отказ (denied) — объяснение, как включить доступ в Настройках
// 5. Успех (success) — автоматический переход на ParentDashboard
//
// Архитектура: MVVM (View).

import SwiftUI // Декларативный UI-фреймворк Apple.

// MARK: - AuthorizationState

/// Перечисление (enum) описывает возможные состояния процесса авторизации.
///
/// `enum` в Swift — это тип, который может принимать одно из нескольких
/// заранее определённых значений (кейсов). В отличие от enum в некоторых других
/// языках, в Swift каждый кейс может иметь ассоциированные значения (associated values).
///
/// Мы используем этот enum, чтобы чётко управлять тем, какой UI показывать
/// пользователю в данный момент.
private enum AuthorizationState {
    /// Начальное состояние — пользователь ещё не нажал «Authorize».
    case idle
    /// Авторизация в процессе — показываем индикатор загрузки.
    case loading
    /// Авторизация завершилась успешно.
    case success
    /// Авторизация была отклонена (пользователь нажал «Don't Allow» в системном диалоге).
    case denied
    /// Произошла ошибка (сеть, неизвестная ошибка и т.д.).
    /// Ассоциированное значение `String` — текст ошибки для отображения пользователю.
    case error(String)
}

// MARK: - ParentAuthorizationView

struct ParentAuthorizationView: View {

    // MARK: - Зависимости (Environment Objects)

    /// Сервис FamilyControls — обёртка вокруг Apple FamilyControls framework.
    /// Содержит методы для запроса авторизации и свойства для отслеживания статуса.
    @EnvironmentObject var familyControlsService: FamilyControlsService

    /// Глобальное состояние приложения — для навигации после успешной авторизации.
    @EnvironmentObject var appState: AppState

    // MARK: - Внутреннее состояние

    /// Текущее состояние авторизации. `@State` делает это свойство реактивным —
    /// при каждом изменении `authState` SwiftUI пересчитывает `body` и обновляет UI.
    @State private var authState: AuthorizationState = .idle

    // MARK: - Тело представления

    var body: some View {

        // `ScrollView` — контейнер с прокруткой. Если контент не помещается на экран
        // (например, на устройствах с маленьким экраном или при крупном шрифте),
        // пользователь сможет прокрутить его вертикально.
        ScrollView {

            VStack(spacing: 24) {

                Spacer()
                    // `.frame(height: 40)` — фиксированная высота Spacer.
                    // Обычно Spacer занимает всё доступное пространство,
                    // но `.frame(height:)` ограничивает его конкретным значением.
                    .frame(height: 40)

                // ── Иконка ──

                // Большая иконка замка со щитом — символизирует безопасность и авторизацию.
                Image(systemName: "lock.shield")
                    .font(.system(size: 70, weight: .light))
                    .foregroundStyle(.blue)
                    // `// .symbolEffect(.pulse)` — мягкая пульсация иконки.
                    // .symbolEffect(.pulse)

                // ── Заголовок ──

                Text("Authorization Required")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)

                // ── Описание ──

                Text("FamilyGuard uses Apple's Screen Time technologies to help you manage your child's device. We need your permission to access Screen Time features.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                // ── Контент, зависящий от состояния ──

                // `switch` — оператор ветвления в Swift. Он проверяет текущее значение
                // `authState` и отображает соответствующий UI.
                //
                // В отличие от `if-else`, `switch` в Swift должен быть «исчерпывающим»
                // (exhaustive) — он обязан обработать ВСЕ возможные кейсы enum.
                // Если забыть какой-то кейс, компилятор выдаст ошибку.
                switch authState {

                case .idle:
                    // ── Начальное состояние: кнопка «Authorize» ──
                    authorizeButton

                case .loading:
                    // ── Состояние загрузки: индикатор + текст ──
                    loadingView

                case .success:
                    // ── Успех: зелёная галочка ──
                    successView

                case .denied:
                    // ── Отказ: объяснение + кнопка «Open Settings» ──
                    deniedView

                case .error(let message):
                    // ── Ошибка: сообщение + кнопка «Try Again» ──
                    // `let message` — «привязка» (binding) ассоциированного значения.
                    // Swift «распаковывает» строку ошибки из кейса `.error(String)`
                    // и делает её доступной как локальную переменную `message`.
                    errorView(message: message)
                }

                Spacer()
            }
        }
        // `.background(Color(.systemBackground))` — системный фон, адаптируется
        // к Light / Dark Mode автоматически.
        .background(Color(.systemBackground))
    }

    // MARK: - Подпредставления (Subviews)

    // Мы выносим каждое состояние в отдельное вычисляемое свойство (computed property).
    // Это делает `body` коротким и читаемым, а каждый «кусок» UI — переиспользуемым.

    /// Кнопка «Authorize» — отображается в начальном состоянии (idle).
    private var authorizeButton: some View {
        Button {
            // Запускаем процесс авторизации.
            // Мы оборачиваем асинхронный вызов в `Task { ... }`.
            //
            // `Task` — это конструкция Swift Concurrency (системы конкурентности Swift).
            // Она создаёт новую «задачу» — единицу асинхронной работы.
            // Внутри `Task` мы можем использовать `await` для вызова асинхронных функций.
            //
            // Зачем это нужно: `requestIndividualAuthorization()` — это `async`-функция,
            // которая обращается к системным API и ждёт ответа от пользователя
            // (системный диалог). Мы не можем вызвать `async`-функцию напрямую
            // из синхронного контекста (замыкание `Button`), поэтому создаём `Task`.
            Task {
                await performAuthorization()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                Text("Authorize")
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 32)
    }

    /// Индикатор загрузки — отображается во время авторизации.
    private var loadingView: some View {
        VStack(spacing: 16) {
            // `ProgressView()` — встроенный индикатор загрузки SwiftUI.
            // По умолчанию это крутящийся «спиннер» (circular progress indicator).
            ProgressView()
                // `.scaleEffect(1.5)` — масштабирует спиннер в 1.5 раза,
                // чтобы он был более заметным.
                .scaleEffect(1.5)
                // `.tint(.blue)` — задаёт цвет индикатора.
                .tint(.blue)

            Text("Requesting authorization...")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 20)
    }

    /// Экран успешной авторизации — зелёная галочка.
    private var successView: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 50))
                .foregroundStyle(.green)
                // `// .symbolEffect(.bounce)` — анимация «подпрыгивания» иконки.
                // .symbolEffect(.bounce)

            Text("Authorization successful!")
                .font(.headline)
                .foregroundStyle(.green)
        }
        .padding(.top, 20)
    }

    /// Экран отказа — пользователь не дал разрешение.
    private var deniedView: some View {
        VStack(spacing: 16) {
            // Иконка «перечёркнутый круг» — визуально показывает отказ.
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 50))
                .foregroundStyle(.orange)

            Text("Authorization Denied")
                .font(.headline)
                .foregroundStyle(.orange)

            // Подробное объяснение, как исправить ситуацию.
            Text("Screen Time access was denied. Please go to Settings → Screen Time → FamilyGuard and enable access to continue.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            // Кнопка «Открыть Настройки».
            Button {
                // Открываем системные настройки приложения.
                // `UIApplication.shared.open(...)` — метод UIKit, который открывает URL.
                // `URL(string: UIApplication.openSettingsURLString)` — специальный URL,
                // который ведёт в настройки текущего приложения в системных настройках iOS.
                if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(settingsURL)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gear")
                    Text("Open Settings")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 32)

            // Кнопка «Попробовать снова» — возвращает в начальное состояние.
            Button {
                withAnimation {
                    authState = .idle
                }
            } label: {
                Text("Try Again")
                    .fontWeight(.medium)
            }
            .padding(.top, 4)
        }
        .padding(.top, 20)
    }

    /// Экран ошибки — непредвиденная ошибка авторизации.
    ///
    /// - Parameter message: Текст ошибки для отображения.
    private func errorView(message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 50))
                .foregroundStyle(.red)

            Text("Authorization Failed")
                .font(.headline)
                .foregroundStyle(.red)

            // Отображаем текст ошибки, полученный от `familyControlsService`.
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            // Кнопка «Попробовать снова».
            Button {
                Task {
                    await performAuthorization()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise")
                    Text("Try Again")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 32)
        }
        .padding(.top, 20)
    }

    // MARK: - Бизнес-логика авторизации

    /// Выполняет запрос авторизации FamilyControls.
    ///
    /// Это `async`-функция — она может «приостанавливаться» (suspend) на время
    /// выполнения длительных операций (например, ожидания ответа пользователя
    /// в системном диалоге), не блокируя главный поток (main thread).
    ///
    /// `@MainActor` — атрибут, который гарантирует, что функция выполняется
    /// на главном потоке. Это важно, потому что обновления UI в iOS ВСЕГДА
    /// должны происходить на главном потоке. Если обновить `@State`-переменную
    /// из фонового потока, приложение может вести себя непредсказуемо или упасть.
    @MainActor
    private func performAuthorization() async {
        // Переключаем состояние на «загрузка» с анимацией.
        withAnimation {
            authState = .loading
        }

        // Вызываем метод сервиса для запроса авторизации.
        // `await` приостанавливает выполнение, пока метод не завершится.
        // Пользователь увидит системный диалог Screen Time, и функция будет ждать,
        // пока он нажмёт «Allow» или «Don't Allow».
        await familyControlsService.requestIndividualAuthorization()

        // После завершения проверяем результат.
        // `if let errorMessage = ...` — «опциональное связывание» (optional binding).
        // Если `familyControlsService.errorMessage` содержит значение (не `nil`),
        // оно присваивается переменной `errorMessage` и выполняется блок `if`.
        // Если значение `nil` (ошибки нет), выполняется блок `else`.
        if let errorMessage = familyControlsService.errorMessage {
            withAnimation {
                authState = .error(errorMessage)
            }
        } else if familyControlsService.authorizationStatus == .denied {
            // Авторизация отклонена пользователем.
            withAnimation {
                authState = .denied
            }
        } else if familyControlsService.authorizationStatus == .approved {
            // Авторизация успешна!
            withAnimation {
                authState = .success
            }

            // Ждём 1 секунду, чтобы пользователь увидел галочку «успех»,
            // а затем переходим на ParentDashboard.
            //
            // `try? await Task.sleep(for: .seconds(1))` — асинхронная пауза.
            // `try?` — игнорируем возможную ошибку (которая может возникнуть,
            // если задача была отменена). `for: .seconds(1)` — длительность паузы.
            try? await Task.sleep(for: .seconds(1))
            appState.proceedToParentDashboard()
        } else {
            // Неизвестный статус — показываем общую ошибку.
            withAnimation {
                authState = .error("An unexpected error occurred. Please try again.")
            }
        }
    }
}

// MARK: - Предварительный просмотр

#Preview {
    ParentAuthorizationView()
        .environmentObject(AppState())
        .environmentObject(FamilyControlsService.shared)
}
