import Foundation

// MARK: - Coordinate System

/// Represents different 3D coordinate systems
public enum CoordinateSystem: Int32 {
    case unspecified = 0
    case ldb = 1  // Left Down Back
    case rdb = 2  // Right Down Back
    case lub = 3  // Left Up Back
    case rub = 4  // Right Up Back, Three.js coordinate system
    case ldf = 5  // Left Down Front
    case rdf = 6  // Right Down Front, PLY coordinate system
    case luf = 7  // Left Up Front, GLB coordinate system
    case ruf = 8  // Right Up Front, Unity coordinate system
}

// MARK: - Coordinate Converter

struct CoordinateConverter {
    var flipP: SIMD3<Float> = SIMD3<Float>(1.0, 1.0, 1.0)  // x, y, z flips
    var flipQ: SIMD3<Float> = SIMD3<Float>(1.0, 1.0, 1.0)  // x, y, z flips, w is never flipped
    var flipSh: [Float] = Array(repeating: 1.0, count: 24)  // Flips for 24 spherical harmonics coefficients
    
    static func axesMatch(_ a: CoordinateSystem, _ b: CoordinateSystem) -> (Bool, Bool, Bool) {
        let aNum = a.rawValue - 1
        let bNum = b.rawValue - 1
        if aNum < 0 || bNum < 0 {
            return (true, true, true)
        }
        return (
            ((aNum >> 0) & 1) == ((bNum >> 0) & 1),
            ((aNum >> 1) & 1) == ((bNum >> 1) & 1),
            ((aNum >> 2) & 1) == ((bNum >> 2) & 1)
        )
    }
    
    static func coordinateConverter(from: CoordinateSystem, to: CoordinateSystem) -> CoordinateConverter {
        let matches = axesMatch(from, to)
        let x: Float = matches.0 ? 1.0 : -1.0
        let y: Float = matches.1 ? 1.0 : -1.0
        let z: Float = matches.2 ? 1.0 : -1.0
        
        return CoordinateConverter(
            flipP: SIMD3<Float>(x, y, z),
            flipQ: SIMD3<Float>(y * z, x * z, x * y),
            flipSh: [
                y,          // 0
                z,          // 1
                x,          // 2
                x * y,      // 3
                y * z,      // 4
                1.0,        // 5
                x * z,      // 6
                1.0,        // 7
                y,          // 8
                x * y * z,  // 9
                y,          // 10
                z,          // 11
                x,          // 12
                z,          // 13
                x,          // 14
                x * y,      // 15
                y * z,      // 16
                x * y,      // 17
                y * z,      // 18
                1.0,        // 19
                x * z,      // 20
                1.0,        // 21
                x * z,      // 22
                y           // 23
            ]
        )
    }
}

// MARK: - Gaussian Cloud

/// A point cloud composed of Gaussians. Each gaussian is represented by:
///   - xyz position
///   - xyz scales (on log scale, compute exp(x) to get scale factor)
///   - xyzw quaternion
///   - alpha (before sigmoid activation, compute sigmoid(a) to get alpha value between 0 and 1)
///   - rgb color (as SH DC component, compute 0.5 + 0.282095 * x to get color value between 0 and 1)
///   - 0 to 45 spherical harmonics coefficients
public struct GaussianCloud {
    /// Total number of points (gaussians) in this splat
    public var numPoints: Int32 = 0
    
    /// Degree of spherical harmonics for this splat
    public var shDegree: Int32 = 0
    
    /// Whether the gaussians should be rendered in antialiased mode (mip splatting)
    public var antialiased: Bool = false
    
    /// Positions: [x0, y0, z0, x1, y1, z1, ...]
    public var positions: [Float] = []
    
    /// Scales: [sx0, sy0, sz0, sx1, sy1, sz1, ...] (log scale)
    public var scales: [Float] = []
    
    /// Rotations: [x0, y0, z0, w0, x1, y1, z1, w1, ...]
    public var rotations: [Float] = []
    
    /// Alphas: [a0, a1, a2, ...] (before sigmoid)
    public var alphas: [Float] = []
    
    /// Colors: [r0, g0, b0, r1, g1, b1, ...] (SH DC component)
    public var colors: [Float] = []
    
    /// Spherical harmonics coefficients. The number of coefficients per point depends on shDegree:
    ///   0 -> 0
    ///   1 -> 9   (3 coeffs x 3 channels)
    ///   2 -> 24  (8 coeffs x 3 channels)
    ///   3 -> 45  (15 coeffs x 3 channels)
    /// The color channel is the inner (fastest varying) axis, and the coefficient is the outer
    /// (slower varying) axis, i.e. for degree 1, the order of the 9 values is:
    ///   sh1n1_r, sh1n1_g, sh1n1_b, sh10_r, sh10_g, sh10_b, sh1p1_r, sh1p1_g, sh1p1_b
    public var sh: [Float] = []
    
    public init() {}
    
    /// Convert between two coordinate systems, for example from RDF (ply format) to RUB (used by spz).
    /// This is performed in-place.
    public mutating func convertCoordinates(from: CoordinateSystem, to: CoordinateSystem) {
        if numPoints == 0 {
            return
        }
        let c = CoordinateConverter.coordinateConverter(from: from, to: to)
        
        // Convert positions
        for i in stride(from: 0, to: positions.count, by: 3) {
            positions[i + 0] *= c.flipP.x
            positions[i + 1] *= c.flipP.y
            positions[i + 2] *= c.flipP.z
        }
        
        // Convert rotations
        for i in stride(from: 0, to: rotations.count, by: 4) {
            rotations[i + 0] *= c.flipQ.x
            rotations[i + 1] *= c.flipQ.y
            rotations[i + 2] *= c.flipQ.z
            // Don't modify rotations[i + 3] (w component)
        }
        
        // Convert spherical harmonics
        let numCoeffs = sh.count / 3
        if numCoeffs > 0 && numPoints > 0 {
            let numCoeffsPerPoint = numCoeffs / Int(numPoints)
            if numCoeffsPerPoint > 0 {
                var idx = 0
                for _ in stride(from: 0, to: numCoeffs, by: numCoeffsPerPoint) {
                    for j in 0..<numCoeffsPerPoint {
                        let flip = c.flipSh[j]
                        sh[idx + 0] *= flip
                        sh[idx + 1] *= flip
                        sh[idx + 2] *= flip
                        idx += 3
                    }
                }
            }
        }
    }
    
    /// Rotates the GaussianCloud by 180 degrees about the x axis (converts from RUB to RDF coordinates
    /// and vice versa. This is performed in-place.
    public mutating func rotate180DegAboutX() {
        convertCoordinates(from: .rub, to: .rdf)
    }
    
    public func medianVolume() -> Float {
        if numPoints == 0 {
            return 0.01
        }
        var scaleSums: [Float] = []
        for i in stride(from: 0, to: scales.count, by: 3) {
            let sum = scales[i] + scales[i + 1] + scales[i + 2]
            scaleSums.append(sum)
        }
        scaleSums.sort()
        let median = scaleSums[scaleSums.count / 2]
        return (Float.pi * 4 / 3) * exp(median)
    }
}

// MARK: - Pack Options

public struct PackOptions {
    public var version: UInt32 = 4
    public var from: CoordinateSystem = .unspecified
    public var sh1Bits: UInt8 = 5
    public var shRestBits: UInt8 = 4
    
    public init(
        version: UInt32 = 4,
        from: CoordinateSystem = .unspecified,
        sh1Bits: UInt8 = 5,
        shRestBits: UInt8 = 4
    ) {
        self.version = version
        self.from = from
        self.sh1Bits = sh1Bits
        self.shRestBits = shRestBits
    }
}

// MARK: - Unpack Options

public struct UnpackOptions {
    public var to: CoordinateSystem = .unspecified
    
    public init(to: CoordinateSystem = .unspecified) {
        self.to = to
    }
}

// MARK: - Packed Structures

struct PackedGaussiansHeader {
    var magic: UInt32 = 0x5053474e  // NGSP = Niantic gaussian splat
    var version: UInt32 = 0
    var numPoints: UInt32 = 0
    var shDegree: UInt8 = 0
    var fractionalBits: UInt8 = 0
    var flags: UInt8 = 0
    var reserved: UInt8 = 0  // Legacy 16-byte header field
}

struct NgspFileHeader {
    var magic: UInt32 = 0x5053474e  // NGSP
    var version: UInt32 = 4
    var numPoints: UInt32 = 0
    var shDegree: UInt8 = 0
    var fractionalBits: UInt8 = 0
    var flags: UInt8 = 0
    var numStreams: UInt8 = 0
    var tocByteOffset: UInt32 = 0
    var reserved: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

struct PackedGaussians {
    var version: UInt32 = 4
    var numPoints: Int32 = 0
    var shDegree: Int32 = 0
    var fractionalBits: Int32 = 0
    var antialiased: Bool = false
    var usesQuaternionSmallestThree: Bool = true
    
    var positions: [UInt8] = []
    var scales: [UInt8] = []
    var rotations: [UInt8] = []
    var alphas: [UInt8] = []
    var colors: [UInt8] = []
    var sh: [UInt8] = []
    
    func usesFloat16() -> Bool {
        return positions.count == numPoints * 3 * 2
    }
}

struct UnpackedGaussian {
    var position: SIMD3<Float>
    var rotation: SIMD4<Float>  // x, y, z, w
    var scale: SIMD3<Float>      // std::log(scale)
    var color: SIMD3<Float>       // rgb sh0 encoding
    var alpha: Float              // inverse logistic
    var shR: [Float] = Array(repeating: 0, count: 15)
    var shG: [Float] = Array(repeating: 0, count: 15)
    var shB: [Float] = Array(repeating: 0, count: 15)
}

struct PackedGaussian {
    var position: [UInt8] = Array(repeating: 0, count: 9)
    var rotation: [UInt8] = Array(repeating: 0, count: 4)
    var scale: [UInt8] = Array(repeating: 0, count: 3)
    var color: [UInt8] = Array(repeating: 0, count: 3)
    var alpha: UInt8 = 0
    var shR: [UInt8] = Array(repeating: 0, count: 15)
    var shG: [UInt8] = Array(repeating: 0, count: 15)
    var shB: [UInt8] = Array(repeating: 0, count: 15)
}

