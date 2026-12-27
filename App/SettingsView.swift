import SwiftUI
import SwiftData

struct SettingsView: View {
    @Binding var session: UUID
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var health: HealthStore
    @EnvironmentObject private var privacy: PrivacyScreen
    @EnvironmentObject private var reminder: Reminder
    @AppStorage("screenLock") private var locked = false
    @EnvironmentObject private var sync: FolderSync
    @State private var removeLegacy = false
    @State private var confirm = false
    @State private var message = ""
    @State private var clearing = false

    var body: some View {
        Form {
            Section {
                DatePicker("提醒时间", selection: Binding(get: {
                    Calendar.current.date(bySettingHour: reminder.schedule.draft / 60, minute: reminder.schedule.draft % 60, second: 0, of: .now) ?? .now
                }, set: { time in
                    reminder.schedule.draft = Calendar.current.component(.hour, from: time) * 60 + Calendar.current.component(.minute, from: time)
                }), displayedComponents: .hourAndMinute)
                if let actual = reminder.schedule.scheduled {
                    LabeledContent(reminder.blocked ? "已排定（通知被禁用）" : "已排定",
                                   value: String(format: "每天 %02d:%02d", actual / 60, actual % 60))
                    if actual != reminder.schedule.draft {
                        Button("还原已排定时间") { reminder.schedule.draft = actual }
                    }
                }
                Button(reminder.enabled ? "更新提醒时间" : "开启每日提醒") { Task { await reminder.set(true) } }
                if reminder.enabled { Button("关闭提醒") { Task { await reminder.set(false) } } }
                if reminder.blocked {
                    Link("请在系统设置中允许通知", destination: URL(string: UIApplication.openSettingsURLString)!)
                }
                if let error = reminder.failure { Text(error).foregroundStyle(.red) }
            } header: { Text("每日晨报") } footer: { Text("通知只显示问候。点开后，安心会根据最新记录生成晨报。") }
            Section {
                NavigationLink("Apple 健康与睡眠") { HealthView() }
                Toggle("返回应用时验证身份", isOn: Binding(get: { locked }, set: { value in
                    Task {
                        if await privacy.verify() { locked = value }
                        else { message = privacy.error ?? "验证未完成" }
                    }
                })).disabled(privacy.busy)
                Text("本机数据库不随设备备份。只有主动导出或连接文件夹后，饮食和已完成训练才会写入所选位置。卸载会删除本机记录。")
                Text("锁屏添加「安心」可快速打开晨报。训练页可开启组间休息实时活动，倒计时会显示在锁屏和支持的灵动岛上。")
            } header: { Text("隐私与使用") }
            Section {
                Button("清理旧版对话与记忆", role: .destructive) { removeLegacy = true }
                    .confirmationDialog("永久删除旧版对话与记忆？不会影响饮食和训练。", isPresented: $removeLegacy, titleVisibility: .visible) {
                        Button("永久删除", role: .destructive) {
                            do {
                                try LegacyPrivacy.removeKey()
                                try context.delete(model: ChatMemory.self)
                                try context.delete(model: ChatMessage.self)
                                try context.save()
                                message = "已清理旧版数据。"
                            } catch { context.rollback(); message = "清理失败，请稍后重试。" }
                        }
                    }
                Button("清除本机全部数据", role: .destructive) { confirm = true }
            } footer: { Text("不会删除 Apple 健康原始数据，也不会删除已导出文件或云端副本。系统权限需在设置中管理。") }
            Section {
                LabeledContent("安心版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            }
        }.navigationTitle("设置")
        .disabled(reminder.busy || clearing || sync.busy)
        .alert("永久清除本机记录、密钥和设置？", isPresented: $confirm) {
            Button("清除", role: .destructive) { Task { await erase() } }
            Button("取消", role: .cancel) {}
        }
        .alert("提示", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) { Button("好") {} } message: { Text(message) }
    }

    @MainActor private func erase() async {
        clearing = true
        defer { clearing = false }
        do {
            sync.disconnect()
            try LegacyPrivacy.removeKey()
            try LocalStore.clear(context)
            health.reset()
            await reminder.set(false)
            await RestTimer.endAll()
            for key in ["trainingLiveActivityEnabled", "energyGoal", "proteinGoal", "morningMinutes", "openBrief"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            reminder.schedule = MorningSchedule(saved: nil)
            locked = false
            session = UUID()
        } catch { message = "未能全部清除，部分项目可能已移除。请解锁设备、检查可用空间后重试。" }
    }
}
