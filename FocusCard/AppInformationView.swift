import SwiftUI

private struct AppInformationSection: Decodable, Identifiable {
    let id: String
    let title: String
    let body: String
}

private struct AppInformation: Decodable {
    let privacy: [AppInformationSection]
    let support: [AppInformationSection]

    static let bundled: AppInformation? = {
        guard let url = Bundle.main.url(forResource: "AppInformation", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AppInformation.self, from: data)
    }()
}

struct AppInformationView: View {
    enum Topic {
        case privacy, support
    }

    let topic: Topic

    var body: some View {
        List {
            AppInformationLinks(topic: topic)

            if let information = AppInformation.bundled {
                ForEach(topic == .privacy ? information.privacy : information.support) { section in
                    Section {
                        Text(verbatim: section.body)
                            .textSelection(.enabled)
                    } header: {
                        Text(verbatim: section.title)
                    }
                    .listRowBackground(FC.paper)
                }
            } else {
                Text("This information could not be loaded. Please reopen the app.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(FC.paper)
        .foregroundStyle(FC.ink)
        .navigationTitle(topic == .privacy ? "Privacy & data" : "Help & support")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(FC.paper, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}

private struct AppInformationLinks: View {
    let topic: AppInformationView.Topic

    private var page: String {
        topic == .privacy ? "privacy" : "support"
    }

    private var websiteURL: URL? {
        URL(string: "https://yeevorm.com/en/products/focari/\(page)")
    }

    var body: some View {
        Section {
            if let url = websiteURL {
                Link(destination: url) {
                    if topic == .privacy {
                        Label("View privacy policy", systemImage: "arrow.up.right.square")
                    } else {
                        Label("Visit help & support", systemImage: "arrow.up.right.square")
                    }
                }
            }
        } header: {
            if topic == .privacy {
                Text("Privacy policy on yeevorm.com")
            } else {
                Text("Help & support on yeevorm.com")
            }
        } footer: {
            Text("Opens in your browser. Offline information is available below.")
        }
        .listRowBackground(FC.paper)

        Section {
            Text(verbatim: "YEEVORM BV")
            Text(verbatim: "info@yeevorm.com")
                .textSelection(.enabled)
            if let url = URL(string: "mailto:info@yeevorm.com?subject=Focari%20Support") {
                Link(destination: url) {
                    Label("Email us", systemImage: "envelope")
                }
            }
        } header: {
            Text("Contact")
        } footer: {
            Text("For help or privacy requests, email us. If email is not configured on this device, copy the address into your preferred email app.")
        }
        .listRowBackground(FC.paper)
    }
}
