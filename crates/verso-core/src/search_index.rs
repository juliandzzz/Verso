use std::collections::HashMap;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SearchHit {
    pub page_index: u32,
    pub utf16_offset: u32,
    pub utf16_length: u32,
    pub snippet: String,
}

#[derive(Debug, Clone)]
struct PageEntry {
    original: String,
    folded: String,
    /// Maps each byte boundary in `folded` that starts a char to its UTF-16 offset in `original`.
    folded_byte_to_orig_utf16: Vec<(usize, u32)>,
    total_orig_utf16: u32,
}

impl PageEntry {
    fn new(text: String) -> Self {
        let mut folded = String::with_capacity(text.len());
        let mut map = Vec::with_capacity(text.len() / 2 + 1);
        let mut orig_utf16: u32 = 0;
        for ch in text.chars() {
            let folded_start = folded.len();
            map.push((folded_start, orig_utf16));
            for lower in ch.to_lowercase() {
                folded.push(lower);
            }
            orig_utf16 += ch.len_utf16() as u32;
        }
        map.push((folded.len(), orig_utf16));
        Self {
            original: text,
            folded,
            folded_byte_to_orig_utf16: map,
            total_orig_utf16: orig_utf16,
        }
    }

    fn utf16_offset_for_folded_byte(&self, byte_idx: usize) -> u32 {
        match self
            .folded_byte_to_orig_utf16
            .binary_search_by_key(&byte_idx, |&(b, _)| b)
        {
            Ok(i) => self.folded_byte_to_orig_utf16[i].1,
            Err(0) => 0,
            Err(i) => self.folded_byte_to_orig_utf16[i - 1].1,
        }
    }

    fn snippet_around_utf16(&self, start_u16: u32, len_u16: u32) -> String {
        let context_chars = 36usize;
        let mut byte_start = 0usize;
        let mut byte_end = self.original.len();
        let mut u16_pos = 0u32;
        let mut char_positions: Vec<(usize, u32)> = Vec::new();
        for (b_idx, ch) in self.original.char_indices() {
            char_positions.push((b_idx, u16_pos));
            u16_pos += ch.len_utf16() as u32;
        }
        let target_end = start_u16.saturating_add(len_u16);
        if let Some(hit_char_idx) = char_positions
            .iter()
            .position(|&(_, u)| u >= start_u16)
        {
            let lo = hit_char_idx.saturating_sub(context_chars);
            byte_start = char_positions[lo].0;
        }
        if let Some(end_char_idx) = char_positions
            .iter()
            .position(|&(_, u)| u >= target_end)
        {
            let hi = (end_char_idx + context_chars).min(char_positions.len());
            byte_end = if hi < char_positions.len() {
                char_positions[hi].0
            } else {
                self.original.len()
            };
        }
        let raw = &self.original[byte_start..byte_end];
        raw.split_whitespace().collect::<Vec<_>>().join(" ")
    }
}

#[derive(Debug, Default)]
pub struct SearchIndex {
    pages: Vec<Option<PageEntry>>,
    /// 2-char ASCII/Unicode trigram-lite prefix bucket for fast candidate page pruning
    bigrams: HashMap<(char, char), Vec<u32>>,
}

impl SearchIndex {
    pub fn new(page_count: usize) -> Self {
        Self {
            pages: vec![None; page_count],
            bigrams: HashMap::new(),
        }
    }

    pub fn set_page(&mut self, page_index: u32, text: String) {
        let idx = page_index as usize;
        if idx >= self.pages.len() {
            self.pages.resize(idx + 1, None);
        }
        let entry = PageEntry::new(text);
        let mut chars = entry.folded.chars();
        if let Some(mut prev) = chars.next() {
            let mut seen = std::collections::HashSet::new();
            for cur in chars {
                if seen.insert((prev, cur)) {
                    self.bigrams.entry((prev, cur)).or_default().push(page_index);
                }
                prev = cur;
            }
        }
        self.pages[idx] = Some(entry);
    }

    pub fn page_count(&self) -> usize {
        self.pages.len()
    }

    pub fn page_text(&self, page_index: u32) -> Option<&str> {
        self.pages
            .get(page_index as usize)
            .and_then(|e| e.as_ref())
            .map(|e| e.original.as_str())
    }

    pub fn search(&self, query: &str, case_sensitive: bool, max_results: usize) -> Vec<SearchHit> {
        let trimmed = query.trim();
        if trimmed.is_empty() || max_results == 0 {
            return Vec::new();
        }

        let folded_query: String = trimmed.chars().flat_map(|c| c.to_lowercase()).collect();
        let needle = if case_sensitive { trimmed } else { folded_query.as_str() };
        if needle.is_empty() {
            return Vec::new();
        }

        // Narrow candidate pages using bigram index when query has >= 2 chars.
        let candidate_pages: Vec<u32> = {
            let mut qchars = folded_query.chars();
            match (qchars.next(), qchars.next()) {
                (Some(c0), Some(c1)) => {
                    let Some(mut pages) = self.bigrams.get(&(c0, c1)).cloned() else {
                        return Vec::new();
                    };
                    let mut prev = c1;
                    for c in qchars {
                        let Some(next_pages) = self.bigrams.get(&(prev, c)) else {
                            return Vec::new();
                        };
                        pages = intersect_sorted(&pages, next_pages);
                        if pages.is_empty() {
                            return Vec::new();
                        }
                        prev = c;
                    }
                    pages
                }
                _ => (0..self.pages.len() as u32).collect(),
            }
        };

        let mut hits = Vec::new();
        for page_index in candidate_pages {
            let Some(entry) = self.pages.get(page_index as usize).and_then(|p| p.as_ref()) else {
                continue;
            };
            let haystack = if case_sensitive {
                entry.original.as_str()
            } else {
                entry.folded.as_str()
            };

            let mut search_from = 0usize;
            while let Some(rel) = haystack[search_from..].find(needle) {
                let start_byte = search_from + rel;
                let end_byte = start_byte + needle.len();
                let (utf16_offset, utf16_length) = if case_sensitive {
                    let off = entry.original[..start_byte].encode_utf16().count() as u32;
                    let len = entry.original[start_byte..end_byte].encode_utf16().count() as u32;
                    (off, len)
                } else {
                    let off = entry.utf16_offset_for_folded_byte(start_byte);
                    let end_u16 = entry.utf16_offset_for_folded_byte(end_byte);
                    (off, end_u16.saturating_sub(off).max(1).min(entry.total_orig_utf16.saturating_sub(off)))
                };
                let snippet = entry.snippet_around_utf16(utf16_offset, utf16_length);
                hits.push(SearchHit {
                    page_index,
                    utf16_offset,
                    utf16_length,
                    snippet,
                });
                if hits.len() >= max_results {
                    return hits;
                }
                search_from = end_byte;
            }
        }

        hits
    }
}

fn intersect_sorted(a: &[u32], b: &[u32]) -> Vec<u32> {
    let mut out = Vec::with_capacity(a.len().min(b.len()));
    let (mut i, mut j) = (0, 0);
    while i < a.len() && j < b.len() {
        if a[i] == b[j] {
            out.push(a[i]);
            i += 1;
            j += 1;
        } else if a[i] < b[j] {
            i += 1;
        } else {
            j += 1;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::SearchIndex;

    #[test]
    fn test_utf16_offsets_and_unicode_search() {
        let mut index = SearchIndex::new(2);
        index.set_page(0, "Hello 数学 Theorem 1.2 is proven.".to_string());
        index.set_page(1, "See Theorem 1.2 and Lemma 3.".to_string());

        let hits = index.search("theorem 1.2", false, 10);
        assert_eq!(hits.len(), 2);
        assert_eq!(hits[0].page_index, 0);
        // "Hello 数学 " = 6 + 2 + 1 = 9 UTF-16 code units
        assert_eq!(hits[0].utf16_offset, 9);
        assert_eq!(hits[0].utf16_length, 11);
        assert!(hits[0].snippet.contains("Theorem 1.2"));
        assert_eq!(hits[1].page_index, 1);
        assert_eq!(hits[1].utf16_offset, 4);
    }

    #[test]
    fn test_case_sensitive_search() {
        let mut index = SearchIndex::new(1);
        index.set_page(0, "Alpha alpha ALPHA".to_string());
        let hits = index.search("Alpha", true, 10);
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].utf16_offset, 0);
    }
}
