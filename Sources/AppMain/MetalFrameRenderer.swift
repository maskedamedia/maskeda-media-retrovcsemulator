import AppKit
import CoreGraphics
import EmulatorCore
import Foundation

extension Options {
  func pictureRect(source: CGSize, in pixels: CGRect) -> CGRect {
    if aspect == 2 { return pixels }
    let size = aspect == 1 ? source : CGSize(width: 320, height: 240)
    return fittedPicture(size, in: pixels, integer: integer)
  }
}

@MainActor
final class MetalFrameRenderer {
  private let frameView = FrameBitmapView()

  private var displayOptions: DisplayEffects?
  private var effects: PictureEffects?
  func configure(_ options: Options) {
    frameView.configure(options)
    if effects != options.pictureEffects || displayOptions != options.display {
      displayOptions = options.display
      effects = options.pictureEffects
      if let displayedFrame { frameView.display(frame: displayedFrame) }
    }
  }

  func makeView() -> NSView {
    frameView.translatesAutoresizingMaskIntoConstraints = false
    return frameView
  }

  private(set) var displayedFrame: VideoFrame?

  func display(frame: VideoFrame) {
    displayedFrame = frame
    frameView.display(frame: frame)
  }

}

@MainActor
private final class FrameBitmapView: NSView {
  private var metal: DisplaySurface?
  private var current: VideoFrame?
  private let imageLayer = CALayer()
  private var source = CGSize(width: 320, height: 240)
  private let overlay = ScreenMask()
  private var options = Options()

  func configure(_ value: Options) {
    options = value
    if value.display?.enabled == true && metal == nil, let surface = DisplaySurface() {
      metal = surface
      layer?.insertSublayer(surface.layer, above: imageLayer)
    }
    if value.display?.enabled != true {
      metal?.reset()
      imageLayer.isHidden = false
    }
    imageLayer.magnificationFilter = value.smooth ? .linear : .nearest
    imageLayer.minificationFilter = imageLayer.magnificationFilter
    overlay.options = value
    overlay.isHidden = !value.crt && value.lines == 0
    overlay.needsDisplay = true
    needsLayout = true
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.backgroundColor = NSColor(calibratedWhite: 0.03, alpha: 1.0).cgColor

    imageLayer.contentsGravity = .resize
    imageLayer.magnificationFilter = .nearest
    imageLayer.minificationFilter = .nearest
    layer?.addSublayer(imageLayer)
    addSubview(overlay)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func drawMetal(_ frame: VideoFrame) {
    guard let metal else { return }
    let drawn = metal.render(frame, original: source, options: options)
    metal.layer.isHidden = !drawn
    imageLayer.isHidden = drawn
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let pixels = convertToBacking(bounds)
    let picture = options.pictureRect(source: source, in: pixels)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    imageLayer.frame = convertFromBacking(picture)
    overlay.frame = imageLayer.frame
    if let metal, options.display?.enabled == true {
      metal.layer.frame = imageLayer.frame
      metal.layer.drawableSize = picture.size
      if let current {
        drawMetal(current)
        if !imageLayer.isHidden { imageLayer.contents = current.image() }
      }
    }
    CATransaction.commit()
  }

  func display(frame: VideoFrame) {
    let enhanced = frame.enhanced(options.pictureEffects ?? PictureEffects())
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let size = CGSize(width: frame.width, height: frame.height)
    if source != size {
      source = size
      overlay.rows = frame.height
      overlay.needsDisplay = true
      needsLayout = true
    }
    current = enhanced
    if options.display?.enabled == true { drawMetal(enhanced) }
    if !imageLayer.isHidden { imageLayer.contents = enhanced.image() }
    CATransaction.commit()
  }

}

private final class ScreenMask: NSView {
  var options = Options()
  var rows = 240
  override func draw(_ dirtyRect: NSRect) {
    guard bounds.width > 0, bounds.height > 0 else { return }
    if options.crt {
      NSGradient(starting: .clear, ending: .black.withAlphaComponent(0.36))?.draw(
        in: bounds, relativeCenterPosition: .zero)
      let colors = [NSColor.red, .green, .blue]
      for x in 0..<Int(bounds.width) {
        colors[x % 3].withAlphaComponent(0.06).setFill()
        NSRect(x: CGFloat(x), y: 0, width: 1, height: bounds.height).fill()
      }
    }
    if options.lines > 0 {
      NSColor.black.withAlphaComponent(options.lines).setFill()
      let step = bounds.height / CGFloat(rows)
      for row in 0..<rows {
        NSRect(x: 0, y: CGFloat(row) * step, width: bounds.width, height: step * 0.36).fill()
      }
    }
  }
}
