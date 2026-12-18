import Foundation

@main struct Checks {
    @MainActor static func main() throws {
        try checkManifests()
        print("Manifests PASS")
        try checkTrends()
        print("Trends PASS")
    }
}
