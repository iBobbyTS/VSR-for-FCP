import Foundation

extension Selection {
    static func read(_ manager: PROAPIAccessing, at time: CMTime) -> [Selection]? {
        guard let api = manager.api(for: FxParameterRetrievalAPI_v6.self) as? FxParameterRetrievalAPI_v6 else { return nil }
        var count = 1
        #if !QUALITY_MONITOR
        var value: Int32 = 1
        // Older documents may have no count channel.
        if api.getIntValue(&value, fromParameter: countID, at: time) {
            count = min(limit, max(1, Int(value)))
        }
        #endif
        var boxes = [Selection]()
        for slot in 0..<count {
            var edges = defaults(slot)
            for i in edges.indices {
                guard api.getFloatValue(&edges[i], fromParameter: parameter(slot, i), at: time) else { return nil }
            }
            boxes.append(Selection(edges))
        }
        return boxes
    }
}
