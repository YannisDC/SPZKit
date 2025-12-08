import SceneKit
import Foundation

struct PlyGeometry {
    var vertices: [SCNVector3]
    var colors: [SCNVector3] // Holds RGB as SCNVector3
    var normals: [SCNVector3]
}

struct PlyProperty {
    let name: String
    let type: String // "float", "double", "uchar", etc.
    let index: Int
}

struct PlyHeader {
    let format: String // "ascii" or "binary_little_endian" or "binary_big_endian"
    let vertexCount: Int
    let properties: [PlyProperty]
    let headerEndIndex: Int
}

class PlyLoader {
    
    /// Parses a PLY file from a local file and returns a PlyGeometry
    /// Supports both ASCII and binary formats
    /// - Parameter filename: File name (without extension)
    /// - Returns: PlyGeometry or nil
    static func loadGeometryFromPly(named filename: String) -> PlyGeometry? {
        guard let url = Bundle.main.url(forResource: filename, withExtension: "ply") else {
            print("File not found: \(filename).ply")
            return nil
        }
        return loadGeometryFromPly(url: url)
    }
    
    /// Parses a PLY file from a URL and returns a PlyGeometry
    /// Supports both ASCII and binary formats
    /// - Parameter url: URL to the PLY file
    /// - Returns: PlyGeometry or nil
    static func loadGeometryFromPly(url: URL) -> PlyGeometry? {
        do {
            let fileData = try Data(contentsOf: url)
            
            // First, parse the header to determine format
            guard let header = parseHeader(from: fileData) else {
                print("Failed to parse PLY header")
                return nil
            }
            
            // Parse based on format
            if header.format == "ascii" {
                return parseASCIIPLY(from: fileData, header: header)
            } else if header.format.contains("binary") {
                return parseBinaryPLY(from: fileData, header: header)
            } else {
                print("Unsupported PLY format: \(header.format)")
                return nil
            }
        } catch {
            print("Failed to read PLY file: \(error.localizedDescription)")
            return nil
        }
    }
    
    /// Parses the PLY header to extract format and property information
    private static func parseHeader(from data: Data) -> PlyHeader? {
        // First, find "end_header" in the raw bytes to determine header size
        let endHeaderPattern = "end_header".data(using: .utf8) ?? Data()
        var headerEndIndex: Int = 0
        var found = false
        
        // Search for "end_header" pattern
        for i in 0..<(data.count - endHeaderPattern.count) {
            let slice = data.subdata(in: i..<min(i + endHeaderPattern.count, data.count))
            if slice == endHeaderPattern {
                // Found "end_header", now find where it ends (after newline)
                var endPos = i + endHeaderPattern.count
                // Skip whitespace and find newline
                while endPos < data.count {
                    let byte = data[endPos]
                    if byte == 0x0A { // \n
                        headerEndIndex = endPos + 1
                        found = true
                        break
                    } else if byte == 0x0D { // \r
                        endPos += 1
                        if endPos < data.count && data[endPos] == 0x0A { // \r\n
                            headerEndIndex = endPos + 1
                        } else {
                            headerEndIndex = endPos
                        }
                        found = true
                        break
                    } else if byte == 0x20 || byte == 0x09 { // space or tab
                        endPos += 1
                    } else {
                        // No newline found, just use the position after "end_header"
                        headerEndIndex = endPos
                        found = true
                        break
                    }
                }
                if !found && endPos >= data.count {
                    headerEndIndex = data.count
                    found = true
                }
                if found { break }
            }
        }
        
        guard found && headerEndIndex > 0 && headerEndIndex <= data.count else {
            print("Could not find end_header in PLY file")
            return nil
        }
        
        // Extract only the header portion as text
        let headerData = data.subdata(in: 0..<headerEndIndex)
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            print("Could not decode PLY header as UTF-8")
            return nil
        }
        
        let lines = headerString.components(separatedBy: .newlines)
        var format: String = "ascii"
        var vertexCount: Int = 0
        var properties: [PlyProperty] = []
        var isInVertexElement = false
        var propertyIndex = 0
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            
            if trimmed.hasPrefix("format") {
                let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
                if parts.count >= 2 {
                    format = parts[1]
                }
            } else if trimmed.hasPrefix("element vertex") {
                let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
                if parts.count >= 3, let count = Int(parts[2]) {
                    vertexCount = count
                    isInVertexElement = true
                    propertyIndex = 0
                }
            } else if trimmed.hasPrefix("property") && isInVertexElement {
                let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
                if parts.count >= 3 {
                    let type = parts[1]
                    let name = parts[2]
                    properties.append(PlyProperty(name: name, type: type, index: propertyIndex))
                    propertyIndex += 1
                }
            } else if trimmed.hasPrefix("element") && !trimmed.hasPrefix("element vertex") {
                isInVertexElement = false
            } else if trimmed == "end_header" {
                break
            }
        }
        
        return PlyHeader(format: format, vertexCount: vertexCount, properties: properties, headerEndIndex: headerEndIndex)
    }
    
    /// Parses ASCII format PLY file
    private static func parseASCIIPLY(from data: Data, header: PlyHeader) -> PlyGeometry? {
        guard let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        
        let lines = text.components(separatedBy: .newlines)
        var vertices: [SCNVector3] = []
        var colors: [SCNVector3] = []
        var normals: [SCNVector3] = []
        
        // Find where data starts (after end_header)
        var dataStartIndex = 0
        for (index, line) in lines.enumerated() {
            if line.trimmingCharacters(in: .whitespacesAndNewlines) == "end_header" {
                dataStartIndex = index + 1
                break
            }
        }
        
        // Find indices for x, y, z, nx, ny, nz, red, green, blue
        let xIndex = header.properties.firstIndex(where: { $0.name == "x" }) ?? -1
        let yIndex = header.properties.firstIndex(where: { $0.name == "y" }) ?? -1
        let zIndex = header.properties.firstIndex(where: { $0.name == "z" }) ?? -1
        let nxIndex = header.properties.firstIndex(where: { $0.name == "nx" }) ?? -1
        let nyIndex = header.properties.firstIndex(where: { $0.name == "ny" }) ?? -1
        let nzIndex = header.properties.firstIndex(where: { $0.name == "nz" }) ?? -1
        let redIndex = header.properties.firstIndex(where: { $0.name == "red" }) ?? -1
        let greenIndex = header.properties.firstIndex(where: { $0.name == "green" }) ?? -1
        let blueIndex = header.properties.firstIndex(where: { $0.name == "blue" }) ?? -1
        let fdc0Index = header.properties.firstIndex(where: { $0.name == "f_dc_0" }) ?? -1
        let fdc1Index = header.properties.firstIndex(where: { $0.name == "f_dc_1" }) ?? -1
        let fdc2Index = header.properties.firstIndex(where: { $0.name == "f_dc_2" }) ?? -1
        
        let hasColors = redIndex >= 0 && greenIndex >= 0 && blueIndex >= 0
        let hasSphericalHarmonics = fdc0Index >= 0 && fdc1Index >= 0 && fdc2Index >= 0
        let hasNormals = nxIndex >= 0 && nyIndex >= 0 && nzIndex >= 0
        
        // Parse vertex data
        for i in dataStartIndex..<min(dataStartIndex + header.vertexCount, lines.count) {
            let line = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            
            let components = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard components.count >= header.properties.count else { continue }
            
            // Parse position
            if xIndex >= 0 && yIndex >= 0 && zIndex >= 0 {
                if let x = parseValue(components[xIndex], type: header.properties[xIndex].type),
                   let y = parseValue(components[yIndex], type: header.properties[yIndex].type),
                   let z = parseValue(components[zIndex], type: header.properties[zIndex].type) {
                    vertices.append(SCNVector3(x, y, z))
                }
            }
            
            // Parse normals
            if hasNormals {
                if let nx = parseValue(components[nxIndex], type: header.properties[nxIndex].type),
                   let ny = parseValue(components[nyIndex], type: header.properties[nyIndex].type),
                   let nz = parseValue(components[nzIndex], type: header.properties[nzIndex].type) {
                    normals.append(SCNVector3(nx, ny, nz))
                } else {
                    normals.append(SCNVector3(0, 0, 1)) // Default normal
                }
            } else {
                normals.append(SCNVector3(0, 0, 1)) // Default normal
            }
            
            // Parse colors
            if hasColors {
                if let red = parseColorValue(components[redIndex], type: header.properties[redIndex].type),
                   let green = parseColorValue(components[greenIndex], type: header.properties[greenIndex].type),
                   let blue = parseColorValue(components[blueIndex], type: header.properties[blueIndex].type) {
                    colors.append(SCNVector3(red, green, blue))
                } else {
                    colors.append(SCNVector3(0.8, 0.8, 0.8)) // Default gray color
                }
            } else if hasSphericalHarmonics {
                // Use spherical harmonics coefficients to derive colors (Gaussian Splatting format)
                if let sh0 = parseValue(components[fdc0Index], type: header.properties[fdc0Index].type),
                   let sh1 = parseValue(components[fdc1Index], type: header.properties[fdc1Index].type),
                   let sh2 = parseValue(components[fdc2Index], type: header.properties[fdc2Index].type) {
                    
                    // Convert spherical harmonics DC coefficients to RGB
                    func sigmoid(_ x: Float) -> Float {
                        return 1.0 / (1.0 + exp(-x))
                    }
                    
                    // Apply sigmoid activation to get colors in 0-1 range
                    let r = sigmoid(sh0)
                    let g = sigmoid(sh1)
                    let b = sigmoid(sh2)
                    
                    colors.append(SCNVector3(r, g, b))
                } else {
                    colors.append(SCNVector3(0.8, 0.8, 0.8)) // Default gray color
                }
            } else {
                // Generate color from position for visual interest
                let vertex = vertices.last ?? SCNVector3(0, 0, 0)
                // Use position to create colorful gradient
                let r = (sin(vertex.x * 2.0) * 0.5 + 0.5) * 0.8 + 0.2
                let g = (sin(vertex.y * 2.0) * 0.5 + 0.5) * 0.8 + 0.2
                let b = (sin(vertex.z * 2.0) * 0.5 + 0.5) * 0.8 + 0.2
                colors.append(SCNVector3(r, g, b))
            }
        }
        
        return PlyGeometry(vertices: vertices, colors: colors, normals: normals)
    }
    
    /// Parses binary format PLY file
    private static func parseBinaryPLY(from data: Data, header: PlyHeader) -> PlyGeometry? {
        var vertices: [SCNVector3] = []
        var colors: [SCNVector3] = []
        var normals: [SCNVector3] = []
        
        // Find indices for properties
        let xIndex = header.properties.firstIndex(where: { $0.name == "x" }) ?? -1
        let yIndex = header.properties.firstIndex(where: { $0.name == "y" }) ?? -1
        let zIndex = header.properties.firstIndex(where: { $0.name == "z" }) ?? -1
        let nxIndex = header.properties.firstIndex(where: { $0.name == "nx" }) ?? -1
        let nyIndex = header.properties.firstIndex(where: { $0.name == "ny" }) ?? -1
        let nzIndex = header.properties.firstIndex(where: { $0.name == "nz" }) ?? -1
        let redIndex = header.properties.firstIndex(where: { $0.name == "red" }) ?? -1
        let greenIndex = header.properties.firstIndex(where: { $0.name == "green" }) ?? -1
        let blueIndex = header.properties.firstIndex(where: { $0.name == "blue" }) ?? -1
        let fdc0Index = header.properties.firstIndex(where: { $0.name == "f_dc_0" }) ?? -1
        let fdc1Index = header.properties.firstIndex(where: { $0.name == "f_dc_1" }) ?? -1
        let fdc2Index = header.properties.firstIndex(where: { $0.name == "f_dc_2" }) ?? -1
        
        let hasColors = redIndex >= 0 && greenIndex >= 0 && blueIndex >= 0
        let hasSphericalHarmonics = fdc0Index >= 0 && fdc1Index >= 0 && fdc2Index >= 0
        let hasNormals = nxIndex >= 0 && nyIndex >= 0 && nzIndex >= 0
        
        // Calculate property sizes and offsets
        var propertySizes: [Int] = []
        var propertyOffsets: [Int] = []
        var currentOffset = 0
        
        for prop in header.properties {
            let size = sizeForType(prop.type)
            propertySizes.append(size)
            propertyOffsets.append(currentOffset)
            currentOffset += size
        }
        
        let vertexSize = currentOffset
        let isLittleEndian = header.format.contains("little")
        
        // Start reading from after the header
        var offset = header.headerEndIndex
        
        for _ in 0..<header.vertexCount {
            guard offset + vertexSize <= data.count else { break }
            
            // Parse position
            if xIndex >= 0 && yIndex >= 0 && zIndex >= 0 {
                let x = readFloat(from: data, at: offset + propertyOffsets[xIndex], type: header.properties[xIndex].type, littleEndian: isLittleEndian)
                let y = readFloat(from: data, at: offset + propertyOffsets[yIndex], type: header.properties[yIndex].type, littleEndian: isLittleEndian)
                let z = readFloat(from: data, at: offset + propertyOffsets[zIndex], type: header.properties[zIndex].type, littleEndian: isLittleEndian)
                vertices.append(SCNVector3(x, y, z))
            }
            
            // Parse normals
            if hasNormals {
                let nx = readFloat(from: data, at: offset + propertyOffsets[nxIndex], type: header.properties[nxIndex].type, littleEndian: isLittleEndian)
                let ny = readFloat(from: data, at: offset + propertyOffsets[nyIndex], type: header.properties[nyIndex].type, littleEndian: isLittleEndian)
                let nz = readFloat(from: data, at: offset + propertyOffsets[nzIndex], type: header.properties[nzIndex].type, littleEndian: isLittleEndian)
                normals.append(SCNVector3(nx, ny, nz))
            } else {
                normals.append(SCNVector3(0, 0, 1)) // Default normal
            }
            
            // Parse colors
            if hasColors {
                let red = readColorValue(from: data, at: offset + propertyOffsets[redIndex], type: header.properties[redIndex].type, littleEndian: isLittleEndian)
                let green = readColorValue(from: data, at: offset + propertyOffsets[greenIndex], type: header.properties[greenIndex].type, littleEndian: isLittleEndian)
                let blue = readColorValue(from: data, at: offset + propertyOffsets[blueIndex], type: header.properties[blueIndex].type, littleEndian: isLittleEndian)
                colors.append(SCNVector3(red, green, blue))
            } else if hasSphericalHarmonics {
                // Use spherical harmonics coefficients to derive colors (Gaussian Splatting format)
                let sh0 = readFloat(from: data, at: offset + propertyOffsets[fdc0Index], type: header.properties[fdc0Index].type, littleEndian: isLittleEndian)
                let sh1 = readFloat(from: data, at: offset + propertyOffsets[fdc1Index], type: header.properties[fdc1Index].type, littleEndian: isLittleEndian)
                let sh2 = readFloat(from: data, at: offset + propertyOffsets[fdc2Index], type: header.properties[fdc2Index].type, littleEndian: isLittleEndian)
                
                // Convert spherical harmonics DC coefficients to RGB
                // In Gaussian Splatting, f_dc_0, f_dc_1, f_dc_2 map to R, G, B after sigmoid
                func sigmoid(_ x: Float) -> Float {
                    return 1.0 / (1.0 + exp(-x))
                }
                
                // Apply sigmoid activation to get colors in 0-1 range
                let r = sigmoid(sh0)
                let g = sigmoid(sh1)
                let b = sigmoid(sh2)
                
                colors.append(SCNVector3(r, g, b))
            } else {
                // Generate color from position for visual interest
                let vertex = vertices.last ?? SCNVector3(0, 0, 0)
                // Use position to create colorful gradient
                let r = (sin(vertex.x * 2.0) * 0.5 + 0.5) * 0.8 + 0.2
                let g = (sin(vertex.y * 2.0) * 0.5 + 0.5) * 0.8 + 0.2
                let b = (sin(vertex.z * 2.0) * 0.5 + 0.5) * 0.8 + 0.2
                colors.append(SCNVector3(r, g, b))
            }
            
            offset += vertexSize
        }
        
        return PlyGeometry(vertices: vertices, colors: colors, normals: normals)
    }
    
    /// Helper to get size in bytes for a property type
    private static func sizeForType(_ type: String) -> Int {
        switch type {
        case "char", "uchar", "int8", "uint8":
            return 1
        case "short", "ushort", "int16", "uint16":
            return 2
        case "int", "uint", "float", "int32", "uint32":
            return 4
        case "double", "int64", "uint64":
            return 8
        default:
            return 4 // Default to float size
        }
    }
    
    /// Helper to parse a value from string based on type
    private static func parseValue(_ string: String, type: String) -> Float? {
        switch type {
        case "float", "double":
            return Float(string)
        case "char", "int8":
            if let val = Int8(string) {
                return Float(val)
            }
            return nil
        case "uchar", "uint8":
            if let val = UInt8(string) {
                return Float(val)
            }
            return nil
        case "short", "int16":
            if let val = Int16(string) {
                return Float(val)
            }
            return nil
        case "ushort", "uint16":
            if let val = UInt16(string) {
                return Float(val)
            }
            return nil
        case "int", "int32":
            if let val = Int32(string) {
                return Float(val)
            }
            return nil
        case "uint", "uint32":
            if let val = UInt32(string) {
                return Float(val)
            }
            return nil
        default:
            return Float(string)
        }
    }
    
    /// Helper to parse a color value (normalized to 0-1)
    private static func parseColorValue(_ string: String, type: String) -> Float? {
        switch type {
        case "uchar", "uint8":
            if let val = UInt8(string) {
                return Float(val) / 255.0
            }
            return nil
        case "float", "double":
            if let val = Float(string) {
                // If value is > 1, assume it's 0-255 range, otherwise assume 0-1
                return val > 1.0 ? val / 255.0 : val
            }
            return nil
        default:
            return parseValue(string, type: type)
        }
    }
    
    /// Helper to read a float value from binary data
    private static func readFloat(from data: Data, at offset: Int, type: String, littleEndian: Bool) -> Float {
        let size = sizeForType(type)
        guard offset + size <= data.count else { return 0.0 }
        
        // Copy bytes to aligned buffer to avoid alignment issues
        let bytes = data.subdata(in: offset..<(offset + size))
        
        switch type {
        case "float":
            // Copy to aligned buffer
            var raw: UInt32 = 0
            withUnsafeMutableBytes(of: &raw) { dest in
                bytes.copyBytes(to: dest)
            }
            // Handle endianness if needed
            if !littleEndian {
                // File is big-endian, swap bytes
                raw = raw.byteSwapped
            }
            return Float(bitPattern: raw)
        case "double":
            // Copy to aligned buffer
            var raw: UInt64 = 0
            withUnsafeMutableBytes(of: &raw) { dest in
                bytes.copyBytes(to: dest)
            }
            // Handle endianness if needed
            if !littleEndian {
                // File is big-endian, swap bytes
                raw = raw.byteSwapped
            }
            return Float(Double(bitPattern: raw))
        case "char", "int8":
            let value = Int8(bitPattern: bytes[0])
            return Float(value)
        case "uchar", "uint8":
            let value = bytes[0]
            return Float(value)
        case "short", "int16":
            var raw: Int16 = 0
            withUnsafeMutableBytes(of: &raw) { dest in
                bytes.copyBytes(to: dest)
            }
            // Swap bytes if file endianness doesn't match system endianness
            let systemIsLittleEndian = Int16(1).littleEndian == 1
            let value = (littleEndian == systemIsLittleEndian) ? raw : raw.byteSwapped
            return Float(value)
        case "ushort", "uint16":
            var raw: UInt16 = 0
            withUnsafeMutableBytes(of: &raw) { dest in
                bytes.copyBytes(to: dest)
            }
            let systemIsLittleEndian = UInt16(1).littleEndian == 1
            let value = (littleEndian == systemIsLittleEndian) ? raw : raw.byteSwapped
            return Float(value)
        case "int", "int32":
            var raw: Int32 = 0
            withUnsafeMutableBytes(of: &raw) { dest in
                bytes.copyBytes(to: dest)
            }
            let systemIsLittleEndian = Int32(1).littleEndian == 1
            let value = (littleEndian == systemIsLittleEndian) ? raw : raw.byteSwapped
            return Float(value)
        case "uint", "uint32":
            var raw: UInt32 = 0
            withUnsafeMutableBytes(of: &raw) { dest in
                bytes.copyBytes(to: dest)
            }
            let systemIsLittleEndian = UInt32(1).littleEndian == 1
            let value = (littleEndian == systemIsLittleEndian) ? raw : raw.byteSwapped
            return Float(value)
        default:
            return 0.0
        }
    }
    
    /// Helper to read a color value from binary data (normalized to 0-1)
    private static func readColorValue(from data: Data, at offset: Int, type: String, littleEndian: Bool) -> Float {
        switch type {
        case "uchar", "uint8":
            let value = data[offset]
            return Float(value) / 255.0
        case "float", "double":
            let value = readFloat(from: data, at: offset, type: type, littleEndian: littleEndian)
            // If value is > 1, assume it's 0-255 range, otherwise assume 0-1
            return value > 1.0 ? value / 255.0 : value
        default:
            let value = readFloat(from: data, at: offset, type: type, littleEndian: littleEndian)
            return value / 255.0 // Assume needs normalization
        }
    }
    
    /// Converts PlyGeometry to SceneKit's SCNGeometry
    /// - Parameter ply: The PlyGeometry object to convert
    /// - Returns: An SCNGeometry object
    static func buildSCNGeometry(from ply: PlyGeometry) -> SCNGeometry {
        // Vertex positions
        let vertexSource = SCNGeometrySource(vertices: ply.vertices)
        
        // Colors
        var colorData = [Float]()
        for color in ply.colors {
            colorData.append(color.x)
            colorData.append(color.y)
            colorData.append(color.z)
        }
        let colorBytes = colorData.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSource = SCNGeometrySource(data: colorBytes,
                                            semantic: .color,
                                            vectorCount: ply.colors.count,
                                            usesFloatComponents: true,
                                            componentsPerVector: 3,
                                            bytesPerComponent: MemoryLayout<Float>.size,
                                            dataOffset: 0,
                                            dataStride: MemoryLayout<Float>.size * 3)
        
        // Normals
        var normalData = [Float]()
        for normal in ply.normals {
            normalData.append(normal.x)
            normalData.append(normal.y)
            normalData.append(normal.z)
        }
        let normalBytes = normalData.withUnsafeBufferPointer { Data(buffer: $0) }
        let normalSource = SCNGeometrySource(data: normalBytes,
                                             semantic: .normal,
                                             vectorCount: ply.normals.count,
                                             usesFloatComponents: true,
                                             componentsPerVector: 3,
                                             bytesPerComponent: MemoryLayout<Float>.size,
                                             dataOffset: 0,
                                             dataStride: MemoryLayout<Float>.size * 3)
        
        // Generate indices (create an index corresponding to each point)
        var indices: [UInt32] = []
        for i in 0..<ply.vertices.count {
            indices.append(UInt32(i))
        }
        
        // Create index data
        let indexData = Data(bytes: indices, count: indices.count * MemoryLayout<UInt32>.size)
        let geometryElement = SCNGeometryElement(data: indexData,
                                                 primitiveType: .point,
                                                 primitiveCount: indices.count,
                                                 bytesPerIndex: MemoryLayout<UInt32>.size)
        
        // Create geometry
        let geometry = SCNGeometry(sources: [vertexSource, colorSource, normalSource], elements: [geometryElement])
        
        // Set material to use vertex colors
        let material = SCNMaterial()
        // Set lighting model to constant so vertex colors show through clearly
        material.lightingModel = .constant
        // Use white diffuse so vertex colors are multiplied correctly
        material.diffuse.contents = UIColor.white
        material.isDoubleSided = true
        // For point clouds, we want vertex colors to be visible
        material.emission.contents = UIColor.black // No emission, use vertex colors
        geometry.materials = [material]
        
        return geometry
    }
}
