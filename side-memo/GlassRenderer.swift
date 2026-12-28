import CoreGraphics
import CoreVideo
import Metal

// The library and the read-only calibration buffer are shared across panes.
// The bundled CSV is a 36 x 36 lookup table of optical coefficients, not an image.
final class GlassPipeline: @unchecked Sendable {
  let device: MTLDevice
  let queue: MTLCommandQueue
  let pipeline: MTLComputePipelineState
  let table: MTLBuffer

  init?(resources: URL) {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
      let metal = try? String(
        contentsOf: resources.appendingPathComponent("Glass.metal"), encoding: .utf8),
      let csv = try? String(
        contentsOf: resources.appendingPathComponent("GlassProfile.csv"), encoding: .utf8),
      let library = try? device.makeLibrary(source: metal, options: nil),
      let function = library.makeFunction(name: "dockGlass"),
      let pipeline = try? device.makeComputePipelineState(function: function)
    else { return nil }
    let values = csv.split(separator: "\n").dropFirst().flatMap {
      $0.split(separator: ",").compactMap { Float($0) }
    }
    guard values.count == 36 * 36 * 9, values.allSatisfy({ $0.isFinite }),
      let table = device.makeBuffer(
        bytes: values, length: values.count * MemoryLayout<Float>.stride)
    else { return nil }
    self.device = device
    self.queue = queue
    self.pipeline = pipeline
    self.table = table
  }
}

// Owned by one stream on its serial sample queue. Never retain an incoming
// screen buffer after handing it back to ScreenCaptureKit.
final class GlassRenderer {
  private let gpu: GlassPipeline
  private let storage: MTLBuffer
  private let bytesPerRow: Int
  private var initialized = false
  private let input: MTLTexture
  private let output: MTLTexture
  private var backingScale: Float
  private let area: MTLRegion
  private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

  init?(gpu: GlassPipeline, width: Int, height: Int, backingScale: CGFloat) {
    self.backingScale = Float(backingScale)
    guard width > 0, height > 0 else { return nil }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    descriptor.storageMode = .shared
    descriptor.usage = .shaderRead
    // Use the GPU input itself as the comparison buffer. Some display
    // streams mark every refresh complete even when the crop is unchanged.
    let alignment = max(1, gpu.device.minimumLinearTextureAlignment(for: .bgra8Unorm))
    let stride = (width * 4 + alignment - 1) / alignment * alignment
    guard let storage = gpu.device.makeBuffer(length: height * stride, options: .storageModeShared),
      let input = storage.makeTexture(descriptor: descriptor, offset: 0, bytesPerRow: stride)
    else { return nil }
    self.storage = storage
    self.bytesPerRow = stride
    descriptor.usage = .shaderWrite
    descriptor.pixelFormat = .rgba8Unorm
    guard let output = gpu.device.makeTexture(descriptor: descriptor) else { return nil }
    self.gpu = gpu
    self.input = input
    self.output = output
    area = MTLRegionMake2D(0, 0, width, height)
  }

  private enum Failure: Error { case invalidFrame, render }

  private func upload(_ buffer: CVPixelBuffer) throws -> Bool {
    guard CVPixelBufferGetWidth(buffer) == input.width,
      CVPixelBufferGetHeight(buffer) == input.height,
      CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
      CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
    else { throw Failure.invalidFrame }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw Failure.invalidFrame }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let pixels = storage.contents()
    let bytes = input.width * 4
    var changed = false
    for row in 0..<input.height {
      let src = base.advanced(by: row * stride)
      let dest = pixels.advanced(by: row * bytesPerRow)
      if !initialized || memcmp(dest, src, bytes) != 0 {
        memcpy(dest, src, bytes)
        changed = true
      }
    }
    initialized = true
    return changed
  }

  func render(_ buffer: CVPixelBuffer) throws -> CGImage? {
    guard try upload(buffer) else { return nil }
    guard let job = gpu.queue.makeCommandBuffer(),
      let commands = job.makeComputeCommandEncoder()
    else { throw Failure.render }
    commands.setComputePipelineState(gpu.pipeline)
    commands.setTexture(input, index: 0)
    commands.setTexture(output, index: 1)
    commands.setBuffer(gpu.table, offset: 0, index: 0)
    commands.setBytes(&backingScale, length: MemoryLayout<Float>.size, index: 1)
    commands.dispatchThreads(
      area.size,
      threadsPerThreadgroup: MTLSize(
        width: gpu.pipeline.threadExecutionWidth, height: 4, depth: 1))
    commands.endEncoding()
    job.commit()
    job.waitUntilCompleted()
    guard job.status == .completed else { throw Failure.render }
    let stride = output.width * 4
    var data = Data(count: stride * output.height)
    data.withUnsafeMutableBytes {
      output.getBytes($0.baseAddress!, bytesPerRow: stride, from: area, mipmapLevel: 0)
    }
    guard let provider = CGDataProvider(data: data as CFData),
      let image = CGImage(
        width: output.width, height: output.height, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: stride, space: colorSpace,
        bitmapInfo: .init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { throw Failure.render }
    return image
  }
}
