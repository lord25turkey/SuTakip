import SwiftUI
import Charts
import UserNotifications
import UIKit

@main
struct SuTakipApp: App {
    @StateObject private var store = WaterStore()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .preferredColorScheme(store.colorScheme)
        }
    }
}

enum DrinkType: String, CaseIterable, Codable, Identifiable {
    case water, mineral, herbal, tea, coffee, milk
    var id: String { rawValue }
    var name: String {
        switch self {
        case .water: return "Su"
        case .mineral: return "Maden Suyu"
        case .herbal: return "Bitki Çayı"
        case .tea: return "Çay"
        case .coffee: return "Kahve"
        case .milk: return "Süt / Ayran"
        }
    }
    var emoji: String {
        switch self {
        case .water: return "💧"
        case .mineral: return "🫧"
        case .herbal: return "🍵"
        case .tea: return "🫖"
        case .coffee: return "☕️"
        case .milk: return "🥛"
        }
    }
    var factor: Double {
        switch self {
        case .water, .mineral: return 1.0
        case .herbal: return 0.95
        case .milk: return 0.90
        case .tea: return 0.85
        case .coffee: return 0.80
        }
    }
    var color: Color {
        switch self {
        case .water: return .blue
        case .mineral: return .cyan
        case .herbal: return .green
        case .tea: return .orange
        case .coffee: return .brown
        case .milk: return .indigo
        }
    }
}

struct DrinkLog: Identifiable, Codable {
    var id = UUID()
    let type: DrinkType
    let amountMl: Int
    var date = Date()
    var effectiveMl: Int { Int((Double(amountMl) * type.factor).rounded()) }
}

enum ActivityLevel: String, CaseIterable, Codable, Identifiable {
    case low, medium, high
    var id: String { rawValue }
    var title: String { self == .low ? "Düşük" : (self == .medium ? "Orta" : "Yüksek") }
    var bonus: Int { self == .low ? 0 : (self == .medium ? 300 : 600) }
}

enum AppTheme: String, CaseIterable, Codable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { self == .system ? "Sistem" : (self == .light ? "Açık" : "Koyu") }
}

struct DayStat: Identifiable {
    let id: String
    let label: String
    let ml: Int
    let met: Bool
}

@MainActor
final class WaterStore: ObservableObject {
    @Published var goalMl = 2500 { didSet { save() } }
    @Published var weightKg = 70.0 { didSet { save() } }
    @Published var activity: ActivityLevel = .medium { didSet { save() } }
    @Published var hotWeather = false { didSet { save() } }
    @Published var theme: AppTheme = .system { didSet { save() } }
    @Published var remindersOn = true { didSet { save() } }
    @Published var startHour = 8 { didSet { save() } }
    @Published var endHour = 22 { didSet { save() } }
    @Published var intervalHours = 2 { didSet { save() } }
    @Published var logsByDate: [String: [DrinkLog]] = [:] { didSet { save() } }

    private let key = "sutakip_store_v1"
    private struct Saved: Codable {
        var goalMl: Int; var weightKg: Double; var activity: ActivityLevel
        var hotWeather: Bool; var theme: AppTheme; var remindersOn: Bool
        var startHour: Int; var endHour: Int; var intervalHours: Int
        var logsByDate: [String: [DrinkLog]]
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let s = try? JSONDecoder().decode(Saved.self, from: data) {
            goalMl = s.goalMl; weightKg = s.weightKg; activity = s.activity
            hotWeather = s.hotWeather; theme = s.theme; remindersOn = s.remindersOn
            startHour = s.startHour; endHour = s.endHour; intervalHours = s.intervalHours
            logsByDate = s.logsByDate
        }
    }

    var colorScheme: ColorScheme? { theme == .system ? nil : (theme == .light ? .light : .dark) }
    static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }
    var todayKey: String { Self.dayKey(Date()) }
    var todayLogs: [DrinkLog] { logsByDate[todayKey] ?? [] }
    var todayMl: Int { todayLogs.reduce(0) { $0 + $1.effectiveMl } }
    var progress: Double { goalMl > 0 ? Double(todayMl) / Double(goalMl) : 0 }
    var clampedProgress: Double { min(max(progress, 0), 1) }
    var remainingMl: Int { max(0, goalMl - todayMl) }
    var recommendedGoal: Int {
        let raw = weightKg * 33.0 + Double(activity.bonus + (hotWeather ? 350 : 0))
        return min(max(Int((raw / 50.0).rounded()) * 50, 1200), 5000)
    }

    var streak: Int {
        var s = 0
        for i in 0..<60 {
            guard let d = Calendar.current.date(byAdding: .day, value: -i, to: Date()) else { break }
            let total = (logsByDate[Self.dayKey(d)] ?? []).reduce(0) { $0 + $1.effectiveMl }
            if total >= goalMl && goalMl > 0 { s += 1 }
            else if i == 0 { continue } else { break }
        }
        return s
    }

    var last7Days: [DayStat] {
        let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.dateFormat = "EEE"
        return (0..<7).reversed().compactMap { i in
            guard let d = Calendar.current.date(byAdding: .day, value: -i, to: Date()) else { return nil }
            let k = Self.dayKey(d)
            let total = (logsByDate[k] ?? []).reduce(0) { $0 + $1.effectiveMl }
            return DayStat(id: k, label: i == 0 ? "Bugün" : f.string(from: d), ml: total, met: total >= goalMl)
        }
    }

    func add(_ type: DrinkType, ml: Int) {
        let prev = todayMl
        var cur = todayLogs
        cur.insert(DrinkLog(type: type, amountMl: min(max(ml, 25), 2000)), at: 0)
        logsByDate[todayKey] = cur
        if prev < goalMl && todayMl >= goalMl { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        else { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    }

    func remove(_ id: UUID) {
        var cur = todayLogs; cur.removeAll { $0.id == id }; logsByDate[todayKey] = cur
    }
    func undo() {
        var cur = todayLogs; guard !cur.isEmpty else { return }; cur.removeFirst(); logsByDate[todayKey] = cur
    }
    func resetToday() { logsByDate[todayKey] = [] }

    func syncNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        guard remindersOn else { return }
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            for h in stride(from: self.startHour, through: self.endHour, by: max(1, self.intervalHours)) {
                let c = UNMutableNotificationContent()
                c.title = "Su İçme Zamanı 💧"
                c.body = "Günlük hedefin için bir bardak su içmeyi unutma."
                c.sound = .default
                var dc = DateComponents(); dc.hour = h; dc.minute = 0
                let req = UNNotificationRequest(identifier: "sutakip_\(h)", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: true))
                center.add(req)
            }
        }
    }

    private func save() {
        let s = Saved(goalMl: goalMl, weightKg: weightKg, activity: activity, hotWeather: hotWeather, theme: theme, remindersOn: remindersOn, startHour: startHour, endHour: endHour, intervalHours: intervalHours, logsByDate: logsByDate)
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: key) }
    }
}

struct ContentView: View {
    @State private var tab = 0
    var body: some View {
        TabView(selection: $tab) {
            TodayView(openSettings: { tab = 2 }).tabItem { Label("Bugün", systemImage: "drop.fill") }.tag(0)
            StatsView().tabItem { Label("İstatistik", systemImage: "chart.bar.fill") }.tag(1)
            SettingsView().tabItem { Label("Ayarlar", systemImage: "slider.horizontal.3") }.tag(2)
        }.tint(.blue)
    }
}

struct WaveShape: Shape {
    var progress: Double; var phase: Double
    var animatableData: Double { get { phase } set { phase = newValue } }
    func path(in rect: CGRect) -> Path {
        var p = Path(); let c = min(max(progress, 0), 1)
        let top = rect.height * (1 - c)
        p.move(to: CGPoint(x: 0, y: rect.height))
        if c <= 0.001 { return p }
        for x in stride(from: 0.0, through: rect.width, by: 2.0) {
            p.addLine(to: CGPoint(x: x, y: top + sin((x / rect.width) * .pi * 2 + phase) * 6))
        }
        p.addLine(to: CGPoint(x: rect.width, y: rect.height)); p.closeSubpath()
        return p
    }
}

struct TodayView: View {
    @EnvironmentObject private var store: WaterStore
    var openSettings: () -> Void
    @State private var showCustom = false
    @State private var phase = 0.0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 12) {
                        HStack {
                            Text("GÜNLÜK HİDRASYON").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Button("Hedef: \(store.goalMl) ml", action: openSettings).font(.caption.weight(.semibold))
                        }
                        ZStack {
                            Circle().stroke(Color(.tertiarySystemFill), lineWidth: 8).frame(width: 210, height: 210)
                            Circle().trim(from: 0, to: store.clampedProgress)
                                .stroke(store.progress >= 1 ? Color.green : Color.blue, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                .rotationEffect(.degrees(-90)).frame(width: 210, height: 210)
                                .animation(.spring(response: 0.5), value: store.clampedProgress)
                            ZStack {
                                Circle().fill(Color(.secondarySystemBackground))
                                WaveShape(progress: store.clampedProgress, phase: phase).fill(LinearGradient(colors: [.cyan, .blue], startPoint: .top, endPoint: .bottom))
                            }.frame(width: 190, height: 190).clipShape(Circle())
                            VStack(spacing: 4) {
                                Text("%\(Int((store.progress * 100).rounded()))").font(.system(size: 36, weight: .heavy, design: .rounded))
                                Text("\(store.todayMl) / \(store.goalMl) ml").font(.subheadline.weight(.semibold))
                                Text(store.remainingMl == 0 ? "Hedef tamamlandı 🎉" : "\(store.remainingMl) ml kaldı")
                                    .font(.caption2.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                        }
                        HStack {
                            Text("Bugün \(store.todayLogs.count) kayıt").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Geri Al") { store.undo() }.font(.caption.weight(.semibold)).disabled(store.todayLogs.isEmpty)
                        }
                    }
                    .padding(16).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        quickBtn(200, "Su Bardağı", .blue)
                        quickBtn(330, "Büyük Bardak", .cyan)
                        quickBtn(500, "Matara / Şişe", .teal)
                        Button { showCustom = true } label: {
                            VStack(alignment: .leading) {
                                Text("+ Özel Ekle").font(.headline).foregroundStyle(.blue)
                                Text("İçecek & Miktar").font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                        }.buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("BUGÜNÜN KAYITLARI").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        if store.todayLogs.isEmpty {
                            Text("Henüz kayıt yok. Hızlı ekle butonlarıyla başla.").font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).padding(20)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                        } else {
                            VStack(spacing: 0) {
                                ForEach(store.todayLogs) { item in
                                    HStack {
                                        Text("\(item.type.emoji) \(item.type.name)").font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text("+\(item.amountMl) ml").font(.subheadline.weight(.bold)).foregroundStyle(.blue)
                                        Button { store.remove(item.id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                    }.padding(12)
                                    Divider()
                                }
                            }.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }.padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Bugün")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Label("\(store.streak) Gün", systemImage: "flame.fill").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
            }
            .sheet(isPresented: $showCustom) { CustomSheet().environmentObject(store).presentationDetents([.medium]) }
            .onAppear { withAnimation(.linear(duration: 3.5).repeatForever(autoreverses: false)) { phase = .pi * 2 } }
        }
    }

    private func quickBtn(_ ml: Int, _ sub: String, _ color: Color) -> some View {
        Button { store.add(.water, ml: ml) } label: {
            VStack(alignment: .leading) {
                Text("+\(ml) ml").font(.headline).foregroundStyle(color)
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain)
    }
}

struct CustomSheet: View {
    @EnvironmentObject private var store: WaterStore
    @Environment(\.dismiss) private var dismiss
    @State private var type: DrinkType = .water
    @State private var ml = 250.0
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(DrinkType.allCases) { d in
                        Button { type = d } label: {
                            VStack { Text(d.emoji); Text(d.name).font(.caption) }
                                .frame(maxWidth: .infinity).padding(10)
                                .background(type == d ? Color.blue.opacity(0.18) : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }
                Text("\(Int(ml)) ml (Efektif: \(Int((ml * type.factor).rounded())) ml)").font(.headline)
                Slider(value: $ml, in: 50...1000, step: 25)
                Button("Kaydet") { store.add(type, ml: Int(ml)); dismiss() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }.padding().navigationTitle("Özel İçecek").navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct StatsView: View {
    @EnvironmentObject private var store: WaterStore
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Chart {
                        ForEach(store.last7Days) { d in
                            BarMark(x: .value("Gün", d.label), y: .value("ml", d.ml))
                                .foregroundStyle(d.met ? Color.green : Color.blue).cornerRadius(6)
                        }
                        RuleMark(y: .value("Hedef", store.goalMl)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5])).foregroundStyle(.green)
                    }.frame(height: 240).padding().background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                }.padding()
            }.background(Color(.systemGroupedBackground)).navigationTitle("İstatistik")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: WaterStore
    @State private var confirmReset = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Günlük Hedef") {
                    Stepper("Hedef: \(store.goalMl) ml", value: $store.goalMl, in: 1000...5000, step: 100)
                }
                Section("Akıllı Hesaplayıcı") {
                    Slider(value: $store.weightKg, in: 40...140, step: 1) { Text("Kilo") }
                    Text("Kilo: \(Int(store.weightKg)) kg")
                    Picker("Aktivite", selection: $store.activity) { ForEach(ActivityLevel.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    Toggle("Sıcak Hava (+350 ml)", isOn: $store.hotWeather)
                    Button("Önerilen Hedefi Uygula (\(store.recommendedGoal) ml)") { store.goalMl = store.recommendedGoal }
                }
                Section("Hatırlatıcılar") {
                    Toggle("Hatırlatıcılar Açık", isOn: $store.remindersOn)
                    Button("Bildirimleri Güncelle") { store.syncNotifications() }
                }
                Section("Tema") {
                    Picker("Görünüm", selection: $store.theme) { ForEach(AppTheme.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                }
                Section {
                    Button("Bugünü Sıfırla", role: .destructive) { confirmReset = true }
                }
            }
            .navigationTitle("Ayarlar")
            .confirmationDialog("Bugünün kayıtları silinsin mi?", isPresented: $confirmReset) {
                Button("Sıfırla", role: .destructive) { store.resetToday() }
            }
        }
    }
}
