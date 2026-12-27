import AppKit
import Security

// Absence from the inventory is evidence to review, never proof of ownership.
struct Remnant: Identifiable {
    let id: String
    let count: Int
    let bytes: Int64
    let blocked: Bool
}

extension Cleanup {
    static func eligibleIdentifier(_ id: String) -> Bool {
        let key = id.lowercased()
        return key.count <= 180 && !key.hasPrefix("com.apple.") && !key.hasPrefix("group.")
            && !key.hasPrefix("io.github.felix0708.yeobaek") && !key.hasPrefix("com.openssh.")
            && key.range(of:#"^[a-z][a-z0-9_-]*(\.[a-z0-9_-]+){2,}$"#,options:.regularExpression) != nil
    }

    // Inspect only non-shared, bundle-ID keyed locations. Preferences and caches
    // alone are common for command-line utilities; require two independent roots.
    func traces(_ id: String) -> [CleanupLocation] {
        guard Self.eligibleIdentifier(id) else { return [] }
        return appLocations(id,name:"").filter { location in
            location.protection == nil && checkedStamp(location.path) != nil
        }
    }

    func registered(_ id: String) -> Bool {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier:id).contains {
            FileManager.default.fileExists(atPath:$0.path)
        } || !NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty
    }

    func installedIDs(_ paths: [String]) -> Set<String> {
        var ids = Set<String>()
        for path in paths {
            if let id = appID(path) { ids.insert(id.lowercased()) }
            for folder in ["Library/LoginItems","PlugIns","XPCServices","Library/SystemExtensions","Helpers","Frameworks"] {
                let root = path + "/Contents/" + folder
                guard checkedStamp(root)?.kind == S_IFDIR else { continue }
                for sub in (try? children(root)) ?? [] {
                    if let id = appID(sub) { ids.insert(id.lowercased()) }
                }
            }
        }
        for service in launchServices() {
            if Self.eligibleIdentifier(service.label) { ids.insert(service.label.lowercased()) }
        }
        return ids
    }

    func isAbsent(_ id: String, installed: Set<String>) -> Bool {
        let key = id.lowercased()
        guard Self.eligibleIdentifier(id), !installed.contains(where:{ $0 == key || key.hasPrefix($0 + ".") || $0.hasPrefix(key + ".") }),
              !registered(id) else { return false }
        // A still-installed background service may own the data without an app bundle.
        for dir in [userHome + "/Library/LaunchAgents",sharedLibrary + "/LaunchAgents",sharedLibrary + "/LaunchDaemons"] {
            if FileStamp.read(dir + "/" + id + ".plist") != nil { return false }
        }
        return FileStamp.read(sharedLibrary + "/PrivilegedHelperTools/" + id) == nil
    }

    func remnants(inventory: [String]) -> [Remnant] {
        let library = userHome + "/Library/"
        var sightings = [String:Set<String>]()
        for dir in ["Preferences","Caches","Application Support","Logs","HTTPStorages","WebKit","Saved Application State","Cookies","Application Scripts","Containers"] {
            let path = library + dir
            guard checkedStamp(path)?.kind == S_IFDIR else { continue }
            for filename in (try? FileManager.default.contentsOfDirectory(atPath:path)) ?? [] {
                var id = filename
                if let suffix = ["Preferences":".plist","Saved Application State":".savedState","Cookies":".binarycookies"][dir] {
                    guard filename.hasSuffix(suffix) else { continue }
                    id = String(filename.dropLast(suffix.count))
                }
                guard Self.eligibleIdentifier(id) else { continue }
                sightings[id,default:[]].insert(dir)
            }
        }
        let installed = installedIDs(inventory)
        var results = [Remnant]()
        for (id,dirs) in sightings where dirs.count >= 2 && isAbsent(id,installed:installed) {
            let paths = traces(id)
            guard paths.count >= 2 else { continue }
            var context = ScanContext()
            context.protectPackages = true
            var bytes: Int64 = 0
            var blocked = false
            for item in paths {
                let measured = measureDetails(item.path,context:&context)
                bytes += measured.bytes
                if !measured.complete || !measured.excludedPaths.isEmpty { blocked = true }
            }
            results.append(Remnant(id:id,count:paths.count,bytes:bytes,blocked:blocked || context.containsPackage))
        }
        return results.sorted { $0.bytes > $1.bytes }
    }

    func remnantReview(_ id: String, inventory: [String]) -> Review? {
        guard isAbsent(id,installed:installedIDs(inventory)) else { return nil }
        let matches = traces(id)
        guard !matches.isEmpty else { return nil }
        return Review(app:nil,bundleID:id,locations:matches)
    }

    // Signed metadata is used to surface shared resources for inspection only.
    func sharedLocations(_ app: String) -> [CleanupLocation] {
        var code: SecStaticCode?
        var details: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath:app) as CFURL,[],&code) == errSecSuccess,
              let code, SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&details) == errSecSuccess,
              let info = details as? [String:Any],
              let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String:Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        return groups.sorted().compactMap { group in
            guard group.range(of:#"^[a-zA-Z0-9_-]+(\.[a-zA-Z0-9_-]+)+$"#,options:.regularExpression) != nil else { return nil }
            return CleanupLocation(path:userHome + "/Library/Group Containers/" + group,label:"앱에 등록된 공유 데이터",protection:"다른 앱이 함께 사용할 수 있어 보호합니다.")
        }
    }

    private func launchServices() -> [(path:String,label:String,program:String)] {
        let roots = [userHome + "/Library/LaunchAgents",sharedLibrary + "/LaunchAgents",sharedLibrary + "/LaunchDaemons"]
        var result = [(path:String,label:String,program:String)]()
        for root in roots {
            guard checkedStamp(root)?.kind == S_IFDIR else { continue }
            for path in ((try? children(root)) ?? []).sorted() where path.hasSuffix(".plist") {
                guard checkedStamp(path)?.kind == S_IFREG,
                      let length = (try? FileManager.default.attributesOfItem(atPath:path))?[.size] as? NSNumber, length.intValue < 1_048_576,
                      let data = try? Data(contentsOf:URL(fileURLWithPath:path)),
                      let plist = try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any] else { continue }
                let label = plist["Label"] as? String ?? ""
                let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first ?? ""
                result.append((path,label,program))
            }
        }
        return result
    }

    func serviceLocations(_ app: String, id: String) -> [CleanupLocation] {
        var result = [CleanupLocation]()
        for (path,label,program) in launchServices() {
            let linked = program.hasPrefix(app + "/Contents/")
            guard linked || label == id || label.hasPrefix(id + ".") else { continue }
            let reason = "자동 실행 구성입니다. 제조사 제거 도구에서 확인하세요."
            result.append(CleanupLocation(path:path,label:linked ? "앱을 실행하는 서비스" : "식별자 관련 서비스 후보",protection:reason))
            if program.hasPrefix(sharedLibrary + "/PrivilegedHelperTools/"),
               (program as NSString).deletingLastPathComponent == sharedLibrary + "/PrivilegedHelperTools" {
                result.append(CleanupLocation(path:program,label:"서비스 보조 프로그램",protection:reason))
            }
        }
        return result
    }
}
