import Foundation
import Combine

/// Playlist + içerik tipi başına gizlenmiş kategori ID'lerini UserDefaults'ta saklar.
/// Yazımda `@Published` versiyon artar; `@ObservedObject` kullanan view'lar otomatik yenilenir.
///
/// Also keeps the order the user gave the categories in the category editor, under a
/// key of its own, so the hidden lists written before the editor existed are read as
/// they are. Both are kept by category id and outlive a playlist refresh: a category
/// the panel no longer sends keeps its place and its hidden state, and is where it was
/// when it comes back.
@MainActor
final class HiddenCategoryStore: ObservableObject {
    static let shared = HiddenCategoryStore()

    @Published private(set) var version: Int = 0

    /// Sent after `saveLayout` changed the order of a playlist's categories of one type.
    /// `PlaylistContentStore` listens to put its lists in the new order.
    let orderDidChange = PassthroughSubject<(playlistId: UUID, type: String), Never>()

    private let defaults: UserDefaults

    /// The app only ever uses `shared`; tests pass a suite of their own.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Every content type that has hidden categories or an order.
    private static let types = ["live", "vod", "series", "m3u"]

    private static func storageKey(playlistId: UUID, type: String) -> String {
        "hidden_categories.\(playlistId.uuidString).\(type)"
    }

    private static func orderKey(playlistId: UUID, type: String) -> String {
        "category_order.\(playlistId.uuidString).\(type)"
    }

    func hiddenIds(playlistId: UUID, type: String) -> Set<String> {
        let arr = defaults.stringArray(forKey: Self.storageKey(playlistId: playlistId, type: type)) ?? []
        return Set(arr)
    }

    func isHidden(playlistId: UUID, type: String, categoryId: String) -> Bool {
        hiddenIds(playlistId: playlistId, type: type).contains(categoryId)
    }

    func setHidden(_ hide: Bool, playlistId: UUID, type: String, categoryId: String) {
        var current = hiddenIds(playlistId: playlistId, type: type)
        let changed: Bool
        if hide {
            changed = current.insert(categoryId).inserted
        } else {
            changed = current.remove(categoryId) != nil
        }
        guard changed else { return }
        defaults.set(Array(current), forKey: Self.storageKey(playlistId: playlistId, type: type))
        version &+= 1
    }

    func toggle(playlistId: UUID, type: String, categoryId: String) {
        let isCurrentlyHidden = isHidden(playlistId: playlistId, type: type, categoryId: categoryId)
        setHidden(!isCurrentlyHidden, playlistId: playlistId, type: type, categoryId: categoryId)
    }

    // MARK: - Order

    /// The category ids in the order the user chose; empty when they never chose one,
    /// and then the panel's order applies.
    func order(playlistId: UUID, type: String) -> [String] {
        defaults.stringArray(forKey: Self.orderKey(playlistId: playlistId, type: type)) ?? []
    }

    /// Stores what the category editor ends with, in one change.
    ///
    /// - Parameters:
    ///   - providerOrder: The ids of the categories the playlist has now, in the panel's
    ///     order. Ids missing from it are categories the panel no longer sends: their
    ///     place and hidden state are kept.
    ///   - editedOrder: The ids of `providerOrder` in the order the editor shows them.
    ///   - hidden: The ids among them that are unchecked.
    func saveLayout(
        playlistId: UUID,
        type: String,
        providerOrder: [String],
        editedOrder: [String],
        hidden: Set<String>
    ) {
        let hiddenKey = Self.storageKey(playlistId: playlistId, type: type)
        let orderKey = Self.orderKey(playlistId: playlistId, type: type)
        let previousOrder = order(playlistId: playlistId, type: type)

        let newHidden = CategoryLayout.mergedHidden(
            edited: hidden,
            presentIds: Set(providerOrder),
            previous: hiddenIds(playlistId: playlistId, type: type)
        )
        defaults.set(Array(newHidden), forKey: hiddenKey)

        // Back in the panel's order: nothing to store, and categories the panel adds
        // later then come in at the place it gives them.
        let newOrder = editedOrder == providerOrder
            ? []
            : CategoryLayout.mergedOrder(edited: editedOrder, previous: previousOrder)
        if newOrder.isEmpty {
            defaults.removeObject(forKey: orderKey)
        } else {
            defaults.set(newOrder, forKey: orderKey)
        }

        version &+= 1
        if newOrder != previousOrder {
            orderDidChange.send((playlistId: playlistId, type: type))
        }
    }

    /// Playlist silindiğinde çağrılır — bu playlist'e ait tüm gizli kategori kayıtlarını siler.
    /// The category order goes with them.
    func removeAll(playlistId: UUID) {
        var changed = false
        for type in Self.types {
            for key in [Self.storageKey(playlistId: playlistId, type: type), Self.orderKey(playlistId: playlistId, type: type)] {
                if defaults.object(forKey: key) != nil {
                    defaults.removeObject(forKey: key)
                    changed = true
                }
            }
        }
        if changed { version &+= 1 }
    }
}

/// The rules of the category editor, apart from any storage so they can be tested.
nonisolated enum CategoryLayout {
    /// `items` in the user's `order`. Items the order does not name (categories that
    /// are new since it was saved) follow, in the order they came in.
    static func arranged<T>(_ items: [T], order: [String], id: (T) -> String) -> [T] {
        guard !order.isEmpty, items.count > 1 else { return items }
        var rank: [String: Int] = [:]
        rank.reserveCapacity(order.count)
        for (index, value) in order.enumerated() where rank[value] == nil {
            rank[value] = index
        }
        var known: [(rank: Int, item: T)] = []
        var unknown: [T] = []
        for item in items {
            if let r = rank[id(item)] {
                known.append((r, item))
            } else {
                unknown.append(item)
            }
        }
        known.sort { $0.rank < $1.rank }
        return known.map(\.item) + unknown
    }

    /// Categories in the panel's order: by `sortIndex`, and where two share one, as
    /// they came in.
    static func providerOrdered(_ categories: [DBCategory]) -> [DBCategory] {
        categories.enumerated()
            .sorted { ($0.element.sortIndex, $0.offset) < ($1.element.sortIndex, $1.offset) }
            .map(\.element)
    }

    /// The order to store after an edit. `edited` holds the categories the playlist has
    /// now; ids of `previous` missing from it (categories the panel no longer sends)
    /// stay in the result, each right after the id it followed before, so a category
    /// that comes back takes up its old place.
    static func mergedOrder(edited: [String], previous: [String]) -> [String] {
        let editedSet = Set(edited)
        let missing = previous.filter { !editedSet.contains($0) }
        guard !missing.isEmpty else { return edited }

        var result = edited
        // Each missing id goes after its nearest predecessor in `previous` that is
        // already placed; with none, at the front, after missing ids placed before it.
        var frontInsertion = 0
        for (index, value) in previous.enumerated() where !editedSet.contains(value) {
            var anchor: Int?
            var lookBack = index - 1
            while lookBack >= 0 {
                if let position = result.firstIndex(of: previous[lookBack]) {
                    anchor = position
                    break
                }
                lookBack -= 1
            }
            if let anchor {
                result.insert(value, at: anchor + 1)
            } else {
                result.insert(value, at: frontInsertion)
                frontInsertion += 1
            }
        }
        return result
    }

    /// The hidden ids to store after an edit: `edited` for the categories the editor
    /// showed, and the earlier state for those the panel no longer sends.
    static func mergedHidden(edited: Set<String>, presentIds: Set<String>, previous: Set<String>) -> Set<String> {
        previous.subtracting(presentIds).union(edited.intersection(presentIds))
    }
}
