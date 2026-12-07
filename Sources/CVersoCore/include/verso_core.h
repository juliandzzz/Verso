//
//  verso_core.h
//  Verso
//
//  Unified Rust core C ABI: SyncTeX / Typst sync + fast full-text search index.
//

#ifndef VERSO_CORE_H
#define VERSO_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct VersoSyncEngine VersoSyncEngine;
typedef struct VersoSearchIndex VersoSearchIndex;

typedef struct VersoSearchHit {
    uint32_t page_index;
    uint32_t utf16_offset;
    uint32_t utf16_length;
    const char* _Nonnull snippet;
} VersoSearchHit;

typedef struct VersoSearchResultList {
    const VersoSearchHit* _Nullable hits;
    size_t count;
} VersoSearchResultList;

// MARK: - Sync Engine (LaTeX SyncTeX + Typst)

VersoSyncEngine* _Nullable verso_sync_engine_new(const char* _Nonnull pdf_path);
void verso_sync_engine_free(VersoSyncEngine* _Nullable engine);
bool verso_sync_engine_is_typst(VersoSyncEngine* _Nullable engine);
const char* _Nullable verso_sync_engine_get_sync_file(VersoSyncEngine* _Nullable engine);

/// Attach extracted page texts to improve Typst anchor-based forward sync.
void verso_sync_engine_set_page_text(
    VersoSyncEngine* _Nullable engine,
    uint32_t page_index,
    const char* _Nonnull text
);

bool verso_sync_engine_find_file(
    VersoSyncEngine* _Nullable engine,
    uint32_t page,
    float x,
    float y,
    uint32_t total_pages,
    const char* _Nullable clicked_text,
    const char* _Nullable * _Nonnull out_file,
    int32_t* _Nonnull out_line
);

bool verso_sync_engine_find_page(
    VersoSyncEngine* _Nullable engine,
    const char* _Nullable file,
    int32_t line,
    uint32_t total_pages,
    uint32_t* _Nonnull out_page,
    float* _Nonnull out_x,
    float* _Nonnull out_y
);

// MARK: - Fast Full-Text Search Index

VersoSearchIndex* _Nonnull verso_search_index_new(size_t page_count);
void verso_search_index_free(VersoSearchIndex* _Nullable index);
void verso_search_index_set_page(
    VersoSearchIndex* _Nullable index,
    uint32_t page_index,
    const char* _Nonnull text
);
VersoSearchResultList* _Nullable verso_search_index_query(
    const VersoSearchIndex* _Nullable index,
    const char* _Nonnull query,
    bool case_sensitive,
    size_t max_results
);
void verso_search_results_free(VersoSearchResultList* _Nullable list);

#ifdef __cplusplus
}
#endif

#endif /* VERSO_CORE_H */
