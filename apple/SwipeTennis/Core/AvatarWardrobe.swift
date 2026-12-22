import Foundation

enum SkinTone: String, CaseIterable, Codable {
  case porcelain = "Porcelain", ivory = "Ivory", sand = "Sand", honey = "Honey"
  case bronze = "Bronze", copper = "Copper", chestnut = "Chestnut", umber = "Umber", espresso = "Espresso"
}

enum KitBottomColor: String, CaseIterable, Codable { case graphite = "Graphite", white = "White", match = "Match shirt" }

enum Wristband: String, CaseIterable, Codable { case chalk = "White", match = "Match shirt", none = "None" }

enum MatchOutfit: String, CaseIterable, Codable {
  case saltline = "Saltline Club", cay = "Cay Current", ember = "Clay Finch"
  case iris = "Iris Relay", navy = "Vesper Court"

  var cut: TennisKit {
    switch self {
    case .saltline, .navy: return .polo
    case .cay, .iris: return .sleeveless
    case .ember: return .crew
    }
  }
  var color: KitColor {
    switch self {
    case .saltline: return .white
    case .cay: return .tide
    case .ember: return .ember
    case .iris: return .violet
    case .navy: return .navy
    }
  }
  var bottom: KitBottomColor { self == .navy || self == .ember ? .white : .match }
}

enum CourtShoe: String, CaseIterable, Codable {
  case chalk = "Chalkstep One", coral = "Emberstride", tide = "Tidecourt"
  case lilac = "Lilac Sprint", midnight = "Midnight Rally"

}

enum RacketFinish: String, CaseIterable, Codable {
  case classic = "Nightjar 98", cay = "Cayline 100", ember = "Redwing Tour"
  case iris = "Iris Orbit", frost = "Glacier Six"
  var color: KitColor {
    switch self {
    case .classic: return .navy
    case .cay: return .tide
    case .ember: return .ember
    case .iris: return .violet
    case .frost: return .white
    }
  }
}


enum VarsitySocks: String, CaseIterable, Codable {
  case standard = "Standard", crew = "Striped crew", knee = "Striped knee-high"
}

struct KitAccessories: Codable, Equatable {
  var satinBow = false
  var retroVisor = false
  var tennisJewelry = false
  var socks = VarsitySocks.standard
  var terryWristbands = false
}

struct AvatarWardrobe: Codable, Equatable {
  var shirt: TennisKit
  var color: KitColor
  var bottoms: KitBottomColor
  var skort = true
  var headwear = KitProp.plain
  var wristband = Wristband.chalk
  var shoe = CourtShoe.chalk
  var racket = RacketFinish.classic
  var skinTone = SkinTone.bronze
  var outfit: MatchOutfit?
  var accessories = KitAccessories()

  static func tour(_ model: AthleteModel) -> Self {
    func look(_ shirt: TennisKit, _ color: KitColor, _ bottom: KitBottomColor,
              _ shoe: CourtShoe, _ racket: RacketFinish, _ skin: SkinTone,
              headwear: KitProp = .plain, wrist: Wristband = .chalk, skort: Bool = true,
              outfit: MatchOutfit? = nil) -> Self {
      Self(shirt:shirt,color:color,bottoms:bottom,skort:skort,headwear:headwear,
           wristband:wrist,shoe:shoe,racket:racket,skinTone:skin,outfit:outfit)
    }
    switch model {
    case .woman: return look(.sleeveless,.tide,.match,.tide,.cay,.bronze,headwear:.visor,outfit:.cay)
    case .mara: return look(.sleeveless,.navy,.white,.midnight,.classic,.espresso,headwear:.band,wrist:.match)
    case .iconPlayer: return look(.polo,.white,.match,.chalk,.frost,.honey,headwear:.visor,outfit:.saltline)
    case .etta: return look(.crew,.tide,.white,.chalk,.cay,.copper,headwear:.band)
    case .zuri: return look(.sleeveless,.violet,.match,.lilac,.iris,.espresso,outfit:.iris)
    case .lina: return look(.polo,.navy,.white,.chalk,.classic,.sand,headwear:.visor,outfit:.navy)
    case .bea: return look(.crew,.ember,.white,.coral,.ember,.ivory,outfit:.ember)
    case .sylvie: return look(.sleeveless,.white,.graphite,.lilac,.iris,.porcelain,wrist:.none)
    case .tessa: return look(.sleeveless,.ember,.graphite,.coral,.ember,.chestnut,headwear:.band,skort:false)
    case .faye: return look(.polo,.violet,.white,.lilac,.iris,.honey,wrist:.match)
    case .sara: return look(.polo,.white,.white,.chalk,.classic,.ivory)
    case .man: return look(.polo,.tide,.graphite,.tide,.cay,.bronze)
    case .ilan: return look(.crew,.violet,.white,.lilac,.iris,.sand)
    case .nico: return look(.crew,.ember,.graphite,.coral,.ember,.umber,headwear:.band,wrist:.match)
    case .emil: return look(.crew,.white,.white,.chalk,.frost,.ivory)
    case .anton: return look(.polo,.violet,.graphite,.lilac,.iris,.porcelain,headwear:.visor)
    case .luca: return look(.crew,.white,.graphite,.midnight,.classic,.copper,wrist:.none)
    case .finn: return look(.sleeveless,.tide,.white,.tide,.cay,.ivory,headwear:.band)
    case .remy: return look(.sleeveless,.navy,.white,.midnight,.frost,.sand)
    case .tomas: return look(.polo,.ember,.white,.coral,.ember,.umber)
    case .ellis: return look(.sleeveless,.violet,.match,.lilac,.iris,.espresso,wrist:.match)
    case .midnightBlue: return look(.crew,.navy,.graphite,.chalk,.frost,.honey,headwear:.band,wrist:.match)
    case .raul: return look(.polo,.navy,.white,.midnight,.classic,.honey,outfit:.navy)
    }
  }

  // Older match snapshots stored the previous tour outfit in full, with
  // no flag distinguishing a saved kit from the default. Never rewrite
  // the snapshot or a named locker entry when resolving an old match.
  static let previousRaul = Self(shirt:.crew,color:.navy,bottoms:.graphite,
                                 wristband:.match,shoe:.midnight,skinTone:.honey)

  static let legacyKeys = ["kitShirt","kitColor","kitBottomColor","kitSkort","kitProp","kitWrist",
                           "kitShoes","kitRacket","kitSkin","tourOutfit","kitSatinBow","kitRetroVisor",
                           "kitTennisJewelry","kitVarsitySocks","kitTerryWristbands"]

  func applyingLegacySettings(_ defaults: UserDefaults) -> Self {
    var look = self
    // Selecting individual pieces in the old locker did not imply a
    // preset. Do not let the new navy pattern mask those selections.
    if self == Self.tour(.raul), defaults.string(forKey:"tourOutfit") == nil,
       ["kitShirt","kitColor","kitBottomColor"].contains(where:{ defaults.object(forKey:$0) != nil }) {
      look.outfit = nil
    }
    if let value = defaults.string(forKey:"kitShirt").flatMap(TennisKit.init(rawValue:)) { look.shirt = value }
    if let value = defaults.string(forKey:"kitColor").flatMap(KitColor.init(rawValue:)) { look.color = value }
    if let value = defaults.string(forKey:"kitBottomColor").flatMap(KitBottomColor.init(rawValue:)) { look.bottoms = value }
    if defaults.object(forKey:"kitSkort") != nil { look.skort = defaults.bool(forKey:"kitSkort") }
    if let value = defaults.string(forKey:"kitProp").flatMap(KitProp.init(rawValue:)) { look.headwear = value }
    if let value = defaults.string(forKey:"kitWrist").flatMap(Wristband.init(rawValue:)) { look.wristband = value }
    if let value = defaults.string(forKey:"kitShoes").flatMap(CourtShoe.init(rawValue:)) { look.shoe = value }
    if let value = defaults.string(forKey:"kitRacket").flatMap(RacketFinish.init(rawValue:)) { look.racket = value }
    if let value = defaults.string(forKey:"kitSkin").flatMap(SkinTone.init(rawValue:)) { look.skinTone = value }
    if let value = defaults.string(forKey:"tourOutfit") { look.outfit = MatchOutfit(rawValue:value) }
    look.accessories = KitAccessories(satinBow:defaults.bool(forKey:"kitSatinBow"),
      retroVisor:defaults.bool(forKey:"kitRetroVisor"),tennisJewelry:defaults.bool(forKey:"kitTennisJewelry"),
      socks:defaults.string(forKey:"kitVarsitySocks").flatMap(VarsitySocks.init(rawValue:)) ?? .standard,
      terryWristbands:defaults.bool(forKey:"kitTerryWristbands"))
    return look
  }
}

struct SavedAvatar: Codable, Equatable {
  var model: AthleteModel
  var name: String
  var wardrobe: AvatarWardrobe
}

struct AvatarLockerState: Codable, Equatable {
  static let key = "avatarLockerState"
  var women: SavedAvatar?
  var men: SavedAvatar?
  var activeCustom: AthleteModel?

  init() {}
  init(data: Data) {
    self = (try? JSONDecoder().decode(Self.self,from:data)) ?? Self()
  }
  var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
  func slot(women isWoman: Bool) -> SavedAvatar? { isWoman ? women : men }
  func active(for model: AthleteModel) -> SavedAvatar? {
    guard activeCustom == model, let saved = slot(women:model.isWoman), saved.model == model else { return nil }
    return saved
  }
  mutating func save(_ avatar: SavedAvatar) {
    if avatar.model.isWoman { women = avatar } else { men = avatar }
    activeCustom = avatar.model
  }
  mutating func delete(women isWoman: Bool) {
    if activeCustom?.isWoman == isWoman { activeCustom = nil }
    if isWoman { women = nil } else { men = nil }
  }

  static func wardrobe(for model: AthleteModel, defaults: UserDefaults = .standard) -> AvatarWardrobe {
    let tour = AvatarWardrobe.tour(model)
    let arguments = defaults.volatileDomain(forName:UserDefaults.argumentDomain)
    if legacyKeysIn(arguments) {
      return tour.applyingLegacySettings(defaults)
    }
    if let data = defaults.data(forKey:key) {
      return Self(data:data).active(for:model)?.wardrobe ?? tour
    }
    return model == AthleteModel.selected ? tour.applyingLegacySettings(defaults) : tour
  }

  private static func legacyKeysIn(_ settings: [String:Any]) -> Bool {
    AvatarWardrobe.legacyKeys.contains { settings[$0] != nil }
  }
}

struct MatchAvatarAppearance: Codable {
  let model: AthleteModel
  let wardrobe: AvatarWardrobe

  // In new matches the former default can only be an explicit choice.
  // Keep that intent even if the locker changes before the next replay.
  private let explicitKit: Bool?

  init(model: AthleteModel, wardrobe: AvatarWardrobe) {
    self.model = model
    self.wardrobe = wardrobe
    explicitKit = model == .raul && wardrobe == .previousRaul ? true : nil
  }

  func playbackWardrobe(saved: @autoclosure () -> SavedAvatar?) -> AvatarWardrobe {
    guard model == .raul, wardrobe == .previousRaul, explicitKit != true else { return wardrobe }
    if let saved = saved(), saved.model == model, saved.wardrobe == wardrobe { return wardrobe }
    return .tour(model)
  }

  static func current() -> Self {
    let model = AthleteModel.selected
    return Self(model:model,wardrobe:AvatarLockerState.wardrobe(for:model))
  }
}
