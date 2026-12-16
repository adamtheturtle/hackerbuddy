//
//  LivenessSettings+Storage.swift
//  hackerbuddy-macos
//

import Foundation

extension LivenessSettings {
    static func clearSeen(accountID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: seenKey(accountID))
    }
}
