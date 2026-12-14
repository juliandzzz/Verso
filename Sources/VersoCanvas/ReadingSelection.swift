import AppKit
import PDFKit

@MainActor
enum ReadingSelection {
    // PDFKit sometimes interleaves a caption with prose at the same height.
    // Keep native endpoints, including partially selected words, and only exclude
    // disjoint runs when both ends unambiguously belong to the same column.
    static func sameColumn(_ selection: PDFSelection) -> PDFSelection? {
        guard selection.pages.count == 1, let page = selection.pages.first,
              page.rotation == 0, let document = page.document else { return nil }
        let lines = selection.selectionsByLine()
        guard lines.count >= 3, let first = lines.first, let last = lines.last else { return nil }
        func fullLine(_ line: PDFSelection) -> CGRect? {
            let rect = line.bounds(for: page)
            return page.selectionForLine(at: CGPoint(x: rect.midX, y: rect.midY))?.bounds(for: page)
        }
        guard let start = fullLine(first), let end = fullLine(last),
              start.minY > end.midY, abs(start.minX - end.minX) < max(start.height, end.height),
              min(start.width, end.width) > 2 * max(start.height, end.height) else { return nil }
        let column = start.union(end)
        var left = -CGFloat.infinity, right = CGFloat.infinity
        for line in lines.dropFirst().dropLast() {
            let rect = line.bounds(for: page)
            guard rect.midY <= start.midY, rect.midY >= end.midY else { return nil }
            if rect.minX > column.maxX { right = min(right, rect.minX) }
            if rect.maxX < column.minX { left = max(left, rect.maxX) }
        }
        guard left.isFinite || right.isFinite else { return nil }
        let corrected = PDFSelection(document: document)
        for line in lines {
            let rect = line.bounds(for: page)
            if rect.maxX <= left || rect.minX >= right { continue }
            if rect.minX >= left && rect.maxX <= right {
                corrected.add(line)
                continue
            }
            // PDFKit can merge aligned runs into one line. Select its middle
            // band inside the gutter, without touching neighboring baselines.
            let minX = max(left, rect.minX), maxX = min(right, rect.maxX)
            let band = CGRect(x: minX, y: rect.minY + rect.height / 4,
                              width: maxX - minX, height: rect.height / 2)
            guard let part = page.selection(for: band) else { return nil }
            corrected.add(part)
        }
        return corrected
    }

    static func text(_ selection: PDFSelection) -> String? {
        guard let raw = selection.string, !raw.isEmpty else { return nil }
        let rows = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard rows.count > 1 else { return raw }
        let lines = selection.selectionsByLine()
        // Some PDFs expose several text runs per row. Never rebuild or reorder
        // the text from these runs when they do not match the extracted string.
        guard rows.count == lines.count else { return raw }
        var result = String(rows[0])
        for i in 1..<rows.count {
            let previous = lines[i - 1], current = lines[i]
            let row = String(rows[i]).trimmingCharacters(in: .whitespaces)
            guard let page = previous.pages.first, page === current.pages.first,
                  page.rotation == 0 else { result += "\n" + row; continue }
            let a = previous.bounds(for: page), b = current.bounds(for: page)
            let gap = a.midY - b.midY
            let height = max(a.height, b.height)
            if gap <= height * 0.5 || row.isEmpty || row.first == "•" {
                result += "\n" + row
            } else if gap > height * 1.65 {
                result += "\n\n" + row
            } else {
                join(&result, row)
            }
        }
        return result
    }

    static func join(_ text: inout String, _ next: String) {
        while text.last == " " { text.removeLast() }
        guard let last = text.last, let first = next.first else { text += next; return }
        if last == "\u{00AD}" {
            text.removeLast()
        } else if last == "-", first.isLetter, text.dropLast().last?.isLetter == true {
            // A printed hyphen can also be part of a compound such as high-level.
            let left = text.dropLast().reversed().prefix(while: \.isLetter).reversed()
            let right = next.prefix(while: \.isLetter)
            let word = String(left) + right
            if first.isLowercase, word.allSatisfy(\.isASCII),
               NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "en_US",
                                                   wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length == 0 {
                text.removeLast()
            }
        } else if !last.isWhitespace && !",.;:!?，。；：！？、）)]".contains(first)
                    && !"（([".contains(last) && !(last.isCJK && first.isCJK) {
            text += " "
        }
        text += next
    }
}

private extension Character {
    var isCJK: Bool {
        guard let value = unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(value) || (0x3400...0x9FFF).contains(value)
            || (0x20000...0x323AF).contains(value) || "，；：！？（）".contains(self)
    }
}
