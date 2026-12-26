import ActivityKit
import SwiftUI
import WidgetKit

struct RestWidget: Widget {
    private let route = URL(string: "anxin://training")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { context in
            HStack(spacing: 14) {
                RestRing(state: context.state, stale: context.isStale)
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("安心 · 组间休息").font(.headline)
                    Text(context.isStale ? "准备好后再继续" : "点击返回训练")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                RestDigits(state: context.state, stale: context.isStale)
                    .font(.title2.bold())
                    .frame(width: 92)
            }
            .padding()
            .widgetURL(route)
            .activitySystemActionForegroundColor(.teal)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("组间休息", systemImage: "timer").foregroundStyle(.teal).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RestDigits(state: context.state, stale: context.isStale)
                        .font(.headline).frame(width: 72)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.isStale {
                        Text("休息结束，点击返回安心").font(.caption)
                    } else {
                        ProgressView(timerInterval: context.state.start...context.state.end, countsDown: true) {
                            Text("安心").font(.caption2)
                        } currentValueLabel: { EmptyView() }
                        .tint(.teal)
                        .padding(.horizontal, 6)
                    }
                }
            } compactLeading: {
                Image(systemName: context.isStale ? "checkmark" : "timer").foregroundStyle(.teal)
            } compactTrailing: {
                RestDigits(state: context.state, stale: context.isStale)
                    .font(.caption2).frame(width: 40)
            } minimal: {
                RestRing(state: context.state, stale: context.isStale)
            }
            .widgetURL(route)
            .keylineTint(.teal)
        }
    }
}

private struct RestDigits: View {
    let state: RestAttributes.ContentState
    let stale: Bool

    var body: some View {
        if stale {
            Text("结束")
        } else {
            Text(timerInterval: state.start...state.end, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
    }
}

private struct RestRing: View {
    let state: RestAttributes.ContentState
    let stale: Bool

    var body: some View {
        if stale {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
        } else {
            ProgressView(timerInterval: state.start...state.end, countsDown: true) {
                EmptyView()
            } currentValueLabel: { EmptyView() }
                .progressViewStyle(.circular)
                .tint(.teal)
                .accessibilityLabel("休息剩余时间")
        }
    }
}
