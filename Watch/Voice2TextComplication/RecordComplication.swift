import SwiftUI
import WidgetKit

/// Watch-face complication / Smart Stack widget: tap to open Voice2Text and start recording.
@main
struct RecordComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Voice2TextRecord", provider: Provider()) { _ in
            ComplicationView()
                .widgetURL(URL(string: "voice2text://record"))
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Dictate")
        .description("Start a Voice2Text dictation.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct Provider: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }

    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now)], policy: .never))
    }
}

struct ComplicationView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryRectangular:
            // Static label: showing the last snippet or "N waiting" needs an App Group shared with the
            // app, which a free Personal Team can't be relied on to provision. See README.
            VStack(alignment: .leading, spacing: 2) {
                Label("Dictate", systemImage: "mic.fill").font(.headline)
                Text("Tap to start recording").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            Label("Dictate", systemImage: "mic.fill")
        case .accessoryCorner:
            Image(systemName: "mic.fill")
                .font(.title2)
                .widgetLabel("Dictate")
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "mic.fill").font(.title2)
            }
        }
    }
}
