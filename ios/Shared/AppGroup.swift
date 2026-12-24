import Foundation

/// The app group in which the app leaves the streak for the widget.
///
/// SideStore and AltStore sign the app with the user's own Apple account and
/// add its team id to the group's name, so the name is read from the profile
/// the running app was signed with.
enum AppGroup {
  private static let name = "group.com.berger.kalorat"

  static let identifier: String = {
    guard
      let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
      let profile = try? Data(contentsOf: url),
      let start = profile.range(of: Data("<?xml".utf8)),
      let end = profile.range(of: Data("</plist>".utf8)),
      start.lowerBound < end.upperBound,
      let plist = try? PropertyListSerialization.propertyList(
        from: profile[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
      let entitlements = plist["Entitlements"] as? [String: Any],
      let groups = entitlements["com.apple.security.application-groups"] as? [String]
    else { return name }
    return groups.first { $0.hasPrefix(name) } ?? name
  }()
}
