//
//  LiquidGlassLayerBackground.swift
//  Telegram
//
//  Created by Munkhuu E on 2025.12.26.
//

import Foundation
import Display
import Metal
import MetalKit
import MetalEngine
import ComponentFlow
import TelegramPresentationData
import AnimatableProperty
import SwiftSignalKit

public final class LiquidGlassLayerBackground: MetalEngineSubjectLayer, MetalEngineSubject {
    public var internalData: MetalEngineSubjectInternalData?
    
    private final class RenderState: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState
                
        required init?(device: MTLDevice) {
            guard let library = metalLibrary(device: device) else {
                return nil
            }
            
            guard let vertexFunction = library.makeFunction(name: "liquid_glass_vertex"),
                  let fragmentFunction = library.makeFunction(name: "liquid_glass_background_fragment") else {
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
    
    var stopRender = false;
    
    weak var sourceView: UIView?
    private var cachedTexture: MTLTexture?
    var shouldUpdateTexture: Bool = true
    
    func updateTexture() {
        self.shouldUpdateTexture = true
    }
    
    public override init() {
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
    
    public override init(layer: Any) {
        super.init(layer: layer)
    }
    
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func createTexture(from view: UIView, device: MTLDevice) -> MTLTexture? {
        let scale = UIScreen.main.scale
        let size = CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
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
    
    public func update(context: MetalEngineSubjectContext) {
        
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
            if self.shouldUpdateTexture, let sourceView = self.sourceView {
                self.cachedTexture = self.createTexture(from: sourceView, device: MetalEngine.shared.device)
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
            if let texture = self.cachedTexture {
                encoder.setFragmentTexture(texture, index: 0)
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        })
    }
}
