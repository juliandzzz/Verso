//
//  SkimNotesBridge.swift
//  SkimNotes
//
//  Objective-C bridge and extensions for SkimNotes.
//

import Foundation
import AppKit
import PDFKit

// MARK: - Global C Bridge Functions

@_cdecl("SKNSkimNotesFromData")
public func SKNSkimNotesFromData(_ data: NSData?) -> NSArray? {
    guard let data = data as Data?, !data.isEmpty else {
        return data != nil ? NSArray() : nil
    }
    do {
        let notes = try SkimNotesManager.deserializeNotes(from: data)
        return notes as NSArray
    } catch {
        return nil
    }
}

@_cdecl("SKNDataFromSkimNotes")
public func SKNDataFromSkimNotes(_ notes: NSArray?, _ asPlist: Bool) -> NSData? {
    guard let notes = notes as? [[String: Any]] else {
        return nil
    }
    do {
        let data: Data
        if asPlist {
            data = try SkimNotesManager.serializeNotes(notes)
        } else {
            data = try SkimNotesManager.archiveNotes(notes)
        }
        return data as NSData
    } catch {
        return nil
    }
}

@_cdecl("SKNSkimTextNotes")
public func SKNSkimTextNotes(_ noteDicts: NSArray?) -> NSString? {
    guard let noteDicts = noteDicts as? [[String: Any]] else {
        return nil
    }
    return SkimNotesManager.textNotes(from: noteDicts) as NSString
}

@_cdecl("SKNSkimRTFNotes")
public func SKNSkimRTFNotes(_ noteDicts: NSArray?) -> NSData? {
    guard let noteDicts = noteDicts as? [[String: Any]] else {
        return nil
    }
    guard let data = SkimNotesManager.rtfNotes(from: noteDicts) else {
        return nil
    }
    return data as NSData
}

// MARK: - NSFileManager Category Methods

extension FileManager {
    @objc(readSkimNotesFromExtendedAttributesAtURL:error:)
    public func readSkimNotes(fromExtendedAttributesAt url: URL) throws -> [[String: Any]] {
        return try SkimNotesManager.readNotes(fromURL: url)
    }

    public func readSkimNotesFromExtendedAttributes(at url: URL) throws -> [[String: Any]] {
        return try readSkimNotes(fromExtendedAttributesAt: url)
    }

    @objc(readSkimNotesFromSkimFileAtURL:error:)
    public func readSkimNotes(fromSkimFileAt url: URL) throws -> [[String: Any]] {
        return try SkimNotesManager.readNotes(fromURL: url)
    }

    public func readSkimNotesFromSkimFile(at url: URL) throws -> [[String: Any]] {
        return try readSkimNotes(fromSkimFileAt: url)
    }

    @objc(readSkimNotesFromPDFBundleAtURL:error:)
    public func readSkimNotes(fromPDFBundleAt url: URL) throws -> [[String: Any]] {
        return try SkimNotesManager.readNotes(fromURL: url)
    }

    public func readSkimNotesFromPDFBundle(at url: URL) throws -> [[String: Any]] {
        return try readSkimNotes(fromPDFBundleAt: url)
    }

    @objc(readSkimTextNotesFromExtendedAttributesAtURL:error:)
    public func readSkimTextNotes(fromExtendedAttributesAt url: URL, error outError: NSErrorPointer) -> String? {
        do {
            guard let data = try ExtendedAttributes.get(name: SKIM_TEXT_NOTES_KEY, atPath: url.path(percentEncoded: false)) else {
                return nil
            }
            return String(data: data, encoding: .utf8)
        } catch let err {
            outError?.pointee = err as NSError
            return nil
        }
    }

    @objc(readSkimRTFNotesFromExtendedAttributesAtURL:error:)
    public func readSkimRTFNotes(fromExtendedAttributesAt url: URL, error outError: NSErrorPointer) -> Data? {
        do {
            return try ExtendedAttributes.get(name: SKIM_RTF_NOTES_KEY, atPath: url.path(percentEncoded: false))
        } catch let err {
            outError?.pointee = err as NSError
            return nil
        }
    }

    @objc(writeSkimNotes:textNotes:richTextNotes:toExtendedAttributesAtURL:options:error:)
    public func writeSkimNotes(
        _ notes: [[String: Any]]?,
        textNotes: String?,
        richTextNotes: Data?,
        toExtendedAttributesAt url: URL,
        options: Int
    ) throws {
        let syncable = (options & 2) != 0
        try SkimNotesManager.writeNotes(
            notes ?? [],
            textNotes: textNotes,
            richTextNotes: richTextNotes,
            toURL: url,
            syncable: syncable
        )
    }

    @objc(writeSkimNotes:textNotes:richTextNotes:toExtendedAttributesAtURL:error:)
    public func writeSkimNotes(
        _ notes: [[String: Any]]?,
        textNotes: String?,
        richTextNotes: Data?,
        toExtendedAttributesAt url: URL
    ) throws {
        try writeSkimNotes(notes, textNotes: textNotes, richTextNotes: richTextNotes, toExtendedAttributesAt: url, options: 3)
    }

    @objc(writeSkimNotes:toExtendedAttributesAtURL:error:)
    public func writeSkimNotes(
        _ notes: [[String: Any]]?,
        toExtendedAttributesAt url: URL
    ) throws {
        try writeSkimNotes(notes, textNotes: nil, richTextNotes: nil, toExtendedAttributesAt: url, options: 3)
    }

    @objc(writeSkimNotes:toSkimFileAtURL:options:error:)
    public func writeSkimNotes(
        _ notes: [[String: Any]]?,
        toSkimFileAt url: URL,
        options: Int
    ) throws {
        try SkimNotesManager.writeNotes(notes ?? [], toURL: url)
    }

    @objc(writeSkimNotes:toSkimFileAtURL:error:)
    public func writeSkimNotes(
        _ notes: [[String: Any]]?,
        toSkimFileAt url: URL
    ) throws {
        try writeSkimNotes(notes, toSkimFileAt: url, options: 1)
    }
}

// MARK: - SKNExtendedAttributeManager Objective-C Compatible Class

@objc(SKNExtendedAttributeManager)
public final class SKNExtendedAttributeManager: NSObject, @unchecked Sendable {
    @objc public static let sharedManager = SKNExtendedAttributeManager()
    @objc public static let sharedNoSplitManager = SKNExtendedAttributeManager()

    @objc(extendedAttributeNamed:atPath:traverseLink:error:)
    public func extendedAttribute(named name: String, atPath path: String, traverseLink: Bool, error outError: NSErrorPointer) -> Data? {
        do {
            return try ExtendedAttributes.get(name: name, atPath: path, traverseLink: traverseLink)
        } catch let err {
            outError?.pointee = err as NSError
            return nil
        }
    }

    @objc(setExtendedAttributeNamed:toValue:atPath:options:error:)
    public func setExtendedAttribute(named name: String, toValue value: Data, atPath path: String, options: Int) throws {
        try ExtendedAttributes.set(name: name, data: value, atPath: path, traverseLink: true)
    }

    @objc(removeExtendedAttributeNamed:atPath:traverseLink:error:)
    public func removeExtendedAttribute(named name: String, atPath path: String, traverseLink: Bool) throws {
        try ExtendedAttributes.remove(name: name, atPath: path, traverseLink: traverseLink)
    }

    @objc(allExtendedAttributesAtPath:traverseLink:error:)
    public func allExtendedAttributes(atPath path: String, traverseLink: Bool) throws -> [String: Data] {
        let names = try ExtendedAttributes.list(atPath: path, traverseLink: traverseLink)
        var dict: [String: Data] = [:]
        for name in names {
            if let data = try? ExtendedAttributes.get(name: name, atPath: path, traverseLink: traverseLink) {
                dict[name] = data
            }
        }
        return dict
    }

    @objc(extendedAttributeNamesAtPath:traverseLink:error:)
    public func extendedAttributeNames(atPath path: String, traverseLink: Bool) throws -> [String] {
        return try ExtendedAttributes.list(atPath: path, traverseLink: traverseLink)
    }

    @objc(propertyListFromExtendedAttributeNamed:atPath:traverseLink:error:)
    public func propertyList(fromExtendedAttributeNamed name: String, atPath path: String, traverseLink: Bool, error outError: NSErrorPointer) -> Any? {
        do {
            guard let data = try ExtendedAttributes.get(name: name, atPath: path, traverseLink: traverseLink), !data.isEmpty else {
                return nil
            }
            return try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch let err {
            outError?.pointee = err as NSError
            return nil
        }
    }

    @objc(setExtendedAttributeNamed:toPropertyListValue:atPath:options:error:)
    public func setExtendedAttribute(named name: String, toPropertyListValue plist: Any, atPath path: String, options: Int) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try ExtendedAttributes.set(name: name, data: data, atPath: path, traverseLink: true)
    }
}
