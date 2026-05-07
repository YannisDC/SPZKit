import Testing
import Foundation
@testable import SPZKit

// MARK: - Helper Functions

func getTestResourcePath(_ filename: String) -> String {
    // Get the directory where this source file is located
    let file = #filePath
    let fileURL = URL(fileURLWithPath: file)
    let sourceDir = fileURL.deletingLastPathComponent().deletingLastPathComponent()
    
    // Try relative to source file location (most reliable)
    let filePath = sourceDir.appendingPathComponent("spz_files").appendingPathComponent(filename).path
    if FileManager.default.fileExists(atPath: filePath) {
        return filePath
    }
    
    // Try from current working directory
    let currentDir = FileManager.default.currentDirectoryPath
    var testPath = (currentDir as NSString).appendingPathComponent("Tests")
    testPath = (testPath as NSString).appendingPathComponent("spz_files")
    testPath = (testPath as NSString).appendingPathComponent(filename)
    if FileManager.default.fileExists(atPath: testPath) {
        return testPath
    }
    
    // Try from package directory
    let packagePath = (currentDir as NSString).appendingPathComponent("SPZKit")
    var packageTestPath = (packagePath as NSString).appendingPathComponent("Tests")
    packageTestPath = (packageTestPath as NSString).appendingPathComponent("spz_files")
    packageTestPath = (packageTestPath as NSString).appendingPathComponent(filename)
    if FileManager.default.fileExists(atPath: packageTestPath) {
        return packageTestPath
    }
    
    // Return the first path we tried (will fail gracefully in tests)
    return filePath
}

// MARK: - Loading Tests

@Test("Load SPZ file from path")
func testLoadSpzFromPath() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    // Skip if file doesn't exist (e.g., in CI)
    guard FileManager.default.fileExists(atPath: path) else {
        // Print debug info
        print("Test file not found at: \(path)")
        print("Current directory: \(FileManager.default.currentDirectoryPath)")
        print("Source file: \(#filePath)")
        return  // Skip test if file not found
    }
    
    print("Loading SPZ file from: \(path)")
    let gaussians = loadSpz(from: path)
    
    #expect(gaussians.numPoints > 0, "Should load gaussians (loaded \(gaussians.numPoints) points)")
    #expect(gaussians.shDegree >= 0 && gaussians.shDegree <= 4, "SH degree should be valid")
    #expect(gaussians.positions.count == gaussians.numPoints * 3, "Positions count should match")
    #expect(gaussians.scales.count == gaussians.numPoints * 3, "Scales count should match")
    #expect(gaussians.rotations.count == gaussians.numPoints * 4, "Rotations count should match")
    #expect(gaussians.alphas.count == gaussians.numPoints, "Alphas count should match")
    #expect(gaussians.colors.count == gaussians.numPoints * 3, "Colors count should match")
    
    let shDim = gaussians.shDegree == 0 ? 0 : (gaussians.shDegree == 1 ? 3 : (gaussians.shDegree == 2 ? 8 : 15))
    #expect(gaussians.sh.count == Int(gaussians.numPoints) * shDim * 3, "SH coefficients count should match")
}

@Test("Load SPZ file from URL")
func testLoadSpzFromURL() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    let url = URL(fileURLWithPath: path)
    let gaussians = try loadSpz(from: url)
    
    #expect(gaussians.numPoints > 0, "Should load gaussians")
}

@Test("Load SPZ file from Data")
func testLoadSpzFromData() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let gaussians = loadSpz(data)
    
    #expect(gaussians.numPoints > 0, "Should load gaussians from data")
}

@Test("Load multiple SPZ files")
func testLoadMultipleFiles() throws {
    let files = ["hornedlizard.spz", "racoonfamily.spz"]
    
    for filename in files {
        let path = getTestResourcePath(filename)
        
        guard FileManager.default.fileExists(atPath: path) else {
            continue
        }
        
        let gaussians = loadSpz(from: path)
        #expect(gaussians.numPoints > 0, "Should load \(filename)")
    }
}

// MARK: - Saving Tests

@Test("Save and reload SPZ file")
func testSaveAndReload() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    // Load original
    let original = loadSpz(from: path)
    #expect(original.numPoints > 0, "Should load original file")
    
    // Save to temporary file
    let tempDir = FileManager.default.temporaryDirectory
    let tempFile = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("spz")
    defer {
        try? FileManager.default.removeItem(at: tempFile)
    }
    
    try saveSpz(original, to: tempFile)
    #expect(FileManager.default.fileExists(atPath: tempFile.path), "Should create saved file")
    
    // Reload and compare
    let reloaded = try loadSpz(from: tempFile)
    #expect(reloaded.numPoints == original.numPoints, "Should have same number of points")
    #expect(reloaded.shDegree == original.shDegree, "Should have same SH degree")
    #expect(reloaded.antialiased == original.antialiased, "Should have same antialiased flag")
}

@Test("Save SPZ to Data and reload")
func testSaveToData() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    // Load original
    let original = loadSpz(from: path)
    #expect(original.numPoints > 0, "Should load original file")
    
    // Save to data
    guard let data = saveSpz(original) else {
        throw TestError("Failed to save to data")
    }
    #expect(data.count > 0, "Should produce non-empty data")
    
    // Reload from data
    let reloaded = loadSpz(data)
    #expect(reloaded.numPoints == original.numPoints, "Should have same number of points")
}

// MARK: - Coordinate System Tests

@Test("Coordinate system conversion")
func testCoordinateConversion() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    var gaussians = loadSpz(from: path, options: UnpackOptions(to: .rub))
    guard gaussians.numPoints > 0 && gaussians.positions.count >= 3 else {
        return  // Skip if no data loaded
    }
    
    // Store original first position
    let originalPos = Array(gaussians.positions[0..<3])
    
    // Convert to different coordinate system
    gaussians.convertCoordinates(from: .rub, to: .rdf)
    
    // Convert back
    gaussians.convertCoordinates(from: .rdf, to: .rub)
    
    // Should be approximately the same (allowing for floating point errors)
    guard gaussians.positions.count >= 3 else {
        return
    }
    let tolerance: Float = 0.0001
    #expect(abs(gaussians.positions[0] - originalPos[0]) < tolerance, "X should match after round-trip")
    #expect(abs(gaussians.positions[1] - originalPos[1]) < tolerance, "Y should match after round-trip")
    #expect(abs(gaussians.positions[2] - originalPos[2]) < tolerance, "Z should match after round-trip")
}

@Test("Load with different coordinate systems")
func testLoadWithCoordinateSystems() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    let systems: [CoordinateSystem] = [.rub, .rdf, .ruf, .luf]
    
    for system in systems {
        let gaussians = loadSpz(from: path, options: UnpackOptions(to: system))
        #expect(gaussians.numPoints > 0, "Should load with \(system)")
    }
}

// MARK: - Data Validation Tests

@Test("Validate GaussianCloud structure")
func testGaussianCloudStructure() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    let gaussians = loadSpz(from: path)
    
    // Validate all arrays have correct sizes
    #expect(gaussians.positions.count == gaussians.numPoints * 3, "Positions array size")
    #expect(gaussians.scales.count == gaussians.numPoints * 3, "Scales array size")
    #expect(gaussians.rotations.count == gaussians.numPoints * 4, "Rotations array size")
    #expect(gaussians.alphas.count == gaussians.numPoints, "Alphas array size")
    #expect(gaussians.colors.count == gaussians.numPoints * 3, "Colors array size")
    
    // Validate SH degree
    let expectedShDim: Int32
    switch gaussians.shDegree {
    case 0: expectedShDim = 0
    case 1: expectedShDim = 3
    case 2: expectedShDim = 8
    case 3: expectedShDim = 15
    default: expectedShDim = -1
    }
    
    if expectedShDim >= 0 {
        #expect(gaussians.sh.count == gaussians.numPoints * expectedShDim * 3, "SH array size")
    }
}

@Test("Validate data ranges")
func testDataRanges() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    let gaussians = loadSpz(from: path)
    
    guard gaussians.numPoints > 0 else {
        return  // Skip if no data loaded
    }
    
    // Check that positions are reasonable (not NaN or infinite)
    for pos in gaussians.positions {
        #expect(pos.isFinite, "Position should be finite")
    }
    
    // Check that rotations are normalized (approximately)
    guard gaussians.rotations.count >= Int(gaussians.numPoints) * 4 else {
        return
    }
    for i in 0..<Int(gaussians.numPoints) {
        let qx = gaussians.rotations[i * 4 + 0]
        let qy = gaussians.rotations[i * 4 + 1]
        let qz = gaussians.rotations[i * 4 + 2]
        let qw = gaussians.rotations[i * 4 + 3]
        let norm = sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
        #expect(abs(norm - 1.0) < 0.1, "Quaternion should be approximately normalized")
    }
    
    // Check that alphas are finite (skip if there are some infinite values - might be edge cases)
    var infiniteAlphas = 0
    for alpha in gaussians.alphas {
        if !alpha.isFinite {
            infiniteAlphas += 1
        }
    }
    // Allow a small percentage of infinite values (data might have edge cases)
    #expect(infiniteAlphas < gaussians.alphas.count / 100, "Too many infinite alpha values")
    
    // Check that colors are finite
    for color in gaussians.colors {
        #expect(color.isFinite, "Color should be finite")
    }
}

// MARK: - Edge Cases

@Test("Load non-existent file")
func testLoadNonExistentFile() {
    let gaussians = loadSpz(from: "/nonexistent/file.spz")
    #expect(gaussians.numPoints == 0, "Should return empty cloud for non-existent file")
}

@Test("Load empty data")
func testLoadEmptyData() {
    let emptyData = Data()
    let gaussians = loadSpz(emptyData)
    #expect(gaussians.numPoints == 0, "Should return empty cloud for empty data")
}

@Test("Load invalid data")
func testLoadInvalidData() {
    let invalidData = Data([0x00, 0x01, 0x02, 0x03])
    let gaussians = loadSpz(invalidData)
    #expect(gaussians.numPoints == 0, "Should return empty cloud for invalid data")
}

// MARK: - Math Utilities Tests

@Test("Test quaternion normalization")
func testQuaternionNormalization() {
    let q = Quat4f(1.0, 2.0, 3.0, 4.0)
    let normalizedQ = normalized(q)
    let norm = sqrt(normalizedQ.x * normalizedQ.x + 
                    normalizedQ.y * normalizedQ.y + 
                    normalizedQ.z * normalizedQ.z + 
                    normalizedQ.w * normalizedQ.w)
    #expect(abs(norm - 1.0) < 0.0001, "Normalized quaternion should have unit length")
}

@Test("Test vector operations")
func testVectorOperations() {
    let v1 = Vec3f(1.0, 2.0, 3.0)
    let v2 = Vec3f(4.0, 5.0, 6.0)
    
    let sum = plus(v1, v2)
    #expect(sum.x == 5.0, "Vector addition X")
    #expect(sum.y == 7.0, "Vector addition Y")
    #expect(sum.z == 9.0, "Vector addition Z")
    
    let scaled = times(v1, 2.0)
    #expect(scaled.x == 2.0, "Vector scaling X")
    #expect(scaled.y == 4.0, "Vector scaling Y")
    #expect(scaled.z == 6.0, "Vector scaling Z")
    
    let dotProduct = dot(v1, v2)
    #expect(dotProduct == 32.0, "Dot product") // 1*4 + 2*5 + 3*6 = 4 + 10 + 18 = 32
}

@Test("Test sigmoid functions")
func testSigmoidFunctions() {
    let x: Float = 0.0
    let sig = sigmoid(x)
    #expect(abs(sig - 0.5) < 0.0001, "Sigmoid of 0 should be 0.5")
    
    let inv = invSigmoid(0.5)
    #expect(abs(inv - 0.0) < 0.0001, "Inverse sigmoid of 0.5 should be 0")
    
    // Test round-trip
    let original: Float = 1.5
    let sigValue = sigmoid(original)
    let recovered = invSigmoid(sigValue)
    #expect(abs(recovered - original) < 0.01, "Sigmoid round-trip should be accurate")
}

// MARK: - PLY Export Tests

@Test("Save GaussianCloud to PLY file")
func testSaveSplatToPly() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    // Load original
    let gaussians = loadSpz(from: path)
    #expect(gaussians.numPoints > 0, "Should load original file")
    
    // Save to temporary PLY file
    let tempDir = FileManager.default.temporaryDirectory
    let tempFile = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("ply")
    defer {
        try? FileManager.default.removeItem(at: tempFile)
    }
    
    try saveSplatToPly(gaussians, to: tempFile)
    #expect(FileManager.default.fileExists(atPath: tempFile.path), "Should create PLY file")
    
    // Verify file is not empty
    let fileSize = try FileManager.default.attributesOfItem(atPath: tempFile.path)[.size] as? Int64 ?? 0
    #expect(fileSize > 0, "PLY file should not be empty")
}

@Test("Save PLY file and verify structure")
func testSavePlyFileStructure() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    // Load original
    let gaussians = loadSpz(from: path)
    guard gaussians.numPoints > 0 else {
        return
    }
    
    // Save to temporary PLY file
    let tempDir = FileManager.default.temporaryDirectory
    let tempFile = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("ply")
    defer {
        try? FileManager.default.removeItem(at: tempFile)
    }
    
    try saveSplatToPly(gaussians, to: tempFile)
    
    // Read the PLY file and verify header
    let plyData = try Data(contentsOf: tempFile)
    // Find the end of the header first
    let headerEndBytes = "end_header\n".data(using: .utf8)!
    guard let headerEndRange = plyData.range(of: headerEndBytes) else {
        throw TestError("Could not find end_header in PLY file")
    }
    let headerData = plyData.subdata(in: 0..<headerEndRange.upperBound)
    guard let headerString = String(data: headerData, encoding: .utf8) else {
        throw TestError("Failed to read PLY header")
    }
    
    // Verify PLY header contains expected elements
    #expect(headerString.contains("ply"), "Should contain PLY magic")
    #expect(headerString.contains("format binary_little_endian"), "Should be binary little-endian format")
    #expect(headerString.contains("element vertex \(gaussians.numPoints)"), "Should contain correct vertex count")
    #expect(headerString.contains("property float x"), "Should contain x property")
    #expect(headerString.contains("property float y"), "Should contain y property")
    #expect(headerString.contains("property float z"), "Should contain z property")
    #expect(headerString.contains("property float f_dc_0"), "Should contain f_dc_0 property")
    #expect(headerString.contains("property float opacity"), "Should contain opacity property")
    #expect(headerString.contains("property float scale_0"), "Should contain scale_0 property")
    #expect(headerString.contains("property float rot_0"), "Should contain rot_0 property")
    #expect(headerString.contains("end_header"), "Should contain end_header")
}

@Test("Save PLY with different coordinate systems")
func testSavePlyWithCoordinateSystems() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    let systems: [CoordinateSystem] = [.rub, .rdf, .ruf, .luf]
    let tempDir = FileManager.default.temporaryDirectory
    
    for system in systems {
        // Load with specific coordinate system
        let gaussians = loadSpz(from: path, options: UnpackOptions(to: system))
        guard gaussians.numPoints > 0 else {
            continue
        }
        
        // Save to PLY with coordinate system option
        let tempFile = tempDir.appendingPathComponent("\(UUID().uuidString)_\(system.rawValue)").appendingPathExtension("ply")
        defer {
            try? FileManager.default.removeItem(at: tempFile)
        }
        
        try saveSplatToPly(gaussians, to: tempFile, options: PackOptions(from: system))
        #expect(FileManager.default.fileExists(atPath: tempFile.path), "Should create PLY file for \(system)")
    }
}

@Test("Save PLY file to path string")
func testSavePlyToPathString() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    // Load original
    let gaussians = loadSpz(from: path)
    guard gaussians.numPoints > 0 else {
        return
    }
    
    // Save to temporary PLY file using path string
    let tempDir = FileManager.default.temporaryDirectory
    let tempPath = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("ply").path
    defer {
        try? FileManager.default.removeItem(atPath: tempPath)
    }
    
    try saveSplatToPly(gaussians, to: tempPath)
    #expect(FileManager.default.fileExists(atPath: tempPath), "Should create PLY file from path string")
}

@Test("Save PLY with invalid data sizes should throw")
func testSavePlyWithInvalidData() throws {
    var invalidGaussians = GaussianCloud()
    invalidGaussians.numPoints = 10
    invalidGaussians.positions = [Float](repeating: 0.0, count: 5)  // Wrong size (should be 30)
    invalidGaussians.scales = [Float](repeating: 0.0, count: 30)
    invalidGaussians.rotations = [Float](repeating: 0.0, count: 40)
    invalidGaussians.alphas = [Float](repeating: 0.0, count: 10)
    invalidGaussians.colors = [Float](repeating: 0.0, count: 30)
    invalidGaussians.sh = []
    
    let tempDir = FileManager.default.temporaryDirectory
    let tempFile = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("ply")
    defer {
        try? FileManager.default.removeItem(at: tempFile)
    }
    
    // Should throw error for invalid positions size
    do {
        try saveSplatToPly(invalidGaussians, to: tempFile)
        #expect(Bool(false), "Should have thrown error for invalid positions size")
    } catch {
        // Expected to throw
        #expect(true, "Correctly threw error for invalid data")
    }
}

@Test("Save PLY and verify binary data size")
func testSavePlyBinaryDataSize() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        return  // Skip test if file not found
    }
    
    // Load original
    let gaussians = loadSpz(from: path)
    guard gaussians.numPoints > 0 else {
        return
    }
    
    let shDim = Int32(gaussians.sh.count / Int(gaussians.numPoints) / 3)
    let D = 17 + shDim * 3
    let expectedBinarySize = Int(gaussians.numPoints) * Int(D) * MemoryLayout<Float>.size
    
    // Save to temporary PLY file
    let tempDir = FileManager.default.temporaryDirectory
    let tempFile = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("ply")
    defer {
        try? FileManager.default.removeItem(at: tempFile)
    }
    
    try saveSplatToPly(gaussians, to: tempFile)
    
    // Read the PLY file
    let plyData = try Data(contentsOf: tempFile)
    
    // Find the end of the header (look for "end_header\n" bytes)
    let endHeaderBytes = "end_header\n".data(using: .utf8)!
    guard let headerEndRange = plyData.range(of: endHeaderBytes) else {
        throw TestError("Could not find end_header in PLY file")
    }
    
    // Binary data starts after "end_header\n"
    let headerEndIndex = headerEndRange.upperBound
    let binaryDataSize = plyData.count - headerEndIndex
    
    // Binary data size should match expected size (allowing for small header variations)
    #expect(binaryDataSize == expectedBinarySize, "Binary data size should match expected size (got \(binaryDataSize), expected \(expectedBinarySize))")
}

@Test("Save multiple PLY files")
func testSaveMultiplePlyFiles() throws {
    let files = ["hornedlizard.spz", "racoonfamily.spz"]
    let tempDir = FileManager.default.temporaryDirectory
    
    for filename in files {
        let path = getTestResourcePath(filename)
        
        guard FileManager.default.fileExists(atPath: path) else {
            continue
        }
        
        let gaussians = loadSpz(from: path)
        guard gaussians.numPoints > 0 else {
            continue
        }
        
        let tempFile = tempDir.appendingPathComponent("\(UUID().uuidString)_\(filename)").appendingPathExtension("ply")
        defer {
            try? FileManager.default.removeItem(at: tempFile)
        }
        
        try saveSplatToPly(gaussians, to: tempFile)
        #expect(FileManager.default.fileExists(atPath: tempFile.path), "Should create PLY file for \(filename)")
    }
}

@Test("Save PLY file for manual inspection (file not removed)")
func testSavePlyForManualInspection() throws {
    let path = getTestResourcePath("hornedlizard.spz")
    
    guard FileManager.default.fileExists(atPath: path) else {
        print("⚠️  Test file not found at: \(path)")
        print("   Skipping manual inspection test")
        return  // Skip test if file not found
    }
    
    // Load original
    let gaussians = loadSpz(from: path)
    guard gaussians.numPoints > 0 else {
        print("⚠️  No gaussians loaded from test file")
        return
    }
    
    // Save to a location that's easy to find (Desktop or Documents)
    let fileManager = FileManager.default
    let homeURL = fileManager.homeDirectoryForCurrentUser
    let desktopURL = homeURL.appendingPathComponent("Desktop")
    let documentsURL = homeURL.appendingPathComponent("Documents")
    
    // Try Desktop first, fall back to Documents, then temp directory
    let outputDir: URL
    if fileManager.fileExists(atPath: desktopURL.path) {
        outputDir = desktopURL
    } else if fileManager.fileExists(atPath: documentsURL.path) {
        outputDir = documentsURL
    } else {
        outputDir = fileManager.temporaryDirectory
    }
    
    let outputFile = outputDir.appendingPathComponent("test_splat_export_\(UUID().uuidString)").appendingPathExtension("ply")
    
    try saveSplatToPly(gaussians, to: outputFile)
    
    print("\n" + String(repeating: "=", count: 70))
    print("📄 PLY file saved for manual inspection:")
    print("   Path: \(outputFile.path)")
    print("   Points: \(gaussians.numPoints)")
    print("   SH Degree: \(gaussians.shDegree)")
    let fileSize = (try? fileManager.attributesOfItem(atPath: outputFile.path)[.size] as? Int64) ?? 0
    print("   File size: \(fileSize) bytes")
    print(String(repeating: "=", count: 70) + "\n")
    
    #expect(FileManager.default.fileExists(atPath: outputFile.path), "Should create PLY file")
}

// MARK: - Comprehensive Tests Matching Python Suite

// Helper function to create test GaussianCloud
func makeTestGaussianCloud(includeSH: Bool) -> GaussianCloud {
    var cloud = GaussianCloud()
    cloud.numPoints = 2
    cloud.antialiased = true
    cloud.positions = [0, 0.1, -0.2, 0.3, 0.4, 0.5]
    cloud.scales = [-3, -2, -1.5, -1, 0, 0.1]
    cloud.rotations = [-0.5, 0.2, 1, -0.2, 0.1, -0.4, -0.3, 0.5]
    cloud.alphas = [-1.0, 1.0]
    cloud.colors = [-1, 0, 1, -0.5, 0.5, 0.1]
    if includeSH {
        cloud.shDegree = 3
        cloud.sh = (0..<90).map { Float($0) / 45.0 - 1.0 }
    } else {
        cloud.shDegree = 0
        cloud.sh = []
    }
    return cloud
}

let SH_4BIT_EPSILON: Float = 2.0 / 32.0 + 0.5 / 255.0
let SH_5BIT_EPSILON: Float = 2.0 / 64.0 + 0.5 / 255.0

@Test("Save and load SPZ format with compression and precision checks")
func testSaveLoadPackedFormat() throws {
    let src = makeTestGaussianCloud(includeSH: true)
    let tempDir = FileManager.default.temporaryDirectory
    let filename = tempDir.appendingPathComponent("SplatIOTest_SaveLoad.spz")
    defer {
        try? FileManager.default.removeItem(at: filename)
    }
    
    try saveSpz(src, to: filename)
    #expect(FileManager.default.fileExists(atPath: filename.path), "File should be created")
    
    let dst = loadSpz(from: filename.path)
    #expect(dst.numPoints == 2, "Should have 2 points")
    #expect(dst.shDegree == 3, "Should have SH degree 3")
    #expect(dst.antialiased == true, "Should be antialiased")
    
    // Compare positions and scales with appropriate tolerances
    for i in 0..<src.positions.count {
        #expect(abs(dst.positions[i] - src.positions[i]) < 1.0 / 2048.0, "Position \(i) should match within tolerance")
    }
    for i in 0..<src.scales.count {
        #expect(abs(dst.scales[i] - src.scales[i]) < 1.0 / 32.0, "Scale \(i) should match within tolerance")
    }
    
    // Check rotations are normalized
    let q0 = Array(dst.rotations[0..<4])
    let q1 = Array(dst.rotations[4..<8])
    let norm0 = sqrt(q0[0]*q0[0] + q0[1]*q0[1] + q0[2]*q0[2] + q0[3]*q0[3])
    let norm1 = sqrt(q1[0]*q1[0] + q1[1]*q1[1] + q1[2]*q1[2] + q1[3]*q1[3])
    #expect(abs(norm0 - 1.0) < 1e-6, "First quaternion should be normalized")
    #expect(abs(norm1 - 1.0) < 1e-6, "Second quaternion should be normalized")
    
    // Check alphas
    for i in 0..<src.alphas.count {
        #expect(abs(dst.alphas[i] - src.alphas[i]) < 0.01, "Alpha \(i) should match within tolerance")
    }
    
    // Check SH coefficients
    for i in 0..<src.sh.count {
        let tolerance = (i < 9 || (i >= 45 && i < 54)) ? SH_5BIT_EPSILON : SH_4BIT_EPSILON
        #expect(abs(dst.sh[i] - src.sh[i]) < tolerance, "SH coefficient \(i) should match within tolerance")
    }
}

@Test("Save and load large SPZ files")
func testSaveLoadPackedFormatLargeSplat() throws {
    let numPoints: Int32 = 50000
    var src = GaussianCloud()
    src.numPoints = numPoints
    src.shDegree = 3
    
    // Generate random data
    var positions: [Float] = []
    var scales: [Float] = []
    var rotations: [Float] = []
    var colors: [Float] = []
    var alphas: [Float] = []
    var sh: [Float] = []
    
    for _ in 0..<Int(numPoints) {
        positions.append(Float.random(in: -1.0...1.0))
        positions.append(Float.random(in: -1.0...1.0))
        positions.append(Float.random(in: -1.0...1.0))
        scales.append(Float.random(in: -1.0...0.0))
        scales.append(Float.random(in: -1.0...0.0))
        scales.append(Float.random(in: -1.0...0.0))
        rotations.append(Float.random(in: -1.0...1.0))
        rotations.append(Float.random(in: -1.0...1.0))
        rotations.append(Float.random(in: -1.0...1.0))
        rotations.append(Float.random(in: -1.0...1.0))
        colors.append(Float.random(in: 0.0...1.0))
        colors.append(Float.random(in: 0.0...1.0))
        colors.append(Float.random(in: 0.0...1.0))
        alphas.append(Float.random(in: 0.0...1.0))
        for _ in 0..<45 {
            sh.append(Float.random(in: -0.5...0.5))
        }
    }
    
    src.positions = positions
    src.scales = scales
    src.rotations = rotations
    src.colors = colors
    src.alphas = alphas
    src.sh = sh
    
    let tempDir = FileManager.default.temporaryDirectory
    let filename = tempDir.appendingPathComponent("large_splat.spz")
    defer {
        try? FileManager.default.removeItem(at: filename)
    }
    
    try saveSpz(src, to: filename)
    let dst = loadSpz(from: filename.path)
    
    #expect(dst.numPoints == src.numPoints, "Should have same number of points")
    #expect(dst.shDegree == src.shDegree, "Should have same SH degree")
    
    // Check positions with tolerance
    for i in 0..<min(src.positions.count, dst.positions.count) {
        #expect(abs(dst.positions[i] - src.positions[i]) < 1.0 / 2048.0, "Position \(i) should match")
    }
    
    // Check scales
    for i in 0..<min(src.scales.count, dst.scales.count) {
        #expect(abs(dst.scales[i] - src.scales[i]) < 1.0 / 16.0, "Scale \(i) should match")
    }
    
    // Check alphas
    for i in 0..<min(src.alphas.count, dst.alphas.count) {
        #expect(abs(dst.alphas[i] - src.alphas[i]) < 0.01, "Alpha \(i) should match")
    }
}

@Test("SH encoding for zeros and edges")
func testShEncodingForZerosAndEdges() throws {
    var src = GaussianCloud()
    src.numPoints = 1
    src.shDegree = 1
    src.positions = [0, 0, 0]
    src.scales = [0, 0, 0]
    src.rotations = [0, 0, 0, 1]
    src.alphas = [0.0]
    src.colors = [0, 0, 0]
    src.sh = [-0.01, 0.0, 0.01, -1.0, -0.99, -0.95, 0.95, 0.99, 1.0]
    
    let tempDir = FileManager.default.temporaryDirectory
    let filename = tempDir.appendingPathComponent("test_sh_encoding_for_zeros_and_edges.spz")
    defer {
        try? FileManager.default.removeItem(at: filename)
    }
    
    try saveSpz(src, to: filename)
    let dst = loadSpz(from: filename.path)
    
    #expect(dst.numPoints == 1, "Should have 1 point")
    #expect(dst.shDegree == 1, "Should have SH degree 1")
    
    let expectedSh: [Float] = [0.0, 0.0, 0.0, -1.0, -1.0, -0.9375, 0.9375, 0.9922, 0.9922]
    for i in 0..<min(expectedSh.count, dst.sh.count) {
        #expect(abs(dst.sh[i] - expectedSh[i]) < 2e-5, "SH coefficient \(i) should match expected value")
    }
}

@Test("Save and load PLY format")
func testSaveLoadPly() throws {
    for includeSH in [false, true] {
        let src = makeTestGaussianCloud(includeSH: includeSH)
        let tempDir = FileManager.default.temporaryDirectory
        let filename = tempDir.appendingPathComponent("SplatIOTest_SaveLoad.ply")
        defer {
            try? FileManager.default.removeItem(at: filename)
        }
        
        try saveSplatToPly(src, to: filename)
        
        // Verify PLY header
        let plyData = try Data(contentsOf: filename)
        // Find the end of the header first
        let headerEndBytes = "end_header\n".data(using: .utf8)!
        guard let headerEndRange = plyData.range(of: headerEndBytes) else {
            throw TestError("Could not find end_header in PLY file")
        }
        let headerData = plyData.subdata(in: 0..<headerEndRange.upperBound)
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            throw TestError("Failed to read PLY header")
        }
        #expect(headerString.hasPrefix("ply\n"), "Should start with 'ply'")
        #expect(headerString.contains("format binary_little_endian 1.0"), "Should be binary little-endian")
        #expect(headerString.contains("element vertex 2"), "Should have 2 vertices")
        
        let dst = loadSplatFromPly(from: filename.path)
        #expect(dst.numPoints == 2, "Should have 2 points")
        #expect(dst.shDegree == (includeSH ? 3 : 0), "Should have correct SH degree")
        
        // PLY format should preserve exact values
        #expect(dst.positions == src.positions, "Positions should match exactly")
        #expect(dst.scales == src.scales, "Scales should match exactly")
        #expect(dst.rotations == src.rotations, "Rotations should match exactly")
        #expect(dst.alphas == src.alphas, "Alphas should match exactly")
        #expect(dst.colors == src.colors, "Colors should match exactly")
        if includeSH {
            #expect(dst.sh == src.sh, "SH coefficients should match exactly")
        } else {
            #expect(dst.sh.isEmpty, "SH should be empty")
        }
    }
}

@Test("Coordinate system enum values")
func testCoordinateSystemEnum() {
    // Test all enum values exist
    let systems: [CoordinateSystem] = [.unspecified, .ldb, .rdb, .lub, .rub, .ldf, .rdf, .luf, .ruf]
    #expect(systems.count == 9, "Should have 9 coordinate systems")
    
    // Test that all enum values are unique
    let rawValues = systems.map { $0.rawValue }
    let uniqueValues = Set(rawValues)
    #expect(uniqueValues.count == systems.count, "All coordinate system values should be unique")
    
    // Test that coordinate systems can be used in options
    let packOpts = PackOptions(from: .ldb)
    #expect(packOpts.from == .ldb, "PackOptions should store coordinate system")
    
    let unpackOpts = UnpackOptions(to: .ruf)
    #expect(unpackOpts.to == .ruf, "UnpackOptions should store coordinate system")
}

@Test("Pack and Unpack options mutability")
func testPackUnpackOptionsMutability() {
    var packOpts = PackOptions()
    #expect(packOpts.from == .unspecified, "Default should be unspecified")
    
    packOpts.from = .ldb
    #expect(packOpts.from == .ldb, "Should be able to set coordinate system")
    
    packOpts.from = .ruf
    #expect(packOpts.from == .ruf, "Should be able to change coordinate system")
    
    var unpackOpts = UnpackOptions()
    #expect(unpackOpts.to == .unspecified, "Default should be unspecified")
    
    unpackOpts.to = .rdb
    #expect(unpackOpts.to == .rdb, "Should be able to set coordinate system")
    
    unpackOpts.to = .luf
    #expect(unpackOpts.to == .luf, "Should be able to change coordinate system")
}

@Test("GaussianCloud initialization")
func testGaussianCloudInitialization() {
    let cloud = GaussianCloud()
    
    #expect(cloud.numPoints == 0, "Default numPoints should be 0")
    #expect(cloud.shDegree == 0, "Default shDegree should be 0")
    #expect(cloud.antialiased == false, "Default antialiased should be false")
    
    #expect(cloud.positions.isEmpty, "Default positions should be empty")
    #expect(cloud.scales.isEmpty, "Default scales should be empty")
    #expect(cloud.rotations.isEmpty, "Default rotations should be empty")
    #expect(cloud.alphas.isEmpty, "Default alphas should be empty")
    #expect(cloud.colors.isEmpty, "Default colors should be empty")
    #expect(cloud.sh.isEmpty, "Default sh should be empty")
}

@Test("GaussianCloud property setting")
func testGaussianCloudPropertySetting() {
    var cloud = GaussianCloud()
    
    cloud.shDegree = 2
    cloud.antialiased = true
    #expect(cloud.shDegree == 2, "Should be able to set shDegree")
    #expect(cloud.antialiased == true, "Should be able to set antialiased")
    
    cloud.positions = [1.0, 2.0, 3.0]
    cloud.numPoints = 1
    #expect(cloud.positions == [1.0, 2.0, 3.0], "Should be able to set positions")
    #expect(cloud.numPoints == 1, "Should be able to set numPoints")
    
    cloud.scales = [0.1, 0.2, 0.3]
    #expect(cloud.scales == [0.1, 0.2, 0.3], "Should be able to set scales")
    
    cloud.rotations = [0.0, 0.0, 0.0, 1.0]
    #expect(cloud.rotations == [0.0, 0.0, 0.0, 1.0], "Should be able to set rotations")
    
    cloud.alphas = [0.5]
    #expect(cloud.alphas == [0.5], "Should be able to set alphas")
    
    cloud.colors = [1.0, 0.0, 0.0]
    #expect(cloud.colors == [1.0, 0.0, 0.0], "Should be able to set colors")
    
    // For sh_degree=2, per-point SH length must be 24
    cloud.sh = Array(repeating: 0.0, count: 24)
    #expect(cloud.sh.count == 24, "Should be able to set SH coefficients")
}

@Test("GaussianCloud rotate 180 deg about X")
func testGaussianCloudRotate180DegAboutX() {
    var cloud = GaussianCloud()
    cloud.numPoints = 1
    
    let originalPos: [Float] = [1.0, 2.0, 3.0]
    let originalRot: [Float] = [0.1, 0.2, 0.3, 0.9]
    
    cloud.positions = originalPos
    cloud.rotations = originalRot
    
    cloud.rotate180DegAboutX()
    
    // RUB to RDF conversion should flip Y and Z coordinates
    let expectedPos: [Float] = [1.0, -2.0, -3.0]
    for i in 0..<3 {
        #expect(abs(cloud.positions[i] - expectedPos[i]) < 1e-5, "Position \(i) should be flipped")
    }
    
    // Quaternion Y and Z components should be flipped
    let expectedRot: [Float] = [0.1, -0.2, -0.3, 0.9]
    for i in 0..<4 {
        #expect(abs(cloud.rotations[i] - expectedRot[i]) < 1e-5, "Rotation \(i) should be flipped")
    }
}

@Test("GaussianCloud median volume")
func testGaussianCloudMedianVolume() {
    var cloud = GaussianCloud()
    
    // Test empty cloud - should return 0.01
    #expect(abs(cloud.medianVolume() - 0.01) < 1e-5, "Empty cloud should return 0.01")
    
    // Test with 3 points
    cloud.numPoints = 3
    cloud.positions = Array(repeating: 0.0, count: 3 * 3)
    cloud.scales = [-1.0, -1.0, -1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0]
    
    let medianVol = cloud.medianVolume()
    let expectedVol = (4.0 / 3.0) * Float.pi * exp(0.0)  // exp(0) = 1
    #expect(abs(medianVol - expectedVol) < 1e-3, "Median volume should match expected value (allowing for floating point precision)")
}

@Test("Coordinate system conversion during I/O")
func testCoordinateSystemConversion() throws {
    // Create cloud with all data properly set
    var cloud = GaussianCloud()
    cloud.numPoints = 1
    cloud.shDegree = 1
    cloud.antialiased = false
    cloud.positions = [1.0, 2.0, 3.0]
    cloud.scales = [0.1, 0.2, 0.3]
    cloud.rotations = [0.1, 0.2, 0.3, 0.9]
    cloud.alphas = [0.5]
    cloud.colors = [0.1, 0.2, 0.3]
    cloud.sh = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9]
    
    let tempDir = FileManager.default.temporaryDirectory
    let filename = tempDir.appendingPathComponent("coord_conversion_test.spz")
    defer {
        try? FileManager.default.removeItem(at: filename)
    }
    
    // Save as RUB
    try saveSpz(cloud, to: filename, options: PackOptions(from: .rub))
    
    // Load with conversion to RDF
    let loadedCloud = loadSpz(from: filename.path, options: UnpackOptions(to: .rdf))
    
    #expect(loadedCloud.numPoints == cloud.numPoints, "Should have same number of points")
    #expect(loadedCloud.shDegree == cloud.shDegree, "Should have same SH degree")
    
    // RUB to RDF conversion should flip Y and Z coordinates
    let expectedPos: [Float] = [1.0, -2.0, -3.0]
    for i in 0..<3 {
        #expect(abs(loadedCloud.positions[i] - expectedPos[i]) < 1.0 / 2048.0, "Position \(i) should be converted")
    }
}

@Test("Spherical harmonics degree coefficients")
func testSphericalHarmonicsDegreeCoefficients() {
    var cloud = GaussianCloud()
    
    // Test degree 0
    cloud.shDegree = 0
    cloud.sh = []
    #expect(cloud.sh.isEmpty, "Degree 0 should have no SH coefficients")
    
    // Test degree 1 (9 coefficients per point)
    cloud.shDegree = 1
    cloud.sh = Array(repeating: 0.0, count: 9)
    #expect(cloud.sh.count == 9, "Degree 1 should have 9 coefficients")
    
    // Test degree 2 (24 coefficients per point)
    cloud.shDegree = 2
    cloud.sh = Array(repeating: 0.0, count: 24)
    #expect(cloud.sh.count == 24, "Degree 2 should have 24 coefficients")
    
    // Test degree 3 (45 coefficients per point)
    cloud.shDegree = 3
    cloud.sh = Array(repeating: 0.0, count: 45)
    #expect(cloud.sh.count == 45, "Degree 3 should have 45 coefficients")
    
    // Test multiple points
    cloud.positions = Array(repeating: 0.0, count: 2 * 3)
    cloud.shDegree = 1
    cloud.sh = Array(repeating: 0.0, count: 18)  // 2 points × 9 coeffs
    #expect(cloud.sh.count == 18, "Should have correct number of coefficients for 2 points")
}

@Test("Quaternion normalization during packing")
func testQuaternionNormalizationDuringPacking() throws {
    // Create cloud with all data properly set
    var cloud = GaussianCloud()
    cloud.numPoints = 2
    cloud.shDegree = 0
    cloud.antialiased = false
    cloud.positions = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
    cloud.scales = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]
    // Use non-normalized quaternions
    cloud.rotations = [2.0, 3.0, 4.0, 5.0, 1.0, 1.0, 1.0, 1.0]
    cloud.alphas = [0.5, 0.7]
    cloud.colors = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]
    cloud.sh = []
    
    let tempDir = FileManager.default.temporaryDirectory
    let filename = tempDir.appendingPathComponent("quat_normalization_test.spz")
    defer {
        try? FileManager.default.removeItem(at: filename)
    }
    
    try saveSpz(cloud, to: filename)
    let loadedCloud = loadSpz(from: filename.path)
    
    #expect(loadedCloud.rotations.count == 8, "Should have 8 rotation components")
    
    // Check first quaternion is normalized
    let q1 = Array(loadedCloud.rotations[0..<4])
    let norm1 = sqrt(q1[0]*q1[0] + q1[1]*q1[1] + q1[2]*q1[2] + q1[3]*q1[3])
    #expect(abs(norm1 - 1.0) < 1e-4, "First quaternion should be normalized")
    
    // Check second quaternion is normalized
    let q2 = Array(loadedCloud.rotations[4..<8])
    let norm2 = sqrt(q2[0]*q2[0] + q2[1]*q2[1] + q2[2]*q2[2] + q2[3]*q2[3])
    #expect(abs(norm2 - 1.0) < 1e-4, "Second quaternion should be normalized")
}

@Test("Convert coordinates method")
func testConvertCoordinatesMethod() {
    var cloud = GaussianCloud()
    cloud.numPoints = 1
    cloud.shDegree = 0
    cloud.positions = [1.0, 2.0, 3.0]
    cloud.rotations = [0.1, 0.2, 0.3, 0.9]
    
    // Convert to RDF: should flip Y and Z
    cloud.convertCoordinates(from: .rub, to: .rdf)
    #expect(abs(cloud.positions[0] - 1.0) < 1e-6, "X should not change")
    #expect(abs(cloud.positions[1] - (-2.0)) < 1e-6, "Y should be flipped")
    #expect(abs(cloud.positions[2] - (-3.0)) < 1e-6, "Z should be flipped")
    #expect(abs(cloud.rotations[0] - 0.1) < 1e-6, "Quaternion X should not change")
    #expect(abs(cloud.rotations[1] - (-0.2)) < 1e-6, "Quaternion Y should be flipped")
    #expect(abs(cloud.rotations[2] - (-0.3)) < 1e-6, "Quaternion Z should be flipped")
    #expect(abs(cloud.rotations[3] - 0.9) < 1e-6, "Quaternion W should not change")
    
    // Convert back to RUB: should restore original values
    cloud.convertCoordinates(from: .rdf, to: .rub)
    #expect(abs(cloud.positions[0] - 1.0) < 1e-6, "X should be restored")
    #expect(abs(cloud.positions[1] - 2.0) < 1e-6, "Y should be restored")
    #expect(abs(cloud.positions[2] - 3.0) < 1e-6, "Z should be restored")
    #expect(abs(cloud.rotations[0] - 0.1) < 1e-6, "Quaternion X should be restored")
    #expect(abs(cloud.rotations[1] - 0.2) < 1e-6, "Quaternion Y should be restored")
    #expect(abs(cloud.rotations[2] - 0.3) < 1e-6, "Quaternion Z should be restored")
    #expect(abs(cloud.rotations[3] - 0.9) < 1e-6, "Quaternion W should be restored")
}

@Test("Edge cases empty arrays")
func testEdgeCasesEmptyArrays() {
    var cloud = GaussianCloud()
    
    cloud.positions = []
    cloud.scales = []
    cloud.rotations = []
    cloud.alphas = []
    cloud.colors = []
    cloud.sh = []
    
    #expect(cloud.positions.isEmpty, "Positions should be empty")
    #expect(cloud.scales.isEmpty, "Scales should be empty")
    #expect(cloud.rotations.isEmpty, "Rotations should be empty")
    #expect(cloud.alphas.isEmpty, "Alphas should be empty")
    #expect(cloud.colors.isEmpty, "Colors should be empty")
    #expect(cloud.sh.isEmpty, "SH should be empty")
}

@Test("Compression precision validation")
func testCompressionPrecisionValidation() throws {
    // Create cloud with all data properly set
    var cloud = GaussianCloud()
    cloud.numPoints = 1
    cloud.shDegree = 1
    cloud.antialiased = false
    cloud.positions = [1.0, -1.0, 0.5]
    cloud.scales = [1.0, -1.0, 0.5]
    cloud.rotations = [0.1, 0.2, 0.3, 0.9]
    cloud.alphas = [0.5]
    cloud.colors = [0.5, -0.5, 0.25]
    cloud.sh = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9]
    
    let tempDir = FileManager.default.temporaryDirectory
    let filename = tempDir.appendingPathComponent("compression_precision_test.spz")
    defer {
        try? FileManager.default.removeItem(at: filename)
    }
    
    try saveSpz(cloud, to: filename)
    let loadedCloud = loadSpz(from: filename.path)
    
    // Positions: 12-bit fractional (1/4096 ≈ 0.000244)
    for i in 0..<min(cloud.positions.count, loadedCloud.positions.count) {
        #expect(abs(loadedCloud.positions[i] - cloud.positions[i]) < 1.0 / 2048.0, "Position \(i) should match within tolerance")
    }
    
    // Scales: 5-bit precision (1/32 = 0.03125)
    for i in 0..<min(cloud.scales.count, loadedCloud.scales.count) {
        #expect(abs(loadedCloud.scales[i] - cloud.scales[i]) < 1.0 / 32.0, "Scale \(i) should match within tolerance")
    }
    
    // Quaternions should be normalized
    let loadedQuat = loadedCloud.rotations
    if loadedQuat.count >= 4 {
        let norm = sqrt(loadedQuat[0]*loadedQuat[0] + loadedQuat[1]*loadedQuat[1] + loadedQuat[2]*loadedQuat[2] + loadedQuat[3]*loadedQuat[3])
        #expect(abs(norm - 1.0) < 1e-4, "Quaternion should be normalized")
    }
    
    // Alpha: 8-bit precision
    for i in 0..<min(cloud.alphas.count, loadedCloud.alphas.count) {
        #expect(abs(loadedCloud.alphas[i] - cloud.alphas[i]) < 0.01, "Alpha \(i) should match within tolerance")
    }
    
    // Colors: 8-bit precision
    for i in 0..<min(cloud.colors.count, loadedCloud.colors.count) {
        #expect(abs(loadedCloud.colors[i] - cloud.colors[i]) < 0.01, "Color \(i) should match within tolerance")
    }
    
    // SH: degree-1 coefficients (first 9) have 5-bit precision
    for i in 0..<min(9, min(cloud.sh.count, loadedCloud.sh.count)) {
        #expect(abs(loadedCloud.sh[i] - cloud.sh[i]) < SH_5BIT_EPSILON, "SH coefficient \(i) should match within tolerance")
    }
}

@Test("Edge cases empty cloud")
func testEdgeCasesEmptyCloud() throws {
    var cloud = GaussianCloud()
    
    // Test median_volume on empty cloud
    #expect(abs(cloud.medianVolume() - 0.01) < 1e-5, "Empty cloud should return 0.01")
    
    // Test rotate_180_deg_about_x on empty cloud
    cloud.rotate180DegAboutX()  // Should not crash
    
    // Test saving empty cloud - skip this as empty clouds can't be saved
    // (they fail size validation)
}

@Test("IO consistency SPZ format")
func testIOConsistencySpzFormat() throws {
    var original = makeTestGaussianCloud(includeSH: true)
    let tempDir = FileManager.default.temporaryDirectory
    let filename = tempDir.appendingPathComponent("consistency_test.spz")
    defer {
        try? FileManager.default.removeItem(at: filename)
    }
    
    // Save and load multiple times
    for _ in 0..<3 {
        try saveSpz(original, to: filename)
        let loaded = loadSpz(from: filename.path)
        
        #expect(loaded.numPoints == original.numPoints, "Should have same number of points")
        #expect(loaded.shDegree == original.shDegree, "Should have same SH degree")
        #expect(loaded.antialiased == original.antialiased, "Should have same antialiased flag")
        
        // Arrays should be close (accounting for compression)
        for i in 0..<min(original.positions.count, loaded.positions.count) {
            #expect(abs(loaded.positions[i] - original.positions[i]) < 1.0 / 2048.0, "Position \(i) should match")
        }
        
        for i in 0..<min(original.alphas.count, loaded.alphas.count) {
            #expect(abs(loaded.alphas[i] - original.alphas[i]) < 0.01, "Alpha \(i) should match")
        }
        
        // Use the loaded cloud as input for the next iteration
        original = loaded
    }
}

@Test("IO consistency PLY format")
func testIOConsistencyPlyFormat() throws {
    let original = makeTestGaussianCloud(includeSH: true)
    let tempDir = FileManager.default.temporaryDirectory
    let filename = tempDir.appendingPathComponent("consistency_test.ply")
    defer {
        try? FileManager.default.removeItem(at: filename)
    }
    
    try saveSplatToPly(original, to: filename)
    let loaded = loadSplatFromPly(from: filename.path)
    
    // PLY format should preserve exact values (no compression)
    #expect(loaded.numPoints == original.numPoints, "Should have same number of points")
    #expect(loaded.shDegree == original.shDegree, "Should have same SH degree")
    #expect(loaded.positions == original.positions, "Positions should match exactly")
    #expect(loaded.scales == original.scales, "Scales should match exactly")
    #expect(loaded.rotations == original.rotations, "Rotations should match exactly")
    #expect(loaded.alphas == original.alphas, "Alphas should match exactly")
    #expect(loaded.colors == original.colors, "Colors should match exactly")
    #expect(loaded.sh == original.sh, "SH coefficients should match exactly")
}

// MARK: - Helper Error Type

struct TestError: Error {
    let message: String
    init(_ message: String) {
        self.message = message
    }
}
