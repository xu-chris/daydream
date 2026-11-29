import Testing
@testable import DaydreamCore

@Suite struct InstallLocationTests {
    let home = "/Users/kim"

    @Test(arguments: [
        ("/Applications/Daydream.app", InstallLocation.applications),
        ("/Applications/Tools/Daydream.app/", .applications),
        ("/Users/kim/Applications/Daydream.app", .userApplications),
        ("/Volumes/Daydream/Daydream.app", .diskImage),
        ("/private/var/folders/ab/xyz/T/AppTranslocation/1234-ABCD/d/Daydream.app", .translocated),
        ("/Users/kim/Developer/Daydream/build/Daydream.app", .development),
        ("/Users/kim/Library/Developer/Xcode/DerivedData/Daydream-abc/Build/Products/Debug/Daydream.app", .development),
        ("/Users/kim/Developer/Daydream/.build/xcode/Build/Products/Release/Daydream.app", .development),
        ("/Users/kim/Downloads/Daydream.app", .elsewhere),
        ("/Users/kim/Desktop/Daydream.app", .elsewhere),
        ("/Users/other/Applications/Daydream.app", .elsewhere),
    ])
    func `the place is recognised from the path`(path: String, expected: InstallLocation) {
        #expect(InstallLocation.of(bundlePath: path, home: home) == expected)
    }

    @Test func `only the two Applications folders count as installed`() {
        #expect(InstallLocation.applications.isInstalled)
        #expect(InstallLocation.userApplications.isInstalled)
        for other in [InstallLocation.diskImage, .translocated, .development, .elsewhere] {
            #expect(!other.isInstalled)
        }
    }

    @Test func `moving is offered wherever the app would not last, but not to a developer`() {
        #expect(InstallLocation.diskImage.shouldOfferInstalling)
        #expect(InstallLocation.translocated.shouldOfferInstalling)
        #expect(InstallLocation.elsewhere.shouldOfferInstalling)
        #expect(!InstallLocation.development.shouldOfferInstalling)
        #expect(!InstallLocation.applications.shouldOfferInstalling)
        #expect(!InstallLocation.userApplications.shouldOfferInstalling)
    }
}
