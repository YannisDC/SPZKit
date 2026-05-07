import Foundation
import simd

// MARK: - Type Aliases

typealias Vec3f = SIMD3<Float>
typealias Quat4f = SIMD4<Float>
typealias Half = UInt16

// MARK: - Half Precision Helpers

func halfToFloat(_ h: Half) -> Float {
    let sgn = (h >> 15) & 0x1
    let exponent = (h >> 10) & 0x1f
    let mantissa = h & 0x3ff
    
    let signMul: Float = sgn == 1 ? -1.0 : 1.0
    
    if exponent == 0 {
        // Subnormal numbers
        return signMul * pow(2.0, -14.0) * Float(mantissa) / 1024.0
    }
    
    if exponent == 31 {
        // Infinity or NaN
        return mantissa != 0 ? Float.nan : signMul * Float.infinity
    }
    
    // Non-zero exponent implies 1 in the mantissa decimal
    return signMul * pow(2.0, Float(exponent) - 15.0) * (1.0 + Float(mantissa) / 1024.0)
}

func floatToHalf(_ f: Float) -> Half {
    let f32 = f.bitPattern
    let sign = (f32 >> 31) & 0x01
    let exponent = (f32 >> 23) & 0xff
    let mantissa = f32 & 0x7fffff
    
    // Handle inf and nan from float
    if exponent == 0xFF {
        if mantissa == 0 {
            return (UInt16(sign) << 15) | 0x7C00  // Inf
        }
        return (UInt16(sign) << 15) | 0x7C01  // NaN
    }
    
    // If the exponent is greater than the range of half, return +/- Inf
    let centeredExp = Int32(exponent) - 127
    if centeredExp > 15 {
        return (UInt16(sign) << 15) | 0x7C00
    }
    
    // Normal numbers. centeredExp = [-15, 15]
    if centeredExp > -15 {
        return (UInt16(sign) << 15) | (UInt16(centeredExp + 15) << 10) | UInt16(mantissa >> 13)
    }
    
    // Subnormal numbers
    let fullMantissa = 0x800000 | mantissa
    let shift = -(centeredExp + 14)  // Shift is in [-1 to -113]
    let newMantissa = fullMantissa >> shift
    return (UInt16(sign) << 15) | UInt16(newMantissa >> 13)
}

// MARK: - Vector Helpers

func norm(_ a: Vec3f) -> Float {
    return sqrt(squaredNorm(a))
}

func squaredNorm(_ v: Vec3f) -> Float {
    return dot(v, v)
}

func dot(_ a: Vec3f, _ b: Vec3f) -> Float {
    return a.x * b.x + a.y * b.y + a.z * b.z
}

func normalized(_ v: Vec3f) -> Vec3f {
    let n = norm(v)
    return Vec3f(v.x / n, v.y / n, v.z / n)
}

// MARK: - Quaternion Helpers

func norm(_ q: Quat4f) -> Float {
    return sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
}

func normalized(_ v: Quat4f) -> Quat4f {
    let n = norm(v)
    return Quat4f(v.x / n, v.y / n, v.z / n, v.w / n)
}

func quat4f(_ data: [Float]) -> Quat4f {
    return Quat4f(data[0], data[1], data[2], data[3])
}

func times(_ q: Quat4f, _ p: Vec3f) -> Vec3f {
    let w = q.w
    let x = q.x
    let y = q.y
    let z = q.z
    let vx = p.x
    let vy = p.y
    let vz = p.z
    
    let x2 = x + x
    let y2 = y + y
    let z2 = z + z
    let wx2 = w * x2
    let wy2 = w * y2
    let wz2 = w * z2
    let xx2 = x * x2
    let xy2 = x * y2
    let xz2 = x * z2
    let yy2 = y * y2
    let yz2 = y * z2
    let zz2 = z * z2
    
    return Vec3f(
        vx * (1.0 - (yy2 + zz2)) + vy * (xy2 - wz2) + vz * (xz2 + wy2),
        vx * (xy2 + wz2) + vy * (1.0 - (xx2 + zz2)) + vz * (yz2 - wx2),
        vx * (xz2 - wy2) + vy * (yz2 + wx2) + vz * (1.0 - (xx2 + yy2))
    )
}

func times(_ a: Quat4f, _ b: Quat4f) -> Quat4f {
    let w = a.w
    let x = a.x
    let y = a.y
    let z = a.z
    let qw = b.w
    let qx = b.x
    let qy = b.y
    let qz = b.z
    
    return normalized(Quat4f(
        w * qw - x * qx - y * qy - z * qz,
        w * qx + x * qw + y * qz - z * qy,
        w * qy - x * qz + y * qw + z * qx,
        w * qz + x * qy - y * qx + z * qw
    ))
}

func times(_ a: Quat4f, _ s: Float) -> Quat4f {
    return Quat4f(a.x * s, a.y * s, a.z * s, a.w * s)
}

func plus(_ a: Quat4f, _ b: Quat4f) -> Quat4f {
    return Quat4f(a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w)
}

func times(_ v: Vec3f, _ s: Float) -> Vec3f {
    return Vec3f(v.x * s, v.y * s, v.z * s)
}

func plus(_ a: Vec3f, _ b: Vec3f) -> Vec3f {
    return Vec3f(a.x + b.x, a.y + b.y, a.z + b.z)
}

func times(_ a: Vec3f, _ b: Vec3f) -> Vec3f {
    return Vec3f(a.x * b.x, a.y * b.y, a.z * b.z)
}

func axisAngleQuat(_ scaledAxis: Vec3f) -> Quat4f {
    let a0 = scaledAxis.x
    let a1 = scaledAxis.y
    let a2 = scaledAxis.z
    let thetaSquared = a0 * a0 + a1 * a1 + a2 * a2
    
    // For points not at the origin, the full conversion is numerically stable
    if thetaSquared > 0.0 {
        let theta = sqrt(thetaSquared)
        let halfTheta = theta * 0.5
        let k = sin(halfTheta) / theta
        return normalized(Quat4f(cos(halfTheta), a0 * k, a1 * k, a2 * k))
    }
    
    // If thetaSquared is 0, then we will get NaNs when dividing by theta.
    // By approximating with a Taylor series, and truncating at one term, the value will be computed correctly.
    let k: Float = 0.5
    return normalized(Quat4f(1.0, a0 * k, a1 * k, a2 * k))
}

// MARK: - Utility Functions

let colorScale: Float = 0.15
let sqrt1_2: Float = 0.707106781186547524401  // 1/sqrt(2)

func degreeForDim(_ dim: Int32) -> Int32 {
    if dim < 3 {
        return 0
    }
    if dim < 8 {
        return 1
    }
    if dim < 15 {
        return 2
    }
    if dim < 24 {
        return 3
    }
    return 4
}

func dimForDegree(_ degree: Int32) -> Int32 {
    switch degree {
    case 0:
        return 0
    case 1:
        return 3
    case 2:
        return 8
    case 3:
        return 15
    case 4:
        return 24
    default:
        print("[SPZ: ERROR] Unsupported SH degree: \(degree)")
        return 0
    }
}

func toUint8(_ x: Float) -> UInt8 {
    let clamped = max(0.0, min(255.0, round(x)))
    return UInt8(clamped)
}

func quantizeSH(_ x: Float, bucketSize: Int32) -> UInt8 {
    var q = Int(round(x * 128.0) + 128.0)
    q = (q + Int(bucketSize) / 2) / Int(bucketSize) * Int(bucketSize)
    let clamped = max(0, min(255, q))
    return UInt8(clamped)
}

func unquantizeSH(_ x: UInt8) -> Float {
    return (Float(x) - 128.0) / 128.0
}

func sigmoid(_ x: Float) -> Float {
    return 1 / (1 + exp(-x))
}

func invSigmoid(_ x: Float) -> Float {
    return log(x / (1.0 - x))
}

