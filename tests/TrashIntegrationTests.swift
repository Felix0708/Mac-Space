import Foundation

// Opt-in only. All objects have unique names and start inside this test's own folder.
@main struct TrashTest {
    static func main() throws {
        let fm = FileManager.default
        let token = UUID().uuidString
        let root = fm.currentDirectoryPath + "/.build/test-trash-" + token
        let file = root + "/Downloads/yeobaek-test-" + token + ".txt"
        let app = root + "/Applications/YeobaekTest-" + token + ".app"
        let id = "org.example.yeobaek-test." + token
        let cache = root + "/Library/Caches/" + id
        let prefs = root + "/Library/Preferences/" + id + ".plist"
        let ghost = "org.example.removed." + token
        let ghostCache = root + "/Library/Caches/" + ghost
        let ghostPref = root + "/Library/Preferences/" + ghost + ".plist"
        let manifest = app + "/Contents/Info.plist"
        let payload = Data("Yeobaek integration test".utf8)
        let plist = try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":id,"CFBundlePackageType":"APPL"],format:.xml,options:0)
        let contents = [file:payload,manifest:plist,cache + "/test":payload,prefs:payload,
                        ghostCache + "/test":payload,ghostPref:payload]
        for (path,data) in contents {
            try fm.createDirectory(atPath:(path as NSString).deletingLastPathComponent,withIntermediateDirectories:true)
            try data.write(to:URL(fileURLWithPath:path),options:.withoutOverwriting)
        }
        let cleaner = Cleanup(userHome:root,sharedApps:root + "/SharedApps",sharedLibrary:root + "/SharedLibrary")
        let original = Dictionary(uniqueKeysWithValues:[app,cache,file,ghostCache].map { ($0,FileStamp.read($0)!) })
        var saved = [String:String]()
        func trash(_ path:String) throws -> String? {
            guard let stamp = original[path], FileStamp.read(path) == stamp else { throw CocoaError(.fileWriteUnknown) }
            var destination: NSURL?
            try fm.trashItem(at:URL(fileURLWithPath:path),resultingItemURL:&destination)
            saved[path] = destination?.path
            return destination?.path
        }
        let plan = cleaner.appReview(app,inventory:cleaner.appPaths())!
        let personal = cleaner.fileReview([file])!
        let inventory = cleaner.appPaths()
        guard cleaner.remnants(inventory:inventory).map(\.id) == [ghost],
              let old = cleaner.remnantReview(ghost,inventory:inventory) else {
            throw CocoaError(.fileReadUnknown)
        }
        let items = cleaner.inspect(plan)
        let report = cleaner.move(plan,candidates:items,selected:[app,cache],running:{ _,_ in false },moveItem:trash)
        let check = cleaner.verify(plan,candidates:items,previous:report)
        // After the app leaves, a single remaining preference must still be reviewable
        // from its removal result. Never include it in the generic two-root list.
        let followUp = cleaner.remnantReview(id,inventory:cleaner.appPaths())
        let visible = Set(cleaner.remnants(inventory:cleaner.appPaths()).map(\.id))
        let single = cleaner.move(personal,candidates:cleaner.inspect(personal),selected:[file],running:{ _,_ in false },moveItem:trash)
        let leftover = cleaner.move(old,candidates:cleaner.inspect(old),selected:[ghostCache],running:{ _,_ in false },moveItem:trash)
        for (path,destination) in saved {
            guard original[path]?.sameObject(as:FileStamp.read(destination)) == true, !fm.fileExists(atPath:path) else {
                throw CocoaError(.fileWriteFileExists)
            }
            try fm.moveItem(atPath:destination,toPath:path)
        }
        for (path,stamp) in original {
            guard stamp.sameObject(as:FileStamp.read(path)) else { throw CocoaError(.fileReadUnknown) }
        }
        for (path,bytes) in contents {
            guard try Data(contentsOf:URL(fileURLWithPath:path)) == bytes else { throw CocoaError(.fileReadCorruptFile) }
        }
        try fm.removeItem(atPath:root)
        guard single.moved == [file], single.issues.isEmpty, single.remaining.isEmpty, single.unknown.isEmpty,
              followUp?.locations.map(\.path) == [prefs], visible == [ghost],
              leftover.moved == [ghostCache], leftover.remaining == [ghostPref],
              leftover.issues.isEmpty, leftover.unknown.isEmpty,
              report.moved == [app,cache], check.moved == report.moved, check.remaining == [prefs],
              check.issues.isEmpty, check.unknown.isEmpty else {
            print("FAIL: isolated Trash verification"); exit(1)
        }
        print("PASS: macOS Trash, isolated app + cache + personal file + remnant, unselected preferences preserved, identities and restored contents verified")
    }
}
