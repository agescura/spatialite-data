extension Double {
    /// The same direction, written so that an arrow takes the short way from the previous one: from
    /// 350° to 10° it turns 20°, not 340°.
    func closestTurn(to previous: Double) -> Double {
        previous + (self - previous).remainder(dividingBy: 360)
    }
}
