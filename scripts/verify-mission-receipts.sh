#!/bin/bash
# Exercise the production wire types without a simulator, credentials or live writes.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo 'import Foundation'
  echo 'struct GamificationAPI {'
  sed -n '/^    struct MissionActionResult: Decodable/,/^    func changeMission(/{ /^    func changeMission(/!p; }' EusoTrip/Services/EusoTripAPI.swift
  echo '}'
  sed -n '/^private struct DriverHaulWeekCounts:/,/^}/p' EusoTrip/Views/Driver/067A_DriverMeHubs.swift
  cat <<'SWIFT'
typealias Command = GamificationAPI.MissionCommand
typealias Receipt = GamificationAPI.MissionReceipt
let decoder = JSONDecoder()
let stamp = "2026-12-13T00:00:00.000Z"
let claim = Command(.claim, owner: 8, id: 3, completion: stamp)!
let replay = Command(.claim, owner: 8, id: 3, completion: stamp)!
precondition(claim.requestKey == replay.requestKey)
precondition(Command(.claim, owner: 8, id: 3, completion: nil) == nil)
precondition(Command(.claim, owner: 0, id: 3, completion: stamp) == nil)
precondition(Command(.cancel, owner: 8, id: -1, completion: nil) == nil)
for cmd in [claim, Command(.start, owner: 8, id: -3, completion: nil)!,
            Command(.cancel, owner: 8, id: 3, completion: nil)!] {
    let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(cmd)) as! [String: Any]
    precondition(body["expectedUserId"] as? Int == 8 && body["missionId"] as? Int == cmd.missionId)
    var record: [String: Any] = ["success": true, "receiptId": "test", "action": cmd.action.rawValue,
        "requestedMissionId": cmd.missionId, "requestKey": cmd.requestKey, "xpRecorded": 40]
    func matches(_ r: [String: Any], lookup: Bool = false) -> Bool {
        let data = try! JSONSerialization.data(withJSONObject: r)
        guard let receipt = try? decoder.decode(Receipt.self, from: data),
              let result = receipt.confirmed(cmd, lookup: lookup) else { return false }
        return result.success && result.xpRecorded == (cmd.action == .claim ? 40 : nil)
    }
    precondition(matches(record))
    for key in ["success", "receiptId", "action", "requestedMissionId", "requestKey"] {
        var missing = record
        missing[key] = nil
        precondition(!matches(missing))
    }
    for (key,value) in ["receiptId":" ", "requestedMissionId":99, "requestKey":"other",
                        "success":false, "xpRecorded":-1, "action":"other"] as [String:Any] {
        var wrong = record
        wrong[key] = value
        precondition(!matches(wrong))
    }
    record["success"] = nil
    record["outcome"] = "recorded"
    precondition(!matches(record) && matches(record, lookup: true))
    record["outcome"] = "not_recorded"
    precondition(!matches(record, lookup: true))
}
let week = #"{"userId":8,"country":"US","countryKnown":true,"countryCounted":true,"missionsCounted":2,"missionsTotal":3}"#
func summary(_ json: String, _ owner: Int) -> String? {
    (try? decoder.decode(DriverHaulWeekCounts.self, from: Data(json.utf8)))?.summary(for: owner)
}
precondition(summary(week, 8) == "2 of 3 counted this week")
precondition(summary(week, 9) == nil)
precondition(summary(week.replacingOccurrences(of: "US", with: "CA"), 8) == nil)
precondition(summary(week.replacingOccurrences(of: "countryCounted", with: "missing"), 8) == nil)
precondition(summary(week.replacingOccurrences(of: ":3", with: ":1"), 8) == nil)
print("Mission receipt and weekly account checks passed.")
SWIFT
} >"$work/main.swift"
swift "$work/main.swift"
