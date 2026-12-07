use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::path::{Path, PathBuf};

use crate::search_index::SearchIndex;
use crate::synctex::SyncTeXData;
use crate::typst_sync::TypstSyncData;

pub enum EngineBackend {
    SyncTeX(SyncTeXData),
    Typst(TypstSyncData),
}

pub struct VersoSyncEngine {
    pub backend: EngineBackend,
    page_texts: Vec<String>,
    last_file_string: Option<CString>,
    last_sync_path: Option<CString>,
}

impl VersoSyncEngine {
    pub fn new(pdf_path: &Path) -> Option<Self> {
        if let Some(data) = SyncTeXData::load_for_pdf(pdf_path) {
            let sync_path = CString::new(data.sync_file_path.to_string_lossy().as_bytes()).ok();
            return Some(Self {
                backend: EngineBackend::SyncTeX(data),
                page_texts: Vec::new(),
                last_file_string: None,
                last_sync_path: sync_path,
            });
        }
        if let Some(typ_data) = TypstSyncData::load_for_pdf(pdf_path) {
            let sync_path = CString::new(typ_data.typ_path.to_string_lossy().as_bytes()).ok();
            return Some(Self {
                backend: EngineBackend::Typst(typ_data),
                page_texts: Vec::new(),
                last_file_string: None,
                last_sync_path: sync_path,
            });
        }
        None
    }
}

#[repr(C)]
pub struct VersoSearchHit {
    pub page_index: u32,
    pub utf16_offset: u32,
    pub utf16_length: u32,
    pub snippet: *const c_char,
}

#[repr(C)]
pub struct VersoSearchResultList {
    pub hits: *const VersoSearchHit,
    pub count: usize,
}

#[repr(C)]
struct OwnedSearchResults {
    list: VersoSearchResultList,
    _hits: Vec<VersoSearchHit>,
    _snippets: Vec<CString>,
}

pub struct VersoSearchIndex {
    inner: SearchIndex,
}

#[no_mangle]
pub unsafe extern "C" fn verso_sync_engine_new(c_pdf_path: *const c_char) -> *mut VersoSyncEngine {
    if c_pdf_path.is_null() {
        return std::ptr::null_mut();
    }
    let Ok(str_slice) = CStr::from_ptr(c_pdf_path).to_str() else {
        return std::ptr::null_mut();
    };
    match VersoSyncEngine::new(Path::new(str_slice)) {
        Some(engine) => Box::into_raw(Box::new(engine)),
        None => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn verso_sync_engine_free(engine: *mut VersoSyncEngine) {
    if !engine.is_null() {
        drop(Box::from_raw(engine));
    }
}

#[no_mangle]
pub unsafe extern "C" fn verso_sync_engine_is_typst(engine: *mut VersoSyncEngine) -> bool {
    if engine.is_null() {
        return false;
    }
    matches!((*engine).backend, EngineBackend::Typst(_))
}

#[no_mangle]
pub unsafe extern "C" fn verso_sync_engine_get_sync_file(engine: *mut VersoSyncEngine) -> *const c_char {
    if engine.is_null() {
        return std::ptr::null();
    }
    match &(*engine).last_sync_path {
        Some(cs) => cs.as_ptr(),
        None => std::ptr::null(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn verso_sync_engine_set_page_text(
    engine: *mut VersoSyncEngine,
    page_index: u32,
    text: *const c_char,
) {
    if engine.is_null() || text.is_null() {
        return;
    }
    let Ok(s) = CStr::from_ptr(text).to_str() else {
        return;
    };
    let eng = &mut *engine;
    let idx = page_index as usize;
    if idx >= eng.page_texts.len() {
        eng.page_texts.resize(idx + 1, String::new());
    }
    eng.page_texts[idx] = s.to_string();
}

#[no_mangle]
pub unsafe extern "C" fn verso_sync_engine_find_file(
    engine: *mut VersoSyncEngine,
    page: u32,
    x: f32,
    y: f32,
    total_pages: u32,
    clicked_text: *const c_char,
    out_file: *mut *const c_char,
    out_line: *mut i32,
) -> bool {
    if engine.is_null() || out_file.is_null() || out_line.is_null() {
        return false;
    }
    let snippet = if clicked_text.is_null() {
        None
    } else {
        CStr::from_ptr(clicked_text).to_str().ok()
    };
    let eng = &mut *engine;
    match &eng.backend {
        EngineBackend::SyncTeX(data) => {
            let Some((path, line)) = data.find_file_and_line(page, x, y) else {
                return false;
            };
            let Ok(cs) = CString::new(path.to_string_lossy().as_bytes()) else {
                return false;
            };
            *out_file = cs.as_ptr();
            *out_line = line as i32;
            eng.last_file_string = Some(cs);
            true
        }
        EngineBackend::Typst(data) => {
            let (path, line) = data.find_file_and_line(page, x, y, total_pages, snippet);
            let Ok(cs) = CString::new(path.to_string_lossy().as_bytes()) else {
                return false;
            };
            *out_file = cs.as_ptr();
            *out_line = line as i32;
            eng.last_file_string = Some(cs);
            true
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn verso_sync_engine_find_page(
    engine: *mut VersoSyncEngine,
    c_file: *const c_char,
    line: i32,
    total_pages: u32,
    out_page: *mut u32,
    out_x: *mut f32,
    out_y: *mut f32,
) -> bool {
    if engine.is_null() || out_page.is_null() || out_x.is_null() || out_y.is_null() {
        return false;
    }
    let file_path = if !c_file.is_null() {
        CStr::from_ptr(c_file)
            .to_str()
            .map(PathBuf::from)
            .unwrap_or_default()
    } else {
        PathBuf::new()
    };
    let eng = &*engine;
    match &eng.backend {
        EngineBackend::SyncTeX(data) => {
            let Some((page, x, y)) = data.find_page_and_location(&file_path, line.max(1) as u32) else {
                return false;
            };
            *out_page = page;
            *out_x = x;
            *out_y = y;
            true
        }
        EngineBackend::Typst(data) => {
            let texts = if eng.page_texts.is_empty() {
                None
            } else {
                Some(eng.page_texts.as_slice())
            };
            let (page, x, y) = data.find_page_and_location(&file_path, line.max(1) as u32, total_pages, texts);
            *out_page = page;
            *out_x = x;
            *out_y = y;
            true
        }
    }
}

#[no_mangle]
pub extern "C" fn verso_search_index_new(page_count: usize) -> *mut VersoSearchIndex {
    Box::into_raw(Box::new(VersoSearchIndex {
        inner: SearchIndex::new(page_count),
    }))
}

#[no_mangle]
pub unsafe extern "C" fn verso_search_index_free(index: *mut VersoSearchIndex) {
    if !index.is_null() {
        drop(Box::from_raw(index));
    }
}

#[no_mangle]
pub unsafe extern "C" fn verso_search_index_set_page(
    index: *mut VersoSearchIndex,
    page_index: u32,
    text: *const c_char,
) {
    if index.is_null() || text.is_null() {
        return;
    }
    if let Ok(s) = CStr::from_ptr(text).to_str() {
        (*index).inner.set_page(page_index, s.to_string());
    }
}

#[no_mangle]
pub unsafe extern "C" fn verso_search_index_query(
    index: *const VersoSearchIndex,
    query: *const c_char,
    case_sensitive: bool,
    max_results: usize,
) -> *mut VersoSearchResultList {
    if index.is_null() || query.is_null() {
        return std::ptr::null_mut();
    }
    let Ok(q) = CStr::from_ptr(query).to_str() else {
        return std::ptr::null_mut();
    };
    let raw_hits = (*index).inner.search(q, case_sensitive, max_results);
    let mut snippets = Vec::with_capacity(raw_hits.len());
    let mut c_hits = Vec::with_capacity(raw_hits.len());
    for h in raw_hits {
        let sanitized = h.snippet.replace('\0', " ");
        let c_snip = CString::new(sanitized).unwrap_or_else(|_| CString::new("").unwrap());
        let ptr = c_snip.as_ptr();
        snippets.push(c_snip);
        c_hits.push(VersoSearchHit {
            page_index: h.page_index,
            utf16_offset: h.utf16_offset,
            utf16_length: h.utf16_length,
            snippet: ptr,
        });
    }
    let owned = Box::new(OwnedSearchResults {
        list: VersoSearchResultList {
            hits: c_hits.as_ptr(),
            count: c_hits.len(),
        },
        _hits: c_hits,
        _snippets: snippets,
    });
    let ptr = Box::into_raw(owned);
    // OwnedSearchResults has VersoSearchResultList at offset 0 (repr(C)-compatible wrapper via pointer cast).
    // Use explicit repr(C) layout guarantee by returning pointer to OwnedSearchResults's first field.
    ptr as *mut VersoSearchResultList
}

#[no_mangle]
pub unsafe extern "C" fn verso_search_results_free(list: *mut VersoSearchResultList) {
    if !list.is_null() {
        drop(Box::from_raw(list as *mut OwnedSearchResults));
    }
}
