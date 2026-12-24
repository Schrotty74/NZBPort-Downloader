/// Hands out a server's articles in order as workers get a connection.
actor DirectSegmentAssignments {
    private let indices: [Int]
    private var nextOffset = 0

    init(_ indices: [Int]) { self.indices = indices }

    var pending: ArraySlice<Int> { indices[nextOffset...] }

    func next() -> Int? {
        guard nextOffset < indices.count else { return nil }
        defer { nextOffset += 1 }
        return indices[nextOffset]
    }
}
