import SwiftUI
import ShadowCore

/// Search in the titles and the typed text of all books. Handwriting is not searched.
struct SearchView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let open: (SearchIndex.Hit) -> Void
    @State private var query = ""
    @State private var index = SearchIndex()
    @State private var hits: [SearchIndex.Hit] = []
    /// counts up as pages are read: the results follow
    @State private var read = 0
    @State private var ready = false
    /// what the results on screen are for
    @State private var shownFor = ""
    @FocusState private var focused: Bool

    private struct Ask: Equatable { var query: String; var read: Int }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.mute)
                    TextField("Search titles and typed text in all books", text: $query)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .focused($focused)
                        .onSubmit { if let h = hits.first { open(h) } }
                        .accessibilityIdentifier("searchField")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.mute) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear")
                    }
                }
                .padding(.horizontal, 14).frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.pane2))
                .padding(14)
                if !ready { ProgressView("Reading your pages…").font(.system(size: 13)).padding(.bottom, 8) }
                results
            }
            .background(Theme.pane.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Theme.accent)
        .task { await readPages() }
        .task(id: Ask(query: query, read: read)) { await look() }
        .onAppear { focused = true }
    }

    @ViewBuilder private var results: some View {
        if hits.isEmpty {
            Spacer()
            if ready, !shownFor.isEmpty, shownFor == query { Text("Nothing found").foregroundStyle(Theme.mute) }
            Spacer()
        } else {
            List(hits) { h in
                Button { open(h) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(h.snippet).font(.system(size: 15)).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: HTML.startsArabic(h.snippet) == true ? .trailing : .leading)
                        Text(h.path).font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1).truncationMode(.head)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("searchHit")
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    /// Titles at once, then the text of the pages, a few at a time, in the background.
    private func readPages() async {
        guard !ready, let lib = model.library else { return }
        let all = lib.searchTitles()
        index = SearchIndex()
        index.add(all.titles)
        read += 1
        let store = lib.store
        for start in stride(from: 0, to: all.pages.count, by: 40) {
            let part = Array(all.pages[start..<min(start + 40, all.pages.count)])
            // pages saved a moment ago may not be on disk yet
            var fresh: [String: [JSON]] = [:]
            for p in part { if let d = lib.cachedDoc(p.id) { fresh[p.id] = d.blocks } }
            let memory = fresh
            let more = await Task.detached(priority: .userInitiated) {
                part.flatMap { p in
                    autoreleasepool { SearchIndex.entries(page: p.id, blocks: memory[p.id] ?? store.loadDoc(id: p.id)?.blocks ?? [], path: p.path) }
                }
            }.value
            if Task.isCancelled { return }
            index.add(more)
            read += 1
        }
        ready = true
    }

    private func look() async {
        let q = query, index = self.index
        // while you type, only the last letters count
        try? await Task.sleep(nanoseconds: 80_000_000)
        if Task.isCancelled { return }
        let work = Task.detached(priority: .userInitiated) { index.find(q) }
        let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if Task.isCancelled { return }
        hits = found
        shownFor = q
    }
}
