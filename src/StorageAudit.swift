import Foundation
import Darwin

// A second, timestamped measurement. Never import file paths or overwrite the live scan.
struct StorageAudit: Codable {
    let date: Date
    let device: dev_t
    let capacity: Int64
    let used: Int64
    let data: Int64
    let measured: Int64
    let denied: Int
    let buckets: [String:Int64]
    var systemSizes: [String:Int64]?
    var systemMeasuredAt: TimeInterval?
    var systemPartial: Bool?
    var systemWarnings: Int?
    var difference: Int64 { data - measured }

    static let libraryGroups = ["Application Support":"앱 지원 데이터","Containers":"앱 컨테이너",
        "Group Containers":"공유 컨테이너","Daemon Containers":"백그라운드 데이터",
        "Metadata":"검색 메타데이터","Caches":"사용자 캐시","Developer":"개발 데이터"]
    static let roots = [home + "/Library":"내 앱 데이터", "/private":"시스템 작업 데이터",
        "/Library":"공용 라이브러리", "/Applications":"응용 프로그램", systemResources:"시스템 리소스",
        home + "/Downloads":"다운로드",home + "/.Trash":"휴지통",
        dataRoot + "/.Spotlight-V100":"Spotlight 검색 색인",
        dataRoot + "/.DocumentRevisions-V100":"문서 버전",
        dataRoot + "/.fseventsd":"파일 변경 기록"]

    static var url: URL {
        FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("io.github.Felix0708.Yeobaek").appendingPathComponent("storage-audit-v1.json")
    }

    static func capture(_ model:SpaceModel) -> StorageAudit? {
        guard !model.scanning, model.incomplete == 0, let volume = model.volumes,
              let device = FileStamp.read(dataRoot)?.volume else { return nil }
        var values = model.libraryBuckets
        for item in model.entries {
            if let label = roots[item.path] { values[label] = item.bytes }
        }
        return StorageAudit(date:Date(),device:device,capacity:volume.total,used:model.used,data:volume.data,
                            measured:model.measuredBytes,denied:model.deniedPaths.count,buckets:values)
    }

    func valid(for volume: VolumeUsage, device: dev_t, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(date)
        let allowed = Set(Self.libraryGroups.values).union(Self.roots.values)
        if let systemSizes {
            let keys = Set(systemSizes.keys)
            if let stamp = systemMeasuredAt {
                guard stamp <= now.timeIntervalSince1970, now.timeIntervalSince1970 - stamp <= 3600,
                      abs(stamp - date.timeIntervalSince1970) <= 3600 else { return false }
            }
            guard keys.isSuperset(of:Self.systemRoots.compactMap { Self.roots[$0] }),
                  keys.isSubset(of:(Self.systemRoots + Self.hiddenRoots).compactMap { Self.roots[$0] }),
                  systemSizes.values.allSatisfy({ $0 >= 0 && $0 <= capacity }) else { return false }
        }
        return age >= 0 && age <= 3600 && self.device == device && capacity == volume.total &&
            data >= 0 && data <= used && used <= capacity && measured >= 0 && measured <= Int64.max/2 &&
            denied >= 0 && buckets.allSatisfy { allowed.contains($0.key) && $0.value >= 0 && $0.value <= measured }
    }
    static func load(for volume:VolumeUsage) -> StorageAudit? {
        guard let device = FileStamp.read(dataRoot)?.volume,
              let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size < 8192,
              let raw = try? Data(contentsOf:url), let report = try? JSONDecoder().decode(Self.self,from:raw),
              report.valid(for:volume,device:device) else { return nil }
        return report
    }

    // Compare independent snapshots instead of subtracting their differences from current disk usage.
    func largerGroups(than current:[String:Int64], nested:Bool) -> [(String,Int64)] {
        let keys = nested ? Array(Self.libraryGroups.values) : Array(Self.roots.values)
        return keys.compactMap { key -> (String,Int64)? in
            guard let a = buckets[key], let b = current[key], a > b, a - b >= 10_000_000 else { return nil }
            return (key,a-b)
        }.sorted { $0.1 > $1.1 }
    }

    static let systemRoots = ["/private","/Library",systemResources]

    static let hiddenRoots = [dataRoot + "/.Spotlight-V100",dataRoot + "/.DocumentRevisions-V100",dataRoot + "/.fseventsd"]

    static func parseSystemSizes(_ output:String) -> [String:Int64]? {
        var values = [String:Int64]()
        for line in output.split(separator:"\n") {
            let fields = line.split(separator:"\t",maxSplits:1)
            guard fields.count == 2, let kib = Int64(fields[0]), kib >= 0, kib <= Int64.max / 1024,
                  (systemRoots + hiddenRoots).contains(String(fields[1])), let label = roots[String(fields[1])],
                  values[label] == nil else { return nil }
            values[label] = kib * 1024
        }
        return systemRoots.allSatisfy { root in roots[root].map { values[$0] != nil } ?? false } ? values : nil
    }

    // Explicit CLI option only. No shell, no user-supplied arguments, no elevation for this app.
    static func systemMeasurement() -> [String:Int64]? {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/sudo")
        task.arguments = ["--","/usr/bin/du","-skx"] + systemRoots
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let raw = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationReason == .exit, task.terminationStatus <= 1,
                  let output = String(data:raw,encoding:.utf8) else { return nil }
            return parseSystemSizes(output)
        } catch { return nil }
    }

    func save() throws {
        let parent = Self.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard FileStamp.read(parent.path)?.kind == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
        try JSONEncoder().encode(self).write(to:Self.url,options:.atomic)
    }

    static func run(includeSystem:Bool = false) -> Int32 {
        guard geteuid() != 0 else { print("일반 사용자로 실행하세요."); return 1 }
        let extra: [String:Int64]?
        let extraMeasuredAt: TimeInterval?
        if includeSystem {
            print("시스템 폴더 세 곳의 할당량만 확인합니다. 인증은 macOS sudo에서 진행합니다.")
            guard let sizes = systemMeasurement() else { print("시스템 폴더 확인 실패. 기존 기록을 유지합니다."); return 1 }
            extra = sizes
            extraMeasuredAt = Date().timeIntervalSince1970
        } else { extra = nil; extraMeasuredAt = nil }
        let model = SpaceModel()
        model.scan(storageOnly:true)
        while model.scanning { RunLoop.current.run(until:Date(timeIntervalSinceNow:0.3)) }
        guard var report = capture(model) else { print("측정을 끝내지 못해 이전 기록을 유지했습니다."); return 1 }
        do {
            report.systemSizes = extra
            report.systemMeasuredAt = extraMeasuredAt
            try report.save()
            print("폴더",size(report.measured),"기타 볼륨",size(report.used-report.data),"데이터 볼륨과의 차이",report.difference,"bytes","접근 거부",report.denied)
            return 0
        } catch { print("로컬 용량 비교 기록을 저장할 수 없습니다."); return 1 }
    }
}
