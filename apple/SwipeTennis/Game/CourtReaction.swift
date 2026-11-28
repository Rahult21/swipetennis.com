import SpriteKit
import UIKit

/// A single transparent imprint keeps wrapped lines, credit and fade together.
@MainActor final class CourtReaction: SKNode {
  private let imprint = SKSpriteNode()
  private var lastText = ""
  private var lastAuthor: String?
  private var lastSize = CGSize.zero

  override init() {
    super.init()
    zPosition = 150
    addChild(imprint)
  }
  required init?(coder: NSCoder) { fatalError("Use init()") }

  func draw(_ reaction: PointReaction, in area: CGRect, elapsed: Double, reduceMotion: Bool) {
    guard let quote = reaction.affirmation, area.width > 8, area.height > 8 else { isHidden = true; return }
    isHidden = false
    position = CGPoint(x: area.midX, y: area.midY)
    alpha = reaction.quoteOpacity(at: elapsed, reduceMotion: reduceMotion)
    // Quantize inside the available space so slight camera motion reuses the lettering.
    let size = CGSize(width: floor(min(360, area.width) / 4) * 4,
                      height: floor(min(140, area.height) / 4) * 4)
    let text = reaction.displayText
    guard text != lastText || quote.author != lastAuthor || size != lastSize else { return }
    lastText = text
    lastAuthor = quote.author
    lastSize = size
    let label = UILabel()
    label.numberOfLines = 0
    label.lineBreakMode = .byWordWrapping
    label.textAlignment = .center
    let width = size.width - 4
    var fontSize = min(21, max(15, width / 13))
    var measured: CGSize
    repeat {
      let paragraph = NSMutableParagraphStyle()
      paragraph.alignment = .center
      paragraph.lineBreakMode = .byWordWrapping
      let font = UIFont(name: "Georgia-Italic", size: fontSize) ?? .italicSystemFont(ofSize: fontSize)
      let ink = NSMutableAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: UIColor(white: 0.98, alpha: 1), .paragraphStyle: paragraph
      ])
      func append(_ line: String, scale: CGFloat, opacity: CGFloat) {
        let style = paragraph.mutableCopy() as! NSMutableParagraphStyle
        style.paragraphSpacingBefore = fontSize * 0.22
        ink.append(NSAttributedString(string: "\n" + line, attributes: [
          .font: UIFont.systemFont(ofSize: fontSize * scale, weight: .medium),
          .foregroundColor: UIColor(white: 1, alpha: opacity), .paragraphStyle: style
        ]))
      }
      if let author = quote.author { append("— " + author, scale: 0.73, opacity: 0.95) }
      append("Tap anywhere for result", scale: 0.61, opacity: 0.76)
      label.attributedText = ink
      measured = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
      fontSize -= 0.5
    } while measured.height > size.height - 4 && fontSize >= 9
    let canvas = CGSize(width: size.width, height: ceil(measured.height) + 4)
    label.bounds = CGRect(origin: .zero, size: canvas)
    let image = UIGraphicsImageRenderer(size: canvas).image { _ in
      label.drawText(in: label.bounds.insetBy(dx: 2, dy: 0))
    }
    imprint.texture = SKTexture(image: image)
    let fit = min(1, size.height / canvas.height)
    imprint.size = CGSize(width: canvas.width * fit, height: canvas.height * fit)
  }
}
