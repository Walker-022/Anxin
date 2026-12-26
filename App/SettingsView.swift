import SwiftUI
import SwiftData

struct SettingsView: View {
    @Binding var session: UUID
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var health: HealthStore
    @EnvironmentObject private var privacy: PrivacyScreen
    @EnvironmentObject private var reminder: Reminder
    @AppStorage("screenLock") private var locked = false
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
                Text("饮食、训练、对话和记忆仅保存在本机数据库，排除在设备备份之外。卸载会丢失记录。联网对话需单独确认，API 密钥存于钥匙串，卸载前请主动清除。")
                Text("锁屏添加「安心」可快速打开晨报。训练页可开启组间休息实时活动，倒计时会显示在锁屏和支持的灵动岛上。")
            } header: { Text("隐私与使用") }
            Section {
                Button("清除本机全部数据", role: .destructive) { confirm = true }
            } footer: { Text("不会删除 Apple 健康原始数据，也不会撤回已发送至在线服务的信息。系统权限需在设置中管理。") }
        }.navigationTitle("设置")
        .disabled(reminder.busy || clearing)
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
            try ChatPrivacy.reset()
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
