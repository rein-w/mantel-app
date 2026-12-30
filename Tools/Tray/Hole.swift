import AppKit
import Metal
import QuartzCore
import simd

// The hole: a pocket of limbo, drawn as one signed-distance shape so a round hole can stretch into a panel.
// The shape and its light live in the shader at the bottom; the Swift only feeds it and decides when to draw.

struct HoleState: Equatable {
  /// The hole's rect in points within the view, origin bottom left.
  var body: CGRect
  /// body.width / 2 when round, 28 for a panel.
  var corner: CGFloat
  /// 0 a point (nothing drawn), 1 fully open. May overshoot slightly.
  var open: CGFloat = 1
  /// 0 at rest, 1 when something is right above it.
  var pull: CGFloat = 0
  /// Where the pull comes from, in view points. Also where a gulp's pulse starts.
  /// Keep it while `pull` or `gulp` fades, or the light jumps to the top.
  var toward: CGPoint?
  /// 1 at the instant something is swallowed, decaying to 0.
  var gulp: CGFloat = 0
}

/// The numbers worth touching. Times in seconds.
enum HoleTuning {
  /// One turn of the light at rest.
  static let turn: Double = 16
  /// How many times faster it turns at full pull, and just after a gulp.
  static let pullRush: Double = 3.5
  static let gulpRush: Double = 2.5
  /// Turning continues this long after the last change, then eases to a standstill over `settle`.
  static let restAfter: Double = 6
  static let settle: Double = 2.4
  static let wake: Double = 0.35
}

final class HoleView: NSView {
  /// Room round the body for the glow. Nothing is drawn further out than this.
  static let margin: CGFloat = 36

  var state = HoleState(body: .zero, corner: 0) {
    didSet {
      guard state != oldValue else { return }
      lastChange = CACurrentMediaTime()
      setNeedsRedraw()
    }
  }

  /// Reduce Motion or idle: the light does not turn, and drawing happens only when the state changes.
  var isStill = false {
    didSet {
      guard isStill != oldValue else { return }
      if isStill { energy = 0 } else { lastChange = CACurrentMediaTime() }
      setNeedsRedraw()
    }
  }

  /// Compiles the shader ahead of time (tens of milliseconds) so the first tray opens without a hitch.
  static func prepare() { _ = HoleRenderer.shared }

  /// Offscreen, same shader. Premultiplied alpha, sRGB.
  static func picture(
    _ state: HoleState, size: CGSize, scale: CGFloat, time: Double, isDark: Bool, moreContrast: Bool
  ) -> CGImage? {
    let look = HoleLook(phase: time / HoleTuning.turn, isDark: isDark, moreContrast: moreContrast, isStill: false)
    if let renderer = HoleRenderer.shared {
      return renderer.picture(state, size: size, scale: scale, look: look)
    }
    return HolePlain.picture(state, size: size, scale: scale, look: look)
  }

  // MARK: Drawing

  private var phase = 0.0       // turns
  private var energy = 0.0      // 0 standing still, 1 turning freely
  private var lastChange = 0.0
  private var lastTick: Double?
  private var isDirty = true
  private var drewWhileHidden = false
  private var link: CADisplayLink?
  private var watchers: [NSObjectProtocol] = []

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .duringViewResize
  }

  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  override var isOpaque: Bool { false }
  override var wantsUpdateLayer: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func makeBackingLayer() -> CALayer {
    guard let renderer = HoleRenderer.shared else {
      let plain = CAShapeLayer()
      plain.actions = ["path": NSNull(), "strokeColor": NSNull(), "contents": NSNull()]
      return plain
    }
    let metal = CAMetalLayer()
    metal.device = renderer.device
    metal.pixelFormat = HoleRenderer.format
    metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    metal.isOpaque = false
    metal.framebufferOnly = true
    metal.maximumDrawableCount = 3
    metal.contentsGravity = .bottomLeft
    metal.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
    return metal
  }

  override func updateLayer() { if isDirty { draw(inStepWithWindow: true) } }

  /// Drawn together with the new size, not a frame behind it. When both change, set the state first.
  override func setFrameSize(_ size: NSSize) {
    let changed = size != frame.size
    super.setFrameSize(size)
    if changed, window != nil { draw(inStepWithWindow: true) }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    link?.invalidate()
    link = nil
    watchers.forEach(NotificationCenter.default.removeObserver)
    watchers.removeAll()
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    guard let window else { return }

    let link = displayLink(target: Ticker(self), selector: #selector(Ticker.tick(_:)))
    link.isPaused = true
    link.add(to: .main, forMode: .common)
    self.link = link

    watchers = [
      NotificationCenter.default.addObserver(
        forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.setNeedsRedraw() }
      }
    ]
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(optionsChanged),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    lastChange = CACurrentMediaTime()
    setNeedsRedraw()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    setNeedsRedraw(now: true)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    setNeedsRedraw()
  }

  @objc private func optionsChanged() { setNeedsRedraw() }

  private var isOnScreen: Bool { window?.occlusionState.contains(.visible) ?? false }

  private func setNeedsRedraw(now: Bool = false) {
    isDirty = true
    guard window != nil else { return }
    if isOnScreen {
      if now { draw(inStepWithWindow: true) }
      guard let link, link.isPaused else { return }
      lastTick = nil
      link.isPaused = false
    } else if !drewWhileHidden {
      // No display link runs for a hidden window, so draw here: the picture is ready before the
      // window appears. Once per pass of the run loop is enough.
      drewWhileHidden = true
      draw(inStepWithWindow: true)
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        drewWhileHidden = false
        if isDirty, !isOnScreen { draw(inStepWithWindow: true) }
      }
    }
  }

  fileprivate func tick(_ link: CADisplayLink) {
    guard isOnScreen else {
      link.isPaused = true
      return
    }
    // While nothing is changing the light drifts slowly, and 60 is plenty.
    let busy = link.timestamp - lastChange < 0.5
    let range = CAFrameRateRange(minimum: 30, maximum: busy ? 120 : 60, preferred: busy ? 120 : 60)
    if link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }

    let dt = lastTick.map { min(max(link.timestamp - $0, 0), 0.05) } ?? 0
    lastTick = link.timestamp
    let moving = advance(by: dt, now: link.timestamp)
    if isDirty || moving { draw(inStepWithWindow: false) }
    if !moving, !isDirty { link.isPaused = true }
  }

  /// Moves the light on. Returns false once it has come to rest.
  func advance(by dt: Double, now: Double) -> Bool {
    guard !isStill else { return false }
    let awake = now - lastChange < HoleTuning.restAfter
    if awake {
      energy = min(energy + dt / HoleTuning.wake, 1)
    } else {
      energy = max(energy - dt / HoleTuning.settle, 0)
    }
    let ease = energy * energy * (3 - 2 * energy)
    let rush = 1 + HoleTuning.pullRush * Double(min(max(state.pull, 0), 1))
      + HoleTuning.gulpRush * Double(min(max(state.gulp, 0), 1))
    phase = (phase + dt * ease * rush / HoleTuning.turn).truncatingRemainder(dividingBy: 1)
    return awake || energy > 0
  }

  private func draw(inStepWithWindow inStep: Bool) {
    let look = HoleLook(
      phase: phase,
      isDark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
      moreContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
      isStill: isStill)
    if let plain = layer as? CAShapeLayer {
      isDirty = false
      HolePlain.fill(plain, state, look)
      return
    }
    guard let metal = layer as? CAMetalLayer, let renderer = HoleRenderer.shared else { return }
    let scale = window?.backingScaleFactor ?? 2
    let pixels = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    guard pixels.width >= 1, pixels.height >= 1 else { return }
    if metal.contentsScale != scale { metal.contentsScale = scale }
    if metal.drawableSize != pixels { metal.drawableSize = pixels }
    if metal.presentsWithTransaction != inStep { metal.presentsWithTransaction = inStep }
    guard let drawable = metal.nextDrawable(), let commands = renderer.queue.makeCommandBuffer() else { return }
    renderer.encode(state, scale: scale, look: look, into: drawable.texture, commands)
    if inStep {
      commands.commit()
      commands.waitUntilScheduled()
      drawable.present()
    } else {
      commands.present(drawable)
      commands.commit()
    }
    isDirty = false
  }

  /// A display link holds on to its target, so it gets this instead of the view.
  private final class Ticker: NSObject {
    weak var view: HoleView?
    init(_ view: HoleView) { self.view = view }
    @objc func tick(_ link: CADisplayLink) {
      if let view { view.tick(link) } else { link.invalidate() }
    }
  }
}

// MARK: - Metal

struct HoleLook {
  var phase: Double
  var isDark: Bool
  var moreContrast: Bool
  var isStill: Bool
}

final class HoleRenderer {
  static let shared = HoleRenderer()
  static let format = MTLPixelFormat.bgra8Unorm

  let device: any MTLDevice
  let queue: any MTLCommandQueue
  private let pipeline: any MTLRenderPipelineState

  /// Mirrors `Hole` in the shader.
  private struct Uniforms {
    var centre: SIMD2<Float>
    var half: SIMD2<Float>
    var lean: SIMD2<Float>
    var height: Float
    var scale: Float
    var corner: Float
    var round: Float
    var open: Float
    var pull: Float
    var gulp: Float
    var gulpAt: Float
    var phase: Float
    var dark: Float
    var contrast: Float
    var still: Float
  }

  private init?() {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
    do {
      let library = try device.makeLibrary(source: holeShader, options: nil)
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = library.makeFunction(name: "holeVertex")
      descriptor.fragmentFunction = library.makeFunction(name: "holeFragment")
      descriptor.colorAttachments[0].pixelFormat = Self.format
      pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    } catch {
      NSLog("Hole: no shader, drawing plainly instead. \(error)")
      return nil
    }
    self.device = device
    self.queue = queue
  }

  func encode(
    _ state: HoleState, scale: CGFloat, look: HoleLook, into texture: any MTLTexture, _ commands: any MTLCommandBuffer
  ) {
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    pass.colorAttachments[0].storeAction = .store
    guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
    defer { encoder.endEncoding() }
    guard state.open > 0.001, state.body.width > 0, state.body.height > 0 else { return }

    let open = Float(min(state.open, 1.3))
    let half = SIMD2(Float(state.body.width), Float(state.body.height)) / 2
    let least = min(half.x, half.y)
    let corner = min(Float(state.corner), least)
    let centre = SIMD2(Float(state.body.midX), Float(state.body.midY))
    var lean = SIMD2<Float>(0, 1)
    if let toward = state.toward {
      let way = SIMD2(Float(toward.x), Float(toward.y)) - centre
      let far = simd_length(way)
      // Straight above the middle there is no direction to lean in; fade rather than flip.
      lean = far > 0.01 ? way / far * min(far / 24, 1) : .zero
    }
    var uniforms = Uniforms(
      centre: centre, half: half, lean: lean,
      height: Float(texture.height) / Float(scale), scale: Float(scale),
      corner: corner, round: simd_smoothstep(0.35, 1, corner / least),
      open: open,
      pull: min(max(Float(state.pull), 0), 1.2), gulp: min(max(Float(state.gulp), 0), 1),
      gulpAt: simd_length(lean) > 0.01 ? atan2(lean.y, lean.x) : .pi / 2,
      phase: Float(look.phase.truncatingRemainder(dividingBy: 1)),
      dark: look.isDark ? 1 : 0, contrast: look.moreContrast ? 1 : 0, still: look.isStill ? 1 : 0)
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
  }

  func picture(_ state: HoleState, size: CGSize, scale: CGFloat, look: HoleLook) -> CGImage? {
    let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
    guard width > 0, height > 0 else { return nil }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: Self.format, width: width, height: height, mipmapped: false)
    descriptor.usage = .renderTarget
    descriptor.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: descriptor), let commands = queue.makeCommandBuffer()
    else { return nil }
    encode(state, scale: scale, look: look, into: texture, commands)
    commands.commit()
    commands.waitUntilCompleted()
    let row = width * 4
    var bytes = [UInt8](repeating: 0, count: row * height)
    texture.getBytes(&bytes, bytesPerRow: row, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    guard let provider = CGDataProvider(data: Data(bytes) as CFData),
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: space,
      bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }
}

// MARK: - Without Metal

/// A plain dark shape with an orange line, for the rare Mac or virtual machine without Metal.
enum HolePlain {
  static func path(_ state: HoleState) -> CGPath {
    let open = min(max(state.open, 0), 1.3)
    let width = state.body.width * open, height = state.body.height * open
    guard width > 2, height > 2 else { return CGMutablePath() }
    let rect = CGRect(x: state.body.midX - width / 2, y: state.body.midY - height / 2, width: width, height: height)
      .insetBy(dx: 1, dy: 1)
    let corner = min(state.corner * open, min(rect.width, rect.height) / 2)
    return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
  }

  static func line(_ look: HoleLook) -> CGColor {
    look.isDark
      ? CGColor(srgbRed: 0.949, green: 0.416, blue: 0.247, alpha: 1)
      : CGColor(srgbRed: 0.910, green: 0.333, blue: 0.169, alpha: 1)
  }

  static let void = CGColor(srgbRed: 0.035, green: 0.031, blue: 0.039, alpha: 1)

  static func fill(_ layer: CAShapeLayer, _ state: HoleState, _ look: HoleLook) {
    layer.path = path(state)
    layer.fillColor = void
    layer.strokeColor = line(look)
    layer.lineWidth = look.moreContrast ? 2.5 : 1.5 + min(max(state.pull, state.gulp), 1)
  }

  static func picture(_ state: HoleState, size: CGSize, scale: CGFloat, look: HoleLook) -> CGImage? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()),
        bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let layer = CAShapeLayer()
    fill(layer, state, look)
    context.scaleBy(x: scale, y: scale)
    layer.render(in: context)
    return context.makeImage()
  }
}

// MARK: - Shader

private let holeShader = """
#include <metal_stdlib>
using namespace metal;

struct Hole {
  float2 centre, half_, lean;
  float height, scale, corner, round, open, pull, gulp, gulpAt, phase, dark, contrast, still;
};

vertex float4 holeVertex(uint id [[vertex_id]]) {
  return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
}

// Family colours. Light is added up as a brightness and only then given a colour.
constant float3 ember  = float3(0.62, 0.16, 0.06);
constant float3 orange = float3(0.949, 0.416, 0.247);
constant float3 cream  = float3(1.0, 0.90, 0.80);
constant float3 blue   = float3(0.357, 0.608, 1.0);
constant float3 dusk   = float3(0.36, 0.52, 0.78);

static float hash(float3 p) {
  p = fract(p * 0.1031);
  p += dot(p, p.zyx + 31.32);
  return fract((p.x + p.y) * p.z);
}

static float noise(float3 p) {
  float3 i = floor(p), f = p - i;
  f = f * f * f * (f * (f * 6 - 15) + 10);
  float4 a = float4(hash(i), hash(i + float3(1,0,0)), hash(i + float3(0,1,0)), hash(i + float3(1,1,0)));
  float4 b = float4(hash(i + float3(0,0,1)), hash(i + float3(1,0,1)), hash(i + float3(0,1,1)), hash(i + float3(1,1,1)));
  float4 c = mix(a, b, f.z);
  return mix(mix(c.x, c.y, f.x), mix(c.z, c.w, f.x), f.y);
}

static float box(float2 p, float2 h, float r) {
  float2 q = abs(p) - h + r;
  return length(max(q, 0)) + min(max(q.x, q.y), 0.0) - r;
}

// How far round the edge a point is, 0 to 2 pi anticlockwise from the right, by distance along the
// edge rather than by angle, so light keeps one speed along straights and corners alike.
static float around(float2 p, float2 h, float r) {
  float2 a = abs(p), c = h - r, q = a - c;
  float bend = r * M_PI_2_F, quarter = c.y + bend + c.x, u;
  if (q.x > 0 && q.y > 0) u = c.y + r * atan2(q.y, q.x);
  else if (q.x > q.y)     u = min(a.y, c.y);
  else                    u = c.y + bend + c.x - min(a.x, c.x);
  if (p.x < 0) u = 2 * quarter - u;
  if (p.y < 0) u = 4 * quarter - u;
  return u / quarter * M_PI_2_F;
}

// Threads of light drawn out along the flow, finer across it.
static float threads(float angle, float across, float fine) {
  float2 way = float2(cos(angle), sin(angle));
  float n = noise(float3(way * 1.5, across * fine)) * 0.62 + noise(float3(way * 3.1 + 7, across * fine * 2.3)) * 0.38;
  return smoothstep(0.28, 0.80, n);
}

static float3 paint(float light, float far, float dark) {
  // Dim light is ember, middling is the family orange, only the very hottest goes cream.
  float3 c = mix(mix(orange, ember, dark), orange, smoothstep(0.0, 0.45, light));
  float hot = smoothstep(0.9, 2.6, light) * 0.8;
  c = mix(c, cream, hot);
  // On the way to blue it passes through a warm grey; straight from orange it would turn purple.
  float3 b = mix(mix(dusk, blue, smoothstep(0.3, 1.1, light)), float3(0.86, 0.93, 1), hot), between = mix(float3(0.80, 0.68, 0.63), cream, hot);
  return far < 0.5 ? mix(c, between, smoothstep(0.0, 0.5, far)) : mix(between, b, smoothstep(0.5, 1.0, far));
}

fragment float4 holeFragment(float4 at [[position]], constant Hole &u [[buffer(0)]]) {
  float2 p = float2(at.x, u.height * u.scale - at.y) / u.scale - u.centre;
  float open = u.open, small = saturate(open);
  // A closing panel rounds off and evens out as it shrinks, so it always ends as a point.
  float2 h = u.half_ * open;
  h = mix(float2(min(h.x, h.y)), h, smoothstep(0.05, 0.75, small));
  float least = min(h.x, h.y);
  float r = min(mix(least, u.corner * open, smoothstep(0.05, 1.0, small)), least);
  float roundness = u.round;

  // Lean. A round hole is drawn out into an egg; a panel keeps its shape and swells where it is pulled.
  float reach = length(h * u.lean) + 0.001, pull = u.pull * small;
  float2 side = float2(-u.lean.y, u.lean.x);
  float near = smoothstep(-0.9, 1.5, dot(p, u.lean) / reach), across = dot(p, side) / (0.62 * least + 0.001);
  float swell = mix(3.0 + 5.0 * near * exp(-across * across), 2.0 + 9.0 * near, roundness);
  float2 q = p - u.lean * pull * swell;
  q += side * dot(q, side) * pull * 0.10 * near * roundness;
  q /= 1.0 + 0.035 * sin(u.gulp * M_PI_F) * (1 - u.still);

  float d = box(q, h, r);
  if (d > 36) return 0;
  float angle = around(q, h, r);
  float inside = -d;
  float2 out = normalize(q / h + 1e-5);
  float edge = saturate(0.5 - d * u.scale);

  // Small holes have thinner light, so the last moment is an ember and not a blob.
  float size = saturate(least / 40.0), thin = mix(0.35, 1.0, size);
  float turn = u.phase * 2 * M_PI_F;

  // One side always comes towards you (bright, warm), the other goes away (dim, a little blue).
  float approach = 0.5 + 0.5 * dot(out, normalize(float2(-0.82, 0.57)));
  float warm = mix(mix(0.12, 0.30, roundness), 1.0, approach * approach);
  float far = smoothstep(0.40, 0.04, approach) * 0.92;
  // And a crest turns slowly with the flow.
  float crest = pow(0.5 + 0.5 * cos(angle - turn - 2.2), 3.0) * mix(0.45, 1.0, approach);

  float toward = 0.5 + 0.5 * dot(out, u.lean);
  float eager = pull * pow(toward, 3.0);
  // The light gathers on the side the pull comes from and thins on the other.
  float power = (warm * 0.8 + crest * 0.45) * (1 + 0.25 * pull - 0.70 * pull * (1 - toward)) + eager * 1.25;

  // Gulp: a bright head runs once round with the flow, trailing light.
  float gone = 1 - u.gulp, alive = smoothstep(0.0, 0.3, u.gulp);
  float run = u.gulpAt + (1 - (1 - gone) * (1 - gone)) * 2 * M_PI_F;
  float behind = fract((run - angle) / (2 * M_PI_F));
  float comet = exp(-behind * 7.0) + exp(-(1 - behind) * 24.0);
  comet = mix(comet, 0.45, u.still) * alive;
  power += comet * 1.5;
  far *= 1 - saturate(comet + eager);

  float o = max(d, 0.0), in_ = max(inside, 0.0), within = step(0.0, inside);

  // The horizon: light held right at the brink. A hairline on the far side, a full stroke on the near one.
  float w = (0.65 + 0.55 * saturate(power * 0.7)) * thin;
  float brink = exp(-pow((d - 0.4 * thin) / w, 2.0)) * (mix(0.12, 0.35, roundness) + 1.25 * power);

  // Round it, light being drawn in: threads that wind towards the brink and brighten as they near it.
  // It is a crescent, wide on the near side; round a panel it keeps closer to the edge.
  float wide = mix(4.0, 11.5, approach * approach) * mix(0.85, 1.0, roundness) * thin * (1 + 0.45 * eager + 0.35 * comet);
  wide = mix(wide, 11.0 * thin, eager * 0.7);
  float swirl = angle - turn + log(1 + o / 9.0) * 1.6;
  float flow = d > -1 ? threads(swirl, o / thin, mix(0.15, 0.10, saturate(o / 24))) : 0;
  float window = pow(saturate(1 - o / 34.0), 1.5);
  float disc = exp(-o / wide) * (0.30 + 0.85 * flow) * power * window * (1 - within);

  // Inside it is over at once. Only the wall facing the light catches a little, then again further down.
  float facing = 1 - approach;
  float well = exp(-in_ / (2.2 * thin)) * power * 0.5;
  float steps = 0;
  for (int i = 1; i <= 3 && d < 1; i++) {
    float drop = i * 8.5 * thin, sunk = least > drop + 6 ? 1.0 : 0.0;
    float e = -box(q - float2(-1, 1) * 1.1 * i * thin, max(h - drop, 1.0), max(r - drop * 0.75, 2.0));
    float lip = exp(-pow(e / (1.3 + 0.9 * i), 2.0)) + 0.5 * exp(-max(-e, 0.0) / 5.0) * step(e, 0.0);
    if (sunk * lip < 0.002) continue;
    steps += sunk * lip * exp2(-float(i)) * (0.4 + 0.6 * threads(angle - turn + i * 1.7, e, 0.1));
  }
  well += steps * (0.05 + 0.27 * facing * facing) * (1 + eager);

  float light = brink + disc + well * within;
  float3 deep = mix(float3(0.016, 0.014, 0.020), float3(0.040, 0.030, 0.036), exp(-in_ / 18.0));
  float glow = 1 - exp(-light * 1.35);
  float3 lit = paint(light, far, u.dark) * glow;

  // A soft shade, so the hole sits in the desktop rather than on it.
  float shade = exp(-o / 8.0) * window * mix(0.30, 0.45, u.dark) * size;
  float4 c = mix(float4(lit, glow + shade * (1 - glow)), float4(deep * (1 - glow) + lit, 1), edge);

  // Increase Contrast: one solid line, and no threads or colour changes to read past.
  if (u.contrast > 0.5) {
    float stroke = saturate((1.25 + 1.25 * saturate(eager + comet) - abs(d + 0.25)) * u.scale + 0.5);
    float3 solid = u.dark > 0.5 ? float3(1.0, 0.592, 0.463) : float3(0.910, 0.333, 0.169);
    c = float4(0, 0, 0, shade * (1 - edge));
    c = mix(c, float4(deep, 1), edge);
    c = mix(c, float4(solid, 1), stroke);
  }

  // Leaning and overshooting may carry the light outwards, but never past the room it has.
  c *= smoothstep(35.0, 25.0, box(p, u.half_, u.corner));
  c *= smoothstep(0.0, 0.06, open);

  // Dither, one step either way, so slow gradients never band.
  float n1 = fract(52.9829189 * fract(dot(at.xy, float2(0.06711056, 0.00583715))));
  float n2 = fract(52.9829189 * fract(dot(at.xy + 47.0, float2(0.06711056, 0.00583715))));
  c += (n1 + n2 - 1) / 255.0 * smoothstep(0.0, 0.02, c.a);
  c = saturate(c);
  return float4(min(c.rgb, c.a), c.a);
}
"""
