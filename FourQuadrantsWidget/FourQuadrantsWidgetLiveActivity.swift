//
//  FourQuadrantsWidgetLiveActivity.swift
//  FourQuadrantsWidget
//
//  Created by 唐颢宸 on 28/01/2026.
//

import ActivityKit
import WidgetKit
import SwiftUI

struct FourQuadrantsWidgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FourQuadrantsWidgetAttributes.self) { context in
            LiveActivityLockScreenView(state: context.state, isStale: context.isStale)
                .padding(16)
                .widgetURL(URL(string: "fourquadrants://today"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Circle()
                        .fill(context.state.tint)
                        .frame(width: 10, height: 10)
                }
                DynamicIslandExpandedRegion(.center) {
                    LiveActivityTitleRow(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.isStale {
                        Text("live_activity_ended")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        LiveActivityCountdown(state: context.state)
                            .font(.headline)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.startAt...context.state.endAt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !context.isStale {
                            LiveActivityProgress(state: context.state)
                        }
                        LiveActivityNextRowView(state: context.state)
                    }
                }
            } compactLeading: {
                Circle()
                    .fill(context.state.tint)
                    .frame(width: 10, height: 10)
            } compactTrailing: {
                if context.isStale {
                    Text("live_activity_ended")
                        .font(.caption2)
                        .lineLimit(1)
                        .frame(maxWidth: 44)
                } else {
                    LiveActivityCountdown(state: context.state)
                        .font(.caption)
                        .lineLimit(1)
                        .frame(maxWidth: 44)
                }
            } minimal: {
                LiveActivityProgress(state: context.state)
                    .progressViewStyle(.circular)
            }
            .widgetURL(URL(string: "fourquadrants://today"))
            .keylineTint(context.state.tint)
        }
    }
}

// MARK: - Shared pieces

/// 锁屏视图：颜色竖条 + 标题 + 时间段 + 进度与倒计时 + 下一个日程。
private struct LiveActivityLockScreenView: View {
    let state: FourQuadrantsWidgetAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(state.tint)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 6) {
                LiveActivityTitleRow(state: state)

                Text(state.startAt...state.endAt)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if isStale {
                    Text("live_activity_ended")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 10) {
                        LiveActivityProgress(state: state)
                        LiveActivityCountdown(state: state)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 52, alignment: .trailing)
                    }
                }

                LiveActivityNextRowView(state: state)
            }
        }
    }
}

/// 标题（一行）+ 同时进行的其他日程数量标签。
private struct LiveActivityTitleRow: View {
    let state: FourQuadrantsWidgetAttributes.ContentState

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(state.title)
                .font(.headline)
                .lineLimit(1)
            LiveActivityOverlapBadge(count: state.overlapCount)
        }
    }
}

/// "+N" 小标签，count 为 0 时不显示。
private struct LiveActivityOverlapBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("+\(count)")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
        }
    }
}

/// 进度条；线性或环形由调用方的 progressViewStyle 决定。
private struct LiveActivityProgress: View {
    let state: FourQuadrantsWidgetAttributes.ContentState

    var body: some View {
        ProgressView(timerInterval: state.startAt...state.endAt, countsDown: false) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .tint(state.tint)
    }
}

/// 倒计时。
private struct LiveActivityCountdown: View {
    let state: FourQuadrantsWidgetAttributes.ContentState

    var body: some View {
        Text(timerInterval: state.startAt...state.endAt, countsDown: true)
            .monospacedDigit()
    }
}

/// 「接下来：标题 15:30」，没有下一个日程时不显示。
private struct LiveActivityNextRowView: View {
    let state: FourQuadrantsWidgetAttributes.ContentState

    var body: some View {
        if let nextTitle = state.nextTitle, let nextStartAt = state.nextStartAt {
            HStack(spacing: 4) {
                Text(String(format: String(localized: "live_activity_next"), nextTitle))
                    .lineLimit(1)
                Text(nextStartAt, style: .time)
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

extension FourQuadrantsWidgetAttributes.ContentState {
    var tint: Color {
        colorHex.map { Color(hex: $0) } ?? .blue
    }
}

// MARK: - Previews

extension FourQuadrantsWidgetAttributes.ContentState {
    fileprivate static var running: FourQuadrantsWidgetAttributes.ContentState {
        let now = Date()
        return FourQuadrantsWidgetAttributes.ContentState(
            taskId: UUID().uuidString,
            title: "写代码",
            startAt: now.addingTimeInterval(-900),
            endAt: now.addingTimeInterval(2700),
            colorHex: "#5B8DEF",
            overlapCount: 0,
            nextTitle: nil,
            nextStartAt: nil
        )
    }

    fileprivate static var runningWithNext: FourQuadrantsWidgetAttributes.ContentState {
        let now = Date()
        return FourQuadrantsWidgetAttributes.ContentState(
            taskId: UUID().uuidString,
            title: "阅读",
            startAt: now.addingTimeInterval(-1200),
            endAt: now.addingTimeInterval(1800),
            colorHex: "#34C759",
            overlapCount: 1,
            nextTitle: "健身",
            nextStartAt: now.addingTimeInterval(3600)
        )
    }

    fileprivate static var ended: FourQuadrantsWidgetAttributes.ContentState {
        let now = Date()
        return FourQuadrantsWidgetAttributes.ContentState(
            taskId: UUID().uuidString,
            title: "会议",
            startAt: now.addingTimeInterval(-7200),
            endAt: now.addingTimeInterval(-600),
            colorHex: "#FF9500",
            overlapCount: 0,
            nextTitle: "午餐",
            nextStartAt: now.addingTimeInterval(600)
        )
    }
}

#Preview("Live Activity", as: .content, using: FourQuadrantsWidgetAttributes()) {
    FourQuadrantsWidgetLiveActivity()
} contentStates: {
    FourQuadrantsWidgetAttributes.ContentState.running
    FourQuadrantsWidgetAttributes.ContentState.runningWithNext
    FourQuadrantsWidgetAttributes.ContentState.ended
}
