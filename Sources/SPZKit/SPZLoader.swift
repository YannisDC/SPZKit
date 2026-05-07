import Foundation
import ZLibBridge

// Import C bridge functions
@_silgen_name("compress_gzip")
func compress_gzip(_ data: UnsafePointer<UInt8>, _ data_size: Int,
                  _ compressed: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>,
                  _ compressed_size: UnsafeMutablePointer<Int>) -> Int32

@_silgen_name("ZSTD_compressBound")
func zstd_compress_bound(_ srcSize: Int) -> Int

@_silgen_name("ZSTD_compress")
func zstd_compress(_ dst: UnsafeMutableRawPointer?, _ dstCapacity: Int, _ src: UnsafeRawPointer?, _ srcSize: Int, _ compressionLevel: Int32) -> Int

@_silgen_name("ZSTD_decompress")
func zstd_decompress(_ dst: UnsafeMutableRawPointer?, _ dstCapacity: Int, _ src: UnsafeRawPointer?, _ compressedSize: Int) -> Int

@_silgen_name("ZSTD_isError")
func zstd_is_error(_ code: Int) -> UInt32

// MARK: - Compression/Decompression

func decompressGzipped(_ compressed: Data) -> Data? {
    // Use zlib directly via C bridge for reliable gzip decompression
    return compressed.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Data? in
        guard let baseAddress = bytes.baseAddress else {
            return nil
        }
        
        let compressedPtr = baseAddress.assumingMemoryBound(to: UInt8.self)
        var decompressedPtr: UnsafeMutablePointer<UInt8>? = nil
        var decompressedSize: Int = 0
        
        let result = decompress_gzip(compressedPtr, compressed.count, &decompressedPtr, &decompressedSize)
        
        guard result == 0, let decompressed = decompressedPtr, decompressedSize > 0 else {
            return nil
        }
        
        let data = Data(bytes: decompressed, count: decompressedSize)
        free(decompressed)  // Free the memory allocated by C function
        return data
    }
}

func compressGzipped(_ data: Data) -> Data? {
    // Use zlib directly via C bridge for reliable gzip compression
    return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Data? in
        guard let baseAddress = bytes.baseAddress else {
            return nil
        }
        
        let dataPtr = baseAddress.assumingMemoryBound(to: UInt8.self)
        var compressedPtr: UnsafeMutablePointer<UInt8>? = nil
        var compressedSize: Int = 0
        
        let result = compress_gzip(dataPtr, data.count, &compressedPtr, &compressedSize)
        
        guard result == 0, let compressed = compressedPtr, compressedSize > 0 else {
            return nil
        }
        
        let compressedData = Data(bytes: compressed, count: compressedSize)
        free(compressed)  // Free the memory allocated by C function
        return compressedData
    }
}

// MARK: - Binary Reading/Writing

extension Data {
    mutating func read<T>(_ type: T.Type) -> T? where T: FixedWidthInteger {
        let size = MemoryLayout<T>.size
        guard count >= size else { return nil }
        let value = withUnsafeBytes { bytes in
            bytes.load(fromByteOffset: 0, as: T.self)
        }
        removeFirst(size)
        return T(littleEndian: value)
    }
    
    mutating func readBytes(_ count: Int) -> [UInt8]? {
        guard self.count >= count else { return nil }
        let bytes = Array(prefix(count))
        removeFirst(count)
        return bytes
    }
    
    mutating func write<T>(_ value: T) where T: FixedWidthInteger {
        Swift.withUnsafeBytes(of: value.littleEndian) { bytes in
            append(contentsOf: bytes)
        }
    }
    
    mutating func writeBytes(_ bytes: [UInt8]) {
        append(contentsOf: bytes)
    }
}

// MARK: - Packing/Unpacking

let FlagAntialiased: UInt8 = 0x1
let FlagHasExtensions: UInt8 = 0x2
let latestSpzHeaderVersion: UInt32 = 4
let minZstdSpzHeaderVersion: UInt32 = 4

func packQuaternionSmallestThree(_ rotation: [Float], _ c: CoordinateConverter) -> [UInt8] {
    // Normalize the quaternion
    var q = normalized(quat4f(rotation))
    q.x *= c.flipQ.x
    q.y *= c.flipQ.y
    q.z *= c.flipQ.z
    
    // Find largest component
    let components = [q.x, q.y, q.z, q.w]
    var iLargest = 0
    for i in 1..<4 {
        if abs(components[i]) > abs(components[iLargest]) {
            iLargest = i
        }
    }
    
    // Since -q represents the same rotation as q, transform the quaternion so the largest element
    // is positive. This avoids having to send its sign bit.
    let negate = components[iLargest] < 0
    
    // Do compression using sign bit and 9-bit precision per element.
    var comp = UInt32(iLargest)
    for i in 0..<4 {
        if i != iLargest {
            let negbit = ((components[i] < 0) ? 1 : 0) ^ (negate ? 1 : 0)
            let mag = UInt32(Float((1 << 9) - 1) * (abs(components[i]) / sqrt1_2) + 0.5)
            comp = (comp << 10) | (UInt32(negbit) << 9) | mag
        }
    }
    
    // Ensure little-endianness
    return [
        UInt8(comp & 0xff),
        UInt8((comp >> 8) & 0xff),
        UInt8((comp >> 16) & 0xff),
        UInt8((comp >> 24) & 0xff)
    ]
}

func unpackQuaternionFirstThree(_ r: [UInt8], _ c: CoordinateConverter = CoordinateConverter()) -> [Float] {
    let xyz = times(
        plus(
            times(
                Vec3f(Float(r[0]), Float(r[1]), Float(r[2])),
                1.0 / 127.5
            ),
            Vec3f(-1, -1, -1)
        ),
        c.flipQ
    )
    var rotation = [Float(xyz.x), Float(xyz.y), Float(xyz.z), 0]
    // Compute the real component - we know the quaternion is normalized and w is non-negative
    rotation[3] = sqrt(max(0.0, 1.0 - squaredNorm(xyz)))
    return rotation
}

func unpackQuaternionSmallestThree(_ r: [UInt8], _ c: CoordinateConverter = CoordinateConverter()) -> [Float] {
    let comp = UInt32(r[0]) +
               (UInt32(r[1]) << 8) +
               (UInt32(r[2]) << 16) +
               (UInt32(r[3]) << 24)
    
    let c_mask = (1 << 9) - 1
    let i_largest = Int(comp >> 30)
    var sum_squares: Float = 0
    var rotation = [Float](repeating: 0, count: 4)
    var comp_var = comp
    
    for i in (0..<4).reversed() {
        if i != i_largest {
            let mag = comp_var & UInt32(c_mask)
            let negbit = (comp_var >> 9) & 0x1
            comp_var = comp_var >> 10
            rotation[i] = sqrt1_2 * Float(mag) / Float(c_mask)
            if negbit == 1 {
                rotation[i] = -rotation[i]
            }
            sum_squares += rotation[i] * rotation[i]
        }
    }
    rotation[i_largest] = sqrt(1.0 - sum_squares)
    
    rotation[0] *= c.flipQ.x
    rotation[1] *= c.flipQ.y
    rotation[2] *= c.flipQ.z
    
    return rotation
}

func packGaussians(_ g: GaussianCloud, _ o: PackOptions) -> PackedGaussians? {
    guard checkSizes(g) else {
        // Print to stderr to ensure it's visible
        let errorMsg = """
        [SPZ ERROR] packGaussians: checkSizes failed
        numPoints: \(g.numPoints)
        shDegree: \(g.shDegree)
        positions.count: \(g.positions.count), expected: \(Int(g.numPoints) * 3)
        scales.count: \(g.scales.count), expected: \(Int(g.numPoints) * 3)
        rotations.count: \(g.rotations.count), expected: \(Int(g.numPoints) * 4)
        alphas.count: \(g.alphas.count), expected: \(Int(g.numPoints))
        colors.count: \(g.colors.count), expected: \(Int(g.numPoints) * 3)
        sh.count: \(g.sh.count), expected: \(Int(g.numPoints) * Int(dimForDegree(g.shDegree)) * 3)
        """
        fputs(errorMsg + "\n", stderr)
        return nil
    }
    
    guard o.sh1Bits >= 1 && o.sh1Bits <= 8 && o.shRestBits >= 1 && o.shRestBits <= 8 else {
        print("[SPZ ERROR] SH quantization bits must be in 1...8")
        return nil
    }

    let numPoints = g.numPoints
    let shDim = dimForDegree(g.shDegree)
    let c = CoordinateConverter.coordinateConverter(from: o.from, to: .rub)
    
    var packed = PackedGaussians()
    packed.version = o.version
    packed.numPoints = g.numPoints
    packed.shDegree = g.shDegree
    packed.fractionalBits = 12
    packed.antialiased = g.antialiased
    packed.usesQuaternionSmallestThree = true
    packed.positions.reserveCapacity(Int(numPoints * 3 * 3))
    packed.scales.reserveCapacity(Int(numPoints * 3))
    packed.rotations.reserveCapacity(Int(numPoints * 4))
    packed.alphas.reserveCapacity(Int(numPoints))
    packed.colors.reserveCapacity(Int(numPoints * 3))
    packed.sh.reserveCapacity(Int(numPoints * shDim * 3))
    
    // Store coordinates as 24-bit fixed point values
    let scale = Float(1 << packed.fractionalBits)
    for i in 0..<(Int(numPoints) * 3) {
        let idx = i % 3
        let coord = idx == 0 ? c.flipP.x : (idx == 1 ? c.flipP.y : c.flipP.z)
        let fixed32 = Int32(round(coord * g.positions[i] * scale))
        packed.positions.append(UInt8(fixed32 & 0xff))
        packed.positions.append(UInt8((fixed32 >> 8) & 0xff))
        packed.positions.append(UInt8((fixed32 >> 16) & 0xff))
    }
    
    for i in 0..<(Int(numPoints) * 3) {
        packed.scales.append(toUint8((g.scales[i] + 10.0) * 16.0))
    }
    
    for i in 0..<Int(numPoints) {
        let start = i * 4
        let rotation = Array(g.rotations[start..<(start + 4)])
        let packedRot = packQuaternionSmallestThree(rotation, c)
        packed.rotations.append(contentsOf: packedRot)
    }
    
    for i in 0..<Int(numPoints) {
        packed.alphas.append(toUint8(sigmoid(g.alphas[i]) * 255.0))
    }
    
    for i in 0..<(Int(numPoints) * 3) {
        packed.colors.append(toUint8(g.colors[i] * (colorScale * 255.0) + (0.5 * 255.0)))
    }
    
    if g.shDegree > 0 {
        let sh1Bits = Int32(o.sh1Bits)
        let shRestBits = Int32(o.shRestBits)
        let shPerPoint = dimForDegree(g.shDegree) * 3
        for i in stride(from: 0, to: Int(numPoints) * Int(shPerPoint), by: Int(shPerPoint)) {
            var j = 0
            var k = 0
            while j < 9 {
                packed.sh.append(quantizeSH(c.flipSh[k] * g.sh[i + j + 0], bucketSize: 1 << (8 - sh1Bits)))
                packed.sh.append(quantizeSH(c.flipSh[k] * g.sh[i + j + 1], bucketSize: 1 << (8 - sh1Bits)))
                packed.sh.append(quantizeSH(c.flipSh[k] * g.sh[i + j + 2], bucketSize: 1 << (8 - sh1Bits)))
                j += 3
                k += 1
            }
            while j < shPerPoint {
                packed.sh.append(quantizeSH(c.flipSh[k] * g.sh[i + j + 0], bucketSize: 1 << (8 - shRestBits)))
                packed.sh.append(quantizeSH(c.flipSh[k] * g.sh[i + j + 1], bucketSize: 1 << (8 - shRestBits)))
                packed.sh.append(quantizeSH(c.flipSh[k] * g.sh[i + j + 2], bucketSize: 1 << (8 - shRestBits)))
                j += 3
                k += 1
            }
        }
    }
    
    return packed
}

func checkSizes(_ g: GaussianCloud) -> Bool {
    guard g.numPoints >= 0 else {
        print("[SPZ ERROR] checkSizes: numPoints < 0: \(g.numPoints)")
        return false
    }
    guard g.shDegree >= 0 && g.shDegree <= 4 else {
        print("[SPZ ERROR] checkSizes: invalid shDegree: \(g.shDegree)")
        return false
    }
    guard g.positions.count == Int(g.numPoints) * 3 else {
        print("[SPZ ERROR] checkSizes: positions count mismatch: got \(g.positions.count), expected \(Int(g.numPoints) * 3)")
        return false
    }
    guard g.scales.count == Int(g.numPoints) * 3 else {
        print("[SPZ ERROR] checkSizes: scales count mismatch: got \(g.scales.count), expected \(Int(g.numPoints) * 3)")
        return false
    }
    guard g.rotations.count == Int(g.numPoints) * 4 else {
        print("[SPZ ERROR] checkSizes: rotations count mismatch: got \(g.rotations.count), expected \(Int(g.numPoints) * 4)")
        return false
    }
    guard g.alphas.count == Int(g.numPoints) else {
        print("[SPZ ERROR] checkSizes: alphas count mismatch: got \(g.alphas.count), expected \(Int(g.numPoints))")
        return false
    }
    guard g.colors.count == Int(g.numPoints) * 3 else {
        print("[SPZ ERROR] checkSizes: colors count mismatch: got \(g.colors.count), expected \(Int(g.numPoints) * 3)")
        return false
    }
    let expectedShCount = Int(g.numPoints) * Int(dimForDegree(g.shDegree)) * 3
    guard g.sh.count == expectedShCount else {
        print("[SPZ ERROR] checkSizes: sh count mismatch: got \(g.sh.count), expected \(expectedShCount) (numPoints=\(g.numPoints), shDegree=\(g.shDegree), dim=\(dimForDegree(g.shDegree)))")
        return false
    }
    return true
}

func checkSizes(_ packed: PackedGaussians, _ numPoints: Int32, _ shDim: Int32, _ usesFloat16: Bool) -> Bool {
    guard packed.positions.count == numPoints * 3 * (usesFloat16 ? 2 : 3) else { return false }
    guard packed.scales.count == numPoints * 3 else { return false }
    guard packed.rotations.count == numPoints * (packed.usesQuaternionSmallestThree ? 4 : 3) else { return false }
    guard packed.alphas.count == numPoints else { return false }
    guard packed.colors.count == numPoints * 3 else { return false }
    guard packed.sh.count == numPoints * shDim * 3 else { return false }
    return true
}

func unpackGaussians(_ packed: PackedGaussians, _ o: UnpackOptions) -> GaussianCloud {
    let numPoints = packed.numPoints
    let shDim = dimForDegree(packed.shDegree)
    let usesFloat16 = packed.usesFloat16()
    let usesQuaternionSmallestThree = packed.usesQuaternionSmallestThree
    
    guard checkSizes(packed, numPoints, shDim, usesFloat16) else {
        return GaussianCloud()
    }
    
    var result = GaussianCloud()
    result.numPoints = packed.numPoints
    result.shDegree = packed.shDegree
    result.antialiased = packed.antialiased
    result.positions.reserveCapacity(Int(numPoints * 3))
    result.scales.reserveCapacity(Int(numPoints * 3))
    result.rotations.reserveCapacity(Int(numPoints * 4))
    result.alphas.reserveCapacity(Int(numPoints))
    result.colors.reserveCapacity(Int(numPoints * 3))
    result.sh.reserveCapacity(Int(numPoints * shDim * 3))
    
    if usesFloat16 {
        // Decode legacy float16 format
        let halfData = packed.positions.withUnsafeBytes { $0.bindMemory(to: Half.self) }
        for i in 0..<(Int(numPoints) * 3) {
            result.positions.append(halfToFloat(halfData[i]))
        }
    } else {
        // Decode 24-bit fixed point coordinates
        let scale = 1.0 / Float(1 << packed.fractionalBits)
        for i in 0..<(Int(numPoints) * 3) {
            var fixed32 = Int32(packed.positions[i * 3 + 0])
            fixed32 |= Int32(packed.positions[i * 3 + 1]) << 8
            fixed32 |= Int32(packed.positions[i * 3 + 2]) << 16
            fixed32 |= (fixed32 & 0x800000) != 0 ? Int32(bitPattern: 0xff000000) : 0  // sign extension
            result.positions.append(Float(fixed32) * scale)
        }
    }
    
    for i in 0..<(Int(numPoints) * 3) {
        result.scales.append(Float(packed.scales[i]) / 16.0 - 10.0)
    }
    
    for i in 0..<Int(numPoints) {
        if usesQuaternionSmallestThree {
            let start = i * 4
            let rotBytes = Array(packed.rotations[start..<(start + 4)])
            let rotation = unpackQuaternionSmallestThree(rotBytes)
            result.rotations.append(contentsOf: rotation)
        } else {
            let start = i * 3
            let rotBytes = Array(packed.rotations[start..<(start + 3)])
            let rotation = unpackQuaternionFirstThree(rotBytes)
            result.rotations.append(contentsOf: rotation)
        }
    }
    
    for i in 0..<Int(numPoints) {
        result.alphas.append(invSigmoid(Float(packed.alphas[i]) / 255.0))
    }
    
    for i in 0..<(Int(numPoints) * 3) {
        result.colors.append(((Float(packed.colors[i]) / 255.0) - 0.5) / colorScale)
    }
    
    for i in 0..<packed.sh.count {
        result.sh.append(unquantizeSH(packed.sh[i]))
    }
    
    result.convertCoordinates(from: .rub, to: o.to)
    return result
}

func serializePackedGaussiansLegacy(_ packed: PackedGaussians) -> Data {
    var data = Data()
    var header = PackedGaussiansHeader()
    header.version = packed.version
    header.numPoints = UInt32(packed.numPoints)
    header.shDegree = UInt8(packed.shDegree)
    header.fractionalBits = UInt8(packed.fractionalBits)
    header.flags = packed.antialiased ? FlagAntialiased : 0
    
    data.write(header.magic)
    data.write(header.version)
    data.write(header.numPoints)
    data.write(header.shDegree)
    data.write(header.fractionalBits)
    data.write(header.flags)
    data.write(header.reserved)
    
    data.writeBytes(packed.positions)
    data.writeBytes(packed.alphas)
    data.writeBytes(packed.colors)
    data.writeBytes(packed.scales)
    data.writeBytes(packed.rotations)
    data.writeBytes(packed.sh)
    
    return data
}

func compressZstd(_ data: Data, level: Int32 = 12) -> Data? {
    guard !data.isEmpty else { return Data() }
    let capacity = zstd_compress_bound(data.count)
    guard capacity > 0 else { return nil }
    var output = Data(count: capacity)

    let compressedSize = output.withUnsafeMutableBytes { dstBytes in
        data.withUnsafeBytes { srcBytes in
            zstd_compress(dstBytes.baseAddress, capacity, srcBytes.baseAddress, data.count, level)
        }
    }

    guard zstd_is_error(compressedSize) == 0 else { return nil }
    output.removeSubrange(compressedSize..<output.count)
    return output
}

func decompressZstd(_ compressed: Data, expectedSize: Int) -> Data? {
    guard expectedSize >= 0 else { return nil }
    guard !compressed.isEmpty else { return expectedSize == 0 ? Data() : nil }

    var output = Data(count: expectedSize)
    let decompressedSize = output.withUnsafeMutableBytes { dstBytes in
        compressed.withUnsafeBytes { srcBytes in
            zstd_decompress(dstBytes.baseAddress, expectedSize, srcBytes.baseAddress, compressed.count)
        }
    }
    guard zstd_is_error(decompressedSize) == 0, decompressedSize == expectedSize else { return nil }
    return output
}

func serializePackedGaussiansNgsp(_ packed: PackedGaussians) -> Data? {
    let streams: [Data] = [
        Data(packed.positions),
        Data(packed.alphas),
        Data(packed.colors),
        Data(packed.scales),
        Data(packed.rotations),
        Data(packed.sh)
    ].filter { !$0.isEmpty }

    var compressedStreams: [Data] = []
    compressedStreams.reserveCapacity(streams.count)
    for stream in streams {
        guard let compressed = compressZstd(stream) else {
            return nil
        }
        compressedStreams.append(compressed)
    }

    let tocByteOffset = UInt32(MemoryLayout<NgspFileHeader>.size)
    var header = NgspFileHeader()
    header.version = packed.version
    header.numPoints = UInt32(packed.numPoints)
    header.shDegree = UInt8(packed.shDegree)
    header.fractionalBits = UInt8(packed.fractionalBits)
    header.flags = packed.antialiased ? FlagAntialiased : 0
    header.numStreams = UInt8(compressedStreams.count)
    header.tocByteOffset = tocByteOffset

    var data = Data()
    data.write(header.magic)
    data.write(header.version)
    data.write(header.numPoints)
    data.write(header.shDegree)
    data.write(header.fractionalBits)
    data.write(header.flags)
    data.write(header.numStreams)
    data.write(header.tocByteOffset)
    for _ in 0..<12 {
        data.write(UInt8(0))
    }

    for i in 0..<compressedStreams.count {
        data.write(UInt64(compressedStreams[i].count))
        data.write(UInt64(streams[i].count))
    }
    for stream in compressedStreams {
        data.append(stream)
    }
    return data
}

func deserializePackedGaussians(_ data: inout Data) -> PackedGaussians? {
    let maxPointsToRead: Int32 = 10000000
    
    guard let magic = data.read(UInt32.self), magic == 0x5053474e else {
        print("[SPZ ERROR] deserializePackedGaussians: header not found")
        return nil
    }
    
    guard let version = data.read(UInt32.self), version >= 1 && version <= 3 else {
        print("[SPZ ERROR] deserializePackedGaussians: version not supported")
        return nil
    }
    
    guard let numPoints = data.read(UInt32.self), numPoints <= maxPointsToRead else {
        print("[SPZ ERROR] deserializePackedGaussians: Too many points")
        return nil
    }
    
    guard let shDegree = data.read(UInt8.self), shDegree <= 3 else {
        print("[SPZ ERROR] deserializePackedGaussians: Unsupported SH degree")
        return nil
    }
    
    guard let fractionalBits = data.read(UInt8.self) else { return nil }
    guard let flags = data.read(UInt8.self) else { return nil }
    guard let _ = data.read(UInt8.self) else { return nil }  // reserved
    
    let shDim = dimForDegree(Int32(shDegree))
    let usesFloat16 = version == 1
    let usesQuaternionSmallestThree = version >= 3
    
    var packed = PackedGaussians()
    packed.numPoints = Int32(numPoints)
    packed.shDegree = Int32(shDegree)
    packed.fractionalBits = Int32(fractionalBits)
    packed.antialiased = (flags & FlagAntialiased) != 0
    packed.usesQuaternionSmallestThree = usesQuaternionSmallestThree
    
    let positionBytes = Int(numPoints * 3 * UInt32(usesFloat16 ? 2 : 3))
    let rotationBytes = Int(numPoints * UInt32(usesQuaternionSmallestThree ? 4 : 3))
    
    guard let positions = data.readBytes(positionBytes) else { return nil }
    guard let alphas = data.readBytes(Int(numPoints)) else { return nil }
    guard let colors = data.readBytes(Int(numPoints * 3)) else { return nil }
    guard let scales = data.readBytes(Int(numPoints * 3)) else { return nil }
    guard let rotations = data.readBytes(rotationBytes) else { return nil }
    guard let sh = data.readBytes(Int(numPoints) * Int(shDim) * 3) else { return nil }
    
    packed.positions = positions
    packed.alphas = alphas
    packed.colors = colors
    packed.scales = scales
    packed.rotations = rotations
    packed.sh = sh
    
    return packed
}

func deserializePackedGaussiansNgsp(_ data: Data) -> PackedGaussians? {
    var input = data
    guard let magic = input.read(UInt32.self), magic == 0x5053474e else { return nil }
    guard let version = input.read(UInt32.self), version >= minZstdSpzHeaderVersion && version <= latestSpzHeaderVersion else { return nil }
    guard let numPoints = input.read(UInt32.self), numPoints > 0 else { return nil }
    guard let shDegree = input.read(UInt8.self), shDegree <= 4 else { return nil }
    guard let fractionalBits = input.read(UInt8.self) else { return nil }
    guard let flags = input.read(UInt8.self) else { return nil }
    guard let numStreams = input.read(UInt8.self), numStreams > 0 else { return nil }
    guard let tocByteOffset = input.read(UInt32.self) else { return nil }
    guard input.readBytes(12) != nil else { return nil }

    let total = data.count
    let tocOffset = Int(tocByteOffset)
    let tocSize = Int(numStreams) * 16
    guard tocOffset >= 32, tocOffset + tocSize <= total else { return nil }

    var toc = data.subdata(in: tocOffset..<(tocOffset + tocSize))
    var entries: [(Int, Int)] = []
    entries.reserveCapacity(Int(numStreams))
    for _ in 0..<Int(numStreams) {
        guard let compressedSize = toc.read(UInt64.self), let uncompressedSize = toc.read(UInt64.self) else { return nil }
        entries.append((Int(compressedSize), Int(uncompressedSize)))
    }

    var compressedOffset = tocOffset + tocSize
    var decompressedStreams: [[UInt8]] = []
    decompressedStreams.reserveCapacity(entries.count)
    for (compressedSize, uncompressedSize) in entries {
        guard compressedSize > 0, compressedOffset + compressedSize <= total else { return nil }
        let chunk = data.subdata(in: compressedOffset..<(compressedOffset + compressedSize))
        guard let decompressed = decompressZstd(chunk, expectedSize: uncompressedSize), decompressed.count == uncompressedSize else { return nil }
        decompressedStreams.append(Array(decompressed))
        compressedOffset += compressedSize
    }
    guard compressedOffset == total else { return nil }

    var packed = PackedGaussians()
    packed.version = version
    packed.numPoints = Int32(numPoints)
    packed.shDegree = Int32(shDegree)
    packed.fractionalBits = Int32(fractionalBits)
    packed.antialiased = (flags & FlagAntialiased) != 0
    packed.usesQuaternionSmallestThree = version >= 3

    let shDim = dimForDegree(Int32(shDegree))
    let expectedSizes = [
        Int(numPoints * 9),
        Int(numPoints),
        Int(numPoints * 3),
        Int(numPoints * 3),
        Int(numPoints * UInt32(packed.usesQuaternionSmallestThree ? 4 : 3)),
        Int(numPoints) * Int(shDim) * 3
    ].filter { $0 > 0 }

    guard expectedSizes.count == decompressedStreams.count else { return nil }
    for i in 0..<expectedSizes.count where decompressedStreams[i].count != expectedSizes[i] {
        return nil
    }

    var idx = 0
    packed.positions = decompressedStreams[idx]; idx += 1
    packed.alphas = decompressedStreams[idx]; idx += 1
    packed.colors = decompressedStreams[idx]; idx += 1
    packed.scales = decompressedStreams[idx]; idx += 1
    packed.rotations = decompressedStreams[idx]; idx += 1
    packed.sh = (idx < decompressedStreams.count) ? decompressedStreams[idx] : []
    return packed
}

// MARK: - Public API

/// Loads a Gaussian splat from bytes in `.spz` format
public func loadSpz(_ data: Data, options: UnpackOptions = UnpackOptions()) -> GaussianCloud {
    if data.count >= 4 {
        let magic = data.withUnsafeBytes { $0.load(as: UInt32.self) }
        if magic == 0x5053474e {
            if let packed = deserializePackedGaussiansNgsp(data) {
                return unpackGaussians(packed, options)
            }
            return GaussianCloud()
        }
        if data.count >= 2, data[0] == 0x1f, data[1] == 0x8b {
            guard let decompressed = decompressGzipped(data) else {
                return GaussianCloud()
            }
            var mutableData = decompressed
            guard let packed = deserializePackedGaussians(&mutableData) else {
                return GaussianCloud()
            }
            return unpackGaussians(packed, options)
        }
    }
    return GaussianCloud()
}

/// Loads a Gaussian splat from a file in `.spz` format
public func loadSpz(from url: URL, options: UnpackOptions = UnpackOptions()) throws -> GaussianCloud {
    let data = try Data(contentsOf: url)
    return loadSpz(data, options: options)
}

/// Loads a Gaussian splat from a file path in `.spz` format
public func loadSpz(from path: String, options: UnpackOptions = UnpackOptions()) -> GaussianCloud {
    let url = URL(fileURLWithPath: path)
    do {
        return try loadSpz(from: url, options: options)
    } catch {
        print("[SPZ ERROR] Unable to load data from: \(path)")
        return GaussianCloud()
    }
}

/// Saves a Gaussian splat in `.spz` format to a vector of bytes
public func saveSpz(_ gaussians: GaussianCloud, options: PackOptions = PackOptions()) -> Data? {
    guard let packed = packGaussians(gaussians, options) else {
        return nil
    }
    if options.version < minZstdSpzHeaderVersion {
        let serialized = serializePackedGaussiansLegacy(packed)
        return compressGzipped(serialized)
    }
    return serializePackedGaussiansNgsp(packed)
}

/// Saves a Gaussian splat in `.spz` format to a file
public func saveSpz(_ gaussians: GaussianCloud, to url: URL, options: PackOptions = PackOptions()) throws {
    guard let data = saveSpz(gaussians, options: options) else {
        throw NSError(domain: "SPZKit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to pack gaussians"])
    }
    try data.write(to: url)
}

/// Saves a Gaussian splat in `.spz` format to a file path
public func saveSpz(_ gaussians: GaussianCloud, to path: String, options: PackOptions = PackOptions()) throws {
    let url = URL(fileURLWithPath: path)
    try saveSpz(gaussians, to: url, options: options)
}

/// Saves a Gaussian splat in `.ply` format to a file
public func saveSplatToPly(_ gaussians: GaussianCloud, to url: URL, options: PackOptions = PackOptions()) throws {
    let N = gaussians.numPoints
    guard gaussians.positions.count == N * 3 else {
        throw NSError(domain: "SPZKit", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid positions size"])
    }
    guard gaussians.scales.count == N * 3 else {
        throw NSError(domain: "SPZKit", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid scales size"])
    }
    guard gaussians.rotations.count == N * 4 else {
        throw NSError(domain: "SPZKit", code: 4, userInfo: [NSLocalizedDescriptionKey: "Invalid rotations size"])
    }
    guard gaussians.alphas.count == N else {
        throw NSError(domain: "SPZKit", code: 5, userInfo: [NSLocalizedDescriptionKey: "Invalid alphas size"])
    }
    guard gaussians.colors.count == N * 3 else {
        throw NSError(domain: "SPZKit", code: 6, userInfo: [NSLocalizedDescriptionKey: "Invalid colors size"])
    }
    
    let shDim = Int32(gaussians.sh.count / Int(N) / 3)
    let D = 17 + shDim * 3
    
    let c = CoordinateConverter.coordinateConverter(from: options.from, to: .rdf)
    
    var values = [Float](repeating: 0.0, count: Int(N) * Int(D))
    var outIdx = 0
    var i3 = 0
    var i4 = 0
    
    for i in 0..<Int(N) {
        // Position (x, y, z)
        values[outIdx] = c.flipP.x * gaussians.positions[i3 + 0]
        outIdx += 1
        values[outIdx] = c.flipP.y * gaussians.positions[i3 + 1]
        outIdx += 1
        values[outIdx] = c.flipP.z * gaussians.positions[i3 + 2]
        outIdx += 1
        // Normals (nx, ny, nz): these are always zero, but some viewers expect them to be present
        outIdx += 3
        // Color (r, g, b): DC component for spherical harmonics
        values[outIdx] = gaussians.colors[i3 + 0]
        outIdx += 1
        values[outIdx] = gaussians.colors[i3 + 1]
        outIdx += 1
        values[outIdx] = gaussians.colors[i3 + 2]
        outIdx += 1
        // Spherical harmonics: Interleave so the coefficients are the fastest-changing axis and
        // the channel (r, g, b) is slower-changing axis.
        for j in 0..<Int(shDim) {
            values[outIdx] = c.flipSh[j] * gaussians.sh[(i * Int(shDim) + j) * 3 + 0]
            outIdx += 1
        }
        for j in 0..<Int(shDim) {
            values[outIdx] = c.flipSh[j] * gaussians.sh[(i * Int(shDim) + j) * 3 + 1]
            outIdx += 1
        }
        for j in 0..<Int(shDim) {
            values[outIdx] = c.flipSh[j] * gaussians.sh[(i * Int(shDim) + j) * 3 + 2]
            outIdx += 1
        }
        // Alpha
        values[outIdx] = gaussians.alphas[i]
        outIdx += 1
        // Scale (sx, sy, sz)
        values[outIdx] = gaussians.scales[i3 + 0]
        outIdx += 1
        values[outIdx] = gaussians.scales[i3 + 1]
        outIdx += 1
        values[outIdx] = gaussians.scales[i3 + 2]
        outIdx += 1
        // Rotation (qw, qx, qy, qz)
        values[outIdx] = gaussians.rotations[i4 + 3]
        outIdx += 1
        values[outIdx] = c.flipQ.x * gaussians.rotations[i4 + 0]
        outIdx += 1
        values[outIdx] = c.flipQ.y * gaussians.rotations[i4 + 1]
        outIdx += 1
        values[outIdx] = c.flipQ.z * gaussians.rotations[i4 + 2]
        outIdx += 1
        i3 += 3
        i4 += 4
    }
    
    guard outIdx == values.count else {
        throw NSError(domain: "SPZKit", code: 7, userInfo: [NSLocalizedDescriptionKey: "Data size mismatch"])
    }
    
    // Write PLY file
    var plyContent = Data()
    
    // Write PLY header
    var header = "ply\n"
    header += "format binary_little_endian 1.0\n"
    header += "element vertex \(N)\n"
    header += "property float x\n"
    header += "property float y\n"
    header += "property float z\n"
    header += "property float nx\n"
    header += "property float ny\n"
    header += "property float nz\n"
    header += "property float f_dc_0\n"
    header += "property float f_dc_1\n"
    header += "property float f_dc_2\n"
    for i in 0..<Int(shDim * 3) {
        header += "property float f_rest_\(i)\n"
    }
    header += "property float opacity\n"
    header += "property float scale_0\n"
    header += "property float scale_1\n"
    header += "property float scale_2\n"
    header += "property float rot_0\n"
    header += "property float rot_1\n"
    header += "property float rot_2\n"
    header += "property float rot_3\n"
    header += "end_header\n"
    
    guard let headerData = header.data(using: .utf8) else {
        throw NSError(domain: "SPZKit", code: 8, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PLY header"])
    }
    plyContent.append(headerData)
    
    // Write binary float data (little-endian)
    values.withUnsafeBytes { bytes in
        plyContent.append(Data(bytes))
    }
    
    try plyContent.write(to: url)
}

/// Saves a Gaussian splat in `.ply` format to a file path
public func saveSplatToPly(_ gaussians: GaussianCloud, to path: String, options: PackOptions = PackOptions()) throws {
    let url = URL(fileURLWithPath: path)
    try saveSplatToPly(gaussians, to: url, options: options)
}

/// Loads a Gaussian splat from a `.ply` format file
public func loadSplatFromPly(from url: URL, options: UnpackOptions = UnpackOptions()) throws -> GaussianCloud {
    let data = try Data(contentsOf: url)
    return loadSplatFromPly(data, options: options)
}

/// Loads a Gaussian splat from a `.ply` format file path
public func loadSplatFromPly(from path: String, options: UnpackOptions = UnpackOptions()) -> GaussianCloud {
    let url = URL(fileURLWithPath: path)
    do {
        return try loadSplatFromPly(from: url, options: options)
    } catch {
        print("[SPZ ERROR] Unable to load PLY from: \(path)")
        return GaussianCloud()
    }
}

/// Loads a Gaussian splat from `.ply` format data
public func loadSplatFromPly(_ data: Data, options: UnpackOptions = UnpackOptions()) -> GaussianCloud {
    // Find the end of the header first
    let headerEndBytes = "end_header\n".data(using: .utf8)!
    guard let headerEndRange = data.range(of: headerEndBytes) else {
        print("[SPZ ERROR] Could not find end_header")
        return GaussianCloud()
    }
    
    // Parse header as text
    let headerData = data.subdata(in: 0..<headerEndRange.upperBound)
    guard let text = String(data: headerData, encoding: .utf8) else {
        print("[SPZ ERROR] Unable to decode PLY header")
        return GaussianCloud()
    }
    
    let lines = text.components(separatedBy: .newlines)
    guard !lines.isEmpty && lines[0] == "ply" else {
        print("[SPZ ERROR] Not a PLY file")
        return GaussianCloud()
    }
    
    var lineIndex = 1
    guard lineIndex < lines.count && lines[lineIndex].trimmingCharacters(in: .whitespaces) == "format binary_little_endian 1.0" else {
        print("[SPZ ERROR] Unsupported PLY format")
        return GaussianCloud()
    }
    lineIndex += 1
    
    guard lineIndex < lines.count && lines[lineIndex].hasPrefix("element vertex ") else {
        print("[SPZ ERROR] Missing vertex count")
        return GaussianCloud()
    }
    let vertexLine = lines[lineIndex]
    let vertexCountStr = String(vertexLine.dropFirst("element vertex ".count))
    guard let numPoints = Int32(vertexCountStr.trimmingCharacters(in: .whitespaces)) else {
        print("[SPZ ERROR] Invalid vertex count")
        return GaussianCloud()
    }
    if numPoints <= 0 || numPoints > 10 * 1024 * 1024 {
        print("[SPZ ERROR] Invalid vertex count: \(numPoints)")
        return GaussianCloud()
    }
    lineIndex += 1
    
    var fields: [String: Int] = [:]
    var fieldIndex = 0
    while lineIndex < lines.count {
        let line = lines[lineIndex].trimmingCharacters(in: .whitespaces)
        if line == "end_header" {
            lineIndex += 1
            break
        }
        if line.hasPrefix("property float ") {
            let fieldName = String(line.dropFirst("property float ".count))
            fields[fieldName] = fieldIndex
            fieldIndex += 1
        } else {
            print("[SPZ ERROR] Unsupported property: \(line)")
            return GaussianCloud()
        }
        lineIndex += 1
    }
    
    func index(_ name: String) -> Int? {
        guard let idx = fields[name], idx >= 0 else {
            print("[SPZ ERROR] Missing field: \(name)")
            return nil
        }
        return idx
    }
    
    guard let xIdx = index("x"),
          let yIdx = index("y"),
          let zIdx = index("z"),
          let scale0Idx = index("scale_0"),
          let scale1Idx = index("scale_1"),
          let scale2Idx = index("scale_2"),
          let rot0Idx = index("rot_0"),
          let rot1Idx = index("rot_1"),
          let rot2Idx = index("rot_2"),
          let rot3Idx = index("rot_3"),
          let opacityIdx = index("opacity"),
          let fdc0Idx = index("f_dc_0"),
          let fdc1Idx = index("f_dc_1"),
          let fdc2Idx = index("f_dc_2") else {
        return GaussianCloud()
    }
    
    let positionIdx = [xIdx, yIdx, zIdx]
    let scaleIdx = [scale0Idx, scale1Idx, scale2Idx]
    let rotIdx = [rot1Idx, rot2Idx, rot3Idx, rot0Idx]  // Note: rot_0 is w component
    let alphaIdx = [opacityIdx]
    let colorIdx = [fdc0Idx, fdc1Idx, fdc2Idx]
    
    var shIdx: [Int] = []
    for i in 0..<45 {
        if let idx = fields["f_rest_\(i)"] {
            shIdx.append(idx)
        } else {
            break
        }
    }
    let shDim = Int32(shIdx.count / 3)
    
    // Binary data starts after header
    let binaryStart = headerEndRange.upperBound
    
    // Read binary float data
    let numFields = fields.count
    let expectedSize = Int(numPoints) * numFields * MemoryLayout<Float>.size
    guard binaryStart + expectedSize <= data.count else {
        print("[SPZ ERROR] Insufficient data in PLY file")
        return GaussianCloud()
    }
    
    let binaryData = data.subdata(in: binaryStart..<(binaryStart + expectedSize))
    let values = binaryData.withUnsafeBytes { bytes in
        Array(UnsafeBufferPointer<Float>(start: bytes.baseAddress?.assumingMemoryBound(to: Float.self),
                                         count: Int(numPoints) * numFields))
    }
    
    var result = GaussianCloud()
    result.numPoints = numPoints
    result.shDegree = degreeForDim(shDim)
    result.positions.reserveCapacity(Int(numPoints) * 3)
    result.scales.reserveCapacity(Int(numPoints) * 3)
    result.rotations.reserveCapacity(Int(numPoints) * 4)
    result.alphas.reserveCapacity(Int(numPoints))
    result.colors.reserveCapacity(Int(numPoints) * 3)
    result.sh.reserveCapacity(Int(numPoints) * Int(shDim) * 3)
    
    for i in 0..<Int(numPoints) {
        let baseIdx = i * numFields
        
        // Positions
        for j in positionIdx {
            result.positions.append(values[baseIdx + j])
        }
        
        // Scales
        for j in scaleIdx {
            result.scales.append(values[baseIdx + j])
        }
        
        // Rotations
        for j in rotIdx {
            result.rotations.append(values[baseIdx + j])
        }
        
        // Alphas
        for j in alphaIdx {
            result.alphas.append(values[baseIdx + j])
        }
        
        // Colors
        for j in colorIdx {
            result.colors.append(values[baseIdx + j])
        }
        
        // Spherical harmonics - convert from [N,C,S] to [N,S,C]
        for j in 0..<Int(shDim) {
            result.sh.append(values[baseIdx + shIdx[j]])
            result.sh.append(values[baseIdx + shIdx[j + Int(shDim)]])
            result.sh.append(values[baseIdx + shIdx[j + 2 * Int(shDim)]])
        }
    }
    
    result.convertCoordinates(from: .rdf, to: options.to)
    return result
}

