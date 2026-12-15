import Foundation
import Testing
@testable import another_iptv_player

/// The category editor (#116): the ordering and merge rules, how `HiddenCategoryStore`
/// stores an edit, and the order `PlaylistContentStore` publishes, also after a refresh.
@MainActor
@Suite("Category layout")
struct CategoryLayoutTests {
    private let playlist = PlaylistCatalogFixture.playlist()

    /// A store over a defaults suite of its own, so nothing touches the app's settings.
    private func makePreferences() -> HiddenCategoryStore {
        let suite = "CategoryLayoutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return HiddenCategoryStore(defaults: defaults)
    }

    // MARK: - Rules

    @Test
    func arrangedPutsOrderedIdsFirstAndNewOnesAtTheEndInTheirOrder() {
        let result = CategoryLayout.arranged(["a", "b", "c", "d", "e"], order: ["c", "x", "a"], id: { $0 })
        #expect(result == ["c", "a", "b", "d", "e"])
    }

    @Test
    func arrangedWithoutAnOrderKeepsTheInput() {
        #expect(CategoryLayout.arranged(["b", "a"], order: [], id: { $0 }) == ["b", "a"])
    }

    @Test
    func providerOrderedSortsBySortIndexAndKeepsTiesStable() {
        let categories = [
            PlaylistCatalogFixture.category("c", type: "live", sortIndex: 2, in: playlist),
            PlaylistCatalogFixture.category("a", type: "live", sortIndex: 0, in: playlist),
            PlaylistCatalogFixture.category("b1", type: "live", sortIndex: 1, in: playlist),
            PlaylistCatalogFixture.category("b2", type: "live", sortIndex: 1, in: playlist),
        ]
        #expect(CategoryLayout.providerOrdered(categories).map(\.id) == ["a", "b1", "b2", "c"])
    }

    @Test
    func mergedOrderKeepsMissingIdsAfterTheirFormerPredecessor() {
        // "x" left the panel after "b", "y" was the first one.
        let previous = ["y", "a", "b", "x", "c"]
        let edited = ["c", "b", "a"]
        #expect(CategoryLayout.mergedOrder(edited: edited, previous: previous) == ["y", "c", "b", "x", "a"])
    }

    @Test
    func mergedOrderWithNothingMissingIsTheEdit() {
        #expect(CategoryLayout.mergedOrder(edited: ["b", "a", "n"], previous: ["a", "b"]) == ["b", "a", "n"])
    }

    @Test
    func mergedHiddenKeepsTheStateOfCategoriesTheEditorDidNotShow() {
        let result = CategoryLayout.mergedHidden(
            edited: ["b"],
            presentIds: ["a", "b", "c"],
            previous: ["a", "gone"]
        )
        #expect(result == ["b", "gone"])
    }

    // MARK: - Storage

    @Test
    func hiddenCategoriesStoredBeforeTheEditorAreReadAsTheyAre() {
        let preferences = makePreferences()
        preferences.setHidden(true, playlistId: playlist.id, type: "vod", categoryId: "10")
        #expect(preferences.hiddenIds(playlistId: playlist.id, type: "vod") == ["10"])
        #expect(preferences.order(playlistId: playlist.id, type: "vod").isEmpty)
    }

    @Test
    func saveLayoutStoresOrderAndHiddenAndSignalsTheOrder() {
        let preferences = makePreferences()
        var signals: [String] = []
        let watch = preferences.orderDidChange.sink { signals.append($0.type) }
        defer { watch.cancel() }
        let version = preferences.version

        preferences.saveLayout(
            playlistId: playlist.id,
            type: "live",
            providerOrder: ["1", "2", "3"],
            editedOrder: ["3", "1", "2"],
            hidden: ["2"]
        )

        #expect(preferences.order(playlistId: playlist.id, type: "live") == ["3", "1", "2"])
        #expect(preferences.hiddenIds(playlistId: playlist.id, type: "live") == ["2"])
        #expect(preferences.version == version + 1)
        #expect(signals == ["live"])
        // The other types are untouched.
        #expect(preferences.order(playlistId: playlist.id, type: "vod").isEmpty)
    }

    @Test
    func anEditBackInThePanelsOrderDropsTheStoredOrder() {
        let preferences = makePreferences()
        preferences.saveLayout(playlistId: playlist.id, type: "vod", providerOrder: ["a", "b"], editedOrder: ["b", "a"], hidden: [])
        preferences.saveLayout(playlistId: playlist.id, type: "vod", providerOrder: ["a", "b"], editedOrder: ["a", "b"], hidden: [])
        #expect(preferences.order(playlistId: playlist.id, type: "vod").isEmpty)
    }

    @Test
    func onlyHidingSendsNoOrderSignal() {
        let preferences = makePreferences()
        var signals = 0
        let watch = preferences.orderDidChange.sink { _ in signals += 1 }
        defer { watch.cancel() }
        preferences.saveLayout(playlistId: playlist.id, type: "vod", providerOrder: ["a", "b"], editedOrder: ["a", "b"], hidden: ["a", "b"])
        #expect(signals == 0)
        #expect(preferences.hiddenIds(playlistId: playlist.id, type: "vod") == ["a", "b"])
    }

    @Test
    func saveLayoutKeepsCategoriesThePanelNoLongerSends() {
        let preferences = makePreferences()
        preferences.saveLayout(playlistId: playlist.id, type: "series", providerOrder: ["a", "b", "x"], editedOrder: ["x", "b", "a"], hidden: ["x"])
        // "x" is gone after a refresh; the user shows "a" and keeps the order.
        preferences.saveLayout(playlistId: playlist.id, type: "series", providerOrder: ["a", "b"], editedOrder: ["b", "a"], hidden: [])
        #expect(preferences.order(playlistId: playlist.id, type: "series") == ["x", "b", "a"])
        #expect(preferences.hiddenIds(playlistId: playlist.id, type: "series") == ["x"])
    }

    @Test
    func removeAllDropsOrderAndHiddenOfEveryType() {
        let preferences = makePreferences()
        preferences.saveLayout(playlistId: playlist.id, type: "live", providerOrder: ["1", "2"], editedOrder: ["2", "1"], hidden: ["1"])
        preferences.setHidden(true, playlistId: playlist.id, type: "m3u", categoryId: "News")
        preferences.removeAll(playlistId: playlist.id)
        #expect(preferences.order(playlistId: playlist.id, type: "live").isEmpty)
        #expect(preferences.hiddenIds(playlistId: playlist.id, type: "live").isEmpty)
        #expect(preferences.hiddenIds(playlistId: playlist.id, type: "m3u").isEmpty)
    }

    // MARK: - Content store

    private func liveCategories(_ ids: [(id: String, name: String)]) throws -> [XtreamCategory] {
        try PlaylistCatalogFixture.panelObjects(ids.map { ["category_id": $0.id, "category_name": $0.name] as [String: Any] })
    }

    @Test
    func theStorePublishesTheSavedOrderAndKeepsItThroughARefresh() async throws {
        let database = try await PlaylistCatalogFixture.database(with: playlist)
        var payload = CannedXtreamAPIClient.Payload()
        payload.liveCategories = try liveCategories([("1", "News"), ("2", "Sport"), ("3", "Kids")])
        payload.liveStreams = try PlaylistCatalogFixture.panelObjects([
            ["stream_id": 1, "name": "One", "category_id": "1"],
            ["stream_id": 2, "name": "Two", "category_id": "2"],
            ["stream_id": 3, "name": "Three", "category_id": "3"],
        ])
        let client = CannedXtreamAPIClient(playlist: playlist, payload: payload)
        let preferences = makePreferences()
        let store = PlaylistContentStore(database: database, makeClient: { _ in client }, categoryPreferences: preferences)
        // An empty catalog bootstraps from the panel.
        await store.loadPlaylist(playlist)
        #expect(store.liveCategories.map(\.id) == ["1", "2", "3"])

        let revision = store.liveRevision
        preferences.saveLayout(
            playlistId: playlist.id,
            type: "live",
            providerOrder: ["1", "2", "3"],
            editedOrder: ["3", "1", "2"],
            hidden: ["2"]
        )
        // Re-sorted on the spot, with the type's revision as the signal.
        #expect(store.liveCategories.map(\.id) == ["3", "1", "2"])
        #expect(store.liveRevision == revision + 1)

        // The panel drops "1" and adds "4": the new one comes last, the rest keeps its order.
        // Its channel goes with it, or it would come back as "uncategorized".
        let allStreams = client.payload.liveStreams
        client.payload.liveCategories = try liveCategories([("2", "Sport"), ("3", "Kids"), ("4", "Movies")])
        client.payload.liveStreams = allStreams.filter { $0.categoryId != "1" }
        await store.refreshFromNetwork(playlist: playlist, only: .live)
        #expect(store.refreshError == nil)
        #expect(store.liveCategories.map(\.id) == ["3", "2", "4"])
        #expect(preferences.hiddenIds(playlistId: playlist.id, type: "live") == ["2"])

        // "1" comes back and takes up its old place after "3".
        client.payload.liveCategories = try liveCategories([("1", "News"), ("2", "Sport"), ("3", "Kids"), ("4", "Movies")])
        client.payload.liveStreams = allStreams
        await store.refreshFromNetwork(playlist: playlist, only: .live)
        #expect(store.liveCategories.map(\.id) == ["3", "1", "2", "4"])

        // A store opened later reads the same order from the start.
        let reopened = PlaylistContentStore(database: database, makeClient: { _ in client }, categoryPreferences: preferences)
        await reopened.loadPlaylist(playlist)
        #expect(reopened.liveCategories.map(\.id) == ["3", "1", "2", "4"])
    }

    @Test
    func anOrderOfAnotherPlaylistChangesNothing() async throws {
        let database = try await PlaylistCatalogFixture.database(with: playlist)
        var payload = CannedXtreamAPIClient.Payload()
        payload.vodCategories = try liveCategories([("10", "Drama"), ("11", "Comedy")])
        let client = CannedXtreamAPIClient(playlist: playlist, payload: payload)
        let preferences = makePreferences()
        let store = PlaylistContentStore(database: database, makeClient: { _ in client }, categoryPreferences: preferences)
        await store.loadPlaylist(playlist)
        let revision = store.vodRevision

        preferences.saveLayout(playlistId: UUID(), type: "vod", providerOrder: ["10", "11"], editedOrder: ["11", "10"], hidden: [])

        #expect(store.vodCategories.map(\.id) == ["10", "11"])
        #expect(store.vodRevision == revision)
    }
}
