import SwiftUI

extension KitColor {
  var tint: UIColor {
    switch self {
    case .tide: return UIColor(red:0.16, green:0.65, blue:0.70, alpha:1)
    case .navy: return UIColor(red:0.19, green:0.27, blue:0.39, alpha:1)
    case .ember: return UIColor(red:0.91, green:0.34, blue:0.15, alpha:1)
    case .violet: return UIColor(red:0.52, green:0.36, blue:0.78, alpha:1)
    case .white: return UIColor(white:0.92, alpha:1)
    }
  }
}
enum SkinTone: String, CaseIterable {
  case porcelain = "Porcelain", honey = "Honey", bronze = "Bronze", umber = "Umber", espresso = "Espresso"

  var tint: UIColor {
    let rgb: (CGFloat, CGFloat, CGFloat)
    switch self {
    case .porcelain: rgb = (0.89, 0.71, 0.60)
    case .honey: rgb = (0.79, 0.55, 0.39)
    case .bronze: rgb = (0.68, 0.42, 0.29)
    case .umber: rgb = (0.48, 0.285, 0.19)
    case .espresso: rgb = (0.32, 0.18, 0.14)
    }
    return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
  }
}

enum LockerAngle: String, CaseIterable {
  case front = "Front", side = "Side", back = "Back", face = "Face"
  var radians: Float {
    switch self { case .front, .face: return 0; case .side: return .pi / 2; case .back: return .pi }
  }
}

enum KitBottomColor: String, CaseIterable { case graphite = "Graphite", white = "White", match = "Match shirt" }

enum Wristband: String, CaseIterable { case chalk = "White", match = "Match shirt", none = "None" }

enum MatchOutfit: String, CaseIterable {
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

enum CourtShoe: String, CaseIterable {
  case chalk = "Chalkstep One", coral = "Emberstride", tide = "Tidecourt"
  case lilac = "Lilac Sprint", midnight = "Midnight Rally"
  var texture: String { self == .chalk ? "CourtShoes.jpg" : "Shoe-"+rawValue+".jpg" }
}

enum RacketFinish: String, CaseIterable {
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

private extension AthleteModel {
  func wearsSkort(preference: Bool?) -> Bool {
    isWoman && (preference ?? true)
  }
}

struct AthleteKit {
  var shoe = CourtShoe.chalk
  var racket = RacketFinish.classic
  var outfit: MatchOutfit?
  var usesMidnightBlueTrim: Bool { model == .midnightBlue && shirt == .crew && color == .navy && outfit == nil }
  var customFace: CustomFaceAsset?
  var bottomColor = KitBottomColor.graphite
  var wristband = Wristband.chalk
  var preferredSkort: Bool?
  var skort: Bool { model.wearsSkort(preference:preferredSkort) }
  var skinTone = SkinTone.bronze
  let model: AthleteModel, shirt: TennisKit, color: KitColor, prop: KitProp
  @MainActor static func current(side: Int, localSide: Int, modelOverride: AthleteModel? = nil) -> Self {
    let d = UserDefaults.standard
    let selfModel = AthleteModel.selected
    let local = side == localSide
    let model = modelOverride ?? AthleteModel.roster(localSide:localSide,selected:selfModel)[side]
    var kit = Self.tour(model)
    if model == .sara {
      if local { kit.racket = RacketFinish(rawValue:d.string(forKey:"kitRacket") ?? "") ?? .classic }
      return kit
    }
    if !local {
      let playerColor = KitColor(rawValue:d.string(forKey:"kitColor") ?? "") ?? Self.tour(selfModel).color
      let otherColor: KitColor = playerColor == kit.color ? (playerColor == .ember ? .navy : .ember) : kit.color
      return Self(shoe:kit.shoe,bottomColor:kit.bottomColor,wristband:kit.wristband,skinTone:kit.skinTone,model:model,
                  shirt:kit.shirt,color:otherColor,prop:kit.prop)
    }
    let face = LocalPlayerMedia.shared.face
    return Self(shoe:CourtShoe(rawValue:d.string(forKey:"kitShoes") ?? "") ?? kit.shoe,
                racket:RacketFinish(rawValue:d.string(forKey:"kitRacket") ?? "") ?? .classic,
                outfit:MatchOutfit(rawValue:d.string(forKey:"tourOutfit") ?? kit.outfit?.rawValue ?? ""),
                customFace:face?.model == model && face?.enabled == true ? face : nil,
                bottomColor:KitBottomColor(rawValue:d.string(forKey:"kitBottomColor") ?? "") ?? kit.bottomColor,
                wristband:Wristband(rawValue:d.string(forKey:"kitWrist") ?? "") ?? kit.wristband,
                preferredSkort:d.object(forKey:"kitSkort") == nil ? nil : d.bool(forKey:"kitSkort"),
                skinTone:SkinTone(rawValue:d.string(forKey:"kitSkin") ?? "") ?? kit.skinTone,model:model,
                shirt:TennisKit(rawValue:d.string(forKey:"kitShirt") ?? "") ?? kit.shirt,
                color:KitColor(rawValue:d.string(forKey:"kitColor") ?? "") ?? kit.color,
                prop:KitProp(rawValue:d.string(forKey:"kitProp") ?? "") ?? kit.prop)
  }

  static func tour(_ model: AthleteModel) -> Self {
    if model == .sara {
      return Self(bottomColor:.white,skinTone:.honey,model:model,shirt:.polo,color:.white,prop:.plain)
    }
    if model == .midnightBlue || model == .raul {
      return Self(shoe:.midnight,wristband:.match,skinTone:.honey,model:model,shirt:.crew,color:.navy,prop:.plain)
    }
    if model == .iconPlayer {
      let outfit = MatchOutfit.saltline
      return Self(outfit:outfit,bottomColor:outfit.bottom,skinTone:.honey,model:model,
                  shirt:outfit.cut,color:outfit.color,prop:.visor)
    }
    let dress = model.isWoman
    let tone: SkinTone
    switch model {
    case .mara, .zuri: tone = .espresso
    case .ilan, .etta, .finn, .remy: tone = .honey
    case .nico, .tomas: tone = .umber
    case .bea, .sylvie, .anton, .emil: tone = .porcelain
    default: tone = .bronze
    }
    let outfit: MatchOutfit
    switch model {
    case .woman, .mara, .finn, .remy: outfit = .cay
    case .etta, .sylvie, .emil, .tomas: outfit = .saltline
    case .zuri, .anton: outfit = .iris
    case .bea, .tessa, .nico, .ellis: outfit = .ember
    default: outfit = .navy
    }
    let headwear: KitProp
    switch model {
    case .woman, .lina: headwear = .visor
    case .mara, .etta, .tessa, .nico, .finn: headwear = .band
    default: headwear = .plain
    }
    return Self(outfit:dress ? outfit : nil,bottomColor:dress ? outfit.bottom : outfit == .saltline ? .white : .graphite,
                skinTone:tone,model:model,shirt:dress ? .sleeveless : .polo,
                color:outfit.color,prop:headwear)
  }
}
// Key-path bindings retain identity across navigation and preview updates.
// A stored choice takes precedence over the active athlete's tour outfit.
private extension Optional where Wrapped: Hashable {
  subscript(tourDefault fallback: Wrapped) -> Wrapped {
    get { self ?? fallback }
    set { self = newValue }
  }
}
struct LockerRoom: View {
  @EnvironmentObject private var account: CoachAccountStore
  @ObservedObject private var media = LocalPlayerMedia.shared
  @State private var mediaError: String?
  @State private var removingFace = false
  @AppStorage("athleteModel") private var model = AthleteModel.defaultSelection.rawValue
  @AppStorage("kitSkort") private var savedSkort: Bool?
  @AppStorage("kitShirt") private var savedShirt: String?
  @AppStorage("kitColor") private var savedColor: String?
  @AppStorage("kitProp") private var savedProp: String?
  @AppStorage("kitSkin") private var savedSkin: String?
  @AppStorage("kitBottomColor") private var savedBottoms: String?
  @AppStorage("kitWrist") private var savedWristband: String?
  @AppStorage("kitRacket") private var racket = RacketFinish.classic.rawValue
  @AppStorage("kitShoes") private var savedShoe: String?
  @AppStorage("tourOutfit") private var outfit: String?
  @State private var angle = LockerAngle.front
  @State private var orbit: Float = 0
  @GestureState private var drag: CGFloat = 0
  @State private var renderedKit: [String]?
  @State private var visible = true
  @State private var showingStudio = false
  private var tour: AthleteKit { .tour(AthleteModel(rawValue:model) ?? AthleteModel.defaultSelection) }
  private var outfitSelection: String { outfit ?? tour.outfit?.rawValue ?? "" }
  private var prop: String { savedProp ?? tour.prop.rawValue }
  private var skin: String { savedSkin ?? tour.skinTone.rawValue }
  private var color: String { savedColor ?? tour.color.rawValue }
  private var skort: Bool { tour.model.wearsSkort(preference:savedSkort) }
  private var shirt: String { savedShirt ?? tour.shirt.rawValue }
  private var bottoms: String { savedBottoms ?? tour.bottomColor.rawValue }
  private var wristband: String { savedWristband ?? tour.wristband.rawValue }
  private var shoe: String { savedShoe ?? tour.shoe.rawValue }
  private var previewLabel: String {
    switch tour.model {
    case .sara: "Sara, white polo and skort, \(racket)"
    case .raul: "Raul, midnight blue kit"
    default: "\(tour.model.displayName), \(skin) skin, \(color) \(shirt), \(skort ? "skort" : "shorts"), \(prop), \(outfitSelection.isEmpty ? "individual pieces" : outfitSelection), \(racket), \(shoe)"
    }
  }
  private var appearance: [String] {
    let faceID = media.face?.model == tour.model && media.face?.enabled == true ? media.face?.id.uuidString : nil
    return [model, shirt, color, prop, skin, wristband, bottoms, String(skort), racket, shoe, outfitSelection, faceID ?? ""]
  }
  @ViewBuilder private func preview(_ selection: [String]) -> some View {
    if visible {
      let face = angle == .face
      let cameraAngle: Float = face ? 0.18 : angle.radians + orbit + Float(drag) * 0.012
      LockerPortrait(face:face, cameraAngle:cameraAngle) {
        renderedKit = selection
      }
    } else { Color.clear }
  }

  var body: some View {
    let selection = appearance + [angle.rawValue]
    CourtMenu(.form) {
      Section("Your player") {
        ForEach([true,false],id:\.self) { women in
          VStack(alignment:.leading,spacing:6) {
            Text(women ? "Women" : "Men").font(.subheadline)
            ScrollViewReader { row in
              ScrollView(.horizontal) {
                HStack {
                  ForEach(AthleteModel.allCases.filter { $0.isWoman == women },id:\.self) { athlete in
                    Button(athlete.displayName) { model = athlete.rawValue }
                      .id(athlete.rawValue)
                      .accessibilityIdentifier(athlete.rawValue)
                      .buttonStyle(.bordered).tint(model == athlete.rawValue ? .accentColor : .secondary)
                      .accessibilityAddTraits(model == athlete.rawValue ? .isSelected : [])
                  }
                }
              }
              .accessibilityIdentifier(women ? "womenRoster" : "menRoster")
              .onAppear {
                if tour.model.isWoman == women { row.scrollTo(model,anchor:.center) }
              }
            }
          }
        }
      }
      Section {
        LabeledContent("Bot specialty", value: tour.model.specialty).accessibilityIdentifier("avatarSpecialty")
        HStack {
          Text(tour.model.displayName)
          Spacer()
          Text(Measurement(value:Double(tour.model.heightCM),unit:UnitLength.centimeters),
               format:.measurement(width:.abbreviated,usage:.personHeight))
            .foregroundStyle(.secondary)
        }
        Text("Your avatar changes your look. You control every shot.").font(.caption).foregroundStyle(.secondary)
        preview(selection)
          .id(selection)
          .frame(maxWidth:angle == .face ? 250 : .infinity)
          .frame(height:250)
          .frame(maxWidth:.infinity)
          .overlay {
            Rectangle().fill(.clear).contentShape(Rectangle())
              // Give the form's vertical pan time to claim scroll gestures.
              .simultaneousGesture(DragGesture(minimumDistance: 20)
                .updating($drag) { value, state, _ in
                  if abs(value.translation.width) > abs(value.translation.height) { state = value.translation.width }
                }
                .onEnded { value in
                  if abs(value.translation.width) > abs(value.translation.height) { orbit += Float(value.translation.width)*0.012 }
                })
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(previewLabel)
          .accessibilityValue(renderedKit == selection ? angle.rawValue + " view" : "Loading")
          .accessibilityIdentifier("kitPreview")
        Picker("Preview angle", selection: $angle) {
          ForEach(LockerAngle.allCases, id: \.self) { Text($0.rawValue) }
        }.pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
          .onChange(of: angle) { _, _ in orbit = 0 }
      }.listRowInsets(EdgeInsets())
      if tour.model == .sara {
        Section("Match kit") {
          LabeledContent("Outfit", value: "White polo and skort")
          Picker("Racquet", selection: $racket) {
            ForEach(RacketFinish.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
          }.accessibilityIdentifier("kitRacket")
        }
      } else if tour.model == .raul {
        Section("Match kit") { Text("Raul wears a fixed midnight blue kit with his own racquet.") }
      } else {
        Section("Custom avatar") {
          CourtMenuLink("Fit a new face") {
            CustomAvatarView(model: tour.model) {
              angle = .face
              orbit = 0
            }
          }.accessibilityIdentifier("customAvatarEditor")
          if let face = media.face {
            if face.model != tour.model {
              Button("Select \(face.model.displayName) with custom face") {
                model = face.model.rawValue
                angle = .face
              }
            }
            Toggle("Use custom face", isOn: Binding(get: { face.enabled }, set: { enabled in
              do { try media.useFace(enabled, owner: account.owner); mediaError = nil }
              catch { mediaError = error.localizedDescription }
            })).accessibilityIdentifier("useCustomFace")
            Button("Remove custom face", role: .destructive) { removingFace = true }
          }
          if let mediaError { Text(mediaError).foregroundStyle(.red) }
        }
        Section("Match kit") {
          Picker("Dress & outfit", selection:Binding(
            get: { outfitSelection },
            set: { value in
              outfit = value
              guard let look = MatchOutfit(rawValue:value) else { return }
              savedShirt = look.cut.rawValue
              savedColor = look.color.rawValue
              savedBottoms = look.bottom.rawValue
            })) {
            Text("Individual pieces").tag("")
            ForEach(MatchOutfit.allCases,id:\.self) { Text($0.rawValue).tag($0.rawValue) }
          }.accessibilityIdentifier("kitOutfit")
          Picker("Racquet",selection:$racket) { ForEach(RacketFinish.allCases,id:\.self) { Text($0.rawValue).tag($0.rawValue) } }.accessibilityIdentifier("kitRacket")
          Picker("Shoes",selection:$savedShoe[tourDefault:tour.shoe.rawValue]) { ForEach(CourtShoe.allCases,id:\.self) { Text($0.rawValue).tag($0.rawValue) } }.accessibilityIdentifier("kitShoes")
        }
        Section("Outfit") {
          Picker("Skin tone", selection: $savedSkin[tourDefault:tour.skinTone.rawValue]) {
            ForEach(SkinTone.allCases, id: \.self) { tone in
              Label { Text(tone.rawValue) } icon: { Circle().fill(Color(uiColor:tone.tint)) }.tag(tone.rawValue)
            }
          }
          .accessibilityIdentifier("kitSkinTone")
          Picker("Shirt", selection:$savedShirt[tourDefault:tour.shirt.rawValue]) { ForEach(TennisKit.allCases,id:\.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
          if tour.model.isWoman {
            Picker("Bottoms",selection:$savedSkort[tourDefault:tour.skort]) { Text("Shorts").tag(false); Text("Skort").tag(true) }
              .accessibilityIdentifier("kitBottoms")
          } else {
            LabeledContent("Bottoms",value:"Shorts")
          }
          Picker("Color", selection:$savedColor[tourDefault:tour.color.rawValue]) { ForEach(KitColor.allCases,id:\.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
          Picker("Bottoms color",selection:$savedBottoms[tourDefault:tour.bottomColor.rawValue]) { ForEach(KitBottomColor.allCases,id:\.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
          Picker("Wristbands", selection:$savedWristband[tourDefault:tour.wristband.rawValue]) { ForEach(Wristband.allCases,id:\.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
          Picker("Headwear", selection:$savedProp[tourDefault:tour.prop.rawValue]) { ForEach(KitProp.allCases,id:\.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
        }
      }
      Section {
        Link("3D athlete asset credits",destination:URL(string:"https://www.makehumancommunity.org/")!)
      }
    }.navigationTitle("Avatar")
      .confirmationDialog("Remove your custom face?", isPresented: $removingFace, titleVisibility: .visible) {
        Button("Remove Custom Face", role: .destructive) {
          do { try media.removeFace(owner: account.owner); mediaError = nil }
          catch { mediaError = error.localizedDescription }
        }
      }
      .toolbar {
        ToolbarItem(placement:.topBarTrailing) {
          Button { showingStudio = true } label: { Label("Stroke studio",systemImage:"figure.tennis") }
            .accessibilityIdentifier("strokeStudio")
        }
      }
      .navigationDestination(isPresented:$showingStudio) { StrokeStudioView() }
      .onAppear { visible = true }
      .onDisappear { visible = false; renderedKit = nil }
  }
}

// Limit frame updates to the image. The surrounding Form and its menus
// should only be notified when a newly selected kit is ready to display.
private struct LockerPortrait: View {
  let face: Bool
  let cameraAngle: Float
  let ready: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase
  @State private var previewStart = Date.now
  @State private var portrait: UIImage?
  @State private var inView = true

  var body: some View {
    let moving = !reduceMotion && phase == .active && inView
    TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moving)) { context in
      let windTime = moving ? context.date.timeIntervalSince(previewStart) : nil
      KitPreview(azimuth:cameraAngle, closeUp:face, windTime:windTime) { image in
        if portrait == nil { ready() }
        portrait = image
      }
    }
    .overlay {
      if let portrait {
        Image(uiImage:portrait).resizable().scaledToFit().accessibilityHidden(true)
      }
    }
    .onGeometryChange(for: Bool.self) { geometry in
      geometry.frame(in:.global).minY >= 128
    } action: { inView = $0 }
  }
}
