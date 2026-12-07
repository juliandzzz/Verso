use std::collections::HashMap;
use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use flate2::read::GzDecoder;

#[derive(Debug, Clone)]
pub struct SyncRecord {
    pub tag: u32,
    pub line: u32,
    pub page: u32,
    pub x: f32, // In PDF points
    pub y: f32, // In PDF points (from top of page, TeX style, or flipped)
    pub width: f32,
    pub height: f32,
    pub depth: f32,
}

#[derive(Debug)]
pub struct SyncTeXData {
    pub sync_file_path: PathBuf,
    pub files: HashMap<u32, PathBuf>,
    pub file_to_tag: HashMap<PathBuf, u32>,
    pub records: Vec<SyncRecord>,
    pub records_by_page: HashMap<u32, Vec<usize>>,
    pub unit: f32,
    pub magnification: f32,
    pub x_offset: f32,
    pub y_offset: f32,
}

impl SyncTeXData {
    pub fn load_for_pdf(pdf_path: &Path) -> Option<Self> {
        let dir = pdf_path.parent()?;
        let stem = pdf_path.file_stem()?.to_str()?;

        let candidates = [
            dir.join(format!("{}.synctex.gz", stem)),
            dir.join(format!("{}.synctex", stem)),
        ];

        for path in &candidates {
            if path.exists() {
                if let Ok(data) = Self::parse_file(path) {
                    return Some(data);
                }
            }
        }
        None
    }

    pub fn parse_file(path: &Path) -> Result<Self, String> {
        let file = File::open(path).map_err(|e| e.to_string())?;
        let reader: Box<dyn BufRead> = if path.extension().and_then(|s| s.to_str()) == Some("gz") {
            Box::new(BufReader::new(GzDecoder::new(file)))
        } else {
            // Check magic bytes for gzip
            let mut buf_reader = BufReader::new(file);
            let mut magic = [0u8; 2];
            if let Ok(_) = buf_reader.read_exact(&mut magic) {
                let file = File::open(path).map_err(|e| e.to_string())?;
                if magic == [0x1f, 0x8b] {
                    Box::new(BufReader::new(GzDecoder::new(file)))
                } else {
                    Box::new(BufReader::new(file))
                }
            } else {
                Box::new(buf_reader)
            }
        };

        let mut files = HashMap::new();
        let mut file_to_tag = HashMap::new();
        let mut records = Vec::new();
        let mut records_by_page: HashMap<u32, Vec<usize>> = HashMap::new();

        let mut unit = 1.0f32;
        let mut magnification = 1000.0f32;
        let mut x_offset = 0.0f32;
        let mut y_offset = 0.0f32;

        let mut current_page = 0u32;
        let mut in_content = false;

        for line_res in reader.lines() {
            let line = match line_res {
                Ok(l) => l,
                Err(_) => continue,
            };

            let line = line.trim();
            if line.is_empty() {
                continue;
            }

            if !in_content {
                if line.starts_with("Input:") {
                    // Input:<tag>:<path>
                    let parts: Vec<&str> = line.splitn(3, ':').collect();
                    if parts.len() >= 3 {
                        if let Ok(tag) = parts[1].parse::<u32>() {
                            let fpath = PathBuf::from(parts[2]);
                            files.insert(tag, fpath.clone());
                            file_to_tag.insert(fpath, tag);
                        }
                    }
                } else if line.starts_with("Magnification:") {
                    if let Some(val) = line.strip_prefix("Magnification:") {
                        if let Ok(m) = val.trim().parse::<f32>() {
                            magnification = m;
                        }
                    }
                } else if line.starts_with("Unit:") {
                    if let Some(val) = line.strip_prefix("Unit:") {
                        if let Ok(u) = val.trim().parse::<f32>() {
                            unit = u;
                        }
                    }
                } else if line.starts_with("X Offset:") {
                    if let Some(val) = line.strip_prefix("X Offset:") {
                        if let Ok(x) = val.trim().parse::<f32>() {
                            x_offset = x;
                        }
                    }
                } else if line.starts_with("Y Offset:") {
                    if let Some(val) = line.strip_prefix("Y Offset:") {
                        if let Ok(y) = val.trim().parse::<f32>() {
                            y_offset = y;
                        }
                    }
                } else if line == "Content:" {
                    in_content = true;
                }
            } else {
                // Inside content
                let ch = line.chars().next().unwrap_or(' ');
                match ch {
                    '{' => {
                        // Start of page: {<page_num>
                        if let Ok(p) = line[1..].trim().parse::<u32>() {
                            current_page = p;
                        }
                    }
                    '}' => {
                        // End of page
                    }
                    '!' => {
                        // Alternate unit factor
                        if let Ok(u) = line[1..].trim().parse::<f32>() {
                            unit = u;
                        }
                    }
                    '[' | '(' | 'v' | 'x' | 'k' | 'g' | '$' => {
                        // Box/record
                        if current_page > 0 {
                            if let Some(rec) = Self::parse_record(&line[1..], current_page, unit, magnification, x_offset, y_offset) {
                                let idx = records.len();
                                records.push(rec);
                                records_by_page.entry(current_page).or_default().push(idx);
                            }
                        }
                    }
                    _ => {}
                }
            }
        }

        Ok(SyncTeXData {
            sync_file_path: path.to_path_buf(),
            files,
            file_to_tag,
            records,
            records_by_page,
            unit,
            magnification,
            x_offset,
            y_offset,
        })
    }

    // Parses a line like "<tag>,<line>:<x>,<y>:<w>,<h>,<d>" or "<tag>,<line>:<x>,<y>"
    fn parse_record(rest: &str, page: u32, unit: f32, mag: f32, x_off: f32, y_off: f32) -> Option<SyncRecord> {
        // Factor to convert scaled points (sp) to big points (bp = pt in PDF):
        // 1 pt = 65536 sp.
        // scale = unit / (mag * 65536.0)
        let scale = if mag > 0.0 {
            unit / (mag * 65536.0)
        } else {
            1.0 / 65536.0
        };

        let mut colon_split = rest.split(':');
        let tag_line_part = colon_split.next()?;
        let xy_part = colon_split.next()?;
        let whd_part = colon_split.next();

        let mut tl = tag_line_part.split(',');
        let tag = tl.next()?.trim().parse::<u32>().ok()?;
        let line = tl.next()?.trim().parse::<u32>().ok()?;

        let mut xy = xy_part.split(',');
        let x_raw = xy.next()?.trim().parse::<f32>().ok()?;
        let y_raw = xy.next()?.trim().parse::<f32>().ok()?;

        let (w_raw, h_raw, d_raw) = if let Some(whd) = whd_part {
            let mut parts = whd.split(',');
            let w = parts.next().and_then(|s| s.trim().parse::<f32>().ok()).unwrap_or(0.0);
            let h = parts.next().and_then(|s| s.trim().parse::<f32>().ok()).unwrap_or(0.0);
            let d = parts.next().and_then(|s| s.trim().parse::<f32>().ok()).unwrap_or(0.0);
            (w, h, d)
        } else {
            (0.0, 0.0, 0.0)
        };

        Some(SyncRecord {
            tag,
            line,
            page,
            x: x_raw * scale + x_off,
            y: y_raw * scale + y_off,
            width: w_raw * scale,
            height: h_raw * scale,
            depth: d_raw * scale,
        })
    }

    // Inverse search: given (page, x, y), find matching source file and line.
    pub fn find_file_and_line(&self, page: u32, x: f32, y: f32) -> Option<(&Path, u32)> {
        let indices = self.records_by_page.get(&page)?;
        if indices.is_empty() {
            return None;
        }

        let mut best_record: Option<&SyncRecord> = None;
        let mut best_distance = f32::MAX;

        for &idx in indices {
            let rec = &self.records[idx];
            // Check if (x, y) is inside bounding box [x, y - height, width, height + depth]
            let in_x = x >= rec.x - 2.0 && x <= rec.x + rec.width + 2.0;
            let in_y = y >= (rec.y - rec.height - 2.0) && y <= (rec.y + rec.depth + 2.0);

            if in_x && in_y {
                // Exact hit within box!
                let dist = (x - (rec.x + rec.width * 0.5)).powi(2) + (y - rec.y).powi(2);
                if dist < best_distance {
                    best_distance = dist;
                    best_record = Some(rec);
                }
            } else if best_record.is_none() || best_distance > 1000.0 {
                // Fallback Euclidean distance
                let dist = (x - rec.x).powi(2) + (y - rec.y).powi(2);
                if dist < best_distance {
                    best_distance = dist;
                    best_record = Some(rec);
                }
            }
        }

        let rec = best_record?;
        let path = self.files.get(&rec.tag)?;
        Some((path.as_path(), rec.line))
    }

    // Forward search: given source file and line, find (page, x, y)
    pub fn find_page_and_location(&self, file_path: &Path, line: u32) -> Option<(u32, f32, f32)> {
        // Find matching tag
        let mut target_tag = None;
        let file_stem_name = file_path.file_name();

        for (&tag, path) in &self.files {
            if path == file_path || (file_stem_name.is_some() && path.file_name() == file_stem_name) {
                target_tag = Some(tag);
                break;
            }
        }

        let tag = target_tag?;

        let mut best_record: Option<&SyncRecord> = None;
        let mut min_line_diff = u32::MAX;

        for rec in &self.records {
            if rec.tag == tag {
                let diff = (rec.line as i64 - line as i64).abs() as u32;
                if diff < min_line_diff {
                    min_line_diff = diff;
                    best_record = Some(rec);
                    if diff == 0 {
                        break;
                    }
                }
            }
        }

        let rec = best_record?;
        Some((rec.page, rec.x, rec.y))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_skim_intro() {
        let path = Path::new("../../SkimIntroPDF/SkimIntro.synctex.gz");
        if !path.exists() {
            eprintln!("Test file does not exist, skipping");
            return;
        }
        let data = SyncTeXData::parse_file(path).expect("Failed to parse SkimIntro.synctex.gz");
        assert!(!data.files.is_empty(), "Expected input files");
        assert!(!data.records.is_empty(), "Expected sync records");
        println!("Parsed {} files, {} records across {} pages", 
            data.files.len(), data.records.len(), data.records_by_page.len());
        
        // Forward search for SkimIntro.tex line 40
        let manifest_dir = Path::new(env!("CARGO_MANIFEST_DIR"));
        let main_file = manifest_dir.join("../../SkimIntroPDF/SkimIntro.tex");
        let fwd = data.find_page_and_location(&main_file, 40);
        assert!(fwd.is_some(), "Expected forward search result");
        let (page, x, y) = fwd.unwrap();
        println!("Forward search line 40 -> page {}, x {}, y {}", page, x, y);
        assert_eq!(page, 1);

        // Inverse search on page 1 near (x, y)
        let inv = data.find_file_and_line(page, x, y);
        assert!(inv.is_some(), "Expected inverse search result");
        let (inv_file, inv_line) = inv.unwrap();
        println!("Inverse search near ({}, {}) -> {:?}, line {}", x, y, inv_file, inv_line);
        assert_eq!(inv_line, 40);
    }
}
