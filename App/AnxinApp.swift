import SwiftUI
import SwiftData
import LocalAuthentication
import UIKit

@main
struct AnxinApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup {
            EntryView()
                .tint(Color.accentColor)
                .environment(\.locale, Locale(identifier: "zh_CN"))
        }
    }
}

@MainActor
final class PrivacyScreen: ObservableObject {
    private var cover: UIWindow?
    @Published var unlocked = !UserDefaults.standard.bool(forKey: "screenLock")
    @Published var busy = false
    @Published var error: String?
    private var auth: LAContext?

    // A separate non-key window covers presented sheets in the app switcher as well.
    func obscure() {
        guard cover == nil, let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView:
            ZStack {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                Label("安心", systemImage: "leaf.fill").font(.title.bold()).foregroundStyle(.teal)
            })
        window.isHidden = false
        cover = window
    }

    func hideCover() {
        cover?.isHidden = true
        cover = nil
    }

    func background() {
        auth?.invalidate()
        auth = nil
        if UserDefaults.standard.bool(forKey: "screenLock") { unlocked = false }
    }

    func verify() async -> Bool {
        guard !busy else { return false }
        busy = true
        error = nil
        defer { busy = false; auth = nil }
        let context = LAContext()
        auth = context
        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                           localizedReason: "确认身份以访问安心的私人记录")
            guard auth === context else { return false }
            return success
        } catch {
            self.error = "身份验证未完成。请确认已设置设备密码并重试。"
            return false
        }
    }
}

private struct EntryView: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var privacy = PrivacyScreen()
    @StateObject private var health = HealthStore()
    @StateObject private var reminder = Reminder()
    @State private var store: ModelContainer?
    @State private var failure = false
    @State private var session = UUID()
    @State private var route: Destination?
    @State private var receivedFile: URL?
    @AppStorage("openBrief") private var openBrief = false

    var body: some View {
        Group {
            if !privacy.unlocked {
                ContentUnavailableView {
                    Label("安心已锁定", systemImage: "lock.fill")
                } description: { Text(privacy.error ?? "使用面容、触控 ID 或设备密码解锁。") }
                actions: {
                    Button("解锁") { Task { if await privacy.verify() { privacy.unlocked = true } } }
                        .buttonStyle(.borderedProminent).disabled(privacy.busy)
                }
            } else if let store {
                HomeTabs(route: $route, session: $session, receivedFile: $receivedFile).id(session)
                    .modelContainer(store)
                    .environmentObject(health).environmentObject(privacy).environmentObject(reminder)
            } else if failure {
                ContentUnavailableView {
                    Label("暂时无法打开本机数据库", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("请解锁设备并检查剩余空间。现有数据库不会被自动删除。")
                } actions: { Button("重试", action: openStore) }
            } else {
                ProgressView("正在打开安心…").task { openStore() }
            }
        }
        .onChange(of: phase, initial: true) { _, next in
            if next == .active {
                privacy.hideCover()
            } else {
                privacy.obscure()
                if next == .background {
                    privacy.background()
                    health.suspend()
                }
            }
        }
        .task(id: phase == .active && privacy.unlocked) {
            guard !Task.isCancelled, phase == .active else { return }
            health.resume(unlocked: privacy.unlocked)
            guard privacy.unlocked else { return }
            await RestTimer.reconcile()
            guard !Task.isCancelled else { return }
            await reminder.check()
            guard !Task.isCancelled, phase == .active, privacy.unlocked else { return }
            await health.refresh()
        }
        .onOpenURL { url in
            if url.isFileURL && url.pathExtension.lowercased() == "json" {
                // Wait for unlock and an explicit tap before accessing any document.
                receivedFile = url
                route = .sync
            } else if let target = Destination(link: url) { route = target }
        }
        .onChange(of: session) { _, _ in receivedFile = nil }
        .onChange(of: openBrief, initial: true) { _, requested in
            if requested { route = .brief; openBrief = false }
        }
    }

    private func openStore() {
        try? LegacyPrivacy.removeKey()
        do {
            #if DEBUG
            store = try LocalStore.open(temporary: ProcessInfo.processInfo.arguments.contains("-UITesting"))
            #else
            store = try LocalStore.open()
            #endif
            failure = false
        } catch { failure = true }
    }
}

private struct HomeTabs: View {
    @Binding var route: Destination?
    @Binding var session: UUID
    @Binding var receivedFile: URL?
    @Environment(\.modelContext) private var context
    @StateObject private var sync = FolderSync()
    @State private var tab: Destination = .today
    @State private var path = [Destination]()
    @State private var syncPath = NavigationPath()
    @State private var day = Date.now
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var health: HealthStore

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack(path: $path) {
                TodayView(day: day, tab: $tab)
                    .navigationDestination(for: Destination.self) { destination in
                        switch destination {
                        case .health: HealthView()
                        case .brief: TodayView(day: day, tab: $tab, report: true)
                        default: EmptyView()
                        }
                    }
            }.tabItem { Label("今天", systemImage: "sun.max.fill") }.tag(Destination.today)
            NavigationStack { TrainingView() }
                .tabItem { Label("训练", systemImage: "dumbbell.fill") }.tag(Destination.training)
            NavigationStack { DietView() }
                .tabItem { Label("饮食", systemImage: "fork.knife") }.tag(Destination.diet)
            NavigationStack(path: $syncPath) { SyncView(receivedFile: $receivedFile) }
                .tabItem { Label("同步", systemImage: "arrow.triangle.2.circlepath") }.tag(Destination.sync)
            NavigationStack { SettingsView(session: $session) }
                .tabItem { Label("设置", systemImage: "gearshape.fill") }.tag(Destination.settings)
        }
        .environmentObject(sync)
        .task(id: phase) {
            guard phase == .active, sync.connected else { return }
            await sync.run(context)
        }
        .onChange(of: route, initial: true) { _, value in
            guard let value else { return }
            if value == .brief || value == .health {
                tab = .today
                path = [value]
            } else {
                tab = value
                if value == .today { path = [] }
                if value == .sync { syncPath = NavigationPath() }
            }
            route = nil
        }
        .onChange(of: phase) { _, value in if value == .active { day = .now } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            day = .now
            if phase == .active { Task { await health.refresh() } }
        }
    }
}
