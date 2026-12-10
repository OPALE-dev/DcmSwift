//
//  File.swift
//  
//
//  Created by Rafael Warnault, OPALE on 12/07/2021.
//

import Foundation

public class OffsetInputStream {
    var stream:InputStream!
    
    /// A copy of the original stream used if we need to reset the read offset
    var backstream:InputStream!
    
    /// The current position of the cursor in the stream
    internal var offset = 0
    
    /// The total number of bytes in the stream
    internal var total  = 0
    internal var sourceURL:URL?
    /// The bytes of a stream made from `Data`, to read them out of order.
    internal var sourceData:Data?
    private var randomAccess:FileHandle?
    
    public var hasReadableBytes:Bool {
        get {
            return offset < total
        }
    }
    
    public var readableBytes:Int {
        get {
            return total - offset
        }
    }
    
    /**
     Init a DicomInputStream with a file path
     */
    public init(filePath:String) {
        sourceURL   = URL(fileURLWithPath: filePath)
        stream      = InputStream(fileAtPath: filePath)
        backstream  = InputStream(fileAtPath: filePath)
        total       = Int(DicomFile.fileSize(path: filePath))
    }
    
    /**
    Init a DicomInputStream with a file URL
    */
    public init(url:URL) {
        sourceURL   = url
        stream      = InputStream(url: url)
        backstream  = InputStream(url: url)
        total       = Int(DicomFile.fileSize(path: url.path))
    }
    
    /**
    Init a DicomInputStream with a Data object
    */
    public init(data:Data) {
        sourceData  = data
        stream      = InputStream(data: data)
        backstream  = InputStream(data: data)
        total       = data.count
    }
    
    
    deinit {
        close()
    }
    
    /**
     Opens the stream
     */
    public func open() {
        stream.open()
        backstream.open()
    }
    
    /**
     Closes the stream
     */
    public func close() {
        stream.close()
        backstream.close()
        try? randomAccess?.close()
        randomAccess = nil
    }

    /// The bytes at an offset of the source, read apart from the cursor of
    /// the stream, which does not move. nil when they are not all there.
    internal func bytes(at position:Int, length:Int) -> Data? {
        guard position >= 0, length >= 0, position <= total, length <= total - position else { return nil }
        if length == 0 { return Data() }
        if let sourceData {
            guard position + length <= sourceData.count else { return nil }
            let start = sourceData.startIndex + position
            return sourceData.subdata(in: start..<start + length)
        }
        if randomAccess == nil, let sourceURL {
            randomAccess = try? FileHandle(forReadingFrom: sourceURL)
        }
        guard let randomAccess else { return nil }
        randomAccess.seek(toFileOffset: UInt64(position))
        let data = randomAccess.readData(ofLength: length)
        return data.count == length ? data : nil
    }

    /// Moves the cursor to an offset of the source, forward or backward: the
    /// stream is replaced by one that starts there.
    @discardableResult
    internal func reposition(to position:Int) -> Bool {
        guard position >= 0, position <= total else { return false }
        let fresh:InputStream
        if let sourceData {
            guard position <= sourceData.count else { return false }
            fresh = InputStream(data: sourceData.subdata(in: sourceData.startIndex + position..<sourceData.endIndex))
            fresh.open()
        } else if let sourceURL {
            // A file stream starts at the offset set before it opens; where
            // that property is refused, the bytes before it are read through.
            guard let stream = InputStream(url: sourceURL) else { return false }
            let seeks = stream.setProperty(NSNumber(value: position), forKey: .fileCurrentOffsetKey)
            stream.open()
            if !seeks {
                var remaining = position
                var buffer = [UInt8](repeating: 0, count: 64 * 1024)
                while remaining > 0 {
                    let count = stream.read(&buffer, maxLength: Swift.min(remaining, buffer.count))
                    guard count > 0 else { stream.close(); return false }
                    remaining -= count
                }
            }
            fresh = stream
        } else {
            return false
        }
        if stream !== backstream { stream.close() }
        stream = fresh
        offset = position
        return true
    }

    
    /**
     Reads `length` bytes and returns the data read from the stream
     
     - Parameter length: the number of bytes to read
     - Returns: the data read in the stream, or nil
     */
    public func read(length:Int) -> Data? {
        guard length >= 0, length <= readableBytes else { return nil }
        if length == 0 { return Data() }

        var data = Data(count: length)
        var bytesRead = 0
        let succeeded = data.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                return false
            }
            while bytesRead < length {
                let result = stream.read(baseAddress.advanced(by: bytesRead), maxLength: length - bytesRead)
                guard result > 0 else { return false }
                bytesRead += result
            }
            return true
        }

        guard succeeded else {
            offset += bytesRead
            return nil
        }
        offset += bytesRead
        return data
    }

    
    /**
     Jumps of `bytes` bytes  in the stream
     
     - Parameter bytes: the number of bytes to jump in the stream
     */
    internal func forward(by bytes: Int) {
        _ = skip(length: bytes)
    }

    /// Advances without allocating a buffer proportional to the skipped Value
    /// Field. This is used by file-backed lazy Bulk Data parsing.
    @discardableResult
    internal func skip(length:Int) -> Bool {
        guard length >= 0, length <= readableBytes else { return false }
        var remaining = length
        var buffer = [UInt8](repeating: 0, count: Swift.min(64 * 1024, Swift.max(remaining, 1)))
        while remaining > 0 {
            let requested = Swift.min(remaining, buffer.count)
            let count = stream.read(&buffer, maxLength: requested)
            guard count > 0 else { return false }
            remaining -= count
            offset += count
        }
        return true
    }
}
