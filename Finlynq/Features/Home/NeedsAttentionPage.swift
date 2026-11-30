import SwiftUI

/// Home's "Show all": everything that needs attention, most urgent first, under Critical, To do, Warnings and Info.
/// iPhone and iPad show the rows in cards (HomeAttentionAll.dc.html), centered on iPad; the Mac shows one table with
/// the page each row opens (MacHomeAttentionAll.dc.html).
struct NeedsAttentionPage: View {
    /// Nil until Home has loaded.
    let items: [AttentionItem]?
    /// Loads Home's data, for a page opened before Home loaded (Home doesn't load while this page covers it).
    var load: () async -> Void = {}

    var body: some View {
        Group {
            if let items { content(items) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Theme.page)
        .navigationTitle("Needs attention")
        .task { if items == nil { await load() } }
    }

    @ViewBuilder private func content(_ items: [AttentionItem]) -> some View {
        let countText = "\(items.count) \(items.count == 1 ? "item" : "items")"
        #if os(macOS)
        MacAttentionTable(items: items, summary: countText + ", most urgent first. "
            + "Double-click a row, or press Return, to open the page that fixes it.")
        #else
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(countText + " \u{00B7} most urgent first").font(.footnote).foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 4)
                if items.isEmpty {
                    Label("You're all caught up", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.positive).font(.subheadline.weight(.semibold)).padding(.horizontal, 4)
                }
                ForEach(HomeModel.grouped(items), id: \.group) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.group.title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
                        Card(padding: 0) {
                            DividedRows(items: group.items) { item in
                                NavigationLink(value: item.route) { AttentionRow(item: item) }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 2)
                        }
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        #endif
    }
}

#if os(macOS)
/// The Mac list: one table grouped by severity, with the page each row opens. Double-click or Return opens it.
private struct MacAttentionTable: View {
    let items: [AttentionItem]
    let summary: String
    @State private var selection: String?
    @State private var opened: AppRoute?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(summary).foregroundStyle(Theme.secondary)
            Table(of: AttentionItem.self, selection: $selection) {
                TableColumn("Item") { item in
                    HStack(spacing: 10) {
                        AttentionTile(item: item, layout: .mac)
                        Text(item.title).fontWeight(.semibold).lineLimit(1)
                    }
                }
                .width(min: 220, ideal: 330)
                TableColumn("Detail") { item in Text(item.subtitle).foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 220)
                TableColumn("Opens") { item in Text(HomeModel.opensLabel(item.route)).foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 120, ideal: 200, max: 220)
                TableColumn("") { _ in
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                .width(20)
            } rows: {
                ForEach(HomeModel.grouped(items), id: \.group) { group in
                    Section {
                        ForEach(group.items) { TableRow($0) }
                    } header: {
                        HStack {
                            Text(group.group.title)
                            Spacer()
                            Text("\(group.items.count)").foregroundStyle(Theme.secondary).monospacedDigit()
                        }
                        .fontWeight(.semibold).foregroundStyle(Theme.text)
                    }
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .environment(\.defaultMinListRowHeight, 44)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: String.self) { ids in
                if let route = route(ids) { Button("Open") { opened = route } }
            } primaryAction: { ids in
                opened = route(ids)
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .navigationDestination(item: $opened) { RouteDestination(route: $0) }
    }

    private func route(_ ids: Set<String>) -> AppRoute? {
        ids.first.flatMap { id in items.first { $0.id == id }?.route }
    }
}
#endif
