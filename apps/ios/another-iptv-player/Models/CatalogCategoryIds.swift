import Foundation

/// Panels list a title in more than one category: XUI-style panels send all of them in
/// `category_ids`, others repeat the title once per category. A row keeps one of them as
/// `categoryId`, which places it on its shelf; the others are stored, joined, in
/// `otherCategoryIds`. The featured titles (the carousel and "recently added") leave a
/// title out as soon as any of its categories is hidden: a movie of a hidden category
/// must not be advertised because the panel also filed it under "New".
nonisolated enum CatalogCategoryIds {
    static let separator: Character = ","

    /// All categories of every title, by title id, in the order the panel lists them.
    /// Covers both forms: the `category_ids` list and a title sent several times.
    static func collect<T>(
        _ items: [T],
        id: (T) -> Int,
        categoryId: (T) -> String?,
        categoryIds: (T) -> [String]?
    ) -> [Int: [String]] {
        var result: [Int: [String]] = [:]
        for item in items {
            let key = id(item)
            var ids = result[key] ?? []
            let listed = [categoryId(item)].compactMap { $0 } + (categoryIds(item) ?? [])
            for candidate in listed where !candidate.isEmpty && !ids.contains(candidate) {
                ids.append(candidate)
            }
            result[key] = ids
        }
        return result
    }

    /// The stored form of a title's categories besides `categoryId`; nil when there are
    /// none, which is the case for almost every title. An id that contains the
    /// separator cannot be stored and is left out.
    static func others(_ all: [String]?, besides categoryId: String?) -> String? {
        let others = (all ?? []).filter { $0 != categoryId && !$0.contains(separator) }
        return others.isEmpty ? nil : others.joined(separator: String(separator))
    }

    /// Whether a title sits in one of `hidden` through any of its categories.
    static func isHidden(categoryId: String?, otherCategoryIds: String?, in hidden: Set<String>) -> Bool {
        guard !hidden.isEmpty else { return false }
        if hidden.contains(categoryId ?? "") { return true }
        guard let otherCategoryIds else { return false }
        return otherCategoryIds.split(separator: separator).contains { hidden.contains(String($0)) }
    }
}

nonisolated extension DBVODStream {
    /// Whether any category of the movie is hidden, not only the one of its shelf.
    func isInHiddenCategory(_ hidden: Set<String>) -> Bool {
        CatalogCategoryIds.isHidden(categoryId: categoryId, otherCategoryIds: otherCategoryIds, in: hidden)
    }
}

nonisolated extension DBSeries {
    /// Whether any category of the series is hidden, not only the one of its shelf.
    func isInHiddenCategory(_ hidden: Set<String>) -> Bool {
        CatalogCategoryIds.isHidden(categoryId: categoryId, otherCategoryIds: otherCategoryIds, in: hidden)
    }
}
