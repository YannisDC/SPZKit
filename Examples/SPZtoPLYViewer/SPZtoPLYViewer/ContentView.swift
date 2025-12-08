//
//  ContentView.swift
//  SPZtoPLYViewer
//
//  Created by Yannis DE CLEENE on 08/12/2025.
//

import SwiftUI
import SceneKit
import SPZKit
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var selectedFile: String = "hornedlizard"
    @State private var convertedPlyUrl: URL? = nil
    @State private var importedPlyUrl: URL? = nil
    @State private var isImporting: Bool = false
    @State private var isConverting: Bool = false
    @State private var errorMessage: String? = nil
    
    var body: some View {
        VStack(spacing: 0) {
            // Controls bar
            HStack {
                // File selector
                Picker("SPZ File", selection: $selectedFile) {
                    Text("hornedlizard.spz").tag("hornedlizard")
                    Text("racoonfamily.spz").tag("racoonfamily")
                    if let importedUrl = importedPlyUrl {
                        Text(importedUrl.lastPathComponent).tag("imported")
                    }
                }
                .pickerStyle(SegmentedPickerStyle())
                .disabled(isConverting)
                .onChange(of: selectedFile) { newValue in
                    if newValue == "hornedlizard" || newValue == "racoonfamily" {
                        convertSelectedSpzFile()
                    }
                }
                
                Spacer()
                
                // Import button
                Button(action: {
                    isImporting = true
                }) {
                    HStack {
                        if isConverting {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "square.and.arrow.down")
                        }
                        Text("Import SPZ")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .disabled(isConverting)
                .fileImporter(
                    isPresented: $isImporting,
                    allowedContentTypes: [UTType(filenameExtension: "spz") ?? .data],
                    allowsMultipleSelection: false
                ) { result in
                    handleFileImport(result: result)
                }
            }
            .padding()
            .background(Color.gray.opacity(0.8))
            
            // Error message
            if let error = errorMessage {
                Text(error)
                    .foregroundColor(.red)
                    .padding(.horizontal)
                    .padding(.vertical, 4)
            }
            
            // Scene view
            SceneViewContainer(
                filename: nil,
                plyUrl: selectedFile == "imported" ? importedPlyUrl : convertedPlyUrl
            )
            .edgesIgnoringSafeArea(.all)
        }
        .onAppear {
            convertSelectedSpzFile()
        }
    }
    
    private func convertSelectedSpzFile() {
        guard let spzUrl = Bundle.main.url(forResource: selectedFile, withExtension: "spz") else {
            errorMessage = "Failed to find \(selectedFile).spz in bundle"
            return
        }
        convertSpzToPly(from: spzUrl, isImported: false)
    }
    
    private func handleFileImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            convertSpzToPly(from: url, isImported: true)
        case .failure(let error):
            errorMessage = "Failed to import file: \(error.localizedDescription)"
        }
    }
    
    private func convertSpzToPly(from spzUrl: URL, isImported: Bool) {
        isConverting = true
        errorMessage = nil
        
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                // Load SPZ file
                let gaussians = try loadSpz(from: spzUrl)
                
                guard gaussians.numPoints > 0 else {
                    DispatchQueue.main.async {
                        errorMessage = "Failed to load SPZ file or file is empty"
                        isConverting = false
                    }
                    return
                }
                
                // Create temporary PLY file
                let tempDir = FileManager.default.temporaryDirectory
                let plyUrl = tempDir.appendingPathComponent("\(UUID().uuidString).ply")
                
                // Convert to PLY
                try saveSplatToPly(gaussians, to: plyUrl)
                
                // Update UI on main thread
                DispatchQueue.main.async {
                    if isImported {
                        importedPlyUrl = plyUrl
                        selectedFile = "imported"
                    } else {
                        convertedPlyUrl = plyUrl
                    }
                    isConverting = false
                }
            } catch {
                DispatchQueue.main.async {
                    errorMessage = "Conversion failed: \(error.localizedDescription)"
                    isConverting = false
                }
            }
        }
    }
}

struct SceneViewContainer: UIViewRepresentable {
    let filename: String?
    let plyUrl: URL?
    
    func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView()
        
        // Create a scene
        let scene = SCNScene()
        scnView.scene = scene
        
        // Allow camera control
        scnView.allowsCameraControl = true
        
        // Set background color
        scnView.backgroundColor = UIColor.gray
        
        // Set up the camera
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.position = SCNVector3(x: 0, y: 0, z: 10) // Adjust camera position
        scene.rootNode.addChildNode(cameraNode)
        
        // Add a light
        let lightNode = SCNNode()
        lightNode.light = SCNLight()
        lightNode.light!.type = .omni // Omnidirectional light
        lightNode.position = SCNVector3(x: 0, y: 10, z: 10)
        scene.rootNode.addChildNode(lightNode)
        
        // Add ambient light (to create soft lighting)
        let ambientLightNode = SCNNode()
        ambientLightNode.light = SCNLight()
        ambientLightNode.light!.type = .ambient
        ambientLightNode.light!.color = UIColor.darkGray
        scene.rootNode.addChildNode(ambientLightNode)
        
        // Load PLY file asynchronously
        loadPlyFile(filename: filename, plyUrl: plyUrl, into: scene)
        
        return scnView
    }
    
    func updateUIView(_ uiView: SCNView, context: Context) {
        // Reload when filename or URL changes
        if let scene = uiView.scene {
            // Remove existing model nodes (keep camera and lights)
            let nodesToRemove = scene.rootNode.childNodes.filter { node in
                node.geometry != nil
            }
            nodesToRemove.forEach { $0.removeFromParentNode() }
            
            // Load the new file
            loadPlyFile(filename: filename, plyUrl: plyUrl, into: scene)
        }
    }
    
    private func loadPlyFile(filename: String?, plyUrl: URL?, into scene: SCNScene) {
        DispatchQueue.global(qos: .userInitiated).async {
            let plyGeometry: PlyGeometry?
            
            if let url = plyUrl {
                // Load from URL
                plyGeometry = PlyLoader.loadGeometryFromPly(url: url)
            } else if let name = filename {
                // Load from bundle
                plyGeometry = PlyLoader.loadGeometryFromPly(named: name)
            } else {
                plyGeometry = nil
            }
            
            if let geometry = plyGeometry {
                let scnGeometry = PlyLoader.buildSCNGeometry(from: geometry)
                let modelNode = SCNNode(geometry: scnGeometry)
                
                // Move the point cloud to align its center with the origin of the scene
                let boundingBox = scnGeometry.boundingBox
                let min = boundingBox.min
                let max = boundingBox.max
                let center = SCNVector3(
                    (min.x + max.x) / 2,
                    (min.y + max.y) / 2,
                    (min.z + max.z) / 2
                )
                modelNode.position = SCNVector3(-center.x, -center.y, -center.z)
                
                // Scaling (adjust as needed)
                modelNode.scale = SCNVector3(1.0, 1.0, 1.0)
                
                // Add to the scene on the main thread
                DispatchQueue.main.async {
                    scene.rootNode.addChildNode(modelNode)
                }
            } else {
                print("Failed to load geometry")
            }
        }
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}


