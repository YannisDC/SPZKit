# SPZKit

A Swift package for loading and saving compressed 3D Gaussian splat files (`.spz` format).

## About

SPZKit is a native Swift implementation of the [SPZ file format](https://github.com/nianticlabs/spz) for 3D Gaussian splats. SPZ files are typically **10x smaller** than PLY equivalents with virtually no perceptible loss in visual quality.

## Features

- ✅ Load and save `.spz` files
- ✅ Full SPZ `v3.0.0` compatibility (NGSP v4 + legacy v1-v3 read)
- ✅ Convert between `.spz` and `.ply` formats
- ✅ Automatic coordinate system conversion
- ✅ Native Swift implementation
- ✅ iOS and macOS support

## Installation

Add SPZKit to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/YannisDC/SPZKit.git", from: "1.0.0")
]
```

Or add it via Xcode: File → Add Package Dependencies...

## Usage

### Loading an SPZ file

```swift
import SPZKit

// Load from file
let gaussians = loadSpz(from: "path/to/file.spz")

// Or load from Data
let data = try Data(contentsOf: url)
let gaussians = loadSpz(data)
```

### Saving an SPZ file

```swift
import SPZKit

// Save to file
try saveSpz(gaussians, to: "output.spz")

// Or get as Data
if let data = saveSpz(gaussians) {
    // Use data...
}
```

### Converting to PLY

```swift
import SPZKit

// Load SPZ and convert to PLY
let gaussians = loadSpz(from: "input.spz")
try saveSplatToPly(gaussians, to: "output.ply")
```

### Coordinate Systems

SPZKit supports automatic coordinate system conversion:

```swift
// Specify coordinate system when loading
let options = UnpackOptions(to: .rdf)  // PLY coordinate system
let gaussians = loadSpz(from: "file.spz", options: options)

// Specify coordinate system when saving
let packOptions = PackOptions(from: .rdf)
try saveSpz(gaussians, to: "output.spz", options: packOptions)
```

### Format version and SH quantization

SPZKit writes SPZ format version 4 by default (ZSTD compressed attribute streams + TOC), and can still write legacy gzip versions 1-3 if needed:

```swift
// Default: version 4
let data = saveSpz(gaussians)

// Explicit version and SH quantization settings
let options = PackOptions(version: 4, from: .rdf, sh1Bits: 5, shRestBits: 4)
try saveSpz(gaussians, to: "output_v4.spz", options: options)
```

## Requirements

- iOS 13.0+ / macOS 10.15+
- Swift 6.2+

## License

MIT

## References

- [SPZ Format Specification](https://github.com/nianticlabs/spz) - Original C++ implementation by Niantic Labs
- [Scaniverse SPZ](https://scaniverse.com/spz) - More information about the SPZ format

