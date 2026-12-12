import SwiftUI
enum HomeWidgetSpan: String, Codable, CaseIterable, Hashable {
    case compact, half, full

    var grid: (w: Int, h: Int) {
        switch self {
        case .compact: return (12, 4)
        case .half: return (6, 6)
        case .full: return (12, 8)
        }
    }

    static func from(w: Int, h: Int) -> HomeWidgetSpan {
        if w <= 6 { return .half }
        return h <= 4 ? .compact : .full
    }

    var menuLabel: String {
        switch self {
        case .compact: return "Compact"
        case .half: return "Half width"
        case .full: return "Full width"
        }
    }

    var menuIcon: String {
        switch self {
        case .compact: return "rectangle.compress.vertical"
        case .half: return "rectangle.split.2x1"
        case .full: return "rectangle"
        }
    }

    func stepped(_ direction: AccessibilityAdjustmentDirection) -> HomeWidgetSpan {
        let values = Self.allCases
        guard let index = values.firstIndex(of: self) else { return self }
        switch direction {
        case .increment: return values[min(index + 1, values.count - 1)]
        case .decrement: return values[max(index - 1, 0)]
        @unknown default: return self
        }
    }
}
struct HomeWidgetSlot: Codable, Hashable, Identifiable {
    let widgetId: String
    var x: Int
    var y: Int
    var w: Int
    var h: Int
    var id: String { widgetId }

    var span: HomeWidgetSpan { HomeWidgetSpan.from(w: w, h: h) }
}
struct HomeBoardSides: Codable, Equatable {
    var trailing: [String: Bool] = [:]
    var swapped = false
    var joined = false

    static func canSplit(width: CGFloat, regular: Bool, accessible: Bool) -> Bool {
        regular && width >= 644 && !accessible
    }

    func placements(_ rows: [[HomeWidgetSlot]]) -> [String: Bool] {
        var result = [String: Bool]()
        for (index, row) in rows.enumerated() {
            for slot in row {
                result[slot.widgetId] = trailing[slot.widgetId] ?? !index.isMultiple(of: 2)
            }
        }
        return result
    }

    static func pack(_ slots: [HomeWidgetSlot]) -> [[HomeWidgetSlot]] {
        var rows = [[HomeWidgetSlot]]()
        for slot in slots {
            if slot.span == .half, let last = rows.last, last.count == 1, last[0].span == .half {
                rows[rows.count - 1].append(slot)
            } else {
                rows.append([slot])
            }
        }
        return rows
    }

    func rows(_ slots: [HomeWidgetSlot], on side: Bool) -> [[HomeWidgetSlot]] {
        let map = placements(Self.pack(slots))
        return Self.pack(slots.filter { map[$0.widgetId] == side })
    }

    static func dropID(_ values: [String], token: UUID, slots: [HomeWidgetSlot]) -> String? {
        let prefix = token.uuidString + "/"
        guard values.count == 1, let value = values.first, value.hasPrefix(prefix) else { return nil }
        let id = String(value.dropFirst(prefix.count))
        return slots.contains { $0.widgetId == id } ? id : nil
    }
}
let token = UUID()
var trials = 0
for width in [0,320,390,440,600,643,644,800,951,1024] {
 for regular in [true,false] {
  for accessible in [true,false] {
   precondition(HomeBoardSides.canSplit(width:CGFloat(width),regular:regular,accessible:accessible) == (regular && !accessible && width >= 644))
  }
 }
}
for count in 0...15 {
 for pattern in 0..<(1 << min(count,7)) {
    let slots = (0..<count).map { i in
        HomeWidgetSlot(widgetId:String(i),x:0,y:i,w:(pattern & (1<<i)) == 0 ? 12 : 6,h:6)
    }
    var sides = HomeBoardSides()
    let original = HomeBoardSides.pack(slots)
    precondition(original.flatMap{$0} == slots)
    let start = sides.placements(original)
    for side in [false,true] {
        precondition(sides.rows(slots,on:side).flatMap{$0} == slots.filter { start[$0.id] == side })
    }
    for slot in slots {
        let drag = [token.uuidString+"/"+slot.id]
        precondition(HomeBoardSides.dropID(drag,token:token,slots:slots) == slot.id)
        precondition(HomeBoardSides.dropID(drag,token:UUID(),slots:slots) == nil)
        precondition(HomeBoardSides.dropID(drag+drag,token:token,slots:slots) == nil)
        precondition(HomeBoardSides.dropID([slot.id],token:token,slots:slots) == nil)
        var moved = slots.filter{$0.id != slot.id}
        moved.insert(slot,at:0)
        sides.trailing = start
        sides.trailing[slot.id] = !start[slot.id]!
        let dest = sides.rows(moved,on:!start[slot.id]!).flatMap{$0}
        let source = sides.rows(moved,on:start[slot.id]!).flatMap{$0}
        precondition(dest.first == slot && source.allSatisfy{$0.id != slot.id})
        precondition(Set(source+dest) == Set(slots) && source.count+dest.count == slots.count)
        sides.swapped.toggle()
        sides.joined.toggle()
        let restored = try JSONDecoder().decode(HomeBoardSides.self,from:JSONEncoder().encode(sides))
        precondition(restored == sides)
        trials += 1
    }
 }
}
print("PASS",trials,"side moves, slot integrity, saved placement and stale or foreign drag rejection. 40 window cases.")
