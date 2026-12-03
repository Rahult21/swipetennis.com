
extension ReplayAthlete {
  var solvedLegs: [SolvedLeg] { [true,false].map { athlete!.solvedLeg(right:$0) } }
}
