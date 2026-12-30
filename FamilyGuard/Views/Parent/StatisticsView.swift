import SwiftUI
import FamilyControls
import DeviceActivity

/// The report extension renders activity. This view never reads raw usage data.
struct StatisticsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var familyControlsService: FamilyControlsService
    @ObservedObject private var language = LocalizationManager.shared

    @State private var limits: [AppLimit] = []
    @State private var schedules: [BlockSchedule] = []
    @State private var reportID = UUID()
    @State private var reportDay = Calendar.current.startOfDay(for: Date())

    private var currentDay: DateInterval {
        Calendar.current.dateInterval(of: .day, for: reportDay)
            ?? DateInterval(start: reportDay, duration: 86_400)
    }

    var body: some View {
        List {
            Section {
                Text(language.tr("Отчёт показывает использование только этого iPhone за сегодня.",
                                 "This report shows usage on this iPhone today."))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                #if targetEnvironment(simulator)
                unavailable(language.tr("Отчёт Screen Time проверяется на физическом iPhone.",
                                        "Screen Time reports must be checked on a physical iPhone."))
                #else
                if familyControlsService.isAuthorized {
                    DeviceActivityReport(.init("totalActivity"),
                                         filter: DeviceActivityFilter(segment: .daily(during: currentDay)))
                        .frame(minHeight: 320)
                        .id(reportID)
                } else {
                    unavailable(language.tr("Разрешите доступ к Экранному времени на этом iPhone, чтобы увидеть отчёт.",
                                            "Allow Screen Time access on this iPhone to see the report."))
                }
                #endif
            } header: {
                Text(language.tr("Активность сегодня", "Today's activity"))
            }

            Section(language.tr("Дневные лимиты этого iPhone", "Daily limits on this iPhone")) {
                if limits.isEmpty {
                    Text(language.tr("Лимиты не заданы", "No limits configured"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(limits) { limit in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(limit.name)
                                Text(limit.formattedLimit).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: limit.isEnabled ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(limit.isEnabled ? .green : .secondary)
                        }
                    }
                }
            }

            Section(language.tr("Расписания этого iPhone", "Schedules on this iPhone")) {
                if schedules.isEmpty {
                    Text(language.tr("Расписания не заданы", "No schedules configured"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(schedules) { schedule in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(schedule.name)
                                Text(schedule.formattedTimeRange).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: schedule.isEnabled && !schedule.isExpiredOneTime()
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(schedule.isEnabled && !schedule.isExpiredOneTime()
                                                 ? .green : .secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(language.tr("Статистика", "Statistics"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(language.tr("Обновить отчёт", "Refresh report"))
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in refresh() }
        .onChange(of: scenePhase) { if $0 == .active { refresh() } }
        .onChange(of: familyControlsService.authorizationStatus) { _ in refresh() }
    }

    private func unavailable(_ message: String) -> some View {
        Label(message, systemImage: "info.circle")
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private func refresh() {
        reportDay = Calendar.current.startOfDay(for: Date())
        reportID = UUID()
        limits = AppGroupStorage.shared.loadLimits()
        schedules = AppGroupStorage.shared.loadSchedules()
    }
}
