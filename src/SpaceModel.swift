import SwiftUI
import AppKit
import CoreServices
import Darwin

struct Entry: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let bytes: Int64
    var complete: Bool = true
    var excludedPaths: [String] = []
    var lastUsed: Date? = nil
    var excluded: Bool { excludedPaths.contains(path) }
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}
func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: max(0,n), countStyle: .file) }
func lastUsedDate(_ path: String) -> Date? {
    guard let item = MDItemCreate(nil, path as CFString) else { return nil }
    return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
}
let home = FileManager.default.homeDirectoryForCurrentUser.path
let colors: [Color] = [Color(red:0.34,green:0.45,blue:0.86), Color(red:0.40,green:0.64,blue:0.56), Color(red:0.77,green:0.58,blue:0.36), Color(red:0.63,green:0.48,blue:0.76), Color(red:0.80,green:0.48,blue:0.53), Color(red:0.38,green:0.63,blue:0.75)]
let ink = Color.primary
let muted = Color.secondary
let accent = Color(nsColor: NSColor(name: nil) {
    $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(red:0.47,green:0.59,blue:0.96,alpha:1)
        : NSColor(red:0.28,green:0.40,blue:0.77,alpha:1)
})

let dataRoot = "/System/Volumes/Data"
let systemResources = dataRoot + "/System"
let assetRoot = systemResources + "/Library/AssetsV2"
let simulatorRoot = assetRoot + "/com_apple_MobileAsset_iOSSimulatorRuntime"

struct VolumeUsage {
    let total: Int64
    let free: Int64
    let data: Int64
    let other: [String:Int64]
    var outsideData: Int64 { total - free - data }

    static func parse(_ list: [String:Any], device: String) -> VolumeUsage? {
        guard let containers = list["Containers"] as? [[String:Any]] else { return nil }
        for container in containers {
            guard let volumes = container["Volumes"] as? [[String:Any]],
                  let current = volumes.first(where: { $0["DeviceIdentifier"] as? String == device }),
                  let data = current["CapacityInUse"] as? Int64,
                  let total = container["CapacityCeiling"] as? Int64,
                  let free = container["CapacityFree"] as? Int64,
                  total > 0, free >= 0, free <= total, data >= 0, data <= total - free else { continue }
            var groups = [String:Int64]()
            var remaining = total - free - data
            for volume in volumes where volume["DeviceIdentifier"] as? String != device {
                guard let bytes = volume["CapacityInUse"] as? Int64, bytes > 0, bytes <= remaining else { continue }
                let label: String
                switch (volume["Roles"] as? [String])?.first {
                case "System": label = "macOS"
                case "Preboot": label = "시동 데이터"
                case "Recovery": label = "복구 영역"
                case "VM": label = "가상 메모리"
                case "Update": label = "시스템 업데이트"
                default: label = "다른 볼륨"
                }
                groups[label,default:0] += bytes
                remaining -= bytes
            }
            if remaining > 0 { groups["APFS 컨테이너 차이"] = remaining }
            return VolumeUsage(total:total, free:free, data:data, other:groups)
        }
        return nil
    }

    static func diskInfo(_ args: [String]) -> [String:Any]? {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath:"/usr/sbin/diskutil")
        task.arguments = args
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { return nil }
            return try PropertyListSerialization.propertyList(from:output,format:nil) as? [String:Any]
        } catch { return nil }
    }
    static func snapshotCount() -> Int? {
        (diskInfo(["apfs","listSnapshots",dataRoot,"-plist"])?["Snapshots"] as? [[String:Any]])?.count
    }
    static func read() -> VolumeUsage? {
        guard let device = diskInfo(["info","-plist",dataRoot])?["DeviceIdentifier"] as? String,
              let list = diskInfo(["apfs","list","-plist"]) else { return nil }
        return parse(list,device:device)
    }
}

struct Measurement {
    let bytes: Int64
    let complete: Bool
    var excludedPaths: [String] = []
    var deniedPaths: [String] = []
}
private struct FileIdentity: Hashable {
    let device: dev_t
    let inode: ino_t
}
// Only the hard-link index is shared. Never hold a lock while waiting on a directory or a permission dialog.
final class LinkIndex: @unchecked Sendable {
    private var seen = Set<FileIdentity>()
    private let lock = NSLock()
    func first(_ info: stat) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return seen.insert(FileIdentity(device:info.st_dev,inode:info.st_ino)).inserted
    }
}

struct ScanContext {
    var links = LinkIndex()
    var volume: dev_t?
    var protectPackages = false
    var containsPackage = false
    var groups = [String:Int64]()
    var groupRoot = home + "/Library"
}
func measureDetails(_ path: String) -> Measurement {
    var context = ScanContext()
    return measureDetails(path,context:&context)
}
func measureDetails(_ path: String, context: inout ScanContext) -> Measurement {
    var bytes: Int64 = 0
    var complete = true
    var excluded = Set<String>()
    var denied = Set<String>()
    var pending = [path]
    // Pending siblings mark the end of each direct child in the depth-first walk.
    let grouped = path == context.groupRoot
    var levels = 0
    var group: String?
    var start: Int64 = 0
    var device = context.volume
    func skip(_ current: String, error: Int32) {
        // These paths are outside the readable snapshot, not an unfinished scan.
        if error == EACCES || error == EPERM { denied.insert(current) }
        if [EACCES, EPERM, ENOENT, ENOTDIR, ELOOP].contains(error) { excluded.insert(current) }
        else { complete = false }
    }
    while let current = pending.popLast() {
        if grouped && pending.count < levels {
            if let group { context.groups[group] = bytes - start }
            levels = pending.count
            group = StorageAudit.libraryGroups[(current as NSString).lastPathComponent]
            start = bytes
        }
        autoreleasepool {
            var info = stat()
            guard lstat(current,&info) == 0 else { skip(current,error:errno); return }
            let kind = info.st_mode & S_IFMT
            if kind == S_IFLNK { return }
            if device == nil { device = info.st_dev }
            if info.st_dev != device { excluded.insert(current); return }
            if kind == S_IFDIR {
                if context.protectPackages && Cleanup.protectedExtension(current) {
                    context.containsPackage = true
                }
                guard access(current,R_OK | X_OK) == 0 else { skip(current,error:errno); return }
                // O_NOFOLLOW also protects against a directory becoming a symlink after lstat.
                let fd = open(current,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard fd >= 0 else { skip(current,error:errno); return }
                guard let dir = fdopendir(fd) else { let error = errno; close(fd); skip(current,error:error); return }
                defer { closedir(dir) }
                guard fstat(fd,&info) == 0 else { skip(current,error:errno); return }
                if info.st_dev != device { excluded.insert(current); return }
                bytes += Int64(info.st_blocks) * 512
                while true {
                    errno = 0
                    guard let entry = readdir(dir) else {
                        if errno != 0 { skip(current,error:errno) }
                        break
                    }
                    let name = withUnsafePointer(to:&entry.pointee.d_name) {
                        $0.withMemoryRebound(to:CChar.self,capacity:Int(entry.pointee.d_namlen)+1) { String(cString:$0) }
                    }
                    if name != "." && name != ".." { pending.append((current as NSString).appendingPathComponent(name)) }
                }
                if grouped && current == path { levels = pending.count }
            } else {
                // lstat already supplied allocated size. No file content access is needed.
                if info.st_nlink > 1 && !context.links.first(info) { return }
                // Allocated blocks include sparse-file behavior without reading file contents.
                bytes += Int64(info.st_blocks) * 512
            }
        }
    }
    if let group { context.groups[group] = bytes - start }
    return Measurement(bytes:bytes,complete:complete,excludedPaths:excluded.sorted(),deniedPaths:denied.sorted())
}
func measure(_ path: String) -> (Int64, Bool) {
    let measurement = measureDetails(path)
    return (measurement.bytes,measurement.complete)
}
func children(_ path: String) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath:path).map { (path as NSString).appendingPathComponent($0) }.filter { p in
        // Symbolic links can lead outside the inspected folder or count data twice.
        (try? URL(fileURLWithPath:p).resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) != true
    }
}
func scanRoots(_ userHome: String, names: [String], dataNames: [String] = []) -> [String] {
    // Expand Users only for the current home and Shared. Never cross mounted volumes.
    let additional = dataNames.filter {
        !["", ".", "..", "Users", "Volumes", "home", "mnt", "Applications", "Library", "System", "private", "opt", "usr"].contains($0) && !$0.contains("/")
    }.map { dataRoot + "/" + $0 }
    return names.filter { !$0.isEmpty && !$0.contains("/") && $0 != "." && $0 != ".." }
        .map { userHome + "/" + $0 } + ["/Applications", "/Library", "/private", "/opt", dataRoot + "/usr", systemResources, "/Users/Shared"] + additional
}
func scanBatches(_ roots: [String], userHome: String) -> [[String]] {
    let independent = Set(["Desktop","Documents","Downloads","Library","Pictures","Movies","Music",".Trash"].map { userHome + "/" + $0 })
    let regular = roots.filter { !independent.contains($0) }
    return ([regular] + roots.filter { independent.contains($0) }.map { [$0] }).filter { !$0.isEmpty }
}

final class SpaceModel: ObservableObject {
    @Published var snapshotCount: Int?
    @Published var audit: StorageAudit?
    @Published var libraryBuckets = [String:Int64]()
    @Published var checkingSystem = false
    @Published var systemNote = ""
    @Published var auditMissing = false
    @Published var remnantSearch = ""
    @Published var remnants = [Remnant]()
    @Published var findingRemnants = false
    @Published var pendingRoots = Set<String>()
    @Published var deniedPaths = Set<String>()
    var pendingNames: String {
        let labels = ["Desktop":"데스크탑","Documents":"문서","Downloads":"다운로드","Music":"음악","Movies":"동영상","Pictures":"사진",".Trash":"휴지통","Library":"라이브러리"]
        return pendingRoots.sorted().map { path in
            let name = (path as NSString).lastPathComponent
            return path.hasPrefix(home + "/") ? (labels[name] ?? name) : name
        }.joined(separator:" · ")
    }
    @Published var volumes: VolumeUsage?
    @Published var total: Int64 = 0
    @Published var free: Int64 = 0
    @Published var entries: [Entry] = []
    @Published var apps: [Entry] = []
    @Published var detail: [Entry] = []
    @Published var folder = ""
    @Published var detailSearch = ""
    @Published var detailSortByName = false
    @Published var appSortByLastUsed = false
    private let detailLock = NSLock()
    private var detailToken = 0
    @Published var scanning = false
    @Published var detailBusy = false
    @Published var status = "저장 공간을 확인하고 있어요"
    @Published var incomplete = 0
    @Published var detailIncomplete = 0
    @Published var search = ""
    @Published var page = 0
    let cleanup = Cleanup()
    @Published var review: Review?
    @Published var notice = ""
    @Published var fileSelection = Set<String>()
    @Published var loadingApps = false
    private var rescanPending = false
    @Published var candidates: [Candidate] = []
    @Published var selected: Set<String> = []
    @Published var preparing = false
    @Published var deleting = false
    @Published var result = ""
    @Published var lastReport: MoveReport?
    @Published var verifying = false
    var eligible: Set<String> { Set(candidates.filter(\.selectable).map(\.path)) }
    func checkAgain() {
        guard let review, let lastReport, !verifying, !deleting else { return }
        verifying = true
        let snapshot = candidates
        DispatchQueue.global(qos:.utility).async {
            let report = self.cleanup.verify(review,candidates:snapshot,previous:lastReport)
            DispatchQueue.main.async {
                guard self.review?.id == review.id else { return }
                self.verifying = false
                self.lastReport = report
                self.result = report.summary
            }
        }
    }
    @Published var confirm = false
    func openPermissions() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
    func recordMeasurement(_ path: String, bytes: Int64, complete: Bool, excludedPaths: [String] = []) {
        entries.append(Entry(path:path,bytes:bytes,complete:complete,excludedPaths:excludedPaths))
        // Only unexpected read failures make the readable scope incomplete.
        if !complete { incomplete += 1 }
    }
    var used: Int64 { max(0,total-free) }
    var remainingBytes: Int64 { (volumes?.data ?? used) - measuredBytes }
    var measuredBytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
    var excludedPaths: [String] { Array(Set(entries.flatMap(\.excludedPaths))).sorted() }
    var sorted: [Entry] { entries.sorted { $0.bytes > $1.bytes } }
    var filteredApps: [Entry] {
        apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }.sorted { a, b in
            if appSortByLastUsed {
                switch (a.lastUsed, b.lastUsed) {
                case let (x?, y?) where x != y: return x < y
                case (nil, _?): return true
                case (_?, nil): return false
                default: break
                }
            }
            return a.bytes > b.bytes
        }
    }
    var filteredDetail: [Entry] {
        let visible = detail.filter { !$0.excluded && (detailSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(detailSearch)) }
        return detailSortByName
            ? visible.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            : visible.sorted { $0.bytes > $1.bytes }
    }
    func capacity() {
        if let a = try? FileManager.default.attributesOfFileSystem(forPath:"/System/Volumes/Data") {
            total = (a[.systemSize] as? NSNumber)?.int64Value ?? 0
            free = (a[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        }
    }
    func applyUsage(_ usage: VolumeUsage?) {
        if let usage {
            volumes = usage
            total = usage.total
            free = usage.free
        } else if volumes == nil { capacity() }
    }
    func scan(storageOnly:Bool = false) {
        guard !scanning && !loadingApps && !deleting && !checkingSystem else { return }
        systemNote = ""
        scanning = true
        entries = []; apps = []; incomplete = 0; volumes = nil
        if !storageOnly { remnants = [] }
        pendingRoots = []; deniedPaths = []; status = "조사 준비 중"
        capacity()
        libraryBuckets = [:]; snapshotCount = nil; audit = nil
        if !storageOnly { loadApplications() }
        let queue = DispatchQueue.global(qos:.utility)
        queue.async {
            let fm = FileManager.default
            let names = try? fm.contentsOfDirectory(atPath:home)
            let dataNames = try? fm.contentsOfDirectory(atPath:dataRoot)
            if names == nil || dataNames == nil { DispatchQueue.main.async { self.incomplete += 1 } }
            let roots = scanRoots(home,names:names ?? [],dataNames:dataNames ?? []).sorted()
            let links = LinkIndex()
            let volume = FileStamp.read(dataRoot)?.volume
            let group = DispatchGroup()
            queue.async(group:group) {
                let usage = VolumeUsage.read()
                let count = VolumeUsage.snapshotCount()
                let reference = storageOnly ? nil : usage.flatMap(StorageAudit.load)
                DispatchQueue.main.async {
                    self.applyUsage(usage)
                    self.snapshotCount = count
                    self.audit = reference
                }
            }
            for batch in scanBatches(roots,userHome:home) {
                queue.async(group:group) {
                    var context = ScanContext(links:links,volume:volume)
                    for path in batch {
                        var info = stat()
                        if lstat(path,&info) == 0 {
                            if info.st_mode & S_IFMT == S_IFLNK { continue }
                        } else if errno == ENOENT { continue }
                        DispatchQueue.main.async {
                            self.pendingRoots.insert(path)
                            self.status = "조사 중 · " + self.pendingNames
                        }
                        let measured = measureDetails(path,context:&context)
                        let groups = context.groups
                        DispatchQueue.main.async {
                            if path == home + "/Library" { self.libraryBuckets = groups }
                            self.pendingRoots.remove(path)
                            self.deniedPaths.formUnion(measured.deniedPaths)
                            self.recordMeasurement(path,bytes:measured.bytes,complete:measured.complete,excludedPaths:measured.excludedPaths)
                            self.status = self.pendingRoots.isEmpty ? "집계 중" : "조사 중 · " + self.pendingNames
                        }
                    }
                }
            }
            group.notify(queue:queue) {
                let usage = VolumeUsage.read()
                DispatchQueue.main.async {
                    self.applyUsage(usage)
                    self.scanning = false
                    if !storageOnly { self.reloadAudit() }
                    if self.rescanPending && !self.loadingApps {
                        self.rescanPending = false
                        self.scan()
                        return
                    }
                    self.status = (self.incomplete > 0 ? "조사 종료 · 읽기 오류 있음 · " : "조사 완료 · ") + Date().formatted(date:.omitted,time:.shortened)
                }
            }
        }
    }
    func reloadAudit() {
        audit = volumes.flatMap(StorageAudit.load)
        auditMissing = false
    }
    func loadRemnants() {
        guard !findingRemnants else { return }
        findingRemnants = true
        DispatchQueue.global(qos:.utility).async {
            let found = self.cleanup.remnants(inventory:self.cleanup.appPaths())
            DispatchQueue.main.async {
                self.remnants = found
                self.findingRemnants = false
            }
        }
    }
    func reviewRemnant(_ id:String) {
        guard let plan = cleanup.remnantReview(id,inventory:cleanup.appPaths()) else {
            notice = "앱이 설치되어 있거나 관련 경로가 바뀌었습니다. 다시 조사하세요."
            return
        }
        prepare(plan)
    }
    func loadApplications() {
        loadRemnants()
        loadingApps = true
        DispatchQueue.global(qos:.utility).async {
            var batch = [Entry]()
            var flushed = Date()
            func flush(_ force: Bool = false) {
                guard !batch.isEmpty && (force || Date().timeIntervalSince(flushed) >= 0.15) else { return }
                let chunk = batch; batch.removeAll(keepingCapacity:true); flushed = Date()
                DispatchQueue.main.async { self.apps.append(contentsOf:chunk) }
            }
            for path in self.cleanup.appPaths() {
                let measured = measureDetails(path)
                if !measured.excludedPaths.contains(path), FileManager.default.fileExists(atPath:path) {
                    batch.append(Entry(path:path,bytes:measured.bytes,complete:measured.complete,excludedPaths:measured.excludedPaths,lastUsed:lastUsedDate(path)))
                    flush()
                }
            }
            flush(true)
            DispatchQueue.main.async {
                self.loadingApps = false
                if self.rescanPending && !self.scanning { self.rescanPending = false; self.scan() }
            }
        }
    }
    private func nextDetailToken() -> Int {
        detailLock.lock(); defer { detailLock.unlock() }
        detailToken += 1
        return detailToken
    }
    private func isCurrentDetail(_ token: Int) -> Bool {
        detailLock.lock(); defer { detailLock.unlock() }
        return detailToken == token
    }
    func explore(_ path: String) {
        let token = nextDetailToken()
        folder = path; fileSelection = []; detail = []; detailSearch = ""; detailIncomplete = 0; detailBusy = true; page = 1
        DispatchQueue.global(qos:.utility).async {
            var batch = [Entry]()
            var incompleteDelta = 0
            var flushed = Date()
            func flush(_ force: Bool = false) {
                guard self.isCurrentDetail(token) else { return }
                guard (!batch.isEmpty || incompleteDelta > 0) && (force || Date().timeIntervalSince(flushed) >= 0.15) else { return }
                let chunk = batch; let delta = incompleteDelta
                batch.removeAll(keepingCapacity:true); incompleteDelta = 0; flushed = Date()
                DispatchQueue.main.async {
                    guard self.isCurrentDetail(token) else { return }
                    self.detail.append(contentsOf:chunk)
                    self.detailIncomplete += delta
                }
            }
            do {
                for p in try children(path) {
                    guard self.isCurrentDetail(token) else { return }
                    let measured = measureDetails(p)
                    batch.append(Entry(path:p,bytes:measured.bytes,complete:measured.complete,excludedPaths:measured.excludedPaths))
                    if !measured.complete { incompleteDelta += 1 }
                    flush()
                }
            } catch { incompleteDelta += 1 }
            flush(true)
            DispatchQueue.main.async {
                guard self.isCurrentDetail(token) else { return }
                self.detail.sort { $0.bytes > $1.bytes }
                self.detailBusy = false
            }
        }
    }
    var selectionBytes: Int64 {
        candidates.filter { selected.contains($0.path) }.reduce(0) { $0 + ($1.bytes ?? 0) }
    }
    func prepare(_ app: Entry) {
        guard let plan = cleanup.appReview(app.path,inventory:apps.map(\.path)) else {
            notice = "기본 앱, 여백 자체, 식별자를 확인할 수 없는 앱은 보호합니다."
            return
        }
        prepare(plan)
    }
    func prepareFiles(_ paths: [String]) {
        guard let plan = cleanup.fileReview(paths) else {
            notice = "다운로드, 데스크탑, 문서, 사진, 음악, 동영상 안의 일반 파일이나 폴더를 선택해 주세요. 숨김 경로와 앱, 보관함은 보호합니다."
            return
        }
        prepare(plan)
    }
    func prepare(_ plan: Review) {
        guard !deleting else { return }
        review = plan; candidates = []; selected = []; result = ""; preparing = true; lastReport = nil; verifying = false
        DispatchQueue.global(qos:.utility).async {
            let copy = plan.app != nil && self.cleanup.hasOtherCopy(plan,inventory:self.cleanup.appPaths())
            let items = self.cleanup.inspect(plan,otherCopy:copy)
            DispatchQueue.main.async {
                guard self.review?.id == plan.id else { return }
                self.preparing = false
                self.candidates = items
                self.selected = plan.isRemnant ? [] : Set(items.filter { $0.selectable && (plan.app == nil || $0.path == plan.app) }.map(\.path))
            }
        }
    }
    func trash() {
        guard let plan = review, !deleting, !checkingSystem, !preparing, !selected.isEmpty, result.isEmpty else { return }
        let items = candidates, chosen = selected
        deleting = true
        DispatchQueue.global(qos:.userInitiated).async {
            let before = VolumeUsage.read()
            var report = self.cleanup.move(plan,candidates:items,selected:chosen,running:{ path,id in
                NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == path || $0.bundleIdentifier == id }
            },moveItem:{ path in
                var destination: NSURL?
                try FileManager.default.trashItem(at:URL(fileURLWithPath:path),resultingItemURL:&destination)
                return destination?.path
            })
            if !report.moved.isEmpty, let before, let after = VolumeUsage.read(), before.total == after.total {
                report.freeChange = after.free - before.free
            }
            DispatchQueue.main.async {
                self.lastReport = report
                self.result = report.summary
                self.selected = []
                self.deleting = false
                if !report.moved.isEmpty || !report.unknown.isEmpty {
                    self.apps.removeAll { report.moved.contains($0.path) }
                    if plan.isRemnant { self.remnants.removeAll { $0.id == plan.bundleID } }
                    if plan.bundleID == nil && !self.folder.isEmpty && !self.detailBusy && self.page == 1 { self.explore(self.folder) }
                    if self.scanning || self.loadingApps { self.rescanPending = true } else { self.scan() }
                }
            }
        }
    }
}
