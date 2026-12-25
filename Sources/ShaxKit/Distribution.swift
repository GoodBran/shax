#if SHAX_DISTRIBUTION
import Foundation
import Security

/// Both sides of the privileged handoff require a specific nested executable
/// signed by the same Developer ID team as the running process.
public enum Distribution {
    public enum Component: String {
        case guardTool = "com.goodbran.shax.guard"
        case engine = "com.goodbran.shax.mihomo"
    }

    public static func requirement(for component: Component) throws -> String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
            SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess,
            let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
            team.wholeMatch(of: /[A-Z0-9]{10}/) != nil
        else { throw Problem("Cannot verify the signing team. Reinstall Shax.") }
        return "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(component.rawValue)\""
    }
}
#endif
