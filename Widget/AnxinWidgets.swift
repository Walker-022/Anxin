import WidgetKit
import SwiftUI

@main
struct AnxinWidgets: WidgetBundle {
    var body: some Widget { MorningWidget(); RestWidget() }
}

struct MorningEntry: TimelineEntry { let date: Date }

struct MorningProvider: TimelineProvider {
    func placeholder(in context: Context) -> MorningEntry { MorningEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (MorningEntry) -> Void) { completion(placeholder(in: context)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MorningEntry>) -> Void) {
        let now = Date()
        let entries = (0...12).map { MorningEntry(date: now.addingTimeInterval(Double($0) * 3600)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct MorningFace: View {
    @Environment(\.widgetFamily) var family
    let entry: MorningEntry
    var body: some View {
        let morning = Calendar.current.component(.hour, from: entry.date) < 12
        Group {
            if family == .accessoryCircular {
                Image(systemName: "sunrise.fill").font(.title).accessibilityLabel("安心晨报")
            } else if family == .accessoryInline {
                Label("安心 · 每日晨报", systemImage: "sunrise.fill")
            } else {
                VStack(alignment: .leading) {
                    Label("安心晨报", systemImage: "sunrise.fill").font(.headline)
                    Text(morning ? "早安，看看今天的安排" : "回顾今天的记录").font(.caption)
                }
            }
        }.containerBackground(.fill.tertiary, for: .widget).widgetURL(URL(string: "anxin://brief"))
    }
}

struct MorningWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Morning", provider: MorningProvider()) { MorningFace(entry: $0) }
            .configurationDisplayName("安心晨报").description("打开今天的晨报，不展示私人数据。")
            .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .systemSmall])
    }
}
