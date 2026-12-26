import Foundation

public enum ReleaseVersion {
  public static func latest(in response: Data) throws -> String? {
    struct Release: Decodable {
      let tagName: String
      let draft: Bool
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let releases = try decoder.decode([Release].self, from: response)
    return releases.filter { !$0.draft }.map(\.tagName).filter(isBuild).max()
  }

  public static func isBuild(_ tag: String) -> Bool {
    tag.utf8.count == 14 && tag.utf8.allSatisfy { (48...57).contains($0) }
  }
}
