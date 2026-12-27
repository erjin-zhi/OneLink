import Foundation

/// A snapshot for the illustrated guide. An unknown edge stays unknown in the copy.
public struct GuideDemo: Equatable {
    public let deviceID: UUID?
    public let name: String
    public let screenID: String?
    public let edge: Edge?
    public let dwell: DwellTime

    public static func options(devices: [Neighbor], layout: [LinkPosition], dwell: DwellTime) -> [GuideDemo] {
        guard !devices.isEmpty else {
            return [GuideDemo(deviceID: nil, name: "", screenID: nil, edge: nil, dwell: dwell)]
        }
        var options: [GuideDemo] = []
        for device in devices {
            let positions = device.manualEdge == nil ? device.positions(in: layout) : []
            if positions.isEmpty {
                options.append(GuideDemo(deviceID: device.id, name: device.name, screenID: nil,
                                         edge: device.manualEdge, dwell: dwell))
                continue
            }
            // Several remote anchors can describe the same local edge.
            var seen: [String: Set<Edge>] = [:]
            for position in positions where seen[position.screenID, default: []].insert(position.edge).inserted {
                options.append(GuideDemo(deviceID: device.id, name: device.name, screenID: position.screenID,
                                         edge: position.edge, dwell: dwell))
            }
        }
        return options
    }

    public var displayEdge: Edge { edge ?? .right }
    public var secondsText: String {
        dwell.milliseconds.isMultiple(of: 1000) ? String(dwell.milliseconds / 1000) : dwell.text
    }

    public var arrival: Double { 1.12 }
    public var trigger: Double { arrival + dwell.seconds }
    public var finish: Double { trigger + 1.25 }

    public func holdProgress(at elapsed: Double) -> Double {
        guard elapsed > arrival else { return 0 }
        guard elapsed < trigger else { return 1 }
        return (elapsed - arrival) / (trigger - arrival)
    }
}
