//
//  EmailValidation.swift
//  hackerbuddy-macos
//

import Foundation
import SwiftEmailValidator

enum EmailValidation {
    /// The invite API decides deliverability. Accept syntactically valid dotted
    /// domains even when their suffix is absent from the public TLD registry.
    static func isLikelyValid(_ raw: String) -> Bool {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return EmailSyntaxValidator.correctlyFormatted(address, compatibility: .ascii, domainValidator: {
            $0.contains(".")
        })
    }
}
