import Foundation
import Security

/// Match both the identifier and the signing team. A local build can't contact
/// the public release's service, even when the same team signs both.
public enum Distribution {
    public enum Component: String {
        #if SHAX_DISTRIBUTION
        case app = "com.goodbran.shax"
        case guardTool = "com.goodbran.shax.guard"
        case engine = "com.goodbran.shax.mihomo"
        #else
        case app = "local.shax.proxy"
        case guardTool = "local.shax.guard"
        #endif
    }

    public static func requirement(for component: Component) throws -> String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
            SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess,
            let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
        else { throw Problem("Install a signed copy of Shax to use the network helper.") }
        return try requirement(for: component, team: team)
    }

    static func requirement(for component: Component, team: String) throws -> String {
        guard team.wholeMatch(of: /[A-Z0-9]{10}/) != nil else { throw Problem("Invalid signing team.") }
        var rule = "anchor apple generic"
        #if SHAX_DISTRIBUTION
        rule += " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        #endif
        return rule + " and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(component.rawValue)\""
            + " and !(entitlement[\"com.apple.security.get-task-allow\"] exists)"
    }

    public static func verify(_ file: URL, against rule: String) throws {
        var requirement: SecRequirement?
        var executable: SecStaticCode?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(file as CFURL, [], &executable) == errSecSuccess, let executable,
              SecStaticCodeCheckValidity(executable, SecCSFlags(rawValue: kSecCSStrictValidate), requirement)
                == errSecSuccess else {
            throw Problem("Shax couldn’t verify a network component. Reinstall the signed app.")
        }
    }
}
