import AppKit
import Darwin

struct CleanupLocation: Identifiable {
    var id: String { path }
    let path: String
    let label: String
    var protection: String? = nil
}

struct FileStamp: Equatable {
    let volume: dev_t
    let inode: ino_t
    let kind: mode_t
    let seconds: Int
    let nanos: Int

    init(_ info: stat) {
        volume = info.st_dev
        inode = info.st_ino
        kind = info.st_mode & S_IFMT
        seconds = info.st_ctimespec.tv_sec
        nanos = info.st_ctimespec.tv_nsec
    }
    static func read(_ path: String) -> FileStamp? {
        var info = stat()
        return lstat(path,&info) == 0 ? FileStamp(info) : nil
    }
    func sameObject(as other: FileStamp?) -> Bool {
        guard let other else { return false }
        return volume == other.volume && inode == other.inode && kind == other.kind
    }
}

struct Candidate: Identifiable {
    let location: CleanupLocation
    let stamp: FileStamp?
    let bytes: Int64?
    let restriction: String?
    var path: String { location.path }
    var id: String { path }
    var selectable: Bool { restriction == nil && stamp != nil }
}

struct Review: Identifiable {
    let id = UUID()
    let app: String?
    let bundleID: String?
    let locations: [CleanupLocation]
    var vendorTools: [String] = []
    var includedServices: [String] = []
    var isRemnant: Bool { app == nil && bundleID != nil }
    var title: String { app.map { URL(fileURLWithPath:$0).deletingPathExtension().lastPathComponent } ?? bundleID ?? "파일 정리" }
}

struct MoveReport {
    var moved = [String]()
    var remaining = [String]()
    var unknown = [String]()
    var issues = [String]()
    fileprivate var destinations = [String:String]()
    var checked = false
    var freeChange: Int64?
    var summary: String {
        if moved.isEmpty && remaining.isEmpty && unknown.isEmpty && !issues.isEmpty {
            return issues.joined(separator:"\n")
        }
        var lines = ["휴지통 이동 확인 \(moved.count)개 · 남은 항목 \(remaining.count)개 · 확인 불가 \(unknown.count)개"]
        if checked && remaining.isEmpty && unknown.isEmpty && issues.isEmpty {
            lines.append("조사한 원래 경로에 남아 있는 항목이 없습니다.")
        }
        if let freeChange {
            let change = freeChange == 0 ? "변화 없음" : (freeChange > 0 ? "+" : "−") + size(abs(freeChange))
            lines.append("이동 전후 디스크 여유 공간 · " + change)
            lines.append("휴지통의 파일도 공간을 사용합니다. 이 수치에는 다른 앱의 작업도 반영돼요.")
        }
        lines += issues
        for (label,paths) in [("이동 확인",moved),("남아 있음",remaining),("확인 불가",unknown)] {
            lines += paths.map { label + "  " + $0.replacingOccurrences(of:home,with:"~") }
        }
        return lines.joined(separator:"\n")
    }
}

struct Cleanup {
    let userHome: String
    let appRoots: [String]
    let sharedLibrary: String
    init(userHome: String = home, sharedApps: String = "/Applications", sharedLibrary: String = "/Library") {
        self.userHome = userHome
        appRoots = [sharedApps, userHome + "/Applications"]
        self.sharedLibrary = sharedLibrary
    }
    private static let personal = ["Downloads","Desktop","Documents","Movies","Music","Pictures"]

    // Inspect each component. A link in a parent is just as unsafe as a linked leaf.
    func checkedStamp(_ path: String) -> FileStamp? {
        guard path.hasPrefix("/"), !path.contains("\0"), (path as NSString).standardizingPath == path else { return nil }
        var current = ""
        var stamp: FileStamp?
        for part in path.split(separator:"/") {
            current += "/" + part
            guard let file = FileStamp.read(current), file.kind == S_IFDIR || file.kind == S_IFREG else { return nil }
            stamp = file
        }
        guard stamp?.volume == FileStamp.read(userHome)?.volume else { return nil }
        return stamp
    }

    func personalPath(_ path: String) -> Bool {
        guard path.hasPrefix(userHome + "/") else { return false }
        let parts = path.dropFirst(userHome.count + 1).components(separatedBy:"/")
        guard parts.count > 1, Self.personal.contains(parts[0]) else { return false }
        return parts.allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") && !Self.protectedExtension($0) }
    }
    static func protectedExtension(_ path: String) -> Bool {
        let blocked = ["app","bundle","framework","plugin","appex","kext","systemextension","photoslibrary","photolibrary","musiclibrary","sparsebundle"]
        return blocked.contains((path as NSString).pathExtension.lowercased())
    }
    func fileReview(_ paths: [String]) -> Review? {
        guard !paths.isEmpty, paths.allSatisfy(personalPath) else { return nil }
        var kept = [String]()
        for path in Set(paths).sorted() where !kept.contains(where:{ path.hasPrefix($0 + "/") }) {
            kept.append(path)
        }
        return Review(app:nil,bundleID:nil,locations:kept.map {
            CleanupLocation(path:$0,label:URL(fileURLWithPath:$0).lastPathComponent)
        })
    }

    func appPaths() -> [String] {
        var result = [String]()
        for root in appRoots {
            for item in (try? children(root)) ?? [] where !URL(fileURLWithPath:item).lastPathComponent.hasPrefix(".") {
                if item.lowercased().hasSuffix(".app") { result.append(item) }
                else if FileStamp.read(item)?.kind == S_IFDIR && !NSWorkspace.shared.isFilePackage(atPath:item) {
                    result += ((try? children(item)) ?? []).filter { $0.lowercased().hasSuffix(".app") }
                }
            }
        }
        return result.sorted()
    }
    func appID(_ path: String) -> String? {
        // Read the current manifest instead of relying on a cached Bundle after replacement.
        let manifest = path + "/Contents/Info.plist"
        guard checkedStamp(path)?.kind == S_IFDIR, checkedStamp(manifest)?.kind == S_IFREG,
              let data = try? Data(contentsOf:URL(fileURLWithPath:manifest)),
              let info = try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              let id = info["CFBundleIdentifier"] as? String,
              id.range(of:#"^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+$"#,options:.regularExpression) != nil else { return nil }
        return id
    }
    func appLocations(_ id: String, name: String) -> [CleanupLocation] {
        let library = userHome + "/Library/"
        var personal = [
            ("Caches/" + id,"캐시"), ("Preferences/" + id + ".plist","환경설정"),
            ("Application Support/" + id,"앱 지원 데이터"), ("Saved Application State/" + id + ".savedState","저장된 창 상태"),
            ("HTTPStorages/" + id,"웹 저장소"), ("HTTPStorages/" + id + ".binarycookies","로그인 쿠키"),
            ("WebKit/" + id,"웹 데이터"), ("Logs/" + id,"로그"),
            ("Cookies/" + id + ".binarycookies","웹 쿠키"), ("Containers/" + id,"앱 컨테이너 · 문서 포함 가능"),
            ("Application Scripts/" + id,"앱 스크립트"), ("Application Support/CrashReporter/" + id + ".plist","오류 보고 설정"),
            ("Preferences/" + id + ".plist.lockfile","환경설정 잠금 파일"),
            ("Cookies/" + id + ".plist","쿠키 설정")
        ].map { CleanupLocation(path:library + $0.0,label:$0.1) }
        let hosts = library + "Preferences/ByHost"
        if checkedStamp(hosts)?.kind == S_IFDIR {
            for file in ((try? FileManager.default.contentsOfDirectory(atPath:hosts)) ?? []).sorted() {
                guard file.hasPrefix(id + "."), file.hasSuffix(".plist"),
                      UUID(uuidString:String(file.dropFirst(id.count + 1).dropLast(6))) != nil else { continue }
                personal.append(CleanupLocation(path:hosts + "/" + file,label:"이 Mac의 환경설정"))
            }
        }
        let manual = "다른 앱과 공유할 수 있어 확인만 가능해요."
        let service = "제조사의 제거 도구로 확인하세요."
        var other = [
            CleanupLocation(path:sharedLibrary + "/Preferences/" + id + ".plist",label:"공용 환경설정",protection:manual),
            CleanupLocation(path:sharedLibrary + "/Caches/" + id,label:"공용 캐시",protection:manual),
            CleanupLocation(path:sharedLibrary + "/Logs/" + id,label:"공용 로그",protection:manual),
            CleanupLocation(path:library + "LaunchAgents/" + id + ".plist",label:"사용자 시작 서비스",protection:service),
            CleanupLocation(path:sharedLibrary + "/LaunchAgents/" + id + ".plist",label:"시작 서비스",protection:service),
            CleanupLocation(path:sharedLibrary + "/LaunchDaemons/" + id + ".plist",label:"백그라운드 서비스",protection:service),
            CleanupLocation(path:sharedLibrary + "/PrivilegedHelperTools/" + id,label:"보조 프로그램",protection:service),
            CleanupLocation(path:sharedLibrary + "/Application Support/" + id,label:"공용 지원 데이터",protection:manual),
            CleanupLocation(path:library + "Group Containers/" + id,label:"공유 컨테이너",protection:manual)
        ]
        if !name.isEmpty && !name.hasPrefix(".") && name.caseInsensitiveCompare(id) != .orderedSame {
            for dir in ["Application Support","Caches","Logs"] {
                other.append(CleanupLocation(path:library + dir + "/" + name,label:"이름 일치 · 소유 앱 미확인",protection:manual))
            }
        }
        var seen = Set<String>()
        return (personal + other).filter { seen.insert($0.path.lowercased()).inserted }
    }

    // Surface possible uninstallers in Finder only. Never execute an app based on its filename.
    func vendorTools(for app:String, name:String) -> [String] {
        let parent = (app as NSString).deletingLastPathComponent
        let dirs = [parent,app + "/Contents/Resources",app + "/Contents/Helpers"]
        let markers = ["uninstall", "제거 프로그램", "설치 제거", "アンインストール"]
        return dirs.flatMap { dir -> [String] in
            guard checkedStamp(dir)?.kind == S_IFDIR else { return [] }
            return ((try? children(dir)) ?? []).filter { path in
                let file = (path as NSString).lastPathComponent.lowercased()
                return path != app && file.hasSuffix(".app") && markers.contains(where:{file.contains($0)}) &&
                    (!appRoots.contains(dir) || file.contains(name.lowercased())) && checkedStamp(path)?.kind == S_IFDIR
            }
        }.sorted()
    }

    func appReview(_ path: String, inventory: [String]) -> Review? {
        guard inventory.contains(path), let id = appID(path), path != Bundle.main.bundlePath,
              !id.lowercased().hasPrefix("com.apple."), id.lowercased() != "io.github.felix0708.yeobaek" else { return nil }
        let title = URL(fileURLWithPath:path).deletingPathExtension().lastPathComponent
        var seen = Set<String>()
        let locations = ([CleanupLocation(path:path,label:"앱 본체")] + appLocations(id,name:title)
            + sharedLocations(path) + serviceLocations(path,id:id)).filter { seen.insert($0.path.lowercased()).inserted }
        var review = Review(app:path,bundleID:id,locations:locations)
        review.vendorTools = vendorTools(for:path,name:title)
        for (dir,label) in [("Library/SystemExtensions","시스템 확장"),("Library/LoginItems","로그인 항목"),("Library/LaunchServices","보조 서비스"),("Library/LaunchDaemons","백그라운드 서비스")] {
            let folder = path + "/Contents/" + dir
            if checkedStamp(folder)?.kind == S_IFDIR, let items = try? children(folder), !items.isEmpty {
                review.includedServices.append(label)
            }
        }
        return review
    }

    func hasOtherCopy(_ review: Review, inventory: [String]) -> Bool {
        guard let id = review.bundleID, let app = review.app else { return false }
        let registered = NSWorkspace.shared.urlsForApplications(withBundleIdentifier:id).map(\.path)
        let original = FileStamp.read(app)
        if registered.contains(where:{ path in
            guard let other = FileStamp.read(path) else { return false }
            return !other.sameObject(as:original)
        }) { return true }
        return inventory.contains { $0 != app && appID($0)?.caseInsensitiveCompare(id) == .orderedSame }
    }

    func inspect(_ review: Review, otherCopy: Bool = false) -> [Candidate] {
        review.locations.compactMap { item in
            let stamp = checkedStamp(item.path)
            if stamp == nil {
                var info = stat()
                if lstat(item.path,&info) != 0 && errno == ENOENT && review.app != nil && review.app != item.path { return nil }
                return Candidate(location:item,stamp:nil,bytes:nil,restriction:"접근할 수 없거나 링크인 경로입니다.")
            }
            var context = ScanContext()
            context.protectPackages = review.app == nil
            let size = measureDetails(item.path,context:&context)
            var reason = item.protection
            if otherCopy && item.path != review.app { reason = "같은 앱의 다른 복사본이 있어 보호합니다." }
            if !size.complete || !size.excludedPaths.isEmpty { reason = "전체 내용을 확인할 수 없어 보호합니다." }
            if !size.deniedPaths.isEmpty { reason = "접근 제한 · 권한을 허용한 뒤 다시 검토할 수 있습니다." }
            if review.app != item.path && item.protection == nil && access((item.path as NSString).deletingLastPathComponent,W_OK | X_OK) != 0 {
                reason = "현재 권한으로 옮길 수 없어 제외했습니다."
            }
            if context.containsPackage { reason = "앱이나 보관함을 포함한 폴더는 보호합니다." }
            if checkedStamp(item.path) != stamp { reason = "조사 중 변경되었습니다. 다시 검토하세요." }
            return Candidate(location:item,stamp:stamp,bytes:size.excludedPaths.contains(item.path) ? nil : size.bytes,restriction:reason)
        }
    }

    // The operation is injectable so tests never have to touch the user's Trash.
    func move(_ review: Review, candidates: [Candidate], selected: Set<String>,
              running: (String,String) -> Bool, moveItem: (String) throws -> String?) -> MoveReport {
        var report = MoveReport()
        let files = candidates.filter { selected.contains($0.path) }
        let inventory = review.bundleID == nil ? [] : appPaths()
        let valid: Review?
        if let app = review.app {
            valid = appReview(app,inventory:inventory)
        } else if let id = review.bundleID {
            valid = remnantReview(id,inventory:inventory)
        } else {
            valid = fileReview(review.locations.map(\.path))
        }
        guard let valid, valid.bundleID == review.bundleID, valid.locations.map(\.path) == review.locations.map(\.path),
              !files.isEmpty, files.count == selected.count, Set(files.map(\.path)) == selected,
              files.allSatisfy({ item in
                  item.selectable && valid.locations.contains { $0.path == item.path && $0.protection == nil }
              }), review.app == nil || files.first?.path == review.app else {
            report.issues = ["선택한 항목을 제거할 수 없습니다. 경로와 앱 정보를 다시 확인하세요."]
            return report
        }
        if let app = review.app, let id = review.bundleID {
            if running(app,id) { report.issues = ["실행 중인 앱을 종료하고 다시 검토하세요."]; return report }
            if files.count > 1 && hasOtherCopy(review,inventory:inventory) {
                report.issues = ["같은 앱의 다른 복사본이 있어 관련 데이터를 보호합니다."]; return report
            }
        }
        guard files.allSatisfy({ checkedStamp($0.path) == $0.stamp }) else {
            report.issues = ["검토 후 변경된 항목이 있어 이동하지 않았습니다. 다시 검토하세요."]
            return report
        }
        do {
            let refreshed = inspect(Review(app:review.app,bundleID:review.bundleID,locations:files.map(\.location)))
            guard refreshed.count == files.count, zip(refreshed,files).allSatisfy({ current,previous in
                current.selectable && current.stamp == previous.stamp && current.bytes == previous.bytes
            }) else {
                report.issues = ["폴더 구성이 바뀌었거나 보호된 항목이 있어 이동하지 않았습니다."]
                return report
            }
        }
        for file in files {
            let path = file.path
            guard checkedStamp(path) == file.stamp else { report.issues.append("경로가 변경되어 이동을 중단했습니다."); break }
            if review.isRemnant, let id = review.bundleID, (running("",id) || !isAbsent(id,installed:installedIDs(appPaths()))) {
                report.issues.append("관련 앱이 다시 확인되어 중단했습니다.")
                break
            }
            if let app = review.app, let id = review.bundleID {
                if running(app,id) || (path != app && FileStamp.read(app) != nil) {
                    report.issues.append("앱이 다시 실행되거나 원래 위치에 나타나서 중단했습니다.")
                    break
                }
            }
            do {
                let destination = try moveItem(path)
                var info = stat()
                guard let destination, file.stamp?.sameObject(as:FileStamp.read(destination)) == true,
                      lstat(path,&info) != 0 && errno == ENOENT else {
                    report.issues.append("이동 결과를 확인할 수 없어 다음 항목을 보호했습니다.")
                    break
                }
                report.destinations[path] = destination
            } catch {
                report.issues.append("이동 중단 · " + error.localizedDescription)
                break
            }
        }
        return verify(review,candidates:candidates,previous:report)
    }

    // A service may recreate a preference or cache after the initial move.
    func verify(_ review:Review, candidates:[Candidate], previous:MoveReport) -> MoveReport {
        var report = MoveReport()
        report.checked = true
        report.freeChange = previous.freeChange
        report.destinations = previous.destinations
        report.issues = previous.issues
        var paths = review.locations.map(\.path)
        if let id = review.bundleID {
            for item in appLocations(id,name:review.isRemnant ? "" : review.title) where !paths.contains(item.path) {
                paths.append(item.path)
            }
        }
        for path in paths {
            var info = stat()
            if lstat(path,&info) == 0 {
                if checkedStamp(path) == nil || candidates.contains(where: { $0.path == path && $0.bytes == nil }) {
                    report.unknown.append(path)
                } else {
                    report.remaining.append(path)
                }
            } else if errno != ENOENT {
                report.unknown.append(path)
            } else if let destination = report.destinations[path],
                      let stamp = candidates.first(where: { $0.path == path })?.stamp,
                      stamp.sameObject(as:FileStamp.read(destination)) {
                report.moved.append(path)
            } else if candidates.contains(where:{ $0.path == path }) {
                report.unknown.append(path)
            }
        }
        return report
    }
}
