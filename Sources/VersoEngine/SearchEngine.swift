import CVersoCore
import Foundation

public actor SearchEngine {
    private var index: OpaquePointer?

    public init() {}

    isolated deinit {
        verso_search_index_free(index)
    }

    public func index(pageTexts: [String]) {
        let replacement = verso_search_index_new(pageTexts.count)
        for (pageIndex, text) in pageTexts.enumerated() {
            // The C ABI is NUL-terminated; replacement preserves UTF-16 offsets after U+0000.
            text.replacingOccurrences(of: "\0", with: "\u{FFFD}").withCString {
                verso_search_index_set_page(replacement, UInt32(pageIndex), $0)
            }
        }
        verso_search_index_free(index)
        index = replacement
    }

    public func search(query: String, caseSensitive: Bool, maxResults: Int = 500) -> [SearchHitItem] {
        guard let index, maxResults > 0, !query.utf8.contains(0),
              let results = query.withCString({ verso_search_index_query(index, $0, caseSensitive, maxResults) })
        else { return [] }
        defer { verso_search_results_free(results) }

        let list = results.pointee
        return UnsafeBufferPointer(start: list.hits, count: list.count).map { hit in
            SearchHitItem(
                pageIndex: Int(hit.page_index),
                utf16Offset: Int(hit.utf16_offset),
                utf16Length: Int(hit.utf16_length),
                snippet: String(cString: hit.snippet)
            )
        }
    }

    public func clear() {
        verso_search_index_free(index)
        index = nil
    }
}
