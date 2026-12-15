import SwiftUI

/// Category editor of one content type of an Xtream playlist: every category in one
/// list, a checkbox to show or hide each, and drag & drop to change the order.
///
/// Works on a copy and stores it on Done, as one change: the shelves behind the sheet
/// are rebuilt once, not on every tap. Hidden categories keep their place in the list,
/// so showing one again puts it back where it was.
struct CategoryEditorSheet: View {
    let playlistId: UUID
    /// "live", "vod" or "series".
    let type: String
    /// The ids of the categories in the panel's order, for "Reset Order" and to tell an order of
    /// the user's from none.
    let providerOrder: [String]

    @ObservedObject private var locale = LocalizationManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var rows: [CategoryPickerSheet.Entry]
    @State private var hidden: Set<String>
    @State private var query = ""
    /// Always active: it shows the drag handles.
    @State private var editMode = EditMode.active

    private let initialOrder: [String]
    private let initialHidden: Set<String>

    /// - Parameter entries: The categories in the order they are listed now.
    init(
        playlistId: UUID,
        type: String,
        entries: [CategoryPickerSheet.Entry],
        providerOrder: [String],
        hiddenIds: Set<String>
    ) {
        self.playlistId = playlistId
        self.type = type
        self.providerOrder = providerOrder
        let presentHidden = hiddenIds.intersection(entries.map(\.id))
        _rows = State(initialValue: entries)
        _hidden = State(initialValue: presentHidden)
        initialOrder = entries.map(\.id)
        initialHidden = presentHidden
    }

    private var hasChanges: Bool {
        rows.map(\.id) != initialOrder || hidden != initialHidden
    }

    /// Rows matching the search. Reordering is only offered without a search: a move
    /// within a filtered list has no clear place among the rows left out.
    private var shownRows: [CategoryPickerSheet.Entry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return rows }
        let search = CatalogTextSearch.Query(q)
        return rows.filter { search.matches($0.name) }
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        let shown = shownRows
        NavigationStack {
            content(shown)
                .navigationTitle(L("category_editor.title"))
                .navigationBarTitleDisplayMode(.inline)
                .searchable(
                    text: $query,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: L("category_picker.search_placeholder")
                )
                .toolbar { toolbar(shown) }
        }
        .interactiveDismissDisabled(hasChanges)
    }

    @ViewBuilder
    private func content(_ shown: [CategoryPickerSheet.Entry]) -> some View {
        if shown.isEmpty {
            ContentUnavailableView(
                L("category_picker.not_found.title"),
                systemImage: "magnifyingglass",
                description: Text(L("category_picker.not_found.message"))
            )
        } else {
            List {
                Section {
                    ForEach(shown) { entry in
                        row(entry)
                    }
                    .onMove(perform: moveAction)
                } header: {
                    Text(visibleCountText)
                } footer: {
                    Text(L(isSearching ? "category_editor.search_reorder_hint" : "category_editor.footer"))
                }
            }
            .listStyle(.insetGrouped)
            // Shows the drag handles. No `onDelete`, so no delete buttons come with it.
            .environment(\.editMode, $editMode)
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ shown: [CategoryPickerSheet.Entry]) -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(L("common.cancel")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(L("common.done")) {
                save()
                dismiss()
            }
            .fontWeight(.semibold)
        }
        ToolbarItem(placement: .bottomBar) {
            bulkMenu(shown)
        }
    }

    private var visibleCountText: String {
        let total = rows.count
        let visible = total - hidden.count
        return L("category_editor.visible_count", visible, total)
    }

    /// Nil while searching, which takes the drag handles away.
    private var moveAction: ((IndexSet, Int) -> Void)? {
        if isSearching { return nil }
        return { source, destination in
            rows.move(fromOffsets: source, toOffset: destination)
        }
    }

    private func row(_ entry: CategoryPickerSheet.Entry) -> some View {
        let isShown = !hidden.contains(entry.id)
        return Button {
            if isShown {
                hidden.insert(entry.id)
            } else {
                hidden.remove(entry.id)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isShown ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isShown ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(entry.name)
                    .foregroundStyle(isShown ? Color.primary : Color.secondary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(entry.count, format: .number)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.name)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }

    /// "Show All", "Hide All" and "Reset Order". The first two act on the rows the
    /// search leaves, so a search can show or hide a whole group of categories at once.
    private func bulkMenu(_ shown: [CategoryPickerSheet.Entry]) -> some View {
        Menu {
            Button {
                hidden.subtract(shown.map(\.id))
            } label: {
                Label(L("category_editor.show_all"), systemImage: "eye")
            }
            Button {
                hidden.formUnion(shown.map(\.id))
            } label: {
                Label(L("category_editor.hide_all"), systemImage: "eye.slash")
            }
            Divider()
            Button {
                withAnimation { resetOrder() }
            } label: {
                Label(L("category_editor.reset_order"), systemImage: "arrow.uturn.backward")
            }
            .disabled(rows.map(\.id) == providerOrder)
        } label: {
            Label(L("category_editor.more"), systemImage: "ellipsis.circle")
                .labelStyle(.titleAndIcon)
        }
    }

    private func resetOrder() {
        rows = CategoryLayout.arranged(rows, order: providerOrder, id: \.id)
    }

    private func save() {
        guard hasChanges else { return }
        HiddenCategoryStore.shared.saveLayout(
            playlistId: playlistId,
            type: type,
            providerOrder: providerOrder,
            editedOrder: rows.map(\.id),
            hidden: hidden
        )
    }
}
