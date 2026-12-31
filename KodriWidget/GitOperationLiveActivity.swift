// Live-Aktivitäten, Dynamic Island und Kontrollzentrum gibt es nur auf iPhone und iPad.
#if !targetEnvironment(macCatalyst)
import ActivityKit
import SwiftUI
import WidgetKit

/// Live-Aktivität auf dem Sperrbildschirm und in der Dynamic Island.
struct GitOperationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GitOperationAttributes.self) { context in
            // Systemhintergrund: passt sich automatisch an hellen und dunklen Sperrbildschirm an.
            LockScreenActivityView(context: context)
                .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            makeDynamicIsland(context)
        }
    }
}

/// Kommt kein Lebenszeichen mehr, wurde die App beendet: dann „Unterbrochen“ statt endlos „läuft …“ zeigen.
private extension ActivityViewContext<GitOperationAttributes> {
    var shownState: GitOperationAttributes.ContentState {
        guard isStale, !state.isFinished else { return state }
        return GitOperationAttributes.ContentState(phase: String(localized: "\(attributes.operation) unterbrochen"), detail: String(localized: "Öffne Kodri, um es neu zu starten."),
                                                   progress: nil, isFinished: true, isError: true)
    }
}

/// Eigene Funktion mit festen Typen, damit der Type-Checker nicht den ganzen Ausdruck auf einmal lösen muss.
private func makeDynamicIsland(_ context: ActivityViewContext<GitOperationAttributes>) -> DynamicIsland {
    let color: Color = statusColor(context.shownState)
    let symbol: String = statusSymbol(context)
    let link: URL? = repositoryLink(context.attributes.repository)
    let island: DynamicIsland = DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
            ExpandedLeadingView(symbol: symbol, color: color)
        }
        DynamicIslandExpandedRegion(.trailing) {
            ExpandedTrailingView(state: context.shownState)
        }
        DynamicIslandExpandedRegion(.center) {
            ExpandedCenterView(context: context)
        }
        DynamicIslandExpandedRegion(.bottom) {
            ExpandedBottomView(state: context.shownState)
        }
    } compactLeading: {
        Image(systemName: symbol)
            .foregroundStyle(color)
    } compactTrailing: {
        CompactTrailingView(context: context)
    } minimal: {
        MinimalActivityView(state: context.shownState, symbol: symbol)
    }
    return island
        .widgetURL(link)
        .keylineTint(color)
}

private struct ExpandedLeadingView: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.title2)
            .foregroundStyle(color)
            .padding(.leading, 4)
    }
}

private struct ExpandedTrailingView: View {
    let state: GitOperationAttributes.ContentState

    var body: some View {
        if let progress = state.progress, !state.isFinished {
            Text(progress, format: FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0)))
                .font(.headline.monospacedDigit())
                .padding(.trailing, 4)
        } else if state.isFinished {
            Image(systemName: state.isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(statusColor(state))
        }
    }
}

private struct ExpandedCenterView: View {
    let context: ActivityViewContext<GitOperationAttributes>

    var body: some View {
        VStack(spacing: 2) {
            Text(context.attributes.repository)
                .font(.headline)
                .lineLimit(1)
            Text(context.shownState.phase)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct ExpandedBottomView: View {
    let state: GitOperationAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let progress = state.progress, !state.isFinished {
                ProgressView(value: progress)
                    .tint(statusColor(state))
            } else if !state.isFinished {
                ProgressView(value: 0.3).hidden()
            }
            Text(state.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 6)
    }
}

private struct CompactTrailingView: View {
    let context: ActivityViewContext<GitOperationAttributes>

    var body: some View {
        if context.shownState.isFinished {
            Image(systemName: context.shownState.isError ? "xmark" : "checkmark")
                .foregroundStyle(statusColor(context.shownState))
        } else if let progress = context.shownState.progress {
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .tint(statusColor(context.shownState))
                .frame(width: 18, height: 18)
        } else {
            Text(context.attributes.operation)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: 52)
        }
    }
}

private struct MinimalActivityView: View {
    let state: GitOperationAttributes.ContentState
    let symbol: String

    var body: some View {
        if state.isFinished {
            Image(systemName: state.isError ? "xmark" : "checkmark")
                .foregroundStyle(statusColor(state))
        } else {
            Image(systemName: symbol)
                .foregroundStyle(statusColor(state))
        }
    }
}

private func statusSymbol(_ context: ActivityViewContext<GitOperationAttributes>) -> String {
    context.attributes.symbol
}

private func statusColor(_ state: GitOperationAttributes.ContentState) -> Color {
    if state.isError { return .red }
    if state.isFinished { return .green }
    return .blue
}

private func repositoryLink(_ name: String) -> URL? {
    var components = URLComponents()
    components.scheme = "kodri"
    components.host = "repo"
    components.path = "/" + name
    return components.url
}

private struct LockScreenActivityView: View {
    let context: ActivityViewContext<GitOperationAttributes>

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: context.attributes.symbol)
                .font(.title)
                .foregroundStyle(statusColor(context.shownState))
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(context.attributes.repository).font(.headline).lineLimit(1)
                    Spacer()
                    Text("Kodri").font(.caption2).foregroundStyle(.secondary)
                }
                Text(context.shownState.phase).font(.subheadline)
                if let progress = context.shownState.progress, !context.shownState.isFinished {
                    ProgressView(value: progress).tint(statusColor(context.shownState))
                }
                Text(context.shownState.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding()
    }
}
#endif
