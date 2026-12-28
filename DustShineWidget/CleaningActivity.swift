import ActivityKit
import SwiftUI
import WidgetKit

struct CleaningActivity: Widget {
    private let islandTeal = Color(red: 0.58, green: 0.86, blue: 0.87)
    private let url = URL(string: "dustshine://timer")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CleaningAttributes.self) { context in
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Palette.color(0).opacity(0.10))
                    Circle().strokeBorder(Palette.color(0).opacity(0.22), lineWidth: 1)
                    broom(24)
                }
                .frame(width: 42, height: 42)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Label(caption(context), systemImage: symbol(context))
                        .font(.caption.bold()).foregroundStyle(Palette.color(0))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text(context.attributes.title).font(.headline).lineLimit(2)
                        .minimumScaleFactor(0.75).privacySensitive()
                }
                Spacer(minLength: 0)
                countdown(context)
                    .font(.system(.title, design: .rounded).bold()).foregroundStyle(Palette.color(0))
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 115, alignment: .trailing).layoutPriority(1)
            }
            .padding(15).foregroundStyle(Palette.ink)
            .activityBackgroundTint(Palette.card)
            .activitySystemActionForegroundColor(Palette.ink)
            .widgetURL(url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 4) {
                        islandMark(context)
                        Text(caption(context)).font(.caption.bold()).foregroundStyle(islandTeal)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(context).font(.headline)
                        .multilineTextAlignment(.trailing).frame(maxWidth: 100)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.attributes.title).font(.headline)
                        .lineLimit(2).privacySensitive()
                }
            } compactLeading: {
                islandMark(context).accessibilityElement(children: .ignore)
                    .accessibilityLabel(caption(context))
            } compactTrailing: {
                countdown(context).frame(width: context.state.total >= 3600 ? 62 : 49)
                    .multilineTextAlignment(.trailing)
            } minimal: {
                islandMark(context).accessibilityElement(children: .ignore)
                    .accessibilityLabel(caption(context))
            }
            .widgetURL(url)
            .keylineTint(islandTeal)
        }
    }

    private func broom(_ edge: CGFloat) -> some View {
        ArtImage("BroomSmall").scaledToFit().frame(width: edge, height: edge)
    }

    @ViewBuilder private func islandMark(_ context: ActivityViewContext<CleaningAttributes>) -> some View {
        if !context.isStale, context.state.deadline != nil {
            broom(17)
        } else {
            Image(systemName: symbol(context)).foregroundStyle(islandTeal)
        }
    }

    private func symbol(_ context: ActivityViewContext<CleaningAttributes>) -> String {
        if context.isStale { return "sparkles" }
        return context.state.deadline == nil ? "pause.fill" : "hourglass"
    }

    private func caption(_ context: ActivityViewContext<CleaningAttributes>) -> String {
        if context.isStale { return L("时间到") }
        return context.state.deadline == nil ? L("已暂停") : L("打扫计时")
    }

    private func countdown(_ context: ActivityViewContext<CleaningAttributes>) -> some View {
        Group {
            if context.isStale {
                Text(verbatim: "0:00")
            } else if let end = context.state.deadline {
                let start = end.addingTimeInterval(-Double(context.state.total))
                Text(timerInterval: start...end, countsDown: true)
            } else {
                let seconds = context.state.seconds
                Text(verbatim: String(format: "%d:%02d", seconds / 60, seconds % 60))
            }
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.63)
    }
}
