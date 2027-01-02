import RealityKit
import UIKit

/// The garment treatments are independent of saved Locker selections and of
/// the skin, shoe and accessories that share the same athlete model.
@MainActor
enum TourApparel {
  private enum Pattern: Int { case clean, shoulder, flank, pinstripe, binding }
  private enum Placement: Int { case chest = 1, sleeve, back, hem, emblem }

  private enum Sponsor: String {
    case str = "STR", swipeTennis = "SwipeTennis", playJudgement = "PlayJudgement"
    case santaAgents = "SantaAgents", rpsxo = "RPSXO", driveHabits = "DriveHabits"

    var fontName: String {
      switch self {
      case .str: "Georgia-Bold"
      case .swipeTennis: "Georgia-BoldItalic"
      case .playJudgement, .driveHabits: "AvenirNext-DemiBold"
      case .santaAgents: "AvenirNext-Bold"
      case .rpsxo: "AvenirNext-HeavyItalic"
      }
    }
  }

  private struct Design {
    let top: UInt32
    let bottom: UInt32
    let trim: UInt32
    let pattern: Pattern
    let sponsor: Sponsor
    let placement: Placement

    init(_ top: UInt32, _ bottom: UInt32, _ trim: UInt32,
         _ pattern: Pattern, _ sponsor: Sponsor, _ placement: Placement) {
      self.top = top
      self.bottom = bottom
      self.trim = trim
      self.pattern = pattern
      self.sponsor = sponsor
      self.placement = placement
    }

    func withPreset(_ preset: MatchOutfit) -> Self {
      switch preset {
      case .saltline: .init(0xF5F2EA,0xF5F2EA,0x184C38,.clean,sponsor,placement)
      case .cay: .init(0x09767C,0x105359,0xA6E4DE,.binding,sponsor,placement)
      case .ember: .init(0xAD4934,0xF4E6D1,0xF4E6D1,.shoulder,sponsor,placement)
      case .iris: .init(0x683772,0x47274E,0xBF9CD6,.flank,sponsor,placement)
      case .navy: .init(0x1B2A45,0xF2EBDD,0xF2EBDD,.clean,sponsor,placement)
      }
    }
  }

  private static func design(for player: AthleteModel) -> Design {
    switch player {
    case .woman: .init(0x09767C,0x105359,0xA6E4DE,.binding,.swipeTennis,.chest)
    case .mara: .init(0x1D2A43,0xF4EDDF,0xE4DACC,.shoulder,.str,.chest)
    case .iconPlayer: .init(0xF5F2EA,0xF5F2EA,0x184C38,.clean,.swipeTennis,.chest)
    case .etta: .init(0x176373,0xF5F2EA,0xF5F2EA,.shoulder,.driveHabits,.sleeve)
    case .zuri: .init(0x673471,0x49264F,0xBC9BCE,.flank,.rpsxo,.hem)
    case .lina: .init(0x1B2A45,0xF2EBDD,0xF2EBDD,.clean,.str,.chest)
    case .bea: .init(0xAD4934,0xF4E6D1,0xF4E6D1,.shoulder,.santaAgents,.hem)
    case .sylvie: .init(0xF4F6F8,0x33353F,0xAB9AC9,.binding,.playJudgement,.back)
    case .tessa: .init(0xBC382A,0x2B303B,0xBA3829,.binding,.rpsxo,.hem)
    case .faye: .init(0x752F57,0xF6F3EE,0xC7AFDA,.clean,.playJudgement,.sleeve)
    case .sara: .init(0xF6EFDF,0xF6EFDF,0x999CA4,.binding,.swipeTennis,.chest)
    case .man: .init(0x084650,0x30343B,0xF1EEE3,.clean,.str,.chest)
    case .ilan: .init(0xAF94C7,0xF4F1E9,0x492E61,.shoulder,.playJudgement,.sleeve)
    case .nico: .init(0xBD4E29,0x2D3037,0x662337,.shoulder,.rpsxo,.hem)
    case .emil: .init(0xF2F1EB,0xF0EFE9,0x4D6076,.pinstripe,.str,.chest)
    case .anton: .init(0x563366,0x31343C,0xEEE4D2,.clean,.driveHabits,.sleeve)
    case .luca: .init(0xF2F0E9,0x2D323B,0x1D2C48,.shoulder,.swipeTennis,.chest)
    case .finn: .init(0x17747D,0xF3F0E7,0xA4E2DF,.binding,.rpsxo,.hem)
    case .remy: .init(0x1B2B48,0xF4EADB,0xE6E1D5,.shoulder,.driveHabits,.back)
    case .tomas: .init(0x8E332E,0xF4EADB,0xEFE0C2,.clean,.santaAgents,.sleeve)
    case .ellis: .init(0x503476,0x392940,0x788399,.flank,.playJudgement,.back)
    case .midnightBlue: .init(0x202D49,0x232E4A,0xEEE4CE,.shoulder,.str,.chest)
    case .raul: .init(0x1A2A43,0x303641,0x8BAEBE,.shoulder,.swipeTennis,.chest)
    }
  }

  private enum Piece: Int {
    case jersey, sleeve, inset, binding, collar, placket, cuff, shorts, skort, liner, dress, solidTrim

    init?(_ label: String) {
      switch label {
      case "Shirt", "Tank", "Jersey": self = .jersey
      case "Sleeves": self = .sleeve
      case "SidePanel": self = .inset
      case "TankBinding": self = .binding
      case "Collar", "CollarEdge", "Crew": self = .collar
      case "Placket": self = .placket
      case "SleeveEdge", "Cuffs": self = .cuff
      case "Shorts": self = .shorts
      case "Skort": self = .skort
      case "Liner": self = .liner
      case "SaraFabric", "Fabric": self = .dress
      case "Hem", "ShortsTrim", "ShoulderPiping", "FlankPiping", "Piping", "SaraPiping": self = .solidTrim
      default: return nil
      }
    }

    var isBottom: Bool { self == .shorts || self == .skort || self == .liner }
  }

  static func followsPose(_ label: String) -> Bool {
    switch Piece(label) {
    case .jersey, .inset, .dress, .shorts, .skort: true
    default: false
    }
  }

  static func apply(_ load: CourtFabricLoad, to material: inout any Material) {
    guard var garment = material as? CustomMaterial else { return }
    garment.custom.value.w = load.encoded(layout:Int(garment.custom.value.w))
    material = garment
  }

  private static let shader = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { CustomMaterial.SurfaceShader(named: "tourApparel", in: $0) }
  private static var marks: [Sponsor: TextureResource] = [:]

  static func material(_ label: String, kit: AthleteKit, base: PhysicallyBasedMaterial) -> (any Material)? {
    guard let piece = Piece(label) else { return nil }
    // A preset has its own palette. For individual pieces Raúl's original
    // shoulder design still has a graphite base, even with a white tour kit.
    let defaultLook = kit.model == .raul ? AvatarWardrobe.previousRaul : .tour(kit.model)
    let playerDesign = design(for: kit.model)
    let design = kit.outfit.map(playerDesign.withPreset) ?? playerDesign
    let hasSelectedPalette = kit.color == (kit.outfit?.color ?? defaultLook.color)
    let hasSelectedBottom = kit.bottomColor == (kit.outfit?.bottom ?? defaultLook.bottoms)
    let top = hasSelectedPalette ? design.top : palette(kit.color)
    let bottom: UInt32
    switch kit.bottomColor {
    case .graphite: bottom = hasSelectedBottom ? design.bottom : 0x2B303A
    case .white: bottom = hasSelectedBottom ? design.bottom : 0xF3F1EA
    case .match: bottom = hasSelectedPalette && hasSelectedBottom ? design.bottom : darkened(top)
    }
    var trim = design.trim
    if piece.isBottom {
      if kit.model != .iconPlayer && kit.model != .midnightBlue {
        trim = kit.model == .sylvie ? 0xAB9AC9 : top
      }
      if bottom == trim { trim = design.trim }
    }
    let baseColor: UInt32
    switch piece {
    case .shorts, .skort, .liner: baseColor = bottom
    case .collar: baseColor = kit.model == .iconPlayer || kit.shirt == .crew || (kit.model == .raul && label == "Crew") ? top : trim
    case .cuff: baseColor = kit.model == .iconPlayer ? top : trim
    case .binding: baseColor = kit.model == .tessa ? 0x272A34 : trim
    case .solidTrim: baseColor = trim
    case .placket: baseColor = kit.model == .lina ? trim : top
    default: baseColor = top
    }

    var fabric = base
    // Sara's atlas also supplies her socks and shoes. The shader dyes the
    // dress through the existing UV0 mask and uses UV1 for the embroidery.
    fabric.baseColor.tint = color(baseColor)
    fabric.roughness = .init(floatLiteral: piece.isBottom ? 0.82 : 0.76)
    fabric.specular = .init(floatLiteral: 0.22)
    // A sleeve turns sharply during the autograph. Place the full
    // signature on the flatter chest panel for those designs.
    let placement: Placement
    if piece == .jersey, design.placement == .sleeve, kit.shirt != .sleeveless {
      placement = .chest
    } else if piece == .jersey, design.placement != .chest {
      placement = .emblem
    } else {
      placement = design.placement
    }
    let wearsMark = switch placement {
    case .chest: piece == .jersey || piece == .dress
    case .sleeve: false
    case .back, .emblem: piece == .jersey
    case .hem: piece == .skort || piece == .shorts
    }
    let texture = wearsMark ? wordmark(design.sponsor) : nil
    let mark = texture == nil ? 0 : placement.rawValue
    var surface = fabric
    // Use the existing PBR slots for the artwork. A custom sampler uses
    // another texture argument in every RealityKit lighting pass.
    if piece == .dress {
      surface.normal = .init(texture: texture.map { .init($0) })
    } else {
      surface.baseColor = .init(tint: color(baseColor), texture: texture.map { .init($0) })
      surface.normal = .init(texture: nil)
    }
    guard let shader, var garment = try? CustomMaterial(from: surface, surfaceShader: shader) else {
      return piece == .dress ? base : fabric
    }
    let pique = kit.shirt == .polo || piece == .dress
    let backMark = piece == .jersey && (design.placement == .back ||
      (design.placement == .sleeve && kit.shirt == .sleeveless))
    let continuousYoke = !kit.model.isWoman && kit.shirt != .sleeveless
    let yoke = continuousYoke ? (kit.model == .raul ? 8192 : 4096) : 0
    let layout = piece.rawValue | (design.pattern.rawValue << 4) | (mark << 7) | ((pique ? 1 : 0) << 10) | ((backMark ? 1 : 0) << 11) | yoke
    let accent = components(trim)
    var tailoring: Int
    if #available(iOS 18, *) { tailoring = kit.model.isWoman ? 32768 : 16384 }
    else { tailoring = 0 }
    // Bit 12 selects the yoke on men's shirts and smooth panels on women's tops.
    if kit.model.usesAthleticSeparates && (piece == .jersey || piece == .inset) { tailoring |= 4096 }
    garment.custom.value = SIMD4(accent.x, accent.y, accent.z, Float(layout | tailoring | (7 << 20)))
    return garment
  }

  private static func palette(_ color: KitColor) -> UInt32 {
    switch color {
    case .tide: 0x167986
    case .navy: 0x1B2A45
    case .ember: 0xB5452B
    case .violet: 0x714A94
    case .white: 0xF3F1EA
    }
  }

  private static func darkened(_ rgb: UInt32) -> UInt32 {
    let c = components(rgb) * 0.78
    return UInt32(c.x * 255) << 16 | UInt32(c.y * 255) << 8 | UInt32(c.z * 255)
  }

  private static func components(_ rgb: UInt32) -> SIMD3<Float> {
    SIMD3(Float((rgb >> 16) & 255), Float((rgb >> 8) & 255), Float(rgb & 255)) / 255
  }

  private static func color(_ rgb: UInt32) -> UIColor {
    let c = components(rgb)
    return UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
  }

  private static func embroidery(_ sponsor: Sponsor, in c: CGContext) {
    c.saveGState()
    defer { c.restoreGState() }
    c.setFillColor(UIColor.white.cgColor)
    c.setStrokeColor(UIColor.white.cgColor)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.setLineWidth(14)
    func line(_ points: [CGPoint]) {
      c.addLines(between:points)
      c.strokePath()
    }
    switch sponsor {
    case .swipeTennis:
      c.fillEllipse(in:CGRect(x:22,y:22,width:116,height:116))
      c.setStrokeColor(UIColor.black.cgColor)
      c.setLineWidth(10)
      c.move(to:CGPoint(x:12,y:92))
      c.addCurve(to:CGPoint(x:91,y:12),control1:CGPoint(x:69,y:95),control2:CGPoint(x:92,y:64))
      c.move(to:CGPoint(x:69,y:148))
      c.addCurve(to:CGPoint(x:148,y:68),control1:CGPoint(x:68,y:96),control2:CGPoint(x:91,y:65))
      c.strokePath()
    case .str:
      for i in 0..<3 {
        let x = CGFloat(i)*34
        line([CGPoint(x:x+21,y:119),CGPoint(x:x+64,y:41)])
      }
    case .playJudgement:
      line([CGPoint(x:40,y:24),CGPoint(x:132,y:80),CGPoint(x:40,y:136),CGPoint(x:40,y:24)])
    case .santaAgents:
      for i in 0..<4 {
        let angle = CGFloat(i)*CGFloat.pi/4
        let d: CGFloat = i.isMultiple(of:2) ? 56 : 36
        let x = cos(angle)*d, y = sin(angle)*d
        line([CGPoint(x:80-x,y:80-y),CGPoint(x:80+x,y:80+y)])
      }
    case .rpsxo:
      c.strokeEllipse(in:CGRect(x:24,y:24,width:112,height:112))
      line([CGPoint(x:57,y:57),CGPoint(x:103,y:103)])
      line([CGPoint(x:103,y:57),CGPoint(x:57,y:103)])
    case .driveHabits:
      for x: CGFloat in [27,78] {
        line([CGPoint(x:x,y:34),CGPoint(x:x+49,y:80),CGPoint(x:x,y:126)])
      }
    }
  }

  private static func wordmark(_ sponsor: Sponsor) -> TextureResource? {
    if let cached = marks[sponsor] { return cached }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    // The left fifth is a separate square embroidery tile, also used
    // at the chest when the full signature appears on the back or hem.
    let size = CGSize(width: 800, height: 160)
    let name = sponsor.rawValue as NSString
    let font = UIFont(name: sponsor.fontName, size: 112) ?? .boldSystemFont(ofSize: 112)
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
    let bounds = name.size(withAttributes: attributes)
    let scale = min(618 / bounds.width, 148 / bounds.height)
    let width = max(bounds.width*scale, sponsor == .str ? 440 : 565)
    let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
      UIColor.black.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      embroidery(sponsor, in:context.cgContext)
      context.cgContext.translateBy(x: 164 + (626 - width) * 0.18,
                                   y: (size.height - bounds.height * scale) / 2)
      context.cgContext.scaleBy(x: width / bounds.width, y: scale)
      name.draw(at: .zero, withAttributes: attributes)
    }
    guard let cgImage = image.cgImage,
          let texture = try? TextureResource.generate(from: cgImage, options: .init(semantic: .raw)) else {
      return nil
    }
    marks[sponsor] = texture
    return texture
  }
}
