import Metal
import MetalKit
import PocketXRCore
import QuartzCore
import simd
import UIKit

/// Android 1.6.37: what the wallpaper is ready to draw. Made off the main thread by `WallpaperStore`.
enum WallpaperLoaded {
    case none(line: String)
    /// A painted scene: its picture (rgba16Float, rows from the top) and its stars.
    case painted(scene: Wallpaper.Scene, width: Int, height: Int, pixels: Data, stars: [SIMD4<Float>], line: String)
    /// Your picture: a panorama all around, or a curved screen ahead lit by its own `ambient` colour.
    case picture(image: CGImage, panorama: Bool, frame: Wallpaper.Frame, ambient: SIMD3<Float>, line: String)

    var line: String {
        switch self {
        case .none(let l), .painted(_, _, _, _, _, let l), .picture(_, _, _, _, let l): return l
        }
    }
}

/// Paints a scene or reads your picture when the wallpaper setting changes, and keeps the result for the views. A
/// painted scene is kept in the app's caches (painted again only when its look changes, `Painter.version`), so a
/// scene chosen before shows at once.
@MainActor
final class WallpaperStore: ObservableObject {
    static let shared = WallpaperStore()

    /// What is drawn now; a new value means the views upload it.
    @Published private(set) var loaded: WallpaperLoaded = .none(line: Wallpaper.line(Wallpaper.Settings()))
    /// Bumped with every new `loaded`, so a view can tell it changed.
    private(set) var generation = 0
    private(set) var settings = Wallpaper.Settings()
    private var asked = 0

    /// Your picture's longest side, pixels: a panorama of 4096 by 2048 is 11 pixels a degree, a screen ahead about 37.
    nonisolated static let maxSide: CGFloat = 4096

    nonisolated static var pictureURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("wallpaper")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("picture.jpg")
    }

    /// The brightness, 0 to 1.
    var gain: Float { Float(Wallpaper.brightness(settings.brightness)) / 100 }

    /// Makes what `s` shows. `force`: read your picture again (a new one was chosen).
    func request(_ s: Wallpaper.Settings, force: Bool = false) {
        let old = settings
        settings = s
        // Only the brightness changed: the same pixels stay on the GPU.
        let samePixels = !force && generation > 0 && old.scene == s.scene && (s.scene != .picture || old.pictureDeg == s.pictureDeg)
        if samePixels {
            if old != s { AppLog.line(Wallpaper.line(s, picture: pictureWhat)) }
            return
        }
        asked += 1
        let ticket = asked
        Task.detached(priority: .userInitiated) {
            let made = Self.make(s)
            await MainActor.run {
                let store = WallpaperStore.shared
                guard ticket == store.asked else { return }
                store.loaded = made
                store.generation += 1
                AppLog.line(made.line)
            }
        }
    }

    private var pictureWhat: String? {
        if case .picture(_, _, _, _, let l) = loaded, let r = l.range(of: "(") { return String(l[r.upperBound...].prefix { $0 != ")" }) }
        return nil
    }

    nonisolated private static func make(_ s: Wallpaper.Settings) -> WallpaperLoaded {
        switch s.scene {
        case .none: return .none(line: Wallpaper.line(s))
        case .picture: return pictureOf(s)
        default:
            let w = Wallpaper.Painter.width, h = Wallpaper.Painter.height
            let start = Date()
            let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("wallpaper-\(s.scene.rawValue)-v\(Wallpaper.Painter.version).rgba16f")
            var how: String
            let pixels: Data
            if let d = try? Data(contentsOf: cache), d.count == w * h * 8 {
                pixels = d
                how = "from the cache"
            } else {
                let px = Wallpaper.Painter.rgba16f(s.scene, width: w, height: h)
                pixels = px.withUnsafeBufferPointer { Data(buffer: $0) }
                // Only one scene is kept: the others are painted again if chosen.
                if let old = try? FileManager.default.contentsOfDirectory(at: cache.deletingLastPathComponent(), includingPropertiesForKeys: nil) {
                    for f in old where f.lastPathComponent.hasPrefix("wallpaper-") { try? FileManager.default.removeItem(at: f) }
                }
                try? pixels.write(to: cache)
                how = "painted"
            }
            let stars = Wallpaper.Painter.stars(s.scene)
            how += String(format: " in %.2f s, %d stars", Date().timeIntervalSince(start), stars.count)
            return .painted(scene: s.scene, width: w, height: h, pixels: pixels, stars: stars, line: Wallpaper.line(s) + "; \(w)x\(h) \(how)")
        }
    }

    nonisolated private static func pictureOf(_ s: Wallpaper.Settings) -> WallpaperLoaded {
        guard FileManager.default.fileExists(atPath: pictureURL.path) else {
            return .none(line: Wallpaper.line(s) + "; no picture saved, so the room shows")
        }
        guard let img = UIImage(contentsOfFile: pictureURL.path)?.cgImage else {
            return .none(line: Wallpaper.line(s) + "; the saved picture could not be read")
        }
        let panorama = Wallpaper.isPanorama(width: img.width, height: img.height)
        let frame = Wallpaper.frame(width: img.width, height: img.height, widthDeg: s.pictureDeg)
        let what = "\(img.width)x\(img.height), " + (panorama ? "a 360 panorama all around"
            : String(format: "a screen ahead %.0f by %.0f degrees", frame.widthDeg, frame.heightDeg))
        return .picture(image: img, panorama: panorama, frame: frame, ambient: ambientOf(img), line: Wallpaper.line(s, picture: what))
    }

    /// The picture's average colour, a little of it: it lights the space around a picture that is not all around you.
    nonisolated static func ambientOf(_ img: CGImage) -> SIMD3<Float> {
        var px = [UInt8](repeating: 0, count: 16 * 16 * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            return true
        }
        let floor = Wallpaper.Painter.floor
        guard ok else { return SIMD3(repeating: floor) }
        var sum = SIMD3<Float>(0, 0, 0)
        for i in 0..<256 { sum += SIMD3(Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2])) / 255 }
        // How much of the picture's average colour lights the space around it; never black (the room would show).
        let k: Float = 0.3 / 256
        return simd_max(sum * k, SIMD3(repeating: floor))
    }

    /// Copies a picture (the photo picker's) into the app's own files, at most `maxSide` pixels on its longer side, and
    /// says its size.
    nonisolated static func savePicture(_ data: Data) -> (Int, Int)? {
        guard let image = UIImage(data: data) else { return nil }
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let k = min(1, maxSide / max(size.width, size.height))
        let out = CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let scaled = UIGraphicsImageRenderer(size: out, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: out)) }
        guard let jpeg = scaled.jpegData(compressionQuality: 0.92) else { return nil }
        do { try jpeg.write(to: pictureURL, options: .atomic) } catch { return nil }
        return (Int(out.width), Int(out.height))
    }

    /// A small picture of a scene for the phone's choices.
    private var thumbs = [Wallpaper.Scene: UIImage]()

    func thumbnail(_ scene: Wallpaper.Scene) -> UIImage? {
        if let t = thumbs[scene] { return t }
        let img: UIImage?
        switch scene {
        case .none: img = nil
        case .picture: img = UIImage(contentsOfFile: Self.pictureURL.path)?.preparingThumbnail(of: CGSize(width: 384, height: 192))
        default:
            // Twice the old size: Settings now shows the scenes as large tiles, and a small one looked soft.
            let w = 384, h = 192
            var px = Wallpaper.Painter.rgba8(scene, width: w, height: h)
            img = px.withUnsafeMutableBytes { buf -> UIImage? in
                guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                      let cg = ctx.makeImage() else { return nil }
                return UIImage(cgImage: cg)
            }
        }
        if let img { thumbs[scene] = img }
        return img
    }

    func forgetPictureThumbnail() { thumbs[.picture] = nil }
}

/// The GPU side shared by every Space view: the device, the two programs, and the textures of what is drawn now.
@MainActor
final class WallpaperGPU {
    static let shared = WallpaperGPU()

    let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var sky: MTLRenderPipelineState?
    private var starPipe: MTLRenderPipelineState?
    private var wrapSampler: MTLSamplerState?
    private(set) var texture: MTLTexture?
    private(set) var starBuffer: MTLBuffer?
    private(set) var starCount = 0
    private var uploaded = -1
    private var failed = false

    private init() {
        device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        guard let device else { return }
        do {
            let lib = try device.makeLibrary(source: Self.shaders, options: nil)
            let sd = MTLRenderPipelineDescriptor()
            sd.vertexFunction = lib.makeFunction(name: "skyV")
            sd.fragmentFunction = lib.makeFunction(name: "skyF")
            sd.colorAttachments[0].pixelFormat = .bgra8Unorm
            sky = try device.makeRenderPipelineState(descriptor: sd)
            let pd = MTLRenderPipelineDescriptor()
            pd.vertexFunction = lib.makeFunction(name: "starV")
            pd.fragmentFunction = lib.makeFunction(name: "starF")
            let c = pd.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            // Alpha 0 under premultiplied blending: each star's light is added to the sky's.
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add
            c.alphaBlendOperation = .add
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            starPipe = try device.makeRenderPipelineState(descriptor: pd)
            let s = MTLSamplerDescriptor()
            s.minFilter = .linear
            s.magFilter = .linear
            s.mipFilter = .linear
            s.sAddressMode = .repeat
            s.tAddressMode = .clampToEdge
            wrapSampler = device.makeSamplerState(descriptor: s)
        } catch {
            failed = true
            AppLog.line("wallpaper: the GPU programs failed: \(error)")
        }
    }

    var queueReady: MTLCommandQueue? { failed ? nil : queue }

    /// Puts what the store made on the GPU, once a change.
    func sync() {
        let store = WallpaperStore.shared
        guard let device, store.generation != uploaded else { return }
        uploaded = store.generation
        texture = nil
        starBuffer = nil
        starCount = 0
        switch store.loaded {
        case .none: break
        case .painted(_, let w, let h, let pixels, let stars, _):
            // Half floats: the scenes' dark gradients would show steps at 8 bits. Always enlarged on the glasses, so no
            // mipmaps.
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
            d.usage = .shaderRead
            if let t = device.makeTexture(descriptor: d) {
                pixels.withUnsafeBytes { buf in
                    t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: buf.baseAddress!, bytesPerRow: w * 8)
                }
                texture = t
            }
            if !stars.isEmpty {
                starBuffer = stars.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: []) }
                starCount = stars.count
            }
        case .picture(let image, _, _, _, _):
            // A picture can be finer than the glasses' pixels (a narrow screen of a big photo): mipmaps.
            let loader = MTKTextureLoader(device: device)
            texture = try? loader.newTexture(cgImage: image, options: [
                .SRGB: false, .generateMipmaps: true,
                .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
                .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue),
            ])
        }
    }

    struct SkyUniforms {
        var inv: simd_float4x4
        var gain: Float
        var mode: Int32
        var half: SIMD2<Float>
        var ambient: SIMD3<Float>
    }

    struct StarUniforms {
        var vp: simd_float4x4
        var gain: Float
        var size: Float
    }

    /// A star's point, pixels: its soft dot fits inside with room to move between pixels.
    static let starPointPx: Float = 5

    /// Draws one eye's wallpaper into `pass`: `vp` is the eye's projection times the head's turn (no position: the
    /// wallpaper is at infinity, so only the head's turn moves it, and both eyes see it at the same place).
    func encode(_ enc: MTLRenderCommandEncoder, vp: simd_float4x4) {
        guard let sky, let texture, let wrapSampler else { return }
        let store = WallpaperStore.shared
        var u = SkyUniforms(inv: vp.inverse, gain: store.gain, mode: 0, half: .zero, ambient: .zero)
        if case .picture(_, let panorama, let frame, let ambient, _) = store.loaded {
            u.mode = panorama ? 1 : 2
            u.half = SIMD2(Float(frame.widthDeg / 2 * .pi / 180), Float(frame.heightDeg / 2 * .pi / 180))
            u.ambient = ambient
        }
        enc.setRenderPipelineState(sky)
        enc.setVertexBytes(&u, length: MemoryLayout<SkyUniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<SkyUniforms>.stride, index: 0)
        enc.setFragmentTexture(texture, index: 0)
        enc.setFragmentSamplerState(wrapSampler, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        if let starPipe, let starBuffer, starCount > 0 {
            var s = StarUniforms(vp: vp, gain: store.gain, size: Self.starPointPx)
            enc.setRenderPipelineState(starPipe)
            enc.setVertexBuffer(starBuffer, offset: 0, index: 0)
            enc.setVertexBytes(&s, length: MemoryLayout<StarUniforms>.stride, index: 1)
            enc.setVertexTexture(texture, index: 0)
            enc.setVertexSamplerState(wrapSampler, index: 0)
            enc.setFragmentBytes(&s, length: MemoryLayout<StarUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: starCount)
        }
    }

    /// Android's WallpaperGl shaders in Metal. Sky: each pixel's direction from the inverse of the turn and the
    /// projection, so it needs no mesh and has no seams. Painted: the scene's picture (wrapping left to right).
    /// Panorama: the same with the photo, its mipmaps chosen from derivatives that do not jump where the picture wraps.
    /// Framed: the photo as a curved screen ahead (part of a cylinder around you), its edge smoothed, and around it the
    /// photo's own colour, darker, glowing near the edge so the picture seems to light the space. A little noise breaks
    /// the 8 bit steps of the glasses' panels. Stars: each a soft point at its direction, hidden behind hills.
    static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    struct SkyU { float4x4 inv; float gain; int mode; float2 halfSize; float3 ambient; };
    struct SkyOut { float4 position [[position]]; float3 dir; };

    vertex SkyOut skyV(uint vid [[vertex_id]], constant SkyU& u [[buffer(0)]]) {
        float2 ndc = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
        float4 a = u.inv * float4(ndc, 1.0, 1.0);
        SkyOut o;
        o.position = float4(ndc, 0.0, 1.0);
        o.dir = a.xyz / a.w;
        return o;
    }

    fragment float4 skyF(SkyOut in [[stage_in]], constant SkyU& u [[buffer(0)]],
                         texture2d<float> tex [[texture(0)]], sampler s [[sampler(0)]]) {
        float3 d = normalize(in.dir);
        float yaw = atan2(d.x, -d.z);
        float pitch = asin(clamp(d.y, -1.0, 1.0));
        float3 c;
        if (u.mode == 2) {
            // On a cylinder around you: across, the arc; up, the height where the direction meets it.
            float up = d.y / max(length(d.xz), 1e-4);
            float2 uv = float2(yaw / (2.0 * u.halfSize.x) + 0.5, 0.5 - up / (2.0 * tan(u.halfSize.y)));
            float e = max(abs(yaw) - u.halfSize.x, abs(pitch) - u.halfSize.y);
            float3 pic = tex.sample(s, clamp(uv, 0.0, 1.0)).rgb;
            float inside = 1.0 - smoothstep(-0.0015, 0.0015, e);
            float3 around = u.ambient * (0.3 + 0.7 * exp(-max(e, 0.0) * 4.0));
            c = mix(around, pic, inside);
        } else {
            float2 uv = float2(yaw / (2.0 * M_PI_F) + 0.5, 0.5 - pitch / M_PI_F);
            if (u.mode == 1) {
                float2 uv2 = float2(fract(uv.x + 0.5), uv.y);
                float2 dx = dfdx(uv);
                float2 dy = dfdy(uv);
                float2 dx2 = dfdx(uv2);
                float2 dy2 = dfdy(uv2);
                if (abs(dx2.x) < abs(dx.x)) dx.x = dx2.x;
                if (abs(dy2.x) < abs(dy.x)) dy.x = dy2.x;
                c = tex.sample(s, uv, gradient2d(dx, dy)).rgb;
            } else {
                c = tex.sample(s, uv).rgb;
            }
        }
        float n = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715))));
        return float4(max(c * u.gain + (n - 0.5) / 255.0, 0.0), 1.0);
    }

    struct StarU { float4x4 vp; float gain; float size; };
    struct StarOut { float4 position [[position]]; float size [[point_size]]; float light; };

    vertex StarOut starV(uint vid [[vertex_id]], const device float4* pts [[buffer(0)]], constant StarU& u [[buffer(1)]],
                         texture2d<float> tex [[texture(0)]], sampler s [[sampler(0)]]) {
        float4 p = pts[vid];
        float3 d = p.xyz;
        StarOut o;
        o.position = u.vp * float4(d * 10.0, 1.0);
        float2 uv = float2(atan2(d.x, -d.z) / (2.0 * M_PI_F) + 0.5, 0.5 - asin(clamp(d.y, -1.0, 1.0)) / M_PI_F);
        o.light = p.w * u.gain * tex.sample(s, uv, level(0.0)).a;
        o.size = u.size;
        return o;
    }

    fragment float4 starF(StarOut in [[stage_in]], float2 pc [[point_coord]], constant StarU& u [[buffer(0)]]) {
        float2 p = (pc - 0.5) * u.size;
        float l = in.light * exp(-dot(p, p) / 0.6);
        if (l < 0.001) discard_fragment();
        return float4(l, l, l * 1.05, 0.0);
    }
    """
}

/// The wallpaper behind one Space view's windows: a Metal layer drawn first each frame, in step with the windows'
/// transforms (it presents with Core Animation's transaction).
final class WallpaperLayer: CAMetalLayer {
    override init() {
        super.init()
        device = WallpaperGPU.shared.device
        pixelFormat = .bgra8Unorm
        framebufferOnly = true
        isOpaque = true
        presentsWithTransaction = true
        backgroundColor = UIColor.black.cgColor
        zPosition = -10000
        isHidden = true
        actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "hidden": NSNull()]
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    private var lastLine = ""

    /// Draws the wallpaper for a view of `fovYDeg` looking along `turn` (the head against the level room); hides
    /// itself when there is none.
    @MainActor func render(fovYDeg: Double, turn: Quat) {
        let gpu = WallpaperGPU.shared
        gpu.sync()
        let on = WallpaperStore.shared.settings.on && gpu.texture != nil
        if isHidden == on { isHidden = !on }
        guard on, let queue = gpu.queueReady else { return }
        let size = CGSize(width: bounds.width * contentsScale, height: bounds.height * contentsScale)
        guard size.width >= 1, size.height >= 1 else { return }
        if drawableSize != size { drawableSize = size }
        guard let drawable = nextDrawable(), let cb = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let p = SpaceMath.perspective(fovYDeg: fovYDeg, aspect: Double(size.width / size.height))
        gpu.encode(enc, vp: p * SpaceMath.view(head: turn, eyeX: 0))
        enc.endEncoding()
        cb.commit()
        cb.waitUntilScheduled()
        drawable.present()
        let line = WallpaperStore.shared.loaded.line
        if line != lastLine {
            lastLine = line
            AppLog.line("wallpaper: drawn on a \(Int(size.width))x\(Int(size.height)) view")
        }
    }
}
