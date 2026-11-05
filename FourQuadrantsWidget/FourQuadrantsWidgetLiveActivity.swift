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
                DynamicIslandExpandedRegion(.trailing) {
                    if context.isStale {
                        Text("live_activity_ended")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        LiveActivityProgress(state: context.state)
                            .progressViewStyle(.circular)
                            .frame(width: 28, height: 28)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(context.state.tint)
                                .frame(width: 10, height: 10)
                            LiveActivityTitleRow(state: context.state)
                        }
                        ScheduleTimeline(state: context.state, isStale: context.isStale)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Circle()
                    .fill(context.state.tint)
                    .frame(width: 10, height: 10)
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                } else {
                    LiveActivityProgress(state: context.state)
                        .progressViewStyle(.circular)
                        .frame(width: 20, height: 20)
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

/// 锁屏视图：标题行 + 时间轴。
private struct LiveActivityLockScreenView: View {
    let state: FourQuadrantsWidgetAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LiveActivityTitleRow(state: state)
            ScheduleTimeline(state: state, isStale: isStale)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// 当前日程与下一个日程按时长比例排在同一条时间轴上，下方标注时间与下一个日程。
private struct ScheduleTimeline: View {
    let state: FourQuadrantsWidgetAttributes.ContentState
    let isStale: Bool

    private static let segmentSpacing: CGFloat = 4
    private static let barHeight: CGFloat = 10
    private static let gapHeight: CGFloat = 2

    private var nextWindow: (start: Date, end: Date, title: String)? {
        guard let start = state.nextStartAt,
              let end = state.nextEndAt,
              let title = state.nextTitle else { return nil }
        return (start, end, title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { proxy in
                let widths = segmentWidths(totalWidth: proxy.size.width)
                HStack(spacing: Self.segmentSpacing) {
                    currentSegment
                        .frame(width: widths.current, height: Self.barHeight)
                    if nextWindow != nil {
                        Capsule()
                            .fill(Color.secondary.opacity(0.3))
                            .frame(width: widths.gap, height: Self.gapHeight)
                        Capsule()
                            .fill(state.nextTint.opacity(0.45))
                            .frame(width: widths.next, height: Self.barHeight)
                    }
                }
            }
            .frame(height: Self.barHeight)

            HStack(spacing: 8) {
                rangeLabel
                if let nextWindow {
                    HStack(spacing: 4) {
                        Text(nextWindow.start, style: .time)
                            .monospacedDigit()
                        Text(nextWindow.title)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var currentSegment: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(state.tint.opacity(0.25))
            if isStale {
                Capsule().fill(state.tint)
            } else {
                LiveActivityProgress(state: state)
                    .progressViewStyle(.linear)
                    .scaleEffect(y: 2.5)
            }
        }
        .clipShape(Capsule())
    }

    @ViewBuilder
    private var rangeLabel: some View {
        if isStale {
            Text("live_activity_ended")
        } else {
            Text(state.startAt...state.endAt)
        }
    }

    private func segmentWidths(totalWidth: CGFloat) -> (current: CGFloat, gap: CGFloat, next: CGFloat) {
        let currentLength = max(state.endAt.timeIntervalSince(state.startAt), 1)
        guard let nextWindow else { return (totalWidth, 0, 0) }

        let gapLength = max(nextWindow.start.timeIntervalSince(state.endAt), 0)
        let nextLength = max(nextWindow.end.timeIntervalSince(nextWindow.start), 1)
        let gapWeight = min(gapLength, currentLength * 0.5)
        let nextWeight = min(nextLength, currentLength)
        let available = max(totalWidth - Self.segmentSpacing * 2, 0)
        let totalWeight = currentLength + gapWeight + nextWeight
        return (
            available * currentLength / totalWeight,
            available * gapWeight / totalWeight,
            available * nextWeight / totalWeight
        )
    }
}

extension FourQuadrantsWidgetAttributes.ContentState {
    var tint: Color {
        colorHex.map { Color(hex: $0) } ?? .blue
    }

    var nextTint: Color {
        nextColorHex.map { Color(hex: $0) } ?? .secondary
    }
}

// MARK: - Previews

private struct PreviewSchedule {
    let title: String
    let start: TimeInterval
    let end: TimeInterval
    let colorHex: String
}

private func previewState(
    current: PreviewSchedule,
    next: PreviewSchedule? = nil,
    overlapCount: Int = 0
) -> FourQuadrantsWidgetAttributes.ContentState {
    let now = Date()
    return FourQuadrantsWidgetAttributes.ContentState(
        taskId: UUID().uuidString,
        title: current.title,
        startAt: now.addingTimeInterval(current.start),
        endAt: now.addingTimeInterval(current.end),
        colorHex: current.colorHex,
        overlapCount: overlapCount,
        nextTitle: next?.title,
        nextStartAt: next.map { now.addingTimeInterval($0.start) },
        nextEndAt: next.map { now.addingTimeInterval($0.end) },
        nextColorHex: next?.colorHex
    )
}

#Preview("Live Activity", as: .content, using: FourQuadrantsWidgetAttributes()) {
    FourQuadrantsWidgetLiveActivity()
} contentStates: {
    previewState(
        current: PreviewSchedule(title: "写代码", start: -900, end: 2700, colorHex: "#5B8DEF"),
        next: PreviewSchedule(title: "团队站会", start: 3300, end: 4500, colorHex: "#34C759"),
        overlapCount: 2
    )
    previewState(
        current: PreviewSchedule(title: "写代码", start: -900, end: 2700, colorHex: "#5B8DEF")
    )
    previewState(
        current: PreviewSchedule(title: "会议", start: -7200, end: -600, colorHex: "#FF9500"),
        next: PreviewSchedule(title: "午餐", start: 600, end: 3000, colorHex: "#FF9500")
    )
    previewState(
        current: PreviewSchedule(title: "阅读", start: -900, end: 900, colorHex: "#5B8DEF"),
        next: PreviewSchedule(title: "健身", start: 5 * 3600, end: 6 * 3600, colorHex: "#AF52DE")
    )
}
