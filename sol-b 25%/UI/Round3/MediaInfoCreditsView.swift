// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 track info and credits, driven by plain strings (no store dependency).

import SwiftUI

struct MediaInfoData: Equatable {
    struct Row: Equatable, Identifiable {
        var label: String
        var value: String
        var id: String { label }
    }
    struct Credit: Equatable, Identifiable {
        var role: String
        var names: [String]
        var id: String { role }
    }
    var title: String
    var subtitle: String = ""
    var info: [Row] = []
    var credits: [Credit] = []
}

struct MediaInfoCreditsView: View {
    let data: MediaInfoData

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(data.title).font(.headline)
                    if !data.subtitle.isEmpty {
                        Text(data.subtitle).font(.subheadline).foregroundColor(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if !data.info.isEmpty {
                Section(header: Text("Track info")) {
                    ForEach(data.info) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.label).font(.caption).foregroundColor(.secondary)
                            Text(row.value)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(row.label): \(row.value)")
                    }
                }
            }
            Section(header: Text("Credits")) {
                if data.credits.isEmpty {
                    Text("No credits available").foregroundColor(.secondary)
                }
                ForEach(data.credits) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.role).font(.caption).foregroundColor(.secondary)
                        Text(c.names.joined(separator: ", "))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(c.role): \(c.names.joined(separator: ", "))")
                }
            }
        }
        .navigationTitle("Media info")
    }
}

#if DEBUG
extension MediaInfoData {
    static let sample = MediaInfoData(
        title: "Sample Song", subtitle: "Sample Artist · Sample Album",
        info: [.init(label: "Duration", value: "3:42"), .init(label: "Format", value: "AAC 256 kbps")],
        credits: [.init(role: "Songwriter", names: ["A. Writer", "B. Writer"]), .init(role: "Producer", names: ["C. Maker"])])
}

struct MediaInfoCreditsView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationView { MediaInfoCreditsView(data: .sample) }.navigationViewStyle(.stack)
    }
}
#endif
