
struct SolvedLeg {
  let hip, knee, ankle: SIMD3<Float>
  let rotation: simd_quatf
  let clearance: Float
}
extension AnatomicalAthlete {
  func solvedLeg(right: Bool) -> SolvedLeg {
    func point(_ j: Joint) -> SIMD3<Float> {
      transforms[index[j]!].translation*modelScale + entity.position
    }
    let i = index[right ? .footR : .footL]!
    let sole = soles[right ? 1 : 0]
    return SolvedLeg(hip:point(right ? .thighR : .thighL),knee:point(right ? .shinR : .shinL),
      ankle:point(right ? .footR : .footL),rotation:transforms[i].rotation*bindRotation[i].inverse,
      clearance:max(0,min(sole.toe.y,sole.heel.y)))
  }
}
