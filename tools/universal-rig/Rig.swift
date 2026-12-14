// Presets exercise the same deformation field as Create My Player.
struct RigProfile {
  let name: String
  let slot: AthleteModel
  let rig: UniversalRig
  var base: AthleteModel { rig.female ? .woman : .man }

  static let players = [
    Self(name:"Kai", slot:.remy, rig:.init(female:false, cheek:3, jaw:-6, chin:-4, brow:-2, tilt:2,
         noseWidth:2, noseLength:-3, noseDepth:-3, lipWidth:-4, upperLip:0.5, bow:1,
         shoulders:-10, waist:-12, hips:-6, crown:-9, sweep:26)),
    Self(name:"Dorian", slot:.ellis, rig:.init(female:false, cheek:5, jaw:4, chin:2, brow:2, tilt:-1,
         noseWidth:4, noseLength:-2, noseDepth:-4, lipWidth:4, upperLip:2, bow:-0.5,
         shoulders:12, waist:4, hips:6, crown:-24, sweep:0)),
    Self(name:"Leon", slot:.finn, rig:.init(female:false, cheek:-5, jaw:-4, chin:7, brow:-3, tilt:0,
         noseWidth:-3, noseLength:4, noseDepth:5, lipWidth:-2, upperLip:-2, bow:-1,
         shoulders:3, waist:-4, hips:-8, crown:-12, sweep:-12)),
    Self(name:"Ines", slot:.faye, rig:.init(female:true, cheek:-3, jaw:0, chin:1, brow:3, tilt:1,
         noseWidth:-2, noseLength:3, noseDepth:4, lipWidth:1, upperLip:0, bow:2,
         shoulders:-6, waist:-9, hips:6, crown:-18, sweep:4)),
    Self(name:"Amara", slot:.zuri, rig:.init(female:true, cheek:2, jaw:8, chin:-3, brow:1, tilt:-1,
         noseWidth:4, noseLength:-3, noseDepth:-2, lipWidth:3, upperLip:2, bow:0.5,
         shoulders:10, waist:1, hips:10, crown:-8, sweep:-3)),
    Self(name:"Liv", slot:.sylvie, rig:.init(female:true, cheek:-1, jaw:4, chin:3, brow:-2, tilt:2.5,
         noseWidth:-3, noseLength:-1, noseDepth:-3, lipWidth:-3, upperLip:-1.8, bow:-0.7,
         shoulders:-4, waist:-6, hips:-5, crown:-26, sweep:-6))
  ]
}
