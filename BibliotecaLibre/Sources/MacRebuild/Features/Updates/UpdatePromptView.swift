import SwiftUI

/// Suggests a newer GitHub release at launch and shows its changelog before anything is installed.
struct UpdatePromptView: View {
    @Bindable var updater: AppUpdater
    let prompt: UpdatePrompt
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "arrow.down.app.fill").font(.system(size: 34)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Nueva versión de Libron-X")).font(.title2.weight(.semibold))
                    Text(LF("Libron-X {version} está disponible. Tienes la versión {installed}.",
                            ["version": prompt.version, "installed": updater.installedVersion]))
                        .foregroundStyle(.secondary)
                    if let date = prompt.publishedAt {
                        Text(date.formatted(date: .long, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text(L("Novedades")).font(.headline)
            ScrollView {
                ReleaseNotesMarkdownView(markdown: prompt.notes ?? "")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .frame(minHeight: 160, maxHeight: 340)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            if updater.isBusy || (!updater.status.isEmpty && updater.restartWhenReady) {
                HStack(spacing: 10) {
                    if updater.isBusy { ProgressView().controlSize(.small) }
                    Text(L(updater.status)).font(.callout).foregroundStyle(.secondary)
                }
            } else if updater.prepared != nil {
                Text(L("La actualización está lista. Libron-X se reiniciará para instalarla."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button(L("Omitir esta versión")) { updater.skip() }
                if let url = prompt.releaseURL { Link(L("Ver en GitHub"), destination: url).buttonStyle(.link) }
                Spacer()
                Button(L("Más tarde")) { updater.postpone() }.keyboardShortcut(.cancelAction)
                Button(L("Actualizar ahora")) { updater.updateNow() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(updater.restartWhenReady)
            }
        }
        .padding(22).frame(width: 560).modifier(MacPanelControlPresentation())
    }
}

/// Renders the subset of GitHub Markdown used in release notes: headings, bullets and inline styles.
struct ReleaseNotesMarkdownView: View {
    let markdown: String
    private enum Line: Hashable { case heading(String), bullet(String), text(String) }
    private var lines: [Line] {
        markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return nil }
            if line.hasPrefix("#") { return .heading(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)) }
            for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) { return .bullet(String(line.dropFirst(2))) }
            return .text(line)
        }
    }
    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if lines.isEmpty {
                Text(L("Esta versión no incluye notas de cambios.")).foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                switch line {
                case .heading(let text):
                    Text(inline(text)).font(.headline).padding(.top, 4)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(inline(text)).fixedSize(horizontal: false, vertical: true)
                    }
                case .text(let text):
                    Text(inline(text)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.font(.callout).textSelection(.enabled)
    }
}
