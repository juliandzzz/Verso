//
//  SKNConstants.swift
//  SkimNotes
//
//  Constants for Skim notes and annotation dictionaries.
//

import Foundation
import AppKit

// MARK: - Skim Note Type Strings

public let SKNFreeTextString: String = "FreeText"
public let SKNTextString: String = "Text"
public let SKNStampString: String = "Stamp"
public let SKNNoteString: String = "Note"
public let SKNCircleString: String = "Circle"
public let SKNSquareString: String = "Square"
public let SKNMarkUpString: String = "MarkUp"
public let SKNHighlightString: String = "Highlight"
public let SKNUnderlineString: String = "Underline"
public let SKNStrikeOutString: String = "StrikeOut"
public let SKNLineString: String = "Line"
public let SKNInkString: String = "Ink"
public let SKNWidgetString: String = "Widget"

// MARK: - Skim Note Dictionary Keys

public let SKNPDFAnnotationTypeKey: String = "type"
public let SKNPDFAnnotationBoundsKey: String = "bounds"
public let SKNPDFAnnotationPageKey: String = "page"
public let SKNPDFAnnotationPageIndexKey: String = "pageIndex"
public let SKNPDFAnnotationContentsKey: String = "contents"
public let SKNPDFAnnotationStringKey: String = "string"
public let SKNPDFAnnotationColorKey: String = "color"
public let SKNPDFAnnotationBorderKey: String = "border"
public let SKNPDFAnnotationLineWidthKey: String = "lineWidth"
public let SKNPDFAnnotationBorderStyleKey: String = "borderStyle"
public let SKNPDFAnnotationDashPatternKey: String = "dashPattern"
public let SKNPDFAnnotationModificationDateKey: String = "modificationDate"
public let SKNPDFAnnotationUserNameKey: String = "userName"

public let SKNPDFAnnotationInteriorColorKey: String = "interiorColor"

public let SKNPDFAnnotationStartLineStyleKey: String = "startLineStyle"
public let SKNPDFAnnotationEndLineStyleKey: String = "endLineStyle"
public let SKNPDFAnnotationStartPointKey: String = "startPoint"
public let SKNPDFAnnotationEndPointKey: String = "endPoint"

public let SKNPDFAnnotationFontKey: String = "font"
public let SKNPDFAnnotationFontColorKey: String = "fontColor"
public let SKNPDFAnnotationFontNameKey: String = "fontName"
public let SKNPDFAnnotationFontSizeKey: String = "fontSize"
public let SKNPDFAnnotationAlignmentKey: String = "alignment"
public let SKNPDFAnnotationRotationKey: String = "rotation"

public let SKNPDFAnnotationQuadrilateralPointsKey: String = "quadrilateralPoints"

public let SKNPDFAnnotationIconTypeKey: String = "iconType"
public let SKNPDFAnnotationNameKey: String = "name"
public let SKNPDFAnnotationPointListsKey: String = "pointLists"

public let SKNPDFAnnotationStringValueKey: String = "stringValue"
public let SKNPDFAnnotationStateKey: String = "state"
public let SKNPDFAnnotationWidgetTypeKey: String = "widgetType"
public let SKNPDFAnnotationFieldNameKey: String = "fieldName"

public let SKNPDFAnnotationTextKey: String = "text"
public let SKNPDFAnnotationImageKey: String = "image"
public let SKNPDFAnnotationDrawsImageKey: String = "drawsImage"

// MARK: - Skim Note Default Geometry

public let SKNPDFAnnotationNoteSize: NSSize = NSSize(width: 16.0, height: 16.0)

// MARK: - Widget Types

@objc public enum SKNPDFWidgetType: Int, Sendable {
    case unknown = -1
    case text = 0
    case button = 1
    case choice = 2
}

public let kSKNPDFWidgetTypeUnknown: SKNPDFWidgetType = .unknown
public let kSKNPDFWidgetTypeText: SKNPDFWidgetType = .text
public let kSKNPDFWidgetTypeButton: SKNPDFWidgetType = .button
public let kSKNPDFWidgetTypeChoice: SKNPDFWidgetType = .choice

// MARK: - Objective-C Compatible Constants Class

@objc(SKNConstants)
public final class SKNConstants: NSObject {
    @objc public static let freeTextString: String = SKNFreeTextString
    @objc public static let textString: String = SKNTextString
    @objc public static let stampString: String = SKNStampString
    @objc public static let noteString: String = SKNNoteString
    @objc public static let circleString: String = SKNCircleString
    @objc public static let squareString: String = SKNSquareString
    @objc public static let markUpString: String = SKNMarkUpString
    @objc public static let highlightString: String = SKNHighlightString
    @objc public static let underlineString: String = SKNUnderlineString
    @objc public static let strikeOutString: String = SKNStrikeOutString
    @objc public static let lineString: String = SKNLineString
    @objc public static let inkString: String = SKNInkString
    @objc public static let widgetString: String = SKNWidgetString

    @objc public static let typeKey: String = SKNPDFAnnotationTypeKey
    @objc public static let boundsKey: String = SKNPDFAnnotationBoundsKey
    @objc public static let pageKey: String = SKNPDFAnnotationPageKey
    @objc public static let pageIndexKey: String = SKNPDFAnnotationPageIndexKey
    @objc public static let contentsKey: String = SKNPDFAnnotationContentsKey
    @objc public static let stringKey: String = SKNPDFAnnotationStringKey
    @objc public static let colorKey: String = SKNPDFAnnotationColorKey
    @objc public static let borderKey: String = SKNPDFAnnotationBorderKey
    @objc public static let lineWidthKey: String = SKNPDFAnnotationLineWidthKey
    @objc public static let borderStyleKey: String = SKNPDFAnnotationBorderStyleKey
    @objc public static let dashPatternKey: String = SKNPDFAnnotationDashPatternKey
    @objc public static let modificationDateKey: String = SKNPDFAnnotationModificationDateKey
    @objc public static let userNameKey: String = SKNPDFAnnotationUserNameKey
    @objc public static let interiorColorKey: String = SKNPDFAnnotationInteriorColorKey
    @objc public static let startLineStyleKey: String = SKNPDFAnnotationStartLineStyleKey
    @objc public static let endLineStyleKey: String = SKNPDFAnnotationEndLineStyleKey
    @objc public static let startPointKey: String = SKNPDFAnnotationStartPointKey
    @objc public static let endPointKey: String = SKNPDFAnnotationEndPointKey
    @objc public static let fontKey: String = SKNPDFAnnotationFontKey
    @objc public static let fontColorKey: String = SKNPDFAnnotationFontColorKey
    @objc public static let fontNameKey: String = SKNPDFAnnotationFontNameKey
    @objc public static let fontSizeKey: String = SKNPDFAnnotationFontSizeKey
    @objc public static let alignmentKey: String = SKNPDFAnnotationAlignmentKey
    @objc public static let rotationKey: String = SKNPDFAnnotationRotationKey
    @objc public static let quadrilateralPointsKey: String = SKNPDFAnnotationQuadrilateralPointsKey
    @objc public static let iconTypeKey: String = SKNPDFAnnotationIconTypeKey
    @objc public static let nameKey: String = SKNPDFAnnotationNameKey
    @objc public static let pointListsKey: String = SKNPDFAnnotationPointListsKey
    @objc public static let stringValueKey: String = SKNPDFAnnotationStringValueKey
    @objc public static let stateKey: String = SKNPDFAnnotationStateKey
    @objc public static let widgetTypeKey: String = SKNPDFAnnotationWidgetTypeKey
    @objc public static let fieldNameKey: String = SKNPDFAnnotationFieldNameKey
    @objc public static let textKey: String = SKNPDFAnnotationTextKey
    @objc public static let imageKey: String = SKNPDFAnnotationImageKey
    @objc public static let drawsImageKey: String = SKNPDFAnnotationDrawsImageKey

    @objc public static let noteSize: NSSize = SKNPDFAnnotationNoteSize
}
