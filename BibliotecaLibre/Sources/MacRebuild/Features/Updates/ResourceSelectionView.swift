import SwiftUI

/// Checklist for an LX3 catalog: everything, whole languages, a type within a language, or single resources.
struct ResourceSelectionView: View {
    @Bindable var downloads: ResourceDownloadController
    let install: () -> Void
    @RebuildViewState private var expanded: Set<String> = []
    @RebuildViewState private var filter = ""

    private struct TypeGroup: Identifiable {
        let id: String
        let type: String
        let resources: [ResourceCatalogEntry]
    }
    private struct LanguageGroup: Identifiable {
        let id: String
        let types: [TypeGroup]
        var resources: [ResourceCatalogEntry] { types.flatMap(\.resources) }
    }
    static let typeOrder = ["bible", "commentary", "dictionary", "lexicon", "concordance", "grammar", "atlas",
                            "devotional", "sermons", "course", "monograph", "other"]
    static func typeTitle(_ type: String) -> String {
        switch type {
        case "bible": L("Biblias")
        case "commentary": L("Comentarios bíblicos")
        case "dictionary": L("Diccionarios y enciclopedias")
        case "lexicon": L("Léxicos")
        case "concordance": L("Concordancias")
        case "grammar": L("Gramáticas")
        case "atlas": L("Atlas")
        case "devotional": L("Devocionales")
        case "sermons": L("Sermones y bosquejos")
        case "course": L("Manuales y cursos")
        case "monograph": L("Libros y monografías")
        default: L("Otros recursos")
        }
    }
    static func languageTitle(_ code: String) -> String {
        guard code != "und" else { return L("Idioma sin especificar") }
        let locale = AppPreferences.shared.language.locale
        return locale.localizedString(forLanguageCode: code)?.capitalized(with: locale) ?? code.uppercased()
    }
    private var groups: [LanguageGroup] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        let visible = downloads.visibleResources.filter {
            query.isEmpty || $0.title.localizedStandardContains(query) || ($0.author ?? "").localizedStandardContains(query)
        }
        let byLanguage = Dictionary(grouping: visible, by: \.language)
        return byLanguage.map { language, resources in
            let types = Dictionary(grouping: resources, by: \.type).map { type, items in
                TypeGroup(id: language + "/" + type, type: type,
                          resources: items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
            }.sorted { (Self.typeOrder.firstIndex(of: $0.type) ?? 99) < (Self.typeOrder.firstIndex(of: $1.type) ?? 99) }
            return LanguageGroup(id: language, types: types)
        }.sorted { a, b in
            let (x, y) = (a.resources.count, b.resources.count)
            return x != y ? x > y : Self.languageTitle(a.id) < Self.languageTitle(b.id)
        }
    }
    private enum Mark { case none, some, all }
    private func mark(_ resources: [ResourceCatalogEntry]) -> Mark {
        let count = resources.filter { downloads.selection.contains($0.id) }.count
        return count == 0 ? .none : count == resources.count ? .all : .some
    }
    private func checkbox(_ resources: [ResourceCatalogEntry]) -> some View {
        let state = mark(resources)
        return Button {
            downloads.setSelected(resources.map(\.id), state != .all)
        } label: {
            Image(systemName: state == .all ? "checkmark.square.fill" : state == .some ? "minus.square.fill" : "square")
                .font(.system(size: 15)).foregroundStyle(state == .none ? Color.secondary : Color.accentColor)
                .frame(width: 20)
        }.buttonStyle(.plain).accessibilityValue(state == .all ? L("Seleccionado") : state == .some ? L("Selección parcial") : L("Sin seleccionar"))
    }
    private func size(_ resources: [ResourceCatalogEntry]) -> String {
        ByteCountFormatter.string(fromByteCount: resources.reduce(0) { $0 + $1.downloadBytes }, countStyle: .file)
    }
    private func summary(_ resources: [ResourceCatalogEntry]) -> String {
        LF("{count} recursos · {size}", ["count": String(resources.count), "size": size(resources)])
    }
    private func disclosure(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) || !filter.isEmpty }, set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }

    var body: some View {
        let groups = groups
        let all = downloads.visibleResources
        let planned = downloads.plannedDownload
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                checkbox(all)
                Text(L("Seleccionar todo")).font(.headline)
                Text(summary(all)).font(.callout).foregroundStyle(.secondary)
                Spacer()
                TextField(L("Buscar recursos"), text: $filter).macInputStyle().frame(width: 200)
            }
            // Quick language toggles: one click selects or clears a whole language.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(groups) { group in
                        let state = mark(group.resources)
                        Button {
                            downloads.setSelected(group.resources.map(\.id), state != .all)
                        } label: {
                            Label(Self.languageTitle(group.id) + " (\(group.resources.count))",
                                  systemImage: state == .all ? "checkmark.circle.fill" : state == .some ? "minus.circle.fill" : "circle")
                        }.buttonStyle(.bordered).tint(state == .none ? nil : Color.accentColor)
                    }
                }
            }
            List {
                ForEach(groups) { language in
                    DisclosureGroup(isExpanded: disclosure(language.id)) {
                        ForEach(language.types) { type in
                            DisclosureGroup(isExpanded: disclosure(type.id)) {
                                ForEach(type.resources) { resource in resourceRow(resource) }
                            } label: {
                                HStack(spacing: 8) {
                                    checkbox(type.resources)
                                    Text(Self.typeTitle(type.type))
                                    Spacer()
                                    Text(summary(type.resources)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            checkbox(language.resources)
                            Text(Self.languageTitle(language.id)).font(.headline)
                            Spacer()
                            Text(summary(language.resources)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }.listStyle(.inset).frame(minHeight: 260, maxHeight: 380)
            HStack {
                Button(L("Volver")) { downloads.closeCatalog() }
                Spacer()
                Text(LF("{count} recursos · {size}", ["count": String(planned.count),
                                                      "size": ByteCountFormatter.string(fromByteCount: planned.bytes, countStyle: .file)]))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Button(L("Descargar e instalar"), action: install)
                    .keyboardShortcut(.defaultAction).disabled(downloads.selection.isEmpty)
            }
        }
    }
    private func resourceRow(_ resource: ResourceCatalogEntry) -> some View {
        HStack(spacing: 8) {
            checkbox([resource])
            VStack(alignment: .leading, spacing: 2) {
                Text(resource.title).lineLimit(2)
                if let author = resource.author, !author.isEmpty { Text(author).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            if downloads.installedIDs.contains(resource.id) {
                Text(L("Instalado")).font(.caption).foregroundStyle(.green)
            }
            Text(ByteCountFormatter.string(fromByteCount: resource.downloadBytes, countStyle: .file))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }.contentShape(Rectangle()).onTapGesture { downloads.setSelected([resource.id], !downloads.selection.contains(resource.id)) }
    }
}
