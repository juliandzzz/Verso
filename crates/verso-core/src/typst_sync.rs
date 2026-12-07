use std::fs;
use std::path::{Path, PathBuf};
use typst_syntax::{LinkedNode, Source, SyntaxKind};

#[derive(Debug, Clone)]
pub struct TypstSection {
    pub line: u32,
    pub title: String,
    pub level: usize,
}

#[derive(Debug)]
pub struct TypstSyncData {
    pub typ_path: PathBuf,
    pub pdf_pages: u32,
    pub source: Source,
    pub sections: Vec<TypstSection>,
    pub line_texts: Vec<String>,
    pub total_lines: usize,
}

impl TypstSyncData {
    pub fn load_for_pdf(pdf_path: &Path) -> Option<Self> {
        let dir = pdf_path.parent()?;
        let stem = pdf_path.file_stem()?.to_str()?;

        let candidates = [dir.join(format!("{}.typ", stem)), dir.join("main.typ")];
        let pdf_pages = Self::count_pdf_pages(pdf_path).max(1);

        for path in &candidates {
            if path.exists() {
                if let Ok(mut data) = Self::parse_file(path) {
                    data.pdf_pages = pdf_pages;
                    return Some(data);
                }
            }
        }
        None
    }

    fn count_pdf_pages(pdf_path: &Path) -> u32 {
        if let Ok(bytes) = fs::read(pdf_path) {
            let pattern = b"/Type /Page";
            let mut count = 0u32;
            let mut i = 0;
            while i + pattern.len() <= bytes.len() {
                if &bytes[i..i + pattern.len()] == pattern {
                    let next_byte = bytes.get(i + pattern.len()).copied();
                    if next_byte != Some(b's') && next_byte != Some(b'S') {
                        count += 1;
                    }
                }
                i += 1;
            }
            if count > 0 {
                return count;
            }
        }
        1
    }

    pub fn parse_file(path: &Path) -> Result<Self, String> {
        let text = fs::read_to_string(path).map_err(|e| e.to_string())?;
        let line_texts: Vec<String> = text.lines().map(normalize_anchor_text).collect();
        let source = Source::detached(text);

        let mut sections = Vec::new();
        let root = LinkedNode::new(source.root());

        let mut stack = vec![root];
        while let Some(node) = stack.pop() {
            if node.kind() == SyntaxKind::Heading {
                let range = node.range();
                if let Some(line) = source.lines().byte_to_line(range.start) {
                    let raw_title = &source.text()[range];
                    let level = raw_title.chars().take_while(|&c| c == '=').count();
                    let title = raw_title.trim_start_matches('=').trim().to_string();
                    sections.push(TypstSection {
                        line: line as u32 + 1,
                        title,
                        level: if level > 0 { level } else { 1 },
                    });
                }
            }
            for child in node.children() {
                stack.push(child);
            }
        }

        sections.sort_by_key(|s| s.line);
        let total_lines = source.lines().len_lines();

        Ok(TypstSyncData {
            typ_path: path.to_path_buf(),
            pdf_pages: 1,
            source,
            sections,
            line_texts,
            total_lines,
        })
    }

    /// Forward search with optional PDF page texts for exact anchor matching.
    pub fn find_page_and_location(
        &self,
        _file_path: &Path,
        line: u32,
        total_pages: u32,
        page_texts: Option<&[String]>,
    ) -> (u32, f32, f32) {
        let pages = if total_pages > 0 { total_pages } else { self.pdf_pages };
        if pages == 0 || self.total_lines == 0 {
            return (1, 72.0, 72.0);
        }

        let line_idx = (line.saturating_sub(1) as usize).min(self.line_texts.len().saturating_sub(1));
        if let Some(texts) = page_texts {
            let anchor = &self.line_texts[line_idx];
            if anchor.len() >= 8 {
                if let Some(matched_page) = texts
                    .iter()
                    .position(|p| normalize_anchor_text(p).contains(anchor))
                {
                    return ((matched_page as u32 + 1).clamp(1, pages), 72.0, 400.0);
                }
            }
            // Fall back to nearest enclosing heading title match in PDF pages.
            if let Some(sec) = self.sections.iter().rev().find(|s| s.line <= line) {
                let heading_norm = normalize_anchor_text(&sec.title);
                if heading_norm.len() >= 4 {
                    if let Some(matched_page) = texts
                        .iter()
                        .position(|p| normalize_anchor_text(p).contains(&heading_norm))
                    {
                        return ((matched_page as u32 + 1).clamp(1, pages), 72.0, 620.0);
                    }
                }
            }
        }

        let clamped_line = line.clamp(1, self.total_lines as u32);
        let ratio = (clamped_line - 1) as f32 / (self.total_lines as f32).max(1.0);
        let estimated_page = ((ratio * pages as f32).floor() as u32 + 1).clamp(1, pages);
        let x = 72.0f32;
        let y = 100.0f32 + (ratio * pages as f32).fract() * 600.0f32;
        (estimated_page, x, y)
    }

    /// Inverse search: map PDF page and optional clicked text excerpt back to source line.
    pub fn find_file_and_line(
        &self,
        page: u32,
        _x: f32,
        y: f32,
        total_pages: u32,
        clicked_text: Option<&str>,
    ) -> (&Path, u32) {
        if let Some(snippet) = clicked_text {
            let norm = normalize_anchor_text(snippet);
            if norm.len() >= 6 {
                if let Some(idx) = self.line_texts.iter().position(|l| l.contains(&norm)) {
                    return (self.typ_path.as_path(), idx as u32 + 1);
                }
                // Try longest meaningful token window
                let tokens: Vec<&str> = norm.split_whitespace().collect();
                if tokens.len() >= 3 {
                    let key = tokens[..3].join(" ");
                    if let Some(idx) = self.line_texts.iter().position(|l| l.contains(&key)) {
                        return (self.typ_path.as_path(), idx as u32 + 1);
                    }
                }
            }
        }

        let pages = if total_pages > 0 { total_pages } else { self.pdf_pages };
        if pages == 0 || self.total_lines == 0 {
            return (self.typ_path.as_path(), 1);
        }
        let p = page.saturating_sub(1).min(pages.saturating_sub(1)) as f32;
        let y_ratio = (1.0 - (y / 800.0f32)).clamp(0.0, 1.0);
        let total_ratio = (p + y_ratio) / pages as f32;
        let estimated_line = ((total_ratio * self.total_lines as f32).round() as u32)
            .clamp(1, self.total_lines as u32);
        (self.typ_path.as_path(), estimated_line)
    }
}

fn normalize_anchor_text(s: &str) -> String {
    let cleaned: String = s
        .chars()
        .map(|c| {
            if c.is_alphanumeric() || c.is_whitespace() {
                c.to_ascii_lowercase()
            } else {
                ' '
            }
        })
        .collect();
    cleaned.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::TypstSyncData;

    #[test]
    fn test_typst_sync_anchor_matching() {
        let dir = tempfile::tempdir().unwrap();
        let typ_path = dir.path().join("paper.typ");
        let pdf_path = dir.path().join("paper.pdf");

        let content = "= Introduction\n\nWe prove a fast convergence theorem here.\n\n= Evaluation\nBenchmark latency is under one millisecond.\n";
        std::fs::write(&typ_path, content).unwrap();
        std::fs::write(&pdf_path, b"%PDF-1.4\n/Type /Page\n/Type /Page\n%%EOF").unwrap();

        let sync = TypstSyncData::load_for_pdf(&pdf_path).unwrap();
        let pages = vec![
            "Introduction We prove a fast convergence theorem here.".to_string(),
            "Evaluation Benchmark latency is under one millisecond.".to_string(),
        ];

        let (page, _, _) = sync.find_page_and_location(&typ_path, 6, 2, Some(&pages));
        assert_eq!(page, 2);

        let (path, line) = sync.find_file_and_line(2, 72.0, 200.0, 2, Some("Benchmark latency is under"));
        assert_eq!(path, typ_path.as_path());
        assert_eq!(line, 6);
    }
}
