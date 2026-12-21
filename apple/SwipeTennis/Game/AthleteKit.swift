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
extension SkinTone {
  var pigment: UIColor {
    let rgb: (CGFloat, CGFloat, CGFloat)
    switch self {
    case .porcelain: rgb = (1,1,1)
    case .ivory: rgb = (0.97,0.91,0.85)
    case .sand: rgb = (0.94,0.86,0.76)
    case .honey: rgb = (0.91,0.81,0.72)
    case .bronze: rgb = (0.79,0.64,0.54)
    case .copper: rgb = (0.75,0.57,0.49)
    case .chestnut: rgb = (0.67,0.51,0.45)
    case .umber: rgb = (0.64,0.47,0.38)
    case .espresso: rgb = (0.46,0.33,0.28)
    }
    return UIColor(red:rgb.0,green:rgb.1,blue:rgb.2,alpha:1)
  }

  var tint: UIColor {
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
    pigment.getRed(&red,green:&green,blue:&blue,alpha:&alpha)
    return UIColor(red:red*0.87,green:green*0.69,blue:blue*0.59,alpha:1)
  }
}

extension AthleteKit {
  var isRaulPortrait: Bool { model == .raul && customFace == nil }
  // Derive a display-only outfit. Never write it back to a saved player.
  var raulShowcaseKit: Self {
    guard isRaulPortrait else { return self }
    var look = self
    look.shirt = .polo
    if outfit == nil, color == .navy, bottomColor == .graphite,
       AvatarLockerState(data:UserDefaults.standard.data(forKey:AvatarLockerState.key) ?? Data()).active(for:.raul) == nil {
      look.outfit = .navy
      look.bottomColor = .white
      look.wristband = .chalk
    }
    return look
  }

  var liveRaulPreview: Bool {
    #if targetEnvironment(simulator)
    // Keep the snapshot fallback for the simulator's Form compositor.
    false
    #else
    isRaulPortrait
    #endif
  }
}

enum LockerAngle: String, CaseIterable {
  case front = "Front", detail = "Kit", side = "Side", back = "Back", face = "Face"
  var radians: Float {
    switch self { case .front, .face: return 0; case .detail: return 0.12; case .side: return .pi / 2; case .back: return .pi }
  }
}

extension CourtShoe {
  var texture: String { self == .chalk ? "CourtShoes.jpg" : "Shoe-"+rawValue+".jpg" }
}

private extension AthleteModel {
  func wearsSkort(preference: Bool?) -> Bool {
    // Sara's dress is baked into her mesh, including in saved kits.
    self == .sara || (isWoman && (preference ?? true))
  }
}

struct AthleteKit {
  var shoe = CourtShoe.chalk
  var racket = RacketFinish.classic
  var outfit: MatchOutfit?
  var usesMensTailoring: Bool {
    if #available(iOS 18, *) { return !model.isWoman }
    return false
  }
  var usesMidnightBlueTrim: Bool { model == .midnightBlue && shirt == .crew && color == .navy && outfit == nil }
  var customFace: CustomFaceAsset?
  var accessories = KitAccessories()
  var bottomColor = KitBottomColor.graphite
  var wristband = Wristband.chalk
  var preferredSkort: Bool?
  var skort: Bool { model.wearsSkort(preference:preferredSkort) }
  var skinTone = SkinTone.bronze
  let model: AthleteModel
  var shirt: TennisKit
  let color: KitColor, prop: KitProp
  var headwear: KitProp { accessories.retroVisor ? .visor : prop }

  static func dressed(_ model: AthleteModel, _ look: AvatarWardrobe, face: CustomFaceAsset? = nil) -> Self {
    Self(shoe:look.shoe,racket:look.racket,outfit:look.outfit,customFace:face,accessories:look.accessories,
         bottomColor:look.bottoms,wristband:look.wristband,preferredSkort:look.skort,skinTone:look.skinTone,
         model:model,shirt:model == .raul ? .crew : look.shirt,color:look.color,prop:look.headwear)
  }

  @MainActor static func current(side: Int, localSide: Int, modelOverride: AthleteModel? = nil,
                                 matchAppearance: MatchAvatarAppearance? = nil) -> Self {
    let selected = AthleteModel.selected
    let model = modelOverride ?? AthleteModel.roster(localSide:localSide,selected:selected)[side]
    if side == localSide {
      let look = if let matchAppearance, matchAppearance.model == model {
        matchAppearance.wardrobe
      } else {
        AvatarLockerState.wardrobe(for:model)
      }
      if let face = LocalPlayerMedia.shared.face, face.enabled, face.model == model {
        return dressed(model,face.personalKit ?? look,face:face)
      }
      return dressed(model,look)
    }
    var look = AvatarWardrobe.tour(model)
    let face = LocalPlayerMedia.shared.face
    let personal = face?.enabled == true && face?.model == selected ? face?.personalKit : nil
    let playerColor = personal?.color ?? matchAppearance?.wardrobe.color ?? AvatarLockerState.wardrobe(for:selected).color
    if playerColor == look.color {
      look.color = playerColor == .ember ? .navy : .ember
      look.outfit = nil
    }
    return dressed(model,look)
  }

  static func tour(_ model: AthleteModel) -> Self { dressed(model,.tour(model)) }
}
struct LockerRoom: View {
  @EnvironmentObject private var account: CoachAccountStore
  @ObservedObject private var media = LocalPlayerMedia.shared
  @State private var mediaError: String?
  @State private var removingFace = false
  @AppStorage("athleteModel") private var model = AthleteModel.defaultSelection.rawValue
  @AppStorage(AvatarLockerState.key) private var lockerData = Data()
  @State private var namingAvatar = false
  @State private var customName = ""
  @State private var deletingAvatar: SavedAvatar?
  @State private var angle = LockerAngle.front
  @State private var orbit: Float = 0
  @GestureState private var drag: CGFloat = 0
  @State private var renderedKit: [String]?
  @State private var visible = false
  @State private var showingStudio = false
  @State private var botProfiles: [AvatarBotProfile] = []
  private var base: AthleteModel { AthleteModel(rawValue:model) ?? AthleteModel.defaultSelection }
  private var locker: AvatarLockerState { AvatarLockerState(data:lockerData) }
  private var personal: CustomFaceAsset? {
    guard let face = media.face, face.enabled, face.model == base else { return nil }
    return face
  }
  private var currentCustom: SavedAvatar? { personal == nil ? locker.active(for:base) : nil }
  private var name: String { personal?.playerName ?? currentCustom?.name ?? base.displayName }
  private var look: AvatarWardrobe {
    personal?.personalKit ?? currentCustom?.wardrobe ?? (lockerData.isEmpty ? AvatarLockerState.wardrobe(for:base) : .tour(base))
  }
  private var kit: AthleteKit { .dressed(base,look,face:personal) }
  private var fixedCut: Bool { base == .sara || base == .raul }
  private var previewLabel: String {
    let shirt = kit.isRaulPortrait ? TennisKit.polo : kit.shirt
    return "\(name), \(look.skinTone.rawValue) skin, \(look.color.rawValue) \(shirt.rawValue), "
    + "\(kit.skort ? "skort" : "shorts"), \(look.accessories.retroVisor ? "Retro sun visor" : look.headwear.rawValue), "
    + "\(look.outfit?.rawValue ?? "individual pieces"), \(look.racket.rawValue), \(look.shoe.rawValue)"
  }
  private var appearance: [String] {
    [model,lockerData.base64EncodedString(),personal?.id.uuidString ?? ""]
  }
  private func enablePersonal(_ enabled: Bool) -> Bool {
    do {
      try media.useFace(enabled,owner:account.owner)
      mediaError = nil
      return true
    } catch { mediaError = error.localizedDescription; return false }
  }
  private func selectBase(_ athlete: AthleteModel, usePlayer: Bool = false) {
    guard enablePersonal(usePlayer) else { return }
    var state = locker
    state.activeCustom = nil
    lockerData = state.data
    model = athlete.rawValue
  }
  private func selectCustom(_ avatar: SavedAvatar) {
    guard enablePersonal(false) else { return }
    var state = locker
    state.activeCustom = avatar.model
    lockerData = state.data
    model = avatar.model.rawValue
  }
  private func store(_ look: AvatarWardrobe, named name: String? = nil) {
    if var face = personal, face.personalKit != nil {
      face.personalKit = look
      if let name { face.playerName = name }
      do { try media.saveFace(face,owner:account.owner); mediaError = nil }
      catch { mediaError = error.localizedDescription }
      return
    }
    var state = locker
    let alternate = state.slot(women:base.isWoman)?.name ?? account.profile?.displayName ?? "Custom \(base.displayName)"
    state.save(SavedAvatar(model:base,name:name ?? alternate,wardrobe:look))
    lockerData = state.data
  }
  private func binding<Value>(_ key: WritableKeyPath<AvatarWardrobe,Value>, piece: Bool = false) -> Binding<Value> {
    Binding(get: { look[keyPath:key] }, set: { value in
      var edited = look
      edited[keyPath:key] = value
      if piece { edited.outfit = nil }
      store(edited)
    })
  }
  private func migrateWardrobe() {
    guard lockerData.isEmpty, personal == nil else { return }
    let defaults = UserDefaults.standard
    if AvatarWardrobe.legacyKeys.contains(where:{ defaults.object(forKey:$0) != nil }) {
      store(look)
    } else {
      lockerData = locker.data
    }
  }
  @ViewBuilder private func preview(_ selection: [String]) -> some View {
    if visible {
      let face = angle == .face
      let rotation = orbit + Float(drag) * 0.012
      let cameraAngle: Float = face && !kit.isRaulPortrait ? 0.18 : angle.radians + rotation
      LockerPortrait(face:face,detail:angle == .detail,front:angle == .front,cameraAngle:cameraAngle,kit:kit) { renderedKit = selection }
    } else { Color.clear }
  }

  var body: some View {
    let selection = appearance + [angle.rawValue]
    CourtMenu(.form) {
      Section("Your player") {
        CourtMenuLink("Create My Player") {
          CustomAvatarView { fitted in
            selectBase(fitted,usePlayer:true)
            angle = .face
            orbit = 0
          }
        }.accessibilityIdentifier("customAvatarEditor")

        if let face = media.face {
          Button {
            selectBase(face.model,usePlayer:true)
            angle = .face
            orbit = 0
          } label: {
            Label(face.playerName ?? "My Player",systemImage:personal == nil ? "person.crop.circle" : "checkmark.circle.fill")
          }
          .accessibilityIdentifier("personalPlayer")
          .accessibilityAddTraits(personal == nil ? [] : .isSelected)
          Text(personal == nil
               ? "Select your saved player above to use your face again."
               : "Your face is active for the lobby and new matches. Choosing a roster player switches it off.")
            .font(.footnote).foregroundStyle(.secondary)
        }

        ForEach([true,false],id:\.self) { women in
          VStack(alignment:.leading,spacing:6) {
            Text(women ? "Women" : "Men").font(.subheadline)
            ScrollViewReader { row in
              ScrollView(.horizontal) {
                HStack {
                  if let saved = locker.slot(women:women) {
                    HStack(spacing:4) {
                      Button(saved.name) { selectCustom(saved) }
                        .accessibilityIdentifier(women ? "savedWomanAvatar" : "savedManAvatar")
                        .buttonStyle(.bordered)
                        .tint(currentCustom == saved ? .accentColor : .secondary)
                        .accessibilityAddTraits(currentCustom == saved ? .isSelected : [])
                      Button { deletingAvatar = saved } label: {
                        Image(systemName:"minus.circle")
                          .font(.caption)
                          .frame(width:28,height:34)
                      }
                      .buttonStyle(.plain)
                      .foregroundStyle(.secondary)
                      .accessibilityLabel("Delete \(saved.name)")
                      .accessibilityIdentifier(women ? "deleteWomanAvatar" : "deleteManAvatar")
                    }.id(women ? "savedWoman" : "savedMan")
                  }
                  ForEach(AthleteModel.selectionOrder(women:women),id:\.self) { athlete in
                    Button(athlete.displayName) { selectBase(athlete) }
                      .id(athlete.rawValue)
                      .accessibilityIdentifier(athlete.rawValue)
                      .buttonStyle(.bordered).tint(personal == nil && currentCustom == nil && model == athlete.rawValue ? .accentColor : .secondary)
                      .accessibilityAddTraits(personal == nil && currentCustom == nil && model == athlete.rawValue ? .isSelected : [])
                  }
                }
              }
              .accessibilityIdentifier(women ? "womenRoster" : "menRoster")
              .onChange(of:locker.slot(women:women)) { _, saved in
                if saved != nil { row.scrollTo(women ? "savedWoman" : "savedMan",anchor:.leading) }
              }
            }
          }
        }
      }
      Section {
        if personal == nil {
          LabeledContent("Age", value: String(base.age)).accessibilityIdentifier("avatarAge")
        }
        LabeledContent("Bot specialty", value: base.specialty).accessibilityIdentifier("avatarSpecialty")
        if let profile = AvatarBotProfile.profiles(using: botProfiles).first(where: { $0.avatar == base }) {
          LabeledContent("Bot difficulty", value: profile.level.title)
          LabeledContent("Bot strength", value: profile.label)
        }
        HStack {
          Text(name)
          Spacer()
          Text(Measurement(value:Double(base.heightCM),unit:UnitLength.centimeters),
               format:.measurement(width:.abbreviated,usage:.personHeight))
            .foregroundStyle(.secondary)
        }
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
      Section("Custom avatar") {
        Button(personal?.personalKit != nil ? "Rename my player" : currentCustom == nil ? "Name and save avatar" : "Rename saved avatar") {
          customName = personal?.playerName ?? currentCustom?.name ?? ""
          namingAvatar = true
        }.accessibilityIdentifier("nameSavedAvatar")
        if let face = media.face {
          Toggle("Use custom face",isOn:Binding(get:{ personal != nil },set:{ enabled in
            if enabled { selectBase(face.model,usePlayer:true) }
            else { _ = enablePersonal(false) }
          })).accessibilityIdentifier("useCustomFace")
          Button("Remove custom face", role: .destructive) { removingFace = true }
        }
        if let mediaError { Text(mediaError).foregroundStyle(.red) }
      }
      Section("Match kit") {
        if !fixedCut {
          Picker("Dress & outfit", selection:Binding(
            get: { look.outfit?.rawValue ?? "" },
            set: { value in
              var edited = look
              edited.outfit = MatchOutfit(rawValue:value)
              if let outfit = edited.outfit {
                edited.shirt = outfit.cut
                edited.color = outfit.color
                edited.bottoms = outfit.bottom
              }
              store(edited)
            })) {
            Text("Individual pieces").tag("")
            ForEach(MatchOutfit.allCases,id:\.self) { Text($0.rawValue).tag($0.rawValue) }
          }.accessibilityIdentifier("kitOutfit")
          Picker("Shoes",selection:binding(\.shoe)) { ForEach(CourtShoe.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
            .accessibilityIdentifier("kitShoes")
        }
        Picker("Racquet",selection:binding(\.racket)) { ForEach(RacketFinish.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
          .accessibilityIdentifier("kitRacket")
      }
      Section("Outfit") {
        Picker("Skin tone",selection:binding(\.skinTone)) {
          ForEach(SkinTone.allCases,id:\.self) { tone in
            Label { Text(tone.rawValue) } icon: { Circle().fill(Color(uiColor:tone.tint)) }.tag(tone)
          }
        }.accessibilityIdentifier("kitSkinTone")
        Picker("Color",selection:binding(\.color,piece:true)) { ForEach(KitColor.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
        if !fixedCut {
          Picker("Shirt",selection:binding(\.shirt,piece:true)) { ForEach(TennisKit.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
          if base.isWoman {
            Picker("Bottoms",selection:binding(\.skort)) { Text("Shorts").tag(false); Text("Skort").tag(true) }
              .accessibilityIdentifier("kitBottoms")
          } else {
            LabeledContent("Bottoms",value:"Shorts")
          }
          Picker("Bottoms color",selection:binding(\.bottoms)) { ForEach(KitBottomColor.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
          Picker("Wristbands",selection:binding(\.wristband)) { ForEach(Wristband.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
            .disabled(look.accessories.terryWristbands)
          Picker("Headwear",selection:binding(\.headwear)) { ForEach(KitProp.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
            .disabled(look.accessories.retroVisor)
        }
      }
      Section("Accessories") {
        Toggle("Satin hair bow & ribbons",isOn:binding(\.accessories.satinBow)).accessibilityIdentifier("kitSatinBow")
        Toggle("Retro sun visor",isOn:binding(\.accessories.retroVisor)).accessibilityIdentifier("kitRetroVisor")
        Toggle("Dainty tennis jewelry",isOn:binding(\.accessories.tennisJewelry)).accessibilityIdentifier("kitTennisJewelry")
        Picker("Varsity-striped socks",selection:binding(\.accessories.socks)) {
          ForEach(VarsitySocks.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }.accessibilityIdentifier("kitVarsitySocks")
        Toggle("Chic terry wristbands",isOn:binding(\.accessories.terryWristbands)).accessibilityIdentifier("kitTerryWristbands")
      }
      Section {
        Link("3D athlete asset credits",destination:URL(string:"https://www.makehumancommunity.org/")!)
      }
    }.navigationTitle("Avatar")
      .task {
        if let profiles: [AvatarBotProfile] = try? await account.request("cups/avatars", authenticated: false) {
          botProfiles = profiles
        }
      }
      .confirmationDialog("Remove your custom face?", isPresented: $removingFace, titleVisibility: .visible) {
        Button("Remove Custom Face", role: .destructive) {
          do { try media.removeFace(owner: account.owner); mediaError = nil }
          catch { mediaError = error.localizedDescription }
        }
      }
      .alert("Name your avatar",isPresented:$namingAvatar) {
        TextField("Avatar name",text:$customName)
        Button("Cancel",role:.cancel) {}
        Button("Save") {
          let trimmed = customName.trimmingCharacters(in:.whitespacesAndNewlines)
          guard !trimmed.isEmpty else { return }
          store(look,named:String(trimmed.prefix(32)))
        }.disabled(customName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
      }
      .alert("Delete saved avatar?",isPresented:Binding(
        get: { deletingAvatar != nil }, set: { if !$0 { deletingAvatar = nil } }),
        presenting:deletingAvatar) { avatar in
        Button("Delete \(avatar.name)",role:.destructive) {
          var state = locker
          state.delete(women:avatar.model.isWoman)
          lockerData = state.data
          deletingAvatar = nil
        }
        Button("Cancel",role:.cancel) { deletingAvatar = nil }
      } message: { avatar in
        Text("Remove \(avatar.name) from the saved avatar slot?")
      }
      .toolbar {
        ToolbarItem(placement:.topBarTrailing) {
          Button { showingStudio = true } label: { Label("Stroke studio",systemImage:"figure.tennis") }
            .accessibilityIdentifier("strokeStudio")
        }
      }
      .navigationDestination(isPresented:$showingStudio) { StrokeStudioView() }
      .onAppear {
        // Resolve the saved kit before mounting a preview keyed by its data.
        migrateWardrobe()
        visible = true
      }
      .onDisappear { visible = false; renderedKit = nil }
  }
}

// Limit frame updates to the image. The surrounding Form and its menus
// should only be notified when a newly selected kit is ready to display.
private struct LockerPortrait: View {
  let face: Bool
  let detail: Bool
  let front: Bool
  let cameraAngle: Float
  let kit: AthleteKit
  let ready: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase
  @State private var previewStart = Date.now
  @State private var portrait: UIImage?
  @State private var inView = true

  var body: some View {
    let moving = !detail && !reduceMotion && phase == .active && inView
    TimelineView(.animation(minimumInterval: kit.liveRaulPreview ? 1.0 / 30 : 1.0 / 20, paused: !moving)) { context in
      let windTime = moving ? context.date.timeIntervalSince(previewStart) : nil
      KitPreview(azimuth:cameraAngle, closeUp:face, windTime:windTime,frontWarmup:front,garmentDetail:detail,previewKit:kit) { image in
        if portrait == nil { ready() }
        portrait = image
      }
    }
    .overlay {
      if !kit.liveRaulPreview, let portrait {
        Image(uiImage:portrait).resizable().scaledToFit().accessibilityHidden(true)
      }
    }
    .onGeometryChange(for: Bool.self) { geometry in
      geometry.frame(in:.global).maxY > 128
    } action: { inView = $0 }
  }
}
