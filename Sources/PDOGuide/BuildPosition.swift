/// Which step is on screen, and how far the builder has come. Looking at other parts must never lose
/// the place in a model that takes weeks to build.
package struct BuildPosition: Equatable {
    package private(set) var shown: Int
    package private(set) var reached: Int
    private let count: Int

    package init(reached: Int, of count: Int) {
        self.count = count
        self.reached = (0..<count).contains(reached) ? reached : 0
        shown = self.reached
    }

    package var isLookingAround: Bool { shown != reached }

    package mutating func look(at step: Int) {
        if (0..<count).contains(step) { shown = step }
    }

    /// Next and Back. They count as progress unless the builder is just looking around.
    package mutating func advance(by offset: Int) {
        let counts = !isLookingAround
        look(at: shown + offset)
        if counts { continueFromHere() }
    }

    package mutating func continueFromHere() { reached = shown }
}
