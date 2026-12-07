//
//  ExtendedAttributes.swift
//  SkimNotes
//
//  Modern Swift 6 Darwin xattr wrappers for SkimNotes.
//

import Foundation
import Darwin

public let SKIM_NOTES_KEY = "net_sourceforge_skim-app_notes"
public let SKIM_NOTES_SYNCABLE_KEY = "net_sourceforge_skim-app_notes#S"
public let SKIM_RTF_NOTES_KEY = "net_sourceforge_skim-app_rtf_notes"
public let SKIM_RTF_NOTES_SYNCABLE_KEY = "net_sourceforge_skim-app_rtf_notes#S"
public let SKIM_TEXT_NOTES_KEY = "net_sourceforge_skim-app_text_notes"
public let SKIM_TEXT_NOTES_SYNCABLE_KEY = "net_sourceforge_skim-app_text_notes#S"
public let SKIM_NOTES_PREFIX = "net_sourceforge_skim-app_"

public enum ExtendedAttributes: Sendable {
    public static func get(
        name: String,
        atPath path: String,
        traverseLink: Bool = true
    ) throws(SkimNotesError) -> Data? {
        let options: Int32 = traverseLink ? 0 : XATTR_NOFOLLOW
        let size = path.withCString { cPath in
            getxattr(cPath, name, nil, 0, 0, options)
        }
        if size < 0 {
            if errno == ENOATTR {
                return nil
            }
            let err = errno
            throw SkimNotesError.readFailed("getxattr failed for \(name): \(String(cString: strerror(err)))")
        }
        if size == 0 {
            return Data()
        }
        var data = Data(count: size)
        let readBytes = data.withUnsafeMutableBytes { buf in
            path.withCString { cPath in
                getxattr(cPath, name, buf.baseAddress, size, 0, options)
            }
        }
        if readBytes < 0 {
            let err = errno
            throw SkimNotesError.readFailed("getxattr read bytes failed for \(name): \(String(cString: strerror(err)))")
        }
        return data
    }

    public static func set(
        name: String,
        data: Data,
        atPath path: String,
        traverseLink: Bool = true
    ) throws(SkimNotesError) {
        let options: Int32 = traverseLink ? 0 : XATTR_NOFOLLOW
        let result = data.withUnsafeBytes { buf in
            path.withCString { cPath in
                setxattr(cPath, name, buf.baseAddress, data.count, 0, options)
            }
        }
        if result < 0 {
            let err = errno
            throw SkimNotesError.writeFailed("setxattr failed for \(name): \(String(cString: strerror(err)))")
        }
    }

    public static func remove(
        name: String,
        atPath path: String,
        traverseLink: Bool = true
    ) throws(SkimNotesError) {
        let options: Int32 = traverseLink ? 0 : XATTR_NOFOLLOW
        let result = path.withCString { cPath in
            removexattr(cPath, name, options)
        }
        if result < 0 {
            if errno == ENOATTR {
                return
            }
            let err = errno
            throw SkimNotesError.writeFailed("removexattr failed for \(name): \(String(cString: strerror(err)))")
        }
    }

    public static func list(
        atPath path: String,
        traverseLink: Bool = true
    ) throws(SkimNotesError) -> [String] {
        let options: Int32 = traverseLink ? 0 : XATTR_NOFOLLOW
        let size = path.withCString { cPath in
            listxattr(cPath, nil, 0, options)
        }
        if size < 0 {
            if errno == ENOATTR {
                return []
            }
            let err = errno
            throw SkimNotesError.readFailed("listxattr failed: \(String(cString: strerror(err)))")
        }
        if size == 0 {
            return []
        }
        var buffer = [CChar](repeating: 0, count: size)
        let listBytes = buffer.withUnsafeMutableBufferPointer { ptr in
            path.withCString { cPath in
                listxattr(cPath, ptr.baseAddress, size, options)
            }
        }
        if listBytes < 0 {
            let err = errno
            throw SkimNotesError.readFailed("listxattr reading failed: \(String(cString: strerror(err)))")
        }

        var names: [String] = []
        buffer.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            var offset = 0
            while offset < size {
                let name = String(cString: base + offset)
                if !name.isEmpty {
                    names.append(name)
                }
                offset += name.utf8.count + 1
            }
        }
        return names
    }
}
