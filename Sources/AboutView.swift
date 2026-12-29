import SwiftUI

/// Pagina "Informazioni": chi fa l'app e dove trovarlo.
struct AboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let marketing = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(marketing) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Sviluppata da", value: "Matteo Triggiani")
                Link(destination: URL(string: "https://mtriggiani.me")!) {
                    Label("mtriggiani.me", systemImage: "globe")
                }
                Link(destination: URL(string: "https://github.com/davvore33")!) {
                    Label("github.com/davvore33", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }

            Section {
                LabeledContent("Versione", value: version)
            } header: {
                Text(verbatim: "Bellowscope")
            }
        }
        .navigationTitle("Informazioni")
    }
}
