import AppKit
import EmulatorCore
import Metal
import QuartzCore
import SwiftUI

struct DisplayEffects: Codable, Equatable {
  var enabled = false
  var crop: Double?, detail: Double?
  var curve = 0.0, glow = 0.0, persistence = 0.0, mask = 0.0, composite = 0.0, grid = 0.0
  var red = 1.0, green = 1.0, blue = 1.0
}

@MainActor final class DisplayGPU {
  static let shared = DisplayGPU()
  let device: MTLDevice
  let queue: MTLCommandQueue
  let pipeline: MTLRenderPipelineState
  private init?() {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
      return nil
    }
    self.device = device
    self.queue = queue
    do {
      let lib = try device.makeLibrary(source: Self.shader, options: nil)
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = lib.makeFunction(name: "fullscreen")
      descriptor.fragmentFunction = lib.makeFunction(name: "picture")
      descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
      pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    } catch {
      Retro7800Log.error(error.localizedDescription)
      return nil
    }
  }

  private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 pos [[position]]; float2 uv; };
    vertex Vertex fullscreen(uint id [[vertex_id]]) {
      float2 uv=float2((id<<1)&2,id&2);
      return {float4(uv*float2(2,-2)+float2(-1,1),0,1),uv};
    }
    fragment float4 picture(Vertex v [[stage_in]], texture2d<float> tex [[texture(0)]],
         texture2d<float> old [[texture(1)]],constant float4 *params [[buffer(0)]]) {
      constexpr sampler sharp(filter::nearest,address::clamp_to_edge);
      constexpr sampler soft(filter::linear,address::clamp_to_edge);
      float4 fx=params[0],color=params[1],size=params[2];
      float2 p=v.uv*2-1;
      float2 uv=0.5+0.5*p*(1+fx.x*0.16*p.yx*p.yx);
      if (any(uv<0.0)||any(uv>1.0)) return float4(0,0,0,1);
      uv = mix(float2(params[3].x),float2(1.0-params[3].x),uv);
      float2 stepUV=1.0/size.xy;
      float2 dx=float2(stepUV.x,0),dy=float2(0,stepUV.y);
      float3 c=size.w>0.5 ? tex.sample(soft,uv).rgb:tex.sample(sharp,uv).rgb;
      c=mix(c,max(c,old.sample(sharp,uv).rgb),fx.z);
      float3 a=tex.sample(soft,uv-dx).rgb,b=tex.sample(soft,uv+dx).rgb;
      float3 halo=(a+b+tex.sample(soft,uv-dy).rgb+tex.sample(soft,uv+dy).rgb)*0.25;
      c=mix(c,0.5*c+0.5*float3(a.r,(a.g+b.g)*0.5,b.b),color.w);
      float contrast = length(c-halo);
      c += params[3].y*(c-halo)*(1.0-smoothstep(0.15,0.65,contrast));
      c+=fx.y*halo*halo*(1-c);
      uint stripe=uint(v.pos.x)%3;
      float3 triad=float3(stripe==0?1.0:0.55,stripe==1?1.0:0.55,stripe==2?1.0:0.55);
      float2 cell=fract(uv*size.xy);
      float grid=min(cell.x,cell.y)<0.16 ? 1.0-size.z*0.65:1.0;
      return float4(saturate(c*color.xyz*mix(float3(1),triad,fx.w)*grid),1);
    }
    """
}

@MainActor final class DisplaySurface {
  let layer = CAMetalLayer()
  private var previous: MTLTexture?
  // Two queued draws may each reference the preceding frame.
  private let slots = DispatchSemaphore(value: 2)
  private var textures = [MTLTexture?](repeating: nil, count: 3)
  private var cursor = 0
  private var gpu: DisplayGPU
  init?() {
    guard let gpu = DisplayGPU.shared else { return nil }
    self.gpu = gpu
    layer.device = gpu.device
    layer.pixelFormat = .bgra8Unorm
    layer.framebufferOnly = true
    layer.isOpaque = true
    layer.isHidden = true
  }
  func reset() {
    previous = nil
    textures = Array(repeating: nil, count: 3)
    layer.isHidden = true
  }
  func render(_ frame: VideoFrame, original: CGSize, options: Options) -> Bool {
    guard let f = options.display, f.enabled, layer.drawableSize.width >= 1,
      layer.drawableSize.height >= 1
    else { return false }
    guard slots.wait(timeout: .now()) == .success else { return previous != nil }
    var submitted = false
    defer { if !submitted { slots.signal() } }
    if textures[cursor]?.width != frame.width || textures[cursor]?.height != frame.height {
      let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm, width: frame.width, height: frame.height, mipmapped: false)
      desc.usage = .shaderRead
      textures[cursor] = gpu.device.makeTexture(descriptor: desc)
    }
    guard let image = textures[cursor], let command = gpu.queue.makeCommandBuffer(),
      let drawable = layer.nextDrawable()
    else { return false }
    frame.pixels.withUnsafeBytes { data in
      if let base = data.baseAddress {
        image.replace(
          region: MTLRegionMake2D(0, 0, frame.width, frame.height), mipmapLevel: 0, withBytes: base,
          bytesPerRow: frame.width * 4)
      }
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = drawable.texture
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store
    guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
    let params: [Float] = [
      Float(f.curve), Float(f.glow), Float(f.persistence), Float(f.mask),
      Float(f.red), Float(f.green), Float(f.blue), Float(f.composite),
      Float(original.width), Float(original.height), Float(f.grid), options.smooth ? 1 : 0,
      Float(f.crop ?? 0), Float(f.detail ?? 0), 0, 0,
    ]
    encoder.setRenderPipelineState(gpu.pipeline)
    encoder.setFragmentTexture(image, index: 0)
    encoder.setFragmentTexture(previous ?? image, index: 1)
    encoder.setFragmentBytes(params, length: params.count * 4, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    command.present(drawable)
    command.addCompletedHandler { [slots] _ in slots.signal() }
    submitted = true
    cursor = (cursor + 1) % textures.count
    command.commit()
    previous = image
    return true
  }
}

struct GPUControls: View {
  @ObservedObject private var pref = Preferences.shared
  private var value: Binding<DisplayEffects> {
    Binding(get: { pref.options.display ?? DisplayEffects() }, set: { pref.options.display = $0 })
  }
  private func knob(_ label: String, _ amount: Binding<Double>, _ high: Double = 1) -> some View {
    LabeledContent(label) {
      SettingsSlider(value: amount, range: 0...high, step: 0.01).frame(width: 142)
      Text(amount.wrappedValue, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        .frame(width: 50)
    }
  }
  var body: some View {
    Section("Metal Display") {
      if DisplayGPU.shared != nil {
        Toggle("Use Metal effects", isOn: value.enabled)
        Text("Turn on Metal effects to adjust the controls below.").font(.caption)
        Group {
          HStack {
            Button("Tube TV") {
              var f = DisplayEffects()
              f.enabled = true
              f.curve = 0.32
              f.mask = 0.35
              f.glow = 0.22
              f.composite = 0.22
              value.wrappedValue = f
            }
            Button("Arcade Monitor") {
              var f = DisplayEffects()
              f.enabled = true
              f.detail = 0.35
              f.mask = 0.15
              f.glow = 0.12
              value.wrappedValue = f
            }
            Button("Handheld") {
              var f = DisplayEffects()
              f.enabled = true
              f.grid = 0.32
              f.persistence = 0.12
              value.wrappedValue = f
            }
          }
          knob(
            "Overscan per edge",
            Binding(get: { value.wrappedValue.crop ?? 0 }, set: { value.wrappedValue.crop = $0 }),
            0.10)
          knob(
            "Adaptive sharpening",
            Binding(
              get: { value.wrappedValue.detail ?? 0 }, set: { value.wrappedValue.detail = $0 }))
          knob("Curvature", value.curve)
          knob("Glow", value.glow)
          knob("Phosphor trail", value.persistence)
          knob("Shadow mask", value.mask)
          knob("Composite bleed", value.composite)
          knob("LCD grid", value.grid)
          knob("Red", value.red, 1.5)
          knob("Green", value.green, 1.5)
          knob("Blue", value.blue, 1.5)
          Button("Reset Metal Effects") { value.wrappedValue = DisplayEffects() }
        }.disabled(!value.enabled.wrappedValue)
      } else {
        Text("Metal is unavailable. Standard picture controls remain active.")
      }
    }
  }
}

struct PaletteEditor: View {
  @ObservedObject var prefs = Preferences.shared
  @State private var index = 0
  @State private var base = Data()

  private var colors: Data { prefs.options.palette ?? base }
  private var swatch: Binding<Color> {
    Binding(
      get: {
        let offset = index * 3
        let bytes = colors
        guard bytes.count == 768 else { return .black }
        return Color(
          red: Double(bytes[offset]) / 255, green: Double(bytes[offset + 1]) / 255,
          blue: Double(bytes[offset + 2]) / 255)
      },
      set: { choice in
        guard let rgb = NSColor(choice).usingColorSpace(.sRGB), colors.count == 768 else { return }
        var bytes = colors
        for (i, channel) in [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].enumerated() {
          bytes[index * 3 + i] = UInt8(clamping: Int((channel * 255).rounded()))
        }
        prefs.options.palette = bytes
      })
  }
  var body: some View {
    Section("Cartridge Palette") {
      HStack {
        Button("NTSC Colors") { prefs.options.palette = Playback.regionPalette(pal: false) }
        Button("PAL Colors") { prefs.options.palette = Playback.regionPalette(pal: true) }
      }
      Text("Changes colors only. Game timing follows the region setting.").font(.caption)
      if colors.count == 768 {
        HStack {
          Stepper("Color \(index)", value: $index, in: 0...255)
          ColorPicker("RGB", selection: swatch, supportsOpacity: false)
        }
      }
      HStack {
        Button("Import RGB…") {
          let panel = NSOpenPanel()
          guard panel.runModal() == .OK, let url = panel.url else { return }
          do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let rgb = try handle.read(upToCount: 769), rgb.count == 768 else {
              throw CocoaError(.fileReadCorruptFile)
            }
            prefs.options.palette = rgb
          } catch { NSAlert(error: error).runModal() }
        }
        Button("Export RGB…") {
          let panel = NSSavePanel()
          panel.nameFieldStringValue = "RetroVCS-Emulator.pal"
          if panel.runModal() == .OK, let url = panel.url {
            do { try colors.write(to: url, options: .atomic) } catch {
              NSAlert(error: error).runModal()
            }
          }
        }.disabled(colors.count != 768)
        Button("Use Region Colors") { prefs.options.palette = nil }
      }
      Text(
        "Use a 768-byte palette of 256 RGB triples. Open a game to edit its region colors. Changes appear when play resumes."
      ).font(.caption)
    }.onAppear { base = Data(MachineView()?.colors ?? []) }
  }
}
