import Foundation
import Display
import Metal
import MetalKit
import MetalEngine
import ComponentFlow
import TelegramPresentationData
import AnimatableProperty
import SwiftSignalKit

private var metalLibraryValue: MTLLibrary?
func metalLibrary(device: MTLDevice) -> MTLLibrary? {
    if let metalLibraryValue {
        return metalLibraryValue
    }
    
    let mainBundle = Bundle(for: LiquidGlassLayer.self)
    guard let path = mainBundle.path(forResource: "TabBarComponentBundle", ofType: "bundle") else {
        return nil
    }
    guard let bundle = Bundle(path: path) else {
        return nil
    }
    guard let library = try? device.makeDefaultLibrary(bundle: bundle) else {
        return nil
    }
    
    metalLibraryValue = library
    return library
}

final class LiquidGlassLayer: MetalEngineSubjectLayer, MetalEngineSubject {
    var internalData: MetalEngineSubjectInternalData?
    
    private final class RenderState: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState
                
        required init?(device: MTLDevice) {
            guard let library = metalLibrary(device: device) else {
                return nil
            }
            
            guard let vertexFunction = library.makeFunction(name: "liquid_glass_vertex"),
                  let fragmentFunction = library.makeFunction(name: "liquid_glass_fragment") else {
                return nil
            }
            
            let pipelineDescriptor = MTLRenderPipelineDescriptor()
            pipelineDescriptor.vertexFunction = vertexFunction
            pipelineDescriptor.fragmentFunction = fragmentFunction
            pipelineDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
            pipelineDescriptor.colorAttachments[0].rgbBlendOperation = .add
            pipelineDescriptor.colorAttachments[0].alphaBlendOperation = .add
            pipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            pipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
            pipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            pipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            
            guard let pipelineState = try? device.makeRenderPipelineState(descriptor: pipelineDescriptor) else {
                return nil
            }
            self.pipelineState = pipelineState
        }
    }
    
    private var offscreenTexture: PooledTexture?
    
    private var time = AnimatableProperty<CGFloat>(value: 0.0)
    
    private var startTime = CFAbsoluteTimeGetCurrent()
    private var interactionStartTme: Double?
    
    private var displayLinkSubscription: SharedDisplayLinkDriver.Link?
    private var hasActiveAnimations: Bool = false
    
    private var isExploding = false
    
    private var currentItemSize: CGSize = .zero
    private var currentRenderPoint: CGPoint = .zero
    private var toXRenderPoint: Float = 0.0
    private var toXRenderStarted: Bool = false
    private var lastUpdateTime: CFTimeInterval?
    private let translateDuration: CFTimeInterval = 0.05
    
    var stopRender = false;
    
    weak var sourceView: UIView?
    weak var backgroundView: UIView?
    private var cachedTexture: MTLTexture?
    var shouldUpdateTexture: Bool = true
    
    func updateTexture() {
        self.shouldUpdateTexture = true
    }
    
    func updateCurrentRenderPoint(currentRenderPoint: CGPoint) {
        self.currentRenderPoint = currentRenderPoint
    }
    
    func updateRenderSize(itemSize: CGSize) {
        self.currentItemSize = itemSize;
    }
    
    override init() {
        super.init()
        
        self.isOpaque = false
        
        self.didEnterHierarchy = { [weak self] in
            guard let self else {
                return
            }
            self.shouldUpdateTexture = true
            self.displayLinkSubscription = SharedDisplayLinkDriver.shared.add { [weak self] _ in
                guard let self else {
                    return
                }
                self.setNeedsUpdate()
            }
        }
        
        self.didExitHierarchy = { [weak self] in
            guard let self else {
                return
            }
            self.displayLinkSubscription = nil
        }
    }
    
    override init(layer: Any) {
        super.init(layer: layer)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func createTexture(from view: UIView, back backView: UIView, device: MTLDevice) -> MTLTexture? {
        let scale = UIScreen.main.scale
        let size = CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
//        let sizeBack = CGSize(width: backView.bounds.width * scale, height: backView.bounds.height * scale)
        
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
//            backView.drawHierarchy(in: CGRect(origin: .zero, size: sizeBack), afterScreenUpdates: false)
            view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false)
        }
        
        guard let cgImage = image.cgImage else { return nil }
        
        let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: cgImage.width,
            height: cgImage.height,
            mipmapped: false
        )
        textureDescriptor.usage = [.shaderRead]
        
        guard let texture = device.makeTexture(descriptor: textureDescriptor) else {
            return nil
        }
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bytesPerPixel = 4
        let bytesPerRow = cgImage.width * bytesPerPixel
        
        var pixelData = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * bytesPerPixel)
        
        guard let context = CGContext(
            data: &pixelData,
            width: cgImage.width,
            height: cgImage.height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.translateBy(x: 0, y: CGFloat(cgImage.height))
        context.scaleBy(x: 1.0, y: -1.0)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        
        let region = MTLRegion(
            origin: MTLOrigin(x: 0, y: 0, z: 0),
            size: MTLSize(width: cgImage.width, height: cgImage.height, depth: 1)
        )
        
        texture.replace(
            region: region,
            mipmapLevel: 0,
            withBytes: pixelData,
            bytesPerRow: bytesPerRow
        )
        
        return texture
    }
    
    func update(context: MetalEngineSubjectContext) {
        
        if self.bounds.isEmpty {
            return
        }
        
        if self.stopRender {
            return
        }
        
        let scale = UIScreen.main.scale
        let drawableSize = CGSize(width: self.bounds.width * scale, height: self.bounds.height * scale)
        context.renderToLayer(spec: RenderLayerSpec(size: RenderSize(width: Int(drawableSize.width), height: Int(drawableSize.height))), state: RenderState.self, layer: self, commands: { encoder, placement in
            let effectiveRect = placement.effectiveRect
            var iTime = Float(self.time.presentationValue)
            var iEdgeInset = simd_float2(Float(8.0 * scale), Float(8.0 * scale))
            var iRenderPoint = simd_float2(Float(self.currentRenderPoint.x * scale), Float(self.currentRenderPoint.y * scale))
            var iItemSize = simd_float2(Float(self.currentItemSize.width * UIScreen.main.scale), Float(self.currentItemSize.height * UIScreen.main.scale))
//            print ("iItemSize: ", iRenderPoint);
            if self.shouldUpdateTexture, let sourceView = self.sourceView, let backgroundView = self.backgroundView {
                self.cachedTexture = self.createTexture(from: sourceView, back: backgroundView, device: MetalEngine.shared.device)
                self.shouldUpdateTexture = false
            }
            
            var rect = SIMD4<Float>(Float(effectiveRect.minX), Float(effectiveRect.minY), Float(effectiveRect.width), Float(effectiveRect.height))
            encoder.setVertexBytes(&rect, length: 4 * 4, index: 0)
            
            var iResolution = simd_float2(
                Float(drawableSize.width),
                Float(drawableSize.height)
            )
            encoder.setFragmentBytes(&iTime, length: MemoryLayout<Float>.size, index: 0)
            encoder.setFragmentBytes(&iResolution, length: MemoryLayout<simd_float2>.size, index: 1)
            encoder.setFragmentBytes(&iEdgeInset, length: MemoryLayout<simd_float2>.size, index: 2)
            encoder.setFragmentBytes(&iRenderPoint, length: MemoryLayout<simd_float2>.size, index: 3)
            encoder.setFragmentBytes(&iItemSize, length: MemoryLayout<simd_float2>.size, index: 4)
            if let texture = self.cachedTexture {
                encoder.setFragmentTexture(texture, index: 0)
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        })
//        self.lastUpdateTime = CACurrentMediaTime();
    }
}
