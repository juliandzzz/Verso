//
//  PDFAnnotation+SkimNotes.swift
//  SkimNotes
//
//  Extensions on PDFAnnotation for converting between PDF annotations and Skim note dictionaries.
//

import AppKit
import PDFKit

private nonisolated(unsafe) var SKNIsSkimNoteKey: UInt8 = 0

extension PDFAnnotation {

    public var isSkimNote: Bool {
        get {
            (objc_getAssociatedObject(self, &SKNIsSkimNoteKey) as? NSNumber)?.boolValue ?? false
        }
        set {
            objc_setAssociatedObject(self, &SKNIsSkimNoteKey, newValue ? NSNumber(value: true) : nil, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    @objc public func setSkimNote(_ flag: Bool) {
        self.isSkimNote = flag
    }

    @objc open var string: String? {
        get { self.contents }
        set { self.contents = newValue }
    }

    public var genericSkimNoteProperties: [String: Any] {
        var dict = [String: Any]()
        let targetPage = self.page
        let pageIndex = targetPage != nil ? (targetPage?.document?.index(for: targetPage!) ?? NSNotFound) : NSNotFound

        var noteType = self.type ?? SKNNoteString
        if noteType.hasPrefix("/") {
            noteType = String(noteType.dropFirst())
        }
        dict[SKNPDFAnnotationTypeKey] = noteType

        if let str = self.contents {
            dict[SKNPDFAnnotationContentsKey] = str
        }
        dict[SKNPDFAnnotationColorKey] = self.color
        if let modDate = self.modificationDate {
            dict[SKNPDFAnnotationModificationDateKey] = modDate
        }
        if let user = self.userName {
            dict[SKNPDFAnnotationUserNameKey] = user
        }
        dict[SKNPDFAnnotationBoundsKey] = NSStringFromRect(self.bounds)
        dict[SKNPDFAnnotationPageIndexKey] = (pageIndex == NSNotFound ? 0 : pageIndex)

        if let border = self.border, border.lineWidth > 0.0 {
            dict[SKNPDFAnnotationLineWidthKey] = border.lineWidth
            dict[SKNPDFAnnotationBorderStyleKey] = border.style.rawValue
            if let dash = border.dashPattern {
                dict[SKNPDFAnnotationDashPatternKey] = dash
            }
        }
        return dict
    }

    public func setCommonSkimNoteProperties(from dict: [String: Any]) {
        if let contents = dict[SKNPDFAnnotationContentsKey] as? String {
            self.string = contents
        }
        if let color = dict[SKNPDFAnnotationColorKey] as? NSColor {
            self.color = color
        } else if let colorArray = dict[SKNPDFAnnotationColorKey] as? [Double], !colorArray.isEmpty {
            if colorArray.count < 3 {
                self.color = NSColor(deviceWhite: colorArray[0], alpha: 1.0)
            } else if colorArray.count < 4 {
                self.color = NSColor(deviceRed: colorArray[0], green: colorArray[1], blue: colorArray[2], alpha: 1.0)
            } else {
                self.color = NSColor(deviceCyan: colorArray[0], magenta: colorArray[1], yellow: colorArray[2], black: colorArray[3], alpha: 1.0)
            }
        }
        if let modDate = dict[SKNPDFAnnotationModificationDateKey] as? Date {
            self.modificationDate = modDate
        }
        if let user = dict[SKNPDFAnnotationUserNameKey] as? String {
            self.userName = user
        }
        let lineWidth = (dict[SKNPDFAnnotationLineWidthKey] as? NSNumber)?.doubleValue
        let borderStyleVal = (dict[SKNPDFAnnotationBorderStyleKey] as? NSNumber)?.intValue
        let dashPattern = dict[SKNPDFAnnotationDashPatternKey] as? [NSNumber]
        if lineWidth != nil || borderStyleVal != nil || dashPattern != nil {
            let border = PDFBorder()
            if let lw = lineWidth {
                border.lineWidth = lw
            }
            if let dash = dashPattern {
                border.dashPattern = dash
            } else if borderStyleVal == PDFBorderStyle.dashed.rawValue {
                border.dashPattern = []
            } else {
                border.dashPattern = nil
            }
            if let bs = borderStyleVal, let style = PDFBorderStyle(rawValue: bs) {
                border.style = style
            }
            self.border = border
        } else if self.border != nil {
            self.border = nil
        }
    }

    @objc public convenience init(skimNoteWithBounds bounds: NSRect, forType type: String = SKNNoteString) {
        let cleanType = type.hasPrefix("/") ? String(type.dropFirst()) : type
        let subtype = PDFAnnotationSubtype(rawValue: "/" + cleanType)
        self.init(bounds: bounds, forType: subtype, withProperties: nil)
        self.shouldPrint = true
        self.isSkimNote = true
    }

    @objc dynamic open var skimNoteProperties: [String: Any] {
        var dict = self.genericSkimNoteProperties
        let noteType = (dict[SKNPDFAnnotationTypeKey] as? String) ?? SKNNoteString

        switch noteType {
        case SKNTextString, SKNNoteString:
            dict[SKNPDFAnnotationIconTypeKey] = self.iconType.rawValue

        case SKNStampString:
            let stampName = (self.value(forAnnotationKey: .name) as? String) ?? (self.value(forAnnotationKey: .iconName) as? String)
            if let stampName {
                dict[SKNPDFAnnotationNameKey] = stampName
                if ["/Comment", "/Key", "/Note", "/Help", "/NewParagraph", "/Paragraph", "/Insert"].contains(stampName) {
                    dict[SKNPDFAnnotationIconTypeKey] = iconTypeFromAnnotationValue(stampName).rawValue
                }
            }

        case SKNCircleString, SKNSquareString:
            if let val = self.value(forAnnotationKey: .interiorColor) as? NSColor {
                dict[SKNPDFAnnotationInteriorColorKey] = val
            }

        case SKNLineString:
            dict[SKNPDFAnnotationStartLineStyleKey] = self.startLineStyle.rawValue
            dict[SKNPDFAnnotationEndLineStyleKey] = self.endLineStyle.rawValue
            dict[SKNPDFAnnotationStartPointKey] = NSStringFromPoint(self.startPoint)
            dict[SKNPDFAnnotationEndPointKey] = NSStringFromPoint(self.endPoint)
            if let val = self.value(forAnnotationKey: .interiorColor) as? NSColor {
                dict[SKNPDFAnnotationInteriorColorKey] = val
            }

        case SKNHighlightString, SKNMarkUpString, SKNUnderlineString, SKNStrikeOutString:
            if let quadPoints = self.quadrilateralPoints {
                dict[SKNPDFAnnotationQuadrilateralPointsKey] = quadPoints.map { NSStringFromPoint($0.pointValue) }
            }

        case SKNInkString:
            if let paths = self.paths {
                let pointLists = paths.compactMap { path -> [String]? in
                    let points = PDFAnnotation.points(fromSkimNotePath: path)
                    return points.isEmpty ? nil : points
                }
                dict[SKNPDFAnnotationPointListsKey] = pointLists
            }

        case SKNFreeTextString:
            if let font = self.font {
                dict[SKNPDFAnnotationFontKey] = font
            }
            if let fontColor = self.fontColor {
                dict[SKNPDFAnnotationFontColorKey] = fontColor
            }
            dict[SKNPDFAnnotationAlignmentKey] = self.alignment.rawValue

        case SKNWidgetString:
            if let fieldName = self.fieldName {
                dict[SKNPDFAnnotationFieldNameKey] = fieldName
            }
            if let stringValue = self.widgetStringValue {
                dict[SKNPDFAnnotationStringValueKey] = stringValue
            }

        default:
            break
        }

        return dict
    }

    @objc public convenience init(skimNoteWithProperties dict: [String: Any]) {
        let rawType = dict[SKNPDFAnnotationTypeKey] as? String ?? SKNNoteString
        let cleanType = rawType.hasPrefix("/") ? String(rawType.dropFirst()) : rawType
        var bounds = NSRect.zero
        if let bStr = dict[SKNPDFAnnotationBoundsKey] as? String {
            bounds = NSRectFromString(bStr)
        }

        let subtype: PDFAnnotationSubtype
        switch cleanType {
        case SKNFreeTextString:
            subtype = .freeText
        case SKNNoteString, SKNTextString:
            subtype = .text
        case SKNCircleString:
            subtype = .circle
        case SKNSquareString:
            subtype = .square
        case SKNHighlightString:
            subtype = .highlight
        case SKNUnderlineString:
            subtype = .underline
        case SKNStrikeOutString:
            subtype = .strikeOut
        case SKNLineString:
            subtype = .line
        case SKNInkString:
            subtype = .ink
        case SKNStampString:
            subtype = .stamp
        case SKNWidgetString:
            subtype = .widget
        default:
            subtype = PDFAnnotationSubtype(rawValue: "/" + cleanType)
        }

        self.init(bounds: bounds, forType: subtype, withProperties: nil)
        self.shouldPrint = true
        self.isSkimNote = true

        // Contents
        if cleanType == SKNNoteString || cleanType == SKNTextString {
            let title = dict[SKNPDFAnnotationContentsKey] as? String ?? ""
            if let textObj = dict[SKNPDFAnnotationTextKey] {
                let textStr: String
                if let attr = textObj as? NSAttributedString {
                    textStr = attr.string
                } else if let str = textObj as? String {
                    textStr = str
                } else {
                    textStr = ""
                }
                if !textStr.isEmpty {
                    self.contents = title.isEmpty ? textStr : "\(title)\n\n\(textStr)"
                } else {
                    self.contents = title
                }
            } else {
                self.contents = title
            }
        } else if let contents = dict[SKNPDFAnnotationContentsKey] as? String {
            self.contents = contents
        }

        self.setCommonSkimNoteProperties(from: dict)

        // Subtype-specific configurations
        switch cleanType {
        case SKNCircleString, SKNSquareString:
            if let interiorColor = dict[SKNPDFAnnotationInteriorColorKey] as? NSColor {
                self.setValue(interiorColor, forAnnotationKey: .interiorColor)
            }

        case SKNLineString:
            if let startPt = dict[SKNPDFAnnotationStartPointKey] as? String {
                self.startPoint = NSPointFromString(startPt)
            }
            if let endPt = dict[SKNPDFAnnotationEndPointKey] as? String {
                self.endPoint = NSPointFromString(endPt)
            }
            if let startStyle = (dict[SKNPDFAnnotationStartLineStyleKey] as? NSNumber)?.intValue,
               let ls = PDFLineStyle(rawValue: startStyle) {
                self.startLineStyle = ls
            }
            if let endStyle = (dict[SKNPDFAnnotationEndLineStyleKey] as? NSNumber)?.intValue,
               let ls = PDFLineStyle(rawValue: endStyle) {
                self.endLineStyle = ls
            }
            if let interiorColor = dict[SKNPDFAnnotationInteriorColorKey] as? NSColor {
                self.setValue(interiorColor, forAnnotationKey: .interiorColor)
            }

        case SKNFreeTextString:
            var font = dict[SKNPDFAnnotationFontKey] as? NSFont
            if font == nil, let fontName = dict[SKNPDFAnnotationFontNameKey] as? String {
                let fontSize = (dict[SKNPDFAnnotationFontSizeKey] as? NSNumber)?.doubleValue ?? 12.0
                font = NSFont(name: fontName, size: fontSize)
            }
            if let font {
                self.font = font
            }
            if let fontColor = dict[SKNPDFAnnotationFontColorKey] as? NSColor {
                self.fontColor = fontColor
            }
            if let alignVal = (dict[SKNPDFAnnotationAlignmentKey] as? NSNumber)?.intValue,
               let align = NSTextAlignment(rawValue: alignVal) {
                self.alignment = align
            }

        case SKNHighlightString, SKNMarkUpString, SKNUnderlineString, SKNStrikeOutString:
            if let pointStrings = dict[SKNPDFAnnotationQuadrilateralPointsKey] as? [String] {
                let iMax = pointStrings.count / 4
                var quadPoints = [NSValue]()
                quadPoints.reserveCapacity(4 * iMax)
                for i in 0..<iMax {
                    var p = [NSPoint](repeating: .zero, count: 4)
                    for j in 0..<4 {
                        p[j] = NSPointFromString(pointStrings[4 * i + j])
                    }
                    if (p[1].x - p[0].x) * (p[3].x - p[2].x) + (p[1].y - p[0].y) * (p[3].y - p[2].y) < 0.0 {
                        p.swapAt(2, 3)
                    }
                    if (p[1].y - p[0].y) * (p[2].x - p[0].x) - (p[1].x - p[0].x) * (p[2].y - p[0].y) < 0.0 {
                        p.swapAt(0, 2)
                        p.swapAt(1, 3)
                    }
                    for j in 0..<4 {
                        quadPoints.append(NSValue(point: p[j]))
                    }
                }
                self.quadrilateralPoints = quadPoints
            }

        case SKNTextString, SKNNoteString:
            if let iconTypeVal = (dict[SKNPDFAnnotationIconTypeKey] as? NSNumber)?.intValue,
               let icon = PDFTextAnnotationIconType(rawValue: iconTypeVal) {
                self.iconType = icon
            }

        case SKNStampString:
            if let name = dict[SKNPDFAnnotationNameKey] as? String {
                self.setValue(name, forAnnotationKey: .name)
            }
            if let iconTypeVal = (dict[SKNPDFAnnotationIconTypeKey] as? NSNumber)?.intValue,
               let icon = PDFTextAnnotationIconType(rawValue: iconTypeVal) {
                self.iconType = icon
            }

        case SKNInkString:
            if let pointLists = dict[SKNPDFAnnotationPointListsKey] as? [[String]] {
                for pointStrings in pointLists {
                    let path = NSBezierPath()
                    PDFAnnotation.setPoints(pointStrings, ofSkimNotePath: path)
                    self.add(path)
                }
            }

        default:
            break
        }
    }

    // MARK: - Bezier Path Helpers

    public static func points(fromSkimNotePath path: NSBezierPath) -> [String] {
        var points = [String]()
        let count = path.elementCount
        for i in 0..<count {
            var p = [NSPoint](repeating: .zero, count: 3)
            let elt = path.element(at: i, associatedPoints: &p)
            let idx = (elt == .cubicCurveTo) ? 2 : 0
            points.append(NSStringFromPoint(p[idx]))
        }
        return points
    }

    public static func setPoints(_ points: [Any], ofSkimNotePath path: NSBezierPath) {
        path.removeAllPoints()
        let count = points.count
        guard count > 0 else { return }
        var point = NSPoint.zero
        var controlPoint1 = NSPoint.zero
        var diff = NSPoint.zero
        var d2: CGFloat = 0.0

        for i in 0..<count {
            let prevPoint = point
            let ptObj = points[i]
            if let ptStr = ptObj as? String {
                point = NSPointFromString(ptStr)
            } else if let ptVal = ptObj as? NSValue {
                point = ptVal.pointValue
            } else {
                point = .zero
            }

            if i == 0 {
                path.move(to: point)
            } else if i == 1 {
                diff.x = point.x - prevPoint.x
                diff.y = point.y - prevPoint.y
                d2 = sqrt(diff.x * diff.x + diff.y * diff.y)
                controlPoint1 = prevPoint
            } else {
                var diff1 = diff
                diff.x = point.x - prevPoint.x
                diff.y = point.y - prevPoint.y
                let d1 = d2
                d2 = sqrt(diff.x * diff.x + diff.y * diff.y)
                let d0 = sqrt(d1 * d2)
                diff1.x = d2 * diff1.x + d1 * diff.x
                diff1.y = d2 * diff1.y + d1 * diff.y
                var controlPoint2 = prevPoint
                if d2 > 0.0 {
                    controlPoint2.x -= diff1.x / (3.0 * (d0 + d2))
                    controlPoint2.y -= diff1.y / (3.0 * (d0 + d2))
                }
                path.curve(to: prevPoint, controlPoint1: controlPoint1, controlPoint2: controlPoint2)
                controlPoint1 = prevPoint
                if d1 > 0.0 {
                    controlPoint1.x += diff1.x / (3.0 * (d0 + d1))
                    controlPoint1.y += diff1.y / (3.0 * (d0 + d1))
                }
            }
        }
        if count == 2 {
            path.line(to: point)
        } else if count > 2 {
            path.curve(to: point, controlPoint1: controlPoint1, controlPoint2: point)
        }
    }

    public static func add(_ point: NSPoint, toSkimNotesPath path: NSBezierPath) {
        let count = path.elementCount
        if count == 0 {
            path.move(to: point)
        } else if count == 1 {
            path.line(to: point)
        } else {
            var points0 = [NSPoint](repeating: .zero, count: 3)
            var points1 = [NSPoint](repeating: .zero, count: 3)
            let elt0 = path.element(at: count - 2, associatedPoints: &points0)
            let point0 = elt0 == .cubicCurveTo ? points0[2] : points0[0]
            let elt1 = path.element(at: count - 1, associatedPoints: &points1)
            let point1 = elt1 == .cubicCurveTo ? points1[2] : points1[0]

            var diff1 = NSPoint(x: point1.x - point0.x, y: point1.y - point0.y)
            let diff2 = NSPoint(x: point.x - point1.x, y: point.y - point1.y)
            let d1 = sqrt(diff1.x * diff1.x + diff1.y * diff1.y)
            let d2 = sqrt(diff2.x * diff2.x + diff2.y * diff2.y)
            let d0 = sqrt(d1 * d2)
            diff1.x = d2 * diff1.x + d1 * diff2.x
            diff1.y = d2 * diff1.y + d1 * diff2.y

            var controlPoint = point1
            if d2 > 0.0 {
                controlPoint.x -= diff1.x / (3.0 * (d0 + d2))
                controlPoint.y -= diff1.y / (3.0 * (d0 + d2))
            }
            if elt1 == .cubicCurveTo {
                points1[1] = controlPoint
                path.setAssociatedPoints(&points1, at: count - 1)
            } else if count == 2 {
                path.removeAllPoints()
                path.move(to: point0)
                path.curve(to: point1, controlPoint1: point0, controlPoint2: controlPoint)
            }
            controlPoint = point1
            if d1 > 0.0 {
                controlPoint.x += diff1.x / (3.0 * (d0 + d1))
                controlPoint.y += diff1.y / (3.0 * (d0 + d1))
            }
            path.curve(to: point, controlPoint1: controlPoint, controlPoint2: point)
        }
    }

    public static func addPoint(_ point: NSPoint, toSkimNotesPath path: NSBezierPath) {
        self.add(point, toSkimNotesPath: path)
    }
}

private func iconTypeFromAnnotationValue(_ value: String) -> PDFTextAnnotationIconType {
    switch value {
    case "/Comment":
        return .comment
    case "/Key":
        return .key
    case "/Help":
        return .help
    case "/NewParagraph":
        return .newParagraph
    case "/Paragraph":
        return .paragraph
    case "/Insert":
        return .insert
    default:
        return .note
    }
}
