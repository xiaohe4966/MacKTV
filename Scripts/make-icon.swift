import AppKit

// 生成 MacKTV 应用图标：macOS 风格 squircle 渐变底 + 白色麦克风 + 两侧声波弧。
// 输出 1024×1024 PNG（.iconset 源图）。

let canvasSize = 1024
let image = NSImage(size: NSSize(width: canvasSize, height: canvasSize))
image.lockFocus()

guard let context = NSGraphicsContext.current?.cgContext else {
    FileHandle.standardError.write(Data("无法获取绘图上下文\n".utf8))
    exit(1)
}

let centerX = Double(canvasSize) / 2

// 背景：macOS 图标留白 + 圆角方形渐变
let inset = Double(canvasSize) * 0.094
let bounds = CGRect(x: inset, y: inset,
                     width: Double(canvasSize) - inset * 2,
                     height: Double(canvasSize) - inset * 2)
let squircle = NSBezierPath(roundedRect: bounds, xRadius: bounds.width * 0.2237, yRadius: bounds.height * 0.2237)

NSGradient(colors: [
    NSColor(srgbRed: 0.16, green: 0.44, blue: 0.95, alpha: 1),
    NSColor(srgbRed: 0.42, green: 0.20, blue: 0.82, alpha: 1)
])?.draw(in: squircle, angle: -70)

// 顶部高光
context.saveGState()
squircle.addClip()
NSGradient(colors: [
    NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.20),
    NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)
])?.draw(in: CGRect(x: bounds.minX, y: bounds.midY, width: bounds.width, height: bounds.height / 2), angle: -90)
context.restoreGState()

let white = NSColor.white
let micCenterY = 620.0

// 声波弧（画在麦克风后面，避免压住主体）
for (radius, alpha, width) in [(300.0, 0.40, 20.0), (360.0, 0.22, 17.0)] {
    let wave = NSBezierPath()
    wave.appendArc(withCenter: CGPoint(x: centerX, y: micCenterY),
                   radius: radius,
                   startAngle: 38,
                   endAngle: 142,
                   clockwise: false)
    NSColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha).setStroke()
    wave.lineWidth = width
    wave.lineCapStyle = .round
    wave.stroke()
}

// 支架：U 形弧（圆的下半圈）+ 竖杆 + 底座
let cradle = NSBezierPath()
cradle.appendArc(withCenter: CGPoint(x: centerX, y: micCenterY),
                 radius: 200,
                 startAngle: 180,
                 endAngle: 360,
                 clockwise: false)
white.setStroke()
cradle.lineWidth = 34
cradle.lineCapStyle = .round
cradle.stroke()

let stem = NSBezierPath()
stem.move(to: CGPoint(x: centerX, y: micCenterY - 200))
stem.line(to: CGPoint(x: centerX, y: 300))
white.setStroke()
stem.lineWidth = 34
stem.lineCapStyle = .round
stem.stroke()

let base = NSBezierPath()
base.move(to: CGPoint(x: centerX - 100, y: 300))
base.line(to: CGPoint(x: centerX + 100, y: 300))
white.setStroke()
base.lineWidth = 34
base.lineCapStyle = .round
base.stroke()

// 麦克风主体：胶囊
let bodyWidth = 180.0
let body = NSBezierPath(roundedRect: CGRect(x: centerX - bodyWidth / 2,
                                             y: micCenterY - 150,
                                             width: bodyWidth,
                                             height: 340),
                        xRadius: bodyWidth / 2,
                        yRadius: bodyWidth / 2)
white.setFill()
body.fill()

// 格栅：裁剪进胶囊内部，画三条横线
context.saveGState()
body.addClip()
NSColor(srgbRed: 0.21, green: 0.30, blue: 0.70, alpha: 0.9).setStroke()
for y in [micCenterY - 70.0, micCenterY - 20.0, micCenterY + 30.0] {
    let line = NSBezierPath()
    line.move(to: CGPoint(x: centerX - bodyWidth / 2, y: y))
    line.line(to: CGPoint(x: centerX + bodyWidth / 2, y: y))
    line.lineWidth = 14
    line.lineCapStyle = .round
    line.stroke()
}
context.restoreGState()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("PNG 导出失败\n".utf8))
    exit(1)
}

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
try png.write(to: URL(fileURLWithPath: outputPath))
print("已生成 \(outputPath)")
